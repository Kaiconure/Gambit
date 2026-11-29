local json = require('./lib/jsonlua')
local aggro = {}
local prefix = 'gbt-party-aggro-v1 '
local lifetime, refreshInterval, batchInterval, batchSize = 15, 4, 0.25, 20
local sightings, pending, reported = {}, {}, {}
local zone, nextBatch

function aggro.reset()
    sightings, pending, reported = {}, {}, {}
    zone, nextBatch = nil, 0
end

function aggro.configure(zoneId)
    if zone ~= zoneId then
        aggro.reset()
        zone = zoneId
    end
end

local function partyMembers(ffxi, player)
    local ids = {[player.id] = true}
    local party = ffxi.get_party() or {}
    for _, group in ipairs({'p', 'a1', 'a2'}) do
        for slot = 0, 5 do
            local entry = party[group .. slot]
            local mob = entry and entry.mob
            if mob and mob.id then ids[mob.id] = true end
        end
    end
    return ids
end

function aggro.observe(action, ffxi, now, timestamp)
    if not zone then return end
    local category = action.category
    if category ~= 1 and category ~= 2 and category ~= 4 and category ~= 11 then return end
    local targets = action.targets
    if not targets or #targets ~= 1 then return end
    local mob = ffxi.get_mob_by_id(action.actor_id)
    if not mob or mob.spawn_type ~= 16 or mob.charmed then return end
    local target = targets[1].id
    if not target or target == mob.id then return end
    local player = ffxi.get_player()
    if not player then return end
    local members = partyMembers(ffxi, player)
    local id = mob.id
    if not members[target] then
        if sightings[id] then
            sightings[id] = {target=target, timestamp=timestamp, reporter=player.id}
            pending[id] = nil
        end
        return
    end

    local record = {target=target, timestamp=timestamp, reporter=player.id}
    sightings[id] = record
    local last = reported[id]
    if last and last.target == target and now - last.time < refreshInterval then
        pending[id] = nil
        return
    end
    local queued = pending[id]
    if queued and queued.target == target then
        record.due = queued.due
    else
        -- The target sends first. Other observers stagger by their roster ID rank.
        local delay = 0
        if target ~= player.id then
            local rank = 0
            for member in pairs(members) do
                if member < player.id then rank = rank + 1 end
            end
            delay = 0.4 + rank * (batchInterval + 0.05)
        end
        record.due = math.max(now + delay, last and last.time + 1 or 0)
    end
    pending[id] = record
end

