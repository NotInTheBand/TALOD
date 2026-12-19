-- TALOD - Groups: every party and raid you were in, one record per group.
--
-- A session starts when you join a group and ends when you are on your own
-- again (SOLO_CONFIRM seconds, so a loading screen or a quick re-invite does
-- not split it). A party that becomes a raid stays one session, marked raid
-- from then on. After a /reload or a relog within RESUME seconds, still in a
-- group, the open session goes on; otherwise it ends at the last time it was
-- seen.
--
-- Per session: when, how long, where (time per zone, instances), who led,
-- every member (what the game shows of them while grouped: class, race,
-- level at join and last, guild and guild rank, role, raid subgroup and
-- rank, highest health and power seen, time grouped with you, time offline
-- and AFK, deaths seen), joins / leaves / deaths in order, group chat, and
-- loot from the loot messages.
--
-- Unknown stays unknown: a member whose name the game hides is not recorded
-- (counted in `hidden`), a hidden chat line counts in `chatHidden`, a hidden
-- value is left out, never stored as 0. Deaths count only when the member was
-- seen alive and then dead.
--
-- Unit reads are spread over ticks (PASS_READS per tick, a pass at most once
-- a second): a 40-player raid read in one frame is a visible hitch.
--
-- Saved data: TALODDB.groups = { n (last id), cur = the open session, list =
-- closed sessions (oldest first) }. Session = { id, c, kind = "party" /
-- "raid", bg (a battleground), raidAt, start, last, stop, size (most members),
-- leader, zone, zones = { [zone] = seconds }, zl = { zones in the order first
-- seen }, zi = { [zone] = instance type }, m, names (closed: every member's
-- name, for search), ev = { "t|kind|who" }, chat = { "t|who|channel|text" },
-- chatHidden, chatDrop, loot = { "t|who|link|count" }, deaths, hidden,
-- evt (an event party: the time it was flagged; see "Event parties") }.
-- m: open session { [Name-Realm] = member }; closed { packed member strings }
-- (MEMBER_FIELDS, Store.PackList with "|"; read with Groups.Members).
--
-- Store v3 (the session export, Export.lua) adds per record, all optional, so
-- v2 code reads a v3 record as it always did:
--   me    = { cls, lvl, g, gr, sub }: your own facts while grouped (you are
--           never in m; the export needs your own line).
--   so    = the server-time offset in seconds (GetServerTime() - time(),
--           rounded to 60), measured once: at close, or at the first export of
--           an older record. Every exported time of the record uses this one
--           value, so an export of the same record gives the same bytes.
--   sub   = the bundle checksum whose receipt confirmed the record; nil = not
--           submitted yet. Unsubmitted records are never dropped by count or
--           by the cleanup rule, only by the byte cap UNSENT_CAP (oldest first,
--           one chat line).
--   marks = { [key] = "BENCH,LATE,EARLY" } officer marks ("" = cleared by the
--           officer, so the LATE / EARLY pre-fill leaves it alone),
--   notes = { [key] = text }, bench = { "Name-Realm" } (benched, never seen in
--           the group).
-- groups.exports = the last EXPORTS_KEPT bundles built ({ crc, to, rows, at,
-- c, ids, starts, chat }), for the receipt check.

local ADDON_NAME, ns = ...
local S = ns.Secret

local Groups = {}
ns.Groups = Groups

local STEP = 1                 -- seconds between passes over the group
local PASS_READS = 10          -- units read per tick
local GAP = 30                 -- a longer gap between reads (loading, a freeze) is not counted as time
local SOLO_CONFIRM = 5         -- seconds out of a group before the session ends
local RESUME = 15 * 60         -- an open session goes on after a reload / relog this soon
local LOGIN_GRACE = 10         -- seconds after login before "not in a group" ends a session
local MIN_KEEP = 60            -- shorter sessions with no chat are not kept (a stray invite)
local MAX_SESSIONS = 500
local MAX_CHAT = 1000          -- lines per session (the oldest go first; counted in chatDrop)
local MAX_EVENTS = 600
local MAX_LOOT = 400
-- Unsubmitted records (not yet confirmed by a receipt) are kept whatever
-- their number or age, up to about this many bytes of estimated saved size.
local UNSENT_CAP = 1024 * 1024
local MARK_WINDOW = 600        -- LATE / EARLY pre-fill: joined later / left earlier than this
local MARK_ORDER = { "BENCH", "LATE", "EARLY" }

Groups.MAX_CHAT = MAX_CHAT
Groups.MAX_SESSIONS = MAX_SESSIONS
Groups.UNSENT_CAP = UNSENT_CAP
Groups.MARK_WINDOW = MARK_WINDOW
Groups.MARK_ORDER = MARK_ORDER
-- The groups store version this file reads (Store.DEFS needs it before migrating).
Groups.READS = { groups = 3 }

local function db() return ns.DB() end

local function Store()
    local d = db().groups
    if type(d) ~= "table" then
        d = { n = 0, list = {} }
        db().groups = d
    end
    d.list = d.list or {}
    d.n = d.n or 0
    return d
end
Groups.Store = Store

local function Changed() ns.Data.Changed("groups") end

---------------------------------------------------------------------------
-- Packed records
---------------------------------------------------------------------------
local MEMBER_FIELDS = { "key", "cls", "race", "lvl0", "lvl", "g", "gr", "role", "sub", "lead", "ml",
    "join", "left", "secs", "off", "afk", "dead", "hp", "pw", "pwm", "zone" }
Groups.MEMBER_FIELDS = MEMBER_FIELDS

