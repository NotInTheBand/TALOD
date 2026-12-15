-- TALOD - the Paladin and Shaman models for the simulator (Sim.lua).
--
-- Paladin: Retribution (Seal of Command or Seal of Righteousness, Judgement,
-- Consecration, Hammer of Wrath, Exorcism where the client lets it hit any
-- target), Holy and Protection as damage-only sims of their talents.
-- Shaman: Enhancement (Windfury / Flametongue Weapon on each weapon you hold,
-- Stormstrike, shocks), Elemental (Lightning Bolt, Chain Lightning, Flame
-- Shock, Elemental Focus, Elemental / Lightning Mastery), Restoration as a
-- damage-only sim.
--
-- How they fight here (sources in docs/DATA.md, "Paladin and Shaman models"):
--  * white swings on their own timers (a second weapon when you hold one);
--  * seals and imbues add damage per swing in proportion to the weapon's
--    speed (value x speed / 100, our reading of the client text), Seal of
--    Command and Windfury are procs with the client's internal cooldown where
--    it has one; Windfury's extra attacks never proc Windfury again;
--  * Judgement: on Classic Era it uses the seal up (the paladin seals again,
--    a global cooldown and the seal's mana), on Forever it does not (client text);
--  * mana: what your sheet says, spent per cast, back with your regen in or
--    out of the five-second rule; an empty bar waits for regen;
--  * the class's own seals, auras and imbues are chosen by the variant, so a
--    run does not depend on what was up when you clicked (Rockbiter Weapon on
--    your sheet is taken out of your attack power).
-- The target is under 20 % health in the last fifth of the fight (Hammer of Wrath).

local ADDON_NAME, ns = ...
local Sim = ns.Sim
if not Sim then return end

local max, min, floor = math.max, math.min, math.floor
local Rand = Sim.Rand
local MISS, DODGE, PARRY, CRIT, HIT, BLOCK, RESIST = Sim.MISS, Sim.DODGE, Sim.PARRY, Sim.CRIT, Sim.HIT, Sim.BLOCK, Sim.RESIST
local R_PROC, R_FIGHT, R_SPELL = Sim.R_PROC, Sim.R_FIGHT, Sim.R_SPELL

local EXECUTE_PHASE = 0.8         -- the last fifth of the fight: target under 20 % health
local REGEN_TICK = 2              -- s between mana ticks
local FIVE_SECONDS = 5            -- the five-second rule
local FLURRY_SWINGS = 3
local HOLY, FIRE, NATURE = 2, 3, 4   -- Sim.SpellHit school numbers (2 holy .. 7 arcane)

---------------------------------------------------------------------------
-- Shared helpers
---------------------------------------------------------------------------
local function Hybrid()
    local _, all = Sim.ClientData()
    return all and all.hybrid or {}
end

-- The first effect of `kinds` on an effect list: average value, the effect row.
local function EffectOf(effs, ...)
    for _, e in ipairs(effs or {}) do
        for i = 1, select("#", ...) do
            if e[1] == select(i, ...) then return (e[3] + e[4]) / 2, e end
        end
    end
    return nil
end

local function Effect(entry, ...)
    if not entry then return nil end
    return EffectOf(entry.eff, ...)
end

-- An effect row's average value at your level: plus its points per level from
-- the spell's level up to its maximum level (`holder` = the entry or the ref
-- whose row it is: its level / maxLevel from the client's SpellLevels).
local function At(holder, row, level)
    if not row then return nil end
    local v = (row[3] + row[4]) / 2
    local per = row[8] or 0
    if per ~= 0 and holder and (holder.maxLevel or 0) > 0 then
        v = v + per * max(0, min(level or 60, holder.maxLevel) - (holder.level or 0))
    end
    return v
end

-- The n-th spell the client text takes its numbers from.
local function Ref(entry, n) return entry and entry.refs and entry.refs[n] or nil end

-- Talent abilities count when the game says you know them, or your talents have them.
local function Usable(setup, talentSpells)
    local out = {}
    for key, e in pairs(setup.spells or {}) do
        local talent = talentSpells[key]
        if not talent or e.source == "game" or (setup.talents[talent] or 0) > 0 then out[key] = e end
    end
    return out
end

local function Seconds(ms, default) return max(0, (ms or default or 0)) / 1000 end

-- Per-swing damage from a value that the client text spreads over weapon speeds.
local function PerSwing(value, speed) return value * speed / (Hybrid().perSwingDivisor or 100) end

-- Mana: spend, and the regen tick (five-second rule).
local function CanPay(f, cost) return f.p.noMana or f.mana >= cost end
local function Pay(f, cost)
    if not f.p.noMana then f.mana = f.mana - cost end
    f.lastCast = f.t
end

local function RegenTick(f, tm)
    local p = f.p
    local rate = (f.t - f.lastCast >= FIVE_SECONDS) and p.regen or p.regenCast
    -- Mana per 5 s runs while casting too (items: st.mp5, what a swap moves).
    f.mana = min(p.maxMana, f.mana + (rate + p.mp5 / 5) * REGEN_TICK)
    Sim.At(tm, f.t + REGEN_TICK)
end

local function StartRegen(f)
    f.lastCast = -10
    local tm = Sim.Timer(f, RegenTick)
    -- A random first tick (its own stream) keeps setups paired.
    Sim.At(tm, REGEN_TICK * Rand(f.r[R_FIGHT]))
    f.regenTimer = tm
end

local function NextSwing(f, timer, w) Sim.At(timer, f.t + w.speed / f.hasteMul) end

-- A spell through the engine with this model's multiplier and crit bonus
-- (one options table per run: no garbage per cast).
local function Nuke(f, key, school, base, coef, mul, critBonus, critMul)
    local o = f.p.nukeOpts
    o.critBonus, o.critMul = critBonus or 0, critMul or f.p.critMul
    f.spellMul = mul
    local oc, dmg = Sim.SpellHit(f, key, school, base, coef, o)
    f.spellMul = 1
    return oc, dmg
end

-- Mana and spell reads common to both classes.
local function PrepareMana(setup, p)
    local st = setup.stats
    p.nukeOpts = {}
    p.noMana = not st.mana
    -- No mana known (a hand-built setup; the game's read refuses instead): unlimited, labelled.
    if p.noMana then Sim.Note(setup, Sim.MANA_UNKNOWN_NOTE) end
    p.maxMana = st.mana or 0
    p.regen = st.regen or 0
    p.regenCast = st.regenCast or 0
    p.mp5 = st.mp5 or 0
end

---------------------------------------------------------------------------
-- Paladin
---------------------------------------------------------------------------
local P = {
    class = "PALADIN",
    -- 2: seals, judgements and Holy spells with points per level, mana per 5,
    -- Improved Judgement on the game's base cooldown, Intellect and mana per 5 weighed.
    version = 2,
    specs = { ret = "Retribution", holy = "Holy", prot = "Protection" },
    damageOnly = { holy = true, prot = true },
    needsWeapon = true,                     -- every variant is seals on main-hand swings
    weightStats = { "ap", "crit", "hit", "str", "sp", "skill", "int", "mp5" },
}

-- Divine Strength scales Strength (Intellect -> mana / spell crit is the engine's, CLASS_STATS).
function P.StatMods(setup, key)
    if key == "str" then return 1 + ((setup.tv or {}).divineStrength or 0) / 100 end
    return 1
end

local PALADIN_TALENT_SPELL = { sealOfCommand = "sealOfCommand", consecration = "consecration", holyShock = "holyShock" }

function P.Spec(setup)
    local t = setup.talents or {}
    if (t.sealOfCommand or 0) > 0 or (t.sanctityAura or 0) > 0 then return "ret", false end
    if (t.holyShield or 0) > 0 then return "prot", false end
    if (t.holyShock or 0) > 0 then return "holy", false end
    -- Classic trees in the game's order: Holy, Protection, Retribution.
    local read = ns.Conditions and ns.Conditions.ReadTalents and ns.Conditions.ReadTalents()
    if read and read.tabs and #read.tabs >= 3 then
        local best, bestN = nil, 0
        for i, key in ipairs({ "holy", "prot", "ret" }) do
            local n = read.tabs[i].spent or 0
            if n > bestN then best, bestN = key, n end
        end
        if best then return best, false end
    end
    local ohKind = setup.items and setup.items[17] and Sim.WeaponKind(setup.items[17])
    if ohKind == "shield" then return "prot", true end
    if setup.mh and setup.mh.kind == "2h" then return "ret", true end
    return "holy", true
end

P.VARIANTS = {
    ret = { { "soc", "Seal of Command, Judgement on cooldown, Hammer of Wrath" },
            { "sor", "Seal of Righteousness, Judgement on cooldown, Hammer of Wrath" },
            { "soc_cons", "Seal of Command, Judgement, Consecration and Exorcism with mana to spare" } },
    holy = { { "holy", "Seal of Righteousness, Judgement, Holy Shock, Consecration (damage only)" } },
    prot = { { "prot", "Seal of Righteousness, Judgement, Consecration (damage only)" } },
}
local P_VARIANT = {
    soc = { seal = "soc" },
    sor = { seal = "sor" },
    soc_cons = { seal = "soc", cons = 0.4, exo = 0.4 },
    holy = { seal = "sor", cons = 0.3, exo = 0.3, hs = true },
    prot = { seal = "sor", cons = 0.3, exo = 0.3 },
}

function P.Variants(setup) return P.VARIANTS[setup.spec] or P.VARIANTS.ret end

-- Vengeance: Physical and Holy damage up after a crit (stacks on Forever).
local function Vengeance(f)
    local p = f.p
    if p.veng <= 0 then return end
    if f.vengStacks < p.vengStacks then
        f.vengStacks = f.vengStacks + 1
        local m = 1 + f.vengStacks * p.veng / 100
        f.physMul, f.holyMul = p.physMul * m, p.holyMul * m
    end
    Sim.At(f.vengTimer, f.t + p.vengDur)
end

local function VengeanceEnds(f)
    local p = f.p
    f.vengStacks = 0
    f.physMul, f.holyMul = p.physMul, p.holyMul
end

-- Seal of Command's proc: a share of the swing's weapon damage as Holy damage.
-- It can be resisted, not dodged (Classic patch 1.3.0 note): a spell hit roll,
-- then the melee crit chance for double damage [VERIFY].
local function CommandFires(f, me, hand)
    if f.seal ~= "soc" then return false end
    local p, r = f.p, f.r[R_PROC]
    local w = hand == "oh" and f.setup.oh or f.setup.mh
    if Rand(r) * 100 >= f.spellHit then
        Sim.Record(f, "sealOfCommand", RESIST, 0)
        return true
    end
    local dmg = (Sim.WeaponDamage(f, w, false, r) * p.soc.share + p.soc.coef * (f.setup.stats.spell[HOLY] or f.setup.stats.sp or 0))
        * f.holyMul * p.socMul
    local oc = HIT
    if Rand(r) * 100 < f.crit + f.critBonus then oc, dmg = CRIT, dmg * 2 end
    Sim.Record(f, "sealOfCommand", oc, dmg)
    if oc == CRIT then Vengeance(f) end
    return true
end

function P.Prepare(setup, variant)
    local v = P_VARIANT[variant] or P_VARIANT.soc
    local tv, sp, H = setup.tv, Usable(setup, PALADIN_TALENT_SPELL), Hybrid()
    local p = { v = v, procs = {} }
    PrepareMana(setup, p)
    p.critMul = 1.5
    local w = setup.mh
    p.physMul = 1
    if setup.twoHand then p.physMul = 1 + (tv.twoHandSpec or 0) / 100
    elseif w then p.physMul = 1 + (tv.oneHandSpec or 0) / 100 end
    -- Forever's two-hand talent raises Holy damage too (client text).
    p.holyMul = (1 + (tv.sanctityAura or 0) / 100) * ((ns.IS_FOREVER and setup.twoHand) and p.physMul or 1)
    local rank = setup.talents.vengeance or 0
    local va = sp.vengeanceAura or (Sim.ClientData().spells.PALADIN.vengeanceAura or {})[1]
    if ns.IS_FOREVER then
        p.veng = tv.vengeance or 0
        p.vengStacks = max(1, va and va.aura and va.aura.stacks or 1)
    else
        p.veng = rank > 0 and (H.vengeanceEra or {})[min(rank, 5)] or 0
        p.vengStacks = 1
    end
    p.vengDur = Seconds(va and va.dur, 8000)
    -- Improved Seal of Righteousness (Era) / Improved Seals (Forever: every seal and judgement).
    local imp = 1 + (tv.impSeals or 0) / 100
    -- Forever's Improved Seals: the client tables give no value yet (0): a taken
    -- talent is "effect not counted" until its value is known [VERIFY tooltip].
    if ns.IS_FOREVER and (setup.talents.impSeals or 0) > 0 and (tv.impSeals or 0) == 0 then
        Sim.Note(setup, "Improved Seals: effect not counted")
    end
    p.sorMul = imp
    p.socMul = ns.IS_FOREVER and imp or 1
    -- Seals.
    local seal = v.seal
    if seal == "soc" and not sp.sealOfCommand then seal = "sor" end
    if seal == "sor" and not sp.sealOfRighteousness then seal = sp.sealOfCommand and "soc" or nil end
    p.seal = seal
    local speed = w and w.speed or 3
    if seal == "soc" then
        local e = sp.sealOfCommand
        local pct, row = EffectOf((Ref(e, 1) or {}).eff, 31, 2)
        local _, jrow = EffectOf((Ref(e, 2) or {}).eff, 2)
        local jlo = At(Ref(e, 2), jrow, setup.level)
        p.soc = { share = (pct or 70) / 100, coef = row and row[6] or 0, cost = e.cost or 0,
            judge = jlo and { base = jlo, coef = jrow[6] or 0, share = H.judgementOfCommandShare or 0.5 } or nil }
        p.procs[1] = { key = "sealOfCommand", hand = "mh", ppm = H.socPPM or 7,
            icd = Seconds(e.aura and e.aura.icd, 0) > 0 and Seconds(e.aura.icd) or nil, fire = CommandFires }
        p.sealCost = p.soc.cost
    elseif seal == "sor" then
        local e = sp.sealOfRighteousness
        local ref = Ref(e, 1)
        local value, vrow = EffectOf(ref and ref.eff or e.eff, 3, 6)
        value = At(ref or e, vrow, setup.level)
        if ref and ref.eff and ref.eff[2] then value, vrow = At(ref, ref.eff[2], setup.level), ref.eff[2] end
        local jlo, jrow = nil, nil
        if ref and ref.eff and ref.eff[1] and ref.eff[1][1] == 2 then jlo, jrow = At(ref, ref.eff[1], setup.level), ref.eff[1] end
        local spc
        if ns.IS_FOREVER then
            local fast, slow = H.speedFast or 1.15, H.speedSlow or 4
            local x = max(0, min(1, (speed - fast) / (slow - fast)))
            spc = (H.sorSpFast or 0) + ((H.sorSpSlow or 0) - (H.sorSpFast or 0)) * x
        else
            spc = (vrow and vrow[6] or 0) * speed / (H.speedSlow or 4)
        end
        p.sor = { hit = PerSwing(value or 0, speed), coef = spc, cost = e.cost or 0,
            judge = jlo and { base = jlo, coef = jrow[6] or 0, share = 1 } or nil }
        p.sealCost = p.sor.cost
    end
    -- Judgement: Era's uses the seal up (seal again), Forever's keeps it (client text).
    if sp.judgement and seal then
        local j = sp.judgement
        local cd = Seconds(j.cd, 10000)
        -- The game's cooldown is the base one (GetSpellBaseCooldown): the talent always applies.
        cd = max(1, cd + (tv.impJudgement or 0) / 1000)
        p.judge = { cd = cd, cost = j.cost or 0, consumes = not ns.IS_FOREVER }
    end
    if sp.hammerOfWrath then
        local e = sp.hammerOfWrath
        local _, row = Effect(e, 2)
        local base = At(e, row, setup.level)
        p.how = { base = base or 0, coef = row and row[6] or 0, cost = e.cost or 0, cd = Seconds(e.cd, 6000),
            cast = Seconds(e.cast, 1000) }
    end
    if v.cons and sp.consecration then
        local e = sp.consecration
        local tick, coef = 0, 0
        local ref = Ref(e, 1)
        if ref then
            for _, x in ipairs(ref.eff) do if x[1] == 2 then tick = tick + At(ref, x, setup.level) coef = max(coef, x[6]) end end
        else
            local _, row = Effect(e, 6, 27)
            tick, coef = At(e, row, setup.level) or 0, row and row[6] or 0
        end
        local every = Seconds(e.tick, (H.consecrationTick or 1) * 1000)
        p.cons = { tick = tick, coef = coef, every = every > 0 and every or 1, ticks = max(1, floor(Seconds(e.dur, 8000) / max(0.1, every) + 0.5)),
            cost = e.cost or 0, cd = Seconds(e.cd, 8000), mana = v.cons }
    end
    -- Exorcism only where the client's version hits any target (its second effect).
    if v.exo and sp.exorcism and sp.exorcism.eff and #sp.exorcism.eff >= 2 then
        local e = sp.exorcism
        local _, row = Effect(e, 2)
        local base = At(e, row, setup.level)
        p.exo = { base = base or 0, coef = row and row[6] or 0, cost = e.cost or 0, cd = Seconds(e.cd, 15000), mana = v.exo }
    end
    if v.hs and sp.holyShock then
        local e = sp.holyShock
        local _, row = EffectOf((Ref(e, 1) or {}).eff, 2)
        local base = At(Ref(e, 1), row, setup.level)
        if base then p.hs = { base = base, coef = row[6] or 0, cost = e.cost or 0, cd = Seconds(e.cd, 30000) } end
    end
    return p
end

local function PaladinMainSwing(f, tm)
    Sim.WhiteSwing(f, "mh")
    NextSwing(f, tm, f.setup.mh)
end
local function PaladinOffSwing(f, tm)
    Sim.WhiteSwing(f, "oh")
    NextSwing(f, tm, f.setup.oh)
end

local function ConsecrationTick(f, tm)
    local p = f.p
    Sim.Deal(f, "consecration", (p.cons.tick + p.cons.coef * (f.setup.stats.spell[HOLY] or 0)) * f.holyMul)
    f.consLeft = f.consLeft - 1
    if f.consLeft > 0 then Sim.At(tm, f.t + p.cons.every) end
end

local function HammerLands(f)
    local p = f.p
    local oc = Nuke(f, "hammerOfWrath", HOLY, p.how.base, p.how.coef, f.holyMul)
    if oc == CRIT then Vengeance(f) end
end

function P.Start(f)
    local p, setup = f.p, f.setup
    f.mana = p.maxMana
    f.physMul, f.holyMul, f.vengStacks = p.physMul, p.holyMul, 0
    f.seal = p.seal                       -- sealed before the pull
    if setup.mh then
        f.mhTimer = Sim.Timer(f, PaladinMainSwing)
        Sim.At(f.mhTimer, 0)
    end
    if setup.oh then
        f.ohTimer = Sim.Timer(f, PaladinOffSwing)
        Sim.At(f.ohTimer, 0.01)
    end
    f.vengTimer = Sim.Timer(f, VengeanceEnds)
    f.consTimer = Sim.Timer(f, ConsecrationTick)
    f.castTimer = Sim.Timer(f, HammerLands)
    f.consLeft = 0
    if not p.noMana then StartRegen(f) else f.lastCast = -10 end
    Sim.WakeAt(f, f.len * EXECUTE_PHASE)
end

-- Seal of Righteousness adds Holy damage to every swing that lands; crits feed Vengeance.
function P.OnWeaponHit(f, hand, outcome, dmg, yellow)
    if outcome == MISS or outcome == DODGE or outcome == PARRY then return end
    local p = f.p
    if f.seal == "sor" and p.sor then
        Sim.Deal(f, "sealOfRighteousness", (p.sor.hit + p.sor.coef * (f.setup.stats.spell[HOLY] or 0)) * f.holyMul * p.sorMul)
    end
    if outcome == CRIT then Vengeance(f) end
end

local function Judge(f)
    local p = f.p
    local j = f.seal == "soc" and p.soc and p.soc.judge or (f.seal == "sor" and p.sor and p.sor.judge) or nil
    Pay(f, p.judge.cost)
    Sim.Cooldown(f, "judgement", p.judge.cd)
    if j then
        local mul = f.holyMul * (f.seal == "sor" and p.sorMul or p.socMul) * j.share
        local oc = Nuke(f, "judgement", HOLY, j.base, j.coef, mul)
        if oc == CRIT then Vengeance(f) end
    else
        Sim.Record(f, "judgement", HIT, 0)
    end
    if p.judge.consumes then f.seal = nil end
end

function P.Act(f)
    local p, t = f.p, f.t
    if t < f.castEnd then return end
    -- Judgement is off the global cooldown; on Era the seal has to be paid again.
    if p.judge and f.seal and Sim.Ready(f, "judgement") and CanPay(f, p.judge.cost + (p.judge.consumes and p.sealCost or 0)) then
        Judge(f)
    end
    if not Sim.Free(f) then return end
    if p.seal and not f.seal then
        if CanPay(f, p.sealCost) then
            Pay(f, p.sealCost)
            f.seal = p.seal
            Sim.UseGCD(f, 1.5)
            Sim.Record(f, p.seal == "soc" and "sealOfCommandCast" or "sealOfRighteousnessCast", HIT, 0)
        else
            Sim.WakeAt(f, f.regenTimer and f.regenTimer.at or t + REGEN_TICK)
        end
        return
    end
    local frac = p.noMana and 1 or (p.maxMana > 0 and f.mana / p.maxMana or 0)
    if p.how and t >= f.len * EXECUTE_PHASE and Sim.Ready(f, "hammerOfWrath") and CanPay(f, p.how.cost) then
        Pay(f, p.how.cost)
        Sim.Cooldown(f, "hammerOfWrath", p.how.cd)
        Sim.UseGCD(f, 1.5)
        if p.how.cast > 0 then
            f.castEnd = t + p.how.cast
            Sim.At(f.castTimer, f.castEnd)
        else
            HammerLands(f)
        end
        return
    end
    if p.hs and Sim.Ready(f, "holyShock") and CanPay(f, p.hs.cost) then
        Pay(f, p.hs.cost)
        Sim.Cooldown(f, "holyShock", p.hs.cd)
        Sim.UseGCD(f, 1.5)
        local oc = Nuke(f, "holyShock", HOLY, p.hs.base, p.hs.coef, f.holyMul)
        if oc == CRIT then Vengeance(f) end
        return
    end
    if p.cons and Sim.Ready(f, "consecration") and frac >= p.cons.mana and CanPay(f, p.cons.cost) then
        Pay(f, p.cons.cost)
        Sim.Cooldown(f, "consecration", p.cons.cd)
        Sim.UseGCD(f, 1.5)
        f.consLeft = p.cons.ticks
        Sim.At(f.consTimer, t + p.cons.every)
        return
    end
    if p.exo and Sim.Ready(f, "exorcism") and frac >= p.exo.mana and CanPay(f, p.exo.cost) then
        Pay(f, p.exo.cost)
        Sim.Cooldown(f, "exorcism", p.exo.cd)
        Sim.UseGCD(f, 1.5)
        local oc = Nuke(f, "exorcism", HOLY, p.exo.base, p.exo.coef, f.holyMul)
        if oc == CRIT then Vengeance(f) end
        return
    end
end

function P.Finish(f) f.left = f.p.noMana and 0 or f.mana end

Sim.RegisterModel(P)
ns.SimPaladin = P

---------------------------------------------------------------------------
-- Shaman
---------------------------------------------------------------------------
local SH = {
    class = "SHAMAN",
    -- 2: imbues, Rockbiter and spells with points per level, mana per 5, a crit keeps all
    -- 3 Flurry charges, Strength (Enhancement) and Spirit / mana per 5 (casters) weighed.
    version = 2,
    specs = { enh = "Enhancement", ele = "Elemental", resto = "Restoration" },
    damageOnly = { resto = true },
    needsWeapon = function(setup) return setup.spec == "enh" end,   -- Enhancement swings; casters do not
    -- Melee or caster stats by spec (the engine takes a function): every stat the fight uses.
    weightStats = function(setup)
        if setup.spec == "enh" then return { "ap", "crit", "hit", "agi", "str", "skill", "mp5" } end   -- mp5: Stormstrike, shocks
        return { "sp", "scrit", "shit", "int", "spi", "mp5" }
    end,
}

local SHAMAN_TALENT_SPELL = { stormstrike = "stormstrike", elementalMastery = "elementalMastery" }

function SH.Spec(setup)
    local t = setup.talents or {}
    if (t.stormstrike or 0) > 0 then return "enh", false end
    if (t.elementalMastery or 0) > 0 or (t.elementalFury or 0) > 0 then return "ele", false end
    -- Classic trees in the game's order: Elemental, Enhancement, Restoration.
    local read = ns.Conditions and ns.Conditions.ReadTalents and ns.Conditions.ReadTalents()
    if read and read.tabs and #read.tabs >= 3 then
        local best, bestN = nil, 0
        for i, key in ipairs({ "ele", "enh", "resto" }) do
            local n = read.tabs[i].spent or 0
            if n > bestN then best, bestN = key, n end
        end
        if best then return best, false end
    end
    if setup.oh or (setup.mh and setup.mh.kind == "2h") then return "enh", true end
    return "ele", true
end

SH.VARIANTS = {
    enh = { { "wf", "Windfury Weapon, Stormstrike, Earth Shock" },
            { "ft", "Flametongue Weapon, Stormstrike, Earth Shock" },
            { "wf_fs", "Windfury Weapon, Stormstrike, Flame Shock kept up" } },
    enhDW = { { "wf_wf", "Windfury on both weapons, Stormstrike, Earth Shock" },
              { "wf_ft", "Windfury main hand, Flametongue off hand, Stormstrike, Earth Shock" },
              { "ft_ft", "Flametongue on both weapons, Stormstrike, Earth Shock" } },
    ele = { { "lb_cl", "Chain Lightning on cooldown, Lightning Bolt" },
            { "lb", "Lightning Bolt only" },
            { "lb_cl_fs", "Flame Shock kept up, Chain Lightning, Lightning Bolt" } },
    resto = { { "lb_es", "Lightning Bolt, Earth Shock (damage only)" } },
}
local SH_VARIANT = {
    wf = { melee = true, mh = "wf", oh = "wf", shock = "es", shockMana = 0.3 },
    ft = { melee = true, mh = "ft", oh = "ft", shock = "es", shockMana = 0.3 },
    wf_fs = { melee = true, mh = "wf", oh = "wf", shock = "fs", shockMana = 0.3 },
    wf_wf = { melee = true, mh = "wf", oh = "wf", shock = "es", shockMana = 0.3 },
    wf_ft = { melee = true, mh = "wf", oh = "ft", shock = "es", shockMana = 0.3 },
    ft_ft = { melee = true, mh = "ft", oh = "ft", shock = "es", shockMana = 0.3 },
    lb_cl = { cl = true },
    lb = {},
    lb_cl_fs = { cl = true, shock = "fs", shockMana = 0 },
    lb_es = { shock = "es", shockMana = 0.2 },
}

function SH.Variants(setup)
    if setup.spec == "enh" then return setup.oh and SH.VARIANTS.enhDW or SH.VARIANTS.enh end
    return SH.VARIANTS[setup.spec] or SH.VARIANTS.ele
end

-- Flurry: haste on the next swings after a melee crit (the warrior's rule: a swing
-- that refreshed Flurry keeps all 3 charges).
local function UseFlurry(f, had, gen)
    if had > 0 and f.flurryGen == gen then
        f.flurry = had - 1
        if f.flurry == 0 then f.hasteMul = f.hasteMul / f.p.flurryMul end
    end
end

-- Windfury: extra attacks with more attack power; never from its own attacks
-- (the proc entry says noExtra), and another proc never chains from them.
local function WindfuryFires(f, me, hand)
    if f.extraDepth then return false end
    f.extraDepth = true
    f.ap = f.ap + me.ap
    for _ = 1, me.attacks do Sim.WhiteSwing(f, hand, "windfury") end
    f.ap = f.ap - me.ap
    f.extraDepth = nil
    return true
end

-- Flametongue: Fire damage on every hit of that weapon (a spell: hit, crit, resists).
local function FlametongueFires(f, me)
    local p = f.p
    Nuke(f, "flametongue", FIRE, me.base, me.coef, p.physMulFire, 0, p.critMul)
    return true
end

-- Shared by every damage spell: Elemental Focus's Clearcasting chance.
function SH.AfterSpell(f, cast)
    local p = f.p
    if cast and p.focus > 0 and Rand(f.r[R_PROC]) * 100 < p.focus then f.cc = true end
end

local function Imbue(setup, sp, kind, hand, tv, H)
    local w = hand == "mh" and setup.mh or setup.oh
    if not w then return nil end
    if kind == "wf" and sp.windfuryWeapon then
        local ref = Ref(sp.windfuryWeapon, 1)
        local _, aprow = EffectOf(ref and ref.eff, 6)
        local ap = At(ref, aprow, setup.level)
        local n = EffectOf(ref and ref.eff, 19)
        local icd = (H.wfIcd or {})[ns.IS_FOREVER and "forever" or "era"] or 0
        return { key = "windfury", hand = hand, chance = H.wfChance or 20, noExtra = true, icd = icd > 0 and icd or nil,
            ap = (ap or 0) * (1 + (tv.elementalWeaponsWF or 0) / 100), attacks = max(1, floor(n or 1)), fire = WindfuryFires }
    elseif kind == "ft" and sp.flametongueWeapon then
        local e = sp.flametongueWeapon
        local _, vrow = EffectOf((Ref(e, 1) or {}).eff, 3, 2)
        local value = At(Ref(e, 1), vrow, setup.level) or 0
        local _, crow = EffectOf((Ref(e, 2) or {}).eff, 2)
        return { key = "flametongue", hand = hand, chance = 100,
            base = PerSwing(value, w.speed) * (1 + (tv.elementalWeaponsFT or 0) / 100), coef = crow and crow[6] or 0,
            fire = FlametongueFires }
    end
    return nil
end

-- Attack power on your sheet from a Rockbiter Weapon you have on now (the
-- variant picks its own imbue): enchant IDs from the client's imbue spells.
local function RockbiterAP(setup)
    local c = Sim.ClientData()
    local list = c and c.spells.SHAMAN and c.spells.SHAMAN.rockbiterWeapon or {}
    local total = 0
    for _, hand in ipairs({ "mh", "oh" }) do
        local id = setup.tempEnchants and setup.tempEnchants[hand]
        if id then
            for _, e in ipairs(list) do
                local _, row = EffectOf(e.eff, 54, 360)
                if row and row[5] == id then
                    local _, aprow = EffectOf((Ref(e, 1) or {}).eff, 6)
                    total = total + (At(Ref(e, 1), aprow, setup.level) or 0)
                end
            end
        end
    end
    return total
end

-- A nuke the shaman casts: base, coefficient, damage factor, crit bonus.
local function SpellInfo(e, mul, critBonus, level)
    if not e then return nil end
    local _, row = Effect(e, 2)
    local base = At(e, row, level)
    local _, drow = Effect(e, 6)
    local dotTick = At(e, drow, level)
    return { base = base or 0, coef = row and row[6] or 0, cost = e.cost or 0, cast = Seconds(e.cast, 0),
        cd = Seconds(e.cd, 0), mul = mul, crit = critBonus or 0, castGame = e.castGame,
        dot = (drow and drow[2] == 3) and { tick = dotTick, coef = drow[6] or 0, every = Seconds(e.tick, 3000),
            ticks = max(1, floor(Seconds(e.dur, 12000) / max(0.5, Seconds(e.tick, 3000)) + 0.5)) } or nil }
end

function SH.Prepare(setup, variant)
    local v = SH_VARIANT[variant] or SH_VARIANT.lb
    local tv, sp, H = setup.tv, Usable(setup, SHAMAN_TALENT_SPELL), Hybrid()
    local p = { v = v, procs = {} }
    PrepareMana(setup, p)
    p.critMul = 1.5 + 0.5 * (tv.elementalFury or 0) / 100
    p.physMul = 1 + (tv.weaponMastery or 0) / 100
    p.physMulFire = 1
    p.flurryMul = 1 + (tv.flurry or 0) / 100
    p.focus = (setup.talents.elementalFocus or 0) > 0 and (H.elementalFocusChance or 10) or 0
    p.apAdjust = -RockbiterAP(setup)
    p.melee = v.melee and setup.mh ~= nil
    if p.melee then
        for _, hand in ipairs({ "mh", "oh" }) do
            local proc = Imbue(setup, sp, v[hand], hand, tv, H)
            if proc then p.procs[#p.procs + 1] = proc end
        end
        if sp.stormstrike then
            local e = sp.stormstrike
            local pct = EffectOf(e.eff, 31)
            local buff, brow = EffectOf(e.eff, 6)
            p.ss = { cost = e.cost or 0, cd = Seconds(e.cd, 20000), normal = EffectOf(e.eff, 121) ~= nil,
                share = (pct or 100) / 100, mul = 1 + (buff or 20) / 100,
                -- Era: the next Nature damage; Forever: the next Lightning Bolt, Chain Lightning or
                -- Earth Shock (the same spells here: Windfury and Flametongue are not Nature).
                charges = max(1, e.aura and e.aura.charges or 1), dur = Seconds(e.dur, 12000) }
        end
    end
    -- Lightning crit talents (Era) and Concussion.
    local conc = 1 + (tv.concussion or 0) / 100
    local lightningCrit = ns.IS_FOREVER and 0 or ((tv.callOfThunder or 0) + (tv.tidalMastery or 0))
    p.lb = SpellInfo(sp.lightningBolt, conc, lightningCrit, setup.level)
    if p.lb and not p.lb.castGame then p.lb.cast = max(0, p.lb.cast + (tv.lightningMastery or 0) / 1000) end
    if v.cl then
        p.cl = SpellInfo(sp.chainLightning, conc, lightningCrit, setup.level)
        if p.cl and not p.cl.castGame then p.cl.cast = max(0, p.cl.cast + (tv.lightningMastery or 0) / 1000) end
    end
    if v.shock == "es" then p.shock = SpellInfo(sp.earthShock, conc, 0, setup.level) p.shockKey = "earthShock" p.shockSchool = NATURE end
    if v.shock == "fs" then
        p.shock = SpellInfo(sp.flameShock, ns.IS_FOREVER and 1 or conc, 0, setup.level)
        p.shockKey, p.shockSchool = "flameShock", FIRE
        p.es = SpellInfo(sp.earthShock, conc, 0, setup.level)           -- between Flame Shocks
    end
    if p.shock then p.shock.mana = v.shockMana or 0 end
    -- Elemental Mastery (Era: the next spell crits and is free) / Lightning Mastery (Forever: a
    -- faster Lightning Bolt and no Chain Lightning cooldown for a while): the effect kinds say which.
    local em = sp.elementalMastery
    if em and (setup.talents.elementalMastery or 0) > 0 then
        local _, row = EffectOf(em.eff, 6)
        local castCut
        for _, x in ipairs(em.eff or {}) do if x[2] == 107 and x[5] == 10 then castCut = x[3] end end
        p.em = { cd = Seconds(em.cd, 180000), dur = Seconds(em.dur, 15000), castCut = castCut and castCut / 1000 or nil }
    end
    return p
end

local function ShamanMainSwing(f, tm)
    local had, gen = f.flurry, f.flurryGen
    Sim.WhiteSwing(f, "mh")
    UseFlurry(f, had, gen)
    NextSwing(f, tm, f.setup.mh)
end
local function ShamanOffSwing(f, tm)
    local had, gen = f.flurry, f.flurryGen
    Sim.WhiteSwing(f, "oh")
    UseFlurry(f, had, gen)
    NextSwing(f, tm, f.setup.oh)
end

function SH.OnWeaponHit(f, hand, outcome)
    if outcome == CRIT and f.p.flurryMul > 1 then
        if f.flurry == 0 then f.hasteMul = f.hasteMul * f.p.flurryMul end
        f.flurry = FLURRY_SWINGS
        f.flurryGen = f.flurryGen + 1
    end
end

local function DotTick(f, tm)
    local d = f.p.shock.dot
    Sim.Deal(f, "flameShockDot", (d.tick + d.coef * (f.setup.stats.spell[FIRE] or 0)) * f.p.shock.mul)
    f.dotLeft = f.dotLeft - 1
    if f.dotLeft > 0 then Sim.At(tm, f.t + d.every) end
end

-- Lands a nuke: Stormstrike's bonus, Elemental Mastery, Clearcasting chance.
local function Land(f, key, info, school, natureBonus)
    local p = f.p
    local mul = info.mul
    if natureBonus and f.ssLeft > 0 and f.t < f.ssUntil then
        mul = mul * p.ss.mul
        f.ssLeft = f.ssLeft - 1
    end
    local bonus = info.crit
    if f.emCrit then bonus, f.emCrit = 100, false end
    local oc = Nuke(f, key, school, info.base, info.coef, mul, bonus, p.critMul)
    SH.AfterSpell(f, true)
    return oc
end

local function CastLands(f)
    local p, key = f.p, f.casting
    f.casting = nil
    if key == "lightningBolt" then Land(f, key, p.lb, NATURE, true)
    elseif key == "chainLightning" then Land(f, key, p.cl, NATURE, true) end
end

-- The mana a spell costs now (Clearcasting or Elemental Mastery make it free).
local function Cost(f, info)
    if f.cc or f.emFree then return 0 end
    return info.cost
end
local function Spent(f, info)
    if f.cc then f.cc = false
    elseif f.emFree then f.emFree = false
    else Pay(f, info.cost) return end
    f.lastCast = f.t
end

local function LightningMasteryEnds(f) f.lmUp = false end

function SH.Start(f)
    local p, setup = f.p, f.setup
    f.mana = p.maxMana
    f.flurry, f.flurryGen, f.cc, f.emCrit, f.emFree, f.lmUp = 0, 0, false, false, false, false
    f.ssLeft, f.ssUntil, f.casting, f.dotLeft = 0, -1, nil, 0
    f.physMul = p.physMul
    f.ap = f.ap + p.apAdjust
    if p.melee then
        f.mhTimer = Sim.Timer(f, ShamanMainSwing)
        Sim.At(f.mhTimer, 0)
        if setup.oh then
            f.ohTimer = Sim.Timer(f, ShamanOffSwing)
            Sim.At(f.ohTimer, 0.01)
        end
    end
    f.castTimer = Sim.Timer(f, CastLands)
    f.dotTimer = Sim.Timer(f, DotTick)
    f.lmTimer = Sim.Timer(f, LightningMasteryEnds)
    if not p.noMana then StartRegen(f) else f.lastCast = -10 end
end

local function StartCast(f, key, info, castTime)
    Spent(f, info)
    Sim.UseGCD(f, 1.5)
    if castTime > 0 then
        f.casting = key
        f.castEnd = f.t + castTime * (f.castMul or 1)
        Sim.At(f.castTimer, f.castEnd)
    else
        f.casting = key
        CastLands(f)
    end
end

function SH.Act(f)
    local p, t = f.p, f.t
    if f.casting or t < f.castEnd then return end
    -- Off the global cooldown: Elemental / Lightning Mastery.
    if p.em and Sim.Ready(f, "elementalMastery") then
        Sim.Cooldown(f, "elementalMastery", p.em.cd)
        if p.em.castCut then
            f.lmUp = true
            Sim.At(f.lmTimer, t + p.em.dur)
        else
            f.emCrit, f.emFree = true, true
        end
        Sim.Record(f, "elementalMastery", HIT, 0)
    end
    if not Sim.Free(f) then return end
    local frac = p.noMana and 1 or (p.maxMana > 0 and f.mana / p.maxMana or 0)
    if p.ss and Sim.Ready(f, "stormstrike") and CanPay(f, p.ss.cost) then
        Pay(f, p.ss.cost)
        Sim.Cooldown(f, "stormstrike", p.ss.cd)
        Sim.UseGCD(f, 1.5)
        local w = f.setup.mh
        Sim.YellowHit(f, "stormstrike", "mh", Sim.WeaponDamage(f, w, p.ss.normal, f.r[Sim.R_YELLOW]) * p.ss.share)
        f.ssLeft, f.ssUntil = p.ss.charges, t + p.ss.dur
        return
    end
    if p.shock and Sim.Ready(f, "shock") and (frac >= p.shock.mana or Cost(f, p.shock) == 0) and CanPay(f, Cost(f, p.shock)) then
        local info, key, school = p.shock, p.shockKey, p.shockSchool
        -- Flame Shock while its damage over time runs out; Earth Shock in between.
        if key == "flameShock" and f.dotLeft > 1 then
            info, key, school = p.es, "earthShock", NATURE
        end
        if info then
            Spent(f, info)
            Sim.Cooldown(f, "shock", info.cd > 0 and info.cd or 6)
            Sim.UseGCD(f, 1.5)
            local oc = Land(f, key, info, school, school == NATURE)
            if key == "flameShock" and oc ~= RESIST and info.dot then
                f.dotLeft = info.dot.ticks
                Sim.At(f.dotTimer, t + info.dot.every)
            end
            return
        end
    end
    if p.cl and (Sim.Ready(f, "chainLightning") or f.lmUp) and CanPay(f, Cost(f, p.cl)) then
        if not f.lmUp then Sim.Cooldown(f, "chainLightning", max(0, p.cl.cd)) end
        StartCast(f, "chainLightning", p.cl, p.cl.cast)
        return
    end
    if p.lb and not p.melee and CanPay(f, Cost(f, p.lb)) then
        StartCast(f, "lightningBolt", p.lb, max(0, p.lb.cast - (f.lmUp and p.em.castCut and -p.em.castCut or 0)))
        return
    end
    if not p.melee and not p.noMana then
        -- Out of mana: wait for the next regen tick.
        Sim.WakeAt(f, f.regenTimer.at)
    end
end

function SH.Finish(f) f.left = f.p.noMana and 0 or f.mana end

Sim.RegisterModel(SH)
ns.SimShaman = SH
