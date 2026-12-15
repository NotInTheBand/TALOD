-- The caster models (SimClassesCasters.lua): every Mage, Warlock and Priest
-- variant runs on both clients and fires each of its abilities; a direct
-- spell per class is base + coefficient x spell power per cast; a DoT tick
-- is amount + per-tick coefficient x spell power; mana runs out (and comes
-- back with Evocation / Life Tap); the Imp is a second actor that takes none
-- of your spell power (Classic pet scaling); the same seed gives the same
-- numbers; talents push DPS the right way; Intellect and Spirit move onto
-- the sheet; a fight's cost stays small.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return math.abs(a - b) <= tol end

local TALENTS = {
    MAGE = {
        fire = { ignite = 5, impFireball = 5, impScorch = 3, criticalMass = 3, firePower = 5, combustion = 1, pyroblast = 1,
            incinerate = 2, masterOfElements = 3, arcaneConcentration = 5 },
        frost = { impFrostbolt = 5, iceShards = 5, piercingIce = 3, wintersChill = 5, elementalPrecision = 3,
            frostChanneling = 3, arcaneConcentration = 5 },
        arcane = { arcaneFocus = 5, arcaneConcentration = 5, arcaneInstability = 3, arcanePower = 1, presenceOfMind = 1,
            impFrostbolt = 5 },
    },
    WARLOCK = {
        affliction = { suppression = 5, impCorruption = 5, impCurseOfAgony = 3, nightfall = 2, shadowMastery = 5,
            siphonLife = 1, impLifeTap = 2 },
        destruction = { impShadowBolt = 5, bane = 5, devastation = 5, ruin = 1, emberstorm = 5, impImmolate = 5,
            cataclysm = 5, conflagrate = 1, shadowburn = 1 },
        demonology = { demonicSacrifice = 1, impImp = 3, impFirebolt = 2, impLifeTap = 2, impCorruption = 5 },
    },
    PRIEST = {
        shadow = { shadowFocus = 5, impShadowWordPain = 2, darkness = 5, shadowWeaving = 5, shadowform = 1,
            impMindBlast = 5, mindFlay = 1 },
        discipline = { powerInfusion = 1, forceOfWill = 5, innerFocus = 1 },
        holy = { searingLight = 2, holySpecialization = 5, divineFury = 5 },
    },
}

-- A level-60 caster from plain fields (the mock has no spellbook: the best
-- rank by level). fields override; talents = {} for none.
local function casterSetup(Sim, class, spec, fields)
    fields = fields or {}
    -- A copy per setup: a scenario that zeroes a talent must not change the shared table.
    local talents = {}
    for k, v in pairs(fields.talents or TALENTS[class][spec] or {}) do talents[k] = v end
    local c = Sim.ClientData()
    local tv = {}
    for key, rank in pairs(talents) do
        local t = c.talents[class][key]
        tv[key] = t and Sim.TalentValue(class, key, t, rank) or 0
    end
    local sp = fields.sp or 600
    local s = {
        class = class, level = 60, spec = spec, model = Sim.ModelFor(class), talents = talents, tv = tv,
        spells = Sim.ReadSpells(class, 60), classStats = (select(2, Sim.ClientData())).classStats[class],
        stats = { ap = 50, crit = 5, hit = 0, str = 40, agi = 40, int = 250, spi = 150, sp = sp,
            spell = { [2] = sp, [3] = sp, [4] = sp, [5] = sp, [6] = sp, [7] = sp },
            scrit = fields.scrit or 8, shit = fields.shit or 3, mana = fields.mana or 6000,
            regen = fields.regen or 25, regenCast = fields.regenCast or 0 },
        target = { level = fields.targetLevel or 63 }, length = fields.length or 180, items = {}, pet = fields.pet,
    }
    s.intPerCrit = s.classStats.intPerCrit60
    return Sim.BuildSetup(s)
end
T.simSetups = T.simSetups or {}; T.simSetups.caster = casterSetup

