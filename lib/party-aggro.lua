local json = require('./lib/jsonlua')
local isSharedClaimScenario = require('./lib/party-info').isSharedClaimScenario
local aggro = {}
local prefix = 'gbt-party-aggro-v1 '
local lifetime, refreshInterval, batchInterval, batchSize = 15, 4, 0.25, 20
local sightings, pending, reported, cleared = {}, {}, {}, {}
local direct, directPending, directReported = {}, {}, {}
local knownClaims = {}
local zone, nextBatch
local tracing, previousPanel, traceClears
local terminalStatusReason = 'enemy dead or despawning'

function aggro.enhancedActive(settings, currentZone, player)
    return not not (settings and settings.enhancedAggroDetection and not isSharedClaimScenario(currentZone,player))
end

function aggro.reset()
    sightings, pending, reported, cleared = {}, {}, {}, {}
    direct, directPending, directReported = {}, {}, {}
    knownClaims = {}
    zone, nextBatch = nil, 0
    previousPanel = nil
    traceClears = {}
end

function aggro.setPanelTrace(enabled)
    tracing, previousPanel = enabled, nil
    traceClears = {}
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

local function noteClear(id, reason, timestamp)
    if tracing then traceClears[id]={reason=reason,time=timestamp} end
end

local function clearSighting(id, now, timestamp, reason)
    local record = sightings[id]
    if not record then return end
    noteClear(id,reason,timestamp)
    sightings[id] = nil
    cleared[id] = timestamp
    pending[id] = {cleared_target=record.target, timestamp=timestamp, due=now, clear_reason=reason}
end

local function observerDelay(members, playerId, targetId)
    if playerId == targetId then return 0 end
    local rank = 0
    for id in pairs(members) do
        if id < playerId then rank = rank + 1 end
    end
    return 0.4 + rank * (batchInterval + 0.05)
end

local function observeDirect(id, target, members, playerId, now, timestamp)
    local prior = direct[id]
    local member = members[target] and target or nil
    local clearedTarget = not member and prior and prior.target
    if not member and not clearedTarget then return end

    local record = {target=member, cleared_target=clearedTarget or nil, timestamp=timestamp, localHit=true}
    direct[id] = record
    local last, queued = directReported[id], directPending[id]
    if member and last and last.target == member and now - last.time < refreshInterval then
        directPending[id] = nil
    else
        record.due = queued and queued.target == member and queued.due
            or (member and math.max(now + observerDelay(members, playerId, member), last and last.time + 1 or 0) or now)
        directPending[id] = record
    end
end

