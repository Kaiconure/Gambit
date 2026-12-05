local f = assert(io.open('lib/action-context.lua')); local source = f:read('*all'); f:close()
source = source:gsub("('[^'\r\n]*'):format", '(%1):format'):gsub('("[^"\r\n]*"):format', '(%1):format')
local body = assert(source:match('(local function squaredMobDistanceBounds.-context%.findMobWhere = function.-\n    end)'))
body = body .. '\n' .. assert(source:match('(context%.findMobs = function.-)\n    %-%-%-%-'))
body = body .. '\nreturn findMobMatching'
local context = {}
local directionFile=assert(io.open('lib/directionality.lua'))
local directionSource=directionFile:read('*a')
directionFile:close()
local directionality=assert(loadstring((directionSource:gsub("('[^'\r\n]*'):format", '(%1):format'))))()
local me={x=0,y=0,heading=0}
local function findName(value, values)
    for i, entry in ipairs(values) do
        if type(entry) == 'string' and value:lower() == entry:lower() then return i end
    end
end
context.any=findName
local claims = {}
local partyInfo = dofile('lib/party-info.lua')
partyInfo.p_by_id[10] = {}
partyInfo.a1_by_id[11] = {}
local sharedClaim = false
local farDistance = 30
local arrayLookups, idLookups = 0, 0
setfenv(partyInfo.canShareClaim, setmetatable({hasBuff=function() return sharedClaim end}, {__index=_G}))
local function mobs()
    return {
        {id=100,index=1,name='Alpha',x=-10,y=0,distance=100,spawn_type=16,valid_target=true,hpp=100,status=1},
        {id=200,index=2,name='Beta',x=5,y=0,distance=25,spawn_type=16,valid_target=true,hpp=100,status=0,claim_id=claims[200]},
        {id=300,index=3,name='Alpha',x=0,y=-farDistance,distance=farDistance^2,spawn_type=16,valid_target=true,hpp=100,status=1},
    }
