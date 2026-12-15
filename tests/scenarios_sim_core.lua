-- The simulator core for gains: an item's hit and crit as the client counts them (Forever: one
-- hit and one crit stat), stat weights measured both ways and used on the side an item moves,
-- the estimate's error band, modelled procs in the estimate, the target by context, a weapon
-- swap with its own variant, and the estimate's flips at a ranged rule's ends.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= (tol or 1e-6) end
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local APPROX = "\226\137\136"

local HIT_RING, BOTH_RING, STR_RING, AP_RING, SWORD = 990901, 990902, 990903, 990904, 990905
local HOJ = 11815

local function items()
    MOCK.items[HIT_RING] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_HIT_RATING_SHORT = 2 } }
    MOCK.items[BOTH_RING] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER",
        stats = { ITEM_MOD_HIT_RATING_SHORT = 1, ITEM_MOD_HIT_SPELL_RATING_SHORT = 1, ITEM_MOD_CRIT_RATING_SHORT = 1,
            ITEM_MOD_CRIT_SPELL_RATING_SHORT = 1 } }
    MOCK.items[STR_RING] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    MOCK.items[AP_RING] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 20 } }
end

---------------------------------------------------------------------------
-- Hit and crit: a fire mage on Forever reads an item's hit as spell hit (it counted 0 before);
-- an item listing both keys counts once; Era keeps them apart. Forever's ratings at the rules'
-- values: 10 hit and 14 crit rating to 1 %.
---------------------------------------------------------------------------
scenarios.sim_core_hitcrit = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local Sim = ns.Sim
        local F = ns.IS_FOREVER
        items()
        -- An item's hit as the client lists it: a percent on Era, rating (10 a percent) on Forever.
        local R = F and 10 or 1
        MOCK.items[HIT_RING].stats = { ITEM_MOD_HIT_RATING_SHORT = 2 * R }
        local C = F and 14 or 1     -- crit rating: 14 to 1 % on Forever (spell crit at its best value, 14)
        MOCK.items[BOTH_RING].stats = { ITEM_MOD_HIT_RATING_SHORT = R, ITEM_MOD_HIT_SPELL_RATING_SHORT = R,
            ITEM_MOD_CRIT_RATING_SHORT = C, ITEM_MOD_CRIT_SPELL_RATING_SHORT = C }
        local s = T.simSetups.caster(Sim, "MAGE", "fire", { shit = 3 })
        local a = Sim.WithItem(s, HIT_RING, 11)
        check(a and a.stats.shit == s.stats.shit + (F and 2 or 0), (F and "Forever" or "Era") .. ": +2 hit -> spell hit "
            .. tostring(a and a.stats.shit - s.stats.shit))
        local b = Sim.WithItem(s, BOTH_RING, 11)
        check(b and approx(b.stats.shit, s.stats.shit + 1) and approx(b.stats.scrit, s.stats.scrit + 1)
            and approx(b.stats.hit, s.stats.hit + 1) and approx(b.stats.crit, s.stats.crit + 1), "both keys: once each")
        -- The simulated gain of the hit ring: positive on Forever, 0 on Era.
        local res = Sim.Execute(s, { fights = 60, minFights = 60, seed = 4, variant = "fireball", items = { { HIT_RING, 11 } } })
        local g = res.gains[1]
        if F then
            check(g and g.pct > 2 * g.err, string.format("Forever fire mage: +2 hit is a gain (%.2f%% +- %.2f)", g and g.pct or 0, g and g.err or 0))
            local found
            for _, n in ipairs(g.rules and g.rules.names or {}) do if n == "stats.unifiedHit" then found = true end end
            -- unifiedHit is confirmed: it is never among the unconfirmed names.
            check(not found, "one hit stat is confirmed: not a mark")
        else
            check(g and math.abs(g.pct) < 1e-9, "Era fire mage: melee hit does nothing")
        end
        -- The estimate counts it the same way: a spell hit weight, an item with hit (the item reader's
        -- keys: Forever's rating raw, Era's the percent).
        local HK, SK = F and "hitRating" or "hit", F and "spellHitRating" or "shit"
        local pct = Sim.EstimateDelta({ [HK] = 2 * R }, {}, { shit = { w = 10, err = 0 } }, 1000)
        check(approx(pct, F and 2 or 0, 1e-9), "estimate of +2 % hit with a spell hit weight: " .. tostring(pct))
        pct = Sim.EstimateDelta({ [HK] = R, [SK] = R }, {}, { shit = { w = 10, err = 0 }, hit = { w = 10, err = 0 } }, 1000)
        check(approx(pct, F and 1 or 2, 1e-9), "both keys and both weights: " .. tostring(pct))
        -- Crit stays apart: an item's crit does nothing for a spell crit weight.
        pct = Sim.EstimateDelta({ crit = 2 }, {}, { scrit = { w = 10, err = 0 } }, 1000)
        check(approx(pct, 0, 1e-9), "melee crit is no spell crit: " .. tostring(pct))
    end
end

---------------------------------------------------------------------------
-- Two-sided weights: an Arms warrior at the hit cap against a boss gains nothing from more hit
-- but loses from less; the estimate of an item that takes hit away is a loss (it was "≈ same").
---------------------------------------------------------------------------
scenarios.sim_core_two_sided = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local s = T.simSetups.warrior(Sim, "arms", "2h")
    s.stats.hit = 9
    s.model = setmetatable({ weightStats = { "hit", "ap" } }, { __index = s.model })
    local res = Sim.Execute(s, { fights = 150, minFights = 150, seed = 8, variant = "ms_ww", weights = true })
    local w = res.weights.hit
    check(w and w.wd and w.errd, "the hit weight has both sides")
    check(math.abs(w.w) < 2 * w.err + 1e-9, string.format("up from the cap: nothing (%.3f +- %.3f)", w.w, w.err))
    check(w.wd > 3 * w.errd, string.format("down from the cap: a loss (%.3f +- %.3f per point)", w.wd, w.errd))
    local ap = res.weights.ap
    check(ap.w > 0 and ap.wd > 0 and math.abs(ap.w - ap.wd) < 4 * (ap.err + ap.errd) + 0.01, "attack power: both sides alike")
    -- An item 2 % hit lighter than the one worn: a loss now.
    local pct, err = Sim.EstimateDelta({ ap = 0 }, { hit = 2 }, res.weights, res.dps)
    check(pct < -0.5 and err > 0, string.format("-2 hit at the cap: %.2f%% +- %.2f", pct, err))
    local up = Sim.EstimateDelta({ hit = 2 }, {}, res.weights, res.dps)
    check(math.abs(up) < math.abs(pct), "+2 hit at the cap: less than the loss")
    -- Saved and read back with both sides.
    res.fp = "fp-two-sided"
    Sim.Save(res)
    local back = Sim.Weights("fp-two-sided")
    check(back and back.stats.hit and approx(back.stats.hit.wd, w.wd, math.abs(w.wd) * 1e-3 + 1e-6), "saved: the down side")
end

---------------------------------------------------------------------------
-- The ≈ band: from the weights' errors and the step (the two sides' gap); "≈ same" inside it;
-- the long line shows it as a simulation's ±.
---------------------------------------------------------------------------
scenarios.sim_core_estimate_band = function()
    local ns = boot(11509)
    local Sim, L = ns.Sim, ns.Loot
    local pct, err = Sim.EstimateDelta({ ap = 20 }, {}, { ap = { w = 0.5, err = 0.05, wd = 0.5, errd = 0.05 } }, 1000)
    check(approx(pct, 1.0) and approx(err, 0.1), string.format("noise only: %.3f +- %.3f", pct, err))
    pct, err = Sim.EstimateDelta({ hit = 2 }, {}, { hit = { w = 10, err = 0, wd = 20, errd = 0 } }, 1000)
    check(approx(pct, 2.0) and approx(err, 1.0), string.format("step: half the sides' gap, %.3f +- %.3f", pct, err))
    local g = { pct = 0.5, est = true, err = 0.4, same = true }
    check(L.GainShort(g) == APPROX .. " same", "inside 2 errors: " .. L.GainShort(g))
    local long = plain(L.GainLong(g))
    check(long:find("\194\177 0.4", 1, true) and long:find("estimate from your stat weights", 1, true), "the band on the long line: " .. long)
    g = { pct = 1.5, est = true, err = 0.2 }
    check(L.GainShort(g) == APPROX .. " +1.5%", "outside: " .. L.GainShort(g))
end

---------------------------------------------------------------------------
-- Procs in the estimate: Hand of Justice (modelled: extra attacks) counts in ≈, from what the
-- run saw (landed hits, a white swing); an item proc nobody models keeps "effect not counted".
---------------------------------------------------------------------------
scenarios.sim_core_proc_estimate = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local v, kind = Sim.ProcEstimate(HOJ, { mh = 1.0, oh = 0, swing = 500, mhSpeed = 2.6, ohSpeed = 0, spellHit = 1 })
    check(kind == "counted" and approx(v, 10, 1e-9), "Hand of Justice: 2 % of 1 hit/s x 500 = 10 DPS, got " .. tostring(v))
    check(select(2, Sim.ProcEstimate(990999, {})) == "none", "no modelled proc: none")
    -- A run keeps what a proc would see.
    local s = T.simSetups.warrior(Sim, "arms", "2h")
    local res = Sim.Execute(s, { fights = 20, minFights = 20, seed = 2, variant = "ms_ww" })
    local c = res.procCtx
    check(c and c.mh > 0.2 and c.swing > 100 and c.mhSpeed == 3.8, "the run's proc context: "
        .. string.format("%.2f hits/s, swing %.0f", c and c.mh or 0, c and c.swing or 0))
    res.fp = "fp-procs"
    Sim.Save(res)
    local run = Sim.LastRun("fp-procs")
    check(run.procCtx and approx(run.procCtx.mh, c.mh, c.mh * 1e-3), "saved with the run")
