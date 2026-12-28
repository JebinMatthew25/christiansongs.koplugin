--[[--
Search keys: the same steps as tools/search_keys.py in open-christian-songs.
The rules come with the songs (search_rules in songs.json), so the app and the
song collection always agree.
--]]--

local M = {}

local function utf8_chars(s)
    local t = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        t[#t + 1] = ch
    end
    return t
end

function M.new(rules)
    local V, S, C, VIRAMA = rules.vowels, rules.signs, rules.consonants, rules.virama
    local R = rules.replacements

    return function(s)
        if not s or s == "" then return "" end
        -- Tamil letters -> rough Latin
        local ch, out, i = utf8_chars(s), {}, 1
        while i <= #ch do
            local c, nx = ch[i], ch[i + 1]
            local cons = C[c]
            if cons ~= nil then
                if nx == VIRAMA then
                    out[#out + 1] = cons; i = i + 2
                elseif nx and S[nx] then
                    out[#out + 1] = cons .. S[nx]; i = i + 2
                else
                    out[#out + 1] = cons .. "a"; i = i + 1
                end
            else
                out[#out + 1] = V[c] or c; i = i + 1
            end
        end
        local x = table.concat(out):lower():gsub("[^a-z ]", " ")
        for _, r in ipairs(R) do
            x = x:gsub(r[1], r[2])
        end
        -- doubles: aa -> a, nn -> n
        local d, prev = {}, nil
        for j = 1, #x do
            local b = x:sub(j, j)
            if b ~= prev then d[#d + 1] = b end
            prev = b
        end
        x = table.concat(d)
        local words = {}
        for w in x:gmatch("%S+") do
            if w:sub(1, 3) == "iye" then
                w = "ye" .. w:sub(4)
            elseif w:sub(1, 2) == "ie" then
                w = "ye" .. w:sub(3)
            end
            if w:sub(1, 3) == "esu" then w = "y" .. w end
            words[#words + 1] = w
        end
        return table.concat(words, " ")
    end
end

return M
