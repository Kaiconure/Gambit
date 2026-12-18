local json=require('./lib/jsonlua')
local guard=require('./lib/action-errors')
local base='./settings/namespaces/boss/_cod/'
local function read(path)
    local f=assert(io.open(path))
    local data=json.parse(f:read('*a'))
    f:close()
    return data
end
local boss={name='Cloud of Darkness',id=10,hpp=90,distance=6,spawn_type=16}
local volto=read(base..'actions/lib/volto-oscuro.json')
local cod=volto.vars.cod
local add={id=20,name='Volto Oscuro',hpp=100,x=0,y=0,distance=9}
local second={id=21,name='Volto Oscuro',hpp=100,x=3,y=0,distance=16}
local adds={add,second}
local bard,tank,threat=true,true,nil
local selectedSpell
local experiment={
    vars={cod=cod}, scopes={zone=1}, constants={spell_distance=20}, me={is_engaged=true},time=100,
    ipairs=ipairs,
    partyNames=function()return bard and {'Bard'} or {} end,
    findMob=function(name)return name=='Cloud of Darkness' and boss or add end,
    findMobs=function()return adds end,
    findMemberTargetedBy=function(mob,selector)
        assert(selector=='~fighters' or selector=='mages')
        return mob==add and threat or nil
    end,
    hasEffect=function(mob)return mob.asleep end,
    canUseSpell=function(name)selectedSpell=name;return true end,
    isPrimaryTank=function()return tank end,
    selfMatches=function()return true end,
    setVar=function(key,value)cod[assert(key:match('^cod%.(.+)$'))]=value;return value end
}
local factory=require('./lib/execution-factory')
local findVictim=experiment.findMemberTargetedBy
experiment.findMemberTargetedBy=function(...)
    experiment.member=findVictim(...)
    return experiment.member
end
experiment.execute=function(code,...)return factory.execute(code,experiment,...)end
experiment.findMobWhere=function(id,predicate)
    for _, candidate in ipairs(adds) do
        if candidate.hpp > 0 and (id==candidate.id or id==candidate.name) then
            experiment.mob=candidate
            experiment.name=candidate.name
            experiment.id=candidate.id
            experiment.race=candidate.race
            experiment.models=candidate.models
            if experiment.execute(predicate) then return candidate end
        end
    end
end
experiment.executeLua=function(code,...)return factory.executeLua(code,experiment,...)end
local function run(key,...)
    local evaluate=type(cod[key])=='table' and experiment.executeLua or experiment.execute
    return evaluate(cod[key],...)
end
assert(run('probe_slot',101,100)==0 and run('probe_slot',102,100)==1)
assert(run('probe_slot',104,100)==2 and run('probe_slot',106,100)==3)
assert(run('lullaby_ready'))
experiment.getMobByTarget=function()return experiment.bt end
experiment.movementAvailable=function()return true end
add.spawn_type,second.spawn_type=16,16
local function selectAdd() return experiment.executeLua(cod.choose_add) end
local function focus(id) experiment.execute(cod.set_focus,id) end
assert(run('lullaby_mode') and run('choose_lullaby')==add and selectedSpell=='Horde Lullaby II')
second.asleep=true
assert(run('choose_lullaby')==add and selectedSpell=='Foe Lullaby II')
assert(selectAdd()==add.id)
second.asleep=false
second.race=5
assert(selectAdd()==second.id)
second.race,second.models=nil,{1,388,230,230,230,230,338}
assert(selectAdd()==second.id)
second.race=3
assert(selectAdd()==add.id)
second.race=5
focus(add.id)
assert(selectAdd()==add.id)
focus(second.id)
threat={hpp=75}
assert(selectAdd()==second.id)
local provoke=volto.contributions[2].actions[2]
experiment.canUseAbility=function(name)return name=='Provoke' end
tank=false
assert(experiment.execute(guard.normalizeWhen(provoke.when)) and experiment.mob==add)
tank=true
experiment.canUseSpell=function(name)return name=='Flash' end
local flash=read(base..'actions/lib/common/pld.json').contributions[1].actions[1]
assert(experiment.execute(guard.normalizeWhen(flash.when)) and experiment.mob==add)
experiment.time=102.9
assert(selectAdd()==second.id)
threat=nil
assert(selectAdd()==second.id and not cod.rescue)
experiment.time=104
threat={hpp=75}
assert(selectAdd()==second.id)
experiment.time=107
assert(selectAdd()==add.id)
threat=nil
assert(selectAdd()==second.id)
threat={hpp=50}
assert(selectAdd()==add.id)
add.asleep=true
assert(selectAdd()==second.id)
add.asleep=false
threat=nil
for _,job in ipairs({'PLD','WAR','THF'}) do
    tank=job=='PLD'
    experiment.me.main_job=job
    experiment.bt=second
    focus(add.id)
    assert(run('engagement_target')==add and run('should_switch') and not run('use_add_engagement'))
    experiment.bt=add
    assert(not run('should_switch') and run('use_add_engagement'))
    focus(0)
    assert(run('engagement_target')==boss and run('should_switch'))
end
local alternate=read('./settings/namespaces/boss/_cod2/actions/lib/common/common.json').vars.cod
cod.start_add_when=alternate.start_add_when
assert(selectAdd()==0)
cod.surge={scope=1,boss=boss.id,active=true}
assert(selectAdd()==second.id)
focus(second.id)
cod.surge.active=false
assert(selectAdd()==second.id)
second.hpp=0
assert(selectAdd()==0 and run('engagement_target')==boss)
local broadcast=volto.contributions[1].actions[1]
experiment.me.id,experiment.zone_id=100,293
experiment.findPrimaryTank=function()return experiment.me end
experiment.format=string.format
local message
experiment.sendParty=function(command,selector)
    assert(selector=='~me')
    message=command
end
local function publish(id)
    assert(experiment.execute(guard.normalizeWhen(broadcast.when)))
    for _,command in ipairs(broadcast.commands) do experiment.execute(command) end
    assert(message=='gbt fn -n cod/add-focus zone:293 caller:100 id:'..id)
    local receive=volto.functions[3]
    experiment.params={caller=100,zone=293,id=id}
    experiment.type=type
    experiment.me={id=101}
    experiment.findPrimaryTank=function()return {id=100} end
    cod.focus=nil
    assert(experiment.execute(guard.normalizeWhen(receive.when)))
    experiment.execute(receive.commands[1])
    assert(run('focus_id')==id)
    experiment.me.id=100
end
publish(0)
cod.surge.active=true
publish(add.id)
assert(run('engagement_target')==add)
print('PASS: shared Volto focus, Flash/Provoke grace, emergencies, fighter retargeting and red-eye completion')
