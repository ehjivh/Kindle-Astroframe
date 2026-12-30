--[[--
Astronomy calculation core (Phase 2).

Ported from ehjivh/Astro_Observing_MCP src/Astronomy.php, which is
itself based on Meeus "Astronomical Algorithms" low-precision formulae
and JPL approximate Keplerian elements (Standish 1992, Table 1+2).
Angles are in degrees; times are Julian dates (JD, UTC based).

Accuracy (observing-support grade): Sun ~0.01 deg, Moon ~0.3 deg,
planets arcminutes. No Delta-T, nutation, refraction or lunar
parallax corrections; rise/set times are good to a few minutes.
--]]--

local Astronomy = {}

Astronomy.SYNODIC_MONTH = 29.530588853
Astronomy.NEW_MOON_JD = 2451550.1 -- 2000-01-06 18:14 UTC

local function norm360(x)
    local r = math.fmod(x, 360.0)
    if r < 0 then r = r + 360.0 end
    return r
end

local function norm180(x)
    local r = norm360(x)
    if r > 180.0 then r = r - 360.0 end
    return r
end

local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end

local function sinD(deg) return math.sin(math.rad(deg)) end
local function cosD(deg) return math.cos(math.rad(deg)) end

Astronomy.norm360 = norm360
Astronomy.norm180 = norm180

function Astronomy.jd_from_unix(ts)
    return ts / 86400.0 + 2440587.5
end

function Astronomy.jd_to_unix(jd)
    return (jd - 2440587.5) * 86400.0
end

local function julian_centuries(jd)
    return (jd - 2451545.0) / 36525.0
end

function Astronomy.gmst(jd)
    local t = julian_centuries(jd)
    local theta = 280.46061837
        + 360.98564736629 * (jd - 2451545.0)
        + 0.000387933 * t * t
        - (t * t * t) / 38710000.0
    return norm360(theta)
end

function Astronomy.lst(jd, lon)
    return norm360(Astronomy.gmst(jd) + lon)
end

local function mean_obliquity(jd)
    local t = julian_centuries(jd)
    return 23.0 + (26.0 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60.0) / 60.0
end

local function ecliptic_to_equatorial(lambda, beta, jd)
    local eps = mean_obliquity(jd)
    local ra = math.deg(atan2(
        sinD(lambda) * cosD(eps) - math.tan(math.rad(beta)) * sinD(eps),
        cosD(lambda)))
    local dec = math.deg(math.asin(
        sinD(beta) * cosD(eps) + cosD(beta) * sinD(eps) * sinD(lambda)))
    return norm360(ra), dec
end

-- Point on the ecliptic (beta = 0) at ecliptic longitude lambda.
function Astronomy.ecliptic_point(lambda, jd)
    local ra, dec = ecliptic_to_equatorial(norm360(lambda), 0.0, jd)
    return { ra = ra, dec = dec }
end

function Astronomy.sun_position(jd)
    local n = jd - 2451545.0
    local l = norm360(280.460 + 0.9856474 * n)
    local g = norm360(357.528 + 0.9856003 * n)
    local lambda = norm360(l + 1.915 * sinD(g) + 0.020 * sinD(2 * g))
    local r = 1.00014 - 0.01671 * cosD(g) - 0.00014 * cosD(2 * g)
    local ra, dec = ecliptic_to_equatorial(lambda, 0.0, jd)
    return { ra = ra, dec = dec, ecl_lon = lambda, distance_au = r }
end

function Astronomy.moon_position(jd)
    local t = julian_centuries(jd)
    local lp = norm360(218.3165 + 481267.8813 * t)
    local d  = norm360(297.8502 + 445267.1115 * t)
    local m  = norm360(357.5291 + 35999.0503 * t)
    local mp = norm360(134.9634 + 477198.8676 * t)
    local f  = norm360(93.2721 + 483202.0175 * t)

    local lambda = lp
        + 6.289 * sinD(mp)
        + 1.274 * sinD(2 * d - mp)
        + 0.658 * sinD(2 * d)
        + 0.214 * sinD(2 * mp)
        - 0.186 * sinD(m)
        - 0.114 * sinD(2 * f)
    local beta = 5.128 * sinD(f)
        + 0.281 * sinD(mp + f)
        + 0.278 * sinD(mp - f)
        + 0.173 * sinD(2 * d - f)
    local dist = 385001.0
        - 20905.0 * cosD(mp)
        - 3699.0 * cosD(2 * d - mp)
        - 2956.0 * cosD(2 * d)
        - 570.0 * cosD(2 * mp)

    local ra, dec = ecliptic_to_equatorial(norm360(lambda), beta, jd)
    return {
        ra = ra, dec = dec,
        ecl_lon = norm360(lambda), ecl_lat = beta,
        distance_km = dist,
    }
