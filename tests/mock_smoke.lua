-- Mock smoke test: loads main.lua with stubbed KOReader modules and
-- exercises open -> paint -> tap -> close. This catches runtime errors
-- in our own code paths; it does not verify real KOReader API details.
-- Run from the repository root:  lua5.1 tests/mock_smoke.lua

package.path = "astroframe.koplugin/?.lua;" .. package.path

local failures = 0
local function check(name, cond)
    if cond then
        print("ok   " .. name)
    else
        failures = failures + 1
        print("FAIL " .. name)
    end
end

-- Record lipc calls instead of executing them on the host.
local executed = {}
os.execute = function(cmd)
    table.insert(executed, cmd)
    return 0
end

local function make_class()
    local class = {}
    class.__index = class
    function class:extend(o)
        o = o or {}
        setmetatable(o, { __index = self })
        o.__index = o
        return o
    end
    function class:new(o)
        o = o or {}
        setmetatable(o, { __index = self })
        if o.init then o:init() end
        return o
    end
    return class
end

local screen = {
    _w = 1072, _h = 1448, _rotation = 0,
    DEVICE_ROTATED_UPRIGHT = 0,
    DEVICE_ROTATED_CLOCKWISE = 1,
    DEVICE_ROTATED_UPSIDE_DOWN = 2,
    DEVICE_ROTATED_COUNTER_CLOCKWISE = 3,
}
function screen:shot(path) self.shot_path = path return true end
function screen:getWidth() return self._w end
function screen:getHeight() return self._h end
function screen:getRotationMode() return self._rotation end
screen._lw, screen._lh = 1448, 1072 -- landscape panel size
function screen:setRotationMode(mode)
    self._rotation = mode
    if mode == 1 or mode == 3 then
        self._w, self._h = self._lw, self._lh
    else
        self._w, self._h = self._lh, self._lw
    end
end

local plugin_share = {}
local ui_manager = { shown = {}, scheduled = {} }
function ui_manager:show(w) table.insert(self.shown, w) end
function ui_manager:close(w) self.closed = w end
function ui_manager:setDirty() end
function ui_manager:scheduleIn(delay, fn)
    table.insert(self.scheduled, { delay = delay, fn = fn })
end
function ui_manager:unschedule() end

local settings_store = {}
package.preload["version"] = function() return { getShortVersion = function() return "v2026.07.1" end } end
package.preload["ffi/blitbuffer"] = function()
    return { COLOR_BLACK = "black", COLOR_WHITE = "white", COLOR_GRAY = "gray", COLOR_LIGHT_GRAY = "lightgray" }
end
package.preload["datastorage"] = function()
    return {
        getSettingsDir = function() return "/tmp/astroframe_settings" end,
        getDataDir = function() return "." end,
        getFullDataDir = function() return "/mnt/us/koreader" end,
    }
end
package.preload["device"] = function()
    return {
        screen = screen,
        isKindle = function() return true end,
        getPowerDevice = function()
            return {
                getCapacity = function() return 87 end,
                isCharging = function() return true end,
                frontlightIntensity = function() return 10 end,
                setIntensity = function(_, v) _G.__fl = v end,
            }
        end,
        wakeup_mgr = {
            addTask = function(_, secs, cb)
                _G.__rtc = { secs = secs, cb = cb }
            end,
            removeTasks = function() _G.__rtc = nil end,
        },
    }
end
package.preload["ui/font"] = function()
    return { getFace = function(_, _, size) return { size = size } end }
end
package.preload["ui/geometry"] = function()
    local Geom = make_class()
    return Geom
end
package.preload["ui/widget/imagewidget"] = function()
    local W = make_class()
    function W:paintTo() self.painted = true end
    function W:free() self.freed = true end
    function W:getOriginalSize() return { w = 1600, h = 1200 } end
    function W:getSize()
        local sf = self.scale_factor or 1
        return { w = math.floor(1600 * sf), h = math.floor(1200 * sf) }
    end
    return W
end
package.preload["ui/widget/confirmbox"] = function()
    return make_class()
end
package.preload["ui/widget/infomessage"] = function()
    return make_class()
end
package.preload["ui/widget/container/inputcontainer"] = function()
    local C = make_class()
    function C:registerTouchZones(zones) self.zones = zones end
    return C
end
package.preload["ui/widget/container/widgetcontainer"] = function()
    return make_class()
