-- The roll note's answer for every kind of comparison (a truth table, one
-- scenario a row): a firm Need / Greed / Not an upgrade only when every part
-- of the comparison is counted and known. An effect the gain does not count,
-- on the new item or on what it replaces (a proc, a use effect, a set bonus,
-- a proc enchant left on the old weapon, an effect the game hides or has not
-- loaded yet, a proc only a simulation counts when the figure is an
-- estimate) gives "? Gain partly unknown" and Your call (the wishlist still
-- says Need); a tank's "damage only" is a label on a counted figure. A worn
-- item that cannot be read, results of an older model, or an off-hand while
-- you hold a two-hander give "? Gain unknown" and Your call. An item the
-- client has not loaded reads first. The note never calls a roll API. The
-- reading bound runs on a clock that honours each timer's delay.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local MINUS, PLUSMINUS = "\226\136\146", "\194\177"

-- Item ids no generated data holds (the mock game answers for them).
local SWORD, RING_A, RING_B, RING_NEW = 990701, 990702, 990703, 990704
local OLD_BOOTS, BOOTS, WORSE_BOOTS, PROC_BOOTS, PLAIN_BOOTS = 990705, 990706, 990707, 990708, 990709
local PROC_2H, USE_TRINKET, SET_PIECE, ONE_HAND, PROC_OH = 990710, 990711, 990712, 990713, 990714
local INT_BOOTS, DEF_BOOTS, UNCACHED_PROC, BIG_2H = 990715, 990716, 990717, 990718
local HOJ = 11815   -- Hand of Justice: its proc is in the simulator's table

local function item(equipLoc, stats, classID, subclassID)
    return { classID = classID or 4, subclassID = subclassID or 4, equipLoc = equipLoc, stats = stats or {} }
end

-- A level 60 warrior the mock game answers for: a 2H sword, rings of +4 and +8 Strength,
-- old boots of +5 Strength (opts.noBoots: an empty feet slot).
local function warrior(opts)
    opts = opts or {}
    local ns = boot(16001, { playerLevel = 60, secrets = opts.secrets })
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    -- Every input the game gives (the spellbook, weapon skill, the sword's damage line): no
    -- guessed input marks these gains (the guessed setups have their own scenarios).
    IsPlayerSpell = function(id) return id == 12294 end
    UnitAttackBothHands = function() return 300, 0, 300, 0 end
    MOCK.tooltipLines[SWORD] = { "180 - 270 Damage", "Speed 3.60" }
    MOCK.tooltipLines[ONE_HAND] = { "60 - 110 Damage", "Speed 2.60" }
    MOCK.tooltipLines[PROC_OH] = { "40 - 75 Damage", "Speed 1.80" }
    local STR = "ITEM_MOD_STRENGTH_SHORT"
    MOCK.items[SWORD] = item("INVTYPE_2HWEAPON", { [STR] = 20 }, 2, 8)
    MOCK.items[BIG_2H] = item("INVTYPE_2HWEAPON", { [STR] = 30 }, 2, 8)
    MOCK.items[PROC_2H] = item("INVTYPE_2HWEAPON", { [STR] = 10 }, 2, 8)
    MOCK.items[ONE_HAND] = item("INVTYPE_WEAPONMAINHAND", { [STR] = 8 }, 2, 7)
    MOCK.items[PROC_OH] = item("INVTYPE_WEAPONOFFHAND", { [STR] = 4 }, 2, 7)
    MOCK.items[RING_A] = item("INVTYPE_FINGER", { [STR] = 4 }, 4, 0)
    MOCK.items[RING_B] = item("INVTYPE_FINGER", { [STR] = 8 }, 4, 0)
    MOCK.items[RING_NEW] = item("INVTYPE_FINGER", { [STR] = 10 }, 4, 0)
    MOCK.items[OLD_BOOTS] = item("INVTYPE_FEET", { [STR] = 5 })
    MOCK.items[BOOTS] = item("INVTYPE_FEET", { [STR] = 12 })
    MOCK.items[WORSE_BOOTS] = item("INVTYPE_FEET", { [STR] = 3 })
    MOCK.items[PROC_BOOTS] = item("INVTYPE_FEET", { [STR] = 2 })
    MOCK.items[PLAIN_BOOTS] = item("INVTYPE_FEET", { [STR] = 30 })
    MOCK.items[INT_BOOTS] = item("INVTYPE_FEET", { ITEM_MOD_INTELLECT_SHORT = 20 })
    MOCK.items[DEF_BOOTS] = item("INVTYPE_FEET", { ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 10 })
    MOCK.items[USE_TRINKET] = item("INVTYPE_TRINKET", {}, 4, 0)
    MOCK.items[HOJ] = item("INVTYPE_TRINKET", { ITEM_MOD_ATTACK_POWER_SHORT = 20 }, 4, 0)
    MOCK.items[SET_PIECE] = item("INVTYPE_FEET", { [STR] = 5 })
    MOCK.items[UNCACHED_PROC] = item("INVTYPE_FEET", { [STR] = 14 })
    MOCK.equipped[16] = MOCK.ItemLink(SWORD, "Big Sword")
    MOCK.equipped[11] = MOCK.ItemLink(RING_A, "Ring A")
    MOCK.equipped[12] = MOCK.ItemLink(RING_B, "Ring B")
    if not opts.noBoots then MOCK.equipped[8] = MOCK.ItemLink(OLD_BOOTS, "Old Boots") end
    -- Items with a Use / Equip spell (opts.spells: id -> the answer's name, or a function).
    local spells = opts.spells or {}
    GetItemSpell = function(id)
        local v = spells[id]
        if type(v) == "function" then return v() end
        if v then return v, 99999 end
    end
    C_Item.GetItemSpell = GetItemSpell
    ns.Sim.Invalidate()
    return ns
end

-- Saves a finished run for what you wear now (opts.model: another model's numbers).
local DPS = 500
local WEIGHTS = { str = { w = 1.0, err = 0.01 }, ap = { w = 0.5, err = 0.01 }, crit = { w = 10, err = 0.1 } }
local function saveRun(ns, gains, model)
    local fp, mv = ns.Sim.Fingerprint()
    check(fp ~= nil, "a fingerprint for the mock warrior: " .. tostring(mv))
    ns.Sim.Save({ fp = fp, model = model or mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {},
        gains = gains or {}, weights = WEIGHTS })
    ns.Data.Changed("lootSim")
    return fp, mv
end

local rolled = 0
local function rollFrame(i, id)
    local f = _G["GroupLootFrame" .. i]
    if type(f) ~= "table" or type(f.Show) ~= "function" then f = CreateFrame("Frame", "GroupLootFrame" .. i, UIParent) end
    _G["GroupLootFrame" .. i] = f
    f.rollID = id
    f:Show()
    return f
end

-- Rolls `id` (roll 31 in frame 1): the painted note and the advice.
local function roll(ns, id, rid)
    rid = rid or 31
    RollOnLoot = function() rolled = rolled + 1 end
    ConfirmLootRoll = function() rolled = rolled + 1 end
    local f = rollFrame(1, rid)
    GetLootRollItemLink = function(r) return r == rid and MOCK.ItemLink(id, "Rolled") or nil end
    GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, false, true, true, false end
    check(ns.Loot.ShowRollNote(rid), "a note")
    check(rolled == 0, "never a roll API")
    return ns.Loot.RollNoteFor(f), ns.Loot.RollAdvice(rid)
end

local function line(n, a)
    local two = n.figure:IsShown() and plain(n.figure:GetText()) or (n.tag:IsShown() and "[?]") or ""
    return plain(n.verdict:GetText()) .. " | " .. two .. " | " .. plain(n.label:GetText()) .. " | " .. plain(n.suggest:GetText())
end

-- What a row expects: "firm" (verdict key and suggestion given), "partly" (rule 4: Your call,
-- the wishlist's Need; mark = the figure's mark, or nil for the ? tag), "unknown" (? Gain unknown).
local function expect(n, a, want)
    local got = line(n, a)
    if want.kind == "firm" then
        check(a.verdict.key == want.verdict and a.state == want.state and not a.partial,
            "firm " .. want.verdict .. " / " .. want.state .. " expected: " .. got)
    elseif want.kind == "partly" then
        check(a.partial and a.verdict.key == "partly" and plain(n.verdict:GetText()) == "GAIN PARTLY UNKNOWN",
            "gain partly unknown expected: " .. got)
        check(a.state == (want.state or "call"), "suggestion " .. (want.state or "call") .. " expected: " .. got)
        if want.mark then
            check(n.figure:IsShown() and plain(n.figure:GetText()):find(want.mark, 1, true) ~= nil,
                "mark '" .. want.mark .. "' expected: " .. got)
        elseif want.mark == false then
            check(not n.figure:IsShown() and n.tag:IsShown(), "the ? tag expected: " .. got)
        end
    else
        check(a.verdict.key == "unknown" and a.state == "call" and plain(n.suggest:GetText()) == "YOUR CALL",
            "gain unknown, your call expected: " .. got)
    end
    if want.label then check(plain(n.label:GetText()) == want.label, "line 2 '" .. want.label .. "' expected: " .. got) end
end

local function L(ns, key) return ns.Loot.ROLL_TEXT[key] end

---------------------------------------------------------------------------
-- Counted and known: firm answers.
---------------------------------------------------------------------------
scenarios.loot_rollnote_table_counted_better = function()
    local ns = warrior()
    saveRun(ns)
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "firm", verdict = "up", state = "need" })
end
scenarios.loot_rollnote_table_counted_worse = function()
    local ns = warrior()
    saveRun(ns)
    local n, a = roll(ns, WORSE_BOOTS)
    expect(n, a, { kind = "firm", verdict = "down", state = "greed" })
end
scenarios.loot_rollnote_table_empty_slot = function()
    local ns = warrior({ noBoots = true })
    saveRun(ns)
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "firm", verdict = "up", state = "need" })
    check(a.instead and a.instead.empty, "instead of an empty slot")
