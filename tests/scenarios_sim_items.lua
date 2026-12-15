-- Items in the simulator: equip-effect stats ("+48 Attack Power", "+1% hit") for an item
-- the client has not loaded (its generated row's effect spells, read through the client
-- tables) and for one it has (the tooltip's "Equip:" lines where GetItemStats leaves them
-- out: C_TooltipInfo on Forever, a hidden scanning tooltip on Era); an Equip line no
-- pattern reads, an effect the data cannot count and a proc with no rate make the gain
-- partly unknown ("effect not counted"), never 0; every item proc the simulator runs
-- (values from the client tables, rates from the client or the item data), its internal
-- cooldown; and Best in Slot's checks on fights of their own (independent seeds,
-- a stricter bound among many moves, close calls marked).
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return type(a) == "number" and math.abs(a - b) <= (tol or 1e-9) end
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- Real items (generated rows in LootData.lua, effects in the client tables).
local MDR = 19384          -- Master Dragonslayer's Ring: "sta 14 e9333 e15464" (+48 attack power, +1 % hit)
local HOJ = 11815          -- Hand of Justice: e15600 (extra attack proc) e9331 (+20 attack power)
local AXE = 811            -- Axe of the Deep Woods: p18104 (Wrath, Nature damage), 0.8 procs per minute (item data)
-- Mock items the game "has loaded" (no generated row).
local RING_TIP, RING_BOTH, RING_ODD, RING_DE, RING_PROC, RING_PLAIN = 990701, 990702, 990703, 990704, 990705, 990706

-- Loaded = in MOCK.items and not marked uncached; anything else the client has not loaded.
local function cacheByMock()
    C_Item.IsItemDataCachedByID = function(id) local it = MOCK.items[id] return it ~= nil and not it.uncached end
end

local function bare(Sim)
    if Sim.ModelFor("TESTITEMS") then return Sim.ModelFor("TESTITEMS") end
    return Sim.RegisterModel({
        class = "TESTITEMS", version = 1, specs = { w = "White" },
        Spec = function() return "w" end,
        Variants = function() return { { "w", "white only" } } end,
        Start = function(f)
            local function Swing(ff, tm)
                Sim.WhiteSwing(ff, "mh")
                Sim.At(tm, ff.t + ff.setup.mh.speed / ff.hasteMul)
            end
            Sim.At(Sim.Timer(f, Swing), 0.0001)
        end,
        Act = function() end,
        weightStats = { "ap", "hit", "crit" },
    })
end

local function setup(Sim, fields)
    local s = {
        class = "TESTITEMS", level = 60, spec = "w", model = bare(Sim),
        classStats = { apPerStr = 2, apPerAgi = 0, agiPerCrit60 = 20 },
        stats = { ap = 1000, crit = 10, hit = 0, str = 200, apBase = 600 },
        mh = { min = 100, max = 200, speed = 2.5, kind = "1h", type = "axe", skillName = "Axes" },
        target = { level = 60, armor = 0 }, length = 180, items = {}, procs = {},
    }
    for k, v in pairs(fields or {}) do s[k] = v end
    return Sim.BuildSetup(s)
end

---------------------------------------------------------------------------
-- Equip-effect stats
---------------------------------------------------------------------------
-- An item the client has not loaded: the generated row's effect spells read as stats.
local function uncachedEquip(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        cacheByMock()
        local it = ns.Loot.Item(MDR)
        check(it and it.effects and #it.effects == 2, "the generated row keeps two effect spells")
        if iface == 16001 then
            -- Forever made these Equip spells item stats of its own (ItemSparse: attack power, hit
            -- rating), from a budget the tables do not state: not counted until loaded, never 0.
            local st = Sim.ItemStats(MDR)
            check(st and approx(st.sta, 14), "Forever: the row's Stamina")
            check(Sim.EffectNotCounted(MDR) == true and Sim.ItemFx(MDR).nc == "stats",
                "Forever: its converted stats are not counted: effect not counted")
            return
        end
        local st, src = Sim.ItemStats(MDR)
        check(st and src == "generated", "stats from the generated row: " .. tostring(src))
        check(approx(st.ap, 48) and approx(st.rap, 48), string.format("%d: +48 attack power, melee and ranged (%s / %s)",
            iface, tostring(st.ap), tostring(st.rap)))
        check(approx(st.hit, 1), "+1 % hit: " .. tostring(st.hit))
        check(st.shit == nil, "Era: melee hit only")
        check(approx(st.sta, 14), "its Stamina stays: " .. tostring(st.sta))
        check(Sim.EffectNotCounted(MDR) == false, "every effect counted: no mark")
        -- In a swap: the ring's attack power and hit reach the setup.
        MOCK.items[RING_PLAIN] = { equipLoc = "INVTYPE_FINGER", stats = {} }
        local s = setup(Sim, { items = { [11] = RING_PLAIN } })
        local w = Sim.WithItem(s, MDR, 11)
        check(w and approx(w.stats.ap - s.stats.ap, 48) and approx(w.stats.hit - s.stats.hit, 1),
            "the swap adds +48 AP and +1 % hit: " .. tostring(w and (w.stats.ap - s.stats.ap)))
    end
end
scenarios.sim_items_uncached_equip_era = function() uncachedEquip(11509)() end
scenarios.sim_items_uncached_equip_forever = function() uncachedEquip(16001)() end

-- The hidden scanning tooltip Era reads when the client has no C_TooltipInfo: its lines
-- from MOCK.tooltipLines (the name first), the way the game fills TextLeft<n>.
local function scanningTooltip()
    C_TooltipInfo = nil
    local cf = CreateFrame
    local calls = 0
    CreateFrame = function(kind, name, parent, template)
        if kind ~= "GameTooltip" then return cf(kind, name, parent, template) end
        local tip = { n = 0 }
        function tip:SetOwner() end
        function tip:ClearLines() self.n = 0 end
        function tip:Hide() end
        function tip:NumLines() return self.n end
        function tip:SetHyperlink(link)
            calls = calls + 1
            local id = tonumber(link:match("item:(%d+)"))
            local lines = { "Item " .. id }
            for _, t in ipairs(MOCK.tooltipLines[id] or {}) do lines[#lines + 1] = t end
            self.n = #lines
            for i, t in ipairs(lines) do
                _G[name .. "TextLeft" .. i] = { GetText = function() return t end }
                _G[name .. "TextRight" .. i] = { GetText = function() return nil end }
            end
        end
        return tip
    end
    return function() return calls end
end

-- A loaded item: GetItemStats leaves the Equip line out, the tooltip has it.
local function cachedTooltip(iface, scan)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        cacheByMock()
        local calls = scan and scanningTooltip()
        MOCK.items[RING_TIP] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 8 } }
        -- A line another addon adds to tooltips: ignored (only the game's Equip / Use / Chance on hit lines count).
        MOCK.tooltipLines[RING_TIP] = { "Equip: Improves your chance to hit by " .. (iface == 16001 and "1.0" or "1") .. "%.",
            "Vendor price: 1g 20s (some addon)" }
        local st, src = Sim.ItemStats(RING_TIP)
        check(st and src == "game", "the game's stats: " .. tostring(src))
        check(approx(st.hit, 1), string.format("%d%s: the tooltip's +1 %% hit counted (%s)", iface, scan and " scan" or "",
            tostring(st and st.hit)))
        check(approx(st.sta, 8), "the game's Stamina")
        check(Sim.EffectNotCounted(RING_TIP) == false, "a read Equip line: no mark")
        -- The game's number wins when it has one (never counted twice).
        -- Forever gives hit as a rating, 10 = 1 % (its client, measured); Era's key is not seen in use.
        MOCK.items[RING_BOTH] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_HIT_RATING_SHORT = iface == 16001 and 10 or 1 } }
        MOCK.tooltipLines[RING_BOTH] = { "Equip: Improves your chance to hit by 1%.", "Equip: +20 Attack Power." }
        st = Sim.ItemStats(RING_BOTH)
        -- Forever's rating stays raw (the simulator's rules convert it once); Era's key is the percent.
        local hit = iface == 16001 and st.hit == nil and st.hitRating and st.hitRating / 10 or st.hit
        check(approx(hit, 1), "hit from the game alone: " .. tostring(hit))
        check(approx(st.ap, 20) and approx(st.rap, 20), "the tooltip's attack power, melee and ranged: " .. tostring(st.ap))
        if calls then
            Sim.ItemStats(RING_TIP)
            local n = calls()
            Sim.ItemStats(RING_TIP)
            check(calls() == n, "the scanning tooltip reads an item once")
        end
    end
end
scenarios.sim_items_cached_tooltip_era = function() cachedTooltip(11509)() end
scenarios.sim_items_cached_tooltip_era_scan = function() cachedTooltip(11509, true)() end
scenarios.sim_items_cached_tooltip_forever = function() cachedTooltip(16001)() end

-- An Equip line no pattern reads (another effect, another language): the gain is partly
-- unknown ("effect not counted"), never a firm figure with that effect at 0.
local function unmatched(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        cacheByMock()
        MOCK.items[RING_ODD] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 8 } }
        MOCK.tooltipLines[RING_ODD] = { "Equip: Increases your chance to resist Silence and Interrupt effects by 10%." }
        MOCK.items[RING_DE] = { equipLoc = "INVTYPE_FINGER", stats = {} }
        MOCK.tooltipLines[RING_DE] = { "Equip: Erh\195\182ht Eure Trefferchance um 1%." }
        check(Sim.EffectNotCounted(RING_ODD) == true, "an unread Equip line: effect not counted")
        check(Sim.EffectNotCounted(RING_DE) == true, "another language: effect not counted, never 0")
        check(Sim.ItemEffects(RING_ODD) == "uncounted", "ItemEffects says uncounted")
        -- The tooltip hidden: unknown, not "no effect".
        MOCK.tooltipUnreadable[RING_ODD] = true
        check(Sim.ItemEffects(RING_ODD) ~= "none", "no tooltip: not 'no effect'")
        -- GetItemSpell missing on a loaded item with nothing else to go on (no tooltip): unknown, not "none".
        MOCK.items[RING_PLAIN] = { equipLoc = "INVTYPE_FINGER", stats = {} }
        local gis, cgis, cti = GetItemSpell, C_Item.GetItemSpell, C_TooltipInfo
        local scan = ns.Tooltip.ScanItemLines
        GetItemSpell, C_Item.GetItemSpell, C_TooltipInfo, ns.Tooltip.ScanItemLines = nil, nil, nil, nil
        check(Sim.ItemEffects(RING_PLAIN) == "unknown", "no GetItemSpell: unknown, not none: " .. tostring(Sim.ItemEffects(RING_PLAIN)))
        GetItemSpell, C_Item.GetItemSpell, C_TooltipInfo, ns.Tooltip.ScanItemLines = gis, cgis, cti, scan
        -- Every effect is looked at: a counted proc next to an uncounted effect is still marked.
        local c = Sim.ClientData()
        c.fx[990801], c.fx[990802] = "p", "x:aura 4"
        c.itemFx[RING_PROC] = "e990801 e990802"
        c.procs["i" .. RING_PROC] = { label = "Test", kind = "extra", chance = 2, eff = { { 19, 0, 1, 1 } } }
        Sim.ResetItemFx()
        check(Sim.EffectNotCounted(RING_PROC) == true, "the second effect is not counted: marked")
        -- The Loot page's gain says it.
        ns.Data.Changed("lootSim")
    end
end
scenarios.sim_items_unmatched_era = function() unmatched(11509)() end
scenarios.sim_items_unmatched_forever = function() unmatched(16001)() end

---------------------------------------------------------------------------
-- Item procs
---------------------------------------------------------------------------
local function landedMH(res)
    local w = res.outcomes.white
    return w.n * (1 - (w.miss or 0) - (w.dodge or 0) - (w.parry or 0))
end

