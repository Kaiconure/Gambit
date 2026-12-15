local helper = require('./lib/skillchain-helper')
local preferred = {'Tachi: Jinpu', 'Savage Blade', 'Tachi: Kasha', 'Tachi: Shoha', 'Tachi: Goten'}
local skills = {'Fallback B', 'Tachi: Shoha', 'Tachi: Kasha', 'Fallback A', 'Tachi: Jinpu', 'Tachi: Goten'}
helper.apply_preferences(skills, preferred, {'TACHI: KASHA'})
assert(table.concat(skills, ',') == 'tachi: jinpu,tachi: shoha,tachi: goten,Fallback B,Fallback A')

-- Exercise the same generated lists as the alternating wind/earth preset.
resources = {weapon_skills={
    [146]={name='Tachi: Goten'}, [148]={name='Tachi: Jinpu'}, [150]={name='Tachi: Yukikaze'}
}}
table.find = table.find or function(list, name)
    for i, value in ipairs(list) do if value == name then return i end end
end
local openings = helper.find_skillchain_openings('Detonation')
local function first(choices)
    return helper.filter_weapon_skills(choices, {146,148,150}, preferred, {})[1]
end
assert(first(openings.all_openers) == 'tachi: jinpu')
local closer
for _, group in ipairs(openings.groupings) do
    if table.find(group.open_with, 'tachi: jinpu') then closer = first(group.close_with) end
end
assert(closer == 'tachi: jinpu')
assert(first(helper.get_skillchain_continuation('Scission','Detonation')) == 'tachi: jinpu')
preferred = {'TACHI: GOTEN', 'Tachi: Jinpu', 'Tachi: Goten'}
local reversed = helper.filter_weapon_skills(openings.all_openers, {146,148}, preferred, {})
assert(table.concat(reversed, ',') == 'tachi: goten,tachi: jinpu')
print('PASS: configured opener, closer and continuation priority, blocks and stable fallbacks')
