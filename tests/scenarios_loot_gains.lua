-- Gains everywhere (Loot.lua's Gains section, LootUI.lua): one number per
-- item for the page, the tooltip line, the roll note and the Auction House
-- column; "≈" from your stat weights before an item's own simulation lands,
-- exact after; "?" for an unknown model, a secret stat or an unloaded item;
-- Rate by switches every number; the best place by expected gain (closed
-- form on a fixture); the read-only roll note; Simulate this item refused in
-- combat; the automatic run after the login warm-up and after a gear change,
-- out of combat; the predicted stat sheet against Gear's measured change;
-- no frame over the budget while gains compute with the page open.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function approx(a, b, tol) return type(a) == "number" and math.abs(a - b) <= (tol or 1e-6) end
local APPROX = "\226\137\136"

-- Item IDs no generated data holds (the game answers for them in the mock).
local RING_A, RING_B, RING_NEW, SWORD, AXE, LOADING, BOOTS = 990601, 990602, 990603, 990604, 990605, 990606, 990607

-- A level 60 warrior the mock game answers for: a 2H sword, rings of +4 and +8 Strength.
local function gameWarrior(iface, opts)
    local o = { playerLevel = 60 }
    for k, v in pairs(opts or {}) do o[k] = v end
    local ns = boot(iface or 16001, o)
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    -- Every input the game gives (a guessed one marks each gain partly unknown: scenarios_sim_guesses):
    -- the spellbook answers (Mortal Strike: Arms), weapon skill, the sword's damage line.
    IsPlayerSpell = function(id) return id == 12294 end
    UnitAttackBothHands = function() return 300, 0, 300, 0 end
    MOCK.tooltipLines[SWORD] = { "180 - 270 Damage", "Speed 3.60" }
    MOCK.items[SWORD] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.items[AXE] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    MOCK.items[RING_A] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 4 } }
    MOCK.items[RING_B] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 8 } }
    MOCK.items[RING_NEW] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    MOCK.items[BOOTS] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_AGILITY_SHORT = 5 } }
    MOCK.items[LOADING] = { uncached = true, equipLoc = "INVTYPE_FINGER", stats = {} }
    MOCK.equipped[16] = MOCK.ItemLink(SWORD, "Big Sword")
    MOCK.equipped[11] = MOCK.ItemLink(RING_A, "Ring A")
    MOCK.equipped[12] = MOCK.ItemLink(RING_B, "Ring B")
    ns.Sim.Invalidate()
    return ns
end