-- Each modelled proc's value, from the client tables (and the rate's source).
local function procValues(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        local c = Sim.ClientData()
        -- Fiery Weapon: the enchant's own spell (SpellItemEnchantment 803 -> 13897), 40 Fire.
        local fw = c.procs.e803
        check(fw and fw.spell == 13897 and fw.eff[1][1] == 2 and approx(fw.eff[1][3], 40) and approx(fw.eff[1][4], 40)
            and fw.ppm == 6 and fw.sch == 3, string.format("%d: Fiery Weapon 40 Fire at 6 PPM (%s-%s, spell %s)", iface,
            tostring(fw and fw.eff[1][3]), tostring(fw and fw.eff[1][4]), tostring(fw and fw.spell)))
        -- Hand of Justice: the client's rate and 2 s internal cooldown (Forever: 1 % against all but Dwarves).
        local hoj = c.procs["i" .. HOJ]
        check(hoj and hoj.kind == "extra" and hoj.icd == 2 and hoj.chance == (iface == 16001 and 1 or 2),
            string.format("%d: Hand of Justice %s %% with a %s s cooldown", iface, tostring(hoj and hoj.chance),
                tostring(hoj and hoj.icd)))
        -- Axe of the Deep Woods: Wrath (Nature) at 0.8 procs per minute (item data), damage from the client.
        local ax = c.procs["i" .. AXE]
        check(ax and ax.kind == "damage" and ax.ppm == 0.8 and ax.sch == 4 and ax.eff[1][1] == 2
            and approx(ax.eff[1][3], iface == 16001 and 126 or 90) and approx(ax.eff[1][4], 126),
            "Axe of the Deep Woods: Wrath at 0.8 PPM: " .. tostring(ax and ax.eff[1][3]) .. "-" .. tostring(ax and ax.eff[1][4]))
        -- Every item proc the engine runs: a kind it runs, a rate, the effect it needs.
        local n = 0
        for key, p in pairs(c.procs) do
            if key:sub(1, 1) == "i" then
                n = n + 1
                local rate = (p.ppm and p.ppm > 0) or (p.chance and p.chance > 0 and p.chance < 100)
                local found = false
                for _, e in ipairs(p.eff or {}) do
                    if (p.kind == "extra" and e[1] == 19) or (p.kind == "damage" and (e[1] == 2 or e[1] == 9) and e[3] > 0)
                        or (p.kind == "stat" and e[1] == 6) then found = true end
                end
                check(rate and found and (p.kind ~= "damage" or (p.sch or 0) >= 2),
                    string.format("%d: %s (%s) runs as %s", iface, key, tostring(p.label), tostring(p.kind)))
            end
        end
        check(n >= 20, iface .. ": item procs modelled: " .. n)
    end
end
scenarios.sim_items_proc_values_era = function() procValues(11509)() end
scenarios.sim_items_proc_values_forever = function() procValues(16001)() end

-- A generated item proc in a fight: Axe of the Deep Woods' Wrath at 0.8 x speed / 60 per
-- landed main-hand swing; the swap brings it, the next swap takes it away.
scenarios.sim_items_proc_rate = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[990799] = { classID = 2, subclassID = 0, equipLoc = "INVTYPE_WEAPON", stats = {} }
    -- The axe: not loaded (its generated row), its instant data (a one-hand axe) as the game gives it.
    MOCK.items[AXE] = { uncached = true, classID = 2, subclassID = 0, equipLoc = "INVTYPE_WEAPON", stats = {} }
    C_TooltipInfo = { GetItemByID = function(id)
        if id == 990799 then return { lines = { { leftText = "100 - 200 Damage", rightText = "Speed 2.50" } } } end
        return { lines = {} }
    end }
    local s = setup(Sim, { items = { [16] = 990799 } })
    local w = Sim.WithItem(s, AXE, 16)
    check(w, "the axe goes in the main hand")
    local has = false
    for _, p in ipairs(w and w.procs or {}) do if p.key == "i" .. AXE and p.hand == "mh" then has = true end end
    check(has, "the swap brings its proc")
    local res = Sim.Execute(w, { fights = 200, minFights = 200, seed = 3 })
    local procs = res.outcomes.proc and res.outcomes.proc.n or 0
    local landed = landedMH(res)
    local p = 0.8 * w.mh.speed / 60
    local sigma = math.sqrt(landed * p * (1 - p))
    check(math.abs(procs - landed * p) < 4 * sigma,
        string.format("procs %d, %.4f of %.0f landed swings = %.0f (sigma %.1f)", procs, p, landed, landed * p, sigma))
    local back = Sim.WithItem(w, 990799, 16)
    local still = false
    for _, q in ipairs(back and back.procs or {}) do if q.key == "i" .. AXE then still = true end end
    check(back and not still, "swapped out: the proc leaves")
end

-- A proc's internal cooldown holds: a 100 % proc with a 2 s cooldown on a 1.0 speed
-- weapon fires about once every 2 s.
scenarios.sim_items_proc_icd = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    c.procs.i990798 = { label = "Every Hit", kind = "damage", chance = 100, icd = 2, sch = 3,
        eff = { { 2, 0, 10, 10, 0, 0, 0, 0, 0, 0 } } }
    local s = setup(Sim, { mh = { min = 100, max = 200, speed = 1.0, kind = "1h", type = "axe", skillName = "Axes" },
        procs = { { key = "i990798", hand = "mh" } }, length = 60 })
    local res = Sim.Execute(s, { fights = 20, minFights = 20, seed = 5 })
    local per = (res.outcomes.proc and res.outcomes.proc.n or 0) / 20
    check(per <= 31 and per >= 20, string.format("about one proc per 2 s in 60 s: %.1f a fight", per))
end

-- An item with a proc the data has no rate for, and an item whose effect the data does
-- not count: "effect not counted" while the client has not loaded them (never a firm figure).
local function unmodelled(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        cacheByMock()
        local c = Sim.ClientData()
        local ids = {}
        -- A real item of each kind, found in the data (the generated rows and the client tables).
        for id = 1, 25000 do
            if ids.noRate and ids.notCounted then break end
            local fx = Sim.ItemFx(id)
            if fx and fx.nc == "rate" and not ids.noRate then ids.noRate = id end
            if fx and fx.nc and fx.nc ~= "rate" and fx.nc ~= "use" and not ids.notCounted then ids.notCounted = id end
        end
        check(ids.noRate and ids.notCounted, "found a proc without a rate and an uncounted effect")
        for k, id in pairs(ids) do
            check(Sim.EffectNotCounted(id) == true, string.format("%d: %s item %d: effect not counted", iface, k, id))
            check(k ~= "noRate" or c.procs["i" .. id] == nil, "no proc entry for an item without a rate")
        end
        -- A loaded item whose "Chance on hit:" the simulator has no proc for.
        MOCK.items[RING_PROC] = { equipLoc = "INVTYPE_WEAPON", classID = 2, subclassID = 0, stats = {} }
        MOCK.tooltipLines[RING_PROC] = { "Chance on hit: Blasts the enemy for 100 Fire damage." }
        check(Sim.EffectNotCounted(RING_PROC) == true, "a loaded item's unmodelled proc: effect not counted")
        -- The proc it does model: no mark.
        MOCK.items[HOJ] = { equipLoc = "INVTYPE_TRINKET", stats = {} }
        -- Forever's Hand of Justice is +12 attack power (its client, measured), Era's +20.
        local hojAP = iface == 16001 and 12 or 20
        MOCK.tooltipLines[HOJ] = { (iface == 16001 and "Equip: 1% chance on Melee hit to gain 1 extra attack."
            or "Equip: 2% chance on melee hit to gain 1 extra attack."), "Equip: +" .. hojAP .. " Attack Power." }
        check(Sim.EffectNotCounted(HOJ) == false, "Hand of Justice loaded: counted")
        local st = Sim.ItemStats(HOJ)
        check(st and st.proc and approx(st.ap, hojAP), "its attack power from the tooltip, and its proc marked for the weights")
    end
end
scenarios.sim_items_unmodelled_era = function() unmodelled(11509)() end
scenarios.sim_items_unmodelled_forever = function() unmodelled(16001)() end

---------------------------------------------------------------------------
-- Best in Slot: checks on fights of their own
---------------------------------------------------------------------------
local function bisModel(Sim)
    if Sim.ModelFor("BISITEMS") then return Sim.ModelFor("BISITEMS") end
    return Sim.RegisterModel({
        class = "BISITEMS", version = 1, specs = { w = "White" },
        Spec = function() return "w" end,
        Variants = function() return { { "w", "white only" } } end,
        Start = function(f)
            local function Swing(ff, tm)
                Sim.WhiteSwing(ff, "mh")
                Sim.At(tm, ff.t + ff.setup.mh.speed / ff.hasteMul)
            end
            Sim.At(Sim.Timer(f, Swing), 0.0001)
        end,
        Act = function() end,
        weightStats = { "ap", "hit" },
    })
end

scenarios.sim_items_bis_seeds = function()
    local ns = boot(11509)
    local Sim, B = ns.Sim, ns.LootBis
    C_TooltipInfo = { GetItemByID = function(id)
        if id == 991900 then return { lines = { { leftText = "100 - 150 Damage", rightText = "Speed 3.00" } } } end
        return { lines = {} }
    end }
    MOCK.items[991900] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    -- Two hit items each beat what you wear, together they pass the hit cap: the set takes both,
    -- the improvement round finds the attack power item better in one slot (a move to check).
    MOCK.items[991911] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_HIT_RATING_SHORT = 5 } }
    MOCK.items[991912] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 60 } }
    MOCK.items[991921] = { equipLoc = "INVTYPE_HAND", stats = { ITEM_MOD_HIT_RATING_SHORT = 5 } }
    MOCK.items[991922] = { equipLoc = "INVTYPE_HAND", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 60 } }
    local base = Sim.BuildSetup({
        class = "BISITEMS", level = 60, spec = "w", model = bisModel(Sim),
        classStats = { apPerStr = 2, apPerAgi = 0 }, stats = { ap = 1000, crit = 5, hit = 0, str = 100, agi = 0 },
        mh = { min = 100, max = 150, speed = 3.0, kind = "2h", type = "sword" },
        target = { level = 60, armor = 0 }, length = 60, items = { [16] = 991900 },
    })
    -- Every run the search makes: its seed and phase.
    local runs = {}
    local run0 = Sim.Run
    Sim.Run = function(s, opts, cb)
        local phase = B.State().phase
        runs[#runs + 1] = { seed = opts.seed, items = opts.items and #opts.items or 0, phase = phase }
        return run0(s, opts, cb)
    end
    local done, why
    local ok, err = B.Search({ setup = base, cands = { [1] = { 991911, 991912 }, [10] = { 991921, 991922 } },
        tune = { short = 40, full = 300, error = 0.05, seed = 7 },
        save = false, onDone = function(_, w) done, why = true, w or "done" end })
    check(ok, "search started: " .. tostring(err))
    for _ = 1, 20000 do
        if done then break end
        MOCK.Tick(0.02)
    end
    Sim.Run = run0
    check(done and why == "done", "the search finished: " .. tostring(why))
    local seen, checks, final = {}, 0, nil
    for _, r in ipairs(runs) do
        if r.phase == "final" then final = r.seed end
        if r.phase == "reopt" and r.seed ~= 7 then
            checks = checks + 1
            check(not seen[r.seed], "each check on its own seed block: " .. tostring(r.seed))
            seen[r.seed] = true
        end
    end
    check(checks >= 1, "a winning move is checked on other fights than the ones that picked it")
    check(final and final ~= 7 and not seen[final], "the final set on fights of its own: " .. tostring(final))
    -- The bound: among many moves a win needs 3 errors; among a few, 2.
    local res = { gains = { { combo = { { 1, 1 } }, pct = 0.5, err = 0.2 }, { combo = { { 2, 1 } }, pct = 0.9, err = 0.2 } } }
    check(B.Wins and #B.Wins(res, B.WIN_ERRORS) == 1 and #B.Wins(res, B.VERIFY_ERRORS) == 2, "a stricter bound among many moves")
end

-- Close calls and uncounted effects survive the saved result.
scenarios.sim_items_bis_marks = function()
    local ns = boot(11509)
    local B = ns.LootBis
    local res = { band = "L60", at = 1, model = 1, preset = "none", dps = 100, total = 1, err = 0.1, filter = "",
        slots = { [1] = { item = 991911, pct = 0.4, err = 0.15, close = true, runnerUp = 991912 },
            [10] = { item = 991920, pct = 1, err = 0.1, effect = true } } }
    check(B.SaveResult(res), "saved")
    local back = B.Result("L60")
    check(back and back.slots[1].close and not back.slots[1].effect and back.slots[1].runnerUp == 991912,
        "the close call and its runner-up read back")
    check(back and back.slots[10].effect and not back.slots[10].close, "the uncounted effect read back")
end

-- The Sheet's slot marks (signed off): "effect not counted" in the unknown tone, before
-- "close call" in the muted t4 tone (never the bad tone); the hover gives the reason line,
-- the close call's text and its runner-up; on a line with no room for both, the close call
-- moves to the hover. Measured at both window sizes; the smallest (860 x 520) narrowest.
scenarios.loot_bis_slot_marks = function()
    local ns = boot(11509)
    local B, UI = ns.LootBis, ns.LootUI
    local HERE = ((debug.getinfo(1, "S").source or ""):gsub(string.char(92), "/"):match("^@(.*)/[^/]+$")) or (ADDON_DIR .. "/tests")
    local Layout = dofile(HERE .. "/layout.lua")
    Layout.Enable()
    MOCK.units.player.level = 60
    MOCK.class = "WARRIOR"
    cacheByMock()
    -- Head: both marks (its effect cannot be read); hands: a close call; trinket: a use effect.
    local HEAD, RUNNER, HANDS, HANDS_WAS, TRINKET = 991941, 991942, 991943, 991944, 991945
    MOCK.items[HEAD] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.items[RUNNER] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 19 } }
    MOCK.items[HANDS] = { equipLoc = "INVTYPE_HAND", stats = { ITEM_MOD_STRENGTH_SHORT = 12 } }
    MOCK.items[HANDS_WAS] = { equipLoc = "INVTYPE_HAND", stats = { ITEM_MOD_STRENGTH_SHORT = 11 } }
    MOCK.items[TRINKET] = { equipLoc = "INVTYPE_TRINKET", stats = {} }
    MOCK.tooltipUnreadable[HEAD] = true
    MOCK.tooltipLines[TRINKET] = { "Use: Increases attack power by 200 for 20 sec." }
    local res = { band = B.Band(60), at = time(), model = 1, preset = "none", dps = 100, total = 1, err = 0.1, filter = "",
        slots = { [1] = { item = HEAD, pct = 0.4, err = 0.15, close = true, effect = true, runnerUp = RUNNER },
            [10] = { item = HANDS, pct = 0.3, err = 0.12, close = true, runnerUp = HANDS_WAS },
            [13] = { item = TRINKET, pct = 0.2, err = 0.1, effect = true } } }
    check(B.SaveResult(res), "saved")
    local back = B.Result()
    check(back and back.slots[1].runnerUp == RUNNER and back.slots[10].runnerUp == HANDS_WAS and back.slots[13].runnerUp == nil,
        "the runner-up read back")
    local EFFECT = ns.UnknownText("effect not counted")
    local CLOSE = (ns.Style.HEX.t4 or "") .. "close call|r"
    local narrow
    for _, size in ipairs({ { 940, 620 }, { 860, 520 } }) do
        UI.ShowPage("bis", "Sheet")
        local f = UI.Frame()
        f:ClearAllPoints()
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
        f:SetSize(size[1], size[2])
        Layout.Root(f, size[1], size[2])
        for _ = 1, 3 do Layout.Settle() UI.Refresh() MOCK.Tick(0.05) end
        local v = B.View()
        local function tipHas(c, text)
            for _, l in ipairs(c.tipLines or {}) do if l:find(text, 1, true) then return true end end
        end
        local label = size[1] .. "x" .. size[2]
        -- The tones: never the bad tone on a close call.
        local hands = v.cells[10]
        local g = hands.gain:GetText() or ""
        check(g:find(CLOSE, 1, true) and not g:find(ns.Style.HEX.bad or "\0", 1, true), label .. ": close call in t4: " .. g)
        check(tipHas(hands, B.CLOSE_HOVER), label .. ": the close call's hover text")
        check(tipHas(hands, "Runner-up: ") and tipHas(hands, B.ItemText(HANDS_WAS)), label .. ": the runner-up line")
        -- The use effect: the unknown tone, its reason in the hover.
        local tr = v.cells[13]
        check((tr.gain:GetText() or ""):find(EFFECT, 1, true), label .. ": effect not counted, unknown tone")
        check(tipHas(tr, "its use effect is not counted"), label .. ": the use effect's reason line")
        -- Both: "effect not counted" first; the close call on the line after it, or in the hover.
        local head = v.cells[1]
        local hg = head.gain:GetText() or ""
        local a, b = hg:find(EFFECT, 1, true), hg:find(CLOSE, 1, true)
        check(a, label .. ": the head keeps effect not counted")
        check(not b or a < b, label .. ": effect not counted first")
        check(tipHas(head, "its effect can't be read"), label .. ": the unread effect's reason line")
        check(tipHas(head, B.CLOSE_HOVER) and tipHas(head, B.ItemText(RUNNER)), label .. ": the head's close call hover and runner-up")
        local bare = false
        for _, l in ipairs(head.tipLines or {}) do if l == CLOSE then bare = true end end
        check(not bare, label .. ": never a bare close call in the hover")
        check(tipHas(head, ns.UnknownText("its effect can't be read")), label .. ": the reason alone, in the unknown tone")
        -- What the line shows fits its cell (no cut, no wrap).
        for _, slot in ipairs({ 1, 10, 13 }) do
            local c = v.cells[slot]
            local w, sw = c.gain:GetWidth(), c.gain:GetStringWidth()
            if sw > w + 0.5 then narrow = narrow or { size = label, slot = slot, w = w, sw = sw } end
        end
    end
    check(not narrow, "every mark fits its line: " .. (narrow and string.format("%s slot %d %.0f > %.0f", narrow.size,
        narrow.slot, narrow.sw, narrow.w) or "ok"))
end

---------------------------------------------------------------------------
-- Second round: feral attack power, items the client tables cannot vouch for, incomplete
-- reads, rate sources, and the checks the first tests let through
---------------------------------------------------------------------------
local EOD = 22988          -- The End of Dreams: +305 Attack Power in Cat, Bear, and Dire Bear forms only

-- Feral attack power counts for a druid only; 0 by rule for anyone else (not unknown).
local function feralAP(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        cacheByMock()
        MOCK.class = "WARRIOR"
        local st = Sim.ItemStats(EOD)
        check(st and (st.ap or 0) == 0 and (st.rap or 0) == 0, iface .. ": a warrior gets no feral attack power: " .. tostring(st and st.ap))
        local fx = Sim.ItemFx(EOD)
        check(fx and fx.feral and fx.feral.ap == 305, "the data holds it as feral: " .. tostring(fx and fx.feral and fx.feral.ap))
        MOCK.class = "DRUID"
        GetShapeshiftFormID = function() return nil end
        Sim.ResetItemFx()
        st = Sim.ItemStats(EOD)
        check(st and (st.ap or 0) == 0, iface .. ": a druid out of Cat or Bear form: none")
        GetShapeshiftFormID = function() return 1 end
        Sim.ResetItemFx()
        st = Sim.ItemStats(EOD)
        check(st and st.ap == 305, iface .. ": a druid in Cat form gets +305: " .. tostring(st and st.ap))
        GetShapeshiftFormID = nil
        -- Loaded, its tooltip's feral line: the same rule, and no "effect not counted" for that line.
        MOCK.class = "WARRIOR"
        MOCK.items[EOD] = { equipLoc = "INVTYPE_WEAPONMAINHAND", classID = 2, subclassID = 4, stats = {} }
        MOCK.tooltipLines[EOD] = { "Equip: +305 Attack Power in Cat, Bear, and Dire Bear forms only." }
        Sim.ResetItemFx()
        st = Sim.ItemStats(EOD)
        check(st and (st.ap or 0) == 0, "loaded, a warrior: no feral attack power")
        MOCK.items[990906] = { equipLoc = "INVTYPE_WEAPONMAINHAND", classID = 2, subclassID = 4, stats = {} }
        MOCK.tooltipLines[990906] = { "Equip: +305 Attack Power in Cat, Bear, and Dire Bear forms only." }
        check(Sim.ItemEffects(990906) == "none", "the feral line is read (known 0), not an uncounted effect")
    end
end
scenarios.sim_items_feral_era = function() feralAP(11509)() end
scenarios.sim_items_feral_forever = function() feralAP(16001)() end

-- An unloaded Forever item the client's ItemSparse does not hold: its Equip effects are not
-- counted (marked), never 0. Hand of Justice: its proc counted, its attack power unknown.
scenarios.sim_items_forever_no_sparse = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    local fx = Sim.ItemFx(HOJ)
    check(fx and fx.nc == "stats", "Forever Hand of Justice: effects not counted: " .. tostring(fx and fx.nc))
    check(Sim.EffectNotCounted(HOJ) == true, "the gain is marked")
end

-- A loaded item read with no Equip line while its row holds Equip stats: the row's stats are
-- counted and the gain marked; the gain's sign is the unloaded item's.
scenarios.sim_items_loaded_empty_read = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[RING_PLAIN] = { equipLoc = "INVTYPE_FINGER", stats = {} }
    local s = setup(Sim, { items = { [11] = RING_PLAIN } })
    local unloaded = Sim.WithItem(s, MDR, 11)
    MOCK.items[MDR] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 14 } }   -- the tooltip: its name only
    Sim.ResetItemFx()
    local st = Sim.ItemStats(MDR)
    check(st and approx(st.ap, 48) and approx(st.hit, 1), "loaded, no Equip line: the row's stats stay: " .. tostring(st and st.ap))
    check(Sim.EffectNotCounted(MDR) == true, "and the gain is marked")
    local loaded = Sim.WithItem(s, MDR, 11)
    local a = Sim.Execute(s, { fights = 40, minFights = 40, seed = 3 })
    local b = Sim.Execute(unloaded, { fights = 40, minFights = 40, seed = 3 })
    local c = Sim.Execute(loaded, { fights = 40, minFights = 40, seed = 3 })
    check((b.dps - a.dps) > 0 and (c.dps - a.dps) > 0, string.format("same sign loaded and not: %+.2f / %+.2f", b.dps - a.dps, c.dps - a.dps))
