--[[--
Pure logic for astroframe, kept free of KOReader dependencies so it can be
unit-tested on a host Lua interpreter (see tests/run_tests.lua).
--]]--

local Logic = {}

Logic.SCREENS = { "home", "calendar", "clock", "astro", "weather", "starchart" }

Logic.SCREEN_LABELS = {
    home = "ホーム",
    calendar = "カレンダー",
    clock = "時計",
    astro = "天文",
    weather = "天気",
    starchart = "星図",
}

-- os.date("*t").wday is 1 for Sunday.
Logic.WEEKDAYS_JA = { "日", "月", "火", "水", "木", "金", "土" }

function Logic.format_time(t)
    return string.format("%02d:%02d", t.hour, t.min)
end

function Logic.format_date_ja(t)
    return string.format("%d年%d月%d日（%s）", t.year, t.month, t.day,
        Logic.WEEKDAYS_JA[t.wday] or "?")
end

-- Seconds until the next minute boundary, with a small epsilon so the
-- timer fires just after the minute flips. Result is in (0, 60].
function Logic.seconds_to_next_minute(epoch)
    local s = epoch % 60
    return 60 - s + 0.2
end

-- Index of the button under x in a bar of `count` equal buttons spanning
-- [0, width). Returns nil when x is outside.
function Logic.button_at(x, width, count)
    if x < 0 or x >= width or count < 1 then
        return nil
    end
    return math.floor(x / width * count) + 1
end

-- Next screen id in the cycle, dir = 1 (forward) or -1 (back).
function Logic.cycle_screen(current, dir)
    local n = #Logic.SCREENS
    for i, id in ipairs(Logic.SCREENS) do
        if id == current then
            local j = (i - 1 + dir) % n + 1
            -- Light-mode cadence (v0.36.1): the minute tick itself is the
-- load on a Basic (shell forks for ip/lipc every minute), so in
-- light mode maintenance runs every 5 minutes and redraws every
-- 5 minutes on the clock screen, 10 elsewhere. Ultra-low-power
-- keeps its established every-minute maintenance; callers gate
-- on that. Pure helpers for unit tests.
function Logic.light_maintenance_due(minute)
    return minute % 5 == 0
end

function Logic.light_redraw_due(minute, screen_id)
    if screen_id == "clock" then
        return minute % 5 == 0
    end
    return minute % 10 == 0
end

-- Effective photo advance interval: at least 15 minutes in
-- light mode (each advance decodes/scales a photo and flashes).
function Logic.photo_interval(setting, light)
    local interval = setting or 600
    if light and interval < 900 then return 900 end
    return interval
end

return Logic.SCREENS[j]
        end
    end
    -- Light-mode cadence (v0.36.1): the minute tick itself is the
-- load on a Basic (shell forks for ip/lipc every minute), so in
-- light mode maintenance runs every 5 minutes and redraws every
-- 5 minutes on the clock screen, 10 elsewhere. Ultra-low-power
-- keeps its established every-minute maintenance; callers gate
-- on that. Pure helpers for unit tests.
function Logic.light_maintenance_due(minute)
    return minute % 5 == 0
end

function Logic.light_redraw_due(minute, screen_id)
    if screen_id == "clock" then
        return minute % 5 == 0
    end
    return minute % 10 == 0
end

-- Effective photo advance interval: at least 15 minutes in
-- light mode (each advance decodes/scales a photo and flashes).
function Logic.photo_interval(setting, light)
    local interval = setting or 600
    if light and interval < 900 then return 900 end
    return interval
end

return Logic.SCREENS[1]
end

