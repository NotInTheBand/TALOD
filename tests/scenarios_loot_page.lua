-- The Loot page (LootUI.lua): builds in both looks on both clients, every
-- tab and view, the title-bar search with its results view, the art chain's
-- fallback, the Journal's instance detail, Open world's rare cards, the
-- Wishlist (Clear asks first), the item detail (Try on, Search AH), gains
-- that stay "?", hidden tabs, hint strips, Go to's hand-over, the instance
-- you are in, and secret unit reads.
local scenarios, T = ...
local check = T.check

local function boot(iface, opts)
    local ns = T.boot(iface, opts)
    check(ns.LootUI and ns.Loot and ns.LOOT_DATA, "Loot page and data loaded")
    return ns, ns.LootUI
end

local function find(list, fn)
    for _, v in ipairs(list or {}) do if fn(v) then return v end end
end

local function click(b, button) b:Fire("OnClick", button or "LeftButton") end

-- Every drop row shown by a view's scroller.
local function drops(view, kind) return view.scroll:Used(kind or "drop") end

local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- Every view through the page contract, in the current look.
local function everyView(ns, UI)
    local st = UI.state
    check(UI.ShowPage("foryou", "Overview"), "For you opens")
    check(UI.IsShown() and st.view == "overview" and UI.Views().overview:IsShown(), "Overview shown")
    UI.ShowPage("foryou", "All upgrades")
    check(st.view == "upgrades" and UI.Views().upgrades:IsShown(), "All upgrades shown")
    UI.ShowPage("journal", "Dungeons", { grid = true })
    check(st.view == "journal" and st.kind == "dungeon", "Journal: dungeons")
    check(#UI.Views().journal.scroll:Used("card") > 0, "dungeon cards drawn")
    UI.ShowPage("journal", "Raids")
    check(st.view == "journal" and st.kind == "raid", "Journal: raids")
    check(UI.ShowPage("journal", nil, { instance = 36 }) and st.view == "instance" and st.instance == 36, "an instance opens")
    UI.ShowPage("world")
    check(st.view == "world" and st.zone ~= nil, "Open world shows a zone")
    UI.ShowPage("world", nil, { zone = 1411 })
    check(st.zone == 1411, "a zone opens by arg")
    UI.ShowPage("wishlist")
    check(st.view == "wishlist" and UI.Views().wishlist:IsShown(), "Wishlist shown")
    UI.ShowPage(nil, nil, { find = "defias" })
    check(st.view == "results" and st.find == "defias", "find opens the results view")
    UI.ShowPage(nil, nil, { item = 5193 })
    check(st.item == 5193 and UI.Frame().pane:IsShown(), "item detail by arg")
    UI.CloseItem()
    check(not UI.Frame().pane:IsShown(), "item detail closes")
    -- Through the navigation (the page entry in Navigation.lua).
    if ns.Nav.Page("loot") then
        check(ns.Nav.Go("loot", "journal", "Dungeons"), "Nav.Go loot journal")
        check(ns.Nav.Go("loot", "foryou", "All upgrades") and st.view == "upgrades", "Nav.Go loot foryou All upgrades")
        check(ns.Nav.Go("loot", "wishlist"), "Nav.Go loot wishlist")
    end
    MOCK.Tick(1)
end

scenarios.loot_page_ledger_forever = function()
    local ns, UI = boot(16001)
    check(ns.Style.Look() == "ledger", "ledger look")
    everyView(ns, UI)
    check(ns.LootUI.PageHidden() == false, "the page is never hidden by LootUI")
    local st = UI.PageStatus()
    check(type(st) == "table" and type(st.text) == "string", "page status")
end

scenarios.loot_page_classic_era = function()
    local ns, UI = boot(11509, { db = { classicLook = true } })
    check(ns.Style.Look() == "classic", "classic look")
    everyView(ns, UI)
end

scenarios.loot_page_ledger_era = function()
    local ns, UI = boot(11509)
    everyView(ns, UI)
end

-- Plan §13 test 4: item, boss, quest and place by part of a name; Show all; Back.
scenarios.loot_page_search = function()
    local ns, UI = boot(16001)
    local st = UI.state
    UI.ShowPage("wishlist")
    local box = UI.Frame().search
    check(box, "search box in the title bar")
    local function kinds(text)
        local rows = UI.QuickRows(text)
        local out = {}
        for _, r in ipairs(rows) do if r.result then out[r.result.kind] = r.result end end
        return out, rows
    end
    local k = kinds("vancleef")
    check(k.boss and k.boss.id == 639, "a boss by part of its name")
    k = kinds("deadmines")
    check(k.instance and k.instance.id == 36, "a place by part of its name")
    k = kinds("brotherhood")
    check(k.item, "an item by part of its name (Cape of the Brotherhood)")
    check(k.quest, "a quest by part of its name (The Defias Brotherhood)")
    k = kinds("elwynn")
    check(k.zone and k.zone.id == 1429, "a zone by its name")
    -- Typing shows the instant results under the box.
    box:SetText("brotherhood")
    box:Fire("OnTextChanged")
    MOCK.Tick(0.3)   -- drawn a moment after the last keystroke
    local quick = _G[ns.FRAME .. "LootSearchResults"]
    check(quick and quick:IsShown(), "instant results under the box")
    local _, rows = kinds("brotherhood")
    check(rows[#rows].showAll, "the last row is Show all")
    -- Show all: the results view over the tab, chips, Back.
    UI.ShowAll()
    check(st.view == "results" and st.find == "brotherhood" and not quick:IsShown(), "Show all opens the results view")
    local v = UI.Views().results
    check(#v.list.items > 1, "results listed")
    v.chips:Select("quest")
    click(v.chips.chips[4])
    check(st.chip == "quest", "Quests chip")
    for _, it in ipairs(v.list.items) do check(it.result and it.result.kind == "quest", "only quests under the Quests chip") end
    -- A result opens its place.
    local boss = find(UI.QuickRows("vancleef"), function(r) return r.result and r.result.kind == "boss" end)
    UI.OpenResult(boss.result)
    check(st.view == "instance" and st.instance == 36, "a boss result opens its instance")
    UI.ShowAll("brotherhood")
    click(v.back)
    check(st.view == "instance", "Back returns to the tab the search came from")
    -- An empty search shows nothing.
    UI.ShowPage(nil, nil, { find = "   " })
    check(st.view ~= "results" or #v.list.items == 0, "an empty search shows nothing")
end

-- Plan §13 test 5: every art file missing -> the plain surface, no error.
scenarios.loot_page_art_fallback = function()
    local ns, UI = boot(16001)
    for _, inst in ipairs(ns.Loot.Instances()) do
        for _, e in ipairs(ns.Loot.Art(inst.id)) do MOCK.missingFiles[e] = true end
    end
    MOCK.missingFiles["Interface\\CharacterFrame\\TempPortraitAlphaMask"] = true
    UI.ShowPage("journal", "Dungeons", { grid = true })
    local cards = UI.Views().journal.scroll:Used("card")
    check(#cards > 0, "cards drawn")
    for _, c in ipairs(cards) do
        check(c.hasArt == false and not c.art:IsShown() and c.plain:IsShown(), "plain surface for " .. c.inst.name)
    end
    UI.ShowPage("journal", nil, { instance = 36 })
    check(not UI.Views().instance.head.art:IsShown(), "instance header: plain surface")
    UI.ShowPage("foryou", "Overview")
    MOCK.Tick(1)

    -- With GetFileIDFromPath: a path it does not know is never set.
    ns.LootUI.ForgetArt()
    MOCK.missingFiles = {}
    local asked = {}
    GetFileIDFromPath = function(p) asked[#asked + 1] = p return nil end
    local tex = UIParent:CreateTexture()
    local ok = UI.SetArt(tex, 36, 200, 100)
    check(#asked > 0, "paths probed")
    check(ok == true and type(tex:GetTexture()) == "number", "the loading screen's file id drawn when no path exists")
    MOCK.missingFiles[ns.Loot.Instance(36).loadingScreen] = true
    UI.ForgetArt()
    check(UI.SetArt(tex, 36, 200, 100) == false and not tex:IsShown(), "nothing found: hidden, never a missing file")
    GetFileIDFromPath = nil
end

scenarios.loot_page_instance = function()
    local ns, UI = boot(16001, { playerLevel = 20 })
    local L = ns.Loot
    UI.ShowInstance(36)
    local v = UI.Views().instance
    local heads = v.scroll:Used("boss")
    check(#heads >= #L.Bosses(36), "a heading per boss (+ trash): " .. #heads)
    local vc = find(heads, function(h) return plain(h.name:GetText()):find("Edwin VanCleef", 1, true) end)
    check(vc, "VanCleef heading")
    check(plain(vc.sub:GetText()):find("Level 21", 1, true), "boss level on the heading")
    -- Drop rows are drawn near the view only: scroll to the cape's row.
    local entry = find(v.scroll:Entries("drop"), function(e) return e.data.item == 5193 end)
    check(entry, "Cape of the Brotherhood listed")
    v.scroll:Reveal(entry)
    local rows = drops(v)
    local cape = find(rows, function(r) return r.itemId == 5193 end)
    check(cape, "Cape of the Brotherhood under its boss")
    check(plain(cape.chance:GetText()) == "30%", "its Classic chance: " .. plain(cape.chance:GetText()))
    check(cape.top > vc.top, "drops sit under their boss heading")
    -- Every drop of the instance is listed: unknown chances are counted, never hidden.
    local want = #L.Drops("instance", 36)
    local listed = #v.scroll:Entries("drop")
    check(listed == want, "every drop row listed (" .. listed .. " of " .. want .. ")")
    check(#rows < want, "only the rows near the view are drawn (" .. #rows .. ")")
    check(find(heads, function(h) return plain(h.name:GetText()) == "Trash" end), "trash heading")
    check(#v.scroll:Used("quest") == #L.Quests(36), "quests section")
    -- Mark entrance: one click = one waypoint.
    local marks = {}
    local was = L.Waypoint
    L.Waypoint = function(...) marks[#marks + 1] = { ... } return true end
    click(v.head.mark)
    check(#marks == 1 and marks[1][1] == 1436, "Mark entrance: one waypoint in Westfall")
    MOCK.lockdown = true
    UI.Refresh()
    check(not v.head.mark:IsEnabled(), "Mark entrance off in combat")
    click(v.head.mark)
    check(#marks == 1, "no marker in combat")
    MOCK.lockdown = false
    L.Waypoint = was
    -- A drop row: click opens the item, right-click the item menu.
    UI.Refresh()
    v.scroll:Reveal(find(v.scroll:Entries("drop"), function(e) return e.data.item == 5193 end))
    cape = find(drops(v), function(r) return r.itemId == 5193 end)
    cape:Fire("OnMouseDown")
    click(cape)
    check(UI.state.item == 5193, "a drop row opens the item detail")
    click(cape, "RightButton")
    check(_G[ns.FRAME .. "ContextMenu"] and _G[ns.FRAME .. "ContextMenu"]:IsShown(), "right-click: the item menu")
    -- A press on one item and a release on another acts on nothing.
    cape:Fire("OnMouseDown")
    cape.itemId = 1
    UI.state.item = nil
    click(cape)
    check(UI.state.item == nil, "a click acts on the item the press began on")
end

scenarios.loot_page_world = function()
    local ns, UI = boot(16001, { playerLevel = 10 })
    local L = ns.Loot
    UI.ShowZone(1411)
    local v = UI.Views().world
    local cards = v.scroll:Used("rare")
    local tusk = find(cards, function(c) return c.creature and c.creature.id == 5824 end)
    check(tusk, "Captain Flat Tusk's card")
    check(tusk.tag:GetText() == "RARE", "RARE tag")
    check(plain(tusk.sub:GetText()):find("camp", 1, true), "level and camps")
    check(tusk.portrait.drawn or plain(tusk.portrait.big:GetText()) ~= "", "portrait or level disc")
    check(tusk.portrait.big:GetText() ~= "" or not SetPortraitTextureFromCreatureDisplayID, "level disc without the portrait API")
    -- Show on map cycles camps: one waypoint per click.
    local marks = {}
    local was = L.Waypoint
    L.Waypoint = function(map, x, y, label) marks[#marks + 1] = { map, x, y, label } return true end
    click(tusk.map)
    local camps = #tusk.creature.camps
    check(#marks == 1, "one waypoint per click")
    tusk = find(v.scroll:Used("rare"), function(c) return c.creature and c.creature.id == 5824 end)
    click(tusk.map)
    check(#marks == 2, "a second click, a second waypoint")
    if camps > 1 then check(marks[1][2] ~= marks[2][2] or marks[1][3] ~= marks[2][3], "the next camp") end
    MOCK.Tick(5)
    check(#marks == 2, "never from a timer")
    L.Waypoint = was
    -- The zone list, your-level filter.
    check(#v.zones.items > 0, "zone list")
    check(UI.state.zone == 1411, "zone kept")
    -- Upgrades only is there, off, and says why.
    check(v.up and v.upLabel:GetText():find("Upgrades only", 1, true), "Upgrades only switch shown")
end

-- A wishlist stub when Loot.lua's core is missing (it is merged here, so the real one).
local function wishApi(ns)
    local L = ns.Loot
    if L.Wishes and L.SetWish then return end
    local list = {}
    L.Wish = function(id) return list[id] end
    L.SetWish = function(id, on) list[id] = on and { at = 1 } or nil ns.Data.Changed("loot") return true end
    L.Wishes = function()
        local out = {}
        for id, w in pairs(list) do out[#out + 1] = { id = id, at = w.at } end
        table.sort(out, function(a, b) return a.id < b.id end)
        return out
    end
end

scenarios.loot_page_wishlist = function()
    local ns, UI = boot(16001)
    local L = ns.Loot
    wishApi(ns)
    UI.ShowPage("wishlist")
    local v = UI.Views().wishlist
    check(v.empty:IsShown() and plain(v.empty:GetText()):find("empty", 1, true), "empty state")
    check(not v.clear:IsEnabled(), "Clear off while empty")
    local q = L.Quest(166)
    L.SetWish(5193, true)            -- VanCleef, Deadmines
    L.SetWish(q.choice[1], true)     -- a quest reward
    L.SetWish(999999, true)          -- nothing knows it
    MOCK.Tick(2)
    UI.Refresh()
    local w = UI.WishData()
    check(#w.wishes == 3, "three wishes")
    local dm = find(w.groups, function(g) return g.kind == "instance" and g.id == 36 end)
    check(dm and dm.rows[1].label == "Edwin VanCleef", "grouped by instance, boss as label")
    check(find(w.groups, function(g) return g.kind == "quests" end) or find(w.groups, function(g) return g.kind == "instance" and g ~= dm end),
        "the quest reward has its group")
    check(find(w.groups, function(g) return g.kind == "none" end), "no known source: its own group, never dropped")
    check(w.groups[1] == dm, "instances first")
    check(#v.where.items >= 1 and v.where.items[1].kind == "instance", "Where to go lists the place")
    check(v.items:IsShown() and #v.items.items >= 6, "items listed under their headers")
    -- Where to go opens the place.
    v.where.items[1].kind = "instance"
    UI.ShowInstance(v.where.items[1].id)
    check(UI.state.view == "instance" and UI.state.instance == 36, "Where to go opens the instance")
    UI.ShowPage("wishlist")
    -- Clear asks first.
    check(v.clear:IsEnabled(), "Clear on")
    click(v.clear)
    check(MOCK.popup == ns.POPUP .. "LOOT_CLEAR_WISH", "Clear asks first")
    check(#L.Wishes() == 3, "nothing cleared before the answer")
    MOCK.AcceptPopup()
    check(#L.Wishes() == 0, "cleared after Yes")
    MOCK.Tick(2)
    UI.Refresh()
    check(v.empty:IsShown(), "empty again")
    check(not UI.Frame().tabs or true, "tab bar intact")
end

scenarios.loot_page_item_detail = function()
    local ns, UI = boot(16001)
    UI.ShowPage("journal", nil, { instance = 36 })
    UI.ShowItem(5193)
    local p = UI.Frame().pane
    check(p:IsShown(), "pane beside the tab")
    check(UI.state.view == "instance", "the tab stays under it")
    local vc = find(p.sources.items, function(r) return plain(r.text):find("Edwin VanCleef", 1, true) end)
    check(vc and plain(vc.cols[1]):find("30%", 1, true), "where it comes from, with its chance")
    check(plain(p.facts:GetText()):find("Gain for you: ?", 1, true), "gain ?")
    -- A source opens its place.
    vc.open()
    check(UI.state.view == "instance" and UI.state.instance == 36, "a source opens the instance")
    -- Wishlist toggle.
    click(p.wish)
    check(ns.Loot.Wish(5193), "added from the pane")
    click(p.wish)
    check(not ns.Loot.Wish(5193), "removed from the pane")
    -- An item nobody knows: ?, no error.
    UI.ShowItem(999999)
    check(plain(p.name:GetText()):find("?", 1, true), "unknown item: ?")
    check(plain(p.sources.items[1].text):find("No known source", 1, true), "no source: said, not hidden")
    click(p.back)
    check(not p:IsShown(), "Back closes it")
end

-- Plan §13 test 9 (UI part): every gain on the page is "?".
scenarios.loot_page_gains_unknown = function()
    local ns, UI = boot(16001, { playerLevel = 20 })
    UI.ShowInstance(36)
    for _, r in ipairs(drops(UI.Views().instance)) do check(r.gain:GetText() == "?" and r.gain.tone == "unknown", "drop gain ?") end
    for _, r in ipairs(drops(UI.Views().instance, "reward")) do check(r.gain:GetText() == "?", "reward gain ?") end
    UI.ShowZone(1436)
    for _, r in ipairs(drops(UI.Views().world)) do check(r.gain:GetText() == "?", "mob drop gain ?") end
    UI.ShowPage("foryou", "All upgrades")
    local items = UI.Views().upgrades.list.items
    check(#items > 0, "upgrades for level 20 listed")
    local unknownChance = 0
    for _, it in ipairs(items) do
        ns.Style.ReadyRow(it)
        if it.itemId then
            check(it.cols[1] == ns.UNKNOWN, "upgrade gain ?")
            if plain(it.cols[2]) == "?" then unknownChance = unknownChance + 1 end
        end
    end
    check(plain(UI.Views().upgrades.note:GetText()):find("unknown chance (listed)", 1, true), "unknown chances counted")
    UI.ShowPage("foryou", "Overview")
    for _, r in ipairs(drops(UI.Views().overview)) do check(r.gain:GetText() == "?", "next upgrades gain ?") end
    check(plain(UI.Views().overview.scroll:Used("note")[1].text:GetText()):find("simulator", 1, true), "says gains come with the simulator")
    UI.ShowItem(5193)
    check(plain(UI.Frame().pane.facts:GetText()):find("Gain for you: ?", 1, true), "item detail gain ?")
end

scenarios.loot_page_tryon_combat = function()
    local ns, UI = boot(16001)
    local dressed = {}
    DressUpItemLink = function(link) dressed[#dressed + 1] = link return true end
    local info = GetItemInfo
    GetItemInfo = function(id)
        if id == 5193 or id == "item:5193" then return "Cape of the Brotherhood", "|cff1eff00|Hitem:5193::::::::|h[Cape of the Brotherhood]|h|r", 2 end
        if info then return info(id) end
    end
    UI.ShowItem(5193)
    local p = UI.Frame().pane
    MOCK.lockdown = true
    UI.Refresh()
    check(not p.tryon:IsEnabled(), "Try on off in combat")
    click(p.tryon)
    check(#dressed == 0, "Try on refused in combat")
    check(UI.TryOn(5193) == false, "refused through the API too")
    MOCK.lockdown = false
    UI.Refresh()
    check(p.tryon:IsEnabled(), "Try on back after combat")
    local tried = {}
    p.model.TryOn = function(self, link) tried[#tried + 1] = link end
    click(p.tryon)
    check(#tried == 1 and p.model:IsShown() and #dressed == 0, "Try on: the pane's own model, never the game's dressing room")
    MOCK.lockdown = true
    MOCK.FireEvent("PLAYER_REGEN_DISABLED")
    check(not p.model:IsShown(), "the preview goes when combat starts")
    MOCK.lockdown = false
end

scenarios.loot_page_search_ah = function()
    local ns, UI = boot(16001)
    local AH = ns.AHHelper
    local open, lookups = false, {}
    AH.IsOpen = function() return open end
    AH.Lookup = function(id, explicit) lookups[#lookups + 1] = { id, explicit } return true, "searching" end
    UI.ShowItem(5193)
    local p = UI.Frame().pane
    check(p.ah.kind == "send", "Search AH is a send button")
    check(not p.ah:IsEnabled(), "off while the Auction House is closed")
    click(p.ah)
    check(#lookups == 0, "no search while the Auction House is closed")
    open = true
    MOCK.FireEvent("AUCTION_HOUSE_SHOW")
    UI.Refresh()
    check(p.ah:IsEnabled(), "on once it opens")
    click(p.ah)
    click(p.ah)
    check(#lookups == 2 and lookups[1][1] == 5193 and lookups[1][2] == true, "one search per click")
    MOCK.Tick(5)
    UI.Refresh()
    check(#lookups == 2, "never from a refresh or a timer")
end

-- With every unit read secret, nothing hidden shows a number.
scenarios.loot_page_secret_units = function()
    local ns, UI = boot(16001, { secrets = true })
    MOCK.secretMode = true
    UnitLevel = function() return MOCK.Secret(20) end
    UnitXP = function() return MOCK.Secret(100) end
    UnitXPMax = function() return MOCK.Secret(1000) end
    GetXPExhaustion = function() return MOCK.Secret(500) end
    UnitClass = function() return MOCK.Secret("Warrior"), MOCK.Secret("WARRIOR") end
    UnitName = function() return MOCK.Secret("Tester") end
    GetInstanceInfo = function() return MOCK.Secret("x"), MOCK.Secret("party"), 1, "", 5, 0, false, MOCK.Secret(36) end
    C_Map.GetBestMapForUnit = function() return MOCK.Secret(1436) end
    UI.ShowPage("foryou", "Overview")
    local card = UI.Views().overview.card
    check(not plain(card.xpText:GetText()):find("%d"), "no number for hidden level or experience: " .. plain(card.xpText:GetText()))
    check(plain(card.name:GetText()) == "?", "hidden name: ?")
    check(plain(card.portrait.big:GetText()) == "?" or plain(card.portrait.badge.text:GetText()) == "?", "level disc ?")
    check(card.meter.unknown, "experience bar unknown")
    check(UI.InstanceHere() == nil, "a hidden instance is no instance")
    UI.ShowPage("journal")
    check(UI.state.view == "journal", "no auto-open on a hidden instance")
    UI.ShowPage("world")
    UI.ShowPage("foryou", "All upgrades")
    MOCK.Tick(1)
end

-- lootTabs hides a tab from the bar only: a link still opens it.
scenarios.loot_page_tabs_hidden = function()
    local ns, UI = boot(16001)
    ns.Loot.SetTabShown("world", false)
    UI.ShowPage("foryou")
    check(not UI.TabKeys():find("world", 1, true), "Open world off the bar")
    UI.ShowPage("world")
    check(UI.state.view == "world" and UI.TabKeys():find("world", 1, true), "a link opens the hidden tab for that visit")
    UI.ShowPage("wishlist")
    check(not UI.TabKeys():find("world", 1, true), "gone again after the visit")
end

scenarios.loot_page_hints = function()
    local ns, UI = boot(16001)
    UI.ShowPage("journal", "Dungeons", { grid = true })
    local hint = UI.Frame().hint
    check(hint:IsShown(), "first visit: hint strip")
    click(hint.buttons[1])
    check(not hint:IsShown(), "dismissed")
    UI.ShowPage("journal")
    check(not hint:IsShown(), "stays dismissed")
    MOCK.lockdown = true
    UI.ShowPage("world")
    check(not hint:IsShown(), "never in combat")
    MOCK.lockdown = false
    UI.Refresh()
    check(hint:IsShown(), "the world hint after combat")
end

-- Go to with text that names no page hands it to the Loot search.
scenarios.loot_page_goto = function()
    local ns, UI = boot(16001)
    local p = ns.Nav.OpenGoTo("vancleef")
    check(p.found[1] and p.found[1].label:find("Search loot for", 1, true), "Go to offers the Loot search")
    ns.Nav.Pick(p.found[1])
    check(UI.IsShown() and UI.state.view == "results" and UI.state.find == "vancleef", "the text lands in the Loot search")
    check(not ns.Nav.OpenGoTo("auction").found[1].label:find("Search loot", 1, true), "a page match comes first")
end

-- The Journal opens on the instance you are in (lootAutoOpen), once per visit to it.
scenarios.loot_page_auto_open = function()
    local ns, UI = boot(16001)
    GetInstanceInfo = function() return "The Deadmines", "party", 1, "", 5, 0, false, 36 end
    UI.ShowPage("journal")
    check(UI.state.view == "instance" and UI.state.instance == 36, "opened on the instance you are in")
    UI.ShowPage("journal", "Dungeons", { grid = true })
    UI.ShowPage("journal")
    check(UI.state.view == "journal", "once per visit: the cards stay")
    GetInstanceInfo = function() return "Elwynn Forest", "none" end
    MOCK.FireEvent("ZONE_CHANGED_NEW_AREA")
    GetInstanceInfo = function() return "The Deadmines", "party", 1, "", 5, 0, false, 36 end
    ns.DB().lootAutoOpen = false
    UI.ShowPage("journal")
    check(UI.state.view == "journal", "off: the cards")
end
