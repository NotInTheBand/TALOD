-- TALOD - Export: the session bundle an officer copies into the guild's
-- attendance bot at the end of a play session (format TALOD-SESSION v1, with
-- TALOD-ATT v1 blocks from the party / raid records and an optional
-- TALOD-CHAT v1 block from the guild chat log), and the receipt check that
-- marks what the bot took.
--
-- Nothing here sends anything: the bundle is text for the copy box, the
-- receipt is a code the officer types back.
--
-- The receiving side refuses a whole bundle when one rule breaks, so every
-- rule is kept here: free text loses "^", "|" and control characters; a name
-- that is not one or two parts of letters is left out and counted (never
-- guessed); the block, line and bundle limits are applied with a report of
-- what was left out and why. Times are server time: the record's client time
-- plus its stored offset (Groups.RecordOffset), the same for every value of
-- the record, so a record exported again gives the same bytes.
--
-- The bundle is built as a background job (Data.Step between lines): a full
-- bundle is hundreds of kilobytes and its checksum a few million byte steps.

local ADDON_NAME, ns = ...
local S = ns.Secret

local Export = {}
ns.Export = Export

local floor = math.floor

-- The format's header names. The receiving side's spec fixes them; they are
-- built from Brand.lua like every other use of the name (a rename of the
-- addon must keep the spec's spelling here).
local FORMAT = ns.NAME
local SESSION_HEAD = FORMAT .. "-SESSION^1"
local ATT_HEAD = FORMAT .. "-ATT^1"
local CHAT_HEAD = FORMAT .. "-CHAT^1"
local ROSTER_HEAD = FORMAT .. "-ROSTER^1"
local BANK_HEAD = FORMAT .. "-BANK^1"
local TRACK_HEAD = FORMAT .. "-TRACK^1"
Export.SESSION_HEAD, Export.ATT_HEAD, Export.CHAT_HEAD = SESSION_HEAD, ATT_HEAD, CHAT_HEAD
Export.ROSTER_HEAD, Export.BANK_HEAD, Export.TRACK_HEAD = ROSTER_HEAD, BANK_HEAD, TRACK_HEAD
local byte, sub, format, concat = string.byte, string.sub, string.format, table.concat

Export.LIMITS = {
    blocks = 32,            -- ATT blocks per bundle (the oldest unsubmitted first)
    rLines = 200,           -- R lines per block
    bLines = 100,           -- B lines per block
    blockBytes = 65536,     -- bytes per ATT block (its lines, each with its LF)
    bundleBytes = 786432,   -- bytes per bundle
    chatRows = 20000,       -- K, S, P, C, H and M rows of the chat block
    lineBytes = 480,        -- bytes per line
    rowCount = 40000,       -- lines between line 1 and END
    span = 86400,           -- seconds per block: a longer record is cut
    exportsKept = 8,        -- recent bundles the receipt check knows
    rosterMembers = 1000,   -- N lines of the roster block (a guild's cap)
    rosterText = 64,        -- characters of a roster zone, note or officer note
    rosterFresh = 300,      -- seconds: an older copy of the game's member list is refused (Review EOD-T1)
    bankGifts = 3000,       -- D lines of the bank block (TALOD-BANK v1, D-2100)
    bankItemCount = 10000,  -- units of one item in one gift
    trackReads = 1008,      -- T lines of the track block (TALOD-TRACK v1, D-2401): a week of ten-minute reads
    trackSeen = 20000,      -- P lines of the track block
    trackGap = 300,         -- seconds: two reads of one block at least this far apart
    trackWaiting = 100000,  -- the V line's "reads kept back" field
    trackBytes = 262144,    -- bytes one export gives the track block (the rest wait), so the chat keeps its room
}

local INSTANCE_TYPES = { none = true, party = true, raid = true, pvp = true, arena = true, scenario = true }
Export.INSTANCE_TYPES = INSTANCE_TYPES

local function Step() if ns.Data and ns.Data.Step then ns.Data.Step() end end
local function ByteLess(a, b) return ns.Utils.ByteLess(a, b) end
local function Num(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge end

-- Unsigned decimal, no leading zeros, no "-0".
local function Fmt(n)
    n = floor(n)
    -- n <= 0, not n < 0: floor(-0.0) is -0.0, which "%.0f" writes as "-0".
    if n <= 0 then n = 0 end
    return format("%.0f", n)
end
Export.Fmt = Fmt

---------------------------------------------------------------------------
-- CRC-32 (zlib / ISO-HDLC: reflected polynomial 0xEDB88320, init and final
-- XOR 0xFFFFFFFF). The game's bit library when it passes the check value;
-- plain arithmetic otherwise (nibble XOR table), so a client without one
-- still gets the right value, only slower.
---------------------------------------------------------------------------
local POLY = 0xEDB88320
local INIT = 4294967295
local TWO32 = 4294967296

local function Hex(v)
    v = v % TWO32
    return format("%04x%04x", floor(v / 65536), v % 65536)
end

local function Final(crc) return Hex(INIT - (crc % TWO32)) end

local XOR4 = {}
for a = 0, 15 do
    for b = 0, 15 do
        local r, p, x, y = 0, 1, a, b
        for _ = 1, 4 do
            if x % 2 ~= y % 2 then r = r + p end
            x, y, p = floor(x / 2), floor(y / 2), p * 2
        end
        XOR4[a * 16 + b] = r
    end
end

-- XOR of two non-negative 32-bit numbers.
local function AXor(a, b)
    local r, p = 0, 1
    for _ = 1, 8 do
        r = r + XOR4[(a % 16) * 16 + b % 16] * p
        a, b, p = floor(a / 16), floor(b / 16), p * 16
    end
    return r
end

local function ArithUpdater()
    local t = {}
    for i = 0, 255 do
        local c = i
        for _ = 1, 8 do
            if c % 2 == 1 then c = AXor(floor(c / 2), POLY) else c = floor(c / 2) end
        end
        t[i] = c
    end
    return function(crc, s)
        crc = crc % TWO32
        for i = 1, #s do
            local low, b = crc % 256, byte(s, i)
            local idx = XOR4[(low % 16) * 16 + b % 16] + XOR4[floor(low / 16) * 16 + floor(b / 16)] * 16
            crc = AXor(t[idx], floor(crc / 256))
        end
        return crc
    end
end

local function LibUpdater(lib)
    local bxor, band, rshift = lib.bxor, lib.band, lib.rshift
    local t = {}
    for i = 0, 255 do
        local c = i
        for _ = 1, 8 do
            if band(c, 1) == 1 then c = bxor(rshift(c, 1), POLY) else c = rshift(c, 1) end
        end
        t[i] = c
    end
    return function(crc, s)
        for i = 1, #s do
            crc = bxor(t[band(bxor(crc, byte(s, i)), 255)], rshift(crc, 8))
        end
        return crc
    end
end

local Update
do
    local lib = type(bit) == "table" and bit or nil   -- the game's bit library (absent: pure Lua)
    if lib and type(lib.bxor) == "function" and type(lib.band) == "function" and type(lib.rshift) == "function" then
        local ok, fn = pcall(LibUpdater, lib)
        local good = ok and pcall(function() return Final(fn(INIT, "123456789")) == "cbf43926" end)
        if good and Final(fn(INIT, "123456789")) == "cbf43926" then
            Update = fn
            Export.CRC_PATH = "bit"
        end
    end
    if not Update then
        Update = ArithUpdater()
        Export.CRC_PATH = "arith"
    end
end

function Export.CrcInit() return INIT end
function Export.CrcUpdate(crc, s) return Update(crc, s) end
function Export.CrcFinal(crc) return Final(crc) end
-- 8 lower-case hex digits.
function Export.Crc(s) return Final(Update(INIT, s)) end

---------------------------------------------------------------------------
-- Text rules
---------------------------------------------------------------------------
-- One UTF-8 character at i: code point and size; nil for a malformed,
-- overlong or surrogate sequence (the receiving side reads strict UTF-8).
local function Decode(s, i)
    local c = byte(s, i)
    if not c then return nil end
    if c < 0x80 then return c, 1 end
    local n, cp, min
    if c >= 0xC2 and c <= 0xDF then n, cp, min = 1, c - 0xC0, 0x80
    elseif c >= 0xE0 and c <= 0xEF then n, cp, min = 2, c - 0xE0, 0x800
    elseif c >= 0xF0 and c <= 0xF4 then n, cp, min = 3, c - 0xF0, 0x10000
    else return nil end
    for k = 1, n do
        local b = byte(s, i + k)
        if not b or b < 0x80 or b > 0xBF then return nil end
        cp = cp * 64 + (b - 0x80)
    end
    if cp < min or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then return nil end
    return cp, n + 1
end
Export.Decode = Decode

-- Control, format and separator characters (Utils.FormatChar). The fast path
-- in Sanitize never gets here for plain ASCII: only bytes >= 0x80, controls,
-- "^" and "|" reach the decoder.
local function Control(cp) return ns.Utils.FormatChar(cp) end

-- Free text as the bundle takes it: "^", "|", control characters and broken
-- UTF-8 become a space; at most maxChars characters (whole characters).
function Export.Sanitize(text, maxChars)
    if type(text) ~= "string" then return "" end
    if not text:find("[%z\1-\31\127-\255%^|]") then
        if maxChars and #text > maxChars then return sub(text, 1, maxChars) end
        return text
    end
    local out, n, i, len = {}, 0, 1, #text
    while i <= len do
        if maxChars and n >= maxChars then break end
        local cp, size = Decode(text, i)
        if not cp then
            out[#out + 1], size = " ", 1
        elseif Control(cp) or cp == 94 or cp == 124 then
            out[#out + 1] = " "
        else
            out[#out + 1] = sub(text, i, i + size - 1)
        end
        n, i = n + 1, i + size
    end
    return concat(out)
end
local Sanitize = Export.Sanitize

-- A guild name as the bundle carries it, in the G line and in every R line
-- alike: the receiving side matches guilds byte for byte (no trim, no
-- collapsing), so both go through this one function.
function Export.GuildText(g)
    return Sanitize(type(g) == "string" and g or "", 32)
end
local GuildText = Export.GuildText

-- Characters in a valid string; nil when it is not clean text (broken UTF-8,
-- a control character, "^" or "|").
local function CleanLen(s)
    if type(s) ~= "string" then return nil end
    local n, i, len = 0, 1, #s
    while i <= len do
        local cp, size = Decode(s, i)
        if not cp or Control(cp) or cp == 94 or cp == 124 then return nil end
        n, i = n + 1, i + size
    end
    return n
end
Export.CleanLen = CleanLen

-- Letters a player name can hold. Kept to scripts the game's names use
-- (Latin with its accents, Greek, Cyrillic, Hangul, CJK); a name with
-- anything else is left out and counted, never sent half right.
local function IsLetter(cp)
    if cp < 0x80 then return (cp >= 65 and cp <= 90) or (cp >= 97 and cp <= 122) end
    if cp >= 0xC0 and cp <= 0x24F then return cp ~= 0xD7 and cp ~= 0xF7 end
    if cp == 0x386 or (cp >= 0x388 and cp <= 0x38A) or cp == 0x38C or (cp >= 0x38E and cp <= 0x3A1)
        or (cp >= 0x3A3 and cp <= 0x3CE) then return true end
    if (cp >= 0x400 and cp <= 0x481) or (cp >= 0x48A and cp <= 0x52F) then return true end
    if cp >= 0x1E00 and cp <= 0x1EFF then return true end
    if cp >= 0xAC00 and cp <= 0xD7A3 then return true end
    if cp >= 0x4E00 and cp <= 0x9FFF then return true end
    return false
end
Export.IsLetter = IsLetter

-- One part, or "First Surname" joined by one space: letters only, the first
-- part 2-12 letters, 40 characters in all.
function Export.NameOk(name)
    if type(name) ~= "string" or name == "" then return false end
    local parts, letters, total, first, i = 1, 0, 0, nil, 1
    while i <= #name do
        local cp, size = Decode(name, i)
        if not cp then return false end
        if cp == 32 then
            if letters == 0 or parts == 2 then return false end
            parts, first, letters = 2, letters, 0
        elseif IsLetter(cp) then
            letters = letters + 1
        else
            return false
        end
        total, i = total + 1, i + size
    end
    if letters == 0 then return false end
    first = first or letters
    return first >= 2 and first <= 12 and total <= 40
end
local NameOk = Export.NameOk

-- 1-32 characters of clean text, no space at either end.
function Export.RealmOk(realm)
    local n = CleanLen(realm)
    if not (n ~= nil and n >= 1 and n <= 32 and byte(realm, 1) ~= 32 and byte(realm, -1) ~= 32) then return false end
    if realm:find("  ", 1, true) then return false end
    -- A combining mark: the receiving side normalizes names, Lua cannot (left out, counted).
    local i = 1
    while i <= #realm do
        local cp, size = Decode(realm, i)
        if ns.Utils.CombiningMark(cp) then return false end
        i = i + size
    end
    return true
end
local RealmOk = Export.RealmOk

local function ClassOk(c) return type(c) == "string" and #c >= 1 and #c <= 20 and not c:find("[^A-Z]") end
local function LevelOk(l) return Num(l) and l >= 1 and l <= 99 and l == floor(l) end

-- "Name-Realm" the server's way -> name, realm (nil when either is missing).
-- TIS compares members by NFC + lowercase; Lua has no NFC, and names with a
-- combining mark are refused before they get here, so lowercase is the key.
local function MemberKey(name, realm) return (name .. "-" .. realm):lower() end

local function SplitKey(key)
    if type(key) ~= "string" then return nil end
    local name, realm
    if ns.Guild and ns.Guild.Split then name, realm = ns.Guild.Split(key) else name, realm = key:match("^(.+)%-([^%-%s]+)$") end
    if type(name) ~= "string" or name == "" or type(realm) ~= "string" or realm == "" then return nil end
    return name, realm
end
Export.SplitKey = SplitKey

local function Version()
    local v = tostring(ns.VERSION or ""):gsub("[^0-9A-Za-z%.%-]", "")
    if v == "" then v = "0" end
    return sub(v, 1, 20)
end

---------------------------------------------------------------------------
-- What was left out (the export screen lists it)
---------------------------------------------------------------------------
Export.WHY = {
    name = "a name the game hid or your guild's bot cannot read",
    realm = "no realm known",
    class = "class not seen",
    level = "level not seen",
    late = "joined after the first 24 hours of a long group",
    dup = "listed twice",
    rlimit = "more than 200 players in one group (least time first)",
    blimit = "more than 100 benched players in one group",
    line = "line too long",
    bytes = "group too large for one block (least time first)",
    bench = "benched player also in the group",
    cut = "group longer than 24 hours: cut at 24 hours",
    short = "group with no length",
    old = "group time before 2024 (the clock was set wrong)",
    same = "another group started the same minute",
    self = "your own line could not be written (name, class or level)",
    time = "server time not readable",
    empty = "no players left to send",
    more = "older groups first: these go in the next export",
    full = "bundle full: these go in the next export",
    chat_big = "guild chat too large for this bundle",
    chat_bad = "guild chat block not readable",
    chat_rows = "guild chat lines, hidden-line counts or log entries that could not be sent as they were",
    h_cap = "hidden-line counts over 100,000 in an hour, sent as 100,000",
    exname = "your own name can't be read, and your guild's bot needs it",
    guild = "you are not in a guild",
    ready = "not closed and saved yet",
    roster_noguild = "guild roster: you are not in a guild",
    roster_empty = "guild roster: the game has not listed your guild yet: open the guild window, then build again",
    roster_big = "guild roster too large for this bundle",
    roster_read = "guild roster: the game did not list every member: build again in a moment",
    roster_moved = "guild roster changed while it was read: build again in a moment",
    roster_old = "guild roster: the game's member list is out of date: open the guild window, then build again",
    roster_skipped = "guild members whose name, class or level your guild's bot or website cannot take (nobody is marked as left)",
    bank_big = "guild bank gifts too many for this bundle: they go in the next export",
    bank_skipped = "guild bank gifts your guild's bot or website cannot take (a name or amount it can't read)",
    track_big = "ten-minute roster reads too many for this bundle: they go in the next export",
    track_skipped = "ten-minute roster reads your guild's bot or website cannot take (you were not in them, or a time it can't read)",
}

local function Note(report, why, n)
    n = n or 1
    local e = report.byWhy[why]
    if not e then
        e = { why = why, n = 0, text = Export.WHY[why] or why }
        report.byWhy[why] = e
        report.left[#report.left + 1] = e
    end
    e.n = e.n + n
end

local function NewReport() return { left = {}, byWhy = {}, blocks = 0, groups = 0, chatRows = 0 } end

---------------------------------------------------------------------------
-- One ATT block from one closed record
---------------------------------------------------------------------------
local function JoinLine(t) return concat(t, "^") end

local function RLine(name, realm, cls, lvl, guild, rank, subgroup, joined, left, secs, marks, note)
    local limit = Export.LIMITS.lineBytes
    local f = { "R", name, realm, cls, Fmt(lvl), guild, rank, Fmt(subgroup), Fmt(joined), Fmt(left), Fmt(secs), marks, note }
    local line = JoinLine(f)
    if #line > limit then f[13] = "" line = JoinLine(f) end
    if #line > limit then f[6], f[7] = "", "" line = JoinLine(f) end
    if #line > limit then return nil end
    return line
end

local function BLine(name, realm, note)
    local limit = Export.LIMITS.lineBytes
    local line = JoinLine({ "B", name, realm, note })
    if #line > limit then line = JoinLine({ "B", name, realm, "" }) end
    if #line > limit then return nil end
    return line
end

-- Zone and instance type shown for the block: the instance with the most
-- time, else the zone with the most time.
local function Where(s)
    local zones = ns.Groups.Zones(s)
    for _, z in ipairs(zones) do
        if type(z[3]) == "string" and z[3] ~= "none" and INSTANCE_TYPES[z[3]] then return z[1], z[3] end
    end
    if zones[1] then return zones[1][1], "none" end
    return s.zone, "none"
end

-- Your own facts for the record: as read while grouped, else what you are
-- now, stored on the record so a later export gives the same line.
-- dry: read only (the export screen judging a row), nothing stored.
local function Self(s, dry)
    local me = type(s.me) == "table" and s.me or {}
    if dry then
        local copy = {}
        for k, v in pairs(me) do copy[k] = v end
        me = copy
    end
    if not ClassOk(me.cls) then
        local _, classFile = S.CallMulti(2, UnitClass, "player")
        if ClassOk(classFile) then me.cls = classFile end
    end
    if not LevelOk(me.lvl) then
        local level = S.Call(UnitLevel, "player")
        if LevelOk(level) then me.lvl = level end
    end
    if s.me == nil then
        local g, gr
        if ns.Guild and ns.Guild.Mine then g, gr = ns.Guild.Mine() end
        if type(g) == "string" and g ~= "" then me.g, me.gr = g, gr end
    end
    if not dry then s.me = me end
    return me
end

-- Returns the block's lines (header first) and its server start, or nil and
-- why. ex = { name, realm, key }. dry: the same checks with nothing written
-- to the record (Export.Judge).
local function BuildBlock(s, so, ex, report, dry)
    local L = Export.LIMITS
    local G = ns.Groups
    local start = floor(s.start) + so
    local stopRaw = floor(s.stop or s.last) + so
    local stop = stopRaw
    if stop - start > L.span then
        stop = start + L.span
        Note(report, "cut")
    end
    if stop <= start then Note(report, "short") return nil, "short" end
    if start < ns.Utils.EXPORT_FLOOR then Note(report, "old") return nil, "old" end

    -- The officer's LATE / EARLY pre-fill, kept on the record from the first
    -- export so later exports give the same marks.
    if not dry then G.PrefillMarks(s) end

    local me = Self(s, dry)
    local raid = s.kind == "raid"
    if not (NameOk(ex.name) and RealmOk(ex.realm) and ClassOk(me.cls) and LevelOk(me.lvl)) then
        Note(report, "self")
        return nil, "self"
    end
    local function Guild(g, gr)
        local guild = GuildText(g)
        local rank = guild ~= "" and Sanitize(type(gr) == "string" and gr or "", 32) or ""
        return guild, rank
    end
    local function Sub(v) return (raid and Num(v) and v >= 1 and v <= 8) and floor(v) or 0 end

    local myGuild, myRank = Guild(me.g, me.gr)
    local selfLine = RLine(ex.name, ex.realm, me.cls, me.lvl, myGuild, myRank, Sub(me.sub), start, stop, stop - start,
        G.Marks(s, ex.key), Sanitize(G.Note(s, ex.key), 80))
    if not selfLine then Note(report, "self") return nil, "self" end

    local rows, seen = {}, { [MemberKey(ex.name, ex.realm)] = true }
    for _, m in ipairs(G.Members(s)) do
        Step()
        local name, realm = SplitKey(m.key)
        local lvl = Num(m.lvl) and m.lvl or m.lvl0
        local joinAt = Num(m.join) and floor(m.join) + so or start
        if not name then Note(report, type(m.key) == "string" and "realm" or "name")
        elseif not NameOk(name) then Note(report, "name")
        elseif not RealmOk(realm) then Note(report, "realm")
        elseif seen[MemberKey(name, realm)] then Note(report, "dup")
        elseif not ClassOk(m.cls) then Note(report, "class")
        elseif not LevelOk(lvl) then Note(report, "level")
        elseif joinAt > stop then Note(report, "late")
        else
            seen[MemberKey(name, realm)] = true
            local joined = math.max(start, joinAt)
            local left = Num(m.left) and floor(m.left) + so or stop
            left = math.max(joined, math.min(left, stop))
            local secs = Num(m.secs) and floor(m.secs) or 0
            secs = math.max(0, math.min(secs, left - joined))
            local guild, rank = Guild(m.g, m.gr)
            local line = RLine(name, realm, m.cls, lvl, guild, rank, Sub(m.sub), joined, left, secs,
                G.Marks(s, m.key), Sanitize(G.Note(s, m.key), 80))
            if line then
                rows[#rows + 1] = { key = name .. "-" .. realm, secs = secs, line = line }
            else
                Note(report, "line")
            end
        end
    end
    -- Over the line limit: the players with the least time go (the exporter stays).
    table.sort(rows, function(a, b)
        if a.secs ~= b.secs then return a.secs > b.secs end
        return ByteLess(a.key, b.key)
    end)
    while #rows > L.rLines - 1 do
        rows[#rows] = nil
        Note(report, "rlimit")
    end

    local bench = {}
    for _, key in ipairs(G.Bench(s)) do
        local name, realm = SplitKey(key)
        if not name or not NameOk(name) then Note(report, "name")
        elseif not RealmOk(realm) then Note(report, "realm")
        elseif seen[MemberKey(name, realm)] then Note(report, "bench")
        else
            seen[MemberKey(name, realm)] = true
            local line = BLine(name, realm, Sanitize(G.Note(s, key), 80))
            if line then bench[#bench + 1] = { key = name .. "-" .. realm, line = line } else Note(report, "line") end
        end
    end
    table.sort(bench, function(a, b) return ByteLess(a.key, b.key) end)
    while #bench > L.bLines do
        bench[#bench] = nil
        Note(report, "blimit")
    end

    local zone, itype = Where(s)
    local kind = s.bg and "bg" or (raid and "raid" or "party")
    local head = { ATT_HEAD }
    local eFields = { "E", Sanitize(kind .. "-" .. Fmt(start), 80), Fmt(start), Fmt(stop), Sanitize(zone or "", 64),
        INSTANCE_TYPES[itype] and itype or "none", ex.name, ex.realm }
    local eLine = JoinLine(eFields)
    if #eLine > L.lineBytes then eFields[5] = "" eLine = JoinLine(eFields) end
    if #eLine > L.lineBytes then Note(report, "self") return nil, "self" end
    head[2] = eLine
    -- An event party (Groups.SetEvent): V^event^<server time of the flag>,
    -- inside the block's span, so the guild's bot can show which groups were
    -- events. A group flagged after it ended carries its start.
    if G.IsEvent(s) then
        local at = math.max(start, math.min(floor(s.evt) + so, stop))
        head[3] = JoinLine({ "V", "event", Fmt(at) })
    end

    -- Bytes per block: benched players go first, then the least time.
    local function Size()
        local n = 0
        for _, l in ipairs(head) do n = n + #l + 1 end
        n = n + #selfLine + 1
        for _, r in ipairs(rows) do n = n + #r.line + 1 end
        for _, b in ipairs(bench) do n = n + #b.line + 1 end
        return n
    end
    local size = Size()
    while size > L.blockBytes and #bench > 0 do
        size = size - #bench[#bench].line - 1
        bench[#bench] = nil
        Note(report, "bytes")
    end
    while size > L.blockBytes and #rows > 0 do
        size = size - #rows[#rows].line - 1
        rows[#rows] = nil
        Note(report, "bytes")
    end
    if size > L.blockBytes then Note(report, "self") return nil, "self" end

    -- Line order inside the R and B blocks carries no meaning; sorted by key
    -- so the same record always gives the same bytes (by bytes: Lua's < follows
    -- the client's locale).
    table.sort(rows, function(a, b) return ByteLess(a.key, b.key) end)
    local lines = {}
    for _, l in ipairs(head) do lines[#lines + 1] = l end
    lines[#lines + 1] = selfLine
    for _, r in ipairs(rows) do lines[#lines + 1] = r.line end
    for _, b in ipairs(bench) do lines[#lines + 1] = b.line end
    return lines, start, size
end

---------------------------------------------------------------------------
-- The guild roster block (TALOD-ROSTER v1): the whole guild as the game lists
-- it at the export, so the guild's bot or website keeps its member list in step.
-- Only a complete read goes out: the member count did not move during the
-- read and every index gave a name. A member whose name, class, level or rank
-- the bundle cannot carry is left out and counted in Y's last field; the
-- receiving side then marks nobody as gone from that roster.
---------------------------------------------------------------------------
local function OfflineSecs(y, mo, d, h)
    if not (Num(y) or Num(mo) or Num(d) or Num(h)) then return nil end
    local function V(v) return Num(v) and v > 0 and floor(v) or 0 end
    return (((V(y) * 365 + V(mo) * 30 + V(d)) * 24) + V(h)) * 3600
end

-- The client's away / busy flag: a number (1 away, 2 busy) on the newer
-- engine, "<AFK>" / "<DND>" text on older ones.
local function Status(v)
    if v == 1 or (type(v) == "string" and v:find("AFK", 1, true)) then return "AFK" end
    if v == 2 or (type(v) == "string" and v:find("DND", 1, true)) then return "DND" end
    return ""
end

local function NLine(m, cap)
    return JoinLine({ "N", m.name, m.realm, m.cls, Fmt(m.lvl), Fmt(m.rank), m.online and "1" or "0",
        m.last and Fmt(m.last) or "", m.status, Sanitize(m.zone, cap), Sanitize(m.note, cap), Sanitize(m.onote, cap) })
end

-- Returns the block's lines (TALOD-ROSTER^1 first) and { members, skipped,
-- notes, read }, or nil and why ("noguild", "empty", "big", "read", "moved").
-- GetGuildRosterInfo and GetGuildRosterLastOnline get only the indexes the
-- client itself counts (1 to GetNumGuildMembers).
function Export.RosterBlock(readUnix)
    local L = Export.LIMITS
    if not (IsInGuild and S.Call(IsInGuild) == true) then return nil, "noguild" end
    if type(GetNumGuildMembers) ~= "function" or type(GetGuildRosterInfo) ~= "function" then return nil, "read" end
    -- The client's member list is as old as its last GUILD_ROSTER_UPDATE (it can be hours old: read at login or when
    -- the window opened). The Y line carries that time, so "last online" and leavers are judged from it; a copy older
    -- than rosterFresh is refused and a fresh one asked for.
    local age = ns.Guild and ns.Guild.RosterAge and ns.Guild.RosterAge()
    if not Num(age) or age > L.rosterFresh then
        if ns.Guild and ns.Guild.RequestRoster then ns.Guild.RequestRoster() end
        return nil, "old"
    end
    readUnix = readUnix - floor(age)
    local total = S.Value(S.Call(GetNumGuildMembers))
    if not Num(total) or total < 1 then return nil, "empty" end
    if total > L.rosterMembers then return nil, "big" end
    local notes = ns.Guild and ns.Guild.Can and ns.Guild.Can("officerNotes") == true
    local lastOnline = type(GetGuildRosterLastOnline) == "function" and GetGuildRosterLastOnline or nil
    local V = S.Value
    local list, seen, skipped = {}, {}, 0
    for i = 1, total do
        if i % 50 == 0 then Step() end
        local ok, name, _, rank, lvl, _, zone, note, onote, online, status, cls = pcall(GetGuildRosterInfo, i)
        if not ok then return nil, "read" end
        name = V(name)
        if type(name) ~= "string" or name == "" then return nil, "read" end
        rank, lvl, cls, online = V(rank), V(lvl), V(cls), V(online)
        local full = ns.Guild and ns.Guild.FromFull and ns.Guild.FromFull(name) or name
        local n, r = SplitKey(full)
        local key = n and r and MemberKey(n, r)
        if not (n and NameOk(n) and RealmOk(r) and ClassOk(cls) and LevelOk(lvl) and Num(rank) and rank >= 0
            and rank <= 9 and rank == floor(rank)) or seen[key] then
            skipped = skipped + 1
        else
            seen[key] = true
            local on = online == true or online == 1
            local last
            if not on and lastOnline then
                local secs = OfflineSecs(S.CallMulti(4, lastOnline, i))
                if secs then
                    last = readUnix - secs
                    if last < ns.Utils.EXPORT_FLOOR then last = nil end
                end
            end
            list[#list + 1] = { key = key, name = n, realm = r, cls = cls, lvl = lvl, rank = rank, online = on,
                last = last, status = on and Status(V(status)) or "", zone = V(zone), note = V(note),
                onote = notes and V(onote) or "" }
        end
    end
    if V(S.Call(GetNumGuildMembers)) ~= total then return nil, "moved" end
    if #list == 0 then return nil, "empty" end
    -- Rank, then name: the same roster gives the same bytes.
    table.sort(list, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return ByteLess(a.key, b.key)
    end)

    local lines = { ROSTER_HEAD, JoinLine({ "Y", Fmt(readUnix), Fmt(#list), notes and "1" or "0", Fmt(skipped) }) }
    local G = ns.Guild
    local numRanks = G and G.NumRanks and G.NumRanks() or 0
    for k = 0, math.min((Num(numRanks) and numRanks or 0) - 1, 9) do
        local rn = G.RankName(k)
        lines[#lines + 1] = JoinLine({ "K", Fmt(k), Sanitize(rn, 32) })
    end
    for _, m in ipairs(list) do
        Step()
        -- Long text in several scripts can pass the line cap: shorter text, never a refused bundle.
        local line
        for _, cap in ipairs({ L.rosterText, 32, 16, 0 }) do
            line = NLine(m, cap)
            if #line <= L.lineBytes then break end
        end
        if #line > L.lineBytes then return nil, "read" end
        lines[#lines + 1] = line
    end
    return lines, { members = #list, skipped = skipped, notes = notes, read = readUnix }
end

-- The guild bank gifts not sent yet (TALOD-BANK v1, D-2100): D lines in
-- server time order, the oldest records first if more wait than one block
-- holds. offset: GetServerTime() - time(). Returns lines and { gifts, upTo,
-- key, skipped, more }, or nil and why ("none": nothing waits).
local BANK_ROUTE = { w = "W", m = "M", t = "T" }
local function Whole(v, max) return Num(v) and v == floor(v) and v >= 1 and v <= max and v or nil end
function Export.BankBlock(offset)
    local L = Export.LIMITS
    local B = ns.GuildBank
    local key = ns.Guild and ns.Guild.Key and ns.Guild.Key()
    local g = key and ns.Guild.Data()
    if not (B and type(B.Unsent) == "function" and g) then return nil, "none" end
    local list, rows, upTo, skipped, more = B.Unsent(g), {}, nil, 0, 0
    for k, rec in ipairs(list) do
        if #rows >= L.bankGifts then
            more = #list - k + 1
            break
        end
        upTo = rec.q
        local name, realm = SplitKey(rec.who)
        local route = BANK_ROUTE[rec.r]
        local t = Num(rec.t) and floor(rec.t + (offset or 0)) or nil
        local cu = rec.m ~= nil and Whole(rec.m, 2147483647) or nil
        local id = rec.m == nil and Whole(rec.i, 2147483647) or nil
        local n = id and Whole(rec.n, L.bankItemCount) or nil
        local line
        if route and name and NameOk(name) and RealmOk(realm) and t and t >= ns.Utils.EXPORT_FLOOR and (cu or n) then
            local p = route == "W" and (rec.p == "h" and "H" or "D") or "E"
            line = JoinLine({ "D", Fmt(t), p, route, name, realm, cu and Fmt(cu) or "", cu and "" or Fmt(id),
                cu and "" or Fmt(n) })
        end
        if line and #line <= L.lineBytes then
            rows[#rows + 1] = { t = t, k = k, line = line }
        else
            skipped = skipped + 1
        end
    end
    if #rows == 0 then return nil, skipped > 0 and "skipped" or "none", skipped, upTo end
    table.sort(rows, function(a, b)
        if a.t ~= b.t then return a.t < b.t end
        return a.k < b.k
    end)
    local lines = { BANK_HEAD, JoinLine({ "V", Fmt(#rows) }) }
    for _, r in ipairs(rows) do lines[#lines + 1] = r.line end
    return lines, { gifts = #rows, upTo = upTo, key = key, skipped = skipped, more = more }
end

---------------------------------------------------------------------------
-- The bundle
---------------------------------------------------------------------------
local function ServerNow()
    if type(GetServerTime) == "function" then
        local t = S.Call(GetServerTime)
        if Num(t) then return floor(t) end
    end
    local so = ns.Groups and ns.Groups.Offset and ns.Groups.Offset() or 0
    return floor(time()) + (so or 0)
end

-- The records this character may export now, oldest first by server start:
-- closed, its own, not yet submitted.
function Export.Candidates()
    local G = ns.Groups
    local me = ns.Store.Me()
    local out = {}
    for _, s in ipairs(G.Store().list) do
        if type(s) == "table" and s.c == me and s.packed and not G.IsSubmitted(s) and Num(s.start)
            and Num(s.stop or s.last) then
            out[#out + 1] = s
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Judging a record before a build: the export screen ticks only what the
-- writer would take, with the writer's own checks (BuildBlock, dry), so the
-- two cannot disagree. Errs towards "skip": a record that fails a check here
-- is never shown as ready.
---------------------------------------------------------------------------
local JUDGE_AGE = 60     -- seconds a judgement is kept (the exporter's name or level may become readable)
local judged = setmetatable({}, { __mode = "k" })

local function Exporter()
    local exKey = ns.Guild and ns.Guild.Me and ns.Guild.Me()
    local name, realm = SplitKey(exKey)
    if not (name and NameOk(name) and RealmOk(realm)) then return nil, exKey end
    return { name = name, realm = realm, key = exKey }, exKey
end

local function Candidate(s)
    local G = ns.Groups
    return type(s) == "table" and s.c == ns.Store.Me() and s.packed and not G.IsSubmitted(s) and Num(s.start)
        and Num(s.stop or s.last) and true or false
end

local function JudgeNow(s, ex)
    local G = ns.Groups
    if not (G and ns.DB()) then return "unknown" end
    if not Candidate(s) then return "skip", "ready" end
    if not ex then return "skip", "exname" end
    local guild = GuildText(ns.Guild and ns.Guild.Mine and ns.Guild.Mine())
    if not guild:find("[^ ]") then return "skip", "guild" end
    -- Read without storing: the writer stores the offset when it builds.
    local so = type(s.so) == "number" and s.so or G.Offset()
    if not Num(so) then return "skip", "time" end
    local ok, lines, why = pcall(BuildBlock, s, so, ex, NewReport(), true)
    if not ok then return "unknown" end
    if not lines then return "skip", why or "self" end
    if #lines < 3 then return "skip", "empty" end
    return "ok"
end

-- "ok", "skip" + a key of Export.WHY, or "unknown" (could not be judged).
function Export.Judge(s)
    if type(s) ~= "table" then return "unknown" end
    local ex, exKey = Exporter()
    local stamp = tostring(exKey) .. "|" .. tostring(ex ~= nil) .. "|" .. tostring(s.sub) .. "|" .. tostring(s.packed)
    local now = GetTime()
    local c = judged[s]
    if c and c.stamp == stamp and now - c.at < JUDGE_AGE then return c.res, c.why end
    local res, why = JudgeNow(s, ex)
    judged[s] = { stamp = stamp, at = now, res = res, why = why }
    return res, why
end

-- Every candidate judged, in the writer's order: off = { [record] = true }
-- for the unticked ones. A second ticked record starting the same server
-- minute as one taken is skipped, as the writer does.
-- Returns { [record] = { res, why } }.
function Export.JudgeAll(off)
    local G = ns.Groups
    off = off or {}
    local out, list = {}, {}
    for _, s in ipairs(Export.Candidates()) do
        local res, why = Export.Judge(s)
        out[s] = { res, why }
        if res == "ok" and not off[s] then
            local so = type(s.so) == "number" and s.so or G.Offset() or 0
            list[#list + 1] = { s = s, start = floor(s.start) + so }
        end
    end
    table.sort(list, function(a, b)
        if a.start ~= b.start then return a.start < b.start end
        return (a.s.id or 0) < (b.s.id or 0)
    end)
    local last
    for _, c in ipairs(list) do
        if last and c.start == last then out[c.s] = { "skip", "same" } else last = c.start end
    end
    return out
end

-- The stage of the build under way: stage ("groups" / "chat" / "check"),
-- groups done, groups in all, and whether guild chat follows; nil when no
-- build runs.
local progress
-- Export.onProgress (set by the Export tab) runs inside the build job each
-- time the stage or the group count moves: the stage line follows the job
-- without a per-frame tick.
local function Moved()
    local fn = Export.onProgress
    if fn then fn() end
end
function Export.Progress()
    if not (progress and Export.Busy()) then return nil end
    return progress.stage, progress.done, progress.total, progress.chat
end

-- opts: { chat = false to leave the guild chat out, only = { [record] = true }
-- to take only the groups the officer ticked }. Runs in one go outside
-- a job (tests) or sliced inside one (Export.Build). Returns the result
-- { text, crc, rows, bytes, to, blocks, report } or nil, report.
function Export.Compose(opts)
    opts = opts or {}
    local L = Export.LIMITS
    local G = ns.Groups
    local report = NewReport()
    if not (G and ns.DB()) then report.refused = "no data" return nil, report end

    local exKey = ns.Guild and ns.Guild.Me and ns.Guild.Me()
    local exName, exRealm = SplitKey(exKey)
    if not (exName and NameOk(exName) and RealmOk(exRealm)) then
        report.refused = "name"
        return nil, report
    end
    local guildName = ns.Guild.Mine and ns.Guild.Mine()
    local guild = GuildText(guildName)
    if not guild:find("[^ ]") then report.refused = "guild" return nil, report end
    local ex = { name = exName, realm = exRealm, key = exKey }

    local gLine = JoinLine({ "G", guild, exRealm, exName, exRealm, Version() })
    local used = #SESSION_HEAD + 1 + #gLine + 1
    local endReserve = 64

    -- Server starts first: the bundle's blocks go in that order.
    local list = {}
    for _, s in ipairs(Export.Candidates()) do
        if not opts.only or opts.only[s] then
            local so = G.RecordOffset(s)
            if so == nil then Note(report, "time")
            else list[#list + 1] = { s = s, so = so, start = floor(s.start) + so } end
        end
    end
    table.sort(list, function(a, b)
        if a.start ~= b.start then return a.start < b.start end
        return (a.s.id or 0) < (b.s.id or 0)
    end)

    local GCx = ns.GuildChat
    progress = { stage = #list > 0 and "groups" or "chat", done = 0, total = math.min(#list, L.blocks),
        chat = opts.chat ~= false and GCx ~= nil and type(GCx.ExportBlock) == "function" }
    Moved()
    local blocks, taken, lastStart = {}, {}, nil
    local attRows = 0
    for i, c in ipairs(list) do
        Step()
        progress.done = math.min(i, progress.total)
        Moved()
        if #blocks >= L.blocks then
            Note(report, "more", #list - i + 1)
            break
        end
        if lastStart and c.start == lastStart then
            Note(report, "same")
        else
            local lines, start, size = BuildBlock(c.s, c.so, ex, report)
            if lines and #lines < 3 then Note(report, "empty") lines = nil end
            if lines then
                if used + size + endReserve > L.bundleBytes then
                    Note(report, "full", #list - i + 1)
                    break
                end
                used = used + size
                attRows = attRows + #lines
                blocks[#blocks + 1] = lines
                taken[#taken + 1] = c.s
                lastStart = start
            end
        end
    end

    -- The guild roster (opts.roster: the End of day export), whole or not at all.
    local roster, rosterInfo
    if opts.roster then
        progress.stage = "roster"
        Moved()
        local lines, info = Export.RosterBlock(ServerNow())
        if not lines then
            Note(report, "roster_" .. tostring(info))
        else
            local size = 0
            for _, l in ipairs(lines) do size = size + #l + 1 end
            if used + size + endReserve > L.bundleBytes or 1 + attRows + #lines > L.rowCount then
                Note(report, "roster_big")
            else
                used = used + size
                attRows = attRows + #lines
                roster, rosterInfo = lines, info
                report.roster = info
                if info.skipped > 0 then Note(report, "roster_skipped", info.skipped) end
            end
        end
    end

    -- The guild bank gifts (with the roster: the End of day export), whole or
    -- not at all; the gifts left out wait for the next export.
    local bank, bankInfo
    if opts.roster and opts.bank ~= false then
        local lines, info, skipped = Export.BankBlock(G.Offset() or 0)
        if not lines then
            if info == "skipped" then Note(report, "bank_skipped", skipped) end
        else
            local size = 0
            for _, l in ipairs(lines) do size = size + #l + 1 end
            if used + size + endReserve > L.bundleBytes or 1 + attRows + #lines > L.rowCount then
                Note(report, "bank_big", info.gifts)
            else
                used = used + size
                attRows = attRows + #lines
                bank, bankInfo = lines, info
                report.bank = info
                if info.skipped > 0 then Note(report, "bank_skipped", info.skipped) end
                if info.more > 0 then Note(report, "bank_big", info.more) end
            end
        end
    end

    -- The ten-minute roster reads (with the roster: the End of day export), as
    -- many as fit (at most trackBytes); the rest wait for the next export.
    local track, trackInfo
    if opts.roster and opts.track ~= false and ns.GuildTrack then
        local room = math.min(L.trackBytes, L.bundleBytes - used - endReserve)
        local lines, info, skipped = Export.TrackBlock(G.Offset() or 0, room, L.rowCount - 1 - attRows)
        if not lines then
            if info == "skipped" then Note(report, "track_skipped", skipped) end
        else
            local size = 0
            for _, l in ipairs(lines) do size = size + #l + 1 end
            used = used + size
            attRows = attRows + #lines
            track, trackInfo = lines, info
            report.track = info
            if info.skipped > 0 then Note(report, "track_skipped", info.skipped) end
            if info.more > 0 then Note(report, "track_big", info.more) end
        end
    end

    -- The guild chat block, in the room the groups left.
    progress.stage = "chat"
    Moved()
    local chat, chatTo, chatFrom, chatCount = nil, 0, nil, 0
    local GC = ns.GuildChat
    if opts.chat ~= false and GC and type(GC.ExportBlock) == "function" then
        local room = L.bundleBytes - used - endReserve
        local args = { nil, ServerNow(), G.Offset() or 0, { maxRows = L.chatRows, maxBytes = room } }
        local ok, lines, rows, info
        if coroutine.running() then
            -- Inside the background job the chat side steps (yields): a pcall
            -- there would break the yield in Lua 5.1, and the job catches errors.
            ok, lines, rows, info = true, GC.ExportBlock(args[1], args[2], args[3], args[4])
        else
            ok, lines, rows, info = pcall(GC.ExportBlock, args[1], args[2], args[3], args[4])
        end
        if not ok then
            Note(report, "chat_bad")
        elseif type(lines) == "table" and #lines > 0 then
            if lines[1] ~= CHAT_HEAD then
                local copy = { CHAT_HEAD }
                for _, l in ipairs(lines) do copy[#copy + 1] = l end
                lines = copy
            end
            local x = lines[2]
            local xs = type(x) == "string" and { (x .. "^"):match("^X%^(%d+)%^(%d+)%^(%d+)%^(%d+)%^$") } or {}
            local size, good = 0, xs[3] ~= nil
            for _, l in ipairs(lines) do
                if type(l) ~= "string" or #l > L.lineBytes or l:find("[\r\n]") then good = false break end
                size = size + #l + 1
            end
            local chatRows = #lines - 2
            if not good then
                Note(report, "chat_bad")
            elseif chatRows > L.chatRows or size > room or (tonumber(rows) and tonumber(rows) > L.chatRows)
                or 1 + attRows + #lines > L.rowCount then
                Note(report, "chat_big")
            elseif chatRows >= 1 then
                local dropped = type(info) == "table" and type(info.dropped) == "table" and info.dropped or {}
                local nd = (tonumber(dropped.c) or 0) + (tonumber(dropped.h) or 0) + (tonumber(dropped.m) or 0)
                nd = nd + (tonumber(dropped.p) or 0)
                if nd > 0 then
                    Note(report, "chat_rows", nd)
                    report.chatDropped = { c = tonumber(dropped.c) or 0, h = tonumber(dropped.h) or 0, m = tonumber(dropped.m) or 0,
                        p = tonumber(dropped.p) or 0 }
                end
                if (tonumber(dropped.hcap) or 0) > 0 then Note(report, "h_cap", tonumber(dropped.hcap)) end
                chat, chatFrom, chatTo = lines, tonumber(xs[2]), tonumber(xs[3])
                if type(info) == "table" and info.cut then
                    -- Shortened to fit: the time of the last line that went in
                    -- (the window's end when no line did), back in client time.
                    local last = chatTo
                    for k = #lines, 3, -1 do
                        local t = type(lines[k]) == "string" and lines[k]:match("^C%^(%d+)%^")
                        if t then last = tonumber(t) break end
                    end
                    if last then report.chatCut = last - (tonumber(args[3]) or 0) end
                end
                chatCount = chatRows
                used = used + size
                report.chatRows = chatRows
            end
        end
    end

    if #blocks == 0 and not chat and not roster and not bank and not track then
        report.refused = "nothing"
        return nil, report
    end

    -- Text and checksum, a line at a time.
    -- The checksum covers every line before END, line 1 included.
    local out, crc, rows = { SESSION_HEAD, gLine }, INIT, 1
    crc = Update(crc, SESSION_HEAD .. "\n" .. gLine .. "\n")
    local function Add(line)
        out[#out + 1] = line
        crc = Update(crc, line .. "\n")
        rows = rows + 1
        Step()
    end
    for _, lines in ipairs(blocks) do
        for _, line in ipairs(lines) do Add(line) end
    end
    if roster then for _, line in ipairs(roster) do Add(line) end end
    if bank then for _, line in ipairs(bank) do Add(line) end end
    if track then for _, line in ipairs(track) do Add(line) end end
    if chat then for _, line in ipairs(chat) do Add(line) end end
    -- The row count leaves line 1 out.
    rows = #out - 1
    local hex = Final(crc)
    out[#out + 1] = "END^" .. Fmt(rows) .. "^" .. hex
    local text = concat(out, "\n") .. "\n"

    report.blocks, report.groups = #blocks, #taken
    local result = { text = text, crc = hex, rows = rows, bytes = #text, to = chatTo, from = chatFrom,
        blocks = #blocks, chat = chat ~= nil, roster = rosterInfo, bank = bankInfo, track = trackInfo, report = report,
        records = taken }

    -- Remembered for the receipt: which records this bundle carried.
    local d = G.Store()
    d.exports = type(d.exports) == "table" and d.exports or {}
    local starts, ids = {}, {}
    for i, s in ipairs(taken) do starts[i], ids[i] = s.start, s.id end
    local entry = { crc = hex, to = chatTo or 0, rows = rows, at = time(), c = ns.Store.Me(), ids = ids,
        starts = starts, chat = chat and true or nil, from = chatFrom, roster = rosterInfo and rosterInfo.members or nil,
        bank = bankInfo and { g = bankInfo.key, q = bankInfo.upTo, n = bankInfo.gifts } or nil,
        track = trackInfo and { g = trackInfo.key, q = trackInfo.upTo, n = trackInfo.reads } or nil }
    -- The same bundle made again (same CRC): one entry, refreshed where it
    -- stands (copies left by an older build are dropped).
    local at
    for i = #d.exports, 1, -1 do
        if type(d.exports[i]) == "table" and d.exports[i].crc == hex then
            if at then table.remove(d.exports, at) end
            at = i
        end
    end
    if at then d.exports[at] = entry else d.exports[#d.exports + 1] = entry end
    ns.Utils.TrimOldest(d.exports, L.exportsKept)
    -- The chat side keeps its own list of bundles for the receipt's cursor.
    if chat and type(GC.NoteExport) == "function" then
        pcall(GC.NoteExport, chatFrom, chatTo, chatCount, hex, #blocks > 0 and "AC" or "C")
    end
    if ns.Data and ns.Data.Changed then ns.Data.Changed("groups") end
    return result, report
end

-- The bundle built over several frames; done(result, report) when ready.
-- Refused in combat (a long job there would cost frames in the fight).
-- opts.validate: the receiving side's check runs in the same job, so the
-- copy box never shows a bundle the bot would refuse (result.valid, and
-- result.badLine / badWhy when it fails).
Export.JOB = "export:bundle"
function Export.Build(opts, done)
    if ns.InCombat and ns.InCombat() then return false, "combat" end
    local result, report
    progress = nil
    ns.Data.Background(Export.JOB, function()
        result, report = Export.Compose(opts)
        if progress then progress.stage = "check" Moved() end
        if result and opts and opts.validate then
            local ok, line, why = Export.Validate(result.text)
            result.valid, result.badLine, result.badWhy = ok and true or false, line, why
        end
        Export.last, Export.lastReport = result, report
    end, nil, { done = function() if done then done(result, report) end end })
    return true
end

function Export.Busy() return ns.Data.Pending and ns.Data.Pending(Export.JOB) or false end

---------------------------------------------------------------------------
-- Receipt (TIS-RCPT v2)
---------------------------------------------------------------------------
-- "hhhh-hhhh" or "hhhhhhhh", any case, spaces ignored -> 8 lower-case hex.
-- "T-1a2b-3c4d": the receipt a test copy of the site gives (Review R1). It
-- is matched but marks nothing (Review TIDY-1): the groups, chat and gifts it
-- took go out again in the next export, and Tidy up is never offered for it.
function Export.IsTestCode(code)
    if type(code) ~= "string" then return false end
    return code:gsub("%s", ""):lower():sub(1, 2) == "t-"
end

function Export.NormalCode(code)
    if type(code) ~= "string" then return nil end
    local c = code:gsub("%s", ""):lower()
    c = c:gsub("^t%-", "")
    if #c == 9 and sub(c, 5, 5) == "-" then c = sub(c, 1, 4) .. sub(c, 6) end
    if #c ~= 8 or c:find("[^0-9a-f]") then return nil end
    return c
end

function Export.ReceiptCode(crc, toUnix, rows, parts)
    return Export.Crc("TIS-RCPT^2^" .. crc .. "^" .. Fmt(toUnix or 0) .. "^" .. Fmt(rows) .. "^" .. parts)
end

function Export.ShowCode(hex) return sub(hex, 1, 4) .. "-" .. sub(hex, 5, 8) end

-- What the site committed: A (attendance), C (chat), R (roster), B (guild
-- bank gifts, D-2100), T (ten-minute roster reads, D-2401), in that order:
-- every pick of them, the first fifteen as before T.
Export.PARTS = { "A", "C", "AC", "R", "AR", "CR", "ACR", "B", "AB", "CB", "ACB", "RB", "ARB", "CRB", "ACRB",
    "T", "AT", "CT", "ACT", "RT", "ART", "CRT", "ACRT", "BT", "ABT", "CBT", "ACBT", "RBT", "ARBT", "CRBT", "ACRBT" }
function Export.ReceiptCandidates(e)
    local out = {}
    for _, parts in ipairs(Export.PARTS) do out[parts] = Export.ReceiptCode(e.crc, e.to, e.rows, parts) end
    return out
end

-- Marks the records a bundle carried submitted. Matched by character and
-- start, not id (ids are renumbered when an older version's records merge back).
local function MarkExport(e)
    local G = ns.Groups
    local starts = {}
    for _, t in ipairs(type(e.starts) == "table" and e.starts or {}) do starts[t] = true end
    local n = 0
    for _, s in ipairs(G.Store().list) do
        if type(s) == "table" and s.c == e.c and starts[s.start] and s.sub ~= e.crc then
            if G.MarkSubmitted(s, e.crc) then n = n + 1 end
        end
    end
    return n
end

-- A typed receipt code against the recent bundles. Returns { ok, why, parts,
-- export, marked (records now submitted), chat (true / false / nil), chatWhy }.
-- A code with C goes to the guild chat log, which honours it only in cursor
-- order (an earlier bundle's receipt first) and removes nothing otherwise.
function Export.CheckReceipt(code)
    local c = Export.NormalCode(code)
    if not c then return { ok = false, why = "format" } end
    local list = ns.Groups.Store().exports
    if type(list) ~= "table" then return { ok = false, why = "nomatch" } end
    for i = #list, 1, -1 do
        local e = list[i]
        if type(e) == "table" and type(e.crc) == "string" and Num(e.rows) then
            for _, parts in ipairs(Export.PARTS) do
                if Export.ReceiptCode(e.crc, e.to, e.rows, parts) == c then
                    local test = Export.IsTestCode(code)
                    local res = { ok = true, parts = parts, export = e, marked = 0, test = test }
                    -- A test copy's receipt marks nothing (Review TIDY-1): what it took
                    -- still goes out in the next export, for the live site to have it.
                    if test then
                        e.test = true
                        return res
                    end
                    -- Kept for the group header ("Exported, receipt 1a2b-3c4d").
                    e.rc = c
                    if parts:find("A", 1, true) then res.marked = MarkExport(e) end
                    -- The roster: nothing to remove, only when the site last took one.
                    if parts:find("R", 1, true) and e.roster then
                        local d = ns.Groups.Store()
                        d.rosterSent = { at = time(), n = e.roster, rc = c }
                        res.roster = e.roster
                    end
                    -- The bank gifts it carried are sent: marked, never deleted.
                    if parts:find("B", 1, true) and type(e.bank) == "table" and ns.GuildBank then
                        res.bank = e.bank.n
                        res.bankMarked = ns.GuildBank.MarkSent(e.bank.g, e.bank.q)
                    end
                    -- The roster reads it carried have gone: dropped here (the site keeps them).
                    if parts:find("T", 1, true) and type(e.track) == "table" and ns.GuildTrack then
                        res.track = e.track.n
                        res.trackMarked = ns.GuildTrack.MarkSent(e.track.g, e.track.q)
                    end
                    if parts:find("C", 1, true) then
                        local GC = ns.GuildChat
                        if e.chat and GC and type(GC.Receipt) == "function" then
                            local ok, answer, why = pcall(GC.Receipt, e.to, e.crc, true)
                            if ok then res.chat, res.chatWhy = answer and true or false, why
                            else res.chat, res.chatWhy = false, "error" end
                        else
                            res.chat, res.chatWhy = false, "nochat"
                        end
                    end
                    -- What the live site confirmed of this bundle (Tidy up's "sure"):
                    -- chat only once the chat side took it.
                    local live = parts:gsub("C", "")
                    if res.chat then live = live .. "C" end
                    e.live = Export.PartsUnion(e.live, live)
                    return res
                end
            end
        end
    end
    return { ok = false, why = "nomatch" }
end

-- "AR" + "CB" -> "ACRB" (in Export.PARTS letter order; T, the roster reads, last).
function Export.PartsUnion(a, b)
    local both = tostring(a or "") .. tostring(b or "")
    local out = ""
    for _, l in ipairs({ "A", "C", "R", "B", "T" }) do
        if both:find(l, 1, true) then out = out .. l end
    end
    return out
end

---------------------------------------------------------------------------
-- Tidy up (D-2335..2338): once the live site has confirmed everything the
-- last export carried, the officer may archive the group records and guild
-- bank gifts it took (removed ARCHIVE_DAYS later) and remove the chat it took.
---------------------------------------------------------------------------
Export.ARCHIVE_DAYS = 30
local DAY = 86400

-- The parts a bundle carried: A (groups), C, R, B, T (roster reads, D-2401:
-- Tidy up waits for their receipt too; the reads themselves go at that receipt).
function Export.Carried(e)
    local out = ""
    if type(e.ids) == "table" and #e.ids > 0 then out = out .. "A" end
    if e.chat then out = out .. "C" end
    if e.roster then out = out .. "R" end
    if type(e.bank) == "table" then out = out .. "B" end
    if type(e.track) == "table" then out = out .. "T" end
    return out
end

-- What Tidy up would archive and remove now: { groups = { records },
-- gifts = { records }, chat = lines }. Only what a live receipt confirmed
-- (Review R3): a group whose sub is a bundle's crc with A in its live parts,
-- a gift marked sent by a bundle with B in its live parts.
function Export.TidyPlan()
    local G = ns.Groups
    local plan = { groups = {}, gifts = {}, chat = 0 }
    local list = G.Store().exports
    local liveA, seenGift = {}, {}
    for _, e in ipairs(type(list) == "table" and list or {}) do
        if type(e) == "table" and type(e.live) == "string" then
            if e.live:find("A", 1, true) and type(e.crc) == "string" then liveA[e.crc] = true end
            if e.live:find("B", 1, true) and type(e.bank) == "table" and ns.GuildBank and ns.GuildBank.Archivable then
                for _, rec in ipairs(ns.GuildBank.Archivable(e.bank.g, e.bank.q)) do
                    if not seenGift[rec] then seenGift[rec] = true plan.gifts[#plan.gifts + 1] = rec end
                end
            end
        end
    end
    for _, s in ipairs(G.Store().list or {}) do
        -- arc == false: put back by Restore, kept.
        if type(s) == "table" and liveA[s.sub] and s.arc == nil and not G.ChangedAfterExport(s) then
            plan.groups[#plan.groups + 1] = s
        end
    end
    local GC = ns.GuildChat
    if GC and type(GC.Confirmed) == "function" then plan.chat = GC.Confirmed() or 0 end
    plan.total = #plan.groups + #plan.gifts + plan.chat
    return plan
end

-- Is it sure? The last export and what is still missing:
-- "ready" (every part it carried is confirmed by the live site), "test" (a
-- test copy's receipt, nothing live), "waiting" + the parts still missing,
-- or "none" (no export yet).
function Export.TidyState()
    local list = ns.Groups.Store().exports
    local e = type(list) == "table" and list[#list] or nil
    if type(e) ~= "table" then return "none" end
    local need, live = Export.Carried(e), e.live or ""
    local missing = ""
    for i = 1, #need do
        local l = need:sub(i, i)
        if not live:find(l, 1, true) then missing = missing .. l end
    end
    if missing == "" then return "ready", "", e end
    if live == "" and e.test then return "test", missing, e end
    return "waiting", missing, e
end

-- Tidy up itself (after the officer's confirmation). Returns groups archived,
-- gifts archived, chat lines removed.
function Export.Tidy(now)
    local state = Export.TidyState()
    if state ~= "ready" then return 0, 0, 0 end
    now = now or time()
    local plan = Export.TidyPlan()
    local g = 0
    for _, s in ipairs(plan.groups) do
        if ns.Groups.Archive(s, now) then g = g + 1 end
    end
    local b = ns.GuildBank and ns.GuildBank.Archive and ns.GuildBank.Archive(plan.gifts, now) or 0
    local GC = ns.GuildChat
    local c = GC and GC.TidyConfirmed and GC.TidyConfirmed() or 0
    Export.PurgeArchived(now)
    return g, b, c
end

-- The 30-day purge (at login and after Tidy up). Review R4: an archive time
-- in the future is ignored, and a record goes only when it was already due
-- at the login before this one (arcPrev; one login of slack: a clock set far
-- ahead can't remove everything at once). login: this is the login's check,
-- which moves arcPrev / arcCheck on. Both are kept only while something is
-- archived. Returns groups and gifts removed.
local function AnyArchived()
    for _, s in ipairs(ns.Groups.Store().list or {}) do
        if ns.Groups.IsArchived(s) then return true end
    end
    local B = ns.GuildBank
    return B and B.EachArchived and B.EachArchived() > 0 or false
end

function Export.PurgeArchived(now, login)
    now = now or time()
    local d = ns.Groups.Store()
    if not AnyArchived() then
        d.arcPrev, d.arcCheck = nil, nil
        return 0, 0
    end
    if login then
        d.arcPrev, d.arcCheck = tonumber(d.arcCheck), now
    elseif not d.arcCheck then
        d.arcCheck = now
    end
    local prev = tonumber(d.arcPrev)
    if not prev then return 0, 0 end
    local limit = Export.ARCHIVE_DAYS * DAY
    local function Due(arc) return type(arc) == "number" and arc <= now and arc + limit <= prev end
    local g = ns.Groups.RemoveWhere(function(s) return ns.Groups.IsArchived(s) and Due(s.arc) end)
    local b = 0
    if ns.GuildBank and ns.GuildBank.EachArchived then
        local _, gone = ns.GuildBank.EachArchived(function(rec) return Due(rec.arc) end)
        b = gone or 0
    end
    return g, b
end

-- When an archived record is removed: its archive time plus ARCHIVE_DAYS.
function Export.ArchiveEnds(arc)
    return type(arc) == "number" and arc + Export.ARCHIVE_DAYS * DAY or nil
end

---------------------------------------------------------------------------
-- Validator: the receiving side's strict rules, so a bundle is checked before
-- the copy box shows it. Returns true, or false, line number, reason.
---------------------------------------------------------------------------
local function Fields(line)
    local out, pos = {}, 1
    while true do
        local e = line:find("^", pos, true)
        if not e then out[#out + 1] = sub(line, pos) break end
        out[#out + 1] = sub(line, pos, e - 1)
        pos = e + 1
    end
    return out
end
Export.Fields = Fields

local function N(v)
    if type(v) ~= "string" or #v < 1 or #v > 10 or v:find("[^0-9]") then return nil end
    if #v > 1 and byte(v, 1) == 48 then return nil end
    return tonumber(v)
end

local function TextOk(v, min, max)
    local n = CleanLen(v)
    return n ~= nil and n >= min and n <= max
end

-- The ten-minute roster reads not sent yet (TALOD-TRACK v1, D-2401): a T line
-- and its P lines per read, server time, oldest first, as many as one block
-- holds (trackReads reads, trackSeen P lines, room bytes, rowsLeft lines). A
-- read the format can't carry (you not online in it, a time it can't read,
-- closer than trackGap to the one before) is left out and counted; a member it
-- can't name is left out of that read. offset: GetServerTime() - time().
-- Returns lines and { reads, seen, upTo, key, skipped, more }, or nil and why
-- ("none": nothing waits; "skipped": nothing could go) with the skipped count.
function Export.TrackBlock(offset, room, rowsLeft)
    local L = Export.LIMITS
    local T = ns.GuildTrack
    local key = ns.Guild and ns.Guild.Key and ns.Guild.Key()
    local g = key and ns.Guild.Data()
    if not (T and type(T.Unsent) == "function" and g) then return nil, "none" end
    local list = T.Unsent(g)
    if #list == 0 then return nil, "none" end
    local exName, exRealm = SplitKey(ns.Guild.Me and ns.Guild.Me())
    local now = ServerNow()
    room = (room or L.trackBytes) - 64
    rowsLeft = (rowsLeft or L.rowCount) - 2
    local out, reads, seen, size, rows = {}, 0, 0, 0, 0
    local upTo, skipped, more, last = nil, 0, 0, nil
    for k, r in ipairs(list) do
        Step()
        if reads >= L.trackReads then more = #list - k + 1 break end
        local t = Num(r.t) and floor(r.t + (offset or 0)) or nil
        local ok = t ~= nil and t >= ns.Utils.EXPORT_FLOOR and t <= now + 600
            and (last == nil or t - last >= L.trackGap)
        local pl, self = {}, false
        if ok then
            local who = {}
            for _, p in ipairs(type(r.p) == "table" and r.p or {}) do
                local f = type(p) == "string" and Fields(p) or {}
                local lvl = N(f[4])
                if #f == 5 and NameOk(f[1]) and RealmOk(f[2]) and ClassOk(f[3]) and LevelOk(lvl) then
                    local mk = MemberKey(f[1], f[2])
                    local line = JoinLine({ "P", f[1], f[2], f[3], Fmt(lvl), Sanitize(f[5], 64) })
                    if not who[mk] and #line <= L.lineBytes then
                        who[mk] = true
                        pl[#pl + 1] = line
                        if exName and mk == MemberKey(exName, exRealm) then self = true end
                    end
                end
            end
            ok = self
        end
        local members = ok and math.max(Num(r.n) and floor(r.n) or 0, #pl) or 0
        if ok and members > L.rosterMembers then ok = false end
        if not ok then
            skipped = skipped + 1
            upTo = r.q
        else
            local tLine = JoinLine({ "T", Fmt(t), Fmt(members), Fmt(#pl) })
            local add = #tLine + 1
            for _, l in ipairs(pl) do add = add + #l + 1 end
            if seen + #pl > L.trackSeen or size + add > room or rows + 1 + #pl > rowsLeft then
                more = #list - k + 1
                break
            end
            out[#out + 1] = tLine
            for _, l in ipairs(pl) do out[#out + 1] = l end
            reads, seen, size, rows, last, upTo = reads + 1, seen + #pl, size + add, rows + 1 + #pl, t, r.q
        end
    end
    if reads == 0 then return nil, skipped > 0 and "skipped" or "none", skipped end
    local lines = { TRACK_HEAD, JoinLine({ "V", Fmt(reads), Fmt(math.min(more, L.trackWaiting)) }) }
    for _, l in ipairs(out) do lines[#lines + 1] = l end
    return lines, { reads = reads, seen = seen, upTo = upTo, key = key, skipped = skipped, more = more }
end

local MARK_RANK = { BENCH = 1, LATE = 2, EARLY = 3 }
local function MarksOk(v)
    if v == "" then return true end
    local last = 0
    for _, t in ipairs(Fields((v:gsub(",", "^")))) do
        local r = MARK_RANK[t]
        if not r or r <= last then return false end
        last = r
    end
    return true
end

local CHAT_KIND = { K = 1, S = 2, P = 3, C = 4, H = 5, M = 6 }
local CHAT_FIELDS = { K = 3, S = 3, P = 4, C = 5, H = 4, M = 11 }
local M_KIND = { join = true, leave = true, kick = true, promote = true, demote = true, motd = true, rankperm = true }
local M_SRC = { sys = true, diff = true, log = true }

local function NameRealmOrEmpty(name, realm)
    if name == "" and realm == "" then return true end
    return NameOk(name) and RealmOk(realm)
end

local INT_MAX, H_MAX = 2147483647, 100000
function Export.Validate(text)
    local L = Export.LIMITS
    if type(text) ~= "string" then return false, 0, "no text" end
    if #text > L.bundleBytes then return false, 0, "bundle over " .. L.bundleBytes .. " bytes" end
    if sub(text, 1, 3) == "\239\187\191" then return false, 1, "byte order mark" end
    local lines, pos = {}, 1
    while true do
        local e = text:find("\n", pos, true)
        if not e then lines[#lines + 1] = sub(text, pos) break end
        lines[#lines + 1] = sub(text, pos, e - 1)
        pos = e + 1
        if #lines % 1024 == 0 then Step() end
    end
    while #lines > 0 and lines[#lines] == "" do lines[#lines] = nil end
    for i, l in ipairs(lines) do
        -- Up to 40,000 lines: inside the build job this pauses between frames.
        if i % 256 == 0 then Step() end
        if #l > L.lineBytes then return false, i, "line over " .. L.lineBytes .. " bytes" end
        if l:find("\r", 1, true) then return false, i, "carriage return" end
        if not CleanLen((l:gsub("%^", " "))) then return false, i, "character not allowed" end
    end
    if lines[1] ~= SESSION_HEAD then return false, 1, "not the session header" end
    local g = lines[2] and Fields(lines[2])
    if not g or g[1] ~= "G" or #g ~= 6 then return false, 2, "G line" end
    if not TextOk(g[2], 0, 32) or not RealmOk(g[3]) or not NameOk(g[4]) or not RealmOk(g[5]) then return false, 2, "G fields" end
    if #g[6] < 1 or #g[6] > 20 or g[6]:find("[^0-9A-Za-z%.%-]") then return false, 2, "addon version" end

    local i, blocks, lastStart, chatSeen = 3, 0, nil, false
    while lines[i] == ATT_HEAD do
        local blockBytes = #lines[i] + 1
        local e = lines[i + 1] and Fields(lines[i + 1])
        if not e or e[1] ~= "E" or #e ~= 8 then return false, i + 1, "E line" end
        local st, en = N(e[3]), N(e[4])
        if not TextOk(e[2], 1, 80) then return false, i + 1, "eventId" end
        if not st or not en or st >= en or en - st > L.span then return false, i + 1, "start / end" end
        if st < ns.Utils.EXPORT_FLOOR then return false, i + 1, "start before 2024" end
        if lastStart and st <= lastStart then return false, i + 1, "blocks not in start order" end
        if not TextOk(e[5], 0, 64) then return false, i + 1, "zone" end
        if not INSTANCE_TYPES[e[6]] then return false, i + 1, "instanceType" end
        if e[7] ~= g[4] or e[8] ~= g[5] then return false, i + 1, "exporter differs from G" end
        lastStart = st
        blockBytes = blockBytes + #lines[i + 1] + 1
        i = i + 2
        -- An event party: one optional V line right after E.
        if lines[i] and sub(lines[i], 1, 2) == "V^" then
            local v = Fields(lines[i])
            if #v ~= 3 or v[2] ~= "event" then return false, i, "V line" end
            local at = N(v[3])
            if not at or at < st or at > en then return false, i, "V time" end
            blockBytes = blockBytes + #lines[i] + 1
            i = i + 1
        end
        local r, b, who, self = 0, 0, {}, false
        while lines[i] and sub(lines[i], 1, 2) == "R^" do
            if i % 128 == 0 then Step() end
            local f = Fields(lines[i])
            if #f ~= 13 then return false, i, "R field count" end
            local lvl, subg, j, l, secs = N(f[5]), N(f[8]), N(f[9]), N(f[10]), N(f[11])
            if not NameOk(f[2]) or not RealmOk(f[3]) then return false, i, "R name / realm" end
            if not ClassOk(f[4]) then return false, i, "R class" end
            if not lvl or lvl < 1 or lvl > 99 then return false, i, "R level" end
            if not TextOk(f[6], 0, 32) or not TextOk(f[7], 0, 32) or (f[6] == "" and f[7] ~= "") then return false, i, "R guild / rank" end
            if not subg or subg > 8 then return false, i, "R subgroup" end
            if not j or not l or not secs or j < st or l < j or en < l or secs > l - j then return false, i, "R times" end
            if not MarksOk(f[12]) then return false, i, "R marks" end
            if not TextOk(f[13], 0, 80) then return false, i, "R note" end
            local k = MemberKey(f[2], f[3])
            if who[k] then return false, i, "R twice" end
            who[k] = true
            if f[2] == g[4] and f[3] == g[5] then self = true end
            r = r + 1
            blockBytes = blockBytes + #lines[i] + 1
            i = i + 1
        end
        while lines[i] and sub(lines[i], 1, 2) == "B^" do
            local f = Fields(lines[i])
            if #f ~= 4 then return false, i, "B field count" end
            if not NameOk(f[2]) or not RealmOk(f[3]) then return false, i, "B name / realm" end
            if not TextOk(f[4], 0, 80) then return false, i, "B note" end
            local k = MemberKey(f[2], f[3])
            if who[k] then return false, i, "B also listed" end
            who[k] = true
            b = b + 1
            blockBytes = blockBytes + #lines[i] + 1
            i = i + 1
        end
        if r < 1 or r > L.rLines then return false, i, "R count" end
        if b > L.bLines then return false, i, "B count" end
        if not self then return false, i, "no exporter R line" end
        if blockBytes > L.blockBytes then return false, i, "block over " .. L.blockBytes .. " bytes" end
        blocks = blocks + 1
        if blocks > L.blocks then return false, i, "more than " .. L.blocks .. " blocks" end
    end

    local rosterSeen = false
    if lines[i] == ROSTER_HEAD then
        rosterSeen = true
        local y = lines[i + 1] and Fields(lines[i + 1])
        if not y or y[1] ~= "Y" or #y ~= 5 then return false, i + 1, "Y line" end
        local read, count, skipped = N(y[2]), N(y[3]), N(y[5])
        if not read or read < ns.Utils.EXPORT_FLOOR then return false, i + 1, "Y readUnix" end
        if not count or count < 1 or count > L.rosterMembers then return false, i + 1, "Y members" end
        if y[4] ~= "0" and y[4] ~= "1" then return false, i + 1, "Y officerNotes" end
        if not skipped or skipped > L.rosterMembers then return false, i + 1, "Y skipped" end
        local yAt = i + 1
        i = i + 2
        local lastRank = -1
        while lines[i] and sub(lines[i], 1, 2) == "K^" do
            local f = Fields(lines[i])
            if #f ~= 3 or not N(f[2]) or N(f[2]) > 9 or N(f[2]) <= lastRank or not TextOk(f[3], 0, 32) then
                return false, i, "roster K line"
            end
            lastRank = N(f[2])
            i = i + 1
        end
        local n, who, self = 0, {}, false
        while lines[i] and sub(lines[i], 1, 2) == "N^" do
            if i % 128 == 0 then Step() end
            local f = Fields(lines[i])
            if #f ~= 12 then return false, i, "N field count" end
            if not NameOk(f[2]) or not RealmOk(f[3]) then return false, i, "N name / realm" end
            if not ClassOk(f[4]) or not LevelOk(N(f[5])) then return false, i, "N class / level" end
            if not N(f[6]) or N(f[6]) > 9 then return false, i, "N rank" end
            if f[7] ~= "0" and f[7] ~= "1" then return false, i, "N online" end
            if f[8] ~= "" and (f[7] == "1" or not N(f[8]) or N(f[8]) < ns.Utils.EXPORT_FLOOR or N(f[8]) > read) then
                return false, i, "N last online"
            end
            if not (f[9] == "" or ((f[9] == "AFK" or f[9] == "DND") and f[7] == "1")) then return false, i, "N status" end
            if not TextOk(f[10], 0, 64) or not TextOk(f[11], 0, 64) or not TextOk(f[12], 0, 64) then
                return false, i, "N text"
            end
            if y[4] == "0" and f[12] ~= "" then return false, i, "N officer note not readable" end
            local k = MemberKey(f[2], f[3])
            if who[k] then return false, i, "N twice" end
            who[k] = true
            if f[2] == g[4] and f[3] == g[5] then self = true end
            n = n + 1
            i = i + 1
        end
        if n ~= count then return false, yAt, "Y members differs from the N lines" end
        if not self then return false, yAt, "no exporter N line" end
    end

    local bankSeen = false
    if lines[i] == BANK_HEAD then
        bankSeen = true
        local v = lines[i + 1] and Fields(lines[i + 1])
        if not v or v[1] ~= "V" or #v ~= 2 then return false, i + 1, "bank V line" end
        local count = N(v[2])
        if not count or count < 1 or count > L.bankGifts then return false, i + 1, "bank V gifts" end
        local vAt = i + 1
        i = i + 2
        local n, last = 0, nil
        while lines[i] and sub(lines[i], 1, 2) == "D^" do
            if i % 128 == 0 then Step() end
            local f = Fields(lines[i])
            if #f ~= 9 then return false, i, "D field count" end
            local t = N(f[2])
            if not t or t < ns.Utils.EXPORT_FLOOR then return false, i, "D time" end
            if last and t < last then return false, i, "D lines not in time order" end
            last = t
            if not (f[4] == "W" or f[4] == "M" or f[4] == "T") then return false, i, "D route" end
            if not (f[3] == "E" or f[3] == "H" or f[3] == "D") or (f[4] == "W") ~= (f[3] ~= "E") then
                return false, i, "D precision"
            end
            if not NameOk(f[5]) or not RealmOk(f[6]) then return false, i, "D name / realm" end
            if f[7] ~= "" then
                local cu = N(f[7])
                if f[8] ~= "" or f[9] ~= "" or not cu or cu < 1 or cu > INT_MAX then return false, i, "D copper" end
            else
                local id, k = N(f[8]), N(f[9])
                if not id or id < 1 or id > INT_MAX or not k or k < 1 or k > L.bankItemCount then return false, i, "D item" end
            end
            n = n + 1
            if n > L.bankGifts then return false, i, "more than " .. L.bankGifts .. " D lines" end
            i = i + 1
        end
        if n ~= count then return false, vAt, "bank V gifts differs from the D lines" end
    end

    local trackSeen = false
    if lines[i] == TRACK_HEAD then
        trackSeen = true
        local v = lines[i + 1] and Fields(lines[i + 1])
        if not v or v[1] ~= "V" or #v ~= 3 then return false, i + 1, "track V line" end
        local count, waiting = N(v[2]), N(v[3])
        if not count or count < 1 or count > L.trackReads or not waiting or waiting > L.trackWaiting then
            return false, i + 1, "track V fields"
        end
        local vAt = i + 1
        i = i + 2
        local n, total, last = 0, 0, nil
        while lines[i] and sub(lines[i], 1, 2) == "T^" do
            local f = Fields(lines[i])
            if #f ~= 4 then return false, i, "T field count" end
            local t, members, online = N(f[2]), N(f[3]), N(f[4])
            if not t or t < ns.Utils.EXPORT_FLOOR then return false, i, "T time" end
            if last and t - last < L.trackGap then return false, i, "T reads too close together" end
            last = t
            if not members or members < 1 or members > L.rosterMembers or not online or online < 1 or online > members then
                return false, i, "T counts"
            end
            local tAt = i
            i = i + 1
            local k, who, self = 0, {}, false
            while lines[i] and sub(lines[i], 1, 2) == "P^" do
                if i % 128 == 0 then Step() end
                local p = Fields(lines[i])
                if #p ~= 6 then return false, i, "track P field count" end
                if not NameOk(p[2]) or not RealmOk(p[3]) then return false, i, "track P name / realm" end
                if not ClassOk(p[4]) or not LevelOk(N(p[5])) then return false, i, "track P class / level" end
                if not TextOk(p[6], 0, 64) then return false, i, "track P zone" end
                local mk = MemberKey(p[2], p[3])
                if who[mk] then return false, i, "track P twice in a read" end
                who[mk] = true
                if mk == MemberKey(g[4], g[5]) then self = true end
                k, total = k + 1, total + 1
                if total > L.trackSeen then return false, i, "more than " .. L.trackSeen .. " track P lines" end
                i = i + 1
            end
            if k ~= online then return false, tAt, "T online differs from the P lines" end
            if not self then return false, tAt, "no exporter P line in a read" end
            n = n + 1
        end
        if n ~= count then return false, vAt, "track V reads differs from the T lines" end
    end

    if lines[i] == CHAT_HEAD then
        chatSeen = true
        local x = lines[i + 1] and Fields(lines[i + 1])
        if not x or x[1] ~= "X" or #x ~= 5 then return false, i + 1, "X line" end
        local from, to = N(x[3]), N(x[4])
        if not N(x[2]) or not N(x[5]) or not from or not to or from >= to then return false, i + 1, "X fields" end
        if N(x[2]) > INT_MAX or N(x[5]) > INT_MAX then return false, i + 1, "X seq / stripVersion" end
        if from < ns.Utils.EXPORT_FLOOR then return false, i + 1, "X before 2024" end
        i = i + 2
        local kind, rows, spans, lastT = 0, 0, {}, {}
        local function InSpan(t, len)
            for _, sp in ipairs(spans) do if t + (len or 0) >= sp[1] and t <= sp[2] then return true end end
            return false
        end
        while lines[i] and CHAT_KIND[sub(lines[i], 1, 1)] and sub(lines[i], 2, 2) == "^" do
            if i % 128 == 0 then Step() end
            local k = sub(lines[i], 1, 1)
            local f = Fields(lines[i])
            if #f ~= CHAT_FIELDS[k] then return false, i, k .. " field count" end
            if CHAT_KIND[k] < kind then return false, i, "chat rows out of order" end
            kind = CHAT_KIND[k]
            local t
            if k == "K" then
                if not N(f[2]) or not TextOk(f[3], 0, 32) then return false, i, "K fields" end
            elseif k == "S" then
                local a, z = N(f[2]), N(f[3])
                if not a or not z or a >= z then return false, i, "S fields" end
                if spans[#spans] and a < spans[#spans][2] then return false, i, "S spans overlap" end
                spans[#spans + 1] = { a, z }
                t = a
            elseif k == "P" then
                t = N(f[2])
                if not t or t % 3600 ~= 0 or not NameOk(f[3]) or not RealmOk(f[4]) then return false, i, "P fields" end
                if not InSpan(t, 3599) then return false, i, "P outside the spans" end
            elseif k == "C" then
                t = N(f[2])
                if not t or not NameRealmOrEmpty(f[3], f[4]) or not TextOk(f[5], 1, 255) then return false, i, "C fields" end
                if not InSpan(t) then return false, i, "C outside the spans" end
            elseif k == "H" then
                local a, z, n = N(f[2]), N(f[3]), N(f[4])
                if not a or not z or a > z or not n or n < 1 then return false, i, "H fields" end
                if z - a > 3600 or n > H_MAX then return false, i, "H bounds" end
                t = a
            else
                local lo, hi = N(f[2]), N(f[3])
                if not lo or not hi or lo > hi or not M_KIND[f[4]] or not M_SRC[f[5]] then return false, i, "M fields" end
                if not NameRealmOrEmpty(f[6], f[7]) or not NameRealmOrEmpty(f[8], f[9]) then return false, i, "M names" end
                for _, r in ipairs({ f[10], f[11] }) do
                    if r ~= "" and (not N(r) or N(r) > 9) then return false, i, "M rank" end
                end
                t = lo
            end
            if t then
                if t < ns.Utils.EXPORT_FLOOR then return false, i, k .. " time before 2024" end
                if lastT[k] and t < lastT[k] then return false, i, k .. " rows not in time order" end
                lastT[k] = t
            end
            rows = rows + 1
            i = i + 1
        end
        if rows < 1 or rows > L.chatRows then return false, i, "chat row count" end
    end

    if blocks == 0 and not chatSeen and not rosterSeen and not bankSeen and not trackSeen then
        return false, i, "no block"
    end
    local en = lines[i] and Fields(lines[i])
    if not en or en[1] ~= "END" or #en ~= 3 then return false, i, "unknown line" end
    if lines[i + 1] ~= nil then return false, i + 1, "text after END" end
    local count = N(en[2])
    if not count or count ~= i - 2 or count < 1 or count > L.rowCount then return false, i, "rowCount" end
    if #en[3] ~= 8 or en[3]:find("[^0-9a-f]") then return false, i, "crc32 format" end
    local crc = INIT
    for k = 1, i - 1 do
        crc = Update(crc, lines[k] .. "\n")
        Step()
    end
    if Final(crc) ~= en[3] then return false, i, "crc32" end
    return true
end
