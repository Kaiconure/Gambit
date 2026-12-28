MAX_SKILLCHAIN_TIME     = 7.75  -- The maximum amount of time we'll allow ourselves to respond to a skillchain event
MAX_WEAPON_SKILL_TIME   = 7.75  -- The maximum amount of time we'll allow ourselves to respond to a weapon skill event
MAX_MOB_ABILITY_TIME    = 5     -- The maximum amount of time we'll allow ourselves to respond to a mob ability event
RANGED_ATTACK_DELAY     = 15    -- The maximum amount of time we'll allow ourselves to finish a ranged attack

SKILLCHAIN_START_DELAY  = 3     -- The delay used between weapon skills if there isn't already a skillchain in progress
SKILLCHAIN_DELAY        = 5     -- The minimum amount of time to wait after one weapon skill before we try to skillchain with another


local variableValues = require('./lib/variable-values')

local state_manager = {
    needsRecompile = true,

    currentTime = 0,
    cycles = 0,
    
    idleWakeTime = 0,
    actionWakeTime = 0,

    actionType = nil,
    actionTransitionCounter = 0,
    actions = { },
    actionTypeStartTime = os.clock(),

    weaponSkill = {
        time = 0
    },
    weaponSkills = {},

    skillchain = {
        time = 0
    },
    skillchains = {},
    skillchainEnds = {},

    rangedAttack = { 
        time = 0 
    },

    currentSpell = {
        time = 0,
        castTime = 0,
        spell = nil
    },

    meritPointInfo = { current = 0, max = 30, limits = 0 },
    capacityPointInfo = { capacityPoints = 0, jobPoints = 0, spentJobPoints = 0, totalJobPoints = 0 },
    charStats = {
        masterLevel = 0,
        itemLevel = 1,
        suLevel = 0,
        ep = 0,
        epRequired = 2500,
        nation = 0,
        nationRank = 1,
        unity = 0,
        unityRank = 0,
        unityAccolades = 0 
    },

    othersSpells = { },
    -- Live enemy observations survive action recompilation and clear on zone change or logout.
    enemyActionsInProgress = { },

    timedAbilities = { },

    memberBuffs = {        
    },

    mobBuffs = {
    },

    rolls = {
    },
    latestRoll = {
    },

    context = nil
}

-----------------------------------------------------------------------------------------
--
state_manager.isIdleSnoozing = function (self)
    return self.currentTime < self.idleWakeTime
end

-----------------------------------------------------------------------------------------
--
state_manager.extendActionWakeTime = function(self, duration)
    duration = math.max(duration or 0, 0)
    if self.actionWakeTime < self.currentTime then
        -- If we're not already snoozing, the wake time is now + duration
        self.actionWakeTime = self.currentTime + duration
    else
        -- If we are already snoozing, the wake time is the current wake time + duration
        self.actionWakeTime = self.actionWakeTime + duration
    end
    
    -- NOTE: This sleep is how we've prevented commands from stepping on each other. It's been wrapped
    -- in this "extend" method so we have the option to change how this works later.
    coroutine.sleep(duration)
end

-----------------------------------------------------------------------------------------
--
state_manager.isActionSnoozing = function(self)
    return self.currentTime < self.actionWakeTime
end

-----------------------------------------------------------------------------------------
-- Set the most recently created context
state_manager.setContext = function(self, context)
    self.context = context
end
-----------------------------------------------------------------------------------------
-- Set the most recently created context
state_manager.getContext = function(self)
    return self.context
end

-----------------------------------------------------------------------------------------
-- Set/get merit/limit point info
state_manager.setMeritPointInfo = function(self, current, max, limits)
    self.meritPointInfo = {
        current = current,
        max = max > 0 and max or 30,
        limits = limits
    }
end
state_manager.getMeritPointInfo = function(self)
    return self.meritPointInfo
end

-----------------------------------------------------------------------------------------
-- Set/get capacity/job point info
state_manager.setCapacityPointInfo = function(self, capacityPoints, jobPoints, spentJobPoints)
    self.capacityPointInfo = {
        capacityPoints = capacityPoints,
        jobPoints = jobPoints,
        spentJobPoints = spentJobPoints,
        totalJobPoints = jobPoints + spentJobPoints
    }
end
state_manager.getCapacityPointInfo = function(self)
    return self.capacityPointInfo
end

-----------------------------------------------------------------------------------------
-- Set/get conquest point info
state_manager.setConquestInfo = function(self, conquestPoints, imperialStanding)
    self.conquest = {
        conquestPoints = conquestPoints or 13371337,
        imperialStanding = imperialStanding or 13371337
    }
end
state_manager.getConquestInfo = function(self)
    return self.conquest
end

-----------------------------------------------------------------------------------------
-- Set/get the newer currency-menu values reported by incoming packet 0x118.
state_manager.setCurrencyInfo = function(self, currencies)
    self.currencies = currencies
