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
function env.canUseSpell(name)
    if type(name)=='table' then name=name[1] end
    env.spell=name
    return not unavailable[name]
end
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
local maintain=stock(job.idle,'runes','Lux')
assert(priority[1].import=='buffs/keep-runes' and priority[2].slot=='run-preparation')
for _,cleave in ipairs({false,true}) do
    local layout=read('run')
    local engine=require('./lib/action-slots').new(layout,
        function(source) return source=='cleave' and 1 or 2 end,error,
        function(jobs) return jobs[1]=='RUN' end,'base')
    if cleave then
        engine.collect(read('run','settings/namespaces/battle/cleave/actions/lib/common/'),'cleave')
    end
    local types={'idle','battle'}
    layout._slots=engine
    engine.discover(types,require('./lib/contribution-discovery').new(layout,{},function()end))
    engine.expand(types,true)
    engine.expand(types)
    local casts=0
    for _,action in ipairs(layout.battle) do
        if action.import=='buffs/run-preparation' then
            casts=casts+1
            assert(#require('./lib/action-preconditions').collect(action)==0)
        end
    end
    assert(casts==(cleave and 0 or 1))
    find(layout.battle,'import','buffs/keep-runes')
    find(layout.battle,'import','buffs/keep-vallation')
    assert(#require('./lib/action-preconditions').collect(find(layout.idle,'import','buffs/run-preparation'))==1)
    local order={}
    for i,action in ipairs(layout.idle) do
        for _,name in ipairs(action.imports or {action.import}) do
            assert(not order[name],'Duplicate idle import '..name)
            order[name]=i
        end
    end
    assert(order['buffs/keep-swordplay']<order['buffs/keep-runes'])
    assert(order['buffs/keep-runes']<order['waypoints-ex'])
    assert((order['waypoints-ex']<order['buffs/run-preparation'])==cleave)
end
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
stock(prep,'aquaveil','Aquaveil')
assert(vars.keep_stoneskin.allow_battle==false)
env.actionType='idle'
local skin=stock(prep,'stoneskin','Stoneskin')
assert(vars.keep_stoneskin.allow_battle==true)
vars.keep_stoneskin.allow_battle=false
assert(eligible(skin))
env.actionType='battle'
assert(not eligible(skin))
vars.keep_stoneskin.allow_battle=true
assert(eligible(skin))
local blink=stock(prep,'blink','Blink')
local blinkGate=find(prep,'import','buffs/keep-blink')
local ninjaGate=find(prep,'import','ninjutsu/buffs/keep-utsusemi')
env.me.main_job,env.me.sub_job='RUN','BLU'
assert(eligible(blinkGate) and not eligible(ninjaGate))
for _,name in ipairs({'Copy Image','Copy Image (2)','Copy Image (3)','Copy Image (4+)'}) do
    buffs[name]=true
    assert(not eligible(blink))
    buffs[name]=nil
end
env.me.sub_job='NIN'
assert(not eligible(blinkGate) and eligible(ninjaGate))
local ninja=read(ninjaGate.import,'actions/lib/')
vars.ninjutsu=ninja.vars['^ninjutsu']
local shadows=ninja.actions[1]
shadows.when={require('./lib/action-errors').normalizeWhen(shadows.when)}
env.hasEffect=env.hasBuff
local tool='Shikanofuda'
function env.findItemInInventory(name) return tool==name end
function env.findUsableItem() return false end
assert(not eligible(shadows))
env.me.main_job='NIN'
assert(eligible(shadows))
env.me.main_job='RUN'
tool='Shihei'
buffs['Copy Image']=true
assert(eligible(shadows) and env.spell=='ready:Utsusemi')
buffs['Copy Image']=nil
buffs['Copy Image (2)']=true
assert(not eligible(shadows))
vars.ninjutsu.buffs.utsusemi.continuous=true
assert(eligible(shadows))
vars.ninjutsu.buffs.utsusemi.disabled=true
assert(not eligible(shadows))
buffs['Copy Image (2)']=nil
local regen=find(prep,'import','buffs/regen-cycle')
local healer
function env.findPrimaryHealer() return healer end
function env.isPrimaryHealer() return healer==env.me end
assert(eligible(regen))
healer=env.me
assert(eligible(regen))
for _,jobName in ipairs({'WHM','SCH','RDM'}) do
    healer=jobName
    assert(not eligible(regen))
end
vars.regen_cycle.allow_with_healer=true
assert(eligible(regen))
assert(vars.keep_refueling.disabled==true)
for _,name in ipairs({'Cocoon','Refueling'}) do
    local action=stock(prep,name:lower(),name)
    unavailable[name]=true
    assert(not eligible(action))
    unavailable[name]=nil
end
local blue=read('run.vars','settings/namespaces/_base/events/').vars.blue_magic
local provoke=read('abilities/use-provoke','actions/lib/').vars['^use_provoke']
assert(blue.preserve_existing and blue.spells[1]=='Cocoon' and not provoke.allow_aoe)
assert(blue.spells[2]=='Blank Gaze' and blue.spells[2]==provoke.enmity_spells[1])
assert(#blue.spells==1+#provoke.enmity_spells+#provoke.aoe_enmity_spells)
for i,name in ipairs(provoke.aoe_enmity_spells) do assert(blue.spells[i+2]==name) end
assert(blue.spells[#blue.spells]=='Light of Penance' and provoke.enmity_spells[2]=='Light of Penance')
local pld=read('pld')
find(find(pld.battle,'slot','priority-buffs').actions,'import','buffs/keep-crusade')
assert(find(pld.idle,'import','buffs/keep-crusade').precondition[1]=='evaluateAllConditions(vars.idle_precondition)')
for _,action in ipairs({find(job.pull,'import','abilities/provoke-pull'),
    find(job.battle,'import','abilities/use-provoke'),find(prep,'import','buffs/keep-crusade'),
    find(priority,'import','buffs/keep-battuta')}) do
    tank=false;assert(not eligible(action))
    tank=true;assert(eligible(action))
end
print('PASS: RUN and PLD imports, Blue Magic defaults, maintenance switches, rune selection, wards and role gates')
