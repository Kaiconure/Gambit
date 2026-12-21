-- Windower reports each harbored rune as a separate buff, including duplicates.
local names = {
    [523]='Ignis', [524]='Gelus', [525]='Flabra', [526]='Tellus',
    [527]='Sulpor', [528]='Unda', [529]='Lux', [530]='Tenebrae',
}
local byName = {}
for _,name in pairs(names) do byName[name:lower()]=name end
local resistance = {
    fire='Unda', ice='Ignis', wind='Gelus', earth='Flabra', lightning='Tellus',
    thunder='Tellus', water='Sulpor', light='Tenebrae', darkness='Lux', dark='Lux',
}
local function canonical(name)
    if type(name)=='string' then return byName[name:lower()] end
end

local M = {}
function M.attach(ctx)
    local runes = {}
    ctx.runes = runes
    local function buffs()
        return (ctx.me and ctx.me.buffs) or (ctx.player and ctx.player.buffs) or {}
    end
    function runes.capacity()
        local player=ctx.player or ctx.me or {}
        local level
        if player.main_job=='RUN' or player.main_job_id==22 then
            level=player.main_job_level
        elseif player.sub_job=='RUN' or player.sub_job_id==22 then
            level=player.sub_job_level
        end
        level=level or 0
        return level>=65 and 3 or level>=35 and 2 or level>=5 and 1 or 0
    end
    function runes.active()
        local result={}
        for _,id in ipairs(buffs()) do
            if names[id] then result[#result+1]=names[id] end
        end
        return result
    end
    function runes.count(name)
        local wanted=canonical(name)
        local count=0
        for _,id in ipairs(buffs()) do
            if names[id] and (name==nil or names[id]==wanted) then count=count+1 end
        end
        return count
    end
    function runes.full()
        local capacity=runes.capacity()
        return capacity>0 and runes.count()>=capacity
    end
    function runes.forResistance(element)
        if type(element)=='string' then return resistance[element:lower()] end
    end
    function runes.next(desired)
        ctx.next_rune=nil
        local capacity=runes.capacity()
        if capacity==0 then return end
        if type(desired)=='string' then desired={desired} end
        if type(desired)~='table' or #desired==0 then return end
        -- Validate the whole request before changing any part of the stack.
        for _,name in ipairs(desired) do
            if not canonical(name) then return end
        end
        local available={}
        for _,name in ipairs(runes.active()) do
            available[name]=(available[name] or 0)+1
        end
        local limit=#desired==1 and capacity or math.min(capacity,#desired)
        for i=1,limit do
            local name=canonical(desired[#desired==1 and 1 or i])
            if (available[name] or 0)==0 then
                ctx.next_rune=name
                return name
            end
            available[name]=available[name]-1
        end
    end
end
return M
