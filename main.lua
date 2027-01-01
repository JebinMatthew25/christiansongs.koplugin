--[[--
Christian Songs: search and read Open Christian Songs offline.

Menu: Search (magnifier) > Christian Songs.
Songs: koreader/christiansongs/ — songs.zip (downloaded by "Check for updates", or copied there by
hand) is unpacked into store/, which christiansongs_store.lua builds from songs.json.

@module koplugin.ChristianSongs
--]]--

local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local Event = require("ui/event")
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
local Page = require("christiansongs_page")
local Sync = require("christiansongs_sync")

-- The song viewer: KOReader's TextViewer, plus a small subtitle under the title
-- (TextViewer does not pass one to its title bar), an "i" at the right of the title
-- (song details; the Close button is below), and the screen's light and rotation in
-- the menu at the top left, beside the font size: KOReader's own gestures do not reach
-- a window on top of the reader. Kept across re-inits, e.g. when the font size changes.
local ButtonDialog = require("ui/widget/buttondialog")
local TitleBar = require("ui/widget/titlebar")
local SongViewer = TextViewer:extend{ subtitle = nil, on_info = nil, extra_menu = nil }
function SongViewer:init(reinit)
    local orig_new, viewer = TitleBar.new, self
    TitleBar.new = function(cls, o)
        o.subtitle = viewer.subtitle
        o.subtitle_multilines = true
        if viewer.on_info then
            o.close_callback = nil
            o.right_icon = "info"
            o.right_icon_tap_callback = function() viewer.on_info() end
        end
        return orig_new(cls, o)
    end
    local ok, err = pcall(TextViewer.init, self, reinit)
    TitleBar.new = orig_new
    if not ok then error(err) end
end
function SongViewer:onShowMenu()
    local orig_new, viewer = ButtonDialog.new, self
    local extra = self.extra_menu and self.extra_menu(function() UIManager:close(viewer._menu) end) or {}
    ButtonDialog.new = function(cls, o)
        for _i, row in ipairs(extra) do table.insert(o.buttons, row) end
        viewer._menu = orig_new(cls, o)
        return viewer._menu
    end
    local ok, err = pcall(TextViewer.onShowMenu, self)
    ButtonDialog.new = orig_new
    if not ok then error(err) end
end

local SCRIPTS = { "orig", "rom", "both" }   -- the script button cycles through these

