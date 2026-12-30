local function read(path)
    local f=assert(io.open(path))
    local s=f:read('*a')
    f:close()
    return s
end
local options=require('./lib/jsonlua').parse(read('actions/lib/frontline-engagement.json')).vars['^frontline_engagement']
local cfg=options.coverage
local target={id=1,x=0,y=0,z=0,heading=0,valid_target=true,hpp=100,model_size=2,name='Test'}
local me={x=0,y=2,z=0}
local mobs, scans={},0
local function add(id,x,y)
    local m={id=id,index=id,x=x,y=y,z=0,spawn_type=16,valid_target=true,hpp=100,status=1,claim_id=99}
    mobs[id]=m
    return m
end
local ffxi={
    get_mob_array=function() scans=scans+1;return mobs end,
    get_mob_by_target=function()return me end,
    get_mob_by_id=function(id)if id==target.id then return target end; return mobs[id] end
}
local ctx={bt=target,time=1,scopes={target=1},action={},party1_by_index={},gambit={distance_z=5},
    movementAvailable=function()return true end,postpone=function()end}
ctx.hasEffect=function(m) ctx.effect='changed';return m.asleep end
local smart={tolerance=0.1}
function smart:findMobOffset(t,a,d,o)
    local r=d+t.model_size*o.radius_multiplier
    return {t.x+r*math.cos(t.heading+a),t.y-r*math.sin(t.heading+a)}
end
ctx.move=function(p)
    me.x,me.y=p.x,p.y
    target.heading=target.heading+0.8 -- A turn during movement must not spoil arrival.
    return true
end
local env=setmetatable({context=ctx,smartMove=smart,windower={ffxi=ffxi},alignment=require('./lib/alignment'),
    settings={minDistanceList={Test=1}},directionality={faceTarget=function()end},
    partyInfo={canShareClaimOnMob=function(_,m)return m.claim_id~=55 end,
        canShareClaim=function(_,id)return id~=55 end,isMember=function(_,id)return id==99 end}},{__index=_G})
local body=assert(read('lib/action-context.lua'):match('(local function alignmentPositionMatches.-)    context%.align2 ='))
local follow=assert(read('lib/action-context.lua'):match('(context%.followDistance = function.-)    context%.furthestIndex ='))
setfenv(assert(loadstring(body..follow)),env)()
options.distribute=true
options._distance=0.5
options.radius_multiplier=0.5
local function aligned()
    return ctx.aligned(target,options.angle,options._distance,0.1,options)
end
local function move()
    return ctx.align(target,options.angle,options._distance,2,false,0.1,options)
end
options.angle='aside'
aligned()
assert(not ctx.frontlineCoverageReady(options) and scans==0)
options.angle='cover_front'
add(2,8,1.5)
add(3,8,-1.5)
ctx.effect='original'
assert(not aligned() and not ctx.frontlineCoverageReady(options))
assert(move() and aligned() and ctx.frontlineCoverageReady(options))
assert(math.abs(me.x+2)<1e-6 and math.abs(me.y)<1e-6 and ctx.effect=='original')
target.heading=2
ctx.time=3.99
assert(aligned() and scans==1)
mobs[2].asleep=true
assert(not ctx.frontlineCoverageReady(options) and scans==1)
ctx.time=4
cfg.fallback='front'
assert(not aligned() and scans==2)
cfg.avoid_sleeping=false
assert(aligned() and scans==3)
ctx.scopes.target=3
assert(aligned() and scans==4)
target.id=10
assert(aligned() and scans==5)
-- Current position wins ties, and a larger minimum gain suppresses a move.
mobs={}
add(4,0,0)
add(5,6,0)
me.x,me.y=0,2
cfg.min_gain=2
assert(aligned())
cfg.min_gain=1
assert(not aligned())
mobs[5].status=0
ctx.time=10
assert(aligned())
cfg.aggro_only=false
assert(not aligned())
mobs[5].claim_id=55
ctx.time=14
assert(aligned())
-- Radial attacks are centered on the player, including behind the player.
mobs={}
add(6,5,0)
options.angle='cover_radial'
cfg.range=3
cfg.min_mobs=2
assert(not aligned() and move() and aligned())
assert(math.abs(me.x-2)<1e-6 and ctx.frontlineCoverageReady(options))
cfg.min_mobs=3
assert(not ctx.frontlineCoverageReady(options))
local before=scans
options.angle=90
aligned()
assert(not ctx.frontlineCoverageReady(options) and scans==before)
-- Exercise the actual cleave branch, including the unchanged proximity path.
local json=require('./lib/jsonlua')
local drg=json.parse(read('settings/namespaces/battle/cleave/actions/lib/common/drg.json')).vars
local ws=json.parse(read('settings/namespaces/_base/actions/lib/ws/all-out-melee.json'))
local condition
for _,action in ipairs(ws.actions) do
    if type(action.when)=='table' then
        for _,expr in ipairs(action.when) do
            if expr:find('frontlineCoverageReady') then condition=expr end
        end
    end
