script_name("sensitivity")
script_description("Look speed while walking and while aiming.")
script_version("0.4.0")
script_authors("akacross")
script_url("https://akacross.net/")

--[[
    sensitivity - two look speeds: walking, and aiming.

    Normal is how fast the camera looks when you are not aiming. Aiming is
    how fast it looks while ADS / RMB. 1.00 is the game's own speed. A per-gun
    row, when ticked, replaces Aiming for that gun only.

    These are independent. Aiming 0.50 is half speed while aimed - it is not
    multiplied by Normal. 0.2.x stored CS2-style ratios (ADS = Normal x Zoom);
    schema 3 converted those back to the speed you actually felt.

    The slider track windows around the current value so it does not skip
    steps. Hover and scroll to nudge; Shift is finer. The track width follows
    the nudge step, so there is no separate "Track" control.

    Input is akacross.pad.scaleMouseDelta (per-frame look delta). The
    options-menu accel pair is never written.

    Config lives in config/sens/.
]]

local thisScriptRef = thisScript()
local scriptName    = thisScriptRef.name
local scriptVersion = tostring(thisScriptRef.version or '')
if scriptVersion == '' then scriptVersion = '0.4.0' end
local shortName     = "sensitivity"

local terminating = false

-- ---------------------------------------------------------------------------
-- Dependencies
-- ---------------------------------------------------------------------------
local REQUIRED = {
    {'moonloader',      'lib/moonloader.lua'},
    {'ffi',             'ffi (LuaJIT)'},
    {'akacross.pad',    'lib/akacross/pad.lua'},
    {'akacross.config', 'lib/akacross/config.lua'},
}

local mods = {}
for _, dep in ipairs(REQUIRED) do
    local ok, mod = pcall(require, dep[1])
    if not ok or (type(mod) ~= 'table' and type(mod) ~= 'function') then
        print(("[%s] cannot start - %s is missing or broken: %s")
            :format(shortName:upper(), dep[2], tostring(mod)))
        return
    end
    mods[dep[1]] = mod
end

local ffi     = mods['ffi']
local pad     = mods['akacross.pad']
local configM = mods['akacross.config']

local UI_MODULES = {
    {'imgui',     'mimgui'},
    {'scaleM',    'akacross.scale'},
    {'windowM',   'akacross.window'},
    {'cursorM',   'akacross.cursor'},
    {'styleM',    'akacross.style'},
    {'keybindsM', 'akacross.keybinds'},
    {'interfaceM', 'akacross.interface'},
    {'imguiF',    'akacross.imgui_funcs'},
}
local ui = {}
local hasUI = true
for _, entry in ipairs(UI_MODULES) do
    local ok, mod = pcall(require, entry[2])
    if not ok or type(mod) ~= 'table' then
        hasUI = false
        break
    end
    ui[entry[1]] = mod
end
if not hasUI then
    ui = {}
    print(("[%s] no settings window (the shared UI libraries are not installed); commands still work")
        :format(shortName:upper()))
end

pcall(require, 'akacross.functions')

local PRESS_LOCAL = {
    KeyDown = isKeyDown,
    KeyJustPressed = isKeyJustPressed,
    KeyPressed = wasKeyPressed,
    KeyReleased = wasKeyReleased,
}
local function chordDown(bind)
    if type(keycheck) == 'function' then return keycheck(bind) end
    if not bind.Types or not bind.Keys or #bind.Keys == 0 then return false end
    for i = 1, #bind.Keys do
        local press = PRESS_LOCAL[bind.Types[i]]
        if not press or not press(bind.Keys[i]) then return false end
    end
    return true
end

-- ---------------------------------------------------------------------------
-- Chat helper
-- ---------------------------------------------------------------------------
local CLR_GREY   = 0xC8C8C8
local CLR_GREEN  = 0x6BE86B
local CLR_YELLOW = 0xE8E86B
local CLR_RED    = 0xE86B6B
local CLR_BLUE   = 0x6BB6E8

local function say(message, color)
    if type(isSampAvailable) ~= 'function' or not isSampAvailable() then return end
    sampAddChatMessage(("{%06x}[%s]{FFFFFF} %s"):format(color or CLR_GREY, scriptName, message), -1)
end

local function log(message)
    print(("[%s] %s"):format(shortName:upper(), message))
end

-- ---------------------------------------------------------------------------
-- Weapons / ranges
-- ---------------------------------------------------------------------------
--[[
    Per-gun rows replace Aiming for that gun only. Unticked = use Aiming.
]]
local WEAPONS = {
    {key = 'sniper',  name = 'Sniper Rifle', row = '3  Sniper Rifle', hint = 'Country rifle and sniper rifle. Hold 3 + arrows to adjust.'},
    {key = 'deagle',  name = 'Desert Eagle', row = '4  Desert Eagle', hint = 'Desert Eagle only. Hold 4 + arrows to adjust.'},
    {key = 'shotgun', name = 'Shotgun',      row = '5  Shotgun',      hint = 'Pump and combat shotgun. Not sawed-off. Hold 5 + arrows to adjust.'},
    {key = 'ar',      name = 'AK / M4',      row = '6  AK / M4',      hint = 'AK-47 and M4. Hold 6 + arrows to adjust.'},
    {key = 'smg',     name = 'SMG',          row = '7  SMG',          hint = 'Micro Uzi, MP5, Tec-9. Hold 7 + arrows to adjust.'},
    {key = 'sawn',    name = 'Sawed-Off',    row = '8  Sawed-Off',    hint = 'Sawed-off shotgun. Hold 8 + arrows to adjust.'},
}

local WEAPON_GROUP = {
    [33] = 'sniper', [34] = 'sniper',
    [24] = 'deagle',
    [25] = 'shotgun', [27] = 'shotgun',
    [30] = 'ar',     [31] = 'ar',
    [28] = 'smg',    [29] = 'smg', [32] = 'smg',
    [26] = 'sawn',
}

local ADS_CAM = {}
for _, m in ipairs({5, 7, 8, 34, 39, 40, 41, 42, 45, 46, 49, 51, 52, 53, 55, 65}) do
    ADS_CAM[m] = true
end

local SENS_MIN, SENS_MAX = 0.01, 8.00
local ZOOM_MIN, ZOOM_MAX = 0.01, 3.00
local APPLIED_MIN, APPLIED_MAX = 0.01, 8.00
local STEP_MIN, STEP_MAX = 0.001, 0.25
local UI_SCALE_MIN, UI_SCALE_MAX = 0.5, 2.0
local DPI_MIN, DPI_MAX = 100, 6400

