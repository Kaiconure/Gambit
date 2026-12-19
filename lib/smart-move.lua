local function null_log() end
local function passthrough(...) return ... end

local smartMove = {
    started = false,
    latestJobId = 0,
    stopGeneration = 0,
    queue = { },
    previousJob = nil,
    current = nil,
    tolerance = 0.33,
    mob_positions = {},
    mob_positions_by_index = {},
    waypointProgress = {},
    waypointProgressByConfig = setmetatable({}, {__mode='k'}),
    h_offset = 0,
    getMobById = windower.ffxi.get_mob_by_id,
    getMobByIndex = windower.ffxi.get_mob_by_index,

    log = null_log,
    debug = null_log
}


local Modes = {
    position = 'position',
    route = 'route',
    follow = 'follow',
    backstab = 'backstab'
}

local FORWARD           = V({1, 0})             -- The vector representing the point on the unit circle at 0 radians
local TWO_PI            = math.pi * 2           -- 2pi
local PI_OVER_TWO       = math.pi * 0.5         -- pi / 2

local JITTER_ENABLED    = true                  -- Configure if jittering is allowed at all
local JITTER_ANGLE      = PI_OVER_TWO * 1.50    -- The angle we'll try to escape obstacles with. This is equiavlent to 135 degrees.
local MAX_JITTER        = 3                     -- The maximum duration we'll spend jittering around obstacles

local HEADING_TOLERANCE = TWO_PI * 0.0125   -- 1.25% of a unit circle, or 4.5 degrees

local resources = require('resources')
local entityPosition = require('./lib/entity-position')
local actionWait = require('./lib/action-wait')

local current_settings = {}
local followStyle

-- ======================================================================================
-- Helpers
-- ======================================================================================

-- Returns the average of the numeric values in an array.
local function arrayAverage(array)
    local total = 0
    local count = 0
    for i, val in ipairs(array) do
        total = total + val
        count = count + 1
    end

    if count > 0 then
        return total / count
    end

    return 0
end

-- Returns 1 or -1 randomly
local function randomSign()
    return (math.random(1, 2) == 1) and -1 or 1
end

-- Returns a random number between a and b
local function randomRange(a, b)
    -- If only one argument is provided, we'll set the range from 0 to the first argument
    if b == nil then
        b = a
        a = 0        
    end

    -- Properly order the inputs
    local min = math.min(a, b)
    local max = math.max(a, b)

    local range = max - min
    return (range * math.random()) + min
end

-- Return a unit angle [0, 2pi] equivalent to the one passed in
local function normalizeAngle(rad) 
    local width   = TWO_PI
    local offset  = rad

    return (offset - (math.floor(offset / width) * width))
end

-- Absolute distance between two radian angles
local function angularDistance(rad1, rad2)
    local delta = rad2 - rad1
    return math.abs(math.atan2(math.sin(delta), math.cos(delta)))
end

-- Determines the angle between vector and from. If from is ommitted,
-- the base forward vector <1, 0> is used.
local function vectorAngle(v, from)
    local len = v:length()
    if len == 0 then return 0 end

    v = v:normalize()

    -- If a from vector was provided, we'll try to normalize it. We will
    -- treat a zero-length from vector as if no vector was provided.
    if from then
        local fromLen = from:length()
        if fromLen == 0 then
            from = FORWARD
        else
            from = from:scale(1 / fromLen)
        end
    else
        from = FORWARD
    end

    local dot = vector.dot(from, v)
    local det = (from[1] * v[2]) - (from[2] * v[1])

    local result = -math.atan2(det, dot)
    
    --if tostring(result) == 'nan' then return 0 end

    return result
end

-- Determines if the two angles share a halfspace. Assumes that they are based on "to" vectors
-- to a fixed point from a variable start position.
local function sharesHalfspace(heading1, heading2)
    return angularDistance(heading1, heading2) <= PI_OVER_TWO
end

-- Gets a position vector from the specified coordinate (x,y)
local function coordVector(coord)
    if coord and type(coord.x) == 'number' and type(coord.y) == 'number' then
        return V({coord.x, coord.y})
    end

    return nil
end

-- Resolve a center distance once. An explicit multiplier replaces the legacy
-- player/target adjustment, even when the multiplier is zero.
local function resolveDistance(mob, distance, options, legacyMultiplier)
    local player = windower.ffxi.get_mob_by_target('me')
    local radiusMultiplier=options and options._radius_multiplier
    if type(radiusMultiplier)~='number' then radiusMultiplier=options and options.radius_multiplier end
    if type(radiusMultiplier) == 'number' then
        return distance + math.max(0, mob and mob.model_size or 0) * math.max(0, radiusMultiplier)
    end
    if not current_settings or not current_settings.useRawDistances then
        return distance + ((player and player.model_size or 0) + (mob and mob.model_size or 0)) * legacyMultiplier
    end
    return distance
end

-- Find the point at the given distance and angle offset from the mob.
local function findMobOffset(mob, angleOffset, distance, options)
    local player = windower.ffxi.get_mob_by_target('me')

    if not player then
        return V({0, 0})
    end
    
    local vPlayer = V({player.x, player.y})
    local vMob = V({mob.x, mob.y})

    distance = (type(distance) == 'number') and distance or 2

    if not mob.model_size then mob = windower.ffxi.get_mob_by_id(mob.id) or mob end
    distance = resolveDistance(mob, distance, options, 0.5)

    if type(angleOffset) == 'number' then
        -- When an angle offset was provided, we'll calculate that from the mob
        -- and scale it to the desired distance.
        local direction = mob.heading + angleOffset
        return vMob:add(vector.from_radian(direction):scale(distance))
    else
        -- Calculate the vector from the mob to me. This is the line we should take.
        -- Normalize it and scale by the travel distance, and added to the mob position
        -- that will give us the target location we're aiming for.
        local vOffset = vPlayer:subtract(vMob)
        local length = vOffset:length()
        if length > 0 then
            -- The following operation is the same as normalizing the vector and multiplying by the desired distance
            -- This was previously: 
            --    local vOffset = vPlayer:subtract(vMob):normalize():scale(distance)
            --
            vOffset = vOffset:scale(distance / length)
            return vMob:add(vOffset)
        end

        -- For zero-length vectors, just keep the player in their current spot
        return vPlayer
    end
end

-- Find the point at the given distance behind the specified mob
local function findMobRear(mob, distance)
    return findMobOffset(mob, math.pi, distance)
end

-- h_offset > 0: right, h_offset < 0: left (we pass the sign via angle)
local function findLateralOffset(mob, h_offset, options)
    if h_offset == 0 then
        return V({mob.x, mob.y})
    end
    local angle = (h_offset > 0) and (math.pi / 2) or (-math.pi / 2)
    return findMobOffset(mob, angle, math.abs(h_offset), options)
end

