--[[--
Pure logic for astroframe, kept free of KOReader dependencies so it can be
unit-tested on a host Lua interpreter (see tests/run_tests.lua).
--]]--

local Logic = {}

Logic.SCREENS = { "home", "photo", "clock", "astro", "weather", "starchart" }

Logic.SCREEN_LABELS = {
    home = "ホーム",
    photo = "写真",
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
            return Logic.SCREENS[j]
        end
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

return Logic