local function clampRange(v, lo, hi, fallback)
    if type(v) ~= 'number' or v ~= v then return fallback or lo end
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function clampSens(v) return clampRange(v, SENS_MIN, SENS_MAX, 1.0) end
local function clampZoom(v) return clampRange(v, ZOOM_MIN, ZOOM_MAX, 1.0) end
local function clampApplied(v) return clampRange(v, APPLIED_MIN, APPLIED_MAX, 1.0) end
local function clampStep(v) return clampRange(v, STEP_MIN, STEP_MAX, 0.01) end
local function clampUiScale(v) return clampRange(v, UI_SCALE_MIN, UI_SCALE_MAX, 1.0) end
local function clampDpi(v)
    v = math.floor((tonumber(v) or 800) + 0.5)
    return clampRange(v, DPI_MIN, DPI_MAX, 800)
end

local function snapToStep(v, step)
    if not step or step <= 0 then return v end
    return math.floor(v / step + 0.5 + 1e-9) * step
end

local function stepDecimals(step)
    if step < 0.0015 then return 4 end
    if step < 0.015 then return 3 end
    return 2
end

local function weaponByKey(key)
    for i = 1, #WEAPONS do
        if WEAPONS[i].key == key then return WEAPONS[i], i end
    end
end

-- ---------------------------------------------------------------------------
-- Config
-- ---------------------------------------------------------------------------
Settings = {
    Enable  = ffi.new('bool[1]', true),
    step    = ffi.new('float[1]', 0.01),
    uiScale = ffi.new('float[1]', 1.0),
    dpi     = ffi.new('int[1]', 800),
    schema  = ffi.new('int[1]', 4),
}

Multipliers = {
    global  = ffi.new('float[1]', 1.00), -- Normal look
    zoom    = ffi.new('float[1]', 1.00), -- Aiming look (absolute, not a ratio)
    sniper  = ffi.new('float[1]', 1.00),
    deagle  = ffi.new('float[1]', 1.00),
    shotgun = ffi.new('float[1]', 1.00),
    ar      = ffi.new('float[1]', 1.00),
    smg     = ffi.new('float[1]', 1.00),
    sawn    = ffi.new('float[1]', 1.00),
}

Overrides = {
    sniper  = ffi.new('bool[1]', false),
    deagle  = ffi.new('bool[1]', false),
    shotgun = ffi.new('bool[1]', false),
    ar      = ffi.new('bool[1]', false),
    smg     = ffi.new('bool[1]', false),
    sawn    = ffi.new('bool[1]', false),
}

Keybinds = {
    Menu = {Toggle = ffi.new('bool[1]', true), Keys = {VK_F6}, Types = {'KeyPressed'}},
    -- Releases akacross.cursor while the menu stays open, so you can feel
    -- the live multiplier without closing the panel. Recapture with the
    -- same key, or by closing and reopening.
    Look = {Toggle = ffi.new('bool[1]', true), Keys = {VK_F7}, Types = {'KeyPressed'}},
}

-- Test-look normally yields both capabilities to GTA. Chat temporarily takes
-- them back so the open panel does not become inert while the user is typing.
local holdCursor = ffi.new('bool[1]', true)
local menuInteractive = ffi.new('bool[1]', true)

local function chatInputActive()
    if type(sampIsChatInputActive) ~= 'function' then return false end
    local ok, active = pcall(sampIsChatInputActive)
    return ok and active and true or false
end

local function updateMenuInteraction()
    menuInteractive[0] = holdCursor[0] or chatInputActive()
end

local function captureBindDefaults(binds)
    local out = {}
    for name, bind in pairs(binds) do
        local keys, types = {}, {}
        for i, v in ipairs(bind.Keys) do keys[i] = v end
        for i, kind in ipairs(bind.Types) do types[i] = kind end
        out[name] = {Keys = keys, Types = types}
    end
    return out
end
local DEFAULT_BINDS = captureBindDefaults(Keybinds)

local function restoreDefaultKeybinds()
    for name, def in pairs(DEFAULT_BINDS) do
        local bind = Keybinds[name]
        if bind then
            bind.Keys, bind.Types = {}, {}
            for i, key in ipairs(def.Keys) do bind.Keys[i] = key end
            for i, kind in ipairs(def.Types) do bind.Types[i] = kind end
        end
    end
end

local screenRes, mousePos, windows
if hasUI then
    local sw, sh = getScreenResolution()
    screenRes = ui.imgui.ImVec2(sw, sh)
    mousePos  = ui.imgui.ImVec2(0, 0)
    Windows = {
        positions = {Settings = ui.imgui.ImVec2(sw / 2, sh / 2)},
        states    = {Settings = ffi.new('bool[1]', false)},
    }
end

local function fileReadable(path)
    local f = io.open(path, 'r')
    if not f then f = io.open((path:gsub('\\', '/')), 'r') end
    if not f then return false end
    f:close()
    return true
end

local function readFile(path)
    local f = io.open(path, 'r')
    if not f then f = io.open((path:gsub('\\', '/')), 'r') end
    if not f then return nil end
    local body = f:read('*a')
    f:close()
    return body
end

local cfg = configM.open('sens')
cfg:register('settings', Settings)
cfg:register('multipliers', Multipliers)
cfg:register('overrides', Overrides)
cfg:register('keybinds', Keybinds, {clear = function(t, raw)
    for name, bind in pairs(t) do
        if type(bind) == 'table' and raw:find('"' .. name .. '"', 1, true) then
            bind.Keys, bind.Types = {}, {}
        end
    end
end})
if hasUI then cfg:register('windows', Windows) end

local hadJson = fileReadable(cfg.dir .. 'settings.json')
    or fileReadable(cfg.dir .. 'multipliers.json')
local settingsRaw = readFile(cfg.dir .. 'settings.json') or ''
local fileHasSchema = settingsRaw:find('"schema"', 1, true) ~= nil
local fileHasSpan = settingsRaw:find('"span"', 1, true) ~= nil

cfg:load()

if hasUI then Windows.states.Settings[0] = false end

local function enableAllOverrides()
    for i = 1, #WEAPONS do Overrides[WEAPONS[i].key][0] = true end
end

local function migrateIni()
    local ok, inicfg = pcall(require, 'inicfg')
    if not ok or type(inicfg) ~= 'table' or type(inicfg.load) ~= 'function' then
        return false
    end
    local c = inicfg.load(nil, 'sens')
    if type(c) ~= 'table' or type(c.main) ~= 'table' then return false end
    local m = c.main
    local function num(v, fallback)
        v = tonumber(v)
        return v or fallback
    end
    Multipliers.global[0]  = clampSens(num(m.global,  1.00))
    Multipliers.zoom[0]    = clampZoom(num(m.sniper,  0.50)) -- 1.5 had no "aiming"; sniper is the usual ADS
    Multipliers.sniper[0]  = clampZoom(num(m.sniper,  0.50))
    Multipliers.deagle[0]  = clampZoom(num(m.deagle,  0.50))
    Multipliers.shotgun[0] = clampZoom(num(m.shotgun, 0.50))
    Multipliers.ar[0]      = clampZoom(num(m.ar,      0.50))
    Multipliers.smg[0]     = clampZoom(num(m.smg,     0.50))
    Multipliers.sawn[0]    = clampZoom(num(m.sawn,    0.50))
    Settings.step[0]       = clampStep(num(m.step, 0.01))
    enableAllOverrides()
    Settings.schema[0] = 4
    log("migrated config/sens.ini")
    return true
