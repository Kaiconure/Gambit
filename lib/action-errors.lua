-- Failure state belongs to compiled actions only, never the saved JSON actions.
local guard = {}

local function report(message)
    -- Attempt both outputs independently, even if one logger fails.
    pcall(writeMessage, message)
    pcall(print, message)
end

local function appendLog(action, stage, expression, message, location, label)
    local player = windower.ffxi.get_player()
    local player = player and player.name or 'Unknown'
    local directory = windower.addon_path .. '.data/'
    if not windower.dir_exists(directory) then assert(windower.create_dir(directory)) end
    directory = directory .. 'action-errors/' .. player .. '/'
    if not windower.dir_exists(directory) then assert(windower.create_dir(directory)) end
    local path = directory .. player:gsub('[^%w_-]', '_') .. os.date('-%Y%m%d.log')
    local entry = string.format(
        '[%s] Player: %s\nAction: %s\nSource: %s\nStage: %s\nError: %s\nExpression:\n%s\n\n',
        os.date('%Y-%m-%d %H:%M:%S %z'), player, tostring(label), tostring(location),
        tostring(stage), tostring(message), tostring(expression))
    local file = assert(io.open(path, 'a'))
    -- Close even if writing fails; a logging failure must not escape the guard.
    local ok, result, err = pcall(file.write, file, entry)
    local closed, closeError = file:close()
    if not ok then error(result) end
    assert(result, err)
    assert(closed, closeError)
end

-- Record recoverable scheduler problems without disabling the action.
function guard.diagnostic(action, stage, message)
    local ok, err = pcall(appendLog, action, stage, action.when or '', message,
        action.importedFrom or action.id or '(main action file)', action.name or action._errorLabel or 'idle')
    if not ok then report('Could not write diagnostic: '..tostring(err)) end
end

function guard.fail(action, stage, expression, message, traceback)
    if action._runtimeError then return end
    action._runtimeError = {stage=stage, expression=expression, message=tostring(message),traceback=traceback}
    local location = action.importedFrom or action.id or '(main action file)'
    local label = action.name or action._errorLabel or '(unnamed action)'
    -- Reporting must not turn an already-contained action error into an addon error.
    report(string.format(
        'Action disabled: %s [%s], %s: %s | %s',
        tostring(label), tostring(location), stage, tostring(message), tostring(expression)))
    local detail=tostring(message)..(traceback and ('\n'..traceback) or '')
    local ok, err = pcall(appendLog, action, stage, expression, detail, location, label)
    if not ok then
        report('Could not write action error log: ' .. tostring(err))
    end
end

function guard.evaluate(action, context, fn, stage, expression)
    if action._runtimeError then return false end
    -- resume catches errors without placing a non-yieldable pcall around fn.
    -- Relay all yielded/resumed values, including nils, to the owning scheduler.
    local function pack(...)
        return {n=select('#', ...), ...}
    end
    local thread = coroutine.create(function()
        setfenv(fn, context)
        if action.waypointScope then
            require('./lib/target-selectors').bindWaypointScope(action.waypointScope)
        end
        return fn()
    end)
    local result = pack(coroutine.resume(thread))
    while result[1] and coroutine.status(thread) ~= 'dead' do
        -- One deadline covers every command in the hook. Bound long sleeps
        -- and stop before resuming any more work after the deadline.
        if action.hookDeadline and type(result[2])=='number' then
            result[2]=math.min(result[2],math.max(0,action.hookDeadline-os.clock()))
        end
        local args = pack(coroutine.yield(unpack(result, 2, result.n)))
        if action.hookDeadline and os.clock()>=action.hookDeadline then
            require('./lib/action-wait').cancelThread(thread)
            guard.fail(action,stage,expression,'Waypoint hook timed out')
            return false
        end
        result = pack(coroutine.resume(thread, unpack(args, 1, args.n)))
    end
    local ok, value = result[1], result[2]
    if not ok then
        local traceback=debug.traceback(thread,tostring(value))
        guard.fail(action, stage, expression, value,traceback)
        return false
    end
    return true, value
end

