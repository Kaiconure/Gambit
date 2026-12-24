local selectors = require('./lib/target-selectors')
local storms = {}

function storms.attach(context)
    context.selectStorm = function(config)
        if not config or config.disabled then return end
        local spells = context.vars.storm_spells
        local claimed = {}
        local function selectFrom(rule)
            if type(rule) ~= 'table' or type(rule.element) ~= 'string' then return end
            local family = spells and spells[rule.element:lower()]
            if not family or not rule.targets then return end
            local ready
            for _, member in ipairs(selectors.orderedMembers(context, rule.targets)) do
                if member.is_participant and not claimed[member] then
                    -- Keep the first assignment even while its spell is cooling down or active.
                    claimed[member] = true
                    if ready == nil then ready = not not context.canUseSpell(family) end
                    if ready and not context.hasEffectOf(member, context.spell) then
                        context.member = member
                        return true
                    end
                end
            end
        end
        for _, rule in ipairs(config.assignments or {}) do
            if selectFrom(rule) then return true end
        end
        return selectFrom(config)
    end
end

return storms
