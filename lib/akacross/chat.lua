-- Small chat/log facade for standalone mods that do not load functions.lua.
local M = { _VERSION = '0.1.0' }

M.colors = {
    grey = 0xC8C8C8,
    green = 0x6BE86B,
    yellow = 0xE8E86B,
    red = 0xE86B6B,
    blue = 0x6BB6E8,
}

function M.helpers(scriptName, shortName, opts)
    opts = opts or {}
    local available = opts.available or function()
        return type(isSampAvailable) == 'function' and isSampAvailable()
    end
    local send = opts.send or sampAddChatMessage
    local output = opts.log or print
    local label = tostring(shortName or scriptName or 'script'):upper()
    local display = tostring(scriptName or shortName or 'script')

    local function say(message, color)
        if not available() or type(send) ~= 'function' then return false end
        send(("{%06x}[%s]{FFFFFF} %s"):format(color or M.colors.grey, display, message), -1)
        return true
    end
    local function log(message)
        output(("[%s] %s"):format(label, message))
    end
    return say, log
end

return M
