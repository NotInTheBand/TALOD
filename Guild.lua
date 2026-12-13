-- TALOD - Guild: recruiting and guild management.
--
-- Recruiting: players of your faction near you (nameplates, target,
-- mouseover) and from /who searches who have no guild go on a list. One
-- click on a row sends your whisper and one guild invite to that one player
-- (like the crafting and fishing buttons): nothing is
-- queued, nothing is sent from a timer or an event, and /who runs one search
-- per click.
--
-- A unit's guild can read nil for a moment after it shows up (the data
-- arrives later), so "no guild" needs two nil reads CONFIRM_SECONDS apart; a
-- secret guild is unknown and never listed. A /who result is the server's
-- answer and counts at once.
--
-- Management: the roster is read on GUILD_ROSTER_UPDATE (requested only at
-- login, when the window opens and on its Refresh button). Joins, leaves and
-- rank changes come from the difference between reads: the system messages
-- that name who did it may be secret on Forever, so they only add "by".
-- A member missing from one read is not "left" until a later read at least
-- LEAVE_CONFIRM seconds after still misses them.
--
-- Data per guild: TALODDB.guild.guilds["Guild-Realm"] = { members, log,
-- recruits, rules, ranks, baseline, lastRead }. Messages are account-wide in
-- TALODDB.guildMessages (no default table: a deep default merge would put
-- back a message you deleted).

local ADDON_NAME, ns = ...
local S = ns.Secret

local Guild = {}
ns.Guild = Guild

local SCAN_INTERVAL = 1        -- seconds between plate scans for recruits
local CONFIRM_SECONDS = 3      -- two nil guild reads this far apart = no guild
local CANDIDATE_TTL = 1800     -- an unseen candidate leaves the list after this
local LIVE_SECONDS = 10        -- seen this recently = "here"
local ROSTER_READ_GAP = 2      -- read the roster at most this often (GetTime)
local LEAVE_CONFIRM = 60       -- missing from the roster this long (and a later read) = left
local HINT_SECONDS = 300       -- a system message names "by" for a change noticed this soon after
local INVITE_GUARD = 60        -- a second click on the same player within this sends nothing
local INVITE_DELAY = 10        -- delayed invite: seconds from the opener going out until the recruit is back to click
local ACK_WAIT = 60            -- no "You have invited X" this long after the invite = unconfirmed (= INVITE_GUARD: clickable again)
local QUICK_ANSWER = 120       -- in a guild / invited elsewhere / offline come right after the send
local DECLINE_ANSWER = 900     -- a decline comes when they click, or when the game's invite window times out
local UNMATCHED_SECONDS = 10   -- system lines this soon after a send are kept for /talod guild check
local MAX_UNMATCHED = 10
local ANSWERS = { declined = true, guilded = true, pending = true, notfound = true }  -- the game's answers to an invite
local WHO_WAIT = 15            -- /who results later than this are not ours
local MAX_LOG = 2000
local MAX_WHISPER = 255


-- Classic Era sends the invite with the message; on Forever the message asks
-- and the invite follows the answer (you type it), so it must not say one came.
Guild.ERA_MESSAGES = {
    "Hi {name}! <{guild}> is recruiting: friendly people, help with quests and dungeons, all levels welcome. "
        .. "I just sent you an invite. Questions? Whisper me!",
    "Hey {name}, looking for a guild? <{guild}> would be glad to have you. Invite sent, accept if you like. No pressure!",
}
Guild.DEFAULT_MESSAGES = ns.IS_FOREVER == true and {
    "Hi {name}! <{guild}> is recruiting: friendly people, help with quests and dungeons, all levels welcome. "
        .. "Want an invite? Just reply and I'll send one!",
} or Guild.ERA_MESSAGES

local candidates = {}          -- [full name] = { name, full, classFile, level, race, zone, src, first, last, nilSince, nilReads, confirmed }
local hints = {}               -- [full name] = { kind, by, rank, t } from system messages
local lastScan, lastRosterRead, rosterDirty = -math.huge, -math.huge, false
local whoPending, whoStatus = nil, nil
local lastSend = -math.huge    -- GetTime of the last opener or invite that went out
local unmatched = {}           -- system lines right after a send that matched nothing (session only)

local function db() return ns.DB() end

-- Forever refuses every guild invite an addon sends (Outbox.GuildInvite says
-- "typed"): there a click whispers the player, and the invite is the /ginvite
-- you type once they answer. Classic Era keeps the one-click invite.
Guild.WhisperFirst = ns.IS_FOREVER == true

---------------------------------------------------------------------------
-- API lookups (C_GuildInfo on the newer engine, globals on Classic Era)
---------------------------------------------------------------------------
local function Fn(tbl, name, global)
    if type(tbl) == "table" and type(tbl[name]) == "function" then return tbl[name] end
    if global and type(_G[global]) == "function" then return _G[global] end
end

local function GI() return C_GuildInfo end

local PERMS = {
    invite = "CanGuildInvite", promote = "CanGuildPromote", demote = "CanGuildDemote", remove = "CanGuildRemove",
    -- The end-of-day export sends officer notes only when the game lets this character read them.
    officerNotes = "CanViewOfficerNote",
}

-- True only when the game says yes; unknown is no.
function Guild.Can(what)
    local name = PERMS[what]
    local fn = name and Fn(GI(), name, name)
    return fn ~= nil and S.Call(fn) == true
end

-- Guild master or officer by the game's own permissions: rank 0, the game's
-- officer flag (officer chat), or a right only officers usually get (officer
-- notes, promote, remove). Unknown is no. The officer ranks a guild master
-- picks for sharing (GuildSync) do not count here.
local OFFICER_RIGHTS = { "CanViewOfficerNote", "CanEditOfficerNote", "CanGuildPromote", "CanGuildRemove" }
function Guild.IsOfficer()
    if not (IsInGuild and S.Call(IsInGuild) == true) then return false end
    local _, _, rank = S.CallMulti(3, GetGuildInfo, "player")
    if rank == 0 then return true end
    local leader = Fn(nil, nil, "IsGuildLeader")
    if leader and S.Call(leader) == true then return true end
    local flag = Fn(GI(), "IsGuildOfficer")
    if flag and S.Call(flag) == true then return true end
    for _, name in ipairs(OFFICER_RIGHTS) do
        local fn = Fn(GI(), name, name)
        if fn and S.Call(fn) == true then return true end
    end
    return false
end

-- Names. Classic: "Name-Realm", the realm normalized (no spaces or hyphens).
-- WoW Forever: a first name and a surname ("Lyrah Shadeleaf"). The server
-- writes "Lyrah Shadeleaf-ClassicBetaPvP2" (roster, /who, system and addon
-- messages), but the unit functions hand the surname back where the realm
-- goes (UnitName gives "Lyrah", "Shadeleaf"), and whispers and invites only
-- find "Lyrah Shadeleaf", without the realm.
-- Every name is kept the server's way, so one player is one key.
local knownRealms = {}         -- realms seen in names the server wrote
local splitNames               -- true: this client hands surnames back as realms (Forever)
-- Forever's beta PvP realms are one realm group: names are one across it.
local REALM_GROUP = { ClassicBetaPvP = true, ClassicBetaPvP2 = true }

local function NormRealm(r) return (tostring(r):gsub("[%s%-]", "")) end

-- A roster read keeps your realm, and a "no" from Guild.SplitNames, for its
-- own length (owner: the read's coroutine, or the memo itself for a direct
-- call): each member's name asked the game for them again, several times.
-- (A field, not a local: this file has no local left.)
Guild.readMemo = {}
-- Members whose last online was read in this session (not saved): the first
-- read of a session asks every offline member, since the saved time may be
-- from before they played while you were away; later reads ask only on change.
Guild.rosterAsked = {}
function Guild.readMemo.On()
    local memo = Guild.readMemo
    return memo.owner ~= nil and memo.owner == (coroutine.running() or memo)
end

