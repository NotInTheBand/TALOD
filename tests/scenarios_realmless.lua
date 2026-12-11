-- A realm the game gives empty (0.38.10): nothing is saved under "-Faction"
-- any more, the realm is found from the records (the GUID's server, then
-- the normalized name), and data an older version saved under "-Alliance"
-- moves to its realm's key once a character of that realm plays.
local scenarios, T = ...
local check = T.check

local G2 = "Player-1-0002"
local HOUSE = "Mockrealm-Alliance"

local function session(db, guid, realmFn, normFn, surname)
    MOCK.iface = 16001
    TALODDB = db
    local realm, norm = GetRealmName, GetNormalizedRealmName
    GetRealmName = realmFn or realm
    GetNormalizedRealmName = normFn
    MOCK.units.player = { exists = true, guid = guid, name = "Sister", realm = surname, level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 60 do MOCK.Tick(0.5) end
    return ns, function() GetRealmName, GetNormalizedRealmName = realm, norm end
end

-- The real save's shape: number 2 has its realm, number 3 was saved with "".
local function realmlessSave()
    return {
        chars = { ids = { ["Sister Cousin-Mockrealm"] = 2, ["Sister"] = 3 },
            names = { [2] = "Sister Cousin-Mockrealm", [3] = "Sister" }, n = 3,
            info = { [2] = { first = 1700000000, full = "Sister Cousin-Mockrealm", realm = "Mockrealm", faction = "Alliance", guid = G2 },
                [3] = { first = 1764000000, full = "Sister Cousin", realm = "", faction = "Alliance", guid = G2 } } },
        prices = {
            [HOUSE] = { [100] = { t = 1764000000, p = 50, n = 5, a = 1, h = "1763000000:55:4:1::", d = "20400:50:55:5" },
                [101] = { t = 1764000000, p = 60 } },
            ["-Alliance"] = { [100] = { t = 1765000000, p = 40, n = 7, a = 2, h = "1764500000:45:6:1::", d = "20430:40:45:7" },
                [102] = { t = 1765000000, p = 70, name = "Thing" } },
        },
        ladders = { [HOUSE] = { [100] = { t = 1764000000, l = "50:1" } },
            ["-Alliance"] = { [100] = { t = 1765000000, l = "40:2" }, [102] = { t = 1765000000, l = "70:1" } } },
        ahBids = { ["-Alliance"] = { [102] = { t = time(), api = "legacy", l = { "1:60:70:4:" } } } },
        ahFullScan = { [HOUSE] = 1764000000, ["-Alliance"] = 1765000000 },
        ahFullScanDone = { [HOUSE] = 1764000100, ["-Alliance"] = 1765000100 },
        ahOwned = { ["Sister"] = { t = 1765000000, realm = "-Alliance", list = {} } },
        ahScanLog = { { t = 1764000000, realm = HOUSE, ok = true, result = "done" },
            { t = 1765000000, realm = "-Alliance", ok = true, result = "done" } },
        -- ahOwned at its version (v3 drops older lists).
        store = { v = { ahOwned = 3 }, addon = "0.38.9" },
    }
end

local function settle() for _ = 1, 200 do MOCK.Tick(0.05) end end

scenarios.realmless_moves_home = function()
    local ns, restore = session(realmlessSave(), G2)
    check(ns.Prices.RealmKey() == HOUSE, "the key is this realm's: " .. tostring(ns.Prices.RealmKey()))
    settle()
    local d = TALODDB
    check(d.prices["-Alliance"] == nil and d.ladders["-Alliance"] == nil and d.ahBids["-Alliance"] == nil,
        "nothing is left under -Alliance")
    local p = d.prices[HOUSE]
    check(p[100].p == 40 and p[100].t == 1765000000, "the newer look is the price")
    local looks = ns.Prices.Looks(p[100])
    local ts = {}
    for _, x in ipairs(looks) do ts[#ts + 1] = x.t end
    check(table.concat(ts, ",") == "1763000000,1764000000,1764500000", "both histories and the older look kept, in order: " .. table.concat(ts, ","))
    -- (Days as the load's own migrations left them: each side's are there.)
    check(p[100].d:find("20400:", 1, true) and p[100].d:find("20422:", 1, true), "both daily summaries kept: " .. tostring(p[100].d))
    check(p[101].p == 60 and p[102].p == 70 and p[102].name == "Thing", "items on one side only moved as they were")
    check(d.ladders[HOUSE][100].l == "40:2" and d.ladders[HOUSE][102].l == "70:1", "ladders: the newer look")
    check(d.ahBids[HOUSE] and d.ahBids[HOUSE][102], "bids moved")
    check(d.ahFullScan[HOUSE] == 1765000000 and d.ahFullScan["-Alliance"] == nil, "full scan: the later time")
    check(d.ahFullScanDone[HOUSE] == 1765000100 and d.ahFullScanDone["-Alliance"] == nil, "full scan done: the later time")
    -- (The bare key "Sister" may be joined into number 2's key at load.)
    local owned = 0
    for k, e in pairs(d.ahOwned) do
        check(e.realm == HOUSE, "listings name the realm: " .. k .. " " .. tostring(e.realm))
        owned = owned + 1
    end
    check(owned == 1, "the listings are kept: " .. owned)
    check(d.ahScanLog[2].realm == HOUSE, "the scan log names the realm")
    -- (Number 3 is joined into number 2 at load: its record keeps no realm then.)
    for id, info in pairs(d.chars.info) do check(info.realm ~= "", "no empty realm on record (" .. id .. ")") end
    local logged
    for _, e in ipairs(d.store.legacy or {}) do if e.from == "-Alliance" and e.to == HOUSE then logged = true end end
    check(logged, "the move is logged")
    restore()
end

-- The game gives no realm this session: the GUID's server finds it on
-- record, so nothing is keyed "-Alliance" and the character key has it.
scenarios.realmless_game_blind = function()
    local save = realmlessSave()
    save.prices["-Alliance"], save.ladders["-Alliance"], save.ahBids = nil, nil, nil
    local ns, restore = session(save, G2, function() return "" end)
    check(ns.Store.Realm() == "Mockrealm", "realm from the records: " .. tostring(ns.Store.Realm()))
    check(ns.Prices.RealmKey() == HOUSE, "key: " .. tostring(ns.Prices.RealmKey()))
    ns.Store.NoteMe()
    for id, info in pairs(TALODDB.chars.info) do check(info.realm ~= "", "no empty realm on record (" .. id .. ")") end
    ns.Prices.Record(200, 10, 1, time(), 1, "New")
    check(TALODDB.prices[HOUSE][200] and not (TALODDB.prices["-Alliance"] or {})[200], "a new look is saved under the realm")
    restore()
end

-- Unknown server, no realm: nothing is written, nothing cached; the realm
-- showing later gives the right key.
scenarios.realmless_waits = function()
    local save = { store = { v = {}, addon = "0.38.9" } }
    local give = ""
    local ns, restore = session(save, "Player-9-0001", function() return give end)
    check(ns.Prices.RealmKey() == nil, "no key while no realm is known")
    ns.Prices.Record(200, 10, 1, time(), 1, "New")
    for k in pairs(TALODDB.prices or {}) do check(k:sub(1, 1) ~= "-", "nothing saved under " .. k) end
    give = "Mockrealm"
    MOCK.Tick(1.5)
    check(ns.Prices.RealmKey() == HOUSE, "the realm once given: " .. tostring(ns.Prices.RealmKey()))
    restore()
end

-- The normalized name finds the realm's own spelling on record.
scenarios.realmless_normalized = function()
    local save = realmlessSave()
    save.chars.info[2].realm = "Mock Realm"
    local ns, restore = session(save, "Player-7-0001", function() return nil end, function() return "MockRealm" end)
    check(ns.Store.Realm() == "Mock Realm", "spelling kept: " .. tostring(ns.Store.Realm()))
    restore()
end

-- Two realms on record and the realmless character from another server:
-- "-Alliance" is left as it is.
scenarios.realmless_ambiguous_waits = function()
    local save = realmlessSave()
    save.chars.info[3].guid = "Player-5-0003"
    save.chars.info[4] = { first = 1, realm = "Other", faction = "Alliance", guid = "Player-6-0004" }
    local ns, restore = session(save, G2)
    check(ns.Prices.RealmKey() == HOUSE, "key")
    settle()
    check(TALODDB.prices["-Alliance"] and TALODDB.prices["-Alliance"][102], "-Alliance left alone when its realm is unknown")
    restore()
end

-- One realm on record and a realmless character from a server with no realm
-- on record: the data may be that server's, so it waits (REALM-1).
scenarios.realmless_foreign_server_waits = function()
    local save = realmlessSave()
    save.chars.info[3].guid = "Player-5-0003"
    local ns, restore = session(save, G2)
    check(ns.Prices.RealmKey() == HOUSE, "key")
    settle()
    check(TALODDB.prices["-Alliance"] and TALODDB.prices["-Alliance"][102], "-Alliance left alone: its server names no realm")
    check(ns.Prices.RealmlessOwner("Alliance") == nil, "no owner")
    restore()
end

-- Two realmless characters on two known servers of different realms: it waits.
scenarios.realmless_two_servers_wait = function()
    local save = realmlessSave()
    save.chars.info[4] = { first = 1, realm = "Other", faction = "Alliance", guid = "Player-6-0004" }
    save.chars.info[5] = { first = 2, realm = "", faction = "Alliance", guid = "Player-6-0005" }
    local ns, restore = session(save, G2)
    check(ns.Prices.RealmKey() == HOUSE, "key")
    settle()
    check(TALODDB.prices["-Alliance"] and TALODDB.prices["-Alliance"][102], "-Alliance left alone: two realms named")
    check(ns.Prices.RealmlessOwner("Alliance") == nil, "no owner")
    restore()
end

-- No realmless character has a GUID: the only realm on record decides.
scenarios.realmless_only_realm_no_guid = function()
    local save = realmlessSave()
    save.chars.info[3].guid = nil
    local ns, restore = session(save, G2)
    check(ns.Prices.RealmKey() == HOUSE, "key")
    settle()
    check(TALODDB.prices["-Alliance"] == nil and TALODDB.prices[HOUSE][102], "moved to the only realm on record")
    restore()
end

-- This character saved without its realm and gets it now (noRealm keeps
-- that; no GUID on its record), and another realmless character names
-- another realm: it waits.
scenarios.realmless_noted_me_and_other_wait = function()
    local save = realmlessSave()
    save.chars.ids = { ["Sister Cousin-Mockrealm"] = 3 }
    save.chars.names = { [3] = "Sister Cousin-Mockrealm" }
    save.chars.info[2] = nil
    save.chars.info[3].guid = nil
    save.chars.info[4] = { first = 1, realm = "Other", faction = "Alliance", guid = "Player-6-0004" }
    save.chars.info[5] = { first = 2, realm = "", faction = "Alliance", guid = "Player-6-0005" }
    local ns, restore = session(save, G2, function() return "Mockrealm" end, nil, "Cousin")
    check(ns.Store.Me() == 3, "this character is number 3: " .. tostring(ns.Store.Me()))
    local me = TALODDB.chars.info[3]
    check(me.realm == "Mockrealm" and me.noRealm == true, "its realm saved, marked: " .. tostring(me.realm) .. " " .. tostring(me.noRealm))
    settle()
    check(TALODDB.prices["-Alliance"] and TALODDB.prices["-Alliance"][102], "-Alliance left alone: two realms named")
    check(ns.Prices.RealmlessOwner("Alliance") == nil, "no owner")
    restore()
end

-- A realmless character whose server names no realm, listed before one that
-- names this realm: it waits.
scenarios.realmless_unknown_server_first_waits = function()
    local save = realmlessSave()
    save.chars.info[1] = { first = 1, realm = "", faction = "Alliance", guid = "Player-9-0001" }
    local ns, restore = session(save, G2)
    settle()
    check(TALODDB.prices["-Alliance"] and TALODDB.prices["-Alliance"][102], "-Alliance left alone: a server names no realm")
    check(ns.Prices.RealmlessOwner("Alliance") == nil, "no owner")
    restore()
end

-- Two realms on record, the realmless character on this server: it moves here.
scenarios.realmless_server_names_among_two = function()
    local save = realmlessSave()
    save.chars.info[4] = { first = 1, realm = "Other", faction = "Alliance", guid = "Player-6-0004" }
    local ns, restore = session(save, G2)
    settle()
    check(TALODDB.prices["-Alliance"] == nil and TALODDB.prices[HOUSE][102], "moved to this realm")
    restore()
end

-- Two realms on record and no realmless character can name one: it waits.
scenarios.realmless_two_realms_no_guid_wait = function()
    local save = realmlessSave()
    save.chars.info[3].guid = nil
    save.chars.ids["Sister"], save.chars.names[3] = nil, nil
    save.chars.info[4] = { first = 1, realm = "Other", faction = "Alliance", guid = "Player-6-0004" }
    local ns, restore = session(save, "Player-1-0009")
    settle()
    check(TALODDB.prices["-Alliance"] and TALODDB.prices["-Alliance"][102], "-Alliance left alone: two realms, none named")
    restore()
end

-- One realmless character names this realm, another names nothing, and two
-- realms are on record: it waits (REALM-2).
scenarios.realmless_unnamed_with_guided_waits = function()
    local save = realmlessSave()
    save.chars.info[4] = { first = 1, realm = "Other", faction = "Alliance", guid = "Player-6-0004" }
    save.chars.info[5] = { first = 2, realm = "", faction = "Alliance" }
    local ns, restore = session(save, G2)
    settle()
    check(TALODDB.prices["-Alliance"] and TALODDB.prices["-Alliance"][102], "-Alliance left alone: one names nothing, two realms")
    check(ns.Prices.RealmlessOwner("Alliance") == nil, "no owner")
    restore()
end

-- The same with one realm on record: the named realm is the only one, it moves.
scenarios.realmless_unnamed_with_guided_one_realm = function()
    local save = realmlessSave()
    save.chars.info[5] = { first = 2, realm = "", faction = "Alliance" }
    local ns, restore = session(save, G2)
    settle()
    check(TALODDB.prices["-Alliance"] == nil and TALODDB.prices[HOUSE][102], "moved: the named realm is the only one on record")
    restore()
end