end
state_manager.getCurrencyInfo = function(self)
    return self.currencies
end

-----------------------------------------------------------------------------------------
-- Set/get character stats info
state_manager.setCharStatInfo = function(self, masterLevel, itemLevel, suLevel, ep, epRequired, nation, nationRank, unity, unityRank, unityAccolades)
    self.charStats = {
        masterLevel = masterLevel,
        itemLevel = itemLevel,
        suLevel = suLevel,
        ep = ep,
        epRequired = epRequired,
        nation = nation,
        nationRank = nationRank,
        unity = unity,
        unityRank = unityRank,
        unityAccolades = unityAccolades
    }
end
state_manager.getCharStatInfo = function(self)
    return self.charStats
end


-----------------------------------------------------------------------------------------
local function actionMode(actionType)
    if actionType == 'idle' or actionType == 'pull' or actionType == 'idle_battle' then
        return 'idle/pull'
    end
    return actionType or 'init'
end

-- Sets the action type being executed, used to track how long we're in a type
state_manager.setActionType = function (self, newType)
    
    -- If we're running actions, it's time to wake up from action snooze
    self.actionWakeTime = 0

    -- If we're running non-idle actions,it's time to wake up from idling
    if newType ~= 'idle' then
        self.idleWakeTime = 0
    end
    
    if self.actionType ~= newType and newType ~= nil then
        local mode = actionMode(self.actionType)
        local newMode = actionMode(newType)

        -- Only reset time if we're changing state
        if mode ~= newMode then
            writeVerbose(string.format(
                    'Transitioning from %s to %s after %s',
                    text_red(mode, Colors.verbose),
                    text_red(newMode, Colors.verbose),
                    pluralize(string.format('%.1f', self:elapsedTimeInType()), 'second', 'seconds', Colors.verbose)
                ))

            -- Sync up the latest mob state on mode change
            self:validateBuffsForMobs()

            self.actionTypeStartTime = os.clock()
            self.cycles = 0
            
            -- Reset some mob state tracking on state change
            self.skillchain = { time = 0 }
            self.mobAbilities = { }

            if mode ~= 'init' then
                -- print('incrementing battle scope (%s->%s): %d to %d':format(
                --     mode,
                --     newMode,
                --     self.actionTransitionCounter,
                --     self.actionTransitionCounter + 1))
                self.actionTransitionCounter = self.actionTransitionCounter + 1
            end

            if newMode == 'event' then
                -- Cancel follow jobs upon entering event mode
                smartMove:cancelJob()
            end
        end

        self.actionType = newType
    end
end

-----------------------------------------------------------------------------------------
-- Contexts are built before the scheduler commits a transition. Functions
-- observe the current mode without starting one of their own.
state_manager.elapsedTimeInType = function (self, actionType)
    if actionType and actionType ~= 'function' and actionMode(actionType) ~= actionMode(self.actionType) then
        return 0
    end
    return os.clock() - (self.actionTypeStartTime or 0)
end

-----------------------------------------------------------------------------------------
-- How many cycles have been processed in the current action type
state_manager.cyclesInType = function(self)
    return self.cycles
end

-----------------------------------------------------------------------------------------
-- Resets tracking of time in the current action state
state_manager.resetActionTime = function(self)
    self.actionTypeStartTime = os.clock()
    self.cycles = 0
end

-----------------------------------------------------------------------------------------
-- Marks the start of a new cycle
state_manager.tick = function(self, currentTime)
    self.currentTime = currentTime
    self.cycles = self.cycles + 1
end

-----------------------------------------------------------------------------------------
-- Roll counts
state_manager.setRollCount = function(self, rollId, count)
    rollId = tonumber(rollId) or 0
    if rollId <= 0 then return 0 end

    count = tonumber(count) or 0
    if 
        self.rolls[rollId] == nil and
        count <= 0
    then
        return 0 
    end

    if count <= 0 then 
        self.rolls[rollId] = nil
        return 0
    end

    local ability = resources.job_abilities[rollId]
    if
        ability == nil or
        ability.type ~= 'CorsairRoll'
    then
        return 0
    end

    if self.rolls[rollId] == nil then
        self.rolls[rollId] = {
            id = rollId,
            name = ability.name,
            status = ability.status,
            count = count,
            time = os.clock()
        }
    else
        self.rolls[rollId].count = count
    end

    self.latestRoll = self.rolls[rollId]
    return self.latestRoll.count
end

state_manager.getRollCount = function(self, rollId)
    rollId = tonumber(rollId) or 0
    if rollId <= 0 then return 0 end
    
    if self.rolls[rollId] then
        local roll = self.rolls[rollId]
        if roll then
            if hasBuff(nil, roll.status, true) then
                return self.rolls[rollId].count
            end
        end

        self.rolls[rollId] = nil
    end

    return 0