-- Compare dotted version strings ("0.11.0", "v0.12.0").
-- Returns 1 if a > b, -1 if a < b, 0 if equal.
function Logic.compare_versions(a, b)
    local function parts(v)
        local out = {}
        for n in tostring(v):gsub("^v", ""):gmatch("%d+") do
            out[#out + 1] = tonumber(n)
        end
        return out
    end
    local pa, pb = parts(a), parts(b)
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then
            return x > y and 1 or -1
        end
    end
    return 0
end

-- Extract tag and download URL from a GitHub releases/latest JSON
-- body without a JSON parser. Prefers an asset named
-- astroframe.koplugin.zip, falls back to the source zipball.
function Logic.parse_release(json)
    if type(json) ~= "string" then
        return nil
    end
    local tag = json:match('"tag_name"%s*:%s*"([^"]+)"')
    if not tag then
        return nil
    end
    local url
    for name, u in json:gmatch(
        '"name"%s*:%s*"([^"]+)"[^}]-"browser_download_url"%s*:%s*"([^"]+)"') do
        if name == "astroframe.koplugin.zip" then
            url = u
            break
        end
    end
    if not url then
        url = json:match('"zipball_url"%s*:%s*"([^"]+)"')
    end
    if not url then
        return nil
    end
    return { tag = tag, url = url }
end

-- Fisher-Yates shuffle of a copy of `list`. `rand(n)` must return an
-- integer in [1, n]; defaults to math.random.
function Logic.shuffled(list, rand)
    rand = rand or math.random
    local out = {}
    for i, v in ipairs(list) do
        out[i] = v
    end
    for i = #out, 2, -1 do
        local j = rand(i)
        out[i], out[j] = out[j], out[i]
    end
    return out
end

-- Japanese national holidays (computed; equinox days use the standard
-- approximation valid 1980-2099). Returns a map day -> name for a month,
-- including substitute holidays (振替休日) and citizen's holidays (国民の休日).
local function nth_monday(year, month, n)
    local wday = os.date("*t", os.time{
        year = year, month = month, day = 1, hour = 12 }).wday
    local first_monday = 1 + (9 - wday) % 7
    return first_monday + (n - 1) * 7
end

local function equinox_day(year, spring)
    local base = spring and 20.8431 or 23.2488
    return math.floor(base + 0.242194 * (year - 1980)
        - math.floor((year - 1980) / 4))
end

function Logic.holidays_in_month(year, month)
    local fixed = {
        [1] = { [1] = "元日" },
        [2] = { [11] = "建国記念の日", [23] = "天皇誕生日" },
        [4] = { [29] = "昭和の日" },
        [5] = { [3] = "憲法記念日", [4] = "みどりの日", [5] = "こどもの日" },
        [8] = { [11] = "山の日" },
        [11] = { [3] = "文化の日", [23] = "勤労感謝の日" },
    }
    local out = {}
    for day, name in pairs(fixed[month] or {}) do
        out[day] = name
    end
    if month == 1 then out[nth_monday(year, 1, 2)] = "成人の日" end
    if month == 7 then out[nth_monday(year, 7, 3)] = "海の日" end
    if month == 9 then out[nth_monday(year, 9, 3)] = "敬老の日" end
    if month == 10 then out[nth_monday(year, 10, 2)] = "スポーツの日" end
    if month == 3 then out[equinox_day(year, true)] = "春分の日" end
    if month == 9 then out[equinox_day(year, false)] = "秋分の日" end
    -- Substitute holidays: a holiday on Sunday moves to the next
    -- non-holiday weekday.
    local days_in_month = os.date("*t", os.time{
        year = year, month = month + 1, day = 0, hour = 12 }).day
    local substitutes = {}
    for day in pairs(out) do
        local wday = os.date("*t", os.time{
            year = year, month = month, day = day, hour = 12 }).wday
        if wday == 1 then
            local d = day + 1
            while d <= days_in_month and out[d] do d = d + 1 end
            if d <= days_in_month then substitutes[d] = "振替休日" end
        end
    end
    for day, name in pairs(substitutes) do
        if not out[day] then out[day] = name end
    end
    -- Citizen's holidays: a weekday sandwiched between two holidays.
    for day = 2, days_in_month - 1 do
        if not out[day] and out[day - 1] and out[day + 1] then
            local wday = os.date("*t", os.time{
                year = year, month = month, day = day, hour = 12 }).wday
            if wday ~= 1 then out[day] = "国民の休日" end
        end
    end
    return out
end

-- Photo playlist: shuffled order, never repeats the previous photo when
-- the list is reshuffled at the end of a cycle.
local Playlist = {}
Playlist.__index = Playlist
Logic.Playlist = Playlist

function Playlist:new(list, rand)
    local o = {
        rand = rand or math.random,
        items = list or {},
        order = {},
        pos = 0,
        current = nil,
    }
    setmetatable(o, self)
    o:_reshuffle()
    return o
end

function Playlist:_reshuffle()
    self.order = Logic.shuffled(self.items, self.rand)
    -- Avoid showing the same photo twice in a row across the boundary.
    if #self.order > 1 and self.current ~= nil and self.order[1] == self.current then
        self.order[1], self.order[2] = self.order[2], self.order[1]
    end
    self.pos = 0
end

function Playlist:set_items(list)
    self.items = list or {}
    self.current = nil
    self:_reshuffle()
end

function Playlist:count()
    return #self.items
end

-- Advance and return the next photo path, or nil when there are none.
function Playlist:next()
    if #self.items == 0 then
        self.current = nil
        return nil
    end
    self.pos = self.pos + 1
    if self.pos > #self.order then
        self:_reshuffle()
        self.pos = 1
    end
    self.current = self.order[self.pos]
    return self.current
end

function Playlist:peek()
    return self.current
end

-- Default screen by time of day (SPEC 4.7). dusk_ts is today's
-- astronomical dusk as a Unix timestamp, or nil if unknown.
--   06-09 weather, 09-17 home, 17-dusk home, dusk-23 starchart,
--   23-06 clock.
function Logic.auto_screen(hour, now_ts, dusk_ts)
    if hour >= 6 and hour < 9 then
        return "weather"
    elseif hour >= 9 and hour < 17 then
        return "home"
    elseif hour >= 17 and hour < 23 then
        if dusk_ts and now_ts < dusk_ts then
            return "home"
        end
        return "starchart"
    end
    return "clock"
end



-- Major meteor showers (National Astronomical Observatory of Japan,
-- "主な流星群" table, data from IMO): name, activity period,
-- peak date, ZHR at peak, expected hourly rate near Japan at peak.
Logic.METEOR_SHOWERS = {
    { name = "しぶんぎ座流星群", from = { 12, 28 }, to = { 1, 12 },
      peak = { 1, 4 }, zhr = 80, hourly = 30 },
    { name = "4月こと座流星群", from = { 4, 14 }, to = { 4, 30 },
      peak = { 4, 22 }, zhr = 18, hourly = 10 },
    { name = "みずがめ座η流星群", from = { 4, 19 }, to = { 5, 28 },
      peak = { 5, 6 }, zhr = 50, hourly = 5 },
    { name = "みずがめ座δ南流星群", from = { 7, 12 }, to = { 8, 23 },
      peak = { 7, 31 }, zhr = 25, hourly = 5 },
    { name = "ペルセウス座流星群", from = { 7, 17 }, to = { 8, 24 },
      peak = { 8, 13 }, zhr = 100, hourly = 40 },
    { name = "10月りゅう座流星群", from = { 10, 6 }, to = { 10, 10 },
      peak = { 10, 9 }, zhr = 5, hourly = 2 },
    { name = "オリオン座流星群", from = { 10, 2 }, to = { 11, 7 },
      peak = { 10, 21 }, zhr = 20, hourly = 10 },
    { name = "おうし座南流星群", from = { 9, 20 }, to = { 11, 20 },
      peak = { 11, 5 }, zhr = 7, hourly = 3 },
    { name = "おうし座北流星群", from = { 10, 20 }, to = { 12, 10 },
      peak = { 11, 12 }, zhr = 5, hourly = 2 },
    { name = "しし座流星群", from = { 11, 6 }, to = { 11, 30 },
      peak = { 11, 18 }, zhr = 10, hourly = 4 },
    { name = "ふたご座流星群", from = { 12, 4 }, to = { 12, 20 },
      peak = { 12, 14 }, zhr = 150, hourly = 60 },
}

local function day_number(month, day)
    local cum = { 0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334 }
    return cum[month] + day
end

-- Showers whose activity period includes the date, each with
-- near_peak true within two days of the peak date.
function Logic.meteor_showers_active(month, day)
    local today = day_number(month, day)
    local active = {}
    for _, shower in ipairs(Logic.METEOR_SHOWERS) do
        local from = day_number(shower.from[1], shower.from[2])
        local to = day_number(shower.to[1], shower.to[2])
        local inside
        if from <= to then
            inside = today >= from and today <= to
        else
            inside = today >= from or today <= to
        end
        if inside then
            local peak = day_number(shower.peak[1], shower.peak[2])
            local diff = math.abs(today - peak)
            diff = math.min(diff, 365 - diff)
            active[#active + 1] = {
                name = shower.name, from = shower.from, to = shower.to,
                peak = shower.peak, zhr = shower.zhr,
                hourly = shower.hourly, near_peak = diff <= 2,
            }
        end
    end
    return active
end


-- Observing cheat sheet by season. Distances are approximate values
-- in light-years, checked 2026-12-16 against published catalogues;
-- several (Deneb, Betelgeuse, Garnet Star, galaxy distances) carry
-- large uncertainties and are shown as ranges or rounded values.
Logic.CHEATSHEET = {
    spring = { label = "春", items = {
        { "レグルス", "恒星", "約79", "しし座α・4重星系" },
        { "アルギエバ", "二重星", "約130", "しし座γ・金と橙" },
        { "デネボラ", "恒星", "約36", "しし座β" },
        { "スピカ", "連星", "約250", "おとめ座α" },
        { "イザール", "二重星", "約210", "うしかい座ε・プルケリマ" },
        { "アークトゥルス", "恒星", "約37", "うしかい座α・橙色巨星" },
        { "イオタ", "二重星", "約330", "かに座ι・金と青" },
        { "ミザール・アルコル", "多重星", "約83／81", "おおぐま座ζ・視力検査の星" },
        { "北極星", "多重星", "約430", "こぐま座α・変光星" },
        { "M44 プレセペ", "散開星団", "約580", "かに座・約1,000個、年齢約6億年" },
        { "M67", "散開星団", "約2,700", "かに座・約500個、年齢約40億年" },
        { "M3", "球状星団", "約3.4万", "りょうけん座・約50万個" },
        { "M51 子持ち銀河", "渦巻銀河", "約2,300万", "りょうけん座・伴銀河と相互作用" },
        { "M81・M82", "銀河", "約1,200万", "おおぐま座・渦巻と不規則" },
        { "M104 ソンブレロ", "渦巻銀河", "約2,900万", "おとめ座・暗黒帯" },
    } },
    summer = { label = "夏", items = {
        { "M7 トレミー星団", "散開星団", "約980", "さそり座・約80個" },
        { "M13", "球状星団", "約2.2万", "ヘルクレス座・数十万個" },
        { "M57 リング星雲", "惑星状星雲", "約2,300", "こと座・直径約1.3光年" },
        { "ベガ", "恒星", "約25", "こと座α・夏の大三角" },
        { "デネブ", "恒星", "約2,600", "はくちょう座α・白色超巨星、距離は不確か" },
        { "アルビレオ", "二重星", "約420", "はくちょう座β・金と青" },
        { "アルタイル", "恒星", "約17", "わし座α・高速自転" },
        { "アンタレス", "連星", "約550", "さそり座α・赤色超巨星" },
    } },
    autumn = { label = "秋", items = {
        { "フォーマルハウト", "恒星", "約25", "みなみのうお座α" },
        { "M2", "球状星団", "約3.8万", "みずがめ座" },
        { "M15", "球状星団", "約3.4万", "ペガスス座" },
        { "M34", "散開星団", "約1,500", "ペルセウス座・約100個" },
        { "二重星団", "散開星団×2", "約7,500", "ペルセウス座・hとχ" },
        { "ガーネットスター", "恒星", "約3,000〜5,300", "ケフェウス座μ・赤色超巨星、距離は不確か" },
        { "NGC 288", "球状星団", "約2.9万", "ちょうこくしつ座" },
        { "アルマク", "多重星", "約350", "アンドロメダ座γ・金と青" },
        { "M33 さんかく座銀河", "渦巻銀河", "約273万", "局所銀河群" },
    } },
    winter = { label = "冬", items = {
        { "リゲル", "多重星", "約860", "オリオン座β・青色超巨星" },
        { "ベテルギウス", "恒星", "約550", "オリオン座α・赤色超巨星、距離は不確か" },
        { "アルデバラン", "恒星", "約65", "おうし座α・橙色巨星" },
        { "カペラ", "連星", "約43", "ぎょしゃ座α" },
        { "ポルックス", "恒星", "約34", "ふたご座β・惑星あり" },
        { "カストル", "6重星系", "約51", "ふたご座α" },
        { "プロキオン", "連星", "約11", "こいぬ座α" },
        { "シリウス", "連星", "約8.6", "おおいぬ座α・白色矮星を伴う" },
        { "M35", "散開星団", "約2,800", "ふたご座・約200個" },
        { "M36", "散開星団", "約4,100", "ぎょしゃ座・約60個" },
        { "M37", "散開星団", "約4,500", "ぎょしゃ座・明るい星約150個" },
        { "M38", "散開星団", "約4,200", "ぎょしゃ座・約100個" },
        { "M45 すばる", "散開星団", "約440", "おうし座・約1,000個" },
        { "NGC 7789", "散開星団", "約7,600", "カシオペヤ座・約1,000個" },
        { "M42 オリオン大星雲", "散光星雲", "約1,340", "星形成領域" },
        { "M79", "球状星団", "約4.1万", "うさぎ座" },
    } },
}

function Logic.season_for_month(month)
    if month >= 3 and month <= 5 then return "spring" end
    if month >= 6 and month <= 8 then return "summer" end
    if month >= 9 and month <= 11 then return "autumn" end
    return "winter"
end

-- Low-resolution / low-DPI devices (e.g. Kindle Basic 7th gen,
-- 800x600 at 167 ppi) need a light mode: the layout is scaled by
-- pixel ratio from the 1448x1072 reference panel, but font sizes
-- are points that KOReader converts through the panel DPI, so text
-- shrinks twice. These helpers are pure so they can be unit-tested.

-- Estimate panel DPI from the long edge when the device does not
-- report it. 800x600-class panels are 167 ppi; the PW3 reference
-- panel (1448x1072) is 300 ppi.
function Logic.estimate_dpi(width, height)
    local long = math.max(width or 0, height or 0)
    if long <= 1000 then return 167 end
    if long <= 1200 then return 212 end
    return 300
end

-- Is this a low-resolution device that should default to light
-- mode? Resolution is the primary signal; a "Basic" model name
-- (Kindle Basic line) also counts even if dimensions are odd.
function Logic.is_low_res(width, height, model)
    if math.max(width or 0, height or 0) < 1000 then
        return true
    end
    if type(model) == "string"
        and model:lower():find("basic", 1, true) then
        return true
    end
    return false
end

-- Resolve the light-mode setting ("auto" / "on" / "off") against
-- the device. Unknown values behave as "auto".
function Logic.light_mode(setting, width, height, model)
    if setting == "on" then return true end
    if setting == "off" then return false end
    -- Light-mode cadence (v0.36.1): the minute tick itself is the
-- load on a Basic (shell forks for ip/lipc every minute), so in
-- light mode maintenance runs every 5 minutes and redraws every
-- 5 minutes on the clock screen, 10 elsewhere. Ultra-low-power
-- keeps its established every-minute maintenance; callers gate
-- on that. Pure helpers for unit tests.
function Logic.light_maintenance_due(minute)
    return minute % 5 == 0
end

function Logic.light_redraw_due(minute, screen_id)
    if screen_id == "clock" then
        return minute % 5 == 0
    end
    return minute % 10 == 0
end

-- Effective photo advance interval: at least 15 minutes in
-- light mode (each advance decodes/scales a photo and flashes).
function Logic.photo_interval(setting, light)
    local interval = setting or 600
    if light and interval < 900 then return 900 end
    return interval
end

return Logic.is_low_res(width, height, model)
end

-- Multiplier applied to font point sizes on top of the layout
-- pixel scale. Callers pass size * layout_scale; multiplying by
-- 300/dpi restores the physical text size of the 300 ppi
-- reference panel (800x600/167ppi: 0.55 * 300/167 = 0.99 of the
-- nominal point size). Capped at 1.8 so dense screens (settings
-- rows, tables) cannot overflow on very low DPI panels, and
-- floored at 1 so 300 ppi and above render exactly as before.
function Logic.font_factor(dpi)
    if not dpi or dpi <= 0 then return 1 end
    local factor = 300 / dpi
    if factor < 1 then return 1 end
    if factor > 1.8 then return 1.8 end
    return factor
end

-- Light-mode cadence (v0.36.1): the minute tick itself is the
-- load on a Basic (shell forks for ip/lipc every minute), so in
-- light mode maintenance runs every 5 minutes and redraws every
-- 5 minutes on the clock screen, 10 elsewhere. Ultra-low-power
-- keeps its established every-minute maintenance; callers gate
-- on that. Pure helpers for unit tests.
function Logic.light_maintenance_due(minute)
    return minute % 5 == 0
end

function Logic.light_redraw_due(minute, screen_id)
    if screen_id == "clock" then
        return minute % 5 == 0
    end
    return minute % 10 == 0
end

-- Effective photo advance interval: at least 15 minutes in
-- light mode (each advance decodes/scales a photo and flashes).
function Logic.photo_interval(setting, light)
    local interval = setting or 600
    if light and interval < 900 then return 900 end
    return interval
end


-- Screen-transition refresh type: a flashing "full" refresh is
-- the slowest part of a screen switch on a Basic, so light mode
-- transitions use the partial "ui" refresh (the periodic
-- burn-in full refresh still runs). Other devices keep "full".
function Logic.transition_refresh(light)
    return light and "ui" or "full"
end

-- Is the cached weather due for a refresh? Painting never
-- fetches: when this is true the caller schedules the load
-- after the paint and redraws with the result. A profile
-- mismatch (location changed in settings) is always due.
function Logic.weather_refresh_due(loaded_at, profile_match,
        now, interval)
    if not profile_match or not loaded_at then return true end
    return now - loaded_at >= interval
end

-- What to do about the light-mode photo cache at paint time:
-- "use" an existing cache file, "wait" while generation is
-- already scheduled, "generate" it after the paint (the paint
-- shows a placeholder meanwhile), or "fallback" to decoding
-- the original when generation failed before.
function Logic.photo_cache_action(exists, failed, pending)
    if exists then return "use" end
    if failed then return "fallback" end
    if pending then return "wait" end
    return "generate"
end

-- Is the cached ISS pass prediction due for recomputation?
-- The 36-hour scan (and possible TLE fetch) never runs while
-- painting; callers schedule it after the paint.
function Logic.iss_refresh_due(computed_at, profile_match, now)
    if not profile_match or not computed_at then return true end
    return now - computed_at >= 3600
end

-- True when `ip -4 addr show` output has a non-loopback IPv4
-- address (the first inet line is usually lo/127.0.0.1).
function Logic.wifi_connected(ip_output)
    for addr in (ip_output or ""):gmatch(
        "inet (%d+%.%d+%.%d+%.%d+)") do
        if addr ~= "127.0.0.1" then return true end
    end
    return false
end

return Logic
