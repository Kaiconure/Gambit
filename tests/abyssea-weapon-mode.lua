local json=require('./lib/jsonlua')
local definitions={}
for _,color in ipairs({'red','blue'}) do
    local f=assert(io.open('actions/lib/abyssea/'..color..'-proc.json'))
    definitions[color]=json.parse(f:read('*a'));f:close()
end
local vars={abyssea={red_proc={_allowed=true},blue_proc={_allowed=true,all_ws={'Sword'}}}}
local enemyBusy,procConfig
local env={vars=vars,bt={id=200},arrayLength=function(value) return #value end,
    enemyActionInProgress=function() return enemyBusy end,
    abyssea={runRedProc=function(config) procConfig=config end,runBlueProc=function(config) procConfig=config end}}
local function runnable(action)
    for _,condition in ipairs(action.when) do
        local fn=assert(loadstring('return '..condition));setfenv(fn,env)
        if not fn() then return false end
    end
    return true
end
local function check(mode,red,blue)
    vars.abyssea.weapon_proc=mode
    assert(runnable(definitions.red.actions[3])==red)
    assert(runnable(definitions.blue.actions[4])==blue)
end
check('red',true,false);check('blue',false,true)
check('none',false,false);check(nil,false,false)
check('unexpected',false,false);check(false,false,false);check(123,false,false);check({},false,false)
for color,index in pairs({red=3,blue=4}) do
    local proc=vars.abyssea[color..'_proc']
    vars.abyssea.weapon_set_name='weapons.LOW'
    proc._weapon_set_name=vars.abyssea.weapon_set_name
    local fn=assert(loadstring(definitions[color].actions[index].commands[3]));setfenv(fn,env);fn()
    local active=assert(loadstring('return '..table.concat(procConfig.is_active,' and ')));setfenv(active,env)
    vars.abyssea.weapon_proc=color
    enemyBusy=true;assert(not active(procConfig))
    enemyBusy=false;assert(active(procConfig))
    vars.abyssea.weapon_set_name='weapons.HIGH'
    assert(not active(procConfig),'switching the shared set must cancel a queued request with unchanged gear')
    proc.weapon_set_name='weapons.LOW';assert(active(procConfig),'per-color set overrides the shared set')
    proc.weapon_set_name='weapons.HIGH';assert(not active(procConfig),'switching the per-color set must also cancel the request')
    proc._weapon_set_name='weapons.HIGH';fn();assert(active(procConfig),'a request using the new set is eligible')
    vars.abyssea.weapon_proc='none';assert(not active(procConfig))
end
for color,definition in pairs(definitions) do
    for _,fn in ipairs(definition.functions) do
        assert(fn.commands[1]=="setVar('vars.abyssea.weapon_proc', '"..color.."')")
    end
    assert(definition.vars['^abyssea'].weapon_proc=='none')
end
print('PASS: exclusive red/blue selection, harmless nil/none/unknown modes and manual mode selection')
