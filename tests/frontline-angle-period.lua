local factory=require('./lib/execution-factory')
local alignment=require('./lib/alignment')
local file=assert(io.open('actions/lib/frontline-engagement.json'))
local doc=require('./lib/jsonlua').parse(file:read('*a'))
file:close()
local options=doc.vars['^frontline_engagement']
options.angle_period=10
options.angle='aside'
local target={id=42,x=0,y=0,heading=0}
local me={x=2,y=0}
local env={bt=target,scopes={battle=1,target=1},vars={frontline_engagement=options}}
env.canAlign=function()return true end
env.alignedAngle=function(mob,angle)
    return alignment.contains(alignment.parse(angle),alignment.bearing(mob,me))
end
env.setVar=function(path,value)
    options[path:match('[^.]+$')]=value
    return value
end
env.executeLua=function(code)return factory.executeLua(code,env)end
env.execute=function(code)return factory.execute(code,env)end
local check,move,distanceCheck
for _,rule in ipairs(doc.actions) do
    if type(rule.when)=='table' then
        for _,condition in ipairs(rule.when) do
            if condition:find('not frontline_angle_waiting',1,true) then distanceCheck=condition end
            if condition:find('reposition_angle',1,true) then
                assert(rule.scope=='target', 'A previous target must not delay alignment retries')
                check=condition;move=rule.commands
            end
        end
    end
end
local function tick(time)
    env.time=time
    assert(env.execute(check))
    return env.frontline_angle
end
local function attempt(success)
    env.alignWithRetry=function(_,angle)
        if success and angle then me.x=-me.x end
        return success
    end
    for _,command in ipairs(move) do env.execute(command) end
end
assert(not tick(0) and env.frontline_angle_waiting)
assert(not tick(5))
attempt(true) -- Radial correction during the wait.
assert(not options.arrived and options.angle_misalignment.since==0)
assert(not tick(9.9) and tick(10)=='aside')
attempt(true)
assert(options.arrived and env.alignedAngle(target,'aside'))
-- Target turns before the scheduler can observe the successful alignment.
target.heading=math.pi
assert(not tick(11) and not tick(20.9) and tick(21)=='aside')
attempt(false)
assert(tick(22)=='aside') -- Retry incomplete movement.
attempt(true)
assert(not options.angle_misalignment)
target.heading=0
env.alignedAngle=function()return false end
assert(not tick(23) and options.angle_misalignment)
env.canAlign=function()return false end
assert(not tick(34) and not env.frontline_angle_waiting and not options.angle_misalignment)
env.canAlign=function()return true end
assert(not tick(35))
target.id=43
env.scopes.target=2
assert(not tick(44) and options.angle_misalignment.since==44)
-- Switch away and back while another action takes priority.
env.scopes.target=4
assert(not tick(54) and options.angle_misalignment.since==54)
assert(not tick(63.9) and tick(64)=='aside')
-- A radius selected for the far side of a mob should not send us farther
-- away on this side while the angular correction is still pending.
options.angle='cover_front'
options.angle_period=2
options.coverage.distance={min=0.5,max=3.5,step=0.5}
target.center_distance=1.44
env.followDistance=function()return 3.4 end
assert(not tick(65) and env.frontline_angle_waiting)
assert(not env.execute(distanceCheck))
env.frontline_coverage_waiting=true
assert(tick(65.1)=='cover_front' and not env.frontline_angle_waiting)
env.canAlign=function()return false end
assert(not tick(65.2))
env.canAlign=function()return true end
env.frontline_coverage_waiting=false
assert(not tick(66) and env.frontline_angle_waiting)
target.center_distance=4.2
assert(env.execute(distanceCheck))
target.center_distance=1.44
assert(tick(68)=='cover_front' and env.execute(distanceCheck))
options.angle='cover_radial'
assert(not tick(68) and not env.execute(distanceCheck))
options.coverage.distance=nil
assert(env.execute(distanceCheck))
print('PASS: adaptive coverage waits to retreat while preserving inward and fixed-distance moves')
print('PASS: angular corrections reset immediately, preserving distance moves and unfinished retries')
