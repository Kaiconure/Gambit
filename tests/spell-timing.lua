local Wait=require('./lib/action-wait')
local Config=require('./lib/events/config')
local Runtime=require('./lib/events/runtime')
local Queue=require('./lib/equipment/queue')
local json=require('./lib/jsonlua')
local function read(path)
    local f=assert(io.open(path))
    local data=json.parse(f:read('*a'))
    f:close()
    return data
end
local burst=read('actions/lib/nukes/black-magic-burst.json')
assert(burst.vars['^black_magic_burst'].debug_timing==false)
local macro=burst.macros.exec_magic_burst
local called=false
local env={vars={black_magic_burst={}},beginSpellTiming=function()called=true end}
for _,on in ipairs({false,true}) do
    env.vars.black_magic_burst.debug_timing=on
    require('./lib/execution-factory').execute(macro[1],env)
    assert(called==on)
end

local now=0.05
local function clock()return now end
local function fail(message)error(message)end
local item={localId=2,id=42,bagId=8}
local queue=Queue.new({read=function()return {}end,clock=clock,valid=function()return true end,
    send=function()end,report=fail})
local config=Config.load({'test'},function()return {spells={pre={{commands={'prepare()'}}}}}end)
local runtime=Runtime.new(config,{
    clock=clock,report=fail,barrier=function(fn)queue:barrier(fn)end,
    context=function()return {prepare=function() now=0.08 end}end,
    equipmentSession=function()return {
        inventory={snapshot_equipment=function()return {}end},discard=function()end,
        commit=function()return queue:submit({{slot=13,item=item}})end,
    }end,
})
local line
local record={timing={name='Fire III',chosen_at=0,use_at=0.02,log=function(s)line=s end}}
Wait.register(record,'spell',146,100,now)
runtime:submit({kind='spell',id=146,target={id=100}},function()return true end,record)
assert(not record.sent_at and record.timing.swaps==1)
now=0.48
queue:ack(13,item)
assert(record.sent_at==now)
Wait.observe({kind='spell',phase='mid',id=146,target_id=100},0.9)
Wait.observe({kind='spell',phase='post',id=146,target_id=100,outcome='completed'},2)
now=2
assert(Wait.run(record,{padding=2},clock,function(s)now=now+s end))
assert(now==4)
assert(line=='Spell timing Fire III (ms) | prep 20 | setup 30 | events 30 | gear 400 (swaps 1) | confirm 420 | total 900',line)
-- Gear can be ready before movement. Count only the actual queue wait.
record.pause_at=0.05
record.stationary=0
record.followJob=12
record.gear_at=0.28
record.still_at=0.48
assert(Wait.run(record,{},clock,fail))
assert(line:find('gear 200 (swaps 1) | movement 430 | overlap 200 | job yes | stationary 0',1,true))
assert(line:find('confirm 420 | total 900',1,true))
record.started_at=nil
record.outcome='start_timeout'
assert(not Wait.run(record,{},clock,fail))
assert(line:find('confirm - | total - | start_timeout',1,true))
record.timing.log=fail
record.outcome='completed'
assert(Wait.run(record,{},clock,fail))
print('PASS: opt-in spell timing, queue acknowledgments, confirmation, unchanged recovery, missing start and log failure')