end

function Astronomy.moon_phase(jd)
    local age = math.fmod(jd - Astronomy.NEW_MOON_JD, Astronomy.SYNODIC_MONTH)
    if age < 0 then age = age + Astronomy.SYNODIC_MONTH end
    local sun = Astronomy.sun_position(jd)
    local moon = Astronomy.moon_position(jd)
    local elong = norm180(moon.ecl_lon - sun.ecl_lon)
    local phase_angle = math.deg(atan2(
        sun.distance_au * sinD(math.abs(elong)),
        moon.distance_km / 149597870.7 - sun.distance_au * cosD(elong)))
    local illum = (1.0 + math.cos(math.rad(phase_angle))) / 2.0

    local names = { "新月", "三日月", "上弦", "上弦過ぎの月",
                    "満月", "満月過ぎの月", "下弦", "有明月" }
    local idx = math.floor(math.fmod(age / Astronomy.SYNODIC_MONTH * 8.0 + 0.5, 8.0)) + 1

    return {
        age_days = age,
        illumination = illum,
        phase_angle_deg = phase_angle,
        elongation_deg = elong,
        phase_name_ja = names[idx],
        is_waxing = elong >= 0,
    }
end

local PLANET_ELEMENTS = {
    mercury = { ja = "水星", a = 0.38709927, e = 0.20563593, I = 7.00497902, L = 252.25032350, lp = 77.45779628, om = 48.33076593,
        da = 0.00000037, de = 0.00001906, dI = -0.00594749, dL = 149472.67411175, dlp = 0.16047689, dom = -0.12534081 },
    venus = { ja = "金星", a = 0.72333566, e = 0.00677672, I = 3.39467605, L = 181.97909950, lp = 131.60246718, om = 76.67984255,
        da = 0.00000390, de = -0.00004107, dI = -0.00078890, dL = 58517.81538729, dlp = 0.00268329, dom = -0.27769418 },
    earth = { ja = "地球", a = 1.00000261, e = 0.01671123, I = -0.00001531, L = 100.46457166, lp = 102.93768193, om = 0.0,
        da = 0.00000562, de = -0.00004392, dI = -0.01294668, dL = 35999.37244981, dlp = 0.32327364, dom = 0.0 },
    mars = { ja = "火星", a = 1.52371034, e = 0.09339410, I = 1.84969142, L = -4.55343205, lp = -23.94362959, om = 49.55953891,
        da = 0.00001847, de = 0.00007882, dI = -0.00813131, dL = 19140.30268499, dlp = 0.44441088, dom = -0.29257343 },
    jupiter = { ja = "木星", a = 5.20288700, e = 0.04838624, I = 1.30439695, L = 34.39644051, lp = 14.72847983, om = 100.47390909,
        da = -0.00011607, de = -0.00013253, dI = -0.00183714, dL = 3034.74612775, dlp = 0.21252668, dom = 0.20469106,
        extra = { -0.00012452, 0.06064060, -0.35635438, 38.35125000 } },
    saturn = { ja = "土星", a = 9.53667594, e = 0.05386179, I = 2.48599187, L = 49.95424423, lp = 92.59887831, om = 113.66242448,
        da = -0.00125060, de = -0.00050991, dI = 0.00193609, dL = 1222.49362201, dlp = -0.41897216, dom = -0.28867794,
        extra = { 0.00025899, -0.13434469, 0.87320147, 38.35125000 } },
    uranus = { ja = "天王星", a = 19.18916464, e = 0.04725744, I = 0.77263783, L = 313.23810451, lp = 170.95427630, om = 74.01692503,
        da = -0.00196176, de = -0.00004397, dI = -0.00242939, dL = 428.48202785, dlp = 0.40805281, dom = 0.04240589,
        extra = { -0.00058331, -0.97731848, 0.17689245, 7.67025000 } },
    neptune = { ja = "海王星", a = 30.06992276, e = 0.00859048, I = 1.77004347, L = -55.12002969, lp = 44.96476227, om = 131.78422574,
        da = 0.00026291, de = 0.00005105, dI = 0.00035372, dL = 218.45945325, dlp = -0.32241464, dom = -0.00508664,
        extra = { -0.00041348, 0.68346318, -0.10162547, 7.67025000 } },
}

