local inventory=require('./lib/inventory')
local slots={}

-- nil denotes the root. Equipment metadata can contain arbitrary variables.
function slots.insideGear(inGear,key)
    return inGear==nil and key=='gear' or inGear==true and key~='meta'
end

function slots.isSlot(inGear,key)
    return inGear and type(key)=='string' and inventory.get_slot_id_by_name(key)~=nil
end

-- Keep the relative precedence on the set so inventory can apply it after
-- resolving references, fallback candidates, and items the player owns.
function slots.setRangedPrecedence(set, children)
    local range, ammo = children and children.range, children and children.ammo
    if not (range and ammo and range.equipmentSlot and ammo.equipmentSlot) then return end
    local preferred
    if set.range ~= nil and set.ammo ~= nil then
        if range.priority ~= ammo.priority then
            preferred = range.priority > ammo.priority and 2 or 3
        elseif range.rank ~= ammo.rank then
            preferred = range.rank < ammo.rank and 2 or 3
        elseif range.order ~= ammo.order then
            preferred = range.order < ammo.order and 2 or 3
        end
    end
    if set.meta == nil and preferred then set.meta = {} end
    if type(set.meta) == 'table' then set.meta._preferred_ranged_slot = preferred end
end

return slots
