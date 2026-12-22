-- Loot goals, phase 1 (LootGoals.lua, mockups/loot-goals-plan.md): every gain names its goal.
-- Survival (tank) is a formula, swings to die against a level-matched attacker, worked by hand
-- here; the talents pick the automatic goal (a Protection warrior: Survival, Damage beside it);
-- a picked goal never changes by itself; a goal with no measure yet is a row with its reason,
-- never pickable; a hidden input is "?"; a damage dealer's gains are exactly what they were;
-- the tooltip, the roll note and the title bar name the goal; /talod loot goal picks one.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function approx(a, b, tol) return type(a) == "number" and math.abs(a - b) <= (tol or 1e-6) end

-- Item ids no generated data holds (the mock game answers for them).
local SHIELD, SWORD, OLD_CHEST, STAM_CHEST, DEF_CHEST, LIGHT_CHEST, RING_A, RING_B, RING_NEW, BV_SHIELD, BIG_2H =
    990901, 990902, 990903, 990904, 990905, 990906, 990907, 990908, 990909, 990910, 990911

local function item(equipLoc, stats, classID, subclassID)
    return { classID = classID or 4, subclassID = subclassID or 4, equipLoc = equipLoc, stats = stats or {} }
end

-- A level 60 Protection warrior with a one-hander and a shield: 5000 health, 6000 armor,
-- 350 defense, 10% dodge, 8% parry, 15% block.
local function tank(opts)
    opts = opts or {}
    local ns = boot(16001, { playerLevel = 60, secrets = opts.secrets })
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    MOCK.units.player.healthMax = 5000
    UnitDamage = function() return 100, 150, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 2.6 end
    UnitAttackPower = function() return 600, 0, 0 end
    IsPlayerSpell = function(id) return id == 23922 end   -- Shield Slam
    UnitAttackBothHands = function() return 300, 0, 300, 0 end
    UnitArmor = function() return 6000, 6000, 6000, 0, 0 end
    UnitDefense = function() return 300, 50 end
    GetDodgeChance = function() return 10 end
    GetParryChance = function() return 8 end
    GetBlockChance = function() return 15 end
    MOCK.tooltipLines[SWORD] = { "60 - 110 Damage", "Speed 2.60" }
    MOCK.items[SWORD] = item("INVTYPE_WEAPONMAINHAND", { ITEM_MOD_STRENGTH_SHORT = 8 }, 2, 7)
    MOCK.items[SHIELD] = item("INVTYPE_SHIELD", { RESISTANCE0_NAME = 2000, ITEM_MOD_STAMINA_SHORT = 10 }, 4, 6)
    MOCK.items[BV_SHIELD] = item("INVTYPE_SHIELD", { RESISTANCE0_NAME = 2000, ITEM_MOD_STAMINA_SHORT = 10, ITEM_MOD_BLOCK_VALUE_SHORT = 30 }, 4, 6)
    MOCK.items[OLD_CHEST] = item("INVTYPE_CHEST", { RESISTANCE0_NAME = 600, ITEM_MOD_STAMINA_SHORT = 20 }, 4, 4)
    MOCK.items[STAM_CHEST] = item("INVTYPE_CHEST", { RESISTANCE0_NAME = 600, ITEM_MOD_STAMINA_SHORT = 40 }, 4, 4)
    MOCK.items[DEF_CHEST] = item("INVTYPE_CHEST", { RESISTANCE0_NAME = 600, ITEM_MOD_STAMINA_SHORT = 20, ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 10 }, 4, 4)
    MOCK.items[LIGHT_CHEST] = item("INVTYPE_CHEST", { RESISTANCE0_NAME = 300, ITEM_MOD_STAMINA_SHORT = 20 }, 4, 3)
    MOCK.items[RING_A] = item("INVTYPE_FINGER", { ITEM_MOD_STAMINA_SHORT = 5 }, 4, 0)
    MOCK.items[RING_B] = item("INVTYPE_FINGER", { ITEM_MOD_STAMINA_SHORT = 12 }, 4, 0)
    MOCK.items[RING_NEW] = item("INVTYPE_FINGER", { ITEM_MOD_STAMINA_SHORT = 10 }, 4, 0)
    MOCK.items[BIG_2H] = item("INVTYPE_2HWEAPON", { ITEM_MOD_STAMINA_SHORT = 30 }, 2, 8)
    MOCK.equipped[16] = MOCK.ItemLink(SWORD, "Sword")
    MOCK.equipped[17] = MOCK.ItemLink(SHIELD, "Shield")
    MOCK.equipped[5] = MOCK.ItemLink(OLD_CHEST, "Old Chest")
    MOCK.equipped[11] = MOCK.ItemLink(RING_A, "Ring A")
    MOCK.equipped[12] = MOCK.ItemLink(RING_B, "Ring B")
    ns.Sim.Invalidate()
    -- The talents say Protection (the simulator's spec for this print).
    if not opts.arms then ns.Sim.PrintSpec = function() return "prot" end end
    ns.LootGoals.Reset()
    return ns
end

-- The formula by hand: your table against a level-60 attacker (skill 300) at 350 defense.
local function handSwings(hp, armor, def, dodge, parry, block)
    local skill = 300
    local miss = 5 + (def - skill) * 0.04
    local crit = math.max(0, 5 + (skill - def) * 0.04)
    local hit = 100 - miss - dodge - parry - block - crit
    local ar = math.min(0.75, armor / (armor + 400 + 85 * 60))
    return hp / ((hit + block + 2 * crit) / 100 * (1 - ar))
end

scenarios.loot_goals_formula_by_hand = function()
    local ns = tank()
    local G = ns.LootGoals
    local p = assert(G.Base())
    check(p.hp == 5000 and p.armor == 6000 and p.def == 350 and p.shield and p.block == 15, "the game's numbers read")
    local s = G.SwingsToDie(p, 60)
    check(approx(s, handSwings(5000, 6000, 350, 10, 8, 15), 1e-9), "swings to die by hand: " .. tostring(s))
    -- A level-63 boss: crushing blows (15%) and less of every avoidance.
    local _, parts = G.Swing(p, 63)
    check(approx(parts.crush, 15) and approx(parts.dodge, 10 - 0.6) and approx(parts.crit, math.max(0, 5 + (315 - 350) * 0.04)),
        "boss table: crush 15%, dodge less 0.6, crit from defense: " .. tostring(parts.crush) .. " " .. tostring(parts.dodge))
    -- Defense past the crit cap: crit stays 0, never below.
    local q = G.Apply(p, { def = 200 }, {}, nil)
    local _, capped = G.Swing(q, 63)
    check(capped.crit == 0, "crit never below 0")
    -- +20 Stamina: 200 health, the whole gain is the health's (armor and the table unchanged).
    local pct = G.SurvivalPct(p, G.Apply(p, { sta = 40, armor = 600 }, { sta = 20, armor = 600 }), 60)
    check(approx(pct, 200 / 5000 * 100, 1e-9), "+20 Stamina is +4.0% swings to die: " .. tostring(pct))
end

scenarios.loot_goals_auto_tank = function()
    local ns = tank()
    local G = ns.LootGoals
    local main, auto = G.Main()
    check(main == "survival" and auto, "a Protection warrior's automatic goal is Survival: " .. tostring(main))
    check(G.Second() == "damage", "Damage shown beside it")
    check(plain(G.ButtonText()) == "For: Survival  + Damage", "the title bar: " .. plain(G.ButtonText()))
    -- Every gain is the formula's: the chest with 20 more Stamina is +4.0%, exact, named.
    local g = ns.Loot.Gain(STAM_CHEST)
    check(g ~= ns.UNKNOWN and g.goal == "survival" and g.source == "formula" and approx(g.pct, 4, 1e-6) and not g.err,
        "a Survival gain, exact: " .. tostring(g ~= ns.UNKNOWN and g.pct))
    check(ns.Loot.GainShort(g) == "+4.0%", "shown as every gain is: " .. ns.Loot.GainShort(g))
    check(ns.Loot.GainLabel() == "Survival for you", "the tooltip label names the goal")
    -- A lighter chest: less armor, a real Survival figure (no armor filter), lower.
    local light = ns.Loot.Gain(LIGHT_CHEST)
    check(light ~= ns.UNKNOWN and light.pct < 0, "a lighter chest loses Survival: " .. tostring(light ~= ns.UNKNOWN and light.pct))
    -- Under half a percent: about the same.
    MOCK.items[990912] = item("INVTYPE_CHEST", { RESISTANCE0_NAME = 600, ITEM_MOD_STAMINA_SHORT = 21 }, 4, 4)
    local tiny = ns.Loot.Gain(990912)
    check(tiny ~= ns.UNKNOWN and tiny.same, "+1 Stamina (+0.2%) is about the same")
    -- Defense: more avoidance and fewer crits, all counted.
    local def = ns.Loot.Gain(DEF_CHEST)
    check(def ~= ns.UNKNOWN and def.pct > 0 and not def.effect, "defense counted: " .. tostring(def ~= ns.UNKNOWN and def.pct))
end

scenarios.loot_goals_pairs_and_hands = function()
    local ns = tank()
    -- A ring against the weaker of the two you wear (+5 Stamina): +5 Stamina = +1.0%.
    local r = ns.Loot.Gain(RING_NEW)
    check(r ~= ns.UNKNOWN and r.slot == 11 and approx(r.pct, 1, 1e-6), "against the weaker ring: " .. tostring(r ~= ns.UNKNOWN and r.pct))
    -- A two-hander gives up the shield: its armor and block are lost.
    local two = ns.Loot.Gain(BIG_2H)
    check(two ~= ns.UNKNOWN and two.pct < 0, "a two-hander loses the shield: " .. tostring(two ~= ns.UNKNOWN and two.pct))
    -- Block value is not counted: the shield that has some is partly unknown (" +?"), never firm.
    local bv = ns.Loot.Gain(BV_SHIELD)
    check(bv ~= ns.UNKNOWN and bv.effect and ns.Loot.GainMark(bv) == " +?", "block value marked: " .. tostring(ns.Loot.GainMark(bv)))
    -- One ring unreadable (the game's read fails): which is weaker is not known ("?").
    local realLink = GetInventoryItemLink
    GetInventoryItemLink = function(unit, slot)
        if slot == 12 then error("read failed") end
        return realLink(unit, slot)
    end
    ns.Data.Changed("lootSim")
    local rg, rw = ns.Loot.Gain(RING_NEW)
    check(rg == ns.UNKNOWN, "a ring against an unread one: ? " .. tostring(rw) .. " " .. tostring(rg ~= ns.UNKNOWN and rg.slot))
end

scenarios.loot_goals_hidden_input = function()
    local ns = tank()
    GetParryChance = function() return nil end
    ns.Data.Changed("lootSim")
    local g, why = ns.Loot.Gain(STAM_CHEST)
    check(g == ns.UNKNOWN and why == "survivalInput", "a hidden parry is ?, never a guess: " .. tostring(why))
    check(ns.Loot.GAIN_WHY[why] ~= nil, "its reason in words")
end

scenarios.loot_goals_pick_and_menu = function()
    local ns = tank()
    local G = ns.LootGoals
    -- Picking Damage: the simulator's numbers again, and it never changes by itself.
    check(G.Set("damage"), "Damage can be picked")
    local main, auto = G.Main()
    check(main == "damage" and not auto, "picked: Damage, not automatic")
    check(ns.Loot.GainLabel() == "Gain for you", "Damage keeps its label")
    local g = ns.Loot.Gain(STAM_CHEST)
    check(g == ns.UNKNOWN or g.goal == nil, "a Damage gain is the simulator's (no goal word)")
    -- A goal with no measure yet: refused with its reason, a menu row with no pick.
    local ok, why = G.Set("threat")
    check(not ok and why == "no threat measure yet", "Threat cannot be picked yet: " .. tostring(why))
    local items = G.MenuItems()
    local sawThreat, sawHeal, sawLevel, sawAuto = false, false, false, false
    for _, it in ipairs(items) do
        local t = plain(it.label)
        if t:find("Threat (tank)", 1, true) then
            sawThreat = it.pick == nil and t:find("? not yet", 1, true) ~= nil and it.tooltip[2]:find("no threat measure yet", 1, true) ~= nil
        end
        if t:find("Healing", 1, true) then sawHeal = true end
        if t:find("Leveling", 1, true) then sawLevel = it.pick ~= nil end
        if t:find("^Automatic") then sawAuto = t:find("Survival", 1, true) ~= nil and it.tooltip[2]:find("Survival (tank), from your talents", 1, true) ~= nil end
    end
    -- Also show: its own short menu, Damage among its rows, a way back.
    local reopened
    check(G.Set("auto"), "automatic again")
    items = G.MenuItems()
    local foot = items[2]
    check(plain(foot.label):find("^Also show:  Damage") and foot.pick == nil, "the Also show row names the second goal (no menu to open here)")
    items = G.MenuItems(nil, nil, function(sub) reopened = sub end)
    items[2].pick()
    local sawDamage, back = false, false
    for _, it in ipairs(reopened or {}) do
        if plain(it.label):find("Damage", 1, true) then sawDamage = it.selected end
        if plain(it.label):find("Back to Goal", 1, true) then back = it.pick ~= nil end
    end
    check(sawDamage and back, "Also show lists Damage (picked) and goes back")
    check(sawThreat, "goals with no measure are rows with their reason, no pick")
    check(sawLevel, "Leveling (phase 2) has a measure: a row with a pick")
    check(not sawHeal, "a warrior has no Healing goal")
    check(sawAuto, "Automatic says what it picks")
    -- Back to automatic.
    check(G.Set("auto") and G.Main() == "survival", "automatic again: Survival")
    -- Also show: none.
    check(G.Set2("none") and G.Second() == nil, "no second goal")
end

scenarios.loot_goals_damage_dealer_unchanged = function()
    local ns = tank({ arms = true })
    ns.Sim.PrintSpec = function() return "arms" end
    ns.LootGoals.Reset()
    local G = ns.LootGoals
    check(G.Main() == "damage" and G.Second() == nil, "an Arms warrior rates by Damage, nothing beside it")
    -- The gain state's key has no goal part (unchanged for Damage).
    check(not tostring(ns.Loot.GainKey()):find("|damage", 1, true), "Damage keeps the key it had")
    -- A mage: one measured goal; Survival is not its goal.
    MOCK.class = "MAGE"
    G.Reset()
    check(not G.Offered("survival") and G.Offered("leveling") and G.Offered("pvpburst"), "a mage's goals")
    local ok = G.Set("survival")
    check(not ok, "a mage cannot pick Survival")
end

scenarios.loot_goals_tooltip_and_roll = function()
    local ns = tank()
    local rec = { lines = {} }
    function rec:SetText(t) self.lines[#self.lines + 1] = { text = t } end
    function rec:AddLine(t) self.lines[#self.lines + 1] = { text = t } end
    function rec:AddDoubleLine(l, v) self.lines[#self.lines + 1] = { text = l, value = v } end
    function rec:Show() end
    ns.Tooltip.ItemLines(rec, STAM_CHEST)
    local pair, swings
    for _, l in ipairs(rec.lines) do
        if l.text == "Survival for you" then pair = plain(l.value) end
        if plain(l.value):find("^effective health") then swings = plain(l.value) end
    end
    check(pair and pair:find("+4.0%", 1, true), "the tooltip pair names Survival: " .. tostring(pair))
    local dump = {}
    for _, l in ipairs(rec.lines) do dump[#dump + 1] = plain(l.text) .. "=" .. plain(l.value) end
    check(swings and swings:find("formula, exact", 1, true), "the effective health line: " .. tostring(swings) .. " :: " .. table.concat(dump, " / "))
    -- The roll note: "Upgrade for Survival", its label "formula".
    local L = ns.Loot
    local rollId = 77
    local f = _G.GroupLootFrame1
    if type(f) ~= "table" or type(f.Show) ~= "function" then f = CreateFrame("Frame", "GroupLootFrame1", UIParent) end
    _G.GroupLootFrame1 = f
    f.rollID = rollId
    f:Show()
    RollOnLoot = function() error("never a roll") end
    GetLootRollItemLink = function(id) return id == rollId and MOCK.ItemLink(STAM_CHEST, "Stamina Chest") or nil end
    GetLootRollItemInfo = function() return 0, "Stamina Chest", 1, 3, false, true, true, false end
    check(L.ShowRollNote(rollId), "a note")
    local a = L.RollAdvice(rollId)
    check(a and a.verdict and plain(a.verdict.text) == "Upgrade for Survival", "the verdict names the goal: "
        .. tostring(a and a.verdict and a.verdict.text))
    check(a and a.label == L.ROLL_TEXT.byFormula, "its label: formula: " .. tostring(a and a.label))
end

scenarios.loot_goals_command = function()
    local ns = tank()
    local printed = {}
    local oldPrint = ns.Print
    ns.Print = function(s) printed[#printed + 1] = plain(s) end
    ns.Loot.Slash("loot", "goal damage")
    check(ns.LootGoals.Main() == "damage", "/talod loot goal damage picks Damage")
    ns.Loot.Slash("loot", "goal threat")
    check(printed[#printed]:find("cannot be picked yet", 1, true), "a goal with no measure says why: " .. tostring(printed[#printed]))
    ns.Loot.Slash("loot", "goal auto")
    check(ns.LootGoals.Main() == "survival", "/talod loot goal auto")
    ns.Loot.Slash("loot", "goal2 none")
    check(ns.LootGoals.Second() == nil, "/talod loot goal2 none")
    ns.Loot.Slash("loot", "goal")
    check(printed[#printed]:find("Survival (tank) (automatic)", 1, true), "the goal said: " .. tostring(printed[#printed]))
    ns.Print = oldPrint
end

-- Played as (G2, D-2021..2023): the spec and rotation the Damage figure is played with, read by
-- every run and gain (Loot.SimOpts, LootBis.SimOptions), pinned in the Goal menu or by command.
scenarios.loot_goals_played_as = function()
    local ns = tank({ arms = true })
    ns.Sim.PrintSpec = function() return "arms" end
    ns.LootGoals.Reset()
    local G, L, B = ns.LootGoals, ns.Loot, ns.LootBis
    check(G.PlayedAs() == nil and G.PlayedLabel() == "Auto", "Auto to start")
    check(L.SimOpts() == nil, "no buffs, no pin: no options (the Damage path as before)")
    -- A spec picked on Best in Slot before goals reads as the pin, nothing written.
    L.PageOption("bisSpec", "fury")
    check(G.PlayedAs() == "fury" and L.PageOption("lootPlayedAs") == nil, "the old Best in Slot spec is the pin")
    local o = L.SimOpts()
    check(o and o.spec == "fury" and o.variant == nil and L.SimOpts() == o, "every run gets it, one table kept")
    check(B.SimOptions().spec == "fury", "Best in Slot gets it")
    -- The menu: a Played as row while Damage is shown; its own wider menu.
    local reopened
    local items = G.MenuItems(nil, nil, function(sub) reopened = sub end)
    local row
    for _, it in ipairs(items) do if plain(it.label):find("^Played as:") then row = it end end
    check(row and plain(row.label):find("Fury", 1, true), "the Played as row names the pin")
    row.pick()
    check(reopened and reopened.width == G.PLAYED_WIDTH, "Played as opens its own wider menu")
    local rows = {}
    for _, it in ipairs(reopened) do rows[#rows + 1] = plain(it.label) end
    local text = table.concat(rows, "\n")
    check(text:find("Auto", 1, true) and text:find("Arms  best rotation", 1, true) and text:find("Fury  best rotation", 1, true),
        "Auto and each spec's best rotation: " .. text)
    check(text:find("\226\128\166Heroic Strike over 60 rage", 1, true) and text:find("\226\128\166Heroic Strike over 40 rage", 1, true),
        "Fury's rotations, named from where they differ (G2A-4): " .. text)
    check(text:find("Mortal Strike, Whirlwind (Berserker stance)", 1, true), "names that differ early stay whole")
    check(not text:find("Protection  best rotation", 1, true), "a spec with one rotation has no rotation rows")
    check(rows[#rows]:find("Back to Goal", 1, true), "a way back")
    local fury60
    for _, it in ipairs(reopened) do if plain(it.label):find("\226\128\166Heroic Strike over 60 rage", 1, true) then fury60 = it end end
    check(fury60.tooltip[2] == "Bloodthirst, Whirlwind, Heroic Strike over 60 rage", "the whole name in the tooltip")
    fury60.pick()
    local spec, variant = G.PlayedAs()
    check(spec == "fury" and variant == "bt_ww_60", "the rotation pinned with its spec")
    check(not L.PageOption("bisSpec"), "the old Best in Slot key is cleared once a pick is made here")
    check(L.SimOpts().variant == "bt_ww_60" and B.SimOptions().variant == "bt_ww_60", "both run paths get the rotation")
    check(G.PlayedLabel() == "Fury, own rotation", "the menu row: " .. G.PlayedLabel())
    check(G.Main() == "damage" and G.ButtonText() == "For: Damage (pinned)", "the title bar says pinned: " .. G.ButtonText())
    -- The simulator runs the pin, and never a rotation its model does not list.
    local setup = ns.Sim.CurrentSetup(L.SimOpts())
    check(setup and setup.spec == "fury" and setup.variant == "bt_ww_60", "the setup is played as the pin")
    check(ns.Sim.HasVariant(setup, "bt_ww_60") and not ns.Sim.HasVariant(setup, "ms_ww"), "a rotation of another spec is not listed")
    -- Refusals.
    check(not G.SetPlayedAs("fury", "ms_ww"), "a rotation of another spec is refused")
    check(not G.SetPlayedAs(nil, "bt_ww_40"), "a rotation needs its spec")
    check(not G.SetPlayedAs("holy"), "a spec of another class is refused")
    -- The command.
    local printed = {}
    local oldPrint = ns.Print
    ns.Print = function(s) printed[#printed + 1] = plain(s) end
    L.Slash("loot", "playedas arms 2")
    spec, variant = G.PlayedAs()
    check(spec == "arms" and variant == "ms_slam", "/talod loot playedas arms 2")
    L.Slash("loot", "playedas")
    check(printed[#printed]:find("Arms, own rotation", 1, true) and #printed[#printed] <= 255, "it says the pin: " .. printed[#printed])
    L.Slash("loot", "playedas auto")
    check(G.PlayedAs() == nil and L.SimOpts() == nil and G.ButtonText() == "For: Damage", "back to Auto")
    ns.Print = oldPrint
    -- A tank's goal is the talents', whatever Damage is played as.
    local tns = tank()
    tns.LootGoals.SetPlayedAs("arms")
    check(tns.LootGoals.Main() == "survival", "a pinned Damage spec does not move the automatic goal")
end

-- Best in Slot: the spec chips give way to one Goal button (the same menu).
scenarios.loot_goals_bis_goal_line = function()
    local ns = tank({ arms = true })
    ns.Sim.PrintSpec = function() return "arms" end
    ns.LootGoals.Reset()
    local B, UI = ns.LootBis, ns.LootUI
    check(UI.ShowPage("bis", "Your gear"), "Best in Slot opens")
    local v = B.View()
    v.filterBtn:Fire("OnClick", "LeftButton")
    v.filter:Fill()
    check(v.filter.goal and v.filter.spec == nil, "a Goal button, no spec chips")
    local t = plain(v.filter.goal.label:GetText())
    check(t:find("^Damage") and t:find("played as Auto", 1, true), "the button: " .. t)
    ns.LootGoals.SetPlayedAs("fury")
    v.filter:Fill()
    t = plain(v.filter.goal.label:GetText())
    check(t:find("^Damage %(pinned%)") and t:find("played as Fury", 1, true), "it follows the pin: " .. t)
    v.filter.goal:Fire("OnClick", "LeftButton")   -- opens the Goal menu (no error)
end

-- The second goal beside the main one in list rows and the item detail (G2, D-2024).
scenarios.loot_goals_second_row = function()
    local ns = tank()
    local L, UI, Style = ns.Loot, ns.LootUI, ns.Style
    check(ns.LootGoals.Main() == "survival" and ns.LootGoals.Second() == "damage", "a tank: Survival, Damage beside it")
    local g2, _, goal = L.Gain2(STAM_CHEST)
    check(goal == "damage" and g2 ~= nil, "the second goal's gain, named")
    local g = L.Gain(STAM_CHEST)
    check(type(g) == "table" and g.goal == "survival", "the main gain is still Survival's")
    local spec = UI.DropSpec({ item = STAM_CHEST })
    check(spec.gain2 and spec.gain2.label == "Damage" and spec.gain2.gain.kind, "the row carries the second figure")
    local holder = CreateFrame("Frame", nil, UIParent)
    holder:SetSize(600, 44)
    local r = Style.ItemRow(holder)
    r:SetWidth(600)
    spec.loading, spec.name = false, "Stamina Chest"   -- the mock item has no name: drawn as loaded
    r:Set(spec)
    check(r.gain2Text:IsShown() and plain(r.gain2Text:GetText()):find("^Damage  "), "the second line: " .. tostring(r.gain2Text:GetText()))
    check(not r.gain2Text:GetText():find(Style.ToneHex("good"), 1, true), "the second figure is never coloured")
    -- Without a second goal the row is as before.
    ns.LootGoals.Set2("none")
    spec = UI.DropSpec({ item = STAM_CHEST })
    check(spec.gain2 == nil, "no second goal, no second figure")
    r:Set(spec)
    check(not r.gain2Text:IsShown(), "the second line hides")
    check(L.Gain2(STAM_CHEST) == nil, "no second gain")
    -- A damage dealer never gets one.
    local dns = tank({ arms = true })
    dns.Sim.PrintSpec = function() return "arms" end
    dns.LootGoals.Reset()
    check(dns.LootUI.DropSpec({ item = STAM_CHEST }).gain2 == nil, "an Arms warrior: one figure, as before")
end

-- Lighter armor (look §7, G2b): a tank's Survival gain says when the piece is lighter than the worn one.
scenarios.loot_goals_lighter_armor = function()
    local ns = tank()
    local L, G = ns.Loot, ns.LootGoals
    check(G.ArmorKind(LIGHT_CHEST) == 3 and G.ArmorKind(OLD_CHEST) == 4 and G.ArmorKind(RING_A) == nil, "armor kinds from the game")
    local g = L.Gain(LIGHT_CHEST)
    check(type(g) == "table" and g.lighter == "Mail" and g.lighterThan == "Plate", "mail over plate is lighter")
    check(G.LighterLine(g) == "Mail: lighter than the plate you wear. Its Survival already counts the lower armor.", G.LighterLine(g) or "no line")
    local same = L.Gain(STAM_CHEST)
    check(type(same) == "table" and not same.lighter, "plate over plate: no note")
    -- The row's tag, the tooltip line, the roll note's meta.
    local spec = ns.LootUI.DropSpec({ item = LIGHT_CHEST })
    local tagged = false
    for _, tg in ipairs(spec.tags) do if tg[1] == "lighter armor" and tg[2] == "plain" then tagged = true end end
    check(tagged, "the row's tag, plain tone")
    local more = {}
    L.GainSection({ Pair = function() end, More = function(_, s) more[#more + 1] = plain(s) end }, LIGHT_CHEST)
    local said = false
    for _, m in ipairs(more) do if m:find("^Mail: lighter than the plate") then said = true end end
    check(said, "the tooltip says it: " .. table.concat(more, " | "))
    local a = L.RollAdvice and L.RollAdvice(LIGHT_CHEST)
    if a and a.label then check(a.label:find("lighter armor", 1, true), "the roll note's meta: " .. a.label) end
    -- Damage goal: no note (only the tank goal weighs armor).
    G.Set("damage")
    local dg = L.Gain(LIGHT_CHEST)
    check(dg == ns.UNKNOWN or not dg.lighter, "Damage: no lighter-armor note")
end

-- Home: once when the talents' goal moves (G2b, D-2025).
scenarios.loot_goals_home_note = function()
    local ns = tank()
    local G, L = ns.LootGoals, ns.Loot
    check(not G.NoticeDue(), "nothing before the gains have read you")
    L.Gain(STAM_CHEST)
    check(not G.NoticeDue() and L.PageOption("lootGoalSeen") == "survival", "the first look sets the baseline quietly")
    check(not G.NoticeDue(), "the same talents: no note")
    -- The talents move to Arms: Automatic follows, said once.
    ns.Sim.PrintSpec = function() return "arms" end
    G.Forget()
    check(G.NoticeDue() and G.HOME_NOTE.headline == "Loot now rates gear for Damage", "automatic moved: " .. G.HOME_NOTE.headline)
    check(ns.Nav.HomeNoteDue() == G.HOME_NOTE or ns.Nav.HomeNoteDue() ~= nil, "a Home note is due")
    G.HOME_NOTE.buttons[2].onClick()
    check(not G.NoticeDue(), "Got it: said once")
    -- A picked goal stays; the note says the talents point elsewhere.
    check(G.Set("damage"), "Damage picked")
    ns.Sim.PrintSpec = function() return "prot" end
    G.Forget()
    check(G.NoticeDue() and G.HOME_NOTE.headline == "Your talents now point to Survival (tank)"
        and G.HOME_NOTE.sub:find("still rates gear for Damage", 1, true), "picked goal kept: " .. G.HOME_NOTE.headline)
    G.HOME_NOTE.buttons[1].onClick()
    check(not G.NoticeDue(), "Change: said once")
    -- A damage dealer's class (one goal) never gets it.
    MOCK.class = "MAGE"
    G.Reset()
    check(not G.NoticeDue(), "a mage: no note")
end

-- Search results: the gain column is named after a goal other than Damage (G2b, D-2026).
scenarios.loot_goals_column_header = function()
    local ns = tank()
    local UI = ns.LootUI
    ns.Loot.Open()
    UI.ShowAll("scarlet")
    for _ = 1, 40 do MOCK.Tick(0.05) end
    UI.Refresh()
    local rv = UI.Views().results
    local seen
    local real = rv.list.SetColumns
    rv.list.SetColumns = function(self, cols, noDraw) seen = cols return real(self, cols, noDraw) end
    rv.layout = nil
    for _, chip in ipairs({ "all", "item" }) do
        UI.state.chip = chip
        seen = nil
        rv.layout = nil
        UI.Refresh()
        check(seen and seen[1] == "Survival", chip .. ": the column reads Survival: " .. tostring(seen and seen[1]))
        check(rv.list.colWidths[1] >= 56, chip .. ": wide enough: " .. tostring(rv.list.colWidths[1]))
    end
    -- Damage: the column is "Gain" again.
    ns.LootGoals.Set("damage")
    seen = nil
    rv.layout = nil
    UI.Refresh()
    check(seen and seen[1] == "Gain", "Damage: Gain")
    rv.list.SetColumns = real
end
