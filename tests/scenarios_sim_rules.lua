-- The simulator's rule profile (Sim.Rules): the value and tag of each rule per
-- client, the rage per white hit on both clients (Era from damage, Forever from
-- the weapon's speed with x2 on a crit, never both), a "naive x2" mutant that
-- the rage checks catch, and "depends on an unconfirmed rule" carried to a
-- run's result, with the gain evaluated at both ends of a ranged constant.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return a ~= nil and b ~= nil and math.abs(a - b) <= tol end

local function weaponTooltips(list)
    C_TooltipInfo = { GetItemByID = function(id)
        local w = list[id]
        if not w then return { lines = {} } end
        return { lines = { { leftText = w[1] .. " - " .. w[2] .. " Damage", rightText = string.format("Speed %.2f", w[3]) } } }
    end }
end

-- A level `level` warrior from plain fields; talents: rank per key.
local function warrior(Sim, level, spec, weapons, stats, target, talents, extra)
    local c = Sim.ClientData()
    local tv = {}
    for key, rank in pairs(talents) do
        local t = c.talents.WARRIOR[key]
        tv[key] = t and Sim.TalentValue("WARRIOR", key, t, rank) or 0
    end
    local s = { class = "WARRIOR", level = level, spec = spec, model = Sim.ModelFor("WARRIOR"), talents = talents, tv = tv,
        spells = Sim.ReadSpells("WARRIOR", level), classStats = { apPerStr = 2, apPerAgi = 0, agiPerCrit60 = 20 },
        agiPerCrit = 20 * level / 60, stats = stats, target = { level = target }, length = 180,
        items = { [16] = 1, [17] = weapons.oh and 2 or nil } }
    s.mh, s.oh = weapons.mh, weapons.oh
    for k, v in pairs(extra or {}) do s[k] = v end
    return Sim.BuildSetup(s)
end

-- No talent that adds rage or rolls on a hit (Unbridled Wrath, Flurry, Deep Wounds, Sword Specialization).
local PLAIN = { mortalStrike = 1, dualWieldSpec = 5 }
local ARMS = { mortalStrike = 1, impale = 2, twoHandSpec = 3, deepWounds = 3, impHeroicStrike = 3, angerManagement = 1,
    impOverpower = 2, impSlam = 2 }

-- The rage one white outcome gives (the model's own hook on a fresh fight state).
local function RageOf(Sim, setup, hand, outcome, dmg, yellow)
    local plan = Sim.Prepare(setup, "ms_ww")
    local f = { p = plan.model, plan = plan, setup = setup, rage = 0, t = 0, r = {}, flurry = 0, flurryGen = 0, hasteMul = 1 }
    setup.model.OnWeaponHit(f, hand, outcome, dmg, yellow)
    return f.rage
end

-- The worked rage figures (level 60 vs 63, 1400 AP; 3731 armor). Returns the failures (a list).
local function RageChecks(ns)
    local Sim = ns.Sim
    local HIT, CRIT, GLANCE, DODGE = Sim.HIT, Sim.CRIT, Sim.GLANCE, Sim.DODGE
    local fails = {}
    local function want(got, value, what)
        if not approx(got, value, 0.006) then fails[#fails + 1] = string.format("%s: %.3f, want %.2f", what, got or -1, value) end
    end
    local st = function() return { ap = 1400, crit = 22, hit = 6, str = 400, agi = 200 } end
    local two = warrior(Sim, 60, "arms", { mh = { min = 200, max = 300, speed = 3.4, kind = "2h", type = "axe" } }, st(), 63, PLAIN)
    local oneW = { min = 110, max = 205, speed = 1.8, kind = "1h", type = "axe" }
    local dw = warrior(Sim, 60, "fury", { mh = oneW, oh = { min = 110, max = 205, speed = 1.8, kind = "1h", type = "axe" } }, st(), 63, PLAIN)
    local red = Sim.ArmorReduction(3731, 60)
    -- Damage of an average landed hit (what the engine hands the hook).
    local d2 = (250 + 1400 / 14 * 3.4) * (1 - red)
    local d1 = (157.5 + 1400 / 14 * 1.8) * (1 - red)
    local dOH = d1 * 0.5 * 1.25
    if ns.IS_FOREVER then
        want(RageOf(Sim, two, "mh", HIT, d2), 15.30, "2H hit")
        want(RageOf(Sim, two, "mh", CRIT, 2 * d2), 30.60, "2H crit")
        want(RageOf(Sim, two, "mh", HIT, 10 * d2), 15.30, "2H hit, any damage")
        want(RageOf(Sim, dw, "mh", HIT, d1), 6.23, "MH hit")
        want(RageOf(Sim, dw, "mh", CRIT, 2 * d1), 12.46, "MH crit")
        want(RageOf(Sim, dw, "oh", HIT, dOH), 3.11, "OH hit")
        want(RageOf(Sim, dw, "oh", CRIT, 2 * dOH), 6.23, "OH crit")
        want(RageOf(Sim, two, "mh", GLANCE, d2 * 0.65), 15.30, "glancing: full rage")
    else
        want(RageOf(Sim, two, "mh", HIT, d2), 11.43, "2H hit")
        want(RageOf(Sim, two, "mh", CRIT, 2 * d2), 22.87, "2H crit")
        want(RageOf(Sim, dw, "mh", HIT, d1), 6.54, "MH hit")
        want(RageOf(Sim, dw, "mh", CRIT, 2 * d1), 13.08, "MH crit")
        want(RageOf(Sim, dw, "oh", HIT, dOH), 4.09, "OH hit")
    end
    want(RageOf(Sim, two, "mh", DODGE, 0), 0, "dodged: no rage")
    want(RageOf(Sim, two, "mh", HIT, d2, true), 0, "a special attack's hit (Heroic Strike): no rage")
    return fails
end

---------------------------------------------------------------------------
-- The table: values and tags per client, ranges, hit / crit from item keys
---------------------------------------------------------------------------
scenarios.sim_rules_table = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local R = ns.Sim.Rules
        local F = ns.IS_FOREVER
        check(R and R.Get and R.Range and R.Unconfirmed and R.AtEnds and R.Pin, "Sim.Rules exists")
        -- Every entry: a known tag, a [VERIFY] note when not confirmed, a range around its value.
        for name, r in pairs(R.ENTRIES) do
            check(r.family, name .. ": a family")
            for _, client in ipairs({ "era", "forever" }) do
                local s = r[client]
                if s then
                    check(R.TAGS[s.tag], name .. " " .. client .. ": a known tag")
                    check(s.src and s.src ~= "", name .. " " .. client .. ": a source")
                    check(s.tag == "confirmed" or (s.verify and s.verify ~= ""), name .. " " .. client .. ": [VERIFY] note")
                    if s.lo ~= nil and type(s.v) == "number" then
                        check(s.lo <= s.v and s.v <= s.hi, name .. " " .. client .. ": value inside its range")
                    elseif s.lo ~= nil and type(s.v) == "string" then
                        check(type(s.lo) == "string" and type(s.hi) == "string", name .. " " .. client .. ": named ends")
                    elseif s.lo ~= nil then
                        check(type(s.lo) == "table" and type(s.hi) == "table" and #s.lo == #s.v and #s.hi == #s.v,
                            name .. " " .. client .. ": a per-rank range")
                    end
                end
            end
        end
        local v, tag = R.Get("rage.white.model")
        check(v == (F and "speed" or "damage") and tag == "confirmed", "white rage model per client: " .. tostring(v))
        v, tag = R.Get("rage.white.critMul")
        check(v == (F and 2 or 1) and tag == "confirmed", "crit rage factor per client: " .. tostring(v))
        if F then
            local best, lo, hi = R.Range("rage.white.k2h")
            check(best == 4.5 and lo == 3.46 and hi == 4.5 and R.Tag("rage.white.k2h") == "guide", "2H rage factor 4.5 (3.46 .. 4.5), guide")
            check(R.Get("rage.white.kMH") == 3.46 and R.Get("rage.white.kOH") == 1.73, "1H factors 3.46 / 1.73")
            check(R.Get("rage.white.ohSpecBonus") == false, "no Dual Wield Specialization on rage")
            check(R.Get("stats.unifiedHit") == true and R.Tag("stats.unifiedHit") == "confirmed", "one hit stat, confirmed")
            check(R.Get("stats.unifiedCrit") == false and R.Tag("stats.unifiedCrit") == "confirmed", "crit stays apart (the client's getters)")
            check(R.Get("stats.hitRatingPerPct") == 10 and R.Tag("stats.hitRatingPerPct") == "confirmed", "10 hit rating a percent")
            check(R.Get("table.armorConstant60") == 5500 and R.Tag("table.armorConstant60") == "confirmed", "armor formula confirmed")
            -- Stated for Forever, not applied yet: marked, never range-evaluated (pinning changes nothing).
            check(R.Get("dot.canCrit") == true and not R.Applied("dot.canCrit") and not R.Ranged("dot.critMul")
                and R.Tag("dot.critMul") ~= "confirmed", "DoTs crit: not applied, so not ranged")
            check(not R.Applied("poison.deadlyAP") and not R.Ranged("poison.deadlyAP") and R.Tag("poison.deadlyAP") ~= "confirmed",
                "Deadly Poison AP: not applied")
            check(R.Tag("poison.dotCanCrit") == "guide" and not R.Applied("poison.dotCanCrit"), "poison tick crits: guide, not applied")
            local _, un = R.Unconfirmed({ "dot.canCrit", "rage.white.critMul" })
            check(#un == 1 and un[1] == "dot.canCrit", "a confirmed rule not applied is marked; an applied one is not")
            check(R.Ranged("table.hitSuppression") and not R.Ranged("table.hitCapBoss"), "the hit cap follows the suppression's range")
            check(R.Width("rage.white.kMH") < 0.02 and R.Width("rage.white.k2h") > 0.2, "widths: main hand narrow, two-hand wide")
            check(R.Get("judgement.consumesSeal") == false, "seals stay after Judgement")
            check(R.Get("racial.orcCrit") == 0 and R.Get("racial.humanCrit") == 1 and R.Get("racial.dwarfHit") == 1, "racials")
            local best, lo, hi = R.Range("rogue.lethality")
            check(best[2] == 20 and lo[2] == 12 and hi[2] == 20 and R.Tag("rogue.lethality") ~= "confirmed",
                "Lethality 10 / 20, the other reading 6 / 12, [VERIFY]")
        else
            check(R.Get("rage.white.k2h") == nil and R.Get("rage.white.perDamage") == 7.5, "Era: damage formula, no speed factor")
            check(R.Get("stats.unifiedHit") == false and R.Get("dot.canCrit") == false and R.Get("judgement.consumesSeal") == true, "Era rules")
            check(R.Get("poison.deadlyAP") == 0, "Era poisons: no attack power")
        end
        -- Explicit client.
        check(R.Get("rage.white.model", "era") == "damage" and R.Get("rage.white.model", "forever") == "speed", "explicit client")
        -- Hit / crit an item gives: a fire mage reads its item's "hit" on Forever.
        local h, sh, c, sc = R.HitCrit({ hit = 2 })
        check(h == 2 and sh == (F and 2 or 0) and c == 0 and sc == 0, "item hit -> spell hit on Forever only")
        h, sh, c, sc = R.HitCrit({ crit = 1, scrit = 1, hit = 1, shit = 1 })
        check(h == 1 and sh == 1 and c == 1 and sc == 1, "both hit keys count once; crit keys each its own")
        h, sh, c, sc = R.HitCrit({ crit = 1 })
        check(c == 1 and sc == 0, "an item's crit is melee crit only")
        -- The short keys are percents; only the raw rating keys (Forever's GetItemStats) are ratings.
        h, sh = R.HitCrit({ hitRating = 10 }, nil, true)
        check(h == (F and 1 or 10) and sh == (F and 1 or 0), "an item's hit rating: 10 a percent on Forever")
        h = R.HitCrit({ hit = 1 }, nil, true)
        check(h == 1, "an item's +1 % hit (a tooltip's, a row's): 1 %")
        h, sh = R.HitCrit({ shit = 3 })
        check(h == (F and 3 or 0) and sh == 3, "spell hit key -> melee hit on Forever only")
        -- Pin: the next value read; undone.
        local undo = R.Pin("rage.white.critMul", 7)
        check(R.Get("rage.white.critMul") == 7, "pinned")
        undo()
        check(R.Get("rage.white.critMul") == (F and 2 or 1), "unpinned")
        -- AtEnds: a sign that flips, a ranking that flips.
        if F then
            local e = R.AtEnds("rage.white.k2h", function() return R.Get("rage.white.k2h") - 4 end)
            check(e.flips and e.low < 0 and e.high > 0, "a sign flip between 3.46 and 4.5")
            e = R.AtEnds("rage.white.k2h", function() local k = R.Get("rage.white.k2h") return { k, 4 } end)
            check(e.flips, "a ranking flip between the ends")
            e = R.AtEnds("rage.white.k2h", function() return R.Get("rage.white.k2h") end)
            check(not e.flips and e.low == 3.46 and e.high == 4.5, "no flip: both ends positive")
        end
    end
end

---------------------------------------------------------------------------
-- Rage per white hit (the worked figures), and the "naive x2" mutant
---------------------------------------------------------------------------
scenarios.sim_rules_rage = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local fails = RageChecks(ns)
        check(#fails == 0, (ns.IS_FOREVER and "Forever" or "Era") .. " rage per hit: " .. table.concat(fails, "; "))
        -- Mutant: a separate x2 on a crit on top of the damage formula (Era), or the damage
        -- formula kept on Forever with the x2 added. The same checks must fail.
        local R = ns.Sim.Rules
        local undo1 = R.Pin("rage.white.critMul", 2)
        local undo2 = ns.IS_FOREVER and R.Pin("rage.white.model", "damage") or function() end
        local undo3 = ns.IS_FOREVER and R.Pin("rage.white.perDamage", 7.5) or function() end
        local mutant = RageChecks(ns)
        undo1() undo2() undo3()
        check(#mutant > 0, "the naive x2 mutant is caught: " .. table.concat(mutant, "; "))
        if not ns.IS_FOREVER then
            check(table.concat(mutant, ";"):find("2H crit: 45.7", 1, true), "Era mutant: 4x a hit's rage on a crit (" .. table.concat(mutant, "; ") .. ")")
        end
        check(#RageChecks(ns) == 0, "pins undone")
    end
end

---------------------------------------------------------------------------
-- "Depends on an unconfirmed rule": the plan, the result, the range ends
---------------------------------------------------------------------------
-- Forever, level 60 Arms vs 63: a 3.8 s two-hander against a 3.3 s one with 8 % more DPS.
-- Rage per swing x speed favours the slow weapon: the swap is a gain with the factor 4.5 and a
-- loss with 3.46, so the gain's sign depends on the unconfirmed constant.
scenarios.sim_rules_depends = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local Sim = ns.Sim
        local F = ns.IS_FOREVER
        MOCK.units.player.level = 60
        MOCK.class = "WARRIOR"
        MOCK.items[990801] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
        MOCK.items[990802] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
        weaponTooltips({ [990801] = { 225, 338, 3.8 }, [990802] = { 212, 316, 3.3 } })
        local s = warrior(Sim, 60, "arms", { mh = { min = 225, max = 338, speed = 3.8, kind = "2h", type = "axe" } },
            { ap = 1400, crit = 22, hit = 6, str = 400, agi = 200 }, 63, ARMS, { items = { [16] = 990801 } })
        local plan = Sim.Prepare(s, "ms_ww")
        local dep, names, fams = Sim.Rules.Unconfirmed(plan)
        if F then
            check(dep and fams.rage and #Sim.Rules.RangedOf(plan) >= 1, "Forever warrior: depends on an unconfirmed rage rule (" .. table.concat(names, ",") .. ")")
            local found
            for _, n in ipairs(Sim.Rules.RangedOf(plan)) do if n == "rage.white.k2h" then found = true end end
            check(found, "the two-hand factor is the ranged one")
        else
            check(not fams.rage and #Sim.Rules.RangedOf(plan) == 0,
                "Era warrior: its rage rules are confirmed, nothing ranged (" .. table.concat(names, ",") .. ")")
        end
        -- Ranges are on by default (no opts.ranges).
        local res = Sim.Execute(s, { fights = 200, minFights = 200, seed = 17, variant = "ms_ww",
            items = { { 990802, 16 } } })
        local g = res and res.gains[1]
        check(g and g.pct, "the swap ran: " .. tostring(g and g.why))
        if F then
            check(res.rules and res.rules.families.rage, "the result names the rage family")
            check(g.rules and g.rules.families.rage, "the gain names the rage family")
            local r = g.range and g.range["rage.white.k2h"]
            check(r and r.high > 0 and r.low < 0, string.format("gain +%.2f%% at 4.5, %.2f%% at 3.46 (best %.2f%%)",
                r and r.high or 0, r and r.low or 0, g.pct))
            check(g.rangeFlips and g.rangeFlips["rage.white.k2h"], "the sign depends on the constant")
            check(approx(r.high, g.pct, 1e-9), "the high end is the best value's run")
        else
            check(not (res.rules and res.rules.families.rage) and g.range == nil and g.rangeFlips == nil, "Era: no rage mark, no range runs")
        end
    end
end

---------------------------------------------------------------------------
-- The marks reach what the player sees: saved with the gain, read back by Sim.Gain, shown by
-- Loot ("±?" and the note for a flip; a gain that only rests on such rules is shown as it is,
-- with the rules' names). The flipping swap (Forever 3.8 -> 3.3 s) and a ring that does not flip.
---------------------------------------------------------------------------
local RING = 990803
local function cellOf(ns, g, id)
    local L = ns.Loot
    local notes = {}
    L.RuleMarks(g, notes)
    local orig = L.Gain
    L.Gain = function() return g end
    local cell = L.GainCell(id)
    L.Gain = orig
    return cell, notes
end

scenarios.sim_rules_marks_shown = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    MOCK.units.player.level = 60
    MOCK.class = "WARRIOR"
    MOCK.items[990801] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    MOCK.items[990802] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    MOCK.items[RING] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    weaponTooltips({ [990801] = { 225, 338, 3.8 }, [990802] = { 212, 316, 3.3 } })
    local s = warrior(Sim, 60, "arms", { mh = { min = 225, max = 338, speed = 3.8, kind = "2h", type = "axe" } },
        { ap = 1400, crit = 22, hit = 6, str = 400, agi = 200 }, 63, ARMS, { items = { [16] = 990801 } })
    s.fp = "fp-rules-marks"
    local res = Sim.Execute(s, { fights = 200, minFights = 200, seed = 17, variant = "ms_ww",
        items = { { 990802, 16 }, { RING, 11 } } })
    local swap, ring
    for _, g in ipairs(res.gains) do
        if g.item == 990802 then swap = g elseif g.item == RING then ring = g end
    end
    check(swap and swap.rangeFlips and swap.rangeFlips["rage.white.k2h"], "by default: the weapon swap flips between 3.46 and 4.5")
    check(ring and ring.pct and ring.pct > 0 and ring.rules and not ring.rangeFlips,
        string.format("the ring: a gain (%.2f%%) resting on unconfirmed rules, no flip", ring and ring.pct or 0))
    -- A clear gain (far from zero and from the slot's other items) skips the range pass.
    check(ring.range == nil, "the ring is clear: no range pass for it")
    check(swap.range and swap.range["rage.white.k2h"], "the swap near zero got one")
    Sim.Save(res)
    local mv = res.model
    local gs = Sim.Gain(990802, 16, s.fp, mv)
    check(gs and gs.ruleFlips and gs.ruleFlips[1] == "rage.white.k2h", "saved and read back with its flip")
    local cell, notes = cellOf(ns, gs, 990802)
    check(cell.tag:find("\194\177?", 1, true) and gs.ruleFlip, "the list cell marks it partly unknown: " .. tostring(cell.tag))
    check(notes[1] == ns.Loot.RULE_FLIP_NOTE_FOREVER, "and says why: " .. tostring(notes[1]))
    local gr = Sim.Gain(RING, 11, s.fp, mv)
    check(gr and gr.rules and gr.rules[1] and not gr.ruleFlips, "the ring keeps its rules' names, no flip")
    local found
    for _, n in ipairs(gr and gr.rules or {}) do if n == "rage.white.k2h" then found = true end end
    check(found, "the names include the two-hand factor: " .. table.concat(gr and gr.rules or {}, ","))
    local rcell, rnotes = cellOf(ns, gr, RING)
    check(not rcell.tag:find("?", 1, true) and not gr.ruleFlip and #rnotes == 0, "shown as it is: " .. tostring(rcell.tag))
    -- Mutant: every gain called clear (no range pass at all) loses the flip the checks above need.
    local K = Sim.RANGE_CLEAR
    Sim.RANGE_CLEAR = 0
    local res2 = Sim.Execute(s, { fights = 200, minFights = 200, seed = 17, variant = "ms_ww", items = { { 990802, 16 } } })
    Sim.RANGE_CLEAR = K
    check(res2.gains[1] and not res2.gains[1].rangeFlips, "the skip-everything mutant leaves the swap unmarked (the checks above catch it)")
end

---------------------------------------------------------------------------
-- A range end never outlives its run: an error while a plan is built at the low end, and a run
-- cancelled during the range pass, leave every rule at its value; the next run is the same.
---------------------------------------------------------------------------
scenarios.sim_rules_pin_safety = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    MOCK.units.player.level = 60
    MOCK.class = "WARRIOR"
    MOCK.items[990801] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    MOCK.items[990802] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    weaponTooltips({ [990801] = { 225, 338, 3.8 }, [990802] = { 212, 316, 3.3 } })
    local function setup()
        return warrior(Sim, 60, "arms", { mh = { min = 225, max = 338, speed = 3.8, kind = "2h", type = "axe" } },
            { ap = 1400, crit = 22, hit = 6, str = 400, agi = 200 }, 63, ARMS, { items = { [16] = 990801 } })
    end
    local opts = { fights = 40, minFights = 40, seed = 5, variant = "ms_ww", items = { { 990802, 16 } } }
    local ref = Sim.Execute(setup(), opts)
    check(ref and ref.gains[1] and ref.gains[1].range, "the reference run went through its range pass")
    -- An error at the low end.
    local model = Sim.ModelFor("WARRIOR")
    local prep = model.Prepare
    model.Prepare = function(st, v)
        if Sim.Rules.Get("rage.white.k2h") == 3.46 then error("planted at the low end") end
        return prep(st, v)
    end
    local ok = pcall(Sim.Execute, setup(), opts)
    model.Prepare = prep
    check(not ok, "the planted error stopped the run")
    check(Sim.Rules.Get("rage.white.k2h") == 4.5, "after an error: the factor is 4.5, got " .. tostring(Sim.Rules.Get("rage.white.k2h")))
    local again = Sim.Execute(setup(), opts)
    check(again.dps == ref.dps, string.format("the next run is the same: %.4f vs %.4f", again.dps, ref.dps))
    -- Cancelled during the range pass (the job is dropped at a pause).
    local step = ns.Data.Step
    local inRanges = 0
    ns.Data.Step = function()
        if Sim.State().phase == "ranges" then
            -- Not the first pause: the second comes after the first plan part was built with the end pinned.
            inRanges = inRanges + 1
            if inRanges >= 2 then error("cancelled") end
        end
        return step()
    end
    ok = pcall(Sim.Execute, setup(), opts)
    ns.Data.Step = step
    check(not ok, "the run was cancelled in its range pass")
    check(Sim.Rules.Get("rage.white.k2h") == 4.5, "after a cancel: the factor is 4.5")
    again = Sim.Execute(setup(), opts)
    check(again.dps == ref.dps, string.format("the next run is the same after a cancel: %.4f vs %.4f", again.dps, ref.dps))
end

---------------------------------------------------------------------------
-- Every Forever class's result carries the rules it read (the engine's attack table and spell
-- rules, the models' own); Lethality from the rules; Era warriors carry no rage mark.
---------------------------------------------------------------------------
scenarios.sim_rules_every_class = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    local S = T.simSetups
    local list = {
        { "warrior arms", S.warrior(Sim, "arms", "2h"), "rage" },
        { "warrior fury", S.warrior(Sim, "fury", "dw"), "table" },
        { "rogue combat", S.rogue(Sim, "combat", "sword"), "poison" },
        { "hunter mm", S.hunter(Sim, "mm"), "table" },
        { "druid cat", S.druid(Sim, "cat"), "table" },
        { "druid bear", S.druid(Sim, "bear"), "rage" },
        { "druid balance", S.druid(Sim, "balance"), "spell" },
        { "mage fire", S.caster(Sim, "MAGE", "fire"), "spell" },
        { "warlock affliction", S.caster(Sim, "WARLOCK", "affliction"), "dotcrit" },
        { "priest shadow", S.caster(Sim, "PRIEST", "shadow"), "dotcrit" },
        { "paladin ret", S.paladin(Sim, "ret"), "table" },
        { "shaman enh", S.shaman(Sim, "enh"), "table" },
    }
    for _, e in ipairs(list) do
        local s = e[2]
        local variant = (s.model.Variants(s) or {})[1]
        local res = Sim.Execute(s, { fights = 3, minFights = 3, seed = 3, variant = variant and variant[1] })
        check(res and res.rules and res.rules.families[e[3]],
            e[1] .. ": marked, " .. e[3] .. " among " .. (res and res.rules and table.concat(res.rules.names, ",") or "none"))
    end
    -- Lethality 2/2: 10 / 20 per rank from the rules (not the talent data's 6 / 12), marked.
    local r = S.rogue(Sim, "combat", "sword")
    r.talents.lethality = 2
    local plan = Sim.Prepare(r, "snd_evisc")
    check(math.abs(plan.model.critMulStrike - 2.2) < 1e-9, "Lethality 2/2: crit x2.2, got " .. tostring(plan.model.critMulStrike))
    local _, names = Sim.Rules.Unconfirmed(plan)
    local has
    for _, n in ipairs(names) do if n == "rogue.lethality" then has = true end end
    check(has, "the rogue's result names Lethality")
    -- The other end, pinned for one plan only.
    local low = Sim.Prepare(r, "snd_evisc", { ["rogue.lethality"] = { 6, 12 } })
    check(math.abs(low.model.critMulStrike - 2.12) < 1e-9 and Sim.Rules.Get("rogue.lethality")[2] == 20,
        "a plan's own pin: x2.12 there, 20 after")
    -- Era: rage rules are confirmed; a warrior's marks hold no rage rule.
    local era = boot(11509)
    local es = T.simSetups.warrior(era.Sim, "arms", "2h")
    local eres = era.Sim.Execute(es, { fights = 3, minFights = 3, seed = 3, variant = "ms_ww" })
    check(not (eres.rules and eres.rules.families.rage), "Era: no rage mark")
end

---------------------------------------------------------------------------
-- Rage edge cases: hasted swings use the base speed, misses / dodges / parries give none, bear
-- rage from the paws' speed (Forever) or the damage (Era).
---------------------------------------------------------------------------
scenarios.sim_rules_rage_edges = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local Sim = ns.Sim
        local F = ns.IS_FOREVER
        local st = { ap = 1400, crit = 22, hit = 6, str = 400, agi = 200, haste = 30 }
        local two = warrior(Sim, 60, "arms", { mh = { min = 200, max = 300, speed = 3.4, kind = "2h", type = "axe" } }, st, 63, PLAIN)
        local plan = Sim.Prepare(two, "ms_ww")
        local function rage(outcome, dmg)
            local f = { p = plan.model, plan = plan, setup = two, rage = 0, t = 0, r = {}, flurry = 0, flurryGen = 0, hasteMul = 1.3 }
            two.model.OnWeaponHit(f, "mh", outcome, dmg, false)
            return f.rage
        end
        local red = Sim.ArmorReduction(3731, 60)
        local d2 = (250 + 1400 / 14 * 3.4) * (1 - red)
        if F then
            check(approx(rage(Sim.HIT, d2), 15.30, 0.006), "hasted: 4.5 x the base 3.4 s, got " .. rage(Sim.HIT, d2))
        else
            check(approx(rage(Sim.HIT, d2), 11.43, 0.006), "Era hasted: damage only, got " .. rage(Sim.HIT, d2))
        end
        check(rage(Sim.MISS, 0) == 0 and rage(Sim.PARRY, 0) == 0 and rage(Sim.DODGE, 0) == 0, "miss / parry / dodge: no rage")
        -- Bear.
        local bear = T.simSetups.druid(Sim, "bear")
        local vs = bear.model.Variants(bear) or {}
        local bp = Sim.Prepare(bear, vs[1] and vs[1][1] or nil)
        local function brage(p, outcome, dmg)
            local f = { p = p.model, plan = p, setup = bear, rage = 0, t = 0, r = {}, hasteMul = 1 }
            bear.model.OnWeaponHit(f, "mh", outcome, dmg, false)
            return f.rage
        end
        if F then
            check(approx(brage(bp, Sim.HIT, 100), 8.65, 0.006) and approx(brage(bp, Sim.HIT, 900), 8.65, 0.006), "bear: 3.46 x 2.5, any damage")
            check(approx(brage(bp, Sim.CRIT, 200), 17.30, 0.006), "bear crit: x2")
            -- Mutant: the bear back on the damage formula must fail the check above.
            local mp = Sim.Prepare(bear, bp.variant, { ["rage.white.model"] = "damage", ["rage.white.perDamage"] = 7.5 })
            check(not approx(brage(mp, Sim.HIT, 900), 8.65, 0.006), "the damage-formula bear mutant is caught")
        else
            local c = Sim.RageConversion(60)
            check(approx(brage(bp, Sim.HIT, 100), 750 / c, 1e-6), "Era bear: 7.5 x damage / c")
        end
        check(brage(bp, Sim.MISS, 0) == 0 and brage(bp, Sim.PARRY, 0) == 0, "bear miss / parry: none")
    end
end

---------------------------------------------------------------------------
-- docs/DATA.md's rules table is the table's own rendering (tools/gen_sim_rules.py writes it).
---------------------------------------------------------------------------
scenarios.sim_rules_docs = function()
    local ns = boot(16001)
    -- The repository's own files (a built package, --root dist/..., ships neither tests nor docs).
    local repo = (TESTS_DIR and TESTS_DIR:match("^(.*)/[^/]+$")) or ADDON_DIR
    local f = assert(io.open(repo .. "/tests/sim_rules_md.lua", "rb"))
    local render = assert(loadstring(f:read("*a")))()
    f:close()
    f = assert(io.open(repo .. "/docs/DATA.md", "rb"))
    local text = f:read("*a"):gsub("\r\n", "\n")
    f:close()
    local want = render(ns.Sim.Rules.ENTRIES)
    local head = want:match("^[^\n]+")
    local a = text:find(head, 1, true)
    check(a ~= nil, "DATA.md has the rules table")
    local rows = {}
    for line in (text:sub(a or 1) .. "\n"):gmatch("([^\n]*)\n") do
        if line:sub(1, 1) ~= "|" then break end
        rows[#rows + 1] = line
    end
    local have = table.concat(rows, "\n")
    check(have == want, "DATA.md's rules table matches Sim.Rules (run tools/gen_sim_rules.py)")
    -- Drift is caught: a changed value renders differently.
    local e = ns.Sim.Rules.ENTRIES["rage.white.k2h"].forever
    local old = e.v
    e.v = 4.4
    check(render(ns.Sim.Rules.ENTRIES) ~= have, "a changed value no longer matches")
    e.v = old
end
