local factory=require('./lib/execution-factory')
local copy=require('./lib/variable-values').copy
local Locks={}
Locks.__index=Locks
local compiled=setmetatable({},{__mode='k'})
local byCode,codeOrder={},{}
local emptyEnvironment={}
local function same(a,b)
    return a and b and a.localId==b.localId and (a.localId==0 or a.bagId==b.bagId)
        and (a.id==nil or b.id==nil or a.id==b.id)
end
local function conditions(value)
    assert(type(value)=='table','Equipment lock_when must be an array of expressions')
    local cached=compiled[value]
    if cached then return cached end
    local result={}
    for i,code in pairs(value) do
        assert(type(i)=='number' and i>=1 and i<=#value and i%1==0 and type(code)=='string',
            'Equipment lock_when must be an array of expressions')
    end
    for _,code in ipairs(value) do
        if not byCode[code] then
            byCode[code]=factory.get(code); codeOrder[#codeOrder+1]=code
            if #codeOrder>128 then byCode[table.remove(codeOrder,1)]=nil end
        end
        result[#result+1]=byCode[code]
    end
    compiled[value]=result
    return result
end
function Locks.new(deps) return setmetatable({deps=deps,slots={},buffGear={}},Locks) end
function Locks:clear() self.slots={}; self.buffGear={} end
function Locks:active(slot,slots)
    slots=slots or self.slots
    local lock=slots[slot]
    if not lock then return end
    local ok,context=pcall(self.deps.context,'equipment lock')
    if not ok or not context then return lock end -- Do not unlock during unavailable context.
    for _,fn in ipairs(lock.conditions) do
        setfenv(fn,context)
        local success,value=pcall(fn)
        setfenv(fn,emptyEnvironment)
        if not success then
            if not lock.reported then self.deps.report('Equipment lock: '..tostring(value)); lock.reported=true end
            return lock
        end
        if not value then slots[slot]=nil; return end
    end
    return lock
end
function Locks:filter(ops,slots)
    local committing=slots==nil
    slots=slots or self.slots
    local accepted={}
    -- Compile all supplied conditions before making any runtime state changes.
    local prepared={}
    for i,op in ipairs(ops) do if op.lock_when~=nil then prepared[i]=conditions(op.lock_when) end end
    for i,op in ipairs(ops) do
        local lock=self:active(op.slot,slots)
        if not lock or same(lock.item,op.item) then
            accepted[#accepted+1]=op
            if prepared[i] and #prepared[i]>0 then
                slots[op.slot]={item=copy(op.item),conditions=prepared[i],pending=true}
                self:active(op.slot,slots)
            end
            -- Keep the source even if an extra lock condition stops protecting this item.
            if committing and op.buff_gear_key then
                self.buffGear[op.slot]={key=op.buff_gear_key,item=copy(op.item),pending=true}
            end
        end
    end
    return accepted
end
function Locks:allows(slot,item)
    local lock=self:active(slot)
    return not lock or same(lock.item,item)
end
local function observe(slots,slot,item)
    local lock=slots[slot]
    if not lock then return end
    if same(lock.item,item) then lock.pending=false
    elseif not lock.pending then slots[slot]=nil end
end
function Locks:observe(slot,item)
    observe(self.slots,slot,item)
    observe(self.buffGear,slot,item)
end
local function failed(slots,slot,item)
    local lock=slots[slot]
    if lock and lock.pending and same(lock.item,item) then slots[slot]=nil end
end
function Locks:failed(slot,item)
    failed(self.slots,slot,item)
    failed(self.buffGear,slot,item)
end
function Locks:buffGearSlots(equipment)
    local slots={}
    for slot,gear in pairs(self.buffGear) do
        if same(gear.item,equipment[slot]) then slots[slot]=gear.key end
    end
    return slots
end
return Locks
