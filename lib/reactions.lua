-- Shared across isolated event contexts. No waits, scheduled action coroutines,
-- or mutations of the legacy suppression counters.
local copy=require('./lib/variable-values').copy
local offensiveMagicExceptions=require('./meta/offensive-magic-exceptions')
local M={}
local deps,holds,sequence,lastTick,lastUnlock,lastFacing,movement
local debugging=false
local previousTurn,previousRetreat
local targetRules,currentTarget,targetDirty,pendingTarget,startHold
function M.setTargetRules(query)
    if targetRules==query then return end
    targetRules=query
    targetDirty=true
end
local function trace(action,hold,detail)
    if not debugging or not deps or not deps.log then return end
    local identity=hold and string.format(' actor=%s(%s) key=%s trigger=%s/%s(%s)',
        hold.actor.name or '?',tostring(hold.actor.id),tostring(hold.options.key or hold.id),
        hold.kind,hold.name or '?',tostring(hold.id)) or ''
    -- Logging must never prevent a turn, release, or movement cleanup.
    pcall(deps.log,'[Gambit reactions] '..action..identity..(detail and (' '..detail) or ''))
end
function M.setDebug(enabled)
    if enabled and not debugging then debugging=true;trace('debug enabled')
    elseif not enabled then debugging=false end
end
function M.clear(reason)
    previousTurn,previousRetreat=nil,nil
    for _,hold in pairs(holds or {}) do trace('end',hold,'reason='..(reason or 'cleared')) end
    if movement and deps and deps.cancelReactionMovement then deps.cancelReactionMovement(movement.jobId) end
    if deps and deps.movement then require('./lib/reaction-movement').reset() end
    if deps and deps.releaseMovement then deps.releaseMovement() end
    movement=nil
    currentTarget=nil
    pendingTarget=nil
    targetDirty=false
    holds={};sequence=sequence or 0;lastTick=nil;lastUnlock=nil;lastFacing=nil
end
M.clear()
function M.attach(options) M.clear('reinitialized');deps=options;debugging=false;targetRules=nil end
local function duration(value,default)
    value=value==nil and default or value
    assert(type(value)=='number' and value>=0 and value<math.huge,'Reaction durations must be finite and nonnegative')
    return value
end
local function key(event,options)
    local prefix=event.kind=='enemy_target' and 'target:' or ''
    return prefix..tostring(event.actor.id)..':'..(options and options.key or (event.kind..':'..tostring(event.id)))
end
local function appliesToTarget(hold, targetId)
    if hold.kind=='enemy_target' then return not targetId or targetId==hold.actor.id end
    if not hold.options.target_only then return true end
    if targetId==nil and deps.targetId then targetId=deps.targetId() end
    return targetId==hold.actor.id