end

---------------------------------------------------------------------------
-- The page's estimate end to end (a mock warrior the game answers for): two-sided weights, the
-- band, Hand of Justice counted, the target by context.
---------------------------------------------------------------------------
local RING_A, RING_B = 990911, 990912
local function gameWarrior(iface, known)
    local ns = boot(iface or 11509, { playerLevel = 60 })
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    items()
    MOCK.items[SWORD] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.items[RING_A] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_HIT_RATING_SHORT = 2 } }
    MOCK.items[RING_B] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_HIT_RATING_SHORT = 3 } }
    MOCK.items[HOJ] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_TRINKET", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 20 } }
    -- Its tooltip as the game shows it: both Equip lines the client tables hold (a read with fewer is not complete).
    MOCK.tooltipLines[HOJ] = { "Equip: +20 Attack Power.",
        "Chance on hit: Grants an extra attack on your next swing." }
    MOCK.items[990913] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_TRINKET", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(SWORD, "Big Sword")
    MOCK.equipped[11] = MOCK.ItemLink(RING_A, "Ring A")
    MOCK.equipped[12] = MOCK.ItemLink(RING_B, "Ring B")
    -- known: every input read (no guessed spec, talents, skill or weapon: Sim.GUESS words): Mortal
    -- Strike known, the sheet's skill, the sword's damage on its tooltip.
    if known then
        IsPlayerSpell = function(id) return id == 12294 end
        UnitAttackBothHands = function() return 300, 0, 300, 0 end
        MOCK.tooltipLines[SWORD] = { "180 - 270 Damage", "Speed 3.60" }
    end
    ns.Sim.Invalidate()
    return ns
end

scenarios.sim_core_page_estimate = function()
    local ns = gameWarrior(11509)
    local Sim, L = ns.Sim, ns.Loot
    local fp, mv = Sim.Fingerprint()
    check(fp ~= nil, "a fingerprint: " .. tostring(mv))
    -- Weights: hit worth nothing up (at a cap) but 10 DPS a point down; AP 0.5 both ways.
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { hit = { w = 0, err = 0.5, wd = 10, errd = 0.5 }, ap = { w = 0.5, err = 0.01, wd = 0.5, errd = 0.01 },
            str = { w = 1, err = 0.01, wd = 1, errd = 0.01 } },
        procCtx = { mh = 0.5, oh = 0, swing = 600, mhSpeed = 3.6, ohSpeed = 0, spellHit = 0.83 } })
    ns.Data.Changed("lootSim")
    -- A ring with 10 Strength in place of the weaker hit ring (2 % hit): the down side counts.
    local g = L.Gain(STR_RING)
    check(type(g) == "table" and g.est, "an estimate: " .. tostring(g))
    -- Against ring A (2 hit): +10 str (2 % of 500... 10 DPS = +2 %) - 2 x 10 DPS = -2 %; against B: worse.
    check(g.pct and approx(g.pct, (10 * 1 - 2 * 10) / 500 * 100, 1e-6), string.format("the loss of hit counted: %.2f%%", g.pct or 0))
    check(g.err and g.err > 0, "with its band: " .. tostring(g.err))
    check(plain(L.GainLong(g)):find("\194\177", 1, true), "the long line shows the band")
    -- Hand of Justice: its 20 AP and its proc (2 % of 0.5 hits/s x 600 = 6 DPS = 1.2 %).
    MOCK.equipped[13] = MOCK.ItemLink(990913, "Plain Trinket")
    MOCK.equipped[14] = MOCK.ItemLink(990913, "Plain Trinket")
    ns.Data.Changed("lootSim")
    local h = L.Gain(HOJ)
    check(type(h) == "table" and approx(h.pct, 1.2, 1e-6), string.format("Hand of Justice: only its proc over the plain trinket, %.3f%%", h.pct or -99))
    -- A quarter of the proc's 1.2 % (the stated error), written out: never read from the constant itself.
    check(h.err and h.err >= 1.2 * 0.25 - 1e-9, "the proc's own error is in the band: " .. tostring(h.err))
    check(not h.effect, "a modelled proc is no uncounted effect")
    -- The proc's share reaches the flip check through the page's own estimate: over 40 AP trinkets
    -- Hand of Justice loses 20 AP, -2 % at an AP weight of 0.5 and -0.08 % at 0.02 (a rule's ends);
    -- its proc's +1.2 % puts the ends at -0.8 % and +1.12 %: a flip (without it, both below zero).
    MOCK.items[990914] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_TRINKET", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 40 } }
    MOCK.equipped[13] = MOCK.ItemLink(990914, "Strong Trinket")
    MOCK.equipped[14] = MOCK.ItemLink(990914, "Strong Trinket")
    Sim.Invalidate()
    fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        rules = { names = { "rage.white.k2h" }, families = { rage = true } },
        weights = { ap = { w = 0.5, err = 0.01, wd = 0.5, errd = 0.01,
            rules = { names = { "rage.white.k2h" } }, range = { ["rage.white.k2h"] = { wLow = 0.5, wHigh = 0.02 } } },
            str = { w = 1, err = 0.01, wd = 1, errd = 0.01 } },
        procCtx = { mh = 0.5, oh = 0, swing = 600, mhSpeed = 3.6, ohSpeed = 0, spellHit = 0.83 } })
    ns.Data.Changed("lootSim")
    h = L.Gain(HOJ)
    check(type(h) == "table" and h.est and approx(h.pct, -0.8, 1e-6), string.format("Hand of Justice over 40 AP: %.3f%%", h and h.pct or -99))
    check(h.ruleFlips and h.ruleFlips[1] == "rage.white.k2h", "the proc's share moves the rule's ends across zero: "
        .. tostring(h.ruleFlips and h.ruleFlips[1]))
end

scenarios.sim_core_target_context = function()
    local ns = gameWarrior(11509)
    local Sim = ns.Sim
    MOCK.instance = nil
    Sim.Invalidate()
    local s = Sim.CurrentSetup()
    check(s and s.target.level == 60, "outdoors: your own level, got " .. tostring(s and s.target.level))
    MOCK.instance = { "Molten Core", "raid" }
    Sim.Invalidate()
    s = Sim.CurrentSetup()
    check(s and s.target.level == 63, "in a raid: boss level, got " .. tostring(s and s.target.level))
    MOCK.instance = { "Deadmines", "party" }
    Sim.Invalidate()
    s = Sim.CurrentSetup()
    check(s and s.target.level == 63, "in a dungeon: boss level")
    -- The options win (Best in Slot's "Your level").
    s = Sim.CurrentSetup({ targetOffset = 0 })
    check(s and s.target.level == 60, "an explicit target level wins")
    check(ns.LootBis.SimOptions().targetOffset == 0, "Best in Slot keeps its own target")
    -- The fingerprint follows the context.
    local inside = Sim.Fingerprint()
    MOCK.instance = nil
    Sim.Invalidate()
    check(Sim.Fingerprint() ~= inside, "a dungeon's fingerprint is not the open world's")
    MOCK.instance = nil
end

---------------------------------------------------------------------------
-- A weapon swap with the variant picked for you runs its own best variant; a ring keeps the base's.
---------------------------------------------------------------------------
scenarios.sim_core_variant_per_swap = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.units.player.level = 60
    MOCK.class = "WARRIOR"
    items()
    MOCK.items[SWORD] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    MOCK.items[990906] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    C_TooltipInfo = { GetItemByID = function(id)
        if id == SWORD then return { lines = { { leftText = "212 - 316 Damage", rightText = "Speed 3.30" } } } end
        if id == 990906 then return { lines = { { leftText = "225 - 338 Damage", rightText = "Speed 3.80" } } } end
        return { lines = {} }
    end }
    local s = T.simSetups.warrior(Sim, "arms", "2h")
    s.items[16] = 990906
    local base = s.model
    -- The variant follows the weapon's speed (as a two-hander against dual wield would).
    s.model = setmetatable({ Variants = function(st)
        return (st.mh and st.mh.speed < 3.5) and { { "ms_slam" } } or { { "ms_ww" } }
    end }, { __index = base })
    local res = Sim.Execute(s, { fights = 20, minFights = 20, seed = 6, items = { { SWORD, 16 }, { STR_RING, 11 } } })
    check(res.variant == "ms_ww", "the base: its own variant")
    local sw, ring
    for _, g in ipairs(res.gains) do if g.item == SWORD then sw = g elseif g.item == STR_RING then ring = g end end
    check(sw and sw.variant == "ms_slam", "the weapon swap ran its own variant: " .. tostring(sw and (sw.variant or sw.why)))
    check(ring and ring.pct and ring.variant == nil, "the ring kept the base's")
    -- A forced variant is everyone's.
    res = Sim.Execute(s, { fights = 20, minFights = 20, seed = 6, variant = "ms_ww", items = { { SWORD, 16 } } })
    check(res.gains[1].variant == nil, "a forced variant holds for every swap")
end

---------------------------------------------------------------------------
-- The estimate at a ranged rule's ends (the weights measured there: Rules.AtEnds): a flip marks
-- the ≈ "±?"; a figure clear of both ends is shown as it is with the rules' names.
---------------------------------------------------------------------------
scenarios.sim_core_estimate_flips = function()
    local ns = gameWarrior(16001, true)
    local Sim, L = ns.Sim, ns.Loot
    local fp, mv = Sim.Fingerprint()
    -- The strength weight changes sign between the two-hand factor's ends (a made-up record).
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        rules = { names = { "rage.white.k2h" }, families = { rage = true } },
        weights = { str = { w = 1, err = 0.01, wd = 1, errd = 0.01,
            rules = { names = { "rage.white.k2h" } }, range = { ["rage.white.k2h"] = { wLow = -1, wHigh = 3 } } },
            ap = { w = 0.5, err = 0.01, wd = 0.5, errd = 0.01 } } })
    ns.Data.Changed("lootSim")
    MOCK.equipped[11] = MOCK.ItemLink(AP_RING, "AP Ring")
    MOCK.equipped[12] = MOCK.ItemLink(AP_RING, "AP Ring")
    ns.Data.Changed("lootSim")
    local g = L.Gain(STR_RING)
    check(type(g) == "table" and g.est and g.ruleFlip, "the strength ring's estimate flips: " .. tostring(type(g) == "table" and g.pct))
    check(L.GainCell(STR_RING).tag:find("\194\177?", 1, true), "marked " .. tostring(L.GainCell(STR_RING).tag))
    check(g.note and g.note:find(L.RULE_FLIP_NOTE_FOREVER, 1, true), "with the note (a rule only Forever doubts)")
    MOCK.items[990914] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 60 } }
    ns.Data.Changed("lootSim")
    local a = L.Gain(990914)
    check(type(a) == "table" and a.est and not a.ruleFlip and a.rules and a.rules[1] == "rage.white.k2h",
        "an attack power ring: shown as it is, with the rule's name")
    check(not L.GainCell(990914).tag:find("?", 1, true), "no mark: " .. tostring(L.GainCell(990914).tag))
    check(Sim.Rules.Get("rage.white.k2h") == 4.5, "the ends left no pin")
