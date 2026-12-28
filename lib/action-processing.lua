local profiling=require('./lib/load-profile')
local actionWait=require('./lib/action-wait')
local actionErrors = require('./lib/action-errors')
local actionPreconditions = require('./lib/action-preconditions')
local variableActionScope = require('./lib/action-variable-scope')
local targetedAction = require('./lib/targeted-action')
local actionCategories = require('./meta/outgoing-action-categories')
local directionality = require('./lib/directionality')
-------------------------------------------------------------------------------
-- ACTION SCHEMA
--
--  Three action types: pull, battle, and idle. The system transitions through them
--  based on current state. Each of these is an array of actions to execute, in
--  ascending priority order. Every cycle, these will be evaluated to determine
--  the first one that's ready (the 'when' piece), and then the associated actions
--  will be performed (the 'commands' piece).
--
-- Actions:
--  - [when] - A conditional that determines if the action will be triggered. This is a string.
--  - [commands] - An array of commands to execute when the condition is met.
--  - [frequency] - If the conditions are met and executed, this action will not be evaluated
--      again until [frequency] seconds has passed.
--  - [delay] - The number of seconds to wait before executing the action. This is measured
--      from the time the current state was entered (pull, battle, idle).
--
-------------------------------------------------------------------------------

function recompileActions()
    actionStateManager.needsRecompile = true
end

function setSkillchain(name, mob)
    if globals.cloud_panel and globals.cloud_panel:enabled() then
        if mob and mob.id then
            local context = actionStateManager:getContext()
            if context then
                if 
                    (context.t and context.t.id and context.t.id == mob.id) or
                    (context.soft_t and context.soft_t.id and context.soft_t.id == mob.id)
                then
                    local ws = actionStateManager:getPartyWeaponSkillInfo(mob)
                    local display = nil
                    if ws and ws.name then
                        display = '%s → %s':format(ws.name, name)
                    else
                        dialog = name
                    end
                    globals.cloud_panel:setText(display)
                end
            end
        end
    end

    actionStateManager:setSkillchain(name, mob)
end

function markMobAbilityStart(mob, ability, targets)
    actionStateManager:setMobAbility(mob, ability, targets)
end

function markMobAbilityEnd(mob)
    actionStateManager:clearMobAbility(mob)
end

-- Presentation stays after event dispatch, retaining the original t/bt scope.
function reportEnemyObservation(observation)
    if not hasVerbosity(VERBOSITY_VERBOSE) then return end
    local spell=observation.kind=='enemy_spell'
    if not spell and (observation.kind~='enemy_ability' or observation.phase~='pre' or not observation.resource) then return end
    local t=windower.ffxi.get_mob_by_target('t')
    local bt=windower.ffxi.get_mob_by_target('bt')
    local actor=observation.actor
    if not ((t and t.id==actor.id) or (bt and bt.id==actor.id)) then return end
    local target=observation.target
    local targetName=target and target.name or '--'
    if spell then
        local resource=observation.resource
        local spellName=resource and (resource.en or resource.name) or 'Spell'
        if observation.phase=='pre' then
            writeVerbose('%s: Casting %s %s %s':format(
                text_mob(actor.name,Colors.verbose),text_spell(spellName,Colors.verbose),
                CHAR_RIGHT_ARROW,text_target(targetName,Colors.verbose)))
        else
            local outcome=observation.outcome or 'completed'
            local summary
            if observation.result_targets then
                summary=require('./lib/combat-report').action(observation.result_targets,resource,text_combat_number,text_red)
            end
            local status=outcome=='completed' and text_green('completed') or text_red(outcome)
            writeVerbose('%s: %s %s':format(text_mob(actor.name,Colors.verbose),
                text_spell(spellName,Colors.verbose),
                summary and (status .. ' ' .. summary) or status))
        end
        return
    end
    writeVerbose('%s: Preparing %s %s %s':format(
        text_mob(actor.name,Colors.verbose),
        text_weapon_skill(observation.resource.name or observation.resource.en,Colors.verbose),
        CHAR_RIGHT_ARROW,
        target and target.spawn_type==SPAWN_TYPE_MOB and text_mob(targetName) or text_player(targetName)))
end

-- Self casting presentation follows lifecycle dispatch.
function reportSelfSpellObservation(observation)
    if not hasVerbosity(VERBOSITY_VERBOSE) then return end
    local spell=observation.resource
    local target=observation.target
    if observation.phase~='mid' then
        spell=spell or observation.previous_spell
        target=observation.previous_target or target
    end
    local result=target and require('./lib/spell-result').find(observation.results,target.id)
    if observation.phase=='mid' then
        if spell then

            local message = 'Casting %s':format(text_spell(spell.name, Colors.verbose))
            if target then
                message = '%s %s %s':format(message, CHAR_RIGHT_ARROW, text_target(target.name, Colors.verbose))
            end
            writeVerbose(message)
        else
            writeVerbose('Casting has started')
        end

    elseif observation.was_casting or (result and result.absorbed) then
        if observation.outcome == 'interrupted' then
            writeVerbose('  %s has %s!':format(
                spell and (text_spell(spell.name, Colors.verbose)) or 'Casting',
                text_red('been interrupted')
            ))
        else
            if target and spell then
                local first_action = result and result.effects and result.effects[1] or observation.detail
                local damage = first_action and first_action.param
                local message_id = first_action and first_action.message and first_action.message % 32768
                local message = message_id and resources.action_messages[message_id] and resources.action_messages[message_id].en
                local fields = fieldsearch(message)

                local entries = observation.results or {{effects={first_action}}}
                local damage_text = require('./lib/combat-report').format(entries, false, text_combat_number, text_red)
                if not damage_text and damage then
                    if fields.status then
                        local status = resources.buffs[damage]
                        if status then
                            damage_text = '(' .. text_buff(status.name) .. ')'
                        end
                    elseif damage > 0 then
                        damage_text = 'for ' .. text_number(compress_number(damage), Colors.verbose)
                    end
                end
                if damage_text and string.find(message or '', 'Magic Burst!', 1, true) then
                    damage_text = damage_text .. text_green(' Magic Burst!')
                end

                writeVerbose('  Completed! %s %s %s %s':format(
                        text_spell(spell.name, Colors.verbose),
                        CHAR_RIGHT_ARROW,
                        text_target(target.name, Colors.verbose),
                        damage_text or ''
                    ))
            end
        end

    end
