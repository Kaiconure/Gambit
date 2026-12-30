local file=assert(io.open('actions/lib/buffs/keep-wyvern.json'))
local doc=require('./lib/jsonlua').parse(file:read('*a'))
file:close()
local opts=doc.vars['^keep_wyvern']
local field, blocked=true, {}
local ctx={vars={keep_wyvern=opts}, me={main_job='DRG',hpp=100}, actionType='idle'}
function ctx.isBattleZone() return field end
function ctx.canUseAbility(name)
    ctx.ability=name
    return not blocked[name]
end
function ctx.useAbility(target)
    assert(target==ctx.me)
    return ctx.ability
end
local function evaluate(code)
    return setfenv(assert(loadstring('return '..code)),ctx)()
end
local function matches(conditions)
    for _,expr in ipairs(conditions) do if not evaluate(expr) then return false end end
    return true
end
local function nextAbility()
    if not matches(doc.precondition) then return end
    for _,action in ipairs(doc.actions) do
        if matches(action.when) then return evaluate(action.commands[1]) end
    end
end
field=false; assert(not nextAbility())
field=true; ctx.me.main_job='SAM'; assert(not nextAbility())
ctx.me.main_job='DRG'; assert(nextAbility()=='Call Wyvern')
ctx.actionType='battle'; assert(nextAbility()=='Call Wyvern')
blocked['Call Wyvern']=true; assert(not nextAbility())
ctx.pet={hpp=50}
assert(nextAbility()=='Steady Wing')
blocked['Steady Wing']=true; assert(not nextAbility())
opts.use_spirit_link=true
ctx.me.hpp=89; assert(not nextAbility())
ctx.me.hpp=90; assert(nextAbility()=='Spirit Link')
ctx.pet.hpp=51; assert(not nextAbility())
ctx.me.hpp=50; assert(not nextAbility())
opts.use_restoring_breath=true
opts.use_deep_breathing=true
assert(nextAbility()=='Restoring Breath')
ctx.me.hpp=51; assert(nextAbility()=='Deep Breathing')
blocked['Deep Breathing']=true; assert(not nextAbility())
blocked={}
ctx.me.hpp=50; assert(nextAbility()=='Restoring Breath')
ctx.actionType='idle'; assert(not nextAbility())
ctx.me.hpp=95; ctx.pet.hpp=50; assert(nextAbility()=='Spirit Link')
ctx.actionType='battle'; ctx.pet.hpp=0; assert(not nextAbility())
opts.disabled=true; ctx.pet=nil; assert(not nextAbility())
print('PASS: wyvern summon, job and zone gates, HP thresholds, priority, recasts and opt-ins')
