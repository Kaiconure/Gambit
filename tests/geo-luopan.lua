local factory = require('./lib/execution-factory')
local guard = require('./lib/action-errors')
local function read(path)
    local f = assert(io.open('settings/namespaces/' .. path))
    local data = require('./lib/jsonlua').parse(f:read('*a'))
    f:close()
    return data
end

local battle = read('_base/actions/geo.json').battle
local profile = read('battle/actions/lib/common/geo.json')
local release = profile.contributions[1].actions[1]
local config = read('_base/actions/lib/common/geo.json').vars.geomancy
assert(battle[3].slot == 'normal-engagement' and battle[4].when[1] == "hasBuff('Entrust')")
local prepare,enemy,party,shield,life,boost=unpack(battle,5,10)
assert(battle[11].slots[1] == 'priority-debuffs' and battle[12].when[2] == 'vars.geomancy.indi_spell')
for i=6,7 do
    assert(battle[i].frequency == 5 and battle[i].miss_frequency == 1)
end
assert(release.delay == 5 and release.frequency == 10)

local ready, abilityReady, now = true, true, 0
local ally = {valid_target=true, is_participant=true, distance=10}
local ctx = {
    vars={geomancy=config}, constants={spell_distance=20},
    bt={id=1,valid_target=true, distance=15, x=0,y=0}, pet={id=2,x=7,y=0},
    actionType='battle',me={hpp=100},hasBuff=function()return false end,
    distanceBetween=function(a,b) return math.abs(a.x-b.x) end,
    any=function(name,list) return list[1] == name end,
    canUseAbility=function(name) return abilityReady end
}
local luopan=require('./lib/luopan')
luopan.attach(ctx,function()return now end)
ctx.executeLua=function(code) return factory.executeLua(code,ctx) end
ctx.partyByName=function() ctx.member=ally; return ally end
ctx.canUseSpell=function(name)
    assert(name and name==config.geo_spell)
    ctx.spell={en=name,targets={Enemy=name=='Geo-Frailty',Party=name=='Geo-Fury'}}
    return ready
end
local function eligible(action)
    return factory.execute(guard.normalizeWhen(action.when),ctx)
end
assert(not eligible(release))
now=3
assert(eligible(release))
ready=false
assert(not eligible(release))
ready, abilityReady=true, false
assert(not eligible(release))
abilityReady=true
ctx.pet.x=6
assert(not eligible(release))
ctx.pet.x=7
ctx.bt.distance=21
assert(not eligible(release))
now=6
assert(eligible(release))
ctx.pet=nil
assert(not eligible(enemy))
ctx.bt.distance=15
assert(eligible(enemy) and not eligible(party))
assert(prepare.frequency==0 and not eligible(prepare))
local selected
ctx.canUseAbility=function(name) selected=name; return true end
config.luopan.use_widened_compass=true
config.luopan.use_blaze_of_glory=true
assert(eligible(prepare) and selected=='Widened Compass')
ctx.hasBuff=function(name)return name=='Widened Compass' end
assert(eligible(prepare) and selected=='Blaze of Glory')
ctx.hasBuff=function()return true end
assert(not eligible(prepare) and eligible(enemy))
ctx.hasBuff=function()return false end
ready=false
assert(not eligible(prepare))
ready=true
ctx.bt.distance=21
assert(not eligible(prepare))
ctx.bt.distance=15
ctx.pet={id=3,x=7,y=0}
ctx.vars.geomancy=nil
assert(not eligible(release))
ctx.vars.geomancy=config
config.geo_spell=nil
assert(not eligible(release))
config.geo_spell='Geo-Fury'
config.geo_targets={'WAR'}
ally.distance=21
assert(not eligible(release))
now=9
assert(eligible(release))
ctx.pet=nil
assert(not eligible(party) and not eligible(prepare))
ally.distance=10
ally.is_participant=false
assert(not eligible(party))
ally.is_participant=true
assert(not eligible(enemy) and eligible(party) and eligible(prepare))
print('PASS: GEO summon priority, retry intervals and Full Circle replacement readiness')