end
state_manager.getRolls = function(self, fullInfo)
    local results = {}
    for id, value in pairs(self.rolls) do
        if self:getRollCount(id) > 0 then
            if fullInfo then
                results[id] = value
            else
                results[id] = value.count
            end
        end
    end
    return results
end
state_manager.applySnakeEye = function(self)
    -- NOTE: Discovered that Snake Eye makes the next roll a 1, it
    -- does not actually increase the roll number by 1!!

    local latest = self:getLatestRoll()
    if latest then
        writeMessage('Applying %s to %s (%s)':format(
            text_ability('Snake Eye'),
            text_buff(latest.name),
            text_number(tostring(latest.count))
        ))
        --self:setRollCount(latest.id, latest.count + 1)
    end
end

state_manager.getLatestRoll = function(self)
    local latest = self.latestRoll
    if latest then
        if self:getRollCount(latest.id) > 0 then
            return latest
        end
    end
end

-----------------------------------------------------------------------------------------
--
state_manager.clearSkillchainTracking = function(self)
    self.skillchains = {}
    self.skillchainEnds = {}
    self.weaponSkills = {}
end

state_manager.setSkillchain = function(self, name, mob)
    local mobId = tonumber(type(mob) == 'table' and mob.id)
    if mobId then
        if name then
            local now = os.clock()
            -- Record the deadline up front so a late poll or purge doesn't
            -- start a fresh delay after the window has already expired.
            self.skillchainEnds[mobId] = now + MAX_SKILLCHAIN_TIME
            self.skillchains[mobId] = {
                name = name,
                mob = mob,
                time = now,
                lifetime = MAX_SKILLCHAIN_TIME
            }
        else
            -- If no name is provided, clear the skillchain on the specified mob
            self:clearSkillchain(mob)
        end
    end
end

-----------------------------------------------------------------------------------------
--
state_manager.clearSkillchain = function(self, mob)
    local mobId = tonumber(type(mob) == 'table' and mob.id)
    if mobId and self.skillchains[mobId] then
        self.skillchainEnds[mobId] = math.min(os.clock(), self.skillchainEnds[mobId])
        self.skillchains[mobId] = nil
    end
end

state_manager.skillchainRestartReady = function(self, mob, delay)
    local ends = mob and self.skillchainEnds[tonumber(mob.id)]
    return not ends or os.clock() >= ends + delay
end

-----------------------------------------------------------------------------------------
--
state_manager.getSkillchain = function(self, mob)
    local mobId = tonumber(type(mob) == 'table' and mob.id)
    if mobId then
        local skillchain = self.skillchains[mobId]
        if skillchain then
            local age = os.clock() - skillchain.time
            if skillchain.time >= 0 and age > MAX_SKILLCHAIN_TIME then
                self.skillchains[mobId] = nil
                return
            end

            skillchain.lifetime = math.max(0, MAX_SKILLCHAIN_TIME - age)

            return skillchain
        end
    end
end

-----------------------------------------------------------------------------------------
-- An explicit reset can end an unanswered opener early. A resulting
-- skillchain owns its own deadline, even if the WS is cleared first.
local function clearTrackedWeaponSkill(self, mobId)
    local ends = self.skillchainEnds[mobId]
    if self.weaponSkills[mobId] and ends and not self.skillchains[mobId] then
        self.skillchainEnds[mobId] = math.min(os.clock(), ends)
    end
    self.weaponSkills[mobId] = nil
end

-- Clear weapon skills for the party
state_manager.clearPartyWeaponSkills = function(self)
    if self.weaponSkills then
        for mobId, ws in pairs(self.weaponSkills) do
            if ws and ws.actor then
                if ws.actor.in_party or ws.actor.in_alliance then
                    -- writeVerbose('Clearing WS tracking of %s\'s %s on %s!':format(
                    --     text_mob(ws.actor.name, Colors.verbose),
                    --     text_weapon_skill(ws.skill.name, Colors.verbose),
                    --     text_mob(ws.mob.name, Colors.verbose)
                    -- ))
                    clearTrackedWeaponSkill(self, mobId)
                end
            end
        end
    end
end

