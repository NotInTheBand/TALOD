-- Guild's roster read in steps. Each roster update used to read the whole roster in Guild's own
-- tick: a guild of 434 members was about 4,600 counts (100 Lua instructions each), some 8 ms, in
-- one frame, at every update (1000 members: about 8,300). The read now runs as a background job
-- ("guild:roster") that pauses every few members, out of combat; the tick only queues it. Its
-- result is the same as the whole read's, and an update that comes while it copies the roster
-- starts it again, so a half-read roster never marks anyone missing. Measured at 434 members (a
-- real guild's size) and 1000, for the first read and a steady one.
local scenarios, T = ...
local check, boot = T.check, T.boot

-- Each size in a scenario of its own: a second boot in one scenario leaves the first copy's
-- frames running beside it.
local MEMBERS = 434
-- Guild's own tick while a read is under way, in counts: the tick queues the job and does its
-- other few checks (measured 15-30).
local TICK_CEILING = 120
-- A whole frame while the read runs (every OnUpdate and timer, the job's slice among them): the
-- frame rule, 4 ms on this clock. Left out: the seal check's hashing after login (Store's own
-- coroutines, their own 2 ms a frame for the first frames after any login, guild or not).
local FRAME_CEILING = 2400

-- An instruction clock (100 instructions a count, 600 counts a "ms"), on the main thread and in
-- every coroutine made from here on: the jobs' slices fall the same way on any machine. The
-- second function gives the part of it in coroutines made outside Data (not background jobs).
local function InstructionClock()
    local n, other, create0 = 0, 0, coroutine.create
    local function hook() n = n + 1 end
    local function hookOther() n = n + 1 other = other + 1 end
    debug.sethook(hook, "", 100)
    coroutine.create = function(f)
        local co = create0(f)
        local at = debug.getinfo(2, "S")
        local job = at and tostring(at.source):match("[/\\]Data%.lua$") ~= nil
        debug.sethook(co, job and hook or hookOther, "", 100)
        return co
    end
    debugprofilestop = function() return n / 600 end
    return function() return n end, function() return other end
end

local function Roster(n, shift)
    shift = shift or 0
    local r = {}
    for i = 1, n do
        r[i] = { name = "Member" .. i, rank = 1 + (i + shift) % 4, level = 10 + (i + shift) % 50, classFile = "WARRIOR",
            zone = "Elwynn Forest", note = "note " .. i, online = (i + shift) % 3 == 0, offline = { 0, 1, i % 28, 3 } }
    end
    return r
end

-- Guild's own tick, the most a call took (counts).
local function WatchTick(ns, count)
    local mod
    for _, m in ipairs(ns.modules or {}) do if m.name == "Guild" then mod = m end end
    check(mod ~= nil and type(mod.tick) == "function", "Guild has a tick")
    local fn, w = mod.tick, { worst = 0, calls = 0, frame = 0 }
    mod.tick = function(...)
        local a = count()
        fn(...)
        w.calls = w.calls + 1
        w.worst = math.max(w.worst, count() - a)
    end
    return w
end

local function Copy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = Copy(x) end
    return t
end

local function Same(a, b, path)
    if type(a) ~= type(b) then return false, path end
    if type(a) ~= "table" then return a == b, path end
    for k, v in pairs(a) do
        local ok, at = Same(v, b[k], path .. "." .. tostring(k))
        if not ok then return false, at end
    end
    for k in pairs(b) do if a[k] == nil then return false, path .. "." .. tostring(k) end end
    return true
end

-- The parts of the guild record a roster read writes.
local function ReadState(g)
    return { members = Copy(g.members), log = Copy(g.log), ranks = Copy(g.ranks), count = g.count, numRanks = g.numRanks,
        baseline = g.baseline, lastRead = g.lastRead }
end

-- Frames until the read is over: the job gone and done(g) true (default: the roster's count
-- read). With w and count, the most a whole frame took meanwhile goes in w.frame. (Guild's tick
-- runs every 0.25 s: the job is queued a few frames after the update.)
local function TickUntilRead(ns, n, w, count, done)
    local G, D = ns.Guild, ns.Data
    for i = 1, 3000 do
        local a, o = count and count(), w and w.other and w.other()
        MOCK.Tick(0.05)
        if w and a then w.frame = math.max(w.frame, count() - a - (o and w.other() - o or 0)) end
        local g = G.Data()
        if not D.Pending("guild:roster") and g and g.count == n and (not done or done(g)) then return i end
    end
end

local function Setup(members)
    local count, other = InstructionClock()
    MOCK.SetGuild({})
    local ns = boot(11509)
    -- The roster arrives after the load, as in the game (none at ADDON_LOADED).
    MOCK.guild.roster = Roster(members)
    local w = WatchTick(ns, count)
    w.other = other
    return ns, w, count
end

-- After entering the world, then after a roster update (every read, not only the first): the
-- read runs in steps over several frames and the roster is read whole. Returns the most Guild's
-- tick and a frame took in each.
local function LoginRead(members)
    local ns, w, count = Setup(members)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    local frames = TickUntilRead(ns, members, w, count)
    check(frames ~= nil, members .. " members: the roster was read after entering the world")
    local g = ns.Guild.Data()
    local n = 0
    for _ in pairs(g.members) do n = n + 1 end
    check(n == members, "every member read: " .. n)
    check(frames >= 3, members .. " members: the first read spanned frames (" .. tostring(frames) .. ")")
    local first = { tick = w.worst, frame = w.frame }
    -- A steady read, after an update that changed who is online.
    for _ = 1, 50 do MOCK.Tick(0.05) end
    w.worst, w.frame = 0, 0
    for i, m in ipairs(MOCK.guild.roster) do m.online = (i % 2 == 0) end
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    local frames2 = TickUntilRead(ns, members, w, count, function(x)
        local m2, m3 = x.members["Member2-Mockrealm"], x.members["Member3-Mockrealm"]
        return m2.online == true and m3.online == false
    end)
    check(frames2 ~= nil, members .. " members: the steady read ended")
    check(g.members["Member2-Mockrealm"].online == true and g.members["Member3-Mockrealm"].online == false,
        members .. " members: the steady read read the update")
    local steady = { tick = w.worst, frame = w.frame }
    print(string.format("guild roster steps, %d members: first read %d frames (Guild's tick at most %d counts, a frame %d); "
        .. "steady read %d frames (tick %d, frame %d)", members, frames, first.tick, first.frame, frames2 or -1, steady.tick, steady.frame))
    return first, steady
end

local function WithinRule(members)
    local first, steady = LoginRead(members)
    for what, f in pairs({ first = first, steady = steady }) do
        check(f.tick <= TICK_CEILING, string.format("%d members, %s read: Guild's tick %d counts (ceiling %d)",
            members, what, f.tick, TICK_CEILING))
        check(f.frame <= FRAME_CEILING, string.format("%d members, %s read: a frame %d counts (ceiling %d)",
            members, what, f.frame, FRAME_CEILING))
    end
end
scenarios.guild_roster_steps_frames_434 = function() WithinRule(434) end
scenarios.guild_roster_steps_frames_1000 = function() WithinRule(1000) end

-- The read put back whole in Guild's tick (as before: every member copied and applied in the one
-- tick after a roster update): both ceilings above catch it. Needs the mock's source edits.
local function WholeInTick(text)
    text = text:gsub("\r\n", "\n")
    local a, b = text:find([[
        local whole = (Calls.rosterRestarts or 0) >= Calls.ROSTER_RESTARTS
        -- Not in a guild: nothing to read, and no job queued beside the login's own.
        if Guild.Key() then ns.Data.Background("guild:roster", function()]], 1, true)
    check(a ~= nil, "mutation anchor found (the job's start)")
    text = text:sub(1, a - 1) .. [[
        local whole = true
        if Guild.Key() then local run = function()]] .. text:sub(b + 1)
    a, b = text:find([[
                if ok and changed then ns.Data.Changed("guild") end
            end
        end, nil, { early = true, budget = Calls.ROSTER_MS }) end]], 1, true)
    check(a ~= nil, "mutation anchor found (the job's end)")
    return text:sub(1, a - 1) .. [[
                if ok and changed then ns.Data.Changed("guild") end
            end
        end
        run() end]] .. text:sub(b + 1)