end
package.preload["luasettings"] = function()
    return {
        open = function()
            return {
                readSetting = function(_, k) return settings_store[k] end,
                saveSetting = function(_, k, v) settings_store[k] = v end,
                flush = function() end,
            }
        end,
    }
end
package.preload["pluginshare"] = function() return plugin_share end
package.preload["ui/widget/textwidget"] = function()
    local W = make_class()
    function W:getSize()
        -- Rough stand-in: width proportional to byte length and face size.
        return { w = #self.text * self.face.size / 3, h = self.face.size }
    end
    function W:paintTo() end
    function W:free() end
    return W
end
package.preload["ui/uimanager"] = function() return ui_manager end
package.preload["logger"] = function()
    return {
        info = function() end, warn = function() end,
        err = function(...) print("logger.err", ...) end,
        dbg = function() end,
    }
end
package.preload["gettext"] = function()
    return function(s) return s end
end
package.preload["libs/libkoreader-lfs"] = function()
    local files = { "b.jpg", "a.png", "note.txt", "c.jpeg" }
    return {
        dir = function()
            local i = 0
            return function()
                i = i + 1
                return files[i]
            end
        end,
        attributes = function() return { mode = "file" } end,
    }
end

local AstroFrame = dofile("astroframe.koplugin/main.lua")
check("plugin loads", type(AstroFrame) == "table")

local plugin = AstroFrame:new{
    ui = {
        document = nil,
        menu = { registerToMainMenu = function() end },
    },
}
check("plugin init", plugin.settings ~= nil)
check("default profile is home", plugin.settings:get("profile_id") == "home")

plugin:open_frame()
local frame = plugin.frame
check("frame opened", frame ~= nil)
check("rotation set to landscape", screen:getRotationMode() == 1)
check("screen is 1448x1072", screen:getWidth() == 1448 and screen:getHeight() == 1072)
check("keepalive set", plugin_share.keepalive == true)
check("pause_auto_suspend set", plugin_share.pause_auto_suspend == true)
check("lipc preventScreenSaver on",
    executed[#executed] == "lipc-set-prop com.lab126.powerd preventScreenSaver 1")
-- Ultra low power + no framework: sleep suppression must lift
-- through the same sync used at frame open (persisted ultra ON
-- after a restart), and return when the framework is present.
plugin.settings:set("ultra_low_power", true)
frame._framework_running_cache = false
frame:_sync_keep_awake()
check("ultra no-framework lifts keep-awake",
    executed[#executed] == "lipc-set-prop com.lab126.powerd preventScreenSaver 0"
    and plugin_share.keepalive ~= true)
frame._framework_running_cache = true
frame:_sync_keep_awake()
check("ultra with framework keeps awake",
    executed[#executed] == "lipc-set-prop com.lab126.powerd preventScreenSaver 1"
    and plugin_share.keepalive == true)
plugin.settings:set("ultra_low_power", false)
frame._framework_running_cache = nil

check("photos scanned (3 images)", frame.playlist:count() == 3)
check("current photo chosen", frame.current_photo ~= nil)

local bb = { rects = 0 }
function bb:paintRect() self.rects = self.rects + 1 end

for _, id in ipairs({ "home", "calendar", "clock", "astro", "weather", "starchart", "settings" }) do
    frame:show_screen(id)
    frame:paintTo(bb, 0, 0)
    check("paint " .. id, frame.screen_id == id
        and frame.last_paint_error == nil)
end
check("paint drew rects", bb.rects > 0)

-- Tap the settings button (7th of 8), then the location row.
local L = frame:_layout()
frame:show_screen("home")
frame:onTap({ pos = { x = math.floor(1448 * 6.5 / 8), y = L.content_h + 10 } })
check("settings screen opened", frame.screen_id == "settings")
local info = frame:_device_info()
check("device info has astroframe version",
    info[1].label == "astroframe" and info[1].value == "v0.36.2")
check("device info has koreader version",
    info[2].label == "KOReader" and info[2].value == "v2026.07.1")
frame:paintTo(bb, 0, 0)
check("paint settings with device info", frame.last_paint_error == nil)
local sl = frame:_settings_layout(L)
frame:onTap({ pos = { x = 700, y = sl.top + 10 } })
check("profile toggled to work", plugin.settings:get("profile_id") == "work")
-- Power mode row (2nd) toggles keep-awake off and on.
frame:onTap({ pos = { x = 400, y = sl.top + sl.row_h * 3 + 10 } })
check("power mode battery", plugin.settings:get("power_mode") == "battery"
    and plugin_share.keepalive == true)
frame:onTap({ pos = { x = 400, y = sl.top + sl.row_h * 3 + 10 } })
check("power mode auto", plugin.settings:get("power_mode") == "auto")
frame:onTap({ pos = { x = 400, y = sl.top + sl.row_h * 3 + 10 } })
check("power mode mains", plugin.settings:get("power_mode") == "mains"
    and plugin_share.keepalive == true)
-- Settings page 2 holds clock/star toggles; nav row switches pages.
frame:onTap({ pos = { x = 400, y = sl.top + sl.row_h * 12 + 20 } })
check("settings page 2", frame._settings_page == 2)
frame:paintTo(bb, 0, 0)
check("paint settings page 2", frame.last_paint_error == nil)
frame:onTap({ pos = { x = 400, y = sl.top + sl.row_h + 10 } })
check("page2 clock toggle", plugin.settings:get("clock_analog") == true)
frame:onTap({ pos = { x = 400, y = sl.top + sl.row_h + 10 } })
check("page2 clock toggle back",
    plugin.settings:get("clock_analog") == false)
-- Aircraft / satellite layer toggles (rows 5 and 6 of page 2).
check("aircraft layer default off",
    plugin.settings:get("star_aircraft") == false)
check("satellite layer default on",
    plugin.settings:get("star_satellites") == true)
frame:onTap({ pos = { x = 400, y = sl.top + sl.row_h * 4 + 10 } })
check("aircraft layer on",
    plugin.settings:get("star_aircraft") == true)
frame:onTap({ pos = { x = 400, y = sl.top + sl.row_h * 5 + 10 } })
check("satellite layer off",
    plugin.settings:get("star_satellites") == false)
frame:onTap({ pos = { x = 400, y = sl.top + sl.row_h * 5 + 10 } })
check("satellite layer back on",
    plugin.settings:get("star_satellites") == true)
frame:paintTo(bb, 0, 0)
check("paint settings page 2 with layers",
    frame.last_paint_error == nil)
frame:onTap({ pos = { x = 400, y = sl.top + sl.row_h * 12 + 20 } })
check("settings page 3 help", frame._settings_page == 3)
frame:paintTo(bb, 0, 0)
check("paint settings help", frame.last_paint_error == nil)
frame:onTap({ pos = { x = 1200, y = 950 } })
check("settings page 1 again", frame._settings_page == 1)
frame:show_screen("home")

-- Tap content area advances the photo.
local before = frame.current_photo
frame:onTap({ pos = { x = 100, y = 100 } })
check("tap advances photo", frame.current_photo ~= before)

-- Hold toggles photo pause.
frame:onHold({ pos = { x = 100, y = 100 } })
check("hold pauses photo advance", plugin.settings:get("photo_paused") == true)
frame:onHold({ pos = { x = 100, y = 100 } })
check("hold resumes photo advance", plugin.settings:get("photo_paused") == false)

-- Swipe cycles screens.
frame:onSwipe({ direction = "west" })
check("swipe west to calendar", frame.screen_id == "calendar")
frame:onSwipe({ direction = "east" })
check("swipe east back home", frame.screen_id == "home")

-- Star chart toggles: labels and lines flip and persist as false.
frame:show_screen("starchart")
local stl = frame:_star_layout(L)
frame:onTap({ pos = { x = stl.info_x + 20,
    y = stl.toggles[1].y + 10 } })
check("star labels off", plugin.settings:get("star_labels") == false)
frame:paintTo(bb, 0, 0)
check("paint starchart labels off", frame.last_paint_error == nil)
frame:onTap({ pos = { x = stl.info_x + 20,
    y = stl.toggles[2].y + 10 } })
check("star lines off", plugin.settings:get("star_lines") == false)
frame:paintTo(bb, 0, 0)
check("paint starchart lines off", frame.last_paint_error == nil)
frame:onTap({ pos = { x = stl.info_x + 20,
    y = stl.toggles[1].y + 10 } })
frame:onTap({ pos = { x = stl.info_x + 20,
    y = stl.toggles[2].y + 10 } })
check("star toggles back on", plugin.settings:get("star_labels") == true
    and plugin.settings:get("star_lines") == true)
-- Paint the chart with injected aircraft/satellite layer data
-- (no network on the host; fetch paths fail soft via pcall).
frame._aircraft_list = {
    { hex = "86a123", callsign = "ANA123", altitude = 45,
      azimuth = 120, track = 90,
      meta = { type = "B738", origin = "RJTT",
          destination = "RJBB" } },
    { hex = "86f222", altitude = 20, azimuth = 300, track = 270 },
}
frame._aircraft_fetched_at = os.time()
frame._aircraft_stale = true
frame._satellite_entries = {}
frame._satellite_visible = {
    { name = "HST", norad = 20580, altitude = 60, azimuth = 45 },
}
frame._satellite_visible_at = os.time()
frame._satellite_visible_profile =
    plugin.settings:get("profile_id")
frame:paintTo(bb, 0, 0)
check("paint starchart with aircraft/satellite layers",
    frame.last_paint_error == nil)
frame:show_screen("home")

-- Calendar day detail: tap a day cell, paint, tap back.
frame:show_screen("calendar")
local cl = frame:_calendar_layout(L)
local day_x = cl.margin + cl.col_w * 3.5
local day_y = cl.grid_top + cl.row_h * 2.5
frame:onTap({ pos = { x = math.floor(day_x), y = math.floor(day_y) } })
check("calendar day selected", frame._cal_day ~= nil)
frame:paintTo(bb, 0, 0)
check("paint calendar day detail", frame.last_paint_error == nil)
local best = frame:_best_window(frame:_profile(), 2026, 12, 16)
check("best window sane", best.start_ts < best.end_ts
    and best.score > 0)
frame:onTap({ pos = { x = 400, y = 400 } })
check("calendar day detail closed", frame._cal_day == nil)

-- Analog clock toggle by tapping the clock screen.
frame:show_screen("clock")
frame:onTap({ pos = { x = 400, y = 400 } })
check("analog clock on", plugin.settings:get("clock_analog") == true)
frame:paintTo(bb, 0, 0)
check("paint analog clock", frame.last_paint_error == nil)
frame:onTap({ pos = { x = 400, y = 400 } })
check("analog clock off", plugin.settings:get("clock_analog") == false)

-- Light theme paints every screen without error.
plugin.settings:set("theme", "light")
for _, id in ipairs({ "home", "calendar", "clock", "astro", "weather",
    "starchart", "settings" }) do
    frame:show_screen(id)
    frame:paintTo(bb, 0, 0)
    check("paint light " .. id, frame.last_paint_error == nil)
end
plugin.settings:set("theme", "dark")
frame:show_screen("home")

-- Star tab page 2 (ecliptic chart) via swipe and tap navigation.
frame:show_screen("starchart")
check("star page 1", frame._star_page == 1)
frame:onSwipe({ direction = "west" })
check("swipe to ecliptic page", frame._star_page == 2
    and frame.screen_id == "starchart")
frame:paintTo(bb, 0, 0)
check("paint ecliptic page", frame.last_paint_error == nil)
frame:onSwipe({ direction = "west" })
check("swipe to solar page", frame._star_page == 3)
frame:paintTo(bb, 0, 0)
check("paint solar page", frame.last_paint_error == nil)
frame:onSwipe({ direction = "east" })
check("swipe back to ecliptic page", frame._star_page == 2)
frame:onSwipe({ direction = "east" })
check("swipe back to star page", frame._star_page == 1)
frame:onSwipe({ direction = "east" })
check("swipe to previous screen", frame.screen_id == "weather")
frame:show_screen("starchart")
local sl = frame:_star_layout(L)
frame:onTap({ pos = { x = sl.info_x + 10, y = sl.nav_y + 10 } })
check("tap to ecliptic page", frame._star_page == 2)
frame:onTap({ pos = { x = 10, y = 10 } })
check("tap back to star page", frame._star_page == 1)
frame:show_screen("home")

-- Home star mode paints without error.
plugin.settings:set("home_content", "star")
frame:show_screen("home")
frame:paintTo(bb, 0, 0)
check("paint home star mode", frame.last_paint_error == nil)
plugin.settings:set("home_content", "photo")

-- Phase 5: manual hold, warning jump, RTC wake scheduling.
plugin.settings:set("auto_switch", true)
frame:show_screen("astro")
frame:_phase5_tick()
check("manual hold keeps screen", frame.screen_id == "astro")
frame._known_warnings = {}
frame._weather = { warnings = { { code = "03", name = "大雨警報" } } }
frame._weather_profile = frame:_profile().id
frame._weather_loaded_at = os.time()
frame:_phase5_tick()
check("new warning jumps home", frame.screen_id == "home")
frame._weather = nil
frame._known_warnings = nil
plugin.settings:set("power_mode", "battery")
frame:_schedule_rtc_wake()
check("rtc wake scheduled", _G.__rtc ~= nil and _G.__rtc.secs == 1200)
frame:_cancel_rtc_wake()
check("rtc wake cancelled", _G.__rtc == nil)
plugin.settings:set("power_mode", "mains")
frame:show_screen("home")

-- Diagonal swipe and two-finger tap take a screenshot with a path.
frame:onSwipe({ direction = "northeast" })
check("diagonal swipe screenshot",
    screen.shot_path ~= nil
    and screen.shot_path:find("/screenshots/astroframe_") ~= nil)
screen.shot_path = nil
frame:onTwoFingerTap({})
check("two finger tap screenshot", screen.shot_path ~= nil)

-- Light mode on a Kindle Basic class panel (800x600): auto
-- detection, font factor, every screen paints, settings toggle.
check("light auto off on pw3 panel", frame:_light_mode() == false)
screen._lw, screen._lh = 800, 600
screen:setRotationMode(1)
check("screen is 800x600", screen:getWidth() == 800
    and screen:getHeight() == 600)
local bl = frame:_layout()
check("light auto on basic panel", bl.light == true)
check("basic font factor restores text size",
    bl.font_factor > 1.7 and bl.font_factor <= 1.8)
for _, id in ipairs({ "home", "calendar", "clock", "astro",
    "weather", "starchart", "settings" }) do
    frame:show_screen(id)
    frame:paintTo(bb, 0, 0)
    check("paint basic " .. id, frame.last_paint_error == nil)
end
frame:show_screen("settings")
local bsl = frame:_settings_layout(bl)
frame:onTap({ pos = { x = 200,
    y = bsl.top + bsl.row_h * 12 + 10 } })
check("basic settings page 2", frame._settings_page == 2)
frame:paintTo(bb, 0, 0)
check("paint basic settings page 2", frame.last_paint_error == nil)
frame:onTap({ pos = { x = 200,
    y = bsl.top + bsl.row_h * 12 + 10 } })
check("basic settings help", frame._settings_page == 3)
frame:paintTo(bb, 0, 0)
check("paint basic help", frame.last_paint_error == nil)
frame:onTap({ pos = { x = 700, y = 520 } })
check("basic settings page 1", frame._settings_page == 1)
-- Light mode row (10th of page 1) cycles auto -> on -> off.
frame:onTap({ pos = { x = 200, y = bsl.top + bsl.row_h * 9 + 5 } })
check("light mode on", plugin.settings:get("light_mode") == "on")
frame:onTap({ pos = { x = 200, y = bsl.top + bsl.row_h * 9 + 5 } })
check("light mode off", plugin.settings:get("light_mode") == "off"
    and frame:_light_mode() == false)
frame:onTap({ pos = { x = 200, y = bsl.top + bsl.row_h * 9 + 5 } })
check("light mode back to auto",
    plugin.settings:get("light_mode") == "auto"
    and frame:_light_mode() == true)
screen._lw, screen._lh = 1448, 1072
screen:setRotationMode(1)
frame:show_screen("home")
frame:paintTo(bb, 0, 0)
check("paint pw3 again", frame.last_paint_error == nil
    and frame:_layout().font_factor == 1)

-- Tap close button (8th of 8): confirmation dialog first.
frame:onTap({ pos = { x = math.floor(1448 * 7.5 / 8), y = L.content_h + 10 } })
check("close dialog shown", frame.closed ~= true
    and ui_manager.shown[#ui_manager.shown].ok_callback ~= nil)
ui_manager.shown[#ui_manager.shown].ok_callback()
check("frame closed", frame.closed == true)
check("rotation restored", screen:getRotationMode() == 0)
check("keepalive restored", plugin_share.keepalive == nil)
check("pause_auto_suspend restored", plugin_share.pause_auto_suspend == nil)
check("lipc preventScreenSaver off",
    executed[#executed] == "lipc-set-prop com.lab126.powerd preventScreenSaver 0")
check("settings persisted profile", settings_store.profile_id == "work")

-- Menu construction does not error.
local menu_items = {}
plugin:addToMainMenu(menu_items)
check("menu built", menu_items.astroframe ~= nil
    and #menu_items.astroframe.sub_item_table == 7)
check("info text builds", plugin:_info_text():find("出典") ~= nil)

if failures > 0 then
    print(string.format("%d failure(s)", failures))
    os.exit(1)
end
print("all mock smoke tests passed")
