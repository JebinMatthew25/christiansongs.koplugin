--[[--
Song layout for the viewer.

    header(song)        the line under the title: the authors
    details(song)       the rest (other titles, songbooks, tune, ID …), for "Song details"
    render(song, opts)  the lyrics:
        opts.script   "orig" (default) | "rom" | "both"   which lines to show
        opts.repeats  true (default): repeated parts in full; false: the chorus sung again
                      becomes "(chorus)" at the end of the line before it, other
                      repeated parts a one-line reminder
        opts.meaning  show "=" meaning lines, and the glossary (word meanings) at the end
        opts.glossary_title  heading for the glossary (default "Word meanings")

Layout: verses are numbered (1. 2. …), the chorus is indented, other parts show their
label only when they have one (Bridge, Spoken…).
--]]--

local M = {}

local CHORUS = "      "       -- chorus indent
local SUB = "  "              -- extra indent for romanized / meaning lines under a line
local CHORUS_MARK = "  (chorus)"  -- with repeats off, added where the chorus is sung again
local LABELS = { p = "Pre-chorus", b = "Bridge", i = "Intro", e = "Ending" }

-- "Jebathoatta Jeyageethanggal / 71" -> "JJ 71"; "TAC Song Book / 522" -> "TAC 522".
-- Albums ("… Vol. 3", no number) are left out.
function M.short_book(b)
    local name, no = b:match("^(.-)%s+/%s+(%S+)%s*$")
    if not no then return nil end
    for w in name:gmatch("%S+") do
        if w:match("^%u%u+$") then return w .. " " .. no end
    end
    local t = {}
    for w in name:gmatch("%a+") do t[#t + 1] = w:sub(1, 1):upper() end
    return table.concat(t) .. " " .. no
end

-- The line under the title: the authors only ("" when none are known).
function M.header(song)
    local names = {}
    for _, a in ipairs(song.authors or {}) do names[#names + 1] = (a:gsub(" %(.*$", "")) end
    return table.concat(names, ", ")
end

-- Everything else we know about the song, for "Song details": a line per fact.
function M.details(song, labels)
    labels = labels or {}
    local out = {}
    local function add(label, v)
        if type(v) == "table" then v = #v > 0 and table.concat(v, "\n") or nil end
        if v and v ~= "" then out[#out + 1] = (labels[label] or label) .. "\n" .. v .. "\n" end
    end
    add("Title", song.title_rom and song.title_rom ~= song.title and (song.title .. "\n" .. song.title_rom) or song.title)
    add("Also known as", song.aka)
    add("Written by", song.authors)
    add("Translated by", song.translators)
    add("Sung by", song.artists)
    add("Songbooks", song.books)
    add("Tune", song.tune)
    add("Scripture", song.scripture)
    if song.copyright then add("Copyright", "© " .. song.copyright:gsub("^©%s*", "")) end
    add("Song ID", song.id)
    return (table.concat(out, "\n"):gsub("\n+$", ""))
end

function M.render(song, opts)
    opts = opts or {}
    local script = opts.script or "orig"
    local repeats = opts.repeats ~= false
    local out = {}
    local function add(s) out[#out + 1] = s end

    for _, sec in ipairs(song.sections or {}) do
        local code = sec.n:sub(1, 1)
        local num = tonumber(sec.n:sub(2)) or 1
        local vnum = num .. ". "
        local indent = code == "c" and CHORUS or (code == "v" and string.rep(" ", #vnum) or "")
        if code == "o" and not sec.l then indent = "   " end  -- unlabeled part: usually the rest of a verse
        local label = sec.l or LABELS[code]
        local ls = sec.ls or {}
        if sec.rc and not repeats and code == "c" and #out > 0 and out[#out] == "" then
            -- the chorus again: mark the end of the part before it instead of a new line
            local last = #out - 1
            if out[last] and not out[last]:find(CHORUS_MARK, 1, true) then
                out[last] = out[last] .. CHORUS_MARK .. (sec.x and ("  ×" .. sec.x) or "")
            end
        elseif sec.rc and not repeats then
            -- any other part sung again: one-line reminder
            local first = ls[1]
            if first then
                local t = (script == "rom" and first.r) or first.t
                local prefix = code == "v" and vnum or indent
                add(prefix .. t .. " …" .. (sec.x and ("  ×" .. sec.x) or ""))
                add("")
            end
        else
            if label and code ~= "c" and code ~= "v" then add(label) end
            for i, l in ipairs(ls) do
                local main = (script == "rom" and l.r) or l.t
                local prefix = indent
                if code == "v" and i == 1 then prefix = vnum end
                local tail = ""
                if l.x then tail = tail .. "  ×" .. l.x end
                if i == 1 and sec.x then tail = tail .. "  (×" .. sec.x .. ")" end
                add(prefix .. main .. tail)
                local sub = indent .. SUB
                if script == "both" and l.r then add(sub .. l.r) end
                if opts.meaning and l.m then
                    for _, lang in ipairs(opts.meaning_langs or { "en", "ta" }) do
                        if l.m[lang] then add(sub .. "= " .. l.m[lang]) end
                    end
                end
            end
            add("")
        end
    end
    if opts.meaning and song.glossary and #song.glossary > 0 then
        -- the book's meanings of hard words: "word – meaning"
        add(opts.glossary_title or "Word meanings")
        for _, g in ipairs(song.glossary) do
            if g.word and g.meaning then add(SUB .. g.word .. " – " .. g.meaning) end
        end
        add("")
    end
    if song.copyright then add("© " .. song.copyright:gsub("^©%s*", "")) end
    while out[#out] == "" do out[#out] = nil end
    return table.concat(out, "\n")
end

return M
