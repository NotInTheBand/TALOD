-- Auditor leftovers after 0.33.0: a sighting whose name turns readable is
-- written with that name; a GUID record with its own note keeps its row; a
-- fishing encounter whose name and side show together is named; the
-- auction length check never reads another auction for the post's; old
-- price histories saved out of time order are put in order; a full-scan
-- item whose stack size is unknown is labelled by what the scan showed;
-- two NPCs of one name each warn; the Gear page's first open reads only
-- what it draws.
local scenarios, T = ...
local check, boot, plateAdd, plateRemove, setTarget, resetOutput =
    T.check, T.boot, T.plateAdd, T.plateRemove, T.setTarget, T.resetOutput

local DAY = 86400
local GUID = "Player-4372-0ABCDEF0"

local function Adv(sec) for _ = 1, sec do MOCK.now = MOCK.now + 1 MOCK.Tick(1) end end
local function Rows(key)
    local out = {}
    for _, r in ipairs(TALODDB.journal or {}) do if r.key == key then out[#out + 1] = r end end
    return out
end

---------------------------------------------------------------------------
-- Journal
---------------------------------------------------------------------------
-- Name and GUID hidden, then the name shows: the row written then carries
-- the name (realm, guild), so the zone banner never says "latest ?" for it.
scenarios.r34_journal_token_row_named = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    plateAdd("nameplate1", MOCK.Enemy({ guild = "Bloodfang", secret = { name = true, guid = true } }))
    MOCK.units.nameplate1.secret = nil
    for _ = 1, 25 do MOCK.Tick(0.3) end
    local rows = Rows("Shadowfang")
    check(#rows == 1, "one row by name: " .. #rows)
    check(rows[1] and rows[1].name == "Shadowfang", "the row has the name: " .. tostring(rows[1] and rows[1].name))
    local rec = TALODDB.players.Shadowfang
    check(rec and rec.name == "Shadowfang", "the record has the name: " .. tostring(rec and rec.name))
    local _, latest = ns.Journal.ZoneSummary(GetZoneText(), DAY)
    check(latest and latest.name == "Shadowfang", "the zone summary names them: " .. tostring(latest and latest.name))
end

-- A GUID record with its own note and a name record with another: the
-- records stay apart (two notes are never merged), and the GUID record
-- keeps its row so its note is still in the Enemies list.
scenarios.r34_journal_two_notes_row_stays = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    plateAdd("nameplate1", MOCK.Enemy())
    ns.Journal.SetNote("Shadowfang", "name note")
    plateRemove("nameplate1")
    Adv(700)
    plateAdd("nameplate1", MOCK.Enemy({ secret = { name = true } }))
    ns.Journal.SetNote(GUID, "guid note")
    MOCK.units.nameplate1.secret = nil
    for _ = 1, 25 do MOCK.Tick(0.3) end
    local g, n = TALODDB.players[GUID], TALODDB.players.Shadowfang
    check(g and g.note == "guid note" and n and n.note == "name note", "both notes kept on their records")
    check(#Rows(GUID) == 1, "the GUID record keeps its row: " .. #Rows(GUID))
    check(#Rows("Shadowfang") == 1, "the name keeps its own row: " .. #Rows("Shadowfang"))
end

---------------------------------------------------------------------------
-- Fishing
---------------------------------------------------------------------------
-- Name and side hidden while you fish, shown together a minute later: the
-- encounter turns "E" with the player's name.
scenarios.r34_fishing_name_and_side_late = function()
    T.fishingSetup(16001, { secrets = true })
    MOCK.secretMode = true
    MOCK.Tick(1.2)
    local f = TALODDB.fishing
    T.castStart() MOCK.Tick(0.3)
    plateAdd("nameplate1", MOCK.Enemy({ secret = { name = true, enemy = true, canAttack = true } }))
    local n = #f.threats
    check(n > 0 and f.threats[n].k == "e" and f.threats[n].who == nil, "counted as unknown, nameless")
    T.castStop()
    Adv(60)
    MOCK.units.nameplate1.secret = nil
    for _ = 1, 40 do MOCK.Tick(0.3) end
    local r = f.threats[#f.threats]
    check(#f.threats == n, "the same encounter: " .. #f.threats)
    check(r.k == "E" and r.who == "Shadowfang", "an enemy, named: " .. tostring(r.k) .. " " .. tostring(r.who))
end

---------------------------------------------------------------------------
-- Auction length check (WoW Forever)
---------------------------------------------------------------------------
local function DurationSetup()
    MOCK.money = 100000
    C_AuctionHouse = { PostItem = function() end, PostCommodity = function() end }
    C_Item = C_Item or {}
    C_Item.GetItemLink = function() return MOCK.ItemLink(2589, "Linen Cloth") end
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(2.2) MOCK.Tick(0.3)
    return ns
end
local function Owned(list)
    C_AuctionHouse.GetNumOwnedAuctions = function() return #list end
    C_AuctionHouse.GetOwnedAuctionInfo = function(i) return list[i] end
end
local function Auction(aid, left, qty, unit)
    return { auctionID = aid, itemKey = { itemID = 2589 }, quantity = qty or 5, buyoutAmount = unit or 100, timeLeftSeconds = left }
end

scenarios.r34_duration_post_gone = function()
    local ns = DurationSetup()
    local E = ns.Economy
    local function reset() E.MODERN_DURATION[1], E.MODERN_DURATION[2], E.MODERN_DURATION[3] = "12 h", "24 h", "48 h" E.durationCheck, E.lastPostDuration = nil, nil end
    -- (a) A 48 h listing of the same item, count and price was up before
    -- the 12 h post; the post sold at once: the old one is not the post's.
    reset()
    Owned({ Auction(11, 46 * 3600) })
    ns.Prices.ReadOwnedModern()
    C_AuctionHouse.PostCommodity({}, 1, 5, 100)
    Owned({ Auction(11, 46 * 3600 - 60) })
    ns.Prices.ReadOwnedModern()
    check(E.MODERN_DURATION[1] == "12 h", "an older listing never corrects the post's length: " .. tostring(E.MODERN_DURATION[1]))
    -- Later owned-list updates do not either.
    Owned({ Auction(11, 45 * 3600) })
    ns.Prices.ReadOwnedModern()
    check(E.MODERN_DURATION[1] == "12 h", "nor on a later update: " .. tostring(E.MODERN_DURATION[1]))
    -- (b) A 48 h post, then a 12 h post of the same item and price before
    -- the list showed either: what shows cannot be told apart, no check.
    reset()
    Owned({})
    ns.Prices.ReadOwnedModern()
    C_AuctionHouse.PostCommodity({}, 3, 5, 100)
    C_AuctionHouse.PostCommodity({}, 1, 5, 100)
    Owned({ Auction(21, 48 * 3600 - 30) })
    ns.Prices.ReadOwnedModern()
    check(E.MODERN_DURATION[1] == "12 h", "two posts alike: no check: " .. tostring(E.MODERN_DURATION[1]))
    -- The post's own new auction still corrects a wrong mapping.
    reset()
    Owned({ Auction(31, 40 * 3600) })
    ns.Prices.ReadOwnedModern()
    C_AuctionHouse.PostCommodity({}, 1, 5, 100)
    Owned({ Auction(31, 40 * 3600), Auction(32, 24 * 3600 - 60) })
    ns.Prices.ReadOwnedModern()
    check(E.durationCheck and E.durationCheck.hours == 24 and E.MODERN_DURATION[1] == "24 h",
        "the new auction is the post's: " .. tostring(E.MODERN_DURATION[1]))
end

---------------------------------------------------------------------------
-- Price histories saved out of time order (before 0.33.0)
---------------------------------------------------------------------------
scenarios.r34_price_history_ordered = function()
    local ns = boot(11509)
    TALODDB.auctionPrices = true
    local P, rule = ns.Prices, ns.Cleanup.rules.priceHistory
    local realm = {}
    TALODDB.prices[P.RealmKey()] = realm
    local now = MOCK.now
    local function Look(t, p) return t .. ":" .. p .. ":5:1:1:" end
    -- (a) An old look in the middle behind a recent first one.
    realm[1] = { p = 100, t = now, n = 5, h = Look(now - 100 * DAY, 10) .. "," .. Look(now - 130 * DAY, 11) .. "," .. Look(now - 20 * DAY, 12) }
    -- (b) A clock-back block at the end whose last look is not the oldest.
    realm[2] = { p = 100, t = now, n = 5, h = Look(now - 50 * DAY, 20) .. "," .. Look(now - 161 * DAY, 21) .. ","
        .. Look(now - 247 * DAY, 22) .. "," .. Look(now - 212 * DAY, 23) }
    -- A look that cannot be read: that history is left as it is.
    local odd = Look(now - 10 * DAY, 30) .. ",x:y," .. Look(now - 300 * DAY, 31)
    realm[3] = { p = 100, t = now, n = 5, h = odd }
    ns.Data.Changed("prices")
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(6)
    rule.run(now - 110 * DAY, false)        -- the first look queues the ordering
    local frames = 0
    while ns.Data.Busy() and frames < 2000 do MOCK.Tick(0.05) frames = frames + 1 end
    local function ordered(h)
        local last = -math.huge
        for t in h:gmatch("(%d+):[^,]*") do
            t = tonumber(t)
            if t < last then return false end
            last = t
        end
        return true
    end
    check(ordered(realm[1].h) and ordered(realm[2].h), "put in time order: " .. realm[1].h .. " / " .. realm[2].h)
    check(#P.Looks(realm[1]) == 3 and #P.Looks(realm[2]) == 4, "every look kept")
    check(realm[3].h == odd, "a history with a look that cannot be read is left alone")
    check(rule.run(now - 110 * DAY, false) == 1 + 3 + 1, "counted: " .. rule.run(now - 110 * DAY, false))
    check(rule.run(now - 240 * DAY, false) == 1 + 1, "the clock-back block's oldest look: " .. rule.run(now - 240 * DAY, false))
end

---------------------------------------------------------------------------
-- Full scan (WoW Forever): an item whose max stack is not cached yet
---------------------------------------------------------------------------
scenarios.r34_commodity_unknown_stack = function()
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local Pr = ns.Prices
    local real = GetItemInfo
    function GetItemInfo(id)
        id = tonumber(id)
        if id == 9500 or id == 9600 then return nil end    -- not in the item cache
        return real and real(id)
    end
    if C_Item then C_Item.GetItemInfo = GetItemInfo end
    local rows = {
        { 1, 5000, 9500, "Belt", "Bo" }, { 1, 5200, 9500, "Belt", "Cy" },     -- every auction one item
        { 20, 400, 9600, "Herb", "Al" }, { 1, 25, 9600, "Herb", "Bo" },       -- a stack of 20 seen: it stacks
    }
    local done
    Pr.ReadBulk(function() return #rows end, function(i) return unpack(rows[i + 1]) end, 0, function() done = true end)
    MOCK.RunTimers() MOCK.RunTimers()
    check(done, "scan read")
    check(Pr.Ladder(9500) and not Pr.Ladder(9500).commodity, "only single auctions, size unknown: no commodity label")
    check(Pr.Ladder(9600) and Pr.Ladder(9600).commodity, "a stack of 20 in the scan: a commodity")
    GetItemInfo = real
end

---------------------------------------------------------------------------
-- Flag warning repeat limit
---------------------------------------------------------------------------
scenarios.r34_flag_warn_same_name = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    MOCK.playerPvP = false
    TALODDB.flagWarnTarget = true
    resetOutput()
    local function warned()
        local n = 0
        for _, l in ipairs(MOCK.prints) do if tostring(l):find("flag you", 1, true) then n = n + 1 end end
        return n
    end
    -- Two guards of one name, GUIDs hidden: each one warns.
    local function grunt(g)
        return MOCK.Hostile({ isPlayer = false, guid = g, name = "Orgrimmar Grunt", level = 55, faction = "Horde", pvp = true,
            secret = { guid = true } })
    end
    setTarget(grunt("Creature-1")) setTarget(nil)
    local one = warned()
    check(one >= 1, "the first grunt warns")
    setTarget(grunt("Creature-2"))
    check(warned() > one, "a second grunt of the same name warns too: " .. warned())
    -- Two players of one name from two realms, GUIDs hidden.
    resetOutput()
    setTarget(MOCK.Enemy({ pvp = false, realm = "Realm-A", guid = "Player-1-A", secret = { guid = true } })) setTarget(nil)
    local p = warned()
    setTarget(MOCK.Enemy({ pvp = false, realm = "Realm-B", guid = "Player-1-B", secret = { guid = true } }))
    check(p >= 1 and warned() > p, "same name, another realm: warns: " .. p .. " / " .. warned())
    -- The same player again within the minute: still once.
    local q = warned()
    setTarget(nil)
    setTarget(MOCK.Enemy({ pvp = false, realm = "Realm-B", guid = "Player-1-B", secret = { guid = true } }))
    check(warned() == q, "the same player within the minute: once")
end

---------------------------------------------------------------------------
-- Gear page: the first open decodes only the snapshots it shows
---------------------------------------------------------------------------
scenarios.r34_gear_first_open_light = function()
    local ns = boot(11509)
    local G, St = ns.Gear, ns.Store
    local key = G.CharKey()
    local now = time()
    local items = { [1] = MOCK.ItemLink(2001, "Helm"), [16] = MOCK.ItemLink(25, "Sword") }
    local g = { snapshots = {}, ledger = {}, acquired = {}, seen = {} }
    for i = 1, 60 do
        local partial = i % 7 == 0
        g.snapshots[i] = { t = now - 10000 + i * 60, level = 10 + i % 5, zone = "Elwynn Forest", reason = i % 3 == 0 and "manual" or "equip",
            name = i % 3 == 0 and ("Set " .. i) or nil, items = items, buffs = i % 4,
            stats = partial and { hp = 100 } or { str = 20 + i, sta = 30, armor = 90 }, partial = partial or nil }
    end
    TALODDB.gear[key] = g
    G.PackChar(g)
    check(#(g.snapPack or {}) == 50, "packed: " .. #(g.snapPack or {}))
    ns.Data.Forget()
    ns.Data.Changed("gear")
    local decodes = 0
    local unpack0 = St.UnpackRecord
    St.UnpackRecord = function(...) decodes = decodes + 1 return unpack0(...) end
    ns.GearUI.Show("gear")
    MOCK.Tick(0.1)
    St.UnpackRecord = unpack0
    check(decodes <= 2, "only the shown and the compared snapshot decoded: " .. decodes)
    local v = ns.GearUI.views.gear or ns.GearUI.views.snapshots
    local rows = v.snaps.items
    check(#rows == 60, "every snapshot listed: " .. #rows)
    -- The rows say what the full records say.
    local hidden = 0
    for _, it in ipairs(rows) do
        ns.Style.ReadyRow(it)   -- rows are formatted when drawn or searched
        local s = G.Item(g, "snapshots", it.index)
        check(it.time == s.t, "row " .. it.index .. " time")
        if tostring(it.text):find("stats hidden", 1, true) then
            hidden = hidden + 1
            check(G.IsPartial(s), "row " .. it.index .. " hidden only when the record is partial")
        end
        if s.name then check(tostring(it.text):find(s.name, 1, true), "row " .. it.index .. " name") end
    end
    check(hidden == 8, "partial snapshots marked: " .. hidden)
    -- The shown one is the newest; deleting by the page's index removes that one.
    local n = G.Count(g, "snapshots")
    local third = G.Item(g, "snapshots", 3).t
    G.DeleteSnapshot(key, 3)
    check(G.Count(g, "snapshots") == n - 1 and G.Item(g, "snapshots", 3).t ~= third, "the third deleted")
end

---------------------------------------------------------------------------
-- A new Navigation.lua beside an old Brand.lua (files copied over while
-- the game runs): the key binding names still come out.
---------------------------------------------------------------------------
scenarios.r34_nav_old_brand = function()
    local load = MOCK.LoadAddon
    MOCK.LoadAddon = function(dir, files, name)
        local ns = {}
        for _, file in ipairs(files) do
            local chunk = assert(loadfile(dir .. "/" .. file))
            chunk(name, ns)
            if file == "Brand.lua" then ns.BINDING_OPEN, ns.BINDING_LOOT = nil, nil end
        end
        MOCK.ns = ns
        return ns
    end
    local ok, err = pcall(boot, 16001)
    MOCK.LoadAddon = load
    check(ok, "loads: " .. tostring(err))
    check(_G.BINDING_NAME_TALOD_OPEN ~= nil, "the open binding has its name")
    check(_G.BINDING_NAME_TALOD_LOOT ~= nil, "the loot binding has its name")
end

---------------------------------------------------------------------------
-- Drops you saw: the size cap keeps exactly the newest creatures, also when
-- many share one second (a frozen clock), and leaves no item pair behind
-- for a creature that went.
---------------------------------------------------------------------------
scenarios.r34_loot_seen_cap_ties = function()
    local ns = boot(16001)
    local L = ns.Loot
    local P = ns.Store.PackList
    TALODDB.lootSeen = { kills = {}, items = {} }
    local d = TALODDB.lootSeen
    local t = 1700000000
    local total = L.MAX_CREATURES + 1
    for i = 1, total do d.kills[100000 + i] = P({ 1, t, t, 1 }, 4, "|") end
    -- One item seen on the first and the last of them.
    d.items[5193] = P({ (100000 + 1) .. ":1," .. (100000 + total) .. ":1", 1 }, 2, "|")
    MOCK.now = t
    L.Record({ { id = 7719, quality = 3, sources = { { guid = "Creature-0-1-2-3-4-639-B1", npc = 639 } } } })
    local n = 0
    for _ in pairs(d.kills) do n = n + 1 end
    check(n == L.CREATURES_KEEP, "exactly the newest kept: " .. n .. " of " .. (total + 1))
    check(d.kills[639] ~= nil, "the one just looted stays")
    -- Ties go by creature number, highest kept: the same ones every time.
    check(d.kills[100000 + total] ~= nil and d.kills[100001] == nil, "ties broken by number")
    for _, s in pairs(d.items) do
        for cid in tostring(ns.Store.UnpackValue(ns.Store.SplitList(s, "|")[1]) or ""):gmatch("(%d+):%d+") do
            check(d.kills[tonumber(cid)] ~= nil, "no item pair for a creature that went: " .. cid)
        end
    end
    check(L.Seen(5193) == 1, "the pair of the creature kept stays")
end
