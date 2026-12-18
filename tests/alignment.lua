local alignment=dofile('lib/alignment.lua')
local function contains(value,angle) return alignment.contains(alignment.parse(value),angle) end
for name, angle in pairs({rear=180,face=0,front=0,facing=0}) do
    local spec=alignment.parse(' ' .. name:upper() .. ' ')
    assert(spec.exact==angle and spec.arcs==nil)
    local candidates=alignment.candidates(spec,45)
    assert(#candidates==1 and candidates[1]==angle)
end
assert(contains('backside',180) and not contains('backside',0))
assert(contains('frontside',350) and contains('330-30',0))
assert(contains('left',-90) and contains('right',90))
for name,center in pairs({lefter=-90,righter=90}) do
 assert(contains(name,center-5) and contains(name,center+5))
 assert(not contains(name,center-6) and not contains(name,center+6))
end
assert(contains('sider',-95) and contains('sider',95) and not contains('sider',0))
assert(contains('fore',350) and contains('fore',10) and not contains('fore',11))
assert(contains('aft',165) and contains('aft',195) and not contains('aft',196))
assert(contains('aside',80) and contains('aside',280) and not contains('aside',79) and not contains('aside',281))
assert(contains('side',90) and contains('side',270) and not contains('side',180))
assert(contains('180+/-30',150) and contains('150-210',210))
assert(contains(nil,234) and contains(180,180) and not contains(180,181))
assert(alignment.bearing({x=0,y=0,heading=0},{x=0,y=-10})==90)
assert(not pcall(alignment.parse,'nonsense'))
assert(not pcall(alignment.parse,'180+/-181'))
local c=alignment.candidates(alignment.parse('side'),0,90)
assert(c[1]==90 and #c==5)
for _,a in ipairs(c) do assert(contains('side',a)) end
c=alignment.candidates(alignment.parse('side'),-90)
assert(c[1]==-90 and c[2]==-120 and c[3]==-60)
c=alignment.candidates(alignment.parse(nil),10)
assert(c[1]==10 and c[2]==55 and c[3]==-35)
assert(alignment.candidates(alignment.parse('backside'),165,200)[1]==165)

local f=assert(io.open('lib/action-context.lua'));local source=f:read('*all');f:close()
local block=assert(source:match('(local function alignmentPositionMatches.-)    context%.align2 ='))
local context={action={},battleScope=1,movementAvailable=function() return true end}
local mob={id=1,x=0,y=0,heading=0,valid_target=true,hpp=100}
local me={x=1,y=0}
do
    local xy=assert(source:match('(context_makeXYDO = function.-)\nend'))
    local distance=assert(source:match('(context%.distanceBetween = function.-)context%.distanceInRange ='))
    local env=setmetatable({context=context,windower={ffxi={get_mob_by_target=function()return me end}}},{__index=_G})
    setfenv(assert(loadstring(xy..'\nend\n'..distance)),env)()
    local other={id=2,x=-3,y=4,z=100,model_size=2}
    assert(context.distanceBetween(mob,other)==5)
    assert(context.distanceBetween(other,{x=0,y=0})==5)
    assert(context.distanceBetween({x=1,y=2},{x=1,y=2})==0)
    assert(context.distanceBetween(nil,mob)==nil and context.distanceBetween(mob,{x=1})==nil)
    assert(context.distanceBetween({x='3',y=4},mob)==nil)
    assert(context.distanceTo(4,4)==5 and context.distanceTo(mob)==1)
end
local clock=0
local attempts={}
local mode='fallback'
local smart={tolerance=0.33,getJobInfo=function() return nil end}
function smart:findMobOffset(t,a,d)
    return {t.x+math.cos(t.heading+a)*d,t.y-math.sin(t.heading+a)*d}
end
context.move=function(pos)
    local x,y,duration=pos.x,pos.y,pos.duration
    attempts[#attempts+1]={x=x,y=y,duration=duration}
    attempts[#attempts].tolerance=pos.tolerance
    clock=clock+duration
    if mode=='cancel' then return nil,'cancelled' end
    if mode=='moving' then mob.x=mob.x+1;return nil,'timeout' end
    if mode=='progress' then me.x=me.x+(x-me.x)*0.25;me.y=me.y+(y-me.y)*0.25;return nil,'timeout' end
    if mode=='success' then me.x,me.y=x,y;return true end
    if mode=='fail' or #attempts==1 then return nil,'timeout' end
    me.x,me.y=x,y
    return true
end
context.postpone=function() end
local env=setmetatable({context=context,alignment=alignment,smartMove=smart,
    windower={ffxi={get_mob_by_target=function() return me end,get_mob_by_id=function() return mob end}},
    directionality={faceTarget=function() end},os={clock=function() return clock end}}, {__index=_G})
local chunk=assert(loadstring(block));setfenv(chunk,env);chunk()
me.x,me.y=-10,0.2
assert(context.aligned(mob,'rear',10) and context.aligned(mob,180,10))
me.y=0.5
assert(not context.aligned(mob,'rear',10))
me.x,me.y=10,0.2
for _,name in ipairs({'face','front','facing'}) do assert(context.aligned(mob,name,10)) end
me.x,me.y=1,0
assert(not context.align(mob,nil,10,3))
assert(#attempts==1 and attempts[1].duration==3 and clock==3)
clock=0
assert(context.align(mob,nil,10,3))
assert(#attempts==2 and context.aligned(mob,nil,10))
assert(clock<=3)
me.x,me.y=1,0;attempts={};mode='cancel'
assert(not context.align(mob,'backside',10,3) and #attempts==1)
local preferred=context.action._alignment.preferred
attempts={};context.align(mob,'backside',10,3)
assert(context.action._alignment.preferred==preferred)
mode='fail';attempts={};clock=0
assert(not context.align(mob,180,10,3) and #attempts==1)
mode='fallback';attempts={};clock=0
assert(not context.align(mob,'side',10,3) and #attempts==1)
clock=0
assert(context.align(mob,'side',10,3) and #attempts==2)
assert(context.aligned(mob,'side',10))
assert(not context.aligned(mob,'frontside',10))
me.x,me.y=-10.4,0
assert(not context.aligned(mob,'backside',10))
assert(context.aligned(mob,'backside',10,0.5))
mode='success';attempts={};clock=0;me.x,me.y=-12,0
assert(context.align(mob,'backside',10,3,false,0.5))
assert(#attempts==1 and attempts[1].tolerance==0.5 and math.abs(attempts[1].y)<0.0001)
mode='moving';attempts={};clock=0;me.x,me.y=1,0
assert(not context.align(mob,'backside',10,3,false,0.5) and #attempts==1)
print('PASS: angle parsing, signed geometry, arcs, fallback, budget, cancellation and stable preference')
mode='progress';attempts={};clock=0;me.x,me.y=1,0
local reached, progressReason=context.align(mob,'backside',10,1,false,0.5)
assert(not reached and progressReason=='progress' and #attempts==1)
assert(attempts[1].duration==1)
local destination=attempts[1]
attempts={};clock=0
context.align(mob,'backside',10,1,false,0.5)
assert(#attempts==1 and attempts[1].duration==1)
assert(attempts[1].x==destination.x and attempts[1].y==destination.y)
print('PASS: partial movement returns to scheduler without obstruction fallback')

local moveBlock=assert(source:match('(context%.move = function.-)\n    %-%-%-%-'))
local movement={movementAvailable=function() return true end}
local current, nextId, elapsed, gap, cancelCount, replace = nil,0,0,10,0,false
local movementSmart={}
function movementSmart:getJobInfo() return current end
function movementSmart:moveTo(x,y)
    nextId=nextId+1;current={jobId=nextId,mode='position',position={x,y}};return nextId
end
function movementSmart:cancelJob() current=nil;cancelCount=cancelCount+1 end
movement.distanceTo=function() return gap end
movement.checkPosition=function() return gap<1 end
local moveEnv=setmetatable({context=movement,smartMove=movementSmart,
    context_makeXYDO=function(pos) return pos end,
    windower={ffxi={get_mob_by_target=function() return {x=0,y=0} end}},
    os={clock=function() return elapsed end},
    coroutine={sleep=function(dt)
        elapsed=elapsed+dt
        if replace then current={jobId=-1};replace=false end
    end}}, {__index=_G})
chunk=assert(loadstring(moveBlock));setfenv(chunk,moveEnv);chunk()
local ok,reason=movement.move({x=10,y=0,duration=1})
assert(not ok and reason=='timeout' and elapsed==1 and cancelCount==1)
elapsed=0;replace=true;cancelCount=0
ok,reason=movement.move({x=10,y=0,duration=1})
assert(not ok and reason=='cancelled' and cancelCount==0)
gap=0.7;elapsed=0
assert(movement.move({x=10,y=0,duration=1})) -- Legacy arrival tolerance.
elapsed=0
ok,reason=movement.move({x=10,y=0,duration=1,tolerance=0.33})
assert(not ok and reason=='timeout') -- Flexible alignment needs tighter arrival.
gap=0.1
assert(movement.move({x=10,y=0,duration=1,tolerance=0.33}))
print('PASS: move timeout/cancellation reasons and optional alignment arrival tolerance')
for _, path in ipairs({'actions/lib/frontline-engagement.json', 'actions/lib/member-engagement.json'}) do
    local f=assert(io.open(path));local text=f:read('*a');f:close()
    local command=assert(text:match('"(alignWithRetry%([^\r\n"]+)"'))
    assert(loadstring('return ' .. command))
end
print('PASS: engagement command expressions compile with the scheduler return prefix')

-- Exercise distributed geometry through the actual context movement path.
local full=alignment.parse('side')
local plan={full=full,preferred=alignment.slice(full,1,2),count=2,key='roster-1'}
env.partyAlignment={plan=function(_,spec)if not spec.exact and not spec.free then return plan end end,
 accept=function(p,bearing,settledOutsidePreferred)
  if settledOutsidePreferred or not alignment.contains(p.preferred,bearing)then p.preferred=p.full;p.fallback=true end
 end}
env.require=function(name)if name=='./lib/party-alignment'then return env.partyAlignment end;return require(name)end
local options={distribute=true}
mob.x,mob.y,mob.heading=0,0,0
me.x,me.y=1,0;clock=0;attempts={};context.action={}
context.move=function(position)
 attempts[#attempts+1]=position;clock=clock+position.duration
 if position.y<0 then return nil,'timeout' end -- Entire left arc blocked.
 me.x,me.y=position.x,position.y;return true
end
local arrived,reason=context.align(mob,'side',10,3,false,0.33,options)
assert(not arrived and reason=='alternatives' and clock<=3)
for _,attempt in ipairs(attempts) do assert(attempt.y<0) end
for _=1,4 do
 if arrived then break end
 clock=0
 arrived=context.align(mob,'side',10,3,false,0.33,options)
 assert(clock<=3)
end
assert(arrived and #attempts>=4 and attempts[#attempts].y>0 and plan.fallback)
local attemptCount=#attempts
assert(context.aligned(mob,'side',10,0.33,options))
context.battleScope=context.battleScope+1
assert(context.align(mob,'side',10,3,false,0.33,options) and #attempts==attemptCount)
plan.preferred=alignment.slice(full,1,2);plan.fallback=false;plan.key='roster-2'
me.x,me.y=1,0;attempts={};clock=0;context.action={}
context.move=function(position)attempts[#attempts+1]=position;return nil,'cancelled'end
assert(not context.align(mob,'side',10,3,false,0.33,options) and #attempts==1)
print('PASS: distribution tries assigned arc then unobstructed arc, shares bounded budgets, remembers fallback and honors movement cancellation')
-- Movement may stop just outside a slice while within arrival tolerance.
-- Repeated checks must accept that same position instead of restarting movement.
me.x,me.y=10*math.cos(math.rad(59)),-10*math.sin(math.rad(59))
attempts={}
assert(context.aligned(mob,'side',10,0.33,options))
for i=1,5 do assert(context.align(mob,'side',10,3,false,0.33,options)) end
assert(#attempts==0,'arrival near a slice boundary must not restart movement')
me.x,me.y=10*math.cos(math.rad(57)),-10*math.sin(math.rad(57))
assert(not context.aligned(mob,'side',10,0.33,options))
print('PASS: distributed slice boundaries honor arrival tolerance without repeated corrections')
me.x,me.y=0,10
assert(context.aligned(mob,'side',10,0.33,options))
assert(context.align(mob,'side',10,3,false,0.33,options) and #attempts==0)
me.y=12;clock=0;context.action={}
context.move=function(position)
 attempts[#attempts+1]=position
 me.x,me.y=position.x,position.y
 return true
end
assert(context.align(mob,'side',10,3,false,0.33,options))
assert(#attempts==1 and attempts[1].y>0)
print('PASS: a slice on the opposite side preserves valid positioning and same-side distance corrections')

-- Stacked clients at the shared slice boundary should choose separate positions,
-- including after an initial distance-priority arrival before IPC synchronized.
me.id=10
local peer={id=11,x=0,y=0,valid_target=true}
context.pinfo={Peer={mob=peer}}
for _,angle in ipairs({'aft','aside'}) do
 local destinations={}
 full=alignment.parse(angle)
 for index=1,2 do
  plan={full=full,preferred=alignment.slice(full,index,2),count=2,key=angle,members={'Peer'}}
  me.x,me.y=-10,0
  peer.x,peer.y=me.x,me.y
  attempts={};clock=0;context.action={}
  local distancePriority={distribute=true,distance_priority=true,arrived=true}
  assert(not context.aligned(mob,angle,10,0.5,distancePriority))
  assert(context.align(mob,angle,10,3,false,0.5,distancePriority))
  assert(#attempts==1 and contains(angle,alignment.bearing(mob,me)))
  destinations[index]=me.y
  assert(context.aligned(mob,angle,10,0.5,distancePriority))
 end
 assert(destinations[1]*destinations[2]<0)
 assert(math.abs(destinations[1])<2 and math.abs(destinations[2])<2)
end
print('PASS: stacked party members spread within aft and aside while unstacked distance-priority alignment can hold')
