-- Self buff notifications from Windower, independent of automation enablement.
local copy=require('./lib/variable-values').copy
local references=require('./lib/equipment/references')
local inventory=require('./lib/inventory')
local buffs={}

local function activeSet(gear,key)
    local entry=gear[key]
    return entry and entry.active
end

local function appendGear(slots,set,getVar,eligible,key,condition)
    if not set then return end
    for slot,value in pairs(set) do
        local id=type(slot)=='string' and inventory.get_slot_id_by_name(slot)
        if id and (not eligible or eligible[id]) then
            local piece=references.resolve(value,getVar)
            if piece~=nil then
                local nested=type(piece)=='table' and (piece.equipment or piece.item or piece.gear or piece.name)
                local choices=type(piece)=='table' and #piece>0 and piece
                    or type(nested)=='table' and nested or {piece}
                local name=inventory.get_slot_name_by_id(id)
                local candidates=slots[name] or {}
                slots[name]=candidates
                for _,choice in ipairs(choices) do
                    local item=type(choice)=='string' and {name=choice} or copy(choice)
                    if key then
                        item.buff_gear_key=key
                        item.lock_when=item.lock_when or {}
                        table.insert(item.lock_when,1,condition)
                    end
                    candidates[#candidates+1]=item
                end
            end
        end
    end
end

local function releasedSlots(context,event,current,session)
    local owned=session and session.buffGearSlots and session:buffGearSlots()
    if not owned then return end
    local id=not context.arrayContains(current,event.id) and tostring(event.id)
    local name=event.name_lower
    if name and context.hasBuff('not-strict',name) then name=nil end
    local released={}
    for slot,key in pairs(owned) do
        if key==id or key==name then released[slot]=true end
    end
    return released
end

local function restoreDefaults(slots,released,gear,context,event,session)
    local me=context.me
    local base=me and (me.is_engaged and gear.battle or me.is_idle and gear.idle)
    if not base then return end
    if #base>0 then base=context.sanitizeEquipmentList(false,base) end
    local defaults=copy(released)
    for slot in pairs(session.planned) do defaults[slot]=nil end
    for _,buff in pairs({gear.buffs[event.name_lower],gear.buffs[tostring(event.id)]}) do
        for slot,piece in pairs(buff.removed or {}) do
            -- Honor explicit removal gear even if the requested item is already equipped.
            if type(slot)=='number' and type(piece)=='table' then slot=piece.slot end
            local id=type(slot)=='string' and inventory.get_slot_id_by_name(slot)
            if id then defaults[id]=nil end
        end
    end
    appendGear(slots,base,context.getVar,defaults)
end

function buffs.equipActiveGear(context,event,phase,resources,session)
    local gear=context.vars.gear
    local configured=gear and gear.buffs
    if not configured or next(configured)==nil then return end
    local buffEvent=event.kind=='buff'
    if buffEvent and not activeSet(configured,tostring(event.id))
        and not activeSet(configured,event.name_lower) then return end
    local current=context.player and context.player.buffs or {}
    local slots={}
    local released
    local function addId(id)
        local key=tostring(id)
        local set=activeSet(configured,key)
        if set then appendGear(slots,set,context.getVar,released,key,('arrayContains(player.buffs, %d)'):format(id)) end
    end
    local function addName(name)
        local set=activeSet(configured,name)
        if set then appendGear(slots,set,context.getVar,released,name,('hasBuff(\'not-strict\', %q)'):format(name)) end
    end
    if buffEvent and phase=='added' then
        if not context.arrayContains(current,event.id) then return end
        addId(event.id)
        addName(event.name_lower)
    else
        if buffEvent then
            released=releasedSlots(context,event,current,session)
            if not released or not next(released) then return end
        end
        local seenIds,seenNames={},{}
        for _,id in ipairs(current) do
            if not seenIds[id] then addId(id); seenIds[id]=true end
        end
        for _,id in ipairs(current) do
            local resource=resources and resources[id]
            local name=resource and resource.en and resource.en:lower()
            if name and not seenNames[name] then addName(name); seenNames[name]=true end
        end
        -- Remaining active buffs are tried before the normal state gear for each released slot.
        if released then restoreDefaults(slots,released,gear,context,event,session) end
    end
    if next(slots) then return context.equipMany(slots) end
end

function buffs.attach(service,listen)
    local deps=service.deps
    local function emit(id,phase)
        if not service.runtime or type(id)~='number' or id<0 or id%1~=0 then return end
        local player=deps.windower.ffxi.get_player()
        if not player then return end
        local resource=deps.resources.buffs and deps.resources.buffs[id]
        local name=resource and resource.en
        service.runtime:observe({kind='buff',id=id,name=name,name_lower=name and name:lower(),
            actor_id=player.id},phase)
    end
    listen('gain buff',function(id) emit(id,'added') end)
    listen('lose buff',function(id) emit(id,'removed') end)
end
return buffs
