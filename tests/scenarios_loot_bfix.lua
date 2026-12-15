-- Release B fixes: a job that changes data never redraws inside its
-- own thread; big lists (Best in Slot candidates, the slot picker, the
-- filter, the fast pass, All upgrades) are built in steps, off the frame;
-- Best in Slot reads estimates and "≈ same" like every other surface; a
-- pair with an unknown worn item is "?"; item stats are read from the
-- client only when it has the item; Stop stops only its own search; one
-- character read serves Loot and Best in Slot; /talod bis <view>; waiting
-- steps go on once combat is over without another event; the Sheet names
-- how items are rated; Simulate this item shows on Your gear; measured DPS
-- (the built-in meter when readable, else typed) is checked against the
-- simulation and a model that misses stays labelled "rough".
local scenarios, T = ...
local check, boot, slash, printed = T.check, T.boot, T.slash, T.printed

local function realMs() return os.clock() * 1000 end
local cpuMs = TALOD_CPU_MS or realMs
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local APPROX = "\226\137\136"

local RING_A, RING_B, RING_NEW, SWORD, LOADING, BOOTS, RING_WEAK, UNCACHED = 990601, 990602, 990603, 990604, 990606, 990607,
    990608, 990609

local function ticksUntil(cond, n, dt)
    for _ = 1, n or 6000 do
        if cond() then return true end
        MOCK.Tick(dt or 0.02)
    end
    return cond()
end

-- A level 60 warrior the mock game answers for: a 2H sword, rings of +4 and +8 Strength.
local function gameWarrior(iface, opts)
    local o = { playerLevel = 60 }
    for k, v in pairs(opts or {}) do o[k] = v end
    local ns = boot(iface or 16001, o)
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    -- Every input the game gives (the spellbook, weapon skill, the sword's damage line): these
    -- gains carry no guessed input (the guessed setups have their own scenarios).
    IsPlayerSpell = function(id) return id == 12294 end
    UnitAttackBothHands = function() return 300, 0, 300, 0 end
    MOCK.tooltipLines[SWORD] = { "180 - 270 Damage", "Speed 3.60" }
    MOCK.items[SWORD] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.items[RING_A] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 4 } }
    MOCK.items[RING_B] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 8 } }
    MOCK.items[RING_NEW] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    MOCK.items[RING_WEAK] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 6 } }
    MOCK.items[BOOTS] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_AGILITY_SHORT = 5, ITEM_MOD_STRENGTH_SHORT = 5 } }
    MOCK.items[LOADING] = { uncached = true, equipLoc = "INVTYPE_FINGER", stats = {} }
    MOCK.equipped[16] = MOCK.ItemLink(SWORD, "Big Sword")
    MOCK.equipped[11] = MOCK.ItemLink(RING_A, "Ring A")
    MOCK.equipped[12] = MOCK.ItemLink(RING_B, "Ring B")
    ns.Sim.Invalidate()
    return ns
end

local DPS = 500
local WEIGHTS = { str = { w = 1.0, err = 0.01 }, ap = { w = 0.5, err = 0.01 }, crit = { w = 10, err = 0.1 } }
local function saveRun(ns, gains, weights)
    local Sim = ns.Sim
    local fp, mv = Sim.Fingerprint()
    check(fp ~= nil, "a fingerprint for the mock warrior: " .. tostring(mv))
    Sim.Save({ fp = fp, model = mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {},
        gains = gains or {}, weights = weights or WEIGHTS })
    ns.Data.Changed("lootSim")
    return fp, mv
end

