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

return Logic.SCREENS[j]
        end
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

return Logic.SCREENS[1]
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

return Logic

