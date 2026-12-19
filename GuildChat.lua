-- TALOD - Guild chat kept for the session export (officers and the guild master only).
--
-- What an officer's character saw of guild chat, kept until the guild's site
-- confirms it got it (a receipt), then removed. Nothing is sent from here:
-- the officer copies an export by hand. Recording needs both the setting
-- guildChatRecord (off by default) and the game's permissions making you an
-- officer or the guild master (GuildActivity.IAmOfficer). Turning the setting
-- off stops recording; it never deletes what is kept.
--
-- The export block is TALOD-CHAT v1 inside a TALOD-SESSION v1 bundle (the
-- bundle writer adds the G line, the END line and the CRC). Unknown is never
-- guessed: a hidden sender is an empty name, hidden text is only counted
-- (H), a name the format cannot carry is left out and counted, and time this
-- character was not recording is not claimed as covered (no span).
--
-- Saved data (Store.lua "guildChat"): guilds = { [guild key] = { [character
-- number] = rec } }, rec:
--   c = { "t|name|realm|text" }   chat lines, oldest first (fields never hold "|")
--   p = { "t|name^realm|..." }    one per local hour: t = first pass that hour,
--                                 then everyone the roster showed online
--   s = { "from,to" }             closed spans online and recording; open = { from, to }
--   m = { "lo|hi|kind|src|subjName|subjRealm|actorName|actorRealm|oldRank|newRank" }
--                                 guild events this character saw itself (sys) or
--                                 told apart (motd / rankperm); roster diff and
--                                 event log rows are read from Guild's data at export
--   h = { [local hour] = "t,t,t" } lines seen but not kept (hidden text, a sender
--                                 name the format cannot carry)
--   last (clock never goes back), cursor (receipted toUnix, server time),
--   cursorL (the same in client time), liveL (the cursorL a live site's receipt
--   confirmed: Tidy up removes up to it, D-2337), seq, exports = the last 8 { from, to,
--   rows, crc, parts, off, at } (older copies wrote skip, still read by the
--   receipt), lost (newest time the cap or "Clear exported" dropped),
--   warned (70 / 90), skipName, skipEmpty, motdH / motdAt, rankH / rankAt, gen.
-- Times are the client's time(); an export adds the offset it is given
-- (GetServerTime() - time(), measured by the caller).

local ADDON_NAME, ns = ...
local S = ns.Secret
local Guild = ns.Guild
local Activity = ns.GuildActivity

local GC = {}
ns.GuildChat = GC

local STRIP_V = 1                  -- version of the link / colour / texture stripping rule
local CHAT_CAP = 3 * 1024 * 1024   -- bytes of unreceipted data kept (estimate); past it the oldest go
local ENTRY_COST = 40              -- estimated bytes a kept string costs besides its text
local SPAN_GAP = 300               -- a longer gap (logout, loading, a freeze) ends a span
local MAX_ROWS = 20000             -- chat rows per bundle
local MAX_BYTES = 600000           -- default bytes for the block (the bundle's 768 KiB also holds attendance)
local MAX_LINE = 480               -- bytes per line
local MAX_TEXT = 255               -- characters of a chat line's text
local MAX_EXPORTS = 8
local REC_CHECK = 10               -- seconds the record lookup is reused (each is several game calls)
local TICK_STEP = 1
local STEP_ROWS = 128              -- rows between Data.Step calls in an export build
-- A P row's hour [h, h+3600) only has to overlap a span (D-162 #1): the hour
-- a session starts in, and the hour a receipt falls in, are sent whole.

GC.STRIP_V, GC.CHAT_CAP, GC.SPAN_GAP, GC.MAX_LINE = STRIP_V, CHAT_CAP, SPAN_GAP, MAX_LINE

local function db() return ns.DB() end

---------------------------------------------------------------------------
-- Text rules
---------------------------------------------------------------------------
-- One UTF-8 character at i: code point and length, or nil and 1 when broken.
local function Decode(s, i)
    local b = s:byte(i)
    if b < 128 then return b, 1 end
    local len, cp
    if b >= 194 and b <= 223 then len, cp = 2, b - 192
    elseif b >= 224 and b <= 239 then len, cp = 3, b - 224
    elseif b >= 240 and b <= 244 then len, cp = 4, b - 240
    else return nil, 1 end
    for k = 1, len - 1 do
        local c = s:byte(i + k)
        if not c or c < 128 or c > 191 then return nil, 1 end
        cp = cp * 64 + (c - 128)
    end
    if (len == 3 and cp < 2048) or (len == 4 and (cp < 65536 or cp > 1114111)) or (cp >= 55296 and cp <= 57343) then
        return nil, 1
    end
    return cp, len
end

-- Characters the site refuses in free text (control and format characters,
-- line and paragraph separators) and the format's own separators.
local function Refused(cp)
    return cp == 94 or cp == 124 or ns.Utils.FormatChar(cp)
end

local function Trim(s) return (s:gsub("^ +", ""):gsub(" +$", "")) end

-- Free text made safe for a field: the text's own spaces at either end go
-- (what the strip rule left around a removed icon), then every refused or
-- broken character becomes a space where it stood, kept even at an end: the
-- receiving side takes leading, trailing and doubled spaces in free text, and
-- a rank named only with fillers stays a rank of spaces. Cut to max
-- characters (code points).
function GC.Clean(s, max)
    if type(s) ~= "string" then return "" end
    s = Trim(s)
    if not s:find("[%c\128-\255%^|]") then
        if max and #s > max then s = s:sub(1, max) end
        return s
    end
    local out, n, i, len, count = {}, 0, 1, #s, 0
    while i <= len do
        local cp, l = Decode(s, i)
        n = n + 1
        if not cp or Refused(cp) then out[n] = " " else out[n] = s:sub(i, i + l - 1) end
        i = i + l
    end
    s = table.concat(out)
    if max then
        -- Count characters; cut after the max-th.
        i, len = 1, #s
        while i <= len do
            local _, l = Decode(s, i)
            count = count + 1
            if count > max then return s:sub(1, i - 1) end
            i = i + l
        end
    end
    return s
end
local Clean = GC.Clean

-- At most n bytes, never cutting a character in two.
local function CutBytes(s, n)
    if #s <= n then return s end
    local j = n
    while j > 0 do
        local b = s:byte(j + 1)
        if not b or b < 128 or b > 191 then break end
        j = j - 1
    end
    return s:sub(1, j)
end

-- Strip rule v1: the game's escape codes out of a chat line. "||" is a bar the
-- player typed (the format has no bar: it becomes a space); a link keeps its
-- shown text in brackets; colours, textures, atlas icons and Battle.net name
-- codes go; "|n" is a line break (a space).
function GC.Strip(text)
    if type(text) ~= "string" then return "" end
    if not text:find("|", 1, true) then return text end
    text = text:gsub("||", "\1")
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:|]*:", ""):gsub("|r", "")
    text = text:gsub("|H.-|h(.-)|h", function(shown)
        if shown == "" or shown:sub(1, 1) == "[" then return shown end
        return "[" .. shown .. "]"
    end)
    text = text:gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|K.-|k", ""):gsub("|n", " ")
    return text
