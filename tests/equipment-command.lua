local file=assert(io.open('lib/commands.lua')); local source=file:read('*a'); file:close()
local body=assert(source:match("(local function equipmentCommand.-)\nhandlers%['events'%]"))
    ..assert(source:match("(handlers%['equipment'%] = function.-)\nhandlers%['cancelbuff'%]"))
body=body:gsub("('[^'\r\n]*'):format",'(%1):format')
local messages,errors={},{}
local count=0
local manager={resync=function() count=count+1 end}
local env=setmetatable({handlers={},globals={equipment_manager=manager},
    arrayIndexOfStrI=function(args,key) for i,arg in ipairs(args) do if arg==key then return i end end end,
    writeMessage=function(message) messages[#messages+1]=message end,
    writeError=function(message) errors[#errors+1]=message end},{__index=_G})
local chunk=assert(loadstring(body)); setfenv(chunk,env); chunk()
env.handlers.equipment({'RESYNC'}); assert(count==1 and messages[#messages]:find('resynced',1,true))
env.handlers.equipment({}); env.handlers.equipment({'resync','extra'}); assert(count==1)
manager.queue={batches={}}
manager.locks={slots={}}
env.globals.event_system={runtime={eventVariables=function()
    return {gear={battle={sub={name='Khonsu'}}}}
end}}
env.windower={ffxi={get_items=function() return {equipment={sub=0}} end}}
env.inventory={
    get_slot_id_by_name=function() return 1 end,get_slot_field_by_id=function() return 'sub' end,
    get_item_from_bag=function() end,find_equipment_in_slot=function() end,
    find_item=function() return {bagName='wardrobe',localId=2} end,
    equip_many=function(set,items,simulate) assert(simulate and set.sub.name=='Khonsu'); return 1 end}
env.handlers.equipment({'check','sub'})
assert(messages[#messages-2]:find('live=empty',1,true))
assert(messages[#messages-1]=='idle sub: unset')
assert(messages[#messages]=='battle sub: Khonsu, location=wardrobe/2, proposed swaps=1')
env.handlers.equipment({'-slot','sub'}); assert(count==1)
manager.resync=function() error('test failure') end
env.handlers.equipment({'resync'}); assert(#errors==1)
env.globals.equipment_manager=nil
env.handlers.equipment({'resync'}); assert(messages[#messages]=='Equipment manager is unavailable.')
print('PASS: explicit equipment resync command, argument validation and contained errors')
