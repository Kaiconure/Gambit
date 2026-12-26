local file = assert(io.open('actions/lib/waypoints-ex.json'))
local actions = require('./lib/jsonlua').parse(file:read('*a')).actions
file:close()

local route = {}
local env = {
    vars = {waypoints_ex = {_current = route}},
    actionType = 'idle',
    isWaypointRunner = function() return true end,
    waypointDepartureReady = function() return not route.hold end,
    number = function(value, default) return tonumber(value) or default end,
    mobsInRange = function() return 0 end
}

local function eligible(seconds)
    env.state_time = seconds
    local count = 0
    for _, action in ipairs(actions) do
        if action.commands[#action.commands] == 'waypointRoute(vars.waypoints_ex._current)' then
            local ready = true
            for _, condition in ipairs(action.when) do
                local check = assert(loadstring('return '..condition))
                if not setfenv(check, env)() then ready = false; break end
            end
            if ready then count = count + 1 end
        end
    end
    return count
end

for _, scoped in ipairs({false, true}) do
    route.scoped = scoped
    route.delay = nil
    assert(eligible(0) == 1)
    route.delay = 3
    assert(eligible(2.99) == 0 and eligible(3) == 1 and eligible(10) == 1)
    route.hold=true
    assert(eligible(10)==0)
    route.hold=nil
    assert(eligible(0) == 0)
    env.bt = {}
    assert(eligible(3) == 0)
    env.bt = nil
end
print('PASS: scoped and unscoped waypoint delays, state reset and target checks')
