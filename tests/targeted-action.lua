local submitted, fields
local mob={id=123,index=45,valid_target=true}
windower={ffxi={get_mob_by_id=function(id) assert(id==123);return mob end}}
packets={new=function(direction,id,data)
    assert(direction=='outgoing' and id==0x01A);fields=data;return data
end,inject=function(packet) submitted=packet end}
local targeted=require('./lib/targeted-action')
assert(targeted.send(3,{id=59},123))
assert(fields.Target==123 and fields['Target Index']==45 and fields.Category==3 and fields.Param==59)
assert(fields['X Offset']==0 and fields['Y Offset']==0 and fields['Z Offset']==0)
mob.index=46
assert(targeted.send(9,{id=5},123))
assert(fields['Target Index']==46 and fields.Category==9 and fields.Param==5)
local shot={}
assert(targeted.send(0x10,nil,123,shot))
assert(fields.Target==123 and fields['Target Index']==46 and fields.Category==0x10 and fields.Param==0)
local wait=require('./lib/action-wait')
local now=os.clock()
wait.observe({kind='ranged_attack',phase='mid',id=0,target_id=123},now)
wait.reject(nil,now)
wait.observe({kind='spell',phase='mid',id=5,target_id=123},now)
wait.observe({kind='ranged_attack',phase='post',id=0,target_id=456,outcome='completed'},now)
assert(shot.started_at and not shot.outcome)
wait.observe({kind='ranged_attack',phase='post',id=0,target_id=123,outcome='completed'},now)
assert(shot.outcome=='completed')
wait.release(shot)
submitted=nil;mob.valid_target=false
assert(not targeted.send(3,{id=59},123) and not submitted)
mob=nil;assert(not targeted.send(9,{id=5},123))
assert(not targeted.send(7,{id=5},123))

local file=assert(io.open('lib/action-processing.lua'))
local source=file:read('*all');file:close()
source=source:gsub("('[^'\r\n]*'):format", '(%1):format'):gsub('("[^"\r\n]*"):format', '(%1):format')
assert(loadstring(source))
local body=assert(source:match('(local function rangedTargetAvailable.-)function sendObservedAction'))
    ..assert(source:match('(function sendSpellCastingCommand.-)function string_trim'))
local passed
local casting=false
local env=setmetatable({actionStateManager={isActing=function() return casting end},
    actionWait=require('./lib/action-wait'),
    actionCategories=require('./meta/outgoing-action-categories'),
    sendObservedAction=function(category,spell,target,context,policy,pause,ignore)
        assert(category==3 and target==123 and policy.start and policy.padding==2 and pause)
        passed=true; return true
    end},{__index=_G})
local chunk=assert(loadstring(body));setfenv(chunk,env);chunk()
assert(env.sendSpellCastingCommand({id=59,cast_time=1},123,{}) and passed)
casting=true;passed=false
local success,result=env.sendSpellCastingCommand({id=59,cast_time=1},123,{})
assert(not success and not passed and result.outcome=='busy' and not result.started and not result.dispatched)
casting=false
env.smartMove={current={runningHook=true}}
local stopped, faced=false,false
local clock, turnAt=0,nil
local turns=0
local enemy={id=123,valid_target=true}
env.windower={ffxi={run=function(value) stopped=value==false end,
    get_mob_by_id=function(id) assert(id==123); return enemy end,
    get_mob_by_target=function(symbol)
        if symbol=='me' then return {id=7} end
        assert(symbol=='t'); return enemy
    end}}
env.directionality={
    faceTarget=function(mob) assert(mob==enemy and stopped); turnAt=clock; turns=turns+1; return 0 end,
    turnSettlingTime=function(duration)
        assert(duration==2/3)
        return turnAt and math.max(0, turnAt+duration-clock) or 0
    end,
    facing=function(_, mob)
        assert(mob==enemy)
        faced=turnAt~=nil and clock-turnAt>=0.72
        return faced
    end,
}
env.os={clock=function() return clock end}
local sentAt
env.coroutine={sleep=function(duration)
    clock=clock+duration
    if sentAt and clock-sentAt>=1.5 then
        wait.observe({kind='ranged_attack',phase='post',id=0,target_id=123,outcome='completed'},clock)
    elseif sentAt and clock-sentAt>=1.2 then
        wait.observe({kind='ranged_attack',phase='mid',id=0},clock)
        wait.reject(nil,clock)
        wait.observe({kind='spell',phase='mid',id=5,target_id=123},clock)
    end
end}
env.RANGED_ATTACK_DELAY=15
env.sendObservedAction=function(category,resource,id,context,policy,pause)
    assert(category==0x10 and resource==nil and id==123 and policy.start_timeout==3 and policy.result_timeout==15)
    assert(policy.padding==0 and not pause and stopped and faced)
    return true