end
-- Only target changes start a hold. A finite timeout must stay expired until
-- the player leaves this target, even if another enemy has the same name.
local function syncTarget(player)
    local mob
    if targetRules and player.status==1 and deps.battleTarget then mob=deps.battleTarget() end
    if mob and (mob.valid_target==false or mob.hpp==0) then mob=nil end
    local same=not mob and not currentTarget or mob and currentTarget
        and mob.id==currentTarget.id and mob.index==currentTarget.index and mob.name==currentTarget.name
    local changed=targetDirty or not same
    if changed then
        for id,hold in pairs(holds) do
            if hold.kind=='enemy_target' then
                trace('end',hold,'reason=battle target changed')
                holds[id]=nil
            end
        end
        targetDirty=false
        currentTarget=mob and {id=mob.id,index=mob.index,name=mob.name}
        pendingTarget=nil
        if mob then
            local event={actor=currentTarget,kind='enemy_target',phase='pre',id=mob.id,name=mob.name}
            pendingTarget={event=event,entries=targetRules(event)}
        end
    end
    if pendingTarget then
        -- Retry only angle rules still waiting for coordinates.
        local retry={}
        for _,entry in ipairs(pendingTarget.entries) do
            if startHold(pendingTarget.event,entry.options) then
                changed=true
            else
                retry[#retry+1]=entry
            end
        end
        pendingTarget.entries=retry
        if #retry==0 then pendingTarget=nil end
    end
    return changed
end
function M.tick(force)
    if not deps then return end
    local now=deps.clock()
    local throttled=not force and lastTick and now-lastTick<0.1
    if throttled and not targetRules and not targetDirty then return end
    if not deps.enabled() then M.clear('automation disabled');return end
    local player=deps.player()
    if not player or (player.vitals and player.vitals.hp==0) then
        M.clear(player and 'player defeated' or 'player unavailable');return
    end
    local changed=(targetRules or targetDirty) and syncTarget(player)
    if throttled and not changed then return end
    lastTick=now
    local chosen
    for id,hold in pairs(holds) do
        local actor=deps.mob(hold.actor.id)
        if hold.zone~=deps.zone() or not actor or actor.index~=hold.actor.index
            or actor.valid_target==false or actor.hpp==0 then
            trace('end',hold,'reason='..(hold.zone~=deps.zone() and 'zone changed'
                or actor and actor.hpp==0 and 'enemy defeated' or 'enemy unavailable or invalid'))
            holds[id]=nil
            if lastFacing and lastFacing.actor.id==hold.actor.id then lastFacing=nil end
        elseif (hold.expires and now>=hold.expires) or (hold.release_at and now>=hold.release_at) then
            trace('end',hold,'reason='..(hold.expires and now>=hold.expires and 'timeout' or 'release wait elapsed'))
            holds[id]=nil
        elseif not hold.options.no_turn and appliesToTarget(hold) and (not chosen or hold.sequence>chosen.sequence) then
            chosen=hold
        end
    end
    local request=M.distanceRequest()
    -- A new emergency supersedes a pending cast, even a cure. Do this once
    -- per transition so later support actions can run from a safe position.
    local turn=chosen and chosen.sequence
    local retreat=request and request.options.movement_priority~=false and request.sequence
    if deps.preempt and ((turn and turn~=previousTurn) or (retreat and retreat~=previousRetreat)) then
        deps.preempt()
    end
    previousTurn,previousRetreat=turn,retreat
    -- Own the entire hold, including safe positions and movement interruptions.
    if M.blocksMovement() and deps.acquireMovement and not deps.acquireMovement() then return end
    if movement and (not request or request.sequence~=movement.sequence) then
        if deps.cancelReactionMovement then deps.cancelReactionMovement(movement.jobId) end
        movement=nil
    end
    if request and not chosen and not movement then deps.cancelMovement() end
    if (chosen or movement) and player.target_locked and (not lastUnlock or now-lastUnlock>=0.5) then
        deps.unlock();lastUnlock=now
    end
    if chosen then
        if not movement then
            deps.cancelMovement()
            deps.faceAway(deps.mob(chosen.actor.id))
        end
        lastFacing=chosen
    elseif lastFacing and not movement then
        deps.restore(lastFacing.actor.id,lastFacing.options.target_only)
        lastFacing=nil
    end
    if deps.movement then require('./lib/reaction-movement').pulse(deps.movement) end
    -- Give the escape driver first opportunity to start or continue a run.
    if not chosen and not movement and request and request.hasMoved and request.options.no_turn
        and deps.faceAfterMovement
        and not require('./lib/reaction-movement').needsMovement(request,deps.movement or deps) then
        deps.faceAfterMovement(deps.mob(request.actor.id))
    end
    if not M.blocksMovement() and deps.releaseMovement then deps.releaseMovement() end
end
function M.immediateMovement() return deps and deps.movement~=nil end
startHold=function(event,options)
    if not deps or not deps.enabled() then return false end
    assert(event and event.actor and event.actor.id and event.kind and event.id,'Face-away requires an enemy event')
    options=copy(options or {})
    require('./lib/reaction-options').validateEnemyMagic(options)
    assert(options.movement_priority==nil or type(options.movement_priority)=='boolean',
        'movement_priority must be a boolean')
    local id=key(event,options)
    local now=deps.clock()
    local timeout=require('./lib/reaction-options').timeout(options.timeout)
    if options.timeout==math.huge then options.timeout='infinity' end
    local wait=duration(options.wait,0.25)
    require('./lib/reaction-options').angle(options)
    if options.distance~=nil then
        duration(options.distance,0)
    end
    -- Repeated readying packets must not extend a live request indefinitely.
    if holds[id] and not holds[id].release_at then return true,false end
    if options.angle~=nil and options.distance==nil then
        local actor=deps.mob(event.actor.id)
        local me=deps.me and deps.me()
        if not actor or not me or actor.x==nil or actor.y==nil or me.x==nil or me.y==nil then return false end
        options.distance=math.sqrt((me.x-actor.x)^2+(me.y-actor.y)^2)
    end
    sequence=sequence+1
    holds[id]={actor=copy(event.actor),kind=event.kind,id=event.id,name=event.name,options=options,
        zone=deps.zone(),expires=timeout and now+timeout or nil,wait=wait,sequence=sequence}
    trace('start',holds[id],string.format('phase=%s bracket=%s no_turn=%s suppress_ws=%s suppress_magic=%s suppress_enemy_magic=%s distance=%s angle=%s wait=%s timeout=%s',
        tostring(event.phase),tostring(not not options.bracket),tostring(not not options.no_turn),
        tostring(not options.allow_weapon_skills),tostring(not options.allow_offensive_magic or options.allow_enemy_magic==false),
        tostring(options.allow_enemy_magic==false),
        tostring(options.distance or 'none'),tostring(options.angle or 'none'),tostring(wait),tostring(timeout or 'infinity')))
    return true,true
end
function M.faceAway(event,options)
    local started,created=startHold(event,options)
    if created then M.tick(true) end
    return started
end
function M.release(event,options)
    if not deps or not event or not event.actor then return false end
    local hold=holds[key(event,options)]
    if not hold then return false end
    if options and options.immediate==true then
        trace('release',hold,'reason=explicit immediate trigger='..tostring(event.name or event.id)..' wait=0')
        hold.release_at=deps.clock()
        M.tick(true)
        return true
    end
    if not hold.release_at then trace('release',hold,'reason=explicit/bracket trigger='..tostring(event.name or event.id)..' wait='..hold.wait) end
    hold.release_at=hold.release_at or (deps.clock()+hold.wait)
    M.tick(true)
    return true
end
function M.observe(event)
    if not deps or event.phase~='post' then return end
    for _,hold in pairs(holds) do
        if not hold.options.bracket and hold.actor.id==event.actor.id and hold.kind==event.kind
            and (hold.id==event.id or (event.id==nil and event.interrupted)) then
            if not hold.release_at then trace('release',hold,'reason='..tostring(event.outcome or (event.interrupted and 'interrupted') or 'completion')..' wait='..hold.wait) end
            hold.release_at=hold.release_at or (deps.clock()+hold.wait)
        end
    end
    M.tick(true)
end
function M.active()
    return next(holds)~=nil
end
function M.blocksMovement(targetId, allowTargetedTurnHold)
    for _,hold in pairs(holds) do
        if (not hold.options.no_turn or hold.options.distance~=nil) and appliesToTarget(hold,targetId)
            and not (allowTargetedTurnHold and targetId and hold.options.target_only and hold.options.distance==nil) then
            return true
        end
    end
    return false
end
function M.distanceRequest()
    local newest
    for _,hold in pairs(holds) do
        if hold.options.distance~=nil and appliesToTarget(hold) and (not newest or hold.sequence>newest.sequence) then newest=hold end
    end
    if not newest then return end
    local selected=newest
    for _,hold in pairs(holds) do
        if hold.actor.id==newest.actor.id and hold.options.distance~=nil and appliesToTarget(hold)
            and hold.options.distance>selected.options.distance then selected=hold end
    end
    return copy(selected)
end
function M.claimMovement(request,jobId)
    local current=M.distanceRequest()
    if not current or current.sequence~=request.sequence then return false end
    if not jobId and deps.preempt and current.options.movement_priority~=false then deps.preempt() end
    if not jobId and deps.player().target_locked and (not lastUnlock or deps.clock()-lastUnlock>=0.5) then
        deps.unlock();lastUnlock=deps.clock()
    end
    movement={sequence=request.sequence,jobId=jobId}
    if jobId then
        for _,hold in pairs(holds) do
            if hold.sequence==request.sequence then hold.hasMoved=true; break end
        end
    end
    return true
end
function M.movementStatus(request,status,distance)
    if not debugging then return end
    for _,hold in pairs(holds) do
        if hold.sequence==request.sequence and hold.debugMovementStatus~=status then
            hold.debugMovementStatus=status
            trace('distance '..status,hold,'minimum='..hold.options.distance..' current='..tostring(distance or '?'))
        end
    end
end
function M.finishMovement(jobId,arrived)
    if movement and movement.jobId==jobId then
        local sequence=movement.sequence
        if deps.cancelReactionMovement then deps.cancelReactionMovement(jobId) end
        movement=nil
        M.tick(true)
        local request=arrived and M.distanceRequest()
        -- Running changes heading even when the forced face-away is disabled.
        if not deps.faceAfterMovement and request and request.sequence==sequence and request.options.no_turn and not lastFacing then
            deps.restore(request.actor.id)
        end
    end
end
function M.suppresses(kind,targetId)
    if targetRules or targetDirty then M.tick() end
    for _,hold in pairs(holds) do
        if appliesToTarget(hold,targetId) then
            if kind=='weapon_skills' and not hold.options.allow_weapon_skills then return true end
            if (kind=='enemy_magic' or kind=='offensive_magic') and hold.options.allow_enemy_magic==false then return true end
            if kind=='offensive_magic' and not hold.options.allow_offensive_magic then return true end
        end
    end
    return false
end
function M.state() return copy(holds) end
function M.blocksActionsWhileMoving()
    if targetRules or targetDirty then M.tick() end
    if not deps or not deps.enabled() then return false end
    for _,hold in pairs(holds) do
        if hold.options.movement_priority~=false and hold.options.distance~=nil and appliesToTarget(hold)
            and (not hold.expires or deps.clock()<hold.expires)
            and (not hold.release_at or deps.clock()<hold.release_at)
            and ((movement and movement.sequence==hold.sequence)
                or require('./lib/reaction-movement').needsMovement(hold,deps.movement or deps)) then
            return true
        end
    end
    return false
end
function M.isStatusOnlySpell(id)
    local exception=offensiveMagicExceptions[id]
    return exception and exception.status_only==true or false
end
function M.isOffensiveSpell(spell)
    local targets=spell and spell.targets
    return targets and targets.Enemy and not offensiveMagicExceptions[spell.id]
        and not targets.Self and not targets.Party and not targets.Ally or false
end
function M.blocksSpell(spell,targetId,legacySuppression)
    local targets=spell and spell.targets
    if not targets or not targets.Enemy then return false end
    if M.isOffensiveSpell(spell) then
        return not not legacySuppression or M.suppresses('offensive_magic',targetId)
    end
    if not M.suppresses('enemy_magic',targetId) then return false end
    if not (targets.Self or targets.Party or targets.Ally) then return true end
    -- Mixed-target spells such as Cure remain selectable until dispatch.
    if not targetId then return false end
    for _,hold in pairs(holds) do
        if hold.actor.id==targetId then return true end
    end
    return deps.isEnemy and deps.isEnemy(targetId) or false
end
function M.blocksAction(kind,resource,targetId)
    if M.blocksActionsWhileMoving() then return true end
    if kind=='weapon_skill' then return M.suppresses('weapon_skills',targetId) end
    return kind=='spell' and M.blocksSpell(resource,targetId)
end
-- Raw definitions remain supported for direct callers. Stock event settings
-- supply a precompiled immutable handle instead.
function M.handle(event,rules,allowStart)
    local query=type(rules)=='function' and rules or require('./lib/reaction-rules').compile(rules)
    local matched=false
    for _,entry in ipairs(query(event)) do
        if entry.operation=='release' then
            matched=M.release(event,entry.options) or matched
        elseif allowStart~=false or entry.options.target_only then
            matched=M.faceAway(event,entry.options) or matched
        else
            trace('start skipped',{actor=event.actor,kind=event.kind,id=event.id,name=event.name,options=entry.options},
                'reason=actor is not the current or fallback battle target')
        end
    end
    return matched
end
return M