end
local env = setmetatable({context=context, SPAWN_TYPE_MOB=16, STATUS_ENGAGED=1,
    partyInfo=partyInfo,
    directionality=directionality,
    executionFactory=dofile('lib/execution-factory.lua'),
    windower={ffxi={get_mob_array=function()
        arrayLookups = arrayLookups + 1
        return mobs()
    end,get_mob_by_target=function() return me end,get_mob_by_id=function(id)
        idLookups = idLookups + 1
        for _,mob in ipairs(mobs()) do if mob.id==id then return mob end end
    end}}, settings={verbosity=0}, VERBOSITY_DEBUG=9,
    arrayIndexOfStrI=function(values,value) return findName(value,values) end,
    initContextTargetSymbol=function(_,symbol) symbol.id=symbol.mob.id end,
    actionStateManager={getBuffsForMob=function() return {} end},
    varargs=function(args) if #args==1 and type(args[1])=='table' then return args[1] end return args end,
    arrayAppend=function(t,v) t[#t+1]=v end,
}, {__index=_G})
local chunk=assert(loadstring(body));setfenv(chunk,env)
local findMobMatching=chunk()
assert(context.findMob(100,20).id==100)
assert(context.findMob(1,20)==nil) -- Index is no longer an ID selector.
assert(context.mob==nil)
assert(context.findMobWhere(100,'distance == 10',{bearing='180+/-75',with_aggro=true}).id==100)
assert(context.findMobWhere(100,'false',20)==nil and context.mob==nil)
assert(context.findMob(100,{with_aggro=false})==nil)
claims[200]=999
assert(context.findMobWhere(200,'missing.field',20)==nil) -- Claim is checked before the predicate.
claims[200]=nil
assert(arrayLookups==0 and idLookups==6)
assert(context.findMob(math.huge)==nil and context.findMob(100.5)==nil)
assert(arrayLookups==0 and idLookups==6)
assert(context.findMob({'ALPHA',200},20).id==200)
assert(arrayLookups==1 and idLookups==6)
assert(context.findMob({'Alpha',200},20,true).id==100)
assert(context.findMob({},20)==nil)
assert(context.findMob().id==200)
assert(context.findMob(nil,20,true).id==100)
assert(context.findMob(nil,20,false).id==200)
assert(context.findMob('Alpha',20,false)==nil)
assert(context.findMob(nil,4)==nil)
assert(context.findMob(nil,{min_distance=5,max_distance=10}).id==200)
assert(context.findMob(nil,{min_distance=5.5,max_distance=10}).id==100)
assert(context.findMob(nil,{min_distance=10,max_distance=10}).id==100)
assert(context.findMob(nil,{min_distance=5.5}).id==100)
assert(context.findMob(nil,{max_distance=5}).id==200)
farDistance=60
assert(not context.findMob(300,{}))
assert(context.findMob(300,{min_distance=60}).id==300)
farDistance=30
assert(context.findMob(nil,{min_distance=10,max_distance=5})==nil)
assert(context.findMob(nil,{min_distance=-1,max_distance=10})==nil)
assert(context.findMob(nil,'5-10')==nil)
assert(not pcall(context.findMob,nil,{distance='5-10'}))
assert(context.findMob(nil,'nearby')==nil)
assert(context.findMob(nil,{min_distance=5,max_distance=10,bearing='340-20',with_aggro=false}).id==200)
assert(context.findMob(nil,{min_distance=5,max_distance=10,bearing='180+/-75',with_aggro=true}).id==100)
assert(not context.findMob(nil,{bearing='180+/-75',with_aggro=false}))
assert(not context.findMob(nil,{min_distance=6,max_distance=10,bearing='340-20'}))
assert(not context.findMob(nil,{bearing='invalid'}))
assert(not pcall(context.findMob,nil,{bearing='340-20'},false))
assert(context.findMobWhere(nil,'mob.id == 100',{bearing='180+/-75'}).id==100)
assert(context.findMobWhere(nil,[[bearingInRange(mob, "340-20")]],20).id==200)
me.heading=math.pi
assert(context.findMob(nil,{bearing='340-20'}).id==100)
me.heading=0
assert(context.findMobWhere(nil,'distance == 10',{min_distance=5.5,max_distance=10}).id==100)
assert(context.findNextMob({min_distance=10,max_distance=10},'Alpha').id==100)
assert(context.findFirstMob({min_distance=5,max_distance=5},'Alpha','Beta').id==200)
assert(context.findFirstMob({min_distance=10,max_distance=5},'Alpha')==nil)
assert(context.findFirstMob(10,'Alpha')==nil) -- The legacy numeric cutoff is exclusive.
assert(#context.findMobs({min_distance=5,max_distance=10},'Alpha','Beta')==2)
assert(#context.findMobs({min_distance=5,max_distance=10})==2)
assert(context.findMobs({min_distance=10,max_distance=5},'Alpha')==nil)
assert(context.findMob(300,20)==nil)
assert(context.findMob('alpha',20).distance==10)
assert(#context.findMobs(20,{'ALPHA',200})==2)
assert(#context.findMobs(20,100,'beta')==2)
assert(context.findMobs(20,1)==nil)
assert(#context.findMobs('ALPHA')==2)
assert(#context.findMobs()==3)
assert(#context.findMobs({20,100,'Beta'})==2)
context.hasEffectOf = function(mob, effect)
    assert(type(mob.buffs)=='table' and effect=='Silence')
    return mob.id==200
end
context.limit = 15
assert(context.findMobWhere({'Alpha','Beta'}, "not hasEffectOf(mob, 'Silence') and distance < limit",20).id==100)
assert(context.mob.id==100)
assert(context.findMobWhere({'Alpha','Beta'}, 'mob.id == 200',20).id==200)
assert(context.findMobWhere(nil, 'mob.id ~= 200',20).id==100)
assert(context.findMobWhere(nil, 'true',20,false).id==200)
assert(context.findMobWhere(nil, 'mob.id ~= 200',20,false)==nil)
assert(context.findMobWhere({'Alpha','Beta'}, 'mob.id == 200',20,true)==nil)
assert(context.findMobWhere('Alpha', 'false',50)==nil)
assert(context.findMobWhere({}, 'true',50)==nil)
assert(not pcall(context.findMobWhere, 'Alpha', 'missing.field',20))
assert(not pcall(context.findMobWhere, 'Alpha', 'invalid +',20))
assert(not pcall(context.findMobWhere, 'Alpha', '',20))
assert(not pcall(context.findMobWhere, 'Alpha', nil,20))
print('PASS: predicate context, buffs, distance units, nearest accepted candidate, errors and empty results')
context.bt = {id=100}
assert(context.findMob('BT',20).id==100)
assert(context.findMob({'bt',200},20).id==200)
assert(context.findMobWhere({'bt',200}, "not hasEffectOf(mob, 'Silence')",20).id==100)
assert(context.findMobWhere('bt','false',20)==nil)
assert(#context.findMobs(20,{'bt','Alpha'})==1) -- No duplicate result.
context.bt = {id=200}
assert(context.findMob('bt',20).id==200) -- Resolve current target each call.
assert(context.findMob('bt',20,true)==nil)
context.bt = {id=300}
assert(context.findMob('bt',20)==nil)
context.bt = nil
assert(context.findMob('bt',20)==nil)
assert(context.findMob({'bt','Beta'},20).id==200)
assert(context.findMobs(20,'bt')==nil)
context.bt = {}
assert(context.findMob('bt',20)==nil)
print('PASS: battle-target selector, mixed lists, dynamic resolution, filters and missing target')
claims[200] = 999
assert(context.findMob(nil,20,false)==nil)
assert(context.findMob(nil,20).id==100)
assert(context.findMob({'Alpha','Beta'},20).id==100)
assert(context.findMobWhere({'Alpha','Beta'},'true',20).id==100)
assert(context.findMobWhere('Beta','missing.field',20)==nil) -- Excluded before predicate.
assert(#context.findMobs(20,{'Alpha','Beta'})==1)
context.bt={id=200}
assert(context.findMob('bt',20)==nil)
for _, claim in ipairs({0,10,11}) do
    claims[200]=claim
    assert(context.findMob('Beta',20).id==200)
    assert(context.findMobWhere('Beta','true',20).id==200)
    assert(#context.findMobs(20,'Beta')==1)
end
claims[200]=999
sharedClaim=true
assert(context.findMob('Beta',20).id==200)
assert(#context.findMobs(20,'Beta')==1)
for _, miss in ipairs({
    function() return context.findMob('Alpha',20,false) end,
    function() return context.findMobWhere('Alpha','false',20) end,
    function() return context.findFirstMob(20,'Missing') end,
    function() return context.findNextMob(20,'Missing') end,
    function() return context.findNextMob({min_distance=20,max_distance=10},'Alpha') end,
    function() return context.findMobs(20,'Missing') end,
    function() return context.findMobs(0,'Alpha') end,
}) do
    assert(context.findMob('Alpha',20) and context.mob)
    assert(miss()==nil and context.mob==nil)
end
assert(context.findNextMob(20,'Alpha') and context.find_result)
assert(context.findNextMob(20,'Missing')==nil and context.find_result==nil)
local selected=assert(context.findMob('Alpha',20))
assert(context.findMobs(20,'Beta') and context.mob==selected)
print('PASS: failed searches clear their context result')
print('PASS: outsider claims excluded, party/alliance/unclaimed and shared-claim exceptions accepted')
print('PASS: nearest mixed names/IDs, radius, engaged filter, index rejection, findMobs calling conventions')

local helpers = assert(source:match('(local function enumerateContextByExpression.-)local function getNextMemberEnumerator'))
    .. assert(source:match('(local function createMemberNamesExpression.-)local function setPartyEnumerators'))
local attach = assert(loadstring(helpers .. '\nreturn setAggroFinders'))
local tracker = dofile('lib/party-aggro.lua')
env.partyAggro = tracker
env.targetSelectors = require('./lib/target-selectors')
env.ALL_MEMBER_FIELD_NAMES = {'p0', 'p1', 'p2', 'a11'}
setfenv(attach,env)
attach()(context, findMobMatching)
local function member(id, name, job)
    return {id=id, name=name, main_job=job, isNameMatch=function(test) return name:lower()==test end}
end
context.p0 = member(10,'Tank','PLD')
context.p1 = member(20,'Healer','WHM')
context.p2 = member(30,'Arcanist','RDM')
context.a11 = member(11,'Ally','BRD')
context.me = context.p0
env.windower.ffxi.get_player = function() return context.me end
env.windower.ffxi.get_party = function()
    return {p1={mob=context.p1},p2={mob=context.p2},a11={mob=context.a11}}
end
env.windower.send_ipc_message = function() end
tracker.configure(291)
local function attack(id, victim)
    tracker.observe({actor_id=id,category=1,targets={{id=victim}}},env.windower.ffxi,100,100)
end
claims[200]=0
sharedClaim=false
attack(100,30)
attack(200,20)
attack(300,11)
context.bt={id=100}
local beforeSearch = arrayLookups
assert(context.findMemberTargetedBy(context.bt,'healer.1')==context.p2)
assert(context.findMemberTargetedBy(100,context.p2)==context.p2)
assert(context.findMemberTargetedBy(100,'WHM')==nil and context.member==nil)
assert(context.findMemberTargetedBy(300,'Ally')==context.a11)
local found, victim=context.findMobTargeting({'mages','~RDM'})
assert(found.id==200 and victim==context.p1 and context.member==victim)
assert(context.findMobTargeting(30).id==100 and context.member==context.p2 and context.mob.distance==10)
assert(context.findMobTargeting('mages',{min_distance=10,max_distance=10}).id==100)
assert(context.findMobTargeting('mages',{max_distance=4})==nil and context.mob==nil and context.member==nil)
assert(context.findMobTargeting({})==nil and context.bt.id==100)
claims[200]=999
assert(context.findMemberTargetedBy(200)==nil)
assert(context.findMobTargeting('mages').id==100)
assert(arrayLookups==beforeSearch)
tracker.tick(env.windower,220,220,partyInfo)
assert(context.findMobTargeting('mages').id==100 and context.member==context.p2)
assert(context.findMemberTargetedBy(100)==context.p2)
tracker.reset()
assert(context.findMobTargeting('mages')==nil and context.mob==nil and context.member==nil)
assert(context.findMemberTargetedBy(100)==nil)
print('PASS: attack target finders, selectors and IDs, context resets, distance, retained observations and claim checks')