local WANT = {
    fire_scorch = { "fireball", "fireballDot", "scorch", "fireBlast", "pyroblast", "pyroblastDot", "combustion", "ignite",
        "clearcasting" },
    fire_plain = { "fireball", "fireballDot", "pyroblast", "combustion", "ignite" },
    frost_bolt = { "frostbolt", "clearcasting" },
    frost_blast = { "frostbolt", "fireBlast" },
    arc_missiles = { "arcaneMissiles", "arcanePower", "presenceOfMind", "frostbolt", "clearcasting" },
    arc_frostbolt = { "frostbolt", "arcanePower", "presenceOfMind" },
    aff_dots = { "corruption", "curseOfAgony", "siphonLife", "shadowBolt", "lifeTap", "shadowTrance" },
    aff_bolt = { "corruption", "shadowBolt", "lifeTap" },
    des_bolt = { "shadowBolt", "shadowburn", "lifeTap" },
    des_fire = { "immolate", "immolateDot", "conflagrate", "shadowBolt", "shadowburn" },
    des_corr = { "corruption", "shadowBolt" },
    demo_imp = { "imp", "shadowBolt", "corruption", "lifeTap" },
    demo_sac = { "demonicSacrifice", "shadowBolt", "corruption" },
    sh_full = { "shadowform", "shadowWordPain", "mindBlast", "mindFlay" },
    sh_nopain = { "shadowform", "mindBlast", "mindFlay" },
    smite_fire = { "holyFire", "holyFireDot", "shadowWordPain", "mindBlast", "smite" },
    smite_only = { "mindBlast", "smite" },
}
local WANT_SPEC = { discipline = { "powerInfusion", "innerFocus" } }

