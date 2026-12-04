local file = assert(io.open('lib/smart-move.lua'))
local source = file:read('*a')
file:close()
source = source:gsub("('[^'\r\n]*'):format", '(%1):format')

local Vector = {}
Vector.__index = Vector
local function vec(point) return setmetatable(point, Vector) end
function Vector:add(other) return vec({self[1]+other[1], self[2]+other[2]}) end
function Vector:subtract(other) return vec({self[1]-other[1], self[2]-other[2]}) end
function Vector:scale(amount) return vec({self[1]*amount, self[2]*amount}) end
function Vector:length() return math.sqrt(self[1]^2 + self[2]^2) end

local player = {id=1, x=10, y=20, heading=0, valid_target=true}
local id, oldIndex, zone = 12345, 2, 100
local record = {id=id, index=oldIndex, name='Scout', zone=zone, x=40, y=60, heading=1, t=os.clock()}
globals = {ipc_positions={[tostring(id)]=record}}
local byIndex, byId = {}, {}
local clockOffset = 0
local function now() return os.clock() + clockOffset end
local positionEnv = setmetatable({os={clock=now}}, {__index=_G})
local entityPosition = setfenv(assert(loadfile('lib/entity-position.lua')), positionEnv)()
local nearbyMobs = {}
local env = setmetatable({
    V=vec,
    vector={from_radian=function(heading) return vec({math.cos(heading), -math.sin(heading)}) end},
    os={clock=now},
    require=function(name)
        if name == 'resources' then return {zones={[100]={}, [101]={}}} end
        if name == './lib/entity-position' then return entityPosition end
        return require(name)
    end,
    windower={ffxi={
        get_info=function() return {zone=zone} end,
        get_mob_by_target=function() return player end,
        get_mob_by_id=function(value) return byId[value] end,
        get_mob_by_index=function(value) return byIndex[value] end,
        get_mob_array=function() return nearbyMobs end,
        follow=function() end,
        run=function() end,
    }},
    coroutine={schedule=function() end, sleep=function() end},
}, {__index=_G})
local move = setfenv(assert(loadstring(source)), env)()
move:setLogger()

-- An IPC-only target can start at the inclusive 50-yalm horizontal boundary.
assert(move:followMob({id=id}, 0))
local job = move.queue[1]
assert(job:cycle() and job.ipcOnly and job.follow_id == id)
assert(job:pos()[1] == 40 and not job.mob.valid_target and record.valid_target == nil)
record.y = 60.01
assert(not job:cycle() and not move:followMob({id=id}, 0))
record.y = 60

-- A reused index must not take over. The same player can appear under a new index.
byIndex[oldIndex] = {id=999, index=oldIndex, valid_target=true, x=11, y=22, hpp=100}
assert(job:cycle() and job.ipcOnly and job.mob.id == id)
local live = {id=id, index=3, valid_target=false, x=12, y=22, heading=0, hpp=100, spawn_type=13}
byId[id], byIndex[3] = live, live
assert(job:cycle() and job.ipcOnly and live.x == 12 and not live.valid_target)
live.valid_target = true
assert(job:cycle() and not job.ipcOnly and job.follow_index == 3)
assert(job:pos()[1] == 40 and job.mob.heading == 1 and live.x == 12)

-- Native loss starts the old run-through immediately while IPC still reports the old zone.
record.x, record.y, record.heading, record.t = 20, 20, 0, now()
assert(job:cycle() and job:pos()[1]==20)
local lastSeen = now()
live.valid_target = false
assert(job:cycle() and job.waitingForIpc and job:pos()[1]==22)
assert(not move:followMob({id=id}, 0)) -- A new request cannot skip the grace period.

-- If the projected point is reached early, wait there until the grace period expires.
player.x = 22
clockOffset = 4.9
record.x, record.t = 25, now()
assert(now() - lastSeen < 5 and job:cycle() and job:pos()[1]==22)
clockOffset = 5.1
assert(job:cycle() and job.ipcOnly and job:pos()[1]==25)

-- Only same-zone, fresh IPC data can sustain an IPC-only follow after the grace period.
record.zone = 101
assert(not job:cycle() and not move:followMob({id=id}, 0))
record.zone = 100
record.t = now() - 11
assert(not job:cycle() and not move:followMob({id=id}, 0))

-- Windower can immediately take over again, and retains IPC coordinate preference when available.
live.valid_target = true
assert(job:cycle() and not job.ipcOnly and job:pos()[1]==12)
record.t = now()
assert(job:cycle() and job:pos()[1]==25)
live.valid_target = false
assert(job:cycle() and job:pos()[1]==27)
live.valid_target = true
assert(job:cycle() and not job.lost_mob_pos and job:pos()[1]==25)

-- Without an IPC record, legacy follow still projects two yalms along the last heading.
globals.ipc_positions[tostring(id)] = nil
assert(job:cycle() and job:pos()[1]==12)
live.valid_target = false
assert(job:cycle() and job:pos()[1]==14)
clockOffset = clockOffset + 5.1
assert(not job:cycle())

-- Preserve the teleporter safeguard for an old snapshot.
live.valid_target = true
record.t = now() - 4
globals.ipc_positions[tostring(id)] = record
assert(job:cycle())
nearbyMobs[1] = {name='Home Point #1', spawn_type=2, distance=1, valid_target=true}
live.valid_target = false
assert(job:cycle() and job.waitingForIpc and not job.lost_mob_pos and job:pos()[1]==22)

-- Loading a new zone does not carry over the old zone's grace period.
zone, record.zone, record.t = 101, 101, now()
assert(not job:cycle())
player.valid_target = false
assert(not move:followMob({id=id}, 0))
player.valid_target = true
assert(move:followMob({id=id}, 0))
job = move.queue[1]
assert(job:cycle() and job.ipcOnly and job:pos()[1]==25)
live.valid_target, live.hpp = true, 0
assert(not job:cycle() and not move:followMob({id=id}, 0))

print('PASS: original follow on recent native loss, five-second IPC fallback, fresh positions, and zone isolation')
