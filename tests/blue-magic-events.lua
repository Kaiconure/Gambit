local Events=require('./lib/events/init')
local Service=require('./lib/blue-magic/service')
local json=require('./lib/jsonlua')
local paths=require('./lib/settings-paths')
paths.setLoadedNamespace('child',{'child','parent'})
local now,ready=0,false
local player={name='Tester',id=41,main_job='RUN',main_job_level=99,sub_job='BLU',sub_job_level=49,status=0}
local slots={[1]=512,[4]=547}
local resources={spells={
    [547]={id=547,en='Cocoon',type='BlueMagic',levels={[16]=8},blu_points=1},
    [592]={id=592,en='Blank Gaze',type='BlueMagic',levels={[16]=38},blu_points=2},
    [575]={id=575,en='Jettatura',type='BlueMagic',levels={[16]=48},blu_points=4}}}
local listeners,sent,messages={},{},{}
local function log(text) messages[#messages+1]=text end
local function clock()return now end
local ffxi={
    get_player=function()return player end,get_party=function()return {} end,
    get_sjob_data=function()assert(player.sub_job=='BLU');return {spells=slots} end,
    get_mjob_data=function()assert(player.main_job=='BLU');return {spells=slots} end,
    get_spells=function()return {[547]=true,[592]=true,[575]=true} end,
    set_blue_magic_spell=function(id,slot) sent[#sent+1]=id;slots[slot]=id end,
    remove_blue_magic_spell=function(slot) sent[#sent+1]=-slot;slots[slot]=512 end}
windower={ffxi=ffxi,dir_exists=function()return false end,register_event=function(k,fn)
    listeners[k]=fn;return k
end,unregister_event=function()end}
local blue=Service.new({ffxi=ffxi,resources=resources,clock=clock,report=log})
local child={['array.prepend(spells)']={'Jettatura'}}
local events=Events.new({windower=windower,resources=resources,clock=clock,report=error,
    blueMagic=blue,zoneReady=function()return ready end,
    read=function(path)
        if path=='./settings/namespaces/parent/events/run.vars.json' then
            return {vars={blue_magic={spells={'Cocoon','Blank Gaze'}}}}
        elseif path=='./settings/namespaces/child/events/run.vars.json' then
            return {vars={blue_magic=child}}
        end
    end})
local function tick()now=now+1;listeners.prerender()end
events:reload()
assert(table.concat(events.runtime.config.vars.blue_magic.spells,',')=='Jettatura,Cocoon,Blank Gaze')
tick();tick();assert(#sent==0)
ready=true;tick();tick();tick();tick();tick()
assert(#sent==2 and sent[1]==575 and sent[2]==592 and slots[4]==547 and not blue.pending)
local runtime=events.runtime
child={spells='bad'}
assert(not pcall(events.reload,events) and events.runtime==runtime)
child={spells={'Blank Gaze'},preserve_existing=false}
events:reload();tick()
child={disabled=true}
events:reload();tick();tick()
assert(not blue.pending and #sent==2)
child={spells={'Cocoon'},preserve_existing=false}
events:reload();tick();tick()
assert(sent[3]==-1)
listeners.logout();tick();assert(not blue.pending and #sent==3)
events:destroy()

-- Exercise the same handlers as Windower, capturing only the exported bytes.
local file=assert(io.open('lib/commands.lua'))
local source=file:read('*a');file:close()
local body=assert(source:match("(local function saveEventVariables.-)\nhandlers%['eval'%]"))
local output,errors=nil,{}
local equipment={}
for _,slot in ipairs({'main','sub','range','ammo','head','body','hands','legs','feet','neck','waist',
    'left_ear','right_ear','left_ring','right_ring','back'}) do equipment[slot]=0 end
equipment.main=1
ffxi.get_items=function()return {equipment=equipment}end
local env=setmetatable({handlers={},globals={blue_magic=blue,event_system={runtime=runtime}},
    inventory={find_equipment_in_slot=function()return {name='Test Sword'}end},
    gearExport=require('./lib/equipment/export'),files={new=function()return {exists=function()return false end}end},
    writeMessage=log,writeError=function(text)errors[#errors+1]=text end,
    writeStringToFile=function(path,text)output={path=path,text=text,vars=json.parse(text).vars}end},{__index=_G})
local chunk=assert(loadstring(body));setfenv(chunk,env);chunk()
local handlers=env.handlers
local scheduled
coroutine.schedule=function(fn,delay) assert(delay==0.5 and not scheduled);scheduled=fn end
local function poll()
    local fn=assert(scheduled)
    scheduled=nil
    now=now+0.5
    fn()
end
local function settle() poll();poll();poll();assert(not scheduled) end
blue.cooldown=now+60
slots={[7]=547,[1]=592,[2]=512}
handlers.events({'sg'})
settle()
assert(output.path:find('/run%-') and output.vars.gear['csv(battle, idle)'].main.name=='Test Sword')
assert(table.concat(output.vars.blue_magic.spells,',')=='Blank Gaze,Cocoon')
handlers.blu({'save'})
settle()
assert(not output.vars.gear and table.concat(output.vars.blue_magic.spells,',')=='Blank Gaze,Cocoon')
handlers.blu({'check'});handlers.blu({'status'})
assert(#sent==3 and not blue.pending)
handlers.blu({'apply'});assert(blue.pending)
handlers.events({'sg'});settle();assert(output.vars.blue_magic.spells[1]=='Blank Gaze')
blue:reset()
player.main_job='BLU';player.sub_job='RUN'
output=nil
slots={592}
handlers.events({'save-gear'})
poll();slots[2]=547;poll();poll();slots[3]=575;poll()
assert(not output)
settle()
assert(blue:castingBlocked() and table.concat(output.vars.blue_magic.spells,',')=='Blank Gaze,Cocoon,Jettatura')
assert(messages[#messages]:find('3 Blue Magic spells'))
assert(output.path:find('/blu%-') and output.vars.blue_magic.spells[1]=='Blank Gaze')
slots={512}
handlers.events({'sg'})
settle()
assert(output.text:find('"spells": []',1,true) and #errors==0)
output=nil
handlers.events({'sg'})
player.main_job='PLD'
poll();assert(not output and #errors==1 and not scheduled)
handlers.events({'sg'});assert(output.vars.gear and not output.vars.blue_magic)
handlers.blu({'save'});assert(#errors==2)
print('PASS: namespace layering, readiness, reload and logout, BLU and /BLU exports, commands and gear-only fallback')
