local songs = require('./lib/bard-songs')
local context = require('./lib/bard-context')
local factory = require('./lib/execution-factory')
local function role(name)
    local f = assert(io.open('actions/lib/roles/'..name..'.json'))
    local data = require('./lib/jsonlua').parse(f:read('*a'))
    f:close()
    return data.vars['^bardic']
end
local bard = role('bardic')
for k,v in pairs(role('bardic-pianissimo')) do bard[k]=v end
bard.max_songs=3
local march, high, low, mad = 'Victory March','Valor Minuet V','Valor Minuet IV','Blade Madrigal'
local spells, buffs = {}, {}
local function add(id,name,status,family)
    spells[id]={type='BardSong',en=name,status=status,duration=120}
    buffs[status]={en=family}
end
add(420,march,214,'March')
spells[420].element=4
add(398,high,198,'Minuet')
add(397,low,198,'Minuet')
add(400,mad,199,'Madrigal')
add(435,'Sage Etude',215,'Etude')
add(386,"Mage's Ballad III",196,'Ballad')
songs.init({spells=spells,buffs=buffs})
local now, clarion = 100,false
local me, dd = {id=1,buffs={},name='Gavilar'}, {id=2,name='Ladrian'}
local party={p0={mob=me},p1={mob=dd}}
local ctx=setmetatable({vars={bardic=bard},me=me},{__index=_G})
ctx.hasEffect=function(name) return name=='Clarion Call' and clarion end
ctx.resolveSpellChoice=function(name) return {name=name=='best:Minuet' and high or name} end
ctx.execute=function(code,...) return factory.execute(code,ctx,...) end
ctx.executeLua=function(code,...) return factory.executeLua(code,ctx,...) end
ctx.canUseSpell=function(name) ctx.selected=name return true end
local function attach() context.attach(ctx,function() return now end) end
attach()
local gear
local function cast(id,who,caster,fail)
    local targets={}
    for _, p in ipairs(who or {me,dd}) do
        targets[#targets+1]={id=p.id, actions={{message=fail or (p==me and 230 or 266),param=spells[id].status}}}
    end
    songs.observe({category=4,actor_id=caster or 1,param=id,targets=targets},me,party,now,gear)
end
local function sync(ids, times)
    me.buffs=ids
    songs.sync(1,ids,times,now)
    songs.sync(2,ids,nil,now)
end
local desired={march,high,mad}
cast(398,nil,nil,75)
assert(ctx.songCount(me)==0)
cast(398)
sync({198},{900})
now=110
cast(397)
sync({198,198},{900,940})
now=120
cast(420)
sync({214,198,198},{980,940,900})
-- Reordered timer slots and small clock corrections preserve distinct tiers.
songs.sync(1,{198,214,198},{900.25,980.25,940.25},now)
assert(ctx.songRemaining(me,high)==781 and ctx.songRemaining(me,low)==821)
assert(ctx.songCount(dd,'Minuet')==2 and ctx.songTier(me,'Minuet')==5)
assert(ctx.songRemaining(dd,high)==781 and ctx.songRemaining(me,low)==821)
assert(ctx.songSlotsAvailable(me)==0 and ctx.songWillReplace(me).name==high)
assert(not ctx.needsSong(me,mad,desired)) -- would evict V
clarion=true
assert(ctx.songSlotsAvailable(me)==1 and ctx.needsSong(me,mad,desired))
clarion=false
now=130
cast(400) -- manual swap
sync({198,199,214},{940,1010,980})
factory.clear()
attach()
assert(ctx.hasSong(me,low) and not ctx.hasSong(me,high))
assert(ctx.songNeedsUpgrade(me,'best:Minuet'))
assert(ctx.songWillReplace(me).name==low)
assert(ctx.executeLua(bard.select_party_song,desired,1) and ctx.selected==high)
assert(ctx.songTier(dd,'Minuet')==4 and ctx.songWillReplace(dd).confidence=='inferred')
assert(not ctx.needsSong(dd,high,desired))
bard.tracking.upgrade_tiers=false
assert(not ctx.needsSong(me,high,desired))
bard.tracking.upgrade_tiers=true
now=140
cast(398)
sync({198,199,214},{1030,1010,980})
songs.sync(1,{199,198,214},{1010.25,1030.25,980.25},now)
for _, name in ipairs(desired) do
    assert(ctx.hasSong(me,name) and ctx.songRemaining(me,name)==ctx.songRemaining(dd,name))
end
-- A snapshot without usable timers still confirms all three families.
songs.sync(1,{214,199,198},{},now)
assert(ctx.hasSong(me,mad) and ctx.hasSong(me,high) and ctx.hasSong(me,march))
for _, song in ipairs(ctx.activeSongs(me)) do
    assert(song.caster==me.id and song.confidence=='observed' and not song.estimated)
end
assert(ctx.executeLua(bard.party_songs_ready,desired))
assert(ctx.songTier(me,'Minuet')==5 and ctx.songTier(dd,'Minuet')==5)
now=967
assert(ctx.needsSong(me,march,desired))
cast(420)
sync({198,199,214},{1030,1010,1800})
assert(ctx.songRemaining(me,march)==833 and not ctx.needsSong(me,march,desired))
cast(386,{dd})
songs.sync(2,{196,198,214},nil,now)
assert(ctx.hasSong(dd,'Ballad') and not ctx.hasSong(me,'Ballad'))
assert(#songs.lines(party)==2)
songs.sync(2,{},nil,now)
assert(ctx.songCount(dd)==0)
songs.reset()
cast(398)
sync({198},{1900})
assert(not ctx.needsSong(me,high,{high,low}) and ctx.needsSong(me,low,{high,low}))
cast(397)
sync({198,198},{1900,1950})
songs.sync(2,{198},nil,now)
assert(ctx.hasSong(dd,'Minuet') and not ctx.songTier(dd,'Minuet'))
assert(not ctx.needsSong(dd,high,desired))
songs.sync(1,{198},{2200},now)
assert(ctx.hasSong(me,'Minuet') and not ctx.songTier(me,'Minuet'))
songs.reset()
cast(398)
sync({198},{1900})
cast(397)
sync({198,198},{1900,1902})
songs.sync(1,{198},{1901},now)
assert(ctx.hasSong(me,'Minuet') and not ctx.songTier(me,'Minuet'))
songs.reset()
cast(398)
sync({198},{1900})
songs.sync(1,{198},{2200},now)
assert(ctx.hasSong(me,'Minuet') and not ctx.songTier(me,'Minuet'))
songs.reset()
songs.sync(1,{214,198,198},{1100,1300,1200},now)
assert(not ctx.needsSong(me,mad,desired))
bard.tracking.allow_uncertain_overwrites=true
assert(ctx.needsSong(me,mad,desired))
bard.tracking.allow_uncertain_overwrites=false
songs.reset()
cast(397,{me},4)
sync({198},{1500})
bard.max_songs=1
assert(not ctx.needsSong(me,high,{high}))
bard.tracking.respect_existing_songs=false
assert(ctx.needsSong(me,high,{high}))
songs.reset()
-- Exercise packet offsets and 60Hz conversion without Windower string extensions.
local function packet(values)
    return setmetatable({},{__len=function() return 200 end,
        __index={byte=function() return 9 end,unpack=function(_,_,pos) return values[pos] or 255 end}})
end
local data=packet({[65]=1000,[61]=0})
for i=1,200 do data[i]=0 end
songs.packet(0x037,data,me,now)
cast(420,{me})
data=packet({[9]=214,[73]=1900*60})
for i=1,200 do data[i]=0 end
songs.packet(0x063,data,me,now)
assert(ctx.songRemaining(me,march)==900)
local panel={}
windower={ffxi={get_party=function() return party end}}
require('./lib/ux/panel-context').attach(panel)
local config=require('./lib/ux/status-config')
local sets=config.defaults.tracking.sets
local rows=config.expandTracking(sets.bard_songs,sets)
assert(#rows==#sets.compact+1 and rows[1].name=='Summary')
local row=rows[#rows]
assert(row.name=='Party songs')
local lines=factory.execute(row.expression,panel)
local partyColor=require('./lib/ux/theme').colors.target_player
assert(lines[1]:find(panel.color_text('Gavilar',unpack(partyColor)),1,true)==1)
assert(lines[1]:find(march,1,true))
assert(lines[2]:find(panel.color_text('Ladrian',unpack(partyColor)),1,true)==1)
local realTime=now
cast(420)
songs.sync(1,{214},{realTime+82},now)
songs.sync(2,{214},nil,now)
local originalTime=os.time
os.time=function() return realTime end
lines=factory.execute(row.expression,panel)
local coloredMarch=panel.color_element({name=march,element=4})
assert(lines[1]:find(coloredMarch..' '..panel.color_number('82s'),1,true))
assert(lines[2]:find(coloredMarch..' '..panel.color_number('~82s'),1,true))
assert(songs.lines(party)[2]=='Ladrian  Victory March ~82s')
songs.sync(2,{198},nil,realTime)
os.time=function() return realTime+67 end
lines=factory.execute(row.expression,panel)
os.time=originalTime
assert(lines[1]:find(panel.color_red(march)..' '..panel.color_number('15s'),1,true))
assert(lines[2]:find(panel.color_yellow('Minuet ?'),1,true))
songs.reset()
local instrument=22249
gear={get_items=function(bag,index)
    if bag=='equipment' then return {range_bag=8,range=21} end
    assert(bag==8 and index==21)
    return {id=instrument}
end}
local etude='Sage Etude'
cast(435,{dd})
songs.sync(2,{215},nil,now)
assert(ctx.songRemaining(dd,etude)==900 and ctx.activeSongs(dd)[1].display_only)
os.time=function() return now end
lines=songs.lines(party)
os.time=originalTime
assert(lines[2]:find('Sage Etude ~900s',1,true))
now=now+890
assert(not ctx.needsSong(dd,etude,{etude}) and not ctx.songWillReplace(dd))
now=now+12
assert(ctx.hasSong(dd,etude) and not ctx.songRemaining(dd,etude))
cast(435,{dd},4)
assert(not ctx.songRemaining(dd,etude)) -- another Bard cannot inherit our instrument
songs.reset()
instrument=123
me.buffs={}
cast(420)
sync({214},{now+300})
cast(435,{dd})
assert(ctx.songRemaining(dd,etude)==300)
me.buffs={348}
cast(435,{dd})
assert(not ctx.songRemaining(dd,etude))
me.buffs={}
instrument=456
cast(435,{dd})
assert(not ctx.songRemaining(dd,etude))
instrument=123
cast(435)
sync({215},{now+315})
assert(ctx.songRemaining(dd,etude)==315 and not ctx.activeSongs(dd)[1].display_only)
cast(435,{dd})
assert(ctx.songRemaining(dd,etude)==315)
now=now+1801
cast(435,{dd})
assert(not ctx.songRemaining(dd,etude))
print('PASS: Miracle Cheer, targeted timers, instrument and buff isolation, measured overrides and stale samples')
songs.reset()
instrument=22249
me.buffs={}
bard.max_songs=3
bard.tracking.respect_existing_songs=true
local ballad="Mage's Ballad III"
local mage={targets={'mages'},songs={ballad}}
local nuker={targets={'nukers'},songs={etude}}
bard.pianissimo={mage,nuker,{targets={'mages'},songs={ballad}}}
ctx.partyMatches=function(targets,p) return p[targets[1]] end
dd.mages,dd.nukers=true,true
local whm={id=3,mages=true}
local other={id=4,is_participant=true}
local function assigned(p) return ctx.executeLua(bard.pianissimo_songs,p) end
assert(table.concat(assigned(dd),',')==ballad..','..etude)
assert(table.concat(assigned(whm),',')==ballad and not assigned(other))
bard.max_songs=1
assert(not ctx.executeLua(bard.select_pianissimo,{dd},nuker,etude))
clarion=true
assert(ctx.executeLua(bard.select_pianissimo,{whm,dd},nuker,etude) and ctx.member==dd)
clarion=false
bard.max_songs=3
local function sharedSet()
    songs.reset()
    cast(420)
    sync({214},{now+900})
    now=now+15
    cast(398)
    sync({214,198},{now+885,now+900})
    now=now+15
    cast(400)
    sync({214,198,199},{now+870,now+885,now+900})
    now=now+12
end
local function target(id,status)
    cast(id,{dd})
    songs.sync(2,{198,199,status},nil,now)
    now=now+12
end
sharedSet()
assert(ctx.executeLua(bard.select_pianissimo,{dd},mage,ballad))
target(386,196)
assert(not ctx.songWillReplace(dd)) -- general replacement stays conservative
assert(ctx.executeLua(bard.select_pianissimo,{whm,dd},nuker,etude) and ctx.member==dd)
assert(not ctx.executeLua(bard.select_pianissimo_fill,desired,1,{dd,other}))
cast(435,{dd})
songs.sync(2,{199,196,215},nil,now)
assert(not ctx.executeLua(bard.select_pianissimo,{dd},mage,ballad))
assert(not ctx.executeLua(bard.select_pianissimo,{dd},nuker,etude))
assert(ctx.executeLua(bard.select_pianissimo_fill,desired,1,{dd,other}) and ctx.member==other)
sharedSet()
target(435,215)
assert(ctx.executeLua(bard.select_pianissimo,{dd},mage,ballad))
assert(not ctx.needsSong(dd,ballad,{high,etude,ballad},'pianissimo')) -- oldest is wanted
sharedSet()
me.buffs={348}
target(386,196)
assert(not ctx.executeLua(bard.select_pianissimo,{dd},nuker,etude))
print('PASS: overlapping Pianissimo rules, capacity, shared cast order and catch-up')
bard.tracking.enabled=false
ctx.hasEffect=function(member,mode,status)
    assert(member==me and mode=='use-strict' and status==198)
    ctx.effect_count=1
    return true
end
assert(not ctx.needsSong(me,high,{high}))
assert(ctx.needsSong(me,low,{high,low}))
print('PASS: Bard timers, song swaps, upgrades, party uncertainty, Pianissimo and settings reload')
