local store = require('./lib/store')
local res = {items={}, bags={}}
for id,name in pairs({[1]='Safe',[3]='Temporary',[4]='Locker',[5]='Satchel',[6]='Sack',
    [7]='Case',[8]='Wardrobe',[9]='Safe 2',[10]='Wardrobe 2',[11]='Wardrobe 3'}) do
    res.bags[id] = {en=name, api=name:lower():gsub(' ',''), access=({[1]=true,[4]=true,[9]=true})[id] and 'Mog House' or 'Everywhere'}
end
res.items[1] = {id=1,en='Beitetsu',enl='chunk of beitetsu',stack=99,category='General'}
for id,name in ipairs({'Amini Gapette +3','Amini Gapette','Amini Caban +1','Amini Caban +2'}) do
    res.items[id+1] = {id=id+1,en=name,category='Armor',level=99,jobs=2048,stack=1}
end
local function entry(id,n,status) return {id=id,count=n or 1,status=status or 0} end
local bags, limits, messages, queue, moves, sorts, info
local function reset(inventory)
    bags, limits, messages, queue, moves, sorts = {[0]=inventory}, {}, {}, {}, {}, {}
    info = {logged_in=true,zone=1}
    for id in pairs(res.bags) do bags[id]={} end
end
local api = {}
function api.get_info() return info end
function api.get_items(id) return bags[id] end
function api.get_bag_info(id)
    return {enabled=limits[id]~=nil, count=#bags[id], max=limits[id] or 0}
end
local function schedule(fn) queue[#queue+1]=fn end
function api.move_item(from,to,slot,n)
    moves[#moves+1]=to
    schedule(function()
        local src = bags[from][slot]
        assert(from==0 and src.status==0 and n<=src.count and #bags[to]<limits[to])
        table.insert(bags[to],entry(src.id,n))
        src.count=src.count-n
        if src.count==0 then table.remove(bags[from],slot) end
    end)
end
function api.stack_items(id)
    sorts[#sorts+1]=id
    schedule(function()
        local bag = bags[id]
        for i=#bag,2,-1 do
            for j=1,i-1 do
                if bag[j].id==bag[i].id then
                    local n=math.min(res.items[bag[j].id].stack-bag[j].count,bag[i].count)
                    bag[j].count,bag[i].count=bag[j].count+n,bag[i].count-n
                    if bag[i].count==0 then table.remove(bag,i); break end
                end
            end
        end
    end)
end
local function run(args)
    store.run(args,api,res,function(msg) messages[#messages+1]=msg end,schedule)
    while #queue>0 do table.remove(queue,1)() end
    return messages[#messages]
end
reset({entry(1,4)})
limits[5],limits[6],limits[7]=80,2,40
bags[6]={entry(1,37)}
assert(run({'-preview','beitetsu'}):find('41 total') and #moves==0 and #sorts==0)
assert(run({'Beitetsu'}):find('Stored 4'))
assert(#bags[0]==0 and #bags[6]==1 and bags[6][1].count==41 and sorts[1]==6)

reset({entry(1,99),entry(1,90)})
limits[6],limits[7]=2,5
bags[6]={entry(1,37)}
run({'-keep','10','chunk','of','beitetsu'})
assert(#bags[6]==2 and bags[6][1].count==99 and bags[6][2].count==99)
assert(bags[7][1].count==18 and bags[0][1].count==10)

reset({entry(2),entry(2,1,5)})
limits[8],limits[10],limits[11],limits[5]=70,15,2,80
bags[10],bags[11]={entry(4)},{entry(3)}
assert(run({'-preview','Amini Gapette +3'}):find('Wardrobe 3'))
limits[11]=nil
run({'Amini','Gapette','+3'})
assert(moves[1]==10 and #moves==1 and bags[0][1].status==5)
assert(run({'Amini Gapette +3'}):find('No movable'))

reset({entry(2)})
limits[3],limits[4],limits[8],limits[9]=80,5,80,10
assert(run({'-mh','Amini Gapette +3'}):find('Mog House') and #moves==0)
info.mog_house=true
assert(run({'-mh','-bag','wardrobe','Amini Gapette +3'}):find('No eligible'))
run({'-mh','Amini Gapette +3'})
assert(moves[1]==9 and sorts[1]==9)

res.items[6]={id=6,en='Abdhaljs Dust',enl='pinch of Abdhaljs dust',stack=99,category='General'}
res.items[7]={id=7,en='Abdhaljs Thread',enl='spool of Abdhaljs thread',stack=99,category='General'}
reset({entry(6,3),entry(7,8),entry(6,4),entry(1,10)})
limits[5],limits[6]=2,2
assert(run({'-keep','2','-preview','Abdhaljs*'}):find('6 Abdhaljs Thread in Sack'))
assert(#messages==2 and messages[1]:find('5 Abdhaljs Dust in Satchel') and #moves==0)
assert(run({'-preview','spool * thread'}):find('8 Abdhaljs Thread'))
assert(run({'-preview','*DUST'}):find('7 Abdhaljs Dust'))
assert(run({'-preview','Abdhaljs'}):find('No Inventory match'))
run({'-keep','2','abdhaljs*'})
assert(#bags[5]==1 and bags[5][1].count==5 and bags[6][1].count==6)
assert(bags[0][1].count==2 and bags[0][2].count==2 and bags[0][3].count==10)

reset({entry(1,3),entry(2),entry(3),entry(4,1,5)})
limits[5],limits[8],limits[10]=5,2,2
assert(run({'-preview','Amini*+3'}):find('Gapette +3',1,true))
run({'*'})
assert(#bags[5]==1 and #bags[8]==2 and #bags[10]==0 and #bags[0]==1)
assert(bags[0][1].status==5)

res.items[8]={id=8,en='Mog Pell (Red)',stack=1,category='General'}
res.items[9]={id=9,en='Mog Pell (Blue)',stack=1,category='General'}
reset({entry(8),entry(9)})
info.mog_house=true
limits[1],limits[5]=3,80
assert(run({'-mh','-preview','mog','pell*'}):find('in Safe'))
assert(#messages==2 and #moves==0)
assert(run({'mog','pell*','-preview'}):find('No Inventory match'))
assert(run({'-preview','mog','pell*','-keep','1'}):find('pell* -keep 1',1,true))
assert(run({'-bag','-preview','mog','pell*'}):find('Usage'))
assert(run({'-mh','-preview'}):find('Usage'))
assert(#moves==0)
run({'-mh','mog','pell*'})
assert(#bags[1]==2 and #bags[5]==0)

reset({entry(1,10)})
limits[5],limits[6],limits[7]=4,5,3
assert(run({'-preview','beitetsu'}):find('Sack'))
assert(run({'-bag','case','-preview','beitetsu'}):find('Case'))
local move=api.move_item
api.move_item=function() end
assert(run({'beitetsu'}):find('Transfer unconfirmed') and #sorts==0)
api.move_item=move
api.stack_items=function() end
bags[6]={entry(1,37)}
assert(run({'beitetsu'}):find('Stacking unconfirmed') and #moves==1)
print('PASS: store routing, tiers, reserves, sorting, overflow, locked items, Mog House and timeouts')
