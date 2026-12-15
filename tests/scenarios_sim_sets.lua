-- Every modifier a character can have (SimSets.lua and its engine hooks):
-- item set bonuses (stats, procs, ability damage, "effect not counted"),
-- a swap that breaks or completes a bonus and says so, weapon enchant procs
-- (Crusader's procs per minute, Lifestealing's school), racial cooldowns
-- (Berserking, Blood Fury) with their uptime in closed form, racial stat
-- multipliers and weapon skills counted once (the game's numbers already hold
-- them), and the cost of a fight with everything on.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return math.abs(a - b) <= tol end
local function has(list, x) for _, v in ipairs(list or {}) do if v == x then return true end end return false end

-- A bare model: one weapon swinging (haste moves the swing timer); it tracks
-- how long the racials' haste and attack power were up, exactly (Act runs
-- after every event, the state only changes at events).
local function setsModel(Sim)
    local function Swing(f, tm)
        Sim.WhiteSwing(f, "mh")
        Sim.At(tm, f.t + f.setup.mh.speed / f.hasteMul)
    end
    local function Track(f)
        local dt = f.t - f.lastT
        if f.wasHaste then f.upHaste = f.upHaste + dt end
        if f.wasAp then f.upAp = f.upAp + dt end
        f.lastT = f.t
        f.wasHaste = f.hasteMul > 1.0000001
        f.wasAp = f.ap > f.baseAp + 1e-9
        if f.ap > f.maxAp then f.maxAp = f.ap end
    end
    return Sim.RegisterModel({
        class = "TESTSETS", version = 1, specs = { w = "White" },
        Spec = function() return "w" end,
        Variants = function() return { { "w", "white only" } } end,
        Start = function(f)
            f.upHaste, f.upAp, f.lastT, f.wasHaste, f.wasAp = 0, 0, 0, false, false
            f.baseAp, f.maxAp = f.ap, f.ap
            Sim.At(Sim.Timer(f, Swing), f.setup.mh.speed)
        end,
        Act = Track,
        Finish = Track,
        weightStats = { "ap" },
    })
end

local function setsSetup(Sim, fields)
    local s = {
        class = "TESTSETS", level = 60, spec = "w", model = Sim.ModelFor("TESTSETS"),
        classStats = { apPerStr = 2, apPerAgi = 0, agiPerCrit60 = 20 },
        stats = { ap = 1000, crit = 10, hit = 0, str = 200, apBase = 600 },
        mh = { min = 100, max = 200, speed = 2.6, kind = "2h", type = "sword" },
        target = { level = 60 }, length = 180, items = {}, procs = {},
    }
    for k, v in pairs(fields or {}) do s[k] = v end
    return Sim.BuildSetup(s)
end

-- Rebuilds the set / racial part of a setup the class builders made.
local function rebuild(ns, s)
    s.setsBuilt, s.setCounts = nil, nil
    ns.SimSets.Extra.Build(s)
    return s
end

-- A test set: 3 pieces +50 attack power, 4 pieces an effect the simulator
-- cannot model; a two-piece proc set (10 % on a melee hit, 100 Fire damage).
local function testSets(ns)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    c.sets[990001] = { n = "Test Set", b = "3:990011:stat:ap=50;4:990012:nc:proc" }
    c.sets[990002] = { n = "Proc Set", b = "2:990021:proc" }
    c.setItems = c.setItems .. "9101:990001,9102:990001,9103:990001,9104:990001,9111:990002,9112:990002,"
    c.procs.s990021 = { label = "Test Proc", kind = "damage", chance = 10, sch = 3, eff = { { 2, 0, 100, 100, 0, 0, 0, 0, 0, 0 } } }
    for _, id in ipairs({ 9101, 9102, 9103, 9104, 9111, 9112, 9200 }) do
        MOCK.items[id] = { equipLoc = "INVTYPE_CHEST", stats = {} }
    end
    ns.SimSets.ResetCache()
end

