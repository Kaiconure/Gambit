local Service=require('./lib/blue-magic/service')
local Planner=require('./lib/blue-magic/planner')
local player={id=1,name='Tester',main_job='RUN',main_job_level=99,sub_job='BLU',sub_job_level=49,status=0}
local spells,learned={},{}
local function spell(id,name,cost,level)
    spells[id]={id=id,en=name,type='BlueMagic',blu_points=cost,levels={[16]=level or 1}}
    learned[id]=true
end
spell(547,'Cocoon',1,8)
spell(592,'Blank Gaze',2,38)
spell(575,'Jettatura',4,48)
spell(605,'Geist Wall',3,46)
spell(750,'Mighty Guard',0,99)
spell(600,'High',1,60)
spell(601,'Missing',1)
learned[601]=nil
for i=1,20 do spell(800+i,'Extra '..i,1) end
spell(802,'Extra 2',4)
spell(803,'Extra 3',3)
spell(804,'Extra 4',2)
spell(805,'Extra 5',5)
local slots={[1]=512,[3]=547,[7]=592}
local now,available=0,true
local logs,sent={},{}
local function record(slot,id)
    sent[#sent+1]={slot=slot,id=id}
end
local ffxi={get_player=function()return player end,get_spells=function()return learned end,
    get_sjob_data=function()return {spells=slots} end,
    get_mjob_data=function()error('wrong job data')end,
    set_blue_magic_spell=function(id,slot) record(slot,id) end,
    remove_blue_magic_spell=function(slot) record(slot,512) end}
local service=Service.new({resources={spells=spells},ffxi=ffxi,clock=function()return now end,
    available=function()return available end,report=function(s)logs[#logs+1]=s end})
local api=service.helpers
require('./lib/resx')
globals={blue_magic=service}
windower={ffxi=ffxi}
player.main_job_id,player.sub_job_id=22,16
function hasBuff() return false end
function tableFirst(t,predicate)
    for _,value in pairs(t) do if predicate(value) then return value end end
end
local function canCast(spell)
    return canUseSpell(player,spell,{[spell.id]=0},{[spell.id]=true})
end
local function tick(seconds) now=now+(seconds or 1);service:tick() end
local function confirm()
    local op=sent[#sent]
    slots[op.slot]=op.id
    tick()
end
assert(api.pointsUsed()==3 and api.pointsMax()==30 and api.pointsRemaining()==27)
assert(api.slotsUsed()==2 and api.slotsMax()==14 and api.slotsRemaining()==12)
assert(api.pointCost('coCOOn')==1 and api.pointsRequired({'Blank Gaze','cocoon','COCOON'})==3)
assert(not api.pointsRequired({'bad'}) and not api.pointCost('Mighty Guard'))
assert(api.isSet('Cocoon') and not api.isSet('Jettatura') and api.canSet('Jettatura'))
assert(not api.canSet('High') and not api.canSet('Missing') and not api.canSet('Mighty Guard'))
assert(api.ready() and table.concat(api.active(),',')=='Cocoon,Blank Gaze')
local main={main_job='BLU',main_job_level=99,merits={assimilation=5},job_points={blu={blue_magic_point_bonus=20}}}
assert(Planner.limits(main).pointsMax==80 and Planner.limits(main).slotsMax==20)
main.main_job_level=75
assert(Planner.limits(main).pointsMax==50)
main.main_job_level=70
assert(Planner.limits(main).slotsMax==18 and Planner.limits(main).pointsMax==40)
assert(not Planner.limits({main_job='BLU',main_job_level=99}))
assert(not Planner.snapshot(player,{[1]=9999},spells))
assert(not Planner.snapshot(player,{[1]=547,[2]=547},spells))
assert(not pcall(service.validate,service,{spells='bad'}))
assert(not pcall(service.validate,service,{spells={'ok',false}}))
assert(not service:request(player,{spells={},preserve_existing=false}))
assert(not service:request(player,{disabled=true,spells={'Cocoon'}}))
local invalid={spells={'missing','High','Mighty Guard','unknown'},preserve_existing=false}
local preview=service:plan(service:read(),invalid)
assert(#preview.ops==0 and #preview.skipped==4)
local config={spells={'BLANK GAZE','Blank Gaze','Cocoon','Jettatura','Geist Wall'}}
service:status(true,config)
assert(#sent==0 and not service.pending)
assert(service:request(player,config))
available=false;tick();tick()
available=true;player.status=1;tick();tick()
assert(#sent==0 and not api.ready() and not service:castingBlocked())
assert(canCast(spells[547]))
player.status=0;tick();tick()
assert(#sent==1 and sent[1].id==575 and sent[1].slot==1 and service:castingBlocked())
assert(not pcall(service.export,service,player))
tick(0.1);assert(#sent==1)
player.status=1
confirm()
assert(#sent==1 and not service.pending.sent)
player.status=0;tick()
assert(#sent==2 and sent[2].id==605 and sent[2].slot==2)
confirm()
assert(not service.pending and not api.ready() and slots[3]==547 and slots[7]==592)
assert(not canCast(spells[547]) and canCast({id=1,type='WhiteMagic',levels={[22]=1}}))
service:request(player,config);tick();tick()
assert(#sent==2 and not service.pending)
tick(57);assert(not api.ready())
tick();assert(api.ready())
assert(canCast(spells[547]))
-- No enforcement after completion, including manual changes.
slots[1]=512;tick();assert(#sent==2 and not api.isSet('Jettatura'))
-- Delayed confirmation, retry limit and takeover by another addon.
service:request(player,config);tick();tick();tick(1)
assert(#sent==3)
slots[9]=801;tick()
assert(not service.pending and #sent==3 and logs[#logs]:find('externally'))
service:request(player,config);tick();tick();tick(2);tick(2);tick(2)
assert(#sent==6 and not service.pending and logs[#logs]:find('three attempts'))
service:request(player,config);tick();player.sub_job='WAR';player.sub_job_id=1;tick()
assert(not service.pending and #sent==6 and not api.ready() and not service:export(player))
player.sub_job='BLU';player.sub_job_id=16;service:reset(true)
-- Point budget. Keep the two cheapest extras even if a costly one comes first.
player.sub_job_level=10
slots={802,803,804,512,512,512}
config={spells={'Extra 5','Extra 6'}}
preview=service:plan(service:read(),config)
assert(preview.points==8 and #preview.kept==1 and preview.kept[1]==804)
config.spells={'Extra 5'}
preview=service:plan(service:read(),config)
assert(preview.points==10 and #preview.kept==2 and preview.ops[1].remove==802)
service:request(player,config);tick();tick()
assert(sent[#sent].id==512 and sent[#sent].slot==1)
confirm();assert(sent[#sent].id==805)
confirm();assert(slots[1]==805 and slots[2]==803 and slots[3]==804 and not service.pending)
-- Priority beats membership. Skip a too-expensive candidate and fill the remaining point.
config={spells={'Extra 2','Extra 5','Extra 3','Extra 1'},preserve_existing=false}
preview=service:plan(service:read(),config)
assert(preview.points==10 and preview.slots==3 and preview.skipped[1]:find('point limit'))
assert(preview.ops[#preview.ops].add==801 and #preview.kept==0)
slots={806,807,808,809,810,811}
assert(not api.canSet('Cocoon'))
preview=service:plan(service:read(),{spells={'Cocoon'}})
assert(preview.slots==6 and preview.ops[1].remove==811 and preview.ops[2].add==547)
preview=service:plan(service:read(),{spells={'Extra 6','Extra 7','Extra 8','Extra 9','Extra 10','Extra 11','Cocoon'}})
assert(#preview.ops==0 and preview.skipped[1]:find('slot limit'))
print('PASS: Blue Magic helpers, limits, preservation, exact overrides, retries, cooldown and cancellation')
