local ctx={me={buffs={}},player={main_job='RUN'},effect='unchanged',effect_count=7}
require('./lib/runes').attach(ctx)
local r=ctx.runes
for _,level in ipairs({1,4,5,34,35,64,65,99}) do
    ctx.player.main_job_level=level
    local cap=level<5 and 0 or level<35 and 1 or level<65 and 2 or 3
    assert(r.capacity()==cap)
    for n=0,3 do
        ctx.me.buffs={33}
        for i=1,n do table.insert(ctx.me.buffs,529) end
        assert(r.count()==n and r.count('lux')==n and r.count('invalid')==0)
        assert(r.full()==(cap>0 and n>=cap))
        assert(r.next({'Lux'})==(n<cap and 'Lux' or nil))
    end
end
ctx.player={main_job='WAR',main_job_level=99,sub_job='RUN',sub_job_level=49}
ctx.me.buffs={529,33,523}
local mixed={'Ignis','Lux','Tenebrae'}
assert(r.capacity()==2 and r.full() and not r.next(mixed))
ctx.player.sub_job_level=34
assert(r.capacity()==1 and not r.next(mixed))
ctx.player={main_job_id=1,sub_job_id=22,sub_job_level=49}
assert(r.capacity()==2)
ctx.player={main_job='WAR',sub_job='SAM',main_job_level=99}
assert(r.capacity()==0 and not r.full() and not r.next('Lux'))
ctx.player={main_job_id=22,main_job_level=99}
assert(r.next(mixed)=='Tenebrae' and ctx.next_rune=='Tenebrae')
assert(not r.next({'Lux','Ignis'}) and not ctx.next_rune)
assert(r.next('lux')=='Lux')
assert(not r.next({'Lux','invalid'}) and not ctx.next_rune)
assert(not r.next({}) and not r.next(false) and not r.next(nil))
ctx.me.buffs={523,530,33,529}
assert(not r.next(mixed) and ctx.effect=='unchanged' and ctx.effect_count==7)
assert(table.concat(mixed,',')=='Ignis,Lux,Tenebrae')
local active=r.active()
assert(table.concat(active,',')=='Ignis,Tenebrae,Lux')
active[1]='Gelus'
assert(r.count('Ignis')==1)
for element,name in pairs({Fire='Unda',Ice='Ignis',Wind='Gelus',Earth='Flabra',
    Lightning='Tellus',Thunder='Tellus',Water='Sulpor',Light='Tenebrae',Darkness='Lux'}) do
    assert(r.forResistance(element)==name)
end
assert(not r.forResistance('unknown'))

-- Simulate replacing the oldest rune until a full mismatched stack converges.
local ids={Lux=529,Ignis=523,Tenebrae=530}
for _,desired in ipairs({mixed,{'Lux','Lux','Tenebrae'},{'Ignis'}}) do
    for a=523,530 do for b=523,530 do for c=523,530 do
        ctx.me.buffs={a,b,c}
        for i=1,3 do
            local name=r.next(desired)
            if not name then break end
            table.remove(ctx.me.buffs,1)
            table.insert(ctx.me.buffs,ids[name])
        end
        assert(not r.next(desired))
        for _,name in ipairs(desired) do assert(r.count(name)>0) end
    end end end
end
print('PASS: rune capacity, resistance, counts and 1536 stack replacement scenarios')