end

--[[
    schema 2 stored CS2 ratios (felt ADS = Normal x Zoom). schema 3 stores
    the felt speed itself. Multiply through so what you had is what you keep.
    schema 1 / no schema was already absolute.
]]
local function relativeToFelt()
    local hip = clampSens(Multipliers.global[0])
    Multipliers.global[0] = hip
    Multipliers.zoom[0] = clampZoom(hip * Multipliers.zoom[0])
    for i = 1, #WEAPONS do
        local key = WEAPONS[i].key
        Multipliers[key][0] = clampZoom(hip * Multipliers[key][0])
    end
end

Settings.span = nil

if not hadJson and migrateIni() then
    cfg:save()
elseif hadJson then
    local changed = fileHasSpan or not fileHasSchema or Settings.schema[0] < 4
    if fileHasSchema and Settings.schema[0] == 2 then
        relativeToFelt()
        log("converted CS2 ratios to independent Normal / Aiming speeds")
        changed = true
    end
    if not fileHasSchema or Settings.schema[0] < 4 then Settings.schema[0] = 4 end
    if changed then cfg:save() end
end

local configSanitized = false
local function sanitize(cdata, value)
    if cdata[0] == value then return end
    cdata[0] = value
    configSanitized = true
end

sanitize(Multipliers.global, clampSens(Multipliers.global[0]))
sanitize(Multipliers.zoom, clampZoom(Multipliers.zoom[0]))
sanitize(Settings.step, clampStep(Settings.step[0]))
sanitize(Settings.uiScale, clampUiScale(Settings.uiScale[0]))
sanitize(Settings.dpi, clampDpi(Settings.dpi[0]))
for i = 1, #WEAPONS do
    local value = Multipliers[WEAPONS[i].key]
    sanitize(value, clampZoom(value[0]))
end
if configSanitized then cfg:save() end

local anyBound = false
for _, bind in pairs(Keybinds) do
    if #bind.Keys > 0 then anyBound = true break end
end
if not anyBound then
    restoreDefaultKeybinds()
    cfg:save('keybinds')
    log("every keybind was empty on load; shipped chords restored")
end

local cfgDirty = 0
local function markDirty() cfgDirty = os.clock() end

local function saveConfig()
    cfgDirty = 0
    cfg:save()
end

local function flushCfg()
    if cfgDirty == 0 then return end
    saveConfig()
end

local keybindWatch = {}
for name, bind in pairs(Keybinds) do
    local watch = {toggle = bind.Toggle[0], keys = {}, types = {}}
    for i, value in ipairs(bind.Keys) do watch.keys[i] = value end
    for i, value in ipairs(bind.Types) do watch.types[i] = value end
    keybindWatch[name] = watch
end

local windowPosX = hasUI and Windows.positions.Settings.x or 0
local windowPosY = hasUI and Windows.positions.Settings.y or 0

local function watchConfigEdits()
    local changed = false
    for name, bind in pairs(Keybinds) do
        local watch = keybindWatch[name]
        local bindChanged = false
        if watch.toggle ~= bind.Toggle[0]
            or #watch.keys ~= #bind.Keys or #watch.types ~= #bind.Types then
            bindChanged = true
        else
            for i = 1, #bind.Keys do
                if watch.keys[i] ~= bind.Keys[i] then
                    bindChanged = true
                    break
                end
            end
            if not bindChanged then
                for i = 1, #bind.Types do
                    if watch.types[i] ~= bind.Types[i] then
                        bindChanged = true
                        break
                    end
                end
            end
        end
        if bindChanged then
            changed = true
            watch.toggle = bind.Toggle[0]
            for i = #watch.keys, 1, -1 do watch.keys[i] = nil end
            for i = #watch.types, 1, -1 do watch.types[i] = nil end
            for i, value in ipairs(bind.Keys) do watch.keys[i] = value end
            for i, value in ipairs(bind.Types) do watch.types[i] = value end
        end
    end
    if hasUI then
        local pos = Windows.positions.Settings
        if pos.x ~= windowPosX or pos.y ~= windowPosY then
            windowPosX, windowPosY = pos.x, pos.y
            changed = true
        end
    end
    if changed then markDirty() end
end

-- ---------------------------------------------------------------------------
-- Camera / weapon / aiming
-- ---------------------------------------------------------------------------
local CAM_ACTIVE = 0xB6F081
local CAM_MODE_0 = 0xB6F1A8
local CAM_STRIDE = 0x238
local CAM_MIRROR = 0x8CC388
local MAX_CAMS   = 3

local function readCameraMode()
    local index = ffi.cast('uint8_t*', CAM_ACTIVE)[0]
    if index < MAX_CAMS then
        return ffi.cast('int16_t*', CAM_MODE_0 + index * CAM_STRIDE)[0]
    end
    return ffi.cast('int32_t*', CAM_MIRROR)[0]
end

local function cameraMode()
    if MOONDEV then return nil end
    local ok, value = pcall(readCameraMode)
    if not ok or type(value) ~= 'number' or value < 0 then return nil end
    return value
end

local function heldWeapon()
    if MOONDEV then return 0 end
    if type(doesCharExist) ~= 'function' or not doesCharExist(PLAYER_PED) then
        return 0
    end
    local ok, weapon = pcall(getCurrentCharWeapon, PLAYER_PED)
    return (ok and weapon) or 0
end

local function isAiming()
    local mode = cameraMode()
    if mode and ADS_CAM[mode] then return true end
    local ok, mouse = pcall(pad.getMouse)
    return ok and mouse ~= nil and mouse.rmb ~= 0
end

--[[
    liveId is which row the menu should mark:
      'hip'   walking
      'zoom'  aiming, no per-gun row for this weapon
      key     aiming with that gun's row ticked
]]
local liveState = {}
local function liveInfo()
    local info = liveState
    local hip = Multipliers.global[0]
    local ads = isAiming()
    local gun = heldWeapon()
    local key = WEAPON_GROUP[gun]
    local usingOverride = ads and key ~= nil and Overrides[key][0] == true
    local aim = usingOverride and Multipliers[key][0] or Multipliers.zoom[0]
    local mul = ads and aim or hip
    if not Settings.Enable[0] then mul = 1 end
    info.hip = hip
    info.zoom = aim
    info.mul = clampApplied(mul)
    info.ads = ads
    info.gun = gun
    info.key = key
    info.usingOverride = usingOverride
    info.liveId = ads and (usingOverride and key or 'zoom') or 'hip'
    return info
end

