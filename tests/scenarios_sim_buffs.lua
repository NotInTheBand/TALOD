-- Buff switches (SimBuffs.lua): consumables, world buffs, party buffs and
-- target debuffs on a simulation, the presets, the game's stacking rules and
-- what they cost per fight. Closed forms use a small test model (one spell
-- every 2 s that always lands, never crits and is never resisted) so each
-- switch's number can be checked exactly.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return math.abs(a - b) <= (tol or 1e-9) end

-- A test model: a school spell every 2 s (always lands: spell hit 100),
-- a DoT tick of 50 every 3 s on its own key, mana spent per cast.
local BOLT_BASE, BOLT_COEF, BOLT_EVERY, TICK = 100, 1, 2.0, 50
local function boltModel(Sim)
    return Sim.RegisterModel({
        class = "TESTBUFF", version = 1, specs = { b = "Bolt" },
        Spec = function() return "b" end,
        Variants = function() return { { "b", "bolt" } } end,
        Start = function(f)
            f.spellHit = 100
            local school = f.setup.boltSchool or 3
            local function Cast(ff, tm)
                Sim.SpellHit(ff, "bolt", school, BOLT_BASE, BOLT_COEF, { binary = true, noCrit = true })
                ff.mana = ff.mana - (ff.setup.boltCost or 0)
                Sim.At(tm, ff.t + BOLT_EVERY)
            end
            local function Tick(ff, tm)
                Sim.Deal(ff, "boltDot", TICK)
                Sim.At(tm, ff.t + 3)
            end
            Sim.At(Sim.Timer(f, Cast), 0)
            Sim.At(Sim.Timer(f, Tick), 0)
        end,
        Act = function() end,
        weightStats = { "sp" },
    })
end

local function boltSetup(Sim, fields)
    local s = {
        class = "TESTBUFF", level = 60, spec = "b", model = Sim.ModelFor("TESTBUFF"),
        classStats = { apPerStr = 2, apPerAgi = 1, agiPerCrit60 = 20, manaPerInt = 15, intPerCrit60 = 60 },
        stats = { ap = 1000, crit = 10, hit = 0, str = 200, agi = 100, sta = 100, int = 200, spi = 100, sp = 300,
            spell = { [2] = 300, [3] = 300, [4] = 300, [5] = 300, [6] = 300, [7] = 300 }, scrit = 5, mana = 5000,
            regen = 10, regenCast = 2 },
        spells = { boltDot = { school = 8 } },     -- Nature (school mask 8)
        target = { level = 60 }, length = 180, items = {},
    }
    s.agiPerCrit, s.intPerCrit = 20, 60
    for k, v in pairs(fields or {}) do s[k] = v end
    return Sim.BuildSetup(s)
end

-- Per-cast damage of the bolt in one fight.
local function perCast(Sim, setup, key)
    local plan = Sim.Prepare(setup, "b")
    local _, f = Sim.Fight(setup, plan, 1, 1)
    local h = f.hits[key or "bolt"]
    return f.dmg[key or "bolt"] / h[Sim.HIT], f
end

local function custom(keys)
    local on = {}
    for _, k in ipairs(keys) do on[k] = true end
    return { preset = "custom", on = on }
end

local function sw(Sim, key) return Sim.Buffs.Switch(key) end