end

-- A partial read, then the item's data arriving: the full read counts.
scenarios.sim_items_read_again = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    local ID = 990901
    MOCK.items[ID] = { equipLoc = "INVTYPE_FINGER", stats = {} }
    MOCK.tooltipLines[ID] = {}
    check(Sim.ItemEffects(ID) == "none", "nothing read yet: none")
    MOCK.tooltipLines[ID] = { "Equip: Increases your attack speed by 5%." }
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", ID, true)
    check(Sim.ItemEffects(ID) == "uncounted", "the item's data arrived: the effect is seen")
    MOCK.tooltipLines[ID] = { "Equip: +20 Attack Power." }
    local ID2 = 990902
    MOCK.items[ID2] = { equipLoc = "INVTYPE_FINGER", stats = {} }
    MOCK.tooltipLines[ID2] = { "Equip: +20 Attack Power." }
    check(Sim.ItemEffects(ID2) == "none", "a partial read")
    MOCK.tooltipLines[ID2] = { "Equip: +20 Attack Power.", "Equip: Increases your attack speed by 5%." }
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", ID2, true)
    check(Sim.ItemEffects(ID2) == "uncounted", "the item's data arrived: read again, the effect is seen")
end

-- The unreadable and the secret tooltip: unknown, not "no effect"; no tooltip at all: the
-- client tables; a percent chance is a chance per hit, not procs per minute; the engine version.
scenarios.sim_items_unknown_reads = function()
    local ns = boot(16001, { secrets = true })
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[990903] = { equipLoc = "INVTYPE_FINGER", stats = {} }
    MOCK.tooltipUnreadable[990903] = true
    check(Sim.ItemEffects(990903) == "unknown", "unreadable tooltip: unknown: " .. tostring(Sim.ItemEffects(990903)))
    MOCK.items[990904] = { equipLoc = "INVTYPE_FINGER", stats = {} }
    MOCK.tooltipLines[990904] = { MOCK.Secret("Equip: +20 Attack Power.") }
    check(Sim.ItemEffects(990904) == "unknown", "secret tooltip line: unknown")
    check(Sim.EffectNotCounted(990904) == "unknown", "and the gain is marked")
    check(Sim.ENGINE >= 5, "the engine version moved on (old results read as old model)")
end

scenarios.sim_items_no_tooltip_fallback = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[MDR] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 14 } }
    C_TooltipInfo, ns.Tooltip.ScanItemLines = nil, nil
    local st = Sim.ItemStats(MDR)
    check(st and approx(st.ap, 48) and approx(st.hit, 1), "no tooltip to read: the client tables' Equip stats")
end

scenarios.sim_items_chance_proc = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    c.procs.i990797 = { label = "Ten", kind = "damage", chance = 10, sch = 3, eff = { { 2, 0, 10, 10, 0, 0, 0, 0, 0, 0 } } }
    local s = setup(Sim, { procs = { { key = "i990797", hand = "mh" } } })
    local res = Sim.Execute(s, { fights = 200, minFights = 200, seed = 9 })
    local procs = res.outcomes.proc and res.outcomes.proc.n or 0
    local landed = landedMH(res)
    local sigma = math.sqrt(landed * 0.1 * 0.9)
    check(math.abs(procs - landed * 0.1) < 4 * sigma, string.format("10 %% a landed swing: %d of %.0f", procs, landed))
end

-- The weights' estimate leaves an item proc out: the gain needs a simulation (never a firm ≈).
scenarios.sim_items_proc_needs_sim = function()
    local ns = boot(16001, { playerLevel = 60 })
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[990604] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(990604, "Big Sword")
    MOCK.items[HOJ] = { equipLoc = "INVTYPE_TRINKET", stats = {} }
    MOCK.tooltipLines[HOJ] = { "Equip: 1% chance on Melee hit to gain 1 extra attack.", "Equip: +12 Attack Power." }
    local Sim = ns.Sim
    Sim.Invalidate()
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { ap = { w = 0.5, err = 0.01 }, str = { w = 1, err = 0.01 } } })
    ns.Data.Changed("lootSim")
    local g, why = ns.Loot.Gain(HOJ)
    check(g == ns.UNKNOWN and why == "needsSim", "Hand of Justice: needs its own simulation: " .. tostring(why))
end

-- Forever: a proc rate the client does not hold is counted and the gain says so; every item proc
-- names its rate's source.
scenarios.sim_items_rate_source = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    for key, p in pairs(c.procs) do
        if key:sub(1, 1) == "i" then
            check(p.src == "client" or p.src == "cmangos" or p.src == "wiki" or p.src == "hand", key .. " names its rate's source: " .. tostring(p.src))
        end
    end
    cacheByMock()
    MOCK.items[990799] = { classID = 2, subclassID = 0, equipLoc = "INVTYPE_WEAPON", stats = {} }
    MOCK.items[AXE] = { uncached = true, classID = 2, subclassID = 0, equipLoc = "INVTYPE_WEAPON", stats = {} }
    C_TooltipInfo = { GetItemByID = function(id)
        if id == 990799 then return { lines = { { leftText = "100 - 200 Damage", rightText = "Speed 2.50" } } } end
        return { lines = { { leftText = "Item " .. id } } }
    end }
    local ax = c.procs["i" .. AXE]
    check(ax and ax.src ~= "client", "Axe of the Deep Woods: a Classic rate on Forever: " .. tostring(ax and ax.src))
    local s = setup(Sim, { items = { [16] = 990799 } })
    local w = Sim.WithItem(s, AXE, 16)
    check(w and tostring(w.gainFlags or ""):find("prate", 1, true), "the swap's gain says its rate is not the game's own")
end

---------------------------------------------------------------------------
-- Best in Slot: the set phase's check, the bars, the worn item's effect, the card, the wishlist
---------------------------------------------------------------------------
scenarios.sim_items_bis_bars = function()
    local ns = boot(11509)
    local B = ns.LootBis
    check(B.RoundBar(4) == 3 and B.RoundBar(3) == 2 and B.RoundBar(1) == 2, "round bar: 3 among many moves, 2 among a few")
    check(B.CheckVerdict(1.9, 1) == "reject" and B.CheckVerdict(2.5, 1) == "close" and B.CheckVerdict(3.2, 1) == "take",
        "check: below 2 errors back, 2-3 a close call, past 3 kept")
    check(B.CheckVerdict(0.5, 0) == "take" and B.CheckVerdict(0, 0) == "reject" and B.CheckVerdict(-1, 0.1) == "reject",
        "check: no gain is never kept")
end

-- A real search where the set check's figures are planted: a pick 2.5 errors up stays as a close
-- call (its runner-up what you wear), one 1.5 errors up goes back to what you wear.
local function bisFixture(ns, tooltip)
    local Sim = ns.Sim
    C_TooltipInfo = { GetItemByID = function(id)
        local lines = { { leftText = "Item " .. id } }
        if id == 991900 then lines[2] = { leftText = "100 - 150 Damage", rightText = "Speed 3.00" } end
        for _, t in ipairs(MOCK.tooltipLines[id] or {}) do lines[#lines + 1] = { leftText = t } end
        return { lines = lines }
    end }
    MOCK.items[991900] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    return Sim.BuildSetup({
        class = "BISITEMS", level = 60, spec = "w", model = bisModel(Sim),
        classStats = { apPerStr = 2, apPerAgi = 0 }, stats = { ap = 1000, crit = 5, hit = 0, str = 100, agi = 0 },
        mh = { min = 100, max = 150, speed = 3.0, kind = "2h", type = "sword" },
        target = { level = 60, armor = 0 }, length = 60, items = tooltip,
    })
end
local function runSearch(ns, base, cands, tune, plant, each)
    local Sim, B = ns.Sim, ns.LootBis
    local run0 = Sim.Run
    local runs = {}
    Sim.Run = function(s, opts, cb)
        local phase = B.State().phase
        runs[#runs + 1] = { phase = phase, seed = opts.seed, items = opts.items and #opts.items or 0, blocks = opts.blocks }
        if plant then
            return run0(s, opts, function(res, why)
                if res then plant(phase, opts, res) end
                return cb(res, why)
            end)
        end
        return run0(s, opts, cb)
    end
    local done, why, result
    local ok, err = B.Search({ setup = base, cands = cands, tune = tune, save = false,
        onDone = function(r, w) done, why, result = true, w or "done", r end })
    check(ok, "search started: " .. tostring(err))
    for _ = 1, 40000 do
        if done then break end
        MOCK.Tick(0.02)
        if each and not done then each() end
    end
    Sim.Run = run0
    check(done and why == "done", "the search finished: " .. tostring(why))
    return result, runs
end

local function plantedCheck(pct, err)
    return function()
        local ns = boot(11509)
        MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
        MOCK.items[991932] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 120 } }
        local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
        local res, runs = runSearch(ns, base, { [1] = { 991932 } }, { short = 20, full = 60, seed = 3 }, function(phase, opts, r)
            -- The set check, and any later check of the same move: the planted figure.
            if phase == "full" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 2, 1 end end
            if (phase == "set" and opts.blocks) or (phase == "reopt" and opts.seed ~= 3) then
                for _, g in ipairs(r.gains or {}) do g.pct, g.err = pct, err end
            end
        end)
        local checked = false
        for _, r in ipairs(runs) do if r.phase == "set" and r.blocks == 1 and r.seed ~= 3 then checked = true end end   -- one pick: one block
        check(checked, "the set's picks are checked on a seed block of their own")
        local e = res and res.slots[1]
        local verdict = ns.LootBis.CheckVerdict(pct, err)
        if verdict == "reject" then
            check(e and e.item == 991931, string.format("%.1f / %.1f: back to what you wear (%s)", pct, err, tostring(e and e.item)))
        elseif verdict == "close" then
            check(e and e.item == 991932 and e.close and e.runnerUp == 991931 and approx(e.pct, pct),
                string.format("%.1f / %.1f: kept, a close call, runner-up what you wear", pct, err))
        else
            check(e and e.item == 991932 and not e.close and approx(e.pct, pct), "past 3 errors: kept, firm, the check's figure")
        end
    end
end
scenarios.sim_items_bis_check_close = function() plantedCheck(2.5, 1)() end
scenarios.sim_items_bis_check_reject = function() plantedCheck(1.5, 1)() end
scenarios.sim_items_bis_check_take = function() plantedCheck(4, 1)() end

-- An improvement round of many moves: a planted winner 2.5 errors up is no winner (3 errors).
scenarios.sim_items_bis_round_bar = function()
    local ns = boot(11509)
    for i = 1, 3 do
        MOCK.items[991940 + i] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 10 * i } }
        MOCK.items[991950 + i] = { equipLoc = "INVTYPE_HAND", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 10 * i } }
        MOCK.items[991960 + i] = { equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 10 * i } }
    end
    local base = bisFixture(ns, { [16] = 991900 })
    local tried
    local _, runs = runSearch(ns, base, { [1] = { 991941, 991942, 991943 }, [10] = { 991951, 991952, 991953 },
        [8] = { 991961, 991962, 991963 } }, { short = 20, full = 60, seed = 5, leaders = 3 }, function(phase, opts, r)
        if phase == "reopt" and opts.seed == 5 and #(opts.items or {}) > 3 then
            tried = #opts.items
            for i, g in ipairs(r.gains or {}) do g.pct, g.err = (i == 1) and 2.5 or -0.5, 1 end
        end
    end)
    check(tried and tried > 3, "a round of many moves: " .. tostring(tried))
    local verified = false
    for _, r in ipairs(runs) do if r.phase == "reopt" and r.seed ~= 5 then verified = true end end
    check(not verified, "2.5 errors among many moves: no winner, nothing checked")
end

-- A truly 0.014 % worse candidate (+16 attack power against a worn +1 % crit) is not picked as an
-- upgrade, or is marked close.
scenarios.sim_items_bis_worse_not_picked = function()
    local ns = boot(11509)
    MOCK.items[991971] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_CRIT_RATING_SHORT = 1 } }
    MOCK.items[991972] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 16 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991971 })
    local res = runSearch(ns, base, { [1] = { 991972 } }, { short = 20, full = 120, seed = 11 })
    local e = res and res.slots[1]
    check(e and (e.item == 991971 or e.close), "kept what you wear, or a close call: " .. tostring(e and e.item))
end

-- The worn item's uncounted effect, replaced by a plain item: the slot and the total are marked.
scenarios.sim_items_bis_worn_effect = function()
    local ns = boot(11509)
    MOCK.items[991981] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 20 } }
    MOCK.tooltipLines[991981] = { "Chance on hit: Blasts the enemy for 100 Fire damage." }
    MOCK.items[991982] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 200 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991981 })
    local res = runSearch(ns, base, { [1] = { 991982 } }, { short = 20, full = 60, seed = 7 })
    local e = res and res.slots[1]
    check(e and e.item == 991982 and e.effect, "the slot is marked: the worn item's effect is left out")
    check(res and res.partial, "the total is marked")
    ns.LootBis.SaveResult(res)
    local back = ns.LootBis.Result(res.band)
    check(back and back.partial and back.slots[1].effect, "both marks saved and read back")
end

-- For you's card: the total with its error; green only past 2 errors; muted within or below.
scenarios.sim_items_card_to_go = function()
    local ns = boot(11509)
    local UI = ns.LootUI
    MOCK.units.player.level = 60
    local B = ns.LootBis
    local function show(total, err, partial)
        B.SaveResult({ band = B.Band(60), at = time(), model = 1, preset = "none", dps = 100, total = total, err = err,
            filter = "", partial = partial, slots = { [1] = { item = 991991, pct = 1, err = 0.1 } } })
        UI.ShowPage("foryou")
        UI.Refresh()
        local v = UI.Views().overview
        local card = v and v.set
        check(card and card.toGo, "For you's set card")
        card:Fill(60)
        return card.toGo:GetText() or ""
    end
    local good, muted, t4 = ns.Style.ToneHex("good"), ns.Style.ToneHex("muted"), ns.Style.ToneHex("t4")
    local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local t = show(0.3, 0.8)
    check(t:find(muted, 1, true) == 1 and plain(t) == "+0.3% \194\177 0.8 to go" and not t:find(good, 1, true)
        and t:find(t4 .. "\194\177 0.8", 1, true), "0.3 ± 0.8: muted, the ± in t4: " .. t)
    t = show(-0.4, 0.8)
    check(t:find(muted, 1, true) == 1 and plain(t) == "-0.4% \194\177 0.8 to go", "-0.4: muted: " .. t)
    t = show(3, 0.5)
    check(t:find(good, 1, true) == 1 and plain(t) == "+3.0% \194\177 0.5 to go", "+3.0 ± 0.5: green: " .. t)
    t = show(3, 0.5, true)
    check(plain(t) == "+3.0% +? \194\177 0.5 to go", "a total that leaves out an effect: marked: " .. plain(t))
end

