-- Pure spell selection and slot planning. No Windower writes or saved state.
local M={}
function M.job(player)
    if not player then return end
    if player.main_job=='BLU' or player.main_job_id==16 then return 'main',player.main_job_level end
    if player.sub_job=='BLU' or player.sub_job_id==16 then return 'sub',player.sub_job_level end
end

function M.limits(player)
    local job,level=M.job(player)
    if not job or not level or level<1 then return nil,'BLU level unavailable' end
    local tier=math.ceil(level/10)
    local points=5+5*tier
    if job=='main' and level>=75 then
        local merits=player.merits and player.merits.assimilation
        if type(merits)~='number' then return nil,'Waiting for Assimilation merits' end
        points=points+merits
        if level==99 then
            local jp=player.job_points and player.job_points.blu
            if not jp or type(jp.blue_magic_point_bonus)~='number' then
                return nil,'Waiting for Blue Magic Point Bonus'
            end
            points=points+jp.blue_magic_point_bonus
        end
    end
    return {level=level,pointsMax=points,slotsMax=math.min(20,4+2*tier)}
end

function M.cost(spell)
    if spell and spell.type=='BlueMagic' and (spell.blu_points or 0)>0 then
        return spell.blu_points
    end
end

-- Exporting current assignments does not require merits or job points.
function M.assignments(slots,resources)
    if type(slots)~='table' or next(slots)==nil then return nil,'Waiting for Blue Magic slots' end
    local state={pointsUsed=0,slotsUsed=0,slots={},assigned={},names={}}
    for slot=1,20 do
        local id=slots[slot]
        if id and id~=512 and id~=0 then
            local spell=resources[id]
            local cost=M.cost(spell)
            if not cost or state.assigned[id] then
                return nil,'Inconsistent Blue Magic data in slot '..slot
            end
            state.slots[slot]=id
            state.lastSlot=slot
            state.assigned[id]=slot
            state.names[#state.names+1]=spell.en or spell.name
            state.slotsUsed=state.slotsUsed+1
            state.pointsUsed=state.pointsUsed+cost
        end
    end
    return state
end

function M.snapshot(player,slots,resources)
    local limits,err=M.limits(player)
    if not limits then return nil,err end
    local state,why=M.assignments(slots,resources)
    if not state then return nil,why end
    state.level,state.pointsMax,state.slotsMax=limits.level,limits.pointsMax,limits.slotsMax
    if (state.lastSlot or 0)>state.slotsMax then return nil,'Blue Magic slot data inconsistent' end
    if state.pointsUsed>state.pointsMax then return nil,'Blue Magic point data inconsistent' end
    return state
end

function M.unavailable(state,spell,learned)
    if not spell then return 'unknown Blue Magic spell' end
    if not M.cost(spell) then return 'cannot be assigned' end
    local level=spell.levels and spell.levels[16]
    if not level or level>state.level then return 'BLU level too low' end
    if not learned[spell.id] then return 'not learned' end
end

function M.plan(state,config,learned,resources,resolve)
    local plan={ops={},skipped={},kept={},points=state.pointsUsed,slots=state.slotsUsed}
    if not config or config.disabled or not config.spells or #config.spells==0 then return plan end
    local selected,seen,missing={},{},{}
    local points,slots=0,0
    for _,name in ipairs(config.spells) do
        local spell=resolve(name)
        local reason=M.unavailable(state,spell,learned)
        if spell and seen[spell.id] then reason='duplicate' end
        if spell then seen[spell.id]=true end
        if not reason then
            if slots>=state.slotsMax then reason='slot limit'
            elseif points+spell.blu_points>state.pointsMax then reason='point limit' end
        end
        if reason then
            plan.skipped[#plan.skipped+1]=name..' ('..reason..')'
        else
            selected[spell.id]=true
            points,slots=points+spell.blu_points,slots+1
            if not state.assigned[spell.id] then missing[#missing+1]=spell.id end
        end
    end
    -- A wholly unusable list must never clear the player's spells, even in exact mode.
    if slots==0 then return plan end
    plan.requestedPoints,plan.requestedSlots=points,slots
    local extras={}
    for slot,id in pairs(state.slots) do
        if not selected[id] then extras[#extras+1]=slot end
    end
    if config.preserve_existing~=false then
        -- Each extra needs exactly one slot. Cheapest first maximizes the number
        -- retained under both limits. Prefer earlier original slots on ties.
        local function cost(slot) return resources[state.slots[slot]].blu_points end
        table.sort(extras,function(a,b)
            if cost(a)==cost(b) then return a<b end
            return cost(a)<cost(b)
        end)
        for _,slot in ipairs(extras) do
            if slots>=state.slotsMax or points+cost(slot)>state.pointsMax then break end
            local id=state.slots[slot]
            selected[id]=true
            plan.kept[#plan.kept+1]=id
            points,slots=points+cost(slot),slots+1
        end
    end
    plan.points,plan.slots=points,slots
    local free={}
    for slot=1,state.slotsMax do
        local id=state.slots[slot]
        if not id or not selected[id] then
            if id then plan.ops[#plan.ops+1]={slot=slot,remove=id} end
            free[#free+1]=slot
        end
    end
    for i,id in ipairs(missing) do
        plan.ops[#plan.ops+1]={slot=free[i],add=id}
    end
    return plan
end
return M