-----------------------------------------------------------------------------------------
--
state_manager.setPartyWeaponSkill = function(self, actor, skill, mob)
    local mobId = tonumber(type(mob) == 'table' and mob.id)
    if mobId then
        if actor and skill then
            -- Trusts can open/continue player skillchains just like party PCs.
            if isMobPlayer(actor) or actor.spawn_type == SPAWN_TYPE_TRUST then

                -- writeMessage('Adding WS tracking of %s\'s %s on %s':format(
                --     text_mob(actor.name, Colors.verbose),
                --     text_weapon_skill(skill.name, Colors.verbose),
                --     text_mob(mob.name, Colors.verbose)
                -- ))

                local skillchains = {}
                if (skill.skillchain_a or '') ~= '' then arrayAppend(skillchains, skill.skillchain_a) end
                if (skill.skillchain_b or '') ~= '' then arrayAppend(skillchains, skill.skillchain_b) end
                if (skill.skillchain_c or '') ~= '' then arrayAppend(skillchains, skill.skillchain_c) end

                -- Clear SC on this mob if we're using a new WS. The SC created by this WS (if any) will
                -- come as a subsequent event message.
                self:clearSkillchain(mob)

                -- A resulting chain replaces this deadline instead of stacking delays.
                local now = os.clock()
                self.skillchainEnds[mobId] = now + MAX_WEAPON_SKILL_TIME
                self.weaponSkills[mobId] = {
                    time = now,
                    skill = skill,
                    name = skill.name,
                    actor = actor,
                    mob = mob,
                    skillchains = skillchains,
                    lifetime = MAX_WEAPON_SKILL_TIME
                }
            end
        else
            if not skill then
                clearTrackedWeaponSkill(self, mobId)
            end
        end
    end
end

-----------------------------------------------------------------------------------------
--
state_manager.getPartyWeaponSkillInfo = function(self, mob)
    if mob then
        local mobId = tonumber(type(mob) == 'table' and mob.id)
        if mobId then
            local weaponSkill = self.weaponSkills[mobId]
            if weaponSkill then
                local age = os.clock() - weaponSkill.time
                if weaponSkill.time >= 0 and age > MAX_WEAPON_SKILL_TIME then
                    self.weaponSkills[mobId] = nil
                    return
                end

                weaponSkill.lifetime = math.max(0, MAX_WEAPON_SKILL_TIME - age)

                return weaponSkill
            end
        end
    end
end

-----------------------------------------------------------------------------------------
--
state_manager.setMobAbility = function(self, mob, ability, targets)
    if not self.mobAbilities then self.mobAbilities = { } end

    self.mobAbilities[mob.id] = {
        time = os.clock(),
        mob = mob,
        ability = ability,
        target = targets and targets[1],
        targets = targets
    }
end

state_manager.isEnemyActionInProgress = function(self, mob)
    if type(mob) ~= 'table' then return false end
    local action = self.enemyActionsInProgress[mob.id]
    return action ~= nil and action.index == mob.index and action.expires > os.clock()
end

state_manager.clearEnemyActionsInProgress = function(self)
    self.enemyActionsInProgress = { }
end

-- Publish state before event rules run. Keep action progress independent of
-- the ability flags that reaction rules can consume.
state_manager.observeEnemyAction = function(self, observation)
    if observation.kind == 'enemy_spell' or observation.kind == 'enemy_ability' then
        local actor = observation.actor
        local pending = self.enemyActionsInProgress[actor.id]
        if observation.phase == 'pre' then
            local castTime = observation.kind == 'enemy_spell' and observation.resource and observation.resource.cast_time
            -- Expire the hold if a completion is missed while the target is out of range.
            self.enemyActionsInProgress[actor.id] = {
                index = actor.index,
                kind = observation.kind,
                id = observation.id,
                expires = os.clock() + (castTime and castTime * 2 + 10 or 15),
            }
        elseif pending and pending.index == actor.index and pending.kind == observation.kind
            and (observation.outcome == 'interrupted' or not observation.id or not pending.id or observation.id == pending.id) then
            self.enemyActionsInProgress[actor.id] = nil
        end
    end
    if observation.kind=='enemy_spell' or observation.kind=='allied_spell' then
        if observation.phase=='pre' and observation.resource and
            (observation.kind~='allied_spell' or observation.resolved_targets[observation.target and observation.target.id]) then
            self:setOthersSpellStart(observation.resource,observation.actor,observation.target)
        elseif observation.phase=='post' then
            self:setOthersSpellCompleted(observation.actor,observation.outcome=='interrupted')
        end
    elseif observation.phase=='pre' then
        if observation.resource then self:setMobAbility(observation.actor,observation.resource,observation.targets) end
    else
        self:clearMobAbility(observation.actor)
    end
end

-----------------------------------------------------------------------------------------
-- Periodically purge stale mob abilities and enemy actions with missing results.
state_manager.purgeStaleMobAbilities = function(self)
    local now = os.clock()
    for id, action in pairs(self.enemyActionsInProgress) do
        if action.expires <= now then self.enemyActionsInProgress[id] = nil end
    end
    if self.mobAbilities then
        for id, info in pairs(self.mobAbilities) do
            if 
                (info.cleared_time and (now - info.cleared_time) > MAX_MOB_ABILITY_TIME) or
                (now - info.time) > 120 or
                not windower.ffxi.get_mob_by_id(id)
            then
                self.mobAbilities[id] = nil
            end
        end
    end
end

state_manager.purgeWeaponSkills = function(self)
    if self.weaponSkills then
        local now = os.clock()
        for id, info in pairs(self.weaponSkills) do
            if type(info.time) ~= 'number' or (now - info.time) > 60 then
                self.weaponSkills[id] = nil
            end
        end
    end
