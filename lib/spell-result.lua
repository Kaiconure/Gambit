local copy=require('./lib/variable-values').copy
local cureSpell=require('./lib/cure-spell')
local Result={}
local damageMessages={[2]=true,[252]=true,[264]=true,[265]=true}
local recoveryMessages={[7]=true,[263]=true}

local function canBeAbsorbed(spell,mob)
    local targets=spell and spell.targets
    if not targets or not targets.Enemy or cureSpell(spell) then return false end
    if mob and mob.spawn_type then return mob.spawn_type==16 end
    return not (targets.Self or targets.Party or targets.Ally or targets.Player)
end

function Result.targets(targets,spell,ffxi)
    local results={}
    for _,target in ipairs(targets or {}) do
        local result={target_id=target.id,messages={},effects={}}
        local absorbs
        for _,detail in ipairs(target.actions or {}) do
            local message=(tonumber(detail.message) or 0)%32768
            local amount=type(detail.param)=='number' and detail.param or nil
            local effect={message=message,param=amount}
            result.messages[#result.messages+1]=message
            result.effects[#result.effects+1]=effect
            local kind
            if damageMessages[message] then kind='damage'
            elseif recoveryMessages[message] then
                if absorbs==nil then absorbs=canBeAbsorbed(spell,ffxi.get_mob_by_id(target.id)) end
                kind=absorbs and 'absorbed_amount' or 'healing'
            end
            if kind and amount then
                result[kind]=(result[kind] or 0)+amount
                result.amount=(result.amount or 0)+amount
            end
        end
        result.absorbed=(result.absorbed_amount or 0)>0
        result.dealt_damage=(result.damage or 0)>0
        results[#results+1]=result
    end
    return results
end

function Result.find(results,targetId)
    for _,result in ipairs(results or {}) do
        if result.target_id==targetId then return result end
    end
end

function Result.apply(event,results,targetId)
    event.results=copy(results or {})
    local result=Result.find(event.results,targetId)
    event.amount=result and result.amount
    event.damage=result and result.damage
    event.dealt_damage=result and result.dealt_damage or false
    event.healing=result and result.healing
    event.absorbed=result and result.absorbed or false
    event.absorbed_amount=result and result.absorbed_amount
end

return Result
