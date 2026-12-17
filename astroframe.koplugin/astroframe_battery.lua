-- Battery history log: sampled every 5 minutes to a CSV in the
-- settings directory, kept for 7 days.
-- Columns: unix time, capacity %, charging (0/1), ultra low power (0/1).

local Battery = {}

function Battery.path(settings_dir)
    return settings_dir .. "/astroframe_battery.log"
end

function Battery.history(settings_dir)
    local entries = {}
    local f = io.open(Battery.path(settings_dir), "r")
    if not f then return entries end
    for line in f:lines() do
        local ts, cap, ch, ul = line:match("^(%d+),(%d+),(%d),(%d)")
        if ts then
            entries[#entries + 1] = {
                ts = tonumber(ts), cap = tonumber(cap),
                charging = ch == "1", ultra = ul == "1",
            }
        end
    end
    f:close()
    return entries
end

function Battery.sample(settings_dir, capacity, charging, ultra)
    if capacity == nil then return end
    local now = os.time()
    local path = Battery.path(settings_dir)
    local f = io.open(path, "a")
    if not f then return end
    f:write(string.format("%d,%d,%d,%d\n", now, capacity,
        charging and 1 or 0, ultra and 1 or 0))
    f:close()
    local rf = io.open(path, "r")
    if not rf then return end
    local size = rf:seek("end")
    rf:close()
    if size and size > 200000 then
        local keep = {}
        for _, e in ipairs(Battery.history(settings_dir)) do
            if now - e.ts <= 7 * 86400 then
                keep[#keep + 1] = string.format("%d,%d,%d,%d",
                    e.ts, e.cap, e.charging and 1 or 0,
                    e.ultra and 1 or 0)
            end
        end
        local wf = io.open(path, "w")
        if wf then
            wf:write(table.concat(keep, "\n") .. "\n")
            wf:close()
        end
    end
end

-- Discharge rate (%/hour) over entries matching a predicate, using
-- only consecutive non-charging pairs. Nil until 30 minutes of data.
function Battery.discharge_rate(entries, pred)
    local drop, span = 0, 0
    for i = 2, #entries do
        local a, b = entries[i - 1], entries[i]
        if not a.charging and not b.charging
            and b.ts - a.ts <= 3600 and pred(a) and pred(b) then
            drop = drop + (a.cap - b.cap)
            span = span + (b.ts - a.ts)
        end
    end
    if span < 1800 then return nil end
    return drop / (span / 3600)
end

return Battery
