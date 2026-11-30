local broadcast = {}
-- DirectInput key codes for the navigation controls and the toggle.
local keyByCode = {[1]='escape',[28]='enter',[156]='enter',
    [200]='up',[203]='left',[205]='right',[208]='down'}
local allowed = {escape=true,enter=true,up=true,left=true,right=true,down=true}
local toggleCode = 37 -- K
local enabled, pressed, queue, suppressedUntil, nextTap

function broadcast.clearPressed()
    pressed = {}
end

function broadcast.reset()
    enabled, queue, suppressedUntil, nextTap = false, {}, {}, 0
    broadcast.clearPressed()
end

function broadcast.command(option, report)
    if option == 'on' or option == 'off' or option == 'toggle' then
        enabled = option == 'on' or (option == 'toggle' and not enabled)
    elseif option ~= nil then
        report('Usage: gbt keybroadcast [on|off|toggle]')
        return
    end
    if enabled then
        report('Key broadcast ON. Arrows, Enter, and Escape go to other clients. Press Shift+Alt+K or use //gbt kb off to stop.')
    else
        report('Key broadcast OFF. Press Shift+Alt+K or use //gbt kb on to start.')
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
    nextTap = now + 0.25
    broadcast.tap(windower, table.remove(queue,1))
end

function broadcast.receive(windower, key)
    if not allowed[key] then return end
    queue[#queue + 1] = key
    broadcast.tick(windower, os.clock())
end

function broadcast.keyboard(windower, report, dik, down, flags, blocked)
    local key = keyByCode[dik]
    if dik ~= toggleCode and not key then return end
    if not down then pressed[dik] = nil; return end
    if key and not enabled then return end
    if blocked or not windower.has_focus() then return end
    if key and os.clock() < (suppressedUntil[key] or 0) then return end
    local modifiers = (flags or 0) % 32
    local hotkey = dik == toggleCode and modifiers == 3 -- Shift + Alt
    if pressed[dik] then return pressed[dik] == 'toggle' or nil end
    pressed[dik] = true
    local info = windower.ffxi.get_info()
    if not info or not info.logged_in or info.chat_open then return end
    if hotkey then
        pressed[dik] = 'toggle'
        broadcast.command('toggle',report)
        return true
    end
    if enabled and key and modifiers == 0 then
        windower.send_command('send @others gbt sk -broadcast ' .. key)
    end
end

broadcast.reset()
return broadcast
