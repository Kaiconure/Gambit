local file=assert(io.open('lib/action-state-manager.lua'))
local source=file:read('*all');file:close()
local helper=assert(source:match('(local function mobBuffId.-\nend)'))
    ..'\n'..assert(source:match('(local function trustInParty.-\nend)'))
local manager={mobBuffs={}}
local mob={id=123,index=7,name='Enemy',valid_target=true,hpp=100,spawn_type=16}
local mobs={[123]=mob}
local now=0
local party
local env=setmetatable({state_manager=manager,
 windower={ffxi={get_mob_by_id=function(id) return mobs[id] end,get_party=function() return party end}},
 os={clock=function() return now end},
 arrayIndexOf=function(values, wanted)
  for index, value in ipairs(values) do if value==wanted then return index end end
 end,
 SPAWN_TYPE_MOB=16,SPAWN_TYPE_TRUST=14}, {__index=_G})
for _, name in ipairs({'validateBuffsForMob','validateBuffsForMobs','removeBuffsForMob','getBuffsForMob',
 'getRawBuffsForMob','getBuffInfoForMob','setMobBuff','getBuffedMobs'}) do
 local body=assert(source:match('(state_manager%.'..name..' = function.-\nend)'))
 local chunk=assert(loadstring(helper..'\n'..body));setfenv(chunk,env);chunk()
end
for _, name in ipairs({'clearTrackedTrustBuffs','removeTrackedTrustBuff'}) do
 local body=assert(source:match('(function state_manager:'..name..'%(.-\nend)'))
 local chunk=assert(loadstring(body));setfenv(chunk,env);chunk()
end
local function reset()
 manager.mobBuffs[123]={id=123,index=7,name='Enemy',buffs={6},byMe={[6]=true}}
end
for _, target in ipairs({123,mob}) do
 reset()
 assert(manager:validateBuffsForMob(target))
 assert(manager:getBuffsForMob(target)[1]==6)
 assert(manager:getRawBuffsForMob(target)[1]==6)
 assert(manager:getBuffInfoForMob(target).details[6].byMe)
 manager:removeBuffsForMob(target)
 assert(manager.mobBuffs[123]==nil)
end
for _, target in ipairs({{},'123',0,-1,1.5,math.huge}) do
 reset()
 assert(manager:validateBuffsForMob(target)==false)
 assert(#manager:getBuffsForMob(target)==0)
 assert(#manager:getRawBuffsForMob(target)==0)
 assert(#manager:getBuffInfoForMob(target).buffs==0)
 manager:removeBuffsForMob(target)
 assert(manager.mobBuffs[123])
end
local trust={id=200,index=22,name='Valaineral',owner_index=8,valid_target=true,hpp=100,spawn_type=14}
local neighbor={id=201,index=23,name='Valaineral',owner_index=9,valid_target=true,hpp=100,spawn_type=14}
mobs[200],mobs[201]=trust,neighbor
manager:setMobBuff(trust,40,true,1800,true)
manager:setMobBuff(neighbor,41,true,1800,true)
trust.valid_target=false
mobs[201]=nil
assert(manager:getBuffsForMob(200)[1]==40 and manager:getBuffsForMob(201)[1]==41)
trust.valid_target=true
assert(manager:getBuffsForMob(200)[1]==40)
trust.owner_index=9
assert(#manager:getBuffsForMob(200)==0 and manager:getBuffsForMob(201)[1]==41)
manager:setMobBuff(trust,40,true,1800,true)
trust.valid_target=false
manager:removeTrackedTrustBuff(200,40)
assert(#manager:getBuffsForMob(200)==0)
manager:removeTrackedTrustBuff(201)
assert(#manager:getBuffsForMob(201)==0)

trust.valid_target=true
manager:setMobBuff(trust,40,true,1800,true)
manager:setMobBuff(trust,41,true,1800,true)
mobs[200]=nil
now=1800
assert(#manager:getBuffsForMob(200)==0)
mobs[200]=trust
manager:setMobBuff(trust,40,true,nil,true)
trust.hpp=0
assert(#manager:getBuffsForMob(200)==0)
trust.hpp=100
manager:setMobBuff(trust,40,true,nil,true)
mobs[200]=nil
assert(manager:getBuffsForMob(200)[1]==40)
reset()
manager:clearTrackedTrustBuffs()
assert(#manager:getBuffsForMob(200)==0 and manager:getBuffsForMob(123)[1]==6)
manager:removeBuffsForMob(123)
party={party1_count=2,p0={name='Leader'},p1={name='Valaineral',mob=trust}}
mobs[200],mobs[201]=trust,neighbor
manager:setMobBuff(trust,40,true,1800,true)
manager:setMobBuff(neighbor,41,true,1800,true)
party.p1.mob=nil
mobs[200]=nil
assert(#manager:getBuffedMobs()==2, 'unresolved Trust slot still present')
party.p1=nil
assert(#manager:getBuffedMobs()==2, 'incomplete roster cannot confirm dismissal')
party.party1_count=1
mobs[200]=trust -- Windower may still return the old entity.
local remaining=manager:getBuffedMobs()
assert(#remaining==1 and remaining[1]==201, 'released party Trust is removed without removing its namesake')
party.party1_count=2
party.p1={name='Valaineral',mob=trust}
manager:setMobBuff(trust,40,true,1800,true)
party.p1.mob={id=202}
assert(#manager:getBuffsForMob(200)==0, 'same name with new entity ID means a different summon')
print('PASS: mob buff identity and lifecycle, including out-of-range and same-name Trusts')
