local file=assert(io.open('lib/action-context.lua'))
local source=file:read('*a');file:close()
local body=assert(source:match('(context%.canUseWeaponSkill = function.-)\n    %-%-+'))
local calls={abilities=0,lookup=0,ready=0}
local context={player={vitals={tp=999}},me={},bt={distance=3},vars={}}
local skill={name='Test WS',targets={},range=6}
local env=setmetatable({context=context,
    varargs=function(args)return args end,
    windower={ffxi={get_abilities=function()calls.abilities=calls.abilities+1;return {}end}},
    inventory={get_ranged_equipment=function() return calls.ranged end},
    findWeaponSkill=function()calls.lookup=calls.lookup+1;return skill end,
    reactions={suppresses=function()return false end},
    canUseWeaponSkill=function()calls.ready=calls.ready+1;return true end,
},{__index=_G})
local chunk=assert(loadstring(body));setfenv(chunk,env);chunk()
assert(context.canUseWeaponSkill('Test WS')==nil)
assert(calls.abilities==0 and calls.lookup==0 and calls.ready==0)
context.player.vitals.tp=1000
assert(context.canUseWeaponSkill('Test WS')==1 and context.weapon_skill==skill)
assert(calls.abilities==1 and calls.lookup==1 and calls.ready==1)
skill.skill=26
context.weapon_skill=nil
calls.ranged=nil
assert(context.canUseWeaponSkill('Test WS')==nil and context.weapon_skill==nil)
calls.ranged={valid=false,weapon={skill=26}}
assert(context.canUseWeaponSkill('Test WS')==nil)
calls.ranged={valid=true,weapon={skill=25}}
assert(context.canUseWeaponSkill('Test WS')==nil)
calls.ranged={valid=true,weapon={skill=26}}
assert(context.canUseWeaponSkill('Test WS')==1 and context.weapon_skill==skill)
print('PASS: weapon-skill readiness bails on low TP and requires compatible ranged weapon/ammo')

skill.range,skill.prefix=2,'/weaponskill'
for _,case in ipairs({{10,2,6},{3,10,10},{25,12,20},{26,12,20}}) do
    skill.skill,skill.range,context.bt.distance=unpack(case)
    calls.ranged.weapon.skill=skill.skill
    assert(context.canUseWeaponSkill(skill.name)==1)
    context.bt.distance=context.bt.distance+0.01
    assert(not context.canUseWeaponSkill(skill.name))
end

local use=assert(source:match('(context%.useWeaponSkill = function.-\n    end)'))
local live={id=7,valid_target=true,distance=49,model_size=1}
context.me={id=1,model_size=1}
context.bt.id=7
env.settings={useRawDistances=true}
env.actionCategories={WEAPON_SKILL=7}
env.windower.ffxi.get_mob_by_target=function(symbol) assert(symbol=='t');return live end
env.windower.ffxi.get_mob_by_id=function(id) assert(id==7);return live end
local angle,turns,sent=90,0,0
env.directionality={facingOffsetAmount=function()return math.rad(angle)end,radToDeg=math.deg}
context.faceTarget=function(target) assert(target==live);turns=turns+1;return true end
context.wait=function(t) assert(t==0.5);angle=0 end
env.sendObservedAction=function(_,_,id,_,policy)
    if policy.validate and not policy.validate() then return false end
    sent=sent+1
    return true,id
