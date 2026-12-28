local profiling=require('./lib/load-profile')
profiling.begin('startup modules')
__version = '1.0.13.0'
__name = 'Gambit'
__shortName = 'gbt'
__author = '@Kaiconure'
__commands = { 'gbt', 'gambit' }

_addon.version = __version
_addon.name = __name
_addon.shortName = __shortName
_addon.author = __author
_addon.commands = __commands

---------------------------------------------------------------------------------------------------
-- Action/execution diagnostics may be enabled directly, or implicitly by the
-- broader debug logging level. The explicit setting is never changed here, so
-- lowering verbosity restores its independently configured state.
function isDebugging()
    return settings and (settings.debugging
        or (tonumber(settings.verbosity) or 0) >= (VERBOSITY_DEBUG or 3))
end

---------------------------------------------------------------------------------------------------
-- Print a formatted message to the Windower console
function printDebug(format, ...)
    if isDebugging() then
        print('[%s] GBT: ':format(os.date("%X")) .. string.format(tostring(format) or '', ...))
    end
end

---------------------------------------------------------------------------------------------------
-- Print a formatted message to the Windower console, with stack trace included
function printDebugST(format, ...)
    if isDebugging() then
        printDebug(format, ...)
        printDebug('%s', debug.traceback())
    end
end

require('sets')
require('vectors')

extdata = require('extdata')
resources = require('resources')
packets = require('packets')
config = require('config')
files = require('files')
bit = require('bit')

texts = require('texts')
images = require('images')

skillchain_helper = require('lib/skillchain-helper')
local selfSpellState = require('./lib/self-spell-state')
local luopan = require('./lib/luopan')
local bardSongs = require('./lib/bard-songs')
bardSongs.init(resources)
local actionWait = require('./lib/action-wait')
local dispatchReadiness = require('./lib/dispatch-readiness')
local contextSend = require('./lib/context-send')
local partyAggro = require('./lib/party-aggro')
local keyBroadcast = require('./lib/key-broadcast')
local selfActionState = require('./lib/self-action-state')
local actionObservation = require('./lib/action-observation')
local partyAlignment = require('./lib/party-alignment')
local handleActionEffects

require('ux/core')

require('actions')

json = require('./lib/jsonlua')
directionality = require('./lib/directionality')
executionFactory = require('./lib/execution-factory')
local jobInfoRecords = require('./lib/job-info')
local weaponSkillInfo = require('./lib/weapon-skill-info')

meta = meta or {}
meta.erase = require('./meta/erase') or {}
meta.dispel = require('./meta/dispel') or {}
meta.monster_abilities = require('./meta/monster_abilities') or {}
meta.trusts = require('./meta/trusts')
meta.jobs_with_mp = require('./meta/jobs_with_mp')
meta.buffs = require('./meta/buffs')
meta.immanence = require('./meta/immanence')

require('./lib/logging')
require('./lib/helpers')
require('./lib/settings')
require('./lib/resx')
require('./lib/eventing')
require('./lib/commands')
require('./lib/target-processing')
require('./lib/multi-stage-compiler')

inventory = require('./lib/inventory')
smartMove = require('./lib/smart-move')

actionStateManager = require('./lib/action-state-manager')
require('./lib/action-processing')

partyInfo = require('./lib/party-info')

ActionContext = require('./lib/action-context')

globals = {
    enabled             = false,
    pause_count         = 0,
    isSpellCasting      = false,
    isRangedAttacking   = false,
    target              = nil,
    currentZone         = nil,
    player              = nil,      -- The most recent context-based player object
    me                  = nil,      -- The most recent context-based 'me' mob,
    logged_in           = false,
    shutting_down       = false,
    zoneEntryTime       = 0,
    selfName = __name,
    selfShortName = __shortName,
    selfCommand = __commands[1],
    language = 'en',
    actionsEnabled = true,
    autoFollowIndex = nil,
    latest_npc_activation = 0,
    spells = {},
    action_processor_started = false,
    ipc_sender_started = false,
    suppress_logging = true,
    cloud_panel = nil,

    ipc_positions = {},
    ipc_positions_by_index = {},

    ipc_job_info = {},

    last_broadcast_pos = nil
}

globals.pause = function() 
    globals.pause_count = math.max(globals.pause_count + 1, 1)
end

globals.unpause = function()
    globals.pause_count = math.min(globals.pause_count - 1, 0)
end

globals.paused = function()
    return globals.pause_count > 0
end

---------------------------------------------------------------------------------------------------
-- Sends packets that request certain currency updates from the game
function requestCurrencies()
    -- Sparks
    local sparks_packet = packets.new('outgoing', 0x117, {["_unknown2"]=0})
    packets.inject(sparks_packet)

    -- Conquest Points and Imperial Standing
    local conquest_packet = packets.new('outgoing', 0x05A, {["_unknown2"]=0})
    packets.inject(conquest_packet)

    -- Bayld, Escha beads/silt, Ambuscade points, and other newer currencies.
    packets.inject(packets.new('outgoing', 0x115))
end

---------------------------------------------------------------------------------------------------
-- Extracts a uint32 value from a byte-encoded string at the specified offset
function unpack_uint32(data, offset)
    local result = 0
    for i = 0, 3 do
        local byte = string.byte(data[offset + i])
        result = bit.bor(result, bit.lshift(byte, i * 8))
    end

    return result
end


local MAX_MOB_OVERRIDE_DISTANCE_2   = (50 * 50)     -- Maximum mob override distance squared

function applyMobOverrides(mob, force_refresh)
    if mob and mob.id then
        -- We won't re-override a mob unless the force flag was set
        if true then --force_refresh or not mob.has_overrides then
            local key = tostring(mob.id)
            local data = key and globals.ipc_positions[key]

            -- Only perform ipc positioning overrides if we're in the same zone
            if 
                data and
                data.zone and
                data.zone > 0 and
                globals.currentZone and
                data.zone == globals.currentZone.id and
                globals.me and
                globals.me.valid_target
            then
                local delta_x = (data.x - globals.me.x)
                local delta_y = (data.y - globals.me.y)
                local distance_squared = (delta_x * delta_x) + (delta_y * delta_y)

                if distance_squared <= MAX_MOB_OVERRIDE_DISTANCE_2 then
                    mob.x = data.x
                    mob.y = data.y
                    mob.z = data.z or mob.z
                    mob.distance = distance_squared
                    mob.has_overrides = true
                    mob.heading = data.heading or mob.heading
                    -- mob.was_valid_target = mob.valid_target
                    -- mob.valid_target = true
                end
            end

            if data then
                mob.last_updated = data.t
            end
        end
    end

    return mob
end

function getMobById(id, raw_only)
    local mob = windower.ffxi.get_mob_by_id(id)
    if not raw_only then
        return applyMobOverrides(mob or globals.ipc_positions[tostring(id)])
    end

    return mob
end

function getMobByIndex(index, raw_only)
    local mob = windower.ffxi.get_mob_by_index(index)
    if not raw_only then
        return applyMobOverrides(mob or globals.ipc_positions_by_index[tostring(index)])
    end

    return mob
end

--------------------------------------------------------------------------------------
-- Initialize trust data structures
function initTrustData()
    if not globals.spells.trust then
        globals.spells.trust = resources.spells:type('Trust')
    end

    if not meta.trusts_by_party_name then
        meta.trusts_by_party_name = { }
        for id, trust in pairs(meta.trusts) do
            if trust and trust.id and trust.party_name then
                local lower_name = string.lower(trust.party_name)
                if not meta.trusts_by_party_name[lower_name] then
                    meta.trusts_by_party_name[lower_name] = { }
                end
                table.insert(meta.trusts_by_party_name[lower_name], trust)
            end
        end
    end
end

--------------------------------------------------------------------------------------
-- Make a command that can be run against this addon with an optional wait afterward
function makeSelfCommand(command, wait)
    local command = string.format('%s %s;',
        globals.selfCommand,
        command)
    
    if type(wait) == 'number' and wait > 0 then
        command = command .. string.format('wait %d;', wait)
    end

    return command
end

--------------------------------------------------------------------------------------
-- Run a command against this addon
function sendSelfCommand(command, wait)
    windower.send_command(makeSelfCommand(command, wait))
end

--------------------------------------------------------------------------------------
-- Broadcasts your job info to other alts on the IPC channel
function sendJobInfoIpc(player)
    player = player or windower.ffxi.get_player()
    if player and player.name and player.main_job and player.main_job_level then
        windower.send_ipc_message('job -n %s -main %s -main-l %d -sub %s -sub-l %d':format(
            player.name,
            player.main_job,
            player.main_job_level or 0,
            player.sub_job or 'n/a',
            player.sub_job_level or 0
        ))
    end
end

