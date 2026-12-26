-- Event placement and validation around the shared contribution-selection engine.
local actionSlots=require('./lib/action-slots')
local copy=require('./lib/variable-values').copy
local slots={}
function slots.new(rules,layouts,paths,warn,matchesRequired,compile,compileExpressions)
    local container,types,reserved={},{},{}
    for _,layout in ipairs(layouts) do
        local key=layout.section..'.'..layout.phase
        types[#types+1]=key
        container[key]=rules[layout.section][layout.phase]
        reserved[key..'.before']=true; reserved[key..'.after']=true
    end
    local directories,rank={},{}
    for _,path in ipairs(paths) do
        local directory=path:match('^(.*)/[^/]+$')
        if directory and not rank[directory] then
            directories[#directories+1]=directory
            rank[directory]=#directories
        end
    end
    local function priority(source)
        local rulePath=source:gsub('%.vars%.json$','.json')
        for index,directory in ipairs(directories) do
            if rulePath:sub(1,#directory+1)==directory..'/' then
                local specificity=0
                for position,path in ipairs(paths) do
                    if path==rulePath then specificity=position; break end
                end
                return index*(#paths+1)+specificity
            end
        end
        return (#directories+1)*(#paths+1)
    end
    local engine=actionSlots.new(container,priority,function(message)
        if warn then warn(message:gsub('No action slot','No event slot')) end
    end,matchesRequired,nil,true)
    local result={}
    local gateSequence=0
    function result.collect(document,path)
        if document.contributions==nil then return end
        local entries,ordered=require('./lib/contribution-entries').read(document.contributions,matchesRequired,function(message)
            if warn then warn(path..': '..message) end
        end,true)
        local definitions={}
        for _,value in ipairs(entries) do
            local name,actions=value.slot,value.actions
            assert(type(actions)=='table',path..': contributions require an actions array')
            for index in pairs(actions) do
                assert(type(index)=='number' and index>=1 and index%1==0 and index<=#actions,
                    path..': contribution actions must be a dense array')
            end
            local compiled={}
            local gate
            if value.when~=nil then
                gateSequence=gateSequence+1
                gate={id=gateSequence,source=path..':contributions['..tostring(name)..'].when',
                    conditions=compileExpressions(value.when,path..':contributions['..tostring(name)..'].when')}
            end
            for index,rule in ipairs(actions) do
                local item=compile(rule,path..':contributions['..tostring(name)..']['..index..']',true)
                if item then item._eventContributionGate=gate; compiled[#compiled+1]=item end
            end
            local definition=copy(value)
            definition.actions=compiled
            if ordered then definitions[#definitions+1]=definition
            else definition.slot=nil;definitions[name]=definition end
        end
        local ok,err=pcall(engine.collect,{contributions=definitions},path)
        assert(ok,path..': '..tostring(err))
    end
    function result.expand()
        local explicit={}
        for _,key in ipairs(types) do
            for _,item in ipairs(container[key]) do
                for _,entry in ipairs(actionSlots.names(item,true)) do
                    for _,name in ipairs(type(entry)=='table' and entry or {entry}) do
                        assert(not reserved[name],'Built-in event slot cannot be redeclared: '..name)
                        assert(not explicit[name],'Duplicate event slot: '..name)
                        explicit[name]=true
                    end
                end
            end
            table.insert(container[key],1,{slot=key..'.before'})
            container[key][#container[key]+1]={slot=key..'.after'}
        end
        engine.expand(types)
        for _,layout in ipairs(layouts) do
            local list={}
            for _,rule in ipairs(container[layout.section..'.'..layout.phase]) do
                if rule.id then
                    for index=#list,1,-1 do if list[index].id==rule.id then table.remove(list,index) end end
                end
                if not rule.disabled then
                    list[#list+1]={id=rule.id,source=rule.source,stop=rule.stop,
                        conditions=rule.conditions,commands=rule.commands,gate=rule._eventContributionGate}
                end
            end
            local grouped={}
            for _,rule in ipairs(list) do
                local previous=grouped[#grouped]
                if rule.gate and previous and previous.gate_id==rule.gate.id then
                    previous.rules[#previous.rules+1]=rule
                elseif rule.gate then
                    grouped[#grouped+1]={gate_id=rule.gate.id,conditions=rule.gate.conditions,
                        source=rule.gate.source,rules={rule}}
                else
                    grouped[#grouped+1]=rule
                end
            end
            rules[layout.section][layout.phase]=grouped
        end
        return container._availableSlots
    end
    return result
end
return slots
