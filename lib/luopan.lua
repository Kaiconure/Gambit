-- One local GEO, one Luopan. A Geo spell can complete before the pet
-- appears, and the next summon can reuse the previous pet's server ID.
local luopan = {}
local casting, pending, active, outside
local nextSample = 0
local blaze, compass = 'Blaze of Glory', 'Widened Compass'
local attrition, lasting, shield = 'Ecliptic Attrition', 'Lasting Emanation', 'Dematerialize'

function luopan.reset()
    casting, pending, active, outside = nil, nil, nil, nil
    nextSample = 0
end

local function sync(pet, now)
    if pending and now >= pending.expires then pending = nil end
    if not pet or not pet.id or pet.hpp == 0 then
        active, outside = nil, nil
        return
    end
    if pending or not active or active.id ~= pet.id then
        active = {id=pet.id, buffs=pending and pending.buffs or {}, shieldEnd=pending and pending.shieldEnd}
        pending, outside = nil, nil
    end
    if active.shieldEnd and now >= active.shieldEnd then
        active.buffs[shield], active.shieldEnd = nil, nil
    end
    return active
end

local function snapshot(ffxi)
    local player = ffxi.get_player()
    local buffs = {}
    for _,id in ipairs(player and player.buffs or {}) do
        if id == 569 then buffs[blaze] = true end
        if id == 508 then buffs[compass] = true end
    end
    return buffs
end

function luopan.observe(event, ffxi, now)
    local resource = event.resource
    local name = resource and (resource.en or resource.name)
    if event.kind == 'spell' then
        if event.phase == 'mid' then
            casting = nil
            if name and name:match('^Geo%-') then
                casting = {id=event.id, buffs=snapshot(ffxi), expires=now+15}
            end
            return
        end
        local cast = casting
        casting = nil
        if event.outcome ~= 'completed' or not name or not name:match('^Geo%-') then return end
        local buffs = cast and cast.id == event.id and now < cast.expires and cast.buffs or snapshot(ffxi)
        active, outside = nil, nil
        pending = {buffs=buffs, expires=now+5}
        sync(ffxi.get_mob_by_target('pet'), now)
    elseif event.kind == 'job_ability' and event.outcome == 'completed' then
        if name == 'Full Circle' or name == 'Radial Arcana' or name == 'Mending Halation'
            or name == 'Concentric Pulse' then
            luopan.reset()
        elseif name == attrition or name == lasting or name == shield then
            local pet = sync(ffxi.get_mob_by_target('pet'), now) or pending
            if pet then
                pet.buffs[name] = true
                if name == shield then pet.shieldEnd = now + (resource.duration or 60) end
            end
        end
    end
end

-- Movement, casting and higher-priority actions can delay the next rule check.
function luopan.tick(ffxi, now)
    if not (active or pending) or now < nextSample then return end
    nextSample = now + 0.1
    local pet = ffxi.get_mob_by_target('pet')
    if not sync(pet, now) or not outside then return end
    local target = ffxi.get_mob_by_id(outside.id)
    if not target or not target.valid_target or target.hpp == 0 or
        not (pet.x and pet.y and target.x and target.y) or
        (pet.x-target.x)^2 + (pet.y-target.y)^2 <= outside.radius^2 then
        outside = nil
    end
end

local function delayFor(options, buffs)
    local enhanced = options.enhanced_dismiss_delay or 15
    if buffs[blaze] and buffs[attrition] then return options.combined_dismiss_delay or enhanced end
    if buffs[blaze] or buffs[compass] or buffs[shield] then return enhanced end
    if buffs[attrition] then return options.attrition_dismiss_delay or enhanced end
    if buffs[lasting] then return options.lasting_dismiss_delay or enhanced end
    return options.dismiss_delay or 3
end

function luopan.attach(context, clock)
    clock = clock or os.clock
    if outside and context.actionType ~= 'function' and
        (context.actionType ~= 'battle' or not context.bt or context.bt.id ~= outside.id) then
        outside = nil
    end
    local function options()
        local geo = context.vars.geomancy
        return geo and geo.luopan or {}
    end
    local function current()
        if not context.pet then return end
        return sync(context.pet, clock())
    end
    context.luopanHasEnhancement = function(name)
        local pet = current()
        return pet ~= nil and pet.buffs[name] == true
    end
    context.luopanEnhanced = function()
        local pet = current()
        return pet ~= nil and next(pet.buffs) ~= nil
    end
    context.luopanRadius = function()
        local pet = current()
        if not pet then return nil end
        local config = options()
        return pet.buffs[compass] and (config.widened_radius or 12) or (config.radius or 6)
    end
    context.luopanOutOfRange = function(target, delay)
        local radius = context.luopanRadius()
        local distance = radius and target and target.id and context.distanceBetween(context.pet, target)
        if not distance or target.valid_target == false or target.is_dead or distance <= radius then
            outside = nil
            return false
        end
        local now = clock()
        if not outside or outside.id ~= target.id or outside.radius ~= radius then
            outside = {id=target.id, radius=radius, since=now}
        end
        return now - outside.since >= (delay or delayFor(options(), active.buffs))
    end
end

return luopan
