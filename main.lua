--[[--
Christian Songs: search and read Open Christian Songs offline.

Menu: Search (magnifier) > Christian Songs.
Songs: koreader/christiansongs/ — songs.zip (downloaded by "Update songs", or copied there by
hand) is unpacked into store/, which christiansongs_store.lua builds from songs.json.

@module koplugin.ChristianSongs
--]]--

local DataStorage = require("datastorage")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Screen = require("device").screen
local logger = require("logger")
local T = require("ffi/util").template
local _ = require("gettext")

-- Our own modules (unique names: the module path is shared with other plugins)
local SongKeys = require("christiansongs_keys")
local SongSearch = require("christiansongs_search")
local SongRender = require("christiansongs_render")
local SongStore = require("christiansongs_store")

-- The song viewer: KOReader's TextViewer, plus a small subtitle under the title
-- (TextViewer does not pass one to its title bar). Kept across re-inits, e.g. when
-- the font size changes.
local TitleBar = require("ui/widget/titlebar")
local SongViewer = TextViewer:extend{ subtitle = nil }
function SongViewer:init(reinit)
    local orig_new, subtitle = TitleBar.new, self.subtitle
    TitleBar.new = function(cls, o)
        o.subtitle = subtitle
        o.subtitle_multilines = true
        return orig_new(cls, o)
    end
    local ok, err = pcall(TextViewer.init, self, reinit)
    TitleBar.new = orig_new
    if not ok then error(err) end
end

local SCRIPTS = { "orig", "rom", "both" }   -- the script button cycles through these

local SETTINGS_KEY = "christiansongs"
local MAX_RECENT = 30
local SONGS_URL = "https://github.com/JebinMatthew25/open-christian-songs/releases/latest/download/songs.zip"

local ChristianSongs = WidgetContainer:extend{
    name = "christiansongs",
    is_doc_only = false,
}

function ChristianSongs:init()
    self.settings = G_reader_settings:readSetting(SETTINGS_KEY) or {}
    self.settings.favourites = self.settings.favourites or {}
    self.settings.recent = self.settings.recent or {}
    self.dir = DataStorage:getDataDir() .. "/christiansongs"
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

function ChristianSongs:saveSettings()
    G_reader_settings:saveSetting(SETTINGS_KEY, self.settings)
end

function ChristianSongs:opt(key, default)
    local v = self.settings[key]
    if v == nil then return default end
    return v
end

function ChristianSongs:onDispatcherRegisterActions()
    Dispatcher:registerAction("christiansongs_search", {
        category = "none", event = "ChristianSongsSearch", title = _("Christian Songs: search songs"), general = true,
    })
end

function ChristianSongs:onChristianSongsSearch()
    self:showSearch()
    return true
end

-- Load the song index on first use. If there is no store yet, import songs.zip.
function ChristianSongs:load()
    if self.searcher then return true end
    local ok, manifest = pcall(dofile, self.dir .. "/store/manifest.lua")
    if not ok then
        if self:hasFile(self.dir .. "/songs.zip") then
            return self:importZip(function() self:load() end)
        end
        UIManager:show(InfoMessage:new{ text = T(_([[No songs yet.

Use Christian Songs → Update songs (needs Wi-Fi), or copy songs.zip from
%1
into koreader/christiansongs/ on this device.]]), SONGS_URL) })
        return false
    end
    local ok_r, rules = pcall(dofile, self.dir .. "/store/rules.lua")
    local ok_i, index = pcall(dofile, self.dir .. "/store/index.lua")
    if not (ok_r and ok_i) then
        logger.warn("christiansongs: cannot load store", rules, index)
        UIManager:show(InfoMessage:new{ text = _("The songs could not be loaded. Try Update songs.") })
        return false
    end
    self.manifest = manifest
    self.index = index
    self.by_id = {}
    for _, e in ipairs(index) do self.by_id[e.id] = e end
    self.key = SongKeys.new(rules)
    self.searcher = SongSearch.new(index, self.key)
    return true
end

function ChristianSongs:hasFile(path)
    local f = io.open(path, "r")
    if f then f:close() return true end
    return false
end

