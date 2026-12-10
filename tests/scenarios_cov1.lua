-- Paths no scenario ran before (a coverage pass over the suite, 0.38.7):
-- one character on two numbers is joined (Store.JoinSplit) in every store
-- that tags a record with a character number, not only the ones the first
-- join tests filled: prices, ladders, bids, the full-scan log, audit looks,
-- drops seen, guild chat, and fishing casts (a number inside a packed string).
local scenarios, T = ...
local check = T.check

local G1 = "Player-1-0001"
local HOUSE = "Mockrealm-Alliance"

-- Neither surname nor realm readable: the bare key "To" meets its full entry
-- through the GUID, and number 3 joins number 2 (as in scenarios_fix8b).
local function blindSession(db, guid)
    MOCK.iface = 16001
    TALODDB = db
    local realm = GetRealmName
    GetRealmName = function() return nil end
    MOCK.units.player = { exists = true, guid = guid, name = "To", realm = nil, level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 150 do MOCK.Tick(0.5) end
    local me = ns.Store.Me()
    GetRealmName = realm
    return ns, me
end

local CAST = "1700000000,1429,420,650,a,100,0,1,20,,Crystal Lake,,,,,"

-- Number 3 is this character's bare key, number 1 another character: each
-- store holds one record of each.
local function splitSave()
    return {
        chars = { ids = { ["Al-Mockrealm"] = 1, ["To Cloudy-Mockrealm"] = 2, ["To"] = 3 },
            names = { "Al-Mockrealm", "To Cloudy-Mockrealm", "To" }, n = 3,
            info = { { first = 1690000000, full = "Al Brook-Mockrealm", guid = "Player-1-0099" },
                { first = 1700000000, last = 1763500000, full = "To Cloudy-Mockrealm", class = "MAGE", guid = G1 },
                { first = 1763600000, last = 1765000000, full = "To Cloudy-Mockrealm", class = "MAGE", guid = G1 } } },
        prices = { [HOUSE] = { [100] = { t = 1764000000, p = 50, c = 3 }, [101] = { t = 1764000000, p = 60, c = 1 } } },
        ladders = { [HOUSE] = { [100] = { t = 1764000000, l = "50:1", c = 3 }, [101] = { t = 1764000000, l = "60:1", c = 1 } } },
        -- A look whose rows have all ended is dropped at login: these are fresh.
        ahBids = { [HOUSE] = { [100] = { t = time(), api = "legacy", l = { "1:40:50:4:" }, c = 3 },
            [101] = { t = time(), api = "legacy", l = { "1:45:60:4:" }, c = 1 } } },
        ahScanLog = { { t = 1764000000, c = 3, ok = true, result = "done" }, { t = 1764000001, c = 1, ok = true, result = "done" } },
        audit = { chars = { ["Foe Two-Mockrealm"] = { snaps = { { t = 1764000000, v = {}, by = 3 }, { t = 1764000001, v = {}, by = 1 } } } } },
        lootSeen = { kills = { [6] = "n2|n1700000000|n1700000100|n3", [7] = "n2|n1700000000|n1700000100|n1" },
            items = { [7719] = "s6%3A2|n3", [7720] = "s7%3A2|n1" } },
        guildChat = { guilds = { ["Order-Mockrealm"] = { [3] = { c = { "1764000000|To|1|hello" } },
            [1] = { c = { "1764000001|Al|1|hi" } } } } },
        fishing = { casts = { CAST .. "3", CAST .. "1", CAST .. "13" }, threats = {}, sessions = {}, spots = {} },
        store = { v = {}, addon = "0.36.4" },
    }
end

scenarios.cov1_join_tags_every_store = function()
    local ns, me = blindSession(splitSave(), G1)
    local d = TALODDB
    check(me == 2, "this character is number 2: " .. tostring(me))
    local p, l, b = d.prices[HOUSE], d.ladders[HOUSE], d.ahBids[HOUSE]
    check(p[100].c == 2 and p[101].c == 1, "prices: " .. tostring(p[100].c) .. " " .. tostring(p[101].c))
    check(l[100].c == 2 and l[101].c == 1, "ladders: " .. tostring(l[100].c) .. " " .. tostring(l[101].c))
    check(b[100].c == 2 and b[101].c == 1, "bids: " .. tostring(b[100].c) .. " " .. tostring(b[101].c))
    check(d.ahScanLog[1].c == 2 and d.ahScanLog[2].c == 1, "scan log: " .. tostring(d.ahScanLog[1].c))
    local snaps = d.audit.chars["Foe Two-Mockrealm"].snaps
    check(snaps[1].by == 2 and snaps[2].by == 1, "audit looks: " .. tostring(snaps[1].by) .. " " .. tostring(snaps[2].by))
    check(d.lootSeen.kills[6]:sub(-3) == "|n2" and d.lootSeen.kills[7]:sub(-3) == "|n1", "kills seen: " .. d.lootSeen.kills[6])
    check(d.lootSeen.items[7719] == "s6%3A2|n2" and d.lootSeen.items[7720] == "s7%3A2|n1", "drops seen: " .. d.lootSeen.items[7719])
    local g = d.guildChat.guilds["Order-Mockrealm"]
    check(g[3] == nil and g[2] and g[2].c[1] == "1764000000|To|1|hello" and g[1].c[1] == "1764000001|Al|1|hi",
        "guild chat moved to 2, the other character's stays")
    local casts = d.fishing.casts
    check(casts[1] == CAST .. "2" and casts[2] == CAST .. "1" and casts[3] == CAST .. "13",
        "fishing casts: only the number 3 itself: " .. casts[1] .. " / " .. casts[3])
end

-- Gear: the source of an item equipped long after it arrived. Its "acquired"
-- record is packed by then (Gear.PackChar, older than the newest 20), and the
-- ledger finds it on the packed string's link field (Store.FieldToken).
scenarios.cov1_gear_source_from_packed = function()
    MOCK.items[1001] = { equipLoc = "INVTYPE_CHEST", stats = { ITEM_MOD_STAMINA_SHORT = 3, RESISTANCE0_NAME = 50 } }
    MOCK.items[1002] = { equipLoc = "INVTYPE_CHEST", stats = { ITEM_MOD_STAMINA_SHORT = 7, RESISTANCE0_NAME = 90 } }
    local old, new = MOCK.ItemLink(1001, "Old Vest"), MOCK.ItemLink(1002, "New Breastplate")
    MOCK.equipped[5] = old
    local ns = T.boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local c = ns.Gear.Char()
    check(c and #c.snapshots == 1, "first snapshot at login")
    -- The breastplate came from a quest, then 24 other items arrived.
    c.acquired[#c.acquired + 1] = { t = time() - 5000, link = new, kind = "quest", detail = "The Fargodeep Mine", zone = "Elwynn Forest", level = 10 }
    for i = 1, 24 do
        c.acquired[#c.acquired + 1] = { t = time() - 4000 + i, link = MOCK.ItemLink(2000 + i, "Thing " .. i), kind = "loot", zone = "Elwynn Forest", level = 10 }
    end
    ns.Gear.PackChar(c)
    local packed = c.acquiredPack or {}
    check(#packed >= 1 and type(packed[1]) == "string", "the oldest records are packed: " .. #packed)
    local live = false
    for _, a in ipairs(c.acquired) do if a.link == new then live = true end end
    check(not live, "the breastplate's record is no longer a live table")
    -- Equipped now: the ledger names its source.
    MOCK.bags[0][1] = old
    MOCK.equipped[5] = new
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 5, false)
    MOCK.Tick(1) MOCK.Tick(1.2)
    local e = ns.Gear.Last(c, "ledger") or c.ledger[#c.ledger]
    local ch = e and e.changes and e.changes[1]
    check(ch and ch.new == new, "the swap is in the ledger")
    check(ch.src and ch.src.kind == "quest" and ch.src.detail == "The Fargodeep Mine",
        "source read from the packed record: " .. tostring(ch.src and ch.src.kind) .. " / " .. tostring(ch.src and ch.src.detail))
end
