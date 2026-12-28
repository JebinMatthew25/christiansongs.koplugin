--[[--
Song search: title, any lyric line, a line across line breaks, author, or a
book number ("123", "JJ 123", "OCS-00176"). Both the query and the song keys
are search keys (see christiansongs_keys.lua), so Tanglish spellings and Tamil script all match.
--]]--

local M = {}

-- " w1%a* w2%a* w3": each query word starts a word, in order, next to each other
local function word_pattern(words)
    local parts = {}
    for i, w in ipairs(words) do
        parts[#parts + 1] = (i == 1 and " " or "%a* ") .. w
    end
    return table.concat(parts)
end

local function has(key, pat)
    return key and key ~= "" and (" " .. key .. " "):find(pat) ~= nil
end

local function plain_find(hay, needle)
    return hay and needle ~= "" and hay:lower():find(needle, 1, true) ~= nil
end

local function initials(name)
    local t = {}
    for w in name:gmatch("%S+") do
        local c = w:sub(1, 1)
        if c:match("%a") then t[#t + 1] = c:lower() end
    end
    return table.concat(t)
end

-- "Jebathoatta Jeyageethanggal / 123" -> "Jebathoatta Jeyageethanggal", "123"
local function split_book(b)
    local name, no = b:match("^(.-)%s+/%s+(%S+)%s*$")
    return name or b, no
end
M.split_book = split_book

function M.new(index, key)
    local self = { index = index, key = key }

    -- precompute author keys and space-free keys once
    for _, e in ipairs(index) do
        e.st = (e.kt or ""):gsub(" ", "")
        e.sl = (e.kl or ""):gsub(" ", "")
        if e.ar and not e.kar then
            local ks = {}
            for _, a in ipairs(e.ar) do ks[#ks + 1] = key(a) end
            e.kar = table.concat(ks, " | ")
        end
    end

    -- is this text the start of a book name or its initials ("JJ", "TAC", "jebathoatta")?
    local function is_book_name(text)
        local tp = text:lower():gsub("%s+", "")
        local kt = key(text):gsub(" ", "")
        if tp == "" then return false end
        for _, e in ipairs(index) do
            for _, b in ipairs(e.b or {}) do
                local name = split_book(b)
                if initials(name):sub(1, #tp) == tp then return true end
                if #kt >= 3 and key(name):gsub(" ", ""):sub(1, #kt) == kt then return true end
            end
        end
        return false
    end

    local function score_numbers(e, text_part, number)
        local best = 0
        if text_part == "" or text_part:lower() == "ocs" then
            local idn = tonumber((e.id or ""):match("(%d+)$"))
            if idn and idn == tonumber(number) then best = 95 end
        end
        for _, b in ipairs(e.b or {}) do
            local name, no = split_book(b)
            if no and no:lower() == number:lower() then
                if text_part == "" then
                    best = math.max(best, 80)
                else
                    local tp = text_part:lower():gsub("%s+", "")
                    local kn, kt = key(name):gsub(" ", ""), key(text_part):gsub(" ", "")
                    if initials(name):sub(1, #tp) == tp or (kt ~= "" and kn:sub(1, #kt) == kt) then
                        best = math.max(best, 98)
                    end
                end
            end
        end
        return best
    end

    function self.search(query, limit)
        query = (query or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if query == "" then return {} end
        local results = {}
        -- book / id numbers: "123", "JJ 123", "OCS-00176", "TAC 45a"
        local text_part, number = query:match("^(.-)[%s%-#/]*(%d+%a?)$")
        local words = {}
        local text = query
        if number then
            -- "JJ 123": the letters name a book, they are not lyrics
            text = #key(text_part):gsub(" ", "") >= 3 and text_part or ""
        end
        for w in key(text):gmatch("%S+") do words[#words + 1] = w end
        local pat = #words > 0 and word_pattern(words) or nil
        local squashed = table.concat(words)
        if #squashed < 5 then squashed = nil end
        -- "JJ 123" names a book: if any book matches, don't also search the lyrics
        if number and pat and is_book_name(text_part) then pat = nil; squashed = nil end
        local plain = query:lower()

        for _, e in ipairs(index) do
            local s = 0
            if number then s = score_numbers(e, text_part, number) end
            if pat then
                local m = 0
                if has(e.kt, pat) then m = 100
                elseif squashed and e.st:find(squashed, 1, true) then m = 95  -- "ummai pola" / "ummaipoala"
                elseif has(e.kf, pat) then m = 85
                elseif has(e.kc, pat) then m = 75
                elseif has(e.kl, pat) then m = 60
                elseif squashed and e.sl:find(squashed, 1, true) then m = 55
                elseif has(e.ka, pat) then m = 45
                elseif has(e.kar, pat) then m = 40
                end
                if m > 0 then
                    -- the exact text typed ranks above a phonetic match
                    if plain_find(e.t, plain) or plain_find(e.r, plain) then m = m + 15
                    elseif #plain >= 4 and plain_find(e.p, plain) then m = m + 8 end
                    -- query starts the title
                    if has(e.kt, " " .. words[1]) and (" " .. e.kt):find(pat, 1) == 1 then m = m + 5 end
                end
                s = math.max(s, m)
            end
            if s > 0 then results[#results + 1] = { entry = e, score = s } end
        end
        table.sort(results, function(a, b)
            if a.score ~= b.score then return a.score > b.score end
            return (a.entry.r or a.entry.t):lower() < (b.entry.r or b.entry.t):lower()
        end)
        local out = {}
        for i = 1, math.min(#results, limit or 200) do out[i] = results[i].entry end
        return out, results
    end

    return self
end

return M
