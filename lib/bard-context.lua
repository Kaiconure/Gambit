local songs = require('./lib/bard-songs')
local M = {}

local function matches(s, query)
    return not query or s.family:lower()==query:lower() or (s.name and s.name:lower()==query:lower())
end

function M.attach(ctx, clock)
    clock = clock or os.time
    local function config()
        return (ctx.vars and ctx.vars.bardic) or {}
    end
    local function capacity()
        local max = math.floor(tonumber(config().max_songs) or 2)
        return max + (ctx.hasEffect('Clarion Call') and 1 or 0)
    end
    ctx.activeSongs = function(member)
        return songs.active(member or ctx.me,clock())
    end
    ctx.songCount = function(member, query)
        local n = 0
        for _, s in ipairs(ctx.activeSongs(member)) do
            if matches(s,query) then n=n+1 end
        end
        return n
    end
    ctx.hasSong = function(member, query)
        return ctx.songCount(member,query)>0
    end
    ctx.songTier = function(member, query)
        local highest
        for _, s in ipairs(ctx.activeSongs(member)) do
            if matches(s,query) and s.tier then highest=math.max(highest or 0,s.tier) end
        end
        return highest
    end
    ctx.songRemaining = function(member, query)
        local left
        for _, s in ipairs(ctx.activeSongs(member)) do
            if matches(s,query) then
                if not s.remaining then return nil end
                left=math.min(left or s.remaining,s.remaining)
            end
        end
        return left
    end
    ctx.songSlotsAvailable = function(member)
        return math.max(0,capacity()-ctx.songCount(member))
    end
    ctx.songWillReplace = function(member)
        local list = ctx.activeSongs(member)
        if #list < capacity() then return nil end
        local first, tied
        for _, s in ipairs(list) do
            if s.display_only or not s.remaining or (s.estimated and s.remaining==0) then return nil end
            if not first or s.remaining < first.remaining then first,tied=s,false
            elseif s.remaining == first.remaining then tied=true end
        end
        if not tied then return first end
    end
    ctx.songNeedsUpgrade = function(member, choice)
        local spell = ctx.resolveSpellChoice(choice)
        local info = spell and songs.lookup(spell.name)
        if not info then return false end
        local tier
        for _, s in ipairs(ctx.activeSongs(member)) do
            if s.name and songs.lookup(s.name).group == info.group then
                tier = math.max(tier or 0,s.tier)
            end
        end
        return tier ~= nil and tier < info.tier
    end

    -- A newly targeted Miracle Cheer song has no self timer. Use cast order
    -- only when older shared casts establish the same order by measured time.
    local function olderSharedSong(active, wanted)
        local oldest
        for _, s in ipairs(active) do
            if s.caster~=ctx.me.id or s.confidence~='observed' or not s.miracle_profile
                or not s.remaining or s.remaining<=0 then return end
            if not oldest or s.cast_time<oldest.cast_time then oldest=s end
        end
        if not oldest or not oldest.measured or wanted[oldest.name] then return end
        local targeted=false
        for _, s in ipairs(active) do
            if s.miracle_profile~=oldest.miracle_profile then return end
            if s~=oldest and s.cast_time==oldest.cast_time then return end
            if s.display_only then
                if not wanted[s.name] then return end
                targeted=true
            elseif s~=oldest and s.remaining<=oldest.remaining then return end
        end
        if targeted then return oldest end
    end

    -- Compare the complete resolved list. A second best:Minuet requests IV
    -- when V is already present, even if the action iterator starts at V.
    ctx.needsSong = function(member, name, desired, mode)
        local info = songs.lookup(name)
        if not info then return false end
        local opts = config().tracking or {}
        local wanted, count = {}, 0
        for _, entry in ipairs(desired) do
            local other = songs.lookup(entry)
            if other and not wanted[entry] then
                wanted[entry] = true
                if other.status == info.status then count=count+1 end
            end
        end
        if opts.enabled == false then
            return not ctx.hasEffect(member,'use-strict',info.status) or ctx.effect_count < count
        end
        local active = ctx.activeSongs(member)
        local same, lower, unknown = 0, false, false
        for _, s in ipairs(active) do
            if s.status == info.status then
                same=same+1
                if s.name == name then
                    local lead = tonumber(opts.refresh_before_expiration) or 15
                    return lead > 0 and not s.display_only and s.caster == ctx.me.id and s.confidence=='observed'
                        and s.remaining ~= nil and s.remaining > 0 and s.remaining <= lead
                end
                if not s.name then unknown=true
                elseif s.tier < info.tier and not wanted[s.name]
                    and songs.lookup(s.name).group == info.group then lower=true end
            end
        end
        if same >= count then
            if opts.upgrade_tiers == false then return false end
            if not lower and not (unknown and opts.allow_uncertain_overwrites) then return false end
        end
        if #active < capacity() then return true end
        local victim = ctx.songWillReplace(member)
        if not victim and mode=='pianissimo' and member.id~=ctx.me.id and #active==capacity() then
            victim=olderSharedSong(active,wanted)
        end
        if victim and wanted[victim.name] then return false end
        if victim and victim.caster and victim.caster ~= ctx.me.id
            and opts.respect_existing_songs ~= false then return false end
        if not victim or victim.confidence~='observed' then
            return opts.allow_uncertain_overwrites == true
        end
        return true
    end
end

return M
