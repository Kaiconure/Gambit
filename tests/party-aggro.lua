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
assert(not remote.eligible(mobs[101], info, 115))

local stranger, strangerWindower = client(50, {p1={mob={id=60}}})
local differentZone, differentZoneWindower = client(30, party, 292)
stranger.receive(strangerWindower, tankSent[1], 1.3, 100)
differentZone.receive(differentZoneWindower, tankSent[1], 1.3, 100)
assert(not stranger.eligible(mobs[101], info, 101))
assert(not differentZone.eligible(mobs[101], info, 101))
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
fallbackMob.claim_id = 0
assert(not observer.eligible(fallbackMob, info, 104))

local listing, listingWindower = client(10, party)
local partyClaim = enemy(125, 9, 100, 40)
local sharedClaim = enemy(126, 16, 100, 50)
local hitMob = enemy(127, 25, 100)
local cachedMob = enemy(128, 36, 100)
local outsideClaim = enemy(129, 49, 100, 50)
hit(listing, listingWindower, hitMob, 10, 1, 100)
hit(listing, listingWindower, cachedMob, 20, 1, 100)
hit(listing, listingWindower, outsideClaim, 40, 1, 100)
mobs[cachedMob.id]=nil
local entries=listing.list(listingWindower.ffxi, info, 104)
assert(#entries==3 and entries[1].id==partyClaim.id and entries[1].source=='party claim')
assert(entries[2].id==hitMob.id and entries[2].source=='recent hit' and entries[2].remaining==11)
assert(entries[3].id==cachedMob.id and entries[3].source=='cached hit' and entries[3].distance==nil)
info.shared=true
entries=listing.list(listingWindower.ffxi, info, 115)
assert(#entries==3 and entries[2].id==sharedClaim.id and entries[2].source=='shared claim')
info.shared=false
listing.tick(listingWindower, 16, 115)
assert(#listing.list(listingWindower.ffxi, info, 115)==1 and not listing.eligible(hitMob,info,115))
for id=125,129 do mobs[id]=nil end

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
local function selectTarget(strategy)
    selected = nil
    env.settings.strategy = strategy
    env.processTargeting({status=0}, {party1_leader=20})
    return selected
end
assert(selectTarget('nearest') == near)
assert(selectTarget('maxhp') == high)
assert(selectTarget('minhp') == low)
assert(selectTarget('leader') == nil)
env.settings.enhancedAggroDetection = false
assert(selectTarget('maxhp') == passerby)
print('PASS: party aggro claims, scoped IPC, duplicate suppression, fallback reporting and strategy eligibility')
