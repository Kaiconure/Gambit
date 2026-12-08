local Observation=require('./lib/action-observation')
local SelfSpell=require('./lib/self-spell-state')
local Service=require('./lib/events/init')
local spell={id=10,en='Fire',name='Fire',element=0,cast_time=3,targets={Enemy=true}}
local target={id=200,name='Enemy',index=2,spawn_type=16}
local globals={}
local order={}
local state={setSpellStart=function(_,resource,id)
    assert(resource==spell and id==200); order[#order+1]='state-start'
end,setSpellCompleted=function(_,interrupted)
    order[#order+1]=interrupted and 'state-interrupted' or 'state-completed'
end}
local deps={externalSelfSpells=true,externalEnemyActions=true,
    resources={spells={[10]=spell},job_abilities={}},
    windower={ffxi={get_player=function() return {id=100} end,
        get_mob_by_id=function(id) if id==200 then return target end end},
        register_event=function() end},
    observeSelfSpell=function(observation) SelfSpell.apply(observation,state,globals,function() return 50 end) end,
    afterSelfSpell=function() order[#order+1]='report' end}
local service=Service.new(deps)
service.runtime={pending={},spellStarted=function(_,id,targetId)
    assert(id==10 and targetId==200 and globals.isSpellCasting)
    assert(globals.last_spell.status=='casting'); order[#order+1]='mid'
end,complete=function(_,kind,id,_,outcome)
    assert(kind=='spell' and not globals.isSpellCasting)
    assert(globals.currentSpell==nil and globals.spellTarget==nil)
    order[#order+1]=outcome
end}
local function action(category,param,id,message)
    return {actor_id=100,category=category,param=param,
        targets={{id=200,actions={{param=id,message=message}}}}}
end
assert(service:selfSpellAction(action(8,24931,10)))
assert(table.concat(order,',')=='state-start,mid,report')
assert(globals.last_spell.target.id==200 and globals.last_spell.target.name=='Enemy')
order={}
local completed=action(4,10,123,0)
assert(service:selfSpellAction(completed))
assert(table.concat(order,',')=='state-completed,completed,report')
assert(globals.last_spell.status=='completed')
assert(globals.spellCastDeadline==nil)
order={}; service:action(completed)
assert(#order==0) -- Later action listener must not apply/dispatch the same spell twice.
service:selfSpellAction(action(8,24931,10))
order={}; service:selfSpellAction(action(8,28787,0))
assert(table.concat(order,',')=='state-interrupted,interrupted,report')
assert(globals.last_spell.status=='interrupted')
order={}; service:selfSpellAction(completed) -- Post without start still records history and dispatches.
assert(table.concat(order,',')=='completed,report')
service:selfSpellAction(action(8,24931,10))
order={}; service:selfSpellAction(action(4,10,0,88))
assert(table.concat(order,',')=='state-completed,failed,report')
service.runtime=nil
assert(service:selfSpellAction(action(8,24931,10)))
assert(globals.isSpellCasting) -- State works without an active event file.
local unrelated=action(8,24931,10); unrelated.actor_id=300
assert(not Observation.selfSpell(unrelated,deps.windower.ffxi,deps.resources))
local unknown=action(8,24931,999)
assert(service:selfSpellAction(unknown) and globals.isSpellCasting and not globals.currentSpell)
service:selfSpellAction(action(8,28787,0))
assert(not globals.isSpellCasting)
service:selfSpellAction(action(8,24931,10))
assert(not SelfSpell.expire(state,globals,55.99) and globals.isSpellCasting)
order={}
assert(SelfSpell.expire(state,globals,56))
assert(table.concat(order,',')=='state-interrupted')
assert(not globals.isSpellCasting and globals.currentSpell==nil and globals.spellTarget==nil)
assert(globals.last_spell.status=='timed_out' and globals.last_spell.time==56)
assert(not SelfSpell.expire(state,globals,57))
service:selfSpellAction(unknown)
assert(not SelfSpell.expire(state,globals,62.99))
assert(SelfSpell.expire(state,globals,63))
print('PASS: self spell state/history precede lifecycle, reporting follows, interruption/rejection, post-only, dedup and no-event state')

local Config=require('./lib/events/config')
local Runtime=require('./lib/events/runtime')
local post
local runtime=Runtime.new(Config.load({'test'},function()
    return {spells={post={{commands={'capture(event)'}}}}}
end),{clock=function() return 50 end,
    context=function() return {capture=function(event) post=event end} end,
    report=function(message) error(message) end,
    equipmentSession=function() return {inventory={snapshot_equipment=function() return {} end},
        discard=function() end,commit=function() end} end,
    barrier=function(fn) fn(true) end})
service.runtime=runtime
runtime:submit({kind='spell',id=10,target=target},function() return true end)
local absorbed=action(4,10,44,32768+7)
table.insert(absorbed.targets,1,{id=201,actions={{param=85,message=252}}})
assert(service:selfSpellAction(absorbed))
assert(post.completed and post.absorbed and post.absorbed_amount==44 and not post.dealt_damage and post.damage==nil)
assert(post.results[1].target_id==201 and post.results[1].damage==85 and post.results[1].dealt_damage)
assert(post.results[2].messages[1]==7 and post.results[2].effects[1].param==44 and #runtime.pending==0)

local Result=require('./lib/spell-result')
local healing=Result.targets({{id=100,actions={{param=120,message=7}}}},{targets={Party=true}},deps.windower.ffxi)[1]
assert(healing.healing==120 and not healing.absorbed)
local zero=Result.targets(action(4,10,0,7).targets,spell,deps.windower.ffxi)[1]
assert(zero.absorbed_amount==0 and not zero.absorbed)
print('PASS: spell post selects the requested AoE target, exposes normalized results, and distinguishes absorption from damage and cures')
