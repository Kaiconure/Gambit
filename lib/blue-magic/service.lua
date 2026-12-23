local planner=require('./lib/blue-magic/planner')
local Service={}
Service.__index=Service

local function identity(p)
    return table.concat({p.id or p.name,p.main_job or p.main_job_id or '',
        p.sub_job or p.sub_job_id or '',p.main_job_level or 0,p.sub_job_level or 0},':')
end

function Service.new(deps)
    local self=setmetatable({ffxi=deps.ffxi,resources=deps.resources,clock=deps.clock or os.clock,
        report=deps.report,available=deps.available,cooldown=0},Service)
    self.helpers=require('./lib/blue-magic/helpers')(self)
    return self
end

function Service:resolve(name)
    local spells=self.resources.spells
    if type(name)=='number' then
        local spell=spells[name]
        if spell and spell.type=='BlueMagic' then return spell end
        return
    end
    if type(name)~='string' then return end
    if not self.names then
        self.names={}
        for _,spell in pairs(spells) do
            if spell.type=='BlueMagic' then
                for _,key in ipairs({'en','ja','name'}) do
                    if spell[key] then self.names[spell[key]:lower()]=spell end
                end
            end
        end
    end
    return self.names[name:match('^%s*(.-)%s*$'):lower()]
end

local function currentSlots(self,job)
    local getter=self.ffxi[job=='main' and 'get_mjob_data' or 'get_sjob_data']
    local data=getter and getter()
    return data and data.spells
end

function Service:read(player)
    player=player or self.ffxi.get_player()
    local job=planner.job(player)
    if not job then return nil,'BLU must be your main job or support job' end
    return planner.snapshot(player,currentSlots(self,job),self.resources.spells)
end

function Service:export(player)
    local job=planner.job(player)
    if not job then return end
    assert(not self.pending or not self.pending.plan,'Wait for Blue Magic preparation to finish')
    return assert(planner.assignments(currentSlots(self,job),self.resources.spells)).names
end

-- Other addons may assign one slot at a time. Wait for a quiet interval
-- without consulting spell recasts or Gambit's casting cooldown.
function Service:exportSettled(player,save,failed)
    local owner=identity(player)
    local names=self:export(player)
    local samples,quiet=0,0
    local function sample()
        local current=self.ffxi.get_player()
        assert(current and identity(current)==owner,'Character or job changed during export')
        assert(not self.available or self.available(),'Zone changed during export')
        local latest=self:export(current)
        samples=samples+1
        if table.concat(latest,'\0')==table.concat(names,'\0') then
            quiet=quiet+1
        else
            names,quiet=latest,0
        end
        if quiet>=3 then save(names);return true end
        assert(samples<90,'Blue Magic assignments are still changing. Retry when settled.')
    end
    local function poll()
        local ok,done=pcall(sample)
        if not ok then failed(done)
        elseif not done then coroutine.schedule(poll,0.5) end
    end
    coroutine.schedule(poll,0.5)
end

