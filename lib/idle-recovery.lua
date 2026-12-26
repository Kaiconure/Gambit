local errors = require('./lib/action-errors')
local recovery = {}
local watch

-- Keep the delay separate from availableAt, which is reset on a scope change.
function recovery.record(context, action, now)
    if watch then watch.last = action end
    if not action.incomplete then
        action._idleFailures = nil
        action._retryAfter = nil
        return
    end
    local failures = action._idleFailures
    if not failures or now - failures.last > 30 or failures.battle ~= context.scopes.battle then
        failures = {count=0, battle=context.scopes.battle}
        action._idleFailures = failures
    end
    failures.last = now
    failures.count = failures.count + 1
    if failures.count >= 3 then
        action._retryAfter = now + 10
        if failures.count == 3 then
            errors.diagnostic(action, 'idle retry', 'Three incomplete attempts. Deferring for 10s. Last result: '
                ..tostring(action._lastOutcome or 'incomplete'))
        end
    end
end

-- Measure stationary time separately from state_time. A long timed route can
-- spend its whole trip in idle without ever being stalled.
function recovery.observe(context, move)
    local options = context.vars and context.vars.waypoints_ex
    local route = options and options._current
    local me = context.me and context.me.mob
    if not route or options._departure_hold or context.bt or not me or not me.x or not me.y or not context.isWaypointRunner() then
        watch = nil
        return
    end
    local now = context.time
    if not watch or watch.route ~= route or watch.battle ~= context.scopes.battle
        or (me.x-watch.x)^2 + (me.y-watch.y)^2 > 1 then
        watch = {route=route, battle=context.scopes.battle, x=me.x, y=me.y,
            reportAt=now + 30 + (tonumber(route.delay) or 0)}
    elseif now >= watch.reportAt then
        watch.reportAt = now + 60
        local key = 'waypoints_ex:'..tostring(options.active)
        local progress = move.waypointProgress[key] or {}
        local job = move.current
        local last = watch.last or {}
        errors.diagnostic(last, 'stationary waypoint runner', string.format(
            '%s at (%.1f, %.1f), state_time=%.1f, next=%s, pendingLeave=%s, movement=%s, available=%s, hook=%s, lastResult=%s',
            key, me.x, me.y, context.state_time, tostring(progress.index), tostring(progress.pendingLeave),
            tostring(job and job.description), tostring(context.movementAvailable()),
            tostring(job and job.runningHook), tostring(last._lastOutcome)))
    end
end

return recovery