-- Saves results for what you wear now (a run's record), as a finished run would.
local DPS = 500
local WEIGHTS = { str = { w = 1.0, err = 0.01 }, ap = { w = 0.5, err = 0.01 }, crit = { w = 10, err = 0.1 } }
local function saveRun(ns, gains, weights)
    local Sim = ns.Sim
    local fp, mv = Sim.Fingerprint()
    check(fp ~= nil, "a fingerprint for the mock warrior: " .. tostring(mv))
    Sim.Save({ fp = fp, model = mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {},
        gains = gains or {}, weights = weights or WEIGHTS })
    ns.Data.Changed("lootSim")
    return fp, mv
end

local function Recorder()
    local r = { lines = {} }
    function r:SetText(t) self.lines[#self.lines + 1] = { kind = "title", text = t } end
    function r:AddLine(t) self.lines[#self.lines + 1] = { kind = "line", text = t } end
    function r:AddDoubleLine(l, v) self.lines[#self.lines + 1] = { kind = "pair", text = l, value = v } end
    function r:Show() self.shown = true end
    return r
end

local function tooltipGain(ns, id)
    local rec = Recorder()
    ns.Tooltip.ItemLines(rec, id)
    for _, l in ipairs(rec.lines) do if l.text == "Gain for you" then return plain(l.value) end end
    return nil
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

-- Every place a gain shows, for one item: the page cell, the item detail, the
-- tooltip line, the roll note and the Auction House column.
local function everywhere(ns, id)
    local L, UI = ns.Loot, ns.LootUI
    local out = {}
    local cell = L.GainCell(id)
    out.cell = cell == ns.UNKNOWN and "?" or plain(cell.tag)
    UI.ShowItem(id)
    out.detail = plain(UI.Frame().pane.facts:GetText())
    out.tooltip = tooltipGain(ns, id)
    rollFrame(1, 7)
    GetLootRollItemLink = function(r) return r == 7 and MOCK.ItemLink(id, "Rolled item") or nil end
    GetLootRollItemInfo = function() return 0, "Rolled item", 1, 3, false, true, true, false end
    MOCK.FireEvent("START_LOOT_ROLL", 7)
    MOCK.RunTimers()
    local note = L.RollNotes()[1]
    out.roll = note and note:IsShown() and plain(note.figure:IsShown() and note.figure:GetText() or note.tag:GetText()) or nil
    ns.Prices.Record(id, 1000, 1, time(), 1, "Rolled item")
    ns.MarketUI.ShowPage("prices")
    for _, it in ipairs(ns.MarketUI.views.prices.list.items or {}) do
        if it.id == id then
            ns.Style.ReadyRow(it)
            local c = it.cols[4]
            out.ah = c == ns.UNKNOWN and "?" or (type(c) == "table" and c.tag) or c
        end
    end
    return out
end

local function sameEverywhere(ns, id, want, label)
    local o = everywhere(ns, id)
    check(o.cell == want, label .. ": page cell " .. tostring(o.cell))
    check(o.detail:find("Gain: " .. want, 1, true), label .. ": item detail " .. o.detail)
    check(o.tooltip and o.tooltip:find(want, 1, true) == 1, label .. ": tooltip " .. tostring(o.tooltip))
    check(o.roll and o.roll:find(want, 1, true), label .. ": roll note " .. tostring(o.roll))
    check(o.ah == want, label .. ": Auction House column " .. tostring(o.ah))
end

---------------------------------------------------------------------------
-- ≈ from the weights before the item's own simulation, exact after; the same
-- text on the page, the tooltip, the roll note and the AH column; rings
-- against the weaker of the pair.
---------------------------------------------------------------------------
scenarios.loot_gains_estimate_then_exact = function()
    local ns = gameWarrior(16001)
    local L = ns.Loot
    check(L.Gain(RING_NEW) == ns.UNKNOWN and select(2, L.Gain(RING_NEW)) == "run", "no weights yet: ? (run)")
    local fp, mv = saveRun(ns)
    -- +10 Str against the +4 ring (the weaker): +6 Str x 1.0 DPS / 500 DPS = 1.2 %.
    local g = L.Gain(RING_NEW)
    check(g ~= ns.UNKNOWN and g.est and approx(g.pct, 1.2, 1e-9) and g.slot == 11, "estimate vs the weaker ring: " .. tostring(g.pct))
    check(L.GainShort(g) == APPROX .. " +1.2%", "short text " .. L.GainShort(g))
    sameEverywhere(ns, RING_NEW, APPROX .. " +1.2%", "estimate")
    -- The item's own simulation lands (slot 11 and 12): exact, the larger of the pair.
    ns.Sim.Save({ fp = fp, model = mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        gains = { { item = RING_NEW, slot = 11, pct = 2.5, err = 0.2, dps = 12.5 }, { item = RING_NEW, slot = 12, pct = 0.9, err = 0.2, dps = 4.5 } } })
    ns.Data.Changed("lootSim")
    g = L.Gain(RING_NEW)
    check(g ~= ns.UNKNOWN and not g.est and approx(g.pct, 2.5, 1e-9) and approx(g.err, 0.2, 1e-9) and g.slot == 11, "simulated: exact")
    sameEverywhere(ns, RING_NEW, "+2.5%", "simulated")
    check(tooltipGain(ns, RING_NEW):find("± 0.2", 1, true), "tooltip shows the error")
    -- A gain inside the noise reads "≈ same", never an upgrade.
    ns.Sim.Save({ fp = fp, model = mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        gains = { { item = BOOTS, slot = 8, pct = 0.1, err = 0.2, dps = 0.5 } } })
    ns.Data.Changed("lootSim")
    check(L.GainShort(L.Gain(BOOTS)) == APPROX .. " same" and L.GainTone(L.Gain(BOOTS)) == "plain", "inside 2 errors: ≈ same")
    check(not ns.LootUI.IsUpgrade(BOOTS), "≈ same is no upgrade")
    -- Upgrades only (Journal, Open world): a known gain stays; ≈ same and ? are hidden and counted.
    local UI = ns.LootUI
    ns.Loot.PageOption("upgrades", true)
    local counter = {}
    local kept = UI.UsableRows({ { item = RING_NEW }, { item = BOOTS }, { item = LOADING } }, counter)
    check(#kept == 2 and kept[1].item == RING_NEW and kept[2].item == LOADING and counter.notUp == 1 and counter.unknownUp == 1,
        "Upgrades only: the upgrade and the ? kept (it may be one), no gain hidden and counted")
    ns.Loot.PageOption("upgrades", false)
    check(#UI.UsableRows({ { item = RING_NEW }, { item = LOADING } }, {}) == 2, "off: everything listed")
    -- The tooltip line follows its setting, in TALOD's block after the wishlist mark (order 5).
    ns.Loot.SetWish(RING_NEW, true)
    local rec = Recorder()
    ns.Tooltip.ItemLines(rec, RING_NEW)
    local order = {}
    for i, l in ipairs(rec.lines) do order[l.text] = order[l.text] or i end
    check(order["Wishlist"] and order["Gain for you"] and order["Wishlist"] < order["Gain for you"], "gain line after the wishlist mark")
    TALODDB.lootTipGain = false
    check(tooltipGain(ns, RING_NEW) == nil, "lootTipGain off: no gain line")
    TALODDB.lootTipGain = true
end

---------------------------------------------------------------------------
-- Random bonuses ("... of the Bear"): the plain item's stats are not the
-- item's. By its id the gain is ?, counted as unknown by Upgrades only; by a
-- link that carries a bonus, the game's stats for that link, ? when the game
-- answers the plain item's.
---------------------------------------------------------------------------
local SUFFIX, PLAIN, STR_BOOTS = 990611, 990615, 990616
local function suffixLink(id, sfx, name)
    return "|cff1eff00|Hitem:" .. id .. "::::::" .. sfx .. ":12345:60:::::|h[" .. name .. "]|h|r"
end

scenarios.loot_gains_random_bonus = function()
    local ns = gameWarrior(16001)
    local L, UI = ns.Loot, ns.LootUI
    saveRun(ns)
    -- The plain item as the game has it: armor only, and the tooltip's random-bonus line.
    MOCK.items[SUFFIX] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { RESISTANCE0_NAME = 100 } }
    MOCK.tooltipLines[SUFFIX] = { "<Random enchantment>" }
    -- A fixed armor-only item: no such line.
    MOCK.items[PLAIN] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { RESISTANCE0_NAME = 100 } }
    local g, why = L.Gain(SUFFIX)
    check(g == ns.UNKNOWN and why == "suffix", "a random-bonus item by its id: ? (" .. tostring(why) .. ")")
    check(L.GainShort(g) == "?" and L.GainCell(SUFFIX) == ns.UNKNOWN, "short text and cell ?")
    check(plain(L.GainLong(g, why)):find("random bonus", 1, true), "the long line says why: " .. plain(L.GainLong(g, why)))
    local o = everywhere(ns, SUFFIX)
    check(o.cell == "?" and o.tooltip == "?" and o.ah == "?" and o.detail:find("Gain: ?", 1, true), "? on every surface")
    if ns.LootBis then
        local text = plain((ns.LootBis.GainText(SUFFIX, 8)))
        check(text:find("?", 1, true) and not text:find("same", 1, true), "Best in Slot: ? " .. text)
    end
    g = L.Gain(PLAIN)
    check(g ~= ns.UNKNOWN and L.GainShort(g) == APPROX .. " same", "a fixed armor-only item is what it is: " .. L.GainShort(g))
    -- Upgrades only: the ? stays (it may be an upgrade) and is counted as unknown, not as "no gain".
    L.PageOption("upgrades", true)
    local counter = {}
    local kept = UI.UsableRows({ { item = SUFFIX }, { item = PLAIN }, { item = RING_NEW } }, counter)
    check(#kept == 2 and kept[1].item == SUFFIX and kept[2].item == RING_NEW, "Upgrades only keeps the upgrade and the ?")
    check(counter.unknownUp == 1 and counter.notUp == 1, "the random-bonus item counted as unknown: "
        .. tostring(counter.unknownUp) .. " unknown, " .. tostring(counter.notUp) .. " no upgrade")
    L.PageOption("upgrades", false)
end

-- The generated row's shape when the client lacks the item: an uncommon armor piece with armor
-- and nothing else, in no set (Archer's Boots 9856), is ?; a set piece of that shape is not.
scenarios.loot_gains_random_bonus_generated = function()
    local ns = gameWarrior(16001)
    local L = ns.Loot
    saveRun(ns)
    check(L.RandomBonus(9856) == true, "Archer's Boots: the plain item of a random bonus")
    check(L.RandomBonus(20407) == false, "Twilight Cultist Robe (a set piece, armor only): fixed")
    check(L.RandomBonus(2910) == false, "Gold Militia Boots (Strength, Stamina): fixed")
    local g, why = L.Gain(9856)
    check(g == ns.UNKNOWN and why == "suffix", "Archer's Boots from the generated row: ? (" .. tostring(why) .. ")")
    g = L.Gain(2910)
    check(g ~= ns.UNKNOWN, "Gold Militia Boots: a number (" .. tostring(select(2, L.Gain(2910))) .. ")")
end

-- A link that carries a bonus: rated by that link's stats when the game counts the bonus, ? when
-- it answers the plain item's; never the plain item's stats. Worn and rolled items alike.
scenarios.loot_gains_random_bonus_link = function()
    local ns = gameWarrior(16001)
    local L, Sim = ns.Loot, ns.Sim
    saveRun(ns)
    MOCK.items[SUFFIX] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { RESISTANCE0_NAME = 100 } }
    MOCK.items[STR_BOOTS] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    MOCK.suffixStats = { [-15] = { ITEM_MOD_STRENGTH_SHORT = 6 } }
    local bear = suffixLink(SUFFIX, -15, "Boots of the Bear")
    check(Sim.LinkSuffix(bear) == -15, "the link's random bonus: " .. tostring(Sim.LinkSuffix(bear)))
    check(Sim.LinkSuffix(MOCK.ItemLink(SUFFIX, "Boots")) == nil, "a plain link carries none")
    -- The game leaves the bonus out (answers the plain item's stats): unknown, worn or rolled.
    MOCK.suffixCounted = false
    local st, why = Sim.ItemStats(SUFFIX, bear)
    check(st == nil and why == "suffix", "the plain item's stats for a bonus link: unknown (" .. tostring(why) .. ")")
    local g
    g, why = L.Gain(bear)
    check(g == ns.UNKNOWN and why == "suffix", "a rolled bonus item: ? (" .. tostring(why) .. ")")
    MOCK.equipped[8] = bear
    Sim.Invalidate()
    saveRun(ns)
    g, why = L.Gain(STR_BOOTS)
    check(g == ns.UNKNOWN and why == "suffix", "against worn boots of a bonus the game does not count: ? (" .. tostring(why) .. ")")
    -- The game counts it: the link's own stats (+6 Strength).
    MOCK.suffixCounted = true
    Sim.Invalidate()
    saveRun(ns)
    st = Sim.ItemStats(SUFFIX, bear)
    check(st and st.str == 6, "the bonus's Strength: " .. tostring(st and st.str))
    -- +10 Str against the worn +6: 4 x 1.0 / 500 = 0.8 %.
    g = L.Gain(STR_BOOTS)
    check(g ~= ns.UNKNOWN and approx(g.pct, 0.8, 1e-9), "against the worn bonus's stats: " .. tostring(g ~= ns.UNKNOWN and g.pct or g))
    MOCK.equipped[8] = nil
    Sim.Invalidate()
    saveRun(ns)
    -- Rolled: the roll note rates the link (+6 Str: 1.2 %); by its id the item stays ?.
    g = L.Gain(bear)
    check(g ~= ns.UNKNOWN and approx(g.pct, 1.2, 1e-9), "a rolled bonus item by its link: " .. tostring(g ~= ns.UNKNOWN and g.pct or g))
    rollFrame(1, 7)
    GetLootRollItemLink = function(r) return r == 7 and bear or nil end
    GetLootRollItemInfo = function() return 0, "Boots of the Bear", 1, 2, false, true, true, false end
    local a = L.RollAdvice(7)
    check(a and type(a.g) == "table" and approx(a.g.pct, 1.2, 1e-9), "the roll advice uses the rolled link")
end

-- An item with an effect the simulator does not count: the list cell carries the mark too
-- (" +?" after the figure), not only the long line; within the Gain column's width.
local PROC, PROC_STR = 990612, 990617
scenarios.loot_gains_effect_cell = function()
    local ns = gameWarrior(16001)
    local L = ns.Loot
    saveRun(ns)
    MOCK.items[PROC] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { RESISTANCE0_NAME = 100 } }
    MOCK.items[PROC_STR] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    GetItemSpell = function(id)
        if id == PROC or id == PROC_STR then return "Unknown Proc", 99999 end
    end
    C_Item.GetItemSpell = GetItemSpell
    ns.Sim.Invalidate()
    ns.Data.Changed("lootSim")
    local g = L.Gain(PROC)
    check(g ~= ns.UNKNOWN and plain(L.GainLong(g)):find("its proc is not counted", 1, true), "the long line says it, in the roll note's words")
    local cell = L.GainCell(PROC)
    check(cell ~= ns.UNKNOWN and plain(cell.tag) == APPROX .. " same +?", "the cell marks it: " .. tostring(cell.tag))
    cell = L.GainCell(PROC_STR)
    -- Partly unknown is never a firm gain: not green.
    check(cell ~= ns.UNKNOWN and plain(cell.tag) == APPROX .. " +2.0% +?" and cell.tone ~= "good" and approx(cell.sort, 2, 1e-9),
        "a gain with an uncounted effect: " .. tostring(cell.tag))
    check(L.GainCell(RING_NEW).tag == APPROX .. " +1.2%", "no effect: no mark")
    -- The widest such cell fits All upgrades' Gain column (110) and the search results' (120).
    local HERE = ((debug.getinfo(1, "S").source or ""):gsub(string.char(92), "/"):match("^@(.*)/[^/]+$")) or (ADDON_DIR .. "/tests")
    local Layout = dofile(HERE .. "/layout.lua")
    Layout.Enable()
    local tag = ns.Style.Tag(UIParent)
    tag:Set(APPROX .. " -12.5% +?", "good")
    check(tag:GetWidth() <= 110, "the widest marked cell is " .. tostring(tag:GetWidth()) .. " wide")
end

-- With lootSimAuto the gains of what you wear run by themselves after the login warm-up (spec
-- 15a rule 14), out of combat, when this gear has none; the 0.45.0 summary says so, never
-- "never at login".
scenarios.loot_gains_login_run_wording = function()
    local ns = gameWarrior(16001)
    local L = ns.Loot
    check(L.SimStatus().kind == "none", "no gains for this gear yet: " .. tostring(L.SimStatus().kind))
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    for _ = 1, 40 do MOCK.Tick(0.5) MOCK.RunTimers() end
    local queue, mine = L.GainQueue()
    local kind = L.SimStatus().kind
    check(mine ~= nil or #queue > 0 or kind == "done", "a run after the login warm-up: " .. tostring(kind))
    local text
    for _, c in ipairs(ns.CHANGELOGS or {}) do if c.v == "0.45.0" then text = c.text end end
    check(text ~= nil, "the 0.45.0 summary is in game")
    check(not text:find("never at login", 1, true), "the summary does not say never at login")
    check(text:find("after the login warm-up, out of combat", 1, true), "it says when they run")
end

-- The item pane's "You wear": the worn item, "nothing" for an empty slot, and the unknown tag
-- when the game hides the worn link or gives one it cannot read; never "nothing" for those.
scenarios.loot_gains_pane_you_wear = function()
    local ns = gameWarrior(16001, { secrets = true })
    local UI = ns.LootUI
    saveRun(ns)
    local function wear()
        UI.ShowItem(RING_NEW)
        local text = plain(UI.Frame().pane.facts:GetText())
        return text:match("You wear: ([^\n]*)") or "(none)"
    end
    -- The ring is rated against slot 11 (the first of the pair).
    check(wear() == "Ring A", "worn: its name (" .. wear() .. ")")
    MOCK.equipped[11] = MOCK.Secret(MOCK.ItemLink(RING_A, "Ring A"))
    local shown = wear()
    check(shown:sub(1, 1) == "?" and not shown:find("nothing", 1, true), "a secret worn link: ? (" .. shown .. ")")
    MOCK.equipped[11] = "no link the game would give"
    shown = wear()
    check(shown:sub(1, 1) == "?", "an unreadable worn link: ? (" .. shown .. ")")
    MOCK.equipped[11] = nil
    shown = wear()
    check(shown == "nothing", "an empty slot: nothing (" .. shown .. ")")
end

---------------------------------------------------------------------------
-- ? for an unknown model, a secret stat, an unloaded item, no weights, a
-- weapon nobody simulated; never 0.
---------------------------------------------------------------------------
scenarios.loot_gains_unknown = function()
    local ns = gameWarrior(16001, { secrets = true })
    local L = ns.Loot
    saveRun(ns)
    local g, why = L.Gain(LOADING)
    check(g == ns.UNKNOWN and why == "loading", "an item the client has not loaded: ? (" .. tostring(why) .. ")")
    check(L.GainShort(g) == "?" and L.GainCell(LOADING) == ns.UNKNOWN, "shown as ?")
    check(tooltipGain(ns, LOADING) == "?", "tooltip ?")
    g, why = L.Gain(AXE)
    check(g == ns.UNKNOWN and why == "needsSim", "a weapon: weights cannot rate it (" .. tostring(why) .. ")")
    check(select(2, L.Gain(12345678)) == "slot", "not gear: no gain")
    -- A secret stat: no fingerprint, every gain ?.
    MOCK.statsHidden = true
    ns.Sim.Invalidate()
    g, why = L.Gain(RING_NEW)
    check(g == ns.UNKNOWN and why == "secret", "secret stats: ? (" .. tostring(why) .. ")")
    check(tooltipGain(ns, RING_NEW) == "?", "tooltip ? while secret")
    MOCK.statsHidden = false
    ns.Sim.Invalidate()
    check(L.Gain(RING_NEW) ~= ns.UNKNOWN, "readable again: a number")
    -- No model for the class.
    MOCK.class = "DEATHKNIGHT"
    ns.Sim.Invalidate()
    g, why = L.Gain(RING_NEW)
    check(g == ns.UNKNOWN and why == "model", "no model: ? (" .. tostring(why) .. ")")
    local o = everywhere(ns, RING_NEW)
    check(o.cell == "?" and o.tooltip == "?" and o.ah == "?" and o.detail:find("Gain: ?", 1, true), "? on every surface")
    check(o.roll and o.roll:find("?", 1, true) and not o.roll:find("not usable", 1, true), "roll note ?, not 'not usable'")
    -- Nothing reads 0 for an unknown.
    check(not o.cell:find("0", 1, true) and not o.tooltip:find("0", 1, true), "never 0")
end

---------------------------------------------------------------------------
-- Rate by: stat weights switches every number (the page, tooltip, roll
-- note, AH column); a weapon keeps its simulation.
---------------------------------------------------------------------------
scenarios.loot_gains_rate_by = function()
    local ns = gameWarrior(11509)
    local L = ns.Loot
    local fp, mv = saveRun(ns)
    ns.Sim.Save({ fp = fp, model = mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        gains = { { item = RING_NEW, slot = 11, pct = 2.5, err = 0.2, dps = 12.5 }, { item = AXE, slot = 16, pct = -3.0, err = 0.3, dps = -15 } } })
    ns.Data.Changed("lootSim")
    check(L.RateBy() == "simulator", "default: the simulator")
    sameEverywhere(ns, RING_NEW, "+2.5%", "simulator")
    TALODDB.lootRateBy = "weights"
    check(L.RateBy() == "weights", "switched")
    sameEverywhere(ns, RING_NEW, APPROX .. " +1.2%", "stat weights")
    local axe = L.Gain(AXE)
    check(axe ~= ns.UNKNOWN and approx(axe.pct, -3.0, 1e-9) and not axe.est, "a weapon keeps its simulation under stat weights")
    -- The player's own weights (Stat priority) move the estimates; they are marked.
    check(L.SetWeight("str", 2.0), "own weight set")
    local g = L.Gain(RING_NEW)
    check(approx(g.pct, 2.4, 1e-9) and g.note and g.note:find("your own stat weights", 1, true), "own weights: 6 x 2 / 500 = 2.4 %")
    local w = L.StatWeights()
    check(w.list[1].stat == "crit" and w.overridden == 1, "stat priority: best first, one override")
    for _, e in ipairs(w.list) do
        if e.stat == "str" then check(e.override and approx(e.w, 2.0) and approx(e.sim, 1.0), "str: yours over the sim's") end
    end
    L.ClearWeights()
    check(approx(L.Gain(RING_NEW).pct, 1.2, 1e-9), "cleared: the sim's weights again")
    TALODDB.lootRateBy = "simulator"
    check(approx(L.Gain(RING_NEW).pct, 2.5, 1e-9), "back to the simulator")
end

---------------------------------------------------------------------------
-- The best place: Σ gain × chance + quest gains, seen chance with enough
-- kills, unknown chances counted not added, ties by upgrades then fit.
---------------------------------------------------------------------------
scenarios.loot_gains_best_closed_form = function()
    local ns = boot(16001, { playerLevel = 30 })
    local L, UI = ns.Loot, ns.LootUI
    -- Fixture: four dungeons for level 30, their drops and gains.
    local insts = {
        { id = 9001, name = "Alpha Halls", kind = "dungeon", minLevel = 28, maxLevel = 34 },
        { id = 9002, name = "Beta Vault", kind = "dungeon", minLevel = 26, maxLevel = 34 },
        { id = 9003, name = "Gamma Pit", kind = "dungeon", minLevel = 29, maxLevel = 31 },
        { id = 9004, name = "Delta Keep", kind = "dungeon", minLevel = 25, maxLevel = 35 },
    }
    local drops = {
        [9001] = { { item = 1, chance = 20, from = 501 }, { item = 2, chance = 50, from = 501 }, { item = 3, chance = nil, from = 502 },
            { item = 4, chance = 30, from = 502 } },
        [9002] = { { item = 5, chance = 25, from = 503 } },
        [9003] = { { item = 6, chance = 40, from = 504 } },
        [9004] = { { item = 7, chance = 40, from = 505 }, { item = 8, chance = 5, from = 505 } },
    }
    local quests = { [9002] = { { id = 1, reward = { 9 }, choice = { 10, 11 } } } }
    local gains = { [1] = 2.0, [2] = 1.0, [3] = 4.0, [4] = -1.0, [5] = 2.0, [9] = 0.5, [10] = 0.125, [11] = 0.25, [6] = 2.0, [7] = 2.0, [8] = 0 }
    L.Instances = function(kind) if kind == "dungeon" then return insts end return {} end
    L.Drops = function(kind, id) if kind == "instance" then return drops[id] or {} end return {} end
    L.Quests = function(id) return quests[id] or {} end
    L.Usable = function() return nil end
    local ver = 0
    L.GainKey = function() return "fixture" .. ver end
    ns.Data.Forget("lootui:rank")
    L.Gain = function(id)
        local p = gains[id]
        if p == nil then return ns.UNKNOWN, "run" end
        return { pct = p, est = true }
    end
    -- What you saw: item 1 dropped 6 times in 30 looted corpses of 501 (20 % Classic -> 20 % seen),
    -- item 7 dropped 2 of 25 looted (40 % Classic -> 8 %); 505 has enough kills, 504 not (10 < 20).
    L.SeenFrom = function(item, cid)
        if cid == 501 then return (item == 1 and 9 or 15), 30 end
        if cid == 505 then return (item == 7 and 2 or 0), 25 end
        if cid == 504 then return 0, 10 end
        return 0, 0
    end
    local best = UI.BestFor(30)
    local by = best.byId
    -- Alpha: item 1 seen 9/30 = 30 % -> 2.0 x 0.30 = 0.60; item 2 seen 15/30 = 50 % -> 0.50;
    -- item 3 unknown chance (counted); item 4 no gain. = 1.10, 3 upgrades, 1 unknown chance.
    check(approx(by[9001].score, 1.10, 1e-9) and by[9001].ups == 3 and by[9001].unknownChance == 1, "Alpha closed form: " .. by[9001].score)
    -- Beta: 2.0 x 25 % = 0.5; quest reward 0.5; choice: the best, 0.25. = 1.25, 3 upgrades.
    check(by[9002].score == 1.25 and by[9002].ups == 3, "Beta closed form: " .. by[9002].score)
    -- Gamma: 2.0 x 40 % Classic (only 10 looted) = 0.80, 1 upgrade.
    check(approx(by[9003].score, 0.80, 1e-9) and by[9003].ups == 1, "Gamma: Classic chance below 20 looted: " .. by[9003].score)
    -- Delta: item 7 seen 2/25 = 8 % -> 0.16; item 8 gains 0: no upgrade. = 0.16.
    check(approx(by[9004].score, 0.16, 1e-9) and by[9004].ups == 1, "Delta: the chance you saw: " .. by[9004].score)
    check(best.list[1].inst.id == 9002 and best.list[2].inst.id == 9001 and best.list[3].inst.id == 9003 and best.list[4].inst.id == 9004
        and best.best.inst.id == 9002, "best expected gain first")
    -- A tie on gain (exact): the one with more upgrades first.
    gains[6] = 3.125   -- Gamma 3.125 x 40 % = 1.25 with 1 upgrade; Beta 1.25 with 3
    ver = ver + 1
    best = UI.BestFor(30)
    check(best.list[1].score == best.list[2].score, "an exact tie")
    check(best.list[1].inst.id == 9002 and best.list[2].inst.id == 9003, "tie: more upgrades first")
    -- A tie on gain and upgrades: the better level fit (Gamma's band 29-31 is centred on 30, Beta's 26-33 on 29.5).
    quests[9002] = nil
    gains[5] = 5.0     -- Beta 5.0 x 25 % = 1.25, 1 upgrade
    insts[2].maxLevel = 33
    ns.Data.Forget("lootui:rank")
    ver = ver + 1
    best = UI.BestFor(30)
    check(best.list[1].inst.id == 9003 and best.list[2].inst.id == 9002, "tie on gain and upgrades: the better level fit")
    -- Nothing known: no best (the banner falls back to the level fit).
    L.Gain = function() return ns.UNKNOWN, "run" end
    ver = ver + 1
    best = UI.BestFor(30)
    check(best.best == nil and best.byId[9001].unknownGain == 4, "every gain ?: no best place, unknowns counted")
end

---------------------------------------------------------------------------
-- The roll note: read-only, guarded per frame, "not for you" only on the
-- game's word, never a roll API; its quick switch.
---------------------------------------------------------------------------
scenarios.loot_gains_roll_note = function()
    local ns = gameWarrior(16001, { secrets = true })
    local L = ns.Loot
    saveRun(ns)
    local rolled = 0
    RollOnLoot = function() rolled = rolled + 1 end
    ConfirmLootRoll = function() rolled = rolled + 1 end
    GetLootRollItemLink = function(r) return MOCK.ItemLink(RING_NEW, "New Ring") end
    GetLootRollItemInfo = nil
    -- No roll frames at all: no note, no error.
    for i = 1, 4 do _G["GroupLootFrame" .. i] = nil end
    MOCK.FireEvent("START_LOOT_ROLL", 3)
    MOCK.RunTimers()
    check(not L.ShowRollNote(3), "no frame: no note")
    -- A frame that is not a frame, one for another roll: still nothing, no error.
    GroupLootFrame1 = { rollID = 3 }
    rollFrame(2, 99)
    MOCK.FireEvent("START_LOOT_ROLL", 3)
    MOCK.RunTimers()
    check(not L.ShowRollNote(3), "frames for other rolls only: no note")
    -- The right frame: the note beside it (the game says you can Need it: you can use it).
    GroupLootFrame1 = nil
    GetLootRollItemInfo = function() return 0, "x", 1, 3, false, true, true, false end
    local f = rollFrame(1, 3)
    MOCK.FireEvent("START_LOOT_ROLL", 3)
    MOCK.RunTimers()
    local note = L.RollNotes()[1]
    check(note and note:IsShown() and plain(note.figure:GetText()) == APPROX .. " +1.2%" and plain(note.suggest:GetText()) == "NEED",
        "upgrade note: " .. plain(note.figure:GetText()) .. " / " .. plain(note.suggest:GetText()))
    -- No word from the game and whether you can use it is not known: Your call. (The client has
    -- the ring and its tooltip names no class: usability is known; made unknown here.)
    GetLootRollItemInfo = nil
    local usable0 = L.Usable
    L.Usable = function() return nil end
    L.ShowRollNote(3)
    L.Usable = usable0
    check(plain(note.suggest:GetText()) == "YOUR CALL", "usability not known: your call")
    -- "Not for you" only when the game says you cannot need it and cannot use it.
    GetLootRollItemInfo = function() return 0, "x", 1, 3, false, false, true, false, 1 end
    L.ShowRollNote(3)
    check(plain(note.verdict:GetText()) == "NOT FOR YOU" and note.reason:IsShown() and not note.figure:IsShown(), "the game says no: not for you")
    GetLootRollItemInfo = function() return 0, "x", 1, 3, false, true, true, false end
    L.ShowRollNote(3)
    check(note.figure:IsShown(), "the game says yes: a gain")
    -- A secret link: ?, never a guess, and Your call.
    GetLootRollItemLink = function() return MOCK.Secret("|Hitem:1|h") end
    L.ShowRollNote(3)
    check(note.tag:IsShown() and note.tag:GetText() == "?" and note.state == "call", "secret item: ?, your call")
    -- The roll frame goes: the note follows (its OnHide, hooked).
    f:Hide()
    f:Fire("OnHide")
    check(not note:IsShown(), "hidden with its roll frame")
    -- Quick switch: x on the note turns lootRollAdvice off (bound as a quick switch).
    GetLootRollItemLink = function() return MOCK.ItemLink(RING_NEW, "New Ring") end
    f:Show()
    L.ShowRollNote(3)
    check(note:IsShown(), "shown again")
    note.off:Fire("OnClick", "LeftButton")
    check(TALODDB.lootRollAdvice == false and not note:IsShown(), "x: roll notes off")
    check(ns.Options.Bindings().lootRollAdvice.roll == "quick", "bound as a quick switch")
    check(not L.ShowRollNote(3), "off: no note")
    TALODDB.lootRollAdvice = true
    MOCK.FireEvent("CANCEL_LOOT_ROLL", 3)
    check(rolled == 0, "never a roll API")
end

-- The note's third line: "instead of" the worn item the gain was measured against, in its
-- quality colour (a ring: the weaker of the two, the one the gain was worked out for); "?" when
-- the worn item cannot be read (and the suggestion is Your call); "an empty slot" for an empty one.
-- Read-only throughout.
scenarios.loot_gains_roll_instead = function()
    local ns = gameWarrior(16001)
    local L = ns.Loot
    saveRun(ns)
    local rolled = 0
    RollOnLoot = function() rolled = rolled + 1 end
    ConfirmLootRoll = function() rolled = rolled + 1 end
    local f = rollFrame(1, 5)
    local function roll(id)
        GetLootRollItemLink = function(r) return r == 5 and MOCK.ItemLink(id, "Rolled") or nil end
        GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, false, true, true, false end
        check(L.ShowRollNote(5), "a note")
        return L.RollNoteFor(f), L.RollAdvice(5)
    end
    -- A ring (+10 Str): measured against the weaker worn ring (Ring A, slot 11), not Ring B.
    local n, a = roll(RING_NEW)
    check(a.g and a.g.slot == 11 and a.instead and a.instead.link and a.instead.link:find("Ring A", 1, true),
        "two slots: the ring the gain was measured against: " .. tostring(a.instead and a.instead.link))
    check(plain(n.instead:GetText()) == "instead of" and n.item:IsShown() and n.item:GetText():find("|c", 1, true)
        and plain(n.item:GetText()):find("Ring A", 1, true), "line 3: instead of + the link in its quality colour")
    check(not plain(n.item:GetText()):find("[", 1, true) and n.item:GetText():find("|H", 1, true),
        "line 3: the name without brackets, the link kept: " .. n.item:GetText())
    -- Boots (one slot), nothing worn there: an empty slot.
    MOCK.equipped[8] = nil
    ns.Sim.Invalidate() saveRun(ns)
    n, a = roll(BOOTS)
    check(a.instead and a.instead.empty and plain(n.item:GetText()) == "an empty slot", "empty slot: " .. plain(n.item:GetText()))
    -- The worn boots hidden by the game (a secret link): ? and Your call, whatever the gain says.
    local Call0, Readable0, link0 = ns.Secret.Call, ns.Secret.IsReadable, GetInventoryItemLink
    local HIDDEN = "a secret worn link"
    GetInventoryItemLink = function(u, slot) if slot == 8 then return HIDDEN end return link0(u, slot) end
    ns.Secret.IsReadable = function(v) if v == HIDDEN then return false end return Readable0(v) end
    ns.Secret.Call = function(fn, u, slot, ...)
        if fn == GetInventoryItemLink and slot == 8 then return nil, true end
        return Call0(fn, u, slot, ...)
    end
    n, a = roll(BOOTS)
    ns.Secret.Call, ns.Secret.IsReadable, GetInventoryItemLink = Call0, Readable0, link0
    check(a.instead and a.instead.unknown and n.itemTag:IsShown() and n.itemTag:GetText() == "?", "worn item unknown: instead of ? (" .. tostring(a.state) .. ")")
    check(a.state == "call" and plain(n.suggest:GetText()) == "YOUR CALL", "worn item unknown: your call (" .. tostring(a.state) .. ")")
    -- Whatever the gain says (+ here): no figure, no Upgrade; Gain unknown and why.
    check(a.verdict.key == "unknown" and plain(n.verdict:GetText()) == "GAIN UNKNOWN" and not n.figure:IsShown(),
        "worn item unknown: gain unknown, not " .. plain(n.verdict:GetText()))
    -- A secret worn link could not be read ("not loaded yet" is only for an item still loading).
    check(n.tag:IsShown() and n.tag:GetText() == "?" and plain(n.label:GetText()) == L.ROLL_TEXT.wornFailed,
        "worn item unknown: ? " .. L.ROLL_TEXT.wornFailed .. " (" .. plain(n.label:GetText()) .. ")")
    check(not a.g, "no gain kept against an unreadable worn item")
    -- The empty slot reads "instead of an empty slot" (one space); the worn item without brackets.
    check(rolled == 0, "never a roll API")
end

---------------------------------------------------------------------------
-- Simulate this item: one computation, refused in combat; in every item menu.
---------------------------------------------------------------------------
scenarios.loot_gains_simulate_item = function()
    local ns = gameWarrior(11509)
    local L, Sim = ns.Loot, ns.Sim
    MOCK.Tick(16)
    local function entry(menu)
        for _, it in ipairs(menu.items) do if it.label == "Simulate this item" then return it end end
    end
    MOCK.lockdown = true
    local e = entry(L.ItemMenu(nil, RING_NEW))
    check(e and e.disabled and e.why == "not in combat", "menu entry off in combat")
    local ok, why = L.SimulateItem(RING_NEW)
    check(not ok and why == "combat", "refused in combat")
    check(#L.GainQueue() == 0 and not Sim.State().running, "nothing queued, nothing runs")
    MOCK.lockdown = false
    e = entry(L.ItemMenu(nil, RING_NEW))
    check(e and not e.disabled, "menu entry on out of combat")
    -- Other pages' menus are Loot.ItemMenu too (Utils.LootMenu).
    check(entry(ns.Utils.LootMenu(nil, MOCK.ItemLink(RING_NEW, "x"))) ~= nil, "every TALOD item menu has it")
    local done
    local run = Sim.Run
    local asked
    Sim.Run = function(setup, opts, onDone)
        asked = opts
        return run(setup, { items = opts.items, fights = 8, minFights = 8 }, function(r) done = r onDone(r) end)
    end
    e.pick()
    check(asked and #asked.items == 2 and asked.items[1][1] == RING_NEW and asked.items[1][2] == 11 and asked.items[2][2] == 12,
        "one computation: the ring in both ring slots")
    check(not asked.weights, "the item only")
    for _ = 1, 200 do if done then break end MOCK.Tick(0.02) end
    Sim.Run = run
    check(done and #done.gains == 2, "the run landed")
    local g = L.Gain(RING_NEW)
    check(g ~= ns.UNKNOWN and not g.est, "the gain is the simulation's now")
    -- Gear and weights unchanged by it: nothing equipped.
    check(MOCK.equipped[11]:find(tostring(RING_A), 1, true), "nothing equipped")
end

---------------------------------------------------------------------------
-- lootSimAuto: after login (once the quiet stretch is over) and after a gear
-- change, out of combat, computation only and silent (spec 15a #14).
---------------------------------------------------------------------------
scenarios.loot_gains_auto = function()
    local ns = gameWarrior(11509)
    local L, Sim = ns.Loot, ns.Sim
    local runs = 0
    local run = Sim.Run
    Sim.Run = function(setup, opts, onDone) runs = runs + 1 return true end
    -- At login: a gear event (the client sends them while loading) starts nothing during the quiet stretch.
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 11)
    for _ = 1, 20 do MOCK.Tick(0.5) end
    check(runs == 0 and #L.GainQueue() == 0, "nothing during the quiet stretch after login")
    -- Then by itself, out of combat: one run of your gains.
    for _ = 1, 12 do MOCK.Tick(0.5) end
    check(runs == 1 and not L.AutoPending(), "after login: one run by itself (" .. runs .. ")")
    L.StopGains()
    -- A loading screen later: quiet again for a while, then the same check.
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 11)
    MOCK.Tick(3)
    check(runs == 1, "nothing right after a loading screen")
    MOCK.Tick(16)
    for _ = 1, 4 do MOCK.Tick(0.5) end
    L.StopGains()
    runs = 0
    -- A gear change in combat: waits for the end of combat.
    T.resetOutput()
    MOCK.units.player.combat = true
    MOCK.equipped[12] = MOCK.ItemLink(RING_NEW, "New Ring")
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 12)
    MOCK.Tick(3)
    check(runs == 0 and L.AutoPending(), "in combat: pending, not started")
    MOCK.units.player.combat = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    MOCK.Tick(0.1)
    check(runs == 1 and not L.AutoPending(), "out of combat: one run")
    check(#MOCK.prints == 0, "silent: no chat line")
    -- This gear has results already: a swap back to it starts nothing.
    Sim.Run = run
    L.StopGains()
    saveRun(ns)
    Sim.Run = function() runs = runs + 1 return true end
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 12)
    MOCK.Tick(3)
    check(runs == 1, "gear with results: nothing to do")
    -- Switched off: nothing.
    TALODDB.lootSimAuto = false
    MOCK.equipped[12] = MOCK.ItemLink(RING_B, "Ring B")
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 12)
    MOCK.Tick(3)
    check(runs == 1 and not L.AutoPending(), "lootSimAuto off: nothing")
    Sim.Run = run
end

---------------------------------------------------------------------------
-- 24: the predicted stat sheet against Gear's measured change for a
-- recorded gear change (+10 Strength on a warrior: +10 Str, +20 AP).
---------------------------------------------------------------------------
scenarios.loot_gains_predicted_vs_measured = function()
    local ns = gameWarrior(11509)
    local L, Sim = ns.Loot, ns.Sim
    local setup = Sim.CurrentSetup()
    check(setup, "a setup")
    local pred = L.PredictDelta({ ITEM_MOD_STRENGTH_SHORT = 10, ITEM_MOD_STAMINA_SHORT = 5 }, setup)
    local apPerStr = setup.classStats.apPerStr or 0
    check(approx(pred.str, 10) and approx(pred.ap, 10 * apPerStr) and approx(pred.sta, 5), "predicted: +10 Str, +"
        .. 10 * apPerStr .. " AP, +5 Sta")
    -- Gear's ledger: the entry that put the ring on, with what it measured.
    local G = ns.Gear
    local c = G.Char()
    c.ledger[#c.ledger + 1] = { kind = "gear", t = time(), level = 60, changes = { { slot = 12, old = MOCK.ItemLink(RING_B, "Ring B"),
        new = MOCK.ItemLink(RING_NEW, "New Ring") } }, delta = { str = 2, ap = 2 * apPerStr, sta = 0 },
        itemDelta = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    saveRun(ns)
    local check24 = L.LedgerCheck(RING_NEW, setup)
    check(check24 and #check24.rows >= 2, "rows compared")
    for _, r in ipairs(check24.rows) do check(r.ok, r.key .. ": predicted " .. r.predicted .. " = measured " .. r.measured) end
    -- The gains from both sheets (your weights: AP 0.5 per point): equal here.
    check(approx(check24.predictedGain, check24.measuredGain, 1e-9) and approx(check24.predictedGain, 2 * apPerStr * 0.5 / DPS * 100, 1e-9),
        "predicted and measured gain agree: " .. tostring(check24.predictedGain))
    -- A measured sheet that moved more (a buff landed): flagged, not hidden.
    c.ledger[#c.ledger].delta = { str = 2, ap = 2 * apPerStr + 30 }
    check24 = L.LedgerCheck(RING_NEW, setup)
    local apRow
    for _, r in ipairs(check24.rows) do if r.key == "ap" then apRow = r end end
    check(apRow and not apRow.ok, "a difference is flagged")
    -- Gear › Ledger › New items: a row opens the item detail with the comparison.
    MOCK.equipped[12] = MOCK.ItemLink(RING_NEW, "New Ring")
    check(ns.GearUI.OpenLedgerItem(MOCK.ItemLink(RING_NEW, "New Ring")), "Gear's row opens Loot")
    local facts = plain(ns.LootUI.Frame().pane.facts:GetText())
    check(ns.LootUI.state.ledger == RING_NEW and facts:find("Predicted / measured (Gear)", 1, true), "item detail: predicted / measured " .. facts)
    -- Gear › Gear, a slot: All upgrades for it.
    local menu = ns.GearUI.SlotMenu({ slot = 11, label = "Finger", link = MOCK.ItemLink(RING_A, "Ring A") })
    check(menu and menu.items[1].label == "Upgrades for this slot", "slot menu: upgrades first")
    menu.items[1].pick()
    check(ns.LootUI.state.view == "upgrades" and ns.LootUI.state.slot == "finger", "All upgrades for the finger slot")
end

---------------------------------------------------------------------------
-- No frame over the budget while gains compute with the page open: the run
-- is paced by the simulator's budget, the page's memos (lootBest,
-- lootUpgrades) are built in background steps, never in the frame that draws.
---------------------------------------------------------------------------
scenarios.loot_gains_frame_cost = function()
    local ms = 0
    debugprofilestop = function() return ms end
    local ns = gameWarrior(11509, { playerLevel = 30 })
    MOCK.units.player.level = 30
    ns.Sim.Invalidate()
    local L, UI, D = ns.Loot, ns.LootUI, ns.Data
    -- Background work is paced on this clock: each step inside a job stands
    -- for a quarter ms of work (a memo read in a drawing frame costs nothing here).
    local step, memo = D.Step, D.Memo
    D.Step = function()
        if coroutine.running() then ms = ms + 0.25 end
        step()
    end
    -- The page's big memos (candidates, All upgrades, the best place) must
    -- never be built in a drawing frame: only inside a background job.
    local inFrame = {}
    local BIG = { "^lootUpgrades", "^lootBest$", "^lootui:cands" }
    D.Memo = function(name, key, build, maxAge)
        return memo(name, key, function()
            if not coroutine.running() then
                for _, p in ipairs(BIG) do if name:find(p) then inFrame[#inFrame + 1] = name end end
            end
            return build()
        end, maxAge)
    end
    MOCK.Tick(16)
    saveRun(ns)
    UI.ShowPage("foryou", "Overview")
    UI.ShowPage("foryou", "All upgrades")
    UI.ShowPage("foryou", "Overview")
    check(L.RunGains("mine"), "Run my gains starts")
    local budget = ns.Sim.Budget()
    local frames, worst, landed, redraws = 0, 0, false, 0
    -- Beside the modelled clock (which paces the jobs), each frame on the real CPU clock too.
    local cpu = TALOD_CPU_MS or function() return os.clock() * 1000 end
    local real = {}
    while frames < 20000 do
        local f0 = ms
        collectgarbage("stop")
        local c0 = cpu()
        MOCK.Tick(0.02)
        real[#real + 1] = cpu() - c0
        collectgarbage("restart")
        local used = ms - f0
        if used > worst then worst = used end
        frames = frames + 1
        -- The window's own pace: a redraw once a second, with the page open.
        if frames % 50 == 0 and UI.IsShown() then
            UI.Refresh()
            redraws = redraws + 1
        end
        local q, mine = L.GainQueue()
        if not mine and #q == 0 and not ns.Sim.State().running and not D.Busy() then landed = true break end
    end
    check(landed, "the weights run and the item runs finished (" .. frames .. " frames)")
    check(worst <= 4.07 + 1e-9, string.format("worst frame %.2f ms (slice %.1f, frame budget 4.07)", worst, budget))
    T.frameRule("gains with the page open, CPU clock", { real })
    check(frames > 10 and redraws > 0, "spread over frames: " .. frames .. ", " .. redraws .. " redraws")
    check(#inFrame == 0, "no big memo built in a drawing frame: " .. table.concat(inFrame, ", "))
    check(ns.Sim.Weights() ~= nil, "weights saved for your gear")
    -- The page shows what landed (built in the background, read when drawing).
    UI.ShowPage("foryou", "All upgrades")
    for _ = 1, 400 do MOCK.Tick(0.02) if not D.Busy() then break end end
    UI.Refresh()
    check(#inFrame == 0, "still none after: " .. table.concat(inFrame, ", "))
    check(UI.Upgrades(30, "all", "all").key == UI.UpgradesKey(30, "all", "all"), "All upgrades built for the gains that landed")
    D.Step, D.Memo = step, memo
    debugprofilestop = nil
end

---------------------------------------------------------------------------
-- The roll note when the gain leaves an effect out: the new item's proc, use effect or
-- set bonus, the worn item's proc, or both. Never a firm Need / Greed / Not an upgrade (no
-- threshold), "? Gain partly unknown", the counted part with " + ?", " - ?" or " +- ?", why on
-- line 2 (no error after it), Your call; the wishlist still says Need with the mark. Nothing
-- counted: the ? tag instead of a figure. The list cell carries the same mark.
---------------------------------------------------------------------------
local PROC_NEW, PROC_WORN, PLAIN_BOOTS, USE_TRINKET, SET_PIECE = 990631, 990632, 990633, 990634, 990635
local function partialCase(opts)
    local ns = gameWarrior(16001)
    local L = ns.Loot
    MOCK.items[PROC_NEW] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_STRENGTH_SHORT = 30 } }
    MOCK.items[PROC_WORN] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[PLAIN_BOOTS] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_STRENGTH_SHORT = 30 } }
    MOCK.items[USE_TRINKET] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_TRINKET", stats = {} }
    MOCK.items[SET_PIECE] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_STRENGTH_SHORT = 5 } }
    local procs = { [PROC_NEW] = true, [PROC_WORN] = true, [USE_TRINKET] = true }
    for id in pairs(opts.procs or {}) do procs[id] = true end
    GetItemSpell = function(id) if procs[id] then return "Unmodelled", 99999 end end
    C_Item.GetItemSpell = GetItemSpell
    if opts.worn then
        for _, slot in ipairs(opts.wornSlots or { 8 }) do MOCK.equipped[slot] = MOCK.ItemLink(opts.worn, "Worn Item") end
    end
    if opts.wish then
        local wish0 = L.Wish
        L.Wish = function(id) if id == opts.id then return { at = 1 } end return wish0 and wish0(id) end
    end
    saveRun(ns, opts.gains)
    ns.Sim.Invalidate()
    ns.Data.Changed("lootSim")
    local rolled = 0
    RollOnLoot = function() rolled = rolled + 1 end
    ConfirmLootRoll = function() rolled = rolled + 1 end
    local f = rollFrame(1, 21)
    GetLootRollItemLink = function(r) return r == 21 and MOCK.ItemLink(opts.id, "Rolled") or nil end
    GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, false, true, true, false end
    check(L.ShowRollNote(21), "a note")
    local n, a = L.RollNoteFor(f), L.RollAdvice(21)
    check(rolled == 0, "never a roll API")
    return ns, n, a
end
local MINUS, PLUSMINUS = "\226\136\146", "\194\177"
local function partialChecks(n, a, mark, reason, suggest)
    check(a.partial and a.verdict.key == "partly" and plain(n.verdict:GetText()) == "GAIN PARTLY UNKNOWN",
        "line 1: gain partly unknown, not " .. plain(n.verdict:GetText()))
    check(plain(n.suggest:GetText()) == (suggest or "YOUR CALL"), "the suggestion: " .. plain(n.suggest:GetText()))
    if mark then
        check(n.figure:IsShown() and plain(n.figure:GetText()):find(mark, 1, true) and not n.err:IsShown(),
            "line 2: the counted part" .. mark .. ", no error after it: " .. plain(n.figure:GetText()))
    else
        check(not n.figure:IsShown() and n.tag:IsShown() and n.tag:GetText() == "?", "nothing counted: the ? tag")
    end
    check(plain(n.label:GetText()) == reason, "line 2's reason: " .. plain(n.label:GetText()))
end
-- A proc on the new item, with far better stats than worn: still not Need.
scenarios.loot_gains_partial_new_proc = function()
    local ns, n, a = partialCase({ id = PROC_NEW })
    partialChecks(n, a, " + ?", "its proc is not counted")
    check(ns.Loot.GainCell(PROC_NEW).tag:find(" +?", 1, true), "the list cell marks it too")
end
-- A proc on the worn item, replaced by plain boots with more Strength: not Need, a minus mark.
scenarios.loot_gains_partial_worn_proc = function()
    local ns, n, a = partialCase({ id = PLAIN_BOOTS, worn = PROC_WORN })
    partialChecks(n, a, " " .. MINUS .. " ?", "your worn item's proc is not counted")
    local tag = ns.Loot.GainCell(PLAIN_BOOTS).tag
    check(tag:find(" " .. MINUS .. "?", 1, true), "the list cell: " .. tag)
end
-- Both items have one: a plus-minus mark.
scenarios.loot_gains_partial_both = function()
    local _, n, a = partialCase({ id = PROC_NEW, worn = PROC_WORN })
    partialChecks(n, a, " " .. PLUSMINUS .. " ?", "both items' effects are not counted")
end
-- An on-use trinket with no stats: nothing counted, the ? tag.
scenarios.loot_gains_partial_use_trinket = function()
    local _, n, a = partialCase({ id = USE_TRINKET })
    partialChecks(n, a, nil, "its use effect is not counted")
end
-- A set piece whose bonus the simulator cannot model (flags "c4x"): the same rule, and the cell's "+?".
scenarios.loot_gains_partial_set_bonus = function()
    local ns, n, a = partialCase({ id = SET_PIECE,
        gains = { { item = SET_PIECE, slot = 8, pct = 0.0, err = 0.2, dps = 0, flags = "c4x" } } })
    partialChecks(n, a, " + ?", "its set bonus is not counted")
    local tag = ns.Loot.GainCell(SET_PIECE).tag
    check(tag:find("+?", 1, true), "the set piece's cell: " .. tag)
end
-- On the wishlist: Need, and line 2 still shows the mark.
scenarios.loot_gains_partial_wishlist = function()
    local _, n, a = partialCase({ id = PROC_NEW, wish = true })
    partialChecks(n, a, " + ?", "its proc is not counted", "NEED")
    check(n.badge:IsShown(), "the wishlist badge")
end

-- A worn-item read that errors is "could not be read" (never an empty slot, never Need); the
-- same for one ring of a pair.
scenarios.loot_gains_worn_read_error = function()
    local ns = gameWarrior(16001)
    local L = ns.Loot
    MOCK.equipped[8] = MOCK.ItemLink(BOOTS, "Worn Boots")
    MOCK.items[990636] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { ITEM_MOD_STRENGTH_SHORT = 30 } }
    saveRun(ns)
    local link0 = GetInventoryItemLink
    GetInventoryItemLink = function(u, slot) if slot == 8 or slot == 12 then error("read failed") end return link0(u, slot) end
    ns.Sim.Invalidate() ns.Data.Changed("lootSim")
    local f = rollFrame(1, 22)
    local function roll(id)
        GetLootRollItemLink = function(r) return r == 22 and MOCK.ItemLink(id, "Rolled") or nil end
        GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, false, true, true, false end
        check(L.ShowRollNote(22), "a note")
        return L.RollNoteFor(f), L.RollAdvice(22)
    end
    local n, a = roll(990636)
    check(a.verdict.key == "unknown" and a.state == "call" and plain(n.suggest:GetText()) == "YOUR CALL",
        "boots: gain unknown, your call (" .. tostring(a.state) .. ", " .. tostring(a.verdict.key) .. ")")
    check(plain(n.label:GetText()) == L.ROLL_TEXT.wornFailed, "boots: " .. plain(n.label:GetText()))
    check(n.itemTag:IsShown() and not (n.item:IsShown() and plain(n.item:GetText()):find("empty", 1, true)),
        "boots: instead of ?, never an empty slot")
    n, a = roll(RING_NEW)
    check(a.state == "call" and a.verdict.key == "unknown", "a ring with one of the pair unreadable: your call (" .. tostring(a.state) .. ")")
    GetInventoryItemLink = link0
end

-- Reading refreshes when the item's info arrives (GET_ITEM_INFO_RECEIVED); without it, after
-- Loot.READING_MAX it shows ? and Your call. No OnUpdate.
scenarios.loot_gains_roll_reading_refresh = function()
    local ns = gameWarrior(16001)
    local L = ns.Loot
    saveRun(ns)
    local f = rollFrame(1, 23)
    MOCK.items[990637] = { uncached = true, classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    MOCK.items[990638] = { uncached = true, classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = {} }
    GetLootRollItemLink = function(r) return (r == 24 and MOCK.ItemLink(990638, "Ring")) or (r == 23 and MOCK.ItemLink(990637, "Ring")) or nil end
    GetLootRollItemInfo = function() return 0, "Ring", 1, 3, false, true, true, false end
    MOCK.FireEvent("START_LOOT_ROLL", 23, 60000)
    MOCK.Tick(0.1)
    local n = L.RollNoteFor(f)
    check(n and n.state == "reading", "reading first: " .. tostring(n and n.state))
    -- The item loads: the note fills in on the event.
    MOCK.items[990637].uncached = nil
    ns.Sim.Invalidate()
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 990637, true)
    check(n.state ~= "reading", "filled in when the item info arrived: " .. tostring(n.state))
    check(not n._scripts.OnUpdate, "no OnUpdate")
    -- Another roll whose item never loads: ? and Your call after the bound.
    local g2 = rollFrame(2, 24)
    MOCK.FireEvent("START_LOOT_ROLL", 24, 60000)
    MOCK.Tick(0.1)
    local n2 = L.RollNoteFor(g2)
    check(n2 and n2.state == "reading", "the second reads")
    for _ = 1, 40 do MOCK.Tick(0.1) end
    check(n2.state == "call" and plain(n2.verdict:GetText()) == "GAIN UNKNOWN", "after the bound: ? and your call (" .. tostring(n2.state) .. ")")
end

-- The Loot page and the Auction House cell: an effect the gain does
-- not count, on the new item, the worn item or both, marks the counted figure with " +?",
-- " −?" or " ±?" in the unknown tone, the figure in t1 and no error; nothing counted at all
-- is the bare unknown tag; a plain gain keeps its green figure and error. All upgrades no
-- longer tags such rows "effect not counted" and counts them as partly unknown, not as
-- upgrades. The classic look writes "~" where the ledger writes "≈" (its font has no
-- readable "≈"). Each case: the drawn All upgrades row and Loot.GainCell, in both looks.
local MINUS, PLUSMINUS = "\226\136\146", "\194\177"
local PARTLY = {
    { id = 990651, name = "Gauntlets", loc = "INVTYPE_HAND", g = { pct = 3.4, err = 0.5, slot = 10, effect = true, effectKind = "proc",
        note = "effect not counted" }, figure = "+3.4%", mark = " +?" },
    { id = 990652, name = "Boots", loc = "INVTYPE_FEET", g = { pct = 2.1, err = 0.4, slot = 8, wornEffect = true,
        note = "your worn item's effect not counted" }, figure = "+2.1%", mark = " " .. MINUS .. "?" },
    { id = 990653, name = "Pauldrons", loc = "INVTYPE_SHOULDER", g = { pct = 2.0, err = 0.4, slot = 3, effect = true, wornEffect = true,
        effectKind = "proc", note = "effect not counted  \194\183  your worn item's effect not counted" }, figure = "+2.0%", mark = " " .. PLUSMINUS .. "?" },
    { id = 990654, name = "Hourglass", loc = "INVTYPE_TRINKET", g = { pct = 0, same = true, err = 0.3, slot = 13, effect = true, effectKind = "use",
        nothingCounted = true, note = "effect not counted" }, nothing = true },
    { id = 990655, name = "Chestguard", loc = "INVTYPE_CHEST", g = { pct = 0.4, est = true, slot = 5, flags = "c4x", effect = true, effectKind = "set",
        note = "Set (4): effect not counted" }, figure = "~ +0.4%", mark = " +?" },
    { id = 990656, name = "Bracers", loc = "INVTYPE_WRIST", g = { pct = 1.8, err = 0.3, slot = 9 }, figure = "+1.8%", plainGain = true },
}

local function partlyCase(classic, only)
    local look = classic and "classic" or "ledger"
    local ns = gameWarrior(16001, { db = { classicLook = classic or nil } })
    local L, UI, Style = ns.Loot, ns.LootUI, ns.Style
    check(Style.Look() == look, look .. ": the look")
    local A = classic and "~" or APPROX
    local byId, list = {}, {}
    for _, c in ipairs(PARTLY) do
        MOCK.items[c.id] = { classID = 4, subclassID = 4, equipLoc = c.loc, name = c.name, quality = 3, stats = { ITEM_MOD_STRENGTH_SHORT = 5 } }
        byId[c.id] = c
        list[#list + 1] = { item = c.id, chance = 10, from = 0, where = "Hollow", source = "dungeon", kind = "boss", slot = c.loc }
    end
    local info = GetItemInfo
    GetItemInfo = function(x, ...)
        local id = tonumber(x) or tonumber(tostring(x):match("item:(%d+)"))
        local c = id and byId[id]
        if c then return c.name, "|cff0070dd|Hitem:" .. id .. "::::::::|h[" .. c.name .. "]|h|r", 3, 60, 60, "Armor", "Plate", 1, c.loc, 134000 + id, 100 end
        if info then return info(x, ...) end
    end
    local cachedBy, infoBy = C_Item.IsItemDataCachedByID, C_Item.GetItemInfo
    C_Item.IsItemDataCachedByID = function(id) if byId[tonumber(id) or 0] then return true end return cachedBy and cachedBy(id) end
    C_Item.GetItemInfo = GetItemInfo
    local G = L.Gain
    L.Gain = function(x, ...)
        local id = tonumber(x) or tonumber(tostring(x):match("item:(%d+)"))
        if id and byId[id] then return byId[id].g end
        return G(x, ...)
    end
    UI.Candidates = function(_, source) if source and source ~= "all" and source ~= "dungeon" then return {} end return list end
    local U, T1 = Style.ToneHex("unknown"), Style.ToneHex("t1")
    local function fig(c) return (c.figure:gsub("^~", A)) end
    -- only: one case's cell and row; nil: the header, the footnote, the tooltip and the sign.
    -- Loot.GainCell (the Auction House Gain column).
    for _, c in ipairs(PARTLY) do if not only or c.id == only then
        local cell = L.GainCell(c.id)
        local tag = cell ~= ns.UNKNOWN and cell.tag or "?"
        if c.nothing then
            check(tag == "?" and cell.tone == "unknown", look .. " " .. c.name .. ": cell is the bare ? tag (" .. plain(tag) .. ", " .. tostring(cell.tone) .. ")")
        elseif c.plainGain then
            check(tag == fig(c) and cell.tone == "good", look .. " " .. c.name .. ": plain cell " .. plain(tag) .. " " .. tostring(cell.tone))
        else
            check(plain(tag) == fig(c) .. c.mark, look .. " " .. c.name .. ": cell " .. plain(tag))
            check(cell.tone ~= "good", look .. " " .. c.name .. ": cell not green (" .. tostring(cell.tone) .. ")")
            check(tostring(tag):find(T1 .. fig(c), 1, true) and tostring(tag):find(U .. c.mark, 1, true),
                look .. " " .. c.name .. ": figure in t1, mark in the unknown tone")
        end
    end end
    -- The drawn All upgrades rows.
    UI.ShowPage("foryou", "All upgrades")
    MOCK.RunTimers()
    for _ = 1, 20 do MOCK.Tick(0.05) MOCK.RunTimers() end
    UI.Refresh()
    local v = UI.Views().upgrades
    local seen = 0
    for _, r in ipairs(v.scroll:Used("drop")) do
        local c = byId[r.itemId]
        if c and (not only or c.id == only) then
            seen = seen + 1
            local text = r.gainText:IsShown() and r.gainText:GetText() or ""
            local tagShown = r.gainTag:IsShown() and r.gainTag:GetText() or nil
            local err = r.gainErr:IsShown() and r.gainErr:GetText() or nil
            for _, t in ipairs(r.spec and r.spec.tags or {}) do
                check(t[1] ~= "effect not counted", look .. " " .. c.name .. ": no 'effect not counted' tag on the row")
            end
            if c.nothing then
                check(tagShown == "?" and text == "", look .. " " .. c.name .. ": row shows the bare ? tag (" .. tostring(tagShown) .. " / " .. plain(text) .. ")")
            elseif c.plainGain then
                check(plain(text) == fig(c) and err and err:find("0.3", 1, true), look .. " " .. c.name .. ": plain row " .. plain(text) .. " " .. tostring(err))
                check(text:find(Style.ToneHex("good"), 1, true), look .. " " .. c.name .. ": plain gain green")
            else
                check(plain(text) == fig(c) .. c.mark, look .. " " .. c.name .. ": row " .. plain(text) .. " [" .. plain(r.name:GetText()) .. " kind=" .. tostring(r.spec and r.spec.gain and r.spec.gain.kind) .. " mark=" .. tostring(r.spec and r.spec.gain and r.spec.gain.mark) .. " loading=" .. tostring(r.spec and r.spec.loading) .. " tag=" .. tostring(tagShown) .. "]")
                check(text:find(T1 .. fig(c), 1, true) and text:find(U .. c.mark, 1, true), look .. " " .. c.name .. ": row figure t1, mark unknown")
                check(not err, look .. " " .. c.name .. ": no error after the mark (" .. tostring(err) .. ")")
                check(r.seenLine and r.seenLine:find(U .. c.mark, 1, true) and plain(r.seenLine):find(c.mark .. " (counted part \195\151 drop chance)", 1, true),
                    look .. " " .. c.name .. ": the expected gain carries the mark: " .. plain(r.seenLine))
            end
            if c.nothing then
                check(r.seenLine and plain(r.seenLine) == "Expected gain: ? (its effect is not counted)", look .. " " .. c.name .. ": expected gain ? (" .. plain(r.seenLine) .. ")")
            elseif c.plainGain then
                check(r.seenLine and not plain(r.seenLine):find("?", 1, true), look .. " " .. c.name .. ": a firm expected gain, no mark")
            end
        end
    end
    check(seen == (only and 1 or #PARTLY), look .. ": every case drawn (" .. seen .. ")")
    if only then L.Gain, GetItemInfo, C_Item.IsItemDataCachedByID, C_Item.GetItemInfo = G, info, cachedBy, infoBy return end
    local sub = plain(v.card.sub:GetText())
    check(sub:find("1 upgrade", 1, true) and sub:find("partly unknown", 1, true) and not sub:find("upgrades", 1, true),
        look .. ": header counts partly unknown apart: " .. sub)
    -- The footnote's sign follows the look.
    check(plain(v.card.foot and v.card.foot:GetText() or ""):find(A .. " = estimated", 1, true) or not v.card.foot,
        look .. ": footnote sign")
    -- The item tooltip: the counted part and its mark, why in the unknown tone, no error.
    local rec = { lines = {} }
    function rec:SetText(t) self.lines[#self.lines + 1] = { text = t } end
    function rec:AddLine(t) self.lines[#self.lines + 1] = { text = t } end
    function rec:AddDoubleLine(l, val) self.lines[#self.lines + 1] = { text = l, value = val } end
    function rec:Show() end
    ns.Tooltip.ItemLines(rec, 990651)
    local gainV, why
    for i, l in ipairs(rec.lines) do
        if l.text == "Gain for you" then gainV = l.value why = rec.lines[i + 1] and rec.lines[i + 1].value end
    end
    check(plain(gainV) == "+3.4% +?", look .. ": tooltip gain " .. plain(gainV))
    check(why and why:find(U, 1, true) and plain(why) == "its proc is not counted", look .. ": tooltip says why in the unknown tone: " .. plain(why))
    local sign = Style.Approx and Style.Approx()
    check(sign == A, look .. ": the estimate sign " .. tostring(sign))
    L.Gain, GetItemInfo, C_Item.IsItemDataCachedByID, C_Item.GetItemInfo = G, info, cachedBy, infoBy
end

scenarios.loot_gains_partly_marks = function() partlyCase(false) end
scenarios.loot_gains_partly_marks_classic = function() partlyCase(true) end
-- One case each (cell and drawn row), both looks.
scenarios.loot_gains_partly_new_proc = function() partlyCase(false, 990651) end
scenarios.loot_gains_partly_new_proc_classic = function() partlyCase(true, 990651) end
scenarios.loot_gains_partly_worn_proc = function() partlyCase(false, 990652) end
scenarios.loot_gains_partly_worn_proc_classic = function() partlyCase(true, 990652) end
scenarios.loot_gains_partly_both = function() partlyCase(false, 990653) end
scenarios.loot_gains_partly_both_classic = function() partlyCase(true, 990653) end
scenarios.loot_gains_partly_nothing_counted = function() partlyCase(false, 990654) end
scenarios.loot_gains_partly_nothing_counted_classic = function() partlyCase(true, 990654) end
scenarios.loot_gains_partly_set_piece = function() partlyCase(false, 990655) end
scenarios.loot_gains_partly_set_piece_classic = function() partlyCase(true, 990655) end
scenarios.loot_gains_partly_plain = function() partlyCase(false, 990656) end
scenarios.loot_gains_partly_plain_classic = function() partlyCase(true, 990656) end

---------------------------------------------------------------------------
-- The two hover tooltips: a Loot page row and the Auction House Gain cell. The
-- gain is written once, the pair under the TALOD header; under it why, in the roll note's
-- words and the unknown tone, then what it was measured against. No protected call on hover.
---------------------------------------------------------------------------
local function hoverLines(fn)
    local lines, tip = {}, GameTooltip
    local s0, a0, d0 = tip.SetText, tip.AddLine, tip.AddDoubleLine
    tip.SetText = function(_, t) lines[#lines + 1] = { text = t } end
    tip.AddLine = function(_, t) lines[#lines + 1] = { text = t } end
    tip.AddDoubleLine = function(_, l, v) lines[#lines + 1] = { text = l, value = v } end
    local was = MOCK.itemTooltips
    MOCK.itemTooltips = true
    local ok, err = pcall(fn)
    MOCK.itemTooltips = was
    tip.SetText, tip.AddLine, tip.AddDoubleLine = s0, a0, d0
    check(ok, "the hover runs: " .. tostring(err))
    return lines
end
local USE_WORN, PLAIN_TRINKET = 990637, 990638
local function hoverTips(ns, id)
    local r = ns.LootUI.MakeDropRow(UIParent)
    r.itemId = id
    return {
        { "Loot row", hoverLines(function() r:GetScript("OnEnter")(r) end) },
        { "AH Gain cell", hoverLines(function() ns.MarketUI.GainTip(id)(UIParent) end) },
    }
end
local function tipCase(opts, reason, label)
    local ns, n = partialCase(opts)
    check(plain(n.label:GetText()) == reason, label .. ": the roll note says " .. plain(n.label:GetText()))
    local U = ns.Style.ToneHex("unknown")
    local blocked0 = #MOCK.blocked
    for _, w in ipairs(hoverTips(ns, opts.id)) do
        local where, lines = label .. " " .. w[1], w[2]
        local gains, at, reasons = 0, nil, 0
        for i, l in ipairs(lines) do
            local t = plain(l.text) .. " " .. plain(l.value)
            if t:find("Gain for you", 1, true) then gains = gains + 1 at = at or i end
            if t:find(reason, 1, true) then reasons = reasons + 1 end
            check(not t:find("effect not counted", 1, true), where .. ": no generic reason: " .. t)
        end
        check(gains == 1, where .. ": exactly one gain line (" .. gains .. ")")
        check(reasons == 1, where .. ": the reason once (" .. reasons .. ")")
        check(at and lines[at].text == "Gain for you" and lines[at].value ~= nil, where .. ": the gain is the pair")
        check(at and lines[at - 1] and plain(lines[at - 1].text) == plain(ns.TITLE), where .. ": under the TALOD header")
        local why = at and lines[at + 1]
        check(why and why.value and why.value:find(U, 1, true) and plain(why.value) == reason,
            where .. ": why under it, unknown tone: " .. tostring(why and plain(why.value)))
        if opts.worn then
            local against = at and lines[at + 2]
            check(against and plain(against.value):find("^against .*%(worn%)$"), where .. ": against the worn item")
        end
    end
    check(#MOCK.blocked == blocked0, label .. ": no protected call on hover (" .. table.concat(MOCK.blocked, ", ") .. ")")
    return ns
end
scenarios.loot_gains_tip_new_proc = function()
    tipCase({ id = PROC_NEW }, "its proc is not counted", "new item's proc")
end
scenarios.loot_gains_tip_use_trinket = function()
    tipCase({ id = USE_TRINKET }, "its use effect is not counted", "on-use trinket")
end
scenarios.loot_gains_tip_set_bonus = function()
    tipCase({ id = SET_PIECE, gains = { { item = SET_PIECE, slot = 8, pct = 0.0, err = 0.2, dps = 0, flags = "c4x" } } },
        "its set bonus is not counted", "set piece")
end
scenarios.loot_gains_tip_worn_proc = function()
    tipCase({ id = PLAIN_BOOTS, worn = PROC_WORN }, "your worn item's proc is not counted", "worn proc")
end
scenarios.loot_gains_tip_worn_use = function()
    MOCK.items[USE_WORN] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_TRINKET", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.items[PLAIN_TRINKET] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_TRINKET", stats = { ITEM_MOD_STRENGTH_SHORT = 30 } }
    local ns = tipCase({ id = PLAIN_TRINKET, worn = USE_WORN, wornSlots = { 13, 14 }, procs = { [USE_WORN] = true } },
        "your worn item's use effect is not counted", "worn use effect")
    check(ns.Loot.GainCell(PLAIN_TRINKET).tag:find("\226\136\146?", 1, true), "the list cell: the minus mark")
end
scenarios.loot_gains_tip_both = function()
    tipCase({ id = PROC_NEW, worn = PROC_WORN }, "both items' effects are not counted", "both")
end
-- With the item tooltip's gain line switched off, the row still says it, once.
scenarios.loot_gains_tip_gain_off = function()
    local ns = partialCase({ id = PROC_NEW })
    ns.DB().lootTipGain = false
    for _, w in ipairs(hoverTips(ns, PROC_NEW)) do
        local gains = 0
        for _, l in ipairs(w[2]) do
            if (plain(l.text) .. " " .. plain(l.value)):find("Gain for you", 1, true) then gains = gains + 1 end
        end
        check(gains == 1, w[1] .. ", section off: the row's own line, once (" .. gains .. ")")
    end
end

-- The Loot row's tooltip is a row tooltip (Tooltip.lua's: above its row from the row's left
-- edge, kept on the screen): a row reaching the right edge never pushes it off.
scenarios.loot_gains_tip_row_place = function()
    local ns = gameWarrior(16001)
    local r = ns.LootUI.MakeDropRow(UIParent)
    r.itemId = RING_NEW
    r._l, r._b, r._t, r._r = 300, 600, 640, 1915
    GameTooltip._width, GameTooltip._height = 320, 180
    GameTooltip._points = {}
    r:GetScript("OnEnter")(r)
    local p = GameTooltip._points[#GameTooltip._points]
    check(p and p[1] == "BOTTOMLEFT" and p[2] == UIParent, "placed against the screen: " .. tostring(p and p[1]))
    check(p and p[4] + 320 <= 1920 and p[4] >= 0, "on the screen horizontally: " .. tostring(p and p[4]))
    check(p and p[5] > 640, "above the row: " .. tostring(p and p[5]))
end

---------------------------------------------------------------------------
-- One classification of a gain (Loot.GainClass) behind every count, filter, sort and alert:
-- a firm upgrade, partly unknown (an effect left out, whatever the counted part), unknown, no
-- gain. Partly unknown and unknown may be upgrades: Upgrades only keeps them, marked, and never
-- counts them "with no gain"; one count (UI.CountGain) says firm upgrades and partly unknown
-- apart everywhere; rows sort by the counted figure; the wishlist alert never says "upgrade"
-- for them.
---------------------------------------------------------------------------
local CLASS = {
    { id = 990661, g = { pct = 2.0, err = 0.2, slot = 10 }, class = "up" },
    { id = 990662, g = { pct = 3.0, err = 0.2, slot = 10, effect = true, effectKind = "proc", note = "effect not counted" }, class = "partly" },
    { id = 990663, g = { pct = -1.5, err = 0.2, slot = 8, effect = true, effectKind = "proc", note = "effect not counted" }, class = "partly" },
    { id = 990664, g = { pct = 0, same = true, slot = 13, effect = true, effectKind = "use", nothingCounted = true }, class = "unknown" },
    { id = 990665, g = { pct = 2.5, err = 0.2, slot = 8, wornEffect = true, note = "your worn item's effect not counted" }, class = "partly" },
    { id = 990666, g = { pct = -1.0, err = 0.2, slot = 9 }, class = "none" },
    { id = 990667, g = { pct = 0.1, err = 0.2, slot = 9, same = true }, class = "none" },
    { id = 990668, unknown = true, class = "unknown" },
    { id = 990669, g = { pct = 1.0, err = 0.2, slot = 6 }, class = "up" },
}
local function classGame()
    local ns = gameWarrior(16001)
    local L, UI = ns.Loot, ns.LootUI
    local byId, list = {}, {}
    for i, c in ipairs(CLASS) do
        byId[c.id] = c
        MOCK.items[c.id] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_HAND", name = "Item " .. i, quality = 3, stats = { ITEM_MOD_STRENGTH_SHORT = 5 } }
        list[#list + 1] = { item = c.id, chance = 10, from = 0, where = "Hollow", source = "dungeon", kind = "boss", slot = "INVTYPE_HAND" }
    end
    local G = L.Gain
    L.Gain = function(x, ...)
        local id = tonumber(x) or tonumber(tostring(x):match("item:(%d+)"))
        local c = id and byId[id]
        if c then if c.unknown then return ns.UNKNOWN, "run" end return c.g end
        return G(x, ...)
    end
    L.GainKey = function() return "classes" end
    UI.Candidates = function(_, source) if source and source ~= "all" and source ~= "dungeon" then return {} end return list end
    return ns, L, UI, byId
end

scenarios.loot_gains_class_one = function()
    local ns, L = classGame()
    for _, c in ipairs(CLASS) do
        local got = L.GainClass(L.Gain(c.id))
        check(got == c.class, c.id .. ": " .. tostring(got) .. " (want " .. c.class .. ")")
    end
    check(L.GainClass(nil) == "unknown" and L.GainClass(ns.UNKNOWN) == "unknown", "no figure: unknown")
end

scenarios.loot_gains_class_alert = function()
    local ns, L = classGame()
    check(L.AlertGain(L.Gain(990661)) == "upgrade +2.0%", "a firm upgrade: " .. tostring(L.AlertGain(L.Gain(990661))))
    for _, id in ipairs({ 990662, 990663, 990665 }) do
        local s = L.AlertGain(L.Gain(id))
        check(s and not s:find("upgrade", 1, true) and plain(s):find("gain partly unknown", 1, true) and plain(s):find(L.GainMark(L.Gain(id)), 1, true),
            id .. ": partly unknown, with the mark: " .. tostring(s and plain(s)))
    end
    check(plain(L.AlertGain(L.Gain(990664)) or "") == "gain partly unknown", "nothing counted: no figure")
    check(L.AlertGain(L.Gain(990666)) == nil and L.AlertGain(L.Gain(990668)) == nil, "no gain, unknown: left out")
    -- The alert itself.
    local subs = {}
    ns.Alerts.Notice = function(_, _, sub) subs[#subs + 1] = sub return true end
    L.Wish = function() return true end
    ns.DB().enabled, ns.DB().lootWishAlert = true, true
    L.WishAlerts({ { id = 990662 } }, "loot")
    check(subs[1] and not subs[1]:find("upgrade", 1, true) and plain(subs[1]):find("+3.0% +?", 1, true), "the alert: " .. tostring(subs[1] and plain(subs[1])))
    L.WishAlerts({ { id = 990661 } }, "loot")
    check(subs[2] and plain(subs[2]):find("upgrade +2.0%", 1, true), "a firm one: " .. tostring(subs[2] and plain(subs[2])))
end

scenarios.loot_gains_class_upgrades_only = function()
    local ns, L, UI = classGame()
    L.PageOption("upgrades", true)
    local rows = {}
    for _, c in ipairs(CLASS) do rows[#rows + 1] = { item = c.id } end
    local counter = {}
    local kept = UI.UsableRows(rows, counter)
    local keep = {}
    for _, r in ipairs(kept) do keep[r.item] = true end
    for _, c in ipairs(CLASS) do
        check((keep[c.id] or false) == (c.class ~= "none"), c.id .. " (" .. c.class .. "): kept " .. tostring(keep[c.id]))
    end
    check(counter.notUp == 2 and counter.partlyUp == 3 and counter.unknownUp == 2,
        "counted: " .. tostring(counter.notUp) .. " no gain, " .. tostring(counter.partlyUp) .. " partly, " .. tostring(counter.unknownUp) .. " unknown")
    local hidden, keptNote = UI.UpKeepNotes(counter, "drop")
    check(hidden == "2 drops with no gain for you" and keptNote == "3 partly unknown, 2 with gain ? (they may be upgrades)",
        "notes: " .. tostring(hidden) .. " / " .. tostring(keptNote))
    L.PageOption("upgrades", false)
end

scenarios.loot_gains_class_counts = function()
    local ns, L, UI = classGame()
    local rows = UI.Upgrades(60, "all", "all")
    check(rows.up == 2 and rows.partly == 3 and rows.unknownGain == 2, "counts: " .. rows.up .. " up, " .. tostring(rows.partly) .. " partly, " .. rows.unknownGain .. " unknown")
    -- Sorted by the counted figure (x chance), firm and partly unknown together; ? then no gain after.
    local order = {}
    for _, r in ipairs(rows) do order[#order + 1] = r.item end
    check(table.concat(order, " ", 1, 5) == "990662 990665 990661 990669 990663", "by the counted figure: " .. table.concat(order, " "))
    local u = { [order[6]] = true, [order[7]] = true }
    check(u[990664] and u[990668], "then the ? gains, nothing counted included: " .. table.concat(order, " "))
    -- Zero terms after the first are left out; the first stays even at zero.
    check(UI.GainCountText(1, 0, 0) == "1 upgrade" and UI.GainCountText(0, 0, 0) == "0 upgrades"
        and UI.GainCountText(1, 4, 0) == "1 upgrade  \194\183  4 partly unknown"
        and UI.GainCountText(0, 0, 2) == "0 upgrades  \194\183  2 unknown", "count lines drop zero terms")
    -- Next upgrades: firm only.
    for _, r in ipairs(UI.NextUpgrades(rows, 9)) do check(L.GainClass(r.g) == "up", "Next upgrades: firm only (" .. r.item .. ")") end
    -- Home: firm upgrades, partly unknown apart.
    local up, partly = UI.UpgradeCount()
    check(up == 2 and partly == 3, "UpgradeCount " .. tostring(up) .. " / " .. tostring(partly))
    local home = plain(L.HomeStatus().text)
    check(home:find("2 upgrades  \194\183  3 partly unknown", 1, true), "Home: " .. home)
    local page = plain(UI.PageStatus().text)
    check(page:find("2 upgrades  \194\183  3 partly unknown", 1, true), "Home's cached line: " .. page)
    -- The All upgrades header agrees.
    UI.ShowPage("foryou", "All upgrades")
    MOCK.RunTimers()
    for _ = 1, 20 do MOCK.Tick(0.05) MOCK.RunTimers() end
    UI.Refresh()
    local sub = plain(UI.Views().upgrades.card.sub:GetText())
    check(sub:find("2 upgrades  \194\183  3 partly unknown  \194\183  2 unknown", 1, true), "header: " .. sub)
    -- The Overview's Next upgrades lists firm upgrades only: its line points to All upgrades.
    UI.ShowPage("foryou", "Overview")
    MOCK.RunTimers()
    for _ = 1, 20 do MOCK.Tick(0.05) MOCK.RunTimers() end
    UI.Refresh()
    local nsub = plain(UI.Views().overview.next.sub:GetText())
    check(nsub == "2 upgrades  \194\183  3 partly unknown  \194\183  2 unknown in All upgrades", "Next upgrades line: " .. nsub)
end

scenarios.loot_gains_class_best_place = function()
    local ns, L, UI = classGame()
    local inst = { id = 9101, name = "Hollow", minLevel = 55, maxLevel = 60 }
    local drops = {}
    for _, c in ipairs(CLASS) do drops[#drops + 1] = { item = c.id, chance = 10, from = 0 } end
    L.Drops = function(kind, id) if kind == "instance" and id == 9101 then return drops end return {} end
    L.Quests = function() return {} end
    L.Usable = function() return nil end
    ns.Data.Forget("lootui:rank")
    local e = UI.ScorePlace(inst, 60, "Alliance")
    -- Only the firm upgrades score: (2.0 + 1.0) x 10 %.
    check(approx(e.score, 0.3, 1e-9) and e.ups == 2 and e.partly == 3 and e.unknownGain == 2,
        "score " .. e.score .. ", " .. e.ups .. " upgrades, " .. tostring(e.partly) .. " partly, " .. e.unknownGain .. " unknown")
    check(plain(UI.BestNote(e)) == "Expected gain per run +0.3%  \194\183  2 upgrades  \194\183  3 partly unknown", "best note: " .. plain(UI.BestNote(e)))
    -- Quest rewards whose gain is ? count with the place's ? gains, without asking whether you
    -- can use them; a choice of a ? and a no-gain item counts once.
    local usableReads = 0
    local usable0 = L.Usable
    L.Usable = function(...) usableReads = usableReads + 1 return usable0(...) end
    L.Drops = function() return {} end
    L.Quests = function(id) if id == 9101 then return { { id = 1, reward = { 990668 }, choice = { 990668, 990666 } } } end return {} end
    local q = UI.ScorePlace(inst, 60, "Alliance")
    check(q.unknownGain == 2 and q.ups == 0, "quest rewards with gain ?: counted (" .. tostring(q.unknownGain) .. ")")
    check(usableReads == 0, "no usability read for a ? reward (" .. usableReads .. ")")
    L.Usable = usable0
end

-- Best in Slot's own numbers (a saved simulation, an estimate, the search) carry the effects too.
scenarios.loot_gains_class_bis_effects = function()
    local ns = partialCase({ id = PROC_NEW })
    local B = ns.LootBis
    check(B and B.Effects, "Best in Slot marks its own numbers")
    local g = B.Effects({ pct = 2.0, err = 0.2, source = "simulator" }, PROC_NEW, 8)
    check(g.effect and ns.Loot.GainMark(g) == " +?", "a saved simulation of a proc item: marked")
    local text = plain((B.GainFmt(g)))
    check(text == "+2.0% +?", "BiS figure: " .. text)
    local w = B.Effects({ pct = 2.0, err = 0.2, source = "simulator" }, PLAIN_BOOTS, 8)
    check(not ns.Loot.GainMark(w), "a plain item: no mark")
end

-- The gain shows once when the item tooltip's own section wrote nothing (the item still
-- loading on Classic Era: the game's item post-call has not run), and a row tooltip whose
-- place cannot be read is still placed (over its row).
scenarios.loot_gains_tip_not_cached = function()
    local ns = partialCase({ id = PROC_NEW })
    local function count(lines)
        local n = 0
        for _, l in ipairs(lines) do if (plain(l.text) .. " " .. plain(l.value)):find("Gain for you", 1, true) then n = n + 1 end end
        return n
    end
    local r = ns.LootUI.MakeDropRow(UIParent)
    r.itemId = PROC_NEW
    local n = count(hoverLines(function() MOCK.itemTooltips = false r:GetScript("OnEnter")(r) end))
    check(n == 1, "Loot row, item not cached: the gain once (" .. n .. ")")
    n = count(hoverLines(function() MOCK.itemTooltips = false ns.MarketUI.GainTip(PROC_NEW)(UIParent) end))
    check(n == 1, "AH cell, item not cached: the gain once (" .. n .. ")")
    -- A row with no readable place still shows (the middle of the screen, never anchored to the row).
    r._l, r._b, r._t = nil, nil, nil
    GameTooltip._points = {}
    r:GetScript("OnEnter")(r)
    local p = GameTooltip._points[#GameTooltip._points]
    check(p and p[1] == "CENTER" and p[2] == UIParent, "placed on the screen: " .. tostring(p and p[1]))
end

-- A link the game hands out without its name ("|h[]|h" while its item cache is cold) is the same
-- item: the same gain (one cache entry for both forms of a random-bonus link) and the same shown
-- name (the pane's You wear, the roll note's "instead of"), named by its item id.
scenarios.loot_gains_nameless_link = function()
    local ns = gameWarrior(16001)
    local L, UI = ns.Loot, ns.LootUI
    local NAMES = { [RING_A] = "Ring A", [SUFFIX] = "Boots of the Bear" }
    GetItemInfo = function(v)
        local id = type(v) == "number" and v or tonumber(tostring(v):match("item:(%d+)"))
        return id and NAMES[id] or nil
    end
    local function nameless(link) return (link:gsub("|h%[.-%]|h", "|h[]|h")) end
    -- The gain.
    MOCK.items[SUFFIX] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { RESISTANCE0_NAME = 100 } }
    MOCK.suffixStats = { [-15] = { ITEM_MOD_STRENGTH_SHORT = 6 } }
    MOCK.suffixCounted = true
    saveRun(ns)
    local bear = suffixLink(SUFFIX, -15, "Boots of the Bear")
    local g1 = L.Gain(bear)
    local g2 = L.Gain(nameless(bear))
    check(g1 ~= ns.UNKNOWN and approx(g1.pct, 1.2, 1e-9), "the named link's gain: " .. tostring(g1 ~= ns.UNKNOWN and g1.pct or g1))
    check(rawequal(g1, g2), "the nameless link: the same gain, from the same cache entry")
    ns.Sim.Invalidate()
    saveRun(ns)
    g2 = L.Gain(nameless(bear))
    g1 = L.Gain(bear)
    check(g2 ~= ns.UNKNOWN and rawequal(g1, g2) and approx(g1.pct, 1.2, 1e-9), "nameless first, then named: the same gain")
    -- The shown name: the pane's You wear and the roll note's "instead of", named and nameless alike.
    local f = rollFrame(1, 5)
    GetLootRollItemLink = function(r) return r == 5 and MOCK.ItemLink(RING_NEW, "Rolled") or nil end
    GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, false, true, true, false end
    local function shown()
        ns.Sim.Invalidate()
        saveRun(ns)
        UI.ShowItem(RING_NEW)
        local wear = plain(UI.Frame().pane.facts:GetText()):match("You wear: ([^\n]*)") or "(none)"
        check(L.ShowRollNote(5), "a note")
        local n = L.RollNoteFor(f)
        return wear, n.item:IsShown() and n.item:GetText() or "(no item)"
    end
    local wearNamed, itemNamed = shown()
    MOCK.equipped[11] = nameless(MOCK.ItemLink(RING_A, "Ring A"))
    local wearNameless, itemNameless = shown()
    check(wearNamed == "Ring A" and wearNameless == "Ring A", "You wear: " .. wearNamed .. " / " .. wearNameless)
    check(plain(itemNamed):find("Ring A", 1, true) and itemNameless == itemNamed,
        "instead of: " .. itemNamed .. " / " .. itemNameless)
end

-- Two random-bonus variants of one item are two items: each its own gain (the cache is keyed by
-- the item string, suffix included); the same variant at another link level is one entry.
scenarios.loot_gains_suffix_variants = function()
    local ns = gameWarrior(16001)
    local L = ns.Loot
    MOCK.items[SUFFIX] = { classID = 4, subclassID = 4, equipLoc = "INVTYPE_FEET", stats = { RESISTANCE0_NAME = 100 } }
    MOCK.suffixStats = { [-15] = { ITEM_MOD_STRENGTH_SHORT = 6 }, [-16] = { ITEM_MOD_STAMINA_SHORT = 6 } }
    MOCK.suffixCounted = true
    saveRun(ns)
    local bear = suffixLink(SUFFIX, -15, "Boots of the Bear")
    local whale = suffixLink(SUFFIX, -16, "Boots of the Whale")
    local g1, g2 = L.Gain(bear), L.Gain(whale)
    check(g1 ~= ns.UNKNOWN and approx(g1.pct, 1.2, 1e-9), "the Bear's gain: " .. tostring(g1 ~= ns.UNKNOWN and g1.pct or g1))
    check(not rawequal(g1, g2) and (g2 == ns.UNKNOWN or not approx(g2.pct, 1.2, 1e-9)),
        "the Whale is not the Bear's cached gain: " .. tostring(g2 ~= ns.UNKNOWN and g2.pct or g2))
    local bearLater = (bear:gsub(":12345:60:", ":12345:61:"))
    check(rawequal(L.Gain(bearLater), g1), "the Bear at the next link level: the same cache entry")
end

-- A random-bonus item read without its name: the game's name for its item id is the base name
-- ("Boots", not "Boots of the Bear"): never shown for it. "?" until the game names the link.
scenarios.loot_gains_suffix_nameless_shown = function()
    local ns = gameWarrior(16001)
    local L, UI = ns.Loot, ns.LootUI
    local SFX_RING = 990617
    MOCK.items[SFX_RING] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 2 } }
    MOCK.suffixStats = { [-16] = { ITEM_MOD_STRENGTH_SHORT = 1 } }
    MOCK.suffixCounted = true
    local eagle = suffixLink(SFX_RING, -16, "Band of the Eagle")
    local byLink = false
    GetItemInfo = function(v)
        if type(v) == "number" then return v == SFX_RING and "Band" or (v == RING_NEW and "Rolled") or nil end
        local id = tonumber(tostring(v):match("item:(%d+)"))
        if id == SFX_RING then return byLink and "Band of the Eagle" or nil end
        return id == RING_NEW and "Rolled" or nil
    end
    local f = rollFrame(1, 5)
    GetLootRollItemLink = function(r) return r == 5 and MOCK.ItemLink(RING_NEW, "Rolled") or nil end
    GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, false, true, true, false end
    MOCK.equipped[11] = (eagle:gsub("|h%[.-%]|h", "|h[]|h"))
    local function shown()
        ns.Sim.Invalidate()
        saveRun(ns)
        UI.ShowItem(RING_NEW)
        local wear = plain(UI.Frame().pane.facts:GetText()):match("You wear: ([^\n]*)") or "(none)"
        check(L.ShowRollNote(5), "a note")
        local n = L.RollNoteFor(f)
        return wear, n.item:IsShown() and plain(n.item:GetText()) or "(no item)"
    end
    local wear, item = shown()
    check(not wear:find("Band", 1, true), "You wear: never the base name: " .. wear)
    check(not item:find("Band", 1, true), "instead of: never the base name: " .. item)
    byLink = true
    wear, item = shown()
    check(wear == "Band of the Eagle", "You wear, once the game names the link: " .. wear)
    check(item:find("Band of the Eagle", 1, true), "instead of, once the game names the link: " .. item)
end

-- An effect not loaded yet (effectPending: the client has not got that item): the mark of its
-- side, never a firm green figure, never counted as an upgrade, never an "upgrade" alert; an
-- unreadable worn item: "your worn item's effect can't be read", never a proc it never read.
scenarios.loot_gains_class_pending_unread = function()
    local ns = gameWarrior(16001)
    local L = ns.Loot
    local pend = { pct = 6.0, est = true, slot = 10, effectPending = "new" }
    check(L.GainClass(pend) == "partly", "pending: partly unknown, not " .. L.GainClass(pend))
    check(L.GainMark(pend) == " +?" and L.GainTone(pend) ~= "good", "pending: the +? mark, not green")
    check(plain(L.GainFigure(pend)):find("+6.0% +?", 1, true), "pending figure: " .. plain(L.GainFigure(pend)))
    check(not (L.AlertGain(pend) or ""):find("upgrade", 1, true), "pending: no 'upgrade' alert")
    check(not ns.LootUI.IsUp(pend), "pending: not an upgrade")
    check(L.EffectReason(pend) == "its effect is not loaded yet", "pending reason: " .. tostring(L.EffectReason(pend)))
    local wornPend = { pct = 2.0, slot = 8, effectPending = "worn" }
    check(L.GainMark(wornPend) == " \226\136\146?" and L.EffectReason(wornPend) == "your worn item's effect is not loaded yet",
        "worn pending: the minus mark and its reason")
    local unread = { pct = 2.0, slot = 8, wornEffect = true, wornUnread = true, note = "your worn item's effect not counted" }
    check(L.EffectReason(unread) == "your worn item's effect can't be read", "unreadable worn item: " .. tostring(L.EffectReason(unread)))
    check((L.GainWhy(unread)) == "your worn item's effect can't be read", "and the tooltip's reason line says the same")
end

-- Home open while the gain lists build: its Loot line follows when they land (Nav.StatusChanged),
-- not only after the status's 30 s age; never left at "upgrades ?" or an old best place.
scenarios.loot_gains_home_redraw = function()
    local ns, L, UI = classGame()
    ns.Nav.ShowHome()
    local function line()
        local l = ns.Nav.Home().lineByKey.loot
        return l and plain(l.status:GetText()) or "(no line)"
    end
    check(line():find("upgrades ?", 1, true), "before the lists: upgrades ? (" .. line() .. ")")
    UI.Upgrades(60, "all", "all")
    UI.BestFor(60)
    for _ = 1, 10 do MOCK.Tick(0.2) end
    local want = plain(L.HomeStatus().text)
    check(want:find("2 upgrades", 1, true), "HomeStatus counts: " .. want)
    check(line() == want, "Home's line follows within two seconds: " .. line() .. " / " .. want)
end

-- Home's Loot line in its three states: before the gain lists are built (the page's lead-in,
-- "upgrades ?"); built while the page is new ("new" first, then the status); built (the
-- status: best place, counts without zero terms, the wishlist only when it has items).
scenarios.loot_gains_home_line_states = function()
    local ns, L, UI = classGame()
    local function text() return plain(L.HomeStatus().text) end
    local before = text()
    print("trace: Home before the lists: " .. before)
    check(before == "new where gear drops for your level, a wishlist that tells you when it drops  \194\183  best: " .. UI.BestPlace()
        .. "  \194\183  upgrades ?", "before: the lead-in, the best place and upgrades ?, no wishlist part (" .. before .. ")")
    UI.Upgrades(60, "all", "all")
    UI.BestFor(60)
    local best = UI.BestPlace()
    local new = text()
    print("trace: Home built, page new: " .. new)
    check(new == "new  \194\183  best: " .. best .. "  \194\183  2 upgrades  \194\183  3 partly unknown  \194\183  2 unknown", "built and new: " .. new)
    check(L.HomeStatus().text:find(ns.Style.ToneHex("accent"), 1, true) == 1 or L.HomeStatus().parts[1]:find("new", 1, true), "the new tag first")
    L.PageOption("hint:foryou", false)
    for _, id in ipairs({ 990661, 990662 }) do L.SetWish(id, true) end
    local built = text()
    print("trace: Home built: " .. built)
    check(built == "best: " .. best .. "  \194\183  2 upgrades  \194\183  3 partly unknown  \194\183  2 unknown  \194\183  wishlist 2", "built: " .. built)
    for _, id in ipairs({ 990661, 990662 }) do L.SetWish(id, false) end
    local empty = text()
    check(not empty:find("wishlist", 1, true), "no wishlist part when it is empty: " .. empty)
end

-- A firm negative ("nothing better", "0 upgrades") only when nothing may be an upgrade: the map
-- pins, the place tiles, the boss heading's best, the Overview's empty line; Home and the
-- Overview count the ? gains as the All upgrades header does; the tone follows the class.
scenarios.loot_gains_class_negatives = function()
    local ns, L, UI = classGame()
    local P = ns.LootPins
    -- Places: only partly unknown, only ?, only no gain, one firm.
    local places = {
        partly = { ups = 0, partly = 1, unknownGain = 0, score = 0, unknownChance = 0 },
        unknown = { ups = 0, partly = 0, unknownGain = 2, score = 0, unknownChance = 0 },
        none = { ups = 0, partly = 0, unknownGain = 0, score = 0, unknownChance = 0 },
        firm = { ups = 1, partly = 0, unknownGain = 0, score = 0.2, unknownChance = 0 },
    }
    local ids = { partly = 9201, unknown = 9202, none = 9203, firm = 9204 }
    local at0 = UI.UpgradesAt
    UI.UpgradesAt = function(id) for k, v in pairs(ids) do if v == id then return places[k] end end return at0(id) end
    local function pin(k) return plain(P.ForYouValue({ id = ids[k], name = k })[1]) end
    check(pin("partly") == "1 partly unknown", "pin, partly unknown only: " .. pin("partly"))
    check(pin("unknown") == "upgrades ?" or pin("unknown"):find("?", 1, true), "pin, ? only: " .. pin("unknown"))
    check(pin("none") == "nothing better", "pin, no gain: " .. pin("none"))
    check(pin("firm") == "1 upgrade", "pin, firm: " .. pin("firm"))
    for _, k in ipairs({ "partly", "unknown" }) do check(not pin(k):find("nothing better", 1, true), "no firm negative: " .. k) end
    local tags = UI.PlaceTags({ id = ids.partly, name = "p" })
    check(tags[1] and tags[1][1] == "1 partly unknown" and tags[1][2] == "unknown", "tile tag: partly unknown")
    UI.UpgradesAt = at0
    -- The tone follows the class: a no-gain under the noise is never green.
    check(L.GainTone({ pct = 0.03, est = true }) ~= "good" and L.GainClass({ pct = 0.03, est = true }) == "none", "tiny no-gain: not green")
    check(L.GainTone({ pct = 2.0 }) == "good", "a firm gain: green")
    -- The boss heading's best: a +? or ? drop is the ? tag, never "best +x%"; a firm one is.
    local head = UI.MakeBossHead(UIParent)
    head:SetBest({ { item = 990662 } })
    check(head.rightTag:IsShown() and not head.right:IsShown(), "boss: a +? drop is the ? tag")
    head:SetBest({ { item = 990664 } })
    check(head.rightTag:IsShown(), "boss: a nothing-counted drop is the ? tag")
    head:SetBest({ { item = 990661 }, { item = 990662 } })
    check(head.right:IsShown() and plain(head.right:GetText()) == "best +2.0%", "boss: the firm one: " .. plain(head.right:GetText()))
    head:SetBest({ { item = 990666 } })
    check(plain(head.right:GetText()) == "nothing better", "boss: no gain")
    -- Every gain partly unknown or ?: the Overview never says "nothing better".
    local list = {}
    for _, id in ipairs({ 990662, 990663, 990664, 990668 }) do
        list[#list + 1] = { item = id, chance = 10, from = 0, where = "Hollow", source = "dungeon", kind = "boss", slot = "INVTYPE_HAND" }
    end
    UI.Candidates = function(_, source) if source and source ~= "all" and source ~= "dungeon" then return {} end return list end
    L.GainKey = function() return "negatives" end
    UI.ShowPage("foryou", "Overview")
    MOCK.RunTimers()
    for _ = 1, 20 do MOCK.Tick(0.05) MOCK.RunTimers() end
    UI.Refresh()
    local v = UI.Views().overview
    local empty = plain(v.empty:GetText())
    print("trace: Overview empty line: " .. empty)
    print("trace: Overview count line: " .. plain(v.next.sub:GetText()))
    check(v.empty:IsShown() and not empty:find("Nothing better", 1, true) and empty == "No sure upgrade yet: some drops may be one. See All upgrades.",
        "Overview, all partly or ?: " .. empty)
    check(plain(v.next.sub:GetText()) == "0 upgrades  \194\183  2 partly unknown  \194\183  2 unknown in All upgrades", "Overview count line: " .. plain(v.next.sub:GetText()))
    -- Home counts the ? gains as the header does.
    local home = plain(L.HomeStatus().text)
    print("trace: Home, all partly or ?: " .. home)
    check(home:find("0 upgrades  \194\183  2 partly unknown  \194\183  2 unknown", 1, true), "Home: " .. home)
end

-- After a gear change (a new gain key) and before the list is built again, Home shows no old
-- counts: "upgrades …".
scenarios.loot_gains_home_building = function()
    local ns, L, UI = classGame()
    UI.Upgrades(60, "all", "all")
    UI.BestFor(60)
    check(plain(L.HomeStatus().text):find("2 upgrades", 1, true), "built: counts")
    L.GainKey = function() return "classes-after-a-gear-change" end
    ns.Data.Changed("gear")
    local home = plain(L.HomeStatus().text)
    print("trace: Home while building: " .. home)
    check(not home:find("upgrade ", 1, true) and not home:find("upgrades  ", 1, true) and home:find("upgrades \226\128\166", 1, true),
        "while building: upgrades … and no old counts: " .. home)
    UI.Upgrades(60, "all", "all")
    check(plain(L.HomeStatus().text):find("2 upgrades", 1, true), "built again: counts")
end

-- A nothing-counted item ("?") is in the Unknown group, as it is counted.
scenarios.loot_gains_class_unknown_group = function()
    local ns, L, UI = classGame()
    local rows = UI.Upgrades(60, "all", "all")
    for _, r in ipairs(rows) do
        if r.item == 990664 or r.item == 990668 then check(r.group == 3, r.item .. ": the Unknown group (" .. r.group .. ")") end
    end
end

-- A place's ? quest rewards count only when they may be gear for you: not a potion (no gear),
-- not one your class cannot use; and the tiles say a place's upgrades as its pin does.
scenarios.loot_gains_class_rewards_and_tiles = function()
    local ns, L, UI = classGame()
    local POTION, FORBIDDEN, RECIPE = 990681, 990682, 990683
    MOCK.items[POTION] = { classID = 0, subclassID = 1, name = "Potion", quality = 1 }
    MOCK.items[RECIPE] = { classID = 9, subclassID = 1, name = "A recipe", quality = 2 }
    MOCK.items[FORBIDDEN] = { classID = 2, subclassID = 19, equipLoc = "INVTYPE_RANGEDRIGHT", name = "A wand", quality = 3, stats = {} }
    local G = L.Gain
    -- 16811 (Boots of Prophecy): its own mask says priests only, outside any class quest.
    local PRIEST_ONLY = 16811
    L.Gain = function(x, ...)
        local n = tonumber(x)
        if n == FORBIDDEN or n == RECIPE or n == PRIEST_ONLY then return ns.UNKNOWN, "run" end
        return G(x, ...)
    end
    L.Drops = function() return {} end
    -- The second quest is a mage's class quest: its reward is not the warrior's.
    L.Quests = function(id) if id == 9401 then return { { id = 1, reward = { POTION, FORBIDDEN, RECIPE, PRIEST_ONLY, 990668 }, choice = { POTION, FORBIDDEN } },
        { id = 2, classes = 128, reward = { 990668 } } } end return {} end
    L.Usable = function() return nil end
    local e = UI.ScorePlace({ id = 9401, name = "Q", minLevel = 55, maxLevel = 60 }, 60, "Alliance")
    check(e.unknownGain == 1, "only the ? reward that may be your gear counts (" .. e.unknownGain .. ")")
    -- Tiles: the same parts as the pin, in the pin's order.
    local at0 = UI.UpgradesAt
    local places = { [9402] = { ups = 0, partly = 0, unknownGain = 3 }, [9403] = { ups = 2, partly = 1, unknownGain = 1 } }
    UI.UpgradesAt = function(id) return places[id] or at0(id) end
    local t1 = UI.PlaceTags({ id = 9402, name = "a" })
    check(t1[1] and t1[1][1] == "upgrades" and t1[1][2] == "unknown", "a tile with only ? gains: the ? tag, as its pin")
    local t2 = UI.PlaceTags({ id = 9403, name = "b" })
    check(t2[1][1] == "2 upgrades" and t2[2][1] == "1 partly unknown" and t2[2].optional and t2[3][1] == "upgrades",
        "upgrades, partly unknown (optional), then ?")
    check(plain(ns.LootPins.ForYouValue({ id = 9403, name = "b" })[1]) == "2 upgrades  \194\183  1 partly unknown  \194\183  ? upgrades"
        or plain(ns.LootPins.ForYouValue({ id = 9403, name = "b" })[1]):find("^2 upgrades  \194\183  1 partly unknown"), "the pin in the same order: "
        .. plain(ns.LootPins.ForYouValue({ id = 9403, name = "b" })[1]))
    UI.UpgradesAt = at0
end

-- Home's Loot line is read again on a gear change (not only after its 30 s age).
scenarios.loot_gains_home_follows_gear = function()
    local ns, L, UI = classGame()
    UI.Upgrades(60, "all", "all")
    UI.BestFor(60)
    ns.Nav.ShowHome()
    for _ = 1, 10 do MOCK.Tick(0.2) end
    local reads = 0
    local status0 = UI.PageStatus
    UI.PageStatus = function(...) reads = reads + 1 return status0(...) end
    ns.Data.Changed("gear")
    for _ = 1, 10 do MOCK.Tick(0.2) end
    UI.PageStatus = status0
    check(reads >= 1, "a gear change: Home's Loot line read again within two seconds (" .. reads .. ")")
end

-- A tile too narrow for its level text and every tag: the quests tag goes first, then the
-- partly unknown tag, then the ? tag; the firm upgrades tag is the last to go (never before them).
scenarios.loot_gains_tile_keeps_firm_tag = function()
    local ns = classGame()
    local Style = ns.Style
    local tile = Style.ArtTile(UIParent)
    tile:SetSize(300, 100)
    local tags = {}
    ns.LootUI.PlaceGainParts(2, 1, 1, tags)
    tile:Set({ name = "A place", level = "Level 55 - 60, a long band", tags = tags })
    local shown = {}
    for i = 1, tile.tagPool.n or 0 do shown[#shown + 1] = tile.tagPool[i].value end
    check(shown[1] == "2 upgrades", "the firm upgrades tag stays: " .. table.concat(shown, ", "))
    check(#shown < 3, "something left out at that width: " .. table.concat(shown, ", "))
    -- Wide enough for all of them: all three, in order.
    tile:SetSize(900, 100)
    tile:Set({ name = "A place", level = "Level 55 - 60", tags = tags })
    shown = {}
    for i = 1, tile.tagPool.n or 0 do shown[#shown + 1] = tile.tagPool[i].value end
    check(#shown == 3 and shown[1] == "2 upgrades" and shown[2] == "1 partly unknown", "wide: every tag: " .. table.concat(shown, ", "))
end

-- Home's line read again after only the counts changed (a gain list built): what it reads of the
-- wishlist is kept, not read again; a wish or a drop seen reads it again.
scenarios.loot_gains_home_wishlist_kept = function()
    local ns, L, UI = classGame()
    L.HomeStatus()
    local reads = 0
    local seen0 = L.WishesSeen
    L.WishesSeen = function(...) reads = reads + 1 return seen0(...) end
    UI.Upgrades(60, "all", "all")
    UI.BestFor(60)
    local built = plain(L.HomeStatus().text)
    check(built:find("2 upgrades", 1, true), "the counts: " .. built)
    check(reads == 0, "only the counts changed: the wishlist part kept (" .. reads .. " reads)")
    L.SetWish(990661, true)
    local wished = plain(L.HomeStatus().text)
    check(reads == 1 and wished:find("wishlist 1", 1, true), "a wish: read again (" .. reads .. "): " .. wished)
    ns.Data.Changed("lootSeen")
    L.HomeStatus()
    check(reads == 2, "a drop seen: read again (" .. reads .. ")")
    L.SetWish(990661, false)
    L.WishesSeen = seen0
end

-- A tile's tags are kept per place while its counts hold (a grid redraw makes none) and follow
-- each count that changes: firm upgrades, partly unknown, ?, quests.
scenarios.loot_gains_tile_tags_follow_counts = function()
    local ns, L, UI = classGame()
    local place = { ups = 1, partly = 0, unknownGain = 0, score = 0.2, unknownChance = 0 }
    local quests = 0
    local at0, qc0 = UI.UpgradesAt, L.QuestCount
    UI.UpgradesAt = function(id) if id == 9301 then return place end return at0(id) end
    L.QuestCount = function(id) if id == 9301 then return quests end return qc0(id) end
    local inst = { id = 9301, name = "t" }
    local function words(tags)
        local out = {}
        for i, t in ipairs(tags) do out[i] = t[1] end
        return table.concat(out, ", ")
    end
    local a = UI.PlaceTags(inst)
    check(UI.PlaceTags(inst) == a and words(a) == "1 upgrade", "counts unchanged: the same tags (" .. words(a) .. ")")
    place.ups = 2
    check(words(UI.PlaceTags(inst)) == "2 upgrades", "firm count: " .. words(UI.PlaceTags(inst)))
    place.partly = 1
    check(words(UI.PlaceTags(inst)) == "2 upgrades, 1 partly unknown", "partly: " .. words(UI.PlaceTags(inst)))
    place.unknownGain = 3
    check(words(UI.PlaceTags(inst)) == "2 upgrades, 1 partly unknown, upgrades", "?: " .. words(UI.PlaceTags(inst)))
    quests = 2
    check(words(UI.PlaceTags(inst)) == "2 upgrades, 1 partly unknown, upgrades, 2 quests", "quests: " .. words(UI.PlaceTags(inst)))
    -- A band's tags are its own (it adds to them): never the tile's kept list.
    check(UI.PlaceTags(inst, { long = true }) ~= UI.PlaceTags(inst), "a band's tags: a list of its own")
    UI.UpgradesAt, L.QuestCount = at0, qc0
end

-- A client with C_Item.GetItemInfo and no global GetItemInfo (a Forever build): the item's
-- link, a name typed into the search and the item's name still come from the client.
scenarios.loot_item_info_c_item_only = function()
    local ns = gameWarrior(16001)
    local L = ns.Loot
    local ID, NAME = 990671, "Ring of the Client"
    local link = MOCK.ItemLink(ID, NAME)
    local gii0, cgii0, byId0 = GetItemInfo, C_Item.GetItemInfo, C_Item.GetItemNameByID
    GetItemInfo = nil
    C_Item.GetItemInfo = function(x)
        if x == ID or x == NAME or x == link then return NAME, link, 3, 60 end
        return nil
    end
    C_Item.GetItemNameByID = nil
    local ok, err = pcall(function()
        check(L.ItemLink(ID) == link, "the link from C_Item.GetItemInfo: " .. tostring(L.ItemLink(ID)))
        check(L.FindItem(NAME) == ID, "a typed name found through C_Item.GetItemInfo: " .. tostring(L.FindItem(NAME)))
        local name, src = L.ItemName(ID)
        check(name == NAME and src == "game", "the name from the client: " .. tostring(name) .. " " .. tostring(src))
    end)
    GetItemInfo, C_Item.GetItemInfo, C_Item.GetItemNameByID = gii0, cgii0, byId0
    if not ok then error(err, 0) end
end

-- A row's class mask is its 12th field, read in place: a row without it (open to all) ends
-- before its 11th tab, and the next row's fields are not read as its mask.
scenarios.loot_item_class_mask_own_row = function()
    local ns = gameWarrior(16001)
    local L = ns.Loot
    local d = ns.LOOT_DATA
    local A, B, C = 990700, 990701, 990702
    local b = math.floor(A / 256)
    check(math.floor(C / 256) == b, "the three rows share a bucket")
    local old = d.item[b]
    -- A: no mask field; B: named "4" (the mask of one other class); C: mask 4.
    d.item[b] = "\n" .. A .. "\tOpen Ring\t2\t10\t11\t4.0\t\t\t\t\tc1"
        .. "\n" .. B .. "\t4\t2\t10\t11\t4.0\t\t\t\t\tc1"
        .. "\n" .. C .. "\tHunter Ring\t2\t10\t11\t4.0\t\t\t\t\tc1\t4"
    local ok, err = pcall(function()
        check(L.ItemClassAllowed(A) == true, "a row without the mask is open to all: " .. tostring(L.ItemClassAllowed(A)))
        check(L.ItemClassAllowed(C) == false, "a row's own mask for another class: " .. tostring(L.ItemClassAllowed(C)))
    end)
    d.item[b] = old
    if not ok then error(err, 0) end
end

-- Item tooltip notes: every note its own line, joined notes split too (Design TN-1).
scenarios.loot_gains_tip_notes_split = function()
    local ns = boot(16001, { playerLevel = 60 })
    local L = ns.Loot
    local lines = L.NoteLines({}, "a  \194\183  b  \194\183  c")
    check(#lines == 3 and lines[1] == "a" and lines[3] == "c", "split in three")
    check(#L.NoteLines({}, "one") == 1 and #L.NoteLines({}, nil) == 0, "one note, no note")
    local oldSlots, oldGain = L.GainSlots, L.Gain
    L.GainSlots = function() return { 1 } end
    L.Gain = function()
        return { pct = 2.6, est = true, slot = 1, note = "\226\137\136 estimate (spell values not read from the game)  \194\183  Classic stats used (Forever's may differ)" }
    end
    local more = {}
    local t = { Pair = function() end, More = function(_, s) more[#more + 1] = s end }
    L.GainSection(t, 12345)
    local joined = false
    for _, m in ipairs(more) do if m:find("\194\183", 1, true) then joined = true end end
    check(not joined, "no tooltip line joins two notes: " .. table.concat(more, " | "))
    local sawEst, sawClassic = false, false
    for _, m in ipairs(more) do
        if m:find("spell values not read", 1, true) then sawEst = true end
        if m:find("^Classic stats used") then sawClassic = true end
    end
    check(sawEst and sawClassic, "both notes, each on its own line")
    L.GainSlots, L.Gain = oldSlots, oldGain
end