end
scenarios.loot_rollnote_table_set_counted = function()
    local ns = warrior()
    saveRun(ns, { { item = SET_PIECE, slot = 8, pct = 1.5, err = 0.2, dps = 7.5, flags = "b2" } })
    local n, a = roll(ns, SET_PIECE)
    expect(n, a, { kind = "firm", verdict = "up", state = "need" })
end
-- A duplicate of a worn ring is rated against the weaker of the pair (unique items are not modelled).
scenarios.loot_rollnote_table_duplicate_ring = function()
    local ns = warrior()
    saveRun(ns)
    local n, a = roll(ns, RING_B)
    expect(n, a, { kind = "firm", verdict = "up", state = "need" })
end
-- Stats your spec gives no weight: counted as nothing, known.
scenarios.loot_rollnote_table_unweighted_stats = function()
    local ns = warrior()
    saveRun(ns)
    local n, a = roll(ns, INT_BOOTS)
    check(a.state == "greed" and not a.partial and (a.verdict.key == "down" or a.verdict.key == "same"), "int boots: " .. line(n, a))
    n, a = roll(ns, DEF_BOOTS, 32)
    check(a.state == "greed" and not a.partial and (a.verdict.key == "down" or a.verdict.key == "same"), "defense boots: " .. line(n, a))
end
-- The setup's own words ("which spec?", ranged crit stood in) are not effects: the figure stands.
scenarios.loot_rollnote_table_setup_words = function()
    local ns = warrior()
    saveRun(ns, { { item = BIG_2H, slot = 16, pct = 1.5, err = 0.2, dps = 7.5, flags = "spec;rcrit" } })
    local n, a = roll(ns, BIG_2H)
    -- A guessed spec and an unread ranged crit are guessed inputs: partly unknown, the spec first.
    expect(n, a, { kind = "partly", mark = " \194\177 ?", label = "which spec? (guessed from your talents)" })
end

---------------------------------------------------------------------------
-- Rule 4: an effect the gain does not count.
---------------------------------------------------------------------------
scenarios.loot_rollnote_table_new_proc_2h = function()
    local ns = warrior({ spells = { [PROC_2H] = "Unmodelled" } })
    saveRun(ns, { { item = PROC_2H, slot = 16, pct = -0.8, err = 0.2, dps = -4 } })
    local n, a = roll(ns, PROC_2H)
    expect(n, a, { kind = "partly", mark = " + ?", label = L(ns, "procNC") })
end
scenarios.loot_rollnote_table_use_trinket = function()
    local ns = warrior({ spells = { [USE_TRINKET] = "Unmodelled" } })
    saveRun(ns)
    local n, a = roll(ns, USE_TRINKET)
    expect(n, a, { kind = "partly", mark = false, label = L(ns, "useNC") })
