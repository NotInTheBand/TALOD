-- TALOD - Rogue, Hunter and Druid models for the simulator (Sim.lua).
--
-- Rogue: Assassination, Combat, Subtlety; daggers (Backstab from behind) or
-- swords, maces and fists (Sinister Strike); Hemorrhage when Subtlety has it.
-- Energy every 2 s, combo points, Slice and Dice, Eviscerate, Rupture,
-- Adrenaline Rush, Blade Flurry, Instant and Deadly Poison as the weapon
-- imbues you wear (the game names them).
-- Hunter: Marksmanship, Beast Mastery, Survival. Auto Shot on its own timer
-- (casts hold it back), Aimed Shot, Multi-Shot, Arcane Shot, Serpent Sting,
-- Hunter's Mark, Aspect of the Hawk, Rapid Fire, Trueshot Aura, mana with the
-- five-second rule; the pet is a second actor with its own swing, focus,
-- Bite and Claw, Frenzy and Bestial Wrath, read from the game when it is out.
-- Druid: Feral (Cat Form) as the damage spec; Balance as a caster; Bear Form
-- and Restoration as damage-only sims of their talents. Feral needs the form
-- you play (its paws and attack power are what the game shows in form).
--
-- Every formula is written from public game-mechanics sources in our own
-- words; base values come from the client's spell tables (SimData.lua), hand
-- values from tools/gen_sim.py ("rogue / hunter / druid"), each sourced in
-- docs/DATA.md ("Rogue, Hunter and Druid models").

local ADDON_NAME, ns = ...
local Sim = ns.Sim
if not Sim then return end

local max, min, floor = math.max, math.min, math.floor
local Rand = Sim.Rand
local MISS, DODGE, PARRY, CRIT, HIT, BLOCK, RESIST = Sim.MISS, Sim.DODGE, Sim.PARRY, Sim.CRIT, Sim.HIT, Sim.BLOCK, Sim.RESIST
local R_MH, R_YELLOW, R_PROC, R_SPELL, R_FIGHT, R_PET, R_DAMAGE =
    Sim.R_MH, Sim.R_YELLOW, Sim.R_PROC, Sim.R_SPELL, Sim.R_FIGHT, Sim.R_PET, Sim.R_DAMAGE
local NATURE, ARCANE = 4, 7
local BINARY = { binary = true }   -- SpellHit options shared by every Instant Poison (no table per proc)

-- Finite-difference steps for the stats only these classes weigh.
Sim.WEIGHT_STEP.rap = Sim.WEIGHT_STEP.rap or 50
Sim.WEIGHT_STEP.int = Sim.WEIGHT_STEP.int or 25

---------------------------------------------------------------------------
-- Shared helpers
---------------------------------------------------------------------------
local function Hand(class)
    local _, all = Sim.ClientData()
    return all and all.classHand and all.classHand[class] or {}
end

-- Average value of the first effect of one of the kinds, its index, the effect.
local function Effect(entry, ...)
    if not entry then return nil end
    for i, e in ipairs(entry.eff or {}) do
        for j = 1, select("#", ...) do
            if e[1] == select(j, ...) then return (e[3] + e[4]) / 2, i, e end
        end
    end
    return nil
end

-- An effect's average value at your level: (low + high) / 2 plus its points
-- per level from the spell's level up to its maximum level (client tables).
local function PointsAt(entry, e, level)
    local v = (e[3] + e[4]) / 2
    local per = e[8] or 0
    if per ~= 0 and (entry.maxLevel or 0) > 0 then
        v = v + per * max(0, min(level, entry.maxLevel) - (entry.level or 0))
    end
    return v
end

-- First effect applying aura `aura` (effect 6, 35 or 65): value, index, effect.
local function Aura(entry, aura)
    if not entry then return nil end
    for i, e in ipairs(entry.eff or {}) do
        if (e[1] == 6 or e[1] == 35 or e[1] == 65) and e[2] == aura then return e[3], i, e end
    end
    return nil
end

-- A spell's detail (duration in s, per-combo-point points, tick period in s).
local function Dur(entry, default)
    local x = entry and entry.x
    return x and x.dur and x.dur / 1000 or default
end
local function Detail(entry, field, i)
    local x = entry and entry.x
    return x and x[field] and x[field][i] or 0
end
local function Period(entry, i, default)
    local v = Detail(entry, "per", i)
    return v > 0 and v / 1000 or default
end

-- Energy / mana cost in whole points (rage in tenths -> whole), unless the
-- game already reported it (talents included).
local function Cost(setup, key, talent)
    local e = setup.spells[key]
    if not e then return nil end
    local c = e.cost or 0
    if e.power == 1 then c = c / 10 end
    if talent and not e.costGame then
        local v = setup.tv[talent] or 0
        c = c + (e.power == 1 and v / 10 or v)
    end
    return max(0, c)
end

local function Cd(entry, default)
    local cd = entry and entry.cd or 0
    if cd <= 0 then cd = default or 0 end
    return cd / 1000
end

local function CastTime(entry)
    local c = entry and entry.cast or 0
    if c < 0 then c = 0 end
    return c / 1000
end

-- A talent-taught spell counts when the game says you know it or your talents have it.
local function Usable(setup, key, talent)
    local e = setup.spells[key]
    if not e then return nil end
    if talent and e.source ~= "game" and (setup.talents[talent] or 0) <= 0 then return nil end
    return e
end

-- The talent tree with the most points (Conditions), as one of `keys`.
local function TreeSpec(keys)
    local read = ns.Conditions and ns.Conditions.ReadTalents and ns.Conditions.ReadTalents()
    if read and read.tabs and #read.tabs >= #keys then
        local best, bestN = nil, 0
        for i, key in ipairs(keys) do
            local n = read.tabs[i].spent or 0
            if n > bestN then best, bestN = key, n end
        end
        return best
    end
    return nil
end

local function Num(v) return type(v) == "number" and v == v and v or nil end

local function NextSwing(f, timer, w)
    Sim.At(timer, f.t + w.speed / f.hasteMul)
end

