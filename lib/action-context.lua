local alignment = require('./lib/alignment')
local settingsPaths = require('./lib/settings-paths')
local movementReservations = require('./lib/movement-reservations')
local engagementHelpers = require('./lib/engagement-helpers')
local variableValues = require('./lib/variable-values')
local resourceNameAliases = require('./lib/resource-name-aliases')
local targetSelectors = require('./lib/target-selectors')
local contextSend = require('./lib/context-send')
local entityPosition = require('./lib/entity-position')
local multiStageParticipants = require('./lib/multi-stage-participants')
local targetedAction = require('./lib/targeted-action')
local actionCategories = require('./meta/outgoing-action-categories')
local magicBurst = require('./lib/magic-burst')
local magicSkills = require('./meta/magic-skills')
local cureSpell = require('./lib/cure-spell')
local targetMetadata = require('./lib/target-metadata')
local partyAggro = require('./lib/party-aggro')
-- Keep related dependencies together to stay below Lua 5.1's 60-upvalue limit.
local equipmentHelpers = {
    restore = require('./lib/equipment/restore'),
    references = require('./lib/equipment/references'),
    slotInfo = require('./lib/equipment/slot-info'),
}
local checklist = require('./lib/checklist')

-- A mob need not have observed buffs yet. Resource objects have an ID but
-- no mob index, so they remain valid spell/ability arguments rather than targets.
local function isEffectTarget(value)
    return type(value) == 'table' and (type(value.buffs) == 'table' or
        (type(value.id) == 'number' and type(value.index) == 'number'))
end

local PARTY_MEMBER_FIELD_NAMES = {
    'p0', 'p1', 'p2', 'p3', 'p4', 'p5',         -- Party
}

local ALL_MEMBER_FIELD_NAMES = {
    'p0', 'p1', 'p2', 'p3', 'p4', 'p5',         -- Party
    'a10', 'a11', 'a12', 'a13', 'a14', 'a15',   -- Alliance 1
    'a20', 'a21', 'a22', 'a23', 'a24', 'a25'    -- Alliance 2
}

---------------------------------------------------------------------
-- Job abilities needing special timing due to enhancement of
-- the next attack
local SPECIAL_NEXT_ATTACK_JOB_ABILITIES = {
    'Sneak Attack',
    'Trick Attack',
    'Climactic Flourish',
    'Ternary Flourish',
    'Striking Flourish',
    'Boost',
    "Assassin's Charge"
}

---------------------------------------------------------------------
-- Job abilities that we want to have complete faster than the
-- standard ability time
local FAST_JOB_ABILITIES = {
    'Provoke',
    'Animated Flourish',
    'Chi Blast'
}

local SKILLCHAIN_ALIASES = {
    Light1      = { 'Light 1', 'Light I'},
    Darkness1   = { 'Darkness 1', 'Darkness I' },
    Light2      = { 'Light 2', 'Light II'},    
    Darkness2   = { 'Darkness 2', 'Darkness II' }
}

local LOCKING_BUFFS = {
    'Stun',
    'Petrification',
    'Terror',
    'Sleep',
}

-----------------------------------------------------------------------------------------
-- Returns the specified args, unless the first element is a table in 
-- which case that table is returned
local function varargs(args, default)
    -- We allow a single array to be passed in as a substitute for variable length argument lists. In this
    -- case, we will simply use that array as the entire input.
    if 
        type(args) == 'table' and       -- We have an actual table
        #args == 1 and                  -- The table only has one element
        type(args[1]) == 'table' and    -- That one element is a table
        args[1][1] ~= nil               -- That one element looks to be an array
    then
        args = table.pack(table.unpack(args[1]))
    end

    -- If args is not a table, we'll promote it as appropriate
    if type(args) ~= 'table' then
        if args then
            args = {args}
        else
            args = {}
        end
    end

    -- We know that args is a table. If it's empty and we have a valid default, use that as a fallback
    if #args == 0 and default then
        args = { default }
    end

    return args
end

-----------------------------------------------------------------------------------------
-- Gets the full path to a variable under the 'vars' action object. This splits on
-- all the dot (.) characters, and omits the 'vars' parent.
local get_action_variable_path = variableValues.path

-----------------------------------------------------------------------------------------
-- Determine if the specified symbol string is something we can handle for
-- direct targeting.
local function is_known_targeting_symbol(symbol)
    return 
        symbol == 't' or
        symbol == 'bt' or
        symbol == 'st' or
        symbol == 'lastst' or
        symbol == 'pet' or
        symbol == 'ft' or
        symbol == 'scan'
end

-----------------------------------------------------------------------------------------
--
function __context_compare(a, b) return a == b end
function __context_compare_strings(a, b) return string.lower(a) == string.lower(tostring(b or '')) end
function __context_compare_strings_fast(lower_a, b) return lower_a == string.lower(tostring(b or '')) end

local context_constants = {
    ra_distance = 25,
    spell_distance = 20,
    
    provoke_distance = 15,
    
    returnfaith_distance = 6,
    returntrust_distance = 6
}

local function StringSortI(a, b)
    return a:lower() < b:lower()
end

local function DumpStrings(fileName, strings)
    local f = files.new(fileName)
    f:write(table.concat(strings, '\n'))
end