end
scenarios.loot_rollnote_table_set_completes_uncounted = function()
    local ns = warrior()
    saveRun(ns, { { item = SET_PIECE, slot = 8, pct = 0.0, err = 0.2, dps = 0, flags = "c4x" } })
    local n, a = roll(ns, SET_PIECE)
    expect(n, a, { kind = "partly" })
end
scenarios.loot_rollnote_table_set_breaks_uncounted = function()
    local ns = warrior()
    saveRun(ns, { { item = SET_PIECE, slot = 8, pct = 0.6, err = 0.2, dps = 3, flags = "b4x" } })
    local n, a = roll(ns, SET_PIECE)
    expect(n, a, { kind = "partly" })
end
scenarios.loot_rollnote_table_worn_proc = function()
    local ns = warrior({ spells = { [PROC_BOOTS] = "Unmodelled" } })
    MOCK.equipped[8] = MOCK.ItemLink(PROC_BOOTS, "Proc Boots")
    saveRun(ns)
    local n, a = roll(ns, PLAIN_BOOTS)
    expect(n, a, { kind = "partly", mark = " " .. MINUS .. " ?", label = L(ns, "wornNC") })
end
scenarios.loot_rollnote_table_both_procs = function()
    local ns = warrior({ spells = { [PROC_BOOTS] = "Unmodelled", [WORSE_BOOTS] = "Unmodelled" } })
    MOCK.equipped[8] = MOCK.ItemLink(PROC_BOOTS, "Proc Boots")
    saveRun(ns)
    local n, a = roll(ns, WORSE_BOOTS)
    expect(n, a, { kind = "partly", mark = " " .. PLUSMINUS .. " ?", label = L(ns, "bothNC") })
end
-- On the wishlist, the counted part worse: Need all the same (you asked for it), the mark kept.
scenarios.loot_rollnote_table_wishlist_partly_worse = function()
    local ns = warrior({ spells = { [PROC_2H] = "Unmodelled" } })
    saveRun(ns, { { item = PROC_2H, slot = 16, pct = -2.5, err = 0.2, dps = -12.5 } })
    ns.Loot.SetWish(PROC_2H, true)
    local n, a = roll(ns, PROC_2H)
    expect(n, a, { kind = "partly", state = "need", mark = " + ?" })
    check(n.badge:IsShown(), "the wishlist badge")
end
-- A spell answer the game marks secret (without the secret API: an odd value) is an effect.
scenarios.loot_rollnote_table_spell_odd_value = function()
    local ns = warrior({ spells = { [BOOTS] = function() return MOCK.Secret("Proc"), 99999 end } })
    saveRun(ns)
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "partly" })
end
-- A secret spell answer is unknown, never "no effect": on the new item and on the worn one.
scenarios.loot_rollnote_table_secret_spell_new = function()
    local ns = warrior({ secrets = true, spells = { [BOOTS] = function() return MOCK.Secret("Proc"), MOCK.Secret(99999) end } })
    saveRun(ns)
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "partly", mark = " + ?", label = L(ns, "unreadNC") })
    check(ns.Loot.GainCell(BOOTS).tag:find("+?", 1, true), "the list cell marks it: " .. ns.Loot.GainCell(BOOTS).tag)
end
scenarios.loot_rollnote_table_secret_spell_worn = function()
    local ns = warrior({ secrets = true, spells = { [OLD_BOOTS] = function() return MOCK.Secret("Proc"), MOCK.Secret(99999) end } })
    saveRun(ns)
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "partly", mark = " " .. MINUS .. " ?", label = L(ns, "wornUnreadNC") })
end
-- A spell read that errors is unknown too.
scenarios.loot_rollnote_table_spell_read_error = function()
    local ns = warrior({ spells = { [BOOTS] = function() error("read failed") end } })
    saveRun(ns)
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "partly", label = L(ns, "unreadNC") })
end
-- A proc the simulator runs (Hand of Justice) with no estimate for its kind: the stat weights
-- cannot value it, so the gain needs its own simulation (never a marked "≈"; sim-items' rule).
scenarios.loot_rollnote_table_counted_proc_estimate = function()
    local ns = warrior({ spells = { [HOJ] = "Stun" } })
    saveRun(ns)
    local g, why = ns.Loot.Gain(HOJ)
    check(g == ns.UNKNOWN and why == "needsSim", "needs its own simulation: " .. tostring(why))
    local n, a = roll(ns, HOJ)
    expect(n, a, { kind = "unknown", label = ns.Loot.GAIN_WHY.needsSim })
end
-- Rate by your weights with a simulation saved: the estimate is used, so the proc is not counted.
scenarios.loot_rollnote_table_counted_proc_rate_by_weights = function()
    local ns = warrior({ spells = { [HOJ] = "Stun" } })
    saveRun(ns, { { item = HOJ, slot = 13, pct = 2.5, err = 0.2, dps = 12.5 } })
    local n, a = roll(ns, HOJ)
    -- Simulated: its proc counted; its equip effect is not (Sim.RowUncounted, the generated row's
    -- rule; to be checked again when the simulator counts more item effects).
    expect(n, a, { kind = "partly", mark = " + ?", label = L(ns, "equipNC") })
    TALODDB.lootRateBy = "weights"
    ns.Data.Changed("lootSim")
    n, a = roll(ns, HOJ, 32)
    expect(n, a, { kind = "partly", mark = " + ?" })
    TALODDB.lootRateBy = nil
end
-- A two-hander replaces both hands: the off-hand's uncounted proc is lost too.
scenarios.loot_rollnote_table_two_hander_over_off_hand = function()
    local ns = warrior({ spells = { [PROC_OH] = "Unmodelled" } })
    MOCK.equipped[16] = MOCK.ItemLink(ONE_HAND, "One Hand")
    MOCK.equipped[17] = MOCK.ItemLink(PROC_OH, "Proc Off-hand")
    ns.Sim.Invalidate()
    saveRun(ns, { { item = BIG_2H, slot = 16, pct = 1.5, err = 0.2, dps = 7.5 } })
    local n, a = roll(ns, BIG_2H)
    expect(n, a, { kind = "partly", mark = " " .. MINUS .. " ?", label = L(ns, "wornNC") })
end
-- The old weapon's proc enchant stays with it (flag "enc"): the simulation drops it from the
-- new setup, so the figure counts the loss: a firm answer.
scenarios.loot_rollnote_table_enchant_left = function()
    local ns = warrior()
    saveRun(ns, { { item = BIG_2H, slot = 16, pct = 1.5, err = 0.2, dps = 7.5, flags = "enc" } })
    local n, a = roll(ns, BIG_2H)
    expect(n, a, { kind = "firm", verdict = "up", state = "need" })
end
-- A tank or healer spec: "damage only" is a label on a counted figure, not an unknown.
scenarios.loot_rollnote_table_damage_only = function()
    local ns = warrior()
    ns.Sim.DamageOnly = function() return true end
    saveRun(ns)
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "firm", verdict = "up", state = "need" })
end
-- A worn Hand of Justice beside a plain trinket: the estimate cannot value the proc you would lose,
-- so the new trinket is rated against the plain one (a firm estimate there).
scenarios.loot_rollnote_table_worn_counted_proc_estimate = function()
    local ns = warrior({ spells = { [HOJ] = "Stun" } })
    MOCK.items[990719] = item("INVTYPE_TRINKET", { ITEM_MOD_STRENGTH_SHORT = 30 }, 4, 0)
    MOCK.equipped[13] = MOCK.ItemLink(HOJ, "Hand of Justice")
    MOCK.equipped[14] = MOCK.ItemLink(USE_TRINKET, "Plain Trinket")
    MOCK.items[USE_TRINKET].stats = { ITEM_MOD_STRENGTH_SHORT = 25 }
    ns.Sim.Invalidate()
    saveRun(ns)
    local g = ns.Loot.Gain(990719)
    check(g ~= ns.UNKNOWN and g.est and g.slot == 14, "rated by the estimate against the plain trinket: " .. tostring(g ~= ns.UNKNOWN and g.slot))
    check(not tostring(ns.Loot.GainCell(990719).tag):find(MINUS .. "?", 1, true), "no proc lost: " .. tostring(ns.Loot.GainCell(990719).tag))