-- Add my Best in Slot: an "≈ same" pick is left out and said so; a close call goes on with its note.
scenarios.sim_items_bis_add_marks = function()
    local ns = boot(11509)
    local B, L = ns.LootBis, ns.Loot
    MOCK.units.player.level = 60
    for _, id in ipairs({ 991995, 991996, 991997 }) do MOCK.items[id] = { equipLoc = "INVTYPE_HEAD", stats = {} } end
    MOCK.items[991996].equipLoc = "INVTYPE_HAND"
    MOCK.items[991997].equipLoc = "INVTYPE_FEET"
    B.SaveResult({ band = B.Band(60), at = time(), model = 1, preset = "none", dps = 100, total = 1, err = 0.2, filter = "",
        slots = { [1] = { item = 991995, pct = 0.1, err = 0.2 }, [10] = { item = 991996, pct = 0.6, err = 0.25, close = true },
            [8] = { item = 991997, pct = 2, err = 0.2 } } })
    local wished = {}
    local set0 = L.SetWish
    L.SetWish = function(id, on, note) wished[id] = note return true end
    MOCK.prints = {}
    local n, close = B.AddBisToWishlist()
    L.SetWish = set0
    check(n == 3 and close == 2, string.format("added %s, close %s", tostring(n), tostring(close)))
    check(wished[991995] == "Best in Slot (close call)", "the ≈ same pick is added, marked a close call")
    check(wished[991996] == "Best in Slot (close call)" and wished[991997] == "Best in Slot", "the notes")
    local line = MOCK.prints[#MOCK.prints] or ""
    check(line:find("3 Best in Slot items added to your wishlist (2 are close calls).", 1, true), "the line: " .. line)
    -- Plurals, and a clause at 0 left out.
    B.SaveResult({ band = B.Band(60), at = time(), model = 1, preset = "none", dps = 100, total = 1, err = 0.2, filter = "",
        slots = { [1] = { item = 991995, pct = 0.1, err = 0.2 }, [10] = { item = 991996, pct = 0.1, err = 0.25 },
            [8] = { item = 991997, pct = 2, err = 0.2 } } })
    L.SetWish = function() return true end
    B.AddBisToWishlist()
    L.SetWish = set0
    line = MOCK.prints[#MOCK.prints] or ""
    check(line:find("3 Best in Slot items added to your wishlist (2 are close calls).", 1, true)
        and not line:find("(s)", 1, true), "plurals: " .. line)
    -- One item, no close call: no clause at 0.
    B.SaveResult({ band = B.Band(60), at = time(), model = 1, preset = "none", dps = 100, total = 1, err = 0.2, filter = "",
        slots = { [8] = { item = 991997, pct = 2, err = 0.2 } } })
    L.SetWish = function() return true end
    B.AddBisToWishlist()
    L.SetWish = set0
    line = MOCK.prints[#MOCK.prints] or ""
    check(line:find("1 Best in Slot item added to your wishlist.", 1, true) and not line:find("close", 1, true), "one item: " .. line)
end

---------------------------------------------------------------------------
-- What the Forever client showed: GetItemStats carries Equip effects as ratings, tooltips come
-- back partial, item data is dropped again
---------------------------------------------------------------------------
-- 19384 on Forever, loaded: GetItemStats ITEM_MOD_ATTACK_POWER_SHORT = 48, ITEM_MOD_HIT_RATING_SHORT
-- = 10 (10 rating = 1 %), and its tooltip's two Equip lines: hit and attack power counted once.
scenarios.sim_items_forever_rating_keys = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[MDR] = { equipLoc = "INVTYPE_FINGER",
        stats = { ITEM_MOD_STAMINA_SHORT = 14, ITEM_MOD_ATTACK_POWER_SHORT = 48, ITEM_MOD_HIT_RATING_SHORT = 10 } }
    MOCK.tooltipLines[MDR] = { "Equip: +48 Attack Power.", "Equip: Improves your chance to hit by 1.0%." }
    local st = Sim.ItemStats(MDR)
    -- Ratings stay raw on the read; the simulator's rules convert them once (Rules.HitCrit).
    local h, sh = Sim.Rules.HitCrit(st or {}, "forever", true)
    check(st and approx(st.ap, 48) and st.hitRating == 10 and approx(h, 1) and approx(sh, 1) and approx(st.rap, 48),
        string.format("once each: ap %s, hit %s, spell hit %s", tostring(st and st.ap), tostring(h), tostring(sh)))
    check(Sim.EffectNotCounted(MDR) == false, "nothing left out")
    -- Ratings pass on raw (crit 14 = 1 %, measured); expertise is not modelled: marked.
    MOCK.items[990905] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_CRIT_RATING_SHORT = 14 } }
    st = Sim.ItemStats(990905)
    local _, _, c = Sim.Rules.HitCrit(st or {}, "forever", true)
    check(st and st.critRating == 14 and approx(c, 1), "crit rating 14 = 1 % crit: " .. tostring(c))
    MOCK.items[990907] = { equipLoc = "INVTYPE_HAND", stats = { ITEM_MOD_EXPERTISE_RATING_SHORT = 10, ITEM_MOD_AXES_SHORT = 1 } }
    st = Sim.ItemStats(990907)
    check(st and st["skill:Axes"] == 1, "a weapon skill key: that skill")
    check(Sim.EffectNotCounted(990907) == true, "expertise is not modelled: marked")
    -- The End of Dreams never loads on Forever: marked, never a firm figure.
    check(Sim.EffectNotCounted(22988) == true, "22988 on Forever: effect not counted")
end

-- A partial read (1 of the item's 2 Equip lines) is incomplete: the row fills it in, marked. A later
-- read with fewer lines (the item's data dropped again) never replaces a fuller one.
scenarios.sim_items_partial_reads = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[HOJ] = { equipLoc = "INVTYPE_TRINKET", stats = {} }
    MOCK.tooltipLines[HOJ] = { "Equip: 2% chance on melee hit to gain 1 extra attack." }
    local st = Sim.ItemStats(HOJ)
    check(st and approx(st.ap, 20), "1 of 2 lines: the row's +20 attack power fills in: " .. tostring(st and st.ap))
    check(Sim.EffectNotCounted(HOJ) == true, "and the gain is marked")
    MOCK.tooltipLines[HOJ] = { "Equip: 2% chance on melee hit to gain 1 extra attack.", "Equip: +20 Attack Power." }
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", HOJ, true)
    check(Sim.EffectNotCounted(HOJ) == false, "the full read: counted, no mark")
    MOCK.tooltipLines[HOJ] = {}
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", HOJ, true)
    st = Sim.ItemStats(HOJ)
    check(st and approx(st.ap, 20) and Sim.EffectNotCounted(HOJ) == false, "a later empty read does not replace the full one")
end

---------------------------------------------------------------------------
-- Best in Slot, second check: every pick's own figure, whose effect, the card and the wishlist
---------------------------------------------------------------------------
-- A pick the improvement round takes back shows its own check's figure, not the full phase's.
scenarios.sim_items_bis_readded_figure = function()
    local ns = boot(11509)
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991932] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 120 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
    local res = runSearch(ns, base, { [1] = { 991932 } }, { short = 20, full = 60, seed = 3 }, function(phase, opts, r)
        -- The set check sends it back; the round re-adds it and its check measures 4 ± 1.
        if phase == "full" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 2, 1 end end
        if phase == "reopt" and opts.seed == 3 then
            for _, g in ipairs(r.gains or {}) do if g.pct and g.pct > 0 then g.err = math.max(g.err, g.pct / 2.5) end end
        end
        if phase == "set" and opts.blocks then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 1.5, 1 end end
        if phase == "reopt" and opts.seed ~= 3 then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 4, 1 end end
    end)
    local e = res and res.slots[1]
    check(e and e.item == 991932 and approx(e.pct, 4) and approx(e.err, 1),
        "the re-added pick shows its own check: " .. tostring(e and e.pct) .. " ± " .. tostring(e and e.err))
end

-- Whose effect a slot leaves out, in its hover; the set check runs only the blocks it needs.
scenarios.sim_items_bis_effect_who = function()
    local ns = boot(11509)
    local B = ns.LootBis
    MOCK.units.player.level = 60
    MOCK.items[991961] = { equipLoc = "INVTYPE_HEAD", stats = {} }
    MOCK.items[991962] = { equipLoc = "INVTYPE_HAND", stats = {} }
    MOCK.items[991963] = { equipLoc = "INVTYPE_FEET", stats = {} }
    B.SaveResult({ band = B.Band(60), at = time(), model = 1, preset = "none", dps = 100, total = 1, err = 0.1, filter = "",
        partial = true, slots = { [1] = { item = 991961, pct = 1, err = 0.1, effect = true, effectWho = "worn" },
            [10] = { item = 991962, pct = 1, err = 0.1, effect = true, effectWho = "set" },
            [8] = { item = 991963, pct = 1, err = 0.1, effect = true, effectWho = "wornset" } } })
    local res = B.Result()
    check(res.slots[1].effectWho == "worn" and res.slots[10].effectWho == "set", "whose effect, saved and read back")
    local _, m1 = B.CellGain("bis", 1, 991961, res, {})
    local _, m10 = B.CellGain("bis", 10, 991962, res, {})
    check(m1 and m1.why == "your worn item's effect is not counted", "the worn item's: " .. tostring(m1 and m1.why))
    check(m10 and m10.why == "its set bonus is not counted", "the set bonus it completes: " .. tostring(m10 and m10.why))
    local _, m8 = B.CellGain("bis", 8, 991963, res, {})
    check(res.slots[8].effectWho == "wornset" and m8 and m8.why == "your worn set bonus is not counted",
        "the worn set bonus it breaks: " .. tostring(m8 and m8.why))
    check(B.WishNote(nil, true) == "Best in Slot (effect not counted)" and B.WishNote("close", true) == "Best in Slot (close call, effect not counted)"
        and B.WishNote("close") == "Best in Slot (close call)" and B.WishNote() == "Best in Slot", "the wishlist notes")
end

-- For you's card: close calls and picks about the same as what you wear are counted apart.
scenarios.sim_items_bis_card_unsure = function()
    local ns = boot(11509)
    local B = ns.LootBis
    MOCK.units.player.level = 60
    for _, id in ipairs({ 991971, 991972, 991973 }) do MOCK.items[id] = { equipLoc = "INVTYPE_HEAD", stats = {} } end
    MOCK.items[991972].equipLoc, MOCK.items[991973].equipLoc = "INVTYPE_HAND", "INVTYPE_FEET"
    B.SaveResult({ band = B.Band(60), at = time(), model = 1, preset = "none", dps = 100, total = 1, err = 0.1, filter = "",
        slots = { [1] = { item = 991971, pct = 2, err = 0.1 }, [10] = { item = 991972, pct = 0.6, err = 0.25, close = true },
            [8] = { item = 991973, pct = 0.1, err = 0.2 } } })
    local d = B.SetCardData(60)
    check(d and d.toget == 1 and d.unsure == 2, string.format("to get %s, unsure %s", tostring(d and d.toget), tostring(d and d.unsure)))
end

-- A two-hand pick empties the off hand: the off hand's uncounted effect marks the main hand.
scenarios.sim_items_bis_offhand_effect = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    C_TooltipInfo = { GetItemByID = function(id)
        local lines = { { leftText = "Item " .. id } }
        if id == 991981 then lines[2] = { leftText = "60 - 90 Damage", rightText = "Speed 2.00" } end
        if id == 991982 then lines[2] = { leftText = "40 - 60 Damage", rightText = "Speed 1.50" } end
        if id == 991983 then lines[2] = { leftText = "200 - 300 Damage", rightText = "Speed 3.00" } end
        for _, t in ipairs(MOCK.tooltipLines[id] or {}) do lines[#lines + 1] = { leftText = t } end
        return { lines = lines }
    end }
    MOCK.items[991981] = { classID = 2, subclassID = 7, equipLoc = "INVTYPE_WEAPON", stats = {} }
    MOCK.items[991982] = { classID = 2, subclassID = 7, equipLoc = "INVTYPE_WEAPON", stats = {} }
    MOCK.items[991983] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 40 } }
    MOCK.tooltipLines[991982] = { "Chance on hit: Blasts the enemy for 100 Fire damage." }
    local base = Sim.BuildSetup({
        class = "BISITEMS", level = 60, spec = "w", model = bisModel(Sim),
        classStats = { apPerStr = 2, apPerAgi = 0 }, stats = { ap = 1000, crit = 5, hit = 0, str = 100, agi = 0 },
        mh = { min = 60, max = 90, speed = 2.0, kind = "1h", type = "sword", skillName = "Swords" },
        oh = { min = 40, max = 60, speed = 1.5, kind = "1h", type = "sword", skillName = "Swords" }, dw = true,
        target = { level = 60, armor = 0 }, length = 60, items = { [16] = 991981, [17] = 991982 },
    })
    local res = runSearch(ns, base, { [16] = { 991983 } }, { short = 20, full = 60, seed = 13 })
    local e = res and res.slots[16]
    check(e and e.item == 991983, "the two-hand weapon is picked: " .. tostring(e and e.item))
    check(e and e.effect and e.effectWho == "worn", "its slot is marked: the off hand's effect leaves with it")
    check(res and res.partial, "and the total")
end

-- Loot.Gain carries the proc-rate line of a simulated gain whose rate is assumed, marked partly unknown.
scenarios.sim_items_gain_rate_note = function()
    local ns = boot(16001, { playerLevel = 60 })
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[990604] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(990604, "Big Sword")
    MOCK.items[990620] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_TRINKET", stats = { ITEM_MOD_STRENGTH_SHORT = 5 } }
    local Sim, L = ns.Sim, ns.Loot
    Sim.Invalidate()
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {},
        gains = { { item = 990620, slot = 13, dps = 10, pct = 2, err = 0.1, flags = "prate" } },
        weights = { str = { w = 1, err = 0.01 } } })
    ns.Data.Changed("lootSim")
    local g = L.Gain(990620)
    check(g ~= ns.UNKNOWN and g.effect and tostring(g.note):find("its proc rate is assumed", 1, true),
        "the gain's line says the rate is assumed, and the gain is partly unknown: " .. tostring(g ~= ns.UNKNOWN and g.note))
end

-- Forever: an item in the client's item table is known to it. With no effect rows its effects are what
-- the client says, never the Classic row's; the marks of the client tables, each from its own rule.
scenarios.sim_items_forever_known = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    local st = Sim.ItemStats(9517)
    check(st and (st.sp or 0) == 0, "Celestial Stave on Forever: no Classic +22 spell power: " .. tostring(st and st.sp))
    check(Sim.EffectNotCounted(9517) == false, "known to the client, nothing to mark")
    MOCK.class = "DRUID"
    GetShapeshiftFormID = function() return 1 end
    st = Sim.ItemStats(21268)
    check(st and (st.ap or 0) == 0, "a druid gets no Classic feral attack power on Forever: " .. tostring(st and st.ap))
    GetShapeshiftFormID = nil
    -- One item per flag, each marked for its own reason.
    local seen = {}
    for id, over in pairs(Sim.ClientData().itemFx) do
        for _, f in ipairs({ "x", "y", "z" }) do
            if not seen[f] and over:find(f, 1, true) then
                seen[f] = id
                local fx = Sim.ItemFx(id)
                check(fx and fx.nc == (f == "z" and "classic" or "stats") and Sim.EffectNotCounted(id) == true,
                    string.format("flag %s (item %d): marked (%s)", f, id, tostring(fx and fx.nc)))
            end
        end
    end
    check(seen.x and seen.y and seen.z, "each flag in the data")
end

-- Master Dragonslayer's Ring read with 1 of its 2 Equip lines: not a firm undercount; after the item's
-- data arrives the full read gives the same stats, unmarked.
scenarios.sim_items_mdr_partial = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[MDR] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 14 } }
    MOCK.tooltipLines[MDR] = { "Equip: Improves your chance to hit by 1%." }
    local a = Sim.ItemStats(MDR)
    check(a and approx(a.ap, 48) and approx(a.hit, 1) and Sim.EffectNotCounted(MDR) == true, "1 of 2 lines: the row fills in, marked")
    MOCK.tooltipLines[MDR] = { "Equip: Improves your chance to hit by 1%.", "Equip: +48 Attack Power." }
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", MDR, true)
    local b = Sim.ItemStats(MDR)
    check(b and approx(b.ap, a.ap) and approx(b.hit, a.hit) and Sim.EffectNotCounted(MDR) == false, "the full read: same stats, no mark")
end

-- A pick that completes a set bonus the simulator does not count: its slot carries x (the set's).
scenarios.sim_items_bis_set_effect = function()
    local ns = boot(11509)
    local c = ns.Sim.ClientData()
    c.sets[990003] = { n = "Uncounted Set", b = "2:990031:nc:proc" }
    c.setItems = c.setItems .. "991991:990003,991992:990003,"
    ns.SimSets.ResetCache()
    MOCK.items[991991] = { equipLoc = "INVTYPE_HEAD", stats = {} }
    MOCK.items[991992] = { equipLoc = "INVTYPE_HAND", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 200 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991991 })
    local res = runSearch(ns, base, { [10] = { 991992 } }, { short = 20, full = 60, seed = 17 })
    local e = res and res.slots[10]
    check(e and e.item == 991992, "the set piece is picked: " .. tostring(e and e.item))
    check(e and e.effect and e.effectWho == "set", "its slot carries x: the 2-piece bonus is not counted")
    check(res and res.partial, "and the total is marked")
end

-- The Sheet's total line carries the unknown mark when a slot leaves out an effect.
scenarios.sim_items_bis_total_mark = function()
    local ns = boot(11509)
    local B, UI = ns.LootBis, ns.LootUI
    MOCK.units.player.level = 60
    MOCK.items[991993] = { equipLoc = "INVTYPE_HEAD", stats = {} }
    local function total(partial)
        B.SaveResult({ band = B.Band(60), at = time(), model = 1, preset = "none", dps = 100, total = 3, err = 0.5, filter = "",
            partial = partial, slots = { [1] = { item = 991993, pct = 3, err = 0.5, effect = partial } } })
        UI.ShowPage("bis", "Sheet")
        UI.Refresh()
        MOCK.Tick(0.05)
        return B.View().total:GetText() or ""
    end
    local mark = ns.UnknownText(ns.Loot.NOT_COUNTED_MARK)
    check(total(true):find(mark, 1, true), "partly unknown: the total line carries the mark")
    check(not total(nil):find(mark, 1, true), "firm: no mark")
end

---------------------------------------------------------------------------
-- Every pick gets its own check: no rule lets a pick that looks far ahead skip it
---------------------------------------------------------------------------
scenarios.sim_items_bis_clear_rule = function()
    local ns = boot(11509)
    local B = ns.LootBis
    for _, name in ipairs({ "Clear", "SelectionBias", "Skewed", "Flips", "CLEAR_ERRORS", "ROUND_MIN_K", "SKEW_SHARE" }) do
        check(B[name] == nil, "no shortcut past the check: B." .. name .. " is gone")
    end
