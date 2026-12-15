-- Guessed inputs never reach you as a firm figure: what a gain stands on that
-- the game did not say (unread talents, weapon skill taken as level x 5, spell
-- ranks by level, a weapon worked back from the sheet, unread mana regen, a
-- stand-in pet, an unread ranged crit, a guessed spec) is a gain flag
-- (Sim.SetupGainFlags), and the gain is "partly unknown" (the cell's "±?", the
-- roll note's Gain partly unknown with why); an item effect or stat the gain
-- does not count marks it "+?" (the new item) or "−?" (the one you wear); a
-- getter that answers nothing refuses the run ("?"). The same inputs read from
-- the game: firm, as before. The target (your level) is said, never marked.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local APPROX, PM, MINUS = "\226\137\136", "\194\177", "\226\136\146"

local SWORD, RING_A, RING_B, RING_NEW, RING_HASTE, RING_RATING = 990901, 990902, 990903, 990904, 990905, 990906
local RING_HITR = 990907
-- Generated rows (LootData): Master Dragonslayer's Ring (Stamina, two equip effects), Monkey Ring
-- (Agility only), Hand of Justice (a modelled proc and an equip effect), Ironfoe (a modelled
-- proc only), Scarlet Boots (a set piece, no effect).
local MDR, MONKEY, HOJ, IRONFOE, SCARLET = 19384, 6748, 11815, 11684, 10332
-- A ring the client has loaded: its stats without its equip effect, and its Equip spell (no
-- generated row: MDR's row says Forever gives its effects as stats, so it cannot stand in).
local EQ_RING = 990960
local function loadEqRing()
    MOCK.items[EQ_RING] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STAMINA_SHORT = 14 },
        spell = { "Equip", 15464 } }
    MOCK.tooltipLines[EQ_RING] = { "+14 Stamina", "Equip: Your attacks sometimes do something no stat says." }
end

-- A level 60 warrior with a 2H sword and rings of +4 and +8 Strength. known: the game gives
-- every input (a spellbook that answers, weapon skill, the sword's damage line, rage).
local function warrior(known)
    local ns = boot(16001, { playerLevel = 60 })
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    MOCK.units.player.powerType = 1
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[SWORD] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.items[RING_A] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 4 } }
    MOCK.items[RING_B] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 8 } }
    MOCK.items[RING_NEW] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    MOCK.items[RING_HASTE] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER",
        stats = { ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_HASTE_RATING_SHORT = 12 } }
    MOCK.items[RING_RATING] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER",
        stats = { ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_CRIT_RATING_SHORT = 1 } }
    MOCK.items[RING_HITR] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER",
        stats = { ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_HIT_RATING_SHORT = 1 } }
    MOCK.equipped[16] = MOCK.ItemLink(SWORD, "Big Sword")
    MOCK.equipped[11] = MOCK.ItemLink(RING_A, "Ring A")
    MOCK.equipped[12] = MOCK.ItemLink(RING_B, "Ring B")
    if known then
        -- The spellbook answers: Mortal Strike known (Arms, no guessed spec), nothing else.
        IsPlayerSpell = function(id) return id == 12294 end
        UnitAttackBothHands = function() return 300, 0, 300, 0 end
        MOCK.tooltipLines[SWORD] = { "180 - 270 Damage", "Speed 3.60" }
    end
    ns.Sim.Invalidate()
    return ns
end

local DPS = 500
local WEIGHTS = { str = { w = 1.0, err = 0.01 }, agi = { w = 0.8, err = 0.01 }, sta = { w = 0, err = 0.01 },
    ap = { w = 0.5, err = 0.01 }, crit = { w = 10, err = 0.1 } }
local function saveRun(ns, gains)
    local Sim = ns.Sim
    local fp, mv = Sim.Fingerprint()
    check(fp ~= nil, "a fingerprint for the mock warrior: " .. tostring(mv))
    Sim.Save({ fp = fp, model = mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {},
        gains = gains or {}, weights = WEIGHTS })
    ns.Data.Changed("lootSim")
    return fp, mv
end

local function words(flags)
    local out = {}
    for w in tostring(flags or ""):gmatch("[^;]+") do out[w] = true end
    return out
end

-- A roll frame of the game's, shown, for roll `id`.
local function rollFrame(i, id)
    local f = _G["GroupLootFrame" .. i]
    if type(f) ~= "table" or type(f.Show) ~= "function" then f = CreateFrame("Frame", "GroupLootFrame" .. i, UIParent) end
    _G["GroupLootFrame" .. i] = f
    f.rollID = id
    f:Show()
    return f
end

-- The roll note's advice for item `id` (no roll frame needed: RollAdvice reads the roll's link).
local function advice(ns, id)
    GetLootRollItemLink = function(r) return r == 31 and MOCK.ItemLink(id, "Rolled") or nil end
    GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, false, true, true, false end
    return ns.Loot.RollAdvice(31)
end

