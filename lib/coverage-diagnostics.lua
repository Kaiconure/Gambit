-- Temporary cleave investigation. Keep all I/O out of the dispatch path.
local diagnostics = {}
local count, warned = 0, false

local function warn(err)
    if warned then return end
    warned = true
    pcall(writeWarning, 'Coverage diagnostics failed: '..tostring(err))
end

local function position(mob)
    if not mob then return end
    return {id=mob.id,name=mob.name,x=mob.x,y=mob.y,z=mob.z,heading=mob.heading,
        model_size=mob.model_size,hpp=mob.hpp,valid_target=mob.valid_target}
end

local function sample(ffxi, targetId, check)
    local state = {time=os.date('%Y-%m-%d %H:%M:%S'),player=position(ffxi.get_mob_by_target('me')),
        target=position(ffxi.get_mob_by_id(targetId)),neighbors={}}
    if check then
        state.seconds_since_check = os.clock()-check.at
        for _,point in ipairs(check.prediction.neighbors) do
            state.neighbors[#state.neighbors+1] = position(ffxi.get_mob_by_id(point.id))
                or {id=point.id,missing=true}
        end
    end
    return state
end

local function append(api, row, result)
    row.outcome, row.dispatched, row.results = result.outcome, result.dispatched, result.results
    local line = require('./lib/jsonlua').stringify(row)
    local dir = api.addon_path..'.data/'
    if not api.dir_exists(dir) then assert(api.create_dir(dir)) end
    dir = dir..'coverage/'
    if not api.dir_exists(dir) then assert(api.create_dir(dir)) end
    local path = dir..row.player:gsub('[^%w_-]', '_')..os.date('-%Y%m%d.jsonl')
    local file = assert(io.open(path,'a'))
    local ok, written, err = pcall(file.write,file,line,'\n')
    local closed, closeError = file:close()
    if not ok then error(written) end
    assert(written,err)
    assert(closed,closeError)
end

function diagnostics.begin(ctx, options, skill, targetId, policy, api)
    local cfg = options.coverage.diagnostics
    if type(cfg)~='table' or cfg.player~=ctx.me.name
        or (cfg.weapon_skill~=skill.name and cfg.fallback_skill~=skill.name)
        or count >= (tonumber(cfg.limit) or 150) then return end
    count = count+1
    local check = ctx._coverageCheck
    -- The fallback is a separate action evaluated in the same scheduler pass.
    local fallback = skill.name==cfg.fallback_skill
    if check and (check.target_id~=targetId or (not fallback and check.action~=ctx.action)) then check=nil end
    local row = {player=ctx.me.name,zone=ctx.zone_id,weapon_skill=skill.name,angle=options.angle,
        time=os.date('%Y-%m-%d %H:%M:%S'),target_id=targetId,checked=check~=nil,
        fallback_skill=fallback,prediction=check and check.prediction}
    local pending = options.angle_misalignment
    if pending and pending.target==targetId and pending.since and ctx.time then
        row.misaligned_seconds=ctx.time-pending.since
        row.angle_period=options.angle_period
    end
    -- Validation may run again after a gear swap. Keep the last successful sample.
    local validate = policy.validate
    policy.validate = function()
        if validate and not validate() then return false end
        local ok, state = pcall(sample,api.ffxi,targetId,check)
        if ok then row.validation=state else row.validation=nil;warn(state) end
        return true
    end
    return function(result)
        local ok, err = pcall(append,api,row,result)
        if not ok then warn(err) end
    end
end

return diagnostics