end
assert(env.sendTargetedRangedAttack(123,{},0))
assert(turns==1 and clock>=0.72, 'a late heading update should be re-read before issuing another turn')
stopped,faced,turnAt=false,false,nil
env.settings={verbosity=0}
env.VERBOSITY_DEBUG=9
env.actionStateManager.getRangedAttack=function() return {time=0} end
env.actionStateManager.getRangedAttackSuccessful=function() return true end
env.sendActionCommand=function(command)
    assert(stopped and faced and command=='input /ra <t>;')
    sentAt=clock
end
assert(env.sendRangedAttackCommand({id=123,symbol='t'},{},0))
assert(clock-sentAt>=1.5)
env.globals={isRangedAttacking=true}
env.actionStateManager.markRangedAttackCompleted=function(_, succeeded) assert(succeeded==false) end
env.smartMove.current=nil
env.smartMove.cancelJob=function() end
env.coroutine.sleep=function(duration)
    clock=clock+duration
    if sentAt then
        if clock-sentAt>=0.5 then enemy.hpp=0
        else wait.observe({kind='ranged_attack',phase='mid',target_id=123},clock) end
    end
end
local completed,lost=env.sendRangedAttackCommand({id=123,symbol='t'},{},5)
assert(not completed and lost.outcome=='target_unavailable' and lost.started)
assert(clock-sentAt<0.7 and not env.globals.isRangedAttacking)
enemy.hpp=100
sentAt=nil
env.smartMove.current=nil
local resumed
env.smartMove.cancelJob=function() stopped=true; return 42 end
env.smartMove.reschedule=function(_,id) assert(id==42); resumed=true end
stopped,faced,turnAt=false,false,nil
assert(env.sendTargetedRangedAttack(123,{},0) and resumed)
local priorTurn = clock
turnAt = priorTurn
env.directionality.facing = function() return true end
env.directionality.faceTarget = function() error('already facing after the previous turn') end
assert(env.sendTargetedRangedAttack(123,{},0))
assert(clock >= priorTurn + 2/3, 'a previous face call must settle before dispatch')
local preparationStarted=clock
env.directionality.facing=function() return false end
env.directionality.faceTarget=function() turnAt=clock; return 0 end
assert(not env.sendTargetedRangedAttack(123,{},0))
assert(clock==preparationStarted+1.5, 'failed facing must respect the overall preparation budget')
env.directionality.facing=function() return true end
file=assert(io.open('lib/action-context.lua'))
local contextSource=file:read('*a'); file:close()
local wrapper=assert(contextSource:match('(local function rangedTargetId.-context%.shootAt = function.-\n    end)'))
local equipped=true
local current=enemy
current.hpp,current.distance=100,25*25
env.windower.ffxi.get_mob_by_id=function(id) assert(id==123); return current end
env.context={canRangedAttack=function() return equipped end}
chunk=assert(loadstring(wrapper));setfenv(chunk,env);chunk()
assert(env.context.shootAt(123,0) and env.context.shootAt({id=123},0))
assert(env.context.shootAt({mob={id=123}},0))
assert(not env.context.shootAt('123',0) and not env.context.shootAt(nil))
assert(env.context.canShootAt(123) and env.context.canShootAt({mob={id=123}}))
current.distance=25*25+1
assert(not env.context.canShootAt(123))
current.distance=16
current.hpp=0
assert(not env.context.canShootAt(123))
current.hpp=100
equipped=false
assert(not env.context.canShootAt(123))
equipped=true
casting=true
assert(not env.context.canShootAt(123))
print('PASS: targeted packets and spell delegation to shared wait policy')
for _, path in ipairs({'lib/action-state-manager.lua'}) do
    local f=assert(io.open(path));local text=f:read('*all');f:close()
    text=text:gsub("('[^'\r\n]*'):format", '(%1):format'):gsub('("[^"\r\n]*"):format', '(%1):format')
    assert(loadstring(text,'@'..path))
end
print('PASS: state-manager syntax')
