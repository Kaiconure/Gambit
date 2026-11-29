local f=assert(io.open('lib/directionality.lua'));local source=f:read('*a');f:close()
source=source:gsub("('[^'\r\n]*'):format",'(%1):format')
local directionEnv=setmetatable({}, {__index=_G})
local directionality=setfenv(assert(loadstring(source)),directionEnv)()
local facing=directionality.facing
local me={x=0,y=0,heading=0}
assert(facing(me,{x=5,y=0}))
assert(not facing(me,{x=-5,y=0}))
assert(not facing(me,{x=0,y=5}))
me.heading=-math.pi/2;assert(facing(me,{x=0,y=5},0))
me.heading=math.pi/2;assert(facing(me,{x=0,y=-5},0))
local function point(degrees)
 local r=degrees*math.pi/180;return {x=math.cos(r)*5,y=-math.sin(r)*5}
end
local function inBearing(angle, spec)
    return directionality.bearingInRange({x=0,y=0,heading=0},point(angle),
        directionality.parseBearingRange(spec))
end
assert(inBearing(340,'340-20') and inBearing(20,'340-20') and inBearing(0,'340-20'))
assert(not inBearing(20.1,'340-20') and not inBearing(339.9,'340-20'))
assert(inBearing(105,'180+/-75') and inBearing(255,'180+/-75') and not inBearing(104.9,'180+/-75'))
assert(inBearing(0,'340-320') and not inBearing(330,'340-320'))
assert(inBearing(90,'0-360') and inBearing(90,'180+/-180'))
assert(not inBearing(180,'180+/--1'))
me.heading=0
assert(facing(me,point(10)) and facing(me,point(-10)))
assert(not facing(me,point(10.01)) and not facing(me,point(-10.01)))
assert(facing(me,point(15),20) and facing(me,point(15),-20))
me.heading=179*math.pi/180
assert(facing(me,point(-179),2) and not facing(me,point(-179),1))
me.heading=4*math.pi;assert(facing(me,point(0),0))
assert(facing({mob=me},{mob=point(0)}))
assert(facing({x=10,y=20,heading=0},{x=11,y=20})) -- No IDs required.
assert(not facing(me,me) and not facing(nil,point(0)))
assert(not facing({heading=0},point(0)) and not facing(me,{heading=0}))
assert(not facing({x=0,y=0},point(0)))
assert(not facing(me,point(0),'10'))
assert(not facing(me,{x=math.huge,y=0}) and not facing(me,point(0),0/0))
-- Verify the action-context entry point forwards both entities and tolerance.
f=assert(io.open('lib/action-context.lua'));source=f:read('*a');f:close()
local block=assert(source:match('(context%.facing = function.-)\n    end'))..'\n    end'
local env=setmetatable({context={},directionality={facing=facing}},{__index=_G})
local chunk=assert(loadstring(block));setfenv(chunk,env);chunk()
assert(env.context.facing(me,point(0),0))
assert(not env.context.facing(me,point(20)))
-- A route hook can run long after the action context captured the player.
env.context.me={id=1,mob={id=1,x=0,y=0}}
local enemy={id=2,x=5,y=0,heading=math.pi}
env.windower={ffxi={
    get_mob_by_target=function(target)
        assert(target=='me'); return {id=1,x=10,y=0}
    end,
    get_mob_by_id=function(id)
        assert(id==2); return {id=2,x=5,y=0,heading=0}
    end,
}}
assert(env.context.facing(enemy,env.context.me,25))
assert(not env.context.facing(enemy,{x=0,y=0},25))
local faceCommands=assert(source:match('(local function stopForFacing%(%)%s.-context%.turn = function.-\n    end)'))
local stopped=false
env.reactions={blocksMovement=function() return false end}
env.smartMove={current={runningHook=true},
    cancelJob=function() error('A waypoint hook cannot wait for its own movement job') end}
env.windower.ffxi.run=function(value) stopped=value==false end
env.directionality.faceTarget=function(target) assert(stopped and target==enemy); return 0 end
chunk=assert(loadstring(faceCommands));setfenv(chunk,env);chunk()
assert(env.context.faceTarget(enemy))
local turned
env.windower.ffxi.turn=function(radians) turned=radians end
directionEnv.windower=env.windower
env.directionality=directionality
stopped=false
assert(env.context.turn(450) and stopped and turned==math.pi/2)
assert(env.context.turn(-90) and turned==-math.pi/2)
local cancelled=false
env.smartMove={getJobInfo=function() return {} end,cancelJob=function() cancelled=true end}
assert(env.context.turn(180) and cancelled and turned==math.pi)
env.reactions.blocksMovement=function() return true end
assert(not env.context.turn(0) and turned==math.pi)
env.reactions.blocksMovement=function() return false end
assert(not env.context.turn('90') and not env.context.turn(math.huge) and not env.context.turn(0/0))
assert(turned==math.pi)
print('PASS: generic facing, cardinal directions, angular boundaries/wraparound, context symbols, plain points and invalid inputs')
