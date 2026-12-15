-- Every class model together (the engine + Warrior, SimClassesPhysical,
-- SimClassesCasters, SimClassesHybrids): Intellect and Spirit are converted
-- exactly once for every mana class (the engine's CasterStat, from CLASS_STATS),
-- and every class / spec / variant runs in one boot with the same numbers in
-- any order (no model leaks state into another), each fight's cost reported.
-- The setup builders come from the per-class files (T.simSetups).
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return math.abs(a - b) <= tol end

-- +100 Intellect / +100 Spirit through Sim.AddStat on a setup read from the
-- (mock) game: mana, spell crit on every school and regen move exactly as the
-- class table says, once. Mage, Warlock, Priest, Paladin, Shaman, Druid; level
-- 60 and 40 (spell crit per Intellect scales with level).
local function intellectOnce(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        local _, all = Sim.ClientData()
        UnitDamage = function() return 30, 40, nil, nil, 0, 0, 1 end
        UnitAttackSpeed = function() return 2.9 end
        -- A mace in hand: a paladin with no main-hand weapon is refused ("nomh").
        MOCK.items[990804] = { classID = 2, subclassID = 4, equipLoc = "INVTYPE_WEAPON", stats = {} }
        MOCK.equipped[16] = MOCK.ItemLink(990804, "Mace")
        GetSpellBonusDamage = function() return 300 end
        GetSpellCritChance = function(school) return school == 3 and 12 or 9 end
        GetManaRegen = function() return 20, 5 end
        UnitPowerType = function() return 0 end
        UnitPowerMax = function() return 6000 end
        -- A race with no Intellect / Spirit racial (the mock's default Human has
        -- The Human Spirit: scenario sim_sets_racial_stats covers the racials).
        MOCK.race = "Dwarf"
        for _, class in ipairs({ "MAGE", "WARLOCK", "PRIEST", "PALADIN", "SHAMAN", "DRUID" }) do
            local cs = all.classStats[class]
            check(cs and cs.manaPerInt and cs.intPerCrit60 and cs.spiRegen, class .. ": Intellect / Spirit in the class table")
            for _, level in ipairs({ 60, 40 }) do
                MOCK.class = class
                MOCK.units.player.level = level
                local setup, why = Sim.CurrentSetup({ spec = next(Sim.ModelFor(class).specs) })
                check(setup ~= nil, string.format("%s %d: a setup (%s)", class, level, tostring(why)))
                local st = setup.stats
                local mana, scrit, int, regen, cast = st.mana, st.scrit, st.int or 0, st.regen, st.regenCast
                local schools = {}
                for school, c in pairs(st.scrits) do schools[school] = c end
                local mods = setup.model.StatMods
                local mul = mods and mods(setup, "int") or 1
                Sim.AddStat(setup, "int", 100)
                local per = cs.intPerCrit60 * level / 60
                local label = string.format("%d %s level %d", iface, class, level)
                check(approx(st.int - int, 100 * mul, 1e-9), label .. ": +100 Intellect on the sheet")
                check(approx(st.mana - mana, 100 * mul * cs.manaPerInt, 1e-9),
                    string.format("%s: mana +%.2f, the table says +%.2f", label, st.mana - mana, 100 * mul * cs.manaPerInt))
                check(approx(st.scrit - scrit, 100 * mul / per, 1e-9),
                    string.format("%s: spell crit +%.4f, the table says +%.4f", label, st.scrit - scrit, 100 * mul / per))
                for school, c in pairs(schools) do
                    check(approx(st.scrits[school] - c, 100 * mul / per, 1e-9), label .. ": school " .. school .. " crit once")
                end
                Sim.AddStat(setup, "spi", 100)
                local add = 100 * cs.spiRegen / 2
                check(approx(st.regen - regen, add, 1e-9),
                    string.format("%s: regen +%.3f, the table says +%.3f", label, st.regen - regen, add))
                check(approx(st.regenCast - cast, add * cast / regen, 1e-9), label .. ": casting regen keeps its share")
            end
        end
    end
end
scenarios.sim_all_intellect_once_era = function() intellectOnce(11509)() end
scenarios.sim_all_intellect_once_forever = function() intellectOnce(16001)() end

-- Every class / spec (weapon style) the per-class files build.
local function allCases(Sim)
    local S = T.simSetups or {}
    local list = {}
    local function add(class, label, fn) list[#list + 1] = { class, label, fn } end
    add("WARRIOR", "arms 2h", function() return S.warrior(Sim, "arms", "2h") end)
    add("WARRIOR", "fury dw", function() return S.warrior(Sim, "fury", "dw") end)
    add("WARRIOR", "fury 2h", function() return S.warrior(Sim, "fury", "2h") end)
    add("WARRIOR", "prot", function() return S.warrior(Sim, "prot", "2h") end)
    add("ROGUE", "combat", function() return S.rogue(Sim, "combat", "sword") end)
    add("ROGUE", "assassination", function() return S.rogue(Sim, "assassination", "dagger") end)
    add("ROGUE", "subtlety", function() return S.rogue(Sim, "subtlety", "sword") end)
    for _, spec in ipairs({ "mm", "bm", "sv" }) do add("HUNTER", spec, function() return S.hunter(Sim, spec) end) end
    for _, spec in ipairs({ "cat", "bear", "balance", "resto" }) do add("DRUID", spec, function() return S.druid(Sim, spec) end) end
    for _, cs in ipairs({ { "MAGE", "fire" }, { "MAGE", "frost" }, { "MAGE", "arcane" }, { "WARLOCK", "affliction" },
            { "WARLOCK", "destruction" }, { "WARLOCK", "demonology" }, { "PRIEST", "shadow" }, { "PRIEST", "discipline" },
            { "PRIEST", "holy" } }) do
        add(cs[1], cs[2], function() return S.caster(Sim, cs[1], cs[2]) end)
    end
    for _, spec in ipairs({ "ret", "holy", "prot" }) do add("PALADIN", spec, function() return S.paladin(Sim, spec) end) end
    for _, spec in ipairs({ "enh", "enhDW", "ele", "resto" }) do add("SHAMAN", spec, function() return S.shaman(Sim, spec) end) end
    return list
end

local CLASSES = { "WARRIOR", "ROGUE", "HUNTER", "DRUID", "MAGE", "WARLOCK", "PRIEST", "PALADIN", "SHAMAN" }

-- One boot, every model: each variant's result is the same run forwards and
-- backwards (fresh setups each time), and a fight costs a few ms at most.
-- TALOD_SIM_COST=1 prints the per-fight cost table.
local function allInOne(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        check(T.simSetups and T.simSetups.warrior and T.simSetups.caster and T.simSetups.shaman and T.simSetups.druid,
            "the per-class setup builders are loaded")
        for _, class in ipairs(CLASSES) do check(Sim.ModelFor(class) ~= nil, class .. ": a model") end
        local cases = allCases(Sim)
        local function pass(order)
            local out = {}
            for _, i in ipairs(order) do
                local case = cases[i]
                local setup = case[3]()
                check(setup and setup.model == Sim.ModelFor(case[1]), case[1] .. " " .. case[2] .. ": its own model")
                for _, v in ipairs(setup.model.Variants(setup)) do
                    local res = Sim.Execute(setup, { fights = 12, minFights = 12, seed = 5, variant = v[1] })
                    check(res and res.dps > 0, string.format("%d %s %s %s: DPS above 0", iface, case[1], case[2], v[1]))
                    out[case[1] .. " " .. case[2] .. " " .. v[1]] = res.dps
                end
            end
            return out
        end
        local fwd, back = {}, {}
        for i = 1, #cases do fwd[i], back[#cases + 1 - i] = i, i end
        local a = pass(fwd)
        local b = pass(back)
        local n = 0
        for key, dps in pairs(a) do
            n = n + 1
            check(b[key] == dps, string.format("%s: %.6f forwards, %s backwards (no state between models)", key, dps, tostring(b[key])))
        end
        check(n >= 45, n .. " class / spec / variant runs")
        -- Cost per 180 s fight (lupa, PUC Lua 5.1), all models in one state.
        local report = { string.format("sim cost per 180 s fight (%s):", iface == 11509 and "Era" or "Forever") }
        for _, case in ipairs(cases) do
            local setup = case[3]()
            for _, v in ipairs(setup.model.Variants(setup)) do
                local plan = Sim.Prepare(setup, v[1])
                local fights, events, t0 = 20, 0, os.clock()
                for i = 1, fights do
                    local _, f = Sim.Fight(setup, plan, 1, i)
                    events = events + f.n
                end
                local ms = (os.clock() - t0) * 1000 / fights
                local line = string.format("%-8s %-13s %-15s %.2f ms, %d events", case[1], case[2], v[1], ms, events / fights)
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
scenarios.sim_all_models_one_boot_era = function() allInOne(11509)() end
scenarios.sim_all_models_one_boot_forever = function() allInOne(16001)() end
