local function read(path)
    local f=assert(io.open(path))
    local text=f:read('*a')
    f:close()
    return text
end

-- Run the scheduler and iterator with the actual BRD enemy song action.
local bard=require('./lib/jsonlua').parse(read('actions/lib/roles/bardic.json'))
local song=bard.actions[#bard.actions]
assert(song.scope=='target' and song.scoped_enumerators and song.frequency==5)
local function init(a)
    a.availableAt,a.delay,a.miss_frequency=0,0,0
    a.scopes={execution={},iteration={}}
    a.enumerators={}
    return a
end
local manager={actionTransitionCounter=1,actions={battle={init(song)}},
    isActionSnoozing=function()return false end,elapsedTimeInType=function()return 10 end,
    setActionType=function()end}
local ctx={actionType='battle',scopes={battle=1,zone=1},results={},time=10,
    enemy_songs={'Threnody','Elegy','Requiem'}}
local iterator=assert(read('lib/action-context.lua'):match('(context%.iterate = function.-)\n    end'))
local bind=assert(loadstring('local context,varargs=...\n'..iterator..'\n    end'))
bind(ctx,function(args)return args[1] end)
local iterate=assert(loadstring('return '..song.when[4]))
setfenv(iterate,ctx)
local miss=false
local env=setmetatable({
    actionStateManager=manager,variableActionScope=require('./lib/action-variable-scope'),
    globals={actionsEnabled=true},settings={verbosity=0},VERBOSITY_DEBUG=2,
    os={clock=function()return ctx.time end},
    actionErrors={selectBranch=function(a)
        if a==song then assert(iterate()) end
        if not miss then return 'commands' end
    end}
},{__index=_G})
local body=assert(read('lib/action-processing.lua'):match('(local function getNextBattleAction.-)local function executeBattleAction'))
body=body:gsub("('[^'\r\n]*'):format",'(%1):format')
local pick=setfenv(assert(loadstring(body..'return getNextBattleAction')),env)()
local function visit(id,now)
    ctx.bt={id=id}
    ctx.time=now
    return pick(ctx)
end
assert(visit(1,10)==song and ctx.result=='Threnody')
assert(not visit(1,11)) -- refreshed mob object, same ID
assert(visit(1,15)==song and ctx.result=='Elegy')
assert(visit(2,16)==song and ctx.result=='Threnody')
assert(visit(2,21)==song and ctx.result=='Elegy')
assert(visit(1,22)==song and ctx.result=='Threnody')
-- A higher priority action can hide an intervening enemy from the song.
local other=init({scope='battle',frequency=30})
manager.actions.battle={other,song}
assert(visit(2,23)==other)
assert(visit(1,24)==song and ctx.result=='Threnody')
assert(visit(1,29)==song and ctx.result=='Elegy')
manager.actionTransitionCounter=2
assert(visit(1,30)==song and ctx.result=='Threnody')
ctx.scopes.battle=2
assert(visit(1,31)==other)
assert(not visit(1,32))
song.scoped_enumerators=false
assert(visit(2,33)==song and ctx.result=='Elegy')
song.miss_frequency=10
miss=true
assert(not visit(3,34))
miss=false
assert(not visit(3,35))
assert(visit(4,36)==song)
print('PASS: target scope, BRD rotation, same-ID refresh, hidden switches, battle isolation and miss timers')
