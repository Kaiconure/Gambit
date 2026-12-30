windower={addon_path='',dir_exists=function(path) return path=='settings/namespaces' end}
local copy = require('./lib/variable-values').copy
local scopes = require('./lib/variable-scopes')
local preconditions = require('./lib/action-preconditions')
local slots = require('./lib/action-slots')
local file = assert(io.open('lib/settings.lua'))
local source = file:read('*a'); file:close()
source = source:gsub("('[^'\r\n]*'):format", '(%1):format')
local internal = source:match('(local function _loadActionImportsInternal.-)local function _expandActionMacrosToArray')
local loader = source:match('(local function loadActionImports.-)local function _expandVariable')
local documents, warnings = {}, {}
local env = setmetatable({
    variableScopes=scopes, actionPreconditions=preconditions, actionSlots=slots,
    profiling=require('./lib/load-profile'),
    variableLoader=require('./lib/variable-loader'),
    settingsPaths={
        getLoadedPrecedence=function() return {'child','base'} end,
        commonFiles=function() return {'./settings/namespaces/base/common.json','./settings/namespaces/child/common.json'} end,
        importCandidates=function(_, name) return {name} end,
    },
    targetSelectors={entryPointGroups=function() return {} end},
    firstSettingsPath=function(paths) return paths[1] end,
    files={new=function(path) return {
        exists=function() return documents[path] ~= nil end,
        read=function() return copy(documents[path]) end,
    } end},
    json={parse=function(value) return value end},
    writeWarning=function(message) warnings[#warnings+1]=message end,
    writeMessage=function(message) warnings[#warnings+1]=message end,
    text_action=tostring, text_gold=tostring, text_number=tostring,
    _processMacros=function() end,
}, {__index=_G})
local chunk = assert(loadstring(internal .. loader .. '\nreturn loadActionImports'))
setfenv(chunk, env)
local load = chunk()
local player = {name='Tester',main_job='RDM',main_job_level=99}
local function readJson(path)
    local f=assert(io.open(path)); local text=f:read('*a'); f:close()
    return require('./lib/jsonlua').parse(text)
end
env.settingsPaths.commonFiles=function() return {} end
documents['staged']=readJson('settings/namespaces/_base/actions/lib/ws/staged/four-part-light.json')
documents['ws/multi-stage']=readJson('actions/lib/ws/multi-stage.json')
documents['ws/common']=readJson('settings/namespaces/_base/actions/lib/ws/common.json')
documents['ws/terminal-reset']={}
documents['macros/skillchaining']={}
local actions={battle={{import='staged'}}}
load('Tester', actions, player, 'entry')
assert(actions.loading[1].name=='multi-stage-overrides')
assert(actions.loading[2].name=='multi-stage-compile')
local function scoped(layout)
    local states=scopes.build(layout.vars,copy(layout.vars),layout._variableScopes,error)
    return function(action)
        local id=assert(action._variableScope)
        return states.activate(id)[id].data.ws
    end
end
local ws=scoped(actions)(actions.loading[2])
assert(ws.multi_stage.participants[1]=='fighter')
local configuredDelay=documents['ws/common'].vars.ws.multi_stage.restart_delay
    or documents['ws/multi-stage'].vars['^ws'].multi_stage.restart_delay
assert(type(configuredDelay)=='number' and actions.vars.ws.multi_stage.restart_delay==configuredDelay)
local configured=documents['staged'].actions[2].with_vars.ws.multi_stage_settings.default.stage_participants['1']
local loaded=ws.multi_stage_settings.default.stage_participants['1']
assert(#loaded==#configured)
for index,selector in ipairs(configured) do
    assert(loaded[index]==selector)
end
print('PASS: real nested import loader preserves multi-stage preset and loading action order')

for _,name in ipairs({'four-part-light','fragmentation-light-light','wind-earth-forever','tier2-forever','light','light-light','three-part-darkness','four-part-darkness'}) do
    local path='ws/staged/'..name
    documents[path]=readJson('settings/namespaces/_base/actions/lib/'..path..'.json')
    local layout={battle={{import=path}}}
    load('Tester',layout,player,'entry')
    assert(not layout.vars.ws.multi_stage.stages)
    local private=scoped(layout)(layout.battle[1])
    assert(private.multi_stage.stages[1].open_for and private.multi_stage.participants[1])
    assert(private.multi_stage.restart_delay==configuredDelay and private.multi_stage.blocked_weapon_skills[1])
end
-- The two presets now live in separate namespaces. Exercise them as
-- sibling branches without letting either !ws-main replace the other.
local layout={battle={{slot='ws-main'}},contributions={}}
for _,namespace in ipairs({'battle','battle/ep'}) do
    local battle=readJson('settings/namespaces/'..namespace..'/actions/lib/common/common.json')
    for _,slot in ipairs(battle.contributions) do
        if slot.slot=='!ws-main' then
            table.insert(layout.contributions,{slot='ws-main',actions=slot.actions,
                precondition=namespace=='battle' and 'not vars.ep' or 'vars.ep'})
        end
    end
end
player.main_job='SAM'
load('Tester',layout,player,'entry')
local get=scoped(layout)
local seen={}
for _,action in ipairs(layout.battle) do
    local private=get(action)
    local stage=private.multi_stage
    local opener=stage.stages[1].open_for
    assert(preconditions.collect(action)[1].expression==(opener=='Fusion' and 'not vars.ep' or 'vars.ep'))
    local prefs=table.concat(stage.preferred_weapon_skills,',')
    local preset=private.multi_stage_settings and private.multi_stage_settings.default
    if opener=='Fragmentation' then
        assert(not stage.settings_name and not stage.participant_shuffle and not stage.stage_participants)
        assert(table.concat(stage.participants,',')=='melee,fighter,*')
        assert(not prefs:find('Goten') and not stage.stages[1].include_self and not stage.stages[1].allow_restart)
        assert(#stage.stages==3 and stage.stages[2].continue_from=='Fragmentation' and stage.stages[2].continue_to=='Light I')
        assert(stage.stages[3].continue_from=='Light I' and stage.stages[3].continue_to=='Light II')
    elseif opener=='Gravitation' then
        assert(stage.stages[1].allow_restart and stage.preferred_weapon_skills[1]=='Tachi: Jinpu')
        assert(preset.stage_participants['1'][1]=='WAR' and preset.stage_participants['5'][1]=='THF')
    elseif opener=='Detonation' then
        assert(stage.preferred_weapon_skills[1]=='Tachi: Jinpu' and not prefs:find('Goten'))
        local expected=documents['ws/staged/wind-earth-forever'].actions[2].with_vars.ws.multi_stage_settings.default
        assert(preset.participant_shuffle==expected.participant_shuffle)
        for _,index in ipairs({'1','3'}) do
            assert(table.concat((preset.stage_participants or {})[index] or {},',')==
                table.concat((expected.stage_participants or {})[index] or {},','))
        end
    else
        assert(opener=='Fusion' and prefs:find('Goten') and not prefs:find('Jinpu'))
        assert(preset.participant_shuffle=='rotate-left' and preset.stage_participants['1'][1]=='COR')
    end
    seen[opener]=action._variableScope
end
local ep=seen.Fragmentation or seen.Gravitation or seen.Detonation
assert(seen.Fusion and ep and seen.Fusion~=ep)
for _,action in ipairs(layout.loading) do
    if action.name=='multi-stage-compile' then
        local opener=get(action).multi_stage.stages[1].open_for
        assert(seen[opener]==action._variableScope)
        seen[opener]=nil
    end
end
assert(not next(seen))
print('PASS: conditional battle presets isolate preferences, stages and participant settings across loading and combat')

local function encounter(path)
    local doc=readJson('settings/namespaces/'..path..'.json')
    for _,slot in ipairs(doc.contributions) do
        if slot.slot=='!ws-main' and #slot.actions>0 then
            local layout={battle={copy(slot.actions[1])},vars=copy(doc.vars)}
            load('Tester',layout,player,'entry')
            return scoped(layout)(layout.battle[1])
        end
    end
end
documents['mamool/chain-fallback']={}
local mamool=encounter('ambuscade/mamool/actions/lib/mamool/combat')
assert(not table.concat(mamool.multi_stage.preferred_weapon_skills,','):find('Goten'))
assert(mamool.multi_stage_settings.default.stage_participants['1'][1]=='COR')
local sortie=encounter('sortie/a/actions/lib/common/common')
assert(sortie.multi_stage_settings.default.stage_participants['1'][1]=='WAR')
local tolba=readJson('settings/namespaces/unm/tolba/actions/lib/common/common.json')
local darkness={battle={{import='ws/staged/four-part-darkness'}},vars=tolba.vars}
load('Tester',darkness,player,'entry')
assert(table.concat(scoped(darkness)(darkness.battle[1]).multi_stage.participants,',')=='SAM,fighter,RDM')
print('PASS: scoped presets preserve Mamool exclusions, Sortie A ordering and Tolba participants')

-- Load the actual nested hooks and check the same guards used at WS dispatch.
local cod=readJson('settings/namespaces/boss/_cod/actions/lib/common/common.json')
local cod2=readJson('settings/namespaces/boss/_cod2/actions/lib/common/common.json')
documents['ws/all-out-melee']=readJson('settings/namespaces/_base/actions/lib/ws/all-out-melee.json')
local factory=require('./lib/execution-factory')
local function codBranches(experiment)
    local layout={battle={{slot='ws-main'}},vars=copy(cod.vars),contributions={}}
    for _,entry in ipairs(copy(cod.contributions)) do
        if entry.slot=='cod-ws-normal' and experiment then
            assert(cod2.contributions[1].slot=='!cod-ws-normal')
            entry.actions=copy(cod2.contributions[1].actions)
        end
        if entry.slot:find('ws-',1,true) then table.insert(layout.contributions,entry) end
    end
    load('Tester',layout,player,'entry')
    local resolve=scoped(layout)
    local branches={}
    for _,action in ipairs(layout.battle) do
        local ws=resolve(action)
        local phase=assert(ws.execution_guard:match("== '([^']+)'"))
        local gate=assert(preconditions.collect(action)[1]).expression
        assert(gate=='execute(vars.ws.execution_guard)')
        if experiment and phase=='normal' then
            assert(not ws.multi_stage.disabled and ws.multi_stage.stages[1].open_for=='Fusion')
        else
            local melee=ws.all_out_melee
            assert(not melee.disabled and melee.min_tp==1000 and melee.ws_spacing==0)
            assert(melee.restricted_ws_only and table.concat(melee.restricted_ws,',')=='Savage Blade')
        end
        branches[phase]=ws
    end
    assert(branches.normal and branches['red-eye'])
    return branches
end
local branches=codBranches(false)
local ctx={vars={cod=copy(cod.vars.cod)},scopes={zone=1},time=100}
ctx.executeLua=function(code) return factory.executeLua(code,ctx) end
ctx.execute=function(code) return factory.execute(code,ctx) end
ctx.vars.cod.focus_id=readJson('settings/namespaces/boss/_cod/actions/lib/volto-oscuro.json').vars.cod.focus_id
local function check(target,surge,expected)
    ctx.bt,ctx.vars.cod.surge=target,surge
    for phase,ws in pairs(branches) do
        assert(factory.execute(ws.execution_guard,ctx)==(phase==expected))
    end
end
local boss,add={name='Cloud of Darkness',id=10},{name='Volto Oscuro',id=20}
local surge={boss=10,scope=1,active=true}
check(boss,nil,'normal')
check(boss,surge,nil)
check(add,surge,nil)
ctx.vars.cod.focus={id=add.id,zone=1}
check({name='Volto Oscuro',id=21},surge,nil)
check(add,surge,'normal')
surge.result='takes_magic'
check(boss,surge,nil)
check(add,surge,'normal')
surge.result='absorbs_magic'
check(boss,surge,'red-eye')
check(add,surge,'normal')
check(nil,surge,nil)
check({name='Other'},surge,nil)
surge.active,surge.recover_until=false,104
check(boss,surge,nil)
ctx.time=104
check(boss,surge,'normal')
surge.active,surge.scope=true,2
check(boss,surge,'normal')
branches=codBranches(true)
check(add,surge,'normal')
check({name='Volto Oscuro',id=21},surge,nil)
print('PASS: Cloud of Darkness phase routing, add targeting, recovery and independent skillchain replacement')