-- Request fresh job info from every local instance, including ourselves.
function syncJobInfoIpc()
    windower.send_ipc_message('job -sync')
    sendJobInfoIpc()
end

local lastWeaponSkillSnapshot
function sendWeaponSkillInfoIpc(onlyChanged)
    local player = windower.ffxi.get_player()
    local abilities = windower.ffxi.get_abilities()
    local encoded = weaponSkillInfo.encode(abilities and abilities.weapon_skills)
    if not player or not player.name or not encoded then return end
    local snapshot = player.name .. ':' .. encoded
    weaponSkillInfo.apply(player.name, encoded)
    if not onlyChanged or snapshot ~= lastWeaponSkillSnapshot then
        windower.send_ipc_message('wsinfo -n ' .. player.name .. ' -ids ' .. encoded)
        lastWeaponSkillSnapshot = snapshot
    end
end

function syncWeaponSkillInfoIpc()
    windower.send_ipc_message('wsinfo -sync')
    sendWeaponSkillInfoIpc()
end

function reloadSettings(actionsName, bypassActions, namespaceOverride, outputProcessed)
    profiling.begin('settings reload')
    profiling.start('settings/imports')
    executionFactory.clear()
    inventory.printDebug = nil

    bypassActions = bypassActions and settings.actions ~= nil

    settings = loadSettings(actionsName, bypassActions, namespaceOverride, outputProcessed)
    if not bypassActions then smartMove:stop() end
    smartMove:resetWaypointRoutes()
    profiling.stop('settings/imports')
    logging_settings.verbosity = settings.verbosity

    -- We will not recompile actions or reset the current mob if this is a settings-only reload
    if not bypassActions then
        recompileActions()
        -- stop() already cancelled the worker. Waiting on it again would
        -- yield inside the namespace command's protected reload.
        resetCurrentMob(nil, true, nil, true)
    end

    smartMove:applySettings(settings)
    smartMove:setMobLookupFunctions(getMobById, getMobByIndex)

    if globals.cloud_panel then
        globals.cloud_panel:configure(settings.cloudPanel)
    end
    if globals.status_panel then
        profiling.start('panel')
        local ok, err = pcall(function()
            local panelOptions = loadPanelSettings()
            if bypassActions then
                globals.status_panel:configure(panelOptions)
            else
                globals.status_panel:configureForActionReload(panelOptions)
            end
        end)
        if ok then globals.status_panel_ready = true end
        if not ok then writeError('Could not load panel settings: ' .. tostring(err)) end
        profiling.stop('panel')
    end
    if globals.event_system then
        profiling.start('events')
        local ok,err=pcall(function() globals.event_system:reload(outputProcessed) end)
        if not ok then writeError('Could not load event rules: '..tostring(err)) end
        profiling.stop('events')
    end

    if isDebugging() then
        inventory.printDebug = printDebug
    end
    -- Full reloads report after the action processor finishes compilation.
    if not actionStateManager.needsRecompile then
        reportLoadedSettings()
    end
    profiling.finish(profiling.report)
end

-- Player status change
local lastLeaderSettingsCheck = 0
local function enhancedAggroActive()
    return partyAggro.enhancedActive(settings, globals.currentZone,
        settings and settings.enhancedAggroDetection and windower.ffxi.get_player())
end

local function configurePartyAggro()
    local zone = globals.logged_in and globals.currentZone
    partyAggro.configure(zone and zone.id > 0 and zone.id or nil)
    return zone and zone.id > 0
end

windower.register_event('prerender', function()
    local now = os.clock()
    dispatchReadiness.tick()
    keyBroadcast.tick(windower,now)
    if configurePartyAggro() then partyAggro.tick(windower, now, os.time(), partyInfo) end
    selfSpellState.expire(actionStateManager,globals,now)
    luopan.tick(windower.ffxi,now)
    if globals.isRangedAttacking and not actionStateManager:getRangedAttack() then
        globals.isRangedAttacking = false
    end
    if now - lastLeaderSettingsCheck < 1 then return end
    lastLeaderSettingsCheck = now
    if globals.logged_in then
        contextSend.tick(windower,now)
        bardSongs.tick(windower.ffxi.get_player(),windower.ffxi.get_party() or {},os.time())
    end
    if checkLeaderSettings then checkLeaderSettings() end
end)

windower.register_event('keyboard', function(dik, down, flags, blocked)
    return keyBroadcast.keyboard(windower,writeMessage,dik,down,flags,blocked)
end)

windower.register_event('lose focus', keyBroadcast.clearPressed)

windower.register_event('status change', function(new_id, previous_id)

    if new_id == 5 or new_id == 85 then
        require('./lib/follow-distance').resetTransient()
    end

    local previous_status   = previous_id and resources.statuses[previous_id]
    local new_status        = new_id and resources.statuses[new_id]

    -- printDebug('Status change: %d (%s) to %d (%s)':format(
    --     previous_id or -1, 
    --     previous_status and previous_status.name or 'n/a/',
    --     new_id or -1,
    --     new_status and new_status.name or 'n/a/'
    -- ))

    if
        new_id and
        new_id ~= STATUS_ENGAGED
    then
        --printDebug('Resetting mob due to status change.')
        resetCurrentMob(nil, true)

        -- We'll unfollow once battle has ended to avoid the possibility of running
        -- off into space if autofollow was enabled
        windower.ffxi.follow(-1)
    -- elseif 
    --     new_id == 2 or  -- Dead
    --     new_id == 3 or  -- Dead while engaged
    --     new_id == 5 or  -- On a chocobo
    --     new_id == 85    -- On a mount that is not a chocobo
    -- then
    --     resetCurrentMob(nil, true)
    end
end)