end

---------------------------------------------------------------------------
-- The target as a note (your level / a level-N boss), and as a ranged input when the game does
-- not tell the place: a hit ring in place of a Strength ring loses at your own level (the hit is
-- capped there) and gains against a boss, so its sign is not firm: "±?".
---------------------------------------------------------------------------
scenarios.sim_core_target_unknown = function()
    local ns = gameWarrior(11509)
    local Sim, L = ns.Sim, ns.Loot
    check(L.TargetNote(0, true, 60) == "against a typical target of your level", "own level note")
    check(L.TargetNote(3, true, 63) == "against a level-63 boss", "boss note")
    check(L.TargetNote(0, false, 60) == L.TARGET_UNKNOWN_NOTE, "unknown note")
    -- The game fails the instance's kind: own level, unknown.
    local gii = GetInstanceInfo
    GetInstanceInfo = function() error("no answer") end
    Sim.Invalidate()
    local off, known = Sim.TargetOf()
    check(off == 0 and known == false, "an unreadable place: own level, unknown")
    local cs = Sim.CurrentSetup()
    check(cs and cs.targetUnknown and cs.target.level == 60, "the setup knows its target is a guess")
    -- The game answers without a kind: own level, unknown (never "known" from a missing kind).
    GetInstanceInfo = function() return "Somewhere" end
    Sim.Invalidate()
    off, known = Sim.TargetOf()
    check(off == 0 and known == false, "no instance kind given: own level, unknown (" .. tostring(known) .. ")")
    GetInstanceInfo = gii
    Sim.Invalidate()
    -- The flip.
    local s = T.simSetups.warrior(Sim, "arms", "2h")
    s.target = { level = 60, armor = Sim.TargetArmor(60) }
    s.stats.hit = 6
    s.items[16] = nil
    s.items[11] = STR_RING
    s.targetUnknown = true
    s.fp = "fp-target"
    local res = Sim.Execute(s, { fights = 200, minFights = 200, seed = 21, variant = "ms_ww", items = { { HIT_RING, 11 } } })
    local g = res.gains[1]
    local r = g and g.range and g.range[Sim.TARGET]
    check(r and r.low < 0 and r.high > 0, string.format("the hit ring: %.2f%% at your level, %.2f%% against a boss",
        r and r.low or 0, r and r.high or 0))
    check(g.rangeFlips and g.rangeFlips[Sim.TARGET], "its sign depends on the target")
    Sim.Save(res)
    local gs = Sim.Gain(HIT_RING, 11, "fp-target", res.model)
    local notes = {}
    L.RuleMarks(gs, notes)
    check(gs.targetFlip and not gs.ruleFlip and #notes == 0, "marked as a target flip, no rule note")
    local orig = L.Gain
    L.Gain = function() return gs end
    local cell = L.GainCell(HIT_RING)
    L.Gain = orig
    check(cell.tag:find("\194\177?", 1, true), "the cell: " .. cell.tag)
    -- A known target: no target range.
    s.targetUnknown = nil
    res = Sim.Execute(s, { fights = 30, minFights = 30, seed = 21, variant = "ms_ww", items = { { HIT_RING, 11 } } })
    check(not (res.gains[1].range and res.gains[1].range[Sim.TARGET]), "a known target is no range")
end

---------------------------------------------------------------------------
-- Talents whose value the data marks uncertain (verify + alt: the other reading per rank) are
-- ranged rules: a Forever Ret paladin's +1 % crit ring against an attack power ring about as good
-- (+50) changes order between Vengeance 5 / Improved Seals 0 (the curve) and Vengeance 3 /
-- Improved Seals 15 (the spell rows): both are marked; a fixture entry stands in for the
-- generated data.
---------------------------------------------------------------------------
scenarios.sim_core_talent_ranges = function()
    local ns = boot(16001)
    local Sim, L = ns.Sim, ns.Loot
    items()
    -- +1 % crit: 14 rating (the client's tooltips).
    MOCK.items[990921] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_CRIT_RATING_SHORT = 14 } }
    MOCK.items[990922] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 50 } }
    local c = Sim.ClientData()
    local list = c.talents.PALADIN
    list.vengeance = list.vengeance or { ranks = { 1, 2, 3, 4, 5 }, max = 5, value = 5 }
    list.impSeals = list.impSeals or { ranks = { 1, 2, 3 }, max = 3, value = 0 }
    -- The generated data's shape: verify = true, alt = the spell rows' values, name, values = the curve's.
    list.vengeance.verify, list.vengeance.alt, list.vengeance.name = true, { 0.6, 1.2, 1.8, 2.4, 3 }, "Vengeance"
    list.impSeals.verify, list.impSeals.alt, list.impSeals.name = true, { 5, 10, 15 }, "Improved Seals"
    local s = T.simSetups.paladin(Sim, "ret")
    s.tv.vengeance, s.tv.impSeals = 5, 0
    local plan = Sim.Prepare(s, (s.model.Variants(s) or {})[1][1])
    local ranged = Sim.Rules.RangedOf(plan)
    local has = {}
    for _, n in ipairs(ranged) do has[n] = true end
    check(has["talent.PALADIN.vengeance"] and has["talent.PALADIN.impSeals"], "the talents are ranged rules: " .. table.concat(ranged, ","))
    check(Sim.Rules.Family("talent.PALADIN.vengeance") == "talent", "family talent")
    local _, _, side = Sim.Rules.Get("talent.PALADIN.vengeance")
    check(side and side.verify:find("Vengeance", 1, true) and side.tag ~= "confirmed", "a [VERIFY] note from the entry's name")
    s.fp = "fp-talents"
    local res = Sim.Execute(s, { fights = 300, minFights = 300, seed = 13, variant = plan.variant,
        items = { { 990921, 11 }, { 990922, 11 } } })
    local crit, ap
    for _, g in ipairs(res.gains) do if g.item == 990921 then crit = g elseif g.item == 990922 then ap = g end end
    local function ends(g, n)
        local r = g and g.range and g.range[n]
        return r and string.format("%.2f / %.2f", r.high, r.low) or "-"
    end
    check(crit and ap, "both rings ran")
    local msg = string.format("crit %.2f%% (%s, %s), AP %.2f%% (%s, %s)", crit.pct, ends(crit, "talent.PALADIN.vengeance"),
        ends(crit, "talent.PALADIN.impSeals"), ap.pct, ends(ap, "talent.PALADIN.vengeance"), ends(ap, "talent.PALADIN.impSeals"))
    local function talentRank(g)
        for n in pairs(g and g.rankFlips or {}) do if n:find("^talent%.") then return true end end
    end
    check(talentRank(crit) and talentRank(ap), "the order flips between the talents' ends: " .. msg
        .. " (ranged: " .. table.concat(ranged, ",") .. ")")
    Sim.Save(res)
    local g = Sim.Gain(990921, 11, "fp-talents", res.model)
    local notes = {}
    L.RuleMarks(g, notes)
    check(g.ruleFlip and notes[1] == L.RULE_FLIP_NOTE, "the crit ring is marked")
    -- Per run only: the data and the rules are as they were.
    check(Sim.Rules.Get("talent.PALADIN.vengeance")[5] == Sim.TalentValue("PALADIN", "vengeance", list.vengeance, 5)
        and s.tv.vengeance == 5, "nothing left moved")