local teleporter_matches = {
    '^Home Point #%d+$',        -- Home points
    '^Ethereal Ingress #%d+$',  -- Eschan ingresses
    '^Survival Guide$',         -- Survival guides
    '^Waypoint$',               -- Adoulin Waypoints
    '^Dimensional Portal$',     -- Eschan entry points
    '^Veridical Conflux$',      -- Walk of Echoes
    '^Veridical Conflux #%d+$', -- Walk of Echoes (numbered)
    '^Affi$',                   -- Escha - Zi'tah NPC
    '^Dremi$',                  -- Escha - Ru'Aun NPC
    '^Shiftrix$',               -- Reisenjima NPC

    '^Urbiolaine$',             -- Unity (San d'Oria)
    '^Igsli$',                  -- Unity (Bastok)
    '^Teldro%-Kesdrodo$',       -- Unity (Windurst)
    '^Yonolala$',               -- Unity (Windurst)
    '^Nunaarl Bthtrogg$',       -- Unity (Adoulin)

    '^Horst$',      -- Abyssea
    '^Ernst$',      -- Abyssea
    '^Willis$',     -- Abyssea
    '^Ivan$',       -- Abyssea
    '^Vincent$',    -- Abyssea
    '^Cyril$',      -- Abyssea
    '^Kierron$',    -- Abyssea
}

local function isNearTeleporter(mobArray)
    mobArray = mobArray or windower.ffxi.get_mob_array()
    if type(mobArray) == 'table' then
        for id, mob in pairs(mobArray) do
            if
                mob.valid_target and
                mob.distance < 36 and
                (mob.spawn_type == 2 or mob.spawn_type == 34)
            then
                for i, pattern in ipairs(teleporter_matches) do
                    if mob.name:match(pattern) then
                        return true
                    end
                end
            end
        end
    end
end

-- ======================================================================================
-- Private interface
-- ======================================================================================

local function sm_movement_exp(self, job)
    if self.shutting_down then return end
    
    -- Unlock the target
    local player = windower.ffxi.get_player()
    if player.target_locked and not job.emergency then
        windower.send_command('input /lockon')
        coroutine.sleep(0.25)
    end

    if self.shutting_down or self.cancel or not self:canMove(job.owner) then return end

    local originalStatus = player.status

    -- Stop any prior movement
    windower.ffxi.follow(-1)
    windower.ffxi.run(false)

    local me = windower.ffxi.get_mob_by_target('me')
    if not me or not me.x or not me.y then return end
    
    local vme = coordVector(me)
    local vto = job:pos():subtract(vme) -- to = target - me
    local d = vto:length()              -- d = |vdirection|
    local hdg = vectorAngle(vto)        -- Heading to target

    local now = os.clock()
    local t0 = now
    local runtime = 0
    local iterationTime = 0

    local paused = false
    local continue = true

    local MAX_SPEEDS        = 20    -- Max number of speeds to track
    local MIN_AVERAGING     = 20    -- Minimum number of speeds for us to do the averaging check

    local speeds = {}
    local nextSpeed = 1

    local jittering = false
    local shouldJitter = false
    local jitterUntil = 0

    local iteration = function ()
        local sleepDuration = 0.25
        local wasJittering = jittering

        -- Update the 'me' mob
        me = windower.ffxi.get_mob_by_target('me')
        if not me or not me.x or not me.y then return end
        -- Named functions and follow actions can run on separate coroutines.
        if job.mode == Modes.follow and ((globals and globals.isSpellCasting) or actionWait.hasPending('spell')) then
            speeds={};nextSpeed=1;iterationTime=0
            jittering=false;shouldJitter=false;jitterUntil=0
            job.runHeading=nil
            vme=coordVector(me)
            windower.ffxi.run(false)
            return 0.15
        end
        if require('./lib/movement-afflictions').current(windower.ffxi) then
            job.immobilized=true
            speeds={};nextSpeed=1;iterationTime=0
            jittering=false;shouldJitter=false;jitterUntil=0
            windower.ffxi.run(false)
            return 0.15
        end
        if job.depart then
            local ready, ranHook = job:depart()
            if not ready then return end
            if ranHook then return 0.01 end -- Refresh position and heading before running.
        end
        
        -- Get the new vectors
        local vme2 = coordVector(me)
        local vto2 = job:pos():subtract(vme2)
        local d2 = vto2:length()
        local hdg2 = vectorAngle(vto2)

        -- Route jobs advance their destination without ending the movement job.
        -- Intermediate points remain continuous; reversals and explicit pauses
        -- stop long enough to turn before movement resumes.
        if job.advance then
            local passed=d2<1.0 and not sharesHalfspace(hdg,hdg2)
            local transition=job:advance(d2,now,self.tolerance,passed)
            if transition then
                vto2=job:pos():subtract(vme2)
                d2=vto2:length()
                hdg2=vectorAngle(vto2)
                speeds={};nextSpeed=1;iterationTime=0
                jittering=false;shouldJitter=false;jitterUntil=0
                job.runHeading=nil
                if transition.stop then
                    windower.ffxi.run(false)
                    if not transition.finish then directionality.faceDirection(hdg2) end
                    paused=false
                    local remaining=transition.pause
                    while remaining>0 and not self.shutting_down and not self.cancel and job:is_valid() do
                        local slice=math.min(remaining,0.1)
                        coroutine.sleep(slice)
                        remaining=remaining-slice
                    end
                    if transition.finish or self.shutting_down or self.cancel or not job:is_valid() then return end
                end
                if job.depart then
                    local ready, ranHook = job:depart()
                    if not ready then return end
                    if ranHook then
                        hdg=job.runHeading or hdg2
                        return 0.01
                    end
                end
                if transition.stop then
                    job.runHeading=hdg2
                    windower.ffxi.run(hdg2)
                end
            end
        end

        -- Calculate the distance traveled since the last iteration
        local delta = vme2:subtract(vme):length()
        local iterationSpeed = (iterationTime > 0 and (delta / iterationTime)) or nil

        -- Cancel jittering if we've reached the limit time
        if jittering and now >= jitterUntil then
            jittering = false
            jitterUntil = 0
        end

        -- Store the last MAX_SPEEDS speeds for averaging
        if not paused then
            if iterationSpeed ~= nil then
                speeds[nextSpeed] = iterationSpeed
                nextSpeed = nextSpeed + 1
                if nextSpeed > MAX_SPEEDS then
                    nextSpeed = 1
                end
            end

            if 
                JITTER_ENABLED and
                job.canJitter and
                originalStatus == 1 and -- Only allow jittering during battle???
                #speeds >= MIN_AVERAGING
            then
                local avg = arrayAverage(speeds)
                local minAvg = 1.5

                -- Increase the minimum averaging speed when mounted
                --if me.status == 85 or me.status == 5 then minAvg = 1 end

                if avg < minAvg and d2 > 3 then
                    if 
                        me.status == 1 -- Engaged
                    then
                        -- Jittering mid-battle can lead to undesired behavior. We'll only allow it
                        -- when one or more specific conditions is met.
                        local bt = windower.ffxi.get_mob_by_target('t') or windower.ffxi.get_mob_by_target('bt')
                        if 
                            bt == nil or            -- No battle target
                            bt.spawn_type ~= 16 or  -- Battle target is not a mob
                            not bt.valid_target or  -- Not a valid battle target
                            bt.hpp <= 0 or          -- Battle target is dead
                            bt.status ~= 1 or       -- The battle target mob is not engaged
                            bt.claim_id == 0        -- The battle target is not claimed
                        then
                            shouldJitter = true
                        end
                    else
                        shouldJitter = true
                    end
                end
            end
        end

        -- Reset jittering if requested
        if self.resettingJitter then
            speeds = {}
            nextSpeed = 1
            iterationTime = nil
            jittering = false
            jitterUntil = 0

            shouldJitter = false
            self.resettingJitter = false
        end

        -- Start jittering if necessary
        if shouldJitter then
            -- Reset speed averaging
            speeds = {}
            nextSpeed = 1

            shouldJitter = false
            jittering = true

            -- Pick a jittering exit angle that is 45 degrees off of the exact opposite angle to
            --  the target, either left or right. 
            --local degrees = (math.random() < 0.5) and 135.0 or 225.0
            local degrees = ((225 - 135) * math.random()) + 135
            local escapeAngle = hdg2 + (degrees * math.pi / 180.0)

            writeVerbose('Jittering at %.1f degrees from target':format(degrees))

            jitterUntil = now + 2 + (math.random() * 3.0)
            windower.ffxi.run(escapeAngle)
        end

        if paused then
            if d2 > (job.naturalFollow and job.followStyle.resume or 1.0) then
                -- Unpause if we've put some distance between us and the target
                paused = false
            end

            -- Travel follows retain their heading at rest. Alignment jobs still face the target.
            if not job.naturalFollow then windower.ffxi.turn(hdg2) end
        end
        
        if not paused then
            -- If we're within the desired distance, or if we passed right by the target but are still
            -- reasonably close, then we'll call ourselves done.
            local tolerance=job.routePlan and job.routePlan:arrivalTolerance(self.tolerance) or self.tolerance
            if 
                d2 < tolerance or
                (d2 < 1.0 and not sharesHalfspace(hdg, hdg2))
            then
                paused = true

                -- Reset the average speed tally
                speeds = {}
                nextSpeed = 1
                iterationTime = nil
                jittering = false
                jitterUntil = 0

                -- Stop moving; only alignment/combat jobs turn toward the target.
                windower.ffxi.run(false)
                job.runHeading=nil
                if not job.naturalFollow then windower.ffxi.turn(hdg2) end

                -- For jobs that allow auto-comletion, we will return now
                if job.autoComplete then
                    return
                end
            else
                if not jittering then
                    -- Use a shorter sleep as we get closer to the target
                    sleepDuration = d2 < 8 and 0.15 or sleepDuration
                    
                    if wasJittering then
                        -- Let's randomize the jitter recovery a little bit
                        windower.ffxi.run(hdg2 + randomSign() * math.pi / 4)
                        sleepDuration = sleepDuration * 3
                    else
                        -- Keep running toward the target
                        local heading=job.naturalFollow and followStyle.heading(job.runHeading,hdg2,d2) or hdg2
                        job.runHeading=heading
                        windower.ffxi.run(heading)
                    end
                end
            end
        end

        -- Save this iteration's data for use by the next iteration
        vme = vme2
        vto = vto2
        d = d2
        hdg = hdg2

        return sleepDuration
    end
    
    while
        continue and            -- Updated each iteration indicating whether the job should self-terminate
        not self.shutting_down and
        not self.cancel and     -- Updated by the main class for external termination of the job
        job:cycle()             -- Have the job update its state, returning true if it's still valid
    do
        local istart = os.clock()
        local result = iteration()

        -- The iteration returns the sleep time on success, or indicates completion on any other result
        if type(result) == 'number' and result > 0 then

            -- Sleep for the requested duration
            coroutine.sleep(result)

            -- Update clock-related things just before the next iteration begins
            now = os.clock()
            runtime = now - t0

            -- Stop if a duration limit was set and exceeded
            if job.max_duration and runtime >= job.max_duration then
                continue = false
            end
        else
            continue = false
        end

        -- Calculate the total iteration time
        iterationTime = os.clock() - istart
    end

    -- If there's a completion function, call it
    if self.shutting_down then return end
    if self.cancel or not self:canMove(job.owner) then
        if not (self.queue[1] and self.queue[1].emergency) then windower.ffxi.run(false) end
        return
    end
    if type(job.oncomplete) == 'function' then
        job:oncomplete()
    else
        -- If there's no completion handler, we'll just stop moving
        windower.ffxi.run(false)
    end
end

local sm_movement = sm_movement_exp

function sm_coroutine(self)
    local guard=require('./lib/action-errors')
    while not self.shutting_down do
        --self.cancel = false

        local job = self.queue[1]
        if #self.queue > 0 then
            -- For now we only allow one item, so we'll remove ALL jobs (there shouldn't really be multiples anyway)
            --table.remove(self.queue, 1)
            self.queue = {}
        end

        if job ~= nil then
            local operation={name=job.description,importedFrom=job.routeKey or 'smart movement'}
            local ok=guard.evaluate(operation,getfenv(1),function()
                if not self:canMove(job.owner) or not job:is_valid() or not Modes[job.mode] then return end
                self.current = job
                self.previousJob = job
                self.verbose('Dequeued: %s':format(job.description))
                sm_movement(self, job)
                self.verbose('Completed: %s':format(job.description))
            end,'movement',job.description)
            if not ok then
                job.runningHook=false
                if self.previousJob==job then self.previousJob=nil end
                windower.ffxi.follow(-1)
                windower.ffxi.run(false)
            end
        end

        self.cancel = false
        self.current = nil
        self.resettingJitter = false

        if not (self.queue[1] and self.queue[1].emergency) then coroutine.sleep(0.25) end
    end
