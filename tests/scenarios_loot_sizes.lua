-- Loot instance data: group sizes from the client's MapDifficulty (never the old raid-group cap of 10),
-- the group finder's size trusted only when plausible and, for a dungeon, only when the data agrees,
-- the Forever dungeons' level bands (start level from the client, top from announcements), the five
-- Forever dungeons the data lacked, and "?" for a size nobody knows.
local scenarios, T = ...
local check = T.check

-- Rows whose size was Map.MaxPlayers (10, Sunken Temple 20) and is MapDifficulty's 5 now.
local FIVE = { 33, 34, 36, 43, 47, 48, 70, 90, 109, 129, 209, 349, 389, 1891, 1892, 1893, 1894 }
-- Dungeons whose source says 10: Upper Blackrock Spire (hand value, one map with Lower Spire).
local TEN_BY_SOURCE = { [2292] = true }
local NEW = {
    [2970] = { "The Drowned City", 35, 40, 3270, "drowned" },
    [3039] = { "Krol'dok Stronghold", 40, 45, 3275, "kroldok" },
    [2994] = { "Alcaz Prison", 48, 53, 3269, "alcaz" },
    [2974] = { "Blackmaw Hold", 55, 60, 3268, "blackmaw" },
    [3001] = { "The Shaper's Terrace", 60, 60, 3267, "shaper" },
}
local LEVEL_FIXED = { [3065] = { 13, 18, 3273 }, [2999] = { 15, 20, 3272 }, [2998] = { 26, 31, 3274 }, [2959] = { 28, 33, 3271 } }

scenarios.loot_sizes_no_ten = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    for _, inst in ipairs(L.Instances("dungeon")) do
        if inst.size == 10 then
            check(TEN_BY_SOURCE[inst.id], "dungeon " .. inst.id .. " (" .. inst.name .. ") says 10 players without a source")
        end
        check(inst.size == nil or inst.size == 5 or inst.size == 10, "dungeon " .. inst.id .. " size " .. tostring(inst.size))
    end
    for _, id in ipairs(FIVE) do
        local inst = L.Instance(id)
        check(inst and inst.size == 5 and inst.sizeSource == "generated", "row " .. id .. " is 5 players")
    end
    check(L.Instance(2291).size == 5, "Lower Blackrock Spire: 5 (hand value, shared map)")
    check(L.Instance(2292).size == 10, "Upper Blackrock Spire: 10 (hand value, shared map)")
    for id, n in pairs({ [230] = 5, [289] = 5, [3291] = 5, [4291] = 5, [249] = 40, [409] = 40, [309] = 20, [509] = 20, [533] = 40 }) do
        check(L.Instance(id).size == n, "unchanged row " .. id .. " = " .. n)
    end
end