end

state_manager.purgeSkillchains = function(self)
    if self.skillchains then
        local now = os.clock()
        for id, info in pairs(self.skillchains) do
            if type(info.time) ~= 'number' or (now - info.time) > 60 then
                self.skillchains[id] = nil
            end
        end
    end
end

state_manager.purgePositionUpdates = function(self)
    local MAX_POSITION_AGE = 10

    if globals.ipc_positions then
        local now = os.clock()

        -- Clear the id->position table
        for id, pos in pairs(globals.ipc_positions) do
            local age = now - pos.t
            if age > MAX_POSITION_AGE then
                local id_key = tostring(id)

                -- We'll clear the by-index table entry for this item if it all matches up. This has
                -- a bit of fuzziness to it given that indexes might change by zone whereas id
                -- values should remain the same forever.
                local index_key = tostring(pos.index)
                local by_index = index_key and globals.ipc_positions_by_index[index_key]
                if by_index and by_index.id == id then
                    globals.ipc_positions_by_index[index_key] = nil
                end

                globals.ipc_positions[id_key] = nil
            end
        end

        -- Clear the index->position table. Hopefully this cleanup has generally
        -- happened already above in the id->index mapping.
        for index, pos in pairs(globals.ipc_positions_by_index) do
            local age = now - pos.t
            if age > MAX_POSITION_AGE then
                globals.ipc_positions_by_index[tostring(index)] = nil
            end
        end
    end
end

-----------------------------------------------------------------------------------------
--
state_manager.clearMobAbility = function(self, mob, finalize)
    if self.mobAbilities and self.mobAbilities[mob.id] then
        local info = self.mobAbilities[mob.id]
        if 
            finalize or
            (info.cleared_time and (os.clock() - info.cleared_time) > MAX_MOB_ABILITY_TIME)
        then
            -- We'll actually remove tracking of this ability if finalization has been requested,
            -- or if it was cleared long enough ago that the ability tracking time has elapsed.
            self.mobAbilities[mob.id] = nil
        else
            info.cleared = true
            if not info.cleared_time then
                info.cleared_time = os.clock()
            end
        end
    end
end

-----------------------------------------------------------------------------------------
--
state_manager.getMobAbilityInfo = function(self, mob, windowed)
    if self.mobAbilities then
        local info = self.mobAbilities[mob.id]
        if info then
            local now = os.clock()

            -- If the maximum time has ellapsed, then we'll clear the ability
            if 
                (now - info.time > 30) or
                (type(info.cleared_time) == 'number' and (now - info.cleared_time) > MAX_MOB_ABILITY_TIME)
            then
                self.mobAbilities[mob.id] = nil
                info = nil
            end

            -- If we have a tracked ability and we're either windowed or haven't been cleared yet,
            -- we can return the info we have at this point.
            if info and (windowed or not info.cleared) then
                return info
            end
        end
    end
end

-----------------------------------------------------------------------------------------
-- This returns whether you are currently doing some kind of action that would
-- prevent you from taking some other action. For example, casting a spell
-- would prevent you from using a job ability or another spell, etc.
--
-- NOTE: This is not yet complete, and only tracks spells and ranged attacks for now.
--
state_manager.isActing = function(self)
    return
        (self.currentSpell and self.currentSpell.spell) or
        self:getRangedAttack() ~= nil
end

-----------------------------------------------------------------------------------------
--
state_manager.markRangedAttackStart = function(self)
    self.rangedAttack = {
        time = os.clock()
    }

    return self.rangedAttack
end

-----------------------------------------------------------------------------------------
--
state_manager.markRangedAttackCompleted = function(self, success)
    self.rangedAttack = {
        time = 0,
        success = success
    }
end

-----------------------------------------------------------------------------------------
--
state_manager.getRangedAttack = function(self) 
    local ra = self.rangedAttack
    if ra then
        if ra.time == 0 then
            ra = nil
        elseif os.clock() - ra.time > RANGED_ATTACK_DELAY then
            self:markRangedAttackCompleted()
            ra = nil
        end
    end

    return ra
end

-----------------------------------------------------------------------------------------
--
state_manager.getRangedAttackSuccessful = function(self) 
    ra = self.rangedAttack
    return ra and ra.success
end

-----------------------------------------------------------------------------------------
--
state_manager.setSpellStart = function(self, spell, targetId)
    self.currentSpell = {
        time = os.clock(),
        spell = spell,
        spellId = spell and spell.id,
        targetId = targetId,
        interrupted = false
    }
    return self.currentSpell.time
end

-----------------------------------------------------------------------------------------
--
state_manager.setSpellCompleted = function(self, interrupted)
    self.currentSpell = {
        time = os.clock(),
        spell = nil,
        spellId = self.currentSpell and self.currentSpell.spellId,
        targetId = self.currentSpell and self.currentSpell.targetId,
        interrupted = interrupted
    }
end