end

function setPartyWeaponSkill(actor, skill, mob)
    if globals.cloud_panel and globals.cloud_panel:enabled() then
        if skill and mob and mob.id then
            local context = actionStateManager:getContext()
            if context then
                if 
                    (context.t and context.t.id and context.t.id == mob.id) or
                    (context.soft_t and context.soft_t.id and context.soft_t.id == mob.id)
                then
                    globals.cloud_panel:setText(skill.name)
                end
            end
        end
    end

    actionStateManager:setPartyWeaponSkill(actor, skill, mob)
end

--------------------------------------------------------------------------------------
-- Executes an action command. Spells should use sendSpellCastingCommand instead, as
-- it will take into account traits such as Fast Cast as well as spell interruption.
--
function sendActionCommand(
    command,            -- The command to execute
    context,            -- The context we're working under
    commandDuration,    -- The amount of time the command is expected to take. If greater than 0, the thread is slept for this time.
    pauseFollow,        -- Whether follows should be paused during execution
    durationType        -- Set how to handle the specified duration
)
    if require('./lib/reactions').blocksActionsWhileMoving() then return false end
    if durationType then
        writeDebug("Warning: Duration type value provided: " .. tostring(durationType))
    end

    -- How to handle the duration
    durationType = durationType or 0

    -- Overall sleep time
    commandDuration = math.max(tonumber(commandDuration) or 0, 0)

    -- If we're not pausing the follow, we'll at least stop the smart move component
    -- from thinking we're stuck while performing this action
    if not pauseFollow then
        smartMove:resetJitter()
    end

    local movementJob = pauseFollow and smartMove:cancelJob()
    if type(command) == 'function' then
        if command() == false then
            if movementJob then smartMove:reschedule(movementJob) end
            if context and context.action then
                context.action.complete = false
                context.action.incomplete = true
            end
            return false
        end
    elseif command and command ~= '' then
        if settings.verbosity >= VERBOSITY_TRACE then
            writeTrace(string.format('Sending %s', colorize(Colors.magenta, command, Colors.trace)))
        end
        windower.send_command(command)
    end

    if commandDuration > 0 then
        coroutine.sleep(commandDuration)        
    end

    -- Kick the movement job back on, if any
    if movementJob then
        smartMove:reschedule(movementJob)
    elseif not pauseFollow then
        -- We'll reset jitter again once the command is done
        smartMove:resetJitter()
    end

    -- Maybe see if there's a better way to figure this out dynamically? In either case, spell casting
    -- and ranged attacks have their own dedicated functions which handle this better.
    local complete = true

    -- If the action was interrupted, we'll mark it as incomplete so it can be rescheduled. Refer to
    -- the executeBattleAction function to see how action.incomplete is handled.
    if context and context.action then
        complete = true
        context.action.complete = true
        context.action.incomplete = false
    end

    return complete
end

local function rangedTargetAvailable(target)
    return target and target.valid_target and target.hpp ~= 0
        and target.status ~= 2 and target.status ~= 3
end

local function prepareRangedAttack(targetId)
    if require('./lib/reactions').blocksMovement() then return false end
    if not rangedTargetAvailable(windower.ffxi.get_mob_by_id(targetId)) then return false end
    local hook = smartMove.current and smartMove.current.runningHook and smartMove.current
    local followJob
    if hook then
        -- The hook runs on the movement worker, which cannot wait for itself to stop.
        if smartMove.cancel or smartMove.shutting_down then return false end
        windower.ffxi.run(false)
    else
        followJob = smartMove:cancelJob()
    end
    local settleTime = 2 / 3
    local deadline = os.clock() + 1.5
    local retryAt
    while true do
        if smartMove.shutting_down or (hook and (smartMove.cancel or smartMove.current ~= hook))
            or require('./lib/reactions').blocksMovement() then return false, followJob end
        local target = windower.ffxi.get_mob_by_id(targetId)
        if not rangedTargetAvailable(target) then return false, followJob end
        local me = windower.ffxi.get_mob_by_target('me')
        if not me then return false, followJob end
        local settling = directionality.turnSettlingTime(settleTime)
        local now = os.clock()
        local remaining = deadline - now
        if settling > 0 then
            if remaining <= 0 then break end
            coroutine.sleep(math.min(settling, remaining))
        elseif (not hook or retryAt) and directionality.facing(me, target, 10) then
            return true, followJob
        elseif remaining <= 0 then
            break
        elseif retryAt and now < retryAt then
            -- Give a late heading update one more read before replacing the turn.
            coroutine.sleep(math.min(retryAt - now, remaining))
        else
            if directionality.faceTarget(target) == nil then return false, followJob end
            retryAt = os.clock() + settleTime + 0.1
        end
    end
    if settings and settings.verbosity >= VERBOSITY_DEBUG then
        writeDebug('Ranged attack skipped because facing could not be confirmed.')
    end
    return false, followJob
end

local function rangedWaitPolicy(duration)
    -- Give a matching result a short grace period when the start is missing.
    return {start_timeout=3,result_timeout=RANGED_ATTACK_DELAY,minimum=1,
        target_available=function(id) return rangedTargetAvailable(windower.ffxi.get_mob_by_id(id)) end,
        padding=type(duration)=='number' and math.max(0,duration) or 1}
end