local function heliocentric_xyz(planet, jd)
    local el = PLANET_ELEMENTS[planet]
    local t = julian_centuries(jd)
    local a = el.a + el.da * t
    local e = el.e + el.de * t
    local inc = el.I + el.dI * t
    local l = norm360(el.L + el.dL * t)
    local lp = el.lp + el.dlp * t
    local om = el.om + el.dom * t
    if el.extra then
        local b, c, s, f = el.extra[1], el.extra[2], el.extra[3], el.extra[4]
        l = norm360(l + b * t * t + c * cosD(f * t) + s * sinD(f * t))
    end
    local w = norm360(lp - om)
    local m_anom = norm180(l - lp)

    local e_rad = math.rad(m_anom) + e * math.sin(math.rad(m_anom))
        * (1.0 + e * math.cos(math.rad(m_anom)))
    for _ = 1, 8 do
        e_rad = e_rad - (e_rad - e * math.sin(e_rad) - math.rad(m_anom))
            / (1.0 - e * math.cos(e_rad))
    end
    local xp = a * (math.cos(e_rad) - e)
    local yp = a * (math.sqrt(1.0 - e * e) * math.sin(e_rad))

    local cw, sw = cosD(w), sinD(w)
    local co, so = cosD(om), sinD(om)
    local ci, si = cosD(inc), sinD(inc)
    local x = (cw * co - sw * so * ci) * xp + (-sw * co - cw * so * ci) * yp
    local y = (cw * so + sw * co * ci) * xp + (-sw * so + cw * co * ci) * yp
    local z = (sw * si) * xp + (cw * si) * yp
    return x, y, z
end

function Astronomy.planet_position(planet, jd)
    local el = PLANET_ELEMENTS[planet]
    if not el or planet == "earth" then
        error("unknown planet: " .. tostring(planet))
    end
    local px, py, pz = heliocentric_xyz(planet, jd)
    local ex, ey, ez = heliocentric_xyz("earth", jd)
    local gx, gy, gz = px - ex, py - ey, pz - ez
    local dist = math.sqrt(gx * gx + gy * gy + gz * gz)
    local r_helio = math.sqrt(px * px + py * py + pz * pz)
    local r_earth = math.sqrt(ex * ex + ey * ey + ez * ez)

    local lambda = norm360(math.deg(atan2(gy, gx)))
    local beta = math.deg(math.asin(gz / dist))
    local ra, dec = ecliptic_to_equatorial(lambda, beta, jd)

    local cos_i = (r_helio * r_helio + dist * dist - r_earth * r_earth)
        / (2.0 * r_helio * dist)
    if cos_i > 1.0 then cos_i = 1.0 elseif cos_i < -1.0 then cos_i = -1.0 end
    local phase_angle = math.deg(math.acos(cos_i))
    local sun = Astronomy.sun_position(jd)
    local elong = norm180(lambda - sun.ecl_lon)

    local log = 5.0 * (math.log(math.max(r_helio * dist, 1e-9)) / math.log(10))
    local i = phase_angle
    local mag
    if planet == "mercury" then
        mag = -0.42 + log + 0.0380 * i - 0.000273 * i * i + 0.000002 * i * i * i
    elseif planet == "venus" then
        mag = -4.40 + log + 0.0009 * i + 0.000239 * i * i - 0.00000065 * i * i * i
    elseif planet == "mars" then
        mag = -1.52 + log + 0.016 * i
    elseif planet == "jupiter" then
        mag = -9.40 + log + 0.005 * i
    elseif planet == "saturn" then
        mag = -8.88 + log + 0.044 * i -- no ring-inclination correction
    elseif planet == "uranus" then
        mag = -7.19 + log
    else
        mag = -6.87 + log
    end

    return {
        ra = ra, dec = dec,
        distance_au = dist,
        elongation_deg = elong,
        phase_angle_deg = phase_angle,
        magnitude = mag,
        name_ja = el.ja,
    }
