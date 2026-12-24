local selectors=require('./lib/target-selectors')
local function read(path)
    local f=assert(io.open(path))
    local text=f:read('*a')
    f:close()
    return text
end
local function member(id,name,job,buffs)
    return {id=id,name=name,main_job=job,buffs=buffs,is_participant=true}
end
local c={p0=member(1,'Alpha','RDM'),p1=member(2,'Book','SCH',{358}),
    p2=member(3,'Zulu','WHM'),p3=member(4,'Delta','whm'),p4=member(5,'Tank','PLD')}
c.me=c.p0
local source=read('lib/action-context.lua')
local methods=assert(source:match('(context.findPrimaryTank = function.-)%s*%-%- Selector queries'))
assert(loadstring('local context,targetSelectors=...\n'..methods))(c,selectors)
local function check(expected)
    assert(c.findPrimaryHealer()==expected and c.primary_healer==expected)
    assert(c.isPrimaryHealer()==(expected==c.me))
    assert(selectors.orderedNames(c,'primary_healer')[1]==(expected and expected.name))
end
c.party_leader=c.p0
check(c.p3)
c.party_leader=c.p1
check(c.p3)
c.party_leader=c.p2
check(c.p2)
c.party_leader=c.p0
c.p2.name='DELTA'
check(c.p2) -- Equal case-folded names, lower ID wins.
c.p2.name='Zulu'
c.p2.is_participant=false
check(c.p3)
c.p3.is_participant=false
check(c.p1)
c.p1.buffs={401}
assert(c.hasLightArts(c.p1) and not c.hasDarkArts(c.p1))
check(c.p1)
for _,id in ipairs({359,402}) do
    c.p1.buffs={id}
    assert(c.hasDarkArts(c.p1) and not c.hasLightArts(c.p1))
    check(c.me)
end
c.p1.buffs=nil
check(c.me)
assert(#selectors.orderedNames(c,'^primary_healer')==0)
assert(#selectors.orderedNames(c,{'RDM','~primary_healer'})==0)
c.me.buffs={358}
assert(c.hasLightArts() and not c.hasDarkArts())
c.me.is_participant=false
check(nil)
c.me.is_participant=true
c.p3.is_participant=true
assert(c.setPrimaryTank(c.me)==c.me)
assert(c.setPrimaryHealer('tank')==c.p4)
check(c.p4)
assert(c.findPrimaryTank()==c.me)
assert(c.setPrimaryHealer(c.p4)==c.p4)
c.p4=member(5,'Tank','PLD')
check(c.p4)
c.p4.is_participant=false
check(c.p3)
c.p4.is_participant=true
check(c.p4)
assert(c.setPrimaryHealer(false)==c.p3)
c.setPrimaryTank(nil)

local function config(path)
    return require('./lib/jsonlua').parse(read('settings/namespaces/_base/actions/'..path..'.json'))
end
local function eligible(rule)
    for _,expr in ipairs(rule.precondition or {}) do
        local f=assert(loadstring('return '..expr))
        setfenv(f,c)
        if not f() then return false end
    end
    return true
end
local function sequence(actions)
    local result
    for _,rule in ipairs(actions) do
        local name=rule.import or (rule.imports and rule.imports[1])
        if name and name:match('^heals/.*%-cure%-sequence$') and eligible(rule) then
            assert(not result,'overlapping cure sequences')
            result=name
        end
    end
    return result
end
local shared=config('lib/heals/party-cures').actions
local rdm=config('rdm').battle
local regen=config('lib/buffs/healer-regen').actions[1]
for _,primary in ipairs({true,false}) do
    c.p3.is_participant=not primary
    assert(eligible(regen)==primary)
    for _,force in ipairs({true,false}) do
        for _,early in ipairs({true,false}) do
            c.vars={setup={use_main_cure=force,healer_priority=early}}
            local expected=(force or primary) and 'heals/main-cure-sequence' or 'heals/backup-cure-sequence'
            assert(sequence(shared)==expected and sequence(rdm)==expected)
        end
    end
end
print('PASS: healer priority, Arts, failover, overrides, selectors and exclusive healing sequences')
c.vars={setup={}}
c.p0.main_job='SCH'
c.p0.buffs={401}
c.p3.is_participant=true
assert(c.isHealer() and c.isBackupHealer() and not c.isNuker())
assert(sequence(shared)=='heals/backup-cure-sequence')
c.p3.is_participant=false
assert(not c.isBackupHealer() and sequence(shared)=='heals/main-cure-sequence')
for _,buff in ipairs({359,402,0}) do
    c.me.buffs={buff}
    assert(not c.isHealer() and not c.isBackupHealer() and c.isNuker()==(buff~=0))
    assert(sequence(shared)=='heals/emergency-cure-sequence')
end
c.setPrimaryHealer(c.me)
assert(sequence(shared)=='heals/main-cure-sequence')
c.setPrimaryHealer(nil)
c.vars.setup.use_main_cure=true
assert(sequence(shared)=='heals/main-cure-sequence')
for _,job in ipairs({'RDM','BLM','BLU','GEO','WHM','RUN'}) do
    local other=member(10,'Other',job)
    assert(c.isHealer(other)==(job=='WHM' or job=='RDM'))
    assert(c.isNuker(other)==(job~='WHM' and job~='RUN'))
end
print('PASS: live healer and nuker roles, SCH emergency fallback and overrides')