state_manager.setOthersSpellStart = function(self, spell, actor, target)
    if spell and actor then
        local now = os.clock()
        self.othersSpells[actor.id] = {
            actorId = actor.id,
            time = now,
            expires = now + (spell.cast_time * 2) + 10,
            spell = spell,
            interrupted = false,
            targetId = target and target.id
        }
    end
end

state_manager.setOthersSpellCompleted = function(self, mob, interrupted)
    if type(mob) == 'table' and type(mob.id) == 'number' then
        self.othersSpells[mob.id] = nil
    end
end

state_manager.getOthersSpellInfo = function(self, mob)
    if type(mob) == 'table' and type(mob.id) == 'number' then
        local info = self.othersSpells[mob.id]
        if 
            info and
            info.expires > os.clock() 
        then
            return info
        end
    end
end

state_manager.clearOthersSpells = function(self, expiredOnly)
    if expiredOnly then
        local now = os.clock()
        for actorId, info in pairs(self.othersSpells) do
            if
                info and
                info.expires < now
            then
                self.othersSpells[actorId] = nil
            end
        end
    else
        self.othersSpells = { }
    end
end

state_manager.markTimedAbility = function(self, ability, target)
    self.timedAbilities[ability.id] = {
        ability = ability,
        time = os.clock(),
        target = target
    }
end

state_manager.getTimedAbilityInfo = function(self, abilityId)
    return self.timedAbilities[abilityId]
end

-----------------------------------------------------------------------------------------
-- 
state_manager.setMemberBuffs = function(self, buffs)
    -- Entity ID -> array of status IDs. Repeated IDs represent separate effects.

    self.memberBuffs = buffs or { }
end

-----------------------------------------------------------------------------------------
-- 
state_manager.getMemberBuffs = function(self)
    return self.memberBuffs or { }
end

-----------------------------------------------------------------------------------------
-- 

state_manager.getMemberBuffsFor = function (self, member)
    -- Use ourself if no mob is specified
    if member == nil then member = windower.ffxi.get_mob_by_target('me') end

    return self:getMemberBuffs()[member.id] or { }
end

-- One action-facing view for roster symbols, cursor targets and raw entities.
-- A complete snapshot (including an empty one) supersedes inferred effects.
function state_manager:getBuffsForEntity(mob, player)
    if not mob or not mob.id then return {} end
    if player and mob.id == player.id then return player.buffs or {} end
    local snapshot = self:getMemberBuffs()[mob.id]
    if snapshot and mob.spawn_type ~= SPAWN_TYPE_TRUST then return snapshot end
    local observed = self:getBuffsForMob(mob.id)
    if mob.spawn_type == SPAWN_TYPE_TRUST then
        return require('./lib/bard-songs').trustBuffs(mob,observed,os.time())
    end
    return observed
end

-- ID-based buff operations accept either an entity or its numeric ID.
local function mobBuffId(value)
    if type(value) == 'table' then value = value.id end
    if type(value) == 'number' and value > 0 and value < math.huge and value == math.floor(value) then
        return value
    end
end

-- A complete roster can confirm dismissal even when no action message arrived.
-- An unresolved slot with the same name may still be the out-of-range Trust.
local function trustInParty(record)
    local getParty = windower.ffxi.get_party
    local party = getParty and getParty()
    local expected = party and tonumber(party.party1_count)
    if not expected or expected < 1 or expected > 6 or not party.p0 then return end
    local known, unresolved = 0, false
    for slot = 0, 5 do
        local member = party['p' .. slot]
        if member and member.name then
            known = known + 1
            local id = (member.mob and member.mob.id) or member.id
            if id == record.id then return true end
            if (not id or id == 0) and member.name == record.name then unresolved = true end
        end
    end
    if known == expected and not unresolved then return false end
end

