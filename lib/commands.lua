local handlers = {}
handlers['store'] = function(args)
    require('./lib/store').run(args, windower.ffxi, resources, writeMessage, coroutine.schedule)
end
handlers['songs'] = function()
    local songs = require('./lib/bard-songs')
    for _, line in ipairs(songs.lines(windower.ffxi.get_party() or {})) do
        writeMessage(line)
    end
end
local jobInfoRecords = require('./lib/job-info')
local actionErrors = require('./lib/action-errors')
local settingsPaths = require('./lib/settings-paths')
local valueOutput = require('./lib/value-output')
local gearExport = require('./lib/equipment/export')
handlers['profile'] = function(args)
    local option=args[1]
    if option~='on' and option~='off' then
        writeMessage('Usage: //gbt profile on|off (persists across addon reloads)')
        return
    end
    require('./lib/load-profile').configure(option=='on')
    writeMessage('Load profiling '..(option=='on' and 'enabled' or 'disabled')..'.')
end
handlers['regen-item-index'] = function()
    local path=windower.addon_path..'meta/generated-item-name-index.lua'
    local count=require('./lib/item-name-index').write(resources.items,path)
    writeMessage(string.format('Generated item-name index: %d names saved to %s',count,path))
end
handlers['panel'] = function(args)
    local function showHelp()
        writeMessage('Panel commands:')
        writeMessage('  gbt panel show | hide - Show or hide the panel')
        writeMessage('  gbt panel position [<x> <y>] - View or set position')
        writeMessage('  gbt panel anchor [top|bottom left|right] - View or set position anchor')
        writeMessage('  gbt panel x [<x>] | y [<y>] - View or set one coordinate')
        writeMessage('  gbt panel size [<width> <height>] - View or set size')
        writeMessage('  gbt panel width [<width>] - View or set width')
        writeMessage('  gbt panel height [<height>|auto] - View or set height')
        writeMessage('  gbt panel font-size [<size>] - View or set font size (6-30)')
        writeMessage('  gbt panel log [show | hide] - View or change recent output visibility')
        writeMessage('  gbt panel theme [<name> | -list] - View, list, or change background skin')
        writeMessage('  gbt panel tracking [-list | -set <name> | -save <name> [-force]] - View, list, switch, or save tracking sets')
        writeMessage('  gbt panel preview <warning|error|clear> - Preview an indicator in temporary tracking')
        writeMessage('  gbt panel reset-position - Restore default position')
        writeMessage('  gbt panel reset - Restore and save all panel defaults')
        writeMessage('  gbt panel reload - Apply panel settings from main.json')
    end
    local command = (args[1] or ''):lower()
    if command == 'help' or command == '-help' or command == '-h' then showHelp(); return end
    local panel = globals.status_panel
    if not panel then writeMessage('Status panel is unavailable.'); return end
    local ok, err = pcall(function()
        if command == '' then
            writeMessage('Panel: ' .. (panel.options.visible and 'shown' or 'hidden')
                .. '; tracking: ' .. panel.options.tracking.current)
            showHelp()
        elseif command == 'show' or command == 'hide' then
            panel:setVisible(command == 'show')
        elseif command == 'reset-position' then panel:resetPosition()
        elseif command == 'reset' then
            assert(#args==1,'Usage: gbt panel reset')
            panel:reset()
            writeMessage('Panel settings reset to defaults.')
        elseif command == 'anchor' then
            if not args[2] then
                local anchor=panel.options.anchor or {vertical='top',horizontal='left'}
                writeMessage('Panel anchor: '..anchor.vertical..' '..anchor.horizontal)
            else
                local vertical=args[2]:lower()
                local horizontal=args[3] and args[3]:lower()
                assert(#args==3 and (vertical=='top' or vertical=='bottom')
                    and (horizontal=='left' or horizontal=='right'),
                    'Usage: gbt panel anchor <top|bottom> <left|right>')
                panel:setAnchor(vertical,horizontal)
            end
        elseif command == 'position' or command == 'x' or command == 'y' then
            if not args[2] then
                writeMessage('Panel position: ' .. panel.options.x .. ', ' .. panel.options.y)
                return
            end
            local x, y
            if command == 'position' then
                x=tonumber(args[2]); y=tonumber(args[3])
                assert(x and y and #args==3,'Usage: gbt panel position <x> <y>')
            elseif command == 'x' then
                x=tonumber(args[2]); assert(x and #args==2,'Usage: gbt panel x <x>')
            else
                y=tonumber(args[2]); assert(y and #args==2,'Usage: gbt panel y <y>')
            end
            panel:setPosition(x,y)
        elseif command == 'size' or command == 'width' or command == 'height' then
            if not args[2] then
                writeMessage('Panel size: ' .. panel.options.width .. ' x ' .. panel.panel.height
                    .. (panel.options.height == nil and ' (automatic height)' or ''))
                return
            end
            local width, height
            if command == 'size' then
                width=tonumber(args[2]); height=tonumber(args[3])
                assert(width and height and #args==3,'Usage: gbt panel size <width> <height>')
            elseif command == 'width' then
                width=tonumber(args[2])
                assert(width and #args==2,'Usage: gbt panel width <width>')
            else
                height=args[2]:lower()=='auto' and 'auto' or tonumber(args[2])
                assert(height and #args==2,'Usage: gbt panel height <height|auto>')
            end
            panel:setSize(width,height)
        elseif command == 'font-size' or command == 'fontsize' then
            assert(#args<=2,'Usage: gbt panel font-size [<size>]')
            if args[2] then
                local size=tonumber(args[2])
                assert(size,'Usage: gbt panel font-size <size>')
                panel:setFontSize(size)
            else writeMessage('Panel font size: '..tostring(panel.options.font_size)) end
        elseif command == 'reload' then
            panel:configure(loadPanelSettings(),false,false); panel:update()
            writeMessage('Panel settings reloaded.')
        elseif command == 'theme' then
            if args[2] == '-list' then
                local names={}
                for name in pairs(require('./lib/ux/theme').reload()) do names[#names+1]=name end
                table.sort(names)
                writeMessage('Panel themes:')
                for _,name in ipairs(names) do writeMessage('  '..name) end
            elseif args[2] then panel:setTheme(args[2]:lower())
            else writeMessage('Panel theme: ' .. panel.options.theme) end
        elseif command == 'log' then
            local action = (args[2] or ''):lower()
            if action == 'show' or action == 'hide' then
                panel:setLogVisible(action == 'show')
            elseif action == '' then
                writeMessage('Panel recent log: ' .. (panel.options.show_log and 'shown' or 'hidden'))
            else writeMessage('Usage: gbt panel log [show | hide]') end
        elseif command == 'tracking' then
            if args[2] == '-list' then
                local names = {}
                for name in pairs(panel.options.tracking.sets) do names[#names+1]=name end
                table.sort(names)
                writeMessage('Tracking sets (current: ' .. panel.options.tracking.current .. '):')
                for _, name in ipairs(names) do writeMessage('  ' .. name) end
            elseif args[2] == '-set' and args[3] then
                panel:setTracking(args[3])
                writeMessage('Tracking set: ' .. panel.options.tracking.current)
            elseif args[2] == '-save' and args[3] and (#args == 3 or (#args == 4 and args[4] == '-force')) then
                panel:saveTracking(args[3], args[4] == '-force')
                writeMessage('Saved tracking set: ' .. panel.options.tracking.current)
            elseif not args[2] then writeMessage('Tracking set: ' .. panel.options.tracking.current)
            else writeMessage('Usage: gbt panel tracking [-list | -set <name> | -save <name> [-force]]') end
        elseif command == 'preview' then
            local indicator=(args[2] or ''):lower()
            if indicator=='clear' then
                panel:setTemporaryTracking(nil)
                writeMessage('Panel indicator preview cleared.')
            elseif indicator=='warning' or indicator=='error' then
                local labels={warning='Do not destroy archaic gears!',error='Example critical error'}
                panel:setTemporaryTracking({{
                    id='indicator_preview',
                    name='Indicator Preview',
                    checklist={{
                        id=indicator,
                        text=labels[indicator],
                        icon='general/indicators/'..indicator..'.png'
                    }}
                }})
                writeMessage('Previewing the '..indicator..' indicator.')
            else
                writeMessage('Usage: gbt panel preview <warning|error|clear>')
            end
        else showHelp() end
    end)
    if not ok then writeError('Panel: ' .. tostring(err)) end
end

handlers['waypoint'] = function(args)
    local usage='Usage: gbt waypoint [-name <name>] [-t | -n <mob-name> | -pos <x,y>] '..
        '[-d] [-range <near,mid,far>] | -clear'
    local panel=globals.status_panel
    if not panel then writeError('Waypoint: status panel is unavailable.'); return end
    local ok,message=pcall(function()
        if #args==1 and (args[1]:lower()=='-clear' or args[1]:lower()=='clear') then
            panel:setWaypoint(nil)
            writeMessage('Waypoint override cleared.')
            return
        end
        local options={}
        local flags={['-t']=true,['-d']=true,['-name']=true,['-n']=true,['-pos']=true,['-range']=true,
            ['-clear']=true}
        local index=1
        while index<=#args do
            local option=args[index]:lower()
            if option=='-t' then
                assert(not options.target,usage); options.target=true; index=index+1
            elseif option=='-d' then
                assert(not options.dynamic,usage); options.dynamic=true; index=index+1
            elseif option=='-name' or option=='-n' or option=='-pos' or option=='-range' then
                local value=args[index+1]
                assert(value and not flags[value:lower()],usage)
                local field=option=='-name' and 'name' or option=='-n' and 'mobName'
                    or option=='-pos' and 'position' or 'range'
                assert(options[field]==nil,usage)
                options[field]=value; index=index+2
            else error(usage,0) end
        end
        local sources=(options.target and 1 or 0)+(options.mobName and 1 or 0)+(options.position and 1 or 0)
        assert(sources<=1,'Waypoint: choose only one of -t, -n, or -pos.')
        assert(not options.dynamic or options.target or options.mobName,'Waypoint: -d requires -t or -n.')
        local function pair(value,label)
            local first,second=value:match('^%s*([^,]+),([^,]+)%s*$')
            assert(first and second and not second:find(',',1,true),'Waypoint: invalid '..label..' value: '..value)
            first,second=tonumber(first),tonumber(second)
            assert(first and second,'Waypoint: invalid '..label..' value: '..value)
            return first,second
        end
        local near,mid,far
        do
            local range=options.range or '10,30,50'
            local a,b,c=range:match('^%s*([^,]+),([^,]+),([^,]+)%s*$')
            assert(a and b and c and not c:find(',',1,true),'Waypoint: -range requires near,mid,far.')
            near,mid,far=tonumber(a),tonumber(b),tonumber(c)
            assert(near and mid and far and near>=0 and mid>near and far>=mid,
                'Waypoint: range must satisfy 0 <= near < mid <= far.')
        end
        local info=windower.ffxi.get_info()
        assert(info and type(info.zone)=='number' and info.zone>0,'Waypoint: current zone is unavailable.')
        local config={name=options.name,zone=info.zone,near=near,mid=mid,far=far,show_distance=true}
        local mob
        if options.target then
            mob=windower.ffxi.get_mob_by_target('t')
            assert(mob and type(mob.x)=='number' and type(mob.y)=='number',
                'Waypoint: no valid current target is available.')
        elseif options.mobName then
            local context=actionStateManager and actionStateManager:getContext()
            assert(context and context.findByName,'Waypoint: no action context is available for name lookup.')
            local found=context.findByName(options.mobName)
            mob=found and (found.mob or found)
            assert(mob and type(mob.x)=='number' and type(mob.y)=='number',
                'Waypoint: mob not found: '..options.mobName)
        end
        if mob then
            config.name=config.name or mob.name or options.mobName or 'Waypoint'
            if options.dynamic then
                assert(type(mob.id)=='number' and mob.id>0,'Waypoint: selected mob has no valid entity ID.')
                config.mob_id=mob.id
            else config.x,config.y=mob.x,mob.y end
        elseif options.position then
            config.x,config.y=pair(options.position,'-pos')
            config.name=config.name or 'Waypoint'
        else
            local me=windower.ffxi.get_mob_by_target('me')
            assert(me and type(me.x)=='number' and type(me.y)=='number',
                'Waypoint: player position is unavailable.')
            config.x,config.y=me.x,me.y
            config.name=config.name or 'Waypoint'
        end
        panel:setWaypoint(config)
        writeMessage(string.format('Waypoint set: %s (%s; range %.1f,%.1f,%.1f)',config.name,
            config.mob_id and ('mob ID '..config.mob_id) or string.format('%.1f,%.1f',config.x,config.y),
            near,mid,far))
    end)
    if not ok then writeError(tostring(message)) end
end

handlers['aggrolist'] = function(args)
    if args[1] == 'trace' then
        if args[2] ~= 'on' and args[2] ~= 'off' then
            writeMessage('Usage: gbt aggrolist trace on|off')
            return
        end
        require('./lib/party-aggro').setPanelTrace(args[2] == 'on')
        writeMessage('Aggro panel tracing '..args[2]..'.')
        return
    end
    local ffxi=windower.ffxi
    local player, party=ffxi.get_player(),ffxi.get_party()
    if not player or not party then
        writeMessage('Aggro list unavailable while the party roster is loading.')
        return
    end
    partyInfo:refresh(player,party,true)
    local aggro=require('./lib/party-aggro')
    local shared=partyInfo.isSharedClaimScenario(globals.currentZone,player)
    local entries=aggro.list(ffxi,partyInfo,os.time(),true,nil,true,shared)
    if #entries==0 then
        writeMessage('No mobs currently qualify as party aggro.')
        return
    end
    writeMessage('Party aggro (' .. text_number(tostring(#entries)) .. ')')
    for _, entry in ipairs(entries) do
        local id=entry.related_id
        local member=partyInfo:isMember(id)
        local related=id and ffxi.get_mob_by_id(id)
        local name=(related and related.name) or (type(member)=='table' and member.name)
            or (id==player.id and player.name)
        local relatedText=id and text_number(tostring(id))
        if name then
            if member or id==player.id or isMobPlayer(related) or related.spawn_type==SPAWN_TYPE_TRUST then
                relatedText=text_player(name)
            elseif related.spawn_type==SPAWN_TYPE_MOB then
                relatedText=text_mob(name)
            else
                relatedText=text_npc(name)
            end
        end
        local distance=entry.distance and (' at %s yalms'):format(text_number(('%.1f'):format(entry.distance))) or ''
        local expiry=entry.remaining and (' (%s left)'):format(text_number(tostring(entry.remaining..'s'))) or ''
        local status=entry.status == STATUS_ENGAGED and 'engaged'
            or entry.status == STATUS_IDLE and 'idle' or 'not visible'
        local observed = ''
        if entry.observed_age then
            local kinds = {[1]='melee', [2]='ranged', [4]='spell', [11]='ability'}
            local origin = entry.observer_name and ('reported by %s'):format(entry.observer_name)
                or ('local %s'):format(kinds[entry.observed_category] or 'action')
            local message = entry.observed_message and (' msg %s'):format(entry.observed_message) or ''
            observed = (' | action %ds ago (%s%s)'):format(entry.observed_age,origin,message)
        end
        writeMessage(('- %s [%s]%s | %s | %s%s%s%s'):format(
            text_mob(entry.name or 'Unknown mob'),text_number(tostring(entry.id)),distance,status,entry.source,
            relatedText and (': '..relatedText) or '',expiry,observed))
    end
end

handlers['moblist'] = function(args)
    local usage='Usage: gbt moblist [-f <name-prefix>] [-d <range>] [-t <npc|mob|player|all|spawn-type>]'
    local ok,message=pcall(function()
        local prefix=nil
        local maxDistance=50
        local typeFilter='all'
        local seen={}
        local index=1
        while index<=#args do
            local option=tostring(args[index]):lower()
            local value=args[index+1]
            assert(not seen[option],usage)
            seen[option]=true
            if option=='-f' then
                assert(value,usage)
                prefix=tostring(value):lower()
                index=index+2
            elseif option=='-d' then
                assert(value,usage)
                maxDistance=tonumber(value)
                assert(maxDistance and maxDistance>=0,usage)
                index=index+2
            elseif option=='-t' then
                assert(value,usage)
                local named=tostring(value):lower()
                local numeric=tonumber(value)
                if numeric then
                    assert(numeric>=0 and numeric==math.floor(numeric),usage)
                    typeFilter=numeric
                else
                    assert(named=='npc' or named=='mob' or named=='player' or named=='all',usage)
                    typeFilter=named
                end
                index=index+2
            else error(usage,0) end
        end

        local me=windower.ffxi.get_mob_by_target('me')
        assert(me and type(me.x)=='number' and type(me.y)=='number',
            'Mob list: player position is unavailable.')
        local mobs=windower.ffxi.get_mob_array()
        assert(type(mobs)=='table','Mob list: entity list is unavailable.')

        local compass={'N','NNE','NE','ENE','E','ESE','SE','SSE',
            'S','SSW','SW','WSW','W','WNW','NW','NNW'}
        local function classify(mob)
            if mob.spawn_type==SPAWN_TYPE_MOB then return 'mob' end
            if mob.spawn_type==SPAWN_TYPE_PLAYER or mob.spawn_type==SPAWN_TYPE_PLAYER2 then return 'player' end
            if mob.is_npc then return 'npc' end
            return 'spawn '..tostring(mob.spawn_type or '?')
        end
        local function matchesType(mob,kind)
            if typeFilter=='all' then return true end
            if type(typeFilter)=='number' then return mob.spawn_type==typeFilter end
            return kind==typeFilter
        end
        local function direction(dx,dy,distance)
            if distance==0 then return '--' end
            -- Windower mob coordinates increase eastward on X and northward on Y.
            local angle=math.atan2(dx,dy)
            if angle<0 then angle=angle+2*math.pi end
            local slice=math.floor(angle/(2*math.pi)*16+0.5)%16+1
            return compass[slice]
        end

        local matches={}
        for _,mob in pairs(mobs) do
            if type(mob)=='table' and mob.valid_target and type(mob.x)=='number' and type(mob.y)=='number' then
                local name=tostring(mob.name or '')
                local kind=classify(mob)
                local dx,dy=mob.x-me.x,mob.y-me.y
                local distance=math.sqrt(dx*dx+dy*dy)
                if distance<=maxDistance and matchesType(mob,kind)
                    and (not prefix or name:lower():sub(1,#prefix)==prefix) then
                    matches[#matches+1]={mob=mob,name=name,kind=kind,distance=distance,
                        direction=direction(dx,dy,distance)}
                end
            end
        end
        table.sort(matches,function(left,right)
            if left.distance~=right.distance then return left.distance<right.distance end
            local leftName,rightName=left.name:lower(),right.name:lower()
            if leftName~=rightName then return leftName<rightName end
            return (left.mob.id or 0)<(right.mob.id or 0)
        end)

        writeMessage(string.format('Mob list: %s match%s within %s yalms.',text_number(tostring(#matches)),
            #matches==1 and '' or 'es',text_number(string.format('%.1f',maxDistance))))
        for _,entry in ipairs(matches) do
            local nameText=entry.kind=='mob' and text_mob(entry.name)
                or entry.kind=='player' and text_player(entry.name)
                or text_npc(entry.name)
            writeMessage(string.format('- %s (%s): %s %s (%s%s%s)',
                nameText,entry.kind,text_number(string.format('%.1fy',entry.distance)),
                text_direction(entry.direction),text_number(tostring(tonumber(entry.mob.id) or 0)),
                CHAR_BULLET,text_number(string.format('%03X',tonumber(entry.mob.index) or 0))))
        end
    end)
    if not ok then writeError(tostring(message)) end
end

handlers['slots'] = function(args)
    local actionType = getArgValue(args, '-t')
    if hasArg(args, '-t') and (not actionType or actionType:sub(1,1) == '-') then
        writeMessage('Usage: gbt slots [-t <action-type>]')
        return
    end
    actionType = actionType and actionType:lower()
    local available = settings and settings.actions and settings.actions._availableSlots
    if not available then
        writeMessage('Slot information is unavailable; reload the gambit configuration.')
        return
    end
    local names = {}
    for name in pairs(available) do names[#names+1] = name end
    table.sort(names)
    if #names == 0 then
        writeMessage('No contribution slots are available.')
        return
    end
    local grouped, sections = {}, {}
    for _, name in ipairs(names) do
        for section in pairs(available[name]) do
            if not actionType or section:lower() == actionType then
                if not grouped[section] then
                    grouped[section] = {}
                    sections[#sections+1] = section
                end
                grouped[section][#grouped[section]+1] = name
            end
        end
    end
    if #sections == 0 then
        writeMessage('No contribution slots are available for action type ' .. text_action_type(actionType) .. '.')
        return
    end
    writeMessage('Available contribution slots:')
    table.sort(sections)
    for _, section in ipairs(sections) do
        table.sort(grouped[section], function(a, b)
            local ap, bp = available[a][section], available[b][section]
            ap = type(ap) == 'number' and ap or math.huge
            bp = type(bp) == 'number' and bp or math.huge
            if ap == bp then return a < b end
            return ap < bp
        end)
        writeMessage('  ' .. text_action_type(section) .. ':')
        for _, name in ipairs(grouped[section]) do writeMessage('    ' .. text_action_value(name)) end
    end
end

local function equipmentCommand(args)
    if #args==2 and args[1]:lower()=='check' then
        local slot=args[2]:lower()
        local id=inventory.get_slot_id_by_name(slot)
        if not id then writeMessage('Unknown equipment slot: '..slot); return end
        local manager=globals.equipment_manager
        local runtime=globals.event_system and globals.event_system.runtime
        local items=windower.ffxi.get_items()
        if not manager or not runtime or not items or not items.equipment then
            writeMessage('Equipment or event data unavailable.'); return
        end
        local field=inventory.get_slot_field_by_id(id)
        local index=items.equipment[field]
        local live=inventory.get_item_from_bag(items,items.equipment[field..'_bag'] or 0,index)
        local projected=inventory.find_equipment_in_slot(slot,items)
        writeMessage(('%s: live=%s, planned=%s, batches=%d, locked=%s, encumbered=%s'):format(
            slot,live and live.name or (index==0 and 'empty' or 'unknown'),
            projected and projected.name or 'empty/unknown',#manager.queue.batches,
            tostring(manager.locks.slots[id]~=nil),tostring(manager.encumbered==true)))
        local gear=runtime:eventVariables().gear or {}
        for _,category in ipairs({'idle','battle'}) do
            local spec=gear[category] and gear[category][slot]
            local name=type(spec)=='table' and spec.name or spec
            if type(name)=='string' then
                local found=inventory.find_item(name,{equippable=true},items)
                local swaps=inventory.equip_many({[slot]=spec},items,true)
                writeMessage(('%s %s: %s, location=%s, proposed swaps=%d'):format(
                    category,slot,name,found and (found.bagName..'/'..found.localId) or 'unavailable',swaps))
            else
                writeMessage(category..' '..slot..(spec and ': complex gear specification' or ': unset'))
            end
        end
        return
    end
    if #args~=1 or args[1]:lower()~='resync' then
        writeMessage('Usage: gbt equipment resync | check <slot> | -slot <slot> [-v]')
        return
    end
    local manager=globals.equipment_manager
    if not manager then writeMessage('Equipment manager is unavailable.'); return end
    local ok,err=pcall(manager.resync,manager)
    if not ok then writeError('Could not resync equipment: '..tostring(err))
    else writeMessage('Equipment state resynced; pending equipment requests cleared.') end
end

local function saveEventVariables(spellsOnly)
    local player=windower.ffxi.get_player()
    assert(player and player.name and player.main_job,'Log in before exporting variables')
    local manager=globals.equipment_manager
    assert(not manager or manager:isReady(),'Wait for equipment readiness before exporting')
    local blue=globals.blue_magic
    local includeSpells=blue and (player.main_job=='BLU' or player.sub_job=='BLU')
    assert(not spellsOnly or includeSpells,'BLU must be your main job or support job')
    local gear
    if not spellsOnly then
        assert(not manager or #manager.queue.batches==0,'Wait for pending equipment swaps before exporting')
        gear=gearExport.capture(inventory,windower.ffxi.get_items())
    end
    local directory=require('./lib/settings-paths').globalPlayerRoot(player.name)..'/data'
    local base=directory..'/'..player.main_job:lower()..'-'..os.date('%Y%m%d-%H%M%S')
    local function save(spells)
        local path=base..'.vars.json'
        local suffix=1
        while files.new(path):exists() do path=base..'-'..suffix..'.vars.json'; suffix=suffix+1 end
        writeStringToFile(path,gearExport.variables(gear,spells))
        local count=spells and (' (%d Blue Magic spells)'):format(#spells) or ''
        writeMessage((spellsOnly and 'Blue Magic' or 'Event')..' variables saved'..count..': '..path)
    end
    if not includeSpells then return save() end
    blue:exportSettled(player,save,function(err) writeError('Could not save variables: '..tostring(err)) end)
end

handlers['blu'] = function(args)
    local command=(args[1] or 'status'):lower()
    local service=globals.blue_magic
    if not service then writeMessage('Blue Magic service unavailable.'); return end
    local ok,err=pcall(function()
        local runtime=globals.event_system and globals.event_system.runtime
        local config=runtime and runtime.config.vars.blue_magic
        if #args>1 then command='' end
        if command=='save' then
            saveEventVariables(true)
        elseif command=='status' or command=='check' then
            service:status(command=='check',config)
        elseif command=='apply' then
            local _,message=service:request(windower.ffxi.get_player(),config)
            writeMessage(message)
        else
            writeMessage('Usage: gbt blu [status|check|apply|save]')
        end
    end)
    if not ok then writeError('[BLU] '..tostring(err)) end
end

handlers['events'] = function(args)
    local command=(args[1] or 'status'):lower()
    if command=='save-gear' or command=='sg' then
        if #args~=1 then writeMessage('Usage: gbt events save-gear (alias: sg)'); return end
        local ok,result=pcall(saveEventVariables,false)
        if not ok then writeError('Could not save event variables: '..tostring(result)) end
        return
    end
    if command=='trace' or command=='verify' or command=='discover' then
        local service=globals.event_system
        if not service then writeMessage('Event system is unavailable.'); return end
        if #args~=2 or (args[2]~='start' and args[2]~='stop') then
            writeMessage('Usage: gbt events '..command..' [start|stop]'); return
        end
        local method=command=='trace' and service.weaponSkillTrace or command=='discover' and service.discovery or service.verification
        local ok,message=pcall(method,service,args[2])
        if ok then writeMessage(message) else writeError('Event '..command..': '..tostring(message)) end
        return
    end
    if command=='r' then command='reload' elseif command=='s' then command='status' end
    local outputProcessed=false
    local entryName
    local reloadCurrent=false
    local valid=command=='reload' or command=='status'
    local index=2
    while index<=#args do
        local flag=args[index]:lower()
        if command=='reload' and (flag=='-v' or flag=='-verbose') then outputProcessed=true
        elseif command=='reload' and (flag=='-r' or flag=='-reload') then reloadCurrent=true
        elseif command=='reload' and (flag=='-e' or flag=='-events') and not entryName then
            index=index+1; entryName=args[index]
            if not entryName or entryName:sub(1,1)=='-' then valid=false end
        else valid=false end
        index=index+1
    end
    if not valid or (reloadCurrent and entryName) then
        writeMessage('Usage: gbt events [status|s | reload|r [-e <file>|-r] [-verbose|-v]]')
        return
    end
    local service=globals.event_system
    if not service then writeMessage('Event system is unavailable.'); return end
    if command=='status' then
        local active=service.runtime and service.runtime.config.path
        writeMessage(active and ('Active event file: '..text_file(active)) or 'No active event file.')
        for _,path in ipairs(service.runtime and service.runtime.config.files or {}) do
            if path~=active then writeMessage('Event import: '..text_file(path)) end
        end
        for _,path in ipairs(service.runtime and service.runtime.config.vars_files or {}) do
            writeMessage('Event variables: '..text_file(path))
        end
        return
    end
    if reloadCurrent then
        local active=service.runtime and service.runtime.config.path
        entryName=service.selectedFile or (active and active:gsub('\\','/'):match('([^/]+)%.json$'))
    end
    local ok,result=pcall(service.reload,service,outputProcessed,entryName)
    if not ok then writeError('Could not reload event rules: '..tostring(result))
    elseif not result then writeMessage('No character is logged in; event rules cleared.')
    else writeMessage('Event rules reloaded.') end
end

handlers['eval'] = function(args)
    args = args or {}
    local silent = (args[1] or ''):lower() == '-silent'
    local code = table.concat(args, ' ', silent and 2 or 1)
    if not code:match('%S') then
        writeMessage('Usage: gbt eval [-silent] <Lua expression or script>')
        return
    end
    local created, context = pcall(ActionContext.createTemporary, 'gbt eval')
    if not created then
        writeMessage('Cannot create eval context: ' .. tostring(context))
        return
    end
    if not context or type(context.execute) ~= 'function' then
        writeMessage('Cannot evaluate Lua: no action context is available yet.')
        return
    end
    local action = context.action
    local ok, value = actionErrors.evaluate(action, context, function()
        return context.execute(code)
    end, 'eval', code)
    if ok and not silent then
        valueOutput.write('result', value, 'Eval')
    end
end

-------------------------------------------------------------------------------
-- Explicit namespace selection is remembered in the base character settings.
handlers['namespace'] = function(args)
    if #args == 0 then
        local name = settingsPaths.getLoadedNamespace()
        writeMessage('Current namespace: ' .. text_green(name or '(global)'))
        return
    end

    local option = (args[1] or ''):lower()
    if option == '-list' and #args == 1 then
        local names, abstract, bundled, aliases = settingsPaths.listNamespaces()
        if #names == 0 then
            writeMessage('No namespaces with a .nsconfig file found.')
        else
            writeMessage('Available namespaces:')
            for _, name in ipairs(names) do
                local label = name .. (bundled and bundled[name] and ' (bundled)' or '')
                local target = aliases and aliases[name]
                if target then
                    writeMessage('  ' .. text_yellow(name, Colors.default) .. ' ' .. CHAR_RIGHT_ARROW .. ' ' .. text_namespace(target, Colors.default))
                elseif abstract and abstract[name] then
                    writeMessage('  ' .. text_gray(label .. ' (abstract)', Colors.default))
                else
                    writeMessage('  ' .. text_namespace(label, Colors.default))
                end
            end
        end
        return
    end
    if option == '-v' and #args == 1 then
        reportNamespaceDescriptions()
        return
    end
    local force, parent = false, nil
    local validArgs = option == '-clear' and #args == 1
    if option == '-set' and args[2] then
        validArgs = true
        local index = 3
        while index <= #args do
            local flag = args[index]:lower()
            if flag == '-force' and not force then
                force = true
                index = index + 1
            elseif flag == '-parent' and not parent and args[index + 1] then
                parent = args[index + 1]
                index = index + 2
            else
                validArgs = false
                break
            end
        end
    end
    if not validArgs then
        writeError('Usage: gbt namespace [-list | -v | -set <name|global|gambit> [-force] [-parent <namespace>] | -clear] (alias: ns)')
        return
    end

    local name = option == '-set' and args[2] or nil
    local globalAlias = type(name)=='string' and (name:lower()=='global' or name:lower()=='gambit')
    if globalAlias and (force or parent) then
        writeError('The global namespace aliases cannot be combined with -force or -parent.')
        return
    end
    if globalAlias then name=nil end
    if name then
        local valid, message = settingsPaths.validateNamespace(name)
        if not valid then writeError(message); return end
        local exists = settingsPaths.isNamespaceInitialized(name)
        if not exists and not force then
            writeWarning('Namespace ' .. text_namespace(name, Colors.warning) .. ' is missing its folder or .nsconfig. Use [gbt ns -set ' .. text_namespace(name, Colors.warning) .. ' -force] to initialize it.')
            return
        elseif exists and force then
            writeWarning('Namespace ' .. text_namespace(name, Colors.warning) .. ' already exists. Continuing with load...')
        end
    end
    local previousNamespace = settingsPaths.getNamespace()
    local success, message = settingsPaths.setNamespace(name)
    if not success then
        writeError(message)
        return
    end

    if name and (force or parent) then
        local player = windower.ffxi.get_player()
        success, message = settingsPaths.ensureNamespaceFolders(player and player.name, name, parent)
        if not success then
            settingsPaths.setNamespace(previousNamespace)
            writeError(message)
            return
        end
    end

    -- Match a normal full settings reload: select actions for the current job.
    local loaded, err = pcall(reloadSettings)
    if not loaded then
        settingsPaths.setNamespace(previousNamespace)
        writeError('Could not switch namespace: ' .. tostring(err))
        return
    end
    local saved, saveError = pcall(saveDefaultNamespace, name)
    if not saved then
        writeError('Namespace changed for this session, but could not be remembered: ' .. tostring(saveError))
    end
end
handlers['ns'] = handlers['namespace']

-------------------------------------------------------------------------------
-- show
handlers['show'] = function (args)
    writeMessage('All scalar settings: ')
    for name, value in pairs(settings) do
        local message = makeDisplayValue(name, value, true)
        if message then
            writeMessage(message)
        end
    end
end

-------------------------------------------------------------------------------
-- strategy
handlers['strategy'] = function (args)
    local strategy = (args[1] or ''):lower()

    if strategy == '' then
        writeMessage('Current strategy: ' .. text_green(settings.strategy))
        return
    end
    if TargetStrategy[strategy] == nil then
        writeMessage('Err: Invalid target strategy: ' .. strategy)
        return
    end

    settings.strategy = strategy
    saveSettings()

    writeMessage('Target strategy has been set to: ' .. text_green(strategy))
end
handlers['strat'] = handlers['strategy']

handlers['status'] = function(args)
    writeMessage(text_gray('Gambit status:'))
    handlers['namespace']({})
    writeMessage('  Current gambit is %s':format(settings and settings.actionInfo and text_green(settings.actionInfo.name) or text_red('n/a')))
    writeMessage('  Automation is %s':format(globals.enabled and text_green('enabled') or text_red('disabled')))
    writeMessage('  Targeting strategy is %s':format(text_green(settings.strategy)))
    
end

-------------------------------------------------------------------------------
-- disable
handlers['disable'] = function (args)
    local quiet = arrayIndexOfStrI(args, '-quiet')

    if globals.enabled then
        globals.enabled = false

        -- Clear the mob after we disable
        resetCurrentMob(nil, true)

        writeMessage('  Status: Automation has been %s.':format(text_red('disabled')))
    else
        -- Quiet mode means we won't message when there's no actual status change
        if not quiet then
            writeMessage('  Status: Automation is %s.':format(text_red('disabled')))
        end
    end

    require('./lib/reactions').clear('automation disabled')
    smartMove:stop()
end

-------------------------------------------------------------------------------
-- enable
handlers['enable'] = function (args)
    local quiet = arrayIndexOfStrI(args, '-quiet')
    local changed = false

    if not globals.enabled then
        -- Clear the mob before we enable
        resetCurrentMob(nil, true)
        actionStateManager:resetActionTime()

        globals.enabled = true
        changed = true
        writeMessage('  Status: Automation has been %s with the %s strategy!':format(
            text_green('enabled'),
            text_action(settings.strategy)
        ))
    else
        -- Quiet mode means we won't message when there's no actual status change
        if not quiet then
            writeMessage('  Status: Automation is %s with the [%s] strategy.':format(
                text_green('enabled'),
                text_action(settings.strategy)
            ))
        end
    end

    -- Display the action state
    if not quiet or changed then
        sendSelfCommand('actions')
    end

    smartMove:cancelJob()
end

handlers['varget'] = function(args)
    local context = actionStateManager:getContext()
    if not context then
        writeMessage('No valid context is available to set a variable.')
        return
    end

    local name = trimString(args[1])
    if type(name) ~= 'string' then
        writeMessage('A variable name must be specified.')
        return
    end

    valueOutput.write(name, context.getVar(name))
end

handlers['varset'] = function(args)
    local context = actionStateManager:getContext()
    if not context then
        writeMessage('No valid context is available to set a variable.')
        return
    end

    local name = args[1]
    if type(name) ~= 'string' then
        writeMessage('A variable name must be specified.')
        return
    end
    
    local value = args[2]

    if value == nil then
        writeMessage('A variable value must be specified.')
    end

    local value_lower = string.lower(value)

    if value_lower == 'true' then
        -- Boolean true
        value = true
    elseif value_lower == 'false' then
        -- Boolean false
        value = false
    elseif value_lower == 'nil' then
        -- Nil
        value = nil
    else
        local num_value = tonumber(value)
        if num_value then
            value = num_value
        end
    end

    context.setVar(name, value)

    handlers['varget']({name})
end

-------------------------------------------------------------------------------
-- toggle
handlers['toggle'] = function (args)
    sendSelfCommand(globals.enabled and 'disable' or 'enable')
end

-------------------------------------------------------------------------------
-- follow
handlers['follow'] = function (args)
    local followDistance = require('./lib/follow-distance')
    local entityPosition = require('./lib/entity-position')
    local target = arrayIndexOfStrI(args, '-target') or arrayIndexOfStrI(args, '-t')
    local distance = tonumber(arrayIndexOfStrI(args, '-distance') or arrayIndexOfStrI(args, '-d') or 0)
    local cancel = arrayIndexOfStrI(args, '-cancel') or arrayIndexOfStrI(args, '-c')
    local toggle = arrayIndexOfStrI(args, '-toggle')
    local name = arrayIndexOfStrI(args, '-name') or arrayIndexOfStrI(args, '-n')

    name = name and makePlayerName(args[name + 1])
    local namedTarget = name and windower.ffxi.get_mob_by_name(name)
    if name and not (namedTarget and namedTarget.valid_target) then
        namedTarget = entityPosition.byName(name, windower.ffxi.get_info().zone) or namedTarget
    end
    if namedTarget then
        target = namedTarget
    elseif target then
        target = windower.ffxi.get_mob_by_target('t')
    end

    distance = distance > 0 and tonumber(args[distance + 1]) or followDistance.get(settings)

    if toggle then
        -- If not following, initiate follow in the current target at the specified distance
        -- If following, cancel
        local jobInfo = smartMove:getJobInfo()
        if jobInfo then
            sendSelfCommand('follow -c')
        else
            sendSelfCommand('follow -t -d %.1f':format(distance))
        end
    elseif cancel then
        local jobInfo = smartMove:getJobInfo()
        local jobId = smartMove:cancelJob()
        if jobId then
            writeMessage(text_cornsilk('Follow job %s was cancelled.':format(text_number(jobId, Colors.cornsilk))))
        end
    elseif target then
        if target.id ~= globals.me_id then
            local job = smartMove:followMob(target, distance)
            if job then
                writeMessage(text_cornsilk('Following %s with a distance of %s. Use Ctrl+F to cancel.':format(
                    text_mob(target.name, Colors.cornsilk),
                    text_number('%.1f':format(distance), Colors.cornsilk)
                )))
            else
                writeMessage('Unable to follow %s.':format(
                    text_mob(target.name)
                ))
            end
        end
    end
end

-------------------------------------------------------------------------------
-- Start moving
handlers['run'] = function(args)
    local start = arrayIndexOfStrI(args, '-start')
    local stop = arrayIndexOfStrI(args, '-stop')

    if start then
        windower.ffxi.run(true)
    elseif stop then
        windower.ffxi.run(false)
    end
end

handlers['move'] = function (args)
    local x = arrayIndexOfStrI(args, '-x')
    local y = arrayIndexOfStrI(args, '-y')
    local radiusFlag = arrayIndexOfStrI(args, '-r')
    local radius = 0
    if radiusFlag then
        radius = tonumber(args[radiusFlag + 1])
        if not radius or radius ~= radius or radius < 0 or radius == math.huge then
            writeError('Move radius must be a finite nonnegative number.')
            return
        end
    end

    if type(x) == 'number' then x = tonumber(args[x + 1]) end
    if type(y) == 'number' then y = tonumber(args[y + 1]) end

    local me = windower.ffxi.get_mob_by_target('me')
    if type(x) == 'number' and type(y) ~= 'number' then y = me.y end
    if type(y) == 'number' and type(x) ~= 'number' then x = me.x end

    if type(x) ~= 'number' or type(y) ~= 'number' then
        writeMessage('A valid coordinate could not be found. Movement skipped.')
        return
    end

    if radius > 0 then
        local angle = math.random() * 2 * math.pi
        local offset = radius * math.sqrt(math.random())
        x = x + offset * math.cos(angle)
        y = y + offset * math.sin(angle)
    end

    local job = smartMove:moveTo(x, y)
    if job then
        writeMessage(text_cornsilk('Moving to %s. Use Ctrl+F to cancel.':format(
            text_number('(%.3f, %.3f)':format(x, y), Colors.cornsilk)
        )))
    else
        writeMessage('Unable to move to %s.':format(
            text_number('(%.2f, %.2f)':format(x, y))
        ))
    end

end
handlers['face'] = function(args)
    writeMessage('Not implemented: face')  
end

-------------------------------------------------------------------------------
-- reload
handlers['reload'] = function (args)
    -- The settings only flag causes us to bypass the reloading of actions, and to just load
    -- settings changes. This allows us to configure verbosity and whatnot without losing
    -- the current action state.
    local bypassActions = arrayIndexOfStrI(args, '-settings-only') or arrayIndexOfStrI(args, '-so')
    local actionsName = arrayIndexOfStrI(args, '-actions') or arrayIndexOfStrI(args, '-a')
    local reload = arrayIndexOfStrI(args, '-reload') or arrayIndexOfStrI(args, '-r')
    local nsIndex = arrayIndexOfStrI(args, '-ns')
    local globalFlag = arrayIndexOfStrI(args, '-global')
    local gambitFlag = arrayIndexOfStrI(args, '-gambit')
    local namespaceOverride = settingsPaths.getLoadedNamespace() or false
    if (globalFlag and gambitFlag) or (nsIndex and (globalFlag or gambitFlag)) then
        writeError('Use only one namespace selector: -ns <name>, -global, or -gambit.')
        return
    end
    if globalFlag or gambitFlag then
        if bypassActions then
            writeError('The global namespace options cannot be combined with -settings-only.')
            return
        end
        namespaceOverride = false
    elseif nsIndex then
        if bypassActions then
            writeError('The -ns option cannot be combined with -settings-only.')
            return
        end
        namespaceOverride = args[nsIndex + 1]
        local globalAlias=type(namespaceOverride)=='string'
            and (namespaceOverride:lower()=='global' or namespaceOverride:lower()=='gambit')
        local valid, message = globalAlias or settingsPaths.validateNamespace(namespaceOverride)
        if not namespaceOverride or namespaceOverride:sub(1, 1) == '-' or not valid then
            writeError(message or 'Usage: gbt r -ns <namespace>')
            return
        end
        if globalAlias then namespaceOverride=false end
    end

    if reload and settings.actionInfo and type(settings.actionInfo.name) == 'string' then
        writeMessage('Attempting to reload: %s':format(text_action(settings.actionInfo.name)))
        actionsName = settings.actionInfo.name
    else
        actionsName = actionsName and (args[actionsName + 1]) or nil
    end

    local outputProcessed = (arrayIndexOfStrI(args, '-verbose') or arrayIndexOfStrI(args, '-v')) ~= nil
    reloadSettings(actionsName, bypassActions ~= nil, namespaceOverride, outputProcessed)
end
handlers['r'] = handlers['reload']

local VerbosityNames = {
    [0] = 'normal',     -- Minimal level
    [1] = 'verbose',    -- More information
    [2] = 'comment',    -- Lots more information
    [3] = 'debug',      -- Debug spew
    [4] = 'trace'       -- Very detailed debug spew
}
-------------------------------------------------------------------------------
-- verbosity
handlers['verbosity'] = function (args)
    local level = arrayIndexOfStrI(args, '-level')
    local verbosity = type(level) == 'number' and (args[level + 1] or ''):lower()
    local verbositySet = false

    if verbosity == '' then verbosity = nil end

    if verbosity == 'normal' or verbosity == '0' then
        settings.verbosity = VERBOSITY_NORMAL
        verbositySet = true
    elseif verbosity == 'verbose' or verbosity == '1' then
        settings.verbosity = VERBOSITY_VERBOSE
        verbositySet = true
    elseif verbosity == 'comment' or verbosity == '2' then
        settings.verbosity = VERBOSITY_COMMENT
        verbositySet = true
    elseif verbosity == 'debug' or verbosity == '3' then
        settings.verbosity = VERBOSITY_DEBUG
        verbositySet = true
    elseif verbosity == 'trace' or verbosity == '4' then
        settings.verbosity = VERBOSITY_TRACE
        verbositySet = true
    end

    local verbosityName = VerbosityNames[settings.verbosity]

    if verbositySet then
        logging_settings.verbosity = settings.verbosity

        writeMessage('Verbosity changed to: %s':format(text_green(verbosityName)))
        saveSettings()
    else
        if verbosityName ~= nil then
            writeMessage('Verbosity is set to: %s':format(text_green(
                verbosityName
            )))
        end
    end
end

handlers['sendkey'] = function(args)
    local keyBroadcast = require('./lib/key-broadcast')
    if args[1] == '-broadcast' then
        if #args == 2 then keyBroadcast.receive(windower,args[2]) end
        if #args == 3 then
            local zone = tonumber(args[3])
            if zone and zone > 0 and zone % 1 == 0 then keyBroadcast.receive(windower, args[2], zone) end
        end
        return
    end
    -- Explicit count tokens keep numeric key names unambiguous: "3" is a
    -- key, whereas "3x down" repeats down three times.
    local sequence = {}
    local index = 1
    while index <= #args do
        local key = args[index]
        local count = key:match('^(%d+)[xX]$')
        if count then
            count = tonumber(count)
            index = index + 1
            key = args[index]
            if count < 1 or count == math.huge or not key or key:match('^%d+[xX]$') then
                writeMessage('Invalid sendkey multiplier: use a positive count followed by a key, such as 3x down.')
                return
            end
        end
        sequence[#sequence + 1] = {key=key, count=count or 1}
        index = index + 1
    end
    -- This short sleep before the first key press ensures that we can use this command on ourselves, 
    -- even when manually typing out the command.
    coroutine.sleep(0.5)

    if #args > 0 then
        local all_keys = table.concat(args, ' ')
        writeMessage('Preparing to send key sequence: %s':format(text_yellow(all_keys)))
        for _, entry in ipairs(sequence) do
            for repetition = 1, entry.count do
                keyBroadcast.tap(windower,entry.key)
                coroutine.sleep(0.25)
            end
        end
    end
end
handlers['sk'] = handlers['sendkey']

handlers['keybroadcast'] = function(args)
    local option, zoneOnly
    for _, arg in ipairs(args) do
        arg = arg:lower()
        if arg == '-zone' and not zoneOnly then
            zoneOnly = true
        elseif not option then
            option = arg
        else
            option = 'invalid'
            break
        end
    end
    require('./lib/key-broadcast').command(option or (zoneOnly and 'toggle'), writeMessage, zoneOnly)
end
handlers['kb'] = handlers['keybroadcast']

handlers['iteminfo'] = function(args)
    local bag_info = windower.ffxi.get_bag_info()
    local inventory = bag_info and bag_info.inventory or bag_info
    local verbose = hasArg(args, '-verbose') or hasArg(args, '-v')

    writeMessage(text_green('Item Information'))

    if inventory and inventory.enabled then
        writeMessage('  %s: %s / %s':format(
            text_yellow('Inventory'),
            text_number(inventory.count or '--'),
            text_number(inventory.max or '--')
        ))
    end

    writeMessage(text_green('Currencies'))

    local gil = windower.ffxi.get_items('gil')
    if gil then
        writeMessage('  %s: %s':format(
            text_yellow('Gil'),
            text_number(format_number(gil))
        ))
    end

    local currencies = actionStateManager:getCurrencyInfo()
    local escha_beads = currencies and tonumber(currencies['Escha Beads'])
    writeMessage('  %s: %s':format(
        text_yellow('Escha Beads'),
        text_number(escha_beads and format_number(escha_beads) or '--')
    ))

    if verbose then
        local conquest = actionStateManager:getConquestInfo()
        local conquest_points = conquest and tonumber(conquest.conquestPoints)
        local imperial_standing = conquest and tonumber(conquest.imperialStanding)

        if conquest_points then
            writeMessage('  %s: %s':format(
                text_yellow('Conquest Points'),
                text_number(format_number(conquest_points))
            ))
        end

        if imperial_standing then
            writeMessage('  %s: %s':format(
                text_yellow('Imperial Standing'),
                text_number(format_number(imperial_standing))
            ))
        end

        for _, currency in ipairs({
            {'Escha Silt', 'Escha Silt'},
            {'Hallmarks', 'Hallmarks'},
            {'Badges of Gallantry', 'Badges of Gallantry'},
            {'Domain Points', 'Domain Points'},
            {'Domain Points Today', 'Domain Points Earned Today'},
            {'Mog Segments', 'Mog Segments'},
            {'Gallimaufry', 'Gallimaufry'},
        }) do
            local amount = currencies and tonumber(currencies[currency[2]])
            if amount then
                writeMessage('  %s: %s':format(
                    text_yellow(currency[1]),
                    text_number(format_number(amount))
                ))
            end
        end

        local sack = bag_info.sack and bag_info.sack.enabled and bag_info.sack
        local case = bag_info.case and bag_info.case.enabled and bag_info.case
        local satchel = bag_info.satchel and bag_info.satchel.enabled and bag_info.satchel

        if sack or case or satchel then
            writeMessage('%s':format(text_green("Field-Accessible Storage")))

            if case then
                writeMessage('  %s: %s / %s':format(
                    text_yellow('Case'),
                    text_number(case.count or '--'),
                    text_number(case.max or '--')
                ))
            end

            if sack then
                writeMessage('  %s: %s / %s':format(
                    text_yellow('Mog Sack'),
                    text_number(sack.count or '--'),
                    text_number(sack.max or '--')
                ))
            end

            if satchel then
                writeMessage('  %s: %s / %s':format(
                    text_yellow('Satchel'),
                    text_number(satchel.count or '--'),
                    text_number(satchel.max or '--')
                ))
            end
        end

        --writeJsonToFile('./data/%.03f.get_bag_info.json':format(os.clock()), bag_info)

        local safe = bag_info.safe and bag_info.safe.max and bag_info.safe.max > 0 and bag_info.safe
        local safe2 = bag_info.safe2 and bag_info.safe2.max and bag_info.safe2.max > 0 and bag_info.safe2
        local locker = bag_info.locker and bag_info.locker.max and bag_info.locker.max > 0 and bag_info.locker
        local storage = bag_info.storage and bag_info.storage.max and bag_info.storage.max > 0 and bag_info.storage

        if safe or safe2 or locker or storage then
            writeMessage('%s':format(text_green("Other Storage")))

            if safe then
                writeMessage('  %s: %s / %s':format(
                    text_yellow('Safe'),
                    text_number(safe.count or '--'),
                    text_number(safe.max or '--')
                ))
            end

            if safe2 then
                writeMessage('  %s: %s / %s':format(
                    text_yellow('Safe2'),
                    text_number(safe2.count or '--'),
                    text_number(safe2.max or '--')
                ))
            end

            if locker then
                writeMessage('  %s: %s / %s':format(
                    text_yellow('Locker'),
                    text_number(locker.count or '--'),
                    text_number(locker.max or '--')
                ))
            end

            if storage then
                writeMessage('  %s: %s / %s':format(
                    text_yellow('Storage'),
                    text_number(storage.count or '--'),
                    text_number(storage.max or '--')
                ))
            end
        end

        writeMessage('%s':format(text_green("Wardrobes")))
        for i = 1, 8 do
            local wname = 'wardrobe'
            if i > 1 then
                wname = wname .. i
            end

            local wardrobe = bag_info[wname]
            if wardrobe and wardrobe.enabled then
                writeMessage('  %s: %s / %s':format(
                    text_yellow(wname),
                    text_number(wardrobe.count or '--'),
                    text_number(wardrobe.max or '--')
                ))
            end
        end
    end
end
handlers['ii'] = handlers['iteminfo']

handlers['jobset'] = function(args)
        local name, nameError = jobInfoRecords.name(args[1])
        local record, specError = jobInfoRecords.parse(args[2])
        if not name or not record or #args ~= 2 then
            writeMessage(nameError or specError or 'Usage: gbt jobset <name> <job-spec>')
            return
        end
        jobInfoRecords.apply(globals.ipc_job_info, name, record)
        windower.send_ipc_message(jobInfoRecords.message(name, record))
        writeMessage('Job information updated and broadcast for ' .. name .. '.')
end

handlers['wsinfo'] = function(args)
    if hasArg(args, '-sync') then
        syncWeaponSkillInfoIpc()
        writeMessage('Requesting weapon skill info from all local characters...')
        return
    elseif hasArg(args, '-send') then
        sendWeaponSkillInfoIpc()
        writeMessage('Sending weapon skill info to other local characters...')
        return
    end
    sendWeaponSkillInfoIpc(true)
    local info = require('./lib/weapon-skill-info')
    local names = {}
    if hasArg(args, '-all') then
        for name in pairs(info.records) do names[#names+1]=name end
        table.sort(names)
    else
        local player = windower.ffxi.get_player()
        names[1] = makePlayerName(getArgValue(args, '-name') or getArgValue(args, '-n'))
            or (player and player.name)
    end
    for _, name in ipairs(names) do
        local record = info.records[name]
        local skills = {}
        for _, id in ipairs(record and record.ids or {}) do
            local skill = resources.weapon_skills[id]
            skills[#skills+1] = skill and skill.name or ('Unknown weapon skill (' .. id .. ')')
        end
        writeMessage('Weapon skills for ' .. text_player(name) .. ':')
        writeMessage('  ' .. (not record and 'Unknown' or (#skills > 0 and text_weapon_skill(table.concat(skills, ', ')) or text_error('None'))))
    end
end
handlers['wsi'] = handlers['wsinfo']

handlers['jobinfo'] = function(args)

    if hasArg(args, '-sync') then
        writeMessage('Requesting job info from all local characters...')
        syncJobInfoIpc()
        return
    end

    local send = hasArg(args, '-send')
    if send then
        writeMessage('Sending job info to other alts...')
        sendJobInfoIpc()
        return
    end

    local player = windower.ffxi.get_player()
    local function showTrust(trust)
        local jobs = trust.main_job
        if trust.sub_job then
            jobs = jobs .. '/' .. trust.sub_job
        end
        writeMessage('Job Info: %s is %s':format(text_player(trust.name), text_cornsilk(jobs)))
    end

    if hasArg(args, '-check') then
        local party = windower.ffxi.get_party()
        if not party or not player then
            writeMessage('Job information check unavailable while the party roster is loading.')
            return
        end
        for _, prefix in ipairs({'p', 'a1', 'a2'}) do
            for index = 0, 5 do
                local slot = prefix .. index
                local member = party[slot]
                if member or slot == 'p0' then
                    local mob = member and member.mob
                    local name = slot == 'p0' and player.name or (member and member.name) or (mob and mob.name)
                    local isTrust = mob and mob.spawn_type == SPAWN_TYPE_TRUST
                    local trust = isTrust and getTrustPartyMeta(mob.name or name, mob.models and mob.models[1])
                    local record = slot == 'p0' and player or (name and globals.ipc_job_info[name])
                    if trust then
                        showTrust(trust)
                    elseif not isTrust and record and record.main_job then
                        handlers['jobinfo']({'-name', name})
                    else
                        writeMessage(('Missing job information (%s): %s'):format(slot, text_player(name or 'Unknown member')))
                    end
                end
            end
        end
        return
    end

    if hasArg(args, '-all') then
        local entries = {}
        for name in pairs(globals.ipc_job_info) do
            entries[#entries + 1] = {name = name}
        end
        if player and player.name and not globals.ipc_job_info[player.name] then
            entries[#entries + 1] = {name = player.name}
        end
        for slot, member in pairs(windower.ffxi.get_party() or {}) do
            if type(slot) == 'string' and (slot:match('^p[0-5]$') or slot:match('^a[12][0-5]$')) then
                local mob = member.mob
                if mob and mob.spawn_type == SPAWN_TYPE_TRUST then
                    local trust = getTrustPartyMeta(mob.name or member.name, mob.models and mob.models[1])
                    if trust then
                        entries[#entries + 1] = {name = trust.name, trust = trust}
                    end
                end
            end
        end
        table.sort(entries, function(a, b) return a.name:lower() < b.name:lower() end)
        for _, entry in ipairs(entries) do
            if entry.trust then
                showTrust(entry.trust)
            else
                handlers['jobinfo']({'-name', entry.name})
            end
        end
        return
    end

    local name = makePlayerName(getArgValue(args, '-name') or getArgValue(args, '-n'))

    local main_job = nil
    local main_job_level = nil
    local sub_job = nil    
    local sub_job_level = nil

    if name == nil or name == globals.me_name or (player and name == player.name) then
        if player then
            name = player.name
            main_job = player.main_job
            main_job_level = player.main_job_level or 0
            sub_job = player.sub_job
            sub_job_level = player.sub_job_level or 0
        end
    elseif globals.ipc_job_info[name] then
        local jobInfo = globals.ipc_job_info[name]
        main_job = jobInfo.main_job
        main_job_level = jobInfo.main_job_level or 0
        sub_job = jobInfo.sub_job
        sub_job_level = jobInfo.sub_job_level or 0
    else
        local lookup = name:lower()
        for _, trust in pairs(meta.trusts) do
            if trust.name:lower() == lookup then
                showTrust(trust)
                return
            end
        end
        local trust = getTrustPartyMeta(name)
        if trust then
            showTrust(trust)
            return
        end
    end

    if name and main_job then
        if sub_job then
            writeMessage('Job Info: %s is %s':format(
                text_player(name),
                text_cornsilk('%s%d/%s%d':format(
                    main_job,
                    main_job_level,
                    sub_job,
                    sub_job_level))
            ))
        else
            writeMessage('Job Info: %s is %s':format(
                text_player(name),
                text_cornsilk('%s%d':format(
                    main_job,
                    main_job_level))
            ))
        end
    else
        writeMessage('No job information is available for %s.':format(
            text_player(name or globals.me_name)
        ))
    end
end
handlers['ji'] = handlers['jobinfo']

-------------------------------------------------------------------------------
-- distance
handlers['config'] = function(args)
    local distance = tonumber(arrayIndexOfStrI(args, '-distance') or arrayIndexOfStrI(args, '-d') or 0)
    local distanceBuffer = tonumber(arrayIndexOfStrI(args, '-distancebuffer') or arrayIndexOfStrI(args, '-db') or 0)
    local distancez = tonumber(arrayIndexOfStrI(args, '-distancez') or arrayIndexOfStrI(args, '-z') or 0)
    local strat = tonumber(arrayIndexOfStrI(args, '-strategy') or arrayIndexOfStrI(args, '-strat') or 0)
    local fcd = tonumber(arrayIndexOfStrI(args, '-followd') or arrayIndexOfStrI(args, '-fd') or 0)
    local h_offset = tonumber(arrayIndexOfStrI(args, '-follow-offset') or arrayIndexOfStrI(args, '-foff') or 0)
    local ct = tonumber(arrayIndexOfStrI(args, '-chasetime') or arrayIndexOfStrI(args, '-ct') or 0)
    local scd = tonumber(arrayIndexOfStrI(args, '-skillchaindelay') or arrayIndexOfStrI(args, '-scdelay') or arrayIndexOfStrI(args, '-scd') or 0)
    local tabs = tonumber(arrayIndexOfStrI(args, '-tabs') or 0)
    local targetingDuration = tonumber(arrayIndexOfStrI(args, '-targetingduration') or arrayIndexOfStrI(args, '-td') or 0)
    local useRawDistance = tonumber(arrayIndexOfStrI(args, '-rawdistance') or arrayIndexOfStrI(args, '-rd') or 0)
    local partyTarget = tonumber(arrayIndexOfStrI(args, '-partytarget') or arrayIndexOfStrI(args, '-pt') or 0)
    local debugging = tonumber(arrayIndexOfStrI(args, '-debugging') or 0)
    local slowTargetTransitions = tonumber(arrayIndexOfStrI(args, '-stt') or 0)
    local skipPacketTargeting = tonumber(arrayIndexOfStrI(args, '-spt') or 0)
    local preTargeting = tonumber(arrayIndexOfStrI(args, '-pretarget') or 0)
    local enhancedAggro = arrayIndexOfStrI(args, '-enhanced-aggro') or arrayIndexOfStrI(args, '-ea')

    local cp = tonumber(arrayIndexOfStrI(args, '-cloudpanel') or arrayIndexOfStrI(args, '-cp') or 0)
    
    local hasChanges = false

    if enhancedAggro then
        local value = (args[enhancedAggro + 1] or ''):lower()
        local enabled = value == 'on'
        if (enabled or value == 'off') and settings.enhancedAggroDetection ~= enabled then
            settings.enhancedAggroDetection = enabled
            hasChanges = true
        end
        local status = settings.enhancedAggroDetection and text_green('on') or text_red('off')
        if settings.enhancedAggroDetection and not require('./lib/party-aggro').enhancedActive(
            settings, globals.currentZone, windower.ffxi.get_player()) then
            status = status .. ' (target filter paused for this activity)'
        end
        writeMessage(('Enhanced aggro detection: %s'):format(status))
    end

    if distance > 0 then
        distance = tonumber(args[distance + 1])
        if distance and distance > 0 then
            distance = math.clamp(distance, 3, 50)
            settings.maxDistance = distance
            hasChanges = true
        end

        writeMessage('Max targeting distance: %s':format(text_number('%.1f':format(settings.maxDistance))))
    end

    if distanceBuffer > 0 then
        local value = tonumber(args[distanceBuffer + 1])
        if value and value >= 0 then
            settings.targetDistanceBuffer = value
            hasChanges = true
        end

        local buffer = settings.targetDistanceBuffer
        local retentionDistance = settings.maxDistance + buffer
        writeMessage('Target distance buffer: %s':format(
            text_number('%.1f':format(buffer))
        ))
        writeMessage('Target retention distance: %s (%s + %s)':format(
            text_number('%.1f':format(retentionDistance)),
            text_number('%.1f':format(settings.maxDistance)),
            text_number('%.1f':format(buffer))
        ))
    end

    if distancez > 0 then
        distancez = tonumber(args[distancez + 1])
        if distancez and distancez >= 0 then
            distancez = math.clamp(distancez, 1, 50)
            settings.maxDistanceZ = distancez
            hasChanges = true
        end

        writeMessage('Max Z targeting distance: %s':format(text_number('%.1f':format(settings.maxDistanceZ))))
    end

    if fcd > 0 then
        local value = tonumber(args[fcd + 1])
        local followDistance = require('./lib/follow-distance')
        if value == 0 then
            followDistance.set(0)
        elseif value and value > 0 then
            value = math.clamp(value, 1.0, 10.0)
            followDistance.set(value)
            settings.followCommandDistance = value
            hasChanges = true
        end

        local effective = followDistance.get(settings)
        local transient = effective == 0 and ' (until zoning or mounting)' or ''
        writeMessage('Follow command distance: %s%s':format(
            text_number('%.1f':format(effective)),
            transient
        ))
    end

    if h_offset > 0 then
        h_offset = tonumber(args[h_offset + 1])
        if h_offset and h_offset >= 0 then
            h_offset = math.max(h_offset, 0)
            settings.followOffset = h_offset
            hasChanges = true

            smartMove:applySettings(settings)
        end

        writeMessage('Horizontal follow offset: %s':format(
            settings.followOffset and text_number('%.2f':format(settings.followOffset)) or text_magenta('n/a')
        ))
    end

    -- NOTE: This is not actually used for anything at this point
    if partyTarget > 0 then
        partyTarget = string.lower(tostring(args[partyTarget + 1]))
        if partyTarget then
            if partyTarget == 'true' or partyTarget == 'on' or partyTarget == 'enable' or partyTarget == 'enabled' then
                settings.partyTargeting = true
                hasChanges = true
            elseif partyTarget == 'false' or partyTarget == 'off' or partyTarget == 'disable' or partyTarget == 'disabled' then
                settings.partyTargeting = false
                hasChanges = true
            end
        end

        writeMessage('Party targeting: %s':format(
            settings.partyTargeting and text_green('on') or text_red('off')
        ))
    end

    if strat > 0 then
        strat = tostring(args[strat + 1] or ''):lower()
        if TargetStrategy[strat] ~= nil then
            settings.strategy = TargetStrategy[strat]
            hasChanges = true
        end

        writeMessage('Targeting strategy: %s':format(text_green(settings.strategy)))
    end

    if ct > 0 then
        ct = tonumber(args[ct + 1])
        if ct and ct > 0 then
            ct = math.clamp(ct, 5.0, 60.0)
            settings.maxChaseTime = ct
            hasChanges = true
        end

        writeMessage('Max chase time: %s':format(
            pluralize('%.1f':format(settings.maxChaseTime), 'second', 'seconds')
        ))
    end

    if scd > 0 then
        scd = tonumber(args[scd + 1])
        if scd and scd > 0 then
            scd = math.clamp(scd, 0.0, MAX_SKILLCHAIN_TIME)
            settings.skillchainDelay = scd
            hasChanges = true
        end

        writeMessage('Skillchain delay: %s':format(
            pluralize('%.1f':format(settings.skillchainDelay), 'second', 'seconds')
        ))
    end

    if tabs > 0 then
        -- tabs = tonumber(args[tabs + 1])
        -- if tabs and tabs >= 0 then
        --     tabs = math.floor(math.clamp(tabs, 0.0, 20))
        --     settings.maxTabs = tabs
        --     hasChanges = true
        -- end

        -- writeMessage('Targeting tab presses: %s':format(
        --     text_number(settings.maxTabs)
        -- ))
        writeWarning('The tabs setting is no longer used and has been deprecated.')
    end

    if useRawDistance > 0 then
        useRawDistance = string.lower(args[useRawDistance + 1] or '')

        if useRawDistance == 'on' then
            settings.useRawDistances = true
        elseif useRawDistance == 'off' then
            settings.useRawDistances = nil
        end

        writeMessage('Raw distances? %s':format(
            settings.useRawDistances and text_green('on') or text_red('off')
        ))
    end

    if debugging > 0 then
        debugging = args[debugging + 1]
        if debugging == 'on' then
            settings.debugging = true
            hasChanges = true
        elseif debugging == 'off' then
            settings.debugging = false
            hasChanges = true
        end

        local effective = isDebugging and isDebugging() or settings.debugging
        local inherited = effective and not settings.debugging and ' (via verbosity)' or ''
        writeMessage('Additional debugging details: %s%s':format(
            effective and text_green('on') or text_red('off'), inherited
        ))
    end

    if cp > 0 then
        writeMessage('The cloud panel is retired. Use gbt panel show for the status panel.')
    end

    if slowTargetTransitions > 0 then
        slowTargetTransitions = args[slowTargetTransitions + 1]
        if slowTargetTransitions == 'on' then
            settings.slowTargetTransitions = true
            hasChanges = true
        elseif slowTargetTransitions == 'off' then
            settings.slowTargetTransitions = false
            hasChanges = true
        end

        writeMessage('Use slower target transitions: %s':format(
            settings.slowTargetTransitions and text_green('on') or text_red('off')
        ))
    end

    if skipPacketTargeting > 0 then
        skipPacketTargeting = args[skipPacketTargeting + 1]
        if skipPacketTargeting == 'on' then
            settings.skipPacketTargeting = true
            hasChanges = true
        elseif skipPacketTargeting == 'off' then
            settings.skipPacketTargeting = false
            hasChanges = true
        end

        writeMessage('Skip packet targeting: %s':format(
            settings.skipPacketTargeting and text_green('on') or text_red('off')
        ))
    end

    if preTargeting > 0 then
        preTargeting = args[preTargeting + 1]
        if preTargeting == 'on' then
            settings.preTargeting = true
            hasChanges = true
        elseif preTargeting == 'off' then
            settings.preTargeting = false
            hasChanges = true
        end

        writeMessage('Pre-targeting: %s':format(
            settings.preTargeting and text_green('on') or text_red('off')
        ))
    end

    if targetingDuration > 0 then
        targetingDuration = tonumber(args[targetingDuration + 1])
        if targetingDuration and targetingDuration > 0 then
            targetingDuration = math.clamp(targetingDuration, 1, 20)
            settings.targetingDuration = targetingDuration
            hasChanges = true
        end

        writeMessage('Max targeting duration: %s':format(
            pluralize('%.1f':format(settings.targetingDuration), 'second', 'seconds')
        ))
    end

    if hasChanges then
        saveSettings()
    end
end

handlers['function'] = function(args)
    local name = getArgValue(args, '-name') or getArgValue(args, '-n')
    local list = arrayIndexOfStrI(args, '-list') or arrayIndexOfStrI(args, '-l')
    local silent = arrayIndexOfStrI(args, '-silent')
    local max_iterations = arrayIndexOfStrI(args, '-max')

    local send = arrayIndexOfStrI(args, '-send')
    if send then
        local target = string.lower(args[send + 1])
        if send then
            -- Remove the -send and its value from the arguments list
            table.remove(args, send)
            table.remove(args, send)

            local command = 'send %s gbt function %s':format(
                target,
                trimString(replaceTokens(table.concat(args, ' ')))
            )

            --print('Sending: [%s]':format(command))
            windower.send_command(command)
        else
            writeWarning('Invalid function send target specified.')
        end

        return
    end

    --print('Running: [gbt function %s]':format(trimString(table.concat(args, ' '))))

    local max_iterations = getArgValue(args, '-max')
    local prefix = getArgValue(args, '-filter') or getArgValue(args, '-f') or getArgValue(args, '-prefix')
    if list or not name or prefix then
        prefix = prefix or (list and name and name:sub(1,1)~='-' and name) or ''
        local normalizedPrefix = string.lower(prefix)
        writeMessage(prefix~='' and ('Registered function list (prefix: %s):'):format(prefix) or 'Registered function list:')

        local keys = {}
        for key, _ in pairs(actionStateManager.functions) do
            if string.lower(key):sub(1,#normalizedPrefix)==normalizedPrefix then
                keys[#keys + 1] = key
            end
        end
        table.sort(keys, function (a, b) return a < b end)
        for i, key in ipairs(keys) do
            local val = actionStateManager.functions[key]
            writeMessage('%s':format(text_green(key)))
            if type(val.description) == 'string' then
                writeMessage('%s':format(text_gray(val.description)))
            end
        end

        writeMessage((prefix~='' and 'Found %s matching this prefix.' or 'You have %s configured!'):format(pluralize(#keys, 'function', 'functions')))

        return
    end

    if not name then
        writeMessage('A function name must be specified.')
        return
    end

    local settings_counter = settings.settings_counter

    local action = actionStateManager.functions[name]
    if action then
        -- Allow the function to configure some of its own settings
        max_iterations = max_iterations or action.max_iterations or math.huge
        silent = silent or action.silent
        
        -- Functions have a maximum frequency of 0.5 seconds, but they can override themselves to higher than that
        local fn_frequency = math.max(0.5, action.frequency or 0)

        -- for i = 1, #args do
        --     print(' %d: [%s]':format(i, args[i]))
        -- end

        --------------------------------------------------------------------
        -- Handle stop commands
        if
            hasArg(args, '-stop') or
            hasArg(args, '-cancel') or
            hasArg(args, '-exit')
        then
            if not action._running then
                writeMessage('  %s: The function is not running, so cannot be stopped.':format(text_green(action.name)))
            else
                action._fn_exiting = true
            end
            return
        end

        -- Automatic calls must not repeatedly restart a quarantined function.
        -- A deliberate -retry, or recompilation on reload, clears its failure.
        if action._runtimeError then
            if hasArg(args, '-retry') and not action._running then
                action._runtimeError = nil
            else
                return
            end
        end

        -- If this function is already running and it allows re-entry, we will give it
        -- a certain amount of time to exit before we proceed and try to retart it.
        if action._running and action.allow_reentry then
            action._fn_exiting = true
            local reentry_time = tonumber(action.reentry_time) or 2
            if reentry_time > 0 then
                local t0 = os.clock()
                coroutine.sleep(math.min(reentry_time, 0.5))
                while (os.clock() - t0) <= reentry_time do
                    coroutine.sleep(0.5)
                end
            end
        end

        if not action._running then
            if not silent then
                writeMessage('  %s: Beginning execution.':format(text_green(action.name)))
            end

            action._running = true
            action._fn_exiting = false
            action._fn_iteration = 0
            action._partyCover = nil

            local start = os.clock()
            local done = false

            local arg_params = {}
            for i = 1, #args do
                local arg = args[i]
                local split = arg and
                    arg[1] ~= '-' and
                    string.find(arg, ':')

                if split then
                    local name = replaceTokens(trimString(string.sub(arg, 1, split - 1)))
                    local value = replaceTokens(trimString(string.sub(arg, split + 1)))

                    if name ~= '' and value ~= '' then
                        local lower_value = string.lower(value)
                        if lower_value == 'true' then 
                            value = true
                        elseif lower_value == 'false' then
                            value = false
                        else
                            value = tonumber(value) or value 
                        end

                        arg_params[name] = value
                    end
                end
            end

            while
                not done and
                globals.logged_in and
                not globals.shutting_down 
            do
                if action._fn_iteration >= max_iterations then
                    if not silent then
                        writeMessage('  %s: The maximum iteration count of %s has been reached!':format(text_green(action.name), text_number(action._fn_iteration)))
                    end
                    done = true
                end

                if settings.settings_counter ~= settings_counter then
                    -- We will log this scenario even when silent, because it is an external indicator
                    writeMessage('  %s: Settings have been reloaded, functions will exit.':format(text_green(action.name)))
                    done = true
                end

                if not done then

                    action._fn_iteration = action._fn_iteration + 1

                    local context = ActionContext.create(
                        'function',                 -- Action type
                        os.clock() - start,         -- Current time
                        globals.target:mob(),       -- Target mob
                        0,                          -- Amount of time engaged with target mob. Not valid for functions.
                        -1,                         -- Battle scope. Not valid for functions.
                        windower.ffxi.get_party()   -- The current party
                    )

                    -- Pull enumerator data into the new context
                    if context then
                        context.results = {}

                        if 
                            action.enumerators and
                            action.enumerators.array
                        then
                            for name, enumerator in pairs(action.enumerators.array) do
                                if enumerator.data and enumerator.at then
                                    context.results[name] = enumerator.data[enumerator.at]
                                end
                            end

                            if action.enumerators.array_name then
                                context.result = context.results[action.enumerators.array_name]
                            end
                        end
                    end

                    if context then
                        context.action = action
                        context.params = arg_params
                        context.params._iter = action._fn_iteration
                        context.params._runtime = context.time
                        context.params._fn = name

                        local branch = not action._fn_exiting and actionErrors.selectBranch(action, context)
                        local coverage = action._partyCover
                        local waiting = coverage and coverage.iteration == action._fn_iteration
                            and not coverage.expired and not action._runtimeError
                        if branch == 'commands' then
                            if not actionErrors.commands(action, context) then done = true end
                        elseif not waiting then
                            if branch == 'else' and not coverage then actionErrors.commands(action, context, branch) end
                            if not silent and not coverage then
                                writeMessage('  %s: Execution completed!':format(text_green(action.name)))
                            end
                            done = true
                        end
                    else
                        writeMessage('  %s: Context is unavailable, exiting.':format(text_green(action.name)))
                        done = true
                    end
                end

                if not done and action._fn_iteration < max_iterations then
                    coroutine.sleep(fn_frequency)
                end
            end

            action._running = false
            action._fn_exiting = false

            if 
                not globals.logged_in or
                globals.shutting_down 
            then
                print('Gambit: Function [%s] is exiting due to logout or addon unload.':format(name))
            else
                if action._partyCover then
                    writeError(('%s incomplete. %s still unconfirmed on %s.'):format(
                        action.name, action._partyCover.name, action._partyCover.missing))
                    action._partyCover = nil
                elseif action.on_exit then
                    local command = 'wait 1; gbtfn %s;':format(action.on_exit)
                    windower.send_command(command)
                end
            end
        else
            writeMessage('  %s: The function is already running.':format(text_green(action.name)))
        end
    else
        writeMessage('  %s: No valid function was found.':format(text_green(name)))
    end
end

handlers['func'] = handlers['function']
handlers['fn'] = handlers['function']

-------------------------------------------------------------------------------
-- targetinfo
handlers['targetinfo'] = function (args)
    local targetArg = tonumber(arrayIndexOfStrI(args, '-target') or arrayIndexOfStrI(args, '-t'))
    if targetArg then
        targetArg = args[targetArg + 1]
    end

    targetArg = targetArg or 't'

    local target = targetArg == 'player' and windower.ffxi.get_player() or
        windower.ffxi.get_mob_by_target(targetArg)
    local game_info = windower.ffxi.get_info()
    local zone = game_info and game_info.zone and resources.zones[game_info.zone]

    if target ~= nil then
        writeMessage(
            "\n" ..

            string.format('Target: %s\n', text_mob(target.name)) ..

            string.format('  Zone: %s / %s (%s)\n':format(
                text_green(zone and zone.name or '--'),
                text_green(zone and zone.search or '--'),
                text_number(tostring(zone and zone.id or 0)
            )) ..

            string.format('  Id: %s\n', text_number(tostring(target.id))) ..
            string.format('  Index: %s/%s\n',
                text_number(tostring(target.index)),
                text_hex('%03X':format(target.index or 0))
            ) ..
            
            string.format('  Target\'s target index: %s/%s\n',
                text_number(tostring(target.target_index or 0)),
                text_hex('%03X':format(target.target_index or 0))
            ) ..
            
            string.format('  Spawn type: %s\n', text_number(tostring(target.spawn_type))) ..
            string.format('  Status: %s\n', text_number(tostring(target.status))) ..
            string.format('  Claim id: %s\n', text_number(tostring(target.claim_id or 0))) ..
            string.format('  Model size: %s x%s\n',
                text_number('%.2f':format(target.model_size or -1337)),
                text_number('%.2f':format(target.model_scale or -1337))
            ) ..
            
            string.format('  Pos: %s  %s  %s\n',
                text_number('%.2f':format(target.x or -1337)),
                text_number('%.2f':format(target.y or -1337)),
                text_number('%.2f':format(target.z or -1337))
            ) ..
            
            string.format('  Hdg: %s\n', text_number('%.2f degrees':format(target.heading and (target.heading * 180 / math.pi) or -1337))) ..
            
            string.format('  Speed: %s\n', text_number('%.2f':format(target.movement_speed or -1337)))
        ))

        if arrayIndexOfStrI(args, '-save') then
            local noteArg = arrayIndexOfStrI(args, '-note')
            local note = noteArg and trimString(args[noteArg + 1] or '')
            if noteArg and note == '' then
                writeMessage('Usage: gbt ti -save -note "annotation"')
                return
            end
            local suffix = ''
            if note then
                local stem = note:gsub('[^%w_-]+', '-'):sub(1, 48)
                suffix = ('-%s-%s'):format(os.date('%Y%m%d-%H%M%S'), stem)
            end
            local filename = string.format('.\\data\\targets\\%s-%d%s.target.json', target.name, target.index, suffix)
            if note then
                target = require('./lib/variable-values').copy(target)
                target.note = note
            end
            writeMessage('Saving target info to file: ' .. filename .. (note and (' | '..note) or ''))
            writeJsonToFile(filename, target)

            local party = windower.ffxi.get_party()
            local partyMember = party[targetArg]
            if partyMember then
                writeJsonToFile(string.format('.\\data\\%s-%d.party.json', partyMember.name, partyMember.mob.index), partyMember)
            end
        end
    end
end
handlers['ti'] = handlers['targetinfo']

handlers['rollinfo'] = function (args)
    local latestRoll = actionStateManager:getLatestRoll()
    local hasRolls = false
    local rolls = actionStateManager:getRolls(true)
    
    for id, value in pairs(rolls) do
        hasRolls = true
        writeMessage('  %s %s%s':format(
            text_buff(value.name),
            text_number(value.count),
            latestRoll and latestRoll.id == value.id and '*' or ''))
    end

    if not hasRolls then
        writeMessage('  No active rolls were found.')
    end
end
handlers['ri'] = handlers['rollinfo']

-------------------------------------------------------------------------------
-- ignore-list
handlers['ignore-list'] = function (args)
    local show = arrayIndexOfStrI(args, '-show') ~= nil

    local downgrade = (arrayIndexOfStrI(args, '-downgrade') or arrayIndexOfStrI(args, '-down'))
    if downgrade then
        downgrade = tonumber(args[downgrade + 1])
    end

    local remove = arrayIndexOfStrI(args, '-remove')
    if remove then
        remove = tonumber(args[remove + 1])
    end

    if show then
        local message = makeDisplayValue('Current Ignore List', settings.ignoreList)
        writeMessage(message)
    elseif remove then
        table.remove(settings.ignoreList, remove)
        writeMessage(string.format('Successfully removed item %d from the ignore list!', remove))
        saveSettings()
    elseif downgrade then
        local item = settings.ignoreList[downgrade]
        if item then
            item.downgrade = (not item.downgrade) or nil
            writeMessage(string.format('Ignore list item %d has been set with downgrade=%s', downgrade, item.downgrade and 'true' or 'false'))
            saveSettings()
        else
            writeMessage(string.format('No ignore list item was found at index %d', downgrade))
        end
    end
end
handlers['il'] = handlers['ignore-list']

-------------------------------------------------------------------------------
-- ignore
handlers['ignore'] = function (args)
    local always = arrayIndexOfStrI(args, '-always') ~= nil
    local withZone = arrayIndexOfStrI(args, '-zone') ~= nil
    local downgrade = arrayIndexOfStrI(args, '-downgrade') ~= nil or arrayIndexOfStrI(args, '-dg') ~= nil
    
    local note = arrayIndexOfStrI(args, '-note')
    if note then
        note = args[note + 1]
    end

    local name = arrayIndexOfStrI(args, '-name')

    if arrayIndexOfStrI(args, '-target') or arrayIndexOfStrI(args, '-t') or not name then
        local target = windower.ffxi.get_mob_by_target('t')
        if target ~= nil and target.spawn_type == 16 then
            
            -- If a name argument was specified, grab the name from the target and use that
            if name then
                sendSelfCommand(string.format(
                        'ignore -name "%s"%s%s%s%s',
                        target.name,
                        note and string.format(' -note "%s"', note) or '',
                        withZone and ' -zone' or '',
                        always and ' -always' or '',
                        downgrade and ' -downgrade' or ''
                    )
                )
                return
            end

            settings.ignoreList[#settings.ignoreList + 1] = {
                index = target.index,
                zone = globals.currentZone.id,
                ignoreAlways = always or nil,
                name = nil,
                downgrade = downgrade or nil,
                _note = note,
                _refName = target.name,
                _refZone = globals.currentZone.name,
            }

            saveSettings()
            writeMessage(string.format('Successfully added %s [Index=%03X] to the ignore list!', target.name, target.index))
        else
            writeMessage('There is not a valid target.')
        end
    elseif name then
        name = args[name + 1]
        if name then
            settings.ignoreList[#settings.ignoreList + 1] = {
                name = name,
                zone = withZone and globals.currentZone.id or nil,
                downgrade = downgrade or nil,
                ignoreAlways = always or nil,
                _note = note,
                _refZone = withZone and globals.currentZone.name or nil,
            }

            saveSettings()
            writeMessage(string.format('Successfully added [%s] with zone=[%s] to the ignore list!', name, withZone and globals.currentZone.name or '*'))
        else
            writeMessage('A valid name was not provided.')
        end
    end
end

handlers['target'] = function(args)
    local id = arrayIndexOfStrI(args, '-id')
    local index = arrayIndexOfStrI(args, '-index')
    local name = arrayIndexOfStrI(args, '-name') or arrayIndexOfStrI(args, '-n')

    -- If none of the known arguments were provided, we'll just treat the entire
    -- argument list as if it were a mob name
    if not id and not index and not name then
        if args and #args > 0 then
            name = table.concat(args, ' ')
        end
    else
        id = id and tonumber(args[id + 1]) or 0
        index = index and tonumber(args[index + 1], 16) or 0
        name = name and args[name + 1] and tostring(args[name + 1])
    end

    local mob = nil
    if id and id > 0 then
        mob = windower.ffxi.get_mob_by_id(id)
    elseif index and index > 0 then
        mob = windower.ffxi.get_mob_by_index(index)
    elseif name then
        local context = actionStateManager and actionStateManager:getContext()
        mob = context and context.findByName(name)
    end

    if mob then
        local player = windower.ffxi.get_player()
        lockTarget(player, mob)
    else
        writeMessage(text_gray(
            'The specified mob [%s] could not be found.':format(
                text_yellow(id or index or name or '<unknown>', Colors.gray)
            )
        ))
    end
end
handlers['ta'] = handlers['target']

handlers['touch'] = function(args)
    local name = arrayIndexOfStrI(args, '-name') or arrayIndexOfStrI(args, '-n')
    local id = arrayIndexOfStrI(args, '-id')
    local t = arrayIndexOfStrI(args, '-t')
    local all = arrayIndexOfStrI(args, '-all')

    local context = actionStateManager and actionStateManager:getContext()
    local mob = nil

    -- Using current target
    if mob == nil and type(t) == 'number' then
        mob = windower.ffxi.get_mob_by_target('t')
    end

    -- Using mob id
    if mob == nil and type(id) == 'number' then
        id = args[id + 1]
        mob = windower.ffxi.get_mob_by_id(id)
    end

    -- Using mob name
    if mob == nil and type(name) == 'number' and context then
        name = args[name + 1]
        if name then
            mob = context.findByName(name)
        end
    end

    if mob then
        --print('all=' .. (all and 'yes' or 'no') .. ' / mob: id=' .. mob.id .. ', name=' .. mob.name)
        if type(all) == 'number' then
            local command = 'send @all //gbt touch -id %d':format(mob.id)
            windower.send_command(command)
        else
            local enabled = globals.enabled
            globals.enabled = false

            writeMessage('Attempting to %s target: %s':format(
                text_green('touch'),
                text_mob(mob.name)
            ))

            local followJob = smartMove:cancelJob()

            context.touch(mob)

            if followJob then
                smartMove:reschedule(followJob)
            end

            if enabled then
                globals.enabled = true
            end
        end
    end
end

handlers['tap'] = function(args)
    local name = arrayIndexOfStrI(args, '-name')
    local id = arrayIndexOfStrI(args, '-id')
    local t = arrayIndexOfStrI(args, '-t')
    local all = arrayIndexOfStrI(args, '-all')

    local context = actionStateManager and actionStateManager:getContext()
    local mob = nil

    -- Using current target
    if mob == nil and type(t) == 'number' then
        mob = windower.ffxi.get_mob_by_target('t')
    end

    -- Using mob id
    if mob == nil and type(id) == 'number' then
        id = args[id + 1]
        mob = windower.ffxi.get_mob_by_id(id)
    end

    -- Using mob name
    if mob == nil and type(name) == 'number' and context then
        name = args[name + 1]
        if name then
            mob = context.findByName(name)
        end
    end

    if mob then
        --print('all=' .. (all and 'yes' or 'no') .. ' / mob: id=' .. mob.id .. ', name=' .. mob.name)
        if type(all) == 'number' then
            local command = 'send @all //gbt tap -id %d':format(mob.id)
            windower.send_command(command)
        else
            local enabled = globals.enabled
            globals.enabled = false

            writeMessage('Attempting to %s target: %s':format(
                text_green('tap'),
                text_mob(mob.name)
            ))

            local followJob = smartMove:cancelJob()

            context.tap(mob)

            if followJob then
                smartMove:reschedule(followJob)
            end

            if enabled then
                globals.enabled = true
            end
        end
    end
end

handlers['actions'] = function(args)
    local on = arrayIndexOfStrI(args, '-on') or arrayIndexOfStrI(args, '-enable')
    local off = arrayIndexOfStrI(args, '-off') or arrayIndexOfStrI(args, '-disable')
    local toggle = arrayIndexOfStrI(args, '-toggle')

    local load = tonumber(arrayIndexOfStrI(args, '-load') or 0)

    if load > 0 then
        local actionsName = args[load + 1]
        if actionsName then
            local actions, fileName = loadActions(windower.ffxi.get_player().name, actionsName)
            if type(actions) == 'table' then
                
                settings.actionInfo = settings.actionInfo or {}
                settings.actionInfo.name = actionsName
                settings.actionInfo.fileName = fileName
                settings.actions = actions

                smartMove:stop()
                smartMove:resetWaypointRoutes()
                recompileActions()
                local panel = globals.status_panel
                if panel then panel:configureForActionReload(panel.options) end
                saveSettings()
            end
        end

        return
    end
    
    local saveDefault = tonumber(arrayIndexOfStrI(args, '-save-default') or 0)
    local force = tonumber(arrayIndexOfStrI(args, '-force') or 0)
    if saveDefault > 0 then
        if saveDefaultActions(windower.ffxi.get_player(), force > 0) then
            writeMessage('Default actions were saved.')
        else
            writeMessage('Defaults could not be saved. Run with -force to overwrite existing actions.')
        end

        return
    end

    local saveLocal = tonumber(arrayIndexOfStrI(args, '-save-local') or 0)
    local saveLocalActions = saveLocal > 0 and args[saveLocal + 1]
    if saveLocal > 0 then
        if saveLocalActions or (settings and settings.actionInfo and type(settings.actionInfo.name) == 'string') then
            local success, message = saveActions(windower.ffxi.get_player(), force > 0, saveLocalActions or settings.actionInfo.name)
            if not success then
                writeMessage(message)
            end
        end
        return
    end

    if load <= 0 and saveDefault <= 0 then
        if on then
            globals.actionsEnabled = true
        elseif off then
            globals.actionsEnabled = false
        elseif toggle then
            globals.actionsEnabled = not globals.actionsEnabled
        end
        if not globals.actionsEnabled then smartMove:cancelTimedWaypoint() end
        
        writeMessage(string.format(
            '  Action execution is [%s]',
            globals.actionsEnabled and text_green('on') or text_red('off')
        ))
    end
end

handlers['align'] = function(args)
    local target = arrayIndexOfStrI(args, '-target') or arrayIndexOfStrI(args, '-t')
    local distance = arrayIndexOfStrI(args, '-distance') or arrayIndexOfStrI(args, '-d')
    local angle = arrayIndexOfStrI(args, '-angle') or arrayIndexOfStrI(args, '-a')
    local wait = arrayIndexOfStrI(args, '-wait') or arrayIndexOfStrI(args, '-w')
    local cancel = arrayIndexOfStrI(args, '-cancel') or arrayIndexOfStrI(args, '-c')

    distance = tonumber(tonumber(distance) and args[tonumber(distance) + 1]) or 1
    angle = angle and args[angle + 1] or nil
    wait = tonumber(tonumber(wait) and args[tonumber(wait) + 1]) or 10

    if cancel then
        local jobInfo = smartMove:getJobInfo()
        local jobId = smartMove:cancelJob()
        if jobId then
            writeMessage('Follow cancelled!')
        else
            writeMessage('There was no follow to cancel.')
        end
    else
        if target then
            target = windower.ffxi.get_mob_by_name(args[target + 1])
        else
            target = windower.ffxi.get_mob_by_target('t')
        end

        if target and target.valid_target then
            local context = actionStateManager:getContext()

            if context then
                if angle then
                    writeMessage('Aligning within %s of the %s position of %s...':format(
                        text_number(tostring(angle) .. ' degrees'),
                        text_number('%.1f':format(distance)),
                        text_mob(target.name)
                    ))
                else
                    writeMessage('Aligning within %s of %s...':format(
                        text_number('%.1f':format(distance)),
                        text_mob(target.name)
                    ))
                end

                local success = context.align(target, angle, distance, wait)

                writeMessage('Alginment with %s was %s!':format(
                    text_mob(target.name),
                    success and text_green('successful') or text_red('unsuccessful')
                ))

                return
            end

            writeMessage('Unable to align with %s!':format(
                text_mob(target.name)
            ))
        else
            writeMessage('A valid alignment target was not specified!')
        end
    end
end

handlers['showfollow'] = function(args)
    writeMessage('Not implemented: showfollow')
end

handlers['walkmode'] = function (args)
    local on = arrayIndexOfStrI(args, '-on')
    local off = arrayIndexOfStrI(args, '-off')

    if on then
        windower.ffxi.toggle_walk(true)
    elseif off then
        windower.ffxi.toggle_walk(false)
    else
        windower.ffxi.toggle_walk()
    end
end

handlers['buffs'] = function(args)
    local player = windower.ffxi.get_player()
    local buffs = player and player.buffs

    if type(buffs) == 'table' and #buffs > 0 then
        local message = '\n' .. text_cornsilk('\nMy Active Buffs\n')

        for i, id in ipairs(buffs) do
            local buff = resources.buffs[id]
            if buff then
                message = message .. ' %s (%s)\n':format(
                    text_buff(buff.name),
                    text_number(id)
                )
            end

            if message:len() > 450 then
                writeMessage(message)
                message = '\n'
            end
        end

        if message:len() > 1 then
            writeMessage(message)
        end
    else
        writeMessage('No active buffs were found.')
    end

end

handlers['mobbuffs'] = function(args)
    local mobs = actionStateManager:getBuffedMobs()
    local limit = arrayIndexOfStrI(args, '-limit') or arrayIndexOfStrI(args, '-l')
    if limit then
        limit = args[limit + 1]
        if type(limit) == 'string' then
            limit = string.lower(limit)
        end
    end

    if #mobs > 0 then
        local message = '\n' .. text_cornsilk('\nTracked Mob Buffs\n')

        for i, id in ipairs(mobs) do
            local data = actionStateManager:getBuffInfoForMob(id)
            if 
                data and
                data.details and
                data.mob
            then
                local mob = data.mob
                local mobcol = mob.spawn_type == SPAWN_TYPE_MOB and text_magenta or text_green
                local type = 
                    (isMobPlayer(mob) and 'Player') or
                    ((mob.spawn_type == SPAWN_TYPE_TRUST) and 'Trust')
                    or 'Mob'
                local t = windower.ffxi.get_mob_by_target('bt') or windower.ffxi.get_mob_by_target('t')
                local is_my_bt = t and t.id == mob.id

                if
                    not limit or (
                        (is_my_bt or limit ~= 'bt') and
                        (mob.spawn_type == SPAWN_TYPE_TRUST or limit ~= 'trust') and
                        (mob.spawn_type == SPAWN_TYPE_MOB or limit ~= 'mob')
                    )
                then

                    -- Mob header
                    message = message .. 
                        '  %s%s / %s (%s)\n':format(
                            mobcol(mob.name),
                            is_my_bt and '**' or '',
                            text_number('%03X':format(mob.index)),
                            type
                        )

                    -- Mob buffs list
                    for buffId, info in pairs(data.details) do
                        local buff = resources.buffs[buffId]
                        local actor = info.actor
                        local actorcol = (actor and (isMobPlayer(actor) or actor.spawn_type == SPAWN_TYPE_TRUST or actor.spawn_type == SPAWN_TYPE_PET)) and text_green or text_magenta
                        local actortype = '???'
                        if info.byMe then
                            actortype = 'Me'
                        elseif actor then
                            if isMobPlayer(actor) then actortype = 'Player'
                            elseif actor.spawn_type == SPAWN_TYPE_PET then actortype = 'Pet'
                            elseif actor.spawn_type == SPAWN_TYPE_TRUST then actortype = 'Trust'
                            elseif actor.spawn_type == SPAWN_TYPE_MOB then actortype = 'Mob'
                            end
                        end

                        message = message ..
                            '    %s applied by %s (%s): %s\n':format(
                                text_buff(buff.name),
                                actorcol(actor and actor.name or '???'),
                                actortype,
                                info.timer and info.timer > 0 and pluralize('%d':format(info.timer), 'second', 'seconds') or text_cornsilk('--')
                            )
                    end

                    if message:len() > 450 then
                        writeMessage(message)
                        message = '\n'
                    end
                end
            end
        end

        if message:len() > 1 then
            writeMessage(message)
        end
    else
        writeMessage('No actively tracked mob buffs were found.')
    end
end
handlers['mb'] = handlers['mobbuffs']

handlers['equipment'] = function(args)
    local slot = arrayIndexOfStrI(args, '-slot') or arrayIndexOfStrI(args, '-s')
    if not slot then return equipmentCommand(args) end
    slot = type(slot) == 'number' and args[slot + 1] or nil

    local verbose = arrayIndexOfStrI(args, '-verbose') or arrayIndexOfStrI(args, '-v')

    if slot then
        local equipment = inventory.find_equipment_in_slot(slot)
        if equipment then
            writeMessage('Found %s equipped in %s with %s!':format(
                text_item(equipment.name),
                text_gearslot(equipment.slot),
                pluralize(equipment.augments and #equipment.augments or 0, 'augment', 'augments')
            ))

            if equipment.augments and #equipment.augments > 0 then
                writeMessage('    Augments:')
                for i, augment in ipairs(equipment.augments) do
                    writeMessage('      %s. %s':format(text_number(i), text_item(augment)))
                end
            end

            if verbose then
                writeMessage('    Details:')
                writeMessage('      Name: %s':format(text_item(equipment.name)))
                writeMessage('      Bag: %s / %s':format(text_item(equipment.bagName), text_number(equipment.bagId)))
                writeMessage('      Item id: %s':format(text_number(equipment.id)))
                writeMessage('      Local id: %s':format(text_number(equipment.localId)))
            end
        end
    end
end

handlers['cancelbuff'] = function(args)
    local index = 
        arrayIndexOfStrI(args, '-name') or
        arrayIndexOfStrI(args, '-names') or
        arrayIndexOfStrI(args, '-buff') or
        arrayIndexOfStrI(args, '-buffs') or
        arrayIndexOfStrI(args, '-n') or
        arrayIndexOfStrI(args, '-b')
    
    local names = table.unpack(args, index + 1, #args)

    if #names > 0 then
        local context = actionStateManager:getContext()
        local num_queued = context.cancelBuff(names)

        if num_queued then
            writeMessage('Successfully queued %s for cancellation!':format(pluralize(num_queued, 'buff', 'buffs')))
            return
        end
    end

    writeWarning('No buffs were queued for cancellation.')
end
handlers['cb'] = handlers['cancelbuff']

local BagsById = 
{
    [0] = { field = "inventory" },
    [8] = { field = "wardrobe" },
    [10] = { field = "wardrobe2" },
    [11] = { field = "wardrobe3" },
    [12] = { field = "wardrobe4" },
    [13] = { field = "wardrobe5" },
    [14] = { field = "wardrobe6" },
    [15] = { field = "wardrobe7" },
    [16] = { field = "wardrobe8" },
}

handlers['exp'] = function (args)
    -- local player = windower.ffxi.get_player()
    -- local buffs = player.buffs

    -- local commitment = tableFirst(resources.buffs:en('Commitment'))
    -- if commitment then
    --     local index = arrayIndexOf(buffs, commitment.id)
    --     if index == nil then
    --         local items = windower.ffxi.get_items()

    --         local ring1lid = items.equipment['ring1']
    --         local ring1bag = items.equipment['ring1_bag']

    --         local ring2lid = items.equipment['ring2']
    --         local ring2bag = items.equipment['ring2_bag']

    --     end
    -- end

    writeMessage('lang: ' .. (globals.language or ''))

    local spellName = 'Refresh'

    spellName = string.lower(spellName)

    local refresh = tableFirst(resources.spells, function (s) return string.lower(s.en) == spellName end)
    if refresh then
        writeMessage('Refresh found with id: ' .. refresh.id)
    else
        writeMessage('Refresh not found!')
    end
end

handlers['colortest'] = function (args)
    local color = tonumber(args[1])
    if color then
        writeMessage(colorize(color, string.format('Color %03d', color), Colors.default))
    end

    local maxColor = 252
    local line = ''
    for color = 1, maxColor do
        line = line .. colorize(color, string.format('%03d ', color), Colors.default)
        if (color % 12) == 0 or color == maxColor then
            writeMessage(line)
            line = ''
        end
    end
end


commands = {}

commands.process = function (command, args)
    command = (command or ''):lower()

    handler = handlers[command]
    if type(handler) == 'function' then
        handler(args)
    else
        writeMessage(string.format('Unknown command: %s', text_error(command)))
    end
end