-- Mana: regen every 2 s; outside the five seconds after a spend, the full
-- rate, inside it the casting rate (setup.stats.regen / regenCast, game).
local function ManaTick(f, tm)
    local st = f.setup.stats
    local rate = (f.t - f.lastSpend >= 5) and (st.regen or 0) or (st.regenCast or 0)
    -- Mana per 5 s from items (st.mp5: what an item swap moves; the sheet's own is in regen).
    f.mana = min(f.manaMax, f.mana + (rate + (st.mp5 or 0) / 5) * 2)
    Sim.At(tm, f.t + 2)
end

local function SpendMana(f, cost)
    f.mana = f.mana - cost
    f.lastSpend = f.t
end

---------------------------------------------------------------------------
-- Rogue
---------------------------------------------------------------------------
local R = {
    -- 2: Sword Specialization swings the main hand; 3: Slice and Dice recast at 5 combo
    -- points, not at 2 ahead of every finisher; 4: Forever Lethality from the rules (Sim.Rules).
    class = "ROGUE", version = 4,
    specs = { assassination = "Assassination", combat = "Combat", subtlety = "Subtlety" },
    damageOnly = {},
    needsWeapon = true,                     -- white swings and weapon-based finishers
    weightStats = { "ap", "crit", "hit", "agi", "str", "skill" },
}

function R.Spec(setup)
    local t = setup.talents or {}
    if (t.adrenalineRush or 0) > 0 or (t.bladeFlurry or 0) > 0 then return "combat", false end
    if (t.hemorrhage or 0) > 0 then return "subtlety", false end
    if (t.sealFate or 0) > 0 or (t.vilePoisons or 0) > 0 then return "assassination", false end
    local tree = TreeSpec({ "assassination", "combat", "subtlety" })
    if tree then return tree, false end
    return "combat", true
end

R.VARIANTS = {
    { "snd_evisc", "Slice and Dice, builder, Eviscerate at 5 combo points" },
    { "snd_rupture", "Slice and Dice, Rupture, then Eviscerate at 5 combo points" },
    { "evisc", "Builder, Eviscerate at 5 combo points (no Slice and Dice)" },
}
function R.Variants() return R.VARIANTS end

-- Agility, Strength and attack power you gain move your sheet through Deadliness.
function R.StatMods(setup, key)
    if key == "ap" then return 1 + (setup.tv.deadliness or 0) / 100 end
    return 1
end

-- Weapon imbues (poisons): the engine reads GetWeaponEnchantInfo's enchant IDs
-- into setup.tempEnchants (game); the ones that are poisons are kept.
function R.ReadGame(setup, read)
    setup.poisons = {}
    local te = setup.tempEnchants or {}
    local c = Sim.ClientData()
    local list = c and c.poisons or {}
    if te.mh and list["e" .. te.mh] then setup.poisons.mh = "e" .. te.mh end
    if te.oh and list["e" .. te.oh] then setup.poisons.oh = "e" .. te.oh end
    setup.sources.poisons = "game"
    return true
end

local function PoisonPlan(setup, key, hand)
    local c = Sim.ClientData()
    local def = key and c and c.poisons and c.poisons[key]
    if not def then return nil end
    local h = Hand("ROGUE")
    local sp = def.spell
    local chance = (def.kind == "instant" and h.instantChance or h.deadlyChance or 0) + (setup.tv.impPoisons or 0)
    local mul = 1 + (setup.tv.vilePoisons or 0) / 100
    local e = sp.eff and sp.eff[1]
    if not e then return nil end
    if def.kind == "instant" then
        return { kind = "instant", chance = chance, lo = e[3] * mul, hi = e[4] * mul }
    end
    return { kind = "deadly", chance = chance, tick = (e[3] + e[4]) / 2 * mul, every = Period(sp, 1, 3),
        dur = Dur(sp, 12), stacks = h.deadlyStacks or 5 }
end

function R.Prepare(setup, variant)
    local tv, h = setup.tv, Hand("ROGUE")
    local p = { variant = variant, rupture = variant == "snd_rupture" }
    p.energyTick, p.energyEvery = h.energyTick or 20, h.energyEvery or 2
    p.energyMax = (h.energyMax or 100) + (tv.vigor or 0)
    p.ohMul = 0.5 * (1 + (tv.dualWieldSpecRogue or 0) / 100)
    p.critMulStrike = 2 + (tv.lethality or 0) / 100
    -- Forever: Lethality's bonus per rank from the rules (the talent data's reading disagrees).
    local lethal = setup.talents and setup.talents.lethality or 0
    if lethal > 0 then
        local per = Sim.Rules.Use(p, "rogue.lethality")
        if type(per) == "table" and per[lethal] then p.critMulStrike = 2 + per[lethal] / 100 end
    end
    p.sealFate, p.relentless, p.ruthless = tv.sealFate or 0, tv.relentless or 0, tv.ruthlessness or 0
    p.relentlessEnergy = h.relentlessEnergy or 25
    p.swordMH = setup.mh and setup.mh.type == "sword" and (tv.swordSpecRogue or 0) or 0
    p.swordOH = setup.oh and setup.oh.type == "sword" and (tv.swordSpecRogue or 0) or 0
    -- Builder: Hemorrhage (Subtlety, when you have it), Backstab with a dagger from behind, else Sinister Strike.
    local hemo = Usable(setup, "hemorrhage", "hemorrhage")
    local dagger = setup.mh and setup.mh.kind == "dagger" and not setup.target.front
    if setup.spec == "subtlety" and hemo then
        -- Forever's Hemorrhage hits harder with a dagger (its third effect, the client's text).
        local pct = Effect(hemo, 31)
        local dpct = dagger and ns.IS_FOREVER and Effect(hemo, 3) or nil
        p.builder = { key = "hemorrhage", cost = Cost(setup, "hemorrhage"), bonus = Effect(hemo, 121, 17, 58) or 0,
            pct = (dpct or pct or 100) / 100, normal = Effect(hemo, 121) ~= nil, critMul = p.critMulStrike }
    elseif dagger and setup.spells.backstab then
        local bs = setup.spells.backstab
        p.builder = { key = "backstab", cost = Cost(setup, "backstab"), bonus = Effect(bs, 121, 58, 17) or 0,
            pct = (Effect(bs, 31) or 100) / 100 * (1 + (tv.opportunity or 0) / 100), normal = true,
            critMul = p.critMulStrike, critBonus = tv.impBackstab or 0 }
    elseif setup.spells.sinisterStrike then
        local ss = setup.spells.sinisterStrike
        p.builder = { key = "sinisterStrike", cost = Cost(setup, "sinisterStrike"), bonus = Effect(ss, 121, 58, 17) or 0,
            pct = 1 + (tv.aggression or 0) / 100, normal = true, critMul = p.critMulStrike }
    end
    local ev = setup.spells.eviscerate
    if ev then
        local base, i = Effect(ev, 2)
        p.evisc = { cost = Cost(setup, "eviscerate"), base = base or 0, per = Detail(ev, "ppr", i or 1),
            ap = h.eviscerateAP or 0, mul = (1 + (tv.impEviscerate or 0) / 100) * (1 + (tv.aggression or 0) / 100) }
    end
    local snd = setup.spells.sliceAndDice
    if snd and variant ~= "evisc" then
        p.snd = { cost = Cost(setup, "sliceAndDice"), haste = 1 + ((Aura(snd, 138) or Aura(snd, 319) or 20) / 100),
            durMul = 1 + (tv.impSliceAndDice or 0) / 100 }
    end
    local rup = setup.spells.rupture
    if rup and p.rupture then
        local tick, i = Effect(rup, 6)
        p.rup = { cost = Cost(setup, "rupture"), tick = tick or 0, per = Detail(rup, "ppr", i or 1),
            every = Period(rup, i or 1, 2), ap = h.ruptureAP or {} }
    end
    local ar = Usable(setup, "adrenalineRush", "adrenalineRush")
    if ar then p.ar = { cd = Cd(ar, 300000), dur = Dur(ar, 15), mul = 1 + (Aura(ar, 110) or 100) / 100 } end
    local bf = Usable(setup, "bladeFlurry", "bladeFlurry")
    if bf then p.bf = { cost = Cost(setup, "bladeFlurry"), cd = Cd(bf, 120000), dur = Dur(bf, 15),
        haste = 1 + ((Aura(bf, 138) or Aura(bf, 319) or 20) / 100) } end
    p.poisonMH = PoisonPlan(setup, setup.poisons and setup.poisons.mh, "mh")
    p.poisonOH = PoisonPlan(setup, setup.poisons and setup.poisons.oh, "oh")
    p.gcd = 1.0
    -- YellowHit options, made once per run (no table per strike).
    if p.builder then p.builder.opts = { critMul = p.builder.critMul, critBonus = p.builder.critBonus } end
    return p
end

local function EnergyTick(f, tm)
    local p = f.p
    f.energy = min(p.energyMax, f.energy + p.energyTick * f.energyMul)
    Sim.At(tm, f.t + p.energyEvery)
end

local function AddCP(f, n)
    local c = f.cp + n
    f.cp = c > 5 and 5 or c
end

local function DeadlyTick(f, tm)
    local p = f.dpPlan
    if f.dpUntil < f.t - 1e-9 or f.dpStacks <= 0 then f.dpStacks = 0 return end
    Sim.Deal(f, "deadlyPoison", p.tick * f.dpStacks)
    if f.t + p.every <= f.dpUntil + 1e-9 then Sim.At(tm, f.t + p.every) else f.dpStacks = 0 end
end

local function Poison(f, pp)
    if not pp or Rand(f.r[R_PROC]) * 100 >= pp.chance then return end
    if pp.kind == "instant" then
        local base = pp.lo + (pp.hi - pp.lo) * Rand(f.r[R_PROC])
        Sim.SpellHit(f, "instantPoison", NATURE, base, 0, BINARY)
    else
        -- Deadly Poison: a hit roll, then one more stack (5 at most) and the timer refreshed.
        if Rand(f.r[R_SPELL]) * 100 >= f.spellHit then Sim.Record(f, "deadlyPoison", RESIST, 0) return end
        f.dpPlan = pp
        if f.dpStacks < pp.stacks then f.dpStacks = f.dpStacks + 1 end
        f.dpUntil = f.t + pp.dur
        if f.dpTimer.at == math.huge then Sim.At(f.dpTimer, f.t + pp.every) end
    end
end

function R.OnWeaponHit(f, hand, outcome, dmg, yellow)
    if outcome == MISS or outcome == DODGE or outcome == PARRY then return end
    local p = f.p
    Poison(f, hand == "mh" and p.poisonMH or p.poisonOH)
    local sword = hand == "mh" and p.swordMH or p.swordOH
    if sword > 0 and not f.extraDepth and Rand(f.r[R_PROC]) * 100 < sword then
        f.extraDepth = true
        Sim.WhiteSwing(f, "mh", "extra")             -- extra attacks are main-hand swings, whichever hand procced
        f.extraDepth = nil
    end
end

local function RogueMain(f, tm) Sim.WhiteSwing(f, "mh") NextSwing(f, tm, f.setup.mh) end
local function RogueOff(f, tm) Sim.WhiteSwing(f, "oh") NextSwing(f, tm, f.setup.oh) end

local function RuptureTick(f, tm)
    Sim.Deal(f, "rupture", Sim.Mitigate(f, f.rupTick, true))
    f.rupLeft = f.rupLeft - 1
    if f.rupLeft > 0 then Sim.At(tm, f.t + f.p.rup.every) end
end

local function SndEnds(f) f.hasteMul = f.hasteMul / f.p.snd.haste f.sndUp = false end
local function ArEnds(f) f.energyMul = 1 end
local function BfEnds(f) f.hasteMul = f.hasteMul / f.p.bf.haste end