function Service:validate(config)
    if config==nil then return end
    assert(type(config)=='table','vars.blue_magic must be an object')
    for _,key in ipairs({'disabled','preserve_existing'}) do
        assert(config[key]==nil or type(config[key])=='boolean','blue_magic.'..key..' must be boolean')
    end
    if config.spells==nil then return end
    assert(type(config.spells)=='table','blue_magic.spells must be an array')
    local count=0
    for i,name in pairs(config.spells) do
        assert(type(i)=='number' and i>0 and i%1==0 and type(name)=='string' and name:match('%S'),
            'blue_magic.spells must be an array of spell names')
        count=count+1
    end
    assert(count==#config.spells,'blue_magic.spells must be a dense array')
end

function Service:reset(logout)
    self.pending=nil
    if logout then self.cooldown=0 end
end

function Service:request(player,config)
    self:reset()
    if not planner.job(player) then return false,'BLU must be your main job or support job' end
    self:validate(config)
    if not config or config.disabled or not config.spells or #config.spells==0 then
        return false,'No enabled Blue Magic spell list'
    end
    self.pending={owner=identity(player),config=config,nextAt=self.clock()+0.65}
    return true,'Blue Magic preparation queued for idle'
end

function Service:ready()
    return not self.pending and self.clock()>=self.cooldown
end

-- A reload while fighting can leave a plan waiting for idle. Keep the
-- current spells usable until the first actual assignment change.
function Service:castingBlocked()
    return self.clock()<self.cooldown or (self.pending and self.pending.sent~=nil)
end

function Service:plan(state,config)
    self:validate(config)
    local learned=self.ffxi.get_spells()
    if not learned or not next(learned) then return nil,'Waiting for learned spells' end
    for id in pairs(state.assigned) do
        if not learned[id] then return nil,'Waiting for learned spell data to match active slots' end
    end
    return planner.plan(state,config,learned,self.resources.spells,function(name) return self:resolve(name) end)
end

function Service:describe(plan,preview)
    local function name(id)
        local spell=self.resources.spells[id]
        return spell.en or spell.name
    end
    for _,reason in ipairs(plan.skipped) do self.report('Skipped '..reason) end
    if preview then
        if plan.requestedPoints then
            self.report(('Selected %d configured spells (%d points)'):format(plan.requestedSlots,plan.requestedPoints))
        end
        for _,id in ipairs(plan.kept) do self.report('Preserve '..name(id)) end
        for _,op in ipairs(plan.ops) do
            self.report(('Slot %d: %s %s'):format(op.slot,op.add and 'add' or 'remove',name(op.add or op.remove)))
        end
        self.report(('Planned: %d points, %d slots, %d changes'):format(plan.points,plan.slots,#plan.ops))
    end
end

function Service:status(check,config)
    local state=assert(self:read())
    self.report(('Points %d/%d, slots %d/%d, %s, cooldown %ds'):format(
        state.pointsUsed,state.pointsMax,state.slotsUsed,state.slotsMax,
        self.pending and 'pending' or 'idle',math.max(0,math.ceil(self.cooldown-self.clock()))))
    for slot=1,state.slotsMax do
        local spell=state.slots[slot] and self.resources.spells[state.slots[slot]]
        if spell then self.report(('Slot %d: %s (%d points)'):format(slot,spell.en or spell.name,spell.blu_points)) end
    end
    if check then self:describe(assert(self:plan(state,config)),true) end
end

-- Allow only the specific slot transition just requested. Any other change
-- means the player or another addon took over, so discard the remaining work.
local function compare(before,after,op)
    if before.pointsMax~=after.pointsMax or before.slotsMax~=after.slotsMax then return 'changed' end
    local result='same'
    for slot=1,after.slotsMax do
        if before.slots[slot]~=after.slots[slot] then
            if not op or slot~=op.slot or after.slots[slot]~=op.add then return 'changed' end
            result='confirmed'
        end
    end
    return result
end

local function advance(self,work,now)
    work.nextAt=now+0.65
    local player=self.ffxi.get_player()
    if not player or identity(player)~=work.owner then self:reset();return end
    if self.available and not self.available() then return end
    if player.status~=0 and not work.sent then return end
    local state,err=self:read(player)
    if not state then
        work.readFailures=(work.readFailures or 0)+1
        if work.readFailures>=15 then error(err,0) end
        return
    end
    if not work.plan then
        -- Wait for two matching snapshots after a job/configuration change.
        if not work.before or compare(work.before,state)~='same' then
            work.before=state
            return
        end
        local plan,why=self:plan(state,work.config)
        if not plan then
            work.readFailures=(work.readFailures or 0)+1
            if work.readFailures>=15 then error(why,0) end
            return
        end
        self:describe(plan,false)
        if #plan.ops==0 then self:reset();return end
        work.plan,work.index=plan,1
        self.report(('Applying %d Blue Magic slot changes'):format(#plan.ops))
    end
    local op=work.plan.ops[work.index]
    local result=compare(work.before,state,work.sent and op or nil)
    if result=='changed' then error('Assignments changed externally. Remaining changes cancelled.',0) end
    if result=='confirmed' then
        self.cooldown=now+60
        work.before,work.sent,work.attempts=state,nil,0
        work.index=work.index+1
        op=work.plan.ops[work.index]
        if not op then
            self:reset()
            self.report('Blue Magic assignments verified. Waiting 60 seconds before casting.')
            return
        end
    elseif work.sent and now-work.sent<2 then return end
    if player.status~=0 then return end
    if (work.attempts or 0)>=3 then
        error('No confirmation for slot '..op.slot..' after three attempts. Check the current set.',0)
    end
    work.sent=now
    work.attempts=(work.attempts or 0)+1
    if op.add then self.ffxi.set_blue_magic_spell(op.add,op.slot)
    else self.ffxi.remove_blue_magic_spell(op.slot) end
    self.cooldown=now+60
end

function Service:tick()
    local work=self.pending
    if not work then return end
    local now=self.clock()
    if now<work.nextAt then return end
    local ok,err=pcall(advance,self,work,now)
    if not ok then self:reset();self.report('Blue Magic preparation stopped: '..tostring(err)) end
end
return Service
