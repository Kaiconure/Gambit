local function read(path)
    local file=assert(io.open(path))
    local data=file:read('*a')
    file:close()
    return data
end
local parse=require('./lib/jsonlua').parse
local base='settings/namespaces/'
local cleave=parse(read(base..'battle/cleave/actions/lib/common/common.json'))
local name='reisenjima_frog_cleave_main'
local frog=parse(read(base..'_base/actions/lib/move-points-ex.json')).vars.waypoints_ex.data[name]
frog.departure_precondition=cleave.vars.waypoints_ex.data[name].departure_precondition
assert(#frog.departure_precondition>0 and not frog.points[1].passthrough and frog.duration>0)
local raise=parse(read('actions/lib/heals/raise-party.json'))
local options={active=name,_current=frog}
local context={vars={waypoints_ex=options,raise_party=raise.vars['^raise_party']},
    actionType='idle',scopes={battle=1},zone_id=291,party_count=3}
local move={waypointProgress={},tolerance=0.33}
local source=read('lib/action-context.lua')
local function attach(pattern)
    local code=assert(source:match(pattern))
    setfenv(assert(loadstring(code)),setmetatable({context=context,smartMove=move,
        PARTY_MEMBER_FIELD_NAMES={'p0','p1','p2'}},{__index=_G}))()
end
attach('(context%.waypointDepartureReady = function.-\n    end)')
attach('(context%.partyCount = function.-\n    end)')
local function evaluate(expr,env)
    return setfenv(assert(loadstring('return '..expr)),env or context)()
end
function context.evaluateAllConditions(list)
    for _,expr in ipairs(list) do if not evaluate(expr) then return false end end
    return true
end
local function member(job)
    local m={is_player=true,is_participant=true,hpp=100,mpp=100,main_job=job,
        valid_target=true,center_distance=2,mob={x=140,y=462}}
    m.hasBuff=function(buff) return m.weak and buff=='Weakness' end
    return m
end
local runner,whm,sch=member('RUN'),member('WHM'),member('SCH')
context.me,context.p0,context.p1,context.p2=runner,runner,whm,sch
local selectors=require('./lib/target-selectors')
function context.findPrimaryHealer()
    context.primary_healer=selectors.primaryHealer(context)
    return context.primary_healer
end
local enemies=0
function context.mobsInRange(distance,aggro) assert(distance==30 and aggro);return enemies end
local logs=0
function context.log() logs=logs+1 end
local ready=context.waypointDepartureReady
assert(ready())
sch.is_dead,sch.is_participant,sch.can_raise=true,false,true
assert(not ready() and not ready() and logs==1)
local progress={index=1,zone=context.zone_id}
move.waypointProgress['waypoints_ex:'..name]=progress
assert(ready(),'Return to camp must still be allowed')
progress.index,progress.pendingLeave=2,1
assert(not ready() and progress.pendingLeave==1)
sch.is_dead,sch.is_participant,sch.weak=false,true,true
assert(not ready())
sch.weak=false;sch.hpp=74;assert(not ready())
sch.hpp=75;whm.mpp=24;assert(not ready())
whm.mpp=25;enemies=1;assert(not ready())
enemies=0;assert(ready() and not options._departure_hold)
context.p2=nil;assert(not ready());context.p2=sch
whm.is_participant=false;assert(not ready());whm.is_participant=true

context.me=whm
function context.isPrimaryHealer() return context.findPrimaryHealer()==context.me end
function context.partyAny(expr)
    for _,m in ipairs({runner,whm,sch}) do
        if evaluate(expr,m) then context.member=m;return m end
    end
end
local available={Raise=true,['Raise II']=true}
function context.canUseSpell(names)
    for _,spell in ipairs(names) do
        if available[spell] then context.spell={name=spell};return true end
    end
end
local function offer() return context.evaluateAllConditions(raise.actions[1].when) end
assert(not offer())
sch.is_dead,sch.is_participant=true,false
assert(offer() and context.spell.name=='Raise II' and context.member==sch)
available.Arise=true;assert(offer() and context.spell.name=='Arise')
sch.can_raise=false;assert(not offer());sch.can_raise=true
sch.center_distance=21;assert(not offer());sch.center_distance=2
sch.is_player=false;assert(not offer());sch.is_player=true
enemies=1;assert(not offer());enemies=0
runner.hpp=50;assert(not offer());runner.hpp=100
whm.mpp=24;assert(not offer());whm.mpp=100
context.bt={};assert(not offer());context.bt=nil
context.me=runner;assert(not offer())
print('PASS: cleave Raise selection, party safety, recovery and camp-only departure checks')
