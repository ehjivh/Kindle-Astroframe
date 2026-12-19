-- Bright satellites for the star chart: the CelesTrak "visual"
-- TLE group, cached for 12 hours in the settings directory and
-- propagated with the same Kepler + J2 approximation as the ISS
-- pass prediction (astroframe_iss.lua; not SGP4). Only satellites
-- that are sunlit, above 10 degrees elevation, and seen against a
-- sky darker than civil twilight (Sun below -6 degrees) are drawn,
-- at most 5, highest first. The ISS (NORAD 25544) is excluded: it
-- already has its own pass path on the chart. Without a cached
-- TLE group nothing is drawn; values are never fabricated.

local ISS = require("astroframe_iss")

local Satellites = {}

Satellites.TLE_URL = "https://celestrak.org/NORAD/elements/gp.php"
    .. "?GROUP=visual&FORMAT=TLE"
Satellites.CACHE_INTERVAL = 43200 -- 12 hours
Satellites.MIN_ELEVATION = 10 -- degrees
Satellites.MAX_COUNT = 5
Satellites.ISS_NORAD = 25544

local function trim(s)
    return (s:match("^%s*(.-)%s*$"))
end

-- Parse a TLE group (name line, line 1, line 2, repeated) into
-- entries {name=, norad=, tle=} usable by astroframe_iss.
function Satellites.parse_group(text)
    local entries = {}
    if type(text) ~= "string" then return entries end
    local name, line1 = nil, nil
    for raw in text:gmatch("[^\r\n]+") do
        local line = raw
        if line:sub(1, 2) == "1 " then
            line1 = line
        elseif line:sub(1, 2) == "2 " then
            if line1 then
                local norad = tonumber(line1:sub(3, 7))
                if norad and norad ~= Satellites.ISS_NORAD then
                    local tle = ISS.parse_tle(line1 .. "\n" .. line)
                    if tle then
                        entries[#entries + 1] = {
                            name = name or ("NORAD " .. norad),
                            norad = norad,
                            tle = tle,
                        }
                    end
                end
            end
            name, line1 = nil, nil
        else
            -- Name line; 3LE format prefixes it with "0 ".
            name = trim(line:gsub("^0 ", ""))
            if name == "" then name = nil end
            line1 = nil
        end
    end
    return entries
end

-- Currently visible satellites. sun_altitude is the observer's Sun
-- altitude in degrees; sun_eci a unit vector toward the Sun in ECI
-- coordinates (same convention as ISS.sunlit).
function Satellites.visible(entries, t, lat, lon,
        sun_altitude, sun_eci, opts)
    opts = opts or {}
    local min_elev = opts.min_elevation or Satellites.MIN_ELEVATION
    local max_count = opts.max_count or Satellites.MAX_COUNT
    local out = {}
    if sun_altitude >= -6 then return out end
    for _, entry in ipairs(entries) do
        local pos = ISS.position(entry.tle, t)
        local aa = ISS.altaz(pos, t, lat, lon)
        if aa.altitude >= min_elev and ISS.sunlit(pos, sun_eci) then
            out[#out + 1] = {
                name = entry.name,
                norad = entry.norad,
                altitude = aa.altitude,
                azimuth = aa.azimuth,
                range = aa.range,
            }
        end
    end
    table.sort(out, function(a, b)
        return a.altitude > b.altitude
    end)
    while #out > max_count do
        out[#out] = nil
    end
    return out
end

--------------------------------------------------------------------------
-- TLE group cache (device only for the fetch; file layout mirrors
-- the ISS TLE cache)
--------------------------------------------------------------------------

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

-- Cached entries only; never touches the network. Used by the
-- paint path.
function Satellites.load_cached(settings_dir)
    local body = read_file(settings_dir .. "/astroframe_satellites.tle")
    if not body then return {} end
    return Satellites.parse_group(body)
end

-- Refresh the cache when stale. Called from the minute tick (not
-- from painting), and never in ultra low power mode. Returns the
-- entries to use (fresh or previously cached).
function Satellites.refresh(settings_dir, version, allow_fetch)
    local tle_path = settings_dir .. "/astroframe_satellites.tle"
    local meta_path = settings_dir .. "/astroframe_satellites.time"
    local body = read_file(tle_path)
    local fetched = tonumber(read_file(meta_path) or "")
    local now = os.time()
    if allow_fetch and (not body or not fetched
            or now - fetched >= Satellites.CACHE_INTERVAL) then
        local ok, fresh = pcall(function()
            local https = require("ssl.https")
            local ltn12 = require("ltn12")
            if https.TIMEOUT then https.TIMEOUT = 8 end
            local chunks = {}
            local ok2, code = https.request{
                url = Satellites.TLE_URL,
                sink = ltn12.sink.table(chunks),
                headers = { ["User-Agent"] =
                    "astroframe/" .. version .. " (Kindle PW3)" },
            }
            if not ok2 or code ~= 200 then return nil end
            return table.concat(chunks)
        end)
        if ok and fresh and #Satellites.parse_group(fresh) > 0 then
            body = fresh
            write_file(tle_path, body)
            write_file(meta_path, tostring(now))
        end
    end
    if not body then return {} end
    return Satellites.parse_group(body)
end

return Satellites