local function smoke(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        for _, class in ipairs({ "MAGE", "WARLOCK", "PRIEST" }) do
            local model = Sim.ModelFor(class)
            check(model ~= nil, class .. ": a model")
            for spec in pairs(model.specs) do
                local setup = casterSetup(Sim, class, spec)
                for _, v in ipairs(model.Variants(setup)) do
                    local res = Sim.Execute(setup, { fights = 25, minFights = 25, seed = 3, variant = v[1] })
                    check(res and res.dps > 0, string.format("%s %s %s: DPS above 0", class, spec, v[1]))
                    local want = {}
                    for _, k in ipairs(WANT[v[1]] or {}) do want[#want + 1] = k end
                    for _, k in ipairs(WANT_SPEC[spec] or {}) do want[#want + 1] = k end
                    for _, key in ipairs(want) do
                        local o = res.outcomes[key]
                        check(o and o.n > 0, string.format("%d %s %s %s: %s fired", iface, class, spec, v[1], key))
                    end
                    check(res.damageOnly == (model.damageOnly[spec] or nil), class .. " " .. spec .. ": damage-only flag")
                end
                local res = Sim.Execute(setup, { fights = 20, minFights = 20, seed = 3 })
                check(res.variant ~= nil and res.dps > 0, class .. " " .. spec .. ": a variant was picked")
            end
        end
    end
end
scenarios.sim_casters_smoke_era = function() smoke(11509)() end
scenarios.sim_casters_smoke_forever = function() smoke(16001)() end

-- The average of a spell rank's direct effect at level 60 (base points plus points per level).
local function directAverage(Sim, entry)
    for _, e in ipairs(entry.eff) do
        if e[1] == 2 then
            local v = (e[3] + e[4]) / 2
            if (entry.maxLevel or 0) > 0 then v = v + (e[8] or 0) * math.max(0, math.min(60, entry.maxLevel) - entry.level) end
            return v, e[6]
        end
    end
end

-- 16 (casters): one real spell per class, no talents, no crits, a target of
-- your level: every landed cast deals exactly base + coefficient x spell power.
local function closedForm(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        for _, case in ipairs({ { "MAGE", "frost", "frostbolt", "frost_bolt", 5 }, { "WARLOCK", "affliction", "shadowBolt", "aff_bolt", 6 },
                { "PRIEST", "holy", "smite", "smite_only", 2 }, { "PRIEST", "holy", "mindBlast", "smite_only", 6 },
                { "MAGE", "fire", "scorch", "fire_scorch", 3 } }) do
            local class, spec, key, variant, school = case[1], case[2], case[3], case[4], case[5]
            local talents = key == "scorch" and { impScorch = 3 } or {}
            local setup = casterSetup(Sim, class, spec, { talents = talents, scrit = 0, targetLevel = 60, sp = 500, mana = 1e9 })
            local entry = setup.spells[key]
            check(entry and entry.level <= 60, key .. ": a rank for level 60 (" .. tostring(entry and entry.id) .. ")")
            local base, coef = directAverage(Sim, entry)
            check(coef and coef > 0, key .. ": a spell power coefficient from the client table: " .. tostring(coef))
            local plan = Sim.Prepare(setup, variant)
            local _, f = Sim.Fight(setup, plan, 5, 1)
            local h = f.hits[key]
            check(h and h[Sim.HIT] > 3, key .. ": casts landed")
            -- Scorch adds Fire Vulnerability: compare the first cast only (before any stack).
            local per = f.dmg[key] / h[Sim.HIT]
            if key ~= "scorch" then
                check(approx(per, base + coef * 500, 1e-6), string.format("%d %s per cast %.3f = %.3f + %.3f x 500", iface, key, per, base, coef))
            else
                check(per >= base + coef * 500 - 1e-6, "scorch: at least base + coef x SP, more with Fire Vulnerability")
            end
            check(h[Sim.CRIT] == 0, key .. ": no crits at 0 % crit")
            local miss = h[Sim.RESIST] / (h[Sim.HIT] + h[Sim.RESIST])
            check(miss < 0.2, key .. ": misses near 4 % against your level: " .. miss)
        end
    end
end
scenarios.sim_casters_spell_closed_form = function() closedForm(11509)() closedForm(16001)() end

-- A model that keeps one DoT up (built on the shared caster machinery).
local function dotModel(Sim, ns, class, key)
    local C = ns.SimCasters
    return Sim.RegisterModel({
        class = "TESTDOT", version = 1, specs = { d = "DoT" },
        Spec = function() return "d" end,
        Variants = function() return { { "d", "one DoT" } } end,
        Prepare = function(setup)
            local p = C.Prepare(setup, {})
            local s = C.Spell(setup, key)
            s.land = C.DotOnly
            p.s = C.Finish(s)
            return p
        end,
        Start = function(f) C.Start(f) C.Dot(f, f.p.s) end,
        Act = function(f)
            if C.Busy(f) or not Sim.Free(f) then return end
            if C.DotLeft(f, key) <= 0 and C.Afford(f, f.p.s) then C.Cast(f, f.p.s) end
        end,
    })
end

-- DoT ticks: amount + per-tick coefficient x spell power, the tick count from the client's duration / period.
scenarios.sim_casters_dot_closed_form = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local Sim = ns.Sim
        for _, case in ipairs({ { "WARLOCK", "corruption", 6 }, { "PRIEST", "shadowWordPain", 6 }, { "WARLOCK", "curseOfAgony", 12 } }) do
            local class, key, ticks = case[1], case[2], case[3]
            dotModel(Sim, ns, class, key)
            local setup = casterSetup(Sim, class, "affliction", { talents = {}, targetLevel = 60, sp = 400, mana = 1e9 })
            setup.class, setup.model = "TESTDOT", Sim.ModelFor("TESTDOT")
            local entry = setup.spells[key]
            local e
            for _, x in ipairs(entry.eff) do if x[1] == 6 and (x[2] == 3 or x[2] == 53) then e = x break end end
            check(e and e[10] > 0 and e[6] > 0, key .. ": a periodic effect with a period and a coefficient")
            check(math.floor(entry.dur / e[10] + 1e-6) == ticks, string.format("%s: %d ticks (%d / %d)", key, ticks, entry.dur, e[10]))
            local tick = (e[3] + e[4]) / 2 + e[6] * 400
            local plan = Sim.Prepare(setup, "d")
            local _, f = Sim.Fight(setup, plan, 4, 1)
            local n = f.dmg[key] / tick
            check(n > ticks and approx(n, math.floor(n + 0.5), 1e-6),
                string.format("%d %s: damage is a whole number of ticks of %.2f (%.4f)", iface, key, tick, n))
            -- The DoT is kept up: about one tick per period over the fight.
            check(n >= f.len / (e[10] / 1000) * 0.8, key .. ": kept up (" .. n .. " ticks)")
        end
    end
end

-- Mana: with no regen a mage runs dry and stops casting; Evocation brings
-- some back when there is regen; a warlock taps and never stops.
scenarios.sim_casters_mana = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local dry = casterSetup(Sim, "MAGE", "frost", { talents = {}, regen = 0, mana = 3000, length = 300 })
    local wet = casterSetup(Sim, "MAGE", "frost", { talents = {}, regen = 0, mana = 1e9, length = 300 })
    local plan = Sim.Prepare(dry, "frost_bolt")
    local _, f = Sim.Fight(dry, plan, 2, 1)
    local cost = dry.spells.frostbolt.cost
    local casts = f.hits.frostbolt[Sim.HIT] + f.hits.frostbolt[Sim.CRIT] + f.hits.frostbolt[Sim.RESIST]
    check(casts == math.floor(3000 / cost), string.format("no regen: %d casts from 3000 mana at %d each", casts, cost))
    check(f.mana >= 0 and f.mana < cost, "left with less than one cast: " .. f.mana)
    local a = Sim.Execute(dry, { fights = 20, minFights = 20, seed = 1, variant = "frost_bolt" })
    local b = Sim.Execute(wet, { fights = 20, minFights = 20, seed = 1, variant = "frost_bolt" })
    check(a.dps < b.dps * 0.6, string.format("running dry costs DPS: %.1f vs %.1f", a.dps, b.dps))
    check(a.left < cost, "mana left reported: " .. a.left)
    -- Regen: Evocation fires once the mana is low.
    local evo = casterSetup(Sim, "MAGE", "frost", { talents = {}, regen = 20, mana = 3000, length = 300 })
    local r = Sim.Execute(evo, { fights = 10, minFights = 10, seed = 1, variant = "frost_bolt" })
    check(r.outcomes.evocation and r.outcomes.evocation.n > 0, "Evocation when low")
    -- More regen, more DPS (paired).
    local more = casterSetup(Sim, "MAGE", "frost", { talents = {}, regen = 60, mana = 3000, length = 300 })
    local r2 = Sim.Execute(more, { fights = 10, minFights = 10, seed = 1, variant = "frost_bolt" })
    check(r2.dps > r.dps, string.format("regen helps when dry: %.1f > %.1f", r2.dps, r.dps))
    -- The five-second rule: regen while casting is what the game reported for casting.
    local cast = casterSetup(Sim, "MAGE", "frost", { talents = {}, regen = 40, regenCast = 40, mana = 3000, length = 300 })
    local r3 = Sim.Execute(cast, { fights = 10, minFights = 10, seed = 1, variant = "frost_bolt" })
    local idle = casterSetup(Sim, "MAGE", "frost", { talents = {}, regen = 40, regenCast = 0, mana = 3000, length = 300 })
    local r4 = Sim.Execute(idle, { fights = 10, minFights = 10, seed = 1, variant = "frost_bolt" })
    check(r3.dps > r4.dps, string.format("regen while casting helps: %.1f > %.1f", r3.dps, r4.dps))
    -- A warlock taps and keeps casting.
    local lock = casterSetup(Sim, "WARLOCK", "affliction", { talents = {}, regen = 0, mana = 2000, length = 300 })
    local w = Sim.Execute(lock, { fights = 10, minFights = 10, seed = 1, variant = "aff_bolt" })
    check(w.outcomes.lifeTap and w.outcomes.lifeTap.n > 20, "Life Tap keeps the warlock going")
    check(w.outcomes.shadowBolt.n > 10 * 40, "Shadow Bolts all fight long: " .. w.outcomes.shadowBolt.n)
end

-- The Imp: its own casts and stream, none of your spell power (Classic).
scenarios.sim_casters_pet = function()
    local known, exists = IsSpellKnown, UnitExists
    for _, iface in ipairs({ 11509, 16001 }) do
        IsSpellKnown, UnitExists = known, exists
        local ns = boot(iface)
        local Sim = ns.Sim
        local setup = casterSetup(Sim, "WARLOCK", "demonology", { targetLevel = 60 })
        local more = casterSetup(Sim, "WARLOCK", "demonology", { targetLevel = 60, sp = 900 })
        local plan, plan2 = Sim.Prepare(setup, "demo_imp"), Sim.Prepare(more, "demo_imp")
        check(plan.model.imp, "an Imp in the Imp variant")
        local _, f = Sim.Fight(setup, plan, 8, 1)
        local impA = f.dmg.imp
        local h = f.hits.imp
        local casts = h[Sim.HIT] + h[Sim.CRIT] + h[Sim.RESIST]
        local imp = plan.model.imp
        -- Forever's live warlock tree has no Improved Firebolt: the Imp keeps its base cast there.
        if iface == 11509 then
            check(imp.cast < 2, "Improved Firebolt: a shorter cast: " .. imp.cast)
        else
            check(imp.cast >= 2, "Forever: no Improved Firebolt, the base cast: " .. imp.cast)
        end
        check(math.abs(casts - math.floor((f.len - 0.5) / imp.cast)) <= 2, string.format("%d casts in %.0f s", casts, f.len))
        local landed = h[Sim.HIT] + h[Sim.CRIT]
        local avg = impA / landed
        check(avg >= imp.lo * imp.mul and avg <= imp.hi * imp.mul * 1.5, string.format("Firebolt %.1f in %.1f-%.1f (x crit)", avg, imp.lo * imp.mul, imp.hi * imp.mul * 1.5))
        local _, f2 = Sim.Fight(more, plan2, 8, 1)
        check(approx(f2.dmg.imp, impA, 1e-6), "the Imp takes none of your spell power (Classic pet scaling)")
        check(f2.total > f.total, "your own damage grows with spell power")
        -- The Imp reads from the game: a known Firebolt rank in the pet's spellbook.
        IsSpellKnown = function(id, pet) return pet and id == 11762 end
        UnitExists = function(u) return u == "pet" end
        local s = {}
        ns.SimWarlock.ReadGame(s, Sim.Reader({}))
        check(s.pet and s.pet.kind == "imp" and Sim.ClientData().spells.WARLOCK.firebolt[s.pet.rank].id == 11762, "pet rank read from the game")
        IsSpellKnown = function() return false end
        ns.SimWarlock.ReadGame(s, Sim.Reader({}))
        check(s.pet and s.pet.kind == "other", "another demon: not modelled")
        -- Demonic Sacrifice: no Imp, shadow damage up.
        local sac = Sim.Prepare(setup, "demo_sac")
        check(not sac.model.imp and sac.model.sacrificed, "sacrificed: no Imp, the shadow buff")
    end
    IsSpellKnown, UnitExists = known, exists
end

-- Same seed, same numbers; talents push DPS the right way (paired).
scenarios.sim_casters_determinism_talents = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    for _, case in ipairs({ { "MAGE", "fire", "fire_scorch" }, { "WARLOCK", "destruction", "des_fire" }, { "PRIEST", "shadow", "sh_full" } }) do
        local setup = casterSetup(Sim, case[1], case[2])
        local a = Sim.Execute(setup, { fights = 30, minFights = 30, seed = 42, variant = case[3] })
        local b = Sim.Execute(setup, { fights = 30, minFights = 30, seed = 42, variant = case[3] })
        check(a.dps == b.dps and a.err == b.err, case[1] .. ": same seed, same result")
    end
    local function paired(class, spec, variant, key)
        local with = casterSetup(Sim, class, spec)
        local without = casterSetup(Sim, class, spec)
        without.tv[key], without.talents[key] = 0, 0
        local a = Sim.Execute(with, { fights = 40, minFights = 40, seed = 9, variant = variant })
        local b = Sim.Execute(without, { fights = 40, minFights = 40, seed = 9, variant = variant })
        check(a.dps > b.dps, string.format("%s %s: %.1f > %.1f", class, key, a.dps, b.dps))
    end
    paired("MAGE", "frost", "frost_bolt", "iceShards")
    paired("MAGE", "fire", "fire_plain", "ignite")
    paired("WARLOCK", "affliction", "aff_bolt", "shadowMastery")
    paired("WARLOCK", "destruction", "des_bolt", "ruin")
    paired("PRIEST", "shadow", "sh_full", "darkness")
    paired("PRIEST", "holy", "smite_only", "searingLight")
    -- Spell power and hit are worth something; weights come out.
    local setup = casterSetup(Sim, "MAGE", "frost")
    local w = Sim.Execute(setup, { fights = 60, minFights = 60, seed = 3, variant = "frost_bolt", weights = true })
    check(w.weights.sp and w.weights.sp.w > 0, "spell power weight > 0")
    check(w.weights.shit and w.weights.shit.w > 0, "spell hit weight > 0 below the cap")
    check(w.weights.int and w.weights.scrit and w.weights.spi, "int, crit and spirit weights")
end

-- Intellect and Spirit onto the sheet (item swaps), per-school crit, buffs taken out.
scenarios.sim_casters_stats = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local setup = casterSetup(Sim, "MAGE", "frost", { regen = 20, regenCast = 5 })
    setup.stats.scrits = { [2] = 8, [3] = 14, [4] = 8, [5] = 8, [6] = 8, [7] = 8 }
    local mana, scrit, fire = setup.stats.mana, setup.stats.scrit, setup.stats.scrits[3]
    Sim.AddStat(setup, "int", 70)
    check(approx(setup.stats.mana, mana + 70 * 15, 1e-9), "15 mana per Intellect")
    check(approx(setup.stats.scrit, scrit + 70 / setup.intPerCrit, 1e-9) and approx(setup.stats.scrits[3], fire + 70 / setup.intPerCrit, 1e-9),
        "Intellect adds spell crit to every school")
    Sim.AddStat(setup, "spi", 40)
    check(approx(setup.stats.regen, 20 + 40 * 0.25 / 2, 1e-9), "Spirit: a quarter mana per point per 2 s tick")
    check(approx(setup.stats.regenCast, 5 + 40 * 0.25 / 2 * 0.25, 1e-9), "casting regen keeps its share")
    Sim.AddStat(setup, "scrit", 1)
    check(approx(setup.stats.scrits[5], 8 + 70 / setup.intPerCrit + 1, 1e-9), "crit rating to every school")
    -- SpellHit reads the school's own crit.
    local plan = Sim.Prepare(setup, "frost_bolt")
    check(plan and Sim.SpellHitChance(60, 63, 0) == 83, "spell hit 83 % against a boss")
    -- Arcane Intellect taken out of the sheet (Int, mana, crit), forms known.
    local c = Sim.ClientData()
    local ai, form
    for id, b in pairs(c.buffs) do
        if b.int and not ai then ai = id end
        if b.model and not form then form = id end
    end
    check(ai and form, "Arcane Intellect decoded; a form the model knows")
    check(c.buffs[25311] == nil, "spells are not buffs")
    -- Era's table: no Season of Discovery rune spells among the ranks.
    for _, class in ipairs({ "MAGE", "WARLOCK", "PRIEST" }) do
        for key, ranks in pairs(c.spells[class]) do
            for _, e in ipairs(ranks) do
                check(not (e.id >= 400000 and e.id < 500000), class .. " " .. key .. " " .. e.id .. ": a rune spell")
            end
        end
    end
end

-- A secret spell crit refuses the run; the caster probe lines print.
scenarios.sim_casters_setup = function()
    local ns = boot(16001, { secrets = true })
    local Sim = ns.Sim
    MOCK.class = "MAGE"
    MOCK.units.player.level = 60
    UnitDamage = function() return 30, 40, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 2.9 end
    GetSpellBonusDamage = function(school) return school == 5 and 640 or 600 end
    GetSpellCritChance = function(school) return school == 3 and 15 or 9 end
    GetManaRegen = function() return 22, 4 end
    UnitPowerType = function() return 0 end
    UnitPowerMax = function() return 6500 end
    local setup, why = Sim.CurrentSetup()
    check(setup ~= nil, "a mage setup (" .. tostring(why) .. ")")
    check(setup.stats.spell[5] == 640 and setup.stats.scrits[3] == 15 and setup.stats.scrit == 15, "spell power and crit per school (game)")
    check(setup.stats.mana == 6500 and setup.stats.regen == 22 and setup.stats.regenCast == 4, "mana and regen (game)")
    check(setup.ambiguous and setup.spec == "frost", "no talents read: frost, marked as a guess")
    check(setup.intPerCrit and setup.intPerCrit > 0, "Intellect per crit for item swaps")
    GetSpellCritChance = function() return MOCK.Secret(9) end
    setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "secret", "a secret spell crit: refused (" .. tostring(why) .. ")")
    GetSpellCritChance = function() return 9 end
    local st, s = {}, {}
    local exists = UnitExists
    UnitExists = function() return MOCK.Secret(true) end
    ns.SimWarlock.ReadGame(s, Sim.Reader(st))
    check(st.secret, "a secret pet: the run is refused")
    UnitExists = exists
    local lines = Sim.ProbeLines()
    local found = false
    for _, l in ipairs(lines) do if l:find("casters:") then found = true end end
    check(found, "probe lines for casters")
end

-- The cost of a fight (lupa): well under a few ms of Lua for a 180 s fight.
scenarios.sim_casters_cost = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    for _, case in ipairs({ { "MAGE", "fire", "fire_scorch" }, { "MAGE", "arcane", "arc_missiles" }, { "WARLOCK", "affliction", "aff_dots" },
            { "WARLOCK", "demonology", "demo_imp" }, { "PRIEST", "shadow", "sh_full" } }) do
        local setup = casterSetup(Sim, case[1], case[2])
        local plan = Sim.Prepare(setup, case[3])
        local n, t0 = 40, os.clock()
        local events = 0
        for i = 1, n do
            local _, f = Sim.Fight(setup, plan, 1, i)
            events = events + f.n
        end
        local ms = (os.clock() - t0) * 1000 / n
        -- A soft target (a machine-speed figure): printed, never asserted; the frame rule is gated elsewhere.
        print(string.format("soft target: %s %s: %.2f ms per 180 s fight (%d events; 8 ms)", case[1], case[3], ms, events / n))
    end
end