local function reportRangedOutcome(result)
    if result and result.outcome=='target_unavailable' and result.started then
        actionStateManager:markRangedAttackCompleted(false)
        globals.isRangedAttacking = false
    end
    if result and settings and settings.verbosity >= VERBOSITY_DEBUG then
        writeDebug(('Ranged attack at %s ended with %s.'):format(
            tostring(result.target_id),tostring(result.outcome)))
    end
end

function sendRangedAttackCommand(target, context, waitFor)
    if target == nil or actionStateManager:isActing() then return false end

    local symbol = target.symbol or target
    local selected = windower.ffxi.get_mob_by_target(symbol)
    if not selected or (target.id and target.id ~= selected.id) then return false end
    local ready, followJob = prepareRangedAttack(selected.id)
    local current = ready and windower.ffxi.get_mob_by_target(symbol)
    if not rangedTargetAvailable(current) or current.id ~= selected.id then
        if followJob then smartMove:reschedule(followJob) end
        return false
    end

    -- Construct the actual spell casting command
    local command = 'input /ra <%s>;':format(
        symbol
    )

    local record = {}
    actionWait.register(record,'ranged_attack',0,selected.id,os.clock())
    record.sent_at = os.clock()
    if sendActionCommand(command, context, 0) == false then
        record.outcome = 'failed'
    end
    local complete, result = actionWait.run(record,rangedWaitPolicy(waitFor),os.clock,coroutine.sleep)
    reportRangedOutcome(result)

    if followJob then
        smartMove:reschedule(followJob)
    end

    -- If the attack was interrupted, we'll mark it as incomplete so it can be rescheduled. Refer to
    -- the executeBattleAction function to see how action.incomplete is handled.
    if context and context.action then
        context.action.complete = complete
        context.action.incomplete = not complete
    end

    return complete, result
end

--------------------------------------------------------------------------------------
-- Executes a spell casting action command.This is similar to sendActionCommand, but
-- it will take into account traits such as Fast Cast as well as spell interruption
-- to ensure that the operation completes as early as possible.
-- Shared automation wait; packet observations update its record independently
-- of whether this action type has configured event handlers.
function sendObservedAction(category, resource, target, context, policy, pauseFollow, ignoreIncomplete)
    local targetMob=type(target)=='string' and windower.ffxi.get_mob_by_target(target)
    local targetId=type(target)=='number' and target or (targetMob and targetMob.id)
    if not targetId then return false,actionWait.result({outcome='failed'}) end
    local followJob,hookJob
    local managed=pauseFollow and category==actionCategories.SPELL and globals and globals.event_system~=nil
    if pauseFollow then
        local scope=require('./lib/target-selectors').waypointScopeForThread()
        hookJob=scope and scope.movementJob
        if hookJob then
            if smartMove.cancel or smartMove.shutting_down or smartMove.current~=hookJob then
                return false,actionWait.result({outcome='failed'})
            end
            -- This command is running inside the movement job. Stop its run
            -- while casting and let it resume the route when the hook returns.
            windower.ffxi.run(false)
            if category==actionCategories.SPELL then
                -- Give the client time to settle after stopping autorun.
                coroutine.sleep(2/3)
                if smartMove.cancel or smartMove.shutting_down or smartMove.current~=hookJob then
                    return false,actionWait.result({outcome='cancelled'})
                end
                if actionStateManager:isActing() then return false,actionWait.result({outcome='busy'}) end
            end
        elseif not managed then
            followJob=smartMove:cancelJob()
        end
    else
        smartMove:resetJitter()
    end
    local record={validate=policy and policy.validate,require_landed=policy and policy.require_landed}
    if policy and policy.timing then
        record.timing=policy.timing
        record.timing.name=resource.name
    end
    if managed then
        local mob=windower.ffxi.get_mob_by_id(targetId)
        if not mob or not mob.valid_target then return false,actionWait.result({outcome='failed'}) end
        local index=mob.index
        local function valid()
            if hookJob and (smartMove.cancel or smartMove.current~=hookJob) then return false end
            if actionStateManager:isActing() or smartMove.shutting_down then return false end
            local live=windower.ffxi.get_mob_by_id(targetId)
            if not live or not live.valid_target or live.index~=index then return false end
            if live.hpp==0 and not (resource.targets and resource.targets.Corpse) then return false end
            return not require('./lib/reactions').blocksAction('spell',resource,targetId)
        end
        if not require('./lib/dispatch-readiness').begin(record,valid,hookJob) then
            return false,actionWait.result({outcome='busy'})
        end
        followJob=record.followJob
    end
    local ok,err=pcall(targetedAction.send,category,resource,targetId,record)
    if not ok or not err then
        record.abandoned=true
        record.outcome=record.outcome or 'failed'
        actionWait.release(record)
        if followJob and not record.preempted then smartMove:reschedule(followJob) end
        if context and context.action then
            context.action.complete=false
            context.action.incomplete=true
            context.action._lastOutcome=record.outcome
        end
        if not ok then error(err) end
        return false,actionWait.result(record)
    end
    local success,result=actionWait.run(record,policy,os.clock,coroutine.sleep)
    if ignoreIncomplete and record.outcome=='interrupted' then success=true end
    if record.preempted then
        if context then context._dispatchPreempted=true end
    elseif followJob then smartMove:reschedule(followJob)
    else smartMove:resetJitter() end
    if context and context.action then
        context.action.complete=success
        context.action.incomplete=not success
        context.action._lastOutcome=record.outcome
    end
    return success and (not record.require_landed or result.landed),result
end

function sendSpellCastingCommand(spell, target, context, ignoreIncomplete, validate, timing)
    if not spell or not target then return false,actionWait.result({outcome='failed'}) end
    if actionStateManager:isActing() then return false,actionWait.result({outcome='busy'}) end
    return sendObservedAction(actionCategories.SPELL,spell,target,context,{
        start=true,result_timeout=math.max(spell.cast_time,1)*1.5+2,padding=2,validate=validate,timing=timing,
    },true,ignoreIncomplete)
end

