local selectors = {}
local roleOverrides={}
local mainThread = {}
local waypointScopes = setmetatable({}, {__mode='k'})

function selectors.waypointScopeForThread()
    return waypointScopes[coroutine.running() or mainThread]
end

function selectors.waypointRunners()
    local scope = selectors.waypointScopeForThread()
    return scope and scope.names
end

function selectors.bindWaypointScope(scope)
    waypointScopes[coroutine.running() or mainThread] = scope
end

function selectors.rosterNames(roster, includeAlliance, selfName)
    local names, seen = {}, {}
    local function add(name)
        if type(name) == 'string' and name ~= '' and not seen[name:lower()] then
            seen[name:lower()] = true
            names[#names + 1] = name
        end
    end
    add(selfName)
    for _, prefix in ipairs(includeAlliance and {'p','a1','a2'} or {'p'}) do
        for index = 0, 5 do
            local member = roster[prefix .. index]
            if member then add(member.name) end
        end
    end
    table.sort(names, function(a,b) return a:lower() < b:lower() end)
    return names
end
function selectors.alphabetical(a, b)
    local an = (a.name or ''):lower()
    local bn = (b.name or ''):lower()
    if an == bn then return (a.id or 0) < (b.id or 0) end
    return an < bn
end
local jobs, subJobs = {}, {}
local jobCount = 0
for job in ('WAR MNK WHM BLM RDM THF PLD DRK BST BRD RNG SAM NIN DRG SMN BLU COR PUP DNC SCH GEO RUN'):gmatch('%S+') do
    jobs[job] = true
    subJobs['/' .. job] = job
    jobCount = jobCount + 1
end

local groups = {
    MELEE = 'WAR MNK THF PLD DRK BST SAM NIN DRG BLU PUP DNC RUN',
    MELEE_DPS = 'SAM WAR MNK DRG THF DRK DNC NIN',
    RANGED = 'RNG COR',
    FIGHTER = 'WAR MNK THF PLD DRK BST SAM NIN DRG BLU PUP DNC RUN RNG COR',
    MAGE = 'WHM BLM RDM BRD SMN BLU SCH GEO',
    HEALER = 'WHM RDM SCH',
    NUKER = 'BLM RDM BLU SCH GEO',
    SUPPORT = 'RDM BRD COR SMN DNC SCH GEO',
    TANK = 'PLD NIN RUN',
}
for name, members in pairs(groups) do
    local lookup = {}
    for job in members:gmatch('%S+') do lookup[job] = true end
    groups[name] = lookup
end

-- Plural aliases share the same membership tables as their singular names.
groups.MAGES = groups.MAGE
groups.HEALERS = groups.HEALER
groups.NUKERS = groups.NUKER
groups.TANKS = groups.TANK
groups.FIGHTERS = groups.FIGHTER

-- Membership is static: count each shared table once, and prepare both filename
-- forms so sorting performs only lookups (including aliases and complements).
local groupSizes, inverseNames, groupEntries = {}, {}, {}
local membershipSizes = {}
for name, members in pairs(groups) do
    local count=membershipSizes[members]
    if not count then
        count=0
        for _ in pairs(members) do count=count+1 end
        membershipSizes[members]=count
    end
    local positive=name:lower()
    local inverse='~'..positive
    groupSizes[positive]=count
    groupSizes[inverse]=jobCount-count
    inverseNames[inverse]=true
    groupEntries[#groupEntries+1]={members=members,positive=positive,inverse=inverse}
end

-- Stable filename selectors for automatic job entry points.
function selectors.orderEntryPointGroups(values)
    local positive,inverse={},{}
    local function less(a,b)
        local sa,sb=groupSizes[a] or math.huge,groupSizes[b] or math.huge
        if sa~=sb then return sa<sb end
        return a<b
    end
    for _,name in ipairs(values or {}) do
        local isInverse=inverseNames[name] or (not groupSizes[name] and name:sub(1,1)=='~')
        local list=isInverse and inverse or positive
        list[#list+1]=name
    end
    -- Leader has no fixed job membership: preserve its former alphabetical
    -- position, sorting the job groups around that slot.
    table.sort(positive)
    local leaderIndex
    for index,name in ipairs(positive) do
        if name=='leader' then leaderIndex=index; table.remove(positive,index); break end
    end
    table.sort(positive,less)
    if leaderIndex then table.insert(positive,leaderIndex,'leader') end
    table.sort(inverse,less)
    for _,name in ipairs(inverse) do positive[#positive+1]=name end
    return positive
end

function selectors.entryPointGroups(job, isLeader)
    local result, inverse = {}, {}
    job = (job or ''):upper()
    for _,entry in ipairs(groupEntries) do
        if entry.members[job] then result[#result + 1] = entry.positive
        else inverse[#inverse + 1] = entry.inverse end
    end
    if isLeader then result[#result + 1] = 'leader' end
    for _, name in ipairs(inverse) do result[#result + 1] = name end
    return selectors.orderEntryPointGroups(result)
end

local function parseSelector(target)
    if type(target) ~= 'string' then return nil end
    local key = target:upper()
    local excludeSelf = key:sub(1, 1) == '^'
    if excludeSelf then key = key:sub(2) end
    local base, index = key:match('^(/?[%a_]+)%.(%d+)$')
    if base and (jobs[base] or subJobs[base] or groups[base] or base == 'LEADER') then
        return base, excludeSelf, tonumber(index)
    end
    return key, excludeSelf
end

local function isSelf(context, member)
    local me = context.me
    return member.is_me == true or (me ~= nil and
        (member == me or (me.id ~= nil and member.id == me.id)))
end

local function matches(member, key, group)
    if key == 'LEADER' then return member.is_party_leader == true end
    if subJobs[key] then
        return type(member.sub_job) == 'string' and member.sub_job:upper() == subJobs[key]
    end
    local job = type(member.main_job) == 'string' and member.main_job:upper()
    return job and (job == key or (group and group[job]))
end

local function matchingParty(context, key, group, excludeSelf)
    local matching = {}
    for i = 0, 5 do
        local member = context['p' .. i]
        if member and (not excludeSelf or not isSelf(context, member))
            and matches(member, key, group) then
            matching[#matching + 1] = member
        end
    end
    return matching
end

local function indexedOrder(a, b)
    local aLeader = a.is_party_leader == true
    local bLeader = b.is_party_leader == true
    if aLeader ~= bLeader then return aLeader end
    return selectors.alphabetical(a, b)
end

local function indexedMember(matching, index)
    table.sort(matching, indexedOrder)
    return matching[index]
end

function selectors.indexedPartyTarget(target, context)
    local exclusion = target:sub(1,1) == '~'
    local key, excludeSelf, index = parseSelector(exclusion and target:sub(2) or target)
    if index == nil then return false end
    local member = indexedMember(matchingParty(context, key, groups[key], excludeSelf), index)
    local name = member and (member.name or (member.mob and member.mob.name))
    return true, name and ((exclusion and '~' or '') .. name)
end

function selectors.partyJobIndex(roster)
    local player = roster.me
    local job = player and type(player.main_job) == 'string' and player.main_job:upper()
    if not job or not jobs[job] then return end
    local matching = matchingParty(roster, job)
    table.sort(matching, indexedOrder)
    local only = #matching == 1
    if only then
        for slot = 0, 5 do
            local member = roster['p' .. slot]
            if member and (type(member.main_job) ~= 'string' or not jobs[member.main_job:upper()]) then
                only = nil
                break
            end
        end
    end
    for index, member in ipairs(matching) do
        if isSelf(roster, member) then return index, only end
    end
end

-- Expand jobs/groups from current party context symbols, not raw IPC/trust metadata.
-- Preserve other selectors for the existing name/semantic-marker matcher.
local function resolvePositive(context, targets, allowIndex, sendGroups, ignoreWaypointScope)
    if type(targets) == 'string' then targets = {targets} end
    local result, seen = {}, {}
    local function add(value)
        if type(value) ~= 'string' then return end
        local key = value:lower()
        if not seen[key] then
            seen[key] = true
            result[#result + 1] = value
        end
    end
    for _, target in ipairs(targets or {}) do
        local key, excludeSelf, index = parseSelector(target)
        local group = key and groups[key]
        local names = sendGroups and sendGroups[key]
        if allowIndex then
            if key == 'PARTY' or key == 'ALLIANCE' then
                names = selectors.rosterNames(context, key == 'ALLIANCE')
            elseif key == 'RUNNERS' then
                names = (not ignoreWaypointScope and selectors.waypointRunners()) or {}
            end
        end
        if names then
            local me = context.me and context.me.name
            for _, name in ipairs(names) do
                if not excludeSelf or not me or me:lower() ~= name:lower() then add(name) end
            end
        elseif key == 'PRIMARY_TANK' or key == 'PRIMARY_HEALER' then
            local selectRole = key == 'PRIMARY_TANK' and selectors.primaryTank or selectors.primaryHealer
            local member = selectRole(context)
            if member and (not excludeSelf or not isSelf(context, member)) then
                add(member.name or (member.mob and member.mob.name))
            end
        elseif key and (jobs[key] or subJobs[key] or group or key == 'LEADER') then
            if index == nil or allowIndex then
                local matching = matchingParty(context, key, group, excludeSelf)
                if index ~= nil then
                    local member = indexedMember(matching, index)
                    if member then add(member.name or (member.mob and member.mob.name)) end
                else
                    table.sort(matching, selectors.alphabetical)
                    for _, member in ipairs(matching) do add(member.name or (member.mob and member.mob.name)) end
                end
            end
        else
            add(target)
        end
    end
    return result
end

-- Keep exclusions separate until the caller matches actual members. This lets
-- exclusions remove matches supplied by names, semantic markers, or '*'.
local function resolve(context, targets, allowIndex, sendGroups, ignoreWaypointScope)
    if type(targets) == 'string' then targets = {targets} end
    local positive, negative = {}, {}
    for _, target in ipairs(targets or {}) do
        if type(target) == 'string' and target:sub(1,1) == '~' then
            negative[#negative+1] = target:sub(2)
        else
            positive[#positive+1] = target
        end
    end
    return resolvePositive(context, positive, allowIndex, sendGroups, ignoreWaypointScope),
        resolvePositive(context, negative, allowIndex, sendGroups, ignoreWaypointScope)
end

function selectors.resolve(context, targets)
    return resolve(context, targets, true)
end

-- Resolve party members in selector order without touching context.member/members.
function selectors.orderedMembers(context, targets, ignoreWaypointScope)
    local scope = not ignoreWaypointScope and waypointScopes[coroutine.running() or mainThread]
    local selectionContext = scope and scope.roster or context
    local positive, negative = resolve(selectionContext, targets, true, nil, ignoreWaypointScope)
    local roster, result, seen = {}, {}, {}
    for index = 0, 5 do
        local member = selectionContext['p' .. index]
        if member then roster[#roster+1] = member end
    end
    table.sort(roster, selectors.alphabetical)
    local function matchesName(member, name)
        local key = name:lower()
        return key == '*' or (key == 'me' and isSelf(selectionContext, member))
            or key == (member.name or ''):lower()
            or key == (member.symbol or ''):lower() or key == (member.symbol2 or ''):lower()
    end
    for _, target in ipairs(positive) do
        for _, member in ipairs(roster) do
            local name = member.name or (member.mob and member.mob.name)
            if name and not seen[name:lower()] and matchesName(member, target) then
                local excluded = false
                for _, exclusion in ipairs(negative) do
                    if matchesName(member, exclusion) then excluded = true; break end
                end
                if not excluded then
                    local live = scope and context and context.party1_by_id and context.party1_by_id[member.id]
                    result[#result+1] = live and live.name == name and live or member
                    seen[name:lower()] = true
                end
            end
        end
    end
    return result
end

function selectors.orderedNames(context, targets, ignoreWaypointScope)
    local result = selectors.orderedMembers(context, targets, ignoreWaypointScope)
    for index, member in ipairs(result) do
        result[index] = member.name or member.mob.name
    end
    return result
end

function selectors.partyRoster(context, party, player, jobsByName)
    party = party or context.party or {}
    player = player or context.player or context.me or {}
    local roster = {me=player}
    for index = 0, 5 do
        local key = 'p' .. index
        local member = party[key]
        if member and member.name then
            local mob = member.mob
            local own = member.name == player.name
            local id = (own and player.id) or (mob and mob.id) or member.id
            local old = context[key]
            if old and (old.name ~= member.name or (id and old.id ~= id)) then old = nil end
            local job = jobsByName and jobsByName[member.name]
            local jobSource = own and player or job or old or member
            roster[key] = {name=member.name,id=id,symbol=key,is_me=own,
                main_job=(own and player.main_job) or (job and job.main_job) or (old and old.main_job),
                sub_job=jobSource.sub_job,
                is_party_leader=id ~= nil and id == (party.party1_leader or player.id)}
        end
    end
    if not roster.p0 and player.name then
        roster.p0 = {name=player.name,id=player.id,symbol='p0',is_me=true,
            main_job=player.main_job,sub_job=player.sub_job,is_party_leader=not party.party1_leader or party.party1_leader==player.id}
    end
    return roster
end

function selectors.waypointRunner(options, route)
    if route and route.runner ~= nil then return route.runner end
    return options and options.runner
end

function selectors.waypointLeaderOnly(options, route)
    if route and type(route.leader_only) == 'boolean' then return route.leader_only end
    return options and options.leader_only
end

function selectors.waypointScope(context, options, party, player, jobsByName, route)
    local roster = selectors.partyRoster(context, party, player, jobsByName)
    local targets = selectors.waypointRunner(options, route)
    if targets == nil then targets = selectors.waypointLeaderOnly(options, route) and 'leader' or '*' end
    return {roster=roster,names=selectors.orderedNames(roster,targets,true)}
end

-- Load-time selector matching for the character whose actions are being loaded.
function selectors.matchesPlayer(player, targets, isLeader, senderIsSelf, sendGroups)
    local member = {name=player.name, main_job=player.main_job, sub_job=player.sub_job,
        is_me=senderIsSelf~=false, is_party_leader=isLeader}
    local context = {me=member.is_me and member or nil, p0=member}
    local positive, negative = resolve(context, targets, false, sendGroups)
    local function includes(names)
        for _, name in ipairs(names) do
            local key = name:lower()
            if key == '*' or (key == 'me' and member.is_me) or key == (member.name or ''):lower() then return true end
        end
        return false
    end
    return includes(positive) and not includes(negative)
end

function selectors.order(context, members, targets)
    local positive = selectors.resolve(context, targets)
    local function rank(member)
        for i, name in ipairs(positive) do
            if name == '*' or member.isNameMatch(name:lower()) then return i end
        end
        return math.huge
    end
    table.sort(members, function(a, b)
        local ar, br = rank(a), rank(b)
        if ar ~= br then return ar < br end
        return selectors.alphabetical(a, b)
    end)
    return members
end

local function excluded(context, member, negatives)
    for _, name in ipairs(negatives) do
        local key = name:lower()
        if key == '*' or (key == 'me' and isSelf(context, member)) or
            key == (member.name or (member.mob and member.mob.name) or ''):lower() or
            key == (member.symbol or ''):lower() or key == (member.symbol2 or ''):lower() then
            return true
        end
    end
    return false
end

-- Presence-only check: never modifies the action's member enumeration.
function selectors.partyHasJob(context, targets)
    if type(targets) == 'string' then targets = {targets} end
    local _, negatives = selectors.resolve(context, targets)
    for _, target in ipairs(targets or {}) do
        local key, excludeSelf, index = parseSelector(target)
        local group = key and groups[key]
        if key and (jobs[key] or subJobs[key] or group or key == 'LEADER') then
            local matching = matchingParty(context, key, group, excludeSelf)
            if index ~= nil then
                matching = {indexedMember(matching, index)}
            end
            for _, member in ipairs(matching) do
                if member.is_participant == true and not excluded(context, member, negatives) then return true end
            end
        end
    end
    return false
end

-- Provoke is learned by WAR at level 5, whether WAR is the main or support job.
-- This is intentionally based on shared job information rather than local
-- recast/readiness state so every participant can reach the same decision.
function selectors.hasProvoke(member)
    if type(member)~='table' then return false end
    local main=type(member.main_job)=='string' and member.main_job:upper()
    local sub=type(member.sub_job)=='string' and member.sub_job:upper()
    return (main=='WAR' and (tonumber(member.main_job_level) or 0)>=5)
        or (sub=='WAR' and (tonumber(member.sub_job_level) or 0)>=5)
end

function selectors.isTankCandidate(member)
    if type(member)~='table' then return false end
    -- Trust job combinations describe their behavior only approximately. Use
    -- the explicit role maintained by Trust metadata instead.
    if member.is_trust or member.meta then
        return member.meta and member.meta.tank==true or false
    end
    local main=type(member.main_job)=='string' and member.main_job:upper()
    return main=='PLD' or main=='RUN' or selectors.hasProvoke(member)
end

-- Retain only stable identity for an explicitly selected role. Party member
-- objects are rebuilt as the roster changes, so callers must never rely on the
-- object that happened to be current when the override was assigned.
local function setOverride(role,member)
    if member==nil or member==false then
        roleOverrides[role]=nil
        return true
    end
    if type(member)=='table' and type(member.mob)=='table' then member=member.mob end
    local identity
    if type(member)=='table' then
        identity={id=member.id,name=member.name}
    elseif type(member)=='number' then
        identity={id=member}
    elseif type(member)=='string' and member~='' then
        identity={name=member}
    end
    if not identity or identity.id==nil and identity.name==nil then return false end
    roleOverrides[role]=identity
    return true
end

function selectors.setPrimaryTank(member) return setOverride('tank',member) end
function selectors.setPrimaryHealer(member) return setOverride('healer',member) end

local function overriddenMember(context,role)
    local override=roleOverrides[role]
    if not override then return nil end
    if override.id~=nil then
        for i=0,5 do
            local member=context['p'..i]
            if member and member.id==override.id then
                return member.is_participant==true and member or nil
            end
        end
    end
    if type(override.name)=='string' then
        local name=override.name:lower()
        for i=0,5 do
            local member=context['p'..i]
            if member and type(member.name)=='string' and member.name:lower()==name then
                return member.is_participant==true and member or nil
            end
        end
    end
end

local function hasArt(member,art,addendum)
    for _,id in pairs(member and member.buffs or {}) do
        if id==art or id==addendum then return true end
    end
    return false
end

function selectors.hasLightArts(member) return hasArt(member,358,401) end
function selectors.hasDarkArts(member) return hasArt(member,359,402) end

local tankRanks={PLD=1,RUN=2,NIN=3,WAR=4}
local function tankRank(member,job)
    if selectors.isTankCandidate(member) then return tankRanks[job] or 5 end
end
local function healerRank(member,job)
    if job=='WHM' then return 1 end
    if job=='SCH' and selectors.hasLightArts(member) then return 2 end
    if job=='RDM' then return 3 end
end

local function memberJob(member)
    return member and type(member.main_job)=='string' and member.main_job:upper()
end

function selectors.isHealer(member)
    return healerRank(member,memberJob(member))~=nil
end

function selectors.isNuker(member)
    local job=memberJob(member)
    return groups.NUKER[job]==true and (job~='SCH' or selectors.hasDarkArts(member))
end

function selectors.isBackupHealer(context,member)
    if not member or not member.is_participant or not selectors.isHealer(member) then return false end
    local primary=selectors.primaryHealer(context)
    return primary~=nil and member~=primary and (member.id==nil or primary.id~=member.id)
end

-- Tanks give the leader first priority. Healers only use leadership to
-- break ties within the best available job tier.
local function primaryRole(context,role,rank,leaderFirst)
    local override=overriddenMember(context,role)
    if override then return override end
    local leader=context.party_leader
    local best,bestRank,bestLeader
    for i=0,5 do
        local member=context['p'..i]
        if member and member.is_participant==true then
            local job=memberJob(member)
            local priority=rank(member,job)
            if priority then
                local leads=member.is_party_leader==true or (leader~=nil and member.id~=nil and member.id==leader.id)
                if leaderFirst and leads then return member end
                if not best or priority<bestRank or (priority==bestRank and
                    ((leads and not bestLeader) or (leads==bestLeader and selectors.alphabetical(member,best)))) then
                    best,bestRank,bestLeader=member,priority,leads
                end
            end
        end
    end
    return best
end

function selectors.primaryTank(context) return primaryRole(context,'tank',tankRank,true) end
function selectors.primaryHealer(context) return primaryRole(context,'healer',healerRank,false) end

local function qualifies(levels, job, level)
    local minimum = type(job) == 'string' and levels[job:upper()]
    local actual = tonumber(level)
    return minimum and actual and actual >= minimum
end

local function withinReach(provider, target, limit)
    if not limit then return true end
    -- Compare each provider to the recipient, not to the observing client.
    if provider.x and provider.y and target.x and target.y then
        local dx, dy = provider.x - target.x, provider.y - target.y
        return dx*dx + dy*dy < limit*limit
    end
    -- Without shared coordinates retain the nominal owner. The local
    -- distance check below still prevents an out-of-range cast.
    return true
end

-- Assign the full roster before checking transient needs. A buff arriving
-- on one client first must not shift everyone else's round-robin position.
function selectors.coverage(context, options)
    local levels = options and options.providers
    assert(type(levels) == 'table', 'canPartyCover requires provider job levels')
    local limit = options.max_distance
    assert(limit == nil or (type(limit) == 'number' and limit > 0), 'max_distance must be positive')
    local providers, recipients, assigned, eligible, handoffs = {}, {}, {}, {}, {}
    local mine
    for i=0,5 do
        local member = context['p' .. i]
        if member and member.valid_target and not member.is_dead
            and (member.is_player or (member.is_trust and options.include_trusts)) then
            if member.is_player and (qualifies(levels, member.main_job, member.main_job_level)
                or qualifies(levels, member.sub_job, member.sub_job_level)) then
                providers[#providers+1] = member
                if options.self_target ~= false then eligible[member.id] = member end
                if isSelf(context, member) then mine = member end
            else
                recipients[#recipients+1] = member
                eligible[member.id] = member
            end
        end
    end
    if not mine then return assigned, eligible, handoffs end
    local deferred = options.deferred
    if eligible[mine.id] and not (deferred and deferred(mine, mine)) then assigned[mine.id] = true end
    table.sort(providers, selectors.alphabetical)
    table.sort(recipients, selectors.alphabetical)
    for i, target in ipairs(recipients) do
        local released = false
        for offset=0,#providers-1 do
            local owner = providers[(i-1+offset) % #providers + 1]
            if withinReach(owner, target, limit) then
                if deferred and deferred(owner, target) then
                    released = true
                else
                    local distance = target.center_distance or target.distance
                    if owner == mine and (not limit or (distance and distance < limit)) then
                        assigned[target.id] = true
                        if released then handoffs[target.id] = true end
                    end
                    break
                end
            end
        end
    end
    return assigned, eligible, handoffs
end

-- Apply opt-in ordering once, after expansion, filtering and deterministic ordering.
function selectors.applyOptions(context, members, options)
    options = options or {}
    if options.randomize then
        for i = #members, 2, -1 do
            local j = math.random(i)
            members[i], members[j] = members[j], members[i]
        end
    end
    if options.self_first then selectors.selfFirst(context, members)
    elseif options.self_last then selectors.selfLast(context, members) end
    return members
end

-- Promote self without changing the relative order of the other matches.
function selectors.selfFirst(context, members)
    local me = context.me
    if not me then return members end
    for i, member in ipairs(members) do
        if member == me or (me.id and member.id == me.id) then
            if i > 1 then table.insert(members, 1, table.remove(members, i)) end
            break
        end
    end
    return members
end

-- Move self to the end while preserving the order of all other matches.
function selectors.selfLast(context, members)
    local me = context.me
    if not me then return members end
    for i, member in ipairs(members) do
        if member == me or (me.id and member.id == me.id) then
            if i < #members then table.insert(members, table.remove(members, i)) end
            break
        end
    end
    return members
end

return selectors
