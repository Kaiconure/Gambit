local inventory=require('./lib/inventory')
local slots={}

-- nil denotes the root. Equipment metadata can contain arbitrary variables.
function slots.insideGear(inGear,key)
    return inGear==nil and key=='gear' or inGear==true and key~='meta'
end

function slots.isSlot(inGear,key)
    return inGear and type(key)=='string' and inventory.get_slot_id_by_name(key)~=nil
end

return slots
