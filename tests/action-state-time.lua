local function read(path)
    local file = assert(io.open(path))
    local source = file:read('*a')
    file:close()
    return source
end

local now = 100
local manager = {actionTransitionCounter=0, validateBuffsForMobs=function() end}
local env = {
    state_manager=manager, actionStateManager=manager, os={clock=function() return now end},
    string=string, Colors={}, writeVerbose=function() end,
    text_red=tostring, pluralize=tostring
}
local source = read('lib/action-state-manager.lua')
local timing = assert(source:match('(local function actionMode.-)state_manager.cyclesInType'))
setfenv(assert(loadstring(timing)), env)()

-- Exercise the same snapshot taken before anchor capture and action selection.
local snapshot = assert(read('lib/action-context.lua'):match('context%.state_time%s*=[^\r\n]+'))
local build = setfenv(assert(loadstring('local actionType = ...; local context = {}; ' ..
    snapshot .. '\nreturn context.state_time')), env)
assert(build('idle') == 0)
manager:setActionType('idle')
now = 110
for _,kind in ipairs({'idle_battle', 'pull', 'idle'}) do
    assert(build(kind) == 10)
    manager:setActionType(kind)
    assert(manager:elapsedTimeInType() == 10)
end
assert(build('battle') == 0)
assert(manager.actionType == 'idle' and manager:elapsedTimeInType() == 10)
manager:setActionType('battle')
local document = require('./lib/jsonlua').parse(read('actions/lib/frontline-engagement.json'))
local gate
for _,action in ipairs(document.actions) do
    if type(action.when) == 'table' then
        for _,condition in ipairs(action.when) do
            if condition:find('initial_delay',1,true) then gate = condition end
        end
    end
end
local ready = assert(loadstring('local state_time, vars = ...; return ' .. assert(gate)))
local vars = {frontline_engagement={initial_delay=4}}
assert(not ready(build('battle'),vars))
now = 113.99
assert(not ready(build('battle'),vars))
now = 114
assert(ready(build('battle'),vars) and build('function') == 4)
assert(build('idle_battle') == 0 and build('loading') == 0)
print('PASS: first state snapshot, shared idle/pull timer and four-second battle positioning delay')