-- 1: the switches' numbers come from each client's spell tables.
local function dataCheck(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        check(Sim.Buffs ~= nil, "SimBuffs loaded")
        local era = iface == 11509
        local list = Sim.Buffs.Switches()
        check(#list >= 70, #list .. " switches listed")
        for _, s in ipairs(list) do
            if s.key == "curseShadow" and not era then
                check(not s.available, "Forever has no separate Curse of Shadow")
            else
                check(s.available, iface .. " " .. s.key .. ": on this client")
            end
        end
        check(sw(Sim, "battleShout").m.ap == (era and 232 or 139), "Battle Shout attack power from the client")
        check(sw(Sim, "might").m.ap == (era and 185 or 133), "Blessing of Might attack power from the client")
        check(sw(Sim, "kings").m.pct == 10, "Kings: +10 % stats")
        check(sw(Sim, "sunderArmor").m.armor == 450 and sw(Sim, "sunderArmor").stacks == 5, "Sunder: 450 armor x 5 stacks")
        check(sw(Sim, "exposeArmor").m.armor == (era and 1700 or 2250), "Expose Armor at 5 combo points")
        check(sw(Sim, "potionMightyRage").cd == 120000 and sw(Sim, "potionMightyRage").cat == 4, "potion cooldown 2 min, shared")
        check(sw(Sim, "rallyingCry").id == (era and 22888 or 1304452), "Forever's own world buff spell")
        check(sw(Sim, "windfuryTotem").m.proc.chance == 20, "Windfury Totem: 20 % from the enchant table")
        check(Sim.Buffs.Rule() == (era and "groups" or "slots"), "elixir rule per client")
        for _, p in ipairs(Sim.Buffs.PRESETS) do check(Sim.Buffs.PRESET_LABELS[p], p .. ": labelled") end
    end
end
scenarios.sim_buffs_data_era = function() dataCheck(11509)() end
scenarios.sim_buffs_data_forever = function() dataCheck(16001)() end

-- 2: flat attack power; Blessing of Might and Battle Shout both stack.
scenarios.sim_buffs_flat_ap = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local base = T.simSetups.rogue(Sim, "combat", "sword")
    local mul = base.model.StatMods and base.model.StatMods(base, "ap") or 1
    local s = Sim.Buffs.Apply(T.simSetups.rogue(Sim, "combat", "sword"), custom({ "might", "battleShout" }))
    check(#s.mods.active == 2, "Might and Battle Shout both apply")
    check(approx(s.stats.ap - base.stats.ap, (185 + 232) * mul),
        string.format("attack power +%.2f, closed form (185 + 232) x %.2f", s.stats.ap - base.stats.ap, mul))
    -- A warrior's own shout is in its rotation: the switch adds nothing.
    local w = Sim.Buffs.Apply(T.simSetups.warrior(Sim, "fury", "dw"), custom({ "battleShout", "might" }))
    check(w.mods.dropped.battleShout == "own" and #w.mods.active == 1, "warrior: Battle Shout is your own")
    -- And it moves DPS up.
    local a = Sim.Execute(T.simSetups.rogue(Sim, "combat", "sword"), { fights = 20, minFights = 20, seed = 3, variant = "snd_evisc" })
    local b = Sim.Execute(Sim.Buffs.Apply(T.simSetups.rogue(Sim, "combat", "sword"), custom({ "might" })),
        { fights = 20, minFights = 20, seed = 3, variant = "snd_evisc" })
    check(b.dps > a.dps, string.format("Might raises DPS: %.1f -> %.1f", a.dps, b.dps))
end

-- 3: percent stats (Kings) on the whole sheet, Mark of the Wild first, and on
-- every later point (an item's Strength).
scenarios.sim_buffs_kings_percent = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    Sim.RegisterModel = Sim.RegisterModel
    boltModel(Sim)
    local s = Sim.Buffs.Apply(boltSetup(Sim), custom({ "kings", "markOfTheWild" }))
    local st = s.stats
    check(approx(st.str, (200 + 12) * 1.1), string.format("Strength %.2f = (200 + 12) x 1.1", st.str))
    check(approx(st.agi, (100 + 12) * 1.1), "Agility (100 + 12) x 1.1")
    check(approx(st.ap, 1000 + (st.str - 200) * 2 + (st.agi - 100) * 1), "attack power from the Strength and Agility")
    check(approx(st.crit, 10 + (st.agi - 100) / 20), "crit from the Agility")
    check(approx(st.mana, 5000 + (st.int - 200) * 15), "mana from the Intellect")
    local before = st.str
    Sim.AddStat(s, "str", 20)
    check(approx(st.str - before, 22), "an item's +20 Strength lands as 22 with Kings")
    -- Spirit of Zandalar and Kings multiply.
    local z = Sim.Buffs.Apply(boltSetup(Sim), custom({ "kings", "spiritOfZandalar" }))
    check(approx(z.stats.str, 200 * 1.1 * 1.15), "Kings x Spirit of Zandalar")
end

-- 4: spell power, school spell power, spell crit; the closed form per cast.
scenarios.sim_buffs_spell_power = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    boltModel(Sim)
    local plain = perCast(Sim, boltSetup(Sim))
    check(approx(plain, BOLT_BASE + BOLT_COEF * 300), "no switches: base + coef x 300")
    local s = Sim.Buffs.Apply(boltSetup(Sim), custom({ "flaskSupremePower", "elixirFirepower", "songflower", "moonkinAura" }))
    check(approx(s.stats.sp, 300 + 150) and approx(s.stats.spell[3], 300 + 150 + 40) and approx(s.stats.spell[6], 450),
        "Supreme Power +150 every school, Greater Firepower +40 Fire only")
    -- Songflower's +15 Intellect adds 15 / 60 spell crit too.
    check(approx(s.stats.scrit, 5 + 5 + 3 + 15 / 60), "spell crit: Songflower 5 + Moonkin Aura 3 + its Intellect")
    check(approx(perCast(Sim, s), BOLT_BASE + BOLT_COEF * 490), "per Fire cast: base + coef x 490")
end

-- 5: crit % (melee) from world and party buffs.
scenarios.sim_buffs_crit = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    boltModel(Sim)
    local s = Sim.Buffs.Apply(boltSetup(Sim), custom({ "rallyingCry", "leaderOfThePack", "songflower" }))
    -- Songflower's +15 Agility adds 15 / 20 crit too.
    check(approx(s.stats.crit, 10 + 5 + 3 + 5 + 15 / 20), string.format("crit %.3f = 10 + 5 + 3 + 5 + 0.75", s.stats.crit))
    check(approx(s.stats.scrit, 5 + 10 + 5 + 15 / 60), "spell crit: Rallying Cry 10 + Songflower 5 + its Intellect")
end

-- 6: armor from Sunder, Faerie Fire and Curse of Recklessness on physical
-- damage; Expose Armor does not stack with Sunder; never below 0.
local function armorCheck(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        local era = iface == 11509
        local base = T.simSetups.warrior(Sim, "arms", "2h")
        local armor = base.target.armor
        local s = Sim.Buffs.Apply(T.simSetups.warrior(Sim, "arms", "2h"), custom({ "sunderArmor", "faerieFire", "curseRecklessness", "exposeArmor" }))
        local cut = 450 * 5 + 505 + (era and 640 or 505)
        check(s.mods.dropped.exposeArmor == "stack", "Expose Armor and Sunder Armor do not stack")
        check(approx(s.armorPen, cut), string.format("armor taken off %d = %d", s.armorPen, cut))
        local plan = Sim.Prepare(s, "ms_ww")
        check(approx(plan.armorReduction, Sim.ArmorReduction(math.max(0, armor - cut), 60)), "reduction on the remaining armor")
        -- Physical damage per point: the armor multiplier from the closed form.
        local f = { physMul = 1, armorMul = 1 - plan.armorReduction }
        check(approx(Sim.Mitigate(f, 1000), 1000 * (1 - Sim.ArmorReduction(armor - cut, 60))), "a hit after armor")
        -- A low-armor target: never below 0 armor.
        local low = T.simSetups.warrior(Sim, "arms", "2h")
        low.target.armor = 1000
        Sim.Buffs.Apply(low, custom({ "sunderArmor", "faerieFire", "curseRecklessness" }))
        check(Sim.Prepare(low, "ms_ww").armorReduction == 0, "armor stops at 0")
        local a = Sim.Execute(T.simSetups.warrior(Sim, "arms", "2h"), { fights = 20, minFights = 20, seed = 2, variant = "ms_ww" })
        local b = Sim.Execute(s, { fights = 20, minFights = 20, seed = 2, variant = "ms_ww" })
        check(b.dps > a.dps * 1.05, string.format("armor debuffs raise DPS: %.1f -> %.1f", a.dps, b.dps))
    end
end
scenarios.sim_buffs_armor_era = function() armorCheck(11509)() end
scenarios.sim_buffs_armor_forever = function() armorCheck(16001)() end

-- 7: Curse of the Elements +10 % on Fire and Frost (DoT ticks too), not on
-- Nature; Shadow Weaving per stack; Darkmoon damage on everything; Judgement
-- of the Crusader flat on Holy.
scenarios.sim_buffs_school_debuffs = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    boltModel(Sim)
    local hit = BOLT_BASE + BOLT_COEF * 300
    local s = Sim.Buffs.Apply(boltSetup(Sim), custom({ "curseElements" }))
    local fire, f = perCast(Sim, s)
    check(approx(fire, hit * 1.1), string.format("Fire bolt %.2f = %.2f x 1.1", fire, hit))
    check(approx(f.dmg.boltDot / f.hits.boltDot[Sim.HIT], TICK), "Nature DoT tick: no Curse of the Elements")
    local frost = perCast(Sim, Sim.Buffs.Apply(boltSetup(Sim, { boltSchool = 5 }), custom({ "curseElements" })))
    check(approx(frost, hit * 1.1), "Frost bolt x 1.1")
    local nature = perCast(Sim, Sim.Buffs.Apply(boltSetup(Sim, { boltSchool = 4 }), custom({ "curseElements" })))
    check(approx(nature, hit), "Nature bolt unchanged")
    -- Curse of Shadow on a Shadow DoT's ticks (Sim.Deal by the spell's school).
    local cs = Sim.Buffs.Apply(boltSetup(Sim, { spells = { boltDot = { school = 32 } } }), custom({ "curseShadow" }))
    local _, g = perCast(Sim, cs)
    check(approx(g.dmg.boltDot / g.hits.boltDot[Sim.HIT], TICK * 1.1), "Shadow DoT tick x 1.1 (Curse of Shadow)")
    -- Shadow Weaving: 3 % per stack, the switch at full stacks (5).
    local stacks = Sim.Buffs.Switch("shadowWeaving").stacks
    local sh = perCast(Sim, Sim.Buffs.Apply(boltSetup(Sim, { boltSchool = 6 }), custom({ "shadowWeaving", "curseShadow" })))
    check(approx(sh, hit * (1 + 0.03 * stacks) * 1.1), string.format("Shadow: x (1 + 3 %% x %d) x 1.1 = %.2f", stacks, sh))
    -- Darkmoon Faire: +10 % to every school.
    local dmf = perCast(Sim, Sim.Buffs.Apply(boltSetup(Sim, { boltSchool = 4 }), custom({ "dmfDamage" })))
    check(approx(dmf, hit * 1.1), "Sayge's Dark Fortune of Damage x 1.1")
    -- Judgement of the Crusader: +140 Holy per hit, before the multipliers.
    local holy = perCast(Sim, Sim.Buffs.Apply(boltSetup(Sim, { boltSchool = 2 }), custom({ "judgementCrusader", "dmfDamage" })))
    check(approx(holy, (hit + 140) * 1.1), "Holy: (hit + 140) x 1.1")
    -- Resistances never go below 0.
    check((s.target.resist[3] or 0) == 0, "Fire resistance stays at 0")
end

-- 8: a priest's own Shadow Weaving and a mage's own Improved Scorch: another
-- player's full stacks go to the model; on Forever only the caster's own counts.
local function ownStacks(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        local pr = Sim.Buffs.Apply(T.simSetups.caster(Sim, "PRIEST", "shadow"), custom({ "shadowWeaving" }))
        if iface == 11509 then
            check(pr.extStacks and pr.extStacks.shadowWeaving == 5, "the priest's model gets 5 stacks")
            local plan = Sim.Prepare(pr, "sh_full")
            local _, f = Sim.Fight(pr, plan, 1, 1)
            check(f.swStacks == 5 and approx(f.smul[6], 1 + 5 * plan.model.sw.pct / 100), "full stacks all fight")
            local mg = Sim.Buffs.Apply(T.simSetups.caster(Sim, "MAGE", "fire"), custom({ "improvedScorch" }))
            check(mg.extStacks and mg.extStacks.improvedScorch == 5, "the mage's model gets 5 stacks")
            local a = Sim.Execute(T.simSetups.caster(Sim, "MAGE", "fire"), { fights = 20, minFights = 20, seed = 4, variant = "fire_scorch" })
            local b = Sim.Execute(mg, { fights = 20, minFights = 20, seed = 4, variant = "fire_scorch" })
            check(b.dps > a.dps and (b.outcomes.scorch == nil or b.outcomes.scorch.n < (a.outcomes.scorch and a.outcomes.scorch.n or 0)),
                string.format("full stacks from the pull: fewer Scorches, more DPS (%.1f -> %.1f)", a.dps, b.dps))
        else
            check(pr.mods.dropped.shadowWeaving == "ownOnly" and not pr.extStacks, "Forever: only the caster's own damage")
        end
    end
end
scenarios.sim_buffs_own_stacks_era = function() ownStacks(11509)() end
scenarios.sim_buffs_own_stacks_forever = function() ownStacks(16001)() end

-- 9: a potion with a cooldown over the fight: used at the pull and each time
-- its cooldown is over, its Strength only while it lasts.
scenarios.sim_buffs_potion_cooldown = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    boltModel(Sim)
    for _, len in ipairs({ 60, 180, 300 }) do
        local s = Sim.Buffs.Apply(boltSetup(Sim, { class = "WARRIOR", length = len }), custom({ "potionMightyRage", "jujuFlurry" }))
        check(#s.mods.active == 2, "rage potion and Juju Flurry apply")
        local plan = Sim.Prepare(s, "b")
        local pot, juju = plan.uses[1], plan.uses[2]
        check(pot.key == "potionMightyRage" and pot.cd == 120 and pot.dur == 20, "2 min cooldown, 20 s")
        check(approx(pot.ap, 60 * 2), "+60 Strength = +120 attack power for this class")
        check(juju.cd == 60 and juju.dur == 20 and approx(juju.haste, 1.03), "Juju Flurry: 3 % haste, 20 s, 1 min")
        for i = 1, 6 do
            local _, f = Sim.Fight(s, plan, 7, i)
            local function uses(cd) return math.floor((f.len - 1e-9) / cd) + 1 end
            check(f.hits.potionMightyRage[Sim.HIT] == uses(120),
                string.format("%d s fight (%.1f): %d potions, closed form %d", len, f.len, f.hits.potionMightyRage[Sim.HIT], uses(120)))
            check(f.hits.jujuFlurry[Sim.HIT] == uses(60), "Juju Flurry on its cooldown")
            -- Whatever is up at the end: the attack power and haste are the base plus what still runs.
            local upAp = 0
            if f.len - math.floor((f.len - 1e-9) / 120) * 120 < 20 then upAp = pot.ap end
            check(approx(f.ap, s.stats.ap + upAp), "attack power back to the sheet once the potion ends")
        end
    end
    -- Mana: a potion when the missing mana covers the most it restores, then its cooldown.
    local m = Sim.Buffs.Apply(boltSetup(Sim, { boltCost = 300 }), custom({ "potionMajorMana", "runeDemonic" }))
    local plan = Sim.Prepare(m, "b")
    local _, f = Sim.Fight(m, plan, 1, 1)
    check(f.hits.potionMajorMana and f.hits.potionMajorMana[Sim.HIT] >= 1 and f.hits.runeDemonic[Sim.HIT] >= 1,
        "mana potion and rune used (separate cooldowns)")
    check(f.mana <= m.stats.mana, "never above your mana")
    -- Rage items only for rage, mana items only for mana.
    local w = Sim.Buffs.Apply(boltSetup(Sim, { class = "MAGE" }), custom({ "potionMightyRage" }))
    check(w.mods.dropped.potionMightyRage == "power", "no rage: the rage potion does not apply")
    local both = Sim.Buffs.Apply(boltSetup(Sim, { class = "WARRIOR" }), custom({ "potionMightyRage", "potionMajorMana" }))
    check(#both.mods.active == 1, "one potion cooldown: one potion switch")
end

-- 10: presets: labelled in results and in the fingerprint; "none" is today.
scenarios.sim_buffs_presets = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    MOCK.units.player.faction = "Horde"
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    MOCK.items[19019] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(19019, "Big Sword")
    local plain = Sim.CurrentSetup()
    check(plain and plain.mods == nil, "no options: no switches")
    local prints = { [plain.fp] = "none" }
    for _, mods in ipairs({ "none", { preset = "none" } }) do
        local s = Sim.CurrentSetup({ mods = mods })
        check(s.fp == plain.fp and s.mods == nil and s.stats.ap == plain.stats.ap, "none: the same setup and fingerprint as before")
    end
    for _, p in ipairs({ "current", "raid", "custom" }) do
        local s = Sim.CurrentSetup({ mods = p == "custom" and custom({ "might" }) or p })
        check(s and s.mods and s.mods.preset == p and s.mods.label == Sim.Buffs.PRESET_LABELS[p], p .. ": labelled")
        check(prints[s.fp] == nil, p .. ": its own fingerprint")
        prints[s.fp] = p
        local res = Sim.Execute(s, { fights = 8, minFights = 8, seed = 1 })
        check(res.preset == p and res.presetLabel == Sim.Buffs.PRESET_LABELS[p], p .. ": the result names its preset")
        res.gains = { { item = 19019, slot = 16, pct = 1, err = 0.1, dps = 3 } }
        res.weights = { ap = { w = 0.3, err = 0.01 } }
        Sim.Save(res)
        check(Sim.LastRun(s.fp, res.model).preset == p, p .. ": saved with the run")
        check(Sim.Gain(19019, 16, s.fp, res.model).preset == p and Sim.Weights(s.fp, res.model).preset == p,
            p .. ": gains and weights name it")
    end
    local r = Sim.CurrentSetup({ mods = "raid" })
    check(r.mods.dropped.battleShout == "own" and r.mods.dropped.kings == "faction", "raid: your own shout; Horde: no blessings")
    local active = {}
    for _, k in ipairs(r.mods.active) do active[k] = true end
    check(active.windfuryTotem and active.strengthOfEarth and active.sunderArmor and active.elixirMongoose, "raid: a melee raid set")
    check(r.stats.ap > plain.stats.ap, "raid ready: more attack power")
    -- The fingerprint cache keeps one print per preset.
    Sim.Invalidate()
    check(Sim.Fingerprint() == plain.fp and Sim.Fingerprint({ mods = "raid" }) == r.fp, "Fingerprint per preset")
    -- "current" keeps the sheet and says so.
    MOCK.units.player.buffs = { { spellId = 25291, name = "Blessing of Might" } }
    local cur = Sim.CurrentSetup({ mods = "current" })
    local none = Sim.CurrentSetup()
    check(cur.buffs.label == "with your current buffs" and cur.stats.ap - none.stats.ap == 185, "current: Might stays on the sheet")
    MOCK.units.player.buffs = nil
end

-- 11: "None" gives today's numbers exactly (setups from the per-class builders).
scenarios.sim_buffs_none_is_today = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    for _, case in ipairs({ { "warrior", "fury", "dw", "bt_ww_40" }, { "caster", "MAGE", "fire" }, { "rogue", "combat", "sword" } }) do
        local function make() return T.simSetups[case[1]](Sim, case[2], case[3]) end
        local a = Sim.Execute(make(), { fights = 15, minFights = 15, seed = 9 })
        local s = Sim.Buffs.Apply(make(), "none")
        check(s.mods == nil, "none: no mods")
        local b = Sim.Execute(s, { fights = 15, minFights = 15, seed = 9 })
        check(a.dps == b.dps and b.preset == "none", case[1] .. ": the same DPS exactly (" .. a.dps .. ")")
        local c = Sim.Buffs.Apply(make(), custom({}))
        local d = Sim.Execute(c, { fights = 15, minFights = 15, seed = 9 })
        check(a.dps == d.dps, case[1] .. ": custom with nothing on: the same DPS")
    end
end

-- 12: the elixir rule: one battle and one guardian elixir (Forever), Era's
-- effect groups; one flask, one food, one Darkmoon fortune.
scenarios.sim_buffs_elixir_rule = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    boltModel(Sim)
    local s = Sim.Buffs.Apply(boltSetup(Sim), custom({ "elixirMongoose", "elixirGiants", "elixirGreaterIntellect", "elixirMageblood",
        "flaskSupremePower", "flaskTitans", "foodDumplings", "foodSquid" }))
    local d = s.mods.dropped
    check(d.elixirGiants == "stack" and d.elixirMageblood == "stack", "Forever: a second battle / guardian elixir does not apply")
    check(d.flaskTitans == "stack" and d.foodSquid == "stack", "one flask, one Well Fed")
    check(#s.mods.active == 4, "Mongoose, Greater Intellect, Supreme Power, Dumplings")
    ns = boot(11509)
    Sim = ns.Sim
    boltModel(Sim)
    local e = Sim.Buffs.Apply(boltSetup(Sim), custom({ "elixirMongoose", "elixirGiants", "elixirGreaterAgility", "jujuPower",
        "elixirGreaterArcane", "elixirArcane", "elixirFirepower" }))
    d = e.mods.dropped
    check(not d.elixirMongoose and not d.elixirGiants and not d.elixirGreaterArcane and not d.elixirFirepower,
        "Era: different effects stack")
    check(d.elixirGreaterAgility == "stack" and d.jujuPower == "stack" and d.elixirArcane == "stack",
        "Era: the same effect does not (Agility, Strength, spell power)")
end

-- 13: Windfury Totem takes the main hand: a rogue's main-hand poison and a
-- main-hand stone go; the off hand keeps its own.
scenarios.sim_buffs_windfury_vs_poison = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    local function rogue()
        local r = T.simSetups.rogue(Sim, "combat", "sword")
        r.tempEnchants = { mh = tonumber(r.poisons.mh:sub(2)), oh = tonumber(r.poisons.oh:sub(2)) }
        return r
    end
    local only = Sim.Buffs.Apply(rogue(), custom({ "windfuryTotem" }))
    check(only.poisons.mh == nil and only.poisons.oh ~= nil, "the main-hand poison is replaced, the off hand keeps its own")
    check(only.tempEnchants.mh == 564, "the main hand carries the totem's enchant")
    local r = Sim.Buffs.Apply(rogue(), custom({ "windfuryTotem", "stoneElementalMH", "stoneElementalOH" }))
    check(r.poisons.mh == nil and r.poisons.oh == nil and r.tempEnchants.mh == 564, "stones too: the totem keeps the main hand")
    check(r.mods.dropped.stoneElementalMH == "stack" and r.tempEnchants.oh == c.switches.stoneElementalOH.m.enchant,
        "no stone on the main hand; the off-hand stone replaces the off-hand poison")
    local plan = Sim.Prepare(r, "snd_evisc")
    local wf
    for _, p in ipairs(plan.procs) do if p.key == "windfuryTotem" then wf = p end end
    check(wf and wf.hand == "mh" and wf.chance == 20 and wf.ap == 315, "proc: main hand, 20 %, +315 attack power")
    local res = Sim.Execute(r, { fights = 20, minFights = 20, seed = 5, variant = "snd_evisc" })
    check(res.outcomes.windfuryTotem and res.outcomes.windfuryTotem.n > 0, "Windfury swings happen")
    check(res.outcomes.instantPoison == nil or res.outcomes.instantPoison.n == 0 or r.poisons.oh == nil, "poison only where it stays")
    -- A shaman's own main-hand imbue gives way too.
    local sh = T.simSetups.shaman(Sim, "enh")
    sh.tempEnchants = sh.tempEnchants or {}
    sh.tempEnchants.mh = 563
    Sim.Buffs.Apply(sh, custom({ "windfuryTotem" }))
    check(sh.tempEnchants.mh == 564, "the shaman's main hand carries the totem's enchant")
    -- A stone's damage follows a new weapon in that hand (WithItem).
    local w = Sim.Buffs.Apply(T.simSetups.warrior(Sim, "arms", "2h"), custom({ "stoneDenseMH" }))
    check(w.mh.modDmg == 8, "Dense Sharpening Stone: +8 on the sword")
end

-- 14: a consumable you have now leaves your sheet under "None" (it was a
-- "with your current buffs" label before the switches knew it).
scenarios.sim_buffs_subtract_consumable = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    -- A sword in hand: a warrior with no main-hand weapon is refused ("nomh").
    MOCK.items[990803] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    MOCK.equipped[16] = MOCK.ItemLink(990803, "Sword")
    local plain = Sim.CurrentSetup()
    MOCK.units.player.buffs = { { spellId = 17538, name = "Elixir of the Mongoose" } }
    local s = Sim.CurrentSetup()
    check(s.buffs.label == nil and s.buffs.subtracted[1] == 17538, "Mongoose named and taken off")
    check(approx(plain.stats.agi - s.stats.agi, 25) and approx(plain.stats.crit - s.stats.crit, 2 + 25 / s.agiPerCrit),
        "its Agility and crit leave the sheet")
    MOCK.units.player.buffs = nil
end

-- 15: the cost of a fight with every switch on, every class / spec / variant.
-- TALOD_SIM_COST=1 prints the table.
local function costAll(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        local all = {}
        for _, s in ipairs(Sim.Buffs.Switches()) do all[#all + 1] = s.key end
        local mods = custom(all)
        local S = T.simSetups
        local cases = {
            { "WARRIOR", "fury dw", function() return S.warrior(Sim, "fury", "dw") end },
            { "WARRIOR", "arms 2h", function() return S.warrior(Sim, "arms", "2h") end },
            { "ROGUE", "combat", function() return S.rogue(Sim, "combat", "sword") end },
            { "HUNTER", "mm", function() return S.hunter(Sim, "mm") end },
            { "DRUID", "cat", function() return S.druid(Sim, "cat") end },
            { "MAGE", "fire", function() return S.caster(Sim, "MAGE", "fire") end },
            { "WARLOCK", "affliction", function() return S.caster(Sim, "WARLOCK", "affliction") end },
            { "PRIEST", "shadow", function() return S.caster(Sim, "PRIEST", "shadow") end },
            { "PALADIN", "ret", function() return S.paladin(Sim, "ret") end },
            { "SHAMAN", "enh", function() return S.shaman(Sim, "enh") end },
            { "SHAMAN", "ele", function() return S.shaman(Sim, "ele") end },
        }
        local report = { string.format("sim cost per 180 s fight, every switch on (%s):", iface == 11509 and "Era" or "Forever") }
        for _, case in ipairs(cases) do
            for _, v in ipairs(case[3]().model.Variants(case[3]())) do
                local function cost(setup)
                    local plan = Sim.Prepare(setup, v[1])
                    local fights, events, t0 = 20, 0, os.clock()
                    for i = 1, fights do
                        local _, f = Sim.Fight(setup, plan, 1, i)
                        events = events + f.n
                    end
                    return (os.clock() - t0) * 1000 / fights, events / fights
                end
                local ms0, ev0 = cost(case[3]())
                local s = Sim.Buffs.Apply(case[3](), mods)
                local ms, ev = cost(s)
                local res = Sim.Execute(s, { fights = 6, minFights = 6, seed = 2, variant = v[1] })
                check(res and res.dps > 0, case[1] .. " " .. case[2] .. " " .. v[1] .. ": runs with every switch")
                local line = string.format("%-8s %-11s %-15s %.2f ms (%.2f without), %d events (%d)", case[1], case[2], v[1], ms, ms0, ev, ev0)
                report[#report + 1] = line
                -- A soft target (a machine-speed figure): printed, never asserted; the frame rule is gated elsewhere.
                if ms >= 8 then print("soft target: " .. line .. " (8 ms a fight)") end
            end
        end
        if os.getenv and os.getenv("TALOD_SIM_COST") then
            for _, line in ipairs(report) do io.write(line, "\n") end
        end
    end
end
scenarios.sim_buffs_cost_all_era = function() costAll(11509)() end
scenarios.sim_buffs_cost_all_forever = function() costAll(16001)() end
