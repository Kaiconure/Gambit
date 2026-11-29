local position=require('./lib/entity-position')
local file=assert(io.open('lib/action-context.lua'))
local source=file:read('*a')
file:close()

local first=assert(source:find('local function initContextTargetSymbol',1,true))
local last=assert(source:find('local function loadContextTargetSymbols',first,true))
local lookup=assert(source:find('    local function findPlayerSymbol',last,true))
local lookupEnd=assert(source:find('    -- Resolve a recently broadcast position',lookup,true))
local body='local context=...\n'..source:sub(first,last-1)..source:sub(lookup,lookupEnd-1)
    ..'return initContextTargetSymbol, rosterMob'
local context={
    player={id=1}, zone_id=100, me={x=0,y=0,z=0,model_size=2},
    party1_by_id={},
}
globals={ipc_positions={['2']={id=2,name='Scout',x=60,y=80,z=4,t=os.clock(),zone=100}}}
local mobs={}
local env=setmetatable({
    entityPosition=position, targetMetadata=require('./lib/target-metadata'),
    settings={}, SPAWN_TYPE_PLAYER=1, SPAWN_TYPE_MOB=16, SPAWN_TYPE_TRUST=14,
    isMobPlayer=function(mob) return mob and mob.spawn_type==1 end,
    actionStateManager={getBuffsForMob=function() return {} end,getMemberBuffsFor=function() return {} end},
    windower={ffxi={
        get_mob_by_name=function(name) return mobs[name:lower()] end,
        get_mob_by_id=function(id) return mobs[id] end,
        get_mob_array=function() return {mobs[2]} end,
    }},
    applyMobOverrides=function() end,
    makePlayerName=function(name) return name end,
    varargs=function(args) return args end,
},{__index=_G})
local init,rosterMob=setfenv(assert(loadstring(body)),env)(context)
local function checkRemote(symbol)
    assert(symbol and symbol.has_position and symbol.position_source=='ipc')
    assert(symbol.x==60 and symbol.y==80 and symbol.z==4 and symbol.distance==100)
    assert(not symbol.valid_target and not symbol.is_participant and not symbol.in_spell_range)
end
local member={name='Scout',zone=100}
for _,inParty in ipairs({true,false}) do
    local symbol={member=member,mob=rosterMob(context,member,inParty)}
    init(context,symbol)
    checkRemote(symbol)
    assert(symbol.is_party_member==inParty and symbol.is_alliance_member)
    assert(not symbol.has_mob_data and not symbol.mob)
end
local found=context.findPlayer('scout')
checkRemote(found)
assert(not found.has_mob_data and not found.mob)
checkRemote(context.findByName('Scout'))

mobs[2]={id=2,name='Scout',spawn_type=1,valid_target=false,distance=0}
mobs.scout=mobs[2]
found=context.findPlayer('Scout')
checkRemote(found)
assert(found.has_mob_data and found.mob==mobs[2])
mobs[2].valid_target=true
mobs[2].x,mobs[2].y,mobs[2].z,mobs[2].distance=3,4,5,25
found=context.findPlayer('Scout')
assert(found.position_source=='windower' and found.center_distance==5 and found.is_participant)

mobs[2].valid_target=false
globals.ipc_positions['2'].t=os.clock()-11
assert(not context.findPlayer('Scout') and not rosterMob(context,member,true))
local stale={mob=mobs[2]}
init(context,stale)
assert(not stale.has_position and stale.distance==nil)
print('PASS: fresh IPC positions in player and roster lookups preserve local targetability')
