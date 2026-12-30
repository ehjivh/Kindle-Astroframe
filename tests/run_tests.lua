-- Host-side unit tests for the pure logic modules.
-- Run from the repository root:  lua5.1 tests/run_tests.lua
-- (luajit also works; KOReader itself is not required.)

package.path = "astroframe.koplugin/?.lua;" .. package.path

local Logic = require("astroframe_logic")
local Profiles = require("astroframe_profiles")
local Astronomy = require("astroframe_astronomy")
local Weather = require("astroframe_weather")
local Aircraft = require("astroframe_aircraft")
local Satellites = require("astroframe_satellites")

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

-- All Logic functions must exist at load time, before any other call
-- (regression: parse_release was once nested inside cycle_screen and
-- only defined after a swipe, breaking update check on device).
for _, fn in ipairs({ "format_time", "cycle_screen", "auto_screen",
    "compare_versions", "parse_release", "shuffled",
    "holidays_in_month" }) do
    check("Logic." .. fn .. " defined at load",
        type(Logic[fn]) == "function")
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
eq("cycle forward", Logic.cycle_screen("home", 1), "calendar")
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
eq("profile next", Profiles.next_id("work"), "sapporo")
eq("profile prev", Profiles.prev_id("home"), "naha")
eq("profile prev of tokyo", Profiles.prev_id("tokyo"), "sendai")
eq("profile tokyo office", Profiles.get("tokyo").jma_office, "130000")
eq("profile osaka municipality",
    Profiles.get("osaka").municipality_code, "2710000")
check("all profiles have weather codes", (function()
    for _, pr in ipairs(Profiles.list) do
        if not (pr.jma_office and pr.jma_subarea and pr.jma_temp_area
            and pr.municipality_code and pr.area_label
            and pr.weekly_label and pr.lat and pr.lon) then
            return false
        end
    end
    return #Profiles.list == 10
end)())
check("profile home coords are rough",
    Profiles.get("home").lat == 34.17 and Profiles.get("home").lon == 135.21)

-- Astronomy (Phase 2), cross-checked against Astro_Observing_MCP output
-- for 2026-12-15 at 34.17, 135.21 (JST = UTC+9).
local function near(name, got, want, tol)
    check(string.format("%s (got %s, want %s +-%s)", name,
        tostring(got), tostring(want), tostring(tol)),
        got ~= nil and math.abs(got - want) <= tol)
end
local function jd_jst_hhmm(jd)
    local sec = math.floor(Astronomy.jd_to_unix(jd) + 9 * 3600) % 86400
    return string.format("%02d:%02d", math.floor(sec / 3600),
        math.floor(sec % 3600 / 60))
end
-- 2026-12-15 00:00 JST = 2026-12-14 15:00 UTC
-- unix for 2026-12-15 00:00 UTC is 1797292800; JST midnight is 9h earlier
local day_start = Astronomy.jd_from_unix(1797292800 - 9 * 3600)
local sun = Astronomy.sun_events(34.17, 135.21, day_start)
eq("sunrise 2026-12-15", jd_jst_hhmm(sun.sunrise), "06:57")
eq("sunset 2026-12-15", jd_jst_hhmm(sun.sunset), "16:50")
local moon_ev = Astronomy.moon_events(34.17, 135.21, day_start)
eq("moonrise 2026-12-15", jd_jst_hhmm(moon_ev.moonrise), "10:58")
eq("moonset 2026-12-15", jd_jst_hhmm(moon_ev.moonset), "22:20")
local noon_jd = day_start + 0.5
local phase = Astronomy.moon_phase(noon_jd)
near("moon age noon", phase.age_days, 5.84, 0.1)
near("moon illumination noon", phase.illumination, 0.2983, 0.02)
check("moon waxing", phase.is_waxing == true)
for _, key in ipairs(Astronomy.planet_keys()) do
    local pos = Astronomy.planet_position(key, noon_jd)
    check("planet " .. key .. " sane",
        pos.ra >= 0 and pos.ra < 360 and math.abs(pos.dec) <= 90
        and pos.magnitude > -5 and pos.magnitude < 10)
