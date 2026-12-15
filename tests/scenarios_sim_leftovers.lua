-- Simulator fixes to the class models and the engine: Forever's kept swing
-- through a Slam, two copies of one proc weapon, the mana stats in the
-- weights, the target armor table's order, the ranged skill per weapon type,
-- Battle Shout from another warrior, Demonic Sacrifice with Corruption,
-- unread mana and an unknown talent value.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return math.abs(a - b) <= (tol or 1e-9) end
local function has(list, x) for _, v in ipairs(list or {}) do if v == x then return true end end return false end
local function count(h) local n = 0 for _, v in ipairs(h or {}) do n = n + v end return n end

local function weaponTooltips(list)
    C_TooltipInfo = { GetItemByID = function(id)
        local w = list[id]
        if not w then return { lines = {} } end
        return { lines = { { leftText = w[1] .. " - " .. w[2] .. " Damage", rightText = string.format("Speed %.2f", w[3]) } } }
    end }
end

---------------------------------------------------------------------------
-- HIGH: Forever's Improved Slam (2 ranks) keeps the swing going; a main-hand
-- swing that lands during the cast must still schedule the next one.
---------------------------------------------------------------------------
scenarios.sim_left_slam_keeps_swing = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    local s = T.simSetups.warrior(Sim, "arms", "2h")
    s.mh.type = "axe"                                   -- no Sword Specialization extra swings
    check(s.talents.impSlam == 2, "the arms build has 2 ranks of Improved Slam")
    for _, haste in ipairs({ 0, 20 }) do
        s.stats.haste = haste
        local plan = Sim.Prepare(s, "ms_slam")
        check(plan.model.slam and plan.model.slam.keep, "Forever: the Slam keeps the swing")
        local dead, worst, slams = 0, 0, 0
        for i = 1, 200 do
            local _, f = Sim.Fight(s, plan, 31, i)
            local period = s.mh.speed / f.hasteMul
            -- Closed form: nothing resets the swing, so the main hand swings at
            -- 0, p, 2p, ... until the fight ends (white swings + Heroic Strikes).
            local swings = count(f.hits.white) + count(f.hits.heroicStrike)
            local want = math.floor(f.len / period) + 1
            if f.len - f.lastMH > period + 1e-6 then dead = dead + 1 end
            worst = math.max(worst, math.abs(swings - want))
            slams = slams + count(f.hits.slam)
        end
        check(slams > 0, "Slams were cast")
        check(dead == 0, string.format("haste %d %%: no fight ends with a dead main hand (%d of 200 did)", haste, dead))
        check(worst <= 1, string.format("haste %d %%: main-hand swings = floor(length / speed) + 1 (off by %d)", haste, worst))
    end
end

