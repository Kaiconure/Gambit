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