function sendTargetedRangedAttack(targetId, context, duration)
    if actionStateManager:isActing() then return false end
    local ready, followJob = prepareRangedAttack(targetId)
    if not ready then
        if followJob then smartMove:reschedule(followJob) end
        return false
    end
    local policy = rangedWaitPolicy(duration)
    policy.validate = function() return policy.target_available(targetId) end
    local success, result = sendObservedAction(actionCategories.RANGED_ATTACK,nil,targetId,context,policy,false)
    reportRangedOutcome(result)
    if followJob then smartMove:reschedule(followJob) end
    return success, result
end

function string_trim(s)
    if type(s) == 'string' then
        return string:match('^()%s*$') and '' or s:match('^%s*(.*%S)')
    end

    return ''
 end

 --------------------------------------------------------------------------------------
 -- Constructs a new scope for use in actions. It's got the proper structure for
 -- a scope that has not yet been assigned any values.
local function newActionScopes()
    return {
        execution = {},
        iteration = {}
    }
end

 --------------------------------------------------------------------------------------
-- Recompiles the specified action type
local function compileActions(actionType, parent, rawActions)
    profiling.start('compile category '..actionType)
    --writeMessage(string.format('Recompiling [%s] actions...', actionType))

    if isArray(rawActions) then
        profiling.start('action category deep copy')
        local actions = require('./lib/settings-snapshot')(rawActions)
        profiling.stop('action category deep copy')
        local _temp = {}
        for i, action in ipairs(actions) do
            local shouldAdd = false
            if actionType=='loading' then action.on_load=true end
            action._runtimeError = nil
            action._errorLabel = actionType .. '[' .. i .. ']'
            local explicitFrequency = action.frequency

            -- Shared fallback only; explicit per-outcome values take precedence.
            -- Apply before the default interval for actions without a when clause.
            if action.frequency == nil then action.frequency = action.frequencies end
            if action.miss_frequency == nil then action.miss_frequency = action.frequencies end

            action.when = actionErrors.normalizeWhen(action.when)

            -- Unconditional actions default to a one-second frequency to avoid starvation.
            -- Honor an explicit frequency, including zero.
            if action.when == nil or trimString(action.when) == '' then 
                action.when = 'true' 
                if action.frequency == nil then action.frequency = 1 end
            end

            if action.when and (action.commands or action.command_lua~=nil) and not action.disabled then
                if type(action.commands) == 'string' then
                    action.commands = { action.commands }
                end

                local luaOnly = action.command_lua ~= nil and
                    (action.commands == nil or (type(action.commands) == 'table' and next(action.commands) == nil))
                if luaOnly or isArray(action.commands) then
                    -- Compute the 'when' function
                    local compileError
                    action._whenFn, compileError = loadstring(string.format('return %s', action.when))
                    if not action._whenFn then
                        actionErrors.fail(action, 'compile when', action.when, compileError)
                    end

                    local elseValid = actionErrors.compileElse(action)
                    if action.miss_frequency == nil and #action._elseCommands > 0 then
                        action.miss_frequency = explicitFrequency ~= nil and explicitFrequency or 1
                    end

                    -- Sanitize the frequency value
                    if action.frequency == 'inf' or action.frequency == 'infinity' then
                        action.frequency = math.huge
                    else
                        action.frequency = math.max(tonumber(action.frequency or 0), 0)
                    end

                    -- Sanitize the miss frequency value
                    if action.miss_frequency == 'inf' or action.miss_frequency == 'infinity' then
                        action.miss_frequency = math.huge
                    else
                        action.miss_frequency = math.max(tonumber(action.miss_frequency or 0), 0)
                    end

                    action.availableAt = 0
                    action.enumerators = { }
                    
                    if type(action.scope) == 'string' then
                        action.scope = string.lower(action.scope)
                    end

                    -- Certain action types will have a built in default delay
                    if actionType == 'battle' or actionType == 'idle_battle' then
                        -- Battle actions will default to a delay of 2 unless otherwise specified
                        if tonumber(action.delay) == nil then
                            action.delay = 2
                        end
                    elseif actionType ~= 'idle' then
                        -- Other non-idle actions will default to a delay of 1 unless otherwise specified
                        if tonumber(action.delay) == nil then
                            action.delay = 1
                        end
                    end

                    -- Clamp the delay to (0, inf)
                    action.delay = math.max(tonumber(action.delay) or 0, 0)

                    local hasErrors = type(action._whenFn) ~= 'function' or not elseValid
                    if not hasErrors then
                        local ok,message=pcall(variableActionScope.compile,action)
                        if not ok then
                            local field=action.scope=='expression' and 'scope_expression' or 'scope_variable'
                            actionErrors.fail(action,'compile '..field,action[field],message)
                            hasErrors=true
                        end
                    end
                    if not hasErrors then
                        hasErrors = not actionPreconditions.compile(action, actionErrors)
                    end
                    if not hasErrors then
                        local commands={}
                        hasErrors = not actionErrors.compileBlock(action, action, 'commands', commands)
                        action.commands = commands
                    end

                    if not hasErrors then
                        shouldAdd = true
                    end
                end
            end

            if shouldAdd then
                _temp[#_temp + 1] = action

                action.scopes = newActionScopes()

                if actionType == 'functions' or type(action.name) == 'string' then
                    if type(action.name) == 'string' then
                        --writeMessage(text_gray('  Adding action function: %s'):format(text_green(action.name, Colors.gray)))
                        actionStateManager.functions[action.name] = action
                    end
                end
            end
        end

        actionStateManager.actions[actionType] = _temp
    else
        actionStateManager.actions[actionType] = {}
    end

    local actionCount = #actionStateManager.actions[actionType]
    profiling.stop('compile category '..actionType)
    profiling.start('compilation message output')
    if actionCount > 0 then
        writeMessage('Compilation of %s has completed.':format(
            pluralize(actionCount,
                text_action(actionType .. ' action'),
                text_action(actionType .. ' actions'))
        ))
    else
        writeMessage('No %s were compiled.':format(
            text_action(actionType .. ' actions')
        ))
    end
    profiling.stop('compilation message output')
end

--------------------------------------------------------------------------------------
-- Recompiles all action types
local variableScopes = require('./lib/variable-scopes')
local function compileAllActions()
    profiling.begin('action compilation')
    profiling.start('settings snapshot')
    local settingsCopy = require('./lib/settings-snapshot')(settings)
    profiling.stop('settings snapshot')
    profiling.start('compile rules')

    actionStateManager:reset()
    require('./lib/encounter-state').reset()
    require('./lib/party-alignment').reset()

    local actions = settingsCopy.actions

    compileActions('loading',       actions, actions and actions.loading or {})
    compileActions('battle',        actions, actions and actions.battle or {})
    compileActions('idle_battle',   actions, actions and actions.idle_battle or {})
    compileActions('pull',          actions, actions and actions.pull or {})
    compileActions('idle',          actions, actions and actions.idle or {})
    compileActions('resting',       actions, actions and actions.resting or {})
    compileActions('event',         actions, actions and actions.event or {})
    compileActions('dead',          actions, actions and actions.dead or {})
    compileActions('mounted',       actions, actions and actions.mounted or {})
    compileActions('imports',       actions, actions and actions.imports or {})
    compileActions('functions',     actions, actions and actions.functions or {})

    profiling.stop('compile rules')
    profiling.start('variables/scopes')
    actionStateManager:initializeVars(actions and actions.vars or {})
    actionStateManager.variableScopes = variableScopes.build(
        actionStateManager.vars, actionStateManager.originalVars, actions and actions._variableScopes, writeWarning)

    -- Internal variables are stored here
    actionStateManager.vars._ = {}
    actionStateManager.vars._.eq_stack = {}

    actionStateManager:keybindFunctions()

    profiling.stop('variables/scopes')
    profiling.finish(profiling.report)
    actionStateManager.needsRecompile = false
    reportLoadedSettings()
end

--------------------------------------------------------------------------------------
-- Determine which action should be performed next
local function getNextBattleAction(context)
    -- We will never execute actions while snoozing
    if actionStateManager:isActionSnoozing() then
        --return nil
        -- TODO: Nothing for now, let's just log
        if settings.verbosity >= VERBOSITY_TRACE then
            writeTrace('WARNING: actionStateManager:isActionSnoozing() returned true (NO-OP for now)')
        end
    end

    actionStateManager:setActionType(context.actionType)

    -- Contexts are built before setActionType advances the battle counter.
    -- Track each section separately because idle and idle_battle can alternate
    -- with different targets. Observe switches even when a higher action wins.
    local manager = actionStateManager
    manager.targetScopes = manager.targetScopes or {}
    local previous = manager.targetScopes[context.actionType]
    local battle = manager.actionTransitionCounter
    local id = context.bt and context.bt.id
    if not previous or previous.battle ~= battle or previous.id ~= id then
        previous = {battle=battle, id=id, revision=previous and previous.revision+1 or 1}
        manager.targetScopes[context.actionType] = previous
    end
    context.scopes.target = previous.revision

    -- Do not proceed further if actions are not enabled
    if not globals.actionsEnabled then
        return nil
    end

    local actions = actionStateManager.actions[context.actionType]
    local delayReference = actionStateManager:elapsedTimeInType()
    if context.actionType=='idle' then
        require('./lib/idle-recovery').observe(context, smartMove)
    end
    -- local delayReference = context.mobTime
    -- if context.actionType == 'battle' then
    --     -- For battle actions, we'll trigger based on the delay since entering
    --     -- battle rather than from begining to target the mob.
    --     delayReference = actionStateManager:elapsedTimeInType()
    -- end

    if actions then
        local eligibility={}
        for i, action in ipairs(actions) do
            if not action.as_function and not action._runtimeError and
                (not action._retryAfter or context.time >= action._retryAfter) and
                (not action._gateCount or actionErrors.eligible(action,context,eligibility)) then
                -- Bind before reading watched paths so with_vars resolves for
                -- this action rather than the previously inspected action.
                context.action = action
                local variableReady = variableActionScope.ready(action,variableActionScope.capture(action,context))
                if action.scope == 'battle' or action.scope == 'zone' or action.scope == 'target' then
                    --
                    -- Handle execution scoping. This is updated only when the action conditions are met.
                    local last_scope = action.scopes.execution[action.scope]
                    local context_scope = context.scopes[action.scope]
                    if not last_scope or last_scope ~= context_scope then
                        action.availableAt = 0
                    end

                    --
                    -- Handle iteration scoping. This is updated anytime the action is evaluated.
                    if action.scoped_enumerators then
                        last_scope = action.scopes.iteration[action.scope]
                        if not last_scope or last_scope ~= context_scope then
                            action.enumerators = { }
                        end
                    end
                end

                if 
                    variableReady and context.time >= action.availableAt and
                    delayReference >= action.delay
                then 
                    -- When we evaluate a new action, we need to clear the state left behind by any previous actions
                    context.spell                   = nil   -- Current spell
                    context.spell_recast            = nil   -- Recast (in seconds) of the current spell
                    context.ability                 = nil   -- Current ability
                    context.ability_recast          = nil   -- Recast (in seconds) of the current ability
                    context.ability_face_away       = nil   -- The currently triggered ability face away
                    context.spell_face_away         = nil   -- The currently triggered spell face away
                    context.ability_face_away_start = nil   -- The currently triggered bracketed ability face away starter
                    context.ability_face_away_end   = nil   -- The currently triggered bracketed ability face away closer
                    context.item                    = nil   -- Current item info [Item resource is at context.item.item]
                    context.ranged                  = nil   -- Current ranged attack equipment and ammo info
                    context.effect                  = nil   -- Current buff/effect
                    context.effect_count            = 0     -- Current buff/effect count (e.g. you could have multiple Ballad effects at once)
                    context.member                  = nil   -- The result of a targeting enumerator
                    context.member_count            = 0     -- The count of members in the current search enumerator
                    context.party_match             = nil   -- First member selected by partyNames or partyMatches
                    context.party_matches           = {}    -- All members selected by partyNames or partyMatches
                    context.mob                     = nil   -- The result of a mob search iterator
                    context.mob_by_target           = nil   -- The result of a successful getMobByTarget operation
                    context.nearest_mob             = nil   -- The result of a mobs in range search
                    context.point                   = nil   -- The result of a position lookup
                    context.result                  = nil   -- The result of the latest arrayiterator operation
                    context.player_result           = nil   -- The result of the latest find player operation
                    context.find_result             = nil   -- The result of a general find by name operation
                    context.nearest_result          = nil   -- The result of a nearest operation
                    context.farthest_result         = nil   -- The result of a farthest/furthest operation
                    context.furthest_result         = nil   -- The (alternate) result of a farthest/furthest operation
                    context.results                 = { }   -- The results of all current array iterator operations
                    context.is_new_result           = nil   -- An indicator that the latest array iterator value is new this cycle
                    context.enemy_ability           = nil   -- The current mob ability
                    context.enemy_spell             = nil   -- The current mob spell
                    context.enemy_spell_target      = nil   -- The current mob spell's target
                    context.weapon_skill            = nil   -- The weapon skill you're trying to use

                    -- Save the iteration scope. This is done anytime the action is evaluated.
                    action.scopes.iteration.battle  = context.scopes.battle
                    action.scopes.iteration.target  = context.scopes.target
                    action.scopes.iteration.zone   = context.scopes.zone
                    
                    -- Reload the enumerator data
                    if 
                        action.enumerators and
                        action.enumerators.array
                    then
                        for name, enumerator in pairs(action.enumerators.array) do
                            if enumerator.data and enumerator.at then
                                context.results[name] = enumerator.data[enumerator.at]
                            end
                        end

                        if action.enumerators.array_name then
                            context.result = context.results[action.enumerators.array_name]
                        end
                    end

                    -- Store the current action to the context
                    context.action = action

                    -- Make the context visible to the action function
                    local branch = actionErrors.selectBranch(action, context, true)
                    if branch then
                        context._actionBranch = branch
                        -- If this action will get run, we'll need to schedule the next run time. We'll actually
                        -- update this later, after the actions are executed, based on the time they complete.
                        local interval = branch == 'else' and action.miss_frequency or action.frequency
                        action.availableAt = math.max(os.clock() + interval, action.availableAt)

                        if settings.verbosity >= VERBOSITY_DEBUG then
                            writeDebug('Condition met %s %s [scope: %s]':format(
                                text_action(context.actionType .. '.' .. i, Colors.debug),
                                text_green(action.when, Colors.debug),
                                text_gray(tostring(action.scope) or 'none', Colors.debug)
                            ))
                        end

                        -- Save the execution scope. This is done anytime the action is triggered, or if it uses a miss_frequency
                        -- value as that controls execution scheduling.
                        action.scopes.execution.battle  = context.scopes.battle
                        action.scopes.execution.target  = context.scopes.target
                        action.scopes.execution.zone   = context.scopes.zone

                        return action
                    else
                        -- When an action is "missed" (the when condition is not met), we may still need to push out
                        -- its next available time based on the configured miss frequency.
                        if action.miss_frequency > 0 then
                            action.availableAt = math.max(os.clock() + action.miss_frequency, action.availableAt)

                            -- Save the execution scope. This is done anytime the action is triggered, or if it uses a miss_frequency
                            -- value as that controls execution scheduling.
                            action.scopes.execution.battle  = context.scopes.battle
                            action.scopes.execution.target  = context.scopes.target
                            action.scopes.execution.zone   = context.scopes.zone
                        end
                    end
                end
            end
        end
    end

    return nil
end

--------------------------------------------------------------------------------------
-- Execute the specified action
local function executeBattleAction(context, action)
    if action then
        -- Force a refresh of the player. This COULD actually lead to inconsistency between
        -- the code and the actions, but let's see how this goes...state changes so fast.
        context.player = windower.ffxi.get_player()
        context.action = action

        local branch = context._actionBranch or 'commands'
        action._lastOutcome=nil
        local variableSnapshot = variableActionScope.capture(action,context)
        if action._runtimeError then return nil end
        if not actionErrors.commands(action, context, branch) then return nil end
        if variableActionScope.active(action) and not action.incomplete then
            action.scopes.execution[action.scope] = variableSnapshot
        end

        -- At this point, we'll set the next schedule time based on the later of either its
        -- configured frequency or its own current schedulable time.
        local interval = branch == 'else' and action.miss_frequency or action.frequency
        action.availableAt = math.max(os.clock() + interval, action.availableAt)

        -- If the action was flagged as incomplete, we'll allow it to be rescheduled again. In this
        -- case, we'll clear the scope and set it to the earlier of its current schedulable time
        -- or a small amount of time in the future. Don't forget to clear the incomplete flag!
        if action.incomplete then
            writeDebug('Action was flagged as incomplete.')

            -- We'll force a re-scoping of the action if it didn't actually fire. This ensures that
            -- we can run again promptly when we detect interruptions.
            action.scopes = newActionScopes()
            action.availableAt = math.min(os.clock() + 1, action.availableAt)
        end
        if context.actionType=='idle' then
            require('./lib/idle-recovery').record(context,action,os.clock())
        end
        action.incomplete = nil
    end
    return action
end

function processNextAction(context)
    -- Don't proceed if automation was disabled
    if not globals.enabled then return end

    if globals.actionsEnabled~=false and context.reactions and context.reactions.respond and context.reactions.respond() then
        return {name='reaction-distance'}
    end

    local action = getNextBattleAction(context)
    
    -- Don't proceed if automation was disabled    
    if not globals.enabled then return end

    return executeBattleAction(context, action)
end

local function doNextActionCycle(time, player, party)
    local playerStatus = player.status

    local mob = globals.target:mob()
    local mobTime = globals.target:runtime()
    local mobDistance = mob and math.sqrt(mob.distance) or 0
    local battleScope = actionStateManager.actionTransitionCounter
    local actionsExecuted = false
    local restingActionsExecuted = false
    local idleActionsExecuted = false
    local idleBattleActionsExecuted = false
    local battleActionsExecuted = false
    local pullActionsExecuted = false

    -- Event: In a cutscene or NPC menu
    local isEvent = playerStatus == STATUS_EVENT
    if isEvent then
        local context = ActionContext.create('event', time, nil, 0, -1, party)
        local action = processNextAction(context)
        return
    end

    -- Status flags
    local hasPullableMob = mob ~= nil
    
    -- We''l start by assuming that we're idle if there's no mob, or the mob isn't engaged.
    -- Note that if mobs are aggroing, we'll always get those back first.
    local isIdle = player.status ~= STATUS_ENGAGED and (mob == nil or mob.status ~= STATUS_ENGAGED)

    -- Determine if we're in an idle battle mode
    local isIdleBattle = false
    
    -- Determine if we're in an idling state (forced idle until a given time unless aggro'd). See the above
    -- initialization of isIdle to see the situations that would force us out of idling.
    local isTimedIdling = isIdle and actionStateManager:isIdleSnoozing()

    -- Resting: Execute any actions, and bail
    local isResting = playerStatus == STATUS_RESTING
    if isResting then
        local context = ActionContext.create('resting', time, mob, mobTime, battleScope, party)
        local action = processNextAction(context)
        return
    end

    local isMounted = playerStatus == 85 or playerStatus == 5
    if isMounted then
        local context = ActionContext.create('mounted', time, mob, mobTime, battleScope, party)
        local action = processNextAction(context)
        return
    end

    -- Death: Execute any actions, and bail
    local isDead = player.vitals.hp <= 0
    if isDead then
        local context = ActionContext.create('dead', time, nil, mobTime, battleScope, party)
        local action = processNextAction(context);
        return
    end

    -- Idle
    ----------------------------------------------------------------------------------------------------
    -- Executed when we are disengaged and no mobs are aggroing us
    if isIdle then        
        local idleContext = ActionContext.create('idle', time, mob, mobTime, battleScope, party)        

        -- Idle battle actions will always execute alongside idle actions. In a given cycle,
        -- the idle battle actions will always execute first.
        if 
            getTargetStrategy() == 'manual' and
            not idleContext.me.is_party_leader and
            idleContext.party_leader_bt
        then
            isIdleBattle = true

            local idleBattleContext = ActionContext.create('idle_battle', time, idleContext.party_leader_bt, actionStateManager:elapsedTimeInType(), battleScope, party)
           
            if idleBattleContext then
                local action = processNextAction(idleBattleContext);

                actionsExecuted = action ~= nil
                idleBattleActionsExecuted = actionsExecuted
            end
        end

        if idleContext and not idleBattleActionsExecuted then
            local action = processNextAction(idleContext);

            actionsExecuted = action ~= nil
            idleActionsExecuted = actionsExecuted
        end

        -- writeDebug('Is timed idle? ' .. (isTimedIdling and 'true' or 'false')
        --     .. ' Actions executed? ' .. (actionsExecuted and 'true' or 'false'))
    end

    if not isIdleBattle then
        -- Battle
        ----------------------------------------------------------------------------------------------------
        -- Executed when:
        --  1. We have a target AND
        --  2. We are engaged AND
        --  3. The mob is engaged
        local isBattle = false
        if not isTimedIdling then
            if not actionsExecuted then
                if playerStatus == STATUS_ENGAGED and hasPullableMob then
                    --local mob = windower.ffxi.get_mob_by_target('bt') or windower.ffxi.get_mob_by_target('bt')

                    -- Determine if the target mob is engaged
                    local isMobEngaged = 
                        mob and 
                        mob.status == STATUS_ENGAGED and
                        (mob.claim_id > 0 and partyInfo:canShareClaim(mob.claim_id))

                    -- If the target mob is already engaged, it's not pullable (no need to pull)
                    hasPullableMob = not isMobEngaged

                    -- TODO: Multi-party mobs switch between idle/pull and battle because of the party claim check. Think about this.

                    if isMobEngaged then
                        local context = ActionContext.create('battle', time, mob, mobTime, battleScope, party)
                        local action = processNextAction(context);

                        isBattle = true
                        actionsExecuted = action ~= nil
                        battleActionsExecuted = actionsExecuted
                    end
                end
            end

            -- Pull
            ----------------------------------------------------------------------------------------------------
            -- Executed when:
            --  1. We have a target that's not yet engaged AND
            --  2. There are no idle actions remaining to run.
            --  3. We're not in a forced/timed idle state.
            if not actionsExecuted and not isTimedIdling then
                if hasPullableMob and not isBattle then
                    -- Manual strategy leaves engagement to actions. A tracked target
                    -- alone must not bypass their gates.
                    if getTargetStrategy() ~= 'manual' then
                        -- Engagement is packet-only. Repeated action cycles provide
                        -- bounded retries without opening a target cursor or tabbing.
                        if player.status ~= STATUS_ENGAGED then
                            targetAndEngage(mob.id)
                        end
                    end

                    if mobTime > 1 then
                        local context = ActionContext.create('pull', time, mob, mobTime, battleScope, party)

                        -- We'll ensure that we're facing the target mob at this point
                        -- if not context.facingEnemy() then
                        --     context.faceEnemy()
                        -- end

                        local action = processNextAction(context)

                        actionsExecuted = action ~= nil
                        pullActionsExecuted = actionsExecuted
                    end
                end
            end
        end
    end
