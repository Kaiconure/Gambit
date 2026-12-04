-- Small per-submission records fed by the shared self-action packet observations.
-- No dependency on configured event rules or context construction.
local Wait={}
local weaponResult=require('./lib/weapon-skill-result')
Wait.result=weaponResult.summary
local pending={}
function Wait.register(record,kind,id,target,now)
    record.kind,record.id,record.target_id,record.created_at=kind,id,target,now
    pending[record]=true
end
function Wait.release(record)
    pending[record]=nil
end
function Wait.hasPending(kind)
    for record in pairs(pending) do
        if record.kind == kind and not record.outcome and not record.abandoned then return true end
    end
    return false
end
function Wait.clear(outcome,now)
    for record in pairs(pending) do
        record.outcome=record.outcome or outcome
        record.completed_at=record.completed_at or now
        record.abandoned=true
    end
end
function Wait.observe(observation,now)
    for record in pairs(pending) do
        if record.sent_at and not record.outcome and not record.abandoned and now>=record.sent_at then
            local targetResult
            if observation.kind=='weapon_skill' then
                targetResult=weaponResult.find(observation.results,record.target_id)
            end
            local matches=observation.kind==record.kind and
                (observation.id==record.id or (observation.id==nil and record.started_at) or
                    (record.kind=='job_ability' and record.id==123 and observation.resource and observation.resource.type=='CorsairRoll')) and
                (targetResult or observation.target_id==record.target_id or (observation.id==nil and record.started_at))
            if record.kind=='ranged_attack' then
                -- Ranged start/interruption can be observed without a usable target.
                local target=observation.target_id
                matches=observation.kind=='ranged_attack'
                    and (target==record.target_id or
                        ((target==nil or target==0) and (observation.phase=='mid' or record.started_at)))
            end
            if matches then
                if observation.phase=='mid' then record.started_at=record.started_at or now
                else
                    record.outcome=targetResult and targetResult.outcome or observation.outcome
                    if observation.kind=='weapon_skill' then
                        weaponResult.apply(record,observation.results,record.target_id)
                    end
                    record.completed_at=now
                end
            elseif observation.phase=='mid' and record.kind~='ranged_attack' then
                record.outcome='superseded'; record.completed_at=now
            end
        end
    end
end
-- Target-specific messages still lack action identity, so require a sole dispatch on that target.
function Wait.reject(kind,now,targetId)
    local candidate
    for record in pairs(pending) do
        if record.sent_at and not record.outcome and not record.abandoned and
            ((targetId and record.target_id==targetId) or (not targetId and (not kind or record.kind==kind))) then
            if candidate then return end
            candidate=record
        end
    end
    -- Untyped messages cannot distinguish a rejected shot from another action
    -- while the shot is winding up. The ranged start/result deadlines still apply.
    if candidate and ((kind and candidate.kind==kind) or (not kind and candidate.kind~='ranged_attack')) then
        candidate.outcome='failed'; candidate.completed_at=now
    end
end
function Wait.run(record,policy,clock,sleep)
    local began=clock()
    while true do
        local now=clock()
        if record.outcome then break end
        if policy.target_available and not policy.target_available(record.target_id) then
            record.outcome='target_unavailable'
            break
        end
        if not record.sent_at then
            if now-began>=10 then record.outcome='dispatch_timeout'; break end
        elseif not record.started_at and (policy.start or policy.start_timeout) then
            if now-record.sent_at >= (policy.start_timeout or 2) then record.outcome='start_timeout'; break end
        elseif now >= (record.started_at or record.sent_at) + policy.result_timeout then
            record.outcome='result_timeout'; break
        end
        sleep(0.1)
    end
    record.abandoned=record.outcome~='completed' and record.outcome~='interrupted'
    Wait.release(record)
    local success=record.outcome=='completed'
    -- Readiness policy is separate from observation: retain spell recovery,
    -- ability-specific minimum pacing, and a small JA/WS result safety margin.
    if record.outcome=='completed' or record.outcome=='interrupted' then
        local untilTime=math.max((record.completed_at or clock())+(policy.padding or 0),
            (record.sent_at or began)+(policy.minimum or 0))
        if untilTime>clock() then sleep(untilTime-clock()) end
    end
    return success,Wait.result(record)
end
return Wait
