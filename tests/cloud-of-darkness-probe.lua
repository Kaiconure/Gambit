local Config=require('./lib/events/config')
local Runtime=require('./lib/events/runtime')
local reactions=require('./lib/reactions')
local spellResult=require('./lib/spell-result')
local guard=require('./lib/action-errors')
local json=require('./lib/jsonlua')
local base='./settings/namespaces/boss/_cod/'
local function read(path)
    local file=io.open(path)
    if not file then return end
    local value=json.parse(file:read('*a'))
    file:close()
    return value
end

local boss={id=10,name='Cloud of Darkness',index=3,hpp=80,valid_target=true,spawn_type=16}
local now,surge=100,nil
local sent={}
local restored=0
local function client(job)
    reactions.attach({clock=function()return now end,zone=function()return 293 end,
        enabled=function()return true end,player=function()return {} end,
        targetId=function()return boss.id end,mob=function()return boss end,
        cancelMovement=function()end,faceAway=function()end,restore=function()restored=restored+1 end})
    local config=Config.load({base..'events/'..job..'.json',base..'events/(all).json','./events/(all).json'},read)
    for _,section in ipairs({'spells','enemy_abilities'}) do
        for _,rules in pairs(config.rules[section]) do
            if type(rules)=='table' then
                for i=#rules,1,-1 do
                    local source=rules[i].source or ''
                    if not source:find('/_cod/',1,true) and not source:find('reactions/face-away',1,true) then
                        table.remove(rules,i)
                    end
                end
            end
        end
    end
    local run=Runtime.new(config,{clock=function()return now end,report=function(err)error(err)end,
        barrier=function(fn)fn(true)end,
        equipmentSession=function()return {inventory={snapshot_equipment=function()return {} end},
            discard=function()end,commit=function()end}end,
        context=function(_,variables)
            return setmetatable({vars=variables.vars,scopes={zone=1},zone_id=293,me={name='Steris'},
                getActionVar=function()return surge end,setActionVar=function(_,value)surge=value end,
                selfMatches=function(selector)return job=='rdm' and selector=='rdm.1' end,
                sendParty=function(command,targets)assert(targets=='fighters');sent[#sent+1]=command end,
                bt=boss,log=function()end,format=string.format,unixTime=function()return math.floor(now)end,
                reactions=reactions},{__index=_G})
        end})
    return run
end
local function ability(run,name)
    run:observe({kind='enemy_ability',id=100,name=name,actor=boss,completed=true},'post')
end
local function spell(run,name)
    local cast=false
    run:submit({kind='spell',id=name=='Stone' and 159 or 161,name=name,target=boss},
        function()cast=true;return true end)
    return cast
end
local function result(run,message,amount)
    local results=spellResult.targets({{id=boss.id,actions={{message=message,param=amount}}}},
        {targets={Enemy=true}},{get_mob_by_id=function()return boss end})
    assert(run:complete('spell',159,boss.id,'completed',results))
end
local rdm=client('rdm')
ability(rdm,'Primordial Surge')
assert(surge and surge.started_at==100 and reactions.blocksMovement() and not reactions.suppresses('offensive_magic'))
assert(surge.probe_after==now+6)
local gravityCast=false
rdm:submit({kind='spell',id=217,name='Gravity II',target=boss},function()gravityCast=true;return true end)
assert(gravityCast and surge.attempts==0 and not surge.request)
assert(rdm:complete('spell',217,boss.id,'completed'))
now=now+5.99
assert(not spell(rdm,'Stone') and surge.attempts==0 and not surge.request)
now=surge.probe_after
assert(not spell(rdm,'Aero'))
assert(spell(rdm,'Stone'));result(rdm,7,0)
assert(#sent==0 and spell(rdm,'Stone'));result(rdm,7,44)
assert(surge.result=='absorbs_magic' and not spell(rdm,'Stone') and #sent==1)
assert(sent[1]:match('boss:10 started:100 caster:Steris'))
ability(rdm,'Waning Vigor')
assert(not spell(rdm,'Stone'))
now=now+4.01;reactions.tick(true)
assert(spell(rdm,'Stone'));result(rdm,2,70)
ability(rdm,'Primordial Surge')
assert(not spell(rdm,'Stone') and surge.attempts==0 and surge.probe_after==now+6)
now=surge.probe_after
assert(spell(rdm,'Stone'));result(rdm,2,60)
assert(#sent==1 and surge.result=='takes_magic' and not spell(rdm,'Stone'))
ability(rdm,'Expunge')
now=now+4.01;reactions.tick(true)
ability(rdm,'Primordial Surge')
now=surge.probe_after
assert(spell(rdm,'Stone'));result(rdm,7,0)
assert(spell(rdm,'Stone'));result(rdm,2,0)
assert(not spell(rdm,'Stone') and not surge.result and #sent==1)

surge=nil
local fighter=client('pld')
ability(fighter,'Primordial Surge')
assert(reactions.blocksAction('weapon_skill',nil,boss.id))
local resume=read(base..'actions/lib/volto-oscuro.json').functions[1]
local env={vars={cod={surge=surge}},scopes={zone=1},zone_id=293,
    params={zone=293,boss=boss.id,started=surge.started_at,caster='Steris'},partyNames=function()return {'Steris'}end,
    reactions=reactions,log=function()end,abs=math.abs,type=type}
env.findMobWhere=function()env.mob=boss;return boss end
local compiled={name=resume.name,commands={},_whenFn=assert(loadstring('return '..guard.normalizeWhen(resume.when)))}
assert(guard.compileBlock(compiled,resume,'commands',compiled.commands))
local function release()
    if not guard.when(compiled,env) then
        assert(not compiled._runtimeError,compiled._runtimeError and compiled._runtimeError.message)
        return false
    end
    return guard.commands(compiled,env,'commands')
end
env.params.started=surge.started_at-45;assert(not release())
env.params.started=surge.started_at+1;env.params.caster='Other';assert(not release())
local beforeRestore=restored
env.params.caster='Steris';assert(release())
assert(restored==beforeRestore+1)
assert(not reactions.blocksAction('weapon_skill',nil,boss.id) and reactions.suppresses('offensive_magic',boss.id))
ability(fighter,'Expunge')
now=now+4.01;reactions.tick(true)
assert(not reactions.active())
print('PASS: namespace probe limits, positive and negative outcomes, and early physical release with a separate magic hold')

local volto=read(base..'actions/lib/volto-oscuro.json')
local cod=volto.vars.cod
local add={id=20,name='Volto Oscuro',hpp=100,x=0,y=0,distance=9}
local second={id=21,name='Volto Oscuro',hpp=100,x=3,y=0,distance=16}
local adds={add,second}
local bard,tank,threat,focus=true,true,nil,0
local selectedSpell
local experiment={
    vars={cod=cod}, scopes={zone=1}, constants={spell_distance=20}, me={is_engaged=false},
    ipairs=ipairs, unixTime=function()return now end,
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
        if id==candidate.id or id==candidate.name then
            experiment.mob=candidate
            experiment.name=candidate.name
            experiment.id=candidate.id
            experiment.race=candidate.race
            experiment.models=candidate.models
            if experiment.execute(predicate) then return candidate end
        end
    end
end
local function run(key)return experiment.execute(cod[key])end
local function selectAdd()
    return run('lullaby_mode') and run('choose_lullaby_pull') or run('choose_add')
end
cod.lullaby_experiment=true
assert(selectAdd()==0 and run('engagement_target')==boss)
assert(run('choose_lullaby')==add and selectedSpell=='Horde Lullaby II')
second.asleep=true
assert(run('choose_lullaby')==add and selectedSpell=='Foe Lullaby II')
threat={hpp=100}
assert(selectAdd()==0)
now=now+cod.lullaby_grace
focus=selectAdd()
assert(focus==add.id)
cod.focus={id=focus,zone=1}
assert(run('engagement_target')==boss)
tank=false
assert(run('engagement_target')==add)
add.asleep=true
assert(not run('choose_lullaby') and selectAdd()==0 and run('engagement_target')==boss)
add.asleep=false
cod.focus=nil
assert(selectAdd()==0)
threat.hpp=cod.mage_emergency_hpp
assert(selectAdd()==add.id)
threat=nil
bard=false
assert(not run('lullaby_mode') and selectAdd()==add.id)
bard=true
cod.lullaby_experiment=false
assert(not run('lullaby_mode') and selectAdd()==add.id)
print('PASS: Bard experiment selects Lullaby, defers add focus, keeps the tank on the boss, and falls back without a Bard')
local provoke=volto.contributions[2].actions[2]
experiment.canUseAbility=function(name)return name=='Provoke' end
local function shouldProvoke()
    return experiment.execute(guard.normalizeWhen(provoke.when))
end
threat={hpp=100}
assert(shouldProvoke())
cod.focus={id=add.id,zone=1}
assert(not shouldProvoke())
cod.focus=nil
experiment.bt=add
assert(not shouldProvoke())
experiment.bt=nil
add.asleep=true
assert(not shouldProvoke())
add.asleep=false
threat=nil
assert(not shouldProvoke())
print('PASS: WAR can Provoke a mage-threatening add outside the shared focus with the Bard mode disabled')
add.asleep=true
assert(selectAdd()==0)
second.asleep=false
assert(selectAdd()==second.id)
adds={add}
assert(selectAdd()==add.id)
adds={add,second}
add.asleep,second.asleep=false,false
second.race=5
assert(selectAdd()==second.id)
second.race,second.models=nil,{1,388,230,230,230,230,338}
assert(selectAdd()==second.id)
second.race=3
assert(selectAdd()==add.id)
second.race=5
cod.focus={id=add.id,zone=1}
assert(selectAdd()==add.id)
cod.focus=nil
threat={hpp=50}
assert(selectAdd()==add.id)
threat=nil
second.asleep=true
assert(selectAdd()==add.id)
second.asleep=false
print('PASS: Tarutaru priority applies on fresh selection and defers to mage threats and current focus')
local originalTarget=second
experiment.me.is_engaged=true
experiment.bt=originalTarget
cod.focus={id=second.id,zone=1}
threat={hpp=75}
tank=true
assert(selectAdd()==add.id)
cod.focus={id=add.id,zone=1}
assert(run('engagement_target')==add)
tank=false
assert(run('engagement_target')==originalTarget and run('on_focused_add'))
originalTarget.hpp=0
assert(run('engagement_target')==add and not run('on_focused_add'))
print('PASS: PLD peels a mage-threatening add while other fighters finish their current add before assisting')

local bardConfig=read(base..'actions/lib/common/brd.json')
local songs=bardConfig.vars.cod_bard
local recipient={id=11,distance=7}
local songContext={vars=bardConfig.vars,scopes={zone=1},me={id=12},ipairs=ipairs,
    unixTime=function()return now end,partyNames=function()return {'Recipient'} end,
    partyByName=function()return recipient end,hasEffect=function()return recipient.buffed end}
local function needsSong(song)
    return factory.execute(songs.song_needed,songContext,song)
end
assert(#songs.songs==3 and needsSong(songs.songs[1]))
recipient.distance=9
assert(not needsSong(songs.songs[1]))
recipient.distance=7
recipient.buffed=true
assert(not needsSong(songs.songs[1]))
recipient.buffed=false
songs.last_cast={March={zone=1,at=now}}
assert(not needsSong(songs.songs[1]) and needsSong(songs.songs[2]))
now=now+songs.song_retry
assert(needsSong(songs.songs[1]))
local songAction=bardConfig.contributions[1].actions[1]
assert(guard.compileBlock(songAction,songAction,'commands',{}))
local gear=read('./settings/players/Miyajima/events/brd.vars.json').vars.gear
assert(gear.songs.mid.range.name=='Miracle Cheer')
print('PASS: three-song Bard support checks range, existing effects, and the per-song retry window')
