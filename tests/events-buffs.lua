local Service=require('./lib/events/init')
local Config=require('./lib/events/config')
local Runtime=require('./lib/events/runtime')
local processed=require('./lib/events/processed')
local copy=require('./lib/variable-values').copy
local listeners,events,commits,errors={},{},{},{}
local player={id=10}
local buffs={}
local deps={resources={buffs={[15]={en='doom',name='localized Doom'},
    [1001]={en='Refresh'},[1002]={en='Refresh'}}},
    clock=function() return 12 end,report=function(err) errors[#errors+1]=err end,
    windower={ffxi={get_player=function() return player end},
        register_event=function(name,fn) listeners[name]=fn; return name end,
        unregister_event=function(name) listeners[name]=nil end},
    equipmentSession=function()
        local session={planned={}}
        function session:commit() commits[#commits+1]=self.planned end
        function session:discard() end
        return session
    end,
    context=function(_,state)
        return {vars=state.vars,record=function(event) events[#events+1]=copy(event) end,
            hasBuff=function(name) return buffs[name] end,
            equipMany=function(set) state.equipment.planned[#state.equipment.planned+1]=copy(set) end}
    end}
local document={vars={ring={ring1={name="Eshmun's Ring",lock_when={"hasBuff('Doom')"}}}},
    buffs={added={
        {when={"event.matches('Doom')","hasBuff('Doom')"},commands={'equipMany(vars.ring)','record(event)'},id='doom'},
        {when={"event.matches('1002')"},commands={'record(event)'},id='specific-refresh'},
        {when={'event.matches(999)'},commands={'record(event)'},id='unknown-id'},
    },removed={{commands={'record(event)'},id='removed'}}},
    contributions={['buffs.added.after']={{when={"event.matches('Doom')"},commands={'record(event)'},id='after'}}}}
local config=Config.load({'test'},function() return document end)
assert(config.available_slots['buffs.added.before'] or #config.available_slots>0)
local service=Service.new(deps)
listeners['gain buff'](15); assert(#events==0) -- Not loaded yet; no synthetic load events.
service.runtime=Runtime.new(config,deps)
buffs.Doom=true
listeners['gain buff'](15)
assert(#events==2 and events[1].kind=='buff' and events[1].phase=='added')
assert(events[1].id==15 and events[1].name=='doom' and events[1].actor_id==10)
assert(events[1].name_lower=='doom')
assert(events[1].time==12 and events[1].cancelled==false)
assert(commits[1][1].ring1.lock_when[1]=="hasBuff('Doom')")
listeners['gain buff'](1001); assert(#events==2)
listeners['gain buff'](1002); assert(#events==3 and events[3].id==1002)
assert(events[3].name=='Refresh' and events[3].name_lower=='refresh')
buffs.Doom=nil
listeners['lose buff'](15)
assert(#events==4 and events[4].phase=='removed' and events[4].name=='doom')
listeners['gain buff'](999)
assert(events[5].id==999 and events[5].name==nil)
assert(events[5].name_lower==nil)
player=nil; listeners['lose buff'](15); assert(#events==5)
local output=processed(config)
assert(output.buffs.added[1].id=='doom' and output.buffs.removed[1].id=='removed')
for _,section in ipairs({{pre={}},{enter={}},{use_equipment_snapshot=true},{added={bad=true}}}) do
    assert(not pcall(Config.load,{'test'},function() return {buffs=section} end))
end
player={id=10}
local cancelled=Config.load({'test'},function() return {buffs={added={{commands={'cancelEvent()'}}}}} end)
service.runtime=Runtime.new(cancelled,deps)
listeners['gain buff'](15)
assert(#errors==1 and errors[1]:find('only valid',1,true))
local stopped=Config.load({'test'},function() return {buffs={added={
    {commands={'record(event)'},stop=true},{commands={'record(event)'}}}}} end)
service.runtime=Runtime.new(stopped,deps)
listeners['gain buff'](15); assert(#events==6)
service:destroy()
assert(not listeners['gain buff'] and not listeners['lose buff'])

local values=require('./lib/variable-values')
local Locks=require('./lib/equipment/locks')
local Session=require('./lib/equipment/session')
local inventory=require('./lib/inventory')
local info={zone=1,logged_in=true}
player={id=10,name='Tester',main_job='GEO',buffs={1002,999}}
local worn={}
local engaged=false
local function item(name) return {localId=name,bagId=1} end
local function arrayContains(array,value)
    for i,entry in ipairs(array) do if entry==value then return i end end
end
local function context(_,state)
    local ctx={player=player,me={is_idle=not engaged,is_engaged=engaged},arrayContains=arrayContains}
    ctx.hasBuff=function(_,name)
        for _,id in ipairs(player.buffs) do
            local resource=deps.resources.buffs[id]
            if resource and resource.en:lower()==name then return true end
        end
    end
    if not state then return ctx end
    ctx.vars=state.vars
    ctx.caseInsensitiveKeys=values.caseInsensitiveKeys
    ctx.setVar=function(_,value) state.vars.gear.buffs=value end
    ctx.getVar=function(path) return values.get(state.vars,path) end
    ctx.equipMany=function(set)
        ctx.equipment_set=set
        local operations={}
        for slot,piece in pairs(set) do
            local candidate=piece[1] and (piece[1].name=='unavailable' and piece[2] or piece[1]) or piece
            if type(candidate)=='string' then candidate={name=candidate} end
            if candidate.name~='unavailable' then
                operations[#operations+1]={slot=inventory.get_slot_id_by_name(slot),item=item(candidate.name),
                    lock_when=candidate.lock_when,buff_gear_key=candidate.buff_gear_key}
            end
        end
        return state.equipment:submit(operations)
    end
    return ctx
end
local locks=Locks.new({context=context,report=function(message) error(message) end})
local manager={locks=locks,queue={view=function()
    local equipped={}
    for slot,name in pairs(worn) do equipped[inventory.get_slot_id_by_name(slot)]=item(name) end
    return equipped
end}}
function manager:submit(operations)
    local accepted=locks:filter(operations)
    for _,op in ipairs(accepted) do
        worn[inventory.get_slot_name_by_id(op.slot)]=op.item.localId
        locks:observe(op.slot,op.item)
    end
    return #accepted
end
local hands=inventory.get_slot_id_by_name('hands')
local function handsUnlocked() return locks:allows(hands,item('idle gloves')) end
local activeDocument={imports={'lib/buffs/all','lib/post-equip','lib/on-idle'},vars={gear={
    idle={hands={name='idle gloves'},head={name='idle hat'}},
    battle={hands={name='battle gloves'},head={name='battle hat'}},
    refresh_hands={{name='unavailable'}, {name='named gloves',lock_when={'true'}}},
    buffs={ReFrEsH={added={hands={name='gain gloves'}},active={hands={var='gear.refresh_hands'},head='unavailable'}},
        ['1002']={active={hands='id gloves'},removed={hands={name='normal gloves'}}},
        ['999']={active={ring1='unknown buff ring'}}}}}}
deps.context=context
deps.windower.ffxi.get_info=function() return info end
deps.windower.ffxi.get_mob_by_target=function() return {id=10,valid_target=true} end
deps.read=function(path)
    if path=='./settings/events/geo.json' then return activeDocument end
    if not path:match('^%./events/lib/') then return end
    local file=assert(io.open(path,'r'))
    local source=file:read('*a'); file:close()
    return require('./lib/jsonlua').parse(source)
end
deps.clearEquipmentLocks=function() locks:clear() end
deps.equipmentSession=function() return Session.new(manager,inventory) end
service=Service.new(deps)
service:reload()
assert(worn.hands=='id gloves' and worn.ring1=='unknown buff ring')
assert(not handsUnlocked())
service:reload()
assert(worn.hands=='id gloves' and not handsUnlocked())
-- Zoning clears equipment locks. Arrival reapplies them without a gain event.
locks:clear(); worn={}; listeners['zone change'](2,1); info.zone=2; listeners.prerender()
assert(worn.hands=='id gloves' and not handsUnlocked())
-- A different buff with the same English name cannot prolong the ID lock.
player.buffs={1001}; listeners['lose buff'](1002)
assert(worn.hands=='named gloves' and not handsUnlocked())
assert(#service.runtime.config.vars.gear.refresh_hands[2].lock_when==1)
worn.head='different hat'
player.buffs={}; listeners['lose buff'](1001)
assert(worn.hands=='idle gloves' and worn.head=='different hat' and handsUnlocked())
listeners['lose buff'](999)
assert(worn.ring1=='unknown buff ring') -- Idle has no entry for the released ring.
engaged=true
player.buffs={1001}; listeners['gain buff'](1001)
assert(worn.hands=='named gloves')
player.buffs={}; listeners['lose buff'](1001)
assert(worn.hands=='battle gloves' and worn.head=='different hat' and handsUnlocked())
player.buffs={1002}; listeners['gain buff'](1002)
assert(worn.hands=='id gloves' and not handsUnlocked())
player.buffs={}; listeners['lose buff'](1002)
assert(worn.hands=='normal gloves' and handsUnlocked())
listeners['gain buff'](1002) -- Ignore a deferred gain for a buff that has already ended.
assert(worn.hands=='gain gloves' and handsUnlocked())
-- Manual replacement drops ownership. A later buff loss must leave it alone.
player.buffs={1001}; listeners['gain buff'](1001)
worn.hands='manual gloves'; locks:observe(hands,item(worn.hands))
player.buffs={}; listeners['lose buff'](1001)
assert(worn.hands=='manual gloves')
-- A remaining buff can take over even when the expired buff has no explicit removal gear.
activeDocument.vars.gear.buffs['15']={active={hands='doom gloves'}}
service:reload()
player.buffs={15}; listeners['gain buff'](15)
player.buffs={15,1001}; listeners['gain buff'](1001)
assert(worn.hands=='doom gloves')
player.buffs={1001}; listeners['lose buff'](15)
assert(worn.hands=='named gloves' and not handsUnlocked())
player.buffs={1001,1002}; listeners['gain buff'](1002)
player.buffs={1002}; listeners['lose buff'](1001)
assert(worn.hands=='named gloves' and not handsUnlocked()) -- The name still matches.
player.buffs={}; listeners['lose buff'](1002)
assert(worn.hands=='normal gloves' and handsUnlocked())
assert(#errors==1,errors[#errors])
service:destroy()
print('PASS: buff gear gain/reload/zone/loss, idle/battle restoration, explicit overrides and active handoffs')