local function context_dump(context, for_wiki)
    local functions = {}
    local symbols = {}

    for key, value in pairs(context) do
        if type(value) == 'function' then
            if for_wiki then
                functions[#functions + 1] = ' - [[%s|functions/%s]]':format(key, key)
            else
                functions[#functions + 1] = key
            end
        else
            symbols[#symbols + 1] = '%s (%s)':format(key, type(value))
        end
    end

    table.sort(functions, StringSortI)
    DumpStrings('functions.txt', functions)
    
    table.sort(symbols, StringSortI)
    DumpStrings('symbols.txt', symbols)
end

local function context_any(search, ...)
    local cmp = __context_compare
    if type(search) == 'string' then
        cmp = __context_compare_strings_fast
        search = string.lower(search)
    end

    local _set = varargs({...})
    if type(_set) == 'table' then
        for i, v in ipairs(_set) do
            if cmp(search, v) then
                return i
            end
        end
    end
end

-----------------------------------------------------------------------------------------
--
local function context_send_command(command, ...)
    if type(command) == 'string' then
        command = command:format(...)

        if settings.verbosity >= VERBOSITY_TRACE then
            writeTrace('Sending command: %s':format(
                text_magenta(command, Colors.trace)
            ))
        end
        
        windower.send_command(command)

        return true
    end
end

-----------------------------------------------------------------------------------------
-- Send multiple commands at once
local function context_send_commands(...)
    local commands = varargs({...})
    local result = ''
    local count = 0
    for i, _command in ipairs(commands) do
        local command = trimString(_command)
        if command ~= '' then
            result = result .. command .. ';'
            count = count + 1
        end
    end

    if count > 0 then
        if settings.verbosity >= VERBOSITY_TRACE then
            writeTrace('Sending %s: %s':format(
                pluralize(count, 'command', 'commands', Colors.trace),
                text_magenta(result, Colors.trace)
            ))
        end
        
        windower.send_command(result)

        return true
    else
        writeMessage('No valid commands were provided.')
    end
end

-----------------------------------------------------------------------------------------
--
local function context_send_text(command, ...)
    if type(command) == 'string' then
        command = ('input ' .. command):format(...)

        if settings.verbosity >= VERBOSITY_TRACE then
            writeTrace('Sending command: %s':format(
                text_magenta(command, Colors.trace)
            ))
        end
        
        windower.send_command(command)

        return true
    end
end

-----------------------------------------------------------------------------------------
--
local function context_key_tap(key, wait)
    if type(key) == 'string' then
        windower.send_command('setkey %s down;  wait 0.5; setkey %s up;':format(key, key))
        coroutine.sleep((tonumber(wait) or 0.2) + 0.5)
    end
end

-----------------------------------------------------------------------------------------
--
local function context_array_length(array)
    return type(array) == 'table' and #array or 0
end

-----------------------------------------------------------------------------------------
-- Appends items at the end of an array
local function context_array_append(array, ...)
    if type(array) ~= 'table' then
        return
    end

    for i, value in ipairs({...}) do
        if type(value) == 'table' then
            -- For arrays, we'll append each element individually as long as it's not nil
            for j, v in ipairs(value) do
                if v ~= nil then
                    table.insert(array, v)
                end
            end
        elseif value ~= nil then
            -- For anything else, we'll just append the element directly as long as it's not nil
            table.insert(array, value)
        end
    end

    return array
end

-----------------------------------------------------------------------------------------
--
local function context_array_merge(...)
    local arrays = {...}
    local result = { }

    if #arrays > 0 and arrays[1] then
        result = { unpack(arrays[1]) }
    end

    for i = 2, #arrays do
        local current = arrays[i]
        if type(current) == 'table' and current[1] then
            -- For arrays, each element will be appended individually
            for j = 1, #current do
                local value = current[j]
                if value ~= nil then
                    arrayAppend(result, value)
                end
            end
        else
            -- For non-arrays, append the element directly (unless nil)
            if current ~= nil then
                arrayAppend(result, current)
            end
        end
    end

    return result
end

-----------------------------------------------------------------------------------------
-- Merge values from multiple tables into a new table
local function context_table_merge(...)
    local tables = {...}
    local result = { }

    for i = 1, #tables do
        local current = tables[i]
        if type(current) == 'table' then
            for key, value in pairs(current) do
                if value ~= nil then
                    result[key] = value
                end
            end
        end
    end

    return result
end

-----------------------------------------------------------------------------------------
-- Inherits values from one table into another. By default, only values not already
-- set in the target will be copied in. If the force flag is set, then the entire
-- source will be copied in regardless of the original state.
local function context_table_inherit(target, source, force)
    if type(target) ~= 'table' then
        target = {}
    end

    if type(target) == 'table' and type(source) == 'table' then
        for s_key, s_val in pairs(source) do
            local t_val = target[s_key]

            -- We will perform the inheritance step if the force flag is set, or if the target value is nil
            if force or t_val == nil then
                if type(s_val) == 'table' then
                    -- If the source value is a table, we will need to do a recursive inheritance
                    target[s_key] = context_table_inherit(target[s_key], s_val, force)
                else
                    -- Inherit the value directly
                    target[s_key] = s_val
                end
            end
        end
    end

    return target
end

-----------------------------------------------------------------------------------------
-- Iterates over the target array. Examine the source array at the same index. Any
-- fields present in the source entry but not in the target are copied into the 
-- corresponding target entry. If the force flag is set, overwrites will always
-- occur regardless of whether the target already has a value.
local function context_array_inherit(target, source, force)
    local num_applied = 0

    if type(target) == 'table' and type(source) == 'table' then
        for i = 1, #target do
            local current_target = target[i]
            local current_source = source[i]
            
            if current_target and current_source then
                for key, value in pairs(current_source) do
                    if force or current_target[key] == nil then
                        current_target[key] = current_source[key]
                    end
                end

                num_applied = num_applied + 1
            end
        end
    end

    return num_applied > 0 and num_applied
end

-----------------------------------------------------------------------------------------
--
local function context_is_array(array)
    return context_array_length(array) > 0
end

-----------------------------------------------------------------------------------------
-- Determine if an array contains all elements of another array
--  - array:    The array to check.
--  - all:      An second array, of all elements that must be in the first one.
local function context_array_contains_all(array, all)
    if 
        type(array) == 'table' and
        type(all) == 'table' and
        array[1] and
        all[1]
    then
        for i, val in ipairs(array) do
            if not arrayIndexOf(all, val) then
                return false
            end
        end

        return true
    end
end

-----------------------------------------------------------------------------------------
-- Determine if an array contains a specific value.
--  - array:    The array to check.
--  - value:    The value to search for.
-- Returns the index of the value if found, or nil if not found.
local function context_array_contains(array, value)
    if 
        type(array) == 'table' and
        array[1]
    then
        return arrayIndexOf(array, value)
    end
end

------------------------------------------------------------------------------------------
-- Determine if a table contains a specific field.
--  - table:    The table to check.
--  - field:    The field name to search for.
-- Returns the field value if found, or nil if not found.
local function context_table_contains(table, field)
    if 
        type(table) == 'table' and
        type(field) == 'string'
    then
        return table[field]
    end
end

-----------------------------------------------------------------------------------------
-- Determine if all fields in a table are represented in an array.
--  - array:    The table  to check.
--  - all:      An array of all field names that must be in the first table.
local function context_table_contains_all(array, all)
    if 
        type(array) == 'table' and
        type(all) == 'table'
    then
        for key, val in pairs(array) do
            if not arrayIndexOf(all, key) then
                return false
            end
        end

        return true
    end
end

-----------------------------------------------------------------------------------------
-- Finds the first element of an array that DOES NOT have a corresponding
-- field set in a table of field names.
local function context_array_first_missing(array, fieldsToSearch)
    if type(fieldsToSearch) == 'table' then
        return tableFirst(array, 
            function(val)
                return not fieldsToSearch[val]
            end
        )
    end
end

-----------------------------------------------------------------------------------------
-- Finds the first element of an array that DOES have a corresponding
-- field set in a table of field names.
local function context_array_first_contained(array, fieldsToSearch)
    if type(fieldsToSearch) == 'table' then
        return tableFirst(array, 
            function(val)
                return fieldsToSearch[val]
            end
        )
    end
end

-----------------------------------------------------------------------------------------
-- Determine if a table contains field names for all elements in an array.
local function context_table_has_all_field_names(table, array)
    if 
        type(table) == 'table' and
        type(array) == 'table' and
        array[1]
    then
        for i, val in pairs(array) do
            if table[val] == nil then
                return false
            end
        end

        return true
    end
end

-----------------------------------------------------------------------------------------
-- Determine if a value is within a min/max range (min inclusive, max exclusive)
local function context_in_range(value, min, max)
    return value >= min and value < max
end



-----------------------------------------------------------------------------------------
--
local function context_is_apex(mob)
    if type(mob) == 'table' then mob = mob.name end
    return type(mob) == 'string' and stringStartsWithI(mob, 'apex ')
end
local function context_is_locus(mob)
    if type(mob) == 'table' then mob = mob.name end
    return type(mob) == 'string' and stringStartsWithI(mob, 'locus ')
end
local function context_is_apex_tier(mob)
    return context_is_apex(mob) or context_is_locus(mob)
end

-----------------------------------------------------------------------------------------
-- Sets an action context variable by name, allowing for dot ('.') syntax. The leading
-- 'vars' name is implicit, and can be either provided or omitted with the same result.
local function attachVariableHelpers(context)
    local function context_set_var(name, value)
        local levels = get_action_variable_path(name)
        if #levels == 0 then return nil end
    
        -- Bail if we're trying to set a computed field
        local last_level = levels[#levels]
        if last_level == '$length' or last_level == '$type' then
            return nil
        end
    
        -- If only one level is necessary, we'll just set it now and be done
        if #levels == 1 then
            context.vars[levels[1]] = value
            return value
        end
    
        local ref = context.vars
    
        -- Go through all levels --except-- the final one that we'll actually set below
        for i = 1, #levels - 1 do
            local level = levels[i]
            local cur = ref[level]
            
            if type(cur) == 'nil' then
                -- If the current level does not exist, we will create it
                ref[level] = { }
                cur = ref[level]            
            elseif type(cur) ~= 'table' then
                -- We will not allow a scalar to be overwritten with a table as part of this
                return nil
            end
    
            ref = cur
        end
    
        ref[levels[#levels]] = value
        return value
    end
    
    -----------------------------------------------------------------------------------------
    -- Gets an action context variable by name, allowing for dot ('.') syntax. The leading
    -- 'vars' name is implicit, and can be either provided or omitted with the same result.
    local function context_get_var(name)
        return variableValues.get(context.vars, name)
    end
    
    local function context_get_original_var(name)
        return variableValues.copy(variableValues.get(context._originalVars, name))
    end
    
    local function context_reset_var(name)
        return context_set_var(name, context_get_original_var(name))
    end
    
    -----------------------------------------------------------------------------------------
    -- Creates or updates a field under the specified variable name.
    local function context_set_var_field(name, field, value)
        if 
            type(name) == 'string' and
            type(field) == 'string'
        then
            local val = context_get_var(name)
            if val == nil then
                val = context_set_var(name, {})
            elseif type(val) ~= 'table' then
                return
            end
    
            val[field] = value
            return value
        end
    end
    
    -----------------------------------------------------------------------------------------
    -- Gets a field under the specified variable name.
    local function context_get_var_field(name, field)
        if 
            type(name) == 'string' and
            type(field) == 'string' 
        then
            local val = context_get_var(name)
            if type(val) == 'table' then
                return val[field]
            end
        end
    end
    
    -----------------------------------------------------------------------------------------
    -- Increments a numeric variable value by a specified amount, or 1 if no amount is provided.
    -- Defaults to 1 if the variable does not exist yet.
    local function context_var_increment(name, amount, default)
        local value = context_get_var(name)
        if value == nil then
            value = tonumber(default) or 1
        elseif type(value) == 'number' then
            value = value + (tonumber(amount) or 1)
        else
            return
        end
        return context_set_var(name, value)
    end
    
    -----------------------------------------------------------------------------------------
    -- Decrements a numeric variable value by a specified amount, or 1 if no amount is provided.
    -- Defaults to 0 if the variable does not exist yet.
    local function context_var_decrement(name, amount, default)
        return context_var_increment(
            name,
            -1 * (tonumber(amount) or 1),
            0)
    end
    
    local function context_var_cycle_up(name, max)
        local value = tonumber(context_get_var(name)) or 0
        value = value + 1
        if value > max then
            value = 1
        end
    
        return context_set_var(name, value)
    end
    
    local function context_var_cycle_down(name, max)
        local value = tonumber(context_get_var(name)) or 1
        value = value - 1
        if value < 1 then
            value = max
        end
    
        return context_set_var(name, value)
    end
    
    -----------------------------------------------------------------------------------------
    --
    context.setVar = context_set_var
    context.getVar = context_get_var
    context.getOriginalVar = context_get_original_var
    context.resetVar = context_reset_var
    context.setVarField = context_set_var_field
    context.getVarField = context_get_var_field
    context.varIncrement = context_var_increment
    context.varDecrement = context_var_decrement
    context.varCycleUp = context_var_cycle_up
    context.varCycleDown = context_var_cycle_down

end

local function context_iif(condition, ifYes, ifNo)
    if condition then
        return ifYes
    end

    return ifNo
end

-----------------------------------------------------------------------------------------
-- Converts a value to its string equivalent. Returns the original value if
-- it is already a string (no conversion is attempted). If the value is nil,
-- the default value is returned instead.
local function context_string(value, default)
    if type(value) == 'string' then
        return value
    elseif type(value) == 'boolean' then
        return value and 'true' or 'false'
    elseif value ~= nil then
        return tostring(value)
    end

    return default
end

-----------------------------------------------------------------------------------------
-- Converts a condition to a boolean (truthy to true, falsey to false)
local function context_boolean(condition)
    return context_iif(condition, true, false)
end

-----------------------------------------------------------------------------------------
-- Gets a numeric value, or a default if not a valid number
local function context_number(value, default)
    return tonumber(value) or tonumber(default)
end

-----------------------------------------------------------------------------------------
-- Gets a recast timer value, or a default fallback if not a valid number. The fallback will
-- have a value of 100,000 by default, but it can be overridden with the second argument.
local function context_recastTime(value, default)
    return math.max(
        context_number(value, tonumber(default) or 100000),
        0)
end

-----------------------------------------------------------------------------------------
-- Determine if the specified recast time value represents a "ready" status.
local function context_recastReady(value)
    return context_recastTime(value) <= 0
end

-----------------------------------------------------------------------------------------
--
local function context_noop() 
    return true
end

-----------------------------------------------------------------------------------------
-- Generate a random number.
function context_rand(...)
    return math.random(...)
end

-----------------------------------------------------------------------------------------
-- Return the absolute value of a number
function context_abs(n)
    return math.abs(tonumber(n) or 0)
end

-----------------------------------------------------------------------------------------
-- Randomize the order of elements in an array.
function context_randomize(...)
    local args = varargs({...})
    local count = args and #args or 0

    if count == 0 then return nil end
    if count == 1 then return args[1] end

    -- -- We need a deep copy of the args
    -- args = json.parse(json.stringify(args))

    local MAX_PASSES = 1

    -- This is a very basic shuffle. Iterate through the array a given number of times and
    -- swap the current element with a random one at some other location in the array. 
    for pass = 1, MAX_PASSES do 
        for i, val in ipairs(args) do
            local dest = math.random(1, count)
            if dest ~= i then
                args[i] = args[dest]
                args[dest] = val
            end
        end
    end

    return args
end

-----------------------------------------------------------------------------------------
-- Similar to context_randomize, but a bunch of the checks are done and it
-- will only ever do a single pass.
function context_fast_randomize(array)

    -- Copy the array so we don't mess with something that may not expect it
    array = { unpack(array) }

    local count = #array
    for index = 1, count do
        local dest = math.random(1, count)
        if dest ~= index then
            local val = args[index]

            args[index] = args[dest]
            args[dest] = args[index]
        end
    end

    return array
end

-----------------------------------------------------------------------------------------
--
function context_wait(s, ...)
    local args = varargs({...})
    local followJob = nil
    if arrayIndexOfStrI(args, 'pause-follow') then
        followJob = smartMove:cancelJob()
    end

    s = math.max(tonumber(s) or 1, 0)
    if settings.verbosity >= VERBOSITY_DEBUG then
        writeDebug('Context waiting for %s':format(pluralize(s, 'second', 'seconds', Colors.debug)))
    end
    coroutine.sleep(s)

    if followJob then
        smartMove:reschedule(followJob)
    end

    return s
end

-----------------------------------------------------------------------------------------
-- Find the smallest number in a set
function context_min(...)
    local args = varargs({...})

    -- Handle the basic cases
    local count = #args
    if count == 0 then return end
    if count == 1 then return args[1] end
    if count == 2 then return math.min(args[1], args[2]) end

    local min = args[1]
    for i = 2, count do
        local current = args[i]
        if current < min then
            min = current
        end
    end

    return min
end

-----------------------------------------------------------------------------------------
-- Find the largest number in a set
function context_max(...)
    local args = varargs({...})

    -- Handle the basic cases
    local count = #args
    if count == 0 then return end
    if count == 1 then return args[1] end
    if count == 2 then return math.max(args[1], args[2]) end

    local max = args[1]
    for i = 2, count do
        local current = args[i]
        if current > max then
            max = current
        end
    end

    return max
end

-----------------------------------------------------------------------------------------
-- Make an x,y,duration tuple from the given args
context_makeXYDO = function(...)
    local args = {...}

    if type(args[1]) == 'table' then
        -- If it's a table with x,y members, then we're good
        if 
            type(args[1].x) == 'number' and
            type(args[1].y) == 'number' 
        then
            return args[1]
        end
    elseif
        type(args[1]) == 'number' and
        type(args[2]) == 'number'
    then
        return {
            x = args[1],
            y = args[2],
            duration = tonumber(args[3]),
            offset = tonumber(args[4]) or 0
        }
    end

    return
end

-----------------------------------------------------------------------------------------
-- Enumerates over all fields in the context named in the given keys, and returns
-- an array of all the matching results.
local function enumerateContextByExpression(context, keys, expression, ...)
    local retVal = { }

    if expression == nil or expression == '' or expression == '*' then expression = 'true' end

    if 
        type(expression) ~= 'string' or
        type(keys) ~= 'table' or
        #keys == 0 
    then
        return retVal
    end

    expression = expression:format(...)
    
    local fn = loadstring('return ' .. expression)
    if type(fn) == 'function' then

        -- Evaluate in field order, then sort matches by shared entity identity.
        local num_keys = #keys
        local index = 1

        for i = 1, num_keys do
            local key = keys[index]
            local field = context[key]
            
            if field then
                local fenv = field
                fenv.vars = context.vars

                -- Apply the env to the function, and execute it. Return this member if it evaluates successfully.
                setfenv(fn, fenv)

                local result = fn()
                fenv.vars = nil

                if result then
                    retVal[#retVal + 1] = fenv
                end
            end

            index = (index % num_keys) + 1
        end
    end

    table.sort(retVal, targetSelectors.alphabetical)
    return retVal
end

-----------------------------------------------------------------------------------------
-- Gets the next member enumerator for the current action
local function getNextMemberEnumerator(context)
    local enumerator = context.action.enumerators.member
    if 
        type(enumerator) == 'table' and
        type(enumerator.data) == 'table' and
        type(enumerator.at) == 'number'
    then
        -- Now we will march forward until we find the next valid result,
        -- or until we run off the end of the result set
        while 
            enumerator.at < #enumerator.data 
        do
            -- Advance the index
            enumerator.at = enumerator.at + 1
            
            -- Validate the new result
            local member = enumerator.data[enumerator.at]
            if member then
                local mob = member.index and windower.ffxi.get_mob_by_index(member.index)
                local current = context[member.symbol]
                if 
                    (mob and mob.valid_target) or
                    (current and current.id == member.id and current.position_source == 'ipc'
                        and entityPosition.byId(current.id, context.zone_id))
                then
                    context.member = current and current.id == member.id and current or member
                    context.member_count = #enumerator.data
                    return context.member
                end
            end
        end
    end

    context.member = nil
    context.member_count = 0
    context.action.enumerators.member = nil
    return nil
end

-----------------------------------------------------------------------------------------
-- Gets the expression required to match all of the given names. If no names are
-- provided, the expression will always evaluate to true.
local function createMemberNamesExpression(context, names)
    local positive, negative = targetSelectors.resolve(context, names)
    local function expressionFor(values)
        local expressions = {}
        for _, name in ipairs(values) do
            if name == '*' then return 'true' end
            expressions[#expressions+1] = ('isNameMatch(%q)'):format(name:lower())
        end
        return #expressions > 0 and table.concat(expressions, ' or ') or 'false'
    end
    local expression = (type(names) ~= 'table' or #names == 0) and 'true' or expressionFor(positive)
    if #negative > 0 then
        expression = '(' .. expression .. ') and not (' .. expressionFor(negative) .. ')'
    end
    return expression
end
-----------------------------------------------------------------------------------------
-- 
local function setAggroFinders(context, findMobMatching)
    -- Count the whole engaged group, but only center sleep on an awake add.
    -- An unclaimed enemy fighting another party is not evidence of our aggro.
    local function lullabyCandidate(mob, btId, now)
        return mob.id and mob.index and mob.valid_target and not mob.charmed
            and mob.spawn_type == SPAWN_TYPE_MOB and mob.status == STATUS_ENGAGED
            and (mob.hpp or 0) > 0 and partyInfo:canShareClaimOnMob(mob)
            and (mob.id == btId or context.party1_by_index[mob.target_index]
                or partyAggro.eligible(mob, partyInfo, now))
    end

    local function nearestLullabyAdd(options, btId)
        local range, minimum = options.range, options.min_mobs
        if type(range) ~= 'number' or range <= 0 or type(minimum) ~= 'number'
            or minimum < 1 or minimum % 1 ~= 0 then return end
        local limit = math.min(range, context.constants.spell_distance)^2
        local count, nearest, now = 0, nil, os.time()
        for _, mob in pairs(windower.ffxi.get_mob_array() or {}) do
            if mob.distance and mob.distance <= range * range and lullabyCandidate(mob, btId, now) then
                count = count + 1
                if mob.id ~= btId and mob.distance <= limit
                    and (not nearest or mob.distance < nearest.distance
                        or (mob.distance == nearest.distance and mob.id < nearest.id))
                    and not context.hasEffect(mob, 'Sleep', 'Lullaby') then
                    nearest = mob
                end
            end
        end
        if count >= minimum then return nearest end
    end

    context.findLullabyTarget = function(options)
        local nearest = nearestLullabyAdd(options, context.bt and context.bt.id)
        context.mob = nil
        if nearest then
            return findMobMatching(nearest.id, context.constants.spell_distance, true)
        end
    end

    context.castHordeLullaby = function(options)
        local target = context.mob
        if not target then return end
        local function valid()
            local current = globals.target and globals.target:mob()
            local live = nearestLullabyAdd(options, current and current.id)
            return live and live.id == target.id
        end
        return context.useSpell(target, context.spell, false, valid)
    end

    local function matchingMembers(targets)
        local id = type(targets) == 'table' and targets.id or targets
        local expression
        if type(id) == 'number' then
            if id < 1 or id > 0xFFFFFFFF or id % 1 ~= 0 then return {} end
            expression = ('id == %.0f'):format(id)
        elseif targets == nil then
            expression = 'true'
        else
            local selectors = type(targets) == 'string' and {targets} or targets
            if type(selectors) ~= 'table' or #selectors == 0 then return {} end
            expression = createMemberNamesExpression(context, selectors)
        end
        local members = {}
        for _, member in ipairs(enumerateContextByExpression(context, ALL_MEMBER_FIELD_NAMES, expression)) do
            if member.id and not member.is_dead then members[member.id] = member end
        end
        return members
    end

    context.findMemberTargetedBy = function(enemy, targets)
        context.member = nil
        local id = type(enemy) == 'table' and enemy.id or enemy
        if type(id) ~= 'number' then return end
        local target = partyAggro.directTarget(id)
        if not target then return end
        local live = windower.ffxi.get_mob_by_id(id)
        if live and (live.status == 2 or live.status == 3 or (live.valid_target
            and (live.spawn_type ~= SPAWN_TYPE_MOB or live.charmed or not live.hpp
                or live.hpp <= 0 or not partyInfo:canShareClaimOnMob(live)))) then return end
        context.member = matchingMembers(targets)[target]
        return context.member
    end

    context.findMobTargeting = function(targets, options)
        context.mob, context.member = nil, nil
        if options ~= nil and type(options) ~= 'table' then return end
        local members = matchingMembers(targets)
        if not next(members) then return end

        local mobs, victims = {}, {}
        for id, target in partyAggro.directTargets() do
            if members[target] then
                local mob = windower.ffxi.get_mob_by_id(id)
                if mob and mob.valid_target and mob.status ~= 2 and mob.status ~= 3
                    and not mob.charmed and type(mob.distance) == 'number' then
                    mobs[#mobs + 1] = mob
                    victims[id] = members[target]
                end
            end
        end
        local mob = findMobMatching(nil, options, nil, nil, mobs)
        if mob then context.member = victims[mob.id] end
        return mob, context.member
    end
end

local function setPartyEnumerators(context)
    -- Expression selectors reserve only the final table for ordering options;
    -- preceding arguments retain their string.format positions, including nils.
    local function expressionArguments(...)
        local args={...}
        local count=select('#',...)
        local options=args[count]
        if type(options)=='table' then
            args[count]=nil; count=count-1
        else options=nil end
        return args,count,options
    end
    local function selectionArguments(...)
        local args = {...}
        local options = args[#args]
        if type(options) == 'table' and (options.randomize ~= nil or options.self_first ~= nil or options.self_last ~= nil) then
            table.remove(args)
        else
            options = nil
        end
        return args, options
    end
    -- An explicitly empty target array cancels even an existing enumeration.
    -- Keep no-argument/nil calls as the existing unrestricted selection.
    local function clearEmptySelection(...)
        local targets = ...
        if select('#', ...) == 1 and type(targets) == 'table' and next(targets) == nil then
            context.member = nil
            context.members = {}
            context.member_count = 0
            context.action.enumerators.member = nil
            return true
        end
        return false
    end
    context.partyHasJob = function(...)
        return targetSelectors.partyHasJob(context, varargs({...}))
    end
    context.findPrimaryTank = function()
        context.primary_tank = targetSelectors.primaryTank(context)
        return context.primary_tank
    end
    context.setPrimaryTank = function(member)
        if not targetSelectors.setPrimaryTank(member) then return false end
        return context.findPrimaryTank()
    end
    context.isPrimaryTank = function()
        if not context.me then return false end
        local tank=context.findPrimaryTank()
        return tank==context.me or (tank and tank.id~=nil and context.me.id~=nil
            and tank.id==context.me.id) or false
    end
    context.hasLightArts = function(member)
        return targetSelectors.hasLightArts(member or context.me)
    end
    context.hasDarkArts = function(member)
        return targetSelectors.hasDarkArts(member or context.me)
    end
    context.isHealer = function(member)
        return targetSelectors.isHealer(member or context.me)
    end
    context.isNuker = function(member)
        return targetSelectors.isNuker(member or context.me)
    end
    context.isBackupHealer = function(member)
        return targetSelectors.isBackupHealer(context,member or context.me)
    end
    context.findPrimaryHealer = function()
        context.primary_healer = targetSelectors.primaryHealer(context)
        return context.primary_healer
    end
    context.setPrimaryHealer = function(member)
        if not targetSelectors.setPrimaryHealer(member) then return false end
        return context.findPrimaryHealer()
    end
    context.isPrimaryHealer = function()
        local healer=context.findPrimaryHealer()
        return healer~=nil and context.me~=nil and (healer==context.me
            or (healer.id~=nil and healer.id==context.me.id))
    end
    -- Selector queries leave the member enumerator and selected target alone.
    local function resolvePartyMatches(targets)
        local matches = targetSelectors.orderedMembers(context, targets)
        context.party_match = matches[1]
        context.party_matches = matches
        return matches
    end
    context.partyNames = function(targets)
        local names = {}
        for index, match in ipairs(resolvePartyMatches(targets)) do
            names[index] = match.name or match.mob.name
        end
        return names
    end
    local function matchesPartyMember(matches, member)
        if not member or type(member.name) ~= 'string' then return false end
        local name = member.name:lower()
        for _, match in ipairs(matches) do
            local matchName = match.name or match.mob.name
            if matchName:lower() == name then return true end
        end
        return false
    end
    context.partyMatches = function(targets, member)
        return matchesPartyMember(resolvePartyMatches(targets), member or context.me)
    end
    context.selfMatches = function(...)
        return matchesPartyMember(targetSelectors.orderedMembers(context, varargs({...})), context.me)
    end

    -----------------------------------------------------------------------------------------
    -- Count the number of party members matching the specified expression
    context.partyCount = function(expression)
        expression = expression or 'true'

        local fn = loadstring('return ' .. expression)
        local count = 0

        for i, name in ipairs(PARTY_MEMBER_FIELD_NAMES) do
            local member = context[name]
            if member then
                setfenv(fn, member)
                if fn() then
                    count = count + 1
                end
            end
        end

        return count
    end

    ----------------------------------------------------------------------------------------
    -- Count the number of party members and allies matching the specified expression
    context.allyCount = function(expression, ...)
        expression = (expression or 'true'):format(...)

        local fn = loadstring('return ' .. expression)
        local count = 0
        
        for i, name in ipairs(PARTY_MEMBER_FIELD_NAMES) do
            local member = context[name]
            if member then
                setfenv(fn, member)
                if fn() then
                    count = count + 1
                end
            end
        end

        return count
    end

    -----------------------------------------------------------------------------------------
    local function selectMembers(results, options)
        targetSelectors.applyOptions(context,results,options)
        
        context.member = results[1]
        context.members = results
        context.member_count = #results
        context.action.enumerators.member = context.member and { data = results, at = 1}
        
        return context.member
    end

    context.partyAny = function(expression, ...)
        local args,count,options=expressionArguments(...)
        local results = enumerateContextByExpression(context, PARTY_MEMBER_FIELD_NAMES, expression, unpack(args,1,count))
        return selectMembers(results, options)
    end

    local pendingCover
    local function selectCoverageAction(options)
        local resource
        if options.spell and not options.ability and context.hasSpell(options.spell) then
            resource = context.spell
        elseif options.ability and not options.spell and context.hasAbility(options.ability) then
            resource = context.ability
        end
        local available = resource ~= nil
        -- A non-caster running the function can still report missing buffs.
        if not available and context.action._running then
            if options.spell and not options.ability then resource = findSpell(options.spell)
            elseif options.ability and not options.spell then resource = findJobAbility(options.ability) end
        end
        local targets = resource and resource.targets
        if not targets or not targets.Party or resource.prefix == '/pet' then
            return selectMembers({}, options)
        end
        local effect = options.effect or resource.status
        if not ((type(effect) == 'number' and effect > 0) or (type(effect) == 'string' and effect ~= '')) then
            return selectMembers({}, options)
        end
        local providers = options.providers
        if not providers then
            providers = {}
            for id, level in pairs(resource.levels or {}) do
                local job = resources.jobs[id]
                if job and job.ens then providers[job.ens:upper()] = level end
            end
        end
        local limit = options.max_distance
        local cover = require('./lib/party-cover')
        local now = os.clock()
        local deferred, record, covered = cover.prepare(context, options, resource, effect, now,
            windower and windower.send_ipc_message)
        local assigned, eligible, handoffs = targetSelectors.coverage(context, {
            providers=providers, max_distance=limit,
            self_target=targets.Self or false, deferred=deferred,
            include_trusts=targets.NPC and options.include_trusts ~= false
        })
        local results, missing = {}, {}
        for id, m in pairs(eligible) do
            if not covered(m) then
                missing[#missing+1] = m.name
                if available and assigned[id] then results[#results+1] = m end
            end
        end
        if not cover.monitor(context,resource.name,missing,now,options.coverage_timeout) then
            return selectMembers({}, options)
        end
        table.sort(results, function(a,b)
            if handoffs[a.id] ~= handoffs[b.id] then return handoffs[a.id] == true end
            return targetSelectors.alphabetical(a,b)
        end)
        local target = selectMembers(results, options)
        if target then
            pendingCover = {target=target, resource=resource, spell=options.spell, effect=effect, limit=limit,
                record=record}
        elseif context.action._partyCover then
            local state = context.action._partyCover
            if state.waiting ~= state.missing then
                context.log('Waiting for ' .. state.name .. ' on ' .. state.missing)
                state.waiting = state.missing
            end
        end
        return target
    end

    context.canPartyCover = function(expression, options)
        pendingCover = nil
        if type(expression) == 'table' then return selectCoverageAction(expression) end
        local assigned = targetSelectors.coverage(context, options)
        local keys = {}
        for _, key in ipairs(PARTY_MEMBER_FIELD_NAMES) do
            if context[key] and assigned[context[key].id] then keys[#keys+1] = key end
        end
        return selectMembers(enumerateContextByExpression(context, keys, expression), options)
    end

    context.usePartyCover = function()
        local plan = pendingCover
        pendingCover = nil
        if not plan then return end
        local function stillNeeded()
            local current = context.getMobByTarget(plan.target.symbol)
            return current and current.id == plan.target.id
                and (not plan.limit or (current.distance and current.distance < plan.limit))
                and current.status ~= 2 and current.status ~= 3 and not context.hasBuff(current, plan.effect)
        end
        local success, result
        if plan.spell then
            if not context.canUseSpell(plan.resource.name) then return end
            success, result = context.useSpell(plan.target, plan.resource, false, stillNeeded)
        else
            if not context.canUseAbility(plan.resource.name) then return end
            success, result = context.useAbility(plan.target, plan.resource, stillNeeded)
        end
        if success or (result and result.dispatched and (result.failed or result.timed_out)) then
            plan.record(plan.target, os.clock())
        end
        return success, result
    end

    -----------------------------------------------------------------------------------------
    -- 
    context.partyAll = function(expression, ...)
        return getNextMemberEnumerator(context, ...) or context.partyAny(expression, ...)
    end

    -----------------------------------------------------------------------------------------
    -- Choose the first currently eligible member in selector order.
    context.partyAnchorByName = function(targets, maxDistance, excludeSelf)
        local results = {}
        if targets ~= nil and not (type(targets) == 'table' and next(targets) == nil) then
            local expression = createMemberNamesExpression(context, type(targets) == 'table' and targets or {targets})
            results = enumerateContextByExpression(context, PARTY_MEMBER_FIELD_NAMES, expression)
            targetSelectors.order(context, results, targets)
        end
        local selected
        for _, candidate in ipairs(results) do
            if (not excludeSelf or candidate.id ~= context.me.id) and candidate.valid_target and not candidate.is_dead
                and type(candidate.distance) == 'number' and candidate.distance <= (maxDistance or 30) then
                selected = candidate
                break
            end
        end
        context.member = selected
        return selected
    end

    context.partyByName = function (...)
        local args, options = selectionArguments(...)
        if clearEmptySelection(unpack(args)) then return nil end
        local nextMember = getNextMemberEnumerator(context)
        if nextMember then return nextMember end
        context.partyAny(
            createMemberNamesExpression(context, 
                varargs(args)
            )
        )
        targetSelectors.order(context, context.members, varargs(args))
        targetSelectors.applyOptions(context, context.members, options)
        context.member = context.members[1]
        return context.member
    end

    -----------------------------------------------------------------------------------------
    -- Find a party or alliance member who match the given expression
    context.allyAny = function(expression, ...)
        local args,count,options=expressionArguments(...)
        local results = enumerateContextByExpression(context, ALL_MEMBER_FIELD_NAMES, expression, unpack(args,1,count))
        targetSelectors.applyOptions(context,results,options)

        context.member = results[1]
        context.members = results
        context.member_count = #results
        context.action.enumerators.member = context.member and { data = results, at = 1}

        return context.member
    end

    -----------------------------------------------------------------------------------------
    -- 
    context.allyAll = function(expression, ...)
        return getNextMemberEnumerator(context, ...) or context.allyAny(expression, ...)
    end

    -----------------------------------------------------------------------------------------
    -- Find all allies with the specified names
    context.alliesByName = function (...)
        local args, options = selectionArguments(...)
        if clearEmptySelection(unpack(args)) then return nil end
        local nextMember = getNextMemberEnumerator(context)
        if nextMember then return nextMember end
        context.allyAny(
            createMemberNamesExpression(context, 
                varargs(args)
            )
        )
        targetSelectors.order(context, context.members, varargs(args))
        targetSelectors.applyOptions(context, context.members, options)
        context.member = context.members[1]
        return context.member
    end
end

local function setArrayEnumerators(context)
    context.resetEnumerators = function (message)
        if context.action then
            context.action.enumerators = { }
            if context.action.scopes and context.action.scopes.iteration then
                context.action.scopes.iteration = { }
            end

            if type(message) == 'string' and message ~= '' then
                writeMessage('Resetting enumerators: %s':format(message))
            end

            return true
        end
    end

    -- Iterate through an array
    context.iterate = function(name, ...)
        if name == nil then
            return
        end

        if not context.action.enumerators.array then
            context.action.enumerators.array = { }
        end

        local results = nil

        -- If no name was provided and our first entry was an array
        if type(name) == 'table' then
            results = name
            name = 'default'
        end

        -- Start by grabbing the current array enumerator
        local enumerator = context.action.enumerators.array[name]
        if 
            enumerator and
            enumerator.data and
            #enumerator.data > 0 
        then
            -- Advance the enumerator
            enumerator.at = enumerator.at + enumerator.step

            -- If the new enumerator is within the array bounds, return that item
            if enumerator.at <= #enumerator.data then
                -- Store the result
                context.result          = enumerator.data[enumerator.at]
                context.results[name]   = context.result
                context.is_new_result   = true
                context.indices         = context.indices or {}
                context.indices[name]   = enumerator.at

                context.action.enumerators.array_name = name

                return context.result
            end
        end

        -- If we don'thave a valid iterator, go back to the source
        if not results then
            results = varargs({...})
        end

        -- If there are any results, we'll set up a new array enumerator and return the first item
        if #results > 0 then
            context.action.enumerators.array[name] = { name = name, data = results, at = 1, step = 1}
            
            enumerator = context.action.enumerators.array[name]
            
            -- Store the results
            context.result          = enumerator.data[enumerator.at]
            context.results[name]   = context.result
            context.is_new_result   = true
            context.indices         = context.indices or {}
            context.indices[name]   = enumerator.at

            context.action.enumerators.array_name = name

            return context.result
        end

        -- If we've gotten here, we'll clear the array enumerator
        context.action.enumerators.array[name] = nil
    end

    ---------------------------------------------------------------------------
    -- Cycle through an array, starting over once the end is reached
    context.cycle = function(name, ...)
        if name == nil then
            return
        end

        if not context.action.enumerators.array then
            context.action.enumerators.array = { }
        end

        local results = nil

        -- If no name was provided and our first entry was an array
        if type(name) == 'table' then
            results = name
            name = 'default'
        end

        -- Start by grabbing the current array enumerator
        local enumerator = context.action.enumerators.array[name]
        if 
            enumerator and
            enumerator.data and
            #enumerator.data > 0 
        then
            -- Advance the enumerator
            enumerator.at = enumerator.at + enumerator.step

            -- Loop the enumerator if we've run off the end
            if enumerator.at > #enumerator.data then
                enumerator.at = 1
            end

            -- If the new enumerator is within the array bounds, return that item
            if enumerator.at <= #enumerator.data then
                -- Store the result
                context.result          = enumerator.data[enumerator.at]
                context.results[name]   = context.result
                context.is_new_result   = true
                context.indices         = context.indices or {}
                context.indices[name]   = enumerator.at

                context.action.enumerators.array_name = name

                return context.result
            end
        end

        -- If we don'thave a valid iterator, go back to the source
        if not results then
            results = varargs({...})
        end

        -- If there are any results, we'll set up a new array enumerator and return the first item
        if #results > 0 then
            context.action.enumerators.array[name] = { name = name, data = results, at = 1, step = 1}
            
            enumerator = context.action.enumerators.array[name]
            
            -- Store the results
            context.result          = enumerator.data[enumerator.at]
            context.results[name]   = context.result
            context.is_new_result   = true
            context.indices         = context.indices or {}
            context.indices[name]   = enumerator.at

            context.action.enumerators.array_name = name

            return context.result
        end

        -- If we've gotten here, we'll clear the array enumerator
        context.action.enumerators.array[name] = nil
    end

    ---------------------------------------------------------------------------
    -- Same as cycle, but starts at the nearest point
    context.cycleNearest = function(name, ...)
        if name == nil then
            return
        end

        if not context.action.enumerators.array then
            context.action.enumerators.array = { }
        end

        local results = nil

        -- If no name was provided and our first entry was an array
        if type(name) == 'table' then
            results = name
            name = 'default'
        end

        -- Start by grabbing the current array enumerator
        local enumerator = context.action.enumerators.array[name]
        if 
            enumerator and
            enumerator.data and
            #enumerator.data > 0 
        then
            -- Advance the enumerator
            enumerator.at = enumerator.at + enumerator.step

            -- Loop the enumerator if we've run off the end
            if enumerator.at > #enumerator.data then
                enumerator.at = 1
            end

            -- If the new enumerator is within the array bounds, return that item
            if enumerator.at <= #enumerator.data then
                -- Store the result
                context.result          = enumerator.data[enumerator.at]
                context.results[name]   = context.result
                context.is_new_result   = true
                context.indices         = context.indices or {}
                context.indices[name]   = enumerator.at

                context.action.enumerators.array_name = name

                return context.result
            end
        end

        -- If we don'thave a valid iterator, go back to the source
        if not results then
            results = varargs({...})
        end

        -- If there are any results, we'll set up a new array enumerator and return the first item
        if #results > 0 then
            local start = context.nearestIndex(results) or 1
            context.action.enumerators.array[name] = { name = name, data = results, at = start, step = 1}
            
            enumerator = context.action.enumerators.array[name]
            
            -- Store the results
            context.result          = enumerator.data[enumerator.at]
            context.results[name]   = context.result
            context.is_new_result   = true
            context.indices         = context.indices or {}
            context.indices[name]   = enumerator.at

            context.action.enumerators.array_name = name

            return context.result
        end

        -- If we've gotten here, we'll clear the array enumerator
        context.action.enumerators.array[name] = nil
    end

    ---------------------------------------------------------------------------
    -- Cycle through an array, starting over once the end is reached
    context.bounce = function(name, ...)
        if name == nil then
            return
        end

        if not context.action.enumerators.array then
            context.action.enumerators.array = { }
        end

        if not context.action.results then
            context.action.results = {}
        end

        local results = nil

        -- If no name was provided and our first entry was an array
        if type(name) == 'table' then
            results = name
            name = 'default'
        end

        -- Start by grabbing the current array enumerator
        local enumerator = context.action.enumerators.array[name]

        -- Enumerator structure:
        --  - name: string
        --  - data: []
        --  - at: number
        --  - step: number

        if 
            enumerator and
            enumerator.data and
            #enumerator.data > 0 
        then
            local count = #enumerator.data 

            if 
                enumerator.at <= 1 and
                enumerator.step == -1
            then
                enumerator.at = 2
                enumerator.step = 1
            elseif 
                enumerator.at >= count and
                enumerator.step == 1
            then
                enumerator.at = count - 1
                enumerator.step = -1
            else
                enumerator.at = enumerator.at + enumerator.step
            end

            -- If the new enumerator is within the array bounds, return that item
            if enumerator.at <= count and enumerator.at >= 1 then
                -- Store the result
                context.result          = enumerator.data[enumerator.at]
                context.results[name]   = context.result
                context.is_new_result   = true
                context.indices         = context.indices or {}
                context.indices[name]   = enumerator.at

                context.action.enumerators.array_name = name

                return context.result
            end
        end

        -- If we don'thave a valid iterator, go back to the source
        if not results then
            results = varargs({...})
        end

        -- If there are any results, we'll set up a new array enumerator and return the first item
        if #results > 0 then
            context.action.enumerators.array[name] = { name = name, data = results, at = 1, step = 1}
            
            enumerator = context.action.enumerators.array[name]
            
            -- Store the results
            context.result          = enumerator.data[enumerator.at]
            context.results[name]   = context.result
            context.is_new_result   = true
            context.indices         = context.indices or {}
            context.indices[name]   = enumerator.at

            context.action.enumerators.array_name = name

            return context.result
        end

        -- If we've gotten here, we'll clear the array enumerator
        context.action.enumerators.array[name] = nil
    end

    ---------------------------------------------------------------------------
    -- Same as bounce, but starts from the nearest point
    context.bounceNearest = function(name, ...)
        if name == nil then
            return
        end

        if not context.action.enumerators.array then
            context.action.enumerators.array = { }
        end

        if not context.action.results then
            context.action.results = {}
        end

        local results = nil

        -- If no name was provided and our first entry was an array
        if type(name) == 'table' then
            results = name
            name = 'default'
        end

        -- Start by grabbing the current array enumerator
        local enumerator = context.action.enumerators.array[name]

        -- Enumerator structure:
        --  - name: string
        --  - data: []
        --  - at: number
        --  - step: number

        if 
            enumerator and
            enumerator.data and
            #enumerator.data > 0 
        then
            local count = #enumerator.data 

            if 
                enumerator.at <= 1 and
                enumerator.step == -1
            then
                enumerator.at = 2
                enumerator.step = 1
            elseif 
                enumerator.at >= count and
                enumerator.step == 1
            then
                enumerator.at = count - 1
                enumerator.step = -1
            else
                enumerator.at = enumerator.at + enumerator.step
            end

            -- If the new enumerator is within the array bounds, return that item
            if enumerator.at <= count and enumerator.at >= 1 then
                -- Store the result
                context.result          = enumerator.data[enumerator.at]
                context.results[name]   = context.result
                context.is_new_result   = true
                context.indices         = context.indices or {}
                context.indices[name]   = enumerator.at

                context.action.enumerators.array_name = name

                return context.result
            end
        end

        -- If we don'thave a valid iterator, go back to the source
        if not results then
            results = varargs({...})
        end

        -- If there are any results, we'll set up a new array enumerator and return the first item
        if #results > 0 then
            local start = context.nearestIndex(results) or 1
            context.action.enumerators.array[name] = { name = name, data = results, at = start, step = 1}
            
            enumerator = context.action.enumerators.array[name]
            
            -- Store the results
            context.result          = enumerator.data[enumerator.at]
            context.results[name]   = context.result
            context.is_new_result   = true
            context.indices         = context.indices or {}
            context.indices[name]   = enumerator.at

            context.action.enumerators.array_name = name

            return context.result
        end

        -- If we've gotten here, we'll clear the array enumerator
        context.action.enumerators.array[name] = nil
    end

    -- Get the iterator for the collection with the given name
    context.getIterator = function(name)
        return context.result and context.result[name]
    end
end

-----------------------------------------------------------------------------------------
-- 
local function setEnumerators(context, findMobMatching)
    setPartyEnumerators(context)
    setArrayEnumerators(context)
    setAggroFinders(context, findMobMatching)
end

-----------------------------------------------------------------------------------------
--
local function applyPlayerVitals(symbol, vitals)
    symbol.hp = vitals.hp
    symbol.hpp = vitals.hpp
    symbol.max_hp = vitals.max_hp
    symbol.mp = vitals.mp
    symbol.mpp = vitals.mpp
    symbol.max_mp = vitals.max_mp
    symbol.tp = vitals.tp
end

local function initContextTargetSymbol(context, symbol, debug)
    if not symbol.mob then
        symbol.targets = {}
        symbol.buffs = {}
        return
    end
    symbol.buffs = actionStateManager:getBuffsForEntity(symbol.mob,context.player)

    -- Resource target object can have these booleans: Self, Party, NPC, Player, Ally, Enemy
    symbol.targets = {
        Self = symbol.mob.id == context.player.id,
        Party = symbol.mob.in_party,
        NPC = symbol.mob.is_npc,
        Player = isMobPlayer(symbol.mob),
        Ally = symbol.mob.in_alliance,
        Enemy = symbol.mob.spawn_type == SPAWN_TYPE_MOB
    }

    -- TODO: Figure out what pets show as under the targets flags

    if symbol.targets.Self then
        -- "vitals": { "max_hp": 1393, "hpp": 84, "mp": 1274, "max_mp": 1274, "mpp": 100, "hp": 1175, "tp": 0 },
        
        local player = context.player
        applyPlayerVitals(symbol, player.vitals)
        
        -- Main job and main job level
        symbol.main_job = player.main_job
        symbol.main_job_level = player.main_job_level
        symbol.level = symbol.main_job_level

        -- Sub job and sub job level
        symbol.sub_job = player.sub_job
        symbol.sub_job_level = player.sub_job_level

        -- Flag to determine if you're at the master level
        symbol.is_mastered = (player.superior_level == 5)

        symbol.skills = player.skills
        symbol.item_level = player.item_level

        symbol.symbol2 = 'me'
    elseif symbol.member then
        symbol.name = symbol.member.name
        symbol.hp = symbol.member.hp
        symbol.hpp = symbol.member.hpp
        symbol.mp = symbol.member.mp
        symbol.mpp = symbol.member.mpp
        symbol.tp = symbol.member.tp

    else
        symbol.name = symbol.mob.name
        symbol.hpp = symbol.mob.hpp
    end

    -- Cursor and dynamically resolved players have no party-member wrapper.
    -- Attach cached job information to every non-self player symbol.
    if symbol.targets.Player and not symbol.targets.Self then
        local jobInfo = globals.ipc_job_info and globals.ipc_job_info[symbol.mob.name]
        if jobInfo then
            symbol.main_job = jobInfo.main_job
            symbol.main_job_level = jobInfo.main_job_level
            symbol.sub_job = jobInfo.sub_job
            symbol.sub_job_level = jobInfo.sub_job_level
        end
    end

    -- Set the shared properties
    if symbol.targets.Player and symbol.mob.valid_target and entityPosition.byId(symbol.mob.id, context.zone_id) then
        applyMobOverrides(symbol.mob)
    end
    symbol.name = symbol.mob.name
    symbol.id = symbol.mob.id
    symbol.index = symbol.mob.index
    symbol.distance = math.sqrt(symbol.mob.distance or 0)
    symbol.center_distance = symbol.distance
    symbol.model_size = symbol.mob.model_size
    symbol.model_scale = symbol.mob.model_scale

    targetMetadata.apply(symbol,symbol.mob,context.player.id)
    if symbol.targets.Player then
        entityPosition.apply(symbol,symbol.mob,context.me,context.zone_id)
        symbol.center_distance = symbol.distance
        symbol.has_mob_data = not symbol.mob.position_only
    end

    if symbol.is_player then
    end


    if not settings.useRawDistances and (not symbol.targets.Player or symbol.valid_target) then
        if
            symbol.distance and symbol.distance ~= 0
        then
            local my_size = context.me and context.me.model_size or 0
            local mob_size = symbol.model_size or 0

            symbol.distance = math.max(
                0,
                symbol.distance - ((mob_size + my_size) * 0.75)
            )

            -- local tick = os.clock()
            -- if tick - (last_raw_output_tick or 0) > 3 then
            --     print('raw: %.2f, calc: %.2f':format(symbol.center_distance, symbol.distance))
            --     last_raw_output_tick = tick
            -- end
        end
    end

    if symbol.is_mob then
        -- Set the has_claim flag when someone in the party has claimed the mob
        if tonumber(symbol.mob.claim_id or 0) > 0 and context.party1_by_id[symbol.mob.claim_id] then
            symbol.has_claim = true
        end
    end

    -- Trusts
    if symbol.is_trust then
        local models = symbol.mob.models
        local metadata = getTrustPartyMeta(symbol.name, models and models[1])
        
        if metadata then
            symbol.meta = metadata
            symbol.is_non_interactive = context_boolean(metadata.non_interactive)
            symbol.is_interactive = not symbol.is_non_interactive
            symbol.is_magic_trust = context_boolean(
                not symbol.is_non_interactive and (meta.jobs_with_mp[metadata.main_job] or meta.jobs_with_mp[metadata.sub_job]))
            symbol.main_job = metadata.main_job
            symbol.sub_job = metadata.sub_job
            if context.party_leader and context.party_leader.main_job_level then
                symbol.main_job_level = context.party_leader.main_job_level
            else
                symbol.main_job_level = context.me and context.me.main_job_level or 0
            end
        end
    end

    if symbol.hpp == nil then
        symbol.hpp = 0
        symbol.hp = 0
    end

    -----------------------------------------------------------------
    -- Save the vertical/z distance offset
    if  context.me and context.me.z and symbol.z then
        symbol.offset_z     = symbol.z - context.me.z
        symbol.delta_z      = math.abs(symbol.offset_z)
        symbol.distance_z   = symbol.delta_z
    end

    -----------------------------------------------------------------
    -- Perform a name match on the specified value
    symbol.isNameMatch = function(test)
        if type(test) == 'string' then
            test = string.lower(test or '')
            return 
                test ~= '' and (
                test == string.lower(symbol.name or '') or
                test == string.lower(symbol.symbol or '') or
                test == string.lower(symbol.symbol2 or '')
            )
        end
    end

    symbol.in_spell_range   = not not (symbol.center_distance and symbol.center_distance <= 20
        and (not symbol.targets.Player or symbol.valid_target))
    symbol.in_ra_range      = not not (symbol.center_distance and symbol.center_distance <= 25
        and (not symbol.targets.Player or symbol.valid_target))
    symbol.is_participant   = not not symbol.valid_target and not symbol.is_dead and symbol.in_spell_range
    
    -- symbol.checkAbilityRange = function(ability)
    --     if type(ability) ~= 'table' then
    --         ability = findJobAbility(ability)
    --     end

    --     local range = (tonumber(ability.range) or 2) + 4
    --     return symbol.center_distance < range
    -- end

    -----------------------------------------------------------------
    -- Check for buffs
    symbol.hasBuff = function(buffs)
        return context.hasBuff(symbol, buffs)
    end
    symbol.hasEffect = symbol.hasBuff
    if symbol.mob.position_only then symbol.mob = nil end
end

local function positionOnlyPlayer(position, name, inParty, inAlliance)
    return {id=position.id, name=name, spawn_type=SPAWN_TYPE_PLAYER, valid_target=false,
        in_party=inParty, in_alliance=inAlliance, position_only=true}
end

local function rosterMob(context, member, inParty)
    if not member then return end
    if member.mob then return member.mob end
    if member.zone and member.zone ~= context.zone_id then return end
    local cached = entityPosition.byId(member.id, context.zone_id)
        or entityPosition.byName(member.name, context.zone_id)
    if cached then
        return positionOnlyPlayer(cached, member.name, inParty, true)
    end
end

-----------------------------------------------------------------------------------------
--
local function loadContextTargetSymbols(context, target)
    -- Fill in all symbols

    -- Set up the "me" symbol
    context.me = { symbol = 'me', mob = windower.ffxi.get_mob_by_target('me') }
    initContextTargetSymbol(context, context.me)
    context.self = context.me

    -- Set up a target representing the cursor
    context.cursor = { symbol = 't', mob = windower.ffxi.get_mob_by_target('t') }
    if context.cursor.mob then
        initContextTargetSymbol(context, context.cursor)
    else
        context.cursor = nil
    end
    
    -- Set up the t/bt symbols
    if type(target) == 'table' then
        context.t = { 
            symbol = 't',
            symbol2 = 'bt',
            mob = target,
            is_apex = context_is_apex(target.name),
            is_locus = context_is_locus(target.name),
            is_apex_tier = context_is_apex_tier(target.name)
        }
        initContextTargetSymbol(context, context.t)
        context.bt = context.t
    else
        context.t = nil
        context.bt = nil
    end
    context.target_acquired = context.cursor ~= nil and context.bt ~= nil
        and context.cursor.valid_target and context.cursor.id == context.bt.id

    -- Set up the pet symbol
    local pet = windower.ffxi.get_mob_by_target('pet')
    if pet then
        context.pet = { symbol = 'pet', mob = pet }
        initContextTargetSymbol(context, context.pet)
    else
        context.pet = nil
    end

    -- Set up the scan symbol
    local scan = windower.ffxi.get_mob_by_target('scan')
    if scan then
        context.scan = { symbol = 'scan', mob = scan }
        initContextTargetSymbol(context, context.scan)
    else
        context.scan = nil
    end

    -- We'll store the list of trusts in our main party. Trusts can't be called in 
    -- an alliance, so this is all we need.
    context.party1_trusts = {}
    context.party_trusts = context.party1_trusts
    context.pinfo = {}

    local cpi = actionStateManager:getCapacityPointInfo()
    context.job_points = tonumber(cpi and cpi.jobPoints) or 0
    context.spent_job_points = tonumber(cpi and cpi.spentJobPoints) or 0
    context.total_job_points = tonumber(cpi and cpi.totalJobPoints) or 0

    local conquest = actionStateManager:getConquestInfo()
    context.conquest_points = conquest and tonumber(conquest.conquestPoints) or 0
    context.imperial_standing = conquest and tonumber(conquest.imperialStanding) or 0

    local currencies = actionStateManager:getCurrencyInfo()
    context.currencies = currencies or {}
    context.escha_beads = currencies and tonumber(currencies['Escha Beads']) or nil
    context.escha_silt = currencies and tonumber(currencies['Escha Silt']) or nil
    context.gallimaufry = currencies and tonumber(currencies['Gallimaufry']) or nil
    context.mog_segments = currencies and tonumber(currencies['Mog Segments']) or nil
    context.domain_points = currencies and tonumber(currencies['Domain Points']) or nil
    context.domain_points_today = currencies and tonumber(currencies['Domain Points Earned Today']) or nil
    context.hallmarks = currencies and tonumber(currencies['Hallmarks']) or nil
    context.badges_of_gallantry = currencies and tonumber(currencies['Badges of Gallantry']) or nil

    local mpi = actionStateManager:getMeritPointInfo()
    context.merit_points = tonumber(mpi and mpi.current) or 0

    local cs = actionStateManager:getCharStatInfo()
    context.master_level = tonumber(cs and cs.masterLevel) or 0
    context.item_level = tonumber(cs and cs.itemLevel) or 0
    context.su_level = tonumber(cs and cs.suLevel) or 0
    context.nation = tonumber(cs and cs.nation) or 0
    context.nation_rank = tonumber(cs and cs.nationRank) or 0
    context.unity = tonumber(cs and cs.unity) or 0
    context.unity_rank = tonumber(cs and cs.unityRank) or 0
    context.unity_accolades = tonumber(cs and cs.unityAccolades) or 0

    -- Transfer all point-related additions into the 'me' object for consistency
    context.me.job_points = context.job_points
    context.me.spent_job_points     = context.spent_job_points
    context.me.total_job_points     = context.total_job_points
    --
    context.me.conquest_points      = context.conquest_points
    context.me.imperial_standing    = context.imperial_standing
    context.me.escha_beads          = context.escha_beads
    context.me.escha_silt           = context.escha_silt
    context.me.gallimaufry          = context.gallimaufry
    context.me.mog_segments         = context.mog_segments
    context.me.domain_points        = context.domain_points
    context.me.domain_points_today  = context.domain_points_today
    context.me.hallmarks            = context.hallmarks
    context.me.badges_of_gallantry  = context.badges_of_gallantry
    --
    context.me.merit_points         = context.merit_points
    --
    context.me.master_level         = context.master_level
    context.me.item_level           = context.item_level
    context.me.su_level             = context.su_level
    context.me.nation               = context.nation
    context.me.nation_rank          = context.nation_rank
    context.me.unity                = context.unity
    context.me.unity_rank           = context.unity_rank
    context.me.unity_accolades      = context.unity_accolades

    context.waiting_for_trusts = false

    context.vars.last_raise = context.vars.last_raise or {}

    for i = 0, 5 do
        local p = 'p' .. i
        local a1 = 'a1' .. i
        local a2 = 'a2' .. i

        context[p] = nil
        local partyMob = rosterMob(context, context.party[p], true)
        if partyMob then
            local mob = partyMob
            context[p] = { symbol = p, mob = mob, member = context.party[p], targets = {}, in_party = true, in_alliance = true }
            initContextTargetSymbol(context, context[p])

            context.party1_by_id[mob.id] = context[p]
            if mob.index then context.party1_by_index[mob.index] = context[p] end

            context.alliance_by_id[mob.id] = context[p]
            if mob.index then context.alliance_by_index[mob.index] = context[p] end

            -- Store party leader info as well
            if context.party.party1_leader == mob.id then
                context[p].is_party_leader = true
                context.party_leader = context[p]
            else
                context[p].is_party_leader = false
            end

            -- Add trusts to the list
            if mob.spawn_type == SPAWN_TYPE_TRUST then
                --print('found trust [%s] with status=%d / interactive=%s':format(mob.name, mob.status, context[p].is_interactive and 'yes' or 'no'))
                context.party1_trusts[#context.party1_trusts + 1] = context[p]

                -- Indicate whether trusts are fully engaged
                if 
                    context[p].is_interactive and
                    mob.status == STATUS_IDLE
                then
                    context.waiting_for_trusts = true
                end
            else
                if not context[p].is_dead then
                    -- Clear raise info if the mob is dead
                    context.vars.last_raise[mob.id] = nil
                    context[p].can_raise = false
                else
                    -- Allow raise attempts every 5 minutes by default
                    context[p].can_raise = context.vars.last_raise[mob.id] == nil or (context.time - context.vars.last_raise[mob.id]) > 300
                end                        
            end

            -- Save an array of members by name
            context.pinfo[mob.name] = context[p]
        end

        context[a1] = nil
        if context.party[a1] then
            local mob = rosterMob(context, context.party[a1], false)
            if mob then
                context[a1] = { symbol = a1, mob = mob, member = context.party[a1], targets = {}, in_party = false, in_alliance = true }

                initContextTargetSymbol(context, context[a1])

                context.alliance_by_id[mob.id] = context[a1]
                if mob.index then context.alliance_by_index[mob.index] = context[a1] end

                if not context[a1].is_dead then
                    -- Clear raise info if the mob is dead
                    context.vars.last_raise[mob.id] = nil
                    context[a1].can_raise = false
                else
                    -- Allow raise attempts every 5 minutes by default
                    context[a1].can_raise = context.vars.last_raise[mob.id] == nil or (context.time - context.vars.last_raise[mob.id]) > 300
                end
            end
        end

        context[a2] = nil
        if context.party[a2] then
            local mob = rosterMob(context, context.party[a2], false)
            if mob then
                context[a2] = { symbol = a2, mob = mob, member = context.party[a2], targets = {}, in_party = false, in_alliance = true }

                initContextTargetSymbol(context, context[a2])

                context.alliance_by_id[mob.id] = context[a2]
                if mob.index then context.alliance_by_index[mob.index] = context[a2] end

                if not context[a2].is_dead then
                    -- Clear raise info if the mob is dead
                    context.vars.last_raise[mob.id] = nil
                    context[a2].can_raise = false
                else
                    -- Allow raise attempts every 5 minutes by default
                    context[a2].can_raise = context.vars.last_raise[mob.id] == nil or (context.time - context.vars.last_raise[mob.id]) > 300
                end
            end
        end
    end

    context.party1_count = (context.party and tonumber(context.party.party1_count)) or 1
    context.party_count = context.party1_count
    context.pinfo.count = context.party_count

    -- If we are the leader, or if we are the only one in the party, save that info
    if
        context.party == nil or
        context.party.party1_count == 1 or
        context.party.party1_leader == context.me.id
    then
        -- It is indeed possible for p0 to be null; on death, for example.
        if 
            not context.p0 
        then
            context.p0 = context.me
        end

        context.party_leader = context.p0
        context.p0.is_party_leader = true
        context.me.is_party_leader = true
    end

    -- Set up an easy way to identify the party leader's target and battle target
    local leader = context.party_leader
    if leader and leader.valid_target and leader.target_index and leader.target_index > 0 then
        --print('leader2: %s':format(leader and leader.name or 'nil'))
        local leader_t = windower.ffxi.get_mob_by_index(leader.target_index)
        context.party_leader_t = leader_t
        if leader_t and leader_t.valid_target then
            leader_t.distance = math.sqrt(leader_t.distance)
            leader_t.buffs = actionStateManager:getBuffsForEntity(leader_t,context.player)
            if leader.is_engaged then            
                if leader_t.claim_id and leader_t.claim_id > 0 and context.party1_by_id[leader_t.claim_id] then
                    context.party_leader_bt = leader_t
                end
            end
        end
    end

    context.num_trusts = context.party1_trusts and #context.party1_trusts or 0
end

-----------------------------------------------------------------------------------------
--
local function loadContextEntities(context, target)
    loadContextTargetSymbols(context, target)
    local function findPlayerSymbol(name)
        local candidate = windower.ffxi.get_mob_by_name(name)
        local mob = candidate and windower.ffxi.get_mob_by_id(candidate.id)
        local cached = isMobPlayer(candidate) and entityPosition.byId(candidate.id, context.zone_id)
            or entityPosition.byName(name, context.zone_id)
        if not (mob and isMobPlayer(mob) and (mob.valid_target or cached)) then
            if not cached then return end
            mob = positionOnlyPlayer(cached, cached.name or name)
        end
        local symbol = {symbol=mob.name, mob=mob}
        initContextTargetSymbol(context, symbol)
        return symbol
    end

    context.findPlayer = function(name)
        name = makePlayerName(name)
        context.player_result = type(name) == 'string' and findPlayerSymbol(name) or nil
        return context.player_result
    end

    --------------------------------------------------------------------------------------
    -- Find a player by name
    context.findByName = function(...)
        local names = varargs({...})
        context.find_result = nil

        if #names > 0 then
            local mobs = windower.ffxi.get_mob_array()

            for i = 1, #names do
                local name = names[i]
                if type(name) == 'string' then
                    if mobs then
                        name = string.lower(name)
                        for key, mob in pairs(mobs) do
                            if string.lower(mob.name) == name then
                                local _mob = windower.ffxi.get_mob_by_id(mob.id)
                                if _mob and _mob.valid_target then
                                    local f = { symbol = _mob.name, mob = _mob }
                                    initContextTargetSymbol(context, f)

                                    context.find_result = f
                                    return context.find_result
                                end
                            end
                        end
                    end
                    local player = findPlayerSymbol(name)
                    if player then
                        context.find_result = player
                        return player
                    end
                end
            end
        end
    end

    -- Resolve a recently broadcast position without promoting it to a normal
    -- target. IPC positions are useful beyond Windower's targeting range, but
    -- only while fresh and in the same zone as this context.
    context.ipcPositionById = function(id)
        if type(id) ~= 'number' or id <= 0 or id ~= math.floor(id) or id == math.huge then
            error('ipcPositionById: expected a positive numeric entity ID')
        end
        return entityPosition.byId(id, context.zone_id)
    end
end

local function makeActionContext(actionType, time, target, mobEngagedTime, battleScope, party, variableState)
    local inventory=variableState and variableState.equipment and variableState.equipment.inventory or inventory
    local eventRuntime=globals.event_system and globals.event_system.runtime
    local eventPath=eventRuntime and eventRuntime.config.path
    local context = {
        actionType = actionType,
        time = time,
        game_info = windower.ffxi.get_info(),
        strategy = getTargetStrategy(),
        is_casting = globals.isSpellCasting,
        is_ranged_attacking = globals.isRangedAttacking,
        gambit = {
            enabled = globals.enabled,
            namespace = settingsPaths.getLoadedNamespace(),
            entrypoint = settings.actionInfo and settings.actionInfo.name,
            entrypoint_path = settings.actionInfo and settings.actionInfo.fileName,
            entrypoint_relative = settings.actionInfo and settingsPaths.namespaceRelativeFile(settings.actionInfo.fileName),
            entrypoint_name = settings.actionInfo and settings.actionInfo.fileName and
                settings.actionInfo.fileName:gsub('\\','/'):gsub('%.[jJ][sS][oO][nN]$',''),
            events = eventPath and eventPath:gsub('\\','/'):match('([^/]+)%.[jJ][sS][oO][nN]$'),
            events_path = eventPath,
            events_name = eventPath and eventPath:gsub('\\','/'):gsub('%.[jJ][sS][oO][nN]$',''),
            events_relative = eventPath and settingsPaths.namespaceRelativeFile(eventPath),
            event_namespace = eventPath and settingsPaths.fileNamespace(eventPath),
            last_ability = globals.last_ability and {
                id = globals.last_ability.id, 
                name = globals.last_ability.name, 
                element = globals.last_ability.element,
                time = globals.last_ability.time,
                age = time - globals.last_ability.time,
                target=targetMetadata.refresh(globals.last_ability.target,windower.ffxi),
            },
            last_spell = globals.last_spell and {
                id = globals.last_spell.id, 
                name = globals.last_spell.name, 
                element = globals.last_spell.element,
                time = globals.last_spell.time,
                status = globals.last_spell.status,
                age = time - globals.last_spell.time,
                target=targetMetadata.refresh(globals.last_spell.target,windower.ffxi),
            },
            strategy = getTargetStrategy(),
            distance = settings.maxDistance,
            distance_z = settings.maxDistanceZ,
            follow_distance = require('./lib/follow-distance').get(settings),
        },
        mobTime = mobEngagedTime or 0,
        scopes = {
            battle = battleScope,
            zone = globals.zoneEntryTime
        },
        battleScope = battleScope,
        skillchain = actionStateManager:getSkillchain(target),
        party_weapon_skill = actionStateManager:getPartyWeaponSkillInfo(target),
        vars = variableState and variableState.vars or actionStateManager.vars
    }

    -- Session variables are process-local observations: they survive action,
    -- event, and namespace reloads, but not an addon unload/reload.
    local sessionVariables=require('./lib/session-variables')
    context.session=sessionVariables.values()
    context.session_vars=context.session
    context.getSessionVar=sessionVariables.get
    context.setSessionVar=sessionVariables.set
    context.resetSessionVar=sessionVariables.reset

    -- Alias the 'gambit' context var as 'settings' (for backcompat)
    movementReservations.attach(context, function() smartMove:cancelJob() end)
    local reactions=require('./lib/reactions')
    local movementAvailable=context.movementAvailable
    context.movementAvailable=function(target, allowTargetedTurnHold)
        return not reactions.blocksMovement(target and target.id, allowTargetedTurnHold) and movementAvailable()
    end
    context.reactions={faceAway=reactions.faceAway,release=reactions.release,
        active=reactions.active,state=reactions.state,suppresses=reactions.suppresses,handle=reactions.handle,
        isStatusOnlySpell=reactions.isStatusOnlySpell}
    context.reactions.blocksSpell=function(id)
        return reactions.blocksAction('spell',resources.spells[id])
    end
    context.reactions.respond=function()
        if reactions.immediateMovement() then return false end
        if not context_any(context.actionType,'idle','idle_battle','battle','pull') then return false end
        return require('./lib/reaction-movement').run({
            available=function()
                local player=windower.ffxi.get_player()
                return globals.enabled and globals.actionsEnabled~=false and not globals.isSpellCasting and player
                    and (player.status==0 or player.status==1) and movementAvailable()
                    and not context.hasBuff('Bind','Sleep','Stun','Petrification','Terror')
            end,
            mob=windower.ffxi.get_mob_by_id,
            me=function() return windower.ffxi.get_mob_by_target('me') end,
            start=function(x,y) return smartMove:moveTo(x,y) end,
            cancel=function(id) smartMove:cancelJob(id,true) end,
            job=function() return smartMove:getJobInfo() end,
            clock=os.clock,sleep=coroutine.sleep,tolerance=smartMove.tolerance,
        })
    end
    engagementHelpers.attach(context)
    require('./lib/relative-alignment').attach(context,{
        mob=windower.ffxi.get_mob_by_id,
        me=function() return windower.ffxi.get_mob_by_target('me') end,
        immobilized=function() return require('./lib/movement-afflictions').current(windower.ffxi) end,
        start=function(x,y) return smartMove:moveTo(x,y,true) end,
        cancel=function(id) return smartMove:cancelJob(id,true) end,
        job=function(id) return smartMove:getJobInfo(id,true) end,
        tolerance=smartMove.tolerance or 0.33,
    })
    context.approachWithinRange = function(target,distance,options)
        return require('./lib/approach-range').run(target,distance,options,{
            available=function() return context.movementAvailable() and context.hasMovementReservation() end,
            immobilized=function() return require('./lib/movement-afflictions').current(windower.ffxi) end,
            mob=windower.ffxi.get_mob_by_id,
            me=function() return windower.ffxi.get_mob_by_target('me') end,
            start=function(x,y) return smartMove:moveTo(x,y,true) end,
            cancel=function(id) smartMove:cancelJob(id,true) end,
            job=function(id) return smartMove:getJobInfo(id,true) end,
            clock=os.clock,sleep=coroutine.sleep,tolerance=smartMove.tolerance,
        })
    end
    context.settings = context.gambit

    local globalVars = variableState and variableState.vars or actionStateManager.vars
    local originalVars = variableState and variableState.original or actionStateManager.originalVars
    local scopeState = not variableState and actionStateManager.variableScopes
    local scopedAction
    local scopedStates
    local function scopeId()
        local action=context.action
        if scopeState and action~=scopedAction then
            scopedStates=scopeState.activate(action and action._variableScope)
            scopedAction=action
        end
        return action and action._variableScope
    end
    context._originalVars = originalVars
    if scopeState then
        local function capturedScopes() return scopedStates end
        local scopedVars = scopeState.view(scopeId,false,capturedScopes)
        local scopedOriginal = scopeState.view(scopeId,true,capturedScopes)
        local globalOriginal = actionStateManager.originalVars
        context.vars = nil
        context._originalVars = nil
        setmetatable(context, {__index=function(_, key)
            if key == 'vars' then return scopeId() and scopedVars or globalVars end
            if key == '_originalVars' then return scopeId() and scopedOriginal or globalOriginal end
        end})
        -- Lua 5.1 does not honor __pairs. Expressions can still iterate vars.
        context.pairs = function(value)
            if value == scopedVars then return pairs(scopeState.snapshot(scopeId,capturedScopes)) end
            return pairs(value)
        end
    end
    context.getVarGlobal = function(name) return variableValues.get(globalVars, name) end
    local globalHelpers = {vars=globalVars, _originalVars=originalVars}
    attachVariableHelpers(globalHelpers)
    context.setVarGlobal = globalHelpers.setVar
    -- Event variables are intentionally request-local. Provide an explicit
    -- bridge for observations that must publish durable state to actions and
    -- panel expressions without weakening that isolation.
    local actionVariables={vars=actionStateManager.vars,_originalVars=actionStateManager.originalVars}
    attachVariableHelpers(actionVariables)
    context.getActionVar=actionVariables.getVar
    context.setActionVar=actionVariables.setVar
    context.resetActionVar=actionVariables.resetVar
    -- Event variables are isolated; checklist state always belongs to automation.
    local checklistVariables={vars=actionStateManager.vars}
    attachVariableHelpers(checklistVariables)
    checklist.attach(context,checklistVariables.getVar,checklistVariables.setVar)

    context.skillchain_trigger_time = 
        (context.skillchain and context.skillchain.time) or 
        (context.party_weapon_skill and context.party_weapon_skill.time) or
        0
    if context.skillchain and context.skillchain.time then
        context.skillchain_age = os.clock() - context.skillchain.time
    else
        context.skillchain_age = math.huge
    end

    context.target = target
    context.player = windower.ffxi.get_player()
    context.party = party or windower.ffxi.get_party() or {}

    context.game_time = { hour = 0, minute = 0, day = 0 }
    context.is_day = false
    context.is_night = false
    if context.game_info then
        ------------------------------------
        -- Time info
        if context.game_info.time then
            -- game_info.time is the number of game minutes since Vanadiel midnight
            context.game_time.hour = math.floor(context.game_info.time / 60)
            context.game_time.minute = context.game_info.time % 60
            context.is_day = context.game_time.hour >= 6 and context.game_time.hour < 18
            context.is_night = not context.is_day

            -- game_info.day is the id of the current day, from 0-7:
            --  Firesday, Earthsday, Watersday, Windsday, Iceday, Lightningday, Lightsday, Darksday
            local day = resources.days[context.game_info.day]
            context.game_time.day = day.id
            context.game_time.day_name = day.name
            context.game_time.day_element = day.element
            context.game_time.yesterday = (day.id - 1) % 8
            context.game_time.tomorrow = (day.id + 1) % 8
        end

        ------------------------------------
        -- Zone info
        context.zone_id = context.game_info.zone
        context.zone = context.zone_id and resources.zones[context.zone_id] or nil
        context.zone_name = context.zone and context.zone.name
        context.zone_search = context.zone and context.zone.search

        ------------------------------------
        -- Weather info
        context.weather_id = context.game_info.weather
        context.weather = context.weather_id and resources.weather[context.weather_id]
        context.weather_element = context.weather and context.weather.element and resources.elements[context.weather.element] and resources.elements[context.weather.element].name

        ------------------------------------
        -- Moon info
        context.moon_phase_id = context.game_info.moon_phase
        context.moon_phase = context.moon_phase_id and resources.moon_phases[context.moon_phase_id]
        context.moon_phase_name = context.moon_phase and context.moon_phase.name
    end

    -- Store a mapping of id->member and index->member for the party
    context.party1_by_id = {}
    context.party1_by_index = {}

    context.alliance_by_id = {}
    context.alliance_by_index = {}

    -- Must be called after the player and party have been assigned
    loadContextEntities(context, target)

    --------------------------------------------------------------------------------------
    -- Writes a concatenation of all arguments to the action log
    context.log = function (...) 
        local messages = varargs({...})
        local output = ''
        for i, message in pairs(messages) do
            if type(message) == 'boolean' then
                message = context_iif(message, 'true', 'false')
            elseif type(message) == 'table' then
                if #message > 0 then
                    message = table.concat(message, ', ')
                else
                    message = ''
                end
            end
            output = output .. tostring(message or '') .. ' '
        end

        writeMessage('%s %s':format(
            text_gray('[action]'),
            text_cornsilk(output)
        ))

        return true
    end

    --------------------------------------------------------------------------------------
    -- Write a formatted (printf-style) string to the action log
    context.logf = function(fmt, ...)
        if type(fmt) == 'string' then
            return context.log(fmt:format(...))
        end
    end

    --------------------------------------------------------------------------------------
    -- Writes all array elements, line by line, to the action log
    context.logArray = function(...)
        local args = {...}

        if type(args[1]) == 'table' then
            args = args[1]
        end
        
        if #args > 0 then
            for i = 1, #args do
                context.log('  %d. %s':format(i, tostring(args[i] or 'nil')))
            end
        else
            context.log('  (no results)')
        end
    end

    --------------------------------------------------------------------------------------
    -- Writes each argument to the log as a separate line item
    context.logEach = function(...)
        local logs = varargs({...})
        for i, _log in ipairs(logs) do
            local log = trimString(_log)
            if log ~= '' then
                context.log('  ' .. log)
            end
        end

        return true
    end

    --------------------------------------------------------------------------------------
    --
    context.debug = function (...) 
        local messages = varargs({...})
        local output = ''
        for i, message in pairs(messages) do
            if type(message) == 'boolean' then
                message = context_iif(message, 'true', 'false')
            end
            output = output .. tostring(message or '') .. ' '
        end

        if settings.verbosity >= VERBOSITY_DEBUG then
            writeMessage('%s %s':format(
                text_gray('[action.d]', Colors.debug),
                output
            ))

            return true
        end
    end

    --------------------------------------------------------------------------------------
    --
    context.equip = function(slot, name)
        local augments = nil
        if type(slot)=='table' and slot.lock_when~=nil then
            if not slot.slot then return end
            context.equipMany({[slot.slot]=slot})
            return true
        end
        
        if slot == nil and name == nil then
            if context.item then
                -- We have nothing, but there's a context item. Use that.
                slot = context.item.slot
                name = context.item.name
                augments = context.item.matched_augments
            end
        else
            if type(slot) == 'table' then
                -- Assume slot is an item
                name = slot.name
                slot = slot.slot
                augments = slot.matched_augments
            elseif type(name) == 'table' and (#name>0 or name.var~=nil or name.lock_when~=nil) then
                if not slot then return end
                context.equipMany({[slot]=name})
                return true
            elseif type(name) == 'table' then
                -- Assume name is an item
                augments = name.matched_augments
                name = name.name or name.equipment or name.gear or name.item
                if not slot then
                    slot = name.slot
                end
            end
        end

        if type(slot) == 'string' and not name then
            name = context.item and context.item.name
            augments = context.item and context.item.matched_augments
        end

        if not slot or not name then
            return
        end

        local items = {}
        items[1] = {
            name = name,
            slot = slot,
            augments = augments
        }

        context.equipMany(items)

        return true
    end

    -- Explicitly send an equipment request for the selected inventory item,
    -- bypassing only the cached "already equipped" comparison.
    context.forceEquip = function(slot,item)
        item=item or context.item
        if type(slot)~='string' or type(item)~='table' then return end
        local count=inventory.force_equip(slot,item)
        if count and count>0 then return count end
    end

    context.sanitizeEquipmentList = function(allow_simple_strings, ...)
        local entries = varargs({...})
        if type(entries[1]) == 'string' then
            -- SIMPLIFY: Allow items to be specified as a sequence of slot/name pairs as separate arguments.
            -- This won't allow augment specifications, but it's easy to use for static changes.

            -- The allow_simple_strings flag means that string lists will be interpreted as items only,
            -- without slot information.
            if not allow_simple_strings then
                local _entries = {}
                for i = 1, #entries, 2 do 
                    local slot = entries[i]
                    local equipment = entries[i + 1]

                    if slot and equipment then
                        _entries[slot] = { equipment = equipment }
                    end
                end
                entries = _entries
            end
        else
            entries = ...

            if #entries > 0 then
                -- BACKCOMPAT: Maintain compatibility with equipment specified in the old way. It used to 
                -- be an array of objects with slot/item/augment info.
                if #entries > 0 then
                    local _entries = {}
                    for i, entry in ipairs(entries) do
                        local slot = entry.slot
                        local equipment = entry.equipment or entry.item or entry.gear or entry.name
                        if slot and equipment then
                            _entries[slot] = { equipment = equipment, augments = entry.augments,lock_when=entry.lock_when }
                        end
                    end
                    entries = _entries
                end
            else
                if entries.equipment or entries.name or entries.item or entries.gear then
                    -- Sometimes we may have a single, non-array entry specified. Promote that to an
                    -- array of one for the sake of data uniformity.
                    entries = { entries }
                else
                    -- Copy the slot into the entry itself for easier reference later
                    local equipmentEntries = {meta=entries.meta}
                    for slot, entry in pairs(entries) do
                        if slot ~= 'meta' then
                            entry=equipmentHelpers.references.resolve(entry,context.getVar)
                            if entry~=nil then
                                if type(entry)=='string' then
                                    equipmentEntries[slot]={name=entry,slot=slot}
                                else
                                    entry.slot = slot
                                    equipmentEntries[slot] = entry
                                end
                            end
                        end
                    end
                    entries = equipmentEntries
                end
            end
        end

        return entries
    end

    --------------------------------------------------------------------------------------
    -- Checks to see if any equipment changes could occur, without actually making
    -- any equipment changes. Follows the same input pattern as equipMany.
    context.checkEquipMany = function(...)
        local entries = context.sanitizeEquipmentList(false, ...)
        local count = inventory.equip_many(entries, nil, true)
        if count > 0 then
            return count
        end
    end

    --------------------------------------------------------------------------------------
    -- Attempt to change multiple equipment items at once. Returns the number of equipment
    -- changes if any changes occurred, or nil if no changes occurred.
    context.equipMany = function(...)
        local profile=require('./lib/load-profile')
        context.equipment_set = nil
        local entries = profile.measure('equipment input sanitize',context.sanitizeEquipmentList,false,...)
        local input = ...
        context.equipment_set = type(input)=='table' and input or entries
        local count = profile.measure('equipment equip_many',inventory.equip_many,entries)
        if count > 0 then
            return count
        end
    end

    --------------------------------------------------------------------------------------
    -- Save all known effective slots before optional changes. Later equip/equipMany
    -- calls are covered by the same restore point, including phase-local plans.
    context.equipPush = function(...)
        context.equipment_set = nil
        local captured,snapshot=pcall(inventory.snapshot_equipment)
        if not captured then
            pcall(writeError,'Equipment push skipped: '..tostring(snapshot))
            table.insert(context.vars._.eq_stack,{removed={}})
            return
        end
        local hasGear=select('#',...)>0
        local count=0
        if hasGear then
            local entries=context.sanitizeEquipmentList(false,...)
            local input=...
            context.equipment_set=type(input)=='table' and input or entries
            count=inventory.equip_many(entries)
        end
        table.insert(context.vars._.eq_stack,{removed=snapshot})
        if count > 0 then
            return count
        end
        if not hasGear then return true end
    end

    -- Restore the original lifecycle snapshot in one request, discarding pushes.
    context.equipRestore = function()
        return equipmentHelpers.restore(context.vars._.eq_stack, inventory)
    end

    context.equipPop = function()
        if #context.vars._.eq_stack > 0 then
            local latest = table.remove(context.vars._.eq_stack)
            if latest and latest.removed then
                local count=inventory.restore_equipment(latest.removed)
                return count>0 and count or nil
            end
        end

    end

    -- Push a stop request to the currently running function, if any. Has no effect
    -- if not running as a function.
    context.stopFunction = function()
        if context.action and context.action._running then
            context.action._fn_exiting = true
            return true
        end
    end
    context.stopFunc = context.stopFunction

    -- Determine if you're currently running as a function
    context.runningAsFunction = function()
        return context.action and context.action._running
    end
    context.runningAsFunc = context.runningAsFunction

    -- Get the current function's iteration, or nil of not a function
    context.functionIteration = function()
        return context.action and context.action._running and context.action._fn_iteration
    end
    context.fnIteration = context.functionIteration

    --------------------------------------------------------------------------------------
    --
    -- Match target-processing's enemy selection. On multi-enemy fights
    -- Windower's <bt> can still refer to the boss while <t> is an add.
    context.skillchainTargetReady = function(id)
        if not id then return false end
        local target = windower.ffxi.get_mob_by_target('t')
        if not target or target.spawn_type ~= SPAWN_TYPE_MOB then
            target = windower.ffxi.get_mob_by_target('bt')
        end
        return target and target.id == id and target.valid_target and target.hpp ~= 0
    end

    context.canUseWeaponSkill = function (...)
        -- Match the lower-level readiness check before resolving candidates.
        if context.player.vitals.tp < 1000 then return end
        if context.vars.ws and context.vars.ws.execution_guard and
            not context.skillchainTargetReady(context.bt and context.bt.id) then return end
        
        local weaponSkills = varargs({...})
        local abilities = windower.ffxi.get_abilities()
        local rangedEquipment
        local rangedEquipmentChecked=false

        for key, _weaponSkill in ipairs(weaponSkills) do
            weaponSkill = findWeaponSkill(_weaponSkill)
            if weaponSkill then
                local equipmentReady=true
                -- This check ensures that ranged weapon skills only pass this check if appropriate ammo is also equipped
                --  Note: Archery==25, Marksmanship==26                
                if weaponSkill.skill==25 or weaponSkill.skill==26 then
                    if not rangedEquipmentChecked then
                        rangedEquipment=inventory.get_ranged_equipment()
                        rangedEquipmentChecked=true
                    end
                    equipmentReady=rangedEquipment~=nil and rangedEquipment.valid==true
                        and rangedEquipment.weapon and rangedEquipment.weapon.skill==weaponSkill.skill
                end
                local target    = weaponSkill.targets.Self and context.me or context.bt
                local suppress  = reactions.suppresses('weapon_skills') or
                    (context.vars.__suppress_weapon_skills and target == context.bt and not context.runningAsFunction())

                if equipmentReady and not suppress then
                    if require('./lib/weapon-skill-position').inRange(weaponSkill, target) then
                        if canUseWeaponSkill(
                            context.player,
                            weaponSkill,
                            abilities) 
                        then
                            context.weapon_skill = weaponSkill
                            return key
                        end
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    --
    context.isNextSkillchainer = function(threshold, participants, min_tp)
        if type(participants) == 'table' then
            min_tp = math.clamp(tonumber(min_tp) or 1000, 1000, 3000)
            threshold = math.clamp(tonumber(threshold) or 800, 0, min_tp)

            for i = 1, #participants do
                local participant = makePlayerName(participants[i])
                if participant then
                    local member = context.pinfo[participant]
                    if member and member.valid_target and member.is_engaged and member.distance and member.distance < 20 then
                        -- If this member is at or above the tp threshold, we will always end here.
                        -- We will return true if and only if the member is yourself.
                        if member.tp >= threshold then
                            return not not member.is_me and member.tp >= min_tp
                        end
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- 
    context.onWeaponSkills = function(on_ws_array, tryAlternatives)
        if type(on_ws_array) == 'table' and #on_ws_array > 0 then
            if not context.skillchaining() then
                for i = 1, #on_ws_array do
                    local entry = on_ws_array[i]
                    if entry and entry.use then
                        if context.partyUsingWeaponSkillMapped2(entry.party_using) then
                            local mine = context.isNextSkillchainer(entry.threshold, entry.participants)
                            -- nil means nobody qualifies. False reserves the branch for
                            -- another fighter or one still building TP above threshold.
                            if not tryAlternatives then return mine and context.canUseWeaponSkill(entry.use) end
                            if mine ~= nil then return mine and context.canUseWeaponSkill(entry.use) or false end
                        end
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Determines if the stage 2 closer for the currently examined weapon skill is ready to go.
    context.isInitialCloserReady = function (stage_1, stage_2)
        --if 1 == 1 then return true end

        if context.weapon_skill and type(stage_2) == 'table' and type(stage_2.on_ws) == 'table' then

            for i = 1, #stage_2.on_ws do
                local entry = stage_2.on_ws[i]
                if 
                    type(entry) == 'table' and
                    type(entry.use) == 'table' and
                    type(entry.party_using) == 'table' and
                    #entry.use > 0
                then
                    if 
                        --type(entry.party_using) ~= 'table' or                           -- If it's not a table, assume all weapon skills
                        --#entry.party_using == 0 or                                      -- If it's an empty table, assume all weapon skills
                        --arrayIndexOfStrI(entry.party_using, context.weapon_skill.name)  -- Otherwise, check for a match
                        entry.party_using[string.lower(context.weapon_skill.name)]
                    then
                        -- If the participants are not defined, this is a default handler and we'll just return true
                        if type(entry.participants) ~= 'table' or #entry.participants == 0 then
                            return true
                        end

                        local next_threshold = math.clamp((entry.threshold or stage_2.threshold or stage_1.threshold or 800) * 0.75, 0, 1000)

                        for j = 1, #entry.participants do
                            local participant = entry.participants[j]
                            if participant then
                                local member = context.pinfo[participant]
                                if 
                                    member and 
                                    (not member.is_me or multiStageParticipants.canSelfClose(entry.include_self, participant)) and
                                    member.valid_target and
                                    member.is_engaged and
                                    member.distance and member.distance < 20
                                then
                                    -- If this member is at or above the tp threshold, we will always end here.
                                    -- We will return true if and only if the member is yourself.
                                    if member.tp >= next_threshold then
                                        return true
                                    end
                                end
                            end
                        end

                        return
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Determine if you are the multistage opener and are ready to go.
    -- Prepare a multi-stage plan without checking combat readiness or selecting a skill.
    context.compileMultiStage = function(multi_stage)
        local stages = type(multi_stage) == 'table' and multi_stage.stages
        if type(stages) ~= 'table' or #stages == 0 then return false end
        local preset
        if multi_stage.settings_name then
            preset = context.getVar('ws.multi_stage_settings.' .. multi_stage.settings_name)
            assert(type(preset) == 'table', 'Multi-stage settings preset not found: ' .. tostring(multi_stage.settings_name))
        end
        local scope = scopeState and scopeId()
        if scope then
            return true, multiStageParticipants.prepareScoped(multi_stage, context, compile_multi_stage, preset, scopeState, scope)
        end
        return true, multiStageParticipants.prepare(multi_stage, context, compile_multi_stage, preset)
    end

    context.isNextMultiStageOpener = function(multi_stage)
        if not context.partyUsingWeaponSkill() then
            local stage = context.isNextMultiStager(multi_stage)
            return stage == 1
        end
    end

    --------------------------------------------------------------------------------------
    -- Determine if you are the next multistage closer and are ready to go.
    context.isNextMultiStageCloser = function(multi_stage)
        if context.partyUsingWeaponSkill2() then
            local stage = context.isNextMultiStager(multi_stage)
            return stage and stage > 1
        end
    end

    --------------------------------------------------------------------------------------
    -- Determine if you are the next multistage participant and are ready to go.
    context.isNextMultiStager = function (multi_stage, max_stage)
        local stage_meta = multi_stage and multi_stage.stages or nil
        if not stage_meta then
            return
        end

        local max_stage = tonumber(max_stage) or math.huge
        max_stage = math.max(max_stage, 1)

        if type(stage_meta) == 'table' and #stage_meta > 0 then

            local compiled, plan = context.compileMultiStage(multi_stage)
            if not compiled then return end
            multi_stage = plan
            if multi_stage._unavailable_continuation then return end
            stage_meta = multi_stage.stages

            local party_using_weapon_skill = context.partyUsingWeaponSkill()
            local skillchaining = context.skillchaining()

            local stage = nil

            -- Stage 1: Always return if no weapon skills are being used. This is an early exit to prevent us from continuing
            -- through all the other stage checks if a WS is not active. If a WS *is* in effect, we will return success iff
            -- we can use a stage weapon skill and we are the next participant up.
            if not party_using_weapon_skill then
                local delay = tonumber(multi_stage.restart_delay) or 0
                if delay > 0 and not actionStateManager:skillchainRestartReady(context.bt, delay) then
                    return
                end
                stage = stage_meta[1]
                local closer = stage_meta[2]
                if stage and closer and closer.generated then
                    if context.isNextSkillchainer(stage.threshold, stage.participants, multi_stage.min_start_tp) then
                        for _, skill in ipairs(stage.use or {}) do
                            if context.canUseWeaponSkill({skill}) and context.isInitialCloserReady(stage, closer) then
                                return 1
                            end
                        end
                    end
                    return
                end

                return 
                    stage and 
                    context.canUseWeaponSkill(stage.use) and 
                    context.isNextSkillchainer(stage.threshold, stage.participants, multi_stage.min_start_tp) and
                    (stage_meta[2] == nil or context.isInitialCloserReady(stage, stage_meta[2])) and
                    1
            end

            -- Stop here if our max stage is 1
            if max_stage == 1 then return end

            -- Stage 2: Always return if a weapon skill is in effect but there's no skillchain. This is an early exit to prevent
            -- us from continuing through the other stage checks if a SC is not active. We return success iff we are the next
            -- participant up and can use an appropriate closing weapon skill.
            --
            -- Note that stage 2 is special, simply due to the fact that it's the only one that looks for WS combos rather than
            -- SC reactions. This is why we have a sequence of different opener WS's and how to close them.            
            if party_using_weapon_skill and not skillchaining then
                stage = stage_meta[2]

                if stage and stage.restart_on_ws then
                    local recovery = context.onWeaponSkills(stage.restart_on_ws, true)
                    if recovery ~= nil then return recovery and 2 end
                end

                return 
                    stage and
                    context.onWeaponSkills(stage.on_ws) and
                    2
            end

            -- Stop here if our max stage is 1
            if max_stage == 2 then return end

            -- Stage 3+: If we're skillchaining, we'll check for the first stage defined to handle that specific SC.
            -- We'll always return if we find a stage that handles it, regardless of whether we are the one responsible
            -- for handling it.
            if skillchaining then
                for stage_number = 3, #stage_meta do
                    stage = stage_meta[stage_number]
                    if 
                        type(stage) == 'table' and (
                            (type(stage.on_sc) == 'table' and #stage.on_sc > 0) or
                            (type(stage.on_sc) == 'string' and stage.on_sc ~= '')
                        )
                    then
                        if context.skillchaining2(stage.on_sc) then
                            return 
                                context.canUseWeaponSkill(stage.use) and 
                                context.isNextSkillchainer(stage.threshold, stage.participants) and
                                stage_number
                        end
                    end

                    -- Stop here if this was our max stage
                    if max_stage == stage_number then return end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Determine if the player has any of the specified weapon skills, regardless of
    -- whether they can be used at the given time.
    context.hasWeaponSkill = function(...)
        local weaponSkills = varargs({...})
        local abilities = windower.ffxi.get_abilities()

        for key, _weaponSkill in ipairs(weaponSkills) do
            weaponSkill = findWeaponSkill(_weaponSkill)
            if weaponSkill then
                if hasWeaponSkill(
                    context.player,
                    weaponSkill,
                    abilities) 
                then
                    context.weapon_skill = weaponSkill
                    return key
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Given a list of spells, find the usable subset
    context.usableSpells = function (...)
        local spells = varargs({...})
        local results = {}

        local known_spells = windower.ffxi.get_spells()
        local recasts = windower.ffxi.get_spell_recasts()
        local player = windower.ffxi.get_player()

        for key, _spell in ipairs(spells) do
            spell = findSpell(_spell)
            if canUseSpell(player, spell, recasts, known_spells) ~= nil then
                arrayAppend(results, spell.name)
            end
        end

        return results
    end

    --------------------------------------------------------------------------------------
    -- Configurable encounter observations and JSON-defined conditions.
    context.encounters = {
        configure=function(name,definition,parameters) require('./lib/encounter-state').configure(name,definition,parameters) end,
        remove=function(name) require('./lib/encounter-state').remove(name) end,
        state=function(name,target)
            local state=require('./lib/encounter-state').get(name,target or context.bt)
            context.encounter_state=state
            return state
        end,
        evaluate=function(name,condition,target) return require('./lib/encounter-state').evaluate(name,condition,target or context.bt,context) end
    }

    --------------------------------------------------------------------------------------
    -- Abyssea monster observations and the red weapon/WS search policy.
    context.abyssea = {}
    context.abyssea.getWeaknesses = function(target)
        local info=windower.ffxi.get_info()
        return variableValues.copy(require('./lib/abyssea-weakness').get(info and info.zone,target or context.bt))
    end
    local function procActivationCheck(config, color)
        local condition = config.is_active
        local kind = type(condition)
        local field = 'Invalid '..color..' proc is_active: '
        assert(condition == nil or kind == 'function' or kind == 'string' or kind == 'table',
            field..'expected expression string, array of strings, or function')
        if kind == 'table' then
            local count = 0
            for key, value in pairs(condition) do
                assert(type(key) == 'number' and key % 1 == 0 and key >= 1 and key <= #condition and type(value) == 'string',
                    field..'expected contiguous array of expression strings')
                count = count + 1
            end
            assert(count == #condition, field..'expected contiguous array of expression strings')
        end
        return function()
            if config.enabled == false then return false end
            local current = config.is_active
            if current == nil then return true end
            if type(current) == 'function' then return current() end
            return context.evaluateAll(current, config)
        end
    end
    local function runWeaponProc(config,policy,color)
        policy.validate(config)
        local active=procActivationCheck(config,color)
        if not active() then return end
        local info=windower.ffxi.get_info()
        if not config.allow_outside_abyssea and not require('./lib/abyssea-weakness').isZone(info and info.zone) then return end
        local target=context.bt
        if not target then return end
        if config.ws_allow_list and not config.ws_allow_list[target.name] then return end
        if config.ws_black_list and config.ws_black_list[target.name] then return end
        local function current(slot)
            slot=slot or 'main'
            local item=inventory.find_equipment_in_slot(slot,nil,true)
            if not item and color=='blue' and slot=='main' then return {id=0,skill=1,key='unarmed',slot='main'} end
            return item and {id=item.id,name=item.name,skill=item.item and item.item.skill,slot=slot,
                key=table.concat({item.id,item.bagId or '-',item.localId or '-'},':')}
        end
        local function resolve(gear,wanted)
            local slots=wanted and {wanted} or color=='blue' and {'main','range'} or {'main'}
            local reason='no configured item for the required slot'
            for _,slot in ipairs(slots) do
                local reference=gear
                if type(gear)=='table' and (gear.main or gear.range) then reference=gear[slot] end
                local item=reference and inventory.find_item(reference,{equippable=true})
                if item then
                    local r,player=item.item,context.player
                    if (not r.jobs or r.jobs[player.main_job_id]) and (not r.level or r.level<=player.main_job_level) then
                        local observed=context.abyssea.getWeaknesses(target)
                        local weakness=observed and observed[color] or {}
                        local hint=not weakness.triggered and weakness[policy.hintField] or nil
                        if #policy.candidates(config,hint,findWeaponSkill,r.skill)>0 then
                            return {id=item.id,name=item.name,skill=r.skill,slot=(r.skill==25 or r.skill==26) and 'range' or 'main',
                                key=table.concat({item.id,item.bagId or '-',item.localId or '-'},':')}
                        end
                        reason='weapon type has no WS in the selected pool/hint'
                    elseif r.level and r.level>player.main_job_level then
                        reason='level requirement is too high'
                    else
                        reason='not usable by current main job '..tostring(player.main_job_id)
                    end
                elseif reference then
                    reason='item not found in equippable bags'
                end
            end
            return nil,reason
        end
        return policy.step(config,target,context.abyssea.getWeaknesses(target),{
            resource=findWeaponSkill,current=current,resolve=resolve,active=active,
            clock=os.clock,log=context.log,debug=function(message) writeDebug(message) end,
            usable=function(names)
                local result={}
                for _,name in ipairs(context.usableWeaponSkills(names)) do
                    local ws=findWeaponSkill(name)
                    if ws and ((ws.skill~=25 and ws.skill~=26) or current('ammo')) then result[#result+1]=name end
                end
                return result
            end,
            ready=function(name)
                local ws=findWeaponSkill(name)
                if ws and (ws.skill==25 or ws.skill==26) and not current('ammo') then return false end
                return context.canUseWeaponSkill(name)
            end,
            waitReason=function(name)
                local player=windower.ffxi.get_player()
                if player and player.vitals and player.vitals.tp<1000 then return 'need 1000 TP' end
                local ws=findWeaponSkill(name)
                if ws and not require('./lib/weapon-skill-position').inRange(ws, target) then
                    return 'target is out of weapon-skill range'
                end
                if ws and (ws.skill==25 or ws.skill==26) and not current('ammo') then return 'ammunition is not equipped' end
                return 'weapon skill is not ready (status or suppression)'
            end,
            use=function(name)
                local ws=findWeaponSkill(name)
                local slot=ws and (ws.skill==25 or ws.skill==26) and 'range' or 'main'
                local selected=current(slot)
                local ammo=slot=='range' and current('ammo')
                if not selected then return false end
                local blockedByCondition
                local landed,result=context.useWeaponSkill(name,function()
                    local live=windower.ffxi.get_mob_by_id(target.id)
                    local observed=context.abyssea.getWeaknesses(target)
                    if not live or live.id~=target.id or live.index~=target.index or live.hpp==0 then return false end
                    blockedByCondition=not active()
                    if blockedByCondition then return false end
                    local equipped=current(slot)
                    if not equipped or equipped.key~=selected.key then return false end
                    if slot=='range' then
                        local liveAmmo=current('ammo')
                        if not ammo or not liveAmmo or ammo.key~=liveAmmo.key then return false end
                    end
                    if observed and observed[color].triggered and config.on_stagger~='full_rotation' then return false end
                    local element=observed and not observed[color].triggered and observed[color][policy.hintField] or nil
                    local candidates=policy.candidates(config,element,findWeaponSkill,equipped.skill)
                    for _,candidate in ipairs(context.usableWeaponSkills(candidates)) do
                        if candidate==name then return true end
                    end
                    return false
                end,true,target.id)
                return landed,blockedByCondition or (result and not result.dispatched and result.outcome=='reloaded')
            end,
            allowed=function()
                local live=windower.ffxi.get_mob_by_id(target.id)
                local observed=context.abyssea.getWeaknesses(target)
                return live and live.id==target.id and live.index==target.index and live.hpp>0 and active()
                    and (not observed or not observed[color].triggered or config.on_stagger=='full_rotation')
            end,
            equip=function(gear,slot)
                if type(gear)=='table' and (gear.main or gear.range) then return context.equipMany(gear) end
                return context.equipMany({[slot or 'main']=gear})
            end,
        })
    end
    context.abyssea.runRedProc = function(config)
        return runWeaponProc(config,require('./lib/abyssea-red'),'red')
    end
    context.abyssea.runBlueProc = function(config)
        return runWeaponProc(config,require('./lib/abyssea-blue'),'blue')
    end
    context.abyssea.runYellowProc = function(config)
        local yellow=require('./lib/abyssea-yellow')
        yellow.validate(config)
        local active=procActivationCheck(config,'yellow')
        local info=windower.ffxi.get_info()
        if not config.allow_outside_abyssea and not require('./lib/abyssea-weakness').isZone(info and info.zone) then return end
        local target=context.bt
        if not target then return end
        if config.ws_allow_list and not config.ws_allow_list[target.name] then return end
        if config.ws_black_list and config.ws_black_list[target.name] then return end
        if not active() then return end
        local function allowed(name)
            -- Backline casters may have no game battle target. Validate the
            -- monster selected by Gambit rather than requiring melee engagement.
            local live=windower.ffxi.get_mob_by_id(target.id)
            if not live or live.id~=target.id or live.index~=target.index or live.hpp==0 then return false end
            local observed=context.abyssea.getWeaknesses(target)
            local weakness=observed and observed.yellow or {}
            if weakness.triggered and config.on_stagger~='full_rotation' then return false end
            local element=not weakness.triggered and weakness.element or nil
            return yellow.matches(findSpell(name),element)
        end
        return yellow.step(config,target,context.abyssea.getWeaknesses(target),{
            resource=findSpell,log=context.log,
            clock=os.clock,busy=function() return actionStateManager:isActing() end,
            debug=function(message) writeDebug(message) end,
            ready=function(name)
                return (not target.distance or target.distance<=20) and context.canUseSpell(name)
            end,
            waitReason=function(name)
                if target.distance and target.distance>20 then return 'target is beyond the 20-yalm search limit' end
                local spell=findSpell(name)
                local player=windower.ffxi.get_player and windower.ffxi.get_player()
                if spell and player and player.vitals and (player.vitals.mp or 0)<(spell.mp_cost or 0) then return 'insufficient MP for candidates' end
                if context.vars.__suppress_offensive_magic or reactions.suppresses('offensive_magic') then return 'offensive magic is suppressed' end
                local learned=windower.ffxi.get_spells and windower.ffxi.get_spells()
                if spell and learned and not learned[spell.id] then return 'some candidates are not learned' end
                local timers=windower.ffxi.get_spell_recasts and windower.ffxi.get_spell_recasts()
                if spell and timers and (timers[spell.recast_id or spell.id] or 0)>0 then return 'candidate spells are on recast' end
                return 'candidate unavailable: status, job, spell setup, suppression, or tools'
            end,
            prepare=function(name)
                local tools=config.tools and config.tools[name]
                if not tools then return true end
                if context.findItemInInventory(tools.items or {}) then return true end
                for _,bag in ipairs(tools.bags or {}) do
                    if context.findUsableItem(bag) and context.freeInventorySlots()>1 and context.useItem(context.me) then
                        context.wait(1)
                        return not not context.findItemInInventory(tools.items or {})
                    end
                end
                return false
            end,
            allowed=function(name) return active() and allowed(name) end,
            use=function(name)
                local blockedByCondition
                local success,result=context.useSpell(target,name,false,function()
                    blockedByCondition=not active()
                    return not blockedByCondition and allowed(name) and context.canUseSpell(name)
                end)
                return success,result,blockedByCondition or (result and not result.dispatched and result.outcome=='reloaded')
            end,
        })
    end
    setmetatable(context.abyssea,{
        __index=function(self,key)
            if key=='weaknesses' then return self.getWeaknesses() or {red={},yellow={},blue={}} end
        end,
    })
    -- Given a list of weapon skills, find the usable subset.
    context.usableWeaponSkills = function (...)
        local weaponSkills = varargs({...})
        local abilities = windower.ffxi.get_abilities()
        local results = {}

        for key, _weaponSkill in ipairs(weaponSkills) do
            weaponSkill = findWeaponSkill(_weaponSkill)
            if isUsableWeaponSkill(
                weaponSkill,
                abilities) 
            then
                arrayAppend(results, weaponSkill.name)
            end
        end

        return results
    end

    --------------------------------------------------------------------------------------
    --
    context.useWeaponSkill = function (weaponSkill, validate, requireLanded, targetId)
        --if weaponSkill == nil then weaponSkill = context.weapon_skill end
        weaponSkill = weaponSkill or context.weapon_skill
        if type(weaponSkill) == 'string' then weaponSkill = findWeaponSkill(weaponSkill) end

        if 
            type(weaponSkill) == 'table' and
            type(weaponSkill.prefix) == 'string' and
            type(weaponSkill.name) == 'string' and
            type(weaponSkill.targets) ~= nil
        then
            
            if weaponSkill.targets.Self then
                targetId = context.me.id
            else
                local position = require('./lib/weapon-skill-position')
                local explicit = targetId ~= nil
                targetId = targetId or (context.bt and context.bt.id)
                local function currentTarget()
                    if not targetId then return end
                    local mob
                    if explicit then mob = windower.ffxi.get_mob_by_id(targetId)
                    else mob = windower.ffxi.get_mob_by_target('t') end
                    if mob and mob.id == targetId then
                        return position.liveTarget(weaponSkill, mob, context.me, settings.useRawDistances)
                    end
                end
                local function facing(mob)
                    local offset = directionality.facingOffsetAmount(mob)
                    return offset and directionality.radToDeg(offset) <= 10
                end
                local target = currentTarget()
                if not target then return false end
                if not facing(target) then
                    if not context.faceTarget(target) then return false end
                    context.wait(0.5)
                end
                local guard = validate
                validate = function()
                    local live = currentTarget()
                    return live and facing(live) and (not guard or guard())
                end
            end
            local policy = {result_timeout=3,padding=1,validate=validate,require_landed=requireLanded}
            local options = context.vars and context.vars.frontline_engagement
            local trace
            if options and (options.angle=='cover_front' or options.angle=='cover_radial')
                and options.coverage and options.coverage.diagnostics then
                trace = require('./lib/coverage-diagnostics').begin(context,options,weaponSkill,targetId,policy,windower)
            end
            local success,result = sendObservedAction(actionCategories.WEAPON_SKILL,weaponSkill,targetId,context,policy,false)
            if trace then trace(result) end
            return success,result
        end
        return false,require('./lib/action-wait').result({outcome='failed'})
    end

    --------------------------------------------------------------------------------------
    -- Retries must stay responsive without repeating the same preparation
    -- announcement on every evaluation. A completed WS ends the attempt.
    context.prepareSkillchain = function(role)
        local action, skill = context.action, context.weapon_skill
        local id = context.bt and context.bt.id
        local previous = action._skillchainNotice
        local now = os.clock()
        if previous and previous.id == id and previous.skill == skill.name and
            previous.role == role and now < previous.expires then return end
        action._skillchainNotice = {id=id, skill=skill.name, role=role, expires=now+8}
        return context.logf('Preparing to %s SC with %s at %s...', role,
            context._tblue(skill.name), context._tgreen(context.me.tp .. ' tp'))
    end

    context.useSkillchainWeaponSkill = function()
        local guard = context.vars.ws.execution_guard
        local id = context.bt and context.bt.id
        local validate, targetId
        if guard then
            validate = function()
                return context.skillchainTargetReady(id) and context.execute(guard)
            end
            if not validate() then return end
            targetId = context.weapon_skill.targets.Self and context.me.id or id
        end
        local success, result = context.useWeaponSkill(nil, validate, nil, targetId)
        if success then context.action._skillchainNotice = nil end
        return success, result
    end

    -- Find items in any of your bags
    context.findItem = function(item)
        context.item = inventory.find_item(item)
        return context.item
    end

    -- Inspect static item metadata without changing the inventory item selected
    -- by findEquippableItem/findUsableItem and subsequent action commands.
    context.itemInfo = function(item)
        context.item_info = nil
        if type(item)=='table' and item.item then item=item.item end
        context.item_info = findItem(item)
        return context.item_info
    end

    --------------------------------------------------------------------------------------
    -- Find usable items in any of your bags
    context.findUsableItem = function(item)
        context.item = inventory.find_item(item, { usable = true })
        return context.item
    end

    -- Resource-name resolution uses the shared resource cache. Ownership is
    -- queried live, so acquiring/consuming key items never leaves stale state.
    context.findKeyItem = function(name)
        context.key_item = nil
        local resource = findKeyItem(name)
        if not resource then return end
        for _,id in ipairs(windower.ffxi.get_key_items() or {}) do
            if id == resource.id then
                context.key_item = resource
                return resource
            end
        end
    end

    -- Find the item equipped in the specified slot
    context.findEquipmentInSlot = function(slot, confirmed)
        context.item = inventory.find_equipment_in_slot(slot,nil,confirmed)
        return context.item
    end

    -- Inspect confirmed equipment, keeping the current action's item selection intact.
    context.slotInfo = function(slot)
        context.slot_info = nil
        if type(slot) ~= 'string' then return nil end
        context.slot_info = equipmentHelpers.slotInfo(inventory.find_equipment_in_slot(slot,nil,true), slot)
        return context.slot_info
    end

    --------------------------------------------------------------------------------------
    -- Determine if any of the specified items are in your inventory
    context.findItemInInventory = function(...)
        local args = varargs({...})
        if #args > 0 then
            local items = windower.ffxi.get_items()
            local flags = {
                usable = true,
                inventory = true
            }
            for i, item in ipairs(args) do
                context.item = inventory.find_item(item, flags, items)
                if context.item then
                    return true
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Determine if all of the specified items are in the inventory. The argument list
    -- is the names of all items to check, with each item optionally followed by
    -- a number representing how many are required. If no number is specified, the
    -- count is assumed to be one (1).
    context.findItemsInInventory = function (...)
        local args = varargs({...})
        local num_missed = 0
        local num_hit = 0

        local flags = {
            usable = true,
            inventory = true
        }

        local items = windower.ffxi.get_items()

        local i = 1
        local count = #args
        local verbose = not arrayIndexOfStrI(args, '-silent')
        local last_result = nil

        while i <= count do
            local item = args[i]

            if item == '-silent' then
                verbose = false  -- This should already be set
            else
                if type(item) == 'string' then
                    -- If we actually got a count, skip past it the next time
                    local count = tonumber(args[i + 1])
                    if count then
                        i = i + 1
                    else
                        count = 1
                    end

                    local result = inventory.find_item(item, flags, items)
                    if result and result.count >= count then
                        num_hit = num_hit + 1
                        last_result = result
                    else
                        if verbose then
                            context.log('Item was not found in inventory: %s%s':format(
                                text_item(item, Colors.cornsilk),
                                count > 1 and text_number(' x%d':format(count), Colors.cornsilk) or ''
                            ))
                        end
                        num_missed = num_missed + 1
                    end
                else
                    num_missed = num_missed + 1
                end
            end

            i = i + 1
        end

        context.item = last_result

        -- writeMessage('num_hit: %d, num_missed: %d':format(num_hit, num_missed))

        return num_hit > 0 and num_missed == 0
    end

    --------------------------------------------------------------------------------------
    -- Determine if all of the specified items are in the inventory. The argument list
    -- is the names of all items to check, with each item optionally followed by
    -- a number representing how many are required. If no number is specified, the
    -- count is assumed to be one (1).
    context.findItemsInInventory = function (...)
        local args = varargs({...})
        local num_missed = 0
        local num_hit = 0

        local flags = {
            usable = true,
            inventory = true
        }

        local items = windower.ffxi.get_items()

        local i = 1
        local count = #args
        local verbose = not arrayIndexOfStrI(args, '-silent')
        local last_result = nil

        while i <= count do
            local item = args[i]

            if item == '-silent' then
                verbose = false  -- This should already be set
            else
                if type(item) == 'string' then
                    -- If we actually got a count, skip past it the next time
                    local count = tonumber(args[i + 1])
                    if count then
                        i = i + 1
                    else
                        count = 1
                    end

                    local result = inventory.find_item(item, flags, items)
                    if result and result.count >= count then
                        num_hit = num_hit + 1
                        last_result = result
                    else
                        if verbose then
                            context.log('Item was not found in inventory: %s%s':format(
                                text_item(item, Colors.cornsilk),
                                count > 1 and text_number(' x%d':format(count), Colors.cornsilk) or ''
                            ))
                        end
                        num_missed = num_missed + 1
                    end
                else
                    num_missed = num_missed + 1
                end
            end

            i = i + 1
        end

        context.item = last_result

        -- writeMessage('num_hit: %d, num_missed: %d':format(num_hit, num_missed))

        return num_hit > 0 and num_missed == 0
    end

    --------------------------------------------------------------------------------------
    -- 
    context.freeInventorySlots = function()
        -- safe: {
        --     1: {
        --         count: int,
        --         status: int,
        --         id: int,
        --         slot: int,
        --         bazaar: int,
        --         extdata: string,
        --     },
        --     2: {...},
        --     ...
        -- }
        -- locker: {...}
        -- sack: {...}
        -- case: {...}
        -- satchel: {...}
        -- inventory: {...}
        -- storage: {...}
        -- temporary: {...}
        -- wardrobe: {...}
        -- treasure: {...}
        -- gil: int

        local bag_info = windower.ffxi.get_bag_info(0)

        --print(json.stringify(bag_info))

        local info = bag_info and bag_info.inventory or bag_info

        if info and info.enabled then
            --print('%d / %d':format(info.count, info.max))
            return info.max - info.count
        end

        return 0        
    end

    --------------------------------------------------------------------------------------
    -- Find equippable items in any of your bags
    context.findEquippableItem = function(...)
        local entries = context.sanitizeEquipmentList(true, ...)
        context.item = nil
        local all_items = windower.ffxi.get_items()
        for key, entry in ipairs(entries) do
            context.item = inventory.find_item(
                entry,
                { equippable = true },
                all_items
            )

            if context.item then
                return context.item
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Find the first equippable item from the list that is NOT currently equipped
    context.findUnequippedItem = function(...)
        local entries = context.sanitizeEquipmentList(true, ...)        
        context.item = nil

        local flags = { equippable = true, equipped = false }
        local all_items = windower.ffxi.get_items()
        for key, entry in pairs(entries) do
            local item = inventory.find_item(
                entry,
                flags,
                all_items)

            if item then
                context.item = item
                return context.item
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Get information about the ranged gear you have equipped
    context.canRangedAttack = function()
        -- Read the client's live equipment slots. Projected equipment is useful
        -- while planning swaps, but an exhausted ammo slot can otherwise retain a
        -- stale bag reference that later points at newly created, unequipped ammo.
        local info = inventory.get_ranged_equipment(true)
        context.ranged = info

        return info and info.valid
    end
    context.canRA = context.canRangedAttack

    --------------------------------------------------------------------------------------
    --
    context.canUseItem = function(...)
        -- Can't use items while in a mog house, or when afflicted with certain statuses
        if
            context.game_info.mog_house or
            context.hasBuff(LOCKING_BUFFS)
        then
            context.item = nil
            return
        end

        local items = varargs({...}, context.item and context.item.name)
        if type(items) == 'table' then
            for key, _item in ipairs(items) do
                local info = inventory.find_item(_item, { usable = true })   
                if info then
                    local item = info.item
                    --writeJsonToFile('./data/%s.info.json':format(_item), info)
                    if 
                        (item.level == nil or context.player.main_job_level >= item.level) and
                        (item.jobs == nil or item.jobs[context.player.main_job_id] == true)
                    then
                        context.item = info
                        return key
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Request a fresh Currency 2 packet. The response updates currency values on a
    -- later action cycle; this function intentionally does not wait for it.
    context.refreshCurrencies = function()
        requestCurrencies()
        return true
    end

    --------------------------------------------------------------------------------------
    -- Engage with the current cursor target or an explicit enemy, if idle.
    context.engage = function (target, allowTargetedTurnHold)
        local targetId = type(target) == 'table' and target.id or target
        if reactions.blocksMovement(targetId, allowTargetedTurnHold) then return false end
        local player = windower.ffxi.get_player()
        if player and player.status == STATUS_IDLE then
            if target ~= nil then
                if type(targetId) ~= 'number' or not targetAndEngage(targetId) then return false end
                context.wait(1)
                return true
            end
            local t = context.getMobByTarget('t')
            if t and t.spawn_type == SPAWN_TYPE_MOB then
                -- Cursor acquisition may already have sent an engage packet while
                -- get_player() still reports idle. Never toggle that engagement off.
                context.sendCommand('input /attack on')
                context.wait(1)

                return true
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Disengage from your current battle target, if engaged
    context.disengage = function ()
        local player = windower.ffxi.get_player()
        if player and player.status == STATUS_ENGAGED then
            context.sendCommand('input /attack off')
            context.wait(1)

            return true
        end
    end

    --------------------------------------------------------------------------------------
    --
    context.useItem = function (target, itemName)
        local bypass_target_check = false
        if is_known_targeting_symbol(target) then 
            local t = windower.ffxi.get_mob_by_target(target)
            if t == nil then
                return
            end

            t.symbol = target
            target = t
            bypass_target_check = true
        end

        -- If we're passed a "raw" mob, we'll just use <t>
        if type(target) == 'table' and not target.symbol then
            bypass_target_check = true
            target.symbol = 't'
        end
        
        local item = nil
        local secondsUntilActivation = 0    -- TODO: Figure out how to make this work

        if itemName == nil then
            if context.item == nil then return end

            item = context.item.item
            itemName = context.item.name

            if type(context.item.secondsUntilReuse) == 'number' then
                if context.item.secondsUntilReuse <= 0 then
                    if context.item.secondsUntilActivation > 0 then
                        writeDebug('Would set secondsUntilActivation=' .. context.item.secondsUntilActivation)
                        --secondsUntilActivation = context.item.secondsUntilActivation
                    end
                end
            end
        end

        if type(itemName) == 'table' and itemName.name then
            item = item.item
            itemName = itemName.name
        end

        if item == nil then
            item = findItem(itemName)
            if item == nil then return end
        end

        target = target or context.member
        if type(target) == 'string' then 
            target = context[target] 
        end

        if target == nil then
            target = context.me
        end

        if not target or not target.symbol then
            return
        end

        -- Validate the target
        if not bypass_target_check and target.targets then
            if not hasAnyFlagMatch(target.targets, item.targets) then
                target = context.bt
                if not target then
                    return
                end
                if not hasAnyFlagMatch(target.targets, item.targets) then
                    writeDebug(string.format(' **A valid target for [%s] could not be identified.', item.name))
                    return
                end
            end
        end

        local waitTime = secondsUntilActivation + (item.cast_time or 1) + 1
        
        -- If this item has a 'slots' field, then it's enchanted equipment. We'll need to add an
        -- additional 1.5 seconds to the cast time, just because that's how it seems to work.
        if item.slots ~= nil then
            waitTime = waitTime + 1.5
        end

        local command = string.format('%sinput /item "%s" <%s>;',
            secondsUntilActivation > 0 and string.format('wait %.1f;', secondsUntilActivation) or '',
            itemName,
            target.symbol
        )

        writeVerbose('Using item: %s':format(text_item(itemName)))

        return sendActionCommand(
            command,
            context,
            waitTime,
            true
        )
    end
    context.useItemOn = context.useItem

    context.useChargedEquipment = function(target, slot, dropList)
        local selected = context.item
        if not selected or not arrayIndexOfStrI(dropList, selected.name)
            or (selected.item.max_charges or 0) <= 1 then
            return context.useItem(target)
        end

        local slotId = type(slot) == 'string' and inventory.get_slot_id_by_name(slot)
        local slotField = inventory.get_slot_field_by_id(slotId)
        local equipment = slotField and windower.ffxi.get_items('equipment')
        local bag = equipment and equipment[slotField .. '_bag']
        local index = equipment and equipment[slotField]
        if type(bag) ~= 'number' or bag < 0 or type(index) ~= 'number' or index <= 0 then
            return context.useItem(target)
        end

        local function readItem()
            local item = windower.ffxi.get_items(bag, index)
            if item and item.id == selected.id and item.count == 1
                and type(item.extdata) == 'string' and #item.extdata == 24 then
                local data = extdata.decode(item)
                return item, data and data.charges_remaining
            end
        end

        local equipped, before = readItem()
        if not equipped or (equipped.status ~= 5 and equipped.status ~= 19) or before ~= 1 then
            return context.useItem(target)
        end
        local used = context.useItem(target)
        if not used then return used end

        -- The item command's wait can finish even if the cast was interrupted.
        local item, remaining = readItem()
        if not item or remaining ~= 0 then return used end

        if item.status == 5 or item.status == 19 then
            local current = windower.ffxi.get_items('equipment')
            if not current or current[slotField] ~= index or current[slotField .. '_bag'] ~= bag then
                return used
            end
            windower.ffxi.set_equip(0, slotId, 0)
            for attempt = 1, 4 do
                context.wait(0.25)
                item, remaining = readItem()
                if not item or remaining ~= 0 or item.status == 0 then break end
            end
        end

        if item and remaining == 0 and item.status == 0 then
            packets.inject(packets.new('outgoing', 0x028, {
                ['Count'] = 1,
                ['Bag'] = bag,
                ['Inventory Index'] = index
            }))
        end
        return used
    end

    --------------------------------------------------------------------------------------
    -- Get the spell tier from a roman numeral-based spell name
    context.spellTierFromName = function(spell)
        if type(spell) == 'table' then
            spell = spell.name
        end

        if type(spell) ~= 'string' then
            return 1
        end

        local s = findSpell(spell)
        if s and s.type == 'Ninjutsu' then
            if string.find(s.en, ': San') then
                return 3
            elseif string.find(s.en, ': Ni') then
                return 2
            else
                return 1
            end
        end

        return romanNumeralTier(spell)
    end

    context.expandSpellFamilies = function(spells)
        return require('./lib/spell-choice').expand(spells, romanNumeralTier)
    end

    --------------------------------------------------------------------------------------
    -- Remove all items that aren't at most the specified tier
    context.withMaxTier = function (limit, ...)

        -- Allow numbers or roman numerals for the limit
        if type(limit) == 'number' then
            limit = math.max(1, limit)
        elseif type(limit) == 'string' then
            limit = fromRomanNumeral(limit)
        else
            limit = nil
        end

        -- Create a deep copy of the variable arguments
        local items = json.parse(json.stringify(varargs({...})))

        -- If a limit was set, remove all items that do not meet that limit
        if limit then
            for i = #items, 1, -1 do
                if romanNumeralTier(items[i]) > limit then
                    table.remove(items, i)
                end
            end
        end

        return items
    end

    --------------------------------------------------------------------------------------
    -- Remove all items that aren't at least the specified tier
    context.withMinTier = function (limit, ...)

        -- Allow numbers or roman numerals for the limit
        if type(limit) == 'number' then
            limit = math.max(1, limit)
        elseif type(limit) == 'string' then
            limit = fromRomanNumeral(limit)
        else
            limit = nil
        end

        -- Create a deep copy of the variable arguments
        local items = json.parse(json.stringify(varargs({...})))

        -- If a limit was set, remove all items that do not meet that limit
        if limit then
            for i = #items, 1, -1 do
                if romanNumeralTier(items[i]) < limit then
                    table.remove(items, i)
                end
            end
        end

        return items
    end

    --------------------------------------------------------------------------------------
    -- Remove all items that aren't within the specified min and max tier range
    context.withTierRange = function(min, max, ...)
        return context.withMinTier(min, 
            context.withMaxTier(max, varargs({...}))
        )
    end

    --------------------------------------------------------------------------------------
    -- Get the recast timer (in seconds) for the specified ability
    context.abilityRecast = function(...)
        local abilities = varargs({...}, context.ability and context.ability.name)

        if type(abilities) == 'table' then
            local player = windower.ffxi.get_player()
            local recasts = windower.ffxi.get_ability_recasts()

            for key, _ability in ipairs(abilities) do
                local ability = _ability
                if type(ability) ~= 'nil' then
                    ability = findJobAbility(ability)

                    if ability and type(ability.recast_id) == 'number' then
                        local usable, recast = canUseAbility(player, ability, recasts)
                        
                        if type(recast) == 'number' then
                            context.ability = ability
                            context.ability_recast = recast

                            return recast
                        end
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Determine if the specified spell is available
    context.hasAbility = function(...)
        return context.abilityRecast(...) ~= nil
    end

    --------------------------------------------------------------------------------------
    --
    context.canUseAbility = function (...)
        -- Abilities cannot be used in the mog house
        if
            context.game_info.mog_house or
            context.hasBuff(LOCKING_BUFFS)
        then
            context.ability = nil
            context.ability_recast = nil
            return
        end

        local abilities = varargs({...}, context.ability and context.ability.name)

        if type(abilities) == 'table' then
            local player = windower.ffxi.get_player()
            local recasts = windower.ffxi.get_ability_recasts()

            context.ability = nil
            context.ability_recast = nil

            for key, _ability in ipairs(abilities) do
                local ability = _ability
                if type(ability) ~= 'nil' then
                    ability = findJobAbility(ability)

                    if ability then
                        local canUse, recast = canUseAbility(player, ability, recasts)

                        context.ability = ability
                        context.ability_recast = recast

                        if canUse then
                            return key
                        end
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    --
    context.syncBuffs = function(wait)
        if context.me then
            context.wait(math.max(tonumber(wait) or 0.5, 0.0))
            local player = windower.ffxi.get_player()
            if not player then return false end
            context.me.buffs = actionStateManager:getBuffsForEntity(context.me,player)
            context.player.buffs = context.me.buffs
            if context.p0 and context.p0.id == player.id then context.p0.buffs = context.me.buffs end
            return true
        end
    end

    --------------------------------------------------------------------------------------
    --
    context.useAbility = function (target, ability, validate)
        local explicitId = type(target) == 'table' and type(target.id) == 'number'
            and type(target.index) == 'number' and target.id
        local bypass_target_check = false
        if is_known_targeting_symbol(target) then 
            local t = windower.ffxi.get_mob_by_target(target)
            if t == nil then
                return
            end

            t.symbol = target
            target = t
            bypass_target_check = true
        end

        -- Raw mobs do not have context target flags; preserve their explicit ID.
        if type(target) == 'table' and not target.symbol then
            bypass_target_check = true
            if not explicitId then return end
        end

        if ability == nil then
            ability = context.ability
        end
        if type(ability) == 'string' then ability = findJobAbility(ability) end
        
        if ability ~= nil then
            -- Bail if the ability cannot be used. 
            -- NOTE: This is the resx canUseAbility function, not the context one.
            if not canUseAbility(nil, ability) then
                return
            end

            target = target or context.member
            if type(target) == 'string' then 
                target = context[target] 
            end

            if target == nil then
                target = context.bt
            end

            if not target or (not explicitId and not target.symbol) then
                return
            end

            if not bypass_target_check and target.targets then
                if target == nil or not hasAnyFlagMatch(target.targets, ability.targets) then
                    if explicitId then return end
                    target = context.me
                    if not hasAnyFlagMatch(target.targets, ability.targets) then
                        writeDebug(' **A valid target for [%s] could not be identified.':format(text_ability(ability.name, Colors.debug)))
                        return
                    end
                end
            end

            local waitTime = 1.5
            local stopWalk = false
            if 
                SPECIAL_NEXT_ATTACK_JOB_ABILITIES[ability.name] 
            then
                waitTime = 2.0
                stopWalk = false
            elseif 
                FAST_JOB_ABILITIES[ability.name]
            then
                waitTime = 0.5
                stopWalk = false
            end

            if explicitId then
                local current = windower.ffxi.get_mob_by_id(explicitId)
                if not current or not current.valid_target then return end
            end
            local command = 'input %s "%s" %s':format(
                ability.prefix, -- /jobability, /pet, etc.
                ability.name,
                explicitId and tostring(explicitId) or ('<' .. target.symbol .. '>')
            )
            if explicitId then
                command = function() return targetedAction.send(actionCategories.JOB_ABILITY, ability, explicitId) end
            end

            writeVerbose('Using ability: %s':format(text_ability(ability.name)))

            -- Pet commands retain their distinct player/pet lifecycle policy.
            if ability.prefix~='/pet' then
                return sendObservedAction(actionCategories.JOB_ABILITY,ability,explicitId or target.symbol,context,
                    {result_timeout=3,minimum=waitTime,padding=0.2,validate=validate},stopWalk)
            end
            return sendActionCommand(
                command,
                context,
                waitTime,
                stopWalk -- We generally shouldn't need to stop walking to use job abilities...
            )
        end
    end

    --------------------------------------------------------------------------------------
    -- Get the recast timer (in seconds) for the specified spell
    local spellChoice = require('./lib/spell-choice')
    local function checkSpell(player, recasts)
        return function(spell)
            if type(spell.recast_id) == 'number' then
                return canUseSpell(player, spell, recasts)
            end
        end
    end

    -- Resolve one choice without changing the action's selected spell.
    context.resolveSpellChoice = function(name, excluded)
        local ffxi = windower.ffxi
        local spell, _, recast = spellChoice.select(name, findSpell,
            checkSpell(ffxi.get_player(), ffxi.get_spell_recasts()), excluded)
        if type(recast) == 'number' then return spell end
    end

    context.spellRecast = function(...)
        local spells = varargs({...}, context.spell and context.spell.name)

        if type(spells) == 'table' then
            local player = windower.ffxi.get_player()
            local recasts = windower.ffxi.get_spell_recasts()

            local check = checkSpell(player, recasts)
            for _, name in ipairs(spells) do
                local spell, _, recast = spellChoice.select(name, findSpell, check)
                if type(recast) == 'number' then
                    context.spell = spell
                    context.spell_recast = recast
                    return recast
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Get the recast timer (in seconds) for the specified spell, or zero if there is none
    context.spellRecastOrZero = function(...)
        return context.spellRecast(...) or 0
    end

    --------------------------------------------------------------------------------------
    -- Determine if the specified spell is available
    context.hasSpell = function(...)
        return context.spellRecast(...) ~= nil
    end

    --------------------------------------------------------------------------------------
    -- Determine if you know the specified spell
    context.knowsSpell = function(...)
        local spells = varargs({...}, context.spell and context.spell.name)

        if #spells > 0 then
            local known = windower.ffxi.get_spells()

            for i, _spell in ipairs(spells) do
                local spell = findSpell(_spell)
                if spell then
                    --print('Examining spell: %s (%d)':format(spell.name, spell.id))
                    if known[spell.id] then
                        context.spell = spell
                        return spell
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Determine if the specified name is that of a spell
    context.isSpell = function(...)
        local spells = varargs({...}, context.spell and context.spell.name)
        for i, _spell in ipairs(spells) do
            --print('Spell %d: %s':format(i, _spell))
            spell = findSpell(_spell)
            if spell then
                context.spell = spell
                return spell
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Determine if the specified name is that of a job ability
    context.isAbility = function(...)
        local abilities = varargs({...}, context.ability and context.ability.name)
        for i, _ability in ipairs(abilities) do
            ability = findJobAbility(_ability)
            if ability then
                context.ability = ability
                return ability
            end
        end
    end

    --------------------------------------------------------------------------------------
    --
    context.canUseSpell = function (...)
        -- Spells cannot be used in the mog house
        if
            context.game_info.mog_house or
            context.hasBuff(LOCKING_BUFFS)
        then
            context.spell = nil
            context.spell_recast = nil
            return
        end

        local spells = varargs({...}, context.spell and context.spell.name)
        if type(spells) == 'table' and #spells > 0 then
            local player = windower.ffxi.get_player()
            local recasts = windower.ffxi.get_spell_recasts()

            context.spell = nil
            context.spell_recast = nil

            local function lookup(name)
                local spell = findSpell(name)
                if spell and not reactions.blocksSpell(spell,nil,context.vars.__suppress_offensive_magic) then return spell end
            end
            local function check(spell)
                return canUseSpell(player, spell, recasts)
            end
            for key, name in ipairs(spells) do
                local spell, ready, recast = spellChoice.select(name, lookup, check)
                if spell then
                    context.spell = spell
                    context.spell_recast = recast
                    if ready then return key end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Time only the next spell in this action, including any intervening ability.
    context.beginSpellTiming = function()
        context._spellTiming={chosen_at=os.clock(),action=context.action,log=context.log}
        return true
    end

    -- Uses the specified spell on the specified target
    context.useSpell = function (target, spell, ignoreIncomplete, validate)
        local timing=context._spellTiming
        context._spellTiming=nil
        if timing and timing.action~=context.action then timing=nil end
        if timing then timing.action=nil; timing.use_at=os.clock() end
        local explicitId = type(target) == 'table' and type(target.id) == 'number'
            and type(target.index) == 'number' and target.id
        local bypass_target_check = false

        -- If we're passed a known targeting string, use it
        if is_known_targeting_symbol(target) then 
            local t = windower.ffxi.get_mob_by_target(target)
            if t == nil then
                return
            end

            t.symbol = target
            target = t
            bypass_target_check = true
        end

        -- Raw mobs do not have context target flags; preserve their explicit ID.
        if type(target) == 'table' and not target.symbol then
            bypass_target_check = true
            if not explicitId then return end
        end


        if spell == nil then spell = context.spell end
        if spellChoice.isFamily(spell) then
            if not context.canUseSpell(spell) then return end
            spell = context.spell
        elseif type(spell) == 'string' then
            spell = findSpell(spell)
        end

        if spell ~= nil then

            -- Bail if we cannot use the spell
            if not canUseSpell(nil, spell) then
                return false,require('./lib/action-wait').result({outcome='not_ready'})
            end

            target = target or context.member
            if type(target) == 'string' then 
                target = context[target] 
            end

            if target == nil then
                target = context.bt
            end

            if target == nil then
                target = context.me
            end

            local is_raise = 
                spell.id == 12 or   -- Raise
                spell.id == 13 or   -- Raise II
                spell.id == 140 or  -- Raise III
                spell.id == 494     -- Arise

            if target ~= nil and (explicitId or target.symbol) then
                if not bypass_target_check and target.targets then
                    local original_effect = context.effect
                    local original_effect_count = context.effect_count

                    if 
                        (
                            target.in_party or
                            (target.targets and target.targets.Party) or
                            (target.mob and target.mob.in_party)
                        ) and
                        spell.targets.Self and
                        (
                            (spell.type == 'Geomancy') or
                            (spell.type == 'BardSong')
                        )
                        -- (
                        --     (context.hasBuff('Entrust') and spell.type == 'Geomancy') or
                        --     (context.hasBuff('Pianissimo') and spell.type == 'BardSong')
                        -- )
                    then
                        local noop = true
                        -- writeMessage('%s detected! %s can be cast on party members.':format(
                        --     text_buff(context.effect.name),
                        --     text_spell(spell.name)
                        -- ))
                    else
                        --print(json.stringify(target.targets))
                        --print(json.stringify(spell.targets))

                        if spell.targets.Corpse and target.is_dead then
                            -- Allow corpse targeted spells on the dead
                        else
                            if not hasAnyFlagMatch(target.targets, spell.targets) then
                                if explicitId then return end
                                target = context.me
                                if not hasAnyFlagMatch(target.targets, spell.targets) then
                                    -- At this point, if we still don't have a target then we're out of targeting options
                                    writeDebug(' **A valid target for [%s] could not be identified.':format(text_spell(spell.name, Colors.debug)))
                                    return
                                end
                            end
                        end
                    end

                    -- We need to restore the original effect info, because the hasBuff call 
                    -- above would have overwritten it
                    context.effect          = original_effect
                    context.effect_count    = original_effect_count
                end

                -- NOTE: Spell usage is handled generally via the 'action' event handler
                --writeVerbose('Using spell: %s':format(text_spell(spell.name)))

                -- This is the newer spell casting implementation. As opposed to the normal
                -- sendActionCommand function, this one performs a sleeping loop that will
                -- detect when spell casting has completed (for any reason) and will exit
                -- sooner. This allows us to spend a little time as possible waiting for
                -- spells to complete (fast cast, interruption, and so on can impact this).

                -- Returns a flag indicating whether the action completed successfully
                if explicitId then
                    local current = windower.ffxi.get_mob_by_id(explicitId)
                    if not current or not current.valid_target then return end
                end
                if reactions.blocksSpell(spell,explicitId or target.id) then return false end
                local success, result = sendSpellCastingCommand(spell, explicitId or target.symbol, context, ignoreIncomplete, validate, timing)

                if success then
                    -- Raise doesn't have a special status, so we'll track it manually
                    if target.id and isMobPlayer(target) then
                        if is_raise then
                            context.vars.last_raise = context.vars.last_raise or {}
                            context.vars.last_raise[target.id] = context.time
                        end
                    end
                end

                return success, result
            end
        end
    end
    context.useSpellOn = context.useSpell

    --------------------------------------------------------------------------------------
    -- Behaves as an aggregate of:
    --
    --      canUseSpell
    --      canUseAbility
    --      canUseItem
    --
    -- Finds the first entry in the list of arguments that results in a positive result
    -- from the above checks, stores that result to the context and returns true. Returns
    -- false and clears the context if no positive checks are found.
    context.canUse = function(...)
        local names = varargs({...}, 
            (context.spell and context.spell.name) or
            (context.ability and context.ability.name) or
            (context.item and context.item.name)
        )

        -- We need to clear out all spells/abilities/items from the context here
        context.spell = nil
        context.ability = nil
        context.item = nil

        context.spell_recast = nil
        context.ability_recast = nil
        context.item_recast = nil

        -- Now, we get to find the first hit in the set (if any) and return based on that
        if names and #names > 0 then
            for i, _name in ipairs(names) do
                local name = _name
                if type(name) == 'table' then
                    name = name.name or name
                end

                if 
                    context.canUseSpell(name) or
                    context.canUseAbility(name) or
                    context.canUseItem(name) 
                then
                    return true
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Uses the specified spell, ability, or item, if possible.
    context.use = function(target, name)
        -- If a name was provided, we don't know what it is until we check if it can be used. This
        -- will set the appropriate context variable based on that if it succeeds.
        if name then
            if not context.canUse(name) then
                return
            end
        end

        -- If a spell was set, use that
        if context.spell and context.canUseSpell(context.spell) then
            return context.useSpell(target)
        end

        -- If an ability was set, use that
        if context.ability and context.canUseAbility(context.ability) then
            return context.useAbility(target)
        end

        if context.item then
            return context.useItem(target)
        end
    end
    context.useOn = context.use

    --------------------------------------------------------------------------------------
    -- 
    context.facing = function(looker, target, degreesThreshold)
        local function currentGeometry(entity)
            if type(entity) ~= 'table' then return entity end
            if context.me and (entity == context.me or entity == context.me.mob) then
                return windower.ffxi.get_mob_by_target('me')
            end
            local id = entity.id or (type(entity.mob) == 'table' and entity.mob.id)
            if type(id) == 'number' then
                return windower.ffxi.get_mob_by_id(id) or entity
            end
            return entity
        end
        return directionality.facing(currentGeometry(looker),currentGeometry(target),degreesThreshold)
    end

    context.facingEnemy = function (degreesThreshold)
        if degreesThreshold == nil then degreesThreshold = 10 end
        if type(degreesThreshold) ~= 'number' then return end
        if context.bt == nil or context.bt.mob == nil then return end

        degreesThreshold = math.abs(degreesThreshold)

        local angleToEnemy = directionality.facingOffsetAmount(context.bt.mob)
        if type(angleToEnemy) == 'number' then
            return directionality.radToDeg(angleToEnemy) <= degreesThreshold
        end
    end

    --------------------------------------------------------------------------------------
    -- Face toward the enemy
    context.faceEnemy = function ()
        return context.faceTarget(context.bt)
    end

    local function stopForFacing()
        -- Cancel any follow job in progress so it doesn't interfere with our facing action
        if smartMove.current and smartMove.current.runningHook then
            windower.ffxi.run(false)
        elseif smartMove:getJobInfo() ~= nil then
            smartMove:cancelJob()
        end
    end

    -- Face toward a target
    context.faceTarget = function(target)
        if reactions.blocksMovement() then return false end
        target = target or context.bt
        if type(target) == 'string' then target = context[target] end
        if type(target) ~= 'table' or target.id == nil then return end

        stopForFacing()
        return directionality.faceTarget(target.mob or target) ~= nil
    end

    context.turn = function(heading)
        if type(heading) ~= 'number' or not (math.abs(heading) < math.huge)
            or reactions.blocksMovement() then return false end
        heading = heading % 360
        if heading > 180 then heading = heading - 360 end
        stopForFacing()
        directionality.faceDirection(directionality.degToRad(heading))
        return true
    end

    --------------------------------------------------------------------------------------
    --
    context.faceAway = function (target)
        if reactions.blocksMovement() then return false end
        target = target or context.bt
        if type(target) == 'string' then target = context[target] end
        if type(target) ~= 'table' or target.id == nil then return end

        -- Cancel any follow job in progress so it doesn't interfere with our facing action
        if smartMove.current and smartMove.current.runningHook then
            windower.ffxi.run(false)
        elseif smartMove:getJobInfo() ~= nil then
            smartMove:cancelJob()
        end

        -- Unlock from the target so we can face away
        local player = windower.ffxi.get_player()
        if player.target_locked then
            windower.send_command('input /lockon')
            context.wait(0.25)
        end

        if directionality.faceAwayFromTarget(target) then
            --context.wait(0.125)
            return true
        else
            writeMessage('WARNING: Unable to face away from target!')
        end
    end

    --------------------------------------------------------------------------------------
    --
    local function alignmentPositionMatches(target, spec, distance, position, tolerance, options, spreading, angleOnly)
        if not target or not position then return false end
        local arrived = not spreading and options and options.distance_priority and options.arrived
        local bearing = alignment.bearing(target, position)
        -- Use the nearest allowed position so arrival tolerance also applies at
        -- arc boundaries. A strict angular check can repeatedly reject a move
        -- that correctly stopped within its positional tolerance.
        local angle = arrived and bearing or (spec.world and math.deg(spec.world-(target.heading or 0)))
            or alignment.closest(spec, bearing)
        tolerance = tonumber(tolerance) or smartMove.tolerance
        if angleOnly then
            local dx, dy = position.x - target.x, position.y - target.y
            local halfAngle = math.rad(angle - bearing) / 2
            local chordFactor = 2 * math.sin(halfAngle)
            return (dx * dx + dy * dy) * chordFactor * chordFactor <= tolerance * tolerance
        end
        local desired = smartMove:findMobOffset(target, angle * math.pi / 180, distance, options)
        local dx, dy = position.x - desired[1], position.y - desired[2]
        local matches = dx * dx + dy * dy <= tolerance * tolerance
        return matches
    end

    -- Follow and alignment must agree on the base distance before model padding.
    local function targetDistance(target, distance)
        local minimums = settings and settings.minDistanceList
        local minimum = minimums and target and minimums[target.name]
        if type(minimum) == 'number' then
            return math.max(minimum, tonumber(distance) or 0)
        end
        return distance
    end

    local alignmentSpacing = 1.25
    local function stackedWithAlignmentPeer(me, plan)
        if not me or not context.pinfo then return false end
        for _, name in ipairs(plan.members or {}) do
            local member = context.pinfo[name]
            local mob = member and member.mob
            if mob and mob.id ~= me.id and mob.valid_target and not member.is_dead
                and type(mob.x) == 'number' and type(mob.y) == 'number' then
                local dx, dy = mob.x - me.x, mob.y - me.y
                if dx * dx + dy * dy < alignmentSpacing * alignmentSpacing then return true end
            end
        end
        return false
    end

    local function coverageMode(angle)
        return angle == 'cover_front' or angle == 'cover_radial'
    end

    -- Following and distance-only corrections during the angle delay must use
    -- the same base distance as the full alignment, before model padding.
    local function frontlinePosition(target, distance, options, angle)
        distance = targetDistance(target,distance)
        local mode = angle
        if mode == nil and options and options.coverage and type(options.coverage.distance)=='table' then
            mode = options.angle
        end
        if not coverageMode(mode) then return distance end
        local spec, plan = require('./lib/coverage-alignment').resolve(context,target,mode,distance,
            options,smartMove,windower.ffxi,partyInfo,targetDistance(target,0))
        return plan and plan.distance or distance,spec,plan
    end

    context.frontlineCoverageReady = function(options)
        if not options or not coverageMode(options.angle) or not context.bt then return false end
        local coverage = require('./lib/coverage-alignment')
        local _, _, plan = frontlinePosition(context.bt,options._distance,options,options.angle)
        return coverage.ready(plan,context,context.bt,options,windower.ffxi,partyInfo)
    end

    local function preferredAlignment(target, angle, distance, options, coverageSpec)
        if coverageMode(angle) then
            return coverageSpec,nil,coverageSpec,false
        end
        local spec=alignment.parse(angle)
        local plan=options and options.distribute~=nil and require('./lib/party-alignment').plan(target,spec,distance,options) or nil
        local preferred=plan and plan.preferred or spec
        local me=plan and not plan.fallback and windower.ffxi.get_mob_by_target('me')
        local currentArc=me and alignment.arcAt(spec,alignment.bearing(target,me))
        local assignedHere = true
        if currentArc then
            local localSlices={arcs={}}
            for _,arc in ipairs(preferred.arcs) do
                if alignment.contains(currentArc,arc[1]) then
                    localSlices.arcs[#localSlices.arcs+1]=arc
                end
            end
            assignedHere = #localSlices.arcs > 0
            preferred = assignedHere and localSlices or currentArc
        end
        local spreading = assignedHere and me and stackedWithAlignmentPeer(me, plan)
        if spreading then
            -- At a shared boundary, the nearest point in either slice may be
            -- the same point. Aim into the assigned slice while stacked.
            local dx, dy = me.x - target.x, me.y - target.y
            local radius = math.max(alignmentSpacing, math.sqrt(dx * dx + dy * dy))
            local inset = math.deg(math.asin(alignmentSpacing / radius))
            local interior = {arcs={}}
            for _,arc in ipairs(preferred.arcs) do
                interior.arcs[#interior.arcs+1] = {arc[1], math.max(0, arc[2] - inset)}
            end
            preferred = interior
        end
        return preferred,plan,spec,spreading
    end

    context.aligned = function(target, angle, distance, tolerance, options)
        local distance, coverageSpec = frontlinePosition(target,distance,options,angle)
        local spec, _, _, spreading = preferredAlignment(target,angle,distance,options,coverageSpec)
        return alignmentPositionMatches(target, spec, distance,
            windower.ffxi.get_mob_by_target('me'), tolerance, options, spreading)
    end

    context.alignedAngle = function(target, angle, distance, tolerance, options)
        local distance, coverageSpec = frontlinePosition(target,distance,options,angle)
        local spec, _, _, spreading = preferredAlignment(target,angle,distance,options,coverageSpec)
        return alignmentPositionMatches(target, spec, distance,
            windower.ffxi.get_mob_by_target('me'), tolerance, options, spreading, true)
    end

    context.aligning = function(target, angle, distance, tolerance, options)
        local distance, coverageSpec = frontlinePosition(target,distance,options,angle)
        local job = smartMove:getJobInfo()
        local spec, _, _, spreading = preferredAlignment(target,angle,distance,options,coverageSpec)
        return job and job.position and alignmentPositionMatches(target, spec, distance,
            {x=job.position[1], y=job.position[2]}, tolerance, options, spreading) or false
    end

    context.align = function(target, angle, distance, duration, noFace, tolerance, options)
        if not context.movementAvailable() then return nil, 'reserved' end
        if require('./lib/movement-afflictions').current(windower.ffxi) then return false,'immobilized' end
        local distance, coverageSpec = frontlinePosition(target,distance,options,angle)
        local preferredSpec,plan,spec,spreading = preferredAlignment(target,angle,distance,options,coverageSpec)
        if alignmentPositionMatches(target,preferredSpec,distance,windower.ffxi.get_mob_by_target('me'),tolerance,options,spreading) then return true end
        if not target or not target.id then return false end
        local me = windower.ffxi.get_mob_by_target('me')
        if not me then return false end
        local cache = context.action and context.action._alignment
        local key = tostring(angle) .. ':' .. tostring(distance) .. ':' .. tostring(options and options.radius_multiplier) .. ':' .. (plan and plan.key or '')
        if coverageMode(angle) then key = key .. ':' .. tostring(spec.world or spec.exact or 'fallback') end
        if spreading then key = key .. ':spread' end
        if not cache or cache.target ~= target.id or not plan and cache.scope ~= context.battleScope or cache.key ~= key then
            cache = {target=target.id, scope=context.battleScope, key=key}
            if context.action then context.action._alignment = cache end
        end
        local candidates = cache.pending or (plan and not plan.fallback and
            alignment.distributedCandidates(spec,preferredSpec,alignment.bearing(target,me),plan.count)
            or alignment.candidates(spec, alignment.bearing(target,me), cache.preferred))
        cache.pending = nil
        cache.preferred = candidates[1]
        local deadline = os.clock() + math.max(tonumber(duration) or (spec.exact and 3 or 6), 1)
        if spec.world and context._coverageMoveDeadline then
            deadline = math.min(deadline,context._coverageMoveDeadline)
        end
        for i, candidate in ipairs(candidates) do
            local remaining = deadline - os.clock()
            if remaining <= 0 then break end
            local current = windower.ffxi.get_mob_by_id(target.id)
            if not current or not current.valid_target or current.hpp <= 0 then return false end
            local offset = spec.world and spec.world-(current.heading or 0) or math.rad(candidate)
            local position = smartMove:findMobOffset(current, offset, distance, options)
            local startX, startY, startHeading = current.x, current.y, current.heading
            local startMe = windower.ffxi.get_mob_by_target('me')
            local startGap = startMe and math.sqrt((startMe.x-position[1])^2 + (startMe.y-position[2])^2)
            local moveDuration=remaining
            if plan or (options and (options.movement_slice_min~=nil or options.movement_slice_max~=nil)) then
                local function bound(value,default)
                    local number=tonumber(value)
                    if not number or number~=number or math.abs(number)==math.huge then return default end
                    return math.max(0.1,number)
                end
                local minimum=bound(options and options.movement_slice_min,1)
                local maximum=math.max(minimum,bound(options and options.movement_slice_max,5))
                -- Approximate travel time at four yalms/second. This is a
                -- scheduling estimate; Smart Move still detects obstruction.
                moveDuration=math.min(remaining,math.max(minimum,math.min(maximum,(startGap or 0)/4)))
            end
            local success, reason = context.move({x=position[1], y=position[2],
                duration=moveDuration,
                tolerance=tonumber(tolerance) or (not spec.exact and smartMove.tolerance or nil)})
            local updated = windower.ffxi.get_mob_by_id(target.id)
            local arrivedPosition = success and windower.ffxi.get_mob_by_target('me')
            if updated and alignmentPositionMatches(updated,spec,distance,arrivedPosition,tolerance,options) then
                if plan then
                    local acceptedFallback = spreading and not alignmentPositionMatches(
                        updated,preferredSpec,distance,arrivedPosition,tolerance,options,true)
                    require('./lib/party-alignment').accept(plan,alignment.bearing(updated,arrivedPosition),acceptedFallback)
                end
                cache.preferred = candidate
                cache.pending = nil
                if not noFace and context.movementAvailable() then directionality.faceTarget(updated) end
                return true
            end
            if reason=='immobilized' then
                cache.pending={}
                for nextIndex=i,#candidates do cache.pending[#cache.pending+1]=candidates[nextIndex] end
                return false,'immobilized'
            end
            -- A cancelled/replaced job must never be restarted by a fallback.
            if not success and reason ~= 'timeout' then return false end
            local endMe = windower.ffxi.get_mob_by_target('me')
            local endGap = endMe and math.sqrt((endMe.x-position[1])^2 + (endMe.y-position[2])^2)
            if startGap and endGap and startGap - endGap >= 0.1 then
                -- A short movement budget expired while approaching the destination.
                -- Let the scheduler reconsider healing before continuing this route.
                cache.preferred = candidate
                cache.pending = {}
                for nextIndex = i, #candidates do cache.pending[#cache.pending+1] = candidates[nextIndex] end
                return false, 'progress'
            end
            -- A moving/turning target is not evidence of an obstructed route.
            -- Re-evaluate next iteration instead of traversing the arc extremes.
            if updated and (updated.x ~= startX or updated.y ~= startY or updated.heading ~= startHeading) then
                return false
            end
            -- Continue untried directions on a later call after a blocked attempt.
            cache.pending = nil
            if i < #candidates then
                cache.pending = {}
                for nextIndex = i+1, #candidates do cache.pending[#cache.pending+1] = candidates[nextIndex] end
            end
        end
        if not noFace and context.movementAvailable() then
            local current = windower.ffxi.get_mob_by_id(target.id)
            if current then directionality.faceTarget(current) end
        end
        if plan and cache.pending then return false, 'alternatives' end
        context.postpone(2)
        return false
    end

    --------------------------------------------------------------------------------------
    context.align2 = function(target, angle, distance, duration)
        if not context.movementAvailable() then return nil, 'reserved' end
        if angle ~= nil and tonumber(angle) == nil then
            return context.align(target, angle, distance, duration, true)
        end
        -- Nothing to do if we're already aligned
        if context.aligned(target, angle, distance) then
            return true
        end

        -- Convert degrees to radians if an angle was provided
        angle = tonumber(angle)
        if type(angle) == 'number' then
            angle = angle * math.pi / 180
        end

        local position = smartMove:findMobOffset(target, angle, distance)
        local success = context.move(
            position[1],
            position[2],
            tonumber(duration))

        return success
    end

    --------------------------------------------------------------------------------------
    -- Rear alignment uses the measured center radius with no hitbox padding.
    local rearAlignmentOptions = {radius_multiplier=0}
    local function rearAlignmentDistance(target, position)
        if not target or not position or type(target.heading) ~= 'number' then return end
        local range = target.symbol and target.distance
            or (type(target.distance) == 'number' and math.sqrt(target.distance))
        if not range or range >= 5 then return end
        local dx, dy = position.x - target.x, position.y - target.y
        return math.sqrt(dx * dx + dy * dy)
    end

    -- Returns true if we're within movement tolerance of the mob's rear.
    context.alignedRear = function (target, distance)
        target = target or context.bt
        if not target and context.actionType == 'function' then
            local cursor = windower.ffxi.get_mob_by_target('t')
            if cursor and cursor.valid_target and cursor.spawn_type == SPAWN_TYPE_MOB then target = cursor end
        end
        local position = windower.ffxi.get_mob_by_target('me')
        local radius = rearAlignmentDistance(target, position)
        if not radius or radius == 0 then return false end
        return alignmentPositionMatches(target, alignment.parse(180), distance or radius,
            position, nil, rearAlignmentOptions)
    end

    context.getMatchingBracketedFaceAwayStart = function(faceaways, abilityName, mobName)
        -- writeMessage('Entering getMatchingBracketedFaceAwayStart with: %s, %s, %s':format(
        --     type(faceaways),
        --     abilityName and abilityName.name or 'n/a',
        --     mobName and mobName.name or 'n/a'
        -- ))

        -- Ensure that we have a valid face away description table
        if type(faceaways) ~= 'table' then return end
        
        -- We can convert mob objects to their name. Then validate that we have something.
        if mobName == nil then mobName = context.bt end
        if type(mobName) == 'table' then mobName = mobName.name end
        if type(mobName) ~= 'string' then return end

        -- We can convert ability objects to their name. Then validate that we have something.
        if type(abilityName) == 'table' then abilityName = abilityName.name end
        if type(abilityName) ~= 'string' then return end

        -- Check the mob-specific rule set
        local entry = faceaways[mobName]
        if type(entry) == 'table' and type(entry.initiators) == 'table' then
            local rules = entry.initiators[abilityName] or entry.initiators["*"]
            if rules ~= nil then
                if type(rules) == 'boolean' then
                    if rules then
                        rules = {}
                    else
                        rules = nil
                    end
                end

                context.ability_face_away_start = rules
                return context.ability_face_away_start
            end
        end

        -- Check the general rule set
        entry = faceaways["*"]
        if type(entry) == 'table' and type(entry.initiators) == 'table' then
            local rules = entry.initiators[abilityName] or entry.initiators["*"]
            if rules ~= nil then
                if type(rules) == 'boolean' then
                    if rules then
                        rules = {}
                    else
                        rules = nil
                    end
                end

                context.ability_face_away_start = rules
                return context.ability_face_away_start
            end
        end
    end

    context.getMatchingBracketedFaceAwayEnd = function(faceaways, abilityName, mobName)
        -- writeMessage('Entering getMatchingBracketedFaceAwayEnd with: %s, %s, %s':format(
        --     type(faceaways),
        --     abilityName and abilityName.name or 'n/a',
        --     mobName and mobName.name or 'n/a'
        -- ))

        -- Ensure that we have a valid face away description table
        if type(faceaways) ~= 'table' then return end
        
        -- We can convert mob objects to their name. Then validate that we have something.
        if mobName == nil then mobName = context.bt end
        if type(mobName) == 'table' then mobName = mobName.name end
        if type(mobName) ~= 'string' then return end

        -- We can convert ability objects to their name. Then validate that we have something.
        if type(abilityName) == 'table' then abilityName = abilityName.name end
        if type(abilityName) ~= 'string' then return end

        -- Check the mob-specific rule set
        local entry = faceaways[mobName]
        if type(entry) == 'table' and type(entry.terminators) == 'table' then
            local rules = entry.terminators[abilityName] or entry.terminators["*"]
            if rules ~= nil then
                if type(rules) == 'boolean' then
                    if rules then
                        rules = {}
                    else
                        rules = nil
                    end
                end

                context.ability_face_away_end = rules
                return context.ability_face_away_end
            end
        end

        -- Check the general rule set
        entry = faceaways["*"]
        if type(entry) == 'table' and type(entry.terminators) == 'table' then
            local rules = entry.terminators[abilityName] or entry.terminators["*"]
            if rules ~= nil then
                if type(rules) == 'boolean' then
                    if rules then
                        rules = {}
                    else
                        rules = nil
                    end
                end

                context.ability_face_away_end = rules
                return context.ability_face_away_end
            end
        end
    end

    context.getMatchingAbilityFaceAway = function(faceaways, abilityName, mobName)
        -- writeMessage('Entering getMatchingAbilityFaceAway with: %s, %s, %s':format(
        --     type(faceaways),
        --     abilityName and abilityName.name or 'n/a',
        --     mobName and mobName.name or 'n/a'
        -- ))

        -- Ensure that we have a valid face away description table
        if type(faceaways) ~= 'table' then return end
        
        -- We can convert mob objects to their name. Then validate that we have something.
        if mobName == nil then mobName = context.bt end
        if type(mobName) == 'table' then mobName = mobName.name end
        if type(mobName) ~= 'string' then return end

        -- We can convert ability objects to their name. Then validate that we have something.
        if type(abilityName) == 'table' then abilityName = abilityName.name end
        if type(abilityName) ~= 'string' then return end

        -- Check the mob-specific rule set
        local entry = faceaways[mobName]
        if type(entry) == 'table' and type(entry.abilities) == 'table' then
            local rules = entry.abilities[abilityName] or entry.abilities["*"]
            if rules ~= nil then
                if type(rules) == 'boolean' then
                    if rules then
                        rules = {}
                    else
                        rules = nil
                    end
                end

                context.ability_face_away = rules
                return context.ability_face_away
            end
        end

        -- Check the general rule set
        entry = faceaways["*"]
        if type(entry) == 'table' and type(entry.abilities) == 'table' then
            local rules = entry.abilities[abilityName] or entry.abilities["*"]
            if rules ~= nil then
                if type(rules) == 'boolean' then
                    if rules then
                        rules = {}
                    else
                        rules = nil
                    end
                end

                context.ability_face_away = rules
                return context.ability_face_away
            end
        end
    end

    context.getMatchingSpellFaceAway = function(faceaways, spellName, mobName)
        -- writeMessage('Entering getMatchingSpellFaceAway with: %s, %s, %s':format(
        --     type(faceaways),
        --     spellName and spellName.name or 'n/a',
        --     mobName and mobName.name or 'n/a'
        -- ))
        
        -- Ensure that we have a valid face away description table
        if type(faceaways) ~= 'table' then return end
        
        -- We can convert mob objects to their name. Then validate that we have something.
        if mobName == nil then mobName = context.bt end
        if type(mobName) == 'table' then mobName = mobName.name end
        if type(mobName) ~= 'string' then return end

        -- We can convert spell objects to their name. Then validate that we have something.
        if type(spellName) == 'table' then spellName = spellName.name end
        if type(spellName) ~= 'string' then return end

        -- Check the mob-specific rule set
        local entry = faceaways[mobName]
        if type(entry) == 'table' and type(entry.spells) == 'table' then
            local rules = entry.spells[spellName] or entry.spells["*"]
            if rules ~= nil then
                if type(rules) == 'boolean' then
                    if rules then
                        rules = {}
                    else
                        rules = nil
                    end
                end

                context.spell_face_away = rules
                return context.spell_face_away
            end
        end

        -- Check the general rule set
        entry = faceaways["*"]
        if type(entry) == 'table' and type(entry.spells) == 'table' then
            local rules = entry.spells[spellName] or entry.spells["*"]
            if rules ~= nil then
                if type(rules) == 'boolean' then
                    if rules then
                        rules = {}
                    else
                        rules = nil
                    end
                end

                context.spell_face_away = rules
                return context.spell_face_away
            end
        end
    end

    --------------------------------------------------------------------------------------
    --Determine if rear alignment on this mob is possible
    context.canAlignRear = function (target)
        target = target or context.bt
        if not target or not target.name then
            return false
        end

        if not settings.noRearList then
            return false
        end

        if context.hasEffect('Bind', 'Sleep', 'Terror', 'Petrification', 'Stun') then
            context.postpone(5)
            return false
        end

        return not arrayIndexOfStrI(settings.noRearList, target.name)
    end
    context.canAlign = context.canAlignRear

    --------------------------------------------------------------------------------------
    -- Set up behind the mob and then face it
    context.alignRear = function (duration, failureDelay)
        if context.bt then
            if context.alignedRear() then
                return true
            end

            -- If this mob is in the list of mobs we can't align behind, then just 
            -- return false immediately. We'll also ensure this action doesn't get
            -- scheduled again for a little bit in that case.
            if not context.canAlignRear() then
                context.postpone(5)
                return false
            end

            local distance = rearAlignmentDistance(context.bt, windower.ffxi.get_mob_by_target('me'))
            if distance then
                duration = math.max(tonumber(duration) or 3, 1)
                failureDelay = math.max(tonumber(failureDelay) or 5, 1)

                local result = context.align(context.bt, 180, distance, duration, false, nil, rearAlignmentOptions)
                    and context.alignedRear()
                if not result then
                    context.postpone(failureDelay)
                    return
                end

                return true
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Get the mob we're following, or nil if there is no follow
    context.following = function (target)
        -- if context.player and context.player.follow_index then
        --     local mob = windower.ffxi.get_mob_by_index(context.player.follow_index)
        --     if mob and mob.valid_target then
        --         return mob
        --     end
        -- end

        if type(target) == 'string' then
            target = windower.ffxi.get_mob_by_target(target)
        end

        if type(target) ~= 'table' or not target.id or not target.index then
            return
        end

        local jobInfo = smartMove:getJobInfo()
        if context.player and jobInfo then
            if jobInfo.follow_index then
                if target.index == jobInfo.follow_index and target.valid_target then
                    return target, jobInfo.jobId
                end
                -- local mob = windower.ffxi.get_mob_by_index(jobInfo.follow_index)
                -- if mob and mob.valid_target then
                --     if target == nil or (target.id == mob.id and target.index == mob.index) then
                --         return mob, jobInfo.jobId
                --     end
                -- end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- 
    context.followDistance = function(target, distance, options)
        return smartMove:followDistance(target, frontlinePosition(target,distance,options), options)
    end

    context.follow = function (target, distance, options)
        if not context.movementAvailable() then return nil, 'reserved' end
        target = target or context.member or context.bt

        -- Allow string targets
        if type(target) == 'string' then
            target = windower.ffxi.get_mob_by_target(target) 
        elseif type(target) == 'table' and target.mob then
            target = target.mob
        end

        if not target or (type(target.index) ~= 'number' and type(target.id) ~= 'number') then
            return
        end
        
        -- Validate the distance value. If no value is provided, or it is invalid,
        -- we will fall back to the follow command distance. If that is not valid,
        -- we will fall back to a default of 1.0.
        if type(distance) ~= 'number' or distance < 0 then
            distance = require('./lib/follow-distance').get(settings)
        end

        distance = frontlinePosition(target,distance,options)

        local effectiveMultiplier=options and options._radius_multiplier
        if type(effectiveMultiplier)~='number' then effectiveMultiplier=options and options.radius_multiplier end

        -- Retain an equivalent follow, but replace it when live configuration changes.
        local jobInfo = smartMove:getJobInfo()
        if jobInfo and ((target.id and jobInfo.follow_id == target.id)
                or (not target.id and jobInfo.follow_index == target.index))
            and jobInfo.requested_distance == distance
            and jobInfo.requested_radius_multiplier == effectiveMultiplier then
            return jobInfo.jobId
        end
        return smartMove:followMob(target, distance, options)
    end

    ---------------------------------------------------------------------------
    -- Returns the parameter representing the furthest point from the player
    context.furthestIndex = function(...)
        local args = varargs({...})
        local me = windower.ffxi.get_mob_by_target('me')
        local vme = V({me.x, me.y})

        local furthestd = math.huge
        local furthesti = nil

        -- Find the nearest entry
        for i, p in ipairs(args) do
            if type(p.distance) == 'number' then
                if p.distance < furthestd then
                    furthestd = p.distance
                    furthesti = i
                end
            elseif type(p.x) == 'number' and type(p.y) == 'number' then
                local dx = p.x - me.x
                local dy = p.y - me.y
                local d = math.sqrt((dx*dx) + (dy*dy))

                if d < furthestd then
                    furthestd = d
                    furthesti = i
                end
            end
        end

        return furthesti
    end
    context.farthestIndex = context.furthestIndex

    context.furthest = function(...)
        local args = varargs({...})
        local furthesti = context.furthestIndex(args)
        if furthesti then
            context.point = args[furthesti]
            context.furthest_result = context.point
            context.farthest_result = context.point
            return context.point
        end
    end
    context.farthest = context.furthest

    context.nearestIndex = function(...)
        local args = varargs({...})
        local me = windower.ffxi.get_mob_by_target('me')
        local vme = V({me.x, me.y})

        local nearestd = math.huge
        local nearesti = nil
        local count = #args

        -- Find the nearest entry
        for i, p in ipairs(args) do
            if type(p.distance) == 'number' then
                if p.distance < nearestd then
                    nearestd = p.distance
                    nearesti = i
                end
            elseif type(p.x) == 'number' and type(p.y) == 'number' then
                local dx = p.x - me.x
                local dy = p.y - me.y
                local d = math.sqrt((dx*dx) + (dy*dy))

                if d < nearestd and (count < 2 or d > 0.5) then
                    nearestd = d
                    nearesti = i
                end
            end
        end

        return nearesti
    end

    context.nearest = function(...)
        local args = varargs({...})
        local nearesti = context.nearestIndex(args)
        if nearesti then
            context.point = args[nearesti]
            context.nearest_result = context.point
            return context.point
        end
    end

    ---------------------------------------------------------------------------
    -- Horizontal center-to-center distance using the supplied positions.
    context.distanceBetween = function(a, b)
        if not context_makeXYDO(a) or not context_makeXYDO(b) then return nil end
        local dx, dy = a.x - b.x, a.y - b.y
        return math.sqrt(dx * dx + dy * dy)
    end

    context.distanceTo = function(...)
        local pos = context_makeXYDO(...)
        if not pos then return end

        local me = windower.ffxi.get_mob_by_target('me')
        if not me then
            return 0
        end
        return context.distanceBetween(me, pos)
    end

    ---------------------------------------------------------------------------
    --
    context.distanceInRange = function (point, min, max)
        if 
            type(point) == 'table' and
            type(point.x) == 'number' and
            type(point.y) == 'number'
        then
            local me = windower.ffxi.get_mob_by_target('me')
            if me then
                local delta_x = math.abs(me.x - point.x)
                local delta_y = math.abs(me.y - point.y)

                min = tonumber(min) or 0
                max = tonumber(max) or 50

                local distance_squared = (delta_x * delta_x) + (delta_y * delta_y)
                local min_squared = min * min
                local max_squared = max * max

                return distance_squared >= min_squared and distance_squared <= max_squared
            end
        end

        return false
    end

    ---------------------------------------------------------------------------
    --
    context.checkPosition = function(...)
        local d = context.distanceTo(...)
        --writeVerbose('cp.distance: %.2f':format(d))
        if type(d) == 'number' then return d < 1 end
    end

    ---------------------------------------------------------------------------
    context.isWaypointRunner = function()
        local options = context.vars.waypoints_ex
        if not options or not options._current then return false end
        local selectors = require('./lib/target-selectors')
        local runner = selectors.waypointRunner(options, options._current)
        if runner ~= nil then return context.selfMatches(runner) end
        return not selectors.waypointLeaderOnly(options, options._current) or context.me.is_party_leader
    end

    -- Check only the departure from the first stop, before scheduling the
    -- movement job. A held route leaves other idle actions free to run.
    context.waypointDepartureReady = function()
        local options=context.vars.waypoints_ex
        local route=options._current
        if not route.departure_precondition then
            options._departure_hold=nil
            return true
        end
        local progress=smartMove.waypointProgress['waypoints_ex:'..options.active]
        if progress and (progress.zone~=context.zone_id or
            (route.scoped and progress.scope~=context.scopes.battle)) then progress=nil end
        local departing=progress and progress.pendingLeave==1
        if not progress then
            -- Starting on the first point skips arrival and runs onleave.
            local first=route.points[1]
            local me=context.me.mob
            if not first or not me then return false end
            local radius=math.max(first.tolerance or route.tolerance or smartMove.tolerance,
                first.corner_radius or route.corner_radius or 0)
            departing=(me.x-first.x)^2+(me.y-first.y)^2 <= radius^2
        end
        if departing and not context.evaluateAllConditions(route.departure_precondition) then
            if not options._departure_hold then context.log('Waiting at camp for departure conditions') end
            options._departure_hold=true
            return false
        end
        if options._departure_hold then context.log('Camp departure conditions cleared') end
        options._departure_hold=nil
        return true
    end

    -- Refresh or start a continuous waypoint route. The explicit configuration
    -- wins; otherwise use the route selected by waypoints-ex.
    context.waypointRoute = function(config)
        if not context.movementAvailable() then return nil,'reserved' end
        local options=context.vars.waypoints_ex
        config=config or (options and options._current)
            or (options and options.data and options.data[options.active])
        if type(config)~='table' then return nil,'route unavailable' end
        local route=require('./lib/waypoint-route')
        route.attachVariables(context)
        local routeKey
        if options and type(options.active)=='string' then
            local activeConfig=options.data and options.data[options.active]
            if config==options._current or config==activeConfig then
                routeKey='waypoints_ex:'..options.active
            end
        end
        local function refreshWaypointPlayer()
            local ffxi=windower.ffxi
            local player=ffxi.get_player and ffxi.get_player()
            if player and player.vitals and context.me and context.me.id==player.id then
                context.player=player
                applyPlayerVitals(context.me,player.vitals)
            end
            return player
        end
        local function runHook(point, phase)
            local guard=require('./lib/action-errors')
            local hook={name=('Waypoint %s (%s, %s)'):format(phase,point.x,point.y),
                importedFrom=routeKey,commands={}}
            local timeout=tonumber(config.hook_timeout)
            if timeout and timeout>0 then hook.hookDeadline=os.clock()+timeout end
            if not guard.compileBlock(hook,point[phase],phase,hook.commands) then return false end
            local ffxi=windower.ffxi
            hook.waypointScope=require('./lib/target-selectors').waypointScope(
                context,routeKey and options,ffxi.get_party and ffxi.get_party(),
                refreshWaypointPlayer(),globals and globals.ipc_job_info,config)
            hook.waypointScope.movementJob=smartMove.current
            hook.waypointScope.variableContext=context
            hook.waypointScope.routeVars=route.pointVariables(config,point,options and options.vars)
            return guard.commands(hook,context,phase)
        end
        local function pointEnabled(point)
            local guard=require('./lib/action-errors')
            refreshWaypointPlayer()
            point.whenAction=point.whenAction or {
                name=('Waypoint (%s, %s)'):format(point.x,point.y),importedFrom=routeKey,
                when=guard.normalizeWhen(point.when),
            }
            local evaluate=context._evaluateWaypointWhen
            point.whenAction.waypointScope={variableContext=context,
                routeVars=route.pointVariables(config,point,options and options.vars)}
            local ok, enabled=guard.evaluate(point.whenAction,context,function()
                return evaluate(point.whenAction.when)
            end,'when',point.whenAction.when)
            return ok and enabled
        end
        local jobId=smartMove:waypointRoute(config,nil,routeKey,context.scopes.battle,true,runHook,pointEnabled)
        return jobId~=nil,jobId
    end

    ---------------------------------------------------------------------------
    --
    context.move = function(...)
        if not context.movementAvailable() then return nil, 'reserved' end
        local pos = context_makeXYDO(...)
        if not pos then return end

        local me = windower.ffxi.get_mob_by_target('me')

        local x = pos.x
        local y = pos.y
        local duration = pos.duration

        if type(pos.offset) == 'number' and pos.offset ~= 0 then
            local vme = V({me.x, me.y})
            local vpos = V({pos.x, pos.y})
            local vto = vpos:subtract(vme)
            local len = vto:length()
            if len ~= pos.offset then
                vto = vto:normalize():scale(len + pos.offset)

                x = me.x + vto[1]
                y = me.y + vto[2]
            end
        end

        -- If there's an existing job that exactly matches the newly requested one,
        -- then let's just let that job continue.
        local existingJob = smartMove:getJobInfo()
        if existingJob and (tonumber(duration) or 0) <= 0 then
            if existingJob.mode == 'position' then
                local jp = existingJob.position
                if 
                    jp and
                    jp[1] == pos.x and
                    jp[2] == pos.y and
                    (existingJob.canJitter ~= false) == (pos.jitter ~= false)
                then
                    return true
                end
            end
        end

        local jobId = smartMove:moveTo(x, y, nil, nil, pos)
        if jobId then
            local immediate = (tonumber(duration) or 0) <= 0
            if immediate then
                return true
            end

            local start = os.clock()
            local sawImmobilized=require('./lib/movement-afflictions').current(windower.ffxi)
            duration = math.max(duration, 0.01)

            coroutine.sleep(0.5)

            while true do
                if not context.movementAvailable() then return nil, 'reserved' end
                local now = os.clock()
                local job = smartMove:getJobInfo()
                sawImmobilized=sawImmobilized or (job and job.immobilized)
                    or require('./lib/movement-afflictions').current(windower.ffxi)
                local timedOut = false

                -- If the job is still running and our duration has ellapsed, cancel it
                if 
                    job and
                    job.jobId == jobId and
                    (now - start) >= duration 
                then
                    smartMove:cancelJob(jobId)
                    job = nil
                    timedOut = true
                end

                -- If we're already in position, we can stop
                local arrived
                if type(pos.tolerance) == 'number' then
                    local actualDistance = context.distanceTo(x, y)
                    arrived = type(actualDistance) == 'number' and actualDistance <= pos.tolerance
                else
                    arrived = context.checkPosition(x, y)
                end
                if arrived then
                    -- If the current job is still the one we started, we can cancel that
                    if job and job.jobId == jobId then
                        smartMove:cancelJob(jobId)
                    end
                    --context.log('The movement operation completed successfully.')
                    return true
                end

                -- If there's no job, or the job doesn't match ours, we've finished
                -- before we got into position for some reason (manual follow cancel, etc)
                if 
                    job == nil or
                    job.jobId ~= jobId
                then
                    --context.log('The movement operation was not completed.')
                    return nil, timedOut and (sawImmobilized and 'immobilized' or 'timeout') or 'cancelled'
                end

                coroutine.sleep(0.25)
            end
        end

        --context.log('The movement operation could not be scheduled.')
    end

    --------------------------------------------------------------------------------------
    -- 
    context.cancelFollow = function ()
        if not context.movementAvailable() then return nil, 'reserved' end
        -- local command = makeSelfCommand('follow')
        -- sendActionCommand(command, context, 0.5)
        smartMove:cancelJob()
    end

    context.findFieldItem = function(name)
        -- Note:
        --  Emblazoned Reliquary (Blue)
        --      - "spawn_type": 2, "models": [965]
        --  Emblazoned Reliquary (Brown)
        --      - "spawn_type": 2, "models": [966]
        --  Emblazoned Reliquary (Gold)
        --      - "spawn_type": 2, "models": [967]
        return
    end

    local function squaredMobDistanceBounds(minimum, maximum)
        if type(minimum)=='number' and type(maximum)=='number'
            and minimum >= 0 and minimum < math.huge and maximum >= minimum then
            return minimum * minimum, maximum * maximum
        end
    end

    local function namedMobDistanceBounds(options)
        assert(options.distance == nil, 'Use min_distance and max_distance in finder options')
        local minimum, maximum = options.min_distance, options.max_distance
        if minimum == nil and maximum == nil then return 0, 50 * 50 end
        if minimum == nil then minimum = 0 end
        if maximum == nil then maximum = math.huge end
        return squaredMobDistanceBounds(minimum, maximum)
    end

    local function mobFinderArgs(...)
        local args = {...}
        local first = args[1]
        if type(first) == 'table' and (first.min_distance ~= nil or first.max_distance ~= nil
            or first.distance ~= nil) then return args end
        return varargs(args)
    end

    --------------------------------------------------------------------------------------
    context.findNextMob = function(...)
        context.find_result = nil
        local names = mobFinderArgs(...)
        local minDistance, maxDistance
        if type(names[1]) == 'table' then
            minDistance, maxDistance = namedMobDistanceBounds(names[1])
        else
            minDistance, maxDistance = squaredMobDistanceBounds(0, math.abs(math.min(tonumber(names[1]) or 50, 50)))
        end
        local best = nil

        if minDistance and #names > 0 then
            local mobs = windower.ffxi.get_mob_array()
            
            for key, _mob in pairs(mobs) do
                local mob = _mob and windower.ffxi.get_mob_by_id(_mob.id)
                if
                    mob and 
                    mob.spawn_type == SPAWN_TYPE_MOB and
                    mob.valid_target and
                    mob.distance >= minDistance and mob.distance <= maxDistance and
                    (context.bt == nil or context.bt.id ~= mob.id) and              -- Only pick the mob that's not our current battle target
                    (mob.claim_id == 0 or partyInfo:canShareClaim(mob.claim_id))    -- Only pick mobs that we could actually claim
                then
                    local candidate = mob
                    if 
                        (candidate.status == STATUS_ENGAGED and (best == nil or best.status ~= STATUS_ENGAGED)) or
                        (candidate.status == STATUS_ENGAGED and best and best.status == STATUS_ENGAGED and candidate.distance < best.distance) or
                        (best == nil or candidate.distance < best.distance)
                    then
                        if arrayIndexOfStrI(names, candidate.name) then
                            best = candidate
                        end
                    end
                end
            end

            if best then
                local f = { symbol = 't', mob = best }
                initContextTargetSymbol(context, f)

                context.find_result = f
                return context.find_result
            end
        end
        context.mob = nil
    end

    --------------------------------------------------------------------------------------
    -- Find and returns the first mob from a list of mob names that is within
    -- targeting range. If multiple mobs with the same name are found, the
    -- nearest of those mobs will be returned. The result will be placed
    -- into the `mob` context symbol.
    context.findFirstMob = function(...)
        local names = mobFinderArgs(...)
        local count = #names

        context.mob = nil

        if count > 0 then
            local start = 1
            local distance = 50 * 50
            local minDistance, maxDistance
            if type(names[1]) == 'table' then
                minDistance, maxDistance = namedMobDistanceBounds(names[1])
                if not minDistance then return end
                start = 2
            elseif type(names[1]) == 'number' then
                distance = names[1] * names[1]
                start = 2
            end
            if count < start then return end

            local best = nil
            local besti = math.huge
            local bestd = math.huge

            local mobs = windower.ffxi.get_mob_array()
            for id, _mob in pairs(mobs) do
                if 
                    _mob.valid_target and
                    _mob.hpp and
                    _mob.hpp > 0 and
                    _mob.distance and
                    (not minDistance or (_mob.distance >= minDistance and _mob.distance <= maxDistance))
                then
                    local i = context.any(_mob.name, names)
                    if
                        i and i >= start and (
                            (i < besti) or
                            (i == besti and _mob.distance < bestd)
                        )
                    then
                        besti   = i
                        bestd   = _mob.distance
                        best    = _mob
                    end
                end
            end

            if best and (minDistance or best.distance < distance) then
                local result = { symbol = best.name, mob = best }
                initContextTargetSymbol(context, result)

                context.mob = result
                return context.mob
            end
        end
    end

    local function matchesMobIdentifier(mob, identifier)
        if type(identifier) == 'table' then
            for _, value in ipairs(identifier) do
                if matchesMobIdentifier(mob, value) then return true end
            end
        elseif type(identifier) == 'number' then
            return mob.id == identifier
        elseif type(identifier) == 'string' then
            if string.lower(identifier) == 'bt' then
                return context.bt ~= nil and type(context.bt.id) == 'number' and mob.id == context.bt.id
            end
            return string.lower(mob.name) == string.lower(identifier)
        end
        return false
    end

    context.bearingInRange = function(target, spec, looker)
        local start, sweep = directionality.parseBearingRange(spec)
        return start ~= nil and directionality.bearingInRange(
            looker or windower.ffxi.get_mob_by_target('me'), target, start, sweep)
    end

    local function findMobMatching(identifier, distance, withAggro, predicate, candidates)
        context.mob = nil
        local bearingStart, bearingSweep, looker
        local minDistance, maxDistance
        if type(distance) == 'table' then
            assert(withAggro == nil, 'Use with_aggro in the finder options table')
            local options = distance
            minDistance, maxDistance = namedMobDistanceBounds(options)
            withAggro = options.with_aggro
            if options.bearing ~= nil then
                bearingStart, bearingSweep = directionality.parseBearingRange(options.bearing)
                if bearingStart == nil then return end
                looker = windower.ffxi.get_mob_by_target('me')
                if not looker then return end
            end
        else
            if distance == nil then distance = 50 end
            if type(distance) ~= 'number' or distance <= 0 then return end
            minDistance, maxDistance = squaredMobDistanceBounds(0, distance)
        end

        if 
            minDistance and
            (identifier == nil or type(identifier) == 'number' or type(identifier) == 'string' or type(identifier) == 'table')
        then
            local mobs
            if candidates then
                mobs = candidates
            elseif type(identifier) == 'number' then
                if not (identifier >= 1 and identifier <= 0xFFFFFFFF and identifier % 1 == 0) then return end
                mobs = {windower.ffxi.get_mob_by_id(identifier)}
            else
                mobs = windower.ffxi.get_mob_array()
            end
            local nearest = nil

            for key, mob in pairs(mobs) do
                if mob.distance >= minDistance and mob.distance <= maxDistance then
                    if
                        mob.spawn_type == SPAWN_TYPE_MOB and
                        mob.valid_target and
                        mob.hpp > 0 and
                        partyInfo:canShareClaimOnMob(mob)
                    then
                        if
                            (identifier == nil or matchesMobIdentifier(mob, identifier))
                        then
                            if
                                (withAggro == nil or (mob.status == STATUS_ENGAGED) == (not not withAggro)) and
                                (nearest == nil or nearest.distance > mob.distance
                                    or (candidates and nearest.distance == mob.distance and mob.id < nearest.id)) and
                                (not bearingStart or directionality.bearingInRange(looker, mob, bearingStart, bearingSweep))
                            then
                                local accepted = true
                                if predicate then
                                    local candidate = {}
                                    for field, value in pairs(mob) do candidate[field] = value end
                                    candidate.distance = math.sqrt(mob.distance)
                                    candidate.buffs = actionStateManager:getBuffsForEntity(mob,context.player)
                                    local environment = setmetatable({mob = candidate}, {
                                        __index = function(_, key)
                                            if candidate[key] ~= nil then return candidate[key] end
                                            return context[key]
                                        end,
                                    })
                                    setfenv(predicate, environment)
                                    accepted = predicate()
                                end
                                if accepted then nearest = mob end
                            end
                        end
                    end
                end
            end

            if nearest then
                -- Store actual distance
                nearest.distance = math.sqrt(nearest.distance)

                -- Store any managed buffs
                nearest.buffs = actionStateManager:getBuffsForEntity(nearest,context.player)

                if settings.verbosity >= VERBOSITY_DEBUG then
                    writeDebug('Nearest mob match: %s (%s) (distance: %s)':format(
                        text_mob(nearest.name, Colors.debug),
                        text_number('%03X':format(nearest.index), Colors.debug),
                        text_number('%.1f':format(nearest.distance), Colors.debug)
                    ))
                end

                context.mob = nearest
                return nearest
            end
        end
    end

    context.findMob = function(identifier, distance, withAggro)
        return findMobMatching(identifier, distance, withAggro)
    end

    context.findMobWhere = function(identifier, expression, distance, withAggro)
        if type(expression) ~= 'string' or not expression:find('%S') then
            error('findMobWhere: expected a non-empty predicate expression')
        end
        local predicate = executionFactory.get(expression)
        return findMobMatching(identifier, distance, withAggro, predicate)
    end

    --------------------------------------------------------------------------------------
    -- Resolve an explicit entity without changing selection or member enumeration.
    -- Never return nil: optional-target helpers interpret nil as a default target.
    context.mobById = function(id)
        if type(id) ~= 'number' or id <= 0 or id ~= math.floor(id) or id == math.huge then
            error('mobById: expected a positive numeric entity ID')
        end
        local mob = windower.ffxi.get_mob_by_id(id)
        if not mob or mob.id ~= id or type(mob.index) ~= 'number' then
            error('mobById: entity not available: ' .. tostring(id))
        end
        local known = context.alliance_by_id and context.alliance_by_id[id]
        local entity = {
            symbol='entity', mob=mob, member=known and known.member,
            in_party=mob.in_party, in_alliance=mob.in_alliance,
        }
        initContextTargetSymbol(context, entity)
        entity.buffs = entity.buffs or {}
        return entity
    end

    context.mobByIndex = function(index)
        if type(index) ~= 'number' or index <= 0 or index ~= math.floor(index) or index == math.huge then
            error('mobByIndex: expected a positive numeric entity index')
        end
        local mob = windower.ffxi.get_mob_by_index(index)
        if not mob or mob.index ~= index or type(mob.id) ~= 'number' then
            error('mobByIndex: entity not available: ' .. tostring(index))
        end
        return context.mobById(mob.id)
    end


    --------------------------------------------------------------------------------------
    -- Returns the number of mobs within [distance] of you
    context.mobsInRange = function (distance, withAggro)
        local count = 0
        local nearest = nil

        context.nearest_mob = nil
        if type(distance) == 'number' and distance > 0 then
            local mobs = windower.ffxi.get_mob_array()
            local distanceSquared = distance * distance
            
            

            for key, mob in pairs(mobs) do
                if 
                    mob.spawn_type == SPAWN_TYPE_MOB and
                    mob.valid_target and
                    mob.hpp > 0 and
                    mob.distance <= distanceSquared
                then
                    local hasAggro = mob.status == STATUS_ENGAGED and (
                        mob.claim_id == 0 or
                        context.party1_by_id[mob.claim_id] or
                        context.party1_by_index[mob.target_index or 0]
                    )

                    if 
                        not withAggro or
                        hasAggro
                    then
                        if nearest == nil or mob.distance < nearest.distance then
                            nearest = mob
                        end
                        count = count + 1
                    end
                end
            end
        end

        if nearest then
            local result = { symbol = 'nearest_mob', mob = nearest }

            initContextTargetSymbol(context, result)

            result.distanceTo = result.distance
            context.nearest_mob = result
        end

        return count
    end

    --------------------------------------------------------------------------------------
    -- Returns the number of mobs within [distance] of the specified point
    context.mobsInRangeOf = function(point, distance, withAggro)
        local count = 0
        local nearest = nil

        -- If no point is specified, we'll assume we're measuring from ourself (default mobsInRange behavior)
        if point == nil then
            return context.mobsInRange(distance, withAggro)
        end

        context.nearest_mob = nil
        if point and type(point.x) == 'number' and type(point.y) == 'number' then
            if type(distance) == 'number' and distance > 0 then
                local mobs = windower.ffxi.get_mob_array()
                local distanceSquared = distance * distance

                for key, mob in pairs(mobs) do
                    if 
                        mob.spawn_type == SPAWN_TYPE_MOB and
                        mob.valid_target and
                        mob.hpp > 0
                    then

                        local xoff = (mob.x - point.x)
                        local yoff = (mob.y - point.y)

                        local distanceToSquared = (xoff * xoff) + (yoff * yoff)

                        if distanceToSquared <= distanceSquared then
                            local hasAggro = mob.status == STATUS_ENGAGED and (
                                mob.claim_id == 0 or
                                context.party1_by_id[mob.claim_id] or
                                context.party1_by_index[mob.target_index or 0]
                            )

                            if 
                                not withAggro or
                                hasAggro
                            then
                                mob.distanceTo = distanceToSquared
                                if nearest == nil or mob.distanceTo < nearest.distanceTo then
                                    nearest = mob
                                end
                                count = count + 1
                            end
                        end
                    end
                end
            end
        end

        if nearest then
            local result = { symbol = 'nearest_mob', mob = nearest }
            
            initContextTargetSymbol(context, result)

            result.distanceTo = math.sqrt(nearest.distanceTo)
            context.nearest_mob = result
        end

        return count
    end

    --------------------------------------------------------------------------------------
    -- The optional first argument is a radius or a table of distance bounds.
    context.findMobs = function(...)
        local count = 0
        local names = mobFinderArgs(...)
        local results = { }
        local start = 1

        local minDistance, maxDistance = 0, 50 * 50
        local hasBounds = type(names[1]) == 'table'
        if hasBounds then
            minDistance, maxDistance = namedMobDistanceBounds(names[1])
            start = 2
        elseif type(names[1]) == 'number' then
            if names[1] <= 0 then
                context.mob = nil
                return
            end
            minDistance, maxDistance = squaredMobDistanceBounds(0,names[1])
            start = 2
        end

        local identifiers = {}
        for i = start, #names do identifiers[#identifiers + 1] = names[i] end

        if minDistance then
            local mobs = windower.ffxi.get_mob_array()

            for key, mob in pairs(mobs) do
                if 
                    mob.spawn_type == SPAWN_TYPE_MOB and
                    mob.valid_target and
                    mob.hpp > 0 and
                    mob.distance >= minDistance and mob.distance <= maxDistance and
                    partyInfo:canShareClaimOnMob(mob)
                then
                    if 
                        names[1] == nil or (hasBounds and #identifiers == 0) or
                        matchesMobIdentifier(mob, identifiers)
                    then
                        mob.buffs = actionStateManager:getBuffsForEntity(mob,context.player)
                        arrayAppend(results, mob)
                        count = count + 1
                    end
                end
            end
        end

        if count > 0 then return results end
        context.mob = nil
    end

    --------------------------------------------------------------------------------------
    -- Forces the next battle target to the specified mob (id or object)
    context.setBattleTarget = function(mob, engage)
        assert(engage==nil or type(engage)=='boolean', 'setBattleTarget engage must be boolean')
        if type(mob) == 'table' and mob[1] then mob = mob[1] end
        if type(mob) == 'table' then mob = mob.id end
        if type(mob) == 'number' then
            actionStateManager.user_target_id = mob
            actionStateManager.user_target_engage = engage~=false
            return true
        end
    end

    -------------------------------------------------------------------------------------
    -- Try to release the specified trust
    context.releaseTrust = function (name)
        name = tostring(name)
        if name then
            name = name:lower()
            for i = 1, 5 do
                local member = context['p' .. i]
                if member and member.is_trust then
                    if tostring(member.name):lower() == name and member.distance <= 5 then
                        -- We need to give aggro a chance to cool down
                        context.wait(2)

                        sendActionCommand(
                            'input /returnfaith "%s"':format(member.name),
                            context)

                        -- There's a 6 second delay before we can reliably use any other actions once releasing
                        -- a trust. Further, there's a roughly 2 second delay before the trust stops reading as
                        -- a member of the party.
                        context.wait(6 + 2)

                        return true
                    end
                end
            end
        end
    end

    -------------------------------------------------------------------------------------
    -- Find a single member in the party, returning the matching context 
    -- party member object.
    context.findInParty = function(name)
        if type(name) ~= 'string' then return end
        name = string.lower(name)
        for i = 0, 5 do
            local symbol = 'p' .. i
            local p = context[symbol]
            if p ~= nil and string.lower(p.name) == name then
                return p
            end
        end
    end

    -------------------------------------------------------------------------------------
    -- Find the best spell name associated with the specified trust party name
    context.trustSpellName = function(partyName)
        if type(partyName) == 'string' then
            local metadata = getTrustSpellMeta(partyName,
                TrustSearchModes.best,
                context.player,
                context.party)

            if metadata then
                local spell = resources.spells[metadata.id]
                if spell then
                    return spell.name
                end
            end
        end
    end

    -------------------------------------------------------------------------------------
    -- Determine if the current zone is a battle zone
    context.isBattleZone = function ()
        local zone = context.zone
        if not zone then
            return
        end

        -- Battle zones are where pets can be summoned. Note that the Windower data incorrectly marks
        -- the three PAST starting cities as pet-allowed zones, so we have to explicitly filter those out.
        return zone.can_pet == true and
            zone.id ~= 80 and   -- South San d'Oria [S]
            zone.id ~= 87 and   -- Bastok Markets [S]
            zone.id ~= 94       -- Windurst Waters [S]
    end

    -------------------------------------------------------------------------------------
    --Determine if you're currently in a battlefield
    context.isBattlefield = function ()
        return context.hasBuff('Battlefield', 'Voidwatcher', 'Confrontation')
    end

    -------------------------------------------------------------------------------------
    -- Trust zones are the same as battle zones. We might be proven wrong at 
    -- some point, but we'll refine that easily if needed.
    context.isTrustZone = context.isBattleZone

    -------------------------------------------------------------------------------------
    -- Ensure trusts are present. Finds the first trust in the list that is ready
    -- to be called (not at max trusts, not already summoned, not in a city etc...)
    -- and summons it.
    context.needsTrust = function (...)
        local names = varargs({...})

        if
            names and
            #names > 0 and 
            context.party.party1_count < 6 and
            context.me.is_party_leader and
            context.isTrustZone()
        then
            local player = context.player
            local maxTrusts = getMaxTrusts(player)
            local numTrusts = #context.party1_trusts

            -- If there's still room to call trusts...
            if maxTrusts > numTrusts then
                for i, name in ipairs(names) do
                    local spell = findSpell(name)

                    -- If we've found the spell, it's a Trust spell, the corresponding trust isn't already in the party,
                    -- and the player is able to use the spell, then we've found our target.
                    if 
                        spell and
                        spell.type == 'Trust' and
                        not context.partyByName(spell.party_name) and
                        canUseSpell(player, spell) 
                    then
                        context.spell = spell
                        return context.spell
                    end
                end
            end
        end
    end

    -------------------------------------------------------------------------------------
    -- Calls the trust referenced by the specified spell
    context.callTrust = function(spell)
        if spell == nil then
            spell = context.spell
        elseif type(spell) == 'string' then
            spell = findSpell(spell)
        end

        if type(spell) ~= 'table' or spell.type ~= 'Trust' then
            return
        end

        return context.useSpell(context.me)
    end

    -------------------------------------------------------------------------------------
    -- Find the first party member with one of the specified buffs
    context.partyHasBuff = function (...)
        local names = varargs({...})
        for i, p in ipairs(PARTY_MEMBER_FIELD_NAMES) do
            local member = context[p]
            if member and member.buffs then
                if context.hasBuff(member, names) then
                    context.member = member
                    return true
                end
            end
        end
    end
    context.partyHasEffect = context.partyHasBuff

    context.hasBuff = function(...)
        local args = {...}
        local start_index = 1
        local target = context.me

        -- Find a target override
        if
            isEffectTarget(args[start_index])
        then
            target = args[start_index]
            start_index = start_index + 1
        elseif
            type(args[start_index]) == 'string' and
            isEffectTarget(context[args[start_index]])
        then
            target = context[args[start_index]]
            start_index = start_index + 1
        elseif
            args[start_index] == nil
        then
            start_index = start_index + 1
        end

        -- Find a strictness override
        local use_strict = false
        if
            args[start_index] == 'use-strict' or
            args[start_index] == 'not-strict'
        then
            if args[start_index] == 'use-strict' then
                use_strict = true
            end
            start_index = start_index + 1
        end

        local names = args
        if
            type(args[start_index]) == 'table' and
            #args[start_index] > 0
        then
            names = args[start_index]
            start_index = 1
        end

        local buffs = target.buffs or actionStateManager:getBuffsForEntity(target,context.player)

        for i = start_index, #names do
            local name = names[i]

            local buff = hasBuffInArray(buffs, name, use_strict)

            if buff then
                context.effect = buff
                context.effect_count = arrayCountOccurences(buffs, buff.id)

                -- if target.spawn_type ~= SPAWN_TYPE_MOB then
                --     context.member = target
                -- end
                return buff
            end
        end
    end
    context.hasEffect = context.hasBuff

    -- Every requested buff must be known on the target. Unlike hasBuff, this
    -- boolean query does not replace the selected effect/effect_count.
    context.hasAllBuffs = function(...)
        local args = {...}
        local start_index = 1
        local target = context.me
        if isEffectTarget(args[1]) then
            target = args[1]
            start_index = 2
        elseif type(args[1]) == 'string' and isEffectTarget(context[args[1]]) then
            target = context[args[1]]
            start_index = 2
        elseif args[1] == nil then
            start_index = 2
        end

        local strict = args[start_index] == 'use-strict'
        if strict or args[start_index] == 'not-strict' then
            start_index = start_index + 1
        end
        local names = args
        if type(args[start_index]) == 'table' and args[start_index].id == nil then
            names = args[start_index]
            start_index = 1
        end
        if type(target) ~= 'table' then return false end
        local buffs = target.buffs or actionStateManager:getBuffsForEntity(target,context.player)
        for i = start_index, #names do
            if not hasBuffInArray(buffs, names[i], strict) then return false end
        end
        return true
    end
    context.hasAllEffects = context.hasAllBuffs

    --------------------------------------------------------------------------------------
    -- Tries to use the specified action to remove an effect on the target
    context.removeEffect = function(target, effect, with)
        target = target or context.member
        
        if type(target) == 'string' then target = context[target] end
        if type(target) ~= 'table' then return end

        effect = effect or context.effect
        with = with or context.spell or context.ability or context.item

        effect = hasBuffInArray(target.buffs or actionStateManager:getBuffsForEntity(target,context.player), effect)
        if effect and with then
            if context.canUse(with) then
                context.use(target)
                if target.spawn_type == SPAWN_TYPE_MOB or target.spawn_type == SPAWN_TYPE_TRUST then
                    if context.action.complete then
                        actionStateManager:setMobBuff(target, effect.id, false)
                    end
                end
            end
        end

        context.postpone(2)
    end

    context.spellEffectId = function(name)
        local spell = findSpell(name)
        return spell and spell.status
    end
    context.spellBuffId = context.spellEffectId

    --------------------------------------------------------------------------------------
    -- Determine if the target has the effect triggered by the specified spell or ability.
    -- If no target is specified, it's assumed to be the player.
    context.hasEffectOf = function(...)
        local args = {...}

        local start_index = 1
        local target = context.me

        -- Find a target override
        if
            isEffectTarget(args[start_index])
        then
            target = args[start_index]
            start_index = start_index + 1
        elseif
            type(args[start_index]) == 'string' and
            isEffectTarget(context[args[start_index]])
        then
            target = context[args[start_index]]
            start_index = start_index + 1
        elseif
            args[start_index] == nil
        then
            start_index = start_index + 1
        end

        -- Find a strictness override
        local use_strict = false
        if
            args[start_index] == 'use-strict' or
            args[start_index] == 'not-strict'
        then
            if args[start_index] == 'use-strict' then
                use_strict = true
            end
            start_index = start_index + 1
        end

        local names = args
        if
            type(args[start_index]) == 'table' and
            #args[start_index] > 0
        then
            names = args[start_index]
            start_index = 1
        end

        local buffs = target.buffs or actionStateManager:getBuffsForEntity(target,context.player)
        for i = start_index, #names do
            local name = names[i]

            if type(name) == 'table' then
                name = name.name or name
            end

            local spell = findSpell(name)
            local ability = findJobAbility(name)

            local res = spell or ability
            local buffId = res and res.status

            if buffId then
                local buff = hasBuffInArray(buffs, buffId, use_strict)
                if buff then
                    context.effect = buff    
                    context.effect_count = arrayCountOccurences(buffs, buff.id)
                    return buff
                end
            end
        end        
    end

    --------------------------------------------------------------------------------------
    -- Cancels a cancellable beneficial buff
    context.cancelBuff = function(...)
        local names = varargs({...}, context.effect and context.effect.name)
        local cancelled = false
        local num_cancelled = 0
        for i, name in ipairs(names) do
            local buff = hasBuff(nil, name)
            if buff then
                windower.ffxi.cancel_buff(buff.id)
                num_cancelled = num_cancelled + 1
                cancelled = true
            end
        end

        return num_cancelled > 0 and num_cancelled
    end

    --------------------------------------------------------------------------------------
    -- Cancels the buff imparted by the specified spell or ability
    context.cancelBuffOf = function(name)
        if name then
            local spell = findSpell(name)
            local ability = findJobAbility(name)

            local res = spell or ability
            local buffId = res and res.status
            if buffId then
                local buff = hasBuff(nil, buffId)
                if buff then
                    windower.ffxi.cancel_buff(buffId)
                    return true
                end
            end
        end

        return false
    end

    --------------------------------------------------------------------------------------
    -- Get the number of finishing moves
    context.finishingMoves = function ()
        return getFinishingMoves(context.player)
    end

    --------------------------------------------------------------------------------------
    -- Get the number for the specified roll
    context.rollNumber = function (roll)
        local ability = findJobAbility(roll)
        if ability and ability.type == 'CorsairRoll' then
            return actionStateManager:getRollCount(ability.id)
        end

        return 0
    end

    --------------------------------------------------------------------------------------
    -- Get the latest roll
    context.getLatestRoll = function(name)
        local latest = actionStateManager:getLatestRoll()

        if latest ~= nil then
            latest = json.parse(json.stringify(latest))
            if 
                type(latest.name) == 'string' and
                type(name) == 'string'
            then
                -- If we have a roll and a name was provided, match those up
                if latest.name:lower() == name:lower() then
                    context.latestRoll = latest
                end
            else
                context.latestRoll = latest
            end
        end

        return context.latestRoll
    end

    --------------------------------------------------------------------------------------
    -- Clears tracking of the current weapon skill and skillchain info (if any)
    context.resetSkillchain = function()
        if context.skillchain or context.party_weapon_skill then
            actionStateManager:clearSkillchain(context.bt)
            --actionStateManager:setSkillchain(nil, context.bt)
            actionStateManager:clearPartyWeaponSkills()
        end

        context.skillchain = nil
        context.party_weapon_skill = nil

        return true
    end

    --------------------------------------------------------------------------------------
    -- Returns true if the specified buff is active
    context.isCureSpell = function(value)
        if type(value)=='table' then
            if value.kind and value.kind~='spell' then return false end
            value=value.id or value.name
        end
        return cureSpell(findSpell(value))
    end

    context.canMagicBurst = function(spell, target, maxAge)
        return magicBurst.check(spell, target, context, {
            findSpell = findSpell,
            findMonsterAbility = function(name)
                return findMonsterAbility(name,'English')
            end,
            elements = resources.elements,
            getSkillchain = function(mob) return actionStateManager:getSkillchain(mob) end,
            now = os.clock,
        }, maxAge)
    end

    context.spellHasSkill = function(value, skill)
        local skillId=type(skill)=='number' and skill or magicSkills[skill]
        if not skillId then return false end
        if type(value)=='table' then
            if value.kind and value.kind~='spell' then return false end
            value=value.id or value.name
        end
        local spell=findSpell(value)
        return spell~=nil and spell.skill==skillId
    end

    for name, skill in pairs({
        isDivineSpell='divine', isHealingSpell='healing',
        isEnhancingSpell='enhancing', isEnfeeblingSpell='enfeebling',
        isElementalSpell='elemental', isDarkSpell='dark',
        isSummoningSpell='summoning', isNinjutsuSpell='ninjutsu',
        isSingingSpell='singing', isBlueSpell='blue', isGeomancySpell='geomancy',
    }) do
        local skillName=skill
        context[name]=function(value) return context.spellHasSkill(value, skillName) end
    end

    context.skillchaining = function (...)
        local names = varargs({...})
        local skillchain = context.skillchain
        if
            context.party_weapon_skill and
            skillchain and
            skillchain.name ~= nil and  (
                names[1] == nil or
                names[skillchain.name] or
                arrayIndexOfStrI(names, skillchain.name) or
                (skillchain.name == 'Light' and
                    not arrayIndexOfStrI(context.party_weapon_skill.skillchains, 'Light') and arrayContainsAnyStrI(names, SKILLCHAIN_ALIASES.Light1)) or         -- Explicit Light 1: The ws DOES NOT have the Light attribute, and we're looknig for Light I
                (skillchain.name == 'Light' and 
                    arrayIndexOfStrI(context.party_weapon_skill.skillchains, 'Light') and arrayContainsAnyStrI(names, SKILLCHAIN_ALIASES.Light2)) or             -- Explicit Light 2: The ws DOES have the Light attribute, and we're looking for Light 2
                (skillchain.name == 'Darkness' and 
                    not arrayIndexOfStrI(context.party_weapon_skill.skillchains, 'Darkness') and arrayContainsAnyStrI(names, SKILLCHAIN_ALIASES.Darkness1)) or   -- Explicit Darkness 1: The ws DOES NOT have the Darkness attribute, and we're looknig for Darkness I
                (skillchain.name == 'Darkness' and 
                    arrayIndexOfStrI(context.party_weapon_skill.skillchains, 'Darkness') and arrayContainsAnyStrI(names, SKILLCHAIN_ALIASES.Darkness2))          -- Explicit Darkness 2: The ws DOES have the Light attribute, and we're looking for Light 2
            )
        then
            context.skillchain_age = os.clock() - skillchain.time
            return true
        end
    end

    --------------------------------------------------------------------------------------
    -- Similar to skillchaining, but only triggers if a minimum amount
    -- of time has ellapsed since the weapon skill was used.
    context.skillchaining2 = function(...)
        local result = context.skillchaining(...)
        if result then
            if context.skillchain_age >= settings.skillchainDelay - 1 then
                return result
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Suppresses offensive magic spells via canUseSpell (and canUse)
    context.suppressOffensiveMagic = function()
        if context and context.vars then
            if type(context.vars.__suppress_offensive_magic) == 'number' then
                context.vars.__suppress_offensive_magic = context.vars.__suppress_offensive_magic + 1
            else
                context.vars.__suppress_offensive_magic = 1
            end
        end

        return true
    end

    --------------------------------------------------------------------------------------
    -- Sends a raw packet to the game
    context.sendPacket = function(id, data)
        -- local packet = packets.new('outgoing', 0x05B)
        -- packet["Target"] = obj['Target']
        -- packet["Option Index"]=obj["Option Index"]
        -- packet["_unknown1"]=obj["_unknown1"]
        -- packet["Target Index"]=obj["Target Index"]
        -- packet["Automated Message"]=true
        -- packet["_unknown2"]=0
        -- packet["Zone"]=zone
        -- packet["Menu ID"]=menuid
        -- packets.inject(packet)
        
        -- local packet = packets.new('outgoing', 0x05B)
        -- packet["Target"] = obj['Target']
        -- packet["Option Index"]=0
        -- packet["_unknown1"]=16384
        -- packet["Target Index"]=obj["Target Index"]
        -- packet["Automated Message"]=false
        -- packet["_unknown2"]=0
        -- packet["Zone"]=zone
        -- packet["Menu ID"]=menuid
        -- packets.inject(packet)

        -- print('id = %s (%s)':format(tostring(id), type(id)))
        -- print('data = %s':format(type(data)))

        if type(id) == 'number' and type(data) == 'table' then
            local packet = packets.new('outgoing', id, data)

            if packet and not packet._error then
                -- for key, value in pairs(data) do
                --     packet[key] = value
                --     --print('[%s] = [%s] (%s)':format(key, value, type(value)))
                -- end

                -- writeJsonToFile('/data/outgoing/%d/%d-packet.json':format(id, os.clock()), packet)
                -- context.wait(1)

                packets.inject(packet)

                return true
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Cancells suppression of offensive magic spells via canUseSpell (and canUse)
    context.resumeOffensiveMagic = function()
        if context and context.vars then
            if type(context.vars.__suppress_offensive_magic) == 'number' then
                context.vars.__suppress_offensive_magic = context.vars.__suppress_offensive_magic - 1
            end

            if (tonumber(context.vars.__suppress_offensive_magic) or 0) < 1 then
                context.vars.__suppress_offensive_magic = false
            end
        end

        return true
    end

    --------------------------------------------------------------------------------------
    -- Suppresses weapon skills via canUseWeaponSkill
    context.suppressWeaponSkills = function()
        if context and context.vars then
            if type(context.vars.__suppress_weapon_skills) == 'number' then
                context.vars.__suppress_weapon_skills = context.vars.__suppress_weapon_skills + 1
            else
                context.vars.__suppress_weapon_skills = 1
            end
        end

        return true
    end

    --------------------------------------------------------------------------------------
    -- Releases one weapon-skill suppression via canUseWeaponSkill
    context.resumeWeaponSkills = function()
        if context and context.vars then
            if type(context.vars.__suppress_weapon_skills) == 'number' then
                context.vars.__suppress_weapon_skills = context.vars.__suppress_weapon_skills - 1
            end

            if (tonumber(context.vars.__suppress_weapon_skills) or 0) < 1 then
                context.vars.__suppress_weapon_skills = false
            end
        end

        return true
    end

    context.enemyActionInProgress = function(target)
        return actionStateManager:isEnemyActionInProgress(target or context.bt)
    end

    --------------------------------------------------------------------------------------
    -- Trigger if our enemy is in the process of casting a spell
    context.enemyCastingSpell = function (...)
        if context.bt then
            local spells = varargs({...})
            local info = actionStateManager:getOthersSpellInfo(context.bt)
            if info then
                -- We'll match if either no filters were provided, or if the current spell is in the filter list
                if 
                    resourceNameAliases.matchesAny(info.spell, spells)
                then
                    context.enemy_spell = info.spell

                    if info.targetId == context.bt.id then
                        context.enemy_spell_target = context.bt
                    elseif context.party1_by_id[info.targetId] then
                        context.enemy_spell_target = context.party1_by_id[info.targetId]
                    else
                        context.enemy_spell_target = windower.ffxi.get_mob_by_id(info.targetId)
                    end

                    return info.spell
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Trigger if our enemy is in the process of using a TP move. The ability WILL be
    -- cleared in windowed, so it will be detectable on certain subsequent calls.
    context.enemyUsingAbility = function (...)
        if context.bt then
            local skills = varargs({...})

            -- We do NOT want to use Windowed mode (second param) for any "using" function; the "using"
            -- functions are looking for things that are happening right now, and Windowed mode
            -- is all about detecting when something happened recently (even if it's already done).
            local info = actionStateManager:getMobAbilityInfo(context.bt, false)
            if info then
                -- We'll match if either no filters were provided, or if the current ability is in the filter list
                if 
                    resourceNameAliases.matchesAny(info.ability, skills)
                then
                    -- Clear the mob ability. It will still be available for what we're calling 'windowed' detection via
                    -- context.enemyUsedAbility. That is, the ability will be detectable for a certain window of time.
                    actionStateManager:clearMobAbility(context.bt)

                    context.enemy_ability = info.ability
                    return info.ability
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Trigger if our enemy is in the process of using a TP move. The ability will NOT be
    -- cleared, so it will be detectable on subsequent calls.
    context.enemyUsingAbilityNC = function (...)
        if context.bt then
            local skills = varargs({...})

            -- We do NOT want to use Windowed mode (second param) for any "using" function; the "using"
            -- functions are looking for things that are happening right now, and Windowed mode
            -- is all about detecting when something happened recently (even if it's already done).
            local info = actionStateManager:getMobAbilityInfo(context.bt, false)
            if info then
                -- We'll match if either no filters were provided, or if the current ability is in the filter list
                if 
                    resourceNameAliases.matchesAny(info.ability, skills)
                then
                    -- We do NOT clear the ability at all here. It will still be available for subsequent
                    -- calls, until the ability ends. A call to enemyUsingAbility(enemy_ability) from
                    -- a gambit can force the actual clear to happen.

                    context.enemy_ability = info.ability
                    return info.ability
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Trigger if our enemy used a TP move recently. The ability will be cleared, so
    -- it will NOT be detectable on subsequent calls.
    context.enemyUsedAbility = function (...)
        if context.bt then
            local skills = varargs({...})
            local info = actionStateManager:getMobAbilityInfo(context.bt, true)
            if info then
                -- We'll match if either no filters were provided, or if the current  ability is in the filter list
                if 
                    resourceNameAliases.matchesAny(info.ability, skills)
                then
                    -- Clear the mob ability for good. When the second argument is true, it will no longer be tracked.
                    actionStateManager:clearMobAbility(context.bt, true)

                    context.enemy_ability = info.ability
                    return info.ability
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Trigger if our enemy used a TP move recently. The ability will NOT be cleared, so
    -- it will be detectable on subsequent calls.
    context.enemyUsedAbilityNC = function (...)
        if context.bt then
            local skills = varargs({...})
            local info = actionStateManager:getMobAbilityInfo(context.bt, true)
            if info then
                -- We'll match if either no filters were provided, or if the current  ability is in the filter list
                if 
                    resourceNameAliases.matchesAny(info.ability, skills)
                then
                    -- Clear the mob ability for good. When the second argument is false, it will continue to be tracked.
                    actionStateManager:clearMobAbility(context.bt, false)

                    context.enemy_ability = info.ability
                    return info.ability
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Trigger if a party member is using a weapon skill or TP move
    context.partyUsingWeaponSkill = function (...)
        if context.bt then
            local skills = varargs({...})
            local party_weapon_skill = context.party_weapon_skill
            
            if 
                party_weapon_skill and
                party_weapon_skill.mob and
                party_weapon_skill.mob.id == context.bt.id
            then
                -- We'll match if either no filters were provided, or if the requested weapon skill
                -- attributes are matched by the triggering weapon skill
                if 
                    skills[1] == nil or
                    arrayIndexOfStrI(skills, party_weapon_skill.name)
                then
                    return party_weapon_skill
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Similar to partyUsingWeaponSkill, but only triggers if a minimum amount
    -- of time has ellapsed since the weapon skill was used.
    context.partyUsingWeaponSkill2 = function(...)
        local result = context.partyUsingWeaponSkill(...)
        if result then
            local age = os.clock() - context.skillchain_trigger_time
            if
                (age >= settings.skillchainDelay - 1)
            then
                return result
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Trigger if a party member is using a weapon skill or TP move. The mapped
    -- variation uses a keyed table of strings rather than an array, to allow
    -- for faster lookup of large sets of weapon skills. The map *must* be 
    -- built of lower-case names. This is mainly for internal use.
    context.partyUsingWeaponSkillMapped = function(map)
        if map and context.bt then
            local party_weapon_skill = context.party_weapon_skill

            if 
                party_weapon_skill and
                party_weapon_skill.mob and
                party_weapon_skill.mob.id == context.bt.id
            then
                if map[string.lower(party_weapon_skill.name)] or map['*'] then
                    return party_weapon_skill
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Trigger if a party member is using a weapon skill or TP move. The mapped
    -- variation uses a keyed table of strings rather than an array, to allow
    -- for faster lookup of large sets of weapon skills. The map *must* be 
    -- built of lower-case names. This is mainly for internal use.
    --
    -- Similar to partyUsingWeaponSkillMapped, but only triggers if a minimum amount
    -- of time has ellapsed since the weapon skill was used.
    context.partyUsingWeaponSkillMapped2 = function(map)
        local result = context.partyUsingWeaponSkillMapped(map)
        if result then
            local age = os.clock() - context.skillchain_trigger_time
            if
                (age >= settings.skillchainDelay - 1)
            then
                return result
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Wait the appropriate amount of time to close a skillchain. Returns
    context.waitSkillchain = function(seconds)
        if
            context.partyUsingWeaponSkill() and
            context.skillchain_trigger_time > 0
        then
            seconds = math.max(
                tonumber(seconds) or tonumber(settings.skillchainDelay) or SKILLCHAIN_DELAY,
                0)

             -- If there's no skillchain active, we don't need to space things out too far
             if not context.skillchain then
                --writeVerbose('shrinking sc time now with seconds=%.1f, age=%.1f':format(seconds, os.clock() - context.skillchain_trigger_time))
                seconds = math.min(seconds, SKILLCHAIN_START_DELAY)
            end

            -- Calculate the age of our weapon skill, and the corresponding sleep time needed
            -- to ensure we have a chance at creating a skillchain effect. Note that we will
            -- subtract a small amount of time to account for the general execution delay, 
            -- since timing needs to be very precise here.
            local age = os.clock() - context.skillchain_trigger_time
            local sleepTime = math.max(seconds - age, 0)

            writeVerbose('Delaying %s for skillchaining...':format(
                pluralize('%.1f':format(sleepTime), 'second', 'seconds', Colors.verbose)
            ))

            -- If we need to delay for our skillchain, do that now
            if sleepTime > 0 then                
                context.wait(sleepTime)
                return sleepTime
            end

            -- We'll return 0 here, since that will distinguish between having no need to wait, and
            -- the other condition in which there was no weapon skill trigger present at all (nil).
            return 0
        end
    end
    context.waitSC = context.waitSkillchain

    -- Keep the action scheduler available while a recent party WS is too fresh.
    context.weaponSkillSpacingReady = function(seconds)
        seconds = tonumber(seconds) or 0
        if seconds <= 0 then return true end
        local weaponSkill = actionStateManager:getPartyWeaponSkillInfo(context.bt)
        return not weaponSkill or os.clock() - weaponSkill.time >= seconds
    end

    --------------------------------------------------------------------------------------
    -- Similar to waitSkillchain above, except it waits for a shorter time period to
    -- allow for use of an ability (SA, TA, flourishes, etc)
    context.waitSkillchainWithAbility = function(abilityCount)
        if context.ability_recast and context.ability_recast <= 0 then

            local scd = tonumber(settings.skillchainDelay) or SKILLCHAIN_DELAY
            local modifier = (tonumber(abilityCount) or 1) + 0.5

            scd = math.max(scd - modifier, 0)
            context.waitSkillchain(scd)

            return true
        else
            context.waitSkillchain()
        end
    end
    context.waitSCWithAbility = context.waitSkillchainWithAbility

    --------------------------------------------------------------------------------------
    -- Determine if a skillchain can be opened without interfering with an
    -- existing weapon skill already in use.
    context.canOpenSkillchain = function()
        local party_weapon_skill = context.party_weapon_skill
        if
            party_weapon_skill == nil or
            party_weapon_skill.time == 0
            or (os.clock() - party_weapon_skill.time) > MAX_WEAPON_SKILL_TIME
        then
            return true
        end
    end
    context.canOpenSC = context.canOpenSkillchain

    --------------------------------------------------------------------------------------
    -- Close a skill chain with the specified weapon skill
    context.closeSkillchain = function (...)
        local weaponSkill = varargs({...})
        if #weaponSkill == 0 then weaponSkill = context.weapon_skill and context.weapon_skill.name end

        if context.canUseWeaponSkill(weaponSkill) then

            writeVerbose('Attempting to close skillchain with: %s':format(
                text_weapon_skill(context.weapon_skill.name, Colors.verbose)
            ))

            -- Space it out in time
            context.waitSkillchain()

            -- Use the weapon skill
            context.useWeaponSkill()

            return true
        end
    end
    context.closeSC = context.closeSkillchain

    --------------------------------------------------------------------------------------
    --
    context.walk = function (direction, time)
        if direction == nil then
            return
        end

        -- If a time is specified, it must be a number
        if time ~= nil then
            time = tonumber(time)
            if time == nil then
                return
            end
        else
            time = 0
        end

        local walkCommand = makeSelfCommand(string.format('walk -direction "%s" -t %d',
            direction,
            time
        ))

        sendActionCommand(walkCommand)
    end

    --------------------------------------------------------------------------------------
    -- Determine if you have a ranged weapon and ammo equipped
    context.canShoot = function()
        return context.target_acquired and context.canRangedAttack() or false
    end

    --------------------------------------------------------------------------------------
    -- 
    context.shoot = function (duration)
        if context.target_acquired then
            return sendRangedAttackCommand(context.t, context, duration or 1.0)
        end
    end
    context.throw = context.shoot
    context.ra = context.shoot
    context.RA = context.shoot

    local function rangedTargetId(target)
        if type(target)=='table' then
            target=target.id or (type(target.mob)=='table' and target.mob.id)
        end
        if type(target)~='number' or target<=0 or target~=math.floor(target) or target==math.huge then
            return nil
        end
        return target
    end

    context.canShootAt = function(target)
        local id = rangedTargetId(target)
        if not id or actionStateManager:isActing() then return false end
        local mob = windower.ffxi.get_mob_by_id(id)
        return mob ~= nil and mob.valid_target == true and (mob.hpp or 0) > 0
            and type(mob.distance) == 'number' and mob.distance <= 25 * 25
            and context.canRangedAttack() or false
    end

    context.shootAt = function(target, duration)
        local id = rangedTargetId(target)
        if not id then return false end
        return sendTargetedRangedAttack(id,context,duration)
    end

    --------------------------------------------------------------------------------------
    --
    context.hasTarget = function ()
        return (context.t and context.t.mob) ~= nil
    end

    --------------------------------------------------------------------------------------
    -- Refreshes the context version of the specified mob
    context.syncMob = function (mob, wait)
        local symbol = type(mob) == 'table' and mob.symbol or tostring(mob)
        if symbol then
            local context_mob = context[symbol]
            if context_mob and context_mob.symbol and context_mob.id and context_mob.index then
                wait = math.max(tonumber(wait) or 0, 0)
                if wait > 0 then
                    context.wait(wait)
                end

                local mob = windower.ffxi.get_mob_by_id(context_mob.id)
                if mob and mob.valid_target then
                    context_mob.mob = mob
                    initContextTargetSymbol(context, context_mob)

                    if context_mob.symbol2 then
                        context[context_mob.symbol2] = context_mob
                    end

                    return context_mob
                end
            end
        end
    end


    --------------------------------------------------------------------------------------
    -- Ensure that the current action does not execute again for at least
    -- the given number of seconds
    context.postpone = function(s)
        if type(s) == 'number' and context.action then
            if s > 0 then
                if settings.verbosity >= VERBOSITY_DEBUG then
                    writeDebug('Postponing next action execution by %s':format(
                        text_number('%.1fs':format(s), Colors.debug)
                    ))
                end
                context.action.availableAt = math.max(context.action.availableAt, os.clock() + s)
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Schedule the current action to execute in the given number of seconds. This
    -- differs from postpone in that it sets the next execution time to the specified
    -- time in the future, rather than taking the later of the current time or the
    -- existing scheduled time. It could cause the actin to be executed earlier than
    -- what would have been the case previously.
    context.schedule = function(s)
        if context.action then
            if type(s) == 'number' then
                if s > 0 then
                    if settings.verbosity >= VERBOSITY_DEBUG then
                        writeDebug('Rescheduling next action execution in %s':format(
                            text_number('%.1fs':format(s), Colors.debug)
                        ))
                    end
                    context.action.availableAt = os.clock() + s
                end
            end

            return context.action.availableAt
        end

        return 0
    end

    --------------------------------------------------------------------------------------
    -- Stay in the idle state for the given number of seconds
    context.idle = function (s, actionMessage)
        local s = math.max(tonumber(s) or 0, 2)
        
        -- Set the wake time to the new time, or the current wake time -- whichever is later
        actionStateManager.idleWakeTime = math.max(os.clock() + s, actionStateManager.idleWakeTime)

        -- Don't let this action trigger again until we either wake up, or the time where
        -- the action was going to trigger anway -- whichever is later.
        if context.action then
            -- context.action.availableAt = math.max(
            --     actionStateManager.idleWakeTime,
            --     context.action.availableAt or 0
            -- ) - 1

            if context.actionType ~= 'idle' then
                -- Technically, being called from a non-idle state is kind of a no-op. But...
                context.action.availableAt = math.max(
                    actionStateManager.idleWakeTime,
                    context.action.availableAt or 0
                ) - 1
            else            
                -- Wake up 1 second before the idle wake time so we can re-evaluate
                context.action.availableAt = actionStateManager.idleWakeTime - 1
            end
        end

        local message = 'Idling for ' .. pluralize(s, 'second', 'seconds')
        if actionMessage then
            message = message .. ': ' .. actionMessage
        end

        writeMessage(message)
    end

    --------------------------------------------------------------------------------------
    -- Wake from idle
    context.wake = function ()
        if actionStateManager:isIdleSnoozing() then
            actionStateManager.idleWakeTime = 0
        end
    end

    --------------------------------------------------------------------------------------
    -- Check if idle
    context.isIdling = function ()
        return actionStateManager:isIdleSnoozing()
    end

    --------------------------------------------------------------------------------------
    -- Check if resting
    context.isResting = function ()
        return context.player.status == STATUS_RESTING
    end

    --------------------------------------------------------------------------------------
    -- Take a knee if not already doing so
    context.rest = function ()
        if not context.isResting() then
            sendActionCommand('input /heal', context, 1)
        end
    end

    --------------------------------------------------------------------------------------
    -- Rise from rest if not already doing so
    context.cancelRest = function ()
        if context.isResting() then
            sendActionCommand('input /heal', context, 1)
        end
    end
    context.stopResting = context.cancelRest

    --------------------------------------------------------------------------------------
    -- Count the number of arguments
    context.count = function (...)
        local args = varargs({...})
        if args and args[1] then
            return #args
        end

        return 0
    end

    --------------------------------------------------------------------------------------
    -- Splits an amount of times in seconds by the given number of segments. Essentially
    -- returns (seconds / segments), or 0 if either argument is 0 or invalid. Think of
    -- this as a safe, positive number division operation.
    context.split_time = function (seconds, segments)
        if 
            type(seconds) == 'number' and
            type(segments) == 'number' and
            seconds > 0 and
            segments > 0
        then
            return seconds / segments
        end

        return 0
    end

    --------------------------------------------------------------------------------------
    -- If dead, return to your homepoint
    context.deathWarp = function ()
        if context.player.vitals.hpp > 0 then
            return
        end

        writeMessage(text_red('Alert: Initiating the sequence to send you back to your homepoint on death.'))

        -- Give us a bit of time here
        coroutine.sleep(5)

        -- TODO: See if this reraise handling actually works
        local reraise = hasBuff(context.player, 'Reraise')
        if reraise then
            windower.ffxi.cancel_buff(reraise.id)
            coroutine.sleep(1)
        end

        local commands = {
            'setkey enter down',    
            'wait 0.1',
            'setkey enter up',
            'wait 2',               -- At this point: We've clicked the "Go back to Home Point" button with the countdown
            'setkey left down',
            'wait 0.1',
            'setkey left up',
            'wait 2',               -- At this point, we've selected [Yes] from the [Yes] [No] "Return to home point?" confirmation prompt.
            'setkey enter down',
            'wait 0.1',
            'setkey enter up'       -- At this pint, we've clicked the [Yes] button from the above confirmation prompt. We should be returning to point point.
        }

        local command = table.concat(commands, ';')
        sendActionCommand(command, context, 10)
    end

    --------------------------------------------------------------------------------------
    -- Determine if we're already at the merit point cap
    context.hasCappedMerits = function()
        local mpi = actionStateManager:getMeritPointInfo()
        if 
            mpi and
            type(mpi.current) == 'number' and
            mpi.current == mpi.max
        then
            return true
        end
    end

    --------------------------------------------------------------------------------------
    -- Performs a "touch" on a mob, which is to target it and hit enter
    context.touch = function(identifier, max_distance)
        local mob = identifier

        if type(identifier) == 'number' then
            mob = {}
            mob.id = identifier
        elseif type(identifier) == 'string' then
            mob = context.findByName(identifier)
        end

        if type(mob) == 'table' then
            mob = windower.ffxi.get_mob_by_id(mob.id)
        end

        if type(mob) == 'table' then
            max_distance = math.max(tonumber(max_distance) or 6, 0)
            if mob.distance < (max_distance * max_distance) and mob.valid_target then
                if
                    mob.spawn_type == 2 or mob.spawn_type == SPAWN_TYPE_DOOR or not mob.spawn_type
                then
                    coroutine.sleep(0.5 + (math.random() * 1.5))
                    for i = 1, 2 do
                        local packet = packets.new('outgoing', 0x01A, {
                            ["Target"] = mob.id,
                            ["Target Index"] = mob.index,
                            ["Category"] = 0,
                            ["Param"] = 0,
                            ["_unknown1"] = 0
                        })
                        local packet_sent = os.clock()

                        packets.inject(packet)                        
                        coroutine.sleep(1.5)

                        -- Break if we've detected a recent activation event
                        if globals.latest_npc_activation >= packet_sent then
                            break
                        end

                        -- Break if we've entered the cutscene/event status
                        local player = windower.ffxi.get_player()
                        if player.status == STATUS_EVENT then
                            break
                        end
                    end
                else
                    local player = windower.ffxi.get_player()

                    local lt = lockTarget(player, mob)
                    local t = windower.ffxi.get_mob_by_target('t')
                    if t == nil or t.id ~= mob.id then
                        coroutine.sleep(0.1)
                        lt = lockTarget(player, mob)
                        t = windower.ffxi.get_mob_by_target('t')
                        if t == nil or t.id ~= mob.id then
                            t = nil
                        end
                    end

                    if t ~= nil then
                        coroutine.sleep(1)

                        -- Activate the target
                        context.keyTap('enter', 0.5)
                    else
                        writeMessage(text_red('Warning: Targeting failed!'))
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Activate a mob (typically an npc) to initiate action
    context.activate = function(identifier, category, param)
        local mob = identifier

        if type(identifier) == 'number' then
            mob = {}
            mob.id = identifier
        elseif type(identifier) == 'string' then
            mob = context.findByName(identifier)
        end

        if type(mob) == 'table' then
            mob = windower.ffxi.get_mob_by_id(mob.id)
        end

        if mob and mob.valid_target and mob.distance <= (5*5) then
            local packet = packets.new('outgoing', 0x01A, {
                ["Target"] = mob.id,
                ["Target Index"] = mob.index,
                ["Category"] = type(category) == 'number' and category or 0,
                ["Param"] = type(param) == 'number' and param or 0,
                ["_unknown1"] = 0
            })
            packets.inject(packet)
            coroutine.sleep(2.0)

            return true
        end
    end

    --------------------------------------------------------------------------------------
    -- Performs a "tap" on a mob, which is to target it and hit enter and escape
    context.tap = function(identifier, max_distance)
        local mob = identifier

        if type(identifier) == 'number' then
            mob = {}
            mob.id = identifier
        elseif type(identifier) == 'string' then
            mob = context.findByName(identifier)
        end

        if type(mob) == 'table' then
            mob = windower.ffxi.get_mob_by_id(mob.id)
        end

        if mob then
            max_distance = math.max(tonumber(max_distance) or 6, 0)
            if mob.distance < (max_distance * max_distance) then
                if
                    mob.spawn_type == 2 or mob.spawn_type == SPAWN_TYPE_DOOR or not mob.spawn_type
                then
                    coroutine.sleep(0.5 + (math.random() * 1.5))
                    for i = 1, 2 do
                        local packet = packets.new('outgoing', 0x01A, {
                            ["Target"] = mob.id,
                            ["Target Index"] = mob.index,
                            ["Category"] = 0,
                            ["Param"] = 0,
                            ["_unknown1"] = 0
                        })
                        local packet_sent = os.clock()

                        packets.inject(packet)                        
                        coroutine.sleep(1.5)

                        -- Break if we've detected a recent activation event
                        if globals.latest_npc_activation >= packet_sent then
                            break
                        end

                        -- Break if we've entered the cutscene/event status
                        local player = windower.ffxi.get_player()
                        if player.status == STATUS_EVENT then
                            break
                        end
                    end

                    coroutine.sleep(1)

                    -- We'll double-escape: Once to exit dialog (if any), and again to clear the target.
                    context.keyTap('escape', 0.5)
                    context.keyTap('escape', 0.5)
                else
                    local player = windower.ffxi.get_player()
                    if lockTarget(player, mob) then
                        coroutine.sleep(1)
                        
                        -- Activate the target
                        context.keyTap('enter', 0.5)
                        
                        -- We'll double-escape: Once to exit dialog (if any), and again to clear the target.
                        context.keyTap('escape', 0.5)
                        context.keyTap('escape', 0.5)
                    else
                        writeMessage(text_red('Warning: Targeting failed!'))
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Gets a mob by its target name. Uses 't' by default, but can be overridden.
    context.getMobByTarget = function(target)
        context.mob_by_target = nil
        
        target = tostring(target) or 't'
        local mob = windower.ffxi.get_mob_by_target(target)
        if mob and mob.valid_target then
            mob.distance = math.sqrt(mob.distance)
            
            mob.buffs = actionStateManager:getBuffsForEntity(mob,context.player)
            if isMobPlayer(mob) then
                mob.symbol  = mob.name
                mob.symbol2 = target
            else
                mob.symbol  = target
            end

            context.mob_by_target = mob

            return mob
        end
    end

    --------------------------------------------------------------------------------------
    -- Try to set the target cursor to the specified mob
    context.setTargetCursor = function(mob, allow_retarget)
        local id = type(mob) == 'table' and mob.id or mob
        if type(id) == 'number' then
            mob = windower.ffxi.get_mob_by_id(id)
            if mob and mob.valid_target then
                if allow_retarget or (context.me and context.me.target_index ~= mob.index) then
                    local result = lockTarget(context.player, mob, true, false)
                    local t = windower.ffxi.get_mob_by_target('t')

                    if t and t.id == id then
                        -- Update the target cursor
                        context.cursor = { symbol = 't', mob = t }
                        if context.cursor.mob then
                            initContextTargetSymbol(context, context.cursor)
                        else
                            context.cursor = nil
                        end

                        return result
                    end
                end
            end
        end
    end

    --------------------------------------------------------------------------------------
    -- Find the party member with the lowest value for the given field,
    -- provided that the value is less than the given minimum.
    context.partyByMinField = function(field, min)
        context.member_count = 0
        context.member = nil

        if type(field) ~= 'string' then
            return
        end

        local count = 0
        local result = nil
        min = tonumber(min) or math.huge

        for i = 0, 5 do
            local member = context['p' .. i]
            if member and member.valid_target and not member.is_dead and member.distance and member.distance <= 20 then
                local value = member[field]
                if type(value) == 'number' then
                    if value <= min then
                        count = count + 1
                        if result == nil or value < result[field] then
                            result = member
                        end
                    end
                end
            end
        end

        context.member = result
        context.member_count = count

        return result
    end

    --------------------------------------------------------------------------------------
    -- Find the party member with the highest value for the given field,
    -- provided that the value is less than the given maximum.
    context.partyByMaxField = function(field, max)
        context.member_count = 0
        context.member = nil
        
        if type(field) ~= 'string' then
            return
        end

        local count = 0
        local result = nil
        max = tonumber(max) or -math.huge

        for i = 0, 5 do
            local member = context['p' .. i]
            if not member then
                -- The first party slot that's empty means we've maxed out on the party
                break
            end

            local value = member[field]
            if type(value) == 'number' then
                if value >= max then
                    if result == nil or value > result[field] then
                        count = count + 1
                        result = member
                    end
                end
            end
        end

        context.member = result
        context.member_count = count

        return result
    end

    --------------------------------------------------------------------------------------
    -- Execute a script as one chunk with shared locals.
    context.executeLua = function(code, ...)
        return executionFactory.executeLua(code, context, ...)
    end

    -- Array entries are independent expressions. Return the last expression's results.
    context.execute = function(code, ...)
        if type(code) == 'number' or type(code) == 'boolean' then
            code = tostring(code)
        end
        if type(code) == 'string' or type(code) == 'table' then
            return executionFactory.execute(code, context, ...)
        end
    end

    -- Replace status tracking for this session without saving panel preferences.
    -- Passing nil restores the currently selected configured set.
    context.setPanelTracking = function(entries, append)
        assert(globals.status_panel, 'Status panel is not available')
        return globals.status_panel:setTemporaryTracking(entries, append)
    end

    -- A role default yields to explicit tracking, regardless of import order.
    context.setPanelTrackingDefault = function(name)
        local panel = assert(globals.status_panel, 'Status panel is not available')
        if panel.trackingOverride ~= nil then return false end
        return panel:setTemporaryTracking({{references=name}})
    end

    -- Add or remove named rows without replacing the configured or temporary
    -- tracking set. Content integrations use this for zone-scoped supplements.
    context.setPanelTrackingSupplement = function(name, enabled, settings)
        assert(globals.status_panel, 'Status panel is not available')
        return globals.status_panel:setTrackingSupplement(name, enabled, settings)
    end

    -- Attach a temporary directional waypoint beside the status panel. Passing
    -- nil restores the waypoint from saved panel configuration, if any.
    context.setPanelWaypoint = function(waypoint)
        assert(globals.status_panel, 'Status panel is not available')
        return globals.status_panel:setWaypoint(waypoint)
    end

    -- Unlike execute, condition arrays short-circuit and combine results with AND.
    local function evaluateAllIn(environment, conditions, ...)
        local function evaluate(condition, ...)
            local kind = type(condition)
            if kind == 'nil' then return false end
            if kind == 'boolean' then return condition end
            if kind == 'number' then return true end -- Lua numbers, including zero, are truthy.
            if kind ~= 'string' then error('evaluateAll expects expressions or scalar conditions', 2) end
            return not not executionFactory.execute(condition, environment, ...)
        end
        if type(conditions) ~= 'table' then return evaluate(conditions, ...) end
        local count = 0
        for key in pairs(conditions) do
            if type(key) ~= 'number' or key % 1 ~= 0 or key < 1 or key > #conditions then
                error('evaluateAll expects a contiguous array of conditions', 2)
            end
            count = count + 1
        end
        if count ~= #conditions then error('evaluateAll expects a contiguous array of conditions', 2) end
        if count == 0 then return false end
        for _, condition in ipairs(conditions) do
            if not evaluate(condition, ...) then return false end
        end
        return true
    end
    context.evaluateAll = function(conditions, ...)
        return evaluateAllIn(context, conditions, ...)
    end

    --------------------------------------------------------------------------------------
    -- Missing optional conditions impose no restriction.
    context.evaluateAllConditions = function(conditions, ...)
        if conditions == nil then return true end
        if type(conditions) == 'table' and next(conditions) == nil then return true end
        return context.evaluateAll(conditions, ...)
    end

    context._evaluateWaypointWhen = function(conditions)
        if type(conditions)=='string' and not conditions:match('%S') then return true end
        local info=windower.ffxi.get_info()
        local time=info and info.time
        local gameTime=setmetatable({}, {__index=context.game_time})
        local environment=setmetatable({game_time=gameTime,is_day=false,is_night=false}, {__index=context})
        if type(time)=='number' then
            gameTime.hour=math.floor(time/60)
            gameTime.minute=time%60
            environment.is_day=gameTime.hour>=6 and gameTime.hour<18
            environment.is_night=not environment.is_day
        end
        return evaluateAllIn(environment,conditions)
    end

    --------------------------------------------------------------------------------------
    -- "Static" context properties
    context.constants = context_constants
    context.const = context.constants

    -- Expose some timing related values
    context.state_time  = actionStateManager:elapsedTimeInType(actionType)
    context.mob_time    = globals.target:runtime()
    if context.bt then
        context.bt.mob_time = context.mob_time
    end

    --------------------------------------------------------------------------------------
    -- "Static" context functions
    context.any = context_any
    context.min = context_min
    context.max = context_max
    context.iif = context_iif
    context.bool = context_boolean
    context.number = context_number
    context.string = context_string
    context.format = string.format
    context.unixTime = os.time
    context.caseInsensitiveKeys = variableValues.caseInsensitiveKeys
    context.resourceAliasKeys = resourceNameAliases.keys
    context.recastTime = context_recastTime
    context.recastReady = context_recastReady
    context.noop = context_noop
    context.rand = context_rand
    context.abs = context_abs
    context.randomize = context_randomize
    context.sendCommand = context_send_command
    local function sendTo(domain, command, targets, conditions)
        local predicate
        if conditions ~= nil then
            assert(type(conditions)=='string' or type(conditions)=='table','Expected a send filter expression or array')
            predicate=function(recipient)
                return evaluateAllIn(setmetatable({recipient=recipient},{__index=context}),conditions)
            end
        end
        return contextSend.send(windower,domain,command,targets,context.findPrimaryTank,predicate,context)
    end
    context.send = function(command, targets, conditions) return sendTo('all',command,targets,conditions) end
    context.sendParty = function(command, targets, conditions) return sendTo('party',command,targets,conditions) end
    context.sendZone = function(command, targets, conditions) return sendTo('zone',command,targets,conditions) end
    context.sendCommands = context_send_commands
    -- Dispatch literal Windower strings separately; never evaluate or format them.
    context.sendWindowerCommands = function(commands)
        if type(commands)=='string' then commands={commands} end
        assert(type(commands)=='table','sendWindowerCommands requires a string or array of strings')
        for index,command in pairs(commands) do
            assert(type(index)=='number' and index>=1 and index%1==0 and index<=#commands
                and type(command)=='string','sendWindowerCommands requires a dense array of strings')
        end
        local count=0
        for _,command in ipairs(commands) do
            if command:match('%S') then
                windower.send_command(command)
                count=count+1
            end
        end
        return count>0 and count or nil
    end
    context.sendText = context_send_text
    context.keyTap = context_key_tap
    context.isApex = context_is_apex
    context.isLocus = context_is_locus
    context.isApexTier = context_is_apex_tier
    context.isArray = context_is_array
    context.arrayLength = context_array_length
    context.arrayCount = context.arrayLength
    context.arrayMerge = context_array_merge
    context.arrayInherit = context_array_inherit
    context.tableMerge = context_table_merge
    context.tableInherit = context_table_inherit
    context.arrayContains = context_array_contains
    context.tableContains = context_table_contains
    context.arrayAppend = context_array_append
    context.arrayAll = context_array_contains_all
    context.tableAll = context_table_contains_all
    context.arrayFirstMissing = context_array_first_missing
    context.arrayFirstContained = context_array_first_contained
    context.type = type
    context.tostring = tostring
    context.ipairs = ipairs
    context.pairs = pairs
    context.isBoolean = function(val) return type(val) == 'boolean' end
    context.isNumber = function(val) return type(val) == 'number' end
    context.isString = function(val) return type(val) == 'string' end    
    context.isTable = function(val) return type(val) == 'table' end
    context.hasAllFieldNames = context_table_has_all_field_names
    context.inRange = context_in_range
    context.wait = context_wait
    attachVariableHelpers(context)

    context.smallnum = compress_number
    context.fnum = format_number

    context._tsmallnum  = function(text) return text_number(compress_number(text), Colors.cornsilk) end
    context._tfnum      = function(text) return text_number(format_number(text), Colors.cornsilk) end
    context._tnum       = function(text) return text_number(text, Colors.cornsilk) end
    context._tred       = function(text) return colorize(Colors.red, text, Colors.cornsilk) end
    context._tgreen     = function(text) return colorize(Colors.green, text, Colors.cornsilk) end
    context._tblue      = function(text) return colorize(Colors.blue, text, Colors.cornsilk) end
    context._tgray      = function(text) return colorize(Colors.gray, text, Colors.cornsilk) end
    context._tgold      = function(text) return colorize(Colors.gold, text, Colors.cornsilk) end
    context._tmagenta   = function(text) return colorize(Colors.magenta, text, Colors.cornsilk) end
    context._tdefault   = function(text) return colorize(Colors.cornsilk, text, Colors.cornsilk) end

    -- Final setup
    setEnumerators(context, findMobMatching)
    require('./lib/luopan').attach(context)
    require('./lib/bard-context').attach(context)
    require('./lib/runes').attach(context)
    require('./lib/storms').attach(context)
    require('./lib/helix-burst').attach(context,actionStateManager)
    if globals.blue_magic then context.blueMagic=globals.blue_magic.helpers end

    return context
end

local dumped = false

return {
    -- Manual executions own their context/action and never replace the latest context.
    createTemporary = function(name, variableState)
        if not settings or not windower.ffxi.get_player() or
            not windower.ffxi.get_mob_by_target('me') then return nil end
        local target = globals.target and globals.target:mob()
        -- Events/manual evaluations also run without an automation-selected
        -- target. Use the actual battle target in that case, not the cursor.
        if not target then
            local battleTarget = windower.ffxi.get_mob_by_target('bt')
            if battleTarget and battleTarget.spawn_type == SPAWN_TYPE_MOB then
                target = battleTarget
            end
        end
        local context = makeActionContext('function', os.clock(), target, 0, -1, windower.ffxi.get_party(), variableState)
        context.action = {
            name=name or 'manual execution', importedFrom='manual command',
            enumerators={}, scopes={execution={}, iteration={}}, results={},
            availableAt=0, frequency=0, miss_frequency=0, delay=0,
        }
        context.results = {}
        context.params = {}
        return context
    end,
    create = function(actionType, time, target, mobEngagedTime, battleScope, party)
        local context = makeActionContext(actionType, time, target, mobEngagedTime, battleScope, party)
        require('./lib/frontline-anchor').capture(context)

        -- if not dumped then
        --     context_dump(context)
        --     dumped = true
        -- end

        -- Store the most recently created context
        actionStateManager:setContext(context)

        return context
    end
}