end

-- A pick within error on the main run (a noise pick: 3.5 errors, best of three) still gets its check.
scenarios.sim_items_bis_noise_checked = function()
    local ns = boot(11509)
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991932] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991933] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
    local _, runs = runSearch(ns, base, { [1] = { 991932, 991933 } }, { short = 20, full = 60, seed = 21, leaders = 2 },
        function(phase, opts, r)
            if phase == "full" then for i, g in ipairs(r.gains or {}) do g.pct, g.err = (i == 1) and 3.5 or 1, 1 end end
        end)
    local checked = false
    for _, r in ipairs(runs) do if r.phase == "set" and r.blocks then checked = true end end
    check(checked, "a noise pick is checked on fights of its own")
end

-- A big real upgrade (far past its error bar) is checked like any pick, and stays firm on its check.
scenarios.sim_items_bis_clear_skips = function()
    local ns = boot(11509)
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991934] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 600 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
    local res, runs = runSearch(ns, base, { [1] = { 991934 } }, { short = 20, full = 60, seed = 23 })
    local checked = false
    for _, r in ipairs(runs) do if r.phase == "set" and r.blocks then checked = true end end
    local e = res and res.slots[1]
    check(e and e.item == 991934 and not e.close and e.pct and e.pct > 3, "the upgrade is kept, firm: " .. tostring(e and e.pct))
    check(checked, "the big upgrade is checked on fights of its own too")
end

-- Forever, an item its client's tables do not hold: Classic stats used, the gain "±?" and its reason.
scenarios.sim_items_classic_mark = function()
    local ns = boot(16001, { playerLevel = 60 })
    local Sim = ns.Sim
    cacheByMock()
    local z
    for id, over in pairs(Sim.ClientData().itemFx) do
        if over:find("z", 1, true) and not over:find("x", 1, true) and not over:find("y", 1, true) and not over:find("w", 1, true) then
            local it = ns.Loot.Item(id)
            if it and it.slot and it.slot ~= "INVTYPE_WEAPON" and it.slot ~= "INVTYPE_2HWEAPON" and it.slot ~= "INVTYPE_WEAPONMAINHAND"
                and it.slot ~= "INVTYPE_WEAPONOFFHAND" and it.slot ~= "INVTYPE_RANGED" and it.slot ~= "INVTYPE_RANGEDRIGHT" then z = id break end
        end
    end
    check(z and Sim.EffectWhy(z) == "classic", "a Forever item counted with Classic stats: " .. tostring(z))
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[990604] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(990604, "Big Sword")
    Sim.Invalidate()
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { str = { w = 1, err = 0.01 }, agi = { w = 1, err = 0.01 }, ap = { w = 0.5, err = 0.01 }, hit = { w = 10, err = 0.1 },
            crit = { w = 10, err = 0.1 }, sp = { w = 0.1, err = 0.01 }, int = { w = 0.1, err = 0.01 } } })
    ns.Data.Changed("lootSim")
    local g = ns.Loot.Gain(z)
    check(g ~= ns.UNKNOWN and g.classic and tostring(g.note):find("Classic stats used (Forever's may differ)", 1, true),
        "the reason line: " .. tostring(g ~= ns.UNKNOWN and g.note))
    local cell = ns.Loot.GainCell(z)
    check(cell ~= ns.UNKNOWN and cell.tag:find("\194\177?", 1, true) and not cell.tag:find("+?", 1, true),
        "the mark is ±?: " .. tostring(cell ~= ns.UNKNOWN and cell.tag))
end

-- Forever's spell keys (measured): spell damage and healing as separate keys (Staff of Westfall:
-- SPELL_DAMAGE_DONE 16, SPELL_HEALING_DONE 48): the damage key read as it is, unmarked; healing alone
-- gives 1/3 as spell damage, marked; "damage and healing" is SPELL_POWER.
scenarios.sim_items_forever_spell_keys = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[990908] = { equipLoc = "INVTYPE_2HWEAPON", classID = 2, subclassID = 10,
        stats = { ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 16, ITEM_MOD_SPELL_HEALING_DONE_SHORT = 48 } }
    local st = Sim.ItemStats(990908)
    check(st and approx(st.sp, 16) and Sim.EffectNotCounted(990908) == false, "both keys: 16 spell damage, no mark: " .. tostring(st and st.sp))
    MOCK.items[990909] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_SPELL_HEALING_DONE_SHORT = 48 } }
    st = Sim.ItemStats(990909)
    check(st and approx(st.sp, 16) and st.healingThird and Sim.EffectNotCounted(990909) == false, "healing alone: 1/3, a plain note, no mark")
    MOCK.items[990910] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_SPELL_POWER_SHORT = 25 } }
    st = Sim.ItemStats(990910)
    check(st and approx(st.sp, 25) and Sim.EffectNotCounted(990910) == false, "damage and healing: its spell power")
end

-- A Forever item missing from the client tables (flag z): not loaded, the Classic row fills in, marked
-- ±?; loaded, the game's keys are Forever's own values: used, the Classic mark gone.
scenarios.sim_items_classic_loaded = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    local z
    for id, over in pairs(Sim.ClientData().itemFx) do
        if over:find("z", 1, true) and not over:find("[xyw]") then
            local fx = Sim.ItemFx(id)
            if fx and fx.st and fx.st.ap then z = id break end
        end
    end
    check(z, "a Forever item counted with Classic attack power")
    local classicAP = Sim.ItemFx(z).st.ap
    local st = Sim.ItemStats(z)
    check(st and approx(st.ap, classicAP) and Sim.EffectWhy(z) == "classic" and Sim.EffectNotCounted(z) == true,
        "not loaded: the Classic value, marked")
    MOCK.items[z] = { equipLoc = "INVTYPE_CHEST", stats = { ITEM_MOD_STAMINA_SHORT = 5, ITEM_MOD_ATTACK_POWER_SHORT = classicAP - 4 } }
    MOCK.tooltipLines[z] = { "Equip: +" .. (classicAP - 4) .. " Attack Power." }
    Sim.ResetItemFx()
    st = Sim.ItemStats(z)
    check(st and approx(st.ap, classicAP - 4), "loaded: Forever's own value: " .. tostring(st and st.ap))
    check(Sim.EffectWhy(z) == nil and Sim.EffectNotCounted(z) == false, "loaded: no Classic mark")
end

-- A converted Forever item (stats of its own): a partial GetItemStats read with one Equip line present
-- is not complete: marked until every stat its item table names is there.
scenarios.sim_items_forever_partial_stats = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    local fx = Sim.ItemFx(MDR)
    check(fx and fx.expect, "Master Dragonslayer's Ring: the stats Forever's table names")
    MOCK.items[MDR] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 14, ITEM_MOD_ATTACK_POWER_SHORT = 48 } }
    MOCK.tooltipLines[MDR] = { "Equip: +48 Attack Power." }
    check(Sim.EffectNotCounted(MDR) == true, "hit missing from the game's stats: marked")
    MOCK.items[MDR].stats.ITEM_MOD_HIT_RATING_SHORT = 10
    MOCK.tooltipLines[MDR] = { "Equip: Improves your chance to hit by 1.0%.", "Equip: +48 Attack Power." }
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", MDR, true)
    check(Sim.EffectNotCounted(MDR) == false, "every stat there: no mark")
end

-- The search's time left: work left over the rate kept so far, smoothed, shown once a few seconds of
-- rate are measured, paused time left out, recomputed at most every few seconds.
scenarios.sim_items_bis_eta = function()
    local ns = boot(11509)
    local B = ns.LootBis
    check(B.EtaText(30) == "less than a minute" and B.EtaText(150) == "about 3 min" and B.EtaText(89) == "about 1 min"
        and B.EtaText(nil) == nil, "the text: whole minutes, or less than a minute")
    local ctx = {}
    check(B.EtaStep(ctx, 0, false, 0) == nil and B.EtaStep(ctx, 0.004, false, 4) == nil, "no line before 5 s of rate")
    local t = B.EtaStep(ctx, 0.01, false, 6)
    check(t == "about 10 min", "1 % in 6 s: about 10 min (" .. tostring(t) .. ")")
    check(B.EtaStep(ctx, 0.02, false, 7) == t, "not recomputed within 3 s")
    -- Paused for 60 s: the time does not count, the line stays.
    check(B.EtaStep(ctx, 0.02, true, 67) == t, "paused: the line stays")
    t = B.EtaStep(ctx, 0.03, false, 70)
    -- Run time 6 + 1 + 3 = 10 s (the pause left out): 3 % in 10 s, smoothed from the first rate.
    check(t == "about 8 min" or t == "about 9 min", "after the pause, smoothed: " .. tostring(t))
    check(B.EtaStep(ctx, 0.99, false, 200) == "less than a minute", "nearly done: less than a minute")
end

---------------------------------------------------------------------------
-- Partial reads never stick: the worn memo, a saved simulation, the re-read on the item's data
---------------------------------------------------------------------------
local function forEverWarrior()
    local ns = boot(16001, { playerLevel = 60 })
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[990604] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(990604, "Big Sword")
    return ns
end

scenarios.sim_items_partial_worn = function()
    local ns = forEverWarrior()
    local Sim, L = ns.Sim, ns.Loot
    cacheByMock()
    -- You wear Master Dragonslayer's Ring, read partly (hit not in the game's stats yet).
    MOCK.items[MDR] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 14, ITEM_MOD_ATTACK_POWER_SHORT = 48 } }
    MOCK.tooltipLines[MDR] = { "Equip: +48 Attack Power." }
    MOCK.equipped[11] = MOCK.ItemLink(MDR, "Ring")
    MOCK.equipped[12] = MOCK.ItemLink(MDR, "Ring")
    MOCK.items[990911] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 30 } }
    local st = Sim.ItemStats(MDR, MOCK.equipped[11])
    check(st and st.partial, "the worn ring's read is partial")
    Sim.Invalidate()
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { str = { w = 1, err = 0.01 }, ap = { w = 0.5, err = 0.01 }, hit = { w = 20, err = 0.1 } } })
    ns.Data.Changed("lootSim")
    local g1 = L.Gain(990911)
    -- The data arrives: the worn memo and the gains against it are read again.
    MOCK.items[MDR].stats.ITEM_MOD_HIT_RATING_SHORT = 10
    MOCK.tooltipLines[MDR] = { "Equip: Improves your chance to hit by 1.0%.", "Equip: +48 Attack Power." }
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", MDR, true)
    local g2 = L.Gain(990911)
    check(g1 ~= ns.UNKNOWN and g2 ~= ns.UNKNOWN and g2.pct < g1.pct,
        string.format("the gain against the full worn ring: %s, was %s", tostring(g2 ~= ns.UNKNOWN and g2.pct), tostring(g1 ~= ns.UNKNOWN and g1.pct)))
    -- A simulation with a partly read item is marked.
    MOCK.items[MDR].stats.ITEM_MOD_HIT_RATING_SHORT = nil
    MOCK.tooltipLines[MDR] = { "Equip: +48 Attack Power." }
    -- (A fuller read kept this session would stand: start from no read, as after a /reload.)
    Sim.ResetItemFx()
    MOCK.items[RING_PLAIN] = { equipLoc = "INVTYPE_FINGER", stats = {} }
    local s = setup(Sim, { items = { [11] = RING_PLAIN } })
    local w = Sim.WithItem(s, MDR, 11)
    check(w and tostring(w.gainFlags or ""):find("partial", 1, true), "the swap with a partial read is marked")
    check(Sim.EffectWhy(MDR) == "partial", "its reason: not fully loaded yet")
end

-- The w flag (a client list pointing at no effect row), Forever's tooltip route (C_TooltipInfo only,
-- never the hidden tooltip) and the 5 s window of a kept read.
scenarios.sim_items_reads_route = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    local wid
    for id, over in pairs(Sim.ClientData().itemFx) do if over:find("w", 1, true) then wid = id break end end
    if wid then
        check(Sim.ItemFx(wid).nc == "stats" and Sim.EffectNotCounted(wid) == true, "w flag: marked (item " .. wid .. ")")
    end
    local scanned = 0
    ns.Tooltip.ScanItemLines = function() scanned = scanned + 1 return { { leftText = "x" }, { leftText = "Equip: +20 Attack Power." } } end
    local cti = C_TooltipInfo
    C_TooltipInfo = nil
    MOCK.items[990912] = { equipLoc = "INVTYPE_FINGER", stats = {} }
    Sim.ItemStats(990912)
    Sim.ItemEffects(990912)
    check(scanned == 0, "Forever never reads the hidden tooltip (other addons' lines)")
    C_TooltipInfo = cti
    -- One read per item per 5 s.
    local reads = 0
    local get0 = C_TooltipInfo.GetItemByID
    C_TooltipInfo.GetItemByID = function(id) reads = reads + 1 return get0(id) end
    MOCK.items[990913] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 3 } }
    for _ = 1, 4 do Sim.ItemEffects(990913) end
    check(reads == 1, "one read in the window: " .. reads)
    MOCK.Tick(6)
    Sim.ItemEffects(990913)
    check(reads == 2, "read again after it: " .. reads)
    C_TooltipInfo.GetItemByID = get0
end

---------------------------------------------------------------------------
-- Completeness: a worn read that completes later, the row's Use effect under Forever's own keys,
-- a Classic-row item's least stats, whole-token flags, the reasons the roll note gives
---------------------------------------------------------------------------
local function savedWeights(ns)
    local Sim = ns.Sim
    Sim.Invalidate()
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { str = { w = 1, err = 0.01 }, ap = { w = 0.5, err = 0.01 }, sta = { w = 0.1, err = 0.01 }, hit = { w = 20, err = 0.1 } } })
    ns.Data.Changed("lootSim")
end

scenarios.sim_items_worn_completes = function()
    local ns = forEverWarrior()
    local Sim, L = ns.Sim, ns.Loot
    cacheByMock()
    -- 20116 (x:ap.sta) worn, read with Stamina only at first.
    MOCK.items[20116] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 10 } }
    MOCK.equipped[11] = MOCK.ItemLink(20116, "Ring")
    MOCK.equipped[12] = MOCK.ItemLink(20116, "Ring")
    MOCK.items[990941] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 30 } }
    MOCK.items[990942] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 30 } }
    check(Sim.EffectWhy(20116) == "partial", "the worn read is partial")
    savedWeights(ns)
    local g1 = L.Gain(990941)
    local key1 = L.GainKey()
    -- It completes: the gains are read again, a new candidate's gain is a fresh read's.
    MOCK.items[20116].stats.ITEM_MOD_ATTACK_POWER_SHORT = 40
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 20116, true)
    check(L.GainKey() ~= key1, "the gain key moved")
    local g2 = L.Gain(990942)
    ns.Data.Changed("lootSim")
    local fresh = L.Gain(990942)
    check(g1 ~= ns.UNKNOWN and g2 ~= ns.UNKNOWN and fresh ~= ns.UNKNOWN and approx(g2.pct, fresh.pct, 1e-9) and g2.pct < g1.pct,
        string.format("after completion %s, fresh %s, before %s", tostring(g2 ~= ns.UNKNOWN and g2.pct),
            tostring(fresh ~= ns.UNKNOWN and fresh.pct), tostring(g1 ~= ns.UNKNOWN and g1.pct)))
    -- An item no gain read: the key stays (items come and go with no read storm).
    local key2 = L.GainKey()
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 990999, true)
    check(L.GainKey() == key2, "an unrelated item leaves the gains alone")
end

scenarios.sim_items_own_keys_use = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    -- 10696 (u12938 x:ap): loaded, Forever's own keys, no effect line read yet: its Use effect still marks.
    MOCK.items[10696] = { equipLoc = "INVTYPE_WEAPON", classID = 2, subclassID = 7, stats = { ITEM_MOD_ATTACK_POWER_SHORT = 28 } }
    MOCK.tooltipLines[10696] = {}
    check(Sim.ItemEffects(10696) == "uncounted", "its Use effect is not counted: " .. tostring(Sim.ItemEffects(10696)))
    -- 20116 (x:ap.sta), loaded with both: Forever's own keys are the item's effects (no row fill, no mark).
    MOCK.items[20116] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 10, ITEM_MOD_ATTACK_POWER_SHORT = 40 } }
    MOCK.tooltipLines[20116] = {}
    check(Sim.ItemEffects(20116) == "none" and Sim.EffectNotCounted(20116) == false, "own keys, complete: nothing marked")
    -- The own-keys gate: Master Dragonslayer's Ring with its own keys is not filled from the row on top.
    MOCK.items[MDR] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 14, ITEM_MOD_ATTACK_POWER_SHORT = 48,
        ITEM_MOD_HIT_RATING_SHORT = 10 } }
    MOCK.tooltipLines[MDR] = {}
    local st = Sim.ItemStats(MDR)
    check(st and st.ap == 48 and st.hitRating == 10 and approx((Sim.Rules.HitCrit(st, "forever", true)), 1),
        "own keys counted once: ap " .. tostring(st and st.ap))
