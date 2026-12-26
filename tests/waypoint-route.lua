local Route=require('./lib/waypoint-route')
local function point(x,y,options)
    options=options or {};options.x=x;options.y=y;return options
end
local bounce=Route.new({mode='bounce',points={point(0,0),point(10,0),point(20,0)}},{x=19,y=0},5)
assert(bounce.index==3 and bounce:point().x==20)
local turn=bounce:advance(6)
assert(bounce.index==2 and bounce.step==-1 and turn.reversed and turn.stop and turn.pause==0.35)
local middle=bounce:advance(7)
assert(bounce.index==1 and not middle.reversed and not middle.stop)
turn=bounce:advance(8)
assert(bounce.index==2 and bounce.step==1 and turn.reversed and turn.stop)
local resumedBounce=Route.new({mode='bounce',points={point(0,0),point(10,0),point(20,0)}},
    {x=20,y=0},20,{index=2,step=-1})
assert(resumedBounce.index==2 and resumedBounce.step==-1 and resumedBounce:point().x==10)

local cycle=Route.new({mode='cycle',corner_radius=2,tolerance=0.5,turn_pause=0.7,
    points={point(0,0),point(10,0,{corner_radius=3,pause=1,duration=4}),point(20,0)}},{x=1,y=0},10)
assert(cycle.index==1 and cycle:threshold(0.33)==2)
local transition=cycle:advance(11)
assert(cycle.index==2 and not transition.stop)
assert(cycle:threshold(0.33)==3 and not cycle:timedOut(14.9) and cycle:timedOut(15))
transition=cycle:advance(16)
assert(cycle.index==3 and transition.stop and transition.pause==1 and not transition.reversed)
cycle:advance(17);assert(cycle.index==1)
local resumedCycle=Route.new({mode='cycle',points={point(0,0),point(10,0),point(0,0)}},
    {x=0,y=0},20,{index=3,step=-1})
assert(resumedCycle.index==3 and resumedCycle.step==1)
local snapshot=resumedCycle:snapshot()
assert(snapshot.index==3 and snapshot.step==1)

local exact=Route.new({points={point(0,0,{tolerance=0.1}),point(1,0)},corner_radius=0},{x=0,y=0},0)
assert(exact:threshold(0.33)==0.1)
local skipped=Route.new({mode='cycle',points={point(0,0),point(10,0,{disabled=true}),
    point(20,0,{disabled=false})}},{x=9,y=0},0)
