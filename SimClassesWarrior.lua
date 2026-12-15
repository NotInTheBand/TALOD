-- TALOD - the Warrior model for the simulator (Sim.lua): Arms and Fury
-- (and Protection as a damage-only sim of its talents), with a two-hand
-- weapon or two weapons. It is the reference model: loot-sim-model-guide
-- in the developer notes walks through it.
--
-- How a warrior fights here (sources in docs/DATA.md, "Warrior model"):
--  * white swings with each weapon on their own timers; rage from white
--    hits by the client's rule (Sim.Rules: Era from the damage dealt, Forever
--    from the weapon's speed, twice on a crit); Heroic Strike replaces the
--    next main-hand swing and, while queued, the off hand loses its
--    dual-wield miss penalty;
--  * one priority list per variant: Execute below 20 % health, Battle Shout
--    kept up, Mortal Strike / Bloodthirst on cooldown, Whirlwind, Overpower
--    after a dodge, Slam, Heroic Strike over a rage threshold; Bloodrage and
--    Death Wish on cooldown;
--  * talents that change damage or rage: Two-Handed Weapon Specialization,
--    Impale, Deep Wounds, Flurry, Unbridled Wrath, Dual Wield
--    Specialization, Improved Heroic Strike / Execute / Slam / Overpower /
--    Battle Shout, Anger Management, Sword Specialization, the Forever mace
--    talent's armor penetration. Crit talents (Cruelty, Axe Specialization)
--    and stance crit are already in the crit your sheet shows.
-- The target is 20 % from its end for the last fifth of the fight (health
-- falls evenly). Stances are not modelled: each variant names the stance
-- its abilities need (Battle: Overpower; Berserker: Whirlwind).

local ADDON_NAME, ns = ...
local Sim = ns.Sim
if not Sim then return end

local max, min = math.max, math.min
local Rand = Sim.Rand
local MISS, DODGE, PARRY, CRIT, HIT, BLOCK = Sim.MISS, Sim.DODGE, Sim.PARRY, Sim.CRIT, Sim.HIT, Sim.BLOCK
local R_YELLOW, R_PROC, R_MH = Sim.R_YELLOW, Sim.R_PROC, Sim.R_MH

local W = {
    class = "WARRIOR",
    -- 2: Sword Specialization swings the main hand; 3: a crit keeps all 3 Flurry charges,
    -- your own Improved Battle Shout leaves the sheet with the shout; 5: Forever rage from
    -- the weapon's speed (Sim.Rules).
    version = 5,
    specs = { arms = "Arms", fury = "Fury", prot = "Protection" },
    damageOnly = { prot = true },
    needsWeapon = true,                     -- every rotation swings the main hand
    weightStats = { "ap", "crit", "hit", "str", "agi", "skill" },
}