end

scenarios.sim_items_classic_least = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    -- 19859 (z: crit 1 %, 28 attack power): loaded with the crit key only is not complete.
    MOCK.items[19859] = { equipLoc = "INVTYPE_WEAPON", classID = 2, subclassID = 15, stats = { ITEM_MOD_CRIT_RATING_SHORT = 10 } }
    MOCK.tooltipLines[19859] = {}
    check(Sim.EffectWhy(19859) == "partial" and Sim.EffectNotCounted(19859) == true, "one key is not all of them")
    MOCK.items[19859].stats.ITEM_MOD_ATTACK_POWER_SHORT = 28
    Sim.ResetItemFx()
    check(Sim.EffectWhy(19859) == nil and Sim.EffectNotCounted(19859) == false,
        "with the row's stats: complete (" .. tostring(Sim.EffectWhy(19859)) .. ")")
    -- Whole tokens: "x:int.mp5.sta" is three stats and no spell.
    local fx = Sim.ItemFx(19096)
    check(fx and fx.count == 0 and table.concat(fx.expect or {}, ".") == "int.mp5.sta",
        "mp5 read whole: " .. tostring(fx and table.concat(fx.expect or {}, ".")) .. ", spells " .. tostring(fx and fx.count))
    MOCK.items[19096] = { equipLoc = "INVTYPE_CLOAK", stats = { ITEM_MOD_INTELLECT_SHORT = 8, ITEM_MOD_MANA_REGENERATION_SHORT = 4,
        ITEM_MOD_STAMINA_SHORT = 8 } }
    MOCK.tooltipLines[19096] = {}
    check(Sim.EffectNotCounted(19096) == false, "fully loaded: not marked")
    -- A y z item says Classic, as the cell does.
    check(Sim.EffectWhy(19908) == "classic", "y z: Classic stats used (" .. tostring(Sim.EffectWhy(19908)) .. ")")
    -- Healing alone, counted at 1/3: its own words.
    MOCK.items[990951] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_SPELL_HEALING_DONE_SHORT = 33 } }
    check(Sim.EffectWhy(990951) == "healing", "healing alone: " .. tostring(Sim.EffectWhy(990951)))
    check(Sim.EffectNotCounted(990951) == false, "healing alone is counted, not marked")
    check(ns.Loot.ROLL_TEXT.healingNote == "its healing bonus counted as 1/3 spell damage", "its plain note")
end

-- A complete read stands for the session: the item's data dropping again (a zone change, a
-- login) neither drops nor marks it, and asks the game for nothing.
scenarios.sim_items_kept_read = function()
    local ns = forEverWarrior()
    local Sim, L = ns.Sim, ns.Loot
    cacheByMock()
    local asked = 0
    C_Item.RequestLoadItemDataByID = function() asked = asked + 1 end
    local rq = Sim.RequestItem
    Sim.RequestItem = function(...) asked = asked + 1 return rq(...) end
    MOCK.items[20116] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 10, ITEM_MOD_ATTACK_POWER_SHORT = 40 } }
    MOCK.tooltipLines[20116] = {}
    MOCK.equipped[11] = MOCK.ItemLink(20116, "Ring")
    MOCK.equipped[12] = MOCK.ItemLink(20116, "Ring")
    MOCK.items[990961] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 30 } }
    savedWeights(ns)
    local g1 = L.Gain(990961)
    check(g1 ~= ns.UNKNOWN and not g1.effect, "a firm gain against the complete worn read")
    -- The worn item drops: not cached, GetItemInfo nil.
    MOCK.items[20116].uncached = true
    local gi = GetItemInfo
    GetItemInfo = function(id, ...) if id == 20116 or id == "item:20116" then return nil end return gi(id, ...) end
    asked = 0
    ns.Data.Changed("lootSim")
    local g2 = L.Gain(990961)
    for _ = 1, 20 do Sim.ItemStats(20116, nil, true) Sim.ItemEffects(20116) end
    GetItemInfo = gi
    Sim.RequestItem = rq
    check(g2 ~= ns.UNKNOWN and not g2.effect and approx(g2.pct, g1.pct, 1e-9),
        string.format("the kept read stands: %s (was %s)", tostring(g2 ~= ns.UNKNOWN and g2.pct), tostring(g1.pct)))
    check(Sim.EffectNotCounted(20116) == false and Sim.EffectWhy(20116) == nil, "not marked")
    check(asked == 0, "no request while a complete read is kept: " .. asked)
end

---------------------------------------------------------------------------
-- Forever's rating keys raw, school spell damage keys, items that may not be in the game yet
---------------------------------------------------------------------------
scenarios.sim_items_rating_keys = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[990921] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_HIT_RATING_SHORT = 10, ITEM_MOD_CRIT_RATING_SHORT = 20,
        ITEM_MOD_HIT_SPELL_RATING_SHORT = 10, ITEM_MOD_CRIT_SPELL_RATING_SHORT = 30, ITEM_MOD_EXPERTISE_RATING_SHORT = 10 } }
    local st = Sim.ItemStats(990921)
    check(st and st.hitRating == 10 and st.critRating == 20 and st.spellHitRating == 10 and st.spellCritRating == 30
        and st.expertiseRating == 10, "the raw rating values under their own keys")
    -- The simulator's rules convert them, once: hit 10 rating = 1 %, crit 14 = 1 %, spell crit 14 (a guess).
    local h, sh, c, sc = Sim.Rules.HitCrit(st or {}, "forever", true)
    check(st and st.hit == nil and approx(h, 1) and approx(c, 20 / 14) and approx(sh, 1) and approx(sc, 30 / 14),
        string.format("converted once: hit %s crit %s spell hit %s spell crit %s", tostring(h), tostring(c), tostring(sh), tostring(sc)))
    -- School spell damage: Nature (2564) and Fire (13007), that school only.
    MOCK.items[2564] = { equipLoc = "INVTYPE_WEAPON", classID = 2, subclassID = 15, stats = { ITEM_MOD_NATURE_DAMAGE_DONE_SHORT = 9 } }
    MOCK.items[13007] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_FIRE_DAMAGE_DONE_SHORT = 14 } }
    local n, f = Sim.ItemStats(2564), Sim.ItemStats(13007)
    check(n and n.sp4 == 9 and n.sp == nil, "Nature damage: the Nature school's spell damage (" .. tostring(n and n.sp4) .. ")")
    check(f and f.sp3 == 14 and f.sp == nil, "Fire damage: the Fire school's spell damage (" .. tostring(f and f.sp3) .. ")")
end

scenarios.sim_items_unreleased = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    local asked = {}
    C_Item.RequestLoadItemDataByID = function(id) asked[id] = (asked[id] or 0) + 1 end
    -- 21801 never loads; 21802 loads after its request.
    check(Sim.EffectWhy(21801) == "classic" and Sim.EffectWhy(21802) == "classic", "first: Classic stats used")
    check(asked[21801] == 1 and asked[21802] == nil, "one request a second over all items")
    MOCK.Tick(1)
    Sim.EffectWhy(21802)
    check(asked[21801] == 1 and asked[21802] == 1, "one load request each")
    MOCK.items[21802] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 20 } }
    MOCK.Tick(11)
    check(Sim.EffectWhy(21801) == "unreleased", "unanswered after 10 s: may not be in the game yet")
    check(Sim.EffectWhy(21802) ~= "unreleased" and Sim.EffectWhy(21802) ~= "classic", "loaded: the game's own stats")
    for _ = 1, 5 do Sim.EffectWhy(21801) end
    check(asked[21801] == 1 and asked[21802] == 1, "never asked again this session")
    -- 22988 exists on Forever but never loads: the same.
    MOCK.Tick(1)
    check(Sim.EffectWhy(22988) == "classic", "22988 first: Classic stats used")
    MOCK.Tick(11)
    check(Sim.EffectWhy(22988) == "unreleased" and asked[22988] == 1, "22988: may not be in the game yet")
    -- Its words: the roll note's short line, the Best in Slot slot mark and hover (with the item it replaced).
    local L, B = ns.Loot, ns.LootBis
    check(L.ROLL_TEXT and L.ROLL_TEXT.unreleasedNC == "may not be in the game yet", "the roll note's line 2")
    MOCK.items[990922] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 9 } }
    -- The slot's next picks: 22988 (may not be in the game yet either), then 990922.
    local res = { slots = { [11] = { item = 21801, pct = 1.5, err = 0.4, effect = true, effectWho = "pick", alts = "22988/990922" } } }
    local text, marks = B.CellGain("bis", 11, 21801, res, { [11] = 990923 })
    print("trace BiS cell: " .. plain(text))
    check(plain(text):find("may not be in the game yet", 1, true), "the slot's mark: " .. plain(text))
    check(marks and marks.why == "may not be in the game yet (Classic stats shown)" and marks.runnerUp == 990922 and marks.keep == nil,
        "the hover: the reason and the best pick you can get")
    local tip = {}
    B.MarkTips(tip, marks)
    print("trace BiS hover (runner-up): " .. plain(table.concat(tip, " | ")))
    -- No pick you can get: what you keep, never the worn item as a runner-up.
    res.slots[11].alts = "22988"
    text, marks = B.CellGain("bis", 11, 21801, res, { [11] = 990923 })
    tip = {}
    B.MarkTips(tip, marks)
    local hover = plain(table.concat(tip, " | "))
    print("trace BiS hover (other options): " .. hover)
    check(marks.runnerUp == nil and marks.other and hover:find("Other options", 1, true)
        and not hover:find("Runner-up", 1, true) and not hover:find("990923", 1, true), "other options, never the worn item")
    -- A close call too: its runner-up (what the slot held, here what you wear) is not named.
    res.slots[11].close, res.slots[11].runnerUp = true, 990923
    text, marks = B.CellGain("bis", 11, 21801, res, { [11] = 990923 })
    tip = {}
    B.MarkTips(tip, marks)
    hover = plain(table.concat(tip, " | "))
    print("trace BiS hover (close call): " .. hover)
    check(not hover:find("990923", 1, true) and hover:find("Other options", 1, true), "a close call: never the worn item")
    check(B.WishNote(nil, true, "unreleased") == "Best in Slot (may not be in the game yet)", "the wishlist note")
end

-- A pair's figure once: its other slot says "with <slot>"; a round's figure says what it was measured against.
scenarios.sim_items_pair_figure = function()
    local ns = boot(16001)
    local B = ns.LootBis
    local res = { slots = { [11] = { item = 990931, pct = 2.0, err = 0.5, round = true },
        [12] = { item = 990932, with = 11, round = true } } }
    local t1, m1 = B.CellGain("bis", 11, 990931, res, {})
    local t2 = B.CellGain("bis", 12, 990932, res, {})
    check(plain(t1):find("2.0", 1, true) and not plain(t1):find("with", 1, true), "the figure on its first slot: " .. plain(t1))
    check(plain(t2) == "with Finger 1", "the other slot: " .. plain(t2))
    local tip = {}
    B.MarkTips(tip, m1)
    check(plain(table.concat(tip, "\n")):find(B.ROUND_HOVER, 1, true), "the hover says what it was measured against")
end

-- Loot's item takes the client's stats only as complete as the simulator's rule says; its data
-- arriving builds again what was built from the partial read.
scenarios.sim_items_loot_item_partial = function()
    local ns = boot(16001)
    local L = ns.Loot
    cacheByMock()
    MOCK.items[20116] = { equipLoc = "INVTYPE_FINGER", name = "Ring", stats = { ITEM_MOD_STAMINA_SHORT = 10 } }
    local gi = GetItemInfo
    GetItemInfo = function(id) if id == 20116 then return "Ring", "|Hitem:20116|h", 3, 60, 55 end end
    local it = L.Item(20116)
    check(it and it.statsSource == "game" and it.statsPartial == true, "a read without its attack power is partial")
    local k0 = ns.Data.Key({ "lootItems" })
    MOCK.items[20116].stats.ITEM_MOD_ATTACK_POWER_SHORT = 40
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 20116, true)
    check(ns.Data.Key({ "lootItems" }) ~= k0, "its data arriving changes what lists are built from")
    it = L.Item(20116)
    check(it and not it.statsPartial and it.stats and next(it.stats), "read again: complete")
    GetItemInfo = gi
end

-- A saved simulation measured with a partial read is not this item's figure once the item completes.
scenarios.sim_items_saved_partial_remeasured = function()
    local ns = forEverWarrior()
    local Sim, L = ns.Sim, ns.Loot
    cacheByMock()
    MOCK.items[20116] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 10 } }
    MOCK.tooltipLines[20116] = {}
    Sim.Invalidate()
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {},
        weights = { str = { w = 1, err = 0.01 }, ap = { w = 0.5, err = 0.01 }, sta = { w = 0.1, err = 0.01 } },
        gains = { { item = 20116, slot = 11, pct = 3.0, err = 0.2, dps = 15, flags = "partial" },
            { item = 20116, slot = 12, pct = 3.0, err = 0.2, dps = 15, flags = "partial" } } })
    ns.Data.Changed("lootSim")
    local g1 = L.Gain(20116)
    check(g1 ~= ns.UNKNOWN and g1.source == "simulator", "while still partial: the saved figure, marked")
    MOCK.items[20116].stats.ITEM_MOD_ATTACK_POWER_SHORT = 40
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 20116, true)
    local g2 = L.Gain(20116)
    check(g2 == ns.UNKNOWN or g2.source ~= "simulator", "complete: the partial simulation is not used ("
        .. tostring(g2 ~= ns.UNKNOWN and g2.source) .. ")")
end

-- Traces: a gain cell and roll-note line 2 of an item that may not be in the game yet, and line 2 of
-- one whose stats have not loaded yet.
scenarios.sim_items_unreleased_traces = function()
    local ns = forEverWarrior()
    local Sim, L = ns.Sim, ns.Loot
    cacheByMock()
    MOCK.equipped[11] = MOCK.ItemLink(990971, "Ring")
    MOCK.equipped[12] = MOCK.ItemLink(990971, "Ring")
    MOCK.items[990971] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 5 } }
    Sim.Invalidate()
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { str = { w = 1, err = 0.01 }, ap = { w = 0.5, err = 0.01 }, sta = { w = 0.1, err = 0.01 },
            hit = { w = 20, err = 0.1 }, crit = { w = 15, err = 0.1 } } })
    ns.Data.Changed("lootSim")
    Sim.EffectWhy(21803)
    MOCK.Tick(11)
    ns.Data.Changed("lootSim")
    local g = L.Gain(21803)
    check(g ~= ns.UNKNOWN and g.effectKind == "unreleased" and g.classic, "the gain: " .. tostring(g ~= ns.UNKNOWN and g.effectKind))
    local cell = L.GainCell and L.GainCell(21803)
    print("trace gain cell: " .. plain(cell and (cell.tag or cell.text) or "?") .. "  note: " .. plain(g.note or ""))
    local line2 = L.ROLL_TEXT[g.effectKind .. "NC"]
    print("trace roll-note line 2 (classic): " .. tostring(line2) .. "  mark: \194\177 ?")
    check(line2 == "may not be in the game yet" and #line2 <= 35, "line 2: " .. tostring(line2))
    -- Stats not loaded yet: the short form on line 2.
    MOCK.items[20116] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 10 } }
    MOCK.tooltipLines[20116] = {}
    local p = L.Gain(20116)
    local l2 = p ~= ns.UNKNOWN and L.ROLL_TEXT[(p.effectKind or "proc") .. "NC"]
    print("trace roll-note line 2 (partial): " .. tostring(l2))
    check(l2 == "its stats haven't loaded yet" and #l2 <= 35, "line 2 (partial): " .. tostring(l2))
end

-- Crossing the 10 s mark: a gain read of the item (cached with "Classic stats used") is read again
-- with the new reason; an item no gain read leaves the gains alone.
scenarios.sim_items_unreleased_regain = function()
    local ns = forEverWarrior()
    local Sim, L = ns.Sim, ns.Loot
    cacheByMock()
    Sim.Invalidate()
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { str = { w = 1, err = 0.01 }, ap = { w = 0.5, err = 0.01 }, sta = { w = 0.1, err = 0.01 },
            int = { w = 0.1, err = 0.01 } } })
    ns.Data.Changed("lootSim")
    local g1 = L.Gain(21803)
    check(g1 ~= ns.UNKNOWN and g1.effectKind == "classic", "first: Classic stats used (" .. tostring(g1 ~= ns.UNKNOWN and g1.effectKind) .. ")")
    local key1 = L.GainKey()
    MOCK.Tick(11)
    MOCK.RunTimers()
    check(L.GainKey() ~= key1, "the gains' generation moved")
    local g2 = L.Gain(21803)
    check(g2 ~= ns.UNKNOWN and g2.effectKind == "unreleased", "then: may not be in the game yet (" .. tostring(g2 ~= ns.UNKNOWN and g2.effectKind) .. ")")
    -- 21804, never read by a gain: its time running out moves nothing.
    MOCK.Tick(1)
    Sim.EffectWhy(21804)
    local key2 = L.GainKey()
    MOCK.Tick(11)
    MOCK.RunTimers()
    check(L.GainKey() == key2, "an item no gain read leaves the gains alone")