local function PackMember(m)
    local values = {}
    for i, f in ipairs(MEMBER_FIELDS) do values[i] = m[f] end
    return ns.Store.PackList(values, #MEMBER_FIELDS, "|")
end

local function UnpackMember(s)
    local raw = ns.Store.SplitList(s, "|")
    local m = {}
    for i, f in ipairs(MEMBER_FIELDS) do m[f] = raw[i] and ns.Store.UnpackValue(raw[i]) or nil end
    return m
end
Groups.PackMember, Groups.UnpackMember = PackMember, UnpackMember

local function Pack(...)
    local n = select("#", ...)
    return ns.Store.PackList({ ... }, n, "|")
end

local function Unpack(s)
    local out = {}
    for i, raw in ipairs(ns.Store.SplitList(s, "|")) do out[i] = ns.Store.UnpackValue(raw) end
    return out
end

local function Push(list, value, max)
    list[#list + 1] = value
    local over = #list - max
    if over > 0 then
        for _ = 1, over do table.remove(list, 1) end
    end
    return over > 0 and over or 0
end

---------------------------------------------------------------------------
-- Names
---------------------------------------------------------------------------
-- Members are keyed the server's way ("Name-Realm"; "First Surname-Realm" on
-- Forever), as the guild and audit records are, so one player is one key.
local function UnitKey(unit)
    local name, realm = S.CallMulti(2, UnitName, unit)
    if type(name) ~= "string" or name == "" or name == (UNKNOWNOBJECT or "Unknown") then return nil end
    return ns.Guild.FullName(name, realm)
end

local function ChatKey(sender)
    if type(sender) ~= "string" or sender == "" then return nil end
    return ns.Guild.FromFull(sender)
end

function Groups.Short(key) return ns.Guild.Short(key) end

---------------------------------------------------------------------------
-- Sessions
---------------------------------------------------------------------------
local live = {}                -- [key] = { at = GetTime() of the last read, dead = last known, unit }
local pass                     -- { units, i, seen } a walk over the group in progress
local passAt = -math.huge
local soloAt                   -- GetTime() the group was first seen gone
local loginAt                  -- GetTime() at init
local resumed = false          -- the open session from the saved data was checked
local lastStep

function Groups.Current() return db() and Store().cur or nil end

local function Event(s, kind, who)
    s.ev = s.ev or {}
    Push(s.ev, Pack(time(), kind, who), MAX_EVENTS)
end

local function Open(kind)
    local d = Store()
    d.n = d.n + 1
    local now = time()
    local s = { id = d.n, c = ns.Store.Me(), kind = kind, start = now, last = now, size = 1, m = {}, zones = {}, zl = {},
        ev = {}, chat = {}, loot = {}, deaths = 0 }
    if kind == "raid" then s.raidAt = now end
    d.cur = s
    live, pass = {}, nil
    Changed()
    return s
end

-- Every member's name in one string: the session lists search it without unpacking.
local function NameList(s)
    local names = {}
    for key in pairs(s.m) do names[#names + 1] = Groups.Short(key) end
    table.sort(names)
    return table.concat(names, " ")
end

---------------------------------------------------------------------------
-- Submitted records and the byte cap
---------------------------------------------------------------------------
-- The server-time offset (GetServerTime() - time()) rounded to 60 s; 0 on a
-- client without GetServerTime; nil when the game gives no readable value.
function Groups.Offset()
    if type(GetServerTime) ~= "function" then return 0 end
    local st = S.Call(GetServerTime)
    local now = time()
    if type(st) ~= "number" or st ~= st or type(now) ~= "number" then return nil end
    return math.floor((st - now) / 60 + 0.5) * 60
end

-- The record's stored offset, measured and stored now when it has none yet
-- (an older record at its first export). nil when it cannot be measured.
function Groups.RecordOffset(s)
    if type(s.so) == "number" then return s.so end
    local so = Groups.Offset()
    if so then s.so = so end
    return so
end

function Groups.IsSubmitted(s) return type(s) == "table" and type(s.sub) == "string" and s.sub ~= "" end

function Groups.MarkSubmitted(s, crc)
    if type(s) ~= "table" or type(crc) ~= "string" or crc == "" then return false end
    s.sub = crc
    s.chg = nil
    Changed()
    return true
end

-- "Include again": the record goes in the next export.
function Groups.IncludeAgain(s)
    if not Groups.IsSubmitted(s) then return false end
    s.sub = nil
    s.chg = nil
    -- Sent again, it is no longer archived (Review R3: never purged by its old date).
    s.arc = nil
    Changed()
    return true
end

-- Marks, a note or the bench edited after the bot has the record: the
-- officer sees "Changed after export" and decides whether to send it again.
local function Edited(s) if Groups.IsSubmitted(s) then s.chg = true end end
function Groups.ChangedAfterExport(s) return Groups.IsSubmitted(s) and s.chg == true end

-- Archived by End of day's Tidy up (D-2335): arc is the time it was archived.
-- Only a record marked Exported is ever archived; it is removed ARCHIVE_DAYS
-- later (Export.PurgeArchived) unless Restore or Include again clears it.
-- Restore leaves arc = false: kept, and Tidy up never offers it again.
function Groups.IsArchived(s) return Groups.IsSubmitted(s) and type(s.arc) == "number" end
function Groups.Archive(s, at)
    if not Groups.IsSubmitted(s) or Groups.IsArchived(s) then return false end
    s.arc = at or time()
    Changed()
    return true
end
function Groups.Restore(s)
    if type(s) ~= "table" or type(s.arc) ~= "number" then return false end
    s.arc = false
    Changed()
    return true
end
-- Removes records by a test (End of day's 30-day purge). Returns how many.
function Groups.RemoveWhere(test)
    local d = Store()
    local keep, n = {}, 0
    for _, s in ipairs(d.list) do
        if test(s) then n = n + 1 else keep[#keep + 1] = s end
    end
    if n > 0 then d.list = keep Changed() end
    return n
end

-- The marks the pre-fill gave a member ("LATE", "LATE,EARLY"; "" when the
-- officer has set them since or none were filled in).
function Groups.AutoMarks(s, key)
    local a = type(s) == "table" and type(s.auto) == "table" and s.auto[key]
    return type(a) == "string" and a or ""
end

-- Estimated saved size of a closed record in bytes (a Lua string costs about
-- its length plus a header, a table entry about 40 bytes). Kept per record in
-- a weak table: closed records change only through the officer's edits below,
-- which forget it.
local sizes = setmetatable({}, { __mode = "k" })
local function StrCost(v) return type(v) == "string" and (#v + 40) or 16 end
function Groups.RecordSize(s)
    if type(s) ~= "table" then return 0 end
    local n = sizes[s]
    if n then return n end
    n = 400
    for _, field in ipairs({ "m", "chat", "ev", "loot", "bench" }) do
        local list = s[field]
        if type(list) == "table" then
            for _, v in pairs(list) do
                if type(v) == "table" then n = n + 200 + #MEMBER_FIELDS * 24 else n = n + StrCost(v) end
            end
        end
    end
    for _, field in ipairs({ "marks", "notes", "zones", "zi" }) do
        local map = s[field]
        if type(map) == "table" then
            for k, v in pairs(map) do n = n + StrCost(k) + StrCost(v) end
        end
    end
    n = n + StrCost(s.names) + StrCost(s.zone) + StrCost(s.leader)
    for _, z in ipairs(type(s.zl) == "table" and s.zl or {}) do n = n + StrCost(z) end
    sizes[s] = n
    return n
end
local function Forget(s) sizes[s] = nil end

-- Estimated bytes of the closed records not yet submitted.
function Groups.UnsentBytes()
    local n = 0
    for _, s in ipairs(Store().list) do
        if not Groups.IsSubmitted(s) then n = n + Groups.RecordSize(s) end
    end
    return n
end

local capWarned = false
-- After a record is added: past MAX_SESSIONS the oldest submitted records go
-- (never an unsubmitted one: it has not reached the guild yet); past
-- UNSENT_CAP bytes of unsubmitted records the oldest of those go, with one
-- chat line a session. Returns how many went.
function Groups.Trim()
    local d = Store()
    local list, gone = d.list, 0
    local over = #list - (Groups.MAX_SESSIONS or MAX_SESSIONS)
    if over > 0 then
        -- Archived records first, oldest archive first, then other exported
        -- ones, oldest first (Review R4: never an Exported record while
        -- archived ones are kept).
        local drop, arc = {}, {}
        for _, s in ipairs(list) do
            if Groups.IsArchived(s) then arc[#arc + 1] = s end
        end
        table.sort(arc, function(a, b) return a.arc < b.arc end)
        for _, s in ipairs(arc) do
            if over == 0 then break end
            drop[s], over = true, over - 1
        end
        for _, s in ipairs(list) do
            if over == 0 then break end
            if not drop[s] and Groups.IsSubmitted(s) then drop[s], over = true, over - 1 end
        end
        local keep = {}
        for _, s in ipairs(list) do
            if drop[s] then gone = gone + 1 else keep[#keep + 1] = s end
        end
        if gone > 0 then d.list, list = keep, keep end
    end
    local cap = Groups.UNSENT_CAP or UNSENT_CAP
    local unsent = Groups.UnsentBytes()
    if unsent > cap then
        local keep, dropped = {}, 0
        for _, s in ipairs(list) do
            if unsent > cap and not Groups.IsSubmitted(s) then
                unsent = unsent - Groups.RecordSize(s)
                dropped = dropped + 1
            else
                keep[#keep + 1] = s
            end
        end
        d.list = keep
        gone = gone + dropped
        if dropped > 0 and not capWarned then
            capWarned = true
            ns.Print("party and raid history not yet exported is full: the oldest " .. dropped .. " group"
                .. (dropped == 1 and " was" or "s were") .. " removed. Export them to keep them.")
        end
    end
    if gone > 0 then Changed() end
    return gone
end

-- A closed record's members packed (also for records merged back from an
-- older version's store).
local function PackRecord(s)
    s.names = NameList(s)
    local packed = {}
    for key, m in pairs(s.m) do
        m.here, m.key = nil, key
        local p = PackMember(m)
        if p then packed[#packed + 1] = p end
    end
    s.m, s.packed = packed, true
    if s.ev and #s.ev == 0 then s.ev = nil end
    if s.chat and #s.chat == 0 then s.chat = nil end
    if s.loot and #s.loot == 0 then s.loot = nil end
end

local function Close(s, stop)
    local d = Store()
    if d.cur == s then d.cur = nil end
    live, pass, soloAt = {}, nil, nil
    s.stop = stop or s.last or time()
    for _, m in pairs(s.m) do
        if not m.left then m.left = s.stop end
    end
    if s.stop - s.start < MIN_KEEP and #(s.chat or {}) == 0 then
        Changed()
        return nil
    end
    -- Measured once, now: the record's export times never move afterwards.
    if s.so == nil then s.so = Groups.Offset() end
    PackRecord(s)
    d.list[#d.list + 1] = s
    Groups.Trim()
    Changed()
    return s
end
Groups.Close = Close

-- Store merge (Store.DEFS groups.merge): what an older version gathered while
-- this store was parked, added back. Its records get new ids after ours. Its
-- open record becomes ours only when we have none open and it started at or
-- after the last stop we hold (it is newer than all of ours); else it is closed
-- as it was. A stale one taken over is closed by the RESUME check next step.
function Groups.MergeOlder(d, older)
    if type(d) ~= "table" or type(older) ~= "table" then return end
    d.list = d.list or {}
    d.n = tonumber(d.n) or 0
    local add = {}
    for _, s in ipairs(type(older.list) == "table" and older.list or {}) do
        if type(s) == "table" then add[#add + 1] = s end
    end
    local cur = type(older.cur) == "table" and older.cur or nil
    local lastStop = -math.huge
    for _, s in ipairs(d.list) do
        local t = type(s) == "table" and tonumber(s.stop or s.last or s.start)
        if t and t > lastStop then lastStop = t end
    end
    if cur and d.cur == nil and (tonumber(cur.start) or -math.huge) >= lastStop then
        d.n = d.n + 1
        cur.id = d.n
        d.cur = cur
    elseif cur then
        cur.stop = cur.stop or cur.last or cur.start
        for _, m in pairs(cur.m or {}) do if type(m) == "table" and not m.left then m.left = cur.stop end end
        if not cur.packed then PackRecord(cur) end
        add[#add + 1] = cur
    end
    table.sort(add, function(a, b) return (tonumber(a.start) or 0) < (tonumber(b.start) or 0) end)
    for _, s in ipairs(add) do
        d.n = d.n + 1
        s.id = d.n
        d.list[#d.list + 1] = s
    end
    -- Oldest first, as Close keeps them.
    table.sort(d.list, function(a, b)
        local ta, tb = a.stop or a.last or a.start or 0, b.stop or b.last or b.start or 0
        if ta ~= tb then return ta < tb end
        return (a.id or 0) < (b.id or 0)
    end)
end

---------------------------------------------------------------------------
-- Officer marks, notes and bench (the session export's R and B lines)
---------------------------------------------------------------------------
local MARK_KNOWN = { BENCH = true, LATE = true, EARLY = true }

-- "BENCH,LATE,EARLY" in that order, each once, unknown tokens dropped; from a
-- string or a list of tokens.
function Groups.NormalMarks(v)
    local has = {}
    if type(v) == "string" then
        for t in v:upper():gmatch("[A-Z]+") do if MARK_KNOWN[t] then has[t] = true end end
    elseif type(v) == "table" then
        for k, t in pairs(v) do
            if type(t) == "string" and MARK_KNOWN[t:upper()] then has[t:upper()] = true end
            if type(k) == "string" and t == true and MARK_KNOWN[k:upper()] then has[k:upper()] = true end
        end
    end
    local out = {}
    for _, t in ipairs(MARK_ORDER) do if has[t] then out[#out + 1] = t end end
    return table.concat(out, ",")
end

-- A member's marks as exported ("" when none).
function Groups.Marks(s, key)
    local m = type(s) == "table" and type(s.marks) == "table" and s.marks[key]
    return type(m) == "string" and Groups.NormalMarks(m) or ""
end

function Groups.SetMarks(s, key, marks)
    if type(s) ~= "table" or type(key) ~= "string" or key == "" then return false end
    s.marks = type(s.marks) == "table" and s.marks or {}
    s.marks[key] = Groups.NormalMarks(marks)
    -- The officer's own choice from now on: "auto" never comes back.
    if type(s.auto) == "table" then
        s.auto[key] = nil
        if next(s.auto) == nil then s.auto = nil end
    end
    Edited(s)
    Forget(s)
    Changed()
    return true
end

-- Cleared by the officer: kept as "" so the pre-fill does not put a mark back.
function Groups.ClearMarks(s, key) return Groups.SetMarks(s, key, "") end

function Groups.ToggleMark(s, key, token)
    token = type(token) == "string" and token:upper() or nil
    if not token or not MARK_KNOWN[token] then return false end
    local cur = Groups.Marks(s, key)
    local has = (("," .. cur .. ","):find("," .. token .. ",", 1, true)) ~= nil
    if has then
        cur = ("," .. cur .. ","):gsub("," .. token .. ",", ",")
    else
        cur = cur .. "," .. token
    end
    return Groups.SetMarks(s, key, cur)
end

function Groups.Note(s, key)
    local n = type(s) == "table" and type(s.notes) == "table" and s.notes[key]
    return type(n) == "string" and n or ""
end

-- An empty text removes the note.
function Groups.SetNote(s, key, text)
    if type(s) ~= "table" or type(key) ~= "string" or key == "" then return false end
    s.notes = type(s.notes) == "table" and s.notes or {}
    if type(text) ~= "string" or text == "" then s.notes[key] = nil else s.notes[key] = text end
    if next(s.notes) == nil then s.notes = nil end
    Edited(s)
    Forget(s)
    Changed()
    return true
end

function Groups.Bench(s) return type(s) == "table" and type(s.bench) == "table" and s.bench or {} end

-- A benched player (never seen in the group): "Name-Realm" the server's way.
function Groups.AddBench(s, key, note)
    if type(s) ~= "table" or type(key) ~= "string" or key == "" then return false end
    s.bench = type(s.bench) == "table" and s.bench or {}
    for _, k in ipairs(s.bench) do if k == key then
        if note ~= nil then Groups.SetNote(s, key, note) end
        return false
    end end
    s.bench[#s.bench + 1] = key
    if note ~= nil then Groups.SetNote(s, key, note) end
    Edited(s)
    Forget(s)
    Changed()
    return true
end

function Groups.RemoveBench(s, key)
    if type(s) ~= "table" or type(s.bench) ~= "table" then return false end
    for i = #s.bench, 1, -1 do
        if s.bench[i] == key then
            table.remove(s.bench, i)
            if #s.bench == 0 then s.bench = nil end
            Edited(s)
            Forget(s)
            Changed()
            return true
        end
    end
    return false
end

-- LATE (joined more than MARK_WINDOW after the start) and EARLY (left more
-- than MARK_WINDOW before the end) for members the officer has not marked
-- yet; a member with marks, or marks cleared (""), is left alone. Returns how
-- many members got a mark.
function Groups.PrefillMarks(s)
    if type(s) ~= "table" or not s.packed then return 0 end
    local start, stop = s.start, s.stop or s.last
    if type(start) ~= "number" or type(stop) ~= "number" then return 0 end
    local n = 0
    for _, m in ipairs(Groups.Members(s)) do
        local key = m.key
        if type(key) == "string" and not (type(s.marks) == "table" and s.marks[key] ~= nil) then
            local t = {}
            if type(m.join) == "number" and m.join > start + MARK_WINDOW then t[#t + 1] = "LATE" end
            if type(m.left) == "number" and m.left < stop - MARK_WINDOW then t[#t + 1] = "EARLY" end
            if #t > 0 then
                s.marks = type(s.marks) == "table" and s.marks or {}
                s.marks[key] = Groups.NormalMarks(t)
                -- Shown as "auto" in the marks editor until the officer clicks.
                s.auto = type(s.auto) == "table" and s.auto or {}
                s.auto[key] = s.marks[key]
                n = n + 1
            end
        end
    end
    if n > 0 then
        Forget(s)
        Changed()
    end
    return n
end

---------------------------------------------------------------------------
-- Event parties: a host flags a group as an event, then copies every
-- character name of it, pasted into the guild's bot for the event's PAP.
---------------------------------------------------------------------------
-- s.evt = the time (client) the group was flagged; a group flagged after it
-- ended takes its start, so everyone in it counts. Only members still in the
-- group at that moment or later are named: someone who left before the host
-- flagged it was not at the event.
local NAMES_HEAD = ns.NAME .. "-NAMES^1"
Groups.NAMES_HEAD = NAMES_HEAD
-- The guild's bot takes 40 names at a time (a full raid).
Groups.NAMES_MAX = 40

function Groups.IsEvent(s) return type(s) == "table" and type(s.evt) == "number" end

-- on: true flags it, false clears it. Returns the new state.
function Groups.SetEvent(s, on)
    if type(s) ~= "table" then return false end
    if on then
        if not Groups.IsEvent(s) then
            s.evt = Groups.IsOpen(s) and time() or s.start
        end
    else
        s.evt = nil
    end
    Changed()
    return Groups.IsEvent(s)
end

function Groups.ToggleEvent(s) return Groups.SetEvent(s, not Groups.IsEvent(s)) end

-- How many members of the record were in this guild while grouped, by the
-- guild each one showed (you are never in m, so you are not counted).
function Groups.GuildMates(s, guild)
    if type(s) ~= "table" or type(guild) ~= "string" or guild == "" then return 0 end
    local n = 0
    for _, m in ipairs(Groups.Members(s)) do
        if m.g == guild then n = n + 1 end
    end
    return n
end

-- Your own name in the record: the character that recorded it.
local function OwnKey(s)
    if s.c ~= nil and s.c == ns.Store.Me() then return ns.Guild.Me() end
    return s.c ~= nil and ns.Store.CharName(s.c) or nil
end

-- The event's character names, without realm, sorted, each once; plus the
-- count of names left out because they are not one or two parts of letters
-- (never guessed). nil when the group is not flagged.
function Groups.EventNames(s)
    if not Groups.IsEvent(s) then return nil, 0 end
    local from = s.evt
    local seen, out, bad = {}, {}, 0
    local NameOk = ns.Export and ns.Export.NameOk
    local function Add(key)
        if type(key) ~= "string" or key == "" then return end
        local name = Groups.Short(key)
        if type(name) ~= "string" or name == "?" or not (NameOk and NameOk(name)) then
            bad = bad + 1
            return
        end
        local k = name:lower()
        if seen[k] then return end
        seen[k] = true
        out[#out + 1] = name
    end
    Add(OwnKey(s))
    for _, m in ipairs(Groups.Members(s)) do
        if type(m.left) ~= "number" or m.left >= from then Add(m.key) end
    end
    ns.Utils.SortBy(out, function(n) return n:lower() end)
    return out, bad
end

-- The text the host pastes into the guild's bot: one line,
-- "<NAMES_HEAD>^<count>^Name,Name,...". The count lets the bot refuse a
-- paste that was cut short. The bot takes NAMES_MAX names at a time, so a
-- longer list comes in parts of NAMES_MAX, each a whole line with its own
-- count: part (default 1) picks one. Returns the text, the part and the
-- number of parts; nil when not flagged or nobody is named.
function Groups.EventNamesText(s, part)
    local names = Groups.EventNames(s)
    if not names or #names == 0 then return nil end
    local parts = math.ceil(#names / Groups.NAMES_MAX)
    part = math.floor(tonumber(part) or 1)
    if part < 1 or part > parts then part = 1 end
    local first = (part - 1) * Groups.NAMES_MAX + 1
    local some = {}
    for i = first, math.min(#names, first + Groups.NAMES_MAX - 1) do some[#some + 1] = names[i] end
    return NAMES_HEAD .. "^" .. #some .. "^" .. table.concat(some, ","), part, parts
end

-- Opens the copy box with one part of the names; with more than one part
-- the box says which and what comes next. Returns the part to copy next
-- time (1 again after the last), or nil when there was nothing to copy.
function Groups.CopyEventNames(s, part)
    local text, n, parts = Groups.EventNamesText(s, part)
    if not text then return nil end
    -- One line (Design EP1-6): the button already says which part comes next.
    local extra = parts > 1 and ("Part " .. n .. " of " .. parts .. ", " .. Groups.NAMES_MAX .. " names at a time.") or nil
    if not ns.Utils.Copy(text, "names", extra) then return nil end
    return n % parts + 1
end

-- Ends the open session now (tests, the window's End button).
function Groups.End()
    local s = Groups.Current()
    if s then return Close(s, time()) end
end

---------------------------------------------------------------------------
-- Reading the group
---------------------------------------------------------------------------
local function Units(kind, size)
    local out = {}
    if kind == "raid" then
        for i = 1, math.min(size or 0, 40) do out[#out + 1] = { "raid" .. i, i } end
    else
        for i = 1, math.min(math.max((size or 1) - 1, 0), 4) do out[#out + 1] = { "party" .. i } end
    end
    return out
end

local function Num(v) return type(v) == "number" and v == v end

-- The member this unit slot held at its last readable read, still here.
local function SlotKey(s, unit)
    for key, l in pairs(live) do
        if l.unit == unit and s.m[key] and s.m[key].here then return key end
    end
    return nil
end

local function ReadMember(s, unit, raidIndex, now, clock)
    local exists, existsHidden = S.Call(UnitExists, unit)
    -- A slot the game hides this pass (or a member still loading, named
    -- "Unknown") has not left: it stays its last member, nothing else is read.
    if existsHidden then return SlotKey(s, unit) end
    if not exists then return nil end
    if S.Call(UnitIsUnit, unit, "player") then
        -- You are not a member of your own record; your raid subgroup is kept
        -- apart for the export's own line (the slot the roster pass is on).
        if raidIndex and GetRaidRosterInfo then
            local _, _, subgroup = S.CallMulti(3, GetRaidRosterInfo, raidIndex)
            if Num(subgroup) then
                s.me = s.me or {}
                s.me.sub = subgroup
            end
        end
        return nil
    end
    local key = UnitKey(unit)
    if not key then
        local last = SlotKey(s, unit)
        if last then return last end
        s.hidden = (s.hidden or 0) + 1
        return nil
    end
    local m = s.m[key]
    if not m then
        m = { join = now, secs = 0 }
        s.m[key] = m
        if now - s.start > STEP * 3 then Event(s, "join", key) end
    elseif not m.here and m.left then
        m.left = nil
        Event(s, "back", key)
    end
    m.here = true
    local l = live[key]
    if not l then l = {} live[key] = l end
    local dt = l.at and math.min(clock - l.at, GAP) or 0
    if dt < 0 then dt = 0 end
    l.at, l.unit = clock, unit

    local _, classFile = S.CallMulti(2, UnitClass, unit)
    if type(classFile) == "string" then m.cls = classFile end
    local race = S.CallMulti(1, UnitRace, unit)
    if type(race) == "string" then m.race = race end
    local level = S.Call(UnitLevel, unit)
    if Num(level) and level > 0 then
        m.lvl = level
        m.lvl0 = m.lvl0 or level
    end
    if GetGuildInfo then
        local guild, rankName = S.CallMulti(2, GetGuildInfo, unit)
        if type(guild) == "string" and guild ~= "" then m.g, m.gr = guild, type(rankName) == "string" and rankName or m.gr end
    end
    local hpMax = S.Call(UnitHealthMax, unit)
    if Num(hpMax) and hpMax > (m.hp or 0) then m.hp = hpMax end
    local _, token = S.CallMulti(2, UnitPowerType, unit)
    if type(token) == "string" then m.pw = token end
    local pMax = S.Call(UnitPowerMax, unit)
    if Num(pMax) and pMax > (m.pwm or 0) then m.pwm = pMax end
    if UnitGroupRolesAssigned then
        local role = S.Call(UnitGroupRolesAssigned, unit)
        if type(role) == "string" and role ~= "NONE" and role ~= "" then m.role = role end
    end

    local zone
    if raidIndex and GetRaidRosterInfo then
        local _, rank, subgroup, _, _, _, rzone, _, _, raidRole, isML = S.CallMulti(11, GetRaidRosterInfo, raidIndex)
        if Num(subgroup) then m.sub = subgroup end
        if Num(rank) then m.lead = rank > 0 and rank or nil end
        if type(rzone) == "string" and rzone ~= "" then zone = rzone end
        if type(raidRole) == "string" and raidRole ~= "" and not m.role then m.role = raidRole:upper() end
        if isML == true then m.ml = true end
    else
        if UnitIsGroupLeader and S.Call(UnitIsGroupLeader, unit) == true then m.lead = 2
        elseif UnitIsGroupAssistant and S.Call(UnitIsGroupAssistant, unit) == true then m.lead = 1
        else m.lead = nil end
    end
    if zone then m.zone = zone end
    if m.lead == 2 then s.leader = key end

    m.secs = (m.secs or 0) + dt
    local connected, hidden = S.Call(UnitIsConnected, unit)
    if connected == false and not hidden then m.off = (m.off or 0) + dt end
    if UnitIsAFK and S.Call(UnitIsAFK, unit) == true then m.afk = (m.afk or 0) + dt end
    local dead, deadHidden = S.Call(UnitIsDeadOrGhost, unit)
    if not deadHidden and connected ~= false then
        dead = dead == true
        if dead and l.dead == false then
            m.dead = (m.dead or 0) + 1
            s.deaths = (s.deaths or 0) + 1
            Event(s, "died", key)
        end
        l.dead = dead
    else
        l.dead = nil
    end
    return key
end

-- Members not seen in a whole pass have left.
local function FinishPass(s, seen)
    local now = time()
    for key, m in pairs(s.m) do
        if m.here and not seen[key] then
            m.here, m.left = nil, now
            live[key] = nil
            Event(s, "left", key)
        end
    end
    ns.Data.Changed("groups.live")
end

local function ReadZone(s, dt)
    local zone = (GetRealZoneText and S.Call(GetRealZoneText)) or (GetZoneText and S.Call(GetZoneText))
    if type(zone) ~= "string" or zone == "" then return end
    if not s.zones[zone] then
        s.zones[zone] = 0
        s.zl[#s.zl + 1] = zone
    end
    s.zones[zone] = s.zones[zone] + dt
    if s.zone ~= zone then
        s.zone = zone
        if #s.zl > 1 then Event(s, "zone", zone) end
    end
    if GetInstanceInfo then
        local _, instanceType = S.CallMulti(2, GetInstanceInfo)
        if type(instanceType) == "string" and instanceType ~= "none" and instanceType ~= "" then
            s.zi = s.zi or {}
            s.zi[zone] = instanceType
            if instanceType == "pvp" then s.bg = true end
        end
    end
end

-- Your own class, level and guild while grouped (once per pass): the export
-- gives your own line from the record, not from what you are at export time.
-- A hidden value leaves the last one read.
local function ReadSelf(s)
    if s.c ~= nil and s.c ~= ns.Store.Me() then return end
    local me = s.me or {}
    local _, classFile = S.CallMulti(2, UnitClass, "player")
    if type(classFile) == "string" and classFile ~= "" then me.cls = classFile end
    local level = S.Call(UnitLevel, "player")
    if Num(level) and level > 0 then me.lvl = level end
    if GetGuildInfo then
        local guild, rankName = S.CallMulti(2, GetGuildInfo, "player")
        if type(guild) == "string" and guild ~= "" then
            me.g, me.gr = guild, type(rankName) == "string" and rankName or nil
        elseif guild == nil and IsInGuild and S.Call(IsInGuild) == false then
            me.g, me.gr = nil, nil
        end
    end
    s.me = me
end

local function Step()
    local d = db()
    if not d then return end
    local clock = GetTime()
    local kind, size = ns.GroupState()
    local g = Store()
    local s = g.cur

    if not d.groupsLog then
        if s then Close(s, s.last) end
        return
    end

    if kind == "solo" then
        if not s then return end
        soloAt = soloAt or clock
        local graceOver = not loginAt or clock - loginAt >= LOGIN_GRACE
        if graceOver and clock - soloAt >= SOLO_CONFIRM then Close(s, s.last) end
        return
    end
    soloAt = nil

    local now = time()
    if s and not resumed then
        resumed = true
        if now - (s.last or s.start) > RESUME then
            Close(s, s.last)
            s = nil
        else
            for _, m in pairs(s.m) do m.here = nil end
        end
    end
    resumed = true
    if not s then s = Open(kind) end
    if kind == "raid" and s.kind ~= "raid" then
        s.kind, s.raidAt = "raid", now
        Event(s, "raid", nil)
    end
    if (size or 0) > (s.size or 0) then s.size = size end
    if S.Call(UnitIsGroupLeader, "player") == true then s.leader = ns.Guild.Me() end

    local dt = lastStep and math.min(clock - lastStep, GAP) or 0
    lastStep = clock
    if dt > 0 then ReadZone(s, dt) end
    s.last = now

    if not pass and clock - passAt >= STEP then
        passAt = clock
        pass = { units = Units(kind, size), i = 1, seen = {} }
        ReadSelf(s)
    end
    if pass then
        local reads = 0
        while pass.i <= #pass.units and reads < PASS_READS do
            local u = pass.units[pass.i]
            pass.i = pass.i + 1
            reads = reads + 1
            local key = ReadMember(s, u[1], u[2], now, clock)
            if key then pass.seen[key] = true end
        end
        if pass.i > #pass.units then
            FinishPass(s, pass.seen)
            pass = nil
        end
    end
end
Groups.Step = Step

-- The unit token of a member of the open session (for live reads), or nil.
function Groups.UnitOf(key)
    local l = live[key]
    if not l or not l.unit then return nil end
    if UnitKey(l.unit) ~= key then return nil end
    return l.unit
end

---------------------------------------------------------------------------
-- Chat and loot
---------------------------------------------------------------------------
local CHANNELS = {
    CHAT_MSG_PARTY = "p", CHAT_MSG_PARTY_LEADER = "P",
    CHAT_MSG_RAID = "r", CHAT_MSG_RAID_LEADER = "R", CHAT_MSG_RAID_WARNING = "w",
    CHAT_MSG_INSTANCE_CHAT = "i", CHAT_MSG_INSTANCE_CHAT_LEADER = "I",
    CHAT_MSG_BATTLEGROUND = "i", CHAT_MSG_BATTLEGROUND_LEADER = "I",
}
Groups.CHANNEL_NAMES = { p = "Party", P = "Party leader", r = "Raid", R = "Raid leader", w = "Raid warning",
    i = "Instance", I = "Instance leader" }

-- The open session, opened now when you are in a group (a line can come
-- before the first tick of a new group).
local function Ensure()
    local s = Groups.Current()
    if s or not db().groupsLog then return s end
    local kind = ns.GroupState()
    if kind == "solo" then return nil end
    resumed = true
    return Open(kind)
end

function Groups.NoteChat(event, text, sender)
    local ch = CHANNELS[event]
    if not ch or not db().groupsChat then return false end
    local s = Ensure()
    if not s then return false end
    text, sender = S.Value(text), S.Value(sender)
    local who = type(text) == "string" and ChatKey(sender)
    if not who then
        s.chatHidden = (s.chatHidden or 0) + 1
        return false
    end
    s.chat = s.chat or {}
    local dropped = Push(s.chat, Pack(time(), who, ch, text), MAX_CHAT)
    if dropped > 0 then s.chatDrop = (s.chatDrop or 0) + dropped end
    Changed()
    return true
end

-- The game's loot lines as patterns: "%s receives loot: %s." -> "^(.+) receives loot: (.+)%.$".
local function Pattern(format)
    if type(format) ~= "string" then return nil end
    local p = format:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
    p = p:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
    return "^" .. p .. "$"
end

local lootPatterns
local function LootPatterns()
    if not lootPatterns then
        lootPatterns = {}
        local function Add(format, self, multiple)
            local p = Pattern(format)
            if p then lootPatterns[#lootPatterns + 1] = { p, self, multiple } end
        end
        -- Longest first: "x%d" must match before the plain form takes it.
        Add(LOOT_ITEM_MULTIPLE or "%s receives loot: %sx%d.", false, true)
        Add(LOOT_ITEM_SELF_MULTIPLE or "You receive loot: %sx%d.", true, true)
        Add(LOOT_ITEM or "%s receives loot: %s.", false, false)
        Add(LOOT_ITEM_SELF or "You receive loot: %s.", true, false)
    end
    return lootPatterns
end

-- Item quality from the link's color (0 poor ... 5 legendary), nil when unknown.
local QUALITY_COLORS = { ff9d9d9d = 0, ffffffff = 1, ff1eff00 = 2, ff0070dd = 3, ffa335ee = 4, ffff8000 = 5 }
function Groups.LinkQuality(link)
    local hex = type(link) == "string" and link:match("|c(%x%x%x%x%x%x%x%x)")
    return hex and QUALITY_COLORS[hex:lower()] or nil
end

function Groups.NoteLoot(text)
    if not db().groupsLoot then return false end
    local s = Groups.Current()
    text = S.Value(text)
    if not s or type(text) ~= "string" then return false end
    for _, p in ipairs(LootPatterns()) do
        local a, b, c = text:match(p[1])
        if a then
            local who, link, count
            if p[2] then who, link, count = ns.Guild.Me(), a, p[3] and tonumber(b) or 1
            else who, link, count = ChatKey(a), b, p[3] and tonumber(c) or 1 end
            local q = Groups.LinkQuality(link)
            if q and q < (tonumber(db().groupsLootQuality) or 2) then return false end
            if not who or not link then return false end
            s.loot = s.loot or {}
            Push(s.loot, Pack(time(), who, link, count), MAX_LOOT)
            Changed()
            return true
        end
    end
    return false
end

---------------------------------------------------------------------------
-- Reading sessions
---------------------------------------------------------------------------
function Groups.ById(id)
    local d = Store()
    if d.cur and d.cur.id == id then return d.cur end
    for i = #d.list, 1, -1 do
        if d.list[i].id == id then return d.list[i] end
    end
end

-- Sessions of a kind ("party", "raid", nil = all), newest first, the open one first.
function Groups.Sessions(kind)
    local d = Store()
    local out = {}
    if d.cur and (not kind or d.cur.kind == kind) then out[1] = d.cur end
    for i = #d.list, 1, -1 do
        local s = d.list[i]
        if not kind or s.kind == kind then out[#out + 1] = s end
    end
    return out
end

function Groups.Duration(s) return math.max(0, (s.stop or s.last or time()) - s.start) end
function Groups.IsOpen(s) return s ~= nil and s == Groups.Current() end

local function Decode(s, field, name)
    local list = s[field]
    if not list or #list == 0 then return {} end
    local key = s.id .. ":" .. #list .. ":" .. tostring(list[#list])
    return ns.Data.Memo("groups:" .. name .. ":" .. s.id, key, function()
        local out = {}
        for i, raw in ipairs(list) do out[i] = Unpack(raw) end
        return out
    end, 300)
end

-- Members as tables, most time together first. Shared: callers never change them.
function Groups.Members(s)
    if not s then return {} end
    if not s.packed then
        local out = {}
        for key, m in pairs(s.m) do
            local copy = { key = key }
            for k, v in pairs(m) do copy[k] = v end
            out[#out + 1] = copy
        end
        table.sort(out, function(a, b)
            if (a.secs or 0) ~= (b.secs or 0) then return (a.secs or 0) > (b.secs or 0) end
            return a.key < b.key
        end)
        return out
    end
    return ns.Data.Memo("groups:members:" .. s.id, s.id .. ":" .. #s.m, function()
        local out = {}
        for _, raw in ipairs(s.m) do out[#out + 1] = UnpackMember(raw) end
        table.sort(out, function(a, b)
            if (a.secs or 0) ~= (b.secs or 0) then return (a.secs or 0) > (b.secs or 0) end
            return (a.key or "") < (b.key or "")
        end)
        return out
    end, 300)
end

function Groups.MemberCount(s)
    if not s then return 0 end
    if s.packed then return #s.m end
    local n = 0
    for _ in pairs(s.m) do n = n + 1 end
    return n
end

-- { t, who, channel, text } oldest first.
function Groups.Chat(s) return Decode(s, "chat", "chat") end
-- { t, who, link, count } oldest first.
function Groups.Loot(s) return Decode(s, "loot", "loot") end
-- { t, kind (join / back / left / died / raid / zone), who or zone } oldest first.
function Groups.Events(s) return Decode(s, "ev", "ev") end

-- What the session lists search: every member's name and every zone.
function Groups.SearchText(s)
    local names = s.names or NameList(s)
    return names .. " " .. table.concat(s.zl or {}, " ")
end

-- Zones by time spent, most first: { { zone, seconds, instance type } }.
function Groups.Zones(s)
    local out = {}
    for zone, secs in pairs(s.zones or {}) do out[#out + 1] = { zone, secs, s.zi and s.zi[zone] } end
    table.sort(out, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
    return out
end

-- Every session a player was in, newest first.
function Groups.With(key)
    local short = Groups.Short(key):lower()
    local out = {}
    for _, s in ipairs(Groups.Sessions()) do
        local hay = (s.names or NameList(s)):lower()
        if (" " .. hay .. " "):find(" " .. short .. " ", 1, true) then out[#out + 1] = s end
    end
    return out
end

function Groups.Delete(id)
    local d = Store()
    if d.cur and d.cur.id == id then
        d.cur = nil
        live, pass = {}, nil
        Changed()
        return true
    end
    for i = #d.list, 1, -1 do
        if d.list[i].id == id then
            table.remove(d.list, i)
            Changed()
            return true
        end
    end
    return false
end

-- Cleanup rule: closed sessions that ended before cutoff. A record not yet
-- submitted stays (only the byte cap, Groups.Trim, removes those).
function Groups.DropOld(cutoff, apply)
    local d = Store()
    local keep, n = {}, 0
    for _, s in ipairs(d.list) do
        if (s.stop or s.last or s.start) < cutoff and Groups.IsSubmitted(s) then n = n + 1 else keep[#keep + 1] = s end
    end
    if apply and n > 0 then d.list = keep end
    return n
end

ns.Cleanup.Add({ id = "groups", label = "Party and raid history", source = "groups",
    desc = "Groups you were in: members, where, chat and loot. The open group, and groups not yet exported, are never removed.",
    days = 365, min = 30, max = 1080, step = 30,
    run = function(cutoff, apply) return Groups.DropOld(cutoff, apply) end })

---------------------------------------------------------------------------
-- Mana calls: one group-chat line when you run out of mana and when you sit
-- down to eat or drink, so the group knows to wait (the master switch
-- groupsAnnounce is off until the player turns it on; each kind has its own).
-- Only your own mana and buffs are read; a hidden value says nothing, never
-- "out of mana".
--   Out of mana: one line per drop below the threshold, armed again once mana
--   is back REARM points above it. Already low at login or /reload: no line.
--   Out of mana where the game hides your current mana (WoW Forever: the
--   maximum and whether a spell can be paid for stay readable): one line when
--   your cheapest own mana spell can no longer be paid for (the
--   second return of C_Spell.IsSpellUsable; IsUsableSpell on older clients),
--   armed again once it has been castable for SPELL_REARM seconds. The line
--   has no percent and the threshold does not apply. The cheapest spell is
--   picked from your known spells by mana cost, again after SPELLS_CHANGED. A
--   cost or a "not enough mana" the game hides, or no mana spell known: nothing.
--   Eating / drinking: one line per rest. Back-to-back waters (a new drink
--   within REST_GAP of the last one ending) are the same rest.
-- No line that cannot be read goes out (a hidden value never reaches chat).
-- Sent through ns.Outbox.Group. A line the game refuses is not retried for
-- FAIL_WAIT; after FAIL_MAX refusals that kind is paused until /reload, with
-- one chat notice, so a client that never takes them is not asked again and
-- again.
---------------------------------------------------------------------------
local REARM = 20               -- percentage points above the threshold before the next OOM line
local CALL_GAP = 15            -- seconds between two lines of the same kind
local REST_GAP = 20            -- a new drink / meal this soon after the last one ended is the same rest
local FAIL_WAIT, FAIL_MAX = 60, 3
local MANA = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0
local FOOD_SPELL, DRINK_SPELL = 433, 430   -- the "Food" and "Drink" buffs, read for their names in your language
local SPELL_REARM = 5          -- seconds castable again before the next hidden-mana OOM line
local USABLE_GAP = 0.25        -- the spell's "not enough mana" is read at most this often
local PICK_GAP = 1             -- the spellbook is read again at most this often after SPELLS_CHANGED
local OOM_HIDDEN_TEXT = "{rt8} OOM {rt8} I'm OUT OF MANA - give me a moment to drink before the next pull!"
local calls = { armed = true, primed = false, at = {}, eating = false, drinking = false,
    fails = {}, failAt = {}, paused = {}, spellArmed = true, spellPrimed = false }
Groups.calls = calls

local function SpellName(id, fallback)
    local name
    if C_Spell and C_Spell.GetSpellName then name = S.Call(C_Spell.GetSpellName, id) end
    if type(name) ~= "string" and GetSpellInfo then name = S.CallMulti(1, GetSpellInfo, id) end
    return type(name) == "string" and name ~= "" and name or fallback
end

-- The channel a line goes to, or nil when it should not go.
function Groups.CallChannel()
    local d = db()
    if not d then return nil end
    local inGroup = IsInGroup and S.Call(IsInGroup)
    if inGroup ~= true then return nil end
    if d.groupsAnnounceInstance then
        if not IsInInstance then return nil end
        local inInstance, kind = S.CallMulti(2, IsInInstance)
        if inInstance ~= true or (kind ~= "party" and kind ~= "raid") then return nil end
    end
    -- A raid (battleground or instance raid included) speaks only with raid chat on.
    local raid = IsInRaid and S.Call(IsInRaid)
    if raid == true and not d.groupsAnnounceRaid then return nil end
    local home = S.Call(IsInGroup, LE_PARTY_CATEGORY_HOME or 1)
    local inst = LE_PARTY_CATEGORY_INSTANCE and S.Call(IsInGroup, LE_PARTY_CATEGORY_INSTANCE)
    if home ~= true and inst == true then return "INSTANCE_CHAT" end
    if raid == true then return "RAID" end
    return "PARTY"
end

local KIND_LABEL = { oom = "out of mana", food = "eating / drinking" }

local function Say(kind, text)
    -- A hidden value never goes to chat, whatever built the line.
    if type(text) ~= "string" or not S.IsReadable(text) then return false end
    local now = GetTime()
    if calls.paused[kind] then return false end
    if calls.at[kind] and now - calls.at[kind] < CALL_GAP then return false end
    if calls.failAt[kind] and now - calls.failAt[kind] < FAIL_WAIT then return false end
    local channel = Groups.CallChannel()
    if not channel then return false end
    -- The client's own chat lockdown (newer engine): wait, it is not a refusal.
    if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and S.Call(C_ChatInfo.InChatMessagingLockdown) == true then
        return false
    end
    local ok, why = ns.Outbox.Group(text, channel)
    if ok then
        calls.at[kind], calls.fails[kind], calls.failAt[kind] = now, 0, nil
    elseif why == "failed" then
        calls.fails[kind] = (calls.fails[kind] or 0) + 1
        calls.failAt[kind] = now
        if calls.fails[kind] >= FAIL_MAX then
            calls.paused[kind] = true
            ns.Print("the game did not take the " .. KIND_LABEL[kind] .. " line in group chat; that announcement is "
                .. "paused until /reload.")
        end
    end
    return ok
end
Groups.SayLine = Say     -- for the scenarios: the guard every line passes

-- Your mana as a whole percentage; or nil, true when the game hides it (a mana
-- bar is there, its value is not given); or nil (no mana bar, dead, not known).
local function ReadMana()
    local max = S.Call(UnitPowerMax, "player", MANA)
    if type(max) ~= "number" or max <= 0 then return nil end
    local cur, secret = S.Call(UnitPower, "player", MANA)
    local dead = S.Call(UnitIsDeadOrGhost, "player")
    if dead ~= false then return nil end
    if type(cur) ~= "number" then return nil, secret == true end
    return math.floor(cur / max * 100 + 0.5)
end

-- Your mana as a whole percentage, or nil (no mana bar, dead, hidden).
function Groups.ManaPct() return (ReadMana()) end

local function ReadNum(v)
    v = S.Value(v)
    return type(v) == "number" and v or nil
end

-- One spell's mana cost: a number, false (no mana cost), or nil (hidden or
-- not readable).
local function ManaCost(id)
    local fn = (C_Spell and C_Spell.GetSpellPowerCost) or GetSpellPowerCost
    if type(fn) ~= "function" then return nil end
    local costs, secret = S.Call(fn, id)
    if secret then return nil end
    if type(costs) ~= "table" then return false end
    for _, c in ipairs(costs) do
        if not S.IsReadable(c) or type(c) ~= "table" then return nil end
        local kind, cost = c.type, c.cost
        if S.IsSecret(kind) or S.IsSecret(cost) then return nil end
        if kind == MANA then
            if type(cost) == "number" and cost > 0 then return cost end
            return false
        end
    end
    return false
end

-- Which known spells may be the cheapest: any active spell with a mana cost.
-- (A narrower pick goes here, and only with calls proven in the real client.)
local function Counts(id, index, bank)
    return true
end

-- Every spell you know (the spellbook's own lines and slots), visit(id, index,
-- bank). Only with the client's own names for the spellbook (its bank and item
-- type constants, or the older BOOKTYPE_SPELL): false when they are missing,
-- and then which spells you know is not known.
local function EachKnownSpell(visit)
    local book = C_SpellBook
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
    local SPELL = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
    if book and book.GetNumSpellBookSkillLines and book.GetSpellBookSkillLineInfo and book.GetSpellBookItemInfo
        and bank ~= nil and SPELL ~= nil then
        for line = 1, ReadNum(S.Call(book.GetNumSpellBookSkillLines)) or 0 do
            local info = S.Call(book.GetSpellBookSkillLineInfo, line)
            local offset = type(info) == "table" and ReadNum(info.itemIndexOffset) or 0
            local count = type(info) == "table" and ReadNum(info.numSpellBookItems) or 0
            for index = offset + 1, offset + count do
                local item = S.Call(book.GetSpellBookItemInfo, index, bank)
                if type(item) == "table" and S.Value(item.itemType) == SPELL and S.Value(item.isPassive) ~= true
                    and S.Value(item.isOffSpec) ~= true then
                    local id = ReadNum(item.spellID)
                    if id then visit(id) end
                end
            end
        end
        return true
    end
    bank = BOOKTYPE_SPELL
    if type(GetNumSpellTabs) ~= "function" or type(GetSpellTabInfo) ~= "function"
        or type(GetSpellBookItemInfo) ~= "function" or bank == nil then return false end
    for tab = 1, ReadNum(S.Call(GetNumSpellTabs)) or 0 do
        local _, _, offset, count = S.CallMulti(4, GetSpellTabInfo, tab)
        offset, count = ReadNum(offset) or 0, ReadNum(count) or 0
        for index = offset + 1, offset + count do
            local kind, id = S.CallMulti(2, GetSpellBookItemInfo, index, bank)
            if kind == "SPELL" and ReadNum(id) then visit(id, index, bank) end
        end
    end
    return true
end

-- The cheapest known spell paid in mana: its id, or false (none known, or a
-- cost or the spellbook not readable: then which is cheapest is not known;
-- cheap.why says which: "none" or "hidden").
local pick = { best = nil, cost = nil, hidden = false }
local function Visit(id, index, bank)
    if pick.hidden then return end
    local cost = ManaCost(id)
    if cost == nil then pick.hidden = true return end
    if cost and (not pick.cost or cost < pick.cost) and Counts(id, index, bank) then
        pick.best, pick.cost = id, cost
    end
end

local cheap = { dirty = true, at = nil, id = nil, why = nil }
function Groups.OomSpell()
    local now = GetTime()
    if cheap.dirty and not (cheap.at and now - cheap.at < PICK_GAP) then
        cheap.dirty, cheap.at = false, now
        pick.best, pick.cost, pick.hidden = nil, nil, false
        if not EachKnownSpell(Visit) then pick.hidden = true end
        cheap.id = (not pick.hidden and pick.best) or false
        cheap.why = (pick.hidden and "hidden") or (not pick.best and "none") or nil
    end
    return cheap.id
end

-- SPELLS_CHANGED: pick the cheapest spell again when next needed.
function Groups.SpellsChanged() cheap.dirty = true end

-- Whether a spell cannot be paid for: true, false, or nil (not known).
local function NoMana(id)
    local fn = (C_Spell and C_Spell.IsSpellUsable) or IsUsableSpell
    if type(fn) ~= "function" then return nil end
    local ok, usable, noMana = pcall(fn, id)
    if not ok or S.IsSecret(usable) or S.IsSecret(noMana) then return nil end
    if noMana == true or noMana == 1 then return true end
    if noMana == false then return false end
    if usable == true or usable == 1 then return false end
    return nil
end

-- For Settings: "shown" (your mana can be read), "spell" (hidden; the
-- cheapest-spell signal works), "nospell" (hidden, and no spell that costs
-- mana is known), "hidden" (hidden, and the signal is not known either:
-- nothing is said), or nil (no mana bar, or not known now).
function Groups.OomState()
    local pct, hidden = ReadMana()
    if pct then return "shown" end
    if not hidden then return nil end
    if UnitPowerType and S.Call(UnitPowerType, "player") ~= MANA then return nil end
    local id = Groups.OomSpell()
    if id and NoMana(id) ~= nil then return "spell" end
    if not id and cheap.why == "none" then return "nospell" end
    return "hidden"
end
Groups.HIDDEN_WHY = "the game hides your mana here"
Groups.NO_SPELL_WHY = "you know no spell that costs mana"

-- Hidden mana: one line when your cheapest spell can no longer be paid for.
local function CheckSpellMana()
    -- A form's bar (rage, energy): what the spells say is not about mana.
    if UnitPowerType and S.Call(UnitPowerType, "player") ~= MANA then return end
    local now = GetTime()
    if calls.usableAt and now - calls.usableAt < USABLE_GAP then calls.pending = true return end
    local id = Groups.OomSpell()
    if not id then return end
    calls.usableAt, calls.pending = now, false
    local noMana = NoMana(id)
    if noMana == nil then return end                 -- not known: say nothing, change nothing
    if not calls.spellPrimed then
        -- The first reading after login / reload: already out says nothing.
        calls.spellPrimed = true
        if noMana then calls.spellArmed, calls.usableSince = false, nil return end
    end
    if not noMana then
        if not calls.spellArmed and not calls.usableSince then calls.usableSince = now end
        return
    end
    if not calls.spellArmed and calls.usableSince and now - calls.usableSince >= SPELL_REARM then
        calls.spellArmed = true
    end
    calls.usableSince = nil
    if calls.spellArmed and Say("oom", OOM_HIDDEN_TEXT) then
        calls.spellArmed, calls.armed = false, false   -- one line per drop, whichever way mana is read
    end
end

local function HealthPct()
    local max, cur = S.Call(UnitHealthMax, "player"), S.Call(UnitHealth, "player")
    if type(max) ~= "number" or max <= 0 or type(cur) ~= "number" then return nil end
    return math.floor(cur / max * 100 + 0.5)
end

function Groups.CheckMana()
    local d = db()
    if not (d and d.groupsAnnounce and d.groupsAnnounceOom) then
        -- Off: turning it on again reads like a login (already out says nothing).
        calls.pending, calls.spellPrimed = false, false
        return
    end
    local pct, hidden = ReadMana()
    if not pct then
        if hidden then CheckSpellMana() end
        return
    end
    local limit = tonumber(d.groupsAnnounceOomPct) or 10
    if not calls.primed then
        -- The first reading after login / reload: already low says nothing.
        calls.primed = true
        if pct <= limit then calls.armed = false return end
    end
    if pct >= limit + REARM then calls.armed = true return end
    if pct > limit or not calls.armed then return end
    if Say("oom", "{rt8} OOM {rt8} I'm OUT OF MANA (" .. pct .. "%) - give me a moment to drink before the next pull!") then
        calls.armed, calls.spellArmed, calls.usableSince = false, false, nil   -- the hidden path too
    end
end

-- One pass over your buffs: seconds left on food and on drink (false = none,
-- nil = not known because some buffs are hidden).
local auraBuf = {}
local function RestBuffs()
    local foodName, drinkName = SpellName(FOOD_SPELL, "Food"), SpellName(DRINK_SPELL, "Drink")
    local food, drink = false, false
    local n, hidden = ns.ReadAuras("player", "HELPFUL", 40, auraBuf)
    for i = 1, n do
        local a = auraBuf[i]
        local left = (type(a.expires) == "number" and a.expires > 0) and math.max(0, a.expires - GetTime()) or 0
        if a.name == foodName and food == false then food = left end
        if (a.name == drinkName or a.name == "Refreshment") and drink == false then drink = left end
    end
    if hidden > 0 then
        if food == false then food = nil end
        if drink == false then drink = nil end
    end
    return food, drink
end

function Groups.CheckFood()
    local d = db()
    if not (d and d.groupsAnnounce and (d.groupsAnnounceDrink or d.groupsAnnounceEat)) then
        calls.eating, calls.drinking = false, false
        return
    end
    -- Nobody sits down to eat in a fight; UNIT_AURA fires constantly there.
    if InCombatLockdown and InCombatLockdown() then return end
    local food, drink = RestBuffs()
    if food == nil or drink == nil then return end      -- hidden: say nothing, change nothing
    local now = GetTime()
    local nowEat, nowDrink = food ~= false, drink ~= false
    local resting = nowEat or nowDrink
    local wasResting = calls.eating or calls.drinking
    if wasResting and not resting then calls.restEnd = now end
    local fresh = not wasResting and resting and not (calls.restEnd and now - calls.restEnd < REST_GAP)
    local newEat = fresh and nowEat and d.groupsAnnounceEat
    local newDrink = fresh and nowDrink and d.groupsAnnounceDrink
    calls.eating, calls.drinking = nowEat, nowDrink
    if not (newEat or newDrink) then return end
    local wait = math.floor(math.max(newEat and food or 0, newDrink and drink or 0) + 0.5)
    local mana, hp = Groups.ManaPct(), HealthPct()
    local what, mark
    if newEat and newDrink then
        what, mark = "EATING + DRINKING", "{rt6}"
    elseif newDrink then
        what, mark = "DRINKING", "{rt6}"
    else
        what, mark = "EATING", "{rt4}"
    end
    local parts = {}
    -- Only a percent that can be read goes in the line (none where mana is hidden).
    if newDrink and type(mana) == "number" and S.IsReadable(mana) then parts[#parts + 1] = "mana " .. mana .. "%" end
    if newEat and type(hp) == "number" and S.IsReadable(hp) then parts[#parts + 1] = "health " .. hp .. "%" end
    local text = mark .. " " .. what .. " " .. mark .. " "
        .. (#parts > 0 and (table.concat(parts, ", ") .. " - ") or "")
        .. (wait > 0 and ("wait ~" .. wait .. "s before pulling!") or "wait for me before pulling!")
    Say("food", text)
end

---------------------------------------------------------------------------
-- Module
---------------------------------------------------------------------------
local function OnEvent(event, ...)
    if event == "UNIT_POWER_UPDATE" or event == "UNIT_POWER_FREQUENT" then
        if (...) == "player" then Groups.CheckMana() end
    elseif event == "SPELL_UPDATE_USABLE" then
        Groups.CheckMana()              -- returns at once while off
    elseif event == "SPELLS_CHANGED" then
        Groups.SpellsChanged()
    elseif event == "UNIT_AURA" then
        if (...) == "player" then Groups.CheckFood() end
    elseif CHANNELS[event] then
        local text, sender = ...
        Groups.NoteChat(event, text, sender)
    elseif event == "CHAT_MSG_LOOT" then
        Groups.NoteLoot((...))
    elseif event == "GROUP_ROSTER_UPDATE" or event == "RAID_ROSTER_UPDATE" or event == "PARTY_MEMBERS_CHANGED" then
        passAt = -math.huge     -- read the new roster on the next tick
    end
end

local events = { "CHAT_MSG_LOOT", "GROUP_ROSTER_UPDATE", "RAID_ROSTER_UPDATE", "PARTY_MEMBERS_CHANGED",
    "UNIT_POWER_UPDATE", "UNIT_AURA", "SPELL_UPDATE_USABLE", "SPELLS_CHANGED" }
for event in pairs(CHANNELS) do events[#events + 1] = event end
table.sort(events)

local function OnOff(v) return v and "on" or "off" end

local function AnnounceStatus()
    local d = db()
    return "announce to group chat: " .. OnOff(d.groupsAnnounce) .. " (out of mana " .. OnOff(d.groupsAnnounceOom)
        .. " below " .. (tonumber(d.groupsAnnounceOomPct) or 10) .. "%, drinking " .. OnOff(d.groupsAnnounceDrink)
        .. ", eating " .. OnOff(d.groupsAnnounceEat) .. (d.groupsAnnounceInstance and ", dungeons and raids only" or "")
        .. (d.groupsAnnounceRaid and ", raid chat in raids" or "") .. ")"
end

-- announce [on|off] | oom on|off|<percent> | drink on|off | eat on|off
local function SlashAnnounce(rest)
    local d = db()
    local a, b = (rest or ""):lower():match("^(%S*)%s*(%S*)")
    local keys = { oom = "groupsAnnounceOom", drink = "groupsAnnounceDrink", eat = "groupsAnnounceEat" }
    if a == "on" or a == "off" then
        d.groupsAnnounce = a == "on"
    elseif keys[a] and (b == "on" or b == "off") then
        d[keys[a]] = b == "on"
        if b == "on" then d.groupsAnnounce = true end
    elseif a == "oom" and tonumber(b) then
        d.groupsAnnounceOomPct = math.max(5, math.min(30, math.floor(tonumber(b))))
    elseif a == "" then
        if ns.Options and ns.Options.OpenSection then ns.Options.OpenSection("groups") end
    else
        ns.Print("try " .. ns.Cmd.Text("groups", "announce on|off") .. ", " .. ns.Cmd.Text("groups", "announce oom 15")
            .. " or " .. ns.Cmd.Text("groups", "announce drink off"))
        return
    end
    ns.Print(AnnounceStatus())
    if ns.GroupsUI and ns.GroupsUI.Refresh then ns.GroupsUI.Refresh() end
end
Groups.AnnounceStatus = AnnounceStatus

local function Slash(command, rest)
    if command ~= "groups" then return false end
    local word, more = (rest or ""):match("^(%S*)%s*(.-)$")
    if word and word:lower() == "announce" then SlashAnnounce(more) return true end
    if word and (word:lower() == "event" or word:lower() == "names") then
        local s = Groups.Current()
        if not s then
            ns.Print("you are not in a group. Open one in History and use its Event button.")
            return true
        end
        if word:lower() == "event" then
            local on = (more or ""):lower()
            Groups.SetEvent(s, on == "" and not Groups.IsEvent(s) or on == "on")
            ns.Print("this group is " .. (Groups.IsEvent(s) and "an event party: "
                .. ns.Cmd.Text("groups", "names") .. " copies its names." or "not an event party."))
        elseif not Groups.IsEvent(s) then
            ns.Print("this group is not an event party: " .. ns.Cmd.Text("groups", "event on") .. " first.")
        elseif not Groups.CopyEventNames(s, (more or ""):match("^(%d+)")) then
            ns.Print("nobody in this group could be named yet.")
        end
        if ns.GroupsUI and ns.GroupsUI.Refresh then ns.GroupsUI.Refresh() end
        return true
    end
    local arg = (rest or ""):lower():match("^(%S*)")
    local views = { now = "now", history = "history", parties = "party", party = "party", raids = "raid", raid = "raid" }
    if ns.GroupsUI then ns.GroupsUI.Show(views[arg]) end
    return true
end

ns.RegisterModule("Groups", {
    defaults = { groupsLog = true, groupsChat = true, groupsLoot = true, groupsLootQuality = 2,
        groupsAnnounce = false, groupsAnnounceOom = true, groupsAnnounceOomPct = 10, groupsAnnounceDrink = true,
        groupsAnnounceEat = false, groupsAnnounceRaid = false, groupsAnnounceInstance = true },
    init = function()
        ns.Data.Source("groups")
        ns.Data.Source("groups.live")
        loginAt = GetTime()
    end,
    tick = function()
        -- A hidden-mana read skipped by its 0.25 s gap is done on the next tick.
        if calls.pending then Groups.CheckMana() end
        Step()
    end,
    events = events,
    onEvent = OnEvent,
    slash = Slash,
})