local SETTINGS_KEY = "christiansongs"
local MAX_RECENT = 30
local SONGS_REPO = "JebinMatthew25/open-christian-songs"
local PLUGIN_REPO = "JebinMatthew25/christiansongs.koplugin"
local SONGS_URL = "https://github.com/" .. SONGS_REPO .. "/releases/latest/download/songs.zip"
local GITHUB_API = "https://api.github.com/repos/"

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
    Sync.registerActions(Page.registerQuickAction)
    Page.passMenuActions(self.ui) -- (our actions from SimpleUI's Launcher in the drop-down)
    self.ui.menu:registerToMainMenu(self)
    -- a quick action for SimpleUI: the Songs page
    UIManager:nextTick(function()
        Page.registerQuickAction{ id = "christiansongs_page", label = _("Songs"), kind = "dialog",
            icon = "nerd:EA86", execute = function() self:showPage() end } -- a music note (Nerd Font, KOReader has it)
    end)
end

function ChristianSongs:onSyncMyDataNow() return Sync.all() end
function ChristianSongs:onSyncMyData() self:sync() end

-- the favourites, merged with the cloud folder's copy (see christiansongs_sync.lua)
function ChristianSongs:sync()
    Sync.sync{
        ui = self.ui, file = self.dir .. "/cloud/christiansongs-favourites.lua",
        export = function()
            local records = {}
            for id, t in pairs(self.settings.favourites) do records[id] = { updated = tonumber(t) or 0 } end
            return { records = records }
        end,
        import = function(data)
            local fav = {}
            for id, r in pairs(data.records or {}) do fav[id] = r.updated or 0 end
            self.settings.favourites = fav
            self:saveSettings()
            if self.page then self:showPage(self.page_state.tab, self.page_state.query, self.page_state.group) end
        end,
    }
end

function ChristianSongs:saveSettings()
    G_reader_settings:saveSetting(SETTINGS_KEY, self.settings)
end

function ChristianSongs:opt(key, default)
    local v = self.settings[key]
    if v == nil then return default end
    return v
end

-- Actions for gestures, Quick menus and keys (Settings → Taps and gestures → Gesture manager).
function ChristianSongs:onDispatcherRegisterActions()
    Dispatcher:registerAction("christiansongs_page", {
        category = "none", event = "ChristianSongsPage", title = _("Christian Songs: songs"), general = true,
    })
    Dispatcher:registerAction("christiansongs_search", {
        category = "none", event = "ChristianSongsSearch", title = _("Christian Songs: search songs"), general = true,
    })
    Dispatcher:registerAction("christiansongs_favourites", {
        category = "none", event = "ChristianSongsFavourites", title = _("Christian Songs: favourites"), general = true,
    })
    Dispatcher:registerAction("christiansongs_recent", {
        category = "none", event = "ChristianSongsRecent", title = _("Christian Songs: recently viewed"), general = true,
    })
    Dispatcher:registerAction("christiansongs_update", {
        category = "none", event = "ChristianSongsUpdate", title = _("Christian Songs: check for updates"), general = true,
    })
end

function ChristianSongs:onChristianSongsPage()
    self:showPage()
    return true
end

function ChristianSongs:onChristianSongsSearch()
    self:showSearch()
    return true
end

function ChristianSongs:onChristianSongsFavourites()
    self:showPage("fav")
    return true
end

function ChristianSongs:onChristianSongsRecent()
    self:showPage("recent")
    return true
end

function ChristianSongs:onChristianSongsUpdate()
    self:checkForUpdates()
    return true
end

-- Load the song index on first use. If there is no store yet, import songs.zip.
function ChristianSongs:load()
    if self.searcher then return true end
    local ok, manifest = pcall(dofile, self.dir .. "/store/manifest.lua")
    if ok and (manifest.store_version or 1) < SongStore.STORE_VERSION and self:hasFile(self.dir .. "/songs.zip") then
        ok = false -- built by an older plugin: rebuild from songs.zip
    end
    if not ok then
        if self:hasFile(self.dir .. "/songs.zip") then
            return self:importZip(function() self:load() end)
        end
        UIManager:show(InfoMessage:new{ text = T(_([[No songs yet.

Use Christian Songs → Check for updates (needs Wi-Fi), or copy songs.zip from
%1
into koreader/christiansongs/ on this device.]]), SONGS_URL) })
        return false
    end
    local ok_r, rules = pcall(dofile, self.dir .. "/store/rules.lua")
    local ok_i, index = pcall(dofile, self.dir .. "/store/index.lua")
    if not (ok_r and ok_i) then
        logger.warn("christiansongs: cannot load store", rules, index)
        UIManager:show(InfoMessage:new{ text = _("The songs could not be loaded. Try Check for updates.") })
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

-- ---------------------------------------------------------------- updates

function ChristianSongs:pluginVersion()
    local ok, meta = pcall(dofile, self.path .. "/_meta.lua")
    return ok and meta.version or "0"
end

-- "v1.10.2" -> {1, 10, 2}; true when a is newer than b
local function newer(a, b)
    local function parts(v)
        local t = {}
        for n in tostring(v):gmatch("%d+") do t[#t + 1] = tonumber(n) end
        return t
    end
    local x, y = parts(a), parts(b)
    for i = 1, math.max(#x, #y) do
        if (x[i] or 0) ~= (y[i] or 0) then return (x[i] or 0) > (y[i] or 0) end
    end
    return false
end
ChristianSongs.newer = newer

-- GET url into a file (sink_path) or a string. Returns body-or-true, or nil, error.
function ChristianSongs:httpGet(url, sink_path)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    local chunks = {}
    local sink = sink_path and ltn12.sink.file(io.open(sink_path, "wb")) or ltn12.sink.table(chunks)
    socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
    local code, _headers, status = socket.skip(1, http.request{
        url = url,
        headers = { ["Accept-Encoding"] = "identity", ["Accept"] = "application/vnd.github+json" },
        sink = sink,
    })
    socketutil:reset_timeout()
    if code ~= 200 then return nil, tostring(status or code) end
    return sink_path and true or table.concat(chunks)
end

-- latest GitHub release of a repo: { tag = "v1.1", assets = { [name] = url } }
function ChristianSongs:latestRelease(repo)
    local body, err = self:httpGet((self.settings.api_base or GITHUB_API) .. repo .. "/releases/latest")
    if not body then return nil, err end
    local ok, data = pcall(require("rapidjson").decode, body)
    if not ok or type(data) ~= "table" or not data.tag_name then return nil, "unexpected reply" end
    local assets = {}
    for _, a in ipairs(data.assets or {}) do assets[a.name] = a.browser_download_url end
    return { tag = data.tag_name, assets = assets }
end

function ChristianSongs:checkForUpdates()
    local NetworkMgr = require("ui/network/manager")
    NetworkMgr:runWhenOnline(function()
        local lfs = require("libs/libkoreader-lfs")
        lfs.mkdir(self.dir)
        local msg = InfoMessage:new{ text = _("Checking for updates…") }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local songs_rel = self:latestRelease(SONGS_REPO)
        local plugin_rel = self:latestRelease(PLUGIN_REPO)
        UIManager:close(msg)

        -- songs: download when the release changed (or when there is no store yet)
        local have_store = self:hasFile(self.dir .. "/store/manifest.lua")
        local songs_note
        if songs_rel and have_store and songs_rel.tag == self.settings.songs_tag then
            songs_note = _("Songs are up to date.")
        else
            local url = songs_rel and songs_rel.assets["songs.zip"] or SONGS_URL
            local dl = InfoMessage:new{ text = _("Downloading songs…") }
            UIManager:show(dl)
            UIManager:forceRePaint()
            local tmp = self.dir .. "/songs.zip.part"
            local ok, err = self:httpGet(url, tmp)
            UIManager:close(dl)
            if ok then
                os.rename(tmp, self.dir .. "/songs.zip")
                if self:importZip() and songs_rel then
                    self.settings.songs_tag = songs_rel.tag
                    self:saveSettings()
                end
                if self.page and self.page_state then self:showPage(self.page_state.tab, self.page_state.query, self.page_state.group) end
            else
                os.remove(tmp)
                songs_note = T(_("Could not download songs: %1"), err)
            end
        end

        -- plugin: offer the newer version
        local mine = self:pluginVersion()
        if plugin_rel and newer(plugin_rel.tag, mine) and plugin_rel.assets["christiansongs.koplugin.zip"] then
            local ConfirmBox = require("ui/widget/confirmbox")
            UIManager:show(ConfirmBox:new{
                text = T(_("Christian Songs %1 is available (you have %2). Update now?"), plugin_rel.tag, mine),
                ok_text = _("Update"),
                ok_callback = function()
                    self:updatePlugin(plugin_rel.assets["christiansongs.koplugin.zip"], plugin_rel.tag)
                end,
            })
        elseif songs_note then
            UIManager:show(InfoMessage:new{
                text = songs_note .. "\n" .. T(_("Christian Songs %1 is the latest version."), mine),
                timeout = 4,
            })
        end
    end)
end

-- download christiansongs.koplugin.zip and replace this plugin's files
function ChristianSongs:updatePlugin(url, tag)
    local lfs = require("libs/libkoreader-lfs")
    local ffiutil = require("ffi/util")
    local util = require("util")
    local plugins_dir = self.path:gsub("/+$", ""):match("^(.*)/[^/]+$")
    local zip = self.dir .. "/plugin.zip"
    local function fail(err)
        UIManager:show(InfoMessage:new{ text = T(_("Could not update the plugin: %1"), tostring(err)) })
    end
    local ok, err = self:httpGet(url, zip)
    if not ok then os.remove(zip); return fail(err) end
    local new_dir = plugins_dir .. "/christiansongs.koplugin.new"
    ffiutil.purgeDir(new_dir)
    lfs.mkdir(new_dir)
    local Archiver = require("ffi/archiver")
    local arc = Archiver.Reader:new()
    if not arc:open(zip) then return fail(arc.err or "cannot open the download") end
    local count = 0
    for entry in arc:iterate() do
        local rel = entry.path:match("^christiansongs%.koplugin/(.+)$")
        if rel and entry.mode == "file" and not rel:find("..", 1, true) then
            local sub = rel:match("^(.*)/[^/]+$")
            if sub then util.makePath(new_dir .. "/" .. sub) end
            if arc:extractToPath(entry.path, new_dir .. "/" .. rel) then count = count + 1 end
        end
    end
    arc:close()
    os.remove(zip)
    if count == 0 or not self:hasFile(new_dir .. "/main.lua") then
        ffiutil.purgeDir(new_dir)
        return fail("the download has no plugin files")
    end
    local here = self.path:gsub("/+$", "")
    local old_dir = plugins_dir .. "/christiansongs.koplugin.old"
    ffiutil.purgeDir(old_dir)
    os.rename(here, old_dir)
    if not os.rename(new_dir, here) then
        os.rename(old_dir, here)
        return fail("cannot replace the plugin folder")
    end
    ffiutil.purgeDir(old_dir)
    UIManager:askForRestart(T(_("Christian Songs was updated to %1. Restart KOReader to use it."), tag))
end

function ChristianSongs:addToMainMenu(menu_items)
    menu_items.christiansongs = {
        text = _("Christian Songs"),
        sorting_hint = "search",
        sub_item_table = {
            {
                text = _("Songs"),
                callback = function() self:showPage() end,
            },
            {
                text = _("Search songs"),
                callback = function() self:showSearch() end,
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
                text = _("Check for updates"),
                callback = function() self:checkForUpdates() end,
                separator = true,
            },
            {
                text = _("About"),
                keep_menu_open = true,
                callback = function() self:showAbout() end,
            },
        },
    }
    -- cloud sync of favourites, before About
    local sub = menu_items.christiansongs.sub_item_table
    local about = table.remove(sub)
    for _i, item in ipairs(Sync.menuItems(self.ui, function() self:sync() end)) do sub[#sub + 1] = item end
    sub[#sub].separator = true
    sub[#sub + 1] = about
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
    self:showPage(nil, query)
end

-- Songs, a page of its own: the search box, and Favourites · Recent · All · Authors ·
-- Books · Albums · Topics as chips with icons (the last one is remembered); a search
-- shows its results on the page. Authors, Books, Albums and Topics list their names
-- (songs without one last), A–Z or most songs first; a name lists its songs.
local TABS = { { id = "fav", text = _("Favourites") }, { id = "recent", text = _("Recent") }, { id = "all", text = _("All") },
    { id = "authors", text = _("Authors") }, { id = "books", text = _("Books") }, { id = "albums", text = _("Albums") },
    { id = "topics", text = _("Topics") } }
local TAB_ICON = { fav = "star", recent = "recent", all = "all", authors = "authors", books = "books", albums = "albums", topics = "topics" }

local function book_name(b) return b:match("^(.-)%s*/") or b end
local function book_number(b) return tonumber(b:match("/%s*(%d+)")) end

-- a tab of names: the names of a song in it, how a name shows, the group of songs without one
local GROUPS = {
    authors = { names = function(e) return e.au end, none = _("No author") },
    books = { names = function(e)
        local out = {}
        for _, b in ipairs(e.b or {}) do out[#out + 1] = book_name(b) end
        return out
    end, none = _("No book") },
    albums = { names = function(e) return e.al end, none = _("No album") },
    topics = { names = function(e) return e.tg end, none = _("No topic"),
        label = function(t) return (t:gsub("%-", " "):gsub("^%l", string.upper)) end },
}

-- names in a natural order: "Vol. 2" before "Vol. 10"
local function natural(name) return (name:lower():gsub("%d+", function(n) return ("%08d"):format(tonumber(n)) end)) end

local function by_title(a, b) return (a.r or a.t):lower() < (b.r or b.t):lower() end

-- the names of a tab, each with its songs: { { name, songs }, … }, by name, "none" last
function ChristianSongs:groups(tab)
    local g, by, out = GROUPS[tab], {}, {}
    for _, e in ipairs(self.index) do
        local names = g.names(e) or {}
        if #names == 0 then names = { false } end
        for _, n in ipairs(names) do
            if not by[n] then by[n] = {}; out[#out + 1] = { name = n } end
            table.insert(by[n], e)
        end
    end
    for _, x in ipairs(out) do x.songs = by[x.name] end
    local most = self.settings.names_sort == "count"
    table.sort(out, function(a, b)
        if not a.name or not b.name then return b.name == false and a.name ~= false end
        if most and #a.songs ~= #b.songs then return #a.songs > #b.songs end
        return natural(a.name) < natural(b.name)
    end)
    return out
end

-- the songs of one name: a book's in its order, the rest by title
function ChristianSongs:groupSongs(tab, name)
    for _, x in ipairs(self:groups(tab)) do
        if x.name == name then
            local songs = { unpack(x.songs) }
            local function number(e)
                for _, b in ipairs(e.b or {}) do if book_name(b) == name then return book_number(b) end end
            end
            if tab == "books" and name then
                table.sort(songs, function(a, b) return (number(a) or 1e9) < (number(b) or 1e9) end)
            elseif tab == "albums" and name then -- in the order of their songbook numbers, else by title
                local function first(e) return e.b and e.b[1] and book_number(e.b[1]) or 1e9 end
                table.sort(songs, function(a, b)
                    if first(a) ~= first(b) then return first(a) < first(b) end
                    return by_title(a, b)
                end)
            else
                table.sort(songs, by_title)
            end
            return songs
        end
    end
    return {}
end

function ChristianSongs:tabChips()
    local out = {}
    for i, t in ipairs(TABS) do out[i] = { id = t.id, text = t.text, icon = self.path .. "/icons/" .. TAB_ICON[t.id] .. ".svg" } end
    return out
end

function ChristianSongs:groupLabel(tab, name)
    local g = GROUPS[tab]
    if not name then return g.none end
    return g.label and g.label(name) or name
end

function ChristianSongs:showPage(tab, query, group)
    if not self:load() then return end
    tab = tab or self.settings.page_tab or "fav"
    if tab == "all" or GROUPS[tab] or tab == "fav" or tab == "recent" then self.settings.page_tab = tab else tab = "fav" end
    self.page_state = { tab = tab, query = query, group = group }
    local entries, items, title
    if not query and GROUPS[tab] and group == nil then
        local groups = self:groups(tab)
        items = {}
        for _, x in ipairs(groups) do
            items[#items + 1] = { text = self:groupLabel(tab, x.name), mandatory = tostring(#x.songs),
                callback = function() self:showPage(tab, nil, x.name) end }
        end
        for _i, t in ipairs(TABS) do if t.id == tab then title = t.text .. "  ·  " .. #groups end end
    elseif not query and GROUPS[tab] then
        entries = self:groupSongs(tab, group)
    end
    if query then
        entries = self.searcher.search(query, 200)
    elseif tab == "fav" then
        entries = {}
        for _, id in ipairs(self:favouriteIds()) do entries[#entries + 1] = self.by_id[id] end
    elseif tab == "recent" then
        entries = {}
        for _, id in ipairs(self.settings.recent) do entries[#entries + 1] = self.by_id[id] end
    elseif tab == "all" then
        entries = {}
        for _, e in ipairs(self.index) do entries[#entries + 1] = e end
        table.sort(entries, by_title)
    end
    if entries then
        items = self:entryItems(entries, tab == "books" and not query and group or nil)
        title = (group ~= nil and not query) and self:groupLabel(tab, group or nil) or _("Songs")
        title = title .. "  ·  " .. #entries
    end
    if #items == 0 then
        items[1] = { text = query and T(_("No songs found for “%1”."), query)
            or tab == "fav" and _("No favourites yet: open a song and tap ☆.") or _("No songs here yet."), dim = true }
    end
    if self.page then UIManager:close(self.page) end
    local page
    page = Page:new{
        ui = self.ui,
        title = title,
        search = query, on_search = function(q) self.last_query = q; self:showPage(tab, q) end,
        actions = { { text = _("Update"), callback = function() self:checkForUpdates() end } },
        chips = self:tabChips(), chip = not query and tab or nil, on_chip = function(id) self:showPage(id) end,
        -- a list of names: A–Z, or most songs first
        chips_right = (not query and GROUPS[tab] and group == nil) and {
            text = _("A–Z"), icon = self.settings.names_sort == "count" and (self.path .. "/icons/most.svg") or nil,
            callback = function()
                self.settings.names_sort = self.settings.names_sort ~= "count" and "count" or nil
                self:saveSettings()
                self:showPage(tab)
            end } or nil,
        -- in a name's songs: the name, tapped to go back to the names
        more_chips = (group ~= nil and not query) and { { chips = { { id = "back", text = "‹  " .. self:groupLabel(tab, group or nil), always = true } },
            chip = "back", on_chip = function() self:showPage(tab) end } } or nil,
        -- Back: from a name's songs to the names, else closed
        on_back = (group ~= nil and not query) and function() self:showPage(tab) end or nil,
        items = items,
    }
    -- closed with its ✕: forget it, so nothing reopens it
    local close_page = page.onCloseWidget
    page.onCloseWidget = function(w) close_page(w); if self.page == page then self.page = nil end end
    self.page = page
    UIManager:show(page)
end

-- songs as page items; in_book: show that book's number (else the first book's)
function ChristianSongs:entryItems(entries, in_book)
    local items = {}
    for _, e in ipairs(entries) do
        local book
        for _, b in ipairs(e.b or {}) do
            if not in_book or book_name(b) == in_book then book = SongRender.short_book(b) end
            if book then break end
        end
        items[#items + 1] = {
            text = (e.r and e.r ~= e.t) and (e.t .. " · " .. e.r) or e.t,
            mandatory = book,
            callback = function() self:showSong(e.id) end,
        }
    end
    return items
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
    local viewer_ref = {}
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
                self.settings.favourites[id] = (not is_fav) and os.time() or nil -- when (for sync)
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
    if song.related then
        table.insert(buttons, {
            id = "related",
            text = _("Other versions"),
            callback = function() self:showRelated(song, viewer_ref) end,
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
    local header = SongRender.header(song)
    local viewer = SongViewer:new{
        title = (script == "rom" and song.title_rom) or song.title,
        title_multilines = true,
        subtitle = header ~= "" and header or nil,
        on_info = function() self:showDetails(song) end,
        extra_menu = function(close_menu) return self:screenMenu(song.id, close_menu) end,
        text = SongRender.render(song, {
            script = script, repeats = repeats, meaning = self:opt("show_meaning", true), glossary_title = _("Word meanings"),
        }),
        text_type = "christiansongs",
        text_types = { christiansongs = { monospace_font = false, font_size = 22, justified = false } },
        alignment = "left",
        buttons_table = { buttons },
    }
    viewer_ref.viewer = viewer
    self.viewer = viewer
    Page.passActions(viewer, self.ui) -- (a gesture or the Launcher while a song is open)
    -- back on the Songs page, Favourites and Recent show what changed
    local close_widget = viewer.onCloseWidget
    viewer.onCloseWidget = function(v)
        if close_widget then close_widget(v) end
        local st = self.page_state
        if self.page and st and not st.query and (st.tab == "fav" or st.tab == "recent") then
            UIManager:nextTick(function() if self.page then self:showPage(st.tab) end end)
        end
    end
    UIManager:show(viewer)
end

function ChristianSongs:showDetails(song)
    UIManager:show(TextViewer:new{ title = song.title, justified = false, text = SongRender.details(song, {
        ["Title"] = _("Title"), ["Also known as"] = _("Also known as"), ["Written by"] = _("Written by"),
        ["Translated by"] = _("Translated by"), ["Sung by"] = _("Sung by"), ["Songbooks"] = _("Songbooks"),
        ["Tune"] = _("Tune"), ["Scripture"] = _("Scripture"), ["Copyright"] = _("Copyright"), ["Song ID"] = _("Song ID"),
    }) })
end

-- Rows for the song's menu (top left), after the font settings.
function ChristianSongs:screenMenu(id, close_menu)
    local rows = {}
    local function row(text, fn)
        rows[#rows + 1] = { { text = text, align = "left", callback = function()
            close_menu(); fn() end } }
    end
    if Device:hasFrontlight() then row(_("Brightness"), function() Device:showLightDialog() end) end
    row(_("Rotate screen"), function() self:rotate(id) end)
    return rows
end

-- Rotate by 90° as KOReader's own gesture does, then lay our windows out again.
function ChristianSongs:rotate(id)
    if self.viewer then UIManager:close(self.viewer) end
    local page_open = self.page ~= nil
    if page_open then UIManager:close(self.page); self.page = nil end
    self.ui:handleEvent(Event:new("IterateRotation"))
    UIManager:nextTick(function()
        if page_open then
            local st = self.page_state or {}
            self:showPage(st.tab, st.query, st.group)
        end
        if id then self:showSong(id) end
    end)
end

local LANG_NAMES = { ta = "தமிழ்", en = "English" }
local KIND_NAMES = { original = _("Original"), translation = _("Translation"), variant = _("Another version") }

-- The songs this one is linked to (its original, translations, other versions).
function ChristianSongs:showRelated(song, viewer_ref)
    if not self:load() then return end
    local items, menu = {}, nil
    for _, r in ipairs(song.related or {}) do
        local e = self.by_id[r.id]
        if e then
            local lang = LANG_NAMES[e.lg or ""] or e.lg or ""
            items[#items + 1] = {
                text = T("%1 · %2", KIND_NAMES[r.k] or r.k, (e.r and e.r ~= e.t) and (e.t .. " · " .. e.r) or e.t),
                mandatory = lang,
                callback = function()
                    UIManager:close(menu)
                    if viewer_ref.viewer then UIManager:close(viewer_ref.viewer) end
                    self:showSong(r.id)
                end,
            }
        end
    end
    if #items == 0 then return end
    menu = Menu:new{
        title = _("Other versions"),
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
