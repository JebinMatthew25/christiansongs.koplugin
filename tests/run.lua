--[[ Plugin tests. Needs LuaJIT and lua-cjson (the plugin itself uses KOReader's rapidjson).

    luajit tests/run.lua path/to/songs.json

songs.json comes from open-christian-songs (python -m tools.export dist/songs.json, or
unzip songs.zip from its latest release).
1. Building the store works.
2. The plugin's search keys equal the keys in songs.json (made by tools/search_keys.py)
   on every title and lyric line, so queries and songs are keyed the same way.
3. Sample searches find the expected song first.
4. Every song renders.
5. Links between songs (translation_of, variant_of) show on both songs.
--]]

local here = arg[0]:match("^(.*)/tests/[^/]*$") or "."
package.path = here .. "/?.lua;" .. package.path
local cjson = require("cjson")
local Store = require("christiansongs_store")
local Keys = require("christiansongs_keys")
local Search = require("christiansongs_search")
local Render = require("christiansongs_render")

local json_path = assert(arg[1], "usage: luajit tests/run.lua path/to/songs.json")
local f = assert(io.open(json_path)); local data = cjson.decode(f:read("*a")); f:close()
local dir = os.tmpname(); os.remove(dir); os.execute("mkdir -p '" .. dir .. "'")
local failures = 0
local function fail(...) failures = failures + 1; print("FAIL", ...) end

-- 1. store
local n, err = Store.build(data, dir, function(p) os.execute("mkdir -p '" .. p .. "'") end)
if not n then fail("store", err) os.exit(1) end
print(n .. " songs stored")

-- 2. search keys
local key = Keys.new(dofile(dir .. "/rules.lua"))
local checked = 0
for _, s in ipairs(data.songs) do
    local i = 0
    for _, sec in ipairs(s.sections) do
        if not sec.recall then
            for _, l in ipairs(sec.lines) do
                i = i + 1; checked = checked + 1
                local mine = key(l.text .. " " .. (l.rom or ""))
                if mine ~= s.search.lines[i] then
                    fail("key", s.id, l.text, mine, s.search.lines[i])
                    if failures > 5 then os.exit(1) end
                end
            end
        end
    end
    if s.search.title[1] and key(s.title) ~= s.search.title[1] then fail("title key", s.id) end
end
print("search keys match on " .. checked .. " lines")

-- 3. searches
local index = dofile(dir .. "/index.lua")
local S = Search.new(index, key)
local expect = {
    { "yesuvin naamam", "Yaesuvin Naamam" }, { "இயேசுவின் நாமமே", "Yaesuvin Naamamae" },
    { "naan yesuvin pillai", "Naan Yaesuvin Pillai" }, { "ummai pola yarundu", "Ummaipoala Yaarundu" },
    { "thuthi thangiya", "Thuthi Thanggiya" }, { "how great thou art", "How great Thou art" },
    { "OCS-02074", "El Shaddai" }, { "uyiroadu ezhunthavarae", "Uyiroadu Ezhunthavarae" },
}
for _, q in ipairs(expect) do
    local found = S.search(q[1], 1)
    local got = found[1] and (found[1].r or found[1].t) or "(nothing)"
    if got:sub(1, #q[2]) ~= q[2] then fail("search", q[1], got) end
end
if #S.search("TAC 45", 5) ~= 0 then fail("search", "TAC 45 should find nothing") end
print(#expect + 1 .. " searches checked")

-- 4. rendering
for _, e in ipairs(index) do
    local ok, e2 = pcall(function()
        local song = dofile(dir .. "/songs/" .. e.id .. ".lua")
        Render.header(song)
        for _, script in ipairs({ "orig", "rom", "both" }) do
            Render.render(song, { script = script, repeats = false, meaning = true })
            Render.render(song, { script = script, repeats = true, meaning = true })
        end
    end)
    if not ok then fail("render", e.id, e2) end
end
print(#index .. " songs rendered (3 scripts x repeats on/off)")

-- 5. links between songs (translation_of / variant_of, shown both ways)
local linked = 0
for _, s in ipairs(data.songs) do
    local target = s.translation_of or s.variant_of
    if target then
        linked = linked + 1
        local other = dofile(dir .. "/songs/" .. target .. ".lua")
        local back = false
        for _, r in ipairs(other.related or {}) do if r.id == s.id then back = true end end
        if not back then fail("link back", target, "->", s.id) end
        local mine = dofile(dir .. "/songs/" .. s.id .. ".lua")
        if not (mine.related and #mine.related > 0) then fail("link", s.id) end
    end
end
print(linked .. " linked songs, links work both ways")

os.execute("rm -rf '" .. dir .. "'")
print(failures == 0 and "all tests passed" or (failures .. " failures"))
os.exit(failures == 0 and 0 or 1)