end
local setup=assert(loadstring(use));setfenv(setup,env);setup()
skill.range,skill.skill=2,10
assert(not context.useWeaponSkill(skill) and turns==0 and sent==0)
env.settings.useRawDistances=false
assert(context.useWeaponSkill(skill) and turns==1 and sent==1)
assert(context.useWeaponSkill(skill) and turns==1 and sent==2)
assert(not context.useWeaponSkill(skill,function()return false end,true,7) and sent==2)
angle=90
context.wait=function() end
assert(not context.useWeaponSkill(skill) and sent==2)
context.wait=function() angle=0;live.distance=100 end
assert(not context.useWeaponSkill(skill) and sent==2)
live.id,live.distance=8,4
assert(not context.useWeaponSkill(skill) and sent==2)
skill.targets.Self=true
context.bt=nil
angle=90
local before=turns
assert(context.canUseWeaponSkill(skill.name)==1)
local success,id=context.useWeaponSkill()
assert(success and id==1 and turns==before and sent==3)
context.bt={}
print('PASS: melee, extended and ranged reach, turning, movement, target changes and self targeting')

local clock, checks = 10, 0
local lastWeaponSkill = {[7]={time=9},[8]={time=10}}
context.bt.id = 7
env.os = {clock=function() return clock end}
env.actionStateManager = {getPartyWeaponSkillInfo=function(_,target)
    checks=checks+1
    return target and lastWeaponSkill[target.id]
end}
local spacing=assert(source:match('(context%.weaponSkillSpacingReady = function.-\n    end)'))
local fn=assert(loadstring(spacing))
setfenv(fn,env);fn()
assert(context.weaponSkillSpacingReady(0) and checks==0)
assert(not context.weaponSkillSpacingReady(3))
clock=12
assert(context.weaponSkillSpacingReady(3))
lastWeaponSkill[7]={time=12}
assert(not context.weaponSkillSpacingReady(3), 'A new WS defers starting another all-out WS')
lastWeaponSkill[7]=nil
assert(context.weaponSkillSpacingReady(3), 'Weapon skills on other targets do not affect spacing')
print('PASS: opt-in WS spacing checks the current target before selecting an action')

-- Run the real macros with an engaged add and a different Windower <bt>.
local macrosFile=assert(io.open('actions/lib/macros/skillchaining.json'))
local macros=require('./lib/jsonlua').parse(macrosFile:read('*a')).macros
macrosFile:close()
local factory=require('./lib/execution-factory')
for _,name in ipairs({'skillchainTargetReady','prepareSkillchain','useSkillchainWeaponSkill'}) do
    local code=assert(source:match('(context%.'..name..' = function.-\n    end)'))
    local init=assert(loadstring(code));setfenv(init,env);init()
end
local boss={id=99,spawn_type=16,valid_target=true,hpp=80}
live.id,live.spawn_type,live.name=7,16,'Volto Oscuro'
local cursor,phase,logs=live,true,0
env.SPAWN_TYPE_MOB=16
env.windower.ffxi.get_mob_by_target=function(symbol)
    if symbol=='t' then return cursor end
    assert(symbol=='bt');return boss
end
context.action={}
context.bt=live
context.me.tp=1778
context.vars.ws={execution_guard='phase'}
context.execute=function(code) assert(code=='phase');return phase end
context._tblue,context._tgreen=tostring,tostring
context.logf=function() logs=logs+1 end
skill.targets.Self=nil
skill.name="Rudra's Storm"
local function prepare() factory.execute(macros.open_skillchain[1],context) end
local function dispatch() return factory.execute(macros.guarded_weapon_skill[1],context) end
assert(context.canUseWeaponSkill(skill.name))
prepare()
for i=1,10 do
    clock=clock+0.5
    context.me.tp=context.me.tp+25
    prepare()
end
assert(logs==1)
angle=0
local ok,addId=dispatch()
assert(ok and addId==7 and sent==4)
prepare()
assert(logs==2)
cursor=boss
assert(not context.canUseWeaponSkill(skill.name) and not dispatch() and sent==4)
cursor=live
angle=90
context.wait=function() angle=0;cursor=boss end
assert(not dispatch() and sent==4)
cursor,angle=live,90
context.wait=function() angle=0;phase=false end
assert(not dispatch() and sent==4)
clock=clock+8
prepare()
assert(logs==3)
print('PASS: guarded add targeting, stale target and phase rejection, and preparation retry suppression')
