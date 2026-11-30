local M={}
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
            assert(finite(point.x) and finite(point.y),
                'Waypoint route point '..index..' requires finite x and y coordinates')
            route.points[#route.points+1]={x=point.x,y=point.y,
                corner_radius=point.corner_radius~=nil and nonnegative(point.corner_radius,'Waypoint corner_radius') or nil,
                tolerance=point.tolerance~=nil and nonnegative(point.tolerance,'Waypoint tolerance') or nil,
                pause=point.pause~=nil and nonnegative(point.pause,'Waypoint pause') or nil,
                passthrough=point.passthrough==true,
                onenter=point.onenter,onleave=point.onleave,when=point.when,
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
