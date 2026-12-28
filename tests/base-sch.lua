local selectors=require('./lib/target-selectors')
local function read(path)
    local f=assert(io.open(path..'.json'))
    local doc=require('./lib/jsonlua').parse(f:read('*a'))
    f:close()
    return doc
end
local root='settings/namespaces/_base/actions/'
local job=read(root..'sch')
local common=read(root..'lib/common/sch')
local stock=read('actions/lib/buffs/keep-arts')
local arts=common.vars.keep_arts
assert(arts.arts=='Light' and arts.addendum and not stock.vars['^keep_arts'].disabled)
local me={main_job='SCH',main_job_id=20,main_job_level=99,buffs={},is_participant=true}
local env={vars={keep_arts=arts,setup={}},me=me}
local primary,blocked=false,false
function env.hasLightArts() return selectors.hasLightArts(me) end
function env.hasDarkArts() return selectors.hasDarkArts(me) end
function env.isPrimaryHealer() return primary end
function env.any(value,...)
    for _,name in ipairs({...}) do if value:lower()==name:lower() then return true end end
end
function env.hasBuff(name)
    return me.buffs[1]==(name=='Addendum: White' and 401 or 402)
end
function env.canUseAbility(name) env.ability=name;return not blocked end
function env.useAbility(target) assert(target==me);return env.ability end
local function evaluate(code)
    local fn=assert(loadstring('return '..code));setfenv(fn,env);return fn()
end
local function check(buff,expected)
    me.buffs={buff}
    local selected
    for _,action in ipairs(stock.actions) do
        local eligible=true
        for _,condition in ipairs(action.when) do
            if not evaluate(condition) then eligible=false;break end
        end
        if eligible then assert(not selected);selected=evaluate(action.commands[1]) end
    end
    assert(selected==expected,tostring(selected))
end
check(nil,'Light Arts');check(359,'Light Arts');check(358,'Addendum: White');check(401)
arts.arts='DARK ARTS'
check(401,'Dark Arts');check(359,'Addendum: Black');check(402)
blocked=true;check(359);blocked=false
arts.addendum=false;check(359);check(358,'Dark Arts')
arts.disabled=true;check(358);arts.disabled=false
arts.arts='Manual';check(nil);check(358)
local engine=require('./lib/action-slots').new(job,function()return 1 end,error,
    function(jobs)return jobs[1]=='SCH' end,'base')
engine.collect(common,'common')
engine.expand({'battle','idle'})
for _,area in ipairs({job.battle,job.idle}) do
    local storms=0
    for _,action in ipairs(area) do
        if action.import=='buffs/keep-storm' then storms=storms+1 end
    end
    assert(storms==1)
end
local count=0
for _,action in ipairs(job.battle) do
    if action.import=='nukes/black-magic-burst' or action.import=='nukes/black-magic-nuke' then
        local condition=action._inheritedPreconditions[1].expression
        me.buffs={401};assert(not evaluate(condition))
        me.buffs={402};assert(evaluate(condition))
        primary=true;assert(not evaluate(condition));primary=false
        env.vars.setup.use_main_cure=true;assert(not evaluate(condition));env.vars.setup.use_main_cure=false
        count=count+1
    end
end
assert(count==2)
require('./lib/resx')
function arrayIndexOf(list,id)
    for i,value in ipairs(list) do if value==id then return i end end
