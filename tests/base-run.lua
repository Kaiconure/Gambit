local json=require('./lib/jsonlua')
local function read(path,root)
    local file=assert(io.open((root or 'settings/namespaces/_base/actions/')..path..'.json'))
    local doc=json.parse(file:read('*a'))
    file:close()
    return doc
end
local job=read('run')
local vars=read('lib/common/run').vars
local prep=read('lib/buffs/run-preparation').actions
local tank=false
local buffs,unavailable={},{}
local env={vars=vars,me={buffs={}},player={main_job='RUN',main_job_level=99},
    isPrimaryTank=function() return tank end}
require('./lib/runes').attach(env)
function env.canUseAbility(...)
    for _,name in ipairs({...}) do
        if not unavailable[name] then env.ability=name;return true end
    end
end
function env.canUseSpell(name) env.spell=name;return not unavailable[name] end
function env.hasBuff(...)
    for _,name in ipairs({...}) do if buffs[name] then return true end end
end
env.hasEffectOf=env.hasBuff
function env.useAbility(target) assert(target==env.me);return env.ability end
function env.useSpell(target) assert(target==env.me);return env.spell end
local function evaluate(expression)
    local fn=assert(loadstring('return '..expression))
    setfenv(fn,env)
    return fn()
end
local function eligible(action)
    for _,condition in ipairs(action.when or action.precondition) do
        if not evaluate(condition) then return false end
    end
    return true
end
local function find(actions,key,value)
    for _,action in ipairs(actions) do if action[key]==value then return action end end
    error('Missing '..value)
end
local priority=find(job.battle,'slot','priority-buffs').actions
local normal=find(job.battle,'slot','normal-buffs').actions
assert(vars.keep_runes.runes[1]=='Lux')
local function stock(actions,name,expected)
    local path='buffs/keep-'..name
    find(actions,'import',path)
    local doc=read(path,'actions/lib/')
    local key='keep_'..name
    local config=doc.vars['^'..key]
    assert(config.disabled==false)
    vars[key]=config
    local action=doc.actions[1]
    assert(eligible(action) and evaluate(action.commands[1])==expected)
    config.disabled=true
    assert(not eligible(action))
    config.disabled=false
    if name~='runes' then
        buffs[expected]=true
        assert(not eligible(action))
        buffs[expected]=nil
    end
    return action
end
local maintain=stock(prep,'runes','Lux')
vars.keep_runes.runes={'Lux','Lux','Tenebrae'}
env.me.buffs={529,529}
assert(eligible(maintain) and evaluate(maintain.commands[1])=='Tenebrae')
unavailable.Tenebrae=true
assert(not eligible(maintain))
env.me.buffs={529,530,529}
assert(not eligible(maintain))
local ward=stock(priority,'vallation','Vallation')
local pflug=stock(normal,'pflug','Pflug')
unavailable.Vallation=true
assert(eligible(ward) and evaluate(ward.commands[1])=='Valiance')
buffs.Valiance=true
assert(not eligible(ward))
buffs.Valiance=nil
env.me.buffs={}
assert(not eligible(ward) and not eligible(pflug))
stock(priority,'swordplay','Swordplay')
stock(priority,'battuta','Battuta')
stock(prep,'crusade','Crusade')
local pld=read('pld')
find(find(pld.battle,'slot','priority-buffs').actions,'import','buffs/keep-crusade')
assert(find(pld.idle,'import','buffs/keep-crusade').precondition[1]=='evaluateAllConditions(vars.idle_precondition)')
for _,action in ipairs({find(job.pull,'import','abilities/provoke-pull'),
    find(job.battle,'import','abilities/use-provoke'),find(prep,'import','buffs/keep-crusade'),
    find(priority,'import','buffs/keep-battuta')}) do
    tank=false;assert(not eligible(action))
    tank=true;assert(eligible(action))
end
print('PASS: RUN and PLD imports, six maintenance switches, rune selection, wards and role gates')
