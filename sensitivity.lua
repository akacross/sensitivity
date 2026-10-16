-- SPDX-License-Identifier: GPL-3.0-or-later
script_name("sensitivity")
script_description("One look sensitivity, with aim, vehicle and per-weapon multipliers.")
script_version("0.5.3")
script_authors("akacross")
script_url("https://gitlab.com/akacross/sensitivity")

-- Profiler first (akacross.perf): it has to see every wait() and event handler
-- this script registers. Inert until /perf turns it on for every mod at once.
do local ok, perf = pcall(require, 'akacross.perf'); if ok then perf.setup{env = getfenv(1)} end end

--[[
    sensitivity - one main look sensitivity, and multipliers on top of it.

    THE MODEL (schema 5)
    --------------------
        on foot   main
        vehicle   main x Vehicle
        aiming    main x ADS x Weapon[held gun]

    main 1.00 is the game's own speed at whatever the Options menu Mouse
    Sensitivity is set to. Every multiplier defaults to 1.00, so a weapon at
    1.00 aims exactly like ADS, and ADS 1.00 turns exactly like walking. This
    is the Counter-Strike 2 shape (sensitivity x zoom_sensitivity_ratio).

    0.4.x stored Normal and Aiming as independent speeds and per-gun values as
    ticked overrides; schema 5 converts those to ratios on load so the speed
    you felt is the speed you keep. The old files are left in place, so
    downgrading still works.

    HOW IT IS APPLIED
    -----------------
    akacross.pad.scaleMouseDelta multiplies this frame's raw mouse counts in
    CPad::NewMouseControllerState (0xB73418) before TheCamera.Process reads
    them. Linear, live, and nothing persists: the Options pair at
    0xB6EC18 / 0xB6EC1C is never written, so gta_sa.set is never touched.

    CAMERA MATH (cm/360)
    --------------------
    Every mouse-driven camera adds, per raw DirectInput count (CPad::UpdateMouse
    0x53F3C0 copies DIMOUSESTATE2.lX as-is, gta-reversed Pad.cpp):

        yaw radians per count = k * (FOV / 80) * CCamera::m_fMouseAccelHorzntl

    m_fMouseAccelHorzntl is 0xB6EC1C, 0.0025 by default (MenuManager.cpp), and
    the menu slider keeps it between 1/3200 and 1/200. k and FOV per camera,
    read from gta_sa.exe 1.0 US because gta-reversed has not reversed these
    functions yet (CCam offsets: m_fFOV +0xB4, m_fHorizontalAngle +0xBC):

        Process_FollowPed_SA  0x522D40  on foot    k = 2.5 (0x8631B0 = -2.5),
                                                   FOV/80 via 0x85A5C4 = 0.0125,
                                                   FOV settles at 70 (0x428C0000)
        Process_AimWeapon     0x521500  aiming     k = 2.5, FOV 70; AK/M4 use
                                                   0x8CC4B4 = 50, country rifle
                                                   uses 0x8CC4B8 = 35
        Process_M16_1stPerson 0x5105C0  scopes     k = 3.0 (0x859024), FOV
                                                   follows the zoom
        Process_FollowCar_SA  0x5245B0  vehicles   k = 2.0 (0x858B18), then
                                                   smoothed and auto-centred,
                                                   so no cm/360 is shown for it

    At the defaults (0.0025, FOV 70) that is 0.3133 degrees per count: main
    1.00 is 3.65 cm/360 at 800 DPI. CS2 turns 0.022 degrees per count per
    unit of sensitivity (m_yaw), which gives the CS2 conversion.

    /sens measure checks the formula in the real game: it counts raw mouse
    counts against the camera's own angle across a full turn.

    Config lives in config/sens/.
]]

local thisScriptRef = thisScript()
local scriptName    = thisScriptRef.name
local scriptVersion = tostring(thisScriptRef.version or '')
local shortName     = "sensitivity"
local MOD_ID        = 'sensitivity'
local REPO_URL      = 'https://gitlab.com/akacross/sensitivity'
local RELEASE_REF   = 'v' .. scriptVersion

local terminating = false

-- ---------------------------------------------------------------------------
-- Dependencies
-- ---------------------------------------------------------------------------
local DEPENDENCIES = {
    {name = 'moonloader',             var = 'moonloader'},
    {name = 'ffi',                    var = 'ffi'},
    {name = 'akacross.pad',           var = 'pad'},
    {name = 'akacross.config',        var = 'configM'},
    {name = 'akacross.log',           var = 'logM'},
    {name = 'akacross.commands',      var = 'cmdM'},   -- chat commands, handed back on terminate
    {name = 'sensitivity.look',       var = 'lookM'},   -- the look maths (host-tested)
    {name = 'akacross.chat',          var = 'chatM'},
    {name = 'akacross.hotkeys',       var = 'hotkeysM'},
    {name = 'akacross.mimgui',        var = 'imgui', required = false},  -- UI group
    {name = 'akacross.scale',         var = 'scaleM', required = false},
    {name = 'akacross.window',        var = 'windowM', required = false},
    {name = 'akacross.cursor',        var = 'cursorM', required = false},
    {name = 'akacross.notifications', var = 'notification', required = false},
    {name = 'akacross.style',         var = 'styleM', required = false},
    {name = 'akacross.interface',     var = 'interfaceM', required = false},
    {name = 'akacross.imgui_funcs',   var = 'imguiF', required = false},
    {name = 'akacross.font_atlas',    var = 'fontAtlasM', required = false},
    {name = 'akacross.app',           var = 'appM', required = false},
    {name = 'akacross.updater',       var = 'updaterM'},   -- the release flow (UI-free)
    {name = 'akacross.update_ui',     var = 'updateUiM', required = false},   -- its banner, section and window
    {name = 'akacross.ui',            var = 'uiM', required = false},
}

-- Self-heal list: every file of the release closure that is ours to serve,
-- fetched by deps when absent (lib/akacross/test/entry_check.lua checks it is
-- complete). Third-party libraries are not ours to redistribute and stay out.
-- Not DEPENDENCIES, whose order is the require sequence.
local OWN_FILES = {
    'akacross/carbJsonConfig.lua', 'akacross/chat.lua', 'akacross/config.lua',
    'akacross/cursor.lua', 'akacross/deps.lua', 'akacross/font_atlas.lua', 'akacross/hash.lua',
    'akacross/hotkeys.lua', 'akacross/imgui_funcs.lua', 'akacross/interface.lua',
    'akacross/keybinds.lua', 'akacross/log.lua', 'akacross/notifications.lua',
    'akacross/overlay_client.lua', 'akacross/pad.lua', 'akacross/scale.lua', 'akacross/style.lua',
    'akacross/window.lua', 'akacross/omp_browser.lua',
    'akacross/app.lua', 'akacross/fonts.lua', 'akacross/ui.lua',
    'akacross/update_ui.lua', 'akacross/updater.lua',
    'akacross/commands.lua',
    'akacross/perf.lua', 'akacross/perf_host.lua',   -- /perf, every mod at once
    'sensitivity/look.lua',
}

-- ---------------------------------------------------------------------------
-- Bootstrap (BOOT-2/3): the same bytes in every mod - only the identity locals
-- (MOD_ID, REPO_URL, RELEASE_REF), DEPENDENCIES and OWN_FILES above it differ.
-- lib/akacross/test/entry_check.lua fails any entry whose copy has drifted.
-- ---------------------------------------------------------------------------

-- Pinned to THIS release's tag, never a branch. A repair restores the bytes the
-- installed version shipped; fetching a missing file from main would install
-- newer code nobody asked for, which is an update - and updates are offered,
-- never pushed.
local LIB_URL = REPO_URL .. '/-/raw/' .. RELEASE_REF .. '/lib/'