local function liveMul()
    local mul = Multipliers.global[0]
    if isAiming() then
        local key = WEAPON_GROUP[heldWeapon()]
        mul = key and Overrides[key][0] and Multipliers[key][0] or Multipliers.zoom[0]
    end
    if not Settings.Enable[0] then mul = 1 end
    return clampApplied(mul)
end

local scaleDelta = pad.scaleMouseDelta
if type(scaleDelta) ~= 'function' then
    scaleDelta = function(mul)
        if type(mul) ~= 'number' or mul ~= mul or mul == 1 then return end
        local ok, mouse = pcall(pad.getMouse)
        if not ok or not mouse then return end
        if mouse.x ~= 0 then mouse.x = mouse.x * mul end
        if mouse.y ~= 0 then mouse.y = mouse.y * mul end
    end
end

local function applyMouse()
    if terminating then return end
    scaleDelta(liveMul())
end

-- ---------------------------------------------------------------------------
-- Number-key adjuster (hold 1-8 + left/right)
-- ---------------------------------------------------------------------------
-- 1 = Normal, 2 = Aiming, 3-8 = per-gun (ticks the row on).
local ADJUST = {
    {vk = VK_1, kind = 'hip'},
    {vk = VK_2, kind = 'aim'},
    {vk = VK_3, kind = 'weapon', key = 'sniper'},
    {vk = VK_4, kind = 'weapon', key = 'deagle'},
    {vk = VK_5, kind = 'weapon', key = 'shotgun'},
    {vk = VK_6, kind = 'weapon', key = 'ar'},
    {vk = VK_7, kind = 'weapon', key = 'smg'},
    {vk = VK_8, kind = 'weapon', key = 'sawn'},
}

local lastAdj = 0
local ADJ_EVERY = 0.08

local function inputBusy()
    if type(checkChatDialogScoreboardConsolePause) == 'function' then
        return not checkChatDialogScoreboardConsolePause(true, true, true, true, true)
    end
    if sampIsChatInputActive and sampIsChatInputActive() then return true end
    if sampIsDialogActive and sampIsDialogActive() then return true end
    if isSampfuncsConsoleActive and isSampfuncsConsoleActive() then return true end
    if isPauseMenuActive and isPauseMenuActive() then return true end
    return false
end

local function showAdjust(kind, key)
    if kind == 'hip' then
        printStringNow(string.format("sensitivity  Normal  %.2f", Multipliers.global[0]), 900)
    elseif kind == 'aim' then
        printStringNow(string.format("sensitivity  Aiming  %.2f", Multipliers.zoom[0]), 900)
    else
        local wep = weaponByKey(key)
        printStringNow(string.format("sensitivity  %s  %.2f", wep and wep.name or key, Multipliers[key][0]), 900)
    end
end

local function bump(kind, key, dir)
    local step = clampStep(Settings.step[0])
    if kind == 'hip' then
        Multipliers.global[0] = clampSens(Multipliers.global[0] + dir * step)
    elseif kind == 'aim' then
        Multipliers.zoom[0] = clampZoom(Multipliers.zoom[0] + dir * step)
    else
        Overrides[key][0] = true
        Multipliers[key][0] = clampZoom(Multipliers[key][0] + dir * step)
    end
    markDirty()
    showAdjust(kind, key)
end

local function pollAdjust(now)
    if now - lastAdj <= ADJ_EVERY then return end
    local right = isKeyDown(VK_RIGHT)
    local left  = isKeyDown(VK_LEFT)
    if not (right or left) or (right and left) then return end
    if inputBusy() then return end
    for i = 1, #ADJUST do
        local row = ADJUST[i]
        if isKeyDown(row.vk) then
            bump(row.kind, row.key, right and 1 or -1)
            lastAdj = now
            break
        end
    end
end