assert(#skipped.points==2 and skipped:point().x==0)
assert(skipped:advance(1).point.x==20 and skipped:advance(2).point.x==0)
assert(Route.new({points={point(0,0,{disabled=true})}},nil,0)==nil)
for _,bad in ipairs({{}, {points={}}, {mode='bad',points={point(0,0)}},
    {points={{x='0',y=0}}}, {points={point(0,0)},corner_radius=-1},
    {points={point(0,0,{pause=-1})}}}) do
    assert(not pcall(Route.new,bad,{x=0,y=0},0))
end
print('PASS: nearest and resumed starts, cycle/bounce transitions, endpoint turns, radii, pauses, durations and validation')

local file=assert(io.open('lib/smart-move.lua'))
local source=file:read('*a')
file:close()
source=source:gsub("('[^'\r\n]*'):format",'(%1):format')
local me={x=1,y=0}
local player={status=0}
local stops=0
local env=setmetatable({
    V=function(value) return value end,
    require=function(name)
        if name=='resources' then return {zones={[1]={}}} end
        return require(name)
    end,
    windower={ffxi={
        get_info=function() return {zone=1} end,
        get_player=function() return player end,
        get_mob_by_target=function() return me end,
        follow=function() end,
        run=function(value) if value==false then stops=stops+1 end end,
    }},
    coroutine={schedule=function() end,sleep=function() end},
},{__index=_G})
local chunk=assert(loadstring(source))
setfenv(chunk,env)
local move=chunk()
move:setLogger()
local config={points={point(0,0),point(10,0),point(20,0)}}
move:waypointRoute(config,nil,'test')
local running=move.queue[1]
move.current,move.previousJob,move.queue=running,running,{}
running:advance(0,1,0.33)
assert(move.waypointProgress.test.index==2)

config.points={point(40,0),point(50,0),point(60,0)}
local oldStops=stops
local replacement=move:waypointRoute(config,nil,'test')
assert(move.cancel and stops==oldStops+1 and move.previousJob==nil)
assert(move.queue[1]:pos()[1]==40 and replacement~=running.jobId)
assert(move:waypointRoute(config,nil,'test')==replacement, 'Refresh the queued replacement during cancellation')

local queued=move.queue[1]
move.current,move.previousJob,move.cancel=queued,queued,false
queued:advance(0,2,0.33)
assert(move.waypointProgress.test.index==2)

file=assert(io.open('Gambit.lua'))
local addonSource=file:read('*a')
local reload=assert(addonSource:match('(function reloadSettings%(.-\nend)'))
file:close()
local function noop() end
env.smartMove=move
env.settings={actions={}}
env.loadSettings=function(_, bypassActions)
    assert(bypassActions, 'Exercise settings-only reload with the same action configuration')
    return env.settings
end
env.profiling={begin=noop,start=noop,stop=noop,finish=noop}
env.executionFactory={clear=noop}
env.inventory={}
env.logging_settings={}
env.globals={}
env.isDebugging=function() return false end
env.actionStateManager={needsRecompile=true}
chunk=assert(loadstring(reload))
setfenv(chunk,env)
chunk()
oldStops=stops
env.reloadSettings(nil,true)
assert(move.cancel and stops==oldStops+1 and move.previousJob==nil and #move.queue==0)
assert(next(move.waypointProgress)==nil and next(move.waypointProgressByConfig)==nil)
move.current,move.cancel=nil,false
me.x=41
move:waypointRoute(config,nil,'test')
assert(move.queue[1]:pos()[1]==40, 'Start from the nearest point after resetting, even for the same route')

local positionJob={mode='position'}
move.current,move.previousJob,move.queue=positionJob,positionJob,{positionJob}
move:resetWaypointRoutes()
assert(move.current==positionJob and move.previousJob==positionJob and move.queue[1]==positionJob and not move.cancel)
print('PASS: route replacement, reset of running and queued routes, and preservation of other movement')

file=assert(io.open('lib/action-context.lua'))
local waypointHandler=assert(file:read('*a'):match('(context%.isWaypointRunner = function.-context%.waypointRoute = function.-\n    end)'))
file:close()
local context={movementAvailable=function() return true end,vars={},scopes={}}
env.context=context
chunk=assert(loadstring(waypointHandler))
setfenv(chunk,env)
chunk()

for _, scoped in ipairs({true,false}) do
    move.current,move.previousJob,move.queue=nil,nil,{}
    move:resetWaypointRoutes()
    local route={scoped=scoped,points={point(0,0),point(10,0),point(20,0)}}
    context.vars.waypoints_ex={active='resume',data={resume=route}}
    context.scopes.battle=1
    me.x=19
    local started,id=context.waypointRoute()
    assert(started)
    local job=move.queue[1]
    move.current,move.previousJob,move.queue=job,job,{}
    job:advance(0,1,0.33)
    assert(job.routePlan.step==-1 and job:pos()[1]==10)

    me.x=18
    move:cancelJob(id,true)
    move.current,move.cancel=nil,false
    assert(move:reschedule(id), 'Resume automatically after an item-style interruption')
    job=move.queue[1]
    assert(job:pos()[1]==10 and job.routePlan.step==-1)

    move.current,move.previousJob,move.queue=job,job,{}
    context.scopes.battle=2
    local refreshed,nextId=context.waypointRoute()
    assert(refreshed and (nextId~=job.jobId)==scoped)
    job=scoped and move.queue[1] or move.current
    assert(job:pos()[1]==(scoped and 20 or 10))
    assert(job.routePlan.step==(scoped and 1 or -1))
end
print('PASS: temporary pauses preserve route progress, and a battle scope change resets scoped routes only')

move.current,move.previousJob,move.queue,move.cancel=nil,nil,{},false
move:resetWaypointRoutes()
local unscoped={scoped=false,corner_radius=3,points={point(0,0),point(10,0),point(20,0)}}
context.vars.waypoints_ex={active='resume',data={resume=unscoped}}
context.scopes.battle=3
me.x=10
assert(context.waypointRoute())
local outbound=move.queue[1]
assert(outbound:pos()[1]==20)
move.current,move.previousJob,move.queue=outbound,outbound,{}
move:stop()
move.current,move.cancel=nil,false

-- Battle ended inside the endpoint's corner radius, but short of arrival.
me.x=18
context.scopes.battle=4
assert(context.waypointRoute())
local resumed=move.queue[1]
assert(resumed:pos()[1]==20 and resumed.routePlan.step==1)
assert(not resumed:advance(2,1,0.33), 'Keep moving toward the saved endpoint after battle')
assert(resumed:advance(0.25,2,0.33).reversed and resumed:pos()[1]==10)
assert(resumed.routePlan:threshold(0.33)==3, 'Restore normal cornering after reaching the saved point')
print('PASS: unscoped battle resume keeps the saved endpoint even inside its corner radius')

local timed={duration=5,points={point(0,0,{duration=0}),point(10,0),point(20,0,{duration=2})}}
local plan=Route.new(timed,{x=0,y=0},0)
assert(plan:point().duration==0 and not plan:timedOut(100))
plan:advance(0)
assert(plan:point().duration==5 and not plan:timedOut(4) and plan:timedOut(5))
plan:advance(5)
assert(plan:point().duration==2 and plan:timedOut(7))

move.current,move.previousJob,move.queue,move.cancel=nil,nil,{},false
move:resetWaypointRoutes()
local now=0
env.os={clock=function() return now end}
env.coroutine.sleep=coroutine.yield
context.vars.waypoints_ex={active='timed',data={timed=timed}}
me.x=0
local function request() assert(context.waypointRoute()) end
local action=coroutine.create(request)
assert(coroutine.resume(action))
local leg=move.queue[1]
assert(leg.blocking and leg:pos()[1]==10 and coroutine.status(action)=='suspended')
move.current,move.queue=leg,{}
now=1
assert(coroutine.resume(action) and coroutine.status(action)=='suspended')
local arrival=leg:advance(0,now,0.33)
assert(arrival.finish and arrival.stop and leg:pos()[1]==20)
assert(coroutine.resume(action) and coroutine.status(action)=='dead')
assert(#move.queue==0, 'Leave the next leg to a later action request')

move.current=nil
me.x=10
action=coroutine.create(request)
assert(coroutine.resume(action))
leg=move.queue[1]
assert(leg.blocking and leg:pos()[1]==20)
move.current,move.queue=leg,{}
now=3
assert(coroutine.resume(action) and coroutine.status(action)=='dead' and move.cancel)
print('PASS: route duration defaults, point overrides, per-leg action wait, arrival and timeout')

file=assert(io.open('lib/commands.lua'))
local commands=assert(file:read('*a'):match("(handlers%['actions'%] = function.-\nend)"))
file:close()
env.handlers={}
env.arrayIndexOfStrI=function(args, value)
    for i, arg in ipairs(args) do if arg==value then return i end end
end
env.text_red=tostring
env.writeMessage=noop
env.loadActions=function() return {},'replacement.json' end
env.recompileActions=noop
env.saveSettings=noop
chunk=assert(loadstring(commands))
setfenv(chunk,env)
chunk()

for _, cancel in ipairs({
    function() move:stop() end,
    function() env.reloadSettings(nil,true) end,
    function() env.handlers.actions({'-off'}) end,
    function() env.handlers.actions({'-load','replacement'}) end,
}) do
    move.current,move.queue,move.cancel=nil,{},false
    action=coroutine.create(request)
    assert(coroutine.resume(action) and coroutine.status(action)=='suspended')
    leg=move.queue[1]
    move.current,move.queue=leg,{}
    cancel()
    assert(move.cancel)
    assert(coroutine.resume(action) and coroutine.status(action)=='dead')
end
print('PASS: automation stop, settings reload, actions off and action-set load release a timed leg')

env.resetCurrentMob=noop
local loadedNamespace
env.loadSettings=function(_, bypassActions, namespace)
    assert(not bypassActions)
    loadedNamespace=namespace
    return env.settings
end
local nativeFollow
env.windower.ffxi.follow=function(index) nativeFollow=index end
for _, reloadActions in ipairs({
    function() env.reloadSettings(nil,false,'battle/cleave') end,
    function() env.handlers.actions({'-load','replacement'}) end,
}) do
    local follow={mode='follow',jobId=100,description='old follow'}
    move.current,move.previousJob,move.queue=follow,follow,{{mode='position',jobId=101}}
    move.cancel=false
    nativeFollow=7
    reloadActions()
    assert(move.cancel and not move.previousJob and #move.queue==0 and nativeFollow==-1)
end
assert(loadedNamespace=='battle/cleave')
print('PASS: namespace reload and named action load cancel active, queued, and resumable movement')

local eastHill={duration=10,points={
    point(121,596),point(118,543,{passthrough=true}),point(148,537),
}}
for _, reverse in ipairs({false,true}) do
    move.current,move.queue,move.cancel=nil,{},false
    move:resetWaypointRoutes()
    context.vars.waypoints_ex={active='east-hill',data={['east-hill']=eastHill}}
    local start=eastHill.points[reverse and 3 or 1]
    local destination=eastHill.points[reverse and 1 or 3]
    me.x,me.y=start.x,start.y
    now=0
    action=coroutine.create(request)
    assert(coroutine.resume(action) and coroutine.status(action)=='suspended')
    leg=move.queue[1]
    move.current,move.queue=leg,{}
    assert(leg:pos()[1]==118)
    now=9
    local turn=leg:advance(0,now,0.33)
    assert(not turn.stop and not turn.finish and leg:pos()[1]==destination.x)
    now=11
    assert(coroutine.resume(action) and coroutine.status(action)=='suspended',
        'The next timed leg has a fresh budget, with no action break')
    local arrival=leg:advance(0,now,0.33)
    assert(arrival.finish and arrival.stop)
    assert(coroutine.resume(action) and coroutine.status(action)=='dead')
end

move.current,move.queue,move.cancel=nil,{},false
move:resetWaypointRoutes()
local mixed={points={point(0,0),point(10,0,{duration=5,passthrough=true}),
    point(20,0,{duration=0,passthrough=true})}}
context.vars.waypoints_ex={active='mixed',data={mixed=mixed}}
me.x,me.y=0,0
action=coroutine.create(request)
assert(coroutine.resume(action) and coroutine.status(action)=='suspended')
leg=move.queue[1]
move.current,move.queue=leg,{}
assert(not leg:advance(0,now,0.33).finish and leg:pos()[1]==20)
assert(coroutine.resume(action) and coroutine.status(action)=='dead')
assert(not leg.blocking and leg:advance(0,now,0.33).finish,
    'An untimed passthrough flag has no effect at the boundary to a timed leg')
print('PASS: timed passthrough in both directions, fresh leg timeouts, and untimed boundaries')

local calls={}
local heading, lastTurn, stopped, runningHeading
env.directionality={
    facing=function() return false end,
    faceDirection=function(value) heading,lastTurn=value,now end,
    turnSettlingTime=function() return math.max(0,0.5-(now-lastTurn)) end,
}
env.windower.ffxi.run=function(value)
    stopped=value==false
    if stopped then stops=stops+1 else runningHeading=value end
end
context.record=function(value)
    if value=='Zulu' or value=='resume' then
        assert(stopped and now>=lastTurn+0.5)
        assert(math.abs(heading-(value=='resume' and math.pi or 0))<0.001
            or (value=='resume' and math.abs(heading+math.pi)<0.001))
    end
    if value=='through' then assert(not stopped and math.abs(runningHeading)<0.001) end
    calls[#calls+1]=value
end
local function departLeg(job)
    local thread=coroutine.create(function() return job:depart() end)
    local before=#calls
    local ok, result=coroutine.resume(thread)
    assert(ok,result)
    if coroutine.status(thread)=='suspended' then
        assert(result==0.5 and #calls==before and stopped)
        now=now+result
        ok,result=coroutine.resume(thread)
        assert(ok,result)
    end
    return result
end
local selectors=require('./lib/target-selectors')
context.runnerNames=function() return table.concat(selectors.orderedNames(context,'runners'), ',') end
env.windower.ffxi.get_party=function()
    return {party1_leader=1,p0={name='Zulu',mob={id=1}},p1={name='Alpha',mob={id=2}}}
end
env.windower.ffxi.get_player=function() return {id=1,name='Zulu',main_job='WAR'} end
env.globals.ipc_job_info={Alpha={main_job='WAR'}}
do
    local party,player=env.windower.ffxi.get_party(),env.windower.ffxi.get_player()
    local options={_current={}}
    context.vars.waypoints_ex=options
    context.me={is_party_leader=false}
    context.selfMatches=function(selector)
        return selector=='Alpha' or (type(selector)=='table' and selector[1]=='Alpha')
    end
    local function check(shared,override,runner,allowed,expected,routeRunner)
        options.leader_only,options._current.leader_only,options.runner=shared,override,runner
        options._current.runner=routeRunner
        assert(context.isWaypointRunner()==allowed)
        local scope=selectors.waypointScope(context,options,party,player,env.globals.ipc_job_info,options._current)
        assert(table.concat(scope.names,',')==expected,table.concat(scope.names,','))
    end
    check(true,false,nil,true,'Alpha,Zulu')
    check(false,true,nil,false,'Zulu')
    check(true,nil,nil,false,'Zulu')
    check(false,'true',nil,true,'Alpha,Zulu')
    check(true,true,'Alpha',true,'Alpha')
    check(false,false,{},false,'')
    check(true,true,'leader',true,'Alpha','Alpha')
    check(false,false,'Alpha',false,'Zulu','leader')
    check(true,true,nil,true,'Alpha,Zulu',{'Alpha','Zulu'})
    check(false,false,'Alpha',false,'',{})
    check(false,false,'Alpha',true,'Alpha')
    context.me.is_party_leader=true
    check(false,true,nil,true,'Zulu')
    context.me,context.selfMatches=nil,nil
    print('PASS: route runner and leader_only overrides, empty arrays and shared fallback')
end
local hooks={duration=10,points={
    point(0,0,{onenter="record('unexpected')",onleave="record(runnerNames())"}),
    point(10,0,{passthrough=true,onenter={"record('bend')","record('enter')"},onleave="record('through')"}),
    point(20,0,{onenter="record('arrive')",onleave="record('resume')"}),
}}
move.current,move.queue,move.cancel=nil,{},false
move:resetWaypointRoutes()
context.vars.waypoints_ex={active='hooks',data={hooks=hooks},runner='war.1',leader_only=false}
me.x,me.y=0,0
action=coroutine.create(request)
assert(coroutine.resume(action))
leg=move.queue[1]
move.current,move.queue=leg,{}
local settling=coroutine.create(function() return leg:depart() end)
local began,delay=coroutine.resume(settling)
assert(began and delay==0.5 and #calls==0)
move.cancel=true
now=now+delay
local resumed,departed=coroutine.resume(settling)
assert(resumed and not departed and #calls==0 and not leg.runningHook)
move.cancel=false
assert(departLeg(leg) and departLeg(leg))
assert(not leg:advance(0,now,0.33).finish)
me.x=10
local beforePassthrough=stops
assert(departLeg(leg) and leg:advance(0,now,0.33).finish)
assert(stops==beforePassthrough+1, 'only the next arrival hook stops movement')
assert(coroutine.resume(action) and coroutine.status(action)=='dead')
assert(table.concat(calls,',')=='Zulu,bend,enter,through,arrive')
assert(context.runnerNames()=='')
move:stop()
move.current,move.cancel=nil,false
me.x=20
action=coroutine.create(request)
assert(coroutine.resume(action))
leg=move.queue[1]
move.current,move.queue=leg,{}
assert(departLeg(leg) and departLeg(leg))
assert(table.concat(calls,',')=='Zulu,bend,enter,through,arrive,resume')
print('PASS: waypoint command hooks, timed stop, passthrough, and departure after interruption')

move.current,move.previousJob,move.queue,move.cancel=nil,nil,{},false
move:resetWaypointRoutes()
env.coroutine.sleep=noop
context._evaluateWaypointWhen=function(when)
    if when=='is_day' then return context.vars.day end
    error('disabled points must not evaluate when')
end
context.vars.day=true
local conditional={points={
    point(0,0,{when='is_day',onenter="record('unexpected')",onleave="record('unexpected')"}),
    point(10,0,{disabled=true,when='broken()'}),
    point(20,0,{when='is_day'}),
    point(30,0),
}}
me.x,me.y=1,0
assert(context.waypointRoute(conditional))
local dayJob=move.queue[1]
move.current,move.queue=dayJob,{}
assert(dayJob:pos()[1]==0)
context.vars.day=false
local ready,redirected=dayJob:depart()
assert(ready and redirected and dayJob:pos()[1]==30 and #calls==6)
context.vars.day=true
local turnBack=dayJob:advance(0,now,0.33)
assert(turnBack.reversed and dayJob:pos()[1]==20)
move.current,move.previousJob,move.queue,move.cancel=nil,nil,{},false
context.vars.day=false
local nightOnly={points={point(0,0,{when='is_day'})}}
assert(not context.waypointRoute(nightOnly) and #move.queue==0)
context.vars.day=true
assert(context.waypointRoute(nightOnly) and move.queue[1]:pos()[1]==0)
print('PASS: conditional points skip hooks, redirect in flight, and recover when conditions change')

move.current,move.previousJob,move.queue,move.cancel=nil,nil,{},false
move:resetWaypointRoutes()
local toggle={points={point(0,0),point(10,0),point(20,0)}}
me.x,me.y=9,0
env.coroutine.sleep=noop
assert(move:waypointRoute(toggle,nil,'toggle'))
local old=move.queue[1]
move.current,move.previousJob,move.queue=old,old,{}
toggle.points[2].disabled=true
assert(move:waypointRoute(toggle,nil,'toggle')~=old.jobId)
assert(move.cancel and move.queue[1]:pos()[1]==0)
local remaining=move.queue[1]
move.current,move.previousJob,move.cancel=remaining,remaining,false
toggle.points[1].disabled=true
toggle.points[3].disabled=true
assert(not move:waypointRoute(toggle,nil,'toggle'))
assert(move.cancel and #move.queue==0 and move.previousJob==nil)
print('PASS: disabling points replaces stale movement and all-disabled routes stop')

move.current,move.previousJob,move.queue,move.cancel=nil,nil,{},false
move:resetWaypointRoutes()
local arrivals={}
env.writeMessage=function(message) arrivals[#arrivals+1]=message end
env.text_gray=function(message) return '<gray>'..message end
env.text_cornsilk=function(message) return '<cornsilk>'..message end
me.x,me.y=2,0
assert(move:waypointRoute({verbose=true,points={point(1.5,0)}},nil,'verbose'))
local verboseRoute=move.queue[1]
verboseRoute:advance(2,now,0.33)
assert(#arrivals==0)
verboseRoute:advance(0,now,0.33)
verboseRoute:advance(0,now,0.33)
assert(#arrivals==1 and arrivals[1]=='<gray>[action] <cornsilk>Waypoint reached (1.5, 0)')
assert(move:waypointRoute({points={point(1.5,0)}},nil,'quiet'))
move.queue[1]:advance(0,now,0.33)
assert(#arrivals==1)
print('PASS: verbose arrivals use configured coordinates and log colors, once per arrival')

move:stop()
move.current,move.cancel=nil,false
me.x,me.y=0,0
local errors=require('./lib/action-errors')
local originalFail=errors.fail
local failureStage
errors.fail=function(_,stage) failureStage=stage end
local broken={points={point(0,0,{passthrough=true,onleave='record('}),point(10,0)}}
assert(context.waypointRoute(broken))
local brokenLeg=move.queue[1]
assert(not brokenLeg:depart() and failureStage=='compile onleave[1]')
assert(stopped and brokenLeg.legFinished and not brokenLeg.runningHook)

env.coroutine.sleep=coroutine.yield
brokenLeg.is_valid=function()
    env.windower.ffxi.run(0)
    coroutine.yield(0.5)
    error('movement failed after yielding')
end
local worker=coroutine.create(function() env.sm_coroutine(move) end)
local ok,delay=coroutine.resume(worker)
assert(ok and delay==0.5 and not stopped)
ok,delay=coroutine.resume(worker)
assert(ok and delay==0.25 and stopped and not move.current and failureStage=='movement')
local nextJobChecked=false
move.queue[1]={description='Next job',is_valid=function() nextJobChecked=true; return false end}
assert(coroutine.resume(worker) and nextJobChecked)
errors.fail=originalFail
print('PASS: malformed departure hooks stop running, and movement failures keep the worker available')

env.coroutine.sleep=noop
move:stop()
move.current,move.cancel=nil,false
me.x,me.y=0,0
local factory=require('./lib/execution-factory')
context.vars.waypoints_ex.vars={pull_mob='outer'}
context._evaluateWaypointWhen=function(when) return factory.execute(when,context) end
context.execute=function(code) return factory.execute(code,context) end
context.checkFilter=function(expected)
    assert(context.vars.waypoints_ex.vars.pull_mob==expected)
    assert(context.waypoint.vars==context.vars.waypoints_ex.vars)
end
context.pauseTest=coroutine.yield
context.updateFilter=function()
    local vars=context.vars.waypoints_ex.vars
    vars.pull_mob='private'
    vars.list[1]='changed'
    context.vars.shared_write=true
end
local scopedVars={vars={pull_mob='route',list={'original'}},points={
    point(0,0,{passthrough=true,with_vars={pull_mob=false},
        when='waypoint.vars.pull_mob == false',
        onleave={command_lua={"local before = waypoint.vars.pull_mob", "checkFilter(before)",
            "updateFilter()", "pauseTest()", "checkFilter('private')"},
            commands={"execute([[checkFilter('private')]])"}}}),
    point(10,0,{onenter={"checkFilter('route')","vars.waypoints_ex.vars.list[1] == 'original' or error('leaked list')"}}),
}}
assert(context.waypointRoute(scopedVars))
local scopedLeg=move.queue[1]
local departure=coroutine.create(function() return scopedLeg:depart() end)
assert(coroutine.resume(departure) and coroutine.status(departure)=='suspended')
assert(context.waypoint==nil and context.vars.waypoints_ex.vars.pull_mob=='outer' and context.vars.shared_write)
local departed,result=coroutine.resume(departure)
assert(departed and result and coroutine.status(departure)=='dead')
assert(scopedLeg:advance(0,now,0.33) and not scopedLeg.legFinished)
move:stop()
local replacement={points={point(0,0,{onleave="checkFilter('outer')",passthrough=true}),point(10,0)}}
assert(context.waypointRoute(replacement))
assert(move.queue[1]:depart())
assert(context.vars.waypoints_ex.vars.pull_mob=='outer')
print('PASS: route defaults and waypoint overrides apply in conditions and yielding hooks, with no cross-route leakage')

-- An oversized hook wait must not leave the movement or action worker blocked.
move:stop()
move.current,move.queue,move.cancel=nil,{},false
local wait=require('./lib/action-wait')
local record={}
context.hang=function()
    wait.register(record,'job_ability',1,1,now)
    coroutine.yield(90)
    error('expired hook resumed')
end
local timedHook={duration=25,hook_timeout=15,points={
    point(0,0),point(10,0,{onenter="hang()"})}}
env.coroutine.sleep=coroutine.yield
local requestHook=coroutine.create(function() assert(context.waypointRoute(timedHook)) end)
assert(coroutine.resume(requestHook))
local timedJob=assert(move.queue[1])
move.current,move.queue=timedJob,{}
local failure
errors.fail=function(_,_,_,reason) failure=reason end
local arrive=coroutine.create(function() return timedJob:advance(0,now,0.33) end)
local realClock=os.clock
os.clock=env.os.clock
local ok,seconds=coroutine.resume(arrive)
assert(ok and seconds==15 and timedJob.runningHook and wait.hasPending('job_ability'))
now=now+seconds
local finished,transition=coroutine.resume(arrive)
os.clock=realClock
errors.fail=originalFail
assert(finished and transition.finish and failure=='Waypoint hook timed out')
assert(record.abandoned and not wait.hasPending('job_ability'))
assert(not timedJob.runningHook and coroutine.resume(requestHook) and coroutine.status(requestHook)=='dead')
print('PASS: timed-out waypoint hook releases its pending action and both workers')
