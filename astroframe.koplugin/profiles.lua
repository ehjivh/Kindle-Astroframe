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
        area_label = "和歌山県北部",
        weekly_label = "和歌山県",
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
        area_label = "和歌山県北部",
        weekly_label = "和歌山県",
    },
    -- Major cities. JMA office/subarea/municipality codes confirmed
    -- against the JMA area master on 2026-12-16. Coordinates are
    -- approximate city centres, sufficient for astronomy and weather.
    {
        id = "sapporo", label = "札幌", lat = 43.06, lon = 141.35,
        jma_office = "016000", jma_subarea = "016010",
        jma_temp_area = "札幌", municipality = "札幌市",
        municipality_code = "0110000",
        area_label = "石狩地方", weekly_label = "石狩・空知・後志地方",
    },
    {
        id = "sendai", label = "仙台", lat = 38.27, lon = 140.87,
        jma_office = "040000", jma_subarea = "040010",
        jma_temp_area = "仙台", municipality = "仙台市東部",
        municipality_code = "0410001",
        area_label = "宮城県東部", weekly_label = "宮城県",
    },
    {
        id = "tokyo", label = "東京", lat = 35.68, lon = 139.69,
        jma_office = "130000", jma_subarea = "130010",
        jma_temp_area = "東京", municipality = "千代田区",
        municipality_code = "1310100",
        area_label = "東京地方", weekly_label = "東京都",
    },
    {
        id = "nagoya", label = "名古屋", lat = 35.18, lon = 136.91,
        jma_office = "230000", jma_subarea = "230010",
        jma_temp_area = "名古屋", municipality = "名古屋市",
        municipality_code = "2310000",
        area_label = "愛知県西部", weekly_label = "愛知県",
    },
    {
        id = "osaka", label = "大阪", lat = 34.69, lon = 135.50,
        jma_office = "270000", jma_subarea = "270000",
        jma_temp_area = "大阪", municipality = "大阪市",
        municipality_code = "2710000",
        area_label = "大阪府", weekly_label = "大阪府",
    },
    {
        id = "hiroshima", label = "広島", lat = 34.39, lon = 132.46,
        jma_office = "340000", jma_subarea = "340010",
        jma_temp_area = "広島", municipality = "広島市中区",
        municipality_code = "3410100",
        area_label = "広島県南部", weekly_label = "広島県",
    },
    {
        id = "fukuoka", label = "福岡", lat = 33.59, lon = 130.40,
        jma_office = "400000", jma_subarea = "400010",
        jma_temp_area = "福岡", municipality = "福岡市",
        municipality_code = "4013000",
        area_label = "福岡地方", weekly_label = "福岡県",
    },
    {
        id = "naha", label = "那覇", lat = 26.21, lon = 127.68,
        jma_office = "471000", jma_subarea = "471010",
        jma_temp_area = "那覇", municipality = "那覇市",
        municipality_code = "4720100",
        area_label = "沖縄本島中南部", weekly_label = "沖縄本島地方",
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

function Profiles.prev_id(id)
    for i, p in ipairs(Profiles.list) do
        if p.id == id then
            return Profiles.list[(i - 2) % #Profiles.list + 1].id
        end
    end
    return Profiles.list[1].id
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