-- Evaluate outermost first, in the scope of each declaration. A pass owns
-- its cache, so neither false nor true survives into the next selection.
function guard.eligible(action,context,results)
    for i=1,action._gateCount or 0 do
        local condition=action._preconditions[i]
        local allowed=results and results[condition.key]
        if allowed==nil then
            local previous=context.action
            context.action=condition
            local ok,value=guard.evaluate(action,context,condition.fn,condition.stage,condition.expression)
            context.action=previous
            -- Audience gates share a state index. Each branch accepts its own
            -- subset, so cache the index before checking membership.
            if condition.audience then allowed=ok and value
            else allowed=ok and not not value end
            if results then results[condition.key]=allowed end
        end
        if condition.audience then allowed=condition.audience[allowed] end
        if not allowed then return false end
    end
    return true
end

function guard.when(action, context, checked)
    if not checked and not guard.eligible(action,context) then return false end
    local conditions=action._preconditions or {}
    for i=(action._gateCount or 0)+1,#conditions do
        local condition=conditions[i]
        local ok, value = guard.evaluate(action, context, condition.fn,
            condition.stage, condition.expression)
        if not ok or not value then return false end
    end
    local ok, value = guard.evaluate(action, context, action._whenFn, 'when', action.when)
    return ok and value, ok
end

function guard.selectBranch(action, context, checked)
    local value, evaluated = guard.when(action, context, checked)
    if value then return 'commands' end
    if evaluated and action._elseCommands and #action._elseCommands > 0 then return 'else' end
end

function guard.normalizeWhen(conditions)
    if type(conditions)~='table' then return conditions end
    local combined, pending = {}, {}
    for _, condition in ipairs(conditions) do
        if type(condition)=='string' and condition:match('%S') then
            condition=condition:match('^%s*(.-)%s*$')
            if condition:sub(-1)=='\\' then
                pending[#pending+1]=condition:sub(1,-2)
            else
                pending[#pending+1]=condition
                combined[#combined+1]='('..table.concat(pending,' ')..')'
                pending={}
            end
        end
    end
    if #pending>0 then combined[#combined+1]='('..table.concat(pending,' ')..')' end
    return table.concat(combined,' and ')
end

function guard.compileCommandList(action, values, branch, output)
    if values == nil then return true end
    if type(values) ~= 'table' then values = {values} end
    local indexes = {}
    for index in pairs(values) do
        if type(index) == 'number' then indexes[#indexes + 1] = index end
    end
    table.sort(indexes)
    local pending = ''
    for _, index in ipairs(indexes) do
        local expression = values[index]
        if type(expression) == 'string' and expression:match('%S') then
            expression = expression:match('^%s*(.-)%s*$')
            pending = pending .. expression
            if pending:sub(-1) == '\\' then
                pending = pending:sub(1, -2) .. ' '
            else
                local fn, message = loadstring('return ' .. pending)
                if not fn then
                    guard.fail(action, 'compile '..branch..'[' .. index .. ']', pending, message)
                    return false
                end
                output[#output + 1] = {command=pending, _commandFn=fn}
                pending = ''
            end
        elseif expression ~= nil and type(expression) ~= 'string' then
            guard.fail(action, 'compile '..branch..'[' .. index .. ']', expression, 'Expected command string')
            return false
        end
    end
    if pending ~= '' then
        guard.fail(action, 'compile '..branch, pending, 'Unfinished command continuation')
        return false
    end
    return true
end

function guard.compileBlock(action, values, branch, output)
    if type(values)=='table' and (values.command_lua~=nil or values.commands~=nil) then
        if values.command_lua~=nil then
            local stage=branch=='commands' and 'command_lua' or (branch..'.command_lua')
            local fn,message,source=require('./lib/command-lua').compile(values.command_lua,'='..stage)
            if not fn then
                guard.fail(action,'compile '..stage,source or values.command_lua,message)
                return false
            end
            output[#output+1]={command=source,_commandFn=fn,stage=stage}
        end
        values=values.commands
    end
    return guard.compileCommandList(action,values,branch,output)
end

function guard.compileElse(action)
    action._elseCommands = {}
    return guard.compileBlock(action, action['else'], 'else', action._elseCommands)
end

function guard.commands(action, context, branch)
    if action._runtimeError then return false end
    context._dispatchPreempted=nil
    local commands = branch == 'else' and action._elseCommands or action.commands
    local index=0
    for _, command in ipairs(commands or {}) do
        if not command.stage then index=index+1 end
        if not guard.evaluate(action, context, command._commandFn,
            command.stage or ((branch or 'commands') .. '[' .. index .. ']'), command.command) then return false end
        if context._dispatchPreempted then break end
    end
    return true
end

return guard
