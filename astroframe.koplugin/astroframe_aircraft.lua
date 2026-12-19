-- Aircraft layer for the star chart: adsb.fi open data positions
-- plus adsbdb.com aircraft/route enrichment.
--
-- adsb.fi is queried only while the star chart (or the home star
-- mode) is on screen and the layer is enabled in settings; the
-- caller throttles to one fetch per 120 seconds and never fetches
-- in ultra low power mode. adsbdb enrichment is limited to the
-- aircraft actually drawn (max 5), at most 2 uncached lookups per
-- fetch, with a persistent cache in the settings directory:
-- aircraft type data is kept long-term, routes for 12 hours, and
-- 404 answers are negative-cached for 24 hours. Any failure leaves
-- the callsign-only label in place; nothing is fabricated.

local Aircraft = {}

Aircraft.RADIUS_NM = 50
Aircraft.MIN_ELEVATION = 15 -- degrees
Aircraft.MAX_COUNT = 5
Aircraft.POLL_INTERVAL = 120 -- seconds
Aircraft.ADSBDB_MAX_PER_FETCH = 2
Aircraft.TYPE_TTL = 30 * 86400
Aircraft.ROUTE_TTL = 12 * 3600
Aircraft.NEGATIVE_TTL = 24 * 3600

local EARTH_R_KM = 6371.0
local FT_TO_M = 0.3048

local function trim(s)
    if type(s) ~= "string" then return nil end
    s = s:match("^%s*(.-)%s*$")
    if s == "" then return nil end
    return s
end

