--[[--
Kindle Astro Frame -- Phase 1 skeleton (SPEC.md).

Landscape photo frame / dashboard running entirely on the device.
Phase 1 implements the home, photo and clock screens, screen switching,
the button bar, minute updates, photo advance, location profile
switching and settings persistence. Astronomy (Phase 2), weather
(Phase 3) and the star chart (Phase 4) screens are placeholders that
say so; they never show invented data.

@module koplugin.AstroFrame
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local ImageWidget = require("ui/widget/imagewidget")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local LuaSettings = require("luasettings")
local PluginShare = require("pluginshare")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")

-- Internal modules must be required while main.lua loads: the plugin
-- folder is only on package.path during that window.
local Logic = require("astroframe_logic")
local Photos = require("astroframe_photos")
local Profiles = require("astroframe_profiles")
local Astronomy = require("astroframe_astronomy")
local Weather = require("astroframe_weather")
local StarData = require("astroframe_stardata")
local ISS = require("astroframe_iss")
local Battery = require("astroframe_battery")
local SwitchBot = require("astroframe_switchbot")
local GCal = require("astroframe_gcal")
local Aircraft = require("astroframe_aircraft")
local Satellites = require("astroframe_satellites")

local Screen = Device.screen

-- Kindle powerd property that keeps the screensaver away.
local PREVENT_SCREENSAVER =
    "lipc-set-prop com.lab126.powerd preventScreenSaver "

local function set_prevent_screensaver(on)
    os.execute(PREVENT_SCREENSAVER .. (on and "1" or "0"))
end
local VERSION = "0.36.2"

local DEFAULTS = {
    profile_id = "home",
    screen = "home",
    photo_interval = 600, -- seconds
    photo_paused = false,
    power_mode = "mains", -- "mains" (keep awake) or "battery" (allow sleep)
    rotation = "clockwise", -- landscape direction: "clockwise" or "counter"
    autostart = false,
    theme = "dark", -- "dark", "light" or "auto" (sunrise/sunset)
    home_content = "photo", -- "photo", "star" or "solar"
    auto_switch = true, -- time-of-day default screen (SPEC 4.7)
    night_dim = true, -- dim the frontlight 23:00-06:00
    ultra_low_power = false, -- 15-min updates, dim light, sleep allowed
    light_mode = "auto", -- "auto" (low-res device), "on" or "off"
    clock_analog = false,
    gcal = false,
    gcal_recurring = true,
    gcal_dots = true,
    switchbot = false, -- SwitchBot meter temperature (opt-in)
    star_labels = true, -- constellation / star / planet names on the chart
    star_lines = true, -- constellation lines on the chart
    star_aircraft = false, -- adsb.fi aircraft layer on the chart (opt-in)
    star_satellites = true, -- bright satellites (CelesTrak visual)
    photo_dir = nil, -- nil = Photos.default_dir()
}

local BUTTONS = {
    { id = "home", label = "ホーム" },
    { id = "calendar", label = "カレンダー" },
    { id = "clock", label = "時計" },
    { id = "astro", label = "天文" },
    { id = "weather", label = "天気" },
    { id = "starchart", label = "星図" },
    { id = "settings", label = "設定" },
    { id = "close", label = "閉じる" },
}

local PLACEHOLDERS = {}

--------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------

local Settings = {}
Settings.__index = Settings

function Settings:new()
    local o = {
        store = LuaSettings:open(DataStorage:getSettingsDir() .. "/astroframe.lua"),
        data = {},
    }
    setmetatable(o, self)
    for k, v in pairs(DEFAULTS) do
        local saved = o.store:readSetting(k)
        if saved ~= nil then
            o.data[k] = saved
        else
            o.data[k] = v
        end
    end
    return o
end

function Settings:get(key)
    return self.data[key]
end

function Settings:set(key, value)
    self.data[key] = value
    self.store:saveSetting(key, value)
    self.store:flush()
end

--------------------------------------------------------------------------
-- Drawing helpers
--------------------------------------------------------------------------

local default_fg = Blitbuffer.COLOR_BLACK

-- Font point-size multiplier for low-DPI panels, set by
-- Frame:_layout from Logic.font_factor. Callers pass
-- size * layout_scale (pixel ratio); without this factor the
-- point size is converted through the panel DPI a second time
-- and text on an 800x600/167ppi Kindle Basic renders at about
-- half the physical size of the 300ppi reference panel. On the
-- PW3 the factor is 1 and rendering is unchanged.
local font_factor = 1

local function face_for(bold, size)
    return Font:getFace(bold and "tfont" or "cfont",
        math.max(6, math.floor(size * font_factor + 0.5)))
end

local function make_text_widget(text, size, bold, color)
    return TextWidget:new{
        text = text,
        face = face_for(bold, size),
        fgcolor = color or default_fg,
    }
end

local function paint_text_widget(bb, w, x, y)
    local dimen = w:getSize()
    w:paintTo(bb, x, y)
    if w.free then w:free() end
    return dimen
end

local function draw_text(bb, text, x, y, size, bold, color)
    return paint_text_widget(bb,
        make_text_widget(text, size, bold, color), x, y)
end

local function draw_text_centered(bb, text, cx, y, size, bold, color)
    local w = make_text_widget(text, size, bold, color)
    local dimen = w:getSize()
    return paint_text_widget(bb, w,
        math.floor(cx - dimen.w / 2), y)
end

local GRAY = Blitbuffer.COLOR_GRAY or Blitbuffer.COLOR_DARK_GRAY
    or Blitbuffer.COLOR_BLACK
local LIGHT_GRAY = Blitbuffer.COLOR_LIGHT_GRAY or GRAY
local DARK_GRAY = Blitbuffer.COLOR_DARK_GRAY or GRAY
-- A step darker than DARK_GRAY for light-theme secondary text.
local DARKER_GRAY = DARK_GRAY
if Blitbuffer.Color8 then
    local ok, c = pcall(Blitbuffer.Color8, 0x55)
    if ok and c then DARKER_GRAY = c end
end

-- Measured text sizes, cached: settings rows and the button
-- bar measure the same labels on every paint, and TextWidget
-- creation+measurement is a visible cost on a Basic. The cache
-- is keyed by text, size, weight and the DPI font factor, and
-- cleared wholesale when it grows past a bound.
local text_width_cache = {}
local text_width_cache_count = 0
local function text_width(text, size, bold)
    local key = text .. "\0" .. size .. "\0"
        .. (bold and "b" or "r") .. "\0" .. font_factor
    local cached = text_width_cache[key]
    if cached then return cached end
    local w = make_text_widget(text, size, bold)
    local dimen = w:getSize()
    if w.free then w:free() end
    if text_width_cache_count >= 512 then
        text_width_cache = {}
        text_width_cache_count = 0
    end
    text_width_cache[key] = dimen
    text_width_cache_count = text_width_cache_count + 1
    return dimen
end

-- Draw text shrunk until it fits max_w. Font sizes are points and the
-- panel renders them roughly 1.7x larger in pixels, so nominal sizes
-- from a pixel layout overflow; measuring is the only safe way.
local function draw_text_fit(bb, text, cx, y, max_w, size, bold, color)
    -- Pick the size from cached measurements first so only one
    -- TextWidget is created (the one that is painted).
    while size > 8 and text_width(text, size, bold).w > max_w do
        size = math.floor(size * 0.9)
    end
    return draw_text_centered(bb, text, cx, y, size, bold, color)
end


local function shell_output(cmd)
    local ok, out = pcall(function()
        local pipe = io.popen(cmd .. " 2>/dev/null")
        if not pipe then return nil end
        local text = pipe:read("*a")
        pipe:close()
        return text
    end)
    if not ok or not out then return nil end
    out = out:gsub("%s+$", "")
    if out == "" then return nil end
    return out
end

local function battery_info()
    local ok, capacity, charging = pcall(function()
        local powerd = Device:getPowerDevice()
        return powerd:getCapacity(), powerd:isCharging()
    end)
    if not ok or capacity == nil then
        return nil, false
    end
    return capacity, charging
end

local function battery_text()
    local capacity, charging = battery_info()
    if capacity == nil then
        return ""
    end
    return string.format("電池 %d%%%s", capacity,
        charging and "（充電中）" or "")
end

-- Battery outline icon with charge fill, centred at (cx, cy).
-- Returns the total width drawn including the percent label.
local function paint_battery(bb, cx, cy, scale, color)
    local capacity, charging = battery_info()
    if capacity == nil then
        return 0
    end
    local w = math.floor(56 * scale)
    local h = math.floor(28 * scale)
    local label = string.format("%d%%%s", capacity, charging and "+" or "")
    local ldim = text_width(label, math.floor(15 * scale), false)
    local lw = ldim.w
    local total = w + math.floor(10 * scale) + lw
    local x = math.floor(cx - total / 2)
    local y = math.floor(cy - h / 2)
    -- Outline (4 edges) and terminal cap.
    bb:paintRect(x, y, w, 2, color)
    bb:paintRect(x, y + h - 2, w, 2, color)
    bb:paintRect(x, y, 2, h, color)
    bb:paintRect(x + w - 2, y, 2, h, color)
    bb:paintRect(x + w + 2, y + math.floor(h / 4), 4,
        math.floor(h / 2), color)
    local fill_w = math.floor((w - 8) * math.max(0,
        math.min(100, capacity)) / 100)
    if fill_w > 0 then
        bb:paintRect(x + 4, y + 4, fill_w, h - 8, color)
    end
    draw_text(bb, label, x + w + math.floor(10 * scale),
        y + math.floor((h - ldim.h) / 2) - math.floor(3 * scale),
        math.floor(15 * scale), false, color)
    return total
end

-- Anomaly icons (vector-drawn, centred at cx, cy, ~44px box).
local function paint_icon_battery_low(bb, cx, cy, scale, color)
    local w, h = math.floor(52 * scale), math.floor(28 * scale)
    local x, y = math.floor(cx - w / 2), math.floor(cy - h / 2)
    bb:paintRect(x, y, w, 3, color)
    bb:paintRect(x, y + h - 3, w, 3, color)
    bb:paintRect(x, y, 3, h, color)
    bb:paintRect(x + w - 3, y, 3, h, color)
    bb:paintRect(x + w + 2, y + math.floor(h / 4), 4,
        math.floor(h / 2), color)
    bb:paintRect(x + 5, y + 5, math.floor(8 * scale), h - 10, color)
    draw_text(bb, "!", cx + math.floor(10 * scale),
        cy - math.floor(16 * scale), math.floor(20 * scale), true, color)
end

local function paint_icon_no_power(bb, cx, cy, scale, color)
    -- Plug body with two prongs and a slash.
    local w = math.floor(30 * scale)
    local x = math.floor(cx - w / 2)
    local y = math.floor(cy - 6 * scale)
    bb:paintRect(x + math.floor(6 * scale), y - math.floor(20 * scale),
        4, math.floor(16 * scale), color)
    bb:paintRect(x + w - math.floor(10 * scale),
        y - math.floor(20 * scale), 4, math.floor(16 * scale), color)
    bb:paintRect(x, y - math.floor(6 * scale), w,
        math.floor(20 * scale), color)
    bb:paintRect(cx - 2, y + math.floor(14 * scale), 4,
        math.floor(16 * scale), color)
    for i = 0, 20 do
        local t = i / 20
        bb:paintRect(math.floor(cx - 26 * scale + 52 * scale * t),
            math.floor(cy + 24 * scale - 48 * scale * t), 4, 4, color)
    end
end

local function paint_icon_no_wifi(bb, cx, cy, scale, color)
    -- Wi-Fi arcs (concentric ring segments) with a slash.
    for _, r in ipairs({ 12, 22, 32 }) do
        local rr = r * scale
        for deg = 225, 315, 6 do
            local rad = math.rad(deg)
            bb:paintRect(math.floor(cx + rr * math.cos(rad)) - 2,
                math.floor(cy + 14 * scale + rr * math.sin(rad)) - 2,
                4, 4, color)
        end
    end
    bb:paintRect(cx - 3, math.floor(cy + 12 * scale), 6, 6, color)
    for i = 0, 20 do
        local t = i / 20
        bb:paintRect(math.floor(cx - 26 * scale + 52 * scale * t),
            math.floor(cy + 24 * scale - 48 * scale * t), 4, 4, color)
    end
end

--------------------------------------------------------------------------
-- Frame widget (full-screen dashboard)
--------------------------------------------------------------------------

local Frame = InputContainer:extend{
    name = "astroframe_frame",
    settings = nil,
    on_close = nil,
}

function Frame:init()
    self.dimen = Geom:new{
        x = 0, y = 0,
        w = Screen:getWidth(), h = Screen:getHeight(),
    }
    self.screen_id = self.settings:get("screen") or "home"
    if not Logic.SCREEN_LABELS[self.screen_id] then
        self.screen_id = "home"
    end
    self.photo_dir = self.settings:get("photo_dir") or Photos.default_dir()
    self.playlist = Logic.Playlist:new(Photos.scan(self.photo_dir))
    self.current_photo = self.playlist:next()
    self.photo_widget = nil
    self.photo_widget_path = nil
    self.timers = {}
    self.closed = false

    self:registerTouchZones({
        {
            id = "astroframe_tap",
            ges = "tap",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            handler = function(ges) return self:onTap(ges) end,
        },
        {
            id = "astroframe_hold",
            ges = "hold",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            handler = function(ges) return self:onHold(ges) end,
        },
        {
            id = "astroframe_swipe",
            ges = "swipe",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            handler = function(ges) return self:onSwipe(ges) end,
        },
        {
            id = "astroframe_two_finger_tap",
            ges = "two_finger_tap",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            handler = function(ges) return self:onTwoFingerTap(ges) end,
        },
    })

    self:_sync_keep_awake()
    self:_apply_screensaver()
    self:_battery_log_sample()
    self:_schedule_minute_tick()
    self:_schedule_photo_tick()
    self:_phase5_tick()
    self:_schedule_rtc_wake()
end

-- Panel DPI: ask the screen/device first, fall back to a
-- resolution-based estimate (800x600 class = 167 ppi).
function Frame:_dpi(w, h)
    local dpi = nil
    if Screen.getDPI then
        local ok, v = pcall(function() return Screen:getDPI() end)
        if ok then dpi = tonumber(v) end
    end
    dpi = dpi or tonumber(Screen.dpi) or tonumber(Device.dpi)
    if not dpi or dpi <= 0 then
        dpi = Logic.estimate_dpi(w, h)
    end
    return dpi
end

function Frame:_light_mode(w, h)
    w = w or Screen:getWidth()
    h = h or Screen:getHeight()
    return Logic.light_mode(self.settings:get("light_mode"),
        w, h, Device.model)
end

-- Layout metrics, scaled from the 1448x1072 reference panel.
-- Position scale is the pixel ratio; font sizes additionally get
-- the DPI factor (see font_factor above) so physical text size
-- matches the reference panel on low-DPI devices.
function Frame:_layout()
    local w, h = Screen:getWidth(), Screen:getHeight()
    local scale = math.min(w / 1448, h / 1072)
    local bar_h = math.floor(64 * scale)
    font_factor = Logic.font_factor(self:_dpi(w, h))
    return {
        w = w, h = h, scale = scale,
        bar_h = bar_h,
        content_h = h - bar_h,
        light = self:_light_mode(w, h),
        font_factor = font_factor,
    }
end

function Frame:_profile()
    return Profiles.get(self.settings:get("profile_id"))
end

-- Colour palette for the current theme. Every screen paints through
-- this, so dark/light switching is uniform.
function Frame:_theme()
    local palette
    local mode = self.settings:get("theme")
    if mode == "auto" then
        local profile = self:_profile()
        local alt = Astronomy.sun_altitude_fn(profile.lat, profile.lon)(
            Astronomy.jd_from_unix(os.time()))
        mode = alt > 0 and "light" or "dark"
    end
    if mode == "light" then
        palette = {
            bg = Blitbuffer.COLOR_WHITE, fg = Blitbuffer.COLOR_BLACK,
            sub = DARKER_GRAY, faint = DARK_GRAY, line = GRAY,
            moon_lit = LIGHT_GRAY,
        }
    else
        palette = {
            bg = Blitbuffer.COLOR_BLACK, fg = Blitbuffer.COLOR_WHITE,
            sub = LIGHT_GRAY, faint = GRAY, line = DARK_GRAY,
            moon_lit = Blitbuffer.COLOR_WHITE,
        }
    end
    default_fg = palette.fg
    return palette
end

--------------------------------------------------------------------------
-- Keep-awake (mains mode). Balanced: everything set here is restored in
-- _stop_keep_awake, which runs on close and on widget teardown.
--------------------------------------------------------------------------

-- Effective power mode: "auto" follows the charger (charging =
-- mains/keep awake, unplugged = battery/allow sleep).
function Frame:_power_mode()
    local mode = self.settings:get("power_mode")
    if mode ~= "auto" then return mode end
    local _, charging = battery_info()
    return charging and "mains" or "battery"
end

-- Is the Kindle framework (cvm) running? When KOReader was started
-- with "no framework", cvm is absent, so nothing overwrites the
-- e-ink screen on suspend and ultra low power may really sleep.
function Frame:_framework_running()
    if self._framework_running_cache ~= nil then
        return self._framework_running_cache
    end
    -- Do not pipe through grep -c: if "ps aux" is unsupported it
    -- fails with no output and grep would still print 0, which
    -- would look exactly like "cvm is absent". Read the process
    -- list itself, fall back to plain ps, and treat a failed
    -- listing as "framework running" (the safe side: keep the
    -- dashboard awake rather than risk the lock screen).
    local out = shell_output("ps aux 2>/dev/null")
        or shell_output("ps 2>/dev/null")
    if not out then
        self._framework_running_cache = true
    else
        self._framework_running_cache =
            out:find("cvm", 1, true) ~= nil
    end
    return self._framework_running_cache
end

function Frame:_ultra_can_sleep()
    return self.settings:get("ultra_low_power")
        and Device:isKindle()
        and not self:_framework_running()
end

function Frame:_start_keep_awake()
    if self._keep_awake then return end
    -- Sleep is suppressed in every power mode, battery included:
    -- the dashboard stays on screen and only the refresh cadence
    -- changes (battery/ultra: every 15 minutes).
    self._prev_pause_auto_suspend = PluginShare.pause_auto_suspend
    self._prev_keepalive = PluginShare.keepalive
    PluginShare.pause_auto_suspend = true
    -- Tells the autosuspend plugin not to reset the Kindle t1 timeout,
    -- which would crash powerd while preventScreenSaver is on.
    PluginShare.keepalive = true
    if Device:isKindle() then
        set_prevent_screensaver(true)
    end
    self._keep_awake = true
end

-- While sleep is allowed, KOReader's sleep screen would replace the
-- dashboard with the Kindle screensaver image. Switch it to
-- "leave screen as-is" (screensaver_type = "disable") and restore
-- the previous setting afterwards.
function Frame:_set_screensaver_type(value)
    if G_reader_settings then
        if value then
            G_reader_settings:saveSetting("screensaver_type", value)
        else
            G_reader_settings:delSetting("screensaver_type")
        end
    end
    -- The Screensaver module caches the type at setup; update the
    -- live module too, or the change only applies after a restart.
    local ok, Screensaver = pcall(require, "ui/screensaver")
    if ok and Screensaver then
        Screensaver.screensaver_type = value or "cover"
    end
end

function Frame:_apply_screensaver()
    if not G_reader_settings then return end
    local sleep_allowed = self:_ultra_can_sleep()
    if sleep_allowed then
        if self._prev_screensaver_type == nil then
            self._prev_screensaver_type =
                G_reader_settings:readSetting("screensaver_type")
                or false
            self:_set_screensaver_type("disable")
        end
    elseif self._prev_screensaver_type ~= nil then
        local prev = self._prev_screensaver_type
        self._prev_screensaver_type = nil
        self:_set_screensaver_type(prev or nil)
    end
end

function Frame:_stop_keep_awake()
    if not self._keep_awake then
        -- Still clear preventScreenSaver: a previous run may have
        -- left it set (e.g. ultra was already ON at frame open).
        if Device:isKindle() then
            set_prevent_screensaver(false)
        end
        return
    end
    self._keep_awake = false
    PluginShare.pause_auto_suspend = self._prev_pause_auto_suspend
    PluginShare.keepalive = self._prev_keepalive
    if Device:isKindle() then
        set_prevent_screensaver(false)
    end
end

-- Single decision point for sleep suppression. Ultra low power
-- with no framework is the only state that may really sleep;
-- every other state keeps the dashboard awake. All entry points
-- (frame open, power-mode toggle, ultra toggle, charger change
-- in auto mode) go through here, so a persisted ultra ON is
-- honoured on restart instead of being overridden at open.
function Frame:_sync_keep_awake()
    if self:_ultra_can_sleep() then
        self:_stop_keep_awake()
    else
        self:_start_keep_awake()
    end
end

--------------------------------------------------------------------------
-- Timers
--------------------------------------------------------------------------

function Frame:_schedule(delay, fn)
    local task
    task = function()
        self.timers[task] = nil
        if not self.closed then
            fn()
        end
    end
    self.timers[task] = true
    UIManager:scheduleIn(delay, task)
    return task
end

function Frame:_cancel_timers()
    for task in pairs(self.timers) do
        UIManager:unschedule(task)
    end
    self.timers = {}
end

--------------------------------------------------------------------------
-- Phase 5: automatic switching, warning alerts, night dimming,
-- battery-mode RTC wakeups
--------------------------------------------------------------------------

function Frame:_apply_night_dim()
    local hour = os.date("*t").hour
    local night = hour >= 23 or hour < 6
    local ok, powerd = pcall(function()
        return Device:getPowerDevice()
    end)
    if not ok or not powerd or not powerd.setIntensity then
        return
    end
    local function intensity()
        local ok2, v = pcall(function()
            if powerd.frontlightIntensity then
                return powerd:frontlightIntensity()
            end
            return powerd.fl_intensity
        end)
        return ok2 and v or nil
    end
    -- Ultra-low-power turns the frontlight fully off; night
    -- dimming only lowers it to 2.
    local target = nil
    if self.settings:get("ultra_low_power") then
        target = 0
    elseif night and self.settings:get("night_dim") then
        target = 2
    end
    if target ~= nil then
        local cur = intensity()
        if cur and cur > target then
            if self._saved_intensity == nil then
                -- Remember a usable brightness even when the light
                -- was already dimmed/off, so leaving ultra-low-power
                -- does not restore darkness.
                self._saved_intensity = self.settings:get("brightness")
                    or math.max(cur, 12)
            end
            pcall(function() powerd:setIntensity(target) end)
        end
    elseif self._saved_intensity ~= nil then
        local saved = self._saved_intensity
        self._saved_intensity = nil
        pcall(function() powerd:setIntensity(saved) end)
    end
end

function Frame:_restore_frontlight()
    if self._saved_intensity == nil then
        return
    end
    local saved = self._saved_intensity
    self._saved_intensity = nil
    pcall(function()
        Device:getPowerDevice():setIntensity(saved)
    end)
end

-- Runs every minute: warning detection, automatic screen switching,
-- night dimming.
function Frame:_phase5_tick()
    local now = os.time()
    if self.settings:get("ultra_low_power") then
        -- No weather fetch, no auto switching: just dim and return.
        self:_apply_night_dim()
        return
    end
    -- New warning/advisory: jump to home so it is seen (SPEC 4.7).
    local weather = self:_weather_data()
    if weather and weather.warnings then
        local codes = {}
        for _, warning in ipairs(weather.warnings) do
            codes[warning.code] = true
        end
        if self._known_warnings then
            for code in pairs(codes) do
                if not self._known_warnings[code]
                    and self.screen_id ~= "home" then
                    self:show_screen("home", false)
                    self._hold_until = now + 1800
                    break
                end
            end
        end
        self._known_warnings = codes
    end
    -- Time-of-day default screen.
    if self.settings:get("auto_switch")
        and self.screen_id ~= "settings"
        and now >= (self._hold_until or 0) then
        local data = self:_astro_data()
        local dusk_ts = data and data.sun.astronomical_dusk
            and math.floor(Astronomy.jd_to_unix(
                data.sun.astronomical_dusk)) or nil
        local target = Logic.auto_screen(os.date("*t").hour, now, dusk_ts)
        if target ~= self.screen_id then
            self:show_screen(target, false)
        end
    end
    self:_apply_night_dim()
end

-- Battery mode: RTC wakeup every 20 minutes (60 when low) to refresh
-- the screen, then the device may sleep again. Whether the wakeup is
-- stable on the PW3 is a device-verification item (SPEC 7).
function Frame:_schedule_rtc_wake()
    self:_cancel_rtc_wake()
    if not Device.wakeup_mgr then return end
    local interval
    if self:_ultra_can_sleep() then
        interval = 900
    elseif self:_power_mode() == "battery"
        and not self.settings:get("ultra_low_power") then
        local capacity = battery_info()
        interval = (capacity and capacity < 20) and 3600 or 1200
    else
        return
    end
    self._rtc_callback = function()
        if self.closed then
            return
        end
        self:_battery_log_sample()
        self:_phase5_tick()
        UIManager:setDirty(self, "full")
        self:_schedule_rtc_wake()
    end
    pcall(function()
        Device.wakeup_mgr:addTask(interval, self._rtc_callback)
    end)
end

function Frame:_cancel_rtc_wake()
    if self._rtc_callback and Device.wakeup_mgr then
        pcall(function()
            Device.wakeup_mgr:removeTasks(nil, self._rtc_callback)
        end)
    end
    self._rtc_callback = nil
end

-- Per-minute maintenance: battery log, sleep-inhibit refresh,
-- Wi-Fi check/reconnect, charge-state sync and fetch ticks.
-- Each fetch tick keeps its own interval guard.
function Frame:_wifi_check()
    self._wifi_ok = Logic.wifi_connected(
        shell_output("ip -4 addr show"))
    self._wifi_check_at = os.time()
end

-- One deferred Wi-Fi check for the first paint, before the
-- maintenance tick has run.
function Frame:_schedule_wifi_check()
    if self._wifi_check_pending or self.closed then return end
    self._wifi_check_pending = true
    self:_schedule(0.1, function()
        self._wifi_check_pending = false
        self:_wifi_check()
        if not self._wifi_ok then
            self:_wifi_reconnect(false)
        end
        UIManager:setDirty(self,
            Logic.transition_refresh(self:_light_mode()))
    end)
end

function Frame:_maintenance_tick()
    self:_battery_log_sample()
    if self._keep_awake and Device:isKindle() then
        set_prevent_screensaver(true)
    end
    self:_wifi_check()
    if not self._wifi_ok then
        self:_wifi_reconnect(false)
    end
    if self.settings:get("power_mode") == "auto" then
        local _, charging = battery_info()
        if charging ~= self._last_charging then
            self._last_charging = charging
            self:_sync_keep_awake()
            self:_schedule_rtc_wake()
            self:_apply_screensaver()
        end
    end
    if not self.settings:get("ultra_low_power") then
        self:_switchbot_tick()
        self:_gcal_tick()
        self:_aircraft_tick()
        self:_satellite_tick()
    end
end

function Frame:_schedule_minute_tick()
    self:_schedule(Logic.seconds_to_next_minute(os.time()), function()
        local minute = os.date("*t").min
        local ultra = self.settings:get("ultra_low_power")
        local light = self:_light_mode()
        -- Light mode: the maintenance itself (shell forks for
        -- ip/lipc) is the load on a Basic, so run it every
        -- 5 minutes instead of every minute. Ultra-low-power
        -- keeps its established every-minute maintenance.
        if not light or ultra
            or Logic.light_maintenance_due(minute) then
            self:_maintenance_tick()
        end
        if (ultra or self:_power_mode() == "battery")
            and minute % 15 ~= 0 then
            self:_schedule_minute_tick()
            return
        end
        -- Light mode redraws: clock every 5 minutes (display
        -- can lag up to 5 minutes), other screens every 10.
        if light and not ultra
            and self:_power_mode() ~= "battery"
            and not Logic.light_redraw_due(minute, self.screen_id) then
            self:_schedule_minute_tick()
            return
        end
        self:_phase5_tick()
        -- Burn-in / ghosting prevention: a full (flashing) refresh
        -- every 30 minutes clears residual images on the e-ink
        -- panel (every 60 minutes in light mode).
        self._minute_count = (self._minute_count or 0) + 1
        local full_every = light and (self.screen_id == "clock"
            and 12 or 6) or 30
        if self._minute_count % full_every == 0 then
            UIManager:setDirty(self, "full")
        elseif self.screen_id == "home" or self.screen_id == "clock"
            or self.screen_id == "calendar" or self.screen_id == "astro"
            or self.screen_id == "starchart" then
            UIManager:setDirty(self, "ui")
        end
        self:_schedule_minute_tick()
    end)
end

-- Star chart layers (aircraft / bright satellites). Fetching
-- happens here (minute tick / screen entry), never while painting,
-- only while the chart is actually on screen, and never in ultra
-- low power mode.
function Frame:_star_layer_visible()
    if self.screen_id == "starchart" then
        return (self._star_page or 1) == 1
    end
    return self.screen_id == "home"
        and self.settings:get("home_content") == "star"
end

function Frame:_aircraft_tick(from_entry)
    if not self.settings:get("star_aircraft")
        or self.settings:get("ultra_low_power")
        or self:_light_mode()
        or not self:_star_layer_visible() then
        return
    end
    -- In battery mode the screen only redraws every 15 minutes, so
    -- polling every 120 seconds would fetch positions that are
    -- never drawn. Poll on the redraw boundary instead; entering
    -- the screen still fetches once.
    if not from_entry and self:_power_mode() == "battery"
        and os.date("*t").min % 15 ~= 0 then
        return
    end
    local profile = self:_profile()
    local now = os.time()
    if self._aircraft_profile and self._aircraft_profile ~= profile.id then
        -- Positions for the previous location must not be drawn
        -- over the new one if the refetch fails.
        self._aircraft_list = nil
        self._aircraft_fetched_at = nil
        self._aircraft_stale = false
    end
    if self._aircraft_profile == profile.id
        and self._aircraft_attempt_at
        and now - self._aircraft_attempt_at
            < Aircraft.POLL_INTERVAL then
        return
    end
    self._aircraft_attempt_at = now
    self._aircraft_profile = profile.id
    local list = Aircraft.fetch(profile.lat, profile.lon, VERSION)
    if not list then
        -- Keep the previous list briefly; the freshness note marks
        -- it. After 10 minutes the positions are meaningless
        -- (cruise speed moves an aircraft ~150 km), so drop them.
        if self._aircraft_fetched_at
            and now - self._aircraft_fetched_at >= 600 then
            self._aircraft_list = nil
            self._aircraft_fetched_at = nil
            self._aircraft_stale = false
        else
            self._aircraft_stale = true
        end
        return
    end
    self._aircraft_stale = false
    self._aircraft_fetched_at = now
    -- adsbdb enrichment: cached entries apply to every drawn
    -- aircraft; at most 2 fresh lookups per fetch.
    local dir = DataStorage:getSettingsDir()
    if not self._adsbdb_cache then
        self._adsbdb_cache = Aircraft.load_cache(dir)
    end
    local lookups = 0
    local cache_dirty = false
    for _, ac in ipairs(list) do
        local key = Aircraft.cache_key(ac)
        local meta, needs_fetch =
            Aircraft.cache_lookup(self._adsbdb_cache, key, now)
        ac.meta = meta
        if needs_fetch and key
            and lookups < Aircraft.ADSBDB_MAX_PER_FETCH then
            lookups = lookups + 1
            local fresh, code = Aircraft.fetch_meta(ac, VERSION)
            if fresh then
                ac.meta = fresh
                Aircraft.cache_store(self._adsbdb_cache, key,
                    fresh, "ok", now)
                cache_dirty = true
            elseif code == 404 then
                Aircraft.cache_store(self._adsbdb_cache, key,
                    nil, "404", now)
                cache_dirty = true
            end
            -- Other failures are not cached; the callsign-only
            -- label stays.
        end
    end
    if cache_dirty then
        Aircraft.save_cache(dir, self._adsbdb_cache)
    end
    self._aircraft_list = list
end

function Frame:_satellite_tick()
    if not self.settings:get("star_satellites")
        or self.settings:get("ultra_low_power")
        or self:_light_mode()
        or not self:_star_layer_visible() then
        return
    end
    local now = os.time()
    if self._satellite_checked_at
        and now - self._satellite_checked_at < 3600 then
        return
    end
    self._satellite_entries = Satellites.refresh(
        DataStorage:getSettingsDir(), VERSION, true)
    -- With no cached TLE group (e.g. the first fetch failed while
    -- Wi-Fi was down), retry in 5 minutes instead of waiting the
    -- full hour.
    if self._satellite_entries and #self._satellite_entries > 0 then
        self._satellite_checked_at = now
    else
        self._satellite_checked_at = now - 3600 + 300
    end
end

-- Currently visible bright satellites (memoised for a minute;
-- reads only the TLE cache, never the network).
function Frame:_visible_satellites()
    if not self.settings:get("star_satellites")
        or self:_light_mode() then
        return {}
    end
    local profile = self:_profile()
    local now = os.time()
    if self._satellite_visible
        and self._satellite_visible_profile == profile.id
        and now - (self._satellite_visible_at or 0) < 60 then
        return self._satellite_visible
    end
    if not self._satellite_entries then
        self._satellite_entries = Satellites.load_cached(
            DataStorage:getSettingsDir())
    end
    local jd = Astronomy.jd_from_unix(now)
    local sun = Astronomy.sun_position(jd)
    local sun_h = Astronomy.equatorial_to_horizontal(
        sun.ra, sun.dec, jd, profile.lat, profile.lon)
    local ra, dec = math.rad(sun.ra), math.rad(sun.dec)
    local visible = Satellites.visible(self._satellite_entries,
        now, profile.lat, profile.lon, sun_h.altitude, {
            x = math.cos(dec) * math.cos(ra),
            y = math.cos(dec) * math.sin(ra),
            z = math.sin(dec),
        })
    self._satellite_visible = visible
    self._satellite_visible_at = now
    self._satellite_visible_profile = profile.id
    return visible
end

function Frame:_schedule_photo_tick()
    local interval = Logic.photo_interval(
        self.settings:get("photo_interval"), self:_light_mode())
    self:_schedule(interval, function()
        if not self.settings:get("ultra_low_power")
            and not self.settings:get("photo_paused")
            and self.screen_id == "home" then
            self:advance_photo()
        end
        self:_schedule_photo_tick()
    end)
end

function Frame:advance_photo()
    local path = self.playlist:next()
    if path ~= self.current_photo then
        self.current_photo = path
        UIManager:setDirty(self, "full")
    end
end

--------------------------------------------------------------------------
-- Input
--------------------------------------------------------------------------

function Frame:show_screen(id, manual)
    if id == "starchart" and self.screen_id ~= "starchart" then
        self._star_page = 1
    end
    self.screen_id = id
    self._cal_day = nil
    if id == "settings" then self._settings_page = 1 end
    if id == "starchart" or id == "home" then
        self:_aircraft_tick(true)
        self:_satellite_tick()
    end
    if manual ~= false then
        -- A manual switch holds the screen for 30 minutes before
        -- automatic switching resumes (SPEC 4.7).
        self._hold_until = os.time() + 1800
    end
    self.settings:set("screen", id)
    -- Light mode: a flashing full refresh dominates the switch
    -- time on a Basic; use the partial refresh for transitions
    -- (the periodic burn-in full refresh still runs).
    UIManager:setDirty(self,
        Logic.transition_refresh(self:_light_mode()))
end

function Frame:onTap(ges)
    local L = self:_layout()
    local x, y = ges.pos.x, ges.pos.y
    if y >= L.content_h then
        local idx = Logic.button_at(x, L.w, #BUTTONS)
        local button = idx and BUTTONS[idx]
        if not button then return true end
        if button.id == "close" then
            UIManager:show(ConfirmBox:new{
                text = "星空フォトフレームを終了しますか？",
                ok_text = "終了する",
                cancel_text = "やめる",
                ok_callback = function() self:close() end,
            })
        else
            self:show_screen(button.id)
        end
        return true
    end
    if self.screen_id == "settings" then
        self:_tap_settings(x, y, L)
        return true
    end
    if self.screen_id == "starchart" then
        if self._star_page == 2 then
            if y < math.floor(52 * L.scale) then
                self._star_page = x < L.w / 2 and 1 or 3
                UIManager:setDirty(self, "full")
            end
            return true
        end
        if self._star_page == 3 then
            if y < math.floor(52 * L.scale) and x < L.w / 2 then
                self._star_page = 2
                UIManager:setDirty(self, "full")
                return true
            end
            local rect = self._solar_toggle_rect
            if rect and x >= rect.x and x < rect.x + rect.w
                and y >= rect.y and y < rect.y + rect.h then
                self.settings:set("star_labels",
                    not self.settings:get("star_labels"))
                UIManager:setDirty(self, "full")
            end
            return true
        end
        local sl = self:_star_layout(L)
        if x >= sl.info_x and x <= sl.info_x + sl.info_w
            and y >= sl.nav_y and y < sl.nav_y + sl.nav_h then
            self._star_page = 2
            UIManager:setDirty(self, "full")
            return true
        end
        for _, row in ipairs(sl.toggles) do
            if x >= sl.info_x and x <= sl.info_x + sl.info_w
                and y >= row.y and y < row.y + row.h then
                self.settings:set(row.key,
                    not self.settings:get(row.key))
                UIManager:setDirty(self, "full")
                return true
            end
        end
        return true
    end
    if self.screen_id == "astro" then
        if self._astro_page == 2 then
            if y < math.floor(52 * L.scale) and x < L.w / 2 then
                self._astro_page = 1
                UIManager:setDirty(self, "full")
            end
            return true
        end
        if y > L.content_h - math.floor(90 * L.scale)
            and x > L.w * 0.72 then
            self._astro_page = 2
            UIManager:setDirty(self, "full")
            return true
        end
        return true
    end
    if self.screen_id == "calendar" then
        if self._cal_event then
            self._cal_event = nil
            UIManager:setDirty(self, "full")
            return true
        end
        if self._cal_day then
            for _, r in ipairs(self._cal_event_rects or {}) do
                if x >= r.x and x < r.x + r.w
                    and y >= r.y and y < r.y + r.h then
                    self._cal_event = r.ev
                    UIManager:setDirty(self, "full")
                    return true
                end
            end
            self._cal_day = nil
            UIManager:setDirty(self, "full")
            return true
        end
        local cl = self:_calendar_layout(L)
        if y < cl.grid_top then
            -- Title row: left arrow previous month, right arrow next,
            -- centre back to this month.
            if x < L.w * 0.22 then
                self._cal_offset = (self._cal_offset or 0) - 1
            elseif x > L.w * 0.78 then
                self._cal_offset = (self._cal_offset or 0) + 1
            else
                self._cal_offset = 0
            end
            UIManager:setDirty(self, "full")
            return true
        end
        local col = math.floor((x - cl.margin) / cl.col_w)
        local row_i = math.floor((y - cl.grid_top) / cl.row_h)
        if col >= 0 and col < 7 and row_i >= 0 and row_i < cl.rows then
            local day = row_i * 7 + col - (cl.first_wday - 2)
            if day >= 1 and day <= cl.days_in_month then
                self._cal_day = { year = cl.year, month = cl.month,
                    day = day }
                UIManager:setDirty(self, "full")
            end
        end
        return true
    end
    if self.screen_id == "clock" then
        self.settings:set("clock_analog",
            not self.settings:get("clock_analog"))
        UIManager:setDirty(self, "full")
        return true
    end
    if self.screen_id == "home" then
        local wr = self._wifi_icon_rect
        if wr and x >= wr.x and x < wr.x + wr.w
            and y >= wr.y and y < wr.y + wr.h then
            self:_wifi_reconnect(true)
            UIManager:setDirty(self, "full")
            return true
        end
        if self.settings:get("home_content") ~= "star" then
            self:advance_photo()
        end
    end
    return true
end

function Frame:onHold(ges)
    local L = self:_layout()
    if ges.pos.y < L.content_h
        and self.screen_id == "home" then
        local paused = not self.settings:get("photo_paused")
        self.settings:set("photo_paused", paused)
        UIManager:setDirty(self, "ui")
    end
    return true
end

-- Screenshot to koreader/screenshots/, the same place KOReader's own
-- Screenshoter uses. Screen:shot() requires an explicit filename and
-- returns ok, err; calling it with no argument fails silently, which is
-- why the v0.4.0/v0.5.0 diagonal swipe appeared to do nothing.
function Frame:_take_screenshot()
    local dir = DataStorage:getFullDataDir() .. "/screenshots"
    os.execute('mkdir -p "' .. dir .. '"')
    local path = os.date(dir .. "/astroframe_%Y-%m-%d_%H%M%S.png")
    local ok, err = Screen:shot(path)
    if not ok then
        -- On device Screen:shot() returns nil even when it saved the
        -- file, so success is judged by the file existing.
        local f = io.open(path, "rb")
        if f then
            local size = f:seek("end")
            f:close()
            ok = size ~= nil and size > 0
        end
    end
    if ok then
        UIManager:show(InfoMessage:new{
            text = "スクリーンショットを保存しました\n" .. path,
            timeout = 3,
        })
    else
        UIManager:show(InfoMessage:new{
            text = "スクリーンショットに失敗しました\n"
                .. tostring(err or path),
            timeout = 5,
        })
    end
    return true
end

function Frame:onTwoFingerTap(ges)
    return self:_take_screenshot()
end

function Frame:onSwipe(ges)
    local diagonal = ges.direction == "northeast"
        or ges.direction == "northwest"
        or ges.direction == "southeast"
        or ges.direction == "southwest"
    if diagonal then
        -- Diagonal swipe: screenshot. Diagonal swipes have no other
        -- meaning in this UI, so no length threshold is applied; a
        -- threshold on ges.distance proved unreliable on device.
        return self:_take_screenshot()
    end
    if ges.direction == "west" then
        if self.screen_id == "astro" and self._astro_page ~= 2 then
            self._astro_page = 2
            UIManager:setDirty(self, "full")
            return true
        end
        if self.screen_id == "starchart"
            and (self._star_page or 1) < 3 then
            self._star_page = (self._star_page or 1) + 1
            UIManager:setDirty(self, "full")
        else
            self:show_screen(Logic.cycle_screen(self.screen_id, 1))
        end
    elseif ges.direction == "east" then
        if self.screen_id == "astro" and self._astro_page == 2 then
            self._astro_page = 1
            UIManager:setDirty(self, "full")
            return true
        end
        if self.screen_id == "starchart"
            and (self._star_page or 1) > 1 then
            self._star_page = self._star_page - 1
            UIManager:setDirty(self, "full")
        else
            self:show_screen(Logic.cycle_screen(self.screen_id, -1))
        end
    end
    return true
end

function Frame:close()
    if self.closed then return end
    self.closed = true
    self:_cancel_timers()
    self:_cancel_rtc_wake()
    self:_restore_frontlight()
    self:_stop_keep_awake()
    if self._prev_screensaver_type ~= nil and G_reader_settings then
        local prev = self._prev_screensaver_type
        self._prev_screensaver_type = nil
        self:_set_screensaver_type(prev or nil)
    end
    self:_free_photo_widget()
    UIManager:close(self)
    if self.on_close then
        self.on_close()
    end
end

function Frame:onCloseWidget()
    -- Teardown path when KOReader closes us without going through close().
    self.closed = true
    self:_cancel_timers()
    self:_cancel_rtc_wake()
    self:_restore_frontlight()
    self:_stop_keep_awake()
    if self._prev_screensaver_type ~= nil and G_reader_settings then
        local prev = self._prev_screensaver_type
        self._prev_screensaver_type = nil
        self:_set_screensaver_type(prev or nil)
    end
    self:_free_photo_widget()
end

function Frame:onSuspend()
    -- Make sure the newest dashboard frame is on the panel before
    -- the CPU suspends (matters for the no-framework ultra path).
    UIManager:setDirty(self, "full")
end

function Frame:onResume()
    -- After manual sleep, refresh the clock promptly.
    UIManager:scheduleIn(1, function()
        if not self.closed then
            UIManager:setDirty(self, "full")
        end
    end)
end

--------------------------------------------------------------------------
-- Painting
--------------------------------------------------------------------------

function Frame:_free_photo_widget()
    if self.photo_widget and self.photo_widget.free then
        self.photo_widget:free()
    end
    self.photo_widget = nil
    self.photo_widget_path = nil
    self.photo_widget_w = nil
    self.photo_widget_h = nil
end


-- Light mode photo cache: decoding and scaling a full-size JPEG
-- on every photo change is the slowest part of the home screen on
-- a low-end device, so the cover-cropped result is rendered once
-- at display size and stored as PNG under the settings folder.
-- Any failure falls back to the normal decode path.
function Frame:_photo_cache_path(w, h)
    local path = self.current_photo
    local size = 0
    local f = io.open(path, "rb")
    if f then
        size = f:seek("end") or 0
        f:close()
    end
    local hash = 5381
    for i = 1, #path do
        hash = (hash * 33 + path:byte(i)) % 4294967296
    end
    local dir = DataStorage:getSettingsDir()
        .. "/astroframe_photo_cache"
    return string.format("%s/%08x_%d_%dx%d.png",
        dir, hash, size, w, h), dir
end

-- Existing cache file for the current photo at this size, or
-- nil. Never generates: generation decodes and scales the
-- full-size original and must not block a screen transition.
function Frame:_photo_cache_existing(w, h)
    local cache_path = self:_photo_cache_path(w, h)
    local f = io.open(cache_path, "rb")
    if f then
        local size = f:seek("end") or 0
        f:close()
        if size > 0 then return cache_path end
    end
    return nil, cache_path
end

function Frame:_photo_cache_file(w, h)
    local existing, cache_path = self:_photo_cache_existing(w, h)
    if existing then return existing end
    local _, dir = self:_photo_cache_path(w, h)
    self._photo_cache_failed = self._photo_cache_failed or {}
    if self._photo_cache_failed[cache_path] then
        return nil
    end
    local ok = pcall(function()
        os.execute('mkdir -p "' .. dir .. '"')
        local probe = ImageWidget:new{ file = self.current_photo }
        local orig = probe.getOriginalSize and probe:getOriginalSize()
        if probe.free then probe:free() end
        assert(orig and orig.w and orig.h and orig.w > 0
            and orig.h > 0)
        local scale = math.max(w / orig.w, h / orig.h)
        local widget = ImageWidget:new{
            file = self.current_photo,
            scale_factor = scale,
        }
        local dimen = widget:getSize()
        local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
        bb:paintRect(0, 0, w, h, Blitbuffer.COLOR_BLACK)
        widget:paintTo(bb, math.floor((w - dimen.w) / 2),
            math.floor((h - dimen.h) / 2))
        if widget.free then widget:free() end
        local written = bb:writePNG(cache_path)
        if bb.free then bb:free() end
        assert(written ~= false)
    end)
    if not ok then
        self._photo_cache_failed[cache_path] = true
        logger.warn("astroframe: photo cache failed",
            self.current_photo)
        return nil
    end
    local f2 = io.open(cache_path, "rb")
    if f2 then
        local size = f2:seek("end") or 0
        f2:close()
        if size > 0 then return cache_path end
    end
    self._photo_cache_failed[cache_path] = true
    return nil
end

-- Generate the light-mode photo cache after the paint that
-- needed it (that paint shows a black placeholder), then
-- redraw so the photo appears. One generation at a time.
function Frame:_schedule_photo_cache(w, h, cache_path)
    if self._photo_cache_pending or self.closed then return end
    self._photo_cache_pending = cache_path
    self:_schedule(0.1, function()
        self._photo_cache_pending = nil
        self:_photo_cache_file(w, h)
        UIManager:setDirty(self,
            Logic.transition_refresh(self:_light_mode()))
    end)
end

-- Paint the current photo into the given rect, cropped to fill (cover).
-- Returns false when there is no usable photo.
function Frame:_paint_photo(bb, x, y, w, h)
    if not self.current_photo then
        return false
    end
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_BLACK)
    if self.photo_widget_path ~= self.current_photo
        or self.photo_widget_w ~= w or self.photo_widget_h ~= h then
        self:_free_photo_widget()
        local cache_file = nil
        if self:_light_mode() then
            local existing, cache_path =
                self:_photo_cache_existing(w, h)
            local failed = self._photo_cache_failed
                and self._photo_cache_failed[cache_path]
            local action = Logic.photo_cache_action(
                existing ~= nil, failed,
                self._photo_cache_pending == cache_path)
            if action == "use" then
                cache_file = existing
            elseif action == "generate" or action == "wait" then
                -- Placeholder first (black rect painted above);
                -- generation runs after this paint and redraws.
                if action == "generate" then
                    self:_schedule_photo_cache(w, h, cache_path)
                end
                return true
            end
            -- "fallback": decode the original below.
        end
        local ok, widget = pcall(function()
            if cache_file then
                -- Already display-sized and cover-cropped.
                return ImageWidget:new{
                    file = cache_file,
                    scale_factor = 1,
                }
            end
            local probe = ImageWidget:new{ file = self.current_photo }
            local orig = probe.getOriginalSize and probe:getOriginalSize()
            if probe.free then probe:free() end
            if orig and orig.w and orig.h and orig.w > 0 and orig.h > 0 then
                local scale = math.max(w / orig.w, h / orig.h)
                return ImageWidget:new{
                    file = self.current_photo,
                    scale_factor = scale,
                }
            end
            return ImageWidget:new{
                file = self.current_photo,
                width = w,
                height = h,
                scale_factor = 0,
                crop_to_fit = true,
            }
        end)
        if not ok or not widget then
            logger.warn("astroframe: cannot load photo", self.current_photo)
            return false
        end
        self.photo_widget = widget
        self.photo_widget_path = self.current_photo
        self.photo_widget_w = w
        self.photo_widget_h = h
    end
    local dimen = self.photo_widget:getSize()
    if dimen and dimen.w and dimen.w > 0 and dimen.h and dimen.h > 0 then
        local ox = x + math.floor((w - dimen.w) / 2)
        local oy = y + math.floor((h - dimen.h) / 2)
        local ok = pcall(function()
            self.photo_widget:paintTo(bb, ox, oy)
        end)
        if ok then
            return true
        end
    end
    -- Fallback: let ImageWidget fit/crop into the rect itself.
    logger.warn("astroframe: cover paint failed, falling back",
        self.current_photo)
    self:_free_photo_widget()
    local ok, widget = pcall(function()
        return ImageWidget:new{
            file = self.current_photo,
            width = w,
            height = h,
            scale_factor = 0,
            crop_to_fit = true,
        }
    end)
    if not ok or not widget then
        return false
    end
    self.photo_widget = widget
    self.photo_widget_path = self.current_photo
    self.photo_widget_w = w
    self.photo_widget_h = h
    local ok2 = pcall(function()
        widget:paintTo(bb, x, y)
    end)
    return ok2
end

function Frame:_paint_no_photo(bb, x, y, w, h, L)
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    local cx = x + w / 2
    local max_w = w - math.floor(64 * L.scale)
    local ty = y + math.floor(h / 2 - 90 * L.scale)
    local d = draw_text_fit(bb, "写真がありません", cx, ty, max_w,
        math.floor(34 * L.scale), true)
    ty = ty + d.h + math.floor(24 * L.scale)
    d = draw_text_fit(bb, "USB接続で次のフォルダへ写真を入れてください",
        cx, ty, max_w, math.floor(20 * L.scale))
    ty = ty + d.h + math.floor(16 * L.scale)
    draw_text_fit(bb, self.photo_dir, cx, ty, max_w,
        math.floor(17 * L.scale), false, GRAY)
end

-- Astronomy data for today at the current profile, cached per day.
function Frame:_astro_data()
    local profile = self:_profile()
    local t = os.date("*t")
    local key = string.format("%s-%04d-%02d-%02d",
        profile.id, t.year, t.month, t.day)
    if self._astro_cache_key == key then
        return self._astro_cache
    end
    local midnight = os.time{ year = t.year, month = t.month, day = t.day,
        hour = 0, min = 0, sec = 0 }
    local day_start_jd = Astronomy.jd_from_unix(midnight)
    local data = {
        profile = profile,
        sun = Astronomy.sun_events(profile.lat, profile.lon, day_start_jd),
        moon = Astronomy.moon_events(profile.lat, profile.lon, day_start_jd),
    }
    self._astro_cache_key = key
    self._astro_cache = data
    return data
end

-- Solar term + lunisolar date for a day, memoised per JST
-- date. Astronomy.lunisolar scans ~19 new moons with
-- bisection (thousands of Moon/Sun positions) and solar_term
-- bisects the next crossing; running both on every astro-tab
-- paint was the tab's main cost on a Basic. The values only
-- change at the day boundary, so a per-date cache is exact.
-- jd_noon is the JD of local noon of the date in question.
function Frame:_daily_term_lunar(date_key, jd_noon)
    self._term_lunar_cache = self._term_lunar_cache or {}
    local cached = self._term_lunar_cache[date_key]
    if cached then return cached end
    local entry = {
        term = Astronomy.solar_term(jd_noon),
        lunar = Astronomy.lunisolar(jd_noon),
    }
    -- Keep only a few dates (today, calendar browsing).
    local count = 0
    for _ in pairs(self._term_lunar_cache) do count = count + 1 end
    if count >= 8 then self._term_lunar_cache = {} end
    self._term_lunar_cache[date_key] = entry
    return entry
end

-- Planet table rows for the astro tab, memoised per minute
-- and location (altitudes move ~0.25 deg per minute; the tab
-- redraws at most every minute, every 10 in light mode).
function Frame:_planet_rows(profile, now)
    local key = profile.id .. "-" .. math.floor(now / 60)
    if self._planet_rows_key == key then
        return self._planet_rows_cache
    end
    local jd = Astronomy.jd_from_unix(now)
    local rows = {}
    for _, planet_key in ipairs(Astronomy.planet_keys()) do
        local pos = Astronomy.planet_position(planet_key, jd)
        local h = Astronomy.equatorial_to_horizontal(
            pos.ra, pos.dec, jd, profile.lat, profile.lon)
        rows[#rows + 1] = {
            name = pos.name_ja,
            magnitude = pos.magnitude,
            altitude = h.altitude,
            azimuth_name = Astronomy.azimuth_name_ja(h.azimuth),
        }
    end
    self._planet_rows_key = key
    self._planet_rows_cache = rows
    return rows
end

-- Weather for painting: cache only, never fetched or parsed
-- while painting. A synchronous JMA fetch (two HTTPS requests
-- plus JSON decoding) inside the home paint made the
-- settings-to-home transition stall for seconds whenever the
-- cache was stale or the location had just been changed in
-- settings. When a refresh is due it is scheduled after the
-- paint and the screen redraws with the result; until then the
-- previous data for the same location (or no weather line for
-- a new location) is shown.
function Frame:_weather_data()
    local profile = self:_profile()
    local now = os.time()
    local light = self:_light_mode()
    local interval = Weather.WARNING_INTERVAL * (light and 2 or 1)
    local profile_match = self._weather_profile == profile.id
    if Logic.weather_refresh_due(self._weather_loaded_at,
            profile_match, now, interval) then
        self:_schedule_weather_refresh()
    end
    if not profile_match then return nil end
    return self._weather or nil
end

function Frame:_schedule_weather_refresh()
    if self._weather_refresh_pending or self.closed then return end
    self._weather_refresh_pending = true
    self:_schedule(0.1, function()
        self._weather_refresh_pending = false
        self:_refresh_weather()
        -- Re-run the warning/auto-switch check with fresh data,
        -- then redraw whatever is on screen.
        self:_phase5_tick()
        UIManager:setDirty(self,
            Logic.transition_refresh(self:_light_mode()))
    end)
end

function Frame:_refresh_weather()
    local profile = self:_profile()
    local light = self:_light_mode()
    local ok, data = pcall(Weather.load,
        DataStorage:getSettingsDir(), profile, false, light)
    -- Record the attempt even on failure so a dead network is
    -- retried at the cache interval, not on every paint.
    self._weather_loaded_at = os.time()
    if ok and data then
        self._weather = data
        self._weather_profile = profile.id
    elseif self._weather_profile ~= profile.id then
        -- No data for the new location yet; do not show the
        -- previous location's weather.
        self._weather = false
        self._weather_profile = profile.id
    end
    -- Same-location failure keeps the previous data (stale is
    -- shown with its age, as before).
end

local function jd_time(jd)
    if not jd then return "--:--" end
    return os.date("%H:%M", math.floor(Astronomy.jd_to_unix(jd)))
end

-- Moon disc with a correct terminator: the lit region is bounded by
-- the limb semicircle on the sunward side and a half-ellipse whose
-- semi-axis is r*cos(phase angle). Waxing: right side lit (northern
-- hemisphere view). Colors are parameters because the home panel is
-- black and the astro screen is white.
local function paint_moon(bb, cx, cy, r, illum, waxing, lit, dark, outline)
    local cos_i = 2 * illum - 1
    for dy = -r, r do
        local half = math.floor(math.sqrt(math.max(0, r * r - dy * dy)))
        if half > 0 then
            bb:paintRect(cx - half, cy + dy, half * 2, 1, dark)
            local xt = math.floor(-cos_i * half)
            local left, right
            if waxing then
                left, right = cx + xt, cx + half
            else
                left, right = cx - half, cx - xt
            end
            if right > left then
                bb:paintRect(left, cy + dy, right - left, 1, lit)
            end
            bb:paintRect(cx - half, cy + dy, 2, 1, outline)
            bb:paintRect(cx + half - 2, cy + dy, 2, 1, outline)
        end
    end
end

-- Try to bring Wi-Fi back: KOReader's network manager first, then
-- the Kindle wireless switch and wpa reassociation as fallbacks.
function Frame:_wifi_reconnect(manual)
    local now = os.time()
    if not manual and self._wifi_retry_at
        and now - self._wifi_retry_at < 300 then
        return
    end
    self._wifi_retry_at = now
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if ok and NetworkMgr and NetworkMgr.turnOnWifi then
        pcall(function() NetworkMgr:turnOnWifi() end)
    end
    shell_output("lipc-set-prop com.lab126.cmd wirelessEnable 1")
    shell_output("wpa_cli -i wlan0 reassociate")
    self._wifi_check_at = nil
    if manual then
        UIManager:show(InfoMessage:new{
            text = "Wi-Fi再接続を試行しました",
            timeout = 3,
        })
    end
end

function Frame:_paint_home(bb, L)
    local T = self:_theme()
    local photo_w = math.floor(L.w * 0.62)
    if self.settings:get("home_content") == "star" then
        bb:paintRect(0, 0, photo_w, L.content_h, T.bg)
        local radius = math.floor(math.min(photo_w, L.content_h) / 2
            - 62 * L.scale)
        self:_paint_star_chart(bb, L, photo_w / 2, L.content_h / 2,
            radius)
    elseif self.settings:get("home_content") == "solar" then
        bb:paintRect(0, 0, photo_w, L.content_h, T.bg)
        self:_paint_solar(bb, { w = photo_w,
            content_h = L.content_h, scale = L.scale }, true)
    elseif not self:_paint_photo(bb, 0, 0, photo_w, L.content_h) then
        self:_paint_no_photo(bb, 0, 0, photo_w, L.content_h, L)
    end
    -- Right panel: black, white text.
    local x = photo_w
    local w = L.w - photo_w
    bb:paintRect(x, 0, w, L.content_h, T.bg)
    local cx = x + w / 2
    local max_w = w - math.floor(48 * L.scale)
    local t = os.date("*t")
    local y = math.floor(64 * L.scale)
    local d = draw_text_fit(bb, Logic.format_time(t), cx, y, max_w,
        math.floor(72 * L.scale), true, T.fg)
    y = y + d.h + math.floor(10 * L.scale)
    d = draw_text_fit(bb, Logic.format_date_ja(t), cx, y, max_w,
        math.floor(22 * L.scale), false, T.sub)
    y = y + d.h + math.floor(28 * L.scale)
    bb:paintRect(x + math.floor(36 * L.scale), y,
        w - math.floor(72 * L.scale), 2, T.faint)
    y = y + math.floor(30 * L.scale)

    -- Moon
    local jd = Astronomy.jd_from_unix(os.time())
    local phase = Astronomy.moon_phase(jd)
    local r = math.floor(44 * L.scale)
    paint_moon(bb, cx, y + r, r, phase.illumination, phase.is_waxing,
        T.moon_lit, Blitbuffer.COLOR_BLACK, GRAY)
    y = y + r * 2 + math.floor(16 * L.scale)
    d = draw_text_fit(bb, string.format("月齢 %.1f  %s",
        phase.age_days, phase.phase_name_ja), cx, y, max_w,
        math.floor(22 * L.scale), true, T.fg)
    y = y + d.h + math.floor(8 * L.scale)
    local data = self:_astro_data()
    d = draw_text_fit(bb, string.format("月の出 %s  月の入 %s",
        jd_time(data.moon.moonrise), jd_time(data.moon.moonset)),
        cx, y, max_w, math.floor(17 * L.scale), false, T.sub)
    y = y + d.h + math.floor(24 * L.scale)
    bb:paintRect(x + math.floor(36 * L.scale), y,
        w - math.floor(72 * L.scale), 2, T.faint)
    y = y + math.floor(26 * L.scale)
    d = draw_text_fit(bb, string.format("日の出 %s  日の入 %s",
        jd_time(data.sun.sunrise), jd_time(data.sun.sunset)),
        cx, y, max_w, math.floor(19 * L.scale), false, T.fg)
    y = y + d.h + math.floor(8 * L.scale)
    d = draw_text_fit(bb, string.format("天文薄明 %s - %s",
        jd_time(data.sun.astronomical_dawn),
        jd_time(data.sun.astronomical_dusk)),
        cx, y, max_w, math.floor(16 * L.scale), false, T.sub)
    local weather = self:_weather_data()
    if weather and weather.forecast and weather.forecast.days[1] then
        local day = weather.forecast.days[1]
        local max_pop
        for _, pop in ipairs(day.pops) do
            if not max_pop or pop.pop > max_pop then max_pop = pop.pop end
        end
        local text = Weather.code_label(day.code)
        if max_pop then
            text = text .. string.format("  降水%d%%", max_pop)
        end
        if day.temp_max and day.temp_min then
            text = text .. string.format("  最高%d℃/最低%d℃",
                day.temp_max, day.temp_min)
        elseif day.temp_max then
            text = text .. string.format("  最高%d℃", day.temp_max)
        end
        y = y + d.h + math.floor(18 * L.scale)
        draw_text_fit(bb, text, cx, y, max_w,
            math.floor(18 * L.scale), true, T.fg)
        local fetched = weather.forecast_fetched_at
        if fetched and os.time() - fetched >= 7200 then
            local hours = math.floor((os.time() - fetched) / 3600)
            y = y + math.floor(36 * L.scale)
            draw_text_fit(bb,
                string.format("天気データは約%d時間前", hours),
                cx, y, max_w, math.floor(13 * L.scale), false, T.sub)
        end
        if weather.warnings and #weather.warnings > 0 then
            local names = {}
            for _, warning in ipairs(weather.warnings) do
                names[#names + 1] = warning.name
            end
            y = y + math.floor(40 * L.scale)
            draw_text_fit(bb, table.concat(names, "・"), cx, y, max_w,
                math.floor(16 * L.scale), true, T.fg)
        end
    end

    local sb_lines = self:_switchbot_lines(true)
    if sb_lines then
        for _, line in ipairs(sb_lines) do
            y = y + math.floor(40 * L.scale)
            draw_text_fit(bb, line, cx, y, max_w,
                math.floor(19 * L.scale), true, T.fg)
        end
    end

    -- Footer of the panel: anomaly notices above the battery icon.
    local capacity, charging = battery_info()
    local notices = {}
    if self:_power_mode() == "battery"
        and capacity and capacity < 20 then
        notices[#notices + 1] = paint_icon_battery_low
    end
    if self:_power_mode() == "mains"
        and capacity and capacity < 95 and not charging then
        notices[#notices + 1] = paint_icon_no_power
    end
    -- Painting never forks a shell: the maintenance tick owns
    -- the Wi-Fi check. Before its first run, schedule one check
    -- after the paint instead of blocking the transition; until
    -- then no icon is shown (unknown is not "disconnected").
    if self._wifi_check_at == nil then
        self:_schedule_wifi_check()
    end
    if self._wifi_ok == false then
        notices[#notices + 1] = paint_icon_no_wifi
    end
    self._wifi_icon_rect = nil
    if #notices > 0 then
        local icon_w = math.floor(84 * L.scale)
        local start_x = cx - icon_w * (#notices - 1) / 2
        local iy = L.content_h - math.floor(104 * L.scale)
        for i, paint_icon in ipairs(notices) do
            local ix = start_x + icon_w * (i - 1)
            paint_icon(bb, ix, iy, L.scale, T.fg)
            if paint_icon == paint_icon_no_wifi then
                self._wifi_icon_rect = {
                    x = ix - icon_w / 2, y = iy - math.floor(40 * L.scale),
                    w = icon_w, h = math.floor(80 * L.scale),
                }
            end
        end
    end
    paint_battery(bb, cx, L.content_h - math.floor(52 * L.scale),
        L.scale, T.sub)
end

function Frame:_paint_photo_screen(bb, L)
    if not self:_paint_photo(bb, 0, 0, L.w, L.content_h) then
        self:_paint_no_photo(bb, 0, 0, L.w, L.content_h, L)
        return
    end
    -- Small overlay: date/time on a white strip at the bottom.
    local strip_h = math.floor(44 * L.scale)
    bb:paintRect(0, L.content_h - strip_h, L.w, strip_h, Blitbuffer.COLOR_WHITE)
    local t = os.date("*t")
    draw_text(bb,
        string.format("%s  %s", Logic.format_date_ja(t), Logic.format_time(t)),
        math.floor(24 * L.scale), L.content_h - strip_h + math.floor(10 * L.scale),
        math.floor(20 * L.scale))
end

function Frame:_paint_calendar(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local cl = self:_calendar_layout(L)
    local now, offset, year, month = cl.now, cl.offset, cl.year, cl.month
    local margin = cl.margin
    draw_text(bb, "◀", margin, cl.title_y, math.floor(26 * L.scale),
        true, T.sub)
    draw_text(bb, "▶", L.w - margin - math.floor(40 * L.scale),
        cl.title_y, math.floor(26 * L.scale), true, T.sub)
    draw_text_fit(bb, string.format("%d年%d月", year, month),
        L.w / 2, cl.title_y, L.w - margin * 2,
        math.floor(36 * L.scale), true, T.fg)
    local col_w = cl.col_w
    for i = 1, 7 do
        local color = i == 1 and T.sub or T.fg
        draw_text_fit(bb, Logic.WEEKDAYS_JA[i],
            margin + col_w * (i - 0.5), cl.weekday_y, col_w - 8,
            math.floor(20 * L.scale), true, color)
    end
    bb:paintRect(margin, cl.grid_top - math.floor(18 * L.scale),
        L.w - margin * 2, 2, T.fg)
    local y = cl.grid_top
    local first_wday = cl.first_wday
    local days_in_month = cl.days_in_month
    local holidays = Logic.holidays_in_month(year, month)
    local gcal_days = nil
    if self.settings:get("gcal") and self.settings:get("gcal_dots") then
        local m0 = os.time{ year = year, month = month, day = 1 }
        local m1 = os.time{ year = year, month = month + 1, day = 1 }
        gcal_days = GCal.days_with_events(self:_gcal_events(), m0, m1,
            self.settings:get("gcal_recurring"))
    end
    local rows = math.ceil((first_wday - 1 + days_in_month) / 7)
    local row_h = (L.content_h - y - math.floor(30 * L.scale)) / rows
    for day = 1, days_in_month do
        local cell = first_wday - 2 + day
        local col = cell % 7
        local row = math.floor(cell / 7)
        local cx = margin + col_w * (col + 0.5)
        local cy = y + row_h * row
        local is_today = offset == 0 and day == now.day
        if is_today then
            local r = math.floor(36 * L.scale)
            local ccx = cx + math.floor(3 * L.scale)
            local ccy = cy + math.floor(44 * L.scale)
            for dy = -r, r do
                local half = math.floor(math.sqrt(
                    math.max(0, r * r - dy * dy)))
                bb:paintRect(ccx - half, ccy + dy, half * 2, 1, T.fg)
            end
        end
        local color = T.fg
        if is_today then
            color = T.bg
        elseif col == 0 or holidays[day] then
            color = T.sub
        end
        draw_text_fit(bb, tostring(day), cx, cy, col_w - 8,
            math.floor(30 * L.scale), is_today or holidays[day] ~= nil,
            color)
        if gcal_days then
            local day_no = math.floor((os.time{ year = year,
                month = month, day = day, hour = 12 } + 9 * 3600)
                / 86400)
            if gcal_days[day_no] then
                local dr = math.max(3, math.floor(4 * L.scale))
                bb:paintRect(math.floor(cx) - dr,
                    math.floor(cy + row_h - 16 * L.scale) - dr,
                    dr * 2, dr * 2, is_today and T.bg or T.fg)
            end
        end
        if holidays[day] then
            draw_text_fit(bb, holidays[day], cx,
                cy + math.floor(58 * L.scale), col_w - 6,
                math.floor(14 * L.scale), false, T.sub)
        end
        -- Moon phase marker on the quarter days.
        local jd = Astronomy.jd_from_unix(os.time{
            year = year, month = month, day = day, hour = 12 })
        local age = Astronomy.moon_phase(jd).age_days
        -- Marker only on the day nearest the quarter, not two days.
        local function nearest(target)
            local d = math.abs(age - target)
            d = math.min(d, math.abs(age - target - 29.53),
                math.abs(age - target + 29.53))
            local prev = math.abs(age - 1 - target)
            prev = math.min(prev, math.abs(age - 1 - target - 29.53),
                math.abs(age - 1 - target + 29.53))
            local nxt = math.abs(age + 1 - target)
            nxt = math.min(nxt, math.abs(age + 1 - target - 29.53),
                math.abs(age + 1 - target + 29.53))
            return d < 0.75 and d <= prev and d < nxt
        end
        local marker
        if nearest(0) then marker = "新月"
        elseif nearest(7.38) then marker = "上弦"
        elseif nearest(14.77) then marker = "満月"
        elseif nearest(22.15) then marker = "下弦" end
        if marker then
            local phase = Astronomy.moon_phase(jd)
            paint_moon(bb, math.floor(cx - 34 * L.scale),
                math.floor(cy + 88 * L.scale), math.floor(13 * L.scale),
                phase.illumination, phase.is_waxing,
                LIGHT_GRAY, Blitbuffer.COLOR_BLACK, GRAY)
            draw_text(bb, marker, cx - math.floor(12 * L.scale),
                cy + math.floor(76 * L.scale), math.floor(14 * L.scale),
                false, T.sub)
        end
    end
end

-- Calendar grid geometry shared by painting and tap handling.
function Frame:_calendar_layout(L)
    local now = os.date("*t")
    local offset = self._cal_offset or 0
    local year = now.year + math.floor((now.month - 1 + offset) / 12)
    local month = (now.month - 1 + offset) % 12 + 1
    local margin = math.floor(70 * L.scale)
    local title_y = math.floor(36 * L.scale)
    local weekday_y = title_y + math.floor(96 * L.scale)
    local grid_top = weekday_y + math.floor(70 * L.scale)
    local first_wday = os.date("*t", os.time{
        year = year, month = month, day = 1, hour = 12 }).wday
    local days_in_month = os.date("*t", os.time{
        year = year, month = month + 1, day = 0, hour = 12 }).day
    local rows = math.ceil((first_wday - 1 + days_in_month) / 7)
    return {
        now = now, offset = offset, year = year, month = month,
        margin = margin, title_y = title_y, weekday_y = weekday_y,
        grid_top = grid_top,
        col_w = (L.w - margin * 2) / 7,
        row_h = (L.content_h - grid_top - math.floor(30 * L.scale)) / rows,
        rows = rows, first_wday = first_wday,
        days_in_month = days_in_month,
    }
end

-- Best observing window for the night of the given date: scan in
-- 10-minute steps from 17:00 to 08:00 next morning, scoring darkness
-- (sun altitude) against moonlight (moon altitude x illumination).
-- Weather is not included.
function Frame:_best_window(profile, year, month, day)
    local start_ts = os.time{ year = year, month = month, day = day,
        hour = 17, min = 0, sec = 0 }
    local sun_fn = Astronomy.sun_altitude_fn(profile.lat, profile.lon)
    local moon_fn = Astronomy.moon_altitude_fn(profile.lat, profile.lon)
    local steps = {}
    for i = 0, 90 do
        local ts = start_ts + i * 600
        local jd = Astronomy.jd_from_unix(ts)
        local sun_alt = sun_fn(jd)
        local moon_alt = moon_fn(jd)
        local illum = Astronomy.moon_phase(jd).illumination
        local dark
        if sun_alt < -18 then dark = 3
        elseif sun_alt < -15 then dark = 2.5
        elseif sun_alt < -12 then dark = 2
        elseif sun_alt < -9 then dark = 1.2
        elseif sun_alt < -6 then dark = 0.5
        else dark = 0 end
        local moonlight = 0
        if moon_alt > 0 then
            moonlight = illum * (0.4 + 0.6 * moon_alt / 90) * 2.2
        end
        steps[#steps + 1] = {
            ts = ts, score = dark - moonlight,
            sun_alt = sun_alt, moon_alt = moon_alt, illum = illum,
        }
    end
    local best_i, best_score = 1, -99
    for i, st in ipairs(steps) do
        if st.score > best_score then
            best_i, best_score = i, st.score
        end
    end
    local lo, hi = best_i, best_i
    while lo > 1 and steps[lo - 1].score >= best_score - 0.3 do
        lo = lo - 1
    end
    while hi < #steps and steps[hi + 1].score >= best_score - 0.3 do
        hi = hi + 1
    end
    local hourly = {}
    for h = 0, 15 do
        hourly[#hourly + 1] = steps[h * 6 + 1]
    end
    return {
        start_ts = steps[lo].ts,
        end_ts = steps[hi].ts + 600,
        best_ts = steps[best_i].ts,
        score = best_score,
        illum = steps[best_i].illum,
        moon_alt = steps[best_i].moon_alt,
        start_moon_alt = steps[lo].moon_alt,
        hourly = hourly,
    }
end

function Frame:_paint_calendar_event(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local ev = self._cal_event
    local margin = math.floor(80 * L.scale)
    local w = L.w - margin * 2
    draw_text(bb, "◀ 戻る", margin, math.floor(36 * L.scale),
        math.floor(18 * L.scale), false, T.sub)
    local y = math.floor(90 * L.scale)
    local d = draw_text_fit(bb, ev.title, L.w / 2, y, w,
        math.floor(34 * L.scale), true, T.fg)
    y = y + d.h + math.floor(24 * L.scale)
    bb:paintRect(margin, y, w, 2, T.fg)
    y = y + math.floor(36 * L.scale)
    local function line(label, value)
        if not value or value == "" then return end
        draw_text(bb, label, margin, y, math.floor(19 * L.scale),
            false, T.sub)
        local dd = draw_text_fit(bb, value,
            margin + math.floor(150 * L.scale)
                + (w - math.floor(150 * L.scale)) / 2,
            y - math.floor(2 * L.scale),
            w - math.floor(150 * L.scale),
            math.floor(21 * L.scale), false, T.fg)
        y = y + math.max(dd.h, math.floor(40 * L.scale))
            + math.floor(16 * L.scale)
    end
    local when
    if ev.all_day then
        when = os.date("%Y年%m月%d日（終日）", ev.start)
    else
        when = os.date("%Y年%m月%d日 %H:%M", ev.start)
            .. " 〜 " .. os.date("%H:%M", ev.finish)
        if os.date("%Y%m%d", ev.start)
            ~= os.date("%Y%m%d", ev.finish) then
            when = os.date("%Y年%m月%d日 %H:%M", ev.start)
                .. " 〜 " .. os.date("%m月%d日 %H:%M", ev.finish)
        end
    end
    line("日時", when)
    line("カレンダー", ev.calendar)
    line("場所", ev.location)
    if ev.description and ev.description ~= "" then
        y = y + math.floor(10 * L.scale)
        draw_text(bb, "説明", margin, y, math.floor(19 * L.scale),
            false, T.sub)
        y = y + math.floor(44 * L.scale)
        -- wrap by character count, honouring the description's
        -- own line breaks (blank lines stay blank)
        local per = 42
        for para in (ev.description .. "\n"):gmatch("(.-)\n") do
            if y >= L.content_h - math.floor(60 * L.scale) then
                break
            end
            if para == "" then
                y = y + math.floor(24 * L.scale)
            else
                local chars = {}
                for ch in para:gmatch(
                        "[%z\1-\127\194-\244][\128-\191]*") do
                    chars[#chars + 1] = ch
                end
                local i = 1
                while i <= #chars
                    and y < L.content_h - math.floor(60 * L.scale) do
                    local chunk = table.concat(chars, "", i,
                        math.min(i + per - 1, #chars))
                    draw_text(bb, chunk, margin, y,
                        math.floor(19 * L.scale), false, T.fg)
                    y = y + math.floor(40 * L.scale)
                    i = i + per
                end
            end
        end
    end
end

function Frame:_paint_calendar_day(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local profile = self:_profile()
    local sel = self._cal_day
    local margin = math.floor(64 * L.scale)
    local noon = os.time{ year = sel.year, month = sel.month,
        day = sel.day, hour = 12 }
    local t = os.date("*t", noon)
    draw_text(bb, "◀ カレンダー", margin, math.floor(36 * L.scale),
        math.floor(18 * L.scale), false, T.sub)
    draw_text_fit(bb, string.format("%d年%d月%d日（%s）  %s",
        sel.year, sel.month, sel.day, Logic.WEEKDAYS_JA[t.wday],
        profile.label), L.w / 2, math.floor(30 * L.scale),
        L.w - margin * 2, math.floor(34 * L.scale), true, T.fg)
    local y = math.floor(120 * L.scale)
    bb:paintRect(margin, y, L.w - margin * 2, 2, T.fg)
    y = y + math.floor(30 * L.scale)

    local midnight = os.time{ year = sel.year, month = sel.month,
        day = sel.day, hour = 0, min = 0, sec = 0 }
    local day_jd = Astronomy.jd_from_unix(midnight)
    local sun = Astronomy.sun_events(profile.lat, profile.lon, day_jd)
    local moon = Astronomy.moon_events(profile.lat, profile.lon, day_jd)
    local phase = Astronomy.moon_phase(Astronomy.jd_from_unix(noon))
    local best = self:_best_window(profile, sel.year, sel.month, sel.day)

    -- Left column: the moon.
    local lx = margin
    local lw = math.floor(L.w * 0.34)
    local r = math.floor(64 * L.scale)
    paint_moon(bb, lx + lw / 2, y + r, r, phase.illumination,
        phase.is_waxing, T.moon_lit, Blitbuffer.COLOR_BLACK, GRAY)
    local ly = y + r * 2 + math.floor(22 * L.scale)
    local d = draw_text_fit(bb, string.format("月齢 %.1f日  %s",
        phase.age_days, phase.phase_name_ja), lx + lw / 2, ly, lw,
        math.floor(24 * L.scale), true, T.fg)
    ly = ly + d.h + math.floor(12 * L.scale)
    d = draw_text_fit(bb, string.format("輝面比 %.0f%%",
        phase.illumination * 100), lx + lw / 2, ly, lw,
        math.floor(20 * L.scale), false, T.sub)
    ly = ly + d.h + math.floor(28 * L.scale)
    local function row(x, ry, w, label, value)
        draw_text(bb, label, x, ry, math.floor(19 * L.scale), false, T.sub)
        local vw = text_width(value, math.floor(20 * L.scale), true)
        draw_text(bb, value, x + w - vw.w, ry - math.floor(2 * L.scale),
            math.floor(20 * L.scale), true, T.fg)
        return ry + math.floor(48 * L.scale)
    end
    ly = row(lx, ly, lw, "月の出", jd_time(moon.moonrise))
    ly = row(lx, ly, lw, "月の入", jd_time(moon.moonset))
    ly = row(lx, ly, lw, "南中", string.format("%s（高度%.0f°）",
        jd_time(moon.transit and moon.transit.jd),
        moon.transit and moon.transit.altitude or 0))
    local noon_t = os.date("*t", noon)
    local daily = self:_daily_term_lunar(
        string.format("%04d-%02d-%02d",
            noon_t.year, noon_t.month, noon_t.day),
        Astronomy.jd_from_unix(noon))
    local ls = daily.lunar
    if ls then
        ly = row(lx, ly, lw, "旧暦", string.format("%s%d月%d日",
            ls.leap and "閏" or "", ls.month, ls.day))
    end
    local term_today = daily.term
    local yest_t = os.date("*t", noon - 86400)
    local term_yesterday = self:_daily_term_lunar(
        string.format("%04d-%02d-%02d",
            yest_t.year, yest_t.month, yest_t.day),
        Astronomy.jd_from_unix(noon - 86400)).term
    if term_today.current ~= term_yesterday.current then
        ly = row(lx, ly, lw, "二十四節気", term_today.current)
    end

    if self.settings:get("gcal") then
        ly = ly + math.floor(16 * L.scale)
        draw_text(bb, "予定", lx, ly, math.floor(19 * L.scale),
            false, T.sub)
        ly = ly + math.floor(40 * L.scale)
        local evs = GCal.events_on(self:_gcal_events(), noon,
            self.settings:get("gcal_recurring"))
        self._cal_event_rects = {}
        if #evs == 0 then
            draw_text(bb, self._gcal_error or "予定なし", lx, ly,
                math.floor(18 * L.scale), false, T.sub)
        else
            for i, ev in ipairs(evs) do
                if i > 6 then break end
                local when = ev.all_day and "終日"
                    or os.date("%H:%M", ev.start)
                local title = ev.calendar
                    and (ev.title .. "（" .. ev.calendar .. "）")
                    or ev.title
                draw_text_fit(bb, when .. " " .. title,
                    lx + lw / 2, ly, lw, math.floor(18 * L.scale),
                    false, T.fg)
                self._cal_event_rects[#self._cal_event_rects + 1] = {
                    x = lx, y = ly - math.floor(6 * L.scale),
                    w = lw, h = math.floor(36 * L.scale), ev = ev }
                ly = ly + math.floor(36 * L.scale)
            end
        end
    end

    -- Right column: best window first, then sun and planets.
    local rx = margin + lw + math.floor(70 * L.scale)
    local rw = L.w - margin - rx
    local ry = y
    d = draw_text_fit(bb, "おすすめ観望時間", rx + rw / 2, ry, rw,
        math.floor(22 * L.scale), false, T.sub)
    ry = ry + d.h + math.floor(10 * L.scale)
    d = draw_text_fit(bb, string.format("%s - %s",
        os.date("%H:%M", best.start_ts), os.date("%H:%M", best.end_ts)),
        rx + rw / 2, ry, rw, math.floor(54 * L.scale), true, T.fg)
    ry = ry + d.h + math.floor(12 * L.scale)
    local reason
    if best.score < 1 then
        reason = "この夜は条件が厳しい（月明かり・薄明）"
    elseif best.start_moon_alt < 0 and best.illum > 0.3 then
        reason = "天文薄明の終了後で、月も沈んでいる時間帯"
    elseif best.illum < 0.15 then
        reason = "新月に近く、月明かりが少ない夜"
    elseif best.moon_alt > 0 and best.illum > 0.5 then
        reason = "月明かりがあるため、明るい天体向き"
    else
        reason = "天文薄明の終了後、最も暗い時間帯"
    end
    d = draw_text_fit(bb, reason, rx + rw / 2, ry, rw,
        math.floor(18 * L.scale), false, T.sub)
    ry = ry + d.h + math.floor(26 * L.scale)
    -- Hourly condition strip, 17:00 to 08:00.
    local cell_w = rw / #best.hourly
    for i, h in ipairs(best.hourly) do
        local shade
        if h.score >= 2.4 then shade = T.fg
        elseif h.score >= 1.6 then shade = T.sub
        elseif h.score >= 0.8 then shade = T.faint
        elseif h.score >= 0 then shade = T.line
        else shade = T.bg end
        local cx0 = rx + cell_w * (i - 1)
        bb:paintRect(math.floor(cx0), ry, math.ceil(cell_w) - 2,
            math.floor(34 * L.scale), shade)
        if shade == T.bg then
            bb:paintRect(math.floor(cx0), ry, math.ceil(cell_w) - 2, 2,
                T.line)
        end
        if i % 3 == 1 then
            draw_text_fit(bb, os.date("%H", h.ts), cx0 + cell_w / 2,
                ry + math.floor(42 * L.scale), cell_w + 20,
                math.floor(14 * L.scale), false, T.faint)
        end
    end
    ry = ry + math.floor(84 * L.scale)
    ry = row(rx, ry, rw, "日の入 / 日の出", string.format("%s / %s",
        jd_time(sun.sunset), jd_time(sun.sunrise)))
    ry = row(rx, ry, rw, "天文薄明 終了 / 開始", string.format("%s / %s",
        jd_time(sun.astronomical_dusk), jd_time(sun.astronomical_dawn)))
    ry = row(rx, ry, rw, "市民薄明 終了 / 開始", string.format("%s / %s",
        jd_time(sun.civil_dusk), jd_time(sun.civil_dawn)))
    -- Planets visible at 20:00 on the selected day.
    local jd_best = Astronomy.jd_from_unix(os.time{
        year = sel.year, month = sel.month, day = sel.day, hour = 20 })
    local names = {
        mercury = "水星", venus = "金星", mars = "火星",
        jupiter = "木星", saturn = "土星", uranus = "天王星",
        neptune = "海王星",
    }
    local visible = {}
    for _, key in ipairs(Astronomy.planet_keys()) do
        local pos = Astronomy.planet_position(key, jd_best)
        local h = Astronomy.equatorial_to_horizontal(
            pos.ra, pos.dec, jd_best, profile.lat, profile.lon)
        if h.altitude > 5 then
            visible[#visible + 1] = string.format("%s（高度%.0f°%s）",
                names[key], h.altitude,
                Astronomy.azimuth_name_ja(h.azimuth))
        end
    end
    ry = ry + math.floor(8 * L.scale)
    d = draw_text_fit(bb, "20:00に見える惑星",
        rx + rw / 2, ry, rw, math.floor(18 * L.scale), true, T.sub)
    ry = ry + d.h + math.floor(8 * L.scale)
    d = draw_text_fit(bb,
        #visible > 0 and table.concat(visible, "、") or "なし",
        rx + rw / 2, ry, rw, math.floor(17 * L.scale), false, T.sub)
    ry = ry + d.h + math.floor(16 * L.scale)
    local showers = Logic.meteor_showers_active(sel.month, sel.day)
    if #showers > 0 then
        local parts = {}
        for _, shower in ipairs(showers) do
            parts[#parts + 1] = shower.name
                .. (shower.near_peak and "（極大期）" or "")
        end
        draw_text_fit(bb, "流星群 " .. table.concat(parts, "、"),
            rx + rw / 2, ry, rw, math.floor(17 * L.scale), true, T.fg)
    end
    -- Weather for the selected day when it is within a week ahead.
    local today = os.date("*t")
    local sel_days = math.floor((os.time{ year = sel.year,
        month = sel.month, day = sel.day, hour = 12 }
        - os.time{ year = today.year, month = today.month,
            day = today.day, hour = 12 }) / 86400 + 0.5)
    if sel_days >= 0 and sel_days <= 7 then
        local weather = self:_weather_data()
        local date_str = string.format("%04d-%02d-%02d",
            sel.year, sel.month, sel.day)
        local line
        if weather and weather.forecast then
            for _, day in ipairs(weather.forecast.days) do
                if day.date == date_str then
                    local max_pop
                    for _, pop in ipairs(day.pops or {}) do
                        if not max_pop or pop.pop > max_pop then
                            max_pop = pop.pop
                        end
                    end
                    line = string.format("天気（気象庁） %s",
                        day.weather or Weather.code_label(day.code))
                    if max_pop then
                        line = line .. string.format("  降水確率%d%%",
                            max_pop)
                    end
                    if day.temp_min and day.temp_max then
                        line = line .. string.format("  %d〜%d℃",
                            day.temp_min, day.temp_max)
                    elseif day.temp_max then
                        line = line .. string.format("  最高%d℃",
                            day.temp_max)
                    end
                    break
                end
            end
            if not line then
                for _, day in ipairs(weather.forecast.weekly or {}) do
                    if day.date == date_str then
                        line = string.format("天気（気象庁） %s",
                            Weather.code_label(day.code))
                        if day.pop then
                            line = line .. string.format(
                                "  降水確率%d%%", day.pop)
                        end
                        if day.temp_min and day.temp_max then
                            line = line .. string.format("  %d〜%d℃",
                                day.temp_min, day.temp_max)
                        end
                        break
                    end
                end
            end
        end
        draw_text_fit(bb, line or "天気（気象庁） 予報を取得できていません",
            L.w / 2, L.content_h - math.floor(104 * L.scale),
            L.w - margin * 2, math.floor(17 * L.scale), true, T.fg)
    end
    draw_text_fit(bb,
        "タップでカレンダーへ戻る（おすすめ時間に天気は含まない）",
        L.w / 2, L.content_h - math.floor(52 * L.scale),
        L.w - margin * 2, math.floor(14 * L.scale), false, T.faint)
end

function Frame:_paint_clock(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local t = os.date("*t")
    local cx = L.w / 2
    local max_w = L.w - math.floor(120 * L.scale)
    local jd = Astronomy.jd_from_unix(os.time())
    local phase = Astronomy.moon_phase(jd)
    local footer = string.format("%s  月齢 %.1f  %s",
        self:_profile().label, phase.age_days, phase.phase_name_ja)
    if self.settings:get("clock_analog") then
        -- Wall-clock style: rim, minute ticks, large numerals,
        -- thick hands. No radial spokes, no second hand (the
        -- display updates once a minute).
        local cy = math.floor(L.content_h * 0.42)
        local r = math.floor(math.min(L.content_h * 0.35, L.w * 0.30))
        local function disc(cx0, cy0, rr, color)
            for dy = -rr, rr do
                local half = math.floor(math.sqrt(
                    math.max(0, rr * rr - dy * dy)))
                bb:paintRect(cx0 - half, cy0 + dy, half * 2, 1, color)
            end
        end
        -- Rim: two concentric rings.
        for i = 0, 719 do
            local a = math.rad(i / 2)
            for _, rr in ipairs({ r, r - math.floor(6 * L.scale) }) do
                bb:paintRect(cx + math.floor(rr * math.cos(a)) - 2,
                    cy + math.floor(rr * math.sin(a)) - 2, 4, 4, T.fg)
            end
        end
        -- Minute ticks; hour ticks are longer and thicker.
        for minute = 0, 59 do
            local a = math.rad(minute * 6 - 90)
            local is_hour = minute % 5 == 0
            local inner = r - math.floor((is_hour and 34 or 20) * L.scale)
            local outer = r - math.floor(14 * L.scale)
            local wdt = is_hour and math.max(4, math.floor(8 * L.scale))
                or math.max(2, math.floor(3 * L.scale))
            local steps = math.max(1, outer - inner)
            for i = 0, steps do
                local rr = inner + (outer - inner) * i / steps
                bb:paintRect(
                    math.floor(cx + rr * math.cos(a) - wdt / 2),
                    math.floor(cy + rr * math.sin(a) - wdt / 2),
                    wdt, wdt, T.fg)
            end
        end
        for hour = 1, 12 do
            local a = math.rad(hour * 30 - 90)
            local label = tostring(hour)
            local dimen = text_width(label, math.floor(40 * L.scale), true)
            draw_text(bb, label,
                cx + math.floor((r - 88 * L.scale) * math.cos(a)
                    - dimen.w / 2),
                cy + math.floor((r - 88 * L.scale) * math.sin(a)
                    - 34 * L.scale),
                math.floor(40 * L.scale), true, T.fg)
        end
        -- Tapered hands: width shrinks toward the tip, with a
        -- short counter-tail behind the centre.
        local function hand(angle_deg, len, base_w)
            local a = math.rad(angle_deg - 90)
            local tail = math.floor(len * 0.18)
            local steps = math.max(1, math.floor(len + tail))
            for i = 0, steps do
                local dist = -tail + (len + tail) * i / steps
                local frac = math.max(0, dist) / len
                local wdt = math.max(3,
                    math.floor(base_w * (1 - 0.55 * frac)))
                bb:paintRect(
                    math.floor(cx + dist * math.cos(a) - wdt / 2),
                    math.floor(cy + dist * math.sin(a) - wdt / 2),
                    wdt, wdt, T.fg)
            end
        end
        hand((t.hour % 12 + t.min / 60) * 30, r * 0.50,
            math.floor(26 * L.scale))
        hand((t.min + t.sec / 60) * 6, r * 0.76,
            math.floor(20 * L.scale))
        disc(cx, cy, math.floor(14 * L.scale), T.fg)
        disc(cx, cy, math.floor(5 * L.scale), T.bg)
        local y = cy + r + math.floor(30 * L.scale)
        local d = draw_text_fit(bb, Logic.format_date_ja(t), cx, y, max_w,
            math.floor(28 * L.scale), false, T.sub)
        y = y + d.h + math.floor(12 * L.scale)
        draw_text_fit(bb, footer, cx, y, max_w,
            math.floor(20 * L.scale), false, T.faint)
    else
        local y = math.floor(L.content_h * 0.24)
        local d = draw_text_fit(bb, Logic.format_time(t), cx, y, max_w,
            math.floor(170 * L.scale), true, T.fg)
        y = y + d.h + math.floor(24 * L.scale)
        d = draw_text_fit(bb, Logic.format_date_ja(t), cx, y, max_w,
            math.floor(34 * L.scale), false, T.sub)
        y = y + d.h + math.floor(20 * L.scale)
        draw_text_fit(bb, footer, cx, y, max_w,
            math.floor(24 * L.scale), false, T.faint)
    end
    draw_text_fit(bb, "タップでアナログ／デジタル切替", cx,
        L.content_h - math.floor(40 * L.scale), max_w,
        math.floor(13 * L.scale), false, T.faint)
end

-- Astro page 2: observing cheat sheet for the current season.
-- Next visible ISS pass (sunlit, observer in twilight or darker,
-- max altitude >= 10 deg) within 36 hours. TLE from CelesTrak,
-- cached 12 hours; no TLE means no prediction is shown.
-- Cached ISS pass for painting: never fetches the TLE and
-- never runs the 36-hour scan while painting (that scan plus a
-- possible HTTPS fetch stalled the astro tab on a Basic).
-- Returns the pass (or nil) and whether a recomputation is
-- pending; the computation is scheduled after the paint and
-- the screen redraws with the result.
function Frame:_iss_pass_cached()
    local profile = self:_profile()
    local now = os.time()
    local profile_match = self._iss_profile == profile.id
    local due = Logic.iss_refresh_due(
        self._iss_at, profile_match, now)
    if due then
        self:_schedule_iss_compute()
    end
    if not profile_match then return nil, true end
    return self._iss_cache or nil, due
end

function Frame:_schedule_iss_compute()
    if self._iss_pending or self.closed then return end
    self._iss_pending = true
    self:_schedule(0.1, function()
        self._iss_pending = false
        self:_compute_iss_pass()
        UIManager:setDirty(self,
            Logic.transition_refresh(self:_light_mode()))
    end)
end

function Frame:_compute_iss_pass()
    local profile = self:_profile()
    local now = os.time()
    local dir = DataStorage:getSettingsDir()
    local tle_path = dir .. "/astroframe_iss.tle"
    local meta_path = dir .. "/astroframe_iss.time"
    local function read_file(path)
        local f = io.open(path, "r")
        if not f then return nil end
        local body = f:read("*a")
        f:close()
        return body
    end
    local body = read_file(tle_path)
    local fetched = tonumber(read_file(meta_path) or "")
    if not self.settings:get("ultra_low_power")
        and (not body or not fetched or now - fetched >= 43200) then
        local ok, fresh = pcall(function()
            local https = require("ssl.https")
            local ltn12 = require("ltn12")
            local chunks = {}
            local ok2, code = https.request{
                url = "https://celestrak.org/NORAD/elements/gp.php"
                    .. "?CATNR=25544&FORMAT=TLE",
                sink = ltn12.sink.table(chunks),
                headers = { ["User-Agent"] =
                    "astroframe/" .. VERSION .. " (Kindle PW3)" },
            }
            if not ok2 or code ~= 200 then return nil end
            return table.concat(chunks)
        end)
        if ok and fresh and ISS.parse_tle(fresh) then
            body = fresh
            local f = io.open(tle_path, "w")
            if f then f:write(body) f:close() end
            local m = io.open(meta_path, "w")
            if m then m:write(tostring(now)) m:close() end
        end
    end
    local tle = body and ISS.parse_tle(body)
    if not tle then
        self._iss_cache = false
        self._iss_at = now
        self._iss_profile = profile.id
        return nil
    end
    local result = nil
    local pass = nil
    local t = now - now % 30
    while t < now + 36 * 3600 do
        local pos = ISS.position(tle, t)
        local aa = ISS.altaz(pos, t, profile.lat, profile.lon)
        local visible = false
        if aa.altitude > 0 then
            local jd = Astronomy.jd_from_unix(t)
            local sun = Astronomy.sun_position(jd)
            local sun_h = Astronomy.equatorial_to_horizontal(
                sun.ra, sun.dec, jd, profile.lat, profile.lon)
            if sun_h.altitude < -6 then
                local ra, dec = math.rad(sun.ra), math.rad(sun.dec)
                visible = ISS.sunlit(pos, {
                    x = math.cos(dec) * math.cos(ra),
                    y = math.cos(dec) * math.sin(ra),
                    z = math.sin(dec),
                })
            end
        end
        if visible then
            if not pass then
                pass = { start = t, max_alt = 0, path = {} }
            end
            pass.finish = t
            if aa.altitude > pass.max_alt then
                pass.max_alt = aa.altitude
            end
            pass.path[#pass.path + 1] = aa
        elseif pass then
            if pass.max_alt >= 10 then
                result = pass
                break
            end
            pass = nil
        end
        t = t + 30
    end
    if not result and pass and pass.max_alt >= 10 then
        result = pass
    end
    self._iss_cache = result or false
    self._iss_at = now
    self._iss_profile = profile.id
    return result
end

function Frame:_paint_cheatsheet(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local margin = math.floor(56 * L.scale)
    draw_text(bb, "‹ 天文情報", math.floor(28 * L.scale),
        math.floor(8 * L.scale), math.floor(20 * L.scale), true, T.fg)
    local month = os.date("*t").month
    local season = Logic.CHEATSHEET[Logic.season_for_month(month)]
    draw_text_fit(bb, season.label .. "の観望天体　2/2", L.w / 2,
        math.floor(10 * L.scale), math.floor(500 * L.scale),
        math.floor(20 * L.scale), true, T.fg)
    local y = math.floor(64 * L.scale)
    bb:paintRect(margin, y, L.w - margin * 2, 2, T.fg)
    y = y + math.floor(16 * L.scale)
    local col_name = margin
    local col_type = margin + math.floor(430 * L.scale)
    local col_dist = margin + math.floor(640 * L.scale)
    local col_note = margin + math.floor(850 * L.scale)
    local function header(x, text)
        draw_text(bb, text, x, y, math.floor(15 * L.scale), false, T.sub)
    end
    header(col_name, "天体")
    header(col_type, "種類")
    header(col_dist, "距離（光年）")
    header(col_note, "備考")
    y = y + math.floor(44 * L.scale)
    bb:paintRect(margin, y, L.w - margin * 2, 1, T.line)
    local avail = L.content_h - y - math.floor(30 * L.scale)
    local row_h = math.floor(avail / #season.items)
    for _, item in ipairs(season.items) do
        local ty = y + math.floor((row_h - 30 * L.scale) / 2)
        draw_text(bb, item[1], col_name, ty,
            math.floor(18 * L.scale), true, T.fg)
        draw_text(bb, item[2], col_type, ty,
            math.floor(16 * L.scale), false, T.sub)
        draw_text(bb, item[3], col_dist, ty,
            math.floor(16 * L.scale), false, T.fg)
        draw_text_fit(bb, item[4],
            col_note + (L.w - margin - col_note) / 2, ty,
            L.w - margin - col_note, math.floor(15 * L.scale),
            false, T.sub)
        y = y + row_h
        bb:paintRect(margin, y, L.w - margin * 2, 1, T.line)
    end
end

function Frame:_paint_astro(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local profile = self:_profile()
    local data = self:_astro_data()
    local now = os.time()
    local jd = Astronomy.jd_from_unix(now)
    local phase = Astronomy.moon_phase(jd)
    local moon_pos = Astronomy.moon_position(jd)
    local moon_h = Astronomy.equatorial_to_horizontal(
        moon_pos.ra, moon_pos.dec, jd, profile.lat, profile.lon)
    local margin = math.floor(56 * L.scale)
    local col_w = math.floor((L.w - margin * 2) / 2)
    local y = math.floor(40 * L.scale)
    local weekdays = { "日", "月", "火", "水", "木", "金", "土" }
    local now_t = os.date("*t", now)
    local d = draw_text_fit(bb, string.format(
        "%d年%d月%d日（%s）　天文情報（%s）",
        now_t.year, now_t.month, now_t.day,
        weekdays[now_t.wday], profile.label),
        L.w / 2, y, L.w - margin * 2, math.floor(30 * L.scale), true)
    y = y + d.h + math.floor(18 * L.scale)
    bb:paintRect(margin, y, L.w - margin * 2, 2, T.fg)
    y = y + math.floor(26 * L.scale)

    local function row(x, ry, label, value)
        draw_text(bb, label, x, ry, math.floor(19 * L.scale), false, T.sub)
        local vw = text_width(value, math.floor(21 * L.scale), true)
        draw_text(bb, value, x + col_w - vw.w - math.floor(24 * L.scale),
            ry - math.floor(2 * L.scale), math.floor(21 * L.scale), true)
        return ry + math.floor(46 * L.scale)
    end

    -- Left column: Moon and Sun
    local ly = y
    local r = math.floor(40 * L.scale)
    paint_moon(bb, margin + r, ly + r, r, phase.illumination, phase.is_waxing,
        T.moon_lit, Blitbuffer.COLOR_BLACK, GRAY)
    draw_text(bb, string.format("月齢 %.1f日", phase.age_days),
        margin + r * 2 + math.floor(28 * L.scale), ly + math.floor(6 * L.scale),
        math.floor(26 * L.scale), true)
    draw_text(bb, string.format("%s  輝面比 %.0f%%",
        phase.phase_name_ja, phase.illumination * 100),
        margin + r * 2 + math.floor(28 * L.scale), ly + math.floor(66 * L.scale),
        math.floor(19 * L.scale), false, T.sub)
    ly = ly + r * 2 + math.floor(28 * L.scale)
    ly = row(margin, ly, "月の出", jd_time(data.moon.moonrise))
    ly = row(margin, ly, "月の入", jd_time(data.moon.moonset))
    ly = row(margin, ly, "南中", string.format("%s（高度%.0f°）",
        jd_time(data.moon.transit.jd), data.moon.transit.altitude))
    ly = row(margin, ly, "現在の月", string.format("高度%.0f° %s",
        moon_h.altitude, Astronomy.azimuth_name_ja(moon_h.azimuth)))
    ly = ly + math.floor(14 * L.scale)
    ly = row(margin, ly, "日の出", jd_time(data.sun.sunrise))
    ly = row(margin, ly, "日の入", jd_time(data.sun.sunset))
    ly = row(margin, ly, "市民薄明", string.format("%s - %s",
        jd_time(data.sun.civil_dawn), jd_time(data.sun.civil_dusk)))
    ly = row(margin, ly, "天文薄明", string.format("%s - %s",
        jd_time(data.sun.astronomical_dawn),
        jd_time(data.sun.astronomical_dusk)))
    local noon = os.time{ year = now_t.year, month = now_t.month,
        day = now_t.day, hour = 12, min = 0, sec = 0 }
    local daily = self:_daily_term_lunar(
        string.format("%04d-%02d-%02d",
            now_t.year, now_t.month, now_t.day),
        Astronomy.jd_from_unix(noon))
    local term = daily.term
    ly = row(margin, ly, "二十四節気", string.format("%s（次 %s %s）",
        term.current, term.next_name,
        term.next_jd and os.date("%m/%d",
            Astronomy.jd_to_unix(term.next_jd)) or "--"))
    local lunar = daily.lunar
    ly = row(margin, ly, "旧暦", lunar and string.format("%s%d月%d日",
        lunar.leap and "閏" or "", lunar.month, lunar.day) or "不明")

    -- Right column: planets now
    local rx = margin + col_w + math.floor(24 * L.scale)
    local ry = y
    draw_text(bb, "惑星（現在）", rx, ry, math.floor(22 * L.scale), true)
    ry = ry + math.floor(52 * L.scale)
    -- Aligned table: name | magnitude | altitude | azimuth.
    local col_mag = rx + math.floor(col_w * 0.42)
    local col_alt = rx + math.floor(col_w * 0.68)
    local col_az = rx + math.floor(col_w * 0.82)
    local function cell_right(text, right_x, cy, size, bold, color)
        local vw = text_width(text, size, bold)
        draw_text(bb, text, right_x - vw.w, cy, size, bold, color)
    end
    local hsize = math.floor(15 * L.scale)
    draw_text(bb, "惑星", rx, ry, hsize, false, T.sub)
    cell_right("明るさ", col_mag, ry, hsize, false, T.sub)
    cell_right("高度", col_alt, ry, hsize, false, T.sub)
    draw_text(bb, "方角", col_az, ry, hsize, false, T.sub)
    ry = ry + math.floor(38 * L.scale)
    bb:paintRect(rx, ry, col_w - math.floor(24 * L.scale), 2, T.line)
    ry = ry + math.floor(14 * L.scale)
    for _, planet in ipairs(self:_planet_rows(profile, now)) do
        local up = planet.altitude > 0
        local color = up and T.fg or T.sub
        local size = math.floor(20 * L.scale)
        draw_text(bb, planet.name, rx, ry, size, up, color)
        cell_right(string.format("%.1f等", planet.magnitude),
            col_mag, ry, size, false, color)
        cell_right(string.format("%.0f°", planet.altitude),
            col_alt, ry, size, false, color)
        draw_text(bb, planet.azimuth_name,
            col_az, ry, size, false, color)
        ry = ry + math.floor(46 * L.scale)
    end
    ry = ry + math.floor(10 * L.scale)
    draw_text(bb, "高度が負の惑星は地平線下", rx, ry,
        math.floor(16 * L.scale), false, T.sub)
    ry = ry + math.floor(48 * L.scale)
    local iss_pass, iss_pending = self:_iss_pass_cached()
    if iss_pending and not iss_pass then
        draw_text(bb, "ISS 計算中…", rx, ry,
            math.floor(17 * L.scale), false, T.sub)
    elseif iss_pass then
        draw_text(bb, string.format(
            "ISS %s %s〜%s 最大高度%.0f°",
            os.date("%m/%d", iss_pass.start),
            os.date("%H:%M", iss_pass.start),
            os.date("%H:%M", iss_pass.finish), iss_pass.max_alt),
            rx, ry, math.floor(19 * L.scale), true, T.fg)
    else
        draw_text(bb, "ISS 36時間以内に見える通過なし",
            rx, ry, math.floor(17 * L.scale), false, T.sub)
    end

    -- Meteor showers in their activity period (NAOJ major showers).
    local today = os.date("*t", now)
    local showers = Logic.meteor_showers_active(today.month, today.day)
    if #showers > 0 then
        local my = math.max(ly, ry) + math.floor(64 * L.scale)
        bb:paintRect(margin, my - math.floor(18 * L.scale),
            L.w - margin * 2, 2, T.line)
        draw_text(bb, "主な流星群", margin, my,
            math.floor(22 * L.scale), true)
        my = my + math.floor(52 * L.scale)
        for i, shower in ipairs(showers) do
            local col_x = margin + ((i - 1) % 2) * col_w
            local line_y = my + math.floor((i - 1) / 2)
                * math.floor(44 * L.scale)
            local text = string.format(
                "%s%s　%d/%d〜%d/%d・極大%d/%d頃・ZHR %d・約%d個/時",
                shower.name, shower.near_peak and "（極大期）" or "",
                shower.from[1], shower.from[2],
                shower.to[1], shower.to[2],
                shower.peak[1], shower.peak[2],
                shower.zhr, shower.hourly)
            draw_text_fit(bb, text, col_x + col_w / 2, line_y,
                col_w - math.floor(16 * L.scale),
                math.floor(18 * L.scale), shower.near_peak, T.fg)
        end
    end
    local link = "天体情報 ›"
    local lw = text_width(link, math.floor(20 * L.scale), true)
    draw_text(bb, link, L.w - margin - lw.w,
        L.content_h - math.floor(56 * L.scale),
        math.floor(20 * L.scale), true, T.fg)
end

-- Simple vector weather icon drawn from the JMA weather code:
-- sun (1xx), cloud (2xx), rain (3xx), snow (4xx), combinations for
-- codes like 101/313. fg/bg let it sit on white or black panels.
local function paint_weather_icon(bb, cx, cy, r, code, fg, bg, light)
    code = code or ""
    local first, second = code:sub(1, 1), code:sub(2, 2)
    -- Light mode paints discs in 2px rows: nine icons of
    -- per-row paintRect calls add up on a Basic.
    local row_step = light and 2 or 1
    local function disc(x, y, rr, color)
        for dy = -rr, rr, row_step do
            local half = math.floor(math.sqrt(math.max(0, rr * rr - dy * dy)))
            bb:paintRect(x - half, y + dy, half * 2, row_step, color)
        end
    end
    local function sun(x, y, rr)
        disc(x, y, rr, fg)
        disc(x, y, math.max(1, rr - 3), bg)
        for i = 0, 7 do
            local a = i * math.pi / 4
            for t = rr + 3, rr + 8 do
                bb:paintRect(x + math.floor(t * math.cos(a)) - 1,
                    y + math.floor(t * math.sin(a)) - 1, 3, 3, fg)
            end
        end
    end
    local function cloud(x, y, rr)
        disc(x - math.floor(rr * 0.55), y + math.floor(rr * 0.15),
            math.floor(rr * 0.62), fg)
        disc(x + math.floor(rr * 0.1), y - math.floor(rr * 0.25),
            math.floor(rr * 0.78), fg)
        disc(x + math.floor(rr * 0.65), y + math.floor(rr * 0.2),
            math.floor(rr * 0.55), fg)
        bb:paintRect(x - rr, y, rr * 2, math.floor(rr * 0.55), fg)
    end
    local function drops(y, snow)
        for i = -1, 1 do
            local x = cx + i * math.floor(r * 0.55)
            if snow then
                draw_text(bb, "*", x, y, math.floor(r * 0.7), true, fg)
            else
                for t = 0, math.floor(r * 0.45) do
                    bb:paintRect(x - math.floor(t * 0.4), y + t, 3, 3, fg)
                end
            end
        end
    end
    if first == "1" then
        if second == "0" and code:sub(3, 3) ~= "0" then
            sun(cx - math.floor(r * 0.35), cy - math.floor(r * 0.3),
                math.floor(r * 0.42))
            cloud(cx + math.floor(r * 0.25), cy + math.floor(r * 0.35),
                math.floor(r * 0.62))
        else
            sun(cx, cy, math.floor(r * 0.55))
        end
    elseif first == "2" then
        if code == "201" or code == "210" or code == "211" then
            sun(cx - math.floor(r * 0.4), cy - math.floor(r * 0.35),
                math.floor(r * 0.4))
        end
        cloud(cx, cy + math.floor(r * 0.1), math.floor(r * 0.8))
    elseif first == "3" then
        cloud(cx, cy - math.floor(r * 0.25), math.floor(r * 0.75))
        drops(cy + math.floor(r * 0.45), false)
    elseif first == "4" then
        cloud(cx, cy - math.floor(r * 0.25), math.floor(r * 0.75))
        drops(cy + math.floor(r * 0.4), true)
    end
end

function Frame:_paint_weather(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local profile = self:_profile()
    local margin = math.floor(56 * L.scale)
    local y = math.floor(40 * L.scale)
    local d = draw_text_fit(bb, "天気  " .. profile.label .. "（" .. profile.area_label .. "）",
        L.w / 2, y, L.w - margin * 2, math.floor(30 * L.scale), true)
    y = y + d.h + math.floor(18 * L.scale)
    bb:paintRect(margin, y, L.w - margin * 2, 2, T.fg)
    y = y + math.floor(28 * L.scale)
    local sb_lines = self:_switchbot_lines()
    if sb_lines then
        d = draw_text_fit(bb,
            "現在の気温（実測） " .. table.concat(sb_lines, "　"),
            L.w / 2, y, L.w - margin * 2,
            math.floor(20 * L.scale), true, T.fg)
        y = y + d.h + math.floor(20 * L.scale)
    end

    local weather = self:_weather_data()
    if not weather or not weather.forecast then
        draw_text_fit(bb, "天気データを取得できませんでした",
            L.w / 2, y + math.floor(60 * L.scale), L.w - margin * 2,
            math.floor(24 * L.scale), true)
        draw_text_fit(bb, "Wi-Fi接続を確認してください。取得でき次第表示します。",
            L.w / 2, y + math.floor(130 * L.scale), L.w - margin * 2,
            math.floor(19 * L.scale), false, T.sub)
        return
    end

    if weather.warnings and #weather.warnings > 0 then
        local names = {}
        for _, warning in ipairs(weather.warnings) do
            names[#names + 1] = warning.name
        end
        local band_h = math.floor(60 * L.scale)
        bb:paintRect(margin, y, L.w - margin * 2, band_h, T.fg)
        local warn_text = table.concat(names, "・")
        local warn_size = math.floor(21 * L.scale)
        local warn_h = text_width(warn_text, warn_size, true).h
        draw_text_fit(bb, warn_text, L.w / 2,
            y + math.floor((band_h - warn_h) / 2),
            L.w - margin * 2 - 24, warn_size, true, T.bg)
        y = y + band_h + math.floor(20 * L.scale)
    end

    local forecast = weather.forecast
    for i, day in ipairs(forecast.days) do
        if i > 2 then break end
        local label = i == 1 and "今日" or "明日"
        draw_text(bb, label, margin, y, math.floor(24 * L.scale), true)
        paint_weather_icon(bb, margin + math.floor(120 * L.scale),
            y + math.floor(22 * L.scale), math.floor(30 * L.scale),
            day.code, T.fg, T.bg, L.light)
        local text = day.weather or Weather.code_label(day.code)
        draw_text_fit(bb, text, L.w / 2 + math.floor(80 * L.scale), y,
            L.w - margin * 2 - math.floor(160 * L.scale),
            math.floor(23 * L.scale), true)
        y = y + math.floor(52 * L.scale)
        local parts = {}
        if #day.pops > 0 then
            local pops = {}
            for _, pop in ipairs(day.pops) do
                pops[#pops + 1] = string.format("%d時 %d%%", pop.hour, pop.pop)
            end
            parts[#parts + 1] = "降水確率 " .. table.concat(pops, " / ")
        end
        if day.temp_min or day.temp_max then
            parts[#parts + 1] = string.format("気温 %s℃ / %s℃",
                day.temp_min and tostring(day.temp_min) or "-",
                day.temp_max and tostring(day.temp_max) or "-")
        end
        if day.wind then
            parts[#parts + 1] = day.wind
        end
        draw_text_fit(bb, table.concat(parts, "　"), L.w / 2, y,
            L.w - margin * 2, math.floor(18 * L.scale), false, T.sub)
        y = y + math.floor(58 * L.scale)
    end

    y = y + math.floor(6 * L.scale)
    bb:paintRect(margin, y, L.w - margin * 2, 2, T.sub)
    y = y + math.floor(22 * L.scale)
    draw_text(bb, "週間予報（" .. profile.weekly_label .. "）", margin, y,
        math.floor(20 * L.scale), true)
    y = y + math.floor(48 * L.scale)
    local weekly = forecast.weekly
    if #weekly > 0 then
        local col_w = (L.w - margin * 2) / #weekly
        for i, day in ipairs(weekly) do
            local cx = margin + col_w * (i - 0.5)
            local m, dd = day.date:match("-(%d+)-(%d+)$")
            draw_text_fit(bb, string.format("%d/%d", tonumber(m), tonumber(dd)),
                cx, y, col_w - 8, math.floor(18 * L.scale), true)
            local yy = tonumber(day.date:sub(1, 4))
            local wday = os.date("*t", os.time{
                year = yy, month = tonumber(m), day = tonumber(dd),
                hour = 12 }).wday
            draw_text_fit(bb, Logic.WEEKDAYS_JA[wday], cx,
                y + math.floor(40 * L.scale), col_w - 8,
                math.floor(15 * L.scale), false, T.sub)
            paint_weather_icon(bb, cx, y + math.floor(108 * L.scale),
                math.floor(26 * L.scale), day.code,
                T.fg, T.bg, L.light)
            draw_text_fit(bb, Weather.code_label(day.code), cx,
                y + math.floor(148 * L.scale), col_w - 8,
                math.floor(15 * L.scale))
            draw_text_fit(bb, day.pop and (day.pop .. "%") or "-",
                cx, y + math.floor(182 * L.scale), col_w - 8,
                math.floor(16 * L.scale), false, T.sub)
            draw_text_fit(bb, string.format("%s/%s℃",
                day.temp_min and tostring(day.temp_min) or "-",
                day.temp_max and tostring(day.temp_max) or "-"),
                cx, y + math.floor(216 * L.scale), col_w - 8,
                math.floor(16 * L.scale), false, T.sub)
        end
        y = y + math.floor(262 * L.scale)
    end

    local fetched = weather.forecast_fetched_at
    local note = string.format("出典：気象庁（%s発表）",
        (forecast.report or ""):sub(1, 16):gsub("T", " "))
    if fetched then
        local age = os.time() - fetched
        note = note .. string.format("　取得 %s%s",
            os.date("%H:%M", fetched),
            age >= 7200
                and string.format("（約%d時間前のデータ）",
                    math.floor(age / 3600))
                or (weather.stale and "（前回値）" or ""))
    end
    draw_text_fit(bb, note, L.w / 2, L.content_h - math.floor(44 * L.scale),
        L.w - margin * 2, math.floor(15 * L.scale), false, T.sub)
end

-- Star chart (Phase 4): zenith at center, horizon at the rim,
-- north up, east to the left (the view looking up at the sky).
-- Japanese constellation lines from StarData.
-- Chart geometry shared by painting and tap handling. The radius leaves
-- room for the cardinal labels so north and south are never clipped.
function Frame:_star_layout(L)
    local row_h = math.floor(76 * L.scale)
    local toggles_y = math.floor(L.content_h * 0.54)
    return {
        cx = math.floor(L.w * 0.40),
        cy = math.floor(L.content_h / 2),
        radius = math.floor(math.min(
            L.content_h / 2 - 66 * L.scale, L.w * 0.335)),
        info_x = math.floor(L.w * 0.76),
        info_w = L.w - math.floor(L.w * 0.76) - math.floor(36 * L.scale),
        toggles = {
            { key = "star_labels", label = "文字",
              y = toggles_y, h = row_h },
            { key = "star_lines", label = "星座線",
              y = toggles_y + row_h + math.floor(18 * L.scale), h = row_h },
        },
        nav_y = toggles_y + 2 * row_h + math.floor(52 * L.scale),
        nav_h = row_h,
    }
end

-- Star chart disc centred at (cx, cy); shared by the star screen
-- and the home screen's star mode.
function Frame:_paint_star_chart(bb, L, cx, cy, radius)
    local T = self:_theme()
    local profile = self:_profile()
    local jd = Astronomy.jd_from_unix(os.time())
    local show_labels = self.settings:get("star_labels")
    local show_lines = self.settings:get("star_lines")

    local to_horizontal = Astronomy.horizontal_projector(
        jd, profile.lat, profile.lon)
    local function project(ra, dec)
        local altitude, azimuth = to_horizontal(ra, dec)
        if altitude < -2 then return nil end
        local r = (90 - math.max(altitude, 0)) / 90 * radius
        local az = math.rad(azimuth)
        return cx - r * math.sin(az), cy - r * math.cos(az), altitude
    end
    -- Light mode draws lines with 2px steps and much coarser
    -- grid dots; constellation lines themselves are kept.
    local line_step = L.light and 3 or 1
    local dot_gap = L.light and 30 or 7
    local function line(x1, y1, x2, y2, color)
        local steps = math.max(1, math.floor(math.max(
            math.abs(x2 - x1), math.abs(y2 - y1)) / line_step))
        for i = 0, steps do
            local t = i / steps
            bb:paintRect(math.floor(x1 + (x2 - x1) * t),
                math.floor(y1 + (y2 - y1) * t), 2, 2, color)
        end
    end
    -- Grid lines are fine dotted lines (2px dots every ~7px),
    -- matching how the lower altitude ring rendered.
    local function circle(rr, color)
        local steps = math.max(24,
            math.floor(2 * math.pi * rr / dot_gap))
        for i = 0, steps - 1 do
            local a = 2 * math.pi * i / steps
            bb:paintRect(cx + math.floor(rr * math.cos(a)),
                cy + math.floor(rr * math.sin(a)), 2, 2, color)
        end
    end
    local function dotted_line(x1, y1, x2, y2, color)
        local dist = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
        local steps = math.max(1, math.floor(dist / dot_gap))
        for i = 0, steps do
            local t = i / steps
            bb:paintRect(math.floor(x1 + (x2 - x1) * t),
                math.floor(y1 + (y2 - y1) * t), 2, 2, color)
        end
    end

    -- Azimuth spokes every 30 degrees, dotted like the rings.
    for az = 0, 330, 30 do
        local a = math.rad(az)
        dotted_line(cx, cy, cx - radius * math.sin(a),
            cy - radius * math.cos(a), T.line)
    end
    circle(math.floor(radius * 2 / 3), T.line)
    circle(math.floor(radius / 3), T.line)
    -- Horizon: darker, solid, thicker.
    local horizon_steps = L.light and 120 or 720
    for i = 0, horizon_steps do
        local a = math.rad(i * 360 / horizon_steps)
        bb:paintRect(cx + math.floor(radius * math.cos(a)) - 1,
            cy + math.floor(radius * math.sin(a)) - 1, 4, 4, T.fg)
    end
    draw_text_centered(bb, "北", cx, cy - radius - math.floor(52 * L.scale),
        math.floor(20 * L.scale), true, T.fg)
    draw_text_centered(bb, "南", cx, cy + radius + math.floor(14 * L.scale),
        math.floor(20 * L.scale), true, T.fg)
    draw_text(bb, "東", cx - radius - math.floor(40 * L.scale),
        cy - math.floor(17 * L.scale),
        math.floor(20 * L.scale), true, T.fg)
    draw_text(bb, "西", cx + radius + math.floor(12 * L.scale),
        cy - math.floor(17 * L.scale),
        math.floor(20 * L.scale), true, T.fg)

    -- Projected stars, visible segments and label centroids,
    -- memoised per minute, location and chart geometry:
    -- projecting ~800 stars and walking 768 segments on every
    -- tab switch was the star tab's main cost on a Basic.
    local chart_key = string.format("%s-%d-%d-%d-%d",
        profile.id, math.floor(os.time() / 60),
        math.floor(cx), math.floor(cy), math.floor(radius))
    local chart = self._star_chart_cache
    if not chart or chart.key ~= chart_key then
        local projected = {}
        for i, star in ipairs(StarData.stars) do
            local x, y, alt = project(star[1], star[2])
            if x then
                projected[i] = { x = x, y = y, alt = alt,
                    mag = star[3] }
            end
        end
        local centroids = {}
        local segments_xy = {}
        for _, seg in ipairs(StarData.segments) do
            local a, b = projected[seg[2]], projected[seg[3]]
            if a and b then
                segments_xy[#segments_xy + 1] =
                    { a.x, a.y, b.x, b.y }
                local c = centroids[seg[1]]
                if not c then
                    c = { x = 0, y = 0, n = 0, alt = 0 }
                    centroids[seg[1]] = c
                end
                c.x = c.x + a.x + b.x
                c.y = c.y + a.y + b.y
                c.alt = c.alt + a.alt + b.alt
                c.n = c.n + 2
            end
        end
        chart = { key = chart_key, projected = projected,
            centroids = centroids, segments = segments_xy }
        self._star_chart_cache = chart
    end
    local projected = chart.projected
    local centroids = chart.centroids
    if show_lines then
        for _, seg in ipairs(chart.segments) do
            line(seg[1], seg[2], seg[3], seg[4], T.faint)
        end
    end
    for _, p in pairs(projected) do
        -- Light mode paints only brighter stars; faint ones
        -- still anchor constellation lines via `projected`.
        if not L.light or p.mag < 3.5 then
        local size = p.mag < 0 and 7 or p.mag < 1 and 6
            or p.mag < 2 and 5 or p.mag < 3 and 4 or 3
        size = math.max(2, math.floor(size * L.scale))
        bb:paintRect(math.floor(p.x - size / 2),
            math.floor(p.y - size / 2), size, size, T.fg)
        end
    end
    for abbr, c in pairs(centroids) do
        if show_labels and c.n >= 4 and c.alt / c.n > (L.light and 30 or 15) then
            local name = StarData.constellation_names[abbr]
            if name then
                draw_text_fit(bb, name, c.x / c.n, c.y / c.n,
                    math.floor(150 * L.scale), math.floor(15 * L.scale),
                    false, T.sub)
            end
        end
    end
    for _, bright in ipairs(StarData.bright) do
        local p = projected[bright[1]]
        if show_labels and p and p.alt > 10 and bright[3] < (L.light and 1.0 or 1.5) then
            draw_text(bb, bright[2], p.x + 8, p.y - 8,
                math.floor(14 * L.scale), false, T.fg)
        end
    end
    -- Next visible ISS pass path
    local iss_pass = self:_iss_pass_cached()
    if iss_pass and iss_pass.path then
        local prev = nil
        for _, aa in ipairs(iss_pass.path) do
            local r = (90 - math.max(aa.altitude, 0)) / 90 * radius
            local az = math.rad(aa.azimuth)
            local x = cx - r * math.sin(az)
            local y = cy - r * math.cos(az)
            if prev then line(prev[1], prev[2], x, y, T.fg) end
            bb:paintRect(math.floor(x) - 2, math.floor(y) - 2, 5, 5, T.fg)
            prev = { x, y }
        end
        if prev and show_labels then
            draw_text(bb, "ISS " .. os.date("%H:%M", iss_pass.start),
                prev[1] + 10, prev[2] - 8,
                math.floor(15 * L.scale), true, T.fg)
        end
    end
    -- Sun, moon and planets
    local sun_pos = Astronomy.sun_position(jd)
    local sx, sy = project(sun_pos.ra, sun_pos.dec)
    if sx then
        local sr = math.floor(13 * L.scale)
        for dy = -sr, sr do
            local dx = math.floor(math.sqrt(sr * sr - dy * dy))
            bb:paintRect(math.floor(sx) - dx, math.floor(sy) + dy,
                dx * 2, 1, T.fg)
        end
        if show_labels then
            draw_text(bb, "太陽", sx + sr + 6, sy - 8,
                math.floor(15 * L.scale), true, T.fg)
        end
    end
    local moon = Astronomy.moon_position(jd)
    local mx, my = project(moon.ra, moon.dec)
    if mx then
        local phase = Astronomy.moon_phase(jd)
        paint_moon(bb, math.floor(mx), math.floor(my),
            math.floor(16 * L.scale), phase.illumination, phase.is_waxing,
            T.moon_lit, Blitbuffer.COLOR_BLACK, GRAY)
        if show_labels then
            draw_text(bb, "月", mx + 20, my - 8, math.floor(15 * L.scale),
                true, T.fg)
        end
    end
    local planet_names = {
        mercury = "水星", venus = "金星", mars = "火星",
        jupiter = "木星", saturn = "土星", uranus = "天王星",
        neptune = "海王星",
    }
    for _, key in ipairs(Astronomy.planet_keys()) do
        local pos = Astronomy.planet_position(key, jd)
        local px, py = project(pos.ra, pos.dec)
        if px then
            bb:paintRect(math.floor(px) - 4, math.floor(py) - 4, 9, 9,
                T.fg)
            bb:paintRect(math.floor(px) - 2, math.floor(py) - 2, 5, 5,
                T.bg)
            if show_labels then
                draw_text(bb, planet_names[key], px + 10, py - 8,
                    math.floor(15 * L.scale), true, T.fg)
            end
        end
    end
    -- Bright satellites, then aircraft (top layer). Both are
    -- positioned by altitude/azimuth on the same projection.
    local function project_altaz(altitude, azimuth)
        local r = (90 - math.max(altitude, 0)) / 90 * radius
        local az = math.rad(azimuth)
        return cx - r * math.sin(az), cy - r * math.cos(az)
    end
    for _, sat in ipairs(self:_visible_satellites()) do
        local x, y = project_altaz(sat.altitude, sat.azimuth)
        local d = math.max(6, math.floor(9 * L.scale))
        -- Hollow diamond marker.
        line(x, y - d, x + d, y, T.fg)
        line(x + d, y, x, y + d, T.fg)
        line(x, y + d, x - d, y, T.fg)
        line(x - d, y, x, y - d, T.fg)
        bb:paintRect(math.floor(x) - 1, math.floor(y) - 1, 3, 3, T.fg)
        if show_labels then
            draw_text(bb, sat.name, x + d + 6, y - 8,
                math.floor(14 * L.scale), false, T.fg)
        end
    end
    if self.settings:get("star_aircraft") and self._aircraft_list
        and not L.light then
        for _, ac in ipairs(self._aircraft_list) do
            local x, y = project_altaz(ac.altitude, ac.azimuth)
            -- Chevron pointing along the track. Chart axes: east
            -- is left, north is up, so the screen vector for a
            -- heading is (-sin, -cos).
            local track = math.rad(ac.track or ac.azimuth)
            local vx, vy = -math.sin(track), -math.cos(track)
            local px2, py2 = -vy, vx
            local len = math.max(9, math.floor(13 * L.scale))
            local wing = math.max(6, math.floor(9 * L.scale))
            local tip_x, tip_y = x + vx * len, y + vy * len
            line(tip_x, tip_y,
                x - vx * wing + px2 * wing,
                y - vy * wing + py2 * wing, T.fg)
            line(tip_x, tip_y,
                x - vx * wing - px2 * wing,
                y - vy * wing - py2 * wing, T.fg)
            line(x - vx * wing, y - vy * wing, tip_x, tip_y, T.fg)
            if show_labels then
                draw_text(bb, Aircraft.label(ac), x + 12, y - 8,
                    math.floor(14 * L.scale), true, T.fg)
            end
        end
        if self._aircraft_fetched_at then
            draw_text(bb,
                "AC " .. os.date("%H:%M", self._aircraft_fetched_at)
                    .. (self._aircraft_stale and " 前回値" or ""),
                cx - radius, cy + radius + math.floor(14 * L.scale),
                math.floor(13 * L.scale), false, T.sub)
        end
    end

end

-- Ecliptic chart: the sky around the Sun's azimuth 30 minutes after
-- sunset (top) and 30 minutes before sunrise (bottom), so planets
-- near the ecliptic can be grasped at dusk and dawn. Horizontal axis
-- is azimuth (center = Sun), vertical axis is altitude 0-50 degrees.
function Frame:_paint_ecliptic(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local profile = self:_profile()
    local show_labels = self.settings:get("star_labels")
    local show_lines = self.settings:get("star_lines")
    local today = os.date("*t")
    local midnight = os.time{ year = today.year, month = today.month,
        day = today.day, hour = 0, min = 0, sec = 0 }
    -- Sun events are day-cached (find_crossings scans the whole
    -- day); today comes from the shared astro cache.
    local sun_today = self:_astro_data().sun
    local tomorrow_key = profile.id .. "-"
        .. os.date("%Y-%m-%d", midnight + 86400)
    if self._sun_tomorrow_key ~= tomorrow_key then
        self._sun_tomorrow = Astronomy.sun_events(
            profile.lat, profile.lon,
            Astronomy.jd_from_unix(midnight + 86400))
        self._sun_tomorrow_key = tomorrow_key
    end
    local sun_tomorrow = self._sun_tomorrow
    local panels = {}
    if sun_today.sunset then
        panels[#panels + 1] = { title = "日の入30分後",
            jd = sun_today.sunset + 30 / 1440 }
    end
    if sun_tomorrow.sunrise then
        panels[#panels + 1] = { title = "日の出30分前",
            jd = sun_tomorrow.sunrise - 30 / 1440 }
    end

    local nav_h = math.floor(52 * L.scale)
    draw_text(bb, "‹ 今の空", math.floor(28 * L.scale),
        math.floor(8 * L.scale), math.floor(20 * L.scale), true, T.fg)
    local next_label = "太陽系 ›"
    local nw = text_width(next_label, math.floor(20 * L.scale), true)
    draw_text(bb, next_label, L.w - nw.w - math.floor(28 * L.scale),
        math.floor(8 * L.scale), math.floor(20 * L.scale), true, T.fg)
    draw_text_fit(bb, "黄道図　2/3", L.w / 2, math.floor(10 * L.scale),
        math.floor(300 * L.scale), math.floor(18 * L.scale), false, T.sub)
    local margin = math.floor(64 * L.scale)
    local gap = math.floor(14 * L.scale)
    local panel_h = math.floor((L.content_h - nav_h
        - gap * (#panels + 1)) / math.max(#panels, 1))
    local planet_names = {
        mercury = "水星", venus = "金星", mars = "火星",
        jupiter = "木星", saturn = "土星", uranus = "天王星",
        neptune = "海王星",
    }

    for pi, panel in ipairs(panels) do
        local top = nav_h + gap + (pi - 1) * (panel_h + gap)
        local header_h = math.floor(54 * L.scale)
        local az_h = math.floor(40 * L.scale)
        local plot_x = margin
        local plot_w = L.w - margin - math.floor(28 * L.scale)
        local plot_y = top + header_h
        local plot_h = panel_h - header_h - az_h
        local jd = panel.jd
        local sun = Astronomy.sun_position(jd)
        local sun_h = Astronomy.equatorial_to_horizontal(
            sun.ra, sun.dec, jd, profile.lat, profile.lon)
        local center_az = sun_h.azimuth
        local ts = Astronomy.jd_to_unix(jd)

        -- Header: text with a separator line (no filled bar).
        local title_size = math.floor(22 * L.scale)
        local th = text_width(panel.title, title_size, true).h
        draw_text(bb, panel.title, math.floor(28 * L.scale),
            top + math.floor((header_h - th) / 2), title_size, true, T.fg)
        local right = string.format("%s  中心方位 %.0f°  %s",
            os.date("%m/%d %H:%M", ts), center_az, profile.label)
        local right_size = math.floor(18 * L.scale)
        local rw = text_width(right, right_size, false)
        draw_text(bb, right, L.w - rw.w - math.floor(28 * L.scale),
            top + math.floor((header_h - rw.h) / 2), right_size, false, T.sub)
        bb:paintRect(0, top + header_h - 2, L.w, 2, T.fg)

        local to_horizontal = Astronomy.horizontal_projector(
            jd, profile.lat, profile.lon)
        local function project(ra, dec)
            local altitude, azimuth = to_horizontal(ra, dec)
            local d = (azimuth - center_az + 540) % 360 - 180
            if d < -62 or d > 62 or altitude < -3
                or altitude > 52 then
                return nil
            end
            local x = plot_x + (d + 60) / 120 * plot_w
            local y = plot_y + plot_h
                - math.max(altitude, 0) / 50 * plot_h
            return x, y, altitude
        end
        local line_step = L.light and 3 or 1
        local function line(x1, y1, x2, y2, color, thick)
            local steps = math.max(1, math.floor(math.max(
                math.abs(x2 - x1), math.abs(y2 - y1)) / line_step))
            for i = 0, steps do
                local t = i / steps
                bb:paintRect(math.floor(x1 + (x2 - x1) * t),
                    math.floor(y1 + (y2 - y1) * t),
                    thick or 2, thick or 2, color)
            end
        end

        -- Grid: altitude lines with labels, azimuth lines.
        for alt = 0, 50, 10 do
            local y = plot_y + plot_h - alt / 50 * plot_h
            bb:paintRect(plot_x, math.floor(y), plot_w,
                alt == 0 and 3 or 1, alt == 0 and T.fg or T.line)
            if alt > 0 then
                draw_text(bb, alt .. "°",
                    math.floor(8 * L.scale), y - math.floor(12 * L.scale),
                    math.floor(13 * L.scale), false, T.sub)
            end
        end
        for d = -60, 60, 15 do
            local x = plot_x + (d + 60) / 120 * plot_w
            bb:paintRect(math.floor(x), plot_y, 1, plot_h, T.line)
        end
        -- Cardinal labels along the bottom, aligned to absolute azimuth.
        local az = math.ceil((center_az - 60) / 22.5) * 22.5
        while az <= center_az + 60 do
            local d = (az - center_az + 540) % 360 - 180
            local x = plot_x + (d + 60) / 120 * plot_w
            local name = Astronomy.azimuth_name_ja(az % 360)
            local bold = (name == "東" or name == "西"
                or name == "南" or name == "北")
            draw_text_fit(bb, name, x,
                plot_y + plot_h + math.floor(8 * L.scale),
                math.floor(110 * L.scale), math.floor(15 * L.scale),
                bold, bold and T.fg or T.sub)
            az = az + 22.5
        end

        -- Ecliptic curve.
        local prev_x, prev_y
        for lambda = 0, 360, 2 do
            local pt = Astronomy.ecliptic_point(lambda, jd)
            local x, y = project(pt.ra, pt.dec)
            if x and prev_x then
                line(prev_x, prev_y, x, y, T.sub, 3)
            end
            prev_x, prev_y = x, y
        end

        -- Stars, constellation lines and names.
        local projected = {}
        for i, star in ipairs(StarData.stars) do
            local x, y, alt = project(star[1], star[2])
            if x then
                projected[i] = { x = x, y = y, alt = alt, mag = star[3] }
            end
        end
        local centroids = {}
        for _, seg in ipairs(StarData.segments) do
            local a, b = projected[seg[2]], projected[seg[3]]
            if a and b then
                if show_lines then
                    line(a.x, a.y, b.x, b.y, T.faint)
                end
                local c = centroids[seg[1]]
                if not c then
                    c = { x = 0, y = 0, n = 0 }
                    centroids[seg[1]] = c
                end
                c.x = c.x + a.x + b.x
                c.y = c.y + a.y + b.y
                c.n = c.n + 2
            end
        end
        for _, p in pairs(projected) do
            if not L.light or p.mag < 3.5 then
            local size = p.mag < 0 and 7 or p.mag < 1 and 6
                or p.mag < 2 and 5 or p.mag < 3 and 4 or 3
            size = math.max(2, math.floor(size * L.scale))
            bb:paintRect(math.floor(p.x - size / 2),
                math.floor(p.y - size / 2), size, size, T.fg)
            end
        end
        if show_labels then
            for abbr, c in pairs(centroids) do
                if c.n >= 4 then
                    local name = StarData.constellation_names[abbr]
                    if name then
                        draw_text_fit(bb, name, c.x / c.n, c.y / c.n,
                            math.floor(150 * L.scale),
                            math.floor(15 * L.scale), false, T.sub)
                    end
                end
            end
            for _, bright in ipairs(StarData.bright) do
                local p = projected[bright[1]]
                if p and bright[3] < 1.5 then
                    draw_text(bb, bright[2], p.x + 8, p.y - 8,
                        math.floor(14 * L.scale), false, T.fg)
                end
            end
        end

        -- Moon and planets with names (the point of this chart).
        local moon = Astronomy.moon_position(jd)
        local mx, my = project(moon.ra, moon.dec)
        if mx then
            local phase = Astronomy.moon_phase(jd)
            paint_moon(bb, math.floor(mx), math.floor(my),
                math.floor(15 * L.scale), phase.illumination,
                phase.is_waxing, T.moon_lit, Blitbuffer.COLOR_BLACK, GRAY)
            draw_text(bb, "月", mx + 18, my - 10,
                math.floor(15 * L.scale), true, T.fg)
        end
        for _, key in ipairs(Astronomy.planet_keys()) do
            local pos = Astronomy.planet_position(key, jd)
            local x, y, alt = project(pos.ra, pos.dec)
            if x and alt > -1 then
                local r = math.floor(7 * L.scale)
                for dy = -r, r do
                    local half = math.floor(math.sqrt(
                        math.max(0, r * r - dy * dy)))
                    bb:paintRect(math.floor(x - half),
                        math.floor(y + dy), half * 2, 1, T.fg)
                end
                draw_text(bb, planet_names[key], x + r + 6,
                    y - math.floor(24 * L.scale),
                    math.floor(16 * L.scale), true, T.fg)
            end
        end
    end
end

-- Solar system page (star tab page 3): heliocentric ecliptic plane
-- seen from north, orbit radii scaled by sqrt(a) so Neptune fits.
function Frame:_paint_solar(bb, L, embedded)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local nav_h = embedded and 0 or math.floor(52 * L.scale)
    if not embedded then
        draw_text(bb, "‹ 黄道図", math.floor(28 * L.scale),
            math.floor(8 * L.scale), math.floor(20 * L.scale), true, T.fg)
        draw_text_fit(bb, "太陽系　3/3", L.w / 2,
            math.floor(10 * L.scale), math.floor(300 * L.scale),
            math.floor(18 * L.scale), false, T.sub)
    end
    local show_labels = self.settings:get("star_labels")
    local jd = Astronomy.jd_from_unix(os.time())
    local cx = embedded and math.floor(L.w / 2)
        or math.floor(L.w * 0.42)
    local cy = nav_h + math.floor((L.content_h - nav_h) / 2)
    local max_r = math.floor(math.min(L.content_h - nav_h,
        embedded and L.w or L.w * 0.80) / 2 - 30 * L.scale)
    local function orbit_px(a)
        return max_r * math.sqrt(a / 30.1)
    end
    local planets = {
        { key = "mercury", size = 5 },
        { key = "venus", size = 8 },
        { key = "earth", size = 8 },
        { key = "mars", size = 7 },
        { key = "jupiter", size = 15 },
        { key = "saturn", size = 13, ring = true },
        { key = "uranus", size = 10 },
        { key = "neptune", size = 10 },
    }
    -- Orbits
    for _, planet in ipairs(planets) do
        local pos = Astronomy.heliocentric(planet.key, jd)
        local rr = orbit_px(pos.a)
        for i = 0, 360, L.light and 3 or 1 do
            local a = math.rad(i)
            bb:paintRect(cx + math.floor(rr * math.cos(a)),
                cy + math.floor(rr * math.sin(a)), 2, 2, T.line)
        end
        planet.pos = pos
    end
    -- Sun (no glow: e-ink)
    local sun_r = math.floor(16 * L.scale)
    for dy = -sun_r, sun_r do
        local half = math.floor(math.sqrt(
            math.max(0, sun_r * sun_r - dy * dy)))
        bb:paintRect(cx - half, cy + dy, half * 2, 1, T.fg)
    end
    if show_labels then
        draw_text_fit(bb, "太陽", cx, cy + sun_r + math.floor(8 * L.scale),
            math.floor(80 * L.scale), math.floor(15 * L.scale), true, T.fg)
    end
    -- Planets with names; list on the right with distance.
    if embedded then
        for _, planet in ipairs(planets) do
            local pos = planet.pos
            local rp = orbit_px(pos.r)
            local lon = math.rad(pos.lon)
            local x = cx + rp * math.cos(lon)
            local y2 = cy - rp * math.sin(lon)
            local r = math.floor(planet.size * L.scale)
            for dy = -r, r do
                local half = math.floor(math.sqrt(
                    math.max(0, r * r - dy * dy)))
                bb:paintRect(math.floor(x - half), math.floor(y2 + dy),
                    half * 2, 1, T.fg)
            end
            if planet.ring then
                for i = 0, 360, L.light and 6 or 2 do
                    local a = math.rad(i)
                    bb:paintRect(math.floor(x + r * 1.9 * math.cos(a)),
                        math.floor(y2 + r * 0.55 * math.sin(a)),
                        2, 2, T.fg)
                end
            end
            if self.settings:get("star_labels") then
                draw_text(bb, pos.name_ja, x + r + 8,
                    y2 - math.floor(12 * L.scale),
                    math.floor(15 * L.scale), true, T.fg)
            end
        end
        return
    end
    local info_x = math.floor(L.w * 0.80)
    local info_w = L.w - info_x - math.floor(28 * L.scale)
    local y = nav_h + math.floor(40 * L.scale)
    draw_text_fit(bb, os.date("%Y/%m/%d"), info_x + info_w / 2, y,
        info_w, math.floor(18 * L.scale), false, T.sub)
    y = y + math.floor(56 * L.scale)
    for _, planet in ipairs(planets) do
        local pos = planet.pos
        local rp = orbit_px(pos.r)
        local lon = math.rad(pos.lon)
        local x = cx + rp * math.cos(lon)
        local y2 = cy - rp * math.sin(lon)
        local r = math.floor(planet.size * L.scale)
        for dy = -r, r do
            local half = math.floor(math.sqrt(
                math.max(0, r * r - dy * dy)))
            bb:paintRect(math.floor(x - half), math.floor(y2 + dy),
                half * 2, 1, T.fg)
        end
        if planet.ring then
            for i = 0, 360, L.light and 6 or 2 do
                local a = math.rad(i)
                bb:paintRect(math.floor(x + r * 1.9 * math.cos(a)),
                    math.floor(y2 + r * 0.55 * math.sin(a)), 2, 2, T.fg)
            end
        end
        if show_labels then
            draw_text(bb, pos.name_ja, x + r + 8,
                y2 - math.floor(12 * L.scale),
                math.floor(15 * L.scale), true, T.fg)
        end
        draw_text(bb, pos.name_ja, info_x, y,
            math.floor(17 * L.scale), false, T.fg)
        local dist = string.format("%.2f AU", pos.r)
        local dw = text_width(dist, math.floor(17 * L.scale), false)
        draw_text(bb, dist, info_x + info_w - dw.w, y,
            math.floor(17 * L.scale), false, T.sub)
        y = y + math.floor(48 * L.scale)
    end
    draw_text_fit(bb, "軌道半径は√a比例", info_x + info_w / 2,
        y + math.floor(10 * L.scale), info_w,
        math.floor(13 * L.scale), false, T.faint)
    local row_y = y + math.floor(64 * L.scale)
    local row_h = math.floor(56 * L.scale)
    bb:paintRect(info_x, row_y, info_w, 2, T.line)
    draw_text(bb, "文字", info_x, row_y + math.floor(12 * L.scale),
        math.floor(17 * L.scale), false, T.fg)
    local state = show_labels and "ON" or "OFF"
    local sw = text_width(state, math.floor(17 * L.scale), true)
    draw_text(bb, state, info_x + info_w - sw.w,
        row_y + math.floor(12 * L.scale),
        math.floor(17 * L.scale), true, T.fg)
    bb:paintRect(info_x, row_y + row_h, info_w, 2, T.line)
    self._solar_toggle_rect = {
        x = info_x, y = row_y, w = info_w, h = row_h }
end

function Frame:_paint_star(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local profile = self:_profile()
    local sl = self:_star_layout(L)
    self:_paint_star_chart(bb, L, sl.cx, sl.cy, sl.radius)
    local info_x, info_w = sl.info_x, sl.info_w
    local y = math.floor(70 * L.scale)
    local d = draw_text_fit(bb, "今の空", info_x + info_w / 2, y, info_w,
        math.floor(30 * L.scale), true, T.fg)
    y = y + d.h + math.floor(26 * L.scale)
    d = draw_text_fit(bb, os.date("%H:%M"), info_x + info_w / 2, y, info_w,
        math.floor(40 * L.scale), true, T.fg)
    y = y + d.h + math.floor(22 * L.scale)
    draw_text_fit(bb, profile.label, info_x + info_w / 2, y, info_w,
        math.floor(20 * L.scale), false, T.sub)

    for _, row in ipairs(sl.toggles) do
        local on = self.settings:get(row.key)
        draw_text(bb, row.label, info_x + math.floor(22 * L.scale),
            row.y + math.floor(20 * L.scale), math.floor(20 * L.scale),
            false, T.fg)
        local state = on and "ON" or "OFF"
        local sw = text_width(state, math.floor(20 * L.scale), true)
        draw_text(bb, state,
            info_x + info_w - sw.w - math.floor(22 * L.scale),
            row.y + math.floor(20 * L.scale), math.floor(20 * L.scale),
            true, on and T.fg or T.faint)
        bb:paintRect(info_x, row.y + row.h - 2, info_w, 2, T.line)
    end
    local last = sl.toggles[#sl.toggles]
    draw_text_fit(bb, "タップで切替", info_x + info_w / 2,
        last.y + last.h + math.floor(14 * L.scale), info_w,
        math.floor(14 * L.scale), false, T.faint)
    draw_text(bb, "黄道図 ›", info_x + math.floor(22 * L.scale),
        sl.nav_y + math.floor(20 * L.scale), math.floor(20 * L.scale),
        true, T.fg)
    local page = "1/3"
    local pw = text_width(page, math.floor(16 * L.scale), false)
    draw_text(bb, page, info_x + info_w - pw.w - math.floor(22 * L.scale),
        sl.nav_y + math.floor(24 * L.scale), math.floor(16 * L.scale),
        false, T.sub)
    bb:paintRect(info_x, sl.nav_y + sl.nav_h - 2, info_w, 2, T.line)
end

--------------------------------------------------------------------------
-- Settings screen (reached from the button bar; location lives here now)
--------------------------------------------------------------------------

--------------------------------------------------------------------------
-- Self-update from GitHub releases (for use after the repo is public)
--------------------------------------------------------------------------

local UPDATE_REPO = "ehjivh/Kindle-astroframe"

-- HTTPS GET following redirects manually (GitHub asset and zipball
-- URLs redirect). Returns the response body, or nil and an error.
-- The body is collected per request: reusing one ltn12 sink across
-- redirects fails because the first (redirect) response closes it
-- ("attempt to use a closed file" with sink.file, seen on device).
local function https_get_follow(url)
    local https = require("ssl.https")
    local ltn12 = require("ltn12")
    for _ = 1, 6 do
        local chunks = {}
        local ok, code, headers = https.request{
            url = url,
            sink = ltn12.sink.table(chunks),
            redirect = false,
            headers = {
                ["User-Agent"] = "astroframe/" .. VERSION
                    .. " (Kindle PW3)",
                ["Accept"] = "application/vnd.github+json",
            },
        }
        if not ok then
            return nil, tostring(code)
        end
        if code == 200 then
            return table.concat(chunks)
        end
        local location = headers
            and (headers.location or headers.Location)
        if (code == 301 or code == 302 or code == 303
            or code == 307 or code == 308) and location then
            url = location
        else
            return nil, "HTTP " .. tostring(code)
        end
    end
    return nil, "redirect loop"
end

function Frame:_check_update()
    UIManager:show(InfoMessage:new{
        text = "アップデートを確認しています…",
        timeout = 2,
    })
    -- Let the message paint before the synchronous request blocks.
    UIManager:scheduleIn(0.5, function()
        local ok, err = pcall(self._check_update_now, self)
        if not ok then
            logger.warn("astroframe update check failed:", err)
            UIManager:show(InfoMessage:new{
                text = "アップデート確認に失敗しました\n"
                    .. tostring(err),
            })
        end
    end)
end

function Frame:_check_update_now()
        local body, err = https_get_follow(
            "https://api.github.com/repos/" .. UPDATE_REPO
                .. "/releases/latest")
        if not body then
            UIManager:show(InfoMessage:new{
                text = "アップデート確認に失敗しました\n"
                    .. tostring(err)
                    .. "\n（リポジトリ公開とWi-Fi接続を確認）",
            })
            return
        end
        local release = Logic.parse_release(body)
        if not release then
            UIManager:show(InfoMessage:new{
                text = "リリース情報を読み取れませんでした",
            })
            return
        end
        if Logic.compare_versions(release.tag, VERSION) <= 0 then
            UIManager:show(InfoMessage:new{
                text = string.format(
                    "最新版です（現在 v%s、最新 %s）",
                    VERSION, release.tag),
            })
            return
        end
        UIManager:show(ConfirmBox:new{
            text = string.format(
                "新しいバージョン %s があります（現在 v%s）。\n"
                .. "ダウンロードして更新しますか？\n"
                .. "更新後はKOReaderの再起動が必要です。",
                release.tag, VERSION),
            ok_text = "更新する",
            cancel_text = "やめる",
            ok_callback = function()
                self:_apply_update(release)
            end,
        })
end

function Frame:_apply_update(release)
    UIManager:show(InfoMessage:new{
        text = "ダウンロードしています…",
        timeout = 2,
    })
    UIManager:scheduleIn(0.5, function()
        local ok, err = pcall(self._apply_update_now, self, release)
        if not ok then
            logger.warn("astroframe update failed:", err)
            UIManager:show(InfoMessage:new{
                text = "アップデートに失敗しました\n"
                    .. tostring(err)
                    .. "\n現在の版はそのままです。",
            })
        end
    end)
end

function Frame:_apply_update_now(release)
        local base = DataStorage:getFullDataDir()
        local zip_path = base .. "/astroframe_update.zip"
        local tmp_dir = base .. "/astroframe_update_tmp"
        local plugin_dir = base .. "/plugins/astroframe.koplugin"
        local backup_dir = plugin_dir .. ".bak"
        local function fail(msg)
            UIManager:show(InfoMessage:new{
                text = "アップデートに失敗しました\n" .. msg
                    .. "\n現在の版はそのままです。",
            })
        end
        local body, err = https_get_follow(release.url)
        if not body then
            fail("ダウンロード失敗: " .. tostring(err))
            return
        end
        local file = io.open(zip_path, "wb")
        if not file then
            fail("保存先を開けません")
            return
        end
        file:write(body)
        file:close()
        os.execute(string.format(
            "rm -rf '%s' && mkdir -p '%s' && unzip -o -q '%s' -d '%s'",
            tmp_dir, tmp_dir, zip_path, tmp_dir))
        -- Locate astroframe.koplugin inside the archive: either at
        -- the root (release asset) or under Kindle-astroframe-<sha>/
        -- (source zipball).
        local found
        local candidates = { tmp_dir .. "/astroframe.koplugin" }
        local ls = io.popen("ls -1 '" .. tmp_dir .. "' 2>/dev/null")
        if ls then
            for name in ls:lines() do
                candidates[#candidates + 1] =
                    tmp_dir .. "/" .. name .. "/astroframe.koplugin"
            end
            ls:close()
        end
        for _, cand in ipairs(candidates) do
            local f = io.open(cand .. "/main.lua", "rb")
            if f then
                f:close()
                found = cand
                break
            end
        end
        if not found then
            fail("展開できませんでした（unzip不可の可能性）")
            return
        end
        -- Verify the extracted version matches the release tag.
        local meta = io.open(found .. "/_meta.lua", "rb")
        local meta_text = meta and meta:read("*a") or ""
        if meta then meta:close() end
        local new_version = meta_text:match('version%s*=%s*"([^"]+)"')
        if not new_version
            or Logic.compare_versions(new_version, VERSION) <= 0 then
            fail("展開した版が新しくありません")
            return
        end
        -- Swap directories, keeping the previous version as .bak.
        os.execute(string.format("rm -rf '%s'", backup_dir))
        if not os.rename(plugin_dir, backup_dir) then
            fail("現在のプラグインを退避できません")
            return
        end
        if not os.rename(found, plugin_dir) then
            os.rename(backup_dir, plugin_dir)
            fail("新しいプラグインを配置できません")
            return
        end
        os.execute(string.format("rm -rf '%s'", tmp_dir))
        os.remove(zip_path)
        UIManager:show(InfoMessage:new{
            text = string.format(
                "v%s へ更新しました。\n"
                .. "KOReaderを再起動すると反映されます。\n"
                .. "旧版は astroframe.koplugin.bak に残してあります。",
                new_version),
        })
end

-- Settings are split into two pages. Page 2 holds the items that can
-- also be changed on their own screens (clock style on the clock
-- screen, star labels/lines on the star chart).
function Frame:_settings_rows(page)
    local st = self.settings
    local function onoff(v) return v and "ON" or "OFF" end
    if page == 2 then
        return {
            { id = "brightness", label = "画面の明るさ",
              value = tostring(st:get("brightness") or 12) },
            { id = "clock_analog", label = "時計",
              value = st:get("clock_analog") and "アナログ" or "デジタル" },
            { id = "star_labels", label = "星図の文字",
              value = onoff(st:get("star_labels")) },
            { id = "star_lines", label = "星図の星座線",
              value = onoff(st:get("star_lines")) },
            { id = "star_aircraft", label = "星図の飛行機",
              value = onoff(st:get("star_aircraft"))
                  .. (self:_light_mode() and "（軽量中停止）" or "") },
            { id = "star_satellites", label = "星図の人工衛星",
              value = onoff(st:get("star_satellites"))
                  .. (self:_light_mode() and "（軽量中停止）" or "") },
            { id = "switchbot", label = "SwitchBot気温",
              value = onoff(st:get("switchbot")) },
            { id = "switchbot_graph", indent = true, label = "気温履歴グラフ",
              value = "開く ›" },
            { id = "switchbot_home", indent = true, label = "ホームに表示する気温",
              value = self:_switchbot_home_label() },
            { id = "gcal", label = "Googleカレンダー",
              value = onoff(st:get("gcal")) },
            { id = "gcal_recurring", indent = true, label = "繰り返し予定の表示",
              value = onoff(st:get("gcal_recurring")) },
            { id = "gcal_dots", indent = true, label = "予定のある日の点",
              value = onoff(st:get("gcal_dots")) },
        }
    end
    return {
        { id = "profile", label = "地点",
          value = self:_profile().label },
        { id = "home_content", label = "ホーム表示",
          value = st:get("home_content") == "star" and "星図"
              or st:get("home_content") == "solar" and "太陽系"
              or "写真" },
        { id = "theme", label = "表示モード",
          value = st:get("theme") == "light" and "ライト"
              or st:get("theme") == "auto" and "自動（日の出／日没）"
              or "ダーク" },
        { id = "power_mode", label = "電源モード",
          value = st:get("power_mode") == "mains" and "常時給電"
              or st:get("power_mode") == "auto"
              and "自動（充電で切替）" or "電池" },
        { id = "rotation", label = "横置きの向き",
          value = st:get("rotation") == "clockwise"
              and "時計回り" or "反時計回り" },
        { id = "photo_interval", label = "写真の送り間隔",
          value = string.format("%d分",
              math.floor((st:get("photo_interval") or 600) / 60)) },
        { id = "auto_switch", label = "自動切替（時間帯）",
          value = st:get("auto_switch") and "ON" or "OFF" },
        { id = "night_dim", label = "深夜減光（23〜6時）",
          value = st:get("night_dim") and "ON" or "OFF" },
        { id = "ultra_low_power", label = "超省電力（15分更新）",
          value = onoff(st:get("ultra_low_power")) },
        { id = "light_mode", label = "軽量モード",
          value = st:get("light_mode") == "on" and "ON"
              or st:get("light_mode") == "off" and "OFF"
              or (self:_light_mode() and "自動（ON）" or "自動（OFF）") },
        { id = "update", label = "アップデート確認",
          value = "現在 v" .. VERSION },
        { id = "autostart", label = "KOReader起動時に自動で開く",
          value = onoff(st:get("autostart")) },
    }
end

function Frame:_settings_layout(L)
    local margin = math.floor(56 * L.scale)
    local row_w = math.floor(L.w * 0.52)
    return {
        margin = margin,
        row_w = row_w,
        top = math.floor(118 * L.scale),
        row_h = math.floor(64 * L.scale),
        info_x = margin + row_w + math.floor(56 * L.scale),
        info_w = L.w - margin - row_w - math.floor(56 * L.scale) - margin,
    }
end


function Frame:_battery_log_sample()
    local now = os.time()
    if self._battery_sample_at and now - self._battery_sample_at < 300 then
        return
    end
    self._battery_sample_at = now
    local capacity, charging = battery_info()
    Battery.sample(DataStorage:getSettingsDir(), capacity, charging,
        self.settings:get("ultra_low_power"))
end

function Frame:_paint_battery_history(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local margin = math.floor(64 * L.scale)
    local range = self._battery_range or 86400
    draw_text(bb, "◀ 設定", margin, math.floor(36 * L.scale),
        math.floor(18 * L.scale), false, T.sub)
    draw_text_fit(bb, "電池履歴", L.w / 2, math.floor(30 * L.scale),
        L.w - margin * 2, math.floor(34 * L.scale), true, T.fg)
    draw_text(bb, range == 86400 and "［24時間］ 7日" or "24時間 ［7日］",
        L.w - margin - math.floor(220 * L.scale),
        math.floor(36 * L.scale), math.floor(18 * L.scale), true, T.fg)
    local entries = Battery.history(DataStorage:getSettingsDir())
    local now = os.time()
    local from = now - range
    local shown = {}
    for _, e in ipairs(entries) do
        if e.ts >= from then shown[#shown + 1] = e end
    end
    local gx = margin + math.floor(70 * L.scale)
    local gy = math.floor(150 * L.scale)
    local gw = L.w - gx - margin
    local gh = math.floor(L.content_h * 0.50)
    for _, pct in ipairs({ 0, 25, 50, 75, 100 }) do
        local y = gy + gh - math.floor(gh * pct / 100)
        for x = gx, gx + gw, math.floor(16 * L.scale) do
            bb:paintRect(x, y, 3, 2, T.line)
        end
        draw_text(bb, pct .. "%", margin, y - math.floor(12 * L.scale),
            math.floor(15 * L.scale), false, T.sub)
    end
    bb:paintRect(gx, gy, 2, gh, T.faint)
    bb:paintRect(gx, gy + gh, gw, 2, T.faint)
    local prev = nil
    for _, e in ipairs(shown) do
        local x = gx + math.floor(gw * (e.ts - from) / range)
        local y = gy + gh - math.floor(gh * e.cap / 100)
        if prev and e.ts - prev.ts <= 3600 then
            local steps = math.max(1, math.abs(x - prev.x))
            for i = 0, steps do
                local t = i / steps
                bb:paintRect(math.floor(prev.x + (x - prev.x) * t) - 1,
                    math.floor(prev.y + (y - prev.y) * t) - 1,
                    3, 3, e.charging and T.faint or T.fg)
            end
        end
        prev = { x = x, y = y, ts = e.ts }
    end
    if #shown == 0 then
        draw_text_fit(bb, "記録がまだありません（5分ごとに記録します）",
            L.w / 2, gy + gh / 2, gw, math.floor(20 * L.scale),
            false, T.sub)
    end
    local fmt = range == 86400 and "%H:%M" or "%m/%d"
    for i = 0, 4 do
        local ts = from + math.floor(range * i / 4)
        draw_text_fit(bb, os.date(fmt, ts),
            gx + math.floor(gw * i / 4),
            gy + gh + math.floor(16 * L.scale),
            math.floor(120 * L.scale), math.floor(15 * L.scale),
            false, T.sub)
    end
    local capacity = battery_info()
    local function rate_line(label, pred)
        local rate = Battery.discharge_rate(entries, pred)
        return label .. " " .. (rate
            and string.format("%.2f %%/時（1日で約%.0f%%）",
                rate, rate * 24)
            or "計測中（30分以上の記録が必要）")
    end
    local lines = {
        string.format("現在 %s%%　記録 %d件（%s）",
            capacity and tostring(capacity) or "?",
            #entries,
            #entries > 0
                and os.date("%m/%d %H:%M", entries[1].ts) .. " から"
                or "なし"),
        rate_line("放電速度（全体）", function() return true end),
        rate_line("放電速度（超省電力中）",
            function(e) return e.ultra end),
        rate_line("放電速度（通常時）",
            function(e) return not e.ultra end),
    }
    local y = gy + gh + math.floor(70 * L.scale)
    for _, line in ipairs(lines) do
        draw_text(bb, line, margin, y, math.floor(20 * L.scale),
            false, T.fg)
        y = y + math.floor(46 * L.scale)
    end
end

-- SwitchBot meters: fetched every 15 minutes when enabled in
-- settings; readings are logged locally for the history graph.
function Frame:_gcal_events()
    if self._gcal_events_cache then return self._gcal_events_cache end
    local cfg = GCal.load_config(DataStorage:getSettingsDir())
    local events, fetched = GCal.load_all_cached(
        DataStorage:getSettingsDir(), cfg)
    self._gcal_fetched = fetched
    self._gcal_events_cache = events
    return events
end

function Frame:_gcal_tick(force)
    if not self.settings:get("gcal") then return end
    local now = os.time()
    if not force and self._gcal_fetch_at
        and now - self._gcal_fetch_at < GCal.FETCH_INTERVAL then
        return
    end
    local _, fetched = GCal.load_cache(DataStorage:getSettingsDir())
    if not force and fetched
        and now - fetched < GCal.FETCH_INTERVAL then
        self._gcal_fetch_at = fetched
        return
    end
    self._gcal_fetch_at = now
    local cfg, err = GCal.load_config(DataStorage:getSettingsDir())
    if not cfg then
        self._gcal_error = err
        return
    end
    local events = {}
    local errors = {}
    for i, cal in ipairs(cfg.calendars) do
        local ics, ferr = GCal.fetch(cal)
        if ics then
            GCal.save_cache(DataStorage:getSettingsDir(), ics, i)
            for _, ev in ipairs(GCal.parse(ics)) do
                ev.calendar = cal.label
                events[#events + 1] = ev
            end
        else
            errors[#errors + 1] = (cal.label or ("カレンダー" .. i))
                .. ": " .. tostring(ferr)
            local cached = GCal.load_cache(
                DataStorage:getSettingsDir(), i)
            if cached then
                for _, ev in ipairs(GCal.parse(cached)) do
                    ev.calendar = cal.label
                    events[#events + 1] = ev
                end
            end
        end
    end
    self._gcal_error = #errors > 0 and table.concat(errors, " / ")
        or nil
    self._gcal_events_cache = events
    self._gcal_fetched = now
end

function Frame:_switchbot_tick()
    if not self.settings:get("switchbot") then return end
    local now = os.time()
    if self._switchbot_at and now - self._switchbot_at < 900 then
        return
    end
    self._switchbot_at = now
    local dir = DataStorage:getSettingsDir()
    local cfg, err = SwitchBot.load_config(dir)
    if not cfg then
        self._switchbot_error = err
        return
    end
    self._switchbot_error = nil
    self._switchbot_cfg = cfg
    self._switchbot_now = self._switchbot_now or {}
    for _, dev in ipairs(cfg.devices) do
        local temp, hum, ferr = SwitchBot.fetch(cfg, dev.id)
        if temp then
            self._switchbot_now[dev.id] = {
                temp = temp, humidity = hum, at = now,
                label = dev.label,
            }
            SwitchBot.sample(dir, dev.id, temp, hum)
        else
            self._switchbot_error = ferr
        end
    end
end

function Frame:_switchbot_home_label()
    local cfg = self._switchbot_cfg
    if not cfg then
        cfg = SwitchBot.load_config(DataStorage:getSettingsDir())
        self._switchbot_cfg = cfg
    end
    if not cfg then return "未設定" end
    local id = self.settings:get("switchbot_home_id")
    for _, dev in ipairs(cfg.devices) do
        if dev.id == id then return dev.label end
    end
    return cfg.devices[1].label
end

function Frame:_switchbot_lines(home_only)
    if not self.settings:get("switchbot") then return nil end
    if self._switchbot_error and not self._switchbot_now then
        return { "SwitchBot: " .. self._switchbot_error }
    end
    if not self._switchbot_cfg then return nil end
    local lines = {}
    local home_id = self.settings:get("switchbot_home_id")
        or self._switchbot_cfg.devices[1].id
    for _, dev in ipairs(self._switchbot_cfg.devices) do
        if home_only and dev.id ~= home_id then
            -- Home shows a single selected meter.
        else
        local cur = self._switchbot_now
            and self._switchbot_now[dev.id]
        if cur then
            local age = os.time() - cur.at
            lines[#lines + 1] = string.format("%s %.1f℃%s%s",
                dev.label, cur.temp,
                cur.humidity
                    and string.format(" 湿度%.0f%%", cur.humidity)
                    or "",
                age >= 1800
                    and string.format("（約%d時間前）",
                        math.floor(age / 3600))
                    or "")
        end
        end
    end
    return #lines > 0 and lines or nil
end

function Frame:_paint_temperature_history(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local margin = math.floor(64 * L.scale)
    local range = self._temp_range or 86400
    draw_text(bb, "◀ 設定", margin, math.floor(36 * L.scale),
        math.floor(18 * L.scale), false, T.sub)
    draw_text_fit(bb, "気温履歴", L.w / 2, math.floor(30 * L.scale),
        L.w - margin * 2, math.floor(34 * L.scale), true, T.fg)
    draw_text(bb, range == 86400 and "［24時間］ 7日" or "24時間 ［7日］",
        L.w - margin - math.floor(220 * L.scale),
        math.floor(36 * L.scale), math.floor(18 * L.scale), true, T.fg)
    local dir = DataStorage:getSettingsDir()
    local cfg = self._switchbot_cfg
        or SwitchBot.load_config(dir)
    local entries = SwitchBot.history(dir)
    local now = os.time()
    local from = now - range
    local shown = {}
    local tmin, tmax
    for _, e in ipairs(entries) do
        if e.ts >= from then
            shown[#shown + 1] = e
            tmin = tmin and math.min(tmin, e.temp) or e.temp
            tmax = tmax and math.max(tmax, e.temp) or e.temp
        end
    end
    if tmin then
        tmin = math.floor(tmin - 1)
        tmax = math.ceil(tmax + 1)
        if tmax - tmin < 4 then tmax = tmin + 4 end
    else
        tmin, tmax = 0, 30
    end
    local gx = margin + math.floor(70 * L.scale)
    local gy = math.floor(150 * L.scale)
    local gw = L.w - gx - margin
    local gh = math.floor(L.content_h * 0.50)
    for i = 0, 4 do
        local temp = tmin + (tmax - tmin) * i / 4
        local y = gy + gh - math.floor(gh * i / 4)
        for x = gx, gx + gw, math.floor(16 * L.scale) do
            bb:paintRect(x, y, 3, 2, T.line)
        end
        draw_text(bb, string.format("%.0f℃", temp), margin,
            y - math.floor(12 * L.scale),
            math.floor(15 * L.scale), false, T.sub)
    end
    bb:paintRect(gx, gy, 2, gh, T.faint)
    bb:paintRect(gx, gy + gh, gw, 2, T.faint)
    -- One polyline per device; later devices use thinner dots.
    local by_device = {}
    for _, e in ipairs(shown) do
        by_device[e.device] = by_device[e.device] or {}
        local list = by_device[e.device]
        list[#list + 1] = e
    end
    local device_index = 0
    local stats = {}
    local labels = {}
    if cfg then
        for _, dev in ipairs(cfg.devices) do
            labels[dev.id] = dev.label
        end
    end
    for device, list in pairs(by_device) do
        device_index = device_index + 1
        local size = device_index == 1 and 3 or 2
        local color = device_index == 1 and T.fg or T.sub
        local prev = nil
        local lo, hi, sum = list[1].temp, list[1].temp, 0
        for _, e in ipairs(list) do
            lo = math.min(lo, e.temp)
            hi = math.max(hi, e.temp)
            sum = sum + e.temp
            local x = gx + math.floor(gw * (e.ts - from) / range)
            local y = gy + gh - math.floor(
                gh * (e.temp - tmin) / (tmax - tmin))
            if prev and e.ts - prev.ts <= 3600 then
                local steps = math.max(1, math.abs(x - prev.x))
                for i = 0, steps do
                    local t = i / steps
                    bb:paintRect(
                        math.floor(prev.x + (x - prev.x) * t) - 1,
                        math.floor(prev.y + (y - prev.y) * t) - 1,
                        size, size, color)
                end
            end
            prev = { x = x, y = y, ts = e.ts }
        end
        stats[#stats + 1] = string.format(
            "%s 現在%.1f℃ 最高%.1f℃ 最低%.1f℃ 平均%.1f℃",
            labels[device] or device, list[#list].temp, hi, lo,
            sum / #list)
    end
    if #shown == 0 then
        draw_text_fit(bb,
            "記録がまだありません（15分ごとに記録します）",
            L.w / 2, gy + gh / 2, gw, math.floor(20 * L.scale),
            false, T.sub)
    end
    local fmt = range == 86400 and "%H:%M" or "%m/%d"
    for i = 0, 4 do
        local ts = from + math.floor(range * i / 4)
        draw_text_fit(bb, os.date(fmt, ts),
            gx + math.floor(gw * i / 4),
            gy + gh + math.floor(16 * L.scale),
            math.floor(120 * L.scale), math.floor(15 * L.scale),
            false, T.sub)
    end
    local y = gy + gh + math.floor(70 * L.scale)
    table.sort(stats)
    for _, line in ipairs(stats) do
        draw_text(bb, line, margin, y, math.floor(20 * L.scale),
            false, T.fg)
        y = y + math.floor(46 * L.scale)
    end
end

-- Device information for the settings screen. Everything is best-effort:
-- values that cannot be read on this device are shown as unknown rather
-- than guessed. Cached briefly because it shells out.
function Frame:_device_info()
    local now = os.time()
    if self._device_info_cache
        and now - (self._device_info_at or 0) < 10 then
        return self._device_info_cache
    end
    local lines = {}
    local function add(label, value)
        lines[#lines + 1] = { label = label,
            value = value or "不明" }
    end
    add("astroframe", "v" .. VERSION)
    local ok_ver, koreader_ver = pcall(require, "version")
    local koreader_str = nil
    if ok_ver and type(koreader_ver) == "table"
        and koreader_ver.getShortVersion then
        local ok2, v = pcall(function()
            return koreader_ver:getShortVersion()
        end)
        if ok2 then koreader_str = tostring(v) end
    elseif ok_ver and type(koreader_ver) == "string" then
        koreader_str = koreader_ver
    end
    add("KOReader", koreader_str)
    add("端末", Device.model)
    local firmware = Device.firmware_rev
        or shell_output("cat /etc/prettyversion.txt")
    if firmware then
        firmware = firmware:gsub("%s*%(.*%)%s*$", "")
    end
    add("ファームウェア", firmware)
    -- IPv4 addresses per interface (wlan0, plus tailscale0 when present).
    local ip_out = shell_output("ip -4 addr show")
        or shell_output("ifconfig")
    local found_ip = false
    if ip_out then
        local iface = nil
        for line in ip_out:gmatch("[^\n]+") do
            local name = line:match("^%d+:%s+([%w_%-%.]+)[:@]")
                or line:match("^([%w_%-%.]+)%s+Link")
            if name then iface = name end
            local addr = line:match("inet%s+(%d+%.%d+%.%d+%.%d+)")
                or line:match("inet addr:(%d+%.%d+%.%d+%.%d+)")
            if addr and addr ~= "127.0.0.1" then
                add("IP (" .. (iface or "?") .. ")", addr)
                found_ip = true
            end
        end
    end
    if not found_ip then
        add("IPアドレス", nil)
    end
    local ssid = shell_output("iwgetid -r")
        or shell_output("lipc-get-prop com.lab126.wifid ssid")
    if ssid and #ssid <= 40 then
        add("Wi-Fi", ssid)
    end
    local battery = battery_text()
    add("電池", battery ~= "" and battery:gsub("^電池 ", "") or nil)
    add("画面", string.format("%dx%d", Screen:getWidth(),
        Screen:getHeight()))
    add("写真", string.format("%d枚", self.playlist:count()))
    local df = shell_output("df -k " .. DataStorage:getFullDataDir())
    local avail_kb = df and tonumber(df:match("%s(%d+)%s+%d+%%%s"))
    add("空き容量", avail_kb
        and string.format("%.1f GB", avail_kb / 1048576) or nil)
    local uptime = shell_output("cat /proc/uptime")
    local up_sec = uptime and tonumber(uptime:match("^(%d+)"))
    if up_sec then
        local d = math.floor(up_sec / 86400)
        local h = math.floor(up_sec % 86400 / 3600)
        local m = math.floor(up_sec % 3600 / 60)
        add("稼働時間", d > 0
            and string.format("%d日%d時間", d, h)
            or string.format("%d時間%d分", h, m))
    end
    self._device_info_cache = lines
    self._device_info_at = now
    return lines
end

function Frame:_paint_settings(bb, L)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local sl = self:_settings_layout(L)
    local page = self._settings_page or 1
    if page ~= 4 and page ~= 5 then
        draw_text_fit(bb, string.format("設定（%d／3）", page),
            L.w / 2, math.floor(44 * L.scale),
            L.w - sl.margin * 2, math.floor(32 * L.scale), true)
    end
    if page == 4 then
        self:_paint_battery_history(bb, L)
        return
    end
    if page == 5 then
        self:_paint_temperature_history(bb, L)
        return
    end
    if page == 3 then
        self:_paint_help(bb, L, sl)
        return
    end
    local rows = self:_settings_rows(page)
    local font_size = math.floor(21 * L.scale)
    for i, row in ipairs(rows) do
        local y = sl.top + (i - 1) * sl.row_h
        -- Center the text in the row by its measured height: font
        -- sizes are points and render ~1.7x larger in pixels, so a
        -- fixed offset lets the text cross the separator line.
        local lh = text_width(row.label, font_size, false).h
        local ty = y + math.floor((sl.row_h - lh) / 2)
        draw_text(bb, row.label,
            sl.margin + (row.indent and math.floor(40 * L.scale) or 0),
            ty, font_size, false,
            row.indent and T.sub or nil)
        local vw = text_width(row.value, font_size, true)
        draw_text(bb, row.value, sl.margin + sl.row_w - vw.w,
            y + math.floor((sl.row_h - vw.h) / 2), font_size, true)
        local indent_px = row.indent and math.floor(40 * L.scale) or 0
        bb:paintRect(sl.margin + indent_px, y + sl.row_h - 2,
            sl.row_w - indent_px, 2, T.line)
    end
    local nav_y = sl.top + #rows * sl.row_h
        + math.floor(16 * L.scale)
    draw_text_fit(bb, page == 1 and "次のページ ›"
            or "次のページ（ヘルプ） ›",
        sl.margin + sl.row_w / 2, nav_y,
        sl.row_w, math.floor(18 * L.scale), true, T.sub)
    draw_text_fit(bb, page == 1
            and "行タップで切替（地点は左半分で前へ）"
            or "時計・星図の画面でも切り替えできます",
        sl.margin + sl.row_w / 2,
        nav_y + math.floor(44 * L.scale),
        sl.row_w, math.floor(14 * L.scale), false, T.sub)

    -- Device information panel (right side).
    local ix, iw = sl.info_x, sl.info_w
    bb:paintRect(ix - math.floor(28 * L.scale), sl.top,
        2, 10 * sl.row_h, T.line)
    local y = sl.top
    local d = draw_text_fit(bb, "端末情報", ix + iw / 2, y, iw,
        math.floor(22 * L.scale), true)
    y = y + d.h + math.floor(20 * L.scale)
    for _, line in ipairs(self:_device_info()) do
        if line.label == "電池" then
            self._battery_line_rect = {
                x = ix, y = y - math.floor(8 * L.scale),
                w = iw, h = math.floor(52 * L.scale),
            }
        end
        draw_text(bb, line.label == "電池" and "電池 ›" or line.label,
            ix, y, math.floor(15 * L.scale),
            false, line.label == "電池" and T.fg or T.sub)
        local vw = text_width(line.value, math.floor(15 * L.scale), false)
        if vw.w > iw * 0.62 then
            draw_text_fit(bb, line.value, ix + iw - iw * 0.31, y,
                iw * 0.62, math.floor(15 * L.scale), false)
        else
            draw_text(bb, line.value, ix + iw - vw.w, y,
                math.floor(15 * L.scale), false)
        end
        y = y + math.floor(52 * L.scale)
    end
end

-- Help (settings page 3): specification and operation summary.
function Frame:_paint_help(bb, L, sl)
    local T = self:_theme()
    local margin = sl.margin
    local col_w = math.floor((L.w - margin * 2
        - math.floor(64 * L.scale)) / 2)
    local columns = {
        {
            { "画面と操作", true },
            { "下のボタン帯と左右スワイプで画面を切り替える。", false },
            { "ホーム：写真（タップで送り、長押しで送り停止）", false },
            { "　または星図・太陽系。時刻・月・天気の要約。", false },
            { "カレンダー：日を押すと月・天文情報と", false },
            { "　おすすめ観望時間、20時の惑星を表示。", false },
            { "時計：タップでデジタル／アナログ切替。", false },
            { "天文：月・太陽・惑星の現在位置。出現", false },
            { "　期間中の主な流星群（国立天文台）も表示。", false },
            { "　二十四節気と旧暦は天文計算による概算。", false },
            { "　ISSの次回可視通過も表示（星図に経路）。", false },
            { "　右下「天体情報」で季節別チートシート。", false },
            { "天気：気象庁の予報・週間予報・警報注意報。", false },
            { "星図「今の空」：天頂中心、北が上、東が左。", false },
            { "　文字・星座線・飛行機・人工衛星は設定で切替。", false },
            { "星図2ページ目「黄道図」：日の入30分後と", false },
            { "　日の出30分前の空を太陽の方位を中心に描く。", false },
            { "星図3ページ目「太陽系」：惑星の現在位置。", false },
            { "長い対角スワイプ／二本指タップで撮影。", false },
            { "", false },
            { "写真の入れ方", true },
            { "documents/astroframe/photos/ へ", false },
            { "JPEG／PNGを入れる（USB接続でコピー）。", false },
            { "外部へ送信する機能はない。", false },
        },
        {
            { "自動動作と電源", true },
            { "時間帯で自動切替（朝は天気、昼はホーム、", false },
            { "　夜は星図、深夜は時計）。手動後は30分保持。", false },
            { "警報・注意報の新規発表でホームへ戻る。", false },
            { "深夜減光：23〜6時にフロントライトを落とす。", false },
            { "電源モードは常時給電・電池・自動の3つ。", false },
            { "　いずれもスリープを抑止し画面を残す。", false },
            { "　電池では15分ごとに画面を更新する。", false },
            { "超省電力は別設定：15分更新・ライトOFF・", false },
            { "　取得停止。通常起動ではスリープ抑止。", false },
            { "　KUALの「Start KOReader (no framework)」", false },
            { "　で起動した場合のみ本当にスリープし、", false },
            { "　15分ごとに起床して描き直す。", false },
            { "軽量モード：低解像度端末で自動ON（設定で", false },
            { "　変更可）。画面更新は時計5分・他10分ごと", false },
            { "　で、時計も最大5分遅れる。保守処理も", false },
            { "　5分ごと。星図の飛行機・人工衛星は", false },
            { "　取得しない。全面リフレッシュは60分ごと", false },
            { "　（通常は30分ごと）で残像を防ぐ。", false },
            { "データと精度", true },
            { "外部取得は気象庁、軌道要素（CelesTrak）、", false },
            { "　更新確認。飛行機ON時のみadsb.fi／adsbdb。", false },
            { "取得失敗時は前回値と取得時刻を表示する。", false },
            { "天文計算は観望支援用の精度（月約0.3度、", false },
            { "　惑星約0.1度、出没は数分程度）。", false },
            { "星座線は日本式（藤井結び）。", false },
            { "アップデートは設定1ページ目から確認する。", false },
            { "コードはMIT License。出典はNOTICE.md。", false },
        },
    }
    for ci, column in ipairs(columns) do
        local x = margin + (ci - 1) * (col_w + math.floor(64 * L.scale))
        local y = sl.top
        for _, line in ipairs(column) do
            if line[1] ~= "" then
                draw_text(bb, line[1], x, y,
                    math.floor((line[2] and 18 or 15) * L.scale),
                    line[2], line[2] and T.fg or T.sub)
            end
            y = y + math.floor((line[2] and 42 or 34) * L.scale)
        end
    end
    local nav_y = L.content_h - math.floor(64 * L.scale)
    local nav_w = math.floor(360 * L.scale)
    draw_text_fit(bb, "最初のページへ ›",
        L.w - margin - nav_w / 2, nav_y,
        nav_w, math.floor(18 * L.scale), true, T.sub)
end

function Frame:_tap_settings(x, y, L)
    local sl = self:_settings_layout(L)
    if (self._settings_page or 1) == 5 then
        if x > L.w - math.floor(340 * L.scale)
            and y < math.floor(90 * L.scale) then
            self._temp_range =
                (self._temp_range or 86400) == 86400
                and 7 * 86400 or 86400
        else
            self._settings_page = 2
        end
        UIManager:setDirty(self, "full")
        return
    end
    if (self._settings_page or 1) == 4 then
        if x > L.w - math.floor(340 * L.scale)
            and y < math.floor(90 * L.scale) then
            self._battery_range =
                (self._battery_range or 86400) == 86400
                and 7 * 86400 or 86400
        else
            self._settings_page = 1
        end
        UIManager:setDirty(self, "full")
        return
    end
    local br = self._battery_line_rect
    if br and x >= br.x and x < br.x + br.w
        and y >= br.y and y < br.y + br.h then
        self._settings_page = 4
        UIManager:setDirty(self, "full")
        return
    end
    local page = self._settings_page or 1
    local nav_y = page == 3
        and (L.content_h - math.floor(84 * L.scale))
        or (sl.top + #self:_settings_rows(page) * sl.row_h)
    local nav_x0 = page == 3 and (L.w / 2) or sl.margin
    local nav_x1 = page == 3 and (L.w - sl.margin)
        or (sl.margin + sl.row_w)
    if y >= nav_y and x >= nav_x0 and x <= nav_x1 then
        self._settings_page = (self._settings_page or 1) % 3 + 1
        UIManager:setDirty(self, "full")
        return
    end
    local rows = self:_settings_rows(self._settings_page or 1)
    local idx = math.floor((y - sl.top) / sl.row_h) + 1
    if y < sl.top or idx < 1 or idx > #rows
        or x < sl.margin or x > sl.margin + sl.row_w then
        return
    end
    local id = rows[idx].id
    local st = self.settings
    if id == "profile" then
        -- Left half of the row goes to the previous location, right
        -- half to the next, so ten locations stay reachable.
        if x < sl.margin + sl.row_w / 2 then
            st:set("profile_id", Profiles.prev_id(st:get("profile_id")))
        else
            st:set("profile_id", Profiles.next_id(st:get("profile_id")))
        end
    elseif id == "home_content" then
        local cur = st:get("home_content")
        st:set("home_content", cur == "photo" and "star"
            or cur == "star" and "solar" or "photo")
    elseif id == "brightness" then
        -- Left half of the row dims, right half brightens.
        local choices = { 0, 2, 5, 8, 12, 16, 20, 24 }
        local cur = st:get("brightness") or 12
        local idx = 5
        for i, v in ipairs(choices) do
            if v == cur then idx = i break end
        end
        if x < sl.margin + sl.row_w / 2 then
            idx = math.max(1, idx - 1)
        else
            idx = math.min(#choices, idx + 1)
        end
        local nxt = choices[idx]
        st:set("brightness", nxt)
        self._saved_intensity = nxt
        if not st:get("ultra_low_power") then
            pcall(function()
                Device:getPowerDevice():setIntensity(nxt)
            end)
        end
    elseif id == "switchbot_graph" then
        self._settings_page = 5
    elseif id == "switchbot_home" then
        local cfg = self._switchbot_cfg
            or SwitchBot.load_config(DataStorage:getSettingsDir())
        if cfg then
            self._switchbot_cfg = cfg
            local cur = st:get("switchbot_home_id")
            local nxt = cfg.devices[1].id
            for i, dev in ipairs(cfg.devices) do
                if dev.id == cur then
                    nxt = cfg.devices[i % #cfg.devices + 1].id
                    break
                end
            end
            st:set("switchbot_home_id", nxt)
        end
    elseif id == "light_mode" then
        local cur = st:get("light_mode")
        st:set("light_mode", cur == "auto" and "on"
            or cur == "on" and "off" or "auto")
    elseif id == "update" then
        self:_check_update()
    elseif id == "theme" then
        local cur = st:get("theme")
        st:set("theme", cur == "dark" and "light"
            or cur == "light" and "auto" or "dark")
    elseif id == "power_mode" then
        local cur = st:get("power_mode")
        local mode = cur == "mains" and "battery"
            or cur == "battery" and "auto" or "mains"
        st:set("power_mode", mode)
        self:_sync_keep_awake()
        self:_schedule_rtc_wake()
        self:_apply_screensaver()
    elseif id == "rotation" then
        local rot = st:get("rotation") == "clockwise"
            and "counter" or "clockwise"
        st:set("rotation", rot)
        Screen:setRotationMode(rot == "counter"
            and Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE
            or Screen.DEVICE_ROTATED_CLOCKWISE)
    elseif id == "photo_interval" then
        local choices = { 300, 600, 900, 1800 }
        local cur = st:get("photo_interval") or 600
        local nxt = choices[1]
        for i, v in ipairs(choices) do
            if v == cur then
                nxt = choices[i % #choices + 1]
                break
            end
        end
        st:set("photo_interval", nxt)
    else
        st:set(id, not st:get(id))
    end
    if id == "gcal" and st:get("gcal") then
        self:_gcal_tick(true)
    end
    if id == "switchbot" and st:get("switchbot") then
        self._switchbot_at = nil
        self:_switchbot_tick()
    end
    if id == "night_dim" or id == "auto_switch" then
        self:_phase5_tick()
    end
    if id == "ultra_low_power" then
        -- No-framework start: cvm is absent, so real suspend keeps
        -- the dashboard on the e-ink panel and the RTC wakes us
        -- every 15 minutes to redraw. Framework running: sleep
        -- would replace the dashboard with the Kindle lock screen,
        -- so keep the screen up with 15-minute updates instead.
        self:_sync_keep_awake()
        if not st:get("ultra_low_power") then
            self:_restore_frontlight()
        end
        self:_apply_night_dim()
        self:_schedule_rtc_wake()
        self:_apply_screensaver()
    end
    UIManager:setDirty(self, "full")
end

function Frame:_paint_placeholder(bb, L, ph)
    local T = self:_theme()
    bb:paintRect(0, 0, L.w, L.content_h, T.bg)
    local cx = L.w / 2
    local y = math.floor(L.content_h * 0.32)
    local d = draw_text_fit(bb, ph.title, cx, y, L.w - math.floor(120 * L.scale),
        math.floor(44 * L.scale), true)
    y = y + d.h + math.floor(36 * L.scale)
    for line in ph.body:gmatch("[^\n]+") do
        d = draw_text_fit(bb, line, cx, y, L.w - math.floor(120 * L.scale),
            math.floor(22 * L.scale))
        y = y + d.h + math.floor(14 * L.scale)
    end
end

function Frame:_paint_button_bar(bb, L)
    local T = self:_theme()
    local y = L.content_h
    bb:paintRect(0, y, L.w, L.bar_h, T.bg)
    local bw = L.w / #BUTTONS
    for i, button in ipairs(BUTTONS) do
        local bx = math.floor((i - 1) * bw)
        local active = button.id == self.screen_id
        if active then
            bb:paintRect(bx, y, math.ceil(bw), math.floor(5 * L.scale),
                T.fg)
        end
        draw_text_fit(bb, button.label, bx + bw / 2,
            y + math.floor(14 * L.scale), bw - math.floor(12 * L.scale),
            math.floor(20 * L.scale), active,
            active and T.fg or T.sub)
    end
end

function Frame:paintTo(bb, x, y)
    -- An exception here would take down all of KOReader; never let it out.
    local ok, err = pcall(function()
        local L = self:_layout()
        self.dimen.w, self.dimen.h = L.w, L.h
        if self.screen_id == "home" then
            self:_paint_home(bb, L)
        elseif self.screen_id == "calendar" then
            if self._cal_event then
                self:_paint_calendar_event(bb, L)
            elseif self._cal_day then
                self:_paint_calendar_day(bb, L)
            else
                self:_paint_calendar(bb, L)
            end
        elseif self.screen_id == "clock" then
            self:_paint_clock(bb, L)
        elseif self.screen_id == "astro" then
            if self._astro_page == 2 then
                self:_paint_cheatsheet(bb, L)
            else
                self:_paint_astro(bb, L)
            end
        elseif self.screen_id == "weather" then
            self:_paint_weather(bb, L)
        elseif self.screen_id == "starchart" then
            if self._star_page == 2 then
                self:_paint_ecliptic(bb, L)
            elseif self._star_page == 3 then
                self:_paint_solar(bb, L)
            else
                self:_paint_star(bb, L)
            end
        elseif self.screen_id == "settings" then
            self:_paint_settings(bb, L)
        else
            self:_paint_placeholder(bb, L, PLACEHOLDERS[self.screen_id])
        end
        self:_paint_button_bar(bb, L)
    end)
    self.last_paint_error = ok and nil or err
    if not ok then
        logger.err("astroframe: paint failed:", err)
        pcall(function()
            local L = self:_layout()
            local T = self:_theme()
            bb:paintRect(0, 0, L.w, L.h, T.bg)
            draw_text_centered(bb, "astroframe: 描画エラー", L.w / 2,
                math.floor(L.h / 2 - 60 * L.scale), math.floor(44 * L.scale), true, T.fg)
            draw_text_fit(bb, tostring(err), L.w / 2,
                math.floor(L.h / 2), L.w - math.floor(80 * L.scale),
                math.floor(26 * L.scale), false, T.fg)
            draw_text_centered(bb, "電源ボタン長押しではなく、KOReaderを再起動してください",
                L.w / 2, math.floor(L.h / 2 + 60 * L.scale),
                math.floor(26 * L.scale), false, T.fg)
        end)
    end
end

--------------------------------------------------------------------------
-- Plugin
--------------------------------------------------------------------------

local AstroFrame = WidgetContainer:extend{
    name = "astroframe",
    is_doc_only = false,
}

function AstroFrame:init()
    self.settings = Settings:new()
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
    -- Autostart only from the file manager instance, not while reading.
    if self.settings:get("autostart") and self.ui and not self.ui.document then
        UIManager:scheduleIn(1, function()
            self:open_frame()
        end)
    end
end

function AstroFrame:_landscape_mode()
    if self.settings:get("rotation") == "counter" then
        return Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE
    end
    return Screen.DEVICE_ROTATED_CLOCKWISE
end

function AstroFrame:open_frame()
    if self.frame and not self.frame.closed then
        return
    end
    self._orig_rotation = Screen:getRotationMode()
    local mode = self:_landscape_mode()
    if Screen:getRotationMode() ~= mode then
        Screen:setRotationMode(mode)
    end
    local frame = Frame:new{
        settings = self.settings,
        on_close = function()
            if self._orig_rotation ~= nil
                and Screen:getRotationMode() ~= self._orig_rotation then
                Screen:setRotationMode(self._orig_rotation)
            end
            self._orig_rotation = nil
            self.frame = nil
            UIManager:setDirty("all", "full")
        end,
    }
    self.frame = frame
    UIManager:show(frame, "full")
end

function AstroFrame:_info_text()
    local dir = self.settings:get("photo_dir") or Photos.default_dir()
    local count = #Photos.scan(dir)
    return table.concat({
        "Kindle Astro Frame v" .. VERSION,
        "",
        "画面: " .. Screen:getWidth() .. "x" .. Screen:getHeight(),
        "地点: " .. Profiles.get(self.settings:get("profile_id")).label,
        "電源モード: " .. ({ mains = "常時給電", battery = "電池",
            auto = "自動（充電で切替）" })[self.settings:get("power_mode")]
            .. (self.settings:get("ultra_low_power")
                and "＋超省電力" or ""),
        "写真フォルダ: " .. dir,
        "写真: " .. count .. "枚",
        "",
        "出典:",
        "・天気・警報: 気象庁防災情報JSON",
        "・日本式星座線・恒星: Astro_Commons（CC BY 4.0）",
        "・恒星座標の補完: HYG Database v4.1（CC BY-SA 4.0）",
        "・天文計算: Astro_Observing_MCP移植"
            .. "（Meeus低精度式、JPL近似ケプラー要素）",
        "・ISS・人工衛星の軌道要素: CelesTrak",
        "・飛行機（星図レイヤーON時）: adsb.fi / adsbdb.com",
        "精度は観望支援用（月約0.3度、惑星約0.1度、出没は数分程度）。",
    }, "\n")
end

function AstroFrame:addToMainMenu(menu_items)
    local settings = self.settings
    menu_items.astroframe = {
        text = _("星空フォトフレーム"),
        sorting_hint = "more_tools",
        sub_item_table = {
            {
                text = _("開く"),
                callback = function() self:open_frame() end,
            },
            {
                text_func = function()
                    return _("地点: ") .. Profiles.get(settings:get("profile_id")).label
                end,
                callback = function(touchmenu_instance)
                    settings:set("profile_id",
                        Profiles.next_id(settings:get("profile_id")))
                    touchmenu_instance:updateItems()
                end,
                keep_menu_open = true,
            },
            {
                text_func = function()
                    return _("電源モード: ") .. (settings:get("power_mode") == "mains"
                        and _("常時給電") or _("電池"))
                end,
                callback = function(touchmenu_instance)
                    settings:set("power_mode",
                        settings:get("power_mode") == "mains" and "battery" or "mains")
                    touchmenu_instance:updateItems()
                end,
                keep_menu_open = true,
            },
            {
                text_func = function()
                    return _("横置きの向き: ") .. (settings:get("rotation") == "clockwise"
                        and _("時計回り") or _("反時計回り"))
                end,
                callback = function(touchmenu_instance)
                    settings:set("rotation",
                        settings:get("rotation") == "clockwise" and "counter" or "clockwise")
                    touchmenu_instance:updateItems()
                end,
                keep_menu_open = true,
            },
            {
                text_func = function()
                    return string.format(_("写真の送り間隔: %d分"),
                        math.floor((settings:get("photo_interval") or 600) / 60))
                end,
                callback = function(touchmenu_instance)
                    local choices = { 300, 600, 900, 1800 }
                    local cur = settings:get("photo_interval") or 600
                    local nxt = choices[1]
                    for i, v in ipairs(choices) do
                        if v == cur then
                            nxt = choices[i % #choices + 1]
                            break
                        end
                    end
                    settings:set("photo_interval", nxt)
                    touchmenu_instance:updateItems()
                end,
                keep_menu_open = true,
            },
            {
                text = _("KOReader起動時に自動で開く"),
                checked_func = function() return settings:get("autostart") end,
                callback = function()
                    settings:set("autostart", not settings:get("autostart"))
                end,
            },
            {
                text = _("情報"),
                callback = function()
                    UIManager:show(InfoMessage:new{ text = self:_info_text() })
                end,
            },
        },
    }
end

return AstroFrame
