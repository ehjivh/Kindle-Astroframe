-- ISS pass prediction from a cached TLE (CelesTrak), propagated with
-- Kepler + J2 secular rates. This is an approximation (not SGP4):
-- pass times are typically within a minute or two for a fresh TLE,
-- degrading as the TLE ages. Values are never fabricated: without a
-- TLE, no prediction is shown.

local ISS = {}

local MU = 398600.8 -- km^3/s^2
local RE = 6378.137 -- km
local J2 = 1.08262668e-3

function ISS.parse_tle(text)
    if not text then return nil end
    local line1, line2
    for line in text:gmatch("[^\r\n]+") do
        if line:sub(1, 2) == "1 " then line1 = line end
        if line:sub(1, 2) == "2 " then line2 = line end
    end
    if not line1 or not line2 then return nil end
    local epoch_year = tonumber(line1:sub(19, 20))
    local epoch_day = tonumber(line1:sub(21, 32))
    local incl = tonumber(line2:sub(9, 16))
    local raan = tonumber(line2:sub(18, 25))
    local ecc = tonumber("0." .. line2:sub(27, 33))
    local argp = tonumber(line2:sub(35, 42))
    local ma = tonumber(line2:sub(44, 51))
    local mm = tonumber(line2:sub(53, 63)) -- rev/day
    if not (epoch_year and epoch_day and incl and raan and ecc
        and argp and ma and mm) then
        return nil
    end
    local year = epoch_year < 57 and 2000 + epoch_year
        or 1900 + epoch_year
    -- Epoch as unix time (UTC): Jan 1 00:00 + (day - 1) days.
    local epoch = os.time({ year = year, month = 1, day = 1,
        hour = 0, min = 0, sec = 0, isdst = false })
    -- os.time uses local time; correct to UTC via the offset.
    local offset = os.difftime(epoch,
        os.time(os.date("!*t", epoch)))
    epoch = epoch + offset + (epoch_day - 1) * 86400
    local n = mm * 2 * math.pi / 86400 -- rad/s
    local a = (MU / (n * n)) ^ (1 / 3)
    return {
        epoch = epoch, incl = math.rad(incl), raan = math.rad(raan),
        ecc = ecc, argp = math.rad(argp), ma = math.rad(ma),
        n = n, a = a,
    }
end

-- ECI position (km) at unix time t.
function ISS.position(tle, t)
    local dt = t - tle.epoch
    local a, e, i = tle.a, tle.ecc, tle.incl
    local p = a * (1 - e * e)
    local factor = -1.5 * J2 * (RE / p) ^ 2 * tle.n
    local raan = tle.raan + factor * math.cos(i) * dt
    local argp = tle.argp
        + factor * (2.5 * math.sin(i) ^ 2 - 2) * dt
    local ma = tle.ma + tle.n * dt
        + factor * math.sqrt(1 - e * e)
            * (1.5 * math.sin(i) ^ 2 - 1) * dt
    -- Kepler equation
    local ea = ma
    for _ = 1, 8 do
        ea = ea - (ea - e * math.sin(ea) - ma)
            / (1 - e * math.cos(ea))
    end
    local nu = math.atan2(math.sqrt(1 - e * e) * math.sin(ea),
        math.cos(ea) - e)
    local r = a * (1 - e * math.cos(ea))
    local u = argp + nu
    local cw, sw = math.cos(raan), math.sin(raan)
    local ci, si = math.cos(i), math.sin(i)
    local cu, su = math.cos(u), math.sin(u)
    return {
        x = r * (cw * cu - sw * su * ci),
        y = r * (sw * cu + cw * su * ci),
        z = r * su * si,
        r = r,
    }
end

local function gmst(t)
    local jd = t / 86400 + 2440587.5
    local d = jd - 2451545.0
    local g = 280.46061837 + 360.98564736629 * d
    return math.rad(g % 360)
end

-- Observer alt/az (degrees) for ECI position at time t.
function ISS.altaz(pos, t, lat_deg, lon_deg)
    local g = gmst(t)
    local lat, lon = math.rad(lat_deg), math.rad(lon_deg)
    local theta = g + lon
    local ox = RE * math.cos(lat) * math.cos(theta)
    local oy = RE * math.cos(lat) * math.sin(theta)
    local oz = RE * math.sin(lat)
    local dx, dy, dz = pos.x - ox, pos.y - oy, pos.z - oz
    local range = math.sqrt(dx * dx + dy * dy + dz * dz)
    local south = math.sin(lat) * math.cos(theta) * dx
        + math.sin(lat) * math.sin(theta) * dy
        - math.cos(lat) * dz
    local east = -math.sin(theta) * dx + math.cos(theta) * dy
    local up = math.cos(lat) * math.cos(theta) * dx
        + math.cos(lat) * math.sin(theta) * dy
        + math.sin(lat) * dz
    return {
        altitude = math.deg(math.asin(up / range)),
        azimuth = math.deg(math.atan2(east, -south)) % 360,
        range = range,
    }
end

-- Sunlit check with a cylindrical shadow model. sun_eci is a unit
-- vector toward the Sun in ECI coordinates.
function ISS.sunlit(pos, sun_eci)
    local dot = pos.x * sun_eci.x + pos.y * sun_eci.y
        + pos.z * sun_eci.z
    if dot > 0 then return true end
    local perp2 = pos.r * pos.r - dot * dot
    return perp2 > RE * RE
end

return ISS
