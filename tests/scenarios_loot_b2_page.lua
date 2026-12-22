-- Release B, phase 3 on the page: Journal quests with their status and
-- chains, the boss model beside its heading, the results view's
-- per-category lists, Upgrades only on search results and the Wishlist,
-- "damage only" on gains, the one-time Home note for Rate by.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function find(list, fn)
    for _, v in ipairs(list or {}) do if fn(v) then return v end end
end
local function click(b) b:Fire("OnClick", "LeftButton") end

-- The game's quest log, played: done[id] = true, log[id] = objectives complete?
local function questLog(done, log)
    C_QuestLog = C_QuestLog or {}
    C_QuestLog.IsQuestFlaggedCompleted = function(id) return done[id] == true end
    C_QuestLog.GetLogIndexForQuestID = function(id) if log[id] ~= nil then return 3 end return nil end
    C_QuestLog.IsComplete = function(id) return log[id] == true end
end

---------------------------------------------------------------------------
-- Journal quests: status from the quest log (in log, ready, done, available,
-- locked), chain steps, giver / turn-in / next step with Mark buttons (one
-- waypoint per click, none in combat, never from a tick).
---------------------------------------------------------------------------
local function questStatus(iface)
    local ns = boot(iface, { playerLevel = 20 })
    local L, UI = ns.Loot, ns.LootUI
    MOCK.units.player.level = 20
    MOCK.units.player.faction = "Alliance"
    -- The Defias Brotherhood (166): six earlier steps in the generated chain.
    local q = L.Quest(166)
    check(q and #q.chain == 6 and q.chain[1].id == 65 and q.chain[6].id == 155, "the chain's six steps, first step first")
    check(q.chain[1].giver and q.chain[1].giver.zone == 1436, "a step's giver and where it stands")
    local done, log = {}, {}
    questLog(done, log)
    local st, why = L.QuestStatus(166)
    check(st == "locked" and tostring(why):find("The Defias Brotherhood", 1, true), "an earlier step not done: locked (" .. tostring(why) .. ")")
    for _, s in ipairs(q.chain) do done[s.id] = true end
    check(L.QuestStatus(166) == "available", "every step done: available")
    MOCK.units.player.level = 10
    st, why = L.QuestStatus(166)
    check(st == "locked" and why == "level 14", "below its level: locked (" .. tostring(why) .. ")")
    MOCK.units.player.level = 20
    MOCK.units.player.faction = "Horde"
    st, why = L.QuestStatus(166)
    check(st == "locked" and why == "Alliance only", "the other side's: locked (" .. tostring(why) .. ")")
    MOCK.units.player.faction = "Alliance"
    log[166] = false
    check(L.QuestStatus(166) == "log", "in your log")
    log[166] = true
    check(L.QuestStatus(166) == "ready", "objectives done: ready to turn in")
    log[166], done[166] = nil, true
    check(L.QuestStatus(166) == "done", "done")
    -- Unreadable: "?", never a guess.
    local saved = C_QuestLog
    C_QuestLog = nil
    IsQuestFlaggedCompleted, GetQuestLogIndexByID = nil, nil
    check(L.QuestStatus(166) == nil, "no quest API: status ?")
    C_QuestLog = saved
    -- The page: the row's tag, the chain line, Mark giver / turn-in / next step.
    done[166], done[155], done[142] = nil, nil, nil
    UI.ShowInstance(36)
    local v = UI.Views().instance
    local head = find(v.questScroll:Used("quest"), function(h) return h.quest and h.quest.id == 166 end)
    check(head and head.status == "locked", "the quest row: locked")
    check(find(v.questScroll:Used("title"), function(t) return plain(t.text:GetText()):find("LOCKED", 1, true) end), "under its group: LOCKED")
    local chain = head
    check(chain.steps and #chain.steps == 6 and plain(chain.meta:GetText()):find("of 7", 1, true), "the chain: " .. plain(chain.meta:GetText()))
    check(chain.next and chain.next.id == 142, "next step: the first one not done")
    local marks = {}
    local was = L.Waypoint
    L.Waypoint = function(...) marks[#marks + 1] = { ... } return true end
    click(chain.mark)
    check(#marks == 1 and marks[1][1] == chain.next.giver.zone, "Mark next step: one waypoint")
    click(head.mark)
    check(#marks == 2, "one more per click")
    if head.turnin:IsEnabled() then
        click(head.turnin)
        check(#marks == 3, "Mark turn-in: one more")
    end
    local n = #marks
    for _ = 1, 5 do MOCK.Tick(1) end
    check(#marks == n, "never from a tick")
    MOCK.lockdown = true
    UI.Refresh()
    check(not head.mark:IsEnabled() and not chain.mark:IsEnabled() and not head.turnin:IsEnabled(), "no Mark buttons in combat")
    click(chain.mark)
    check(#marks == n, "in combat: no waypoint")
    MOCK.lockdown = false
    L.Waypoint = was
end
scenarios.loot_b2_quest_status_era = function() questStatus(11509) end
scenarios.loot_b2_quest_status_forever = function() questStatus(16001) end

---------------------------------------------------------------------------
-- Boss model beside its heading: on hover, kept by a click (select).
---------------------------------------------------------------------------
scenarios.loot_b2_boss_model = function()
    local ns = boot(16001, { playerLevel = 20 })
    local UI = ns.LootUI
    UI.ShowInstance(36)
    local v = UI.Views().instance
    local heads = v.scroll:Used("boss")
    local h = find(heads, function(x) return x.display and x.bossId end)
    local other = find(heads, function(x) return x.display and x.bossId and x ~= h end)
    check(h and other, "headings with display ids")
    check(UI.BossModel() == nil or not UI.BossModel():IsShown(), "no model before a hover")
    h:Fire("OnEnter")
    local m = UI.BossModel()
    check(m and m:IsShown() and m.display == h.display and m.bossId == h.bossId, "hover: the boss's model")
    check(m:GetObjectType() == "PlayerModel", "a model frame")
    h:Fire("OnLeave")
    check(not m:IsShown(), "pointer gone: hidden")
    h:Fire("OnMouseUp", "LeftButton")
    check(m:IsShown() and UI.state.boss == h.bossId, "click: selected, the model stays")
    other:Fire("OnEnter")
    check(m.display == other.display, "hover another: its model")
    other:Fire("OnLeave")
    check(m:IsShown() and m.display == h.display, "back to the selected boss")
    local selId = h.bossId
    UI.Refresh()   -- pooled headings may now show other bosses: compare by id
    check(m:IsShown() and m.bossId == selId, "kept through a redraw")
    v.scroll:Reveal(find(v.scroll:Entries("boss"), function(e) return e.data.boss == nil end))
    local trash = find(v.scroll:Used("boss"), function(x) return plain(x.name:GetText()) == "From the soldiers in every wing" end)
    trash:Fire("OnEnter")
    check(not m:IsShown(), "trash: no model")
    trash:Fire("OnLeave")
    v.scroll:Reveal(find(v.scroll:Entries("boss"), function(e) return e.data.boss and e.data.boss.id == UI.state.boss end))
    local sel = find(v.scroll:Used("boss"), function(x) return x.bossId == UI.state.boss end)
    sel:Fire("OnMouseUp", "LeftButton")
    check(not m:IsShown() and UI.state.boss == nil, "a second click lets it go")
    -- A client whose model refuses the display id: no error, no model.
    m.SetDisplayInfo = function() error("no such display") end
    m.display = nil
    local any = find(v.scroll:Used("boss"), function(x) return x.display and x.bossId end)
    check(UI.ShowBossModel(any) == false and not m:IsShown(), "a refused display id: hidden, no error")
end

---------------------------------------------------------------------------
-- The results view's per-category lists: columns, filters; unknowns left
-- out and counted; Upgrades only on search results and the Wishlist.
---------------------------------------------------------------------------
scenarios.loot_b2_result_lists = function()
    local ns = boot(16001, { playerLevel = 20 })
    local L, UI = ns.Loot, ns.LootUI
    MOCK.units.player.faction = "Alliance"
    UI.ShowAll("defias")
    local v = UI.Views().results
    check(v and v:IsShown(), "results view")
    -- Items: Slot, Gain, Level, Source; filters slot / quality / level / source.
    UI.state.chip = "item"
    UI.Refresh()
    check(v.layoutChip == "item" and v.list.labelWidth == UI.RESULT_COLUMNS.item.labelWidth, "item columns")
    local n0 = #v.list.items
    check(n0 > 1, "items found: " .. n0)
    check(v.filterBtns[1]:IsShown() and v.filterBtns[4]:IsShown(), "four filter buttons")
    UI.ResultFilter("item", "quality", 3)
    UI.Refresh()
    local nq = 0
    for _, it in ipairs(v.list.items) do
        if it.result then
            nq = nq + 1
            local f = UI.ResultFacts(it.result)
            check(f.quality and f.quality >= 3, "rare and better only: " .. tostring(it.result.label))
        end
    end
    check(nq < n0, "fewer: " .. nq)
    UI.ResultFilter("item", "quality", "all")
    UI.ResultFilter("item", "source", "quest")
    UI.Refresh()
    for _, it in ipairs(v.list.items) do
        if it.result then check(UI.ResultFacts(it.result).sources.quest, "quest rewards only: " .. tostring(it.result.label)) end
    end
    UI.ResultFilter("item", "source", "all")
    UI.ResultFilter("item", "slot", "chest")
    UI.Refresh()
    for _, it in ipairs(v.list.items) do
        if it.result then
            local s = UI.ResultFacts(it.result).slot
            check(s == "INVTYPE_CHEST" or s == "INVTYPE_ROBE", "chest only: " .. tostring(s))
        end
    end
    UI.ResultFilter("item", "slot", "all")
    UI.ResultFilter("item", "level", "now")
    UI.Refresh()
    for _, it in ipairs(v.list.items) do
        if it.result then check((UI.ResultFacts(it.result).level or 99) <= 20, "usable at level 20 only") end
    end
    UI.ResultFilter("item", "level", "all")
    -- An unknown fact never passes a set filter: left out and counted.
    local f = { sources = {} }
    local ok, why = UI.ResultPasses("item", f, { quality = 2 }, 20)
    check(ok == false and why == "unknown", "unknown quality: left out as unknown")
    ok, why = UI.ResultPasses("item", f, { level = "now" }, 20)
    check(ok == false and why == "unknown", "unknown level: left out as unknown")
    ok, why = UI.ResultPasses("item", f, { source = "drop" }, 20)
    check(ok == false and why == "unknown", "unknown source: left out as unknown")
    check(UI.ResultPasses("item", f, {}, 20) == true, "no filter: kept")
    -- A filter button opens its choices; a pick filters.
    local picked
    local open = ns.Style.OpenDropdown
    ns.Style.OpenDropdown = function(owner, items) picked = items end
    click(v.filterBtns[2])
    check(picked and #picked == 4, "the quality choices")
    picked[4].pick()
    check(UI.ResultFilter("item").quality == 4, "Epic picked")
    ns.Style.OpenDropdown = open
    UI.ResultFilter("item", "quality", "all")
    -- Mobs: Type, Level, Drops, Where; type filter.
    UI.ShowAll("van")
    UI.state.chip = "boss"
    UI.Refresh()
    check(v.layoutChip == "boss", "mob columns")
    local types = {}
    for _, it in ipairs(v.list.items) do
        if it.result then types[UI.ResultFacts(it.result).type] = true end
    end
    local seen = {}
    for _, it in ipairs(v.list.items) do seen[#seen + 1] = tostring(it.result and (it.result.kind .. ":" .. tostring(it.result.label)) or plain(it.text)) end
    check(types.boss, "bosses typed: " .. table.concat(seen, ", ") .. " chip " .. tostring(UI.state.chip) .. " find " .. tostring(UI.state.find))
    UI.ResultFilter("boss", "type", "boss")
    UI.Refresh()
    for _, it in ipairs(v.list.items) do if it.result then check(UI.ResultFacts(it.result).type == "boss", "bosses only") end end
    UI.ResultFilter("boss", "type", "all")
    -- Open-world mobs are searchable, under Mobs.
    local found, counts = UI.SearchTop("defias", 300, "boss")
    local mob = find(found, function(r) return r.kind == "mob" end)
    check(mob and counts.boss >= #found, "open-world mobs under Mobs")
    -- Quests: Status, Level, Where; status filter.
    UI.ShowAll("defias")
    UI.state.chip = "quest"
    questLog({ [166] = true }, {})
    UI.Refresh()
    check(v.layoutChip == "quest", "quest columns")
    UI.ResultFilter("quest", "status", "done")
    UI.Refresh()
    check(find(v.list.items, function(it) return it.result and it.result.id == 166 end), "a done quest under Done")
    for _, it in ipairs(v.list.items) do if it.result then check(UI.ResultFacts(it.result).status == "done", "done only") end end
    UI.ResultFilter("quest", "status", "all")
    -- Places: dungeons / raids.
    UI.ShowAll("a")
    UI.state.chip = "instance"
    UI.ResultFilter("instance", "kind", "raid")
    UI.Refresh()
    local nr = 0
    for _, it in ipairs(v.list.items) do
        if it.result then nr = nr + 1 check(UI.ResultFacts(it.result).type == "raid", "raids only") end
    end
    check(nr > 0, "raids found: " .. nr)
    UI.ResultFilter("instance", "kind", "all")
    -- Upgrades only on search results: no gains yet, every item's gain is ?: it may be an
    -- upgrade, so it stays listed and is counted as kept, never as "no gain".
    UI.ShowAll("defias")
    UI.state.chip = "item"
    L.PageOption("upgrades", true)
    UI.Refresh()
    local items = 0
    for _, it in ipairs(v.list.items) do if it.result and it.result.kind == "item" then items = items + 1 end end
    check(items > 0 and v.unknownUp == items and v.notUp == 0, "Upgrades only: ? gains kept and counted (" .. tostring(v.unknownUp) .. ")")
    check(plain(v.card.sub:GetText()):find("with gain ? (they may be upgrades)", 1, true), "and said: " .. plain(v.card.sub:GetText()))
    -- The same on the Wishlist.
    L.SetWish(5193, true)
    UI.ShowPage("wishlist")
    local w = UI.Views().wishlist
    for _ = 1, 40 do MOCK.Tick(0.05) end
    UI.Refresh()
    check(w.unknownUp and w.unknownUp >= 1 and (w.notUp or 0) == 0, "Wishlist: Upgrades only keeps a ? gain, counted")
    check(find(w.scroll:Entries("drop"), function(e) return e.data.item == 5193 end), "and it is listed")
    L.PageOption("upgrades", false)
    UI.Refresh()
    check(find(w.scroll:Entries("drop"), function(e) return e.data.item == 5193 end), "off: the item is listed")
end

---------------------------------------------------------------------------
-- "damage only" on gains for tank / healer specs; the one-time Home note for
-- Rate by (never a popup at login).
---------------------------------------------------------------------------
local SWORD, RING = 990821, 990822
scenarios.loot_b2_damage_only_and_rate_note = function()
    local ns = boot(16001, { playerLevel = 60 })
    local Sim, L = ns.Sim, ns.Loot
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[SWORD] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.items[RING] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    MOCK.equipped[16] = MOCK.ItemLink(SWORD, "Big Sword")
    Sim.Invalidate()
    check(Sim.DamageOnly({ spec = "prot" }) == true and Sim.DamageOnly({ spec = "arms" }) == false, "Protection: damage only; Arms: not")
    -- A tank's gains carry the label where the gain is written out.
    local real = Sim.DamageOnly
    Sim.DamageOnly = function() return true end
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { str = { w = 1, err = 0.01 }, ap = { w = 0.5, err = 0.01 } } })
    ns.Data.Changed("lootSim")
    local g = L.Gain(RING)
    check(type(g) == "table" and g.damageOnly, "the gain says damage only")
    check(plain(L.GainLong(g)):find("damage only", 1, true), "the long line: " .. plain(L.GainLong(g)))
    Sim.DamageOnly = real
    -- Home: the Rate by note once (after the pages-moved notice), never a popup.
    TALODDB.navMovedSeen = true
    check(L.RateNoteDue(), "not seen yet")
    ns.Nav.ShowHome()
    local due = ns.Nav.HomeNoteDue()
    check(due and due.key == "lootRateBy", "Home shows the Rate by note")
    for _, b in ipairs(due.buttons) do if b.label == "Got it" then b.onClick() end end
    check(not L.RateNoteDue() and ns.Nav.HomeNoteDue() == nil, "Got it: gone for good")
    ns.Nav.RefreshHome()
end
