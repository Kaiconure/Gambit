local selectors=require('./lib/target-selectors')
local participants=require('./lib/multi-stage-participants')
local factory=require('./lib/execution-factory')
local function profile(name)
    local f=assert(io.open('settings/namespaces/ambuscade/mamool/actions/lib/mamool/'..name..'.json'))
    local json=require('./lib/jsonlua').parse(f:read('*a'))
    f:close()
    return json
end
local combat=profile('combat')
local helpers=profile('combat-helpers').vars.mamool
local fallback=profile('chain-fallback').actions[1]
local function member(name,job,id)
    return {name=name,main_job=job,main_job_level=99,id=id,is_participant=true}
end
local war,sam,pld=member('Alpha','WAR',1),member('Beta','SAM',2),member('Gamma','PLD',3)
war.is_party_leader=true
local roster={p0=war,p1=sam,p2=pld}
local vars=combat.vars
local enemy={id=42,distance=16}
local used,selected,followRange
local env={vars=vars,me=war,mob=enemy,scopes={zone=1},
    isPrimaryTank=function() return selectors.primaryTank(roster)==roster.me end,
    hasSpell=function(name) return roster.me==pld and name=='Flash' end,
    hasAbility=function(name) return roster.me==war and name=='Provoke' end,
    partyUsingWeaponSkill=function() return false end,
    movementAvailable=function() return true end,following=function() return false end,
    follow=function(target,r) assert(target==enemy); followRange=r end,
    setVar=function() end,cancelFollow=function() end,
    use=function(target) assert(target==enemy); used=selected end}
env.canUse=function(name)
    if env.hasSpell(name) or env.hasAbility(name) then selected=name; return true end
end
env.execute=function(code) return factory.execute(code,env) end
local pull,approach,branches
for _,entry in ipairs(combat.contributions) do
    if entry.slot=='!ws-main' then branches=entry.actions end
    for _,action in ipairs(entry.actions) do
        if action.command_lua and table.concat(action.command_lua):find('if use(mob)',1,true) then pull=action end
        if action.commands and table.concat(action.commands):find('vars.mamool.pull_range',1,true) then approach=action end
    end
end
local function as(player)
    roster.me=player
    env.me=player
end
as(war)
assert(env.execute(fallback.precondition[1]))
assert(env.execute(approach.when[#approach.when-1]))
env.execute(approach.commands[2])
assert(followRange==14 and not env.execute(pull.when[#pull.when]))
enemy.distance=14
assert(env.execute(pull.when[#pull.when]))
factory.executeLua(pull.command_lua,env)
assert(used=='Provoke')
vars.mamool.opening_target={zone=1,id=42}
vars.mamool.focus=vars.mamool.opening_target
assert(factory.executeLua(helpers.on_opening_target,env))
as(pld)
assert(not env.execute(fallback.precondition[1]))
assert(not factory.executeLua(helpers.on_opening_target,env))

local dark=branches[2].with_vars.ws
local owner={}
local function assignments()
    return participants.prepareScoped(dark.multi_stage,roster,function() end,
        dark.multi_stage_settings.default,owner,1).stage_participants
end
local stages=assignments()
assert(table.concat(stages['1'],',')=='Beta,Gamma' and table.concat(stages['2'],',')=='Beta,Gamma')
assert(stages['3'][1]=='Alpha')
assert(selectors.setPrimaryTank(pld))
stages=assignments()
assert(table.concat(stages['1'],',')=='Alpha,Beta' and stages['3'][1]=='Gamma')
enemy.distance=17
assert(env.execute(fallback.precondition[1]) and env.execute(pull.when[#pull.when]))
factory.executeLua(pull.command_lua,env)
assert(used=='Flash')
selectors.setPrimaryTank(nil)
roster.p2=nil
as(war)
stages=assignments()
assert(table.concat(stages['1'],',')=='Beta' and table.concat(stages['2'],',')=='Beta')
for i=1,2 do
    assert(branches[i].with_vars.ws.multi_stage.stages[1].include_self[1]=='SAM')
end
print('PASS: Mamool WAR and PLD pulls, tank fallback, SAM opener and live Darkness tank reassignment')