---------------------------------------------------------------------------
-- Set bonuses
---------------------------------------------------------------------------
-- A stat bonus in closed form: the third piece adds +50 attack power (and
-- nothing else), the fight equals the same setup with +50 AP typed in.
local function statBonus(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        setsModel(Sim)
        testSets(ns)
        local two = setsSetup(Sim, { items = { [1] = 9101, [3] = 9102, [5] = 9200 } })
        check(two.setCounts[990001] == 2, "two pieces worn: " .. tostring(two.setCounts[990001]))
        local three = Sim.WithItem(two, 9103, 5)
        check(three and approx(three.stats.ap - two.stats.ap, 50, 1e-9),
            string.format("the third piece: +50 attack power (%s)", three and (three.stats.ap - two.stats.ap)))
        check(three.gainFlags == "c3" and has(three.gainNotes, "completes your 3-piece Test Set bonus"),
            "the swap says it completes the 3-piece bonus: " .. tostring(three.gainFlags))
        local typed = setsSetup(Sim, { stats = { ap = 1050, crit = 10, hit = 0, str = 200, apBase = 600 } })
        local a = Sim.Execute(three, { fights = 60, minFights = 60, seed = 4 })
        local b = Sim.Execute(typed, { fights = 60, minFights = 60, seed = 4 })
        check(approx(a.dps, b.dps, 1e-9), string.format("same fight as +50 AP typed in: %.6f vs %.6f", a.dps, b.dps))
        -- Real data (client tables): Shadowcraft Armor's attack power bonus.
        local set = ns.SimSets.Set(184)
        local stat
        for _, bo in ipairs(set and set.bonuses or {}) do if bo.kind == "stat" then stat = bo end end
        check(stat and stat.st.ap and stat.st.ap == stat.st.rap,
            "Shadowcraft: an attack power bonus, melee and ranged alike")
        for _, id in ipairs({ 16713, 16711, 16710, 16721, 16708 }) do MOCK.items[id] = { equipLoc = "INVTYPE_CHEST", stats = {} } end
        local s = setsSetup(Sim, { items = {} })
        local slots = { 1, 3, 5, 7, 8 }
        local pieces = { 16713, 16711, 16710, 16721, 16708 }
        for i = 1, stat.t - 1 do s.items[slots[i]] = pieces[i] end
        rebuild(ns, s)
        local full = Sim.WithItem(s, pieces[stat.t], slots[stat.t])
        check(full and approx(full.stats.ap - s.stats.ap, stat.st.ap, 1e-9),
            string.format("%d Shadowcraft: +%s AP at %d pieces", iface, tostring(stat.st.ap), stat.t))
    end
end
scenarios.sim_sets_stat_bonus_era = function() statBonus(11509)() end
scenarios.sim_sets_stat_bonus_forever = function() statBonus(16001)() end

-- A proc bonus: fires at its chance per landed melee swing.
scenarios.sim_sets_proc_bonus_rate = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    setsModel(Sim)
    testSets(ns)
    local s = setsSetup(Sim, { items = { [1] = 9111, [3] = 9112 } })
    local found = false
    for _, p in ipairs(s.procs) do if p.key == "s990021" then found = true end end
    check(found, "two pieces: the set's proc is worn")
    local res = Sim.Execute(s, { fights = 300, minFights = 300, seed = 2 })
    local w = res.outcomes.white
    local landed = w.n * (1 - w.miss - w.dodge)
    local procs = res.outcomes.proc and res.outcomes.proc.n or 0
    local want = landed * 0.10
    local sigma = math.sqrt(landed * 0.1 * 0.9)
    check(math.abs(procs - want) < 4 * sigma,
        string.format("procs %d, 10 %% of %.0f landed swings = %.0f (sigma %.1f)", procs, landed, want, sigma))
    -- Real data: Volcanic Armor's Firebolt, a 5 % melee proc from the client tables.
    local c = Sim.ClientData()
    check(c.procs.s9233 and c.procs.s9233.chance == 5 and c.procs.s9233.kind == "damage" and c.procs.s9233.sch == 3,
        "Volcanic Armor: 5 % Fire damage proc")
    local set = ns.SimSets.Set(141)
    check(set and set.bonuses[1].kind == "proc" and set.bonuses[1].t == 3, "Volcanic Armor: its 3-piece bonus is the proc")
    -- One piece fewer: the proc goes, the swap says so.
    local one = Sim.WithItem(s, 9200, 3)
    local still = false
    for _, p in ipairs(one.procs) do if p.key == "s990021" then still = true end end
    check(not still and one.gainFlags == "b2", "one piece off: the proc leaves (" .. tostring(one.gainFlags) .. ")")
end

-- A swap that breaks a bonus: the stats leave, the gain carries the note,
-- the note survives Save / Gain.
scenarios.sim_sets_break_and_complete = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    setsModel(Sim)
    testSets(ns)
    local s = setsSetup(Sim, { items = { [1] = 9101, [3] = 9102, [5] = 9103 } })
    check(s.setCounts[990001] == 3, "three pieces")
    local broken = Sim.WithItem(s, 9200, 5)
    check(broken and approx(s.stats.ap - broken.stats.ap, 50, 1e-9), "breaking it takes the 50 attack power away")
    check(broken.gainFlags == "b3" and has(broken.gainNotes, "breaks your 3-piece Test Set bonus"),
        "the note: " .. tostring(broken.gainNotes and broken.gainNotes[1]))
    -- Back again: completes.
    local back = Sim.WithItem(broken, 9103, 5)
    check(back and approx(back.stats.ap, s.stats.ap, 1e-9) and back.gainFlags == "c3", "putting it back completes it")
    -- Through a run: the gain row carries the note; saved and read back.
    s.fp = "settest"
    local res = Sim.Execute(s, { fights = 40, minFights = 40, seed = 3, items = { { 9200, 5 } } })
    local g = res.gains[1]
    check(g and g.flags == "b3" and has(g.notes, "breaks your 3-piece Test Set bonus") and g.pct < 0,
        string.format("the gain: %s %%, %s", tostring(g and g.pct), tostring(g and g.flags)))
    Sim.Save(res)
    local saved = Sim.Gain(9200, 5, "settest", res.model)
    check(saved and saved.flags == "b3", "saved with its flags: " .. tostring(saved and saved.flags))
    -- The gain line takes the flags' text as one string (Loot's gain note).
    check(ns.SimSets.FlagNotes(saved.flags) == "breaks your 3-piece bonus", "the flags read back as the note: "
        .. tostring(ns.SimSets.FlagNotes(saved.flags)))