end

--------------------------------------------------------------------------------------
-- Processes battle actions in the background
function cr_actionProcessor()
    if globals.action_processor_started then
        print('Gambit: Warning: Double-entry of action processor co-routine detected!')
        return
    end

    globals.action_processor_started = true
    print('Gambit: The action processor co-routine has started!')

    local GARBAGE_COLLECTION_INTERVAL = 30

    local startTime = 0 --os.clock()
    local latestGarbageCollection = os.clock()

    local needs_load = false

    -- We will run forever, until we receive a shutdown notification
    while not globals.shutting_down do
        local sleepTimeSeconds = 0.5

        local player = windower and windower.ffxi and windower.ffxi.get_player and windower.ffxi.get_player()
        globals.player = player

        if player and globals.logged_in then
            if actionStateManager.needsRecompile then
                compileAllActions()
                needs_load = true
            end

            local party = windower.ffxi.get_party()

            -- Refresh the party info object. It will only actually refresh on a set interval,
            -- which can be controlled via partyInfo.refresh_interval.
            partyInfo:refresh(player, party, false)

            -- Perform background garbage collection operations. These will only occur when we are
            -- not in combat, to ensure that there's no interference with time-sensitive gambits.
            local garbageCollectionAge = os.clock() - latestGarbageCollection
            if 
                garbageCollectionAge > GARBAGE_COLLECTION_INTERVAL and
                (player == nil or not player.in_combat)
            then
                actionStateManager:clearOthersSpells(true)
                actionStateManager:purgeStaleMobAbilities()
                actionStateManager:purgeWeaponSkills()
                actionStateManager:purgeSkillchains()
                actionStateManager:purgePositionUpdates()
                latestGarbageCollection = os.clock()
            end

            -- Refresh the time
            local now = os.clock()
            local time = now - startTime
            local zoneTime = now - (globals.zoneEntryTime or 0)

            -- We'll get the 'me' mob and verify it, because there are scenarios where
            -- it would come back as nil. Let's avoid that.
            local me = windower.ffxi.get_mob_by_target('me')
            globals.me = me

            if 
                globals.enabled and
                not globals.paused() and
                player and
                me and
                me.valid_target and
                zoneTime >= 7
            then
                local playerStatus = player.status
                local isMounted = (playerStatus == 85 or playerStatus == 5)     -- 85 is mount, 5 is chocobo
                local isResting = (playerStatus == STATUS_RESTING)              -- Resting
                local isEvent = (playerStatus == STATUS_EVENT)                  -- Event/cutscene
                local isDead = player.vitals.hp <= 0                            -- Dead

                actionStateManager:tick(time)

                -------------------------------------------------------------------------------------------
                -- Inject the loading actions. These are special, and shouldn't do anything complicated.
                -- Unlike other states, *all* loading actions are evaluated/executed in order exactly
                -- once in a single pass. They are meant to be short, bite-sized initialization steps.
                if needs_load then
                    needs_load = false
                    
                    local context = ActionContext.create('loading', time, nil, 0, -1, party)
                    local loading_actions = actionStateManager.actions and actionStateManager.actions.loading or {}

                    if #loading_actions > 0 then
                        local eligibility={}
                        for i, action in ipairs(loading_actions) do
                            if not action.as_function then
                                actionStateManager:setActionType(context.actionType)
                                
                                if type(action._whenFn) == 'function' and actionErrors.eligible(action,context,eligibility) then
                                    context.action = action
                                    local branch = actionErrors.selectBranch(action, context, true)
                                    if branch then
                                        actionErrors.commands(action, context, branch)
                                    end
                                end
                            end
                        end
                    end
                end               

                -- As long as we're not dead or resting, we can process targeting info
                if 
                    not isDead and
                    not isEvent
                then
                    processTargeting(player, party)
                end

                -- Refresh the player and execute the next cycle
                player = windower.ffxi.get_player()
                globals.player = player
                if player then
                    doNextActionCycle(time, player, party)

                    -- If automation was disabled during this iteration, forcibly stop following. Note that
                    -- this could inadvertently stop a manual follow, but there's not a good way around
                    -- that as we don't really know how it started. This will ensure that we don't keep
                    -- trying to run to a mob after being disabled (dangerous for mobs that aggro).
                    if not globals.enabled then
                        local existingJobId = smartMove:getJobId()
                        if existingJobId then
                            smartMove:stop()
                        end
                    end
                end

                -- -- Experiment: Double the sleep time when there's no battle target and we're in a non-battle state
                -- local context = actionStateManager:getContext()
                -- if
                --     context == nil or
                --     (not context.bt and context.actionType ~= 'battle' and context.actionType ~= 'pull' and context.actionType ~= 'idle_battle')
                -- then
                --     sleepTimeSeconds = 1
                -- end

            else
                -- We will create a context when disabled or are otherwise unable to run. This simply ensures 
                -- that we have context-based state changes available and up to date once we re-enable.
                local context = ActionContext.create('idle', 
                    time,
                    nil,
                    0,
                    -1,
                    party)

                -- The "soft" t will be the target or battle target that's active while we're disabled
                context.soft_t = windower.ffxi.get_mob_by_target('t')
                if 
                    context.soft_t == nil or
                    not context.soft_t.valid_target or
                    context.soft_t.spawn_type ~= SPAWN_TYPE_MOB
                then
                    context.soft_t = windower.ffxi.get_mob_by_target('bt')
                    if
                        context.soft_t == nil or
                        not context.soft_t.valid_target or
                        context.soft_t.spawn_type ~= SPAWN_TYPE_MOB
                    then
                        context.soft_t = nil
                    end
                end

                --print('soft_t: %d':format(context.soft_t and context.soft_t.id or -1))

                -- Wake from idle if we're disabled
                actionStateManager.idleWakeTime = 0
                sleepTimeSeconds = 2
            end
        else
            globals.me = nil
            sleepTimeSeconds = 2
        end

        if globals.cloud_panel then
            globals.cloud_panel:tick()
        end
        
        coroutine.sleep(sleepTimeSeconds)
    end

    print('Gambit: The action processor co-routine is exiting!')
end
