local json=require('./lib/jsonlua')
local slots=require('./lib/action-slots')
local copy=require('./lib/variable-values').copy
local function read(path)
 local f=assert(io.open(path));local doc=json.parse(f:read('*a'));f:close();return doc
end
local function countImport(actions,name)
 local count=0
 for _,action in ipairs(actions)do
  local imports=action.import or action.imports or {}
  if type(imports)=='string' then imports={imports} end
  for _,value in ipairs(imports)do if value==name then count=count+1 end end
 end
 return count
end
local common=read('settings/namespaces/_base/actions/lib/common/common.json')
do
 local path='actions/lib/use-xp-cp-rings.json'
 local rings=read(path)
 local battle=read('settings/namespaces/battle/actions/lib/common/common.json')
 local defaults=rings.vars['^use_xp_cp_rings']
 assert(defaults.disabled==false)
 assert(common.vars.use_xp_cp_rings.disabled==true)
 assert(battle.vars.use_xp_cp_rings.disabled==false)
 local gates=require('./lib/action-preconditions')
 local library=gates.library({},rings,path)
 for _,action in ipairs(rings.actions) do
  gates.inherit(library,action)
  local check=assert(loadstring('return '..gates.collect(action)[1].expression))
  setfenv(check,{vars={use_xp_cp_rings=defaults}})
  assert(check())
  setfenv(check,{vars=common.vars})
  assert(not check())
  setfenv(check,{vars=battle.vars})
  assert(check())
 end
end
local shared={contributions={}}
for _,entry in ipairs(common.contributions) do
 if entry.slot=='normal-engagement' then shared.contributions[#shared.contributions+1]=entry end
end
local melee=read('settings/namespaces/_base/actions/lib/common/(melee).json')
assert(#melee.imports==1 and melee.imports[1]=='tank-alignment')
local selectors=require('./lib/target-selectors')
for _,job in ipairs({'WAR','PLD','SAM','RUN','BLU'})do
 local found=false
 for _,group in ipairs(selectors.entryPointGroups(job,false))do if group=='melee' then found=true end end
 assert(found,job)
end
for _,job in ipairs({'WHM','BLM','RDM','GEO','COR'})do
 for _,group in ipairs(selectors.entryPointGroups(job,false))do assert(group~='melee',job) end
end
local root='settings/namespaces/_base/actions'
local entries=require('./lib/action-entry-points')
local function exists(path)
 local file=io.open(path)
 if file then file:close();return true end
 return false
end
for _,job in ipairs({'WAR','SAM','PLD','RUN','COR'})do
 local entry=assert(entries.find({root},job,'DNC',selectors.entryPointGroups(job,false),exists))
 local expected=(job=='WAR' or job=='SAM') and '(fighters)' or job:lower()
 assert(entry==root..'/'..expected..'.json',job)
 if expected=='(fighters)' then
  local doc=read(entry)
  local engine=slots.new(doc,function(source)return source=='entry' and 0 or 1 end,error,nil,'entry')
  engine.collect(doc,'entry')
  local commonPath=root..'/lib/common/'..job:lower()..'.json'
  if exists(commonPath) then engine.collect(read(commonPath),commonPath) end
  engine.expand({'battle'})
  assert(countImport(doc.battle,'buffs/keep-berserk')==(job=='WAR' and 1 or 0))
 end
end
local idleDefaults={contributions={}}
for _,entry in ipairs(common.contributions) do
 if entry.slot=='idle-setup' or entry.slot=='idle-fallback' then
  table.insert(idleDefaults.contributions,entry)
 end
end
for _,job in ipairs({'(fighters)','pld','run','blm','brd','cor','geo','rdm','whm','sch'})do
 local doc=read('settings/namespaces/_base/actions/'..job..'.json')
 local layout={idle=copy(doc.idle)}
 local engine=slots.new(layout,function(source)return source=='child' and 0 or 1 end,error,nil,'base')
 slots.addAutomatic(layout,{'idle'})
 engine.collect(idleDefaults,'common')
 engine.collect({contributions={['idle-setup']={{import='other-setup'}}}},'child')
 engine.expand({'idle'})
 for _,name in ipairs({'configuration','use-xp-cp-rings','common-consumables'}) do
  assert(countImport(doc.idle,name)==0 and countImport(layout.idle,name)==1,job..' '..name)
 end
 assert(layout.idle[1].import=='configuration' and layout.idle[2].import=='other-setup')
 assert(layout.idle[3].import=='use-xp-cp-rings' and layout.idle[#layout.idle].import=='common-consumables')
 for _,kind in ipairs({'pull','battle'})do
  local found=0
  for index,action in ipairs(doc[kind])do
   if action.slot=='normal-engagement' then
    found=found+1
    assert(action.actions==nil) -- Definitions live in common, not at slot occurrences.
   end
  end
  assert(found==1 and countImport(doc[kind],'frontline-engagement')==0)
 end
 for _,kind in ipairs({'pull','battle','idle','imports'})do
  assert(countImport(doc[kind] or {},'tank-alignment')==0)
  assert(countImport(doc[kind] or {},'dynamic-engagement')==0)
 end
 -- Exercise actual slot resolution for default, additive, empty replacement,
 -- and replacement imports, in both pull and battle. Definitions collect once.
 for _,mode in ipairs({'default','add','clear','replace'})do
  local container=copy(doc)
  local engine=slots.new(container,function(source)return source=='child' and 0 or 1 end,error,nil,'base')
  engine.collect(doc,'base');engine.collect(doc,'base')
  engine.collect(shared,'common');engine.collect(shared,'common')
  if mode~='default' then
   local key=mode=='add' and 'normal-engagement' or '!normal-engagement'
   local actions=mode=='clear' and {} or {{import='custom-engagement'}}
   engine.collect({contributions={[key]=actions}},'child')
  end
  engine.expand({'pull','battle'})
  for _,kind in ipairs({'pull','battle'})do
   assert(countImport(container[kind],'dynamic-engagement')==((mode=='default' or mode=='add') and 1 or 0))
   assert(countImport(container[kind],'custom-engagement')==((mode=='add' or mode=='replace') and 1 or 0))
   assert(countImport(container[kind],'tank-alignment')==0)
  end
 end
end
local dynamic=read('actions/lib/dynamic-engagement.json')
for _,model in ipairs({'frontline','member'})do
 local selected={}
 for _,action in ipairs(dynamic.actions)do
  local fn=assert(loadstring('return '..action.precondition[1]))
  setfenv(fn,{vars={dynamic_engagement={model=model,exclude_action_types={}}},
   actionType='battle',any=function(_,excluded) assert(#excluded==0);return false end})
  if fn() then selected[#selected+1]=action.import end
 end
 assert(#selected==1 and selected[1]==model..'-engagement')
end
print('PASS: base entries, common engagement definition, melee setup import selection, additive/clear/replacement contributions and dynamic model selection')