function R.Start(f)
    local p, setup = f.p, f.setup
    f.energy, f.cp, f.energyMul = p.energyMax, 0, 1
    f.ohMul = p.ohMul
    f.sndUp, f.sndOnce, f.sndEnd, f.rupLeft, f.rupTick = false, false, -1, 0, 0
    f.dpStacks, f.dpUntil, f.dpPlan = 0, -1, nil
    f.mhTimer = Sim.Timer(f, RogueMain)
    Sim.At(f.mhTimer, 0)
    if setup.oh then
        f.ohTimer = Sim.Timer(f, RogueOff)
        Sim.At(f.ohTimer, 0.01)
    end
    -- The energy tick starts at a random point of its 2 s (its own stream: setups stay paired).
    f.energyTimer = Sim.Timer(f, EnergyTick)
    Sim.At(f.energyTimer, Rand(f.r[R_FIGHT]) * p.energyEvery)
    f.rupTimer = Sim.Timer(f, RuptureTick)
    f.sndTimer = Sim.Timer(f, SndEnds)
    f.arTimer = Sim.Timer(f, ArEnds)
    f.bfTimer = Sim.Timer(f, BfEnds)
    f.dpTimer = Sim.Timer(f, DeadlyTick)
end

-- A finisher landed: Relentless Strikes and Ruthlessness.
local function Finished(f, cp)
    local p = f.p
    if p.relentless > 0 and Rand(f.r[R_PROC]) * 100 < p.relentless * cp then
        f.energy = min(p.energyMax, f.energy + p.relentlessEnergy)
    end
    f.cp = 0
    if p.ruthless > 0 and Rand(f.r[R_PROC]) * 100 < p.ruthless then f.cp = 1 end
end

local function Landed(oc) return oc == HIT or oc == CRIT or oc == BLOCK end

function R.Act(f)
    local p, t = f.p, f.t
    if p.ar and Sim.Ready(f, "adrenalineRush") then
        f.energyMul = p.ar.mul
        Sim.At(f.arTimer, t + p.ar.dur)
        Sim.Cooldown(f, "adrenalineRush", p.ar.cd)
        Sim.Record(f, "adrenalineRush", HIT, 0)
    end
    if not Sim.Free(f) then return end
    if p.bf and Sim.Ready(f, "bladeFlurry") and f.energy >= p.bf.cost then
        f.energy = f.energy - p.bf.cost
        f.hasteMul = f.hasteMul * p.bf.haste
        Sim.At(f.bfTimer, t + p.bf.dur)
        Sim.Cooldown(f, "bladeFlurry", p.bf.cd)
        Sim.UseGCD(f, p.gcd)
        Sim.Record(f, "bladeFlurry", HIT, 0)
        return
    end
    local cp = f.cp
    -- Slice and Dice first: at the pull with any combo points; later at 5 when it
    -- is down (a 2-point Slice and Dice lasts about as long as building 5, so
    -- recasting it early would take every finisher). Then Rupture, then
    -- Eviscerate at 5.
    local sndNow = false
    if p.snd and f.energy >= p.snd.cost then
        if not f.sndOnce then sndNow = cp >= 1
        elseif not f.sndUp then sndNow = cp >= 5 end
    end
    if sndNow then
        f.sndOnce = true
        f.energy = f.energy - p.snd.cost
        Sim.UseGCD(f, p.gcd)
        if not f.sndUp then f.hasteMul = f.hasteMul * p.snd.haste end
        f.sndUp = true
        f.sndEnd = t + (6 + 3 * cp) * p.snd.durMul
        Sim.At(f.sndTimer, f.sndEnd)
        Sim.Record(f, "sliceAndDice", HIT, 0)
        Finished(f, cp)
        return
    end
    if cp >= 5 then
        if p.rup and f.rupLeft <= 0 then
            if f.energy < p.rup.cost then return end
            f.energy = f.energy - p.rup.cost
            Sim.UseGCD(f, p.gcd)
            local oc = Sim.YellowRoll(f, "mh", f.r[R_YELLOW])
            if Landed(oc) then
                local ticks = 3 + cp                      -- 6 + 2 per combo point seconds, a tick every 2 s
                f.rupTick = p.rup.tick + p.rup.per * cp + f.ap * (p.rup.ap[cp] or 0) / ticks
                f.rupLeft = ticks
                Sim.At(f.rupTimer, t + p.rup.every)
                Finished(f, cp)
            end
            Sim.Record(f, "rupture", oc, 0)
            return
        end
        if p.evisc and f.energy >= p.evisc.cost then
            f.energy = f.energy - p.evisc.cost
            Sim.UseGCD(f, p.gcd)
            local e = p.evisc
            local oc = Sim.YellowHit(f, "eviscerate", "mh", (e.base + e.per * cp + e.ap * f.ap * cp) * e.mul)
            if Landed(oc) then Finished(f, cp) end
        end
        return
    end
    local b = p.builder
    if b and f.energy >= b.cost then
        f.energy = f.energy - b.cost
        Sim.UseGCD(f, p.gcd)
        local dmg = (Sim.WeaponDamage(f, f.setup.mh, b.normal, f.r[R_YELLOW]) + b.bonus) * b.pct
        local oc = Sim.YellowHit(f, b.key, "mh", dmg, b.opts)
        if Landed(oc) then
            AddCP(f, 1)
            if oc == CRIT and p.sealFate > 0 and Rand(f.r[R_PROC]) * 100 < p.sealFate then AddCP(f, 1) end
        end
    end
end

function R.Finish(f) f.left = f.energy end

-- /talod probe: what this client answers for the rogue's reads [VERIFY Forever].
function R.ProbeLine(call, setup)
    return "rogue: GetWeaponEnchantInfo=" .. call(GetWeaponEnchantInfo)
        .. "  poisons=" .. tostring(setup and setup.poisons and setup.poisons.mh) .. "/" .. tostring(setup and setup.poisons and setup.poisons.oh)
end

Sim.RegisterModel(R)
ns.SimRogue = R

---------------------------------------------------------------------------
-- Hunter
---------------------------------------------------------------------------
local H = {
    class = "HUNTER",
    -- 2: "+Attack Power" items add ranged AP, Efficiency not on a game-reported cost, Improved
    -- Arcane Shot on the game's base cooldown, Bestial Wrath pays its mana, Trueshot Aura's party
    -- value, mana per 5 from items. 3: Intellect and Spirit fill and refill the mana shots and stings use.
    version = 3,
    specs = { mm = "Marksmanship", bm = "Beast Mastery", sv = "Survival" },
    damageOnly = {},
    weightStats = { "rap", "crit", "hit", "agi", "mp5", "int", "spi" },   -- mp5, int, spi: stings and shots run on mana
}

function H.Spec(setup)
    local t = setup.talents or {}
    if (t.trueshot or 0) > 0 then return "mm", false end
    if (t.bestialWrath or 0) > 0 then return "bm", false end
    local tree = TreeSpec({ "bm", "mm", "sv" })
    if tree then return tree, false end
    return "mm", true
end

H.VARIANTS = {
    { "aimed_multi", "Auto Shot, Aimed Shot, Multi-Shot, pet" },
    { "multi_arcane", "Auto Shot, Multi-Shot, Arcane Shot, Serpent Sting, pet" },
}
function H.Variants() return H.VARIANTS end

function H.StatMods(setup, key)
    if key == "agi" then return 1 + (setup.tv.lightningReflexes or 0) / 100 end
    return 1
end

-- Ranged crit (GetRangedCritChance) follows Agility and crit like melee crit.
function H.OnStat(setup, key, amount)
    local st = setup.stats
    if key == "agi" and setup.agiPerCrit and setup.agiPerCrit > 0 then
        st.rcrit = (st.rcrit or st.crit) + amount / setup.agiPerCrit
    elseif key == "crit" then
        st.rcrit = (st.rcrit or st.crit) + amount
    end
end