local EXECUTE_PHASE = 0.8         -- the last fifth of the fight: target under 20 % health
local BATTLE_SHOUT_TIME = 120     -- s (the shout's duration, Classic)
local DEATH_WISH_TIME = 30        -- s
local DEEP_WOUNDS_TIME, DEEP_WOUNDS_TICK = 12, 3
local OVERPOWER_WINDOW = 5        -- s after a dodge
local FLURRY_SWINGS = 3
local BLOODRAGE_NOW, BLOODRAGE_TICKS = 10, 10   -- rage at once, then 1 a second for 10 s
local ANGER_TICK = 3              -- s

-- The value of the first effect of `kinds` on a spell entry ({ effect, aura, low, high, ... }).
local function Effect(entry, ...)
    if not entry then return nil end
    for _, e in ipairs(entry.eff or {}) do
        for i = 1, select("#", ...) do
            if e[1] == select(i, ...) then return (e[3] + e[4]) / 2, e end
        end
    end
    return nil
end

-- Rage cost (whole points) with the talent that lowers it, unless the game
-- already reported the cost (talents included).
local function Cost(setup, key, talent)
    local e = setup.spells[key]
    if not e then return nil end
    local c = (e.cost or 0) / 10
    if talent and not e.costGame then c = c + (setup.tv[talent] or 0) / 10 end
    return max(0, c)
end

-- Spells only a talent teaches.
local TALENT_SPELL = { mortalStrike = "mortalStrike", bloodthirst = "bloodthirst", deathWish = "deathWish" }

local function RankIndex(class, key, id)
    local c = Sim.ClientData()
    for i, e in ipairs(c and c.spells[class] and c.spells[class][key] or {}) do
        if e.id == id then return i end
    end
    return nil
end

---------------------------------------------------------------------------
-- Spec and variants
---------------------------------------------------------------------------
function W.Spec(setup)
    local t = setup.talents or {}
    if (t.mortalStrike or 0) > 0 then return "arms", false end
    if (t.bloodthirst or 0) > 0 then return "fury", false end
    -- Classic trees: the one with the most points (Arms, Fury, Protection).
    local read = ns.Conditions and ns.Conditions.ReadTalents and ns.Conditions.ReadTalents()
    if read and read.tabs and #read.tabs >= 3 then
        local best, bestN = nil, 0
        for i, key in ipairs({ "arms", "fury", "prot" }) do
            local n = read.tabs[i].spent or 0
            if n > bestN then best, bestN = key, n end
        end
        if best then return best, false end
    end
    -- No talents to go by: the weapons say what you play, marked unclear ("which spec?").
    local ohKind = setup.items and setup.items[17] and Sim.WeaponKind(setup.items[17])
    if ohKind == "shield" then return "prot", true end
    if setup.oh then return "fury", true end
    return "arms", true
end

W.VARIANTS = {
    arms = { { "ms_ww", "Mortal Strike, Whirlwind (Berserker stance), Heroic Strike over 50 rage" },
             { "ms_slam", "Mortal Strike, Overpower, Slam (Battle stance), Heroic Strike over 60 rage" } },
    fury = { { "bt_ww_40", "Bloodthirst, Whirlwind, Heroic Strike over 40 rage" },
             { "bt_ww_60", "Bloodthirst, Whirlwind, Heroic Strike over 60 rage" } },
    prot = { { "dmg_50", "Strongest attacks you know, Heroic Strike over 50 rage (damage only)" } },
}

local VARIANT = {
    ms_ww = { hs = 50, ww = true },
    ms_slam = { hs = 60, slam = true, op = true },
    bt_ww_40 = { hs = 40, ww = true },
    bt_ww_60 = { hs = 60, ww = true },
    dmg_50 = { hs = 50, ww = true },
}

function W.Variants(setup)
    return W.VARIANTS[setup.spec] or W.VARIANTS.arms
end

-- A Battle Shout up when the sim reads you counts as your own: the sheet holds the
-- base x Improved Battle Shout, the amount the model puts back when it shouts
-- (a shout from another warrior with other talents is off by the difference [VERIFY]).
function W.BuffScale(setup, id)
    local imp = setup.tv and setup.tv.impBattleShout or 0
    if imp == 0 then return 1 end
    local c = Sim.ClientData()
    for _, e in ipairs(c and c.spells.WARRIOR and c.spells.WARRIOR.battleShout or {}) do
        if e.id == id then return 1 + imp / 100 end
    end
    return 1
end

---------------------------------------------------------------------------
-- Per run
---------------------------------------------------------------------------
function W.Prepare(setup, variant)
    local v = VARIANT[variant] or VARIANT.ms_ww
    local tv = setup.tv
    -- Talent abilities count when the game says you know them, or your talents have them.
    local sp = {}
    for key, e in pairs(setup.spells) do
        local talent = TALENT_SPELL[key]
        if not talent or e.source == "game" or (setup.talents[talent] or 0) > 0 then sp[key] = e end
    end
    local p = { v = v }
    -- Rage per landed white hit, read once for the run (Sim.Rules.WhiteRage).
    p.rage = Sim.Rules.WhiteRage(setup, p)
    -- Crit damage of abilities: the 100 % bonus raised by Impale.
    p.critMul = 2 + (tv.impale or 0) / 100
    p.twoHandMul = setup.twoHand and (1 + (tv.twoHandSpec or 0) / 100) or 1
    p.ohMul = 0.5 * (1 + (tv.dualWieldSpec or 0) / 100)
    p.flurryMul = 1 + (tv.flurry or 0) / 100
    p.deepWounds = (tv.deepWounds or 0) / 100
    p.unbridled = tv.unbridledWrath or 0
    p.anger = (tv.angerManagement or 0) > 0 and 1 or 0
    p.swordMH = setup.mh and setup.mh.type == "sword" and (tv.swordSpec or 0) or 0
    p.swordOH = setup.oh and setup.oh.type == "sword" and (tv.swordSpec or 0) or 0
    -- Forever's mace talent ignores armor (Era's stuns, not modelled).
    if ns.IS_FOREVER and setup.mh and (setup.mh.type == "mace" or setup.mh.type == "staff") and (tv.maceSpec or 0) > 0 then
        p.armorPen = (tv.maceSpec or 0) / 100
    end
    if sp.heroicStrike then
        p.hs = { cost = Cost(setup, "heroicStrike", "impHeroicStrike"), bonus = Effect(sp.heroicStrike, 17, 58, 121) or 0 }
    end
    if sp.mortalStrike then
        p.ms = { cost = Cost(setup, "mortalStrike"), bonus = Effect(sp.mortalStrike, 121, 58, 17) or 0,
            cd = (sp.mortalStrike.cd or 6000) / 1000 }
    end
    if sp.bloodthirst then
        -- Forever: a flat amount (school damage) plus a share of attack power (the dummy effect);
        -- Era: the share only (in the school-damage effect).
        local flat = Effect(sp.bloodthirst, 2) or 0
        local pct = Effect(sp.bloodthirst, 3)
        if not pct then pct, flat = flat, 0 end
        p.bt = { cost = Cost(setup, "bloodthirst"), flat = flat, pct = pct / 100, cd = (sp.bloodthirst.cd or 6000) / 1000 }
    end
    if sp.whirlwind and v.ww then
        -- Forever's Whirlwind strikes with both weapons (the client's text); Era's with the main hand.
        p.ww = { cost = Cost(setup, "whirlwind"), bonus = Effect(sp.whirlwind, 121) or 0,
            cd = (sp.whirlwind.cd or 10000) / 1000, both = ns.IS_FOREVER and true or false }
    end
    if sp.execute then
        local idx = RankIndex("WARRIOR", "execute", sp.execute.id) or 1
        local _, all = Sim.ClientData()
        local per = all and all.executePerRage and all.executePerRage[idx] or 0
        p.ex = { cost = Cost(setup, "execute", "impExecute"), base = Effect(sp.execute, 3, 2) or 0, per = per }
    end
    if sp.slam and v.slam then
        local cast = (sp.slam.cast or 1500)
        if not sp.slam.castGame then cast = cast + (tv.impSlam or 0) end
        -- Forever's full Improved Slam keeps your swing going; otherwise a Slam restarts it.
        local keep = ns.IS_FOREVER and (setup.talents.impSlam or 0) >= 2
        p.slam = { cost = Cost(setup, "slam"), bonus = Effect(sp.slam, 17, 58) or 0, cast = max(0, cast) / 1000,
            cd = (sp.slam.cd or 0) / 1000, keep = keep }
    end
    if sp.overpower and v.op then
        p.op = { cost = Cost(setup, "overpower"), bonus = Effect(sp.overpower, 121, 58) or 0,
            cd = max(5000, sp.overpower.cd or 5000) / 1000, crit = tv.impOverpower or 0 }
    end
    if sp.battleShout then
        local ap = Effect(sp.battleShout, 6) or 0
        p.bs = { cost = Cost(setup, "battleShout"), ap = ap * (1 + (tv.impBattleShout or 0) / 100) }
    end
    if sp.bloodrage then p.br = { cd = max(1000, sp.bloodrage.cd or 60000) / 1000 } end
    if sp.deathWish and (setup.talents.deathWish or 0) > 0 then
        p.dw = { cost = Cost(setup, "deathWish"), cd = max(1000, sp.deathWish.cd or 180000) / 1000,
            mul = 1 + (tv.deathWish or 20) / 100 }
    end
    -- YellowHit options, made once per run (no table per strike).
    p.hitOpts = { critMul = p.critMul }
    if p.op then p.op.opts = { critMul = p.critMul, critBonus = p.op.crit, noDodge = true } end
    return p
