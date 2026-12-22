-- Loot goals, phase 2 (LootGoals.lua, mockups/loot-goals-plan.md §2): Leveling (solo), mobs per hour
-- against a mob of your level. Kill time from the Damage goal's gain, rest time from what the mob
-- deals through your Survival table, eaten back with vendor food and Spirit sitting. Worked by
-- hand here; below the level cap it is every class's automatic goal; a mana user's mana stats
-- leave the gain partly unknown; the Home note says once when Leveling arrives and when the cap
-- moves the goal on.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function approx(a, b, tol) return type(a) == "number" and math.abs(a - b) <= (tol or 1e-6) end

-- Item ids no generated data holds (the mock game answers for them).
local SWORD, RING_A, RING_B, STR_RING, OLD_CHEST, ARMOR_CHEST, SPI_CHEST, INT_CHEST =
    991001, 991002, 991003, 991004, 991005, 991006, 991007, 991008

-- A level 30 warrior (Arms) with a two-hander: 1200 health, 900 armor (the mock's 40 + the chest's),
-- 150 defense, 6% dodge, 5% parry; Spirit from the mock (25 + gear).
local DPS = 60
local function leveler(opts)
    opts = opts or {}
    local ns = boot(16001, { playerLevel = opts.level or 30 })
    MOCK.class = opts.class or "WARRIOR"
    MOCK.units.player.level = opts.level or 30
    MOCK.units.player.healthMax = 1200
    UnitDamage = function() return 60, 90, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.4 end
    UnitAttackPower = function() return 200, 0, 0 end
    IsPlayerSpell = function(id) return id == 12294 end
    UnitAttackBothHands = function() return 150, 0, 150, 0 end
    UnitDefense = function() return 150, 0 end
    GetDodgeChance = function() return 6 end
    GetParryChance = function() return 5 end
    GetBlockChance = function() return 5 end
    local function item(loc, stats, c, s) return { classID = c or 4, subclassID = s or 4, equipLoc = loc, stats = stats or {} } end
    MOCK.tooltipLines[SWORD] = { "60 - 90 Damage", "Speed 3.40" }
    MOCK.items[SWORD] = item("INVTYPE_2HWEAPON", { ITEM_MOD_STRENGTH_SHORT = 10 }, 2, 8)
    MOCK.items[RING_A] = item("INVTYPE_FINGER", { ITEM_MOD_STRENGTH_SHORT = 2 }, 4, 0)
    MOCK.items[RING_B] = item("INVTYPE_FINGER", { ITEM_MOD_STRENGTH_SHORT = 4 }, 4, 0)
    MOCK.items[STR_RING] = item("INVTYPE_FINGER", { ITEM_MOD_STRENGTH_SHORT = 8 }, 4, 0)
    MOCK.items[OLD_CHEST] = item("INVTYPE_CHEST", { RESISTANCE0_NAME = 860 }, 4, 3)
    MOCK.items[ARMOR_CHEST] = item("INVTYPE_CHEST", { RESISTANCE0_NAME = 1260 }, 4, 3)
    MOCK.items[SPI_CHEST] = item("INVTYPE_CHEST", { RESISTANCE0_NAME = 860, ITEM_MOD_SPIRIT_SHORT = 20 }, 4, 3)
    MOCK.items[INT_CHEST] = item("INVTYPE_CHEST", { RESISTANCE0_NAME = 860, ITEM_MOD_INTELLECT_SHORT = 20 }, 4, 3)
    MOCK.equipped[16] = MOCK.ItemLink(SWORD, "Sword")
    MOCK.equipped[5] = MOCK.ItemLink(OLD_CHEST, "Old Chest")
    MOCK.equipped[11] = MOCK.ItemLink(RING_A, "Ring A")
    MOCK.equipped[12] = MOCK.ItemLink(RING_B, "Ring B")
    ns.Sim.Invalidate()
    ns.Sim.PrintSpec = function() return opts.spec or "arms" end
    ns.LootGoals.Reset()
    return ns
end

-- A finished run for what you wear now: DPS 60, Strength worth 0.5 DPS a point.
local function saveRun(ns)
    local Sim = ns.Sim
    local fp, mv = Sim.Fingerprint(ns.Loot.SimOpts())
    check(fp ~= nil, "a fingerprint for the mock leveler: " .. tostring(mv))
    Sim.Save({ fp = fp, model = mv, dps = DPS, err = 0.5, fights = 300, shares = { white = 1 }, outcomes = {}, gains = {},
        weights = { str = { w = 0.5, err = 0.01 }, ap = { w = 0.25, err = 0.01 } } })
    ns.Data.Changed("lootSim")
    return fp, mv