end
function hasBuff(player,id) return arrayIndexOf(player.buffs,id) end
local black={id=1,type='BlackMagic',requirements=4,levels={[20]=70}}
local white={id=2,type='WhiteMagic',requirements=5,levels={[20]=39,[3]=32}}
me.buffs={358};assert(not canJobUseSpell(me,white))
me.buffs={401};assert(canJobUseSpell(me,white) and not canJobUseSpell(me,black))
me.buffs={402};assert(canJobUseSpell(me,black) and not canJobUseSpell(me,white))
me.sub_job_id=3;me.sub_job_level=49;assert(canJobUseSpell(me,white))
me.buffs={416};assert(canJobUseSpell(me,black))
local known={}
windower={ffxi={get_abilities=function()return {job_abilities=known}end}}
local ability={id=234,recast_id=231}
assert(not canUseAbility(me,ability,{[231]=0}))
known[1]=234
assert(canUseAbility(me,ability,{[231]=48}))
assert(not canUseAbility(me,ability,{[231]=240}))
me.job_points={sch={jp_spent=550}}
assert(not canUseAbility(me,ability,{[231]=165}))
assert(canUseAbility(me,ability,{[231]=132}))
local storm=read('actions/lib/buffs/keep-storm')
local choices=require('./lib/spell-choice')
env.vars.keep_storm=storm.vars['^keep_storm']
env.vars.storm_spells=storm.vars['^storm_spells']
require('./lib/storms').attach(env)
meta={buffs=require('./meta/buffs')}
resources={buffs={[182]={id=182},[593]={id=593},[184]={id=184},[596]={id=596}}}
local knownStorms={Thunderstorm={name='Thunderstorm',status=182}}
local target={name='Tester',main_job='SCH',is_me=true,is_participant=true}
env.me,env.p0=target,target
function env.canUseSpell(family)
    local spell,ready=choices.select(family,function(name)return knownStorms[name] end,
        function(candidate)return not candidate.recast,candidate.recast end)
    env.spell=spell
    return ready
end
function env.hasEffectOf(member,spell) return hasBuffInArray(member.buffs,spell.status) end
function env.useSpell(member) assert(member==env.member);return env.spell.name end
local function cast(buff)
    target.buffs={buff}
    local action=storm.actions[1]
    for _,condition in ipairs(action.when) do if not evaluate(condition) then return nil end end
    return evaluate(action.commands[1])
end
assert(not cast())
local config=env.vars.keep_storm
config.element='Thunder'
assert(cast()=='Thunderstorm' and not cast(593))
knownStorms['Thunderstorm II']={name='Thunderstorm II',status=593}
config.element='LIGHTNING'
assert(cast()=='Thunderstorm II' and not cast(182) and not cast(593))
target.is_participant=false;assert(not cast())
target.is_participant=true;config.disabled=true;assert(not cast())
config.disabled=false
config.assignments=common.vars.keep_storm.assignments
config.element=''
env.p1={name='Alice',main_job='WHM',is_participant=true,buffs={}}
env.p2={name='Bob',main_job='WHM',is_participant=true,buffs={}}
knownStorms['Aurorastorm II']={name='Aurorastorm II',status=595}
assert(cast()=='Aurorastorm II' and env.member==env.p1)
env.p1.buffs={184}
assert(cast()=='Aurorastorm II' and env.member==env.p2)
env.p2.buffs={184}
assert(not cast())
config.element='Thunder'
config.targets={'WHM','me'}
assert(cast()=='Thunderstorm II' and env.member==target)
assert(not cast(182))
knownStorms['Voidstorm II']={name='Voidstorm II',status=596}
table.insert(config.assignments,1,{element='Dark',targets={'Bob'}})
assert(cast()=='Voidstorm II' and env.member==env.p2)
env.p2.buffs={596}
assert(not cast(182))
env.p2.buffs={}
knownStorms['Voidstorm II'].recast=10
assert(not cast(182))
assert(cast()=='Thunderstorm II' and env.member==target)
config.disabled=true;assert(not cast())
env.vars.keep_storm={assignments={
    {element='Fire',targets={'me'}},
    {element='Light',targets={'primary_healer'}},
    {element='Fire',targets={'primary_tank','melee','fighters'}}
}}
knownStorms.Firestorm={name='Firestorm',status=178}
resources.buffs[178]={id=178}
env.p1={id=11,name='Rose',main_job='RDM',is_participant=true,buffs={}}
env.p2=nil
assert(cast(359)=='Firestorm' and env.member==target)
assert(cast(178)=='Aurorastorm II' and env.member==env.p1)
env.p2={id=12,name='White',main_job='WHM',is_participant=true,buffs={}}
assert(cast(178)=='Aurorastorm II' and env.member==env.p2)
selectors.setPrimaryHealer(env.p1)
assert(cast(178)=='Aurorastorm II' and env.member==env.p1)
env.p1.buffs={184}
assert(not cast(178))
selectors.setPrimaryHealer(false)
print('PASS: SCH Arts, Addenda, offensive gates, spell access, charges and storms')
