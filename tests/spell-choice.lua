local choices = require('./lib/spell-choice')
local known = {}
local function learn(name, recast)
    known[name] = {name=name, recast=recast}
end
local function lookup(name) return known[name] end
local function check(spell) return spell.recast == 0, spell.recast end

learn('Fire VI', 8)
learn('Fire V', 0)
learn('Fire', 0)
learn('Firaga III', 0)
learn('Utsusemi: Ichi', 0)
learn('Utsusemi: Ni', 5)
local spell, ready, recast = choices.select('best:Fire', lookup, check)
assert(spell.name == 'Fire VI' and not ready and recast == 8)
assert(choices.select('ready:fire', lookup, check).name == 'Fire V')
assert(choices.select('Fire', lookup, check).name == 'Fire')
assert(choices.select('best:Utsusemi', lookup, check).name == 'Utsusemi: Ni')
assert(choices.select('ready:Utsusemi', lookup, check).name == 'Utsusemi: Ichi')
known['Utsusemi: Ni'].recast=0
assert(choices.select('ready:Utsusemi', lookup, check).name == 'Utsusemi: Ni')
assert(choices.select('Utsusemi: Ichi', lookup, check).name == 'Utsusemi: Ichi')
assert(not choices.isFamily('Utsusemi: Ichi') and not choices.select('best:unknown', lookup, check))
known['Fire V'].recast, known.Fire.recast = 5, 3
assert(not choices.select('ready:Fire', lookup, check))

learn('Protect V', 0)
learn('Protectra V', 8)
learn('Protectra IV', 0)
learn('Shellra III', 0)
assert(choices.select('best:Protectra', lookup, check).name == 'Protectra V')
assert(choices.select('ready:Protectra', lookup, check).name == 'Protectra IV')
assert(choices.select('best:Shellra', lookup, check).name == 'Shellra III')

local tiers = {VI=6,V=5,IV=4,III=3,II=2}
local function tierOf(name) return tiers[name:match(' ([IV]+)$')] or 1 end
local expanded = choices.expand({'family:Thunder','family:Fire','Aero II'}, tierOf)
assert(#expanded == 13 and table.concat(expanded, '/', 1, 4) == 'Thunder VI/Fire VI/Thunder V/Fire V')
assert(table.concat(expanded, '/', 11, 13) == 'Thunder/Fire/Aero II')
assert(choices.expand('Aero II', tierOf)[1] == 'Aero II')

learn("Mage's Ballad III", 5)
learn("Mage's Ballad II", 0)
learn('Valor Minuet IV', 0)
local f = assert(io.open('actions/lib/roles/bardic-pianissimo.json'))
local bardic = require('./lib/jsonlua').parse(f:read('*a')).vars['^bardic']
f:close()
local env = {
    ipairs=ipairs, type=type,
    resolveSpellChoice=function(name, excluded) return choices.select(name, lookup, check, excluded) end
}
local selected = require('./lib/execution-factory').executeLua(bardic.resolve_songs, env,
    {'best:Ballad', 'best:Ballad', {'Valor Minuet V', 'Valor Minuet IV'}}, 3)
assert(table.concat(selected, '/') == "Mage's Ballad III/Mage's Ballad II/Valor Minuet IV")
print('PASS: ranked spell families, recast policy, literal colons, and distinct Bard songs')
