local json = require('./lib/jsonlua')
local aggro = {}
local prefix = 'gbt-party-aggro-v1 '
local lifetime, refreshInterval, batchInterval, batchSize = 15, 4, 0.25, 20
local sightings, pending, reported, cleared = {}, {}, {}, {}
local zone, nextBatch

local sharedActivityBuffs = {
    [143]=true, -- Level Restriction
    [254]=true, -- Battlefield
    [511]=true, -- Reive Mark
    [603]=true, -- Elvorseal
}

function aggro.enhancedActive(settings, currentZone, player)
    if not settings or not settings.enhancedAggroDetection then return false end
    -- Base Walk of Echoes allows shared claims and is not marked as layered.
    if currentZone and (currentZone.is_layered or currentZone.id == 182) then return false end
    for _, buff in ipairs(player and player.buffs or {}) do
        if sharedActivityBuffs[buff] then return false end
    end
    return true
end

function aggro.reset()
    sightings, pending, reported, cleared = {}, {}, {}, {}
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

local function latest(record)
    return record.confirmed_at or record.timestamp
end

local function fresh(record, timestamp)
    return record and timestamp - latest(record) < lifetime
end

local function clearSighting(id, now, timestamp)
    local record = sightings[id]
    if not record then return end
    sightings[id] = nil
    cleared[id] = timestamp
    pending[id] = {cleared_target=record.target, timestamp=timestamp, due=now}
end

local function observerDelay(members, playerId, targetId)
    if playerId == targetId then return 0 end
    local rank = 0
    for id in pairs(members) do
        if id < playerId then rank = rank + 1 end
    end
    return 0.4 + rank * (batchInterval + 0.05)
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
        clearSighting(id, now, timestamp)
        return
    end

    cleared[id] = nil
    sightings[id] = {target=target, timestamp=timestamp, localHit=true}
    local last = reported[id]
    if last and last.target == target and now - last.time < refreshInterval then
        pending[id] = nil
        return
    end
    local queued = pending[id]
    -- The target sends first. Other observers stagger by their roster ID rank.
    local due = queued and queued.target == target and queued.due
        or math.max(now + observerDelay(members, player.id, target), last and last.time + 1 or 0)
    pending[id] = {target=target, timestamp=timestamp, due=due}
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
        if type(entry) == 'table' and type(entry.id) == 'number' and type(entry.timestamp) == 'number'
            and entry.timestamp <= timestamp then
            local id = entry.id
            local prior, queued = sightings[id], pending[id]
            local target = entry.confirmed_target or entry.target
            if members[entry.cleared_target] and timestamp - entry.timestamp < lifetime then
                if not prior or entry.timestamp >= prior.timestamp then
                    sightings[id], pending[id], reported[id] = nil, nil, nil
                    cleared[id] = math.max(cleared[id] or 0, entry.timestamp)
                end
            elseif members[target] and (not cleared[id] or entry.timestamp > cleared[id]) then
                local accepted, confirmed = false, entry.confirmed_at
                if confirmed ~= nil then
                    -- A live confirmation only extends evidence already known to this client.
                    if type(confirmed) == 'number' and confirmed >= entry.timestamp and confirmed <= timestamp
                        and fresh(prior, timestamp) and prior.target == target
                        and confirmed >= latest(prior) then
                        prior.confirmed_at = confirmed
                        accepted = true
                    end
                elseif entry.target == target and timestamp - entry.timestamp < lifetime then
                    if not prior or entry.timestamp > prior.timestamp then
                        local confirmation = prior and prior.target == entry.target and prior.confirmed_at
                        sightings[id] = {target=entry.target, timestamp=entry.timestamp,
                            confirmed_at=confirmation and confirmation >= entry.timestamp and confirmation or nil}
                    end
                    accepted = sightings[id].target == target
                end
                local last = reported[id]
                local observedAt = confirmed or entry.timestamp
                if accepted and (not last or observedAt > last.timestamp)
                    and (not queued or (queued.target == target and latest(queued) <= observedAt
                        and (not confirmed or queued.confirmed_at))) then
                    reported[id] = {target=target, time=now, timestamp=observedAt,
                        hitAt=not confirmed and entry.timestamp or (last and last.target==target and last.hitAt)}
                    pending[id] = nil
                end
            end
        end
    end
    return true
end

