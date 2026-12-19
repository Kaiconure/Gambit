-- One automated action at a time. Equipment delivery and motion sampling
-- advance independently. Nothing here sleeps or drives a movement job.
local M={}
local deps,active,last
local settle=0.25
local maxWait=2

local function sample(now)
    local me=deps.position()
    if not me or not me.x or not me.y then last=nil; return end
    if not last or now-last.sample>settle or last.id~=me.id
        or (me.x-last.x)^2+(me.y-last.y)^2>0.01^2 then
        last={id=me.id,x=me.x,y=me.y,since=now}
    end
    last.sample=now
    return now-last.since
end

function M.release(record)
    if active~=record then return end
    active=nil
    deps.release(record)
end

function M.preempt()
    local record=active
    if not record then return end
    -- A packet already sent still needs normal game outcome/gear handling.
    record.preempted=true
    if not record.sent_at then record.outcome=record.outcome or 'cancelled' end
    M.release(record)
end

function M.reset()
    M.preempt()
    last=nil
end

function M.attach(options)
    M.reset()
    deps=options
end

function M.tick()
    if not deps then return end
    if not deps.enabled() then M.reset();return end
    local now=deps.clock()
    local stationary=sample(now)
    local record=active
    if not record or record.sent_at then return end
    if record.abandoned or record.outcome then M.preempt();return end
    if stationary and stationary>=settle then
        record.still_at=record.still_at or now
    else
        record.still_at=nil
        if now-record.pause_at>=maxWait then M.preempt() end
    end
end

function M.begin(record,valid,hook)
    if not deps or active or not deps.enabled() then return false end
    record.pause_at=deps.clock()
    local stationary=sample(record.pause_at)
    record.stationary=stationary
    if stationary and stationary>=settle then record.still_at=record.pause_at end
    if not hook then
        local ok,job=deps.pause(record)
        if not ok then return false end
        record.followJob=job
    end
    active=record
    -- Called at the front of the equipment queue. false leaves the barrier
    -- in place until the next tick. Cancellation must always unblock it.
    record.ready=function()
        if active~=record then return true end
        record.gear_at=record.gear_at or deps.clock()
        M.tick()
        if active~=record then return true end
        if not record.still_at then return false end
        if not valid() then M.preempt() end
        return true
    end
    return true
end
return M