-- ---------------------------------------------------------------------------
-- Commands / keybinds
-- ---------------------------------------------------------------------------
local function shareText()
    local lines = {
        string.format("normal %.2f", Multipliers.global[0]),
        string.format("aiming %.2f", Multipliers.zoom[0]),
    }
    for i = 1, #WEAPONS do
        local key = WEAPONS[i].key
        if Overrides[key][0] then
            lines[#lines + 1] = string.format("%s %.2f", key, Multipliers[key][0])
        end
    end
    return table.concat(lines, "\n")
end

local function copySettings()
    local text = shareText()
    if type(setClipboardText) == 'function' and setClipboardText(text) then
        say("Copied sensitivity to clipboard.", CLR_GREEN)
        return true
    end
    say("Clipboard unavailable. Settings printed to the log.", CLR_YELLOW)
    log("copy:\n" .. text)
    return false
end

local function toggleEnabled()
    Settings.Enable[0] = not Settings.Enable[0]
    say(("{%06x}%s{FFFFFF} - look multipliers %s.")
        :format(
            Settings.Enable[0] and CLR_GREEN or CLR_RED,
            Settings.Enable[0] and "on" or "off",
            Settings.Enable[0] and "applied" or "bypassed"),
        Settings.Enable[0] and CLR_GREEN or CLR_YELLOW)
    saveConfig()
end

local function toggleMenu()
    if not hasUI then
        say("No settings window on this install. Try /sens help.", CLR_YELLOW)
        return
    end
    Windows.states.Settings[0] = not Windows.states.Settings[0]
end

local function setHoldCursor(want)
    holdCursor[0] = want and true or false
    updateMenuInteraction()
    if hasUI and ui.cursorM and ui.cursorM.update then
        ui.cursorM.update()
    end
    if holdCursor[0] then
        printStringNow("sensitivity  cursor  captured", 900)
    else
        printStringNow("sensitivity  looking  F7 recaptures", 900)
    end
end

local function toggleLook()
    if not hasUI or not Windows or not Windows.states.Settings[0] then
        return
    end
    setHoldCursor(not holdCursor[0])
end

local statusChat1, statusPlain1, statusLine2
local statusEnabled, statusLiveId, statusMul, statusHip, statusZoom
local function refreshStatus()
    local info = liveInfo()
    local enabled = Settings.Enable[0]
    local zoom = Multipliers.zoom[0]
    if statusEnabled == enabled and statusLiveId == info.liveId
        and statusMul == info.mul and statusHip == info.hip and statusZoom == zoom then
        return
    end
    statusEnabled = enabled
    statusLiveId = info.liveId
    statusMul = info.mul
    statusHip = info.hip
    statusZoom = zoom
    local wep = info.key and weaponByKey(info.key)
    local source
    if not enabled then
        source = "off"
    elseif not info.ads then
        source = "Normal"
    elseif info.usingOverride then
        source = wep and wep.name or info.key
    else
        source = "Aiming"
    end
    statusChat1 = ("v%s - %s, live %s %.2f"):format(
        scriptVersion,
        enabled and "{6BE86B}on{FFFFFF}" or "{E86B6B}off{FFFFFF}",
        source, info.mul)
    statusPlain1 = ("v%s - %s, live %s %.2f"):format(
        scriptVersion, enabled and "on" or "off", source, info.mul)
    statusLine2 = ("Normal %.2f  -  Aiming %.2f"):format(info.hip, zoom)
end

local function showStatus()
    refreshStatus()
    say(statusChat1, CLR_BLUE)
    say(statusLine2, CLR_BLUE)
end

local function showHelp()
    say(("v%s - Normal look, and Aiming look. 1.00 is the game's own speed."):format(scriptVersion), CLR_BLUE)
    if hasUI then
        say("{6BB6E8}/sens{FFFFFF} - open settings")
    else
        say("{6BB6E8}/sens{FFFFFF} - print status (no settings window on this install)")
    end
    say("{6BB6E8}/sens on{FFFFFF} | {6BB6E8}/sens off{FFFFFF} - master switch")
    say("{6BB6E8}/sens status{FFFFFF} - what is applied right now")
    say("{6BB6E8}/sens look{FFFFFF} - release the cursor to test (menu stays open)")
    say("{6BB6E8}/sens copy{FFFFFF} | {6BB6E8}/sens help{FFFFFF}")
    say("1 + arrows: Normal. 2 + arrows: Aiming. 3-8: per-gun. F6 menu. F7 test look.")
end

local function dispatch(params)
    local sub = tostring(params or ""):match("^%s*(%S*)"):lower()

    if sub == "" then
        if hasUI then toggleMenu() else showStatus() end
        return
    end
    if sub == "on" or sub == "off" then
        local wanted = (sub == "on")
        if Settings.Enable[0] == wanted then
            say(("Already %s."):format(sub), CLR_YELLOW)
            return
        end
        toggleEnabled()
        return
    end
    if sub == "status" then showStatus() return end
    if sub == "copy" then copySettings() return end
    if sub == "look" then
        if not hasUI then
            say("No settings window on this install.", CLR_YELLOW)
            return
        end
        if not Windows.states.Settings[0] then
            Windows.states.Settings[0] = true
            setHoldCursor(false)
        else
            toggleLook()
        end
        return
    end
    if sub == "help" then showHelp() return end

    say(("Unknown option '%s'."):format(sub), CLR_RED)
    showHelp()
end

local keyFunctions = {
    Menu = toggleMenu,
    Look = toggleLook,
}

local bindOrder = {}
for name in pairs(Keybinds) do bindOrder[#bindOrder + 1] = name end
table.sort(bindOrder, function(a, b) return #Keybinds[a].Keys > #Keybinds[b].Keys end)

local BIND_DEBOUNCE = 0.25
local lastFired = {}

local function pollKeybinds()
    if ui.keybindsM and ui.keybindsM.isCapturing() then return end
    if inputBusy() then return end
    local now = os.clock()
    for _, name in ipairs(bindOrder) do
        local bind = Keybinds[name]
        if bind.Toggle[0] and #bind.Keys > 0 and #bind.Types > 0 and chordDown(bind) then
            if not lastFired[name] or (now - lastFired[name]) >= BIND_DEBOUNCE then
                lastFired[name] = now
                local fn = keyFunctions[name]
                if fn then
                    local ok, err = pcall(fn)
                    if not ok then log(("bind %s error: %s"):format(name, tostring(err))) end
                end
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Settings window
-- ---------------------------------------------------------------------------
local uiScaleDirty = false

if hasUI then
    local imgui = ui.imgui
    local scaleM, windowM, cursorM, styleM = ui.scaleM, ui.windowM, ui.cursorM, ui.styleM
    local imguiF = ui.imguiF

    local SETTINGS_DESIGN = {w = 640, h = 540}

    local ACCENT     = {0x3A / 255, 0xCF / 255, 0xDE / 255}
    local ACCENT_DIM = {0x1C / 255, 0x6E / 255, 0x78 / 255}

    local UI_FONT_PX = 14.0
    local fontPaths = {
        getWorkingDirectory() .. '\\resource\\fonts\\SamsungSans-Medium.ttf',
        getFolderPath(0x14) .. '\\trebucbd.ttf',
    }
    local fontDefaultPath, fontBakedFactor
    local fontRebuildDisabled = false

    local function rebuildFontAtlas()
        if not fontDefaultPath then
            if fontBakedFactor then
                imgui.GetIO().FontGlobalScale = scaleM.get() / fontBakedFactor
            end
            return
        end
        if fontRebuildDisabled then
            if fontBakedFactor then
                imgui.GetIO().FontGlobalScale = scaleM.get() / fontBakedFactor
            end
            return
        end
        local ok, err = pcall(function()
            imgui.InvalidateFontsTexture()
            local fonts = imgui.GetIO().Fonts
            fonts:Clear()
            fonts:AddFontFromFileTTF(fontDefaultPath, scaleM.font(UI_FONT_PX))
            imgui.CreateFontsTexture()
        end)
        if ok then
            fontBakedFactor = scaleM.get()
            imgui.GetIO().FontGlobalScale = 1.0
        else
            fontRebuildDisabled = true
            if fontBakedFactor then
                imgui.GetIO().FontGlobalScale = scaleM.get() / fontBakedFactor
            end
            log("font atlas rebuild failed, fell back to FontGlobalScale: " .. tostring(err))
        end
    end

    local function commitUIScale()
        Settings.uiScale[0] = clampUiScale(Settings.uiScale[0])
        scaleM.recompute(Settings.uiScale[0])
        rebuildFontAtlas()
        styleM.apply(ACCENT, ACCENT_DIM)
        if windows then windows:buildSizes() end
    end

    imgui.OnInitialize(function()
        imgui.GetIO().IniFilename = nil
        scaleM.recompute(Settings.uiScale[0])
        local okDpi, dpi = pcall(function() return imgui.GetDpiScale() end)
        scaleM.setDpi(okDpi and dpi or 1.0)
        fontBakedFactor = scaleM.get()
        imgui.GetIO().FontGlobalScale = 1.0
        for _, path in ipairs(fontPaths) do
            if doesFileExist(path) then
                fontDefaultPath = path
                break
            end
        end
        rebuildFontAtlas()
        styleM.apply(ACCENT, ACCENT_DIM)
    end)

    local accentVec  = imgui.ImVec4(ACCENT[1], ACCENT[2], ACCENT[3], 1)

    local KEYBIND_ROWS = {
        {key = 'Menu', label = 'Open settings', trigger = 'KeyPressed',
         desc = 'Opens this window. Defaults to F6; /sens does the same.'},
        {key = 'Look', label = 'Test look', trigger = 'KeyPressed',
         desc = 'Releases the cursor so you can aim while this window stays open. Defaults to F7. Press again to recapture.'},
    }

    -- style.card callbacks run every frame, so only rebuild their strings when
    -- the live state actually changes.
    local cardTitle, cardRight, cardStatus = "LOOK SCALING ON", "Normal  1.00", "Walking camera uses Normal"
    local cardEnabled, cardLiveId, cardMul, cardAds
    local function refreshCard()
        local info = liveInfo()
        if cardEnabled == Settings.Enable[0] and cardLiveId == info.liveId
            and cardMul == info.mul and cardAds == info.ads then return end
        cardEnabled = Settings.Enable[0]
        cardLiveId = info.liveId
        cardMul = info.mul
        cardAds = info.ads
        if not Settings.Enable[0] then
            cardTitle = "LOOK SCALING OFF"
            cardRight = "Game speed"
            cardStatus = "Mouse look passes through unchanged"
        elseif info.ads then
            cardTitle = "LOOK SCALING ON"
            cardRight = string.format("Aiming  %.2f", info.mul)
            if info.usingOverride then
                local wep = weaponByKey(info.key)
                cardStatus = (wep and wep.name or "This gun") .. " override is live"
            else
                cardStatus = "Aiming camera uses the shared Aiming value"
            end
        else
            cardTitle = "LOOK SCALING ON"
            cardRight = string.format("Normal  %.2f", info.mul)
            cardStatus = "Walking camera uses Normal"
        end
    end

    local CARD = {
        title = function() refreshCard(); return cardTitle end,
        right = function() refreshCard(); return cardRight end,
        status = function() return cardStatus end,
        tooltip = "Click to switch look scaling on or off.",
        onClick = toggleEnabled,
        height = 64,
    }

    local LABEL_COL = styleM.LABEL_W
    local INPUT_W   = 72
    local FLOAT_FORMATS = {[2] = '%.2f', [3] = '%.3f', [4] = '%.4f'}
    local sliderState = {}
    for _, id in ipairs({'hip', 'zoom', 'sniper', 'deagle', 'shotgun', 'ar', 'smg', 'sawn', 'step', 'dpi'}) do
        sliderState[id] = {
            sliderId = '##sl' .. id,
            inputId = '##in' .. id,
            active = false,
            valid = false,
        }
    end

    local function valueRow(id, cdata, min, max, opts)
        opts = opts or {}
        local state = sliderState[id]
        local live = opts.live
        local suffix = opts.suffix
        local integer = opts.integer
        local windowed = (not integer) and opts.windowed ~= false
        local step = clampStep(Settings.step[0])
        local format = opts.format or FLOAT_FORMATS[stepDecimals(step)]
        local inputW = scaleM.f(opts.inputW or INPUT_W)
        local gap = scaleM.f(8)
        local suffixW = suffix and scaleM.f(80) or 0

        -- Live is the LABEL, not the track.
        if live then
            imgui.PushStyleColor(imgui.Col.SliderGrab, accentVec)
            imgui.PushStyleColor(imgui.Col.SliderGrabActive, accentVec)
        end

        local rest = imgui.GetContentRegionAvail().x
        local sliderW = math.max(scaleM.f(88), rest - inputW - gap - suffixW - (suffix and gap or 0))

        -- Track covers + / - (step x 50) around the value, so a 0.01 step is
        -- + / - 0.50 on the bar and pixels do not skip steps. Fine/Normal/Wide
        -- only change the step; the window follows.
        local slMin, slMax = min, max
        if windowed then
            if not state.valid or not state.active then
                local span = step * 50
                local value = cdata[0]
                state.min = math.max(min, value - span)
                state.max = math.min(max, value + span)
                if state.max - state.min < step then
                    state.max = math.min(max, state.min + step)
                    state.min = math.max(min, state.max - step)
                end
                state.valid = true
            end
            slMin, slMax = state.min, state.max
        end

        local wheelTip = "Scroll to nudge. Hold Shift for finer steps."

        imgui.PushItemWidth(sliderW)
        local changed
        if integer then
            changed = imgui.SliderInt(state.sliderId, cdata, slMin, slMax, " ")
        else
            changed = imgui.SliderFloat(state.sliderId, cdata, slMin, slMax, " ", opts.power or 1.0)
        end
        state.active = windowed and imgui.IsItemActive() or false
        local hoverSl = imgui.IsItemHovered()
        if hoverSl then imguiF.CustomTooltip(wheelTip) end
        imgui.PopItemWidth()
        imgui.SameLine(0, gap)
        imgui.PushItemWidth(inputW)
        if integer then
            if imgui.InputInt(state.inputId, cdata, 0, 0) then changed = true end
        else
            if imgui.InputFloat(state.inputId, cdata, 0, 0, format) then changed = true end
        end
        local hoverIn = imgui.IsItemHovered()
        if hoverIn then imguiF.CustomTooltip(wheelTip) end
        imgui.PopItemWidth()
        if live then imgui.PopStyleColor(2) end

        if hoverSl or hoverIn then
            local io = imgui.GetIO()
            local wheel = io.MouseWheel
            if wheel ~= 0 and wheel == wheel then
                if integer then
                    local delta = (io.KeyShift and 10 or 50) * wheel
                    cdata[0] = math.floor(cdata[0] + delta + 0.5)
                else
                    local s = step
                    if io.KeyShift then s = s * 0.1 end
                    cdata[0] = cdata[0] + wheel * s
                end
                changed = true
                io.MouseWheel = 0
            end
        end

        if suffix then
            imgui.SameLine(0, gap)
            imgui.TextDisabled("%s", suffix)
        end

        if changed then
            if integer then
                cdata[0] = math.floor(cdata[0] + 0.5)
            else
                cdata[0] = snapToStep(cdata[0], step)
            end
            if cdata[0] < min then cdata[0] = min end
            if cdata[0] > max then cdata[0] = max end
            if opts.clamp then opts.clamp(cdata) end
            markDirty()
        end
        return changed
    end

    local function labeledRow(id, label, cdata, min, max, opts)
        opts = opts or {}
        if opts.live then imgui.PushStyleColor(imgui.Col.Text, accentVec) end
        imgui.Text("%s", label)
        if opts.live then imgui.PopStyleColor() end
        if opts.tooltip then imguiF.CustomTooltip(opts.tooltip) end
        imgui.SameLine(scaleM.f(LABEL_COL))
        return valueRow(id, cdata, min, max, opts)
    end

    local function clampSensCdata(c) c[0] = clampSens(c[0]) end
    local function clampZoomCdata(c) c[0] = clampZoom(c[0]) end
    local function clampStepCdata(c) c[0] = clampStep(c[0]) end
    local function clampDpiCdata(c) c[0] = clampDpi(c[0]) end

    local hipRowOpts = {
        tooltip = "Look speed while walking around.",
        clamp = clampSensCdata,
    }
    local zoomRowOpts = {
        tooltip = "Look speed while ADS or holding right mouse.",
        clamp = clampZoomCdata,
    }
    local weaponRowOpts = {}
    for i = 1, #WEAPONS do
        local wep = WEAPONS[i]
        wep.checkboxId = '##ov' .. wep.key
        weaponRowOpts[wep.key] = {clamp = clampZoomCdata}
    end
    local stepRowOpts = {
        windowed = false,
        tooltip = "How much scroll, 1-8 + arrows, and snap move by.",
        clamp = clampStepCdata,
    }
    local dpiRowOpts = {
        integer = true,
        tooltip = "Your mouse DPI, for the eDPI readout only. Does not change the game.",
        clamp = clampDpiCdata,
    }
    local lastFallbackAim, fallbackAimText
    local lastEdpiDpi, lastEdpiHip, edpiText

    local function refreshDynamicLabels(info)
        if lastFallbackAim ~= Multipliers.zoom[0] then
            lastFallbackAim = Multipliers.zoom[0]
            fallbackAimText = string.format("uses Aiming  %.2f", lastFallbackAim)
        end
        local dpi = Settings.dpi[0]
        if lastEdpiDpi ~= dpi or lastEdpiHip ~= info.hip then
            lastEdpiDpi, lastEdpiHip = dpi, info.hip
            edpiText = string.format("eDPI %d", math.floor(dpi * info.hip + 0.5))
        end
    end

    local bodyArea = imgui.ImVec2(0, 0)
    local function bodySize()
        local avail = imgui.GetContentRegionAvail()
        local st = imgui.GetStyle()
        local footer = imgui.GetFrameHeightWithSpacing() + st.ItemSpacing.y + st.WindowPadding.y
        bodyArea.x = 0
        bodyArea.y = math.max(avail.y - footer, scaleM.i(120))
        return bodyArea
    end

    local function drawLook()
        local info = liveInfo()
        refreshDynamicLabels(info)

        styleM.section("Look speed")
        imgui.TextDisabled("1.00 is the game's own speed. Normal and Aiming are independent.")

        hipRowOpts.live = info.liveId == 'hip'
        labeledRow("hip", "Normal", Multipliers.global, SENS_MIN, SENS_MAX, hipRowOpts)

        zoomRowOpts.live = info.liveId == 'zoom'
        labeledRow("zoom", "Aiming", Multipliers.zoom, ZOOM_MIN, ZOOM_MAX, zoomRowOpts)
        imgui.TextDisabled("The cyan row is live. Press F7 to test without closing this window.")

        styleM.section("Adjustment")
        stepRowOpts.format = FLOAT_FORMATS[stepDecimals(Settings.step[0])]
        labeledRow("step", "Nudge", Settings.step, STEP_MIN, STEP_MAX, stepRowOpts)
        imgui.Text("Presets")
        imgui.SameLine(scaleM.f(LABEL_COL))
        if imgui.SmallButton("Fine  0.001") then Settings.step[0] = 0.001 markDirty() end
        imgui.SameLine()
        if imgui.SmallButton("Normal  0.01") then Settings.step[0] = 0.01 markDirty() end
        imgui.SameLine()
        if imgui.SmallButton("Coarse  0.05") then Settings.step[0] = 0.05 markDirty() end
        imgui.TextDisabled("Scroll any speed slider to nudge. Hold Shift for a finer step.")

        styleM.section("Mouse")
        dpiRowOpts.suffix = edpiText
        labeledRow("dpi", "DPI", Settings.dpi, DPI_MIN, DPI_MAX, dpiRowOpts)
        imgui.TextDisabled("DPI is used for the eDPI readout only; it does not change GTA input.")
    end

    local function drawWeapons()
        local info = liveInfo()
        refreshDynamicLabels(info)

        styleM.section("Per-gun aiming")
        imgui.TextDisabled("Enable a row to replace Aiming for that weapon group.")
        imgui.TextDisabled("A newly enabled row starts at the current Aiming value.")
        imgui.Spacing()

        for i = 1, #WEAPONS do
            local wep = WEAPONS[i]
            local key = wep.key
            local live = info.liveId == key
            if imgui.Checkbox(wep.checkboxId, Overrides[key]) then
                if Overrides[key][0] then Multipliers[key][0] = Multipliers.zoom[0] end
                markDirty()
            end
            imguiF.CustomTooltip(wep.hint)
            imgui.SameLine()
            if live then imgui.PushStyleColor(imgui.Col.Text, accentVec) end
            imgui.Text("%s", wep.row)
            if live then imgui.PopStyleColor() end
            imguiF.CustomTooltip(wep.hint)
            imgui.SameLine(scaleM.f(LABEL_COL))
            if Overrides[key][0] then
                local opts = weaponRowOpts[key]
                opts.live = live
                valueRow(key, Multipliers[key], ZOOM_MIN, ZOOM_MAX, opts)
            else
                imgui.TextDisabled("%s", fallbackAimText)
            end
        end
    end

    local INTERFACE_OPTS = {
        uiScale = Settings.uiScale,
        onApply = function()
            markDirty()
            uiScaleDirty = true
        end,
        scaleTooltip = "Size of the sensitivity settings window and its text, on top of automatic resolution and DPI scaling.",
        factors = {
            {label = "Window", value = scaleM.get},
        },
        notes = {
            "Apply rebuilds the font atlas once at the selected size.",
            "Sensitivity values and mouse input do not change with UI scale.",
        },
    }

    local function drawInterface()
        INTERFACE_OPTS.uiScale = Settings.uiScale
        ui.interfaceM.render(INTERFACE_OPTS)
    end

    local function drawAbout()
        imgui.Text("sensitivity v%s", scriptVersion)
        imgui.TextWrapped("Two direct look-speed controls for GTA SA and SA-MP, with optional aiming overrides by weapon group.")
        styleM.section("The two numbers")
        imgui.TextWrapped("Normal is look speed while walking. Aiming is look speed while ADS. They are independent - Aiming 0.50 is half speed while aimed, whatever Normal is.")
        imgui.TextWrapped("1.00 is the game's own speed. Per-gun rows, when ticked, replace Aiming for that gun only.")
        styleM.section("Right now")
        refreshStatus()
        imgui.TextWrapped("%s", statusPlain1)
        imgui.TextWrapped("%s", statusLine2)
        styleM.section("Keys")
        imgui.TextDisabled("1 + arrows: Normal. 2 + arrows: Aiming. 3-8: per-gun.")
        imgui.TextDisabled("F6 opens this window. F7 releases the cursor to test look. Escape closes it.")
        imgui.TextDisabled("Scroll a slider to nudge. Shift+scroll is finer.")
    end

    local TITLEBAR_FILL = imgui.ImVec4(0x1A / 255, 0x20 / 255, 0x29 / 255, 1.0)
    local titleAction = {
        id = 'look',
        icon = 'L',
        onClick = toggleLook,
    }
    local titleBarOpts = {
        color = TITLEBAR_FILL,
        closeTip = 'Close (ESC)',
        onClose = function() Windows.states.Settings[0] = false end,
        actions = {titleAction},
    }

    local function rebindWindowConfig()
        if not windows then return end
        local entry = windows:get('sensitivity')
        if entry then
            entry.pos = Windows.positions.Settings
            entry.open = Windows.states.Settings
        end
    end

    windows = windowM.new{
        screenRes = screenRes,
        mousePos = mousePos,
        onTitleBar = function(name, title)
            local e = windows and windows:get(name)
            if not e then return end
            local h = e.titlebarHeight and e.titlebarHeight[0]
            titleBarOpts.title = title
            titleBarOpts.scaledHeight = (h and h > 0) and h or nil
            titleAction.tip = holdCursor[0]
                and 'Test look - release the cursor (F7)'
                or 'Recapture the cursor (F7)'
            titleAction.lit = not holdCursor[0]
            styleM.titleBar(titleBarOpts)
        end,
    }

    windows:add('sensitivity', {
        open = Windows.states.Settings,
        pos = Windows.positions.Settings,
        pivot = imgui.ImVec2(0.5, 0.5),
        size = imgui.ImVec2(SETTINGS_DESIGN.w, SETTINGS_DESIGN.h),
        title = function()
            return holdCursor[0] and "Sensitivity" or "Sensitivity - looking"
        end,
        flags = imgui.WindowFlags.NoResize + imgui.WindowFlags.NoCollapse
            + imgui.WindowFlags.NoSavedSettings + imgui.WindowFlags.NoTitleBar,
        borderSize = ffi.new('float[1]', 1),
        dragging = ffi.new('bool[1]', true),
        titlebarHeight = ffi.new('int[1]', 30),
        overlay = ffi.new('bool[1]', false),
        allowCursor = menuInteractive,
        -- Test-look must stop ImGui eating mouse delta, except while chat has
        -- already taken camera input and the panel should remain usable.
        allowInput = menuInteractive,
        -- Escape still closes while looking. The default is "Escape follows
        -- the cursor", which would trap you in the menu with no pointer.
        escape = true,
        onClose = function()
            holdCursor[0] = true
            ui.keybindsM.cancel()
            saveConfig()
        end,
        sizer = function(size)
            size.x = scaleM.i(SETTINGS_DESIGN.w)
            size.y = scaleM.i(SETTINGS_DESIGN.h)
            scaleM.clampToScreen(size, 0.92)
        end,
        draw = function()
            styleM.card(CARD)

            if imgui.BeginTabBar("##sensTabs") then
                if imgui.BeginTabItem("Look") then
                    if imgui.BeginChild("##sensLookBody", bodySize(), false) then drawLook() end
                    imgui.EndChild()
                    imgui.EndTabItem()
                end
                if imgui.BeginTabItem("Per gun") then
                    if imgui.BeginChild("##sensGunBody", bodySize(), false) then drawWeapons() end
                    imgui.EndChild()
                    imgui.EndTabItem()
                end
                if imgui.BeginTabItem("Keybinds") then
                    if imgui.BeginChild("##sensBindBody", bodySize(), false) then
                        ui.keybindsM.render(Keybinds, KEYBIND_ROWS)
                    end
                    imgui.EndChild()
                    imgui.EndTabItem()
                end
                if imgui.BeginTabItem("Interface") then
                    if imgui.BeginChild("##sensIfaceBody", bodySize(), false) then drawInterface() end
                    imgui.EndChild()
                    imgui.EndTabItem()
                end
                if imgui.BeginTabItem("About") then
                    if imgui.BeginChild("##sensAboutBody", bodySize(), false) then drawAbout() end
                    imgui.EndChild()
                    imgui.EndTabItem()
                end
                imgui.EndTabBar()
            end

            imgui.Separator()
            if imgui.Button("Save") then
                saveConfig()
                say("Settings saved.", CLR_GREEN)
            end
            imgui.SameLine()
            if imgui.Button("Copy") then copySettings() end
            imguiF.CustomTooltip("Copy Normal / Aiming / per-gun values.")
            imgui.SameLine()
            if imgui.Button("Reset to defaults") then
                local keptX = Windows.positions.Settings.x
                local keptY = Windows.positions.Settings.y
                cfg:reset()
                restoreDefaultKeybinds()
                ui.keybindsM.cancel()
                ui.interfaceM.resync(Settings.uiScale)
                rebindWindowConfig()
                local pos = Windows.positions.Settings
                pos.x, pos.y = keptX, keptY
                Windows.states.Settings[0] = true
                Settings.schema[0] = 4
                uiScaleDirty = true
                windows:buildSizes()
                saveConfig()
                say("Settings reset to defaults.", CLR_YELLOW)
            end
            imgui.SameLine()
            if imgui.Button("Close") then Windows.states.Settings[0] = false end
        end,
    })

    windows:buildSizes()
    scaleM.onRebuild(function() windows:buildSizes() end)

    local mainFrame = imgui.OnFrame(function() return not terminating end,
    function()
        updateMenuInteraction()
        if uiScaleDirty then
            uiScaleDirty = false
            commitUIScale()
        end
    end,
    function()
        mousePos.x, mousePos.y = getCursorPos()
        windows:render()
    end)

    cursorM.setup{guards = {spawned = false, chatInput = false}}
    cursorM.attach(mainFrame)
    windows:attachCursor(cursorM, scriptName)
end

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------
function main()
    if type(isSampLoaded) == 'function' and isSampLoaded() then
        while not isSampAvailable() do wait(100) end
        sampRegisterChatCommand("sens", dispatch)
        say(("v%s loaded - %s. Type {6BB6E8}/sens help{FFFFFF} for commands."):format(
            scriptVersion, Settings.Enable[0] and "look scaling on" or "currently disabled"), CLR_BLUE)
    end
    log(("ready - /sens%s"):format(hasUI and " (settings window available)" or " (no UI libraries)"))

    -- moondev screenshot helper opens Windows.states.Settings; keep the loop
    -- pumping so the first frame is a real menu, not a blank clear.
    while true do
        wait(0)
        local now = os.clock()
        pollKeybinds()
        watchConfigEdits()
        applyMouse()
        pollAdjust(now)
        if cfgDirty ~= 0 and now - cfgDirty > 0.4 then flushCfg() end
    end
end

function onWindowMessage(msg, wparam, lparam)
    if not hasUI then return end
    if ui.windowM.escapeKey(msg, wparam, lparam) then return end
    if msg == 256 or msg == 260 then
        if type(checkChatDialogScoreboardConsolePause) == 'function'
            and not checkChatDialogScoreboardConsolePause(true, true, false, true, false) then
            return
        end
        if ui.keybindsM.isCapturing() and ui.keybindsM.captureKey(wparam) then
            consumeWindowMessage(true, false)
            return
        end
        -- While the menu is up, don't let GTA also handle the test-look key.
        if Windows.states.Settings[0] then
            local look = Keybinds.Look
            if look and look.Toggle[0] and look.Keys[#look.Keys] == wparam then
                consumeWindowMessage(true, false)
            end
        end
    end
end

function onScriptTerminate(script, quitGame)
    if script ~= thisScriptRef then return end
    terminating = true
    pcall(saveConfig)
end
