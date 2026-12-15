local file=assert(io.open('lib/commands.lua')); local source=file:read('*a'); file:close()
local body=assert(source:match("(handlers%['function'%] = function.-)\nhandlers%['func'%]"))
body=body:gsub("('[^'\r\n]*'):format",'(%1):format')
local output={}
local env=setmetatable({handlers={},actionStateManager={functions={
    ['abyssea/checklists/orthrus']={description='Orthrus'},['abyssea/red/use']={},['other']={},['a.b/test']={}}},
    getArgValue=function(args,flag) for i,v in ipairs(args) do if v==flag then return args[i+1] end end end,
    arrayIndexOfStrI=function(args,flag) for i,v in ipairs(args) do if v:lower()==flag then return i end end end,
    writeMessage=function(message) output[#output+1]=message end,
    text_green=tostring,text_gray=tostring,pluralize=function(n) return tostring(n) end}, {__index=_G})
local chunk=assert(loadstring(body)); setfenv(chunk,env); chunk()
local function run(args) output={}; env.handlers['function'](args); return table.concat(output,'\n') end
assert(run({'-list'}):find('You have 4 configured!',1,true))
local filtered=run({'-n','ABYSSEA/','-list'})
assert(filtered:find('Orthrus',1,true) and filtered:find('Found 2 matching',1,true) and not filtered:find('\nother\n',1,true))
assert(run({'-list','-prefix','a.b/'}):find('Found 1 matching',1,true))
assert(run({'-prefix','missing'}):find('Found 0 matching',1,true))
assert(run({'-n','-list'}):find('You have 4 configured!',1,true))
assert(run({'-n','-f','abyssea'}):find('Found 2 matching',1,true))
assert(run({'-n','-filter','ABYSSEA'}):find('Found 2 matching',1,true))
print('PASS: function listing prefix filters, shortcut arguments, case folding, literal matching, no matches and unfiltered listing')

local commandCalls, sleeps = 0, 0
local action = {silent=true, max_iterations=1}
env.actionStateManager.functions['update'] = action
env.settings = {settings_counter=1}
env.globals = {logged_in=true, target={mob=function() end}}
env.windower = {ffxi={get_party=function() return {} end}}
env.ActionContext = {create=function() return {} end}
env.actionErrors = {
    selectBranch=function() return 'commands' end,
    commands=function() commandCalls=commandCalls+1; return true end,
}
env.hasArg = env.arrayIndexOfStrI
env.coroutine = {sleep=function() sleeps=sleeps+1; coroutine.yield() end}
local function invoke()
    return coroutine.create(function() env.handlers['function']({'-n','update'}) end)
end
local first = invoke()
assert(coroutine.resume(first))
assert(coroutine.status(first)=='dead' and not action._running and sleeps==0)
assert(coroutine.resume(invoke()))
assert(commandCalls==2)

action.max_iterations=2
local repeated=invoke()
assert(coroutine.resume(repeated))
assert(coroutine.status(repeated)=='suspended' and action._running and sleeps==1)
assert(coroutine.resume(repeated))
assert(coroutine.status(repeated)=='dead' and not action._running and commandCalls==4 and sleeps==1)
print('PASS: one-shot updates release immediately and repeated functions wait only between iterations')

action.name,action.max_iterations,action.on_exit='update',10,'next'
local warning,nextCommand
env.writeError=function(message) warning=message end
env.windower.send_command=function(command) nextCommand=command end
local expire=true
env.actionErrors.selectBranch=function(fn)
    if fn._fn_iteration==1 or expire then
        fn._partyCover={iteration=fn._fn_iteration,expired=fn._fn_iteration==2,name='Sneak',missing='Charlie'}
    else
        fn._partyCover=nil
    end
end
local pending=invoke()
assert(coroutine.resume(pending) and coroutine.status(pending)=='suspended')
assert(coroutine.resume(pending) and coroutine.status(pending)=='dead')
assert(warning:find('Charlie') and not nextCommand)
expire,warning=false,nil
pending=invoke()
assert(coroutine.resume(pending) and coroutine.resume(pending))
assert(not warning and nextCommand:find('gbtfn next'))
print('PASS: incomplete coverage warns even when silent and blocks on_exit until confirmed')