end

---------------------------------------------------------------------------
-- The talent-range case as stated for the generated data: a Forever Ret paladin 60 with Vengeance
-- 3 and Improved Seals 5, +1 % crit against +45 attack power, 600 fights on seeds 5 and 23: the
-- order flips between the curve's values and the spell rows' (alt), and the mark survives the save
-- and the gain read, on the generated data (verify, alt).
---------------------------------------------------------------------------
scenarios.sim_core_talent_ranges_saved = function()
    local ns = boot(16001)
    local Sim, L = ns.Sim, ns.Loot
    -- +1 % crit: 14 rating (the client's tooltips).
    MOCK.items[990931] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_CRIT_RATING_SHORT = 14 } }
    MOCK.items[990932] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 45 } }
    -- The generated data (SimData: verify / alt per curve-backed talent), not a fixture.
    local list = Sim.ClientData().talents.PALADIN
    local generated = list.impSeals and list.impSeals.verify and list.impSeals.alt
    check(generated, "the generated data has Improved Seals with verify and alt")
    for _, seed in ipairs({ 5, 23 }) do
        local s = T.simSetups.paladin(Sim, "ret")
        s.talents.vengeance, s.talents.impSeals = 3, 5
        s.tv.vengeance = Sim.TalentValue("PALADIN", "vengeance", list.vengeance, 3)
        s.tv.impSeals = Sim.TalentValue("PALADIN", "impSeals", list.impSeals, 5)
        s.fp = "fp-talents-" .. seed
        local variant = (s.model.Variants(s) or {})[1][1]
        local res = Sim.Execute(s, { fights = 600, minFights = 600, seed = seed, variant = variant,
            items = { { 990931, 11 }, { 990932, 11 } } })
        local crit, ap
        for _, g in ipairs(res.gains) do if g.item == 990931 then crit = g elseif g.item == 990932 then ap = g end end
        local function ends(g)
            local out = {}
            for name, r in pairs(g and g.range or {}) do
                if name:find("^talent") then out[#out + 1] = string.format("%s %.2f / %.2f", name, r.low, r.high) end
            end
            return table.concat(out, ", ")
        end
        local function talentRank(x)
            for n in pairs(x and x.rankFlips or {}) do if n:find("^talent%.") then return true end end
        end
        check(talentRank(crit) and talentRank(ap), string.format("seed %d: the order flips: crit %.2f%% (%s), AP %.2f%% (%s)",
            seed, crit and crit.pct or 0, ends(crit), ap and ap.pct or 0, ends(ap)))
        Sim.Save(res)
        local g = Sim.Gain(990931, 11, s.fp, res.model)
        local talentFlip
        for _, n in ipairs(g and g.ruleFlips or {}) do if n:find("^talent%.PALADIN") then talentFlip = true end end
        check(talentFlip, "seed " .. seed .. ": saved and read back with its talent flip: " .. table.concat(g and g.ruleFlips or {}, ","))
        L.RuleMarks(g)
        local orig = L.Gain
        L.Gain = function() return g end
        local cell = L.GainCell(990931)
        L.Gain = orig
        check(cell.tag:find("\194\177?", 1, true), "seed " .. seed .. ": the page marks it: " .. cell.tag)
    end
end

---------------------------------------------------------------------------
-- The generated data's other talent fields: a hand-table talent (handWins) ranged hand value
-- against its curve, a confirmed rank with no range; a value taken from the data tables
-- (setup.derived "baseMana:table") marked as a guess.
---------------------------------------------------------------------------
scenarios.sim_core_talent_fields = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    local R = Sim.Rules
    local list = Sim.ClientData().talents.PALADIN
    list.vengeance = list.vengeance or { ranks = { 1, 2, 3, 4, 5 }, max = 5, value = 5 }
    local t = list.vengeance
    t.verify, t.alt, t.handWins, t.curve = true, nil, true, { 9, 9, 9, 9, 9 }
    local name = "talent.PALADIN.vengeance"
    local _, lo, hi = R.Range(name)
    check(hi and hi[3] == 9 and R.Ranged(name), "hand value against the curve")
    t.confirmed = { check = "fixture", build = "0", ranks = { 3 }, value = { lo[3] } }
    _, lo, hi = R.Range(name)
    check(hi[3] == lo[3] and hi[2] == 9, "a confirmed rank has no range, the others keep theirs")
    local s = T.simSetups.paladin(Sim, "ret")
    s.talents.vengeance = 3
    local plan = Sim.Prepare(s, (s.model.Variants(s) or {})[1][1])
    local _, names = R.Unconfirmed(plan)
    local has = {}
    for _, n in ipairs(names) do has[n] = true end
    check(not has[name], "a confirmed rank is not recorded")
    s.talents.vengeance = 2
    s.derived = { "baseMana:table", "cost:game" }
    plan = Sim.Prepare(s, plan.variant)
    _, names = R.Unconfirmed(plan)
    has = {}
    for _, n in ipairs(names) do has[n] = true end
    check(has[name] and has["derived.baseMana"] and not has["derived.cost"], "rank 2 ranged; the table's base mana a guess: " .. table.concat(names, ","))
    check(R.Family("derived.baseMana") == "derived" and R.Tag("derived.baseMana") == "guess", "derived: a guess")
end

---------------------------------------------------------------------------
-- The roll note of a gain a rule can flip, in both looks: line 1 "Gain partly unknown", line 2
-- the figure with "± ?" and the reason, ending inside the note (292 of its 300); the widest
-- marked list cell still fits the Gain column.
---------------------------------------------------------------------------
scenarios.sim_core_roll_note_rule_flip = function()
    local ns = gameWarrior(16001, true)
    local Sim, L = ns.Sim, ns.Loot
    local HERE = ((debug.getinfo(1, "S").source or ""):gsub(string.char(92), "/"):match("^@(.*)/[^/]+$")) or (ADDON_DIR .. "/tests")
    local Layout = dofile(HERE .. "/layout.lua")
    Layout.Enable()
    MOCK.items[990941] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 12 } }
    -- Rings with no rating worn (a hit rating's assumed rate on Forever is a reason of its own).
    MOCK.equipped[11] = MOCK.ItemLink(AP_RING, "AP Ring")
    MOCK.equipped[12] = MOCK.ItemLink(AP_RING, "AP Ring")
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        rules = { names = { "rage.white.k2h" }, families = { rage = true } },
        gains = { { item = 990941, slot = 11, pct = 1.3, err = 0.3, dps = 6.5, rangeFlips = { ["rage.white.k2h"] = true },
            rules = { names = { "rage.white.k2h" } } } } })
    ns.Data.Changed("lootSim")
    local cell = L.GainCell(990941)
    check(cell ~= ns.UNKNOWN and plain(cell.tag) == "+1.3% \194\177?", "the cell: " .. tostring(cell.tag))
    local f = _G.GroupLootFrame1 or CreateFrame("Frame", "GroupLootFrame1", UIParent)
    f.rollID = 31
    f:SetSize(250, 80)
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    f:Show()
    GetLootRollItemLink = function(r) return r == 31 and MOCK.ItemLink(990941, "Rolled") or nil end
    GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, false, true, true, false end
    local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    for _, look in ipairs({ "ledger", "classic" }) do
        ns.Style.SetLook(look)
        check(L.ShowRollNote(31), look .. ": a note")
        Layout.Root(UIParent, 1920, 1080)
        Layout.Reset()
        local n, a = L.RollNoteFor(f), L.RollAdvice(31)
        check(a.partial and a.verdict.key == "partly", look .. ": partly unknown")
        check(plain(n.figure:GetText()):find("\194\177 ?", 1, true), look .. ": the figure's mark " .. plain(n.figure:GetText()))
        check(n.label:GetRight() and n:GetLeft(), look .. ": the note is laid out")
        check(plain(n.label:GetText()) == "an unconfirmed rule can flip it", look .. ": the reason " .. plain(n.label:GetText()))
        -- Line 2's reason in this look: where it ends (the note is 300 wide, 292 the limit).
        local words = L.ROLL_TEXT
        local keep = words.ruleNC
        for _, text in ipairs({ words.ruleNC, words.targetNC }) do
            words.ruleNC = text
            L.ShowRollNote(31)
            Layout.Reset()
            n = L.RollNoteFor(f)
            local right = (n.label:GetRight() or 0) - (n:GetLeft() or 0)
            print(string.format("TRACE roll note %s, line 2: figure %q, label %q, label left %.1f right %.1f (note %.0f wide)%s",
                look, plain(n.figure:GetText()), plain(n.label:GetText()), (n.label:GetLeft() or 0) - (n:GetLeft() or 0), right,
                n:GetWidth() or 0, right <= 292 and "" or "  OVER 292"))
            check(right <= 292, string.format("%s: %q ends by 292 (%.1f)", look, text, right))
        end
        words.ruleNC = keep
    end
    ns.Style.SetLook("ledger")
    local tag = ns.Style.Tag(UIParent)
    tag:Set("\226\137\136 -12.5% \194\177?", "good")
    check(tag:GetWidth() <= 110, "the widest marked cell is " .. tostring(tag:GetWidth()) .. " wide")
end