end
assert(drg.ws.all_out_melee.cleave_ws[1]=='Sonic Thrust')
ctx.vars=drg
ctx.mobsInRangeOf=function()error('unexpected legacy proximity scan')end
local canCleave=setfenv(assert(loadstring('return '..condition)),ctx)
drg.frontline_engagement._distance=1
drg.frontline_engagement.radius_multiplier=0.5
mobs={}
add(7,-4,0)
assert(canCleave())
mobs[7].y=2
assert(canCleave() and scans==before+1) -- outside a 3-yalm rectangle
mobs[7].y=3
assert(not canCleave() and scans==before+1)
ctx.vars.ws.all_out_melee.use_coverage=nil
ctx.mobsInRangeOf=function(bt,r) assert(bt==target and r==4);return 2 end
assert(canCleave() and scans==before+1)
print('PASS: coverage geometry, model padding, rotation, filtering, cache, live WS checks and dormant conventional angles')

-- Exercise the real WS wrapper with two validations and a moving neighbor.
local use=assert(read('lib/action-context.lua'):match('(context%.useWeaponSkill = function.-\n    end)'))
setfenv(assert(loadstring(use)),env)()
env.actionCategories={WEAPON_SKILL=7}
env.directionality.facingOffsetAmount=function()return 0 end
env.directionality.radToDeg=function(n)return math.deg(n) end
target.distance=4
me.name,me.heading='Other',0
ctx.me=me
ffxi.get_mob_by_target=function(s) if s=='me' then return me end;return target end
local opts=drg.frontline_engagement
opts.coverage.diagnostics={player='Ladrian',weapon_skill='Sonic Thrust',limit=3}
mobs[7].y=0
assert(ctx.frontlineCoverageReady(opts) and not ctx._coverageCheck)
me.name='Ladrian'
assert(ctx.frontlineCoverageReady(opts) and ctx._coverageCheck)
local skill={name='Sonic Thrust',prefix='/weaponskill',targets={}}
local result={outcome='completed',dispatched=true,results={
    {target_id=target.id,damage=1234},{target_id=7,missed=true}}}
env.sendObservedAction=function(_,_,_,_,policy)
    if not policy.validate() then return false,{outcome='failed',dispatched=false} end
    mobs[7].y=3
    assert(policy.validate())
    return true,result
