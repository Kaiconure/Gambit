local json=require('./lib/jsonlua')
local scope=require('./lib/action-variable-scope')
local guard=require('./lib/action-errors')
local f=assert(io.open('actions/lib/tank-alignment.json'))
local document=json.parse(f:read('*a'));f:close()
local actions=document.contributions[1].actions
assert(#actions==2)
for _,action in ipairs(actions) do
 action.scopes={execution={}}
 scope.compile(action)
 action._whenFn=assert(loadstring('return '..guard.normalizeWhen(action.when)))
 local commands={}
 assert(guard.compileCommandList(action,action.commands,'commands',commands))
 action.commands=commands
 assert(guard.compileElse(action))
end
local primary=true
local angle,original,tankAngle='aside','aside','fore'
local writes=0
local ctx={isPrimaryTank=function()return primary end,
 log=function()end,_tgold=tostring,_tgreen=tostring,
 getVar=function(path)if path=='tank_alignment.angle' then return tankAngle end return angle end,
 getOriginalVar=function()return original end,
 setVar=function(_,value)angle=value;writes=writes+1 end}
local function tick()
 local ran=false
 for _,action in ipairs(actions) do
  local snapshot=assert(scope.capture(action,ctx))
  if scope.ready(action,snapshot) then
   local branch=assert(guard.selectBranch(action,ctx))
   assert(guard.commands(action,ctx,branch))
   action.scopes.execution.expression=snapshot
   ran=true
  end
 end
 return ran
end
assert(tick() and angle=='fore' and writes==1)
angle='side';assert(not tick() and angle=='side')
primary=false;assert(tick() and angle==original and writes==2)
angle='side';assert(not tick() and angle=='side')
primary=true;assert(tick() and angle=='fore' and writes==3)
angle=original;primary=false;assert(tick() and writes==3)
angle='side';assert(not tick() and angle=='side')
original=nil;primary=true;assert(tick() and angle=='fore')
primary=false;assert(tick() and angle==nil)
for _,action in ipairs(actions) do action.scopes={execution={}} end
primary=true;tankAngle=nil;angle='side';assert(tick() and angle==nil)
print('PASS: tank alignment handles repeated role transitions, consumes already-correct angles, preserves manual changes and supports nil originals/reload')