end

-- Heliocentric ecliptic coordinates (AU), including Earth.
function Astronomy.heliocentric(planet, jd)
    local el = PLANET_ELEMENTS[planet]
    if not el then error("unknown planet: " .. tostring(planet)) end
    local x, y, z = heliocentric_xyz(planet, jd)
    return {
        x = x, y = y, z = z,
        r = math.sqrt(x * x + y * y + z * z),
        lon = norm360(math.deg(atan2(y, x))),
        a = el.a,
        name_ja = el.ja,
    }
end

function Astronomy.planet_keys()
    return { "mercury", "venus", "mars", "jupiter", "saturn", "uranus", "neptune" }
end

function Astronomy.equatorial_to_horizontal(ra_deg, dec_deg, jd, lat, lon)
    local ha = norm180(Astronomy.lst(jd, lon) - ra_deg)
    local alt = math.deg(math.asin(
        sinD(dec_deg) * sinD(lat) + cosD(dec_deg) * cosD(lat) * cosD(ha)))
    local az = math.deg(atan2(
        sinD(ha),
        cosD(ha) * sinD(lat) - math.tan(math.rad(dec_deg)) * cosD(lat))) + 180.0
    return { altitude = alt, azimuth = norm360(az) }
end

-- Horizontal-coordinate projector for a fixed time and place:
-- LST and latitude trig are computed once instead of per star
-- (the star chart projects ~800 stars per paint). Same math as
-- equatorial_to_horizontal.
function Astronomy.horizontal_projector(jd, lat, lon)
    local lst = Astronomy.lst(jd, lon)
    local sin_lat, cos_lat = sinD(lat), cosD(lat)
    return function(ra_deg, dec_deg)
        local ha = norm180(lst - ra_deg)
        local alt = math.deg(math.asin(
            sinD(dec_deg) * sin_lat
            + cosD(dec_deg) * cos_lat * cosD(ha)))
        local az = math.deg(atan2(
            sinD(ha),
            cosD(ha) * sin_lat
            - math.tan(math.rad(dec_deg)) * cos_lat)) + 180.0
        return alt, norm360(az)
    end
end

function Astronomy.azimuth_name_ja(az)
    local names = { "北", "北北東", "北東", "東北東", "東", "東南東", "南東", "南南東",
                    "南", "南南西", "南西", "西南西", "西", "西北西", "北西", "北北西" }
    return names[math.floor(math.fmod(az + 11.25, 360.0) / 22.5) + 1]
end

function Astronomy.find_crossings(alt_fn, target_alt, jd_start, jd_end)
    local events = {}
    local step = 5.0 / 1440.0
    local prev_jd = jd_start
    local prev_val = alt_fn(jd_start) - target_alt
    local jd = jd_start + step
    while jd <= jd_end + 1e-9 do
        local val = alt_fn(jd) - target_alt
        if (prev_val < 0 and val >= 0) or (prev_val > 0 and val <= 0) then
            local lo, hi, lo_val = prev_jd, jd, prev_val
            for _ = 1, 40 do
                local mid = (lo + hi) / 2.0
                local mid_val = alt_fn(mid) - target_alt
                if (lo_val < 0 and mid_val >= 0) or (lo_val > 0 and mid_val <= 0) then
                    hi = mid
                else
                    lo, lo_val = mid, mid_val
                end
            end
            events[#events + 1] = {
                jd = (lo + hi) / 2.0,
                kind = prev_val < 0 and "rise" or "set",
            }
        end
        prev_jd, prev_val = jd, val
        jd = jd + step
    end
    return events
end

