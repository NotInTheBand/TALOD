-- The Paladin and Shaman models (SimClassesHybrids.lua): every variant runs on
-- both clients and every ability fires, closed forms for Seal of Command's and
-- Windfury's proc rates and damage and for Lightning Bolt, talents move DPS the
-- right way, mana runs out without regen, determinism, events per fight.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return math.abs(a - b) <= tol end

-- Talent values the way Sim.ReadTalents would give them.
local function talentValues(Sim, class, talents)
    local c = Sim.ClientData()
    local tv = {}
    for key, rank in pairs(talents) do
        local t = c.talents[class][key]
        tv[key] = t and Sim.TalentValue(class, key, t, rank) or 0
    end
    return tv
end

local function classStats(Sim, class)
    local _, all = Sim.ClientData()
    return all.classStats[class]
end

-- A level-60 paladin from plain fields.
local function paladinSetup(Sim, spec, extra)
    local talents
    if spec == "ret" then
        talents = { sealOfCommand = 1, twoHandSpec = 3, vengeance = 5, sanctityAura = 1, impJudgement = 2, impSeals = 3,
            consecration = 1, divineStrength = 5 }
    elseif spec == "holy" then
        talents = { holyShock = 1, consecration = 1, divineStrength = 5, impSeals = 5 }
    else
        talents = { holyShield = 1, consecration = 1, oneHandSpec = 3 }
    end
    local s = {
        class = "PALADIN", level = 60, spec = spec, model = Sim.ModelFor("PALADIN"), talents = talents,
        tv = talentValues(Sim, "PALADIN", talents), spells = Sim.ReadSpells("PALADIN", 60),
        classStats = classStats(Sim, "PALADIN"), agiPerCrit = 20,
        stats = { ap = 1100, crit = 15, hit = 4, str = 350, agi = 100, int = 200, sp = 150, scrit = 8, shit = 2,
            spell = { [2] = 150 }, mana = 6000, regen = 12, regenCast = 4 },
        target = { level = 63 }, length = 180, items = { [16] = 1 },
    }
    if spec == "ret" then
        s.mh = { min = 230, max = 345, speed = 3.6, kind = "2h", type = "sword" }
    else
        s.mh = { min = 85, max = 160, speed = 2.6, kind = "1h", type = "mace" }
    end
    for k, v in pairs(extra or {}) do s[k] = v end
    return Sim.BuildSetup(s)
end

-- A level-60 shaman: "enh" (two-hand), "enhDW" (two weapons), "ele", "resto".
local function shamanSetup(Sim, spec, extra)
    local talents
    if spec == "enh" or spec == "enhDW" then
        talents = { stormstrike = 1, flurry = 5, elementalWeaponsWF = 3, elementalWeaponsFT = 3, weaponMastery = 5 }
    elseif spec == "ele" then
        talents = { elementalFocus = 1, elementalFury = 1, concussion = 5, callOfThunder = 5, lightningMastery = 5,
            elementalMastery = 1 }
    else
        talents = {}
    end
    local s = {
        class = "SHAMAN", level = 60, spec = spec == "enhDW" and "enh" or spec, model = Sim.ModelFor("SHAMAN"),
        talents = talents, tv = talentValues(Sim, "SHAMAN", talents), spells = Sim.ReadSpells("SHAMAN", 60),
        classStats = classStats(Sim, "SHAMAN"), agiPerCrit = 20,
        stats = { ap = 1000, crit = 14, hit = 4, str = 300, agi = 120, int = 250, sp = 350, scrit = 9, shit = 3,
            spell = { [2] = 350, [3] = 350, [4] = 350, [5] = 350 }, mana = 6000, regen = 14, regenCast = 4 },
        target = { level = 63 }, length = 180, items = { [16] = 1 },
    }
    if spec == "enhDW" then
        s.mh = { min = 110, max = 205, speed = 2.6, kind = "1h", type = "axe" }
        s.oh = { min = 80, max = 150, speed = 2.4, kind = "1h", type = "mace" }
        s.items[17] = 2
    elseif spec == "enh" then
        s.mh = { min = 230, max = 345, speed = 3.7, kind = "2h", type = "mace" }
    else
        s.mh = { min = 60, max = 120, speed = 2.0, kind = "1h", type = "mace" }
    end
    for k, v in pairs(extra or {}) do s[k] = v end
    return Sim.BuildSetup(s)
