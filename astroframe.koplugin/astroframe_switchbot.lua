-- SwitchBot Open API v1.1 client for a Meter (temperature/humidity).
-- Credentials live in a user-edited file in the settings directory
-- (astroframe_switchbot.lua returning { token=, secret=,
-- devices = { { id=, label= }, ... } }); a single device_id/label
-- pair is also accepted. They are never stored in this repository.
-- The API has no history endpoint, so readings are logged locally
-- every 15 minutes and kept for 7 days, like the battery history.

local SwitchBot = {}

-- SHA-256 (pure Lua; uses LuaJIT's bit library when present).
local has_bit, bit = pcall(require, "bit")
local band, bor, bxor, bnot, rshift, lshift, ror
if has_bit then
    band, bor, bxor = bit.band, bit.bor, bit.bxor
    bnot = bit.bnot
    rshift = bit.rshift
    lshift = bit.lshift
    ror = bit.ror
else
    local function norm(x) return x % 4294967296 end
    local function bitop(a, b, f)
        local r, p = 0, 1
        a, b = norm(a), norm(b)
        for _ = 1, 32 do
            local ab, bb = a % 2, b % 2
            if f(ab, bb) then r = r + p end
            a, b, p = (a - ab) / 2, (b - bb) / 2, p * 2
        end
        return r
    end
    band = function(a, b) return bitop(a, b, function(x, y)
        return x == 1 and y == 1 end) end
    bor = function(a, b) return bitop(a, b, function(x, y)
        return x == 1 or y == 1 end) end
    bxor = function(a, b) return bitop(a, b, function(x, y)
        return x ~= y end) end
    bnot = function(a) return 4294967295 - norm(a) end
    rshift = function(a, n) return math.floor(norm(a) / 2 ^ n) end
    lshift = function(a, n) return norm(a * 2 ^ n) end
    ror = function(a, n)
        a = norm(a)
        return norm(math.floor(a / 2 ^ n) + (a % 2 ^ n) * 2 ^ (32 - n))
    end
end
local function u32(x) return x % 4294967296 end

local K = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b,
    0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01,
    0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7,
    0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
    0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152,
    0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc,
    0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819,
    0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08,
    0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f,
    0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local function sha256(msg)
    local h = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
    local bitlen = #msg * 8
    msg = msg .. "\128"
    while #msg % 64 ~= 56 do msg = msg .. "\0" end
    for i = 7, 0, -1 do
        msg = msg .. string.char(math.floor(bitlen / 2 ^ (i * 8)) % 256)
    end
    for chunk = 1, #msg, 64 do
        local w = {}
        for i = 0, 15 do
            local a, b, c, d = msg:byte(chunk + i * 4, chunk + i * 4 + 3)
            w[i + 1] = a * 16777216 + b * 65536 + c * 256 + d
        end
        for i = 17, 64 do
            local x, y = w[i - 15], w[i - 2]
            local s0 = bxor(bxor(ror(x, 7), ror(x, 18)), rshift(x, 3))
            local s1 = bxor(bxor(ror(y, 17), ror(y, 19)), rshift(y, 10))
            w[i] = u32(w[i - 16] + s0 + w[i - 7] + s1)
        end
        local a, b, c, d, e, f, g, hh =
            h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]
        for i = 1, 64 do
            local s1 = bxor(bxor(ror(e, 6), ror(e, 11)), ror(e, 25))
            local ch = bxor(band(e, f), band(bnot(e), g))
            local t1 = u32(hh + s1 + ch + K[i] + w[i])
            local s0 = bxor(bxor(ror(a, 2), ror(a, 13)), ror(a, 22))
            local maj = bxor(bxor(band(a, b), band(a, c)), band(b, c))
            local t2 = u32(s0 + maj)
            hh, g, f, e, d, c, b, a =
                g, f, e, u32(d + t1), c, b, a, u32(t1 + t2)
        end
        h = { u32(h[1] + a), u32(h[2] + b), u32(h[3] + c),
            u32(h[4] + d), u32(h[5] + e), u32(h[6] + f),
            u32(h[7] + g), u32(h[8] + hh) }
    end
    local out = {}
    for i = 1, 8 do
        for j = 3, 0, -1 do
            out[#out + 1] = string.char(
                math.floor(h[i] / 2 ^ (j * 8)) % 256)
        end
    end
    return table.concat(out)
end

