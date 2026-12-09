local json = require('./lib/jsonlua')
local prefix = 'gbt-party-aggro-v1 '
local mobs = {}
local party = {p0={mob={id=10}}, p1={mob={id=20}}, p2={mob={id=30}}, p3={mob={id=40}}}
local info = {
    isMember=function(_, id) return id == 10 or id == 20 or id == 30 or id == 40 end,
    canShareClaim=function(self, id) return id == 0 or self:isMember(id) or self.shared end,
}
local function client(id, roster, zone)
    local aggro = dofile('lib/party-aggro.lua')
    local sent = {}
    local windower = {
        ffxi={
            get_player=function() return {id=id} end,
            get_party=function() return roster end,
            get_mob_by_id=function(mobId) return mobs[mobId] end,
            get_mob_array=function() return mobs end,
        },
        send_ipc_message=function(message) sent[#sent + 1] = message end,
    }
    aggro.configure(zone or 291)
    return aggro, windower, sent
end
local function enemy(id, distance, hpp, claim)
    local mob = {
        id=id, name='Enemy ' .. id, distance=distance, hpp=hpp, claim_id=claim or 0,
        valid_target=true, spawn_type=16, is_npc=true, model_scale=1, model_size=1,
        status=1, z=0,
    }
    mobs[id] = mob
    return mob
end
local function hit(aggro, windower, mob, target, now, timestamp, otherTarget)
    local targets = {{id=target}}
    if otherTarget then targets[2] = {id=otherTarget} end
    aggro.observe({actor_id=mob.id, category=1, targets=targets}, windower.ffxi, now, timestamp)
end

local battlefield, battlefieldWindower = client(10,party,293)
local volto = enemy(141,100,100)
local idleAdd = enemy(142,121,100)
idleAdd.status=0
battlefieldWindower.ffxi.get_mob_by_target=function() return {z=0} end
local sharedScenario=require('./lib/party-info').isSharedClaimScenario({id=293},{buffs={254}})
local bounds={maxDistance=20,maxDistanceZ=5}
assert(sharedScenario and #battlefield.list(battlefieldWindower.ffxi,info,100,false,bounds)==0)
local shared,enhanced,scenario=battlefield.list(battlefieldWindower.ffxi,info,100,false,bounds,false,sharedScenario)
assert(#shared==1 and shared[1].id==volto.id and shared[1].source=='shared aggro')
assert(not enhanced and scenario)
volto.z=6
assert(#battlefield.list(battlefieldWindower.ffxi,info,100,false,bounds,false,sharedScenario)==0)
mobs[volto.id],mobs[idleAdd.id]=nil,nil

local tank, tankWindower, tankSent = client(10, party)
local observer, observerWindower, observerSent = client(20, party)
local remote, remoteWindower, remoteSent = client(30, party)
for id = 101, 120 do
    local mob = enemy(id, 25, 100)
    for swing = 1, 3 do
        hit(tank, tankWindower, mob, 10, 1, 100)
        hit(observer, observerWindower, mob, 10, 1, 100)
    end
end
tank.tick(tankWindower, 1.25, 100)
assert(#tankSent == 1 and #json.parse(tankSent[1]:sub(#prefix + 1)).entries == 20)
assert(observer.receive(observerWindower, tankSent[1], 1.3, 100))
assert(remote.receive(remoteWindower, tankSent[1], 1.3, 100))
observer.tick(observerWindower, 2, 101)
remote.tick(remoteWindower, 2, 101)
assert(#observerSent == 0 and #remoteSent == 0)
assert(remote.eligible(mobs[101], info, 101))
assert(not remote.eligible(mobs[101], info, 116))

local stranger, strangerWindower = client(50, {p1={mob={id=60}}})
local differentZone, differentZoneWindower = client(30, party, 292)
stranger.receive(strangerWindower, tankSent[1], 1.3, 100)
differentZone.receive(differentZoneWindower, tankSent[1], 1.3, 100)
assert(not stranger.eligible(mobs[101], info, 101))
assert(not differentZone.eligible(mobs[101], info, 101))
assert(not stranger.directTarget(mobs[101].id))
assert(not differentZone.directTarget(mobs[101].id))
remote.configure(292)
assert(not remote.eligible(mobs[101], info, 101))

-- Only this camp sees the action against a party member without Gambit.
local fallbackMob = enemy(121, 25, 90)
hit(observer, observerWindower, fallbackMob, 40, 3, 102)
observer.tick(observerWindower, 3.25, 102)
assert(#observerSent == 0)
observer.tick(observerWindower, 4, 103)
assert(#observerSent == 1)
hit(observer, observerWindower, fallbackMob, 40, 4.25, 103)
observer.tick(observerWindower, 5, 104)
assert(#observerSent == 1)
hit(observer, observerWindower, fallbackMob, 50, 5, 104)
assert(not observer.eligible(fallbackMob, info, 104))
hit(observer, observerWindower, fallbackMob, 40, 5, 104, 50)
assert(not observer.eligible(fallbackMob, info, 104))
fallbackMob.claim_id = 40
assert(observer.eligible(fallbackMob, info, 104))
hit(observer, observerWindower, fallbackMob, 40, 5, 104)
fallbackMob.claim_id = 0
assert(observer.eligible(fallbackMob, info, 104))
fallbackMob.claim_id = 50
assert(not observer.eligible(fallbackMob, info, 104))
info.shared = true
assert(observer.eligible(fallbackMob, info, 104))
info.shared = false
assert(not observer.eligible(fallbackMob, info, 104))
fallbackMob.claim_id = 0
assert(not observer.eligible(fallbackMob, info, 104))

local runner, runnerWindower = client(10, party)
local pulled = enemy(138, 400, 100)
assert(not runner.eligible(pulled,info,104))
pulled.claim_id=10
assert(#runner.list(runnerWindower.ffxi,info,104)==1)
pulled.claim_id=0
runner.tick(runnerWindower,30,134,info)
assert(runner.list(runnerWindower.ffxi,info,134)[1].source=='retained claim')
assert(#runner.list(runnerWindower.ffxi,info,134,false)==0)
pulled.status=0
runner.tick(runnerWindower,31,135,info)
pulled.status=1
assert(not runner.eligible(pulled,info,135))
mobs[pulled.id]=nil

local listing, listingWindower = client(10, party)
local partyClaim = enemy(125, 9, 100, 40)
local sharedClaim = enemy(126, 16, 100, 50)
local hitMob = enemy(127, 25, 100)
local cachedMob = enemy(128, 36, 100)
local outsideClaim = enemy(129, 49, 100, 50)
hit(listing, listingWindower, partyClaim, 20, 1, 100)
hit(listing, listingWindower, hitMob, 10, 1, 100)
hit(listing, listingWindower, cachedMob, 20, 1, 100)
hit(listing, listingWindower, outsideClaim, 40, 1, 100)
mobs[cachedMob.id]=nil
local entries=listing.list(listingWindower.ffxi, info, 104)
assert(#entries==3 and entries[1].id==partyClaim.id and entries[1].source=='party claim')
assert(entries[1].claim_id==40 and entries[1].target_id==20)
assert(entries[2].id==hitMob.id and entries[2].source=='recent hit' and entries[2].remaining==11)
assert(entries[2].target_id==10 and entries[2].claim_id==nil)
assert(entries[2].observed_age==4 and entries[2].observed_category==1)
assert(entries[3].id==cachedMob.id and entries[3].source=='cached hit' and entries[3].distance==nil)
assert(entries[3].target_id==20)
assert(entries[1].status==1 and entries[3].status==nil)
local panelTrace={}
local function trace(entries)
    listing.tracePanel(entries,listingWindower.ffxi,info,104,true,{},function(line)
        panelTrace[#panelTrace+1]=line
    end)
end
listing.setPanelTrace(true)
trace(entries)
local initialTraceCount=#panelTrace
trace(entries)
assert(#panelTrace==initialTraceCount)
hitMob.status=0
assert(#listing.list(listingWindower.ffxi, info, 104)==2)
trace(listing.list(listingWindower.ffxi, info, 104))
assert(panelTrace[initialTraceCount+1]=='Aggro panel 3 -> 2 (EA)')
assert(panelTrace[initialTraceCount+2]:find('[127] (recent hit) -> status 0',1,true))
listing.setPanelTrace(false)
local diagnostic=listing.list(listingWindower.ffxi, info, 104, true, nil, true)
assert(#diagnostic==3 and diagnostic[2].id==hitMob.id and diagnostic[2].status==0)
hitMob.status=1
local normal, enhanced=listing.list(listingWindower.ffxi, info, 104, false)
assert(enhanced==false and #normal==1 and normal[1].id==partyClaim.id)
assert(normal[1].claim_id==40 and normal[1].related_id==40 and normal[1].distance==3)
assert(normal[1].source=='party claim' and normal[1].target_id==20 and normal[1].remaining==nil)
info.shared=true
normal=listing.list(listingWindower.ffxi, info, 104, false)
assert(#normal==3 and normal[2].id==sharedClaim.id and normal[2].source=='shared claim')
listingWindower.ffxi.get_mob_by_target=function(name) if name=='me' then return {z=0} end end
local range={maxDistance=4,maxDistanceZ=2}
sharedClaim.z=2
normal=listing.list(listingWindower.ffxi, info, 104, false, range)
assert(#normal==2 and normal[2].id==sharedClaim.id) -- Both range bounds are inclusive.
sharedClaim.z=3
normal=listing.list(listingWindower.ffxi, info, 104, false, range)
assert(#normal==1 and normal[1].id==partyClaim.id)
sharedClaim.z=0
listing.setPanelTrace(true)
trace(entries)
entries=listing.list(listingWindower.ffxi, info, 115)
assert(#entries==3 and entries[2].id==sharedClaim.id and entries[2].source=='shared claim')
assert(entries[1].target_id==nil and entries[2].claim_id==50 and entries[2].target_id==nil)
info.shared=false
listing.tick(listingWindower, 16, 115)
listing.tracePanel(listing.list(listingWindower.ffxi,info,115),listingWindower.ffxi,info,115,true,{},
    function(line) panelTrace[#panelTrace+1]=line end)
assert(table.concat(panelTrace,'\n'):find('[128] (cached hit) -> sighting expired (not visible locally)',1,true))
listing.setPanelTrace(false)
assert(#listing.list(listingWindower.ffxi, info, 115)==1 and not listing.eligible(hitMob,info,115))
listing.reset()
assert(#listing.list(listingWindower.ffxi, info, nil, false)==1)
partyClaim.status=0
assert(#listing.list(listingWindower.ffxi, info, nil, false)==0)
for id=125,129 do mobs[id]=nil end

-- Only clients with their own view can extend a confirmed sighting.
local watcher, watcherWindower, watcherSent = client(10, party)
local second, secondWindower, secondSent = client(20, party)
local blind, blindWindower, blindSent = client(30, party)
local noHit, noHitWindower = client(40, party)
blindWindower.ffxi.get_mob_by_id=function() return nil end
local held = enemy(130, 25, 100)
local passer = enemy(131, 4, 100)
hit(watcher,watcherWindower,held,10,0,200)
watcher.tick(watcherWindower,0,200,info)
assert(#watcherSent==1)
assert(blind.receive(blindWindower,watcherSent[1],0,200))
assert(second.receive(secondWindower,watcherSent[1],0,200))
second.tick(secondWindower,4,204,info)
watcher.tick(watcherWindower,4,204,info)
assert(#watcherSent==2)
local confirmation=json.parse(watcherSent[2]:sub(#prefix+1)).entries[1]
assert(confirmation.timestamp==200 and confirmation.confirmed_at==204 and not confirmation.target)
assert(second.receive(secondWindower,watcherSent[2],4.05,204))
assert(blind.receive(blindWindower,watcherSent[2],4.05,204))
assert(noHit.receive(noHitWindower,watcherSent[2],4.05,204))
second.tick(secondWindower,5,205,info)
assert(#secondSent==0, 'a confirmation from another observer suppresses the duplicate')
assert(not noHit.eligible(held,info,205) and not watcher.eligible(passer,info,205))
blind.tick(blindWindower,16,216,info)
assert(#blindSent==0 and blind.eligible(held,info,216))
blind.tick(blindWindower,19,219,info)
assert(not blind.eligible(held,info,219))
assert(blind.directTarget(held.id)==10)

-- A despawn stops local confirmations. A visible death, reset, or outside
-- action clears the record and prevents old reports from reviving it.
for _, now in ipairs({8,12,16,20}) do
    watcher.tick(watcherWindower,now,200+now,info)
    assert(watcher.eligible(held,info,200+now))
end
assert(watcher.directTarget(held.id)==10)
assert(#watcherSent==6)
mobs[held.id]=nil
watcher.tick(watcherWindower,34,234,info)
assert(watcher.eligible(held,info,234))
watcher.tick(watcherWindower,35,235,info)
assert(not watcher.eligible(held,info,235) and #watcherSent==6)
assert(watcher.directTarget(held.id)==10)
mobs[held.id]=held
for index, invalidate in ipairs({
    function() held.hpp=0 end,
    function() held.hpp,held.valid_target,held.status=0,false,2 end,
    function() held.status=0 end,
    function() held.claim_id=50 end,
    function(now, stamp) hit(watcher,watcherWindower,held,50,now,stamp) end,
}) do
    held.hpp,held.valid_target,held.status,held.claim_id=100,true,1,0
    local now=40+index*10
    local stamp=200+now
    hit(watcher,watcherWindower,held,10,now,stamp)
    watcher.tick(watcherWindower,now,stamp,info)
    local freshHit=watcherSent[#watcherSent]
    assert(blind.receive(blindWindower,freshHit,now,stamp))
    assert(blind.eligible(held,info,stamp))
    invalidate(now+2,stamp+2)
    watcher.tick(watcherWindower,now+2,stamp+2,info)
    assert(not watcher.eligible(held,info,stamp+2))
    assert(watcher.directTarget(held.id)==nil)
    assert(blind.receive(blindWindower,watcherSent[#watcherSent],now+2,stamp+2))
    assert(blind.receive(blindWindower,freshHit,now+2,stamp+2))
    assert(not blind.eligible(held,info,stamp+2))
    assert(blind.directTarget(held.id)==nil)
end
mobs[130],mobs[131]=nil,nil

local scout, scoutWindower, scoutSent = client(10, party)
local runner, runnerWindower = client(20, party)
local trailing = enemy(139, 100, 100)
hit(scout,scoutWindower,trailing,10,1,290)
scout.tick(scoutWindower,1,290,info)
assert(runner.receive(runnerWindower,scoutSent[1],1,290))
trailing.status=3
scout.tick(scoutWindower,2,291,info)
assert(not scout.eligible(trailing,info,291))
trailing.status=1
assert(runner.receive(runnerWindower,scoutSent[2],2,291))
assert(runner.eligible(trailing,info,291) and runner.directTarget(trailing.id)==10)
mobs[trailing.id]=nil

-- Direct targeting survives a later scripted spell in the same IPC batch.
local attacker, attackerWindower, attackerSent = client(10, party)
local backup, backupWindower = client(20, party)
local add = enemy(132, 36, 90)
hit(attacker,attackerWindower,add,10,0,300)
attacker.observe({actor_id=add.id,category=4,targets={{id=30}}},attackerWindower.ffxi,0.1,300)
hit(attacker,attackerWindower,add,30,0.2,300,40)
attacker.tick(attackerWindower,1,301,info)
local combined=json.parse(attackerSent[1]:sub(#prefix+1)).entries[1]
assert(combined.target==30 and combined.direct.target==10)
assert(backup.receive(backupWindower,attackerSent[1],1,301))
assert(backup.directTarget(add.id)==10)

-- A newer ordinary attack changes the observed target. An outside swing clears
-- it, and a late party report cannot resurrect it.
attacker.observe({actor_id=add.id,category=2,targets={{id=20}}},attackerWindower.ffxi,3,303)
attacker.tick(attackerWindower,4,304,info)
assert(backup.receive(backupWindower,attackerSent[2],4,304))
assert(backup.directTarget(add.id)==20)
hit(attacker,attackerWindower,add,50,5,305)
attacker.tick(attackerWindower,5,305,info)
assert(backup.receive(backupWindower,attackerSent[3],5,305))
assert(backup.receive(backupWindower,attackerSent[2],5,305))
assert(backup.directTarget(add.id)==nil)
assert(attacker.directTarget(add.id)==nil)
backup.tick(backupWindower,21,321,info)
assert(backup.receive(backupWindower,attackerSent[2],21,321))
assert(backup.directTarget(add.id)==nil)
hit(attacker,attackerWindower,add,10,6,306)
attacker.observe({actor_id=add.id,category=4,targets={{id=50}}},attackerWindower.ffxi,7,307)
assert(attacker.directTarget(add.id)==10)
add.hpp=0
attacker.tick(attackerWindower,8,308,info)
assert(attacker.directTarget(add.id)==nil)
mobs[add.id]=nil

-- Exercise the normal strategy loop with nearby outsiders and a distant party pull.
local file = assert(io.open('lib/target-processing.lua'))
local source = file:read('*a')
file:close()
local selected
local strategies = {nearest='nearest', maxhp='maxhp', minhp='minhp', leader='leader'}
local near = enemy(201, 25, 10)
local high = enemy(202, 36, 90, 40)
local low = enemy(203, 49, 5, 40)
local passerby = enemy(204, 1, 100)
local far = enemy(205, 900, 100, 40)
hit(tank, tankWindower, near, 10, 5, 105)
local env = setmetatable({
    settings={enhancedAggroDetection=true, maxDistance=20, maxDistanceZ=5},
    actionStateManager={}, TargetStrategy=strategies, partyInfo=info, partyAggro=tank,
    STATUS_ENGAGED=1, STATUS_IDLE=0, SPAWN_TYPE_MOB=16,
    os={time=function() return 105 end}, hasBuff=function() return false end,
    shouldAquireNewTarget=function() return true end,
    findIgnoreListMatch=function() end,
    setTargetMob=function(mob) selected=mob end,
    windower={ffxi={
        get_mob_array=function() return {near, high, low, passerby, far} end,
        get_mob_by_target=function() return {id=10, z=0} end,
        get_mob_by_id=function() return {valid_target=true, status=1, target_index=50} end,
        get_mob_by_index=function() return far end,
    }},
}, {__index=_G})
local start = assert(source:find('function processTargeting(', 1, true))
local body = source:sub(start):gsub("('[^'\r\n]*'):format", '(%1):format')
local chunk = assert(loadstring(body))
setfenv(chunk, env)()
env.getTargetStrategy=function() return env.settings.strategy end
local function selectTarget(strategy, buffs)
    selected = nil
    env.settings.strategy = strategy
    env.processTargeting({status=0,buffs=buffs}, {party1_leader=20})
    return selected
end
assert(selectTarget('nearest') == near)
assert(selectTarget('maxhp') == high)
assert(selectTarget('minhp') == low)
assert(selectTarget('leader') == nil)
env.globals={currentZone={id=275,is_layered=true}}
assert(selectTarget('nearest') == passerby and selectTarget('maxhp') == passerby)
env.globals.currentZone={id=182}
assert(selectTarget('nearest') == passerby)
env.globals.currentZone={id=291}
for _, buff in ipairs({143,254,511,603}) do
    assert(selectTarget('nearest',{buff}) == passerby)
end
assert(selectTarget('nearest',{269}) == near) -- Ordinary Level Sync is not Level Restriction.
assert(selectTarget('nearest') == near and env.settings.enhancedAggroDetection)
env.settings.enhancedAggroDetection = false
assert(selectTarget('maxhp') == passerby)

-- The normal Gambit hook keeps collecting in a paused zone even with the
-- filter disabled, and zone changes discard the old observations.
local main = assert(io.open('Gambit.lua'))
local configure = assert(main:read('*a'):match('(local function configurePartyAggro%(%)%s*.-\nend)'))
main:close()
local configureChunk = assert(loadstring(configure .. '\nreturn configurePartyAggro'))
setfenv(configureChunk, env)
local configureAggro = configureChunk()
env.globals.logged_in = true
env.globals.currentZone={id=275,is_layered=true}
assert(configureAggro())
hit(tank,tankWindower,near,10,5,105)
assert(tank.directTarget(near.id)==10 and selectTarget('nearest')==passerby)
env.globals.currentZone={id=291}
assert(configureAggro() and tank.directTarget(near.id)==nil)
print('PASS: party aggro claims, scoped IPC, duplicate suppression, fallback reporting and strategy eligibility')
