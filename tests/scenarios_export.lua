-- Session export (Export.lua): CRC-32, the TALOD-SESSION v1 bundle with its
-- TALOD-ATT v1 blocks and the optional TALOD-CHAT v1 block, every limit and
-- clamp, re-exports giving the same bytes, the receipt check (TIS-RCPT v2),
-- and the Groups side (submitted flag, marks, bench, byte cap, store v3).
--
-- The receiving side refuses a whole bundle on one broken rule, so the
-- expected texts here are written out by hand and every bundle is also run
-- through TestValidate below: a second, separate copy of the receiving
-- side's strict rules with its own CRC-32, so a slip shared by the writer and
-- Export.Validate does not pass unseen.
local scenarios, T = ...
local check, boot = T.check, T.boot

local NOW = 1800000000
local TWO32 = 4294967296

---------------------------------------------------------------------------
-- An independent CRC-32 (bit by bit through a plain XOR, table built here)
---------------------------------------------------------------------------
local function xor32(a, b)
    local r, p = 0, 1
    for _ = 1, 32 do
        local x, y = a % 2, b % 2
        if x ~= y then r = r + p end
        a, b, p = (a - x) / 2, (b - y) / 2, p * 2
    end
    return r
end

local CRC_TABLE = {}
for i = 0, 255 do
    local c = i
    for _ = 1, 8 do
        if c % 2 == 1 then c = xor32((c - 1) / 2, 3988292384) else c = c / 2 end
    end
    CRC_TABLE[i] = c
end

local function TestCrc(s)
    local crc = TWO32 - 1
    for i = 1, #s do
        local idx = xor32(crc % 256, s:byte(i))
        crc = xor32(CRC_TABLE[idx], math.floor(crc / 256))
    end
    crc = (TWO32 - 1) - crc
    return string.format("%04x%04x", math.floor(crc / 65536), crc % 65536)
end

---------------------------------------------------------------------------
-- The receiving side's strict rules, written apart from Export.Validate
---------------------------------------------------------------------------
local BOM = "\239\187\191"