end
local open,rows=io.open,{}
env.windower.addon_path='test/'
env.windower.dir_exists=function()return true end
io.open=function(path,mode)
    assert(mode=='a' and path:match('^test/%.data/coverage/Ladrian%-%d+%.jsonl$'))
    return {write=function(_,line)rows[#rows+1]=json.parse(line);return true end,
        close=function()return true end}
end
local ok,observed=ctx.useWeaponSkill(skill)
assert(ok and observed==result and #rows==1)
local row=rows[1]
assert(row.checked and row.prediction.hits==2 and row.prediction.neighbors[1].dy==0)
assert(row.prediction.shape=='cone' and row.prediction.angle==45 and not row.prediction.width)
assert(row.validation.neighbors[1].y==3 and row.validation.player.heading==0)
assert(row.results[2].missed and row.results[1].damage==1234 and scans==before+1)
ctx.action={}
assert(not ctx.useWeaponSkill(skill,function()return false end))
assert(not rows[2].checked and not rows[2].dispatched and not rows[2].validation)
opts.coverage.diagnostics.fallback_skill='Impulse Drive'
opts.coverage.diagnostics.limit=5
opts.angle_misalignment={target=target.id,since=ctx.time-0.25}
assert(not ctx.frontlineCoverageReady(opts))
ctx.action={}
skill.name='Impulse Drive'
assert(ctx.useWeaponSkill(skill))
assert(rows[3].fallback_skill and rows[3].checked and rows[3].prediction.reason=='too_few_hits')
assert(rows[3].prediction.hits==1 and rows[3].misaligned_seconds==0.25 and scans==before+1)
target.id=11
assert(ctx.useWeaponSkill(skill) and not rows[4].checked and not rows[4].misaligned_seconds)
local attempts=0
io.open=function()attempts=attempts+1;error('disk full')end
assert(ctx.useWeaponSkill(skill) and ctx.useWeaponSkill(skill) and attempts==1)
io.open=open
print('PASS: scoped prediction, last validation, results, rejected guard, failed logging and trace cap')

-- A nearby add fits the rectangle either way. Prefer looking through the
-- primary toward the add, but don't move for tiny improvements.
local coverage=require('./lib/coverage-alignment')
local function planFor(mode)
    local _,plan=coverage.resolve(ctx,target,mode,1,opts,smart,ffxi,env.partyInfo)
    return plan
end
function smart:followDistance(t,d,o) return d+t.model_size*o.radius_multiplier end
function smart:getJobInfo() return nil end
function smart:followMob(t,d,o) return d end
local range=opts.coverage.distance
assert(range.min==0.5 and range.max==1.5 and range.step==0.5)
mobs={}
add(12,0,1.75)
add(13,0,-1.75)
add(14,5,0)
-- Even when a wider radius would cover more adds, cleave DRG must approach
-- from the previous outer limit and stay inside the configured melee range.
local savedSize,savedName,savedMultiplier=target.model_size,target.name,opts.radius_multiplier
target.model_size,target.name,opts.radius_multiplier=1,'Devouring Mosquito',0.9
me.x,me.y=-4.4,0
local stop=ctx.followDistance(target,0.5,opts)
assert(stop>=1.4-1e-6 and stop<=2.4+1e-6 and ctx.follow(target,0.5,opts)<=1.5+1e-6)
assert(not ctx.aligned(target,opts.angle,0.5,0.5,opts))
target.model_size,target.name,opts.radius_multiplier=savedSize,savedName,savedMultiplier
-- Exercise the general planner with a wider custom range.
range.max=3.5
me.x,me.y=-2,0
ctx.time=ctx.time+10
local count=scans
assert(math.abs(ctx.followDistance(target,1,opts)-4.5)<1e-6)
assert(math.abs(ctx.follow(target,1,opts)-3.5)<1e-6)
assert(not ctx.aligned(target,nil,1,0.1,opts))
assert(ctx.align(target,opts.angle,1,2,false,0.1,opts))
assert(ctx.aligned(target,nil,1,0.1,opts) and ctx.aligned(target,opts.angle,1,0.1,opts))
assert(ctx.frontlineCoverageReady(opts) and ctx._coverageCheck.prediction.hits==4 and scans==count+1)
range.max=2
assert(ctx.followDistance(target,1,opts)<=3.000001 and scans==count+2)
range.max=3.5
-- An off-grid position with perfect coverage requires no correction.
mobs={}
add(15,1,0)
me.x=-2.31
assert(math.abs(ctx.followDistance(target,1,opts)-2.31)<1e-6)
assert(ctx.aligned(target,opts.angle,1,0.1,opts))
me.x=-1
ctx.time=ctx.time+10
assert(math.abs(ctx.followDistance(target,0.5,opts)-2)<1e-6) -- target minimum 1 plus padding
mobs={}
ctx.time=ctx.time+10
assert(math.abs(ctx.followDistance(target,1.25,opts)-2.25)<1e-6)
-- A turn is necessary, but retreating to the outer endpoint improves the
-- average angle by less than five degrees. Prefer the shorter route.
add(16,1,0.5)
add(17,1,-0.5)
me.x,me.y=0,2
ctx.time=ctx.time+10
assert(math.abs(ctx.followDistance(target,1,opts)-2)<1e-6)
opts.coverage.min_angle_gain=0
assert(math.abs(ctx.followDistance(target,1,opts)-4.5)<1e-6)
opts.coverage.min_angle_gain=5
opts.coverage.distance=nil
print('PASS: adaptive distance, shared snapshot, follow, target minimum, off-grid hold and fallback')
-- At radius 2 looking along +X, test both edges and the circular range cap.
me.x,me.y=-2,0
mobs={}
local edge=math.tan(math.rad(22.5))
local point=add(12,-1,edge)
local cone=planFor('cover_front')
local function ready(plan)
    return coverage.ready(plan,ctx,target,opts,ffxi,env.partyInfo)
end
assert(cone.world and ready(cone))
point.y=-edge
assert(ready(cone))
point.y=-edge-0.01
assert(not ready(cone))
opts.coverage.angle=60
assert(ready(planFor('cover_front')))
opts.coverage.angle=nil
assert(not ready(planFor('cover_front')))
point.x,point.y=8,0
assert(ready(cone))
point.y=0.1
assert(not ready(cone))
point.x,point.y=-3,0
assert(not ready(cone) and ready(planFor('cover_radial')))
point.x,point.y=4,2
point.asleep=true
assert(not ready(cone) and ctx._coverageCheck.prediction.reason=='protected_mob')
point.asleep=false
assert(ready(cone))
opts.coverage.shape=nil
assert(not ready(planFor('cover_front')))
print('PASS: cone edges, radial range cap, live veto, shape and opening changes')

mobs={}
add(12,1,0)
me.x,me.y=-0.7,1.87
local start=-math.atan2(me.y,me.x)
opts.coverage.min_angle_gain=nil
assert(math.abs(planFor('cover_front').world-start)<1e-6)
opts.coverage.min_angle_gain=5
assert(math.abs(planFor('cover_front').world-math.pi)<1e-6)
assert(math.abs(planFor('cover_radial').world-start)<1e-6)
me.x,me.y=-2,0.2
local current=-math.atan2(me.y,me.x)
assert(math.abs(planFor('cover_front').world-current)<1e-6)
opts.coverage.min_angle_gain=1
assert(math.abs(planFor('cover_front').world-math.pi)<1e-6)
print('PASS: frontal centering, movement threshold, cache invalidation and unchanged radial ties')

-- Exercise the actual all-out cleave condition and single-target fallback.
local fallback
for _,expr in ipairs(ws.actions[#ws.actions].when) do
    if expr:find('frontline_coverage_waiting') then
        fallback=setfenv(assert(loadstring('return '..expr)),ctx)
    end
end
ctx.vars.ws.all_out_melee.use_coverage=true
opts.coverage.shape='cone'
opts.coverage.distance=range
opts.coverage.min_angle_gain=5
opts.coverage.refresh_period=0.5
assert(opts.coverage.wait_for_coverage==0 and opts.coverage.wait_for_minimum_coverage==1)
ctx.action={}
ctx.time=100
me.x,me.y=-2,0
mobs={}
add(20,1,0)
add(21,0,1.5)
-- Fast cleaves spend TP immediately even when moving could add another target.
assert(canCleave() and ctx._coverageCheck.prediction.hits==2 and not ctx.action._coverageWait)
mobs[20].hpp=0
assert(not canCleave() and not fallback())
ctx.time=100.25
mobs[20].hpp=100
assert(canCleave() and not ctx.action._coverageWait and not ctx._coverageMoveDeadline)
assert(ctx._coverageCheck.prediction.coverage_wait_seconds==0.25)
mobs[20].hpp=0
assert(not canCleave() and not fallback())
ctx.time=100.99
assert(not canCleave() and not fallback())
ctx.time=101.25
assert(not canCleave() and fallback() and not ctx._coverageMoveDeadline)
assert(ctx._coverageCheck.prediction.coverage_wait_seconds==1)
ctx.time=102
assert(not canCleave() and not fallback())
mobs[21].hpp=0
assert(not canCleave() and fallback() and not ctx.action._coverageWait)
mobs[21].hpp=100
opts.coverage.wait_for_minimum_coverage=nil
ctx.time=100
assert(not canCleave() and fallback())
mobs[20].hpp=100
opts.coverage.wait_for_coverage=1.5
assert(not canCleave() and not fallback())
ctx.time=101.49
assert(not canCleave() and not fallback()) -- replan cannot extend the deadline
assert(ctx._coverageMoveDeadline<=os.clock()+0.011)
ctx.time=101.5
assert(canCleave() and fallback() and not ctx._coverageMoveDeadline)
local prediction=ctx._coverageCheck.prediction
assert(prediction.hits==2 and prediction.planned_hits==3 and prediction.coverage_wait_seconds==1.5)
ctx.time=102
assert(not canCleave() and not fallback())
ctx.time=102.2
local moveNow=ctx.move
ctx.move=function(p)
    assert(p.duration>0 and p.duration<=1.5)
    return moveNow(p)
end
assert(ctx.align(target,opts.angle,1,5,false,0.1,opts))
ctx.move=moveNow
assert(canCleave() and not ctx.action._coverageWait)
assert(ctx._coverageCheck.prediction.hits==3)
me.x=-2
ctx.time=103
assert(not canCleave())
mobs[21].hpp=0
ctx.time=103.1
assert(canCleave() and not ctx.action._coverageWait) -- live gain disappeared
mobs[21].hpp=100
mobs[20]=nil
ctx.time=104
assert(not canCleave() and not fallback())
target.id=42
ctx.time=105
assert(not canCleave() and not fallback())
ctx.time=105.6
assert(not canCleave() and not fallback())
ctx.time=106.5
assert(not canCleave() and fallback()) -- one hit left, permit Impulse Drive
opts.coverage.wait_for_coverage=nil
assert(not canCleave() and fallback())
print('PASS: coverage deferral, live gains, refresh, target reset, expiry and fallback')
