--[[--
Google Calendar via its private iCal URL (opt-in).

The URL is a secret: it lives only in
koreader/settings/astroframe_gcal.lua on the device
(return { ical_url = "https://calendar.google.com/calendar/ical/..." })
and is never stored in this repository. Fetching happens only while
the setting is ON. The raw ICS is cached on the device so the last
copy stays readable offline.

Recurring events: RRULE with FREQ=DAILY/WEEKLY/MONTHLY/YEARLY,
INTERVAL, COUNT, UNTIL and weekly BYDAY is expanded; EXDATE is
honoured. Whether recurring events are shown is a user setting.
--]]--

local GCal = {}

-- days since 1970-01-01 for a civil date (Howard Hinnant's algorithm)
local function days_from_civil(y, m, d)
    y = m <= 2 and y - 1 or y
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local mp = (m + 9) % 12
    local doy = math.floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

local function civil_from_days(z)
    z = z + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460)
        + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4)
        - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp < 10 and mp + 3 or mp - 9
    return m <= 2 and y + 1 or y, m, d
end

local JST = 9 * 3600

-- Parse an ICS date/time value. Returns epoch seconds (JST based for
-- floating/TZID values; UTC converted), and all_day flag.
local function parse_dt(value)
    local y, mo, d = value:match("^(%d%d%d%d)(%d%d)(%d%d)$")
    if y then
        return days_from_civil(tonumber(y), tonumber(mo), tonumber(d))
            * 86400 - JST, true
    end
    local yy, mm, dd, hh, mi, ss, z =
        value:match("^(%d%d%d%d)(%d%d)(%d%d)T(%d%d)(%d%d)(%d%d)(Z?)$")
    if not yy then return nil end
    local epoch = days_from_civil(tonumber(yy), tonumber(mm),
        tonumber(dd)) * 86400
        + tonumber(hh) * 3600 + tonumber(mi) * 60 + tonumber(ss)
    if z ~= "Z" then epoch = epoch - JST end
    return epoch, false
end

local function unescape(text)
    return (text:gsub("\\n", "\n"):gsub("\\,", ",")
        :gsub("\\;", ";"):gsub("\\\\", "\\"))
end