end
local Strip = GC.Strip

-- Letters a name may hold: the Latin and Cyrillic letter blocks, CJK
-- ideographs and Hangul. Narrower than "any letter" on purpose: a name the
-- site would refuse would refuse the whole bundle; one left out here is only
-- counted.
local LETTERS = { { 192, 214 }, { 216, 246 }, { 248, 591 }, { 1024, 1153 }, { 1162, 1327 },
    { 19968, 40959 }, { 44032, 55203 } }
local function IsLetter(cp)
    if (cp >= 65 and cp <= 90) or (cp >= 97 and cp <= 122) then return true end
    for _, r in ipairs(LETTERS) do
        if cp >= r[1] and cp <= r[2] then return true end
    end
    return false
end

-- One part, or "First Surname" with one space; letters only; the first part
-- 2-12 letters; at most 40 characters.
function GC.ValidName(name)
    if type(name) ~= "string" or name == "" or #name > 160 then return false end
    local i, n, count, total, first = 1, #name, 0, 0, nil
    while i <= n do
        local b = name:byte(i)
        if b == 32 then
            if first or count == 0 then return false end
            first, count, total, i = count, 0, total + 1, i + 1
        else
            local cp, l = Decode(name, i)
            if not cp or not IsLetter(cp) then return false end
            count, total, i = count + 1, total + 1, i + l
        end
    end
    if count == 0 then return false end
    first = first or count
    return first >= 2 and first <= 12 and total <= 40
end

-- A realm as the format takes it: 1-32 characters, nothing the cleaner changes.
function GC.ValidRealm(realm)
    if type(realm) ~= "string" or realm == "" then return false end
    -- No space at either end, never two in a row (realms are matched as given).
    local c = Clean(realm)
    if c ~= realm or realm:find("  ", 1, true) or realm:byte(1) == 32 or realm:byte(-1) == 32 then return false end
    local count, i = 0, 1
    while i <= #realm do
        local cp, l = Decode(realm, i)
        -- A combining mark: the site normalizes names, Lua cannot (left out, counted).
        if cp and ns.Utils.CombiningMark(cp) then return false end
        count, i = count + 1, i + l
    end
    return count <= 32
end

-- Name and realm of a "Name-Realm" key, or nil when either fails the rules.
local function NameRealm(full)
    if type(full) ~= "string" then return nil end
    local name, realm = Guild.Split(full)
    if not (GC.ValidName(name) and GC.ValidRealm(realm)) then return nil end
    return name, realm
end
GC.NameRealm = NameRealm

