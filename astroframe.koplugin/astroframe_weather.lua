--[[--
Weather from the Japan Meteorological Agency (Phase 3).

The device fetches JMA bosai JSON directly:
  forecast: https://www.jma.go.jp/bosai/forecast/data/forecast/300000.json
  warning:  https://www.jma.go.jp/bosai/warning/data/r8/300000.json
Raw responses are cached on the device with their fetch time; when a
fetch fails the cached copy is shown together with its age. Values are
never invented: missing fields stay missing.

Municipality codes (class20s) confirmed against the JMA area master
(https://www.jma.go.jp/bosai/common/const/area.json) on 2026-12-16:
Kainan City 3020200, Kimino Town 3030400.
--]]--

local Weather = {}

function Weather.forecast_url(office)
    return "https://www.jma.go.jp/bosai/forecast/data/forecast/"
        .. office .. ".json"
end

function Weather.warning_url(office)
    return "https://www.jma.go.jp/bosai/warning/data/r8/"
        .. office .. ".json"
end
Weather.FORECAST_INTERVAL = 3600 -- seconds
Weather.WARNING_INTERVAL = 1800

local WARNING_NAMES = {
    ["02"] = "暴風雪警報", ["03"] = "大雨警報", ["04"] = "洪水警報",
    ["05"] = "暴風警報", ["06"] = "大雪警報", ["07"] = "波浪警報",
    ["08"] = "高潮警報",
    ["10"] = "大雨注意報", ["12"] = "大雪注意報", ["13"] = "風雪注意報",
    ["14"] = "雷注意報", ["15"] = "強風注意報", ["16"] = "波浪注意報",
    ["17"] = "融雪注意報", ["18"] = "洪水注意報", ["19"] = "高潮注意報",
    ["20"] = "濃霧注意報", ["21"] = "乾燥注意報", ["22"] = "なだれ注意報",
    ["23"] = "低温注意報", ["24"] = "霜注意報", ["25"] = "着氷注意報",
    ["26"] = "着雪注意報",
    ["32"] = "暴風特別警報", ["33"] = "大雨特別警報",
    ["34"] = "高潮特別警報", ["35"] = "波浪特別警報",
    ["36"] = "暴風雪特別警報", ["37"] = "大雪特別警報",
}

local CODE_LABELS = {
    ["100"] = "晴れ", ["101"] = "晴れ時々くもり", ["102"] = "晴れ一時雨",
    ["103"] = "晴れ時々雨", ["104"] = "晴れ一時雪", ["105"] = "晴れ時々雪",
    ["110"] = "晴れ後時々くもり", ["111"] = "晴れ後くもり",
    ["112"] = "晴れ後一時雨", ["113"] = "晴れ後時々雨", ["114"] = "晴れ後雨",
    ["200"] = "くもり", ["201"] = "くもり時々晴れ", ["202"] = "くもり一時雨",
    ["203"] = "くもり時々雨", ["204"] = "くもり一時雪",
    ["205"] = "くもり時々雪", ["210"] = "くもり後時々晴れ",
    ["211"] = "くもり後晴れ", ["212"] = "くもり後一時雨",
    ["213"] = "くもり後時々雨", ["214"] = "くもり後雨",
    ["300"] = "雨", ["301"] = "雨時々晴れ", ["302"] = "雨時々止む",
    ["303"] = "雨時々雪", ["308"] = "雨で暴風を伴う",
    ["311"] = "雨後晴れ", ["313"] = "雨後くもり", ["314"] = "雨後時々雪",
    ["400"] = "雪", ["401"] = "雪時々晴れ", ["402"] = "雪時々止む",
    ["403"] = "雪時々雨", ["411"] = "雪後晴れ", ["413"] = "雪後くもり",
}

function Weather.code_label(code)
    if not code or code == "" then return "" end
    if CODE_LABELS[code] then return CODE_LABELS[code] end
    local first = code:sub(1, 1)
    if first == "1" then return "晴れ"
    elseif first == "2" then return "くもり"
    elseif first == "3" then return "雨"
    elseif first == "4" then return "雪" end
    return code
end

local function date_of(iso)
    if not iso then return nil end
    return iso:sub(1, 10)
end

local function find_area(areas, code, name)
    for _, area in ipairs(areas or {}) do
        if code and area.area and area.area.code == code then
            return area
        end
        if name and area.area and area.area.name == name then
            return area
        end
    end
    return nil
end

-- Parse the forecast JSON (already decoded) for one subarea.
function Weather.parse_forecast(data, subarea_code, temp_area_name)
    if type(data) ~= "table" or type(data[1]) ~= "table" then
        return nil
    end
    local out = {
        report = data[1].reportDatetime,
        office = data[1].publishingOffice,
        days = {},
        weekly = {},
    }
    local ts = data[1].timeSeries or {}
    -- timeSeries[1]: weather text per day
    local weather_ts = ts[1]
    if weather_ts then
        local area = find_area(weather_ts.areas, subarea_code)
        if area then
            for i, iso in ipairs(weather_ts.timeDefines or {}) do
                out.days[#out.days + 1] = {
                    date = date_of(iso),
                    code = area.weatherCodes and area.weatherCodes[i],
                    weather = area.weathers and area.weathers[i],
                    wind = area.winds and area.winds[i],
                    pops = {},
                }
            end
        end
    end
    -- timeSeries[2]: precipitation probability in 6h blocks
    local pop_ts = ts[2]
    if pop_ts then
        local area = find_area(pop_ts.areas, subarea_code)
        if area and area.pops then
            for i, iso in ipairs(pop_ts.timeDefines or {}) do
                local date = date_of(iso)
                local hour = tonumber(iso:sub(12, 13)) or 0
                for _, day in ipairs(out.days) do
                    if day.date == date and area.pops[i] ~= "" then
                        day.pops[#day.pops + 1] = {
                            hour = hour,
                            pop = tonumber(area.pops[i]),
                        }
                    end
                end
            end
        end
    end
    -- timeSeries[3]: temperatures (morning low / daytime high points)
    local temp_ts = ts[3]
    if temp_ts then
        local area = find_area(temp_ts.areas, nil, temp_area_name)
        if area and area.temps then
            for i, iso in ipairs(temp_ts.timeDefines or {}) do
                local date = date_of(iso)
                local hour = tonumber(iso:sub(12, 13)) or 0
                for _, day in ipairs(out.days) do
                    if day.date == date and area.temps[i] ~= "" then
                        if hour < 9 then
                            day.temp_min = tonumber(area.temps[i])
                        else
                            day.temp_max = tonumber(area.temps[i])
                        end
                    end
                end
            end
        end
    end
    -- Weekly forecast
    local weekly = data[2]
    if type(weekly) == "table" and weekly.timeSeries then
        local wts = weekly.timeSeries[1]
        local tts = weekly.timeSeries[2]
        local warea = wts and wts.areas and wts.areas[1]
        local tarea = tts and find_area(tts.areas, nil, temp_area_name)
        if wts and warea then
            for i, iso in ipairs(wts.timeDefines or {}) do
                out.weekly[#out.weekly + 1] = {
                    date = date_of(iso),
                    code = warea.weatherCodes and warea.weatherCodes[i],
                    pop = warea.pops and tonumber(warea.pops[i]),
                    reliability = warea.reliabilities
                        and warea.reliabilities[i],
                    temp_min = tarea and tarea.tempsMin
                        and tonumber(tarea.tempsMin[i]),
                    temp_max = tarea and tarea.tempsMax
                        and tonumber(tarea.tempsMax[i]),
                }
            end
        end
    end
    return out
end

-- Active warnings/advisories for one municipality, merging the
-- telegram list in report order (latest status per kind wins).
function Weather.parse_warnings(data, municipality_code)
    local active = {}
    if type(data) ~= "table" then
        return {}
    end
    local items = {}
    for _, item in ipairs(data) do
        items[#items + 1] = item
    end
    table.sort(items, function(a, b)
        return (a.reportDatetime or "") < (b.reportDatetime or "")
    end)
    for _, item in ipairs(items) do
        local warning = item.warning or {}
        for _, area_item in ipairs(warning.class20Items or {}) do
            if area_item.areaCode == municipality_code then
                for _, kind in ipairs(area_item.kinds or {}) do
                    if kind.status == "発表警報・注意報はなし" then
                        active = {}
                    elseif kind.code then
                        if kind.status == "解除" then
                            active[kind.code] = nil
                        else
                            active[kind.code] = true
                        end
                    end
                end
            end
        end
    end
    local out = {}
    for code in pairs(active) do
        out[#out + 1] = {
            code = code,
            name = WARNING_NAMES[code] or ("警報・注意報" .. code),
        }
    end
    table.sort(out, function(a, b) return a.code < b.code end)
    return out
end

--------------------------------------------------------------------------
-- Fetch + cache (device only; not exercised by host tests)
--------------------------------------------------------------------------

local function http_get(url)
    local https = require("ssl.https")
    local ltn12 = require("ltn12")
    local chunks = {}
    local ok, code = https.request{
        url = url,
        sink = ltn12.sink.table(chunks),
        headers = { ["User-Agent"] = "astroframe/0.3.0 (Kindle PW3)" },
    }
    if not ok or code ~= 200 then
        return nil, tostring(code)
    end
    return table.concat(chunks)
end

local function read_file(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local body = f:read("*a")
    f:close()
    return body
end

local function write_file(path, body)
    local f = io.open(path, "w")
    if not f then return false end
    f:write(body)
    f:close()
    return true
end

-- cache_dir: directory that survives (KOReader settings dir).
-- Returns { forecast=..., warnings=..., fetched_at=..., stale=bool }
-- or nil when nothing has ever been fetched.
function Weather.load(cache_dir, profile, force)
    local json = require("json")
    local now = os.time()
    local result = { stale = false }
    local office = profile.jma_office or "300000"
    local specs = {
        { key = "forecast", url = Weather.forecast_url(office),
          interval = Weather.FORECAST_INTERVAL },
        { key = "warning", url = Weather.warning_url(office),
          interval = Weather.WARNING_INTERVAL },
    }
    for _, spec in ipairs(specs) do
        local body_path = cache_dir .. "/astroframe_" .. spec.key
            .. "_" .. office .. ".json"
        local meta_path = cache_dir .. "/astroframe_" .. spec.key
            .. "_" .. office .. ".time"
        local fetched_at = tonumber(read_file(meta_path) or "")
        local body = read_file(body_path)
        if force or not body or not fetched_at
            or now - fetched_at >= spec.interval then
            local fresh = http_get(spec.url)
            if fresh then
                body = fresh
                fetched_at = now
                write_file(body_path, body)
                write_file(meta_path, tostring(now))
            else
                result.stale = true
            end
        end
        if body then
            local ok, decoded = pcall(json.decode, body)
            if ok then
                result[spec.key .. "_raw"] = decoded
                result[spec.key .. "_fetched_at"] = fetched_at
            end
        end
    end
    if result.forecast_raw then
        result.forecast = Weather.parse_forecast(
            result.forecast_raw, profile.jma_subarea, profile.jma_temp_area)
    end
    if result.warning_raw then
        result.warnings = Weather.parse_warnings(
            result.warning_raw, profile.municipality_code)
    end
    if not result.forecast and not result.warnings then
        return nil
    end
    return result
end

return Weather
