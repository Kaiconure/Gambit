local selectors = require('./lib/target-selectors')
local values = require('./lib/variable-values')
local participants = {}
local capabilities = require('./lib/weapon-skill-info')
local cache = setmetatable({}, {__mode='k'})
local scopedCache = setmetatable({}, {__mode='k'})
local protectedLists = setmetatable({}, {__mode='k'})

function participants.isProtected(list, name)
    local protected = protectedLists[list]
    return protected and protected[name:lower()] or false
end

function participants.copyList(list)
    local copy = {unpack(list)}
    protectedLists[copy] = protectedLists[list]
    return copy
end

function participants.copyProtection(copies)
    for original, copy in pairs(copies) do
        protectedLists[copy] = protectedLists[original]
    end
end

local function resolveParticipants(context, targets, domain)
    if type(targets) == 'string' then targets = {targets} end
    local cleaned, positives, forced = {}, {}, {}
    for _, selector in ipairs(targets) do
        assert(type(selector) == 'string', 'Participants must be selectors or character names')
        if selector:sub(1,1) == '!' then
            selector = selector:sub(2)
            assert(selector:match('%S') and not selector:match('^[!~]'), 'Invalid protected participant selector')
            forced[#forced+1] = selector
        end
        cleaned[#cleaned+1] = selector
        if selector:sub(1,1) ~= '~' then positives[#positives+1] = selector end
    end
    local domainNames
    if domain then
        domainNames={}
        for _,name in ipairs(domain) do domainNames[name:lower()]=true end
    end
    local function matching(selector)
        local result={}
        if domain and selector=='*' then
            for _,name in ipairs(domain) do result[#result+1]=name end
        else
            for _,name in ipairs(selectors.orderedNames(context,{selector})) do
                if not domainNames or domainNames[name:lower()] then result[#result+1]=name end
            end
        end
        return result
    end
    local protected, excluded = {}, {}
    for _,selector in ipairs(forced) do
        for _,name in ipairs(matching(selector)) do protected[name:lower()]=true end
    end
    for _,selector in ipairs(cleaned) do
        if selector:sub(1,1)=='~' then
            for _,name in ipairs(matching(selector:sub(2))) do excluded[name:lower()]=true end
        end
    end
    local result,seen = {},{}
    for _,selector in ipairs(positives) do
        for _,name in ipairs(matching(selector)) do
            local key=name:lower()
            if not seen[key] and (not excluded[key] or protected[key]) then
                result[#result+1]=name
                seen[key]=true
            end
        end
    end
    protectedLists[result] = protected
    return result
end

-- Keep unresolved definitions outside the compiled plan. TP, engagement, death
-- and distance remain runtime eligibility checks and never reorder the plan.
local function rosterKey(context)
    local rows = {}
    for index = 0, 5 do
        local member = context['p' .. index]
        if member then
            rows[#rows+1] = table.concat({tostring(member.name), tostring(member.id),
                tostring(member.main_job), tostring(member.sub_job), tostring(member.is_party_leader),
                tostring(member.symbol), tostring(member.symbol2), tostring(member.is_me)}, '|')
        end
    end
    table.sort(rows)
    -- Overrides and Scholar Arts can change roles without a roster change.
    local tank = selectors.primaryTank(context)
    rows[#rows+1] = tank and tank.name or ''
    local healer = selectors.primaryHealer(context)
    rows[#rows+1] = healer and healer.name or ''
    return table.concat(rows, '\n')
end

-- Both plan compilation and the opener's TP check must agree on each
-- character's eligibility, including when compiling for another player.
function participants.canSelfClose(rule, name)
    return rule == true or (type(rule) == 'table' and rule[name:lower()] == true)
end

local function expand(config, context, domain)
    local stageDomain=domain
    if config.participants ~= nil then
        local original = config.participants
        config.participants = resolveParticipants(context, original, domain)
        -- Empty resolved requirements must not become an unrestricted closer.
        if #original > 0 and #config.participants == 0 then
            config.participants = {'--no-matching-participant--'}
        end
        if domain==nil and #config.participants>0 then stageDomain=config.participants end
    end
    local rule = config.include_self
    if rule ~= nil and type(rule) ~= 'boolean' then
        assert(type(rule) == 'string' or type(rule) == 'table',
            'include_self must be a boolean, selector or selector list')
        local allowed = {}
        for _, name in ipairs(resolveParticipants(context, rule, stageDomain)) do
            allowed[name:lower()] = true
        end
        config.include_self = allowed
    end
    for key, targets in pairs(config.stage_participants or {}) do
        local original=targets
        config.stage_participants[key]=resolveParticipants(context,original,stageDomain)
        if #original>0 and #config.stage_participants[key]==0 then
            config.stage_participants[key]={'--no-matching-participant--'}
        end
    end
    if config.exclusions then
        local expanded = {}
        for selector, stages in pairs(config.exclusions) do
            assert(type(selector) == 'string' and selector:sub(1,1) ~= '!',
                '! is supported only in participant lists, not exclusion keys')
            for _, name in ipairs(selectors.orderedNames(context, {selector})) do
                expanded[name] = expanded[name] or {}
                for _, stage in ipairs(stages) do expanded[name][#expanded[name]+1] = stage end
            end
        end
        config.exclusions = expanded
    end
    for _, stage in ipairs(config.stages or {}) do expand(stage, context, stageDomain) end
    for _, entry in ipairs(config.on_ws or {}) do expand(entry, context, stageDomain) end
end

local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= 'table' then return a == b end
    for key, value in pairs(a) do if not same(value, b[key]) then return false end end
    for key in pairs(b) do if a[key] == nil then return false end end
    return true
end

local function buildPlan(source, context, compile, preset)
    local resolved = values.copy(source)
    -- Early/on-load callers can arrive before the override action. Resolve the
    -- selected preset here, before selector expansion, rather than caching an
    -- incomplete plan and relying on that action to mutate it later.
    local function inherit(target, source)
        for key, value in pairs(source or {}) do
            if type(value) == 'table' then
                if type(target[key]) ~= 'table' then target[key] = {} end
                inherit(target[key], value)
            else
                target[key] = value
            end
        end
    end
    inherit(resolved, preset)
    expand(resolved, context)
    -- Compile a separate plan so a failure cannot destroy the last usable plan.
    compile(resolved)
    return resolved
end

function participants.prepareScoped(config, context, compile, preset, owner, scope)
    local plans = scopedCache[owner]
    if not plans then
        plans = {}
        scopedCache[owner] = plans
    end
    local key = rosterKey(context) .. ':' .. capabilities.revision
    local state = plans[scope]
    if state and state.key == key and same(state.source, config) and same(state.preset, preset) then
        return state.plan
    end
    local source = values.copy(config)
    local plan = buildPlan(source, context, compile, preset)
    plans[scope] = {source=source, plan=plan, key=key, preset=values.copy(preset)}
    return plan
end

function participants.prepare(config, context, compile, preset)
    local state = cache[config]
    if not state then
        state = {source=values.copy(config)}
        cache[config] = state
    end
    local key = rosterKey(context) .. ':' .. capabilities.revision
    if config._compiled and state.key == key and same(state.preset, preset) then return config end
    local resolved = buildPlan(state.source, context, compile, preset)
    for field in pairs(config) do config[field] = nil end
    for field, value in pairs(resolved) do config[field] = value end
    state.key = rosterKey(context) .. ':' .. capabilities.revision
    state.preset = values.copy(preset)
    return config
end

return participants