---------------------------------------------------------------------------
-- The weapon skill from the skill lines where the sheet has no numbers (Forever: no
-- UnitAttackBothHands): C_SkillInfo, the count first then lines 1..count, rank + modifier. A line
-- a collapsed header hides, a missing line or no such API: not read, assumed maxed (level x 5).
---------------------------------------------------------------------------
scenarios.sim_core_skill_lines = function()
    local ns = gameWarrior(16001)
    local Sim = ns.Sim
    UnitAttackBothHands = nil
    GetNumSkillLines, GetSkillLineInfo = nil, nil
    local lines
    local asked = {}
    C_SkillInfo = {
        GetNumSkillLines = function() return #lines end,
        GetSkillLineInfo = function(i)
            asked[#asked + 1] = i
            return lines[i]
        end,
    }
    local function read()
        Sim.Invalidate()
        asked = {}
        return Sim.CurrentSetup()
    end
    -- Found: 180 + 5 of 300.
    lines = { { name = "Weapon Skills", isHeader = true, isExpanded = true },
        { name = "Two-Handed Swords", skillID = 55, rank = 180, modifier = 5, maxRank = 300, isHeader = false },
        { name = "Daggers", skillID = 173, rank = 33, modifier = 0, maxRank = 300, isHeader = false } }
    local s = read()
    check(s and s.skill.mh == 185 and s.sources.skill == "game (skill lines)", "found: 185 read from the lines, got "
        .. tostring(s and s.skill.mh) .. " " .. tostring(s and s.sources.skill))
    local maxIndex = 0
    for _, i in ipairs(asked) do maxIndex = math.max(maxIndex, i) end
    check(maxIndex == #lines and #asked == #lines, "only lines 1..count were asked")
    local fp1 = Sim.Fingerprint()
    lines[2].rank = 181
    Sim.Invalidate()
    check(Sim.Fingerprint() ~= fp1, "a skill-up is a new fingerprint")
    -- The lower skill is real: against a level-60 target the table's miss follows it.
    local t = Sim.MeleeTable(60, s.skill.mh, 60, 0, "yellow")
    check(t.miss > Sim.MeleeTable(60, 300, 60, 0, "yellow").miss, "a skill of 185 misses more than 300")
    -- Collapsed: the header hides its children from the count: not read, not 0.
    lines = { { name = "Weapon Skills", isHeader = true, isExpanded = false } }
    s = read()
    check(s and s.skill.mh == 300 and s.sources.skill == "level", "collapsed: assumed maxed, got " .. tostring(s and s.skill.mh))
    -- Missing: no line for the weapon.
    lines = { { name = "Weapon Skills", isHeader = true, isExpanded = true },
        { name = "Daggers", rank = 33, modifier = 0, maxRank = 300, isHeader = false } }
    s = read()
    check(s and s.skill.mh == 300 and s.sources.skill == "level", "missing: assumed maxed")
    -- Another language: the line's name is not English, its skill line id (55: Two-Handed Swords) is.
    lines = { { name = "Waffenfertigkeiten", isHeader = true, isExpanded = true },
        { name = "Zweihandschwerter", skillLineID = 55, rank = 150, modifier = 0, maxRank = 300, isHeader = false } }
    s = read()
    check(s and s.skill.mh == 150 and s.sources.skill == "game (skill lines)", "by its id in another language: 150, got "
        .. tostring(s and s.skill.mh))
    local assumed
    for _, d in ipairs(s and s.derived or {}) do if d == "weaponSkill:assumed" then assumed = true end end
    check(not assumed, "read: no assumption")
    -- The same line without an id: not found, so the skill is an assumption the gains list.
    lines[2].skillLineID = nil
    s = read()
    for _, d in ipairs(s and s.derived or {}) do if d == "weaponSkill:assumed" then assumed = true end end
    check(s and s.sources.skill == "level" and assumed, "no id, a name in another language: assumed, and listed")
    local _, names = Sim.Rules.Unconfirmed(Sim.Prepare(s, "ms_ww"))
    local listed
    for _, n in ipairs(names) do if n == "derived.weaponSkill" then listed = true end end
    check(listed, "the run lists the assumed weapon skill")
    check(not ns.Loot.AssumesNote({ rules = { "derived.weaponSkill" } }):find("weaponSkill", 1, true), "in player-facing words")
    -- Hidden fields: unknown, not read.
    MOCK.EnableSecrets()
    lines = { { name = "Weapon Skills", isHeader = true, isExpanded = true },
        { name = "Two-Handed Swords", rank = MOCK.Secret(180), modifier = 0, maxRank = 300, isHeader = false } }
    s = read()
    check(s and s.sources.skill == "level", "a hidden rank: not read")
    -- No API at all.
    C_SkillInfo = nil
    s = read()
    check(s and s.skill.mh == 300 and s.sources.skill == "level", "no skill-line API: assumed maxed")
end

---------------------------------------------------------------------------
-- In combat the client hides every stat getter (Forever): the setup is never read then, a hidden
-- value is never a number (the run is refused: "?"), and nothing hidden is kept as a setup once the
-- values are plain again.
---------------------------------------------------------------------------
scenarios.sim_core_hidden_getters = function()
    local ns = boot(16001, { secrets = true, playerLevel = 60 })
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    items()
    MOCK.items[SWORD] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(SWORD, "Big Sword")
    local Sim, L = ns.Sim, ns.Loot
    Sim.Invalidate()
    local fp = Sim.Fingerprint()
    check(fp ~= nil, "out of combat, plain values: a fingerprint")
    -- In combat: never read.
    local icl = InCombatLockdown
    InCombatLockdown = function() return true end
    Sim.Invalidate()
    local s, why = Sim.CurrentSetup()
    check(s == nil and why == "combat", "in combat: no setup (" .. tostring(why) .. ")")
    local f2, w2 = Sim.Fingerprint()
    check(f2 == nil and w2 == "combat", "in combat: no fingerprint")
    local g, gwhy = L.Gain(STR_RING)
    check(g == ns.UNKNOWN, "in combat: a gain is ? (" .. tostring(gwhy) .. ")")
    InCombatLockdown = icl
    -- Every getter hidden (as the client gives them in combat), the combat flag missed: refused, "?".
    local saved = {}
    local names = { "UnitDamage", "UnitAttackSpeed", "UnitAttackPower", "GetCritChance", "GetHitModifier", "GetSpellHitModifier",
        "GetSpellCritChance", "GetSpellBonusDamage", "GetRangedCritChance", "UnitStat", "UnitPowerMax", "UnitRangedAttackPower",
        "UnitArmor", "GetCombatRating", "GetCombatRatingBonus" }
    for _, n in ipairs(names) do
        saved[n] = _G[n]
        _G[n] = function() return MOCK.Secret(1), MOCK.Secret(1), MOCK.Secret(1), MOCK.Secret(1) end
    end
    Sim.Invalidate()
    s, why = Sim.CurrentSetup()
    check(s == nil and why == "secret", "every getter hidden: refused as secret, never 0 (" .. tostring(why) .. ")")
    check(Sim.Fingerprint() == nil, "no fingerprint from hidden values")
    ns.Data.Changed("lootSim")
    g = L.Gain(STR_RING)
    check(g == ns.UNKNOWN, "a gain is ?")
    -- Plain again (combat over): read fresh, the same setup as before.
    for _, n in ipairs(names) do _G[n] = saved[n] end
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    Sim.Invalidate()
    check(Sim.Fingerprint() == fp, "after combat: the plain setup again, nothing hidden kept")
end

---------------------------------------------------------------------------
-- One conversion of an item's ratings, in the rules: a Forever item with hit rating 10 is
-- exactly 1.0 % hit in the fight's stats (not 0.1 %, not 10 %), whether its keys come as the
-- game's (ITEM_MOD_HIT_RATING_SHORT) or raw (hitRating); crit rating 14 is 1.0 % crit; a spell crit
-- rating item is played at both ends of its conversion (10 or 14 to 1 %).
---------------------------------------------------------------------------
scenarios.sim_core_rating_once = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    MOCK.items[990951] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_HIT_RATING_SHORT = 10 } }
    local s = T.simSetups.warrior(Sim, "arms", "2h")
    local a = Sim.WithItem(s, 990951, 11)
    check(a and approx(a.stats.hit - s.stats.hit, 1.0, 1e-9), "hit rating 10: 1.0 % hit, got " .. tostring(a and (a.stats.hit - s.stats.hit)))
    -- Raw keys, as an item reader may pass them.
    local b = Sim.Copy(s)
    b.model, b.classStats = s.model, s.classStats
    Sim.AddStats(b, { hitRating = 10 }, 1)
    check(approx(b.stats.hit - s.stats.hit, 1.0, 1e-9), "raw hitRating 10: 1.0 % hit, got " .. tostring(b.stats.hit - s.stats.hit))
    local c = Sim.Copy(s)
    c.model, c.classStats = s.model, s.classStats
    Sim.AddStats(c, { critRating = 14 }, 1)
    check(approx(c.stats.crit - s.stats.crit, 1.0, 1e-9), "raw critRating 14: 1.0 % crit")
    check(not Sim.Rules.Ranged("stats.critRatingPerPct") and Sim.Rules.Ranged("stats.spellCritRatingPerPct"), "crit firm, spell crit ranged")
    check(approx(Sim.EstimateDelta({ hitRating = 10 }, {}, { hit = { w = 10, err = 0 } }, 1000), 1.0, 1e-9), "the estimate: once")
    -- A spell crit rating ring for a fire mage against a spell power ring about as good: both get the
    -- conversion's ends (10 or 14 rating to 1 %).
    local m = T.simSetups.caster(Sim, "MAGE", "fire")
    MOCK.items[990952] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_CRIT_SPELL_RATING_SHORT = 14 } }
    MOCK.items[990953] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_SPELL_POWER_SHORT = 12 } }
    local res = Sim.Execute(m, { fights = 200, minFights = 200, seed = 9, variant = "fireball", items = { { 990952, 11 }, { 990953, 11 } } })
    local crit
    for _, g in ipairs(res.gains) do if g.item == 990952 then crit = g end end
    local r = crit and crit.range and crit.range["stats.spellCritRatingPerPct"]
    check(r and r.low > r.high, string.format("the spell crit ring at 10 and at 14 rating a percent: %.2f%% / %.2f%% (%s)",
        r and r.low or 0, r and r.high or 0, crit and string.format("%.2f +- %.2f", crit.pct, crit.err) or "?"))
