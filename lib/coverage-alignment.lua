-- Candidate bearings are world-space radians from the enemy to the player.
-- For a frontal attack the player looks back along the opposite vector.
local alignment = require('./lib/alignment')
local aggro = require('./lib/party-aggro')
local coverage = {}
local last

local function number(value, default, minimum)
    local n = tonumber(value)
    if n and n >= minimum and n < math.huge then return n end
    return default
end

local function snapshot(ctx, target, me, mobs, party, cfg, reach)
    local points, now = {}, os.time()
    local zLimit = ctx.gambit and ctx.gambit.distance_z or math.huge
    local effect, count = ctx.effect, ctx.effect_count
    for _, mob in pairs(mobs) do
        if mob.id and mob.id ~= target.id and mob.spawn_type == 16 and mob.valid_target
            and not mob.charmed and (mob.hpp or 0) > 0 and mob.x and mob.y
            and (not mob.z or not me.z or math.abs(mob.z-me.z) <= zLimit) then
            local x, y = mob.x-target.x, mob.y-target.y
            if x*x+y*y <= reach*reach then
                local allowed = party:canShareClaimOnMob(mob)
                    and (cfg.aggro_only == false or (mob.status == 1 and
                        ((ctx.party1_by_index or {})[mob.target_index] or aggro.eligible(mob,party,now))))
                    and (cfg.avoid_sleeping == false or not ctx.hasEffect(mob,'Sleep','Lullaby'))
                points[#points+1] = {id=mob.id, x=x, y=y, blocked=not allowed}
            end
        end
    end
    ctx.effect, ctx.effect_count = effect, count
    return points
end

-- A negative score vetoes a position that would hit a protected mob.
local function score(plan, radius, angle, details)
    if radius > plan.range then return -1 end
    local ux, uy = math.cos(angle), -math.sin(angle)
    local hits = 1 -- battle target
    local deviation = 0
    for _, point in ipairs(plan.points) do
        local forward = radius - point.x*ux - point.y*uy
        local side = point.x*uy - point.y*ux
        local inside
        if plan.radial or plan.coneCos then
            local squared = forward*forward+side*side
            inside = squared <= plan.range^2 + 1e-8
                and (plan.radial or forward+1e-8 >= math.sqrt(squared)*plan.coneCos)
        else
            inside = forward >= -1e-8 and forward <= plan.range+1e-8
                and math.abs(side) <= plan.halfWidth+1e-8
        end
        if details then
            details[#details+1] = {id=point.id,dx=point.x,dy=point.y,forward=forward,
                side=side,inside=inside,blocked=point.blocked}
        end
        if inside then
            if point.blocked then return -1 end
            hits = hits+1
            if plan.minAngleGain then
                -- An add beside the player is less centered than one equally
                -- far off the centerline but several yalms farther ahead.
                deviation = deviation + math.atan2(math.abs(side),math.max(0,forward))
            end
        end
    end
    return hits, plan.minAngleGain and hits > 1 and math.deg(deviation/(hits-1)) or 0
end

local function bearing(target, me)
    return -math.atan2(me.y-target.y,me.x-target.x)
end

local function choose(plan, low, high, step, current, actual, gain)
    if low > plan.range or #plan.points+1 < plan.minimum then return end
    local start = math.max(low,math.min(high,actual))
    local initial, initialError = score(plan,start,current)
    local best, bestError = initial, initialError
    local choices = {}
    -- Always include both endpoints. Bound work even with a very small configured step.
    local intervals = math.min(32,math.ceil((high-low)/step))
    for i=0,intervals do
        local radius = i==intervals and high or low+i*step
        local hits, deviation = score(plan,radius,current)
        local angle, cost = current, (radius-actual)^2
        for degrees=0,350,10 do
            local candidate = math.rad(degrees)
            local count, err = score(plan,radius,candidate)
            if count >= plan.minimum and count >= hits then
                local travel = (radius-actual)^2 + 2*radius*actual*(1-math.cos(candidate-current))
                if count > hits or err < deviation-1e-8 or (math.abs(err-deviation)<1e-8 and travel < cost) then
                    hits, deviation, angle, cost = count, err, candidate, travel
                end
            end
        end
        if hits >= plan.minimum and hits >= best then
            if hits > best or deviation < bestError then best, bestError = hits, deviation end
            choices[#choices+1] = {hits=hits,deviation=deviation,angle=angle,radius=radius,cost=cost}
        end
    end
    if best < plan.minimum then return end
    -- Compare to the original position once, not to each successive candidate.
    if best == initial then
        if not plan.minAngleGain or initialError-bestError < plan.minAngleGain then return current,start end
    elseif initial >= 0 and best-initial < gain then return current,start end
    -- Compare every distance to the global best so small differences don't
    -- accumulate across steps. Ascending radii break equal travel costs.
    local selected
    for _,choice in ipairs(choices) do
        if choice.hits==best and choice.deviation-bestError < math.max(1e-8,plan.minAngleGain or 0)
            and (not selected or choice.cost < selected.cost-1e-8) then
            selected = choice
        end
    end
    if selected then return selected.angle,selected.radius end
    return current,start
end

function coverage.resolve(ctx, target, mode, distance, options, smart, ffxi, party, minimumDistance)
    local cfg = options and options.coverage or {}
    local me = ffxi.get_mob_by_target('me')
    if not me or not target or not target.id then return {free=true} end
    local range = number(cfg.range,10,0.01)
    local width = number(cfg.width,3,0.01)
    local coneAngle = mode=='cover_front' and cfg.shape=='cone'
        and math.min(180,number(cfg.angle,45,0.01)) or nil
    local minimum = number(cfg.min_mobs,2,1)
    local gain = number(cfg.min_gain,1,0)
    local angleGain = mode=='cover_front' and number(cfg.min_angle_gain,nil,0) or nil
    local period = number(cfg.refresh_period,3,0)
    local distances = type(cfg.distance)=='table' and cfg.distance or {}
    local low, high = number(distances.min,nil,0.125), number(distances.max,nil,0.125)
    local step = number(distances.step,0.5,0.01)
    if not low or not high or low > high then low,high = distance or 2,distance or 2 end
    low = math.max(low,minimumDistance or 0)
    high = math.max(low,high)
    step = math.max(step,(high-low)/32)
    local key = table.concat({mode,target.id,ctx.zone_id or 0,ctx.scopes and ctx.scopes.target or 0,
        distance or 2,target.model_size or 0,options and (options._radius_multiplier or options.radius_multiplier) or 0,
        low,high,step,range,width,coneAngle or 0,minimum,gain,tostring(angleGain),period,tostring(cfg.aggro_only),tostring(cfg.avoid_sleeping)},':')
    local now = ctx.time or os.clock()
    if not last or last.key ~= key or now < last.time or (now ~= last.time and now-last.time >= period) then
        -- Ask Smart Move for the real melee radius, including model padding.
        local pos = smart:findMobOffset(target,0,distance,options)
        local radius = math.sqrt((pos[1]-target.x)^2+(pos[2]-target.y)^2)
        local padding = radius-(distance or 2)
        local plan = {key=key,time=now,range=range,halfWidth=width/2,
            radial=mode=='cover_radial',minimum=minimum,minAngleGain=angleGain,radius=radius}
        plan.shape = plan.radial and 'radial' or coneAngle and 'cone' or 'rectangle'
        plan.coneAngle = coneAngle
        plan.coneCos = coneAngle and math.cos(math.rad(coneAngle/2))
        local reach = math.max(radius,high+padding) + ((plan.radial or coneAngle) and range or math.sqrt(range^2 + plan.halfWidth^2))
        plan.points = snapshot(ctx,target,me,ffxi.get_mob_array() or {},party,cfg,reach)
        local actual = math.sqrt((me.x-target.x)^2+(me.y-target.y)^2)
        local world, selected = choose(plan,low+padding,high+padding,step,bearing(target,me),actual,gain)
        plan.world = world
        if selected then
            plan.radius = selected
            plan.distance = selected-padding
        end
        last = plan
    end
    local spec = last.world and {world=last.world,exact=math.deg(last.world-(target.heading or 0))}
        or alignment.parse(cfg.fallback or 'aside')
    return spec,last
end

-- The action survives scheduler ticks and plan refreshes. Only suppress the
-- single-target fallback in the pass that actually deferred the cleave.
local function waitForCoverage(ctx, target, cfg, plan, live, hits)
    local action = ctx.action
    if not action then return end
    local limit = number(cfg.wait_for_coverage,0,0)
    -- Below the cleave threshold, allow a separate budget for withholding
    -- the single-target fallback. Both policies share the original deadline origin.
    if hits < plan.minimum then
        limit = number(cfg.wait_for_minimum_coverage,limit,0)
    end
    local now, scope = ctx.time or os.clock(), ctx.scopes and ctx.scopes.target
    local pending = action._coverageWait
    if pending and (pending.id~=target.id or pending.scope~=scope or now<pending.since) then pending=nil end
    if limit == 0 and not pending then
        action._coverageWait=nil
        return
    end
    -- Re-score the destination against the very same live neighbors. A
    -- cached optimum may no longer be useful or safe by the time TP is ready.
    local planned = plan.world and score(live,plan.radius,plan.world)
    local gain = math.max(1,number(cfg.min_gain,1,0))
    if limit>0 and planned and planned>=plan.minimum and planned-hits>=gain then
        pending = pending or {id=target.id,scope=scope,since=now}
        ctx.frontline_coverage_waiting = now-pending.since < limit
        if ctx.frontline_coverage_waiting then
            ctx._coverageMoveDeadline = os.clock() + (limit-(now-pending.since))
        end
    end
    action._coverageWait = ctx.frontline_coverage_waiting and pending or nil
    return planned, pending and now-pending.since
end

function coverage.ready(plan, ctx, target, options, ffxi, party)
    ctx._coverageCheck = nil
    ctx.frontline_coverage_waiting = false
    ctx._coverageMoveDeadline = nil
    local me = ffxi.get_mob_by_target('me')
    if not plan or not me then
        if ctx.action then ctx.action._coverageWait=nil end
        return false
    end
    local radius = math.sqrt((me.x-target.x)^2+(me.y-target.y)^2)
    local cfg = options.coverage and options.coverage.diagnostics
    local details = type(cfg)=='table' and ctx.me and cfg.player==ctx.me.name and {}
    if radius > plan.range or #plan.points+1 < plan.minimum then
        if ctx.action then ctx.action._coverageWait=nil end
        if details and cfg.fallback_skill then
            ctx._coverageCheck = {action=ctx.action,at=os.clock(),target_id=target.id,
                prediction={ready=false,reason=radius>plan.range and 'out_of_range' or 'too_few_cached',
                    shape=plan.shape,angle=plan.coneAngle,
                    radius=radius,range=plan.range,minimum=plan.minimum,cached_neighbors=#plan.points,
                    plan_age=(ctx.time or os.clock())-plan.time,neighbors={}}}
        end
        return false
    end
    -- Check the cached neighbors again at WS time. They can move, fall asleep
    -- or die between scans. Do not enumerate the zone or redo the angle search.
    local nearby = {}
    for _, point in ipairs(plan.points) do
        nearby[#nearby+1] = ffxi.get_mob_by_id(point.id)
    end
    local live = {range=plan.range,halfWidth=plan.halfWidth,radial=plan.radial,coneCos=plan.coneCos,
        points=snapshot(ctx,target,me,nearby,party,options.coverage or {},math.huge)}
    local angle = bearing(target,me)
    local hits = score(live,radius,angle,details)
    local planned, elapsed = waitForCoverage(ctx,target,options.coverage or {},plan,live,hits)
    if ctx.frontline_coverage_waiting then return false end
    if details and (hits >= plan.minimum or cfg.fallback_skill) then
        ctx._coverageCheck = {action=ctx.action,at=os.clock(),target_id=target.id,
            prediction={ready=hits>=plan.minimum, hits=hits>=0 and hits or nil,
                reason=hits<0 and 'protected_mob' or hits<plan.minimum and 'too_few_hits' or 'ready',
                neighbors=details,range=plan.range,shape=plan.shape,angle=plan.coneAngle,
                width=plan.shape=='rectangle' and 2*plan.halfWidth or nil,
                minimum=plan.minimum,plan_age=(ctx.time or os.clock())-plan.time,
                planned_bearing=plan.world,bearing=angle,radius=radius,planned_radius=plan.radius,
                planned_hits=planned,coverage_wait_seconds=elapsed,
                player={x=me.x,y=me.y,z=me.z,heading=me.heading},
                target={id=target.id,x=target.x,y=target.y,z=target.z,heading=target.heading}}}
    end
    return hits >= plan.minimum
end

return coverage
