local elements=require('./lib/skillchain-elements')
local helix={
    Fire={'Pyrohelix','Firestorm'}, Ice={'Cryohelix','Hailstorm'},
    Wind={'Anemohelix','Windstorm'}, Earth={'Geohelix','Sandstorm'},
    Lightning={'Ionohelix','Thunderstorm'}, Water={'Hydrohelix','Rainstorm'},
    Light={'Luminohelix','Aurorastorm'}, Dark={'Noctohelix','Voidstorm'},
}
local M={}

function M.attach(context,state)
    local choice
    -- Retry only the same spell on a later closure. An unknown outcome,
    -- another caster or a confirmed burst keeps normal overwrite protection.
    local function permission(target,chain,options)
        if options.overwrite then return true end
        local info=state:getBuffInfoForMob(target)
        for _,id in ipairs(info.buffs) do
            if id==186 then
                local detail=info.details[id]
                local hit=detail and detail.byMe and detail.helix
                if hit and hit.burst==false and hit.spell and chain.time>hit.time
                    and hit.damage<(options.retry_unbursted_below or 0) then
                    return true,hit.spell
                end
                return false
            end
        end
        return true
    end
    context.selectHelixBurst=function(options)
        choice=nil
        local target,chain=context.bt,context.skillchain
        if not target or not chain or not chain.mob or chain.mob.id~=target.id then return end
        local allowed,retry=permission(target,chain,options)
        if not allowed then return end
        local best
        for _,element in ipairs(elements[chain.name] or {}) do
            local family,storm=helix[element][1],helix[element][2]
            -- A learned II that is cooling down or too expensive is different
            -- from a spell the player has yet to unlock.
            local tierII=family..' II'
            local request=family
            if not options.force_tier_down then
                if options.allow_tier_down then
                    request='ready:'..family
                elseif context.knowsSpell(tierII) then
                    request=tierII
                end
            end
            if context.canUseSpell(request) and (not retry or context.spell.name==retry) then
                local rank=context.spell.name==tierII and 2 or 1
                if options.prefer_weather then
                    if context.hasBuff(storm) then rank=rank+4
                    elseif context.weather_element==element then rank=rank+2 end
                end
                if not best or rank>best.rank then
                    best={rank=rank,spell=context.spell,recast=context.spell_recast,element=element,target=target}
                end
            end
        end
        if not best then return end
        choice=best
        context.spell,context.spell_recast=best.spell,best.recast
        return true
    end

    context.castHelixBurst=function(options)
        local cast=choice
        choice=nil
        if not cast then return false end
        local target=cast.target
        -- Equipment swaps and Ebullience can span another closure. Accept a
        -- newer compatible chain on the same mob, never a stale window.
        local function valid()
            local chain=state:getSkillchain(target)
            if not chain or os.clock()-chain.time>options.max_skillchain_age then return false end
            local allowed,retry=permission(target,chain,options)
            if not allowed or (retry and cast.spell.name~=retry) then return false end
            for _,element in ipairs(elements[chain.name] or {}) do
                if element==cast.element then return true end
            end
            return false
        end
        if not valid() then return false end
        if options.debug_timing then context.beginSpellTiming() end
        if options.use_ebullience and context.hasDarkArts()
            and context.skillchain_age<=options.ebullience_max_skillchain_age
            and not context.hasBuff('Ebullience') and context.canUseAbility('Ebullience') then
            context.useAbility(context.me,nil,valid)
            if not valid() then return false end
        end
        context.log('Attempting Helix burst',cast.spell.name,'on',target.name)
        return context.useSpell(target,cast.spell,false,valid)
    end
end

return M
