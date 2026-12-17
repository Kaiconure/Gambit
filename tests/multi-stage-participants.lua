local values=require('./lib/variable-values')
local selectors=require('./lib/target-selectors')
local participation=require('./lib/multi-stage-participants')
local function read(path)
    local file=assert(io.open(path)); local source=file:read('*a'); file:close()
    return source:gsub("('[^'\r\n]*'):format", '(%1):format')
end
local compileCount=0
local unfilledWarnings={}
local function indexOf(list,value,ignoreCase)
    for index,item in ipairs(list or {}) do
        if ignoreCase and type(item)=='string' and type(value)=='string' then
            if item:lower()==value:lower() then return index end
        elseif item==value then return index end
    end
end
local testMath=setmetatable({clamp=function(value,low,high) return math.max(low,math.min(high,value)) end},{__index=math})
local env=setmetatable({
    require=function(name)
        if name=='resources' then return {weapon_skills={}} end
        return require(name)
    end,
    math=testMath,
    globals={player={name='Alpha'}},
    arrayIndexOf=indexOf,
    arrayIndexOfStrI=function(list,value) return indexOf(list,value,true) end,
    makePlayerName=function(name) return name and (name:sub(1,1):upper()..name:sub(2):lower()) end,
    windower={ffxi={get_abilities=function() return {weapon_skills={}} end,
        get_player=function() return {name='Alpha',main_job='WAR'} end}},
    skillchain_helper={
        filter_weapon_skills=function(list) return values.copy(list) end,
        find_skillchain_openings=function() return {all_openers={'upheaval'},groupings={
            {open_with={'upheaval'},close_with={'savage blade'}}}} end,
        get_skillchain_continuation=function() return {"ukko's fury",'chant du cygne'} end,
    },
    writeJsonToFile=function() compileCount=compileCount+1 end,
    writeVerbose=function() end, pluralize=function() return '' end,
    writeWarning=function(message)
        if message:find('No participants can fill',1,true) then unfilledWarnings[#unfilledWarnings+1]=message
        else error(message) end
    end,
    text_number=tostring,text_weapon_skill=tostring,text_green=tostring,text_gray=tostring,
    Colors={warning=1},CHAR_RIGHT_ARROW='->',
}, {__index=_G})
local compiler=assert(loadstring(read('lib/multi-stage-compiler.lua'))); setfenv(compiler,env); compiler()
local capabilities=require('./lib/weapon-skill-info')
for _, name in ipairs({'Alpha','Beta','Theta'}) do capabilities.apply(name, '-') end
local runtime=assert(read('lib/action-context.lua'):match('(context.isNextSkillchainer = function.-)context.hasWeaponSkill'))
local function context(selfName, scopeState, scopeId)
    local members={
        {name='Theta',main_job='WAR',id=3},
        {name='Beta',main_job='PLD',id=2},
        {name='Alpha',main_job='WAR',id=1},
    }
    local ctx={pinfo={}}
    for index,member in ipairs(members) do
        member.is_me=member.name==selfName
        member.valid_target=true; member.is_engaged=true; member.distance=3; member.tp=1000
        ctx['p'..(index-1)]=member; ctx.pinfo[member.name]=member
        if member.is_me then ctx.me=member end
    end
    ctx.partyUsingWeaponSkill=function() return ctx.trigger end
    ctx.partyUsingWeaponSkill2=ctx.partyUsingWeaponSkill
    ctx.partyUsingWeaponSkillMapped2=function(map) return ctx.trigger and map[ctx.trigger] end
    ctx.skillchaining=function() return ctx.chain end
    ctx.skillchaining2=function(names) return indexOf(names,ctx.chain) end
    ctx.canUseWeaponSkill=function(names)
        if not names or #names==0 then return false end
        ctx.weapon_skill={name=names[1]}; return true
    end
    local chunk=assert(loadstring('local context=...\n'..runtime..'\nreturn context'))
    local runtimeEnv=setmetatable({
        multiStageParticipants=participation, scopeState=scopeState, scopeId=scopeId,
    },{__index=env})
    setfenv(chunk,runtimeEnv); chunk(ctx)
    return ctx
end
local definition={participants={'melee'},stage_participants={['1']={'WAR'},['2']={'PLD'},['3']={'WAR','PLD'}},
    stages={{use={'Upheaval'}},{on_ws={{party_using={'Upheaval'},use={'Savage Blade'}}}},
        {on_sc={'Light I'},use={"Ukko's Fury",'Chant du Cygne'}}}}
local alpha,beta=context('Alpha'),context('Beta')
do
    local now=100
    local source=read('lib/action-state-manager.lua'):gsub('("[^"\r\n]*"):format','(%1):format')
    local manager=assert(loadstring(source))
    local clockEnv=setmetatable({os={clock=function() return now end}},{__index=_G})
    setfenv(manager,clockEnv)
    local state=manager()
    env.actionStateManager=state
    local player=context('Alpha')
    local target={id=101}
    player.bt=target
    local plan=values.copy(definition)
    plan.restart_delay=2
    assert(player.isNextMultiStageOpener(plan))
    state:setSkillchain('Light',target)
    now=105
    state:clearSkillchain(target)
    assert(not player.isNextMultiStageOpener(plan))
    assert(player.isNextMultiStageOpener(values.copy(definition)))
    player.bt={id=102}
    assert(player.isNextMultiStageOpener(plan))
    player.bt=target
    player.trigger='savage blade'
    player.chain='Light I'
    assert(player.isNextMultiStageCloser(plan))
    player.trigger=nil
    player.chain=nil
    now=106.99
    state:clearSkillchain(target)
    assert(not player.isNextMultiStageOpener(plan))
    now=107
    assert(player.isNextMultiStageOpener(plan))
    state:setSkillchain('Fusion',target)
    now=now+clockEnv.MAX_SKILLCHAIN_TIME+1.5
    assert(not state:getSkillchain(target))
    assert(not player.isNextMultiStageOpener(plan))
    now=now+0.5
    assert(player.isNextMultiStageOpener(plan))
    state:setSkillchain('Fusion',target)
    state:setSkillchain(nil,target)
    assert(not player.isNextMultiStageOpener(plan))
    state:clearSkillchainTracking()
    assert(player.isNextMultiStageOpener(plan))
    clockEnv.isMobPlayer=function() return true end
    local actor,skill={in_party=true},{name='Upheaval'}
    local closer=context('Beta')
    closer.bt=target
    state:setPartyWeaponSkill(actor,skill,target)
    closer.trigger=state:getPartyWeaponSkillInfo(target).name:lower()
    assert(closer.isNextMultiStageCloser(plan))
    now=now+clockEnv.MAX_WEAPON_SKILL_TIME+1.99
    assert(not state:getPartyWeaponSkillInfo(target))
    assert(not player.isNextMultiStageOpener(plan))
    player.bt={id=102}
    assert(player.isNextMultiStageOpener(plan))
    player.bt=target
    now=now+0.01
    assert(player.isNextMultiStageOpener(plan))
    state:setPartyWeaponSkill(actor,skill,target)
    state:clearPartyWeaponSkills()
    assert(not player.isNextMultiStageOpener(plan))
    now=now+2
    assert(player.isNextMultiStageOpener(plan))
    state:setPartyWeaponSkill(actor,skill,target)
    state:setSkillchain('Fusion',target)
    now=now+5
    state:clearSkillchain(target)
    state:clearPartyWeaponSkills()
    now=now+2
    assert(player.isNextMultiStageOpener(plan))
    print('PASS: unanswered WS delay, valid closer, early clear and no stacked delay')
    print('PASS: per-target multi-stage restart delay, early reset, expiry and unaffected continuations')
end
local a,b=values.copy(definition),values.copy(definition)
local preload=values.copy(definition)
local beforePreload=compileCount
assert(alpha.compileMultiStage(nil)==false)
assert(alpha.compileMultiStage({stages={}})==false)
assert(compileCount==beforePreload)
alpha.weapon_skill={name='unchanged'}
assert(alpha.compileMultiStage(preload)==true and preload._compiled)
assert(alpha.weapon_skill.name=='unchanged')
assert(compileCount==beforePreload+1)
assert(alpha.compileMultiStage(preload)==true and compileCount==beforePreload+1)

local scopedVars={ws={multi_stage=values.copy(definition), multi_stage_settings={default={}}}}
local dark=values.copy(definition)
dark.stages[3].on_sc={'Darkness I'}
dark.settings_name='default'
local scoped=require('./lib/variable-scopes').build(scopedVars,values.copy(scopedVars),{
    {overrides={ws={multi_stage=values.copy(definition)}}},
    {overrides={ws={multi_stage=dark}}},
})
local scope=1
local scopedContext=context('Alpha',scoped,function() return scope end)
local scopedView=scoped.view(function() return scope end)
scopedContext.getVar=function(path) return values.get(scopedView,path) end
local function evaluateScoped(id)
    scope=id
    scoped.activate(scope)
    local input=scopedView.ws.multi_stage
    local ok, plan=scopedContext.compileMultiStage(input)
    assert(ok and plan._compiled and not input._compiled)
    assert(input.stages[1].use[1]=='Upheaval')
    return plan,input
end
local initialCount=compileCount
local lightPlan, lightInput=evaluateScoped(1)
local darkPlan=evaluateScoped(2)
local lightAgain, lightInputAgain=evaluateScoped(1)
assert(lightPlan~=darkPlan and lightAgain==lightPlan and lightInputAgain~=lightInput)
assert(compileCount==initialCount+2)
scopedVars.ws.multi_stage_settings.default.participant_shuffle='rotate-left'
assert(evaluateScoped(2)~=darkPlan and evaluateScoped(1)==lightPlan)
assert(compileCount==initialCount+3)
scopedContext.p0.main_job='THF'
assert(evaluateScoped(1)~=lightPlan)
capabilities.revision=capabilities.revision+1
evaluateScoped(1)
assert(compileCount==initialCount+5)
scopedView.ws.multi_stage.stages[3].on_sc={'Darkness I'}
evaluateScoped(1)
assert(compileCount==initialCount+6)
print('PASS: refreshed scopes reuse their own plan and rebuild for source, preset, roster and capability changes')
-- Initialization has an explicit order: apply the preset, then cache its plan.
local libraryFile=assert(io.open('actions/lib/ws/multi-stage.json'))
local librarySource=libraryFile:read('*a'); libraryFile:close()
local library=require('./lib/jsonlua').parse((librarySource:gsub('\r','')))
local compileIndex, overrideIndex
for i, action in ipairs(library.loading) do
    if action.name=='multi-stage-compile' then
        compileIndex=i
        assert(action.on_load and action.commands[1]=='compileMultiStage(vars.ws.multi_stage)')
    elseif action.name=='multi-stage-overrides' then overrideIndex=i end
end
assert(overrideIndex < compileIndex)
local initialization={ws={multi_stage={settings_name='default',stages=values.copy(definition.stages)}}}
local inherit=assert(read('lib/action-context.lua'):match('(local function context_table_inherit.-)\n%-%-%-%-'))
local initEnv=setmetatable({vars=initialization,
    getVar=function() return {participants={'melee'},stage_participants=values.copy(definition.stage_participants)} end,
    string=function(value) return value end,
    compileMultiStage=alpha.compileMultiStage,
}, {__index=_G})
alpha.getVar=initEnv.getVar
local init=assert(loadstring(inherit..'\ntableInherit=context_table_inherit'))
setfenv(init,initEnv); init()
for _, action in ipairs(library.loading) do
    for _, command in ipairs(action.commands) do
        if command:match('^tableInherit') or command:match('^compileMultiStage') then
            local execute=assert(loadstring(command)); setfenv(execute,initEnv); execute()
        end
    end
end
assert(initialization.ws.multi_stage._compiled)
assert(table.concat(initialization.ws.multi_stage.participants,',')=='Alpha,Beta,Theta')
-- Compile before the override action has run, using the real helper and compiler.
local early={settings_name='default',stages=values.copy(definition.stages)}
participation.prepare(early,alpha,env.compile_multi_stage)
assert(early.participants==nil) -- Reproduce the incomplete cached source.
assert(alpha.compileMultiStage(early))
assert(table.concat(early.participants,',')=='Alpha,Beta,Theta')
assert(#early.stages[1].participants > 0)
for _, entry in ipairs(early.stages[2].on_ws) do assert(#entry.participants > 0) end
assert(#early.stages[3].participants > 0)
local earlyCount=compileCount
assert(alpha.compileMultiStage(early) and compileCount==earlyCount)
local originalGetVar=alpha.getVar
alpha.getVar=function() return {participants={'Theta','Alpha'},participant_shuffle='rotate-left'} end
assert(alpha.compileMultiStage(early))
assert(table.concat(early.participants,',')=='Theta,Alpha')
assert(early.participant_shuffle=='rotate-left' and compileCount==earlyCount+1)
alpha.getVar=originalGetVar
assert(alpha.isNextMultiStager(a)==1)
assert(not beta.isNextMultiStager(b))
assert(table.concat(a.stages[1].participants,',')=='Alpha,Theta')
assert(table.concat(a.stages[1].participants,',')==table.concat(b.stages[1].participants,','))
assert(table.concat(a.stages[2].on_ws[1].participants,',')=='Beta')
alpha.trigger='upheaval'; beta.trigger='upheaval'
assert(not alpha.isNextMultiStager(a) and beta.isNextMultiStager(b)==2)
alpha.chain='Light I'; beta.chain='Light I'
assert(alpha.isNextMultiStager(a)==3 and not beta.isNextMultiStager(b))
local before=compileCount
alpha.pinfo.Alpha.tp=0
assert(not alpha.isNextMultiStager(a)) -- Theta now owns priority.
assert(compileCount==before) -- TP updates do not recompile/reorder.
alpha.pinfo.Theta.main_job='WHM'
alpha.isNextMultiStager(a)
assert(compileCount==before+1 and table.concat(a.stages[1].participants,',')=='Alpha')
alpha.pinfo.Theta.main_job='WAR'
alpha.isNextMultiStager(a)
assert(table.concat(a.stages[1].participants,',')=='Alpha,Theta') -- Original selectors retained.

local excluded=values.copy(definition)
excluded.exclusions={WAR={3},Theta={1}}
participation.prepare(excluded,context('Beta'),env.compile_multi_stage)
assert(table.concat(excluded.stages[1].participants,',')=='Alpha')
assert(table.concat(excluded.stages[3].participants,',')=='Beta')
local missing=values.copy(definition)
missing.stage_participants['2']={'SAM'}
local missingContext=context('Alpha')
assert(not missingContext.isNextMultiStager(missing)) -- No closer: do not open.
local fullyExcluded=values.copy(definition)
fullyExcluded.exclusions={PLD={2}}
assert(not context('Alpha').isNextMultiStager(fullyExcluded))

local generated={participants={'melee'},stage_participants={['1']={'WAR'},['2.1']={'PLD'},['3']={'WAR','PLD'}},
    stages={{open_for='Fusion'},{continue_from='Light I',continue_to='Light II'}}}
participation.prepare(generated,context('Alpha'),env.compile_multi_stage)
assert(generated.stages[2].generated)
assert(table.concat(generated.stages[2].on_ws[1].participants,',')=='Beta')
assert(table.concat(generated.stages[3].participants,',')=='Alpha,Theta,Beta')
local manual=values.copy(definition)
manual.stage_participants['2.1']={'Theta'}
participation.prepare(manual,context('Alpha'),env.compile_multi_stage)
assert(table.concat(manual.stages[2].on_ws[1].participants,',')=='Theta')
local rotated={participants={'melee'},participant_shuffle='rotate-left',
    stages={{use={'Upheaval'}},{on_ws={{party_using={'Upheaval'},use={'Savage Blade'}}}},
        {on_sc={'Light I'},use={'Chant du Cygne'}}}}
participation.prepare(rotated,context('Alpha'),env.compile_multi_stage)
assert(table.concat(rotated.stages[2].on_ws[1].participants,',')=='Beta,Theta,Alpha')
assert(table.concat(rotated.stages[3].participants,',')=='Alpha,Beta,Theta')
assert(table.concat(selectors.orderedNames(alpha,{'Theta','melee','~PLD'}),',')=='Theta,Alpha')
local named=values.copy(definition)
named.stage_participants['1']={'Theta','Alpha'}
participation.prepare(named,context('Alpha'),env.compile_multi_stage)
assert(table.concat(named.stages[1].participants,',')=='Theta,Alpha')
local inline=values.copy(definition)
inline.stage_participants['1']={'melee','~PLD','~Theta'}
participation.prepare(inline,context('Alpha'),env.compile_multi_stage)
assert(table.concat(inline.stages[1].participants,',')=='Alpha')
local wholeParty={participants={'*'},stages=values.copy(definition.stages)}
participation.prepare(wholeParty,context('Alpha'),env.compile_multi_stage)
assert(table.concat(wholeParty.participants,',')=='Alpha,Beta,Theta')
local unrestrictedDomain={participants={},stage_participants={['1']={'Beta','*'}},
    stages=values.copy(definition.stages)}
participation.prepare(unrestrictedDomain,context('Alpha'),env.compile_multi_stage)
assert(table.concat(unrestrictedDomain.stages[1].participants,',')=='Beta,Alpha,Theta')
local scoped={participants={'Theta','Alpha'},stage_participants={
    ['1']={'Alpha','*','~Theta'},
    ['2']={'Beta','*'},
    ['3']={'!Beta','*'},
},stages=values.copy(definition.stages)}
participation.prepare(scoped,context('Alpha'),env.compile_multi_stage)
assert(table.concat(scoped.stages[1].participants,',')=='Alpha')
assert(table.concat(scoped.stages[2].on_ws[1].participants,',')=='Theta,Alpha')
assert(table.concat(scoped.stages[3].participants,',')=='Theta,Alpha')
local nestedDomain=values.copy(definition)
nestedDomain.participants={'Alpha'}
nestedDomain.stages[1].participants={'Beta','*'}
nestedDomain.stages[2].on_ws[1].participants={'Beta','*'}
participation.prepare(nestedDomain,context('Alpha'),env.compile_multi_stage)
assert(table.concat(nestedDomain.stages[1].participants,',')=='Alpha')
assert(table.concat(nestedDomain.stages[2].on_ws[1].participants,',')=='Alpha')
local overlap=values.copy(definition)
overlap.exclusions={WAR={1},Alpha={3}}
participation.prepare(overlap,context('Alpha'),env.compile_multi_stage)
assert(overlap.stages[1].participants[1]=='--no-matching-participant--')
assert(table.concat(overlap.stages[3].participants,',')=='Theta,Beta')
local shorthand=values.copy(definition)
shorthand.stages[2]={party_using={'Upheaval'},use={'Savage Blade'}}
participation.prepare(shorthand,context('Beta'),env.compile_multi_stage)
assert(#shorthand.stages[2].on_ws==1 and shorthand.stages[2].on_ws[1].party_using.upheaval)
local enumeration=context('Alpha')
enumeration.member={name='Do not change'}; enumeration.members={'unchanged'}
local savedMember,savedMembers=enumeration.member,enumeration.members
participation.prepare(values.copy(definition),enumeration,env.compile_multi_stage)
assert(enumeration.member==savedMember and enumeration.members==savedMembers)
local failure=values.copy(definition)
assert(not pcall(participation.prepare,failure,enumeration,function() error('compile failed') end))
assert(failure.participants[1]=='melee' and not failure._compiled)
participation.prepare(failure,enumeration,env.compile_multi_stage)
assert(failure._compiled)
print('PASS: real multi-stage compiler/runtime integration, deterministic selectors, readiness, exclusions, generated/manual stages, rotation and roster refresh')
local protectedContext=context('Alpha')
protectedContext.pinfo.Alpha.is_party_leader=true
local protected=values.copy(definition)
protected.stage_participants['3']={'!leader','COR','melee','~WAR'}
protected.exclusions={WAR={1,3}}
participation.prepare(protected,protectedContext,env.compile_multi_stage)
assert(table.concat(protected.stages[3].participants,',')=='Alpha,Beta')
assert(protected.stages[1].participants[1]=='--no-matching-participant--') -- Protection is list-local.
protectedContext.trigger='savage blade'; protectedContext.chain='Light I'
protectedContext.pinfo.Alpha.tp=0; protectedContext.pinfo.Beta.tp=0
assert(not protectedContext.isNextMultiStager(protected)) -- Protection never overrides TP.
protectedContext.pinfo.Alpha.is_party_leader=false
protectedContext.pinfo.Theta.is_party_leader=true
participation.prepare(protected,protectedContext,env.compile_multi_stage)
assert(table.concat(protected.stages[3].participants,',')=='Theta,Beta')

local duplicates=values.copy(definition)
duplicates.stage_participants['3']={'melee','!leader'}
duplicates.exclusions={WAR={3}}
participation.prepare(duplicates,protectedContext,env.compile_multi_stage)
assert(table.concat(duplicates.stages[3].participants,',')=='Beta,Theta') -- Original order, not forced-first.
local protectedGenerated={participants={'melee'},stage_participants={['1']={'WAR'},['2.1']={'!PLD'}},
    exclusions={PLD={2,2.1}},stages={{open_for='Fusion'}}}
participation.prepare(protectedGenerated,protectedContext,env.compile_multi_stage)
assert(table.concat(protectedGenerated.stages[2].on_ws[1].participants,',')=='Beta')
local localProtection=values.copy(definition)
localProtection.stages[2].on_ws[1].participants={'!PLD'}
localProtection.stages[2].exclusions={PLD={1}}
localProtection.exclusions={PLD={2,2.1}}
participation.prepare(localProtection,protectedContext,env.compile_multi_stage)
assert(table.concat(localProtection.stages[2].on_ws[1].participants,',')=='Beta')
local protectedRotation={participants={'melee','!leader'},participant_shuffle='rotate-left',exclusions={WAR={2}},
    stages={{use={'Upheaval'}},{on_ws={{party_using={'Upheaval'},use={'Savage Blade'}}}}}}
participation.prepare(protectedRotation,protectedContext,env.compile_multi_stage)
assert(table.concat(protectedRotation.stages[2].on_ws[1].participants,',')=='Beta,Theta')
for _, bad in ipairs({'!','!!leader','!~leader'}) do
    local invalid=values.copy(definition); invalid.participants={bad}
    assert(not pcall(participation.prepare,invalid,protectedContext,env.compile_multi_stage))
end
local badExclusion=values.copy(definition); badExclusion.exclusions={['!leader']={3}}
assert(not pcall(participation.prepare,badExclusion,protectedContext,env.compile_multi_stage))
print('PASS: protected selectors override inline/global/local exclusions, retain order through rotation, refresh leaders and preserve readiness')
-- Exercise real capability filtering with different local and remote skill sets.
local skills={[1]='upheaval',[2]='savage blade'}
env.require=function(name)
    if name=='resources' then return {weapon_skills={[1]={},[2]={}}} end
    return require(name)
end
env.windower.ffxi.get_abilities=function() return {weapon_skills={1}} end
env.skillchain_helper.filter_weapon_skills=function(list, ids)
    local result={}
    for _, skill in ipairs(list or {}) do
        for _, id in ipairs(ids or {1,2}) do
            if skill==skills[id] then
                result[#result+1]=id==2 and 'Savage Blade' or skill
            end
        end
    end
    return #result>0 and result or nil
end
env.writeWarning=function(message)
    if message:find('No participants can fill',1,true) then unfilledWarnings[#unfilledWarnings+1]=message
    else error('Unexpected warning for an excluded role: ' .. message) end
end
capabilities.apply('Beta','2')
capabilities.apply('Theta','1')
local capable={participants={'melee'}, stages={{use={'Upheaval'}},
    {on_ws={{party_using={'Upheaval'},use={'Savage Blade'}}}}}}
local ctx=context('Alpha')
participation.prepare(capable,ctx,env.compile_multi_stage)
assert(table.concat(capable.stages[1].participants,',')=='Alpha,Theta', table.concat(capable.stages[1].participants,','))
assert(table.concat(capable.stages[2].on_ws[1].participants,',')=='Beta')
assert(indexOf(capable.exclusions.Alpha,2.1))
assert(indexOf(capable.exclusions.Theta,2.1))
assert(indexOf(capable.exclusions.Beta,1))
local previous=compileCount
unfilledWarnings={}
capabilities.apply('Beta','1')
participation.prepare(capable,ctx,env.compile_multi_stage)
assert(compileCount==previous+1)
assert(#capable.stages[2].on_ws==0 and #capable.stages[1].use==0)
assert(indexOf(capable.exclusions.Beta,2.1))
assert(#unfilledWarnings==1 and unfilledWarnings[1]:find('#2.',1,true))
assert(not unfilledWarnings[1]:find('#2.1',1,true))
local warningCount=#unfilledWarnings
participation.prepare(capable,ctx,env.compile_multi_stage)
assert(#unfilledWarnings==warningCount, 'Cached plans must not repeat warnings')
capabilities.apply('Beta','2')
unfilledWarnings={}
participation.prepare(capable,ctx,env.compile_multi_stage)
assert(not indexOf(capable.exclusions.Beta,2.1))
assert(capable.stages[2].on_ws[1].participants[1]=='Beta')
assert(capable.stages[1].use[1]=='upheaval' and ctx.isNextMultiStageOpener(capable))
assert(#unfilledWarnings==0)
capabilities.records.Beta=nil
capabilities.revision=capabilities.revision+1
participation.prepare(capable,ctx,env.compile_multi_stage)
assert(#unfilledWarnings==0, 'Pending capability information must not claim confirmed inability')
assert(#capable.stages[2].on_ws==1 and capable.stages[1].use[1]=='upheaval')
capabilities.apply('Beta','1')
unfilledWarnings={}
local impossible={participants={'Beta'},stages={{use={'Savage Blade'}},
    {on_ws={{party_using={'Savage Blade'},use={'Upheaval'}}}},
    {on_sc={'Fusion'},use={'Savage Blade'}}}}
participation.prepare(impossible,ctx,env.compile_multi_stage)
assert(#unfilledWarnings==2)
assert(unfilledWarnings[1]:find('#1',1,true) and unfilledWarnings[2]:find('#3',1,true))
unfilledWarnings={}
local partial={participants={'Beta'},stages={{use={'Upheaval'}},
    {on_ws={{party_using={'Upheaval'},use={'Savage Blade'}},
        {party_using={'Savage Blade'},use={'Upheaval'}}}}}}
participation.prepare(partial,ctx,env.compile_multi_stage)
assert(#unfilledWarnings==0, 'A fillable stage-2 alternative must suppress the stage warning')
assert(#partial.stages[2].on_ws==1 and partial.stages[2].on_ws[1].participants[1]=='Beta')
assert(partial.stages[2].on_ws[1].party_using['savage blade'])
assert(#partial.stages[1].use==0)
local overlapping={participants={'Beta'},stages={{use={'Upheaval'}},
    {on_ws={{party_using={'Upheaval'},use={'Savage Blade'}},
        {party_using={'Upheaval'},use={'Upheaval'}}}}}}
participation.prepare(overlapping,ctx,env.compile_multi_stage)
assert(#overlapping.stages[2].on_ws==1 and overlapping.stages[1].use[1]=='upheaval')
capabilities.apply('Beta','2')
env.skillchain_helper.find_skillchain_openings=function()
    return {all_openers={'upheaval'},groupings={
        {open_with={'upheaval'},close_with={'savage blade'}},
        {open_with={'upheaval'},close_with={'savage blade'}},
    }}
end
local generatedPartial={participants={'melee'},stage_participants={['2.1']={'Alpha'},['2.2']={'Beta'}},
    stages={{open_for='Light'}}}
participation.prepare(generatedPartial,ctx,env.compile_multi_stage)
assert(#generatedPartial.stages[2].on_ws==1 and generatedPartial.stages[2].on_ws[1].participants[1]=='Beta')
assert(indexOf(generatedPartial.exclusions.Alpha,2.1) and generatedPartial.stages[1].use[1]=='upheaval')

env.windower.ffxi.get_abilities=function() return {weapon_skills={1,2}} end
env.skillchain_helper.find_skillchain_openings=function()
    return {all_openers={'savage blade','upheaval'},groupings={
        {open_with={'savage blade'},close_with={'upheaval'}},
        {open_with={'upheaval'},close_with={'savage blade'}},
    }}
end
local alternative={participants={'melee'},
    stage_participants={['1']={'Alpha'},['2.1']={'Alpha'},['2.2']={'Beta'}},
    stages={{open_for='Fusion'}}}
assert(ctx.isNextMultiStageOpener(alternative))
assert(table.concat(alternative.stages[1].use,',')=='upheaval')
assert(#alternative.stages[2].on_ws==1 and alternative.stages[2].on_ws[1].party_using.upheaval)
assert(alternative.stages[2].on_ws[1].use[1]=='--')
assert(ctx.weapon_skill.name=='upheaval')
local readyAlternative={participants={'melee'},
    stage_participants={['1']={'Alpha'},['2.1']={'Theta'},['2.2']={'Beta'}},
    stages={{open_for='Fusion'}}}
ctx.pinfo.Theta.tp=0
assert(ctx.isNextMultiStageOpener(readyAlternative))
assert(#readyAlternative.stages[2].on_ws==2 and ctx.weapon_skill.name=='upheaval')
ctx.pinfo.Theta.tp=1000
assert(ctx.isNextMultiStageOpener(readyAlternative) and ctx.weapon_skill.name=='savage blade')

env.skillchain_helper.get_skillchain_continuation=function() return {'savage blade'} end
local linear={participants={'melee'},stage_participants={['1']={'Alpha'},['2']={'Beta'},['3']={'Theta'}},
    stages={{open_for='Fusion'},{continue_from='Fusion',continue_to='Light I'}}}
assert(not ctx.isNextMultiStageOpener(linear) and linear._unavailable_continuation==3)
assert(#linear.stages[1].use==0 and #linear.stages[2].on_ws==0 and #linear.stages[3].use==0)
capabilities.records.Theta=nil
capabilities.revision=capabilities.revision+1
unfilledWarnings={}
assert(not ctx.isNextMultiStageOpener(linear) and linear._unavailable_continuation==3)
assert(#unfilledWarnings==0)
assert(#linear.stages[2].on_ws>0, 'Pending capabilities must not discard a potentially valid plan')
capabilities.apply('Theta','2')
assert(ctx.isNextMultiStageOpener(linear) and linear._unavailable_continuation==nil)
print('PASS: remote capabilities independent of local skills and capability updates rebuild plans')

-- Only Alpha can open and close. Changing just the subjob must rebuild a
-- previously pruned plan, including the generated stage before Light I.
local solo=context('Alpha')
local function opening(rule, override)
    local stages={{open_for='Fusion',include_self=rule}}
    if override~=nil then stages[2]={include_self=override} end
    stages[#stages+1]={continue_from='Fusion',continue_to='Light I'}
    return {participants={'Alpha'},stages=stages}
end
local selective=opening({'SAM','/SAM'})
assert(not solo.isNextMultiStageOpener(selective))
solo.me.sub_job='SAM'
assert(solo.isNextMultiStageOpener(selective))
assert(#selective.stages==3 and selective.stages[2].generated)
solo.trigger=solo.weapon_skill.name:lower()
solo.me.tp=999
assert(not solo.isNextMultiStageCloser(selective))
solo.me.tp=1000
assert(solo.isNextMultiStageCloser(selective))
solo.trigger=nil
solo.me.sub_job='NIN'
assert(not solo.isNextMultiStageOpener(selective))
solo.me.main_job='SAM'
assert(solo.isNextMultiStageOpener(selective))
assert(solo.isNextMultiStageOpener(opening('SAM')))
assert(not solo.isNextMultiStageOpener(opening(true,false)))
assert(solo.isNextMultiStageOpener(opening(false,true)))
assert(not solo.isNextMultiStageOpener(opening({'*','~Alpha'})))
assert(not solo.isNextMultiStageOpener(opening({})))
-- An eligible partner with insufficient TP keeps pairing possible but does
-- not let a nonmatching opener count its own TP toward readiness.
local pair={participants={'Alpha','Beta'},stage_participants={['1']={'Alpha'}},
    stages={{open_for='Fusion',include_self='/SAM'}}}
solo.pinfo.Beta.tp=0
solo.pinfo.Beta.sub_job='SAM'
assert(not solo.isNextMultiStageOpener(pair))
solo.pinfo.Beta.tp=1000
assert(solo.isNextMultiStageOpener(pair))
local manual={participants={'Alpha'},stages={{use={'Upheaval'},include_self=true},
    {on_ws={{party_using={'Upheaval'},use={'Savage Blade'},include_self=false}}}}}
assert(not solo.isNextMultiStageOpener(manual))
print('PASS: opener self-closing selectors, subjob refresh, readiness and explicit overrides')

-- A late WS isn't necessarily in the deliberate opener list. Alpha can
-- recover Fusion, Beta can recover Distortion. Both see the same roster.
local recoverable={participants={'Alpha','Beta'},threshold=700,
    stages={{open_for='Gravitation',allow_restart=true},
        {continue_from='Gravitation',continue_to='Distortion'},
        {continue_from='Distortion',continue_to='Fusion'},
        {continue_from='Fusion',continue_to='Gravitation'}}}
env.skillchain_helper.find_skillchain_openings=function(chain)
    local opening=chain=='Gravitation' and 'upheaval' or 'late ws'
    local closing=chain=='Fusion' and 'upheaval' or 'savage blade'
    return {all_openers={opening},groupings={{open_with={opening},close_with={closing}}}}
end
capabilities.apply('Alpha','1')
capabilities.apply('Beta','2')
local function client(name,id,config)
    env.windower.ffxi.get_player=function() return {name=name} end
    env.windower.ffxi.get_abilities=function() return {weapon_skills={id}} end
    local c=context(name)
    local plan=values.copy(config)
    c.compileMultiStage(plan)
    return c,plan
end
local first,p1=client('Alpha',1,recoverable)
assert(first.isNextMultiStageOpener(p1) and first.weapon_skill.name=='upheaval')
local second,p2=client('Beta',2,recoverable)
first.trigger,second.trigger='late ws','late ws'
assert(not first.isNextMultiStageCloser(p1))
assert(second.isNextMultiStageCloser(p2) and second.weapon_skill.name=='Savage Blade')
first.pinfo.Beta.tp,second.me.tp=700,700
assert(not first.isNextMultiStageCloser(p1) and not second.isNextMultiStageCloser(p2))
first.pinfo.Beta.tp,second.me.tp=699,699
assert(first.isNextMultiStageCloser(p1) and first.weapon_skill.name=='upheaval')
assert(not second.isNextMultiStageCloser(p2))
second.me.tp=1000
second.chain='Fusion'
assert(second.isNextMultiStager(p2)==5, 'An active chain must win over recovery')
first.trigger='unknown'
assert(not first.isNextMultiStageCloser(p1))
local disabled=values.copy(recoverable)
disabled.stages[1].allow_restart=false
local legacy,old=client('Alpha',1,disabled)
legacy.trigger='late ws'
assert(not old.stages[2].restart_on_ws and not legacy.isNextMultiStageCloser(old))
local reversed=values.copy(recoverable)
reversed.stages[3],reversed.stages[4]=reversed.stages[4],reversed.stages[3]
local alternate,plan=client('Alpha',1,reversed)
alternate.trigger='late ws'
assert(alternate.isNextMultiStageCloser(plan) and alternate.weapon_skill.name=='upheaval')
print('PASS: opt-in WS recovery follows continuation order, shared capabilities and TP reservations')
