-- TALOD - the caster models for the simulator (Sim.lua): Mage (Fire, Frost,
-- Arcane), Warlock (Affliction, Destruction, Demonology; the Imp as a second
-- actor) and Priest (Shadow; Discipline and Holy as damage-only sims of their
-- talents). Built like the Warrior model (loot-sim-model-guide in the
-- developer notes); every mechanic is sourced in docs/DATA.md, "Caster models".
--
-- How a caster fights here:
--  * one spell at a time: a cast time (the game's, talents included, or the
--    table's minus the talent), the global cooldown, cooldowns; the mana is
--    paid when the cast starts, the spell lands when it ends;
--  * direct spells roll hit, crit (x1.5, more with Ice Shards / Ruin) and
--    partial resists (the engine's Sim.SpellHit), damage = base + coefficient
--    x your spell power of the school, the coefficient from the client table;
--  * DoTs roll hit once when applied (binary), then tick on a timer with the
--    per-tick coefficient from the client table; they never crit; debuffs on
--    the target (Fire Vulnerability, Shadow Weaving, Shadow Vulnerability)
--    count when a tick lands; channels (Arcane Missiles: each missile rolls;
--    Mind Flay: one roll, then ticks) keep you busy for their length;
--  * mana: your maximum and your regen are the game's; a regen tick every 2 s,
--    the regen while casting (talents) for 5 s after a spell that cost mana
--    completes, the full regen after that (the five-second rule); out of mana
--    you wait for it (no wand). Mages Evocate when low, warlocks Life Tap
--    (health is not modelled: the dummy never hits back).
-- Talents that are already on your sheet (Arcane Mind's mana, Forever's sheet
-- auras for crit and hit) are not added again; talents that change single
-- spells (a spell modifier the sheet never shows) are added here.

local ADDON_NAME, ns = ...
local Sim = ns.Sim
if not Sim then return end
local S = ns.Secret

local max, min, floor = math.max, math.min, math.floor
local Rand = Sim.Rand
local HIT, CRIT, RESIST = Sim.HIT, Sim.CRIT, Sim.RESIST
local R_SPELL, R_PROC, R_FIGHT, R_PET = Sim.R_SPELL, Sim.R_PROC, Sim.R_FIGHT, Sim.R_PET

-- Schools as Sim.SpellHit takes them (GetSpellBonusDamage indexes) from the
-- client table's school mask.
local HOLY, FIRE, FROST, SHADOW, ARCANE = 2, 3, 5, 6, 7
local SCHOOL = { [2] = 2, [4] = 3, [8] = 4, [16] = 5, [32] = 6, [64] = 7 }

local GCD = 1.5
local REGEN_TICK = 2          -- s between mana regen ticks
local FIVE_SECONDS = 5        -- regen while casting for this long after a spell that cost mana
local EXECUTE_PHASE = 0.8     -- the last fifth of the fight: the target is under 20 % health

local C = {}                  -- shared caster machinery (ns.SimCasters)
ns.SimCasters = C

---------------------------------------------------------------------------
-- Spell entries (generated table + the game's cast / cooldown / cost)
---------------------------------------------------------------------------
-- The first effect of kind `effect` (and aura `aura` when given).
local function Eff(entry, effect, aura)
    for _, e in ipairs(entry and entry.eff or {}) do
        if e[1] == effect and (not aura or e[2] == aura) then return e end
    end
    return nil
end
C.Eff = Eff

-- Average value of an effect at your level: (low + high) / 2 plus the points
-- per level from the spell's level up to its maximum level.
local function Points(entry, e, level)
    local v = (e[3] + e[4]) / 2
    local per = e[8] or 0
    if per ~= 0 and (entry.maxLevel or 0) > 0 then
        v = v + per * max(0, min(level, entry.maxLevel) - (entry.level or 0))
    end
    return v
end
C.Points = Points

-- An extra (aura) entry from the client table, by key: its first entry.
local function Extra(class, key)
    local c = Sim.ClientData()
    local list = c and c.spells and c.spells[class] and c.spells[class][key]
    return list and list[1] or nil
end
C.Extra = Extra

-- A spell for a run: { key, school, base, coef, cast, cost, cd, gcd, mul,
-- costMul, hitBonus, critBonus, critMul, dot = { amount, coef, period,
-- ticks, mul }, chan = ... }, or nil when you do not know it.
function C.Spell(setup, key, opts)
    local e = setup.spells[key]
    if not e then return nil end
    opts = opts or {}
    local s = { key = key, id = e.id, school = SCHOOL[e.school] or SHADOW, mul = 1, costMul = 1, hitBonus = 0,
        critBonus = 0, critMul = 1.5 }
    local direct = Eff(e, 2)
    if direct then s.base, s.coef = Points(e, direct, setup.level), direct[6] or 0 end
    local dot = Eff(e, 6, 3) or Eff(e, 6, 53)
    if dot and (dot[10] or 0) > 0 and (e.dur or 0) > 0 then
        local extra = opts.extraDur or 0
        s.dot = { amount = Points(e, dot, setup.level), coef = dot[6] or 0, period = dot[10] / 1000,
            ticks = floor((e.dur + extra) / dot[10] + 1e-6), mul = 1, key = opts.dotKey or key }
    end
    local cast = e.cast or 0
    if not e.castGame and opts.castTalent then cast = cast + opts.castTalent end
    s.cast = max(0, cast) / 1000
    s.cost = e.cost or 0
    local cd = e.cd or 0
    if not e.cdGame and opts.cdTalent then cd = cd + opts.cdTalent end
    s.cd = max(0, cd) / 1000
    s.gcd = (e.gcd and e.gcd > 0) and e.gcd / 1000 or 0
    s.dur = (e.dur or 0) / 1000
    s.entry = e
    return s
end

-- Spells a talent teaches count when the game says you know them, or your talents have them.
function C.Known(setup, key, talent)
    local e = setup.spells[key]
    if not e then return false end
    if not talent or e.source == "game" then return true end
    return (setup.talents[talent] or 0) > 0
end

-- Finishes a spell's per-run numbers: the options table SpellHit reads.
function C.Finish(s)
    if not s then return nil end
    s.opts = { critBonus = s.critBonus, critMul = s.critMul, hitBonus = s.hitBonus }
    if s.dot then s.dot.mul = s.dot.mul * s.mul end
    return s
end

---------------------------------------------------------------------------
-- Per run: mana and regen
---------------------------------------------------------------------------
function C.Prepare(setup, p)
    local st = setup.stats
    -- No mana known (a hand-built setup; the game's read refuses instead): unlimited, labelled.
    p.noMana = st.mana == nil
    if p.noMana then Sim.Note(setup, Sim.MANA_UNKNOWN_NOTE) end
    p.maxMana = p.noMana and 1e9 or max(0, st.mana)
    p.regen = max(0, st.regen or 0)
    p.regenCast = max(0, st.regenCast or 0)
    p.mp5 = st.mp5 or 0
    return p
end

---------------------------------------------------------------------------
-- Per fight: timers and casting
---------------------------------------------------------------------------
local function SP(f, school)
    local st = f.setup.stats
    return (st.spell[school] or st.sp or 0) + (f.spBonus or 0)
end
C.SP = SP

-- The hit roll of a spell that cannot partially resist (DoTs, Mind Flay).
local function Lands(f, s)
    return Rand(f.r[R_SPELL]) * 100 < min(99, f.spellHit + (s.hitBonus or 0))
end
C.Lands = Lands

local function Land(f, s)
    if s.cost > 0 then f.lastCast = f.t end
    s.land(f, s)
end

local function LandTimer(f)
    local s = f.pending
    f.pending = nil
    if s then Land(f, s) end
end

local function ManaTick(f, tm)
    local p = f.p
    local per
    if f.t < f.evoUntil then
        per = p.regen * p.evoMul
    elseif f.t - f.lastCast >= FIVE_SECONDS then
        per = p.regen
    else
        per = p.regenCast
    end
    local m = f.mana + REGEN_TICK * (per + p.mp5 / 5)
    f.mana = m > p.maxMana and p.maxMana or (m < 0 and 0 or m)
    Sim.At(tm, f.t + REGEN_TICK)
end

local function DotTick(f, tm)
    local d = tm.arg
    Sim.Deal(f, d.key, d.tick * f.smul[d.school] * f.spellMul)
    d.left = d.left - 1
    local hook = f.p.tick
    if hook then hook(f, d) end
    if d.left > 0 then Sim.At(tm, f.t + d.period) else d.up = false end
end

local function ChanTick(f, tm)
    local s = f.chan
    if not s then return end
    if s.missile then
        local m = s.mul * f.smul[s.school]
        Sim.SpellHit(f, s.key, s.school, s.mBase * m, s.mCoef * m, s.opts)
    else
        Sim.Deal(f, s.key, f.chanTick * f.smul[s.school] * f.spellMul)
    end
    f.chanLeft = f.chanLeft - 1
    if f.chanLeft > 0 then
        Sim.At(tm, f.t + s.chanPeriod)
    else
        f.chan = nil
        f.lastCast = f.t
    end
end

-- A DoT slot for a spell (made in Start; one per spell and fight).
function C.Dot(f, s)
    if not (s and s.dot) then return nil end
    -- The slot's table is kept on the fight table and reused (no garbage per fight).
    local cache = f.dotCache
    if not cache then cache = {} f.dotCache = cache end
    local d = cache[s.key]
    if not d then d = {} cache[s.key] = d end
    d.key, d.school, d.period, d.ticks, d.left, d.up = s.dot.key, s.school, s.dot.period, s.dot.ticks, 0, false
    d.endsAt, d.tick, d.s = -1, 0, s
    d.timer = Sim.Timer(f, DotTick, d)
    f.dots[s.key] = d
    return d
end

-- Starts (or restarts) a DoT that already hit.
local function StartDot(f, s, d)
    local dot = s.dot
    -- A refresh landing at the very moment the old one's tick is due: that
    -- tick is the old DoT's and comes first (two timers at one time fire in
    -- the order they were made, and the land timer is older than the DoT's).
    if d.up and d.left > 0 and d.timer.at <= f.t + 1e-6 then DotTick(f, d.timer) end
    d.tick = (dot.amount + dot.coef * SP(f, s.school)) * dot.mul
    d.left, d.up = d.ticks, true
    d.endsAt = f.t + d.ticks * d.period
    Sim.At(d.timer, f.t + d.period)
end
C.StartDot = StartDot

-- Seconds a DoT still runs (0 when down).
function C.DotLeft(f, key)
    local d = f.dots[key]
    if not d or not d.up then return 0 end
    return d.endsAt - f.t
end

function C.StopDot(f, key)
    local d = f.dots[key]
    if d then d.up = false d.left = 0 Sim.Cancel(d.timer) end
end

-- Land functions (s.land): direct, DoT, both, channel.
local function Direct(f, s)
    local p = f.p
    if p.pre then p.pre(f, s) end
    local m = s.mul * f.smul[s.school]
    local oc, dmg = Sim.SpellHit(f, s.key, s.school, s.base * m, s.coef * m, s.opts)
    if p.post then p.post(f, s, oc, dmg) end
    return oc, dmg
end
C.Direct = Direct

local function DotOnly(f, s)
    local p = f.p
    if Lands(f, s) then
        StartDot(f, s, f.dots[s.key])
        Sim.Record(f, s.key, HIT, 0)
        if p.post then p.post(f, s, HIT, 0) end
    else
        Sim.Record(f, s.key, RESIST, 0)
        if p.post then p.post(f, s, RESIST, 0) end
    end
end
C.DotOnly = DotOnly

local function Hybrid(f, s)
    local oc = Direct(f, s)
    if oc ~= RESIST then StartDot(f, s, f.dots[s.key]) end
end
C.Hybrid = Hybrid

local function Channel(f, s)
    local p = f.p
    f.chan, f.chanLeft = s, s.chanTicks
    f.castEnd = f.t + s.chanTicks * s.chanPeriod
    if not s.missile then
        if not Lands(f, s) then
            Sim.Record(f, s.key, RESIST, 0)
            f.chan, f.castEnd = nil, f.t
            if p.post then p.post(f, s, RESIST, 0) end
            return
        end
        f.chanTick = (s.mBase + s.mCoef * SP(f, s.school)) * s.mul
    end
    if p.post then p.post(f, s, HIT, 0) end
    Sim.At(f.chanTimer, f.t + s.chanPeriod)
end
C.Channel = Channel

-- Makes a spell a channel: ticks from its periodic effect (Mind Flay) or
-- the spell each tick triggers (Arcane Missiles: missiles that roll).
function C.MakeChannel(s, level)
    local e = s.entry
    local trig = Eff(e, 6, 23)
    if trig and e.tr then
        local m = nil
        for _, x in ipairs(e.tr) do if x[1] == 2 then m = x break end end
        if not m then return nil end
        s.missile = true
        -- The missile spell's own level range (generated as trLevel / trMaxLevel).
        s.mBase = Points({ level = e.trLevel, maxLevel = e.trMaxLevel }, m, level)
        s.mCoef = m[6] or 0
        s.chanPeriod = trig[10] / 1000
    else
        local d = Eff(e, 6, 3)
        if not d or (d[10] or 0) <= 0 then return nil end
        s.mBase, s.mCoef = Points(e, d, level), d[6] or 0
        s.chanPeriod = d[10] / 1000
        s.dot = nil
    end
    s.chanTicks = max(1, floor(s.dur / s.chanPeriod + 1e-6))
    s.land = Channel
    return s
end

-- Mana: what a spell costs now (Clearcasting / Inner Focus: nothing).
local function Cost(f, s)
    if f.freeCast then return 0 end
    return s.cost * s.costMul * f.costMul
end
function C.Afford(f, s) return s ~= nil and f.mana >= Cost(f, s) end
function C.Ready(f, s) return s ~= nil and Sim.Ready(f, s.key) and f.mana >= Cost(f, s) end

-- Starts a spell (the caller checked Sim.Free, the cooldown and the mana).
function C.Cast(f, s)
    local cost = Cost(f, s)
    if f.freeCast and s.cost > 0 then f.freeCast = false end
    f.mana = f.mana - cost
    f.spent = cost
    local cast = s.cast
    if cast > 0 and f.instantNext then
        cast = 0
        f.instantNext = false
    end
    if s.gcd > 0 then Sim.UseGCD(f, s.gcd) end
    if s.cd > 0 then Sim.Cooldown(f, s.key, s.cd) end
    if cast > 0 then
        f.castEnd = f.t + cast * (f.castMul or 1)
        f.pending = s
        Sim.At(f.landTimer, f.castEnd)
    else
        Land(f, s)
    end
end

-- A cooldown with no damage (recorded so tests see it fired).
function C.Use(f, key, cd, gcd)
    if cd and cd > 0 then Sim.Cooldown(f, key, cd) end
    if gcd and gcd > 0 then Sim.UseGCD(f, gcd) end
    Sim.Record(f, key, HIT, 0)
end

-- Per fight: the caster's state and timers (call first in a model's Start).
function C.Start(f)
    f.smul = f.smul or {}
    for i = 2, 7 do f.smul[i] = 1 end
    if f.dots then wipe(f.dots) else f.dots = {} end
    f.costMul, f.freeCast, f.instantNext = 1, false, false
    f.lastCast, f.evoUntil, f.pending, f.chan, f.chanLeft, f.chanTick = -10, -1, nil, nil, 0, 0
    f.scritBonus, f.spBonus, f.spent = 0, 0, 0
    f.landTimer = Sim.Timer(f, LandTimer)
    f.chanTimer = Sim.Timer(f, ChanTick)
    -- The regen ticks run on the server's own clock: a random phase, the same in every setup.
    Sim.At(Sim.Timer(f, ManaTick), Rand(f.r[R_FIGHT]) * REGEN_TICK)
end

function C.FinishFight(f) f.left = f.p.noMana and 0 or f.mana end

-- Busy casting or channelling?
local function Busy(f) return f.t < f.castEnd or f.pending ~= nil end
C.Busy = Busy

-- The talent tree with the most points (Classic trees), keys in tree order.
function C.TreeSpec(keys)
    local read = ns.Conditions and ns.Conditions.ReadTalents and ns.Conditions.ReadTalents()
    if not (read and read.tabs and #read.tabs >= #keys) then return nil end
    local best, bestN = nil, 0
    for i, key in ipairs(keys) do
        local n = read.tabs[i].spent or 0
        if n > bestN then best, bestN = key, n end
    end
    return best
end

local function Talented(setup, ...)
    local t = setup.talents or {}
    for i = 1, select("#", ...) do
        if (t[select(i, ...)] or 0) > 0 then return true end
    end
    return false
end

-- The value of the first effect of `aura` on an extra (aura) entry, or `default`.
local function AuraValue(class, key, aura, default)
    local e = Extra(class, key)
    local x = e and Eff(e, 6, aura)
    return x and x[3] or default, e
end

-- The duration (s) of an extra entry, or `default`.
local function AuraTime(class, key, default)
    local e = Extra(class, key)
    local d = e and e.dur or 0
    return d > 0 and d / 1000 or default
end

---------------------------------------------------------------------------
-- Mage
---------------------------------------------------------------------------
local MG = {
    class = "MAGE",
    -- 2: Intellect per spell crit 59.5 (was 69.88); 3: Winter's Chill Era-only and on Frost
    -- spells only, Forever's Fire Power per Fire effect on the target, Arcane Missiles with
    -- points per level, mana per 5 weighed; 4: Improved Scorch from another mage (buff
    -- switches) keeps the target at full Fire Vulnerability.
    version = 4,
    specs = { fire = "Fire", frost = "Frost", arcane = "Arcane" },
    damageOnly = {},
    weightStats = { "sp", "scrit", "shit", "int", "spi", "mp5" },
}

local FV_STACKS, WC_STACKS, WC_CRIT = 5, 5, 2    -- Fire Vulnerability / Winter's Chill stacks; +2 % crit per Winter's Chill
local COMBUSTION_STEP, COMBUSTION_CRITS = 10, 3  -- +10 % fire crit per fire spell, gone after 3 crits
local IGNITE_TICKS, IGNITE_PERIOD = 2, 2
local EVOCATE_AT = 0.12                          -- Evocation below this share of your mana

function MG.Spec(setup)
    if Talented(setup, "combustion", "pyroblast", "ignite") then return "fire", false end
    if Talented(setup, "arcanePower", "presenceOfMind") then return "arcane", false end
    if Talented(setup, "iceShards", "wintersChill", "impFrostbolt", "piercingIce") then return "frost", false end
    local tree = C.TreeSpec({ "arcane", "fire", "frost" })
    if tree then return tree, false end
    return "frost", true
end

MG.VARIANTS = {
    fire = { { "fire_scorch", "Fireball, Scorch for Fire Vulnerability, Fire Blast, Combustion, Pyroblast first" },
             { "fire_plain", "Fireball, Combustion, Pyroblast first" } },
    frost = { { "frost_bolt", "Frostbolt" },
              { "frost_blast", "Frostbolt, Fire Blast on cooldown" } },
    arcane = { { "arc_missiles", "Arcane Missiles, Arcane Power and Presence of Mind on cooldown" },
               { "arc_frostbolt", "Frostbolt, Arcane Power and Presence of Mind on cooldown" } },
}
local MG_VARIANT = {
    fire_scorch = { main = "fireball", scorch = true, blast = true, pyro = true },
    fire_plain = { main = "fireball", pyro = true },
    frost_bolt = { main = "frostbolt" },
    frost_blast = { main = "frostbolt", blast = true },
    arc_missiles = { main = "arcaneMissiles" },
    arc_frostbolt = { main = "frostbolt" },
}

function MG.Variants(setup) return MG.VARIANTS[setup.spec] or MG.VARIANTS.frost end

-- Ignite: a fire crit adds its share to the burning pool, spread over 2 ticks.
local function IgniteTick(f, tm)
    if f.ignLeft <= 0 then return end
    Sim.Deal(f, "ignite", f.ignTick)
    f.ignPool = f.ignPool - f.ignTick
    f.ignLeft = f.ignLeft - 1
    if f.ignLeft > 0 then Sim.At(tm, f.t + IGNITE_PERIOD) end
end

local function Nothing() end

-- Forever's Fire Power: +value % per Fire effect of yours on the target (Fireball's and
-- Pyroblast's burns, Ignite, Fire Vulnerability), at most 4 (the client's text).
local function FireSmul(f)
    local p = f.p
    local m = 1 + f.fvStacks * (p.fv and p.fv.pct or 0) / 100
    if p.firePowerPer > 0 then
        local n, d = 0, f.dots
        if d.fireball and d.fireball.up then n = n + 1 end
        if d.pyroblast and d.pyroblast.up then n = n + 1 end
        if f.ignLeft > 0 then n = n + 1 end
        if f.fvStacks > 0 then n = n + 1 end
        if n > 4 then n = 4 end
        m = m * (1 + n * p.firePowerPer / 100)
    end
    f.smul[FIRE] = m
end

local function FireVulnEnds(f)
    f.fvStacks = f.fvExt or 0
    FireSmul(f)
end

local function ChillEnds(f)
    f.wcStacks = 0
    f.wcCrit = 0
end

local function ArcanePowerEnds(f)
    local p = f.p
    f.spellMul = f.spellMul / p.ap.mul
    f.costMul = f.costMul / p.ap.mul
end

local function MagePre(f, s)
    if f.combOn and s.school == FIRE then
        f.combStacks = f.combStacks + 1
        f.scritBonus = f.scritBonus + COMBUSTION_STEP
    end
    if s.school == FIRE and f.p.firePowerPer > 0 then FireSmul(f) end
    -- Winter's Chill (Era): Frost spells only (the aura's text), for this spell's roll.
    f.wcApplied = s.school == FROST and f.wcCrit or 0
    f.scritBonus = f.scritBonus + f.wcApplied
end

local function MagePost(f, s, oc, dmg)
    local p = f.p
    f.scritBonus = f.scritBonus - f.wcApplied
    f.wcApplied = 0
    if oc == RESIST then return end
    local r = f.r[R_PROC]
    if p.cc > 0 and Rand(r) * 100 < p.cc then
        f.freeCast = true
        Sim.Record(f, "clearcasting", HIT, 0)
    end
    if oc == CRIT then
        if p.moe > 0 and (s.school == FIRE or s.school == FROST) and f.spent > 0 then
            f.mana = min(p.maxMana, f.mana + f.spent * p.moe)
        end
        if s.school == FIRE and p.ignite > 0 and dmg > 0 then
            local left = f.ignLeft > 0 and f.ignPool or 0
            f.ignPool = left + dmg * p.ignite
            f.ignTick = f.ignPool / IGNITE_TICKS
            f.ignLeft = IGNITE_TICKS
            Sim.At(f.ignTimer, f.t + IGNITE_PERIOD)
        end
        if f.combOn and s.school == FIRE then
            f.combCrits = f.combCrits + 1
            if f.combCrits >= COMBUSTION_CRITS then
                f.combOn = false
                f.scritBonus = f.scritBonus - COMBUSTION_STEP * f.combStacks
            end
        end
    end
    if s.key == "scorch" and p.fv and Rand(r) * 100 < p.fv.chance then
        if f.fvStacks < FV_STACKS then f.fvStacks = f.fvStacks + 1 end
        FireSmul(f)
        f.fvEnds = f.t + p.fv.time
        Sim.At(f.fvTimer, f.fvEnds)
    end
    if s.school == FROST and p.wc and Rand(r) * 100 < p.wc.chance then
        if f.wcStacks < WC_STACKS then
            f.wcStacks = f.wcStacks + 1
            f.wcCrit = f.wcCrit + WC_CRIT
        end
        Sim.At(f.wcTimer, f.t + p.wc.time)
    end
end

function MG.Prepare(setup, variant)
    local v = MG_VARIANT[variant] or MG_VARIANT.frost_bolt
    local tv = setup.tv
    local era = not ns.IS_FOREVER
    local p = C.Prepare(setup, { v = v, pre = MagePre, post = MagePost })
    local allMul = 1 + (tv.arcaneInstability or 0) / 100
    -- Era's Arcane Instability crit is a spell modifier; Forever's is a sheet aura (already in your crit).
    local allCrit = era and (tv.arcaneInstability or 0) or 0
    -- Fire Power: Era +value % on every Fire spell; Forever +value % per Fire effect of yours
    -- on the target, up to 4 (FireSmul; the per-rank size is our reading [VERIFY in game]).
    local fireMul = era and (1 + (tv.firePower or 0) / 100) or 1
    p.firePowerPer = era and 0 or (tv.firePower or 0)
    local frostMul = 1 + (tv.piercingIce or 0) / 100
    local frostCritMul = 1 + 0.5 * (1 + (tv.iceShards or 0) / 100)
    local precision = era and (tv.elementalPrecision or 0) or 0
    local function School(s)
        if not s then return nil end
        s.mul = s.mul * allMul
        s.critBonus = s.critBonus + allCrit
        if s.school == FIRE then
            s.mul = s.mul * fireMul
            s.critBonus = s.critBonus + (tv.criticalMass or 0)
            s.hitBonus = s.hitBonus + precision
        elseif s.school == FROST then
            s.mul = s.mul * frostMul
            s.critMul = frostCritMul
            s.hitBonus = s.hitBonus + precision
            if not s.entry.costGame then s.costMul = s.costMul * (1 + (tv.frostChanneling or 0) / 100) end
        elseif s.school == ARCANE then
            s.hitBonus = s.hitBonus + (tv.arcaneFocus or 0)
        end
        return s
    end
    local fb = School(C.Spell(setup, "fireball", { castTalent = tv.impFireball, dotKey = "fireballDot" }))
    if fb then fb.land = fb.dot and Hybrid or Direct end
    p.fireball = C.Finish(fb)
    local frost = School(C.Spell(setup, "frostbolt", { castTalent = tv.impFrostbolt }))
    if frost then frost.land = Direct end
    p.frostbolt = C.Finish(frost)
    local scorch = School(C.Spell(setup, "scorch"))
    if scorch then scorch.land = Direct scorch.critBonus = scorch.critBonus + (tv.incinerate or 0) end
    p.scorch = C.Finish(scorch)
    local blast = School(C.Spell(setup, "fireBlast"))
    if blast then blast.land = Direct blast.critBonus = blast.critBonus + (tv.incinerate or 0) end
    p.fireBlast = C.Finish(blast)
    if C.Known(setup, "pyroblast", "pyroblast") then
        local pyro = School(C.Spell(setup, "pyroblast", { dotKey = "pyroblastDot" }))
        if pyro then pyro.land = pyro.dot and Hybrid or Direct end
        p.pyroblast = C.Finish(pyro)
    end
    local am = School(C.Spell(setup, "arcaneMissiles"))
    p.arcaneMissiles = am and C.Finish(C.MakeChannel(am, setup.level)) or nil
    if C.Known(setup, "arcanePower", "arcanePower") then
        local e = setup.spells.arcanePower
        local x = Eff(e, 6, 108)
        p.ap = { cd = max(1000, e.cd or 180000) / 1000, mul = 1 + (x and x[3] or 30) / 100,
            time = (e.dur or 15000) > 0 and e.dur / 1000 or 15 }
    end
    if C.Known(setup, "presenceOfMind", "presenceOfMind") then
        p.pom = { cd = max(1000, setup.spells.presenceOfMind.cd or 180000) / 1000 }
    end
    if C.Known(setup, "combustion", "combustion") then
        p.comb = { cd = max(1000, setup.spells.combustion.cd or 180000) / 1000 }
    end
    if setup.spells.evocation then
        local e = setup.spells.evocation
        local x = Eff(e, 6, 110)
        p.evo = { cd = max(1000, e.cd or 480000) / 1000, time = (e.dur or 8000) > 0 and e.dur / 1000 or 8 }
        p.evoMul = 1 + (x and x[3] or 1500) / 100
    end
    p.evoMul = p.evoMul or 1
    p.cc = tv.arcaneConcentration or 0
    p.moe = (tv.masterOfElements or 0) / 100
    p.ignite = (tv.ignite or 0) / 100
    if (tv.impScorch or 0) > 0 then
        local pct = AuraValue("MAGE", "fireVulnerability", 87, nil) or AuraValue("MAGE", "fireVulnerability", 270, 3)
        p.fv = { chance = tv.impScorch, pct = pct, time = AuraTime("MAGE", "fireVulnerability", 30) }
    end
    -- Winter's Chill: Era's aura gives Frost spells +2 % crit per stack. Forever's talent only
    -- raises the damage of your next Cone of Cold (client text of 11180 / 12579), a spell no
    -- variant casts: nothing on Forever.
    if era and (tv.wintersChill or 0) > 0 then
        p.wc = { chance = tv.wintersChill, time = AuraTime("MAGE", "wintersChillAura", 15) }
    end
    p.main = p[v.main] or p.frostbolt or p.fireball or p.scorch or p.arcaneMissiles
    return p
end

function MG.Start(f)
    C.Start(f)
    local p = f.p
    for _, key in ipairs({ "fireball", "pyroblast" }) do C.Dot(f, p[key]) end
    f.fvStacks, f.fvEnds, f.wcStacks, f.wcCrit, f.wcApplied = 0, -1, 0, 0, 0
    f.combOn, f.combStacks, f.combCrits = false, 0, 0
    f.ignPool, f.ignTick, f.ignLeft = 0, 0, 0
    f.opened = false
    -- Improved Scorch from another mage (buff switches, SimBuffs: setup.extStacks):
    -- the target keeps the full stacks, so yours add none and they never fall off.
    f.fvExt = f.setup.extStacks and f.setup.extStacks.improvedScorch or 0
    if f.fvExt > 0 and p.fv then
        f.fvStacks, f.fvEnds = f.fvExt, math.huge
        FireSmul(f)
    end
    f.ignTimer = Sim.Timer(f, IgniteTick)
    f.fvTimer = Sim.Timer(f, FireVulnEnds)
    f.wcTimer = Sim.Timer(f, ChillEnds)
    f.apTimer = Sim.Timer(f, ArcanePowerEnds)
    f.evoTimer = Sim.Timer(f, Nothing)
end

function MG.Act(f)
    if Busy(f) then return end
    local p, t = f.p, f.t
    local v = p.v
    -- Off the global cooldown.
    if p.ap and Sim.Ready(f, "arcanePower") then
        f.spellMul = f.spellMul * p.ap.mul
        f.costMul = f.costMul * p.ap.mul
        Sim.At(f.apTimer, t + p.ap.time)
        C.Use(f, "arcanePower", p.ap.cd)
    end
    if p.comb and Sim.Ready(f, "combustion") and not f.combOn then
        f.combOn, f.combStacks, f.combCrits = true, 0, 0
        C.Use(f, "combustion", p.comb.cd)
    end
    if not Sim.Free(f) then return end
    if p.evo and f.mana < p.maxMana * EVOCATE_AT and Sim.Ready(f, "evocation") then
        Sim.UseGCD(f, GCD)
        Sim.Cooldown(f, "evocation", p.evo.cd)
        f.castEnd = t + p.evo.time
        f.evoUntil = f.castEnd
        Sim.At(f.evoTimer, f.castEnd)
        Sim.Record(f, "evocation", HIT, 0)
        return
    end
    if p.pom and Sim.Ready(f, "presenceOfMind") and not f.instantNext then
        f.instantNext = true
        C.Use(f, "presenceOfMind", p.pom.cd)
    end
    -- Presence of Mind: spend it on a spell with a cast time.
    if f.instantNext then
        local s = p.pyroblast or p.frostbolt or p.fireball
        if C.Afford(f, s) then C.Cast(f, s) end
        return
    end
    if v.pyro and not f.opened and p.pyroblast then
        f.opened = true
        if C.Afford(f, p.pyroblast) then C.Cast(f, p.pyroblast) return end
    end
    if v.scorch and p.fv and p.scorch and (f.fvStacks < FV_STACKS or f.fvEnds - t < 5) then
        if C.Afford(f, p.scorch) then C.Cast(f, p.scorch) end
        return
    end
    if v.blast and C.Ready(f, p.fireBlast) then C.Cast(f, p.fireBlast) return end
    local s = p.main
    if s and C.Ready(f, s) then C.Cast(f, s) end
end

MG.Finish = C.FinishFight
Sim.RegisterModel(MG)
ns.SimMage = MG

---------------------------------------------------------------------------
-- Warlock
---------------------------------------------------------------------------
local WL = {
    class = "WARLOCK",
    -- 2: Destruction with Demonic Sacrifice (the DS / Ruin build) gets a sacrificing
    -- variant; mana per 5 weighed. 3: the DS / Ruin build also tries sacrifice + Corruption.
    version = 3,
    specs = { affliction = "Affliction", destruction = "Destruction", demonology = "Demonology" },
    damageOnly = {},
    weightStats = { "sp", "scrit", "shit", "int", "spi", "mp5" },
}

local ISB_CHARGES = 4

function WL.Spec(setup)
    if Talented(setup, "ruin", "devastation", "conflagrate") and not ns.IS_FOREVER then return "destruction", false end
    if Talented(setup, "ruin", "devastation") then return "destruction", false end
    if Talented(setup, "demonicSacrifice", "impImp") then return "demonology", false end
    if Talented(setup, "siphonLife", "nightfall", "shadowMastery", "impCorruption") then return "affliction", false end
    local tree = C.TreeSpec({ "affliction", "demonology", "destruction" })
    if tree then return tree, false end
    return "affliction", true
end

WL.VARIANTS = {
    affliction = { { "aff_dots", "Corruption, Curse of Agony, Siphon Life, Shadow Bolt, Life Tap" },
                   { "aff_bolt", "Corruption, Shadow Bolt, Life Tap" } },
    destruction = { { "des_bolt", "Shadow Bolt, Life Tap, Shadowburn at the end" },
                    { "des_fire", "Immolate, Conflagrate, Shadow Bolt, Life Tap" },
                    { "des_corr", "Corruption, Shadow Bolt, Life Tap" } },
    -- Ruin with Demonic Sacrifice (Destruction + Demonology): the sacrifice's Shadow damage.
    -- (des_bolt, the same without the sacrifice, never beats des_sac: it can still be forced.)
    destructionSac = { { "des_sac", "Demonic Sacrifice (Shadow), Shadow Bolt, Life Tap, Shadowburn at the end" },
                       { "des_sac_corr", "Demonic Sacrifice (Shadow), Corruption, Shadow Bolt, Life Tap, Shadowburn at the end" },
                       { "des_fire", "Immolate, Conflagrate, Shadow Bolt, Life Tap" } },
    demonology = { { "demo_imp", "Shadow Bolt and Corruption with the Imp out, Life Tap" },
                   { "demo_sac", "Demonic Sacrifice (Shadow), Shadow Bolt, Corruption, Life Tap" } },
}
local WL_VARIANT = {
    aff_dots = { corr = true, coa = true, siphon = true },
    aff_bolt = { corr = true },
    des_bolt = { sburn = true },
    des_fire = { immo = true, conf = true, sburn = true },
    des_corr = { corr = true, sburn = true },
    des_sac = { sburn = true, sacrifice = true },
    des_sac_corr = { corr = true, sburn = true, sacrifice = true },
    demo_imp = { corr = true, imp = true },
    demo_sac = { corr = true, sacrifice = true },
}

function WL.Variants(setup)
    if setup.spec == "destruction" and ((setup.talents or {}).demonicSacrifice or 0) > 0 then
        return WL.VARIANTS.destructionSac
    end
    return WL.VARIANTS[setup.spec] or WL.VARIANTS.affliction
end

-- The pet the game shows: the Imp when it knows a Firebolt rank (its own
-- spellbook, language-free), any other demon is not modelled.
-- read = the engine's reader (Sim.Reader): a secret value refuses the run.
function WL.ReadGame(setup, read)
    setup.pet = nil
    local exists = read(1, UnitExists, "pet")
    if not exists then return true end
    local c = Sim.ClientData()
    local ranks = c and c.spells and c.spells.WARLOCK and c.spells.WARLOCK.firebolt or {}
    for i = #ranks, 1, -1 do
        if read(1, IsSpellKnown, ranks[i].id, true) then
            setup.pet = { kind = "imp", rank = i, source = "game" }
            return true
        end
    end
    setup.pet = { kind = "other", source = "game" }
    return true
end

local function ImpCast(f, tm)
    local imp = f.p.imp
    local r = f.r[R_PET]
    local oc, dmg = RESIST, 0
    if Rand(r) * 100 < imp.hit then
        dmg = (imp.lo + (imp.hi - imp.lo) * Rand(r) + imp.coef * imp.masterSp * SP(f, FIRE)) * imp.mul
            * f.smul[FIRE] * (1 - imp.resist)
        if Rand(r) * 100 < imp.crit then
            oc, dmg = CRIT, dmg * 1.5
        else
            oc = HIT
        end
    end
    Sim.Record(f, "imp", oc, dmg)
    Sim.At(tm, f.t + imp.cast)
end

local function IsbEnds(f)
    f.isbLeft = 0
    f.smul[SHADOW] = 1
end

local function WarlockPost(f, s, oc)
    local p = f.p
    if s.key ~= "shadowBolt" or oc == RESIST then return end
    if f.isbLeft > 0 then
        f.isbLeft = f.isbLeft - 1
        if f.isbLeft == 0 then IsbEnds(f) Sim.Cancel(f.isbTimer) end
    end
    if oc == CRIT and p.isb then
        f.isbLeft = ISB_CHARGES
        f.smul[SHADOW] = 1 + p.isb.pct / 100
        Sim.At(f.isbTimer, f.t + p.isb.time)
    end
end

local function WarlockTick(f, d)
    local p = f.p
    if d.key == "corruption" and p.nightfall > 0 and Rand(f.r[R_PROC]) * 100 < p.nightfall then
        f.trance = true
        Sim.Record(f, "shadowTrance", HIT, 0)
    end
end

-- Life Tap: health into mana (the dummy never hits back, so health is not modelled).
local function TapLand(f, s)
    f.mana = min(f.p.maxMana, f.mana + f.p.tap.mana)
    Sim.Record(f, "lifeTap", HIT, 0)
end

-- Conflagrate burns the Immolate away.
local function ConflagLand(f, s)
    Direct(f, s)
    C.StopDot(f, "immolate")
end

function WL.Prepare(setup, variant)
    local v = WL_VARIANT[variant] or WL_VARIANT.aff_bolt
    local tv = setup.tv
    local era = not ns.IS_FOREVER
    local p = C.Prepare(setup, { v = v, post = WarlockPost, tick = WarlockTick })
    local shadowMul = 1 + (tv.shadowMastery or 0) / 100
    local fireMul = 1 + (tv.emberstorm or 0) / 100
    -- Demonic Sacrifice: the buff that raises the school you cast (the clients swap which demon gives which).
    if v.sacrifice and C.Known(setup, "shadowBolt") and (setup.talents.demonicSacrifice or 0) > 0 then
        for _, key in ipairs({ "sacrificeA", "sacrificeB" }) do
            local e = Extra("WARLOCK", key)
            local x = e and Eff(e, 6, 79)
            if x and x[5] == 32 then shadowMul = shadowMul * (1 + x[3] / 100) p.sacrificed = true end
        end
    end
    local suppression = era and (tv.suppression or 0) or 0
    local destroCrit, destroMul = tv.devastation or 0, 1 + 0.5 * (1 + (tv.ruin or 0) / 100)
    local destroCost = 1 + (tv.cataclysm or 0) / 100
    local function School(s, destro, affliction)
        if not s then return nil end
        s.mul = s.mul * (s.school == SHADOW and shadowMul or s.school == FIRE and fireMul or 1)
        if destro then
            s.critBonus = s.critBonus + destroCrit
            s.critMul = destroMul
            if not s.entry.costGame then s.costMul = s.costMul * destroCost end
        end
        if affliction then s.hitBonus = s.hitBonus + suppression end
        return s
    end
    local sb = School(C.Spell(setup, "shadowBolt", { castTalent = tv.bane }), true)
    if sb then sb.land = Direct end
    p.shadowBolt = C.Finish(sb)
    if p.shadowBolt then
        -- Shadow Trance (Nightfall): the same bolt, instant.
        local instant = {}
        for k, x in pairs(p.shadowBolt) do instant[k] = x end
        instant.cast = 0
        p.instantBolt = instant
    end
    local corr = School(C.Spell(setup, "corruption", { castTalent = tv.impCorruption }), false, true)
    if corr then corr.land = DotOnly end
    p.corruption = C.Finish(corr)
    local coa = School(C.Spell(setup, "curseOfAgony"), false, true)
    if coa then
        coa.land = DotOnly
        if coa.dot then coa.dot.mul = coa.dot.mul * (1 + (tv.impCurseOfAgony or 0) / 100) end
    end
    p.curseOfAgony = C.Finish(coa)
    if C.Known(setup, "siphonLife", "siphonLife") then
        local sl = School(C.Spell(setup, "siphonLife"), false, true)
        if sl then sl.land = DotOnly end
        p.siphonLife = C.Finish(sl)
    end
    local immo = School(C.Spell(setup, "immolate", { castTalent = tv.bane, dotKey = "immolateDot" }), true)
    if immo then
        immo.land = Hybrid
        -- Improved Immolate raises the first hit only.
        local dotMul = immo.dot and immo.dot.mul or 1
        immo.mul = immo.mul * (1 + (tv.impImmolate or 0) / 100)
        if immo.dot then immo.dot.mul = dotMul / (1 + (tv.impImmolate or 0) / 100) end
    end
    p.immolate = C.Finish(immo)
    -- Forever trains Conflagrate; Era's is a talent.
    if C.Known(setup, "conflagrate", (not ns.IS_FOREVER) and "conflagrate" or nil) then
        local cf = School(C.Spell(setup, "conflagrate"), true)
        if cf then cf.land = ConflagLand end
        p.conflagrate = C.Finish(cf)
    end
    if C.Known(setup, "shadowburn", "shadowburn") then
        local sbn = School(C.Spell(setup, "shadowburn"), true)
        if sbn then sbn.land = Direct end
        p.shadowburn = C.Finish(sbn)
    end
    local tap = C.Spell(setup, "lifeTap")
    if tap then
        local x = Eff(tap.entry, 3)
        tap.land, tap.cost = TapLand, 0
        p.tap = { mana = (x and Points(tap.entry, x, setup.level) or 0) * (1 + (tv.impLifeTap or 0) / 100) }
        p.lifeTap = tap
    end
    p.nightfall = tv.nightfall or 0
    if (tv.impShadowBolt or 0) > 0 then
        p.isb = { pct = tv.impShadowBolt, time = AuraTime("WARLOCK", "shadowVulnerability", 12) }
    end
    -- The Imp: its best Firebolt rank (the game's, else by level), none of your stats (Classic pet scaling).
    local pet = setup.pet
    local wantImp = (v.imp and not (pet and pet.kind == "other")) or (pet and pet.kind == "imp" and not v.sacrifice)
    if wantImp then
        local c, all = Sim.ClientData()
        local ranks = c and c.spells.WARLOCK and c.spells.WARLOCK.firebolt or {}
        local e = pet and pet.rank and ranks[pet.rank]
        if not e then
            for i = #ranks, 1, -1 do if (ranks[i].level or 0) <= setup.level then e = ranks[i] break end end
        end
        local x = e and Eff(e, 2)
        local scale = all and all.pets and all.pets.WARLOCK and all.pets.WARLOCK.imp or {}
        if x then
            local avg = Points(e, x, setup.level)
            local spread = (x[4] - x[3]) / 2
            p.imp = { lo = avg - spread, hi = avg + spread, coef = x[6] or 0, masterSp = scale.masterSp or 0,
                cast = max(0.5, ((e.cast or 2000) + (tv.impFirebolt or 0)) / 1000),
                mul = 1 + (tv.impImp or 0) / 100, crit = scale.crit or 5,
                hit = Sim.SpellHitChance(setup.level, setup.target.level, 0),
                resist = Sim.AverageResist(setup.level, setup.target.level, setup.target.resist[FIRE]) }
        end
    end
    return p
end

function WL.Start(f)
    C.Start(f)
    local p = f.p
    for _, key in ipairs({ "corruption", "curseOfAgony", "siphonLife", "immolate" }) do C.Dot(f, p[key]) end
    f.isbLeft, f.trance = 0, false
    f.isbTimer = Sim.Timer(f, IsbEnds)
    if p.imp then Sim.At(Sim.Timer(f, ImpCast), 0.5 + Rand(f.r[R_PET]) * 0.5) end
    if p.sacrificed then Sim.Record(f, "demonicSacrifice", HIT, 0) end
end

local function KeepUp(f, s, slack)
    return s and C.DotLeft(f, s.key) <= (slack or 0) and C.Afford(f, s)
end

function WL.Act(f)
    if Busy(f) or not Sim.Free(f) then return end
    local p, t = f.p, f.t
    local v = p.v
    local bolt = p.shadowBolt
    -- Mana first: tap when the next bolt is out of reach.
    if p.lifeTap and bolt and f.mana < Cost(f, bolt) then C.Cast(f, p.lifeTap) return end
    if f.trance and p.instantBolt and C.Afford(f, p.instantBolt) then
        f.trance = false
        C.Cast(f, p.instantBolt)
        return
    end
    if v.sburn and p.shadowburn and t >= f.len * EXECUTE_PHASE and C.Ready(f, p.shadowburn) then
        C.Cast(f, p.shadowburn)
        return
    end
    if v.coa and KeepUp(f, p.curseOfAgony) then C.Cast(f, p.curseOfAgony) return end
    if v.corr and KeepUp(f, p.corruption, p.corruption and p.corruption.cast or 0) then C.Cast(f, p.corruption) return end
    if v.siphon and KeepUp(f, p.siphonLife) then C.Cast(f, p.siphonLife) return end
    if v.immo and KeepUp(f, p.immolate, p.immolate and p.immolate.cast or 0) then C.Cast(f, p.immolate) return end
    if v.conf and p.conflagrate and C.DotLeft(f, "immolate") > 0 and C.Ready(f, p.conflagrate) then
        C.Cast(f, p.conflagrate)
        return
    end
    if bolt and C.Ready(f, bolt) then C.Cast(f, bolt) return end
end

WL.Finish = C.FinishFight
Sim.RegisterModel(WL)
ns.SimWarlock = WL

---------------------------------------------------------------------------
-- Priest
---------------------------------------------------------------------------
local PR = {
    class = "PRIEST",
    -- 2: Intellect per spell crit 59.2 (was 66.45); 3: Forever's Shadowform crit bonus and
    -- Shadow mana cost, Improved Mind Blast on the game's base cooldown, mana per 5 weighed;
    -- 4: Shadow Weaving from another priest (buff switches) keeps the target at full stacks.
    version = 4,
    specs = { shadow = "Shadow", discipline = "Discipline", holy = "Holy" },
    damageOnly = { discipline = true, holy = true },
    weightStats = { "sp", "scrit", "shit", "int", "spi", "mp5" },
}

local SW_STACKS = 5

function PR.Spec(setup)
    if Talented(setup, "shadowform", "mindFlay", "shadowWeaving", "darkness") then return "shadow", false end
    if Talented(setup, "powerInfusion", "forceOfWill", "innerFocus") then return "discipline", false end
    if Talented(setup, "searingLight", "holySpecialization", "divineFury") then return "holy", false end
    local tree = C.TreeSpec({ "discipline", "holy", "shadow" })
    if tree then return tree, false end
    return "shadow", true
end

PR.VARIANTS = {
    shadow = { { "sh_full", "Shadowform, Shadow Word: Pain, Mind Blast, Mind Flay" },
               { "sh_nopain", "Shadowform, Mind Blast, Mind Flay (no Shadow Word: Pain)" } },
    discipline = { { "smite_fire", "Holy Fire, Shadow Word: Pain, Mind Blast, Smite; Power Infusion, Inner Focus (damage only)" },
                   { "smite_only", "Mind Blast, Smite; Power Infusion, Inner Focus (damage only)" } },
    holy = { { "smite_fire", "Holy Fire, Shadow Word: Pain, Mind Blast, Smite (damage only)" },
             { "smite_only", "Mind Blast, Smite (damage only)" } },
}
local PR_VARIANT = {
    sh_full = { swp = true, form = true },
    sh_nopain = { form = true },
    smite_fire = { swp = true, holyFire = true },
    smite_only = {},
}

function PR.Variants(setup) return PR.VARIANTS[setup.spec] or PR.VARIANTS.shadow end

local function WeavingEnds(f)
    f.swStacks = f.swExt or 0
    f.smul[SHADOW] = 1 + f.swStacks * (f.p.sw and f.p.sw.pct or 0) / 100
end

local function PowerInfusionEnds(f) f.spellMul = f.spellMul / f.p.pi.mul end

local function PriestPre(f, s)
    if f.focus and s.cost > 0 then
        f.focus = false
        f.scritBonus = f.scritBonus + f.p.focus.crit
        f.focusCrit = true
    end
end

local function PriestPost(f, s, oc)
    local p = f.p
    if f.focusCrit then
        f.focusCrit = false
        f.scritBonus = f.scritBonus - p.focus.crit
    end
    if oc == RESIST or s.school ~= SHADOW or not p.sw then return end
    if Rand(f.r[R_PROC]) * 100 < p.sw.chance then
        if f.swStacks < SW_STACKS then f.swStacks = f.swStacks + 1 end
        f.smul[SHADOW] = 1 + f.swStacks * p.sw.pct / 100
        Sim.At(f.swTimer, f.t + p.sw.time)
    end
end

function PR.Prepare(setup, variant)
    local v = PR_VARIANT[variant] or PR_VARIANT.smite_only
    local tv = setup.tv
    local p = C.Prepare(setup, { v = v, pre = PriestPre, post = PriestPost })
    local willMul, willCrit = 1 + (tv.forceOfWill or 0) / 100, tv.forceOfWill or 0
    local shadowMul = 1 + (tv.darkness or 0) / 100
    local formCrit, formCost = nil, nil
    if v.form and C.Known(setup, "shadowform", "shadowform") then
        local e = setup.spells.shadowform
        local x = Eff(e, 6, 79)
        shadowMul = shadowMul * (1 + (x and x[3] or 15) / 100)
        p.form = true
        -- Forever's Shadowform also raises the crit damage bonus of Shadow spells (aura 108,
        -- spell modifier 15: +value %) and lowers their mana cost (aura 72 on the Shadow
        -- school, mask 32): the client's text and table of 15473. Era's has neither.
        for _, y in ipairs(e.eff or {}) do
            if y[1] == 6 and y[2] == 108 and y[5] == 15 then formCrit = y[3] end
            if y[1] == 6 and y[2] == 72 and y[5] == 32 then formCost = y[3] end
        end
    end
    -- A cost the game reported in Shadowform already has the cut (the form was up when read).
    local inForm = false
    for _, id in ipairs(setup.buffs and setup.buffs.subtracted or {}) do
        if setup.spells.shadowform and id == setup.spells.shadowform.id then inForm = true end
    end
    local function School(s)
        if not s then return nil end
        s.mul = s.mul * willMul
        s.critBonus = s.critBonus + willCrit
        if s.school == SHADOW then
            s.mul = s.mul * shadowMul
            s.hitBonus = s.hitBonus + (tv.shadowFocus or 0)
            if formCrit then s.critMul = 1 + 0.5 * (1 + formCrit / 100) end
            if formCost and not (s.entry.costGame and inForm) then s.costMul = s.costMul * (1 + formCost / 100) end
        elseif s.school == HOLY then
            s.mul = s.mul * (1 + (tv.searingLight or 0) / 100)
            s.critBonus = s.critBonus + (tv.holySpecialization or 0)
        end
        return s
    end
    if not p.form then
        -- Shadowform keeps you from casting Holy spells.
        local smite = School(C.Spell(setup, "smite", { castTalent = tv.divineFury }))
        if smite then smite.land = Direct end
        p.smite = C.Finish(smite)
        local hf = School(C.Spell(setup, "holyFire", { castTalent = tv.divineFury, dotKey = "holyFireDot" }))
        if hf then hf.land = hf.dot and Hybrid or Direct end
        p.holyFire = C.Finish(hf)
    end
    local mb = School(C.Spell(setup, "mindBlast", { cdTalent = tv.impMindBlast }))
    if mb then mb.land = Direct end
    p.mindBlast = C.Finish(mb)
    local swp = School(C.Spell(setup, "shadowWordPain", { extraDur = tv.impShadowWordPain }))
    if swp then swp.land = DotOnly end
    p.shadowWordPain = C.Finish(swp)
    if C.Known(setup, "mindFlay", "mindFlay") then
        local mf = School(C.Spell(setup, "mindFlay"))
        p.mindFlay = mf and C.Finish(C.MakeChannel(mf, setup.level)) or nil
    end
    if C.Known(setup, "powerInfusion", "powerInfusion") then
        local e = setup.spells.powerInfusion
        local x = Eff(e, 6, 79)
        p.pi = { cd = max(1000, e.cd or 180000) / 1000, mul = 1 + (x and x[3] or 20) / 100,
            time = (e.dur or 15000) > 0 and e.dur / 1000 or 15 }
    end
    if C.Known(setup, "innerFocus", "innerFocus") then
        local e = setup.spells.innerFocus
        local x = Eff(e, 6, 107)
        p.focus = { cd = max(1000, e.cd or 180000) / 1000, crit = x and x[3] or 25 }
    end
    if (tv.shadowWeaving or 0) > 0 then
        local pct = AuraValue("PRIEST", "shadowWeavingAura", 87, nil) or AuraValue("PRIEST", "shadowWeavingAura", 270, 3)
        p.sw = { chance = tv.shadowWeaving, pct = pct, time = AuraTime("PRIEST", "shadowWeavingAura", 15) }
    end
    return p
end

function PR.Start(f)
    C.Start(f)
    local p = f.p
    for _, key in ipairs({ "shadowWordPain", "holyFire" }) do C.Dot(f, p[key]) end
    f.swStacks, f.focus, f.focusCrit = 0, false, false
    -- Shadow Weaving from another priest (buff switches, SimBuffs: setup.extStacks):
    -- the target keeps the full stacks; yours add none.
    f.swExt = (p.sw and f.setup.extStacks and f.setup.extStacks.shadowWeaving) or 0
    if f.swExt > 0 then
        f.swStacks = f.swExt
        f.smul[SHADOW] = 1 + f.swExt * p.sw.pct / 100
    end
    f.swTimer = Sim.Timer(f, WeavingEnds)
    f.piTimer = Sim.Timer(f, PowerInfusionEnds)
    if p.form then Sim.Record(f, "shadowform", HIT, 0) end
end

function PR.Act(f)
    if Busy(f) then return end
    local p, t = f.p, f.t
    local v = p.v
    if p.pi and Sim.Ready(f, "powerInfusion") then
        f.spellMul = f.spellMul * p.pi.mul
        Sim.At(f.piTimer, t + p.pi.time)
        C.Use(f, "powerInfusion", p.pi.cd)
    end
    if not Sim.Free(f) then return end
    if v.swp and KeepUp(f, p.shadowWordPain) then C.Cast(f, p.shadowWordPain) return end
    if p.mindBlast and Sim.Ready(f, "mindBlast") then
        -- Inner Focus goes on Mind Blast: free, and the crit bonus on a big hit.
        if p.focus and Sim.Ready(f, "innerFocus") and not f.focus then
            f.focus, f.freeCast = true, true
            C.Use(f, "innerFocus", p.focus.cd)
        end
        if C.Afford(f, p.mindBlast) then C.Cast(f, p.mindBlast) return end
    end
    if v.holyFire and KeepUp(f, p.holyFire, p.holyFire and p.holyFire.cast or 0) then C.Cast(f, p.holyFire) return end
    local filler = p.mindFlay or p.smite
    if p.form then filler = p.mindFlay end
    if filler and C.Ready(f, filler) then C.Cast(f, filler) return end
end

PR.Finish = C.FinishFight
Sim.RegisterModel(PR)
ns.SimPriest = PR

---------------------------------------------------------------------------
-- /talod probe: what this client answers for casters [VERIFY on Forever]
---------------------------------------------------------------------------
-- model.ProbeLine(call, setup) -> lines the engine prints for your class.
local PROBE_SPELL = { MAGE = "frostbolt", WARLOCK = "shadowBolt", PRIEST = "mindBlast" }
local function ProbeLine(call, setup)
    local lines = { "casters: GetSpellBonusDamage(6)=" .. call(GetSpellBonusDamage, 6) .. "  GetSpellCritChance(6)="
        .. call(GetSpellCritChance, 6) .. "  GetManaRegen=" .. call(GetManaRegen) .. "  UnitExists(pet)=" .. call(UnitExists, "pet")
        .. "  IsSpellKnown(11763, pet)=" .. call(IsSpellKnown, 11763, true) }
    -- A spell's text as the game writes it, to check the generated base damage against.
    local desc = (C_Spell and C_Spell.GetSpellDescription) or GetSpellDescription
    local key = setup and PROBE_SPELL[setup.class]
    local e = key and setup.spells[key]
    local x = e and Eff(e, 2)
    if e and x then
        lines[2] = string.format("%s rank %d: generated %.0f-%.0f (+%.3f x spell power), game text: %s",
            key, e.id, x[3], x[4], x[6] or 0, tostring(S.Call(desc, e.id)))
    end
    return lines
end
for _, m in ipairs({ ns.SimMage, ns.SimWarlock, ns.SimPriest }) do m.ProbeLine = ProbeLine end
