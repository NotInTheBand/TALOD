-- One character on two numbers (Forever): with neither surname nor realm
-- readable the key was a bare first name, it matched nothing and became a
-- second number. Its GUID on a full entry now decides; without a GUID it
-- waits and makes no number.
local scenarios, T = ...
local check = T.check

local G1 = "Player-1-0001"

local function save()
    return {
        chars = { ids = { ["To Cloudy-Mockrealm"] = 1 }, names = { "To Cloudy-Mockrealm" }, n = 1,
            info = { { first = 1700000000, last = 1700000100, full = "To Cloudy-Mockrealm", class = "MAGE", level = 20, guid = G1 } } },
        store = { v = {}, addon = "0.36.4" },
    }
end

-- Neither surname nor realm readable, for the whole session.
local function blindSession(db, guid, seconds)
    MOCK.iface = 16001
    TALODDB = db
    local realm = GetRealmName
    GetRealmName = function() return nil end
    MOCK.units.player = { exists = true, guid = guid, name = "To", realm = nil, level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, math.floor((seconds or 75) / 0.5) do MOCK.Tick(0.5) end
    local me = ns.Store.Me()
    GetRealmName = realm
    return ns, me
end

scenarios.fix8b_guid_no_new_id = function()
    local ns, me = blindSession(save(), G1)
    local c = TALODDB.chars
    check(me == 1, "placed on its own number by its GUID: " .. tostring(me))
    check(c.n == 1 and c.ids["To"] == nil, "no second number: n=" .. tostring(c.n))
    check(c.alias and c.alias["To"] == "To Cloudy-Mockrealm", "the bare key noted: " .. tostring(c.alias and c.alias["To"]))
    check(ns.Store.CharId("To") == 1, "the bare key resolves to it")
    -- A later session, still blind: the same number.
    MOCK.FireEvent("PLAYER_LOGOUT")
    local _, again = blindSession(TALODDB, G1)
    check(again == 1 and TALODDB.chars.n == 1, "again on 1: " .. tostring(again))
end

scenarios.fix8b_no_guid_waits = function()
    local ns, me = blindSession(save(), nil)
    check(me == nil, "no GUID, no realm: waits: " .. tostring(me))
    check(TALODDB.chars.n == 1 and TALODDB.chars.ids["To"] == nil, "and makes no number")
    -- Held for want of a GUID, not by another character: no line says so.
    check(not T.printed("has records here"), "no line about another character's records")
end

-- Another character with the same first name (a different GUID) stays apart.
scenarios.fix8b_other_guid_apart = function()
    local _, me = blindSession(save(), "Player-1-0002")
    check(me ~= 1, "never the other character's number: " .. tostring(me))
end

-- The save as found: one character on numbers 2 (full) and 3 (bare), same
-- GUID; groups tagged 3; logs under both keys; a setting under both.
local function splitSave()
    local db = {
        chars = { ids = { ["Al-Mockrealm"] = 1, ["To Cloudy-Mockrealm"] = 2, ["To"] = 3 },
            names = { "Al-Mockrealm", "To Cloudy-Mockrealm", "To" }, n = 3,
            info = { { first = 1690000000, full = "Al Brook-Mockrealm", guid = "Player-1-0099" },
                { first = 1700000000, last = 1763500000, full = "To Cloudy-Mockrealm", class = "MAGE", guid = G1 },
                { first = 1763600000, last = 1765000000, full = "To Cloudy-Mockrealm", class = "MAGE", guid = G1 } } },
        groups = { n = 44, list = {} },
        journal = { { t = 1764000000, key = "Foe-Mockrealm", c = 3 }, { t = 1764000001, key = "Foe-Mockrealm", c = 1 } },
        census = { points = { "1,2,3,#3", "1,2,3,#1", "1,2,3,#13" }, cells = {} },
        economy = {
            ["To Cloudy-Mockrealm"] = { log = { { t = 1700000000, amount = 5, kind = "loot" }, { t = 1700000100, amount = 6, kind = "loot" } }, days = {} },
            ["To"] = { log = { { t = 1764000000, amount = 7, kind = "loot" } }, days = {} },
        },
        fishSwap = { ["To Cloudy-Mockrealm"] = { mh = 1, t = 1700000000 }, ["To"] = { mh = 2, t = 1764000000 } },
        store = { v = {}, addon = "0.36.4" },
    }
    for i = 1, 43 do
        db.groups.list[i] = { id = i, c = 3, kind = "party", start = 1764000000 + i * 100, last = 1764000050 + i * 100, m = {}, zones = {}, sub = i == 1 and "abcd" or nil }
    end
    db.groups.list[44] = { id = 44, c = 1, kind = "party", start = 1765000000, last = 1765000050, m = {}, zones = {} }
    return db
end

local function kept(ns)
    local n = 0
    for _, e in ipairs(ns.Store.Quarantined()) do if ns.Store.IsKeptCopy(e) then n = n + 1 end end
    return n
end

scenarios.fix8b_join_real_shape = function()
    local ns, me = blindSession(splitSave(), G1)
    local db = TALODDB
    check(me == 2, "this character is number 2: " .. tostring(me))
    local on3, on1 = 0, 0
    for _, s in ipairs(db.groups.list) do if s.c == 3 then on3 = on3 + 1 elseif s.c == 1 then on1 = on1 + 1 end end
    check(on3 == 0 and on1 == 1 and #db.groups.list == 44, "43 groups moved to 2, the other character's stays: " .. on3 .. " " .. on1)
    check(db.groups.list[1].sub == "abcd", "an exported group keeps its mark")
    check(db.journal[1].c == 2 and db.journal[2].c == 1, "journal")
    check(db.census.points[1] == "1,2,3,#2" and db.census.points[3] == "1,2,3,#13", "census: only #3 itself: " .. db.census.points[3])
    check(db.economy["To"] == nil and ns.Economy.Count(db.economy["To Cloudy-Mockrealm"]) == 3, "economy logs joined, none lost")
    check(db.fishSwap["To"] == nil and db.fishSwap["To Cloudy-Mockrealm"].mh == 2, "a setting keeps the newer")
    check(kept(ns) == 1, "and the other is kept whole: " .. kept(ns))
    local c = db.chars
    check(c.ids["To"] == 2 and c.alias["To"] == "To Cloudy-Mockrealm" and c.names[3] == "To", "registry: bare key on 2, name 3 kept")
    check(c.info[3].joined == 2 and c.info[3].guid == nil and type(c.info[2].last) == "number" and c.info[2].last >= 1765000000, "number 3 marked joined, the last seen kept as the later: " .. tostring(c.info[3].joined) .. " " .. tostring(c.info[3].guid) .. " " .. tostring(c.info[2].last))
    check(T.printed("saved twice"), "says so once")
    -- A second load: nothing more.
    local before = kept(ns)
    MOCK.FireEvent("PLAYER_LOGOUT")
    for i = #MOCK.prints, 1, -1 do MOCK.prints[i] = nil end
    local ns2 = blindSession(TALODDB, G1)
    check(kept(ns2) == before and not T.printed("saved twice"), "second load does nothing")
end

-- Another GUID on the bare key: never joined.
scenarios.fix8b_join_other_guid_apart = function()
    local db = splitSave()
    db.chars.info[3].guid = "Player-1-0002"
    blindSession(db, G1)
    check(TALODDB.groups.list[1].c == 3 and TALODDB.economy["To"] ~= nil, "left apart")
end

-- A step that fails: everything as it was.
scenarios.fix8b_join_rolls_back = function()
    local ns = blindSession(save(), G1)
    local db = TALODDB
    local s = splitSave()
    db.chars, db.groups, db.journal, db.economy, db.fishSwap = s.chars, s.groups, s.journal, s.economy, s.fishSwap
    local before = ns.Store.Serialize({ db.chars, db.groups, db.journal, db.economy, db.fishSwap })
    local real = ns.Store.RECHAR.journal
    ns.Store.RECHAR.journal = function() error("boom") end
    local n = ns.Store.JoinSplit()
    ns.Store.RECHAR.journal = real
    TALODDB.errorLog = {}                      -- the error was the test's own
    local after = ns.Store.Serialize({ db.chars, db.groups, db.journal, db.economy, db.fishSwap })
    check(n == 0 and before == after, "rolled back whole")
end

---------------------------------------------------------------------------
-- The surname's timing (chars.surnameLog, /talod probe)
---------------------------------------------------------------------------
-- Realm readable, surname not; PLAYER_ENTERING_WORLD with the game's flags.
local function lateSurname(db, guid, initial, reloading)
    MOCK.iface = 16001
    TALODDB = db
    MOCK.units.player = { exists = true, guid = guid, name = "To", realm = nil, level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", initial, reloading)
    return ns
end
local function heldSave()
    -- Another "To" of this account (another GUID): the short key is held.
    local db = save()
    db.chars.info[1].guid = "Player-1-0002"
    db.chars.info[1].full = "To Brook-Mockrealm"
    db.chars.ids = { ["To Brook-Mockrealm"] = 1 }
    db.chars.names = { "To Brook-Mockrealm" }
    return db
end
local function logOf() return TALODDB.chars.surnameLog or {} end

-- The surname shows 7 s into the world at a login: secs 7, kind login.
scenarios.fix8b_surname_log_waited = function()
    local ns = lateSurname(heldSave(), G1, true, false)
    for _ = 1, 14 do MOCK.Tick(0.5) end
    check(ns.Store.Me() == nil and #logOf() == 0, "held while the surname is unreadable: nothing logged yet")
    MOCK.units.player.realm = "Cloudy"
    MOCK.Tick(0.5)
    check(ns.Store.Me() ~= nil, "placed once the surname shows")
    local log = logOf()
    check(#log == 1, "one line: " .. #log)
    local at, kind, guild, secs = ns.Store.SurnameLine(log[1])
    check(at and kind == "login" and guild == "n" and (secs == 7 or secs == 8), "login, not in a guild, 7-8 s: " .. tostring(log[1]))
    check(not log[1]:find("To", 1, true) and not log[1]:find("Player", 1, true), "no name, no GUID: " .. log[1])
    -- Once a session only.
    for _ = 1, 4 do MOCK.Tick(0.5) end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", false, false)
    check(#logOf() == 1, "still one line after another loading screen")
end

-- Placed without the surname (its GUID on record) at a reload: none.
scenarios.fix8b_surname_log_without = function()
    local ns = lateSurname(save(), G1, false, true)
    for _ = 1, 4 do MOCK.Tick(0.5) end
    check(ns.Store.Me() == 1, "placed by its GUID")
    local _, kind, _, secs = ns.Store.SurnameLine(logOf()[1])
    check(#logOf() == 1 and kind == "reload" and secs == "none", "reload, none: " .. tostring(logOf()[1]))
end

-- The full name readable before entering the world: 0 s ("at once").
scenarios.fix8b_surname_log_at_once = function()
    MOCK.iface = 16001
    TALODDB = save()
    MOCK.units.player = { exists = true, guid = G1, name = "To", realm = "Cloudy", level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    check(ns.Store.Me() == 1 and #logOf() == 0, "placed before the world: logged on entering it")
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    local _, kind, _, secs = ns.Store.SurnameLine(logOf()[1])
    check(#logOf() == 1 and kind == "login" and secs == 0, "login, 0 s: " .. tostring(logOf()[1]))
end

-- Era: no line (the surname wait is Forever's).
scenarios.fix8b_surname_log_era = function()
    MOCK.iface = 11509
    TALODDB = nil
    MOCK.units.player = { exists = true, guid = G1, name = "To", realm = "Mockrealm", level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    for _ = 1, 4 do MOCK.Tick(0.5) end
    check(ns.Store.Me() ~= nil and TALODDB.chars.surnameLog == nil, "no surname line on Era")
end

-- At load: at most 20 readable lines (the newest), the rest set aside.
scenarios.fix8b_surname_log_checked = function()
    local db = save()
    local log = {}
    for i = 1, 22 do log[i] = (1765000000 + i) .. "|login|y|" .. i end
    log[23] = "1765000100|login|y|soon"          -- unreadable secs
    log[24] = "Player-1-0001|login|y|3"          -- not a time
    log.extra = "1765000200|reload|n|none"       -- not a list entry
    db.chars.surnameLog = log
    db.chars.alias = { ["To"] = "To Cloudy-Mockrealm", [7] = "x", ["Al"] = {} }
    local ns = lateSurname(db, G1, true, false)
    local kept = TALODDB.chars.surnameLog
    -- The 20 newest readable lines were kept at load; this session's line
    -- then pushed the oldest of them out.
    check(#kept == 20 and kept[1] == "1765000004|login|y|4" and kept[19] == "1765000022|login|y|22"
        and ns.Store.SurnameLine(kept[20]) and kept[20]:find("|login|", 1, true),
        "the newest readable lines kept: " .. #kept .. " " .. tostring(kept[1]) .. " / " .. tostring(kept[20]))
    local reasons = {}
    for _, e in ipairs(ns.Store.Quarantined()) do
        if e.key == "chars" then reasons[#reasons + 1] = e.path end
    end
    local all = table.concat(reasons, ",")
    check(all:find("chars.surnameLog.23", 1, true) and all:find("chars.surnameLog.24", 1, true)
        and all:find("chars.surnameLog.extra", 1, true) and all:find("chars.surnameLog,", 1, true) or all:sub(-16) == "chars.surnameLog",
        "unreadable lines and the two oldest set aside: " .. all)
    check(TALODDB.chars.alias["To"] == "To Cloudy-Mockrealm" and TALODDB.chars.alias[7] == nil and TALODDB.chars.alias["Al"] == nil,
        "alias: the readable entry kept, the others set aside")
    check(all:find("chars.alias.7", 1, true) and all:find("chars.alias.Al", 1, true), "alias entries set aside: " .. all)
end

-- The probe's line.
scenarios.fix8b_surname_summary = function()
    local ns = lateSurname(save(), G1, true, false)
    for _ = 1, 4 do MOCK.Tick(0.5) end
    TALODDB.chars.surnameLog = {
        "1765000001|login|n|0", "1765000002|login|y|0", "1765000003|reload|y|3", "1765000004|login|n|5",
        "1765000005|login|y|none", "1765000006|reload|y|none", "1765000007|reload|n|none", "1765000008|?|y|none",
    }
    local s = ns.Store.SurnameSummary()
    check(s == "surname: 8 sessions - 2 at once, 2 waited (median 4 s), 4 without it (login 1, reload 2; in a guild 3)",
        "summary: " .. tostring(s))
    check(#s <= 255, "fits a chat line")
    TALODDB.chars.surnameLog = {}
    check(ns.Store.SurnameSummary() == nil, "nothing kept: nil")
end

---------------------------------------------------------------------------
-- The seals across the join
---------------------------------------------------------------------------
-- A session of the older code (no join) on the split save, sealed at its
-- logout; then this version loads it and joins. `tamper` edits the sealed
-- play time in between (an edit the seal must still see).
local function sealedThenJoined(tamper)
    BNGetInfo = function() return 1, "Tester#1234" end
    local db = splitSave()
    db.guildActivity = { ["To Cloudy-Mockrealm"] = { ["2026-11-18"] = 3600 }, ["To"] = { ["2026-11-21"] = 1800 } }
    MOCK.iface = 16001
    TALODDB = db
    MOCK.units.player = { exists = true, guid = G1, name = "To", realm = nil, level = 20, faction = "Alliance" }
    local realm = GetRealmName
    GetRealmName = function() return nil end
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    ns.Store.JoinSplit = function() return 0 end        -- the older code
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    for _ = 1, 20 do MOCK.Tick(0.5) end
    MOCK.FireEvent("PLAYER_LOGOUT")
    check(TALODDB.guildActivity["To"] ~= nil, "the older session left the bare key's play time")
    if tamper then TALODDB.guildActivity["To"]["2026-11-21"] = 7200 end
    -- This version.
    local ns2 = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", false, true)
    for _ = 1, 20 do MOCK.Tick(0.5) end
    GetRealmName = realm
    return ns2
end

scenarios.fix8b_seal_ok_stays_ok = function()
    local ns = sealedThenJoined(false)
    check(TALODDB.guildActivity["To"] == nil and TALODDB.guildActivity["To Cloudy-Mockrealm"]["2026-11-21"] == 1800,
        "play time joined under the full key")
    check(ns.Store.SealState("activity") == "ok", "an honest seal stays ok after the join: " .. tostring(ns.Store.SealState("activity")))
    -- The next logout seals the joined data; the login after reads ok.
    MOCK.FireEvent("PLAYER_LOGOUT")
    local ns3 = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", false, true)
    for _ = 1, 20 do MOCK.Tick(0.5) end
    check(ns3.Store.SealState("activity") == "ok", "and the login after: " .. tostring(ns3.Store.SealState("activity")))
end

scenarios.fix8b_seal_edited_stays_edited = function()
    local ns = sealedThenJoined(true)
    check(ns.Store.SealState("activity") == "edited", "an edit before the join is still seen: " .. tostring(ns.Store.SealState("activity")))
    MOCK.FireEvent("PLAYER_LOGOUT")
    local ns3 = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", false, true)
    for _ = 1, 20 do MOCK.Tick(0.5) end
    check(ns3.Store.SealState("activity") == "edited", "and keeps its mark: " .. tostring(ns3.Store.SealState("activity")))
end

-- An old "First-Realm" key with a recorded owner, or one two characters
-- wrote under, keeps its record: never joined, even with the same GUID.
scenarios.fix8b_old_keys_never_joined = function()
    local db = splitSave()
    db.chars.ids["To-Mockrealm"] = 4
    db.chars.names[4] = "To-Mockrealm"
    db.chars.n = 4
    db.chars.info[4] = { first = 1690000000, full = "To Cloudy-Mockrealm", guid = G1 }
    db.chars.own = { ["To-Mockrealm"] = "To Cloudy-Mockrealm" }
    db.economy["To-Mockrealm"] = { log = { { t = 1690000000, amount = 9, kind = "loot" } }, days = {} }
    local ns = blindSession(db, G1)
    check(TALODDB.economy["To-Mockrealm"] ~= nil and TALODDB.chars.info[4].guid == G1 and not TALODDB.chars.info[4].joined,
        "the owned old key left as it was")
    check(TALODDB.economy["To"] == nil, "while the bare key still joins")
    -- The same with the old key flagged as shared.
    local db2 = splitSave()
    db2.chars.ids["To-Mockrealm"] = 4
    db2.chars.names[4] = "To-Mockrealm"
    db2.chars.n = 4
    db2.chars.info[4] = { first = 1690000000, full = "To Cloudy-Mockrealm", guid = G1 }
    db2.chars.shared = { ["To-Mockrealm"] = { names = { "To Cloudy-Mockrealm", "To Rainy-Mockrealm" } } }
    db2.economy["To-Mockrealm"] = { log = { { t = 1690000000, amount = 9, kind = "loot" } }, days = {} }
    MOCK.FireEvent("PLAYER_LOGOUT")
    blindSession(db2, G1)
    check(TALODDB.economy["To-Mockrealm"] ~= nil and not TALODDB.chars.info[4].joined, "the shared old key left as it was")
end

-- A first login (no registry yet): the load makes none (the join only reads).
scenarios.fix8b_first_login_no_registry = function()
    MOCK.iface = 16001
    TALODDB = nil
    MOCK.units.player = { exists = true, guid = G1, name = "To", realm = nil, level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    local made
    local load = ns.Store.Load
    ns.Store.Load = function(...)
        load(...)
        made = TALODDB and TALODDB.chars ~= nil
    end
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    check(made == false, "no registry made by the load itself: " .. tostring(made))
end