local function hmac_sha256(key, msg)
    if #key > 64 then key = sha256(key) end
    key = key .. string.rep("\0", 64 - #key)
    local ipad, opad = {}, {}
    for i = 1, 64 do
        local b = key:byte(i)
        ipad[i] = string.char(bxor(b, 0x36))
        opad[i] = string.char(bxor(b, 0x5c))
    end
    return sha256(table.concat(opad)
        .. sha256(table.concat(ipad) .. msg))
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
    .. "0123456789+/"
local function base64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a = data:byte(i)
        local b = data:byte(i + 1)
        local c = data:byte(i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        out[#out + 1] = B64:sub(math.floor(n / 262144) % 64 + 1,
            math.floor(n / 262144) % 64 + 1)
        out[#out + 1] = B64:sub(math.floor(n / 4096) % 64 + 1,
            math.floor(n / 4096) % 64 + 1)
        out[#out + 1] = b and B64:sub(math.floor(n / 64) % 64 + 1,
            math.floor(n / 64) % 64 + 1) or "="
        out[#out + 1] = c and B64:sub(n % 64 + 1, n % 64 + 1) or "="
    end
    return table.concat(out)
end

-- Exposed for tests.
SwitchBot._sha256_hex = function(msg)
    return (sha256(msg):gsub(".", function(c)
        return string.format("%02x", c:byte()) end))
end
SwitchBot._sign = function(token, secret, t, nonce)
    return base64(hmac_sha256(secret, token .. t .. nonce))
end

function SwitchBot.load_config(settings_dir)
    local path = settings_dir .. "/astroframe_switchbot.lua"
    local chunk = loadfile(path)
    if not chunk then return nil, "設定ファイルがありません" end
    local ok, cfg = pcall(chunk)
    if not ok or type(cfg) ~= "table" then
        return nil, "設定ファイルを読めません"
    end
    if not cfg.token or not cfg.secret then
        return nil, "token / secret が不足しています"
    end
    if type(cfg.devices) ~= "table" or #cfg.devices == 0 then
        if cfg.device_id then
            cfg.devices = { { id = cfg.device_id,
                label = cfg.label or "気温" } }
        else
            return nil, "devices が不足しています"
        end
    end
    for i, d in ipairs(cfg.devices) do
        if not d.id then
            return nil, "devices[" .. i .. "].id が不足しています"
        end
        d.label = d.label or ("気温" .. i)
    end
    return cfg
end

-- Returns temperature, humidity or nil, error.
function SwitchBot.fetch(cfg, device_id)
    local https = require("ssl.https")
    local ltn12 = require("ltn12")
    local t = tostring(os.time() * 1000)
    local nonce = tostring(math.random(100000000, 999999999))
    local chunks = {}
    local ok, code = https.request{
        url = "https://api.switch-bot.com/v1.1/devices/"
            .. device_id .. "/status",
        method = "GET",
        headers = {
            ["Authorization"] = cfg.token,
            ["sign"] = SwitchBot._sign(cfg.token, cfg.secret, t, nonce),
            ["nonce"] = nonce,
            ["t"] = t,
            ["Content-Type"] = "application/json",
        },
        sink = ltn12.sink.table(chunks),
    }
    if not ok or code ~= 200 then
        return nil, nil, "取得失敗（" .. tostring(code) .. "）"
    end
    local body = table.concat(chunks)
    local temp = tonumber(body:match('"temperature"%s*:%s*(-?[%d%.]+)'))
    local hum = tonumber(body:match('"humidity"%s*:%s*(-?[%d%.]+)'))
    if temp == nil then
        return nil, nil, "気温が応答にありません"
    end
    return temp, hum
end

function SwitchBot.log_path(settings_dir)
    return settings_dir .. "/astroframe_temperature.log"
end

function SwitchBot.history(settings_dir)
    local entries = {}
    local f = io.open(SwitchBot.log_path(settings_dir), "r")
    if not f then return entries end
    for line in f:lines() do
        local ts, dev, temp, hum = line:match(
            "^(%d+),([^,]+),(-?[%d%.]+),(-?[%d%.]*)")
        if ts then
            entries[#entries + 1] = {
                ts = tonumber(ts), device = dev,
                temp = tonumber(temp), humidity = tonumber(hum),
            }
        end
    end
    f:close()
    return entries
end

function SwitchBot.sample(settings_dir, device_id, temp, humidity)
    local now = os.time()
    local path = SwitchBot.log_path(settings_dir)
    local f = io.open(path, "a")
    if not f then return end
    f:write(string.format("%d,%s,%.1f,%s\n", now, device_id, temp,
        humidity and string.format("%.0f", humidity) or ""))
    f:close()
    local rf = io.open(path, "r")
    if not rf then return end
    local size = rf:seek("end")
    rf:close()
    if size and size > 200000 then
        local keep = {}
        for _, e in ipairs(SwitchBot.history(settings_dir)) do
            if now - e.ts <= 7 * 86400 then
                keep[#keep + 1] = string.format("%d,%s,%.1f,%s",
                    e.ts, e.device, e.temp,
                    e.humidity and string.format("%.0f", e.humidity)
                        or "")
            end
        end
        local wf = io.open(path, "w")
        if wf then
            wf:write(table.concat(keep, "\n") .. "\n")
            wf:close()
        end
    end
end

return SwitchBot
