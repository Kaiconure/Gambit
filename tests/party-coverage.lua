local function read(path)
    local f=assert(io.open(path))
    local body=f:read('*a')
    f:close()
    return body
end
local source=read('lib/action-context.lua'):gsub("('[^'\r\n]*'):format","(%1):format")
local enum=assert(source:match('(local function enumerateContextByExpression.-)local function getNextMemberEnumerator'))
local setup=assert(source:match('(local function setPartyEnumerators.-)local function setArrayEnumerators'))
local chunk=assert(loadstring(enum..setup..'\nreturn setPartyEnumerators'))
local now=0
local messages={}
local coordinator=require('./lib/party-cover')
setfenv(chunk,setmetatable({targetSelectors=require('./lib/target-selectors'),
    windower={send_ipc_message=function(message) messages[#messages+1]=message end},
    require=function(name) if name=='./lib/party-cover' then return coordinator end return require(name) end,
    os={clock=function() return now end},
    resources={jobs={[3]={ens='WHM'},[5]={ens='RDM'},[20]={ens='SCH'}}},
    PARTY_MEMBER_FIELD_NAMES={'p0','p1','p2','p3','p4','p5'}},{__index=_G}))
local attach=chunk()
local guard=require('./lib/action-errors')
local definitions={}
for _,fn in ipairs(require('./lib/jsonlua').parse(read('actions/lib/fn/common.json')).functions) do
    if fn.name=='sneak_all' or fn.name=='invis_all' then
        fn._whenFn=assert(loadstring('return '..guard.normalizeWhen(fn.when)))
        local commands={}
        assert(guard.compileBlock(fn,fn,'commands',commands))
        fn.commands=commands
        definitions[fn.name]=fn
    end
end
local definition=definitions.sneak_all

local roster={
    {name='Alpha',main_job='WHM',main_job_level=20},
    {name='Beta',main_job='BRD',main_job_level=99,sub_job='RDM',sub_job_level=20},
    {name='Charlie',main_job='DNC',main_job_level=99},
    {name='Delta',main_job='NIN',main_job_level=99},
    {name='Echo'}, -- no job data
    {name='Foxtrot',main_job='SCH',main_job_level=19,sub_job='WHM',sub_job_level=19},
}
local function client(order)
    local ctx={action={enumerators={}},session={}}
    ctx.log=function(message) ctx.warning=message end
    for i,id in ipairs(order) do
        local m=require('./lib/variable-values').copy(roster[id])
        m.id,m.symbol,m.is_me=id,'p'..(i-1),i==1
        m.x,m.y,m.distance,m.valid_target,m.is_player=0,0,0,true,true
        ctx[m.symbol]=m
    end
    ctx.me=ctx.p0
    ctx.hasSpell=function(name)
        if name=='Protect' or name=='Shell' then
            ctx.spell={name=name,status=name=='Protect' and 40 or 41,
                targets={Party=true,Self=true,NPC=true,Ally=true},levels={[3]=10,[5]=10}}
            return true
        end
        assert(name=='Sneak' or name=='Invisible')
        local level=name=='Sneak' and 20 or 25
        ctx.spell={name=name,status=name=='Sneak' and 71 or 69,targets={Party=true,Self=true},
            levels={[3]=level,[5]=level,[20]=level}}
        return true
    end
    ctx.canUseSpell=ctx.hasSpell
    ctx.hasBuff=function(m,id) return m.covered==id end
    ctx.getMobByTarget=function(symbol) return ctx[symbol] end
    ctx.wait=function(seconds) ctx.delay=seconds end
    ctx.useSpell=function(m,spell,_,validate)
        assert(spell.name==ctx.spell.name)
        if not validate() then return false end
        ctx.cast,ctx.used=m.name,spell.name
        return true
    end
    attach(ctx)
    return ctx
end
local function pending(ctx)
    local found=guard.when(definition,ctx)
    local names={}
    for _,m in ipairs(ctx.members) do names[#names+1]=m.name end
    assert(ctx.member_count==#names and ctx.member==ctx.members[1])
    assert((not not found)==(#names>0))
    return table.concat(names,',')
end
local a=client{1,2,3,4,5,6}
local b=client{2,6,5,3,4,1}
assert(pending(a)=='Charlie,Echo,Alpha')
assert(pending(b)=='Delta,Foxtrot,Beta')
assert(guard.commands(definition,a,'commands') and a.cast=='Charlie' and a.delay==3)
a.p2.covered=71
assert(pending(a)=='Echo,Alpha' and pending(b)=='Delta,Foxtrot,Beta')
-- A late buff update or slot replacement cancels a queued spell.
a.cast=nil
a.p4.covered=71
assert(guard.commands(definition,a,'commands') and not a.cast and a.delay==1)
assert(pending(a)=='Alpha')
a.p0.covered=71
assert(pending(a)=='' and not a.action.enumerators.member)
assert(pending(b)=='Delta,Foxtrot,Beta')
b.p4=b.p3
assert(guard.commands(definition,b,'commands') and not b.cast)
-- Both observers agree that only Beta can reach Charlie.
a,b=client{1,2,3},client{2,3,1}
a.p1.x,a.p2.x,b.p0.x,b.p1.x=12,16,12,16
a.p2.distance,b.p1.distance=16,4
assert(pending(a)=='Alpha' and pending(b)=='Charlie,Beta')
a.p1.is_dead=true
a.p2.x,a.p2.distance=3,3
assert(pending(a)=='Charlie,Alpha')
a.p2.is_player=false
assert(pending(a)=='Alpha')
-- An unrelated use of the selector requires no Sneak-specific code.
b.p0.main_job='GEO'
assert(b.canPartyCover('not is_me',{providers={GEO=50}})==b.p2)
assert(not b.canPartyCover('true',{providers={PLD=1}}))
definition=definitions.invis_all
a,b=client{1,2,3,4,5,6},client{2,6,5,3,4,1}
a.p0.main_job_level,b.p5.main_job_level=25,25
a.p1.covered=71
assert(pending(a)=='Beta,Charlie,Delta,Echo,Foxtrot,Alpha' and pending(b)=='')
assert(guard.commands(definition,a,'commands') and a.used=='Invisible' and a.cast=='Beta' and a.delay==3)
a.p1.sub_job_level,b.p0.sub_job_level=25,25
assert(pending(a)=='Charlie,Echo,Alpha' and pending(b)=='Delta,Foxtrot,Beta')
a.p2.covered=69
assert(guard.commands(definition,a,'commands') and a.delay==1)
assert(pending(a)=='Echo,Alpha')
a.p4.distance=15
assert(not a.usePartyCover())
-- Party-targeted job abilities can supply provider levels separately.
a.hasAbility=function(name) a.ability={name=name,targets={Party=true}}; return true end
a.canUseAbility=function(name) return name=='Test' end
a.useAbility=function(m,ability,validate)
    return ability==a.ability and m==a.p1 and validate()
end
local options={ability='Test',providers={WHM=25}}
assert(not a.canPartyCover(options) and not a.usePartyCover())
options.effect=99
assert(a.canPartyCover(options)==a.p1 and a.usePartyCover())
assert(a.canPartyCover(options)==a.p1)
a.p1.covered=99
assert(not a.usePartyCover())
-- A Trust with a qualifying job is still only a recipient.
a=client{1,2,3}
a.p0.main_job_level=25
a.p1.is_player,a.p1.is_trust=false,true
for _,name in ipairs({'Sneak','Invisible'}) do
    assert(a.canPartyCover({spell=name,self_last=true,include_trusts=true})==a.p2)
end
local protect={spell='Protect',self_last=true}
assert(a.canPartyCover({spell='Protect',include_trusts=false,self_last=true})==a.p2)
assert(a.canPartyCover(protect)==a.p1 and a.usePartyCover())
attach(a) -- new selection closures, same session
assert(a.canPartyCover(protect)==a.p1 and a.usePartyCover())
assert(a.canPartyCover(protect)==a.p2)
assert(a.canPartyCover({spell='Shell',self_last=true})==a.p1)
now=4.9
assert(a.canPartyCover(protect)==a.p2)
now=5
assert(a.canPartyCover(protect)==a.p1)
local cast=a.useSpell
a.useSpell=function() return false,{dispatched=false,failed=true} end
for i=1,3 do assert(a.canPartyCover(protect)==a.p1 and not a.usePartyCover()) end
a.useSpell=function() return false,{dispatched=true,failed=true} end
for i=1,2 do assert(a.canPartyCover(protect)==a.p1 and not a.usePartyCover()) end
assert(a.canPartyCover(protect)==a.p2)
a.p1.covered=40
assert(a.canPartyCover(protect)==a.p2)
a.p1.covered=nil
a.useSpell=cast
assert(a.canPartyCover(protect)==a.p1)
-- Separate IPC state for each caster. Beta has finished and is waiting
-- for Alpha to cover Charlie. A missed buff on Charlie is handed to Beta.
a,b=client{1,2,3},client{2,3,1}
a.zone_id,b.zone_id=42,42
a.p0.covered,a.p1.covered,b.p0.covered,b.p2.covered=71,71,71,71
a.action._running,b.action._running=true,true
local primary=coordinator
local backup=dofile('lib/party-cover.lua')
local sneak={spell='Sneak',max_distance=15,retry_delay=3,coverage_timeout=12}
coordinator=backup
assert(not b.canPartyCover(sneak) and b.action._partyCover.missing=='Charlie')
assert(b.warning:find('Waiting for Sneak on Charlie'))
coordinator=primary
for i=1,2 do assert(a.canPartyCover(sneak)==a.p2 and a.usePartyCover()) end
assert(not a.canPartyCover(sneak) and a.warning:find('Charlie'))
local message=messages[#messages]
coordinator=backup
local party={get_party=function() return {p0={mob={id=2}},p1={mob={id=3}},p2={mob={id=1}}} end}
assert(backup.receive(message,99,party,now) and not b.canPartyCover(sneak))
assert(backup.receive(message,42,{get_party=function() return {} end},now) and not b.canPartyCover(sneak))
assert(backup.receive(message,42,party,now) and b.canPartyCover(sneak)==b.p1)
b.p0.covered=nil
sneak.self_last=false
assert(b.canPartyCover(sneak)==b.p1 and b.members[2]==b.p0)
assert(b.usePartyCover() and b.cast=='Charlie')
b.p0.covered,b.p1.covered=71,71
assert(not b.canPartyCover(sneak) and not b.action._partyCover)
coordinator=primary
now=now+3
assert(a.canPartyCover(sneak)==a.p2)
now=now+9
assert(not a.canPartyCover(sneak) and a.action._partyCover.expired)
assert(a.action._partyCover.missing=='Charlie')
a.p2.covered=71
assert(not a.canPartyCover(sneak) and not a.action._partyCover)
a.party={p3={name='Delta',zone=42}}
assert(not a.canPartyCover(sneak) and a.action._partyCover.missing=='Delta')
a.party.p3.zone=43
assert(not a.canPartyCover(sneak) and not a.action._partyCover)
print('PASS: coordinated coverage, Trusts, pre-cast checks, IPC handoffs, timeout and confirmation')