-- adsb.fi returns "@@@@@@@@"-style placeholders when a callsign is
-- unknown; strip padding and treat an empty result as no callsign.
function Aircraft.clean_callsign(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("[@%s]", "")
    if s == "" then return nil end
    return s
end

local function round3(v)
    return math.floor(v * 1000 + 0.5) / 1000
end

-- Same endpoint shape as the adsbradar plugin (api/v3). The centre
-- is rounded to 3 decimals (~100 m); exact filtering is local.
function Aircraft.build_url(lat, lon)
    return string.format(
        "https://opendata.adsb.fi/api/v3/lat/%.3f/lon/%.3f/dist/%d",
        round3(lat), round3(lon), Aircraft.RADIUS_NM)
end

-- Approximate elevation/azimuth (degrees) of an aircraft at
-- lat/lon/alt_ft seen from obs_lat/obs_lon, plus ground distance.
-- Spherical earth; the curvature drop over the ground distance is
-- subtracted from the height. Observer altitude is ignored.
function Aircraft.altaz(lat, lon, alt_ft, obs_lat, obs_lon)
    local phi1, phi2 = math.rad(obs_lat), math.rad(lat)
    local dphi = math.rad(lat - obs_lat)
    local dlmb = math.rad(lon - obs_lon)
    local a = math.sin(dphi / 2) ^ 2
        + math.cos(phi1) * math.cos(phi2) * math.sin(dlmb / 2) ^ 2
    local dist_km = 2 * EARTH_R_KM
        * math.atan2(math.sqrt(a), math.sqrt(1 - a))
    local y = math.sin(dlmb) * math.cos(phi2)
    local x = math.cos(phi1) * math.sin(phi2)
        - math.sin(phi1) * math.cos(phi2) * math.cos(dlmb)
    local azimuth = math.deg(math.atan2(y, x)) % 360
    local height_m = alt_ft * FT_TO_M
        - (dist_km * 1000) ^ 2 / (2 * EARTH_R_KM * 1000)
    local elevation
    if dist_km < 0.001 then
        elevation = height_m >= 0 and 90 or -90
    else
        elevation = math.deg(math.atan2(height_m, dist_km * 1000))
    end
    return {
        altitude = elevation, -- elevation above the horizon
        azimuth = azimuth,
        distance_km = dist_km,
    }
end

-- Normalise a decoded adsb.fi response ({ac = {...}}) into the
-- aircraft to draw: airborne, with position and altitude, at or
-- above the elevation threshold, highest elevation first.
function Aircraft.parse(body, obs_lat, obs_lon, opts)
    opts = opts or {}
    local min_elev = opts.min_elevation or Aircraft.MIN_ELEVATION
    local max_count = opts.max_count or Aircraft.MAX_COUNT
    local out = {}
    if type(body) ~= "table" or type(body.ac) ~= "table" then
        return out
    end
    for _, raw in ipairs(body.ac) do
        if type(raw) == "table" and raw.alt_baro ~= "ground" then
            local lat, lon = tonumber(raw.lat), tonumber(raw.lon)
            local alt_ft = tonumber(raw.alt_baro)
                or tonumber(raw.alt_geom)
            if lat and lon and alt_ft then
                local aa = Aircraft.altaz(lat, lon, alt_ft,
                    obs_lat, obs_lon)
                if aa.altitude >= min_elev then
                    out[#out + 1] = {
                        hex = trim(raw.hex),
                        callsign = Aircraft.clean_callsign(raw.flight),
                        registration = trim(raw.r),
                        type_code = trim(raw.t),
                        lat = lat, lon = lon, alt_ft = alt_ft,
                        track = tonumber(raw.track)
                            or tonumber(raw.true_heading)
                            or tonumber(raw.mag_heading),
                        altitude = aa.altitude,
                        azimuth = aa.azimuth,
                        distance_km = aa.distance_km,
                    }
                end
            end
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
-- adsbdb.com enrichment
--------------------------------------------------------------------------

local function url_encode(s)
    return (s:gsub("[^%w%-_%.~]", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

function Aircraft.adsbdb_url(hex, callsign)
    if not hex then return nil end
    local url = "https://api.adsbdb.com/v0/aircraft/"
        .. url_encode(hex)
    if callsign then
        url = url .. "?callsign=" .. url_encode(callsign)
    end
    return url
end

local function airport_code(raw)
    if type(raw) ~= "table" then return nil end
    return trim(raw.icao_code) or trim(raw.iata_code)
end

-- Parse a decoded adsbdb aircraft response. Tolerates the
-- documented shape ({response = {aircraft = {...},
-- flightroute = {origin = {...}, destination = {...}}}}) and
-- partial answers (aircraft only, route only). Returns
-- {type=, origin=, destination=} or nil when nothing usable.
function Aircraft.parse_adsbdb(decoded)
    if type(decoded) ~= "table" then return nil end
    local response = decoded.response
    if type(response) ~= "table" then return nil end
    local meta = {}
    if type(response.aircraft) == "table" then
        meta.type = trim(response.aircraft.icao_type)
            or trim(response.aircraft.type)
        meta.registration = trim(response.aircraft.registration)
    end
    if type(response.flightroute) == "table" then
        meta.origin = airport_code(response.flightroute.origin)
        meta.destination =
            airport_code(response.flightroute.destination)
    end
    if not meta.type and not meta.origin and not meta.destination then
        return nil
    end
    return meta
end

-- Chart label: enriched aircraft show type and route
-- ("B738 RJTT→RJBB"); otherwise the callsign (or hex).
function Aircraft.label(ac)
    local meta = ac.meta
    local route = nil
    if meta and meta.origin and meta.destination then
        route = meta.origin .. "→" .. meta.destination
    end
    local type_code = meta and meta.type or ac.type_code
    if meta and type_code and route then
        return type_code .. " " .. route
    end
    local name = ac.callsign or ac.hex or "?"
    if route then
        return name .. " " .. route
    end
    if meta and type_code then
        return name .. " " .. type_code
    end
    return name
end

--------------------------------------------------------------------------
-- adsbdb cache (persistent, settings directory)
--
-- One line per entry, tab separated:
--   key \t fetched_at \t status \t type \t origin \t destination
-- key is "hex|callsign" (route depends on the callsign), status is
-- "ok" or "404". Empty fields mean unknown.
--------------------------------------------------------------------------

function Aircraft.cache_key(ac)
    if not ac.hex then return nil end
    return ac.hex:lower() .. "|" .. (ac.callsign or "")
end

function Aircraft.parse_cache(text)
    local cache = {}
    if type(text) ~= "string" then return cache end
    for line in text:gmatch("[^\r\n]+") do
        local key, ts, status, type_code, origin, destination =
            line:match("^([^\t]+)\t(%d+)\t([^\t]+)\t([^\t]*)\t([^\t]*)\t([^\t]*)$")
        if key then
            cache[key] = {
                fetched_at = tonumber(ts),
                status = status,
                type = type_code ~= "" and type_code or nil,
                origin = origin ~= "" and origin or nil,
                destination = destination ~= "" and destination or nil,
            }
        end
    end
    return cache
end

function Aircraft.serialize_cache(cache)
    local keys = {}
    for k in pairs(cache) do keys[#keys + 1] = k end
    table.sort(keys)
    local lines = {}
    for _, k in ipairs(keys) do
        local e = cache[k]
        lines[#lines + 1] = table.concat({
            k, tostring(e.fetched_at or 0), e.status or "ok",
            e.type or "", e.origin or "", e.destination or "",
        }, "\t")
    end
    if #lines == 0 then return "" end
    return table.concat(lines, "\n") .. "\n"
end

-- Returns meta (or nil) and whether a fresh lookup is worthwhile.
-- A route older than ROUTE_TTL is dropped from the returned meta
-- and triggers a refresh; type data stays usable for TYPE_TTL.
function Aircraft.cache_lookup(cache, key, now)
    local e = key and cache[key]
    if not e then return nil, true end
    local age = now - (e.fetched_at or 0)
    if e.status == "404" then
        return nil, age >= Aircraft.NEGATIVE_TTL
    end
    if age >= Aircraft.TYPE_TTL then
        return nil, true
    end
    local meta = { type = e.type }
    local route_fresh = age < Aircraft.ROUTE_TTL
    if route_fresh then
        meta.origin = e.origin
        meta.destination = e.destination
    end
    if not meta.type and not meta.origin and not meta.destination then
        meta = nil
    end
    return meta, not route_fresh
end

-- meta nil with status "404" records a negative entry.
function Aircraft.cache_store(cache, key, meta, status, now)
    if not key then return end
    cache[key] = {
        fetched_at = now,
        status = status or "ok",
        type = meta and meta.type or nil,
        origin = meta and meta.origin or nil,
        destination = meta and meta.destination or nil,
    }
end

function Aircraft.cache_path(settings_dir)
    return settings_dir .. "/astroframe_adsbdb.txt"
end

function Aircraft.load_cache(settings_dir)
    local f = io.open(Aircraft.cache_path(settings_dir), "r")
    if not f then return {} end
    local body = f:read("*a")
    f:close()
    return Aircraft.parse_cache(body)
end

function Aircraft.save_cache(settings_dir, cache)
    local f = io.open(Aircraft.cache_path(settings_dir), "w")
    if not f then return false end
    f:write(Aircraft.serialize_cache(cache))
    f:close()
    return true
end

--------------------------------------------------------------------------
-- Network (device only; not exercised by host tests)
--------------------------------------------------------------------------

local function http_get_json(url, version)
    local https = require("ssl.https")
    local ltn12 = require("ltn12")
    local json = require("json")
    if https.TIMEOUT then https.TIMEOUT = 8 end
    local chunks = {}
    local ok, code = https.request{
        url = url,
        sink = ltn12.sink.table(chunks),
        headers = { ["User-Agent"] =
            "astroframe/" .. version .. " (Kindle PW3)" },
    }
    if not ok then return nil, nil end
    if code ~= 200 then return nil, code end
    local ok2, decoded = pcall(json.decode, table.concat(chunks))
    if not ok2 then return nil, code end
    return decoded, code
end

-- Returns the aircraft list to draw, or nil on failure (the caller
-- keeps the previous list and marks it stale).
function Aircraft.fetch(lat, lon, version)
    local ok, decoded = pcall(http_get_json,
        Aircraft.build_url(lat, lon), version)
    if not ok or not decoded then return nil end
    return Aircraft.parse(decoded, lat, lon)
end

-- Returns meta, http_code. meta is nil on any failure; code 404
-- means "unknown aircraft/callsign" and is negative-cached by the
-- caller, other failures are not cached.
function Aircraft.fetch_meta(ac, version)
    local url = Aircraft.adsbdb_url(ac.hex, ac.callsign)
    if not url then return nil, nil end
    local ok, decoded, code = pcall(http_get_json, url, version)
    if not ok then return nil, nil end
    if not decoded then return nil, code end
    return Aircraft.parse_adsbdb(decoded), code
end

return Aircraft