end
-- A generated loot row (Blooddrenched Footpads, an equip effect) rated before the client has the
-- item, as For you does, then rolled once it has: its effect is never kept as "none".
scenarios.loot_rollnote_table_generated_row_before_cached = function()
    local GEN = 19906
    local ns = warrior({ spells = { [GEN] = "Equip effect" } })
    local cached = false
    C_Item.IsItemDataCachedByID = function(id) if id == GEN then return cached end return true end
    MOCK.items[GEN] = nil
    saveRun(ns)
    local it = ns.Loot.Item(GEN)
    check(type(it) == "table" and it.statsSource == "generated" and it.effects and it.effects[1], "the generated row has the effect")
    local g = ns.Loot.Gain(GEN)
    check(g ~= ns.UNKNOWN, "rated from the generated row")
    MOCK.items[GEN] = { classID = 4, subclassID = 2, equipLoc = "INVTYPE_FEET",
        stats = { ITEM_MOD_AGILITY_SHORT = 21, ITEM_MOD_STAMINA_SHORT = 10 } }
    cached = true
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", GEN, true)
    local n, a = roll(ns, GEN)
    expect(n, a, { kind = "partly", mark = " + ?" })
    check(ns.Loot.GainCell(GEN).tag:find("+?", 1, true), "the list cell too: " .. ns.Loot.GainCell(GEN).tag)
end
-- An item rated before the client had it (the For you warm-up rates such items) and rolled
-- once it has: its proc is read then, never kept as "no effect".
scenarios.loot_rollnote_table_rated_before_cached = function()
    local ns = warrior({ spells = { [UNCACHED_PROC] = "Unmodelled" } })
    local cached = { [UNCACHED_PROC] = false }
    C_Item.IsItemDataCachedByID = function(id) if cached[id] == nil then return true end return cached[id] end
    local item0 = ns.Loot.Item
    ns.Loot.Item = function(id, ...)
        if id == UNCACHED_PROC then
            return { slot = "INVTYPE_FEET", class = 4, subclass = 4, stats = { str = 14 }, statsSource = "generated" }
        end
        return item0(id, ...)
    end
    saveRun(ns)
    local g = ns.Loot.Gain(UNCACHED_PROC)
    check(g ~= ns.UNKNOWN and not g.effect, "rated from its generated stats before it loads")
    cached[UNCACHED_PROC] = true
    local n, a = roll(ns, UNCACHED_PROC)
    expect(n, a, { kind = "partly", mark = " + ?", label = L(ns, "procNC") })
    check(ns.Loot.GainCell(UNCACHED_PROC).tag:find("+?", 1, true), "the list cell too: " .. ns.Loot.GainCell(UNCACHED_PROC).tag)
end
-- Rolled while the client still lacks the item: its effect cannot be read yet, so the note reads.
scenarios.loot_rollnote_table_rolled_before_cached = function()
    local ns = warrior({ spells = { [UNCACHED_PROC] = "Unmodelled" } })
    local cached = { [UNCACHED_PROC] = false }
    C_Item.IsItemDataCachedByID = function(id) if cached[id] == nil then return true end return cached[id] end
    local item0 = ns.Loot.Item
    ns.Loot.Item = function(id, ...)
        if id == UNCACHED_PROC then
            return { slot = "INVTYPE_FEET", class = 4, subclass = 4, stats = { str = 14 }, statsSource = "generated" }
        end
        return item0(id, ...)
    end
    saveRun(ns)
    local n, a = roll(ns, UNCACHED_PROC)
    check(a.state == "reading", "reading while its effect is not readable: " .. line(n, a))
    cached[UNCACHED_PROC] = true
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", UNCACHED_PROC, true)
    expect(n, n.advice, { kind = "partly", mark = " + ?" })
end

---------------------------------------------------------------------------
-- Unknown: Gain unknown, Your call.
---------------------------------------------------------------------------
local function failingSlots(slots)
    local link0 = GetInventoryItemLink
    GetInventoryItemLink = function(u, slot) if slots[slot] then error("read failed") end return link0(u, slot) end
    return function() GetInventoryItemLink = link0 end