function aggro.receive(windower, message, now, timestamp)
    if type(message) ~= 'string' or message:sub(1, #prefix) ~= prefix then return false end
    if not zone then return true end
    local ok, batch = pcall(json.parse, message:sub(#prefix + 1))
    if not ok or type(batch) ~= 'table' or batch.zone ~= zone
        or type(batch.entries) ~= 'table' or #batch.entries > batchSize then return true end
    local player = windower.ffxi.get_player()
    if not player or batch.reporter == player.id then return true end
    local members = partyMembers(windower.ffxi, player)
    if not members[batch.reporter] then return true end
    for _, entry in ipairs(batch.entries) do
        if type(entry) == 'table' and type(entry.id) == 'number' and members[entry.target]
            and type(entry.timestamp) == 'number' and entry.timestamp <= timestamp
            and timestamp - entry.timestamp < lifetime then
            local prior, queued = sightings[entry.id], pending[entry.id]
            -- Preserve a locally observed target change when timestamps tie.
            if not prior or entry.timestamp > prior.timestamp then
                sightings[entry.id] = {target=entry.target, timestamp=entry.timestamp, reporter=batch.reporter}
            end
            local last = reported[entry.id]
            if (not last or entry.timestamp > last.timestamp)
                and (not queued or (queued.target == entry.target and queued.timestamp <= entry.timestamp)) then
                reported[entry.id] = {target=entry.target, time=now, timestamp=entry.timestamp}
                pending[entry.id] = nil
            end
        end
    end
    return true
end

function aggro.tick(windower, now, timestamp)
    if not zone or now < nextBatch then return end
    nextBatch = now + batchInterval
    for id, record in pairs(sightings) do
        local age = timestamp - record.timestamp
        local mob = age >= 2 and windower.ffxi.get_mob_by_id(id)
        if age >= lifetime or (mob and (mob.hpp == 0 or (mob.status == 0 and (mob.claim_id or 0) == 0))) then
            sightings[id], pending[id] = nil, nil
        end
    end
    for id, record in pairs(reported) do
        if now - record.time >= lifetime then reported[id] = nil end
    end
    if not next(pending) then return end
    local player = windower.ffxi.get_player()
    if not player then return end
    local members = partyMembers(windower.ffxi, player)
    local entries = {}
    for id, record in pairs(pending) do
        if not members[record.target] then
            pending[id] = nil
        elseif record.due <= now then
            entries[#entries + 1] = {id=id, target=record.target, timestamp=record.timestamp}
            reported[id] = {target=record.target, time=now, timestamp=record.timestamp}
            pending[id] = nil
            if #entries == batchSize then break end
        end
    end
    if #entries > 0 then
        windower.send_ipc_message(prefix .. json.stringify({zone=zone, reporter=player.id, entries=entries}))
    end
end

function aggro.inLocalRange(mob, me, settings)
    return me and mob.distance <= settings.maxDistance * settings.maxDistance
        and math.abs(me.z - mob.z) <= settings.maxDistanceZ
end

local function currentSighting(id, partyInfo, timestamp)
    local record = sightings[id]
    if record and timestamp - record.timestamp < lifetime and partyInfo:isMember(record.target) then
        return record
    end
end

-- Claim is checked live so a report cannot override a new outside claim.
local function evidence(mob, partyInfo, timestamp, clearOutsideClaim)
    local claim = mob.claim_id or 0
    if claim > 0 then
        if partyInfo:isMember(claim) then return 'party claim', claim end
        if clearOutsideClaim then sightings[mob.id], pending[mob.id] = nil, nil end
        if partyInfo:canShareClaim(claim) then return 'shared claim', claim end
    else
        local record = currentSighting(mob.id, partyInfo, timestamp)
        if record then return 'recent hit', record.target, lifetime - (timestamp - record.timestamp) end
    end
end

function aggro.eligible(mob, partyInfo, timestamp)
    return evidence(mob, partyInfo, timestamp, true) ~= nil
end

function aggro.list(ffxi, partyInfo, timestamp)
    local result, visible = {}, {}
    if not zone then return result end
    local function addVisible(mob)
        visible[mob.id] = true
        if mob.spawn_type ~= 16 or mob.status ~= 1 or not mob.hpp or mob.hpp <= 0 or mob.charmed then return end
        local source, relatedId, remaining = evidence(mob, partyInfo, timestamp)
        if source then
            result[#result + 1] = {id=mob.id, name=mob.name, source=source, related_id=relatedId,
                remaining=remaining, distance=mob.distance and math.sqrt(mob.distance)}
        end
    end
    for _, mob in pairs(ffxi.get_mob_array() or {}) do
        if mob.id and mob.valid_target then addVisible(mob) end
    end
    for id in pairs(sightings) do
        if not visible[id] then
            local record = currentSighting(id, partyInfo, timestamp)
            if record then
                local mob = ffxi.get_mob_by_id(id)
                if mob and mob.valid_target then
                    addVisible(mob)
                else
                    result[#result + 1] = {id=id, name=mob and mob.name, source='cached hit',
                        related_id=record.target, remaining=lifetime - (timestamp - record.timestamp)}
                end
            end
        end
    end
    table.sort(result, function(a,b)
        local ad,bd = a.distance or math.huge,b.distance or math.huge
        if ad ~= bd then return ad < bd end
        return a.id < b.id
    end)
    return result
end

aggro.reset()
return aggro