-- Stage zero: fetch deps.lua itself when it is the file that is missing or too
-- old to run deps.prepare. Natives only - it repairs the thing it would import.
local function bootstrapDeps()
    if type(lua_thread) ~= 'table' or type(downloadUrlToFile) ~= 'function' then
        return false
    end
    local path = getWorkingDirectory() .. '\\lib\\akacross\\deps.lua'
    local probe = io.open(path, 'rb')
    local text = probe and probe:read('*a') or ''
    if probe then probe:close() end
    if text:find('function deps.prepare', 1, true) then return false end
    if #text > 0 then
        -- an old copy is replaced at most once per version: a tag still
        -- serving it must not be refetched every launch
        local markerDir = getWorkingDirectory() .. '\\config\\' .. MOD_ID
        local mf = io.open(markerDir .. '\\.depsboot', 'rb')
        local seen = mf and mf:read('*a')
        if mf then mf:close() end
        if seen == scriptVersion then return false end
        createDirectory(markerDir)
        mf = io.open(markerDir .. '\\.depsboot', 'wb')
        if mf then mf:write(scriptVersion); mf:close() end
    end

    print('[' .. shortName:upper() .. '] lib/akacross/deps.lua is ' .. (#text > 0 and 'too old' or 'missing') .. ' - fetching it, then repairing the rest')
    createDirectory(getWorkingDirectory() .. '\\lib')
    createDirectory(getWorkingDirectory() .. '\\lib\\akacross')
    local staging = path .. '.new'
    os.remove(staging)
    downloadUrlToFile(LIB_URL .. 'akacross/deps.lua', staging, function(_, status)
        if status == 6 then
            lua_thread.create(function()
                wait(750)   -- status 6 fires before the handle closes
                if not loadfile(staging) then os.remove(staging) return end
                os.remove(path)
                if not os.rename(staging, path) then
                    -- Wine/Windows: rename fails while any handle is open
                    local src = io.open(staging, 'rb')
                    local dst = src and io.open(path, 'wb')
                    if dst then dst:write(src:read('*a')); dst:close() end
                    if src then src:close() end
                    os.remove(staging)
                end
                thisScriptRef:reload()
            end)
        end
    end)
    return true
end

if bootstrapDeps() then
    function main() wait(-1) end
    return
end

-- Everything after stage zero is deps.prepare: sync against this release's
-- manifest (fetched once when absent), self-heal missing files, then load
-- DEPENDENCIES in order. `repairing` means a download is under way and the
-- script reloads when it lands, so this instance parks.
local okDeps, deps = pcall(require, 'akacross.deps')
if not (okDeps and type(deps) == 'table' and deps.prepare) then
    print('[' .. shortName:upper() .. '] cannot start - lib/akacross/deps.lua is unavailable')
    return
end
local modules, depReport, repairing = deps.prepare{
    label        = shortName:upper(),
    mod          = MOD_ID,
    version      = scriptVersion,
    manifestUrls = {   -- this version's manifest only; deps rejects any other version
        LIB_URL .. MOD_ID .. '/manifest.lua',
    },
    files        = OWN_FILES,
    baseUrl      = LIB_URL,
    markerDir    = getWorkingDirectory() .. '\\config\\' .. MOD_ID,
    reinstallUrl = REPO_URL .. '/-/releases',
    reload       = function() thisScriptRef:reload() end,
    dependencies = DEPENDENCIES,
}
if repairing then
    function main() wait(-1) end
    return
end
-- deps.load has already printed what is missing and installed a main() that
-- repeats it in chat; a module cannot abort the chunk that required it.
if not depReport.ok then return end

local ffi      = modules.ffi
local pad      = modules.pad
local configM  = modules.configM
local chatM    = modules.chatM
local hotkeysM = modules.hotkeysM
local updaterM = modules.updaterM

-- errors and warnings to moonloader.log, info and above to logs\akacross.log
local logM = modules.logM
local cmdM = modules.cmdM
local lookM = modules.lookM
local log = logM.setup{name = scriptName}

local UI_GROUP = {'imgui', 'scaleM', 'windowM', 'cursorM', 'notification', 'styleM', 'interfaceM', 'imguiF', 'fontAtlasM', 'appM', 'uiM', 'updateUiM'}
local ui, hasUI = {}, true
for _, var in ipairs(UI_GROUP) do
    if type(modules[var]) ~= 'table' then hasUI = false; break end
    ui[var] = modules[var]
end
if not hasUI then
    ui = {}
    log.warn("no settings window (the shared UI libraries are not all installed); commands still work")
end

-- ---------------------------------------------------------------------------
-- Chat helper
-- ---------------------------------------------------------------------------
local C = chatM.colors
local CLR_GREY, CLR_GREEN, CLR_YELLOW, CLR_RED, CLR_BLUE =
    C.grey, C.green, C.yellow, C.red, C.blue
local say = chatM.helpers(scriptName, shortName)

-- ---------------------------------------------------------------------------
-- Weapons / ranges
-- ---------------------------------------------------------------------------
--[[
    One multiplier per gun, on top of ADS. fov is the aim camera's FOV for
    that gun (Process_AimWeapon); the game already turns slower on a narrower
    FOV, which the cm/360 readout includes. The sniper aims through the scope
    camera, whose FOV follows the zoom, so it has no fixed cm/360.
]]
local WEAPON_CLASSES = {
    {name = 'Pistols', weapons = {
        {key = 'pistol',   id = 22, name = '9mm Pistol'},
        {key = 'silenced', id = 23, name = 'Silenced 9mm'},
        {key = 'deagle',   id = 24, name = 'Desert Eagle'},
    }},
    {name = 'Shotguns', weapons = {
        {key = 'shotgun',  id = 25, name = 'Shotgun'},
        {key = 'sawn',     id = 26, name = 'Sawn-off'},
        {key = 'spas',     id = 27, name = 'Combat Shotgun'},
    }},
    {name = 'SMGs', weapons = {
        {key = 'uzi',      id = 28, name = 'Micro Uzi'},
        {key = 'mp5',      id = 29, name = 'MP5'},
        {key = 'tec9',     id = 32, name = 'Tec-9'},
    }},
    {name = 'Assault rifles', weapons = {
        {key = 'ak',       id = 30, name = 'AK-47', fov = 50},
        {key = 'm4',       id = 31, name = 'M4',    fov = 50},
    }},
    {name = 'Rifles', weapons = {
        {key = 'rifle',    id = 33, name = 'Country Rifle', fov = 35},
        {key = 'sniper',   id = 34, name = 'Sniper Rifle',  scope = true},
    }},
}

local WEAPONS, WEAPON_BY_ID, WEAPON_BY_KEY = {}, {}, {}
for _, class in ipairs(WEAPON_CLASSES) do
    for _, wep in ipairs(class.weapons) do
        wep.class = class
        wep.fov = wep.fov or 70
        WEAPONS[#WEAPONS + 1] = wep
        WEAPON_BY_ID[wep.id] = wep
        WEAPON_BY_KEY[wep.key] = wep
    end
end

-- 0.4.x per-gun groups, and the guns each one covered.
local LEGACY_GROUPS = {
    sniper  = {'rifle', 'sniper'},
    deagle  = {'deagle'},
    shotgun = {'shotgun', 'spas'},
    ar      = {'ak', 'm4'},
    smg     = {'uzi', 'mp5', 'tec9'},
    sawn    = {'sawn'},
}
local LEGACY_ORDER = {'sniper', 'deagle', 'shotgun', 'ar', 'smg', 'sawn'}

-- The look maths - ranges, clamps, the camera formula, the cm/360 and CS2
-- conversions, the aim cameras, which row applies - are sensitivity.look's
-- (host-tested). Only the slider tracks and the menu read stay here.
local L = lookM

-- Slider track ranges are what a drag covers; typed values may go to the hard
-- range, and the slider leaves an out-of-track value alone until it is dragged.
local MAIN_SLIDER_MIN,  MAIN_SLIDER_MAX  = 0.01, 2.00
local RATIO_SLIDER_MIN, RATIO_SLIDER_MAX   = 0.10, 2.00
local MAIN_MIN,  MAIN_MAX  = L.MAIN_MIN, L.MAIN_MAX
local RATIO_MIN, RATIO_MAX = L.RATIO_MIN, L.RATIO_MAX
local DRAG_STEP, FINE_STEP = 0.01, 0.001
local UI_SCALE_MIN, UI_SCALE_MAX = L.UI_SCALE_MIN, L.UI_SCALE_MAX
local DPI_MIN, DPI_MAX, DPI_DEFAULT = L.DPI_MIN, L.DPI_MAX, L.DPI_DEFAULT

local clampRange, roundTo = L.clampRange, L.roundTo
local clampMain, clampRatio, clampApplied, clampUiScale, clampDpi =
    L.clampMain, L.clampRatio, L.clampApplied, L.clampUiScale, L.clampDpi

-- ---------------------------------------------------------------------------
-- Camera math
-- ---------------------------------------------------------------------------
local K_ON_FOOT, K_AIM, FOV_ON_FOOT, FOV_AIM = L.K_ON_FOOT, L.K_AIM, L.FOV_ON_FOOT, L.FOV_AIM
local CM_PER_IN = L.CM_PER_IN

--- The Options menu Mouse Sensitivity; anything it cannot produce reads as
--- the vanilla default (sensitivity.look accel).
local function menuAccel()
    local ok, h = pcall(pad.getMouseSensitivity)
    return L.accel(ok and h or nil)
end

local function degPerCount(mul, k, fov) return L.degPerCount(mul, k, fov, menuAccel()) end
local function countsPer360(mul, k, fov) return L.countsPer360(mul, k, fov, menuAccel()) end
local function inPer360(mul, dpi, k, fov) return L.inPer360(mul, dpi, k, fov, menuAccel()) end
local function cs2Equivalent(mul) return L.cs2Equivalent(mul, menuAccel()) end
local function mainFromCs2(cs2) return L.mainFromCs2(cs2, menuAccel()) end
local function mainFromCm(cm, dpi) return L.mainFromCm(cm, dpi, menuAccel()) end

-- ---------------------------------------------------------------------------
-- Config
-- ---------------------------------------------------------------------------
Settings = {
    Enable  = ffi.new('bool[1]', true),
    uiScale = ffi.new('float[1]', 1.0),
    dpi     = ffi.new('int[1]', DPI_DEFAULT),
    schema  = ffi.new('int[1]', 5),
}

Look = {
    main    = ffi.new('float[1]', 1.00),
    ads     = ffi.new('float[1]', 1.00),
    vehicle = ffi.new('float[1]', 1.00),
}

Weapons = {}
for _, wep in ipairs(WEAPONS) do Weapons[wep.key] = ffi.new('float[1]', 1.00) end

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

local KEYBIND_ROWS = {
    {key = 'Menu', label = 'Open settings', trigger = 'KeyPressed',
     desc = 'Opens this window. Defaults to F6; /sens does the same.'},
    {key = 'Look', label = 'Test look', trigger = 'KeyPressed',
     desc = 'Releases the cursor so you can aim while this window stays open. Defaults to F7. Press again to recapture.'},
}

-- The bind set (akacross.hotkeys, UI-free): made before the load, so it holds
-- the shipped chords. Menu's action is toggleMenu (keyFunctions, below).
local bindSet = hotkeysM.set{binds = Keybinds, rows = KEYBIND_ROWS, menu = true, debounce = 0.25, log = log}

local screenRes, windows, app
if hasUI then
    local sw, sh = getScreenResolution()
    screenRes = ui.imgui.ImVec2(sw, sh)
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

-- The release (akacross.updater): the offer-only update flow every mod shares -
-- the check, the offer, /sens update, the update window, the "updated from X"
-- notice. Its state is config/sensitivity/update.json; the UI half is akacross.update_ui.
-- The in-game changelog (META-4), newest first: /sens version and the
-- "updated to" notice read it. Player-facing lines only.
local CHANGELOG = {
    ["0.5.3"] = {
        "Hides under open.mp's in-game server browser (F9) again with open.mp launcher 1.7, whose updated client it did not recognise.",
    },
    ["0.5.2"] = {
        "Hidden while open.mp's in-game server browser (F9) is open, so nothing draws over it; it comes back when the browser closes.",
    },
    ["0.5.1"] = {
        "A missing or damaged file is repaired from this version's own copy, never a newer one.",
        "Settings save themselves two seconds after you stop changing them, and when the game closes.",
        "Updates are offered, never installed on their own: Interface tab > Updates shows what an update would download, and /sens update installs it. Checking at startup is off by default.",
        "Menus and on-screen panels redraw only when something changes or you use them, which leaves more frames for the game; /perf shows what every akacross mod costs per frame.",
        "A key you have just bound no longer fires on the same press that bound it.",
        "Closing the game no longer releases graphics objects into a device that is shutting down (a crash on exit).",
        "/sens version shows this list.",
    },
}

local release = updaterM.release{
    changeLog = CHANGELOG,
    label = 'Sensitivity', mod = MOD_ID, repo = REPO_URL, version = scriptVersion,
    scriptPath = thisScriptRef.path, command = '/sens', log = log,
    say = function(t) say(t) end,
    toast = function(text, kind) if ui.notification then ui.notification.Notification(scriptName, text, kind or 'info', 8.0) end end,
    reload = function() thisScriptRef:reload() end,
}

local cfg = configM.open('sens')
-- The ranges are what the menu can set; a hand-edited or 0.4.x file is
-- clamped back inside them on load. Settings.schema (5) is the in-table
-- version the legacy conversion below reads - the file layouts are
-- akacross.config's (config/sens/layouts.txt).
cfg:register('settings', Settings, {schema = {version = 1,
    ranges = {uiScale = {UI_SCALE_MIN, UI_SCALE_MAX}, dpi = {DPI_MIN, DPI_MAX}}}})
cfg:register('look', Look, {schema = {version = 1,
    ranges = {main = {MAIN_MIN, MAIN_MAX}, ads = {RATIO_MIN, RATIO_MAX}, vehicle = {RATIO_MIN, RATIO_MAX}}}})
cfg:register('weapons', Weapons, {schema = {version = 1, ranges = (function()
    local r = {}
    for _, wep in ipairs(WEAPONS) do r[wep.key] = {RATIO_MIN, RATIO_MAX} end
    return r
end)()}})
cfg:register('keybinds', Keybinds, {clear = hotkeysM.clearSaved, schema = {version = 1}})
if hasUI then cfg:register('windows', Windows, {schema = {version = 1}}) end

-- Read before load(): cjc writes a missing file from the defaults.
local hadLook = fileReadable(cfg.dir .. 'look.json')
local settingsRaw = readFile(cfg.dir .. 'settings.json') or ''
local fileHasSchema = settingsRaw:find('"schema"', 1, true) ~= nil

release:register(cfg)   -- config/sensitivity/update.json
cfg:load()
cfg:autosave{quiet = 2000}

if hasUI then Windows.states.Settings[0] = false end

local migratedFrom
do
    --[[
        0.4.x and older, as absolute speeds: {global, zoom, groups = {key = v}}.
        groups only holds the per-gun rows that were ticked. schema 2 stored CS2
        ratios (felt ADS = Normal x Zoom), schema 1 / no schema and 3-4 stored the
        felt speed. The ini predates both and ticked every gun.
    ]]
    local function readLegacyJson()
        if not fileReadable(cfg.dir .. 'multipliers.json') then return nil end
        local legacy = configM.open('sens')
        local mul = {global = ffi.new('float[1]', 1.0), zoom = ffi.new('float[1]', 1.0)}
        local ticked = {}
        for _, key in ipairs(LEGACY_ORDER) do
            mul[key] = ffi.new('float[1]', 1.0)
            ticked[key] = ffi.new('bool[1]', false)
        end
        legacy:register('multipliers', mul, {schema = false})
        legacy:register('overrides', ticked, {schema = false})
        legacy:load('multipliers')
        if fileReadable(cfg.dir .. 'overrides.json') then legacy:load('overrides') end

        local schema = fileHasSchema and Settings.schema[0] or 1
        local hip = mul.global[0]
        local felt = schema == 2 and function(v) return hip * v end or function(v) return v end
        local out = {global = hip, zoom = felt(mul.zoom[0]), groups = {}}
        for _, key in ipairs(LEGACY_ORDER) do
            if ticked[key][0] then out.groups[key] = felt(mul[key][0]) end
        end
        return out, ('multipliers.json, schema %d'):format(schema)
    end

    local function readLegacyIni()
        local ok, inicfg = pcall(require, 'inicfg')
        if not ok or type(inicfg) ~= 'table' or type(inicfg.load) ~= 'function' then
            return nil
        end
        local c = inicfg.load(nil, 'sens')
        if type(c) ~= 'table' or type(c.main) ~= 'table' then return nil end
        local m = c.main
        local function num(v, fallback) return tonumber(v) or fallback end
        -- 1.5 had no "aiming"; sniper was the usual ADS.
        local out = {global = num(m.global, 1.0), zoom = num(m.sniper, 0.5), groups = {}}
        for _, key in ipairs(LEGACY_ORDER) do out.groups[key] = num(m[key], 0.5) end
        return out, 'sens.ini'
    end

    --- Absolute speeds -> ratios, so every speed felt before is felt after.
    local function applyLegacy(src)
        local main = clampMain(src.global)
        local zoom = (type(src.zoom) == 'number' and src.zoom > 0) and src.zoom or main
        Look.main[0] = main
        Look.ads[0] = clampRatio(zoom / main)
        Look.vehicle[0] = 1.0 -- vehicles used Normal
        for _, legacyKey in ipairs(LEGACY_ORDER) do
            local v = src.groups[legacyKey]
            for _, key in ipairs(LEGACY_GROUPS[legacyKey]) do
                Weapons[key][0] = v and clampRatio(v / zoom) or 1.0
            end
        end
    end

    if not hadLook then
        local src, from = readLegacyJson()
        if not src then src, from = readLegacyIni() end
        if src then
            applyLegacy(src)
            migratedFrom = from
            log.info(("migrated %s to main %.3f, ADS x%.3f"):format(from, Look.main[0], Look.ads[0]))
        end
    end

    -- Keys 0.4.x kept in settings.json; the merge re-creates unknown keys.
    local droppedKeys = Settings.step ~= nil or Settings.span ~= nil
    Settings.step, Settings.span = nil, nil

    Settings.schema[0] = 5
    -- The clamps are the registrations' ranges; whatever this block changed
    -- is a pending edit the autosave writes once it settles.
    if migratedFrom ~= nil or droppedKeys then cfg:touch() end
end

-- A file in which every bind is empty gets the shipped chords back; one
-- cleared by hand is left alone (akacross.hotkeys).
bindSet:repair(cfg, 'keybinds')

-- Every edit - a control, a rebind, a dragged window - is written two quiet
-- seconds after it settles (cfg:autosave); markDirty only makes the next poll
-- look at once. saveConfig is the explicit Save.
local function markDirty() cfg:touch() end
local function saveConfig() cfg:save() end

-- ---------------------------------------------------------------------------
-- Camera / weapon / aiming
-- ---------------------------------------------------------------------------
-- TheCamera is 0xB6F028; m_nActiveCam +0x59, m_aCams[3] +0x174, CCam 0x238.
-- One table rather than eight locals: the entry sits near Lua's 200-locals limit.
local CAM = {
    ACTIVE = 0xB6F081,
    BASE   = 0xB6F19C,
    STRIDE = 0x238,
    MODE   = 0x0C,      -- CCam::m_nMode, int16
    FOV    = 0xB4,      -- CCam::m_fFOV
    YAW    = 0xBC,      -- CCam::m_fHorizontalAngle
    MIRROR = 0x8CC388,  -- gCameraMode
    MAX    = 3,
}

local function activeCam()
    local index = ffi.cast('uint8_t*', CAM.ACTIVE)[0]
    if index < CAM.MAX then return CAM.BASE + index * CAM.STRIDE end
end

local function readCameraMode()
    local cam = activeCam()
    if cam then return ffi.cast('int16_t*', cam + CAM.MODE)[0] end
    return ffi.cast('int32_t*', CAM.MIRROR)[0]
end

local function cameraMode()
    local ok, value = pcall(readCameraMode)
    if not ok or type(value) ~= 'number' or value < 0 then return nil end
    return value
end

--- Active camera's yaw (radians) and FOV, or nil.
local function cameraYawFov()
    local ok, yaw, fov = pcall(function()
        local cam = activeCam()
        if not cam then return nil end
        return ffi.cast('float*', cam + CAM.YAW)[0], ffi.cast('float*', cam + CAM.FOV)[0]
    end)
    if ok then return yaw, fov end
end

local function playerExists()
    return type(doesCharExist) == 'function' and doesCharExist(PLAYER_PED)
end

local function heldWeapon()
    if not playerExists() then return 0 end
    local ok, weapon = pcall(getCurrentCharWeapon, PLAYER_PED)
    return (ok and weapon) or 0
end

local function inVehicle()
    if not playerExists() or type(isCharInAnyCar) ~= 'function' then return false end
    local ok, inCar = pcall(isCharInAnyCar, PLAYER_PED)
    return ok and inCar and true or false
end

--[[
    An aim camera always counts. Holding RMB counts only on foot: in a car
    RMB is not an aim, and drive-by aiming has its own camera (55).
]]
local function isAiming(car)
    local ok, mouse = pcall(pad.getMouse)
    return L.isAiming(cameraMode(), car, ok and mouse ~= nil and mouse.rmb ~= 0)
end

--[[
    kind is which row the menu marks: 'main', 'vehicle' or 'ads'. wep is the
    held gun's WEAPONS entry while aiming it, else nil.
]]
local liveState = {}
local function liveInfo()
    local info = liveState
    local car = inVehicle()
    local ads = isAiming(car)
    local gun = heldWeapon()
    local wep = ads and WEAPON_BY_ID[gun] or nil
    info.mul, info.kind = L.multiplier{
        main = Look.main[0], ads = Look.ads[0], vehicle = Look.vehicle[0],
        weapon = wep and Weapons[wep.key][0] or nil,
        aiming = ads, inCar = car, enabled = Settings.Enable[0],
    }
    info.gun = gun
    info.wep = wep
    return info
end

local function liveMul()
    return liveInfo().mul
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
-- /sens measure - counts per 360 in the real game
-- ---------------------------------------------------------------------------
--[[
    Raw counts come from CPad::TempMouseControllerState, this frame's
    DirectInput read before anything (this script included) scaled it. Yaw is
    the active camera's m_fHorizontalAngle, unwrapped. The camera processes
    after scripts, so yaw lags the counts by one frame; the run only ends
    after the mouse has been still, by which time the two agree.
]]
local startMeasure, pollMeasure
do
    local MEASURE_IDLE = 0.6
    local MEASURE_TIMEOUT = 60
    local measure

    local function wrapPi(a)
        while a > math.pi do a = a - 2 * math.pi end
        while a < -math.pi do a = a + 2 * math.pi end
        return a
    end

    local function predictFor(mode, fov, mul)
        if mode ~= 4 and mode ~= 53 then return nil end
        return countsPer360(mul, 2.5, fov)
    end

    local function stopMeasure(reason, color)
        measure = nil
        if reason then say(reason, color or CLR_YELLOW) end
    end

    function startMeasure()
        if measure then return stopMeasure("Measurement cancelled.") end
        local yaw, fov = cameraYawFov()
        local mode = cameraMode()
        if not yaw or not mode then
            return say("No active camera to measure.", CLR_RED)
        end
        measure = {
            counts = 0, yaw = 0, prevYaw = yaw, mode = mode, fov = fov,
            mul = liveMul(), started = os.clock(), lastMove = os.clock(),
        }
        say("Measuring. Stand still and turn the mouse one way for at least one full circle, then stop.", CLR_BLUE)
        say("Run /sens measure again to cancel.", CLR_GREY)
    end

    local function finishMeasure()
        local m = measure
        measure = nil
        local turns = math.abs(m.yaw) / (2 * math.pi)
        local counts = math.abs(m.counts) / turns
        local dpi = Settings.dpi[0]
        say(("Measured %.0f counts per 360 over %.2f turns: %.2f cm / %.2f in at %d DPI (camera mode %d, FOV %.1f, x%.3f).")
            :format(counts, turns, counts / dpi * CM_PER_IN, counts / dpi, dpi, m.mode, m.fov, m.mul), CLR_GREEN)
        local predicted = predictFor(m.mode, m.fov, m.mul)
        if predicted then
            say(("Formula predicts %.0f counts (%.2f cm): %+.1f%% off.")
                :format(predicted, predicted / dpi * CM_PER_IN, (counts / predicted - 1) * 100), CLR_BLUE)
        else
            say("No prediction for this camera mode; measure on foot (4) or while aiming (53).", CLR_GREY)
        end
        log.info(("measure: mode %d fov %.2f mul %.4f accel %.6f counts/360 %.1f predicted %s")
            :format(m.mode, m.fov, m.mul, (menuAccel()), counts, tostring(predicted)))
    end

    function pollMeasure(now)
        local m = measure
        if not m then return end
        local yaw, fov = cameraYawFov()
        local mode = cameraMode()
        if not yaw or mode ~= m.mode then
            return stopMeasure("Measurement stopped: the camera changed. Start again and keep the same view.")
        end
        if math.abs(liveMul() - m.mul) > 1e-6 then
            return stopMeasure("Measurement stopped: the sensitivity in use changed.")
        end
        local ok, temp = pcall(pad.getMouseTemp)
        local dx = ok and temp and temp.x or 0
        m.counts = m.counts + dx
        m.yaw = m.yaw + wrapPi(yaw - m.prevYaw)
        m.prevYaw = yaw
        m.fov = fov
        if dx ~= 0 then m.lastMove = now end
        if math.abs(m.yaw) >= 2 * math.pi and m.counts ~= 0 and now - m.lastMove >= MEASURE_IDLE then
            return finishMeasure()
        end
        if now - m.started > MEASURE_TIMEOUT then
            stopMeasure("Measurement timed out before a full circle.")
        end
    end
end

-- ---------------------------------------------------------------------------
-- Number-key adjuster (hold 1-4 + left/right)
-- ---------------------------------------------------------------------------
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

local pollAdjust
do
    -- 1 = main, 2 = ADS, 3 = vehicle, 4 = the gun in your hands. Shift is finer.
    local ADJUST = {
        {vk = VK_1, kind = 'main'},
        {vk = VK_2, kind = 'ads'},
        {vk = VK_3, kind = 'vehicle'},
        {vk = VK_4, kind = 'weapon'},
    }

    local lastAdj = 0
    local ADJ_EVERY = 0.08


    local function bump(kind, dir, step)
        local cdata, label, clamp
        if kind == 'main' then
            cdata, label, clamp = Look.main, "main", clampMain
        elseif kind == 'ads' then
            cdata, label, clamp = Look.ads, "ADS x", clampRatio
        elseif kind == 'vehicle' then
            cdata, label, clamp = Look.vehicle, "vehicle x", clampRatio
        else
            local wep = WEAPON_BY_ID[heldWeapon()]
            if not wep then
                printStringNow("sensitivity  no multiplier for this weapon", 900)
                return
            end
            cdata, label, clamp = Weapons[wep.key], wep.name .. " x", clampRatio
        end
        cdata[0] = clamp(roundTo(cdata[0] + dir * step, FINE_STEP))
        markDirty()
        printStringNow(string.format("sensitivity  %s  %.3f", label, cdata[0]), 900)
    end

    function pollAdjust(now)
        if now - lastAdj <= ADJ_EVERY then return end
        local right = isKeyDown(VK_RIGHT)
        local left  = isKeyDown(VK_LEFT)
        if not (right or left) or (right and left) then return end
        if inputBusy() then return end
        local step = isKeyDown(VK_SHIFT) and FINE_STEP or DRAG_STEP
        for i = 1, #ADJUST do
            local row = ADJUST[i]
            if isKeyDown(row.vk) then
                bump(row.kind, right and 1 or -1, step)
                lastAdj = now
                break
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Commands / keybinds
-- ---------------------------------------------------------------------------
local function shareText()
    local lines = {
        string.format("main %.3f", Look.main[0]),
        string.format("ads x%.3f", Look.ads[0]),
        string.format("vehicle x%.3f", Look.vehicle[0]),
        string.format("dpi %d", Settings.dpi[0]),
    }
    for _, wep in ipairs(WEAPONS) do
        local v = Weapons[wep.key][0]
        if math.abs(v - 1) > 1e-4 then
            lines[#lines + 1] = string.format("%s x%.3f", wep.key, v)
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
    say("Clipboard unavailable. Settings written to logs\\akacross.log.", CLR_YELLOW)
    log.info('copy:\n%s', text)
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

local function sourceName(info)
    if not Settings.Enable[0] then return "off" end
    if info.kind == 'ads' then return info.wep and info.wep.name or "ADS" end
    if info.kind == 'vehicle' then return "Vehicle" end
    return "Main"
end

local function statusLines()
    local info = liveInfo()
    local enabled = Settings.Enable[0]
    local dpi = Settings.dpi[0]
    local main = Look.main[0]
    local line1 = ("v%s - %s, live %s x%.3f"):format(scriptVersion,
        enabled and "{6BE86B}on{FFFFFF}" or "{E86B6B}off{FFFFFF}", sourceName(info), info.mul)
    local line2 = ("Main %.3f, ADS x%.3f, Vehicle x%.3f"):format(main, Look.ads[0], Look.vehicle[0])
    local line3 = ("%d DPI: %.2f cm/360, eDPI %.0f, CS2 %.2f"):format(dpi,
        inPer360(main, dpi, K_ON_FOOT, FOV_ON_FOOT) * CM_PER_IN, dpi * main, cs2Equivalent(main))
    return line1, line2, line3
end

local function showStatus()
    local a, b, c = statusLines()
    say(a, CLR_BLUE)
    say(b, CLR_BLUE)
    say(c, CLR_BLUE)
end

local function showHelp()
    say(("v%s - one main sensitivity, with ADS, vehicle and per-gun multipliers."):format(scriptVersion), CLR_BLUE)
    if hasUI then
        say("{6BB6E8}/sens{FFFFFF} - open settings")
    else
        say("{6BB6E8}/sens{FFFFFF} - print status (no settings window on this install)")
    end
    say("{6BB6E8}/sens on{FFFFFF} | {6BB6E8}/sens off{FFFFFF} - master switch")
    say("{6BB6E8}/sens status{FFFFFF} - what is applied right now, and cm/360")
    say("{6BB6E8}/sens measure{FFFFFF} - measure a real 360 turn in game")
    say("{6BB6E8}/sens look{FFFFFF} - release the cursor to test (menu stays open)")
    say("{6BB6E8}/sens copy{FFFFFF} | {6BB6E8}/sens log{FFFFFF} | {6BB6E8}/sens help{FFFFFF}")
    say("Hold 1 main, 2 ADS, 3 vehicle, 4 held gun, + arrows (Shift finer). F6 menu. F7 test look.")
end

local function dispatch(params)
    params = params or ""
    -- `/sens log [level|area]`: what reaches chat (akacross.log)
    local logArgs = params:match('^%s*[Ll][Oo][Gg]%f[%A]%s*(.-)%s*$')
    if logArgs then log.reply(logArgs, '/sens log') return end
    if release:command(params) then return end   -- /sens update
    local sub = tostring(params):match("^%s*(%S*)"):lower()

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
    if sub == "measure" then startMeasure() return end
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


-- ---------------------------------------------------------------------------
-- Settings window
-- ---------------------------------------------------------------------------
if hasUI then
    local imgui = ui.imgui
    local scaleM, windowM, cursorM, styleM = ui.scaleM, ui.windowM, ui.cursorM, ui.styleM
    local notification = ui.notification
    local imguiF = ui.imguiF

    local SETTINGS_DESIGN = {w = 640, h = 560}

    local ACCENT     = {0x3A / 255, 0xCF / 255, 0xDE / 255}
    local ACCENT_DIM = {0x1C / 255, 0x6E / 255, 0x78 / 255}

    -- The shared title bar plus one action: "test look" releases the cursor.
    local titleAction = {
        id = 'look',
        icon = 'L',
        onClick = toggleLook,
    }
    local titleBarOpts = {
        closeTip = 'Close (ESC)',
        onClose = function() Windows.states.Settings[0] = false end,
        actions = {titleAction},
    }

    -- The UI half every mod shares (akacross.app): the menu face with icons,
    -- the theme, the scale commit, the frame and its cursor/layer wiring.
    app = ui.appM.new{
        imgui = imgui, scale = scaleM, style = styleM, window = windowM, cursor = cursorM,
        notification = notification, fontAtlas = ui.fontAtlasM, icons = ui.uiM, imguiF = imguiF,
        name = scriptName, label = shortName:upper(), log = log,
        alive = function() return not terminating end,
        accent = ACCENT, accentDim = ACCENT_DIM, uiScale = Settings.uiScale,
        screenRes = screenRes,
        guards = {spawned = false, chatInput = false},
        titleBar = function(name, title)
            local e = windows and windows:get(name)
            if not e then return end
            local h = e.titlebarHeight and e.titlebarHeight[0]
            titleBarOpts.title = title
            titleBarOpts.color = app.titlebarFill
            titleBarOpts.scaledHeight = (h and h > 0) and h or nil
            titleAction.tip = holdCursor[0]
                and 'Test look - release the cursor (F7)'
                or 'Recapture the cursor (F7)'
            titleAction.lit = not holdCursor[0]
            styleM.titleBar(titleBarOpts)
        end,
        beforeFrame = function() updateMenuInteraction() end,
    }
    windows = app.windows

    local accentVec  = imgui.ImVec4(ACCENT[1], ACCENT[2], ACCENT[3], 1)

    -- style.card callbacks run every frame, so only rebuild their strings when
    -- the live state actually changes.
    local cardTitle, cardRight, cardStatus = "LOOK SCALING ON", "Main  1.000", "On foot: main sensitivity"
    local cardEnabled, cardKind, cardMul, cardWep
    local function refreshCard()
        local info = liveInfo()
        if cardEnabled == Settings.Enable[0] and cardKind == info.kind
            and cardMul == info.mul and cardWep == info.wep then return end
        cardEnabled = Settings.Enable[0]
        cardKind = info.kind
        cardMul = info.mul
        cardWep = info.wep
        if not Settings.Enable[0] then
            cardTitle = "LOOK SCALING OFF"
            cardRight = "Game speed"
            cardStatus = "Mouse look passes through unchanged"
            return
        end
        cardTitle = "LOOK SCALING ON"
        cardRight = string.format("Live  x%.3f", info.mul)
        if info.kind == 'ads' then
            cardStatus = info.wep and ("Aiming: main x ADS x " .. info.wep.name) or "Aiming: main x ADS"
        elseif info.kind == 'vehicle' then
            cardStatus = "In a vehicle: main x Vehicle"
        else
            cardStatus = "On foot: main sensitivity"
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
    local rowState = {}

    local function rowStateFor(id)
        local st = rowState[id]
        if not st then
            st = {sliderId = '##sl' .. id, inputId = '##in' .. id, resetId = 'Reset##rs' .. id}
            rowState[id] = st
        end
        return st
    end

    -- Wheel nudging owns the wheel while a row is hovered, so the body must not
    -- also scroll. The flag lands one frame late, which is fine.
    local wheelRowHovered, wheelRowHoveredPrev = false, false

    --[[
        [slider (track text)] [typed box] [Reset] [extra]

        The track shows spec.track (a readout, not the value) and leaves the
        value to the box beside it. Ctrl+click or double-click the track to
        type: those clicks are taken before the slider sees them, and a
        double-click undoes the jump its first click made.
    ]]
    local function valueRow(id, cdata, spec)
        local st = rowStateFor(id)
        local io = imgui.GetIO()
        local gap = scaleM.f(6)
        local inputW = scaleM.f(INPUT_W)
        local resetW = imgui.CalcTextSize("Reset").x + imgui.GetStyle().FramePadding.x * 2
        local extraW = spec.extraW or 0
        local rest = imgui.GetContentRegionAvail().x
        local sliderW = math.max(scaleM.f(80), rest - inputW - resetW - gap * 2 - (extraW > 0 and extraW + gap or 0))
        local h = imgui.GetFrameHeight()
        local changed = false

        if spec.live then
            imgui.PushStyleColor(imgui.Col.SliderGrab, accentVec)
            imgui.PushStyleColor(imgui.Col.SliderGrabActive, accentVec)
        end

        local p = imgui.GetCursorScreenPos()
        local overTrack = imgui.IsWindowHovered()
            and imgui.IsMouseHoveringRect(p, imgui.ImVec2(p.x + sliderW, p.y + h))
        -- Timed here rather than with IsMouseDoubleClicked, which never fired
        -- for a second click on the track in testing.
        local clicked = overTrack and imgui.IsMouseClicked(0)
        local double = false
        if clicked then
            local t = imgui.GetTime()
            double = st.lastClick ~= nil and t - st.lastClick <= io.MouseDoubleClickTime
            st.lastClick = not double and t or nil
        end
        local ctrlClick = clicked and io.KeyCtrl
        local intercepted = double or ctrlClick
        if intercepted then
            if double and st.preDrag then
                cdata[0] = st.preDrag
                changed = true
            end
            st.preDrag = nil
            st.focus = true
            imgui.Dummy(imgui.ImVec2(sliderW, h))
        else
            local before = cdata[0]
            imgui.PushItemWidth(sliderW)
            if imgui.SliderFloat(st.sliderId, cdata, spec.slMin, spec.slMax, spec.track or " ", 1.0) then
                cdata[0] = roundTo(cdata[0], DRAG_STEP)
                changed = true
            end
            if imgui.IsItemActivated() then st.preDrag = before end
            imgui.PopItemWidth()
        end
        if spec.tooltip and overTrack then imguiF.CustomTooltip(spec.tooltip) end

        imgui.SameLine(0, gap)
        imgui.PushItemWidth(inputW)
        -- Only on a frame that drew the real slider: 1.72 counts focusable
        -- items, and the Dummy frame is one short, so the request would land
        -- on the slider (and open its own text box) instead.
        if st.focus and not intercepted then
            imgui.SetKeyboardFocusHere(0)
            st.focus = false
        end
        if imgui.InputFloat(st.inputId, cdata, 0, 0, '%.3f', imgui.InputTextFlags.AutoSelectAll) then
            changed = true
        end
        local overInput = imgui.IsItemHovered()
        if overInput then imguiF.CustomTooltip("Type an exact value. Ctrl+click or double-click the slider to jump here.") end
        if imgui.IsItemDeactivatedAfterEdit() then
            cdata[0] = spec.clamp(roundTo(cdata[0], FINE_STEP))
            changed = true
        end
        imgui.PopItemWidth()
        if spec.live then imgui.PopStyleColor(2) end

        if overTrack or overInput then
            wheelRowHovered = true
            local wheel = io.MouseWheel
            if wheel ~= 0 and wheel == wheel then
                cdata[0] = roundTo(cdata[0] + wheel * (io.KeyShift and FINE_STEP or DRAG_STEP), FINE_STEP)
                io.MouseWheel = 0
                changed = true
            end
        end

        imgui.SameLine(0, gap)
        local atDefault = math.abs(cdata[0] - spec.default) < 1e-6
        if atDefault then imgui.PushStyleColor(imgui.Col.Text, imgui.GetStyle().Colors[imgui.Col.TextDisabled]) end
        if imgui.Button(st.resetId) and not atDefault then
            cdata[0] = spec.default
            changed = true
        end
        if atDefault then imgui.PopStyleColor() end
        imguiF.CustomTooltip(("Reset to %.2f"):format(spec.default))

        if changed then
            cdata[0] = spec.clamp(cdata[0])
            markDirty()
        end
        return changed
    end

    local function labeledRow(id, label, cdata, spec)
        if spec.live then imgui.PushStyleColor(imgui.Col.Text, accentVec) end
        imgui.AlignTextToFramePadding()
        imgui.Text("%s", label)
        if spec.live then imgui.PopStyleColor() end
        if spec.labelTip then imguiF.CustomTooltip(spec.labelTip) end
        imgui.SameLine(scaleM.f(LABEL_COL))
        return valueRow(id, cdata, spec)
    end

    local mainSpec = {
        slMin = MAIN_SLIDER_MIN, slMax = MAIN_SLIDER_MAX, default = 1.0, clamp = clampMain,
        labelTip = "Look speed on foot. 1.00 is the game's own speed at the current Options mouse sensitivity.",
        tooltip = "Drag, or scroll to nudge (Shift is finer).",
    }
    local adsSpec = {
        slMin = RATIO_SLIDER_MIN, slMax = RATIO_SLIDER_MAX, default = 1.0, clamp = clampRatio,
        labelTip = "Multiplies main while aiming. 1.00 turns exactly like walking.",
        tooltip = "Drag, or scroll to nudge (Shift is finer).",
    }
    local vehicleSpec = {
        slMin = RATIO_SLIDER_MIN, slMax = RATIO_SLIDER_MAX, default = 1.0, clamp = clampRatio,
        labelTip = "Multiplies main in a vehicle. The car camera smooths and recentres, so it has no cm/360.",
        tooltip = "Drag, or scroll to nudge (Shift is finer).",
    }
    local weaponSpecs = {}
    for _, wep in ipairs(WEAPONS) do
        weaponSpecs[wep.key] = {
            slMin = RATIO_SLIDER_MIN, slMax = RATIO_SLIDER_MAX, default = 1.0, clamp = clampRatio,
            classId = 'To class##cl' .. wep.key,
        }
    end

    -- Readouts, rebuilt only when an input to them changes.
    local readoutKey
    local mainDetail, adsDetail, dpiNote = "", "", ""
    local function fmtTrack(mul, dpi, k, fov)
        local inches = inPer360(mul, dpi, k, fov)
        return (("%.2f cm  /  %.2f in per 360"):format(inches * CM_PER_IN, inches)):gsub('%%', '%%%%')
    end
    local function refreshReadouts()
        local dpi = Settings.dpi[0]
        local main, ads, veh = Look.main[0], Look.ads[0], Look.vehicle[0]
        local accel, real = menuAccel()
        local key = table.concat({dpi, main, ads, veh, accel}, '|')
        for _, wep in ipairs(WEAPONS) do key = key .. '|' .. Weapons[wep.key][0] end
        if key == readoutKey then return end
        readoutKey = key

        local aim = main * ads
        mainSpec.track = fmtTrack(main, dpi, K_ON_FOOT, FOV_ON_FOOT)
        adsSpec.track = fmtTrack(aim, dpi, K_AIM, FOV_AIM)
        vehicleSpec.track = ("effective %.3f"):format(main * veh)
        mainDetail = ("eDPI %.0f  (%d DPI x %.3f)    CS2 %.3f"):format(dpi * main, dpi, main, cs2Equivalent(main))
        adsDetail = ("ADS eDPI %.0f    CS2 %.3f    effective %.3f"):format(dpi * aim, cs2Equivalent(aim), aim)
        for _, wep in ipairs(WEAPONS) do
            local spec = weaponSpecs[wep.key]
            local v = Weapons[wep.key][0]
            if wep.scope then
                spec.track = ("scope: speed follows the zoom, x%.3f"):format(aim * v)
            else
                spec.track = fmtTrack(aim * v, dpi, K_AIM, wep.fov)
            end
            spec.labelTip = (wep.scope
                and "%s. Multiplies ADS for this gun. The scope camera turns 3.0 x FOV/80 per count, so it slows as you zoom."
                or ("%s. Multiplies ADS for this gun. Aim camera FOV " .. wep.fov .. "."))
                :format(wep.name)
        end
        dpiNote = ("Options mouse sensitivity %.5f%s. Yaw per count = 2.5 x FOV/80 x that; on foot and aiming use FOV 70, AK/M4 50, country rifle 35.")
            :format(accel, real and "" or " (not readable here, assumed the default)")
    end

    local cmBuf  = ffi.new('float[1]', 30.0)
    local cs2Buf = ffi.new('float[1]', 1.0)
    local dpiBefore, dpiPending

    -- Not rounded: a conversion should land on the exact cm/360 it names.
    local function setMain(v, why)
        Look.main[0] = clampMain(v)
        markDirty()
        notification.Notification(scriptName, ("Main set to %.3f (%s)."):format(Look.main[0], why), "success", 4.0)
    end

    local function drawDpi()
        local dpi = Settings.dpi
        imgui.AlignTextToFramePadding()
        imgui.Text("Mouse DPI")
        imguiF.CustomTooltip("Your mouse's DPI (CPI). The game cannot read it, so enter it here. It only drives the readouts.")
        imgui.SameLine(scaleM.f(LABEL_COL))
        imgui.PushItemWidth(scaleM.f(INPUT_W))
        local before = dpi[0]
        if imgui.InputInt('##dpi', dpi, 0, 0, imgui.InputTextFlags.AutoSelectAll) then
            dpi[0] = clampDpi(dpi[0])
        end
        if imgui.IsItemActivated() then dpiBefore = before end
        if imgui.IsItemDeactivatedAfterEdit() then
            dpi[0] = clampDpi(dpi[0])
            if dpiBefore and dpiBefore ~= dpi[0] then
                dpiPending = {from = dpiBefore, to = dpi[0]}
            end
            markDirty()
        end
        imgui.PopItemWidth()

        if dpiPending then
            local newMain = clampMain(Look.main[0] * dpiPending.from / dpiPending.to)
            imgui.TextWrapped("%s", ("DPI changed from %d to %d. Rescale main from %.3f to %.4f to keep the same cm/360?")
                :format(dpiPending.from, dpiPending.to, Look.main[0], newMain))
            if imgui.Button("Keep the same feel") then
                setMain(newMain, "same cm/360 at " .. dpiPending.to .. " DPI")
                dpiPending = nil
            end
            imgui.SameLine()
            if imgui.Button("No, keep main") then dpiPending = nil end
        end

        imgui.AlignTextToFramePadding()
        imgui.Text("From cm/360")
        imguiF.CustomTooltip("Set main to turn 360 degrees in this many centimetres of mouse travel, on foot.")
        imgui.SameLine(scaleM.f(LABEL_COL))
        imgui.PushItemWidth(scaleM.f(INPUT_W))
        imgui.InputFloat('##cm', cmBuf, 0, 0, '%.2f', imgui.InputTextFlags.AutoSelectAll)
        imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button("Set##cm") and cmBuf[0] > 0 then
            setMain(mainFromCm(cmBuf[0], Settings.dpi[0]), ("%.2f cm/360"):format(cmBuf[0]))
        end

        imgui.AlignTextToFramePadding()
        imgui.Text("From CS2")
        imguiF.CustomTooltip("Set main from a Counter-Strike 2 sensitivity at the same DPI, matched by cm/360 (0.022 degrees per count).")
        imgui.SameLine(scaleM.f(LABEL_COL))
        imgui.PushItemWidth(scaleM.f(INPUT_W))
        imgui.InputFloat('##cs2', cs2Buf, 0, 0, '%.3f', imgui.InputTextFlags.AutoSelectAll)
        imgui.PopItemWidth()
        imgui.SameLine()
        if imgui.Button("Set##cs2") and cs2Buf[0] > 0 then
            setMain(mainFromCs2(cs2Buf[0]), ("CS2 %.3f"):format(cs2Buf[0]))
        end
        imgui.PushStyleColor(imgui.Col.Text, imgui.GetStyle().Colors[imgui.Col.TextDisabled])
        imgui.TextWrapped("%s", dpiNote)
        imgui.PopStyleColor()
    end

    local function drawWeapons(info)
        imgui.TextDisabled("Multiplies ADS for that gun. 1.00 aims exactly like ADS.")
        for _, class in ipairs(WEAPON_CLASSES) do
            imgui.Spacing()
            imgui.TextDisabled("%s", class.name)
            for _, wep in ipairs(class.weapons) do
                local spec = weaponSpecs[wep.key]
                spec.live = info.wep == wep
                spec.extraW = imgui.CalcTextSize("To class").x + imgui.GetStyle().FramePadding.x * 2
                labeledRow(wep.key, wep.name, Weapons[wep.key], spec)
                imgui.SameLine(0, scaleM.f(6))
                if imgui.Button(spec.classId) then
                    local v = Weapons[wep.key][0]
                    for _, other in ipairs(class.weapons) do Weapons[other.key][0] = v end
                    markDirty()
                end
                imguiF.CustomTooltip(("Apply %.3f to every %s."):format(Weapons[wep.key][0], class.name:lower()))
            end
        end
    end

    --- Height for a tab body: measured, never guessed. See akacross.style,
    --- which owns the rule now - this was one of ten identical copies of it.
    local bodySize = styleM.tabBodySize

    local function drawLook()
        local info = liveInfo()
        refreshReadouts()

        styleM.section("Sensitivity")
        mainSpec.live = info.kind == 'main'
        labeledRow("main", "Main", Look.main, mainSpec)
        imgui.TextDisabled("%s", mainDetail)

        imgui.Spacing()
        if imgui.CollapsingHeader("Aim and vehicle", imgui.TreeNodeFlags.DefaultOpen) then
            adsSpec.live = info.kind == 'ads' and info.wep == nil
            labeledRow("ads", "ADS  x", Look.ads, adsSpec)
            imgui.TextDisabled("%s", adsDetail)
            vehicleSpec.live = info.kind == 'vehicle'
            labeledRow("vehicle", "Vehicle  x", Look.vehicle, vehicleSpec)
        end
        if imgui.CollapsingHeader("Per weapon") then
            drawWeapons(info)
        end
        if imgui.CollapsingHeader("Mouse DPI and cm/360", imgui.TreeNodeFlags.DefaultOpen) then
            drawDpi()
        end
        imgui.Spacing()
        imgui.TextDisabled("The cyan row is live. F7 tests look without closing this window.")
    end

    local INTERFACE_OPTS = {
        uiScale = Settings.uiScale,
        onApply = function()
            markDirty()
            app:requestScale()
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
        ui.updateUiM.section(release)
    end

    local function drawAbout()
        imgui.Text("sensitivity v%s", scriptVersion)
        imgui.TextWrapped("One main look sensitivity for GTA SA and SA-MP, with ADS, vehicle and per-weapon multipliers on top of it.")
        styleM.section("The model")
        imgui.TextWrapped("On foot: main. In a vehicle: main x Vehicle. Aiming: main x ADS x the gun's multiplier.")
        imgui.TextWrapped("Main 1.00 is the game's own speed at your Options mouse sensitivity. Every multiplier defaults to 1.00.")
        styleM.section("Right now")
        local a, b, c = statusLines()
        imgui.TextWrapped("%s", (a:gsub('{%x%x%x%x%x%x}', '')))
        imgui.TextWrapped("%s", b)
        imgui.TextWrapped("%s", c)
        styleM.section("Keys")
        imgui.TextDisabled("Hold 1 main, 2 ADS, 3 vehicle, 4 held gun, + Left/Right. Shift is finer.")
        imgui.TextDisabled("F6 opens this window. F7 releases the cursor to test look. Escape closes it.")
        imgui.TextDisabled("Ctrl+click or double-click a slider to type. Scroll a slider to nudge.")
        imgui.TextDisabled("/sens measure counts a real 360 turn in game.")
    end

    local function rebindWindowConfig()
        if not windows then return end
        local entry = windows:get('sensitivity')
        if entry then
            entry.pos = Windows.positions.Settings
            entry.open = Windows.states.Settings
        end
    end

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
        role = windowM.ROLE_WINDOW,
        allowCursor = menuInteractive,
        -- Test-look must stop ImGui eating mouse delta, except while chat has
        -- already taken camera input and the panel should remain usable.
        allowInput = menuInteractive,
        -- Escape still closes while looking. The default is "Escape follows
        -- the cursor", which would trap you in the menu with no pointer.
        escape = true,
        onClose = function()
            holdCursor[0] = true
            dpiPending = nil
            saveConfig()
        end,
        sizer = function(size)
            size.x = scaleM.i(SETTINGS_DESIGN.w)
            size.y = scaleM.i(SETTINGS_DESIGN.h)
            scaleM.clampToScreen(size, 0.92)
        end,
        draw = function()
            styleM.card(CARD)
            ui.updateUiM.banner(release)

            if imgui.BeginTabBar("##sensTabs") then
                if imgui.BeginTabItem("Look") then
                    wheelRowHoveredPrev, wheelRowHovered = wheelRowHovered, false
                    local flags = wheelRowHoveredPrev and imgui.WindowFlags.NoScrollWithMouse or 0
                    if imgui.BeginChild("##sensLookBody", bodySize(), false, flags) then drawLook() end
                    imgui.EndChild()
                    imgui.EndTabItem()
                end
                if imgui.BeginTabItem("Keybinds") then
                    if imgui.BeginChild("##sensBindBody", bodySize(), false) then
                        bindSet:render()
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
                notification.Notification(scriptName, "Settings saved.", "success", 5.0)
            end
            imgui.SameLine()
            if imgui.Button("Copy") then copySettings() end
            imguiF.CustomTooltip("Copy main, multipliers and DPI.")
            imgui.SameLine()
            if imgui.Button("Reset to defaults") then
                local keptX = Windows.positions.Settings.x
                local keptY = Windows.positions.Settings.y
                cfg:reset()
                bindSet:reset()   -- cjc cannot reset binds; the set restores its own
                ui.interfaceM.resync(Settings.uiScale)
                rebindWindowConfig()
                local pos = Windows.positions.Settings
                pos.x, pos.y = keptX, keptY
                Windows.states.Settings[0] = true
                Settings.schema[0] = 5
                dpiPending = nil
                app:requestScale()
                saveConfig()
                notification.Notification(scriptName, "Settings reset to defaults.", "warn", 6.0)
            end
            imgui.SameLine()
            if imgui.Button("Close") then Windows.states.Settings[0] = false end
        end,
    })

    ui.updateUiM.attach(release, app)
    app:start()
end

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------
function main()
    -- the game-only half runs without SA-MP; the SA-MP half needs SAMPFUNCS
    -- (and CLEO, for its opcodes) - the SA-MP API is SAMPFUNCS'
    if type(isSampLoaded) == 'function' and isSampLoaded() and not isSampfuncsLoaded() then
        log.error('SAMPFUNCS (with CLEO) is required for the SA-MP half - chat commands are off')
    end
    if type(isSampLoaded) == 'function' and isSampLoaded() and isSampfuncsLoaded() then
        while not isSampAvailable() do wait(100) end
        release:start()   -- the post-update notice, then the startup check when turned on
        cmdM.register("sens", dispatch)
        say(("v%s loaded - %s. Type {6BB6E8}/sens help{FFFFFF} for commands."):format(
            scriptVersion, Settings.Enable[0] and "look scaling on" or "currently disabled"), CLR_BLUE)
        if migratedFrom then
            say(("Settings converted to the new model: main %.3f, ADS x%.3f. What you felt before is unchanged.")
                :format(Look.main[0], Look.ads[0]), CLR_GREEN)
        end
    end
    log.info(("ready - /sens%s"):format(hasUI and " (settings window available)" or " (no UI libraries)"))
    -- a config file the schema had to reset was backed up first; say where
    for _, note in ipairs(cfg:notes()) do say(note, CLR_YELLOW) end

    -- moondev screenshot helper opens Windows.states.Settings; keep the loop
    -- pumping so the first frame is a real menu, not a blank clear.
    while true do
        wait(0)
        cfg:poll(getGameTimer())
        local now = os.clock()
        bindSet:poll(keyFunctions)
        applyMouse()
        pollMeasure(now)
        pollAdjust(now)
    end
end

function onWindowMessage(msg, wparam, lparam)
    if not hasUI then return end
    -- An armed rebind takes the key first (Escape included: it cancels the
    -- rebind rather than closing the menu).
    if bindSet:message(msg, wparam) then return end
    if ui.windowM.escapeKey(msg, wparam, lparam) then return end
    if msg == 256 or msg == 260 then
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
    pcall(cmdM.release, quitGame)   -- our chat commands; none while the game quits
    pcall(function() cfg:flush() end)   -- file I/O, safe on quit too
end
