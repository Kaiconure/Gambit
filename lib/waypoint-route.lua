local M={}
local copy=require('./lib/variable-values').copy
local selectors=require('./lib/target-selectors')
local function finite(value)
    return type(value)=='number' and value==value and math.abs(value)<math.huge
end
local function nonnegative(value,label,default)
    if value==nil then return default end
    assert(finite(value) and value>=0,label..' must be a finite nonnegative number')
    return value
end
local function dense(value,label)
    assert(type(value)=='table',label..' must be an array')
    for key in pairs(value) do
        assert(type(key)=='number' and key>=1 and key%1==0 and key<=#value,label..' must be a dense array')
    end
end
function M.new(config,position,now,progress,pointEnabled)
    assert(type(config)=='table','Waypoint route configuration must be an object')
    assert(config.vars==nil or type(config.vars)=='table','Waypoint route vars must be an object')
    dense(config.points,'Waypoint route points')
    assert(#config.points>0,'Waypoint route requires at least one point')
    local mode=config.mode or 'bounce'
    assert(mode=='bounce' or mode=='cycle','Waypoint route mode must be bounce or cycle')
    local duration=nonnegative(config.duration,'Waypoint route duration',0)
    local route=setmetatable({config=config,mode=mode,points={},step=1,pointEnabled=pointEnabled,
        cornerRadius=nonnegative(config.corner_radius,'Waypoint route corner_radius',0),
        tolerance=config.tolerance~=nil and nonnegative(config.tolerance,'Waypoint route tolerance') or nil,
        turnPause=nonnegative(config.turn_pause,'Waypoint route turn_pause',0.35)},{__index=M})
    for index,point in ipairs(config.points) do
        assert(type(point)=='table','Waypoint route point '..index..' must be an object')
        if point.disabled~=true then
            assert(point.with_vars==nil or type(point.with_vars)=='table','Waypoint with_vars must be an object')
            assert(finite(point.x) and finite(point.y),
                'Waypoint route point '..index..' requires finite x and y coordinates')
            route.points[#route.points+1]={x=point.x,y=point.y,
                corner_radius=point.corner_radius~=nil and nonnegative(point.corner_radius,'Waypoint corner_radius') or nil,
                tolerance=point.tolerance~=nil and nonnegative(point.tolerance,'Waypoint tolerance') or nil,
                pause=point.pause~=nil and nonnegative(point.pause,'Waypoint pause') or nil,
                passthrough=point.passthrough==true,
                onenter=point.onenter,onleave=point.onleave,when=point.when,with_vars=point.with_vars,
                duration=nonnegative(point.duration,'Waypoint duration',duration)}
        end
    end
    if #route.points==0 then return nil end
    local restored=type(progress)=='table'
        and type(progress.index)=='number' and progress.index%1==0
        and progress.index>=1 and progress.index<=#route.points
        and (progress.step==1 or progress.step==-1)
        and route:isEnabled(progress.index)
    route.index=restored and progress.index or nil
    route.step=restored and progress.step or 1
    route.resuming=restored
    if route.mode=='cycle' then route.step=1 end
    if not restored then
        local nearestDistance
        local hasPosition=position and finite(position.x) and finite(position.y)
        for index,point in ipairs(route.points) do
            if route:isEnabled(index) then
                local distance=hasPosition and (position.x-point.x)^2+(position.y-point.y)^2 or 0
                if not nearestDistance or distance<nearestDistance then
                    route.index,nearestDistance=index,distance
                end
            end
        end
    end
    if not route.index then return nil end
    route.started=now or 0
    return route
end
function M.pointVariables(config,point,defaults)
    local result=type(defaults)=='table' and copy(defaults) or {}
    for key,value in pairs(config.vars or {}) do result[key]=copy(value) end
    for key,value in pairs(point.with_vars or {}) do result[key]=copy(value) end
    return result
end

function M.attachVariables(context)
    if context._waypointVarsAttached then return end
    context._waypointVarsAttached=true
    local meta=getmetatable(context) or {}
    local parentIndex,baseVars,basePairs=meta.__index,rawget(context,'vars'),context.pairs or pairs
    local function inherited(key)
        if type(parentIndex)=='function' then return parentIndex(context,key) end
        if parentIndex then return parentIndex[key] end
    end
    local function activeScope()
        local scope=selectors.waypointScopeForThread()
        return scope and scope.variableContext==context and scope or nil
    end
    rawset(context,'vars',nil)
    meta.__index=function(_,key)
        if key=='waypoint' then
            local scope=activeScope()
            if scope then
                scope.waypointView=scope.waypointView or setmetatable({},{
                    __index=function(_,name) if name=='vars' then return scope.routeVars end end,
                    __newindex=function(view,name,value)
                        if name=='vars' then scope.routeVars=value else rawset(view,name,value) end
                    end,
                })
                return scope.waypointView
            end
        end
        if key~='vars' then return inherited(key) end
        local base=baseVars or inherited(key)
        local scope=activeScope()
        if not scope then return base end
        if scope.baseVariables~=base then
            scope.baseVariables=base
            local namespace=base.waypoints_ex or {}
            scope.namespaceView=setmetatable({},{
                __index=function(_,name)
                    if name=='vars' then return scope.routeVars end
                    return namespace[name]
                end,
                __newindex=function(_,name,value)
                    if name=='vars' then scope.routeVars=value else namespace[name]=value end
                end,
            })
            scope.variableView=setmetatable({},{
                __index=function(_,name)
                    if name=='waypoints_ex' then return scope.namespaceView end
                    return base[name]
                end,
                __newindex=base,
            })
        end
        return scope.variableView
    end
    setmetatable(context,meta)
    context.pairs=function(value)
        local scope=activeScope()
        if scope and (value==scope.variableView or value==scope.namespaceView) then
            local root=value==scope.variableView
            local source=root and scope.baseVariables or scope.baseVariables.waypoints_ex or {}
            local snapshot={}
            for key,entry in basePairs(source) do snapshot[key]=entry end
            if root then snapshot.waypoints_ex=scope.namespaceView else snapshot.vars=scope.routeVars end
            return pairs(snapshot)
        end
        return basePairs(value)
    end
end
function M:point() return self.points[self.index] end
function M:isEnabled(index)
    local point=self.points[index]
    return point.when==nil or (self.pointEnabled and self.pointEnabled(point))
end
function M:snapshot() return {index=self.index,step=self.step} end
function M:arrivalTolerance(defaultTolerance)
    return self:point().tolerance or self.tolerance or defaultTolerance or 0.33
end
function M:threshold(defaultTolerance)
    local tolerance=self:arrivalTolerance(defaultTolerance)
    if self.resuming then return tolerance end
    local point=self:point()
    return math.max(tolerance,point.corner_radius or self.cornerRadius)
end
function M:timedOut(now)
    local duration=self:point().duration
    return duration>0 and now-self.started>=duration
end
function M:advance(now)
    if #self.points<2 then return end
    local leaving=self:point()
    local function firstEnabled(start, stop, step)
        for index=start,stop,step do
            if self:isEnabled(index) then return index end
        end
    end
    local index
    local reversed=false
    if self.mode=='cycle' then
        index=firstEnabled(self.index+1,#self.points,1) or firstEnabled(1,self.index-1,1)
    else
        local step=self.step
        index=firstEnabled(self.index+step,step==1 and #self.points or 1,step)
        if not index then
            index=firstEnabled(self.index-step,step==1 and 1 or #self.points,-step)
            reversed=index~=nil
            if reversed then self.step=-step end
        end
    end
    if not index then return end
    self.index=index
    self.resuming=false
    self.started=now or self.started
    local explicitPause=leaving.pause or 0
    return {point=self:point(),reversed=reversed,stop=reversed or explicitPause>0,
        pause=explicitPause>0 and explicitPause or (reversed and self.turnPause or 0)}
end
return M