function Astronomy.find_culmination(alt_fn, jd_start, jd_end)
    local step = 5.0 / 1440.0
    local best_jd, best_alt = jd_start, -90.0
    local jd = jd_start
    while jd <= jd_end do
        local alt = alt_fn(jd)
        if alt > best_alt then
            best_alt, best_jd = alt, jd
        end
        jd = jd + step
    end
    local a, b = best_jd - step, best_jd + step
    local gr = (math.sqrt(5.0) - 1.0) / 2.0
    local c = b - gr * (b - a)
    local d = a + gr * (b - a)
    for _ = 1, 30 do
        if alt_fn(c) < alt_fn(d) then a = c else b = d end
        c = b - gr * (b - a)
        d = a + gr * (b - a)
    end
    local jd_c = (a + b) / 2.0
    return { jd = jd_c, altitude = alt_fn(jd_c) }
end

function Astronomy.sun_altitude_fn(lat, lon)
    return function(jd)
        local sun = Astronomy.sun_position(jd)
        return Astronomy.equatorial_to_horizontal(sun.ra, sun.dec, jd, lat, lon).altitude
    end
end

function Astronomy.moon_altitude_fn(lat, lon)
    return function(jd)
        local moon = Astronomy.moon_position(jd)
        return Astronomy.equatorial_to_horizontal(moon.ra, moon.dec, jd, lat, lon).altitude
    end
end

-- day_start_jd: JD of local midnight. Missing events are nil.
function Astronomy.sun_events(lat, lon, day_start_jd)
    local fn = Astronomy.sun_altitude_fn(lat, lon)
    local jd_end = day_start_jd + 1.0
    local function pick(target)
        local rise, set
        for _, ev in ipairs(Astronomy.find_crossings(fn, target, day_start_jd, jd_end)) do
            if ev.kind == "rise" and rise == nil then rise = ev.jd end
            if ev.kind == "set" and set == nil then set = ev.jd end
        end
        return rise, set
    end
    local sunrise, sunset = pick(-0.833)
    local civil_dawn, civil_dusk = pick(-6.0)
    local nautical_dawn, nautical_dusk = pick(-12.0)
    local astro_dawn, astro_dusk = pick(-18.0)
    return {
        sunrise = sunrise, sunset = sunset,
        civil_dawn = civil_dawn, civil_dusk = civil_dusk,
        nautical_dawn = nautical_dawn, nautical_dusk = nautical_dusk,
        astronomical_dawn = astro_dawn, astronomical_dusk = astro_dusk,
        transit = Astronomy.find_culmination(fn, day_start_jd, jd_end),
    }
end

function Astronomy.moon_events(lat, lon, day_start_jd)
    local fn = Astronomy.moon_altitude_fn(lat, lon)
    local rise, set
    for _, ev in ipairs(Astronomy.find_crossings(fn, 0.125, day_start_jd, day_start_jd + 1.0)) do
        if ev.kind == "rise" and rise == nil then rise = ev.jd end
        if ev.kind == "set" and set == nil then set = ev.jd end
    end
    return {
        moonrise = rise, moonset = set,
        transit = Astronomy.find_culmination(fn, day_start_jd, day_start_jd + 1.0),
    }
end


-- Twenty-four solar terms (nijushisekki): solar ecliptic longitude
-- in 15-degree steps from the spring equinox.
Astronomy.SOLAR_TERMS = {
    "春分", "清明", "穀雨", "立夏", "小満", "芒種", "夏至", "小暑",
    "大暑", "立秋", "処暑", "白露", "秋分", "寒露", "霜降", "立冬",
    "小雪", "大雪", "冬至", "小寒", "大寒", "立春", "雨水", "啓蟄",
}

local function solar_longitude(jd)
    return Astronomy.sun_position(jd).ecl_lon
end

-- JD when the solar longitude reaches target (degrees), searching
-- forward from jd_start within the next 40 days.
local function solar_longitude_crossing(target, jd_start)
    local function diff(jd)
        return norm180(solar_longitude(jd) - target)
    end
    local lo, hi = jd_start, jd_start + 40
    if diff(lo) > 0 then return nil end
    for _ = 1, 60 do
        local mid = (lo + hi) / 2
        if diff(mid) < 0 then lo = mid else hi = mid end
    end
    return (lo + hi) / 2