end
T.simSetups = T.simSetups or {}; T.simSetups.paladin, T.simSetups.shaman = paladinSetup, shamanSetup

-- What every variant must show (plan §13 #25).
local WANT = {
    soc = { "white", "sealOfCommand", "judgement", "hammerOfWrath" },
    sor = { "white", "sealOfRighteousness", "judgement", "hammerOfWrath" },
    soc_cons = { "white", "sealOfCommand", "judgement", "consecration" },
    holy = { "white", "sealOfRighteousness", "judgement", "holyShock", "consecration" },
    prot = { "white", "sealOfRighteousness", "judgement", "consecration" },
    wf = { "white", "windfury", "stormstrike", "earthShock" },
    ft = { "white", "flametongue", "stormstrike", "earthShock" },
    wf_fs = { "white", "windfury", "stormstrike", "flameShock", "flameShockDot", "earthShock" },
    wf_wf = { "white", "whiteOH", "windfury", "stormstrike", "earthShock" },
    wf_ft = { "white", "whiteOH", "windfury", "flametongue", "stormstrike" },
    ft_ft = { "white", "whiteOH", "flametongue", "stormstrike" },
    lb_cl = { "lightningBolt", "chainLightning", "elementalMastery" },
    lb = { "lightningBolt" },
    lb_cl_fs = { "lightningBolt", "chainLightning", "flameShock", "flameShockDot" },
    lb_es = { "lightningBolt", "earthShock" },
}

local function smoke(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        check(Sim.ModelFor("PALADIN") and Sim.ModelFor("SHAMAN"), "paladin and shaman models")
        check(Sim.ModelFor("PALADIN").damageOnly.holy and Sim.ModelFor("SHAMAN").damageOnly.resto, "healers: damage only")
        local cases = {
            { paladinSetup, "ret" }, { paladinSetup, "holy" }, { paladinSetup, "prot" },
            { shamanSetup, "enh" }, { shamanSetup, "enhDW" }, { shamanSetup, "ele" }, { shamanSetup, "resto" },
        }
        for _, case in ipairs(cases) do
            local setup = case[1](Sim, case[2])
            for _, v in ipairs(setup.model.Variants(setup)) do
                local res = Sim.Execute(setup, { fights = 25, minFights = 25, seed = 3, variant = v[1] })
                check(res and res.dps > 0, string.format("%d %s %s: DPS above 0", iface, case[2], v[1]))
                for _, key in ipairs(WANT[v[1]] or { "?" }) do
                    local o = res.outcomes[key]
                    check(o and o.n > 0, string.format("%d %s %s: %s fired", iface, case[2], v[1], key))
                end
                -- Exorcism hits Undead and Demons only (the trained ranks); the dummy is neither.
                check(not (res.outcomes.exorcism and res.outcomes.exorcism.n > 0), string.format("%d %s %s: no Exorcism", iface, case[2], v[1]))
            end
            local res = Sim.Execute(setup, { fights = 20, minFights = 20, seed = 3 })
            check(res.variant ~= nil and res.dps > 0, case[2] .. ": a variant was picked")
            check(res.damageOnly == (case[2] == "holy" or case[2] == "prot" or case[2] == "resto" or nil),
                case[2] .. ": damage-only flag")
        end
        -- Era's Judgement uses the seal up: the paladin seals again; Forever's keeps it.
        local setup = paladinSetup(Sim, "ret")
        local res = Sim.Execute(setup, { fights = 10, minFights = 10, seed = 4, variant = "soc" })
        local resealed = res.outcomes.sealOfCommandCast and res.outcomes.sealOfCommandCast.n or 0
        if iface == 11509 then
            check(resealed > 0, "Era: sealed again after each Judgement")
        else
            check(resealed == 0, "Forever: Judgement keeps the seal")
        end
    end
end
scenarios.sim_hybrids_smoke_era = function() smoke(11509)() end
scenarios.sim_hybrids_smoke_forever = function() smoke(16001)() end

-- Seal of Command: a chance of 7 x speed / 60 per landed swing (the client's
-- 1 s cooldown never bites at 3.6 s), 70 % of the swing's weapon damage plus
-- its spell power share as Holy damage.
scenarios.sim_hybrids_seal_of_command = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local Sim = ns.Sim
        local setup = paladinSetup(Sim, "ret", { talents = { sealOfCommand = 1 } })
        setup.tv = {}
        setup.spells.judgement, setup.spells.hammerOfWrath = nil, nil
        setup.stats.crit = 0
        setup.target = { level = 60, armor = 0, resist = {} }
        local plan = Sim.Prepare(setup, "soc")
        local landed, procs, procHits, procDmg = 0, 0, 0, 0
        for i = 1, 300 do
            local _, f = Sim.Fight(setup, plan, 21, i)
            local w = f.hits.white
            landed = landed + w[Sim.HIT] + w[Sim.CRIT] + w[Sim.GLANCE] + w[Sim.BLOCK]
            local s = f.hits.sealOfCommand
            if s then
                procs = procs + s[Sim.HIT] + s[Sim.CRIT] + s[Sim.RESIST]
                procHits = procHits + s[Sim.HIT]
                procDmg = procDmg + f.dmg.sealOfCommand
            end
        end
        local want = 7 * 3.6 / 60
        local rate = procs / landed
        local se = math.sqrt(want * (1 - want) / landed)
        check(math.abs(rate - want) <= 4 * se, string.format("%d: SoC procs per landed swing %.4f vs %.4f (se %.4f)", iface, rate, want, se))
        -- Per landed proc (no crits): 0.7 x (average weapon damage + AP / 14 x speed) + coefficient x spell power.
        local coef = setup.spells.sealOfCommand.refs[1].eff[1][6]
        local per = 0.7 * ((230 + 345) / 2 + 1100 / 14 * 3.6) + coef * 150
        check(approx(procDmg / procHits, per, per * 0.02), string.format("%d: SoC damage %.1f vs %.1f", iface, procDmg / procHits, per))
    end
end

-- Windfury: 20 % of landed main-hand swings grant two extra attacks with the
-- imbue's attack power; its own attacks never proc it again.
scenarios.sim_hybrids_windfury = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local Sim = ns.Sim
        local setup = shamanSetup(Sim, "enh", { talents = {} })
        setup.tv = {}
        setup.spells.stormstrike, setup.spells.earthShock = nil, nil
        setup.target = { level = 60, armor = 0, resist = {} }
        local plan = Sim.Prepare(setup, "wf")
        local wfProc
        for _, p in ipairs(plan.procs) do if p.key == "windfury" then wfProc = p end end
        check(wfProc and wfProc.attacks == 2 and wfProc.chance == 20, "two extra attacks, 20 %")
        local bonus = setup.spells.windfuryWeapon.refs[1].eff[1][3]
        check(approx(wfProc.ap, bonus, 1e-9), "attack power from the client table: " .. wfProc.ap)
        local landed, extra, wDmg, wN, xDmg, xN = 0, 0, 0, 0, 0, 0
        for i = 1, 400 do
            local _, f = Sim.Fight(setup, plan, 31, i)
            local w, x = f.hits.white, f.hits.windfury
            landed = landed + w[Sim.HIT] + w[Sim.CRIT] + w[Sim.GLANCE]
            wDmg, wN = wDmg + f.dmg.white, wN + w[Sim.HIT] + w[Sim.CRIT] + w[Sim.GLANCE] + w[Sim.MISS] + w[Sim.DODGE]
            if x then
                local n = 0
                for j = 1, 8 do n = n + x[j] end
                extra = extra + n
                xDmg, xN = xDmg + f.dmg.windfury, xN + n
            end
        end
        check(extra % 2 == 0, "attacks come in pairs")
        local rate, want = extra / 2 / landed, 0.2
        local se = math.sqrt(want * (1 - want) / landed)
        check(math.abs(rate - want) <= 4 * se, string.format("%d: Windfury per landed swing %.4f vs 0.2 (se %.4f)", iface, rate, se))
        -- Same attack table, more attack power: damage per attack scales with (avg + AP / 14 x speed).
        local avg = (230 + 345) / 2
        local ratio = (avg + (1000 + bonus) / 14 * 3.7) / (avg + 1000 / 14 * 3.7)
        local got = (xDmg / xN) / (wDmg / wN)
        check(approx(got, ratio, 0.03 * ratio), string.format("%d: Windfury attack damage ratio %.3f vs %.3f", iface, got, ratio))
    end
end

-- Lightning Bolt per cast = (base + coefficient x spell power) x Concussion;
-- Elemental Fury makes a crit double damage; DPS matches hit and crits.
scenarios.sim_hybrids_lightning_bolt = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local Sim = ns.Sim
        local setup = shamanSetup(Sim, "ele", { talents = { concussion = 5 } })
        setup.tv = talentValues(Sim, "SHAMAN", setup.talents)
        setup.stats.scrit, setup.stats.mana = 0, nil
        setup.target = { level = 60, armor = 0, resist = {} }
        local lb = setup.spells.lightningBolt
        local lo, hi, coef = lb.eff[1][3], lb.eff[1][4], lb.eff[1][6]
        -- The rank's points per level up to its maximum level count (client SpellLevels / RealPointsPerLevel).
        local base = (lo + hi) / 2 + (lb.eff[1][8] or 0) * math.max(0, math.min(60, lb.maxLevel or 0) - (lb.level or 0))
        local per = (base + coef * 350) * (1 + setup.tv.concussion / 100)
        local plan = Sim.Prepare(setup, "lb")
        local _, f = Sim.Fight(setup, plan, 5, 1)
        local h = f.hits.lightningBolt
        check(h and h[Sim.HIT] > 20, "bolts landed")
        check(approx(f.dmg.lightningBolt / h[Sim.HIT], per, 1e-6), string.format("%d: per bolt %.2f vs %.2f", iface, f.dmg.lightningBolt / h[Sim.HIT], per))
        -- Casts back to back: one bolt per cast time (no mana limit here).
        local cast = math.max(1.5, plan.model.lb.cast)
        check(math.abs(h[Sim.HIT] + h[Sim.RESIST] - math.floor(f.len / cast)) <= 1, "one bolt per cast time")
        -- Crits: Elemental Fury at full rank doubles a crit (Era 1 rank, Forever 5).
        setup.stats.scrit = 30
        setup.talents.elementalFury = iface == 11509 and 1 or 5
        setup.tv = talentValues(Sim, "SHAMAN", setup.talents)
        check(approx(Sim.Prepare(setup, "lb").model.critMul, 2, 1e-9), "Elemental Fury: crits do double")
        local res = Sim.Execute(setup, { fights = 200, minFights = 200, seed = 13, variant = "lb" })
        local crits = 30 + (iface == 11509 and setup.tv.callOfThunder or 0)
        local hitChance = Sim.SpellHitChance(60, 60, 3) / 100
        local want = per * hitChance * (1 + crits / 100) / cast
        check(math.abs(res.dps - want) <= math.max(3 * res.err, want * 0.02), string.format("%d: bolt dps %.1f vs %.1f (err %.2f)", iface, res.dps, want, res.err))
    end
end

-- Talents move DPS the right way (paired seeds); Divine Strength makes an item's Strength worth more.
scenarios.sim_hybrids_talents = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    local a = paladinSetup(Sim, "ret")
    local b = paladinSetup(Sim, "ret")
    b.tv.twoHandSpec = 0
    local ra = Sim.Execute(a, { fights = 40, minFights = 40, seed = 9, variant = "soc" })
    local rb = Sim.Execute(b, { fights = 40, minFights = 40, seed = 9, variant = "soc" })
    check(ra.dps > rb.dps, string.format("two-hand specialization: %.1f > %.1f", ra.dps, rb.dps))
    local e1 = shamanSetup(Sim, "ele")
    local e2 = shamanSetup(Sim, "ele")
    e2.tv.elementalFury = 0
    local r1 = Sim.Execute(e1, { fights = 40, minFights = 40, seed = 9, variant = "lb" })
    local r2 = Sim.Execute(e2, { fights = 40, minFights = 40, seed = 9, variant = "lb" })
    check(r1.dps > r2.dps, string.format("Elemental Fury: %.1f > %.1f", r1.dps, r2.dps))
    local s = paladinSetup(Sim, "ret")
    local ap0 = s.stats.ap
    Sim.AddStat(s, "str", 10)
    check(approx(s.stats.ap - ap0, 10 * 1.1 * 2, 1e-9), "Divine Strength 5/5: 10 Strength = 22 attack power")
    local before = s.stats.mana
    Sim.AddStat(s, "int", 10)
    check(approx(s.stats.mana - before, 150, 1e-9), "10 Intellect = 150 mana")
    -- Weights: an enhancement shaman's are melee stats, an elemental's spell stats.
    local w = Sim.Execute(e1, { fights = 30, minFights = 30, seed = 2, variant = "lb", weights = true })
    check(w.weights.sp and w.weights.sp.w > 0 and not w.weights.ap, "elemental weights: spell power counts")
end

-- Mana: with no regen, an elemental shaman runs dry in a long fight; with regen it casts more.
scenarios.sim_hybrids_mana = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local dry = shamanSetup(Sim, "ele", { length = 300 })
    dry.stats.regen, dry.stats.regenCast, dry.stats.mana = 0, 0, 3000
    local wet = shamanSetup(Sim, "ele", { length = 300 })
    wet.stats.mana = 3000
    local a = Sim.Execute(dry, { fights = 20, minFights = 20, seed = 6, variant = "lb" })
    local b = Sim.Execute(wet, { fights = 20, minFights = 20, seed = 6, variant = "lb" })
    check(a.left < 300, "no regen: the bar ends nearly empty (" .. a.left .. ")")
    check(a.dps < b.dps, string.format("regen casts more: %.1f < %.1f", a.dps, b.dps))
    -- A paladin with no regen still swings.
    local p = paladinSetup(Sim, "ret", { length = 300 })
    p.stats.regen, p.stats.regenCast, p.stats.mana = 0, 0, 500
    local r = Sim.Execute(p, { fights = 10, minFights = 10, seed = 6, variant = "soc" })
    check(r.dps > 0 and r.left >= 0, "paladin out of mana still swings")
end

-- Same seed, same numbers; events per fight stay small (the cost per fight).
scenarios.sim_hybrids_deterministic = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    for _, mk in ipairs({ { paladinSetup, "ret", "soc" }, { shamanSetup, "enhDW", "wf_ft" }, { shamanSetup, "ele", "lb_cl" } }) do
        local setup = mk[1](Sim, mk[2])
        local a = Sim.Execute(setup, { fights = 30, minFights = 30, seed = 42, variant = mk[3] })
        local b = Sim.Execute(setup, { fights = 30, minFights = 30, seed = 42, variant = mk[3] })
        check(a.dps == b.dps and a.err == b.err, mk[2] .. ": same seed, same result")
        local plan = Sim.Prepare(setup, mk[3])
        local _, f = Sim.Fight(setup, plan, 1, 1)
        check(f.n < 1200, string.format("%s: %d events in a %d s fight", mk[2], f.n, setup.length))
    end
end

-- Rockbiter Weapon on your sheet is taken out (the variant picks its own imbue).
scenarios.sim_hybrids_rockbiter = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    local rb = c.spells.SHAMAN.rockbiterWeapon
    local top = rb[#rb]
    local enchant
    for _, e in ipairs(top.eff) do if e[1] == 54 or e[1] == 360 then enchant = e[5] end end
    local setup = shamanSetup(Sim, "enh", { tempEnchants = { mh = enchant } })
    local plan = Sim.Prepare(setup, "wf")
    -- The aura's value with its points per level (the ref's SpellLevels).
    local ref, row = top.refs[1], top.refs[1].eff[1]
    local want = row[3] + (row[8] or 0) * math.max(0, math.min(60, ref.maxLevel or 0) - (ref.level or 0))
    check(approx(plan.model.apAdjust, -want, 1e-9), "Rockbiter's attack power subtracted: " .. plan.model.apAdjust)
    local none = Sim.Prepare(shamanSetup(Sim, "enh"), "wf")
    check(none.model.apAdjust == 0, "nothing to subtract without it")
end

-- Engine hooks the hybrids added: a model's own procs with an internal
-- cooldown, and imbues / poisons on your weapons read from the game.
scenarios.sim_hybrids_engine_hooks = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    local function Count(f) f.procs_ = (f.procs_ or 0) + 1 return true end
    Sim.RegisterModel({
        class = "TESTPROC", version = 1, specs = { p = "Proc" },
        Spec = function() return "p" end,
        Variants = function() return { { "p", "proc" } } end,
        Prepare = function() return { procs = { { key = "t", hand = "mh", chance = 100, icd = 5, fire = Count } } } end,
        Start = function(f)
            f.procs_ = 0
            local function Swing(ff, tm) Sim.WhiteSwing(ff, "mh") Sim.At(tm, ff.t + 1) end
            Sim.At(Sim.Timer(f, Swing), 0)
        end,
        Act = function() end,
    })
    local setup = Sim.BuildSetup({ class = "TESTPROC", level = 60, spec = "p", model = Sim.ModelFor("TESTPROC"),
        stats = { ap = 500, crit = 5, hit = 9 }, mh = { min = 50, max = 60, speed = 1, kind = "1h", type = "sword" },
        target = { level = 60, armor = 0 }, length = 60 })
    local plan = Sim.Prepare(setup, "p")
    local _, f = Sim.Fight(setup, plan, 1, 1)
    check(f.procs_ >= math.floor(f.len / 5) * 0.8 and f.procs_ <= math.floor(f.len / 5) + 1,
        string.format("a 5 s cooldown: %d procs in %.0f s of 1 s swings", f.procs_, f.len))
    local _, g = Sim.Fight(setup, plan, 1, 2)
    check(g.procs_ >= math.floor(g.len / 5) * 0.8, "the cooldown starts over each fight")
    -- Imbues on your weapons: GetWeaponEnchantInfo's enchant IDs land in the setup.
    MOCK.class = "SHAMAN"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[19019] = { classID = 2, subclassID = 5, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(19019, "Big Mace")
    GetWeaponEnchantInfo = function() return true, 600000, 0, 1664, false, 0, 0, nil end
    local s, why = Sim.CurrentSetup()
    check(s and s.tempEnchants.mh == 1664 and s.tempEnchants.oh == nil, "imbue read: " .. tostring(why))
    check(s.spec == "enh" and s.ambiguous, "a shaman with a two-hand weapon and no talents read: enhancement, marked")
    GetWeaponEnchantInfo = nil
end
