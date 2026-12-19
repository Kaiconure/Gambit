-- Separate from the action context so settings reloads don't erase observations.
local M = {}
local families = require('./meta/spell-families')
local ranks, groups, byName, byId, statuses = {}, {}, {}, {}, {}
local records, durations, offset = {}, {}, nil
local trusts = {}
local MIRACLE_CHEER = 22249
local sampleLifetime = 30*60
for key, names in pairs(families) do
    for i, name in ipairs(names) do
        ranks[name], groups[name] = #names-i+1, key
    end
end

function M.init(res)
    for id, spell in pairs(res.spells) do
        local status = spell.status
        if spell.type == 'BardSong' and status and status >= 195 and status <= 222 and status ~= 217 then
            local name = spell.en
            local tier = ranks[name] or 1
            -- Carols share a buff across elements. The two Etude tiers
            -- are parallel blocks of seven stats in the spell resources.
            local group = groups[name] or name
            if status == 215 then
                group = 'etude'..((id-424)%7)
                if id >= 431 then tier = 2 end
            end
            local info = {name=name, element=spell.element, duration=spell.duration, family=res.buffs[status].en,
                status=status, tier=tier, group=group}
            byName[name:lower()], byId[id] = info, info
            statuses[status] = info.family
        end
    end
end

function M.reset()
    records, durations, offset = {}, {}, nil
    trusts = {}
end

local function unknown(status)
    return {status=status, family=statuses[status], confidence='unknown'}
end

local function earliest(list)
    local first, tied
    for _, song in ipairs(list) do
        if not song.expires then return end
        if not first or song.expires < first.expires then
            first, tied = song, false
        elseif first.expires == song.expires then tied = true end
    end
    if not tied then return first end
end

-- Trusts have no complete buff snapshot. Keep individual cast instances
-- alongside the state manager's one-entry-per-status observations.
local function validateTrust(id,mob,now)
    local trust=trusts[id]
    if not trust then return end
    if mob and mob.valid_target~=false and (mob.hpp==0 or mob.status==2 or mob.status==3
        or mob.spawn_type~=SPAWN_TYPE_TRUST or mob.index~=trust.index or mob.name~=trust.name
        or (trust.owner and mob.owner_index and mob.owner_index>0 and mob.owner_index~=trust.owner)) then
        records[id],trusts[id]=nil,nil
        return
    end
    local list=records[id]
    for i=#list,1,-1 do
        local song=list[i]
        local deadline=song.expires or song.trustDeadline
        if deadline and deadline<=now then
            trust.expired[song.status]=deadline
            table.remove(list,i)
        end
    end
    return trust
end

