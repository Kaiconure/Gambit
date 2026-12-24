local json=require('./lib/jsonlua')
local file=assert(io.open('actions/lib/abilities/use-provoke.json'))
local doc=json.parse(file:read('*a'))
file:close()
local config=doc.vars['^use_provoke']
local ready,moves,excluded,busy={},1,false,false
local env={vars={use_provoke=config},bt={distance=3,hpp=100},me={is_party_leader=false},
    arrayLength=function(t) return #t end,partyByName=function() return excluded end,
    finishingMoves=function() return moves end,partyUsingWeaponSkill=function() return busy end,
    log=function() end}
local selected,target
local function choose(names)
    for _,name in ipairs(type(names)=='table' and names or {names}) do
        if ready[name] then selected=name;env.ability={name=name};return true end
    end
end
env.canUse=choose
env.canUseSpell=choose
env.use=function(t) target=t end
env.useSpell=env.use
local function evaluate(code)
    local fn=assert(loadstring('return '..code))
    setfenv(fn,env)
    return fn()
end
local function run(name,expected)
    ready={[name]=true}
    selected,target=nil,nil
    for _,action in ipairs(doc.actions) do
        local eligible=true
        for _,condition in ipairs(action.when) do
            if not evaluate(condition) then eligible=false;break end
        end
        if eligible then
            assert(not target,'duplicate action for '..name)
            for _,command in ipairs(action.commands) do evaluate(command) end
        end
    end
    assert(target==expected and (not expected or selected==name),name)
end
for _,name in ipairs({'Provoke','Animated Flourish','Flash','Blank Gaze','Light of Penance','Stun'}) do run(name,env.bt) end
run('Foil',env.me)
for _,name in ipairs({'Gambit','Rayke','Liement'}) do run(name) end
for _,name in ipairs({'Jettatura','Geist Wall','Sheep Song','Soporific','Stinking Gas','Frightful Roar','Filamented Hold'}) do
    run(name)
    config.allow_aoe=true
    run(name,env.bt)
    config.allow_aoe=false
end
config.allow_stun=false;run('Stun')
config.allow_foil=false;run('Foil');config.allow_foil=true
moves=0;run('Animated Flourish')
excluded=true;run('Foil');excluded=false
config.leader_only=true;run('Blank Gaze');config.leader_only=false
busy=true;run('Blank Gaze');busy=false
config.allow_aoe=true
env.bt.distance=6;run('Jettatura');run('Blank Gaze',env.bt)
env.bt.distance=3
config.disabled=true;run('Foil');run('Geist Wall');run('Blank Gaze')
config.disabled=false;env.bt.hpp=1;run('Foil')
env.bt=nil;run('Provoke');run('Foil')
print('PASS: enmity defaults, targets, opt-in AoE, ability costs and rotation gates')
