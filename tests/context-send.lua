local ipc=require('./lib/context-send')
local messages={}
local function client(player,zone,party)
    local commands={}
    return {
        ffxi={get_player=function() return player end,
            get_info=function() return {zone=zone} end,
            get_party=function() return party end},
        send_command=function(command) commands[#commands+1]=command end,
        send_ipc_message=function(payload) messages[#messages+1]=payload end,
    },commands
end
local leader={id=100,name='Leaderchar',main_job='PLD'}
local sender,localCommands=client(leader,1,{party1_leader=100,p1={name='Healer'}})
local member,partyCommands=client({id=200,name='Healer',main_job='WHM'},2,
    {party1_leader=100,p1={name=leader.name}})
local neighbor,zoneCommands=client({id=300,name='Neighbor',main_job='BLM'},1,
    {party1_leader=300})
local function deliver()
    local payload=messages[#messages]
    assert(ipc.receive(sender,payload))
    assert(ipc.receive(member,payload))
    assert(ipc.receive(neighbor,payload))
end
local command=[[input /echo "100% ready"; gbt config -strat leader]]
assert(ipc.send(sender,'all',command))
deliver()
assert(#localCommands==1 and localCommands[1]==command)
assert(partyCommands[1]==command and zoneCommands[1]==command)
assert(ipc.send(sender,'party','party only','~me'))
deliver()
assert(#localCommands==1 and partyCommands[2]=='party only' and #zoneCommands==1)
assert(ipc.send(sender,'zone','zone only',{'*','~me'}))
deliver()
assert(#localCommands==1 and #partyCommands==2 and zoneCommands[2]=='zone only')
assert(ipc.send(sender,'all','casters',{'mages','~Healer'}))
deliver()
assert(#localCommands==1 and #partyCommands==2 and zoneCommands[3]=='casters')
assert(ipc.send(sender,'all','named','healer'))
deliver()
assert(partyCommands[3]=='named' and #zoneCommands==3)
assert(ipc.send(sender,'all','exclude sending tank','^tank'))
deliver()
assert(#localCommands==1 and #partyCommands==3 and #zoneCommands==3)
assert(ipc.send(sender,'party','party slot','p1'))
deliver()
assert(partyCommands[4]=='party slot' and #localCommands==1 and #zoneCommands==3)
local tank=leader
local function findTank() return tank end
assert(ipc.send(sender,'party','tank only','primary_tank',findTank))
deliver()
assert(localCommands[2]=='tank only' and #partyCommands==4)
tank={id=200,name='Healer'}
assert(ipc.send(sender,'party','new tank','primary_tank',findTank))
deliver()
assert(partyCommands[5]=='new tank' and #localCommands==2)
assert(ipc.send(sender,'party','except tank','~primary_tank',findTank))
deliver()
assert(localCommands[3]=='except tank' and #partyCommands==5)
tank=nil
assert(ipc.send(sender,'party','missing tank','primary_tank',findTank))
deliver()
assert(#localCommands==3 and #partyCommands==5)
assert(not ipc.send(sender,'all','nobody',{}))
assert(ipc.receive(member,'gbt-send-v1 broken JSON'))
assert(not ipc.receive(member,'unrelated IPC'))
local json=require('./lib/jsonlua')
local function announce(entry)
    assert(ipc.receive(sender,'gbt-presence-v1 '..json.stringify(entry)))
end
sender.ffxi.get_mob_by_id=function(id)
    if id==300 then return {name='Neighbor',distance=100,valid_target=true,hpp=100} end
end
local before=#messages
ipc.tick(sender,os.clock())
assert(#messages==before+1 and messages[#messages]:find('"request":true',1,true))
announce({id=200,name='Healer',zone=2,main_job='WHM',main_job_level=99,request=true})
assert(#messages==before+2)
announce({id=300,name='Neighbor',zone=1,main_job='BLM',main_job_level=99})
assert(ipc.send(sender,'party','remote healer','mages',nil,function(recipient)
    assert(recipient.name=='Healer' and not recipient.has_mob_data and not recipient.valid_target)
    return not recipient.is_participant and recipient.distance==nil and recipient.main_job_level>=75
end))
deliver()
assert(partyCommands[6]=='remote healer')
assert(ipc.send(sender,'zone','nearby','~me',nil,function(recipient)
    return recipient.has_mob_data and recipient.distance==10
end))
deliver()
assert(zoneCommands[4]=='nearby')
sender.ffxi.get_mob_by_target=function() return {x=1,y=2,z=3} end
globals={ipc_positions={
    ['300']={id=300,name='Neighbor',zone=1,x=61,y=82,z=7,t=os.clock()},
    ['200']={id=200,name='Healer',zone=2,x=4,y=6,z=8,t=os.clock()},
},ipc_job_info={
    Healer={main_job='WHM',main_job_level=75,sub_job='RDM',sub_job_level=49},
    Neighbor={main_job='WHM',main_job_level=75,sub_job='RDM',sub_job_level=49},
    Leaderchar={main_job='PLD',main_job_level=75,sub_job='WAR',sub_job_level=37},
}}
local weaponSkillInfo=require('./lib/weapon-skill-info')
assert(weaponSkillInfo.apply('Healer','44,45'))
assert(not ipc.send(sender,'all','inspect jobs','Healer',nil,function(recipient)
    assert(recipient.main_job=='WHM' and recipient.main_job_level==99)
    assert(recipient.sub_job=='RDM' and recipient.sub_job_level==49)
    assert(recipient.weapon_skill_ids[1]==44 and recipient.weapon_skill_ids[2]==45)
    recipient.weapon_skill_ids[1]=99
    return false
end))
assert(weaponSkillInfo.records.Healer.ids[1]==44)
assert(not ipc.send(sender,'all','inspect jobs','Neighbor',nil,function(recipient)
    assert(recipient.main_job=='BLM' and recipient.main_job_level==99)
    assert(recipient.sub_job==nil and recipient.sub_job_level==nil and recipient.weapon_skill_ids==nil)
    return false
end))
leader.sub_job,leader.sub_job_level='BLU',49
assert(not ipc.send(sender,'all','inspect jobs','me',nil,function(recipient)
    assert(recipient.sub_job=='BLU' and recipient.sub_job_level==49)
    return false
end))
leader.sub_job,leader.sub_job_level=nil,nil
assert(not ipc.send(sender,'all','inspect jobs','me',nil,function(recipient)
    assert(recipient.sub_job==nil and recipient.sub_job_level==nil)
    return false
end))
sender.ffxi.get_mob_by_id=function(id)
    if id==300 then return {name='Neighbor',valid_target=false,distance=0} end
end
assert(ipc.send(sender,'zone','distant','Neighbor',nil,function(recipient)
    return recipient.has_mob_data and not recipient.valid_target and not recipient.is_participant
        and recipient.has_position and recipient.position_source=='ipc'
        and recipient.x==61 and recipient.y==82 and recipient.z==7 and recipient.distance==100
end))
sender.ffxi.get_mob_by_id=function() end
assert(ipc.send(sender,'all','distant from cache','Neighbor',nil,function(recipient)
    return not recipient.has_mob_data and recipient.has_position and recipient.distance==100
end))
assert(not ipc.send(sender,'all','different zone','Healer',nil,function(recipient)
    assert(not recipient.has_position and recipient.distance==nil)
    return false
end))
globals.ipc_positions['300'].t=os.clock()-11
assert(not ipc.send(sender,'zone','stale position','Neighbor',nil,function(recipient)
    assert(not recipient.has_position and recipient.distance==nil)
    return false
end))
globals=nil
local roleContext={findPrimaryHealer=function() return {id=200,name='Healer'} end}
local here,there=#localCommands,#partyCommands
assert(ipc.send(sender,'party','healer only','primary_healer',findTank,nil,roleContext))
deliver()
assert(#localCommands==here and partyCommands[there+1]=='healer only')
assert(ipc.send(sender,'party','other jobs',{'party','~primary_healer'},findTank,nil,roleContext))
deliver()
assert(localCommands[here+1]=='other jobs' and #partyCommands==there+1)
announce({name='Healer',offline=true})
assert(not ipc.send(sender,'party','absent','~me',nil,function() return true end))
ipc.tick(sender,os.clock()+36)
assert(not ipc.send(sender,'all','stale','~me',nil,function() return true end))
local selectors=require('./lib/target-selectors')
local scopedSender,scopedLocal=client(leader,1,{
    party1_leader=100,p1={name='Healer'},a10={name='Ally'},
})
local scopedParty,scopedPartyCommands=client({id=200,name='Healer',main_job='WHM'},2,
    {party1_leader=100,p1={name=leader.name}})
local scopedAlly,scopedAllyCommands=client({id=400,name='Ally',main_job='WAR'},1,{})
local scopedNeighbor,scopedNeighborCommands=client({id=300,name='Neighbor',main_job='BLM'},1,{})
local function deliverScoped()
    for _, receiver in ipairs({scopedParty,scopedAlly,scopedNeighbor}) do
        assert(ipc.receive(receiver,messages[#messages]))
    end
end
assert(ipc.send(scopedSender,'all','other parties',{'alliance','~party'}))
deliverScoped()
assert(#scopedLocal==0 and #scopedPartyCommands==0 and scopedAllyCommands[1]=='other parties'
    and #scopedNeighborCommands==0)
assert(ipc.send(scopedSender,'all','outside alliance',{'zone','~alliance'}))
deliverScoped()
assert(#scopedLocal==0 and #scopedPartyCommands==0 and #scopedAllyCommands==1
    and scopedNeighborCommands[1]=='outside alliance')
assert(ipc.send(scopedSender,'zone','local alliance','alliance'))
deliverScoped()
assert(scopedLocal[1]=='local alliance' and #scopedPartyCommands==0
    and scopedAllyCommands[2]=='local alliance' and #scopedNeighborCommands==1)
assert(not ipc.send(scopedSender,'party','outside hook','~runners'))
selectors.bindWaypointScope({names={leader.name}})
assert(ipc.send(scopedSender,'party','non-runners','~runners'))
deliverScoped()
assert(#scopedLocal==1 and scopedPartyCommands[1]=='non-runners')
assert(ipc.send(scopedSender,'all','runners or healers',{'runners','healer'}))
deliverScoped()
assert(scopedLocal[2]=='runners or healers' and scopedPartyCommands[2]=='runners or healers')
selectors.bindWaypointScope({names={}})
assert(ipc.send(scopedSender,'all','empty runner selection',{'runners','~party'}))
deliverScoped()
assert(#scopedLocal==2 and #scopedPartyCommands==2 and #scopedAllyCommands==2
    and #scopedNeighborCommands==1)
selectors.bindWaypointScope(nil)
print('PASS: IPC context send domains, sender exclusion, live selectors, and literal command transport')

local alpha={id=501,name='Alpha',main_job='WAR'}
local bravo={id=502,name='Bravo',main_job='WAR'}
local function slot(player) return {name=player.name,mob={id=player.id}} end
local roster={party1_leader=leader.id,p0=slot(leader),p1=slot(bravo),p2=slot(alpha)}
local indexSender,indexLocal=client(leader,1,roster)
local alphaClient,alphaCommands=client(alpha,1,{party1_leader=leader.id,p1=slot(leader)})
local bravoClient,bravoCommands=client(bravo,1,{party1_leader=leader.id,p1=slot(leader)})
globals={ipc_job_info={Alpha=alpha,Bravo=bravo}}
for _,war in ipairs({alpha,bravo}) do
    assert(ipc.receive(indexSender,'gbt-presence-v1 '..json.stringify({
        name=war.name,id=war.id,zone=1,main_job=war.main_job,
    })))
end
indexSender.ffxi.get_mob_by_id=function(id)
    local player=id==alpha.id and alpha or id==bravo.id and bravo or leader
    return {name=player.name,distance=100,valid_target=true,hpp=100}
end
local function deliverIndexed()
    for _,receiver in ipairs({alphaClient,bravoClient,scopedAlly}) do
        assert(ipc.receive(receiver,messages[#messages]))
    end
end
local function participant(recipient) return recipient.is_participant end
assert(ipc.send(indexSender,'zone','maxhp','war.1',nil,participant))
deliverIndexed()
assert(alphaCommands[1]=='maxhp' and #bravoCommands==0 and #indexLocal==0)
assert(ipc.send(indexSender,'zone','nearest',{'war','~war.1'},nil,participant))
deliverIndexed()
assert(#alphaCommands==1 and bravoCommands[1]=='nearest')
assert(ipc.send(indexSender,'party','second','war.2'))
deliverIndexed()
assert(bravoCommands[2]=='second')
assert(ipc.send(indexSender,'all','except first','~war.1'))
deliverIndexed()
assert(#alphaCommands==1 and bravoCommands[3]=='except first' and indexLocal[1]=='except first')
assert(not ipc.send(indexSender,'zone','nobody',{'war.3','~war.1'}))
roster.party1_leader=bravo.id
assert(ipc.send(indexSender,'zone','leader first','war.1'))
deliverIndexed()
assert(#alphaCommands==1 and bravoCommands[4]=='leader first')
assert(ipc.send(indexSender,'zone','exclude self first','^war.1'))
deliverIndexed()
assert(#alphaCommands==1 and bravoCommands[5]=='exclude self first')
globals=nil
print('PASS: send indexes share party order, filter resolved recipients, and keep absent positive selectors empty')
