local M={}

function M.source(source)
    if type(source)=='table' then
        local length,count=#source,0
        for key,line in pairs(source) do
            if type(key)~='number' or key%1~=0 or key<1 or key>length or type(line)~='string' then
                return nil,'Expected a dense array of Lua source lines'
            end
            count=count+1
        end
        if count~=length then return nil,'Expected a dense array of Lua source lines' end
        source=table.concat(source,'\n')
    elseif type(source)~='string' then
        return nil,'Expected a Lua source string or an array of lines'
    end
    return source
end

function M.compile(source,label)
    local normalized,err=M.source(source)
    if not normalized then return nil,err end
    local fn,message=loadstring(normalized,label)
    return fn,message,normalized
end

return M