local function fields(line)
    local out, pos = {}, 1
    while true do
        local e = line:find("^", pos, true)
        if not e then out[#out + 1] = line:sub(pos) return out end
        out[#out + 1] = line:sub(pos, e - 1)
        pos = e + 1
    end
end

-- Characters of clean text (strict UTF-8, no C0 / DEL / C1, no "^" or "|"); nil otherwise.
local function chars(s)
    if type(s) ~= "string" then return nil end
    local i, n, len = 1, 0, #s
    while i <= len do
        local c = s:byte(i)
        local need, lo, hi = 0, 0x80, 0xBF
        if c < 0x80 then
            if c < 32 or c == 127 or c == 94 or c == 124 then return nil end
        elseif c >= 0xC2 and c <= 0xDF then
            need = 1
            if c == 0xC2 and (s:byte(i + 1) or 0) <= 0x9F then return nil end
        elseif c >= 0xE0 and c <= 0xEF then
            need = 2
            if c == 0xE0 then lo = 0xA0 elseif c == 0xED then hi = 0x9F end
        elseif c >= 0xF0 and c <= 0xF4 then
            need = 3
            if c == 0xF0 then lo = 0x90 elseif c == 0xF4 then hi = 0x8F end
        else
            return nil
        end
        for k = 1, need do
            local b = s:byte(i + k)
            local l, h = 0x80, 0xBF
            if k == 1 then l, h = lo, hi end
            if not b or b < l or b > h then return nil end
        end
        i, n = i + need + 1, n + 1
    end
    return n
end

local function text(v, min, max)
    local n = chars(v)
    return n ~= nil and n >= min and n <= max
end

local function num(v)
    if type(v) ~= "string" or not v:match("^%d+$") or #v > 10 then return nil end
    if #v > 1 and v:sub(1, 1) == "0" then return nil end
    return tonumber(v)
end

local function name(v)
    local n = chars(v)
    if not n or n > 40 then return false end
    local a, b = v:match("^([^ ]+) ([^ ]+)$")
    if not a then a = v:match("^[^ ]+$") end
    if not a then return false end
    for _, part in ipairs({ a, b }) do
        if part:find("[%z\1-\64\91-\96\123-\127]") then return false end
    end
    local first = chars(a)
    return first >= 2 and first <= 12
end

local function realm(v)
    local n = chars(v)
    return n ~= nil and n >= 1 and n <= 32 and v:sub(1, 1) ~= " " and v:sub(-1) ~= " "
end

local function class(v) return type(v) == "string" and #v <= 20 and v:match("^[A-Z]+$") ~= nil end

local MARK_ORDER = { BENCH = 1, LATE = 2, EARLY = 3 }
local function marks(v)
    if v == "" then return true end
    local last = 0
    for t in (v .. ","):gmatch("([^,]*),") do
        local r = MARK_ORDER[t]
        if not r or r <= last then return false end
        last = r
    end
    return true
end

local CHAT_ORDER = { K = 1, S = 2, P = 3, C = 4, H = 5, M = 6 }
local CHAT_COUNT = { K = 3, S = 3, P = 4, C = 5, H = 4, M = 11 }
local ITYPES = { none = true, party = true, raid = true, pvp = true, arena = true, scenario = true }
local MKIND = { join = true, leave = true, kick = true, promote = true, demote = true, motd = true, rankperm = true }
local MSRC = { sys = true, diff = true, log = true }

local function nameRealmOrEmpty(n, r)
    if n == "" and r == "" then return true end
    return name(n) and realm(r)
end

-- true, or false and why.
local function TestValidate(t, L)
    local SESSION, ATT, CHAT = "TALOD-SESSION^1", "TALOD-ATT^1", "TALOD-CHAT^1"
    if type(t) ~= "string" then return false, "no text" end
    if #t > L.bundleBytes then return false, "bundle bytes" end
    if t:sub(1, 3) == BOM then return false, "bom" end
    local lines = {}
    for l in t:gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
    if t:sub(-1) ~= "\n" then return false, "no final LF" end
    for _, l in ipairs(lines) do
        if #l > L.lineBytes then return false, "line bytes" end
        if not chars((l:gsub("%^", " "))) then return false, "characters" end
    end
    if lines[1] ~= SESSION then return false, "session header" end
    local g = lines[2] and fields(lines[2])
    if not g or #g ~= 6 or g[1] ~= "G" then return false, "G" end
    if not text(g[2], 0, 32) or not realm(g[3]) or not name(g[4]) or not realm(g[5]) then return false, "G fields" end
    if not g[6]:match("^[0-9A-Za-z%.%-]+$") or #g[6] > 20 then return false, "G version" end

    local i, blocks, last = 3, 0, nil
    while lines[i] == ATT do
        local bytes = #lines[i] + 1
        local e = lines[i + 1] and fields(lines[i + 1])
        if not e or #e ~= 8 or e[1] ~= "E" then return false, "E" end
        local st, en = num(e[3]), num(e[4])
        if not text(e[2], 1, 80) or not st or not en or st >= en or en - st > L.span then return false, "E times" end
        if st < 1704067200 then return false, "E before 2024" end
        if last and st <= last then return false, "block order" end
        last = st
        if not text(e[5], 0, 64) or not ITYPES[e[6]] or e[7] ~= g[4] or e[8] ~= g[5] then return false, "E fields" end
        bytes = bytes + #lines[i + 1] + 1
        i = i + 2
        -- TC10 D-1503: one optional V^event^<flaggedUnix> line after E, inside the span.
        if lines[i] and lines[i]:sub(1, 2) == "V^" then
            local v = fields(lines[i])
            local at = #v == 3 and v[2] == "event" and num(v[3])
            if not at or at < st or at > en then return false, "V" end
            bytes = bytes + #lines[i] + 1
            i = i + 1
        end
        local r, b, who, self = 0, 0, {}, false
        while lines[i] and lines[i]:sub(1, 2) == "R^" do
            local f = fields(lines[i])
            if #f ~= 13 then return false, "R count of fields" end
            local lvl, sg, j, l, secs = num(f[5]), num(f[8]), num(f[9]), num(f[10]), num(f[11])
            if not name(f[2]) or not realm(f[3]) or not class(f[4]) then return false, "R who" end
            if not lvl or lvl < 1 or lvl > 99 or not sg or sg > 8 then return false, "R level / subgroup" end
            if not text(f[6], 0, 32) or not text(f[7], 0, 32) or (f[6] == "" and f[7] ~= "") then return false, "R guild" end
            if not j or not l or not secs or j < st or l < j or l > en or secs > l - j then return false, "R times" end
            if not marks(f[12]) or not text(f[13], 0, 80) then return false, "R marks / note" end
            if who[(f[2] .. "-" .. f[3]):lower()] then return false, "R twice" end
            who[(f[2] .. "-" .. f[3]):lower()] = true
            if f[2] == g[4] and f[3] == g[5] then self = true end
            r, bytes, i = r + 1, bytes + #lines[i] + 1, i + 1
        end
        while lines[i] and lines[i]:sub(1, 2) == "B^" do
            local f = fields(lines[i])
            if #f ~= 4 or not name(f[2]) or not realm(f[3]) or not text(f[4], 0, 80) then return false, "B" end
            if who[(f[2] .. "-" .. f[3]):lower()] then return false, "B listed twice" end
            who[(f[2] .. "-" .. f[3]):lower()] = true
            b, bytes, i = b + 1, bytes + #lines[i] + 1, i + 1
        end
        if r < 1 or r > L.rLines or b > L.bLines then return false, "R / B count" end
        if not self then return false, "no exporter line" end
        if bytes > L.blockBytes then return false, "block bytes" end
        blocks = blocks + 1
        if blocks > L.blocks then return false, "blocks" end
    end

    local chat = false
    if lines[i] == CHAT then
        chat = true
        local x = lines[i + 1] and fields(lines[i + 1])
        if not x or #x ~= 5 or x[1] ~= "X" then return false, "X" end
        local from, to = num(x[3]), num(x[4])
        if not num(x[2]) or not num(x[5]) or not from or not to or from >= to then return false, "X fields" end
        if num(x[2]) > 2147483647 or num(x[5]) > 2147483647 or from < 1704067200 then return false, "X bounds" end
        i = i + 2
        local kind, rows, spans, lastT = 0, 0, {}, {}
        while lines[i] and CHAT_ORDER[lines[i]:sub(1, 1)] and lines[i]:sub(2, 2) == "^" do
            local k = lines[i]:sub(1, 1)
            local f = fields(lines[i])
            if #f ~= CHAT_COUNT[k] then return false, k .. " fields" end
            if CHAT_ORDER[k] < kind then return false, "chat order" end
            kind = CHAT_ORDER[k]
            local t0
            if k == "K" then
                if not num(f[2]) or not text(f[3], 0, 32) then return false, "K" end
            elseif k == "S" then
                local a, z = num(f[2]), num(f[3])
                if not a or not z or a >= z then return false, "S" end
                if spans[#spans] and a < spans[#spans][2] then return false, "S overlap" end
                spans[#spans + 1] = { a, z }
                t0 = a
            elseif k == "P" then
                t0 = num(f[2])
                if not t0 or t0 % 3600 ~= 0 or not name(f[3]) or not realm(f[4]) then return false, "P" end
                local inside = false
                for _, sp in ipairs(spans) do if t0 + 3599 >= sp[1] and t0 <= sp[2] then inside = true end end
                if not inside then return false, "P span" end
            elseif k == "C" then
                t0 = num(f[2])
                if not t0 or not nameRealmOrEmpty(f[3], f[4]) or not text(f[5], 1, 255) then return false, "C" end
                local inside = false
                for _, sp in ipairs(spans) do if t0 >= sp[1] and t0 <= sp[2] then inside = true end end
                if not inside then return false, "C span" end
            elseif k == "H" then
                local a, z, n = num(f[2]), num(f[3]), num(f[4])
                if not a or not z or a > z or not n or n < 1 then return false, "H" end
                if z - a > 3600 or n > 100000 then return false, "H bounds" end
                t0 = a
            else
                local lo, hi = num(f[2]), num(f[3])
                if not lo or not hi or lo > hi or not MKIND[f[4]] or not MSRC[f[5]] then return false, "M" end
                if not nameRealmOrEmpty(f[6], f[7]) or not nameRealmOrEmpty(f[8], f[9]) then return false, "M names" end
                for _, rk in ipairs({ f[10], f[11] }) do
                    if rk ~= "" and (not num(rk) or num(rk) > 9) then return false, "M rank" end
                end
                t0 = lo
            end
            if t0 then
                if t0 < 1704067200 then return false, k .. " before 2024" end
                if lastT[k] and t0 < lastT[k] then return false, k .. " time order" end
                lastT[k] = t0
            end
            rows, i = rows + 1, i + 1
        end
        if rows < 1 or rows > L.chatRows then return false, "chat rows" end
    end
    if blocks == 0 and not chat then return false, "empty bundle" end
    local en = lines[i] and fields(lines[i])
    if not en or #en ~= 3 or en[1] ~= "END" then return false, "END" end
    if lines[i + 1] ~= nil then return false, "after END" end
    local count = num(en[2])
    if not count or count ~= i - 2 or count > L.rowCount then return false, "rowCount" end
    local body = table.concat(lines, "\n", 1, i - 1) .. "\n"
    if TestCrc(body) ~= en[3] then return false, "crc" end
    return true
end

---------------------------------------------------------------------------
-- Setup and records
---------------------------------------------------------------------------
-- Server time runs 125 s ahead of the client: the stored offset is 120 (whole minutes).
local function setup(opts)
    MOCK.now = NOW
    GetServerTime = function() return time() + 125 end
    MOCK.guild = { name = "Brave Souls", rankName = "Officer", rankIndex = 1, ranks = { [0] = "Guild Master", [1] = "Officer" },
        roster = {} }
    return boot(11509, opts)
end

local function ver(ns)
    local v = tostring(ns.VERSION or ""):gsub("[^0-9A-Za-z%.%-]", "")
    if v == "" then v = "0" end
    return v:sub(1, 20)
end

local function gLine(ns) return "G^Brave Souls^Mockrealm^Tester^Mockrealm^" .. ver(ns) end

local function mem(key, cls, lvl, join, left, secs, extra)
    local m = { key = key, cls = cls, lvl = lvl, join = join, left = left, secs = secs }
    for k, v in pairs(extra or {}) do m[k] = v end
    return m
end

-- A closed, packed record of this character added to the list.
local function add(ns, r, members)
    local G = ns.Groups
    local d = G.Store()
    d.n = d.n + 1
    r.id = r.id or d.n
    r.c = r.c or ns.Store.Me()
    r.kind = r.kind or "party"
    r.packed = true
    r.last = r.last or r.stop
    r.zones = r.zones or {}
    r.m = {}
    for _, m in ipairs(members or {}) do r.m[#r.m + 1] = G.PackMember(m) end
    d.list[#d.list + 1] = r
    return r
end

-- The bundle text for lines 1..n (END added with its count and CRC).
local function bundle(lines)
    local body = table.concat(lines, "\n") .. "\n"
    return body .. "END^" .. (#lines - 1) .. "^" .. TestCrc(body) .. "\n"
end

local function join(...)
    local out = {}
    for _, list in ipairs({ ... }) do
        for _, l in ipairs(list) do out[#out + 1] = l end
    end
    return out
end

local function count(t, plain)
    local n, pos = 0, 1
    while true do
        local s, e = t:find(plain, pos, true)
        if not s then return n end
        n, pos = n + 1, e + 1
    end
end

local function why(report, key) return report.byWhy[key] and report.byWhy[key].n or 0 end

-- Sample 1, a party (the spec's first ATT sample with made-up names): a
-- record from before the export fields (no offset, no own facts stored),
-- officer marks and a note with "^", "|" and a line break, the LATE / EARLY
-- pre-fill, a time over the stay clamped.
local P0 = 1799990000
local function partyRecord(ns)
    local G = ns.Groups
    local s = add(ns, { kind = "party", start = P0, stop = P0 + 3600,
        zones = { ["The Deadmines"] = 3000, Westfall = 600 }, zi = { ["The Deadmines"] = "party", Westfall = "none" } }, {
        mem("Buddy-Mockrealm", "WARRIOR", 24, P0, P0 + 3600, 3600, { g = "Brave Souls", gr = "Member" }),
        mem("Healy-Mockrealm", "PRIEST", 25, P0 + 1200, P0 + 3600, 2400),
        mem("\195\137lodie-Mockrealm", "MAGE", 23, P0, P0 + 2000, 2000, { g = "Brave Souls", gr = "Initiate" }),
        mem("Rogan-Mockrealm", "ROGUE", 22, P0 + 100, P0 + 3500, 9999),
    })
    G.SetMarks(s, "Buddy-Mockrealm", "late,bench")
    G.SetNote(s, "Buddy-Mockrealm", "tank^swap|ok\nthen")
    return s
end
local function partyLines()
    return {
        "TALOD-ATT^1",
        "E^party-1799990120^1799990120^1799993720^The Deadmines^party^Tester^Mockrealm",
        "R^Tester^Mockrealm^WARRIOR^20^Brave Souls^Officer^0^1799990120^1799993720^3600^^",
        "R^Buddy^Mockrealm^WARRIOR^24^Brave Souls^Member^0^1799990120^1799993720^3600^BENCH,LATE^tank swap ok then",
        "R^Healy^Mockrealm^PRIEST^25^^^0^1799991320^1799993720^2400^LATE^",
        "R^Rogan^Mockrealm^ROGUE^22^^^0^1799990220^1799993620^3400^^",
        "R^\195\137lodie^Mockrealm^MAGE^23^Brave Souls^Initiate^0^1799990120^1799992120^2000^EARLY^",
    }
end

-- Sample 2, a raid: subgroups (unknown = 0), a player back after a break
-- (less time than the stay), one from another realm without a guild, marks
-- the officer cleared (the pre-fill leaves them), two benched players and a
-- benched one who was in the raid after all (left out of B).
local R0 = 1799900000
local function raidRecord(ns)
    local G = ns.Groups
    local s = add(ns, { kind = "raid", start = R0, stop = R0 + 7200, so = 120,
        me = { cls = "WARRIOR", lvl = 20, g = "Brave Souls", gr = "Officer", sub = 1 },
        zones = { ["Molten Core"] = 6000, ["Blackrock Mountain"] = 1200 },
        zi = { ["Molten Core"] = "raid", ["Blackrock Mountain"] = "none" } }, {
        mem("Anna-Mockrealm", "PALADIN", 60, R0, R0 + 7200, 5400, { g = "Brave Souls", gr = "Member", sub = 1 }),
        mem("Borin-Otherrealm", "HUNTER", 60, R0 + 900, R0 + 7200, 6300, { sub = 2 }),
        mem("Cara-Mockrealm", "DRUID", 59, R0, R0 + 6000, 6000, { g = "Other Guild", gr = "Raider" }),
    })
    G.ClearMarks(s, "Cara-Mockrealm")
    G.AddBench(s, "Dorn-Mockrealm", "on call")
    G.AddBench(s, "Ash-Mockrealm")
    G.AddBench(s, "Anna-Mockrealm")
    return s
end
local function raidLines()
    return {
        "TALOD-ATT^1",
        "E^raid-1799900120^1799900120^1799907320^Molten Core^raid^Tester^Mockrealm",
        "R^Tester^Mockrealm^WARRIOR^20^Brave Souls^Officer^1^1799900120^1799907320^7200^^",
        "R^Anna^Mockrealm^PALADIN^60^Brave Souls^Member^1^1799900120^1799907320^5400^^",
        "R^Borin^Otherrealm^HUNTER^60^^^2^1799901020^1799907320^6300^LATE^",
        "R^Cara^Mockrealm^DRUID^59^Other Guild^Raider^0^1799900120^1799906120^6000^^",
        "B^Ash^Mockrealm^",
        "B^Dorn^Mockrealm^on call",
    }
end

-- Sample 3, names: accents and Forever's "First Surname", and what is left
-- out (never guessed): a name with a digit, a key without a realm, a class
-- or level never seen, yourself listed again.
local A0 = 1799800000
local function accentRecord(ns)
    return add(ns, { kind = "party", start = A0, stop = A0 + 1800, so = 0, zones = { Westfall = 1800 } }, {
        mem("\195\137lodie-Mockrealm", "MAGE", 23, A0, A0 + 1800, 1800),
        mem("Zo\195\171 Ash-Mockrealm", "PRIEST", 30, A0, A0 + 1800, 1700, { g = "Brave Souls", gr = "Member" }),
        mem("Bad1-Mockrealm", "WARRIOR", 20, A0, A0 + 1800, 1600),
        mem("Norealm", "WARRIOR", 20, A0, A0 + 1800, 1500),
        mem("Gus-Mockrealm", nil, 20, A0, A0 + 1800, 1400),
        mem("Hal-Mockrealm", "MAGE", nil, A0, A0 + 1800, 1300),
        mem("Tester-Mockrealm", "WARRIOR", 20, A0, A0 + 1800, 1200),
    })
end
local function accentLines()
    return {
        "TALOD-ATT^1",
        "E^party-1799800000^1799800000^1799801800^Westfall^none^Tester^Mockrealm",
        "R^Tester^Mockrealm^WARRIOR^20^Brave Souls^Officer^0^1799800000^1799801800^1800^^",
        "R^Zo\195\171 Ash^Mockrealm^PRIEST^30^Brave Souls^Member^0^1799800000^1799801800^1700^^",
        "R^\195\137lodie^Mockrealm^MAGE^23^^^0^1799800000^1799801800^1800^^",
    }
end

-- The guild chat log's side, as Builder B's GuildChat gives it.
local CHAT_LINES = { "TALOD-CHAT^1", "X^1^1800001000^1800005000^1", "K^0^Guild Master", "S^1800001000^1800005000", "P^1800003600^Mira^Mockrealm",
    "C^1800001200^Mira^Mockrealm^hello", "H^1800003600^1800007199^2", "M^1800001300^1800001300^join^sys^Mira^Mockrealm^^^^" }

local function chatStub(ns, lines)
    local stub = { calls = {}, receipts = {}, noted = {}, answer = true }
    stub.ExportBlock = function(fromUnix, toUnix, offset, opts)
        stub.calls[#stub.calls + 1] = { fromUnix, toUnix, offset, opts and opts.maxBytes, opts and opts.maxRows }
        local copy = {}
        for i, l in ipairs(lines or CHAT_LINES) do copy[i] = l end
        return copy, #copy - 2, { from = 1800001000, to = 1800005000, off = offset, seq = 1, rows = #copy - 2 }
    end
    stub.NoteExport = function(fromUnix, toUnix, rows, crc, parts)
        stub.noted[#stub.noted + 1] = { fromUnix, toUnix, rows, crc, parts }
        return true
    end
    stub.Receipt = function(toUnix, crc)
        stub.receipts[#stub.receipts + 1] = { toUnix, crc }
        return stub.answer, stub.why
    end
    ns.GuildChat = stub
    return stub
end

---------------------------------------------------------------------------
-- CRC-32
---------------------------------------------------------------------------
scenarios.export_crc = function()
    local ns = setup()
    local E = ns.Export
    check(E.CRC_PATH == "arith", "no bit library here: the arithmetic path: " .. tostring(E.CRC_PATH))
    check(E.Crc("123456789") == "cbf43926", "check value: " .. E.Crc("123456789"))
    check(TestCrc("123456789") == "cbf43926", "the test's own CRC agrees")
    check(E.Crc("") == "00000000", "empty")
    check(E.Crc("a") == "e8b7be43", "one byte: " .. E.Crc("a"))
    local s = "The quick brown fox jumps over the lazy dog\n\195\137lodie^Zo\195\171\255\0"
    check(E.Crc(s) == TestCrc(s), "high bytes and zero")
    local c = E.CrcInit()
    for i = 1, #s, 7 do c = E.CrcUpdate(c, s:sub(i, i + 6)) end
    check(E.CrcFinal(c) == E.Crc(s), "pieces = whole")
    check(E.Crc("The quick brown fox jumps over the lazy dog") == "414fa339", "the usual pangram value")
end

-- The game's bit library (signed 32-bit results) is used when it passes the
-- check value; one that does not is passed over.
local function SignedBit()
    local function U(x) return x % TWO32 end
    local function S32(x) if x >= 2147483648 then return x - TWO32 end return x end
    local function op(both)
        return function(a, b)
            a, b = U(a), U(b)
            local r, p = 0, 1
            for _ = 1, 32 do
                local x, y = a % 2, b % 2
                if both(x, y) then r = r + p end
                a, b, p = (a - x) / 2, (b - y) / 2, p * 2
            end
            return S32(r)
        end
    end
    return {
        bxor = op(function(x, y) return x ~= y end),
        band = op(function(x, y) return x == 1 and y == 1 end),
        rshift = function(a, n) return S32(math.floor(U(a) / 2 ^ n)) end,
    }
end

scenarios.export_crc_bitlib = function()
    bit = SignedBit()
    local ns = setup()
    local E = ns.Export
    check(E.CRC_PATH == "bit", "the bit library is used: " .. tostring(E.CRC_PATH))
    check(E.Crc("123456789") == "cbf43926", "check value through it")
    local s = "TALOD-SESSION^1\n\195\137lodie\n"
    check(E.Crc(s) == TestCrc(s), "same as the arithmetic")
    partyRecord(ns)
    local r = E.Compose()
    check(r and r.text == bundle(join({ "TALOD-SESSION^1", gLine(ns) }, partyLines())), "the same bundle bytes")
end

scenarios.export_crc_badlib = function()
    bit = { bxor = function() return 0 end, band = function() return 0 end, rshift = function() return 0 end }
    local ns = setup()
    check(ns.Export.CRC_PATH == "arith", "a library that fails the check value is not used")
    check(ns.Export.Crc("123456789") == "cbf43926", "still the right value")
end

---------------------------------------------------------------------------
-- The samples, byte for byte
---------------------------------------------------------------------------
scenarios.export_sample_party = function()
    local ns = setup()
    local E, G = ns.Export, ns.Groups
    local s = partyRecord(ns)
    check(s.so == nil and s.me == nil, "an older record: no offset or own facts yet")
    local r, rep = E.Compose()
    local want = bundle(join({ "TALOD-SESSION^1", gLine(ns) }, partyLines()))
    check(r and r.text == want, "party bundle byte for byte:\n" .. tostring(r and r.text) .. "\nwanted:\n" .. want)
    check(r.rows == 8 and r.text:find("\nEND%^8%^" .. r.crc .. "\n$"), "END: 8 rows and the CRC")
    check(r.crc == TestCrc(want:match("^(.*\n)END")), "the CRC covers every line before END, line 1 included")
    check(#rep.left == 0, "nothing left out")
    check(s.so == 120, "the offset measured and kept: " .. tostring(s.so))
    check(s.me and s.me.cls == "WARRIOR" and s.me.lvl == 20 and s.me.g == "Brave Souls" and s.me.gr == "Officer",
        "own facts kept on the record")
    check(G.Marks(s, "Healy-Mockrealm") == "LATE" and G.Marks(s, "\195\137lodie-Mockrealm") == "EARLY"
        and G.Marks(s, "Rogan-Mockrealm") == "", "pre-fill kept on the record")
    check(G.Marks(s, "Buddy-Mockrealm") == "BENCH,LATE", "the officer's marks untouched, in order")
    check(r.records[1] == s and r.blocks == 1 and not r.chat, "one block from the record")
    local ok, why = TestValidate(r.text, E.LIMITS)
    check(ok, "strict rules: " .. tostring(why))
    check(E.Validate(r.text) == true, "Export.Validate agrees")
    check(not G.IsSubmitted(s), "an export alone submits nothing")
end

scenarios.export_sample_raid = function()
    local ns = setup()
    local E = ns.Export
    raidRecord(ns)
    local r, rep = E.Compose()
    local want = bundle(join({ "TALOD-SESSION^1", gLine(ns) }, raidLines()))
    check(r and r.text == want, "raid bundle byte for byte:\n" .. tostring(r and r.text) .. "\nwanted:\n" .. want)
    check(why(rep, "bench") == 1 and #rep.left == 1, "the benched player who was there is left out of B")
    check(TestValidate(r.text, E.LIMITS) and E.Validate(r.text) == true, "valid")
end

scenarios.export_sample_names = function()
    local ns = setup()
    local E = ns.Export
    accentRecord(ns)
    local r, rep = E.Compose()
    local want = bundle(join({ "TALOD-SESSION^1", gLine(ns) }, accentLines()))
    check(r and r.text == want, "names bundle byte for byte:\n" .. tostring(r and r.text) .. "\nwanted:\n" .. want)
    check(why(rep, "name") == 1 and why(rep, "realm") == 1 and why(rep, "class") == 1 and why(rep, "level") == 1
        and why(rep, "dup") == 1, "each one left out is counted by reason")
    for _, e in ipairs(rep.left) do check(type(e.text) == "string" and e.text ~= "", "a reason text for " .. e.why) end
    check(TestValidate(r.text, E.LIMITS) and E.Validate(r.text) == true, "valid")
end

scenarios.export_samples_together = function()
    local ns = setup()
    local E = ns.Export
    -- Added newest first: the bundle orders blocks by server start.
    partyRecord(ns)
    raidRecord(ns)
    accentRecord(ns)
    local r = E.Compose()
    local want = bundle(join({ "TALOD-SESSION^1", gLine(ns) }, accentLines(), raidLines(), partyLines()))
    check(r and r.text == want, "three blocks, oldest start first")
    check(r.rows == 1 + 5 + 8 + 7 and r.blocks == 3, "rows " .. tostring(r.rows))
    check(TestValidate(r.text, E.LIMITS) and E.Validate(r.text) == true, "valid")
end

scenarios.export_with_chat = function()
    local ns = setup()
    local E = ns.Export
    partyRecord(ns)
    local stub = chatStub(ns)
    local r = E.Compose()
    local want = bundle(join({ "TALOD-SESSION^1", gLine(ns) }, partyLines(), CHAT_LINES))
    check(r and r.text == want, "the chat block after the groups")
    local c = stub.calls[1]
    check(c and c[1] == nil and c[2] == NOW + 125 and c[3] == 120, "asked up to server now with the offset")
    check(c[4] > 0 and c[4] < E.LIMITS.bundleBytes and c[5] == E.LIMITS.chatRows, "with the room left and the row limit")
    check(r.chat and r.to == 1800005000 and r.from == 1800001000 and r.report.chatRows == 6, "chat to / from / rows")
    local n = stub.noted[1]
    check(#stub.noted == 1 and n[1] == 1800001000 and n[2] == 1800005000 and n[3] == 6 and n[4] == r.crc and n[5] == "AC",
        "the chat side told of the bundle once, with its CRC")
    check(TestValidate(r.text, E.LIMITS) and E.Validate(r.text) == true, "valid")
    -- Without its header line the block still goes out with it.
    local ns2 = setup()
    partyRecord(ns2)
    local lines = {}
    for i = 2, #CHAT_LINES do lines[#lines + 1] = CHAT_LINES[i] end
    chatStub(ns2, lines)
    check(ns2.Export.Compose().text == bundle(join({ "TALOD-SESSION^1", gLine(ns2) }, partyLines(), CHAT_LINES)),
        "header added when the chat side leaves it out")
end

---------------------------------------------------------------------------
-- Limits and clamps
---------------------------------------------------------------------------
local function people(prefix, n, t0, len, base)
    local out = {}
    local names = { "Aaron", "Bella", "Cyrus", "Dana", "Ezra", "Fay", "Gale", "Hugo", "Ivy", "Jon", "Kara", "Liam" }
    for i = 1, n do
        out[i] = mem(names[i] .. prefix .. "-Mockrealm", "MAGE", 30, t0, t0 + len, (base or len) - i * 10)
    end
    return out
end

scenarios.export_limit_lines = function()
    local ns = setup()
    local E, G = ns.Export, ns.Groups
    local L = E.LIMITS
    L.rLines, L.bLines = 4, 2
    local t0 = NOW - 10000
    local s = add(ns, { start = t0, stop = t0 + 3600, so = 0 }, people("", 6, t0, 3600))
    for _, n in ipairs({ "Ivy", "Gale", "Jon", "Hugo" }) do G.AddBench(s, n .. "-Mockrealm") end
    local r, rep = E.Compose()
    check(r and count(r.text, "\nR^") == 4, "R lines: you and the 3 with the most time")
    check(r.text:find("\nR^Cyrus^", 1, true) and not r.text:find("\nR^Dana^", 1, true), "the least time goes")
    check(why(rep, "rlimit") == 3, "3 counted: " .. why(rep, "rlimit"))
    check(count(r.text, "\nB^") == 2 and r.text:find("\nB^Gale^", 1, true) and r.text:find("\nB^Hugo^", 1, true),
        "the first 2 benched by name")
    check(why(rep, "blimit") == 2, "2 benched counted")
    check(TestValidate(r.text, L) and E.Validate(r.text) == true, "valid under the limits")
end

scenarios.export_limit_block_bytes = function()
    local ns = setup()
    local E, G = ns.Export, ns.Groups
    local L = E.LIMITS
    -- 378 bytes in all (no zone): 300 sends both benched lines and one player out.
    L.blockBytes = 300
    local t0 = NOW - 10000
    local s = add(ns, { start = t0, stop = t0 + 3600, so = 0 }, people("", 3, t0, 3600))
    G.AddBench(s, "Ivy-Mockrealm", "spare")
    G.AddBench(s, "Jon-Mockrealm", "spare")
    local r, rep = E.Compose()
    check(r and not r.text:find("\nB^", 1, true), "benched players go first")
    check(why(rep, "bytes") >= 3, "and then the least time: " .. why(rep, "bytes"))
    check(r.text:find("\nR^Tester^", 1, true), "your own line stays")
    if r.text:find("\nR^Bella^", 1, true) then check(r.text:find("\nR^Aaron^", 1, true), "most time kept first") end
    local block = r.text:match("(TALOD%-ATT%^1\n.-)END")
    check(block and #block <= 300, "block within its bytes: " .. tostring(block and #block))
    check(TestValidate(r.text, L) and E.Validate(r.text) == true, "valid")
end

scenarios.export_limit_line_bytes = function()
    local ns = setup()
    local E, G = ns.Export, ns.Groups
    local L = E.LIMITS
    L.lineBytes = 100
    local t0 = NOW - 10000
    local s = add(ns, { start = t0, stop = t0 + 3600, so = 0 }, people("", 2, t0, 3600))
    G.SetNote(s, "Aaron-Mockrealm", string.rep("n", 60))
    G.SetNote(s, "Bella-Mockrealm", "short")
    local r = E.Compose()
    check(r and r.text:find("\nR^Aaron^", 1, true) and not r.text:find("nnnnnnnn", 1, true), "a long line loses its note")
    check(r.text:find("^short\n", 1, true), "a line that fits keeps it")
    for l in r.text:gmatch("([^\n]*)\n") do check(#l <= 100, "line within 100 bytes: " .. l) end
    check(TestValidate(r.text, L) and E.Validate(r.text) == true, "valid")
    -- Free text over its length is cut to whole characters.
    check(E.Sanitize(string.rep("\195\137", 90), 80) == string.rep("\195\137", 80), "80 characters, not bytes")
end

scenarios.export_limit_span = function()
    local ns = setup()
    local E = ns.Export
    local t0 = NOW - 200000
    add(ns, { start = t0, stop = t0 + 108000, so = 0 }, {
        mem("Aaron-Mockrealm", "MAGE", 30, t0, t0 + 108000, 100000),
        mem("Bella-Mockrealm", "MAGE", 30, t0 + 90000, t0 + 108000, 18000),
        mem("Cyrus-Mockrealm", "MAGE", 30, t0 - 500, t0 + 600, 1100),
    })
    add(ns, { start = t0 + 150000, stop = t0 + 150000, so = 0 }, {})
    local r, rep = E.Compose()
    local stop = t0 + 86400
    check(r and r.text:find("^" .. t0 .. "^" .. stop .. "^", 1, true), "the block ends 24 hours after its start")
    check(r.text:find("R^Aaron^Mockrealm^MAGE^30^^^0^" .. t0 .. "^" .. stop .. "^86400^^", 1, true), "stay and time clamped")
    -- Left more than 10 minutes before the end: the EARLY pre-fill.
    check(r.text:find("R^Cyrus^Mockrealm^MAGE^30^^^0^" .. t0 .. "^" .. (t0 + 600) .. "^600^EARLY^", 1, true),
        "a join before the start counts from the start")
    check(not r.text:find("R^Bella^", 1, true) and why(rep, "late") == 1, "joined after the cut: left out")
    check(why(rep, "cut") == 1 and why(rep, "short") == 1, "cut and a record with no length counted")
    check(TestValidate(r.text, E.LIMITS) and E.Validate(r.text) == true, "valid")
end

scenarios.export_limit_blocks = function()
    local ns = setup()
    local E = ns.Export
    E.LIMITS.blocks = 3
    local base = NOW - 100000
    local recs = {}
    for i = 1, 5 do
        local t0 = base + i * 5000
        recs[i] = add(ns, { start = t0, stop = t0 + 600, so = 0 }, { mem("Aaron-Mockrealm", "MAGE", 30, t0, t0 + 600, 600) })
    end
    -- Started the same second as the first: the bundle takes one of them.
    add(ns, { start = base + 5000, stop = base + 5900, so = 0 }, {})
    local r, rep = E.Compose()
    check(r and count(r.text, "TALOD-ATT^1\n") == 3, "3 blocks")
    for i = 1, 3 do check(r.text:find("\nE^party-" .. (base + i * 5000) .. "^", 1, true), "oldest first: " .. i) end
    check(r.records[1] == recs[1] and r.records[3] == recs[3], "the records carried")
    check(why(rep, "more") == 2 and why(rep, "same") == 1, "2 wait for the next export, 1 same start")
    check(TestValidate(r.text, E.LIMITS) and E.Validate(r.text) == true, "valid")
end

scenarios.export_limit_bundle_bytes = function()
    local ns = setup()
    local E = ns.Export
    E.LIMITS.bundleBytes = 700
    local base = NOW - 100000
    for i = 1, 3 do
        local t0 = base + i * 5000
        add(ns, { start = t0, stop = t0 + 600, so = 0 }, { mem("Aaron-Mockrealm", "MAGE", 30, t0, t0 + 600, 600) })
    end
    local r, rep = E.Compose()
    check(r and r.blocks >= 1 and r.blocks < 3, "the bundle stops when full: " .. tostring(r and r.blocks))
    check(why(rep, "full") == 3 - r.blocks, "the rest counted")
    check(#r.text <= 700, "within its bytes: " .. #r.text)
    check(TestValidate(r.text, E.LIMITS) and E.Validate(r.text) == true, "valid")
end

scenarios.export_limit_chat = function()
    local ns = setup()
    local E = ns.Export
    E.LIMITS.chatRows = 3
    partyRecord(ns)
    chatStub(ns)
    local r, rep = E.Compose()
    check(r and not r.chat and not r.text:find("TALOD-CHAT", 1, true) and why(rep, "chat_big") == 1,
        "chat over its rows: left out, the groups go")
    check(TestValidate(r.text, E.LIMITS), "valid")
    E.LIMITS.chatRows = 20000
    -- Lines the chat side should never give: left out, never sent half right.
    for _, bad in ipairs({ { "garbage" }, { "TALOD-CHAT^1", "X^1^1800001000^1800005000^1", "C^1800001200^Mira^Mockrealm^a\nb" } }) do
        chatStub(ns, bad)
        r, rep = E.Compose()
        check(r and not r.chat and why(rep, "chat_bad") == 1, "unreadable chat block left out")
    end
    -- Outside a job an error in the chat side is caught (inside one the job catches it).
    ns.GuildChat = { ExportBlock = function() error("chat side broke") end }
    r, rep = E.Compose()
    check(r and not r.chat and why(rep, "chat_bad") == 1, "an error in the chat side is caught")
    -- Nothing to export on the chat side: nil, the groups go alone.
    ns.GuildChat = { ExportBlock = function() return nil end }
    r, rep = E.Compose()
    check(r and not r.chat and #rep.left == 0, "no chat: no block, nothing noted")
    -- Chat alone is a bundle too (a fresh install: a second boot is a /reload over the same saved data).
    local ns2 = setup({ db = {} })
    chatStub(ns2)
    r = ns2.Export.Compose()
    check(r and r.blocks == 0 and r.text == bundle(join({ "TALOD-SESSION^1", gLine(ns2) }, CHAT_LINES)), "chat only")
    check(ns2.GuildChat.noted[1] and ns2.GuildChat.noted[1][5] == "C", "chat only: parts C")
    check(TestValidate(r.text, ns2.Export.LIMITS) and ns2.Export.Validate(r.text) == true, "valid")
end

scenarios.export_refused = function()
    local ns = setup()
    local E = ns.Export
    local r, rep = E.Compose()
    check(r == nil and rep.refused == "nothing", "nothing to export")
    partyRecord(ns)
    MOCK.class = nil
    r, rep = E.Compose()
    check(r == nil and rep.refused == "nothing" and why(rep, "self") == 1, "your own line unreadable: no block")
    MOCK.class = "WARRIOR"
    MOCK.guild = nil
    r, rep = E.Compose()
    check(r == nil and rep.refused == "guild", "out of a guild")
    MOCK.guild = { name = "Brave Souls", rankName = "Officer", rankIndex = 1, roster = {} }
    MOCK.units.player.name = "T3ster"
    r, rep = E.Compose()
    check(r == nil and rep.refused == "name", "an exporter name the bot cannot read")
    check(ns.Groups.Store().exports == nil, "a refused bundle is not remembered")
end

scenarios.export_text_rules = function()
    local ns = setup()
    local E = ns.Export
    check(E.Sanitize("a^b|c\1d\127e\ff") == "a b c d e f", "separators and control characters")
    check(E.Sanitize("x\255y\194\133z") == "x y z", "broken UTF-8 and C1 controls")
    check(E.Sanitize("\237\160\128!") == "   !", "a surrogate is broken UTF-8, byte by byte")
    check(E.Sanitize("\195\137lodie", 2) == "\195\137l", "cut to whole characters")
    check(E.Sanitize(nil) == "", "nil is empty")
    for _, n in ipairs({ "Al", "Mira Stone", "Zo\195\171", "\195\137lodie", "Abcdefghijkl", "Mira Abcdefghijklmnopqrstuvwxyzabcdef" }) do
        check(E.NameOk(n) and name(n), "name ok: " .. n)
    end
    for _, n in ipairs({ "A", "Abcdefghijklm", "Mira  Stone", "Mira Stone Jr", "Mi1", " Mira", "Mira ", "", "Mi-ra",
        "Mira Abcdefghijklmnopqrstuvwxyzabcdefghij" }) do  -- 41 characters: the spec allows 40 in all
        check(not E.NameOk(n) and not name(n), "name refused: " .. n)
    end
    check(E.RealmOk("Mockrealm") and E.RealmOk("Argent Dawn") and not E.RealmOk(" x") and not E.RealmOk("")
        and not E.RealmOk(string.rep("r", 33)), "realms")
    check(E.Fmt(-0.0) == "0" and E.Fmt(12.9) == "12" and E.Fmt(1799990120) == "1799990120", "numbers")
end

---------------------------------------------------------------------------
-- Re-export, receipt, background build
---------------------------------------------------------------------------
scenarios.export_reexport_identical = function()
    local ns = setup()
    local E, G = ns.Export, ns.Groups
    local s = partyRecord(ns)
    raidRecord(ns)
    local a = E.Compose()
    -- Later: another level, another rank, the clock and the server offset moved.
    MOCK.units.player.level = 21
    MOCK.guild.rankName = "Member"
    MOCK.now = NOW + 86400
    GetServerTime = function() return time() + 400 end
    local b = E.Compose()
    check(a and b and a.text == b.text and a.crc == b.crc, "the same records give the same bytes")
    check(#G.Store().exports == 1, "the same bundle remembered once")
    G.MarkSubmitted(s, a.crc)
    local c = E.Compose()
    check(c and c.blocks == 1 and c.text ~= a.text, "a submitted record is not sent again")
    G.IncludeAgain(s)
    check(E.Compose().text == a.text, "included again: the same bytes")
end

scenarios.export_receipt = function()
    local ns = setup()
    local E, G = ns.Export, ns.Groups
    local s = partyRecord(ns)
    local stub = chatStub(ns)
    local r = E.Compose()
    check(r and r.chat and r.to == 1800005000, "bundle with chat")
    local codes = {}
    for _, parts in ipairs({ "A", "C", "AC" }) do
        codes[parts] = E.ReceiptCode(r.crc, r.to, r.rows, parts)
        check(codes[parts] == TestCrc("TIS-RCPT^2^" .. r.crc .. "^1800005000^" .. r.rows .. "^" .. parts), "receipt code " .. parts)
    end
    local cands = E.ReceiptCandidates(G.Store().exports[1])
    check(cands.A == codes.A and cands.C == codes.C and cands.AC == codes.AC, "candidates")
    check(E.ShowCode("0123abcd") == "0123-abcd" and E.NormalCode(" 0123-ABCD ") == "0123abcd", "code forms")

    local res = E.CheckReceipt(E.ShowCode(codes.C))
    check(res.ok and res.parts == "C" and res.marked == 0 and res.chat == true, "C: chat only")
    check(#stub.receipts == 1 and stub.receipts[1][1] == 1800005000 and stub.receipts[1][2] == r.crc, "chat told to and crc")
    check(not G.IsSubmitted(s), "C submits no group")

    res = E.CheckReceipt(E.ShowCode(codes.AC):upper())
    check(res.ok and res.parts == "AC" and res.marked == 1 and res.chat == true and #stub.receipts == 2, "AC: both")
    check(s.sub == r.crc and G.IsSubmitted(s), "the record carries the bundle's CRC")
    check(#E.Candidates() == 0, "nothing left to export")

    res = E.CheckReceipt(codes.A)
    check(res.ok and res.parts == "A" and res.marked == 0, "A again: nothing new")

    -- The chat side refusing (an earlier receipt first): said so, the groups stay submitted.
    stub.answer, stub.why = false, "order"
    res = E.CheckReceipt(codes.C)
    check(res.ok and res.chat == false and res.chatWhy == "order", "the chat side's answer passed on")

    local wrong = codes.A:sub(1, 7) .. (codes.A:sub(8) == "0" and "1" or "0")
    check(E.CheckReceipt(wrong).why == "nomatch", "a wrong code matches nothing")
    for _, bad in ipairs({ "12345", "zzzz-zzzz", "0123-abcd-1", "" }) do
        check(E.CheckReceipt(bad).why == "format", "not a code: " .. bad)
    end
    check(E.CheckReceipt(nil).why == "format", "no code")

    -- A newer bundle (the group again, and a new chat line); the older one's codes still match.
    G.IncludeAgain(s)
    stub.answer = true
    local plain = stub.ExportBlock
    stub.ExportBlock = function(...)
        local lines, rows, info = plain(...)
        table.insert(lines, 7, "C^1800001300^Mira^Mockrealm^again")
        info.rows = rows + 1
        return lines, rows + 1, info
    end
    local r2 = E.Compose()
    check(r2 and r2.crc ~= r.crc and r2.text:find("\nC^1800001300^", 1, true), "a different bundle")
    check(#G.Store().exports == 2, "two bundles remembered")
    res = E.CheckReceipt(codes.A)
    check(res.ok and res.export.crc == r.crc and res.marked == 1, "an older bundle's receipt still works")

    -- A bundle without chat answers C with "nochat".
    local ns2 = setup()
    partyRecord(ns2)
    local r3 = ns2.Export.Compose()
    res = ns2.Export.CheckReceipt(ns2.Export.ReceiptCode(r3.crc, 0, r3.rows, "C"))
    check(res.ok and res.chat == false and res.chatWhy == "nochat", "C without a chat block")

    -- Only the last 8 bundles are known.
    for i = 1, 9 do
        G.IncludeAgain(s)
        G.SetNote(s, "Rogan-Mockrealm", "round " .. i)
        E.Compose()
    end
    check(#G.Store().exports == 8, "8 kept: " .. #G.Store().exports)
    check(E.CheckReceipt(codes.A).why == "nomatch", "the oldest is forgotten")
end

scenarios.export_build_job = function()
    local ns = setup()
    local E = ns.Export
    partyRecord(ns)
    MOCK.units.player.combat = true
    local ok, why0 = E.Build()
    check(ok == false and why0 == "combat", "not in combat")
    MOCK.units.player.combat = false
    local got, rep
    check(E.Build(nil, function(r, report) got, rep = r, report end) == true, "started")
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(6)
    local frames = 0
    while not got and frames < 5000 do MOCK.Tick(0.05) frames = frames + 1 end
    check(got and got.text == bundle(join({ "TALOD-SESSION^1", gLine(ns) }, partyLines())), "built in the background")
    check(E.last == got and E.lastReport == rep and not E.Busy(), "kept for the window")
end

---------------------------------------------------------------------------
-- The validator itself
---------------------------------------------------------------------------
scenarios.export_validator = function()
    local ns = setup()
    local E = ns.Export
    local L = E.LIMITS
    local head = { "TALOD-SESSION^1", gLine(ns) }
    local good = join(head, partyLines(), CHAT_LINES)
    check(E.Validate(bundle(good)) == true and TestValidate(bundle(good), L), "the good one")
    local function swap(i, line)
        local t = {}
        for k, l in ipairs(good) do t[k] = l end
        t[i] = line
        return t
    end
    local function drop(i)
        local t = {}
        for k, l in ipairs(good) do if k ~= i then t[#t + 1] = l end end
        return t
    end
    local cases = {
        { "level 07", swap(6, "R^Buddy^Mockrealm^WARRIOR^07^Brave Souls^Member^0^1799990120^1799993720^3600^^") },
        { "marks order", swap(6, "R^Buddy^Mockrealm^WARRIOR^24^^^0^1799990120^1799993720^3600^LATE,BENCH^") },
        { "unknown mark", swap(6, "R^Buddy^Mockrealm^WARRIOR^24^^^0^1799990120^1799993720^3600^AFK^") },
        { "rank without guild", swap(6, "R^Buddy^Mockrealm^WARRIOR^24^^Member^0^1799990120^1799993720^3600^^") },
        { "secs over stay", swap(7, "R^Healy^Mockrealm^PRIEST^25^^^0^1799991320^1799993720^2401^^") },
        { "left after end", swap(7, "R^Healy^Mockrealm^PRIEST^25^^^0^1799991320^1799993721^2400^^") },
        { "subgroup 9", swap(7, "R^Healy^Mockrealm^PRIEST^25^^^9^1799991320^1799993720^2400^^") },
        { "start after end", swap(4, "E^party-1^1799993720^1799990120^The Deadmines^party^Tester^Mockrealm") },
        { "instance type", swap(4, "E^party-1^1799990120^1799993720^The Deadmines^dungeon^Tester^Mockrealm") },
        { "exporter differs", swap(4, "E^party-1^1799990120^1799993720^The Deadmines^party^Other^Mockrealm") },
        { "no exporter line", drop(5) },
        { "pipe in a note", swap(6, "R^Buddy^Mockrealm^WARRIOR^24^^^0^1799990120^1799993720^3600^^a|b") },
        { "broken UTF-8", swap(6, "R^Buddy^Mockrealm^WARRIOR^24^^^0^1799990120^1799993720^3600^^a\255b") },
        { "carriage return", swap(6, "R^Buddy^Mockrealm^WARRIOR^24^^^0^1799990120^1799993720^3600^^a\rb") },
        { "R field count", swap(6, "R^Buddy^Mockrealm^WARRIOR^24^^^0^1799990120^1799993720^3600^") },
        { "P off the hour", swap(13, "P^3601^Mira^Mockrealm") },
        { "chat kind order", swap(15, "K^0^Officer") },
        { "C outside the spans", swap(14, "C^6000^Mira^Mockrealm^hello") },
        { "X ends before it starts", swap(11, "X^1^1800005000^1800001000^1") },   -- any length is taken (D-172)
        { "M kind", swap(17, "M^1800001300^1800001300^left^sys^Mira^Mockrealm^^^^") },
        { "unknown line", swap(17, "Z^1") },
    }
    for _, c in ipairs(cases) do
        local t = bundle(c[2])
        check(E.Validate(t) ~= true, "Export.Validate refuses: " .. c[1])
        check(not TestValidate(t, L), "the test copy refuses: " .. c[1])
    end
    local t = bundle(good)
    local broken = {
        { "crc", t:gsub("%^(%x+)\n$", function(h) return "^" .. (h:sub(1, 1) == "0" and "1" or "0") .. h:sub(2) .. "\n" end) },
        { "rowCount", (t:gsub("\nEND%^(%d+)", function(n) return "\nEND^" .. (n + 1) end)) },
        { "BOM", BOM .. t },
        { "line after END", t .. "X\n" },
    }
    for _, c in ipairs(broken) do
        check(E.Validate(c[2]) ~= true, "Export.Validate refuses: " .. c[1])
        check(not TestValidate(c[2], L), "the test copy refuses: " .. c[1])
    end
    -- Blocks out of start order.
    local two = bundle(join(head, partyLines(), raidLines()))
    check(E.Validate(two) ~= true and not TestValidate(two, L), "blocks out of start order")
end

---------------------------------------------------------------------------
-- Groups: the byte cap, cleanup, the store
---------------------------------------------------------------------------
local function capped(ns)
    local n = 0
    for _, line in ipairs(MOCK.prints) do if line:find("not yet exported is full", 1, true) then n = n + 1 end end
    return n
end

scenarios.export_groups_cap = function()
    local ns = setup()
    local G = ns.Groups
    local d = G.Store()
    local function rec(t0, sub)
        local s = add(ns, { start = t0, stop = t0 + 600, so = 0 }, people("", 3, t0, 600))
        s.sub = sub
        return s
    end
    local r1 = rec(NOW - 50000)
    local r2 = rec(NOW - 40000, "aaaa0000")
    local r3 = rec(NOW - 30000)
    local r4 = rec(NOW - 20000)
    G.UNSENT_CAP = G.RecordSize(r3) + G.RecordSize(r4)
    check(G.UnsentBytes() == G.RecordSize(r1) + G.RecordSize(r3) + G.RecordSize(r4), "unsent bytes count only unsent")
    local before = capped(ns)
    check(G.Trim() == 1, "one over the cap")
    check(d.list[1] == r2 and d.list[2] == r3 and d.list[3] == r4, "the oldest unsent went, the submitted stays")
    check(capped(ns) == before + 1, "one chat line")
    local r5 = rec(NOW - 10000)
    check(G.Trim() == 1 and d.list[2] == r4 and d.list[3] == r5, "again the oldest unsent")
    check(capped(ns) == before + 1, "still one line this session")

    G.UNSENT_CAP = 1e9
    G.MAX_SESSIONS = 2
    check(G.Trim() == 1 and #d.list == 2 and d.list[1] == r4, "past the count only a submitted record goes")
    G.MAX_SESSIONS = 1
    check(G.Trim() == 0 and #d.list == 2, "never an unsent one for the count")
    check(G.DropOld(NOW + 1, true) == 0 and #d.list == 2, "cleanup leaves unsent records")
    G.MarkSubmitted(r4, "bbbb0000")
    check(G.DropOld(NOW + 1, true) == 1 and d.list[1] == r5, "submitted: cleanup may take it")
end

-- Marks, notes and bench on the record.
scenarios.export_groups_marks = function()
    local ns = setup()
    local G = ns.Groups
    local s = partyRecord(ns)
    check(G.NormalMarks("early, late,BENCH,bench,afk") == "BENCH,LATE,EARLY", "normal order, each once, unknown dropped")
    check(G.NormalMarks({ "late", "EARLY" }) == "LATE,EARLY" and G.NormalMarks({ BENCH = true }) == "BENCH", "from tables")
    check(G.ToggleMark(s, "Rogan-Mockrealm", "early") and G.Marks(s, "Rogan-Mockrealm") == "EARLY", "toggle on")
    check(G.ToggleMark(s, "Rogan-Mockrealm", "EARLY") and G.Marks(s, "Rogan-Mockrealm") == "", "toggle off")
    check(not G.ToggleMark(s, "Rogan-Mockrealm", "AFK"), "unknown token")
    check(G.PrefillMarks(s) == 2, "pre-fill: Healy late, Elodie early")
    check(G.PrefillMarks(s) == 0, "once")
    check(G.Marks(s, "Rogan-Mockrealm") == "", "a cleared member keeps no mark")
    check(G.SetNote(s, "Healy-Mockrealm", "") and G.Note(s, "Healy-Mockrealm") == "", "empty note removed")
    check(G.AddBench(s, "Ash-Mockrealm", "late sub") and not G.AddBench(s, "Ash-Mockrealm"), "bench once")
    check(G.Note(s, "Ash-Mockrealm") == "late sub", "bench note")
    check(G.RemoveBench(s, "Ash-Mockrealm") and #G.Bench(s) == 0 and s.bench == nil, "bench removed")
end

scenarios.export_store_v2_to_v3 = function()
    MOCK.now = NOW
    local rec = { id = 1, c = 1, kind = "party", start = NOW - 7200, stop = NOW - 3600, packed = true, m = {}, names = "",
        so = "soon", me = "x", marks = { ["Buddy-Mockrealm"] = "LATE", [5] = "BENCH" },
        notes = { ["Buddy-Mockrealm"] = 5, ["Healy-Mockrealm"] = "ok" }, bench = { "Ash-Mockrealm", 7 } }
    local plain = { id = 2, c = 1, kind = "raid", start = NOW - 3000, stop = NOW - 2000, packed = true, m = {}, names = "" }
    local ns = boot(11509, { db = { store = { v = { groups = 2 } }, groups = { n = 2, list = { rec, plain },
        exports = { { crc = "0badc0de", to = 0, rows = 3 }, { crc = 5 } } } } })
    local G, St = ns.Groups, ns.Store
    check(St.SavedVersion("groups") == 3, "v3 now: " .. tostring(St.SavedVersion("groups")))
    local s = G.Store().list[1]
    check(#G.Store().list == 2 and s.id == 1 and G.Store().list[2].id == 2, "records kept")
    check(s.so == nil and s.me == nil, "wrong shapes set aside")
    check(s.marks and s.marks["Buddy-Mockrealm"] == "LATE" and s.marks[5] == nil, "a bad mark entry set aside")
    check(s.notes["Healy-Mockrealm"] == "ok" and s.notes["Buddy-Mockrealm"] == nil, "a bad note set aside")
    check(#s.bench == 1 and s.bench[1] == "Ash-Mockrealm", "a bad bench entry set aside")
    check(#G.Store().exports == 1 and G.Store().exports[1].crc == "0badc0de", "a bad export entry set aside")
    local paths = {}
    for _, e in ipairs(St.Quarantined()) do if e.key == "groups" then paths[e.path] = true end end
    check(paths["groups.list.1.so"] and paths["groups.list.1.me"], "quarantined by path")
    check(G.Store().list[2].sub == nil and not G.IsSubmitted(G.Store().list[2]), "a v2 record is unsubmitted")
end

local function Reload(saved, reads)
    TALODDB = saved
    MOCK.iface = 11509
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Tester", level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    if reads then ns.Groups.READS = reads end
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.Tick(0.3)
    return ns
end

-- A reader of v2 loaded (an older Groups file beside the new Store): the
-- store stays at v2 for that load and its check takes the v3 fields.
scenarios.export_store_old_reader = function()
    local ns = setup()
    local s = partyRecord(ns)
    s.sub = "cafe0000"
    local saved = TALODDB
    saved.store.v.groups = 2
    local ns2 = Reload(saved, { groups = 2 })
    check(ns2.Store.SavedVersion("groups") == 2, "left at v2 for the older reader")
    local back = ns2.Groups.Store().list[1]
    check(back and back.sub == "cafe0000" and back.marks["Buddy-Mockrealm"] == "BENCH,LATE", "v3 fields kept")
    check(#ns2.Groups.Members(back) == 4, "members read as before")
    local ns3 = Reload(TALODDB)
    check(ns3.Store.SavedVersion("groups") == 3, "the next full load takes it to v3")
    check(ns3.Groups.Store().list[1].sub == "cafe0000", "still submitted")
end

-- A newer version's store parked by an older one, and what the older one
-- gathered meanwhile merged back on the next newer load.
scenarios.export_store_merge_back = function()
    local ns = setup()
    local s = partyRecord(ns)
    s.sub = "cafe0000"
    local saved = TALODDB
    local m = saved.store
    m.parked = m.parked or {}
    m.parked.groups = { v = 3, data = saved.groups, t = NOW - 86400, ver = "0.36.0" }
    local olderRec = { id = 1, c = ns.Store.Me(), kind = "raid", start = P0 + 7200, stop = P0 + 9000, packed = true,
        m = { ns.Groups.PackMember(mem("Anna-Mockrealm", "PALADIN", 60, P0 + 7200, P0 + 9000, 1800)) }, names = "Anna",
        zones = {} }
    saved.groups = { n = 1, list = { olderRec } }
    m.v.groups = 2
    m.addon = "0.30.0"
    local ns2 = Reload(saved)
    local G = ns2.Groups
    local list = G.Store().list
    check(#list == 2, "both records: " .. #list)
    check(list[1].sub == "cafe0000" and list[1].marks["Buddy-Mockrealm"] == "BENCH,LATE", "the newer record as it was")
    check(list[2].kind == "raid" and list[2].id == 2 and not G.IsSubmitted(list[2]), "the older one's record added, unsubmitted")
    check(TALODDB.store.parked.groups == nil and TALODDB.store.parked["groups#older"] == nil, "nothing left parked")
    check(#ns2.Export.Candidates() == 1 and ns2.Export.Candidates()[1] == list[2], "it goes in the next export")
end

scenarios.export_groups_merge_older = function()
    local ns = setup()
    local G = ns.Groups
    -- (a) The older copy's open record is newer than all of ours: it becomes ours.
    local d = { n = 4, list = { { id = 4, start = 100, stop = 200, m = {}, packed = true } } }
    G.MergeOlder(d, { n = 2, list = { { id = 1, start = 50, stop = 60, m = {}, packed = true } },
        cur = { id = 2, start = 300, last = 350, m = { ["Anna-Mockrealm"] = { cls = "PALADIN", secs = 50 } } } })
    check(d.cur and d.cur.start == 300 and d.cur.id == 5, "(a) the newer open record became ours")
    check(#d.list == 2 and d.list[1].start == 50 and d.list[1].id == 6 and d.list[2].id == 4,
        "(a) closed ones get ids after ours, oldest first")
    -- (b) It started before our last stop: closed into the list, packed, oldest first.
    local d2 = { n = 4, list = { { id = 4, start = 100, stop = 400, m = {}, packed = true } } }
    G.MergeOlder(d2, { n = 2, list = { { id = 1, start = 50, stop = 60, m = {}, packed = true } },
        cur = { id = 2, start = 300, last = 350, m = { ["Anna-Mockrealm"] = { cls = "PALADIN", secs = 50 } } } })
    check(d2.cur == nil and #d2.list == 3, "(b) the older open record was closed into the list")
    check(d2.list[1].start == 50 and d2.list[2].start == 300 and d2.list[2].stop == 350 and d2.list[2].packed
        and d2.list[3].id == 4, "(b) closed at its last time, packed, oldest first")
    check(d2.list[1].id == 5 and d2.list[2].id == 6, "(b) ids after ours")
    -- (c) We have no records: it becomes ours.
    local d3 = { n = 0, list = {} }
    G.MergeOlder(d3, { list = {}, cur = { id = 9, start = 10, last = 20, m = {} } })
    check(d3.cur and d3.cur.id == 1, "(c) an open record becomes ours when we have none")
end

---------------------------------------------------------------------------
-- Byte order. Lua's < on strings follows the collation locale (strcoll):
-- under a real locale "\195\137mile" sorts before "Zoe", by bytes after it.
-- The test runs under such a locale when the machine has one, so a sort
-- left on < gives the other order and fails; the locale is put back after.
local E_ = "\195\137"   -- "É" in UTF-8 (0xC3: after every ASCII letter)
local function underLocale(fn)
    local set = os and os.setlocale
    local was = set and set(nil, "collate") or "C"
    local got
    if set then
        for _, l in ipairs({ "", "en_US.UTF-8", "English_United States.1252", "en-US", "de_DE.UTF-8" }) do
            if set(l, "collate") and (E_ .. "mile") < "Zoe" and "abe" < "Zed" then got = l break end
        end
        if not got then set(was, "collate") end
    end
    local ok, err = pcall(fn, got)
    if set then set(was, "collate") end
    if not ok then error(err, 0) end
end

local function before(text, a, b)
    local i, j = text:find(a, 1, true), text:find(b, 1, true)
    return i ~= nil and j ~= nil and i < j
end

scenarios.export_byte_order = function()
    underLocale(function(locale)
        local ns = setup()
        local E, G = ns.Export, ns.Groups
        local t0 = NOW - 10000
        local s = add(ns, { start = t0, stop = t0 + 3600, so = 0 }, {
            mem(E_ .. "mile-Mockrealm", "MAGE", 20, t0, t0 + 3600, 1800),
            mem("Zoe-Mockrealm", "PRIEST", 20, t0, t0 + 3600, 1800),
        })
        G.AddBench(s, E_ .. "va-Mockrealm")
        G.AddBench(s, "Zed-Mockrealm")
        local r = E.Compose()
        local where = " (collation " .. tostring(locale or "C only") .. ")"
        check(r and before(r.text, "\nR^Zoe^", "\nR^" .. E_ .. "mile^"), "R lines by bytes: Zoe first" .. where)
        check(before(r.text, "\nB^Zed^", "\nB^" .. E_ .. "va^"), "B lines by bytes: Zed first" .. where)
        check(TestValidate(r.text, E.LIMITS) and E.Validate(r.text) == true, "valid")
        -- Over the line limit with the same time: the one first by bytes stays.
        E.LIMITS.rLines = 2
        local r2 = E.Compose()
        check(r2 and r2.text:find("\nR^Zoe^", 1, true) and not r2.text:find("\nR^" .. E_ .. "mile^", 1, true),
            "equal time over the limit: decided by bytes" .. where)
    end)
end

-- A bundle made again keeps its one entry where it stands.
scenarios.export_exports_in_place = function()
    local ns = setup()
    local E, G = ns.Export, ns.Groups
    local s = partyRecord(ns)
    raidRecord(ns)
    local a = E.Compose({ only = { [s] = true } })
    local b = E.Compose()
    check(a and b and a.crc ~= b.crc, "two bundles")
    MOCK.now = NOW + 600
    local c = E.Compose({ only = { [s] = true } })
    check(c and c.crc == a.crc, "the first made again: same bytes")
    local list = G.Store().exports
    check(#list == 2, "one entry per bundle: " .. #list)
    check(list[1].crc == a.crc and list[2].crc == b.crc, "the re-made bundle keeps its place")
    check(list[1].at == NOW + 600, "and its entry is refreshed")
end

---------------------------------------------------------------------------
-- D-162: format characters, the guild, combining marks.
local FORMAT_CHARS = {
    "\194\173",             -- U+00AD soft hyphen
    "\216\128",             -- U+0600
    "\224\162\144",         -- U+0890
    "\226\128\139",         -- U+200B zero width space
    "\226\128\168",         -- U+2028 line separator
    "\226\128\169",         -- U+2029 paragraph separator
    "\226\128\174",         -- U+202E right-to-left override
    "\226\129\166",         -- U+2066
    "\239\187\191",         -- U+FEFF
    "\240\157\133\179",     -- U+1D173
    "\243\160\129\129",     -- U+E0041 tag letter
}

scenarios.export_d162_text = function()
    local ns = setup()
    local E, G = ns.Export, ns.Groups
    for i, ch in ipairs(FORMAT_CHARS) do
        check(E.Sanitize("a" .. ch .. "b") == "a b", "format character " .. i .. " becomes a space")
        check(E.CleanLen("a" .. ch .. "b") == nil, "format character " .. i .. " is not clean text")
    end
    check(E.Sanitize("Zo\195\171\226\128\139") == "Zo\195\171 ", "after a letter too")
    check(E.RealmOk("Mockrealm") and not E.RealmOk("Mock\226\128\139realm"), "a realm with a format character")
    check(not E.RealmOk("Mocke\204\129realm"), "a realm with a combining mark")
    check(not E.NameOk("Zoe\204\129"), "a name with a combining mark")

    local t0 = NOW - 10000
    local s = add(ns, { start = t0, stop = t0 + 3600, so = 0, zones = { ["West\226\128\174fall"] = 3600 } }, {
        mem("Zoe\204\129-Mockrealm", "MAGE", 20, t0, t0 + 3600, 1800),
        mem("Mira-Mockrealm", "PRIEST", 20, t0, t0 + 3600, 1800),
    })
    G.SetNote(s, "Mira-Mockrealm", "back\226\128\168soon\194\173")
    local r, rep = E.Compose()
    check(r and not r.text:find("Zoe", 1, true) and why(rep, "name") == 1, "a combining-mark name left out and counted")
    check(r.text:find("^back soon ^?\n") or r.text:find("back soon \n", 1, true), "note cleaned: " .. r.text)
    check(r.text:find("\nE^party-", 1, true) and r.text:find("^West fall^", 1, true), "zone cleaned")
    for _, ch in ipairs(FORMAT_CHARS) do check(not r.text:find(ch, 1, true), "no format character in the bundle") end
    check(TestValidate(r.text, E.LIMITS) and E.Validate(r.text) == true, "valid")
end

scenarios.export_d162_guild_required = function()
    local ns = setup()
    local E = ns.Export
    partyRecord(ns)
    local mine = ns.Guild.Mine
    for _, g in ipairs({ "", "\226\128\139", "\226\128\174\239\187\191" }) do
        ns.Guild.Mine = function() return g end
        local r, rep = E.Compose()
        check(r == nil and rep.refused == "guild", "a guild with no readable name is refused: " .. #g)
    end
    ns.Guild.Mine = mine
    local r = E.Compose()
    check(r and r.text:find("\nG^Brave Souls^", 1, true), "the guild named")
end

-- The bundles remembered are trimmed by age: one made again stays.
scenarios.export_exports_trim_oldest = function()
    local ns = setup()
    local E, G = ns.Export, ns.Groups
    E.LIMITS.exportsKept = 2
    local s = partyRecord(ns)
    local s2 = raidRecord(ns)
    local a = E.Compose({ only = { [s] = true } })
    MOCK.now = NOW + 10
    local b = E.Compose({ only = { [s2] = true } })
    MOCK.now = NOW + 20
    check(E.Compose({ only = { [s] = true } }).crc == a.crc, "the first made again")
    MOCK.now = NOW + 30
    local c = E.Compose()
    check(c.crc ~= a.crc and c.crc ~= b.crc, "a third bundle")
    local list = G.Store().exports
    check(#list == 2 and list[1].crc == a.crc and list[2].crc == c.crc,
        "the refreshed bundle kept, the oldest other one gone: " .. tostring(list[1] and list[1].crc))
end

---------------------------------------------------------------------------
-- D-167: default-ignorable characters and spaces other than U+0020, letters
-- without modifier letters, realms without doubled spaces, nothing before
-- 2024, the number bounds.
local IGNORABLE = {
    "\194\160",             -- U+00A0 no-break space (Zs)
    "\205\143",             -- U+034F combining grapheme joiner
    "\225\133\159",         -- U+115F Hangul choseong filler
    "\225\154\128",         -- U+1680 ogham space mark (Zs)
    "\225\160\139",         -- U+180B variation selector
    "\226\128\128",         -- U+2000 en quad (Zs)
    "\226\128\138",         -- U+200A hair space (Zs)
    "\226\128\175",         -- U+202F narrow no-break space (Zs)
    "\226\129\159",         -- U+205F medium mathematical space (Zs)
    "\226\129\165",         -- U+2065
    "\227\128\128",         -- U+3000 ideographic space (Zs)
    "\227\133\164",         -- U+3164 Hangul filler
    "\239\184\143",         -- U+FE0F variation selector 16
    "\239\190\160",         -- U+FFA0 halfwidth Hangul filler
    "\239\191\176",         -- U+FFF0
    "\243\160\128\128",     -- U+E0000
    "\243\160\132\128",     -- U+E0100 variation selector 17
}

scenarios.export_d167_chars = function()
    local ns = setup()
    local E, G = ns.Export, ns.Groups
    for i, ch in ipairs(IGNORABLE) do
        check(E.Sanitize("a" .. ch .. "b") == "a b", "ignorable / space " .. i .. " becomes a space in free text")
        check(not E.RealmOk("Mock" .. ch .. "realm"), "ignorable / space " .. i .. " refused in a realm")
        check(not E.NameOk("Mi" .. ch .. "ra"), "ignorable / space " .. i .. " refused in a name")
    end
    check(E.Sanitize("plain text") == "plain text", "ASCII untouched")
    check(E.Sanitize("Zo\195\171 \230\151\165\237\149\156") == "Zo\195\171 \230\151\165\237\149\156", "letters untouched")
    -- Modifier letters (Lm) are not name letters: U+02B0, U+3005, U+A015.
    for _, lm in ipairs({ "\202\176", "\227\128\133", "\234\128\149" }) do
        check(not E.NameOk("Mira" .. lm), "a modifier letter refused in a name")
    end
    check(E.NameOk("\195\137lodie") and E.NameOk("Zo\195\171 Ash"), "real letters still pass")
    -- Realms: one space between words, never two.
    check(E.RealmOk("Mock Realm") and not E.RealmOk("Mock  Realm"), "a doubled space refused in a realm")

    local t0 = NOW - 10000
    local s = add(ns, { start = t0, stop = t0 + 3600, so = 0, zones = { ["West\194\160fall"] = 3600 } }, {
        mem("Mira-Mock\194\160realm", "PRIEST", 20, t0, t0 + 3600, 1800),
        mem("Zed-Mock  Realm", "MAGE", 20, t0, t0 + 3600, 1800),
        mem("Buddy-Mockrealm", "WARRIOR", 20, t0, t0 + 3600, 1800),
    })
    G.SetNote(s, "Buddy-Mockrealm", "see\227\128\128you\227\133\164")
    local r, rep = E.Compose()
    check(r and why(rep, "realm") == 2, "both realms left out and counted: " .. why(rep, "realm"))
    check(not r.text:find("Mira", 1, true) and not r.text:find("Zed", 1, true), "neither in the bundle")
    check(r.text:find("^see you ^?\n") or r.text:find("see you \n", 1, true), "note cleaned: " .. r.text)
    check(r.text:find("^West fall^", 1, true), "zone cleaned")
    for _, ch in ipairs(IGNORABLE) do check(not r.text:find(ch, 1, true), "no ignorable in the bundle") end
    check(TestValidate(r.text, E.LIMITS) and E.Validate(r.text) == true, "valid")
end

-- A group from before 2024 (after the offset) is left out and counted, never moved.
scenarios.export_d167_old_group = function()
    local ns = setup()
    local E = ns.Export
    local FLOOR = 1704067200
    add(ns, { start = FLOOR - 7200, stop = FLOOR - 3600, so = 0 }, {
        mem("Buddy-Mockrealm", "WARRIOR", 20, FLOOR - 7200, FLOOR - 3600, 3600) })
    -- Starts in 2024 on the client, before it on the server.
    add(ns, { start = FLOOR + 60, stop = FLOOR + 3600, so = -120 }, {
        mem("Buddy-Mockrealm", "WARRIOR", 20, FLOOR + 60, FLOOR + 3600, 3000) })
    local s = add(ns, { start = NOW - 10000, stop = NOW - 6400, so = 0 }, {
        mem("Buddy-Mockrealm", "WARRIOR", 20, NOW - 10000, NOW - 6400, 3600) })
    local r, rep = E.Compose()
    check(r and why(rep, "old") == 2, "both old groups counted: " .. why(rep, "old"))
    check(r.blocks == 1 and r.text:find("\nE^party-" .. (NOW - 10000) .. "^", 1, true), "the 2026 group sent")
    for n in r.text:gmatch("%^(%d%d%d%d%d%d%d%d%d%d)%f[^%d]") do
        check(tonumber(n) >= FLOOR, "no time before 2024: " .. n)
    end
    check(TestValidate(r.text, E.LIMITS) and E.Validate(r.text) == true, "valid")
    check(ns.Export.WHY.old and not ns.Export.WHY.old:find("bot"), "the reason has words")
end

-- The validator refuses what D-167 bounds; seq and stripVersion stay in 31 bits.
scenarios.export_d167_bounds = function()
    local ns = setup()
    local E = ns.Export
    local L = E.LIMITS
    local head = { "TALOD-SESSION^1", gLine(ns) }
    local good = join(head, partyLines(), CHAT_LINES)
    check(E.Validate(bundle(good)) == true and TestValidate(bundle(good), L), "the good one")
    local function swap(i, line)
        local t = {}
        for k, l in ipairs(good) do t[k] = l end
        t[i] = line
        return t
    end
    local cases = {
        { "seq over 31 bits", swap(11, "X^2147483648^1800001000^1800005000^1") },
        { "stripVersion over 31 bits", swap(11, "X^1^1800001000^1800005000^2147483648") },
        { "X before 2024", swap(11, "X^1^1704067199^1704070000^1") },
        { "H longer than an hour", swap(16, "H^1800003600^1800007201^2") },
        { "H count over 100000", swap(16, "H^1800003600^1800007199^100001") },
        { "E before 2024", swap(4, "E^party-1^1704060000^1704063600^The Deadmines^party^Tester^Mockrealm") },
    }
    for _, c in ipairs(cases) do
        local t = bundle(c[2])
        check(E.Validate(t) ~= true, "Export.Validate refuses: " .. c[1])
        check(not TestValidate(t, L), "the test copy refuses: " .. c[1])
    end
    check(E.Validate(bundle(swap(11, "X^2147483647^1800001000^1800005000^2147483647"))) == true, "31 bits exactly: taken")
    check(E.Validate(bundle(swap(16, "H^1800003600^1800007200^100000"))) == true, "an hour and 100000 exactly: taken")
end

-- D-172: an X window of any length is valid (only from < to is checked):
-- 20 days and 400 days are taken; to at or before from is still refused.
scenarios.export_d172_x_window = function()
    local ns = setup()
    local E = ns.Export
    local L = E.LIMITS
    local head = { "TALOD-SESSION^1", gLine(ns) }
    local good = join(head, partyLines(), CHAT_LINES)
    local function swap(line)
        local t = {}
        for k, l in ipairs(good) do t[k] = l end
        t[11] = line
        return bundle(t)
    end
    for _, days in ipairs({ 20, 400 }) do
        local t = swap("X^1^" .. (1800005000 - days * 86400) .. "^1800005000^1")
        check(E.Validate(t) == true and TestValidate(t, L), "an X window of " .. days .. " days is taken")
    end
    local bad = swap("X^1^1800005000^1800005000^1")
    check(E.Validate(bad) ~= true and not TestValidate(bad, L), "from = to is still refused")
end

---------------------------------------------------------------------------
-- Event parties (TC10 D-1503): a flagged group carries V^event^<flaggedUnix>
-- right after E, in server time, inside the block's span.
---------------------------------------------------------------------------
local function withV(lines, at)
    local out = {}
    for i, l in ipairs(lines) do
        out[#out + 1] = l
        if i == 2 then out[#out + 1] = "V^event^" .. at end
    end
    return out
end

scenarios.export_event_party_flag = function()
    local ns = setup()
    local E = ns.Export
    local s = partyRecord(ns)
    s.evt = P0 + 600
    local r = E.Compose()
    -- The offset measured on the build is 120 (as in the party sample).
    local want = bundle(join({ "TALOD-SESSION^1", gLine(ns) }, withV(partyLines(), P0 + 600 + 120)))
    check(r and r.text == want, "flagged party byte for byte:\n" .. tostring(r and r.text) .. "\nwanted:\n" .. want)
    check(r.rows == 9, "END counts the V line: " .. tostring(r.rows))
    local ok, why = TestValidate(r.text, E.LIMITS)
    check(ok, "strict rules: " .. tostring(why))
    check(E.Validate(r.text) == true, "Export.Validate agrees")
end

local function clampCase(evt, at, what)
    return function()
        local ns = setup()
        local E = ns.Export
        local s = partyRecord(ns)
        s.evt = evt
        local r = E.Compose()
        local want = bundle(join({ "TALOD-SESSION^1", gLine(ns) }, withV(partyLines(), at)))
        check(r and r.text == want, what .. ":\n" .. tostring(r and r.text))
        check(E.Validate(r.text) == true and TestValidate(r.text, E.LIMITS), "valid: " .. what)
    end
end
-- Flagged after it ended (Groups.SetEvent then takes the start, but older
-- records or a clock step may not): the time stays inside the span.
scenarios.export_event_party_flag_after_end = function() clampCase(P0 + 99999, 1799993720, "after the end: the end")() end
scenarios.export_event_party_flag_before_start = function() clampCase(P0 - 500, 1799990120, "before the start: the start")() end

scenarios.export_event_party_validator = function()
    local ns = setup()
    local E = ns.Export
    local L = E.LIMITS
    local head = { "TALOD-SESSION^1", gLine(ns) }
    local good = join(head, withV(partyLines(), 1799990720), CHAT_LINES)
    check(E.Validate(bundle(good)) == true and TestValidate(bundle(good), L), "the good one with a V line")
    local function swap(i, line)
        local t = {}
        for k, l in ipairs(good) do t[k] = l end
        t[i] = line
        return t
    end
    local function insert(i, line)
        local t = {}
        for k, l in ipairs(good) do
            if k == i then t[#t + 1] = line end
            t[#t + 1] = l
        end
        return t
    end
    local cases = {
        { "V kind", swap(5, "V^raid^1799990720") },
        { "V field count", swap(5, "V^event^1799990720^x") },
        { "V before the start", swap(5, "V^event^1799990119") },
        { "V after the end", swap(5, "V^event^1799993721") },
        { "V leading zero", swap(5, "V^event^01799990720") },
        { "two V lines", insert(6, "V^event^1799990720") },
        { "V after R", insert(7, "V^event^1799990720") },
    }
    for _, c in ipairs(cases) do
        local t = bundle(c[2])
        check(E.Validate(t) ~= true, "Export.Validate refuses: " .. c[1])
        check(not TestValidate(t, L), "the test copy refuses: " .. c[1])
    end
    for _, at in ipairs({ 1799990120, 1799993720 }) do
        local t = bundle(swap(5, "V^event^" .. at))
        check(E.Validate(t) == true and TestValidate(t, L), "V at the span's edge is taken: " .. at)
    end
end

-- The V line counts toward the block's bytes: a block one byte over its
-- limit only because of the V line loses a line.
scenarios.export_event_party_flag_bytes = function()
    local ns = setup()
    local E = ns.Export
    local L = E.LIMITS
    local s = partyRecord(ns)
    s.evt = P0 + 600
    local r = E.Compose()
    local block = r.text:match("(TALOD%-ATT%^1\n.-)END")
    check(block and block:find("\nV^event^", 1, true), "the flagged block")
    local full = #block
    L.blockBytes = full
    r = E.Compose()
    check(r.text:match("(TALOD%-ATT%^1\n.-)END") == block, "at its exact size: every line kept")
    L.blockBytes = full - 1
    local rep
    r, rep = E.Compose()
    local cut = r.text:match("(TALOD%-ATT%^1\n.-)END")
    check(cut and #cut <= full - 1 and cut:find("\nV^event^", 1, true), "one byte less: a line goes, V stays: " .. tostring(cut and #cut))
    check(why(rep, "bytes") >= 1, "counted as bytes")
    check(TestValidate(r.text, L) and E.Validate(r.text) == true, "valid")
end
