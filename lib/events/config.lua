local profiling=require('./lib/load-profile')
-- Select one event file and compile it independently of normal action imports.
local copy=require('./lib/variable-values').copy
local factory=require('./lib/execution-factory')
local variableLoader=require('./lib/variable-loader')
local importDocuments=require('./lib/events/imports')
local eventSlots=require('./lib/events/slots')
local Config={kinds={'spells','job_abilities','weapon_skills','pet_abilities'},phases={'pre','mid','post'}}
local statusCategories=require('./lib/events/statuses').categories
local sections={'spells','job_abilities','weapon_skills','pet_abilities','zones','loading','buffs','texts','enemy_spells','enemy_abilities','party_weapon_skills'}
for _,category in ipairs(statusCategories) do sections[#sections+1]='statuses.'..category end
local function phases(kind)
    if kind=='party_weapon_skills' then return {'post'} end
    if kind=='loading' then return {'actions'} end
    if kind=='buffs' then return {'added','removed'} end
    if kind=='texts' then return {'received'} end
    if kind=='enemy_spells' or kind=='enemy_abilities' then return {'pre','post'} end
    return (kind=='zones' or kind:match('^statuses%.')) and {'enter','leave'} or Config.phases
end
local function array(value,label)
    assert(type(value)=='table',label..' must be an array')
    for key in pairs(value) do
        assert(type(key)=='number' and key>=1 and key%1==0 and key<=#value,label..' must be a dense array')
    end
    return value
end
local function expressions(value,label)
    if value==nil then return {} end
    if type(value)=='string' then value={value} end
    local result={}
    for _,code in ipairs(array(value,label)) do
        assert(type(code)=='string' and code:match('%S'),label..' requires nonempty strings')
        local ok,fn=pcall(factory.get,code)
        assert(ok,label..': '..tostring(fn))
        result[#result+1]={code=code,fn=fn}
    end
    return result
end
local function compileRule(rule,label,contributed,sourcePath)
    assert(type(rule)=='table',label..': rule must be an object')
    if rule.slot~=nil or rule.slots~=nil then
        assert(not contributed,label..': contributions cannot contain slots')
        for key in pairs(rule) do
            assert(key=='slot' or key=='slots' or key=='comment' or key=='actions',label..': unsupported slot field')
        end
        local actions
        if rule.actions~=nil then
            actions={}
            for index,child in ipairs(array(rule.actions,label..'.actions')) do
                local item=compileRule(child,label..'.actions['..index..']',true,sourcePath)
                if item then actions[#actions+1]=item end
            end
        end
        return {slot=copy(rule.slot),slots=copy(rule.slots),source=label,actions=actions,_slotSource=sourcePath}
    end
    assert(rule.id==nil or (type(rule.id)=='string' and rule.id:match('%S')),label..': invalid rule id')
    assert(rule.disabled==nil or type(rule.disabled)=='boolean',label..': invalid disabled flag')
    assert(rule.stop==nil or type(rule.stop)=='boolean',label..': invalid stop flag')
    local commentOnly=rule.comment~=nil
    for key in pairs(rule) do
        assert(key=='id' or key=='when' or key=='commands' or key=='command_lua' or key=='disabled' or key=='stop'
            or key=='comment' or (contributed and key=='priority'),label..': unsupported rule key '..tostring(key))
        if key~='comment' then commentOnly=false end
    end
    if commentOnly then return end
    local commands=not rule.disabled and expressions(rule.commands,label..'.commands') or {}
    if not rule.disabled and rule.command_lua~=nil then
        local fn,message,source=require('./lib/command-lua').compile(rule.command_lua,'='..label..'.command_lua')
        assert(fn,label..'.command_lua: '..tostring(message))
        table.insert(commands,1,{fn=fn,code=source,isLua=true})
    end
    return {id=rule.id,source=label,stop=rule.stop,disabled=rule.disabled,priority=rule.priority,
        conditions=not rule.disabled and expressions(rule.when,label..'.when') or {},
        commands=commands}
end
function Config.load(paths,read,warn,matchesRequired,entryName,sourceRank)
    local result={vars={},rules={},files={},vars_files={}}
    local inlineVars={}
    local layouts={}
    for _,kind in ipairs(sections) do
        result.rules[kind]={}
        for _,phase in ipairs(phases(kind)) do
            result.rules[kind][phase]={}
            layouts[#layouts+1]={section=kind,phase=phase}
        end
    end
    local slots=eventSlots.new(result.rules,layouts,paths,warn,matchesRequired,compileRule,expressions)
    profiling.start('event import discovery/read')
    local documents,selectedPath=importDocuments(paths,read,entryName)
    profiling.stop('event import discovery/read')
    profiling.start('event rule validation/compile')
    result.path=selectedPath
    for _,entry in ipairs(documents) do
        local path,document=entry.path,entry.document
        do
            assert(type(document)=='table',path..': expected an object')
            for key in pairs(document) do
                assert(key=='vars' or key=='imports' or key=='statuses' or key=='contributions' or (result.rules[key] and not key:find('%.')),
                    path..': unsupported key '..tostring(key))
            end
            if document.statuses~=nil then
                assert(type(document.statuses)=='table',path..': statuses must be an object')
                for category in pairs(document.statuses) do
                    assert(result.rules['statuses.'..tostring(category)],path..': unsupported status category '..tostring(category))
                end
            end
            if document.vars then
                assert(type(document.vars)=='table',path..': vars must be an object')
                for key in pairs(document.vars) do assert(type(key)=='string',path..': vars keys must be names') end
                inlineVars[#inlineVars+1]={vars=copy(document.vars),path=path}
            end
            result.files[#result.files+1]=path
            slots.collect(document,path)
            for _,kind in ipairs(sections) do
                local section=document[kind]
                local category=kind:match('^statuses%.(.+)$')
                if category then section=document.statuses and document.statuses[category] end
                if section then
                    assert(type(section)=='table',path..': '..kind..' must be an object')
                    local observational=kind=='zones' or kind=='loading' or kind=='buffs' or kind=='texts'
                        or kind=='enemy_spells' or kind=='enemy_abilities' or kind=='party_weapon_skills' or category~=nil
                    assert(not observational or section.use_equipment_snapshot==nil,
                        path..': '..kind..' does not support use_equipment_snapshot')
                    assert(section.use_equipment_snapshot==nil or type(section.use_equipment_snapshot)=='boolean',
                        path..': '..kind..'.use_equipment_snapshot must be a boolean')
                    if section.use_equipment_snapshot~=nil then
                        result.rules[kind].use_equipment_snapshot=section.use_equipment_snapshot
                    end
                    for phase in pairs(section) do
                        assert(result.rules[kind][phase]~=nil or (not observational and phase=='use_equipment_snapshot'),path..': unknown phase '..tostring(phase))
                    end
                    for _,phase in ipairs(phases(kind)) do
                        for index,rule in ipairs(array(section[phase] or {},path..':'..kind..'.'..phase)) do
                            local list=result.rules[kind][phase]
                            local item=compileRule(rule,path..':'..kind..'.'..phase..'['..index..']',nil,path)
                            if item then list[#list+1]=item end
                        end
                    end
                end
            end
        end
    end
    -- Preserve discovery order within a namespace; namespace proximity breaks
    -- equal-priority ties independently of when imported vars are discovered.
    profiling.stop('event rule validation/compile')
    local variables=variableLoader.new(warn,sourceRank)
    profiling.start('event variable files/merges')
    local variablePaths,seenVariables={},{}
    local importedVariableModules={}
    for _,entry in ipairs(documents) do importedVariableModules[entry.path]=true end
    local function addVariables(path)
        if not seenVariables[path] then
            seenVariables[path]=true
            variablePaths[#variablePaths+1]=path
        end
    end
    for _,candidate in ipairs(paths) do
        if candidate:match('%.json$') then
            addVariables((candidate:gsub('%.json$','.vars.json')))
            -- Shared configuration remains additive, independent of which
            -- entry point is selected. It is not a rule-file fallback.
            if candidate:match('/%(all%)%.json$') then
                addVariables((candidate:gsub('/%(all%)%.json$','/common.vars.json')))
            end
        end
    end
    for _,path in ipairs(variablePaths) do
        local document
        document=read(path)
        if document~=nil then
            assert(type(document)=='table',path..': expected an object')
            for key in pairs(document) do
                assert(key=='vars' or key=='contributions' or key=='imports',
                    path..': vars files only support vars, imports, and contributions')
            end
            assert(document.vars~=nil or document.contributions~=nil or document.imports~=nil,
                path..': vars files require vars, imports, or contributions')
            if document.imports~=nil then
                assert(type(document.imports)=='table',path..': imports must be an array')
                for key,name in pairs(document.imports) do
                    assert(type(key)=='number' and key>=1 and key%1==0 and key<=#document.imports
                        and type(name)=='string',path..': imports must be a dense string array')
                end
                for _,name in ipairs(document.imports) do
                    local imported=importDocuments(paths,read,name)
                    assert(#imported>0,path..': event variable import not found: '..name)
                    for _,entry in ipairs(imported) do
                        if not importedVariableModules[entry.path] then
                            importedVariableModules[entry.path]=true
                            local module=entry.document
                            for key in pairs(module) do
                                assert(key=='vars' or key=='imports' or key=='contributions',
                                    entry.path..': event variable imports must be contribution modules; unsupported key '..tostring(key))
                            end
                            if module.vars~=nil then
                                assert(type(module.vars)=='table',entry.path..': vars must be an object')
                                variables.merge(result.vars,module.vars,entry.path)
                            end
                            slots.collect(module,entry.path)
                            result.files[#result.files+1]=entry.path
                        end
                    end
                end
            end
            if document.vars~=nil then
                assert(type(document.vars)=='table',path..': vars must be an object')
                for key in pairs(document.vars) do assert(type(key)=='string',path..': vars keys must be names') end
                variables.merge(result.vars,document.vars,path)
            end
            slots.collect(document,path)
            result.vars_files[#result.vars_files+1]=path
        end
    end
    for index=#inlineVars,1,-1 do
        local entry=inlineVars[index]
        variables.merge(result.vars,entry.vars,entry.path,-1)
    end
    profiling.stop('event variable files/merges')
    profiling.start('event slot expansion')
    result.available_slots=slots.expand()
    profiling.stop('event slot expansion')
    local reactionDebug=result.vars.reactions and result.vars.reactions.debug
    assert(reactionDebug==nil or type(reactionDebug)=='boolean','reactions.debug must be boolean')
    result.faceAwaySource=result.vars.reactions and result.vars.reactions.face_away
    result.faceAwayStockSource=result.vars.reactions and result.vars.reactions.stock_face_away
    result.faceAwayStockEnabled=not result.vars.reactions or result.vars.reactions.stock_face_away_enabled~=false
    profiling.start('reaction rule compile')
    result.faceAwayRules,result.targetRules=require('./lib/reaction-rules').compile(result.faceAwaySource,
        result.faceAwayStockEnabled and result.faceAwayStockSource or nil)
    profiling.stop('reaction rule compile')
    return result
end
return Config
