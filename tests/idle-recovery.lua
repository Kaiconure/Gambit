local recovery=require('./lib/idle-recovery')
local errors=require('./lib/action-errors')
local logs={}
errors.diagnostic=function(action,stage,message)
    logs[#logs+1]={action=action,stage=stage,message=message}
end

-- Use the scheduler's real selection and completion paths, including the
-- normal rapid retry that would otherwise let the two buffs alternate.
local f=assert(io.open('lib/action-processing.lua'))
local source=f:read('*a'):gsub("('[^'\r\n]*'):format",'(%1):format')
f:close()
local now=0
local function scopes() return {execution={},iteration={}} end
local function action(name)
    return {name=name,frequency=5,delay=0,availableAt=0,scopes=scopes(),enumerators={}}
end
local sword,rune,route=action('Swordplay'),action('Lux'),action('waypoints-ex')
local context={actionType='idle',scopes={battle=1,zone=1},vars={}}
local env=setmetatable({
    settings={verbosity=0},VERBOSITY_DEBUG=2,globals={actionsEnabled=true},
    variableActionScope=require('./lib/action-variable-scope'),newActionScopes=scopes,
    windower={ffxi={get_player=function()return {}end}},writeDebug=function()end,
    os={clock=function()return now end},
    actionStateManager={actions={idle={sword,rune,route}},isActionSnoozing=function()return false end,
        setActionType=function()end,elapsedTimeInType=function()return now end},
    actionErrors={selectBranch=function()return 'commands' end,commands=function(a)
        if a~=route then
            now=now+3
            a.incomplete=true
            a._lastOutcome='result_timeout'
        end
        return true
    end}
},{__index=_G})
local body=assert(source:match('(local function getNextBattleAction.-)function processNextAction'))
local pick,execute=setfenv(assert(loadstring(body..'return getNextBattleAction,executeBattleAction')),env)()
for _,expected in ipairs({sword,rune,sword,rune,sword,rune,route}) do
    context.time=now
    local selected=pick(context)
    assert(selected==expected)
    execute(context,selected)
    now=now+0.5
end
assert(#logs==2 and logs[1].message:find('result_timeout'))
context.time=sword._retryAfter
assert(pick(context)==sword)
recovery.record(context,sword,context.time)
assert(not sword._idleFailures and not sword._retryAfter)

context.me={mob={x=140,y=462}}
context.vars.waypoints_ex={active='frog',_current={delay=3}}
context.isWaypointRunner=function()return true end
context.movementAvailable=function()return true end
local move={waypointProgress={['waypoints_ex:frog']={index=2,pendingLeave=1}}}
local function tick(t)
    context.time=t
    context.state_time=t
    recovery.observe(context,move)
end
tick(0)
context.me.mob.y=460
tick(25)
recovery.record(context,route,26)
tick(57)
assert(#logs==2)
tick(58)
assert(#logs==3 and logs[3].action==route and logs[3].message:find('pendingLeave=1'))
tick(59)
assert(#logs==3)
context.bt={}
tick(120)
assert(#logs==3)
print('PASS: idle retry fairness, cooldown, success reset and stationary runner diagnostics')