end

-- Mobs per hour by hand, a level 30 warrior against a level 30 mob (skill 150 both sides).
local function handMph(G, hp, armor, def, dodge, parry, spi, dps)
    local miss = 5 + (def - 150) * 0.04
    local crit = 5 + (150 - def) * 0.04
    local hit = 100 - miss - dodge - parry - crit
    local ar = armor / (armor + 400 + 85 * 30)
    local share = (hit + 2 * crit) / 100 * (1 - ar)
    local kill = G.MOB_HP[30] / dps
    local food = 32.4   -- Wild Hog Shank (level 25); Cured Ham Steak needs 35
    local rate = food + (1.26 * spi - 22.6) * 1.5
    local rest = kill * G.MOB_DPS[30] * share / rate
    return 3600 / (kill + rest + 10), kill, rest
end

scenarios.loot_leveling_formula_by_hand = function()
    local ns = leveler()
    local G = ns.LootGoals
    check(#G.MOB_HP == 60 and #G.MOB_DPS == 60 and G.FOOD[1][1] == 1, "the generated tables: 60 levels and the food line")
    for i = 2, 60 do
        check(G.MOB_HP[i] >= G.MOB_HP[i - 1] and G.MOB_DPS[i] >= G.MOB_DPS[i - 1], "mobs never get weaker with the level: " .. i)
    end
    local p = G.LevelBase(G.Base())
    check(p and p.spi == 25 and p.armor == 900 and p.armorMult == 1, "you from the game: Spirit, armor")
    local mph, kill, rest = G.MobsPerHour(p, DPS)
    local hm, hk, hr = handMph(G, 1200, 900, 150, 6, 5, 25, DPS)
    check(approx(mph, hm, 1e-9) and approx(kill, hk, 1e-9) and approx(rest, hr, 1e-9),
        string.format("mobs per hour by hand: %.3f vs %.3f", mph or -1, hm))
    -- The food you can buy follows your level; Spirit regen never goes below nothing.
    check(approx(G.RestRate({ level = 1, class = "ROGUE", spi = 1 }), 3.4, 1e-9), "level 1: jerky, no Spirit regen below zero")
    check(approx(G.RestRate({ level = 45, class = "MAGE", spi = 100 }), 71.6 + (0.11 * 100 + 1) * 1.5, 1e-9), "level 45: quail + a mage's Spirit")
    -- No damage, no figure (never a made-up one).
    check(G.MobsPerHour(p, 0) == nil and G.MobsPerHour(p, nil) == nil, "no DPS: no mobs per hour")
end

scenarios.loot_leveling_auto_below_cap = function()
    local ns = leveler()
    local G = ns.LootGoals
    local main, auto = G.Main()
    check(main == "leveling" and auto, "a level 30 warrior rates by Leveling, automatically")
    local _, words = G.Auto()
    check(words == "now: Leveling, until level 60", "the menu's first row: " .. tostring(words))
    check(G.ButtonText() == "For: Leveling", "the title bar: " .. G.ButtonText())
    check(ns.Loot.GainLabel() == "Leveling for you", "the tooltip label: " .. ns.Loot.GainLabel())
    -- A tank spec below the cap levels too (plan §1: Leveling until the cap).
    local tns = leveler({ spec = "prot" })
    check(tns.LootGoals.Main() == "leveling", "a Protection warrior at 30: Leveling")
    -- A mage below the cap.
    local mns = leveler({ class = "MAGE" })
    check(mns.LootGoals.Main() == "leveling", "a level 30 mage: Leveling")
    -- At the cap: the talents' pick.
    local cns = leveler({ level = 60 })
    check(cns.LootGoals.Main() == "damage", "a level 60 Arms warrior: Damage")
    -- A goal picked stays picked; Leveling is a real row of the menu now, and a command word.
    check(G.Set("damage") and G.Main() == "damage", "Damage picked below the cap")
    local row
    for _, it in ipairs(G.MenuItems()) do if plain(it.label):find("Leveling", 1, true) then row = it end end
    check(row and row.pick ~= nil, "Leveling can be picked from the menu")
    ns.Loot.Slash("loot", "goal leveling")
    check(G.Main() == "leveling", "/talod loot goal leveling")
    check(G.Set2("leveling") == true or G.Second() ~= "leveling", "Leveling as the second goal is allowed")
end

scenarios.loot_leveling_gain = function()
    local ns = leveler()
    local L, G = ns.Loot, ns.LootGoals
    -- Before a run: no DPS, no Leveling figure (the Damage gain's why).
    local g0, why0 = L.Gain(STR_RING)
    check(g0 == ns.UNKNOWN and why0 == "run", "no run yet: ? (" .. tostring(why0) .. ")")
    saveRun(ns)
    -- +8 Strength against the +2 ring: +6 x 0.5 / 60 = +5% DPS; no defence change: only the kill shrinks.
    local g = L.Gain(STR_RING)
    check(type(g) == "table" and g.goal == "leveling" and g.slot == 11, "a Leveling gain, the weaker ring's slot")
    local p = G.LevelBase(G.Base())
    local a = G.MobsPerHour(p, DPS)
    local b = G.MobsPerHour(p, DPS * 1.05)
    check(approx(g.pct, (b / a - 1) * 100, 1e-6), string.format("kill time only: %.4f vs %.4f", g.pct, (b / a - 1) * 100))
    check(g.pct > 0 and g.pct < 5, "less than the DPS gain: resting and the next pull do not shrink")
    check(g.est and g.err and g.err > 0, "the estimate's band comes along")
    check(type(g.mph) == "table" and approx(g.mph[1], a, 1e-9) and approx(g.mph[2], b, 1e-9), "mobs per hour, before and after")
    local line = G.MeasureLine(g)
    check(line and line:find("^mobs per hour") and line:find("kill %d+ s, rest %d+ s"), "the measure's line: " .. tostring(line))
    -- More armor: nothing for the kill, less to eat back.
    local ga = L.Gain(ARMOR_CHEST)
    check(type(ga) == "table" and ga.pct > 0, "armor shortens the rest: " .. tostring(ga and ga.pct))
    local q = G.Apply(p, G.ItemStats(ARMOR_CHEST), G.ItemStats(OLD_CHEST))
    check(approx(ga.pct, (G.MobsPerHour(q, DPS) / a - 1) * 100, 1e-6), "armor by hand")
    -- Spirit: health while sitting (a warrior's 1.26 a point, times 1.5).
    local gs = L.Gain(SPI_CHEST)
    check(type(gs) == "table" and gs.pct > 0 and not gs.effect, "Spirit counts for a warrior (no mana): " .. tostring(gs and gs.pct))
    -- The roll note and the row name the goal.
    check(L.GainLabel() == "Leveling for you", "label")
    local rec = { lines = {} }
    function rec:SetText(t) self.lines[#self.lines + 1] = { text = t } end
    function rec:AddLine(t) self.lines[#self.lines + 1] = { text = t } end
    function rec:AddDoubleLine(l, v) self.lines[#self.lines + 1] = { text = l, value = v } end
    function rec:Show() end
    ns.Tooltip.ItemLines(rec, ARMOR_CHEST)
    local pair, mline
    for _, l in ipairs(rec.lines) do
        if l.text == "Leveling for you" then pair = plain(l.value) end
        if plain(l.value):find("^mobs per hour") or plain(l.text):find("^mobs per hour") then mline = true end
    end
    check(pair and pair:find("+", 1, true), "the tooltip pair: " .. tostring(pair))
    check(mline, "the tooltip says mobs per hour")
end

scenarios.loot_leveling_mana_not_counted = function()
    local ns = leveler({ class = "MAGE" })
    local L = ns.Loot
    saveRun(ns)
    local g = L.Gain(INT_CHEST)
    check(type(g) == "table" and g.goal == "leveling", "a mage's Leveling gain")
    check(g.effect and g.effectText == ns.LootGoals.MANA_NC and L.GainMark(g) ~= nil, "Intellect: its mana is not counted yet (marked)")
    check(L.GainClass(g) == "partly", "partly unknown, never a firm upgrade or none")
    local ga = L.Gain(ARMOR_CHEST)
    check(type(ga) == "table" and not ga.effect, "armor alone: nothing left out")
end

scenarios.loot_leveling_hidden_input = function()
    local ns = leveler()
    saveRun(ns)
    UnitStat = function() return nil end
    ns.LootGoals.Reset()
    ns.Data.Changed("lootSim")
    local g, why = ns.Loot.Gain(ARMOR_CHEST)
    check(g == ns.UNKNOWN and why == "levelingInput", "no Spirit from the game: ? (" .. tostring(why) .. ")")
    check(ns.Loot.GAIN_WHY.levelingInput:find("Spirit", 1, true), "said in words")
end

scenarios.loot_leveling_home_note = function()
    local ns = leveler()
    local G, L = ns.LootGoals, ns.Loot
    saveRun(ns)
    check(not G.NoticeDue(), "before the gains read you: nothing")
    L.Gain(STR_RING)
    check(G.NoticeDue() and G.HOME_NOTE.headline == "Loot now rates gear for Leveling", "Leveling arrived: " .. G.HOME_NOTE.headline)
    G.HOME_NOTE.buttons[2].onClick()
    check(not G.NoticeDue(), "Got it: said once")
    -- Ding 60: the Automatic goal moves to the talents' pick, said once.
    MOCK.units.player.level = 60
    G.Forget()
    check(G.Main() == "damage", "at the cap: Damage")
    check(G.NoticeDue() and G.HOME_NOTE.headline == "Loot now rates gear for Damage"
        and G.HOME_NOTE.sub:find("You reached level 60", 1, true), "the cap: " .. G.HOME_NOTE.headline)
    G.HOME_NOTE.buttons[2].onClick()
    check(not G.NoticeDue(), "said once")
    -- A character at the cap from the start: no Leveling news, the baseline set quietly.
    local cns = leveler({ level = 60 })
    saveRun(cns)
    cns.Loot.Gain(STR_RING)
    check(not cns.LootGoals.NoticeDue() and cns.Loot.PageOption("lootGoalAuto") == "damage", "at the cap from the start: quiet")
end

-- The gain lists' foot line names what the goal counts (D-3300): mobs per hour below the cap,
-- damage at the cap; one string kept per goal and mark.
scenarios.loot_leveling_gain_foot = function()
    local ns = leveler()
    local G = ns.LootGoals
    local foot = G.GainFoot("~")
    check(foot:find("mobs of your level you kill per hour", 1, true), "below the cap: " .. foot)
    check(rawequal(G.GainFoot("~"), foot), "kept")
    MOCK.units.player.level = 60
    G.Forget()
    check(G.GainFoot("~"):find("Gain: your damage", 1, true), "at the cap: " .. G.GainFoot("~"))
end

-- Design LV-1/LV-2: the tooltip names one short assumption and points to Loot settings; the full
-- list (with its sources) is in Loot settings' Goals group; no game name in the tooltip lines.
scenarios.loot_leveling_short_assumptions = function()
    local ns = leveler()
    local L, G = ns.Loot, ns.LootGoals
    saveRun(ns)
    -- The damage estimate carries one rule of its own: Leveling's come first, the rest are counted.
    local dst = L.GainState("damage", true)
    check(dst, "the damage state under Leveling")
    dst.wRules = { "derived.skillAtMax" }
    local g = L.Gain(ARMOR_CHEST)
    check(g.rules and g.rules[1] == G.LEVEL_RULES[1] and #g.rules == #G.LEVEL_RULES + 1, "Leveling's rules first, then the damage one")
    local a, b = L.AssumesNote(g, true)
    check(a == "Assumes one mob at a time, 10 s between pulls", "the first: " .. tostring(a))
    check(b == string.format("(%d more in Loot settings)", #G.LEVEL_RULES), "the pointer counts the rest: " .. tostring(b))
    for _, r in ipairs(G.LEVEL_RULES) do
        local t = r:gsub("^%[VERIFY%]%s*", "")
        check(#t <= 45 and not t:find("Classic", 1, true), "short and no game name: " .. t)
    end
    -- The settings list counts what the tooltip's "(N more ...)" promises, sources included.
    local help = table.concat(G.LEVEL_HELP, "\n")
    check(#G.LEVEL_HELP >= #G.LEVEL_RULES and help:find("10 seconds", 1, true) and help:find("CMaNGOS", 1, true), "the help lists the rest and the source")
    check(G.MANA_HELP:find("Mana is not counted yet", 1, true) and #G.GOAL_HELP == 3, "a line per goal and one on mana")
    local rec = { lines = {} }
    function rec:SetText(t) self.lines[#self.lines + 1] = { text = t } end
    function rec:AddLine(t) self.lines[#self.lines + 1] = { text = t } end
    function rec:AddDoubleLine(l, v) self.lines[#self.lines + 1] = { text = l, value = v } end
    function rec:Show() end
    ns.Tooltip.ItemLines(rec, ARMOR_CHEST)
    local saw
    for _, l in ipairs(rec.lines) do
        local t = plain(l.text) .. " " .. plain(l.value)
        if t:find("more in Loot settings", 1, true) then saw = true end
        check(not t:find("Classic database", 1, true), "no game name: " .. t)
    end
    check(saw, "the tooltip points to Loot settings")
end