end

---------------------------------------------------------------------------
-- The second review: partial tooltips under own stats, no recursion, the worn item's partial read,
-- the sheet prediction's ratings, guessed spell ratings, reasons after arrival and drops, kept copies,
-- one read per reason
---------------------------------------------------------------------------
scenarios.sim_items_own_keys_partial_tooltip = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    -- 19323 (p23454 x:crit.sta.str): its stats as keys, its tooltip with the stat line but not yet the
    -- "Chance on hit" line.
    MOCK.items[19323] = { equipLoc = "INVTYPE_2HWEAPON", classID = 2, subclassID = 5,
        stats = { ITEM_MOD_STRENGTH_SHORT = 19, ITEM_MOD_STAMINA_SHORT = 15, ITEM_MOD_CRIT_RATING_SHORT = 14 } }
    MOCK.tooltipLines[19323] = { "Equip: Improves your chance to get a critical strike by 1%." }
    local e = Sim.ItemEffects(19323)
    check(e == "uncounted", "a partial tooltip under own stats is not complete: " .. tostring(e))
    -- The item drops: what the partial read said is not kept as its answer.
    MOCK.items[19323].uncached = true
    local after = Sim.ItemEffects(19323)
    check(after ~= "none", "after the drop: never a kept 'none' (" .. tostring(after) .. ")")
end

scenarios.sim_items_loot_item_no_recursion = function()
    local ns = boot(16001)
    local L = ns.Loot
    cacheByMock()
    MOCK.items[21803] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STAMINA_SHORT = 17, ITEM_MOD_INTELLECT_SHORT = 18 } }
    local gi = GetItemInfo
    GetItemInfo = function(id) if id == 21803 then return "Helm", "|Hitem:21803|h", 3, 60, 60 end end
    local item0, calls = L.Item, 0
    L.Item = function(...) calls = calls + 1 return item0(...) end
    local it = L.Item(21803)
    L.Item = item0
    GetItemInfo = gi
    check(it and it.loaded, "the item read")
    check(calls <= 3, "a loaded Classic-row item reads itself a few times at most: " .. calls)
end

scenarios.sim_items_worn_partial_marks_swap = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    -- You wear Master Dragonslayer's Ring read partly (no hit yet); the new ring is complete.
    MOCK.items[MDR] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 14, ITEM_MOD_ATTACK_POWER_SHORT = 48 } }
    MOCK.tooltipLines[MDR] = { "Equip: +48 Attack Power." }
    MOCK.items[RING_PLAIN] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 5 } }
    local s = setup(Sim, { items = { [11] = MDR } })
    local w = Sim.WithItem(s, RING_PLAIN, 11)
    check(w and tostring(w.gainFlags or ""):find("partial", 1, true), "the worn item's partial read marks the swap")
end

scenarios.sim_items_predict_ratings = function()
    local ns = boot(16001)
    local L, Sim = ns.Loot, ns.Sim
    local s = setup(Sim)
    local d = L.PredictDelta({ ITEM_MOD_CRIT_RATING_SHORT = 14, ITEM_MOD_HIT_RATING_SHORT = 10 }, s)
    check(d and approx(d.crit, 1, 1e-9) and approx(d.hit, 1, 1e-9),
        string.format("ratings through the simulator: crit %s, hit %s", tostring(d and d.crit), tostring(d and d.hit)))
end

scenarios.sim_items_spell_rating_marked = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[990981] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_CRIT_SPELL_RATING_SHORT = 14 } }
    MOCK.tooltipLines[990981] = {}
    check(Sim.EffectNotCounted(990981) == true and Sim.EffectWhy(990981) == "rating",
        "spell crit at a guessed scale: marked (" .. tostring(Sim.EffectWhy(990981)) .. ")")
    check(ns.Loot.ROLL_TEXT.ratingNC == "spell rating at an assumed rate" and #ns.Loot.ROLL_TEXT.ratingNC <= 35, "roll-note line 2")
    check(ns.Loot.RATING_GUESS.crit == "spell crit rating counted at an assumed rate"
        and ns.Loot.RATING_GUESS.hit == "spell hit rating counted at an assumed rate", "the note's words")
    -- The gain: the note names the stat converted, the mark is either way.
    local ns2 = forEverWarrior()
    local Sim2, L2 = ns2.Sim, ns2.Loot
    cacheByMock()
    Sim2.Invalidate()
    local fp, mv = Sim2.Fingerprint()
    Sim2.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { str = { w = 1, err = 0.01 }, scrit = { w = 5, err = 0.1 }, shit = { w = 5, err = 0.1 } } })
    ns2.Data.Changed("lootSim")
    MOCK.items[990982] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_CRIT_SPELL_RATING_SHORT = 14 } }
    MOCK.items[990983] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_HIT_SPELL_RATING_SHORT = 10 } }
    MOCK.tooltipLines[990982], MOCK.tooltipLines[990983] = {}, {}
    local gc, gh = L2.Gain(990982), L2.Gain(990983)
    check(gc ~= ns2.UNKNOWN and tostring(gc.note):find("spell crit rating counted at an assumed rate", 1, true),
        "crit: " .. tostring(gc ~= ns2.UNKNOWN and gc.note))
    check(gh ~= ns2.UNKNOWN and tostring(gh.note):find("spell hit rating counted at an assumed rate", 1, true),
        "hit: " .. tostring(gh ~= ns2.UNKNOWN and gh.note))
    local cell = L2.GainCell(990982)
    check(cell and tostring(cell.tag):find("\194\177?", 1, true), "the mark: " .. tostring(cell and cell.tag))
    check(L2.ROLL_TEXT[gc.effectKind .. "NC"] == "spell rating at an assumed rate", "line 2 for it")
end

scenarios.sim_items_unreleased_arrival_and_drop = function()
    local ns = forEverWarrior()
    local Sim, L = ns.Sim, ns.Loot
    cacheByMock()
    Sim.Invalidate()
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { str = { w = 1, err = 0.01 }, sta = { w = 0.1, err = 0.01 }, int = { w = 0.1, err = 0.01 } } })
    ns.Data.Changed("lootSim")
    Sim.EffectWhy(21803)
    MOCK.Tick(11)
    MOCK.RunTimers()
    local g1 = L.Gain(21803)
    check(g1 ~= ns.UNKNOWN and g1.effectKind == "unreleased", "stored: may not be in the game yet")
    -- Its data arrives after all: the stored gain is read again.
    local key = L.GainKey()
    MOCK.items[21803] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STAMINA_SHORT = 17, ITEM_MOD_INTELLECT_SHORT = 18 } }
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 21803, true)
    check(L.GainKey() ~= key, "the stored reason is read again")
    local g2 = L.Gain(21803)
    check(g2 ~= ns.UNKNOWN and g2.effectKind ~= "unreleased", "now loaded: " .. tostring(g2 ~= ns.UNKNOWN and g2.effectKind))
    -- It drops again: seen in the game, so Classic stats meanwhile, never "may not be in the game yet".
    MOCK.items[21803].uncached = true
    MOCK.Tick(11)
    MOCK.RunTimers()
    check(Sim.EffectWhy(21803) ~= "unreleased", "after a drop: " .. tostring(Sim.EffectWhy(21803)))
end

scenarios.sim_items_kept_read_copy = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[20116] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 10, ITEM_MOD_ATTACK_POWER_SHORT = 40 } }
    MOCK.tooltipLines[20116] = {}
    local st = Sim.ItemStats(20116)
    st.ap = 999
    MOCK.items[20116].uncached = true
    local kept = Sim.ItemStats(20116)
    check(kept and kept.ap == 40, "the kept read is a copy: " .. tostring(kept and kept.ap))
end

scenarios.sim_items_why_read_once = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    MOCK.items[20116] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 10, ITEM_MOD_ATTACK_POWER_SHORT = 40 } }
    MOCK.tooltipLines[20116] = {}
    local stats0, reads = Sim.ItemStats, 0
    Sim.ItemStats = function(...) reads = reads + 1 return stats0(...) end
    for _ = 1, 5 do Sim.EffectWhy(20116) end
    check(reads == 1, "one read for five reasons: " .. reads)
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 20116, true)
    Sim.EffectWhy(20116)
    Sim.ItemStats = stats0
    check(reads == 2, "read again once its data arrives: " .. reads)
end

scenarios.sim_items_request_only_existing = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    local asked = 0
    C_Item.RequestLoadItemDataByID = function() asked = asked + 1 end
    C_Item.DoesItemExistByID = function(id) return id ~= 21804 end
    Sim.EffectWhy(21804)
    check(asked == 0, "no load request for an id the client says does not exist")
    MOCK.Tick(1)
    Sim.EffectWhy(21803)
    check(asked == 1, "one for an id that exists")
    C_Item.DoesItemExistByID = nil
end

-- The search's status line, drawn: the percentage, " · ", the time left (never stray bytes).
scenarios.sim_items_bis_progress_text = function()
    local ns = boot(16001)
    local B = ns.LootBis
    local text = B.ProgressText({ running = true, label = "searching", progress = 0.62, eta = "about 4 min" })
    check(plain(text) == "searching  62% \194\183 about 4 min", "the line: [" .. plain(text) .. "]")
    check(not text:find("[%z\1-\8\11\12\14-\31]"), "no control bytes in the line")
    check(plain(B.ProgressText({ running = true, label = "searching", progress = 0.62 })) == "searching  62%", "no estimate yet")
end

---------------------------------------------------------------------------
-- The BiS review (SB5): a pick far ahead still checked (at the check's figure), a one-move round
-- checked, a pair's figure once (in a round and in the weapon check), the time left never short
---------------------------------------------------------------------------
local function gid(g) return g.combo and g.combo[1] and g.combo[1][1] or g.item end

-- A pick far ahead on the full run (10 +- 0.5): checked on fights of its own like any pick, shown at
-- the check's figure, not the full run's.
scenarios.sim_items_bis_clear_set_figure = function()
    local ns = boot(11509)
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991932] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 120 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
    local res, runs = runSearch(ns, base, { [1] = { 991932 } }, { short = 20, full = 60, seed = 3 }, function(phase, opts, r)
        if phase == "full" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 10, 0.5 end end
        if phase == "set" and opts.blocks then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 4, 1 end end
        if phase == "reopt" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = -5, 1 end end
    end)
    local e = res and res.slots[1]
    check(e and e.item == 991932 and not e.close and approx(e.pct, 4, 1e-9), "the pick at its check's figure: " .. tostring(e and e.pct))
    local checked = false
    for _, r in ipairs(runs) do if r.phase == "set" and r.blocks then checked = true end end
    check(checked, "the far-ahead pick got its set check")
end

-- A round's winner far ahead on the round's run (10 +- 0.5): checked like any move, taken at the
-- check's figure.
scenarios.sim_items_bis_clear_round_figure = function()
    local ns = boot(11509)
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991932] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 120 } }
    MOCK.items[991933] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 110 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
    local res, runs = runSearch(ns, base, { [1] = { 991932, 991933 } }, { short = 20, full = 60, seed = 3, leaders = 2 }, function(phase, opts, r)
        if phase == "full" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = gid(g) == 991932 and 2 or 1, 1 end end
        if phase == "set" and opts.blocks then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 4, 1 end end
        if phase == "reopt" and opts.seed == 3 then
            for _, g in ipairs(r.gains or {}) do
                if gid(g) == 991933 then g.pct, g.err = 10, 0.5 else g.pct, g.err = -5, 1 end
            end
        end
        if phase == "reopt" and opts.seed ~= 3 then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 6, 1 end end
    end)
    local verified = false
    for _, r in ipairs(runs) do if r.phase == "reopt" and r.seed ~= 3 then verified = true end end
    check(verified, "the round's far-ahead pick was checked")
    local e = res and res.slots[1]
    check(e and e.item == 991933 and approx(e.pct, 6, 1e-9), "taken at its check's figure: "
        .. tostring(e and e.item) .. " " .. tostring(e and e.pct))
end

-- A round of one move: its pick (3.5 errors up) gets its check like any other (here it fails it: the
-- set stays).
scenarios.sim_items_bis_one_move_floor = function()
    local ns = boot(11509)
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991932] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 120 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
    local res, runs = runSearch(ns, base, { [1] = { 991932 } }, { short = 20, full = 60, seed = 3 }, function(phase, opts, r)
        if phase == "full" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 2, 1 end end
        if phase == "set" and opts.blocks then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 4, 1 end end
        if phase == "reopt" and opts.seed == 3 then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 3.5, 1 end end
        if phase == "reopt" and opts.seed ~= 3 then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 0, 1 end end
    end)
    local verified = false
    for _, r in ipairs(runs) do if r.phase == "reopt" and r.seed ~= 3 then verified = true end end
    check(verified, "the one-move round's pick was checked")
    local e = res and res.slots[1]
    check(e and e.item == 991932, "it failed its check: the set stays (" .. tostring(e and e.item) .. ")")
end

-- A pair taken in a round: its figure once, on its first slot; the other says "with" it.
scenarios.sim_items_bis_round_pair_once = function()
    local ns = boot(11509)
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991932] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 120 } }
    MOCK.items[991933] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 110 } }
    MOCK.items[991951] = { equipLoc = "INVTYPE_HAND", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991952] = { equipLoc = "INVTYPE_HAND", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 120 } }
    MOCK.items[991953] = { equipLoc = "INVTYPE_HAND", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 110 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931, [10] = 991951 })
    local res = runSearch(ns, base, { [1] = { 991932, 991933 }, [10] = { 991952, 991953 } },
        { short = 20, full = 60, seed = 3, leaders = 2 }, function(phase, opts, r)
        if phase == "full" then
            for _, g in ipairs(r.gains or {}) do
                local id = gid(g)
                g.pct, g.err = (id == 991932 or id == 991952) and 2 or 1, 1
            end
        end
        if phase == "set" and opts.blocks then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 4, 1 end end
        if phase == "reopt" and opts.seed == 3 then
            for _, g in ipairs(r.gains or {}) do
                local id = gid(g)
                if id == 991933 then g.pct, g.err = 4, 1
                elseif id == 991953 then g.pct, g.err = 3.8, 1
                else g.pct, g.err = -5, 1 end
            end
        end
        if phase == "reopt" and opts.seed ~= 3 then
            for _, g in ipairs(r.gains or {}) do
                if g.combo and #g.combo == 2 then g.pct, g.err = 6, 1 else g.pct, g.err = 4, 1 end
            end
        end
    end)
    local h, d = res and res.slots[1], res and res.slots[10]
    check(h and h.item == 991933 and approx(h.pct, 6, 1e-9), "the pair's figure on its first slot: " .. tostring(h and h.pct))
    check(d and d.item == 991953 and d.with == 1 and d.pct == nil, "the other slot: with Head (" .. tostring(d and d.with) .. ", "
        .. tostring(d and d.pct) .. ")")
end

-- The weapon check: a main hand and an off hand changed together, the figure on the main hand once.
scenarios.sim_items_bis_weapon_pair_once = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.items[991960] = { classID = 2, subclassID = 7, equipLoc = "INVTYPE_WEAPON", stats = {} }
    MOCK.items[991961] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_HOLDABLE", stats = { ITEM_MOD_STRENGTH_SHORT = 1 } }
    MOCK.items[991962] = { classID = 2, subclassID = 7, equipLoc = "INVTYPE_WEAPON", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 40 } }
    MOCK.items[991963] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_HOLDABLE", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 30 } }
    local base = bisFixture(ns, { [16] = 991960, [17] = 991961 })
    base.mh = { min = 50, max = 80, speed = 2.6, kind = "1h", type = "sword", id = 991960 }
    local tips = C_TooltipInfo.GetItemByID
    C_TooltipInfo.GetItemByID = function(id)
        if id == 991960 or id == 991962 then return { lines = { { leftText = "Item " .. id }, { leftText = "50 - 80 Damage", rightText = "Speed 2.60" } } } end
        return tips(id)
    end
    local res = runSearch(ns, base, { [16] = { 991962 }, [17] = { 991963 } }, { short = 20, full = 60, seed = 3 }, function(phase, opts, r)
        if phase == "full" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 2, 1 end end
        if phase == "set" and opts.blocks then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 4, 1 end end
        if phase == "reopt" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = -5, 1 end end
    end)
    local mh, oh = res and res.slots[16], res and res.slots[17]
    check(mh and mh.item == 991962 and approx(mh.pct, 4, 1e-9), "the main hand: the pair's figure (" .. tostring(mh and mh.item) .. " "
        .. tostring(mh and mh.pct) .. ")")
    check(oh and oh.item == 991963 and oh.with == 16 and oh.pct == nil, "the off hand: with Main hand (" .. tostring(oh and oh.with)
        .. ", " .. tostring(oh and oh.pct) .. ")")
end