-- songs.zip -> songs.json -> store/ (built in store.new/, then swapped in)
function ChristianSongs:importZip(done)
    local lfs = require("libs/libkoreader-lfs")
    local util = require("ffi/util") -- purgeDir lives here
    local msg = InfoMessage:new{ text = _("Preparing songs…") }
    UIManager:show(msg)
    UIManager:forceRePaint()
    local function fail(err)
        UIManager:close(msg)
        logger.warn("christiansongs: import failed", err)
        UIManager:show(InfoMessage:new{ text = T(_("Could not prepare the songs: %1"), tostring(err)) })
        return false
    end
    local Archiver = require("ffi/archiver")
    local arc = Archiver.Reader:new()
    if not arc:open(self.dir .. "/songs.zip") then return fail(arc.err or "cannot open songs.zip") end
    local json_path = self.dir .. "/songs.json"
    local extracted = false
    for entry in arc:iterate() do -- the reader only knows names it has walked past
        if entry.path == "songs.json" and entry.mode == "file" then
            extracted = arc:extractToPath(entry.path, json_path)
            break
        end
    end
    arc:close()
    if not extracted then return fail("songs.zip has no songs.json") end
    local rapidjson = require("rapidjson")
    local data, err = rapidjson.load(json_path)
    os.remove(json_path)
    if not data then return fail(err) end
    local new_dir, store_dir = self.dir .. "/store.new", self.dir .. "/store"
    util.purgeDir(new_dir)
    lfs.mkdir(new_dir)
    local n, err2 = SongStore.build(data, new_dir, function(p) lfs.mkdir(p) end)
    data = nil -- luacheck: ignore
    collectgarbage()
    if not n then util.purgeDir(new_dir); return fail(err2) end
    util.purgeDir(store_dir)
    os.rename(new_dir, store_dir)
    self.searcher = nil
    UIManager:close(msg)
    UIManager:show(InfoMessage:new{ text = T(_("%1 songs ready."), n), timeout = 3 })
    if done then done() end
    return true
end

function ChristianSongs:updateSongs()
    local NetworkMgr = require("ui/network/manager")
    NetworkMgr:runWhenOnline(function()
        local http = require("socket.http")
        local ltn12 = require("ltn12")
        local socket = require("socket")
        local socketutil = require("socketutil")
        local lfs = require("libs/libkoreader-lfs")
        lfs.mkdir(self.dir)
        local msg = InfoMessage:new{ text = _("Downloading songs…") }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local tmp = self.dir .. "/songs.zip.part"
        socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
        local code, _headers, status = socket.skip(1, http.request{
            url = self.settings.songs_url or SONGS_URL,
            headers = { ["Accept-Encoding"] = "identity" },
            sink = ltn12.sink.file(io.open(tmp, "wb")),
        })
        socketutil:reset_timeout()
        UIManager:close(msg)
        if code ~= 200 then
            os.remove(tmp)
            UIManager:show(InfoMessage:new{ text = T(_("Download failed: %1"), tostring(status or code)) })
            return
        end
        os.rename(tmp, self.dir .. "/songs.zip")
        self:importZip()
    end)
end

function ChristianSongs:addToMainMenu(menu_items)
    menu_items.christiansongs = {
        text = _("Christian Songs"),
        sorting_hint = "search",
        sub_item_table = {
            {
                text = _("Search songs"),
                callback = function() self:showSearch() end,
            },
            {
                text = _("Favourites"),
                callback = function() self:showIdList(_("Favourites"), self:favouriteIds()) end,
            },
            {
                text = _("Recently viewed"),
                callback = function() self:showIdList(_("Recently viewed"), self.settings.recent) end,
                separator = true,
            },
            {
                text = _("Show meanings"),
                checked_func = function() return self:opt("show_meaning", true) end,
                callback = function()
                    self.settings.show_meaning = not self:opt("show_meaning", true)
                    self:saveSettings()
                end,
                keep_menu_open = true,
                separator = true,
            },
            {
                text = _("Update songs"),
                callback = function() self:updateSongs() end,
            },
            {
                text = _("About"),
                keep_menu_open = true,
                callback = function() self:showAbout() end,
            },
        },
    }
end

