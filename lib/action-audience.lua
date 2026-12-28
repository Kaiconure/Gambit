-- Resolve action slots for each possible player state at load time. Only
-- branches that differ between states need a gate in the flat action list.
local selectors=require('./lib/target-selectors')
local audience={}

-- The first three states are non-leaders, the last three are leaders.
-- Within each set SCH can have neither Art, Light Arts or Dark Arts.
local roles={healer=2,healers=2,nuker=3,nukers=3}
audience.count=6

-- Job, subjob and name matches are fixed across all states. Split positive
-- and negative matches so an exclusion always wins, regardless of order.
local function include(states,player,name)
    local key=name:lower()
    local role=roles[key]
    if role and player.main_job:upper()=='SCH' then
        states[role],states[role+3]=true,true
    elseif key=='leader' then
        states[4],states[5],states[6]=true,true,true
    elseif selectors.matchesPlayer(player,{name},false) then
        for i=1,audience.count do states[i]=true end
    end
end

-- nil means unconditional, false means impossible, a table means dynamic.
function audience.forPlayer(player,targets,parent)
    local conditions=parent and parent._inheritedPreconditions or {}
    if not targets and #conditions==0 then return nil end
    local states,excluded={},{}
    for _,name in ipairs(targets or {}) do
        if name:sub(1,1)=='~' then include(excluded,player,name:sub(2))
        else include(states,player,name) end
    end
    local count=0
    for index=1,audience.count do
        local allowed=(not targets or states[index]) and not excluded[index]
        for _,condition in ipairs(conditions) do
            if condition.audience then
                allowed=allowed and condition.audience[index]
            elseif condition.role then
                if player.main_job:upper()=='SCH' then
                    allowed=allowed and (index-1)%3+1==roles[condition.role]
                elseif not selectors.matchesPlayer(player,{condition.role},false) then
                    return false
                end
            end
        end
        states[index]=allowed
        if allowed then count=count+1 end
    end
    if count==0 then return false end
    if count==audience.count then return nil end
    return states
end

-- A shared library may be discovered through several conditional imports.
-- Register its definitions once for each state that can reach the library.
function audience.claim(seen,key,player,parent,entries)
    if seen[key]==true then return false end
    local current=player and audience.forPlayer(player,nil,parent)
    if current==false then return false end
    local previous=seen[key]
    if previous then
        for i=#entries,1,-1 do
            local entry=entries[i]
            local remaining={}
            for state=1,audience.count do
                if not previous[state] and (not entry.audience or entry.audience[state]) then
                    remaining[state]=true
                end
            end
            if next(remaining) then entry.audience=remaining else table.remove(entries,i) end
        end
        if current then
            for state in pairs(previous) do current[state]=current[state] or previous[state] end
        end
    end
    seen[key]=current or true
    return #entries>0
end

-- All gates share the same observation within a pass, including a
-- replacement and the inherited actions it conditionally suppresses.
function audience.gate(states,player)
    local keys={}
    for i=1,audience.count do
        states[i]=states[i] or false
        if states[i] then keys[#keys+1]=i end
    end
    if #keys==audience.count then return end
    local role=player.main_job:upper()=='SCH' and '(isNuker() and 3 or isHealer() and 2 or 1)' or '1'
    local expression='(me.is_party_leader and 3 or 0) + '..role
    return {expression=expression,gate='audience',source='slot participation',audience=states},table.concat(keys)
end

return audience
