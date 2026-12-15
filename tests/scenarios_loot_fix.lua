-- Loot page fixes: item requests (on screen only, paced, never
-- repeated, timed out), the pressed-item rule on every pooled button, no
-- dressing room or chat box from addon code (Try on is the pane's own model),
-- the search (index in steps on first focus, debounced, top results without
-- a full sort), drops you saw (pick pocket, hidden quality, size cap), quest
-- rewards in For you, wings and auto-open, Usable by me / not for you, the
-- hint switch, the tooltip preview, Where from? on other pages, Home's line,
-- faction-aware ranking, a rare's full drop list, the "marked" tag.
local scenarios, T = ...
local check = T.check

local function boot(iface, opts)
    local ns = T.boot(iface, opts)
    check(ns.LootUI and ns.Loot and ns.LOOT_DATA, "Loot page and data loaded")
    return ns, ns.LootUI
end
local function find(list, fn) for _, v in ipairs(list or {}) do if fn(v) then return v end end end
local function click(b, button) b:Fire("OnClick", button or "LeftButton") end
local function press(b, button) b:Fire("OnMouseDown", button or "LeftButton") end
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function printed(pattern)
    for _, l in ipairs(MOCK.prints) do if plain(l):find(pattern, 1, true) then return true end end
    return false
end

-- Requests counted per id; nothing is cached.
local function requests()
    local r = { n = 0, by = {}, order = {} }
    C_Item.IsItemDataCachedByID = function() return false end
    C_Item.RequestLoadItemDataByID = function(id)
        r.n = r.n + 1
        r.by[id] = (r.by[id] or 0) + 1
        r.order[#r.order + 1] = id
    end
    return r
end

---------------------------------------------------------------------------
-- Items: on screen only, a few per frame, each once, failures never again
---------------------------------------------------------------------------
scenarios.loot_fix_item_requests = function()
    local ns, UI = boot(16001)
    local r = requests()
    UI.ShowPage("journal", nil, { instance = 36 })
    check(r.n == 0, "nothing asked in the frame the page draws")
    MOCK.Tick(0.02)
    check(r.n > 0 and r.n <= 4, "a few per frame: " .. r.n)
    for _ = 1, 20 do MOCK.Tick(0.02) end
    local drawn = #UI.Views().instance.scroll:Used("drop")
    check(r.n <= drawn + #UI.Views().instance.scroll:Used("reward"), "only rows on screen asked (" .. r.n .. ")")
    -- Every answer a failure: never asked again, no redraw for it.
    local before = ns.Data.Version("lootItems")
    for _, id in ipairs(r.order) do MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", id, false) end
    check(ns.Data.Version("lootItems") == before, "a failed load does not redraw")
    local n = r.n
    for _ = 1, 5 do
        ns.Data.Changed("lootItems")
        MOCK.Tick(1.5)
        UI.Refresh()
    end
    check(r.n == n, "no request loop after failures (" .. r.n .. " vs " .. n .. ")")
    for id, c in pairs(r.by) do check(c == 1, "item " .. id .. " asked once") end
    -- A success redraws.
    UI.ShowPage("journal", nil, { instance = 409 })
    for _ = 1, 10 do MOCK.Tick(0.02) end
    local okId = r.order[#r.order]
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", okId, true)
    check(ns.Data.Version("lootItems") > before, "a loaded item redraws")
    -- Unanswered requests give their slot back.
    MOCK.Tick(11)
    check(UI.WantState().pendingN == 0, "unanswered requests time out")
end

-- A big wishlist asks only for the rows the list draws.
scenarios.loot_fix_wishlist_requests = function()
    local ns, UI = boot(16001)
    local r = requests()
    local idx = ns.Loot.SearchIndex()
    local n = 0
    for i = 1, idx.n do
        if idx.kind[i] == "item" and n < 300 then n = n + 1 ns.Loot.SetWish(idx.id[i], true) end
    end
    UI.ShowPage("wishlist")
    for _ = 1, 30 do MOCK.Tick(0.02) end
    check(r.n > 0 and r.n <= 40, "only visible wishlist rows asked: " .. r.n .. " of 300")
    -- Show all: the same.
    r.n = 0
    UI.ShowPage(nil, nil, { find = "of" })
    for _ = 1, 30 do MOCK.Tick(0.02) end
    check(r.n <= 40, "results: visible rows only (" .. r.n .. ")")
end

-- Without IsItemDataCachedByID the generated rows serve: no GetItemInfo storm.
scenarios.loot_fix_no_cache_api = function()
    local ns, UI = boot(16001, { playerLevel = 30 })
    C_Item.IsItemDataCachedByID = nil
    C_Item.GetItemInfo = nil
    local calls = 0
    GetItemInfo = function() calls = calls + 1 return nil end
    UI.ShowPage("foryou", "All upgrades")
    UI.ShowPage("journal", nil, { instance = 36 })
    check(calls == 0, "no GetItemInfo per listed item (" .. calls .. ")")
    check(#UI.Views().instance.scroll:Entries("drop") > 0, "the rows still list, from the data")
end

---------------------------------------------------------------------------
-- The pressed-item rule on the star and every pooled waypoint button
---------------------------------------------------------------------------
scenarios.loot_fix_press_rule = function()
    local ns, UI = boot(16001, { playerLevel = 10 })
    local L = ns.Loot
    UI.ShowPage("journal", nil, { instance = 36 })
    local rows = UI.Views().instance.scroll:Used("drop")
    local r, a, b = rows[1], rows[1].itemId, rows[2].itemId
    press(r.star)
    UI.FillDrop(r, { item = b, chance = 1 })      -- a redraw under the press
    click(r.star)
    check(not L.Wish(a) and not L.Wish(b), "star: the list changed under the click, nothing wished")
    press(r.star)
    click(r.star)
    check(L.Wish(b), "star: a clean click wishes the row's item")
    -- Waypoint buttons: a redraw between press and release marks nothing.
    local marks = {}
    L.Waypoint = function(...) marks[#marks + 1] = { ... } return true end
    local head = UI.Views().instance.head
    press(head.mark)
    head.inst = L.Instance(409)
    click(head.mark)
    check(#marks == 0, "Mark entrance: another instance under the release, nothing marked")
    head.inst = L.Instance(36)
    press(head.mark) click(head.mark)
    check(#marks == 1, "Mark entrance: one marker on a clean click")
    local q = UI.Views().instance.scroll:Used("quest")[1]
    if q and q.mark:IsEnabled() then
        local other = L.Quest(166)
        press(q.mark)
        q.quest = (q.quest.id == other.id) and L.Quests(36)[2] or other
        click(q.mark)
        check(#marks == 1, "Mark giver: changed quest, nothing marked")
    end
    -- Rare card and mob heading in Open world.
    UI.ShowZone(1411)
    local v = UI.Views().world
    local cards = v.scroll:Used("rare")
    check(#cards >= 1, "rare cards")
    local c = cards[1]
    press(c.map)
    local other = find(L.Rares(1411), function(x) return x.id ~= c.creature.id end) or { id = -1, camps = {} }
    c.creature = other
    click(c.map)
    check(#marks == 1, "Show on map (rare): another rare under the release, nothing marked")
    local h = find(v.scroll:Used("boss"), function(x) return x.creature and x.btn:IsShown() end)
    if h then
        press(h.btn)
        h.creature = { id = -5, camps = { { x = 0.5, y = 0.5 } }, name = "x" }
        click(h.btn)
        check(#marks == 1, "Show on map (mob): changed creature, nothing marked")
    end
end

---------------------------------------------------------------------------
-- No dressing room or chat box from addon code; Ctrl-click in combat
---------------------------------------------------------------------------
scenarios.loot_fix_modified_clicks = function()
    local ns, UI = boot(16001)
    local dressed, inserted, opened = 0, {}, 0
    DressUpItemLink = function() dressed = dressed + 1 end
    HandleModifiedItemClick = function() dressed = dressed + 100 end
    ChatFrame_OpenChat = function() opened = opened + 1 end
    ChatEdit_InsertLink = function(link) inserted[#inserted + 1] = link return true end
    GetItemInfo = function(id)
        if id == 5193 then return "Cape of the Brotherhood", "|cff1eff00|Hitem:5193::::::::|h[Cape of the Brotherhood]|h|r", 2 end
    end
    local mod = {}
    IsModifiedClick = function(kind) return mod[kind] == true end
    UI.ShowPage("journal", nil, { instance = 36 })
    local v = UI.Views().instance
    v.scroll:Reveal(find(v.scroll:Entries("drop"), function(e) return e.data.item == 5193 end))
    local cape = find(v.scroll:Used("drop"), function(r) return r.itemId == 5193 end)
    MOCK.lockdown = true
    mod.DRESSUP = true
    press(cape) click(cape)
    check(dressed == 0 and UI.state.preview == nil, "Ctrl-click in combat: no dressing room, no preview")
    check(printed("Try on waits until combat ends"), "says why")
    mod.DRESSUP, mod.CHATLINK = nil, true
    press(cape) click(cape)
    check(#inserted == 1 and dressed == 0, "Shift-click in combat: the link into the open chat line only")
    MOCK.lockdown = false
    mod.CHATLINK, mod.DRESSUP = nil, true
    press(cape) click(cape)
    check(dressed == 0 and UI.state.preview == 5193, "Ctrl-click out of combat: the pane's own preview")
    -- Link in chat with no chat line open: says so, opens nothing.
    ChatEdit_InsertLink = function() return false end
    local ok = ns.Loot.LinkInChat(5193)
    check(not ok and opened == 0 and printed("open the chat box first"), "no chat line: a hint, never ChatFrame_OpenChat")
end

-- Forever (build 71139) has no global GetItemInfo, only C_Item.GetItemInfo:
-- links, Link in chat and a typed name still work.
scenarios.loot_fix_item_info_c_item_only = function()
    local ns = boot(16001)
    GetItemInfo = nil
    local link = "|cff1eff00|Hitem:5193::::::::|h[Cape of the Brotherhood]|h|r"
    local asked = 0
    C_Item.GetItemInfo = function(what)
        asked = asked + 1
        if what == 5193 or what == "Cape of the Brotherhood" then return "Cape of the Brotherhood", link, 2 end
    end
    C_Item.GetItemNameByID = nil
    local inserted = {}
    ChatEdit_InsertLink = function(l) inserted[#inserted + 1] = l return true end
    check(ns.Loot.ItemLink(5193) == link, "the link comes from C_Item.GetItemInfo")
    check(ns.Loot.ItemName(5193) == "Cape of the Brotherhood", "the name too")
    check(ns.Loot.FindItem("Cape of the Brotherhood") == 5193, "a typed name is found")
    check(ns.Loot.LinkInChat(5193) == true and inserted[1] == link, "Link in chat works")
    local menu = ns.Loot.ItemMenu(nil, 5193)
    check(menu and menu.items[1].disabled == false, "Link in chat is not greyed out")
    check(asked > 0, "C_Item.GetItemInfo was asked")
    -- Neither: nothing breaks, nil as before.
    C_Item.GetItemInfo = nil
    check(ns.Loot.ItemLink(5193) == nil, "no item info at all: no link, no error")
end

---------------------------------------------------------------------------
-- Search: index in steps on first focus, debounced, top results only
---------------------------------------------------------------------------
scenarios.loot_fix_search = function()
    local ns, UI = boot(16001)
    debugprofilestop = TALOD_CPU_MS or function() return os.clock() * 1000 end   -- frames exist: work is spread
    UI.ShowPage("foryou")
    check(not UI.IndexReady(), "no index at login or on open")
    local box = UI.Frame().search
    box:Fire("OnEditFocusGained")
    check(not UI.IndexReady(), "first focus: the index builds in the background, not in this frame")
    box:SetText("vancleef")
    box:Fire("OnTextChanged")
    local quick = _G[ns.FRAME .. "LootSearchResults"]
    check(not (quick and quick:IsShown()), "nothing drawn on the keystroke itself")
    for _ = 1, 400 do
        MOCK.Tick(0.05)
        if UI.IndexReady() then break end
    end
    check(UI.IndexReady(), "the index is built in steps")
    MOCK.Tick(0.3)
    quick = _G[ns.FRAME .. "LootSearchResults"]
    check(quick and quick:IsShown(), "instant results after the pause")
    -- One letter: no instant list of thousands.
    box:SetText("a")
    box:Fire("OnTextChanged")
    MOCK.Tick(0.3)
    check(plain(quick.list.items[1].text):find("one more letter", 1, true), "one letter waits for the next")
    debugprofilestop = nil
    -- The bucketed search keeps Loot.Search's order.
    for _, q in ipairs({ "de", "the", "brotherhood", "e" }) do
        local mine = UI.SearchTop(q, 60)
        local theirs = ns.Loot.Search(q, nil, 60)
        local same = #mine == #theirs
        for i = 1, math.min(#mine, #theirs) do
            if mine[i].kind ~= theirs[i].kind or mine[i].id ~= theirs[i].id then same = false end
        end
        check(same, "same order as Loot.Search for '" .. q .. "'")
    end
    local _, counts = UI.SearchTop("e", 5)
    check(counts.all > 100 and #UI.SearchTop("e", 5) == 5, "counts every match, returns the top few")
end

---------------------------------------------------------------------------
-- Tooltip rows kept per item
---------------------------------------------------------------------------
scenarios.loot_fix_tooltip_memo = function()
    local ns = boot(16001)
    local L = ns.Loot
    local a = L.Sources(5193)
    check(a == L.Sources(5193), "sources kept per item")
    check(find(a, function(r) return r.name == "Edwin VanCleef" and r.chance == 30 end), "with the chance")
    check(L.DropChance(639, 5193) == 30 and L.DropChance(639, 1) == nil, "one creature's chance, unknown = nil")
end

---------------------------------------------------------------------------
-- Drops you saw: pick pocket, hidden quality, size cap
---------------------------------------------------------------------------
scenarios.loot_fix_seen_safety = function()
    local ns = boot(16001)
    local L = ns.Loot
    TALODDB.lootRecordDrops = true
    local function corpse(guid) return { { id = 5193, quality = 3, sources = { { guid = guid, npc = 639 } } } } end
    MOCK.FireEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", 921)
    L.Record(corpse("Creature-0-1-2-3-4-639-A1"))
    check(L.Kills(639) == 0 and L.Seen(5193) == 0, "pick pocket: no kill, no drop")
    MOCK.Tick(5)
    L.Record(corpse("Creature-0-1-2-3-4-639-A1"))
    check(L.Kills(639) == 1 and L.Seen(5193) == 1, "the corpse later counts (the GUID was not marked looted)")
    -- A living target as the source: not a corpse.
    UnitGUID = function(u) if u == "target" then return "Creature-0-1-2-3-4-639-A2" end end
    UnitIsDead = function() return false end
    L.Record(corpse("Creature-0-1-2-3-4-639-A2"))
    check(L.Kills(639) == 1, "a living source is not a kill")
    UnitIsDead = function() return true end
    L.Record(corpse("Creature-0-1-2-3-4-639-A2"))
    check(L.Kills(639) == 2, "dead: counted")
    -- Hidden quality: the data's quality, else not counted.
    L.Record({ { id = 999998, quality = nil, sources = { { guid = "Creature-0-1-2-3-4-639-A3", npc = 639 } } } })
    check(L.Seen(999998) == 0, "unknown item of hidden quality: not counted as uncommon")
    L.Record({ { id = 5193, quality = nil, sources = { { guid = "Creature-0-1-2-3-4-639-A4", npc = 639 } } } })
    check(L.Seen(5193) == 3, "hidden quality: the data says uncommon or better")
    -- Size cap: the creatures looted longest ago go (a save that grew over years, read this session).
    ns = boot(16001)
    L = ns.Loot
    TALODDB.lootSeen = { kills = {}, items = {} }
    local d = TALODDB.lootSeen
    for i = 1, L.MAX_CREATURES + 50 do
        d.kills[100000 + i] = ns.Store.PackList({ 1, i, i, 1 }, 4, "|")
    end
    L.Record({ { id = 5193, quality = 3, sources = { { guid = "Creature-0-1-2-3-4-639-A5", npc = 639 } } } })
    local n = 0
    for _ in pairs(d.kills) do n = n + 1 end
    check(n <= L.MAX_CREATURES, "capped: " .. n)
    check(d.kills[639] and not d.kills[100001], "the newest kept, the oldest gone")
end

---------------------------------------------------------------------------
-- The "Loot page" key without the page's files says why
---------------------------------------------------------------------------
scenarios.loot_fix_binding_message = function()
    local ns = boot(16001)
    ns.Loot, ns.LootUI = nil, nil
    _G[ns.FRAME .. "LootButton"]:Click()
    check(printed("opens after a game restart"), "the key says why")
end

---------------------------------------------------------------------------
-- Quest rewards in For you, sorted as certain
---------------------------------------------------------------------------
scenarios.loot_fix_quest_rewards = function()
    local ns, UI = boot(16001, { playerLevel = 20 })
    local quest = UI.Candidates(20, "quest", "all")
    check(#quest > 0, "quest rewards reach For you at level 20 (" .. #quest .. ")")
    local q = ns.Loot.Quest(166)
    check(find(quest, function(c) return c.item == q.choice[1] end), "The Defias Brotherhood's rewards listed")
    local all = UI.Candidates(20, "all", "all")
    local seenUnknown = false
    for _, c in ipairs(all) do
        if c.source ~= "quest" and type(c.chance) ~= "number" then seenUnknown = true end
        if c.source == "quest" then check(not seenUnknown, "quest rewards sort before unknown chances") end
    end
    check(all[1].source == "quest" or (all[1].chance or 0) >= 100, "a certain reward first")
    UI.ShowPage("foryou", "All upgrades")
    check(not plain(UI.Views().upgrades.note:GetText()):find(" 0 items", 1, true), "upgrades listed")
end

---------------------------------------------------------------------------
-- Wings and auto-open
---------------------------------------------------------------------------
local function wingMap(ns, word)
    for _, inst in ipairs(ns.Loot.Instances()) do
        if inst.map and #ns.Loot.InstancesOnMap(inst.map) > 1 and inst.name:lower():find(word, 1, true) then
            return inst.map, inst
        end
    end
end

scenarios.loot_fix_wings = function()
    local ns, UI = boot(16001, { playerLevel = 40 })
    local cases = { { "cathedral", "Crusader's Chapel" }, { "library", "Huntsman's Cloister" }, { "graveyard", "Chamber of Atonement" },
        { "north", "Gordok Commons" }, { "west", "Capital Gardens" }, { "east", "Warpwood Quarter" }, { "upper", "Hall of Blackhand" },
        { "lower", "Hordemar City" }, { "main gate", "King's Square" }, { "service entrance", "Slaughter Square" } }
    for _, c in ipairs(cases) do
        local map, want = wingMap(ns, c[1])
        if map then
            GetInstanceInfo = function() return "x", "party", 1, "", 5, 0, false, map end
            MOCK.subzone = c[2]
            check(UI.InstanceHere() == want.id, c[2] .. " -> " .. want.name .. " (got " .. tostring(UI.InstanceHere()) .. ")")
        end
    end
    -- A subzone that names no wing: the wings to pick from, no guess.
    local map = wingMap(ns, "cathedral")
    GetInstanceInfo = function() return "x", "party", 1, "", 5, 0, false, map end
    MOCK.subzone = "Somewhere"
    local here, wings = UI.InstanceHere()
    check(here == nil and wings and #wings > 1, "unknown subzone: no wing guessed")
    UI.ShowPage("journal")
    check(UI.state.view == "journal" and #UI.Views().journal.scroll:Used("card") >= #wings, "the Journal lists the wings to pick")
    MOCK.subzone = nil
end

scenarios.loot_fix_auto_open_any = function()
    local ns, UI = boot(16001)
    GetInstanceInfo = function() return "The Deadmines", "party", 1, "", 5, 0, false, 36 end
    UI.ShowPage("foryou", "Overview")
    check(UI.state.view == "instance" and UI.state.instance == 36, "any open inside an instance: the Journal on it")
    UI.Frame():Hide()
    UI.ShowPage("foryou", "Overview")
    check(UI.state.view == "overview", "once per visit")
    ns.DB().lootAutoOpen = false
end

---------------------------------------------------------------------------
-- Usable by me / not for you
---------------------------------------------------------------------------
scenarios.loot_fix_usable = function()
    local ns, UI = boot(16001, { playerLevel = 20 })
    local L = ns.Loot
    -- A cloth-only character (a mage).
    local known = { [9078] = true, [227] = true, [1180] = true, [5009] = true }
    IsPlayerSpell = function(id) return known[id] == true end
    -- Find a plate or mail item and a cloth item in the Deadmines.
    local hard, soft
    for _, r in ipairs(L.Drops("instance", 36)) do
        local it = L.Item(r.item)
        if it and it.class == 4 and (it.subclass == 3 or it.subclass == 4 or it.subclass == 2) then hard = hard or r.item end
        if it and it.class == 4 and it.subclass == 1 then soft = soft or r.item end
    end
    check(hard and L.Usable(hard) == false, "leather/mail/plate: not usable")
    check(not soft or L.Usable(soft) == true, "cloth: usable")
    UI.ShowPage("journal", nil, { instance = 36 })
    local v = UI.Views().instance
    local all = #v.scroll:Entries("drop")
    click(UI.Frame().usableBtn)
    check(UI.UsableOnly(), "Only what I can use on")
    local left = #v.scroll:Entries("drop")
    check(left < all and not find(v.scroll:Entries("drop"), function(e) return e.data.item == hard end), "unusable drops hidden")
    click(UI.Frame().usableBtn)
    -- A client that does not answer these spells: nothing counts as unusable.
    IsPlayerSpell = function() return false end
    check(L.Usable(hard) == nil, "Cloth unknown: unknown, never 'not for you'")
    IsPlayerSpell = nil
    IsSpellKnown = nil
    check(L.Usable(hard) == nil, "no API: unknown")
    -- Rare cards: "not for you" only on a known false.
    IsPlayerSpell = function(id) return known[id] == true end
    local r = UI.FillDrop and UI.Views().instance.scroll:Used("drop")[1]
    UI.FillDrop(r, { item = hard })
    check(r.notForYou and r.gain:GetText() == "not for you" and r.gain.tone == "plain", "not for you: a plain tag in the gain's place")
    IsPlayerSpell = function() return false end
    UI.FillDrop(r, { item = hard })
    check(not r.notForYou, "unknown usability: never 'not for you'")
end

---------------------------------------------------------------------------
-- One switch brings the hint strips back; tooltip preview; Home line
---------------------------------------------------------------------------
scenarios.loot_fix_hints_switch = function()
    local ns, UI = boot(16001)
    UI.ShowPage("journal", "Dungeons", { grid = true })
    local hint = UI.Frame().hint
    click(hint.buttons[1])
    check(not hint:IsShown(), "dismissed")
    ns.DB().pageHints = false
    UI.ShowPage("world")
    check(not hint:IsShown(), "switch off: no hint strip anywhere")
    ns.DB().pageHints = true
    check(UI.ResetHints() >= 1, "switch on again: dismissed hints come back")
    UI.ShowPage("journal", "Dungeons", { grid = true })
    check(hint:IsShown(), "the Journal hint is back")
    check(ns.Options.SETTINGS and find(ns.Options.SETTINGS, function(s) return s.key == "pageHints" end), "one home: Settings › General")
end

scenarios.loot_fix_tooltip_preview = function()
    local ns = boot(16001)
    local text = plain(ns.Loot.TooltipPreview())
    check(text:find("Edwin VanCleef", 1, true) and text:find("Classic", 1, true), "preview shows the source line: " .. text)
    check(text:find("Quest reward", 1, true), "and the quest line")
    check(text:find("Gain for you", 1, true), "and the gain line")
    TALODDB.lootTipSource, TALODDB.lootTipQuests, TALODDB.lootTipWish, TALODDB.lootTipGain = false, false, false, false
    check(plain(ns.Loot.TooltipPreview()):find("every Loot line is off", 1, true), "all off: says so")
end

scenarios.loot_fix_home_status = function()
    local ns, UI = boot(16001, { playerLevel = 20 })
    local st = ns.Loot.HomeStatus()
    check(plain(st.text):find("new", 1, true), "Home: new until the page is opened")
    check(plain(st.text):find("best: ", 1, true), "Home: best place for your level")
    UI.ShowPage("foryou")
    check(plain(ns.Loot.HomeStatus().text):find("new", 1, true), "opening writes nothing: still new")
    click(UI.Frame().hint.buttons[1])
    check(not plain(ns.Loot.HomeStatus().text):find("^new"), "the new tag goes once the page's hint is read")
    check(not plain(ns.Loot.HomeStatus().text):find("where gear drops for your level", 1, true), "the note goes too")
end

---------------------------------------------------------------------------
-- Where from? on other pages; the item detail's extra lines
---------------------------------------------------------------------------
scenarios.loot_fix_where_from = function()
    local ns, UI = boot(16001)
    local spec = ns.Utils.LootMenu(nil, "|cff1eff00|Hitem:5193::::::::|h[Cape]|h|r")
    check(spec and find(spec.items, function(i) return i.label == "Where from?" end), "Where from? for an item link")
    find(spec.items, function(i) return i.label == "Where from?" end).pick()
    check(UI.state.item == 5193 and UI.IsShown(), "it opens the item detail")
    check(ns.Utils.LootMenu(nil, 5193), "and for an item id")
    local L = ns.Loot
    ns.Loot = nil
    check(ns.Utils.LootMenu(nil, 5193) == nil, "without the Loot page: no menu, the row works as before")
    ns.Loot = L
end

scenarios.loot_fix_item_detail_extra = function()
    local ns, UI = boot(16001)
    -- Worth ~x from prices you saw; seen in your groups.
    ns.Market.Stats = function(id) if id == 5193 then return { usual = 12345 } end end
    -- One group with one loot line (packed as Groups keeps it).
    local line = ns.Store.PackList({ 1790000000, "Mate", "|Hitem:5193|h[Cape]|h", 1 }, 4, "|")
    ns.Groups.Sessions = function() return { { id = 1, loot = { line } } } end
    ns.Data.Changed("groups")
    local lines = plain(table.concat(UI.OtherPages(5193), "\n"))
    check(lines:find("Worth ~", 1, true), "worth ~x")
    check(lines:find("Seen in your groups: 1 time", 1, true), "seen in your groups")
    -- An item in the data with no source: a random world drop.
    local idx = ns.Loot.SearchIndex()
    local none
    for i = 1, idx.n do
        if idx.kind[i] == "item" then
            local it = ns.Loot.Item(idx.id[i])
            if it and it.quality and it.quality >= 2 and it.slot and #ns.Loot.ItemSources(idx.id[i]) == 0 then none = idx.id[i] break end
        end
    end
    if none then
        local rows = UI.SourceRows(none)
        check(plain(rows[1].text):find("Random world drop", 1, true), "no source: a random world drop line")
    end
    check(plain(UI.SourceRows(999999)[1].text):find("No known source", 1, true), "an unknown item: no known source")
    UI.ShowItem(5193)
    check(plain(UI.Frame().pane.facts:GetText()):find("Auction House: ~", 1, true), "the pane shows it")
end

---------------------------------------------------------------------------
-- Faction, a rare's whole drop list, the marked tag
---------------------------------------------------------------------------
scenarios.loot_fix_faction_rank = function()
    local ns, UI = boot(16001, { playerLevel = 20 })
    local fits = UI.Ranked("dungeon", 20).fits
    check(#fits > 0, "dungeons fit level 20")
    check(not UI.EnemyGround(fits[1], "Alliance"), "Alliance: the best is not in Horde land (" .. fits[1].name .. ")")
    MOCK.units.player.faction = "Horde"
    local hf = UI.Ranked("dungeon", 20).fits
    check(not UI.EnemyGround(hf[1], "Horde"), "Horde: the best is not in Alliance land (" .. hf[1].name .. ")")
end

scenarios.loot_fix_rare_more = function()
    local ns, UI = boot(16001, { playerLevel = 40 })
    local L = ns.Loot
    local zone, rare
    for _, z in ipairs(L.Zones()) do
        for _, c in ipairs(L.Rares(z.id)) do
            if #L.Drops("rare", c.id) > 5 then zone, rare = z, c break end
        end
        if rare then break end
    end
    check(rare, "a rare with more than five drops")
    UI.ShowZone(zone.id)
    local v = UI.Views().world
    local card = find(v.scroll:Used("rare"), function(c) return c.creature and c.creature.id == rare.id end)
    if not card then
        UI.ShowRare(rare.id)
    else
        check(card.moreBtn:IsShown(), "+N more drops is a button")
        press(card.moreBtn) click(card.moreBtn)
    end
    check(UI.state.rare == rare.id, "it opens the rare's drops")
    check(#v.scroll:Entries("drop") == #L.Drops("rare", rare.id), "every drop listed")
    UI.ShowRare(nil)
    check(UI.state.rare == nil, "back to the zone")
end

scenarios.loot_fix_marked = function()
    local ns, UI = boot(16001, { playerLevel = 10 })
    local L = ns.Loot
    local ours
    L.Waypoint = function(map, x, y) ours = { map = map, x = x, y = y } return true end
    L.OurWaypoint = function() return ours end
    UI.ShowZone(1411)
    local v = UI.Views().world
    local c = v.scroll:Used("rare")[1]
    check(not c.marked:IsShown(), "no tag before a click")
    press(c.map) click(c.map)
    c = find(v.scroll:Used("rare"), function(x) return x.creature and x.creature.id == UI.state.marked.id end)
    check(c and c.marked:IsShown() and c.marked:GetText() == "marked", "marked once our marker is on its camp")
    ours = nil
    UI.Refresh()
    c = find(v.scroll:Used("rare"), function(x) return x.creature and x.creature.id == UI.state.marked.id end)
    check(not c.marked:IsShown(), "gone when the marker is not ours any more")
end

-- /talod loot with a whole instance name.
scenarios.loot_fix_command_names = function()
    local ns, UI = boot(16001)
    ns.Loot.Slash("loot", "molten core")
    check(UI.state.view == "instance" and UI.state.instance == 409, "a two-word name opens it")
    ns.Loot.Slash("loot", "journal dm")
    check(UI.state.instance == 36, "journal <short name>")
end

---------------------------------------------------------------------------
-- Shared drops, umbrella names, certain quest rewards (the data's new rows)
---------------------------------------------------------------------------
scenarios.loot_fix_shared_drops = function()
    local ns, UI = boot(16001, { playerLevel = 30 })
    local L = ns.Loot
    -- A place with shared drops.
    local place
    for _, inst in ipairs(L.Instances()) do
        if #L.Drops("shared", inst.id) > 0 then place = inst break end
    end
    check(place, "an instance with shared drops")
    UI.ShowInstance(place.id)
    local v = UI.Views().instance
    local line = v.scroll:Used("shared")[1]
    check(line, "one collapsed line")
    local before = #v.scroll:Entries("drop")
    press(line) click(line)
    check(UI.state.sharedOpen == place.id, "a click opens it")
    check(#v.scroll:Entries("drop") == before + #L.Drops("shared", place.id), "its drops listed under it")
    -- A shared source is a place: the item detail and the tooltip never read it as a creature.
    local item = L.Drops("shared", place.id)[1].item
    local rows = UI.SourceRows(item)
    local shared = find(rows, function(r) return r.label == "Shared" end)
    check(shared and plain(shared.text):find("Shared drop in", 1, true), "item detail: shared drop in <place>")
    local seenCalls = 0
    local seenFrom = L.SeenFrom
    L.SeenFrom = function(i, c) seenCalls = seenCalls + 1 return seenFrom(i, c) end
    local lines = {}
    local tip = {}
    function tip:SetText(t) lines[#lines + 1] = plain(t) end
    function tip:AddLine(t) lines[#lines + 1] = plain(t) end
    function tip:AddDoubleLine(l, r) lines[#lines + 1] = plain(tostring(l) .. " " .. tostring(r)) end
    function tip:Show() end
    ns.Tooltip.ItemLines(tip, item)
    local sharedOnly = true
    for _, src in ipairs(L.Sources(item)) do if src.kind ~= "shared" then sharedOnly = false end end
    if sharedOnly then check(seenCalls == 0, "no seen counts on a place id") end
    check(find(lines, function(l) return l:find("Shared drop", 1, true) end), "tooltip: shared drop line")
    L.SeenFrom = seenFrom
end

scenarios.loot_fix_umbrella_command = function()
    local ns, UI = boot(16001, { playerLevel = 40 })
    ns.Loot.Slash("loot", "sm")
    check(UI.state.view == "instance" and UI.state.wings and #UI.state.wings == 4, "sm: the first wing, four to pick")
    local v = UI.Views().instance
    local btns = {}
    for _, c in ipairs(v.chips) do if c:IsShown() then btns[#btns + 1] = c end end
    check(#btns == 4, "a JUMP TO chip per wing")
    local other = find(btns, function(b) return b.wing ~= UI.state.instance end)
    local want = other.wing
    press(other) click(other)
    check(UI.state.instance == want and UI.state.wings, "another wing, the picker stays")
    ns.Loot.Slash("loot", "dire maul")
    check(UI.state.wings and #UI.state.wings == 3, "dire maul: three wings")
    ns.Loot.Slash("loot", "strat")
    check(UI.state.instance == 3291 and #UI.state.wings == 2, "strat: Main Gate, Service Entrance to pick")
    ns.Loot.Slash("loot", "dm")
    check(UI.state.instance == 36 and not UI.state.wings, "dm: the Deadmines, no picker")
end

scenarios.loot_fix_guaranteed_wish = function()
    local ns, UI = boot(16001)
    local L = ns.Loot
    -- An item both a quest reward and a drop: the wishlist sends you to the certain quest.
    local idx = L.SearchIndex()
    local both
    for i = 1, idx.n do
        if idx.kind[i] == "item" then
            local src = L.Sources(idx.id[i])
            local q, d = false, false
            for _, r in ipairs(src) do
                if r.kind == "quest" then q = true elseif r.kind ~= "crafted" and r.kind ~= "shared" and (r.chance or 0) < 100 then d = true end
            end
            if q and d then both = idx.id[i] break end
        end
    end
    if both then
        L.SetWish(both, true)
        local w = UI.WishData()
        check(find(w.groups, function(g) return g.kind == "quests" end), "a quest reward (certain) beats a chance drop")
    end
    check(find(L.Sources(5193), function(r) return r.chance == 30 end), "drop rows keep their chance")
end