end

-- A bonus the simulator cannot model says "effect not counted", in the run
-- and on the gain, never silently 0.
scenarios.sim_sets_not_counted = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    setsModel(Sim)
    testSets(ns)
    local four = setsSetup(Sim, { items = { [1] = 9101, [3] = 9102, [5] = 9103, [7] = 9104 } })
    check(has(four.notes, "Test Set (4): effect not counted"), "worn: the run notes it")
    local res = Sim.Execute(four, { fights = 20, minFights = 20, seed = 1 })
    check(has(res.notes, "Test Set (4): effect not counted"), "the result carries the note")
    local three = setsSetup(Sim, { items = { [1] = 9101, [3] = 9102, [5] = 9103, [7] = 9200 } })
    local done = Sim.WithItem(three, 9104, 7)
    check(done.gainFlags == "c4x" and has(done.gainNotes, "completes your 4-piece Test Set bonus (effect not counted)"),
        "completing it: " .. tostring(done.gainFlags))
    check(ns.SimSets.FlagNotes("c4x") == "completes your 4-piece bonus (effect not counted)", "flag text")
    -- Real data: Bloodfang's 8-piece proc has no public rate (client chance is a placeholder): not counted.
    local set = ns.SimSets.Set(213)
    local eight
    for _, b in ipairs(set and set.bonuses or {}) do if b.t == 8 then eight = b end end
    check(eight and eight.kind == "nc", "Bloodfang 8: effect not counted")
    -- A weapon enchant that only hits demons.
    local d = setsSetup(Sim, { enchants = { [16] = 912 } })
    check(has(d.notes, "Demonslaying: effect not counted"), "Demonslaying: not counted")
end

