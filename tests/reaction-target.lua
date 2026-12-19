local reactions=require('./lib/reactions')
local compiler=require('./lib/reaction-rules')
local Config=require('./lib/events/config')
local Runtime=require('./lib/events/runtime')
local player={status=0,vitals={hp=100}}
local crab={name='Crab',id=10,index=1,hpp=100}
local other={name='Crab',id=11,index=2,hpp=100}
local bat={name='Bat',id=12,index=3,hpp=100}
local boss={name='Boss',id=13,index=4,hpp=100}
local mobs={[10]=crab,[11]=other,[12]=bat,[13]=boss}
local now,target,enabled,turned=0,crab,true,nil
reactions.attach({
    clock=function()return now end,zone=function()return 1 end,
    player=function()return player end,enabled=function()return enabled end,
    targetId=function()return boss.id end,battleTarget=function()return target end,
    mob=function(id)return mobs[id]end,cancelMovement=function()end,
    faceAway=function(mob)turned=mob.id end,restore=function()turned=nil end,
})
local rules={
    {kind='enemy_target',actor={'Crab','Bat'},options={no_turn=true,allow_offensive_magic=true}},
    {kind='enemy_target',actor='Bat',options={allow_weapon_skills=true,timeout=2}},
    {kind='enemy_target',actor='Boss',options={distance=15,no_turn=true}},
}
local config=Config.load({'test'},function()return {vars={reactions={face_away=rules}}}end)
local runtime=Runtime.new(config,{})
assert(runtime.targetRules and runtime.targetRules==config.targetRules)
reactions.tick()
assert(not reactions.active()) -- Idle cursor and leader fallback are ignored.
player.status=1
assert(reactions.blocksAction('weapon_skill',{},crab.id)) -- Before the next frame.
assert(not reactions.blocksMovement() and not turned and not reactions.suppresses('offensive_magic'))
assert(not reactions.blocksAction('weapon_skill',{},other.id))
target=other
reactions.tick()
assert(reactions.suppresses('weapon_skills',other.id) and not reactions.suppresses('weapon_skills',crab.id))
local ability={kind='enemy_ability',actor=other,id=22,phase='pre'}
reactions.faceAway(ability,{wait=0})
assert(turned==other.id and reactions.suppresses('offensive_magic'))
ability.phase='post'
reactions.observe(ability)
assert(not turned and reactions.suppresses('weapon_skills') and not reactions.suppresses('offensive_magic'))
reactions.faceAway(ability,{wait=0})
target=nil
reactions.tick()
assert(turned==other.id and reactions.active()) -- Existing ability survives a switch.
reactions.observe(ability)
assert(not reactions.active())
target=bat
reactions.tick()
assert(turned==bat.id and reactions.suppresses('weapon_skills'))
now=3
reactions.tick()
now=4
reactions.tick()
assert(not turned and reactions.suppresses('weapon_skills') and not reactions.suppresses('offensive_magic'))
player.status=0
reactions.tick()
assert(not reactions.active())
player.status=1
reactions.tick()
assert(turned==bat.id)
target=boss
reactions.tick()
assert(reactions.distanceRequest().options.distance==15 and not turned)
boss.hpp=0
reactions.tick()
assert(not reactions.active())
target=crab
reactions.tick()
assert(reactions.active())
enabled=false
reactions.tick()
assert(not reactions.active())
enabled=true
reactions.tick()
assert(reactions.active())
config.vars.reactions.face_away={}
runtime:compileReactions()
reactions.tick()
assert(not reactions.active() and not runtime.targetRules)
local silence={id=59,targets={Enemy=true}}
local fire={id=144,targets={Enemy=true}}
local cure={id=1,targets={Enemy=true,Party=true,Self=true,Ally=true}}
local options={no_turn=true,allow_weapon_skills=true}
config.vars.reactions.face_away={{kind='enemy_target',actor='Crab',options=options}}
runtime:compileReactions()
assert(reactions.blocksSpell(fire) and not reactions.blocksSpell(silence))
assert(not reactions.suppresses('enemy_magic'))
options.allow_enemy_magic=false
options.allow_offensive_magic=true
runtime:compileReactions()
assert(reactions.suppresses('enemy_magic') and reactions.suppresses('offensive_magic'))
assert(reactions.blocksSpell(fire) and reactions.blocksSpell(silence))
assert(not reactions.blocksAction('weapon_skill',{},crab.id))
assert(not reactions.blocksAction('spell',silence,other.id))
assert(not reactions.blocksSpell(cure) and not reactions.blocksSpell(cure,100))
assert(reactions.blocksAction('spell',cure,crab.id))
assert(not reactions.blocksSpell({targets={Self=true,Party=true}},100))
target=other
assert(reactions.blocksSpell(silence,other.id) and not reactions.blocksSpell(silence,crab.id))
target=bat
assert(not reactions.blocksSpell(silence))
target=nil
assert(not reactions.blocksSpell(fire))
assert(not pcall(compiler.compile,{{kind='enemy_target',options={allow_enemy_magic='false'}}}))
for _,rule in ipairs({{names='Fire'},{start={},release={}},{actor={}}}) do
    rule.kind='enemy_target'
    assert(not pcall(compiler.compile,{rule}))
end
print('PASS: enemy_target acquisition, switches, overlap, timeout, movement, disengagement and reload')
