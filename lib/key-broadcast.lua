local broadcast = {}
local contextSend = require('./lib/context-send')
-- DirectInput key codes for the navigation controls and the toggle.
local keyByCode = {[1]='escape',[28]='enter',[156]='enter',
    [200]='up',[203]='left',[205]='right',[208]='down'}
local allowed = {escape=true,enter=true,up=true,left=true,right=true,down=true}
local toggleCode = 37 -- K
local mode, pressed, queue, suppressedUntil, nextTap

function broadcast.clearPressed()
    pressed = {}
end

function broadcast.reset()
    mode, queue, suppressedUntil, nextTap = nil, {}, {}, 0
    broadcast.clearPressed()
end

function broadcast.command(option, report, zoneOnly)
    if option == 'off' or (option == 'toggle' and mode) then
        mode = nil
    elseif option == 'on' or option == 'toggle' then
        mode = zoneOnly and 'zone' or 'global'
    elseif option ~= nil then
        report('Usage: gbt keybroadcast [on|off|toggle] [-zone]')
        return
    end
    if mode then
        local recipients = mode == 'zone' and 'other clients in this zone' or 'other clients everywhere'
        report('Key broadcast ON. Arrows, Enter, and Escape go to ' .. recipients ..
            '. Press Shift+Alt+K or Ctrl+Alt+K, or use //gbt kb off to stop.')
    else
        report('Key broadcast OFF. Press Shift+Alt+K for global or Ctrl+Alt+K for this zone.')
    end
end

function broadcast.tap(windower, key)
    local name = key:lower()
    if allowed[name] then suppressedUntil[name] = os.clock() + 0.25 end
    windower.send_command(('setkey %s down; wait 0.1; setkey %s up; wait 0.1;'):format(key,key))
end

function broadcast.tick(windower, now)
    if #queue == 0 or now < nextTap then return end
    local info = windower.ffxi.get_info()
    if not info or not info.logged_in or info.chat_open then
        queue = {}
        return
    end
    while #queue > 0 do
        local entry = table.remove(queue, 1)
        if not entry.zone or info.zone == entry.zone then
            nextTap = now + 0.25
            broadcast.tap(windower, entry.key)
            return
        end
    end
end

function broadcast.receive(windower, key, zone)
    if not allowed[key] then return end
    if zone then
        local info = windower.ffxi.get_info()
        if not info or info.zone ~= zone then return end
    end
    queue[#queue + 1] = {key=key, zone=zone}
    broadcast.tick(windower, os.clock())
end

function broadcast.keyboard(windower, report, dik, down, flags, blocked)
    local key = keyByCode[dik]
    if dik ~= toggleCode and not key then return end
    if not down then pressed[dik] = nil; return end
    if key and not mode then return end
    if blocked or not windower.has_focus() then return end
    if key and os.clock() < (suppressedUntil[key] or 0) then return end
    local modifiers = (flags or 0) % 32
    local hotkey = dik == toggleCode and (modifiers == 3 or modifiers == 6) -- Shift/Ctrl + Alt
    if pressed[dik] then return pressed[dik] == 'toggle' or nil end
    pressed[dik] = true
    local info = windower.ffxi.get_info()
    if not info or not info.logged_in or info.chat_open then return end
    if hotkey then
        pressed[dik] = 'toggle'
        broadcast.command('toggle', report, modifiers == 6)
        return true
    end
    if mode and key and modifiers == 0 then
        if mode == 'zone' then
            if info.zone and info.zone > 0 then
                local command = ('gbt sk -broadcast %s %d'):format(key, info.zone)
                contextSend.send(windower, 'zone', command, {'*', '~me'})
            end
        else
            windower.send_command('send @others gbt sk -broadcast ' .. key)
        end
    end
end

broadcast.reset()
return broadcast
