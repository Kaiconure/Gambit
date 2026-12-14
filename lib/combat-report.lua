-- Presentation only. Spell results already distinguish healing from absorption.
local ws = require('./meta/weapon-skill-results')
local cureSpell = require('./lib/cure-spell')
local damageMessages = {[2]=true, [110]=true, [252]=true, [265]=true, [317]=true,
    [379]=true, [522]=true, [648]=true, [650]=true}
local recoveryMessages = {[7]=true, [102]=true, [103]=true, [122]=true, [238]=true, [263]=true,
    [306]=true, [318]=true, [367]=true, [651]=true}
local outcomes = {}
for _, id in ipairs({15, 63, 158, 188, 245, 324, 354, 658}) do outcomes[id] = 'miss' end
for _, id in ipairs({75, 114, 156, 189, 248, 283, 323, 355, 659}) do outcomes[id] = 'no effect' end
for _, id in ipairs({85, 284, 653, 654, 655, 656}) do outcomes[id] = 'resisted' end

local function readTarget(entry, offensive)
    local amount = entry.damage or entry.healing
    local absorbed = entry.absorbed_amount
    local outcome
    for _, detail in ipairs(entry.actions or entry.effects or {}) do
        local id = (tonumber(detail.message) or 0) % 32768
        outcome = outcome or outcomes[id]
        -- Raw WS and monster packets may contain several hits on one target.
        -- Never add status IDs, drain amounts or skillchain add-effects.
        if entry.actions and type(detail.param) == 'number' then
            if ws.types[id] == 'damage' or damageMessages[id] then
                amount = (amount or 0) + detail.param
            elseif recoveryMessages[id] then
                if offensive then
                    absorbed = (absorbed or 0) + detail.param
                else
                    amount = (amount or 0) + detail.param
                end
            end
        end
    end
    return amount, absorbed, outcome
end

local function format(entries, offensive, number, red, unit)
    local total, absorbed, counts = nil, nil, {}
    local n = 0
    for _, entry in ipairs(entries or {}) do
        local value, recovery, outcome = readTarget(entry, offensive)
        if value or recovery or outcome then n = n + 1 end
        if value then total = (total or 0) + value end
        if recovery then absorbed = (absorbed or 0) + recovery end
        if not value and not recovery and outcome then
            counts[outcome] = (counts[outcome] or 0) + 1
        end
    end
    -- Let the caller retain the main status name for non-HP actions.
    if not total and not absorbed and n < #(entries or {}) then return end
    -- Misses, resists and absorption contribute zero damage to the average.
    local function average(value, suffix)
        local amount = number(math.floor(value / n + 0.5)) .. (suffix or '')
        if n == 1 then return amount end
        return amount .. ' avg ' .. number('x' .. n)
    end
    local parts = {}
    if total then parts[#parts+1] = 'for ' .. average(total, unit) end
    if absorbed then
        local amount = total and number(absorbed) or average(absorbed)
        parts[#parts+1] = '(' .. amount .. ' HP absorbed)'
    end
    for _, label in ipairs({'miss', 'no effect', 'resisted'}) do
        local count = counts[label]
        if count then
            if n > 1 then
                parts[#parts+1] = red('(' .. label .. ' ') .. number('x' .. count) .. red(')')
            else
                parts[#parts+1] = red('(' .. label .. ')')
            end
        end
    end
    if #parts > 0 then return table.concat(parts, ' ') end
end

local function action(entries, resource, number, red)
    local targets = resource and resource.targets
    local offensive = targets and targets.Enemy and not cureSpell(resource)
    return format(entries, offensive, number, red)
end

-- Only summarize targets that produced this chain. The closing WS and
-- unrelated additional effects have their own message IDs and amounts.
local function skillchain(entries, chain, number, red)
    local results = {}
    for _, entry in ipairs(entries or {}) do
        local result = {}
        for _, detail in ipairs(entry.actions or {}) do
            local effect = ws.skillchains[(tonumber(detail.add_effect_message) or 0) % 32768]
            local amount = detail.add_effect_param
            if effect and effect.name == chain.name and type(amount) == 'number' then
                local key = effect.absorbed and 'absorbed_amount' or 'damage'
                result[key] = (result[key] or 0) + amount
            end
        end
        if result.damage or result.absorbed_amount then results[#results+1] = result end
    end
    return format(results, false, number, red, ' HP'), #results
end

return {format=format, action=action, skillchain=skillchain}