-- The pet as the game shows it (out), or a level-based stand-in (hand table).
local function PetFallback(setup)
    local h = Hand("HUNTER")
    local _, all = Sim.ClientData()
    local level = setup.level
    local strs = all and all.petStats and all.petStats.str or {}
    local str = strs[max(1, min(#strs, level))] or 20 + level
    return { level = level, speed = h.petSpeed or 2, min = level * (h.petDamageLow or 0.75),
        max = level * (h.petDamageHigh or 1.25), ap = max(0, str * (h.petApPerStr or 2) + (h.petApBase or -20)),
        mul = (h.petHappy or 1) * (1 + (setup.tv.unleashedFury or 0) / 100), source = "generated" }
end

function H.ReadGame(setup, read)
    local st, src = setup.stats, setup.sources
    -- Ranged weapon (game): the sheet's ranged damage and speed, the bow's own numbers from its tooltip.
    local speed, lo, hi, pos, neg, pct = read(6, UnitRangedDamage, "player")
    local link = setup.links[18]
    local kind, wtype = link and Sim.WeaponKind(link)
    if not (Num(speed) and Num(lo) and Num(hi)) or speed <= 0 or kind ~= "ranged" then return false, "unreadable" end
    pct = (Num(pct) and pct > 0) and pct or 1
    local flat = (Num(pos) or 0) + (Num(neg) or 0)
    local rap = st.rap or 0
    local item, iwhy = Sim.ItemStats(setup.items[18], link)
    local w = { kind = "ranged", type = wtype, id = setup.items[18] }
    if item and item.weapon then
        w.min, w.max, w.speed, w.source = item.weapon.min, item.weapon.max, item.weapon.speed, "game"
        w.haste = w.speed / speed                         -- the quiver's haste
        -- Ammunition: what the sheet shows beyond the bow and attack power, as damage per second.
        local sheetAvg = (lo + hi) / 2 / pct - flat - rap / 14 * w.speed
        w.ammo = max(0, (sheetAvg - (w.min + w.max) / 2) / w.speed)
    else
        w.speed, w.haste, w.ammo, w.source = speed, 1, 0, iwhy == "secret" and "game (sheet, item secret)" or "game (sheet)"
        w.min = max(1, lo / pct - flat - rap / 14 * speed)
        w.max = max(1, hi / pct - flat - rap / 14 * speed)
    end
    setup.ranged = w
    -- An unreadable ranged crit / skill stands in from melee crit / level x 5, labelled.
    local rcrit = Num((read(1, GetRangedCritChance)))
    st.rcrit = rcrit or st.crit
    src.rcrit = rcrit and "game" or "melee crit"
    local rb, rm = read(2, UnitRangedAttack, "player")
    setup.skill.ranged = Num(rb) and (rb + (Num(rm) or 0)) or setup.level * 5
    src.rangedSkill = Num(rb) and "game" or "level"
    -- The pet (game when it is out).
    local out = UnitExists and read(1, UnitExists, "pet")
    local pet
    if out then
        local plevel = Num((read(1, UnitLevel, "pet")))
        local pspeed = Num((read(1, UnitAttackSpeed, "pet")))
        local plo, phi, _, _, ppos, pneg, ppct = read(7, UnitDamage, "pet")
        local pap, papPos, papNeg = read(3, UnitAttackPower, "pet")
        if plevel and pspeed and pspeed > 0 and Num(plo) and Num(phi) and Num(pap) then
            -- An unread damage percent is taken as 1: a guess (Sim.GuessBits: "pet").
            local pctRead = Num(ppct) and ppct > 0
            ppct = pctRead and ppct or 1
            local ap = pap + (Num(papPos) or 0) + (Num(papNeg) or 0)
            local pflat = (Num(ppos) or 0) + (Num(pneg) or 0)
            -- UnitDamage's percent holds the pet's damage auras (happiness, Unleashed Fury) [VERIFY].
            pet = { level = plevel, speed = pspeed, ap = ap, mul = ppct, source = pctRead and "game" or "game (damage % assumed)",
                min = max(1, plo / ppct - pflat - ap / 14 * pspeed), max = max(1, phi / ppct - pflat - ap / 14 * pspeed) }
        end
    end
    pet = pet or PetFallback(setup)
    local h = Hand("HUNTER")
    local share = h.petRapShare and h.petRapShare[ns.IS_FOREVER and "forever" or "era"] or 0
    pet.rapShare = share
    setup.pet = pet
    src.pet, src.ranged = pet.source, w.source
    return true
end

function H.Prepare(setup, variant)
    local tv, h = setup.tv, Hand("HUNTER")
    local sp = setup.spells
    local p = { variant = variant, multiArcane = variant == "multi_arcane" }
    local w = setup.ranged
    p.rangedMul = 1 + (tv.rangedSpec or 0) / 100
    p.critMul = 2 + (tv.mortalShots or 0) / 100
    -- Efficiency lowers shot and sting costs; a cost the game reported already has it.
    local eff = 1 + (tv.efficiency or 0) / 100
    local function ShotCost(key)
        local e = sp[key]
        return (Cost(setup, key) or 0) * ((e and e.costGame) and 1 or eff)
    end
    -- The ranged attack table: no dodge, parry, glancing or block (wowpedia's attack table) [VERIFY].
    local skill = setup.skill.ranged or setup.level * 5
    local tb = Sim.MeleeTable(setup.level, skill, setup.target.level, setup.stats.hit, "yellow", false, false)
    tb.dodge, tb.parry, tb.block, tb.glance = 0, 0, 0, 0
    p.rangedTable = tb
    p.auto = w ~= nil
    if sp.aimedShot and not p.multiArcane then
        local cast = CastTime(sp.aimedShot)
        p.aimed = { cost = ShotCost("aimedShot"), bonus = Effect(sp.aimedShot, 121, 58, 17) or 0,
            cast = cast, cd = Cd(sp.aimedShot, 6000), mul = ns.IS_FOREVER and (1 + (tv.barrage or 0) / 100) or 1 }
    end
    if sp.multiShot then
        p.multi = { cost = ShotCost("multiShot"), bonus = Effect(sp.multiShot, 121, 58, 17) or 0,
            cd = Cd(sp.multiShot, 10000), mul = 1 + (tv.barrage or 0) / 100 }
    end
    -- Forever: Aimed Shot and Multi-Shot share one cooldown (the client's text).
    p.sharedCd = ns.IS_FOREVER and p.aimed ~= nil
    if sp.arcaneShot and p.multiArcane then
        local base, _, e = Effect(sp.arcaneShot, 2)
        -- The game's cooldown is the base one (GetSpellBaseCooldown): the talent always applies.
        local cd = max(1, Cd(sp.arcaneShot, 6000) + (tv.impArcaneShot or 0) / 1000)
        p.arcane = { cost = ShotCost("arcaneShot"), base = base or 0, coef = e and e[6] or 0, cd = cd }
    end
    if sp.serpentSting and p.multiArcane then
        local tick, i, e = Effect(sp.serpentSting, 6)
        p.sting = { cost = ShotCost("serpentSting"), tick = (tick or 0) * (1 + (tv.impSerpentSting or 0) / 100),
            coef = e and e[6] or 0, every = Period(sp.serpentSting, i or 1, 3), dur = Dur(sp.serpentSting, 15) }
    end
    if sp.huntersMark then
        p.mark = { rap = (Aura(sp.huntersMark, 127) or 0) * (1 + (tv.impHuntersMark or 0) / 100),
            cost = (Cost(setup, "huntersMark") or 0) }
    end
    -- Aspect of the Hawk and Trueshot Aura: taken out of your sheet with your buffs, put back here.
    if sp.aspectHawk then
        p.hawk = { rap = Aura(sp.aspectHawk, 124) or 0 }
        if (tv.impAspectHawk or 0) > 0 and sp.quickShots then
            p.quick = { chance = tv.impAspectHawk, haste = 1 + (Aura(sp.quickShots, 140) or 30) / 100, dur = Dur(sp.quickShots, 12) }
        end
    end
    local tsa = Usable(setup, "trueshotAura", "trueshot")
    if tsa then
        -- The party aura's ranged attack power only (area-aura effects 35 / 65), the same
        -- amount the buff table takes off your sheet. Era's client also holds a caster-only
        -- +200 effect (later season data?): not counted [VERIFY in game].
        local rap = 0
        for _, e in ipairs(tsa.eff or {}) do
            if e[2] == 124 and (e[1] == 35 or e[1] == 65) then rap = rap + e[3] end
        end
        p.tsa = { rap = rap }
    end
    if sp.rapidFire then
        p.rapid = { haste = 1 + (Aura(sp.rapidFire, 140) or 40) / 100, dur = Dur(sp.rapidFire, 15), cd = Cd(sp.rapidFire, 300000),
            cost = Cost(setup, "rapidFire") or 0 }
    end
    -- The pet: its own attack table (no talents of yours but crit and damage ones).
    local pet = setup.pet
    if pet then
        p.pet = pet
        p.petTable = Sim.MeleeTable(pet.level, pet.level * 5, setup.target.level, 0, "white", false, false)
        p.petYTable = Sim.MeleeTable(pet.level, pet.level * 5, setup.target.level, 0, "yellow", false, false)
        p.petCrit = (h.petCrit or 5) + (tv.ferocityPet or 0)
        p.petArmorMul = 1 - Sim.ArmorReduction(setup.target.armor, pet.level)
        p.focusMax = h.focusMax or 100
        p.focusTick = (h.focusPerSec or 5) * 2 * (1 + (tv.bestialDiscipline or 0) / 100)
        if sp.petBite then
            local lo, hi = 0, 0
            for _, e in ipairs(sp.petBite.eff) do if e[1] == 2 then lo, hi = e[3], e[4] end end
            p.bite = { lo = lo, hi = hi, cost = h.biteFocus or 35, cd = Cd(sp.petBite, 10000) }
        end
        if sp.petClaw then
            local lo, hi = 0, 0
            for _, e in ipairs(sp.petClaw.eff) do if e[1] == 2 then lo, hi = e[3], e[4] end end
            p.claw = { lo = lo, hi = hi, cost = h.clawFocus or 25 }
        end
        if (tv.frenzy or 0) > 0 and sp.frenzyAura then
            p.frenzy = { chance = tv.frenzy, haste = 1 + ((Aura(sp.frenzyAura, 138) or Aura(sp.frenzyAura, 319) or 30) / 100),
                dur = Dur(sp.frenzyAura, 8) }
        end
        local bw = Usable(setup, "bestialWrath", "bestialWrath")
        if bw then p.bw = { mul = 1 + (Aura(bw, 79) or 50) / 100, dur = Dur(bw, 18), cd = Cd(bw, 120000), cost = Cost(setup, "bestialWrath") or 0 } end
    end
    return p
end

-- The ranged weapon's damage: roll + ammunition + ranged attack power (normalized speed for specials).
local function RangedDamage(f, normal)
    local w = f.setup.ranged
    local speed = normal and Sim.NORMAL_SPEED.ranged or w.speed
    local roll = w.min + (w.max - w.min) * Rand(f.r[R_DAMAGE])
    return (roll + (w.ammo or 0) * w.speed + f.ap / 14 * speed) * f.p.rangedMul
end

local function AutoShot(f, tm)
    local p, w = f.p, f.setup.ranged
    if f.t < f.castEnd then Sim.At(tm, f.castEnd) return end       -- a cast holds the shot back
    local oc = Sim.WhiteRoll(f, "ranged", f.r[R_MH])
    local dmg = 0
    if oc == HIT or oc == CRIT then
        dmg = Sim.Mitigate(f, RangedDamage(f, false))
        if oc == CRIT then dmg = dmg * p.critMul end
    end
    Sim.Record(f, "autoShot", oc, dmg)
    if p.quick and f.hawkUp and not f.quickUp and Rand(f.r[R_PROC]) * 100 < p.quick.chance then
        f.quickUp = true
        f.hasteMul = f.hasteMul * p.quick.haste
        Sim.At(f.quickTimer, f.t + p.quick.dur)
    end
    Sim.At(tm, f.t + w.speed / (w.haste or 1) / f.hasteMul)
end

local function RangedSpecial(f, key, dmg)
    local oc = Sim.YellowRoll(f, "ranged", f.r[R_YELLOW], 0, true)
    local out = 0
    if oc == HIT or oc == CRIT then
        out = Sim.Mitigate(f, dmg)
        if oc == CRIT then out = out * f.p.critMul end
    end
    Sim.Record(f, key, oc, out)
    return oc
end

local function AimedLands(f)
    local p = f.p
    RangedSpecial(f, "aimedShot", (RangedDamage(f, true) + p.aimed.bonus * p.rangedMul) * p.aimed.mul)
end

local function StingTick(f, tm)
    local s = f.p.sting
    local sp = f.setup.stats.spell[NATURE] or 0
    Sim.Deal(f, "serpentSting", (s.tick + s.coef * sp) * f.spellMul)
    f.stingLeft = f.stingLeft - 1
    if f.stingLeft > 0 then Sim.At(tm, f.t + s.every) end
end

local function QuickEnds(f) f.quickUp = false f.hasteMul = f.hasteMul / f.p.quick.haste end
local function RapidEnds(f) f.hasteMul = f.hasteMul / f.p.rapid.haste end

-- The pet's rolls use its own crit (the hunter's sheet crit is put back after).
local function PetRoll(f, white)
    local crit, bonus = f.crit, f.critBonus
    f.crit, f.critBonus = f.p.petCrit, 0
    local oc, glance
    if white then oc, glance = Sim.WhiteRoll(f, "pet", f.r[R_PET])
    else oc = Sim.YellowRoll(f, "pet", f.r[R_PET]) end
    f.crit, f.critBonus = crit, bonus
    return oc, glance
end

local function PetCrit(f)
    local fr = f.p.frenzy
    if fr and Rand(f.r[R_PET]) * 100 < fr.chance then
        if not f.frenzyUp then f.petHaste = f.petHaste * fr.haste f.frenzyUp = true end
        Sim.At(f.frenzyTimer, f.t + fr.dur)
    end
end

local function PetMul(f) return f.p.pet.mul * f.petBW end

local function PetSwing(f, tm)
    local p, pet = f.p, f.p.pet
    local oc, glance = PetRoll(f, true)
    local dmg = 0
    if oc ~= MISS and oc ~= DODGE and oc ~= PARRY then
        dmg = (pet.min + (pet.max - pet.min) * Rand(f.r[R_PET]) + f.petAP / 14 * pet.speed) * PetMul(f) * p.petArmorMul
        if oc == Sim.GLANCE then dmg = dmg * glance elseif oc == CRIT then dmg = dmg * 2 end
    end
    Sim.Record(f, "pet", oc, dmg)
    if oc == CRIT then PetCrit(f) end
    Sim.At(tm, f.t + pet.speed / f.petHaste)
end

local function PetSpecial(f, key, a)
    local p = f.p
    f.focus = f.focus - a.cost
    f.petGcd = f.t + 1.5
    Sim.WakeAt(f, f.petGcd)
    local oc = PetRoll(f, false)
    local dmg = 0
    if oc == HIT or oc == CRIT or oc == BLOCK then
        dmg = (a.lo + (a.hi - a.lo) * Rand(f.r[R_PET])) * PetMul(f) * p.petArmorMul
        if oc == CRIT then dmg = dmg * 2 end
    end
    Sim.Record(f, key, oc, dmg)
    if oc == CRIT then PetCrit(f) end
end

local function FocusTick(f, tm)
    f.focus = min(f.p.focusMax, f.focus + f.p.focusTick)
    Sim.At(tm, f.t + 2)
end
local function FrenzyEnds(f) f.frenzyUp = false f.petHaste = f.petHaste / f.p.frenzy.haste end
local function BwEnds(f) f.petBW = 1 end

function H.Start(f)
    local p, setup = f.p, f.setup
    f.ap = setup.stats.rap or 0
    f.crit = setup.stats.rcrit or setup.stats.crit
    f.tables.ranged = p.rangedTable
    f.ytables.ranged = p.rangedTable
    f.mana = setup.stats.mana or 0
    f.manaMax = f.mana
    f.lastSpend = -10
    f.hawkUp, f.quickUp, f.stingLeft = false, false, 0
    -- Before the pull: Aspect of the Hawk, Trueshot Aura and Hunter's Mark are up (no time, no mana counted).
    if p.hawk then f.ap = f.ap + p.hawk.rap f.hawkUp = true Sim.Record(f, "aspectHawk", HIT, 0) end
    if p.tsa then f.ap = f.ap + p.tsa.rap Sim.Record(f, "trueshotAura", HIT, 0) end
    if p.mark then f.ap = f.ap + p.mark.rap Sim.Record(f, "huntersMark", HIT, 0) end
    if p.auto then
        f.autoTimer = Sim.Timer(f, AutoShot)
        Sim.At(f.autoTimer, 0)
    end
    f.aimedTimer = Sim.Timer(f, AimedLands)
    f.stingTimer = Sim.Timer(f, StingTick)
    f.quickTimer = Sim.Timer(f, QuickEnds)
    f.rapidTimer = Sim.Timer(f, RapidEnds)
    f.manaTimer = Sim.Timer(f, ManaTick)
    Sim.At(f.manaTimer, Rand(f.r[R_FIGHT]) * 2)
    if p.pet then
        f.petHaste, f.petBW, f.frenzyUp, f.petGcd = 1, 1, false, 0
        f.petAP = p.pet.ap + (p.pet.rapShare or 0) * f.ap
        f.tables.pet = p.petTable
        f.ytables.pet = p.petYTable
        f.focus = p.focusMax
        f.petTimer = Sim.Timer(f, PetSwing)
        Sim.At(f.petTimer, 0.05)
        f.focusTimer = Sim.Timer(f, FocusTick)
        Sim.At(f.focusTimer, Rand(f.r[R_FIGHT]) * 2)
        f.frenzyTimer = Sim.Timer(f, FrenzyEnds)
        f.bwTimer = Sim.Timer(f, BwEnds)
    end
end

local function PetAct(f)
    local p = f.p
    if p.bw and Sim.Ready(f, "bestialWrath") and f.mana >= p.bw.cost then
        SpendMana(f, p.bw.cost)
        f.petBW = p.bw.mul
        Sim.At(f.bwTimer, f.t + p.bw.dur)
        Sim.Cooldown(f, "bestialWrath", p.bw.cd)
        Sim.Record(f, "bestialWrath", HIT, 0)
    end
    if f.t < f.petGcd then return end
    if p.bite and Sim.Ready(f, "petBite") and f.focus >= p.bite.cost then
        Sim.Cooldown(f, "petBite", p.bite.cd)
        PetSpecial(f, "petBite", p.bite)
    elseif p.claw and f.focus >= p.claw.cost + ((p.bite and (f.cd.petBite or 0) - f.t < 2) and p.bite.cost or 0) then
        PetSpecial(f, "petClaw", p.claw)
    end
end

function H.Act(f)
    local p, t = f.p, f.t
    if p.pet then PetAct(f) end
    if p.rapid and Sim.Ready(f, "rapidFire") and f.mana >= p.rapid.cost then
        SpendMana(f, p.rapid.cost)
        f.hasteMul = f.hasteMul * p.rapid.haste
        Sim.At(f.rapidTimer, t + p.rapid.dur)
        Sim.Cooldown(f, "rapidFire", p.rapid.cd)
        Sim.Record(f, "rapidFire", HIT, 0)
    end
    if not Sim.Free(f) then return end
    -- Aimed Shot right after an Auto Shot (the cast holds back the next one).
    local aimedKey = "aimedShot"
    local multiKey = p.sharedCd and "aimedShot" or "multiShot"
    if p.aimed and Sim.Ready(f, aimedKey) and f.mana >= p.aimed.cost then
        SpendMana(f, p.aimed.cost)
        Sim.Cooldown(f, aimedKey, p.aimed.cd)
        Sim.UseGCD(f, 1.5)
        if p.aimed.cast > 0 then
            f.castEnd = t + p.aimed.cast * (f.castMul or 1)
            Sim.At(f.aimedTimer, f.castEnd)
        else
            AimedLands(f)
        end
        return
    end
    if p.multi and Sim.Ready(f, multiKey) and f.mana >= p.multi.cost then
        SpendMana(f, p.multi.cost)
        Sim.Cooldown(f, multiKey, p.multi.cd)
        Sim.UseGCD(f, 1.5)
        RangedSpecial(f, "multiShot", (RangedDamage(f, true) + p.multi.bonus * p.rangedMul) * p.multi.mul)
        return
    end
    if p.sting and f.stingLeft <= 0 and f.mana >= p.sting.cost then
        SpendMana(f, p.sting.cost)
        Sim.UseGCD(f, 1.5)
        local oc = Sim.YellowRoll(f, "ranged", f.r[R_YELLOW], 0, true)
        if oc == MISS then
            Sim.Record(f, "serpentSting", MISS, 0)
        else
            f.stingLeft = floor(p.sting.dur / p.sting.every + 0.5)
            Sim.At(f.stingTimer, t + p.sting.every)
        end
        return
    end
    if p.arcane and Sim.Ready(f, "arcaneShot") and f.mana >= p.arcane.cost then
        SpendMana(f, p.arcane.cost)
        Sim.Cooldown(f, "arcaneShot", p.arcane.cd)
        Sim.UseGCD(f, 1.5)
        -- Arcane damage: the ranged hit table, no armor; spell damage adds by the client's coefficient.
        local oc = Sim.YellowRoll(f, "ranged", f.r[R_YELLOW], 0, true)
        local dmg = 0
        if oc == HIT or oc == CRIT then
            dmg = (p.arcane.base + p.arcane.coef * (f.setup.stats.spell[ARCANE] or 0)) * f.spellMul
            if oc == CRIT then dmg = dmg * 2 end
        end
        Sim.Record(f, "arcaneShot", oc, dmg)
        return
    end
end

function H.Finish(f) f.left = f.mana end

-- /talod probe: the ranged weapon and the pet as this client reports them [VERIFY Forever].
function H.ProbeLine(call, setup)
    local w = setup and setup.ranged
    local pet = setup and setup.pet
    return "hunter: UnitRangedDamage=" .. call(UnitRangedDamage, "player") .. "  GetRangedCritChance=" .. call(GetRangedCritChance)
        .. "  UnitRangedAttack=" .. call(UnitRangedAttack, "player") .. "  pet UnitDamage=" .. call(UnitDamage, "pet")
        .. "  pet UnitAttackPower=" .. call(UnitAttackPower, "pet")
        .. (w and string.format("  bow %.0f-%.0f/%.2f haste %.2f ammo %.1f (%s)", w.min, w.max, w.speed, w.haste or 1, w.ammo or 0, tostring(w.source)) or "")
        .. (pet and string.format("  pet %.0f-%.0f/%.2f ap %.0f x%.2f (%s)", pet.min, pet.max, pet.speed, pet.ap, pet.mul, tostring(pet.source)) or "")
end

Sim.RegisterModel(H)
ns.SimHunter = H

---------------------------------------------------------------------------
-- Druid
---------------------------------------------------------------------------
local D = {
    class = "DRUID",
    -- 2: form haste from the form's speed, spells with points per level, Moonfire crits
    -- trigger Nature's Grace, a cat without a finisher keeps building, weights per spec;
    -- 3: Forever bear rage from the form's speed (Sim.Rules).
    version = 3,
    specs = { cat = "Feral (Cat)", bear = "Feral (Bear)", balance = "Balance", resto = "Restoration" },
    damageOnly = { bear = true, resto = true },
    -- Only the stats the spec's fight can use (each weight is a full extra setup).
    weightStats = function(setup)
        if setup.spec == "cat" or setup.spec == "bear" then return { "ap", "crit", "hit", "agi", "str" } end
        return { "sp", "scrit", "shit", "int", "spi", "mp5" }
    end,
}

-- Shapeshift form IDs (GetShapeshiftFormID): Cat 1, Bear 5, Dire Bear 8, Moonkin 31 [VERIFY Forever].
local FORMS = { [1] = "cat", [5] = "bear", [8] = "bear", [31] = "moonkin" }
-- The forms' own attack speed (s): https://warcraft.wiki.gg/wiki/Cat_Form and
-- https://warcraft.wiki.gg/wiki/Bear_Form (Classic: 1.0 / 2.5 whatever the weapon) [VERIFY Forever].
local FORM_SPEED = { cat = 1.0, bear = 2.5 }

local function FeralTalents(setup)
    local t = setup.talents or {}
    return (t.savageFury or 0) > 0 or (t.bloodFrenzy or 0) > 0 or (t.feralAggression or 0) > 0
end

function D.ReadGame(setup, read)
    local id = type(GetShapeshiftFormID) == "function" and Num((read(1, GetShapeshiftFormID))) or nil
    local form = id and FORMS[id] or nil
    setup.form = form
    setup.sources.form = id and "game" or "none"
    -- Keep the weapon's damage per second (Forever: paws follow it, [VERIFY]).
    local item, iwhy
    if setup.items[16] then item, iwhy = Sim.ItemStats(setup.items[16], setup.links[16]) end
    if iwhy == "secret" then return false, "secret" end
    if item and item.weapon and item.weapon.speed > 0 then
        setup.weaponDps = (item.weapon.min + item.weapon.max) / 2 / item.weapon.speed
    end
    if form == "cat" or form == "bear" then
        -- In form the sheet is the paws: work them back from UnitDamage (game).
        -- The form attacks at its own speed whatever the weapon (Cat 1.0 s,
        -- Bear 2.5 s): haste is that speed against the sheet's, never the held
        -- weapon's speed against the paws' (the engine's weapon-based haste is replaced).
        local speed = Num((read(1, UnitAttackSpeed, "player")))
        local lo, hi, _, _, pos, neg, pct = read(7, UnitDamage, "player")
        if not (speed and speed > 0 and Num(lo) and Num(hi)) then return false, "unreadable" end
        pct = (Num(pct) and pct > 0) and pct or 1
        local flat = (Num(pos) or 0) + (Num(neg) or 0)
        local ap = setup.stats.ap or 0
        local base = FORM_SPEED[form] or speed
        local haste = base / speed
        setup.mh = { kind = "paw", type = form, speed = base, haste = haste, source = "game (form)",
            min = max(1, lo / pct - flat - ap / 14 * base), max = max(1, hi / pct - flat - ap / 14 * base) }
        setup.stats.haste = haste > 1.0001 and (haste - 1) * 100 or 0
        setup.oh, setup.dw, setup.twoHand = nil, false, false
        return true
    end
    -- Feral talents out of form: the paws and the form's attack power are unknown ("shift into a form").
    local tree = TreeSpec({ "balance", "feral", "resto" })
    if tree == "feral" or (not tree and FeralTalents(setup)) then return false, "form" end
    return true
end

function D.Spec(setup)
    if setup.form == "cat" then return "cat", false end
    if setup.form == "bear" then return "bear", false end
    if setup.form == "moonkin" then return "balance", false end
    local tree = TreeSpec({ "balance", "feral", "resto" })
    if tree == "balance" or tree == "resto" then return tree, false end
    local t = setup.talents or {}
    if (t.moonfury or 0) > 0 or (t.vengeance or 0) > 0 then return "balance", false end
    if (t.insectSwarm or 0) > 0 then return "resto", true end
    return "balance", true
end

D.VARIANTS = {
    cat = { { "shred_rip_bite", "Shred (Claw from the front), Rip at 5 combo points, then Ferocious Bite" },
            { "shred_bite", "Shred (Claw from the front), Ferocious Bite at 5 combo points" } },
    bear = { { "maul_swipe", "Maul over 25 rage, Swipe (damage only)" } },
    balance = { { "starfire", "Moonfire and Insect Swarm kept up, Starfire" },
                { "wrath", "Moonfire and Insect Swarm kept up, Wrath" } },
    resto = { { "wrath_resto", "Moonfire kept up, Wrath (damage only)" } },
}
function D.Variants(setup) return D.VARIANTS[setup.spec] or D.VARIANTS.balance end

function D.StatMods(setup, key)
    local hw = (setup.tv.heartWild or 0) / 100
    if key == "int" then return 1 + hw end
    if key == "str" and setup.form == "cat" then return 1 + hw end
    return 1
end

-- Agility gives attack power only in Cat Form. (Intellect -> mana and spell
-- crit is the engine's, from CLASS_STATS: not converted here.)
function D.OnStat(setup, key, amount)
    local st, cs = setup.stats, setup.classStats or {}
    if key == "agi" and setup.form ~= "cat" then
        st.ap = st.ap - amount * (cs.apPerAgi or 0)
    end
end

-- A new weapon in form: the paws stay (Era); on Forever they follow the weapon's DPS [VERIFY].
function D.OnItem(new, old, itemId, slot)
    if old.mh and old.mh.kind == "paw" then
        local paw = {}
        for k, v in pairs(old.mh) do paw[k] = v end
        if ns.IS_FOREVER and slot == 16 and old.weaponDps and old.weaponDps > 0 then
            local item = Sim.ItemStats(itemId)
            local w = item and item.weapon
            if w and w.speed > 0 then
                local r = (w.min + w.max) / 2 / w.speed / old.weaponDps
                paw.min, paw.max = paw.min * r, paw.max * r
                new.weaponDps = (w.min + w.max) / 2 / w.speed
            end
        end
        new.mh, new.oh, new.dw, new.twoHand = paw, nil, false, false
    end
    return true
end

function D.Prepare(setup, variant)
    local tv, h, sp = setup.tv, Hand("DRUID"), setup.spells
    local p = { variant = variant }
    p.physMul = 1 + (tv.naturalWeapons or 0) / 100
    local savage = 1 + (tv.savageFury or 0) / 100
    if setup.spec == "cat" then
        p.cat = true
        p.energyTick, p.energyEvery, p.energyMax = h.energyTick or 20, h.energyEvery or 2, h.energyMax or 100
        p.bloodFrenzy = tv.bloodFrenzy or 0
        local front = setup.target.front
        if sp.shred and not front then
            p.builder = { key = "shred", cost = Cost(setup, "shred"), bonus = Effect(sp.shred, 58, 121, 17) or 0,
                pct = (Effect(sp.shred, 31) or 100) / 100 * (ns.IS_FOREVER and savage or 1) }
        elseif sp.claw then
            p.builder = { key = "claw", cost = Cost(setup, "claw"), bonus = Effect(sp.claw, 58, 121, 17) or 0,
                pct = (Effect(sp.claw, 31) or 100) / 100 * savage }
        end
        if sp.rip and variant == "shred_rip_bite" then
            local tick, i = Effect(sp.rip, 6)
            p.rip = { cost = Cost(setup, "rip"), tick = tick or 0, per = Detail(sp.rip, "ppr", i or 1),
                every = Period(sp.rip, i or 1, 2), dur = Dur(sp.rip, 12), ap = h.ripAP or {} }
        end
        if sp.ferociousBite then
            local fb = sp.ferociousBite
            local base, i = Effect(fb, 2)
            -- Damage per extra energy: the client's amplitude (Era) or its second effect in hundredths (Forever).
            local conv = Detail(fb, "amp", i or 1)
            if conv <= 0 then
                local e2 = fb.eff[2]
                conv = e2 and e2[1] == 3 and e2[3] / 100 or 0
            end
            p.bite = { cost = Cost(setup, "ferociousBite"), base = base or 0, per = Detail(fb, "ppr", i or 1), conv = conv,
                ap = h.biteAP or 0, mul = 1 + (tv.feralAggression or 0) / 100 }
        end
        local tf = sp.tigersFury
        if tf and (Cost(setup, "tigersFury") or 0) == 0 then
            -- Forever: free, a share of physical damage on a cooldown; Era's costs energy for a flat bonus (not used).
            p.tf = { mul = 1 + (Aura(tf, 4) or Aura(tf, 79) or 0) / 100, dur = Dur(tf, 6), cd = Cd(tf, 30000) }
            if p.tf.mul <= 1 then p.tf = nil end
        end
    elseif setup.spec == "bear" then
        p.bear = true
        p.rage = Sim.Rules.WhiteRage(setup, p, true)   -- once per run (Sim.Rules)
        if sp.maul then p.maul = { cost = Cost(setup, "maul"), bonus = (Effect(sp.maul, 58, 121, 17) or 0) * savage } end
        if sp.swipe then p.swipe = { cost = Cost(setup, "swipe"), base = (Effect(sp.swipe, 2) or 0) * savage } end
    else
        p.caster = true
        local veng = (tv.vengeance or 0) / 100
        p.critMul = 1.5 + 0.5 * veng
        p.moonfury = 1 + (tv.moonfury or 0) / 100
        p.grace = (tv.naturesGrace or 0) / 1000
        local function Nuke(key, school, talentCast)
            local e = sp[key]
            if not e then return nil end
            local base, _, eff = Effect(e, 2)
            if eff then base = PointsAt(e, eff, setup.level) end
            local cast = CastTime(e)
            if not e.castGame and talentCast then cast = cast + (tv[talentCast] or 0) / 1000 end
            return { key = key, school = school, base = base or 0, coef = eff and eff[6] or 0, cast = max(0, cast),
                cost = Cost(setup, key) or 0, mul = p.moonfury }
        end
        if variant == "starfire" then p.nuke = Nuke("starfire", ARCANE, "impStarfire") end
        if not p.nuke then p.nuke = Nuke("wrath", NATURE, "impWrath") end
        if p.nuke and setup.spec == "resto" then p.nuke.mul = 1 end
        local mf = sp.moonfire
        if mf then
            local direct, _, de = Effect(mf, 2)
            local tick, ti, te = Effect(mf, 6)
            if de then direct = PointsAt(mf, de, setup.level) end
            if te then tick = PointsAt(mf, te, setup.level) end
            local imp = (tv.impMoonfire or 0)
            p.mf = { cost = Cost(setup, "moonfire") or 0, base = direct or 0, coef = de and de[6] or 0, tick = tick or 0,
                tcoef = te and te[6] or 0, every = Period(mf, ti or 1, 3), dur = Dur(mf, 12),
                mul = (setup.spec == "resto" and 1 or p.moonfury) * (1 + imp / 100), crit = imp }
        end
        local is = Usable(setup, "insectSwarm", "insectSwarm")
        if is and setup.spec == "balance" then
            local tick, ti, te = Effect(is, 6)
            if te then tick = PointsAt(is, te, setup.level) end
            p.is = { cost = Cost(setup, "insectSwarm") or 0, tick = tick or 0, coef = te and te[6] or 0,
                every = Period(is, ti or 1, 2), dur = Dur(is, 12) }
        end
        -- SpellHit options, made once per run (no table per cast).
        if p.nuke then p.nuke.opts = { critMul = p.critMul } end
        if p.mf then p.mf.opts = { critMul = p.critMul, critBonus = p.mf.crit } end
    end
    return p
end

-- Cat Form ---------------------------------------------------------------
local function CatEnergy(f, tm)
    f.energy = min(f.p.energyMax, f.energy + f.p.energyTick)
    Sim.At(tm, f.t + f.p.energyEvery)
end

local function PawSwing(f, tm) Sim.WhiteSwing(f, "mh") NextSwing(f, tm, f.setup.mh) end

local function RipTick(f, tm)
    Sim.Deal(f, "rip", Sim.Mitigate(f, f.ripTick, true))
    f.ripLeft = f.ripLeft - 1
    if f.ripLeft > 0 then Sim.At(tm, f.t + f.p.rip.every) end
end

local function TfEnds(f) f.physMul = f.physMul / f.p.tf.mul end

-- Bear Form ---------------------------------------------------------------
local function BearSwing(f, tm)
    local p = f.p
    if f.maulQueued and p.maul and f.rage >= p.maul.cost then
        f.maulQueued = false
        f.rage = f.rage - p.maul.cost
        Sim.YellowHit(f, "maul", "mh", Sim.WeaponDamage(f, f.setup.mh, false, f.r[R_MH]) + p.maul.bonus)
    else
        f.maulQueued = false
        Sim.WhiteSwing(f, "mh")
    end
    NextSwing(f, tm, f.setup.mh)
end

function D.OnWeaponHit(f, hand, outcome, dmg, yellow)
    if f.p.bear and not yellow and outcome ~= MISS and outcome ~= DODGE and outcome ~= PARRY then
        -- Era: 7.5 x damage / c; Forever: factor x the paws' speed, twice on a crit (Sim.Rules).
        local rg = f.p.rage
        local n = dmg * rg.perDamage + rg.mh
        if outcome == CRIT then n = n * rg.critMul end
        local r = f.rage + n
        f.rage = r > 100 and 100 or r
    end
end

-- Spells -------------------------------------------------------------------
local function NukeLands(f)
    local n = f.p.nuke
    local oc = Sim.SpellHit(f, n.key, n.school, n.base * n.mul, n.coef * n.mul, n.opts)
    if oc == CRIT and f.p.grace > 0 then f.graceUp = true end
end

local function MoonfireTick(f, tm)
    local m = f.p.mf
    Sim.Deal(f, "moonfireDot", (m.tick + m.tcoef * (f.setup.stats.spell[ARCANE] or 0)) * m.mul)
    f.mfLeft = f.mfLeft - 1
    if f.mfLeft > 0 then Sim.At(tm, f.t + m.every) end
end

local function SwarmTick(f, tm)
    local s = f.p.is
    Sim.Deal(f, "insectSwarm", s.tick + s.coef * (f.setup.stats.spell[NATURE] or 0))
    f.isLeft = f.isLeft - 1
    if f.isLeft > 0 then Sim.At(tm, f.t + s.every) end
end

function D.Start(f)
    local p, setup = f.p, f.setup
    f.physMul = p.physMul
    if p.cat then
        f.energy, f.cp, f.ripLeft, f.ripTick = p.energyMax, 0, 0, 0
        f.mhTimer = Sim.Timer(f, PawSwing)
        Sim.At(f.mhTimer, 0)
        f.energyTimer = Sim.Timer(f, CatEnergy)
        Sim.At(f.energyTimer, Rand(f.r[R_FIGHT]) * p.energyEvery)
        f.ripTimer = Sim.Timer(f, RipTick)
        f.tfTimer = Sim.Timer(f, TfEnds)
    elseif p.bear then
        f.rage, f.maulQueued = 0, false
        f.mhTimer = Sim.Timer(f, BearSwing)
        Sim.At(f.mhTimer, 0)
    else
        f.mana = setup.stats.mana or 0
        f.manaMax = f.mana
        f.lastSpend, f.mfLeft, f.isLeft, f.graceUp = -10, 0, 0, false
        f.nukeTimer = Sim.Timer(f, NukeLands)
        f.mfTimer = Sim.Timer(f, MoonfireTick)
        f.isTimer = Sim.Timer(f, SwarmTick)
        f.manaTimer = Sim.Timer(f, ManaTick)
        Sim.At(f.manaTimer, Rand(f.r[R_FIGHT]) * 2)
    end
end

local function CatAct(f)
    local p, t = f.p, f.t
    if p.tf and Sim.Ready(f, "tigersFury") then
        f.physMul = f.physMul * p.tf.mul
        Sim.At(f.tfTimer, t + p.tf.dur)
        Sim.Cooldown(f, "tigersFury", p.tf.cd)
        Sim.Record(f, "tigersFury", HIT, 0)
    end
    if not Sim.Free(f) then return end
    local cp = f.cp
    -- At 5 combo points with a finisher you know: finish (or wait for its energy). With
    -- none usable (Ferocious Bite unknown below its level, Rip running), keep building:
    -- a wasted combo point beats standing idle.
    if cp >= 5 and ((p.rip and f.ripLeft <= 0) or p.bite) then
        if p.rip and f.ripLeft <= 0 then
            if f.energy < p.rip.cost then return end
            f.energy = f.energy - p.rip.cost
            Sim.UseGCD(f, 1.0)
            local oc = Sim.YellowRoll(f, "mh", f.r[R_YELLOW])
            if oc == HIT or oc == CRIT or oc == BLOCK then
                local ticks = floor(p.rip.dur / p.rip.every + 0.5)
                f.ripTick = p.rip.tick + p.rip.per * cp + f.ap * (p.rip.ap[cp] or 0) / ticks
                f.ripLeft = ticks
                Sim.At(f.ripTimer, t + p.rip.every)
                f.cp = 0
            end
            Sim.Record(f, "rip", oc == CRIT and HIT or oc, 0)     -- Rip cannot crit
            return
        end
        if p.bite and f.energy >= p.bite.cost then
            local extra = f.energy - p.bite.cost
            f.energy = 0
            Sim.UseGCD(f, 1.0)
            local b = p.bite
            local oc = Sim.YellowHit(f, "ferociousBite", "mh", (b.base + b.per * cp + b.ap * f.ap * cp + b.conv * extra) * b.mul)
            if oc == HIT or oc == CRIT or oc == BLOCK then f.cp = 0 end
        end
        return
    end
    local b = p.builder
    if b and f.energy >= b.cost then
        f.energy = f.energy - b.cost
        Sim.UseGCD(f, 1.0)
        local dmg = (Sim.WeaponDamage(f, f.setup.mh, false, f.r[R_YELLOW]) + b.bonus) * b.pct
        local oc = Sim.YellowHit(f, b.key, "mh", dmg)
        if oc == HIT or oc == CRIT or oc == BLOCK then
            f.cp = min(5, f.cp + 1)
            if oc == CRIT and p.bloodFrenzy > 0 and Rand(f.r[R_PROC]) * 100 < p.bloodFrenzy then f.cp = min(5, f.cp + 1) end
        end
    end
end

local function BearAct(f)
    local p = f.p
    if p.maul and not f.maulQueued and f.rage >= max(25, p.maul.cost) then f.maulQueued = true end
    if not Sim.Free(f) then return end
    if p.swipe and f.rage >= p.swipe.cost + (p.maul and p.maul.cost or 0) then
        f.rage = f.rage - p.swipe.cost
        Sim.UseGCD(f, 1.5)
        Sim.YellowHit(f, "swipe", "mh", p.swipe.base)
    end
end

local function CasterAct(f)
    local p, t = f.p, f.t
    if not Sim.Free(f) then return end
    local mf = p.mf
    if mf and f.mfLeft <= 0 and f.mana >= mf.cost then
        SpendMana(f, mf.cost)
        Sim.UseGCD(f, 1.5)
        local oc = Sim.SpellHit(f, "moonfire", ARCANE, mf.base * mf.mul, mf.coef * mf.mul, mf.opts)
        if oc == CRIT and p.grace > 0 then f.graceUp = true end       -- any spell crit (Nature's Grace)
        if oc ~= RESIST then
            f.mfLeft = floor(mf.dur / mf.every + 0.5)
            Sim.At(f.mfTimer, t + mf.every)
        end
        return
    end
    local is = p.is
    if is and f.isLeft <= 0 and f.mana >= is.cost then
        SpendMana(f, is.cost)
        Sim.UseGCD(f, 1.5)
        if Rand(f.r[R_SPELL]) * 100 < f.spellHit then
            f.isLeft = floor(is.dur / is.every + 0.5)
            Sim.At(f.isTimer, t + is.every)
            Sim.Record(f, "insectSwarmCast", HIT, 0)
        else
            Sim.Record(f, "insectSwarmCast", RESIST, 0)
        end
        return
    end
    local n = p.nuke
    if n and f.mana >= n.cost then
        SpendMana(f, n.cost)
        local cast = n.cast
        if f.graceUp then cast = max(0, cast - p.grace) f.graceUp = false end
        Sim.UseGCD(f, 1.5)
        if cast > 0 then
            f.castEnd = t + cast * (f.castMul or 1)
            Sim.At(f.nukeTimer, f.castEnd)
        else
            NukeLands(f)
        end
    end
end

function D.Act(f)
    local p = f.p
    if p.cat then return CatAct(f) end
    if p.bear then return BearAct(f) end
    return CasterAct(f)
end

function D.Finish(f)
    local p = f.p
    f.left = p.cat and f.energy or p.bear and f.rage or f.mana
end

-- /talod probe: the form ID and, in form, the paws [VERIFY Forever form IDs and paws].
function D.ProbeLine(call, setup)
    local paw = setup and setup.mh and setup.mh.kind == "paw" and setup.mh
    return "druid: GetShapeshiftFormID=" .. call(GetShapeshiftFormID) .. "  form=" .. tostring(setup and setup.form)
        .. (paw and string.format("  paws %.0f-%.0f/%.2f", paw.min, paw.max, paw.speed) or "")
end

Sim.RegisterModel(D)
ns.SimDruid = D