local function receiveDirect(id, record, members, now, timestamp)
    if type(record) ~= 'table' or type(record.timestamp) ~= 'number'
        or record.timestamp > timestamp or timestamp - record.timestamp >= lifetime then return end
    local target, clearedTarget = record.target, record.cleared_target
    if target ~= nil then
        if type(target) ~= 'number' or not members[target] or clearedTarget ~= nil then return end
    elseif type(clearedTarget) ~= 'number' or not members[clearedTarget] then
        return
    end
    local prior = direct[id]
    if prior and record.timestamp < prior.timestamp then return end
    local sameSecond = prior and record.timestamp == prior.timestamp
    if sameSecond and (prior.localHit or target ~= nil)
        and (target ~= prior.target or clearedTarget ~= prior.cleared_target) then return end
    if not sameSecond or not prior.localHit then
        direct[id] = {target=target, cleared_target=clearedTarget, timestamp=record.timestamp}
    end
    local queued = directPending[id]
    if queued and queued.timestamp <= record.timestamp and queued.target == target
        and queued.cleared_target == clearedTarget then
        directPending[id] = nil
    end
    directReported[id] = {target=target, time=now}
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
    -- Ordinary melee and ranged attacks identify one primary target. A spell
    -- or ability can pick a scripted target or report just one AoE victim.
    if category == 1 or category == 2 then
        observeDirect(id, target, members, player.id, now, timestamp)
    end
    if not members[target] then
        clearSighting(id, now, timestamp, ('action category %d targeted non-party entity %d'):format(category,target))
        return
    end

    cleared[id] = nil
    traceClears[id] = nil
    local detail = targets[1].actions and targets[1].actions[1]
    sightings[id] = {target=target, timestamp=timestamp, localHit=true,
        category=category, message=detail and detail.message}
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
            local localMob = entry.clear_reason == terminalStatusReason and windower.ffxi.get_mob_by_id(id)
            -- A remote despawn can reflect that client's view of a moving mob.
            local stillEngaged = localMob and localMob.valid_target and localMob.spawn_type == 16
                and localMob.status == 1 and (localMob.hpp or 0)>0 and not localMob.charmed
            if not stillEngaged or (entry.direct and entry.direct.target) then
                receiveDirect(id, entry.direct, members, now, timestamp)
            end
            if members[entry.cleared_target] and timestamp - entry.timestamp < lifetime then
                if not stillEngaged and (not prior or entry.timestamp >= prior.timestamp) then
                    if prior then
                        local reason = ('clear reported by party client %d'):format(batch.reporter)
                        if tracing and type(entry.clear_reason)=='string' then
                            reason=reason..': '..entry.clear_reason:sub(1,120)
                        end
                        noteClear(id,reason,timestamp)
                    end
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
                        traceClears[id] = nil
                        sightings[id] = {target=entry.target, timestamp=entry.timestamp, reporter=batch.reporter,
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

local function enemyById(ffxi, id)
    local mob = ffxi.get_mob_by_id(id)
    if mob and mob.spawn_type == 16 then return mob end
end

local function invalidSighting(mob, members, partyInfo, age)
    if mob.status == 2 or mob.status == 3 then return terminalStatusReason end
    if not mob.valid_target then return false end
    local claim = mob.claim_id or 0
    if mob.hpp == 0 or mob.charmed then return 'enemy dead or charmed' end
    if claim ~= 0 and not members[claim] and not (partyInfo and partyInfo:canShareClaim(claim)) then
        return ('outside claim %d'):format(claim)
    end
    if mob.status == 0 and claim == 0 and age >= 2 then return 'enemy reported idle and unclaimed' end
end

local function retainsClaimEvidence(mob, partyInfo)
    if not mob or not mob.valid_target or mob.spawn_type~=16 or mob.status~=1
        or (mob.hpp or 0)<=0 or mob.charmed then return false end
    local claim=mob.claim_id or 0
    return claim==0 or (partyInfo and partyInfo:canShareClaim(claim))
end

function aggro.tick(windower, now, timestamp, partyInfo)
    if not zone or now < nextBatch then return end
    nextBatch = now + batchInterval
    if not next(sightings) and not next(pending) and not next(reported) and not next(cleared)
        and not next(direct) and not next(directReported) and not next(knownClaims) then return end
    local player = windower.ffxi.get_player()
    if not player then return end
    local members = partyMembers(windower.ffxi, player)
    for id in pairs(knownClaims) do
        if not retainsClaimEvidence(enemyById(windower.ffxi,id),partyInfo) then knownClaims[id]=nil end
    end
    if tracing then
        for id, clear in pairs(traceClears) do
            if timestamp - clear.time >= lifetime then traceClears[id]=nil end
        end
    end
    for id, record in pairs(sightings) do
        if not fresh(record, timestamp) or not members[record.target] then
            noteClear(id, not fresh(record,timestamp) and 'sighting expired' or 'target left the party roster',timestamp)
            sightings[id], pending[id] = nil, nil
        else
            local mob = enemyById(windower.ffxi, id)
            local invalid = mob and invalidSighting(mob, members, partyInfo, timestamp - record.timestamp)
            if invalid then
                clearSighting(id, now, timestamp,invalid)
            elseif mob and mob.valid_target and mob.hpp and mob.hpp > 0 and mob.status == 1 then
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
    local entries, entriesById = {}, {}
    for id, record in pairs(pending) do
        if not members[record.target or record.cleared_target] or not fresh(record, timestamp) then
            pending[id] = nil
        elseif record.due <= now then
            entries[#entries + 1] = {id=id, timestamp=record.timestamp,
                target=not record.confirmed_at and record.target or nil,
                confirmed_target=record.confirmed_at and record.target or nil,
                confirmed_at=record.confirmed_at, cleared_target=record.cleared_target, clear_reason=record.clear_reason}
            entriesById[id] = entries[#entries]
            local last = reported[id]
            reported[id] = {target=record.target, time=now, timestamp=latest(record),
                hitAt=record.target and not record.confirmed_at and record.timestamp
                    or (last and last.target==record.target and last.hitAt)}
            pending[id] = nil
            if #entries == batchSize then break end
        end
    end
    for id, record in pairs(direct) do
        -- Keep the last attack until contrary evidence. Clears only need to
        -- outlive any older reports still eligible for IPC delivery.
        if not members[record.target or record.cleared_target]
            or (not record.target and timestamp - record.timestamp >= lifetime) then
            direct[id], directPending[id] = nil, nil
        elseif record.target and not sightings[id] then
            -- A scripted action can clear the broader sighting while the
            -- direct attack still has evidence of its own.
            local mob = enemyById(windower.ffxi, id)
            if mob and invalidSighting(mob, members, partyInfo, timestamp - record.timestamp) then
                observeDirect(id, nil, members, player.id, now, timestamp)
            end
        end
    end
    for id, record in pairs(directReported) do
        if now - record.time >= lifetime then directReported[id] = nil end
    end
    for id, record in pairs(directPending) do
        local entry = entriesById[id]
        if timestamp - record.timestamp >= lifetime then
            directPending[id] = nil
        elseif record.due <= now and (entry or #entries < batchSize) then
            if not entry then
                entry = {id=id, timestamp=record.timestamp}
                entries[#entries + 1] = entry
            end
            entry.direct = {target=record.target, cleared_target=record.cleared_target, timestamp=record.timestamp}
            directReported[id] = {target=record.target, time=now}
            directPending[id] = nil
        end
    end
    if #entries > 0 then
        windower.send_ipc_message(prefix .. json.stringify({zone=zone, reporter=player.id, entries=entries}))
    end
end

function aggro.directTarget(id)
    local record = direct[id]
    return record and record.target
end

function aggro.directTargets()
    local id
    return function()
        local target
        repeat
            id = next(direct, id)
            if id then target = aggro.directTarget(id) end
        until not id or target
        return id, target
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
local function evidence(mob, partyInfo, timestamp, clearOutsideClaim, retainClaims)
    local claim = mob.claim_id or 0
    if claim > 0 then
        local source = partyInfo:isMember(claim) and 'party claim'
            or (partyInfo:canShareClaim(claim) and 'shared claim')
        if source then
            if retainClaims and retainsClaimEvidence(mob,partyInfo) then knownClaims[mob.id]=claim end
            return source,claim
        end
        knownClaims[mob.id]=nil
        if clearOutsideClaim then clearSighting(mob.id, os.clock(), timestamp, ('outside claim %d'):format(claim)) end
    else
        local record = currentSighting(mob.id, partyInfo, timestamp)
        if record then
            return latest(record) > record.timestamp and 'live confirmation' or 'recent hit',
                record.target, lifetime - (timestamp - latest(record))
        end
        if retainClaims and knownClaims[mob.id] and retainsClaimEvidence(mob,partyInfo) then
            return 'retained claim',knownClaims[mob.id]
        end
    end
end

function aggro.eligible(mob, partyInfo, timestamp)
    return evidence(mob, partyInfo, timestamp, true, true) ~= nil
end

-- Pass false for a live claim-only list, even when enhanced tracking is inactive.
-- Targeting settings optionally limit the claim-only list to local targeting range.
function aggro.list(ffxi, partyInfo, timestamp, enhanced, settings, includeIdle, sharedScenario)
    enhanced = not sharedScenario and enhanced ~= false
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
    local function addEntry(entry, sighting)
        if sighting then
            entry.observed_age = timestamp - sighting.timestamp
            entry.observed_category = sighting.category
            entry.observed_message = sighting.message
            entry.observer_name = actorName(sighting.reporter) or sighting.reporter
        end
        result[#result + 1] = entry
    end
    local function addVisible(mob)
        visible[mob.id] = true
        if mob.spawn_type ~= 16 or not (mob.status == 1 or (includeIdle and mob.status == 0))
            or not mob.hpp or mob.hpp <= 0 or mob.charmed then return end
        if limitRange and not aggro.inLocalRange(mob, me, settings) then return end
        local claimId=(mob.claim_id or 0)>0 and mob.claim_id or nil
        if not enhanced and not claimId and not (sharedScenario and mob.status==1) then return end
        local source, relatedId, remaining = evidence(mob, partyInfo, timestamp, false, enhanced)
        if sharedScenario and mob.status==1 and not claimId then
            source, relatedId, remaining = 'shared aggro', nil, nil
        end
        if source then
            local sighting=currentSighting(mob.id,partyInfo,timestamp)
            local targetId=sighting and sighting.target
            addEntry({id=mob.id, name=mob.name, source=source, related_id=relatedId,
                target_id=targetId, target_name=actorName(targetId), claim_id=claimId, claim_name=actorName(claimId),
                remaining=remaining, distance=mob.distance and math.sqrt(mob.distance), status=mob.status}, sighting)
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
                        addEntry({id=id, name=mob and mob.name, source='cached hit',
                            target_id=record.target,target_name=actorName(record.target),
                            related_id=record.target, remaining=lifetime - (timestamp - latest(record))}, record)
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
    return result, enhanced, sharedScenario
end

function aggro.tracePanel(entries, ffxi, partyInfo, timestamp, enhanced, settings, log, sharedScenario)
    if not tracing then return end
    local current, added, removed = {}, {}, {}
    local previous = previousPanel or {}
    local function label(entry)
        return ('%s [%d] (%s)'):format(entry.name or 'Unknown mob',entry.id,entry.source)
    end
    for _,entry in ipairs(entries) do
        current[entry.id]=entry
        if not previous[entry.id] then added[#added+1]=label(entry) end
    end
    local before = 0
    local me
    for id,entry in pairs(previous) do
        before=before+1
        if not current[id] then
            local mob=ffxi.get_mob_by_id(id)
            local clear=traceClears[id]
            local reason
            if not mob or not mob.valid_target then
                local record=sightings[id]
                local lostEvidence=clear and clear.reason
                    or (record and not fresh(record,timestamp) and 'sighting expired')
                reason=lostEvidence and (lostEvidence..' (not visible locally)') or 'not visible'
            elseif mob.status~=1 then reason=('status %s'):format(tostring(mob.status))
            elseif not mob.hpp or mob.hpp<=0 or mob.charmed or mob.spawn_type~=16 then reason='invalid enemy'
            else
                if not enhanced then me=me or ffxi.get_mob_by_target('me') end
                if not enhanced and not aggro.inLocalRange(mob,me,settings) then reason='outside panel range'
                else
                    local claim=mob.claim_id or 0
                    reason=evidence(mob,partyInfo,timestamp)
                        or (claim>0 and ('outside claim %d'):format(claim))
                        or (clear and clear.reason)
                        or (entry.claim_id and 'party claim lost with no fresh sighting')
                        or 'no qualifying claim or fresh sighting'
                end
            end
            removed[#removed+1]=label(entry)..' -> '..reason
        end
    end
    previousPanel=current
    if #added==0 and #removed==0 then return end
    log(('Aggro panel %d -> %d (%s)'):format(before,#entries,
        sharedScenario and 'shared aggro' or enhanced and 'EA' or 'claim only'))
    for _,entry in ipairs(removed) do log('Aggro panel removed: '..entry) end
    for _,entry in ipairs(added) do log('Aggro panel added: '..entry) end
end

aggro.reset()
return aggro
