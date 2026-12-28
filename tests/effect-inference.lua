-- Replay observed results through the live reaction handlers and buff store.
local function read(path)
    local f=assert(io.open(path))
    local s=f:read('*a')
    f:close()
    return (s:gsub("\\'","_"):gsub("('[^'\r\n]*'):format","(%1):format"))
end
local now=0
local function entity(id,kind)
    return {id=id,name='Entity'..id,index=id,spawn_type=kind,hpp=100,valid_target=true}
end
local player,trust,mob=entity(1,13),entity(2,14),entity(3,16)
local mobs={player,trust,mob}
local function find(values,id)
    for i,v in ipairs(values) do if v==id then return i end end
end
local function noop() end
local res={spells={},buffs={},job_abilities={},items={},monster_abilities={}}
for _,id in ipairs({2,3,4,5,6,7,8,9,10,11,13,15,19,20,28,31,40,41,193}) do
    res.buffs[id]={id=id,name='Status'..id}
end
for _,id in ipairs({14,15,16,17,18,19,20,143,260}) do res.spells[id]={id=id,name='Removal'} end
res.spells[253]={id=253,status=2,duration=60,name='Sleep'}
res.spells[463]={id=463,status=2,duration=30,name='Foe Lullaby',type='BardSong'}
local env=setmetatable({
    os={clock=function() return now end,time=function() return now end},
    windower={ffxi={get_mob_by_id=function(id) return mobs[id] end,get_mob_by_target=function() return player end}},
    actionObservation=require('./lib/action-observation'),resources=res,
    meta={erase=require('./meta/erase'),dispel=require('./meta/dispel')},
    partyInfo={canShareClaim=function() return false end},
    SPAWN_TYPE_MOB=16,SPAWN_TYPE_TRUST=14,SPAWN_TYPE_PET=2,SPAWN_TYPE_PLAYER2=1,
    BUFF_SLEEP1=2,BUFF_SLEEP2=19,BUFF_PETRIFIED=7,BUFF_TERROR=28,
    arrayIndexOf=find,isMobPlayer=function(m) return m.spawn_type==13 end,
    hasBuffInArray=function(values,id) if find(values,id) then return res.buffs[id] end end,
    writeComment=noop,writeVerbose=noop,Colors={},text_mob=tostring,text_spell=tostring,
    text_number=tostring,text_green=tostring,text_red=tostring
},{__index=_G})
local state=setfenv(assert(loadstring(read('lib/action-state-manager.lua'))),env)()
env.actionStateManager=state
local src=read('Gambit.lua')
local handlers=assert(src:match('(local function removeTrackedBuffs.-)\nlocal function findPacketTargetNumber'))
local effects=assert(src:match('(handleActionEffects = function.-)\nlocal _handle_actionMessageChunk'))
setfenv(assert(loadstring(handlers..'\n'..effects)),env)()
local function act(actor,category,id,target,message,param,reaction)
    env.handleActionEffects({actor_id=actor.id,category=category,param=id,
        targets={{id=target.id,actions={{message=message,param=param,reaction=reaction}}}}})
end
local function apply(target,status,actor)
    state:setMobBuff(target,status,true,300,false,actor or mob)
end
local function has(target,id) return find(state:getBuffsForEntity(target,player),id) end
res.buffs[186]={id=186,name='Helix'}
res.spells[281]={id=281,status=186,duration=230,name='Pyrohelix'}
act(player,4,281,mob,85,0,1)
assert(not has(mob,186))
act(player,4,281,mob,2,480,1)
local observed=state:getBuffInfoForMob(mob).details[186]
assert(observed.byMe and observed.helix.burst==false and observed.helix.damage==480)
assert(observed.helix.spell=='Pyrohelix' and observed.helix.time==now)
act(player,4,281,mob,252,2350,1)
assert(has(mob,186))
observed=state:getBuffInfoForMob(mob).details[186]
assert(observed.helix.burst and observed.helix.damage==2350)
act(player,4,281,mob,85,0,1)
assert(state:getBuffInfoForMob(mob).details[186].helix.burst)
now=231
assert(not has(mob,186))
now=0
for _,id in ipairs({3,4,9,13,15,40}) do apply(trust,id,id==40 and player or mob) end
act(player,4,14,trust,75,0,1)
assert(not has(trust,3) and has(trust,4) and has(trust,13))
act(player,4,143,trust,283,0,0)
assert(not has(trust,13) and has(trust,4) and has(trust,40))
act(player,4,20,trust,114,0,0)
assert(has(trust,15) and has(trust,9))
act(player,4,20,trust,83,9,0)
assert(not has(trust,9) and has(trust,15))
act(player,4,20,trust,75,0,0)
assert(not has(trust,15) and has(trust,4))
apply(mob,40)
apply(mob,13,player)
act(player,4,260,mob,85,0,0)
assert(has(mob,40))
act(player,4,260,mob,75,0,1)
assert(not has(mob,40) and has(mob,13))
act(player,4,463,mob,32768+75,0,0)
assert(has(mob,2))
now=31
assert(not has(mob,2))
act(player,4,253,mob,283,0,1)
assert(has(mob,2))
act(player,4,463,mob,284,0,1)
assert(not has(mob,2))
act(player,4,253,mob,655,0,1)
assert(not has(mob,2))
act(player,4,253,mob,237,2,0)
assert(has(mob,2))
now=now+61
assert(not has(mob,2))
for _,id in ipairs({2,19,193,7,28,10}) do apply(mob,id,player) end
act(mob,8,28787,player,0,253,0)
assert(has(mob,2) and has(mob,7))
act(mob,1,0,player,1,100,0)
for _,id in ipairs({2,19,193,7,28,10}) do assert(not has(mob,id)) end
assert(has(mob,13))
print('PASS: scoped cleanses, Cursna failure, Dispel resist, temporary sleep, interruptions and zero-ID attacks')