function M.trustBuffs(mob,observed,now)
    local trust=validateTrust(mob.id,mob,now)
    if not trust then return observed end
    local result={}
    for _,status in ipairs(observed) do
        if not trust.managed[status] then result[#result+1]=status end
    end
    for _,song in ipairs(records[mob.id]) do result[#result+1]=song.status end
    return result
end

function M.removeTrustEffect(id,status,now)
    if not trusts[id] then return end
    if not status then
        records[id],trusts[id]=nil,nil
        return
    end
    local trust=validateTrust(id,nil,now)
    if not trust.managed[status] then return end
    -- A delayed wear-off message can confirm an expiry already processed.
    if trust.expired[status] and now-trust.expired[status]<=3 then
        trust.expired[status]=nil
        return
    end
    local list=records[id]
    local remove,deadline
    for i,s in ipairs(list) do
        local expiry=s.expires or s.trustDeadline
        if s.status==status and (not remove or expiry<deadline) then remove,deadline=i,expiry end
    end
    if not remove then return end
    table.remove(list,remove)
    for _,s in ipairs(list) do
        if s.status==status then
            if deadline-now<=3 then
                if s.name then s.confidence='inferred' end
            else
                -- An early dispel identifies the family but not the lost tier.
                s.name,s.tier,s.caster,s.cast,s.confidence=nil,nil,nil,nil,'unknown'
            end
        end
    end
end

local function instrumentId(ffxi)
    if not ffxi or not ffxi.get_items then return end
    local gear = ffxi.get_items('equipment')
    if not gear or type(gear.range_bag)~='number' or gear.range_bag<0
        or type(gear.range)~='number' or gear.range<=0 then return end
    local item = ffxi.get_items(gear.range_bag,gear.range)
    if item and item.id and item.id>0 then return item.id end
end

local function castProfile(actor,player,info,ffxi)
    local key = tostring(actor)
    if actor~=player.id then return key end
    local instrument = instrumentId(ffxi)
    key = key..'/'..tostring(instrument)..'/'..tostring(info.duration)
    local buffs = {}
    for _, id in pairs(player.buffs or {}) do buffs[id]=true end
    for _, id in ipairs({52,231,348,499}) do
        if buffs[id] then key=key..'/'..id end
    end
    return key,instrument
end

-- Only actual self timers populate this cache. Cross-song predictions are
-- kept separate from expires so they cannot identify a lost song.
local function estimate(cast,info,instrument)
    local samples = durations[cast.profile] or {}
    local values = {}
    for name,sample in pairs(samples) do
        if cast.time-sample.time<=sampleLifetime then
            if name==info.name then return sample.duration end
            values[#values+1]=sample.duration
        end
    end
    if instrument==MIRACLE_CHEER then return nil,900 end
    if instrument and info.duration and #values>0 then
        table.sort(values)
        local middle=math.floor((#values+1)/2)
        return nil,(values[middle]+values[#values-middle+1])/2
    end
end

-- Only successful recipients share a cast. A self timer can therefore supply
-- an estimate for the other recipients even if their buff packets arrive first.
function M.observe(action, player, party, now, ffxi)
    local info = byId[action.param]
    if action.category ~= 4 or not info or not player then return end
    local members = {[player.id]=true}
    for i=1,5 do
        local p = party['p'..i]
        if p and p.mob and p.mob.id then members[p.mob.id] = p.mob end
    end
    local profile,instrument = castProfile(action.actor_id,player,info,ffxi)
    local cast = {profile=profile, time=now, miracle=instrument==MIRACLE_CHEER}
    local duration,prediction = estimate(cast,info,instrument)
    for _, target in ipairs(action.targets or {}) do
        if members[target.id] then
            for _, result in ipairs(target.actions or {}) do
                local msg = (result.message or 0) % 32768
                if (msg == 230 or msg == 266) and result.param == info.status then
                    local mob=members[target.id]
                    local isTrust=type(mob)=='table' and mob.spawn_type and mob.spawn_type==SPAWN_TYPE_TRUST
                    if isTrust then
                        local trust=validateTrust(target.id,mob,now) or {
                            index=mob.index,name=mob.name,managed={},expired={},
                            owner=mob.owner_index and mob.owner_index>0 and mob.owner_index or nil}
                        trusts[target.id]=trust
                        trust.managed[info.status]=true
                        trust.expired[info.status]=nil
                    end
                    local list = records[target.id] or {}
                    records[target.id] = list
                    for i=#list,1,-1 do
                        if list[i].name == info.name and list[i].caster == action.actor_id then
                            table.remove(list,i)
                        end
                    end
                    list[#list+1] = {name=info.name, family=info.family, status=info.status,
                        tier=info.tier, caster=action.actor_id, cast=cast, confidence='observed',
                        trustDeadline=isTrust and now+(instrument==MIRACLE_CHEER and 900 or info.duration or 120) or nil,
                        expires=duration and now+duration, prediction=prediction and now+prediction,
                        estimated=true, pending=true}
                    break
                end
            end
        end
    end
end

local function timer(song, expiry)
    song.expires, song.estimated, song.prediction = expiry, false, nil
    if not song.cast or not expiry then return end
    local duration = expiry-song.cast.time
    if duration < 20 or duration > 3600 then return end
    song.cast.measured = true
    local samples = durations[song.cast.profile] or {}
    durations[song.cast.profile] = samples
    samples[song.name] = {time=song.cast.time,duration=duration}
    for _, list in pairs(records) do
        for _, other in ipairs(list) do
            if other ~= song and other.cast == song.cast then
                other.expires,other.prediction = expiry,nil
            end
        end
    end
end

-- Prefer exact deadlines, then tolerate the same clock jitter as 0x037.
-- Only accept a match when neither side has another possible partner.
local clockTolerance = 3
local function matchTimers(old,status,slots,out)
    local matched = {}
    for _, tolerance in ipairs({0,clockTolerance}) do
        local choices, counts = {}, {}
        for _, song in ipairs(old) do
            if song.status==status and song.expires and not song.estimated and not matched[song] then
                for i, expiry in ipairs(slots) do
                    if expiry and math.abs(expiry-song.expires)<=tolerance then
                        counts[song]=(counts[song] or 0)+1
                        if choices[i]==nil then choices[i]=song else choices[i]=false end
                    end
                end
            end
        end
        for i=#slots,1,-1 do
            local song=choices[i]
            if song and counts[song]==1 then
                local expiry=table.remove(slots,i)
                if expiry~=song.expires then timer(song,expiry) end
                matched[song]=true
                out[#out+1]=song
            end
        end
        if #slots==0 then break end
    end
    return matched
end

-- Match unchanged self timers before assigning a new timer to a fresh cast.
-- A party snapshot has counts only. Never guess after an unexplained loss.
function M.sync(id, buffs, times, now)
    if trusts[id] then return end
    local old, groups, out = records[id] or {}, {}, {}
    local recent
    for _, s in ipairs(old) do
        if s.pending then recent = true end
    end
    for i, status in pairs(buffs) do
        if statuses[status] then
            local g = groups[status] or {}
            groups[status] = g
            g[#g+1] = (times and times[i]) or false
        end
    end
    for status, slots in pairs(groups) do
        local candidates, fresh = {}, {}
        local timed = times ~= nil
        if timed then
            for _, expiry in ipairs(slots) do
                if not expiry then timed=false break end
            end
        end
        local matched = timed and matchTimers(old,status,slots,out) or {}
        for _, s in ipairs(old) do
            if s.status == status and not matched[s] then
                if s.pending then fresh[#fresh+1] = s
                elseif not timed or not s.expires or s.estimated then candidates[#candidates+1] = s end
            end
        end
        for i=#fresh,1,-1 do
            local s = fresh[i]
            if #slots > 0 then
                if times and #slots == 1 and i == 1 and slots[1] then timer(s,slots[1]) end
                s.pending = nil
                out[#out+1] = s
                table.remove(slots)
            end
        end
        if #candidates > #slots and #slots > 0 then
            local lost = earliest(candidates)
            if lost and #candidates == #slots+1 and (recent or math.abs(lost.expires-now)<=3) then
                for i,s in ipairs(candidates) do
                    if s == lost then table.remove(candidates,i) break end
                end
                for _, s in ipairs(candidates) do
                    if s.name then s.confidence='inferred' end
                end
            else candidates = {} end
        end
        for i, expiry in ipairs(slots) do
            local s = candidates[i] or unknown(status)
            if expiry and (#slots == 1 or not s.name) then timer(s,expiry) end
            out[#out+1] = s
        end
    end
    records[id] = #out > 0 and out or nil
end

-- The game sends a wrapping 60 Hz clock in 0x037 and absolute buff
-- deadlines in 0x063 subtype 9. See GearSwap's packet_parsing.lua.
function M.packet(id, data, player, now)
    if id == 0x037 and #data >= 68 then
        local sample = now - ((data:unpack('I',65)*60-data:unpack('I',61)) % 4294967296)/60
        if not offset or math.abs(sample-offset)>clockTolerance then offset = sample end
    elseif id == 0x063 and #data >= 200 and data:byte(5)==9 and player then
        local buffs, times = {}, offset and {}
        for i=1,32 do
            buffs[i] = data:unpack('H',7+i*2)
            if times and statuses[buffs[i]] then
                local left = (data:unpack('I',69+i*4)/60+offset-now) % (4294967296/60)
                if left < 3600 then times[i] = now+left end
            end
        end
        M.sync(player.id,buffs,times,now)
    end
end

function M.tick(player, party, now)
    if not player then return end
    local present, unresolved = {[player.id]=true}, {}
    local count=1
    for i=1,5 do
        local p = party['p'..i]
        if p then
            count=count+1
            local id=(p.mob and p.mob.id) or p.id
            if id and id>0 then present[id]=p.mob or true
            elseif p.name then unresolved[p.name]=true end
        end
    end
    for id in pairs(records) do
        local trust=trusts[id]
        if trust and (present[id] or unresolved[trust.name] or count<(party.party1_count or 0)) then
            validateTrust(id,type(present[id])=='table' and present[id] or nil,now)
        elseif not present[id] then records[id],trusts[id]=nil,nil end
    end
    local list = records[player.id] or {}
    for _, s in ipairs(list) do
        if s.pending and now-s.cast.time < 2 then return end
    end
    if player.buffs then M.sync(player.id,player.buffs,nil,now) end
end

function M.active(member, now)
    validateTrust(member.id,nil,now)
    local list = {}
    for _, s in ipairs(records[member.id] or {}) do
        local deadline = s.expires or (s.prediction and s.prediction>now and s.prediction)
        list[#list+1] = {name=s.name, family=s.family, status=s.status, tier=s.tier,
            caster=s.caster, confidence=s.confidence, estimated=s.estimated,
            miracle_profile=s.cast and s.cast.miracle and s.cast.profile or nil,
            cast_time=s.cast and s.cast.time, measured=s.cast and s.cast.measured,
            display_only=s.prediction~=nil,
            remaining=deadline and math.max(0,math.ceil(deadline-now)) or nil}
    end
    -- A snapshot can arrive before we have observed any casts. Keep the
    -- family count available to actions without inventing a spell or timer.
    if member.buffs and not records[member.id] then
        for _, status in ipairs(member.buffs) do
            if statuses[status] then list[#list+1]=unknown(status) end
        end
    end
    table.sort(list,function(a,b)
        local left,right = a.remaining or math.huge,b.remaining or math.huge
        if left == right then return (a.name or a.family)<(b.name or b.family) end
        return left<right
    end)
    return list
end

function M.lines(party, colors)
    local lines = {}
    for i=0,5 do
        local p = party['p'..i]
        if p and p.mob then
            local labels = {}
            for _, s in ipairs(M.active(p.mob,os.time())) do
                local label = s.name or (s.family..' ?')
                if s.confidence=='inferred' then label = label..'?' end
                if colors then
                    if s.remaining and s.remaining<=15 then
                        label=colors.color_red(label)
                    elseif s.confidence~='observed' then
                        label=colors.color_yellow(label)
                    else
                        label=colors.color_element(M.lookup(s.name))
                    end
                end
                if s.remaining then
                    local time=(s.estimated and '~' or '')..s.remaining..'s'
                    label=label..' '..(colors and colors.color_number(time) or time)
                end
                labels[#labels+1]=label
            end
            local name=p.name or p.mob.name
            if colors then name=colors.color_party_member(name) end
            lines[#lines+1]=name..'  '..(#labels>0 and table.concat(labels,' / ') or '-')
        end
    end
    return lines
end

function M.lookup(name)
    return byName[name:lower()]
end

return M