end

-------------------------------------------------------------------------------
-- Create the basic job entry
local function sm_createBaseJob(self, mode, skipcancel, owner)
    if self.shutting_down or not self:canMove(owner) then return end
    local info = windower.ffxi.get_info()
    if type(info.zone) ~= 'number' or info.zone < 1 or resources.zones[info.zone] == nil then
        return nil
    end

    local stopGeneration = self.stopGeneration
    if not skipcancel then
        self:cancelJob(nil, false, owner)
    end
    -- A lifecycle stop can happen while this request is waiting for the worker.
    if self.shutting_down or self.stopGeneration ~= stopGeneration or not self:canMove(owner) then return end

    local jobId = self.latestJobId + 1
    
    self.latestJobId = jobId
    self.jobId = jobId

    local job = {
        jobId = jobId,
        time = os.clock(),
        description = 'Job #%d / %s':format(jobId, mode),
        mode = mode,
        zone = info.zone,
        canJitter = true
    }
    job.owner = owner

    -- By default, jobs will remain valid forever. This can be overridden by 
    -- the specific job type implementations.
    job.is_valid = function (self) return true end
    job.cycle = function (self) return self.is_valid() end

    job.oncomplete = function (self)
        windower.ffxi.run(false)
        if self.naturalFollow then return end
        coroutine.sleep(0.125)

        if smartMove.shutting_down or smartMove.cancel or not smartMove:canMove(self.owner) then return end

        if self:is_valid() then
            local player = windower.ffxi.get_player()
            local me = windower.ffxi.get_mob_by_target('me')
            local mob = self.mob
            local point = self:pos()

            if mob and mob.valid_target then
                if self.autolock then
                    -- packets.inject(packets.new('incoming', 0x058, {
                    --     ['Player'] = me.id,
                    --     ['Target'] = mob.id,
                    --     ['Player Index'] = me.index,
                    -- }))
                    if not player.target_locked then
                        windower.send_command('input /lockon')
                    end
                    coroutine.sleep(0.125)
                end

                point = coordVector(mob)
            end

            if point then
                if me and me.x and me.y then
                    local vme = coordVector(me)
                    local vto = point:subtract(vme)

                    if vto:length() > 0 then
                        local heading = vectorAngle(vto)
                        
                        -- All of this is necessary because of some weirdness in the game actually honoring the
                        -- heading change request. TODO: Investigate why.
                        if smartMove.cancel or not smartMove:canMove(self.owner) then return end
                        windower.ffxi.turn(heading)
                        coroutine.sleep(0.125)

                        -- windower.ffxi.turn(heading)
                        -- coroutine.sleep(0.125)
                        -- windower.ffxi.turn(heading)
                        -- coroutine.sleep(0.125)                
                    end
                end
            end
        end
    end

    return job