-- Validate the buff state for the given trust
state_manager.validateBuffsForMob = function (self, id)
    id = mobBuffId(id)
    if not id then return false end
    local value = self.mobBuffs[id]
    if value then
        local mob = windower.ffxi.get_mob_by_id(value.id)
        local isTrust = value.spawn_type == SPAWN_TYPE_TRUST
        local dismissed
        if isTrust then
            local inParty = trustInParty(value)
            dismissed = value.party_trust and inParty == false
            if inParty then value.party_trust = true end
        end
        local visible = mob and mob.valid_target
        local changed = visible and (
            mob.hpp == 0 or mob.index ~= value.index or mob.name ~= value.name or
            (isTrust and (mob.spawn_type ~= SPAWN_TYPE_TRUST or mob.status == 2 or mob.status == 3 or
                (value.owner_index and mob.owner_index and mob.owner_index > 0 and value.owner_index ~= mob.owner_index))) or
            (not isTrust and mob.spawn_type ~= SPAWN_TYPE_MOB
                and mob.spawn_type ~= SPAWN_TYPE_PET
                and not isMobPlayer(mob)))
        if dismissed or changed or (not visible and not isTrust) then
            self.mobBuffs[id] = nil
            return false
        else

            local obj = value
            local now = os.clock()
            local useTimer = isTrust or isMobPlayer(value) or value.spawn_type == SPAWN_TYPE_PET

            for index = #obj.buffs, 1, -1 do
                local buffId = obj.buffs[index]
                local byMe = obj.byMe[buffId]
                local expiration = obj.expirations and obj.expirations[buffId]
                -- A missed wear-off should not suppress crowd control indefinitely.
                local control = buffId==2 or buffId==19 or buffId==193 or buffId==7 or buffId==28 or buffId==10
                -- Also expire our own Helix if its wear-off message was missed.
                if (useTimer or not byMe or control or buffId==186)
                    and ((expiration and expiration <= now) or (not expiration and not byMe)) then
                    obj.byMe[buffId] = nil
                    if obj.actors then obj.actors[buffId] = nil end
                    if obj.expirations then obj.expirations[buffId] = nil end
                    if buffId==186 then obj.helix=nil end
                    table.remove(obj.buffs, index)
                end
            end


            -- If there are no buffs being tracked for this mob, then we're done
            if self.mobBuffs[id].buffs == nil or #self.mobBuffs[id].buffs == 0 then
                self:removeBuffsForMob(id)
                return false
            end

            -- Otherwise, we're valid!
            return true
        end
    end
end

-- Validate the entire trust buff state
state_manager.validateBuffsForMobs = function(self)
    local remove = { }
    for id, value in pairs(self.mobBuffs) do
        self:validateBuffsForMob(id)
    end
end

-- Remove all tracked buffs for this mob
state_manager.removeBuffsForMob = function(self, id)
    id = mobBuffId(id)
    if not id then return end
    if self.mobBuffs and self.mobBuffs[id] then
        self.mobBuffs[id] = nil
    end
end

-- Set the buff state of a trust
state_manager.setMobBuff = function(self, mob, buffId, activate, timer, byMe, actor, helix)
    if not activate and mob.spawn_type == SPAWN_TYPE_TRUST then
        require('./lib/bard-songs').removeTrustEffect(mob.id,buffId,os.time())
    end
    self:validateBuffsForMob(mob.id)

    if not self.mobBuffs[mob.id] then
        -- If this is a deactivation while there are no statuses, we can just bail
        if not activate then
            return
        end

        self.mobBuffs[mob.id] = {
            id = mob.id,
            index = mob.index,
            name = mob.name,
            spawn_type = mob.spawn_type,
            owner_index = mob.owner_index and mob.owner_index > 0 and mob.owner_index or nil,
            party_trust = mob.spawn_type == SPAWN_TYPE_TRUST and trustInParty(mob) == true,
            buffs = { },
            byMe = { },
            actors = { },
            expirations = { }
        }
    end

    local obj = self.mobBuffs[mob.id]
    local location = arrayIndexOf(obj.buffs, buffId)
    if location then
        if not activate then
            -- When found and deactivating, remove it
            table.remove(obj.buffs, location)

            -- Remove supplemental data
            if obj.byMe then obj.byMe[buffId] = nil end
            if obj.actors then obj.actors[buffId] = nil end
            if obj.expirations then obj.expirations[buffId] = nil end
            if buffId==186 then obj.helix=nil end

            return
        end
    end

    -- If we got to this point and aren't activating a buff, then it's not valid
    if not activate then
        return
    end

    -- If we don't have a location, create a new one
    if not location then
        location = #obj.buffs + 1
    end
       
    if not obj.byMe then
        obj.byMe = {}
    end

    if not obj.actors then
        obj.actors = {}
    end

    obj.byMe[buffId] = byMe
    obj.actors[buffId] = actor
    if buffId==186 then obj.helix=helix end
    obj.buffs[location] = buffId
    
    obj.expirations = obj.expirations or {}
    obj.expirations[buffId] = timer and os.clock() + timer or nil
end

function state_manager:clearTrackedTrustBuffs()
    for id, record in pairs(self.mobBuffs) do
        if record.spawn_type == SPAWN_TYPE_TRUST then self:removeBuffsForMob(id) end
    end
end

function state_manager:removeTrackedTrustBuff(id, buffId)
    local record = self.mobBuffs[id]
    if not buffId or not record then
        require('./lib/bard-songs').removeTrustEffect(id,buffId,os.time())
    end
    if not record or record.spawn_type ~= SPAWN_TYPE_TRUST then return end
    if buffId then
        self:setMobBuff(record, buffId, false)
    else
        self:removeBuffsForMob(id)
    end
end

-- Get the active buffs for the specified trust
state_manager.getBuffsForMob = function(self, id)
    id = mobBuffId(id)
    if not id then return {} end
    self:validateBuffsForMob(id)

    if self.mobBuffs[id] then
        return self.mobBuffs[id].buffs
    end

    return { }
