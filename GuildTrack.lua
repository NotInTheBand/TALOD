-- TALOD - Ten-minute roster reads: who in the guild is online, where, at what level.
--
-- For officers with "Keep ten-minute roster reads" on (on by default): every
-- ten minutes TALOD asks the game for the guild roster (Guild.RequestRoster,
-- the same request the guild window makes) and, once the game has sent it and
-- Guild.lua has read it whole, keeps one read: the server time, the member
-- count and each online member's name, class, level and zone, straight from
-- Guild.lua's own member list. No other client call is made, nothing is
-- estimated, and offline members are not listed.
--
-- The reads go to TALOBot in the End of day export's TRACK block (TALOD-TRACK
-- v1, D-2401) until a receipt with T comes back; then they are dropped (the
-- website keeps them; this computer only holds what has not gone yet).
--
-- Data per guild (Guild.Data()): track = { reads = { { t, n, p, c, q } }, seq,
-- dropped }. t = the read's time (client clock; the export adds the server
-- offset), n = the guild's member count then, p = one "Name^Realm^CLASS^level^
-- zone" string per online member, c = the character that read it
-- (Store.Me()), q = the read's number in this guild (seq counts them).
-- dropped counts reads let go unsent because too many waited.

local ADDON_NAME, ns = ...
local S = ns.Secret
local Guild = ns.Guild

local Track = {}
ns.GuildTrack = Track

Track.ASK_GAP = 600     -- seconds between two roster requests
Track.MIN_GAP = 300     -- seconds: a read closer to the one before is not kept (the format's floor)
Track.MAX_WAIT = 2016   -- unsent reads kept at most (two weeks of play); the oldest go first
Track.ZONE_CHARS = 64

local function db() return ns.DB() end
local function Num(v) v = S.Value(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge and v or nil end
local function Str(v) v = S.Value(v) return type(v) == "string" and v ~= "" and v or nil end

function Track.Recording() return db().guildTrackRecord == true end

local function Officer()
    local A = ns.GuildActivity
    return A ~= nil and type(A.IAmOfficer) == "function" and A.IAmOfficer() == true
end

local function Store(g)
    if type(g.track) ~= "table" then g.track = {} end
    local t = g.track
    if type(t.reads) ~= "table" then t.reads = {} end
    if not Num(t.seq) then t.seq = 0 end
    return t
end

-- "Name^Realm^CLASS^level^zone" for one online member, or nil when the member
-- list does not say enough (no class or level yet).
local function Line(full, m)
    if type(m) ~= "table" or m.missing or m.online ~= true then return nil end
    local name, realm = Guild.Split(full)
    local cls, level = Str(m.classFile), Num(m.level)
    if not (name and realm and cls and level) then return nil end
    local zone = Str(m.zone) or ""
    return table.concat({ name, realm, cls, tostring(math.floor(level)), zone }, "^")
end

-- One read from Guild.lua's member list as it stands. Returns the read, or nil
-- and why ("none", "me": the reader is not online in it).
function Track.Snapshot(g, at)
    g = g or Guild.Data()
    if not (g and type(g.members) == "table") then return nil, "none" end
    local me = Guild.Me()
    local p, self = {}, false
    for full, m in pairs(g.members) do
        local line = Line(full, m)
        if line then
            p[#p + 1] = line
            if full == me then self = true end
        end
    end
    if not self then return nil, "me" end
    table.sort(p)
    local n = Num(g.count) or 0
    if n < #p then n = #p end
    return { t = at or g.lastRead, n = math.floor(n), p = p, c = ns.Store.Me() }
end

-- Keeps a read: numbered, the oldest let go past MAX_WAIT.
function Track.Keep(g, read)
    local t = Store(g)
    local last = t.reads[#t.reads]
    if last and Num(last.t) and read.t - last.t < Track.MIN_GAP then return false end
    t.seq = t.seq + 1
    read.q = t.seq
    t.reads[#t.reads + 1] = read
    local extra = #t.reads - Track.MAX_WAIT
    if extra > 0 then
        for _ = 1, extra do table.remove(t.reads, 1) end
        t.dropped = (Num(t.dropped) or 0) + extra
    end
    ns.Data.Changed("guild.track")
    return true
end

---------------------------------------------------------------------------
-- Asking and reading
---------------------------------------------------------------------------
-- askedAt: client time() of the last request; askClock: GetTime() of it.
local askedAt, askClock = nil, -math.huge

-- The game sent a roster Guild.lua read after we asked: keep it once.
function Track.Check(g)
    g = g or Guild.Data()
    if not (g and askedAt and Num(g.lastRead) and g.lastRead >= askedAt) then return false end
    askedAt = nil
    local read = Track.Snapshot(g, g.lastRead)
    if not read then return false end
    return Track.Keep(g, read)
end

local function Tick()
    if not Track.Recording() or not Officer() then return end
    local g = Guild.Data()
    if not g then return end
    if askedAt then Track.Check(g) end
    local now = GetTime()
    if now - askClock >= Track.ASK_GAP then
        askClock = now
        askedAt = time()
        Guild.RequestRoster()
    end
end
Track.Tick = Tick

-- Tests: ask again on the next tick.
function Track.Reset() askedAt, askClock = nil, -math.huge end

---------------------------------------------------------------------------
-- Sending (D-2401: the End of day export's TRACK block)
---------------------------------------------------------------------------
-- The reads not yet sent, oldest first (a copy of the list).
function Track.Unsent(g)
    g = g or Guild.Data()
    local out = {}
    for _, r in ipairs(g and type(g.track) == "table" and type(g.track.reads) == "table" and g.track.reads or {}) do
        if type(r) == "table" and Num(r.q) then out[#out + 1] = r end
    end
    return out
end

function Track.UnsentCount(g)
    g = g or Guild.Data()
    local reads = g and type(g.track) == "table" and type(g.track.reads) == "table" and g.track.reads
    return reads and #reads or 0
end

-- A receipt with T for a bundle that carried this guild's reads up to number
-- upTo: those reads have gone, so they are dropped here. Returns how many.
function Track.MarkSent(key, upTo)
    local root = db().guild
    local g = type(key) == "string" and type(root) == "table" and type(root.guilds) == "table" and root.guilds[key]
    if type(g) ~= "table" or type(g.track) ~= "table" or type(g.track.reads) ~= "table" or not Num(upTo) then return 0 end
    local keep, n = {}, 0
    for _, r in ipairs(g.track.reads) do
        if type(r) == "table" and Num(r.q) and r.q <= upTo then n = n + 1 else keep[#keep + 1] = r end
    end
    if n > 0 then
        g.track.reads = keep
        ns.Data.Changed("guild.track")
    end
    return n
end

-- On by default after 0.54.0. Saves from 0.54.0 and before hold the old default
-- (off) as if it were chosen, so it is switched on once; after that the
-- setting is the player's (guildTrackRecordOn marks the switch as done).
local function TurnOnOnce()
    local d = db()
    if d.guildTrackRecordOn == true then return end
    d.guildTrackRecord = true
    d.guildTrackRecordOn = true
end

ns.RegisterModule("GuildTrack", {
    defaults = { guildTrackRecord = true, guildTrackRecordOn = false },
    init = TurnOnOnce,
    tick = Tick,
})