end
eq("azimuth name north", Astronomy.azimuth_name_ja(0), "北")
eq("azimuth name east", Astronomy.azimuth_name_ja(90), "東")
check("twilight order",
    sun.astronomical_dawn < sun.civil_dawn
    and sun.civil_dawn < sun.sunrise
    and sun.sunset < sun.civil_dusk
    and sun.civil_dusk < sun.astronomical_dusk)


-- Weather (Phase 3): fixture shaped like the JMA JSON fetched 2026-12-16.
local forecast_fixture = {
    {
        reportDatetime = "2026-12-16T17:00:00+09:00",
        publishingOffice = "和歌山地方気象台",
        timeSeries = {
            {
                timeDefines = { "2026-12-16T17:00:00+09:00",
                    "2026-12-17T00:00:00+09:00", "2026-12-18T00:00:00+09:00" },
                areas = {
                    { area = { name = "北部", code = "300010" },
                      weatherCodes = { "200", "313", "101" },
                      weathers = { "くもり", "雨　昼過ぎ　から　くもり", "晴れ　時々　くもり" },
                      winds = { "北東の風", "東の風", "北西の風" } },
                    { area = { name = "南部", code = "300020" },
                      weatherCodes = { "200", "200", "200" },
                      weathers = { "くもり", "くもり", "くもり" },
                      winds = { "", "", "" } },
                },
            },
            {
                timeDefines = { "2026-12-16T18:00:00+09:00",
                    "2026-12-17T00:00:00+09:00", "2026-12-17T06:00:00+09:00",
                    "2026-12-17T12:00:00+09:00", "2026-12-17T18:00:00+09:00" },
                areas = {
                    { area = { name = "北部", code = "300010" },
                      pops = { "10", "60", "80", "10", "0" } },
                },
            },
            {
                timeDefines = { "2026-12-17T00:00:00+09:00",
                    "2026-12-17T09:00:00+09:00" },
                areas = {
                    { area = { name = "和歌山", code = "65042" },
                      temps = { "10", "17" } },
                },
            },
        },
    },
    {
        timeSeries = {
            {
                timeDefines = { "2026-12-17T00:00:00+09:00",
                    "2026-12-18T00:00:00+09:00" },
                areas = {
                    { area = { name = "和歌山県", code = "300000" },
                      weatherCodes = { "313", "101" },
                      pops = { "", "10" }, reliabilities = { "", "B" } },
                },
            },
            {
                timeDefines = { "2026-12-17T00:00:00+09:00",
                    "2026-12-18T00:00:00+09:00" },
                areas = {
                    { area = { name = "和歌山", code = "65042" },
                      tempsMin = { "", "10" }, tempsMax = { "", "15" } },
                },
            },
        },
    },
}
local fc = Weather.parse_forecast(forecast_fixture, "300010", "和歌山")
eq("forecast days", #fc.days, 3)
eq("forecast today weather", fc.days[1].weather, "くもり")
eq("forecast tomorrow code", fc.days[2].code, "313")
eq("forecast tomorrow pops", #fc.days[2].pops, 4)
eq("forecast tomorrow pop 06", fc.days[2].pops[2].pop, 80)
eq("forecast tomorrow temp min", fc.days[2].temp_min, 10)
eq("forecast tomorrow temp max", fc.days[2].temp_max, 17)
eq("weekly days", #fc.weekly, 2)
eq("weekly pop empty is nil", fc.weekly[1].pop, nil)
eq("weekly temp max", fc.weekly[2].temp_max, 15)
eq("code label 313", Weather.code_label("313"), "雨後くもり")
eq("code label fallback", Weather.code_label("999"), "999")

local warning_fixture = {
    { reportDatetime = "2026-12-16T10:00:00+09:00",
      warning = { class20Items = {
          { areaCode = "3020200", kinds = {
              { code = "14", status = "発表" },
              { code = "15", status = "発表" } } },
          { areaCode = "3030400", kinds = {
              { code = "03", status = "発表" } } },
      } } },
    { reportDatetime = "2026-12-16T15:00:00+09:00",
      warning = { class20Items = {
          { areaCode = "3020200", kinds = {
              { code = "14", status = "解除" } } },
      } } },
}
local warns = Weather.parse_warnings(warning_fixture, "3020200")
eq("warnings merged count", #warns, 1)
eq("warnings merged name", warns[1].name, "強風注意報")
eq("warnings other municipality",
    Weather.parse_warnings(warning_fixture, "3030400")[1].name, "大雨警報")
eq("warnings none",
    #Weather.parse_warnings(warning_fixture, "3020100"), 0)


-- Calendar holidays (2026 known values).
eq("holiday new year", Logic.holidays_in_month(2026, 1)[1], "元日")
eq("holiday coming of age", Logic.holidays_in_month(2026, 1)[12], "成人の日")
eq("holiday equinox spring", Logic.holidays_in_month(2026, 3)[20], "春分の日")
eq("holiday golden week substitute",
    Logic.holidays_in_month(2026, 5)[6], "振替休日")
eq("holiday citizen 2026-09-22",
    Logic.holidays_in_month(2026, 9)[22], "国民の休日")
eq("holiday equinox autumn", Logic.holidays_in_month(2026, 9)[23], "秋分の日")


-- Auto screen schedule (dusk at 18:20 = ts 66000 for the test).
eq("auto morning weather", Logic.auto_screen(7, 25200, 66000), "weather")
eq("auto daytime home", Logic.auto_screen(12, 43200, 66000), "home")
eq("auto evening home", Logic.auto_screen(17, 63000, 66000), "home")
eq("auto night starchart", Logic.auto_screen(20, 72000, 66000), "starchart")
eq("auto late clock", Logic.auto_screen(23, 82800, 66000), "clock")
eq("auto deep night clock", Logic.auto_screen(3, 10800, 66000), "clock")
eq("auto no dusk starchart", Logic.auto_screen(19, 68400, nil), "starchart")


-- Update check helpers.
eq("version newer", Logic.compare_versions("0.12.0", "0.11.0"), 1)
eq("version older", Logic.compare_versions("v0.9.0", "0.11.0"), -1)
eq("version equal", Logic.compare_versions("0.11.0", "v0.11.0"), 0)
eq("version patch", Logic.compare_versions("0.11.1", "0.11.0"), 1)
local rel = Logic.parse_release(
    '{"tag_name":"v0.12.0","zipball_url":"https://example/zip",'
    .. '"assets":[{"name":"astroframe.koplugin.zip",'
    .. '"browser_download_url":"https://example/asset.zip"}]}')
eq("release tag", rel and rel.tag, "v0.12.0")
eq("release asset url", rel and rel.url, "https://example/asset.zip")
local rel2 = Logic.parse_release(
    '{"tag_name":"v0.12.0","zipball_url":"https://example/zip"}')
eq("release zipball fallback", rel2 and rel2.url, "https://example/zip")
eq("release invalid", Logic.parse_release("{}"), nil)


-- Meteor showers (NAOJ major showers)
eq("meteor geminids Dec 16", #Logic.meteor_showers_active(12, 16), 1)
eq("meteor geminids name", Logic.meteor_showers_active(12, 16)[1].name,
    "ふたご座流星群")
check("meteor geminids near peak Dec 14",
    Logic.meteor_showers_active(12, 14)[1].near_peak)
eq("meteor quadrantids Jan 4", Logic.meteor_showers_active(1, 4)[1].name,
    "しぶんぎ座流星群")
eq("meteor quadrantids Dec 30", #Logic.meteor_showers_active(12, 30), 1)
eq("meteor none Feb 15", #Logic.meteor_showers_active(2, 15), 0)
eq("meteor Oct 9 count", #Logic.meteor_showers_active(10, 9), 3)
eq("meteor perseids Aug 13", Logic.meteor_showers_active(8, 13)[2].name,
    "ペルセウス座流星群")


-- Solar terms and lunisolar calendar
local function jd_noon(y, m, d)
    return Astronomy.jd_from_unix(os.time{
        year = y, month = m, day = d, hour = 12 })
end
eq("solar term Dec 16 2026",
    Astronomy.solar_term(jd_noon(2026, 12, 16)).current, "大雪")
eq("solar term next Dec 16 2026",
    Astronomy.solar_term(jd_noon(2026, 12, 16)).next_name, "冬至")
local lunar = Astronomy.lunisolar(jd_noon(2026, 12, 16))
eq("lunisolar Dec 16 2026 month", lunar.month, 11)
eq("lunisolar Dec 16 2026 day", lunar.day, 8)
lunar = Astronomy.lunisolar(jd_noon(2026, 2, 17))
eq("lunisolar new year 2026", lunar.month * 100 + lunar.day, 101)
lunar = Astronomy.lunisolar(jd_noon(2025, 8, 1))
check("lunisolar leap month 2025", lunar.leap and lunar.month == 6
    and lunar.day == 8)


-- Aircraft layer (adsb.fi parsing / elevation filter / adsbdb cache)
eq("adsb.fi url", Aircraft.build_url(34.144546, 135.406136),
    "https://opendata.adsb.fi/api/v3/lat/34.145/lon/135.406/dist/50")
eq("callsign placeholder", Aircraft.clean_callsign("@@@@@@@@" ), nil)
eq("callsign padded", Aircraft.clean_callsign("@@ANA123 "), "ANA123")
local ac_body = { ac = {
    -- Near overhead at cruise altitude: high elevation, kept.
    { hex = "86a123", flight = "ANA123 ", lat = 34.17, lon = 135.40,
      alt_baro = 35000, track = 90, t = "B738" },
    -- Far away and low: below the 15-degree threshold, dropped.
    { hex = "86b456", flight = "JAL456", lat = 34.90, lon = 135.40,
      alt_baro = 5000, track = 180 },
    -- On the ground: dropped even though alt_geom exists.
    { hex = "86c789", flight = "SKY789", lat = 34.15, lon = 135.41,
      alt_baro = "ground", alt_geom = 300 },
    -- Missing altitude: dropped.
    { hex = "86d000", flight = "ADO000", lat = 34.15, lon = 135.41 },
    -- Missing position: dropped.
    { hex = "86e111", flight = "SFJ111", alt_baro = 20000 },
    -- alt_geom fallback, moderately high: kept, second.
    { hex = "86f222", flight = "@@@@@@@@", lat = 34.30, lon = 135.40,
      alt_geom = 30000, track = 270 },
} }
local acs = Aircraft.parse(ac_body, 34.144546, 135.406136)
eq("aircraft kept count", #acs, 2)
eq("aircraft highest first", acs[1].callsign, "ANA123")
check("aircraft elevation high", acs[1].altitude > 60)
eq("aircraft no callsign kept by hex", acs[2].hex, "86f222")
eq("aircraft label callsign", Aircraft.label(acs[1]), "ANA123")
eq("aircraft label hex fallback", Aircraft.label(acs[2]), "86f222")
eq("aircraft parse empty", #Aircraft.parse({}, 34.14, 135.40), 0)
eq("aircraft parse nil body", #Aircraft.parse(nil, 34.14, 135.40), 0)
-- Max count and ordering with many high aircraft.
local many = { ac = {} }
for i = 1, 8 do
    many.ac[i] = { hex = "aa000" .. i, flight = "TST" .. i,
        lat = 34.144546 + i * 0.01, lon = 135.406136,
        alt_baro = 35000, track = 0 }
end
eq("aircraft max count",
    #Aircraft.parse(many, 34.144546, 135.406136), 5)

-- adsbdb response parsing and label enrichment.
local meta = Aircraft.parse_adsbdb({ response = {
    aircraft = { icao_type = "B738", registration = "JA123A" },
    flightroute = {
        origin = { icao_code = "RJTT", iata_code = "HND" },
        destination = { icao_code = "RJBB", iata_code = "KIX" },
    },
} })
eq("adsbdb type", meta.type, "B738")
eq("adsbdb origin", meta.origin, "RJTT")
acs[1].meta = meta
eq("aircraft label enriched", Aircraft.label(acs[1]),
    "B738 RJTT→RJBB")
eq("adsbdb unknown", Aircraft.parse_adsbdb(
    { response = "unknown aircraft" }), nil)
local meta_partial = Aircraft.parse_adsbdb({ response = {
    aircraft = { icao_type = "A320" } } })
eq("adsbdb partial type", meta_partial.type, "A320")
eq("adsbdb partial no route", meta_partial.origin, nil)
eq("adsbdb url", Aircraft.adsbdb_url("86a123", "ANA123"),
    "https://api.adsbdb.com/v0/aircraft/86a123?callsign=ANA123")

-- adsbdb cache: hit, route expiry, 404 negative cache, round-trip.
local cache = {}
local key = Aircraft.cache_key(acs[1])
eq("adsbdb cache key", key, "86a123|ANA123")
local m, needs = Aircraft.cache_lookup(cache, key, 1000000)
check("adsbdb cache miss needs fetch", m == nil and needs)
Aircraft.cache_store(cache, key, meta, "ok", 1000000)
m, needs = Aircraft.cache_lookup(cache, key, 1000000 + 3600)
check("adsbdb cache hit", m ~= nil and m.origin == "RJTT"
    and not needs)
m, needs = Aircraft.cache_lookup(cache, key,
    1000000 + Aircraft.ROUTE_TTL + 1)
check("adsbdb route expired but type kept",
    m ~= nil and m.type == "B738" and m.origin == nil and needs)
m, needs = Aircraft.cache_lookup(cache, key,
    1000000 + Aircraft.TYPE_TTL + 1)
check("adsbdb type expired", m == nil and needs)
Aircraft.cache_store(cache, "86f222|", nil, "404", 1000000)
m, needs = Aircraft.cache_lookup(cache, "86f222|", 1000000 + 3600)
check("adsbdb 404 negative cached", m == nil and not needs)
m, needs = Aircraft.cache_lookup(cache, "86f222|",
    1000000 + Aircraft.NEGATIVE_TTL + 1)
check("adsbdb 404 expires after 24h", m == nil and needs)
local cache2 = Aircraft.parse_cache(Aircraft.serialize_cache(cache))
m, needs = Aircraft.cache_lookup(cache2, key, 1000000 + 3600)
check("adsbdb cache round-trip", m ~= nil
    and m.destination == "RJBB" and not needs)
eq("adsbdb cache parse garbage",
    next(Aircraft.parse_cache("not a cache")), nil)

-- Bright satellites: TLE group parsing excludes the ISS.
local tle_group = table.concat({
    "ISS (ZARYA)",
    "1 25544U 98067A   26350.50000000  .00016717  00000-0  10270-3 0  9000",
    "2 25544  51.6400 208.9163 0006703  69.9862  25.2906 15.49560532    10",
    "HST",
    "1 20580U 90037B   26350.50000000  .00000874  00000-0  39805-4 0  9001",
    "2 20580  28.4700 100.0000 0003000  40.0000  80.0000 15.09000000    20",
}, "\n")
local sats = Satellites.parse_group(tle_group)
eq("satellite group count (ISS excluded)", #sats, 1)
eq("satellite name", sats[1].name, "HST")
eq("satellite norad", sats[1].norad, 20580)
eq("satellite group empty", #Satellites.parse_group(""), 0)
-- Daytime (Sun up): nothing is drawn.
eq("satellites hidden in daytime",
    #Satellites.visible(sats, 1797292800, 34.14, 135.40, 10,
        { x = 1, y = 0, z = 0 }), 0)

-- Light mode: device detection, DPI estimate, font factor.
eq("estimate_dpi basic 800x600", Logic.estimate_dpi(800, 600), 167)
eq("estimate_dpi basic portrait", Logic.estimate_dpi(600, 800), 167)
eq("estimate_dpi pw3", Logic.estimate_dpi(1448, 1072), 300)
eq("is_low_res basic", Logic.is_low_res(800, 600, "KindleBasic2"), true)
eq("is_low_res pw3", Logic.is_low_res(1448, 1072, "KindlePaperWhite3"), false)
eq("is_low_res basic model name",
    Logic.is_low_res(1448, 1072, "KindleBasic"), true)
eq("is_low_res nil model", Logic.is_low_res(800, 600, nil), true)
eq("light auto basic", Logic.light_mode("auto", 800, 600, nil), true)
eq("light auto pw3", Logic.light_mode("auto", 1448, 1072, nil), false)
eq("light on pw3", Logic.light_mode("on", 1448, 1072, nil), true)
eq("light off basic", Logic.light_mode("off", 800, 600, nil), false)
eq("light unknown setting is auto",
    Logic.light_mode(nil, 800, 600, nil), true)
eq("font_factor pw3 300ppi", Logic.font_factor(300), 1)
eq("font_factor above 300ppi", Logic.font_factor(400), 1)
check("font_factor basic 167ppi",
    math.abs(Logic.font_factor(167) - 300 / 167) < 0.001)
eq("font_factor capped", Logic.font_factor(100), 1.8)
eq("font_factor nil dpi", Logic.font_factor(nil), 1)
eq("font_factor zero dpi", Logic.font_factor(0), 1)
-- Physical text size on the Basic: layout scale x font factor
-- restores the nominal point size (within a few percent).
local basic_scale = math.min(800 / 1448, 600 / 1072)
check("basic physical text size restored",
    math.abs(basic_scale * Logic.font_factor(167) - 1) < 0.02)

-- Light-mode cadence (v0.36.1)
eq("light maintenance due 0", Logic.light_maintenance_due(0), true)
eq("light maintenance due 5", Logic.light_maintenance_due(5), true)
eq("light maintenance not due 3", Logic.light_maintenance_due(3), false)
eq("light redraw clock 5", Logic.light_redraw_due(5, "clock"), true)
eq("light redraw home 5", Logic.light_redraw_due(5, "home"), false)
eq("light redraw home 10", Logic.light_redraw_due(10, "home"), true)
eq("photo interval light floor", Logic.photo_interval(300, true), 900)
eq("photo interval light keeps long", Logic.photo_interval(1800, true), 1800)
eq("photo interval normal", Logic.photo_interval(300, false), 300)
eq("photo interval default", Logic.photo_interval(nil, false), 600)
eq("wifi connected", Logic.wifi_connected(
    "1: lo\n inet 127.0.0.1/8\n2: wlan0\n inet 192.168.0.5/24"), true)
eq("wifi loopback only", Logic.wifi_connected(" inet 127.0.0.1/8"), false)
eq("wifi empty", Logic.wifi_connected(""), false)
eq("transition refresh light", Logic.transition_refresh(true), "ui")
eq("transition refresh normal", Logic.transition_refresh(false), "full")
eq("weather due no cache",
    Logic.weather_refresh_due(nil, true, 1000, 1800), true)
eq("weather due profile mismatch",
    Logic.weather_refresh_due(1000, false, 1001, 1800), true)
eq("weather not due fresh",
    Logic.weather_refresh_due(1000, true, 2000, 1800), false)
eq("weather due stale",
    Logic.weather_refresh_due(1000, true, 2800, 1800), true)
eq("iss due no cache", Logic.iss_refresh_due(nil, true, 1000), true)
eq("iss due profile mismatch",
    Logic.iss_refresh_due(1000, false, 1001), true)
eq("iss not due fresh", Logic.iss_refresh_due(1000, true, 2000), false)
eq("iss due stale", Logic.iss_refresh_due(1000, true, 4600), true)
eq("photo cache use", Logic.photo_cache_action(true, false, false), "use")
eq("photo cache fallback",
    Logic.photo_cache_action(false, true, false), "fallback")
eq("photo cache wait", Logic.photo_cache_action(false, false, true), "wait")
eq("photo cache generate",
    Logic.photo_cache_action(false, false, false), "generate")

-- Horizontal projector must match equatorial_to_horizontal.
do
    local jd = Astronomy.jd_from_unix(1767000000)
    local project = Astronomy.horizontal_projector(jd, 34.17, 135.21)
    for _, star in ipairs({ { 80, 20 }, { 200, -30 }, { 350, 60 } }) do
        local alt, az = project(star[1], star[2])
        local h = Astronomy.equatorial_to_horizontal(
            star[1], star[2], jd, 34.17, 135.21)
        check("projector alt " .. star[1],
            math.abs(alt - h.altitude) < 1e-9)
        check("projector az " .. star[1],
            math.abs(az - h.azimuth) < 1e-9)
    end
end
eq("wifi nil", Logic.wifi_connected(nil), false)

if failures > 0 then
    print(string.format("%d failure(s)", failures))
    os.exit(1)
end
print("all tests passed")