end

state_manager.clearMobBuff = function(self, mob, buff, strict)
    local buffs = mob and
        self.mobBuffs and 
        self.mobBuffs[mob.id] and
        self.mobBuffs[mob.id].buffs

    if buffs and #buffs > 0 then
        local foundBuff = hasBuffInArray(buffs, buff, strict)
        if foundBuff then
            self:setMobBuff(mob, foundBuff.id, false)
        end
    end
end

-- Get the buffs for all trusts, indexed by mob id
state_manager.getBuffsForMobs = function(self)
    self:validateBuffsForMobs()

    local result = {}
    for id, value in pairs(self.mobBuffs) do
        result[id] = self.mobBuffs[id].buffs
    end

    return result
end

state_manager.getBuffedMobs = function(self)
    self:validateBuffsForMobs()
    local result = {}
    if self.mobBuffs then
        local next = 1
        for i, id in pairs(self.mobBuffs) do
            result[next] = i
            next = next + 1
        end
    end

    return result
end

state_manager.getBuffInfoForMob = function(self, id)
    id = mobBuffId(id)
    self:validateBuffsForMob(id)

    local result = {
        mob = nil,
        buffs = {},
        details = {}
    }

    local root = self.mobBuffs and self.mobBuffs[id]
    local now = os.clock()
    if root then
        local buffs = root.buffs
        if buffs then
            local expirations = root.expirations or { }
            local actors = root.actors or { }

            result.buffs = buffs

            for i, buffId in ipairs(buffs) do
                local expiration = tonumber(expirations[buffId])
                local actor = actors[buffId]
                local byMe = root.byMe and root.byMe[buffId]

                if expiration or actor or byMe then
                    result.details[buffId] = {
                        buffId = buffId,
                        expiry = expiration,
                        timer = (expiration and expiration - now) or nil,
                        actor = actor,
                        byMe = byMe,
                        helix = buffId==186 and root.helix or nil
                    }
                end
            end

            result.mob = windower.ffxi.get_mob_by_id(id)
        end
    end

    return result
end

--
-- Just get the direct mob buffs array for the given mob, without any extra
-- validation. Always returns an array, empty if no data is tracked.
state_manager.getRawBuffsForMob = function(self, id)
    id = mobBuffId(id)
    if not id then return {} end
    return self.mobBuffs and self.mobBuffs[id] and self.mobBuffs[id].buffs or {}
end

state_manager.keybindFunctions = function(self, unbind)
    if type(self.functions) == 'table' then    
        if unbind then
            -- Unbind all functions from their keys
            local unbinds = {}
            for key, fn in pairs(self.functions) do
                if type(fn) == 'table' and type(fn.bind) == 'string' then
                    unbinds[#unbinds + 1] = 'unbind %s':format(fn.bind)
                end
            end

            if #unbinds > 0 then
                windower.send_command(table.concat(unbinds, ';'))
                
                -- We need to give Windower a moment to complete this command, or we run the risk of re-binds
                -- happening out of sync and being left in an unbound state.
                coroutine.sleep(1)
            end
        else
            -- Bind all functions to their keys
            for key, fn in pairs(self.functions) do
                if
                    type(fn) == 'table' and
                    type(fn.bind) == 'string' and
                    type(fn.name) == 'string'
                then
                    windower.send_command('bind %s gbtfn "%s"':format(fn.bind, fn.name))
                end
            end
        end
    end
end

-----------------------------------------------------------------------------------------
--
state_manager.reset = function (self)
    self:keybindFunctions(true)

    self.currentTime = 0
    self.cycles = 0
    self.idleWakeTime = 0
    self.actionWakeTime = 0
    self.actionType = nil
    self.skillchain = { time = 0 }
    self:clearSkillchainTracking()
    self.mobAbilities = {}
    self.weaponSkill = { time = 0 }
    self.currentSpell = { time = 0 }
    self.othersSpells = { }
    self.timedAbilities = { }
    self.rangedAttack = { time = 0 }
    self.actionTypeStartTime = os.clock()
    self.actions = { }
    self.functions = {}
    self.vars = { }
    self.originalVars = {}
    self.variableScopes = nil
    --self.meritPointInfo = { current = 0, max = 30, limits = 0 }
    --self.capacityPointInfo = { capacityPoints = 0, jobPoints = 0, spentJobPoints = 0, totalJobPoints = 0 }
    -- self.memberBuffs = { }   -- Don't remove these; maintain state across reloads (of settings, NOT addon) since they are independent of that
    -- self.mobBuffs = { }    -- Don't remove these; maintain state across reloads (of settings, NOT addon) since they are independent of that
end

function state_manager:initializeVars(vars)
    self.originalVars = variableValues.copy(vars or {})
    self.vars = vars or {}
end

function state_manager:getOriginalVar(name)
    return variableValues.copy(variableValues.get(self.originalVars, name))
end

return state_manager