function GCal.parse(ics)
    -- unfold continuation lines
    ics = ics:gsub("\r\n[ \t]", ""):gsub("\n[ \t]", "")
    local events = {}
    local cur = nil
    for line in (ics .. "\n"):gmatch("(.-)\r?\n") do
        if line == "BEGIN:VEVENT" then
            cur = { exdates = {} }
        elseif line == "END:VEVENT" then
            if cur and cur.start then events[#events + 1] = cur end
            cur = nil
        elseif cur then
            local name, params, value = line:match("^([A-Z-]+)(;[^:]*):(.*)$")
            if not name then
                name, value = line:match("^([A-Z-]+):(.*)$")
                params = ""
            end
            if name == "SUMMARY" then
                cur.title = unescape(value)
            elseif name == "DESCRIPTION" then
                cur.description = unescape(value)
            elseif name == "LOCATION" then
                cur.location = unescape(value)
            elseif name == "DTSTART" then
                cur.start, cur.all_day = parse_dt(value)
            elseif name == "DTEND" then
                cur.finish = parse_dt(value)
            elseif name == "RRULE" then
                cur.rrule = value
            elseif name == "EXDATE" then
                for v in value:gmatch("[^,]+") do
                    local t = parse_dt(v)
                    if t then cur.exdates[t] = true end
                end
            end
        end
    end
    return events
end

local function parse_rrule(text)
    local r = {}
    for k, v in text:gmatch("([A-Z]+)=([^;]+)") do r[k] = v end
    r.INTERVAL = tonumber(r.INTERVAL) or 1
    r.COUNT = tonumber(r.COUNT)
    if r.UNTIL then r.UNTIL = parse_dt(r.UNTIL) end
    return r
end

local WD = { SU = 0, MO = 1, TU = 2, WE = 3, TH = 4, FR = 5, SA = 6 }

-- Occurrence start times of one event within [from, to).
local function occurrences(ev, from, to, show_recurring)
    local out = {}
    if not ev.rrule then
        if ev.start >= from and ev.start < to then out[1] = ev.start end
        return out
    end
    if not show_recurring then return out end
    local r = parse_rrule(ev.rrule)
    local dur = (ev.finish or ev.start) - ev.start
    local count = 0
    local function emit(t)
        count = count + 1
        if r.COUNT and count > r.COUNT then return false end
        if r.UNTIL and t > r.UNTIL then return false end
        if t >= to then return false end
        if t + math.max(dur, 1) > from and not ev.exdates[t] then
            out[#out + 1] = t
        end
        return true
    end
    local start_day = math.floor((ev.start + JST) / 86400)
    local tod = ev.start + JST - start_day * 86400
    if r.FREQ == "DAILY" then
        local day = start_day
        while emit(day * 86400 + tod - JST) do
            day = day + r.INTERVAL
            if day * 86400 - JST >= to then break end
        end
    elseif r.FREQ == "WEEKLY" then
        local days = {}
        if r.BYDAY then
            for wd in r.BYDAY:gmatch("[A-Z][A-Z]") do
                if WD[wd] then days[#days + 1] = WD[wd] end
            end
        end
        if #days == 0 then days = { (start_day + 4) % 7 } end
        table.sort(days)
        -- week containing the start (Sunday based)
        local week = start_day - (start_day + 4) % 7
        local guard = 0
        while guard < 600 do
            guard = guard + 1
            local stop = false
            for _, wd in ipairs(days) do
                local t = (week + wd) * 86400 + tod - JST
                if t >= ev.start then
                    if not emit(t) then stop = true break end
                end
            end
            if stop or week * 86400 - JST >= to then break end
            week = week + 7 * r.INTERVAL
        end
    elseif r.FREQ == "MONTHLY" or r.FREQ == "YEARLY" then
        local y, m, d = civil_from_days(start_day)
        local guard = 0
        while guard < 600 do
            guard = guard + 1
            local t = days_from_civil(y, m, d) * 86400 + tod - JST
            if not emit(t) then break end
            if r.FREQ == "MONTHLY" then
                m = m + r.INTERVAL
                y = y + math.floor((m - 1) / 12)
                m = (m - 1) % 12 + 1
            else
                y = y + r.INTERVAL
            end
        end
    end
    return out
end

-- Events overlapping the JST day containing `epoch`.
-- Returns list of { title, start, finish, all_day } sorted by start.
function GCal.events_on(events, epoch, show_recurring)
    local day = math.floor((epoch + JST) / 86400)
    local from = day * 86400 - JST
    local to = from + 86400
    local out = {}
    for _, ev in ipairs(events) do
        local dur = (ev.finish or ev.start) - ev.start
        for _, t in ipairs(occurrences(ev, from - math.max(dur, 0), to,
                show_recurring)) do
            if t < to and t + math.max(dur, 1) > from then
                out[#out + 1] = {
                    title = ev.title or "（無題）",
                    start = t, finish = t + dur,
                    all_day = ev.all_day or false,
                    calendar = ev.calendar,
                    description = ev.description,
                    location = ev.location,
                }
            end
        end
    end
    table.sort(out, function(a, b) return a.start < b.start end)
    return out
end

-- Set of JST day numbers (epoch/86400 style) that have events in
-- [from_epoch, to_epoch), for month-view dots.
function GCal.days_with_events(events, from_epoch, to_epoch,
        show_recurring)
    local set = {}
    for _, ev in ipairs(events) do
        local dur = (ev.finish or ev.start) - ev.start
        for _, t in ipairs(occurrences(ev, from_epoch, to_epoch,
                show_recurring)) do
            local d0 = math.floor((t + JST) / 86400)
            local d1 = math.floor((t + math.max(dur, 1) - 1 + JST) / 86400)
            for d = d0, d1 do set[d] = true end
        end
    end
    return set
end

function GCal.load_config(settings_dir)
    local path = settings_dir .. "/astroframe_gcal.lua"
    local chunk = loadfile(path)
    if not chunk then return nil, "設定ファイルがありません" end
    local ok, cfg = pcall(chunk)
    if not ok or type(cfg) ~= "table" then
        return nil, "設定ファイルの形式が不正です"
    end
    -- Accept either one ical_url or a calendars list of
    -- { label = "...", ical_url = "..." } entries.
    local calendars = {}
    if type(cfg.calendars) == "table" then
        for _, c in ipairs(cfg.calendars) do
            if type(c) == "table" and c.ical_url then
                calendars[#calendars + 1] = {
                    label = c.label, ical_url = c.ical_url }
            end
        end
    end
    if cfg.ical_url then
        calendars[#calendars + 1] =
            { label = cfg.label, ical_url = cfg.ical_url }
    end
    if #calendars == 0 then
        return nil, "設定ファイルの形式が不正です"
    end
    return { calendars = calendars }
end

GCal.FETCH_INTERVAL = 3600

function GCal.fetch(cal)
    local https = require("ssl.https")
    local ltn12 = require("ltn12")
    local chunks = {}
    local ok, code = https.request{
        url = cal.ical_url,
        sink = ltn12.sink.table(chunks),
        headers = { ["User-Agent"] = "astroframe (Kindle PW3)" },
    }
    if not ok or code ~= 200 then
        return nil, "取得失敗（" .. tostring(code) .. "）"
    end
    return table.concat(chunks)
end

function GCal.cache_path(settings_dir, index)
    return settings_dir .. "/astroframe_gcal"
        .. (index and ("_" .. index) or "") .. ".ics"
end

function GCal.save_cache(settings_dir, ics, index)
    local f = io.open(GCal.cache_path(settings_dir, index), "w")
    if not f then return end
    f:write(ics)
    f:close()
    local t = io.open(settings_dir .. "/astroframe_gcal.time", "w")
    if t then t:write(tostring(os.time())) t:close() end
end

function GCal.load_cache(settings_dir, index)
    local f = io.open(GCal.cache_path(settings_dir, index), "r")
    if not f then return nil end
    local ics = f:read("*a")
    f:close()
    local fetched = nil
    local t = io.open(settings_dir .. "/astroframe_gcal.time", "r")
    if t then fetched = tonumber(t:read("*a")) t:close() end
    return ics, fetched
end

-- All cached calendars merged; each event carries its calendar label.
function GCal.load_all_cached(settings_dir, cfg)
    local events = {}
    local fetched = nil
    local calendars = cfg and cfg.calendars or { {} }
    for i, cal in ipairs(calendars) do
        local ics, at = GCal.load_cache(settings_dir, i)
        if not ics and i == 1 then
            ics, at = GCal.load_cache(settings_dir)
        end
        if at then fetched = at end
        if ics then
            for _, ev in ipairs(GCal.parse(ics)) do
                ev.calendar = cal.label
                events[#events + 1] = ev
            end
        end
    end
    return events, fetched
end

return GCal
