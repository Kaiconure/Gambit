local profiling=require('./lib/load-profile')
-- Event rules must finish synchronously; the normal yielding scheduler is unused.
local copy=require('./lib/variable-values').copy
local Matches=require('./lib/events/matches')
local Buffs=require('./lib/events/buffs')
local Runner={}
Runner.__index=Runner
function Runner.new(config,deps)
    return setmetatable({config=config,context=deps.context,report=deps.report,equipmentSession=deps.equipmentSession,
        targetSnapshot=deps.targetSnapshot,buffResources=deps.resources and deps.resources.buffs},Runner)
end
local function evaluate(expression,context)
    local thread=coroutine.create(function()
        setfenv(expression.fn,context)
        return expression.fn()
    end)
    local ok,value=coroutine.resume(thread)
    if not ok then error(value,0) end
    assert(coroutine.status(thread)=='dead','Event rules cannot yield or wait')
    return value
end
function Runner:run(request,phase)
    local loading=request.section=='loading'
    local rules=self.config.rules[request.section][phase]
    if #rules==0 then return true end
    if loading then profiling.start('loading equipment session') end
    local session=self.equipmentSession and self.equipmentSession()
    if loading then profiling.stop('loading equipment session') end
    local previous=request.variables.equipment
    local stack=copy(request.variables.vars._.eq_stack)
    request.variables.equipment=session
    local function discard()
        if session then
            session:discard()
            request.variables.vars._.eq_stack=stack
        end
        request.variables.equipment=previous
    end
    if loading then profiling.start('loading context creation') end
    local ok,context=pcall(self.context,'event '..phase,request.variables)
    if loading then profiling.stop('loading context creation') end
    if not ok then
        discard()
        self.report('Event context unavailable: '..tostring(context))
        return false
    end
    -- Player and mob data briefly disappear during zone transitions. Temporary
    -- context creation returns nil deliberately in that window; signal the
    -- runtime so observations can be retried without reporting a false error.
    if not context then
        discard()
        return nil
    end
    context.event=copy(request.event)
    if request.event.target and self.targetSnapshot then
        context.event.target=self.targetSnapshot(request.event.target)
    end
    context.event.phase=phase
    Matches.attach(context.event)
    if loading or request.section=='zones' or request.section=='buffs' then
        context.equipActiveBuffGear=function()
            return Buffs.equipActiveGear(context,request.event,phase,self.buffResources,session)
        end
    end
    local active=true
    local phaseFailed=false
    local stopped=false
    context.cancelEvent=function(reason)
        assert(active and phase=='pre' and not request.finished and not request.observational,
            'cancelEvent is only valid during this request\'s pre phase for an outgoing player action')
        request.event.cancelled=true
        request.event.reason=request.event.reason or (reason and tostring(reason))
        context.event.cancelled=true
        context.event.reason=request.event.reason
        return true
    end
    context.stopEvent=function(cancel)
        assert(active,'stopEvent is only valid during this request\'s active phase')
        assert(cancel==nil or type(cancel)=='boolean','stopEvent cancel flag must be a boolean')
        if cancel then context.cancelEvent() end
        stopped=true
        return true
    end
    -- Shared configuration variables are cloned per request; internal equipment
    -- stacks and changes persist only across that request's phases.
    local function executeRule(rule)
        context.event.cancelled=request.event.cancelled
        context.event.reason=request.event.reason
        context.event.source=rule.source
        context.event.rule_id=rule.id
        if not rule.failed then
            if loading then profiling.start('loading rule '..tostring(rule.id or rule.source)) end
            local matched=false
            local success,message=pcall(function()
                for _,condition in ipairs(rule.conditions) do
                    if not evaluate(condition,context) then return end
                end
                matched=true
                for _,command in ipairs(rule.commands) do evaluate(command,context) end
            end)
            if loading then profiling.stop('loading rule '..tostring(rule.id or rule.source)) end
            if not success then
                phaseFailed=true
                rule.failed=true
                self.report(rule.source..': '..tostring(message))
                if phase=='pre' and not request.observational then
                    request.event.cancelled=true
                    request.event.reason=request.event.reason or 'pre-rule error'
                end
            elseif matched and rule.stop then return 'stop' end
        elseif phase=='pre' then
            phaseFailed=true
            -- A quarantined pre rule must not silently bypass its cancellation.
            if not request.observational then
                request.event.cancelled=true
                request.event.reason=request.event.reason or 'pre-rule disabled after error'
            end
        end
        if stopped then return 'stop' end
    end
    local gateResults={}
    for _,entry in ipairs(rules) do
        if entry.rules then
            local allowed=gateResults[entry.gate_id]
            if entry.failed then
                allowed=false
                phaseFailed=true
                if phase=='pre' and not request.observational then
                    request.event.cancelled=true
                    request.event.reason=request.event.reason or 'pre-contribution disabled after error'
                end
            elseif allowed==nil then
                context.event.source=entry.source
                context.event.rule_id=nil
                local success,value=pcall(function()
                    for _,condition in ipairs(entry.conditions) do
                        if not evaluate(condition,context) then return false end
                    end
                    return true
                end)
                if not success then
                    phaseFailed=true
                    entry.failed=true
                    allowed=false
                    self.report(entry.source..': '..tostring(value))
                    if phase=='pre' and not request.observational then
                        request.event.cancelled=true
                        request.event.reason=request.event.reason or 'pre-contribution error'
                    end
                else allowed=value end
                gateResults[entry.gate_id]=allowed
            end
            if allowed then
                for _,rule in ipairs(entry.rules) do
                    if executeRule(rule)=='stop' then stopped=true; break end
                end
            end
        elseif executeRule(entry)=='stop' then stopped=true end
        if stopped then break end
    end
    active=false
    if phaseFailed or (phase=='pre' and request.event.cancelled) or request.skip_equipment then
        discard()
    elseif session then
        if loading then profiling.start('loading equipment commit') end
        local committed,message=pcall(session.commit,session)
        if phase=='pre' and request.observation and request.observation.timing and committed then
            request.observation.timing.swaps=tonumber(message)
        end
        if loading then profiling.stop('loading equipment commit') end
        if not committed then
            discard()
            self.report('Event equipment commit: '..tostring(message))
            return phase=='pre' and not request.observational
        end
    end
    request.variables.equipment=previous
    return not phaseFailed
end
return Runner
