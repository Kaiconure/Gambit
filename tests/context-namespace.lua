local file=assert(io.open('lib/action-context.lua'))
local source=file:read('*a'); file:close()
local fields=assert(source:match('gambit = ({.-\n        }),'))
local current='boss/vagary'
local env={globals={},settings={},require=require,getTargetStrategy=function()return 'nearest'end,
    settingsPaths={getLoadedNamespace=function() return current end}}
local context=assert(loadstring('return '..fields)); setfenv(context,env)
local Config=require('./lib/ux/status-config')
local line
for _,entry in ipairs(Config.defaults.tracking.sets.default) do
    for _,expression in ipairs(entry.expression) do
        if expression:find('gambit.namespace',1,true) then line=expression end
    end
end
local display=assert(loadstring('return '..assert(line)))
local function actionsLine()
    local gambit=context()
    gambit.entrypoint_relative='actions/sam.json'
    setfenv(display,{gambit=gambit,format=string.format,color_text=function(s)return s end})
    return display()
end
assert(actionsLine()=='  Actions: boss/vagary→actions/sam.json')
current=nil
assert(actionsLine()=='  Actions: global→actions/sam.json')
print('PASS: loaded namespace context and default tracking fallback')
