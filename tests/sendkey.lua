local f=assert(io.open('lib/commands.lua'));local source=f:read('*a');f:close()
local body=assert(source:match("(handlers%['sendkey'%] = function%(args%).-)handlers%['sk'%] = handlers%['sendkey'%]"))
body=body:gsub("('[^'\r\n]*'):format",'(%1):format')
local sent,sleeps,messages={},{},{}
local env={handlers={},table=table,ipairs=ipairs,tonumber=tonumber,math=math,require=require,
 text_yellow=function(value)return value end,
 writeMessage=function(value)messages[#messages+1]=value end,
 coroutine={sleep=function(value)sleeps[#sleeps+1]=value end},
 windower={send_command=function(value)sent[#sent+1]=value end}}
local fn=assert(loadstring(body));setfenv(fn,env);fn()
local function run(args)
 sent={};sleeps={};messages={};env.handlers.sendkey(args)
 local keys={}
 for _,command in ipairs(sent)do keys[#keys+1]=assert(command:match('^setkey (.-) down;')) end
 return table.concat(keys,',')
end
assert(run({'3x','down','enter'})=='down,down,down,enter')
assert(sleeps[1]==0.5 and #sleeps==5)
assert(run({'3','enter'})=='3,enter')
assert(run({'2x','3','enter'})=='3,3,enter')
assert(run({'down','2X','up','enter'})=='down,up,up,enter')
assert(run({'down','down','down','enter'})=='down,down,down,enter')
assert(run({'x','enter'})=='x,enter')
for _,args in ipairs({{'down','3x'},{'0x','down'},{'2x','3x','down'}})do
 assert(run(args)=='' and #messages==1 and #sleeps==0)
end
assert(run({})=='' and #sent==0)
print('PASS: explicit key multipliers, literal numeric keys, mixed sequences, preserved timing and validation before sending')

local clock=0
local module=assert(loadfile('lib/key-broadcast.lua'))
setfenv(module,setmetatable({os={clock=function() return clock end}},{__index=_G}))
local broadcast=module()
local focused, chat, loggedIn=true,false,true
sent,messages={},{}
local windower={
    has_focus=function() return focused end,
    ffxi={get_info=function() return {logged_in=loggedIn,chat_open=chat} end},
    send_command=function(command) sent[#sent+1]=command end,
}
local function report(message) messages[#messages+1]=message end
local function key(code,down,flags,blocked)
    return broadcast.keyboard(windower,report,code,down,flags or 0,blocked)
end
key(200,true)
assert(#sent==0)
assert(key(37,true,3) and messages[#messages]:find('ON',1,true))
assert(key(37,true,3) and #messages==1)
key(37,false)
for _,entry in ipairs({{200,'up'},{203,'left'},{205,'right'},{208,'down'},{28,'enter'},{1,'escape'}}) do
    local before=#sent
    assert(key(entry[1],true)==nil)
    key(entry[1],true)
    key(entry[1],false)
    assert(#sent==before+1 and sent[#sent]=='send @others gbt sk -broadcast '..entry[2])
end
key(30,true)
key(200,true,4)
key(200,false)
key(200,true,0,true)
focused=false
key(28,true)
focused,chat=true,true
key(28,true)
chat=false
key(28,true)
key(28,false)
assert(#sent==6)

broadcast.receive(windower,'down')
broadcast.receive(windower,'enter')
broadcast.receive(windower,'a')
assert(#sent==7 and sent[7]:match('^setkey down down;'))
key(208,true)
key(208,false)
assert(#sent==7, 'replayed key must not be broadcast again')
clock=0.25
broadcast.tick(windower,clock)
assert(#sent==8 and sent[8]:match('^setkey enter down;'))
assert(key(37,true,3) and messages[#messages]:find('OFF',1,true))
key(37,false)
key(205,true)
assert(#sent==8)
broadcast.command('on',report)
assert(messages[#messages]:find('ON',1,true))
broadcast.reset()
broadcast.command(nil,report)
assert(messages[#messages]:find('OFF',1,true))
print('PASS: key broadcast toggle, navigation allowlist, chat/focus filters, serialized playback, and echo suppression')
