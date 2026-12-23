local planner=require('./lib/blue-magic/planner')

-- Build once per service. Queries always read current job data, including
-- changes made manually after a configuration was applied.
return function(service)
    local api={}
    local function metric(field)
        local state=service:read()
        if state then return state[field] end
    end
    local function remaining(kind)
        local state=service:read()
        if state then return state[kind..'Max']-state[kind..'Used'] end
    end
    function api.pointsUsed() return metric('pointsUsed') end
    function api.pointsMax() return metric('pointsMax') end
    function api.pointsRemaining() return remaining('points') end
    function api.slotsUsed() return metric('slotsUsed') end
    function api.slotsMax() return metric('slotsMax') end
    function api.slotsRemaining() return remaining('slots') end
    function api.active() return metric('names') or {} end
    function api.pointCost(name) return planner.cost(service:resolve(name)) end
    function api.pointsRequired(names)
        if type(names)~='table' then return end
        local seen,total={},0
        for _,name in ipairs(names) do
            local spell=service:resolve(name)
            local cost=planner.cost(spell)
            if not cost then return end
            if not seen[spell.id] then
                seen[spell.id]=true
                total=total+cost
            end
        end
        return total
    end
    function api.isSet(name)
        local spell=service:resolve(name)
        local state=service:read()
        return not not (state and spell and state.assigned[spell.id])
    end
    function api.canSet(name)
        local state=service:read()
        if not state then return false end
        local spell=service:resolve(name)
        if planner.unavailable(state,spell,service.ffxi.get_spells() or {}) then return false end
        return state.assigned[spell.id]~=nil or (state.slotsUsed<state.slotsMax
            and state.pointsUsed+spell.blu_points<=state.pointsMax)
    end
    function api.ready() return service:ready() and service:read()~=nil end
    return api
end