---------------------------------------------------------------------
-- Zoned
windower.register_event('zone change', function(zone_id)
    bardSongs.reset()
    luopan.reset()
    if not zone_id then
        return
    end

    require('./lib/reactions').clear('zone changed')
    partyAggro.reset()
    require('./lib/session-variables').reset('panel_checklists')
    require('./lib/session-variables').reset('panel_branches')
    require('./lib/follow-distance').resetTransient()
    smartMove:stop()
    smartMove:resetWaypointRoutes()

    -- Store the new zone
    globals.currentZone = zone_id > 0 and resources.zones[zone_id] or nil
    globals.zoneEntryTime = os.clock()

    -- Clear tracking info
    actionStateManager:clearOthersSpells()
    actionStateManager:clearSkillchainTracking()
    actionStateManager:clearEnemyActionsInProgress()
    actionStateManager:setMemberBuffs({})
    actionStateManager:clearTrackedTrustBuffs()

    local player = windower.ffxi and windower.ffxi.get_player()
    if
        player and
        (player.status == 2 or player.status == 3)  -- 2 is DEAD, 3 is ENGAGED DEAD (don't ask me what the difference is)

        -- NOTE: No longer disable on zone change unless dead

        -- player == nil or
        -- player.status == nil or
        -- not (player.status == 85 or player.status == 5)
    then
        -- Disable all the things unless we're mounted
        sendSelfCommand('disable -quiet')
    end
    resetCurrentMob(nil, true)
end)

---------------------------------------------------------------------
-- Addon loaded
windower.register_event('load', function()
    profiling.finish()
    profiling.begin('startup handler')
    if 
        not windower or
        not windower.ffxi
    then
        return
    end

    partyAlignment.attach({
        ffxi = windower.ffxi,
        json = json,
        clock = os.clock,
        send = function(message) windower.send_ipc_message(message) end
    })
    profiling.checkpoint('party alignment attach')

    initTrustData()
    profiling.checkpoint('trust data initialization')

    local equipmentService=require('./lib/equipment/init')
    profiling.checkpoint('equipment module loading')
    globals.equipment_manager = equipmentService.new({
        windower=windower,inventory=inventory,packets=packets,resources=resources,
        restoreGear=function()
            local runtime=globals.event_system and globals.event_system.runtime
            local player=windower.ffxi.get_player()
            local category=player and (player.status==1 and 'battle' or player.status==0 and 'idle')
            if not runtime or not category then return end
            local vars=runtime:eventVariables()
            local context=ActionContext.createTemporary('encumbrance removed',{vars=vars,original=runtime.config.vars})
            if context and vars.gear and vars.gear[category] then context.equipMany(vars.gear[category]) end
        end,
        context=ActionContext.createTemporary,
        report=function(message) writeError('[equipment] '..message) end,
        diagnostic=function(message)
            if isDebugging() then writeError('[equipment] '..message) end
        end,
        debug=function(message) writeDebug(message) end,
        debugEnabled=function() return hasVerbosity(VERBOSITY_DEBUG) end,
        formatCount=function(count) return text_number(count, Colors.debug) end,
    })
    inventory.equipment_manager=globals.equipment_manager
    profiling.checkpoint('equipment service initialization')
    dispatchReadiness.attach({
        clock=os.clock,
        position=function() return windower.ffxi.get_mob_by_target('me') end,
        enabled=function() return globals.enabled and globals.logged_in and globals.actionsEnabled~=false end,
        pause=function(token) return smartMove:pauseForCast(token) end,
        release=function(token) smartMove:releaseCast(token) end,
    })
    smartMove.onStop=dispatchReadiness.reset
    local reactionMovementOwner={}
    globals.blue_magic=require('./lib/blue-magic/service').new({
        ffxi=windower.ffxi,resources=resources,
        available=function() return globals.equipment_manager:isReady() end,
        report=function(message) writeMessage('[BLU] '..message) end,
    })
    globals.event_system = require('./lib/events/init').new({
        blueMagic=globals.blue_magic,
        reactions={
            preempt=dispatchReadiness.preempt,
            acquireMovement=function() return smartMove:acquireMovement(reactionMovementOwner) end,
            releaseMovement=function() smartMove:releaseMovement(reactionMovementOwner) end,
            movement={
                available=function()
                    local player=windower.ffxi.get_player()
                    if not globals.enabled or not globals.logged_in or globals.actionsEnabled==false
                        or not player or (player.status~=0 and player.status~=1) then return false end
                    local blocked={Bind=true,Sleep=true,Stun=true,Petrification=true,Terror=true}
                    for _,id in ipairs(player.buffs or {}) do
                        local buff=resources.buffs[id]
                        if buff and blocked[buff.en or buff.name] then return false end
                    end
                    return true
                end,
                mob=windower.ffxi.get_mob_by_id,
                me=function() return windower.ffxi.get_mob_by_target('me') end,
                start=function(x,y) return smartMove:moveTo(x,y,true,reactionMovementOwner,{emergency=true}) end,
                cancel=function(id) smartMove:cancelJob(id,true,reactionMovementOwner) end,
                job=function(id) return smartMove:getJobInfo(id,true) end,
                clock=os.clock,tolerance=smartMove.tolerance,
            },
            log=function(message) print(message) end,
            clock=os.clock,
            enabled=function() return globals.enabled and globals.logged_in end,
            player=windower.ffxi.get_player,
            me=function() return windower.ffxi.get_mob_by_target('me') end,
            mob=windower.ffxi.get_mob_by_id,
            isEnemy=function(id)
                local mob=windower.ffxi.get_mob_by_id(id)
                return mob and mob.spawn_type==SPAWN_TYPE_MOB
            end,
            battleTarget=function()
                local target=windower.ffxi.get_mob_by_target('t')
                if not target or target.spawn_type~=SPAWN_TYPE_MOB then
                    target=windower.ffxi.get_mob_by_target('bt')
                end
                if target and target.spawn_type==SPAWN_TYPE_MOB and target.valid_target and target.hpp>0 then
                    return target
                end
            end,
            targetId=function()
                local target=windower.ffxi.get_mob_by_target('t')
                if target and target.spawn_type==SPAWN_TYPE_MOB and target.valid_target and target.hpp>0 then
                    return target.id
                end
                target=globals.target and globals.target:mob()
                return target and target.id
            end,
            zone=function() local info=windower.ffxi.get_info();return info and info.zone end,
            cancelMovement=function() smartMove:cancelJob(nil,true,reactionMovementOwner) end,
            cancelReactionMovement=function(jobId) smartMove:cancelJob(jobId,true,reactionMovementOwner) end,
            unlock=function() windower.send_command('input /lockon') end,
            faceAway=function(target) directionality.faceAwayFromTarget(target) end,
            faceAfterMovement=function(actor)
                local target=windower.ffxi.get_mob_by_target('bt')
                if not actor or (target and target.id~=actor.id) then return end
                local heading,delta=directionality.faceTarget(actor,true)
                if heading and delta>math.rad(5) then windower.ffxi.turn(heading) end
            end,
            restore=function(id,targetOnly)
                if targetOnly then
                    local target=windower.ffxi.get_mob_by_target('t')
                    if target and target.spawn_type==SPAWN_TYPE_MOB then directionality.faceTarget(target) end
                    return
                end
                local target=windower.ffxi.get_mob_by_target('bt')
                if target and target.id==id then directionality.faceTarget(target) end
            end,
        },
        windower=windower,packets=packets,resources=resources,
        writeProcessed=writeJsonToFile,
        writeDiscovery=function(path,result)
            assert(files.new(path):create_path())
            require('./lib/events/discovery-export').write(windower.addon_path..path,result)
        end,
        context=ActionContext.createTemporary,
        externalEnemyActions=true,
        externalSelfSpells=true,
        externalSelfResults=true,
        observeSelfResult=function(observation)
            selfActionState.apply(observation,actionStateManager,globals)
            luopan.observe(observation,windower.ffxi,os.clock())
        end,
        observeSelfSpell=function(observation)
            selfSpellState.apply(observation,actionStateManager,globals)
            luopan.observe(observation,windower.ffxi,os.clock())
        end,
        afterSelfSpell=reportSelfSpellObservation,
        observeEnemy=function(observation)
            actionStateManager:observeEnemyAction(observation)
        end,
        afterEnemy=reportEnemyObservation,
        afterAction=function(action)
            if configurePartyAggro() then partyAggro.observe(action, windower.ffxi, os.clock(), os.time()) end
            return handleActionEffects(action)
        end,
        schedule=function(fn,delay) return coroutine.schedule(fn,delay) end,
        report=function(message) writeError('[events] '..message) end,
        notifyWeakness=function(message,confirmed)
            writeMessage('[abyssea] '..message,confirmed and Colors.green or Colors.gold)
        end,
        announce=function(message) writeMessage('[events] '..message) end,
        debug=function(message) writeDebug('[events] '..message) end,
        diagnostic=function(message) printDebug('[events] %s',message) end,
        formatPath=text_file,
        barrier=function(fn,ready) globals.equipment_manager:barrier(fn,ready) end,
        equipmentSession=function() return globals.equipment_manager:session() end,
        equipmentPending=function() return #globals.equipment_manager.queue.batches>0 end,
        traceEquipment=function()
            local function slots(confirmed)
                local result={}
                for slot,item in pairs(globals.equipment_manager.queue:view(confirmed)) do result[tostring(slot)]=item end
                return result
            end
            return {confirmed=slots(true),planned=slots(false)}
        end,
        verifyEquipment=function() return globals.equipment_manager.queue.confirmed end,
        verifyReport=function(message) writeMessage('[verify] '..message) end,
        zoneReady=function() return globals.equipment_manager:isReady() end,
        clearEquipmentLocks=function() globals.equipment_manager:clearLocks() end,
        abilityReady=function(player,ability)
            local timers=windower.ffxi.get_ability_recasts()
            local remaining=timers and timers[ability.recast_id]
            if type(remaining)~='number' then return nil end
            -- Ready and Quick Draw use charges; their positive recharge timer
            -- alone does not prove that no usable charge remains.
            if ability.recast_id==102 or ability.recast_id==195 then return nil end
            if ability.recast_id==231 and getAvailableStratagems(player,timers)>0 then return true end
            return remaining<=0
        end,
    })
    -- Legacy cloud-panel code/assets/settings are retained, but no display is
    profiling.checkpoint('event service initialization')
    -- created. The status panel is the supported UI, regardless of saved flags.
    globals.status_panel_ready = false
    globals.status_panel = require('./lib/ux/status-panel').new({
        windower=windower, texts=texts, images=images,
        enabled=function() return globals.enabled end,
        strategy=getTargetStrategy,
        maxDistance=function() return settings.maxDistance end,
        canShareClaim=function(mob) return partyInfo:canShareClaimOnMob(mob) end,
        aggroEntries=function()
            if settings then
                local timestamp=os.time()
                local player=windower.ffxi.get_player()
                local shared=partyInfo.isSharedClaimScenario(globals.currentZone,player)
                local entries,enhanced=partyAggro.list(windower.ffxi,partyInfo,timestamp,
                    not not settings.enhancedAggroDetection,settings,false,shared)
                partyAggro.tracePanel(entries,windower.ffxi,partyInfo,timestamp,enhanced,settings,writeMessage,shared)
                return entries,enhanced,shared
            end
        end,
        loggedIn=function() return globals.logged_in end,
        ready=function()
            return globals.status_panel_ready and not actionStateManager.needsRecompile
                and windower.ffxi.get_player()~=nil and windower.ffxi.get_mob_by_target('me')~=nil
        end,
        toggle=function() sendSelfCommand('toggle') end,
        context=ActionContext.createTemporary,
        subscribe=subscribeGambitLog,
        save=savePanelSettings,
    })
    profiling.checkpoint('status panel initialization')

    smartMove:setLogger(writeDebug, writeTrace)

    local bind_toggle       = 'bind !~g ' .. makeSelfCommand('toggle')          -- Shift+Alt+G
    local bind_follow       = 'bind %^f ' .. makeSelfCommand('follow -toggle')  -- Ctrl+F
    local bind_touch_all    = 'bind %~t ' .. makeSelfCommand('touch -t -all')   -- Shift+T
    local bind_touch        = 'bind %!t ' .. makeSelfCommand('touch -t')        -- Alt+T
    local bind_tap_all      = 'bind %~p ' .. makeSelfCommand('tap -t -all')     -- Shift+P
    local bind_tap          = 'bind %!p ' .. makeSelfCommand('tap -t')          -- Alt+P

    -- writeMessage('bind_toggle: ' .. text_green(bind_toggle))
    -- writeMessage('bind_follow: ' .. text_green(bind_follow))

    windower.send_command(bind_toggle)      -- Toggle automation
    windower.send_command(bind_follow)      -- Toggle follow automation
    windower.send_command(bind_touch_all)   -- Have all active characters touch your current target
    windower.send_command(bind_touch)       -- Touch your current target
    windower.send_command(bind_tap_all)     -- Have all active characters tap your current target
    windower.send_command(bind_tap)         -- Tap your current target

    windower.send_command('alias gbtfn gbt func -n')
    windower.send_command('alias gbtta gbt target -n')

    windower.send_command('alias varget gbt varget')
    windower.send_command('alias varset gbt varset')
    profiling.checkpoint('movement logger, key bindings and aliases')

    -- Store the current zone
    local info = windower.ffxi.get_info()
    if info and info.logged_in then
        globals.logged_in = true
        globals.suppress_logging = false

        writeMessage('')
        writeMessage(string.format(' ===== Welcome to %s v%s! ===== ', globals.selfName, __version), Colors.green)
        writeMessage('    Use Shift+Alt+G to toggle automation.', Colors.blue)
        writeMessage('')

        globals.currentZone = info and info.zone > 0 and resources.zones[info.zone] or nil
        globals.language = info.language
        profiling.checkpoint('login state, welcome and zone resources')

        -- Store self info
        local me = windower.ffxi.get_mob_by_target('me')
        globals.me_id = me and me.id
        globals.me_name = me and me.name

        -- Reload all settings
        resetCurrentMob(nil, true)
        profiling.checkpoint('self state and target reset')
        reloadSettings()
        profiling.checkpoint('settings reload (inclusive)')

        requestCurrencies()
        profiling.checkpoint('currency requests')

        -- Request everyone's job info via IPC. Wait a moment to handle the case where
        -- we're doing a global reload (and thus other alts may not yet be ready to receive the message).
        coroutine.schedule(function()
            syncJobInfoIpc()
            syncWeaponSkillInfoIpc()
        end, 3.0)
        profiling.checkpoint('IPC sync scheduling')
    else
        globals.suppress_logging = true

        -- The loadSettings function properly handles stubbed out defaults when no user is logged in
        settings = loadSettings()
        profiling.checkpoint('logged-out settings load')
    end

    -- Kick off background threads
    coroutine.schedule(cr_actionProcessor, 0)
    coroutine.schedule(cr_ipcSender, 0)
    profiling.checkpoint('background thread scheduling')
    profiling.finish()
end)

---------------------------------------------------------------------
-- Login
windower.register_event('login', function ()
    globals.status_panel_ready = false
    actionStateManager:setConquestInfo()
    actionStateManager:setCurrencyInfo(nil)

    if 
        not windower or
        not windower.ffxi
    then
        return
    end

    globals.logged_in = true
    globals.suppress_logging = false

    initTrustData()

    writeMessage('')
    writeMessage(string.format(' ===== Welcome to %s v%s! ===== ', globals.selfName, __version), Colors.green)
    writeMessage('    Use Shift+Alt+G to toggle automation.', Colors.blue)
    writeMessage('')

    -- Store the current zone
    local info = windower.ffxi.get_info()
    globals.currentZone = info and info.zone > 0 and resources.zones[info.zone] or nil
    globals.language = info.language

    -- Store self info
    local me = windower.ffxi.get_mob_by_target('me')
    globals.me = me
    globals.me_id = me and me.id
    globals.me_name = me and me.name

    sendSelfCommand('disable')
    
    -- Reload all settings
    resetCurrentMob(nil, true)
    reloadSettings()

    requestCurrencies()

    syncJobInfoIpc()
    syncWeaponSkillInfoIpc()
end)

windower.register_event('logout', function()
    bardSongs.reset()
    luopan.reset()
    keyBroadcast.reset()
    actionStateManager:setMemberBuffs({})
    actionStateManager:clearSkillchainTracking()
    actionStateManager:clearEnemyActionsInProgress()
    actionStateManager:clearTrackedTrustBuffs()
    contextSend.reset(windower)
    partyAggro.reset()
    partyAlignment.reset()
    globals.last_ability = nil
    globals.last_spell = nil
    globals.status_panel_ready = false
    resetNamespaceStartup()
    globals.logged_in = false
    globals.suppress_logging = true

    globals.me = nil
    globals.me_id = nil
    globals.me_name = nil
end)

---------------------------------------------------------------------
-- Addon unloaded
windower.register_event('unload', function()
    keyBroadcast.reset()
    print('Gambit: Shutdown notification received.')

    contextSend.reset(windower)
    globals.logged_in = false
    globals.shutting_down = true
    smartMove:shutdown()
    if globals.event_system then
        globals.event_system:destroy()
        globals.event_system=nil
    end
    if globals.equipment_manager then
        globals.equipment_manager:destroy()
        globals.equipment_manager=nil
        inventory.equipment_manager=nil
    end
    if globals.status_panel then
        globals.status_panel:destroy()
        globals.status_panel = nil
    end

    resetCurrentMob(nil, true)
    windower.send_command('unbind !~G;')    -- Unbind the automation toggle key

    coroutine.sleep(1.0)
end)


local CATEGORY_SPELL_START          = 8     -- action.category=8, action.param = 24931
local CATEGORY_SPELL_INTERRUPT      = 8     -- action.category=8, action.param = 28787
local CATEGORY_SPELL_END            = 4

local CATEGORY_RANGED_START         = 12     -- action.category=12, action.param = 24931
local CATEGORY_RANGED_INTERRUPT     = 12     -- action.category=12, action.param = 24931
local CATEGORY_RANGED_END           = 2

local CATEGORY_JOB_ABILITY_1        = 6     -- Most job abilities fall into this category
local CATEGORY_JOB_ABILITY_2        = 3     -- Many direct-damage abilities such as WS or Jumps
local CATEGORY_JOB_ABILITY_3        = 14    -- Non-blinkable abilities such as jigs/sambas/flourishes

local PARAM_STARTED                 = 24931 -- Normal start
local PARAM_INTERRUPTED             = 28787 -- Interrupted before completion

---------------------------------------------------------------------
-- Handle actions
windower.register_event('action', function(action)
    if 
        not windower or
        not windower.ffxi
    then
        return
    end

    if
        action == nil or
        action.actor_id == nil or
        action.param == nil
    then
        return
    end

    local player        = windower.ffxi.get_player()
    if action.category == 4 then
        bardSongs.observe(action,player,windower.ffxi.get_party() or {},os.time(),windower.ffxi)
    end
    if not player or action.actor_id ~= player.id then
        return
    end
    local started = action.category == CATEGORY_RANGED_START and action.param == PARAM_STARTED
    local interrupted = action.category == CATEGORY_RANGED_INTERRUPT and action.param == PARAM_INTERRUPTED
    local completed = action.category == CATEGORY_RANGED_END
    if not (started or interrupted or completed) then return end

    globals.isRangedAttacking = started
    if started then
        actionStateManager:markRangedAttackStart()
    else
        actionStateManager:markRangedAttackCompleted(completed)
    end
    local target = action.targets and action.targets[1]
    actionWait.observe({kind='ranged_attack', phase=started and 'mid' or 'post',
        id=not interrupted and 0 or nil, target_id=target and target.id,
        outcome=completed and 'completed' or (interrupted and 'interrupted' or nil)},os.clock())
end)

---------------------------------------------------------------------
-- Job change
windower.register_event('job change', function()
    if globals.blue_magic then globals.blue_magic:reset() end
    bardSongs.reset()
    luopan.reset()
    if 
        not windower or
        not windower.ffxi
    then
        return
    end

    sendJobInfoIpc()

    -- actionStateManager:setMeritPointInfo(0, 0, 0)
    -- actionStateManager:setCapacityPointInfo(0, 0, 0)

    reloadSettings()
end)

---------------------------------------------------------------------
-- Addon command
windower.register_event('addon command', function (command, ...)
    if 
        not windower or
        not windower.ffxi
    then
        return
    end

    local args = {...}
    
    for i, arg in ipairs(args) do
        if type(arg) == 'table' then
            local message = string.format(
                'Command [%s] called with argument %d as a table value. Value=%s',
                command,
                i,
                json.stringify(arg))
            writeMessage(message)
            print(message)
        end
    end

    commands.process(command, args)
end)

windower.register_event('ipc message', function (msg)
    --print('in ipc message with msg: %s':format(tostring(msg) or 'nil'))
    if
        not globals.logged_in or
        not globals.currentZone or
        globals.currentZone.id <= 0
    then
        return
    end

    --printDebug('IPC message received: [%s]':format(msg))

    if require('./lib/party-cover').receive(msg, globals.currentZone.id, windower.ffxi, os.clock()) then return end
    configurePartyAggro()
    if partyAggro.receive(windower,msg,os.clock(),os.time())
        or contextSend.receive(windower,msg) or partyAlignment.receive(msg) then return end
    msg = msg or ''--string.lower(msg or '')

    local split = msg:split(' ', string.encoding.shift_jis)
    if #split < 1 then
        return
    end

    local command = split[1]
    local args = split--{table.unpack(split, 2)} -- Note: We don't need to actually extract the command name due to how we handle args below

    --print('IPC message received: [%s] with %d arg(s)':format(command or 'nil', #args))
    -- for i = 1, #args do
    --     print('  %d: [%s]':format(i, args[i]))
    -- end

    --print('command: %s':format(command or 'nil'))

    if command == 'pos' then
        -- Start by grabbing and validating the id
        local id = tonumber(getArgValue(args, '-id'))
        if id == nil or id <= 0 then
            return
        end

        local key = tostring(id)

        -- Now get the zone, x, y, and z positions
        local zone = tonumber(getArgValue(args, '-zone'))
        local x = tonumber(getArgValue(args, '-x'))
        local y = tonumber(getArgValue(args, '-y'))
        local z = tonumber(getArgValue(args, '-z'))
        local heading = tonumber(getArgValue(args, '-h'))
        local index = tonumber(getArgValue(args, '-index'))

        -- Invalid configs should result in a clearing of the stored values
        if
            not zone or
            not x or
            not y 
        then
            globals.ipc_positions[key] = nil
            if index then
                local index_key = tostring(index)
                local by_index = index_key and globals.ipc_positions_by_index[index_key]
                if by_index and by_index.id == id then
                    globals.ipc_positions_by_index[index_key] = nil
                end
            end
            return
        end

        -- Do not store data for positions out of this zone, and clear the table entry if present
        -- if zone ~= globals.currentZone.id then
        --     globals.ipc_positions[id] = nil
        --     return
        -- end

        --print('received %d: %.2f %.2f':format(id, x, y))
        
        globals.ipc_positions[tostring(key)] = {
            id = id,
            name = getArgValue(args, '-name'),
            index = index,
            t = os.clock(),
            zone = zone,
            x = x,
            y = y,
            z = z,
            heading = heading
        }

        -- Update the index table
        if index then
            globals.ipc_positions_by_index[tostring(index)] = globals.ipc_positions[key]
        end
    elseif command == 'wsinfo' then
        if hasArg(args, '-sync') then
            sendWeaponSkillInfoIpc()
        else
            weaponSkillInfo.apply(getArgValue(args, '-n'), getArgValue(args, '-ids'))
        end
    elseif command == 'job' then
        if hasArg(args, '-sync') then
            sendJobInfoIpc()
            return
        end
        local record = jobInfoRecords.record(
            getArgValue(args, '-main'), getArgValue(args, '-main-l'),
            getArgValue(args, '-sub'), getArgValue(args, '-sub-l'))
        if record then
            jobInfoRecords.apply(globals.ipc_job_info, getArgValue(args, '-n'), record)
        end
    elseif command == 'set_bt' then
        -- set_bt -from %s -id %s -index %s -zone %s

        if settings.preTargeting and getTargetStrategy() == TargetStrategy.leader then
            local zone_id = tonumber(getArgValue(args, '-zone'))
            if type(zone_id) == 'number' and zone_id == (globals.currentZone and globals.currentZone.id) then
                
                local from_id = tonumber(getArgValue(args, '-from'))
                local target_id = tonumber(getArgValue(args, '-id'))
                local target_index = tonumber(getArgValue(args, '-index'))
                

                local sender = type(from_id) == 'number' and windower.ffxi.get_mob_by_id(from_id)
                local target = type(target_id) == 'number' and windower.ffxi.get_mob_by_id(target_id)

                if
                    (sender and sender.valid_target) and
                    (target and target.valid_target) and
                    target.index == target_index and
                    target.spawn_type == SPAWN_TYPE_MOB and
                    (not enhancedAggroActive() or
                        (partyAggro.inLocalRange(target, windower.ffxi.get_mob_by_target('me'), settings)
                            and (target.status ~= STATUS_ENGAGED
                                or partyAggro.eligible(target, partyInfo, os.time()))))
                then
                    local player = windower.ffxi.get_player()
                    if player.status == STATUS_IDLE and sender.id ~= player.id then
                        if partyInfo:isPartyLeader(sender.id) then
                            printDebug('Received battle target message from %s: %s/%d':format(
                                sender.name,
                                target.name,
                                target.id
                            ))

                            local jobInfo = smartMove:getJobInfo()
                            if jobInfo ~= nil then
                                smartMove:cancelJob()
                            end

                            globals.pause()
                            lockTarget(player, target, true, true)                        
                            globals.unpause()
                        end
                    end
                end
            end
        end
    end

end)

-- Call from the incoming chunk event, with the data from event 0x076 (party buff update message)
local function parse_party_buffs(data)
    local members = {}

    for  k = 0, 4 do
        local memberId = data:unpack('I', k*48+5)
        
        if memberId ~= 0 then
            members[memberId] =  { }
            for i = 1, 32 do
                local buffId = data:byte(k*48+5+16+i-1) + 256*( math.floor( data:byte(k*48+5+8+ math.floor((i-1)/4)) / 4^((i-1)%4) )%4) -- Credit: Byrth, GearSwap

                if resources.buffs[buffId] then
                    local count = #members[memberId]
                    members[memberId][count + 1] = buffId
                end
            end
        end
    end

    -- Sample response format:
    -- {
    --   "689675": [ 249, 255, 253, 40 ],
    --   "688767": [ 255 ]
    -- }

    return members
end

-- 
-- Removes tracking data of (beneficial) buffs from the specified mob.
-- NOTE: Does not actually remove buffs, just the tracking data for them.
local function removeTrackedBuffs(mob)
    local is_enemy = (mob.spawn_type == SPAWN_TYPE_MOB) and true or false
    local count = 0
    local total = 0

    local info = actionStateManager:getBuffInfoForMob(mob.id)
    for i, details in pairs(info.details) do
        if details.actor then
            local is_actor_enemy = (details.actor.spawn_type == SPAWN_TYPE_MOB) and true or false

            -- Beneficial buffs are those with statuses applied by actors of like type. A bit naive,
            -- but it's easy and will work for the majority of cases. 
            -- TODO: Investigate pets here.
            if is_actor_enemy == is_enemy then
                actionStateManager:setMobBuff(mob, details.buffId, false)
                count = count + 1
            end
        end

        total = total + 1
    end

    if count > 0 then
        writeComment('Buffs already removed. Untracking %s of %s buffs from %s!':format(
            text_number(count, Colors.comment),
            text_number(total, Colors.comment),
            text_mob(mob.name, Colors.comment)
        ))
    end
end

-- 
-- Prefer target-specific message IDs: both a resist and a blocked spell
-- can report zero as their parameter. 114 is a failed attempt (e.g. Doom).
local resistedSpell = {[85]=true,[284]=true,[653]=true,[654]=true,[655]=true,[656]=true}
local function reaction_statusRemoval(action, actor, target, reaction, param, message, isDispel, category)
    if resistedSpell[message] or message==114 or message==86 then return end
    if message==75 or message==283 or message==156 or message==323 or message==659
        or (message==0 and reaction==0 and param==0) then
        if isDispel then
            removeTrackedBuffs(target)
        elseif category==4 then
            for _,id in ipairs(meta.erase.clears[action.id] or {}) do
                actionStateManager:clearMobBuff(target,id,true)
            end
        end
        return
    end
    if param>0 and resources.buffs[param] and (reaction==0 or message==83 or message==123
        or (message>=341 and message<=344)) then
        actionStateManager:setMobBuff(target,param,false)
    end
end

local function reaction_statusAddition(action, actor, target, reaction, param, buffId, message, category)
    -- Successful:  Reaction = 0, Param = <buff-id>
    -- No effect:   Reaction = 1, Param = 0
    -- Resisted:    Reaction = 1, Param = <buff-id>

    local buff = buffId and resources.buffs[buffId]
    if not buff then return end

    local helix
    if category==4 then
        -- Helix reports spell damage rather than a status application.
        -- Never mistake its damage amount for a resisted status ID.
        if buffId==186 and (message==2 or message==252) and param>0 then
            reaction=0
            helix={spell=action.name,damage=param,burst=message==252,time=os.clock()}
        end
        if message==114 or message==86 then return end
        if resistedSpell[message] then
            -- A resisted refresh does not disprove a stronger existing buff.
            -- For sleep, prefer retrying over leaving the target uncontrolled.
            if buffId==BUFF_SLEEP1 or buffId==BUFF_SLEEP2 or buffId==193 then
                for _,id in ipairs({BUFF_SLEEP1,BUFF_SLEEP2,193}) do
                    actionStateManager:clearMobBuff(target,id,true)
                end
            end
            return
        elseif message==75 or message==283 or message==659 then
            reaction,param=1,0
        elseif message~=0 and reaction==1 then
            return
        end
    end

    if reaction == 1 then
        if param == 0 then
            -- R1, P0: No effect, already present or unsettable due to conflicting buff.

            -- We'll create a new "pseudo-tracking" entry for this buff. It'll be a short-lived timer,
            -- applied by the actor of this event. It will have the byMe flag as false to ensure that
            -- it doesn't stick around past the timer expiry.
            if buff then
                local buffs = actionStateManager:getBuffsForMob(target.id)
                if not arrayIndexOf(buffs, buff.id) then
                    actionStateManager:setMobBuff(
                        target,
                        buff.id,
                        true,
                        math.min(60, action.duration or 60),
                        false,
                        actor
                    )

                    writeVerbose('%s\'s %s on %s had %s!':format(
                        text_mob(actor.name, Colors.verbose),
                        text_spell(action.name, Colors.verbose),
                        text_mob(target.name, Colors.verbose),
                        text_red('no effect', Colors.verbose)
                    ))
                end
            end

        else
            -- NOTE: For landed monster ability (Sticky Thread):
            --  - Reaction: 24+
            --  - Param: 13 (slow)

            -- A resisted song does not remove an earlier successful cast.
            if target.spawn_type == SPAWN_TYPE_TRUST and action.type == 'BardSong' then return end
            if buff then
                actionStateManager:setMobBuff(target, buff.id, false)

                writeVerbose('%s %s %s\'s %s!':format(
                    text_mob(target.name, Colors.verbose),
                    text_red('resisted', Colors.verbose),
                    text_mob(actor.name, Colors.verbose),
                    text_spell(action.name, Colors.verbose)
                ))
            end
        end
    elseif param > 0 then
        -- R0, P<buff-id>: Buff applied successfully, add or update it.

        local me = windower.ffxi.get_mob_by_target('me')
        actionStateManager:setMobBuff(
            target,
            buff.id,
            true,
            action.duration or ((target.spawn_type ~= SPAWN_TYPE_TRUST or actor.id ~= me.id) and 60 or nil),
            actor.id == me.id,
            actor,
            helix
        )

        -- writeJsonToFile('data/add-status/%d_%s_%s_on_%s.json':format(
        --     os.clock(),
        --     actor.name,
        --     buff.name,
        --     target.name
        -- ), rawPacket)

        writeComment('%s %s %s from %s\'s %s!':format(
            text_mob(target.name, Colors.comment),
            text_green('received', Colors.comment),
            text_spell(buff.name, Colors.comment),
            text_mob(actor.name, Colors.comment),
            text_spell(action.name, Colors.comment)
        ))
    end
end

---------------------------------------------------------------------
-- Finds the number associated with the specified target id
-- in a packet (Target 1 ID: 654321)
local function findPacketTargetNumber(packet, targetId)
    for i = 1, 32 do
        local targetKey = 'Target %d ID':format(i)
        if packet[targetKey] == nil then return end
        if packet[targetKey] == targetId then return i end
    end
end

local _handle_partyBuffsChunk = function (id, data)
    local partyBuffs = parse_party_buffs(data)
    for memberId, buffs in pairs(partyBuffs) do
        bardSongs.sync(memberId,buffs,nil,os.time())
    end
    actionStateManager:setMemberBuffs(partyBuffs)
end

local _handle_lockTargetChunk = function(id, data, modified_data, injected, blocked)
    -- We won't mess with these packets if we're not enabled
    if not globals.enabled then
        return
    end

    -- If we get a target lock packet that was injected, we'll crosscheck it against the
    -- latest injected targeting info and block if this is not it.
    if injected then
        local packet = packets.parse('incoming', data)
        local target_id = packet and packet.Target

        -- print('Targeting packet intercepted: id=%d, injected=%s, blocked=%s':format(
        --     target_id or -1,
        --     injected and 'true' or 'false',
        --     blocked and 'true' or 'false'
        -- ))

        -- If we couldn't get a target id, we'll just return. This shouldn't happen, but
        -- if so we will just let Windower/FFXI do what it does.
        if not target_id then
            printDebug('Forwarding injected targeting packet due to no corresponding target id being found.')
            return
        end

        -- If the mob in the packet is invalid or not a normal mob, we will let things proceed as normal
        local target_mob = windower.ffxi.get_mob_by_target(target_id)
        if 
            target_mob == nil or 
            not target_mob.valid_target or 
            target_mob.spawn_type ~= SPAWN_TYPE_MOB 
        then
            return
        end

        -- If we're not in a valid targeting state, bail
        local player = windower.ffxi.get_player()
        if
            injected and 
            player and
            player.status and (
                player.status ~= STATUS_IDLE and
                player.status ~= STATUS_RESTING and
                player.status ~= STATUS_MOUNT and
                player.status ~= STATUS_CHOCOBO
            )
        then
            local status = resources.statuses[player.status]
            printDebug('Ignoring injected targeting packet due to invalid player status [%s] / %d.':format(
                status and status.name or 'n/a',
                status and status.id or '-1'
            ))
            return false
        end

        -- printDebug('Received targeting packet %03X: mob.id=%d, injected=%s, blocked=%s':format(
        --     id,
        --     target_id,
        --     injected and 'true' or 'false',
        --     blocked and 'true' or 'false'
        -- ))

        -- If no lock target id has been saved, we will ignore this packet
        if not globals.last_lock_target_id then
            printDebug('Ignoring injected targeting packet due to no prior target id being found.')
            return false
        end

        -- If the target id from this packet does not match up
        if target_id ~= globals.last_lock_target_id then
            printDebug('Ignoring injected targeting packet due to mismatching target id values.')
            return false
        end

        -- If we're already targeting the mob represented by the packet, then we'll ignore
        -- the packet due to the work already being done.
        local current_t = windower.ffxi.get_mob_by_target('t')
        if current_t and current_t.id == target_id then
            printDebug('Ignoring injected targeting packet because the requested mob is already targeted.')
            return false
        end
    end
end

handleActionEffects = function(rawAction)
    local packet = actionObservation.effectsPacket(rawAction)
    local effects={statuses={}}

    local count = tonumber(packet['Target Count']) or 0
    if count < 1 then return end

    --local me = windower.ffxi.get_mob_by_target('me')

    -- Note: For now, we can only reliably track buffs on trusts if they were set by ourselves. This is
    -- because trusts don't send us messages when they lose effects we weren't responsible for.
    local actorId = tonumber(packet['Actor']) or 0
    if actorId <= 0 then return end

    local category = tonumber(packet['Category']) or 0

    local actor = windower.ffxi.get_mob_by_id(actorId)
    if not actor then return effects end
    -- Swings often have no action ID. Starts and interruptions don't
    -- establish that the actor was able to complete an action.
    if category==1 or category==2 or category==3 or category==4 or category==5
        or category==6 or category==11 or category==13 or category==14 or category==15 then
        actionStateManager:clearMobBuff(actor,BUFF_SLEEP1,true)
        actionStateManager:clearMobBuff(actor,BUFF_SLEEP2,true)
        actionStateManager:clearMobBuff(actor,193,true) -- Lullaby
        actionStateManager:clearMobBuff(actor,BUFF_TERROR,true)
        actionStateManager:clearMobBuff(actor,BUFF_PETRIFIED,true)
        actionStateManager:clearMobBuff(actor,10,true) -- Stun
    end
    local actionId = tonumber(packet['Param']) or 0
    if actionId <= 0 then return effects end
    local action = nil
    local actionStatus = nil
    local statusReaction = nil
    local buffId = nil
    local duration = nil
    local isRemoval = false
    local isDispel = false
    local isErase = false

    if
        category == 4   -- Category 4 means this was a spell        
    then
        action = resources.spells[actionId]
        buffId = action and tonumber(action.status) or 0
        
        if action then
            isDispel    = arrayIndexOf(meta.dispel.spells, action.id)
            isErase     = arrayIndexOf(meta.erase.spells, action.id)

            -- Try to identify whether this is a weapon skill-like spell
            if
                actor and
                partyInfo:canShareClaim(actor.id)
            then
                local context = actionStateManager:getContext()
                if
                    context and
                    context.alliance_by_id and
                    context.alliance_by_id[actor.id]
                then
                    local member = context.alliance_by_id[actor.id]
                    if
                        member and
                        type(member.hasBuff) == 'function'
                    then
                        local chain_ability = nil
                        local ws_action = action
                        if
                            action.type == 'BlackMagic' and
                            member.hasBuff(470) -- Immanence buff (SCH)                            
                        then
                            local category = meta.immanence:category_of(action.name)
                            if category then
                                local base_spell = findSpell(category)
                                if base_spell then
                                    ws_action = base_spell
                                end

                                chain_ability = resources.job_abilities[317] -- Immanence ability (SCH)
                            end
                        elseif 
                            action.type == 'BlueMagic' and
                            action.element and
                            member.hasBuff(164) -- Chain Affinity buff (BLU)
                        then
                            chain_ability = resources.job_abilities[94] -- Chain Affinity ability (BLU)
                        end

                        if chain_ability then
                            local targetId = tonumber(packet['Target 1 ID'])
                            local target = targetId and windower.ffxi.get_mob_by_id(targetId)

                            if 
                                target and
                                target.valid_target and
                                target.spawn_type == SPAWN_TYPE_MOB
                            then
                                -- These are spells that act as skillchain openers
                                setPartyWeaponSkill(actor, ws_action, target)

                                local summary = require('./lib/combat-report').action(rawAction.targets, action, text_combat_number, text_red)
                                writeVerbose('%s: %s %s %s%s':format(
                                    text_player(actor.name, Colors.verbose),
                                    text_weapon_skill('%s: %s':format(chain_ability.name, ws_action.name), Colors.verbose),
                                    CHAR_RIGHT_ARROW,
                                    text_mob(target.name),
                                    summary and (' ' .. summary) or ''
                                ))
                            end
                        end
                    end
                end
            end
        end
    elseif
        category == 14 or category == 6  -- Job abilities
    then
        action = resources.job_abilities[actionId]
        buffId = action and tonumber(action.status) or 0

        if action then
            isDispel    = arrayIndexOf(meta.dispel.job_abilities, action.id)
            isErase     = arrayIndexOf(meta.erase.job_abilities, action.id)
            if category==6 and not (isDispel or isErase) then action=nil end
        end
    elseif
        category == 5   -- Category 4 means item
    then
        action = resources.items[actionId]
        statusReaction = 8
    elseif
        category == 11  -- Category 11 means monster weapon skill
    then
        action = resources.monster_abilities[actionId]
        if action then
            -- writeDebug('Mosnter ability %s (%s) detected!':format(
            --     text_spell(action.name, Colors.debug),
            --     text_number(action.id, Colors.debug)
            -- ))

            -- Monster abilities generally don't list their status effect, unfortunately
            if action.status then
                buffId = tonumber(action.status)
            end

            -- First, try to find this ability in the additional tracked metadata table for monster abilities
            if not buffId then
                local ma_meta = meta.monster_abilities[action.id]
                if ma_meta then
                    buffId = ma_meta.statuses and ma_meta.statuses[1]
                    -- writeDebug('Found monster ability meta for %s, which applies buff %s':format(
                    --     text_spell(action.name, Colors.debug),
                    --     text_number(buffId or -1, Colors.debug)
                    -- ))
                end
            end

            -- If we didn't get a buff id at this point, we can see if this ability has an 
            -- associated BLU spell. We'll borrow the status data from that if present.
            if not buffId then
                local spell = findSpell(action.name)
                if spell then
                    buffId = tonumber(spell.status)
                    if buffId then 
                        action = spell
                    end
                end
            end
        end
    end

    isRemoval = isDispel or isErase
    
    local firstTarget = nil
    local targetCount = 0

    if action then
        for i = 1, count do
            local targetId = tonumber(packet['Target %d ID':format(i)]) or 0
            local target = windower.ffxi.get_mob_by_id(targetId)

            -- Party player snapshots arrive through 0x076. Other visible
            -- entities rely on individual action results.
            if
                target and
                target.valid_target
            then
                -- Store the first target
                if not firstTarget then
                    firstTarget = target
                end

                -- Bump the total valid target count
                targetCount = targetCount + 1

                if
                    (target.spawn_type == SPAWN_TYPE_TRUST or target.spawn_type == SPAWN_TYPE_MOB
                        or target.spawn_type == SPAWN_TYPE_PET or target.spawn_type == SPAWN_TYPE_PLAYER2)
                then
                    local message = (tonumber(packet['Target %d Action 1 Message':format(i)]) or 0) % 32768
                    local reaction = tonumber(packet['Target %d Action 1 Reaction':format(i)]) or 0
                    local param = tonumber(packet['Target %d Action 1 Param':format(i)]) or 0

                    -- Handle removal operations; dispel, erase, -na spells, etc
                    if isRemoval then

                        reaction_statusRemoval(action,actor,target,reaction,param,message,isDispel,category)

                    else
                        local targetBuffId=buffId
                        -- Status inference belongs to this target's result, not
                        -- the next target in the same multi-target action.
                        if targetBuffId==nil and reaction==statusReaction then
                            targetBuffId=param
                        end
                        if targetBuffId and targetBuffId>0 then
                            reaction_statusAddition(action,actor,target,reaction,param,targetBuffId,message,category)
                            effects.statuses[target.id]=targetBuffId
                        end
                    end
                end
            end
        end
    end
    
    if
        category == 6 or    -- Job Ability
        category == 14      -- Unblinkable job ability
    then
        local ability = resources.job_abilities[actionId]
        local context = actionStateManager:getContext()

        if 
            ability and
            context
        then
            if 
                ability.type == 'CorsairRoll' and
                context.player
            then
                local targetNumber = findPacketTargetNumber(packet, context.player.id)
                local count = targetNumber and tonumber(packet['Target %d Action 1 Param':format(targetNumber)])

                if 
                    count and
                    actor and
                    context.alliance_by_id and
                    context.alliance_by_id[actor.id]
                then
                    writeMessage('%s: %s %s %s':format(
                        text_player(actor.name),
                        text_buff(ability.name),
                        CHAR_RIGHT_ARROW,
                        text_number(tostring(count))
                    ))

                    actionStateManager:setRollCount(ability.id, count)
                end
            elseif
                ability.id == 177       -- Snake Eye
            then
                actionStateManager:applySnakeEye()
            elseif
                ability.id == 209 or    -- Wild Flourish
                ability.id == 320       -- Konzen-ittai
            then
                if firstTarget and actor then
                    if
                        context.alliance_by_id and
                        context.alliance_by_id[actor.id]
                    then
                        -- These are abilities that act as skillchain openers.
                        setPartyWeaponSkill(actor, ability, firstTarget)

                        local summary = require('./lib/combat-report').action(rawAction.targets, ability, text_combat_number, text_red)
                        writeVerbose('%s: %s %s %s %s':format(
                            text_player(actor.name, Colors.verbose),
                            text_weapon_skill(ability.name, Colors.verbose),
                            CHAR_RIGHT_ARROW,
                            text_mob(firstTarget.name),
                            summary or text_red('Chainbound!', Colors.verbose)
                        ))
                    end
                end
            elseif
                actor and
                context.me and
                actor.id == context.me.id and (
                    ability.id == 233   -- Sublimation
                )
            then
                actionStateManager:markTimedAbility(ability, firstTarget or actor)
            end
        end
    end
    return effects
end

local _handle_actionMessageChunk = function(id, data)
    local packet = packets.parse('incoming', data)

    -- Expiring actions

    local targetId = tonumber(packet['Target']) or 0
    local message = (tonumber(packet['Message']) or 0) % 32768
    local target = windower.ffxi.get_mob_by_id(targetId)

    if message == 6 or message == 20 or message == 273 then
        actionStateManager:removeTrackedTrustBuff(targetId)
    elseif
        (
            message == 206 or   -- These are the message codes for effects wearing off or being removed.
            message == 204 or   --  Refer to: https://github.com/Windower/Lua/wiki/Message-IDs
            message == 321 or
            message == 322 or
            message == 426 or
            message == 427
        )
    then
        local buffId = tonumber(packet['Param 1'] or 0)
        if buffId > 0 then
            local buff = resources.buffs[buffId]

            if buff then
                if not (target and target.valid_target) then
                    actionStateManager:removeTrackedTrustBuff(targetId, buffId)
                    return
                end
                if target.spawn_type ~= SPAWN_TYPE_MOB and target.spawn_type ~= SPAWN_TYPE_TRUST
                    and target.spawn_type ~= SPAWN_TYPE_PET and not isMobPlayer(target) then return end
                actionStateManager:setMobBuff(target, buffId, false)

                if settings.verbosity >= VERBOSITY_DEBUG then
                    writeDebug('%s\'s %s effect wore off.':format(
                        text_mob(target.name, Colors.debug),
                        text_spell(buff.name, Colors.debug),
                        text_number(buff.id, Colors.debug)
                    ))
                end
            end
        end
    end
end

local function _handle_conquestInfoChunk(id, data)
    local player = windower.ffxi.get_player()
    if not player then return end   

    local conquest_points = unpack_uint32(data, 0x91)
    local imperial_standing = unpack_uint32(data, 0xB1)

    -- printDebug('Conquest Points updated: cp=%d, is=%d':format(
    --     tonumber(conquest_points) or -1,
    --     tonumber(imperial_standing) or -1
    -- ))

    actionStateManager:setConquestInfo(conquest_points, imperial_standing)
end

local function _handle_currency2Chunk(id, data)
    actionStateManager:setCurrencyInfo(packets.parse('incoming', data))
end

local _handle_charStatsChunk = function(id, data)
    local packet = packets.parse('incoming', data)

    local level = packet['Main Job Level']
    local master_level = packet['Master Level']
    local su = packet['Su Level']
    local item_level = level + packet['iLevel over 99']
    local ep = packet['Current Exemplar Points']
    local ep_required = packet['Required Exemplar Points']
    local nation = packet['Nation']
    local nation_rank = packet['Nation rank']
    local unity = packet['Unity ID']
    local unity_rank = packet['Unity Rank']
    local unity_points = packet['Unity Points']

    -- print('ML: %d, IL: %d, su: %d, ep: %d/%d, nat: %d (rank %d), un: %d (rank %d) %d':format(
    --     master_level,
    --     item_level,
    --     su,
    --     ep,
    --     ep_required,
    --     nation,
    --     nation_rank,
    --     unity,
    --     unity_rank,
    --     unity_points
    -- ))

    actionStateManager:setCharStatInfo(
        master_level,
        item_level,
        su,
        ep,
        ep_required,
        nation,
        nation_rank,
        unity,
        unity_rank,
        unity_points
    )
end

local _handle_limitCapacityChunk = function(id, data)
    local packet = packets.parse('incoming', data)

    if packet['Order'] == 2 then
        local limitPoints = packet['Limit Points']
        local numMerits = packet['Merit Points']
        local maxMerits = packet['Max Merit Points']

        -- writeMessage('Limit Event: MERITS=%d, MAX=%d, LIMITS=%d':format(
        --     numMerits,
        --     maxMerits,
        --     limitPoints
        -- ))

        actionStateManager:setMeritPointInfo(numMerits, maxMerits, current)
    elseif packet['Order'] == 5 then
        local player = windower.ffxi.get_player()
        if player then
            local job = player.main_job_full
            local numCapacityPoints = packet[job..' Capacity Points']
            local numJobPoints = packet[job..' Job Points']
            local spentJobPoints = packet[job..' Spent Job Points']

            -- writeMessage('Capacity Event: CP=%d, JP=%d, SJP: %d':format(
            --    numCapacityPoints,
            --    numJobPoints,
            --    spentJobPoints
            -- ))

            actionStateManager:setCapacityPointInfo(numCapacityPoints, numJobPoints, spentJobPoints)
        end
    end
end

local NPC_ACTIVATION_PACKETS =
{
    0x032,      -- NPC Interaction 1
    0x033,      -- String NPC Interaction
    0x034,      -- NPC Interaction 2
    0x04C,      -- Auction House Menu
    --0x052,      -- NPC Release
    --0x05C       -- Dialogue Information
}

---------------------------------------------------------------------
-- Incoming chunks (chunks are individual pieces of a packet)
windower.register_event('incoming chunk', function (id, data, modified_data, injected, blocked)
    if id == 0x037 or (id == 0x063 and data:byte(5)==9) then
        bardSongs.packet(id,data,id==0x063 and windower.ffxi.get_player(),os.time())
    end
    -- NOTES:
    --  - Returning false from this handler will result in the packet being BLOCKED
    --  - Returning nil from this handler will allow it to be forwarded on to the game and other handlers
    --  - Returning a string from this handler will modify the packet before forwarding it on

    if
        id == 0x076     -- Party buffs update
    then
        _handle_partyBuffsChunk(id, data)
    elseif
        id == 0x029     -- Action message (tracks expiring effects, etc)
    then
        _handle_actionMessageChunk(id, data)
    elseif
        id == PACKET_TARGET_LOCK
    then
        _handle_lockTargetChunk(id, data, modified_data, injected, blocked)
    elseif
        id == 0x05E     -- Conquest/Beseiged info
    then
        _handle_conquestInfoChunk(id, data)
    elseif
        id == 0x118     -- Currency 2 info (Escha beads/silt, etc.)
    then
        _handle_currency2Chunk(id, data)
    elseif
        id == 0x061     -- Char stats
    then
        _handle_charStatsChunk(id, data);
    elseif
        id == 0x063     -- Limit Point and Capacity Point updates
    then
        _handle_limitCapacityChunk(id, data)
    elseif
        arrayIndexOf(NPC_ACTIVATION_PACKETS, id)
    then
        --print('npc activation packet received: %d (0x%03X)':format(id, id))
        globals.latest_npc_activation = os.clock()
    -- else
    --     if id ~= 0x00D and id ~= 0x00E and id ~= 0x037 and id ~= 0x067 and id ~= 0x0DF then
    --         print('packet received: %d (0x%03X)':format(id, id))
    --     end
    end
end)

function cr_ipcSender()
    local MIN_MOVEMENT = 0.33
    local POSITION_HEARTBEAT = 5

    if globals.ipc_sender_started then
        print('Gambit: Warning: Double-entry of IPC sender co-routine detected!')
        return
    end

    globals.ipc_sender_started = true
    print('Gambit: The IPC sender co-routine has started!')

    while not globals.shutting_down do
        local wait_time = 0.5
        local zone = globals.currentZone
        local logged_in = globals.logged_in

        if zone and zone.id > 0 and logged_in then
            partyAlignment.tick()
            local me = windower.ffxi.get_mob_by_target('me')
            if me and me.valid_target then
                sendWeaponSkillInfoIpc(true)

                local should_send = 
                    globals.last_broadcast_pos == nil or        -- Force send if we have no prior position
                    -- (
                    --     globals.last_broadcast_pos.zone ~= zone.id and
                    --     os.clock() - globals.zoneEntryTime >= 5.0
                    -- )
                    globals.last_broadcast_pos.zone ~= zone.id or -- Force send if we've changed zones
                    type(globals.last_broadcast_pos.t) ~= 'number' or
                    os.clock()-globals.last_broadcast_pos.t >= POSITION_HEARTBEAT

                -- Otherwise, we can send if we've moved more than a minimum amount
                if not should_send then
                    local delta_x = math.abs(globals.last_broadcast_pos.x - me.x)
                    local delta_y = math.abs(globals.last_broadcast_pos.y - me.y)

                    should_send = delta_x >= MIN_MOVEMENT or delta_y >= MIN_MOVEMENT
                end

                if should_send then
                    local command = 'pos -id %d -zone %d -x %.2f -y %.2f -z %.2f -h %f -index %d -name %s':format(
                        me.id,
                        zone.id,
                        me.x,
                        me.y,
                        me.z,
                        me.heading,
                        me.index,
                        me.name
                    )
                    --print('sending: %s':format(command))
                    windower.send_ipc_message(command)

                    globals.last_broadcast_pos = {
                        id = me.id,
                        zone = zone.id,
                        x = me.x,
                        y = me.y,
                        z = me.z,
                        heading = me.heading,
                        index = me.index,
                        t = os.clock()
                    }
                end
            else
                -- We'll only get here if we're logged in and able to obtain the 'me' mob, but
                -- we're an invalid target. This could only occur while zoning AFAIK.
                if me and me.id then
                    windower.send_ipc_message('pos -id %d -index %d':format(me.id, me.index or -1))
                end
            end
        else
            wait_time = 2
        end

        coroutine.sleep(wait_time)
    end

    print('Gambit: The IPC sender co-routine is exiting!')
end
