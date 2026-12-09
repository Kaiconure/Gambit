local families = require('./meta/spell-families')
local M = {}

local function parse(value)
    if type(value) ~= 'string' then return end
    local mode, family = value:lower():match('^(%a+):%s*(.-)%s*$')
    if mode == 'best' or mode == 'ready' then return mode, families[family] end
end

function M.isFamily(value)
    return parse(value) ~= nil
end

-- Expand consecutive family entries tier-first and keep literal entries in place.
function M.expand(entries, tierOf)
    if type(entries) == 'string' then entries = {entries} end
    local spells, byTier, highest = {}, {}, 0
    local function flush()
        for tier = highest, 1, -1 do
            for _, spell in ipairs(byTier[tier] or {}) do
                spells[#spells+1] = spell
            end
        end
        byTier, highest = {}, 0
    end
    for _, entry in ipairs(entries or {}) do
        local key = type(entry) == 'string' and entry:lower():match('^family:%s*(.-)%s*$')
        if key then
            for _, spell in ipairs(families[key] or {}) do
                local tier = tierOf(spell)
                byTier[tier] = byTier[tier] or {}
                byTier[tier][#byTier[tier]+1] = spell
                highest = math.max(highest, tier)
            end
        else
            flush()
            spells[#spells+1] = entry
        end
    end
    flush()
    return spells
end

function M.select(value, lookup, check, excluded)
    local mode, family = parse(value)
    if not mode then
        local spell = lookup(value)
        if spell and (not excluded or not excluded[spell.name]) then
            local ready, recast = check(spell)
            return spell, ready, recast
        end
        return
    end
    for _, name in ipairs(family or {}) do
        local spell = lookup(name)
        if spell and (not excluded or not excluded[spell.name]) then
            local ready, recast = check(spell)
            if ready or (mode == 'best' and type(recast) == 'number') then
                return spell, ready, recast
            end
        end
    end
end

return M
