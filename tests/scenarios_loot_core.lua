-- Loot core (Loot.lua and its hooks in the existing files): stores and their
-- checks, the wishlist, drops you saw, the wishlist alert, tooltip lines,
-- waypoints, the item menu, the accent colour, commands, key bindings, and a
-- /reload before the restart that loads the new files.
local scenarios, T = ...
local check, boot, slash, printed = T.check, T.boot, T.slash, T.printed

local function plain(text) return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- Items the game "has loaded": GetItemInfo by id, link or name.
local ITEMS = { [7719] = "Raging Berserker's Helm", [7717] = "Ravager", [1155] = "Rod of the Sleepwalker" }
local function gameItems()
    GetItemInfo = function(v)
        local id = tonumber(v) or (type(v) == "string" and tonumber(v:match("item:(%d+)")))
        if not id and type(v) == "string" then
            for i, name in pairs(ITEMS) do if name == v then id = i end end
        end
        local name = id and ITEMS[id]
        if not name then return nil end
        return name, MOCK.ItemLink(id, name), 3
    end
    C_Item.GetItemNameByID = function(id) return ITEMS[id] end
end

local function corpse(npc, spawn) return "Creature-0-4372-0-1-" .. npc .. "-" .. (spawn or "0000AB") end

-- A loot window: slots { { id, name, quality, sources = { guid, ... } } }.
local function openLoot(slots, fishing, noSources)
    MOCK.loot = { fishing = fishing }
    for i, s in ipairs(slots) do MOCK.loot[i] = { s.id, s.name or ITEMS[s.id] or ("Item " .. s.id), 1 } end
    GetLootSlotInfo = function(slot)
        local s = slots[slot]
        if not s then return nil end
        return 134000, s.name or "x", 1, nil, s.quality or 3, false
    end
    GetLootSourceInfo = not noSources and function(slot)
        local s = slots[slot]
        if not s then return nil end
        local out = {}
        for _, g in ipairs(s.sources or {}) do out[#out + 1] = g out[#out + 1] = 1 end
        return unpack(out)
    end or nil
    MOCK.FireEvent("LOOT_READY", false)
    MOCK.FireEvent("LOOT_OPENED", false)
end

local function closeLoot()
    MOCK.loot = nil
    MOCK.FireEvent("LOOT_CLOSED")
end

-- A fake tooltip that records its lines.
local function Recorder()
    local r = { lines = {} }
    function r:SetText(t) self.lines[#self.lines + 1] = { kind = "title", text = t } end
    function r:AddLine(t, cr, cg, cb) self.lines[#self.lines + 1] = { kind = "line", text = t } end
    function r:AddDoubleLine(l, v) self.lines[#self.lines + 1] = { kind = "pair", text = l, value = v } end
    function r:Show() self.shown = true end
    return r
end

---------------------------------------------------------------------------
-- Stores (plan test 13)
---------------------------------------------------------------------------
scenarios.loot_core_store_check = function()
    local good = "n2|n1700000000|n1700000100|n1"
    local ns = boot(16001, { db = {
        loot = {
            ["Tester-Mockrealm"] = { wish = { [7719] = { at = 1700000000, note = "for my warrior" }, ["x"] = { at = 1 },
                [7717] = "broken", [-3] = { at = 2 } }, hide = { [1155] = true, [7] = "yes" }, sets = { [1] = { [1] = 7719, [2] = "no" } },
                opts = "bad" },
            ["Other-Realm"] = "not a table",
        },
        lootSeen = { kills = { [6] = good, [7] = 12, ["x"] = good, [8] = "nobar" }, items = { [7719] = "s6%3A2|n1", [5] = {} } },
    } })
    local d = TALODDB
    local mine = d.loot["Tester-Mockrealm"]
    check(mine.wish[7719] and mine.wish[7719].note == "for my warrior", "a good wish kept")
    check(mine.wish.x == nil and mine.wish[7717] == nil and mine.wish[-3] == nil, "bad wishes set aside")
    check(mine.hide[1155] == true and mine.hide[7] == nil, "hidden items checked")
    check(mine.sets[1][1] == 7719 and mine.sets[1][2] == nil, "set slots checked")
    check(mine.opts == nil and d.loot["Other-Realm"] == nil, "bad options and characters set aside")
    check(d.lootSeen.kills[6] == good and d.lootSeen.kills[7] == nil and d.lootSeen.kills.x == nil and d.lootSeen.kills[8] == nil,
        "kill records checked")
    check(d.lootSeen.items[7719] and d.lootSeen.items[5] == nil, "item records checked")
    local q = 0
    for _, e in ipairs(d.store.quarantine) do if e.key == "loot" or e.key == "lootSeen" then q = q + 1 end end
    check(q >= 10, "quarantined, not deleted: " .. q)
    check(d.store.v.loot == 1 and d.store.v.lootSeen == 1, "both stores at version 1")
    check(ns.Loot.Seen(7719) == 2 and ns.Loot.Kills(6) == 2, "the packed records read back")
    -- Every entry names the character.
    local byChar = {}
    for _, row in ipairs(ns.Store.Report()) do if row.def.key == "lootSeen" then byChar = row.chars end end
    check(byChar[1] == 2, "lootSeen entries counted by character")
end

scenarios.loot_core_store_whole = function()
    -- A whole store of the wrong shape.
    local ns2 = boot(11509, { db = { lootSeen = "garbage", loot = 5 } })
    check(TALODDB.lootSeen == nil and next(TALODDB.loot or {}) == nil, "unreadable stores set aside")
    check(ns2.Loot.Seen(1) == 0 and #ns2.Loot.Wishes() == 0, "and read as empty")
end

---------------------------------------------------------------------------
-- Settings: one home each (plan test 3)
---------------------------------------------------------------------------
scenarios.loot_core_one_home = function()
    local ns = boot(16001)
    ns.Options.Open()
    local b = ns.Options.Bindings()
    for _, key in ipairs({ "lootTipSource", "lootTipQuests", "lootTipWish", "lootWishAlert", "lootRecordDrops", "lootAutoOpen",
        "lootTabs.foryou", "lootTabs.journal", "lootTabs.world", "lootTabs.bis", "lootTabs.wishlist" }) do
        local homes = 0
        for where, kind in pairs(b[key] or {}) do
            if kind ~= "quick" then homes = homes + 1 check(where == "settings/loot" and kind == "home", key .. " at " .. where) end
        end
        check(homes == 1, key .. ": one home, got " .. homes)
        check(ns.Options.Row(key) ~= nil, key .. ": a row")
    end
    -- "Tabs to show": one row of five toggle chips, one setting per chip.
    local chips = ns.Options.Row("lootTabs.foryou").control
    check(chips and chips.chips and #chips.chips == 5, "five chips")
    local x = -1
    for i, key in ipairs(ns.Loot.TABS) do
        check(ns.Options.Row("lootTabs." .. key).control == chips, key .. ": its chip in the one row")
        local c = chips.chips[i]
        check(c.key == "lootTabs." .. key and c.on, key .. ": on by default")
        local p = c._points[1]
        local px, py = p and p[4], p and p[5]
        if p and type(p[2]) == "number" then px, py = p[2], p[3] end
        check(p and p[1] == "TOPLEFT" and py == 0 and px > x, key .. ": on the same line, left to right")
        x = px
    end
    chips.chips[2]:Fire("OnClick", "LeftButton")
    check(TALODDB.lootTabs.journal == false and not chips:IsOn("lootTabs.journal"), "a chip click hides its tab")
    check(ns.Options.IsChanged("lootTabs.journal"), "and marks it changed")
    chips.chips[2]:Fire("OnClick", "LeftButton")
    check(TALODDB.lootTabs.journal == true and chips:IsOn("lootTabs.journal"), "a second click shows it again")
    check(b.accentColor and b.accentColor["settings/general"] == "home", "accent in General")
    -- Best in Slot's progress bar (LootBis.lua): its one home in Settings › Loot.
    check(b.lootSimBar and b.lootSimBar["settings/loot"] == "home" and ns.defaults.lootSimBar == true, "lootSimBar in Settings › Loot")
    check(b.cleanLootSeen and b.cleanLootSeen["settings/data"] == "home", "cleanup rule in Data")
    check(TALODDB.cleanLootSeen == false and TALODDB.cleanLootSeenDays == 365, "the rule starts off, 365 days")
    -- World-map entrance pins (LootPins.lua, build spec 16): on by default, one home in Settings › Loot.
    check(b.lootMapPins and b.lootMapPins["settings/loot"] == "home" and TALODDB.lootMapPins == true, "lootMapPins in Settings › Loot, on")
    -- Search finds them; the alert is in "Alerts and chat".
    local found = {}
    for _, r in ipairs(ns.Options.Results("", "notify")) do found[r.key] = true end
    check(found.lootWishAlert, "wishlist alert listed with alerts and chat")
    -- At least one tab stays on.
    local L = ns.Loot
    check(L.SetTabShown("foryou", false) and L.SetTabShown("journal", false) and L.SetTabShown("world", false)
        and L.SetTabShown("bis", false), "four off")
    check(not L.SetTabShown("wishlist", false) and L.TabShown("wishlist"), "the last one stays on")
    check(TALODDB.lootTabs.foryou == false, "off is saved as off (not dropped back to the default)")
    ns.Options.OpenSection("loot")
    check(ns.Options.SectionTop("loot") ~= nil, "Settings › Loot is on the page")
    slash("loot settings")
    check(ns.Options.CurrentSection() == "loot", "/talod loot settings opens it")
end

---------------------------------------------------------------------------
-- Wishlist (plan test 6, without the page)
---------------------------------------------------------------------------
scenarios.loot_core_wishlist = function()
    gameItems()
    local ns = boot(16001)
    local L = ns.Loot
    check(L.SetWish(7719, true, "  helm  "), "add by id")
    check(L.Wish(7719).note == "helm", "note trimmed")
    check(not L.SetWish(7719, true), "adding again changes nothing")
    MOCK.time = MOCK.time + 5
    slash("loot wish add " .. MOCK.ItemLink(7717, ITEMS[7717]))
    check(L.Wish(7717) and printed("is on your wishlist"), "add by link")
    slash("loot wish add Rod of the Sleepwalker")
    check(L.Wish(1155), "add by name (the game has it)")
    slash("loot wish add Nothing Like This")
    check(printed("no item"), "an unknown name says so")
    local list = L.Wishes()
    check(#list == 3 and list[1].at <= list[3].at, "three, oldest first")
    slash("loot wish remove 7717")
    check(not L.Wish(7717) and #L.Wishes() == 2, "remove by id")
    -- The item menu toggles it.
    local menu = L.ItemMenu(nil, 1155)
    local pick
    for _, it in ipairs(menu.items) do if it.label == "Remove from wishlist" then pick = it end end
    check(pick, "menu offers remove")
    pick.pick()
    check(not L.Wish(1155), "removed from the menu")
    -- Per character.
    check(TALODDB.loot["Tester-Mockrealm"].wish[7719], "saved for this character")
    -- The Home line: wishlist count, gains unknown.
    local st = L.HomeStatus()
    check(plain(st.text):find("1 on your wishlist", 1, true) and st.text:find(ns.ColorCode("unknown") .. "?", 1, true),
        "Home line: wishlist and an unknown gain: " .. plain(st.text))
end

---------------------------------------------------------------------------
-- Wishlist alert (plan test 7)
---------------------------------------------------------------------------
scenarios.loot_core_wish_alert = function()
    gameItems()
    local ns = boot(16001, { secrets = true })
    local L = ns.Loot
    local rolled = {}
    RollOnLoot = function(...) rolled[#rolled + 1] = "roll" end
    ConfirmLootRoll = function(...) rolled[#rolled + 1] = "confirm" end
    LootSlot = function(...) rolled[#rolled + 1] = "loot" end
    L.SetWish(7719, true)
    T.resetOutput()
    openLoot({ { id = 7719, sources = { corpse(639) } } })
    local text = T.alertText()
    check(text and text:find("dropped", 1, true) and text:find("Raging Berserker", 1, true), "one alert: " .. tostring(text))
    check(TALODAlertText.sub and (TALODAlertText.sub:GetText() or ""):find("on your wishlist", 1, true), "line 2: on your wishlist")
    check(#MOCK.sounds == 1 and MOCK.sounds[1] == ns.Alerts.NOTICE_SOUND, "its own sound")
    check(MOCK.sounds[1] ~= ns.ALERT_SOUNDS[1].kit, "not the enemy sound")
    local c = { TALODAlertText.text:GetTextColor() }
    local acc, d = ns.Style.COLORS.accent, ns.GetColor("danger")
    check(math.abs(c[2] - acc[2]) < 0.01 and (math.abs(c[2] - d[2]) > 0.1 or math.abs(c[3] - d[3]) > 0.1), "its own tone: the accent")
    check(printed("a wishlist item dropped"), "a chat line")
    closeLoot()
    -- Again at once: rate-limited.
    T.resetOutput()
    openLoot({ { id = 7719, sources = { corpse(639, "0000AC") } } })
    check(T.alertText() == nil and #MOCK.sounds == 0, "a second alert is rate-limited")
    closeLoot()
    -- A roll, later.
    MOCK.time = MOCK.time + 300
    T.resetOutput()
    GetLootRollItemLink = function(id) return id == 4 and MOCK.ItemLink(7719, ITEMS[7719]) or nil end
    MOCK.FireEvent("START_LOOT_ROLL", 4, 60)
    MOCK.RunTimers()   -- rolls that start together are said once, on the next frame
    check(T.alertText() and printed("up for a roll"), "START_LOOT_ROLL alerts")
    -- A secret link: no alert.
    MOCK.time = MOCK.time + 300
    T.resetOutput()
    GetLootRollItemLink = function() return MOCK.Secret(MOCK.ItemLink(7719, ITEMS[7719])) end
    MOCK.FireEvent("START_LOOT_ROLL", 5, 60)
    MOCK.RunTimers()
    check(T.alertText() == nil and #MOCK.sounds == 0, "a secret link gives none")
    GetLootSlotLink = function() return MOCK.Secret("x") end
    openLoot({ { id = 7719, sources = { corpse(639, "0000AD") } } })
    check(T.alertText() == nil, "a secret loot slot gives none")
    closeLoot()
    -- Not wished, or the setting off: none.
    MOCK.time = MOCK.time + 300
    check(not L.WishAlert(1155, nil, "loot"), "not on the wishlist")
    TALODDB.lootWishAlert = false
    check(not L.WishAlert(7719, nil, "loot"), "setting off")
    TALODDB.lootWishAlert = true
    check(#rolled == 0, "no roll, confirm or loot call, ever")
    -- An enemy alert replaces it; it never replaces an enemy alert.
    T.resetOutput()
    check(L.WishAlert(7719, nil, "loot"), "alert shown")
    ns.Alerts.Fire({ key = "x", name = "Shadowfang", className = "Rogue", classFile = "ROGUE", hostile = true }, "test")
    check(T.alertText():find("Shadowfang", 1, true), "an enemy line replaces the wishlist line")
    MOCK.time = MOCK.time + 300
    L.ResetAlerts()
    L.WishAlert(7719, nil, "loot")
    check(T.alertText():find("Shadowfang", 1, true), "the wishlist line never replaces an enemy line")
end

---------------------------------------------------------------------------
-- Drops you saw (plan test 12)
---------------------------------------------------------------------------
scenarios.loot_core_seen_record = function()
    gameItems()
    local ns = boot(16001, { secrets = true })
    -- In the world: the character has its number (Store.Me) to tag the records with.
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local L = ns.Loot
    openLoot({ { id = 7719, sources = { corpse(639) } }, { id = 1155, sources = { corpse(639) }, quality = 0 } })
    check(L.Kills(639) == 1 and L.Seen(7719) == 1, "a corpse and its item counted")
    check(L.Seen(1155) == 0, "grey items are not kept")
    closeLoot()
    -- The same corpse opened again: no double count.
    openLoot({ { id = 7719, sources = { corpse(639) } } })
    closeLoot()
    check(L.Kills(639) == 1 and L.Seen(7719) == 1, "reopening a corpse counts nothing")
    -- LOOT_READY and LOOT_OPENED of one window count once.
    openLoot({ { id = 7717, sources = { corpse(639, "0000B1"), corpse(645, "0000B2") } } })
    closeLoot()
    check(L.Kills(639) == 2 and L.Kills(645) == 1 and L.Seen(7717) == 2, "an area loot: each corpse counted")
    local n, kills = L.SeenFrom(7719, 639)
    check(n == 1 and kills == 2, "seen 1 of 2: " .. n .. " of " .. kills)
    -- Every record names the character.
    local raw = TALODDB.lootSeen.kills[639]
    check(raw:match("|n(%d+)$") == tostring(ns.Store.Me()), "the character on the kill record: " .. raw)
    check(TALODDB.lootSeen.items[7719]:match("|n(%d+)$") == tostring(ns.Store.Me()), "and on the drop record")
    -- Fishing, a chest, a secret source, the setting off: nothing.
    openLoot({ { id = 7719, sources = { corpse(639, "0000C1") } } }, true)
    closeLoot()
    openLoot({ { id = 7719, sources = { "GameObject-0-4372-0-1-2843-0000C2" } } })
    closeLoot()
    openLoot({ { id = 7719, sources = { MOCK.Secret(corpse(639, "0000C3")) } } })
    closeLoot()
    check(L.Kills(639) == 2 and L.Seen(7719) == 1, "fishing, objects and secret sources are not recorded")
    TALODDB.lootRecordDrops = false
    openLoot({ { id = 7719, sources = { corpse(639, "0000C4") } } })
    closeLoot()
    check(L.Kills(639) == 2, "recording off")
    -- No GetLootSourceInfo at all: nothing, no error.
    TALODDB.lootRecordDrops = true
    openLoot({ { id = 7719, sources = { corpse(639, "0000C5") } } }, false, true)
    closeLoot()
    check(L.Kills(639) == 2, "no source API: nothing recorded")
    local lines = ns.Loot.ProbeLines()
    local window
    for _, l in ipairs(lines) do if l:find("0 sources", 1, true) then window = true end end
    check(window and lines[1]:find("proficiency", 1, true), "probe lines")
end

scenarios.loot_core_seen_cleanup = function()
    local now = 1790000000
    MOCK.time = 100
    local ns = boot(16001, { db = { lootSeen = {
        kills = { [639] = "n3|n1600000000|n1600000000|n1", [645] = "n1|n" .. (now - 86400) .. "|n" .. (now - 86400) .. "|n1" },
        items = { [7719] = "s639%3A2|n1", [7717] = "s639%3A1%2C645%3A1|n1" } } } })
    local rule = ns.Cleanup.rules.lootSeen
    check(rule and not ns.Cleanup.Enabled(rule), "rule present, off by default")
    local realTime = time
    time = function() return now end
    check(rule.run(now - 365 * 86400, false) == 1, "one creature would go")
    check(TALODDB.lootSeen.kills[639], "a preview removes nothing")
    local kept = {}
    check(rule.run(now - 365 * 86400, true, function(k, v) kept[#kept + 1] = k end) == 1, "removed")
    check(TALODDB.lootSeen.kills[639] == nil and TALODDB.lootSeen.kills[645], "the old creature went")
    check(TALODDB.lootSeen.items[7719] == nil and ns.Loot.Seen(7717) == 1, "its drops went with it")
    -- The kill record, the emptied item record and the rewritten one (whole, before it changed).
    check(#kept == 3, "handed to the archive: " .. #kept)
    time = realTime
end

---------------------------------------------------------------------------
-- Tooltip lines (plan test 10: source, quests, wishlist)
---------------------------------------------------------------------------
scenarios.loot_core_tooltip_sections = function()
    gameItems()
    local ns = boot(16001)
    local L, Tip = ns.Loot, ns.Tooltip
    -- The data section's accessors (another file): a boss drop with a chance,
    -- a Forever-only one without, a quest.
    L.ItemSources = function(id)
        if id ~= 7719 then return {} end
        return { { kind = "boss", label = "Herod", sub = "Scarlet Monastery: Armory", chance = 12.5, creature = 3975 },
            { kind = "trash", label = "Hall of Thanes", chance = nil },
            { kind = "quest", quest = 1053, label = "In the Name of the Light" } }
    end
    C_QuestLog = C_QuestLog or {}
    C_QuestLog.GetTitleForQuestID = function(q) return q == 1053 and "In the Name of the Light (game)" or nil end
    C_QuestLog.IsQuestFlaggedCompleted = function(q) return q == 1053 end
    L.SetWish(7719, true, "best in slot")
    TALODDB.tooltipPrices, TALODDB.tooltipMovement = false, false
    local rec = Recorder()
    Tip.ItemLines(rec, 7719)
    local Lx = rec.lines
    check(Lx[1].text == ns.TITLE, "one block under the title")
    local order = {}
    for i, l in ipairs(Lx) do order[l.text] = order[l.text] or i end
    check(order["Wishlist"] and order["Drops from"] and order["Quest reward"], "wishlist, source and quest lines")
    check(order["Wishlist"] < order["Drops from"] and order["Drops from"] < order["Quest reward"], "in the block's order")
    local drop, trash, quest
    for _, l in ipairs(Lx) do
        if l.text == "Drops from" then drop = l.value end
        if l.text == "Trash in" then trash = l.value end
        if l.text == "Quest reward" then quest = l.value end
    end
    check(plain(drop):find("Herod  12.5%", 1, true) and plain(drop):find("Classic", 1, true), "chance labelled Classic: " .. plain(drop))
    check(trash:find(ns.ColorCode("unknown") .. "?", 1, true), "an unknown chance is ? in the unknown tone")
    check(plain(quest):find("(game)", 1, true) and plain(quest):find("done", 1, true), "quest name and state from the game")
    -- Each line follows its setting.
    TALODDB.lootTipSource, TALODDB.lootTipQuests, TALODDB.lootTipWish, TALODDB.lootTipGain = false, false, false, false
    rec = Recorder()
    Tip.ItemLines(rec, 7719)
    check(#rec.lines == 0, "all four off: nothing, not even the header")
    TALODDB.lootTipQuests = true
    rec = Recorder()
    Tip.ItemLines(rec, 7719)
    check(#rec.lines == 2 and rec.lines[2].text == "Quest reward", "only the quest line")
    -- Without the data section: still no error, seen counts only.
    L.ItemSources = nil
    TALODDB.lootTipSource = true
    rec = Recorder()
    Tip.ItemLines(rec, 7719)
    check(#rec.lines == 0, "no data, nothing seen: nothing")
    -- The gain line (loot-gain) has its own scenarios (scenarios_loot_gains.lua).
    check(L.Gain(7719) == ns.UNKNOWN and tostring(L.Gain(1)) == "?", "gain is ? (no simulator yet)")
    check(L.Fingerprint() == ns.Sim.Fingerprint(), "the fingerprint is the simulator's")
end

---------------------------------------------------------------------------
-- Waypoints (plan test 11)
---------------------------------------------------------------------------
local function waypointApi()
    local api = { set = 0, cleared = 0, tracked = 0 }
    UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { uiMapID = m, position = { x = x, y = y,
        GetXY = function(self) return self.x, self.y end } } end }
    C_Map.SetUserWaypoint = function(p) api.set = api.set + 1 api.point = p end
    C_Map.GetUserWaypoint = function() return api.point end
    C_Map.ClearUserWaypoint = function() api.cleared = api.cleared + 1 api.point = nil end
    C_SuperTrack = { SetSuperTrackedUserWaypoint = function(on) if on then api.tracked = api.tracked + 1 end end }
    return api
end

scenarios.loot_core_waypoint_click_only = function()
    local api = waypointApi()
    local ns = boot(16001)
    local L = ns.Loot
    check(L.Waypoint(1429, 42.1, 65.3, "Deadmines entrance"), "one click: a marker")
    check(api.set == 1 and api.tracked == 1 and math.abs(api.point.position.x - 0.421) < 1e-6, "one waypoint, super-tracked")
    check(printed("open your map"), "says where to look; the map is not opened")
    MOCK.Tick(5)
    MOCK.Tick(5)
    check(api.set == 1, "a tick never sets one")
    MOCK.lockdown = true
    check(not L.Waypoint(1429, 0.3, 0.3) and api.set == 1 and printed("in combat"), "refused in combat")
    MOCK.lockdown = false
    local co = coroutine.create(function() return L.Waypoint(1429, 0.3, 0.3) end)
    local _, ok = coroutine.resume(co)
    check(not ok and api.set == 1, "refused from a job")
    -- Clears only our own.
    check(L.ClearWaypoint() and api.cleared == 1, "our marker cleared")
    L.Waypoint(1429, 0.5, 0.5)
    api.point = UiMapPoint.CreateFromCoordinates(1453, 0.1, 0.1)    -- the player set their own since
    check(not L.ClearWaypoint() and api.cleared == 1 and api.point.uiMapID == 1453, "the player's own marker is left alone")
    check(not L.Waypoint(nil, 1, 1), "no place, no marker")
end

---------------------------------------------------------------------------
-- Item menu: nothing is sent, equipped or tried on in combat
---------------------------------------------------------------------------
scenarios.loot_core_item_menu = function()
    gameItems()
    local ns = boot(16001)
    local L = ns.Loot
    local inserted, dressed, sent = {}, 0, 0
    ChatEdit_InsertLink = function(link) inserted[#inserted + 1] = link return true end
    DressUpItemLink = function() dressed = dressed + 1 end
    SendChatMessage = function() sent = sent + 1 end
    local menu = L.ItemMenu(nil, 7719)
    check(menu.title == ITEMS[7719] and #menu.items == 5, "five entries (Simulate this item in Release B)")
    local by = {}
    for _, it in ipairs(menu.items) do by[it.label] = it end
    by["Link in chat"].pick()
    check(#inserted == 1 and inserted[1]:find("item:7719", 1, true) and sent == 0, "link put in the chat line, nothing sent")
    by["Try on"].pick()
    check(dressed == 0 and ns.LootUI.state.preview == 7719, "try on: the page's own preview, never the game's dressing room")
    MOCK.lockdown = true
    menu = L.ItemMenu(nil, 7719)
    for _, it in ipairs(menu.items) do by[it.label] = it end
    check(by["Try on"].disabled and by["Try on"].why == "not in combat", "try on off in combat")
    check(not L.TryOn(7719) and dressed == 0, "and refused")
    MOCK.lockdown = false
    by["Add to wishlist"].pick()
    check(L.Wish(7719), "wishlist from the menu")
    -- Where from: the Loot page's item detail (when the page is loaded).
    local got
    ns.LootUI = { ShowPage = function(tab, view, arg) got = arg return true end }
    by["Where from?"].pick()
    check(got and got.item == 7719, "where from opens the item detail")
    ns.Style.ContextMenu(UIParent, L.ItemMenu(UIParent, 7719))
end

---------------------------------------------------------------------------
-- Custom accent: refused near danger / unknown, safety tones fixed
---------------------------------------------------------------------------
scenarios.loot_core_accent = function()
    local ns = boot(16001)
    local Style = ns.Style
    local danger, unknown = { unpack(ns.COLORS.danger) }, { unpack(ns.COLORBLIND_COLORS.unknown) }
    check(Style.COLORS.accent[1] == 1 and math.abs(Style.COLORS.accent[2] - 0.5) < 0.01, "the look's own at first")
    -- Every preset offered passes the check.
    for _, a in ipairs(Style.ACCENTS) do
        local r, g, b = Style.ParseHex(a.value)
        check(a.value == "" or Style.AccentAllowed(r, g, b), "preset " .. a.label .. " allowed")
    end
    -- Too close: red (danger), lavender (unknown), magenta (colorblind danger), near-white (colorblind unknown).
    for _, hex in ipairs({ "ff4040", "b8a0ff", "f040d8", "ecebf5" }) do
        local ok, why = Style.SetAccent(hex)
        check(not ok and why:find("too close", 1, true), hex .. " refused: " .. tostring(why))
    end
    check(TALODDB.accentColor == "", "nothing saved")
    local ok, why = Style.SetAccent("zzz")
    check(not ok, "not a colour")
    -- Allowed: applied through the accent token, everywhere it is read.
    check(Style.SetAccent("#40C8B4"), "teal allowed")
    check(TALODDB.accentColor == "40c8b4", "saved")
    check(math.abs(Style.COLORS.accent[1] - 0x40 / 255) < 0.01 and Style.HEX.accent == "|cff40c8b4", "the token changed")
    check(math.abs(ns.Tooltip.TONES.accent[3] - 0xb4 / 255) < 0.01, "tooltips follow")
    -- Safety tones and the colorblind set never change.
    check(ns.COLORS.danger[1] == danger[1] and ns.COLORS.danger[2] == danger[2], "danger fixed")
    check(ns.COLORBLIND_COLORS.unknown[1] == unknown[1], "colorblind set fixed")
    -- The classic look keeps it; a hand-edited refused value is ignored.
    TALODDB.classicLook = true
    Style.ApplySettings()
    check(Style.HEX.accent == "|cff40c8b4", "kept across looks")
    TALODDB.accentColor = "ff3333"
    Style.ApplySettings()
    check(Style.HEX.accent == "|cffff8040", "a refused saved value falls back to the look's own")
    check(Style.SetAccent(""), "back to the look's own")
    check(Style.HEX.accent == "|cffff8040" and math.abs(ns.Tooltip.TONES.accent[2] - 0.5) < 0.01, "restored")
    -- The Settings row: presets only, and the picker refuses through the same check.
    ns.Options.Open()
    ns.Options.SetAccent("ff3030")
    check(printed("was not used") and TALODDB.accentColor == "", "refused from Settings with the reason")
    ColorPickerFrame = CreateFrame("Frame", "ColorPickerFrame", UIParent)
    local info
    ColorPickerFrame.SetupColorPickerAndShow = function(self, i) info = i self:Show() end
    ColorPickerFrame.GetColorRGB = function() return 0.25, 0.55, 1 end
    ns.Options.PickAccent()
    info.swatchFunc()
    ColorPickerFrame:Hide()
    check(TALODDB.accentColor == "408cff", "a picked colour is applied: " .. tostring(TALODDB.accentColor))
end

---------------------------------------------------------------------------
-- Commands, the Loot page entry and key bindings
---------------------------------------------------------------------------
scenarios.loot_core_commands = function()
    gameItems()
    local ns = boot(16001)
    local Cmd, L = ns.Cmd, ns.Loot
    for phrase, want in pairs({ ["loot"] = "loot", ["drops"] = "loot", ["loot journal"] = "loot", ["loot raids"] = "loot",
        ["loot dm"] = "loot", ["loot find dead"] = "loot", ["drops wish add 7719"] = "loot" }) do
        check(Cmd.Parse(phrase) == want, phrase .. " -> " .. tostring(Cmd.Parse(phrase)))
    end
    local id, rest = Cmd.Parse("loot settings")
    check(id == "pagesettings" and rest == "loot", "loot settings -> Settings › Loot")
    id, rest = Cmd.Parse("drops settings")
    check(id == "pagesettings" and rest == "loot", "drops settings too")
    check(Cmd.Parse("bis") ~= "loot" and Cmd.Parse("loot sim") == "loot", "no bis short form yet")
    -- Without the page (a restart away): a line, no error.
    ns.LootUI = nil   -- LootUI.lua is in the TOC now: play the restart still to come
    MOCK.prints = {}
    slash("loot journal")
    check(printed("game restart"), "page not loaded: says so")
    -- With the page: each word lands on its tab, view and argument.
    local calls = {}
    ns.LootUI = { ShowPage = function(tab, view, arg) calls[#calls + 1] = { tab, view, arg } return true end }
    local function last() return calls[#calls] or {} end
    slash("loot")
    check(#calls == 1, "/talod loot opens the page")
    slash("loot journal")
    check(last()[1] == "journal", "journal")
    slash("loot raids")
    check(last()[1] == "journal" and last()[2] == "Raids", "raids view")
    slash("loot for")
    check(last()[1] == "foryou", "for")
    slash("drops rares")
    check(last()[1] == "world", "rares")
    slash("loot wish")
    check(last()[1] == "wishlist", "wish alone is the tab")
    slash("loot find dead mines")
    check(type(last()[3]) == "table" and last()[3].find == "dead mines", "find hands the text over")
    slash("loot item Ravager")
    check(type(last()[3]) == "table" and last()[3].item == 7717, "item detail")
    -- Instance short names, through the data section; tab words win.
    L.ShortName = function(w) return ({ dm = 36, journal = 999 })[w] end
    slash("loot dm")
    check(last()[1] == "journal" and last()[3].instance == 36, "instance short name")
    slash("loot journal")
    check(last()[3] == nil, "a tab word wins over an instance name")
    MOCK.prints = {}
    slash("loot nonsense")
    check(printed("use "), "usage")
    -- The page's place: Character, after Professions.
    local page = ns.Nav.Page("loot")
    check(page and page.group == "Character" and page.module == "LootUI", "Character > Loot")
    check(#page.tabs == 5 and page.tabs[1].views[2] == "All upgrades" and page.tabs[2].views[2] == "Raids"
        and page.tabs[4].key == "bis" and page.tabs[4].views[3] == "Planner", "tabs and views")
    check(not ns.Nav.Hidden(page), "listed once its module is there")
    -- Help lists the page's commands.
    local lines = Cmd.HelpLines("loot")
    check(#lines >= 6 and lines[1] == "Loot:", "help for the page")
end

scenarios.loot_core_bindings = function()
    local ns = boot(16001)
    check(TALODOpenButton and TALODLootButton, "the two hidden buttons")
    check(_G["BINDING_NAME_TALOD_OPEN"] and _G["BINDING_NAME_TALOD_LOOT"] == "Loot page", "binding names")
    TALODOpenButton:Fire("OnClick", "LeftButton")
    check(ns.Nav.MenuShown(), "Open: where you left it (Home the first time)")
    ns.LootUI = nil   -- as before the restart that loads LootUI.lua
    MOCK.prints = {}
    TALODLootButton:Fire("OnClick", "LeftButton")
    check(printed("game restart"), "Loot without its page: a line, no error")
    local got
    ns.LootUI = { ShowPage = function(tab) got = true return true end }
    TALODLootButton:Fire("OnClick", "LeftButton")
    check(got, "Loot page key opens it")
    ns.Nav.CloseAll()
    TALODOpenButton:Fire("OnClick", "LeftButton")
    check(ns.Nav.LastPage() == "loot", "Open goes back to it")
end

---------------------------------------------------------------------------
-- Classic Era (11509): no map marker API, older loot API
---------------------------------------------------------------------------
scenarios.loot_core_classic_era = function()
    gameItems()
    local ns = boot(11509)
    check(ns.FLAVOR == "era", "Classic Era")
    local L = ns.Loot
    check(C_Map.SetUserWaypoint == nil, "no user waypoints in the mock's era client")
    MOCK.prints = {}
    check(not L.Waypoint(1429, 0.42, 0.65, "Deadmines entrance"), "no marker")
    check(printed("Deadmines entrance: Elwynn Forest 42.0, 65.0"), "the place goes to chat as coordinates")
    L.SetWish(7719, true)
    openLoot({ { id = 7719, sources = { corpse(639) } } })
    check(T.alertText() and L.Seen(7719) == 1, "alert and record on Era")
    closeLoot()
    openLoot({ { id = 7719 } }, false, true)
    closeLoot()
    local rec = Recorder()
    ns.Tooltip.ItemLines(rec, 7719)
    check(#rec.lines >= 2, "tooltip lines on Era")
    ns.Options.Open()
    ns.Options.OpenSection("loot")
    check(ns.Options.CurrentSection() == "loot", "Settings › Loot on Era")
end

---------------------------------------------------------------------------
-- A /reload before the restart: Loot.lua and LootUI.lua are not loaded
---------------------------------------------------------------------------
scenarios.loot_core_reload_without_files = function()
    local saved = {
        loot = { ["Tester-Mockrealm"] = { wish = { [7719] = { at = 1700000000, note = "helm" } }, opts = { myLevel = true } } },
        lootSeen = { kills = { [639] = "n2|n1700000000|n1700000100|n1" }, items = { [7719] = "s639%3A1|n1" } },
        lootTipSource = false, lootTabs = { foryou = false, journal = true, world = true, wishlist = true }, accentColor = "40c8b4",
        -- The Drops you saw cleanup rule's settings (Loot.lua adds the rule).
        cleanLootSeen = true, cleanLootSeenDays = 400,
        -- Saved by this same version (the files are new since the game started).
        store = { v = {}, addon = "0.34.0" },
    }
    MOCK.metadata = { Version = "0.34.0" }
    local function copy(t)
        if type(t) ~= "table" then return t end
        local o = {}
        for k, v in pairs(t) do o[k] = copy(v) end
        return o
    end
    local ns = boot(16001, { db = copy(saved), without = { "Loot.lua", "LootUI.lua", "LootData.lua", "LootBis.lua" } })
    check(ns.Loot == nil and ns.LootUI == nil, "the new files are not loaded")
    -- Stores untouched, settings kept.
    local d = TALODDB
    check(d.loot["Tester-Mockrealm"].wish[7719].note == "helm" and d.loot["Tester-Mockrealm"].opts.myLevel == true, "loot kept")
    check(d.lootSeen.kills[639] == saved.lootSeen.kills[639] and d.lootSeen.items[7719] == saved.lootSeen.items[7719], "lootSeen kept")
    check(d.lootTipSource == false and d.lootTabs.foryou == false, "loot settings kept")
    -- Only the cleanup rule's two settings are undeclared without Loot.lua,
    -- and they are kept for the restart.
    local unknown = table.concat(ns.Store.Unknown(), ",")
    check(unknown == "cleanLootSeen,cleanLootSeenDays", "every other key still declared: " .. unknown)
    check(d.cleanLootSeen == true and d.cleanLootSeenDays == 400, "the rule's settings kept")
    EXPECTED_UNKNOWN = { cleanLootSeen = true, cleanLootSeenDays = true }
    -- Everything that names Loot copes.
    local Nav = ns.Nav
    check(not Nav.Go("loot") and Nav.Hidden(Nav.Page("loot")), "the page opens nothing and is left out")
    for _, p in ipairs(Nav.Pages()) do check(p.key ~= "loot", "not listed") end
    MOCK.prints = {}
    slash("loot")
    slash("loot journal")
    slash("drops wish add 7719")
    check(printed("commands") or #MOCK.prints > 0, "a command answers")
    slash("loot settings")
    ns.Options.Open()
    for _, s in ipairs(ns.Cmd.SECTIONS) do ns.Options.OpenSection(s.key) end
    check(ns.Options.SectionTop("loot") == nil, "the empty Loot section is left out of Settings")
    Nav.ShowHome()
    check(not TALODMainMenu.lineByKey.loot:IsShown(), "no Home line")
    TALODLootButton:Fire("OnClick", "LeftButton")
    TALODOpenButton:Fire("OnClick", "LeftButton")
    ns.Probe.Run()
    check(ns.Style.HEX.accent == "|cff40c8b4", "the accent still applies (Style.lua)")
    -- Loot windows and rolls: nobody listens, nothing changes.
    openLoot({ { id = 7719, sources = { corpse(639, "0000F1") } } })
    closeLoot()
    MOCK.FireEvent("START_LOOT_ROLL", 1, 60)
    local rec = Recorder()
    ns.Tooltip.ItemLines(rec, 7719)
    MOCK.Tick(1)
    check(d.lootSeen.kills[639] == saved.lootSeen.kills[639], "nothing recorded without the file")
    check(#ns.Store.Quarantined() == 0, "nothing set aside")
end

---------------------------------------------------------------------------
-- With the generated data (LootData.lua): real drops in the tooltip, real
-- instance short names, the drop counts beside the Classic chance
---------------------------------------------------------------------------
local function realData(iface)
    local ns = boot(iface)
    local L = ns.Loot
    local dm = L.ShortName("dm")
    check(dm and L.Instance(dm), "dm is an instance")
    -- A boss of the Deadmines and one of its drops with a chance.
    local boss, drop
    for _, b in ipairs(L.Bosses(dm)) do
        for _, row in ipairs(L.Drops("boss", b.id)) do
            if row.chance and not drop then boss, drop = b, row end
        end
    end
    check(boss and drop, "a boss drop with a chance")
    TALODDB.tooltipPrices, TALODDB.tooltipMovement = false, false
    local rec = Recorder()
    ns.Tooltip.ItemLines(rec, drop.item)
    local found
    for i, l in ipairs(rec.lines) do
        if l.kind == "pair" and plain(l.value or ""):find(boss.name, 1, true) and plain(l.value):find("Classic", 1, true) then found = i end
    end
    check(found, "the tooltip names the boss and the Classic chance")
    -- Drops you saw show beside it.
    openLoot({ { id = drop.item, name = "x", sources = { corpse(boss.id) } } })
    closeLoot()
    rec = Recorder()
    ns.Tooltip.ItemLines(rec, drop.item)
    local seen
    for _, l in ipairs(rec.lines) do if plain(l.value or ""):find("you saw it 1 of 1 looted", 1, true) then seen = true end end
    check(seen, "seen 1 of 1 beside the chance")
    -- The command lands on that instance's Journal.
    local got
    ns.LootUI = { ShowPage = function(tab, view, arg) got = { tab, arg } return true end }
    slash("loot dm")
    check(got and got[1] == "journal" and got[2].instance == dm, "/talod loot dm")
    -- A name from the search.
    local item = L.Item(drop.item)
    check(item and L.FindItem(item.name) == drop.item, "an item found by its name: " .. tostring(item and item.name))
    return ns
end

scenarios.loot_core_real_data = function() realData(16001) end
scenarios.loot_core_real_data_era = function() realData(11509) end
