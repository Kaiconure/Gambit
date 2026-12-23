local file=assert(io.open('actions/lib/buffs/keep-seigan.json'))
local actions=require('./lib/jsonlua').parse(file:read('*a')).actions
file:close()
local buffs,ready={},{}
local env={me={},slot_info={two_handed=true}}
function env.hasBuff(name) return buffs[name] end
env.hasEffectOf=env.hasBuff
function env.slotInfo(slot) return slot=='main' end
function env.canUseAbility(name)
    env.ability=name
    return ready[name]
end
function env.useAbility(target)
    assert(target==env.me)
    return env.ability
end
local function evaluate(code)
    local fn=assert(loadstring('return '..code))
    setfenv(fn,env)
    return fn()
end
local function check(expected)
    local selected
    for _,action in ipairs(actions) do
        local eligible=true
        for _,condition in ipairs(action.when) do
            if not evaluate(condition) then eligible=false;break end
        end
        if eligible then
            assert(not selected)
            selected=evaluate(action.commands[1])
        end
    end
    assert(selected==expected,tostring(selected))
end
ready['Third Eye']=true
check(nil)
ready.Seigan=true
env.slot_info.two_handed=false
check(nil)
env.slot_info.two_handed=true
check('Seigan')
ready.Seigan=false
check(nil) -- Wait for the buff, even after requesting Seigan.
buffs.Seigan=true
check('Third Eye')
buffs['Third Eye']=true
check(nil)
buffs['Third Eye']=nil
ready['Third Eye']=false
check(nil)
ready['Third Eye']=true
check('Third Eye')
buffs.Seigan=nil
check(nil)
print('PASS: Seigan weapon requirement and Third Eye buff and recast gates')