---------------------------------------------------------------------------
-- Two copies of one proc weapon: swapping one hand keeps the other's proc.
---------------------------------------------------------------------------
scenarios.sim_left_twin_proc_weapons = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    c.procs.i990700 = { label = "Twin Proc", kind = "damage", chance = 5, sch = 1, eff = { { 2, 0, 50, 50, 0, 0, 0, 0, 0, 0 } } }
    MOCK.items[990700] = { classID = 2, subclassID = 7, equipLoc = "INVTYPE_WEAPON", stats = {} }
    MOCK.items[990701] = { classID = 2, subclassID = 7, equipLoc = "INVTYPE_WEAPON", stats = {} }
    weaponTooltips({ [990700] = { 70, 130, 2.6 }, [990701] = { 70, 130, 2.6 } })
    local s = T.simSetups.warrior(Sim, "fury", "dw")
    s.items = { [16] = 990700, [17] = 990700 }
    s.procs = { { key = "i990700", hand = "mh" }, { key = "i990700", hand = "oh" } }
    s.mh.skillName, s.oh.skillName = nil, nil
    for _, case in ipairs({ { 16, "oh" }, { 17, "mh" } }) do
        local w = Sim.WithItem(s, 990701, case[1])
        local left = {}
        for _, p in ipairs(w and w.procs or {}) do if p.key == "i990700" then left[#left + 1] = p.hand end end
        check(#left == 1 and left[1] == case[2],
            string.format("slot %d swapped: the %s blade's proc stays (%s)", case[1], case[2], table.concat(left, ",")))
    end
    -- A non-hand slot still matches by item alone.
    c.procs.i990702 = { label = "Trinket Proc", kind = "damage", chance = 5, sch = 1, eff = { { 2, 0, 50, 50, 0, 0, 0, 0, 0, 0 } } }
    MOCK.items[990702] = { equipLoc = "INVTYPE_TRINKET", stats = {} }
    MOCK.items[990703] = { equipLoc = "INVTYPE_TRINKET", stats = {} }
    s.items[13] = 990702
    s.procs[#s.procs + 1] = { key = "i990702" }
    local t = Sim.WithItem(s, 990703, 13)
    local still = false
    for _, p in ipairs(t.procs) do if p.key == "i990702" then still = true end end
    check(not still, "a trinket's proc leaves with it")
end

---------------------------------------------------------------------------
-- Mana per 5 s moves Hunter and Enhancement DPS: it is a weight stat.
---------------------------------------------------------------------------
scenarios.sim_left_mp5_weights = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local function list(class, spec)
        local m = Sim.ModelFor(class)
        local ws = m.weightStats
        if type(ws) == "function" then ws = ws({ class = class, spec = spec }) end
        return ws
    end
    check(has(list("HUNTER", "mm"), "mp5"), "hunter weights include mp5")
    check(has(list("SHAMAN", "enh"), "mp5"), "enhancement weights include mp5")
    check(Sim.WEIGHT_STEP.mp5 ~= nil, "mp5 has a weight step")
    -- And the weight is above 0 for a hunter who runs out of mana.
    local h = T.simSetups.hunter(Sim, "mm")
    h.stats.mana, h.stats.regen, h.stats.regenCast, h.stats.mp5 = 1500, 0, 0, 0
    local r = Sim.Execute(h, { fights = 40, minFights = 40, seed = 3, weights = true, variant = "aimed_multi" })
    check(r.weights.mp5 and r.weights.mp5.w > 0, "hunter: mp5 weight " .. tostring(r.weights.mp5 and r.weights.mp5.w))
end

---------------------------------------------------------------------------
-- Target armor never falls as the level rises (60-62 on the same scale as 63).
---------------------------------------------------------------------------
scenarios.sim_left_armor_order = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local _, all = ns.Sim.ClientData()
        local a = all.armor
        local bad
        for lvl = 2, 63 do
            if not a[lvl] or not a[lvl - 1] or a[lvl] < a[lvl - 1] then bad = bad or lvl end
        end
        check(bad == nil, string.format("%d: armor non-decreasing with level (first break at %s: %s -> %s)",
            iface, tostring(bad), tostring(bad and a[bad - 1]), tostring(bad and a[bad])))
        check(a[62] < a[63], "level 62 below the boss's 63")
    end
end

---------------------------------------------------------------------------
-- A ranged swap takes the skill of the new weapon type (a Dwarf's guns).
---------------------------------------------------------------------------
scenarios.sim_left_ranged_skill_per_type = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.items[990710] = { classID = 2, subclassID = 3, equipLoc = "INVTYPE_RANGEDRIGHT", stats = {} }   -- gun
    MOCK.items[990711] = { classID = 2, subclassID = 2, equipLoc = "INVTYPE_RANGED", stats = {} }        -- bow
    MOCK.items[990712] = { classID = 2, subclassID = 3, equipLoc = "INVTYPE_RANGEDRIGHT", stats = {} }   -- another gun
    weaponTooltips({ [990710] = { 100, 180, 3.0 }, [990711] = { 100, 180, 3.0 }, [990712] = { 110, 190, 3.0 } })
    local h = T.simSetups.hunter(Sim, "mm")
    h.items[18] = 990710
    h.skill.ranged = 305
    h.sources = { skill = "game" }
    h.weaponSkills = { Guns = 305, Bows = 300 }
    local bow = Sim.WithItem(h, 990711, 18)
    check(bow and bow.skill.ranged == 300 and bow.ranged.type == "bow",
        "a bow takes the bow skill: " .. tostring(bow and bow.skill.ranged))
    local gun = Sim.WithItem(h, 990712, 18)
    check(gun and gun.skill.ranged == 305, "another gun keeps 305")
    h.weaponSkills = { Guns = 305 }
    local unknown, why = Sim.WithItem(h, 990711, 18)
    check(unknown and unknown.skill.ranged == 300 and Sim.SkillMark(unknown.gainFlags) == "unknown",
        "a bow with no known skill: counted at the maximum and marked (" .. tostring(why) .. ")")
end

---------------------------------------------------------------------------
-- Battle Shout from another warrior: the live aura's points leave the sheet,
-- for every class; unreadable -> the table's base and a note.
---------------------------------------------------------------------------
local function rogueGame()
    MOCK.class = "ROGUE"
    MOCK.units.player.level = 60
    UnitDamage = function() return 150, 220, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 2.6 end
    UnitAttackPower = function() return 1290, 0, 0 end        -- 1000 + a 5/5 warrior's shout: 290
    MOCK.items[19019] = { classID = 2, subclassID = 7, equipLoc = "INVTYPE_WEAPON", stats = { ITEM_MOD_AGILITY_SHORT = 5 } }
    MOCK.equipped[16] = MOCK.ItemLink(19019, "Sword")
end

scenarios.sim_left_battle_shout_others = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local shout = 25289
    check(Sim.ClientData().buffs[shout].ap == 232, "Battle Shout base 232")
    rogueGame()
    MOCK.units.player.buffs = { { spellId = shout, name = "Battle Shout", points = { 290 } } }
    local s, why = Sim.CurrentSetup()
    check(s, "rogue setup (" .. tostring(why) .. ")")
    check(approx(s.stats.ap, 1000), "the shout's live 290 leaves the sheet: AP " .. tostring(s and s.stats.ap))
    check(not has(s.notes, Sim.BUFF_POINTS_NOTE), "no note when the points were read")
    -- Points unreadable (an older client, a secret): the table's base, and the run says so.
    MOCK.units.player.buffs = { { spellId = shout, name = "Battle Shout" } }
    local u = Sim.CurrentSetup()
    check(approx(u.stats.ap, 1290 - 232), "unread points: the base 232 leaves: AP " .. tostring(u.stats.ap))
    check(has(u.notes, Sim.BUFF_POINTS_NOTE), "and the run notes it")
    -- The warrior's own shout still uses its own talents when the points are unread.
    MOCK.units.player.buffs = nil
end

---------------------------------------------------------------------------
-- Ruin + Demonic Sacrifice: a sacrifice + Corruption variant is offered.
---------------------------------------------------------------------------
scenarios.sim_left_ds_ruin_corruption = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local Sim = ns.Sim
        local talents = { ruin = 1, demonicSacrifice = 1, devastation = 5, bane = 5, impShadowBolt = 5, cataclysm = 5 }
        local s = T.simSetups.caster(Sim, "WARLOCK", "destruction", { talents = talents })
        local keys = {}
        for _, v in ipairs(Sim.ModelFor("WARLOCK").Variants(s)) do keys[#keys + 1] = v[1] end
        check(has(keys, "des_sac_corr") and has(keys, "des_sac"), iface .. ": variants " .. table.concat(keys, ", "))
        local a = Sim.Execute(s, { fights = 60, minFights = 60, seed = 7, variant = "des_sac" })
        local b = Sim.Execute(T.simSetups.caster(Sim, "WARLOCK", "destruction", { talents = talents }),
            { fights = 60, minFights = 60, seed = 7, variant = "des_sac_corr" })
        check(b.outcomes.corruption and b.outcomes.demonicSacrifice and b.dps > a.dps,
            string.format("%d: sacrifice + Corruption %.1f beats sacrifice alone %.1f", iface, b.dps, a.dps))
    end
end

---------------------------------------------------------------------------
-- Mana unread for a mana user: refused, never 0 or unlimited; a hand-built
-- setup without mana is labelled.
---------------------------------------------------------------------------
scenarios.sim_left_mana_unread = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    UnitDamage = function() return 30, 40, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 2.9 end
    GetSpellBonusDamage = function() return 300 end
    GetSpellCritChance = function() return 9 end
    GetManaRegen = function() return 20, 5 end
    UnitPowerType = function() return 0 end
    MOCK.units.player.level = 60
    -- A sword in hand: a paladin with no main-hand weapon is refused ("nomh").
    MOCK.items[990802] = { classID = 2, subclassID = 7, equipLoc = "INVTYPE_WEAPON", stats = {} }
    MOCK.equipped[16] = MOCK.ItemLink(990802, "Sword")
    for _, class in ipairs({ "MAGE", "PALADIN" }) do
        MOCK.class = class
        UnitPowerMax = function() return 6000 end
        local ok = Sim.CurrentSetup()
        check(ok and ok.stats.mana == 6000, class .. ": mana read")
        UnitPowerMax = function() return nil end
        local s, why = Sim.CurrentSetup()
        check(s == nil and why == "unreadable", class .. ": unread mana refuses the run (" .. tostring(why) .. ")")
    end
    -- Hand-built (planner) setups without mana: unlimited, and the result says so.
    local m = T.simSetups.caster(Sim, "MAGE", "frost", {})
    m.stats.mana = nil
    local r = Sim.Execute(m, { fights = 5, minFights = 5, seed = 1 })
    check(r.dps > 0 and has(r.notes, Sim.MANA_UNKNOWN_NOTE), "mage without mana: runs, labelled")
end

---------------------------------------------------------------------------
-- Forever Improved Seals has no value yet: "effect not counted".
---------------------------------------------------------------------------
scenarios.sim_left_forever_imp_seals = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    local s = T.simSetups.paladin(Sim, "ret")
    s.talents.impSeals, s.tv.impSeals = 3, 0
    local r = Sim.Execute(s, { fights = 5, minFights = 5, seed = 1 })
    local found = false
    for _, n in ipairs(r.notes or {}) do if n:find("Improved Seals") and n:find("effect not counted") then found = true end end
    check(found, "Forever Improved Seals at 0: noted as not counted")
    local s2 = T.simSetups.paladin(Sim, "ret")
    s2.talents.impSeals, s2.tv.impSeals = nil, nil
    local e = Sim.Execute(s2, { fights = 5, minFights = 5, seed = 1 })
    local none = true
    for _, n in ipairs(e.notes or {}) do if n:find("Improved Seals") then none = false end end
    check(none, "without the talent: no note")
end

---------------------------------------------------------------------------
-- Forever talent values from the client's curves are not confirmed in game:
-- the setup lists the ones it uses in its notes (a note, never a mark).
---------------------------------------------------------------------------
scenarios.sim_left_curve_talent_notes = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    local function line(notes)
        for _, n in ipairs(notes or {}) do if n:find("talent values from the client's curve", 1, true) then return n end end
    end
    local s = T.simSetups.paladin(Sim, "ret")
    check((s.tv.impSeals or 0) > 0, "Forever Improved Seals has its curve value: " .. tostring(s.tv.impSeals))
    local r = Sim.Execute(s, { fights = 5, minFights = 5, seed = 1 })
    local n = line(r.notes)
    check(n and n:find("Improved Seals", 1, true) and n:find("Vengeance", 1, true), "the ret paladin's note names its curve talents: " .. tostring(n))
    for _, x in ipairs(r.notes or {}) do check(not x:find("effect not counted", 1, true) or not x:find("Improved Seals", 1, true), "no 'not counted' for a valued Improved Seals") end
    -- Only values the run takes from the curve: a hand-table key (the Classic value is used: Ignite,
    -- Flurry) is not named; Fire Power's rank 3 is confirmed in game, its ranks 1-2 are not.
    local function noteOf(class, talents)
        local x = { class = class, talents = talents }
        Sim.NoteCurveTalents(x)
        return line(x.notes)
    end
    check(not noteOf("MAGE", { ignite = 5 }), "Ignite (hand table) is not named")
    check(not noteOf("SHAMAN", { flurry = 5 }), "Flurry (hand table) is not named")
    check(not noteOf("MAGE", { firePower = 3 }), "Fire Power at rank 3: confirmed, not named")
    check(tostring(noteOf("MAGE", { firePower = 2, ignite = 5 })):find("Fire Power", 1, true)
        and not tostring(noteOf("MAGE", { firePower = 2, ignite = 5 })):find("Ignite", 1, true), "Fire Power at rank 2: named, Ignite not")
    local enh = Sim.Execute(T.simSetups.shaman(Sim, "enh"), { fights = 3, minFights = 3, seed = 1 })
    local en = line(enh.notes)
    check(en and en:find("Elemental Weapons", 1, true) and not en:find("Flurry", 1, true), "enhancement: Elemental Weapons named, Flurry not: " .. tostring(en))
    -- A talent without a curve value (or not taken) is not listed.
    local s2 = T.simSetups.paladin(Sim, "ret")
    s2.talents = { sealOfCommand = 1 }
    s2.tv = { sealOfCommand = 0 }
    check(not line(Sim.Execute(s2, { fights = 3, minFights = 3, seed = 1 }).notes), "no curve talent taken: no note")
    -- Era reads its talents from rank spells: no note.
    ns = boot(11509)
    Sim = ns.Sim
    local e = Sim.Execute(T.simSetups.paladin(Sim, "ret"), { fights = 3, minFights = 3, seed = 1 })
    check(not line(e.notes), "Era: no curve note")
end

---------------------------------------------------------------------------
-- With Loot's item data (Loot.Item): an item it knows only the slot of is
-- "loading", never 0 stats; a generated row's stats and weapon damage count.
---------------------------------------------------------------------------
scenarios.sim_left_loot_item_fallback = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local rows = {
        [990720] = { id = 990720, stats = {}, effects = {}, source = "game", slot = "INVTYPE_FINGER" },
        [990721] = { id = 990721, stats = { str = 12 }, effects = {}, source = "generated", statsSource = "generated" },
        [990722] = { id = 990722, stats = { str = 5 }, effects = {}, source = "generated", statsSource = "generated",
            damage = { min = 100, max = 150 }, speed = 2.5 },
    }
    ns.Loot = ns.Loot or {}
    local old = ns.Loot.Item
    ns.Loot.Item = function(id) return rows[id] end
    GetItemStats = function() return nil end
    if C_Item then C_Item.GetItemStats = nil end
    local s, why = Sim.ItemStats(990720)
    check(s == nil and why == "loading", "slot only: loading (" .. tostring(why) .. ")")
    local g = Sim.ItemStats(990721)
    check(g and g.str == 12, "generated row: +12 Strength")
    local w = Sim.ItemStats(990722)
    check(w and w.weapon and w.weapon.min == 100 and w.weapon.max == 150 and w.weapon.speed == 2.5,
        "generated weapon damage: " .. tostring(w and w.weapon and w.weapon.min))
    ns.Loot.Item = old
end