end

---------------------------------------------------------------------------
-- An item's spell crit rating goes through a conversion that is a range (10 or 14 to 1 %): its
-- stats carry the rating-guess marker ("crit"), the one the item readers mark a gain by. Crit
-- rating (a firm conversion) and Era's spell crit (in percent) carry none.
---------------------------------------------------------------------------
scenarios.sim_core_rating_guess_marker = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    MOCK.items[990956] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_CRIT_SPELL_RATING_SHORT = 14 } }
    MOCK.items[990957] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_CRIT_RATING_SHORT = 14 } }
    local st = Sim.ItemStats(990956)
    check(st and st.ratingGuess == "crit", "spell crit rating: marked as a guessed rate, got " .. tostring(st and st.ratingGuess))
    local cr = Sim.ItemStats(990957)
    check(cr and cr.ratingGuess == nil, "crit rating (14, confirmed): no marker")
    check(Sim.Rules.RatingGuess({ spellCritRating = 14 }) == "crit", "raw spell crit rating too")
    check(Sim.Rules.RatingGuess({ crit = 1 }) == nil and Sim.Rules.RatingGuess(nil) == nil, "nothing else")
    -- The kept answer follows the rule: its ends made equal, no range, no marker; put back, marked.
    local side = Sim.Rules.ENTRIES["stats.spellCritRatingPerPct"].forever
    local lo = side.lo
    side.lo = side.hi
    local same = Sim.Rules.RatingGuess({ spellCritRating = 14 })
    side.lo = lo
    check(same == nil, "the conversion's ends equal: no marker, got " .. tostring(same))
    check(Sim.Rules.RatingGuess({ spellCritRating = 14 }) == "crit", "its range back: marked again")
    ns = boot(11509)
    Sim = ns.Sim
    MOCK.items[990956] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_CRIT_SPELL_RATING_SHORT = 1 } }
    st = Sim.ItemStats(990956)
    check(st and st.ratingGuess == nil, "Era: spell crit in percent, no marker")
end

---------------------------------------------------------------------------
-- A talent range in the estimate: the weights measured at the talent's ends flip an estimate.
---------------------------------------------------------------------------
scenarios.sim_core_talent_estimate_flip = function()
    local ns = gameWarrior(16001)
    local Sim, L = ns.Sim, ns.Loot
    local fp, mv = Sim.Fingerprint()
    local name = "talent.WARRIOR.deepWounds"
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { str = { w = 1, err = 0.01, wd = 1, errd = 0.01, rules = { names = { name } },
            range = { [name] = { wLow = -1, wHigh = 3 } } }, ap = { w = 0.5, err = 0.01, wd = 0.5, errd = 0.01 } } })
    MOCK.equipped[11] = MOCK.ItemLink(AP_RING, "AP Ring")
    MOCK.equipped[12] = MOCK.ItemLink(AP_RING, "AP Ring")
    ns.Data.Changed("lootSim")
    local g = L.Gain(STR_RING)
    check(type(g) == "table" and g.est and g.ruleFlip, "a talent range flips the estimate")
end

---------------------------------------------------------------------------
-- Best in Slot keeps the marks: a saved gain a rule flips is "±?" there, the search never takes a
-- flipping gain as a firm win, and a slot's flip survives the saved result.
---------------------------------------------------------------------------
scenarios.sim_core_bis_marks = function()
    local ns = gameWarrior(16001)
    local Sim, B = ns.Sim, ns.LootBis
    local fp, mv = B.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        rules = { names = { "rage.white.k2h" }, families = { rage = true } },
        gains = { { item = STR_RING, slot = 11, pct = 1.3, err = 0.3, dps = 6.5, rangeFlips = { ["rage.white.k2h"] = true } } } })
    ns.Data.Changed("lootSim")
    local _, _, _, g = B.Gain(STR_RING, 11)
    local text = tostring((B.GainFmt(g)))
    check(text:find("\194\177?", 1, true), "Best in Slot's cell: " .. text)
    check(#B.Wins({ gains = { { combo = true, pct = 2, err = 0.2, rangeFlips = { x = true } },
        { combo = true, pct = 1.5, err = 0.2, rankFlips = { y = true } }, { combo = true, pct = 1, err = 0.2 } } }) == 1,
        "a flipping gain is no firm win")
    check(tostring((B.GainFmt(B.SimGain(1.2, 0.2, true)))):find("\194\177?", 1, true), "a search's own flipping figure")
    B.SaveResult({ band = "L60", slots = { [11] = { item = STR_RING, pct = 1.3, err = 0.3, flip = true } }, total = 2, err = 0.3 })
    local back = B.Result("L60")
    check(back and back.slots[11] and back.slots[11].flip, "the slot's flip is saved")
end

---------------------------------------------------------------------------
-- Might of Stormwind (460939, a Forever world buff: 15 % haste to spells and attacks, 10 mana per
-- 5 s, no effect in a raid instance): taken off the sheet under "None", kept once under "Your
-- current buffs", never in a raid fight; an item's gain is the same with it up or not.
---------------------------------------------------------------------------
scenarios.sim_core_might_of_stormwind = function()
    local ns = gameWarrior(16001)
    local Sim, B = ns.Sim, ns.Sim.Buffs
    UnitFactionGroup = function() return "Alliance", "Alliance" end
    C_TooltipInfo = { GetItemByID = function(id)
        if id == SWORD then return { lines = { { leftText = "225 - 338 Damage", rightText = "Speed 3.00" } } } end
        return { lines = {} }
    end }
    local MOS = 460939
    -- With the buff up the sheet swings the 3.00 weapon every 2.609 s.
    UnitAttackSpeed = function() return 2.609 end
    MOCK.units.player.buffs = { { spellId = MOS, name = "Might of Stormwind" } }
    Sim.Invalidate()
    local s = Sim.CurrentSetup()
    check(s and s.mh and approx(s.mh.speed, 3.0, 1e-9) and math.abs(s.stats.haste) < 0.05,
        string.format("None: the base 3.00 swing, no haste left (%.3f, %.2f %%)", s and s.mh and s.mh.speed or 0, s and s.stats.haste or 0))
    local cur = Sim.CurrentSetup({ mods = { preset = "current" } })
    check(cur and approx(cur.stats.haste, 15, 0.05), "your current buffs: its 15 % once, got " .. tostring(cur and cur.stats.haste))
    -- Switched on (Custom) in the open world: on; inside a raid instance: no effect.
    MOCK.units.player.buffs = {}
    UnitAttackSpeed = function() return 3.0 end
    Sim.Invalidate()
    local on = Sim.CurrentSetup({ mods = { preset = "custom", on = { mightOfStormwind = true } } })
    check(on and approx(on.stats.haste, 15, 1e-9), "switched on: 15 % haste")
    check(on and approx(Sim.Prepare(on, "ms_ww").castMul, 1 / 1.15, 1e-9), "and casts / 1.15")
    MOCK.instance = { "Molten Core", "raid" }
    Sim.Invalidate()
    local raid = Sim.CurrentSetup({ mods = { preset = "custom", on = { mightOfStormwind = true } } })
    check(raid and raid.mods.dropped.mightOfStormwind == "raid" and math.abs(raid.stats.haste) < 1e-9, "inside a raid: no effect")
    local ready = Sim.CurrentSetup({ mods = { preset = "raid" } })
    local inSet
    for _, k in ipairs(ready and ready.mods.active or {}) do if k == "mightOfStormwind" then inSet = true end end
    check(ready and not inSet, "Raid ready never has it")
    MOCK.instance = nil
    check(B.Label(B.Meta("mightOfStormwind")) ~= nil, "named by the client")
    -- An item's gain: the same with the buff up (taken off) as without.
    local function gain(buffUp)
        MOCK.units.player.buffs = buffUp and { { spellId = MOS, name = "Might of Stormwind" } } or {}
        -- The sheet's swing with the buff up, unrounded (the 2.609 above rounds it).
        UnitAttackSpeed = function() return buffUp and 3.0 / 1.15 or 3.0 end
        Sim.Invalidate()
        local st = Sim.CurrentSetup()
        local res = Sim.Execute(st, { fights = 30, minFights = 30, seed = 3, variant = "ms_ww", items = { { STR_RING, 11 } } })
        return res.gains[1].pct
    end
    local a, b = gain(true), gain(false)
    check(approx(a, b, 1e-6), string.format("an item's gain with the buff up %.3f%%, without %.3f%%", a, b))
end

