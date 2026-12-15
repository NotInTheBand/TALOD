-- The Rogue, Hunter and Druid models (SimClassesPhysical.lua): every spec and
-- variant runs on both clients and fires each of its abilities, closed forms
-- (Auto Shot's white damage, the poison proc rate), the pet as a second actor,
-- talents moving DPS the right way, resources (energy cap, mana running out),
-- determinism, and the game reads (ranged weapon, pet, poisons, forms).
local scenarios, T = ...
local check, boot = T.check, T.boot

local function TalentValues(Sim, class, talents)
    local c = Sim.ClientData()
    local tv = {}
    for key, rank in pairs(talents) do
        local t = c.talents[class][key]
        tv[key] = t and Sim.TalentValue(class, key, t, rank) or 0
    end
    return tv
end

local function copyInto(s, extra) for k, v in pairs(extra or {}) do s[k] = v end return s end
local function copy(t) local o = {} for k, v in pairs(t) do o[k] = v end return o end

-- Rogue, level 60: daggers (Backstab) or swords (Sinister Strike), Instant Poison
-- on the main hand and Deadly Poison on the off hand.
local ROGUE_TALENTS = {
    combat = { adrenalineRush = 1, bladeFlurry = 1, aggression = 3, dualWieldSpecRogue = 5, swordSpecRogue = 5,
        lethality = 5, impSliceAndDice = 3, relentless = 1, ruthlessness = 3, impPoisons = 5 },
    assassination = { sealFate = 5, vilePoisons = 5, impPoisons = 5, lethality = 5, impEviscerate = 3, relentless = 1,
        ruthlessness = 3, opportunity = 5 },
    subtlety = { hemorrhage = 1, opportunity = 5, lethality = 5, relentless = 1, impSliceAndDice = 3 },
}
local function rogueSetup(Sim, spec, weapons, extra)
    local talents = copy(ROGUE_TALENTS[spec])
    local s = {
        class = "ROGUE", level = 60, spec = spec, model = Sim.ModelFor("ROGUE"), talents = talents,
        tv = TalentValues(Sim, "ROGUE", talents), spells = Sim.ReadSpells("ROGUE", 60),
        classStats = { apPerStr = 1, apPerAgi = 1, rapPerAgi = 1, agiPerCrit60 = 29 }, agiPerCrit = 29,
        stats = { ap = 1200, crit = 25, hit = 5, str = 120, agi = 350, spell = {} },
        target = { level = 63 }, length = 180, items = { [16] = 1, [17] = 2 },
        poisons = { mh = "e625", oh = "e2630" },
    }
    if weapons == "dagger" then
        s.mh = { min = 70, max = 130, speed = 1.8, kind = "dagger", type = "dagger" }
        s.oh = { min = 50, max = 95, speed = 1.5, kind = "dagger", type = "dagger" }
    else
        s.mh = { min = 90, max = 170, speed = 2.7, kind = "1h", type = weapons == "mace" and "mace" or "sword" }
        s.oh = { min = 60, max = 110, speed = 1.8, kind = "1h", type = "sword" }
    end
    return Sim.BuildSetup(copyInto(s, extra))
end

-- Hunter, level 60: a 3.0 s bow with 15 % quiver haste and arrows, a level 60 pet.
local HUNTER_TALENTS = {
    mm = { trueshot = 1, mortalShots = 5, rangedSpec = 5, barrage = 3, impHuntersMark = 5, efficiency = 5,
        impArcaneShot = 5, impSerpentSting = 5, impAspectHawk = 5 },
    bm = { bestialWrath = 1, unleashedFury = 5, ferocityPet = 5, frenzy = 5, bestialDiscipline = 2, impAspectHawk = 5 },
    sv = { lightningReflexes = 5, mortalShots = 5, impHuntersMark = 5 },
}
local function hunterSetup(Sim, spec, extra)
    local talents = copy(HUNTER_TALENTS[spec])
    local s = {
        class = "HUNTER", level = 60, spec = spec, model = Sim.ModelFor("HUNTER"), talents = talents,
        tv = TalentValues(Sim, "HUNTER", talents), spells = Sim.ReadSpells("HUNTER", 60),
        classStats = { apPerStr = 1, apPerAgi = 1, rapPerAgi = 2, agiPerCrit60 = 53 }, agiPerCrit = 53,
        stats = { ap = 900, rap = 1500, crit = 15, rcrit = 18, hit = 6, str = 80, agi = 450, mana = 5500,
            regen = 12, regenCast = 3, spell = { [4] = 0, [7] = 0 } },
        target = { level = 63 }, length = 180, items = { [18] = 3 },
        ranged = { min = 120, max = 220, speed = 3.0, kind = "ranged", type = "bow", haste = 1.15, ammo = 20 },
        pet = { level = 60, speed = 2.0, min = 45, max = 75, ap = 300, mul = 1.25, rapShare = 0 },
    }
    s.skill = { mh = 300, oh = 300, ranged = 300 }
    return Sim.BuildSetup(copyInto(s, extra))
end

-- Druid, level 60: Cat Form paws (1.0 s), Bear Form (2.5 s), or a caster.
local DRUID_TALENTS = {
    cat = { savageFury = 2, naturalWeapons = 5, feralAggression = 5, bloodFrenzy = 2 },
    bear = { savageFury = 2, naturalWeapons = 5 },
    balance = { moonfury = 5, vengeance = 5, impMoonfire = 5, impWrath = 5, impStarfire = 5, naturesGrace = 1, insectSwarm = 1 },
    resto = { insectSwarm = 1 },
}
local function druidSetup(Sim, spec, extra)
    local talents = copy(DRUID_TALENTS[spec])
    local s = {
        class = "DRUID", level = 60, spec = spec, model = Sim.ModelFor("DRUID"), talents = talents,
        tv = TalentValues(Sim, "DRUID", talents), spells = Sim.ReadSpells("DRUID", 60),
        classStats = { apPerStr = 2, apPerAgi = 1, agiPerCrit60 = 20, intPerCrit60 = 60, manaPerInt = 15 }, agiPerCrit = 20,
        stats = { ap = 1300, crit = 25, hit = 5, str = 250, agi = 250, int = 250, spell = {} },
        target = { level = 63 }, length = 180, items = { [16] = 1 },
    }
    if spec == "cat" then
        s.form = "cat"
        s.mh = { min = 55, max = 60, speed = 1.0, kind = "paw", type = "cat" }
    elseif spec == "bear" then
        s.form = "bear"
        s.mh = { min = 110, max = 140, speed = 2.5, kind = "paw", type = "bear" }
    else
        s.stats = { ap = 200, crit = 5, hit = 0, str = 60, agi = 60, int = 300, sp = 450, scrit = 10, shit = 2,
            spell = { [4] = 450, [7] = 450 }, mana = 6500, regen = 15, regenCast = 4 }
        s.mh = { min = 80, max = 140, speed = 3.0, kind = "2h", type = "staff" }
    end
    return Sim.BuildSetup(copyInto(s, extra))
end
T.simSetups = T.simSetups or {}; T.simSetups.rogue, T.simSetups.hunter, T.simSetups.druid = rogueSetup, hunterSetup, druidSetup

-- What each variant must fire (talent abilities included where the setup has the talent).
local WANT = {
    ROGUE = {
        snd_evisc = { "white", "whiteOH", "sliceAndDice", "instantPoison", "deadlyPoison" },
        evisc = { "white", "whiteOH", "eviscerate", "instantPoison", "deadlyPoison" },
        snd_rupture = { "white", "sliceAndDice", "rupture" },      -- Eviscerate only while Rupture is up: rare
    },
    HUNTER = {
        aimed_multi = { "autoShot", "aimedShot", "multiShot", "rapidFire", "aspectHawk", "huntersMark", "pet", "petBite", "petClaw" },
        multi_arcane = { "autoShot", "multiShot", "arcaneShot", "serpentSting", "rapidFire", "pet", "petBite", "petClaw" },
    },
    DRUID = {
        shred_rip_bite = { "white", "shred", "rip" },             -- Bite only while Rip is up: rare
        shred_bite = { "white", "shred", "ferociousBite" },
        maul_swipe = { "white", "maul", "swipe" },
        starfire = { "moonfire", "moonfireDot", "insectSwarm", "starfire" },
        wrath = { "moonfire", "moonfireDot", "insectSwarm", "wrath" },
        wrath_resto = { "moonfire", "moonfireDot", "wrath" },
    },
}
local SPEC_WANT = {
    combat = { "adrenalineRush", "bladeFlurry", "sinisterStrike" },
    assassination = { "backstab" },
    subtlety = { "hemorrhage" },
    mm = { "trueshotAura" },
    bm = { "bestialWrath" },
}

local function cases(Sim)
    return {
        { "ROGUE", "combat", function() return rogueSetup(Sim, "combat", "sword") end },
        { "ROGUE", "assassination", function() return rogueSetup(Sim, "assassination", "dagger") end },
        { "ROGUE", "subtlety", function() return rogueSetup(Sim, "subtlety", "sword") end },
        { "HUNTER", "mm", function() return hunterSetup(Sim, "mm") end },
        { "HUNTER", "bm", function() return hunterSetup(Sim, "bm") end },
        { "HUNTER", "sv", function() return hunterSetup(Sim, "sv") end },
        { "DRUID", "cat", function() return druidSetup(Sim, "cat") end },
        { "DRUID", "bear", function() return druidSetup(Sim, "bear") end },
        { "DRUID", "balance", function() return druidSetup(Sim, "balance") end },
        { "DRUID", "resto", function() return druidSetup(Sim, "resto") end },
    }
end

-- 25: every spec and variant runs on both clients, DPS above 0, each ability fires.
local function smoke(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        for _, class in ipairs({ "ROGUE", "HUNTER", "DRUID" }) do check(Sim.ModelFor(class), class .. ": a model") end
        check(Sim.ModelFor("DRUID", "bear").damageOnly.bear and Sim.ModelFor("DRUID").damageOnly.resto, "bear and resto: damage only")
        for _, case in ipairs(cases(Sim)) do
            local class, spec, make = case[1], case[2], case[3]
            local setup = make()
            for _, v in ipairs(Sim.ModelFor(class).Variants(setup)) do
                local res = Sim.Execute(setup, { fights = 20, minFights = 20, seed = 3, variant = v[1] })
                check(res and res.dps > 0, string.format("%s %s %s: DPS above 0", iface, spec, v[1]))
                local want = {}
                for _, k in ipairs(WANT[class][v[1]] or {}) do want[#want + 1] = k end
                for _, k in ipairs(SPEC_WANT[spec] or {}) do
                    -- Rogue builders depend on the weapon and the variant; Hemorrhage only when Subtlety.
                    want[#want + 1] = k
                end
                for _, key in ipairs(want) do
                    local o = res.outcomes[key]
                    check(o and o.n > 0, string.format("%s %s %s: %s fired", iface, spec, v[1], key))
                end
                if class == "DRUID" and spec == "cat" and iface == 16001 then
                    check(res.outcomes.tigersFury and res.outcomes.tigersFury.n > 0, "Forever: Tiger's Fury on cooldown")
                end
            end
            local res = Sim.Execute(setup, { fights = 12, minFights = 12, seed = 4 })
            check(res.variant ~= nil and res.dps > 0, spec .. ": a variant was picked")
            check(res.damageOnly == ((spec == "bear" or spec == "resto") and true or nil), spec .. ": damage-only flag")
        end
    end
end
scenarios.sim_physical_smoke_era = function() smoke(11509)() end
scenarios.sim_physical_smoke_forever = function() smoke(16001)() end

-- E[ceil(L / s) / L] for a fight length L uniform in [0.9, 1.1] x len (first shot at 0).
local function shotsPerSecond(len, every)
    local n, sum = 4000, 0
    for i = 1, n do
        local L = len * (0.9 + 0.2 * (i - 0.5) / n)
        sum = sum + math.ceil(L / every) / L
    end
    return sum / n
end

-- 15: Auto Shot alone: white ranged damage in closed form (no glancing, no dodge).
scenarios.sim_hunter_auto_shot_closed_form = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local setup = hunterSetup(Sim, "sv", { pet = false })
    setup.pet = nil
    setup.spells = { autoShot = setup.spells.autoShot }
    setup.talents, setup.tv = {}, {}
    local res = Sim.Execute(setup, { fights = 300, minFights = 300, seed = 21, variant = "aimed_multi" })
    local o = res.outcomes.autoShot
    check(o and o.glance == 0 and o.dodge == 0, "no glancing or dodged shots")
    local tb = Sim.MeleeTable(60, 300, 63, 6, "yellow", false, false)
    local crit = math.max(0, 18 - tb.critLoss) / 100
    local miss = tb.miss / 100
    local w = setup.ranged
    local avg = (w.min + w.max) / 2 + w.ammo * w.speed + 1500 / 14 * w.speed
    local armor = 1 - Sim.ArmorReduction(setup.target.armor, 60)
    local perShot = avg * armor * ((1 - miss - crit) + 2 * crit)
    local want = perShot * shotsPerSecond(180, w.speed / w.haste)
    check(math.abs(res.dps - want) <= 3 * res.err,
        string.format("auto shot dps %.2f vs closed form %.2f (err %.2f)", res.dps, want, res.err))
    check(math.abs(o.miss - miss) <= 4 * math.sqrt(miss * (1 - miss) / o.n), string.format("miss %.4f vs %.4f", o.miss, miss))
end

-- Poison proc rate: Instant Poison lands on 20 % + Improved Poisons of main-hand hits.
scenarios.sim_rogue_poison_rate = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local Sim = ns.Sim
        local setup = rogueSetup(Sim, "combat", "mace", { poisons = { mh = "e625" } })
        setup.oh = nil
        setup.dw = false
        local res = Sim.Execute(setup, { fights = 200, minFights = 200, seed = 8, variant = "snd_evisc" })
        local landed = 0
        for _, key in ipairs({ "white", "sinisterStrike", "eviscerate", "extra" }) do
            local o = res.outcomes[key]
            if o then landed = landed + o.n * (1 - o.miss - o.dodge) end
        end
        local procs = res.outcomes.instantPoison and res.outcomes.instantPoison.n or 0
        local p = (20 + setup.tv.impPoisons) / 100
        local se = math.sqrt(p * (1 - p) / landed)
        check(math.abs(procs / landed - p) <= 4 * se,
            string.format("%d: poison rate %.4f vs %.4f (landed %d)", iface, procs / landed, p, landed))
        check(res.outcomes.deadlyPoison == nil, "no Deadly Poison without the imbue")
    end
end

-- Energy never above the cap; combo points never above 5.
scenarios.sim_rogue_resources = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local R = Sim.ModelFor("ROGUE")
    local act = R.Act
    local worstE, worstCP = 0, 0
    R.Act = function(f)
        if f.energy > worstE then worstE = f.energy end
        if f.cp > worstCP then worstCP = f.cp end
        return act(f)
    end
    local setup = rogueSetup(Sim, "combat", "sword")
    Sim.Execute(setup, { fights = 30, minFights = 30, seed = 2, variant = "snd_evisc" })
    R.Act = act
    check(worstE <= 100 + 1e-9 and worstE > 0, "energy capped at 100: " .. worstE)
    check(worstCP <= 5, "combo points at most 5: " .. worstCP)
end

-- The pet: a second actor with its own crit, adding damage; Bestial Wrath helps it.
scenarios.sim_hunter_pet_actor = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local setup = hunterSetup(Sim, "bm")
    local with = Sim.Execute(setup, { fights = 120, minFights = 120, seed = 5, variant = "multi_arcane" })
    local alone = hunterSetup(Sim, "bm")
    alone.pet = nil
    local without = Sim.Execute(alone, { fights = 120, minFights = 120, seed = 5, variant = "multi_arcane" })
    check(with.dps > without.dps, string.format("the pet adds damage: %.1f > %.1f", with.dps, without.dps))
    check(without.outcomes.pet == nil and with.shares.pet > 0, "pet share " .. tostring(with.shares.pet))
    -- Pet swings use the pet's crit (5 % + Ferocity), not the hunter's ranged crit.
    local o = with.outcomes.pet
    local tb = Sim.MeleeTable(60, 300, 63, 0, "white", false, false)
    local crit = math.max(0, 5 + setup.tv.ferocityPet - tb.critLoss)
    -- Frenzy and Bestial Wrath change speed and damage, not the crit share.
    local p = crit / 100
    check(math.abs(o.crit - p) <= 4 * math.sqrt(p * (1 - p) / o.n), string.format("pet crit %.4f vs %.4f", o.crit, p))
    check(o.glance > 0, "pet swings can glance")
    -- Bestial Wrath raises the pet's damage (paired, same seed).
    local noBW = hunterSetup(Sim, "bm")
    noBW.talents.bestialWrath = 0
    local a = Sim.Execute(noBW, { fights = 60, minFights = 60, seed = 6, variant = "multi_arcane" })
    local b = Sim.Execute(setup, { fights = 60, minFights = 60, seed = 6, variant = "multi_arcane" })
    check(b.outcomes.bestialWrath and a.outcomes.bestialWrath == nil and b.dps > a.dps,
        string.format("Bestial Wrath: %.1f > %.1f", b.dps, a.dps))
    -- Focus never above its cap.
    local H = Sim.ModelFor("HUNTER")
    local act, worst = H.Act, 0
    H.Act = function(f) if f.focus and f.focus > worst then worst = f.focus end return act(f) end
    Sim.Execute(setup, { fights = 10, minFights = 10, seed = 7, variant = "aimed_multi" })
    H.Act = act
    check(worst <= 100 + 1e-9 and worst > 0, "focus capped: " .. worst)
end

-- Same seed, same numbers, per class.
scenarios.sim_physical_deterministic = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    for _, case in ipairs(cases(Sim)) do
        local a = Sim.Execute(case[3](), { fights = 15, minFights = 15, seed = 42 })
        local b = Sim.Execute(case[3](), { fights = 15, minFights = 15, seed = 42 })
        check(a.dps == b.dps and a.err == b.err and a.variant == b.variant, case[2] .. ": same seed, same result")
    end
end

-- Talents that matter move DPS the right way (paired: same seed, variant forced).
scenarios.sim_physical_talents = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local function compare(label, make, variant, change)
        local base, other = make(), make()
        change(other)
        local a = Sim.Execute(base, { fights = 40, minFights = 40, seed = 9, variant = variant })
        local b = Sim.Execute(other, { fights = 40, minFights = 40, seed = 9, variant = variant })
        check(a.dps > b.dps, string.format("%s: %.1f > %.1f", label, a.dps, b.dps))
    end
    compare("Lethality", function() return rogueSetup(Sim, "combat", "sword") end, "snd_evisc",
        function(s) s.tv.lethality = 0 end)
    compare("Mortal Shots", function() return hunterSetup(Sim, "mm") end, "aimed_multi",
        function(s) s.tv.mortalShots = 0 end)
    compare("Natural Weapons", function() return druidSetup(Sim, "cat") end, "shred_bite",
        function(s) s.tv.naturalWeapons = 0 end)
    compare("Moonfury", function() return druidSetup(Sim, "balance") end, "wrath",
        function(s) s.tv.moonfury = 0 end)
    -- Item stats through the class's conversions: Agility moves ranged attack power and ranged crit.
    local h = hunterSetup(Sim, "sv")
    local rap, rcrit = h.stats.rap, h.stats.rcrit
    Sim.AddStat(h, "agi", 53)
    local lr = 1 + h.tv.lightningReflexes / 100
    check(math.abs(h.stats.rap - (rap + 53 * lr * 2)) < 1e-9, "Agility: 2 ranged AP each, Lightning Reflexes on top")
    check(math.abs(h.stats.rcrit - (rcrit + lr)) < 1e-9, "53 Agility: 1 % ranged crit (x Lightning Reflexes)")
    local d = druidSetup(Sim, "balance")
    local scrit, mana = d.stats.scrit, d.stats.mana
    Sim.AddStat(d, "int", 60)
    check(math.abs(d.stats.scrit - (scrit + 1)) < 1e-9 and d.stats.mana == mana + 900, "60 Intellect: 1 % spell crit, 900 mana")
    local apBefore = d.stats.ap
    Sim.AddStat(d, "agi", 10)
    check(d.stats.ap == apBefore, "no attack power from Agility outside Cat Form")
end

-- A caster without regeneration runs out of mana in a long fight.
scenarios.sim_druid_mana = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local rich = druidSetup(Sim, "balance", { length = 300 })
    local dry = druidSetup(Sim, "balance", { length = 300 })
    dry.stats.regen, dry.stats.regenCast, dry.stats.mana = 0, 0, 2000
    local a = Sim.Execute(rich, { fights = 20, minFights = 20, seed = 1, variant = "starfire" })
    local b = Sim.Execute(dry, { fights = 20, minFights = 20, seed = 1, variant = "starfire" })
    local cost = Sim.ReadSpells("DRUID", 60).starfire.cost
    check(b.left < cost, "out of mana: " .. b.left)
    check(b.dps < a.dps * 0.6, string.format("no mana, less damage: %.1f vs %.1f", b.dps, a.dps))
end

-- The game reads: a hunter's ranged weapon and pet, a rogue's poisons, a druid's form.
scenarios.sim_physical_game_reads = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.units.player.level = 60
    MOCK.class = "HUNTER"
    MOCK.items[19350] = { classID = 2, subclassID = 2, equipLoc = "INVTYPE_RANGED", stats = { ITEM_MOD_AGILITY_SHORT = 10 } }
    MOCK.equipped[18] = MOCK.ItemLink(19350, "Big Bow")
    UnitDamage = function(unit)
        if unit == "pet" then return 80, 110, nil, nil, 0, 0, 1.25 end
        return 100, 150, nil, nil, 0, 0, 1
    end
    UnitAttackSpeed = function(unit) if unit == "pet" then return 2.0 end return 2.0 end
    UnitRangedDamage = function() return 2.6, 280, 380, 0, 0, 1 end
    GetRangedCritChance = function() return 12 end
    UnitRangedAttack = function() return 300, 0 end
    UnitRangedAttackPower = function() return 1000, 0, 0 end
    MOCK.units.pet = { exists = true, level = 60 }
    local setup, why = Sim.CurrentSetup()
    check(setup and setup.ranged, "hunter: a setup with a ranged weapon (" .. tostring(why) .. ")")
    check(setup.ranged.speed == 2.6 and setup.ranged.source == "game (sheet)", "ranged speed from the sheet")
    check(setup.stats.rcrit == 12 and setup.skill.ranged == 300, "ranged crit and skill from the game")
    check(setup.pet and setup.pet.source == "game" and setup.pet.mul == 1.25, "the pet read from the game")
    local function probed(word)
        for _, line in ipairs(Sim.ProbeLines()) do if line:find(word, 1, true) then return line end end
    end
    check(probed("hunter: UnitRangedDamage="), "probe: the hunter's reads")
    MOCK.units.pet.exists = false
    setup = Sim.CurrentSetup()
    check(setup and setup.pet.source == "generated", "no pet out: the level-based stand-in")
    -- An item in the ranged slot: a bow becomes the weapon (ammunition kept).
    setup.ranged.ammo = 15
    MOCK.items[19351] = { classID = 2, subclassID = 2, equipLoc = "INVTYPE_RANGED", stats = { ITEM_MOD_AGILITY_SHORT = 20 } }
    local ok, why2 = Sim.WithItem(setup, 19351, 18)
    check(ok == nil and why2 == "weapon", "a bow whose damage the client has not shown: refused (" .. tostring(why2) .. ")")
    MOCK.items[19352] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_NECK", stats = { ITEM_MOD_AGILITY_SHORT = 20 } }
    local neck = Sim.WithItem(setup, 19352, 2)
    check(neck and neck.stats.rap > setup.stats.rap and neck.stats.rcrit > setup.stats.rcrit, "Agility moves ranged AP and crit")
    -- No ranged weapon: the hunter cannot be read.
    MOCK.equipped[18] = nil
    setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "unreadable", "no bow: ? (" .. tostring(why) .. ")")
    -- Rogue poisons from the weapon imbue (GetWeaponEnchantInfo).
    MOCK.class = "ROGUE"
    -- A dagger in hand: a rogue with no main-hand weapon is refused ("nomh").
    MOCK.items[990801] = { classID = 2, subclassID = 15, equipLoc = "INVTYPE_WEAPON", stats = {} }
    MOCK.equipped[16] = MOCK.ItemLink(990801, "Dagger")
    MOCK.lureMs, MOCK.lureEnchant = 60000, 625
    setup, why = Sim.CurrentSetup()
    check(setup and setup.poisons.mh == "e625" and setup.poisons.oh == nil, "Instant Poison read from the imbue (" .. tostring(why) .. ")")
    MOCK.lureEnchant = 263
    setup = Sim.CurrentSetup()
    check(setup and setup.poisons.mh == nil, "a fishing lure is no poison")
    MOCK.lureMs = nil
    -- Druid: Cat Form paws from the sheet; feral talents out of form refuse.
    MOCK.class = "DRUID"
    GetShapeshiftFormID = function() return 1 end
    UnitDamage = function() return 70, 80, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 1.0 end
    setup, why = Sim.CurrentSetup()
    check(setup and setup.spec == "cat" and setup.mh.kind == "paw" and setup.mh.speed == 1.0, "cat: paws (" .. tostring(why) .. ")")
    check(not setup.ambiguous and setup.sources.form == "game", "the form decides the spec")
    local D = Sim.ModelFor("DRUID")
    local probe = { talents = { savageFury = 2 }, items = {}, links = {}, stats = { ap = 100 }, sources = {} }
    local read = function(n, fn, ...) if fn == GetShapeshiftFormID then return 0 end return nil end
    local okRead, whyRead = D.ReadGame(probe, read)
    check(okRead == false and whyRead == "form", "feral talents, no form: refused (" .. tostring(whyRead) .. ")")
    check(probed("druid: GetShapeshiftFormID=1"), "probe: the druid's form")
    GetShapeshiftFormID = function() return 0 end
    setup = Sim.CurrentSetup()
    check(setup and (setup.spec == "balance" or setup.spec == "resto") and (setup.mh == nil or setup.mh.kind ~= "paw"), "caster form: a caster spec")
    -- A weapon swap in Cat Form keeps the paws on Era.
    local cat = druidSetup(Sim, "cat")
    MOCK.items[19353] = { classID = 2, subclassID = 10, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 30 } }
    local s2 = Sim.WithItem(cat, 19353, 16)
    -- The staff's damage line is unknown in the mock: refused as a weapon, or paws kept.
    check(s2 == nil or (s2.mh.kind == "paw" and s2.mh.min == cat.mh.min), "paws kept")
end