end

-- ======================================================================================
-- Exposed interface
-- ======================================================================================

-- A token grants exclusive movement access until explicitly released. Immediate
-- execution controls yielding only; it never grants ownership privileges.
function smartMove:canMove(owner)
    if self.castPause and not owner then return false end
    return self.movementOwner==nil or self.movementOwner==owner
end
-- An ordinary cast can pause normal follow jobs, never a reaction owner.
function smartMove:pauseForCast(token)
    if self.shutting_down or self.castPause then return false end
    local job
    if not self.movementOwner then job=self:cancelJob(nil,true) end
    self.castPause=token
    return true,job
end
function smartMove:releaseCast(token)
    if self.castPause==token then self.castPause=nil end
end
function smartMove:acquireMovement(owner)
    assert(type(owner)=='table','Movement ownership requires a token')
    if self.shutting_down or not self:canMove(owner) then return false end
    if self.movementOwner==owner then return true end
    self:cancelJob(nil,true)
    self.previousJob=nil
    self.movementOwner=owner
    return true
end
function smartMove:releaseMovement(owner)
    if self.movementOwner==nil or self.movementOwner~=owner then return false end
    self:cancelJob(nil,true,owner)
    self.previousJob=nil
    self.movementOwner=nil
    return true
end
-- Lifecycle cleanup always wins over ownership, without resuming saved jobs.
function smartMove:stop()
    if self.onStop then self.onStop() end
    self.stopGeneration = self.stopGeneration + 1
    self:cancelJob(nil,true,self.movementOwner)
    self.movementOwner=nil
    self.previousJob=nil
    windower.ffxi.follow(-1)
    windower.ffxi.run(false)
end

-- Route progress survives movement interruptions within the same scope.
function smartMove:resetWaypointRoutes()
    for i = #self.queue, 1, -1 do
        if self.queue[i].mode == Modes.route then
            table.remove(self.queue, i)
        end
    end
    if self.previousJob and self.previousJob.mode == Modes.route then
        self.previousJob = nil
    end
    local current = self.current
    if current and current.mode == Modes.route and not self.cancel then
        self:cancelJob(current.jobId, true, current.owner)
    end
    self.waypointProgress = {}
    self.waypointProgressByConfig = setmetatable({}, {__mode='k'})
end

function smartMove:cancelTimedWaypoint()
    for i = #self.queue, 1, -1 do
        if self.queue[i].blocking then table.remove(self.queue, i) end
    end
    local current = self.current
    if current and current.blocking and not self.cancel then
        self:cancelJob(current.jobId, true, current.owner)
    end
end

-------------------------------------------------------------------------------
-- If there's a job running, this will cause its jitter tracker to reset.
-- The result will be termination of any in-progress jitter, or a reset
-- of any impending jitter operation.
function smartMove:resetJitter()
    -- TODO: Consider if we should have a pause/resume jitter operation?
    if self.current then
        self.resettingJitter = true
    end
end

-- Terminal, non-yielding cleanup: movement state outlives Lua coroutines.
function smartMove:shutdown()
    if self.onStop then self.onStop() end
    self.movementOwner = nil
    self.shutting_down = true
    self.cancel = true
    self.queue = {}
    self.previousJob = nil
    self.current = nil
    self:resetWaypointRoutes()
    windower.ffxi.follow(-1)
    windower.ffxi.run(false)
end

-------------------------------------------------------------------------------
-- Cancels a job. If no job id is provided, all jobs in the queue are cancelled.
function smartMove:cancelJob(jobId, immediate, owner)
    if self.shutting_down or not self:canMove(owner) then return end
    -- Pending jobs have not become current yet, but must not start after the
    -- reaction or reservation that requested them has been cancelled.
    for i=#self.queue,1,-1 do
        if jobId==nil or self.queue[i].jobId==jobId then
            if self.queue[i].emergency then windower.ffxi.run(false) end
            table.remove(self.queue,i)
        end
    end
    local job = self.current
    local canCancel = job and (
        (jobId == nil) or
        (job.jobId == jobId)
    )

    if canCancel then
        self.verbose('Cancelling: %s':format(job.description))
        self.cancel = true
        if immediate then windower.ffxi.run(false) end

        if not immediate then
            -- If we weren't asked for an immediate exit, we'll wait for the job
            -- to finish before returning. We'll give it a little bit of buffer time
            -- afterward as well.
            while 
                not self.shutting_down and (self.cancel or (jobId and self.current and self.current.jobId == jobId))
            do
                coroutine.sleep(0.125)
            end

            coroutine.sleep(0.25)
        end
    else
        -- If we were unable to cancel due to there being no job at all, we'll just
        -- go ahead and stop movement and follow. This is already handled by the
        -- job if one was running. And if a job other than the one we wanted to
        -- cancel was running, then we don't want to upend it.
        if not job then
            windower.ffxi.follow(-1)
            windower.ffxi.run(false)
            --coroutine.sleep(0.25)
        end
    end

    return job and job.jobId or nil
end