-- Ability damage bonuses from the client's class masks: Unstoppable Wrath's
-- 4 pieces raise Heroic Strike, Slam and Overpower; the booked damage moves
-- by exactly that factor (same seed: the fight is otherwise identical).
local function abilityMod(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        local set = ns.SimSets.Set(1823)
        local mod
        for _, b in ipairs(set and set.bonuses or {}) do if b.kind == "mod" then mod = b end end
        check(mod and has(mod.keys.WARRIOR, "heroicStrike") and has(mod.keys.WARRIOR, "slam") and has(mod.keys.WARRIOR, "overpower"),
            "the class mask names Heroic Strike, Slam and Overpower")
        local pieces = { 231038, 231037, 231036, 231035 }
        for _, id in ipairs(pieces) do MOCK.items[id] = { equipLoc = "INVTYPE_CHEST", stats = {} } end
        local plain = T.simSetups.warrior(Sim, "fury", "2h")
        local worn = T.simSetups.warrior(Sim, "fury", "2h")
        worn.items = { [1] = 231038, [3] = 231037, [5] = 231036, [7] = 231035 }
        rebuild(ns, worn)
        local pa, pb = Sim.Prepare(plain, "bt_ww_40"), Sim.Prepare(worn, "bt_ww_40")
        check(pb.keyMul and approx(pb.keyMul.heroicStrike, 1 + mod.pct / 100, 1e-12), "Heroic Strike x" .. (1 + mod.pct / 100))
        local a, b = 0, 0
        for i = 1, 20 do
            local _, f = Sim.Fight(plain, pa, 6, i)
            a = a + (f.dmg.heroicStrike or 0)
            _, f = Sim.Fight(worn, pb, 6, i)
            b = b + (f.dmg.heroicStrike or 0)
        end
        check(a > 0 and approx(b / a, 1 + mod.pct / 100, 1e-9), string.format("%d: Heroic Strike damage x%.4f", iface, b / a))
    end
end
scenarios.sim_sets_ability_mod_era = function() abilityMod(11509)() end
scenarios.sim_sets_ability_mod_forever = function() abilityMod(16001)() end

-- The game says which set an item is in (GetItemInfo's 16th return) and it
-- wins over the client tables; an item the game has not loaded uses them.
scenarios.sim_sets_game_first = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    testSets(ns)
    local answer = {}
    GetItemInfo = function(id)
        local a = answer[tonumber(id) or tonumber(tostring(id):match("item:(%d+)"))]
        if not a then return nil end
        return "Item", "link", 3, 60, 60, "Armor", "Plate", 1, "INVTYPE_CHEST", 1, 1, 4, 4, 1, 0, a, false
    end
    answer[9101] = 990001
    answer[9102] = 0                       -- the game: no set, whatever the tables say
    check(ns.SimSets.SetOf(9101) == 990001 and select(2, ns.SimSets.SetOf(9101)) == "game", "set ID from the game")
    check(ns.SimSets.SetOf(9102) == nil, "the game's 'no set' wins")
    local id, src = ns.SimSets.SetOf(9103)
    check(id == 990001 and src == "generated", "not loaded: the client tables (" .. tostring(src) .. ")")
end

---------------------------------------------------------------------------
-- Weapon enchant procs
---------------------------------------------------------------------------
-- Crusader: 1 proc per minute = speed / 60 per landed swing, over many swings.
scenarios.sim_sets_crusader_ppm = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    setsModel(Sim)
    local c = Sim.ClientData()
    check(c.procs.e1900 and c.procs.e1900.ppm == 1, "Crusader: 1 PPM")
    local s = setsSetup(Sim, { enchants = { [16] = 1900 }, procs = { { key = "e1900", hand = "mh" } } })
    local plan = Sim.Prepare(s, "w")
    local count = 0
    for _, p in ipairs(plan.procs) do
        if p.key == "e1900" then
            local fire = p.fire
            p.fire = function(f, me, hand) count = count + 1 return fire(f, me, hand) end
        end
    end
    local landed = 0
    for i = 1, 600 do
        local _, f = Sim.Fight(s, plan, 11, i)
        local h = f.hits.white
        landed = landed + h[Sim.HIT] + h[Sim.CRIT] + h[Sim.GLANCE] + h[Sim.BLOCK]
    end
    local p = 1 * 2.6 / 60
    local want, sigma = landed * p, math.sqrt(landed * p * (1 - p))
    check(math.abs(count - want) < 4 * sigma,
        string.format("Crusader procs %d, %.0f landed swings x %.4f = %.1f (sigma %.1f)", count, landed, p, want, sigma))
    -- Holy Strength: +100 Strength = +200 attack power here while up.
    local up = false
    for i = 1, 30 do
        local _, f = Sim.Fight(s, plan, 12, i)
        if f.maxAp >= f.baseAp + 199.999 then up = true end
    end
    check(up, "Holy Strength adds 100 Strength as attack power")
    -- Lifestealing: Shadow damage from the client (health leech), Fiery Weapon Fire.
    check(c.procs.e1898 and c.procs.e1898.sch == 6 and c.procs.e1898.ppm == 6 and c.procs.e1898.eff[1][1] == 9,
        "Lifestealing: 6 PPM, Shadow, the leech effect")
    check(c.procs.e803.sch == 3, "Fiery Weapon: Fire")
    check(c.procs.e1894.kind == "none" and c.procs.e1899.kind == "none", "Icy Chill and Unholy Weapon: no damage to count")
    local ls = setsSetup(Sim, { procs = { { key = "e1898", hand = "mh" } } })
    local res = Sim.Execute(ls, { fights = 60, minFights = 60, seed = 2 })
    check(res.outcomes.proc and res.outcomes.proc.n > 0 and (res.shares.proc or 0) > 0, "Lifestealing deals damage")
end

---------------------------------------------------------------------------
-- Racials
---------------------------------------------------------------------------
-- Berserking and Blood Fury: used at the pull and whenever ready; time up per
-- fight = min(dur, L) + min(dur, max(0, L - cooldown)) for a fight of length L
-- (both cooldowns are longer than half the longest fight). Blood Fury's
-- attack power: Era 25 % of base attack power, Forever 10 % of attack power.
local function racialUptime(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        setsModel(Sim)
        local R = Sim.ClientData().racials
        for _, case in ipairs({ { "Troll", "berserking", "upHaste" }, { "Orc", "bloodFury", "upAp" } }) do
            local race, key, field = case[1], case[2], case[3]
            local r = R[key]
            check(r and r.dur and r.cast and r.cast[1], race .. ": " .. key .. " in the client data")
            local s = setsSetup(Sim, { race = race })
            check(s.racials and s.racials[key], race .. ": the racial is yours")
            local plan = Sim.Prepare(s, "w")
            local dur, cd = r.dur / 1000, r.cast[1].cd / 1000
            for i = 1, 40 do
                local _, f = Sim.Fight(s, plan, 3, i)
                local L = f.len
                local want = math.min(dur, L) + math.min(dur, math.max(0, L - cd))
                check(approx(f[field], want, 1e-6),
                    string.format("%d %s fight %d (%.1f s): up %.4f s, closed form %.4f s", iface, key, i, L, f[field], want))
                if key == "bloodFury" then
                    local add = r.apBasePct and s.stats.apBase * r.apBasePct / 100 or f.baseAp * (r.apPct or 0) / 100
                    check(approx(f.maxAp - f.baseAp, add, 1e-6), string.format("Blood Fury +%.1f AP (want %.1f)", f.maxAp - f.baseAp, add))
                end
            end
            local with = Sim.Execute(s, { fights = 60, minFights = 60, seed = 8 })
            local without = Sim.Execute(setsSetup(Sim, { race = "Dwarf" }), { fights = 60, minFights = 60, seed = 8 })
            check(with.dps > without.dps and with.outcomes[key] and with.outcomes[key].n > 0,
                string.format("%s: %.1f > %.1f DPS", key, with.dps, without.dps))
        end
        -- Era Blood Fury is melee attack power only: a hunter does not press it.
        if iface == 11509 then
            local h = T.simSetups.hunter(Sim, "mm", { race = "Orc" })
            local plan = Sim.Prepare(h, "aimed_multi")
            local used = false
            for _, e in ipairs(plan.starts or {}) do if e.key == "bloodFury" then used = true end end
            check(not used, "Era: no Blood Fury for a hunter's shots")
        end
    end
end
scenarios.sim_sets_racial_uptime_era = function() racialUptime(11509)() end
scenarios.sim_sets_racial_uptime_forever = function() racialUptime(16001)() end

-- A Troll's bow skill is in the game's ranged skill (UnitRangedAttack, the
-- skill line's modifier): never added again; a gun takes the gun skill.
scenarios.sim_sets_troll_bow_once = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.items[9301] = { classID = 2, subclassID = 2, equipLoc = "INVTYPE_RANGED", stats = {} }   -- bow
    MOCK.items[9302] = { classID = 2, subclassID = 2, equipLoc = "INVTYPE_RANGED", stats = {} }   -- another bow
    MOCK.items[9303] = { classID = 2, subclassID = 3, equipLoc = "INVTYPE_RANGEDRIGHT", stats = {} }   -- gun
    C_TooltipInfo = { GetItemByID = function(id)
        if id < 9301 or id > 9303 then return { lines = {} } end
        return { lines = { { leftText = "120 - 220 Damage", rightText = "Speed 3.00" } } }
    end }
    local h = T.simSetups.hunter(Sim, "mm", { race = "Troll" })
    h.items[18] = 9301
    h.skill.ranged = 305
    h.weaponSkills = { Bows = 305, Guns = 300 }
    h.sources = { skill = "game" }
    rebuild(ns, h)
    check(h.skill.ranged == 305, "the game's 305 (300 + 5 racial) stays 305: " .. tostring(h.skill.ranged))
    local bow = Sim.WithItem(h, 9302, 18)
    check(bow and bow.skill.ranged == 305, "another bow keeps 305")
    local gun = Sim.WithItem(h, 9303, 18)
    check(gun and gun.skill.ranged == 300, "a gun takes the gun skill: " .. tostring(gun and gun.skill.ranged))
    h.weaponSkills = { Bows = 305 }
    local unknown = Sim.WithItem(h, 9303, 18)
    check(unknown and unknown.skill.ranged == 300 and Sim.SkillMark(unknown.gainFlags) == "unknown",
        "a gun with no known skill: counted at the maximum and marked")
    -- Through the game: an Orc's axe skill is the sheet's (UnitAttackBothHands), nothing added.
    MOCK.class, MOCK.race = "WARRIOR", "Orc"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    UnitAttackBothHands = function() return 305, 0, 305, 0 end
    MOCK.items[9401] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    MOCK.equipped[16] = MOCK.ItemLink(9401, "Big Axe")
    local s, why2 = Sim.CurrentSetup({ spec = "arms" })
    check(s and s.skill.mh == 305 and s.race == "Orc" and s.sources.race == "game",
        "Orc axe skill from the sheet, once: " .. tostring(s and s.skill.mh) .. " " .. tostring(why2))
    check(s.stats.apBase == 900, "base attack power read for Blood Fury")
end

-- Gnome / Human: the game's Intellect / Spirit already hold the racial
-- multiplier (UnitStat): the sheet is taken as read; an item's Intellect /
-- Spirit gets it on top. Forever's Gnome raises maximum mana instead.
local function racialStats(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        local R = Sim.ClientData().racials
        UnitDamage = function() return 30, 40, nil, nil, 0, 0, 1 end
        UnitAttackSpeed = function() return 2.9 end
        GetSpellBonusDamage = function() return 300 end
        GetSpellCritChance = function() return 9 end
        GetManaRegen = function() return 20, 5 end
        UnitPowerType = function() return 0 end
        UnitPowerMax = function() return 6000 end
        MOCK.class = "MAGE"
        MOCK.units.player.level = 60
        local cs = Sim.ClientData and select(2, Sim.ClientData()).classStats.MAGE
        for _, race in ipairs({ "Gnome", "Human", "Scourge" }) do
            MOCK.race = race
            local setup = Sim.CurrentSetup({ spec = "fire" })
            check(setup ~= nil, race .. ": a setup")
            local _, int = UnitStat("player", 4)
            local _, spi = UnitStat("player", 5)
            check(setup.stats.int == int and setup.stats.spi == spi and setup.stats.mana == 6000,
                race .. ": the sheet as the game reads it (racial already in it)")
            local st = setup.stats
            local i0, m0, s0, r0 = st.int, st.mana, st.spi, st.regen
            Sim.AddStat(setup, "int", 100)
            Sim.AddStat(setup, "spi", 100)
            local em, hs = R.expansiveMind, R.humanSpirit
            local mods = setup.model.StatMods
            local intMul = ((race == "Gnome" and em.int) and (1 + em.int / 100) or 1) * (mods and mods(setup, "int") or 1)
            local manaMul = (race == "Gnome" and em.mana) and (1 + em.mana / 100) or 1
            local spiMul = ((race == "Human" and hs.spi) and (1 + hs.spi / 100) or 1) * (mods and mods(setup, "spi") or 1)
            local label = string.format("%d %s", iface, race)
            check(approx(st.int - i0, 100 * intMul, 1e-9), string.format("%s: +100 Intellect item -> +%.1f", label, st.int - i0))
            check(approx(st.mana - m0, 100 * intMul * cs.manaPerInt * manaMul, 1e-9),
                string.format("%s: mana +%.1f", label, st.mana - m0))
            check(approx(st.spi - s0, 100 * spiMul, 1e-9), string.format("%s: +100 Spirit item -> +%.1f", label, st.spi - s0))
            check(approx(st.regen - r0, 100 * spiMul * cs.spiRegen / 2, 1e-9), label .. ": regen from the scaled Spirit")
        end
        if iface == 11509 then
            check(R.expansiveMind.int == 5 and R.humanSpirit.spi == 5, "Era: +5 % Intellect, +5 % Spirit")
        else
            check(R.expansiveMind.mana == 5 and not R.expansiveMind.int and R.humanSpirit.spi == 10,
                "Forever: Gnome +5 % mana, Human +10 % Spirit")
        end
    end
end
scenarios.sim_sets_racial_stats_era = function() racialStats(11509)() end
scenarios.sim_sets_racial_stats_forever = function() racialStats(16001)() end

---------------------------------------------------------------------------
-- Everything on: the cost of a fight
---------------------------------------------------------------------------
local function everythingOn(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        local S = T.simSetups
        for _, id in ipairs({ 231038, 231037, 231036, 231035, 15053, 15054, 15055 }) do
            MOCK.items[id] = { equipLoc = "INVTYPE_CHEST", stats = {} }
        end
        local cases = {
            { "warrior fury dw, Orc, Crusader + Lifestealing, two sets", function()
                local s = S.warrior(Sim, "fury", "dw")
                s.race = "Orc"
                s.stats.apBase = 700
                s.items = { [1] = 231038, [3] = 231037, [5] = 231036, [7] = 231035, [8] = 15053, [9] = 15054, [10] = 15055 }
                s.enchants = { [16] = 1900, [17] = 1898 }
                s.procs = { { key = "e1900", hand = "mh" }, { key = "e1898", hand = "oh" } }
                return rebuild(ns, s), nil
            end },
            { "rogue combat, Troll, Crusader", function()
                local s = S.rogue(Sim, "combat", "sword")
                s.race = "Troll"
                s.procs = s.procs or {}
                s.procs[#s.procs + 1] = { key = "e1900", hand = "mh" }
                return rebuild(ns, s), nil
            end },
            { "hunter mm, Troll", function()
                local s = S.hunter(Sim, "mm")
                s.race = "Troll"
                return rebuild(ns, s), nil
            end },
            { "shaman enh, Orc", function()
                local s = S.shaman(Sim, "enh")
                s.race, s.stats.apBase = "Orc", 600
                return rebuild(ns, s), nil
            end },
            { "warlock destruction, Orc", function()
                local s = S.caster(Sim, "WARLOCK", "destruction")
                s.race = "Orc"
                return rebuild(ns, s), nil
            end },
            { "mage fire, Troll", function()
                local s = S.caster(Sim, "MAGE", "fire")
                s.race = "Troll"
                return rebuild(ns, s), nil
            end },
        }
        local report = { string.format("sim cost per 180 s fight, everything on (%s):", iface == 11509 and "Era" or "Forever") }
        for _, case in ipairs(cases) do
            local setup = case[2]()
            for _, v in ipairs(setup.model.Variants(setup)) do
                local res = Sim.Execute(setup, { fights = 10, minFights = 10, seed = 5, variant = v[1] })
                check(res and res.dps > 0, case[1] .. " " .. v[1] .. ": DPS above 0")
                local plan = Sim.Prepare(setup, v[1])
                local fights, events, t0 = 20, 0, os.clock()
                for i = 1, fights do
                    local _, f = Sim.Fight(setup, plan, 1, i)
                    events = events + f.n
                end
                local ms = (os.clock() - t0) * 1000 / fights
                local line = string.format("%-55s %-15s %.2f ms, %d events", case[1], v[1], ms, events / fights)
                report[#report + 1] = line
                -- A soft target (a machine-speed figure): printed, never asserted; the frame rule is gated elsewhere.
                if ms >= 8 then print("soft target: " .. line .. " (8 ms a fight)") end
            end
        end
        -- The warrior: Blood Fury pressed, both enchant procs and the set's proc fired.
        local s = cases[1][2]()
        local res = Sim.Execute(s, { fights = 30, minFights = 30, seed = 5, variant = "bt_ww_40" })
        check(res.outcomes.bloodFury and res.outcomes.bloodFury.n > 0, "Blood Fury pressed")
        check(res.outcomes.proc and res.outcomes.proc.n > 0, "Lifestealing / Firebolt procs landed")
        local mage = cases[6][2]()
        Sim.Prepare(mage, mage.model.Variants(mage)[1][1])
        check(has(mage.notes, "Berserking: casting speed not counted"), "a caster's Berserking: noted")
        if os.getenv and os.getenv("TALOD_SIM_COST") then
            for _, line in ipairs(report) do io.write(line, "\n") end
        end
    end
end
scenarios.sim_sets_everything_on_era = function() everythingOn(11509)() end
scenarios.sim_sets_everything_on_forever = function() everythingOn(16001)() end

---------------------------------------------------------------------------
-- Probes: runes (engravings) and gems are read and noted, never counted
---------------------------------------------------------------------------
scenarios.sim_sets_probes = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.class, MOCK.race = "WARRIOR", "Troll"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[9401] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = {} }
    MOCK.equipped[16] = MOCK.ItemLink(9401, "Big Axe")
    -- No engraving API, no gems: no notes.
    local plain = Sim.CurrentSetup({ spec = "arms" })
    check(plain and not plain.runes and not plain.gems, "no runes, no gems")
    -- Engravings present: recorded and noted.
    C_Engraving = {
        IsEngravingEnabled = function() return true end,
        GetRuneForEquipmentSlot = function(slot) if slot == 5 then return { name = "Test Rune" } end end,
    }
    MOCK.items[9402] = { equipLoc = "INVTYPE_HEAD", stats = {} }
    MOCK.equipped[1] = "|cff1eff00|Hitem:9402:0:3001:0:0:0::::20:::::|h[Hat]|h|r"
    local s = Sim.CurrentSetup({ spec = "arms" })
    check(s and s.runes and s.runes[5] == "Test Rune" and has(s.notes, "rune Test Rune: effect not counted"), "a rune: noted")
    check(s.gems == 1 and has(s.notes, "gems: kept on a swap, meta effects not counted"), "a gem: noted")
    local lines = Sim.ProbeLines()
    local text = table.concat(lines, "\n")
    check(text:find("sets: GetItemInfo") and text:find("racials: UnitRace") and text:find("runes: C_Engraving=true")
        and text:find("gems: GetItemGem"), "probe lines for sets, racials, runes and gems")
end
