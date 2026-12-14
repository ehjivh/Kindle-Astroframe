-- Host-side unit tests for the pure logic modules.
-- Run from the repository root:  lua5.1 tests/run_tests.lua
-- (luajit also works; KOReader itself is not required.)

package.path = "astroframe.koplugin/?.lua;" .. package.path

local Logic = require("logic")
local Profiles = require("profiles")

local failures = 0
local function check(name, cond)
    if cond then
        print("ok   " .. name)
    else
        failures = failures + 1
        print("FAIL " .. name)
    end
end

local function eq(name, got, want)
    check(string.format("%s (got %s, want %s)", name, tostring(got), tostring(want)),
        got == want)
end

-- Time / date formatting
eq("format_time", Logic.format_time({ hour = 9, min = 5 }), "09:05")
eq("format_time midnight", Logic.format_time({ hour = 0, min = 0 }), "00:00")
eq("format_date_ja",
    Logic.format_date_ja({ year = 2026, month = 12, day = 15, wday = 3 }),
    "2026年12月15日（火）")

-- Minute tick alignment
local s = Logic.seconds_to_next_minute(0)
check("seconds_to_next_minute at boundary", s > 59 and s <= 60.3)
s = Logic.seconds_to_next_minute(59)
check("seconds_to_next_minute near boundary", s > 0 and s < 2)

-- Button bar hit testing: 8 buttons over 1448 px
eq("button_at first", Logic.button_at(0, 1448, 8), 1)
eq("button_at last", Logic.button_at(1447, 1448, 8), 8)
eq("button_at middle", Logic.button_at(724, 1448, 8), 5)
eq("button_at outside right", Logic.button_at(1448, 1448, 8), nil)
eq("button_at outside left", Logic.button_at(-1, 1448, 8), nil)

-- Screen cycling wraps both ways
eq("cycle forward", Logic.cycle_screen("home", 1), "photo")
eq("cycle wrap forward", Logic.cycle_screen("starchart", 1), "home")
eq("cycle wrap back", Logic.cycle_screen("home", -1), "starchart")
eq("cycle unknown", Logic.cycle_screen("nope", 1), "home")

-- Deterministic rand for playlist tests
local function seeded_rand(seed)
    local state = seed
    return function(n)
        state = (state * 1103515245 + 12345) % 2147483648
        return state % n + 1
    end
end

-- Playlist: empty
local p = Logic.Playlist:new({}, seeded_rand(1))
eq("playlist empty count", p:count(), 0)
eq("playlist empty next", p:next(), nil)

-- Playlist: single photo repeats (only choice)
p = Logic.Playlist:new({ "a.jpg" }, seeded_rand(1))
eq("playlist single 1", p:next(), "a.jpg")
eq("playlist single 2", p:next(), "a.jpg")

-- Playlist: full cycle visits every photo exactly once, and the boundary
-- between cycles never repeats the same photo twice in a row.
local items = { "a", "b", "c", "d", "e" }
for seed = 1, 50 do
    p = Logic.Playlist:new(items, seeded_rand(seed))
    local seen = {}
    local prev = nil
    for i = 1, 25 do
        local cur = p:next()
        check("playlist no immediate repeat seed=" .. seed .. " i=" .. i, cur ~= prev)
        prev = cur
        if i <= 5 then
            check("playlist cycle unique seed=" .. seed, not seen[cur])
            seen[cur] = true
        end
    end
end

-- Profiles
eq("profile home label", Profiles.get("home").label, "海南市")
eq("profile work municipality", Profiles.get("work").municipality, "紀美野町")
eq("profile unknown falls back", Profiles.get("nope").id, "home")
eq("profile next", Profiles.next_id("home"), "work")
eq("profile next wraps", Profiles.next_id("work"), "home")
check("profile home coords are rough",
    Profiles.get("home").lat == 34.17 and Profiles.get("home").lon == 135.21)

if failures > 0 then
    print(string.format("%d failure(s)", failures))
    os.exit(1)
end
print("all tests passed")