-------------------------------------------------------------------------------
-- Returns the job id of the new item on success, or 0 on failure
function smartMove:moveTo(x, y, immediate, owner, options)
    local job = sm_createBaseJob(self, Modes.position, immediate, owner)
    if not job then
        return
    end

    -- Cancel the current job
    self:cancelJob(nil, immediate, owner)
    if not self:canMove(owner) then return end

    -- Reschedule the job
    job.reschedule = function (self)
        return smartMove:moveTo(x, y, immediate, owner, options)
    end

    -- Fill in the new job details
    job.position = V({x, y})
    job.canJitter = not options or options.jitter ~= false
    job.emergency=owner and options and options.emergency

    -- Position is always based on the originally provided point
    job.pos = function (self) return self.position end

    -- Move to operations should complete when the target is reached
    job.autoComplete    = true

    -- Follow exactly to the point
    job.follow_distance = 0

    -- Update the job description
    job.description = job.description .. ' (%.1f, %.1f)':format(x, y)
    
    -- Enqueue the new job. For now we only allow one item.
    if not self:canMove(job.owner) then return end
    self.queue = { job }

    -- A waypoint hook or a sleeping worker may still own the previous
    -- coroutine. Start the escape now; the regular job takes over steering.
    if job.emergency then
        local me=windower.ffxi.get_mob_by_target('me')
        if me and me.x and me.y and (x~=me.x or y~=me.y) then
            windower.ffxi.follow(-1)
            windower.ffxi.run(-math.atan2(y-me.y,x-me.x))
        end
    end

    self.verbose('Requested: %s':format(job.description))

    -- Add a bit of sleep time to give the job a chance to pick up
    if not immediate then coroutine.sleep(0.25) end

    return job.jobId
end