local player={id=10,buffs={569,508}}
local ffxi={
    get_player=function()return player end,
    get_mob_by_target=function(name) assert(name=='pet');return ctx.pet end,
    get_mob_by_id=function(id) if id==ctx.bt.id then return ctx.bt end end
}
local function observe(event) luopan.observe(event,ffxi,now) end
local service=require('./lib/events/init').new({
    windower={ffxi=ffxi,register_event=function()end},
    resources={spells={[809]={id=809,en='Geo-Fury',targets={Party=true}}},
        job_abilities={[347]={en='Ecliptic Attrition'},[345]={en='Full Circle'},
            [346]={en='Lasting Emanation'},[351]={en='Dematerialize',duration=60}}},
    observeSelfSpell=observe,observeSelfResult=observe
})
local function packet(category,param)
    return {actor_id=10,category=category,param=param,
        targets={{id=1,actions={{param=809,message=0}}}}}
end
local function ability(id) service:selfResultAction(packet(6,id)) end
service:selfSpellAction(packet(8,24931))
player.buffs={}
service:selfSpellAction(packet(4,809))
now=10
luopan.tick(ffxi,now)
ctx.pet={id=4,x=12,y=0,hpp=50}
assert(ctx.luopanRadius()==12 and ctx.luopanHasEnhancement('Blaze of Glory'))
config.geo_targets={'bt'}
ctx.pet.x=13
assert(not eligible(shield) and not eligible(boost))
ctx.pet.x=12
config.luopan.use_dematerialize=false
assert(not eligible(shield))
config.luopan.use_dematerialize=true
assert(eligible(shield) and selected=='Dematerialize')
ability(351)
assert(not eligible(shield) and eligible(life) and selected=='Life Cycle')
config.luopan.use_ecliptic_attrition=false
assert(eligible(boost) and selected=='Lasting Emanation')
config.luopan.use_lasting_emanation=false
assert(not eligible(boost))
config.luopan.use_ecliptic_attrition=true
config.luopan.use_lasting_emanation=true
assert(eligible(boost) and selected=='Ecliptic Attrition')
ability(347)
assert(not eligible(release))
ctx.pet.x=13
assert(not eligible(release))
now=29
assert(not eligible(release))
now=30
assert(eligible(release))
ctx.pet.x=12
luopan.tick(ffxi,now)
ctx.pet.x=13
now=31
assert(not eligible(release))
now=71
assert(not ctx.luopanHasEnhancement('Dematerialize') and ctx.luopanRadius()==12)
assert(eligible(release))
ctx.bt.id=11
assert(not eligible(release))
ability(345)
ctx.pet=nil
service:selfSpellAction(packet(8,24931))
service:selfSpellAction(packet(4,809))
ctx.pet={id=4,x=7,y=0,hpp=100}
assert(not ctx.luopanEnhanced() and ctx.luopanRadius()==6)
ability(346)
assert(not eligible(release))
now=76
assert(eligible(release))
ctx.pet.id=5
assert(not ctx.luopanEnhanced() and not eligible(release))
ability(347)
now=85
assert(not eligible(release))
now=86
assert(eligible(release))
ctx.pet=nil
luopan.tick(ffxi,now)
player.buffs={569}
service:selfSpellAction(packet(8,24931))
service:selfSpellAction(packet(8,28787))
ctx.pet={id=5,x=7,y=0}
assert(not ctx.luopanEnhanced() and not ctx.luopanOutOfRange(ctx.bt,4))
now=90
assert(ctx.luopanOutOfRange(ctx.bt,4))
luopan.reset()
assert(not ctx.luopanOutOfRange(ctx.bt,4))
ctx.pet=nil
service:selfSpellAction(packet(8,24931))
service:selfSpellAction(packet(4,809))
ctx.pet={id=6,x=7,y=0}
assert(ctx.luopanHasEnhancement('Blaze of Glory') and ctx.luopanRadius()==6)
assert(not eligible(release))
now=104
assert(not eligible(release))
now=105
assert(eligible(release))
config.luopan.enhanced_dismiss_delay=18
assert(not eligible(release))
now=108
assert(eligible(release))
config.luopan.radius=8
assert(not eligible(release))
ctx.pet.x=9
assert(not eligible(release))
now=115
ctx.bt.x=nil
luopan.tick(ffxi,now)
ctx.bt.x=0
now=126
assert(not eligible(release))
print('PASS: cast snapshots, delayed spawn, enhancement order, timer resets, replacement and interruption')
