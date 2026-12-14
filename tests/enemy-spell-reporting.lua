local file=assert(io.open('lib/action-processing.lua'))
local source=file:read('*a'); file:close()
local body=assert(source:match('(function reportEnemyObservation%(observation%).-)\nfunction setPartyWeaponSkill'))
body=body:gsub("('[^'\r\n]*'):format",'(%1):format')
local lines={}
local target={id=2,name='Enemy'}
local verbose=true
local env=setmetatable({windower={ffxi={get_mob_by_target=function() return target end}},
    VERBOSITY_VERBOSE=1,hasVerbosity=function() return verbose end,
    Colors={verbose=1},SPAWN_TYPE_MOB=16,CHAR_RIGHT_ARROW='->',
    text_mob=tostring,text_spell=tostring,text_target=tostring,text_green=tostring,
    text_red=tostring,text_weapon_skill=tostring,text_player=tostring,
    writeVerbose=function(line) lines[#lines+1]=line end},{__index=_G})
local chunk=assert(loadstring(body)); setfenv(chunk,env); chunk()
local observation={kind='enemy_spell',phase='pre',actor=target,
    resource={en='Fire'},target={name='Self'}}
env.reportEnemyObservation(observation)
assert(lines[1]=='Enemy: Casting Fire -> Self')
observation.phase='post'; observation.outcome='completed'
env.reportEnemyObservation(observation)
assert(lines[2]=='Enemy: Fire completed')
observation.resource=nil; observation.outcome='interrupted'
env.reportEnemyObservation(observation)
assert(lines[3]=='Enemy: Spell interrupted')
observation.actor={id=3,name='Unrelated'}
env.reportEnemyObservation(observation)
assert(#lines==3)
env.resources={action_messages={[1]={en='Magic Burst!'}},buffs={}}
env.fieldsearch=function() return {} end
env.compress_number=tostring; env.text_number=tostring; env.text_combat_number=tostring; env.text_buff=tostring
env.reportSelfSpellObservation({phase='mid',resource={name='Fire'},target={name='Enemy'}})
assert(lines[4]=='Casting Fire -> Enemy')
env.reportSelfSpellObservation({phase='post',was_casting=true,outcome='interrupted',previous_spell={name='Fire'}})
assert(lines[5]=='  Fire has been interrupted!')
env.reportSelfSpellObservation({phase='post',was_casting=true,outcome='completed',
    previous_spell={name='Fire'},previous_target={name='Enemy'},detail={param=100,message=1}})
assert(lines[6]=='  Completed! Fire -> Enemy for 100 Magic Burst!')
env.reportSelfSpellObservation({phase='post',outcome='completed',
    resource={name='Fire'},target=target,results={{target_id=target.id,absorbed=true,absorbed_amount=44}}})
assert(lines[7]=='  Completed! Fire -> Enemy (44 HP absorbed)')
local function report(spell,details)
    local targets={}
    for index,detail in ipairs(details) do targets[index]={id=index+1,actions={detail}} end
    local results=require('./lib/spell-result').targets(targets,spell,{get_mob_by_id=function() return target end})
    env.reportSelfSpellObservation({phase='post',was_casting=true,outcome='completed',
        resource=spell,target=target,results=results})
    return lines[#lines]
end
local times='x'
local fire={name='Firaga',targets={Enemy=true}}
assert(report({name='Curaga',targets={Party=true}},{{message=7,param=201},{message=263,param=0}})
    =='  Completed! Curaga -> Enemy for 101 avg '..times..'2')
assert(report(fire,{{message=2,param=120},{message=264,param=0},{message=284,param=88},{message=263,param=60}})
    =='  Completed! Firaga -> Enemy for 30 avg '..times..'4 (60 HP absorbed) (resisted '..times..'1)')
assert(report(fire,{{message=32768+114,param=100}}):find('(no effect)',1,true))
assert(report(fire,{{message=2,param=0}}):find('for 0',1,true))
local foe={id=2,name='Enemy',spawn_type=16}
local ffxi={get_player=function() return {id=1} end,
    get_mob_by_id=function(id) if id==2 then return foe end end}
local function enemyResult(spell,first,second)
    local packet={actor_id=2,category=4,param=1,targets={{id=1,actions={first}}}}
    if second then packet.targets[2]={id=3,actions={second}} end
    local event=require('./lib/action-observation').enemy(packet,ffxi,{spells={[1]=spell}})
    local before=#lines
    env.reportEnemyObservation(event)
    assert(#lines==before+1)
    return lines[#lines]
end
assert(enemyResult(fire,{message=2,param=100},{message=264,param=0})
    =='Enemy: Firaga completed for 50 avg '..times..'2')
assert(enemyResult(fire,{message=7,param=55})=='Enemy: Firaga completed (55 HP absorbed)')
assert(enemyResult({name='Curaga',targets={Party=true}},{message=7,param=80},{message=263,param=40})
    =='Enemy: Curaga completed for 60 avg '..times..'2')
local beforeMute=#lines
verbose=false
env.windower.ffxi.get_mob_by_target=function() error('Muted reports must skip target lookups') end
env.text_spell=function() error('Muted reports must skip formatting') end
observation.actor=target
env.reportEnemyObservation(observation)
env.reportSelfSpellObservation({phase='mid',resource={name='Fire'}})
assert(#lines==beforeMute)
print('PASS: targeted enemy spell start/result/interruption chat reporting and unrelated actor suppression')