---------------------------------------------------------------------------
-- The setup's guesses are gain flags (talents, weapon skill, spell ranks, the weapon from the
-- sheet); read from the game, none (the target is said: "tgt", never a mark).
---------------------------------------------------------------------------
scenarios.sim_guesses_setup_flags = function()
    local ns = warrior(false)
    local Sim = ns.Sim
    local setup, why = Sim.CurrentSetup()
    check(setup ~= nil, "a setup: " .. tostring(why))
    local w = words(Sim.SetupGainFlags(setup))
    check(w.tal, "talents unread (no spellbook, no tree): flagged")
    check(w.skill and setup.sources.skill == "level", "weapon skill taken as level x 5: flagged")
    check(w.spl, "spell ranks by level (no spellbook): flagged")
    check(w.wpn and setup.mh.source:find("sheet", 1, true), "the sword worked back from the sheet: flagged")
    check(w.tgt, "the target (your level) is a flag too")
    check(Sim.GUESS.tal and Sim.GUESS.skill and Sim.GUESS.spl and Sim.GUESS.wpn and Sim.GUESS.tgt == false,
        "talents, skill, spells and weapon mark the gain; the target is only said")
    -- The same character with every input read: none of them.
    ns = warrior(true)
    Sim = ns.Sim
    setup, why = Sim.CurrentSetup()
    check(setup ~= nil, "a setup with the inputs read: " .. tostring(why))
    w = words(Sim.SetupGainFlags(setup))
    check(not (w.tal or w.skill or w.spl or w.wpn or w.regen or w.pet), "all read: no guess flag (" .. tostring(Sim.SetupGainFlags(setup)) .. ")")
    check(setup.sources.skill == "game" and setup.mh.source == "game", "skill and weapon from the game")
    -- Each source on its own (a hunter's ranged skill and pet, a mana user's regen).
    for _, case in ipairs({ { "talents", nil, "tal" }, { "rangedSkill", "level", "skill" }, { "pet", "generated", "pet" },
        { "regen", "unknown", "regen" }, { "pet", "game (damage % assumed)", "pet" } }) do
        local key, value, word = case[1], case[2], case[3]
        local keep = setup.sources[key]
        setup.sources[key] = value
        check(words(Sim.SetupGainFlags(setup))[word], key .. " " .. tostring(value) .. ": flag " .. word)
        setup.sources[key] = keep
        check(not words(Sim.SetupGainFlags(setup))[word], key .. " read: no flag " .. word)
    end
    -- A hand-built setup (no game read) carries none.
    check(Sim.SetupGainFlags({ class = "WARRIOR", sources = { skill = "level" } }) == nil, "a hand-built setup: no guess")
end

-- Mana regen the game did not give (a mage): counted as 0 before, now flagged; given: none.
scenarios.sim_guesses_regen = function()
    local ns = warrior(true)
    local Sim = ns.Sim
    MOCK.class = "MAGE"
    MOCK.units.player.powerType = 0
    UnitPowerMax = function() return 6000 end
    GetManaRegen = nil
    local setup, why = Sim.CurrentSetup({ spec = next(Sim.ModelFor("MAGE").specs) })
    check(setup ~= nil, "a mage setup: " .. tostring(why))
    check(words(Sim.SetupGainFlags(setup)).regen, "regen unread: flagged")
    GetManaRegen = function() return 20, 5 end
    setup = Sim.CurrentSetup({ spec = next(Sim.ModelFor("MAGE").specs) })
    check(setup and not words(Sim.SetupGainFlags(setup)).regen, "regen read: no flag")
end

-- A getter that works but answers nothing (hit, spell power): unread, the run refused ("?"),
-- never a confident 0.
scenarios.sim_guesses_nil_getter = function()
    local ns = warrior(true)
    local Sim = ns.Sim
    GetHitModifier = function() return nil end
    local setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "unreadable", "hit answered nothing: refused (" .. tostring(why) .. ")")
    check(ns.Loot.Gain(RING_NEW) == ns.UNKNOWN, "the gain: ?")
    GetHitModifier = function() return 0 end
    Sim.Invalidate()
    setup, why = Sim.CurrentSetup()
    check(setup ~= nil, "hit 0 read: a setup (" .. tostring(why) .. ")")
    -- A caster's spell power.
    MOCK.class = "MAGE"
    MOCK.units.player.powerType = 0
    UnitPowerMax = function() return 6000 end
    GetManaRegen = function() return 20, 5 end
    GetSpellBonusDamage = function() return nil end
    setup, why = Sim.CurrentSetup({ spec = next(Sim.ModelFor("MAGE").specs) })
    check(setup == nil and why == "unreadable", "spell power answered nothing: refused (" .. tostring(why) .. ")")
    GetSpellBonusDamage = function() return 300 end
    setup, why = Sim.CurrentSetup({ spec = next(Sim.ModelFor("MAGE").specs) })
    check(setup ~= nil, "spell power read: a setup (" .. tostring(why) .. ")")
end

