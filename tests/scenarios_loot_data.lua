-- Loot data access (Loot.lua "Data access", LootData.lua from tools/gen_loot.py):
-- the accessors return what the generator wrote, the client's answers win
-- over the generated rows, search, short names, the art chain, the
-- Forever-only dungeons, Classic Era, and what loading the data costs.
local scenarios, T = ...
local check = T.check

local function find(list, fn)
    for _, v in ipairs(list or {}) do
        if fn(v) then return v end
    end
end

local function ids(s)
    local out = {}
    for part in (s or ""):gmatch("[^,]+") do out[#out + 1] = tonumber(part) or part end
    return out
end

scenarios.loot_data_accessors = function()
    local ns = T.boot(16001)
    local L, D = ns.Loot, ns.LOOT_DATA
    check(L and D, "Loot and LootData loaded")

    -- Instances: the generator's row, decoded.
    local dm = L.Instance(36)
    check(dm and dm.name == "The Deadmines" and dm.kind == "dungeon", "Deadmines decoded")
    check(dm.minLevel == 17 and dm.maxLevel == 26 and dm.size == 5 and dm.zone == 1436 and dm.map == 36, "Deadmines band, size, zone")
    check(dm.entrance and dm.entrance.zone == 1436 and dm.entrance.x > 0 and dm.entrance.x < 1, "Deadmines entrance in Westfall")
    local dungeons, raids = L.Instances("dungeon"), L.Instances("raid")
    check(#dungeons >= 29 and #raids == 7, "dungeons and raids listed (" .. #dungeons .. ", " .. #raids .. ")")
    check(find(raids, function(i) return i.id == 409 end), "Molten Core is a raid")
    for i = 2, #dungeons do
        local a, b = dungeons[i - 1].minLevel or 999, dungeons[i].minLevel or 999
        check(a <= b, "dungeons ordered by level")
    end
    check(#L.InstancesOnMap(189) == 4, "Scarlet Monastery has four wings")

    -- Bosses in the generator's order, with level and display id.
    local bosses = L.Bosses(36)
    check(#bosses == #ids(D.boss[36]), "every Deadmines boss decoded")
    for i, b in ipairs(bosses) do check(b.id == ids(D.boss[36])[i] and b.order == i, "boss order kept") end
    local vc = find(bosses, function(b) return b.id == 639 end)
    check(vc and vc.name == "Edwin VanCleef" and vc.level == 21 and type(vc.display) == "number", "VanCleef: name, level, display")

    -- Drops: chance from the data, kinds.
    local drops = L.Drops("boss", 639)
    local cape = find(drops, function(r) return r.item == 5193 end)
    check(cape and cape.chance == 30 and cape.kind == "boss" and cape.from == 639, "Cape of the Brotherhood 30% from VanCleef")
    local trash = L.Drops("trash", 36)
    check(#trash > 0 and trash[1].kind == "trash" and trash[1].from, "Deadmines trash drops")
    local seen = {}
    for _, r in ipairs(trash) do
        check(not seen[r.item], "trash item listed once")
        seen[r.item] = true
    end
    check(#L.Drops("instance", 36) >= #drops + #trash, "instance = bosses + trash")
    check(#L.Drops("boss", 999999) == 0 and #L.Drops("boss", nil) == 0, "unknown creature: no drops")

    -- Zones, rares with camps, world mobs.
    local westfall = L.Zone(1436)
    check(westfall and westfall.minLevel == 10 and westfall.maxLevel == 20, "Westfall 10-20")
    check(#L.Zones() >= 40, "zones listed")
    local rares = L.Rares(1411)
    local tusk = find(rares, function(c) return c.id == 5824 end)
    check(tusk and tusk.rare and tusk.zone == 1411 and #tusk.camps > 0, "Captain Flat Tusk in Durotar with camps")
    for _, camp in ipairs(tusk.camps) do check(camp.x >= 0 and camp.x <= 1 and camp.y >= 0 and camp.y <= 1, "camp on the map") end
    local mobs = 0
    for _, z in ipairs(L.Zones()) do mobs = mobs + #L.Mobs(z.id) end
    check(mobs > 50, "world mobs with notable drops (" .. mobs .. ")")

    -- Quests.
    local q = L.Quest(166)
    check(q and q.name == "The Defias Brotherhood" and q.instances[1] == 36, "quest 166 tied to the Deadmines")
    check(q.giver and q.giver.kind == "npc" and q.giver.zone == 1436 and q.giver.x and q.giver.name, "quest giver with coords")
    check(#q.choice == 3 and q.side == "A", "quest reward choices, Alliance")
    check(find(L.Quests(36), function(x) return x.id == 166 end), "Deadmines quests")
    check(#L.Quests(1436) > 0, "Westfall quests")

    -- Items: the generated row while the client has nothing.
    local it = L.Item(5193)
    check(it and it.name == "Cape of the Brotherhood" and it.slot == "INVTYPE_CLOAK" and it.quality == 3, "cape row")
    check(it.stats.agi == 6 and it.stats.sta == 3 and it.armor == 21 and it.statsSource == "generated" and not it.loaded, "cape stats (fallback)")
    local axe = L.Item(5191)
    check(axe and axe.damage and axe.damage.max > axe.damage.min and axe.speed > 1, "weapon damage and speed")
    check(L.Item(999999) == nil, "unknown item: nil")

    -- Sources: drops, quests, crafting (ProfessionData).
    local src = L.ItemSources(5193)
    check(src[1] and src[1].kind == "boss" and src[1].id == 639 and src[1].chance == 30 and src[1].instance == 36, "cape from VanCleef")
    local qsrc = L.ItemSources(6087)
    check(find(qsrc, function(s) return s.kind == "quest" and s.id == 166 and s.choice end), "quest reward source")
    local crafted
    for sid, r in pairs(ns.ProfessionData.recipes) do
        if r.creates == 2302 then crafted = sid end
    end
    check(crafted and find(L.ItemSources(2302), function(s) return s.kind == "crafted" and s.id == crafted end), "crafted source")
end

scenarios.loot_data_search = function()
    MOCK.mapNames[1436] = "Westfall"
    local ns = T.boot(16001)
    local L = ns.Loot
    local r = L.Search("vanclee")
    check(find(r, function(x) return x.kind == "boss" and x.id == 639 and x.sub == "The Deadmines" end), "boss by part of a name")
    r = L.Search("of the brotherhood", "item")
    check(find(r, function(x) return x.kind == "item" and x.id == 5193 end), "item by part of a name")
    for _, x in ipairs(r) do check(x.kind == "item", "kind filter") end
    r = L.Search("DEFIAS BROTH", "quests")
    check(find(r, function(x) return x.kind == "quest" and x.id == 166 end), "quest by part of a name, any case")
    r = L.Search("westf", "place")
    check(find(r, function(x) return x.kind == "zone" and x.id == 1436 end), "zone by part of a name")
    r = L.Search("deadm")
    check(r[1] and r[1].label:find("^Deadm"), "a name that starts with the text first")
    check(find(r, function(x) return x.kind == "instance" and x.id == 36 end), "instance by a word of its name")
    r = L.Search("the dead")
    check(r[1] and r[1].kind == "instance" and r[1].id == 36, "places before other kinds")
    check(#L.Search("") == 0 and #L.Search("   ") == 0 and #L.Search(nil) == 0, "empty search: nothing")
    check(#L.Search("a", nil, 5) == 5, "limit")
    check(#L.Search("deadm", "nonsense") == 0, "unknown kind: nothing")
end

scenarios.loot_data_shortname = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    check(L.ShortName("dm") == 36 and L.ShortName("VC") == 36, "dm / vc = Deadmines")
    check(L.ShortName("sfk") == 33 and L.ShortName("smgy") == 1891 and L.ShortName("smcath") == 1894, "sfk, smgy, smcath")
    check(L.ShortName("dme") == 4291 and L.ShortName("ubrs") == 2292 and L.ShortName("naxx") == 533, "dme, ubrs, naxx")
    check(L.ShortName("Shadowfang Keep") == 33 and L.ShortName("zul'farrak") == 209, "full names")
    check(L.ShortName("nowhere") == nil and L.ShortName("") == nil and L.ShortName(nil) == nil, "unknown word")
    for word, id in pairs(ns.LOOT_DATA.short) do check(L.Instance(id), "short name " .. word .. " has an instance") end
end

scenarios.loot_data_art = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    local art = L.Art(36)
    check(art[1] == "Interface\\EncounterJournal\\UI-EJ-DUNGEONBUTTON-Deadmines", "journal picture first")
    check(find(art, function(a) return type(a) == "number" end), "loading screen file id from the client tables")
    check(find(art, function(a) return a == "Interface\\LFGFrame\\UI-LFG-BACKGROUND-Deadmines" end), "group-finder background last")
    check(#L.Art(999999) == 0, "unknown instance: no art")
    local hot = L.Art(3065)
    check(#hot > 0 and find(hot, function(a) return type(a) == "number" end), "Forever dungeon: its own loading screen")
end

scenarios.loot_data_forever = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    for _, id in ipairs({ 3065, 2999, 2998, 2959 }) do
        local inst = L.Instance(id)
        check(inst and inst.forever and inst.kind == "dungeon" and inst.minLevel and inst.maxLevel, "Forever-only dungeon " .. id .. " (level band)")
        local bosses = L.Bosses(id)
        check(#bosses > 0, "its bosses from the client tables")
        for _, b in ipairs(bosses) do
            check(b.id < 0 and b.encounter and b.name ~= "", "boss by encounter id")
            for _, row in ipairs(L.Drops("boss", b.id)) do check(row.chance == nil, "no chance known") end
        end
        for _, row in ipairs(L.Drops("instance", id)) do check(row.chance == nil, "no chance known") end
    end
    check(L.Instance(3065).name == "The Hall of Thanes", "Hall of Thanes named")
    check(L.ShortName("thanes") == 3065, "Hall of Thanes short name")
end

-- The client's own answers win over the generated rows (item, instance name, zone name, quest title).
scenarios.loot_data_game_first = function()
    GetItemInfo = function(id)
        if id == 5193 then return "Cape of the Brotherhood (Forever)", "|Hitem:5193|h", 4, 26, 18 end
    end
    MOCK.items[5193] = { equipLoc = "INVTYPE_CLOAK", stats = { ITEM_MOD_AGILITY_SHORT = 7, RESISTANCE0_NAME = 25 } }
    C_Item.IsItemDataCachedByID = function(id) return id == 5193 end
    GetRealZoneText = function(map) if map == 36 then return "Die Todesminen" end end
    C_QuestLog = C_QuestLog or {}
    C_QuestLog.GetTitleForQuestID = function(id) if id == 166 then return "Die Defias-Bruderschaft" end end
    local ns = T.boot(16001)
    local L = ns.Loot
    local it = L.Item(5193)
    check(it.loaded and it.source == "game" and it.name == "Cape of the Brotherhood (Forever)", "client name wins")
    check(it.quality == 4 and it.reqLevel == 18 and it.itemLevel == 26, "client quality and levels")
    check(it.statsSource == "game" and it.stats.agi == 7 and it.armor == 25 and it.stats.sta == nil, "client stats win")
    local other = L.Item(5191)
    check(other and not other.loaded and other.statsSource == "generated", "an item the client lacks: generated row")
    check(L.Instance(36).name == "Die Todesminen" and L.Instance(36).nameSource == "game", "instance name from the client")
    check(L.Instance(1891).name == "Scarlet Monastery: Graveyard", "a wing keeps its own name")
    check(L.Zone(1429).name == "Elwynn Forest" and L.Zone(1429).nameSource == "game", "zone name from C_Map")
    check(L.Quest(166).name == "Die Defias-Bruderschaft", "quest title from the client")
    check(#L.Search("todesminen", "instance") == 1, "search uses the client's names")
end

-- A secret answer is unknown: the generated row stays.
scenarios.loot_data_secret = function()
    GetItemInfo = function(id) if id == 5191 then return MOCK.Secret("x"), nil, MOCK.Secret(4) end end
    GetRealZoneText = function() return MOCK.Secret("x") end
    local ns = T.boot(16001, { secrets = true })
    local L = ns.Loot
    check(L.Item(5191).name == "Cruel Barb" and not L.Item(5191).loaded, "secret item info is ignored")
    check(L.Instance(36).name == "The Deadmines", "secret zone text is ignored")
end

scenarios.loot_data_missing = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    ns.LOOT_DATA = nil
    ns.Data.Forget("loot")
    check(#L.Instances() == 0 and L.Instance(36) == nil and #L.Bosses(36) == 0, "no data: no instances")
    check(#L.Drops("boss", 639) == 0 and #L.Drops("trash", 36) == 0 and #L.Zones() == 0 and #L.Rares(1411) == 0, "no data: empty lists")
    check(L.Quest(166) == nil and #L.Quests(36) == 0 and L.ShortName("dm") == nil and #L.Search("dead") == 0, "no data: nothing found")
    check(#L.ItemSources(5193) == 0 and #L.Art(36) == 0, "no data: no sources, no art")
    local lines = {}
    L.ProbeData(function(fmt, ...) lines[#lines + 1] = string.format(fmt, ...) end)
    check(lines[1]:find("loot data: missing", 1, true), "probe says the data is missing")
end

scenarios.loot_data_era = function()
    local ns = T.boot(11509)
    local L = ns.Loot
    check(#L.Instances("dungeon") >= 29 and L.Instance(36), "Classic Era: instances")
    check(#L.Bosses(409) == 10 and #L.Drops("boss", 11502) > 0, "Classic Era: Molten Core")
    check(find(L.Search("ragnar"), function(x) return x.id == 11502 end), "Classic Era: search")
    local lines = {}
    L.ProbeData(function(fmt, ...) lines[#lines + 1] = string.format(fmt, ...) end)
    check(#lines >= 3 and lines[1]:find("loot data: loaded", 1, true), "probe lines")
    T.slash("probe")
    check(table.concat(TALODDB.lastProbe, " "):find("loot data: loaded", 1, true), "/talod probe reports the Loot data")
end

-- What the data costs: loading LootData.lua, the tables it makes, and the search index.
scenarios.loot_data_load_cost = function()
    local ns = T.boot(16001)
    local path = ADDON_DIR .. "/LootData.lua"
    collectgarbage("collect")
    -- This thread's CPU (os.clock is wall time on Windows).
    local function clock() return (TALOD_CPU_MS and TALOD_CPU_MS() / 1000 or os.clock()) end
    local kb0, t0 = collectgarbage("count"), clock()
    local chunk = assert(loadfile(path))
    local fresh = {}
    chunk(ADDON_NAME, fresh)
    local loadMs = (clock() - t0) * 1000
    collectgarbage("collect")
    local loadKb = collectgarbage("count") - kb0
    local tables = 0
    for _, v in pairs(fresh.LOOT_DATA) do
        if type(v) == "table" then for _ in pairs(v) do tables = tables + 1 end end
    end
    check(tables < 1000, "few table entries at load (" .. tables .. ")")
    chunk, fresh = nil, nil
    collectgarbage("collect")
    local kb1, t1 = collectgarbage("count"), clock()
    local idx = ns.Loot.SearchIndex()
    local indexMs = (clock() - t1) * 1000
    collectgarbage("collect")
    local indexKb = collectgarbage("count") - kb1
    check(idx.n > 5000, "index entries (" .. idx.n .. ")")
    print(string.format("LOOT COST load %.1f ms %.0f KB (%d table entries); index %.1f ms %.0f KB (%d entries)",
        loadMs, loadKb, tables, indexMs, indexKb, idx.n))
    -- A soft target (a machine-speed figure): printed, never asserted; the frame rule is gated elsewhere.
    if not (loadMs < 500 and indexMs < 2000) then print("soft target: load 500 ms, index 2000 ms") end
end

-- Broad shared tables (an instance's zone-wide drops, the world bosses' random blues) are not a
-- boss's own loot: they are the place's shared drops (kind "shared"), apart from the boss headings.
scenarios.loot_data_shared = function()
    local ns = T.boot(16001)
    local L, D = ns.Loot, ns.LOOT_DATA
    -- Rethilgore's only "drops" were Shadowfang Keep's zone drops.
    check(#L.Drops("boss", 3914) == 0, "Rethilgore: no own gear drops")
    local sfk = L.Drops("shared", 33)
    check(#sfk >= 5, "Shadowfang Keep's shared drops (" .. #sfk .. ")")
    for _, r in ipairs(sfk) do
        check(r.kind == "shared" and r.instance == 33 and r.place == 33 and r.chance and r.chance < 1, "shared row")
    end
    for _, b in ipairs(L.Bosses(33)) do
        for _, r in ipairs(L.Drops("creature", b.id)) do check(r.kind ~= "shared", "boss rows are their own loot") end
    end
    for _, r in ipairs(L.Drops("instance", 33)) do check(r.kind ~= "shared", "instance = bosses + trash only") end
    -- World bosses keep their own loot; the random blues and greens are shared.
    check(#L.Drops("boss", 10184) < 30 and #L.Drops("boss", 11583) < 30, "Onyxia and Nefarian: own loot only")
    check(#L.Drops("shared", 249) > 50, "Onyxia's Lair: the shared world-boss table")
    local azu = L.Drops("shared", 1447)
    check(#azu > 50 and azu[1].zone == 1447 and not azu[1].instance, "open world: shared drops by zone")
    -- An item only from a shared table: its sources are "shared" rows, after every own drop.
    local src = L.ItemSources(13000)
    local firstShared
    for i, s in ipairs(src) do
        if s.kind == "shared" then
            firstShared = firstShared or i
            check(s.name == "Shared drop" and (s.instance or s.zone) and s.place == s.id and s.chance, "shared source row")
        elseif s.kind ~= "world" then
            check(not firstShared, "shared sources come after every own drop (only the world-drop row follows)")
        end
    end
    check(firstShared and find(src, function(s) return s.kind == "shared" and s.instance == 249 end),
        "Staff of Hale Magefire: shared in Onyxia's Lair")
    -- The data: shared places exist, chances in range, never also an own drop of the same place.
    local own = {}
    for _, bucket in pairs(D.cre) do
        for rest in bucket:gmatch("\n%d+\t([^\n]*)") do
            local where, drops = rest:match("^[^\t]*\t[^\t]*\t[^\t]*\t[^\t]*\t([^\t]*)\t([^\t]*)")
            for item in (drops or ""):gmatch("(%d+):[%d%.]+:?%a?") do own[(where or "") .. ":" .. item] = true end
        end
    end
    local rows = 0
    for place, s in pairs(D.shared) do
        local key = (D.inst[place] and "i" or "z") .. place
        check(D.inst[place] or D.zone[place], "shared place " .. place .. " exists")
        for item, chance, side in s:gmatch("(%d+):([%d%.]+):?(%a?)") do
            check(side == "" or side == "A" or side == "H", "shared side " .. side)
            rows = rows + 1
            local c = tonumber(chance)
            check(c and c > 0 and c <= 100, "shared chance " .. chance)
            check(not own[key .. ":" .. item], "item " .. item .. " is not also an own drop of " .. key)
            local bucket = D.item[math.floor(tonumber(item) / 256)]
            check(bucket and bucket:find("\n" .. item .. "\t", 1, true), "shared item " .. item .. " has a row")
        end
    end
    check(rows > 0, "shared rows")
end

-- Quests are tied to an instance by their own quest-log zone, a giver or turn-in inside it, or the
-- hand list; never by where a generic item they ask for drops.
scenarios.loot_data_quest_links = function()
    local ns = T.boot(16001)
    local L, D = ns.Loot, ns.LOOT_DATA
    for _, qid in ipairs({ 166, 214, 2040 }) do
        check(L.Quest(qid) and L.Quest(qid).instances[1] == 36, "quest " .. qid .. " stays in the Deadmines")
    end
    for _, qid in ipairs({ 2948, 2950, 5124, 6031 }) do
        local q = L.Quest(qid)
        check(q and #q.instances == 0, "quest " .. qid .. " is not tied to instances by a generic item")
        check(not find(L.Quests(36), function(x) return x.id == qid end), "quest " .. qid .. " not under the Deadmines")
    end
    check(L.Quest(1101).instances[1] == 47, "hand list: The Crone of the Kraul in Razorfen Kraul")
    local orb = L.Quest(1740).instances
    check(#orb == 2 and find(orb, function(i) return i == 48 end) and find(orb, function(i) return i == 33 end), "hand list: two instances")
    for iid in pairs(D.iquest) do check(D.inst[iid], "quests of a known instance") end
    local wide = 0
    for _, bucket in pairs(D.quest) do
        for _, rest in bucket:gmatch("\n(%d+)\t([^\n]*)") do
            local f = {}
            for part in (rest .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = part end
            local n = 0
            for _ in (f[6] or ""):gmatch("i%d+") do n = n + 1 end
            if n > 4 then wide = wide + 1 end
        end
    end
    check(wide == 0, "no quest tied to more than four instances (" .. wide .. ")")
end

-- Stratholme: the main gate and the service entrance are two runs, each with its bosses and door.
scenarios.loot_data_stratholme = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    local live, ud = L.Instance(3291), L.Instance(3292)
    check(live and live.name == "Stratholme: Main Gate" and live.map == 329, "main gate")
    check(ud and ud.name == "Stratholme: Service Entrance" and ud.map == 329, "service entrance")
    check(#L.InstancesOnMap(329) == 2 and L.Instance(329) == nil, "two wings, no whole-map entry")
    check(live.entrance and ud.entrance and live.entrance.zone == 1423 and ud.entrance.zone == 1423, "both doors in Eastern Plaguelands")
    local dx, dy = live.entrance.x - ud.entrance.x, live.entrance.y - ud.entrance.y
    check(dx * dx + dy * dy > 0.0025, "two different doors")
    check(find(L.Bosses(3291), function(b) return b.name == "Balnazzar" end), "Balnazzar on the main gate side")
    check(find(L.Bosses(3292), function(b) return b.name == "Baron Rivendare" end), "the Baron at the service entrance")
    local seen = {}
    for _, b in ipairs(L.Bosses(3291)) do seen[b.id] = true end
    for _, b in ipairs(L.Bosses(3292)) do check(not seen[b.id], "a boss is on one side only") end
    check(#L.Drops("trash", 3291) > 0 and #L.Drops("trash", 3292) > 0, "trash on both sides")
    check(L.ShortName("stratlive") == 3291 and L.ShortName("stratud") == 3292, "stratlive / stratud")
    check(L.Quest(6163).instances[1] == 3292 and #L.Quest(6163).instances == 1, "Ramstein: the service entrance")
end

-- Short names: umbrella words, full names with spaces.
scenarios.loot_data_umbrella = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    local function wings(word, first, n)
        local id, list = L.ShortName(word)
        check(id == first and type(list) == "table" and #list == n and list[1] == first, word .. " -> " .. tostring(id) .. " + " .. n)
        return list or {}
    end
    wings("sm", 1891, 4)
    wings("Scarlet", 1891, 4)
    wings("Scarlet Monastery", 1891, 4)
    wings("diremaul", 4291, 3)
    wings("Dire Maul", 4291, 3)
    wings("brs", 2291, 2)
    wings("Blackrock Spire", 2291, 2)
    local brm = wings("blackrock", 230, 5)
    check(find(brm, function(i) return i == 409 end) and find(brm, function(i) return i == 469 end), "Blackrock Mountain: MC and BWL too")
    wings("strat", 3291, 2)
    wings("Stratholme", 3291, 2)
    check(L.ShortName("dm") == 36 and select(2, L.ShortName("dm")) == nil, "dm stays the Deadmines")
    check(L.ShortName("molten core") == 409 and L.ShortName("  MC ") == 409, "molten core")
    check(L.ShortName("blackrock depths") == 230 and L.ShortName("Upper Blackrock Spire") == 2292, "blackrock depths, a wing by name")
    check(L.ShortName("the deadmines") == 36 and L.ShortName("deadmines") == 36 and L.ShortName("Stockade") == 34, "with or without 'the'")
    check(L.ShortName("scarlet monastery: library") == 1892, "a wing's full name")
    check(L.ShortName("   ") == nil and L.ShortName("dire") == nil, "nothing for blanks or half a name")
    local d = ns.LOOT_DATA
    for word, list in pairs(d.group) do
        check(d.short[word] == nil, word .. " is not also a short name")
        for id in list:gmatch("%d+") do check(L.Instance(tonumber(id)), word .. ": instance " .. id) end
    end
end

-- Quest rewards: kind "quest", no chance, guaranteed.
scenarios.loot_data_quest_rewards = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    local rows = L.Drops("quest", 166)
    check(#rows == 3, "three rewards to pick from (" .. #rows .. ")")
    for _, r in ipairs(rows) do
        check(r.kind == "quest" and r.chance == nil and r.guaranteed and r.quest == 166 and r.choice, "quest reward row")
    end
    local all = L.Drops("quests", 36)
    check(find(all, function(r) return r.item == 6087 and r.kind == "quest" and r.guaranteed end), "the Deadmines' quest rewards")
    local seen = {}
    for _, r in ipairs(all) do
        check(not seen[r.item], "each reward once")
        seen[r.item] = true
    end
    local src = find(L.ItemSources(6087), function(s) return s.kind == "quest" end)
    check(src and src.chance == nil and src.guaranteed, "quest source: guaranteed, no chance")
    check(#L.Drops("quest", 999999) == 0, "unknown quest: no rows")
end

-- Level band and size from the group finder where the client answers; generated otherwise.
scenarios.loot_data_lfg_band = function()
    GetLFGDungeonInfo = function(id)
        if id == 5 then return "Deadmines", 1, 0, 15, 25, 20, 18, 23, 0, 0, "", 1, 5 end
        if id == 27 then return "Sunken Temple", 1, 0, 0, 0, 0, 1, 60, 0, 0, "", 1, 0 end
    end
    local ns = T.boot(16001)
    local L = ns.Loot
    local dm = L.Instance(36)
    check(dm.minLevel == 18 and dm.maxLevel == 23 and dm.levelSource == "game", "Deadmines band from the client")
    check(dm.size == 5 and dm.sizeSource == "game", "Deadmines size from the client")
    local st = L.Instance(109)
    check(st.minLevel == 50 and st.maxLevel == 56 and st.levelSource == "generated", "a band that is no band: generated")
    check(st.sizeSource == "generated", "no size: generated")
    check(L.Instance(1891).lfg == nil and L.Instance(1891).levelSource == "generated", "a wing never asks")
    local lines = {}
    L.ProbeData(function(fmt, ...) lines[#lines + 1] = string.format(fmt, ...) end)
    check(find(lines, function(l) return l:find("group finder", 1, true) and l:find("Sunken Temple", 1, true) end), "probe: group finder")
end

-- Classic Era: the group-finder ids are Forever's, so the generated band.
scenarios.loot_data_lfg_era = function()
    GetLFGDungeonInfo = function() return "x", 1, 0, 15, 25, 20, 18, 23, 0, 0, "", 1, 5 end
    local ns = T.boot(11509)
    local dm = ns.Loot.Instance(36)
    check(dm.minLevel == 17 and dm.levelSource == "generated" and dm.sizeSource == "generated", "Classic Era: generated band")
end
