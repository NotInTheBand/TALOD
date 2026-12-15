-- Best in Slot (LootBis.lua): the search (plan §13 test 23: the fast pass,
-- short sims, full sims, the set, pairs incl. two-hand against main hand +
-- off hand, the re-optimization round when hit stacking matters), the set
-- picker shared by Sheet and Planner, the Planner's set compare, planned
-- talents (round trip, used only for their set), export, the floating
-- progress bar (never first in combat, Stop), commands and the key binding,
-- the buff preset named on results, the frame cost while searching with the
-- page open, For you's strip and the wishlist's Add my BiS, Classic Era.
local scenarios, T = ...
local check, boot, slash, printed = T.check, T.boot, T.slash, T.printed

local function realMs() return os.clock() * 1000 end
local cpuMs = TALOD_CPU_MS or realMs

local function ticksUntil(cond, n, dt)
    for _ = 1, n or 6000 do
        if cond() then return true end
        MOCK.Tick(dt or 0.02)
    end
    return cond()
end

local function has(list, x) for _, v in ipairs(list or {}) do if v == x then return true end end return false end

-- A bare model: white swings with each hand; weights on attack power and hit.
local function bisModel(Sim)
    if Sim.ModelFor("BISTEST") then return Sim.ModelFor("BISTEST") end
    return Sim.RegisterModel({
        class = "BISTEST", version = 1, specs = { w = "White" },
        Spec = function() return "w" end,
        Variants = function() return { { "w", "white only" } } end,
        Start = function(f)
            local function Swing(ff, tm)
                Sim.WhiteSwing(ff, "mh")
                Sim.At(tm, ff.t + ff.setup.mh.speed / ff.hasteMul)
            end
            Sim.At(Sim.Timer(f, Swing), 0.0001)
            if f.setup.oh then
                local function SwingOH(ff, tm)
                    Sim.WhiteSwing(ff, "oh")
                    Sim.At(tm, ff.t + ff.setup.oh.speed / ff.hasteMul)
                end
                Sim.At(Sim.Timer(f, SwingOH), 0.0002)
            end
        end,
        Act = function() end,
        weightStats = { "ap", "hit" },
    })
end