---------------------------------------------------------------------------
-- A gain resting on rules the game has not confirmed lists them with its details (their own
-- [VERIFY] text), shown as it is otherwise.
---------------------------------------------------------------------------
scenarios.sim_core_assumes_note = function()
    local ns = boot(16001)
    local L = ns.Loot
    local note = L.AssumesNote({ pct = 1, err = 0.1, rules = { "rage.white.k2h", "rage.white.glancing", "rage.white.avoided" } })
    check(note and note:find("rage per two-hand swing", 1, true) and note:find("and 1 more", 1, true), "the note: " .. tostring(note))
    check(L.AssumesNote({ rules = { "rage.white.k2h" } }, true):find("^Assumes"), "capitalised when it starts a line")
    check(L.AssumesNote({ pct = 1 }) == nil, "no rules: no note")
    check(L.GainLong({ pct = 1, err = 0.1, rules = { "derived.baseMana" } }):find("Assumes, not yet confirmed: your base mana", 1, true),
        "a table's base mana too, on its own line")
    -- Player-facing words: never a code word.
    local speed = L.AssumesNote({ rules = { "derived.speedBuff" } })
    check(speed and speed:find("Might of Stormwind", 1, true) and not speed:find("speedBuff", 1, true), "the hidden aura's words: " .. tostring(speed))
    local base = L.AssumesNote({ rules = { "derived.baseMana" } })
    check(base and not base:find("baseMana", 1, true), "base mana's words: " .. tostring(base))
    -- A talent's note names the talent (the generated data's [VERIFY] text holds only numbers).
    local t = L.AssumesNote({ rules = { "talent.PALADIN.impSeals" } })
    check(t and t:find("Improved Seals", 1, true) and not t:find("[VERIFY]", 1, true), "a talent's note: " .. tostring(t))
end

---------------------------------------------------------------------------
-- Downranking: a top rank (the client's max level 0: no cap) is never downranked, so a caster at
-- level 60 with top ranks reads no downranking rule; a rank-1 spell (max level 6) at 60 does.
---------------------------------------------------------------------------
scenarios.sim_core_downrank_cap = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    check(Sim.DownrankCap({ maxLevel = 0 }) == nil and Sim.DownrankCap({}) == nil and Sim.DownrankCap({ maxLevel = 6 }) == 6,
        "max level 0 or none: no cap")
    local function names(s, variant)
        local _, list = Sim.Rules.Unconfirmed(Sim.Prepare(s, variant))
        local set = {}
        for _, n in ipairs(list) do set[n] = true end
        return set
    end
    for _, cs in ipairs({ { "PRIEST", "shadow" }, { "WARLOCK", "affliction" }, { "MAGE", "fire" } }) do
        local s = T.simSetups.caster(Sim, cs[1], cs[2])
        local zero = 0
        for _, sp in pairs(s.spells) do if type(sp) == "table" and sp.maxLevel == 0 then zero = zero + 1 end end
        check(zero > 0, cs[1] .. ": the data's top ranks carry max level 0 (" .. zero .. ")")
        check(not names(s)["spell.downrankPenalty"], cs[1] .. " " .. cs[2] .. " at 60 with top ranks: no downranking rule")
        -- One rank 1 spell (max level 6) at level 60: the rule is read.
        local low = Sim.Copy(s)
        low.model, low.classStats = s.model, s.classStats
        for _, sp in pairs(low.spells) do if type(sp) == "table" and sp.eff then sp.maxLevel = 6 break end end
        check(names(low)["spell.downrankPenalty"], cs[1] .. ": a rank-1 spell at 60 reads the downranking rule")
    end
end

---------------------------------------------------------------------------
-- Might of Stormwind inside a raid instance does nothing: with its aura up there the sheet's
-- speed is the game's own, never divided by its 15 % (no -13 % haste), casts too; a hidden answer
-- for the aura there is no guess either.
---------------------------------------------------------------------------
scenarios.sim_core_mos_in_raid = function()
    local ns = gameWarrior(16001)
    local Sim = ns.Sim
    UnitFactionGroup = function() return "Alliance", "Alliance" end
    C_TooltipInfo = { GetItemByID = function(id)
        if id == SWORD then return { lines = { { leftText = "225 - 338 Damage", rightText = "Speed 3.00" } } } end
        return { lines = {} }
    end }
    MOCK.instance = { "Molten Core", "raid" }
    MOCK.units.player.buffs = { { spellId = 460939, name = "Might of Stormwind" } }
    UnitAttackSpeed = function() return 3.0 end   -- no effect inside: the weapon's own speed
    Sim.Invalidate()
    local s = Sim.CurrentSetup()
    check(s and math.abs(s.stats.haste) < 1e-9 and math.abs(s.stats.castHaste or 0) < 1e-9,
        string.format("in a raid with the aura up: haste unchanged (%.2f %%)", s and s.stats.haste or -99))
    check(s and approx(s.mh.speed, 3.0, 1e-9), "the weapon's own swing")
    check(s and approx(Sim.Prepare(s, "ms_ww").castMul, 1, 1e-9), "casts at their own speed")
    local known
    for _, id in ipairs(s and s.buffs.subtracted or {}) do if id == 460939 then known = true end end
    check(known and s.buffs.unknown == 0, "the aura is known (no 'current buffs' label)")
    -- The aura hidden there: no speed guess (it does nothing inside).
    local get = C_UnitAuras.GetPlayerAuraBySpellID
    C_UnitAuras.GetPlayerAuraBySpellID = function(id) if id == 460939 then error("hidden") end return get(id) end
    Sim.Invalidate()
    s = Sim.CurrentSetup()
    local guess
    for _, d in ipairs(s and s.derived or {}) do if d == "speedBuff:hidden" then guess = true end end
    check(s and not guess, "a hidden aura inside a raid: no speed guess")
    C_UnitAuras.GetPlayerAuraBySpellID = get
    -- Outside: taken off as before.
    MOCK.instance = nil
    UnitAttackSpeed = function() return 3.0 / 1.15 end
    Sim.Invalidate()
    s = Sim.CurrentSetup()
    check(s and math.abs(s.stats.haste) < 0.05 and approx(s.mh.speed, 3.0, 1e-6), "outside: taken off the sheet")
end

---------------------------------------------------------------------------
-- A hidden answer for Might of Stormwind's aura (outside a raid): the speed is a guess with two
-- ends (the sheet as read, or with the buff's haste the other way), recorded on the setup, read by
-- the run and played by the range pass for a gain near zero.
---------------------------------------------------------------------------
scenarios.sim_core_speed_buff_hidden = function()
    local ns = gameWarrior(16001)
    local Sim = ns.Sim
    local get = C_UnitAuras.GetPlayerAuraBySpellID
    C_UnitAuras.GetPlayerAuraBySpellID = function(id) if id == 460939 then error("hidden") end return get(id) end
    MOCK.instance = nil
    Sim.Invalidate()
    local s = Sim.CurrentSetup()
    local rec
    for _, d in ipairs(s and s.derived or {}) do if d == "speedBuff:hidden" then rec = true end end
    check(rec, "recorded on the setup")
    local _, names = Sim.Rules.Unconfirmed(Sim.Prepare(s, "ms_ww"))
    local read
    for _, n in ipairs(names) do if n == "derived.speedBuff" then read = true end end
    check(read, "the run reads it: " .. table.concat(names, ","))
    check(Sim.Rules.Ranged("derived.speedBuff") and Sim.Rules.Tag("derived.speedBuff") == "guess", "a guess with two ends")
    -- A ring with nothing on it (a gain of zero: a flip candidate): the guess's other end is played.
    MOCK.items[990961] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = {} }
    local res = Sim.Execute(s, { fights = 30, minFights = 30, seed = 5, variant = "ms_ww", items = { { 990961, 11 } } })
    local g = res.gains[1]
    check(g and g.range and g.range["derived.speedBuff"], "its other end is played")
    local listed
    for _, n in ipairs(res.rules and res.rules.names or {}) do if n == "derived.speedBuff" then listed = true end end
    check(listed, "and listed with the result")
    C_UnitAuras.GetPlayerAuraBySpellID = get
    -- Answered (no aura): no guess.
    Sim.Invalidate()
    s = Sim.CurrentSetup()
    rec = nil
    for _, d in ipairs(s and s.derived or {}) do if d == "speedBuff:hidden" then rec = true end end
    check(s and not rec, "an answered aura: no guess")
end

---------------------------------------------------------------------------
-- A gain's unconfirmed rule that the run's record does not name survives the save ("@").
---------------------------------------------------------------------------
scenarios.sim_core_rule_token_saved = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    Sim.Save({ fp = "fp-at", model = 7, dps = 500, err = 1, fights = 30, shares = { white = 1 }, outcomes = {}, weights = {},
        gains = { { item = STR_RING, slot = 11, pct = 1.0, err = 0.1, dps = 5, rules = { names = { "rage.white.k2h" } } } } })
    local g = Sim.Gain(STR_RING, 11, "fp-at", 7)
    local has
    for _, n in ipairs(g and g.rules or {}) do if n == "rage.white.k2h" then has = true end end
    check(has, "the gain's own rule is read back: " .. table.concat(g and g.rules or {}, ","))
    check(g and not g.ruleFlips, "named, not a flip")
end

-- A saved gain counted at the maximum weapon skill carries its mark to the gain readers (Loot.Gain):
-- the state, the skill line, the maximum and yours; a gain without one has none.
scenarios.sim_core_skill_mark_read = function()
    local ns = gameWarrior(16001)
    local Sim, L = ns.Sim, ns.Loot
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        gains = { { item = STR_RING, slot = 11, pct = 1.3, err = 0.3, dps = 6.5, flags = "wsk=unknown/1/300/" },
            { item = AP_RING, slot = 11, pct = 0.8, err = 0.3, dps = 4, flags = "wsk=low/5/300/280" },
            { item = HIT_RING, slot = 11, pct = 0.5, err = 0.3, dps = 2.5 } } })
    ns.Data.Changed("lootSim")
    local g = L.Gain(STR_RING)
    check(type(g) == "table" and g.pct == 1.3 and g.skillMark == "unknown" and g.skillLine == "Two-Handed Axes"
        and g.skillMax == 300 and g.skillReal == nil, "unknown: marked, the gain as computed: " .. tostring(g and g.skillMark))
    local a = L.Gain(AP_RING)
    check(type(a) == "table" and a.skillMark == "low" and a.skillLine == "Two-Handed Maces" and a.skillMax == 300
        and a.skillReal == 280, "lower: marked with yours: " .. tostring(a and a.skillReal))
    check(L.SkillMarkText(a) == "Counted as if your Two-Handed Maces skill were 300. Yours is 280, so the real gain is a little lower.",
        "its line from the read gain")
    local h = L.Gain(HIT_RING)
    check(type(h) == "table" and h.skillMark == nil and L.SkillMarkText(h) == nil, "no mark: none")
