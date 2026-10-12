-- SPDX-License-Identifier: GPL-3.0-or-later
--[[
    sensitivity.look - the maths of one look sensitivity, with no game in it.

    What the entry used to carry as forty locals: the ranges and clamps, the
    camera formula (degrees per mouse count), the cm/360 and CS2 conversions,
    the aim-camera set, and which multiplier applies to a frame. The one input
    that comes from the game - the Options menu's mouse acceleration - is a
    parameter, so all of it runs under plain luajit (TEST-2:
    lib/sensitivity/test/sensitivity_test.lua).

    THE FORMULA. GTA turns the camera by
        delta * accel * k * (fov / 80)   radians per count
    with accel the menu's Mouse Sensitivity (CMenuManager, 0.0025 by default),
    k 2.5 for the on-foot follow camera and for aiming (FollowPed_SA,
    AimWeapon), and fov the active camera's. The mod multiplies `delta`, so a
    multiplier m gives m times that.
]]

local M = { _VERSION = '0.1.0' }

-- Hard ranges: typed values may go this far; the sliders cover less.
M.MAIN_MIN,  M.MAIN_MAX  = 0.001, 10.00
M.RATIO_MIN, M.RATIO_MAX = 0.01,  10.00
M.APPLIED_MIN, M.APPLIED_MAX = 0.0001, 100.0
M.UI_SCALE_MIN, M.UI_SCALE_MAX = 0.5, 2.0
M.DPI_MIN, M.DPI_MAX, M.DPI_DEFAULT = 50, 32000, 800

M.RAD2DEG = 180 / math.pi
M.ACCEL_DEFAULT = 0.0025           -- CMenuManager default, MenuManager.cpp
M.K_ON_FOOT, M.K_AIM = 2.5, 2.5    -- FollowPed_SA / AimWeapon
M.FOV_ON_FOOT, M.FOV_AIM = 70, 70
M.CS2_YAW = 0.022                  -- CS2 degrees per count per 1.0 sens
M.CM_PER_IN = 2.54

--- The aim cameras (CCam modes): an ADS multiplier applies while one is active.
M.ADS_CAM = {}
for _, m in ipairs({5, 7, 8, 34, 39, 40, 41, 42, 45, 46, 49, 51, 52, 53, 55, 65}) do
    M.ADS_CAM[m] = true
end

-- ------------------------------------------------------------------ clamps
function M.clampRange(v, lo, hi, fallback)
    if type(v) ~= 'number' or v ~= v then return fallback or lo end
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

function M.roundTo(v, step)
    return math.floor(v / step + 0.5) * step
end

function M.clampMain(v) return M.clampRange(v, M.MAIN_MIN, M.MAIN_MAX, 1.0) end
function M.clampRatio(v) return M.clampRange(v, M.RATIO_MIN, M.RATIO_MAX, 1.0) end
function M.clampApplied(v) return M.clampRange(v, M.APPLIED_MIN, M.APPLIED_MAX, 1.0) end
function M.clampUiScale(v) return M.clampRange(v, M.UI_SCALE_MIN, M.UI_SCALE_MAX, 1.0) end
function M.clampDpi(v)
    v = math.floor((tonumber(v) or M.DPI_DEFAULT) + 0.5)
    return M.clampRange(v, M.DPI_MIN, M.DPI_MAX, M.DPI_DEFAULT)
end

-- ------------------------------------------------------------- the camera
--- The menu acceleration as the formula should use it: anything the Options
--- menu cannot produce (a zeroed mock, a stray write) reads as the default.
--- -> accel, true when the read value was used
function M.accel(read)
    if type(read) == 'number' and read >= 1 / 6400 and read <= 1 / 100 then return read, true end
    return M.ACCEL_DEFAULT, false
end

function M.degPerCount(mul, k, fov, accel)
    return mul * k * (fov / 80) * (accel or M.ACCEL_DEFAULT) * M.RAD2DEG
end

function M.countsPer360(mul, k, fov, accel)
    local d = M.degPerCount(mul, k, fov, accel)
    if d <= 0 then return nil end
    return 360 / d
end

function M.inPer360(mul, dpi, k, fov, accel)
    local counts = M.countsPer360(mul, k, fov, accel)
    return counts and counts / dpi or nil
end

--- The CS2 sensitivity that turns as far per count as `mul` on foot.
function M.cs2Equivalent(mul, accel)
    return M.degPerCount(mul, M.K_ON_FOOT, M.FOV_ON_FOOT, accel) / M.CS2_YAW
end

--- The main multiplier for a CS2 sensitivity, or for a cm/360 at a DPI.
function M.mainFromCs2(cs2, accel)
    return M.clampMain(cs2 * M.CS2_YAW / M.degPerCount(1, M.K_ON_FOOT, M.FOV_ON_FOOT, accel))
end

function M.mainFromCm(cm, dpi, accel)
    local counts = cm / M.CM_PER_IN * dpi
    return M.clampMain((360 / counts) / M.degPerCount(1, M.K_ON_FOOT, M.FOV_ON_FOOT, accel))
end

-- -------------------------------------------------------- the live choice
--[[
    multiplier(s) -> mul, kind. Which row applies this frame and what it comes
    to, clamped to the applied range.

      s.main, s.ads, s.vehicle   the three rows
      s.weapon                   the held gun's scale while aiming it (or nil)
      s.aiming                   an aim camera, or RMB on foot
      s.inCar                    in a vehicle (RMB there is not an aim)
      s.enabled                  false -> 1 (the game's own sensitivity)

    kind is 'ads', 'vehicle' or 'main' - the row the menu marks as live.
]]
function M.multiplier(s)
    local mul, kind
    if s.aiming then
        mul, kind = s.main * s.ads * (s.weapon or 1), 'ads'
    elseif s.inCar then
        mul, kind = s.main * s.vehicle, 'vehicle'
    else
        mul, kind = s.main, 'main'
    end
    if not s.enabled then mul = 1 end
    return M.clampApplied(mul), kind
end

--- Is this camera / input an aim? An aim camera always is; RMB only on foot.
function M.isAiming(mode, inCar, rmbDown)
    if mode and M.ADS_CAM[mode] then return true end
    if inCar then return false end
    return rmbDown and true or false
end

return M