-- A small stable hash (motd and rank names are compared, never kept).
local function Hash(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return h
end

---------------------------------------------------------------------------
-- The record
---------------------------------------------------------------------------
local function Recording() return db().guildChatRecord == true and Activity.IAmOfficer() end
GC.Recording = Recording

local cacheRec, cacheAt = nil, -math.huge

local function Fill(rec)
    rec.c = rec.c or {}
    rec.p = rec.p or {}
    rec.s = rec.s or {}
    rec.m = rec.m or {}
    rec.h = rec.h or {}
    rec.exports = rec.exports or {}
    rec.seq = rec.seq or 0
    return rec
end

-- This character's record for its guild (create: make it when missing).
local function Rec(create)
    local now = GetTime()
    if cacheRec and now - cacheAt < REC_CHECK then return Fill(cacheRec) end
    local key = Guild.Key()
    local me = ns.Store.Me()
    if not key or not me then return nil end
    local d = db()
    local root = d.guildChat
    if type(root) ~= "table" then
        if not create then return nil end
        root = { guilds = {} }
        d.guildChat = root
    end
    if type(root.guilds) ~= "table" then root.guilds = {} end
    local chars = root.guilds[key]
    if type(chars) ~= "table" then
        if not create then return nil end
        chars = {}
        root.guilds[key] = chars
    end
    local rec = chars[me]
    if type(rec) ~= "table" then
        if not create then return nil end
        rec = {}
        chars[me] = rec
    end
    cacheRec, cacheAt = rec, now
    return Fill(rec)
end
GC.Record = function() return Rec(false) end

-- Guild or permissions changed, or a test: look the record up again.
function GC.Recheck() cacheRec, cacheAt = nil, -math.huge end

-- The client clock, never going back within a record (times stay in order).
local function Now(rec)
    local t = time()
    if rec.last and t < rec.last then t = rec.last end
    rec.last = t
    return t
end

---------------------------------------------------------------------------
-- Size and the cap
---------------------------------------------------------------------------
local sizes = setmetatable({}, { __mode = "k" })

local function Bytes(rec)
    local n = sizes[rec]
    if n then return n end
    n = 0
    for _, f in ipairs({ "c", "p", "s", "m" }) do
        for _, s in ipairs(rec[f]) do n = n + #s + ENTRY_COST end
    end
    for _, s in pairs(rec.h) do n = n + #s + ENTRY_COST end
    sizes[rec] = n
    return n
end

local function Grow(rec, delta) sizes[rec] = Bytes(rec) + delta end

-- Drops the first k entries of a list in one pass.
local function DropFront(list, k)
    if k <= 0 then return end
    local n = #list
    for i = 1, n - k do list[i] = list[i + k] end
    for i = math.max(1, n - k + 1), n do list[i] = nil end
end

local function SpanOf(s)
    local a, b = s:match("^(%d+),(%d+)$")
    return tonumber(a), tonumber(b)
end

local function Gen(rec)
    rec.gen = (rec.gen or 0) + 1
    sizes[rec] = nil
end

-- Removes everything at or before cut (client time): lines, hours, events,
-- hidden counts; spans are cut to start there.
local function Purge(rec, cut)
    local c, k = rec.c, 0
    while c[k + 1] and (tonumber(c[k + 1]:match("^(%d+)")) or 0) <= cut do k = k + 1 end
    DropFront(c, k)
    local p = rec.p
    k = 0
    while p[k + 1] do
        local t = tonumber(p[k + 1]:match("^(%d+)")) or 0
        if t - t % 3600 + 3600 > cut + 1 then break end
        k = k + 1
    end
    DropFront(p, k)
    local keep = {}
    for _, s in ipairs(rec.m) do
        local hi = tonumber(s:match("^%d+|(%d+)|")) or 0
        if hi > cut then keep[#keep + 1] = s end
    end
    rec.m = keep
    for hour, s in pairs(rec.h) do
        local left = {}
        for t in s:gmatch("%d+") do
            if tonumber(t) > cut then left[#left + 1] = t end
        end
        rec.h[hour] = left[1] and table.concat(left, ",") or nil
    end
    local spans = {}
    for _, s in ipairs(rec.s) do
        local a, b = SpanOf(s)
        if a and b > cut then spans[#spans + 1] = math.max(a, cut) .. "," .. b end
    end
    rec.s = spans
    if rec.open and rec.open[1] < cut then rec.open[1] = math.min(cut, rec.open[2]) end
    Gen(rec)
end

local capWarned = false
local function Trim2Cap(rec)
    local target = CHAT_CAP * 0.95
    local n = Bytes(rec)
    local c, p = rec.c, rec.p
    local kc, kp, lost = 0, 0, rec.lost or 0
    while n > target and (c[kc + 1] or p[kp + 1]) do
        local tc = c[kc + 1] and tonumber(c[kc + 1]:match("^(%d+)"))
        local tp = p[kp + 1] and tonumber(p[kp + 1]:match("^(%d+)"))
        if tc and (not tp or tc <= tp) then
            n = n - #c[kc + 1] - ENTRY_COST
            kc = kc + 1
            if tc > lost then lost = tc end
        else
            n = n - #p[kp + 1] - ENTRY_COST
            kp = kp + 1
            local last = tp - tp % 3600 + 3599
            if last > lost then lost = last end
        end
    end
    -- Lines are gone up to lost: everything else at or before it goes too,
    -- and spans start after it (the site must not read the gap as quiet).
    rec.lost = lost
    Purge(rec, lost)
    if not capWarned then
        capWarned = true
        ns.Print("guild chat kept for the export is full: the oldest lines were dropped. Export it and enter the receipt to free space.")
    end
end

local function MB(n) return string.format("%.1f", n / 1048576) end

-- Lines kept at or before cut (client time), by halves (lines are oldest first).
local function LinesUpTo(rec, cut)
    local c = rec.c
    local lo, hi = 0, #c
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if (tonumber(c[mid]:match("^(%d+)")) or 0) <= cut then lo = mid else hi = mid - 1 end
    end
    return lo
end

-- Chat the live site confirmed (a receipt that is not a test copy's) waits
-- here for Tidy up (D-2337): its end in client time, or nil.
local function LiveCut(rec)
    local cut = tonumber(rec.liveL)
    if not cut then return nil end
    -- Never past the cursor: the chat after it has not been confirmed.
    if rec.cursorL and cut > rec.cursorL then cut = rec.cursorL end
    return cut
end

local function CheckSize(rec)
    local n = Bytes(rec)
    -- Review R2: at the cap, confirmed chat goes first (as Check removed it
    -- before Tidy up existed, D-1523), so recording never stops for chat the
    -- site already has. Only then are unconfirmed lines dropped.
    local live = n > CHAT_CAP and LiveCut(rec)
    if live and LinesUpTo(rec, live) > 0 then
        local k = LinesUpTo(rec, live)
        Purge(rec, live)
        ns.Print("guild chat kept for the export is full: " .. k .. (k == 1 and " line" or " lines")
            .. " your guild's bot already confirmed were removed to keep recording.")
        n = Bytes(rec)
    end
    if n > CHAT_CAP then
        Trim2Cap(rec)
        n = Bytes(rec)
    end
    local pct, w = n / CHAT_CAP, rec.warned or 0
    if pct >= 0.9 then
        if w < 90 then
            rec.warned = 90
            ns.Print("guild chat kept for the export is 90% full (" .. MB(n) .. " of " .. MB(CHAT_CAP)
                .. " MB). Past it the oldest lines are dropped: export it and enter the receipt.")
        end
    elseif pct >= 0.7 then
        if w < 70 then
            rec.warned = 70
            ns.Print("guild chat kept for the export is 70% full (" .. MB(n) .. " of " .. MB(CHAT_CAP)
                .. " MB). Export it and enter the receipt to free space.")
        end
    elseif w > 0 then
        rec.warned = nil
    end
end

local function Append(rec, field, s)
    local list = rec[field]
    list[#list + 1] = s
    Grow(rec, #s + ENTRY_COST)
    CheckSize(rec)
end

-- bytes kept, the cap, percent of the cap.
function GC.Usage()
    local rec = Rec(false)
    local n = rec and Bytes(rec) or 0
    return n, CHAT_CAP, math.floor(n * 100 / CHAT_CAP)
end

-- Lines left out: { name = a sender name the format cannot carry, empty = nothing left after stripping }.
function GC.Skipped()
    local rec = Rec(false)
    return { name = rec and rec.skipName or 0, empty = rec and rec.skipEmpty or 0 }
end

---------------------------------------------------------------------------
-- Spans
---------------------------------------------------------------------------
local function CloseOpen(rec)
    local o = rec.open
    if not o then return end
    rec.open = nil
    if o[2] > o[1] then Append(rec, "s", o[1] .. "," .. o[2]) end
end

-- Online and recording at now: the open span reaches it, or a new one starts
-- (spans never overlap: a new one starts after the last).
local function Touch(rec, now)
    local o = rec.open
    if o and now >= o[2] and now - o[2] <= SPAN_GAP then
        o[2] = now
        return
    end
    CloseOpen(rec)
    local from = now - 1
    local last, lt = rec.s[#rec.s], nil
    if last then lt = select(2, SpanOf(last)) end
    if lt and from <= lt then from = lt + 1 end
    if from > now then from = now end
    rec.open = { from, now }
end

-- Another module wrote something this character saw (a roster change):
-- the span reaches now when recording.
function GC.Touch()
    if not Recording() then return end
    local rec = Rec(true)
    if rec then Touch(rec, Now(rec)) end
end

---------------------------------------------------------------------------
-- Recording
---------------------------------------------------------------------------
local pending = false

local function AddHidden(rec, t)
    local hour = t - t % 3600
    local old = rec.h[hour]
    local new = old and (old .. "," .. t) or tostring(t)
    rec.h[hour] = new
    Grow(rec, #new - (old and #old or -ENTRY_COST))
    CheckSize(rec)
end

-- One CHAT_MSG_GUILD line (text, sender as the event gives them).
function GC.NoteLine(text, sender)
    if not Recording() then return false end
    local rec = Rec(true)
    if not rec then return false end
    local t = Now(rec)
    Touch(rec, t)
    local plain = S.Value(text)
    if type(plain) ~= "string" then
        AddHidden(rec, t)
        pending = true
        return false
    end
    plain = Clean(Strip(plain), MAX_TEXT)
    -- Nothing readable left (a line of icons only): not a line to keep.
    if not plain:find("[^ ]") then
        rec.skipEmpty = (rec.skipEmpty or 0) + 1
        return false
    end
    local name, realm = "", ""
    local who = S.Value(sender)
    if type(who) == "string" and who ~= "" then
        name, realm = NameRealm(Guild.FromFull(who))
        if not name then
            rec.skipName = (rec.skipName or 0) + 1
            AddHidden(rec, t)
            pending = true
            return false
        end
    end
    -- "C^" + 10 digits + three "^": the line stays within MAX_LINE bytes.
    plain = CutBytes(plain, MAX_LINE - 15 - #name - #realm)
    if plain == "" then
        rec.skipEmpty = (rec.skipEmpty or 0) + 1
        return false
    end
    Append(rec, "c", t .. "|" .. name .. "|" .. realm .. "|" .. plain)
    ns.Data.Bump("guildChat")
    pending = true
    return true
end

-- The roster pass (GuildActivity, once a minute while you are an officer):
-- SeenBegin() returns the function to call per online member ("Name-Realm"),
-- or nil while not recording; then SeenDone().
local seenRec, seenGen, seenHour, seenNames, seenIdx, seenFirst, seenNew

local function SeenAdd(full)
    local name, realm = NameRealm(full)
    if not name then return end
    local k = name .. "^" .. realm
    if not seenNames[k] then
        seenNames[k] = true
        seenNew = true
    end
end

function GC.SeenBegin()
    if not Recording() then return nil end
    local rec = Rec(true)
    if not rec then return nil end
    local now = Now(rec)
    Touch(rec, now)
    local hour = now - now % 3600
    if seenRec ~= rec or seenGen ~= rec.gen or seenHour ~= hour then
        seenRec, seenGen, seenHour, seenNames, seenIdx, seenFirst = rec, rec.gen, hour, {}, nil, now
        -- After a reload: this hour's entry is extended, never written twice.
        local last = rec.p[#rec.p]
        local lt = last and tonumber(last:match("^(%d+)"))
        if lt and lt - lt % 3600 == hour then
            for k in last:gmatch("|([^|]+)") do seenNames[k] = true end
            seenIdx, seenFirst = #rec.p, lt
        end
    end
    seenNew = false
    return SeenAdd
end

function GC.SeenDone()
    local rec = seenRec
    if not (rec and seenNew) then return end
    seenNew = false
    local names = {}
    for k in pairs(seenNames) do names[#names + 1] = k end
    table.sort(names, ns.Utils.ByteLess)
    local s = seenFirst .. "|" .. table.concat(names, "|")
    if seenIdx and rec.p[seenIdx] then
        Grow(rec, #s - #rec.p[seenIdx])
        rec.p[seenIdx] = s
        CheckSize(rec)
    else
        Append(rec, "p", s)
        seenIdx = #rec.p
    end
    if seenGen ~= rec.gen then seenRec = nil end
    ns.Data.Changed("guildChat")
end

local function RankIndex(rankName)
    if type(rankName) ~= "string" then return nil end
    local g = Guild.Data()
    local found
    for i, name in pairs(g and g.ranks or {}) do
        if name == rankName then
            if found then return nil end   -- two ranks of that name: not guessed
            found = i
        end
    end
    return found
end

local function RankText(i)
    return (type(i) == "number" and i >= 0 and i <= 9 and i == math.floor(i)) and tostring(i) or ""
end

-- A guild system line you saw (Guild.lua OnSystem): kind join / leave / kick /
-- promote / demote, the subject and actor ("Name-Realm"), the new rank's name.
-- Kept whatever the setting (it is not chat); exported only inside a span.
function GC.NoteSystem(kind, subject, actor, rankName)
    if not Activity.IAmOfficer() then return false end
    local sn, sr = NameRealm(subject)
    if not sn then return false end
    local rec = Rec(true)
    if not rec then return false end
    if Recording() then Touch(rec, Now(rec)) end
    local t = Now(rec)
    local an, ar = NameRealm(actor)
    local old, new = "", ""
    if kind == "promote" or kind == "demote" then
        local ni = RankIndex(rankName)
        new = RankText(ni)
        local g = Guild.Data()
        local m = g and g.members[subject]
        if m and type(m.rank) == "number" and m.rank ~= ni then old = RankText(m.rank) end
    end
    Append(rec, "m", table.concat({ t, t, kind, "sys", sn, sr, an or "", ar or "", old, new }, "|"))
    ns.Data.Changed("guildChat")
    return true
end

-- The message of the day or the rank list changed: seen as a difference from
-- the last read (lo = when the old one was last confirmed). Neither text is kept.
local function NoteChange(kind, sig)
    if not Activity.IAmOfficer() then return false end
    local rec = Rec(true)
    if not rec then return false end
    local hk, ak = kind == "motd" and "motdH" or "rankH", kind == "motd" and "motdAt" or "rankAt"
    if Recording() then Touch(rec, Now(rec)) end
    local t = Now(rec)
    local h = Hash(sig)
    local before = rec[hk]
    rec[hk] = h
    local lo = rec[ak] or t
    rec[ak] = t
    if before == nil or before == h then return false end
    Append(rec, "m", table.concat({ lo, t, kind, "diff", "", "", "", "", "", "" }, "|"))
    ns.Data.Changed("guildChat")
    return true
end

function GC.NoteMotd(text)
    local plain = S.Value(text)
    if type(plain) ~= "string" then return false end
    return NoteChange("motd", plain)
end

-- Rank names only, by the count the game gives ([VERIFY] whether the event
-- fires on Forever; nothing here depends on it). Permissions cannot be read
-- without selecting a rank in the game's own control, so a change of
-- permissions alone is not seen.
function GC.NoteRanks()
    if not (GuildControlGetNumRanks and GuildControlGetRankName) then return false end
    local n = S.Call(GuildControlGetNumRanks)
    if type(n) ~= "number" or n < 1 or n > 10 then return false end
    local names = { n }
    for i = 1, n do
        local name = S.Call(GuildControlGetRankName, i)
        if type(name) ~= "string" then return false end
        names[#names + 1] = name
    end
    return NoteChange("rankperm", table.concat(names, "\1"))
end

---------------------------------------------------------------------------
-- Export
---------------------------------------------------------------------------
local lastBlock

-- Spans in server time, clipped to [from, to], sorted.
local function ServerSpans(rec, from, to, off)
    local out = {}
    local function add(a, b)
        a, b = math.max(a + off, from), math.min(b + off, to)
        if b > a then out[#out + 1] = { a, b } end
    end
    for _, s in ipairs(rec.s) do
        local a, b = SpanOf(s)
        if a then add(a, b) end
    end
    if rec.open then add(rec.open[1], rec.open[2]) end
    -- The site takes spans sorted, touching at most: a span written twice or a
    -- clock set back would overlap, so overlapping spans are joined.
    table.sort(out, function(x, y) if x[1] ~= y[1] then return x[1] < y[1] end return x[2] < y[2] end)
    local merged = {}
    for _, sp in ipairs(out) do
        local last = merged[#merged]
        if last and sp[1] < last[2] then
            if sp[2] > last[2] then last[2] = sp[2] end
        else
            merged[#merged + 1] = sp
        end
    end
    return merged
end

local function InSpan(spans, t)
    local lo, hi = 1, #spans
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local sp = spans[mid]
        if t < sp[1] then hi = mid - 1
        elseif t > sp[2] then lo = mid + 1
        else return true end
    end
    return false
end

local function Oldest(rec)
    local first = rec.s[1] and SpanOf(rec.s[1])
    if first then return first end
    return rec.open and rec.open[1] or nil
end

local function Step(n)
    if n % STEP_ROWS == 0 then ns.Data.Step() end
end

local FLOOR = ns.Utils.EXPORT_FLOOR
-- Lines seen and not kept in one hour: the receiving side takes at most this.
local H_MAX = 100000

local LOG_KINDS = { join = "join", quit = "leave", remove = "kick", promote = "promote", demote = "demote" }
local DIFF_KINDS = { join = true, leave = true, kick = true, promote = true, demote = true }
-- M kinds that name a member (the site refuses one without); motd and rankperm name none.
local SUBJECT = DIFF_KINDS

-- M rows from Guild's data: the roster diff this character made, and the
-- game's event log. Rows from before lo / hi were kept are skipped.
local function GuildRows(add, lower, to, off, me)
    local g = Guild.Data()
    if not g then return end
    local n = 0
    for _, e in ipairs(g.log or {}) do
        n = n + 1
        Step(n)
        if type(e) == "table" and e.c == me and DIFF_KINDS[e.k] and type(e.lo) == "number" then
            local hi = (type(e.hi) == "number" and e.hi or e.t) + off
            if hi > lower and hi <= to then
                local sn, sr = NameRealm(e.n)
                local an, ar = NameRealm(e.by)
                if sn then add(e.lo + off, hi, e.k, "diff", sn, sr, an, ar, RankText(e.ro), RankText(e.rn)) end
            end
        end
    end
    for _, e in Guild.Events(g) do
        n = n + 1
        Step(n)
        local kind = type(e) == "table" and LOG_KINDS[e.k]
        local t = kind and tonumber(e.t)
        if t and t + off > lower and t + off <= to then
            local subject, actor = e.a, nil
            if kind == "kick" or kind == "promote" or kind == "demote" then subject, actor = e.b, e.a end
            local sn, sr = NameRealm(subject)
            local an, ar = NameRealm(actor)
            local new = (kind == "promote" or kind == "demote") and RankText(RankIndex(e.rank)) or ""
            -- "N hours ago": the entry happened within the hour before t.
            if sn then add(t + off - 3600, t + off, kind, "log", sn, sr, an, ar, "", new) end
        end
    end
end

-- One build; false when the data changed meanwhile (a stepped build).
local function Build(rec, from, lower, to, off, maxRows, maxBytes)
    local gen = rec.gen
    local spans = ServerSpans(rec, from, to, off)
    if not spans[1] then return nil end
    local K, Sl, P, C, H, M = {}, {}, {}, {}, {}, {}
    local bytes, n = 0, 0
    -- Rows left out because the site would refuse them, counted, never guessed:
    -- c = a line older than the one before it (the clock was set back),
    -- h = an hour count outside every span, m = a member event without its member;
    -- p = a member in an hour of the window that overlaps no span, or a second
    -- spelling (case) of a member already in that hour;
    -- p, and the others too, when the time is before 2024 (EXPORT_FLOOR).
    -- hcap: hour counts over H_MAX, sent as H_MAX.
    local dropped = { c = 0, h = 0, m = 0, p = 0, hcap = 0 }
    local function line(list, s)
        list[#list + 1] = s
        bytes = bytes + #s + 1
    end

    -- K: the roster's rank names now.
    local g = Guild.Data()
    local ranks = {}
    for i, name in pairs(g and g.ranks or {}) do
        if type(i) == "number" and i >= 0 and i <= 9 and type(name) == "string" then ranks[i] = name end
    end
    if not next(ranks) and GuildControlGetNumRanks and GuildControlGetRankName then
        local count = S.Call(GuildControlGetNumRanks)
        if type(count) == "number" then
            for i = 1, math.min(count, 10) do
                local name = S.Call(GuildControlGetRankName, i)
                if type(name) == "string" then ranks[i - 1] = name end
            end
        end
    end
    for i = 0, 9 do
        local name = ranks[i] and Clean(ranks[i], 32)
        if name and name ~= "" then line(K, "K^" .. i .. "^" .. name) end
    end

    for _, sp in ipairs(spans) do line(Sl, "S^" .. sp[1] .. "^" .. sp[2]) end

    -- P: one row per hour and member.
    local rows, seen = {}, {}
    for _, s in ipairs(rec.p) do
        n = n + 1
        Step(n)
        local t = tonumber(s:match("^(%d+)"))
        if t and t + off < FLOOR then
            for _ in s:gmatch("|([^|]+)") do dropped.p = dropped.p + 1 end
        elseif t then
            local ts = t + off
            local hour = ts - ts % 3600
            -- An hour that ends by the cursor went out before; one that starts
            -- after to goes next time. Neither is a loss.
            if hour + 3600 > lower + 1 and hour <= to then
                local ok = false
                for _, sp in ipairs(spans) do
                    if sp[1] < hour + 3600 and sp[2] >= hour then ok = true break end
                end
                for k in s:gmatch("|([^|]+)") do
                    local id = hour .. "^" .. k
                    -- One member per hour by the site's member key (lowercase
                    -- name-realm, Export.MemberKey): a second spelling of the
                    -- same name is one presence, kept once and counted.
                    local key = hour .. "^" .. k:lower()
                    if not ok then
                        dropped.p = dropped.p + 1
                    elseif not seen[key] then
                        seen[key] = id
                        rows[#rows + 1] = id
                    elseif seen[key] ~= id then
                        dropped.p = dropped.p + 1
                    end
                end
            end
        end
    end
    -- By bytes (true, true): Lua's < follows the client's locale, and a
    -- re-export must give the same bytes on every client.
    ns.Utils.SortBy(rows, function(id) return string.format("%010d", tonumber(id:match("^(%d+)"))) .. id end, true, true)
    for _, id in ipairs(rows) do line(P, "P^" .. id) end

    -- The sessions and their P rows alone leave no room for a chat line: cut
    -- at the end of the last session that, with K and the P rows of its hours,
    -- stays within half the room, so the block holds whole sessions and room
    -- for their chat lines. When not even the first session fits, halve. A cut
    -- just before the first chat line instead would be met again by the next
    -- export (from that receipt) and send nothing more.
    local half = from + math.floor((to - from) / 2)
    if #K + #Sl + #P >= maxRows or bytes >= maxBytes then
        local r, b, keep, pi = #K, 0, nil, 1
        for _, s in ipairs(K) do b = b + #s + 1 end
        for j, s in ipairs(Sl) do
            r, b = r + 1, b + #s + 1
            local stop = spans[j][2]
            while P[pi] and tonumber(P[pi]:match("^P%^(%d+)")) <= stop do
                r, b = r + 1, b + #P[pi] + 1
                pi = pi + 1
            end
            if r > maxRows / 2 or b > maxBytes / 2 then break end
            keep = j
        end
        local stop = keep and spans[keep][2]
        if stop and stop > from and stop < to then
            if rec.gen ~= gen then return false end
            return nil, stop
        end
        if not keep and half > from then
            if rec.gen ~= gen then return false end
            return nil, half
        end
    end

    -- C: the lines, in order; where the budget runs out, the export ends.
    -- The site takes them by time: one older than the last kept is left out.
    local cut, lastC
    for _, s in ipairs(rec.c) do
        n = n + 1
        Step(n)
        local t, rest = s:match("^(%d+)|(.*)$")
        t = tonumber(t)
        if t then
            local ts = t + off
            if ts > to then break end
            if ts < FLOOR then
                dropped.c = dropped.c + 1
            elseif lastC and ts < lastC then
                dropped.c = dropped.c + 1
            elseif ts > lower and InSpan(spans, ts) then
                lastC = ts
                line(C, "C^" .. ts .. "^" .. (rest:gsub("|", "^")))
                if #C + #K + #Sl + #P > maxRows or bytes > maxBytes then
                    C[#C] = nil
                    cut = ts - 1
                    -- No chat line would go: never end the block just before
                    -- the first one (the next export would stop there again).
                    -- Halve: the window shrinks until the line fits, or ends
                    -- before it and moves the cursor forward.
                    if #C == 0 or cut <= lower then cut = half end
                    break
                end
            end
        end
    end
    if cut then
        if rec.gen ~= gen then return false end
        return nil, cut
    end

    -- H: lines seen and not kept, per hour.
    local hours = {}
    for hour in pairs(rec.h) do hours[#hours + 1] = hour end
    table.sort(hours)
    for _, hour in ipairs(hours) do
        local count = 0
        for t in rec.h[hour]:gmatch("%d+") do
            local ts = tonumber(t) + off
            if ts > lower and ts <= to then count = count + 1 end
        end
        local a, b = math.max(hour + off, from), math.min(hour + off + 3600, to)
        if hour + off < FLOOR then
            if rec.h[hour] ~= "" then dropped.h = dropped.h + 1 end
        elseif count > 0 and b > a then
            local inSpan = false
            -- [a, b) against the closed span [from, to].
            for _, sp in ipairs(spans) do
                if sp[1] < b and sp[2] >= a then inSpan = true break end
            end
            if inSpan then
                -- Capped only when sent: an hour left out is counted under h alone.
                if count > H_MAX then count, dropped.hcap = H_MAX, dropped.hcap + 1 end
                line(H, "H^" .. a .. "^" .. b .. "^" .. count)
            else
                dropped.h = dropped.h + 1
            end
        end
    end

    -- M: what this character saw, then the roster diff and the event log.
    local mrows = {}
    local function add(lo, hi, kind, src, sn, sr, an, ar, old, new)
        if lo < FLOOR then dropped.m = dropped.m + 1 return end
        if hi > lower and hi <= to and InSpan(spans, hi) and lo <= hi then
            if SUBJECT[kind] then
                if not (sn and sn ~= "" and sr and sr ~= "") then dropped.m = dropped.m + 1 return end
            else
                sn, sr = "", ""   -- motd and rankperm name no member
            end
            mrows[#mrows + 1] = table.concat({ lo, hi, kind, src, sn, sr, an or "", ar or "", old or "", new or "" }, "^")
        end
    end
    for _, s in ipairs(rec.m) do
        local f = {}
        for v in (s .. "|"):gmatch("([^|]*)|") do f[#f + 1] = v end
        local lo, hi = tonumber(f[1]), tonumber(f[2])
        if lo and hi then add(lo + off, hi + off, f[3], f[4], f[5], f[6], f[7], f[8], f[9], f[10]) end
    end
    GuildRows(add, lower, to, off, ns.Store.Me())
    ns.Utils.SortBy(mrows, function(s)
        local lo, hi = s:match("^(%d+)%^(%d+)")
        return string.format("%010d%010d", tonumber(lo), tonumber(hi)) .. s
    end, true, true)
    for _, s in ipairs(mrows) do line(M, "M^" .. s) end

    if rec.gen ~= gen then return false end
    local count = #K + #Sl + #P + #C + #H + #M
    if count > maxRows or bytes > maxBytes then
        -- What is left over P / M / H alone: half the range.
        return nil, from + math.floor((to - from) / 2)
    end
    return { K = K, S = Sl, P = P, C = C, H = H, M = M, dropped = dropped }, count, bytes
end

-- The CHAT block of a session export, TALOD-CHAT v1:
--   ExportBlock(fromUnix, toUnix, offset [, opts]) -> lines, rowCount, info
-- fromUnix: nil = the acknowledged cursor, else the oldest span kept. toUnix:
-- nil = now (any length: the window has no span or age limit; only the
-- row and byte caps cut it, see cut). offset: GetServerTime() -
-- time() (times are kept in client time). opts: maxRows, maxBytes (the
-- block's share of the bundle). lines: the block's lines without line ends,
-- "TALOD-CHAT^1" and the X line first. rowCount: its K, S, P, C, H and M
-- lines. info: { from, to, off, seq, bytes, cut } (cut: to was moved
-- earlier to fit; the next export starts at that one's receipted cursor). nil when you are not an officer or there is nothing to export.
-- A big log is built in steps when this runs inside a ns.Data.Background job
-- (Data.Step every STEP_ROWS rows, sorts stepped); called anywhere else it
-- runs in one go. Never call it through pcall inside a job (a step yields).
function GC.ExportBlock(fromUnix, toUnix, offset, opts)
    if not Activity.IAmOfficer() then return nil end
    local rec = Rec(false)
    if not rec then return nil end
    opts = opts or {}
    local off = math.floor(tonumber(offset) or 0)
    local maxRows = math.min(tonumber(opts.maxRows) or MAX_ROWS, MAX_ROWS)
    local maxBytes = tonumber(opts.maxBytes) or MAX_BYTES
    local nowS = time() + off
    for _ = 1, 40 do
        local from, inclusive = tonumber(fromUnix), false
        if not from then
            if rec.cursor then
                from = rec.cursor
            else
                local oldest = Oldest(rec)
                if not oldest then return nil end
                from, inclusive = oldest + off, true
            end
        end
        from = math.floor(from)
        -- Nothing before 2024 is sent: a window reaching back further starts there.
        if from < FLOOR then from, inclusive = FLOOR, true end
        local to = math.floor(tonumber(toUnix) or nowS)
        local lower = inclusive and from - 1 or from
        local cut = false
        while to > from do
            local blocks, count, bytes = Build(rec, from, lower, to, off, maxRows, maxBytes)
            if blocks == false then break end
            if blocks == nil and count == nil then return nil end
            if blocks then
                local seq = (rec.seq or 0) + 1
                local lines = { ns.NAME .. "-CHAT^1", "X^" .. seq .. "^" .. from .. "^" .. to .. "^" .. STRIP_V }
                -- The protocol's own header token: fixed by the format, never the brand.
                for _, part in ipairs({ "K", "S", "P", "C", "H", "M" }) do
                    for _, s in ipairs(blocks[part]) do lines[#lines + 1] = s end
                end
                local info = { from = from, to = to, off = off, seq = seq, rows = count,
                    bytes = bytes + #lines[1] + #lines[2] + 2, cut = cut, dropped = blocks.dropped }
                lastBlock = info
                return lines, count, info
            end
            to, cut = count, true
        end
        if to <= from then return nil end
    end
    return nil
end

local function NormCrc(crc)
    if type(crc) == "number" then return string.format("%08x", crc % 4294967296) end
    if type(crc) ~= "string" then return nil end
    crc = crc:lower():gsub("[^%x]", "")
    if #crc ~= 8 then return nil end
    return crc
end

-- The bundle holding the last ExportBlock was made: remember it for its
-- receipt. parts: what it carried ("C", "AC"). Builder of the bundle calls it
-- once the CRC is known.
function GC.NoteExport(fromUnix, toUnix, rows, crc, parts)
    local rec = Rec(false)
    crc = NormCrc(crc)
    if not (rec and crc and tonumber(fromUnix) and tonumber(toUnix)) then return false end
    local b = lastBlock
    local mine = b and b.from == fromUnix and b.to == toUnix
    local list = rec.exports
    local entry = { from = fromUnix, to = toUnix, rows = rows, crc = crc, parts = parts,
        off = mine and b.off or 0, at = time() }
    -- The same bundle made again (same CRC): one entry, refreshed where it
    -- stands, so re-exports never push older bundles out of the list.
    local at
    for i, x in ipairs(list) do
        if type(x) == "table" and x.crc == crc then at = i break end
    end
    if at then list[at] = entry else list[#list + 1] = entry end
    ns.Utils.TrimOldest(list, MAX_EXPORTS)
    if mine and b.seq > (rec.seq or 0) then rec.seq = b.seq end
    ns.Data.Changed("guildChat")
    return true
end

function GC.Exports()
    local rec = Rec(false)
    return rec and rec.exports or {}
end

-- A receipt for an export (its toUnix and bundle CRC) was typed. Honoured only
-- for the export that starts at the acknowledged cursor (the first ever, or
-- one an older copy marked skip: it had left out data then too old to
-- submit; new exports never set it): then the cursor moves to its
-- toUnix (the lines stay until Tidy up, D-2337). Returns true, or false and
-- why: "nomatch" (no such export), "already" (receipted before), "earlier" (an
-- earlier export's receipt is needed first), "order" (made from an older
-- cursor: export again).
function GC.Receipt(toUnix, crc, live)
    local rec = Rec(false)
    if not rec then return false, "nomatch" end
    crc, toUnix = NormCrc(crc), tonumber(toUnix)
    local e
    for i = #rec.exports, 1, -1 do
        local x = rec.exports[i]
        if x.to == toUnix and x.crc == crc then e = x break end
    end
    if not e then return false, "nomatch" end
    local cur = rec.cursor
    if cur and e.to <= cur then return false, "already" end
    if cur and e.from ~= cur and not (e.skip and e.from > cur) then
        return false, e.from > cur and "earlier" or "order"
    end
    -- The lines stay until Tidy up (D-2337); a receipt from the live site
    -- marks them confirmed (live), a test copy's only moves the cursor.
    rec.cursor, rec.cursorL = e.to, e.to - (e.off or 0)
    if live then rec.liveL = rec.cursorL end
    local keep = {}
    for _, x in ipairs(rec.exports) do
        if x.to > e.to then keep[#keep + 1] = x end
    end
    rec.exports = keep
    seenRec = nil
    ns.Data.Changed("guildChat")
    return true
end

-- Confirmed chat waiting for Tidy up: lines, and the time they run to (client time).
function GC.Confirmed()
    local rec = Rec(false)
    local cut = rec and LiveCut(rec)
    if not cut then return 0, nil end
    return LinesUpTo(rec, cut), cut
end

-- Lines past the cursor (not confirmed by any receipt): what the next export carries.
function GC.LinesAfterCursor()
    local rec = Rec(false)
    if not rec then return 0 end
    local cut = tonumber(rec.cursorL)
    return #rec.c - (cut and LinesUpTo(rec, cut) or 0)
end

-- Tidy up: removes the chat the live site confirmed. Returns the lines removed.
function GC.TidyConfirmed()
    local rec = Rec(false)
    local cut = rec and LiveCut(rec)
    if not cut then return 0 end
    local k = LinesUpTo(rec, cut)
    Purge(rec, cut)
    seenRec = nil
    ns.Data.Changed("guildChat")
    return k
end

-- "Clear exported" (behind a confirmation on the screen): removes everything
-- up to the newest export's end without a receipt, the way the cap does. The
-- cursor, seq and exports stay: the next export still starts where the
-- receiving side confirmed, and the cleared stretch goes out with no span
-- (unrecorded, never quiet). Receipts work as they would without the clear.
function GC.ClearExported()
    local rec = Rec(false)
    if not rec then return false end
    local e
    for _, x in ipairs(rec.exports) do
        if not e or x.to > e.to then e = x end
    end
    if not e then return false end
    local cut = e.to - (e.off or 0)
    if (rec.lost or 0) >= cut then return false end
    rec.lost = cut
    Purge(rec, cut)
    seenRec = nil
    ns.Data.Changed("guildChat")
    return true
end

---------------------------------------------------------------------------
-- Module
---------------------------------------------------------------------------
-- Every frame this is one clock check. Once a second: the setting and the
-- officer check (both cheap); not recording, it stops there, unless recording
-- just stopped (or this is the first check since login), when the open span
-- is closed once. Recording, the open span is moved to now every
-- SPAN_STEP seconds of the clock the span is written in (lines, roster
-- passes and events move it themselves).
local SPAN_STEP = 5
local lastTick, lastSpan, wasOn = -math.huge, -math.huge, nil
local function Tick()
    local now = GetTime()
    if now - lastTick < TICK_STEP then return end
    lastTick = now
    if pending then
        pending = false
        ns.Data.Notify("guildChat")
    end
    local on = Recording()
    if not on then
        if wasOn ~= false then
            wasOn = false
            local rec = Rec(false)
            if rec and rec.open then CloseOpen(rec) ns.Data.Changed("guildChat") end
        end
        return
    end
    wasOn = true
    local t = time()
    if t - lastSpan < SPAN_STEP then return end
    lastSpan = t
    local rec = Rec(true)
    if rec then Touch(rec, Now(rec)) end
end

local function OnEvent(event, ...)
    if event == "CHAT_MSG_GUILD" then
        local text, sender = ...
        GC.NoteLine(text, sender)
    elseif event == "GUILD_MOTD" then
        GC.NoteMotd((...))
    elseif event == "GUILD_RANKS_UPDATE" then
        GC.NoteRanks()
    elseif event == "PLAYER_GUILD_UPDATE" then
        GC.Recheck()
    end
end

ns.RegisterModule("GuildChat", {
    defaults = { guildChatRecord = false },
    init = function() ns.Data.Source("guildChat") end,
    tick = Tick,
    events = { "CHAT_MSG_GUILD", "GUILD_MOTD", "GUILD_RANKS_UPDATE", "PLAYER_GUILD_UPDATE" },
    onEvent = OnEvent,
})