end

---------------------------------------------------------------------------
-- The estimate's flip checks, from fixed numbers: the procs' share counts at both ends, a spell
-- crit rating item is played at both ends of its conversion, an item's crit rating is converted.
---------------------------------------------------------------------------
scenarios.sim_core_estimate_ends = function()
    local ns = boot(16001)
    local Sim, L = ns.Sim, ns.Loot
    -- +10 Strength at a talent's ends: -1.0 % and -0.2 %; the item's proc adds +0.5 %: -0.5 / +0.3, a flip.
    local st = { wfull = { str = { w = 1, err = 0, wd = 1, errd = 0 } }, dps = 100,
        wRanges = { ["talent.WARRIOR.deepWounds"] = { str = { low = -0.1, high = -0.02 } } } }
    local f = L.EstimateFlips(st, { str = 10 }, {}, 0.1, 0.5)
    check(f and f[1] == "talent.WARRIOR.deepWounds", "the proc's share moves both ends across zero")
    check(L.EstimateFlips(st, { str = 10 }, {}, 0.1, 0) == nil, "without the proc: both ends below zero, no flip")
    -- A spell crit rating ring (14) in place of 12 spell power, 10 DPS per % spell crit, 1 per spell power:
    -- +0.2 % at 10 rating a percent, -0.2 % at 14.
    local w = { scrit = { w = 10, err = 0 }, sp = { w = 1, err = 0 } }
    -- The rating is the raw key (Forever's GetItemStats); a short "scrit" is already a percent.
    f = L.EstimateFlips({ wfull = w, dps = 1000 }, { spellCritRating = 14 }, { sp = 12 }, 0.01, 0)
    check(f and f[1] == "stats.spellCritRatingPerPct", "the spell crit conversion's ends flip it")
    f = L.EstimateFlips({ wfull = w, dps = 1000 }, { scrit = 1 }, { sp = 12 }, 0.01, 0)
    check(f == nil, "a percent has no conversion to flip")
    -- Crit rating 14: 1.0 % crit in the estimate (raw key); a short "crit" is the percent itself.
    check(approx(Sim.EstimateDelta({ crit = 1 }, {}, { crit = { w = 10, err = 0 } }, 1000), 1.0, 1e-9),
        "+1 % crit: 1.0 %, got " .. tostring(Sim.EstimateDelta({ crit = 1 }, {}, { crit = { w = 10, err = 0 } }, 1000)))
    check(approx(Sim.EstimateDelta({ critRating = 14 }, {}, { crit = { w = 10, err = 0 } }, 1000), 1.0, 1e-9), "raw crit rating 14: 1.0 %")
end

---------------------------------------------------------------------------
-- Narrow rules are not played: the main-hand and off-hand rage factors (1 % wide) are read by a
-- dual-wield warrior's run but get no range end, even for a gain near zero.
---------------------------------------------------------------------------
scenarios.sim_core_narrow_skip = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    check(Sim.Rules.Width("rage.white.kMH") < Sim.RANGE_NARROW and Sim.Rules.Ranged("rage.white.kMH"), "the main-hand factor: ranged, narrow")
    local s = T.simSetups.warrior(Sim, "fury", "dw")
    MOCK.items[990962] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = {} }
    local _, names = Sim.Rules.Unconfirmed(Sim.Prepare(s))
    local reads
    for _, n in ipairs(names) do if n == "rage.white.kMH" then reads = true end end
    check(reads, "the run reads it: " .. table.concat(names, ","))
    local res = Sim.Execute(s, { fights = 30, minFights = 30, seed = 8, items = { { 990962, 11 } } })
    local g = res.gains[1]
    check(g and g.pct, "a gain")
    check(not (g.range and (g.range["rage.white.kMH"] or g.range["rage.white.kOH"])), "no end played for the narrow factors")
end

---------------------------------------------------------------------------
-- Best in Slot's flips on every path: the search's result (Conclude) keeps a slot's flip, the
-- Sheet's total and the Planner's compare card mark it (never "best"), and B.Gain's own paths (a
-- saved simulation, the quiet estimate) keep their flips when Loot.Gain has nothing.
---------------------------------------------------------------------------
scenarios.sim_core_bis_flip_paths = function()
    local ns = gameWarrior(16001)
    local Sim, B, L, UI = ns.Sim, ns.LootBis, ns.Loot, ns.LootUI
    MOCK.Tick(6)
    -- Conclude: the slot's flip from the search's own gain.
    local key = STR_RING .. ":11"
    local ctx = { set = { [11] = STR_RING }, base = { items = {}, model = Sim.ModelFor("WARRIOR"), spec = "arms" },
        full = { [key] = { pct = 1.2, err = 0.3, rangeFlips = { ["rage.white.k2h"] = true } } }, fullOH = {},
        level = 60, band = B.Band(), baseDps = 500, baseErr = 1, log = {}, save = false }
    B.Conclude(ctx, 506, 1)
    check(ctx.result and ctx.result.slots[11] and ctx.result.slots[11].flip, "the search's result keeps the slot's flip")
    ctx.full[key].rangeFlips, ctx.full[key].rankFlips = nil, { ["rage.white.k2h"] = true }
    B.Conclude(ctx, 506, 1)
    check(ctx.result.slots[11].flip, "a rank flip too")
    -- The Sheet's total and the compare card.
    B.SaveResult({ band = B.Band(), slots = { [11] = { item = STR_RING, pct = 1.2, err = 0.3, flip = true } }, total = 2, err = 0.3, dps = 510 })
    check(B.TotalFlip(B.Result()) and not B.TotalFlip({ slots = { [11] = { pct = 1 } } }), "the total's flip")
    UI.ShowPage("bis", "Sheet")
    local v = B.View()
    B.PickSet("bis")
    UI.Refresh()
    check(plain(v.total:GetText()):find("\194\177?", 1, true), "the Sheet's total is marked: " .. plain(v.total:GetText()))
    local rows = B.CompareRows()
    local bis = rows[4]
    check(bis and bis.flip and not bis.best, "the compare card's Best in Slot row: flipped, never best")
    UI.ShowPage("bis", "Planner")
    v.compare:Fill()
    local text = plain(v.compare.rows[4].value:GetText())
    check(text:find("\194\177?", 1, true), "the card shows the mark: " .. text)
    check(not plain(v.compare.rows[4].label:GetText()):find("best", 1, true), "and no 'best'")
    -- B.Gain with Loot.Gain stubbed to "run": the saved simulation's flip.
    local fp, mv = B.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        gains = { { item = STR_RING, slot = 11, pct = 1.3, err = 0.3, dps = 6.5, rangeFlips = { ["rage.white.k2h"] = true } } } })
    local gain = L.Gain
    L.Gain = function() return nil, "run" end
    local _, _, kind, g = B.Gain(STR_RING, 11)
    check(kind == "sim" and g and g.ruleFlips and g.ruleFlips[1] == "rage.white.k2h", "the saved simulation's flip")
    -- No saved gain: the quiet estimate's flips (weights measured at a rule's ends).
    MOCK.equipped[11] = MOCK.ItemLink(AP_RING, "AP Ring")
    MOCK.equipped[12] = MOCK.ItemLink(AP_RING, "AP Ring")
    Sim.Invalidate()
    ns.Data.Changed("lootSim")
    fp, mv = B.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        rules = { names = { "rage.white.k2h" }, families = { rage = true } },
        weights = { str = { w = 1, err = 0.01, wd = 1, errd = 0.01,
            rules = { names = { "rage.white.k2h" } }, range = { ["rage.white.k2h"] = { wLow = -1, wHigh = 3 } } },
            ap = { w = 0.5, err = 0.01, wd = 0.5, errd = 0.01 } } })
    check(Sim.Gain(STR_RING, 11, fp, mv) == nil, "no saved gain for this gear")
    _, _, kind, g = B.Gain(STR_RING, 11)
    check(kind == "estimate" and g and g.ruleFlips and g.ruleFlips[1] == "rage.white.k2h",
        "the quiet estimate's flip: " .. tostring(kind) .. " " .. tostring(g and g.ruleFlips and g.ruleFlips[1]))
    L.Gain = gain
end
