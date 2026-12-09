-- TALOD - version check: is there a newer TALOD than the one loaded?
--
-- An addon cannot reach the internet, so copies tell each other. Every copy
-- joins one hidden custom channel (ns.VERSION_CHANNEL, removed from the chat
-- windows, its notices filtered) and talks there in addon messages only:
--
--   Q~<version>                 "the newest I know is <version>; anyone newer?"
--   N~<version>~<date>~<sig>    a signed release note: <version> is out
--
-- The note is signed with the author's private key when a release is
-- uploaded (tools/release_sign.py, by hand) and checked against the public
-- key every copy carries (Release.lua, Signature.lua). A forged or altered
-- note fails the check and is ignored, so nobody can fake an update notice.
-- Repeating a real note is harmless: it is true.
--
-- Built for a channel of 10,000+ copies, where every message reaches all:
--   * An account asks at most once an hour on each realm and faction (the
--     channel's reach; versionChannels), at login when due. Joins and asks
--     wait for the end of combat.
--   * A note goes out only to answer an ask from a copy that knows less;
--     nothing is announced unprompted.
--   * One note answers every ask made before it: a copy that hears the newest
--     note after the latest ask it was going to answer stays quiet.
--   * The newest note goes out at most once a minute on the whole channel
--     (every copy counts from the last time it heard it). One copy answers the
--     same asker at most once in 30 minutes (so one asker, or one hostile
--     character, cannot drain it) and sends at most 5 notes an hour, 60 s
--     apart: a lone holder still tells every newcomer on a quiet realm.
--   * Signatures are compared, kept and passed on in one spelling
--     (Signature.Canonical): base64 can spell the same signature four ways.
--   * A note that could not be kept for its check (or a hidden message) keeps
--     the status unknown until one of this copy's own asks, sent after it, has
--     been listened out with nothing dropped and nothing waiting. One early ask
--     goes 5-10 minutes after it, within the caps. Never someone else's ask:
--     a forged ask cannot end it, and under a flood every ask sees new losses.
--   * Copies that could answer wait a random time skewed late within 30 s
--     (counted from the end of the channel's minute when a note went out
--     lately), so in a crowd a few fire early and the rest hear them and stay
--     quiet: a handful of answers whether 10 or 10,000 copies could send one.
--   * A copy that hears an ask naming a version newer than it knows asks once
--     more, after a short late-skewed wait; another copy's ask for an older
--     version in the meantime makes it unneeded (its answer reaches everyone).
--     Once per claimed version a session, and 20 minutes apart at least, so a
--     forged claim spends only itself. Older copies ignore this and interoperate.
--   * The channel's last note and this copy's last answer are kept across a
--     /reload (versionChannels), so the limits do not start over.
--   * Incoming messages cost one table write each. Asks: past 10 a second the
--     rest are counted and dropped. Every sender: 2 a second. Notes are never
--     crowded out by other senders: past 20 a frame they wait in a queue (2 per
--     sender) read 20 a frame. One signature check every 2 s at most, run
--     as a background job about 1 ms a frame (never in combat); the note
--     counts only once the last step is done.
--
-- The update window (Style.Notice) opens once a session at most, when a newer
-- version is known (at load or when heard), never in combat.
--
-- The first player in an empty custom channel owns it and could password or
-- ban it; when the channel cannot be joined, copies try the next name. When
-- every name fails, or the channel is lost (left, kicked), the names are tried
-- again after 5, 15, then every 30 minutes, and the status says why.

local ADDON_NAME, ns = ...
local S = ns.Secret
-- The flood path reads three arguments a message; S.IsReadable straight (rather than
-- through S.Value) keeps that to one call each.
local IsReadable = S.IsReadable
local Style = ns.Style
local Sig = ns.Signature

local Version = {}
ns.Version = Version

local PREFIX = ns.VERSION_PREFIX
local CHANNELS = { ns.VERSION_CHANNEL, ns.VERSION_CHANNEL .. "2", ns.VERSION_CHANNEL .. "3" }
local JOIN_DELAY = 20        -- s after login: the game's own channels join first and keep their numbers
local JOIN_WAIT = 10         -- s for the server to confirm a join
local ASK_DELAY = 3          -- s after joining
local ASK_GAP = 3600         -- an account asks at most this often on one realm and faction
local CHANNEL_GAP = 60       -- the newest note at most once a minute on the whole channel
local ASKER_GAP = 1800       -- one copy answers the same asker at most once in this long
local NOTE_CAP = 5           -- and sends at most this many notes in any hour ...
local NOTE_CAP_SPAN = 3600
local NOTE_MIN_GAP = 60      -- ... at least this far apart
local MAX_ANSWERED = 500     -- askers remembered (past it, new ones are not: the hourly cap still holds)
local EARLY_MIN, EARLY_MAX = 300, 600   -- s after a lost or hidden message: one early ask of our own
local WAIT_SPAN = 30         -- answers wait up to this long (s) ...
local WAIT_SKEW = 10         -- ... skewed late: few copies early, most at the end
local INBOX_MAX = 10         -- asks handled per second; the rest are dropped (notes always get in)
local SENDER_MAX = 2         -- messages a second from one sender
local CHECK_GAP = 2          -- one signature check at most this often (a few ms each)
local MAX_FAILED = 30
local MAX_LIARS = 300        -- senders with failed notes remembered (the oldest is forgotten first)
local NOTE_FRAME_MAX = 20    -- notes read in one frame; the rest wait in the note queue
local NOTE_QUEUE_MAX = 2000  -- notes waiting in that queue
local NOTE_ROOM_SCAN = 64    -- entries looked at (from the oldest) to make room in a full queue
local MAX_PENDING = 400      -- senders with a note waiting for its check
local MAX_LIES = 3           -- a sender whose notes failed this often is not heard again this session
local RETRY = { 300, 900, 1800 }  -- s until the names are tried again: 5, 15, then every 30 minutes
local LOST_CHECK = 5         -- s between checks that the joined channel is still there (lost after two misses)
local EXTRA_SPAN = 10        -- s: an extra ask (a newer version named) waits up to this long, skewed late
local EXTRA_GAP = 1200       -- s between extra asks
local MAX_EXTRA = 20         -- claimed versions remembered (each gets one extra ask a session)
local COVERED = 90           -- s on the channel after an ask: its answers had time to come
-- A hard cap under all the ask logic above (defence in depth): whatever the
-- session state, never more than ASK_CAP asks in any 60 minutes on one realm
-- (1 hourly + 3 extra, 20 minutes apart + 1 rejoin = 5), and never two asks of
-- the account within ASK_MIN_GAP s (versionAskedAt, any realm).
local ASK_CAP = 5
local ASK_CAP_SPAN = 3600
local ASK_MIN_GAP = 60
-- And for the whole account, every realm together: 6 an hour. One realm's own
-- maximum (5) plus one ask on a second realm: a player who changes realm once an
-- hour still asks there; cycling characters across realms cannot multiply it.
local ACCOUNT_CAP = 6
local ACCOUNT_KEY = "account"   -- in versionChannels (realm keys always hold a "|")
local INTAKE_MAX = 100       -- our messages handled in full per frame; past it only a sender's first note is kept
local FLAG_SPAN = 3600       -- s a "note was waiting at /reload" flag lasts at most
local SPILL_MAX = 8          -- notes held when the check queue is full (read straight in, not refused)
local MAX_VERIFIED = 200     -- senders whose notes verified this session (their notes are kept first)
local CLOCKS_AGREE = 120     -- s: a saved time is trusted when its two clocks agree within this
local CHECK_FRAME_MS = 1     -- ms of signature check per frame
local CHECK_TIMEOUT = 300    -- s: a check job that never finished (an error) is dropped
local KEEP_SAVED = 86400     -- s: a realm's saved times older than this are dropped
local ICON = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew"

local loginAt, joinedAt, joinUntil, nextJoin, channel
local channelIndex = 1
local retries = 0            -- rounds of the names that ended without a channel this session
local lostCheckAt, lostMisses = 0, 0
local asked = false
local rejoinAsk, rejoinAskUsed = false, false   -- after losing the channel: ask again once, even within the hour
local extra                                     -- { at, v }: one ask after hearing a newer version named
local extraFor, extraForN, lastExtra = {}, 0, -math.huge   -- [claimed version] = asked for it this session
local askedAt                                   -- GetTime() of this session's last ask (nil: none yet)
-- One clock for the ask pacing: GetTime(). The saved times (time(), for /reload
-- and logins) are converted once at login and written when they change; a
-- wall clock set back or forward mid-session changes nothing here.
local askA, askC = -math.huge, -math.huge       -- the last ask / the last covered ask on this realm
local askLog = {}            -- GetTime() of this realm's asks in the last ASK_CAP_SPAN s (saved as q, time())
local accountLog = {}        -- the same for the whole account (versionChannels.account.q)
local accountAsk = -math.huge   -- GetTime() of the account's last ask anywhere (versionAskedAt)
local askMine = false        -- the last ask on this realm was this character's
local flagAt                 -- GetTime(): a note was waiting for its check at the last /reload or logout
local intakeFrame, intakeN, intakeOn = nil, 0, true
local spill = {}             -- notes waiting for room in the check queue: { from, v, d, s, id, at }
local lostAt                 -- GetTime(): a note could not be kept for its check (unknown until one verifies)
local verified, verifiedN = {}, 0   -- [sender] = true: a note of theirs verified this session
local seconds = {}           -- queue indexes of second notes (a sender's 2nd queued): room for a newcomer's first
local lostFrame              -- GetTime() of the last frame in which a note was dropped (marked lost)
local askCWall               -- time() of the last covered ask: green also needs the wall clock to agree
local answer                 -- { at, v, since, askers, n }: a planned answer to asks up to `since`
local lastSent = -math.huge
local noteLog = {}           -- GetTime() of this copy's notes in the last NOTE_CAP_SPAN s (saved as w, time())
local answeredTo, answeredN = {}, 0   -- [asker] = GetTime() a note of this copy answered their ask
local lostFrom, hiddenFrom   -- GetTime(): an own ask from then on (and after the mark) can end the mark
local earlyAt                -- GetTime(): the planned early ask after a lost or hidden message
local heardAt = {}           -- [version] = GetTime() the note was last heard on the channel
local inboxSecond, inboxCount = 0, 0
local inboxBy = {}           -- [sender] = messages handled this second (one entry per sender heard)
local arrivals = 0           -- arrival order of the notes waiting for their check
local lastCheck = -math.huge
local pending, pendingN = {}, 0  -- [sender] = the newest unchecked note from them: { v, d, s, id, at }
local checkedAt = {}         -- [sender] = when a note of theirs was last checked
local failed, failedN = {}, 0
local liar, liarN = {}, 0      -- [sender] = notes of theirs that failed this session
local failedOrder, failedHead = {}, 1   -- arrival order of the two lists: the oldest is dropped first
local liarOrder, liarHead = {}, 1
-- Notes past NOTE_FRAME_MAX in one frame: read on the next frames, in order.
local noteText, noteFrom, noteAt, noteHead, noteTail = {}, {}, {}, 1, 0   -- noteText false: made room
local noteLive = 0           -- notes waiting (not counting the ones dropped to make room)
local noteFlood = {}         -- [i] = true: kept from a frame past its intake budget (a flood)
local noteQueued = {}        -- [sender] = notes of theirs in the queue (at most SENDER_MAX)
local noteFrame, noteRead = nil, 0
local noteDrain
local draining = false       -- noteDrain is shown (kept in step with Show / Hide: no call per kept note)
local pendingShow, shownThisSession = false, false
local best                   -- the newest valid note known: { v, d, s }
local notice
local stats = { qIn = 0, qOut = 0, nIn = 0, nOut = 0, valid = 0, invalid = 0, dropped = 0, joinTries = 0,
    quietAnswers = 0, hidden = 0, lost = 0, extraAsks = 0, evicted = 0, checkFrames = 0, checkMaxMs = 0, askBlocked = 0,
    spilled = 0, lostNotes = 0, earlyAsks = 0, askerQuiet = 0 }
Version.stats = stats

local function db() return ns.DB() end
local function On() return db().versionCheck ~= false end

-- Kept per realm and faction (the channel's reach), across /reload and logins,
-- in time() seconds: a = the last ask there, c = the last ask whose answers
-- had time to arrive (the copy stayed on the channel), h / hv = when the newest
-- note (hv) was last heard there, s = when this account last sent one there.
local function ChannelKey()
    local realm = GetRealmName and S.Call(GetRealmName)
    local faction = UnitFactionGroup and S.Call(UnitFactionGroup, "player")
    return (type(realm) == "string" and realm ~= "" and realm or "?") .. "|"
        .. (type(faction) == "string" and faction ~= "" and faction or "?")
end

local function Here(create)
    local all = db().versionChannels
    if type(all) ~= "table" then
        if not create then return nil end
        all = {}
        db().versionChannels = all
    end
    local key = ChannelKey()
    local e = all[key]
    if type(e) ~= "table" then
        if not create then return nil end
        e = {}
        all[key] = e
    end
    return e
end

-- Writes a GetTime() moment for the save twice: as time() seconds, and as the
-- GetTime() value itself (<field>g). GetTime() keeps counting through a /reload
-- and cannot be set back or forward, so the load prefers it; time() is used
-- after a game restart.
local function SaveTime(field, at, e)
    e = e or Here(true)
    e[field] = math.floor(time() - (GetTime() - at) + 0.5)
    e[field .. "g"] = at
end

local function SaveList(e, list, field)
    field = field or "q"
    local q, qg = {}, {}
    for i, at in ipairs(list) do q[i], qg[i] = math.floor(time() - (GetTime() - at) + 0.5), at end
    e[field], e[field .. "g"] = q, qg
end

-- The times in list that are under span s old (in place, oldest first).
local function Prune(list, now, span)
    local n = 0
    for i = 1, #list do
        local at = list[i]
        list[i] = nil
        if now - at < span then n = n + 1 list[n] = at end
    end
    return list
end

local function AccountEntry()
    local all = db().versionChannels
    if type(all) ~= "table" then all = {} db().versionChannels = all end
    if type(all[ACCOUNT_KEY]) ~= "table" then all[ACCOUNT_KEY] = {} end
    return all[ACCOUNT_KEY]
end

local function MyId()
    local id = UnitGUID and S.Call(UnitGUID, "player")
    return type(id) == "string" and id or nil
end

---------------------------------------------------------------------------
-- Versions and notes
---------------------------------------------------------------------------
-- "1.2.3" -> { 1, 2, 3 }; anything else (a dev copy's "?") -> nil.
function Version.Parse(v)
    if type(v) ~= "string" or #v > 20 then return nil end
    local a, b, c = v:match("^(%d+)%.(%d+)%.(%d+)$")
    if not a then return nil end
    return { tonumber(a), tonumber(b), tonumber(c) }
end
local Parse = Version.Parse

-- -1 / 0 / 1; nil when either is not a version.
function Version.Compare(x, y)
    local a, b = Parse(x), Parse(y)
    if not a or not b then return nil end
    for i = 1, 3 do
        if a[i] ~= b[i] then return a[i] < b[i] and -1 or 1 end
    end
    return 0
end
local Compare = Version.Compare

function Version.Mine() return Parse(ns.VERSION) and ns.VERSION or nil end

local function Newer(x, y) return Compare(x, y) == 1 end
local function AtLeast(x, y) local c = Compare(x, y) return c == 1 or c == 0 end

-- True when the note is signed with the author's key. step: see Signature.Verify.
function Version.Valid(note, step)
    if type(note) ~= "table" or not Parse(note.v) or type(note.d) ~= "string" or not note.d:match("^%d%d%d%d%-%d%d%-%d%d$") then
        return false
    end
    return Sig.Verify(ns.NAME .. "|" .. note.v .. "|" .. note.d, note.s, ns.RELEASE_KEY, step) == true
end

function Version.Best() return best end

-- The newest released version newer than this copy, as a note, or nil.
function Version.Newer()
    local mine = Version.Mine()
    if best and mine and Newer(best.v, mine) then return best end
end

local function Learn(note, saved)
    if best and not Newer(note.v, best.v) then return end
    -- Kept and passed on in its one spelling (a saved note may have another).
    local s = Sig.Canonical(note.s) or note.s
    best = { v = note.v, d = note.d, s = s }
    if extra and not Newer(extra.v, note.v) then extra = nil end
    if not saved then db().versionNews = { v = note.v, d = note.d, s = s, at = time() } end
    if Version.Newer() and not shownThisSession then pendingShow = true end
    ns.Refresh()
end

---------------------------------------------------------------------------
-- The channel
---------------------------------------------------------------------------
local function ChannelId(name)
    name = name or channel
    if not (name and GetChannelName) then return nil end
    local id = S.Call(GetChannelName, name)
    return type(id) == "number" and id > 0 and id or nil
end

-- Its lines never reach a chat window: the join notice, players joining and
-- leaving, and anyone typing in it.
local function Ours(...)
    for i = 1, select("#", ...) do
        local v = S.Value((select(i, ...)))
        if type(v) == "string" then
            v = v:lower()
            for _, name in ipairs(CHANNELS) do
                if v:find(name:lower(), 1, true) then return true end
            end
        end
    end
    return false
end

local function Filter(_, _, _, _, _, channelName, _, _, _, _, baseName)
    if Ours(channelName, baseName) then return true end
    return false
end

local FILTERED = { "CHAT_MSG_CHANNEL", "CHAT_MSG_CHANNEL_NOTICE", "CHAT_MSG_CHANNEL_NOTICE_USER", "CHAT_MSG_CHANNEL_JOIN",
    "CHAT_MSG_CHANNEL_LEAVE" }

local function HideFromChatWindows(name)
    local remove = ChatFrame_RemoveChannel
    for i = 1, (NUM_CHAT_WINDOWS or 10) do
        local frame = _G["ChatFrame" .. i]
        if frame then
            if remove then
                pcall(remove, frame, name)
            elseif frame.RemoveChannel then
                pcall(frame.RemoveChannel, frame, name)
            end
        end
    end
end

-- Every name failed (or the channel was lost): start over from the first
-- name after 5, 15, then every 30 minutes. A hostile owner who holds the
-- names gives up the channel some time; the copy is back once it is free.
local function RetryLater(now)
    retries = retries + 1
    channelIndex, joinUntil = 1, nil
    nextJoin = now + RETRY[math.min(retries, #RETRY)]
end

local function NextName(now)
    channelIndex = channelIndex + 1
    if CHANNELS[channelIndex] then
        nextJoin = now + 1
    else
        RetryLater(now)
    end
end

-- The server confirms a join a moment later: Joined() polls for it. A
-- channel that will not take us (password, ban, no free slot) -> the next name.
local function Join(now)
    stats.joinTries = stats.joinTries + 1
    local name = CHANNELS[channelIndex]
    local join = JoinTemporaryChannel or JoinChannelByName
    if not join then
        stats.joinError, nextJoin = "the game has no channel join function", nil
        return
    end
    local ok, err = pcall(join, name)
    if ok then
        joinUntil = now + JOIN_WAIT
    else
        stats.joinError = "the game's join call failed on " .. name .. ": " .. tostring(err):sub(1, 100)
        NextName(now)
    end
end

local function Joined(now)
    local name = CHANNELS[channelIndex]
    if ChannelId(name) then
        channel, joinedAt, joinUntil, nextJoin, stats.joinError = name, now, nil, nil, nil
        HideFromChatWindows(name)
    elseif now >= joinUntil then
        joinUntil = nil
        stats.joinError = "could not join " .. name .. " (password, ban, or all channel slots in use?)"
        NextName(now)
    end
end

-- The channel went away after the join: left by hand (it is listed in the
-- game's chat channels), another addon, or the owner's kick or ban. Loading
-- screens and /reload keep it. Join again later and ask again once.
local function Lost(now)
    stats.lost = stats.lost + 1
    stats.joinError = "left the channel " .. tostring(channel) .. " (left by hand, another addon, or a kick or ban)"
    channel, joinedAt, joinUntil, answer, extra, asked = nil, nil, nil, nil, nil, false
    if not rejoinAskUsed then rejoinAsk, rejoinAskUsed = true, true end
    RetryLater(now)
end

local function Leave()
    if channel and ChannelId(channel) and LeaveChannelByName then pcall(LeaveChannelByName, channel) end
    channel, joinedAt, joinUntil, asked, answer, extra = nil, nil, nil, false, nil, nil
    channelIndex, stats.joinTries, retries, rejoinAsk = 1, 0, 0, false
    nextJoin = loginAt and GetTime() or nil
end

-- Older clients return true / false, newer ones a result code (0 = sent); kept for the status lines.
local function Send(msg)
    local api, id = C_ChatInfo, ChannelId()
    if not (id and api and api.SendAddonMessage) then return false end
    local ok, result = pcall(api.SendAddonMessage, PREFIX, msg, "CHANNEL", id)
    result = S.Value(result)
    stats.lastSend = ok and tostring(result) or ("error: " .. tostring(result))
    return ok and result ~= false and (result == nil or result == true or result == 0)
end

---------------------------------------------------------------------------
-- Messages in
---------------------------------------------------------------------------
-- Your own messages come back to you. On Forever the sender reads "First
-- Surname-Realm" while UnitName gives "First": the guild helpers know both.
local function FromMe(sender)
    local G = ns.Guild
    if G and G.FromFull and G.Me then
        local me = G.Me()
        if me and G.FromFull(sender) == me then return true end
    end
    local me = UnitName and S.Call(UnitName, "player")
    return type(me) == "string" and (sender == me or sender:match("^([^%-]+)") == me)
end

-- Late-skewed random wait in [0, WAIT_SPAN]: density grows as e^(skew t), so with
-- many copies racing, few draw an early time and the first one silences the rest.
function Version.Wait(u)
    u = u or math.random()
    local k = WAIT_SKEW
    return WAIT_SPAN / k * math.log(1 + u * (math.exp(k) - 1))
end

-- A real note for version v went over the channel at `at`: it answers every ask made before it.
function Version.Heard(v, at)
    heardAt[v] = math.max(heardAt[v] or -math.huge, at)
    if best and v == best.v then
        local e = Here(true)
        e.h, e.hv = math.floor(time() - (GetTime() - heardAt[v]) + 0.5), v
    end
    if answer and AtLeast(v, answer.v) and at >= answer.since then
        answer = nil
        stats.quietAnswers = stats.quietAnswers + 1
    end
end

-- The first moment an own ask can end a mark set at `at`: ASKER_GAP after it.
-- The missed message may have been a holder's answer to an ask of ours, and a
-- holder answers the same asker only once in ASKER_GAP (and may be at its
-- hourly cap): an ask of ours that hears nothing before then proves nothing.
local function MarkFrom(at)
    return at + ASKER_GAP
end

-- One early ask of our own after a mark, 5-10 minutes later (never before the
-- mark's `from`), instead of waiting for the hourly one.
local function PlanEarly(at, from)
    if earlyAt then
        if earlyAt < from then earlyAt = from end
        return
    end
    earlyAt = math.max(at + EARLY_MIN + math.random() * (EARLY_MAX - EARLY_MIN), from)
end

-- A note that cannot be kept for its check, for any reason: counted, and the
-- status stays unknown until an own ask after it has been listened out with
-- nothing dropped and nothing waiting.
local function MarkLost(now)
    stats.lostNotes, lostAt, lostFrame = stats.lostNotes + 1, now, now
    lostFrom = math.max(lostFrom or -math.huge, MarkFrom(now))
    PlanEarly(now, lostFrom)
end

-- A full check queue makes room for a newcomer by dropping the waiting note of
-- the sender whose notes failed most often, when that is more than the newcomer's.

local function MakeRoom(newcomerLies)
    local worst, most = nil, newcomerLies
    for sender in pairs(pending) do
        local lies = liar[sender] or 0
        if lies > most then worst, most = sender, lies end
    end
    if not worst then return false end
    pending[worst], pendingN = nil, pendingN - 1
    stats.evicted = stats.evicted + 1
    MarkLost(GetTime())   -- dropped unchecked (it may be a replay of the real note): a loss
    return true
end

-- Past the frame's intake budget: nothing is parsed. Only a note-shaped
-- message from a sender with nothing waiting and no failed note (its first)
-- goes in the queue, marked as from a flood; the rest is dropped at once.
-- A hidden (secret) message on our prefix may have been a note. Its mark ends
-- the same way as a loss's (an own ask after it listened out with nothing
-- waiting), but it is counted apart and never ends or sets the lost mark.
local hiddenAt
local function MarkHidden(now)
    stats.hidden, hiddenAt = stats.hidden + 1, now
    hiddenFrom = math.max(hiddenFrom or -math.huge, MarkFrom(now))
    PlanEarly(now, hiddenFrom)
end

-- A full queue makes room for a new sender's first note by dropping the newest
-- second note of another sender (not one whose notes verified).
local function SecondRoom(now)
    while seconds[1] do
        local i = seconds[#seconds]
        seconds[#seconds] = nil
        local from = noteText[i] and noteFrom[i]
        if from and (noteQueued[from] or 0) >= SENDER_MAX and not verified[from] then
            noteText[i], noteFlood[i] = false, nil
            noteQueued[from], noteLive = noteQueued[from] - 1, noteLive - 1
            stats.evicted = stats.evicted + 1
            MarkLost(now)
            return true
        end
    end
    return false
end

local function Overflow(text, sender, now, dist)
    local full = noteLive >= NOTE_QUEUE_MAX
    if full and lostFrame == now and not seconds[1] then
        -- Full, nothing to make room with, and this frame's loss already marked: no reads at all.
        stats.dropped = stats.dropped + 1
        return
    end
    -- The distribution first: a message that is not on the channel (a whisper...) is
    -- dropped after one read; one whose distribution cannot be read may have been a
    -- note on the channel: the hidden mark, never "not ours".
    -- Nothing is compared before it is known readable (== is not safe on a secret;
    -- type() is): an unreadable one is told from nil by type() alone.
    if not IsReadable(dist) then
        stats.dropped = stats.dropped + 1
        if type(dist) ~= "nil" then MarkHidden(now) end
        return
    end
    if dist ~= "CHANNEL" then
        stats.dropped = stats.dropped + 1
        return
    end
    -- Text and sender: one that is there but cannot be read (a secret) may have been a note.
    local tr, sr = IsReadable(text), IsReadable(sender)
    if not (tr and sr) then
        stats.dropped = stats.dropped + 1
        if (not tr and type(text) ~= "nil") or (not sr and type(sender) ~= "nil") then MarkHidden(now) end
        return
    end
    if type(text) ~= "string" or type(sender) ~= "string" or #text > 255 then
        stats.dropped = stats.dropped + 1   -- not a note: no loss
        return
    end
    local b1, b2 = text:byte(1, 2)
    if b1 ~= 78 or b2 ~= 126 then   -- not "N~": not a note, no loss
        stats.dropped = stats.dropped + 1
        return
    end
    if liar[sender] then
        -- A sender whose note failed may still send the real one (a replay): dropped
        -- unchecked, so it is a loss like any other.
        stats.dropped = stats.dropped + 1
        MarkLost(now)
        return
    end
    local queued = noteQueued[sender] or 0
    if queued >= SENDER_MAX or (full and (queued > 0 or not SecondRoom(now))) then
        stats.dropped = stats.dropped + 1
        MarkLost(now)
        return
    end
    noteQueued[sender], noteTail, noteLive = queued + 1, noteTail + 1, noteLive + 1
    noteText[noteTail], noteFrom[noteTail], noteAt[noteTail], noteFlood[noteTail] = text, sender, now, true
    if queued + 1 >= SENDER_MAX then seconds[#seconds + 1] = noteTail end
    if not draining then draining = true noteDrain:Show() end
end

function Version.OnMessage(prefix, text, dist, sender)
    local now = GetTime()
    if now ~= intakeFrame then intakeFrame, intakeN, intakeOn = now, 0, On() end
    if not intakeOn or S.Value(prefix) ~= PREFIX then return end
    -- A bounded intake per frame, before any parsing: a frame of thousands costs little.
    intakeN = intakeN + 1
    if intakeN > INTAKE_MAX then return Overflow(text, sender, now, dist) end
    -- Only messages on the channel count: a whisper (or any other distribution) of a
    -- real note could otherwise silence holders without ever reaching the askers. A
    -- distribution that cannot be read may have been the channel: the hidden mark.
    if not IsReadable(dist) then
        if type(dist) ~= "nil" then MarkHidden(now) end   -- type(), never ==, on what may be a secret
        return
    end
    if dist ~= "CHANNEL" then return end
    local second = math.floor(now)
    if second ~= inboxSecond then
        inboxSecond, inboxCount = second, 0
        for k in pairs(inboxBy) do inboxBy[k] = nil end
    end
    -- Hidden (secret) arguments cannot be read: counted, so the status can say so.
    local tr, sr = IsReadable(text), IsReadable(sender)
    if not (tr and sr) then
        -- One that is there but cannot be read may have been a note: unknown until an ask of ours is answered.
        if (not tr and type(text) ~= "nil") or (not sr and type(sender) ~= "nil") then MarkHidden(now) end
        return
    end
    if type(text) ~= "string" or #text > 255 or type(sender) ~= "string" then return end
    -- Asks share 10 a second; a note always gets in (within its sender's share),
    -- so a crowd of askers or forgers cannot keep a real note from being read.
    local isNote = text:byte(1) == 78 and text:byte(2) == 126   -- "N~"
    if not isNote and inboxCount >= INBOX_MAX then
        stats.dropped = stats.dropped + 1
        return
    end
    -- Each sender gets a share of the second, so one fast sender cannot crowd out the rest.
    local mine = (inboxBy[sender] or 0) + 1
    if mine > SENDER_MAX then
        stats.dropped = stats.dropped + 1
        if isNote then MarkLost(now) end
        return
    end
    inboxBy[sender], inboxCount = mine, inboxCount + 1
    if isNote then
        -- At most NOTE_FRAME_MAX notes are read a frame; the rest wait their turn (a burst
        -- of hundreds would otherwise cost the frame), none is dropped for the crowd.
        if noteFrame ~= now then noteFrame, noteRead = now, 0 end
        if noteRead >= NOTE_FRAME_MAX or noteLive > 0 then
            local queued = noteQueued[sender] or 0
            if queued >= SENDER_MAX or (noteLive >= NOTE_QUEUE_MAX and not Version.QueueRoom()) then
                stats.dropped = stats.dropped + 1
                MarkLost(now)
                return
            end
            noteQueued[sender], noteTail, noteLive = queued + 1, noteTail + 1, noteLive + 1
            noteText[noteTail], noteFrom[noteTail], noteAt[noteTail] = text, sender, now
            if queued + 1 >= SENDER_MAX then seconds[#seconds + 1] = noteTail end
            if not draining then draining = true noteDrain:Show() end
            return
        end
        noteRead = noteRead + 1
        if not FromMe(sender) then Version.HandleNote(text:sub(3), sender, now) end
        return
    end
    if FromMe(sender) then return end

    local kind, rest = text:match("^([QN])~(.*)$")
    if kind == "Q" then
        stats.qIn = stats.qIn + 1
        -- They know less than this copy: one answer later covers them and every ask before it.
        -- An asker this copy answered within ASKER_GAP is left to the others.
        if best and Parse(rest) and Newer(best.v, rest) then
            local at = answeredTo[sender]
            if at and now - at < ASKER_GAP then
                stats.askerQuiet = stats.askerQuiet + 1
            else
                if answer then
                    answer.since = now
                else
                    -- Timed from the end of the channel's minute: copies that would otherwise all
                    -- fire just after it, before hearing each other, draw a fresh wait.
                    local free = (heardAt[best.v] or -math.huge) + CHANNEL_GAP
                    answer = { at = math.max(now, free) + Version.Wait(), v = best.v, since = now, askers = {}, n = 0 }
                end
                if not answer.askers[sender] and answer.n < MAX_ANSWERED then
                    answer.askers[sender], answer.n = true, answer.n + 1
                end
            end
        end
        if Parse(rest) then
            if extra and Newer(extra.v, rest) then
                -- Another copy asked for less than was named: its answer reaches this copy too.
                extra = nil
            elseif not extra and joinedAt and not extraFor[rest] and extraForN < MAX_EXTRA and Newer(rest, Version.Know()) then
                -- A newer version was named (an updated copy asking): ask now rather than at
                -- the next hourly ask. Late-skewed wait, so in a crowd one asks for all.
                -- Once per claimed version and 20 minutes apart: a forged claim spends only
                -- its own ask, and a real one named later still gets one.
                extra = { at = math.max(now, lastExtra + EXTRA_GAP) + Version.Wait() * EXTRA_SPAN / WAIT_SPAN, v = rest }
            end
        end
    end
end

-- A note message (the text after "N~") from sender, heard at `now`.
function Version.HandleNote(rest, sender, now)
    do
        stats.nIn = stats.nIn + 1
        local v, d, s = rest:match("^([%d%.]+)~([%d%-]+)~([%w%+/=]+)$")
        if not (v and Parse(v)) then return end
        -- One spelling: the same signature written another way is the same note.
        -- Text that is not base64 stays as it came (its check fails as before).
        s = Sig.Canonical(s) or s
        -- Only a real note counts as heard (and silences answers): the exact note this copy
        -- already checked, or a newer one once its signature checks out. Otherwise a stream of
        -- fakes could keep every copy quiet and newcomers would never hear the real one.
        if best and v == best.v and d == best.d and s == best.s then
            Version.Heard(v, now)
            return
        end
        if best and not Newer(v, best.v) then return end
        local id = v .. "~" .. d .. "~" .. s
        if failed[id] then return end   -- this exact note already failed its check
        if (liar[sender] or 0) >= MAX_LIES then
            -- A newer note from a sender not heard again: it could be the real one replayed.
            MarkLost(now)
            return
        end
        -- One waiting note per sender, so a stream from one copy never pushes out another's.
        local old = pending[sender]
        if old and not Newer(v, old.v) then
            -- Behind that sender's own waiting note (which may be a forged higher one).
            if old.id ~= id then MarkLost(now) end
            return
        end
        if old then MarkLost(now) end   -- its waiting note is replaced unchecked
        if not old then
            if pendingN >= MAX_PENDING and not MakeRoom(liar[sender] or 0) then
                -- The check queue is full: held for the next free place, never dropped silently.
                for _, x in ipairs(spill) do
                    if x.from == sender then x.v, x.d, x.s, x.id, x.at = v, d, s, id, now return end
                end
                if #spill < SPILL_MAX then
                    spill[#spill + 1] = { from = sender, v = v, d = d, s = s, id = id, at = now }
                    stats.spilled = stats.spilled + 1
                else
                    MarkLost(now)
                end
                return
            end
            pendingN = pendingN + 1
        end
        arrivals = arrivals + 1
        pending[sender] = { v = v, d = d, s = s, id = id, at = now, n = arrivals }
    end
end

-- A full note queue makes room by dropping its oldest entry that looks forged:
-- from a sender whose notes already failed, or one with its whole share (2)
-- waiting. A sender with one note waiting and no failure keeps it. Looks at the
-- oldest NOTE_ROOM_SCAN entries only (a constant cost per message).
function Version.QueueRoom()
    local seen, i = 0, noteHead
    while i <= noteTail and seen < NOTE_ROOM_SCAN do
        local from = noteFrom[i]
        if noteText[i] then
            seen = seen + 1
            if not verified[from] and ((liar[from] or 0) > 0 or (noteQueued[from] or 0) >= SENDER_MAX) then
                noteText[i] = false
                local left = (noteQueued[from] or 1) - 1
                noteQueued[from], noteLive = left > 0 and left or nil, noteLive - 1
                stats.evicted = stats.evicted + 1
                MarkLost(GetTime())   -- a waiting note dropped to make room is a loss too
                return true
            end
        end
        i = i + 1
    end
    -- Then the newest entry kept from a flood: a sender heard alone keeps its note.
    seen, i = 0, noteTail
    while i >= noteHead and seen < NOTE_ROOM_SCAN do
        local from = noteFrom[i]
        if noteText[i] then
            seen = seen + 1
            if noteFlood[i] and not verified[from] then
                noteText[i], noteFlood[i] = false, nil
                local left = (noteQueued[from] or 1) - 1
                noteQueued[from], noteLive = left > 0 and left or nil, noteLive - 1
                stats.evicted = stats.evicted + 1
                MarkLost(GetTime())   -- a waiting note dropped to make room is a loss too
                return true
            end
        end
        i = i - 1
    end
    return false
end

function Version.NoteQueueLength() return noteLive end
function Version.Queued(sender) return noteQueued[sender] or 0 end

-- The note queue, NOTE_FRAME_MAX a frame (shared with the notes read as they arrive).
noteDrain = CreateFrame("Frame")
noteDrain:Hide()
noteDrain:SetScript("OnUpdate", function(self)
    local now = GetTime()
    if noteFrame ~= now then noteFrame, noteRead = now, 0 end
    -- Read only while the check queue has room: the rest wait here, never refused.
    while noteHead <= noteTail and noteRead < NOTE_FRAME_MAX and pendingN < MAX_PENDING do
        local i = noteHead
        local text, from, at = noteText[i], noteFrom[i], noteAt[i]
        noteText[i], noteFrom[i], noteAt[i], noteFlood[i], noteHead = nil, nil, nil, nil, i + 1
        if text then
            local left = (noteQueued[from] or 1) - 1
            noteQueued[from], noteLive = left > 0 and left or nil, noteLive - 1
            noteRead = noteRead + 1
            if On() and not FromMe(from) then Version.HandleNote(text:sub(3), from, at) end
        end
    end
    if noteHead > noteTail then
        noteHead, noteTail, noteLive = 1, 0, 0
        for k in pairs(seconds) do seconds[k] = nil end
        draining = false
        self:Hide()
    end
end)

-- One signature step (a multiplication, ~0.2 ms): the check's share of this
-- frame is about CHECK_FRAME_MS; past it the job pauses until the next frame.
local step = { frame = 0, ms = 0, cost = 0, last = 0 }
local function CheckStep()
    local D = ns.Data
    local t = D and D.Clock and D.Clock()
    if not t then return end   -- no clock (the test mock): the check runs whole
    local frame, dt = GetTime(), t - step.last
    if frame ~= step.frame then
        step.frame, step.ms = frame, dt
        stats.checkFrames = stats.checkFrames + 1
    else
        step.ms = step.ms + dt
    end
    if dt > step.cost then step.cost = dt end
    if step.ms > stats.checkMaxMs then stats.checkMaxMs = step.ms end
    if step.ms + step.cost > CHECK_FRAME_MS then
        D.Pause()
    else
        D.Step()
    end
    step.last = D.Clock() or t
end

local function ClearFlag()
    flagAt = nil
    local e = Here()
    if e then e.np, e.npg = nil, nil end
end

-- Senders whose notes verified this session, at most MAX_VERIFIED.
function Version.MarkVerified(from)
    if not verified[from] and verifiedN < MAX_VERIFIED then verified[from], verifiedN = true, verifiedN + 1 end
end
function Version.VerifiedCount() return verifiedN end

local function Checked(from, note, ok, now)
    if ok then
        -- An answer that passed the signature check ends the /reload flag. The lost and
        -- hidden marks end only with an own ask listened out (Tick): a note that checks
        -- out may answer someone else's ask, and the one missed may have been newer.
        if flagAt then ClearFlag() end
        Version.MarkVerified(from)
    end
    if best and not Newer(note.v, best.v) then return end
    if ok then
        stats.valid = stats.valid + 1
        Learn(note)
        Version.Heard(note.v, note.at or now)
    else
        stats.invalid = stats.invalid + 1
        if not failed[note.id] then
            if failedN >= MAX_FAILED then
                failed[failedOrder[failedHead]], failedOrder[failedHead] = nil, nil
                failedHead, failedN = failedHead + 1, failedN - 1
            end
            failedOrder[failedHead + failedN], failed[note.id], failedN = note.id, true, failedN + 1
        end
        if not liar[from] then
            -- Full: the sender remembered longest is forgotten, never the whole list
            -- (a wipe would let every name be used again at once).
            if liarN >= MAX_LIARS then
                liar[liarOrder[liarHead]], liarOrder[liarHead] = nil, nil
                liarHead, liarN = liarHead + 1, liarN - 1
            end
            liarOrder[liarHead + liarN], liarN = from, liarN + 1
        end
        liar[from] = (liar[from] or 0) + 1
        -- The same forgery waiting from others is dropped with it.
        for sender, n in pairs(pending) do
            if n.id == note.id then pending[sender], pendingN = nil, pendingN - 1 end
        end
    end
end

-- One check per CHECK_GAP, run as a background job a few steps a frame. The
-- turns alternate: the sender checked longest ago (then the note that arrived
-- first: a claimed higher version does not jump the queue), then the newest
-- note from a sender never checked. So a stream of fakes from one copy cannot
-- keep a real note from its turn, and neither can a flood of new names: the
-- newest arrival is checked within two turns, the oldest in its order.
local checking, checkTurn   -- { from, note, at, ok }: the note being checked
local function CheckQueued(now)
    if checking then
        if checking.ok ~= nil then
            local c = checking
            checking, lastCheck = nil, now
            Checked(c.from, c.note, c.ok, now)
        elseif ns.Data and ns.Data.Pending and ns.Data.Pending("version:check") then
            -- Waiting, or paused between steps (combat, no frames for a while): it goes on
            -- from where it stopped. Only a job that is gone (an error) times out.
            checking.at = now
        elseif now - checking.at > CHECK_TIMEOUT then
            checking = nil   -- the job was dropped (an error): its note counts as lost
            MarkLost(now)
        end
        return
    end
    if pendingN == 0 or now - lastCheck < CHECK_GAP then return end
    checkTurn = (checkTurn or 0) + 1
    local from, note
    -- A sender whose notes verified before goes first (a holder with a newer release).
    for sender, n in pairs(pending) do
        if verified[sender] and (not note or n.n < note.n) then from, note = sender, n end
    end
    if not from and checkTurn % 2 == 0 then
        for sender, n in pairs(pending) do
            if not checkedAt[sender] and (not note or n.n > note.n) then from, note = sender, n end
        end
    end
    if not from then
        for sender, n in pairs(pending) do
            local a, b = checkedAt[sender] or -math.huge, from and (checkedAt[from] or -math.huge)
            if not from or a < b or (a == b and n.n < note.n) then from, note = sender, n end
        end
    end
    pending[from], pendingN, checkedAt[from], lastCheck = nil, pendingN - 1, now, now
    -- The place this frees goes to a note held while the queue was full.
    local held = table.remove(spill, 1)
    if held then
        local was = pending[held.from]
        if not was then pendingN = pendingN + 1 end
        if not was or Newer(held.v, was.v) then
            arrivals = arrivals + 1
            pending[held.from] = { v = held.v, d = held.d, s = held.s, id = held.id, at = held.at, n = arrivals }
        end
    end
    if best and not Newer(note.v, best.v) then return end
    local D = ns.Data
    if not (D and D.Background) then
        Checked(from, note, Version.Valid(note), now)
        return
    end
    local c = { from = from, note = note, at = now }
    checking = c
    D.Background("version:check", function()
        step.frame, step.ms, step.last = GetTime(), 0, (D.Clock and D.Clock()) or 0
        stats.checkFrames = stats.checkFrames + 1
        c.ok = Version.Valid(note, CheckStep) == true
    end)
end

---------------------------------------------------------------------------
-- Messages out
---------------------------------------------------------------------------
local lastAskTry = -math.huge

-- The newest version this copy knows of: what its ask names.
function Version.Know()
    local mine = Version.Mine()
    return (best and mine and Newer(best.v, mine) and best.v) or mine or (best and best.v) or "0.0.0"
end

-- The hard cap: nil when an ask may go now, else why not.
local function AskBlocked(now)
    local kept = {}
    for _, at in ipairs(askLog) do
        if now - at < ASK_CAP_SPAN then kept[#kept + 1] = at end
    end
    askLog = kept
    if #askLog >= ASK_CAP then
        return "ask cap: " .. ASK_CAP .. " asks in the last hour on this realm, next in "
            .. math.max(1, math.ceil((askLog[1] + ASK_CAP_SPAN - now) / 60)) .. " min"
    end
    kept = {}
    for _, at in ipairs(accountLog) do
        if now - at < ASK_CAP_SPAN then kept[#kept + 1] = at end
    end
    accountLog = kept
    if #accountLog >= ACCOUNT_CAP then
        return "ask cap: " .. ACCOUNT_CAP .. " asks in the last hour for the account, next in "
            .. math.max(1, math.ceil((accountLog[1] + ASK_CAP_SPAN - now) / 60)) .. " min"
    end
    local last = math.max(askLog[#askLog] or -math.huge, accountAsk)
    if now - last < ASK_MIN_GAP then
        return "ask cap: the last ask was under " .. ASK_MIN_GAP .. " s ago"
    end
end

-- The one place an ask is sent (the hourly, rejoin and extra asks all come here).
local ownAskAt               -- GetTime() of this copy's last own ask (hourly or rejoin, not an extra ask)

local function SendAsk(now, isExtra)
    lastAskTry = now
    local why = AskBlocked(now)
    if why then
        stats.askBlocked, stats.askBlockedWhy, stats.askBlockedAt = stats.askBlocked + 1, why, now
        return false
    end
    if Send("Q~" .. Version.Know()) then
        stats.qOut = stats.qOut + 1
        db().versionAskedAt = time()   -- the account-wide gap (also read by older copies)
        askedAt, askA, accountAsk, askMine, extra = now, now, now, true, nil
        if not isExtra then ownAskAt = now end
        askLog[#askLog + 1] = now
        accountLog[#accountLog + 1] = now
        local e, acct = Here(true), AccountEntry()
        SaveList(e, askLog)
        SaveList(acct, accountLog)
        SaveTime("a", now, e)
        SaveTime("ag", now, acct)
        e.ab = MyId()
        return true
    end
    return false
end
Version.SendAsk = SendAsk

-- Due when no ask on this realm and faction had its answers within the hour; an
-- ask by another character still waiting for them (under COVERED s) is left alone,
-- and this character's own ask (before a /reload too) is never repeated within the hour.
local function AskDue(now)
    return now - askC >= ASK_GAP and now - askA >= COVERED and not (askMine and now - askA < ASK_GAP)
end

-- The hourly ask; after joining again (rejoinAsk) once even within the hour.
local function Ask(now)
    asked = true
    local due = AskDue(now)
    if not (due or rejoinAsk) then return end
    -- A send the game refused is tried again a minute later, not every tick.
    if now - lastAskTry < 60 then
        if not due then asked = false end
        return
    end
    if SendAsk(now) then
        rejoinAsk = false
    elseif not due then
        asked = false
    end
end

-- Remembers that a note of this copy answered asker (MAX_ANSWERED at most; when
-- full, the ones older than ASKER_GAP are forgotten first).
local function RememberAnswered(asker, now)
    if not answeredTo[asker] then
        if answeredN >= MAX_ANSWERED then
            for k, at in pairs(answeredTo) do
                if now - at >= ASKER_GAP then answeredTo[k], answeredN = nil, answeredN - 1 end
            end
            if answeredN >= MAX_ANSWERED then return end
        end
        answeredN = answeredN + 1
    end
    answeredTo[asker] = now
end

local function Answer(now)
    if not best then answer = nil return end
    -- NOTE_CAP notes in the last hour from this copy: the others answer, unless this
    -- copy's last note is ASKER_GAP old (then it may be the only holder online: answer).
    if #Prune(noteLog, now, NOTE_CAP_SPAN) >= NOTE_CAP and now - lastSent < ASKER_GAP then
        answer = nil
        stats.quietAnswers = stats.quietAnswers + 1
        return
    end
    -- The channel heard this note less than a minute ago, or this copy sent one: later.
    local due = math.max((heardAt[best.v] or -math.huge) + CHANNEL_GAP, lastSent + NOTE_MIN_GAP)
    if now < due then
        answer.at = due + Version.Wait()
        return
    end
    local askers = answer.askers
    answer = nil
    if Send("N~" .. best.v .. "~" .. best.d .. "~" .. best.s) then
        stats.nOut = stats.nOut + 1
        lastSent = now
        noteLog[#noteLog + 1] = now
        local e = Here(true)
        e.s = time()
        SaveList(e, noteLog, "w")
        for asker in pairs(askers or {}) do RememberAnswered(asker, now) end
        Version.Heard(best.v, now)
    end
end
function Version.AnsweredCount() return answeredN end

---------------------------------------------------------------------------
-- The notice
---------------------------------------------------------------------------
local function NextTry()
    if not (nextJoin and retries > 0 and not joinUntil) then return "" end
    return ", next try in " .. math.max(1, math.ceil((nextJoin - GetTime()) / 60)) .. " min"
end

-- What the check knows: "checked" (joined, and this account asked within the
-- hour), else "off" / "nokey" / "nochannel" / "waiting", with the reason in words.
function Version.State()
    if not On() then return "off", "the version check is off (settings: General)" end
    if not ns.RELEASE_KEY then return "nokey", "this copy cannot check versions (no release key)" end
    -- A note heard and not checked yet may be a newer version: never shown as fine meanwhile.
    if checking or pendingN > 0 or noteLive > 0 or spill[1] then
        return "waiting", "a note heard on the channel is waiting for its signature check"
    end
    if lostAt then return "waiting", "a note could not be checked yet (too many at once); waiting for the next answer" end
    if hiddenAt then return "waiting", "a message could not be read (hidden by the game); waiting for the next answer" end
    if flagAt then return "waiting", "a newer version may have been heard before the /reload; checking" end
    if not (channel and joinedAt) then
        if retries > 0 then return "nochannel", tostring(stats.joinError or "no channel") .. NextTry() end
        if joinUntil then return "waiting", "joining its channel" end
        return "waiting", "it joins its channel about " .. JOIN_DELAY .. " s after login"
    end
    if GetTime() - askC < ASK_GAP and askCWall and time() - askCWall < ASK_GAP then
        return "checked", "no newer version heard from anyone online"
    end
    if stats.askBlockedAt and (not askedAt or stats.askBlockedAt > askedAt) then
        return "waiting", tostring(stats.askBlockedWhy)
    end
    if askedAt then return "waiting", "asked other copies, listening for their answers" end
    if stats.lastSend and stats.lastSend ~= "true" and stats.lastSend ~= "0" then
        return "waiting", "the game refused the last ask (" .. tostring(stats.lastSend) .. "); it tries again in a minute"
    end
    if askA > -math.huge and GetTime() - askA < ASK_GAP and not AskDue(GetTime()) and not rejoinAsk then
        return "waiting", "asked under an hour ago; the next ask in "
            .. math.max(1, math.ceil((askA + ASK_GAP - GetTime()) / 60)) .. " min"
    end
    return "waiting", "it asks other copies a few seconds after joining"
end

local function Steps(lines)
    local out = {}
    for i, line in ipairs(lines) do out[i] = i .. ".  " .. line end
    return table.concat(out, "\n")
end

local function Pages()
    local name, archive = ns.NAME, ns.ARCHIVE_ADDON
    local W = Style.HEX.white
    local curse = {
        { heading = "Update with the CurseForge app", text = Steps({
            "Quit the game: new addon files are read only when the game starts.",
            "Open the CurseForge app and pick World of Warcraft.",
            "Choose the game version you play " .. name .. " in. WoW Forever has no entry of its own: its uploads are listed as Classic Era.",
            "Under My Add-ons, find " .. name .. " and click " .. W .. "Update|r (or " .. W .. "Update All|r).",
            "Start the game. Your settings and logs are kept: they live in the WTF folder, not in the addon.",
        }) },
    }
    local manual = {
        { heading = "Download it", text = "Get the newest " .. name .. " zip from its download page (link below).",
            copy = { label = "Copy link", text = ns.PROJECT_URL, what = "download page" } },
        { heading = "Replace the old files", text = Steps({
            "Quit the game.",
            "Open your game folder, then the folder of the client you play (for example " .. W .. "_classic_era_|r), then "
                .. W .. "Interface\\AddOns|r.",
            "Delete the folders " .. W .. name .. "|r and " .. W .. archive .. "|r there. Your settings and logs stay: they live in the WTF folder.",
            "Copy both folders from the zip into " .. W .. "AddOns|r. Check that you get " .. W .. "AddOns\\" .. name .. "\\" .. name
                .. ".toc|r, not a folder inside a folder.",
            "Start the game. If the AddOns list says Out of date, tick Load out of date AddOns.",
        }) },
    }
    return {
        { key = "curse", label = "CurseForge app", blocks = curse },
        { key = "manual", label = "Without CurseForge", blocks = manual },
    }
end

local function Spec()
    local mine, news = Version.Mine() or tostring(ns.VERSION), Version.Newer()
    local close = { label = "Close", width = 100, onClick = function() notice:Hide() end }
    if news then
        return { tone = "gold", headline = ns.NAME .. " " .. news.v .. " is out (" .. news.d .. "). You have " .. mine .. ".",
            sub = "This window opens once each time the game loads, until you update. It takes a minute:",
            pages = Pages(), buttons = { { label = "Remind me later", width = 170, onClick = function() notice:Hide() end,
                tooltip = "Closes it; it opens again the next time the game loads (a login or /reload), until you update." } } }
    end
    local state, why = Version.State()
    local headline = "You have " .. ns.NAME .. " " .. mine .. "."
    if state == "checked" then
        return { tone = "good", headline = headline, pages = Pages(), buttons = { close },
            sub = "No newer version heard from anyone online. Other " .. ns.NAME .. " players' copies tell yours when one is out. To update by hand:" }
    end
    -- Not checked: never shown as fine.
    return { tone = "unknown", headline = headline, pages = Pages(), buttons = { close },
        sub = "Not checked yet: " .. why .. ". To update by hand:" }
end

function Version.Show()
    notice = notice or Style.Notice(ns.FRAME .. "UpdateNotice", "Update", { width = 500, tone = "gold", icon = ICON })
    local spec = Spec()
    notice.tone = spec.tone
    notice:Set(spec)
    notice:Show()
    return notice
end

-- For /talod version status and the probe: what the check sees, in words.
function Version.StatusLines()
    local function Y(b) return b and "yes" or "no" end
    local own = ns.RELEASE_NOTE
    local askedHere = askA > -math.huge and math.max(0, GetTime() - askA) or nil
    local state, why = Version.State()
    return {
        "version check: " .. (On() and "on" or "off") .. ", this copy " .. tostring(ns.VERSION),
        "  release key: " .. Y(ns.RELEASE_KEY ~= nil) .. ", own note: " .. (own and (tostring(own.v) .. " " .. (Version.Valid(own) and "valid" or "INVALID")) or "none"),
        "  newest known: " .. (best and (best.v .. " (" .. best.d .. ")") or "none") .. ", newer than this copy: "
            .. (Version.Newer() and "yes" or (state == "checked" and "none heard from anyone online" or "unknown")),
        "  channel: " .. (channel and ChannelId() and (channel .. " joined as " .. ChannelId())
            or ("not joined" .. (stats.joinError and (" - " .. stats.joinError) or "") .. NextTry())),
        "  last ask on this realm and faction: " .. (askedHere and (math.floor(askedHere / 60) .. " min ago") or "never"),
        string.format("  this session: asked %d (%d extra, %d early), heard %d asks, sent %d notes, heard %d notes (%d valid, %d invalid), "
            .. "%d answers left to others, %d asks from players answered lately, %d dropped (flood), %d hidden (secret), "
            .. "%d notes of failed senders dropped (queue full), channel lost %d times", stats.qOut, stats.extraAsks,
            stats.earlyAsks, stats.qIn, stats.nOut, stats.nIn, stats.valid, stats.invalid, stats.quietAnswers,
            stats.askerQuiet, stats.dropped, stats.hidden, stats.evicted, stats.lost),
        "  last send result: " .. tostring(stats.lastSend or "none"),
        string.format("  signature checks: %d frames in all, at most %.2f ms in one frame", stats.checkFrames, stats.checkMaxMs),
        "  asks held back by the cap: " .. stats.askBlocked .. (stats.askBlockedWhy and (" (last: " .. stats.askBlockedWhy .. ")") or ""),
        "  result: " .. state .. " - " .. why,
    }
end

local function InCombat()
    return (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and S.Call(UnitAffectingCombat, "player") == true)
end

---------------------------------------------------------------------------
-- Module
---------------------------------------------------------------------------
local function Tick()
    local now = GetTime()
    if pendingShow and On() and not InCombat() then
        pendingShow, shownThisSession = false, true
        if not (notice and notice:IsShown()) then Version.Show() end
    end
    if not On() then
        if channel or joinUntil then Leave() end
        return
    end
    if not loginAt then return end
    if joinedAt and now >= lostCheckAt then
        lostCheckAt = now + LOST_CHECK
        if ChannelId() then
            lostMisses = 0
        else
            lostMisses = lostMisses + 1
            if lostMisses >= 2 then lostMisses = 0; Lost(now) end
        end
    end
    -- Joining and asking wait for the end of combat (PLAYER_REGEN_ENABLED runs this at once).
    local combat = InCombat()
    if not joinedAt then
        if joinUntil then
            Joined(now)
        elseif nextJoin and now >= nextJoin and not combat then
            Join(now)
        end
        if not joinedAt then return end
    end
    if not combat then
        if not asked and now - joinedAt >= ASK_DELAY then Ask(now) end
        if extra and now >= extra.at and AskBlocked(now) then
            extra.at = now + 5   -- held by the hard cap: it stays planned, not spent
        elseif extra and now >= extra.at then
            local v = extra.v
            extra = nil
            if not extraFor[v] then extraFor[v], extraForN = true, extraForN + 1 end
            lastExtra = now
            if SendAsk(now, true) then stats.extraAsks = stats.extraAsks + 1 end
        end
        if earlyAt and now >= earlyAt then
            local markAt = math.max(lostAt or -math.huge, hiddenAt or -math.huge)
            local from = math.max(lostAt and lostFrom or -math.huge, hiddenAt and hiddenFrom or -math.huge)
            if markAt == -math.huge or (ownAskAt and ownAskAt > markAt and ownAskAt >= from) then
                earlyAt = nil   -- no mark, or an own ask that can end it already went
            elseif AskBlocked(now) then
                earlyAt = now + 5   -- held by the hard cap: it stays planned, not spent
            elseif SendAsk(now) then
                earlyAt = nil
                stats.earlyAsks = stats.earlyAsks + 1
            else
                earlyAt = now + 60   -- the game refused the send: a minute later
            end
        end
    end
    -- This session's ask stayed on the channel long enough for its answers: the realm counts as checked.
    -- Same clock and same threshold as the reset below, so the reset can never come first.
    if askedAt and now - askedAt >= COVERED and askC < askedAt and not lostAt then
        askC, askCWall = askedAt, time() - (now - askedAt)
        SaveTime("c", askedAt)
    end
    -- The lost and hidden marks end only when one of this copy's own asks (hourly,
    -- rejoin or early; never an extra ask, which someone else's ask can trigger),
    -- sent after the mark and not before its `from`, has been listened out with
    -- nothing waiting. A message dropped meanwhile moves the mark past that ask, so
    -- under a flood the status stays unknown. Each mark ends on its own.
    if (lostAt or hiddenAt) and ownAskAt and now - ownAskAt >= COVERED and not checking
        and pendingN == 0 and noteLive == 0 and not spill[1] then
        if lostAt and ownAskAt > lostAt and ownAskAt >= lostFrom then lostAt, lostFrom = nil, nil end
        if hiddenAt and ownAskAt > hiddenAt and ownAskAt >= hiddenFrom then hiddenAt, hiddenFrom = nil, nil end
        if not (lostAt or hiddenAt) then earlyAt = nil end
    end
    -- Hourly: a session longer than an hour asks again.
    if asked and AskDue(now) then asked = false end
    if flagAt and now - flagAt >= FLAG_SPAN then ClearFlag() end
    if answer and now >= answer.at then Answer(now) end
    CheckQueued(now)
end

ns.RegisterModule("Version", {
    defaults = { versionCheck = true, versionNews = {}, versionAskedAt = 0, versionChannels = {} },
    init = function()
        if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX) end
        if ChatFrame_AddMessageEventFilter then
            for _, event in ipairs(FILTERED) do ChatFrame_AddMessageEventFilter(event, Filter) end
        end
        -- What this copy shipped with, then what it heard before (checked again: the save file is plain text).
        if Version.Valid(ns.RELEASE_NOTE) then Learn(ns.RELEASE_NOTE, true) end
        local news = db().versionNews
        -- Kept after updating too: still worth passing on to copies that are behind.
        if type(news) == "table" and news.v then
            if Version.Valid(news) then Learn(news, true) else db().versionNews = {} end
        end
        -- Realms not seen for a day are dropped: only pacing lives here. A time in the
        -- future (an edited save, a clock moved back) never stands: a covered ask is
        -- dropped (it would show the check as done), the others are set to now.
        local all = db().versionChannels
        if type(all) == "table" then
            local t = time()
            for key, e in pairs(all) do
                if type(e) == "table" then
                    if (tonumber(e.c) or 0) > t then e.c = nil end
                    for _, field in ipairs({ "a", "h", "s" }) do
                        if (tonumber(e[field]) or 0) > t then e[field] = t end
                    end
                end
                local last = type(e) == "table" and math.max(tonumber(e.a) or 0, tonumber(e.c) or 0, tonumber(e.h) or 0,
                    tonumber(e.s) or 0, tonumber(e.ag) or 0, tonumber(e.np) or 0) or 0
                if type(e) == "table" and type(e.q) == "table" then
                    for _, at in ipairs(e.q) do last = math.max(last, tonumber(at) or 0) end
                end
                if type(key) ~= "string" or time() - last > KEEP_SAVED then all[key] = nil end
            end
        else
            db().versionChannels = {}
        end
    end,
    tick = Tick,
    events = { "PLAYER_ENTERING_WORLD", "CHAT_MSG_ADDON", "PLAYER_REGEN_ENABLED", "PLAYER_LOGOUT" },
    onEvent = function(event, ...)
        if event == "CHAT_MSG_ADDON" then
            Version.OnMessage(...)
        elseif event == "PLAYER_REGEN_ENABLED" then
            if loginAt then Tick() end
        elseif event == "PLAYER_LOGOUT" then
            -- Only the fact that a note was waiting is saved: nothing a sender wrote.
            if checking or pendingN > 0 or noteLive > 0 or spill[1] or lostAt then
                SaveTime("np", GetTime())
            elseif not flagAt then
                local e = Here()
                if e then e.np, e.npg = nil, nil end
            end
            -- The soft hidden mark: only when it was set, as a time.
            if hiddenAt then
                SaveTime("nh", hiddenAt)
            else
                local e = Here()
                if e then e.nh, e.nhg = nil, nil end
            end
        elseif event == "PLAYER_ENTERING_WORLD" then
            if not loginAt then
                loginAt = GetTime()
                nextJoin = loginAt + JOIN_DELAY
                -- The limits kept from before a /reload, never later than now (an edited save).
                -- A saved moment: its GetTime() value when this machine's clock kept counting
                -- (a /reload), else its time() value; one in the future is "now" for the
                -- limits (strict) and unknown for a check; older than the span: gone.
                -- Each saved moment has two ages: by GetTime() (it keeps counting through a
                -- /reload, but starts over when the computer restarts) and by the wall clock
                -- (it survives a restart, but can be set back or forward). A time that says
                -- "checked" or "asked by me" is trusted only when both agree; otherwise it
                -- is unknown (not green, an ask is due). For the limits (the ask logs, the
                -- flag) the more recent of the two counts, and a wall time in the future
                -- counts as now.
                local e, t = Here(), time()
                local function Ages(g, w)
                    g, w = tonumber(g), tonumber(w)
                    local ageG = g and g <= loginAt and (loginAt - g) or nil
                    local ageW = w and math.max(0, t - w) or nil
                    return ageG, ageW
                end
                local function Agreed(g, w)
                    local ageG, ageW = Ages(g, w)
                    if ageG and ageW and math.abs(ageG - ageW) <= CLOCKS_AGREE and tonumber(w) <= t then
                        return loginAt - ageG
                    end
                end
                local function Recent(g, w)   -- the smaller age, for the limits
                    local ageG, ageW = Ages(g, w)
                    if tonumber(w) and tonumber(w) > t then ageW = nil end   -- in the future: unknown, not "now"
                    local age = (ageG and ageW) and math.min(ageG, ageW) or ageG or ageW
                    return age and (loginAt - age) or nil
                end
                local function RestoreList(entry, into, cap, field)
                    field = field or "q"
                    if type(entry[field]) ~= "table" then return end
                    local qg = type(entry[field .. "g"]) == "table" and entry[field .. "g"] or {}
                    for i, w in ipairs(entry[field]) do
                        local at = Recent(qg[i], w)
                        if at and loginAt - at < ASK_CAP_SPAN then into[#into + 1] = at end
                    end
                    table.sort(into)
                    while #into > cap do table.remove(into, 1) end
                end
                local acct = AccountEntry()
                accountAsk = Recent(acct.agg, acct.ag) or -math.huge
                local old = tonumber(db().versionAskedAt)
                if accountAsk == -math.huge and old and old > 0 then accountAsk = Recent(nil, old) or -math.huge end
                RestoreList(acct, accountLog, ACCOUNT_CAP)
                if e then
                    local a = Agreed(e.ag, e.a)
                    askA = a or -math.huge
                    askMine = a ~= nil and e.ab ~= nil and e.ab == MyId()
                    RestoreList(e, askLog, ASK_CAP)
                    local c = Agreed(e.cg, e.c)
                    if c and loginAt - c < ASK_GAP then askC, askCWall = c, tonumber(e.c) end
                    -- The flag: it expires an hour after it was set by either clock; a wall time
                    -- in the future is clamped to now in the save, so it expires too.
                    if e.np ~= nil and not tonumber(e.np) then e.np = nil end   -- an edited save: unknown
                    if tonumber(e.np) and tonumber(e.np) > t then e.np = t end
                    local ageG, ageW = Ages(e.npg, e.np)
                    local age = math.max(ageG or 0, ageW or 0)
                    if (ageG or ageW) and age < FLAG_SPAN then
                        flagAt = loginAt - age
                        -- Ask again for it only when no ask went out in the last hour by either clock.
                        local aG, aW = Ages(e.ag, e.a)
                        local lastAsk = (aG and aW) and math.min(aG, aW) or aG or aW
                        if not lastAsk or lastAsk >= ASK_GAP then rejoinAsk = true end
                    else
                        e.np, e.npg = nil, nil
                    end
                    if e.nh ~= nil and not tonumber(e.nh) then e.nh = nil end
                    if tonumber(e.nh) and tonumber(e.nh) > t then e.nh = t end
                    local hG, hW = Ages(e.nhg, e.nh)
                    local hAge = math.max(hG or 0, hW or 0)
                    if (hG or hW) and hAge < FLAG_SPAN then
                        hiddenAt = loginAt - hAge   -- unknown until an own ask after it is listened out
                        hiddenFrom = MarkFrom(hiddenAt)
                        PlanEarly(hiddenAt, hiddenFrom)
                    else
                        e.nh, e.nhg = nil, nil
                    end
                    if tonumber(e.s) then lastSent = math.min(loginAt, loginAt - (t - e.s)) end
                    RestoreList(e, noteLog, NOTE_CAP, "w")
                    if type(e.hv) == "string" and Parse(e.hv) and tonumber(e.h) then
                        heardAt[e.hv] = math.min(loginAt, loginAt - (t - e.h))
                    end
                end
            end
        end
    end,
    slash = function(command, rest)
        if command ~= "version" then return false end
        if (rest or ""):lower() == "status" then
            if ns.Probe and ns.Probe.ShowText then ns.Probe.ShowText(table.concat(Version.StatusLines(), "\n")) end
        else
            Version.Show()
        end
        return true
    end,
})
