local position = {}

local function finite(value)
    return type(value) == 'number' and math.abs(value) < math.huge
end

function position.byId(id, zone)
    local record = globals and globals.ipc_positions and globals.ipc_positions[tostring(id)]
    if type(record) == 'table' and record.id == id and type(zone) == 'number'
        and zone > 0 and record.zone == zone
        and finite(record.x) and finite(record.y) and finite(record.t)
        and os.clock() - record.t <= 10 then
        return record
    end
end

function position.byName(name, zone)
    if type(name) ~= 'string' then return end
    local key = name:lower()
    for _, record in pairs(globals and globals.ipc_positions or {}) do
        if type(record) == 'table' and type(record.name) == 'string' and record.name:lower() == key then
            local fresh = position.byId(record.id, zone)
            if fresh then return fresh end
        end
    end
end

function position.apply(entity, mob, origin, zone)
    local live = mob and mob.valid_target and mob
    local source
    if live and finite(live.x) and finite(live.y) then
        source = live
        entity.position_source = live.has_overrides and 'ipc' or 'windower'
    else
        source = position.byId(entity.id, zone)
        entity.position_source = source and 'ipc' or nil
    end
    entity.has_position = source ~= nil
    entity.x, entity.y = source and source.x, source and source.y
    entity.z = source and finite(source.z) and source.z or nil
    local distance
    if live and (source == live or not source) and finite(live.distance) and live.distance >= 0 then
        distance = math.sqrt(live.distance)
    elseif source and origin and finite(origin.x) and finite(origin.y) then
        local dx, dy = source.x - origin.x, source.y - origin.y
        distance = math.sqrt(dx * dx + dy * dy)
    end
    entity.distance = distance
end

return position