end
scenarios.loot_rollnote_table_worn_read_error = function()
    local ns = warrior()
    saveRun(ns)
    failingSlots({ [8] = true })
    ns.Sim.Invalidate() ns.Data.Changed("lootSim")
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "unknown", label = L(ns, "wornFailed") })
end
scenarios.loot_rollnote_table_worn_read_error_ring = function()
    local ns = warrior()
    saveRun(ns)
    failingSlots({ [12] = true })
    ns.Sim.Invalidate() ns.Data.Changed("lootSim")
    local n, a = roll(ns, RING_NEW)
    expect(n, a, { kind = "unknown", label = L(ns, "wornFailed") })
end
-- A saved simulation does not make the comparison known when the worn item cannot be read:
-- the note and the list cell both say "?".
scenarios.loot_rollnote_table_worn_read_error_saved_sim = function()
    local ns = warrior()
    saveRun(ns, { { item = BOOTS, slot = 8, pct = 2.0, err = 0.2, dps = 10 } })
    failingSlots({ [8] = true })
    ns.Sim.Invalidate() ns.Data.Changed("lootSim")
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "unknown", label = L(ns, "wornFailed") })
    check(ns.Loot.GainCell(BOOTS) == ns.UNKNOWN, "the list cell: ?")
end
scenarios.loot_rollnote_table_worn_link_secret = function()
    local ns = warrior({ secrets = true })
    saveRun(ns)
    local link0 = GetInventoryItemLink
    GetInventoryItemLink = function(u, slot)
        if slot == 8 or slot == 12 then return MOCK.Secret(link0(u, slot)) end
        return link0(u, slot)
    end
    ns.Sim.Invalidate() ns.Data.Changed("lootSim")
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "unknown", label = L(ns, "wornFailed") })
    n, a = roll(ns, RING_NEW, 32)
    expect(n, a, { kind = "unknown", label = L(ns, "wornFailed") })