local function noErrors(what)
    local log = TALODDB and TALODDB.errorLog or {}
    check(#log == 0, what .. ": " .. tostring(log[1] and (log[1].message or log[1].stack)))
end

---------------------------------------------------------------------------
-- 1. A job that changes data: its watchers redraw on the next frame, never
-- inside the job's thread (a redraw's Data.Step would yield through xpcall)
---------------------------------------------------------------------------
scenarios.loot_bfix_data_changed_in_job = function()
    local ns = boot(16001)
    MOCK.Tick(6)
    local D = ns.Data
    D.Source("bfixTest")
    local W = { shown = true, drawn = 0, inThread = 0 }
    function W.IsShown() return W.shown end
    function W.Refresh()
        if coroutine.running() then W.inThread = W.inThread + 1 end
        -- A redraw reads a memo whose build steps (as every page's do).
        D.Memo("bfix:memo", D.Version("bfixTest"), function()
            for _ = 1, 5 do D.Step() end
            return true
        end)
        W.drawn = W.drawn + 1
    end
    D.Window(W, { "bfixTest" })
    for _ = 1, 10 do MOCK.Tick(0.5) end   -- the redraw throttle is idle
    local c = 0
    debugprofilestop = function() c = c + 0.5 return c end   -- every clock read costs 0.5 ms: steps yield
    D.Background("bfix:job", function()
        for _ = 1, 20 do D.Step() end
        D.Changed("bfixTest")
        for _ = 1, 20 do D.Step() end
    end)
    for _ = 1, 40 do MOCK.Tick(0.05) end
    debugprofilestop = nil
    noErrors("no yield across the redraw")
    check(W.drawn >= 1, "the window redrew after the job's change: " .. W.drawn)
    check(W.inThread == 0, "never inside the job's thread: " .. W.inThread)
end

-- The gains runner's own job (the top items after a weights run) with the page open is gated on
-- the instruction clock: loot_ui_work_sim (tests/scenarios_loot_ui.lua).

---------------------------------------------------------------------------
-- 3. Best in Slot reads gains like the page: "≈" for an estimate, "≈ same"
-- inside the noise, the same tones (a loss is plain, never a warning)
---------------------------------------------------------------------------
scenarios.loot_bfix_bis_gain_label = function()
    local ns = gameWarrior()
    MOCK.Tick(6)
    saveRun(ns)
    local L, B = ns.Loot, ns.LootBis
    local g = L.Gain(BOOTS)
    check(type(g) == "table" and g.est, "the boots are an estimate")
    local text, tone = B.GainText(BOOTS, 8)
    check(plain(text) == L.GainShort(g), "Best in Slot shows the page's text: " .. plain(text) .. " vs " .. L.GainShort(g))
    check(plain(text):find(APPROX, 1, true) == 1, "an estimate starts with ≈")
    check(tone == L.GainTone(g), "the page's tone: " .. tostring(tone))
    local _, _, kind = B.Gain(BOOTS, 8)
    check(kind == "estimate", "kind estimate: " .. tostring(kind))
    -- Inside 2 errors: "≈ same", plain.
    saveRun(ns, { { item = RING_NEW, slot = 11, pct = 0.1, err = 0.4, dps = 0.5 }, { item = RING_NEW, slot = 12, pct = 0.05, err = 0.4, dps = 0.2 } })
    local g2 = L.Gain(RING_NEW)
    local t2, tone2 = B.GainText(RING_NEW, 11)
    check(plain(t2) == APPROX .. " same" and plain(t2) == L.GainShort(g2), "≈ same: " .. plain(t2))
    check(tone2 == "plain", "same is plain: " .. tostring(tone2))
    -- A loss: plain like the page (never the warning tone).
    saveRun(ns, { { item = RING_WEAK, slot = 11, pct = -3, err = 0.2, dps = -15 }, { item = RING_WEAK, slot = 12, pct = -4, err = 0.2, dps = -20 } })
    local t3, tone3 = B.GainText(RING_WEAK, 11)
    check(tone3 == "plain" and tone3 == L.GainTone(L.Gain(RING_WEAK)), "a loss is plain: " .. tostring(tone3))
    check(plain(t3) == L.GainShort(L.Gain(RING_WEAK)), "loss text as the page: " .. plain(t3))
    check(not plain(t3):find("±", 1, true), "no error on a cell (the page shows none)")
end

---------------------------------------------------------------------------
-- 4. A pair whose other worn item is unknown: "?" everywhere, never the
-- gain against the known one alone
---------------------------------------------------------------------------
scenarios.loot_bfix_pair_unknown = function()
    local ns = gameWarrior()
    MOCK.equipped[11] = MOCK.ItemLink(RING_B, "Ring B")       -- +8, known
    MOCK.equipped[12] = MOCK.ItemLink(LOADING, "Loading Ring") -- not loaded
    ns.Sim.Invalidate()
    MOCK.Tick(6)
    saveRun(ns)
    local L, UI, B = ns.Loot, ns.LootUI, ns.LootBis
    local g, why = L.Gain(RING_WEAK)
    check(g == ns.UNKNOWN, "? against an unknown ring: " .. L.GainShort(g))
    check(why == "loading", "why: the worn ring is loading: " .. tostring(why))
    check(L.GainTone(g) == "unknown", "unknown tone")
    check(not UI.IsUpgrade(RING_WEAK), "Upgrades only: not an upgrade (?)")
    local _, uwhy = UI.GainOf(RING_WEAK)
    check(uwhy == "loading", "Upgrades counts it as ? (" .. tostring(uwhy) .. ")")
    local f = CreateFrame("Frame", "GroupLootFrame1", UIParent)
    f.rollID = 7
    f:Show()
    GetLootRollItemLink = function() return MOCK.ItemLink(RING_WEAK, "Weak Ring") end
    GetLootRollItemInfo = function() return 0, "x", 1, 3, false, true, true, true end
    local note = plain((L.RollNoteText(7)))
    check((note:find("?", 1, true) or note:find("Reading", 1, true)) and not note:find("Need", 1, true) and not note:find("Pass", 1, true), "roll note: ? (" .. note .. ")")
    check(plain((B.GainText(RING_WEAK, 11))) == "?" and plain((B.GainText(RING_WEAK, 12))) == "?", "Best in Slot cells: ?")
    -- The ring loads: the gain is worked out (no stale "?").
    MOCK.items[LOADING] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    local g2 = L.Gain(RING_WEAK)
    check(type(g2) == "table" and g2.slot == 12, "loaded: rated against the weaker ring: " .. L.GainShort(g2))
end

---------------------------------------------------------------------------
-- 5. Item stats: the client is asked only for an item it has (GetItemStats
-- of an uncached item may be a server request, or an empty table)
---------------------------------------------------------------------------
scenarios.loot_bfix_item_stats_cached_only = function()
    local ns = gameWarrior()
    MOCK.Tick(6)
    saveRun(ns)
    local Sim, L = ns.Sim, ns.Loot
    MOCK.items[UNCACHED] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_STRENGTH_SHORT = 50 } }
    local asked = {}
    local cached = { [UNCACHED] = false }
    C_Item.IsItemDataCachedByID = function(id) if cached[id] == nil then return true end return cached[id] end
    local gs = C_Item.GetItemStats
    C_Item.GetItemStats = function(link)
        local id = tonumber(tostring(link):match("item:(%d+)"))
        asked[id] = (asked[id] or 0) + 1
        if cached[id] == false then return {} end   -- the bad case: an empty table, no error
        return gs(link)
    end
    local requested = {}
    local rl = C_Item.RequestLoadItemDataByID
    C_Item.RequestLoadItemDataByID = function(id) requested[#requested + 1] = id return rl and rl(id) end
    local st, why = Sim.ItemStats(UNCACHED)
    check(st == nil and why == "loading", "uncached: loading, never 0 stats: " .. tostring(why))
    check(not asked[UNCACHED], "GetItemStats not called for an item the client lacks")
    local g, gwhy = L.Gain(UNCACHED)
    check(g == ns.UNKNOWN and gwhy == "loading", "the gain is ?: " .. tostring(gwhy))
    check(#requested == 0, "a gain read requests nothing")
    -- A run's read (ask): one paced request.
    Sim.ItemStats(UNCACHED, nil, true)
    Sim.ItemStats(UNCACHED, nil, true)
    MOCK.Tick(0.02)
    check(#requested == 1 and requested[1] == UNCACHED, "one request, paced: " .. #requested)
    -- Cached now: read from the client.
    cached[UNCACHED] = true
    local st2 = Sim.ItemStats(UNCACHED)
    check(st2 and st2.str == 50, "cached: the client's stats")
    -- A worn item (a link): read as before.
    check(Sim.ItemStats(RING_A, MOCK.ItemLink(RING_A, "Ring A")).str == 4, "worn item by link")
    -- The probe says what GetItemStats returns for an uncached item.
    local lines = table.concat(Sim.ProbeLines(), "\n")
    check(lines:find("GetItemStats uncached", 1, true), "a probe line")
end

---------------------------------------------------------------------------
-- 6. Stopping a Best in Slot search stops only its own run; the gains
-- runner never starts a run while a search is going
---------------------------------------------------------------------------
scenarios.loot_bfix_bis_stop_keeps_gains = function()
    local ns = gameWarrior()
    MOCK.Tick(6)
    saveRun(ns)
    local L, B, Sim = ns.Loot, ns.LootBis, ns.Sim
    L.RunGains("mine")
    local _, mine = L.GainQueue()
    check(mine ~= nil and Sim.State().running, "gains running")
    -- Saved weights: the search starts with its fast pass (a job, no run of its own).
    check(B.Search({ cands = { [8] = { BOOTS } }, save = false }), "search started")
    check(B.State().phase == "fast", "fast pass: " .. tostring(B.State().phase))
    B.Stop()
    for _ = 1, 3 do MOCK.Tick(0.016) end
    local _, mine2 = L.GainQueue()
    check(L.SimStatus().kind ~= "stopped", "the gains run goes on: " .. tostring(L.SimStatus().text))
    check(mine2 ~= nil or L.SimStatus().kind == "done", "still ours: " .. tostring(L.SimStatus().kind))
end

scenarios.loot_bfix_gains_wait_for_search = function()
    local ns = gameWarrior()
    MOCK.Tick(6)
    saveRun(ns)
    local L, B, Sim = ns.Loot, ns.LootBis, ns.Sim
    local gainsDuringSearch, gainsAfter = 0, 0
    local run = Sim.Run
    Sim.Run = function(setup, opts, cb)
        if opts and opts.seed == nil then   -- the gains runner's (Best in Slot's runs carry their seed)
            if B.Running() then gainsDuringSearch = gainsDuringSearch + 1 else gainsAfter = gainsAfter + 1 end
        end
        return run(setup, opts, cb)
    end
    local done
    check(B.Search({ cands = { [8] = { BOOTS } }, save = false, tune = { short = 6, full = 10 }, onDone = function(_, w) done = w or "done" end }),
        "search started")
    L.RunGains("mine")
    check(ticksUntil(function() return done ~= nil end, 20000), "the search ended")
    check(done == "done", "the search was not cut short: " .. tostring(done))
    check(gainsDuringSearch == 0, "no gains run during the search: " .. gainsDuringSearch)
    check(ticksUntil(function() return gainsAfter > 0 end, 200), "the gains start after it")
    Sim.Run = run
end

---------------------------------------------------------------------------
-- 8. One character read serves Loot and Best in Slot; after an event the
-- read is done in a background job, not by the first gain shown
---------------------------------------------------------------------------
scenarios.loot_bfix_one_read = function()
    local ns = gameWarrior()
    MOCK.Tick(6)
    saveRun(ns)
    local Sim, L, B = ns.Sim, ns.Loot, ns.LootBis
    local reads, inJob = 0, 0
    local cs = Sim.CurrentSetup
    Sim.CurrentSetup = function(...)
        reads = reads + 1
        if coroutine.running() then inJob = inJob + 1 end
        return cs(...)
    end
    Sim.Invalidate()
    L.Gain(BOOTS)
    B.GainText(BOOTS, 8)
    B.Fingerprint()
    check(reads == 1, "Loot and Best in Slot share one read: " .. reads)
    check(L.Fingerprint() == B.Fingerprint(), "the same fingerprint")
    -- An invalidating event: the read comes back in a job.
    reads, inJob = 0, 0
    MOCK.FireEvent("UNIT_INVENTORY_CHANGED", "player")
    ticksUntil(function() return not ns.Data.Busy() end, 50)
    check(reads >= 1 and inJob == reads, "re-read in the background: " .. reads .. " / " .. inJob)
    local before = reads
    local g = L.Gain(BOOTS)
    check(type(g) == "table" and reads == before, "the next gain reads nothing: " .. (reads - before))
    -- Nobody used a fingerprint: nothing read after an event.
    Sim.Invalidate()
    reads = 0
    MOCK.FireEvent("SPELLS_CHANGED")
    ticksUntil(function() return not ns.Data.Busy() end, 50)
    check(reads == 0, "no read when nothing was asked since: " .. reads)
    Sim.CurrentSetup = cs
end

---------------------------------------------------------------------------
-- 9. /talod bis <view>; /talod loot bis keeps the view you were on
---------------------------------------------------------------------------
scenarios.loot_bfix_bis_command_views = function()
    local ns = gameWarrior()
    MOCK.Tick(6)
    local B, UI = ns.LootBis, ns.LootUI
    slash("bis planner")
    check(UI.IsShown() and B.Sub() == "planner", "bis planner: " .. tostring(B.Sub()))
    slash("bis gear")
    check(B.Sub() == "gear", "bis gear: " .. tostring(B.Sub()))
    slash("loot bis")
    check(B.Sub() == "gear", "loot bis keeps the view: " .. tostring(B.Sub()))
    slash("bis")
    check(B.Sub() == "gear", "bis keeps the view: " .. tostring(B.Sub()))
    slash("bis sheet")
    check(B.Sub() == "sheet", "bis sheet")
    slash("loot bis planner")
    check(B.Sub() == "planner", "loot bis planner")
end

---------------------------------------------------------------------------
-- 10. A re-run or a search step waiting for combat goes on at the next
-- tick out of combat, even when the combat flag outlasted the event
---------------------------------------------------------------------------
scenarios.loot_bfix_waiting_retry = function()
    local ns = gameWarrior()
    MOCK.Tick(16)   -- past the quiet time after login
    local L, B, Sim = ns.Loot, ns.LootBis, ns.Sim
    -- The run after login (spec 15a #14) is not this test's: stopped.
    for _ = 1, 40 do MOCK.Tick(0.5) end
    Sim.Stop()
    L.StopGains()
    -- The automatic re-run: a gear change, then combat before it starts.
    MOCK.equipped[8] = MOCK.ItemLink(BOOTS, "Boots")
    Sim.Invalidate()
    MOCK.units.player.combat = true
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 8, true)
    MOCK.Tick(0.3)
    check(L.AutoPending(), "pending in combat")
    -- Combat ends but the flag is still set when the event comes (pet, group).
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    MOCK.Tick(0.3)
    check(not Sim.State().running, "still in combat: nothing starts")
    MOCK.units.player.combat = false
    check(ticksUntil(function() return Sim.State().running or select(2, L.GainQueue()) ~= nil end, 40, 0.3),
        "the re-run starts at a tick out of combat")
    Sim.Stop()
    L.StopGains()
    -- A search step due in combat.
    saveRun(ns)
    for _ = 1, 3 do MOCK.Tick(0.3) end
    local done
    -- Combat starts while the fast pass works: its next step is due in combat.
    local armed, itemStats = true, Sim.ItemStats
    Sim.ItemStats = function(...)
        if armed and coroutine.running() and B.State().phase == "fast" then
            armed = false
            MOCK.units.player.combat = true
        end
        return itemStats(...)
    end
    local NEW_BOOTS = 990610
    MOCK.items[NEW_BOOTS] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_STRENGTH_SHORT = 15 } }
    check(B.Search({ cands = { [8] = { NEW_BOOTS } }, save = false, tune = { short = 6, full = 10 }, onDone = function(_, w) done = w or "done" end }),
        "search started")
    check(ticksUntil(function() return B.State().waiting end, 400), "a step waits for combat")
    Sim.ItemStats = itemStats
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")   -- the flag is still set
    MOCK.Tick(0.3)
    check(B.State().waiting, "still waiting")
    MOCK.units.player.combat = false
    check(ticksUntil(function() return not B.State().waiting end, 40, 0.3), "the step goes on at a tick out of combat")
    check(ticksUntil(function() return done ~= nil end, 20000), "the search ends: " .. tostring(done))
