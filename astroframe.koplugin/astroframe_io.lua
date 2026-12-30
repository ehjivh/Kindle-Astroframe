-- Shared file I/O helpers (extracted v0.36.1; previously
-- duplicated in the weather and satellites modules).

local IO = {}

function IO.read_file(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local body = f:read("*a")
    f:close()
    return body
end

function IO.write_file(path, body)
    local f = io.open(path, "w")
    if not f then return false end
    f:write(body)
    f:close()
    return true
end

return IO
