--[[--
Location profiles (SPEC 3.3). Home coordinates are deliberately kept at
municipality-level precision; do not put an exact home address here.
--]]--

local Profiles = {}

Profiles.list = {
    {
        id = "home",
        label = "海南市",
        lat = 34.17,
        lon = 135.21,
        jma_office = "300000", -- Wakayama prefecture
        jma_subarea = "300010", -- northern Wakayama
        jma_temp_area = "和歌山",
        municipality = "海南市",
        municipality_code = "3020200", -- JMA class20s, confirmed 2026-12-16
    },
    {
        id = "work",
        label = "紀美野町",
        lat = 34.144546,
        lon = 135.406136,
        jma_office = "300000",
        jma_subarea = "300010",
        jma_temp_area = "和歌山",
        municipality = "紀美野町",
        municipality_code = "3030400", -- JMA class20s, confirmed 2026-12-16
    },
}

function Profiles.get(id)
    for _, p in ipairs(Profiles.list) do
        if p.id == id then
            return p
        end
    end
    return Profiles.list[1]
end

function Profiles.next_id(id)
    for i, p in ipairs(Profiles.list) do
        if p.id == id then
            return Profiles.list[i % #Profiles.list + 1].id
        end
    end
    return Profiles.list[1].id
end

return Profiles
