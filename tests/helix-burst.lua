local function read(path)
    local f=assert(io.open(path))
    local data=f:read('*a')
    f:close()
    return data
end
local json=require('./lib/jsonlua')
local doc=json.parse(read('actions/lib/nukes/helix-burst.json'))
local options=doc.vars['^helix_burst']
assert(options.force_tier_down==false)
options.skillchains={'Liquefaction','Fusion','Light'}
options.retry_unbursted_below=9999
options.debug_timing=true
local target={name='Test mob',id=10,hpp=90,distance=8}
local ctx={bt=target,me={mpp=90},vars={helix_burst=options},party_weapon_skill={skillchains={'Light'}}}
local chain={mob=target,name='Fusion',time=os.clock()}
ctx.skillchain=chain
local function contains(names,name)
    for _,n in ipairs(names) do if name==n then return true end end
end
local source=read('lib/action-context.lua')
local skillchaining=assert(source:match('(context%.skillchaining = function.-)\n    end'))
setfenv(assert(loadstring(skillchaining..'\n    end')),setmetatable({
    context=ctx,varargs=function(args)return args[1] or {} end,arrayIndexOfStrI=contains,
    SKILLCHAIN_ALIASES={},arrayContainsAnyStrI=function()return false end
},{__index=_G}))()
local spells=require('./lib/spell-choice')
local known={Pyrohelix=true}
local buffs={Firestorm=true}
local casts,abilities,timings=0,0,0
local function noop()end
ctx.log=noop
ctx.hasBuff=function(who,name) return buffs[name or who] end
ctx.knowsSpell=function(name)return known[name] end
ctx.canUseSpell=function(request)
    local spell,ready=spells.select(request,function(name)
        if known[name] then return {name=name} end
    end,function(s)return known[s.name]==true,known[s.name]==true and 0 or 10 end)
    ctx.spell=spell
    return ready
end
ctx.beginSpellTiming=function()timings=timings+1 end
ctx.isPrimaryHealer=function()return false end
ctx.hasDarkArts=function()return true end
ctx.canUseAbility=function(name)return name=='Ebullience' end
ctx.useAbility=function(me,_,valid)
    assert(me==ctx.me and valid())
    abilities=abilities+1
    chain.name='Light'
    return true
end
ctx.useSpell=function(mob,spell,_,valid)
    assert(mob==target and valid())
    casts=casts+1
    return spell.name
end
local detail={}
local state={getSkillchain=function()return chain end,
    getBuffInfoForMob=function()return {buffs=buffs.Helix and {186} or {},details={[186]=detail}} end}
require('./lib/helix-burst').attach(ctx,state)
local function evaluate(expr)
    return setfenv(assert(loadstring('return '..expr)),ctx)()
end
local function selectSpell()
    for _,expr in ipairs(doc.actions[1].when) do if not evaluate(expr) then return end end
    return ctx.spell.name
end
local function cast()return evaluate(doc.actions[1].commands[1])end
assert(selectSpell()=='Pyrohelix' and cast()=='Pyrohelix')
assert(casts==1 and abilities==1 and timings==1)
buffs.Helix=true
assert(not selectSpell())
chain.name='Liquefaction'
detail.byMe=true
local hit={spell='Pyrohelix',damage=500,burst=false,time=chain.time}
detail.helix=hit
assert(not selectSpell()) -- Same closure.
hit.time=chain.time-50
assert(selectSpell()=='Pyrohelix')
hit.burst=true
assert(not cast() and not selectSpell()) -- Updated while preparing.
-- A protected Helix leaves ordinary Fire eligible on Liquefaction.
local normal=json.parse(read('actions/lib/nukes/black-magic-burst.json'))
ctx.vars.black_magic_burst=normal.vars['^black_magic_burst']
ctx.spellTierFromName=function()return 1 end
ctx.expandSpellFamilies=function(list)return spells.expand(list,ctx.spellTierFromName)end
ctx.withMaxTier=function(_,list)return list end
known.Fire=true
local canUse=ctx.canUseSpell
ctx.canUseSpell=function(list)
    for _,name in ipairs(list) do if canUse(name) then return true end end
end
for _,expr in ipairs(normal.macros.check_magic_burst) do assert(evaluate(expr),expr) end
for i=2,#normal.actions[2].when do assert(evaluate(normal.actions[2].when[i])) end
assert(ctx.spell.name=='Fire')
ctx.canUseSpell=canUse
hit.burst=false
hit.damage=9999
assert(not selectSpell())
hit.damage=500
detail.byMe=false
assert(not selectSpell())
detail.byMe=true
known.Pyrohelix='cooldown'
known.Ionohelix=true
chain.name='Light'
assert(not selectSpell()) -- Another ready element cannot replace it.
known.Ionohelix=nil
known.Pyrohelix=true
options.retry_unbursted_below=0
assert(not selectSpell())
options.retry_unbursted_below=9999
assert(selectSpell()=='Pyrohelix')
detail.helix=nil
buffs.Helix=nil
known['Pyrohelix II']=true
options.force_tier_down=true
assert(selectSpell()=='Pyrohelix')
options.allow_tier_down=true
assert(selectSpell()=='Pyrohelix')
known.Pyrohelix='cooldown'
assert(not selectSpell()) -- Never substitute II during a fast chain.
known.Pyrohelix=true
options.force_tier_down=false
assert(selectSpell()=='Pyrohelix II') -- Allowing fallback still prefers II.
options.allow_tier_down=false
assert(selectSpell()=='Pyrohelix II')
known['Pyrohelix II']='cooldown'
assert(not selectSpell())
options.allow_tier_down=true
assert(selectSpell()=='Pyrohelix')
options.allow_tier_down=false
known['Pyrohelix II']=nil
known['Ionohelix II']=true
ctx.weather_element='Lightning'
assert(selectSpell()=='Pyrohelix')
buffs.Firestorm=nil
assert(selectSpell()=='Ionohelix II')
ctx.weather_element=nil
assert(selectSpell()=='Ionohelix II')
chain.name='Darkness'
assert(not selectSpell())
chain.name='Light'
chain.time=os.clock()-5
assert(not selectSpell())
chain.time=os.clock()
buffs.Immanence=true
assert(not selectSpell())
buffs.Immanence=nil
ctx.isPrimaryHealer=function()return true end
ctx.partyCount=function(expr)
    assert(setfenv(assert(loadstring('return '..expr)),{is_participant=true,hpp=55})())
    return 1
end
assert(not selectSpell())
ctx.partyCount=function()return 0 end
ctx.hasDarkArts=function()return false end
assert(selectSpell() and cast()=='Ionohelix II' and abilities==1)
assert(selectSpell())
buffs.Helix=true
assert(not cast())
buffs.Helix=nil
ctx.hasDarkArts=function()return true end
ctx.useAbility=function()chain.name='Darkness' end
assert(selectSpell() and not cast() and casts==2)
print('PASS: EP Helix rules, learned tiers, recast fallback, weather, healing, overwrite and chain revalidation')