---------------------------------------------------------------------------
-- On the gain: a guessed input marks every place "partly unknown" with why; read, firm.
---------------------------------------------------------------------------
scenarios.sim_guesses_gain_marked = function()
    local ns = warrior(false)
    local L = ns.Loot
    saveRun(ns)
    local g = L.Gain(RING_NEW)
    check(g ~= ns.UNKNOWN and g.est and g.guess, "a guessed setup: the gain carries its guesses (" .. tostring(g.guess) .. ")")
    local w = words(g.guess)
    check(w.tal and w.skill and w.spl and w.wpn and not w.tgt, "talents, skill, spells, weapon (not the target)")
    local cell = L.GainCell(RING_NEW)
    check(cell ~= ns.UNKNOWN and plain(cell.tag) == APPROX .. " +1.2% " .. PM .. "?", "the cell: " .. tostring(cell.tag))
    local long = plain(L.GainLong(g))
    check(long:find("your talents can't be read", 1, true) and long:find("weapon skill assumed", 1, true),
        "the long line says why: " .. long)
    check(not long:find("\1", 1, true) and long:find("  \194\183  weapon skill", 1, true),
        "the reasons joined by a middle dot, no control bytes: " .. long)
    local a = advice(ns, RING_NEW)
    check(a and a.partial and a.verdict.key == "partly" and a.state == "call", "the roll note: partly unknown, your call")
    check(a.figure and a.figure.mark == " " .. PM .. " ?", "the roll note's mark: " .. tostring(a.figure and a.figure.mark))
    -- Line 2: the reason that may move the gain most (unread talents, before the guessed spec);
    -- every reason in order for the hover.
    check(a.label == "your talents can't be read (counted as none)", "line 2 says why: " .. tostring(a.label))
    local want = { "your talents can't be read (counted as none)", "which spec? (guessed from your talents)",
        "weapon damage taken from your character sheet", "weapon skill assumed maxed (yours may be lower)",
        "spell ranks assumed (the best your level can know)" }
    check(#a.reasons == #want, "every reason: " .. table.concat(a.reasons, " | "))
    for i, w in ipairs(want) do check(a.reasons[i] == w, "reason " .. i .. ": " .. tostring(a.reasons[i])) end
    -- The note's hover lists them all, one per line, in the unknown tone.
    local lines = {}
    GameTooltip.SetText = function(_, t) lines[#lines + 1] = { text = t } end
    GameTooltip.AddLine = function(_, t, r, g2, b) lines[#lines + 1] = { text = t, c = { r, g2, b } } end
    -- The hover lists them under its Gain pair, each a line of its own (a pair's right side).
    GameTooltip.AddDoubleLine = function(_, l, v, lr, lg, lb, r, g2, b) lines[#lines + 1] = { text = v, label = l, c = { r, g2, b } } end
    local f = rollFrame(1, 31)
    check(ns.Loot.ShowRollNote(31), "a roll note")
    local n = ns.Loot.RollNoteFor(f)
    n:GetScript("OnEnter")(n)
    local tone, found = ns.GetColor("unknown"), 0
    for _, l in ipairs(lines) do
        for _, w in ipairs(want) do
            if l.text == w and l.c and l.c[1] == tone[1] and l.c[2] == tone[2] and l.c[3] == tone[3] then found = found + 1 end
        end
    end
    check(found == #want, "the hover: each reason on its own line in the unknown tone (" .. found .. ")")
    -- A sim result saved before the words existed (no flags) is marked by the current setup's.
    local fp, mv = ns.Sim.Fingerprint()
    ns.Sim.Save({ fp = fp, model = mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        gains = { { item = RING_NEW, slot = 11, pct = 2.5, err = 0.2, dps = 12.5 } } })
    ns.Data.Changed("lootSim")
    g = L.Gain(RING_NEW)
    check(g ~= ns.UNKNOWN and not g.est and words(g.guess).tal, "a simulated gain: marked as well")
    check(plain(L.GainCell(RING_NEW).tag) == "+2.5% " .. PM .. "?", "its cell: " .. L.GainCell(RING_NEW).tag)
end

scenarios.sim_guesses_gain_firm = function()
    local ns = warrior(true)
    local L = ns.Loot
    saveRun(ns)
    local g = L.Gain(RING_NEW)
    check(g ~= ns.UNKNOWN and g.est and not g.guess and not g.effect and not g.wornEffect, "every input read: no mark")
    check(plain(L.GainCell(RING_NEW).tag) == APPROX .. " +1.2%", "the cell: " .. L.GainCell(RING_NEW).tag)
    -- The target is said in the item detail and the hover, never a list's note.
    local said = g.guessR and g.guessR.said
    check(said == "against a typical target of your level", "the target said: " .. tostring(said))
    check(not (g.note or ""):find("target", 1, true), "never in the gain's note: " .. tostring(g.note))
    ns.LootUI.ShowItem(RING_NEW)
    local facts = plain(ns.LootUI.Frame().pane.facts:GetText())
    check(facts:find("against a typical target of your level", 1, true), "the item detail says it: " .. facts)
    check(not L.GainCell(RING_NEW).tag:find("target", 1, true), "never in a list's cell")
    local tip = {}
    local rec = { AddDoubleLine = function(_, l, v) tip[#tip + 1] = tostring(l) .. "=" .. tostring(v) end,
        AddLine = function(_, t) tip[#tip + 1] = tostring(t) end, SetText = function(_, t) tip[#tip + 1] = tostring(t) end,
        Show = function() end }
    ns.Tooltip.ItemLines(rec, RING_NEW)
    check(plain(table.concat(tip, " | ")):find("against a typical target of your level", 1, true), "the hover says it")
    local a = advice(ns, RING_NEW)
    check(a and not a.partial and a.verdict.key == "up" and a.state ~= "call",
        "the roll note: a firm answer (" .. tostring(a and a.verdict.key) .. ", " .. tostring(a and a.state) .. ")")
end

---------------------------------------------------------------------------
-- What of an item a gain does not count: every effect of its generated row (not the first
-- alone), a modelled proc counted once, a stat key the simulator does not know or a rating
-- taken as a percent. The new item's: "+?"; the one you wear: "−?".
---------------------------------------------------------------------------
scenarios.sim_guesses_item_effects = function()
    local ns = warrior(true)
    local Sim, L = ns.Sim, ns.Loot
    -- Master Dragonslayer's Ring: Forever gives its two equip effects (+AP, +hit) as stats (the row's "x"
    -- token), not known until the client loads it.
    check(Sim.ItemGuess(MDR) == "stat", "two equip effects given as stats: not known until it loads")
    check(Sim.ItemGuess(MONKEY) == nil, "stats only: all counted")
    check(Sim.ItemGuess(HOJ) == "equip", "a modelled proc and an equip effect: the equip effect is not counted")
    check(Sim.ItemGuess(IRONFOE) == nil and Sim.ItemGuess(IRONFOE, nil, true) == nil,
        "a modelled proc alone: counted by a simulation and by the weights estimate (Sim.ProcEstimate)")
    -- A set piece: its bonus needs other pieces. None of the set worn: the weights' figure is its
    -- whole gain. Another piece worn (the Scarlet Belt): its bonus counted by a simulation, not by
    -- the weights estimate. The belt itself, the only piece you wear, completes nothing.
    check(Sim.ItemGuess(SCARLET, nil, true) == nil, "a set piece, none of its set worn: no set mark")
    local BELT = 10329
    MOCK.items[BELT] = { classID = 4, subclassID = 2, equipLoc = "INVTYPE_WAIST", stats = { ITEM_MOD_AGILITY_SHORT = 5 } }
    MOCK.equipped[6] = MOCK.ItemLink(BELT, "Scarlet Belt")
    Sim.Invalidate()
    check(Sim.ItemGuess(SCARLET) == nil and Sim.ItemGuess(SCARLET, nil, true) == "set",
        "a set piece with another of its set worn: its bonus counted by a simulation, not by the weights estimate")
    check(Sim.ItemGuess(BELT, MOCK.equipped[6], true, true) == nil, "the only piece of its set you wear: no set mark")
    check(Sim.ItemGuess(RING_HASTE) == "stat", "a stat key the simulator does not know: not counted")
    local k, name = Sim.ItemGuess(RING_RATING)
    check(k == "rating" and name == "crit", "a rating counted as a percent: its own kind, named (" .. tostring(k) .. ", " .. tostring(name) .. ")")
    check(Sim.ItemGuess(RING_NEW) == nil, "plain Strength: counted")
    saveRun(ns)
    -- The generated ring (the client does not have it): the gain says so, "+?".
    local g = L.Gain(MDR)
    check(g ~= ns.UNKNOWN and g.effect and g.effectKind == "stats", "MDR: its Forever stats not known yet (" .. tostring(g and g.effectKind) .. ")")
    check(plain(L.GainCell(MDR).tag):sub(-3) == " +?", "MDR's cell: " .. L.GainCell(MDR).tag)
    -- Rolled, an item the client has loaded: its stats without the equip effect, and its Equip spell.
    loadEqRing()
    ns.Sim.Invalidate()
    ns.Data.Changed("lootSim")
    local a = advice(ns, EQ_RING)
    check(a and a.partial and a.label == "its equip effect is not counted", "the roll note says why: " .. tostring(a and a.label))
    MOCK.items[EQ_RING] = nil
    ns.Sim.Invalidate()
    ns.Data.Changed("lootSim")
    check(not L.Gain(MONKEY).effect and not L.GainCell(MONKEY).tag:find("?", 1, true), "Monkey Ring: firm " .. L.GainCell(MONKEY).tag)
    g = L.Gain(RING_HASTE)
    check(g ~= ns.UNKNOWN and g.effect and g.effectKind == "stat" and g.note:find("one of its stats is not counted", 1, true),
        "the haste ring: a stat not counted (" .. tostring(g.note) .. ")")
    a = advice(ns, RING_HASTE)
    check(a and a.label == "one of its stats is not counted", "the roll note: " .. tostring(a and a.label))
    -- A set piece rated by the estimate: "+?"; by its own simulation: firm.
    g = L.Gain(SCARLET)
    check(g ~= ns.UNKNOWN and g.est and g.effect and g.effectKind == "set", "Scarlet Boots, estimate: set bonus not counted")
    local fp, mv = Sim.Fingerprint()
    Sim.Save({ fp = fp, model = mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        gains = { { item = SCARLET, slot = 8, pct = 0.8, err = 0.1, dps = 4 } } })
    ns.Data.Changed("lootSim")
    g = L.Gain(SCARLET)
    check(g ~= ns.UNKNOWN and not g.est and not g.effect, "Scarlet Boots, simulated: firm")
end

-- With the client tables' decode of each effect spell (SimData fx, in the simulator data's own
-- format), an effect is marked only when it may move your class's damage: spell power or an
-- effect with nothing to count is not marked for a warrior; attack power is. A mage the other
-- way. Without the decode every effect is marked.
scenarios.sim_guesses_fx_narrows = function()
    local ns = warrior(true)
    local Sim, L = ns.Sim, ns.Loot
    local SPLINTHIDE, WRATH, BEASTIAL = 11685, 16966, 11686     -- equip 9415, 18185, 9336 (generated rows)
    local c = Sim.ClientData()
    local fx0, itemFx0 = c.fx, c.itemFx
    c.fx, c.itemFx = nil, nil
    Sim.ResetRowUncounted()
    check(Sim.ItemGuess(SPLINTHIDE) == "equip" and Sim.ItemGuess(WRATH) == "equip" and Sim.ItemGuess(BEASTIAL) == "equip",
        "no decode: every effect marked")
    c.fx = { [9415] = "s:sp=9", [18185] = "n", [9336] = "s:ap=30,rap=30" }
    Sim.ResetRowUncounted()
    check(Sim.ItemGuess(SPLINTHIDE) == nil, "a warrior: spell power is nothing to count")
    check(Sim.ItemGuess(WRATH) == nil, "an effect with nothing to count against a dummy: not marked")
    check(Sim.ItemGuess(BEASTIAL) == "equip", "a warrior: attack power the row leaves out is marked")
    saveRun(ns)
    local g = L.Gain(SPLINTHIDE)
    check(g ~= ns.UNKNOWN and not g.effect and L.GainClass(g) ~= "partly", "its gain: nothing left out (" .. L.GainClass(g) .. ")")
    MOCK.class = "MAGE"
    Sim.ResetRowUncounted()
    check(Sim.ItemGuess(SPLINTHIDE) == "equip" and Sim.ItemGuess(BEASTIAL) == nil, "a mage: spell power marked, attack power not")
    MOCK.class = "WARRIOR"
    Sim.ResetRowUncounted()
    -- The client's own list (itemFx) wins over the row's: no effect there, nothing marked.
    c.itemFx = { [BEASTIAL] = "" }
    Sim.ResetRowUncounted()
    check(Sim.ItemGuess(BEASTIAL) == nil, "the client's list has no effect: not marked")
    c.fx, c.itemFx = fx0, itemFx0
    Sim.ResetRowUncounted()
end

-- A loaded item: the client's answer wins over the generated row (Forever gives many Equip
-- spells as stats). No Use or Equip spell from the client: no mark; one it gives: marked.
scenarios.sim_guesses_loaded_item_wins = function()
    local ns = warrior(true)
    local Sim = ns.Sim
    check(Sim.ItemGuess(MDR) == "stat", "not loaded: the row's Forever stats marked")
    MOCK.items[MDR] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER",
        stats = { ITEM_MOD_STAMINA_SHORT = 14, ITEM_MOD_ATTACK_POWER_SHORT = 48, ITEM_MOD_HIT_RATING_SHORT = 1 } }
    local k = Sim.ItemGuess(MDR, MOCK.ItemLink(MDR, "Master Dragonslayer's Ring"))
    check(k ~= "equip", "loaded, no spell from the client: no effect mark (" .. tostring(k) .. ")")
    local ring = 990909
    MOCK.items[ring] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 5 },
        spell = { "Equip", 99999 } }
    check(Sim.ItemGuess(ring, MOCK.ItemLink(ring, "Ring")) == "equip", "loaded with a spell the client gives: marked")
end

-- The worn item's: the client has it (cached: its stat table without the equip effects), "−?".
scenarios.sim_guesses_worn_effect = function()
    local ns = warrior(true)
    local L = ns.Loot
    -- The client has it: its stats without the equip effects, and its Equip spell.
    loadEqRing()
    MOCK.equipped[11] = MOCK.ItemLink(EQ_RING, "Odd Ring")
    ns.Sim.Invalidate()
    saveRun(ns)
    local g = L.Gain(RING_NEW)
    check(g ~= ns.UNKNOWN and g.slot == 11 and g.wornEffect and not g.effect, "against the worn ring: its effect not counted")
    local tag = plain(L.GainCell(RING_NEW).tag)
    check(tag:sub(-(#MINUS + 2)) == " " .. MINUS .. "?", "the cell: " .. tag)
    local a = advice(ns, RING_NEW)
    check(a and a.label == "your worn item's effect is not counted", "the roll note (equip effect): " .. tostring(a and a.label))
    -- A worn ring with a stat the simulator does not know: its own line.
    MOCK.equipped[11] = MOCK.ItemLink(RING_HASTE, "Haste Ring")
    MOCK.items[RING_HASTE].stats = { ITEM_MOD_HASTE_RATING_SHORT = 12 }
    ns.Sim.Invalidate()
    saveRun(ns)
    a = advice(ns, RING_NEW)
    check(a and a.label == "one of your worn item's stats is not counted", "the roll note (worn stat): " .. tostring(a and a.label))
    -- The cached ring as the new item: its equip effect is still not in the stat table: "+?".
    g = L.Gain(EQ_RING)
    check(g ~= ns.UNKNOWN and g.effect, "the cached ring: effect not counted")
end

-- A rating is counted, at an assumed rate (a percent): neither "not counted" nor firm. The new
-- item's and the worn one's are marked "±?" (the rate may be too high or too low), with their stat.
scenarios.sim_guesses_rating = function()
    local ns = warrior(true)
    local L = ns.Loot
    saveRun(ns)
    local g = L.Gain(RING_HITR)
    check(g ~= ns.UNKNOWN and g.effect and g.effectKind == "rating", "the hit-rating ring: a rating (" .. tostring(g and g.effectKind) .. ")")
    check(g.note and g.note:find("hit rating counted at an assumed rate", 1, true) and not g.note:find("not counted", 1, true),
        "its note: " .. tostring(g.note))
    local tag = plain(L.GainCell(RING_HITR).tag)
    check(tag:sub(-(#PM + 2)) == " " .. PM .. "?", "the cell: either way, " .. tag)
    local a = advice(ns, RING_HITR)
    check(a and a.partial and a.label == "hit rating counted at an assumed rate", "the roll note: " .. tostring(a and a.label))
    check(a.figure and a.figure.mark == " " .. PM .. " ?", "its mark: " .. tostring(a.figure and a.figure.mark))
    -- Worn: the hit-rating ring against a plain one.
    MOCK.equipped[11] = MOCK.ItemLink(RING_HITR, "Hit Ring")
    MOCK.equipped[12] = MOCK.ItemLink(RING_HITR, "Hit Ring")
    ns.Sim.Invalidate()
    saveRun(ns)
    a = advice(ns, RING_NEW)
    check(a and a.label == "worn hit rating counted at an assumed rate", "worn: " .. tostring(a and a.label))
    tag = plain(L.GainCell(RING_NEW).tag)
    check(tag:sub(-(#PM + 2)) == " " .. PM .. "?", "worn: the cell either way, " .. tag)
end

-- "pet" marks the gain: a gain saved with it is partly unknown (drop the word from Sim.GUESS and
-- this fails).
scenarios.sim_guesses_pet_marks = function()
    local ns = warrior(true)
    local L = ns.Loot
    local fp, mv = saveRun(ns)
    ns.Sim.Save({ fp = fp, model = mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        gains = { { item = RING_NEW, slot = 11, pct = 2.5, err = 0.2, dps = 12.5, flags = "pet" } } })
    ns.Data.Changed("lootSim")
    local g = L.Gain(RING_NEW)
    check(g ~= ns.UNKNOWN and words(g.guess).pet, "a gain run with a stand-in pet: marked (" .. tostring(g.guess) .. ")")
    check(plain(L.GainCell(RING_NEW).tag) == "+2.5% " .. PM .. "?", "its cell: " .. L.GainCell(RING_NEW).tag)
    check(plain(L.GainLong(g)):find("pet not out (a stand-in pet counted)", 1, true), "it says why")
end

-- A cached fingerprint follows its inputs: a getter that stops answering refuses the gain on the
-- next check (within Sim.PROBE_EVERY), no gear event needed; when it reads again, the gain is back.
scenarios.sim_guesses_print_follows_reads = function()
    local ns = warrior(true)
    local L = ns.Loot
    saveRun(ns)
    check(L.Gain(RING_NEW) ~= ns.UNKNOWN, "read: a gain")
    GetHitModifier = function() return nil end
    MOCK.Tick(ns.Sim.PROBE_EVERY + 0.5)
    local g, why = L.Gain(RING_NEW)
    check(g == ns.UNKNOWN and why == "unreadable", "hit stopped reading: ? (" .. tostring(why) .. ")")
    GetHitModifier = function() return 0 end
    MOCK.Tick(ns.Sim.PROBE_EVERY + 0.5)
    check(L.Gain(RING_NEW) ~= ns.UNKNOWN, "it reads again: the gain is back")
end

-- A hunter's pet out, its damage percent unread (taken as 1): the pet word; read: none.
scenarios.sim_guesses_pet_percent = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.units.player.level = 60
    MOCK.class = "HUNTER"
    MOCK.items[19350] = { classID = 2, subclassID = 2, equipLoc = "INVTYPE_RANGED", stats = { ITEM_MOD_AGILITY_SHORT = 10 } }
    MOCK.equipped[18] = MOCK.ItemLink(19350, "Big Bow")
    local petPct = nil
    UnitDamage = function(unit)
        if unit == "pet" then return 80, 110, nil, nil, 0, 0, petPct end
        return 100, 150, nil, nil, 0, 0, 1
    end
    UnitAttackSpeed = function() return 2.0 end
    UnitRangedDamage = function() return 2.6, 280, 380, 0, 0, 1 end
    GetRangedCritChance = function() return 12 end
    UnitRangedAttack = function() return 300, 0 end
    UnitRangedAttackPower = function() return 1000, 0, 0 end
    MOCK.units.pet = { exists = true, level = 60 }
    local setup, why = Sim.CurrentSetup()
    check(setup and setup.pet and setup.pet.mul == 1, "the pet out, its percent taken as 1 (" .. tostring(why) .. ")")
    check(words(Sim.SetupGainFlags(setup)).pet, "the unread percent: flagged pet")
    petPct = 1.25
    setup = Sim.CurrentSetup()
    check(setup and setup.pet.source == "game" and not words(Sim.SetupGainFlags(setup)).pet, "the percent read: no pet flag")
end

---------------------------------------------------------------------------
-- One marked gain (a guessed setup: talents, skill, spells, weapon unread) through every display
-- and every decision: each display's text carries its mark ("±?"), none shows it green, and
-- nothing counts it as a firm upgrade (Loot.GainClass is the one classification).
---------------------------------------------------------------------------
scenarios.sim_guesses_every_path_marked = function()
    local ns = warrior(false)
    local L, UI, Style = ns.Loot, ns.LootUI, ns.Style
    saveRun(ns)
    local g = L.Gain(RING_NEW)
    check(g ~= ns.UNKNOWN and g.guess, "a guessed gain")
    local MARK = PM .. "?"
    local function marked(text, where)
        local p = plain(text)
        check(p:find(MARK, 1, true) or p:find(PM .. " ?", 1, true), where .. " carries the mark: " .. p)
        check(not tostring(text):find(Style.ToneHex("good"), 1, true), where .. " is not green")
    end
    -- The classification and every decision.
    check(L.GainClass(g) == "partly" and L.GainTone(g) ~= "good", "partly unknown, never good")
    check(not UI.IsUpgrade(RING_NEW) and not UI.IsUp(g), "never a firm upgrade")
    local alert = L.AlertGain(g)
    marked(alert, "the wishlist alert")
    check(not alert:find("upgrade", 1, true), "the alert never says upgrade: " .. plain(alert))
    L.PageOption("upgrades", true)
    local counter = {}
    local kept = UI.UsableRows({ { item = RING_NEW } }, counter)
    check(#kept == 1 and counter.partlyUp == 1 and (counter.notUp or 0) == 0, "Upgrades only keeps it, counted partly unknown")
    L.PageOption("upgrades", false)
    UI.Candidates = function(_, source) if source and source ~= "all" and source ~= "dungeon" then return {} end
        return { { item = RING_NEW, chance = 10, from = 0, where = "Hollow", source = "dungeon", kind = "boss", slot = "INVTYPE_FINGER" } } end
    L.GainKey = function() return "every-path" end
    local rows = UI.Upgrades(60, "all", "all")
    check(rows.up == 0 and rows.partly == 1, "the counts: partly unknown, not an upgrade (" .. rows.up .. "/" .. tostring(rows.partly) .. ")")
    check(#UI.NextUpgrades(rows, 5) == 0, "Next upgrades: not listed as firm")
    L.Drops = function(kind, id) if kind == "instance" and id == 9301 then return { { item = RING_NEW, chance = 10, from = 0 } } end return {} end
    L.Quests = function() return {} end
    local e = UI.ScorePlace({ id = 9301, name = "Hollow", minLevel = 55, maxLevel = 60 }, 60, "Alliance")
    check(e.ups == 0 and e.partly == 1 and e.score == 0, "best place: not scored, counted partly unknown")
    local pin = UI.PlaceGainWords(e)
    check(pin[2] ~= "good" and plain(pin[1]) == "1 partly unknown", "the pin: " .. plain(pin[1]))
    -- Every display.
    marked(L.GainCell(RING_NEW).tag, "the list cell")
    marked(L.GainFigure(g), "the figure")
    marked(L.GainLong(g), "the long line")
    local gt = Style.GainText(UI.GainSpec(RING_NEW))
    marked((gt.text or "") .. (gt.mark or "") .. (gt.tag and gt.tag[1] or ""), "the item rows (GainSpec, Style.GainText)")
    if ns.LootBis then marked((ns.LootBis.GainText(RING_NEW, 11)), "the Best in Slot cell") end
    local tip = {}
    local rec = { AddDoubleLine = function(_, l, v) tip[#tip + 1] = tostring(l) .. "=" .. tostring(v) end,
        AddLine = function(_, t) tip[#tip + 1] = tostring(t) end, SetText = function(_, t) tip[#tip + 1] = tostring(t) end,
        Show = function() end }
    ns.Tooltip.ItemLines(rec, RING_NEW)
    local gainLine
    for _, l in ipairs(tip) do if l:find("^Gain for you=") then gainLine = l end end
    marked(gainLine or "(none)", "the item tooltip")
    ns.LootUI.ShowItem(RING_NEW)
    local facts = ns.LootUI.Frame().pane.facts:GetText() or ""
    local paneGain = facts:match("Gain[^\n]*") or ""
    marked(paneGain, "the item detail")
    -- The same mark in the list cell and the detail pane.
    check(plain(paneGain):find(plain(L.GainFigure(g)), 1, true), "detail and cell agree: " .. plain(paneGain))
    -- The roll note and its hover.
    local a = advice(ns, RING_NEW)
    check(a and a.partial and a.verdict.key == "partly", "the roll note: partly unknown")
    local lines = {}
    GameTooltip.SetText = function(_, t) lines[#lines + 1] = tostring(t) end
    GameTooltip.AddLine = function(_, t) lines[#lines + 1] = tostring(t) end
    GameTooltip.AddDoubleLine = function(_, l, v) lines[#lines + 1] = tostring(l) .. "=" .. tostring(v) end
    local f = rollFrame(1, 31)
    check(ns.Loot.ShowRollNote(31), "a roll note")
    local n = ns.Loot.RollNoteFor(f)
    n:GetScript("OnEnter")(n)
    local hoverGain
    for _, l in ipairs(lines) do if l:find("^Gain=") then hoverGain = l end end
    marked(hoverGain or "(none)", "the roll note's hover")
end

-- The guess hook sits before "nothing counted": an item whose only stat the simulator does not
-- know counts nothing (the bare ?); and the guesses' notes stay on the gain.
scenarios.sim_guesses_hook_order_and_notes = function()
    local ns = warrior(false)
    local L = ns.Loot
    MOCK.items[RING_HASTE].stats = { ITEM_MOD_HASTE_RATING_SHORT = 12 }
    ns.Sim.Invalidate()
    saveRun(ns)
    local g = L.Gain(RING_HASTE)
    check(g ~= ns.UNKNOWN and g.effect and g.effectKind == "stat" and g.nothingCounted,
        "only an uncounted stat: nothing counted (" .. tostring(g ~= ns.UNKNOWN and g.nothingCounted) .. ")")
    check(L.GainClass(g) == "unknown" and plain(L.GainCell(RING_HASTE).tag) == "?", "the bare ?")
    -- A simulated gain saved without the words (no flags): the current setup's guesses are its notes.
    local fp, mv = ns.Sim.Fingerprint()
    ns.Sim.Save({ fp = fp, model = mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        gains = { { item = RING_NEW, slot = 11, pct = 2.5, err = 0.2, dps = 12.5 } } })
    ns.Data.Changed("lootSim")
    g = L.Gain(RING_NEW)
    check(g ~= ns.UNKNOWN and not g.est and g.note and g.note:find("your talents can't be read", 1, true)
        and g.note:find("weapon skill assumed maxed", 1, true), "the guesses' notes on the gain: " .. tostring(g ~= ns.UNKNOWN and g.note))
end

-- Weapon skill: "assumed maxed (yours may be lower)". With no skill on the sheet (Forever: no
-- UnitAttackBothHands) a weapon you hold takes its type's skill line when the client gives one.
-- A weapon of another type leans by which side is assumed at its most: yours assumed and the new
-- type's read, "+?" (the true gain is at or above the figure); the new type's assumed and yours
-- read, "−?"; both assumed, "±?"; both read, no skill mark at all.
local AXE = 990908
scenarios.sim_guesses_skill_lean = function()
    local ns = warrior(true)
    local L, Sim = ns.Loot, ns.Sim
    check(Sim.FLAG_TEXT.skill == "weapon skill assumed maxed (yours may be lower)", "the wording: " .. Sim.FLAG_TEXT.skill)
    UnitAttackBothHands = nil
    MOCK.items[AXE] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 22 } }
    MOCK.tooltipLines[AXE] = { "180 - 270 Damage", "Speed 3.60" }
    local lines = {}
    ns.Skills = ns.Skills or {}
    ns.Skills.ReadLines = function() return lines end
    local function markWith(l)
        lines = l
        Sim.Invalidate()
        saveRun(ns, { { item = AXE, slot = 16, pct = 2.0, err = 0.1, dps = 10 } })
        local g = L.Gain(AXE)
        check(g ~= ns.UNKNOWN, "the axe has a gain")
        return L.GainMark(g), g
    end
    local m, g = markWith({ ["Two-Handed Axes"] = { rank = 300 } })
    check(m == " +?" and g.skillLean == "up", "your sword assumed, the axe's line read: leans up (" .. tostring(m) .. ")")
    m, g = markWith({ ["Two-Handed Swords"] = { rank = 300 } })
    check(m == " " .. MINUS .. "?" and g.skillLean == "down", "the axe assumed, your sword read: leans down (" .. tostring(m) .. ")")
    check(g.note and g.note:find("weapon skill assumed maxed", 1, true), "the skill words on the gain: " .. tostring(g.note))
    m, g = markWith({})
    check(m == " " .. PM .. "?" and g.skillLean == "both", "both assumed: either way (" .. tostring(m) .. ")")
    m, g = markWith({ ["Two-Handed Swords"] = { rank = 300 }, ["Two-Handed Axes"] = { rank = 295 } })
    check(m == nil and not g.guess, "both read: nothing assumed (" .. tostring(m) .. ", " .. tostring(g.guess) .. ")")
    -- Your sword read from its line: the setup holds it, and nothing of yours is assumed.
    local setup = Sim.CurrentSetup()
    check(setup and setup.skill.mh == 300 and not words(Sim.SetupGainFlags(setup)).skill, "your sword's skill from its line, no guess")
    check(L.GainMark({ pct = 2.0, guess = "skill;tal", skillLean = "down" }) == " " .. PM .. "?", "other guesses too: either way")
    check(L.GainClass({ pct = 2.0, guess = "skill", skillLean = "up" }) == "partly", "never firm")
end

-- A worn equip effect reads as the worn item's, and never tags the new item.
scenarios.sim_guesses_worn_equip_words = function()
    local ns = warrior(true)
    local L = ns.Loot
    -- The client has it: its stats without the equip effects, and its Equip spell.
    loadEqRing()
    MOCK.equipped[11] = MOCK.ItemLink(EQ_RING, "Odd Ring")
    ns.Sim.Invalidate()
    saveRun(ns)
    local g = L.Gain(RING_NEW)
    check(g ~= ns.UNKNOWN and g.wornEffect and not g.effect, "the worn ring's effect")
    check(L.EffectReason(g) == "your worn item's effect is not counted", "the worn effect's words: " .. tostring(L.EffectReason(g)))
    local spec = ns.LootUI.GainSpec(RING_NEW)
    check(spec.mark == " " .. MINUS .. "?", "the new item's row: the minus mark, not +? (" .. tostring(spec.mark) .. ")")
end
