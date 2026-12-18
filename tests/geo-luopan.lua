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
assert(battle[7].slots[1] == 'priority-debuffs' and battle[8].when[2] == 'vars.geomancy.indi_spell')
for i=5,6 do
    assert(battle[i].frequency == 5 and battle[i].miss_frequency == 1)
end
assert(release.delay == 5 and release.frequency == 10)

local ready, abilityReady = true, true
local ally = {valid_target=true, is_participant=true, distance=10}
local ctx = {
    vars={geomancy=config}, constants={spell_distance=20},
    bt={valid_target=true, distance=15, x=0}, pet={x=7},
    distanceBetween=function(a,b) return math.abs(a.x-b.x) end,
    any=function(name,list) return list[1] == name end,
    canUseAbility=function(name) return name == 'Full Circle' and abilityReady end
}
ctx.partyByName=function() ctx.member=ally; return ally end
ctx.canUseSpell=function(name)
    assert(name and name==config.geo_spell)
    return ready
end
local function eligible(action)
    return factory.execute(guard.normalizeWhen(action.when),ctx)
end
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
assert(eligible(release))
ctx.pet=nil
assert(not eligible(battle[5]))
ctx.bt.distance=15
assert(eligible(battle[5]) and not eligible(battle[6]))
ctx.pet={x=7}
ctx.vars.geomancy=nil
assert(not eligible(release))
ctx.vars.geomancy=config
config.geo_spell=nil
assert(not eligible(release))
config.geo_spell='Geo-Fury'
config.geo_targets={'WAR'}
ally.distance=21
assert(eligible(release))
ctx.pet=nil
assert(not eligible(battle[6]))
ally.distance=10
ally.is_participant=false
assert(not eligible(battle[6]))
ally.is_participant=true
assert(not eligible(battle[5]) and eligible(battle[6]))
print('PASS: GEO summon priority, retry intervals and Full Circle replacement readiness')
