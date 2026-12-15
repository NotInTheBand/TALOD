-- Loot audit fixes (Release A): faction loot (team conditions kept with a
-- side, each side's own chance; which side shows decided from the game),
-- For you never lists gear the game says you cannot use, wishlist alerts
-- (one combined line per window / roll burst, the player's alert switches),
-- "You saw it drop" unknown while nothing can be counted, random world drops
-- and vendors as sources, and the lootSeen cleanup archiving every record
-- before it changes.
local scenarios, T = ...
local check = T.check

local function boot(iface, opts)
    local ns = T.boot(iface, opts)
    check(ns.LootUI and ns.Loot and ns.LOOT_DATA, "Loot page and data loaded")
    return ns, ns.LootUI
end
local function find(list, fn) for _, v in ipairs(list or {}) do if fn(v) then return v end end end
local function click(b, button) b:Fire("OnClick", button or "LeftButton") end
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function printedCount(pattern)
    local n = 0
    for _, l in ipairs(MOCK.prints) do if plain(l):find(pattern, 1, true) then n = n + 1 end end
    return n
end

local function asPlayer(faction, class)
    MOCK.units.player.faction = faction
    MOCK.class = class
end

local function rowOf(rows, item, side)
    return find(rows, function(r) return r.item == item and r.side == side end)
end

-- The item ids of the drop rows a scroller shows.
local function shownItems(scroll)
    local out = {}
    for _, e in ipairs(scroll:Entries("drop")) do out[e.data.item] = e.data end
    return out
end

---------------------------------------------------------------------------
-- 1. Faction loot: kept, tagged, each side's chance; shown by faction / class
---------------------------------------------------------------------------
scenarios.loot_audit_faction_data = function()
    local ns = boot(16001)
    local L = ns.Loot
    -- Lucifron (12118): his boots group is equal-chance; each faction rolls 4 rows -> 25 % each.
    local luc = L.Drops("creature", 12118)
    check(rowOf(luc, 16800, nil) and rowOf(luc, 16800, nil).chance == 25, "Arcanist Boots 25 % for both factions")
    check(rowOf(luc, 16829, nil) and rowOf(luc, 16829, nil).chance == 25, "Cenarion Boots 25 %")
    check(rowOf(luc, 16859, "A") and rowOf(luc, 16859, "A").chance == 25, "Lawbringer Boots: Alliance loot, 25 %")
    check(rowOf(luc, 16837, "H") and rowOf(luc, 16837, "H").chance == 25, "Earthfury Boots: Horde loot, 25 %")
    -- Ragnaros (11502): the T2 legs table is rolled twice over 8 rows per faction: 1 - (7/8)^2 = 23.4 %.
    local rag = L.Drops("creature", 11502)
    check(rowOf(rag, 16901, nil) and rowOf(rag, 16901, nil).chance == 23.4, "Stormrage Legguards 23.4 %")
    check(rowOf(rag, 16954, "A") and rowOf(rag, 16954, "A").chance == 23.4, "Judgement Legplates: Alliance, 23.4 %")
    check(rowOf(rag, 16946, "H") and rowOf(rag, 16946, "H").chance == 23.4, "Legplates of Ten Storms: Horde, 23.4 %")
    -- The once-missing gear has rows and sources.
    for _, id in ipairs({ 16954, 16955, 16855, 16843, 16946, 16859, 16837, 21606, 21475 }) do
        local it = L.Item(id)
        check(it and it.statsSource == "generated", "item " .. id .. " in the data")
        check(#L.ItemSources(id) > 0, "item " .. id .. " has a source")
    end
    local src = find(L.ItemSources(16954), function(s) return s.id == 11502 end)
    check(src and src.side == "A" and src.chance == 23.4, "ItemSources carries the side and its chance")
    check(L.DropChance(11502, 16954, "A") == 23.4 and select(2, L.DropChance(11502, 16954)) == "A", "DropChance: chance and side")
    -- Search finds Paladin tier.
    check(find(L.Search("Judgement Legplates", "items"), function(r) return r.id == 16954 end), "search finds Judgement Legplates")
end

scenarios.loot_audit_faction_shown = function()
    local ns, UI = boot(16001, { playerLevel = 60 })
    local L = ns.Loot
    -- Faction unknown: both sides (unknown is never hidden).
    asPlayer(nil, "WARRIOR")
    check(L.SideShown("A") and L.SideShown("H") and L.BothSidesWhy() == "unknown", "unknown faction: both")
    -- An Alliance warrior: Alliance rows only.
    asPlayer("Alliance", "WARRIOR")
    check(L.MySide() == "A" and L.SideShown("A") and not L.SideShown("H") and L.SideShown(nil), "Alliance: own side")
    UI.ShowPage("journal", nil, { instance = 409 })
    local v = UI.Views().instance
    local items = shownItems(v.scroll)
    check(items[16859] and not items[16837], "Journal: Lawbringer Boots shown, Earthfury Boots not")
    -- The row says whose loot it is.
    local r = find(v.scroll:Used("drop"), function(row) return row.itemId == 16859 end)
    if r then check(r.tagPool[1] and r.tagPool[1]:GetText() == "Alliance", "tagged Alliance (a plain tag)") end
    -- The item detail: the other faction's source is said, not listed.
    local rows = UI.SourceRows(16837)
    check(find(rows, function(x) return plain(x.text):find("other faction", 1, true) end), "other faction's item: said")
    -- Both factions (page option) shows them.
    L.PageOption("sides", true)   -- the title bar's faction dropdown: Both factions
    UI.Refresh()
    check(L.BothSidesWhy() == "picked", "Both factions picked")
    items = shownItems(v.scroll)
    check(items[16859] and items[16837], "Both factions: both boots")
    L.PageOption("sides", false)
    UI.Refresh()
    -- A Horde paladin (WoW Forever has them): the Alliance's Paladin tier shows, unasked.
    asPlayer("Horde", "PALADIN")
    check(L.BothSidesWhy() == "class" and L.SideShown("A"), "Horde paladin: Alliance loot shown")
    UI.Refresh()
    items = shownItems(UI.Views().instance.scroll)
    check(items[16859] and items[16837], "Horde paladin: Lawbringer and Earthfury")
    -- An Alliance shaman likewise; a Horde shaman sees Horde rows only.
    asPlayer("Alliance", "SHAMAN")
    check(L.SideShown("H"), "Alliance shaman: Horde loot shown")
    asPlayer("Horde", "SHAMAN")
    check(L.SideShown("H") and not L.SideShown("A"), "Horde shaman: own side only")
    -- For you follows the same rule.
    asPlayer("Horde", "WARRIOR")
    local cands = UI.Candidates(60, "raid", "all")
    check(not find(cands, function(c) return c.item == 16859 end), "For you (Horde warrior): no Alliance-only boots")
    -- Earthfury Boots are Horde loot but shaman-only: in the data, never for a warrior.
    check(find(cands, function(c) return c.item == 16837 end), "For you data (Horde warrior): Horde boots are a candidate")
    check(L.Usable(16837) == false, "For you (Horde warrior): shaman-only Earthfury Boots are not for you")
    asPlayer("Horde", "SHAMAN")
    check(L.Usable(16837) ~= false, "For you (Horde shaman): Earthfury Boots")
end

---------------------------------------------------------------------------
-- 2. For you: never gear the game says you cannot use
---------------------------------------------------------------------------
scenarios.loot_audit_foryou_usable = function()
    local ns, UI = boot(16001, { playerLevel = 20 })
    local L = ns.Loot
    asPlayer("Alliance", "MAGE")
    local known = { [9078] = true, [227] = true, [1180] = true, [5009] = true }   -- Cloth, Staves, Daggers, Wands
    IsPlayerSpell = function(id) return known[id] == true end
    local cands = UI.Candidates(20, "all", "all")
    local unusable = 0
    for _, c in ipairs(cands) do if L.Usable(c.item) == false then unusable = unusable + 1 end end
    check(unusable > 0, "the level-20 candidates hold gear a mage cannot use (" .. unusable .. ")")
    -- No gain known yet: with the simulator, Next upgrades shows the empty line (never
    -- unknowns picked by chance); without it (Release A), the estimate list.
    UI.ShowPage("foryou", "Overview")
    local v = UI.Views().overview
    for _ = 1, 400 do MOCK.Tick(0.05) end
    UI.Refresh()
    MOCK.Tick(0.05)
    check(#v.scroll:Entries("drop") == 0 and v.empty:IsShown(), "Release B, nothing known: the empty line")
    local sim = ns.Sim
    ns.Sim = nil
    UI.Refresh()
    MOCK.Tick(0.05)
    local n = 0
    for _, e in ipairs(v.scroll:Entries("drop")) do
        n = n + 1
        check(L.Usable(e.data.item) ~= false, "Next upgrades: usable or unknown (" .. e.data.item .. ")")
    end
    ns.Sim = sim
    check(n == 3, "three next upgrades (the estimate list, Release A)")
    -- All upgrades follows "Usable by me", like the Journal and Open world.
    UI.ShowPage("foryou", "All upgrades")
    local up = UI.Views().upgrades
    local all = #up.list.items
    click(UI.Frame().usableBtn)
    check(UI.UsableOnly(), "Only what I can use on (title bar, All upgrades)")
    local left = #up.list.items
    check(left < all, "unusable rows hidden: " .. left .. " of " .. all)
    check(plain(up.note:GetText()):find("you cannot use hidden", 1, true), "the note says how many")
    -- A weapon skill trained now shows at once (proficiency key in the list key).
    local before = left
    known[201] = true                 -- One-Handed Swords
    UI.Refresh()
    check(#up.list.items > before, "a trained skill shows more at once")
    click(UI.Frame().usableBtn)
    -- A client that does not answer: nothing hidden (unknown stays).
    IsPlayerSpell = function() return false end
    ns.Sim = nil
    UI.ShowPage("foryou", "Overview")
    MOCK.Tick(0.05)
    check(#UI.Views().overview.scroll:Entries("drop") == 3, "unknown proficiencies: still three (the estimate list)")
    ns.Sim = sim
end

---------------------------------------------------------------------------
-- 3 + 4. Wishlist alerts: one combined line; the player's alert switches
---------------------------------------------------------------------------
local function openLoot(slots)
    MOCK.loot = {}
    for i, s in ipairs(slots) do MOCK.loot[i] = { s.id, s.name, 1 } end
    GetLootSlotInfo = function(slot)
        local s = slots[slot]
        if not s then return nil end
        return 134000, s.name, 1, nil, 3, false
    end
    GetLootSourceInfo = function(slot)
        local s = slots[slot]
        if not s then return nil end
        return "Creature-0-4372-0-1-" .. s.npc .. "-" .. (s.spawn or "0000AB"), 1
    end
    MOCK.FireEvent("LOOT_READY", false)
    MOCK.FireEvent("LOOT_OPENED", false)
end
local function closeLoot()
    MOCK.loot = nil
    MOCK.FireEvent("LOOT_CLOSED")
end

scenarios.loot_audit_wish_two = function()
    local ns = boot(16001)
    local L = ns.Loot
    L.SetWish(5193, true)
    L.SetWish(5202, true)
    T.resetOutput()
    openLoot({ { id = 5193, name = "Cape of the Brotherhood", npc = 639 }, { id = 5202, name = "Corsair's Overshirt", npc = 639 } })
    local text = plain(T.alertText())
    check(text:find("Cape of the Brotherhood", 1, true) and text:find("Corsair's Overshirt", 1, true), "one line names both: " .. text)
    check(printedCount("wishlist items dropped") == 1, "one chat line for both")
    check(#MOCK.sounds == 1, "one sound")
    closeLoot()
    -- Per item: the same items again at once say nothing; a third item still does.
    T.resetOutput()
    L.SetWish(5191, true)
    openLoot({ { id = 5193, name = "Cape of the Brotherhood", npc = 639, spawn = "0000AC" },
        { id = 5191, name = "Cruel Barb", npc = 639, spawn = "0000AC" } })
    check(printedCount("Cruel Barb") == 1 and printedCount("Cape of the Brotherhood") == 0, "per item, not global")
    closeLoot()
    -- Two rolls that start together: one line.
    MOCK.time = MOCK.time + 300
    T.resetOutput()
    GetLootRollItemLink = function(id)
        if id == 1 then return MOCK.ItemLink(5193, "Cape of the Brotherhood") end
        if id == 2 then return MOCK.ItemLink(5202, "Corsair's Overshirt") end
    end
    MOCK.FireEvent("START_LOOT_ROLL", 1, 60)
    MOCK.FireEvent("START_LOOT_ROLL", 2, 60)
    MOCK.RunTimers()
    check(printedCount("up for a roll") == 1 and printedCount("Corsair's Overshirt") == 1, "two rolls: one line naming both")
end

scenarios.loot_audit_wish_settings = function()
    local ns = boot(16001)
    local L = ns.Loot
    L.SetWish(5193, true)
    local function fire()
        L.ResetAlerts()
        T.resetOutput()
        if ns.Alerts.Hide then ns.Alerts.Hide() end
        if TALODAlertText then TALODAlertText:Hide() end
        return L.WishAlert(5193, MOCK.ItemLink(5193, "Cape of the Brotherhood"), "loot")
    end
    local function centre() return T.alertText() and TALODAlertText:IsShown() end
    TALODDB.alertsEnabled = false
    check(not fire() and #MOCK.sounds == 0 and printedCount("wishlist") == 0, "alerts muted: nothing")
    TALODDB.alertsEnabled = true
    TALODDB.alertChat = false
    check(fire() and printedCount("wishlist") == 0 and #MOCK.sounds == 1, "chat lines off: no chat line, sound kept")
    TALODDB.alertChat = true
    TALODDB.alertSound = false
    check(fire() and #MOCK.sounds == 0 and printedCount("wishlist") == 1, "sound off: no sound")
    TALODDB.alertSound = true
    TALODDB.alertCenterText = false
    check(fire() and not centre() and #MOCK.sounds == 1 and printedCount("wishlist") == 1, "center text off: sound and chat only")
    TALODDB.alertCenterText = true
    check(fire() and centre(), "all on: center line")
end

---------------------------------------------------------------------------
-- 5. "You saw it drop": ? while nothing can be counted
---------------------------------------------------------------------------
scenarios.loot_audit_seen_unknown = function()
    local ns, UI = boot(16001)
    local L = ns.Loot
    TALODDB.lootRecordDrops = false
    UI.ShowItem(5193)
    local facts = plain(UI.Frame().pane.facts:GetText())
    check(facts:find("You saw it drop: ? ", 1, true) and facts:find("recording off", 1, true), "recording off: ? " .. facts)
    check(L.Seen(5193) == 0, "Loot.Seen keeps its number")
    TALODDB.lootRecordDrops = true
    UI.ShowItem(5193)
    facts = plain(UI.Frame().pane.facts:GetText())
    check(facts:find("You saw it drop: ?", 1, true), "no window read yet: ?")
    openLoot({ { id = 5194, name = "Taskmaster Axe", npc = 639 } })
    closeLoot()
    UI.ShowItem(5193)
    facts = plain(UI.Frame().pane.facts:GetText())
    check(facts:find("You saw it drop: 0 times", 1, true), "recording works: a real 0")
end

---------------------------------------------------------------------------
-- 6. Random world drops and vendors as sources
---------------------------------------------------------------------------
scenarios.loot_audit_world_vendor = function()
    local ns, UI = boot(16001)
    local L, D = ns.Loot, ns.LOOT_DATA
    -- Libram of Fervor: an Alliance world drop of level 56-62 mobs.
    local w = L.WorldDrop(23203)
    check(w and w.minLevel <= 56 and w.maxLevel >= 61 and w.side == "A", "Libram of Fervor: world drop, Alliance")
    check(L.WorldDrop(5193) == nil, "a boss drop is no world drop")
    local src = find(L.ItemSources(23203), function(s) return s.kind == "world" end)
    check(src and src.side == "A", "ItemSources: the world row")
    asPlayer("Alliance", "PALADIN")
    local rows = UI.SourceRows(23203)
    check(plain(rows[1].text):find("Random world drop", 1, true) and plain(rows[1].text):find("mobs level", 1, true),
        "item detail: Random world drop with its band")
    -- An item that is only a world drop, not in the item rows: the row still shows.
    local only
    for id in D.world:gmatch(",(%d+):") do
        id = tonumber(id)
        local b = D.item[math.floor(id / 256)]
        if not (b and b:find("\n" .. id .. "\t", 1, true)) then only = id break end
    end
    check(only and plain(UI.SourceRows(only)[1].text):find("Random world drop", 1, true), "world-only item: Random world drop")
    -- Vendors: a "v<cid>" source names the vendor and its zone.
    local vend, vitem
    for _, bucket in pairs(D.item) do
        for iid, rest in bucket:gmatch("\n(%d+)\t([^\n]*)") do
            local cid = (rest:match("\t([^\t]*)$") or ""):match("v(%d+)")
            if cid then vend, vitem = tonumber(cid), tonumber(iid) break end
        end
        if vend then break end
    end
    check(vend, "the data has vendor gear")
    local vs = find(L.ItemSources(vitem), function(s) return s.kind == "vendor" end)
    check(vs and vs.id == vend and vs.name and vs.zone, "ItemSources: the vendor and its zone")
    check(find(UI.SourceRows(vitem), function(r) return r.label == "Vendor" end), "item detail: Vendor row")
end

---------------------------------------------------------------------------
-- 8. lootSeen cleanup: every record archived before it changes; never lost
---------------------------------------------------------------------------
scenarios.loot_audit_seen_archive = function()
    local ns = boot(16001)
    local L = ns.Loot
    local P = ns.Store.PackList
    local now = time()
    TALODDB.lootSeen = {
        kills = { [639] = P({ 5, now - 400 * 86400, now - 400 * 86400, "A-B" }, 4, "|"),
            [645] = P({ 2, now, now, "A-B" }, 4, "|"),
            [646] = { "not a record" } },
        items = { [5193] = P({ "639:3,645:1", "A-B" }, 2, "|") },
    }
    local original = TALODDB.lootSeen.items[5193]
    local kept = {}
    local n = L.DropOldSeen(now - 365 * 86400, true, function(key, value) kept[key] = value end)
    check(n == 1, "the old creature goes; the unreadable record stays (unknown is kept): " .. n)
    check(kept["item:5193"] == original, "the item record is archived whole before it is rewritten")
    check(kept["kill:639"], "the kill record archived")
    local total, by = L.Seen(5193)
    check(total == 1 and by[645] == 1 and not by[639], "the item keeps the other creature's count")
    -- An unreadable record is unknown, not old: it stays where it is.
    check(kept["kill:646"] == nil and type(TALODDB.lootSeen.kills[646]) == "table", "the unreadable record stays")
end
