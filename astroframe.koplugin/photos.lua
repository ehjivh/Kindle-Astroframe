--[[--
Photo folder scanning (SPEC 5.3). Photos live on the device only;
nothing here sends them anywhere.
--]]--

local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Photos = {}

local IMAGE_EXT = {
    jpg = true,
    jpeg = true,
    png = true,
}

-- Default: <kindle root>/documents/astroframe/photos/
-- getFullDataDir() is <kindle root>/koreader on Kindle (getDataDir()
-- can be relative, which broke this on a real PW3, 2026-12-16).
function Photos.default_dir()
    local data_dir = DataStorage:getFullDataDir()
    local root = data_dir:gsub("/koreader$", "")
    return root .. "/documents/astroframe/photos"
end

function Photos.is_image(name)
    local ext = name:match("%.([%w]+)$")
    return ext ~= nil and IMAGE_EXT[ext:lower()] == true
end

-- Returns a sorted list of full paths. Missing folder -> empty list.
function Photos.scan(dir)
    local out = {}
    local ok, iter, dir_obj = pcall(lfs.dir, dir)
    if not ok or not iter then
        logger.info("astroframe: photo dir not readable:", dir)
        return out
    end
    for name in iter, dir_obj do
        if name ~= "." and name ~= ".." and Photos.is_image(name) then
            local path = dir .. "/" .. name
            local attr = lfs.attributes(path)
            if attr and attr.mode == "file" then
                table.insert(out, path)
            end
        end
    end
    table.sort(out)
    return out
end

return Photos
