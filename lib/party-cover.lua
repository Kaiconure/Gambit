-- Share only temporary exclusions. Every client still computes ownership
-- from the same sorted roster, including clients with no work of their own.
local cover = {}
local releases = {}
local prefix = 'gbt-cover-v1 '

local function prune(now)
    for key, expiry in pairs(releases) do
        if expiry <= now then releases[key] = nil end
    end
end

local function key(zone, caster, target, action)
    return table.concat({zone, caster, target, action}, ' ')
end

function cover.receive(message, zone, ffxi, now)
    if type(message) ~= 'string' or message:sub(1,#prefix) ~= prefix then return false end
    local z, caster, target, delay, action = message:sub(#prefix+1):match(
        '^(%d+) (%d+) (%d+) ([%d.]+) ([^\r\n]+)$')
    delay = tonumber(delay)
    if tonumber(z) ~= zone or not delay or delay <= 0 or delay > 60 then return true end
    local party = ffxi.get_party() or {}
    local sender, recipient
    for i=0,5 do
        local member = party['p'..i]
        local id = member and (member.mob and member.mob.id or member.id)
        if id == tonumber(caster) then sender = true end
        if id == tonumber(target) then recipient = true end
    end
    if sender and recipient then
        prune(now)
        releases[key(zone,caster,target,action)] = now + delay
    end
    return true
end

function cover.prepare(context, options, resource, effect, now, send)
    local delay = options.retry_delay or 5
    assert(type(delay)=='number' and delay>0 and delay<=60, 'retry_delay must be in (0, 60]')
    local action = (options.spell and 'spell:' or 'ability:') .. resource.name .. ':' .. effect
    local zone, me = context.zone_id or 0, context.me.id
    local attempts = context.session._coverageAttempts or {}
    context.session._coverageAttempts = attempts
    prune(now)
    for id, entry in pairs(attempts) do
        if now >= entry.expires then attempts[id] = nil end
    end
    local function deferred(owner, target)
        local id = key(zone,owner.id,target.id,action)
        if releases[id] then return true end
        local entry = attempts[id]
        if owner.id ~= me or not entry or entry.count < 2 then return false end
        attempts[id] = nil
        -- Check on the next evaluation, after the normal buff update delay.
        if context.hasBuff(target,effect) then return false end
        releases[id] = now + delay
        if send then send(prefix .. table.concat({zone,me,target.id,delay,action}, ' ')) end
        context.log(resource.name .. ' still missing on ' .. target.name ..
            '. Deferring for ' .. delay .. 's.')
        return true
    end
    local function record(target, time)
        local id = key(zone,me,target.id,action)
        local previous = attempts[id]
        attempts[id] = {count=previous and previous.count+1 or 1, expires=time+30}
    end
    local function covered(target)
        if not context.hasBuff(target,effect) then return false end
        local id = key(zone,me,target.id,action)
        attempts[id], releases[id] = nil, nil
        return true
    end
    return deferred, record, covered
end

-- Repeated functions poll even after their own list is empty. Only a
-- decrease in outstanding recipients extends the no-progress deadline.
function cover.monitor(context, name, missing, now, timeout)
    local action = context.action
    if not action._running then return true end
    timeout = timeout or 20
    assert(type(timeout)=='number' and timeout>0, 'coverage_timeout must be positive')
    -- A party slot can temporarily lose its mob when a player moves away.
    -- Do not interpret loss of sight as confirmation of a buff.
    for i=0,5 do
        local slot = 'p'..i
        local member, raw = context[slot], context.party and context.party[slot]
        if member and member.is_player and not member.is_dead and not member.valid_target then
            missing[#missing+1] = member.name
        elseif not member and raw and raw.name and (not raw.zone or raw.zone==context.zone_id) then
            missing[#missing+1] = raw.name
        end
    end
    if #missing == 0 then
        action._partyCover = nil
        return true
    end
    table.sort(missing)
    local state = action._partyCover
    if not state or state.name ~= name or #missing < state.count then
        state = {name=name, count=#missing, deadline=now+timeout}
        action._partyCover = state
    end
    state.missing = table.concat(missing, ', ')
    state.iteration = action._fn_iteration
    state.expired = now >= state.deadline
    return not state.expired
end

return cover