function ChristianSongs:showSearch()
    if not self:load() then return end
    local dialog
    dialog = InputDialog:new{
        title = _("Search songs"),
        input = self.last_query or "",
        input_hint = _("yesuvin naamam, இயேசு, JJ 123"),
        description = _("A title, any line, an author, or a book number. Tamil or English letters."),
        buttons = {{
            {
                text = _("Cancel"),
                id = "close",
                callback = function() UIManager:close(dialog) end,
            },
            {
                text = _("Search"),
                is_enter_default = true,
                callback = function()
                    local q = dialog:getInputText()
                    UIManager:close(dialog)
                    self:doSearch(q)
                end,
            },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function ChristianSongs:doSearch(query)
    self.last_query = query
    local found = self.searcher.search(query, 200)
    if #found == 0 then
        UIManager:show(InfoMessage:new{ text = T(_("No songs found for “%1”."), query) })
        return
    end
    self:showList(T(_("“%1”: %2 songs"), query, #found), found)
end

function ChristianSongs:showIdList(title, ids)
    if not self:load() then return end
    local entries = {}
    for _, id in ipairs(ids) do
        if self.by_id[id] then entries[#entries + 1] = self.by_id[id] end
    end
    if #entries == 0 then
        UIManager:show(InfoMessage:new{ text = _("No songs here yet.") })
        return
    end
    self:showList(title, entries)
end

function ChristianSongs:favouriteIds()
    local ids = {}
    if not self:load() then return ids end
    for id in pairs(self.settings.favourites) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b)
        local ea, eb = self.by_id[a], self.by_id[b]
        if not (ea and eb) then return a < b end
        return (ea.r or ea.t):lower() < (eb.r or eb.t):lower()
    end)
    return ids
end

function ChristianSongs:showList(title, entries)
    local items = {}
    for _, e in ipairs(entries) do
        local book
        for _, b in ipairs(e.b or {}) do
            book = SongRender.short_book(b)
            if book then break end
        end
        items[#items + 1] = {
            text = (e.r and e.r ~= e.t) and (e.t .. " · " .. e.r) or e.t,
            mandatory = book,
            callback = function() self:showSong(e.id) end,
        }
    end
    local menu = Menu:new{
        title = title,
        item_table = items,
        is_borderless = true,
        is_popout = false,
        covers_fullscreen = true,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        single_line = true,
    }
    UIManager:show(menu)
end

function ChristianSongs:addRecent(id)
    local recent = { id }
    for _, r in ipairs(self.settings.recent) do
        if r ~= id and #recent < MAX_RECENT then recent[#recent + 1] = r end
    end
    self.settings.recent = recent
    self:saveSettings()
end

function ChristianSongs:showSong(id)
    local ok, song = pcall(dofile, self.dir .. "/store/songs/" .. id .. ".lua")
    if not ok then
        logger.warn("christiansongs: cannot load song", id, song)
        UIManager:show(InfoMessage:new{ text = T(_("Song %1 could not be loaded."), id) })
        return
    end
    self:addRecent(id)
    local has_rom, has_repeat = false, false
    for _, sec in ipairs(song.sections or {}) do
        if sec.rc then has_repeat = true end
        for _, l in ipairs(sec.ls or {}) do
            if l.r then has_rom = true end
        end
    end
    local script = has_rom and self:opt("script", "orig") or "orig"
    local repeats = self:opt("repeats", true)
    local is_fav = self.settings.favourites[id] ~= nil
    local function reopen()
        self:saveSettings()
        UIManager:close(self.viewer)
        self:showSong(id)
    end
    local script_names = {
        orig = (song.lang and song.lang[1] or "ta"):match("^ta") and "தமிழ்" or _("Original"),
        rom = "Aa",
        both = (song.lang and song.lang[1] or "ta"):match("^ta") and "தமிழ் + Aa" or _("Both"),
    }
    local buttons = {
        {
            id = "fav",
            text = is_fav and _("Saved") or _("Save"),
            callback = function()
                self.settings.favourites[id] = (not is_fav) and true or nil
                reopen()
            end,
        },
    }
    if has_rom then
        table.insert(buttons, {
            id = "script",
            text = script_names[script],
            callback = function()
                local i = 1
                for k, v in ipairs(SCRIPTS) do if v == script then i = k end end
                self.settings.script = SCRIPTS[i % #SCRIPTS + 1]
                reopen()
            end,
        })
    end
    if has_repeat then
        table.insert(buttons, {
            id = "repeats",
            text = repeats and _("Repeats on") or _("Repeats off"),
            callback = function()
                self.settings.repeats = not repeats
                reopen()
            end,
        })
    end
    table.insert(buttons, {
        id = "close",
        text = _("Close"),
        callback = function() UIManager:close(self.viewer) end,
    })
    local viewer = SongViewer:new{
        title = song.title,
        title_multilines = true,
        subtitle = SongRender.header(song),
        text = SongRender.render(song, {
            script = script, repeats = repeats, meaning = self:opt("show_meaning", true),
        }),
        text_type = "christiansongs",
        text_types = { christiansongs = { monospace_font = false, font_size = 22, justified = false } },
        alignment = "left",
        buttons_table = { buttons },
    }
    self.viewer = viewer
    UIManager:show(viewer)
end

function ChristianSongs:showAbout()
    local count = "?"
    if self:load() then count = tostring(#self.index) end
    UIManager:show(InfoMessage:new{
        text = T(_([[Open Christian Songs
%1 songs · data %2

Tamil letters: copy NotoSansTamil-ChristianSongs.ttf into koreader/fonts, restart, then enable it in Settings → Device → Additional UI fallback fonts. On Kindle a font file named exactly NotoSansTamil-Regular.ttf is ignored by KOReader, so keep the renamed file.]]),
            count, self.manifest and self.manifest.built or "?"),
    })
end

return ChristianSongs