-----------------------------------------------------------------------------------------
-- Traverse a configured point sequence as one continuous movement job. Repeated calls
-- with the same configuration refresh its scheduling state without restarting it.
function smartMove:waypointRoute(config, owner, routeKey, battleScope, waitForLeg, runHook, pointEnabled)
    if self.shutting_down or not self:canMove(owner) or type(config)~='table' then return end
    local routeScope=config.scoped==true and battleScope or nil
    local parts={config.mode or 'bounce',tostring(config.duration)}
    if type(config.points)=='table' then
        for _,point in ipairs(config.points) do
            parts[#parts+1]=tostring(point.x)..','..tostring(point.y)..','..tostring(point.duration)
                ..','..tostring(point.passthrough==true)..','..tostring(point.disabled==true)
        end
    end
    local routeSignature=table.concat(parts,';')
    local function awaitLeg(job)
        if waitForLeg and job.blocking then
            while job.blocking and not job.legFinished and not self.shutting_down and self:canMove(owner)
                and ((self.current==job and not self.cancel) or self.queue[1]==job) do
                local now=os.clock()
                if not job.runningHook and job.routePlan:timedOut(now) then
                    self:cancelJob(job.jobId,true,owner)
                    break
                end
                job.refreshed=now
                coroutine.sleep(0.1)
            end
        end
        return job.jobId
    end
    local function refresh(job)
        if job and job.mode==Modes.route and job.routeConfig==config
            and job.routeKey==routeKey and job.routeSignature==routeSignature
            and job.routeScope==routeScope and job.owner==owner then
            job.refreshed=os.clock()
            job.runHook=runHook or job.runHook
            job.routePlan.pointEnabled=pointEnabled or job.routePlan.pointEnabled
            return job
        end
    end
    local existing=not self.cancel and refresh(self.current)
    if existing then return awaitLeg(existing) end
    for _,queued in ipairs(self.queue) do
        existing=refresh(queued)
        if existing then return awaitLeg(existing) end
    end
    local me=windower.ffxi.get_mob_by_target('me')
    if not me or type(me.x)~='number' or type(me.y)~='number' then return end
    local progressStore=routeKey and self.waypointProgress or self.waypointProgressByConfig
    local progressKey=routeKey or config
    local info=windower.ffxi.get_info()
    local progress=progressStore[progressKey]
    if progress and (progress.zone~=(info and info.zone) or progress.signature~=routeSignature
        or progress.scope~=routeScope) then
        progressStore[progressKey]=nil
        progress=nil
    end
    local now=os.clock()
    local plan=require('./lib/waypoint-route').new(config,me,now,progress,pointEnabled)
    if not plan then
        progressStore[progressKey]=nil
        local function sameRoute(job)
            return job and job.mode==Modes.route and job.owner==owner
                and (job.routeConfig==config or (routeKey and job.routeKey==routeKey))
        end
        for index=#self.queue,1,-1 do
            if sameRoute(self.queue[index]) then table.remove(self.queue,index) end
        end
        if sameRoute(self.previousJob) then self.previousJob=nil end
        if sameRoute(self.current) and not self.cancel then
            self:cancelJob(self.current.jobId,true,owner)
        end
        return
    end
    local pendingLeave=progress and progress.pendingLeave
    local function saveProgress()
        local snapshot=plan:snapshot()
        snapshot.zone=info and info.zone
        snapshot.signature=routeSignature
        snapshot.scope=routeScope
        snapshot.pendingLeave=pendingLeave
        progressStore[progressKey]=snapshot
    end
    local initial=plan:point()
    local initialDistance=math.sqrt((me.x-initial.x)^2+(me.y-initial.y)^2)
    if not plan.resuming and #plan.points>1 and initialDistance<=plan:threshold(self.tolerance) then
        local initialIndex=plan.index
        if plan:advance(now) then pendingLeave=initialIndex end
    elseif #plan.points==1 and initialDistance>plan:threshold(self.tolerance) then
        pendingLeave=nil
    end
    local job=sm_createBaseJob(self,Modes.route,true,owner)
    if not job then return end
    job.routeConfig=config
    job.routeKey=routeKey
    job.routeSignature=routeSignature
    job.routeScope=routeScope
    job.routePlan=plan
    job.runHook=runHook
    job.blocking=plan:point().duration>0
    job.refreshed=os.clock()
    job.heartbeat=config.heartbeat~=nil and tonumber(config.heartbeat) or nil
    assert(job.heartbeat==nil or (job.heartbeat>=0.5 and job.heartbeat<math.huge),
        'Waypoint route heartbeat must be at least 0.5 seconds')
    job.autoComplete=false
    job.oncomplete=nil
    job.follow_distance=0
    job.canJitter=config.jitter~=false
    job.pos=function(self)
        local point=self.routePlan:point()
        return V({point.x,point.y})
    end
    job.is_valid=function(self)
        local info=windower.ffxi.get_info()
        local now=os.clock()
        return info and info.zone==self.zone and
            (self.runningHook or self.legFinished or not self.routePlan:timedOut(now))
    end
    job.cycle=function(self) return self:is_valid() end
    local function hasHook(job, point, phase)
        local commands=point[phase]
        return job.runHook and commands and (type(commands)~='table' or next(commands)~=nil)
    end
    local function executeHook(job, point, phase)
        job.runningHook=true
        local completed=job.runHook(point,phase)
        job.runningHook=false
        plan.started=os.clock()
        if completed==false then
            job.legFinished=true
            windower.ffxi.run(false)
            return false
        end
        return true
    end
    local function canDepart(job)
        return not self.shutting_down and not self.cancel and self:canMove(owner) and job:is_valid()
    end
    job.depart=function(job)
        if not canDepart(job) then return false end
        local redirected=false
        if not plan:isEnabled(plan.index) then
            if not plan:advance(os.clock()) then return false end
            job.blocking=plan:point().duration>0
            saveProgress()
            redirected=true
        end
        if not pendingLeave or pendingLeave==plan.index then return true,redirected end
        local point=plan.points[pendingLeave]
        local runLeave=hasHook(job,point,'onleave') and plan:isEnabled(pendingLeave)
        if runLeave then
            local me=windower.ffxi.get_mob_by_target('me')
            if not me or not me.x or not me.y then return false end
            local nextPoint=plan:point()
            local dx,dy=nextPoint.x-me.x,nextPoint.y-me.y
            if point.passthrough and (dx~=0 or dy~=0) then
                job.runHeading=-math.atan2(dy,dx)
                windower.ffxi.run(job.runHeading)
            else
                windower.ffxi.run(false)
            end
            if not point.passthrough and (dx~=0 or dy~=0) then
                -- Settling belongs to the hook, so it cannot consume the next leg's time.
                job.runningHook=true
                if not directionality.facing(me,nextPoint,5) then
                    directionality.faceDirection(-math.atan2(dy,dx))
                end
                local settle=directionality.turnSettlingTime()
                if settle>0 then coroutine.sleep(settle) end
                local ready=canDepart(job)
                job.runningHook=false
                if not ready then return false end
            end
        end
        pendingLeave=nil
        saveProgress()
        if not runLeave then return true,redirected end
        if not executeHook(job,point,'onleave') then return false end
        return canDepart(job),true
    end
    job.advance=function(self,distance,now,defaultTolerance,passed)
        local fresh=self.heartbeat==nil or now-self.refreshed<=self.heartbeat
        if fresh and (distance<=self.routePlan:threshold(defaultTolerance) or passed) then
            local point=self.routePlan:point()
            local passthrough=self.blocking and point.passthrough
            local previousArrival=pendingLeave
            pendingLeave=plan.index
            local transition=self.routePlan:advance(now)
            saveProgress()
            if transition or not previousArrival then
                if config.verbose==true then
                    local message=('Waypoint reached (%s, %s)'):format(point.x,point.y)
                    writeMessage(('%s %s'):format(text_gray('[action]'),text_cornsilk(message)))
                end
                if hasHook(self,point,'onenter') then
                    windower.ffxi.run(false)
                    if not executeHook(self,point,'onenter') then
                        return {pause=0,finish=true,stop=true}
                    end
                end
            end
            local nextTimed=self.routePlan:point().duration>0
            if passthrough and transition then
                self.blocking=nextTimed
            elseif self.blocking or nextTimed then
                self.legFinished=true
                transition=transition or {pause=0}
                transition.finish=true
                transition.stop=true
            end
            return transition
        end
    end
    job.reschedule=function()
        if job.blocking or job.legFinished then return end
        local player=windower.ffxi.get_player()
        if player and player.status==1 and config.allow_engaged~=true then
            self.verbose('Not rescheduling waypoint route while engaged')
            return
        end
        return smartMove:waypointRoute(config,owner,routeKey,battleScope,false,job.runHook,plan.pointEnabled)
    end
    job.description=job.description..' ('..#plan.points..' points / '..plan.mode..')'
    if not self:canMove(job.owner) then return end
    -- Stop the old job and publish its replacement before yielding to the worker.
    self:cancelJob(nil,true,owner)
    if self.previousJob and self.previousJob.mode==Modes.route then
        self.previousJob=nil
    end
    saveProgress()
    self.queue={job}
    self.verbose('Requested: %s':format(job.description))
    if not waitForLeg or not job.blocking then coroutine.sleep(0.25) end
    return awaitLeg(job)
end

-----------------------------------------------------------------------------------------
-- Find the location that is offsetDistance from the specified mob, and an offset
-- of offsetAngle radians from its forward direction. An offset of 0 will be
-- directly in front of the mob; an offset of PI will be directly behind the
-- mob; and so on.
function smartMove:findMobOffset(mob, offsetAngle, offsetDistance, options)
    return findMobOffset(mob, offsetAngle, offsetDistance, options)
end

-----------------------------------------------------------------------------------------
-- Determines if the player is at the location represented by the specified
-- offset angle and distance relative to the mob.
function smartMove:atMobOffset(mob, offsetAngle, offsetDistance)
    local target = self:findMobOffset(mob, offsetAngle, offsetDistance)
    local me = windower.ffxi.get_mob_by_target('me')

    -- Cannot proceed if our own target is invalid
    if not me or not me.x or not me.y then return end

    return target:subtract(V({me.x, me.y})):length() <= self.tolerance
end

-----------------------------------------------------------------------------------------
-- Check if we're at the mob's rear
function smartMove:atMobRear(index)
    local mob = smartMove.getMobByIndex(index or 0)--windower.ffxi.get_mob_by_index(index or 0)
    if mob == nil or not mob.valid_target then
        return false
    end

    local target = findMobRear(mob, 2)
    local me = windower.ffxi.get_mob_by_target('me')

    -- Cannot proceed if our own target is invalid
    if not me or not me.x or not me.y then return end

    return target:subtract(V({me.x, me.y})):length() <= self.tolerance
end

-----------------------------------------------------------------------------------------
-- Move behind the mob, taking at most a given number of seconds. Use atMobRear to
-- determine if the movement completed successfully.
function smartMove:moveBehindMob(mob, maxDuration, owner)
    return self:moveBehindIndex(mob and mob.index or 0, maxDuration, owner)
end

-----------------------------------------------------------------------------------------
-- Move behind the mob with the given index, taking at most a given number of seconds.
-- Use atMobRear to determine if the movement completed successfully.
function smartMove:moveBehindIndex(follow_index, maxDuration, owner)
    if not self:canMove(owner) then return end
    -- Validate the target
    local mob = smartMove.getMobByIndex(follow_index)--windower.ffxi.get_mob_by_index(follow_index)
    if mob == nil or not mob.valid_target then
        return
    end

    -- Create and validate the basic job parameters
    local job = sm_createBaseJob(self, Modes.backstab, false, owner)
    if not job then
        return
    end

    job.follow_index = follow_index -- Store the follow index
    job.mob = mob                   -- Store the target mob
    job.autoComplete = true         -- We want this job to stop once we get into position
    job.follow_distance = 2         -- How far behind the mob to get
    job.max_duration = 
        tonumber(maxDuration) or 5  -- The most time we'll spend waiting to get into position
    job.canJitter = false           -- Don't allow jittering
    job.autolock = true             -- Force target lock once in position (only if the target is valid)

    -- Reschedule the job
    job.reschedule = function (self)
        return smartMove:moveBehindIndex(follow_index, maxDuration, owner)
    end

    -- Determine if the job is still valid
    job.is_valid = function(self)
        local valid = self.mob and self.mob.valid_target and self.mob.hpp > 0
        return valid
    end

    -- Cycling involves syncing up with the current state of our target mob
    job.cycle = function(self)
        self.mob = smartMove.getMobByIndex(self.follow_index)--windower.ffxi.get_mob_by_index(self.follow_index)
        return self:is_valid()
    end

    -- Positioning is based on the mob and any offsets
    job.pos = function (self)
        return findMobRear(self.mob, self.follow_distance)
        -- -- If we're doing a follow distance, we'll need to run the position calculation
        -- local player = windower.ffxi.get_mob_by_target('me')
        -- local vPlayer = V({player.x, player.y})
        
        -- local rearDirection = self.mob.heading + math.pi

        -- local vMob = V({self.mob.x, self.mob.y})
        -- local vTarget = vMob:add(vector.from_radian(rearDirection):scale(job.follow_distance))

        -- return vTarget
    end

    job.description = job.description .. ' %d (%03X)':format(follow_index, follow_index)
    
    -- Enqueue the new job. For now we only allow one item.
    if not self:canMove(job.owner) then return end
    self.queue = { job }

    self.verbose('Requested: %s':format(job.description))

    -- Add a bit of sleep time to give the job a chance to pick up
    coroutine.sleep(0.25)

    return job.jobId
end

function smartMove:followMob(mob, distance, options, owner)
    if mob then
        return self:followIndex(mob.index, distance, options, owner, mob.id)
    end
end

function smartMove:followDistance(mob, distance, options)
    distance = math.max(tonumber(distance) or 0, 0)
    if distance == 0 then
        return 0
    end

    return resolveDistance(mob, distance, options, 0.75)
end

local FOLLOW_LOSS_GRACE = 5
local followVisibilityZone
local lastValidFollowTargets = {}

local function recentlyValidFollowTarget(id)
    local seenAt = lastValidFollowTargets[id]
    return seenAt and os.clock() - seenAt < FOLLOW_LOSS_GRACE
end

local function getFollowTarget(index, id, player, zone)
    if not player or not player.valid_target or not coordVector(player) then return end
    if followVisibilityZone ~= zone then
        followVisibilityZone = zone
        lastValidFollowTargets = {}
    end
    local mob = index and smartMove.getMobByIndex(index, true)
    if id and (not mob or mob.id ~= id or not mob.valid_target) and smartMove.getMobById then
        mob = smartMove.getMobById(id, true) or mob
    end
    if mob and id and mob.id ~= id then mob = nil end
    id = id or (mob and mob.id)
    if id and id == player.id then return end

    local live = mob and mob.valid_target and mob
    if live and id then lastValidFollowTargets[id] = os.clock() end
    if live and live.hpp and live.hpp <= 0 then return nil, false, true end
    local ipc = entityPosition.byId(id, zone)
    if ipc then
        local dx, dy = ipc.x - player.x, ipc.y - player.y
        local distance = dx * dx + dy * dy
        if distance <= 50 * 50 then
            -- Keep Windower's targetability on the follow snapshot.
            local target = {id=id, name=ipc.name, spawn_type=1}
            for key, value in pairs(mob or {}) do target[key] = value end
            target.index = live and live.index or ipc.index
            target.model_size = target.model_size or 0
            target.x, target.y, target.z = ipc.x, ipc.y, ipc.z or target.z
            target.heading = ipc.heading or target.heading
            target.distance = distance
            target.last_updated = ipc.t
            return target, not live
        end
    end
    if live and coordVector(live) then return live, false end
end

function smartMove:followIndex(follow_index, distance, options, owner, follow_id)
    if not self:canMove(owner) then return end
    local _me = windower.ffxi.get_mob_by_target('me')
    local zone = windower.ffxi.get_info().zone
    local mob, ipcOnly = getFollowTarget(follow_index, follow_id, _me, zone)
    if not mob or (ipcOnly and recentlyValidFollowTarget(mob.id)) then return end

    -- Create and validate the basic job parameters
    local job = sm_createBaseJob(self, Modes.follow, false, owner)
    if not job or job.zone ~= zone then
        return
    end

    -- Fill in the new job details
    
    job.follow_index = mob.index or follow_index
    job.follow_id = mob.id
    job.mob = mob                   -- Store the target mob
    job.ipcOnly = ipcOnly
    job.autoComplete = false        -- Follow operations should not complete when we reach the target (keep following if it moves)
    job.follow_distance = self:followDistance(mob, distance, options)
    if mob.spawn_type==13 or mob.spawn_type==1 then
        followStyle=followStyle or require('./lib/follow-style')
        job.followStyle=followStyle.profile(_me.name or _me.id)
    end
    job.naturalFollow=job.followStyle~=nil and _me.status~=1
    local requestedDistance = distance
    local effectiveMultiplier=options and options._radius_multiplier
    if type(effectiveMultiplier)~='number' then effectiveMultiplier=options and options.radius_multiplier end
    local requestedOptions = options and {radius_multiplier=effectiveMultiplier} or nil
    job.requested_distance=requestedDistance
    job.requested_radius_multiplier=effectiveMultiplier

    --job.autolock = true             -- Automatically lock onto the target on completion

    job.lost_mob_time = nil
    job.lost_mob_pos = nil
    job.last_mob = mob

    -- Reschedule the job
    job.reschedule = function (self)
        return smartMove:followIndex(job.follow_index, requestedDistance, requestedOptions, owner, job.follow_id)
    end

    -- Determine if the job is still valid
    job.is_valid = function(self)
        return self.mob ~= nil or self.lost_mob_pos ~= nil or self.waitingForIpc
    end

    -- Cycling involves syncing up with the current state of our target mob
    job.cycle = function(self)
        local player=windower.ffxi.get_mob_by_target('me')
        local playerPosition = coordVector(player)
        if windower.ffxi.get_info().zone ~= zone or not playerPosition or not player.valid_target then
            self.mob, self.lost_mob_pos, self.waitingForIpc = nil, nil, nil
            return false
        end
        local wasIpcOnly = self.ipcOnly
        local mob, ipcOnly, dead = getFollowTarget(self.follow_index, self.follow_id, player, zone)
        self.waitingForIpc = ipcOnly and recentlyValidFollowTarget(self.follow_id)
        self.mob = not self.waitingForIpc and mob or nil
        if dead then
            self.lost_mob_pos = nil
            return false
        end
        if self.mob then
            self.ipcOnly = ipcOnly
            self.follow_index = self.mob.index or self.follow_index
            if wasIpcOnly ~= self.ipcOnly then
                self.follow_distance = smartMove:followDistance(self.mob, requestedDistance, requestedOptions)
            end
        end
        self.naturalFollow=self.followStyle and self.mob and (self.mob.spawn_type==13 or self.mob.spawn_type==1)
            and player and player.status~=1 or false

        if not self.mob then
            if self.lost_mob_time == nil then
                if 
                    self.last_mob and
                    (self.last_mob.spawn_type == 13 or self.last_mob.spawn_type == 1) and   -- 13 = Player in party/alliance, 1 = Player out of party/alliance
                    not wasIpcOnly and
                    self.last_mob.x and
                    self.last_mob.y and
                    self.last_mob.heading
                then
                    self.lost_mob_time = os.clock()

                    local vMob = V({self.last_mob.x, self.last_mob.y})
                    local vMobForward = vector.from_radian(self.last_mob.heading)

                    local delta_t = self.last_mob.last_updated and (os.clock() - self.last_mob.last_updated) or 0

                    -- Keep the old overshoot unless the last update was old and near a teleporter.
                    if delta_t <= 3 or not isNearTeleporter() then
                        self.lost_mob_pos = vMob:add(vMobForward:scale(2))
                    end
                end
            end
            if self.lost_mob_pos and (os.clock() >= self.lost_mob_time + FOLLOW_LOSS_GRACE
                or self.lost_mob_pos:subtract(playerPosition):length() <= 0.5) then
                self.lost_mob_pos = nil
            end
        else
            self.lost_mob_time = nil
            self.lost_mob_pos = nil
            self.last_mob = self.mob
        end

        return self:is_valid()
    end


    -- Positioning is based on the mob and any offsets
    job.pos = function (self)
        if requestedOptions and type(requestedOptions.radius_multiplier) == 'number' then
            self.follow_distance = smartMove:followDistance(self.mob, requestedDistance, requestedOptions)
        end
        if 
            self.lost_mob_pos
        then
            return self.lost_mob_pos
        end
        if self.waitingForIpc then
            return coordVector(windower.ffxi.get_mob_by_target('me'))
        end

        local player = windower.ffxi.get_mob_by_target('me')
        local vPlayer = coordVector(player)
        local vMob = coordVector(self.mob)
        if job.follow_distance <= 0 or not vPlayer or not vMob then return vMob end
        local separation = vMob:subtract(vPlayer):length()
        local closeFollow = self.naturalFollow and separation < 1.25
        if closeFollow and separation <= job.follow_distance then return vPlayer end

        local follow_distance = job.follow_distance
        local h_offset = closeFollow and 0 or smartMove.h_offset
        if self.naturalFollow and not closeFollow then
            follow_distance=follow_distance+self.followStyle.distance
            local range=type(current_settings.followOffset)=='number' and math.abs(current_settings.followOffset) or 1
            h_offset=self.followStyle.lateral*range
        end

        -- If the player is mounted, we'll increase the distances a bit to account
        -- for the large mount model sizes and greater movement speed.
        if player.status == 85 or player.status == 5 then
            -- Note: Status 85 is mount, 5 is chocobo
            follow_distance = follow_distance + 3
            h_offset = self.naturalFollow and h_offset*1.5 or smartMove.h_offset_mounted
        end

        -- For players, we'll apply the horizontal offset if one is configured. This is a left or
        -- right offset relative to the mob's heading.
        if self.mob.heading and (self.mob.spawn_type == 13 or self.mob.spawn_type == 1) then
            -- Prefer the leader's direct path when behind; do not widen
            -- the approach with lateral spacing during catch-up.
            if self.naturalFollow and separation>follow_distance+4 then h_offset=0 end
            vMob = findLateralOffset(self.mob, h_offset, requestedOptions)
        end

        local toTarget = vMob:subtract(vPlayer)
        local distance = toTarget:length()

        local pos = vPlayer
        local scale = 0
        if distance >= follow_distance + 2 then
            -- If we're further than the follow distance (by a certain margin),
            -- we will simply aim directly at the target. This gets us within
            -- the vicinity in a more direct way, and we'll worry about distance
            -- precision only when we're relatively close.
            scale = 1
        elseif distance > 0 then
            scale = (distance - follow_distance) / distance
            if scale < 0 then
                scale = 0.01
            end
        end

        pos = pos:add(toTarget:scale(scale))

        return pos
    end

    job.description = job.description .. ' ' .. tostring(mob.name or job.follow_id or job.follow_index)
    
    -- Enqueue the new job. For now we only allow one item.
    if not self:canMove(job.owner) then return end
    self.queue = { job }

    self.verbose('Requested: %s':format(job.description))

    -- Add a bit of sleep time to give the job a chance to pick up
    coroutine.sleep(0.25)

    return job.jobId
end

-------------------------------------------------------------------------------
-- Gets the id of the currently running job, or 0 if idle
function smartMove:getJobId()
    return self.current and self.current.jobId or 0
end

---------------------------------------------------------------------------------
-- Reschedules the specified jobId. If no joIb is provided, the most recent
-- job is scheduled automatically. Returns the new job id, or nil if none.
function smartMove:reschedule(jobId, owner)
    if self.shutting_down or not self:canMove(owner) then return end
    local previousJob = self.previousJob
    if previousJob and previousJob.owner==owner then
        if jobId == nil or jobId == previousJob.jobId then
            if type(previousJob.reschedule) == 'function' then
                return previousJob.reschedule()
            end
        end
    end
end

function smartMove:setLogger(log, verbose)
    self.log        = (type(log) == 'function') and log or null_log
    self.verbose    = (type(verbose) == 'function') and verbose or null_log
end

function smartMove:applySettings(settings)
    self.settings = settings or {}
    current_settings = self.settings

    local h_offset_range = type(current_settings.followOffset) == 'number' and math.abs(current_settings.followOffset) or 1.0

    -- NOTE: We'll set a random horizontal offset for follows. It will be within h_offset_range,
    -- and will make the follow behavior a little less robotic. We will eventualy make this
    -- configurable, but we're sticking it here for now because it'll make the future config
    -- change thing seamless (just comment out this line at that point).
    if h_offset_range > 0 then
        smartMove.h_offset = (math.random() * h_offset_range * 2.0) - h_offset_range
        smartMove.h_offset_mounted = smartMove.h_offset * 1.5
            -- (math.random() * (h_offset_range + 2) * 2.0) - (h_offset_range + 2)
    else
        smartMove.h_offset = 0.0
        smartMove.h_offset_mounted = 0
    end

    --print('h_off: %.2f':format(smartMove.h_offset))
end

function smartMove:setMobLookupFunctions(byId, byIndex)
    smartMove.getMobById = byId or windower.ffxi.get_mob_by_id
    smartMove.getMobByIndex = byIndex or windower.ffxi.get_mob_by_index
end

function smartMove:getJobInfo(jobId, includeQueued)
    if includeQueued and jobId then
        for _,job in ipairs(self.queue) do
            if job.jobId==jobId then return {jobId=job.jobId,mode=job.mode,position=job:pos(),queued=true} end
        end
    end
    local current = self.current
    if current and (jobId == nil or jobId == current.jobId) then
        if current:is_valid() then
            return {
                jobId = current.jobId,
                mode = current.mode,
                canJitter = current.canJitter,
                immobilized = current.immobilized,
                time = current.time,
                follow_index = current.follow_index,
                follow_id = current.follow_id,
                requested_distance = current.requested_distance,
                requested_radius_multiplier = current.requested_radius_multiplier,
                route_index = current.routePlan and current.routePlan.index,
                position = current:pos()
            }
        end
    end
end

-- -------------------------------------------------------------------------------
-- Starts the pipeline processor

local cr = coroutine.schedule(function ()
    smartMove.started = true
    sm_coroutine(smartMove)
end, 0)

return smartMove
