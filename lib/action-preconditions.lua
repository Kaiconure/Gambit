local preconditions = {}
local copy=require('./lib/variable-values').copy
local serial=0
local roles={healer='isHealer()',healers='isHealer()',nuker='isNuker()',nukers='isNuker()'}

-- IDs survive the copies made during slot expansion. Never share results
-- just because two independently declared conditions have the same text.
local function identity()
    serial=serial+1
    return serial
end

-- Return a new list for each branch; never modify the parent's conditions.
function preconditions.collect(action,branch)
    local result = {}
    for _, condition in ipairs(action._inheritedPreconditions or {}) do
        if not (action.on_load and condition.runtimeOnly) then
            result[#result + 1] = copy(condition)
        end
    end
    local values = action.precondition
    if values == nil then return result end
    if type(values) ~= 'table' then values = {values} end
    for index, expression in ipairs(values) do
        if type(expression) ~= 'string' or expression:match('%S') then
            if branch then action._branchId=action._branchId or identity() end
            result[#result + 1] = {
                expression=expression,
                source=action._slotSource or action.importedFrom or action.id or '(main action file)',
                gate=branch and (action._branchId..'.'..index) or nil,
                scope=branch and action._variableScope or nil,
            }
        end
    end
    return result
end

function preconditions.inherit(parent, child)
    child._inheritedPreconditions = preconditions.collect(parent,true)
end

local function append(parent,expressions,source)
    if expressions==nil then return end
    if type(expressions)=='table' then
        for index in pairs(expressions) do
            assert(type(index)=='number' and index>=1 and index%1==0 and index<=#expressions,
                source..': precondition must be an expression or array')
        end
    end
    local added=preconditions.collect({precondition=expressions,importedFrom=source,
        _variableScope=parent._variableScope},true)
    for _,condition in ipairs(added) do
        condition.runtimeOnly=true
        table.insert(parent._inheritedPreconditions,condition)
    end
end

-- Keep each file separate even when one import lists several libraries.
function preconditions.library(action,document,path)
    local parent={_variableScope=action._variableScope,_slotContribution=action._slotContribution,
        _contributionPath=action._contributionPath,_gambitSource=action._gambitSource}
    preconditions.inherit(action,parent)
    local group=('/'..path:lower():gsub('\\','/')):match('/common/%((%a+)%)%.json$')
    assert(document.implicit_role==nil or type(document.implicit_role)=='boolean',
        path..': implicit_role must be a boolean')
    if roles[group] and document.implicit_role~=false then
        append(parent,roles[group],path..' (implicit role)')
        parent._inheritedPreconditions[#parent._inheritedPreconditions].role=group
    end
    append(parent,document.precondition,path)
    return parent
end

function preconditions.contribution(parent,entry,source)
    local result=copy(parent or {})
    if entry.precondition~=nil then
        preconditions.inherit(result,result)
        result.precondition=nil
        append(result,entry.precondition,source)
    end
    return result
end

function preconditions.compile(action, guard)
    action._preconditions = preconditions.collect(action)
    action._gateCount=nil
    for i, condition in ipairs(action._preconditions) do
        if condition.gate then
            action._gateCount=i
            condition.key=condition.gate..':'..(condition.scope or 0)
            condition._variableScope=condition.scope
        end
        condition.stage = 'precondition[' .. i .. '] from ' .. tostring(condition.source)
        local message
        if type(condition.expression) == 'string' then
            condition.fn, message = loadstring('return ' .. condition.expression)
        else
            message = 'Precondition must be a Lua expression string'
        end
        if not condition.fn then
            guard.fail(action, 'compile ' .. condition.stage, condition.expression, message)
            return false
        end
    end
    return true
end

return preconditions