scenarios.loot_sizes_forever_levels = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    for id, want in pairs(LEVEL_FIXED) do
        local inst = L.Instance(id)
        check(inst.minLevel == want[1] and inst.maxLevel == want[2], "Forever dungeon " .. id .. " band " .. want[1] .. "-" .. want[2])
        check(inst.lfg == want[3], "Forever dungeon " .. id .. " asks the group finder (" .. want[3] .. ")")
        check(inst.maxLevelConfidence == "medium" and inst.levelSource == "generated", "its top is medium confidence")
        check(inst.size == 5 and #L.Bosses(id) > 0, "its size and bosses kept")
    end
end

-- The client's answer wins over the band, and clears the medium mark.
scenarios.loot_sizes_forever_levels_game = function()
    GetLFGDungeonInfo = function(id)
        if id == 3273 then return "Hall of Thanes", 1, 0, 13, 17, 13, 13, 17, 0, 0, "", 1, 5 end
    end
    local ns = T.boot(16001)
    local hot = ns.Loot.Instance(3065)
    check(hot.minLevel == 13 and hot.maxLevel == 17 and hot.levelSource == "game" and hot.maxLevelConfidence == nil,
        "Hall of Thanes band from the client")
end

scenarios.loot_sizes_new_forever = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    for id, want in pairs(NEW) do
        local inst = L.Instance(id)
        check(inst and inst.name == want[1] and inst.kind == "dungeon" and inst.forever, "new Forever dungeon " .. want[1])
        check(inst.minLevel == want[2] and inst.maxLevel == want[3] and inst.maxLevelConfidence == "medium", want[1] .. " band")
        check(inst.lfg == want[4], want[1] .. " group finder id")
        check(L.ShortName(want[5]) == id, want[1] .. " short name")
        check(inst.size == nil and L.SizeText(inst) == "?", want[1] .. ": size unknown shows ?")
        check(#L.Bosses(id) == 0 and #L.Drops("instance", id) == 0, want[1] .. ": no invented bosses or drops")
    end
    check(#L.Instances("dungeon") >= 33, "every dungeon listed")
end

-- The group finder may say 10 for a 5-player dungeon: the data's 5 wins; plausible answers only.
scenarios.loot_sizes_lfg_override = function()
    GetLFGDungeonInfo = function(id)
        if id == 5 then return "Deadmines", 1, 0, 15, 25, 20, 18, 23, 0, 0, "", 1, 10 end    -- says 10
        if id == 1 then return "Wailing Caverns", 1, 0, 15, 25, 0, 0, 0, 0, 0, "", 1, 7 end   -- not a size
        if id == 3 then return "Ragefire Chasm", 1, 0, 13, 18, 0, 0, 0, 0, 0, "", 1, "5" end -- not a number
        if id == 47 then return "Molten Core", 2, 0, 60, 60, 0, 0, 0, 0, 0, "", 9, 40 end
        if id == 41 then return "Zul'Gurub", 2, 0, 60, 60, 0, 0, 0, 0, 0, "", 148, 10 end     -- a raid: the game wins
        if id == 3270 then return "The Drowned City", 1, 0, 35, 40, 0, 0, 0, 0, 0, "", 1, 5 end
        if id == 3269 then return "Alcaz Prison", 1, 0, 48, 53, 0, 0, 0, 0, 0, "", 1, 60 end  -- not a size
    end
    local ns = T.boot(16001)
    local L = ns.Loot
    local dm = L.Instance(36)
    check(dm.size == 5 and dm.sizeSource == "generated" and dm.sizeGame == 10 and dm.sizeConflict, "Deadmines: 10 from the game, 5 shown")
    check(L.SizeText(dm) == "5", "Deadmines shows 5")
    local wc = L.Instance(43)
    check(wc.size == 5 and wc.sizeSource == "generated" and wc.sizeGame == nil, "implausible 7 ignored")
    check(L.Instance(389).size == 5 and L.Instance(389).sizeGame == nil, "a string is not a size")
    local mc = L.Instance(409)
    check(mc.size == 40 and mc.sizeSource == "game", "Molten Core: game agrees")
    local zg = L.Instance(309)
    check(zg.size == 10 and zg.sizeSource == "game" and not zg.sizeConflict, "a raid takes the game's answer")
    local dc = L.Instance(2970)
    check(dc.size == 5 and dc.sizeSource == "game" and L.SizeText(dc) == "5", "unknown in data: the game's 5")
    local ap = L.Instance(2994)
    check(ap.size == nil and L.SizeText(ap) == "?", "neither known: ?")
    check(L.SizeText(nil) == "?", "no instance: ?")
end

-- Classic Era never asks (the ids are Forever's): data only.
scenarios.loot_sizes_era = function()
    GetLFGDungeonInfo = function() return "x", 1, 0, 15, 25, 20, 18, 23, 0, 0, "", 1, 10 end
    local ns = T.boot(11509)
    local dm = ns.Loot.Instance(36)
    check(dm.size == 5 and dm.sizeSource == "generated" and dm.sizeGame == nil, "Classic Era: data size")
end
