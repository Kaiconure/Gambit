-- Self buff notifications from Windower, independent of automation enablement.
local copy=require('./lib/variable-values').copy
local references=require('./lib/equipment/references')
local buffs={}

local function activeSet(gear,key)
    local entry=gear[key]
    return entry and entry.active
end

local function appendGear(slots,set,condition,getVar)
    if not set then return end
    for slot,value in pairs(set) do
        if slot~='meta' then
            local piece=references.resolve(value,getVar)
            if piece~=nil then
                local nested=type(piece)=='table' and (piece.equipment or piece.item or piece.gear or piece.name)
                local choices=type(piece)=='table' and #piece>0 and piece
                    or type(nested)=='table' and nested or {piece}
                local candidates=slots[slot] or {}
                slots[slot]=candidates
                for _,choice in ipairs(choices) do
                    local item=type(choice)=='string' and {name=choice} or copy(choice)
                    item.lock_when=item.lock_when or {}
                    table.insert(item.lock_when,1,condition)
                    candidates[#candidates+1]=item
                end
            end
        end
    end
end

function buffs.equipActiveGear(context,event,phase,resources)
    local gear=context.vars.gear and context.vars.gear.buffs
    if not gear or next(gear)==nil then return end
    local current=context.player and context.player.buffs or {}
    local slots={}
    local function addId(id)
        local set=activeSet(gear,tostring(id))
        if set then appendGear(slots,set,('arrayContains(player.buffs, %d)'):format(id),context.getVar) end
    end
    local function addName(name)
        local set=activeSet(gear,name)
        if set then appendGear(slots,set,('hasBuff(\'not-strict\', %q)'):format(name),context.getVar) end
    end
    if event.kind=='buff' and phase=='added' then
        if not activeSet(gear,tostring(event.id)) and not activeSet(gear,event.name_lower) then return end
        if not context.arrayContains(current,event.id) then return end
        addId(event.id)
        addName(event.name_lower)
    else
        -- If a lock just expired, give other active buffs a chance to claim its slot.
        if event.kind=='buff' and not activeSet(gear,tostring(event.id))
            and not activeSet(gear,event.name_lower) then return end
        local seenIds,seenNames={},{}
        for _,id in ipairs(current) do
            if not seenIds[id] then addId(id); seenIds[id]=true end
        end
        for _,id in ipairs(current) do
            local resource=resources and resources[id]
            local name=resource and resource.en and resource.en:lower()
            if name and not seenNames[name] then addName(name); seenNames[name]=true end
        end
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
