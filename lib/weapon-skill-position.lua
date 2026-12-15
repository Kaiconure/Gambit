local position = {}

-- Resource ranges understate ordinary melee reach. Keep the longer reach
-- of exceptional skills such as Mistral Axe.
function position.inRange(skill, target)
    if skill.targets and skill.targets.Self then return true end
    if not target or type(target.distance) ~= 'number' then return false end
    local ranged = skill.skill == 25 or skill.skill == 26
    local limit = ranged and 20 or math.max(6, skill.range or 0)
    return target.distance <= limit
end

-- Windower reports squared center distance. Match the context's distance
-- convention when refreshing a target after a skillchain wait or a turn.
function position.liveTarget(skill, mob, me, raw)
    if not mob or not mob.valid_target or mob.hpp == 0 or type(mob.distance) ~= 'number' then return end
    local distance = math.sqrt(mob.distance)
    if not raw then
        distance = math.max(0, distance - ((mob.model_size or 0) + (me.model_size or 0)) * 0.75)
    end
    if position.inRange(skill, {distance=distance}) then return mob end
end

return position