end
scenarios.guild_roster_steps_mutant_whole = function()
    MOCK.sourceEdits = { ["Guild.lua"] = WholeInTick }
    local first, steady = LoginRead(MEMBERS)
    MOCK.sourceEdits = nil
    print(string.format("guild roster steps mutant: first read tick %d, frame %d; steady tick %d, frame %d",
        first.tick, first.frame, steady.tick, steady.frame))
    check(first.tick > TICK_CEILING and first.frame > FRAME_CEILING, "the whole first read in the tick is caught")
    check(steady.tick > TICK_CEILING and steady.frame > FRAME_CEILING, "the whole steady read in the tick is caught")
end

-- The stepped read's result equals the whole read's, from the same record and roster: joins, a
-- member gone, rank changes (logged), levels, zones, notes, online and last online.
local function SameResult(members)
    local ns, w = Setup(members)
    local G = ns.Guild
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    check(TickUntilRead(ns, members) ~= nil, "first read")
    -- A changed roster: ranks and levels moved, one gone, two new.
    local r = Roster(members, 1)
    table.remove(r, 7)
    r[#r + 1] = { name = "Newcomer1", rank = 4, level = 5, classFile = "MAGE", online = true }
    r[#r + 1] = { name = "Newcomer2", rank = 4, level = 6, classFile = "PRIEST", offline = { 0, 0, 2, 1 } }
    MOCK.guild.roster = r
    local g = G.Data()
    local before = ReadState(g)
    -- The whole read (a direct call), on a copy of the record.
    local copy = Copy(g)
    local data = G.Data
    G.Data = function() return copy end
    local ok, changed = G.ReadRoster()
    G.Data = data
    check(ok and changed, "the whole read on the copy")
    local want = ReadState(copy)
    check(Same(ReadState(g), before, "g"), "the record untouched by the copy's read")
    -- The stepped read, in the background after the update.
    w.worst = 0
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    check(TickUntilRead(ns, #r, nil, nil, function(x) return x.members["Newcomer2-Mockrealm"] ~= nil end) ~= nil,
        "the stepped read ended")
    local same, at = Same(ReadState(g), want, "g")
    check(same, members .. " members: the stepped read's result is the whole read's (first difference at " .. tostring(at) .. ")")
    check(g.members["Member7-Mockrealm"].missing ~= nil, "a member gone is noted")
    check(#g.log > #before.log, "rank changes and joins logged")
    check(w.worst <= TICK_CEILING, string.format("Guild's tick %d counts (ceiling %d)", w.worst, TICK_CEILING))
end
scenarios.guild_roster_steps_same_result_434 = function() SameResult(434) end
scenarios.guild_roster_steps_same_result_1000 = function() SameResult(1000) end

-- In combat no read runs (background jobs wait for it to end); after it, the roster is read.
scenarios.guild_roster_steps_combat = function()
    local ns = Setup(MEMBERS)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    check(TickUntilRead(ns, MEMBERS) ~= nil, "first read")
    local g = ns.Guild.Data()
    MOCK.lockdown, MOCK.units.player.combat = true, true
    MOCK.guild.roster[1].level = 59
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    for _ = 1, 200 do MOCK.Tick(0.05) end
    check(g.members["Member1-Mockrealm"].level ~= 59, "no read in combat")
    MOCK.lockdown, MOCK.units.player.combat = false, false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    for _ = 1, 400 do
        MOCK.Tick(0.05)
        if g.members["Member1-Mockrealm"].level == 59 and not ns.Data.Pending("guild:roster") then break end
    end
    check(g.members["Member1-Mockrealm"].level == 59, "read after combat")
end

-- A read cut part way: an update while it copies the roster (sorted again, members gone) ends it,
-- and it starts again. Nobody is marked missing or logged as gone from the half read; the read
-- after the update shows the roster as it is then (never a mix of the two).
scenarios.guild_roster_steps_half_read = function()
    local ns = Setup(MEMBERS)
    local G, D = ns.Guild, ns.Data
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    check(TickUntilRead(ns, MEMBERS) ~= nil, "first read")
    local g = G.Data()
    local logs = #g.log
    MOCK.guild.roster = Roster(MEMBERS, 2)
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    local started
    for _ = 1, 200 do
        MOCK.Tick(0.05)
        if D.JobState("guild:roster") == "running" then started = true break end
    end
    check(started, "the read started and paused part way")
    -- The roster sorted again, its last 30 gone, one member changed, with its update.
    local r = Roster(MEMBERS - 30, 3)
    local rev = {}
    for i = #r, 1, -1 do rev[#rev + 1] = r[i] end
    rev[1].level = 1
    MOCK.guild.roster = rev
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    -- The half read never applied: nobody missing yet.
    for _ = 1, 3 do MOCK.Tick(0.05) end
    for i = 1, MEMBERS do
        if g.members["Member" .. i .. "-Mockrealm"].missing then check(false, "a half read marked Member" .. i .. " missing") break end
    end
    for _ = 1, 3000 do
        MOCK.Tick(0.05)
        if not D.Pending("guild:roster") and g.count == #rev then break end
    end
    check(g.count == #rev and g.members[rev[1].name .. "-Mockrealm"].level == 1, "the read after the update shows it")
    for _, m in ipairs(rev) do
        local x = g.members[m.name .. "-Mockrealm"]
        if not (x and x.rank == m.rank and x.level == m.level and not x.missing) then
            check(false, "member " .. m.name .. " as on the roster after the update")
            break
        end
    end
    local gone = 0
    for i = MEMBERS - 29, MEMBERS do if g.members["Member" .. i .. "-Mockrealm"].missing then gone = gone + 1 end end
    check(gone == 30, "the 30 gone are noted missing after the full read: " .. gone)
    for i = logs + 1, #g.log do
        check(g.log[i].k ~= "leave" and g.log[i].k ~= "kick", "no one logged as gone on a single read")
    end
end

-- A source edit for a mutant: the first `old` in Guild.lua replaced by `new` (the anchor must be there).
local function Edit(old, new)
    return function(text)
        text = text:gsub("\r\n", "\n")
        local a, b = text:find(old, 1, true)
        check(a ~= nil, "mutation anchor found: " .. old:match("^%s*(.-)%s*$"):sub(1, 60))
        if not a then return text end
        return text:sub(1, a - 1) .. new .. text:sub(b + 1)
    end
end

-- A read writes the record only once it is complete: in no frame of a stepped read is the record
-- half written (here every level changed: none or all of them are new). The writes are made in
-- one go at the end; the comparison before them runs in steps and writes nothing.
local function CommitWhole()
    local ns = Setup(MEMBERS)
    local D = ns.Data
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    check(TickUntilRead(ns, MEMBERS) ~= nil, "first read")
    local g = ns.Guild.Data()
    for _ = 1, 50 do MOCK.Tick(0.05) end
    for _, m in ipairs(MOCK.guild.roster) do m.level = 60 end
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    local pending, mixed, done = 0, nil, false
    for _ = 1, 3000 do
        MOCK.Tick(0.05)
        local new = 0
        for i = 1, MEMBERS do
            if g.members["Member" .. i .. "-Mockrealm"].level == 60 then new = new + 1 end
        end
        if new > 0 and new < MEMBERS then mixed = mixed or new end
        if D.Pending("guild:roster") then pending = pending + 1 end
        if new == MEMBERS and not D.Pending("guild:roster") then done = true break end
    end
    return pending, mixed, done
end
scenarios.guild_roster_steps_commit_whole = function()
    local pending, mixed, done = CommitWhole()
    check(done, "the read ended with every level new")
    check(pending >= 3, "the read spanned frames: " .. pending)
    check(mixed == nil, "no frame saw the record half written (" .. tostring(mixed) .. " of " .. MEMBERS .. " new)")
end
-- The writes stepped again (a pause inside the commit): caught.
scenarios.guild_roster_steps_commit_whole_mutant = function()
    MOCK.sourceEdits = { ["Guild.lua"] = Edit([[
        local i = write[k]
]], [[
        local i = write[k]
        if k % STEP == 0 then Step() end
]]) }
    local _, mixed, done = CommitWhole()
    MOCK.sourceEdits = nil
    check(done, "the mutant's read ended")
    check(mixed ~= nil, "a half-written record is caught: " .. tostring(mixed))
end

-- Last online is asked only of a member who went offline (or is new, or has none): a steady read
-- with nobody's online state changed asks it of nobody. A member gone offline is asked, and the
-- time is kept.
local function LastOnlineCalls()
    local ns = Setup(MEMBERS)
    local calls, get = 0, GetGuildRosterLastOnline
    GetGuildRosterLastOnline = function(...)
        calls = calls + 1
        return get(...)
    end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    check(TickUntilRead(ns, MEMBERS) ~= nil, "first read")
    local offline = 0
    for _, m in ipairs(MOCK.guild.roster) do if not m.online then offline = offline + 1 end end
    local out = { first = calls, offline = offline }
    local g = ns.Guild.Data()
    -- A steady read: levels changed, online state not.
    for _ = 1, 50 do MOCK.Tick(0.05) end
    calls = 0
    for _, m in ipairs(MOCK.guild.roster) do m.level = 60 end
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    TickUntilRead(ns, MEMBERS, nil, nil, function(x) return x.members["Member1-Mockrealm"].level == 60 end)
    out.steady = calls
    -- Member3 (online) goes offline, two hours ago.
    for _ = 1, 50 do MOCK.Tick(0.05) end
    calls = 0
    local m3 = MOCK.guild.roster[3]
    m3.online, m3.offline = nil, { 0, 0, 0, 2 }
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    TickUntilRead(ns, MEMBERS, nil, nil, function(x) return x.members["Member3-Mockrealm"].online == false end)
    out.wentOff = calls
    local last = g.members["Member3-Mockrealm"].lastOnline
    out.hoursAgo = last and (time() - last) / 3600
    GetGuildRosterLastOnline = get
    return out
end
scenarios.guild_roster_steps_last_online = function()
    local o = LastOnlineCalls()
    print(string.format("guild roster steps, last online asked: first read %d (offline %d), steady %d, one gone offline %d",
        o.first, o.offline, o.steady, o.wentOff))
    check(o.first == o.offline, "the first read asks every offline member: " .. o.first .. " of " .. o.offline)
    check(o.steady == 0, "a steady read asks nobody: " .. o.steady)
    check(o.wentOff == 1, "a member gone offline is asked: " .. o.wentOff)
    check(o.hoursAgo and math.abs(o.hoursAgo - 2) < 0.1, "their last online kept: " .. tostring(o.hoursAgo) .. " h ago")
end
-- Asked of every offline member at every read again: caught.
scenarios.guild_roster_steps_last_online_mutant = function()
    MOCK.sourceEdits = { ["Guild.lua"] = Edit(
        [[if not m or m.online ~= false or m.missing or not m.lastOnline or not Guild.rosterAsked[full] then]],
        [[if true then]]) }
    local o = LastOnlineCalls()
    MOCK.sourceEdits = nil
    check(o.steady > 0, "a steady read asking every offline member is caught: " .. o.steady)
end

-- A new session asks every offline member once: the saved time may be from before a member played
-- while you were away (offline at both reads). Member2 was saved as offline 31 days; in the next
-- session the roster says 1 hour: the first read there must take the 1 hour.
local function NewSessionLastOnline()
    local ns = Setup(MEMBERS)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    check(TickUntilRead(ns, MEMBERS) ~= nil, "first read")
    for _ = 1, 50 do MOCK.Tick(0.05) end
    local m2 = ns.Guild.Data().members["Member2-Mockrealm"]
    check(m2 ~= nil and m2.online == false, "Member2 read as offline")
    m2.lastOnline = time() - 31 * 86400
    MOCK.guild.roster[2].offline = { 0, 0, 0, 1 }
    -- The next session: the same saved data, loaded again.
    local db = Copy(TALODDB)
    local ns2 = boot(11509, { db = db })
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    check(TickUntilRead(ns2, MEMBERS) ~= nil, "first read of the next session")
    local last = ns2.Guild.Data().members["Member2-Mockrealm"].lastOnline
    -- And the Inactive filter (30 days) never lists them on the old time.
    local inactive = false
    for _, x in ipairs(ns2.Guild.Roster("inactive")) do
        if x.full == "Member2-Mockrealm" then inactive = true end
    end
    return last and (time() - last) / 3600, inactive
end
scenarios.guild_roster_steps_last_online_new_session = function()
    local hours, inactive = NewSessionLastOnline()
    print(string.format("guild roster steps, last online after a new session: %s h ago", tostring(hours)))
    check(hours and math.abs(hours - 1) < 0.1, "the next session's first read takes the roster's 1 hour: " .. tostring(hours))
    check(not inactive, "a member who played while you were away is not listed as inactive")
end
-- Asked only on change across sessions (the saved time kept forever): caught.
scenarios.guild_roster_steps_last_online_new_session_mutant = function()
    MOCK.sourceEdits = { ["Guild.lua"] = Edit([[ or not Guild.rosterAsked[full] then]], [[ then]]) }
    local hours, inactive = NewSessionLastOnline()
    MOCK.sourceEdits = nil
    check(hours and hours > 24 * 30, "a stale last online kept across sessions is caught: " .. tostring(hours))
    check(inactive, "and the stale time lists them as inactive: caught")
end

-- Your realm is asked of the game once per read, not for each member's name.
local function RealmCalls()
    local ns = Setup(MEMBERS)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    check(TickUntilRead(ns, MEMBERS) ~= nil, "first read")
    for _ = 1, 50 do MOCK.Tick(0.05) end
    -- Counted only in the read's own thread (other frame work runs between its pauses).
    local calls, inRead, readCo = 0, 0, nil
    local realm = GetRealmName
    GetRealmName = function(...)
        calls = calls + 1
        if readCo and coroutine.running() == readCo then inRead = inRead + 1 end
        return realm(...)
    end
    local G = ns.Guild
    local read = G.ReadRoster
    G.ReadRoster = function(...)
        readCo = coroutine.running()
        local ok, changed = read(...)
        readCo = nil
        return ok, changed
    end
    for _, m in ipairs(MOCK.guild.roster) do m.level = 60 end
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    TickUntilRead(ns, MEMBERS, nil, nil, function(x) return x.members["Member1-Mockrealm"].level == 60 end)
    -- And a direct call (the whole read, on the main thread).
    local before = calls
    read(true)
    local direct = calls - before
    GetRealmName, G.ReadRoster = realm, read
    return inRead, direct
end
scenarios.guild_roster_steps_realm_once = function()
    local inRead, direct = RealmCalls()
    print(string.format("guild roster steps, %d members: the realm asked %d times in a stepped read, %d in a direct one",
        MEMBERS, inRead, direct))
    check(inRead >= 1 and inRead <= 4, "a stepped read asks the realm once or so: " .. inRead)
    check(direct >= 1 and direct <= 4, "a direct read asks the realm once or so: " .. direct)
end
-- The realm worked out again for each name: caught.
scenarios.guild_roster_steps_realm_once_mutant = function()
    MOCK.sourceEdits = { ["Guild.lua"] = Edit([[if on and memo.realm then return memo.realm end]], "") }
    local inRead, direct = RealmCalls()
    MOCK.sourceEdits = nil
    check(inRead > MEMBERS and direct > MEMBERS, "the realm asked per name is caught: " .. inRead .. ", " .. direct)
end