function aggro.tick(windower, now, timestamp, partyInfo)
    if not zone or now < nextBatch then return end
    nextBatch = now + batchInterval
    if not next(sightings) and not next(pending) and not next(reported) and not next(cleared) then return end
    local player = windower.ffxi.get_player()
    if not player then return end
    local members = partyMembers(windower.ffxi, player)
    for id, record in pairs(sightings) do
        if not fresh(record, timestamp) or not members[record.target] then
            sightings[id], pending[id] = nil, nil
        else
            local mob = windower.ffxi.get_mob_by_id(id)
            local visible = mob and mob.valid_target and mob.spawn_type == 16
            local claim = visible and (mob.claim_id or 0)
            local claimable = claim and (claim == 0 or members[claim]
                or (partyInfo and partyInfo:canShareClaim(claim)))
            if visible and (mob.hpp == 0 or mob.charmed or not claimable
                or (mob.status == 0 and claim == 0 and timestamp - record.timestamp >= 2)) then
                clearSighting(id, now, timestamp)
            elseif visible and mob.hpp and mob.hpp > 0 and mob.status == 1 then
                record.confirmed_at = timestamp
                local last = reported[id]
                if not pending[id] and timestamp > record.timestamp and
                    (not last or now - last.time >= refreshInterval) then
                    local newHit = record.localHit and timestamp - record.timestamp < lifetime
                        and (not last or last.target ~= record.target or record.timestamp > (last.hitAt or -1))
                    pending[id] = {target=record.target, timestamp=record.timestamp,
                        confirmed_at=not newHit and timestamp or nil,
                        due=now + observerDelay(members, player.id, record.target)}
                elseif pending[id] and pending[id].confirmed_at then
                    pending[id].confirmed_at = timestamp
                end
            elseif pending[id] and pending[id].confirmed_at then
                pending[id] = nil
            end
        end
    end
    for id, record in pairs(reported) do
        if now - record.time >= lifetime then reported[id] = nil end
    end
    for id, stamp in pairs(cleared) do
        if timestamp - stamp >= lifetime then cleared[id] = nil end
    end
    local entries = {}
    for id, record in pairs(pending) do
        if not members[record.target or record.cleared_target] or not fresh(record, timestamp) then
            pending[id] = nil
        elseif record.due <= now then
            entries[#entries + 1] = {id=id, timestamp=record.timestamp,
                target=not record.confirmed_at and record.target or nil,
                confirmed_target=record.confirmed_at and record.target or nil,
                confirmed_at=record.confirmed_at, cleared_target=record.cleared_target}
            local last = reported[id]
            reported[id] = {target=record.target, time=now, timestamp=latest(record),
                hitAt=record.target and not record.confirmed_at and record.timestamp
                    or (last and last.target==record.target and last.hitAt)}
            pending[id] = nil
            if #entries == batchSize then break end
        end
    end
    if #entries > 0 then
        windower.send_ipc_message(prefix .. json.stringify({zone=zone, reporter=player.id, entries=entries}))
    end
end

function aggro.inLocalRange(mob, me, settings)
    return me and type(me.z) == 'number' and type(mob.z) == 'number'
        and type(mob.distance) == 'number' and mob.distance <= settings.maxDistance * settings.maxDistance
        and math.abs(me.z - mob.z) <= settings.maxDistanceZ
end

local function currentSighting(id, partyInfo, timestamp)
    local record = sightings[id]
    if fresh(record, timestamp) and partyInfo:isMember(record.target) then
        return record
    end
end

-- Claim is checked live so a report cannot override a new outside claim.
local function evidence(mob, partyInfo, timestamp, clearOutsideClaim)
    local claim = mob.claim_id or 0
    if claim > 0 then
        if partyInfo:isMember(claim) then return 'party claim', claim end
        if partyInfo:canShareClaim(claim) then return 'shared claim', claim end
        if clearOutsideClaim then clearSighting(mob.id, os.clock(), timestamp) end
    else
        local record = currentSighting(mob.id, partyInfo, timestamp)
        if record then
            return latest(record) > record.timestamp and 'live confirmation' or 'recent hit',
                record.target, lifetime - (timestamp - latest(record))
        end
    end
end

function aggro.eligible(mob, partyInfo, timestamp)
    return evidence(mob, partyInfo, timestamp, true) ~= nil
end

-- Pass false for a live claim-only list, even when enhanced tracking is inactive.
-- Targeting settings optionally limit the claim-only list to local targeting range.
function aggro.list(ffxi, partyInfo, timestamp, enhanced, settings)
    enhanced = enhanced ~= false
    local result, visible = {}, {}
    if enhanced and not zone then return result, enhanced end
    local limitRange = not enhanced and settings ~= nil
    local me = limitRange and ffxi.get_mob_by_target('me')
    local function actorName(id)
        if not id then return end
        local mob = ffxi.get_mob_by_id(id)
        if mob and mob.name then return mob.name end
        local member = partyInfo:isMember(id)
        return type(member)=='table' and member.name or nil
    end
    local function addVisible(mob)
        visible[mob.id] = true
        if mob.spawn_type ~= 16 or mob.status ~= 1 or not mob.hpp or mob.hpp <= 0 or mob.charmed then return end
        if limitRange and not aggro.inLocalRange(mob, me, settings) then return end
        local claimId=(mob.claim_id or 0)>0 and mob.claim_id or nil
        if not enhanced and not claimId then return end
        local source, relatedId, remaining = evidence(mob, partyInfo, timestamp)
        if source then
            local sighting=enhanced and currentSighting(mob.id,partyInfo,timestamp) or nil
            local targetId=sighting and sighting.target
            result[#result + 1] = {id=mob.id, name=mob.name, source=source, related_id=relatedId,
                target_id=targetId, target_name=actorName(targetId), claim_id=claimId, claim_name=actorName(claimId),
                remaining=remaining, distance=mob.distance and math.sqrt(mob.distance)}
        end
    end
    for _, mob in pairs(ffxi.get_mob_array() or {}) do
        if mob.id and mob.valid_target then addVisible(mob) end
    end
    if enhanced then
        for id in pairs(sightings) do
            if not visible[id] then
                local record = currentSighting(id, partyInfo, timestamp)
                if record then
                    local mob = ffxi.get_mob_by_id(id)
                    if mob and mob.valid_target then
                        addVisible(mob)
                    else
                        result[#result + 1] = {id=id, name=mob and mob.name, source='cached hit',
                            target_id=record.target,target_name=actorName(record.target),
                            related_id=record.target, remaining=lifetime - (timestamp - latest(record))}
                    end
                end
            end
        end
    end
    table.sort(result, function(a,b)
        local ad,bd = a.distance or math.huge,b.distance or math.huge
        if ad ~= bd then return ad < bd end
        return a.id < b.id
    end)
    return result, enhanced
end

aggro.reset()
return aggro
