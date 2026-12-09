-- Save-file handler (Store.lua): characters, tags on account-wide logs,
-- migrations, checks + quarantine, the tamper seal, and what officers do
-- with what members send (GuildSync checks, Audit's "claim" flag).
local scenarios, T = ...
local check, boot, printed, slash = T.check, T.boot, T.printed, T.slash

local DAY = 86400

scenarios.store_chars_and_tags = function()
    local ns = boot(11509)
    local St = ns.Store
    check(St.Me() == 1 and St.CharName(1) == "Tester-Mockrealm", "you are character 1")
    local info = TALODDB.chars.info[1]
    check(info.level == 20 and info.faction == "Alliance" and info.realm == "Mockrealm", "what the registry knows")
    check(St.CharId("Alt-Mockrealm", true) == 2 and St.CharId("Alt-Mockrealm") == 2, "a second character")

    -- Account-wide logs name the character that gathered them.
    T.plateAdd("nameplate1", MOCK.Enemy({ level = 24 }))
    check(TALODDB.journal[1].c == 1, "journal row")
    local rec = TALODDB.players.Shadowfang
    check(rec.pc and rec.pc[1] and rec.pc[1].s == 1 and rec.seen == 1, "player counts per character and for the account")
    slash("kos Shadowfang")
    check(rec.listBy == 1, "who put them on the list")
    TALODDB.auctionPrices = true
    local e = ns.Prices.Record(2589, 100, 5, MOCK.now, 1, "Linen Cloth")
    check(e and e.c == 1, "price look")
    MOCK.now = MOCK.now + 3600
    e = ns.Prices.Record(2589, 90, 5, MOCK.now, 1, "Linen Cloth")
    check(ns.Prices.Looks(e)[1].c == 1 and ns.Prices.History(2589)[1].c == 1, "price history keeps who looked")
    local l = ns.Prices.RecordLadder(2589, { { 90, 5 } }, false)
    check(l.c == 1, "ladder")

    -- The report: account totals and each character.
    local report
    for _, row in ipairs(St.Report()) do if row.def.key == "journal" then report = row end end
    check(report.total == 1 and report.chars[1] == 1, "journal by character")
    St.ReportText()
    slash("data")
    check(St.Def("census") and St.Def("census").scope == "account", "store definitions")
end

scenarios.store_migration = function()
    local t0 = 1700000000
    local ns = boot(11509, { db = {
        gear = { ["Alt-Mockrealm"] = { snapshots = {}, ledger = {} } },
        guildMyNames = { ["Tester-Mockrealm"] = "Tester-Mockrealm" },
        fishing = {
            casts = { t0 + 100 .. ",1429,420,650,c,100,0,0,20,6291:1,Crystal Lake",
                t0 + 9000 .. ",1429,420,650,c,100,0,0,20,6291:1,Crystal Lake" },
            threats = { { t = t0 + 200, m = 1429, k = "N" } },
            sessions = { { start = t0, last = t0 + 300, char = "Alt-Mockrealm", n = 1, c = 1 } },
        },
        audit = { chars = { ["Tester-Mockrealm"] = { own = true, snaps = {
            { t = t0, src = "self", v = { acquired = 5 }, n = 1 },
            { t = t0 + 10, src = "inspect", v = { acquired = 5 }, n = 1 } } } } },
    } })
    local St = ns.Store
    local alt = St.CharId("Alt-Mockrealm")
    check(alt ~= nil, "per-character stores register their characters")
    local f = TALODDB.fishing
    check(f.casts[1]:match(",(%d+)$") == tostring(alt), "a cast inside a session names its character: " .. f.casts[1])
    check(ns.Fishing.ParseCast(f.casts[1]).c == alt, "parsed")
    check(select(2, f.casts[2]:gsub(",", ",")) == 10, "a cast outside every session stays unknown: " .. f.casts[2])
    check(f.threats[1].c == alt, "threat")
    local snaps = TALODDB.audit.chars["Tester-Mockrealm"].snaps
    check(snaps[1].by == St.Me() and snaps[2].by == nil, "your own looks are yours; an old inspect stays unknown")
    check(TALODDB.store.v.fishing == 2 and TALODDB.store.v.journal == 2, "versions recorded")
end

scenarios.store_quarantine = function()
    local ns = boot(11509, { db = {
        journal = { { t = 1700000000, key = "Good" }, "garbage", { key = "NoTime" } },
        guildActivity = { ["Tester-Mockrealm"] = { ["2026-10-01"] = 3600, ["2026-10-02"] = 90000, ["yesterday"] = 60 } },
        prices = { ["Mockrealm-Alliance"] = { [2589] = { p = 5, t = 1700000000 }, [2592] = "cheap" } },
        guildShare = { activity = true, prof = "yes please" },
    } })
    check(#TALODDB.journal == 1 and TALODDB.journal[1].key == "Good", "bad sightings set aside, order kept")
    local days = TALODDB.guildActivity["Tester-Mockrealm"]
    check(days["2026-10-01"] == 3600 and days["2026-10-02"] == nil and days.yesterday == nil, "a day longer than a day is dropped")
    check(TALODDB.prices["Mockrealm-Alliance"][2592] == nil and TALODDB.prices["Mockrealm-Alliance"][2589], "bad price dropped")
    check(TALODDB.guildShare.prof == nil and TALODDB.guildShare.activity == true, "consent is a yes or a no")
    local q = TALODDB.store.quarantine
    check(#q == 6, "six entries kept aside, got " .. #q)
    check(q[1].path == "journal[2]" and q[1].value == "garbage", "path and value kept: " .. tostring(q[1].path))
    check(printed("6 unreadable saved entries were set aside"), "said once")
    slash("data")
    slash("data clear")
    check(#TALODDB.store.quarantine == 0, "cleared")
end

scenarios.store_seal = function()
    BNGetInfo = function() return 1, "Tester#1234" end
    local ns = boot(11509, { db = { guildActivity = { ["Tester-Mockrealm"] = { ["2026-10-01"] = 3600 } } } })
    local St = ns.Store
    check(St.SealState("activity") == "new", "never sealed: new")
    MOCK.FireEvent("PLAYER_LOGOUT")
    local seal = TALODDB.store.seals.activity
    check(seal and seal.bt == true and type(seal.h) == "string" and #seal.h == 16, "sealed at logout with the BattleTag")
    check(not tostring(TALODDB.store.seals.activity.h):find("Tester"), "the BattleTag itself is not saved")

    -- Next login, nothing changed: ok.
    St.Load()
    local state, since = St.SealState("activity")
    check(state == "ok" and since, "unchanged: " .. tostring(state))

    -- Edited by hand: edited, and it stays so across logouts.
    MOCK.FireEvent("PLAYER_LOGOUT")
    TALODDB.guildActivity["Tester-Mockrealm"]["2026-10-01"] = 36000
    St.Load()
    check(St.SealState("activity") == "edited" and TALODDB.store.edited.activity, "hand edit seen")
    MOCK.FireEvent("PLAYER_LOGOUT")
    St.Load()
    check(St.SealState("activity") == "edited", "the mark stays after a logout")
    -- Deleting the mark breaks the seal again.
    MOCK.FireEvent("PLAYER_LOGOUT")
    TALODDB.store.edited.activity = nil
    St.Load()
    check(St.SealState("activity") == "edited", "deleting the mark does not clear it")
    -- After its days the mark goes.
    TALODDB.store.edited.activity.t = MOCK.now - 70 * DAY
    MOCK.FireEvent("PLAYER_LOGOUT")
    St.Load()
    check(St.SealState("activity") == "ok" and TALODDB.store.edited.activity == nil, "mark expired: " .. tostring(St.SealState("activity")))

    -- The file on another account (another BattleTag): edited.
    MOCK.FireEvent("PLAYER_LOGOUT")
    BNGetInfo = function() return 1, "Someone#999" end
    St.Load()
    check(St.SealState("activity") == "edited", "another account's file")

    -- No BattleTag at login: waits, then says unknown (never ok).
    TALODDB.store.edited = {}
    BNGetInfo = function() return 1, "Tester#1234" end
    MOCK.FireEvent("PLAYER_LOGOUT")
    BNGetInfo = function() return 1, nil end
    St.Load()
    for _ = 1, 4 do MOCK.Tick(20) end
    check(St.SealState("activity") == "unknown", "no BattleTag: unknown, got " .. tostring(St.SealState("activity")))
    -- A seal of an older format is "new", never "edited".
    TALODDB.store.seals.prof.v = 0
    St.Load()
    check(St.SealState("prof") == "new", "older seal format: " .. tostring(St.SealState("prof")))
end

-- The recruiting seal covers the invites of the last 35 days, counted from
-- the logout that sealed them: the window's start is saved with the seal, so
-- a login days later reads the same set (the clock moving is no edit), an
-- edit inside the window is seen, and one outside it is not (officers never
-- receive those). Live and cold records alike.
scenarios.store_seal_window = function()
    BNGetInfo = function() return 1, "Tester#1234" end
    local now = MOCK.now
    local function rec(age, extra)
        local r = { status = "declined", t = now - age, invited = now - age, by = "Tester-Mockrealm", level = 20, classFile = "MAGE" }
        for k, v in pairs(extra or {}) do r[k] = v end
        return r
    end
    local recruits = {
        ["Fresh-Mockrealm"] = rec(DAY, { status = "invited", t = now - 3600, ack = true }),  -- stays live
        ["Edge-Mockrealm"] = rec(30 * DAY),      -- inside the window at logout, outside a fresh one 10 days later
        ["Ancient-Mockrealm"] = rec(60 * DAY),   -- never in the seal
        ["Timeless-Mockrealm"] = rec(10 * DAY, { invited = true }),  -- no invite time: not in the seal
    }
    local ns = boot(11509, { db = { guild = { guilds = { ["Brave Souls-Mockrealm"] = { recruits = recruits, members = {}, log = {}, events = {} } } } } })
    MOCK.SetGuild()
    local St = ns.Store
    local seal
    for _, s in ipairs(St.SEALS) do if s.name == "recruiting" then seal = s end end
    check(seal.v == 2 and seal.window and seal.keep == 35, "the windowed seal is v2 over 35 days")
    local g = ns.Guild.Data()
    check(type(g.cold["Edge-Mockrealm"]) == "string" and type(g.cold["Ancient-Mockrealm"]) == "string" and g.recruits["Fresh-Mockrealm"],
        "settled records packed, the fresh one live")
    local value = seal.get(now - 35 * DAY)["Brave Souls-Mockrealm"]
    check(value["Fresh-Mockrealm"] and value["Edge-Mockrealm"] and not value["Ancient-Mockrealm"] and not value["Timeless-Mockrealm"],
        "the window: fresh and edge in, ancient and undated out")
    check(value["Edge-Mockrealm"][1] == now - 30 * DAY and value["Edge-Mockrealm"][2] == "declined" and value["Edge-Mockrealm"][4] == "Tester-Mockrealm",
        "a cold record reads invited, status, by")
    check(St.SealState("recruiting") == "new", "never sealed: new")

    MOCK.FireEvent("PLAYER_LOGOUT")
    local saved = TALODDB.store.seals.recruiting
    check(saved and saved.v == 2 and saved.from == now - 35 * DAY, "the window's start is saved with the seal")

    -- Ten days later: Edge would be outside a fresh window; the saved one still holds it.
    MOCK.now = now + 10 * DAY
    St.Load()
    check(St.SealState("recruiting") == "ok", "login 10 days later: " .. tostring(St.SealState("recruiting")))
    MOCK.FireEvent("PLAYER_LOGOUT")
    St.Load()
    check(St.SealState("recruiting") == "ok", "sealed again at the new date: " .. tostring(St.SealState("recruiting")))

    -- An edit outside the window is not the seal's business.
    MOCK.FireEvent("PLAYER_LOGOUT")
    g = TALODDB.guild.guilds["Brave Souls-Mockrealm"]
    g.cold["Ancient-Mockrealm"] = g.cold["Ancient-Mockrealm"]:gsub("declined", "joined")
    St.Load()
    check(St.SealState("recruiting") == "ok", "edit outside the window: " .. tostring(St.SealState("recruiting")))
    -- One inside is.
    MOCK.FireEvent("PLAYER_LOGOUT")
    rawset(g.recruits["Fresh-Mockrealm"], "by", "Someone-Mockrealm")
    St.Load()
    check(St.SealState("recruiting") == "edited", "edit inside the window: " .. tostring(St.SealState("recruiting")))
    -- Moving the saved window changes the set: seen like any edit.
    TALODDB.store.edited = {}
    MOCK.FireEvent("PLAYER_LOGOUT")
    TALODDB.store.seals.recruiting.from = MOCK.now - DAY
    St.Load()
    check(St.SealState("recruiting") == "edited", "window moved by hand: " .. tostring(St.SealState("recruiting")))
    -- A seal from before the window (v1) is "new", never "edited".
    TALODDB.store.edited = {}
    MOCK.FireEvent("PLAYER_LOGOUT")
    TALODDB.store.seals.recruiting.v = 1
    St.Load()
    check(St.SealState("recruiting") == "new", "older seal format: " .. tostring(St.SealState("recruiting")))
end

-- An officer receives a member's data: checked, never trusted.
scenarios.store_guild_checks = function()
    MOCK.SetGuild({ rankIndex = 1, rankName = "Officer", can = { invite = true, promote = true }, roster = {
        { name = "Boss", rank = 0, level = 60, online = true, classFile = "WARRIOR" },
        { name = "Pal", rank = 3, level = 30, online = true, classFile = "PALADIN" },
        { name = "Newbie", rank = 4, level = 12, online = true, classFile = "MAGE" },
        { name = "Tester", rank = 1, level = 20, online = true, classFile = "WARRIOR" },
    } })
    local now = MOCK.now
    MOCK.guildEvents = { { "invite", "Pal", "Newbie", nil, 0, 0, 1, 0 }, { "join", "Newbie", nil, nil, 0, 0, 1, 0 } }
    local ns = boot(11509)
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
    local g = ns.Guild.Data()
    ns.Guild.ReadEventLog()
    g.eventsSince = now - 20 * DAY
    local function msg(text) MOCK.FireEvent("CHAT_MSG_ADDON", "TALODG", text, "WHISPER", "Pal-Mockrealm") end
    msg("A0~recruiting,alts,prof,activity")
    msg("A1~prof~70;Mining:300:300;Cooking:75:150")
    msg("A1~activity~200.0:150.0:3")
    msg("A1~recruiting~Newbie-Mockrealm:" .. (now - DAY) .. ":joined:1;Ghost-Mockrealm:" .. (now - 2 * DAY) .. ":joined:0;Late-Mockrealm:" .. (now + 9999) .. ":invited:0")
    msg("A1~alts~Boss-Mockrealm;Nobody-Mockrealm")
    msg("A2~recruiting=ok:" .. (now - 30 * DAY) .. ",activity=edited:" .. (now - 30 * DAY) .. ",prof=new:0,bogus=ok:1")
    local d = g.shared["Pal-Mockrealm"]
    check(d.prof.level == nil, "level 70 is not a level: dropped")
    check(#d.prof.skills == 1 and d.prof.skills[1].name == "Cooking", "Mining 300 needs level 35, the roster says 30: dropped")
    check(d.activity == nil and d.bad.activity, "impossible play time dropped")
    check(#d.recruiting == 2, "a recruit invited in the future dropped")
    local byName = {}
    for _, r in ipairs(d.recruiting) do byName[r.full] = r end
    check(byName["Newbie-Mockrealm"].check == "seen", "joined: in the guild log")
    check(byName["Ghost-Mockrealm"].check == "missing", "joined: not in the guild log")
    check(#d.alts == 1 and d.alts[1] == "Boss-Mockrealm", "an alt not in the guild dropped")
    check(d.seal.activity.state == "edited" and d.seal.prof.state == "new" and d.seal.bogus == nil, "seal states kept")
    -- Seal starts over: noted.
    msg("A2~recruiting=ok:" .. now .. ",activity=edited:" .. (now - 30 * DAY))
    check(d.seal.recruiting.restarted, "a restarted seal is noted")
    ns.GuildUI.Show("members")
    check(ns.GuildUI.IsShown(), "members tab draws")
end

scenarios.store_guild_member_sends_seals = function()
    MOCK.SetGuild({ rankIndex = 3, rankName = "Member", can = {}, roster = {
        { name = "Offi", rank = 1, level = 60, online = true, classFile = "MAGE" },
        { name = "Tester", rank = 3, level = 20, online = true, classFile = "WARRIOR" },
    } })
    local ns = boot(11509)
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
    for _, c in ipairs(ns.GuildSync.CATEGORIES) do ns.GuildSync.SetConsent(c.key, true) end
    local mark = #MOCK.addonMessages
    MOCK.FireEvent("CHAT_MSG_ADDON", "TALODG", "Q1", "GUILD", "Offi-Mockrealm")
    for _ = 1, 12 do MOCK.Tick(1.3) end
    local a2
    for i = mark + 1, #MOCK.addonMessages do
        local m = MOCK.addonMessages[i]
        if tostring(m[2]):find("^A2~") then a2 = m end
    end
    check(a2 and a2[3] == "WHISPER" and a2[4] == "Offi-Mockrealm", "seals go to the officer who asked")
    check(a2[2]:find("recruiting=new:0") and a2[2]:find("activity=new:0") and a2[2]:find("prof=new:0") and not a2[2]:find("alts="),
        "each sealed category: " .. tostring(a2 and a2[2]))
end

-- Audit: a shared figure the server contradicts.
scenarios.store_audit_claim = function()
    local ns = boot(11509)
    local A = ns.Audit
    local G = 10000
    local function look(t, src, acquired, build)
        return { t = t, src = src, build = build or A.Build(), v = { acquired = acquired, peak = 10 * G }, d = {}, miss = {}, n = 2 }
    end
    local info = { full = "Pal-Mockrealm", classFile = "PALADIN", level = 45 }
    A.Save(info, look(MOCK.now - 3 * DAY, "shared", 900 * G))
    A.Save(info, look(MOCK.now - DAY, "inspect", 100 * G))
    local c = A.Record("Pal-Mockrealm")
    check(c.snaps[1].by == ns.Store.Me(), "who received it")
    local x = A.Contradictions(c)
    check(#x == 1 and x[1].key == "acquired", "contradiction found")
    local f = A.Flags(c)
    check(f.keys:find("claim:"), "claim flag: " .. tostring(f.keys))
    -- Another build (a reset may come with it), or the server agreeing: nothing.
    local d = A.Record("Pal-Mockrealm")
    d.snaps[2].build = "1.61.0.1"
    check(#A.Contradictions(d) == 0, "different builds are not compared")
    d.snaps[2].build = A.Build()
    d.snaps[2].v.acquired = 950 * G
    check(#A.Contradictions(d) == 0, "the server shows more later: fine")
end

-- Data from other versions: retired keys (dropped, or carried into their new
-- home), undeclared keys swept only when an older version saved the file,
-- settings whose shape changed, a store older than its floor, a migration
-- that fails, and a store a newer version saved (parked, restored later).
scenarios.store_legacy = function()
    local ns = boot(11509, { db = {
        guildWhoBracket = 5,
        guildWhisperBurst = 3,
        oldThingNobodyReads = { 1, 2, 3 },
        ahSources = true,                      -- became a table of switches
        journal = { { t = 1700000000, key = "Kept" } },
    } })
    local St = ns.Store
    check(TALODDB.guildWhoBracket == nil, "retired key dropped")
    check(TALODDB.guildWhisperBurst == nil and TALODDB.outboxBurst == 3, "renamed key carried over")
    check(TALODDB.oldThingNobodyReads == nil, "undeclared key from an older file swept")
    check(type(TALODDB.ahSources) == "table" and TALODDB.ahSources.plan == true, "setting of another shape back to its default")
    check(TALODDB.journal[1].key == "Kept", "current data untouched")
    check(printed("old parts? w[ae][sr]e? cleared or kept aside"), "said once")
    check(#St.Unknown() == 0, "nothing undeclared left")
    local log = St.LegacyLog()
    check(#log >= 4, "each change logged: " .. #log)
    check(TALODDB.store.addon == ns.VERSION, "the version that saved the file")

    -- A file a newer version saved: its keys are not this version's to judge.
    ns.VERSION = "1.0.0"
    TALODDB.store.addon = "1.2.0"
    TALODDB.newerSetting = true
    St.Load(false)
    check(TALODDB.newerSetting == true, "a newer version's key is kept")
    check(TALODDB.store.addon == "1.2.0", "still marked newer")
    check(St.CompareVersions("0.9.10", "0.11.1") == -1 and St.CompareVersions("1.0", "1.0.0") == 0
        and St.CompareVersions("?", "1.0.0") == nil, "version order")
    -- Back on an older file: now it is legacy.
    TALODDB.store.addon = "0.9.0"
    St.Load(false)
    check(TALODDB.newerSetting == nil, "swept once the file is older")

    -- A store saved by a newer version: parked untouched, restored when readable again.
    local def = St.Def("journal")
    local real = def.version
    TALODDB.store.v.journal = real + 1
    TALODDB.journal = { { t = 1700000000, key = "FromTheFuture", extra = "x" } }
    St.Load(false)
    check(St.Parked().journal and St.Parked().journal.data[1].key == "FromTheFuture", "parked")
    check(TALODDB.journal == nil or #TALODDB.journal == 0, "this version starts empty")
    TALODDB.journal = { { t = 1700000001, key = "Meanwhile" } }
    def.version = real + 1
    St.Load(false)
    check(TALODDB.journal[1].key == "FromTheFuture" and St.Parked().journal == nil, "restored")
    def.version = real

    -- A failed migration step: the store is set aside, not left half-updated.
    def = St.Def("fishing")
    local oldMigrate, oldVersion = def.migrate, def.version
    def.version = oldVersion + 1
    def.migrate = { [oldVersion + 1] = function() error("boom") end }
    TALODDB.fishing = { casts = { "1,2,3" } }
    St.Load(false)
    check(TALODDB.fishing == nil or TALODDB.fishing.casts == nil or #TALODDB.fishing.casts == 0, "failed store cleared")
    check(TALODDB.store.v.fishing == oldVersion + 1, "and marked current")
    TALODDB.errorLog = {}                      -- the error was the test's own

    -- A floor: data older than it is cleared as legacy (its migrations are gone).
    def.migrate, def.floor = oldMigrate, oldVersion + 1
    TALODDB.store.v.fishing = oldVersion
    TALODDB.fishing = { casts = { "4,5,6" } }
    St.Load(false)
    check(TALODDB.fishing == nil or TALODDB.fishing.casts == nil or #TALODDB.fishing.casts == 0, "below the floor: cleared")
    def.version, def.floor = oldVersion, nil
    TALODDB.store.v.fishing = oldVersion

    St.ReportText()
    slash("data")
    check(St.ReportText():find("Data from other versions"), "the report lists it")
end

-- The recruiting seal's text is built straight from the records (no table
-- per record): it must be exactly the generic serializer's text of the
-- sealed value, for live and cold records, a missing status or recruiter,
-- names with separators, several guilds and an empty one.
scenarios.store_seal_text = function()
    local now = MOCK.now
    local function rec(age, extra)
        local r = { status = "declined", t = now - age, invited = now - age, by = "Tester-Mockrealm", level = 20, classFile = "MAGE" }
        for k, v in pairs(extra or {}) do r[k] = v end
        return r
    end
    local recruits = {
        ["Fresh-Mockrealm"] = rec(3600, { status = "invited", ack = true }),
        ["Old One-Mockrealm"] = rec(10 * DAY, { replied = now - 9 * DAY }),
        ["Odd|;=:{}-Mockrealm"] = rec(12 * DAY, { by = "A;b=c:{d}" }),
        ["NoStatus-Mockrealm"] = rec(11 * DAY, { status = false }),
        ["NoBy-Mockrealm"] = rec(13 * DAY, { by = false }),
        ["Late-Mockrealm"] = rec(20 * DAY, { invited = now - 20 * DAY + 0.5 }),
        ["Ancient-Mockrealm"] = rec(60 * DAY),
    }
    recruits["NoStatus-Mockrealm"].status = nil
    recruits["NoBy-Mockrealm"].by = nil
    local ns = boot(11509, { db = { guild = { guilds = {
        ["Brave Souls-Mockrealm"] = { recruits = recruits, members = {}, log = {}, events = {} },
        ["Empty-Mockrealm"] = { recruits = {}, members = {}, log = {}, events = {} },
        ["Other-Mockrealm"] = { recruits = { ["Elsewhere-Mockrealm"] = rec(5 * DAY) }, members = {}, log = {}, events = {} },
    } } } })
    MOCK.SetGuild()
    local St = ns.Store
    local g = ns.Guild.Data()
    check(type(g.cold["Old One-Mockrealm"]) == "string", "settled records are cold")
    local seal
    for _, s in ipairs(St.SEALS) do if s.name == "recruiting" then seal = s end end
    for _, from in ipairs({ now - 35 * DAY, now - 11.5 * DAY, now + DAY, now - 100 * DAY }) do
        local want = St.Serialize(seal.get(from))
        local got = seal.text(from)
        check(got == want, "seal text equals the serializer at " .. (now - from) .. ":\n" .. tostring(got) .. "\n" .. want)
    end
    -- The digests at logout use the text.
    BNGetInfo = function() return 1, "Tester#1234" end
    MOCK.FireEvent("PLAYER_LOGOUT")
    St.Load()
    MOCK.Tick(0.3)
    for _ = 1, 50 do MOCK.Tick(0.016) end
    check(St.SealState("recruiting") == "ok", "sealed with the text, checked with the text: " .. tostring(St.SealState("recruiting")))
end