-- The progress never goes back: a round's pick and its check, and the next round, each a run of
-- their own (each starting at zero), move the bar on or hold it, never back.
scenarios.sim_items_bis_progress_monotone = function()
    local ns = boot(11509)
    local B = ns.LootBis
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991932] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 120 } }
    MOCK.items[991933] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 110 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
    local last, back, samples, phases = 0, nil, 0, {}
    local _, runs = runSearch(ns, base, { [1] = { 991932, 991933 } }, { short = 20, full = 60, seed = 3, leaders = 2 }, function(phase, opts, r)
        if phase == "full" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = gid(g) == 991932 and 2 or 1, 1 end end
        if phase == "set" and opts.blocks then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 4, 1 end end
        if phase == "reopt" and opts.seed == 3 then
            for _, g in ipairs(r.gains or {}) do
                if gid(g) == 991933 then g.pct, g.err = 10, 0.5 else g.pct, g.err = -5, 1 end
            end
        end
        if phase == "reopt" and opts.seed ~= 3 then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 5, 1 end end
    end, function()
        local st = B.State()
        if not st.running then return end
        samples = samples + 1
        phases[st.phase or "?"] = true
        if st.progress < last - 1e-12 and not back then back = string.format("%s: %.4f after %.4f", tostring(st.phase), st.progress, last) end
        last = math.max(last, st.progress)
        check(st.progress >= 0 and st.progress <= 1, "within the bar: " .. tostring(st.progress))
    end)
    local reopt = 0
    for _, r in ipairs(runs) do if r.phase == "reopt" then reopt = reopt + 1 end end
    check(reopt >= 3 and phases.reopt and phases.final, "a round's pick, its check and the next round ran: " .. reopt .. " runs")
    check(samples > 50, "read every frame: " .. samples)
    check(back == nil, "never backwards: " .. tostring(back))
end

-- The time left from the set check on: never less than the rounds still possible at the longest run.
scenarios.sim_items_bis_eta_bound = function()
    local ns = boot(11509)
    local B = ns.LootBis
    -- Fast early phases (a high rate), then a round that takes moves: 9 runs of 60 s may be left.
    local ctx = { phase = "reopt", rounds = 0, tune = { rounds = 4 }, longestRun = 60, runStartAt = 100 }
    B.EtaStep(ctx, 0.5, false, 0)
    local t = B.EtaStep(ctx, 0.9, false, 100)
    check(t == "about 9 min", "the rounds still possible: " .. tostring(t))
    check(B.EtaBound({ phase = "full", longestRun = 60 }) == nil, "before the set check: the rate alone")
    check(B.EtaBound({ phase = "final", longestRun = 60, runStartAt = 0 }, 20) == 40, "the final run: what is left of it")
end

---------------------------------------------------------------------------
-- The third review: every uncertain part said, the unknown one winning; the sweep's 10 s period
---------------------------------------------------------------------------
local function ratingCase(stats, lines)
    local ns = forEverWarrior()
    local Sim, L = ns.Sim, ns.Loot
    cacheByMock()
    Sim.Invalidate()
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { str = { w = 1, err = 0.01 }, scrit = { w = 5, err = 0.1 }, shit = { w = 5, err = 0.1 }, sp = { w = 0.2, err = 0.01 } } })
    ns.Data.Changed("lootSim")
    MOCK.items[990991] = { equipLoc = "INVTYPE_FINGER", stats = stats }
    MOCK.tooltipLines[990991] = lines or {}
    local g = L.Gain(990991)
    local cell = L.GainCell(990991)
    return ns, g, cell
end

scenarios.sim_items_reasons_healing_rating = function()
    local ns, g, cell = ratingCase({ ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_SPELL_HEALING_DONE_SHORT = 30, ITEM_MOD_CRIT_SPELL_RATING_SHORT = 14 })
    check(g ~= ns.UNKNOWN and g.effectKind == "rating", "the unknown part wins: " .. tostring(g ~= ns.UNKNOWN and g.effectKind))
    check(tostring(cell.tag):find("\194\177?", 1, true), "either way: " .. tostring(cell.tag))
    check(tostring(g.note):find("spell crit rating counted at an assumed rate", 1, true)
        and tostring(g.note):find("its healing bonus counted as 1/3 spell damage", 1, true), "both notes: " .. tostring(g.note))
    check(ns.Loot.PartsLine(g) == "spell rating at an assumed rate", "line 2: " .. tostring(ns.Loot.PartsLine(g)))
end

scenarios.sim_items_reasons_proc_rating = function()
    local ns, g, cell = ratingCase({ ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_CRIT_SPELL_RATING_SHORT = 14 },
        { "Chance on hit: Blasts the enemy for 50 Fire damage." })
    check(g ~= ns.UNKNOWN and g.effectKind == "rating" and g.parts and g.parts[2] == "proc", "both parts: "
        .. tostring(g ~= ns.UNKNOWN and g.effectKind))
    check(tostring(cell.tag):find("\194\177?", 1, true), "either way: " .. tostring(cell.tag))
    check(tostring(g.note):find("its proc is not counted", 1, true), "the proc named too: " .. tostring(g.note))
    local line = ns.Loot.PartsLine(g)
    check(line == "spell rating at an assumed rate +1" and #line <= 35, "line 2, the most uncertain and a count: " .. line)
end

scenarios.sim_items_reasons_healing_proc_rating = function()
    -- Spell hit rating is on the measured hit scale (stats.hitRatingPerPct); spell crit is the guessed one.
    local ns, g, cell = ratingCase({ ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_SPELL_HEALING_DONE_SHORT = 30, ITEM_MOD_CRIT_SPELL_RATING_SHORT = 14 },
        { "Chance on hit: Blasts the enemy for 50 Fire damage." })
    check(g ~= ns.UNKNOWN and g.effectKind == "rating" and g.parts and g.parts[2] == "proc", "rating first, the proc after")
    check(tostring(cell.tag):find("\194\177?", 1, true), "either way: " .. tostring(cell.tag))
    check(tostring(g.note):find("spell crit rating counted at an assumed rate", 1, true)
        and tostring(g.note):find("its proc is not counted", 1, true)
        and tostring(g.note):find("its healing bonus counted as 1/3 spell damage", 1, true), "every part in the note: " .. tostring(g.note))
    check(ns.Loot.PartsLine(g) == "spell rating at an assumed rate +1", "line 2: " .. ns.Loot.PartsLine(g))
end

-- The sweep of items that may not be in the game yet: one every 10 s, never every frame.
scenarios.sim_items_unreleased_sweep_period = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    cacheByMock()
    local delays = {}
    local after0 = ns.After
    ns.After = function(d, fn) delays[#delays + 1] = d return after0(d, fn) end
    Sim.EffectWhy(21803)
    check(#delays == 1, "a sweep was scheduled: " .. #delays)
    -- A second item while one sweep is pending: no second sweep (the mock fires timers on the next
    -- Tick whatever their delay, so the period is read from the delay asked for).
    Sim.EffectWhy(21803)
    check(#delays == 1, "one sweep at a time: " .. #delays)
    MOCK.Tick(1)
    Sim.EffectWhy(21804)
    MOCK.RunTimers()
    ns.After = after0
    for _, d in ipairs(delays) do check(d == Sim.UNRELEASED_SECONDS, "every sweep 10 s apart: " .. tostring(d)) end
end

---------------------------------------------------------------------------
-- Uneven fights (many slightly up, a rare big loss): no rule of their own, the check on fights of
-- its own is what every pick gets
---------------------------------------------------------------------------
scenarios.sim_items_bis_skewed_rule = function()
    local ns = boot(11509)
    local B = ns.LootBis
    check(B.Skewed == nil and B.SKEW_SHARE == nil, "no evenness rule: no pick skips its check, so none is needed")
end

-- Seeded draws of a paired fight gain (percent of DPS): N(mean, sd), and with chance `rare` a fight
-- at `loss` instead. Stats: the mean and its standard error over n fights.
local function GainDraws(seed)
    local x = seed
    local function U() x = (x * 16807) % 2147483647 return x / 2147483647 end
    local function N() return math.sqrt(-2 * math.log(U())) * math.cos(2 * math.pi * U()) end
    return function(n, mean, sd, rare, loss)
        local s, ss = 0, 0
        for _ = 1, n do
            local d = (rare and U() < rare) and loss or (mean + sd * N())
            s, ss = s + d, ss + d * d
        end
        local m = s / n
        return m, math.sqrt(math.max(0, (ss - n * m * m) / (n - 1)) / n)
    end
end
-- The Auditor's shape: 29 fights in 30 at +0.1 +- 0.05, one at -3.5 (a true mean of -0.02: a loser).
local RARE_MEAN, RARE_SD, RARE_P, RARE_LOSS = 0.1, 0.05, 1 / 30, -3.5

-- The check alone on that shape: the verdict a check of n fights gives the loser, many times.
-- A check whose fights all miss the rare loss sees a clean +0.1 far past its error: "take". That is
-- (29/30)^n of checks: 0.36 at 30 fights, 0.13 at 60, 0.001 at 200; on longer checks a single loss
-- no longer sinks it either. Measured (seed 12345, 10000 checks each): 0.3635, 0.1298, 0.0087;
-- bounds 0.40, 0.16, 0.02.
scenarios.sim_items_bis_skewed_rare_loss = function()
    local ns = boot(11509)
    local B = ns.LootBis
    local Draw = GainDraws(12345)
    local T = 10000
    local BOUND = { [30] = 0.40, [60] = 0.16, [200] = 0.02 }
    for _, n in ipairs({ 30, 60, 200 }) do
        local take = 0
        for _ = 1, T do
            local m, e = Draw(n, RARE_MEAN, RARE_SD, RARE_P, RARE_LOSS)
            if B.CheckVerdict(m, e) == "take" then take = take + 1 end
        end
        local rate, want = take / T, (1 - RARE_P) ^ n
        print(string.format("trace rare-loss check, %d fights, %d trials: firm %.4f (no loss in the check: %.4f)", n, T, rate, want))
        check(rate > want - 4 * math.sqrt(want * (1 - want) / T) - 1e-3,
            string.format("%d fights: firm %.4f, at least the chance of no loss in the check (%.4f)", n, rate, want))
        check(rate < BOUND[n], string.format("%d fights: firm %.4f (bound %.2f)", n, rate, BOUND[n]))
    end
end

-- End to end: whole searches where the simulator's paired figures are seeded draws of the shape,
-- the loser the only candidate against what you wear (each run its own draws, the run's own fight
-- count; a round's move back to what you wear draws the negated shape). The search keeps the loser
-- firm when a run's figure picks it (the set phase, or a round putting it back after its set check
-- sent it back) and that pick's own check then misses the rare loss (no loss in a 60-fight check:
-- 0.13). Measured (60 fights a run, 300 searches, seed 4242): the loser firm in 0.0733 of searches,
-- never a close call, checked in 0.4033 of them (0.18 of the checked ones end firm); bound 0.12
-- (the measured rate plus three standard errors of 300 searches).
-- With ordinary spread (+0.5 +- 0.5 a fight, no rare loss) a real winner is kept firm every time.
local function RateSearches(ns, T, seed, mean, sd, rare, loss)
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991932] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 3 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
    local Draw = GainDraws(seed)
    local firm, close, picked = 0, 0, 0
    for t = 1, T do
        local res, runs = runSearch(ns, base, { [1] = { 991932 } }, { short = 20, full = 60, seed = t }, function(phase, opts, r)
            if phase ~= "full" and phase ~= "set" and phase ~= "reopt" then return end
            for _, g in ipairs(r.gains or {}) do
                local id, n = gid(g), opts.fights or 60
                if id == 991932 then g.pct, g.err = Draw(n, mean, sd, rare, loss)
                elseif id == 991931 then
                    local m, e = Draw(n, mean, sd, rare, loss)
                    g.pct, g.err = -m, e
                else g.pct, g.err = -5, 1 end
            end
        end)
        local any = false
        for _, r in ipairs(runs) do if r.phase == "set" and r.blocks then any = true end end
        if any then picked = picked + 1 end
        local e = res and res.slots[1]
        if e and e.item == 991932 then
            if e.close then close = close + 1 else firm = firm + 1 end
        end
    end
    return firm / T, close / T, picked / T, firm
end
scenarios.sim_items_bis_rare_loss_rate = function()
    local ns = boot(11509)
    local T = 300
    local rate, closeRate, pickRate, firm = RateSearches(ns, T, 4242, RARE_MEAN, RARE_SD, RARE_P, RARE_LOSS)
    print(string.format("trace rare-loss searches, %d: the loser firm %.4f, close %.4f, checked %.4f (firm of checked %.3f)", T,
        rate, closeRate, pickRate, pickRate > 0 and rate / pickRate or 0))
    -- Every pick is checked: the loser can end firm only through a check of its own.
    check(pickRate > 0.25 and pickRate < 0.55, string.format("the loser picked (and checked) in %.3f of searches", pickRate))
    check(firm > 0, "the shape does fool some checks (the rate is measured, not zero by construction)")
    check(rate < 0.12, string.format("the loser firm in %.4f of searches (bound 0.12)", rate))
end
scenarios.sim_items_bis_ordinary_spread_rate = function()
    local ns = boot(11509)
    local T = 60
    local rate, closeRate, pickRate = RateSearches(ns, T, 777, 0.5, 0.5)
    print(string.format("trace ordinary-spread searches, %d: the winner firm %.4f, close %.4f, checked %.4f", T, rate, closeRate, pickRate))
    check(pickRate == 1 and rate == 1, string.format("a clear winner is checked and kept firm every time: %.3f / %.3f", pickRate, rate))
end

-- End to end: a pick far ahead on the main run but with one bad fight gets its set check (as every pick does).
scenarios.sim_items_bis_skewed_checked = function()
    local ns = boot(11509)
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991932] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 120 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
    local res, runs = runSearch(ns, base, { [1] = { 991932 } }, { short = 20, full = 60, seed = 3 }, function(phase, opts, r)
        if phase == "full" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 10, 0.5 end end
        if phase == "set" and opts.blocks then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 4, 1 end end
        if phase == "reopt" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = -5, 1 end end
    end)
    local checked = false
    for _, r in ipairs(runs) do if r.phase == "set" and r.blocks then checked = true end end
    check(checked, "the pick is checked on fights of its own")
    local e = res and res.slots[1]
    check(e and e.item == 991932 and approx(e.pct, 4, 1e-9), "its figure is the check's: " .. tostring(e and e.pct))
end

-- The simulator's gains carry the figure and its error only: no halves or worst fight are kept
-- (nothing reads them now that every pick is checked).
scenarios.sim_items_bis_gain_low = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991934] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 600 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
    local res = Sim.Execute(base, { items = { { 991934, 1 } }, fights = 30, minFights = 30, seed = 3 })
    local g = res and res.gains and res.gains[1]
    check(g and type(g.pct) == "number" and type(g.err) == "number" and g.pct > 0, "a figure and its error: " .. tostring(g and g.pct))
    check(g and g.halves == nil and g.low == nil, "no halves, no worst fight")
end

-- A gain's notes joined: "  ·  " between them (never stray bytes).
scenarios.sim_items_flag_notes_separator = function()
    local ns = boot(16001)
    local text = ns.SimSets.FlagNotes("b3;c4x")
    check(text == "breaks your 3-piece bonus  \194\183  completes your 4-piece bonus (effect not counted)", "the notes: [" .. text .. "]")
    check(not text:find("[%z\1-\8\11\12\14-\31]"), "no control bytes in the notes")
end

-- A round's winner far ahead on its run: checked on fights of its own (as every move is), at the check's figure.
scenarios.sim_items_bis_skewed_round_checked = function()
    local ns = boot(11509)
    MOCK.items[991931] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[991932] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 120 } }
    MOCK.items[991933] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 110 } }
    local base = bisFixture(ns, { [16] = 991900, [1] = 991931 })
    local res, runs = runSearch(ns, base, { [1] = { 991932, 991933 } }, { short = 20, full = 60, seed = 3, leaders = 2 }, function(phase, opts, r)
        if phase == "full" then for _, g in ipairs(r.gains or {}) do g.pct, g.err = gid(g) == 991932 and 2 or 1, 1 end end
        if phase == "set" and opts.blocks then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 4, 1 end end
        if phase == "reopt" and opts.seed == 3 then
            for _, g in ipairs(r.gains or {}) do
                if gid(g) == 991933 then g.pct, g.err = 10, 0.5 else g.pct, g.err = -5, 1 end
            end
        end
        if phase == "reopt" and opts.seed ~= 3 then for _, g in ipairs(r.gains or {}) do g.pct, g.err = 5, 1 end end
    end)
    local verified = false
    for _, r in ipairs(runs) do if r.phase == "reopt" and r.seed ~= 3 then verified = true end end
    check(verified, "the round's pick was checked")
    local e = res and res.slots[1]
    check(e and e.item == 991933 and approx(e.pct, 5, 1e-9), "taken at the check's figure: " .. tostring(e and e.item) .. " "
        .. tostring(e and e.pct))
end
