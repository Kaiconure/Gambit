-- Drive real spell submission, the equipment queue and event callbacks using a
-- simulated clock. No sleeping or Windower connection is needed.
local gate=require('./lib/dispatch-readiness')
local Wait=require('./lib/action-wait')
local Queue=require('./lib/equipment/queue')
local Config=require('./lib/events/config')
local Runtime=require('./lib/events/runtime')
local Service=require('./lib/events/init')
local reactions=require('./lib/reactions')
local now,owner,sent,resumed,posts,turns=0,nil,0,0,0,0
local function clock()return now end
local function yes()return true end
local me={id=100,index=1,x=1,y=0,hpp=100,valid_target=true}
local mob={id=200,index=2,name='Enemy',x=4,y=0,hpp=100,valid_target=true}
local function position()return me end
local function lookup(id)if id==me.id then return me elseif id==mob.id then return mob end end
local spell={id=144,en='Fire',name='Fire',cast_time=2,targets={Enemy=true}}
local item={id=5,bagId=8,localId=12}
local queue
local function barrier(fn,ready)queue:barrier(fn,ready)end
windower={ffxi={get_player=position,get_mob_by_id=lookup},register_event=function()end}
local packet
packets={new=function(_,_,data)return data end,parse=function()return packet end,
    build=function(data)packet=data;return 'header:spell' end,inject=function()sent=sent+1 end}
local deps={windower=windower,packets=packets,resources={spells={[144]=spell}},
    clock=clock,barrier=barrier,report=error,
    equipmentSession=function()
        return {inventory={snapshot_equipment=function()return {}end},discard=function()end,
            commit=function()return queue:submit({{slot=4,item=item}})end}
    end,
    context=function()return {prepare=yes,cleanup=function()posts=posts+1 end}end}
local config=Config.load({'test'},function()return {spells={
    pre={{commands={'prepare()'}}},post={{commands={'cleanup()'}}}}}end)
local service=Service.new(deps)
globals={event_system=service}
local function reset()
    now=0;sent=0;resumed=0;posts=0;mob.index=2;me.x=1
    queue=Queue.new({read=function()return {}end,valid=yes,clock=clock,send=function()end,report=error})
    service.runtime=Runtime.new(config,deps)
    gate.attach({clock=clock,position=position,enabled=yes,
        pause=function(token)assert(not owner);owner=token;return true,42 end,
        release=function(token)assert(token==owner);owner=nil end})
    reactions.attach({clock=clock,player=position,mob=lookup,enabled=yes,zone=function()return 1 end,
        preempt=gate.preempt,cancelMovement=function()end,faceAway=function()turns=turns+1 end,
        restore=function()end})
    gate.tick()
end
local function frame(t,x)
    now=t;me.x=x or me.x
    gate.tick();queue:tick();service.runtime:tick()
end
local source=assert(io.open('lib/action-processing.lua'))
local chunk=assert(loadstring(assert(source:read('*a'):match('(function sendObservedAction.-)function sendTargetedRangedAttack'))))
source:close()
local env=setmetatable({actionWait=Wait,actionCategories=require('./meta/outgoing-action-categories'),
    targetedAction=require('./lib/targeted-action'),actionStateManager={isActing=function()return false end},
    smartMove={reschedule=function(_,id)assert(id==42);resumed=resumed+1 end},
    coroutine={sleep=coroutine.yield},os={clock=clock}},{__index=_G})
setfenv(chunk,env);chunk()
local worker,context
local function resume()
    local ok,value=coroutine.resume(worker);assert(ok,value);return value
end
local function start()
    context={action={}}
    worker=coroutine.create(function()return env.sendSpellCastingCommand(spell,200,context)end)
    assert(resume()==0.1 and owner and #service.runtime.pending==1 and sent==0)
    assert(queue.batches[1].ops[1].state=='sent') -- gear begins before settling
    return owner
end
local function ack()queue:ack(4,item)end
local function complete()
    assert(sent==1)
    Wait.observe({kind='spell',phase='mid',id=144,target_id=200},now)
    Wait.observe({kind='spell',phase='post',id=144,target_id=200,outcome='completed'},now)
    service.runtime:complete('spell',144,200,'completed')
    assert(math.abs(resume()-2)<0.001 and not owner)
    now=now+2;assert(resume() and posts==1)
end
local function emergency()
    local before=turns
    reactions.faceAway({kind='enemy_ability',actor=mob,id=12},{allow_offensive_magic=true})
    assert(not owner and turns==before+1)
    reactions.clear()
end
-- An existing follow job on an already stationary player adds no delay.
reset();frame(0.15);frame(0.3)
local r=start();ack()
assert(owner==r and r.sent_at==0.3 and r.still_at==0.3)
complete();assert(resumed==1)
-- Movement changes reset the quiet period. Preserve the pre set until dispatch.
reset();r=start();frame(0.1,2);ack()
local after=false
queue:barrier(function()after=true end)
frame(0.2,3);frame(0.4)
assert(not after and sent==0 and r.gear_at==0.1)
frame(0.46);assert(after and sent==1 and r.sent_at==0.46)
emergency();assert(r.preempted and not r.outcome)
complete();assert(resumed==0 and context._dispatchPreempted)
-- Movement finishes first. A later acknowledgment dispatches immediately.
reset();r=start();frame(0.15);frame(0.3);frame(0.4);ack()
assert(r.still_at==0.3 and r.sent_at==0.4);complete()
-- Preempt either dependency. Releasing the reaction before the acknowledgment
-- must never revive a pending spell or run its post rules twice.
for _,early in ipairs({true,false})do
    reset();r=start();if early then ack()end
    emergency();frame(0.1);assert(r.outcome=='cancelled' and posts==1)
    if not early then ack()end
    frame(0.3);assert(not resume() and sent==0 and posts==1 and resumed==0)
end
reset();r=start();mob.index=3;ack();frame(0.1);frame(0.3)
assert(not resume() and not owner and sent==0 and posts==1)
reset();r=start();ack()
for i=1,21 do frame(i/10,i)end
assert(not resume() and not owner and sent==0 and posts==1)
reset();r=start();service:clear('reloaded');ack()
assert(not resume() and not owner and sent==0 and posts==1)
-- Even without a configured spell lifecycle the service uses the same gate.
reset()
service.runtime=Runtime.new(Config.load({'empty'},function()return {}end),deps)
context={action={}}
worker=coroutine.create(function()return env.sendSpellCastingCommand(spell,200,context)end)
assert(resume()==0.1 and owner and sent==0)
emergency();frame(0.1);frame(0.3)
assert(not resume() and sent==0 and not owner and resumed==0)
print('PASS: spell dispatch overlap, stationary follow, execution protection, priority, target change, timeout and reload')
