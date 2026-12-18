local factory = require('./lib/execution-factory')
local function loadProfile(path)
    local file = assert(io.open('settings/namespaces/sortie/leshonn/' .. path .. '.json'))
    local data = require('./lib/jsonlua').parse(file:read('*a'))
    file:close()
    return data
end

local common = loadProfile('actions/lib/common/common')
local selectors = require('./lib/target-selectors')
local slots = {}
for _, entry in ipairs(common.contributions) do
    slots[entry.slot] = entry.actions
    if entry.slot == '!ws-main' then
        for job in ('WAR MNK WHM BLM RDM THF PLD DRK BST BRD RNG SAM NIN DRG SMN BLU COR PUP DNC SCH GEO RUN'):gmatch('%w+') do
            local player = {name='Tester', main_job=job, main_job_level=99}
            local fighter = selectors.matchesPlayer(player, {'fighters'})
            assert(selectors.matchesPlayer(player, entry['for']) == fighter, job)
            for _, branch in ipairs(entry.actions) do
                local plan = branch.with_vars.ws.multi_stage
                if plan then
                    assert(selectors.matchesPlayer(player, plan.participants) == fighter, job)
                    assert(not plan.stage_participants)
                end
            end
        end
    end
end
local plans = slots['!ws-main']
local bursts = loadProfile('actions/lib/nukes/leshonn').actions
local hand = loadProfile('actions/lib/setup/leshonn-tracker').vars['^leshonn']
local env = {
    vars={leshonn=hand}, bt={name='Leshonn', id=1, hpp=100}, min=math.min,
    encounters={}, encounter={}, me={}, mob_time=600
}
local function evaluate(code)
    return setfenv(assert(loadstring('return ' .. code)), env)()
end
env.execute = evaluate
env.any = function(value, ...)
    local choices = type(...) == 'table' and (...) or {...}
    for i, choice in ipairs(choices) do
        if value == choice then return i end
    end
end
env.executeLua = function(code, ...) return factory.executeLua(code, env, ...) end
env.encounters.evaluate = function(_, name) return evaluate(hand.tracker.conditions[name]) end
require('./lib/ux/panel-context').attach(env)
local row = hand.panel[1]
local labels = {
    Distortion='Wind / Distortion / Blizzard',
    Gravitation='Thunder / Gravitation / Stone',
    ['Savage Blade']="Both or unknown / Savage Blade or King's Justice"
}

local function check(ages, expected, mode)
    hand.mode = mode or 'auto'
    env.encounter.ages = ages
    local selected = {}
    for _, branch in ipairs(plans) do
        env.vars.ws = branch.with_vars.ws
        local plan = env.vars.ws.multi_stage
        if plan and evaluate(plan.target_when) then
            selected[#selected+1] = plan.stages[1].open_for
        elseif branch==plans[3] and evaluate(branch.precondition[1]) then
            selected[#selected+1] = 'Savage Blade'
        end
    end
    assert(table.concat(selected, ',') == expected, expected)
    assert((not not evaluate(row.show_when)) == (expected ~= ''))
    if expected ~= '' then
        local display = evaluate(row.expression):gsub('\\cs%([^)]*%)', ''):gsub('\\cr', '')
        assert(display == labels[expected] .. (mode and ' [manual]' or ''), display)
    end
    for _, branch in ipairs(bursts) do
        local chain = branch.with_vars.black_magic_burst.skillchains[1]
        assert((not not evaluate(branch.precondition[1])) == (chain == expected))
    end
end

check({}, 'Savage Blade')
check({wind=1, fight=600}, 'Distortion')
check({wind=15}, 'Distortion')
check({wind=16}, 'Savage Blade')
check({wind=15, thunder=1}, 'Savage Blade')
check({wind=16, thunder=1}, 'Gravitation')
check({wind=1, thunder=16}, 'Distortion')
env.mob_time=4
check({wind=5, thunder=1}, 'Gravitation')
env.mob_time=600
check({wind=3, thunder=1}, 'Savage Blade')
check({thunder=1, fight=600}, 'Gravitation')
check({}, 'Distortion', 'wind')
check({wind=1}, 'Savage Blade', 'unknown')
local fallback = plans[3].with_vars.ws.all_out_melee
assert(plans[3].import=='ws/all-out-melee' and fallback.restricted_ws_only and fallback.min_tp==1000)
assert(table.concat(fallback.restricted_ws, ',')=="Savage Blade,King's Justice")
assert(table.concat(fallback.ws, ',')==table.concat(fallback.restricted_ws, ','))
env.vars.ws = plans[3].with_vars.ws
for _,name in ipairs({"Savage Blade", "King's Justice", "Upheaval", "Steel Cyclone"}) do
    env.weapon_skill = {name=name}
    assert((not not evaluate(env.vars.ws.execution_guard)) == (name=="Savage Blade" or name=="King's Justice"))
end
env.weapon_skill = nil
-- Check every ordered pair, including repeats, against the actual opener tables.
local allowed = {}
for _,name in ipairs(fallback.restricted_ws) do allowed[name:lower()] = true end
for chain, data in pairs(require('meta/sc-opening')) do
    for _,group in ipairs(data.groupings) do
        for _,opener in ipairs(group.open_with) do
            if allowed[opener] then
                for _,closer in ipairs(group.close_with) do
                    assert(not allowed[closer], opener .. ' + ' .. closer .. ' makes ' .. chain)
                end
            end
        end
    end
end
assert(table.concat(common.vars.ws.terminal_reset.on_skillchains, ',')=='Distortion,Gravitation')
env.bt.name = 'Other'
check({}, '')
env.bt.name = 'Leshonn'
env.bt.hpp = 0
assert(not evaluate(row.show_when))
env.bt.hpp = 100
env.vars.ws = plans[4].with_vars.ws
local function backup(tp, active, chain)
    env.me.tp, env.skillchain = tp, chain
    env.partyUsingWeaponSkill = function() return active end
    return evaluate(plans[4].precondition[1])
end
assert(not backup(3000))
hand.mode = 'auto'
env.encounter.ages = {}
assert(not backup(3000))
env.encounter.ages={wind=1,thunder=1}
assert(not backup(3000))
env.encounter.ages={wind=1}
assert(not backup(2499) and backup(2500))
env.encounter.ages={thunder=1}
assert(backup(2500))
assert(not backup(3000, true) and not backup(3000, false, {}))
assert(#slots['!black-magic-nuke'] == 0)
print('PASS: Leshonn hand selection, restricted weapon skills, chain compatibility, burst gates and single-hand backup')