end

-- Current solar term and the next one with its JD.
function Astronomy.solar_term(jd)
    local lon = solar_longitude(jd)
    local idx = math.floor(lon / 15) % 24
    local next_target = (idx + 1) * 15 % 360
    return {
        current = Astronomy.SOLAR_TERMS[idx + 1],
        next_name = Astronomy.SOLAR_TERMS[(idx + 1) % 24 + 1],
        next_jd = solar_longitude_crossing(next_target, jd),
    }
end

-- JD of the new moon nearest to jd (elongation zero crossing).
local function new_moon_near(jd)
    local function elong(j)
        return norm180(Astronomy.moon_position(j).ecl_lon
            - Astronomy.sun_position(j).ecl_lon)
    end
    local lo, hi = jd - 16, jd + 16
    -- Scan for the sign change closest to jd.
    local best
    local prev_j, prev_v = lo, elong(lo)
    local j = lo + 0.5
    while j <= hi do
        local v = elong(j)
        if prev_v < 0 and v >= 0 then
            local a, b = prev_j, j
            for _ = 1, 50 do
                local mid = (a + b) / 2
                if elong(mid) < 0 then a = mid else b = mid end
            end
            local nm = (a + b) / 2
            if not best or math.abs(nm - jd) < math.abs(best - jd) then
                best = nm
            end
        end
        prev_j, prev_v = j, v
        j = j + 0.5
    end
    return best
end

local function jst_date(jd)
    local t = os.date("!*t", Astronomy.jd_to_unix(jd) + 9 * 3600)
    return t.year, t.month, t.day
end

local function jst_day_number(jd)
    local y, m, d = jst_date(jd)
    -- Days since epoch for the JST calendar date (UTC arithmetic).
    return math.floor(os.time{ year = y, month = m, day = d,
        hour = 12 } / 86400)
end

-- Japanese lunisolar calendar (kyureki) date for a JD, computed
-- astronomically: months start on the JST date of the new moon,
-- the month containing the winter solstice is month 11, and a
-- month without a major solar term (chuki) is a leap month.
-- Approximate: the low-precision Moon can shift a new moon by
-- tens of minutes, so a date near midnight may differ by a day.
function Astronomy.lunisolar(jd)
    local today = jst_day_number(jd)
    -- Build the sequence of months around jd.
    local first_nm = new_moon_near(jd - 400)
    local months = {}
    local nm = first_nm
    for _ = 1, 18 do
        local next_nm = new_moon_near(nm + 29.53)
        months[#months + 1] = {
            start = jst_day_number(nm),
            start_jd = nm,
            next_jd = next_nm,
        }
        nm = next_nm
    end
    -- Major solar terms (chuki, longitude multiple of 30) per month.
    for _, month in ipairs(months) do
        month.chuki = {}
        local lon = solar_longitude(month.start_jd)
        local target = math.ceil(lon / 30) * 30 % 360
        local crossing = solar_longitude_crossing(target, month.start_jd)
        if crossing and jst_day_number(crossing) < jst_day_number(month.next_jd)
            and jst_day_number(crossing) >= month.start then
            month.chuki[#month.chuki + 1] = target
        end
    end
    -- Anchor: the month containing the winter solstice (270 deg)
    -- at or before the current month is month 11.
    local current_idx
    for i, month in ipairs(months) do
        if today >= month.start
            and today < jst_day_number(month.next_jd) then
            current_idx = i
        end
    end
    if not current_idx then return nil end
    local anchor_idx
    for i = current_idx, 1, -1 do
        for _, target in ipairs(months[i].chuki) do
            if target == 270 then anchor_idx = i end
        end
        if anchor_idx then break end
    end
    if not anchor_idx then return nil end
    local number, leap = 11, false
    for i = anchor_idx + 1, current_idx do
        if #months[i].chuki == 0 then
            leap = true -- same number as previous month
        else
            number = number % 12 + 1
            leap = false
        end
    end
    return {
        month = number,
        day = today - months[current_idx].start + 1,
        leap = leap,
    }
end


return Astronomy