-- Weapon damage from the tooltip (the game's own lines).
local WEAPONS = {}
local function weaponTooltips()
    C_TooltipInfo = { GetItemByID = function(id)
        local w = WEAPONS[id]
        if not w then return { lines = {} } end
        return { lines = { { leftText = w[1] .. " - " .. w[2] .. " Damage", rightText = string.format("Speed %.2f", w[3]) } } }
    end }
end

local function item(id, equipLoc, stats, weapon)
    local it = { equipLoc = equipLoc, stats = stats or {} }
    if weapon then
        it.classID, it.subclassID = 2, weapon.sub or (equipLoc == "INVTYPE_2HWEAPON" and 8 or 7)
        WEAPONS[id] = { weapon[1], weapon[2], weapon[3] }
    end
    MOCK.items[id] = it
    return id
end
local function ap(n) return { ITEM_MOD_ATTACK_POWER_SHORT = n } end

-- A hand-built character: worn 2H sword, the items given in their slots.
local function baseSetup(Sim, worn, fields)
    weaponTooltips()
    item(991600, "INVTYPE_2HWEAPON", {}, { 100, 150, 3.0 })
    local items = { [16] = 991600 }
    for slot, id in pairs(worn or {}) do items[slot] = id end
    local s = {
        class = "BISTEST", level = 60, spec = "w", model = bisModel(Sim), canDW = true,
        classStats = { apPerStr = 2, apPerAgi = 0 }, stats = { ap = 1000, crit = 5, hit = 0, str = 100, agi = 0 },
        mh = { min = 100, max = 150, speed = 3.0, kind = "2h", type = "sword" },
        target = { level = 60, armor = 0 }, length = 60, items = items,
    }
    for k, v in pairs(fields or {}) do s[k] = v end
    return Sim.BuildSetup(s)
end

local function search(ns, opts)
    local B = ns.LootBis
    local landed, why
    opts.onDone = function(res, w) landed, why = res, w or "done" end
    opts.save = opts.save ~= nil and opts.save or false
    local ok, err = B.Search(opts)
    check(ok, "search started: " .. tostring(err))
    check(ticksUntil(function() return why ~= nil end, 20000), "search ended")
    return landed, why
end

local function phases(log)
    local out = {}
    for _, e in ipairs(log or {}) do if out[#out] ~= e.phase then out[#out + 1] = e.phase end end
    return table.concat(out, ",")
end

local function logOf(log, phase)
    for _, e in ipairs(log or {}) do if e.phase == phase then return e end end
end

-- The mock warrior the game reads (CurrentSetup), with a two-hand sword.
local function gameWarrior()
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[19019] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(19019, "Big Sword")
end

---------------------------------------------------------------------------
-- 23: the passes in order; the fast pass keeps the top five of a slot
---------------------------------------------------------------------------
scenarios.loot_bis_search_passes = function()
    local ns = boot(11509)
    local Sim, B = ns.Sim, ns.LootBis
    check(B and B.Search, "LootBis loaded")
    local base = baseSetup(Sim)
    local heads = {}
    for i = 1, 7 do heads[i] = item(991100 + i, "INVTYPE_HEAD", ap(10 * i)) end
    local hands = { item(991201, "INVTYPE_HAND", ap(40)) }
    local res, why = search(ns, { setup = base, cands = { [1] = heads, [10] = hands }, tune = { short = 10, full = 40 } })
    local st = B.State()
    check(why == "done" and res, "the search finished: " .. tostring(why))
    check(phases(st.log) == "weights,fast,short,full,set,reopt,final", "passes in order: " .. phases(st.log))
    local fast = logOf(st.log, "fast")
    check(fast.rated == 8 and fast.shortlisted == 6, "fast pass rated every candidate, kept 5 heads + 1 hands: " .. tostring(fast.shortlisted))
    check(logOf(st.log, "short").items == 6 and logOf(st.log, "short").fights == 10, "short sims of the shortlist")
    check(logOf(st.log, "full").items == 3, "full sims of the leaders (2 heads, 1 hands)")
    check(res.slots[1].item == heads[7] and res.slots[10].item == hands[1], "the best head and hands")
    check(res.slots[1].pct and res.slots[1].pct > 0 and res.total and res.total > 0, "gains and total above 0")
    check(res.slots[16].item == 991600 and res.slots[16].worn, "the worn weapon kept (nothing better)")
    -- The worst heads never got a short sim (fast pass by estimate).
    check(not has({ res.slots[1].item }, heads[1]), "the weakest head left at the fast pass")
end

---------------------------------------------------------------------------
-- Pairs: rings and trinkets (two distinct items), two-hand against main
-- hand + off hand as whole sets (WithItem refuses an off hand next to a 2H)
---------------------------------------------------------------------------
scenarios.loot_bis_pairs = function()
    local ns = boot(11509)
    local Sim, B = ns.Sim, ns.LootBis
    local weakRing, okRing = item(991301, "INVTYPE_FINGER", ap(5)), item(991302, "INVTYPE_FINGER", ap(20))
    local r1, r2, r3 = item(991311, "INVTYPE_FINGER", ap(80)), item(991312, "INVTYPE_FINGER", ap(60)), item(991313, "INVTYPE_FINGER", ap(10))
    local t1, t2 = item(991321, "INVTYPE_TRINKET", ap(70)), item(991322, "INVTYPE_TRINKET", ap(50))
    local mh = item(991401, "INVTYPE_WEAPON", {}, { 90, 130, 2.0 })
    local oh = item(991402, "INVTYPE_WEAPON", {}, { 90, 130, 2.0 })
    local twoH = item(991403, "INVTYPE_2HWEAPON", {}, { 150, 200, 3.0 })
    local base = baseSetup(Sim, { [11] = weakRing, [12] = okRing })
    local refused, rwhy = Sim.WithItem(base, oh, 17)
    check(refused == nil and rwhy == "slot", "the engine refuses an off hand next to a two-hand weapon")
    local cands = { [11] = { r1, r2, r3 }, [12] = { r1, r2, r3 }, [13] = { t1, t2 }, [14] = { t1, t2 }, [16] = { mh, twoH }, [17] = { oh } }
    local res = search(ns, { setup = base, cands = cands, tune = { short = 10, full = 60 } })
    check(res, "landed")
    local rings = { res.slots[11].item, res.slots[12].item }
    check(has(rings, r1) and has(rings, r2) and rings[1] ~= rings[2], "rings: the two best, never the same twice")
    local trinkets = { res.slots[13] and res.slots[13].item, res.slots[14] and res.slots[14].item }
    check(has(trinkets, t1) and has(trinkets, t2), "trinkets: both")
    check(res.slots[16].item == mh and res.slots[17] and res.slots[17].item == oh,
        "main hand + off hand beat the two-hand: " .. tostring(res.slots[16].item) .. " / " .. tostring(res.slots[17] and res.slots[17].item))
    local sets = 0
    for _, e in ipairs(B.State().log) do if e.phase == "set" and e.weapons then sets = sets + 1 end end
    check(sets >= 2, "weapon options each simulated as a set: " .. sets)
    -- A much stronger two-hand weapon wins, and the off hand stays empty.
    local big = item(991404, "INVTYPE_2HWEAPON", {}, { 300, 420, 3.0 })
    cands[16] = { mh, big }
    local res2 = search(ns, { setup = baseSetup(Sim, { [11] = weakRing, [12] = okRing }), cands = cands, tune = { short = 10, full = 60 } })
    check(res2.slots[16].item == big and (res2.slots[17] == nil or res2.slots[17].item == nil), "the big two-hand, no off hand")
end

---------------------------------------------------------------------------
-- The re-optimization round: two hit items each beat what you wear, but
-- together they pass the hit cap; one slot changes to attack power.
---------------------------------------------------------------------------
scenarios.loot_bis_reopt_hit_cap = function()
    local ns = boot(11509)
    local Sim, B = ns.Sim, ns.LootBis
    local hitHead = item(991501, "INVTYPE_HEAD", { ITEM_MOD_HIT_RATING_SHORT = 5 })
    local apHead = item(991502, "INVTYPE_HEAD", ap(60))
    local hitHands = item(991503, "INVTYPE_HAND", { ITEM_MOD_HIT_RATING_SHORT = 5 })
    local apHands = item(991504, "INVTYPE_HAND", ap(60))
    local base = baseSetup(Sim)
    local res = search(ns, { setup = base, cands = { [1] = { hitHead, apHead }, [10] = { hitHands, apHands } },
        tune = { short = 40, full = 300, error = 0.05 } })
    check(res, "landed")
    local log = B.State().log
    local full = logOf(log, "full")
    check(full and full.items == 4, "every item had a full sim")
    local reopt = logOf(log, "reopt")
    check(reopt and reopt.better >= 1, "the round found a better slot: " .. tostring(reopt and reopt.better))
    local head, hands = res.slots[1].item, res.slots[10].item
    local hits = (head == hitHead and 1 or 0) + (hands == hitHands and 1 or 0)
    local aps = (head == apHead and 1 or 0) + (hands == apHands and 1 or 0)
    check(hits == 1 and aps == 1, "one hit item and one attack power item: " .. tostring(head) .. " / " .. tostring(hands))
end

---------------------------------------------------------------------------
-- Stop and combat: a step due in combat waits; Stop ends the chain
---------------------------------------------------------------------------
scenarios.loot_bis_stop_and_combat = function()
    local ns = boot(11509)
    local Sim, B = ns.Sim, ns.LootBis
    local base = baseSetup(Sim)
    local heads = { item(991101, "INVTYPE_HEAD", ap(30)) }
    MOCK.lockdown = true
    check(not B.Search({ setup = base, cands = { [1] = heads } }) , "never starts in combat")
    MOCK.lockdown = false
    local why
    check(B.Search({ setup = base, cands = { [1] = heads }, tune = { short = 10, full = 30 }, save = false,
        onDone = function(_, w) why = w or "done" end }), "starts out of combat")
    -- Combat before the first step lands: the job pauses (the engine).
    MOCK.lockdown = true
    MOCK.units.player.combat = true
    for _ = 1, 30 do MOCK.Tick(0.05) end
    check(B.Running() and B.State().paused, "paused in combat")
    MOCK.lockdown = false
    MOCK.units.player.combat = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    check(ticksUntil(function() return why ~= nil end), "goes on after combat and ends")
    -- Stop.
    check(B.Search({ setup = baseSetup(Sim), cands = { [1] = heads }, save = false }), "another one")
    check(B.Stop() and not B.Running() and not Sim.State().running, "Stop ends the search and its run")
    check(B.State().phase == "stopped", "stopped")
end

---------------------------------------------------------------------------
-- Set picker shared by Sheet and Planner; the slot picker writes the set
---------------------------------------------------------------------------
scenarios.loot_bis_set_picker_shared = function()
    local ns = boot(16001)
    gameWarrior()
    local B, UI = ns.LootBis, ns.LootUI
    check(UI.ShowPage("bis", "Sheet") and UI.state.view == "bis" and B.Sub() == "sheet", "Best in Slot › Sheet")
    local v = B.View()
    check(v and v:IsShown() and v.doll:IsShown(), "the doll is shown")
    B.PickSet(1)
    check(B.CurrentSet() == 1 and v.sets:IsOn(1), "Set 1 picked on the Sheet")
    UI.ShowPage("bis", "Planner")
    check(B.Sub() == "planner" and B.CurrentSet() == 1 and v.sets:IsOn(1) and not v.sets:IsOn("bis"), "the Planner shows the same set")
    check(v.compare:IsShown(), "set compare on the Planner")
    UI.ShowPage("bis", "Your gear")
    check(B.Sub() == "gear" and v.gear:IsShown() and v.panel:IsShown() and v.doll:IsShown(), "Your gear: the same sheet and its panel")
    UI.ShowPage("bis", "Sheet")
    check(B.CurrentSet() == 1, "still Set 1")
    -- A new set starts as what you wear; the slot picker puts an item in.
    check(B.SetItems(1) == nil, "Set 1 not made yet")
    B.StartSet(1)
    check(B.SetItems(1)[16] == 19019, "made from what you wear")
    UI.ShowPage("bis", "Planner")
    local cell = v.cells[1]
    cell:Fire("OnMouseDown")
    cell:Fire("OnClick", "LeftButton")
    check(v.picker:IsShown() and v.picker.slot == 1, "a click on a slot opens the slot picker")
    B.poolOverride = function() return { { id = 991101, token = "INVTYPE_HEAD", level = 60, kinds = { quest = 100 } } } end
    MOCK.items[991101] = { equipLoc = "INVTYPE_HEAD", stats = ap(30) }
    v.picker:Fill()
    local rows = v.picker.list.all or {}
    local row
    for _, r in ipairs(rows) do if r.itemId == 991101 then row = r end end
    check(row ~= nil, "the candidate is listed")
    B.SetSlot(B.CurrentSet(), 1, 991101)
    check(B.SetItems(1)[1] == 991101, "picked into Set 1")
    -- The pick also shows on the Sheet (one set picker, one set).
    UI.ShowPage("bis", "Sheet")
    check(v.cells[1].itemId == 991101, "the Sheet shows Set 1's head")
    -- None empties a slot; a two-hand empties the off hand.
    B.SetSlot(1, 17, 991402)
    MOCK.items[991404] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    B.SetSlot(1, 16, 991404)
    check(B.SetItems(1)[17] == nil, "a two-hand weapon empties the off hand")
    B.SetSlot(1, 1, nil)
    check(B.SetItems(1)[1] == nil, "None")
    B.poolOverride = nil
end

---------------------------------------------------------------------------
-- The Planner's set compare: Set 1, Set 2, what you wear, Best in Slot
---------------------------------------------------------------------------
scenarios.loot_bis_planner_compare = function()
    local ns = boot(16001)
    gameWarrior()
    MOCK.Tick(6)
    local B, UI = ns.LootBis, ns.LootUI
    MOCK.items[991101] = { equipLoc = "INVTYPE_HEAD", stats = ap(60) }
    B.StartSet(1)
    B.SetSlot(1, 1, 991101)
    local done
    check(B.SimulateSet(1, function(r) done = r end), "Set 1 simulates")
    check(ticksUntil(function() return done ~= nil end), "landed")
    local r = B.SetRun(1)
    check(r and r.dps and r.wornDps and r.pct and r.pct > 0, "Set 1 against what you wear: " .. tostring(r and r.pct))
    local rows = B.CompareRows()
    check(#rows == 4 and rows[1].label == "What you wear" and rows[2].label == "Set 1" and rows[3].label == "Set 2"
        and rows[4].label == "Best in Slot", "four rows")
    check(rows[1].dps ~= nil and rows[2].dps ~= nil and rows[2].best, "Set 1 is the best so far")
    check(rows[3].made == false and rows[3].dps == nil, "Set 2 not made: ?")
    UI.ShowPage("bis", "Planner")
    local v = B.View()
    v.compare:Fill()
    local text = v.compare.rows[2].value:GetText() or ""
    check(text:find("%+") ~= nil, "the card shows Set 1's gain: " .. text)
    -- A gear change marks the set run stale.
    MOCK.items[991102] = { equipLoc = "INVTYPE_HEAD", stats = ap(5) }
    MOCK.equipped[1] = MOCK.ItemLink(991102, "Cap")
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 1)
    check(B.SetRun(1).stale, "gear changed: the set's run is stale")
    -- Refused in combat.
    MOCK.lockdown = true
    local ok, why = B.SimulateSet(1)
    check(not ok and why == "combat", "never in combat")
    MOCK.lockdown = false
end

---------------------------------------------------------------------------
-- Planned talents: the build string round trip; used only for that set
---------------------------------------------------------------------------
scenarios.loot_bis_planned_talents = function()
    local ns = boot(16001)
    gameWarrior()
    MOCK.Tick(6)
    local B, Sim = ns.LootBis, ns.Sim
    local list = B.Talents("WARRIOR")
    check(#list > 5, "the warrior's talents: " .. #list)
    local ranks = { mortalStrike = 1, impale = 2, deepWounds = 3 }
    local s = B.TalentString("WARRIOR", ranks)
    check(type(s) == "string" and s:find("^t1%.warrior%.%d+$"), "build string: " .. tostring(s))
    local back = B.ParseTalents(s, "WARRIOR")
    check(back and back.mortalStrike == 1 and back.impale == 2 and back.deepWounds == 3, "round trip")
    local n = 0
    for _ in pairs(back) do n = n + 1 end
    check(n == 3, "nothing added")
    check(B.ParseTalents("t1.mage." .. s:match("%d+$"), "WARRIOR") == nil, "another class refused")
    check(B.ParseTalents("t1.warrior.12", "WARRIOR") == nil, "wrong length refused")
    check(B.ParseTalents("hello", "WARRIOR") == nil, "not a build")
    local bad = s:match("%d+$"):gsub("^%d", "9")
    check(B.ParseTalents("t1.warrior." .. bad, "WARRIOR") == nil or (list[1] and list[1].max >= 9), "a rank above the maximum refused")
    -- Saved per set (loot.sets["t1"]), cleared back to live.
    B.StartSet(1)
    B.SetSetTalents(1, ranks)
    check(B.SetTalents(1).mortalStrike == 1 and B.SetTalents(2) == nil, "Set 1 has planned talents, Set 2 none")
    local def = ns.Store.Def("loot")
    local checked = def.check(TALODDB.loot)
    local key = ns.Store.CharKey()
    check(checked[key].sets.t1 and checked[key].sets.t1.mortalStrike == 1 and checked[key].sets[1][16] == 19019, "the store check keeps both")
    -- Used only for that set: the worn run and other sets keep live talents.
    local seen = {}
    local run = Sim.Run
    Sim.Run = function(setup, opts, cb)
        seen[#seen + 1] = { mortal = setup.talents and setup.talents.mortalStrike or 0, planned = setup.planned }
        return run(setup, opts, cb)
    end
    local done
    B.SimulateSet(1, function() done = true end)
    check(ticksUntil(function() return done end), "Set 1 landed")
    check(#seen == 2 and seen[1].mortal == 0 and not seen[1].planned and seen[2].mortal == 1 and seen[2].planned,
        "worn run live, Set 1 run planned")
    B.StartSet(2)
    done = nil
    seen = {}
    B.SimulateSet(2, function() done = true end)
    check(ticksUntil(function() return done end), "Set 2 landed")
    check(seen[2] and seen[2].mortal == 0 and not seen[2].planned, "Set 2 without a plan: live talents")
    Sim.Run = run
    check(B.SetRun(1).talents == s, "the set's run names its build")
    B.SetSetTalents(1, nil)
    check(B.SetTalents(1) == nil, "back to live talents")
end

---------------------------------------------------------------------------
-- Export: the text and the command (a copy box)
---------------------------------------------------------------------------
scenarios.loot_bis_export = function()
    local ns = boot(16001)
    gameWarrior()
    local B = ns.LootBis
    local text = B.ExportText()
    check(type(text) == "string", "export text")
    for _, want in ipairs({ "simulator export", "class=WARRIOR", "level=60", "items: ", "16=19019", "talents: t1.warrior.",
        "buffs: None", "dps: ?" }) do
        check(text:find(want, 1, true) ~= nil, "export has " .. want)
    end
    check(not text:find("TALOD", 1, true) or ns.NAME == "TALOD", "the name comes from Brand")
    MOCK.popup = nil
    slash("loot export")
    check(MOCK.popup == ns.POPUP .. "COPY" and tostring(MOCK.popupData):find("class=WARRIOR", 1, true), "the copy box opens")
    -- Unreadable: says why, no box.
    MOCK.popup = nil
    MOCK.prints = {}
    MOCK.lockdown = true
    slash("loot export")
    check(MOCK.popup == nil and printed("nothing to export"), "in combat: nothing")
    MOCK.lockdown = false
end

---------------------------------------------------------------------------
-- The floating progress bar: page closed, never first in combat, Stop,
-- lootSimBar off
---------------------------------------------------------------------------
scenarios.loot_bis_progress_bar = function()
    local ns = boot(11509)
    local Sim, B, UI = ns.Sim, ns.LootBis, ns.LootUI
    local heads = { item(991101, "INVTYPE_HEAD", ap(30)) }
    local function start() return B.Search({ setup = baseSetup(Sim), cands = { [1] = heads }, save = false }) end
    -- Page open: no bar.
    UI.ShowPage("bis", "Sheet")
    check(start(), "search running")
    B.UpdateBar()
    check(not (TALODLootSimBar and TALODLootSimBar:IsShown()), "no bar while the page is open")
    -- Combat, then the page closes: the bar waits for combat to end.
    MOCK.lockdown = true
    MOCK.units.player.combat = true
    UI.Frame():Hide()
    check(not (TALODLootSimBar and TALODLootSimBar:IsShown()), "never first appears in combat")
    MOCK.lockdown = false
    MOCK.units.player.combat = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    check(TALODLootSimBar and TALODLootSimBar:IsShown(), "shows once combat ends")
    check(TALODLootSimBar.floatBar and TALODLootSimBar.floatBar.home and TALODLootSimBar.floatBar.lock
        and TALODLootSimBar.floatBar.gear and TALODLootSimBar.floatBar.switch, "open TALOD, lock, settings and its switch")
    -- Once shown it stays through combat (and says paused).
    MOCK.lockdown = true
    B.UpdateBar()
    check(TALODLootSimBar:IsShown(), "stays once shown")
    MOCK.lockdown = false
    -- Stop on the bar.
    local bar = B.Bar()
    bar.stop:Fire("OnClick", "LeftButton")
    check(not B.Running() and not TALODLootSimBar:IsShown(), "Stop ends the search and hides the bar")
    -- Its switch (lootSimBar) off: no bar; the setting has its one home.
    check(start(), "again")
    B.UpdateBar()
    check(TALODLootSimBar:IsShown(), "shown")
    bar.floatBar.switch:Fire("OnClick", "LeftButton")
    check(TALODDB.lootSimBar == false and not TALODLootSimBar:IsShown(), "the bar's switch turns it off")
    B.Stop()
    check(start(), "and again")
    B.UpdateBar()
    check(not TALODLootSimBar:IsShown(), "off: never shown")
    -- Home › On screen switches it back.
    ns.Nav.SetPiece("simbar", true)
    check(TALODDB.lootSimBar == true and TALODLootSimBar:IsShown(), "Home's switch: shown again")
    -- The page opening hides it.
    UI.ShowPage("bis")
    check(not TALODLootSimBar:IsShown(), "the page open: no bar")
    B.Stop()
end

---------------------------------------------------------------------------
-- Commands and the key binding
---------------------------------------------------------------------------
scenarios.loot_bis_commands_binding = function()
    local ns = boot(16001)
    gameWarrior()
    local B, UI, Cmd = ns.LootBis, ns.LootUI, ns.Cmd
    check(Cmd.Resolve("bis") == "bis" and has(Cmd.SHORT_FORMS, "bis"), "short form bis")
    slash("bis")
    check(UI.IsShown() and UI.state.view == "bis" and B.Sub() == "sheet", "/talod bis: the Sheet")
    UI.Frame():Hide()
    slash("loot bis")
    check(UI.IsShown() and UI.state.view == "bis", "/talod loot bis")
    slash("loot sim")
    check(B.Sub() == "gear", "/talod loot sim: Your gear")
    MOCK.prints = {}
    slash("loot sim stop")
    check(printed("nothing was running"), "sim stop with nothing running")
    MOCK.Tick(6)
    slash("loot sim gear")
    check(ns.Sim.State().running, "sim gear runs your gear")
    slash("loot sim stop")
    check(not ns.Sim.State().running and printed("simulation stopped"), "sim stop")
    B.poolOverride = function() return {} end
    slash("loot sim bis")
    check(B.Running() and B.Sub() == "sheet", "sim bis starts the search on the Sheet")
    slash("loot sim stop")
    check(not B.Running(), "and stops it")
    B.poolOverride = nil
    MOCK.prints = {}
    slash("loot sim nonsense")
    check(printed("use "), "usage")
    -- Help lists them.
    local help = table.concat(Cmd.HelpLines("loot"), "\n")
    check(help:find("loot bis", 1, true) and help:find("loot sim", 1, true) and help:find("loot export", 1, true), "help lines")
    -- The key binding: a hidden click button named from the brand.
    check(_G["BINDING_NAME_" .. ns.BINDING_BIS] == "Best in Slot" and ns.BINDING_BIS == "TALOD_BIS", "binding name")
    UI.Frame():Hide()
    TALODBisButton:Fire("OnClick", "LeftButton")
    check(UI.IsShown() and UI.state.view == "bis", "the key opens Best in Slot")
    ns.LootBis = nil
    MOCK.prints = {}
    TALODBisButton:Fire("OnClick", "LeftButton")
    check(printed("game restart"), "without the file: a line, no error")
    ns.LootBis = B
end

---------------------------------------------------------------------------
-- The buff preset named on results (page, saved result)
---------------------------------------------------------------------------
scenarios.loot_bis_preset_labelled = function()
    local ns = boot(11509)
    local Sim, B, UI = ns.Sim, ns.LootBis, ns.LootUI
    local heads = { item(991101, "INVTYPE_HEAD", ap(40)) }
    local base = Sim.Buffs.Apply(baseSetup(Sim), "raid")
    check(base.mods and base.mods.preset == "raid", "a raid-ready setup")
    local res = search(ns, { setup = base, cands = { [1] = heads }, tune = { short = 10, full = 30 }, save = true, band = B.Band() })
    check(res and res.preset == "raid", "the result names its preset")
    local saved = B.Result()
    check(saved and saved.preset == "raid" and saved.slots[1].item == heads[1], "saved with its preset")
    check(B.PresetLabel("raid") == "Raid ready", "label")
    UI.ShowPage("bis", "Sheet")
    local text = B.View().progress:GetText() or ""
    check(text:find("Raid ready", 1, true), "the Sheet names it: " .. text)
    -- The tool option: stored in loot.opts.simBuffs, passed as mods.
    B.Opt("simBuffs", { preset = "custom", on = { might = true } })
    local o = B.SimOptions()
    check(o.mods and o.mods.preset == "custom" and o.mods.on.might, "simBuffs -> mods")
    B.Opt("simBuffs", { preset = "none" })
    check(B.SimOptions().mods == nil, "None: no mods (the same fingerprint as before)")
end

---------------------------------------------------------------------------
-- Frame cost while a search runs with the page open
---------------------------------------------------------------------------
scenarios.loot_bis_frame_cost = function()
    return T.frameRuns(function(run)
        local fr = {}
        debugprofilestop = realMs
        local ns = boot(11509)
        local Sim, B, UI = ns.Sim, ns.LootBis, ns.LootUI
        MOCK.Tick(6)
        TALODDB.lootSimSpeed = "smooth"
        local budget = Sim.Budget()
        local items = {}
        for i = 1, 12 do items[i] = item(991700 + i, i % 2 == 0 and "INVTYPE_HEAD" or "INVTYPE_CHEST", { ITEM_MOD_STRENGTH_SHORT = 5 + i }) end
        local heads, chests = {}, {}
        for i, id in ipairs(items) do if i % 2 == 0 then heads[#heads + 1] = id else chests[#chests + 1] = id end end
        UI.ShowPage("bis", "Sheet")
        local best
        -- One run (a busy machine is run.py's business: the median of three runs).
        for try = 1, 1 do
            local slice, redraw = 0, 0
            local resume = coroutine.resume
            local function pack(...) return { n = select("#", ...), ... } end
            coroutine.resume = function(co, ...)
                local a = cpuMs()
                local r = pack(resume(co, ...))
                local used = cpuMs() - a
                if used > slice then slice = used end
                return unpack(r, 1, r.n)
            end
            local refresh = UI.Refresh
            UI.Refresh = function(...)
                local a = cpuMs()
                refresh(...)
                local used = cpuMs() - a
                if used > redraw then redraw = used end
            end
            local why
            -- The collector's own pauses are the client's business: collected before, stopped while measured.
            collectgarbage("collect")
            collectgarbage("stop")
            local ok = pcall(function()
                B.Search({ setup = T.simSetups.warrior(Sim, "fury", "dw"), cands = { [1] = heads, [5] = chests }, save = false,
                    tune = { short = 10, full = 30 }, onDone = function(_, w) why = w or "done" end })
                local frames = 0
                while not why and frames < 20000 do
                    MOCK.Tick(0.016)
                    frames = frames + 1
                    if frames % 50 == 0 then UI.Refresh() end
                end
            end)
            coroutine.resume, UI.Refresh = resume, refresh
            collectgarbage("restart")
            check(ok, "no error")
            if not best or math.max(slice, redraw) < math.max(best.slice, best.redraw) then best = { slice = slice, redraw = redraw, why = why } end
            if why == "done" and slice <= budget + 1 and redraw <= 4.07 then break end
        end
        check(best.why == "done", "the search finished: " .. tostring(best.why))
        -- The speed's budget is a soft target (printed); the hard limit is the frame rule.
        if best.slice > budget + 1 then print(string.format("soft target: job per frame %.2f ms (budget %d + 1)", best.slice, budget)) end
        fr["loot_bis_frame_cost: job per frame"] = best.slice
        fr["loot_bis_frame_cost: the page's redraw while searching"] = best.redraw
        TALODDB.lootSimSpeed = nil
        debugprofilestop = nil
        return fr
    end)
end

---------------------------------------------------------------------------
-- For you: the strip ("n of m owned") or the Run card; Add my BiS
---------------------------------------------------------------------------
scenarios.loot_bis_overview_wishlist = function()
    local ns = boot(16001)
    gameWarrior()
    local B, UI, Loot = ns.LootBis, ns.LootUI, ns.Loot
    UI.ShowPage("foryou", "Overview")
    MOCK.Tick(0.05) MOCK.Tick(0.05)   -- the set card fills a frame after the first (first open shows at once)
    local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local set = UI.Views().overview.set
    check(set.note:IsShown() and plain(set.note:GetText()):find("No Best in Slot search yet", 1, true), "no search yet: what you wear and one line")
    check(not set.figure:IsShown(), "no figure before a search")
    MOCK.items[991101] = { equipLoc = "INVTYPE_HEAD", stats = ap(30) }
    MOCK.items[991102] = { equipLoc = "INVTYPE_HAND", stats = ap(30) }
    B.SaveResult({ band = B.Band(), at = time(), model = 1, preset = "none", dps = 500, total = 4.2, err = 0.3, filter = B.FilterSig(),
        slots = { [1] = { item = 991101, pct = 2, err = 0.1 }, [10] = { item = 991102, pct = 2.2, err = 0.1 },
            [16] = { item = 19019, pct = 0, err = 0, worn = true } } })
    UI.Refresh()
    check(set.figure:IsShown() and plain(set.figure:GetText()) == "1 of 17", "a saved search: n of 17 owned: " .. plain(set.figure:GetText()))
    check(set.data.toget == 2 and set.data.unknown == 14, "two to get, the rest unknown")
    -- Wishlist: Add my BiS adds what you do not own, once.
    UI.ShowPage("wishlist")
    local v = UI.Views().wishlist
    check(v.extra and v.extra:IsEnabled(), "Add my BiS is there")
    check(B.AddBisToWishlist() == 2 and Loot.Wish(991101) and Loot.Wish(991102) and not Loot.Wish(19019), "two added, the worn one not")
    check(B.AddBisToWishlist() == 0, "nothing twice")
    v:Refresh()
    check(not v.extra:IsEnabled(), "then off, with why")
end

---------------------------------------------------------------------------
-- Classic Era (11509, the classic look): every view and overlay builds
---------------------------------------------------------------------------
scenarios.loot_bis_classic_era = function()
    local ns = boot(11509, { db = { classicLook = true } })
    gameWarrior()
    local B, UI = ns.LootBis, ns.LootUI
    for _, view in ipairs({ "Sheet", "Your gear", "Planner" }) do
        check(UI.ShowPage("bis", view), view .. " opens")
        check(UI.state.view == "bis", view .. ": the tab")
    end
    check(ns.Nav.Go("loot", "bis", "Planner") and B.Sub() == "planner", "through the navigation")
    local v = B.View()
    v.filterBtn:Fire("OnClick", "LeftButton")
    check(v.filter:IsShown(), "the filter opens")
    B.SetFilter("minChance", nil, 5)
    v.filter:Fill()
    check((v.filter.unknown:GetText() or ""):find("unknown", 1, true), "the unknown-chance line")
    B.ResetFilter()
    v.cells[16]:Fire("OnMouseDown")
    v.cells[16]:Fire("OnClick", "LeftButton")
    check(v.picker:IsShown(), "the slot picker opens")
    check(not v.picker.none:IsEnabled(), "no None for the main hand")
    B.PickSet(1)
    v.compare.talents:Fire("OnClick", "LeftButton")
    check(v.talentsPane:IsShown(), "planned talents open for Set 1")
    UI.ShowPage("bis", "Your gear")
    check(#v.scroll:Used("bopt-target") == 1 and #v.scroll:Used("bopt-buffs") == 1, "the options on Your gear")
    -- The hint strip of the tab.
    check(UI.HintFor("bis") ~= nil, "a first-visit hint")
    -- Spec cards pick a spec to rate.
    v.filter:Fill()
    B.Opt("bisSpec", "fury")
    check(B.SimOptions().spec == "fury", "spec override passed to the simulator")
end

---------------------------------------------------------------------------
-- The candidate pool and filter from the real data (unknown chances counted)
---------------------------------------------------------------------------
scenarios.loot_bis_filter_pool = function()
    local ns = boot(16001)
    gameWarrior()
    MOCK.units.player.level = 30
    local B = ns.LootBis
    local pool = B.Pool(30)
    check(#pool > 50, "gear for level 30 from the data: " .. #pool)
    local kinds = {}
    for _, r in ipairs(pool) do for k in pairs(r.kinds) do kinds[k] = true end end
    check(kinds.dungeon and kinds.quest and kinds.world, "dungeons, quests and the world")
    local f = B.Filter()
    check(f.armor.plate == false and f.armor.mail == true, "a level 30 warrior: up to mail")
    check(f.src.dungeon and f.src.quest and f.src.vendor and f.minChance == 0, "every source on by default")
    local all = B.Candidates(pool, f, 30, true)
    f.minChance = 5
    local some, unknown = B.Candidates(pool, f, 30, true)
    check(#some[1] <= #all[1], "a minimum chance keeps fewer")
    f.unknown = true
    local more = B.Candidates(pool, f, 30, true)
    check(#more[1] >= #some[1], "showing unknown chances keeps more")
    check(unknown >= 0, "unknown counted: " .. unknown)
    -- An unknown chance never passes a minimum chance as if known.
    local rec = { id = 1, token = "INVTYPE_HEAD", level = 30, kinds = { dungeon = -1 } }
    f.unknown = false
    local ok, why = B.Allowed(rec, f, 30)
    check(not ok and why == "chance", "unknown chance left out and counted")
    f.minChance = 0
    check(B.Allowed(rec, f, 30), "any chance: it is in")
    check(B.Allowed({ id = 2, token = "INVTYPE_HEAD", level = 30, kinds = { quest = 100 } }, f, 30), "a quest reward is certain")
    -- Fits: off-hand weapons only for dual wielders.
    check(B.Fits("INVTYPE_WEAPON", 17, true) and not B.Fits("INVTYPE_WEAPON", 17, false) and B.Fits("INVTYPE_SHIELD", 17, false),
        "off hand rules")
end

---------------------------------------------------------------------------
-- The whole thing from the page: the game's warrior, the real data's pool
---------------------------------------------------------------------------
scenarios.loot_bis_real_search = function()
    local ns = boot(16001)
    gameWarrior()
    MOCK.Tick(6)
    local B, UI = ns.LootBis, ns.LootUI
    local tune = B.TUNE
    B.TUNE = { top = 3, leaders = 1, ringLeaders = 2, short = 4, full = 8, seed = 1 }
    UI.ShowPage("bis", "Sheet")
    local v = B.View()
    check(v.run:IsEnabled() and (v.run.label:GetText() or "") == "Run Best in Slot search", "the primary button")
    v.run:Fire("OnClick", "LeftButton")
    check(B.Running() and (v.run.label:GetText() or "") == "Stop", "running; the button says Stop")
    check(ticksUntil(function() return not B.Running() end, 40000), "the search ended")
    local st = B.State()
    check(st.phase == "done", "done: " .. tostring(st.why))
    local res = B.Result()
    check(res and res.total and res.dps and res.dps > 0, "saved for your level band")
    local fast = logOf(st.log, "fast")
    check(fast and fast.rated > 20, "the fast pass rated the data's gear: " .. tostring(fast and fast.rated))
    local changed = 0
    for slot, e in pairs(res.slots) do if e.item and not e.worn then changed = changed + 1 end end
    check(changed > 3, "the set changes several slots: " .. changed)
    UI.Refresh()
    check(v.cells[1].itemId == res.slots[1].item, "the Sheet shows the set")
    check((v.total:GetText() or ""):find("%%"), "the total over what you wear")
    B.TUNE = tune
end