end

---------------------------------------------------------------------------
-- Per fight
---------------------------------------------------------------------------
local function Rage(f, n)
    local r = f.rage + n
    f.rage = r > 100 and 100 or r
end

local function NextSwing(f, timer, w)
    Sim.At(timer, f.t + w.speed / f.hasteMul)
end

-- After a white swing (or the Heroic Strike that replaced it): one Flurry charge used,
-- unless this swing (or anything it set off) refreshed Flurry: a crit leaves all 3
-- charges for the next swings (f.flurryGen counts refreshes; `gen` = before the swing).
local function UseFlurry(f, had, gen)
    if had > 0 and f.flurryGen == gen then
        f.flurry = had - 1
        if f.flurry == 0 then f.hasteMul = f.hasteMul / f.p.flurryMul end
    end
end

local function DeepWoundsTick(f, tm)
    local p = f.p
    Sim.Deal(f, "deepWounds", Sim.Mitigate(f, f.dwTick, true))
    f.dwLeft = f.dwLeft - 1
    if f.dwLeft > 0 then Sim.At(tm, f.t + DEEP_WOUNDS_TICK) end
end

function W.OnWeaponHit(f, hand, outcome, dmg, yellow)
    local p = f.p
    if outcome == DODGE then f.opUntil = f.t + OVERPOWER_WINDOW return end
    if outcome == MISS or outcome == PARRY then return end
    if not yellow then
        -- Era: 7.5 x damage / c; Forever: factor x the weapon's base speed (no damage term),
        -- times critMul on a crit (Era: 1, the crit's damage already doubled it).
        local rg = p.rage
        local r = dmg * rg.perDamage + rg[hand]
        if outcome == CRIT then r = r * rg.critMul end
        if r > 0 then Rage(f, r) end
    end
    if p.unbridled > 0 and not yellow and Rand(f.r[R_PROC]) * 100 < p.unbridled then Rage(f, 1) end
    if outcome == CRIT then
        if p.flurryMul > 1 then
            if f.flurry == 0 then f.hasteMul = f.hasteMul * p.flurryMul end
            f.flurry = FLURRY_SWINGS
            f.flurryGen = f.flurryGen + 1
        end
        if p.deepWounds > 0 then
            f.dwTick = p.deepWounds * Sim.WeaponAverage(f, f.setup.mh) / (DEEP_WOUNDS_TIME / DEEP_WOUNDS_TICK)
            f.dwLeft = DEEP_WOUNDS_TIME / DEEP_WOUNDS_TICK
            Sim.At(f.dwTimer, f.t + DEEP_WOUNDS_TICK)
        end
    end
    local sword = hand == "mh" and p.swordMH or p.swordOH
    if sword > 0 and not f.extraDepth and Rand(f.r[R_PROC]) * 100 < sword then
        f.extraDepth = true
        Sim.WhiteSwing(f, "mh", "extra")             -- extra attacks are main-hand swings, whichever hand procced
        f.extraDepth = nil
    end
end

local function MainSwing(f, tm)
    local p, setup = f.p, f.setup
    local had, gen = f.flurry, f.flurryGen
    f.lastMH = f.t
    if f.hsQueued and p.hs and f.rage >= p.hs.cost then
        f.hsQueued = false
        f.rage = f.rage - p.hs.cost
        local dmg = (Sim.WeaponDamage(f, setup.mh, false, f.r[R_MH]) + p.hs.bonus)
        Sim.YellowHit(f, "heroicStrike", "mh", dmg, p.hitOpts)
    else
        f.hsQueued = false
        Sim.WhiteSwing(f, "mh")
    end
    UseFlurry(f, had, gen)
    -- A Slam that resets the swing cancels this timer while it casts; one that
    -- keeps it (Forever's Improved Slam) lets the swing land mid-cast, and the
    -- next one must still be scheduled, or auto attack stops for the fight.
    if not f.slamming or (p.slam and p.slam.keep) then NextSwing(f, tm, setup.mh) end
end

local function OffSwing(f, tm)
    local had, gen = f.flurry, f.flurryGen
    Sim.WhiteSwing(f, "oh", nil, f.hsQueued and "ohQueued" or nil)
    UseFlurry(f, had, gen)
    NextSwing(f, tm, f.setup.oh)
end

local function SlamLands(f)
    local p, setup = f.p, f.setup
    f.slamming = false
    local dmg = (Sim.WeaponDamage(f, setup.mh, false, f.r[R_YELLOW]) + p.slam.bonus)
    Sim.YellowHit(f, "slam", "mh", dmg, p.hitOpts)
    if not p.slam.keep then NextSwing(f, f.mhTimer, setup.mh) end
end

local function BloodrageTick(f, tm)
    Rage(f, 1)
    f.brLeft = f.brLeft - 1
    if f.brLeft > 0 then Sim.At(tm, f.t + 1) end
end

local function AngerTick(f, tm)
    Rage(f, f.p.anger)
    Sim.At(tm, f.t + ANGER_TICK)
end

local function ShoutEnds(f) f.ap = f.ap - f.bsAP f.bsUp = false end
local function DeathWishEnds(f) f.physMul = f.physMul / f.p.dw.mul end

function W.Start(f)
    local p, setup = f.p, f.setup
    f.rage, f.hsQueued, f.flurry, f.flurryGen, f.opUntil, f.slamming, f.lastMH = 0, false, 0, 0, -1, false, -10
    f.bsUp, f.bsAP, f.dwLeft, f.brLeft = false, 0, 0, 0
    f.ohMul = p.ohMul
    f.physMul = p.twoHandMul
    if p.armorPen then f.armorMul = 1 - Sim.ArmorReduction(setup.target.armor * (1 - p.armorPen), setup.level) end
    f.mhTimer = Sim.Timer(f, MainSwing)
    Sim.At(f.mhTimer, 0)
    if setup.oh then
        f.ohTimer = Sim.Timer(f, OffSwing)
        Sim.At(f.ohTimer, 0.01)
    end
    f.dwTimer = Sim.Timer(f, DeepWoundsTick)
    f.slamTimer = Sim.Timer(f, SlamLands)
    f.brTimer = Sim.Timer(f, BloodrageTick)
    f.bsTimer = Sim.Timer(f, ShoutEnds)
    f.deathTimer = Sim.Timer(f, DeathWishEnds)
    if p.anger > 0 then Sim.At(Sim.Timer(f, AngerTick), ANGER_TICK) end
    Sim.WakeAt(f, f.len * EXECUTE_PHASE)
end

-- Uses a GCD ability that costs rage.
local function Spend(f, cost)
    f.rage = f.rage - cost
    Sim.UseGCD(f, 1.5)
end

function W.Act(f)
    local p, t = f.p, f.t
    if f.slamming then return end
    -- Off the global cooldown.
    if p.br and Sim.Ready(f, "bloodrage") and f.rage <= 80 then
        Rage(f, BLOODRAGE_NOW)
        f.brLeft = BLOODRAGE_TICKS
        Sim.At(f.brTimer, t + 1)
        Sim.Cooldown(f, "bloodrage", p.br.cd)
        Sim.Record(f, "bloodrage", HIT, 0)
    end
    local execute = p.ex and t >= f.len * EXECUTE_PHASE
    if p.hs and not f.hsQueued and not execute and f.rage >= max(p.v.hs, p.hs.cost) then f.hsQueued = true end
    if not Sim.Free(f) then return end
    if p.dw and Sim.Ready(f, "deathWish") and f.rage >= p.dw.cost then
        Spend(f, p.dw.cost)
        f.physMul = f.physMul * p.dw.mul
        Sim.At(f.deathTimer, t + DEATH_WISH_TIME)
        Sim.Cooldown(f, "deathWish", p.dw.cd)
        Sim.Record(f, "deathWish", HIT, 0)
        return
    end
    if p.bs and not f.bsUp and f.rage >= p.bs.cost then
        Spend(f, p.bs.cost)
        f.bsUp, f.bsAP = true, p.bs.ap
        f.ap = f.ap + p.bs.ap
        Sim.At(f.bsTimer, t + BATTLE_SHOUT_TIME)
        Sim.Record(f, "battleShout", HIT, 0)
        return
    end
    local mh = f.setup.mh
    if execute then
        if f.rage >= p.ex.cost then
            local extra = f.rage - p.ex.cost
            f.rage = f.rage - p.ex.cost
            Sim.UseGCD(f, 1.5)
            local oc = Sim.YellowRoll(f, "mh", f.r[R_YELLOW])
            local dmg = 0
            if oc == HIT or oc == CRIT or oc == BLOCK then
                f.rage = 0
                dmg = Sim.Mitigate(f, (p.ex.base + p.ex.per * extra))
                if oc == CRIT then dmg = dmg * p.critMul end
            end
            Sim.Record(f, "execute", oc, dmg)
            W.OnWeaponHit(f, "mh", oc, dmg, true)
            Sim.Procs(f, "mh", oc)
        end
        return
    end
    local strike = p.ms or p.bt
    if strike and Sim.Ready(f, p.ms and "mortalStrike" or "bloodthirst") and f.rage >= strike.cost then
        Spend(f, strike.cost)
        if p.ms then
            Sim.Cooldown(f, "mortalStrike", p.ms.cd)
            local dmg = (Sim.WeaponDamage(f, mh, true, f.r[R_YELLOW]) + p.ms.bonus)
            Sim.YellowHit(f, "mortalStrike", "mh", dmg, p.hitOpts)
        else
            Sim.Cooldown(f, "bloodthirst", p.bt.cd)
            Sim.YellowHit(f, "bloodthirst", "mh", (p.bt.flat + p.bt.pct * f.ap), p.hitOpts)
        end
        return
    end
    -- Keep rage for the big strike when it is about to come back.
    local reserve = 0
    if strike then
        local key = p.ms and "mortalStrike" or "bloodthirst"
        if (f.cd[key] or 0) - t < 1.5 then reserve = strike.cost end
    end
    if p.op and t < f.opUntil and Sim.Ready(f, "overpower") and f.rage >= p.op.cost + reserve then
        Spend(f, p.op.cost)
        f.opUntil = -1
        Sim.Cooldown(f, "overpower", p.op.cd)
        local dmg = (Sim.WeaponDamage(f, mh, true, f.r[R_YELLOW]) + p.op.bonus)
        Sim.YellowHit(f, "overpower", "mh", dmg, p.op.opts)
        return
    end
    if p.ww and Sim.Ready(f, "whirlwind") and f.rage >= p.ww.cost + reserve then
        Spend(f, p.ww.cost)
        Sim.Cooldown(f, "whirlwind", p.ww.cd)
        local dmg = (Sim.WeaponDamage(f, mh, true, f.r[R_YELLOW]) + p.ww.bonus)
        Sim.YellowHit(f, "whirlwind", "mh", dmg, p.hitOpts)
        if p.ww.both and f.setup.oh then
            local odmg = Sim.WeaponDamage(f, f.setup.oh, true, f.r[R_YELLOW]) * f.ohMul
            Sim.YellowHit(f, "whirlwindOH", "oh", odmg, p.hitOpts)
        end
        return
    end
    -- Slam right after a main-hand swing: the restarted swing then loses nothing.
    if p.slam and Sim.Ready(f, "slam") and f.rage >= p.slam.cost + reserve and (p.slam.keep or t - f.lastMH < 0.5) then
        f.rage = f.rage - p.slam.cost
        if p.slam.cd > 0 then Sim.Cooldown(f, "slam", p.slam.cd) end
        Sim.UseGCD(f, 1.5)
        if p.slam.cast > 0 then
            f.slamming = true
            f.castEnd = t + p.slam.cast
            if not p.slam.keep then Sim.Cancel(f.mhTimer) end
            Sim.At(f.slamTimer, f.castEnd)
        else
            SlamLands(f)
        end
        return
    end
end

function W.Finish(f) f.left = f.rage end

Sim.RegisterModel(W)
ns.SimWarrior = W
