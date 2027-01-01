--[[--
Local song store: turns songs.json (from open-christian-songs releases) into small
Lua files the plugin can load fast on an e-reader:

    <dir>/manifest.lua      export version, song count, date
    <dir>/rules.lua         search rules (for the user's queries)
    <dir>/index.lua         one entry per song: titles, books, search keys
    <dir>/songs/<id>.lua    one file per song: what the viewer shows

Only plain Lua: the caller decodes the JSON (rapidjson in KOReader) and passes a table.
--]]--

local M = {}

M.SUPPORTED_EXPORT = 1
-- Bump when the store layout changes: the plugin then rebuilds the store from songs.zip.
M.STORE_VERSION = 5

-- Lua value -> Lua source
local function ser(v, out)
    local t = type(v)
    if t == "string" then
        out[#out + 1] = string.format("%q", v)
    elseif t == "number" or t == "boolean" then
        out[#out + 1] = tostring(v)
    elseif t == "table" then
        out[#out + 1] = "{"
        local n = #v
        for i = 1, n do
            ser(v[i], out); out[#out + 1] = ","
        end
        local keys = {}
        for k in pairs(v) do
            if not (type(k) == "number" and k >= 1 and k <= n and k % 1 == 0) then keys[#keys + 1] = k end
        end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        for _, k in ipairs(keys) do
            if type(k) == "string" and k:match("^[%a_][%w_]*$") then
                out[#out + 1] = k .. "="
            else
                out[#out + 1] = "["; ser(k, out); out[#out + 1] = "]="
            end
            ser(v[k], out); out[#out + 1] = ","
        end
        out[#out + 1] = "}"
    else
        out[#out + 1] = "nil"
    end
end

function M.serialize(v)
    local out = {}
    ser(v, out)
    return table.concat(out)
end

local function list(v)
    if type(v) ~= "table" or #v == 0 then return nil end
    local t = {}
    for i = 1, #v do t[i] = v[i] end
    return t
end

-- export song -> song file for the viewer (repeated sections carry their text)
function M.song_file(s)
    local sections, text = {}, {}
    for _, sec in ipairs(s.sections or {}) do
        local ls = {}
        for _, l in ipairs(sec.lines or {}) do
            local m
            if type(l.meaning) == "table" then
                m = {}
                for lang, txt in pairs(l.meaning) do m[lang] = txt end
            end
            ls[#ls + 1] = { t = l.text, r = l.rom, m = m, x = l["repeat"] }
        end
        local x = { n = sec.name, l = sec.label, x = sec["repeat"], rc = sec.recall or nil, ls = ls }
        if not sec.recall then text[sec.name] = ls end
        sections[#sections + 1] = x
    end
    for _, x in ipairs(sections) do
        if x.rc then x.ls = text[x.n] or {} end
    end
    return {
        id = s.id, title = s.title, title_rom = s.title_rom, aka = list(s.aka), lang = list(s.lang),
        authors = list(s.authors), translators = list(s.translators), artists = list(s.artists),
        books = list(s.books), tune = s.tune, scripture = list(s.scripture), copyright = s.copyright,
        glossary = s.glossary, sections = sections, related = s.related,
    }
end

-- export song -> index entry (what search reads)
function M.index_entry(s)
    local k = s.search or {}
    local lines = k.lines or {}
    local plain = { s.title, s.title_rom or "" }
    local roms = {}
    for _, sec in ipairs(s.sections or {}) do
        if not sec.recall then
            for _, l in ipairs(sec.lines or {}) do
                plain[#plain + 1] = l.text
                roms[#roms + 1] = l.rom or ""
            end
        end
    end
    for _, r in ipairs(roms) do plain[#plain + 1] = r end
    local authors = {}
    for _, a in ipairs(s.authors or {}) do authors[#authors + 1] = (a:gsub(" %(.*$", "")) end
    local people = {}
    for _, field in ipairs({ "authors", "artists" }) do
        for _, a in ipairs(s[field] or {}) do people[#people + 1] = (a:gsub(" %(.*$", "")) end
    end
    return {
        id = s.id, t = s.title, r = s.title_rom, b = list(s.books), lg = s.lang and s.lang[1] or nil,
        kt = table.concat(k.title or {}, " | "),
        kf = k.first or "", kc = k.chorus or "",
        kl = table.concat(lines, " | "),
        ka = table.concat(lines, " "),
        p = table.concat(plain, " | "):lower(),
        ar = #people > 0 and people or nil,
        au = #authors > 0 and authors or nil, tg = list(s.topics or s.tags), al = list(s.albums), -- (tags: songs data before 2026-12-30)
    }
end

local function write(path, text)
    local f, err = io.open(path, "w")
    if not f then return nil, err end
    f:write(text); f:close()
    return true
end

--[[ Links between songs, both ways: s.related = { {id=, k=}, ... } with k one of
     "original" (this song is its translation), "translation", "variant".
     Translations of the same original are also "translation" of each other. --]]
function M.link(songs)
    local by_id, rel = {}, {}
    for _, s in ipairs(songs) do by_id[s.id] = s; rel[s.id] = {} end
    local function add(a, b, k)
        if a == b or not (rel[a] and by_id[b]) then return end
        for _, r in ipairs(rel[a]) do if r.id == b then return end end
        rel[a][#rel[a] + 1] = { id = b, k = k }
    end
    local translations = {}
    for _, s in ipairs(songs) do
        local o = s.translation_of
        if o and by_id[o] then
            add(s.id, o, "original"); add(o, s.id, "translation")
            translations[o] = translations[o] or {}
            table.insert(translations[o], s.id)
        end
        local v = s.variant_of
        if v and by_id[v] then add(s.id, v, "variant"); add(v, s.id, "variant") end
    end
    for _, ids in pairs(translations) do
        for _, a in ipairs(ids) do
            for _, b in ipairs(ids) do add(a, b, "translation") end
        end
    end
    for _, s in ipairs(songs) do s.related = #rel[s.id] > 0 and rel[s.id] or nil end
end

-- rules.lua from search_rules.ta
local function rules_table(r)
    local s2l = r.script_to_latin
    local rep = {}
    for i, p in ipairs(r.replacements) do rep[i] = { p[1], p[2] } end
    local function copy(t) local c = {}; for a, b in pairs(t) do c[a] = b end; return c end
    return { vowels = copy(s2l.vowels), signs = copy(s2l.signs), consonants = copy(s2l.consonants),
             virama = s2l.virama, replacements = rep }
end

--[[ Build the store in dir (which must exist, with an empty songs/ inside).
     mkdir: function(path) creating a directory. Returns count or nil, error. ]]
function M.build(data, dir, mkdir)
    if type(data) ~= "table" or data.format ~= "open-christian-songs" then
        return nil, "not an Open Christian Songs export"
    end
    if (data.export_version or 0) > M.SUPPORTED_EXPORT then
        return nil, "song data is newer than this plugin; please update the plugin"
    end
    local rules = data.search_rules and data.search_rules.ta
    if not rules then return nil, "export has no search rules" end
    mkdir(dir .. "/songs")
    M.link(data.songs or {})
    local index = {}
    for _, s in ipairs(data.songs or {}) do
        local ok, err = write(dir .. "/songs/" .. s.id .. ".lua", "return " .. M.serialize(M.song_file(s)) .. "\n")
        if not ok then return nil, err end
        index[#index + 1] = M.index_entry(s)
    end
    local parts = {}
    for i, e in ipairs(index) do parts[i] = M.serialize(e) end
    local ok, err = write(dir .. "/index.lua", "return {\n" .. table.concat(parts, ",\n") .. "\n}\n")
    if not ok then return nil, err end
    write(dir .. "/rules.lua", "return " .. M.serialize(rules_table(rules)) .. "\n")
    write(dir .. "/manifest.lua", "return " .. M.serialize({
        export_version = data.export_version, spec = data.spec, songs = #index, built = data.built,
        store_version = M.STORE_VERSION,
    }) .. "\n")
    return #index
end

return M