end

---------------------------------------------------------------------------
-- Parity: the Sheet names how items are rated, with a link to the setting
---------------------------------------------------------------------------
scenarios.loot_bfix_sheet_rate_by = function()
    local ns = gameWarrior()
    MOCK.Tick(6)
    local UI, B = ns.LootUI, ns.LootBis
    UI.ShowPage("bis", "Sheet")
    local v = B.View()
    -- Before a search the count line and its "rated by" wait for a result;
    -- how items are rated stays on the rate-by link.
    check(plain(v.found:GetText()) == "" and plain(v.total:GetText()) == "", "no count line before a search: " .. plain(v.found:GetText()))
    check(plain(v.modelNote:GetText()):find("Run the Best in Slot search", 1, true), "the line under the model says what to do")
    TALODDB.lootRateBy = "weights"
    UI.Refresh()
    check(plain(v.rateBy.label:GetText()):find("stat weights", 1, true), "rated by stat weights: " .. plain(v.rateBy.label:GetText()))
    local opened
    local os_ = ns.Options.OpenSection
    ns.Options.OpenSection = function(key, search) opened = { key, search } end
    v.rateBy:Fire("OnClick", "LeftButton")
    ns.Options.OpenSection = os_
    check(opened and opened[1] == "loot" and opened[2] == "Rate items by", "the link opens Settings › Loot › Rate items by")
    TALODDB.lootRateBy = nil
    UI.ShowPage("bis", "Your gear")
    check(not v.rateBy:IsShown(), "only on the Sheet and the Planner")
end

---------------------------------------------------------------------------
-- Parity: "Simulate this item" makes Your gear compare it
---------------------------------------------------------------------------
scenarios.loot_bfix_simulate_item_your_gear = function()
    local ns = gameWarrior()
    MOCK.Tick(6)
    saveRun(ns)
    local L, UI, B = ns.Loot, ns.LootUI, ns.LootBis
    local menu = L.ItemMenu(UIParent, BOOTS)
    local pick
    for _, it in ipairs(menu.items) do if it.label == "Simulate this item" then pick = it.pick end end
    check(pick, "the menu entry")
    pick()
    check(UI.IsShown() and B.Sub() == "gear", "Your gear opens: " .. tostring(B.Sub()))
    check(B.Compared() == BOOTS, "the item is compared")
    local v = B.View()
    local card = v.scroll:Used("bcompare")[1]
    check(card and card:IsShown(), "a compare card on Your gear")
    check(plain(card.value:GetText()):find("queued", 1, true) or plain(card.value:GetText()):find("Simulating", 1, true)
        or plain(card.value:GetText()):find(APPROX, 1, true), "while it runs: " .. plain(card.value:GetText()))
    check(ticksUntil(function()
        local g = L.Gain(BOOTS)
        return type(g) == "table" and not g.est
    end, 20000), "its simulation lands")
    UI.Refresh()
    card = v.scroll:Used("bcompare")[1]
    check(plain(card.value:GetText()):find("simulated", 1, true), "the result: " .. plain(card.value:GetText()))
end