end
scenarios.loot_rollnote_table_stats_secret = function()
    local ns = warrior({ secrets = true })
    saveRun(ns)
    local gs = C_Item.GetItemStats
    C_Item.GetItemStats = function(link)
        if tostring(link):find("item:" .. BOOTS, 1, true) then return { ITEM_MOD_STRENGTH_SHORT = MOCK.Secret(12) } end
        return gs(link)
    end
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "unknown" })
end
-- Results of an older model (the model changed since they were saved) are not used.
scenarios.loot_rollnote_table_old_model = function()
    local ns = warrior()
    local _, mv = ns.Sim.Fingerprint()
    saveRun(ns, { { item = BIG_2H, slot = 16, pct = 1.5, err = 0.2, dps = 7.5 } }, (tonumber(mv) or 1) + 1000)
    local n, a = roll(ns, BIG_2H)
    expect(n, a, { kind = "unknown", label = L(ns, "oldModel") })
    n, a = roll(ns, BOOTS, 32)
    expect(n, a, { kind = "unknown", label = L(ns, "oldModel") })
    -- The hover names how it is measured again: the run strip's "Run now", or by itself.
    local lines = {}
    local add = GameTooltip.AddLine
    GameTooltip.AddLine = function(self, text, ...) lines[#lines + 1] = plain(text) return add(self, text, ...) end
    local function hover()
        for k in pairs(lines) do lines[k] = nil end
        n._scripts.OnEnter(n)
        local has = {}
        for _, t in ipairs(lines) do has[t] = true end
        return has
    end
    TALODDB.lootSimAuto = false
    check(hover()[ns.Loot.ROLL_REMEASURE], "hover: " .. table.concat(lines, " / "))
    TALODDB.lootSimAuto = nil
    check(hover()[ns.Loot.ROLL_REMEASURE_AUTO], "hover with the automatic re-run: " .. table.concat(lines, " / "))
    GameTooltip.AddLine = add
end

-- An off-hand while you hold a two-hander: taking it gives the two-hander up, which no
-- one-slot figure rates: "? Gain unknown", Your call, instead of the two-hander (never an empty slot).
scenarios.loot_rollnote_table_off_hand_under_two_hander = function()
    local ns = warrior()
    MOCK.items[990723] = item("INVTYPE_SHIELD", { ITEM_MOD_STRENGTH_SHORT = 10 }, 4, 6)
    saveRun(ns, { { item = PROC_OH, slot = 17, pct = 2.0, err = 0.2, dps = 10 } })
    local n, a = roll(ns, PROC_OH)
    expect(n, a, { kind = "unknown", label = L(ns, "twoHand") })
    check(a.instead and a.instead.link and a.instead.link:find("item:" .. SWORD, 1, true), "instead of the two-hander")
    check(ns.Loot.GainCell(PROC_OH) == ns.UNKNOWN, "the list cell: ?")
    n, a = roll(ns, 990723, 32)
    expect(n, a, { kind = "unknown", label = L(ns, "twoHand") })
    -- Holding a one-hander: the off-hand is rated against what is there.
    MOCK.equipped[16] = MOCK.ItemLink(ONE_HAND, "One Hand")
    ns.Sim.Invalidate()
    saveRun(ns, { { item = PROC_OH, slot = 17, pct = 2.0, err = 0.2, dps = 10 } })
    n, a = roll(ns, PROC_OH, 33)
    expect(n, a, { kind = "firm", verdict = "up", state = "need" })
end

-- Rolled before the client has the item, its generated row saying no effect: reading, never a
-- firm answer from the row alone; the item info fills it in (here the game names a proc).
scenarios.loot_rollnote_table_rolled_before_cached_row_no_effect = function()
    local ns = warrior({ spells = { [UNCACHED_PROC] = "Unmodelled" } })
    local cached = { [UNCACHED_PROC] = false }
    C_Item.IsItemDataCachedByID = function(id) if cached[id] == nil then return true end return cached[id] end
    local item0 = ns.Loot.Item
    ns.Loot.Item = function(id, ...)
        if id == UNCACHED_PROC then
            return { slot = "INVTYPE_FEET", class = 4, subclass = 4, stats = { str = 14 }, effects = {}, statsSource = "generated" }
        end
        return item0(id, ...)
    end
    saveRun(ns)
    local n, a = roll(ns, UNCACHED_PROC)
    check(a.state == "reading", "reading while the client lacks the item: " .. line(n, a))
    check(ns.Loot.GainCell(UNCACHED_PROC) ~= ns.UNKNOWN, "the list keeps the row's figure meanwhile")
    cached[UNCACHED_PROC] = true
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", UNCACHED_PROC, true)
    expect(n, n.advice, { kind = "partly", mark = " + ?", label = L(ns, "procNC") })
end

---------------------------------------------------------------------------
-- Reading: the bound on a clock that honours each timer's delay.
---------------------------------------------------------------------------
local function clockedTimers()
    local due = {}
    C_Timer.After = function(d, fn) due[#due + 1] = { at = MOCK.time + (d or 0), fn = fn } end
    MOCK.RunTimers = function()
        local now, keep, run = MOCK.time, {}, {}
        for _, t in ipairs(due) do if t.at <= now + 1e-9 then run[#run + 1] = t else keep[#keep + 1] = t end end
        due = keep
        for _, t in ipairs(run) do t.fn() end
    end
end
local function readingRoll(ns, rid, id)
    MOCK.items[id] = { uncached = true, classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER",
        stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    local f = rollFrame(1, rid)
    GetLootRollItemLink = function(r) return r == rid and MOCK.ItemLink(id, "Ring") or nil end
    GetLootRollItemInfo = function() return 0, "Ring", 1, 3, false, true, true, false end
    MOCK.FireEvent("START_LOOT_ROLL", rid, 60000)
    MOCK.Tick(0.05)
    return f
end
scenarios.loot_rollnote_table_reading_then_info = function()
    local ns = warrior()
    clockedTimers()
    saveRun(ns)
    local f = readingRoll(ns, 41, 990720)
    local n = ns.Loot.RollNoteFor(f)
    check(n and n.state == "reading", "reading first")
    MOCK.items[990720].uncached = nil
    ns.Sim.Invalidate()
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 990720, true)
    expect(n, n.advice, { kind = "firm", verdict = "up", state = "need" })
end
scenarios.loot_rollnote_table_reading_bound = function()
    local ns = warrior()
    clockedTimers()
    saveRun(ns)
    local f = readingRoll(ns, 42, 990721)
    local n = ns.Loot.RollNoteFor(f)
    check(n and n.state == "reading", "reading first")
    for _ = 1, 27 do MOCK.Tick(0.1) end
    check(n.state == "reading", "still reading before the bound (" .. string.format("%.2f", MOCK.time) .. ")")
    for _ = 1, 4 do MOCK.Tick(0.1) end
    check(n.state == "call" and plain(n.verdict:GetText()) == "GAIN UNKNOWN", "after the bound: ? and your call: " .. tostring(n.state))
    -- The item's info comes late: the note fills in all the same.
    MOCK.items[990721].uncached = nil
    ns.Sim.Invalidate()
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 990721, true)
    expect(n, n.advice, { kind = "firm", verdict = "up", state = "need" })
end
-- A roll that ends before the bound leaves nothing behind: the same roll id reads again.
scenarios.loot_rollnote_table_reading_roll_ended = function()
    local ns = warrior()
    clockedTimers()
    saveRun(ns)
    local f = readingRoll(ns, 43, 990722)
    MOCK.FireEvent("CANCEL_LOOT_ROLL", 43)
    for _ = 1, 40 do MOCK.Tick(0.1) end
    f = readingRoll(ns, 43, 990722)
    local n = ns.Loot.RollNoteFor(f)
    check(n and n.state == "reading", "the reused roll id reads again: " .. tostring(n and n.state))
end

---------------------------------------------------------------------------
-- The note's hover, line by line: the item's name, what it is measured against (muted), the
-- TALOD header with one Gain pair and its reason, the stats that change, the bind line, the
-- how-to for an older version's results, "Advice only" last. Not the item tooltip's own TALOD
-- lines: no second gain, no Sell junk lines.
---------------------------------------------------------------------------
local function recordHover(n)
    local lines = {}
    local set, add, pair = GameTooltip.SetText, GameTooltip.AddLine, GameTooltip.AddDoubleLine
    GameTooltip.SetText = function(self, t, r, g, b) lines[#lines + 1] = { text = plain(t), r = r } return set(self, t, r, g, b) end
    GameTooltip.AddLine = function(self, t, r, g, b, ...) lines[#lines + 1] = { text = plain(t), r = r } return add(self, t, r, g, b, ...) end
    GameTooltip.AddDoubleLine = function(self, l, v, lr, lg, lb, r, g, b)
        lines[#lines + 1] = { text = plain(l) .. " | " .. plain(v), r = r, g = g, b = b } return pair(self, l, v, lr, lg, lb, r, g, b)
    end
    n._scripts.OnEnter(n)
    GameTooltip.SetText, GameTooltip.AddLine, GameTooltip.AddDoubleLine = set, add, pair
    return lines
end
local function find(lines, pattern)
    for i, l in ipairs(lines) do if l.text:find(pattern) then return i, l end end
end

scenarios.loot_rollnote_hover_order = function()
    local ns = warrior()
    local _, mv = ns.Sim.Fingerprint()
    saveRun(ns, {}, (tonumber(mv) or 1) + 1000)
    TALODDB.lootSimAuto = false
    local n = roll(ns, BOOTS)
    local lines = recordHover(n)
    local all = {}
    for i, l in ipairs(lines) do all[i] = l.text end
    local dump = table.concat(all, " / ")
    local iName = 1
    local iAgainst, against = find(lines, "^against .* %(worn%)$")
    local iHead = find(lines, "^TALOD$")
    local iGain = find(lines, "^Gain | ")
    local iReason = find(lines, "measured by an older version")
    local iStat = find(lines, "^Strength | ")
    local iBind = find(lines, "^Binds when equipped$")
    local iHow
    for i, l in ipairs(lines) do if l.text == ns.Loot.ROLL_REMEASURE then iHow = i end end
    check(lines[1] and lines[1].text == ns.Loot.ItemName(BOOTS), "the item's name first: " .. dump)
    check(iAgainst == 2 and against.r and math.abs(against.r - 0.62) < 0.01, "against <worn> (worn), muted, under the name: " .. dump)
    check(iHead and iGain and iReason and iStat and iBind and iHow, "every part there: " .. dump)
    check(iName < iAgainst and iAgainst < iHead and iHead < iGain and iGain < iReason and iReason < iStat and iStat < iBind
        and iBind < iHow and iHow == #lines - 1, "in order: " .. dump)
    check(lines[#lines].text == "Advice only. You roll with the game's buttons.", "advice only last: " .. dump)
    -- Tones: what it is measured against, the how-to and "Advice only" muted; the bind line plain;
    -- the reason that explains the "?" in the unknown tone.
    local function near(x, y) return type(x) == "number" and math.abs(x - y) < 0.01 end
    check(near(lines[iHow].r, 0.62) and near(lines[#lines].r, 0.62), "how-to and advice muted: " .. dump)
    check(near(lines[iBind].r, 1), "the bind line plain")
    local unk = ns.GetColor("unknown")
    check(near(lines[iReason].r, unk[1]) and near(lines[iReason].g, unk[2]) and near(lines[iReason].b, unk[3]), "the reason in the unknown tone")
    local gains = 0
    for _, l in ipairs(lines) do if l.text:find("^Gain") then gains = gains + 1 end end
    check(gains == 1, "one gain pair: " .. dump)
    check(not find(lines, "Gain for you") and not find(lines, "^Junk") and not find(lines, "^Keep") and not find(lines, "profession plan"),
        "no item-tooltip gain or Sell junk lines: " .. dump)
    TALODDB.lootSimAuto = nil
end

-- An older version's weights are measured again by the check after login, without a gear
-- change ("Measured again by itself"); switched off, the run strip's "Run now"; only an item's own
-- older simulation (your weights current): that item's "Simulate".
scenarios.loot_rollnote_hover_remeasure_line = function()
    local ns = warrior()
    local L0 = ns.Loot
    local _, mv = ns.Sim.Fingerprint()
    saveRun(ns, { { item = BIG_2H, slot = 16, pct = 1.5, err = 0.2, dps = 7.5 } }, (tonumber(mv) or 1) + 1000)
    local kinds, gearChanged = {}, false
    local run0 = L0.RunGains
    L0.RunGains = function(kind) kinds[#kinds + 1] = kind return true end
    local fire = MOCK.FireEvent
    MOCK.FireEvent = function(e, ...) if e == "PLAYER_EQUIPMENT_CHANGED" then gearChanged = true end return fire(e, ...) end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", false, true)
    for _ = 1, 20 do MOCK.Tick(1) end
    MOCK.FireEvent = fire
    L0.RunGains = run0
    check(kinds[1] == "auto" and not gearChanged, "re-run by itself after login, no gear change: " .. table.concat(kinds, ","))
    check(L0.RemeasureLine() == L0.ROLL_REMEASURE_AUTO, "the line says so: " .. L0.RemeasureLine())
    TALODDB.lootSimAuto = false
    check(L0.RemeasureLine() == L0.ROLL_REMEASURE, "switched off: Run now")
    TALODDB.lootSimAuto = nil
    -- Your weights measured again by this version; the two-hander's own simulation still older.
    local fp = ns.Sim.Fingerprint()
    ns.Sim.Save({ fp = fp, model = mv, dps = DPS, err = 1, fights = 300, shares = { white = 1 }, outcomes = {},
        gains = {}, weights = WEIGHTS })
    ns.Data.Changed("lootSim")
    local n, a = roll(ns, BIG_2H)
    expect(n, a, { kind = "unknown", label = L(ns, "oldModel") })
    check(L0.RemeasureLine() == L0.ROLL_REMEASURE_ITEM, "only the item's own: Simulate: " .. L0.RemeasureLine())
    check(find(recordHover(n), "Simulate"), "the hover names it")
end

-- Rolled before the client has the item and its info never comes: after the bound "? Gain
-- unknown" and Your call, never the generated row's firm answer.
scenarios.loot_rollnote_table_row_only_past_bound = function()
    local ns = warrior()
    clockedTimers()
    local cached = { [UNCACHED_PROC] = false }
    C_Item.IsItemDataCachedByID = function(id) if cached[id] == nil then return true end return cached[id] end
    local item0 = ns.Loot.Item
    ns.Loot.Item = function(id, ...)
        if id == UNCACHED_PROC then
            return { slot = "INVTYPE_FEET", class = 4, subclass = 4, stats = { str = 14 }, effects = {}, statsSource = "generated" }
        end
        return item0(id, ...)
    end
    saveRun(ns)
    local f = rollFrame(1, 51)
    GetLootRollItemLink = function(r) return r == 51 and MOCK.ItemLink(UNCACHED_PROC, "Rolled") or nil end
    GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, false, true, true, false end
    MOCK.FireEvent("START_LOOT_ROLL", 51, 60000)
    MOCK.Tick(0.05)
    local n = ns.Loot.RollNoteFor(f)
    check(n and n.state == "reading", "reading first: " .. tostring(n and n.state))
    for _ = 1, 32 do MOCK.Tick(0.1) end
    expect(n, n.advice, { kind = "unknown" })
end

-- A worn item whose read fails after the fingerprint was taken, with a saved simulation of the
-- rolled item: the gain is "?" (never the saved figure) and the note says the worn item could not
-- be read.
scenarios.loot_rollnote_table_worn_read_fails_after_fingerprint = function()
    local ns = warrior()
    saveRun(ns, { { item = BOOTS, slot = 8, pct = 2.0, err = 0.2, dps = 10 } })
    check(ns.Loot.Gain(BOOTS) ~= ns.UNKNOWN, "a figure while the worn boots read")
    local link0 = GetInventoryItemLink
    GetInventoryItemLink = function(u, slot) if slot == 8 then error("read failed") end return link0(u, slot) end
    ns.Data.Changed("lootSim")   -- the gains are worked out again; the fingerprint is kept
    local g, why = ns.Loot.Gain(BOOTS)
    check(g == ns.UNKNOWN and why == "worn", "the saved figure is not used: " .. tostring(why))
    check(ns.Loot.GainCell(BOOTS) == ns.UNKNOWN, "the list cell: ?")
    local n, a = roll(ns, BOOTS)
    expect(n, a, { kind = "unknown", label = L(ns, "wornFailed") })
    GetInventoryItemLink = link0
end

-- Whether you can use it is not known (and the game does not say you can Need it): no firm
-- answer; on the wishlist, Need.
scenarios.loot_rollnote_table_usable_unknown = function()
    local ns = warrior()
    saveRun(ns)
    ns.Loot.Usable = function() return nil end
    local f = rollFrame(1, 52)
    GetLootRollItemLink = function(r) return r == 52 and MOCK.ItemLink(BOOTS, "Rolled") or nil end
    GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, false, nil, nil, false end
    check(ns.Loot.ShowRollNote(52), "a note")
    local n, a = ns.Loot.RollNoteFor(f), ns.Loot.RollAdvice(52)
    expect(n, a, { kind = "unknown", label = L(ns, "usableUnknown") })
    ns.Loot.SetWish(BOOTS, true)
    a = ns.Loot.RollAdvice(52)
    check(a.state == "need", "on the wishlist: Need (" .. tostring(a.state) .. ")")
    -- The game lets you Need it: you can use it, the figure stands.
    ns.Loot.SetWish(BOOTS, false)
    GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, false, true, true, false end
    a = ns.Loot.RollAdvice(52)
    check(a.state == "need" and a.verdict.key == "up", "Need allowed by the game: firm (" .. tostring(a.verdict.key) .. ")")
end

-- A second copy of a ring you wear: rated against the other ring only; one you can wear only
-- once: "?" with the reason; not known which: "?" and Your call.
scenarios.loot_rollnote_table_unique_ring = function()
    local ns = warrior()
    saveRun(ns)
    -- Ring B (+8) is worn in slot 12: a second one is rated against Ring A (+4) in slot 11.
    local g = ns.Loot.Gain(RING_B)
    check(g ~= ns.UNKNOWN and g.slot == 11, "against the other ring: " .. tostring(g ~= ns.UNKNOWN and g.slot))
    -- Unique and worn: the game will not let you wear a second: Not for you, as rule 2 (binds on
    -- equip: Greed, the bind on line 3).
    local function notForYou(n, a, what)
        check(a.verdict.key == "none" and plain(n.verdict:GetText()) == "NOT FOR YOU", what .. ": not for you, not " .. line(n, a))
        check(a.reason == "Ring \194\183 unique, you already wear one", what .. ": the reason: " .. tostring(a.reason))
        check(a.state == "greed" and plain(n.suggest:GetText()) == "GREED", what .. ": greed (binds on equip): " .. line(n, a))
        check(a.bind and a.bind:find(L(ns, "boe"), 1, true), what .. ": the bind on line 3: " .. tostring(a.bind))
    end
    MOCK.tooltipLines[RING_B] = { "Unique" }
    ns.Data.Changed("lootSim")
    local n, a = roll(ns, RING_B)
    notForYou(n, a, "Unique")
    MOCK.tooltipLines[RING_B] = { "Unique-Equipped" }
    ns.Data.Changed("lootSim")
    n, a = roll(ns, RING_B, 32)
    notForYou(n, a, "Unique-Equipped")
    -- Its sale value on line 3, as for any item you cannot use.
    local info0 = ns.Market.ItemInfo
    ns.Market.ItemInfo = function(id) if id == RING_B then return "Ring B", 1, 3, 18000 end return info0(id) end
    a = ns.Loot.RollAdvice(32)
    check(a.bind and a.bind:find("sells about", 1, true), "the sale value on line 3: " .. tostring(a.bind))
    ns.Market.ItemInfo = info0
    -- Binds when picked up: Greed or pass.
    GetLootRollItemInfo = function() return 0, "Rolled", 1, 3, true, true, true, false end
    a = ns.Loot.RollAdvice(32)
    check(a.state == "either", "binds when picked up: greed or pass (" .. tostring(a.state) .. ")")
    -- Not known whether it is unique: "?" and Your call.
    MOCK.tooltipLines[RING_B] = nil
    MOCK.tooltipUnreadable[RING_B] = true
    ns.Data.Changed("lootSim")
    n, a = roll(ns, RING_B, 33)
    expect(n, a, { kind = "unknown", label = L(ns, "uniqueMaybe") })
    -- Not worn: no question of uniqueness.
    n, a = roll(ns, RING_NEW, 34)
    expect(n, a, { kind = "firm", verdict = "up", state = "need" })
end

-- "?" says why: a weapon that needs its own simulation is not "stats not loaded yet".
scenarios.loot_rollnote_table_unknown_reasons = function()
    local ns = warrior()
    saveRun(ns)
    local n, a = roll(ns, BIG_2H)
    expect(n, a, { kind = "unknown", label = ns.Loot.GAIN_WHY.needsSim })
end

-- Not for you: the hover says why, as a pair right under the TALOD header (where Gain sits in
-- the other notes): the verdict on the left in the label tone, the reason on the right muted.
scenarios.loot_rollnote_hover_not_for_you = function()
    local ns = warrior()
    saveRun(ns)
    MOCK.tooltipLines[RING_B] = { "Unique" }
    ns.Data.Changed("lootSim")
    local n = roll(ns, RING_B)
    local lines = {}
    local set, add, pair = GameTooltip.SetText, GameTooltip.AddLine, GameTooltip.AddDoubleLine
    GameTooltip.SetText = function(self, t, ...) lines[#lines + 1] = { text = plain(t) } return set(self, t, ...) end
    GameTooltip.AddLine = function(self, t, ...) lines[#lines + 1] = { text = plain(t) } return add(self, t, ...) end
    GameTooltip.AddDoubleLine = function(self, l, v, lr, lg, lb, r, g, b)
        lines[#lines + 1] = { text = plain(l), value = plain(v), lr = lr, r = r } return pair(self, l, v, lr, lg, lb, r, g, b)
    end
    n._scripts.OnEnter(n)
    GameTooltip.SetText, GameTooltip.AddLine, GameTooltip.AddDoubleLine = set, add, pair
    local iHead
    for i, l in ipairs(lines) do if l.text == "TALOD" then iHead = i end end
    local p = iHead and lines[iHead + 1]
    local dump = {}
    for _, l in ipairs(lines) do dump[#dump + 1] = l.text .. (l.value and (" | " .. l.value) or "") end
    check(p and p.text == "Not for you" and p.value == "unique, you already wear one",
        "the reason pair under the header: " .. table.concat(dump, " / "))
    check(p and math.abs((p.lr or 0) - 0.80) < 0.01 and math.abs((p.r or 0) - 0.62) < 0.01,
        "label 0.80, reason muted 0.62: " .. tostring(p and p.lr) .. " / " .. tostring(p and p.r))
    print(string.format("trace: hover pair \"%s\" (%.2f) | \"%s\" (%.2f)", p and p.text or "?", p and p.lr or -1, p and p.value or "?", p and p.r or -1))
end