-- Your realm, "" while the game gives none (nil, empty or hidden): no name
-- is ever built with a bare "-" then. A read that comes back empty after the
-- realm was known (Guild.realmSeen: noted by Guild.Data and Guild.RealmWait,
-- off this hot path) gives the realm known; before that, the one Store.Realm
-- finds on record for this server.
local function MyRealm()
    local memo = Guild.readMemo
    local on = memo.owner ~= nil and memo.On()
    if on and memo.realm then return memo.realm end
    local r = (GetNormalizedRealmName and S.Call(GetNormalizedRealmName)) or (GetRealmName and S.Call(GetRealmName)) or ""
    if r == "" then
        r = GetRealmName and S.Call(GetRealmName) or ""
        -- Still none: the realm Store.Realm finds from the records (this
        -- server's characters), so a session the game gives no realm at all
        -- still names people right.
        local known = r == "" and not Guild.realmSeen and ns.Store and ns.Store.Realm and ns.Store.Realm()
        r = r ~= "" and NormRealm(r) or Guild.realmSeen or (known and NormRealm(known)) or ""
        if on and r ~= "" then memo.realm = r end
        return r
    end
    r = NormRealm(r)
    if on and r ~= "" then memo.realm = r end
    return r
end
Guild.MyRealm = MyRealm

local function IsRealm(r)
    if type(r) ~= "string" or r == "" then return false end
    if r == MyRealm() or knownRealms[r] then return true end
    return REALM_GROUP[MyRealm()] == true and REALM_GROUP[r] == true
end
Guild.IsRealm = IsRealm

-- Store migration (guild store v6), Forever only: the game refuses invites
-- from addons, so a recruit whose invite was only "sent" (or still owed after
-- its opener) was asked, not invited. Their opener stays; an invite counted
-- but never confirmed within 7 days is taken back. Joined, declined and
-- confirmed recruits are left alone.
function Guild.AskedFromSent(root)
    if not ns.IS_FOREVER or type(root) ~= "table" or type(root.guilds) ~= "table" then return end
    local cutoff = time() - 7 * 86400
    for _, g in pairs(root.guilds) do
        for _, r in pairs(type(g) == "table" and type(g.recruits) == "table" and g.recruits or {}) do
            if type(r) == "table" then
                if r.status == "inviting" or (r.status == "uninvited" and r.whisper) then
                    r.status = "asked"
                elseif r.status == "invited" and r.ack == false and type(r.invited) == "number" and r.invited >= cutoff then
                    r.status = "asked"
                    r.invites = math.max(0, (r.invites or 1) - 1)
                    r.ack = nil
                end
            end
        end
    end
end

-- Name and realm of "Name-Realm" (realm nil when there is none).
function Guild.Split(full)
    if type(full) ~= "string" then return nil end
    local name, realm = full:match("^(.+)%-([^%-%s]+)$")
    if name then return name, realm end
    return full, nil
end

-- A name the server wrote, split into name and realm. Forever's server names
-- are "First Surname-Realm": the first hyphen after the space starts the
-- realm, which may hold a hyphen itself ("Azjol-Nerub"). Any other name
-- splits as Guild.Split does.
function Guild.SplitServer(full)
    local name, realm = full:match("^([^%-]+)%-(.+)$")
    if name and name:find(" ", 1, true) then return name, realm end
    return Guild.Split(full)
end

-- A name the server wrote: remember its realm; a space marks Forever's names.
local function NoteServerName(full)
    local name, realm = Guild.SplitServer(full)
    local spaced = type(name) == "string" and name:find(" ", 1, true) ~= nil
    if spaced then splitNames = true end
    -- On Forever "First-Surname" also reaches us: only "First Surname-Realm" names a realm.
    if realm and (spaced or not Guild.SplitNames()) then knownRealms[realm] = true end
end

-- True on a client whose unit functions split "First Surname" (Forever).
function Guild.SplitNames()
    local memo = Guild.readMemo
    local on = splitNames == nil and memo.owner ~= nil and memo.On()
    if on and memo.split == false then return false end
    if splitNames == nil then
        local name, second = S.CallMulti(2, UnitFullName or UnitName, "player")
        if type(name) == "string" and type(second) == "string" and second ~= "" and not IsRealm(NormRealm(second)) then
            splitNames = true
        end
    end
    if on and splitNames == nil then memo.split = false end
    return splitNames == true
end

-- "First-Surname[-Realm]" from the game's unit functions or chat, the
-- server's way ("First Surname[-Realm]"). Unchanged on Classic.
function Guild.Normal(name)
    if type(name) ~= "string" or name == "" or not Guild.SplitNames() then return name end
    local first, rest = name:match("^([^%-]+)%-(.+)$")
    if not first or first:find(" ", 1, true) then return name end
    local surname, realm = rest:match("^([^%-]+)%-(.+)$")
    if surname and IsRealm(realm) then return first .. " " .. surname .. "-" .. realm end
    if IsRealm(rest) then return name end
    return first .. " " .. rest
end

-- name .. "-" .. your realm; the name alone while the game gives no realm
-- (never "Name-"). A bare "-" at the end of name is dropped.
function Guild.WithRealm(name)
    if name:byte(-1) == 45 then
        name = (name:gsub("%-+$", ""))
        if name == "" then return name end
    end
    local r = MyRealm()
    if r == "" then return name end
    return name .. "-" .. r
end

-- A name kept by 0.35.1 or written while the game gave no realm, the way it
-- is kept now: a bare "-" at the end dropped, and your realm added to a name
-- without one once the game gives it ("Shiney Zapdos-" ->
-- "Shiney Zapdos-Realm"). A name with a realm is left as it is. nil for "".
function Guild.Canon(full)
    if type(full) ~= "string" then return nil end
    local base = (full:gsub("%-+$", ""))
    if base == "" then return nil end
    local _, realm = Guild.Split(base)
    if realm then return base end
    return Guild.WithRealm(base)
end

-- "Name-Realm" from a name and an optional realm (a typed name, a system
-- message, or UnitName's two values).
function Guild.FullName(name, realm)
    if type(name) ~= "string" or name == "" then return nil end
    if type(realm) == "string" and realm ~= "" then
        local r = NormRealm(realm)
        -- Forever: the second value is the surname.
        if Guild.SplitNames() and not IsRealm(r) then
            local me = MyRealm()
            if me == "" then return name .. " " .. realm end
            return name .. " " .. realm .. "-" .. me
        end
        knownRealms[r] = true
        return name .. "-" .. r
    end
    name = Guild.Normal(name)
    local _, suffix = Guild.Split(name)
    if suffix and IsRealm(suffix) then return name end
    local me = MyRealm()
    if me == "" then return name end
    return name .. "-" .. me
end
local FullName = Guild.FullName

-- A name the server wrote, with its realm when not yours (the roster, /who,
-- whisper and addon senders).
function Guild.FromFull(full)
    if type(full) ~= "string" or full == "" then return nil end
    NoteServerName(full)
    full = Guild.Normal(full)
    local _, realm = Guild.SplitServer(full)
    if not realm or not IsRealm(realm) and not knownRealms[realm] then
        local me = MyRealm()
        if me == "" then return full end
        return full .. "-" .. me
    end
    return full
end
local FromFull = Guild.FromFull

-- Your own name, the server's way ("Aalina Windsong-ClassicBetaPvP2").
function Guild.Me()
    return FullName(S.CallMulti(2, UnitFullName or UnitName, "player"))
end

-- The name without the realm ("Mira Stone").
function Guild.Short(full) return type(full) == "string" and Guild.Split(full) or "?" end

-- What to type after /w or /ginvite: the name alone on your own realm (and,
-- on Forever, your realm group: "First Surname-Realm" is not found there).
-- Never ends in a bare "-" (a name kept while the game gave no realm).
local function Target(full)
    if type(full) == "string" and full:byte(-1) == 45 then full = (full:gsub("%-+$", "")) end
    local name, realm = Guild.Split(full)
    if realm == MyRealm() or (Guild.SplitNames() and IsRealm(realm)) then return name end
    return full
end
Guild.Target = Target

-- Your guild name, rank name and rank index (0 = guild master), or nil.
function Guild.Mine()
    if not (IsInGuild and S.Call(IsInGuild) == true) then return nil end
    local name, rankName, rankIndex = S.CallMulti(3, GetGuildInfo, "player")
    if type(name) ~= "string" or name == "" then return nil end
    return name, rankName, type(rankIndex) == "number" and rankIndex or nil
end

-- nil while the game gives no realm: nothing is written under "Guild-"
-- (Guild.Data is nil then, as out of a guild).
function Guild.Key()
    local name = Guild.Mine()
    local realm = name and MyRealm()
    if not realm or realm == "" then return nil end
    return name .. "-" .. realm
end

local settled = {}   -- [guild key] = true once this session's leftover "inviting" were cleared
-- Delayed invite: recruits whose opener is out, waiting for the click that
-- sends the invite. [full] = { at = GetTime() when it may go, shown }.
local waiting = {}

-- This guild's saved data (nil when you are not in a guild).
-- stepped: the first call after a login packs settled records in steps (the
-- roster read's job, Guild.PackAll); every other caller passes nothing.
function Guild.Data(stepped)
    local key = Guild.Key()
    if not key then return nil end
    local root = db().guild
    if type(root) ~= "table" then root = {} db().guild = root end
    root.guilds = root.guilds or {}
    -- Once a session per guild: the one 0.35.1 kept as "Guild-" joins it.
    local first = not settled[key]
    if first then Guild.MoveGuild(root, key) end
    local g = root.guilds[key]
    if not g then
        g = { members = {}, log = {}, recruits = {}, cold = {}, dict = {}, rules = {}, ranks = {}, namesV = 2, chatV = 2,
            realmV = 1 }
        root.guilds[key] = g
    end
    if type(g.cold) ~= "table" then g.cold = {} end
    if type(g.dict) ~= "table" then g.dict = {} end
    -- When delivery was first tracked here (written once, never moved):
    -- whispers from before have no echo on record, which says nothing.
    if type(g.sentSince) ~= "number" then g.sentSince = time() end
    if g.namesV ~= 2 then Guild.MigrateNames(g) end
    if (g.chatV or 0) < 2 then Guild.BackfillOpeners(g) end
    if first then
        settled[key] = true
        Guild.realmSeen = Guild.realmSeen or MyRealm()
        if type(g.recruits) ~= "table" then g.recruits = {} end
        if g.realmV ~= 1 or Guild.OldGuild(root, key) then Guild.RepairLater(g, key) end
        -- A delayed invite whose opener went out still waits for its click;
        -- an opener still queued when the game closed or reloaded never went
        -- (the Outbox queue lives in memory only).
        for full, r in pairs(g.recruits) do
            if r.status == "inviting" then
                if r.whisper and not r.unsent then waiting[full] = { at = 0, why = "reload", since = 0 } else r.status = "uninvited" end
            end
        end
        Guild.PackAll(g, nil, stepped)
    end
    return g, key
end

---------------------------------------------------------------------------
-- Cold recruit records
---------------------------------------------------------------------------
-- A long recruiting run keeps every player ever invited (so they are not
-- offered again): thousands of records, the largest part of the saved data
-- (a busy recruiter adds about 5,000 a day). A Lua table costs ~700 bytes
-- with this many fields whatever the text in it, so a record nobody is
-- working on (settled: PACK_AFTER without a change, nothing unread, no
-- invite waiting) is kept as one string in g.cold[full] (Store.PackList of
-- Guild.COLD_FIELDS, "|" between the fields): one hash slot instead of a
-- table. Texts that repeat (who invited, the opener) are stored once in
-- g.dict and written as a "d<index>" tag. Readers see the same record either
-- way: Guild.Recruit(full) hands out the live table, or a view of the cold
-- string (decoded once, shared while in use). A write through a view first
-- makes the record live (Thaw), so writes and deletions always land; it is
-- packed again at a later login. Everything that changes g.cold goes through
-- Cold.Set (counts, views and indexes stay in step).
local St = ns.Store
-- Long walks pause here when they run as background work (Data.lua). Only
-- over arrays and tables the walk built itself: a pause inside pairs() over
-- saved data could meet a key added meanwhile.
local function Step(i) if i % 64 == 0 then ns.Data.Step() end end

local WEAK_K, WEAK_V = { __mode = "k" }, { __mode = "v" }
local SAME = "W"        -- a text equal to the opener (no tag starts with W)
local B_D = ("d"):byte()
local LINE_KEY = { t = true, me = true, text = true, c = true, ok = true }
-- One table: this file is near Lua 5.1's 200 locals.
local Cold = {
    AFTER = 3 * 86400,      -- a record untouched this long is settled
    DICT_MAX = 200,
    SHORT_INDEX_MAX = 20000,    -- more cold records than this: lookups by short name scan the keys
    at = {},                -- field name -> position in the string
    text = { by = true, whisper = true, unsent = true },    -- fields written as dictionary tags
    -- Per guild (weak): counters, shared views, decoded dictionaries, counts.
    ver = setmetatable({}, WEAK_K),        -- every change to g.cold
    added = setmetatable({}, WEAK_K),      -- every string put in g.cold (ColdNames)
    views = setmetatable({}, WEAK_K),      -- [g] = weak { [full] = view }
    info = setmetatable({}, WEAK_K),       -- [view] = { g, full, s (string it shows), d (table it reads) }
    dix = setmetatable({}, WEAK_K),        -- [g] = { n, map = { [text] = index } }
    state = setmetatable({}, WEAK_K),      -- [g] = counts over g.cold, kept up to date by Set
}

-- The order of the fields in a cold string: what the lists, the recruiter
-- stats, re-invite days and the shared seal read first, then the rest.
-- Fields added later go at the end, and a string ends at the last one set
-- (older versions read the fields they know and ignore the rest): sentOk
-- (added after 0.34.0: when the game echoed the opener).
Guild.COLD_FIELDS = { "status", "t", "invited", "by", "level", "classFile", "replied", "ignoring",
    "name", "race", "zone", "src", "first", "invites", "seq", "ack", "guid", "saidNo", "noFrom",
    "whisper", "echo", "echoT", "unsent", "last", "chat", "sentOk" }
Cold.FIRST_ADDED = 26   -- the first field an older version does not know
for i, k in ipairs(Guild.COLD_FIELDS) do Cold.at[k] = i end
Cold.COUNT, Cold.ECHO, Cold.CHAT = #Guild.COLD_FIELDS, Cold.at.echo, Cold.at.chat

local function Captures(n)
    local p = {}
    for i = 1, n do p[i] = "([^|]*)" end
    return table.concat(p, "|")
end
Cold.hotPattern = "^" .. Captures(8)                -- the first eight fields in one call
Cold.statPattern = "^([^|]*)|[^|]*|([^|]*)|([^|]*)|[^|]*|[^|]*|([^|]*)"   -- status, invited, by, replied
Cold.allPattern = "^" .. Captures(Cold.COUNT) .. "$"
Cold.basePattern = "^" .. Captures(Cold.FIRST_ADDED - 1) .. "$"       -- a string without the added fields

local function PackChat(chat, whisper)
    if chat == nil then return "" end
    if type(chat) ~= "table" then return nil end
    local lines, keys = {}, 0
    for _ in pairs(chat) do keys = keys + 1 end
    for i, line in ipairs(chat) do
        if type(line) ~= "table" then return nil end
        for k in pairs(line) do if not LINE_KEY[k] then return nil end end
        local t, me, c, ok = St.PackValue(line.t), St.PackValue(line.me), St.PackValue(line.c), St.PackValue(line.ok)
        local text = (whisper ~= nil and line.text == whisper) and SAME or St.PackValue(line.text)
        if not (t and me and c and text and ok) then return nil end
        -- ok (the game echoed it) is a fifth part only when set: older
        -- versions read the first four.
        lines[i] = t .. ";" .. me .. ";" .. text .. ";" .. c .. (ok ~= "" and (";" .. ok) or "")
    end
    if #lines ~= keys then return nil end     -- holes or other keys: left as it is
    return "#" .. table.concat(lines, "~")
end

local function UnpackChat(s, whisper)
    if s == "" then return nil end
    local chat = {}
    if s == "#" then return chat end
    for _, raw in ipairs(St.SplitList(s:sub(2), "~")) do
        local f = St.SplitList(raw, ";")
        chat[#chat + 1] = { t = St.UnpackValue(f[1] or ""), me = St.UnpackValue(f[2] or ""),
            text = f[3] == SAME and whisper or St.UnpackValue(f[3] or ""), c = St.UnpackValue(f[4] or ""),
            ok = St.UnpackValue(f[5] or "") }
    end
    return chat
end

-- A packed value; a "d<index>" tag reads the guild's dictionary.
local function Unp(raw, dict)
    if raw:byte(1) == B_D then
        local v = dict and dict[tonumber(raw:sub(2))]
        return type(v) == "string" and v or nil
    end
    return St.UnpackValue(raw)
end

-- The raw (still tagged) fields of a cold string, one call.
function Cold.Fields(s)
    local f = { s:match(Cold.allPattern) }
    if #f == 0 then f = { s:match(Cold.basePattern) } end
    if #f == 0 then f = St.SplitList(s, "|") end
    return f
end

-- The whole record as a plain table.
function Cold.Decode(s, g)
    local f, dict = Cold.Fields(s), g and g.dict
    local out = {}
    for i, k in ipairs(Guild.COLD_FIELDS) do
        if i ~= Cold.ECHO and i ~= Cold.CHAT then out[k] = Unp(f[i] or "", dict) end
    end
    local e = f[Cold.ECHO] or ""
    out.echo = e == SAME and out.whisper or Unp(e, dict)
    out.chat = UnpackChat(f[Cold.CHAT] or "", out.whisper)
    return out
end

-- status, t, invited, by, level, classFile, replied, ignoring of a cold
-- string (nil when it is malformed): one match, no table.
function Cold.Hot(s, g)
    local a, b, c, d, e, f, h, i = s:match(Cold.hotPattern)
    if not a then return nil end
    return Unp(a), Unp(b), Unp(c), Unp(d, g and g.dict), Unp(e), Unp(f), Unp(h), Unp(i)
end
Guild.ColdHot = Cold.Hot

-- One field of a cold string without decoding the rest (g only for the
-- dictionary fields; the current guild when left out).
-- The raw (tagged) field i of a cold string, by plain finds (no table).
function Cold.Raw(s, i)
    local pos = 1
    for _ = 2, i do
        local bar = s:find("|", pos, true)
        if not bar then return nil end
        pos = bar + 1
    end
    local stop = s:find("|", pos, true)
    return s:sub(pos, stop and stop - 1 or -1)
end

-- What the recruiting seal reads of a cold string, in as few string
-- operations as possible (the logout seal reads every recent invite):
-- t (number), invited as its packed digits (nil when not a plain number;
-- the caller then takes the slow path), status, replied (boolean), by.
-- dict: the guild's dictionary. nil when malformed.
Cold.sealPattern = "^([^|]*)|n([^|]*)|([^|]*)|([^|]*)|[^|]*|[^|]*|([^|]*)"
function Guild.ColdSealFields(s, dict)
    local st, t, inv, by, rep = s:match(Cold.sealPattern)
    if not st then return nil end
    t = tonumber(t)
    if inv:byte(1) == 110 then inv = inv:sub(2) else inv = nil end        -- "n<digits>"
    local status = st ~= "" and Unp(st) or nil
    local who = by ~= "" and Unp(by, dict) or nil
    return t, inv, status, rep ~= "" and rep ~= "F", who
end

-- status, invited, by, replied of a cold string: what the counts, the
-- memberships and the recruiter stats read of every record (one match,
-- four fields unpacked).
function Cold.Stat(s, g)
    local a, c, d, h = s:match(Cold.statPattern)
    if not a then return nil end
    return Unp(a), Unp(c), Unp(d, g and g.dict), Unp(h)
end

function Guild.ColdField(s, name, g)
    local i = Cold.at[name]
    if not i or type(s) ~= "string" then return nil end
    local raw = Cold.Raw(s, i)
    if not raw then return nil end
    if i == Cold.CHAT then return UnpackChat(raw, Guild.ColdField(s, "whisper", g)) end
    if i == Cold.ECHO and raw == SAME then return Guild.ColdField(s, "whisper", g) end
    if raw:byte(1) == B_D then
        g = g or Guild.Data()
        return Unp(raw, g and g.dict)
    end
    return St.UnpackValue(raw)
end

---------------------------------------------------------------------------
-- The dictionary (g.dict: append-only, DICT_MAX texts)
---------------------------------------------------------------------------
local function DictMap(g)
    local m = Cold.dix[g]
    if not m or m.n ~= #g.dict then
        m = { n = #g.dict, map = {} }
        for i, t in ipairs(g.dict) do if m.map[t] == nil then m.map[t] = i end end
        Cold.dix[g] = m
    end
    return m
end

-- The tag of a text ("d<index>"), or nil when it is not in the dictionary
-- and `add` is off or the dictionary is full.
function Cold.DictTag(g, text, add)
    local m = DictMap(g)
    local i = m.map[text]
    if not i and add and #g.dict < Cold.DICT_MAX then
        i = #g.dict + 1
        g.dict[i], m.map[text], m.n = text, i, i
    end
    return i and ("d" .. i) or nil
end

-- A text earns a place by repeating: the most used texts of the records about
-- to be packed (counts[text] = how many) go in first. A one-off opener (it
-- names the player) would only fill the dictionary.
function Cold.Seed(g, counts)
    local keys = {}
    for text, n in pairs(counts) do
        if n >= 2 then keys[#keys + 1] = string.format("%09d", 999999999 - n) .. text end
    end
    table.sort(keys)
    for _, key in ipairs(keys) do
        if #g.dict >= Cold.DICT_MAX then break end
        Cold.DictTag(g, key:sub(10), true)
    end
end

---------------------------------------------------------------------------
-- Counts over g.cold (Guild.ColdStats) and the names of the records that
-- replied: built once, then Cold.Set keeps them. (The short-name index below
-- costs a string per record, so it is built when a lookup first needs it.)
---------------------------------------------------------------------------
function Cold.AddShort(map, full)
    local k = Guild.Short(full):lower()
    local cur = map[k]
    if cur == nil then map[k] = full elseif cur ~= full then map[k] = false end     -- false: two of that name
end

function Cold.Count(st, g, full, s, sign)
    st.n = st.n + sign
    local status, invited, by, replied = Cold.Stat(s, g)
    local inv = tonumber(invited)
    if inv and by then st.sum = st.sum + sign * inv end
    local key = status or "?"
    if status == "invited" then
        -- Sent, and the game never said "You have invited" (Guild.InviteCheck once the wait is over).
        if Unp(Cold.Raw(s, Cold.at.ack) or "") == false then
            key = nil
            st.unconfirmed = st.unconfirmed + sign
        end
    end
    if key then st.status[key] = (st.status[key] or 0) + sign end
    st.replied[full] = (sign > 0 and replied) and true or nil
    if invited and st.short then
        if sign > 0 then
            Cold.AddShort(st.short, full)
        elseif st.short[Guild.Short(full):lower()] == full then
            st.short[Guild.Short(full):lower()] = nil
        end
    end
end

function Cold.State(g)
    local st = Cold.state[g]
    if st then return st end
    st = { n = 0, sum = 0, status = {}, unconfirmed = 0, replied = {} }
    Cold.state[g] = st
    -- Over an array: the warm-up builds this in the background and may pause.
    for i, full in ipairs(Cold.Names(g)) do
        Step(i)
        local s = g.cold[full]
        if type(s) == "string" then Cold.Count(st, g, full, s, 1) end
    end
    return st
end

-- { n = records, sum = their invite times added up (only those with a
-- recruiter), status = { [status] = n } (an unconfirmed invite is not in
-- "invited"), unconfirmed = n }. Callers must not change it.
function Guild.ColdStats(g) return Cold.State(g) end

-- Changes to the cold records: a counter for caches (DataKey).
function Guild.ColdVersion(g) return Cold.ver[g] or 0 end

-- The one place that changes g.cold (s nil removes the record).
function Cold.Set(g, full, s)
    local old = g.cold[full]
    local st = Cold.state[g]
    if st then
        if type(old) == "string" then Cold.Count(st, g, full, old, -1) end
        if s then Cold.Count(st, g, full, s, 1) end
    end
    g.cold[full] = s
    local vs = Cold.views[g]
    if vs then vs[full] = nil end
    Cold.ver[g] = (Cold.ver[g] or 0) + 1
    if s and old == nil then Cold.added[g] = (Cold.added[g] or 0) + 1 end
end

function Guild.IsCold(full, g)
    g = g or Guild.Data()
    return g ~= nil and g.cold[full] ~= nil
end

-- Test hook: the bound above (drops the indexes built so far).
function Guild.SetShortIndexMax(n)
    Cold.SHORT_INDEX_MAX = n
    for _, st in pairs(Cold.state) do st.short = nil end
end

-- The names in g.cold, as an array to walk with Step.
function Cold.Names(g)
    local names = {}
    for full in pairs(g.cold) do names[#names + 1] = full end
    return names
end

-- Lower-case short name -> full name (false: two of that name) over the
-- records that were invited. The cold half is kept up to date by Set; the
-- live half is rebuilt when the guild data changed, at most every 2 seconds
-- (a record made in between is found by its own name, which is tried first).
function Cold.LiveIndex(g)
    local c, now, ver = Cold.lix, GetTime(), ns.Data.Version("guild")
    if c and c.g == g and (c.ver == ver or now - c.at < 2) then return c.map end
    local map = {}
    if ns.Data.InJob() then
        -- In the background (the warm-up): over a copy of the names, pausing
        -- every few dozen (a few thousand live records took 3 ms in one go).
        -- A record changed meanwhile is found by its own name, and the version
        -- read before the walk makes the next call build it again.
        local names = {}
        for full in pairs(g.recruits) do names[#names + 1] = full end
        for i, full in ipairs(names) do
            Step(i)
            local r = g.recruits[full]
            if r and r.invited then Cold.AddShort(map, full) end
        end
    else
        for full, r in pairs(g.recruits) do
            if r.invited then Cold.AddShort(map, full) end
        end
    end
    Cold.lix = { g = g, ver = ver, at = now, map = map }
    return map
end

-- The cold half of the lookup past SHORT_INDEX_MAX records (the index costs a
-- string per record): a scan of the keys for the short name as given (the
-- server's own casing, so the keys are not lowercased), each hit confirmed.
-- Nothing new is made per key but the hits' lowercase names.
function Cold.ScanShort(g, given, short)
    local found
    for full, s in pairs(g.cold) do
        if full:find(given, 1, true) and Guild.Short(full):lower() == short and s:find("^[^|]*|[^|]*|[^|]") then
            if found then return false end
            found = full
        end
    end
    return found
end

-- The one invited player of that short name (as given: "Mira Stone"): their
-- full name, false when two share it, nil when none.
function Cold.FindShort(g, given)
    local st, short = Cold.State(g), given:lower()
    local a
    if st.n <= Cold.SHORT_INDEX_MAX then
        if not st.short then
            -- Over an array with Step: the warm-up builds it in the background.
            local short = {}
            for i, full in ipairs(Cold.Names(g)) do
                Step(i)
                local s = g.cold[full]
                if s and s:find("^[^|]*|[^|]*|[^|]") then Cold.AddShort(short, full) end      -- invited is set
            end
            st.short = short
        end
        a = st.short[short]
    else
        st.short = nil
        a = Cold.ScanShort(g, given, short)
    end
    local b = Cold.LiveIndex(g)[short]
    if a == false or b == false then return false end
    if a and b and a ~= b then return false end
    return a or b
end

---------------------------------------------------------------------------
-- Views and promotion
---------------------------------------------------------------------------
-- A view is an empty table: reads go to the decoded record, a write makes
-- the record live first. (pairs() on a view sees nothing: a record is read
-- by field.)
local VIEW = {
    __index = function(v, k) return Cold.info[v].d[k] end,
    __newindex = function(v, k, val) Cold.Promote(v)[k] = val end,
}

function Cold.View(g, full)
    local s = g.cold[full]
    if not s then return nil end
    local vs = Cold.views[g]
    if not vs then vs = setmetatable({}, WEAK_V) Cold.views[g] = vs end
    local v = vs[full]
    if v and Cold.info[v] and Cold.info[v].s == s then return v end
    v = setmetatable({}, VIEW)
    Cold.info[v] = { g = g, full = full, s = s, d = Cold.Decode(s, g) }
    vs[full] = v
    return v
end

-- The record becomes the live one (a fresh decode of its string). Returns
-- the live table; every view of it reads that table from now on.
function Cold.Promote(v)
    local i = Cold.info[v]
    if not i then return v end
    local g, full = i.g, i.full
    local live = g.recruits[full]
    if live then i.d = live return live end             -- another handle made it live
    local s = g.cold[full]
    if s == nil then return i.d end                     -- forgotten meanwhile: a write goes nowhere, as for any dropped record
    -- Decoded again: a change made to a nested table of the view (a chat list
    -- read without Thaw) must not reach the saved record.
    i.d, i.s = Cold.Decode(s, g), s
    g.recruits[full] = i.d
    Cold.Set(g, full, nil)
    local lx = Cold.lix
    if lx and lx.g == g and i.d.invited then Cold.AddShort(lx.map, full) end
    return i.d
end

-- Back to a live record (before a change to a nested table such as the chat
-- list). A view of a cold record is promoted; the caller keeps using r.
local function Thaw(r)
    if Cold.info[r] then Cold.Promote(r) end
    return r
end
Guild.Thaw = Thaw

-- The live record of a cold player (nil when there is no such record).
function Guild.MakeLive(full)
    local g = Guild.Data()
    if not g then return nil end
    local r = g.recruits[full]
    if r then return r end
    local v = Cold.View(g, full)
    return v and Cold.Promote(v) or nil
end

function Cold.PromoteAll(g)
    for _, full in ipairs(Cold.Names(g)) do
        local s = g.cold[full]
        if s and not g.recruits[full] then g.recruits[full] = Cold.Decode(s, g) end
        Cold.Set(g, full, nil)
    end
end

---------------------------------------------------------------------------
-- Packing
---------------------------------------------------------------------------
function Cold.Settled(full, r, cutoff)
    if r.status == "inviting" or waiting[full] or r.unread then return false end
    return math.max(tonumber(r.t) or 0, tonumber(r.invited) or 0, tonumber(r.last) or 0) < cutoff
end

-- The cold string of a plain record, or nil when a field cannot be packed
-- (the record is left as it is). add: new texts may go in the dictionary.
-- Cold.DROPS: live-only fields left out (noT: Guild.SaidNo's time before).
Cold.DROPS = { noT = true }
function Cold.Pack(g, r, add)
    local rec = Cold.info[r] and Cold.info[r].d or r
    for k in pairs(rec) do
        if not Cold.at[k] and not Cold.DROPS[k] then return nil end
    end
    local values = {}
    for i, k in ipairs(Guild.COLD_FIELDS) do
        local v, packed = rec[k], nil
        if i == Cold.ECHO then
            packed = (v ~= nil and v == rec.whisper) and SAME or St.PackValue(v)
        elseif i == Cold.CHAT then
            packed = PackChat(v, rec.whisper)
        elseif Cold.text[k] and type(v) == "string" then
            packed = Cold.DictTag(g, v, add) or St.PackValue(v)
        else
            packed = St.PackValue(v)
        end
        if not packed then return nil end
        values[i] = packed
    end
    -- Without the added fields the string is what older versions wrote.
    local last = Cold.COUNT
    while last >= Cold.FIRST_ADDED and values[last] == "" do last = last - 1 end
    return table.concat(values, "|", 1, last)
end

-- add: texts may be added to the dictionary (default on).
function Guild.PackRecruit(r, g, add)
    g = g or Guild.Data()
    if not g then return nil end
    return Cold.Pack(g, r, add ~= false)
end

-- Once per session per guild: settled live records become cold strings.
-- Returns how many were packed now. stepped (inside a background job): it
-- pauses every Cold.PACK_STEP records (Data.Step; a big recruit list was
-- thousands of instructions in one go). The names are taken first in one
-- pass (no pause inside pairs()), and a record is looked at again after a
-- pause: one changed meanwhile and no longer settled stays live.
Cold.PACK_STEP = 64
function Guild.PackAll(g, now, stepped)
    if type(g.cold) ~= "table" then g.cold = {} end
    if type(g.dict) ~= "table" then g.dict = {} end
    local cutoff = (now or time()) - Cold.AFTER
    local names, counts = {}, {}
    local function Consider(full, r)
        if type(r) == "table" and Cold.Settled(full, r, cutoff) then
            names[#names + 1] = full
            for k in pairs(Cold.text) do
                local v = r[k]
                if type(v) == "string" then counts[v] = (counts[v] or 0) + 1 end
            end
        end
    end
    local STEP = Cold.PACK_STEP
    if stepped then
        local all, m = {}, 0
        for full in pairs(g.recruits) do m = m + 1 all[m] = full end
        for i = 1, m do
            if i % STEP == 0 then ns.Data.Step() end
            local full = all[i]
            Consider(full, g.recruits[full])
        end
    else
        for full, r in pairs(g.recruits) do Consider(full, r) end
    end
    Cold.Seed(g, counts)
    local n = 0
    for i, full in ipairs(names) do
        local r = g.recruits[full]
        local s
        if stepped then
            if i % STEP == 0 then ns.Data.Step() end
            r = g.recruits[full]
            if type(r) == "table" and Cold.Settled(full, r, cutoff) then s = Cold.Pack(g, r, false) end
        else
            s = Cold.Pack(g, r, false)
        end
        if s then
            g.recruits[full] = nil
            Cold.Set(g, full, s)
            n = n + 1
        end
    end
    if n > 0 then
        -- Lists kept from before hold the live tables that are gone.
        ns.Data.Bump("guild")
        ns.Data.Bump("guild.replies")
    end
    return n
end

-- Store migration (guild v4): the records packed with a table and an `x`
-- string become cold strings. The layout of `x` is read here only.
local OLD_COLD = { "name", "race", "zone", "src", "first", "invites", "seq", "ack", "guid", "saidNo", "noFrom",
    "whisper", "echo", "echoT", "unsent", "last", "chat" }
local OLD_PATTERN = "^" .. Captures(#OLD_COLD) .. "$"
local function OldFields(x)
    local f = { x:match(OLD_PATTERN) }
    if #f == 0 then f = St.SplitList(x, "|") end
    return f
end
local function OldDecode(r)
    local f = OldFields(r.x)
    local out = {}
    for k, v in pairs(r) do if k ~= "x" then out[k] = v end end
    for i, k in ipairs(OLD_COLD) do
        if k ~= "echo" and k ~= "chat" then out[k] = St.UnpackValue(f[i] or "") end
    end
    out.echo = f[13] == SAME and out.whisper or St.UnpackValue(f[13] or "")
    out.chat = UnpackChat(f[17] or "", out.whisper)
    return out
end

function Guild.MigrateCold(root)
    for _, g in pairs(type(root) == "table" and type(root.guilds) == "table" and root.guilds or {}) do
        if type(g) == "table" and type(g.recruits) == "table" then
            g.cold = type(g.cold) == "table" and g.cold or {}
            g.dict = type(g.dict) == "table" and g.dict or {}
            local names, counts = {}, {}
            for full, r in pairs(g.recruits) do
                if type(r) == "table" and type(r.x) == "string" then
                    names[#names + 1] = full
                    local f = OldFields(r.x)
                    local texts = { r.by, St.UnpackValue(f[12] or ""), St.UnpackValue(f[15] or "") }
                    for i = 1, 3 do
                        local v = texts[i]
                        if type(v) == "string" then counts[v] = (counts[v] or 0) + 1 end
                    end
                end
            end
            Cold.Seed(g, counts)
            for _, full in ipairs(names) do
                local d = OldDecode(g.recruits[full])
                local s = Cold.Pack(g, d, false)
                if s then
                    g.recruits[full] = nil
                    g.cold[full] = s
                else
                    g.recruits[full] = d
                end
            end
        end
    end
end

local MyCharName = function() return Guild.Me() end

-- Cleanup rule: an opener nobody answered is most of a recruit record's size
-- (the text up to three times: whisper, echo, the chat line) and is not read
-- once the invite is settled. Who invited, when, the status and the reply
-- flag stay (Recruiters, re-invite days, what officers receive). Kept whole:
-- an invite still waiting for its click ("inviting"), an opener sent without
-- the invite ("uninvited": its whisper stops a second opener), anything
-- unread and any record with a line from the player (a conversation).
local KEEP_TEXT = { inviting = true, uninvited = true }

local function Answered(r)
    for _, line in ipairs(type(r.chat) == "table" and r.chat or {}) do
        if type(line) == "table" and not line.me then return true end
    end
    return false
end

-- Is a line in this packed chat ("#line~line", each "t;me;text;c") from them?
function Cold.ChatAnswered(chat)
    if chat == "" or chat == "#" then return false end
    for _, raw in ipairs(St.SplitList(chat:sub(2), "~")) do
        if (St.SplitList(raw, ";")[2] or "") ~= "T" then return true end
    end
    return false
end

-- keep (archive): key "Guild-Realm/Name-Realm", value the removed fields
-- packed (whisper; echo; unsent; chat; echoT), the real texts (a dictionary
-- tag means nothing outside this save).
function Guild.StripOldOpeners(cutoff, apply, keep)
    local root = db().guild
    local n = 0
    local w, e, et, u, c = Cold.at.whisper, Cold.at.echo, Cold.at.echoT, Cold.at.unsent, Cold.CHAT
    -- The keys first, each record read after its pause: the walk runs in the
    -- background (Cleanup), and a record removed or thousands added while it
    -- waits would break a pairs() walk ("invalid key to 'next'").
    local gkeys = {}
    for gkey in pairs(type(root) == "table" and type(root.guilds) == "table" and root.guilds or {}) do gkeys[#gkeys + 1] = gkey end
    for _, gkey in ipairs(gkeys) do
        local g = type(root.guilds) == "table" and root.guilds[gkey]
        local names, coldNames = {}, {}
        for full in pairs(type(g) == "table" and type(g.recruits) == "table" and g.recruits or {}) do names[#names + 1] = full end
        for full in pairs(type(g) == "table" and type(g.cold) == "table" and g.cold or {}) do coldNames[#coldNames + 1] = full end
        for _, full in ipairs(names) do
            ns.Data.Step()   -- each record is changed whole between pauses
            local r = type(g.recruits) == "table" and g.recruits[full]
            if type(r) == "table" and not KEEP_TEXT[r.status] and not r.unread
                and math.max(tonumber(r.t) or 0, tonumber(r.invited) or 0) < cutoff
                and (r.chat or r.whisper or r.echo or r.unsent) and not Answered(r) then
                n = n + 1
                if apply then
                    if keep then
                        keep(gkey .. "/" .. full, St.PackList({ r.whisper, r.echo, r.unsent, PackChat(r.chat, r.whisper),
                            r.echoT }, 5, ";"))
                    end
                    r.chat, r.whisper, r.echo, r.echoT, r.unsent = nil, nil, nil, nil, nil
                end
            end
        end
        -- Cold records: the text fields are blanked in the string, nothing is made live.
        for _, full in ipairs(coldNames) do
            ns.Data.Step()
            -- Read after the pause: what it holds now is what is written back.
            local s = type(g.cold) == "table" and g.cold[full]
            local f = type(s) == "string" and Cold.Fields(s) or {}
            if #f >= Cold.FIRST_ADDED - 1 then
                local status = St.UnpackValue(f[1])
                if not KEEP_TEXT[status] and math.max(tonumber(St.UnpackValue(f[2])) or 0, tonumber(St.UnpackValue(f[3])) or 0) < cutoff
                    and (f[w] ~= "" or f[e] ~= "" or f[u] ~= "" or f[c] ~= "") and not Cold.ChatAnswered(f[c]) then
                    n = n + 1
                    if apply then
                        if keep then
                            local d = Cold.Decode(s, g)
                            keep(gkey .. "/" .. full, St.PackList({ d.whisper, d.echo, d.unsent, PackChat(d.chat, d.whisper),
                                d.echoT }, 5, ";"))
                        end
                        f[w], f[e], f[et], f[u], f[c] = "", "", "", "", ""
                        Cold.Set(g, full, table.concat(f, "|"))
                    end
                end
            end
        end
    end
    return n
end

ns.Cleanup.Add({ id = "guildEvents", label = "Guild event log", source = "guild",
    desc = "The game's guild log (invites, joins, leaves, removals) as merged over time. Recruiter stats and "
        .. "memberships then start at the cutoff.",
    days = 360, min = 60, max = 1080, step = 60, archive = true,
    run = function(cutoff, apply, keep) return Guild.DropOldEvents(cutoff, apply, keep) end })
ns.Cleanup.Add({ id = "recruitText", label = "Recruit messages", source = "guild",
    desc = "The opening whisper kept on each settled invite (declined, joined, not found...) when the player never "
        .. "answered. Who invited them, when and how it ended are kept.",
    days = 14, min = 7, max = 182, step = 7, archive = true,
    run = function(cutoff, apply, keep) return Guild.StripOldOpeners(cutoff, apply, keep) end })

-- Before names were read the server's way, a nameplate gave "Lyrah-Shadeleaf"
-- and /who "Lyrah Shadeleaf-ClassicBetaPvP2": one player, two records (and
-- two invites), and you were "Aalina-<realm>". Merged once, when this client
-- is known to split names.
-- Openers lost before they were kept at send time: put back from the
-- whisper text saved on the record, at the invite's time (chatV 1). The
-- game's echo of an opener that arrived more than a minute late (it sends
-- about one whisper a second, so a run of invites queues them for minutes)
-- was kept as a second line: dropped (chatV 2).
local ECHO_SECONDS = 900      -- the game's echo of the opening whisper, kept when sent

function Guild.BackfillOpeners(g)
    Cold.PromoteAll(g)      -- a save that old holds no cold records; kept simple
    for _, r in pairs(g.recruits) do
        if r.whisper and r.chat then
            local first
            for i = 1, #r.chat do
                local line = r.chat[i]
                if line and line.me and line.text == r.whisper then
                    if not first then
                        first = line
                    elseif (line.t or 0) - (first.t or 0) <= ECHO_SECONDS then
                        r.chat[i] = false
                    end
                end
            end
            local kept = {}
            for _, line in ipairs(r.chat) do if line then kept[#kept + 1] = line end end
            r.chat = kept
        end
    end
    for _, r in pairs(g.recruits) do
        if r.whisper and r.invited then
            local has = false
            for _, line in ipairs(r.chat or {}) do if line.me and line.text == r.whisper then has = true break end end
            if not has then
                r.chat = r.chat or {}
                table.insert(r.chat, 1, { t = r.invited, me = true, text = r.whisper })
                table.sort(r.chat, function(x, y) return (x.t or 0) < (y.t or 0) end)
            end
        end
    end
    g.chatV = 2
end

local STATUS_RANK = { joined = 7, declined = 6, guilded = 5, pending = 4, notfound = 3, invited = 2, inviting = 2,
    asked = 1.5, uninvited = 1, skipped = 1 }
function Guild.MigrateNames(g)
    if not Guild.SplitNames() then return end
    Cold.PromoteAll(g)      -- a save that old holds no cold records; kept simple
    local me = Guild.Me()
    local oldMe = me and ((Guild.Short(me):match("^(%S+)") or "") .. "-" .. MyRealm())
    local merged = {}
    for key, r in pairs(g.recruits) do
        local canon = FullName(key) or key
        if r.by == oldMe then r.by = me end
        r.name = Guild.Short(canon)
        local into = merged[canon]
        merged[canon] = into and Cold.MergeRecruit(into, r) or r
    end
    g.recruits = merged
    g.namesV = 2
end

-- Two records of one player as one: the one further along (the later one at
-- the same step) is kept, with both invites and chats, the first contact,
-- the last invite, and any field only the other has. Returns the one kept.
function Cold.MergeRecruit(into, r)
    local keep, other = into, r
    local rk, ok = STATUS_RANK[r.status] or 0, STATUS_RANK[into.status] or 0
    if rk > ok or (rk == ok and (r.t or 0) > (into.t or 0)) then keep, other = r, into end
    keep.invites = (keep.invites or 0) + (other.invites or 0)
    keep.first = math.min(keep.first or keep.t or 0, other.first or other.t or 0)
    keep.invited = math.max(keep.invited or 0, other.invited or 0)
    keep.replied = keep.replied or other.replied
    keep.unread = ((keep.unread or 0) + (other.unread or 0) > 0) and ((keep.unread or 0) + (other.unread or 0)) or nil
    ns.Data.Bump("guild.replies")
    for _, f in ipairs({ "classFile", "level", "race", "zone", "whisper", "src" }) do
        if keep[f] == nil then keep[f] = other[f] end
    end
    if other.chat then
        keep.chat = keep.chat or {}
        for _, line in ipairs(other.chat) do keep.chat[#keep.chat + 1] = line end
        table.sort(keep.chat, function(x, y) return (x.t or 0) < (y.t or 0) end)
    end
    -- Anything else only the other one has (a reply time, an echo, a no).
    for k, v in pairs(other) do
        if keep[k] == nil and k ~= "unread" then keep[k] = v end
    end
    return keep
end

---------------------------------------------------------------------------
-- Names ending in a bare "-" (0.35.1, while the game gave no realm)
---------------------------------------------------------------------------
-- 0.35.1 wrote "Shiney Zapdos-" for a name built while the game gave no
-- realm, and the guild's own key as "Brave Souls-". With the realm known,
-- once per saved guild (realmV): each such name gets the realm, and a guild
-- or a player kept under both names becomes one, nothing dropped (players as
-- Guild.MigrateNames merges them, the newer record's fields first, counts
-- added up). Running it again changes nothing: no name ends in "-" after it.
function Cold.Broken(s) return type(s) == "string" and s:byte(-1) == 45 end

-- other's fields into into where into has none (nested tables alike).
function Cold.Fill(into, other)
    for k, v in pairs(other) do
        if into[k] == nil then
            into[k] = v
        elseif type(into[k]) == "table" and type(v) == "table" then
            Cold.Fill(into[k], v)
        end
    end
    return into
end

-- A merge that keeps the record with the later `field` and fills it from the other.
function Cold.NewerOf(field)
    return function(a, b)
        if (tonumber(b[field]) or 0) > (tonumber(a[field]) or 0) then a, b = b, a end
        return Cold.Fill(a, b)
    end
end

-- Guild chat counts (GuildActivity): the lines of both added up.
function Cold.MergeChat(a, b)
    a.n = (tonumber(a.n) or 0) + (tonumber(b.n) or 0)
    if b.first and (not a.first or b.first < a.first) then a.first = b.first end
    if b.last and (not a.last or b.last > a.last) then a.last = b.last end
    for _, f in ipairs({ "d", "c", "on" }) do
        if type(b[f]) == "table" then
            a[f] = type(a[f]) == "table" and a[f] or {}
            for k, v in pairs(b[f]) do
                if type(v) == "number" and type(a[f][k]) == "number" then
                    a[f][k] = a[f][k] + v
                elseif a[f][k] == nil then
                    a[f][k] = v
                end
            end
        end
    end
    return Cold.Fill(a, b)
end

-- Moves map["X-"] to map[Guild.Canon("X-")]; both there: merge(kept, moved).
function Cold.RekeyMap(map, merge)
    if type(map) ~= "table" then return end
    local bad = {}
    for k in pairs(map) do if Cold.Broken(k) then bad[#bad + 1] = k end end
    for _, k in ipairs(bad) do
        local c = Guild.Canon(k)
        local v, into = map[k], c and map[c]
        if c and c ~= k and (into == nil or (type(into) == "table" and type(v) == "table")) then
            map[k] = nil
            map[c] = into == nil and v or merge(into, v)
        end
    end
end

-- Who invited, who said no, the short name: names inside a record.
function Cold.FixFields(r)
    if Cold.Broken(r.by) then r.by = Guild.Canon(r.by) end
    if Cold.Broken(r.noFrom) then r.noFrom = Guild.Canon(r.noFrom) end
    if Cold.Broken(r.name) then r.name = (r.name:gsub("%-+$", "")) end
end

-- The player's record under `full` made live (from g.cold), or nil.
function Cold.LiveFor(g, full)
    local r = g.recruits[full]
    if r == nil and type(g.cold[full]) == "string" then
        r = Cold.Decode(g.cold[full], g)
        g.recruits[full] = r
        Cold.Set(g, full, nil)
    end
    return r
end

function Guild.RepairNames(g)
    -- The dictionary: a recruiter's name is kept there once for all their records.
    local dictFixed = false
    for i, text in ipairs(type(g.dict) == "table" and g.dict or {}) do
        if Cold.Broken(text) then g.dict[i], dictFixed = Guild.Canon(text) or text, true end
    end
    if dictFixed then Cold.dix[g], Cold.views[g], Cold.state[g], Cold.lix = nil, nil, nil, nil end
    -- Cold records under such a name, or with one inside: live (packed again
    -- at a later login).
    for i, full in ipairs(Cold.Names(g)) do
        Step(i)
        local s = g.cold[full]
        if type(s) == "string" and (Cold.Broken(full) or s:byte(-1) == 45 or s:find("-|", 1, true)) then
            Cold.LiveFor(g, full)
        end
    end
    local live, bad = {}, {}
    for full in pairs(g.recruits) do live[#live + 1] = full end
    for i, full in ipairs(live) do
        Step(i)
        local r = g.recruits[full]
        if type(r) == "table" then Cold.FixFields(r) end
        if r ~= nil and Cold.Broken(full) then bad[#bad + 1] = full end
    end
    for i, full in ipairs(bad) do
        Step(i)
        local c, r = Guild.Canon(full), g.recruits[full]
        if c and c ~= full and r ~= nil then
            g.recruits[full] = nil
            local into = Cold.LiveFor(g, c)
            g.recruits[c] = into and Cold.MergeRecruit(into, r) or r
        end
    end
    Cold.RekeyMap(g.members, Cold.NewerOf("lastOnline"))
    Cold.RekeyMap(g.chat, Cold.MergeChat)
    Cold.RekeyMap(g.shared, Cold.NewerOf("t"))
    for i, e in ipairs(type(g.log) == "table" and g.log or {}) do
        Step(i)
        if type(e) == "table" then
            if Cold.Broken(e.n) then e.n = Guild.Canon(e.n) end
            if Cold.Broken(e.by) then e.by = Guild.Canon(e.by) end
        end
    end
    -- (An entry read from the game meanwhile may move the others along: one
    -- is written back only where it still is.)
    local events = type(g.events) == "table" and g.events or {}
    for i = 1, #events do
        Step(i)
        local s = events[i]
        if type(s) == "string" and s:find("-|", 1, true) then
            local e = Guild.Event(s)
            if Cold.Broken(e.a) or Cold.Broken(e.b) then
                if Cold.Broken(e.a) then e.a = Guild.Canon(e.a) end
                if Cold.Broken(e.b) then e.b = Guild.Canon(e.b) end
                if events[i] == s then events[i] = Guild.PackEvent(e) or s end
            end
        end
    end
    g.realmV = 1
    Cold.ver[g] = (Cold.ver[g] or 0) + 1
    ns.Data.Bump("guild.replies")
end

-- The repair at the first Data() after the update, often at login: in the
-- background, in steps (Data.Step), never in one frame. A long recruiting
-- run took 80 ms for 100,000 cold records with nothing to repair, and a few
-- hundred ms with names to repair; merging the guild 0.35.1 kept as
-- "Brave Souls-" took 170 ms at 10,000 cold records a side and 1.4 s at
-- 100,000. The merge comes first, then the names. g.realmV is set only once
-- both are done (a session that ends first goes on at the next login; run
-- again, it changes nothing). Each record, map entry and log is changed
-- within one step, so the rest of the addon never sees one half moved; the
-- roster read waits meanwhile (Guild.realmRepair), so members still under
-- their "-" name are never taken for members who left.
function Guild.RepairLater(g, key)
    Guild.realmRepair = key
    ns.Data.Background("guild:realm:" .. tostring(key), function()
        local root = db().guild
        if Guild.OldGuild(root, key) then Guild.RepairGuild(root, key) end
        if g.realmV ~= 1 then
            Guild.RepairNames(g)
            Guild.Changed()
        end
    end, nil, { early = true, done = function() if Guild.realmRepair == key then Guild.realmRepair = nil end end })
end

-- A pause point every few records (a merge is a decode and a few tables).
function Cold.Fine(i) if i % 16 == 0 then ns.Data.Step() end end
function Cold.NoPause() end

-- The key 0.35.1 kept this guild under ("Brave Souls-" for
-- "Brave Souls-Realm"), when a guild is saved there, and that guild.
function Guild.OldGuild(root, key)
    local guilds = type(root) == "table" and root.guilds
    local badKey = type(guilds) == "table" and type(key) == "string" and key:match("^(.*%-)[^%-]*$")
    local old = badKey and badKey ~= key and guilds[badKey]
    if type(old) ~= "table" then return nil end
    return badKey, old
end

-- No guild under the full key yet: the old one is moved there at once (one
-- assignment; its names are repaired by Guild.RepairLater).
function Guild.MoveGuild(root, key)
    local badKey, old = Guild.OldGuild(root, key)
    if not badKey or type(root.guilds[key]) == "table" then return end
    root.guilds[badKey] = nil
    old.realmV = nil
    root.guilds[key] = old
end

-- One of the logs (g.log, g.events) of both copies in time order, the old
-- one's entries in among the guild's own. The game's event log answers with
-- the same entries under either key, and a roster change may be logged under
-- both: an old entry the guild already holds (keyOf: kind and names, "-"
-- names read with the realm; ReadEventLog's tolerance) is left out. pause(i)
-- at each entry.
function Cold.MergeLog(own, add, keyOf, now, pause)
    local At, held = Guild.EventTime, Guild.EventIndex(now)
    for i, e in ipairs(own) do
        pause(i)
        local k = keyOf(e)
        if k then held.Add(k, At(e)) end
    end
    local list, i, j = {}, 1, 1
    while i <= #own or j <= #add do
        pause(i + j)
        if j > #add or (i <= #own and At(own[i]) <= At(add[j])) then
            list[#list + 1] = own[i]
            i = i + 1
        else
            local e = add[j]
            local k = keyOf(e)
            if not (k and held.Has(k, At(e))) then list[#list + 1] = e end
            j = j + 1
        end
    end
    return list
end

-- The guild kept as "Brave Souls-" by 0.35.1 joins "Brave Souls-Realm"
-- (key): moved when there is no such guild yet, else merged into it, in
-- steps inside a job (Guild.RepairLater). The old guild stays under its key
-- until the merge is done, and each part leaves it in the same step it joins
-- the guild: a player, a member, a chat count, a whole log. A session that
-- ends midway leaves everything in exactly one of the two, and the next
-- login goes on with what is left; nothing is lost or counted twice.
function Guild.RepairGuild(root, key)
    local badKey, old = Guild.OldGuild(root, key)
    if not badKey then return end
    local g = root.guilds[key]
    if type(g) ~= "table" then return Guild.MoveGuild(root, key) end
    g.realmV = nil      -- the names merged in are looked at again
    g.recruits = type(g.recruits) == "table" and g.recruits or {}
    g.cold = type(g.cold) == "table" and g.cold or {}
    old.recruits = type(old.recruits) == "table" and old.recruits or {}
    old.cold = type(old.cold) == "table" and old.cold or {}
    -- Players: a cold one read with the old guild's own dictionary (kept to
    -- the end), merged live.
    local names = {}
    for full in pairs(old.recruits) do names[#names + 1] = full end
    for full in pairs(old.cold) do if old.recruits[full] == nil then names[#names + 1] = full end end
    for i, full in ipairs(names) do
        Cold.Fine(i)
        local r = old.recruits[full]
        if r == nil and type(old.cold[full]) == "string" then r = Cold.Decode(old.cold[full], old) end
        if type(r) == "table" then
            local into = Cold.LiveFor(g, full)
            g.recruits[full] = into and Cold.MergeRecruit(into, r) or r
        end
        old.recruits[full], old.cold[full] = nil, nil
    end
    for _, f in ipairs({ "members", "chat", "shared" }) do
        local from = old[f]
        if type(from) == "table" then
            g[f] = type(g[f]) == "table" and g[f] or {}
            local merge = f == "chat" and Cold.MergeChat or Cold.NewerOf(f == "members" and "lastOnline" or "t")
            local keys = {}
            for k in pairs(from) do keys[#keys + 1] = k end
            for i, k in ipairs(keys) do
                Cold.Fine(i)
                local v, into = from[k], g[f][k]
                if into == nil then
                    g[f][k] = v
                elseif type(into) == "table" and type(v) == "table" then
                    g[f][k] = merge(into, v)
                end
                from[k] = nil
            end
        end
    end
    local function Name(s) return Cold.Broken(s) and (Guild.Canon(s) or s) or s end
    local Key = Guild.EventKey
    local keyOf = {
        log = function(e)
            if type(e) ~= "table" or type(e.k) ~= "string" then return nil end
            return Key(e.k, Name(e.n), Name(e.by)) .. "\1" .. tostring(e.from or "") .. "\1" .. tostring(e.to or "")
        end,
        events = function(s)
            local e = Guild.Event(s)
            if type(e) ~= "table" or type(e.k) ~= "string" then return nil end
            return Key(e.k, Name(e.a), Name(e.b))
        end,
    }
    local now = time()
    for _, f in ipairs({ "log", "events" }) do
        local add = old[f]
        if type(add) == "table" and #add > 0 then
            g[f] = type(g[f]) == "table" and g[f] or {}
            -- Built in steps, written in one: an entry the guild's log gained
            -- meanwhile has it built again (the last try without pauses).
            for try = 1, 4 do
                local own = g[f]
                local n0, last0 = #own, own[#own]
                local list = Cold.MergeLog(own, add, keyOf[f], now, try < 4 and Cold.Fine or Cold.NoPause)
                if g[f] == own and #own == n0 and own[n0] == last0 then
                    for n = 1, #list do own[n] = list[n] end
                    old[f] = nil
                    break
                end
            end
        end
    end
    -- The rest in one step, the old key last.
    for _, f in ipairs({ "eventsSince", "sentSince" }) do
        if tonumber(old[f]) and (not tonumber(g[f]) or old[f] < g[f]) then g[f] = old[f] end
    end
    for _, f in ipairs({ "recruits", "cold", "dict", "members", "chat", "shared", "log", "events", "realmV" }) do old[f] = nil end
    Cold.Fill(g, old)
    root.guilds[badKey] = nil
    g.realmV = nil
    Cold.ver[g] = (Cold.ver[g] or 0) + 1
end

---------------------------------------------------------------------------
-- Whisper messages
---------------------------------------------------------------------------
function Guild.Messages()
    local d = db()
    if type(d.guildMessages) ~= "table" then
        d.guildMessages = {}
        for i, m in ipairs(Guild.DEFAULT_MESSAGES) do d.guildMessages[i] = m end
        Guild.messagesChecked = true
    elseif ns.IS_FOREVER == true and not Guild.messagesChecked then
        -- Once per session: a saved message that is still an old default
        -- (it says an invite was sent) becomes the new default; your own
        -- wording is left alone.
        Guild.messagesChecked = true
        local list, new = d.guildMessages, Guild.DEFAULT_MESSAGES[1]
        for i = #list, 1, -1 do
            for _, old in ipairs(Guild.ERA_MESSAGES) do
                if list[i] == old then
                    local dup = false
                    for j, m in ipairs(list) do if j ~= i and m == new then dup = true end end
                    if dup then table.remove(list, i) else list[i] = new end
                    break
                end
            end
        end
    end
    return d.guildMessages
end

function Guild.MessageIndex()
    local list = Guild.Messages()
    local i = tonumber(db().guildMessageIndex) or 1
    if i > #list then i = #list end
    if i < 1 then i = 1 end
    return i, #list
end

function Guild.CurrentMessage()
    local list = Guild.Messages()
    return list[Guild.MessageIndex()]
end

-- {name} {first} {guild} {class} {level} {zone} {me}; unknown ones become
-- empty. {first} is the first word of a first + last name.
function Guild.FormatMessage(text, who)
    if type(text) ~= "string" then return "" end
    who = who or {}
    local values = {
        name = who.name or (who.full and Guild.Short(who.full)) or "",
        first = ((who.name or (who.full and Guild.Short(who.full)) or ""):match("^(%S+)")) or "",
        guild = Guild.Mine() or "",
        class = who.classFile and ns.ClassName(who.classFile) or "",
        level = who.level and tostring(who.level) or "",
        zone = who.zone or (GetZoneText and S.Call(GetZoneText)) or "",
        me = Guild.Short(Guild.Me() or "") or "",
    }
    local out = text:gsub("{(%a+)}", function(key)
        local v = values[key:lower()]
        if v == nil then return "{" .. key .. "}" end
        return v
    end)
    out = out:gsub("  +", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #out > MAX_WHISPER then out = out:sub(1, MAX_WHISPER) end
    return out
end

---------------------------------------------------------------------------
-- Recruits: candidates near you and from /who
---------------------------------------------------------------------------
-- Fields a scan or /who answer keeps current (set only when they differ: a
-- write to a cold record's view makes it live).
local FROM_FIELDS = { "classFile", "level", "race", "zone", "src" }
-- The live record, or a view of the cold one (see "Cold recruit records").
local function Recruit(full, create, from)
    local g = Guild.Data()
    if not g then return nil end
    local r = g.recruits[full] or Cold.View(g, full)
    if not r and create then
        r = {}
        g.recruits[full] = r
    end
    if r and from then
        local name = from.name or r.name or Guild.Short(full)
        if r.name ~= name then r.name = name end
        for _, k in ipairs(FROM_FIELDS) do
            local v = from[k]
            if v and r[k] ~= v then r[k] = v end
        end
    end
    return r
end
Guild.Recruit = Recruit
-- A list row { full, ... } whose record (x.r) is read when asked, not kept.
Guild.ROW = { __index = function(x, k) if k == "r" then return Recruit(rawget(x, "full")) end end }

local function MemberOfMine(full)
    local g = Guild.Data()
    return g ~= nil and g.members[full] ~= nil
end

local function ReadUnit(unit, src, now)
    local f = ns.ReadPlayerFacts(unit)
    if not f or not f.name then return end
    local mine = S.Call(UnitFactionGroup, "player")
    local theirs = S.Call(UnitFactionGroup, unit)
    if type(mine) ~= "string" or mine == "" or theirs ~= mine then return end
    local full = FullName(f.name, f.realm)  -- Forever: f.realm is the surname
    local c = candidates[full]
    local guild, secret = S.Call(GetGuildInfo, unit)
    if secret then
        if c then c.nilSince, c.nilReads, c.confirmed = nil, 0, false end
        return
    end
    if type(guild) == "string" and guild ~= "" then
        candidates[full] = nil
        return
    end
    if not c then
        c = { full = full, first = now, nilReads = 0 }
        candidates[full] = c
    end
    c.name, c.classFile, c.level, c.race = f.name, f.classFile or c.classFile, f.level or c.level, f.race or c.race
    c.zone = (GetZoneText and S.Call(GetZoneText)) or c.zone
    c.src, c.last, c.unit = src, now, unit
    if not c.confirmed then
        if not c.nilSince then
            c.nilSince, c.nilReads = now, 1
        elseif now - c.nilSince >= CONFIRM_SECONDS then
            c.nilReads = c.nilReads + 1
            c.confirmed = c.nilReads >= 2
        end
    end
end

-- A pass over nameplates, target and mouseover. The tick reads at most
-- PASS_READS of them per tick: 40 plates read in one frame every second was
-- a hitch in cities (Census reads the same plates; both share the tick's reads).
local PASS_UNITS, PASS_SOURCES = {}, {}
for i = 1, 40 do PASS_UNITS[i], PASS_SOURCES[i] = "nameplate" .. i, "plate" end
PASS_UNITS[41], PASS_SOURCES[41] = "target", "target"
PASS_UNITS[42], PASS_SOURCES[42] = "mouseover", "mouseover"
local PASS_READS = 12
local passAt = #PASS_UNITS   -- the last unit read; the pass is done at #PASS_UNITS

-- Reads up to `budget` units that exist (all when nil); true when the pass is done.
local function StepPass(now, budget)
    local reads = 0
    while passAt < #PASS_UNITS and not (budget and reads >= budget) do
        passAt = passAt + 1
        local unit = PASS_UNITS[passAt]
        if S.Call(UnitExists, unit) then
            reads = reads + 1
            ReadUnit(unit, PASS_SOURCES[passAt], now)
        end
    end
    if passAt < #PASS_UNITS then return false end
    for full, c in pairs(candidates) do
        if now - c.last > CANDIDATE_TTL then candidates[full] = nil end
    end
    return true
end

-- One whole pass at once (tests, commands).
function Guild.Scan(now)
    if not db().guildRecruitScan or not Guild.Mine() then return end
    passAt = 0
    StepPass(now, nil)
end

-- Why a player is not offered again, or nil when they can be invited.
local BLOCKING = { inviting = true, invited = true, asked = true, declined = true, guilded = true, pending = true, notfound = true }
-- g: the guild's data when the caller has it (Candidates: one read, not two per player).
function Guild.Blocked(full, g)
    g = g or Guild.Data()
    if not g then return nil end
    if g.members[full] then return "member" end
    local status, at
    local r = g.recruits[full]
    if r then
        status, at = r.status, r.t
    else
        -- A cold record: status and time alone, no decoding.
        local s = g.cold[full]
        if not s then return nil end
        status, at = Guild.ColdField(s, "status"), Guild.ColdField(s, "t")
    end
    if status == "skipped" or status == "joined" then return status end
    if BLOCKING[status] and at and time() - at < (db().guildReinviteDays or 7) * 86400 then return status end
    return nil
end

-- All nine, whatever your faction: Forever has Alliance shamans and Horde
-- paladins, and a class without a filter chip could never be hidden.
local CLASSES = { "WARRIOR", "PALADIN", "SHAMAN", "HUNTER", "ROGUE", "PRIEST", "MAGE", "WARLOCK", "DRUID" }
function Guild.Classes()
    return CLASSES
end

-- A hidden class drops its players; a player whose class is unknown only
-- shows while no class is hidden.
function Guild.ClassOK(classFile)
    local hidden = db().guildRecruitHideClass or {}
    if classFile then return not hidden[classFile] end
    return next(hidden) == nil
end

-- Writing systems of player names. Connected realms from several regions
-- bring names in other alphabets; a guild that talks in one language can hide
-- them. Latin includes accented letters (é, ö, ß, ñ, ...). Names are UTF-8.
Guild.SCRIPTS = {
    { id = "latin", short = "Latin", label = "Latin (with accents like é, ö, ß, ñ)" },
    { id = "cyrillic", short = "Cyrillic", label = "Cyrillic (Russian, Ukrainian, ...)" },
    { id = "greek", short = "Greek", label = "Greek" },
    { id = "han", short = "Chinese", label = "Chinese characters (Hanzi / Kanji)" },
    { id = "kana", short = "Japanese", label = "Japanese kana" },
    { id = "hangul", short = "Korean", label = "Korean (Hangul)" },
    { id = "thai", short = "Thai", label = "Thai" },
    { id = "arabic", short = "Arabic", label = "Arabic" },
    { id = "hebrew", short = "Hebrew", label = "Hebrew" },
    { id = "other", short = "Other", label = "Other alphabets and symbols" },
}
-- { first, last code point, script }; anything not Latin and not listed is "other".
local SCRIPT_RANGES = {
    { 0x00C0, 0x02AF, "latin" }, { 0x1E00, 0x1EFF, "latin" }, { 0xFF21, 0xFF5A, "latin" },
    { 0x0370, 0x03FF, "greek" }, { 0x1F00, 0x1FFF, "greek" },
    { 0x0400, 0x052F, "cyrillic" }, { 0x1C80, 0x1C8F, "cyrillic" }, { 0x2DE0, 0x2DFF, "cyrillic" }, { 0xA640, 0xA69F, "cyrillic" },
    { 0x0590, 0x05FF, "hebrew" }, { 0xFB1D, 0xFB4F, "hebrew" },
    { 0x0600, 0x06FF, "arabic" }, { 0x0750, 0x077F, "arabic" }, { 0x08A0, 0x08FF, "arabic" },
    { 0xFB50, 0xFDFF, "arabic" }, { 0xFE70, 0xFEFF, "arabic" },
    { 0x0E00, 0x0E7F, "thai" },
    { 0x1100, 0x11FF, "hangul" }, { 0x3130, 0x318F, "hangul" }, { 0xA960, 0xA97F, "hangul" },
    { 0xAC00, 0xD7FF, "hangul" }, { 0xFFA0, 0xFFDC, "hangul" },
    { 0x3040, 0x30FF, "kana" }, { 0x31F0, 0x31FF, "kana" }, { 0xFF66, 0xFF9F, "kana" },
    { 0x3400, 0x4DBF, "han" }, { 0x4E00, 0x9FFF, "han" }, { 0xF900, 0xFAFF, "han" }, { 0x20000, 0x3FFFF, "han" },
}
local function ScriptOf(cp)
    for _, r in ipairs(SCRIPT_RANGES) do
        if cp >= r[1] and cp <= r[2] then return r[3] end
    end
    return "other"
end

local scriptCache = {}
-- The scripts of the letters in a name: a set { latin = true, cyrillic = true, ... }.
-- Spaces, hyphens and digits belong to none. Bytes that are not valid UTF-8 count as "other".
function Guild.NameScripts(name)
    if type(name) ~= "string" then return {} end
    local hit = scriptCache[name]
    if hit then return hit end
    local out, i, n = {}, 1, #name
    while i <= n do
        local b = name:byte(i)
        local cp, len
        if b < 0x80 then cp, len = b, 1
        elseif b >= 0xF0 and b < 0xF8 then cp, len = b - 0xF0, 4
        elseif b >= 0xE0 then cp, len = b - 0xE0, 3
        elseif b >= 0xC0 then cp, len = b - 0xC0, 2
        end
        if cp and i + len - 1 <= n then
            for k = i + 1, i + len - 1 do
                local c = name:byte(k)
                if c < 0x80 or c >= 0xC0 then cp = nil break end
                cp = cp * 64 + (c - 0x80)
            end
        else
            cp = nil
        end
        if not cp then
            out.other = true
            i = i + 1
        else
            if cp >= 0x80 then
                out[ScriptOf(cp)] = true
            elseif (cp >= 65 and cp <= 90) or (cp >= 97 and cp <= 122) then
                out.latin = true
            end
            i = i + len
        end
    end
    scriptCache[name] = out
    return out
end

-- True when the name (realm left out) uses a script hidden in the settings.
function Guild.ScriptHidden(full, hidden)
    hidden = hidden or db().guildRecruitHideScript
    if type(hidden) ~= "table" or next(hidden) == nil then return false end
    for s in pairs(Guild.NameScripts((Guild.Split(full)))) do
        if hidden[s] then return true end
    end
    return false
end

-- Candidates to show: players not messaged yet (here first, then most
-- recently seen), then delayed invites ready for their click (ready = true;
-- off the list from the first click until then), below the new names so a
-- returning row never moves under the cursor while you whisper the next ones.
-- Runs on every redraw (each recruit click): the guild data, level range and
-- class filter are read once, not per player (each read is several game calls).
function Guild.Candidates()
    local out = {}
    local now = GetTime()
    local g = Guild.Data()
    local lo, hi = Guild.LevelRange()
    local hidden = db().guildRecruitHideClass or {}
    local anyHidden = next(hidden) ~= nil
    local scripts = db().guildRecruitHideScript
    local byScript = 0
    for full, c in pairs(candidates) do
        local level, classFile = c.level, c.classFile
        if c.confirmed and (type(level) ~= "number" or (level >= lo and level <= hi))
            and (classFile and not hidden[classFile] or (not classFile and not anyHidden))
            and not Guild.Blocked(full, g) then
            if Guild.ScriptHidden(full, scripts) then
                byScript = byScript + 1
            else
                c.here = c.src ~= "who" and now - c.last <= LIVE_SECONDS
                out[#out + 1] = c
            end
        end
    end
    Guild.scriptHidden = byScript   -- shown on the Recruit tab's alphabet card
    if g then
        for full, w in pairs(waiting) do
            local r = g.recruits[full]
            if not r or r.status ~= "inviting" or g.members[full] then
                waiting[full] = nil
            elseif now >= w.at then
                local c = candidates[full]
                out[#out + 1] = { full = full, name = r.name or Guild.Short(full), classFile = r.classFile, level = r.level,
                    race = r.race, zone = r.zone, src = c and c.src or r.src or "?", last = c and c.last or now,
                    here = c ~= nil and c.src ~= "who" and now - c.last <= LIVE_SECONDS, ready = true,
                    why = w.why, since = w.since, at = w.at }
            end
        end
    end
    table.sort(out, function(a, b)
        if (a.ready == true) ~= (b.ready == true) then return b.ready == true end
        -- The invite queue: oldest first, the order the next invite takes.
        if a.ready and a.at ~= b.at then return a.at < b.at end
        if a.here ~= b.here then return a.here end
        if a.last ~= b.last then return a.last > b.last end
        return a.full < b.full
    end)
    return out
end

-- After a guild action (invite, status, forget, /who): the cached lists are
-- rebuilt and only the guild windows redraw. ns.Refresh would redraw every
-- module and the settings page, a visible hitch on each recruit click.
function Guild.Changed()
    ns.Data.Bump("guild")
    local UI = ns.GuildUI
    if not UI then return end
    if UI.IsShown() then
        UI.Refresh()
    else
        UI.UpdateNotice()
        UI.RefreshMini()
    end
end

local AddLine   -- defined with the conversations below
-- Replies sent this session whose echo has not come yet: [full] = { { text,
-- t (GetTime), lost } }. Not saved: after a reload the echo would never match.
local outgoing = {}
local OUTGOING_WAIT = 60       -- a reply with no echo by then leaves the list (GetTime)
local LOST_SHOWN = 300         -- a dropped reply stays marked this long (GetTime)
---------------------------------------------------------------------------
-- Inviting (one click = one whisper + one invite to one player)
---------------------------------------------------------------------------
local Outbox = ns.Outbox
local queueNoticed = -math.huge  -- last "whispers held back" notice (GetTime)
local OpenerWanted, OpenerSent

-- An opener the game's throttle dropped (Outbox guesses which): the recruit
-- gets "no message" back, to send later with a click.
local function OpenerLost(full)
    return function(e)
        local r = Recruit(full)
        if r and r.whisper == e.text then
            Thaw(r)     -- its chat list is changed in place
            for i = #(r.chat or {}), 1, -1 do
                local line = r.chat[i]
                if line.me and line.text == e.text then table.remove(r.chat, i) break end
            end
            r.whisper, r.echo, r.echoT, r.unsent = nil, nil, nil, e.text
        end
        return true
    end
end

-- The game echoed an opener (Outbox onEcho): the one proof it went out.
-- Also an opener counted as dropped by the throttle that went out after all.
function Cold.OpenerEchoed(full)
    return function(e)
        local r = Recruit(full)
        if r and (r.whisper == e.text or r.unsent == e.text) then
            r.sentOk = time()
            ns.Data.Bump("guild.replies")
            Guild.Changed()
        end
    end
end

-- A queued opener still goes unless the recruit was forgotten or skipped,
-- sent it by hand meanwhile, or the invite did not land (declined, in a
-- guild, not found).
local OPENER_DROP = { declined = true, guilded = true, notfound = true, skipped = true }
OpenerWanted = function(full, text)
    local r = Recruit(full)
    return r ~= nil and r.unsent == text and not OPENER_DROP[r.status]
end

local inInvite = false   -- Guild.Invite redraws once itself

OpenerSent = function(full, text)
    local r = Recruit(full)
    if not r then return end
    r.whisper, r.unsent, r.sentOk = text, nil, nil      -- goes out now: its own echo marks it
    -- Kept now, not from the game's echo (its name form may differ); the
    -- echo of this one line is skipped once when it comes.
    local now = time()
    AddLine(r, text, true, now)
    r.echo, r.echoT = text, now
    lastSend = GetTime()
    if not inInvite then Guild.Changed() end
end

-- The invite went out: the recruit counts as invited from now. The call
-- returning is not delivery: ack = false until the game says "You have
-- invited X" (Guild.InviteCheck).
local function InviteSent(full)
    local r = Recruit(full)
    if not r then return end
    local now = time()
    r.invited, r.t, r.status, r.ack = now, now, "invited", false
    r.invites = (r.invites or 0) + 1
    lastSend = GetTime()
    if not inInvite then Guild.Changed() end
end

local function InviteFailed(full)
    local r = Recruit(full)
    if r and r.status == "inviting" then r.status, r.t = "uninvited", time() end
    ns.Print("the game did not accept the invite for " .. Target(full) .. ".")
    if not inInvite then Guild.Changed() end
end

-- The invite queue: waiting[full] = { at, why, since } for every invite
-- still to send after its opener went out. Ready at `at` (oldest first);
-- `why` says how it got there, for the row's tooltip:
--   "delay"     delayed invite: INVITE_DELAY after the opener, to read it
--   "inclick"   the invite did not go in the click that sent the opener
--   "failed"    the game did not accept the invite call
--   "blocked"   the game blocked it (a Hands Free click it does not count)
--   "nowhisper" the opener could not go, so the invite need not wait for it
--   "reload"    left from before a reload (the invite never went)
-- The game takes a guild invite only inside a click or key press, so a
-- queued invite never goes on its own: each accepted input sends one.
local inviteWhy = {}   -- [full] = why, for an invite that waits for its queued opener (session only)
-- A refused invite call may still have reached the player (a refusal of
-- another call in the same click, or one the game raised after sending):
-- one that seems blocked waits BLOCK_ACK_WAIT for the game's "You have
-- invited X" before it is ready again, and no player gets more than
-- MAX_UNCONFIRMED calls within ACK_WAIT without that line.
-- One table: the file's chunk is near Lua 5.1's 200 locals.
local Calls = { BLOCK_ACK_WAIT = 3, MAX_UNCONFIRMED = 2,
    list = {} }        -- [full] = { GetTime of each invite call the game did not confirm yet } (session only)

local function MarkReady(full, delay, why)
    local r = Recruit(full)
    if not r or r.status ~= "inviting" then return end
    waiting[full] = { at = GetTime() + (delay or 0), why = why or inviteWhy[full] or "delay", since = GetTime() }
    inviteWhy[full] = nil
end

-- The invite did not go in this click: it waits in the queue, ready once
-- the opener is out (at once when it already is or there is none; delay:
-- not before then).
local function InviteLater(full, why, delay)
    local r = Recruit(full)
    if not r then return end
    r.status, r.t = "inviting", time()
    local w = waiting[full]
    if w then
        w.why, w.since = why, GetTime()
        if delay then w.at, w.shown = math.max(w.at, GetTime() + delay), nil end
    elseif type(r.unsent) == "string" and Outbox.IsQueued(Target(full), r.unsent) then
        inviteWhy[full] = why
    else
        MarkReady(full, delay or 0, why)
    end
end

-- Invite calls to this player within ACK_WAIT that the game has not confirmed.
function Calls.Unconfirmed(full)
    local list = Calls.list[full]
    if not list then return 0 end
    local now = GetTime()
    for i = #list, 1, -1 do
        if now - list[i] >= ACK_WAIT then table.remove(list, i) end
    end
    if #list == 0 then Calls.list[full] = nil return 0 end
    return #list
end
Guild.UnconfirmedCalls = Calls.Unconfirmed

function Calls.Add(full)
    Calls.list[full] = Calls.list[full] or {}
    table.insert(Calls.list[full], GetTime())
end

-- The game confirmed an invite this session counted as not sent (blocked,
-- or not taken): it went. Out of the queue and counted once, never sent again.
function Calls.Went(full)
    local r = Recruit(full)
    if not r or r.status ~= "inviting" then return false end
    waiting[full], inviteWhy[full] = nil, nil
    local now = time()
    r.invited, r.t, r.status = now, now, "invited"
    r.invites = (r.invites or 0) + 1
    return true
end

-- Why this player's invite waits: why, seconds since, seconds until ready
-- (nil when no invite waits). "message" = its opener is still queued.
function Guild.InviteWhy(full)
    local w = waiting[full]
    if w then return w.why, GetTime() - (w.since or GetTime()), math.max(0, w.at - GetTime()) end
    if inviteWhy[full] then return "message", 0, nil end
end

-- The second click may send the invite.
function Guild.InviteReady(full)
    local r, w = Recruit(full), waiting[full]
    return r ~= nil and r.status == "inviting" and w ~= nil and GetTime() >= w.at
end

local function QueueOpener(full, target, text, delayed)
    return Outbox.Whisper(text, target, {
        queue = true, label = Guild.Short(full), onLost = OpenerLost(full), onEcho = Cold.OpenerEchoed(full),
        still = function() return OpenerWanted(full, text) end,
        -- The invite waits for this (delayed invite, or the same-click invite
        -- did not go); MarkReady does nothing once it went.
        onSent = function()
            OpenerSent(full, text)
            MarkReady(full, delayed and INVITE_DELAY or 0)
        end,
        -- The game refused the whisper: the invite need not wait for it.
        onDropped = function(why)
            if why == "failed" then MarkReady(full, 0, "nowhisper") end
        end,
    })
end

-- The opener is waiting in the Outbox queue (not "no message" yet).
function Guild.OpenerQueued(full)
    local r = Recruit(full)
    return r ~= nil and type(r.unsent) == "string" and Outbox.IsQueued(Target(full), r.unsent)
end

-- Delayed invite: seconds until this recruit can be invited (0 = now; nil
-- when no invite waits or its opener is still queued).
function Guild.InviteIn(full)
    local r, w = Recruit(full), waiting[full]
    if not r or r.status ~= "inviting" or not w then return nil end
    return math.max(0, w.at - GetTime())
end

-- Delayed invites ready for their click.
function Guild.InvitesReady()
    local n = 0
    for full in pairs(waiting) do
        if Guild.InviteReady(full) then n = n + 1 end
    end
    return n
end

-- Did the game confirm the last invite? "confirmed" (it said "You have
-- invited X"), "waiting" (sent less than ACK_WAIT ago), "unconfirmed" (no
-- such line: it may not have reached them), or nil (no invite out, an answer
-- came, sent before this check existed, or this client never shows the line).
function Guild.InviteCheck(r)
    if not r or r.status ~= "invited" or r.ack == nil then return nil end
    if r.ack then return "confirmed" end
    if not db().guildAckSeen then return nil end
    if time() - (r.invited or 0) < ACK_WAIT then return "waiting" end
    return "unconfirmed"
end

-- Your invites since `since` (time()), counted: sent, confirmed, waiting,
-- unconfirmed (names), answered (declined / in a guild / elsewhere / offline),
-- joined; plus what is still queued and the unmatched system lines.
function Guild.Check(since)
    since = since or (time() - 3600)
    local me = MyCharName()
    local out = { sent = 0, confirmed = 0, waiting = 0, unconfirmed = {}, answered = 0, joined = 0, open = 0,
        inviting = 0, asked = 0, ackSeen = db().guildAckSeen == true, unmatched = unmatched,
        queued = Outbox.Pending(), invitesReady = Guild.InvitesReady() }
    for _, x in ipairs(Guild.Recruits()) do
        local r = x.r
        if r.invited and r.invited >= since and (r.by == nil or r.by == me) then
            if r.status == "inviting" then
                out.inviting = out.inviting + 1
            elseif r.status == "asked" then
                out.asked = out.asked + 1
            elseif r.status ~= "uninvited" and r.status ~= "skipped" then
                out.sent = out.sent + 1
                local check = Guild.InviteCheck(r)
                if r.ack then out.confirmed = out.confirmed + 1 end
                if check == "waiting" then out.waiting = out.waiting + 1 end
                if check == "unconfirmed" then out.unconfirmed[#out.unconfirmed + 1] = x.full end
                if ANSWERS[r.status] then out.answered = out.answered + 1 end
                if r.status == "joined" then out.joined = out.joined + 1 end
                if r.status == "invited" then out.open = out.open + 1 end
            end
        end
    end
    return out
end

-- The lines of the invite check, plain text: the report window shows them all.
function Guild.CheckLines()
    local c = Guild.Check()
    local lines = { ns.TITLE .. " guild check, " .. tostring(ns.VERSION) .. ", " .. date("%Y-%m-%d %H:%M:%S", time()), "" }
    lines[#lines + 1] = string.format("invites in the last hour: %d sent, %d confirmed by the game, %d answered (declined / offline / in a guild), %d joined, %d still open.",
        c.sent, c.confirmed, c.answered, c.joined, c.open)
    if Guild.WhisperFirst or c.asked > 0 then
        lines[#lines + 1] = string.format("%d asked in the last hour (messaged, waiting for you to type /ginvite once they answer).", c.asked)
    end
    if c.inviting > 0 or c.queued > 0 or c.invitesReady > 0 then
        lines[#lines + 1] = string.format("on the way: %d messages waiting, %d invites ready for your click.", c.queued, c.invitesReady)
    end
    if not c.ackSeen then
        lines[#lines + 1] = "the game has not shown " .. ns.NAME .. " a \"You have invited ...\" line yet, so delivery cannot be checked on this client."
    elseif #c.unconfirmed > 0 then
        lines[#lines + 1] = string.format("%d invites the game never confirmed (may not have reached them; click their row in Invited to invite again):", #c.unconfirmed)
        for _, full in ipairs(c.unconfirmed) do lines[#lines + 1] = "  " .. Guild.Short(full) end
    elseif c.sent > 0 then
        lines[#lines + 1] = "every invite the game could confirm was confirmed."
    end
    if #c.unmatched > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "game lines right after a send that " .. ns.NAME .. " did not recognize (please report them):"
        for _, e in ipairs(c.unmatched) do lines[#lines + 1] = "  " .. date("%H:%M:%S", e.t) .. "  " .. e.text end
    end
    return lines
end

-- "/talod guild check": the report of the last hour in the shared report window.
function Guild.ShowCheck()
    local lines = Guild.CheckLines()
    if ns.Probe and ns.Probe.ShowText then
        ns.Probe.ShowText(table.concat(lines, "\n"))
    else
        for _, line in ipairs(lines) do if line ~= "" then ns.Print(line) end end
    end
end

-- The guild invite, in the caller's click (the game blocks it anywhere else).
-- later: when the game does not take it, it waits in the invite queue
-- instead of the player counting as not invited. Returns sent, why.
local function InviteNow(full, target, info, later)
    -- Calls that may have reached them already (the game confirmed none):
    -- one more would be the third invite they see. Counted as sent instead.
    if Calls.Unconfirmed(full) >= Calls.MAX_UNCONFIRMED then
        local r = Recruit(full)
        if r and r.status == "inviting" then
            waiting[full], inviteWhy[full] = nil, nil
            r.status, r.t, r.ack = "invited", time(), false
            r.invites = math.max(r.invites or 0, 1)
        end
        ns.Print(string.format("the game was asked to invite %s %d times in the last minute and confirmed none, so it is not asked again "
            .. "(the invite may have reached them). If they did not get it, invite again from the Invited tab in a minute.",
            Guild.Short(full), Calls.MAX_UNCONFIRMED))
        if not inInvite then Guild.Changed() end
        return false, "limit"
    end
    local invited, why = Outbox.GuildInvite(target)
    if not invited then
        -- A double click while the client lags: the first one went.
        if why == "repeat" then return false, why end
        if later then InviteLater(full, "failed") else InviteFailed(full) end
        return false, why
    end
    Calls.Add(full)
    local r = Recruit(full, true, info)
    r.by = MyCharName()
    r.first = r.first or time()
    waiting[full] = nil
    inInvite = true
    InviteSent(full)
    inInvite = false
    Guild.Changed()
    return true
end

-- Called only from a click on a recruit row or a typed command, never from
-- a timer or an event. With delayed invite on (guildDelayedInvite): the
-- first click sends the opener (or queues it behind
-- the others when the game's pace is full) and takes the player off the
-- list; INVITE_DELAY after it went out they are back, marked, and the second
-- click sends the invite. Off: the opener and the invite in one click.
-- Without an opener the invite goes at once. Returns true when the invite
-- went out or the opener is on its way.
-- noWhisper: invite only (the Replies tab: you are already talking).
function Guild.Invite(full, info, noWhisper)
    if type(full) ~= "string" then return false end
    if not Guild.Mine() then
        ns.Print("you are not in a guild.")
        return false
    end
    if not Guild.Can("invite") then
        ns.Print("your guild rank cannot invite players.")
        return false
    end
    if Guild.RealmWait() then return false end
    -- A name found while the game gave no realm gets it now (one record per player).
    info = info or candidates[full]
    full = Guild.Canon(full) or full
    if MemberOfMine(full) then
        ns.Print(Guild.Short(full) .. " is already in your guild.")
        return false
    end
    info = info or candidates[full]
    local old = Recruit(full)
    local target = Target(full)
    if Guild.WhisperFirst then return Guild.AskOnly(full, info, old, target, noWhisper) end
    -- The second click of a delayed invite: the invite alone, once its time came.
    if old and old.status == "inviting" then
        if not Guild.InviteReady(full) then return false end
        return InviteNow(full, target, info)
    end
    if old and old.invited and old.status ~= "uninvited" and time() - old.invited < INVITE_GUARD then return false end
    -- The invite that followed the opener did not go: invite only.
    if old and old.status == "uninvited" and old.whisper and not old.unsent then noWhisper = true end
    local wantWhisper = db().guildWhisper and not noWhisper
    local text = wantWhisper and Guild.FormatMessage(Guild.CurrentMessage(), info or old or { full = full }) or ""
    local now = time()
    if text == "" then
        local sent = InviteNow(full, target, info)
        if sent then
            local r = Recruit(full)
            r.whisper, r.unsent = nil, nil
        end
        return sent
    end
    local delayed = db().guildDelayedInvite ~= false
    local r = Recruit(full, true, info)
    -- "inviting": the opener is out or queued, the invite still to send.
    -- invited is set now so their reply is kept; it moves to the invite's time.
    r.invited, r.t, r.status = now, now, "inviting"
    r.whisper, r.unsent, r.sentOk = nil, text, nil      -- a new opener: the last one's echo is not its
    r.by = MyCharName()
    r.first = r.first or now
    inInvite = true
    local ok, how = QueueOpener(full, target, text, delayed)
    inInvite = false
    if ok and how == "queued" and GetTime() - queueNoticed > 30 then
        queueNoticed = GetTime()
        ns.Print(string.format("your messages are queued (%d waiting, the game sends about one a second); ", Outbox.Pending())
            .. (delayed and string.format("each player is back on the list to invite %d s after their message.", INVITE_DELAY)
                or "the invites went already, the messages follow."))
    elseif not ok and how == "repeat" and not Outbox.IsQueued(target, text) then
        -- The same opener went out seconds ago.
        r.whisper, r.unsent = text, nil
    end
    if not delayed then
        -- Delayed invite off: the invite tries this same click. When the
        -- game does not take it, it waits in the queue and is ready once the
        -- opener is out; the next accepted click or key sends it.
        local sent, why = InviteNow(full, target, info, true)
        if why == "limit" then
            Guild.Changed()
            return true
        end
        if not sent and why == "repeat" then
            -- The same invite went seconds ago (a double click): it counts.
            inInvite = true
            InviteSent(full)
            inInvite = false
            sent = true
        end
        if not sent and r.status == "inviting" and not waiting[full] and not inviteWhy[full] then InviteLater(full, "inclick") end
        Guild.Changed()
        return true
    end
    if not ok and not Outbox.IsQueued(target, text) then MarkReady(full, how == "repeat" and INVITE_DELAY or 0) end
    Guild.Changed()
    return true
end

-- Whisper-first (Forever): the click sends the opener only and the player is
-- "asked": off the list like an invited one, the invite is the /ginvite the
-- player types once they answer. invited keeps "when they were first
-- contacted" (replies, recruiters and the seal read it); invites is not
-- raised and ack stays nil until the game says "You have invited X".
-- With no message to send nothing is recorded: there is nothing to ask with.
function Guild.AskOnly(full, info, old, target, noWhisper)
    if old and old.status == "joined" then return false end
    -- Back on the list after the re-invite days: they may be asked again.
    if old and (old.status == "asked" or old.status == "invited")
        and time() - (tonumber(old.t) or 0) < (db().guildReinviteDays or 7) * 86400 then
        return false
    end
    if old and old.invited and old.status ~= "uninvited" and time() - old.invited < INVITE_GUARD then return false end
    local text = (db().guildWhisper and not noWhisper)
        and Guild.FormatMessage(Guild.CurrentMessage(), info or old or { full = full }) or ""
    if text == "" then
        ns.Print(string.format("this client takes a guild invite only typed: type %s.", Guild.InviteCommand(full)))
        return false
    end
    local now = time()
    local r = Recruit(full, true, info)
    r.invited, r.t, r.status, r.ack = now, now, "asked", nil
    r.whisper, r.unsent, r.sentOk = nil, text, nil      -- a new opener: the last one's echo is not its
    r.by = MyCharName()
    r.first = r.first or now
    inInvite = true
    local ok, how = QueueOpener(full, target, text, false)
    inInvite = false
    if ok and how == "queued" and GetTime() - queueNoticed > 30 then
        queueNoticed = GetTime()
        ns.Print(string.format("your messages are queued (%d waiting, the game sends about one a second).", Outbox.Pending()))
    elseif not ok and how == "repeat" and not Outbox.IsQueued(target, text) then
        -- The same opener went out seconds ago.
        r.whisper, r.unsent = text, nil
    end
    Guild.Changed()
    return true
end

-- What to type to invite this player (the game takes no invite from addons).
function Guild.InviteCommand(full)
    return "/ginvite " .. Target(full)
end

-- Whisper-first: one opener to the next player on the list. Called only from a
-- click or key press (the Next whisper button, the recruit key, Hands Free).
-- Returns who, or nil.
function Guild.AskNext()
    if not (Guild.Mine() and Guild.Can("invite")) then return nil end
    local tries = 0
    for _, c in ipairs(Guild.Candidates()) do
        tries = tries + 1
        if Guild.Invite(c.full, c) then return c.full end
        if tries >= 3 then break end
    end
end

-- Called only from a click on a "no message" / "message queued" row in the
-- Invited tab: the opener that was dropped or still waits, one whisper now.
-- Returns ok, why ("held", "repeat", "none").
function Guild.SendOpener(full)
    if not (Guild.Mine() and Guild.Can("invite")) then return false, "rank" end
    local r = Recruit(full)
    if not r or type(r.unsent) ~= "string" then return false, "none" end
    local text = r.unsent
    local target = Target(full)
    if Outbox.Hold() > 0 then return false, "held" end
    -- Still in the queue: this click sends it now instead.
    Outbox.Unqueue(target, text)
    local ok, why = Outbox.Whisper(text, target, { label = Guild.Short(full), onLost = OpenerLost(full),
        onEcho = Cold.OpenerEchoed(full) })
    if not ok then return false, why end
    local now = time()
    r.whisper, r.unsent, r.sentOk = text, nil, nil      -- goes out now: its own echo marks it
    AddLine(r, text, true, now)
    r.echo, r.echoT = text, now
    -- Delayed invite: they are back to click INVITE_DELAY after this one.
    if r.status == "inviting" then MarkReady(full, INVITE_DELAY) end
    Guild.Changed()
    return true
end

-- While the game's throttle holds, invites still go; their openers wait.
Outbox.OnHold(function()
    queueNoticed = GetTime()
    if Guild.Mine() then
        return "Your messages wait and go after the pause" .. (db().guildDelayedInvite ~= false
            and string.format("; each player is back on the list to invite %d s after their message.", INVITE_DELAY)
            or "; the invites go with your clicks.")
    end
end)

-- Right-click on a candidate: never offer them again (until forgotten).
function Guild.Skip(full)
    local r = Recruit(full, true, candidates[full])
    if not r then return end
    r.status, r.t = "skipped", time()
    Guild.Changed()
end

-- The Replies tab's "Said no": they turned you down in a whisper. Never
-- offered again (like a skip): a delayed invite waiting for its click and a
-- queued opener are dropped. on = false takes it back to the status and time
-- (r.t) before; what was dropped is not sent or queued again, since nothing
-- is ever sent on its own ("inviting" becomes "not invited": its wait is
-- gone, a click invites). The time before is kept in noT while the record is
-- live; a record packed cold leaves noT out and takes the time of the undo.
-- auto: marked from a clear no in their whisper (Guild.AutoNo), not by you.
-- saidNo keeps its shape (a time): negative for an auto mark, so a version
-- that does not know the difference still reads "said no".
function Guild.SaidNo(full, on, auto)
    local r = Recruit(full)
    if not r then return false end
    -- The invite a no took off the queue, this session (undo puts it back).
    Cold.droppedWait = Cold.droppedWait or {}
    if on == false then
        if not r.saidNo then return false end
        local before = r.noFrom
        local w = Cold.droppedWait[full]
        Cold.droppedWait[full] = nil
        if before == "inviting" then
            -- Back to the exact status: the invite waits for its click again
            -- (as after a /reload when the opener is out), else not invited.
            if not w and r.whisper and not r.unsent then w = { at = 0, why = "reload", since = 0 } end
            if w then waiting[full] = w else before = "uninvited" end
        end
        r.status = before or "uninvited"
        r.t, r.saidNo, r.noFrom, r.noT = tonumber(r.noT) or time(), nil, nil, nil
    elseif not r.saidNo then
        r.noFrom, r.noT = r.status, r.t
        r.status, r.t, r.saidNo = "skipped", time(), auto and -time() or time()
        Cold.droppedWait[full] = waiting[full]
        waiting[full] = nil
    end
    Guild.Changed()
    return true
end

-- Marked declined from a clear no in their whisper (not by you).
function Guild.AutoNo(r)
    return r ~= nil and type(r.saidNo) == "number" and r.saidNo < 0
end

-- A block: its locals end with it (Lua 5.1 allows 200 in the file's chunk).
do
    -- Statuses a clear no may close: whispered, no invite sent or confirmed
    -- (r.invites counts invites that went out, r.ack the game's "You have invited").
    local AUTO_NO_FROM = { asked = true, uninvited = true, inviting = true }

    -- A clear no just came in (Guild.LineKind "declined"): with guildAutoNo on,
    -- the player is marked declined (auto). Only for their first reply to
    -- your opener, with nothing typed by you since (a "nope" to your own
    -- follow-up question is a reply). A bare "no" / "nope" counts only when
    -- the opener's last question asks whether they want to join (the default
    -- "Want an invite?"); after any other question ("Are you in a guild?")
    -- "no" may mean yes, so it stays a reply (Guild.AsksToJoin). Never when they
    -- were invited or joined, are in your guild, were marked already, or
    -- said anything that sounded like a yes before. Sends nothing; runs only
    -- from their whisper.
    function Guild.MarkClearNo(r, full)
        if db().guildAutoNo == false or r.saidNo or r.ack or (tonumber(r.invites) or 0) > 0 or not AUTO_NO_FROM[r.status] then return false end
        if MemberOfMine(full) then return false end
        local chat = r.chat or {}
        local n = #chat
        local line, opener = chat[n], chat[n - 1]
        if not line or line.me or not opener or not opener.me or type(r.whisper) ~= "string"
            or not Guild.SameWhisper(r.whisper, opener.text) then
            return false
        end
        if Guild.LineKind(r, n, full) ~= "declined" then return false end
        -- "no" / "im good" answer the opener's last question: a no only when
        -- that asks about joining ("How are you?" "im good" is a reply).
        if (Guild.BareNo(line.text) or Guild.FineNo(line.text)) and not Guild.AsksToJoin(r.whisper) then return false end
        for i = 1, n - 1 do
            local c = chat[i]
            if not c.me and (Guild.LineKind(r, i, full) == "invite" or Guild.YesForNo(c.text)) then return false end
        end
        return Guild.SaidNo(full, true, true)
    end
end

-- Drops a recruit record, so the player can show up as a candidate again.
function Guild.Forget(full)
    local g = Guild.Data()
    if g then
        g.recruits[full] = nil
        if g.cold[full] ~= nil then Cold.Set(g, full, nil) end
    end
    ns.Data.Bump("guild.replies")
    Guild.Changed()
end

-- Every live recruit record (the cold ones are Guild.ColdNames), newest first.
-- A long recruiting run keeps thousands
-- (every player ever invited, so they are not offered again), and sorting
-- them all is one step the background work cannot pause in. Kept until the
-- guild data changes, then put in order starting from the last order: a
-- click moves one record, which is one pass instead of a full sort. The last
-- order is only a starting point; the result is always fully sorted.
-- Callers must not change it.
local RECRUITS_MAX_AGE = 10     -- seconds; writes that skip Guild.Changed show by then
local FULL_SORT_OVER = 8        -- records out of place before a plain sort is cheaper
local lastOrder = {}
local function NewerFirst(a, b) return (a.r.t or 0) > (b.r.t or 0) end

-- Newest first, ties in their earlier order. Sorted as fixed-width text so
-- the sort runs without a Lua call per comparison (thousands of records
-- after login were one long step).
local function SortNewest(out)
    local keys, byKey = {}, {}
    for i, x in ipairs(out) do
        Step(i)
        local k = string.format("%012.0f%07d", 1e11 - (tonumber(x.r.t) or 0), i)
        keys[i], byKey[k] = k, x
    end
    table.sort(keys)
    for i, k in ipairs(keys) do out[i] = byKey[k] end
end

local function BuildRecruits(g)
    local out, moved, total = {}, 0, 0
    for _ in pairs(g.recruits) do total = total + 1 end
    for i, x in ipairs(lastOrder) do
        Step(i)
        local r = g.recruits[x.full]
        if r then out[#out + 1] = r == x.r and x or { full = x.full, r = r } end
    end
    -- New records (names are unique keys: a count short of the total).
    if #out < total then
        local seen = {}
        for _, x in ipairs(out) do seen[x.full] = true end
        for full, r in pairs(g.recruits) do
            if not seen[full] then
                out[#out + 1] = { full = full, r = r }
                moved = moved + 1
            end
        end
    end
    for i = 2, #out do
        if NewerFirst(out[i], out[i - 1]) then moved = moved + 1 end
    end
    if moved > FULL_SORT_OVER then
        SortNewest(out)
    elseif moved > 0 then
        -- Insertion sort: linear on a list that is nearly in order.
        for i = 2, #out do
            local x = out[i]
            local j = i - 1
            while j >= 1 and NewerFirst(x, out[j]) do
                out[j + 1] = out[j]
                j = j - 1
            end
            out[j + 1] = x
        end
    end
    lastOrder = out
    return out
end

function Guild.Recruits()
    local g = Guild.Data()
    if not g then return {} end
    return ns.Data.Memo("guild:recruits", ns.Data.Key("guild") .. "|" .. tostring(g), function()
        return BuildRecruits(g)
    end, RECRUITS_MAX_AGE)
end

-- The names of the cold records, newest first (by t): kept until a record
-- goes cold. A record made live or forgotten since stays in the array:
-- readers skip a name that is no longer in g.cold. Callers must not change it.
function Guild.ColdNames()
    local g = Guild.Data()
    if not g then return {} end
    return ns.Data.Memo("guild:coldnames", tostring(g) .. "|" .. (Cold.added[g] or 0), function()
        local names = Cold.Names(g)
        -- Sorted as numbers (newest first, ties in array order): a number per
        -- record sorts in a few milliseconds where a text key took tens, and
        -- the sort itself cannot pause. 4e9 - t keeps the key under 2^53 with
        -- the index in the low digits.
        local keys, byKey = {}, {}
        for i, full in ipairs(names) do
            Step(i)
            local t = tonumber(Unp(Cold.Raw(g.cold[full], 2) or "")) or 0
            local k = (4e9 - math.min(t, 4e9)) * 1e6 + i
            keys[i], byKey[k] = k, full
        end
        table.sort(keys)
        for i, k in ipairs(keys) do names[i] = byKey[k] end
        return names
    end)
end

---------------------------------------------------------------------------
-- /who (one search per click)
---------------------------------------------------------------------------
local function WhoAPI()
    local F = C_FriendList
    if type(F) == "table" and type(F.SendWho) == "function" then return F.SendWho, F.GetNumWhoResults, F.GetWhoInfo end
    if type(SendWho) == "function" then return SendWho, GetNumWhoResults, GetWhoInfo end
end

-- The highest level a character can reach on this client, from the game
-- (the WoW Forever beta stops at 30, Classic Era at 60).
function Guild.MaxLevel()
    local fn = GetMaxPlayerLevel or GetMaxLevelForPlayerExpansion
    local n = type(fn) == "function" and S.Call(fn) or nil
    return (type(n) == "number" and n > 0) and n or 60
end

-- Your recruit level filter, capped at the game's top level.
function Guild.LevelRange()
    local cap = Guild.MaxLevel()
    local lo = math.max(1, math.min(db().guildRecruitMinLevel or 1, cap))
    local hi = math.max(lo, math.min(db().guildRecruitMaxLevel or cap, cap))
    return lo, hi, cap
end

-- /who answers stop at about 50 players. A click searches the whole level
-- range; only when that answer is full do the next clicks search smaller
-- ranges (a full small range is split again), then it goes back to the
-- whole range. whoPlan lives for the session.
local whoPlan
local WHO_FULL = 49
local WHO_COOLDOWN = 5       -- the game refuses a /who sooner than ~3 s after the last one; 2 s of margin
local lastWho = -math.huge

local function SplitRange(lo, hi)
    local span = hi - lo + 1
    if span < 2 then return {} end
    local parts = math.max(2, math.ceil(span / 10))
    local size = math.ceil(span / parts)
    local out = {}
    for from = lo, hi, size do out[#out + 1] = { from, math.min(hi, from + size - 1) } end
    return out
end

local function WhoZone()
    local zone = db().guildWhoZone and GetZoneText and S.Call(GetZoneText)
    return (type(zone) == "string" and zone ~= "") and zone or nil
end

-- Seconds until the next /who may go out (0: now).
function Guild.WhoWait()
    return math.max(0, WHO_COOLDOWN - (GetTime() - lastWho))
end

-- The next search: true, its /who text, levels from and to, zone, and
-- (step, steps) while a full answer is being split.
function Guild.NextWho()
    local lo, hi = Guild.LevelRange()
    local zone = WhoZone()
    local key = lo .. ":" .. hi .. ":" .. tostring(zone)
    local from, to, step, steps = lo, hi, nil, nil
    if whoPlan and whoPlan.key == key and whoPlan.list[whoPlan.i] then
        from, to = whoPlan.list[whoPlan.i][1], whoPlan.list[whoPlan.i][2]
        step, steps = whoPlan.i, #whoPlan.list
    end
    local text = from .. "-" .. to
    if zone then text = 'z-"' .. zone .. '" ' .. text end
    return true, text, from, to, zone, step, steps
end

-- TALOD's own /who keeps the game's who window shut, narrowly: only the
-- Social window (FriendsFrame), only when it was shut before our search,
-- only when it opens with its Who tab showing in the same moment as our
-- answer (WHO_LIST_UPDATE), and only out of combat, with the game's
-- HideUIPanel for a registered UI panel (never a plain Hide), one frame
-- later (never inside the game's own show). A window opened any other way (a
-- key, a click, a /who you type, before our answer or after it) is never
-- closed: such a show ends the hold. The hold ends at our answer's first
-- frame, or HOLD_MAX seconds after the search (a dropped /who). The group
-- finder (PVEFrame, LFGParentFrame) is never touched (its taint matters most).
-- The game's "send /who results to the window" switch is left as it is:
-- off, small answers go to chat, where TALOD cannot read them.
-- No send origin is used: whether C_FriendList.SendWho's origin argument
-- keeps the window shut is not known on either client, and unknown is never
-- relied on. [VERIFY] in game, Social window shut: /run C_FriendList.SendWho(
-- "1-10", Enum.SocialWhoOrigin and Enum.SocialWhoOrigin.Unknown); if no
-- window opens on either client, this hold is not needed for that call.
-- [VERIFY] on Forever: which window shows /who results (Guild.WhoFramesNote
-- in /talod probe). If the game shows them in the group finder
-- (LFGParentFrame) instead, that window is left open.
-- A block: its locals end with it (Lua 5.1 allows 200 in the file's chunk).
do
    local WHO_FRAME = "FriendsFrame"
    local WHO_TAB = "WhoFrame"      -- its Who tab: closed only while that tab shows
    local HOLD_MAX = 2              -- seconds after our search with no answer: the hold is over
    local GRACE = 0.3               -- a window shown this close to our answer opened for it
    local quiet                     -- { t, before, answered, shownAt, done, foreign }
    local last                      -- the last search's quiet, for the probe
    local hooked = false
    local ours = false              -- inside our own send
    local sendHooked = false
    local otherAt                   -- GetTime() of the last /who that was not ours
    local OTHER_BEFORE = 5          -- one sent this long before ours may still be unanswered

    -- Any other /who (the player typed one; the /who command goes through the
    -- same game function) sent shortly before ours or while ours waits: the
    -- answer that comes may be its, and an answer names no search, so it is
    -- never taken as ours (not read, its window never closed). Ours waits
    -- until its own answer comes or WHO_WAIT runs out, whatever the window
    -- does (already open, or opened by you: the window hold is over, the
    -- search is not).
    local function OnAnySend()
        if ours then return end
        otherAt = GetTime()
        if quiet and not quiet.answered and GetTime() - quiet.t <= WHO_WAIT then quiet.foreign = otherAt end
    end
    local function HookSends()
        if sendHooked or type(hooksecurefunc) ~= "function" then return end
        sendHooked = true
        if type(C_FriendList) == "table" and type(C_FriendList.SendWho) == "function" then
            pcall(hooksecurefunc, C_FriendList, "SendWho", OnAnySend)
        elseif type(SendWho) == "function" then
            pcall(hooksecurefunc, "SendWho", OnAnySend)
        end
    end
    local waiter                    -- a private frame: the close runs on its next OnUpdate

    local function InCombat()
        return (InCombatLockdown and InCombatLockdown()) or ns.InCombat()
    end

    local function Held()
        if not quiet or quiet.done then return false end
        local now = GetTime()
        if now - quiet.t > HOLD_MAX then return false end
        return not quiet.answered or now - quiet.answered <= GRACE
    end

    local function Done(q, note)
        q.done = true
        if note then q.note = note end
        if waiter then waiter:SetScript("OnUpdate", nil) end
    end

    -- One frame after the window showed: close it only when it opened for
    -- our answer, with its Who tab showing, out of combat, through the panel
    -- manager. Anything unsure leaves it open.
    local function Decide()
        local q = quiet
        if waiter then waiter:SetScript("OnUpdate", nil) end
        if not q or q.done or not q.shownAt then return end
        local f, tab = _G[WHO_FRAME], _G[WHO_TAB]
        if not (q.answered and math.abs(q.shownAt - q.answered) <= GRACE) then
            return Done(q, "opened by you, left open")
        end
        if type(f) ~= "table" or not f:IsShown() then return Done(q, "opened, already shut") end
        if not (type(tab) == "table" and type(tab.IsShown) == "function" and tab:IsShown()) then
            return Done(q, "opened on another tab, left open")
        end
        if InCombat() then return Done(q, "opened, left open (combat)") end
        if not (type(HideUIPanel) == "function" and type(UIPanelWindows) == "table" and UIPanelWindows[WHO_FRAME]) then
            return Done(q, "opened, left open (not a UI panel here)")
        end
        pcall(HideUIPanel, f)
        Done(q, f:IsShown() and "opened, the game kept it open" or "opened, closed again")
    end

    local function OnFrameShow()
        if not Held() or quiet.before or quiet.shownAt then return end
        quiet.shownAt = GetTime()
        if InCombat() then return Done(quiet, "opened, left open (combat)") end
        waiter = waiter or CreateFrame("Frame")
        waiter:SetScript("OnUpdate", Decide)
    end

    -- Sends our /who with the window held shut. Returns pcall's result.
    function Guild.QuietWho(send, text)
        quiet = { t = GetTime(), before = true }
        last = quiet
        local f = _G[WHO_FRAME]
        if type(f) == "table" and type(f.IsShown) == "function" then
            quiet.before = f:IsShown() and true or false
            if not hooked and type(f.HookScript) == "function" then
                hooked = true
                f:HookScript("OnShow", OnFrameShow)
            end
        end
        if quiet.before then Done(quiet, "already open, left alone") end
        HookSends()
        if otherAt and GetTime() - otherAt <= OTHER_BEFORE then quiet.foreign = otherAt end
        ours = true
        local ok = pcall(send, text)
        ours = false
        HookSends()
        if not ok then quiet = nil end
        return ok
    end

    -- Another search was sent since ours (its answer may be the one that came).
    function Guild.QuietWhoForeign() return quiet ~= nil and quiet.foreign ~= nil end

    -- Our answer came (WHO_LIST_UPDATE, and it fits our search): the window
    -- the game opens for it shows in this same moment; after that the hold is
    -- over. With another search sent since ours, it is never taken as ours.
    function Guild.QuietWhoAnswered()
        if quiet and not quiet.answered and not quiet.foreign then quiet.answered = GetTime() end
    end

    -- Hooked from the start, so a /who sent before our first one is seen.
    HookSends()

    -- For /talod probe: what happened to the window during the last TALOD /who.
    function Guild.WhoFramesNote()
        if not last then return "Guild /who window: no Recruit /who this session." end
        local exists = type(_G[WHO_FRAME]) == "table"
        return "Guild /who window, last Recruit /who: " .. WHO_FRAME .. " "
            .. (last.note or (last.shownAt and "opened") or "did not open") .. (exists and "" or " (it does not exist here)")
    end
end

-- Called only from a click or a typed command (the game also requires a
-- key press or click for /who).
function Guild.Who()
    local send = WhoAPI()
    if not send then
        ns.Print("/who is not available to addons on this client.")
        return false
    end
    if not Guild.Mine() then
        ns.Print("you are not in a guild.")
        return false
    end
    if Guild.WhoWait() > 0 then return false end
    local _, text, from, to, zone, step = Guild.NextWho()
    if not Guild.QuietWho(send, text) then
        ns.Print("the game did not accept the /who search.")
        return false
    end
    lastWho = GetTime()
    local lo, hi = Guild.LevelRange()
    whoPending = { t = GetTime(), text = text, from = from, to = to, split = step ~= nil, zone = zone,
        key = lo .. ":" .. hi .. ":" .. tostring(zone) }
    whoStatus = "searching " .. from .. "-" .. to .. (zone and (" in " .. zone) or "") .. "..."
    Guild.Changed()
    return true
end

-- One /who answer row: name, guild, level, race, classFile, zone (any may be nil).
local function WhoRow(info, i)
    local res = { pcall(info, i) }
    local t = res[1] and S.Value(res[2])
    if type(t) == "table" then
        return S.Value(t.fullName), S.Value(t.fullGuildName), S.Value(t.level), S.Value(t.raceStr), S.Value(t.filename), S.Value(t.area)
    elseif res[1] then
        -- Older global: name, guild, level, race, class, zone, classFile.
        return S.Value(res[2]), S.Value(res[3]), S.Value(res[4]), S.Value(res[5]), S.Value(res[8]), S.Value(res[7])
    end
end

-- New facts about a recruit (level, class, race, zone): true when one changed.
local function Freshen(r, f)
    local changed = false
    for _, k in ipairs({ "level", "classFile", "race", "zone" }) do
        local v = f[k]
        if v ~= nil and v ~= "" and (k ~= "level" or (type(v) == "number" and v > 0)) and r[k] ~= v then
            r[k], changed = v, true
        end
    end
    return changed
end

-- The answer to a conversation's look-up: only the one player asked for.
local function ReadLook(p)
    local _, count, info = WhoAPI()
    local n = count and S.Call(count) or 0
    local r = Recruit(p.full)
    for i = 1, n do
        local name, _, level, race, classFile, zone = WhoRow(info, i)
        if type(name) == "string" and r and (FromFull(name) == p.full or Guild.Short(FromFull(name)):lower() == Guild.Short(p.full):lower()) then
            if Freshen(r, { level = level, race = race, classFile = classFile, zone = zone }) then ns.Data.Bump("guild.replies") end
            break
        end
    end
    whoPending = nil
    Guild.Changed()
end

-- Whether a /who answer fits the search we sent: every row a level in its
-- range (and its zone when one was asked), or for a look-up the one name. An
-- answer with an unreadable level does not fit. No rows: nil (nothing to tell).
function Guild.WhoFits(p, rows)
    if #rows == 0 then return nil end
    for _, row in ipairs(rows) do
        if p.look then
            if type(row[1]) == "string" and (FromFull(row[1]) == p.full
                or Guild.Short(FromFull(row[1])):lower() == Guild.Short(p.full):lower()) then return true end
        else
            local level, zone = row[3], row[6]
            -- A level the game hides tells nothing (that row is skipped when read).
            if type(level) == "number" and (level < (p.from or 0) or level > (p.to or 1000)) then return false end
            -- The game matches a zone search by part of the name; a row with
            -- no readable zone is judged by its level alone.
            if p.zone and type(zone) == "string" and zone ~= "" then
                local a, b = zone:lower(), tostring(p.zone):lower()
                if not (a:find(b, 1, true) or b:find(a, 1, true)) then return false end
            end
        end
    end
    return not p.look
end

-- A /who answer while ours waits. Taken as ours only when no other /who was
-- sent shortly before ours or since, and when it fits our search; otherwise
-- it is left alone: not read as recruits, its window never closed (another
-- search sent: ours is given up, a click searches again).
local function ReadWho()
    if not whoPending or GetTime() - whoPending.t > WHO_WAIT then return end
    if Guild.QuietWhoForeign() then
        whoStatus = "your own /who ran at the same time: nothing read, search again"
        whoPending = nil
        Guild.Changed()
        return
    end
    local _, count, info = WhoAPI()
    local n = count and S.Call(count) or 0
    local rows = {}
    for i = 1, n do rows[i] = { WhoRow(info, i) } end
    local fits = Guild.WhoFits(whoPending, rows)
    if fits == false then return end
    -- No rows tell nothing; with no other search sent since ours, it is ours.
    Guild.QuietWhoAnswered()
    if whoPending.look then return ReadLook(whoPending) end
    local added, guilded = 0, 0
    local now = GetTime()
    for i = 1, n do
        local name, guild, level, race, classFile, zone = unpack(rows[i], 1, 6)
        -- A row whose level the game hides is skipped (unknown is never
        -- taken as a fit); the readable ones are read.
        if level ~= nil and type(name) == "string" and name ~= "" and type(guild) == "string" then
            local full = FromFull(name)
            if guild == "" then
                local cand = candidates[full] or { full = full, first = now, nilReads = 2 }
                candidates[full] = cand
                cand.name, cand.level, cand.race = Guild.Short(full), type(level) == "number" and level or cand.level, race or cand.race
                cand.classFile, cand.zone = classFile or cand.classFile, zone or cand.zone
                cand.last, cand.confirmed = now, true
                if cand.src ~= "plate" and cand.src ~= "target" and cand.src ~= "mouseover" then cand.src = "who" end
                added = added + 1
            else
                candidates[full] = nil
                guilded = guilded + 1
            end
        end
    end
    local p = whoPending
    local full = n >= WHO_FULL
    if not p.split then
        whoPlan = full and { key = p.key, list = SplitRange(p.from, p.to), i = 1 } or nil
        if whoPlan and #whoPlan.list == 0 then whoPlan = nil end
    elseif whoPlan and whoPlan.key == p.key then
        whoPlan.i = whoPlan.i + 1
        if full then
            -- Still full: its halves come next.
            for k, part in ipairs(SplitRange(p.from, p.to)) do table.insert(whoPlan.list, whoPlan.i + k - 1, part) end
        end
        if whoPlan.i > #whoPlan.list then whoPlan = nil end
    end
    local tail = ""
    if whoPlan then
        local nxt = whoPlan.list[whoPlan.i]
        tail = string.format(" - the list was full: the next clicks search smaller level ranges (next %d-%d, %d of %d)",
            nxt[1], nxt[2], whoPlan.i, #whoPlan.list)
    elseif p.split then
        tail = " - every level range searched"
    end
    whoStatus = string.format("%s: %d without a guild, %d in one%s", p.text, added, guilded, tail)
    whoPending = nil
    Guild.Changed()
end

function Guild.WhoStatus() return whoStatus end

---------------------------------------------------------------------------
-- System messages (only when readable: they add "by" and invite outcomes)
---------------------------------------------------------------------------
local function Pattern(fmt)
    if type(fmt) ~= "string" then return nil end
    local p = fmt:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
    -- Lazy: names may have spaces ("Mira Stone has promoted Tom Reed to Veteran.").
    p = p:gsub("%%%%s", "(.-)")
    return "^" .. p .. "$"
end

-- Global name, English text when the global is missing, kind.
local SYSTEM = {
    { "ERR_GUILD_INVITE_S", "You have invited %s to join your guild.", "invite" },
    { "ERR_GUILD_DECLINE_S", "%s declines your guild invitation.", "declined" },
    { "ERR_GUILD_DECLINE_AUTO_S", nil, "declined" },
    { "ERR_ALREADY_IN_GUILD_S", "%s is already in a guild.", "guilded" },
    { "ERR_ALREADY_INVITED_TO_GUILD_S", "%s has already been invited to a guild.", "pending" },
    { "ERR_CHAT_PLAYER_NOT_FOUND_S", "No player named '%s' is currently playing.", "notfound" },
    -- The guild command's own "not found" (an invite to a name nobody online has).
    { "ERR_GUILD_PLAYER_NOT_FOUND_S", "\"%s\" not found.", "notfound" },
    -- A whisper to a player who has you on ignore (usually CHAT_MSG_IGNORED).
    { "ERR_IGNORING_YOU_S", "%s is ignoring you.", "ignoring" },
    { "CHAT_IGNORED", "%s is ignoring you.", "ignoring" },
    { "ERR_GUILD_JOIN_S", "%s has joined the guild.", "join" },
    { "ERR_GUILD_LEAVE_S", "%s has left the guild.", "leave" },
    { "ERR_GUILD_REMOVE_SS", "%s has been kicked out of the guild by %s.", "kick" },
    { "ERR_GUILD_PROMOTE_SSS", "%s has promoted %s to %s.", "promote" },
    { "ERR_GUILD_DEMOTE_SSS", "%s has demoted %s to %s.", "demote" },
}
local patterns
local function Patterns()
    if patterns then return patterns end
    patterns = {}
    for _, s in ipairs(SYSTEM) do
        local p = Pattern(_G[s[1]] or s[2])
        if p then patterns[#patterns + 1] = { p, s[3] } end
    end
    return patterns
end

-- kind, names... of a readable system line, or nil.
local function MatchSystem(text)
    text = S.Value(text)
    if type(text) ~= "string" then return nil end
    for _, p in ipairs(Patterns()) do
        local a, b, c = text:match(p[1])
        if a and a ~= "" then return p[2], a, b, c end
    end
end

-- A line that matched nothing right after an opener or invite went out:
-- kept so /talod guild check can show what this client actually says.
local function NoteUnmatched(text)
    if GetTime() - lastSend > UNMATCHED_SECONDS then return end
    local plain = S.Value(text)
    unmatched[#unmatched + 1] = { t = time(), text = type(plain) == "string" and plain or "(text hidden by the game)" }
    while #unmatched > MAX_UNMATCHED do table.remove(unmatched, 1) end
end

local function OnSystem(text)
    local kind, a, b, c = MatchSystem(text)
    if not kind then
        NoteUnmatched(text)
        return
    end
    if kind == "promote" or kind == "demote" then
        hints[FullName(b)] = { kind = kind, by = FullName(a), rank = c, t = time() }
    elseif kind == "kick" then
        hints[FullName(a)] = { kind = kind, by = FullName(b), t = time() }
    elseif kind == "join" or kind == "leave" then
        hints[FullName(a)] = { kind = kind, t = time() }
    end
    -- Kept for the session export (officers only; the subject first).
    if ns.GuildChat and (kind == "promote" or kind == "demote") then
        ns.SafeCall(ns.GuildChat.NoteSystem, kind, FullName(b), FullName(a), c)
    elseif ns.GuildChat and kind == "kick" then
        ns.SafeCall(ns.GuildChat.NoteSystem, kind, FullName(a), FullName(b))
    elseif ns.GuildChat and (kind == "join" or kind == "leave") then
        ns.SafeCall(ns.GuildChat.NoteSystem, kind, FullName(a))
    end
    -- The roster read may have logged the change before this message came.
    local subject = (kind == "kick") and a or b
    local h = (kind == "promote" or kind == "demote" or kind == "kick") and hints[FullName(subject)]
    local g = h and Guild.Data()
    if g then
        for i = #g.log, math.max(1, #g.log - 20), -1 do
            local e = g.log[i]
            if e.n == FullName(subject) and not e.by and time() - e.t <= HINT_SECONDS
                and (e.k == kind or (kind == "kick" and e.k == "leave")) then
                e.by, e.k = h.by, kind
                break
            end
        end
    end
    -- The game may write the name in another form than the key (no realm, a
    -- realm of the group): the one invited player of that name, as the chat
    -- filter finds them (it hides these lines, so a miss here was invisible).
    local full = FullName(a)
    local r = Recruit(full)
    if not r then r, full = Guild.InvitedRecruit(a) end
    -- Forever: an invite you typed is counted even for a player who was never
    -- on the list (typed from chat, or from before this record existed).
    if not r and kind == "invite" and Guild.WhisperFirst and Guild.Mine() then
        full = FullName(a)
        r = full and Recruit(full, true, { src = "typed" }) or nil
        if r then
            r.by, r.first = MyCharName(), time()
            r.status, r.t = "uninvited", time()
        end
    end
    if r then
        local now = time()
        local since = r.invited and now - r.invited
        -- "inviting" and "asked" too: the opener's "No player named..." comes
        -- before the invite, which then does not go (Guild.Invite's still()).
        local open = since and (r.status == "invited" or r.status == "inviting" or r.status == "asked")
        if kind == "ignoring" or kind == "notfound" then Guild.Undelivered(a, kind) end
        if kind == "join" then
            r.status, r.t = "joined", now
        elseif kind == "invite" and Guild.WhisperFirst then
            -- The /ginvite you typed, at any time after the opener: the invite
            -- is out. invited moves to now so a quick decline counts as its answer.
            if r.status ~= "joined" then
                waiting[full] = nil
                r.status, r.t, r.invited, r.ack = "invited", now, now, now
                r.invites = (r.invites or 0) + 1
                db().guildAckSeen = true
            end
        elseif kind == "invite" then
            -- "inviting" after a call this session: the game counted as
            -- blocked or not taken what it sent. It went: never sent again.
            local went = r.status == "inviting" and full and Calls.Unconfirmed(full) > 0 and Calls.Went(full)
            if went or (r.status == "invited" and since < QUICK_ANSWER) then
                r.ack = now
                db().guildAckSeen = true
                if full then Calls.list[full] = nil end
            end
        elseif ANSWERS[kind] and open and since < (kind == "declined" and DECLINE_ANSWER or QUICK_ANSWER) then
            r.status, r.t = kind, now
        end
    end
    Guild.Changed()
end

---------------------------------------------------------------------------
-- Conversations with recruits (whispers to and from players you invited)
---------------------------------------------------------------------------
local MAX_CHAT = 60

-- The recruit record of a player you invited, from a chat name.
-- whisper: the name is a whisper's sender (a bare name is then of your own
-- realm: a whisper from another realm always carries it).
local function InvitedRecruit(name, whisper)
    name = S.Value(name)
    if type(name) ~= "string" or name == "" then return nil end
    local full = FromFull(name)
    local r = Recruit(full)
    if r and r.invited then return r, full end
    -- The chat name may come in another form than the one kept (realm left
    -- out or a different one): the one invited player of that name, from an
    -- index over every record (a wall of declines asks for each of them).
    local g = Guild.Data()
    if not g then return nil end
    local foundFull = Cold.FindShort(g, Guild.Short(full))
    -- Classic Era: the same name on another realm is another player (a
    -- battleground whisper): only a record of the same realm is theirs.
    -- A name without a realm (a system line, your own realm group) is not
    -- told apart by realm.
    if foundFull and not ns.IS_FOREVER then
        local _, a = Guild.Split(name)
        if (not a or a == "") and whisper then a = MyRealm() end
        local _, b = Guild.Split(foundFull)
        if a and a ~= "" and NormRealm(a):lower() ~= NormRealm(b or ""):lower() then return nil end
    end
    local found = foundFull and Recruit(foundFull)
    if found and found.invited then return found, foundFull end
    return nil
end
Guild.InvitedRecruit = InvitedRecruit

local HIDDEN_TEXT = "(text hidden by the game, see the chat window)"
-- What tells an auto-reply, this session only (one local: the file's chunk
-- is near Lua 5.1's 200). same: a longer text -> { [full] = true, n = players };
-- shorter texts ("sure", "who is this") are said alike by real people.
-- Timing never decides alone: fast[line] marks only a line of sameMin+
-- characters within quick seconds of your OPENER's echo (GetTime: the saved
-- times are whole seconds) that is their first line after it (people type
-- short; crossed or batched lines after a typed reply stay unread).
-- lastOut[full] = that echo, cleared by any other line. counted[line] = true
-- when the line was counted unread as it came, false when it came as auto.
local autoSeen = { same = {}, sameMin = 20, quick = 1, lastOut = {}, fast = setmetatable({}, { __mode = "k" }),
    counted = setmetatable({}, { __mode = "k" }) }

-- Adds a line to a recruit's conversation. Only the echo of the opening
-- whisper (kept when sent, its text) is skipped: the same short reply typed
-- twice is two lines. seq counts every line, so the window sees a new one
-- even when the list is full.
function AddLine(r, text, me, t, ok)
    r.chat = r.chat or {}
    t = t or time()
    if me and r.echo then
        if t - (r.echoT or 0) > ECHO_SECONDS then
            r.echo, r.echoT = nil, nil
        elseif r.echo == text then
            return false
        end
    end
    r.chat[#r.chat + 1] = { t = t, me = me or nil, text = text, c = ns.Store.Me(), ok = ok or nil }
    r.seq = (r.seq or 0) + 1
    ns.Data.Bump("guild.replies")
    return true
end

-- The chat line ID of each recruit's last whisper this session: the game's
-- report window needs one to point at the message. IDs start over after a
-- reload, so they are not saved. The GUID is saved (r.guid): without a line,
-- the report names the player.
local lastLine = {}

-- me: true for your whisper to them. A line the game hides (secret text)
-- is kept as a note, so a reply is never lost without a trace.
function Guild.AddChat(name, text, me, lineID, guid)
    -- A whisper whose sender the game hides cannot be tied to anyone (a
    -- secret is never compared): it is dropped, and its time kept so a
    -- "no reply yet" is not said as if nothing came (Guild.HiddenSenderSince).
    -- [VERIFY] on Forever whether CHAT_MSG_WHISPER's sender is ever secret.
    if not me and type(name) ~= "nil" and type(S.Value(name)) ~= "string" then
        Cold.hiddenSenderAt = time()
        ns.Data.Bump("guild.replies")
        return
    end
    local r, full = InvitedRecruit(name, true)
    if not r then return end
    if not me then
        lineID, guid = S.Value(lineID), S.Value(guid)
        if type(lineID) == "number" and lineID > 0 then lastLine[full] = lineID end
        if type(guid) == "string" and guid:match("^Player%-") then r.guid = guid end
    end
    text = S.Value(text)
    if type(text) ~= "string" then text = HIDDEN_TEXT end
    -- An opener counted as dropped by the throttle went out after all.
    if me and r.unsent and r.unsent == text then
        r.whisper, r.unsent = text, nil
    end
    -- The echo of a reply shown as "sending" (a hidden text is the oldest one's).
    local list = me and outgoing[full]
    if list then
        for i, e in ipairs(list) do
            if text == HIDDEN_TEXT or Guild.SameWhisper(e.text, text) then table.remove(list, i) break end
        end
        if #list == 0 then outgoing[full] = nil end
    end
    if not me and text ~= HIDDEN_TEXT and #text >= autoSeen.sameMin then
        -- The same longer text from several players: an addon's auto-reply.
        local seen = autoSeen.same[text] or { n = 0 }
        autoSeen.same[text] = seen
        if not seen[full] then seen[full], seen.n = true, seen.n + 1 end
    end
    local now = GetTime()
    local out = autoSeen.lastOut
    -- Your opener's echo starts the watch for an instant canned answer; any
    -- other line (a reply you typed, their first answer) ends it.
    local openerAt = not me and out[full]
    out[full] = me and r.whisper ~= nil and Guild.SameWhisper(r.whisper, text) and now or nil
    -- Your line comes from the game's echo: it went out (ok).
    if not AddLine(r, text, me, nil, me) then return end
    if openerAt and now - openerAt <= autoSeen.quick and text ~= HIDDEN_TEXT and #text >= autoSeen.sameMin then
        autoSeen.fast[r.chat[#r.chat]] = true
    end
    while #r.chat > MAX_CHAT do table.remove(r.chat, 1) end
    r.last = time()
    if me then
        -- Delivered: they no longer ignore you.
        r.ignoring = nil
    else
        r.replied = time()
        -- An auto-reply (AFK, an addon's answer) is never unread.
        local line = r.chat[#r.chat]
        local kind = Guild.LineKind(r, #r.chat, full)
        autoSeen.counted[line] = kind ~= "auto"
        if autoSeen.counted[line] then r.unread = (r.unread or 0) + 1 end
        r.ignoring = nil
        -- A change of mind after a clear no: a reply that is no no, not-now
        -- or auto-reply takes the auto mark off (never a no you marked).
        if Guild.AutoNo(r) and kind ~= "declined" and kind ~= "softno" and kind ~= "auto" then
            Guild.SaidNo(full, false)
        end
        Guild.MarkClearNo(r, full)
    end
    ns.Data.Changed("guild")
    if ns.GuildUI and ns.GuildUI.OnChat then ns.GuildUI.OnChat(full, me) end
end

-- Recruits who wrote back, newest conversation first (your opening
-- whisper alone does not make a conversation). Kept until a conversation
-- changes ("guild.replies"), not rebuilt by every invite. Callers must not change it.
function Guild.Conversations()
    local g = Guild.Data()
    if not g then return {} end
    return ns.Data.Memo("guild:conversations", ns.Data.Key("guild.replies") .. "|" .. tostring(g), function()
        local out = {}
        for full, r in pairs(g.recruits) do
            local theirs = false
            for _, line in ipairs(r.chat or {}) do if not line.me then theirs = true break end end
            if theirs then out[#out + 1] = { full = full, r = r } end
        end
        -- Cold records that replied: only the names are kept (x.r reads the record
        -- when asked, so thousands of conversations do not stay decoded in memory).
        local names = {}
        for full in pairs(Cold.State(g).replied) do names[#names + 1] = full end
        for i, full in ipairs(names) do
            Step(i)
            local s = g.cold[full]
            -- A line of theirs in the packed chat ("t;me;text;c" lines after # or ~: me is F or empty), read
            -- from the string: decoding hundreds of conversations held them all in memory.
            local chat = s and Cold.Raw(s, Cold.CHAT)
            if chat and chat:find("[#~][^;]*;F?;") then
                out[#out + 1] = setmetatable({ full = full, last = tonumber(Unp(Cold.Raw(s, Cold.at.last) or "")) or 0 }, Guild.ROW)
            end
        end
        table.sort(out, function(a, b) return (a.last or a.r.last or 0) > (b.last or b.r.last or 0) end)
        return out
    end, RECRUITS_MAX_AGE)
end

-- Where a conversation stands, for its tag and the Replies filters:
-- "blocked" (they have you on ignore; told above everything, even a
-- member), "joined", "declined" (said no, by the game's answer or as you
-- marked it), else "invited".
function Guild.ReplyGroup(r)
    if r.ignoring then return "blocked" end
    if r.status == "joined" then return "joined" end
    if r.status == "declined" or r.saidNo then return "declined" end
    return "invited"
end

-- The same for a record by name: a cold one is read from its string (the
-- Replies list tags hundreds of conversations per build).
function Guild.ReplyGroupOf(full)
    local g = Guild.Data()
    local s = g and g.cold[full]
    if not s then
        local r = Recruit(full)
        return r and Guild.ReplyGroup(r) or "invited"
    end
    if (Cold.Raw(s, Cold.at.ignoring) or "") ~= "" then return "blocked" end
    local status = Unp(Cold.Raw(s, 1) or "")
    if status == "joined" then return "joined" end
    if status == "declined" or (Cold.Raw(s, Cold.at.saidNo) or "") ~= "" then return "declined" end
    return "invited"
end

-- The warm-up builds what the first chat line or redraw would otherwise
-- build in place: the cold counts and the short-name index (both pause).
function Guild.WarmCold()
    local g = Guild.Data()
    if not g then return end
    local st = Cold.State(g)
    if st.n <= Cold.SHORT_INDEX_MAX then Cold.FindShort(g, "") end
end

-- The newest line of the conversation holding needle (plain lowercase),
-- or nil.
function Guild.ChatFind(r, needle)
    local chat = r.chat or {}
    for i = #chat, 1, -1 do
        local text = chat[i].text
        if type(text) == "string" and text:lower():find(needle, 1, true) then return chat[i] end
    end
end

---------------------------------------------------------------------------
-- What a reply is, a guess from its words (shown as a guess; nothing is
-- deleted and every line stays in the conversation). Worked out when asked,
-- from the line and the record: no field is added to the saved lines, so
-- packed conversations keep their shape. The notice must never miss a real
-- yes, so when unsure a reply is relevant. Only two narrow kinds are left out:
--   auto: clearly canned. A <tag> / [tag] header, the game's own away / busy
--     text, the same text of 20+ characters from 2+ players (this session),
--     or a 20+ character answer within a second of your opener's echo that
--     is their first line after it (this session; never by timing alone).
--     Never unread.
--   declined: a certain no (Guild.NoLevel: the whole line a plain no or a
--     strong phrase such as "not interested", and nothing that could be a
--     yes or a question). Unread, no notice by default; with guildAutoNo the
--     player is marked declined (auto) when it is their first reply to your
--     opener (Guild.MarkClearNo), which one click puts back.
--   softno: not now ("maybe later", "too busy"). Unread, no notice by
--     default, nothing marked: they can be asked again.
-- Everything else is relevant; its kind is only a label:
--   invite: sounds like a yes (yes, sure, inv, join, count me in, ty...).
--   question: a "?" or a question word first.
--   hidden: the game hid the text: unknown always counts.
--   reply: anything else.
---------------------------------------------------------------------------
-- A block: its locals end with it (Lua 5.1 allows 200 in the file's chunk).
do
    local function Words(text)
        return " " .. (text:lower():gsub("'", ""):gsub("[^%w]+", " ")) .. " "
    end
    -- The whole line, plain: "No, thanks!" -> "no thanks".
    local function Whole(text)
        return (Words(text):gsub("%s+", " "):match("^%s*(.-)%s*$"))
    end

    local function HasAny(plain, list)
        for _, w in ipairs(list) do if plain:find(" " .. w .. " ", 1, true) then return true end end
        return false
    end

    local YES_WORDS = { "yes", "yess", "yeah", "yea", "yep", "yup", "ya", "y", "sure", "ok", "okay", "k", "kk",
        "invite", "inv", "please", "pls", "plz", "join", "ty", "thx", "thanks", "alright", "down", "bet",
        "absolutely", "definitely", "gladly" }
    -- A yes-phrase wins over a no-word ("no problem", "count me in").
    local YES_PHRASES = { "why not", "sounds good", "of course", "go ahead", "invite me", "inv me", "im in", "i am in",
        "count me in", "sign me up", "lets go", "no problem", "id like to", "i would like to", "id love to",
        "would love to", "love to join" }
    -- Taken out before the no-words: "sure, im not in a guild" has no "not".
    local NOT_NO = { "not in a guild", "not in guild", "no guild", "not guilded" }
    local NO_WORDS = { "no", "nah", "nope", "not", "pass", "dont", "later", "busy", "already" }
    -- Declined: the whole line (Whole) is one of these, nothing else in it.
    local DECLINE_LINES = {}
    for _, s in ipairs({ "no", "nope", "nah", "no thanks", "no thank you", "no thx", "no ty", "nah thanks",
        "not interested", "im good", "i am good", "already in a guild", "already have a guild", "stop" }) do
        DECLINE_LINES[s] = true
    end
    -- The game's own away / busy texts (its default messages, and its
    -- "<name> is Away From Keyboard: ..." form).
    local AWAY_LINES = { ["away from keyboard"] = true, ["do not disturb"] = true }
    local AWAY_FORMS = { " is away from keyboard:", " does not wish to be disturbed:" }
    local QUESTION_FIRST = { "what", "whats", "who", "whos", "where", "when", "why", "how", "which", "is", "are", "do", "does",
        "can", "could", "would", "will" }

    -- Clearly canned from its text alone: a tag header or the game's away text.
    local function Canned(text)
        if text:match("^%s*<[^>]+>") or text:match("^%s*%[[^%]]+%]") then return true end
        if AWAY_LINES[Whole(text)] then return true end
        local low = text:lower()
        for _, form in ipairs(AWAY_FORMS) do
            local at = low:find(form, 1, true)
            if at and at <= 40 then return true end
        end
        return false
    end

    -- Sounds like a yes (a label only): a yes-phrase, or a yes-word without a
    -- no-word ("not sure" and "maybe later" are no yes).
    function Guild.SoundsLikeYes(text)
        if type(text) ~= "string" then return false end
        if DECLINE_LINES[Whole(text)] then return false end
        local plain = Words(text)
        if HasAny(plain, YES_PHRASES) then return true end
        for _, p in ipairs(NOT_NO) do plain = plain:gsub(" " .. p .. " ", " ") end
        if HasAny(plain, NO_WORDS) then return false end
        return HasAny(plain, YES_WORDS)
    end

    -- How sure a reply is a no: "no" (certain), "soft" (not now), or nil
    -- (anything else, which is relevant). A line is only ever a certain no
    -- when nothing in it could be a yes, a question or hidden text, so a real
    -- yes is never taken for a no; when unsure it is relevant. The rules, in
    -- order, on the lowercased line without UI codes, smileys and punctuation:
    --   1. hidden or censored text, or 2. a "?": relevant.
    --   thanks / thx / ty count for neither a yes nor a no.
    --   3. anything that could be a yes (sure, yes, ok, inv me, count me in, im
    --      in, go ahead, and all of Guild.SoundsLikeYes: why not, sounds good,
    --      sign me up, id like to...; "interested" after "not" is none):
    --      relevant ("no problem inv", "i have a guild but id like to join").
    --   An alt offered ("no thanks, but my alt is free") is never a no.
    --   4. only as the whole line: a plain no (thanks / sorry / lol left aside:
    --      "nah im good", "no thanks", "not interested", "i have a guild"), or a
    --      strong phrase ("not interested", "dont want to join", "already in a
    --      guild", "no thank you") with nothing more than "i" / "im" / "sorry" /
    --      a no-word around it: certain no.
    --   A strong phrase with more after it is never certain: with "but" /
    --      "though" / "unless" / "if" it is relevant, else a soft no.
    --   5. not now ("maybe later", "not right now", "too busy", "not on this
    --      character") with a not / no / busy / later: soft no (re-askable).
    local NO_FILLER = { thank = true, thanks = true, thx = true, ty = true, tyvm = true, sorry = true, lol = true, friend = true }
    -- The whole line after an optional leading no-word (apostrophes dropped).
    local WHOLE_NO = {}
    for _, s in ipairs({ "pass", "ill pass", "im good", "im good for now", "not interested", "no interest",
        "not looking", "not looking for a guild", "im in a guild", "im already in a guild", "i have a guild",
        "already have a guild", "already in a guild", "no thank you", "no thanks", "no thank", "no thx", "no ty",
        "n", "nothanks", "nothank", "nothx", "noty" }) do
        WHOLE_NO[s] = true
    end
    local STRONG_NO = { "decline", "not interested", "not joining", "dont want to join", "do not want to join",
        "already have a guild", "already in a guild", "i have a guild", "no thanks", "no thank" }
    local SOFT_NO = { "not ready", "just yet", "maybe later", "not right now", "not now", "probably not", "too busy",
        "for now", "later" }
    local YES_PLAIN = { sure = true, yep = true, yup = true, ok = true, okay = true }
    local YES_SAID = { "inv me", "inv pls", "inv please", "inv plz", "invite me", "invite pls", "invite please",
        "invite plz", "ill join", "count me in", "im down", "im in", "go ahead", "love one", "love to" }

    local function NoWord(w)
        return w == "nope" or w:match("^n+o+$") ~= nil or w:match("^nah+$") ~= nil
    end

    -- The line as words: lowercase, UI codes ("|cff..", "|Hlink|h") and
    -- smileys out, only letters, apostrophes and single spaces left.
    local function NoWords(text)
        local t = text:lower():gsub("|%l[^|]*", " "):gsub("[:;]%-?[%(%)dp]", " "):gsub("<3", " ")
            :gsub("%f[%w]b%)", " "):gsub("[^a-z' ]+", " "):gsub("%s+", " ")
        return (t:match("^%s*(.-)%s*$"))
    end

    local function Said(padded, list)
        for _, p in ipairs(list) do if padded:find(" " .. p .. " ", 1, true) then return true end end
        return false
    end

    -- Rule 3: a yes said in the line (on the words, apostrophes kept out).
    local function SaysYes(words, padded)
        if words == "inv" or words == "invite" then return true end
        if Said(padded, YES_SAID) then return true end
        local prev
        for w in words:gmatch("%S+") do
            if YES_PLAIN[w] or w:match("^yes+$") or w:match("^yea+h?$") or w:match("^ya+$") then return true end
            if w == "interested" and prev ~= "not" then return true end
            prev = w
        end
        return false
    end

    local function WholeNo(core)
        if core == "" then return false end
        if WHOLE_NO[core] or (not core:find(" ", 1, true) and NoWord(core)) then return true end
        local first, rest = core:match("^(%S+) (.+)$")
        return first ~= nil and NoWord(first) and (WHOLE_NO[rest] or (not rest:find(" ", 1, true) and NoWord(rest))) or false
    end

    -- A strong phrase is certain only as the whole line: before it nothing
    -- but these (and no-words / thanks), after it only these.
    local STRONG_LEAD = { i = true, im = true, am = true, me = true, just = true, already = true, really = true,
        sadly = true, unfortunately = true, actually = true }
    local STRONG_TRAIL = { already = true, you = true, u = true, anyway = true }
    local function StrongWhole(words)
        local padded = " " .. words .. " "
        for _, p in ipairs(STRONG_NO) do
            local s, e = padded:find(" " .. p .. " ", 1, true)
            if s then
                local ok = true
                for w in padded:sub(1, s):gmatch("%S+") do
                    if not (STRONG_LEAD[w] or NO_FILLER[w] or NoWord(w)) then ok = false break end
                end
                for w in padded:sub(e):gmatch("%S+") do
                    if not ok then break end
                    if not (STRONG_TRAIL[w] or NO_FILLER[w]) then ok = false end
                end
                if ok then return true end
            end
        end
        return false
    end
    -- Words that leave a no open ("i have a guild but ..."): relevant.
    local NO_OPEN = { "but", "though", "tho", "unless", "however", "if", "except", "although" }

    -- Rule 3's yes: the narrow list or the label's broader one (SoundsLikeYes),
    -- with thanks / thx / ty left out: they count for neither a yes nor a no
    -- ("im good for now, thanks" is a no; "thank you for the invite" a yes).
    local THANKS = { thanks = true, thank = true, thx = true, ty = true, tyvm = true, tysm = true }
    local function AnyYes(words)
        local kept = {}
        for w in words:gmatch("%S+") do if not THANKS[w] then kept[#kept + 1] = w end end
        local plain = table.concat(kept, " ")
        if plain == "" then return false end
        return SaysYes(plain, " " .. plain .. " ") or Guild.SoundsLikeYes(plain)
    end

    -- Could the line be a yes, for the no check (thanks / thx / ty aside)?
    function Guild.YesForNo(text)
        if type(text) ~= "string" then return false end
        return AnyYes((NoWords(text):gsub("'", "")))
    end

    -- Whether an opener's last question asks if they want to join (invite,
    -- join, interested, want): a bare "no" then answers it as a no.
    local JOIN_WORDS = { "invite", "inv", "join", "interested", "want", "wanna" }
    function Guild.AsksToJoin(opener)
        if type(opener) ~= "string" then return false end
        local low = opener:lower()
        local last = low:match("^.*()%?")
        if not last then return true end      -- no question: "no" is a plain no
        local q = low:sub(1, last - 1)
        q = q:match("[^%.!%?]*$") or q
        local padded = " " .. q:gsub("[^%w]+", " ") .. " "
        return Said(padded, JOIN_WORDS)
    end

    function Guild.NoLevel(text)
        if type(text) ~= "string" or text == "" or text == HIDDEN_TEXT then return nil end
        local low = text:lower()
        if low:find("|h", 1, true) or low:find("censored", 1, true) or low:find("?", 1, true) then return nil end
        local words = NoWords(text):gsub("'", "")
        local padded = " " .. words .. " "
        -- Any yes ("interested" after "not" is none): never a no.
        if AnyYes(words) then return nil end
        -- An alt offered ("no thanks, but my alt is free"): not a no to the guild.
        if Said(padded, { "alt", "alts" }) then return nil end
        local kept = {}
        for w in words:gmatch("%S+") do if not NO_FILLER[w] then kept[#kept + 1] = w end end
        if WholeNo(table.concat(kept, " ")) or StrongWhole(words) then return "no" end
        -- A strong phrase with more after it: at most not now, and relevant
        -- when anything in it leaves it open ("i have a guild but ...").
        if Said(padded, STRONG_NO) then
            if Said(padded, NO_OPEN) then return nil end
            return "soft"
        end
        if Said(padded, SOFT_NO) or padded:find(" not on this char", 1, true) then
            for w in words:gmatch("%S+") do
                if w == "not" or w == "no" or w == "busy" or w == "later" then return "soft" end
            end
        end
        return nil
    end

    -- "im good" (thanks / no-words aside, "for now" allowed): a no only as
    -- the answer to a question about joining; after "How are you?" it is how
    -- they are.
    local FINE = { ["im good"] = true, ["i am good"] = true, ["im good for now"] = true, ["i am good for now"] = true,
        ["im fine"] = true, ["i am fine"] = true, ["all good"] = true }
    function Guild.FineNo(text)
        if type(text) ~= "string" then return false end
        local kept = {}
        for w in NoWords(text):gsub("'", ""):gmatch("%S+") do
            if not (NO_FILLER[w] or NoWord(w)) then kept[#kept + 1] = w end
        end
        return FINE[table.concat(kept, " ")] == true
    end

    -- Only no-words ("no", "nope", "nah", "n"; sorry / lol aside): an answer
    -- to a question that could mean yes ("Are you in a guild?" "no").
    function Guild.BareNo(text)
        if type(text) ~= "string" then return false end
        local any = false
        for w in NoWords(text):gsub("'", ""):gmatch("%S+") do
            if w ~= "sorry" and w ~= "lol" then
                if not (w == "n" or NoWord(w)) then return false end
                any = true
            end
        end
        return any
    end

    local function Asks(text)
        if text:find("?", 1, true) then return true end
        local first = Words(text):match("^ (%w+) ")
        for _, w in ipairs(QUESTION_FIRST) do if first == w then return true end end
        return false
    end

    -- r.chat[i]'s kind (see above), nil for your own lines.
    function Guild.LineKind(r, i, full)
        local line = r and r.chat and r.chat[i]
        if not line or line.me then return nil end
        local text = line.text
        if type(text) ~= "string" or text == HIDDEN_TEXT then return "hidden" end
        -- A censored text (the game's link in place of the words): unknown,
        -- never an auto-reply. A line with any other link is never a no (NoLevel).
        if text:lower():find("censored", 1, true) then return "hidden" end
        if Canned(text) then return "auto" end
        local seen = #text >= autoSeen.sameMin and autoSeen.same[text]
        if seen and seen.n >= 2 then return "auto" end
        -- Marked in AddChat only when long, instant and their first line after the opener.
        if autoSeen.fast[line] then return "auto" end
        local no = Guild.NoLevel(text)
        if no == "no" then return "declined" end
        if no == "soft" then return "softno" end
        if Guild.SoundsLikeYes(text) then return "invite" end
        if Asks(text) then return "question" end
        return "reply"
    end

    -- The kind of their newest line that is not an auto-reply; "auto" when every
    -- line of theirs is one; nil without a line of theirs.
    function Guild.LastReplyKind(r, full)
        local chat = r and r.chat or {}
        local any
        for i = #chat, 1, -1 do
            local k = Guild.LineKind(r, i, full)
            if k and k ~= "auto" then return k end
            any = any or k
        end
        return any
    end

    -- Their unread lines, newest first (indices into r.chat): the newest
    -- r.unread lines of theirs that were counted unread when they came (this
    -- session) or, from before a /reload, are no auto-reply. A counted line
    -- that turned auto later still takes its place, so the walk never reaches
    -- a line already read.
    function Guild.UnreadLines(r, full)
        local out, left = {}, r and tonumber(r.unread) or 0
        local chat = r and r.chat or {}
        for i = #chat, 1, -1 do
            if left <= 0 then break end
            local line = chat[i]
            if not line.me then
                local counted = autoSeen.counted[line]
                if counted == nil then counted = Guild.LineKind(r, i, full) ~= "auto" end
                if counted then out[#out + 1], left = i, left - 1 end
            end
        end
        return out
    end

    -- A player the notice leaves alone: joined, declined, never offered again,
    -- said no, or in your guild already.
    local function NoticeSettled(full, r)
        return r.status == "joined" or r.status == "declined" or r.status == "skipped" or r.saidNo
            or MemberOfMine(full) and true or false
    end

    -- What the reply notice counts (setting guildNoticeKinds). Hidden counts
    -- in every setting.
    local NOTICE_COUNTS = {
        asks = { invite = true, question = true, hidden = true, reply = true },   -- every reply but auto, no's and not-nows
        all = { invite = true, question = true, hidden = true, reply = true, declined = true, softno = true },
        invites = { invite = true, hidden = true },
    }
    Guild.NOTICE_COUNTS = NOTICE_COUNTS

    -- The unread replies the notice counts: { invite, question, hidden, reply,
    -- declined = players with an unread line of that kind (a player counts
    -- under every kind they have, so no kind outranks a hidden line), total
    -- (players with an unread line of a kind the setting counts), first (the
    -- player with the newest counted line), newest (its time), players
    -- ([full] = their newest counted line, the line table) }.
    function Guild.ReplySummary()
        local g = Guild.Data()
        local mode = NOTICE_COUNTS[db().guildNoticeKinds] and db().guildNoticeKinds or "asks"
        local empty = { invite = 0, question = 0, hidden = 0, reply = 0, declined = 0, softno = 0, total = 0, newest = 0, players = {} }
        if not g then return empty end
        return ns.Data.Memo("guild:replySummary", ns.Data.Key("guild.replies") .. "|" .. tostring(g) .. "|" .. mode, function()
            local out = { invite = 0, question = 0, hidden = 0, reply = 0, declined = 0, softno = 0, total = 0, newest = 0, players = {} }
            local counts = NOTICE_COUNTS[mode]
            for full, r in pairs(g.recruits) do
                if (r.unread or 0) > 0 and not NoticeSettled(full, r) then
                    local chat, has, newestLine = r.chat or {}, {}, nil
                    for _, i in ipairs(Guild.UnreadLines(r, full)) do
                        local k = Guild.LineKind(r, i, full)
                        if k and k ~= "auto" then
                            has[k] = true
                            if counts[k] and not newestLine then newestLine = chat[i] end
                        end
                    end
                    for k in pairs(has) do out[k] = out[k] + 1 end
                    if newestLine then
                        out.total = out.total + 1
                        out.players[full] = newestLine
                        local t = tonumber(newestLine.t) or 0
                        if t >= out.newest then out.newest, out.first = t, full end
                    end
                end
            end
            return out
        end, RECRUITS_MAX_AGE)
    end
end

-- Read on every redraw (the reply notice, the Replies tab label), and the
-- Recruit tab redraws every second: one walk over every recruit ever kept
-- when a conversation or an unread mark changes ("guild.replies", bumped
-- where chat lines and unread are written), not per redraw or per invite.
function Guild.Unread()
    local g = Guild.Data()
    if not g then return 0 end
    return ns.Data.Memo("guild:unread", ns.Data.Key("guild.replies") .. "|" .. tostring(g), function()
        local n = 0
        for _, r in pairs(g.recruits) do
            if (r.unread or 0) > 0 then
                for _, line in ipairs(r.chat or {}) do
                    if not line.me then n = n + r.unread break end
                end
            end
        end
        return n
    end, RECRUITS_MAX_AGE)
end

function Guild.MarkRead(full)
    local r = Recruit(full)
    if r and r.unread then
        r.unread = nil
        ns.Data.Bump("guild.replies")
        if ns.GuildUI and ns.GuildUI.UpdateNotice then ns.GuildUI.UpdateNotice() end
    end
end

function Guild.ClearChat(full)
    local r = Recruit(full)
    if r then r.chat, r.unread = nil, nil end
    ns.Data.Bump("guild.replies")
    Guild.Changed()
end

-- Is echo the game's echo of the whisper sent? The language filter hands
-- the echo back with words starred out ("shit" -> "@#$%"), so a run of
-- symbols in the echo stands for any letters of the same word.
function Guild.SameWhisper(sent, echo)
    if sent == echo then return true end
    if type(sent) ~= "string" or type(echo) ~= "string" then return false end
    local words = {}
    for w in sent:gmatch("%S+") do words[#words + 1] = w end
    local i = 0
    for w in echo:gmatch("%S+") do
        i = i + 1
        local s = words[i]
        if not s then return false end
        if s ~= w then
            -- Letters and digits need no escaping in a pattern.
            local p, symbols = w:gsub("%W+", ".-")
            if symbols == 0 or not s:match("^" .. p .. "$") then return false end
        end
    end
    return i == #words
end

-- The game answered a whisper to this player with "ignoring you" or "no
-- player named" (offline): replies still shown as sending were not
-- delivered. Ignoring is kept on the record until they whisper again.
local UNDELIVERED_MATCH = 10   -- an answer belongs to replies sent this recently (GetTime)
function Guild.Undelivered(name, why)
    local r, full = InvitedRecruit(name)
    if not r then return end
    if why == "ignoring" then r.ignoring = time() end
    local now = GetTime()
    for _, e in ipairs(outgoing[full] or {}) do
        if not e.lost and now - e.t <= UNDELIVERED_MATCH then e.lost, e.why, e.t = true, why, now end
    end
    ns.Data.Bump("guild.replies")
    Guild.Changed()
end

-- A reply typed in the Replies tab (Enter = one whisper). The game's echo
-- (CHAT_MSG_WHISPER_INFORM) puts it into the conversation. Returns false,
-- "repeat" for the same text sent to them a moment ago.
function Guild.Reply(full, text)
    if type(text) ~= "string" or text:match("^%s*$") then return false end
    text = text:sub(1, MAX_WHISPER)
    local entry
    local ok, why = Outbox.Whisper(text, Target(full), { label = Guild.Short(full),
        onLost = function()
            if entry then entry.lost, entry.t = true, GetTime() Guild.Changed() end
        end })
    if ok then
        -- An answer line that matches nothing ("... is ignoring you" in another
        -- wording) is kept for the guild check, as after an opener.
        lastSend = GetTime()
        -- Shown as "sending" until the echo: the game delivers about one
        -- whisper a second, so behind queued openers the echo can take a while.
        entry = { text = text, t = GetTime() }
        outgoing[full] = outgoing[full] or {}
        table.insert(outgoing[full], entry)
        -- Answering means you read them.
        Guild.MarkRead(full)
        Guild.Changed()
    end
    return ok, why
end

-- Your whispers to this player not in the conversation yet, oldest first:
-- { text, state = "queued" (waiting for the pace) | "sending" (sent, no echo
-- yet) | "unconfirmed" (no echo within Outbox.ECHO_WAIT: it may not have
-- reached them) | "lost" (the throttle dropped it) | "ignoring" (they ignore
-- you) | "notfound" (not online), t (GetTime sent) }.
function Guild.Outgoing(full)
    local out = {}
    if type(full) ~= "string" then return out end
    local now = GetTime()
    for _, e in ipairs(outgoing[full] or {}) do
        local state = e.lost and (e.why or "lost") or (now - e.t >= (Outbox.ECHO_WAIT or 30) and "unconfirmed") or "sending"
        out[#out + 1] = { text = e.text, state = state, t = e.t }
    end
    for _, text in ipairs(Outbox.QueuedFor(Target(full))) do
        out[#out + 1] = { text = text, state = "queued" }
    end
    return out
end

-- Did your whisper reach the game? The echo (CHAT_MSG_WHISPER_INFORM) is
-- the only proof: "sent", at (time of the echo, or of the line when the
-- echo made it) | "sending", sent (within Outbox.ECHO_WAIT, no echo yet) |
-- "unconfirmed", sent (no echo: never shown as sent) | nil (no whisper, or
-- sent before delivery was tracked: nothing known either way).
-- sent: when it went out (nil when not known).
-- Outbox.ECHO_WAIT is read with a fallback: an Outbox.lua from before it
-- (a /reload in the middle of an update) has none.
function Guild.DeliveryTracked(t)
    local g = Guild.Data()
    local since = g and tonumber(g.sentSince)
    return type(t) == "number" and since ~= nil and t >= since
end

function Guild.LineDelivery(r, line)
    if type(r) ~= "table" or type(line) ~= "table" or not line.me then return nil end
    if line.ok then return "sent", line.t end
    -- The opener's line is kept when it went out; its echo marks the record
    -- (an echo from before this line went out belongs to an earlier opener).
    if r.whisper ~= nil and line.text == r.whisper then
        local ok = tonumber(r.sentOk)
        if ok and ok >= (tonumber(line.t) or 0) then return "sent", ok end
    end
    if not Guild.DeliveryTracked(line.t) then return nil end
    if time() - line.t < (Outbox.ECHO_WAIT or 30) then return "sending", line.t end
    return "unconfirmed", line.t
end

-- The opener's delivery (see LineDelivery).
function Guild.Delivery(r)
    if type(r) ~= "table" or r.whisper == nil then return nil end
    local chat = r.chat or {}
    for i = #chat, 1, -1 do
        local line = chat[i]
        if type(line) == "table" and line.me and line.text == r.whisper then return Guild.LineDelivery(r, line) end
    end
    local sent, ok = tonumber(r.echoT), tonumber(r.sentOk)
    if ok and ok >= (sent or 0) then return "sent", ok end
    if not Guild.DeliveryTracked(sent) then return nil end
    if time() - sent < (Outbox.ECHO_WAIT or 30) then return "sending", sent end
    return "unconfirmed", sent
end

-- A whisper with a hidden sender came at or after `t` (time()), this session.
function Guild.HiddenSenderSince(t)
    local at = Cold.hiddenSenderAt
    return at ~= nil and type(t) == "number" and at >= t
end

-- Called only from a click: one party invite to one player.
function Guild.PartyInvite(full)
    if type(full) ~= "string" then return false end
    return (Outbox.PartyInvite(Target(full)))
end

-- The unit token showing this player (target, mouseover, focus), or nil.
local function UnitOf(full)
    for _, unit in ipairs({ "target", "mouseover", "focus" }) do
        if S.Call(UnitIsPlayer, unit) then
            local name, realm = S.CallMulti(2, UnitName, unit)
            if type(name) == "string" and FullName(name, realm) == full then return unit end
        end
    end
end

-- Every unit that may show another player: a level read there is current.
local LOOK_UNITS = { "target", "mouseover", "focus" }
for i = 1, 4 do LOOK_UNITS[#LOOK_UNITS + 1] = "party" .. i end
for i = 1, 40 do LOOK_UNITS[#LOOK_UNITS + 1] = "raid" .. i end
for i = 1, 40 do LOOK_UNITS[#LOOK_UNITS + 1] = "nameplate" .. i end

-- Brings a recruit's level, class, race and zone up to date. From the
-- roster when they are a member, else from a unit showing them, else one
-- /who for that one name (only when the /who wait is over and no search is
-- out). localOnly: never the /who (selecting a conversation sends nothing;
-- the /who goes only from the Look up button's click). Returns where from:
-- "roster", "unit", "who", or nil and why no /who went: "local", "noapi",
-- "wait" (the game's pace), "pending" (a search is still out), "failed".
function Guild.LookUp(full, localOnly)
    local r = type(full) == "string" and Recruit(full)
    if not r then return nil end
    local g = Guild.Data()
    local m = g and g.members[full]
    if m then
        if Freshen(r, { level = m.level, classFile = m.classFile, zone = m.zone }) then
            ns.Data.Bump("guild.replies")
            Guild.Changed()
        end
        return "roster"
    end
    for _, unit in ipairs(LOOK_UNITS) do
        if S.Call(UnitExists, unit) and S.Call(UnitIsPlayer, unit) then
            local f = ns.ReadPlayerFacts(unit)
            if f and f.name and FullName(f.name, f.realm) == full then
                if Freshen(r, { level = f.level, classFile = f.classFile, race = f.race }) then
                    ns.Data.Bump("guild.replies")
                    Guild.Changed()
                end
                return "unit"
            end
        end
    end
    if localOnly then return nil, "local" end
    local send = WhoAPI()
    if not send then return nil, "noapi" end
    if whoPending and GetTime() - whoPending.t <= WHO_WAIT then return nil, "pending" end
    if Guild.WhoWait() > 0 then return nil, "wait" end
    if not Guild.QuietWho(send, 'n-"' .. Target(full) .. '"') then return nil, "failed" end
    lastWho = GetTime()
    whoPending = { t = GetTime(), look = true, full = full }
    return "who"
end

-- How a Battle.net friend request can reach this player: the game only
-- offers it for guild members and for a unit you can see. Returns the
-- function and its argument, or nil and why not.
function Guild.BattleNetRoute(full)
    if type(BNFeaturesEnabledAndConnected) == "function" and not S.Call(BNFeaturesEnabledAndConnected) then
        return nil, "Battle.net is not connected."
    end
    if MemberOfMine(full) and type(BNCheckBattleTagInviteToGuildMember) == "function" then
        return BNCheckBattleTagInviteToGuildMember, Target(full)
    end
    local unit = UnitOf(full)
    if unit and type(BNCheckBattleTagInviteToUnit) == "function" then return BNCheckBattleTagInviteToUnit, unit end
    if type(BNCheckBattleTagInviteToGuildMember) ~= "function" and type(BNCheckBattleTagInviteToUnit) ~= "function" then
        return nil, "This client has no Battle.net friend request."
    end
    return nil, "The game sends a Battle.net request only to a guild member or a player you target."
end

-- Called only from a click: asks the game for its Battle.net friend request
-- window (you confirm it there).
function Guild.BattleNetInvite(full)
    local fn, arg = Guild.BattleNetRoute(full)
    if not fn then
        ns.Print(arg)
        return false
    end
    return (pcall(fn, arg))
end

local function HasReportWindow()
    return type(ReportFrame) == "table" and type(ReportFrame.InitiateReport) == "function"
        and type(ReportInfo) == "table" and type(ReportInfo.CreateReportInfoFromType) == "function"
        and type(PlayerLocation) == "table" and type(Enum) == "table" and type(Enum.ReportType) == "table"
end

-- What the game's report window can be opened on: "chat" and the line ID of
-- their last whisper this session (a report on that message, as from the
-- chat window's right-click), else "player" and their GUID. Being ignored
-- by them does not stop a report. Returns nil and why not.
function Guild.ReportRoute(full)
    if not HasReportWindow() then
        return nil, "This client has no report window: right-click their name in the chat window instead."
    end
    local line = full and lastLine[full]
    if line and type(PlayerLocation.CreateFromChatLineID) == "function" and Enum.ReportType.Chat then
        return "chat", line
    end
    local r = full and Recruit(full)
    if r and r.guid and type(PlayerLocation.CreateFromGUID) == "function" and Enum.ReportType.InWorld then
        return "player", r.guid
    end
    return nil, "Nothing to report from: the game gives a message to report only for whispers since your last login or reload."
end

-- Called only from a click: opens the game's report window for this player
-- (you pick the reason and send it there; the addon never sends a report).
function Guild.Report(full)
    local kind, arg = Guild.ReportRoute(full)
    if not kind then
        ns.Print(arg)
        return false
    end
    return (pcall(function()
        local info = ReportInfo:CreateReportInfoFromType(kind == "chat" and Enum.ReportType.Chat or Enum.ReportType.InWorld)
        local where = kind == "chat" and PlayerLocation:CreateFromChatLineID(arg) or PlayerLocation:CreateFromGUID(arg)
        ReportFrame:InitiateReport(info, Target(full), where)
    end))
end

-- True once you wrote to a recruit yourself (anything but the opening whisper).
local function Talking(r)
    for _, line in ipairs(r.chat or {}) do
        if line.me and line.text ~= r.whisper then return true end
    end
    return false
end

-- Chat filter: keeps the recruiting spam out of the chat window (it is in
-- the Replies tab): your opening whisper, and their answers until you write
-- back yourself. Once you do, the conversation shows in chat as usual.
-- A secret name or text is shown.
local function FilterWhisper(_, event, text, name)
    if not db().guildHideChat then return false end
    local r = InvitedRecruit(name, true)
    text = S.Value(text)
    if not r or type(text) ~= "string" then return false end
    if event == "CHAT_MSG_WHISPER_INFORM" then return text == r.whisper end
    -- Forever: their answer is what you type the invite on: always shown.
    if Guild.WhisperFirst then return false end
    return not Talking(r)
end

-- The game's lines about an invite you sent ("You have invited...",
-- "... declines", offline, already in a guild) for players you invited.
local RECRUIT_LINES = { invite = true, declined = true, guilded = true, pending = true, notfound = true }
-- Lines worth seeing in a wall of declines: setting, color state. A colored
-- line is never hidden (you asked to see it). A secret line is left as it is.
local STANDOUT = { join = { "guildColorJoin", "safe" }, guilded = { "guildColorGuilded", "title" } }
local function FilterSystem(_, _, text, ...)
    local kind, name = MatchSystem(text)
    if not kind then return false end
    local mark = STANDOUT[kind]
    if mark and db()[mark[1]] then
        return false, ns.ColorCode(mark[2]) .. S.Value(text) .. "|r", ...
    end
    if not db().guildHideChat then return false end
    -- Forever: you type the invite, so every answer to it is yours to read
    -- (not found, already in a guild, declined). Only an opener's "No player
    -- named" stays hidden: a wall of them is noise, and the row says it.
    if Guild.WhisperFirst then
        if kind ~= "notfound" then return false end
        Calls.whisperMiss = Calls.whisperMiss or Pattern(ERR_CHAT_PLAYER_NOT_FOUND_S or "No player named '%s' is currently playing.")
        if not S.Value(text):match(Calls.whisperMiss) then return false end
    end
    return RECRUIT_LINES[kind] == true and InvitedRecruit(name) ~= nil
end
Guild.FilterWhisper, Guild.FilterSystem = FilterWhisper, FilterSystem

local function RegisterChatFilters()
    local add = (ChatFrameUtil and type(ChatFrameUtil.AddMessageEventFilter) == "function" and ChatFrameUtil.AddMessageEventFilter)
        or ChatFrame_AddMessageEventFilter
    if type(add) ~= "function" then return end
    pcall(add, "CHAT_MSG_WHISPER", FilterWhisper)
    pcall(add, "CHAT_MSG_WHISPER_INFORM", FilterWhisper)
    pcall(add, "CHAT_MSG_SYSTEM", FilterSystem)
end

---------------------------------------------------------------------------
-- Roster
---------------------------------------------------------------------------
-- Asks for the roster and the guild event log (login, window open, the
-- Refresh button; never on a timer).
-- Seconds since the client last sent GUILD_ROSTER_UPDATE (its member list is that old); nil before the first.
function Guild.RosterAge()
    if not Calls.rosterEventAt then return nil end
    return math.max(0, GetTime() - Calls.rosterEventAt)
end

function Guild.RequestRoster()
    if not Guild.Mine() then return end
    local fn = Fn(GI(), "GuildRoster", "GuildRoster")
    if fn then pcall(fn) end
    local log = Fn(GI(), "QueryGuildEventLog", "QueryGuildEventLog")
    if log then pcall(log) end
end

local function Hint(full, kinds)
    local h = hints[full]
    if h and kinds[h.kind] and time() - h.t <= HINT_SECONDS then return h end
end

-- Returns the entry: the roster read adds when it could have happened (lo /
-- hi) and the rank indexes (ro / rn) for the session export (GuildChat.lua).
local function Log(g, kind, full, from, to, by)
    local e = { t = time(), k = kind, n = full, from = from, to = to, by = by, c = ns.Store.Me() }
    g.log[#g.log + 1] = e
    local extra = #g.log - MAX_LOG
    if extra > 50 then
        for i = 1, MAX_LOG do g.log[i] = g.log[i + extra] end
        for i = #g.log, MAX_LOG + 1, -1 do g.log[i] = nil end
    end
    -- Seen while recording: the export's span reaches this entry.
    if ns.GuildChat then ns.SafeCall(ns.GuildChat.Touch) end
    return e
end

-- Seconds since a member was last online from (years, months, days, hours).
local function OfflineSeconds(y, mo, d, h)
    if type(y) ~= "number" and type(mo) ~= "number" and type(d) ~= "number" and type(h) ~= "number" then return nil end
    return (((y or 0) * 365 + (mo or 0) * 30 + (d or 0)) * 24 + (h or 0)) * 3600
end

-- Reads the whole roster; returns false (nothing changed) when the read is
-- incomplete, so a half-loaded roster never logs members as gone. The second
-- return is whether anything the window shows changed (big guilds send
-- roster updates every few seconds; redrawing on each one lags).
-- The read, as columns reused from read to read (filled before any use, never
-- kept): a table per member every 2 s was most of a big guild's roster garbage.
local rows = { n = 0 }
for _, k in ipairs({ "full", "rankName", "rank", "level", "zone", "note", "online", "offline", "classFile" }) do rows[k] = {} end

-- In the background (the tick's "guild:roster" job, out of combat) it pauses
-- every Calls.ROSTER_STEP members (Data.Step): a big guild's whole read was
-- several ms in one frame, at every roster update. It goes in three parts:
-- 1. It copies the roster. A roster update meanwhile ends it with nil (read
--    again), so a read never mixes two rosters; so does a copy that spanned
--    frames and then finds a name twice or a different count (the roster
--    sorted again under it). Last online is asked only of a member offline
--    now who was online, new, missing or without one at the last read: the
--    game gives it in whole hours, and the time kept from then still holds.
-- 2. It compares the copy with the record, in steps, and writes nothing.
-- 3. It writes the rows that differ and the members gone in one go, in one
--    frame, so nothing ever sees a record half written.
-- Called directly, or with whole (updates kept restarting it), the copy is
-- taken in one go.
Calls.ROSTER_STEP, Calls.ROSTER_RESTARTS, Calls.rosterGen = 24, 3, 0
-- Its share of a frame (ms): it starts in the first frames after a login,
-- beside the login's own work there, so it keeps well under Data's 2 ms.
Calls.ROSTER_MS = 0.5
-- Its helpers in a block of their own (this file has no top-level local left).
do
local ReadRosterSteps
function Guild.ReadRoster(whole)
    local memo = Guild.readMemo
    local owner = coroutine.running() or memo
    memo.owner, memo.realm, memo.split = owner, nil, nil
    -- A direct call is guarded so an error leaves no memo behind; a read in a
    -- job is not (it pauses, and Lua 5.1 cannot pause inside pcall): the job's
    -- next read sets the memo afresh.
    local done, ok, changed = true, nil, nil
    if owner == memo then
        done, ok, changed = pcall(ReadRosterSteps, whole)
    else
        ok, changed = ReadRosterSteps(whole)
    end
    if memo.owner == owner then memo.owner, memo.realm, memo.split = nil, nil, nil end
    if not done then error(ok, 0) end
    return ok, changed
end

-- One row written to its member (part 3); returns whether anything the
-- window shows changed.
local function WriteRow(g, R, i, m, now, first, ranksStable)
    local full = R.full[i]
    local rowRank, rowRankName, rowLevel, rowZone, rowNote, rowOnline, rowOffline, rowClass =
        R.rank[i], R.rankName[i], R.level[i], R.zone[i], R.note[i], R.online[i], R.offline[i], R.classFile[i]
    local changed = false
    if not m then
        m = { since = now, before = first or nil }
        g.members[full] = m
        changed = true
        if not first then
            local e = Log(g, "join", full, nil, rowRankName)
            -- Not in the previous read: joined between it and this one.
            e.lo, e.rn = g.lastRead, rowRank
            local r = Recruit(full)
            if r and r.status ~= "joined" then r.status, r.t = "joined", now end
        end
    else
        if m.missing then m.missing, m.goneLo, changed = nil, nil, true end
        local level = type(rowLevel) == "number" and rowLevel > 0 and rowLevel or m.level
        if m.rank ~= rowRank or m.level ~= level or m.zone ~= (rowZone or m.zone) or m.note ~= rowNote
            or m.online ~= rowOnline or m.rankName ~= (rowRankName or m.rankName) then
            changed = true
        end
        if ranksStable and type(m.rank) == "number" and m.rank ~= rowRank then
            local kind = rowRank < m.rank and "promote" or "demote"
            local h = Hint(full, { promote = true, demote = true })
            local e = Log(g, kind, full, m.rankName, rowRankName, h and h.by)
            e.lo, e.ro, e.rn = g.lastRead, m.rank, rowRank
            m.rankSince = now
        end
    end
    m.rank, m.rankName, m.classFile = rowRank, rowRankName or m.rankName, rowClass or m.classFile
    m.level = type(rowLevel) == "number" and rowLevel > 0 and rowLevel or m.level
    m.zone, m.note, m.online = rowZone or m.zone, rowNote, rowOnline
    if rowOnline then
        m.lastOnline = now
    elseif rowOffline then
        m.lastOnline = now - rowOffline
        Guild.rosterAsked[full] = true
    end
    return changed
end

-- True when WriteRow would leave m as it is (and return false).
local function RowSame(R, i, m)
    if not m or m.missing or R.online[i] or R.offline[i] then return false end
    local rowLevel, rowRankName, rowClass = R.level[i], R.rankName[i], R.classFile[i]
    local level = type(rowLevel) == "number" and rowLevel > 0 and rowLevel or m.level
    return m.rank == R.rank[i] and m.level == level and m.zone == (R.zone[i] or m.zone) and m.note == R.note[i]
        and m.online == false and m.rankName == (rowRankName or m.rankName) and m.classFile == (rowClass or m.classFile)
end

ReadRosterSteps = function(whole)
    local g = Guild.Data(not whole)
    if not g then return false end
    -- Saved names still being repaired (Guild.RepairLater): read again after.
    if Guild.realmRepair then return nil end
    local total = S.Call(GetNumGuildMembers)
    if type(total) ~= "number" or total <= 0 then return false end
    local gen = Calls.rosterGen
    local Step, STEP = ns.Data.Step, Calls.ROSTER_STEP
    local Value = S.Value
    local R = rows
    local members = g.members
    local seen, spanned, dup = {}, false, false
    -- 1. The copy.
    for i = 1, total do
        if not whole and i % STEP == 0 then
            if Step() then spanned = true end
            if Calls.rosterGen ~= gen then return nil end
        end
        -- One protected call into locals; only the fields read go through the secret check.
        local ok, name, rankName, rankIndex, level, _, zone, note, _, online, _, classFile = pcall(GetGuildRosterInfo, i)
        if not ok then return false end
        name, rankIndex = Value(name), Value(rankIndex)
        if type(name) ~= "string" or name == "" or type(rankIndex) ~= "number" then return false end
        online = Value(online)
        local full = FromFull(name)
        if seen[full] then
            if spanned then return nil end
            dup = true
        end
        seen[full] = true
        local offline
        if not online then
            local m = members[full]
            if not m or m.online ~= false or m.missing or not m.lastOnline or not Guild.rosterAsked[full] then
                offline = OfflineSeconds(S.CallMulti(4, GetGuildRosterLastOnline, i))
            end
        end
        R.full[i], R.rankName[i], R.rank[i], R.level[i] = full, Value(rankName), rankIndex, Value(level)
        R.zone[i], R.note[i], R.online[i], R.offline[i] = Value(zone), Value(note), online and true or false, offline
        R.classFile[i] = Value(classFile)
    end
    -- Past this read's end: nothing kept from a bigger roster before.
    for i = total + 1, R.n do
        R.full[i], R.rankName[i], R.rank[i], R.level[i], R.zone[i], R.note[i], R.online[i], R.offline[i], R.classFile[i] =
            nil, nil, nil, nil, nil, nil, nil, nil, nil
    end
    R.n = total
    if spanned and S.Call(GetNumGuildMembers) ~= total then return nil end

    -- 2. The comparison: the rows to write (every row when a name came twice:
    -- written in order, the last one wins), and the rank names; nothing written.
    local write, nw, ranks = {}, 0, {}
    for i = 1, total do
        if i % STEP == 0 then Step() end
        if dup or not RowSame(R, i, members[R.full[i]]) then nw = nw + 1 write[nw] = i end
        local rowRankName = R.rankName[i]
        if type(rowRankName) == "string" then ranks[R.rank[i]] = rowRankName end
    end
    -- The record swapped under the pauses (another guild, a reset): read again.
    if Guild.Data() ~= g or g.members ~= members then return nil end

    -- 3. The commit, in one go.
    local now = time()
    local numRanks = GuildControlGetNumRanks and S.Call(GuildControlGetNumRanks) or nil
    local ranksStable = g.numRanks == nil or numRanks == nil or numRanks == g.numRanks
    g.numRanks = numRanks or g.numRanks
    local first = g.baseline == nil
    local changed = first or total ~= (g.count or 0)
    for k = 1, nw do
        local i = write[k]
        if WriteRow(g, R, i, members[R.full[i]], now, first, ranksStable) then changed = true end
    end
    for rank, name in pairs(ranks) do g.ranks[rank] = name end
    for full, m in pairs(members) do
        if not seen[full] then
            changed = true
            if not m.missing then
                -- Gone between the last read that had them and this one.
                m.missing, m.goneLo = now, g.lastRead
            elseif now - m.missing >= LEAVE_CONFIRM then
                local h = Hint(full, { kick = true, leave = true })
                local e = Log(g, h and h.kind == "kick" and "kick" or "leave", full, m.rankName, nil, h and h.by)
                e.lo, e.hi, e.ro = m.goneLo, m.missing, m.rank
                members[full] = nil
            end
        end
    end
    g.baseline = g.baseline or now
    g.lastRead, g.count = now, total
    return true, changed
end
end

-- Days since a member was online: 0 when online now, nil when unknown.
function Guild.DaysOffline(m)
    if m.online then return 0 end
    if not m.lastOnline then return nil end
    return math.max(0, (time() - m.lastOnline) / 86400)
end

-- Days a member has been in the guild, and whether that is a lower bound
-- (they were there before TALOD first read the roster).
function Guild.DaysIn(m)
    return math.max(0, (time() - (m.since or time())) / 86400), m.before == true
end

-- filter: "all", "online", "inactive".
function Guild.Roster(filter)
    local g = Guild.Data()
    local out = {}
    if not g then return out end
    local limit = db().guildInactiveDays or 30
    for full, m in pairs(g.members) do
        local days = Guild.DaysOffline(m)
        local keep = filter ~= "online" and filter ~= "inactive"
            or (filter == "online" and m.online)
            or (filter == "inactive" and days ~= nil and days >= limit)
        if keep then out[#out + 1] = { full = full, m = m, days = days } end
    end
    -- Rank, then name (a text key: one C sort for hundreds of members).
    return ns.Utils.SortBy(out, function(x) return string.format("%03d", x.m.rank or 99) .. x.full end)
end

function Guild.Log()
    local g = Guild.Data()
    return g and g.log or {}
end

function Guild.RankName(index)
    local g = Guild.Data()
    local name = g and g.ranks[index]
    if not name and GuildControlGetRankName then name = S.Call(GuildControlGetRankName, index + 1) end
    return type(name) == "string" and name or ("Rank " .. tostring(index))
end

function Guild.NumRanks()
    local g = Guild.Data()
    local n = GuildControlGetNumRanks and S.Call(GuildControlGetNumRanks)
    if type(n) == "number" and n > 0 then return n end
    local top = -1
    for i in pairs(g and g.ranks or {}) do if i > top then top = i end end
    return top + 1
end

---------------------------------------------------------------------------
-- Recruiters: who invited whom, who joined, who stayed
---------------------------------------------------------------------------
-- The game's guild event log ("X invited Y", "Y joined", "Y left", "X
-- removed Y") covers every member, addon or not, but only its last entries
-- and with times as "N days / hours ago". Each read is merged into
-- g.events, so the history grows past what the game keeps. Two entries are
-- the same when kind and names match and the times are within the log's
-- precision (2 h, or a day plus 10 % once it counts in days).
local QUICK_QUIT_DAYS = 7
Guild.QUICK_QUIT_DAYS = QUICK_QUIT_DAYS

local function Tolerance(age)
    if age < 86400 then return 2 * 3600 end
    return 86400 + age * 0.1
end

-- Entries already kept, by kind and names (Guild.EventKey), to tell whether
-- one more is the same entry seen again: a time within the tolerance of one
-- of them. ReadEventLog merges each read of the game's log with it, and
-- Guild.RepairGuild the two copies of a guild kept under two keys.
function Guild.EventKey(k, a, b) return k .. "\1" .. (a or "") .. "\1" .. (b or "") end

function Guild.EventIndex(now)
    local times, ix = {}, {}
    function ix.Add(key, t)
        local list = times[key]
        if not list then list = {} times[key] = list end
        list[#list + 1] = t
    end
    function ix.Has(key, t)
        for _, t2 in ipairs(times[key] or {}) do
            if math.abs(t2 - t) <= Tolerance(math.max(0, now - math.min(t2, t))) then return true end
        end
        return false
    end
    return ix
end

-- Each entry of g.events is one string, "t|k|a|b|rank" (Store.PackList):
-- a busy guild's log holds thousands, and a table per entry cost four
-- times the memory. Read through Guild.Event / Guild.Events (tables from
-- before guild v3 are read too).
function Guild.PackEvent(e)
    return St.PackList({ e.t, e.k, e.a, e.b, e.rank }, 5, "|")
end

local Unpack = St.UnpackValue

function Guild.Event(s)
    if type(s) ~= "string" then return s end
    -- One match for the five fields (a history is decoded whole for Recruiters).
    local t, k, a, b, rank = s:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if not t then
        local f = St.SplitList(s, "|")
        t, k, a, b, rank = f[1] or "", f[2] or "", f[3] or "", f[4] or "", f[5] or ""
    end
    return { t = Unpack(t), k = Unpack(k), a = Unpack(a), b = Unpack(b), rank = Unpack(rank) }
end

local function EventTime(s)
    if type(s) == "table" then return tonumber(s.t) or 0 end
    return tonumber(s:match("^n([^|]*)")) or 0
end
Guild.EventTime = EventTime

-- for i, e in Guild.Events(g): every entry decoded, oldest first.
function Guild.Events(g)
    local list, i = type(g) == "table" and g.events or {}, 0
    return function()
        i = i + 1
        local s = list[i]
        if s == nil then return nil end
        return i, Guild.Event(s)
    end
end

-- Cleanup rule: event log entries older than the cutoff. Recruiter stats
-- and memberships then start at the cutoff; eventsSince moves with it, so
-- officers' checks (GuildSync) never treat the dropped time as seen.
-- keep (archive): key the guild, value the event's packed string.
function Guild.DropOldEvents(cutoff, apply, keep)
    local root = db().guild
    local n = 0
    for gkey, g in pairs(type(root) == "table" and type(root.guilds) == "table" and root.guilds or {}) do
        local list = type(g.events) == "table" and g.events or {}
        local old = 0
        while list[old + 1] ~= nil and EventTime(list[old + 1]) < cutoff do old = old + 1 end
        n = n + old
        if apply and old > 0 then
            if keep then
                for i = 1, old do
                    local s = list[i]
                    keep(gkey, type(s) == "string" and s or Guild.PackEvent(s) or s)
                end
            end
            local j = 0
            for i = old + 1, #list do j = j + 1 list[j] = list[i] end
            for i = #list, j + 1, -1 do list[i] = nil end
            g.eventsSince = math.max(tonumber(g.eventsSince) or 0, cutoff)
        end
    end
    return n
end

-- Store migration (guild v3): every guild's table entries packed.
function Guild.PackEvents(root)
    for _, g in pairs(type(root) == "table" and type(root.guilds) == "table" and root.guilds or {}) do
        for i, e in ipairs(type(g.events) == "table" and g.events or {}) do
            if type(e) == "table" then g.events[i] = Guild.PackEvent(e) or e end
        end
    end
end

function Guild.ReadEventLog()
    local g = Guild.Data()
    if not g then return false end
    local count = Fn(GI(), "GetNumGuildEvents", "GetNumGuildEvents")
    local info = Fn(GI(), "GetGuildEventInfo", "GetGuildEventInfo")
    local n = count and S.Call(count)
    if type(n) ~= "number" or not info then return false end
    g.events = g.events or {}
    local now, added = time(), 0
    -- The entries a new one is compared with (the last 400), decoded once and
    -- grouped by kind and names: the game answers every window open with its
    -- whole log, and a scan of all 400 per game entry cost ~30 ms a read.
    local recent, Key = Guild.EventIndex(now), Guild.EventKey
    for j = math.max(1, #g.events - 400), #g.events do
        local e = Guild.Event(g.events[j])
        if type(e) == "table" and type(e.k) == "string" and type(e.t) == "number" then recent.Add(Key(e.k, e.a, e.b), e.t) end
    end
    local first = #g.events + 1
    for i = 1, n do
        local k, p1, p2, rank, y, mo, d, h = S.CallMulti(8, info, i)
        if type(k) == "string" and type(p1) == "string" and p1 ~= "" then
            local t = now - (OfflineSeconds(y, mo, d, h) or 0)
            local a, b = FullName(p1), (type(p2) == "string" and p2 ~= "") and FullName(p2) or nil
            if not recent.Has(Key(k, a, b), t) then
                local e = { t = t, k = k, a = a, b = b, rank = type(rank) == "string" and rank or nil }
                recent.Add(Key(k, a, b), t)
                g.events[#g.events + 1] = Guild.PackEvent(e)
                added = added + 1
            end
        end
    end
    if added > 0 then
        -- Oldest first: each new entry moves back past the newer ones (a few
        -- steps; the list before them is already in order). Equal times keep
        -- their order.
        local list = g.events
        for i = first, #list do
            local s, t, j = list[i], EventTime(list[i]), i - 1
            while j >= 1 and EventTime(list[j]) > t do list[j + 1] = list[j] j = j - 1 end
            list[j + 1] = s
        end
    end
    g.eventsRead = now
    g.eventsSince = g.eventsSince or (g.events[1] and EventTime(g.events[1])) or now
    return true, added
end

-- Every membership: { who, inviter, joined, left, how ("quit"/"removed"), nth }.
-- A join counts for the latest invite of that player before it (from the
-- event log, or your own invite through TALOD); joins and leaves come
-- from the event log and from the roster log, merged when close together.
-- Memberships and Recruiters walk the whole history (thousands of entries in
-- a big guild) and several views ask for them in one redraw, so the result
-- is kept until the data it is built from changes (or a minute passes, for
-- the "days in the guild" of current members and edits this key misses).
local CACHE_SECONDS = 60

-- Several views ask in each redraw: the walk over every recruit (it catches
-- edits that skip Guild.Changed, which the minute's maxAge covers anyway)
-- runs at most every keyCache.seconds while the guild data version holds.
-- (One table: this file is near Lua 5.1's 200 locals.)
local keyCache = { seconds = 2 }

local function DataKey(g)
    local now, ver = GetTime(), ns.Data.Version("guild")
    if keyCache.g == g and keyCache.ver == ver and now - keyCache.at < keyCache.seconds then return keyCache.text end
    -- The live records are walked; the cold ones are counted as they change
    -- (Cold.State), so a hundred thousand of them cost nothing here. (No
    -- Data.Step: this runs inside the guild source's signature, under pcall.)
    local n, sum = 0, 0
    for _, r in pairs(g.recruits) do
        n = n + 1
        if r.invited and r.by then sum = sum + r.invited end
    end
    local cold = Cold.State(g)
    local e, l = g.events or {}, g.log
    keyCache.g, keyCache.at, keyCache.ver = g, now, ver
    keyCache.text = table.concat({ tostring(g), #e, e[#e] and EventTime(e[#e]) or 0, #l, l[#l] and l[#l].t or 0,
        n + cold.n, sum + cold.sum, g.lastRead or 0, Guild.ColdVersion(g) }, ":")
    return keyCache.text
end

local function Cached(name, g, build)
    return ns.Data.Memo("guild:" .. name, ns.Data.Key("guild") .. "|" .. DataKey(g), function() return build(g) end, CACHE_SECONDS)
end

-- Callers read the result; it is shared until the data changes.
function Guild.Memberships()
    local g = Guild.Data()
    if not g then return {} end
    return Cached("memberships", g, Guild.BuildMemberships)
end

-- Entries of one player within the tolerance are one event (the game's log
-- and the roster log both see a join).
function Cold.AddMerged(list, who, entry, now)
    list[who] = list[who] or {}
    for _, e in ipairs(list[who]) do
        if math.abs(e.t - entry.t) <= Tolerance(math.max(0, now - entry.t)) then
            e.by = e.by or entry.by
            return
        end
    end
    table.insert(list[who], entry)
end

-- Invites, joins and leaves per player from the game's event log and the
-- roster log (joins oldest first). Decoding thousands of events was most of
-- every Memberships build, and the logs only grow at their end: kept until
-- an entry is added or a day passes (Tolerance widens with age). Callers
-- must not change it.
function Cold.BuildEventSummary(g)
    local invites, joins, leaves = {}, {}, {}
    local now = time()
    for i, e in Guild.Events(g) do
        Step(i)
        if e.k == "invite" and e.b then Cold.AddMerged(invites, e.b, { t = e.t, by = e.a }, now)
        elseif e.k == "join" then Cold.AddMerged(joins, e.a, { t = e.t }, now)
        elseif e.k == "quit" then Cold.AddMerged(leaves, e.a, { t = e.t, how = "quit" }, now)
        elseif e.k == "remove" and e.b then Cold.AddMerged(leaves, e.b, { t = e.t, how = "removed", by = e.a }, now) end
    end
    for i, e in ipairs(g.log) do
        Step(i)
        if e.k == "join" then Cold.AddMerged(joins, e.n, { t = e.t }, now)
        elseif e.k == "leave" then Cold.AddMerged(leaves, e.n, { t = e.t, how = "quit" }, now)
        elseif e.k == "kick" then Cold.AddMerged(leaves, e.n, { t = e.t, how = "removed", by = e.by }, now) end
    end
    local n = 0
    for _, list in pairs(joins) do
        n = n + 1
        Step(n)
        table.sort(list, function(x, y) return x.t < y.t end)
    end
    -- Kept: invites and leaves of players who joined (all Memberships reads)
    -- and, for Recruiters, who each player invited as one set per recruiter.
    -- A list per invitee kept for a long history was megabytes.
    local invitedBy = {}
    local ji, jl = {}, {}
    for who, list in pairs(invites) do
        for _, inv in ipairs(list) do
            if inv.by then
                local set = invitedBy[inv.by]
                if not set then set = {} invitedBy[inv.by] = set end
                set[who] = true
            end
        end
        if joins[who] then ji[who] = list end
    end
    for who, list in pairs(leaves) do if joins[who] then jl[who] = list end end
    return { invites = ji, joins = joins, leaves = jl, invitedBy = invitedBy }
end

function Guild.EventSummary(g)
    local e, l = g.events or {}, g.log or {}
    local key = tostring(g) .. ":" .. #e .. ":" .. (e[#e] and EventTime(e[#e]) or 0) .. ":" .. #l .. ":" .. (l[#l] and l[#l].t or 0)
        .. ":" .. math.floor(time() / 86400)
    return ns.Data.Memo("guild:eventsummary", key, function() return Cold.BuildEventSummary(g) end)
end

-- The invite kept on every cold record (who, when, by whom) as three arrays:
-- read from the strings once per change of the cold records, not on every
-- membership rebuild after a live change. Callers must not change it.
function Guild.ColdInvites(g)
    return ns.Data.Memo("guild:coldinvites", tostring(g) .. ":" .. Guild.ColdVersion(g), function()
        -- asked: the places of players only messaged (Forever), no invite sent.
        local names, ts, bys, asked = {}, {}, {}, {}
        for i, full in ipairs(Cold.Names(g)) do
            Step(i)
            local status, invited, by = Cold.Stat(g.cold[full] or "", g)
            if invited and by then
                local n = #names + 1
                names[n], ts[n], bys[n] = full, tonumber(invited) or 0, by
                if status == "asked" then asked[n] = true
                elseif Guild.WhisperFirst and status == "notfound"
                    and (tonumber(Unp(Cold.Raw(g.cold[full], Cold.at.invites) or "")) or 0) == 0 then
                    -- "No player named..." after the opener, never invited: still only whispered.
                    asked[n] = true
                end
            end
        end
        return { names = names, ts = ts, bys = bys, asked = asked }
    end)
end

function Guild.BuildMemberships(g)
    local summary = Guild.EventSummary(g)
    local invites, joins, leaves = summary.invites, summary.joins, summary.leaves
    -- The recruit records' invites, kept apart from the log's (both are
    -- searched below; the log's entry wins a tie, as it did when they were merged).
    local rinvites = {}
    local now = time()
    -- Only players who joined matter here: a table per old invite was garbage on every rebuild.
    for full, rec in pairs(g.recruits) do
        if rec.invited and rec.by and joins[full] then Cold.AddMerged(rinvites, full, { t = rec.invited, by = rec.by }, now) end
    end
    local ci = Guild.ColdInvites(g)
    for i = 1, #ci.names do
        Step(i)
        local who = ci.names[i]
        if joins[who] then Cold.AddMerged(rinvites, who, { t = ci.ts[i], by = ci.bys[i] }, now) end
    end
    local out, n = {}, 0
    for who, list in pairs(joins) do
        n = n + 1
        Step(n)
        for i, j in ipairs(list) do
            local inviter, best = nil, -math.huge
            for _, inv in ipairs(invites[who] or {}) do
                if inv.t <= j.t + 2 * 3600 and inv.t > best then inviter, best = inv.by, inv.t end
            end
            for _, inv in ipairs(rinvites[who] or {}) do
                if inv.t <= j.t + 2 * 3600 and inv.t > best then inviter, best = inv.by, inv.t end
            end
            local nextJoin = list[i + 1] and list[i + 1].t or math.huge
            local left, how
            for _, l in ipairs(leaves[who] or {}) do
                if l.t >= j.t - 2 * 3600 and l.t < nextJoin and (not left or l.t < left) then left, how = l.t, l.how end
            end
            out[#out + 1] = { who = who, inviter = inviter, joined = j.t, left = left, how = how, nth = i }
        end
    end
    table.sort(out, function(x, y) return x.joined > y.joined end)
    return out
end

-- Per inviter: invitedCount (people), joined (people), here (still
-- members), left (memberships that ended), quick (ended within
-- QUICK_QUIT_DAYS), rejoins (people who joined more than once), days
-- (average days in the guild), list (their memberships).
function Guild.Recruiters()
    local g = Guild.Data()
    if not g then return {} end
    return Cached("recruiters", g, Guild.BuildRecruiters)
end

function Guild.BuildRecruiters(g)
    local stats = {}
    local function Stat(by)
        stats[by] = stats[by] or { by = by, invited = {}, joinedSet = {}, joined = 0, here = 0, left = 0, quick = 0,
            rejoins = 0, daysSum = 0, daysN = 0, list = {} }
        return stats[by]
    end
    -- Invites from the logs' summary and the cold arrays: nothing decoded here.
    for by, set in pairs(Guild.EventSummary(g).invitedBy) do
        local into = Stat(by).invited
        for who in pairs(set) do into[who] = true end
    end
    for full, rec in pairs(g.recruits) do
        -- Only real invites: a player just asked (Forever) was not invited, and one who then
        -- turned out offline with no invite typed is the same.
        local whisperOnly = Guild.WhisperFirst and (rec.status == "asked" or (rec.status == "notfound" and (rec.invites or 0) == 0))
        if rec.invited and rec.by and not whisperOnly then Stat(rec.by).invited[full] = true end
    end
    local ci = Guild.ColdInvites(g)
    for i = 1, #ci.names do
        Step(i)
        if not ci.asked[i] then Stat(ci.bys[i]).invited[ci.names[i]] = true end
    end
    local joinsOf = {}
    for i, m in ipairs(Guild.Memberships()) do
        Step(i)
        joinsOf[m.who] = (joinsOf[m.who] or 0) + 1
        if m.inviter then
            local st = Stat(m.inviter)
            st.list[#st.list + 1] = m
            if not st.joinedSet[m.who] then st.joinedSet[m.who] = true st.joined = st.joined + 1 end
            local member = g.members[m.who] ~= nil and not g.members[m.who].missing
            local stay = ((m.left or time()) - m.joined) / 86400
            if m.left then
                st.left = st.left + 1
                if stay < QUICK_QUIT_DAYS then st.quick = st.quick + 1 end
            elseif member then
                st.here = st.here + 1
            end
            st.daysSum, st.daysN = st.daysSum + math.max(0, stay), st.daysN + 1
        end
    end
    local out = {}
    for _, st in pairs(stats) do
        local n = 0
        for _ in pairs(st.invited) do n = n + 1 end
        st.invitedCount = n
        -- Read only for the count: a set of every player invited, per recruiter, kept in the memo was megabytes.
        st.invited = nil
        for who in pairs(st.joinedSet) do
            if (joinsOf[who] or 0) > 1 then st.rejoins = st.rejoins + 1 end
        end
        st.joinedSet = nil
        st.days = st.daysN > 0 and st.daysSum / st.daysN or nil
        out[#out + 1] = st
    end
    table.sort(out, function(a, b)
        if a.here ~= b.here then return a.here > b.here end
        if a.joined ~= b.joined then return a.joined > b.joined end
        return a.by < b.by
    end)
    return out
end

-- Who invited a member (their latest membership), and that membership.
function Guild.InvitedBy(full)
    for _, m in ipairs(Guild.Memberships()) do
        if m.who == full then return m.inviter, m end
    end
end

-- Members someone invited who are still in the guild.
function Guild.RecruitsKept(full)
    for _, st in ipairs(Guild.Recruiters()) do
        if st.by == full then return st.here end
    end
    return 0
end

---------------------------------------------------------------------------
-- Promotion rules: "promote from rank r+1 to rank r when ..."
---------------------------------------------------------------------------
Guild.RULE_DEFAULT = { on = false, level = 1, days = 14, active = 7, recruits = 0 }

function Guild.Rule(target)
    local g = Guild.Data()
    if not g then return nil end
    local r = g.rules[target]
    if not r then
        r = {}
        for k, v in pairs(Guild.RULE_DEFAULT) do r[k] = v end
        g.rules[target] = r
    end
    return r
end

-- The ranks you may promote into: below your own, above the lowest.
function Guild.PromotableRanks()
    local _, _, myRank = Guild.Mine()
    local out = {}
    if type(myRank) ~= "number" then return out end
    for target = myRank + 1, Guild.NumRanks() - 2 do out[#out + 1] = target end
    return out
end

-- Members each person invited who are still in the guild: { [full] = n }.
function Guild.KeptMap()
    local map = {}
    for _, st in ipairs(Guild.Recruiters()) do map[st.by] = st.here end
    return map
end

-- Why a member does not meet their next rank's rule, or nil when they do.
-- kept: Guild.KeptMap(), passed in when checking many members.
function Guild.RuleCheck(m, rule, full, kept)
    if not rule or not rule.on then return "rule off" end
    if type(m.level) ~= "number" or m.level < (rule.level or 1) then return "level" end
    local days, lowerBound = Guild.DaysIn(m)
    if days < (rule.days or 0) then return lowerBound and "days unknown" or "days" end
    local off = Guild.DaysOffline(m)
    if off == nil then return "last online unknown" end
    if off > (rule.active or 0) then return "inactive" end
    if (rule.recruits or 0) > 0 then
        local n = full and (kept and (kept[full] or 0) or Guild.RecruitsKept(full)) or 0
        if n < rule.recruits then return "recruits" end
    end
    return nil
end

function Guild.PromotionCandidates()
    local g = Guild.Data()
    local out = {}
    if not g then return out end
    local kept = Guild.KeptMap()
    for _, target in ipairs(Guild.PromotableRanks()) do
        local rule = g.rules[target]
        if rule and rule.on then
            for full, m in pairs(g.members) do
                if m.rank == target + 1 and not m.missing and Guild.RuleCheck(m, rule, full, kept) == nil then
                    out[#out + 1] = { full = full, m = m, target = target }
                end
            end
        end
    end
    table.sort(out, function(a, b)
        if a.target ~= b.target then return a.target < b.target end
        return a.full < b.full
    end)
    return out
end

---------------------------------------------------------------------------
-- Rank changes the game refuses. A refused call raises no Lua error: the
-- game fires ADDON_ACTION_FORBIDDEN (only its own UI may call it) or
-- ADDON_ACTION_BLOCKED (needs a click) inside the call, which then returns
-- as if it worked, and names the function "UNKNOWN()". So the call notes
-- which API it is making, and a forbidden one is remembered for this game
-- build: the menu greys those ranks out instead of failing silently.
---------------------------------------------------------------------------
local calling, refused

local function Build()
    local _, build = S.CallMulti(2, GetBuildInfo)
    return tostring(build or "?")
end

-- True when the game forbade this API ("promote", "demote", "setRank") to addons.
function Guild.Refused(api)
    local r = db().guildRefused
    return type(r) == "table" and r.build == Build() and r[api] == true
end

-- One call of a rank API. Returns ok, and the refusal event when the game refused it.
local function CallRankApi(api, fn, ...)
    calling, refused = api, nil
    local ok = pcall(fn, ...)
    calling = nil
    if refused then
        if refused == "ADDON_ACTION_FORBIDDEN" then
            local r = db().guildRefused
            if type(r) ~= "table" or r.build ~= Build() then r = { build = Build() } db().guildRefused = r end
            r[api] = true
        end
        return false, refused
    end
    return ok
end

local function RefusedText(full, refusal)
    if refusal == "ADDON_ACTION_FORBIDDEN" then
        return "the game keeps this rank change to its own guild window: change " .. Guild.Short(full)
            .. "'s rank there. " .. ns.NAME .. " greys it out from now on."
    end
    return "the game blocked the rank change of " .. Guild.Short(full) .. " (it takes it only from a click)."
end

-- A rank change the game took but the roster does not show yet. Until it
-- does, the saved rank is stale: a second click (a double-click on a list
-- row) would promote from the old rank again, one rank too far. So the member
-- waits until a roster read shows a new rank, or RANK_WAIT seconds pass with
-- none (the game did not do it after all). Session only; nothing is queued.
-- (A do block: Guild.lua's main chunk is at Lua's 200-locals limit.)
do
    local RANK_WAIT = 30
    local rankWait = {}   -- [full] = { from = rank at the click, at = GetTime() }

    -- True while a rank change of this member waits for the roster.
    function Guild.RankPending(full)
        local w = rankWait[full]
        if not w then return false end
        local g = Guild.Data()
        local m = g and g.members[full]
        if not m or m.rank ~= w.from or GetTime() - w.at >= RANK_WAIT then
            rankWait[full] = nil
            return false
        end
        return true
    end

    -- After the game took a rank call for this member.
    function Guild.RankSent(full)
        local g = Guild.Data()
        local m = g and g.members[full]
        rankWait[full] = { from = m and m.rank, at = GetTime() }
    end
end

-- Called only from a click: one member, up one rank.
function Guild.Promote(full)
    local g = Guild.Data()
    local m = g and g.members[full]
    if not m then return false end
    if not Guild.Can("promote") then
        ns.Print("your guild rank cannot promote members.")
        return false
    end
    if Guild.RankPending(full) then
        ns.Print(Guild.Short(full) .. "'s last rank change is not in the guild roster yet: nothing sent. Click again once it shows.")
        return false
    end
    local _, _, myRank = Guild.Mine()
    if type(myRank) ~= "number" or type(m.rank) ~= "number" or m.rank - 1 <= myRank then
        ns.Print(Guild.Short(full) .. " cannot be promoted above the rank below yours.")
        return false
    end
    local fn = Fn(GI(), "Promote", "GuildPromote")
    if Guild.Refused("promote") then
        ns.Print(RefusedText(full, "ADDON_ACTION_FORBIDDEN"))
        return false
    end
    local ok, refusal = false, nil
    if fn then ok, refusal = CallRankApi("promote", fn, Target(full)) end
    if not ok then
        ns.Print(refusal and RefusedText(full, refusal) or ("the game did not accept the promotion of " .. Guild.Short(full) .. "."))
        return false
    end
    -- The roster update that follows logs the change.
    Guild.RankSent(full)
    Guild.RequestRoster()
    return true
end

---------------------------------------------------------------------------
-- Rank menu: any rank in one click (right-click a member in the Guild window)
---------------------------------------------------------------------------
-- The game's permission flags of a rank (0 = guild master), or nil when this
-- client does not tell (Classic Era has no C_GuildInfo.GuildControlGetRankFlags).
function Guild.RankFlags(rank)
    local fn = GI() and GI().GuildControlGetRankFlags
    if type(fn) ~= "function" or type(rank) ~= "number" then return nil end
    local ok, t = pcall(fn, rank + 1)
    t = ok and S.Value(t) or nil
    if type(t) ~= "table" then return nil end
    return t
end

-- The guild control flags worth a warning, by index (4, officer chat speak,
-- rides on 3). [VERIFY] the indices on Forever's 12.1 engine.
Guild.RANK_RIGHTS = {
    { 3, "officer chat" }, { 5, "promote" }, { 6, "demote" }, { 7, "invite" }, { 8, "remove members" },
    { 9, "set the message of the day" }, { 11, "read officer notes" }, { 12, "edit officer notes" },
    { 13, "edit guild info" },
}

-- Rights rank `to` has that rank `from` lacks (gained) and the other way
-- (lost), or nil when either rank's rights are unknown.
function Guild.RightsChange(from, to)
    local a, b = Guild.RankFlags(from), Guild.RankFlags(to)
    if not a or not b then return nil end
    local gained, lost = {}, {}
    for _, r in ipairs(Guild.RANK_RIGHTS) do
        local had, has = S.Value(a[r[1]]) == true, S.Value(b[r[1]]) == true
        if has and not had then gained[#gained + 1] = r[2] end
        if had and not has then lost[#lost + 1] = r[2] end
    end
    return gained, lost
end

-- Every rank in order for one member: { rank, name, current, ok, why,
-- gained, lost } (gained / lost nil: rights unknown).
function Guild.RankChoices(full)
    local g = Guild.Data()
    local m = g and g.members[full]
    local out = {}
    if not m or type(m.rank) ~= "number" then return out end
    local _, _, myRank = Guild.Mine()
    for rank = 0, Guild.NumRanks() - 1 do
        local c = { rank = rank, name = Guild.RankName(rank), current = rank == m.rank }
        if not c.current then
            if type(myRank) ~= "number" then c.why = "your rank is unknown"
            elseif m.missing then c.why = "missing from the last roster read"
            elseif m.rank <= myRank then c.why = "their rank is not below yours"
            elseif rank <= myRank then c.why = rank == 0 and "the guild master's rank" or "not below your rank"
            elseif Guild.RankPending(full) then c.why = "the last rank change is not in the roster yet"
            elseif rank < m.rank and not Guild.Can("promote") then c.why = "your rank cannot promote"
            elseif rank > m.rank and not Guild.Can("demote") then c.why = "your rank cannot demote"
            elseif math.abs(rank - m.rank) > 1 and not Fn(nil, nil, "SetGuildMemberRank") then
                c.why = "this client moves one rank per click"
            elseif Guild.Refused(math.abs(rank - m.rank) > 1 and "setRank" or (rank < m.rank and "promote" or "demote")) then
                c.why = "the game lets only its own guild window do this"
            else c.ok = true end
            c.gained, c.lost = Guild.RightsChange(m.rank, rank)
        end
        out[#out + 1] = c
    end
    return out
end

-- The roster index of a member right now (the game's list order changes).
local function RosterIndex(full)
    local total = S.Call(GetNumGuildMembers)
    if type(total) ~= "number" then return nil end
    for i = 1, total do
        local name = S.Call(GetGuildRosterInfo, i)
        if type(name) == "string" and FromFull(name) == full then return i end
    end
end

-- Called only from a click: one member to one rank, one game command. One
-- step is the game's own promote / demote; a jump is SetGuildMemberRank
-- (where that is missing, RankChoices offers only the ranks next to theirs).
function Guild.SetRank(full, target)
    local c
    for _, x in ipairs(Guild.RankChoices(full)) do
        if x.rank == target then c = x end
    end
    if not c or c.current then return false end
    if not c.ok then
        ns.Print(Guild.Short(full) .. " cannot be moved to " .. c.name .. ": " .. c.why .. ".")
        return false
    end
    local g = Guild.Data()
    local from = g and g.members[full] and g.members[full].rank
    if type(from) ~= "number" then return false end
    local ok, refusal = false, nil
    if math.abs(target - from) == 1 then
        local up = target < from
        local fn = up and Fn(GI(), "Promote", "GuildPromote") or Fn(GI(), "Demote", "GuildDemote")
        if fn then ok, refusal = CallRankApi(up and "promote" or "demote", fn, Target(full)) end
    else
        local fn = Fn(nil, nil, "SetGuildMemberRank")
        local index = RosterIndex(full)
        -- The game counts ranks from 1 here (1 = guild master).
        if fn and index then ok, refusal = CallRankApi("setRank", fn, index, target + 1) end
    end
    if not ok then
        ns.Print(refusal and RefusedText(full, refusal) or ("the game did not accept moving " .. Guild.Short(full) .. " to " .. c.name .. "."))
        return false
    end
    Guild.RankSent(full)
    Guild.RequestRoster()
    return true
end

---------------------------------------------------------------------------
-- Hands Free (guildHandsFree): a mouse click on the open world, one that hit
-- no window and no unit, is the click for the next recruit step. Still one
-- click = one action: the invite of a red row, else a /who once its wait is over,
-- else the whisper to the next player. Each needs your click (the game
-- blocks invites and /who anywhere else), so nothing goes while you do not click.
---------------------------------------------------------------------------
local HANDS_FREE_TRIES = 3     -- players tried per click when one is refused
local HANDS_FREE_GAP = 1       -- seconds between Hands Free steps (world clicks and move keys): presses sooner do nothing
local handsFreeLast            -- { what = "invite" | "whisper" | "who", full, t } (session only)
local presses = {}             -- the last presses while on: { t, button, over, result } (session only)
local MAX_PRESSES = 8
local BLOCK_LIMIT = 3          -- blocked this many times in a row: that action from that input is left alone
local stepping                 -- { source, blocked } while a step's game calls run
local blockStreak = {}         -- ["mouse:who"] = blocked steps in a row (session only)
local leftAlone = {}           -- ["key:invite"] = true: the game blocked it BLOCK_LIMIT times in a row (session only)
local yourClick = {}           -- [full] = source: the game blocked the invite from that input; it waits for another (session only)
local toldBlocked = {}         -- [source] = true: the first blocked invite was explained in chat (session only)
-- A /who the game drops raises no refusal at all: the call returns, no
-- answer ever comes, and the button's 5 s wait would hold your own clicks.
local WHO_ANSWER = 4           -- seconds for a hands-free /who's answer; none = it did not go
local WHO_MISSES = 2           -- unanswered in a row from one input: Hands Free leaves the /who to the button
local handsFreeWho             -- { t, source, pending } for the last hands-free /who (session only)
local whoMisses = {}           -- [source] = unanswered hands-free /who in a row

-- The frame under the cursor: true when it is the open world (nil or
-- WorldFrame), and the frame's name for the trace.
local function OverWorld()
    local focus
    if type(GetMouseFoci) == "function" then
        local ok, list = pcall(GetMouseFoci)
        focus = ok and type(list) == "table" and list[1] or nil
    elseif type(GetMouseFocus) == "function" then
        local ok, f = pcall(GetMouseFocus)
        focus = ok and f or nil
    end
    if focus == nil or focus == WorldFrame then return true, focus and "WorldFrame" or "nothing" end
    local ok, name = pcall(focus.GetName, focus)
    return false, (ok and type(name) == "string") and name or "an unnamed frame"
end

local function Trace(button, over, result)
    table.insert(presses, { t = GetTime(), button = button, over = over, result = result })
    if #presses > MAX_PRESSES then table.remove(presses, 1) end
end

function Guild.HandsFreePresses() return presses end

-- What each input is called in messages and tooltips.
local SOURCE_NAME = { mouse = "world clicks", key = "your move keys", bind = "the recruit key binding" }
local function SourceName(source) return SOURCE_NAME[source] or tostring(source) end
Guild.SourceName = SourceName

-- While the game gives no realm, nothing is recruited: the names would be
-- wrong (0.35.1 whispered "Shiney Zapdos-", which reaches nobody) and there is
-- no guild record to keep them in (Guild.Key). One message for the whole
-- wait, however many presses; it is said again only after the realm came
-- and went. Returns why (nil: the realm is known).
Guild.REALM_WAIT = "Recruiting is waiting for the game to give your realm; names would be wrong without it. "
    .. "Nothing was sent. The recruit key, Next whisper and Hands Free work again as soon as it does."
function Guild.RealmWait()
    local r = MyRealm()
    if r ~= "" then
        Guild.realmSeen, Guild.realmTold = r, nil
        return nil
    end
    if not Guild.realmTold then
        Guild.realmTold = true
        ns.Print(Guild.REALM_WAIT)
    end
    return Guild.REALM_WAIT
end

-- Why a step does nothing right now (nil: it may act). Hands Free's inputs
-- need its toggle; the key binding ("bind") is always on. The invite
-- permission is checked per step: /who needs none.
function Guild.StepBlocked(source)
    if source ~= "bind" and not db().guildHandsFree then return "off" end
    if not Guild.Mine() then return "not in a guild" end
    if (InCombatLockdown and InCombatLockdown()) or S.Call(UnitAffectingCombat, "player") == true then
        return "in combat"
    end
end
function Guild.HandsFreeBlocked() return Guild.StepBlocked("mouse") end

function Guild.HandsFreeLast() return handsFreeLast end

-- The invite queue, oldest ready first. skip: an input the game blocked the
-- invite from (that player waits for another input).
local function ReadyInvites(skip)
    local list = {}
    for full, w in pairs(waiting) do
        if Guild.InviteReady(full) and not (skip and yourClick[full] == skip) then list[#list + 1] = { full = full, at = w.at } end
    end
    table.sort(list, function(a, b)
        if a.at ~= b.at then return a.at < b.at end
        return a.full < b.full
    end)
    return list
end

-- The next ready invite in the queue, sent now. Called only inside a click
-- or key press (the Next invite button, the key binding, Hands Free).
-- Returns the player, or nil.
function Guild.InviteNext(source)
    local list = ReadyInvites(source)
    for i = 1, math.min(#list, HANDS_FREE_TRIES) do
        if Guild.Invite(list[i].full) then return list[i].full end
    end
end

-- The queue at a glance: ready (sendable now), soon (ready within the delay:
-- { full, in }), message (waiting for their opener to go out), blocked
-- (ready, but the game blocked them from a Hands Free input).
function Guild.InviteQueue()
    local q = { ready = 0, soon = {}, message = 0, blocked = 0 }
    local now = GetTime()
    for full, w in pairs(waiting) do
        local r = Recruit(full)
        if r and r.status == "inviting" then
            if now >= w.at then
                q.ready = q.ready + 1
                if yourClick[full] then q.blocked = q.blocked + 1 end
            else
                q.soon[#q.soon + 1] = { full = full, ["in"] = w.at - now }
            end
        end
    end
    for full in pairs(inviteWhy) do
        local r = Recruit(full)
        if r and r.status == "inviting" and not waiting[full] then q.message = q.message + 1 end
    end
    table.sort(q.soon, function(a, b) return a["in"] < b["in"] end)
    return q
end

local function Allowed(source, kind) return not leftAlone[source .. ":" .. kind] end

-- The step one hands-free click takes. Called only inside a click or key
-- press (source "mouse" or "key"). Returns what it did ("invite",
-- "whisper", "who") and the player, or nil and why not.
local function Step(source)
    local blocked = Guild.StepBlocked(source)
    if blocked then return nil, blocked end
    local wait = Guild.RealmWait()
    if wait then return nil, wait end
    local now = GetTime()
    -- Hands Free's own inputs come fast (every click, every step you walk):
    -- one step a second at most, counted from the last step that did
    -- something. The recruit key is a deliberate press: no wait.
    if source ~= "bind" and handsFreeLast and now - handsFreeLast.t < HANDS_FREE_GAP then
        return nil, "too soon (Hands Free waits 1 s between steps)"
    end
    local canInvite = Guild.Can("invite")
    local cands = canInvite and Guild.Candidates() or {}
    local what, who
    if Guild.WhisperFirst then
        -- Forever takes no invite from addons: the next opener, else a /who.
        if canInvite and Allowed(source, "invite") then
            for i, c in ipairs(cands) do
                if i > HANDS_FREE_TRIES then break end
                if Guild.Invite(c.full) then what, who = "whisper", c.full break end
            end
        end
        if not what and Guild.WhoWait() == 0 and Allowed(source, "who") then
            if Guild.Who() then what = "who" end
        end
    else
        -- The invite queue first: its oldest ready invite.
        if canInvite and Allowed(source, "invite") then
            who = Guild.InviteNext(source)
            if who then what = "invite" end
        end
        -- Then a /who as soon as the button's own wait is over.
        if not what and Guild.WhoWait() == 0 and Allowed(source, "who") then
            if Guild.Who() then what = "who" end
        end
        if not what and Allowed(source, "invite") then
            local tries = 0
            for _, c in ipairs(cands) do
                if not c.ready then
                    tries = tries + 1
                    if Guild.Invite(c.full) then
                        local r = Recruit(c.full)
                        what, who = (r and r.status == "inviting") and "whisper" or "invite", c.full
                        break
                    end
                    if tries >= HANDS_FREE_TRIES then break end
                end
            end
        end
    end
    if what then
        handsFreeLast = { what = what, full = who, t = now }
        return what, who
    end
    local whoIn = math.ceil(Guild.WhoWait())
    if not canInvite then return nil, "your rank cannot invite (or the game has not said yet); next /who in " .. whoIn .. " s" end
    if #cands == 0 then return nil, "nobody on the list; next /who in " .. whoIn .. " s" end
    return nil, "nobody on the list could be messaged now"
end

-- The game blocked an invite: the call returned as if it went, so the
-- player does not count as invited: the invite goes back in the queue
-- (ready once their opener is out).
-- Ready again only after Calls.BLOCK_ACK_WAIT: a late "You have invited X" says
-- it went after all. At Calls.MAX_UNCONFIRMED calls it stays counted as sent.
local function InviteBlocked(full, why)
    local r = Recruit(full)
    if not r or r.status ~= "invited" then return false end
    if Calls.Unconfirmed(full) >= Calls.MAX_UNCONFIRMED then return false end
    r.invites = math.max(0, (r.invites or 1) - 1)
    r.ack = nil
    InviteLater(full, why or "blocked", Calls.BLOCK_ACK_WAIT)
    return true
end

-- Is a refusal named `fn` the step's own call? Other calls of the addon can
-- be refused inside the same click (a window redrawn during it): the invite
-- or /who itself still went. A refusal the game does not name may be it.
function Calls.OwnRefusal(names, kind)
    local word = kind == "who" and "who" or "invite"
    for _, fn in ipairs(names) do
        local plain = type(fn) == "string" and fn:lower() or "?"
        if plain == "?" or plain == "" or plain:find("unknown", 1, true) or plain:find(word, 1, true) then return fn end
    end
end

-- One step with the game's refusals watched: ADDON_ACTION_BLOCKED fires
-- inside the blocked call, so only a refusal during the step counts.
local function WatchedStep(source)
    stepping = { source = source, blocked = {} }
    local ok, what, x = pcall(Step, source)
    local refused = stepping.blocked
    stepping = nil
    if not ok then error(what, 0) end
    if not what then return nil, x end
    local kind = what == "who" and "who" or "invite"
    local key = source .. ":" .. kind
    local blockedBy = Calls.OwnRefusal(refused, kind)
    if not blockedBy then
        blockStreak[key] = 0
        if what == "who" then handsFreeWho = { t = GetTime(), source = source, pending = whoPending } end
        return what, x
    end
    if what == "invite" and not InviteBlocked(x) then
        ns.Print(string.format("the game refused the guild invite to %s again (%s); it is counted as sent and not tried again, "
            .. "since it may have reached them. Invite again from the Invited tab in a minute if they did not get it.",
            Guild.Short(x), tostring(blockedBy)))
    elseif what == "invite" then
        -- It seems not to have gone: once BLOCK_ACK_WAIT passed without the
        -- game's confirmation, a click on their row may send it, and Hands
        -- Free does not try them again (it would be blocked again).
        Outbox.ForgetInvite(Target(x))
        yourClick[x] = source
        if not toldBlocked[source] then
            toldBlocked[source] = true
            ns.Print(string.format("the game blocked the guild invite to %s from %s. It waits in the invite queue: click their red row, "
                .. "the Next invite button or your recruit key binding to send it; Hands Free goes on with the others.",
                Guild.Short(x), SourceName(source)))
        end
    end
    blockStreak[key] = (blockStreak[key] or 0) + 1
    if blockStreak[key] >= BLOCK_LIMIT then
        leftAlone[key] = true
        ns.Print(string.format("the game blocked %s from %s %d times in a row; Hands Free leaves that to the %s until you reload.",
            kind == "who" and "the /who" or "the guild invite", SourceName(source), BLOCK_LIMIT,
            kind == "who" and "/who button" or "Next invite button, the red rows and the key binding"))
    end
    Guild.Changed()
    return nil, (what == "who" and "/who" or (what .. " " .. Guild.Short(x))) .. " blocked by the game (" .. tostring(blockedBy) .. ")"
end

-- On the tick: did the last hands-free /who get its answer? None within
-- WHO_ANSWER = the game dropped it. The button's wait is given back at once
-- (your own /who click must never wait on a search that did not happen).
local function CheckHandsFreeWho(now)
    local w = handsFreeWho
    if not w then return end
    if whoPending ~= w.pending then
        -- Answered (ReadWho cleared it) or replaced by your own search.
        handsFreeWho = nil
        whoMisses[w.source] = 0
        return
    end
    if now - w.t < WHO_ANSWER then return end
    handsFreeWho = nil
    whoPending, lastWho = nil, -math.huge
    whoStatus = "the /who from Hands Free got no answer from the game; the /who button is free"
    whoMisses[w.source] = (whoMisses[w.source] or 0) + 1
    if whoMisses[w.source] >= WHO_MISSES and not leftAlone[w.source .. ":who"] then
        leftAlone[w.source .. ":who"] = true
        ns.Print(string.format("the game does not answer a /who sent from %s, so that input leaves the /who to the /who button until you reload.",
            SourceName(w.source)))
    end
    Guild.Changed()
end

-- The input the game blocked this player's invite from (nil: none).
function Guild.HandsFreeBlockedFor(full) return yourClick[full] end
-- Inputs that leave an action alone this session: { ["mouse:who"] = true }.
function Guild.LeftAlone() return leftAlone end

local function Result(what, x)
    return what and (what == "who" and "/who" or (what .. " " .. Guild.Short(x))) or x
end

-- The recruit key binding (Bindings.xml) and "/click" macros press this
-- button: a real key press each time, so it may invite and search. One step
-- per press (Classic: next queued invite, else /who, else the next whisper;
-- Forever: the next whisper, else /who), Hands Free on or off. A button, not a global function: frames are the addon's
-- only globals.
-- A block: its locals end with it (Lua 5.1 allows 200 in the file's chunk).
do
    local function Feedback(text)
        local f = UIErrorsFrame
        if f and f.AddMessage then pcall(f.AddMessage, f, ns.NAME .. ": " .. text, 1, 0.82, 0) end
    end

    function Guild.RecruitStep(source)
        source = source or "bind"
        local what, x = WatchedStep(source)
        Trace(source == "bind" and "binding" or source, source, Result(what, x))
        if not what then Guild.Changed() end
        -- Waiting for the realm: its one message was said; no line per press.
        if x ~= Guild.REALM_WAIT then Feedback(tostring(Result(what, x))) end
        return what, x
    end

    local stepButton = CreateFrame("Button", ns.FRAME .. "RecruitStep", UIParent)
    stepButton:SetSize(1, 1)
    stepButton:SetAlpha(0)
    stepButton:EnableMouse(false)
    -- A click binding sends the key's down and up: one step, on the up only
    -- (a held key never steps again).
    if stepButton.RegisterForClicks then pcall(stepButton.RegisterForClicks, stepButton, "LeftButtonUp") end
    stepButton:SetScript("OnClick", function(_, _, down)
        if down == true then return end
        Guild.RecruitStep("bind")
    end)
    -- The game's Key Bindings entry (Bindings.xml, runOnUp) asks this on the
    -- key's down and up: true only for the down of a fresh press. A held key
    -- never steps again, even if the game repeats its down: the hold ends
    -- with the up, or HOLD seconds after the last down (an up that was lost).
    local HOLD = 0.5
    function stepButton:KeyDown(keystate)
        local now = GetTime()
        if keystate == "up" then
            self.heldAt = nil
            return false
        end
        local held = self.heldAt
        self.heldAt = now
        return not (held and now - held < HOLD)
    end
    _G["BINDING_HEADER_" .. ns.SLASH_KEY] = ns.NAME
    _G["BINDING_NAME_" .. ns.BINDING_STEP] = "Next recruit step (" .. (Guild.WhisperFirst and "whisper or /who" or "invite, /who or whisper") .. ")"
end

-- The key bound to the recruit step, or nil.
-- A block: its locals end with it (Lua 5.1 allows 200 in the file's chunk).
do
    -- Bound either in the game's Key Bindings (Bindings.xml) or from the
    -- addon's own "Set recruit key" (a click binding on the button).
    local CLICK_ACTION = "CLICK " .. ns.FRAME .. "RecruitStep:LeftButton"
    function Guild.StepKey()
        if type(GetBindingKey) ~= "function" then return nil end
        for _, action in ipairs({ CLICK_ACTION, ns.BINDING_STEP }) do
            local ok, key = pcall(GetBindingKey, action)
            key = ok and S.Value(key) or nil
            if type(key) == "string" then return key end
        end
    end

    -- Set recruit key: the next key or mouse button you press becomes the
    -- recruit step's key (a click binding on the step button, saved with your
    -- key bindings). Out of combat only (the game refuses binding changes in
    -- combat). Escape cancels; left and right click are left alone.
    local MODIFIER_KEYS = { LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true,
        LMETA = true, RMETA = true }
    local MOUSE_KEYS = { MiddleButton = "BUTTON3", Button4 = "BUTTON4", Button5 = "BUTTON5" }
    local catcher

    local function WithModifiers(key)
        local out = key
        if IsShiftKeyDown and IsShiftKeyDown() then out = "SHIFT-" .. out end
        if IsControlKeyDown and IsControlKeyDown() then out = "CTRL-" .. out end
        if IsAltKeyDown and IsAltKeyDown() then out = "ALT-" .. out end
        return out
    end

    local function StopCatching(text)
        if catcher then catcher:Hide() end
        if text then ns.Print(text) end
        Guild.Changed()
    end

    -- Binds key to the recruit step; returns true, or false and why.
    function Guild.SetStepKey(key)
        if (InCombatLockdown and InCombatLockdown()) then return false, "not in combat (the game refuses key binding changes then)" end
        if type(SetBindingClick) ~= "function" or type(key) ~= "string" or key == "" then return false, "this client does not let addons bind keys" end
        local old = type(GetBindingAction) == "function" and S.Value(select(2, pcall(GetBindingAction, key))) or nil
        -- Your old recruit keys go, so one key does the step.
        for _, action in ipairs({ CLICK_ACTION, ns.BINDING_STEP }) do
            local keys = type(GetBindingKey) == "function" and { pcall(GetBindingKey, action) } or {}
            for i = 2, #keys do
                local k = S.Value(keys[i])
                if type(k) == "string" and k ~= key and type(SetBinding) == "function" then pcall(SetBinding, k) end
            end
        end
        if not pcall(SetBindingClick, key, ns.FRAME .. "RecruitStep", "LeftButton") then return false, "the game did not take the binding" end
        if type(SaveBindings) == "function" and type(GetCurrentBindingSet) == "function" then
            pcall(SaveBindings, S.Value(select(2, pcall(GetCurrentBindingSet))) or 1)
        end
        return true, (type(old) == "string" and old ~= "" and old ~= CLICK_ACTION) and old or nil
    end

    function Guild.CatchStepKey()
        if (InCombatLockdown and InCombatLockdown()) then
            ns.Print("set the recruit key out of combat (the game refuses key binding changes in combat).")
            return
        end
        if not catcher then
            -- Full screen, on top: it takes the next key or mouse button only.
            catcher = CreateFrame("Button", nil, UIParent)
            catcher:SetAllPoints(UIParent)
            catcher:SetFrameStrata("FULLSCREEN_DIALOG")
            catcher:EnableMouse(true)
            catcher:EnableKeyboard(true)
            if catcher.SetPropagateKeyboardInput then pcall(catcher.SetPropagateKeyboardInput, catcher, false) end
            if catcher.RegisterForClicks then catcher:RegisterForClicks("AnyDown") end
            catcher.text = catcher:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
            catcher.text:SetPoint("CENTER")
            local function Take(key)
                local ok, why = Guild.SetStepKey(WithModifiers(key))
                if ok then
                    StopCatching("recruit key set: " .. WithModifiers(key) .. " (one press = the next invite, else /who, else a whisper)"
                        .. (why and (". It replaced: " .. why) or "") .. ".")
                else
                    StopCatching("the recruit key was not set: " .. tostring(why) .. ".")
                end
            end
            catcher:SetScript("OnKeyDown", function(_, key)
                if key == "ESCAPE" then StopCatching("recruit key unchanged.") return end
                if MODIFIER_KEYS[key] then return end
                Take(key)
            end)
            catcher:SetScript("OnMouseDown", function(_, button)
                if MOUSE_KEYS[button] then Take(MOUSE_KEYS[button]) end
            end)
            catcher:SetScript("OnMouseWheel", function(_, delta)
                Take(delta > 0 and "MOUSEWHEELUP" or "MOUSEWHEELDOWN")
            end)
            if catcher.EnableMouseWheel then catcher:EnableMouseWheel(true) end
        end
        catcher.text:SetText("Press the key or mouse button for the recruit step\n|cff999999(Escape: cancel. Left / right click are not taken.)|r")
        catcher:Show()
    end
end

-- A mouse button went down anywhere (GLOBAL_MOUSE_DOWN). A press on a
-- window, or on a unit (targeting, looting, talking), is used already.
local function OnMouseDown(button)
    if not db().guildHandsFree then return end
    if button ~= "LeftButton" and button ~= "RightButton" then return end
    local world, over = OverWorld()
    if not world then Trace(button, over, "on a window, left alone") return end
    if S.Call(UnitExists, "mouseover") == true then Trace(button, over, "on a unit, left alone") return end
    local what, x = WatchedStep("mouse")
    Trace(button, over, Result(what, x))
    -- An action redrew already; otherwise the Recruit tab's status shows why not.
    if not what then Guild.Changed() end
end

-- Keys (guildHandsFreeKeys): a press of a key bound to moving or jumping is
-- a click too. A hidden frame sees the key and hands it on to the game
-- (SetPropagateKeyboardInput), so you still move; it listens only once
-- handing on is confirmed, or it would eat every key. The game does not
-- repeat OnKeyDown while a key is held: one press = one step.
local MOVE_BINDINGS = { "MOVEFORWARD", "MOVEBACKWARD", "STRAFELEFT", "STRAFERIGHT", "TURNLEFT", "TURNRIGHT", "JUMP" }
local keyFrame
local moveKeys = {}   -- [key] = true, read again when bindings change

local function ReadMoveKeys()
    wipe(moveKeys)
    if type(GetBindingKey) ~= "function" then return end
    for _, action in ipairs(MOVE_BINDINGS) do
        local keys = { pcall(GetBindingKey, action) }
        for i = 2, #keys do
            local k = S.Value(keys[i])
            if type(k) == "string" then moveKeys[k] = true end
        end
    end
end

function Guild.HandsFreeKeys() return moveKeys end

local function OnKeyDown(_, key)
    if not db().guildHandsFree or db().guildHandsFreeKeys == false then return end
    if type(key) ~= "string" or not moveKeys[key] then return end
    local what, x = WatchedStep("key")
    Trace(key, "key", Result(what, x))
    if not what then Guild.Changed() end
end

-- Out of combat only (the game refuses SetPropagateKeyboardInput in combat).
local function SetUpKeys()
    if keyFrame or (InCombatLockdown and InCombatLockdown()) then return end
    local f = CreateFrame("Frame", nil, UIParent)
    if not (f.SetPropagateKeyboardInput and f.EnableKeyboard) then return end
    if not pcall(f.SetPropagateKeyboardInput, f, true) then return end
    if f.GetPropagateKeyboardInput and S.Call(f.GetPropagateKeyboardInput, f) ~= true then return end
    f:SetScript("OnKeyDown", OnKeyDown)
    if not pcall(f.EnableKeyboard, f, true) then return end
    keyFrame = f
    ReadMoveKeys()
end

-- /talod guild handsfree why: what the last clicks did, and why not.
local function PrintPresses()
    if not db().guildHandsFree then ns.Print("Hands Free is off.") end
    local why = db().guildHandsFree and Guild.HandsFreeBlocked()
    if why then ns.Print("Hands Free is paused: " .. why .. ".") end
    for key in pairs(leftAlone) do ns.Print("left alone after the game blocked it " .. BLOCK_LIMIT .. " times in a row: " .. key) end
    if #presses == 0 then
        ns.Print("Hands Free has seen no click or key this session: the game sent it no GLOBAL_MOUSE_DOWN"
            .. (keyFrame and "" or " (and the key listener is not set up)") .. ".")
        return
    end
    ns.Print("Hands Free, the last clicks:")
    local now = GetTime()
    for _, p in ipairs(presses) do
        local how = p.over == "key" and ("key " .. tostring(p.button))
            or p.over == "bind" and "recruit key binding"
            or (tostring(p.button) .. " over " .. p.over)
        ns.Print(string.format("  %d s ago, %s: %s", math.floor(now - p.t), how, tostring(p.result)))
    end
end

-- A refusal fired during a hands-free step: that step was blocked. Never
-- turns Hands Free off; WatchedStep counts it.
local function OnBlocked(addon, fn)
    if stepping and addon == ADDON_NAME then table.insert(stepping.blocked, S.Value(fn) or "?") end
end

function Guild.SetHandsFree(on)
    db().guildHandsFree = on and true or false
    handsFreeLast = nil
    if on then
        ns.Print("Hands Free on: a click on the open world (not on a window or a player)"
            .. (db().guildHandsFreeKeys ~= false and " or a press of your move / jump keys" or "") .. " sends the next invite, "
            .. "whisper or /who. Off in combat. What it did with your clicks: " .. ns.Cmd.Text("guild", "handsfree why"))
    end
    Guild.Changed()
end

---------------------------------------------------------------------------
-- Module
---------------------------------------------------------------------------
local function Tick()
    local now = GetTime()
    CheckHandsFreeWho(now)
    local passDone = false
    if passAt >= #PASS_UNITS and now - lastScan >= SCAN_INTERVAL then
        lastScan = now
        if db().guildRecruitScan and Guild.Mine() then passAt = 0 else passDone = true end
    end
    if passAt < #PASS_UNITS then passDone = StepPass(now, PASS_READS) end
    if passDone then
        -- Only the Recruit tab shows what the scan finds (GuildUI watches
        -- "guild.scan" there only); redrawing a big roster every second lags.
        ns.Data.Changed("guild.scan")
        if ns.GuildUI and not (ns.GuildUI.IsShown() and ns.GuildUI.LiveView()) then ns.GuildUI.RefreshMini() end
    end
    -- A delayed invite came due: its player is back on the list.
    local due = false
    for _, w in pairs(waiting) do
        if not w.shown and now >= w.at then w.shown, due = true, true end
    end
    for full, list in pairs(outgoing) do
        for i = #list, 1, -1 do
            if now - list[i].t >= (list[i].lost and LOST_SHOWN or OUTGOING_WAIT) then table.remove(list, i) due = true end
        end
        if #list == 0 then outgoing[full] = nil end
    end
    if due then Guild.Changed() end
    -- The read runs in the background in steps (a big roster is several ms),
    -- out of combat (Data's jobs wait for it to end). Updates that keep
    -- restarting it: after Calls.ROSTER_RESTARTS in a row it copies the
    -- roster in one go.
    if rosterDirty and now - lastRosterRead >= ROSTER_READ_GAP and not ns.InCombat()
        and not ns.Data.Pending("guild:roster") and not Guild.realmRepair then
        rosterDirty = false
        lastRosterRead = now
        local whole = (Calls.rosterRestarts or 0) >= Calls.ROSTER_RESTARTS
        -- Not in a guild: nothing to read, and no job queued beside the login's own.
        if Guild.Key() then ns.Data.Background("guild:roster", function()
            local ok, changed = Guild.ReadRoster(whole)
            if ok == nil then
                -- The roster changed under it: read again.
                rosterDirty = true
                Calls.rosterRestarts = (Calls.rosterRestarts or 0) + 1
            else
                Calls.rosterRestarts = nil
                if ok and changed then ns.Data.Changed("guild") end
            end
        end, nil, { early = true, budget = Calls.ROSTER_MS }) end
    end
end

local function OnEvent(event, ...)
    if event == "ADDON_ACTION_FORBIDDEN" or event == "ADDON_ACTION_BLOCKED" then
        -- Fired inside our own call (see CallRankApi); other refusals are not ours to read.
        if calling and S.Value((...)) == ADDON_NAME then refused = event end
        if event == "ADDON_ACTION_BLOCKED" then OnBlocked(S.Value((...)), (select(2, ...))) end
        return
    end
    if event == "GUILD_ROSTER_UPDATE" or event == "PLAYER_GUILD_UPDATE" then
        rosterDirty, Calls.rosterGen = true, Calls.rosterGen + 1
        if event == "GUILD_ROSTER_UPDATE" then Calls.rosterEventAt = GetTime() end
    elseif event == "PLAYER_ENTERING_WORLD" then
        local isLogin, isReload = ...
        if isLogin or isReload then Guild.RequestRoster() end
        rosterDirty, Calls.rosterGen = true, Calls.rosterGen + 1
    elseif event == "WHO_LIST_UPDATE" then
        ReadWho()
    elseif event == "CHAT_MSG_SYSTEM" then
        -- Throttle lines are the Outbox's.
        if not Outbox.IsThrottleText((...)) then OnSystem((...)) end
    elseif event == "CHAT_MSG_WHISPER" then
        local text, sender, _, _, _, _, _, _, _, _, lineID, guid = ...
        Guild.AddChat(sender, text, false, lineID, guid)
    elseif event == "CHAT_MSG_WHISPER_INFORM" then
        local text, target = ...
        Guild.AddChat(target, text, true)
    elseif event == "CHAT_MSG_IGNORED" then
        -- A whisper to a player who ignores you: no echo comes, only this (name second).
        Guild.Undelivered(select(2, ...), "ignoring")
    elseif event == "GLOBAL_MOUSE_DOWN" then
        OnMouseDown((...))
    elseif event == "UPDATE_BINDINGS" then
        ReadMoveKeys()
    elseif event == "PLAYER_REGEN_ENABLED" then
        SetUpKeys()   -- a reload in combat left it for now
    elseif event == "GUILD_EVENT_LOG_UPDATE" then
        local ok, added = Guild.ReadEventLog()
        if ok and added > 0 then ns.Data.Changed("guild") end
    end
end

local function Slash(command, rest)
    if command ~= "guild" then return false end
    local arg, more = (rest or ""):match("^(%S*)%s*(.-)$")
    arg = (arg or ""):lower()
    if arg == "export" then
        -- Officers only; the screen and the receipt check are ExportUI's.
        if ns.ExportUI then ns.ExportUI.Command(more)
        else ns.Print("The export opens after a game restart (new files).") end
    elseif arg == "who" then
        Guild.Who()
    elseif arg == "next" then
        Guild.RecruitStep("bind")
    elseif arg == "key" then
        Guild.CatchStepKey()
    elseif arg == "handsfree" and more:lower() == "why" then
        PrintPresses()
    elseif arg == "handsfree" then
        Guild.SetHandsFree(not db().guildHandsFree)
        if not db().guildHandsFree then ns.Print("Hands Free off.") end
    elseif arg == "mini" then
        db().guildMiniShown = not db().guildMiniShown
        ns.Refresh()
    elseif arg == "invite" then
        local name = more ~= "" and more or nil
        local info
        if not name then
            local f = ns.ReadPlayerFacts("target")
            if f and f.name then
                name = FullName(f.name, f.realm)
                info = { name = f.name, classFile = f.classFile, level = f.level, race = f.race, src = "target" }
            end
        end
        if not name then
            ns.Print("target a player or give a name: " .. ns.Cmd.Text("guild") .. " invite <name>")
        else
            local full = FullName(name)
            local r = Guild.Recruit(full)
            local UI = ns.GuildUI
            if Guild.WhisperFirst and r and UI and UI.NeedsCommand(r) and Guild.Mine() and Guild.Can("invite")
                and time() - (tonumber(r.t) or 0) < (db().guildReinviteDays or 7) * 86400 then
                -- Already asked: the row's own action decides. Only once your
                -- message went out is what is left the /ginvite you type (with
                -- their conversation); otherwise nothing is sent from here.
                local a = UI.InvitedAction and UI.InvitedAction(full)
                if a and a.kind == "copy" and not r.unsent then
                    a.run()
                else
                    ns.Print(Guild.Short(full) .. ": your message has not gone out yet, so there is no /ginvite to type. "
                        .. "Recruit > Invited has its Send message button.")
                end
            else
                Guild.Invite(full, info)
            end
        end
    elseif arg == "pace" then
        if more:lower() == "reset" then Outbox.ResetBurst() end
        Outbox.Status()
    elseif arg == "check" then
        Guild.ShowCheck()
    elseif arg == "roster" then
        Guild.RequestRoster()
        if ns.GuildUI then ns.GuildUI.Show("roster") end
    elseif ns.GuildUI then
        local views = { recruit = "recruit", invited = "invited", replies = "replies", roster = "roster", activity = "activity", recruiters = "recruiters",
            promote = "promote", promotions = "promote", log = "log", members = "members", sharing = "sharing" }
        ns.GuildUI.Toggle(views[arg])
    end
    return true
end

ns.RegisterModule("Guild", {
    defaults = {
        guildRecruitScan = true,
        guildWhisper = true,
        guildDelayedInvite = true,
        guildHandsFree = false,
        guildHandsFreeKeys = true,
        guildWhoZone = true,
        guildRecruitMinLevel = 1,
        guildRecruitMaxLevel = 60,
        guildRecruitHideClass = {},
        guildRecruitHideScript = {},
        guildHideChat = true,
        guildColorJoin = true,
        guildColorGuilded = true,
        guildMiniShown = false,
        guildReplyNotice = true,
        guildNoticeKinds = "asks",     -- what the reply notice counts (Guild.NOTICE_COUNTS)
        guildAutoNo = true,            -- a clear no in a whisper marks the player declined (auto); one click puts back
        guildReinviteDays = 7,
        guildInactiveDays = 30,
        -- Rank APIs the game forbade to addons on this build: { build, promote, demote, setRank }.
        guildRefused = {},
        guild = {},
    },
    init = function()
        Guild.Messages()
        RegisterChatFilters()
        rosterDirty = true
        SetUpKeys()
    end,
    tick = Tick,
    events = { "GUILD_ROSTER_UPDATE", "PLAYER_GUILD_UPDATE", "PLAYER_ENTERING_WORLD", "WHO_LIST_UPDATE",
        "CHAT_MSG_SYSTEM", "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_IGNORED", "GUILD_EVENT_LOG_UPDATE",
        "ADDON_ACTION_FORBIDDEN", "ADDON_ACTION_BLOCKED", "GLOBAL_MOUSE_DOWN",
        "UPDATE_BINDINGS", "PLAYER_REGEN_ENABLED" },
    onEvent = OnEvent,
    refresh = function() Guild.Changed() end,
    slash = Slash,
})