---------------------------------------------------------------------------
-- Parity (§6.5): measured DPS against the simulation; "rough" past 10 %
---------------------------------------------------------------------------
scenarios.loot_bfix_measured_dps = function()
    local ns = gameWarrior()
    MOCK.Tick(6)
    saveRun(ns)
    local L, UI, B, Sim = ns.Loot, ns.LootUI, ns.LootBis, ns.Sim
    C_DamageMeter = nil
    check(B.MeterDps() == nil, "no built-in meter: nothing read")
    UI.ShowPage("bis", "Your gear")
    local v = B.View()
    local card = v.scroll:Used("bmeasure")[1]
    check(card and card.box and card.save, "a typed DPS box on Your gear")
    card.box:SetText("480")
    card.save:Fire("OnClick", "LeftButton")
    local checks = L.Checks()
    check(#checks == 1 and checks[1].sim == DPS and checks[1].measured == 480 and checks[1].source == "typed",
        "saved: " .. tostring(checks[1] and checks[1].measured))
    local raw = Sim.CharStore(false).checks[1]
    check(type(raw) == "string" and raw:match("^%d+|500|480|typed$"), "packed at|sim|measured|source: " .. tostring(raw))
    check(not L.ModelRough(), "4 % off: not rough")
    -- Garbage is refused.
    card = v.scroll:Used("bmeasure")[1]
    card.box:SetText("fast")
    card.save:Fire("OnClick", "LeftButton")
    check(#L.Checks() == 1, "not a number: not saved")
    -- Two checks far off: rough, shown on the results.
    L.AddCheck(DPS, 400, "typed")
    L.AddCheck(DPS, 420, "typed")
    local rough, off = L.ModelRough()
    check(rough and off > 10, "rough past 10 %: " .. tostring(off))
    UI.Refresh()
    local found = false
    for _, f in ipairs(v.scroll:Used("bline")) do
        if plain(f.label:GetText()) == "DPS" and plain(f.value:GetText()):find("rough", 1, true) then found = true end
    end
    check(found, "Your gear's DPS says rough")
    check(plain(L.GainLong(L.Gain(BOOTS))):find("rough", 1, true), "gain lines say rough")
    -- Capped.
    for i = 1, 40 do L.AddCheck(DPS, 500 + i, "typed") end
    check(#Sim.CharStore(false).checks == L.MAX_CHECKS, "capped at " .. L.MAX_CHECKS)
    check(not L.ModelRough(), "back within 10 %: no longer rough")
    -- A readable built-in meter (out of combat): one click compares it.
    Enum = Enum or {}
    Enum.DamageMeterType = { DamageDone = 0 }
    Enum.DamageMeterSessionType = { Current = 1 }
    C_DamageMeter = { GetCombatSessionFromType = function(sessionType, meterType)
        return { durationSeconds = 60, combatSources = { { isLocalPlayer = false, amountPerSecond = 900 },
            { isLocalPlayer = true, amountPerSecond = 510, totalAmount = 30600 } } }
    end }
    check(B.MeterDps() == 510, "the meter's DPS: " .. tostring(B.MeterDps()))
    UI.Refresh()
    card = v.scroll:Used("bmeasure")[1]
    check(card.meter and card.meter:IsShown(), "Compare with your last fight")
    local n = #L.Checks()
    card.meter:Fire("OnClick", "LeftButton")
    check(L.Checks()[#L.Checks()].source == "meter" and L.Checks()[#L.Checks()].measured == 510, "saved from the meter")
    check(#L.Checks() == math.min(n + 1, L.MAX_CHECKS), "one more check")
    -- A secret meter value: unknown, the typed box stays.
    C_DamageMeter = { GetCombatSessionFromType = function()
        return { combatSources = { { isLocalPlayer = true, amountPerSecond = MOCK.Secret and MOCK.Secret(510) or nil } } }
    end }
    check(B.MeterDps() == nil, "a secret meter value is unknown")
    -- In combat: never read.
    C_DamageMeter = { GetCombatSessionFromType = function() error("read in combat") end }
    MOCK.lockdown = true
    check(B.MeterDps() == nil, "not in combat")
    MOCK.lockdown = false
    C_DamageMeter = nil
    check(table.concat(B.ProbeLines(), "\n"):find("damage meter", 1, true), "a probe line for the meter")
end

---------------------------------------------------------------------------
-- 2 / 7. Big lists in steps: real data, the CPU clock. Every job slice
-- within its budget, every frame of the page under 16 ms.
---------------------------------------------------------------------------
-- The collector's own pauses are the client's business: stopped in each measured frame and click,
-- a full collection between them once the heap grew by 8 MB (outside the measurement).
local gcBase
local function GcBetween()
    local now = collectgarbage("count")
    if not gcBase or now - gcBase > 8 * 1024 then
        collectgarbage("collect")
        gcBase = collectgarbage("count")
    end
end
local function instrument(ns)
    local st = { slice = 0, frame = 0, sync = 0, what = "" }
    local resume = coroutine.resume
    local function pack(...) return { n = select("#", ...), ... } end
    coroutine.resume = function(co, ...)
        local a = cpuMs()
        local r = pack(resume(co, ...))
        local used = cpuMs() - a
        if used > st.slice then st.slice = used end
        return unpack(r, 1, r.n)
    end
    -- The mock's own frame loop (every frame's OnUpdate in Lua) is not the addon's: an idle
    -- tick (the median of 31) is taken off, as in the other frame gates.
    local idle = {}
    for i = 1, 31 do local b = cpuMs() MOCK.Tick(0) idle[i] = cpuMs() - b end
    table.sort(idle)
    st.idle = idle[16]
    -- What ran in the worst frame (Data's own timings of 1 ms and up), for the report.
    local D, inFrame = ns.Data, {}
    local time0 = D.Time
    D.Time = function(kind, name, ms)
        if ms then inFrame[#inFrame + 1] = string.format("%s %s %.2f", kind, type(name) == "string" and name or "window", ms) end
        return time0(kind, name, ms)
    end
    function st.tick(dt)
        inFrame = {}
        collectgarbage("stop")
        local a = cpuMs()
        MOCK.Tick(dt or 0.016)
        local used = cpuMs() - a - st.idle
        collectgarbage("restart")
        GcBetween()
        if used > st.frame then st.frame, st.frameWhat = used, table.concat(inFrame, ", ") end
    end
    function st.timed(label, fn)
        collectgarbage("stop")
        local a = cpuMs()
        fn()
        local used = cpuMs() - a
        collectgarbage("restart")
        GcBetween()
        if used > st.sync then st.sync, st.what = used, label end
        return used
    end
    function st.untilDone(cond, n)
        for _ = 1, n or 40000 do
            if cond() then return true end
            st.tick(0.016)
        end
        return cond()
    end
    function st.restore() coroutine.resume = resume D.Time = time0 end
    return st
end

local function bigCase()
    debugprofilestop = cpuMs
    local ns = gameWarrior()
    MOCK.Tick(6)
    saveRun(ns)
    return ns
end

-- One measure per run, never the best of several in one run (that let a figure over the rule in
-- most tries pass); T.frameRuns holds the first load, the median and each frame at its cheapest.
local function bestOf(fn) return fn() end

scenarios.loot_bfix_cost_bis_lists = function()
    return T.frameRuns(function(run)
        local fr = {}
        local ns = bigCase()
        local B, UI = ns.LootBis, ns.LootUI
        local D = ns.Data
        UI.ShowPage("bis", "Planner")
        local v = B.View()
        local st = instrument(ns)
        B.PoolSoon(60)
        check(st.untilDone(function() return not D.Busy() end), "the pool built")
        local pool = B.Pool(60)
        check(#pool > 1000, "the real pool: " .. #pool)
        local r = bestOf(function()
            st.slice, st.frame, st.sync = 0, 0, 0
            D.Forget("lootbis:cands")
            D.Forget("lootbis:pick")
            for _, slot in ipairs({ 11, 5, 16 }) do
                st.timed("picker open " .. slot, function() v.picker:Open(slot) end)
                st.untilDone(function() return not D.Busy() and #(v.picker.list.all or {}) > 1 end)
                st.timed("picker search " .. slot, function()
                    v.picker.search:SetText("e")
                    v.picker.search:Fire("OnTextChanged")
                end)
                for _ = 1, 3 do st.tick(0.2) end
                st.timed("planner redraw, picker open " .. slot, function() UI.Refresh() end)
                v.picker:Hide()
            end
            st.timed("filter open", function() v.filterBtn:Fire("OnClick", "LeftButton") end)
            B.SetFilter("minChance", nil, 5)
            st.untilDone(function() return not D.Busy() end)
            st.timed("sheet redraw, filter open", function() UI.ShowPage("bis", "Sheet") UI.Refresh() end)
            v.filter:Hide()
            B.SetFilter("minChance", nil, 0)
            local worst = math.max(st.frame, st.sync)
            return { ok = worst <= 4.07, worst = worst, slice = st.slice, frame = st.frame, sync = st.sync, what = st.what }
        end)
        st.restore()
        debugprofilestop = nil
        -- The slices are within the frames measured here; their own figure is printed (a soft target).
        print(string.format("bis lists: job slices %.2f ms, frames %.2f ms, clicks %.2f ms (%s)", r.slice, r.frame, r.sync, r.what))
        fr["loot_bfix_cost_bis_lists: frames while lists build"] = r.frame
        fr["loot_bfix_cost_bis_lists: clicks and redraws"] = r.sync
        check(#(v.picker.list.all or {}) >= 1, "the picker listed its rows")
        return fr
    end)
end

scenarios.loot_bfix_cost_bis_search = function()
    return T.frameRuns(function(run)
        local fr = {}
        local ns = bigCase()
        local B, UI, Sim = ns.LootBis, ns.LootUI, ns.Sim
        TALODDB.lootSimSpeed = "smooth"
        local budget = Sim.Budget()
        local tune = B.TUNE
        B.TUNE = { top = 3, leaders = 1, ringLeaders = 2, short = 4, full = 8, seed = 1 }
        local st = instrument(ns)
        B.PoolSoon(60)
        st.untilDone(function() return not ns.Data.Busy() end)
        UI.ShowPage("bis", "Sheet")
        local r = bestOf(function()
            st.slice, st.frame = 0, 0
            ns.Data.Forget("lootbis:cands")
            local ok, why = B.Search({ save = false })
            check(ok, "search: " .. tostring(why))
            st.untilDone(function() return not B.Running() end, 60000)
            return { ok = st.frame <= 4.07, worst = st.frame, slice = st.slice, frame = st.frame, what = st.frameWhat }
        end)
        st.restore()
        B.TUNE = tune
        TALODDB.lootSimSpeed = nil
        debugprofilestop = nil
        check(B.State().phase == "done", "the search finished: " .. tostring(B.State().why))
        -- The speed's budget is a soft target (printed); the hard limit is the frame rule.
        print(string.format("bis search: slices %.2f ms (soft target: budget %d + 1.5), worst frame %.2f ms (in it: %s)", r.slice, budget,
            r.frame, tostring(r.what)))
        fr["loot_bfix_cost_bis_search: search frames"] = r.frame
        return fr
    end)
end

-- The For you build from cold (every memo forgotten: the first open after a
-- login or a data change) keeps each frame's slice inside the shared budget
-- (Data's 4 ms, plus half a millisecond for the step that crosses it), and
-- its jobs never run long between two steps; on the CPU clock, so a busy
-- machine does not count.
local SHARED_BUDGET, STRETCH_MAX = 4, 1.5
scenarios.loot_bfix_cost_for_you = function()
    return T.frameRuns(function(run)
        local fr = {}
        local ns = bigCase()
        local UI, D = ns.LootUI, ns.Data
        local st = instrument(ns)
        local limit = SHARED_BUDGET + 0.5
        -- The longest run without a step in the page's own jobs (job:loot...).
        local ours = setmetatable({}, { __mode = "k" })
        local background, step, resume = D.Background, D.Step, coroutine.resume
        D.Background = function(name, fn, sources, opts)
            if name:find("^job:loot") then
                return background(name, function(...) ours[coroutine.running()] = true return fn(...) end, sources, opts)
            end
            return background(name, fn, sources, opts)
        end
        local last, stretch = nil, 0
        D.Step = function()
            local co = coroutine.running()
            if co and ours[co] and last then
                local t = cpuMs()
                if t - last > stretch then stretch = t - last end
            end
            step()
            last = co and ours[co] and cpuMs() or nil
        end
        local timedResume = coroutine.resume
        coroutine.resume = function(co, ...)
            last = cpuMs()
            local out = { n = 0 }
            local function keep(...) out.n = select("#", ...) for i = 1, out.n do out[i] = select(i, ...) end end
            keep(timedResume(co, ...))
            if ours[co] and last and cpuMs() - last > stretch then stretch = cpuMs() - last end
            last = nil
            return unpack(out, 1, out.n)
        end
        local r = bestOf(function()
            st.untilDone(function() return not D.Busy() end)
            D.Forget()
            st.slice, st.frame, st.sync, stretch = 0, 0, 0, 0
            UI.ShowPage("foryou", "Overview")
            st.untilDone(function() return not D.Busy() end)
            st.timed("all upgrades", function() UI.ShowPage("foryou", "All upgrades") end)
            st.untilDone(function() return not D.Busy() end)
            st.timed("all upgrades redraw", function() UI.Refresh() end)
            local worst = math.max(st.frame, st.sync)
            -- The try nearest the rule counts when none keeps it.
            return { ok = worst <= 4.07, worst = worst, slice = st.slice, stretch = stretch,
                frame = st.frame, sync = st.sync, what = st.what }
        end)
        coroutine.resume = resume
        D.Background, D.Step = background, step
        st.restore()
        debugprofilestop = nil
        -- The slice budget and the stretch between steps are soft targets here (printed): the work
        -- gate (loot_ui_work_large, instruction counts) gates For you's stretches exactly.
        if r.slice > limit or r.stretch > STRETCH_MAX then
            print(string.format("soft target: For you slices %.2f ms (budget %d), %.2f ms between two steps (%.1f)", r.slice,
                SHARED_BUDGET, r.stretch, STRETCH_MAX))
        end
        fr["loot_bfix_cost_for_you: For you frames"] = r.frame
        fr["loot_bfix_cost_for_you: All upgrades draw"] = r.sync
        return fr
    end)
end

-- The For you rows as text: the candidates, All upgrades (order, group,
-- expected gain) and the best places (order, score), for comparing builds.
local function forYouText(ns, level)
    local UI = ns.LootUI
    local out = {}
    local function add(fmt, ...) out[#out + 1] = string.format(fmt, ...) end
    for _, src in ipairs({ "all", "dungeon", "world" }) do
        for _, c in ipairs(UI.Candidates(level, src, "all")) do
            add("c %s %s %s %s %s %s", src, tostring(c.item), tostring(c.chance), tostring(c.from), tostring(c.source), tostring(c.slot))
        end
        local rows = UI.Upgrades(level, src, "all")
        add("u %s n=%d up=%d unknown=%d", src, rows.n, rows.up, rows.unknownGain)
        for _, r in ipairs(rows) do
            add("r %s %s %d %s %s %s", src, tostring(r.item), r.group, r.ev and string.format("%.6f", r.ev) or "-",
                r.g and string.format("%.6f", r.g.pct) or "-", tostring(r.chance))
        end
    end
    local best = UI.BestFor(level)
    for _, e in ipairs(best.list) do
        add("b %s %.6f %d %d %d", tostring(e.inst.id), e.score, e.ups, e.unknownChance, e.unknownGain)
    end
    add("best %s", tostring(best.best and best.best.inst.id))
    return out
end

-- A short fingerprint of those lines (order and content).
local function textSum(lines)
    local h = 0
    for _, line in ipairs(lines) do
        for i = 1, #line do h = (h * 31 + line:byte(i)) % 2147483647 end
        h = (h * 31 + 10) % 2147483647
    end
    return h
end

-- Built in steps over many frames on the CPU clock, the For you rows are the
-- ones a single pass builds, and the ones the build gave before it was cut
-- into smaller steps (FOR_YOU_SUM, from the real generated data; a data
-- regeneration changes it).
-- 0.35.0: +2 lines, the Forever dungeons Blackmaw Hold and The Shaper's Terrace in the best places (score 0).
-- 0.35.0: same rows; the best places' scores count only gear the warrior's class may use.
-- 0.35.0: 78 plain items of a random bonus ("... of the Bear") move from "no upgrade" to the
-- Unknown group (their gain is ?, never "same"); the line count is unchanged.
-- 0.35.0: the warrior holds a two-hander, so a shield or an off-hand held item is not rated against
-- an empty off-hand slot (taking it gives the two-hander up): 89 rows of 61 items (45 shield rows,
-- 44 held-item rows; every one of them a shield or held item) move to the Unknown group, 3 of them
-- from the upgrades (Tome of Knowledge, Buru's Skull Fragment, Alabaster Shield); nothing else moves.
-- 0.35.0: same rows and scores; a place's quest rewards whose gain is ? count with its ? gains
-- (read from the gain alone): the ? count of 11 places goes up by 1 to 10 (531, 230, 509, 309,
-- 4292, 4293, 4291, 3291, 289, 3292, 249); nothing else moves.
-- 0.35.0, item effects on a client-like mock: the mock answers GetItemSpell and
-- IsItemDataCachedByID as Forever's client does (an item it has not loaded is read from its
-- generated row). Without them the earlier sums read every item effect as "none" (335 firm
-- upgrades), which no player sees. With them, by unique item: 132 firm upgrades, 777 partly
-- unknown (an effect of the generated row the simulator does not count, as before the
-- guessed-input marks; the row rule is Sim.RowUncounted), 118 counting nothing, 232 no gain,
-- 467 ? gains. The guessed-input marks move none of them (the fixture reads every input); a
-- set piece is marked only with another piece of its set worn (none here); a place's ? quest
-- rewards count only gear your class may use.
-- 0.35.0: same lines; items' Equip stats (hit, crit, attack power ...) now counted from the client
-- tables, and an effect the simulator does not count marks the gain: scores and order move.
-- Then: feral attack power a druid's only, items the client tables cannot vouch for marked, the
-- worn item's effect and the set check on Best in Slot.
-- Then: an item the client's ItemSparse holds has the client's effects, never the Classic row's.
-- Then: whole-token item flags ("x:int.mp5.sta" no longer a fake spell), a row's Use effect marks under
-- Forever's own keys, a Classic-row item's reason whatever its other flags: marks move.
-- Loot release B merge (sim-core + sim-items + gains): same lines and the same scores as sim-items
-- (an item's short hit / crit keys are percents again: before that fix 13959 read 3.14 for 6.6).
-- Moved: 529 rows from ? to the upgrades with the same figure (Loot.GainClass: a partly unknown gain
-- sorts with the upgrades), and 61 shield / held-item rows to ? (the 0.35.0 two-hander rule, which
-- sim-items' branch did not have); nothing else.
local FOR_YOU_LINES, FOR_YOU_SUM = 4974, 429907930
scenarios.loot_bfix_for_you_same_rows = function()
    local ns = gameWarrior()
    MOCK.Tick(6)
    saveRun(ns)
    local D = ns.Data
    -- One pass, no clock: nothing yields.
    local one = forYouText(ns, 60)
    check(#one > 500, "the real candidates: " .. #one .. " lines")
    check(#one == FOR_YOU_LINES and textSum(one) == FOR_YOU_SUM,
        string.format("same rows as before: %d lines, sum %d (was %d, %d)", #one, textSum(one), FOR_YOU_LINES, FOR_YOU_SUM))
    -- In background jobs on the CPU clock with a tiny budget: many slices.
    D.Forget("lootUpgrades")
    D.Forget("lootBest")
    D.Forget("lootui:cands")
    debugprofilestop = cpuMs
    local slices = 0
    for _, src in ipairs({ "all", "dungeon", "world" }) do
        D.Background("test:foryou:" .. src, function() ns.LootUI.Upgrades(60, src, "all") end, nil, { budget = 0.2 })
    end
    D.Background("test:foryou:best", function() ns.LootUI.BestFor(60) end, nil, { budget = 0.2 })
    for _ = 1, 100000 do
        if not D.Busy() then break end
        MOCK.Tick(0.016)
        slices = slices + 1
    end
    check(not D.Busy(), "the jobs finished")
    check(slices > 20, "built over many frames: " .. slices)
    debugprofilestop = nil
    local stepped = forYouText(ns, 60)
    check(#stepped == #one, string.format("as many lines: %d vs %d", #stepped, #one))
    local firstDiff
    for i = 1, math.max(#one, #stepped) do
        if one[i] ~= stepped[i] then firstDiff = i break end
    end
    check(not firstDiff, "same rows built in steps" .. (firstDiff and (": line " .. firstDiff .. " " .. tostring(one[firstDiff])
        .. " vs " .. tostring(stepped[firstDiff])) or ""))
end

---------------------------------------------------------------------------
-- 0.35.0 after a /reload, before the game restart that loads its new files
-- (the simulator files and LootBis.lua): the Loot page works with gains `?`,
-- Best in Slot says it needs the restart, nothing errors.
---------------------------------------------------------------------------
local NEW_IN_035 = { "SimData.lua", "Sim.lua", "SimClassesWarrior.lua", "SimClassesHybrids.lua", "SimClassesCasters.lua",
    "SimClassesPhysical.lua", "SimSets.lua", "SimBuffs.lua", "LootBis.lua", "LootPins.lua", "LootGoals.lua" }
local function reloadWithout035(iface)
    local ns = boot(iface, { playerLevel = 60, without = NEW_IN_035 })
    MOCK.class = "WARRIOR"
    MOCK.items[SWORD] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.items[BOOTS] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_AGILITY_SHORT = 5 } }
    MOCK.equipped[16] = MOCK.ItemLink(SWORD, "Big Sword")
    MOCK.Tick(6)
    check(ns.Sim == nil and ns.LootBis == nil and ns.LootPins == nil and ns.Loot and ns.LootUI, "the new files are not loaded, the Loot page is")
    local L, UI = ns.Loot, ns.LootUI
    local g = L.Gain(BOOTS)
    check(g == ns.UNKNOWN, "a gain is ? without the simulator")
    check(L.GainCell(BOOTS) == ns.UNKNOWN, "its cell too")
    check(type(L.GainLong(L.Gain(BOOTS))) == "string", "its long line")
    for _, tab in ipairs({ "foryou", "journal", "world", "wishlist" }) do
        check(UI.ShowPage(tab), "the " .. tab .. " tab opens")
        MOCK.Tick(0.5)
    end
    UI.ShowPage("foryou", "All upgrades")
    MOCK.Tick(0.5)
    ns.Tooltip.ItemLines({ SetText = function() end, AddLine = function() end, AddDoubleLine = function() end,
        Show = function() end }, BOOTS)
    local menu = L.ItemMenu(UIParent, BOOTS)
    check(type(menu) == "table", "the item menu")
    MOCK.prints = {}
    TALODBisButton:Fire("OnClick", "LeftButton")
    check(printed("game restart"), "the Best in Slot key says it needs a restart")
    slash("bis")
    slash("loot sim")
    slash("loot export")
    ns.Probe.Run()
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 8)
    MOCK.Tick(2)
    -- Home's On screen card has no "Dungeon entrance pins" row without LootPins.lua, and every
    -- switch it shows, toggled off and on, writes only keys loaded code declares.
    local Nav = ns.Nav
    Nav.Go("home")
    local home = TALODMainMenu
    check(home and home.pieces and home.pieces.mappins == nil, "no Dungeon entrance pins row on Home")
    check(Nav.SetPiece("mappins", true) == false and TALODDB.lootMapPins == nil, "its switch writes nothing")
    for key, row in pairs(home.pieces) do
        row.switch:Fire("OnClick", "LeftButton")
        row.switch:Fire("OnClick", "LeftButton")
    end
    noErrors("without the 0.35.0 files")
    local unknown = ns.Store.Unknown()
    check(#unknown == 0, "every saved key still declared: " .. table.concat(unknown, ", "))
end
scenarios.loot_b_reload_without_new_files_forever = function() reloadWithout035(16001) end
scenarios.loot_b_reload_without_new_files_era = function() reloadWithout035(11509) end

---------------------------------------------------------------------------
-- lootTabs has no bis entry by default: the Best in Slot tab is on the bar
-- without one (an old save, a fresh one), and off once set to false.
---------------------------------------------------------------------------
scenarios.loot_b_bis_tab_default = function()
    local ns = gameWarrior()
    local L, UI = ns.Loot, ns.LootUI
    check(ns.defaults.lootTabs.bis == nil and TALODDB.lootTabs and TALODDB.lootTabs.bis == nil, "no bis entry saved")
    check(L.TabShown("bis"), "shown without an entry")
    UI.ShowPage("foryou")
    check(UI.TabKeys():find("bis", 1, true), "on the bar: " .. UI.TabKeys())
    check(L.SetTabShown("bis", false) and TALODDB.lootTabs.bis == false, "set off")
    check(not L.TabShown("bis"), "hidden when false")
    UI.ShowPage("journal")
    check(not UI.TabKeys():find("bis", 1, true), "off the bar: " .. UI.TabKeys())
    noErrors("bis tab")
end

---------------------------------------------------------------------------
-- The Songflower switch is labelled with the client's name of its spell
-- (by spell id), else the data's "Songflower".
---------------------------------------------------------------------------
local function songflowerLabel(ns)
    for _, s in ipairs(ns.Sim.Buffs.Switches()) do
        if s.key == "songflower" then return s.label end
    end
end
local function songflowerCase(iface)
    local ns = gameWarrior(iface)
    local m = ns.Sim.Buffs.Meta("songflower")
    check(m and m.label == "Songflower", "the data's fallback label: " .. tostring(m and m.label))
    local asked = {}
    local oldInfo, oldSpell = GetSpellInfo, C_Spell
    GetSpellInfo = function(id) asked[#asked + 1] = id if id == m.spell or id == m.forever then return "Client Song Name" end end
    C_Spell = nil
    check(songflowerLabel(ns) == "Client Song Name", "the client's name (GetSpellInfo)")
    check(asked[1] == ((iface == 16001 and m.forever) or m.spell), "asked by its spell id: " .. tostring(asked[1]))
    C_Spell = { GetSpellName = function(id) if id == m.spell or id == m.forever then return "Other Client Name" end end }
    check(songflowerLabel(ns) == "Other Client Name", "the client's name (C_Spell.GetSpellName)")
    C_Spell = { GetSpellName = function() return nil end }
    GetSpellInfo = function() return nil end
    check(songflowerLabel(ns) == "Songflower", "nil from the client: Songflower")
    GetSpellInfo, C_Spell = oldInfo, oldSpell
    noErrors("songflower label")
end
scenarios.loot_b_songflower_label_forever = function() songflowerCase(16001) end
scenarios.loot_b_songflower_label_era = function() songflowerCase(11509) end

-- "Run my gains" with All upgrades open, with an item pane beside it, with the Wishlist, with
-- Best in Slot's Sheet open and with the page closed, and a Best in Slot search with the Sheet
-- open: a change the job makes is redrawn on a frame of its own. Every frame within the rule,
-- on three to five fresh loads. Besides the frames' length:
--  * no frame draws the page after its jobs and earlier redraws used the room the code leaves
--    a redraw (Data.ROOM_MS; a tenth more here, the test's clock is not the code's), and no
--    job runs in a frame that drew it;
--  * the runs' worst job slices keep to the budget (2 ms) and the step a slice ends on, held
--    like the frames (T.frameRule: the first load, the median, the cheapest).
-- timers: nil = the mock's order (a C_Timer.After(0) fires at the end of the frame that asked
-- for it); "next" = on the next frame after its OnUpdates, "nextFirst" = on the next frame
-- before them (the game fires it on a later frame and does not say on which side).
local GAINS_SLICE_MS = 3
-- The timer orders of the game, from here on in this load: what C_Timer.After is given waits
-- for the next frame and runs after that frame's OnUpdates ("next") or before them
-- ("nextFirst": a frame created first of all runs them). Returns the function that puts the
-- mock's own order back.
local function LateTimers(mode)
    local after0, tick0 = C_Timer.After, MOCK.Tick
    local held = {}
    C_Timer.After = function(_, fn) held[#held + 1] = fn end
    local function Due() local due = held held = {} return due end
    if mode == "next" then
        MOCK.Tick = function(dt)
            MOCK.timers = MOCK.timers or {}
            for _, fn in ipairs(Due()) do MOCK.timers[#MOCK.timers + 1] = fn end
            return tick0(dt)
        end
    else
        local first = CreateFrame("Frame")
        first._idx = -1
        first:SetScript("OnUpdate", function() for _, fn in ipairs(Due()) do fn() end end)
        check(MOCK.updList[1] == first, "the timer frame runs first")
    end
    return function() C_Timer.After, MOCK.Tick = after0, tick0 end
end
local GAINS_LABEL = { search = "Best in Slot search, Sheet open" }
local function GainsRunFrames(show, timers)
    local slices = {}
    local tag = show .. (timers and (", timers " .. timers) or "")
    local out = T.frameRuns(function(run)
        local ns = bigCase()
        local mockTimers = timers and LateTimers(timers)
        local UI = ns.LootUI
        local st = instrument(ns)
        -- Per frame: the jobs resumed, the page's redraws and their time.
        local D = ns.Data
        local time1, resume1, tick1 = D.Time, coroutine.resume, st.tick
        local usedMs, drawnMs = 0, 0
        local shared, after = 0, 0
        local room = D.ROOM_MS + 0.1
        D.Time = function(kind, name, ms)
            if kind == "redraw" and ms then
                if usedMs >= room then shared = shared + 1 end
                usedMs, drawnMs = usedMs + ms, drawnMs + ms
            end
            return time1(kind, name, ms)
        end
        local function back(a, ...) usedMs = usedMs + (cpuMs() - a) return ... end
        -- The runner starts no slice in a frame whose counted work reached 1 ms.
        coroutine.resume = function(...)
            if drawnMs >= 1.1 then after = after + 1 end
            return back(cpuMs(), resume1(...))
        end
        st.tick = function(dt) usedMs, drawnMs = 0, 0 return tick1(dt) end
        local function Settled() return not ns.Data.Busy() and not UI.LaterBusy() end
        st.untilDone(Settled)
        local measured = false
        local function Measure() measured, st.frame, st.slice, shared, after = true, 0, 0, 0, 0 end
        if show == "upgrades" or show == "item" then UI.ShowPage("foryou", "All upgrades")
        elseif show == "wishlist" then UI.ShowPage("wishlist")
        elseif show == "sheet" or show == "search" then UI.ShowPage("bis", "Sheet")
        else local f = UI.Frame and UI.Frame() if f then f:Hide() end end
        if show == "item" then
            st.untilDone(Settled)
            local rows = UI.Upgrades(60, "all", "all")
            check(rows[1] ~= nil, "an item to open")
            UI.ShowItem(rows[1].item)
            st.untilDone(Settled)
            check(UI.state.item == rows[1].item and UI.Frame().pane and UI.Frame().pane:IsShown(), "the item pane is open")
        end
        if not measured then
            st.untilDone(Settled)
            Measure()
        end
        TALODDB.lootSimSpeed = "smooth"
        if show == "search" then
            check(ns.LootBis.StartSearch(), "the search started")
            st.untilDone(function() return not ns.LootBis.Running() and Settled() end, 200000)
            check(not ns.LootBis.Running(), "the search ended")
        else
            ns.Loot.RunGains("mine")
        end
        st.untilDone(function() return Settled() and not (ns.Sim.State and ns.Sim.State().running) end, 60000)
        coroutine.resume, D.Time = resume1, time1
        st.restore()
        if mockTimers then mockTimers() end
        slices[#slices + 1] = { st.slice }
        TALODDB.lootSimSpeed = nil
        debugprofilestop = nil
        local what = GAINS_LABEL[show] or ("Run my gains, " .. tag)
        print(string.format("%s: worst frame %.2f ms (in it: %s), worst job slice %.2f ms", what, st.frame, tostring(st.frameWhat), st.slice))
        check(shared == 0, tag .. ": the page drawn in a frame that jobs or a redraw had used, " .. shared .. " times")
        check(after == 0, tag .. ": a job ran in a frame that had drawn the page, " .. after .. " times")
        return { [what] = st.frame }
    end)
    T.frameRule((GAINS_LABEL[show] or ("Run my gains, " .. tag)) .. ": worst job slice", slices, GAINS_SLICE_MS)
    return out
end
scenarios.loot_bfix_gains_run_upgrades_open = function() GainsRunFrames("upgrades") end
scenarios.loot_bfix_gains_run_upgrades_open_timers_next = function() GainsRunFrames("upgrades", "next") end
scenarios.loot_bfix_gains_run_upgrades_open_timers_first = function() GainsRunFrames("upgrades", "nextFirst") end
scenarios.loot_bfix_gains_run_item_pane_open = function() GainsRunFrames("item") end
scenarios.loot_bfix_gains_run_item_pane_open_timers_next = function() GainsRunFrames("item", "next") end
scenarios.loot_bfix_gains_run_wishlist_open = function() GainsRunFrames("wishlist") end
scenarios.loot_bfix_gains_run_sheet_open = function() GainsRunFrames("sheet") end
scenarios.loot_bfix_gains_run_page_closed = function() GainsRunFrames("closed") end
scenarios.loot_bfix_bis_search_sheet_open = function() GainsRunFrames("search") end
scenarios.loot_bfix_bis_search_sheet_open_timers_next = function() GainsRunFrames("search", "next") end

-- All upgrades, a gains update that only reorders rows (Review 391 C2): the same headers and the same
-- count under each keep every place (the same entries), each place takes its new row in the new order,
-- and the drawn rows are filled again with the new rows (filledData, the item shown, the place). A
-- changed count under a header, or a changed width, places the list again (new entries).
scenarios.loot_bfix_upgrades_same_shape = function()
    local ns = bigCase()
    local UI = ns.LootUI
    local st = instrument(ns)
    local function Settled() return not ns.Data.Busy() and not UI.LaterBusy() end
    st.untilDone(Settled)
    UI.ShowPage("foryou", "All upgrades")
    st.untilDone(Settled)
    local v = UI.Views().upgrades
    local s = v.scroll
    local items = v.list.items
    -- The list's groups: header index -> its rows, in order.
    local groups, heads, cur = {}, {}, nil
    for _, it in ipairs(items) do
        local arg = it._arg
        if it.header or (arg and arg.header) then
            cur = {}
            groups[#groups + 1] = cur
            heads[#heads + 1] = it
        elseif it.up then
            check(cur ~= nil, "every row under a header")
            cur[#cur + 1] = it
        end
    end
    local big
    for _, g in ipairs(groups) do if #g >= 3 and (not big or #g > #big) then big = g end end
    check(big ~= nil, "a group of three rows or more to reorder")
    local function rows() local n = 0 for _, it in ipairs(items) do if it.up then n = n + 1 end end return n end
    check(#s.lazy == rows(), "one place a row")
    -- Each group's rows reversed: a new list of the same shape.
    local function Reordered(drop)
        local out = {}
        for k, g in ipairs(groups) do
            out[#out + 1] = heads[k]
            local last = #g
            if drop and g == big then last = last - 1 end
            for i = last, 1, -1 do out[#out + 1] = g[i] end
        end
        return out
    end
    local re = Reordered()
    -- Every row near the view drawn (a long fill goes on over the next frames).
    local function Drawn()
        for _ = 1, 50 do
            if not s.building then break end
            MOCK.Tick(0.05)
        end
        check(not s.building, "the rows near the view all drawn")
    end
    Drawn()
    local before, tops = {}, {}
    for j, e in ipairs(s.lazy) do before[j], tops[j] = e, e.top end
    local drawn0 = 0
    for _, e in ipairs(s.drawn) do if e.frame then drawn0 = drawn0 + 1 end end
    check(drawn0 > 0, "rows drawn before the update")
    v.list:SetItems(re)
    st.untilDone(Settled)
    Drawn()
    check(v.list.items == re, "the list holds the new rows")
    check(#s.lazy == #before, "the same count of places")
    local j = 0
    for _, it in ipairs(re) do
        if it.up then
            j = j + 1
            check(s.lazy[j] == before[j], "place " .. j .. " kept (not placed again)")
            check(s.lazy[j].top == tops[j], "place " .. j .. " at the same height")
            check(s.lazy[j].data == it, "place " .. j .. " takes the new list's row " .. j)
        end
    end
    local drawn = 0
    for _, e in ipairs(s.drawn) do
        local f = e.frame
        if f then
            drawn = drawn + 1
            check(f.filledData == e.data, "a drawn row's frame follows the new row")
            check(f.itemId == e.data.up.c.item, "a drawn row shows its new item")
            check(f.top == e.top and f:IsShown(), "a drawn row at its place, shown")
        end
    end
    check(drawn == drawn0, "the same rows drawn: " .. drawn .. " of " .. drawn0)
    -- A row fewer under one header: placed again.
    local fewer = Reordered(true)
    v.list:SetItems(fewer)
    st.untilDone(Settled)
    check(#s.lazy == #before - 1 and s.lazy[1] ~= before[1], "a changed count places the list again")
    -- The same shape at another width: placed again.
    local again = {}
    for _, e in ipairs(s.lazy) do again[#again + 1] = e end
    local same = {}
    for i, it in ipairs(fewer) do same[i] = it end
    s.w = s.w + 1
    v.list:SetItems(same)
    st.untilDone(Settled)
    check(s.lazy[1] ~= again[1] and #s.lazy == #again, "a changed width places the list again")
    -- And with nothing changed but the order, the fast path again (entries kept).
    local kept = {}
    for _, e in ipairs(s.lazy) do kept[#kept + 1] = e end
    local back = {}
    for i, it in ipairs(fewer) do back[i] = it end
    v.list:SetItems(back)
    check(s.lazy[1] == kept[1], "the same shape and width: places kept")
    st.restore()
end

-- The same rows with partly unknown gains in them: every item whose id is a multiple of 7 has an
-- effect the simulator does not count. The lines add the partly count to each list and place,
-- and each row's class (Loot.GainClass), so a change in how a gain is classified, grouped,
-- counted or scored moves the sum. FOR_YOU_PARTLY_SUM: measured on this code (0.35.0), on the
-- client-like mock (GetItemSpell, IsItemDataCachedByID) with the set rule above.
-- Loot release B merge (sim-core + sim-items + gains): same lines. Against gains-ui's rows, every
-- change is the item reader's (sim-items: Forever's client-table stats counted, its reasons): 104
-- partly unknown rows score as sim-items scores them (12757 2.6 -> 6.6, as on sim-items), 51 move
-- partly -> up (their stats now all read), and 80 move between partly / none / unknown by the same
-- reasons; no row's order moves for any other cause.
local FOR_YOU_PARTLY_LINES, FOR_YOU_PARTLY_SUM = 2498, 1720913365
scenarios.loot_bfix_for_you_partly_rows = function()
    local ns = gameWarrior()
    MOCK.Tick(6)
    local Sim = ns.Sim
    local effect0 = Sim.ItemEffect
    Sim.ItemEffect = function(id, row)
        if type(id) == "number" and id % 7 == 0 then return "uncounted" end
        return effect0(id, row)
    end
    saveRun(ns)
    local UI, L = ns.LootUI, ns.Loot
    local out = {}
    local function add(fmt, ...) out[#out + 1] = string.format(fmt, ...) end
    for _, src in ipairs({ "all", "dungeon", "world" }) do
        local rows = UI.Upgrades(60, src, "all")
        add("u %s n=%d up=%d partly=%d unknown=%d", src, rows.n, rows.up, rows.partly or 0, rows.unknownGain)
        for _, r in ipairs(rows) do
            add("r %s %s %d %s %s %s %s", src, tostring(r.item), r.group, r.ev and string.format("%.6f", r.ev) or "-",
                r.g and string.format("%.6f", r.g.pct) or "-", tostring(r.chance), L.GainClass(r.g))
        end
    end
    local best = UI.BestFor(60)
    for _, e in ipairs(best.list) do
        add("b %s %.6f %d %d %d %d", tostring(e.inst.id), e.score, e.ups, e.partly or 0, e.unknownChance, e.unknownGain)
    end
    add("best %s", tostring(best.best and best.best.inst.id))
    local partly = 0
    for _, line in ipairs(out) do if line:find(" partly$") then partly = partly + 1 end end
    check(partly > 20, "the fixture has partly unknown rows: " .. partly)
    check(#out == FOR_YOU_PARTLY_LINES and textSum(out) == FOR_YOU_PARTLY_SUM,
        string.format("same rows with partly unknown gains: %d lines, sum %d (was %d, %d)", #out, textSum(out), FOR_YOU_PARTLY_LINES, FOR_YOU_PARTLY_SUM))
    Sim.ItemEffect = effect0
end

-- Run my gains with Home open (the Loot page closed): the whole list is built no more often
-- than without Home (a status read never starts a build; Home says "upgrades …" meanwhile).
scenarios.loot_bfix_gains_run_upgrades_builds = function()
    local ns = bigCase()
    local UI = ns.LootUI
    local st = instrument(ns)
    local function Settled() return not ns.Data.Busy() and not UI.LaterBusy() end
    st.untilDone(Settled)
    local f = UI.Frame and UI.Frame()
    if f then f:Hide() end
    ns.Nav.ShowHome()
    st.untilDone(Settled)
    -- Builds finished (a fresh list) and builds started (a background job asked for), so a
    -- duplicate that is started and then dropped shows too.
    local builds, started = 0, 0
    local fresh0 = UI.CountsFresh
    UI.CountsFresh = function(...) builds = builds + 1 return fresh0(...) end
    local bg0 = ns.Data.Background
    ns.Data.Background = function(name, ...)
        if type(name) == "string" and name:find("^job:lootUpgrades:") then started = started + 1 end
        return bg0(name, ...)
    end
    ns.Loot.RunGains("mine")
    st.untilDone(function() return Settled() and not (ns.Sim.State and ns.Sim.State().running) end, 60000)
    UI.CountsFresh, ns.Data.Background = fresh0, bg0
    st.restore()
    debugprofilestop = nil
    print("trace: All upgrades builds during Run my gains: " .. builds .. " finished, " .. started .. " started")
    check(builds <= 1, "All upgrades built " .. builds .. " times during one Run my gains with Home open (at most 1)")
    check(started <= 1, "All upgrades builds started " .. started .. " times during one Run my gains with Home open (at most 1)")
end
