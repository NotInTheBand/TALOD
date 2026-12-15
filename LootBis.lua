-- TALOD - Best in Slot: the Loot page's fifth tab (Sheet | Your gear |
-- Planner, all on one paper doll), the Best in Slot search, Set 1 / Set 2
-- with planned talents, the floating progress bar of a search, the For you
-- strip and the wishlist's "Add my BiS", /talod loot sim | export and the
-- "Best in Slot" key.
--
-- Computation only: nothing here equips, uses, loots or chats. A search is a
-- chain of simulator runs (Sim.Run, a paced background job: its own budget
-- per frame, Data.Step in every loop), started by a click or a command, never
-- in combat; a step due in combat waits for combat to end, and a running
-- step pauses (the engine's own rule). The paper doll is a DressUpModel set
-- to you; it tries the set's items on (cosmetic) and never in combat.
--
-- The search (loot-plan §6.4 / §6.7.8): stat weights from your own sim, a
-- fast pass that rates every candidate by those weights, short sims of the
-- top five per slot, full sims of the leaders, the assembled set's own sim
-- (two-hand against main hand + off hand checked as whole sets), then one
-- local re-optimization round: each slot's runner-up and your worn item are
-- tried against the assembled set, so slot interactions (hit stacking past
-- the cap) are seen. Rings and trinkets are one pair each, never the same
-- item twice. Results live in lootSim.bis per level band (packed strings).
--
-- Unknown is never safe: an item whose stats are not known yet is left out
-- and counted, a gain nobody simulated is "?", an unknown drop chance never
-- passes a minimum chance ("n left out: chance unknown", with a link to show
-- them).
--
-- New file (a game restart loads it): every other file reaches it through
-- `ns.LootBis` guarded; its saved data lives in the existing loot / lootSim
-- stores (loot.sets, loot.bisPick, loot.opts; lootSim.bis).

local ADDON_NAME, ns = ...
local S = ns.Secret
local Style = ns.Style
local COLORS, HEX = Style.COLORS, Style.HEX
local Data = ns.Data

local B = {}
ns.LootBis = B

local floor, max, min, abs, sqrt = math.floor, math.max, math.min, math.abs, math.sqrt

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local function Sim() return ns.Sim end
local function L() return ns.Loot end
local function LUI() return ns.LootUI end
local function Muted(s) return HEX.muted .. tostring(s) .. "|r" end
local function White(s) return HEX.white .. tostring(s) .. "|r" end
local function Unknown(s) return ns.UnknownText(s or "?") end
local function Plural(n, one, many) return n .. " " .. (n == 1 and one or (many or (one .. "s"))) end
local function Num(v) return type(v) == "number" and v == v and v or nil end

local function InCombat()
    if InCombatLockdown and InCombatLockdown() then return true end
    return ns.InCombat and ns.InCombat() or false
end

local function Setting(key)
    local d = ns.DB and ns.DB()
    return d and d[key]
end

-- The page's tool options (loot[char].opts, through Loot.PageOption); this
-- session only without the core.
local session = {}
local function Opt(key, value)
    local lt = L()
    if lt and type(lt.PageOption) == "function" then
        if value == nil then return lt.PageOption(key) end
        return lt.PageOption(key, value)
    end
    if value == nil then return session[key] end
    session[key] = value
    return value
end
B.Opt = Opt

local function Changed(source) if Data then Data.Changed(source) end end

local function PlayerLevel()
    local l = UnitLevel and S.Call(UnitLevel, "player")
    if type(l) == "number" and l > 0 then return l end
    return nil
end

local function PlayerClass()
    local _, c = S.CallMulti(2, UnitClass, "player")
    return type(c) == "string" and c or nil
end

local function Pct(v, err)
    if not Num(v) then return Unknown("?") end
    local s = string.format("%+.1f%%", v)
    if Num(err) and err > 0 and err < 100 then s = s .. Muted(string.format(" ±%.1f", err)) end
    return s
end

-- A set total's tone: good for a gain, muted for none or a loss (the
-- page's rule: a loss is no warning, only no upgrade).
local function Tone(v)
    if not Num(v) then return "unknown" end
    if v > 0.05 then return "good" end
    return "muted"
end

---------------------------------------------------------------------------
-- Slots: the paper doll's 17 places (Gear slot numbers)
---------------------------------------------------------------------------
B.SLOTS = {
    [1] = { label = "Head", tex = "Head", tokens = { INVTYPE_HEAD = true } },
    [2] = { label = "Neck", tex = "Neck", tokens = { INVTYPE_NECK = true } },
    [3] = { label = "Shoulder", tex = "Shoulder", tokens = { INVTYPE_SHOULDER = true } },
    [15] = { label = "Back", tex = "Chest", tokens = { INVTYPE_CLOAK = true } },
    [5] = { label = "Chest", tex = "Chest", tokens = { INVTYPE_CHEST = true, INVTYPE_ROBE = true } },
    [9] = { label = "Wrist", tex = "Wrists", tokens = { INVTYPE_WRIST = true } },
    [10] = { label = "Hands", tex = "Hands", tokens = { INVTYPE_HAND = true } },
    [6] = { label = "Waist", tex = "Waist", tokens = { INVTYPE_WAIST = true } },
    [7] = { label = "Legs", tex = "Legs", tokens = { INVTYPE_LEGS = true } },
    [8] = { label = "Feet", tex = "Feet", tokens = { INVTYPE_FEET = true } },
    [11] = { label = "Finger 1", tex = "Finger", tokens = { INVTYPE_FINGER = true } },
    [12] = { label = "Finger 2", tex = "Finger", tokens = { INVTYPE_FINGER = true } },
    [13] = { label = "Trinket 1", tex = "Trinket", tokens = { INVTYPE_TRINKET = true } },
    [14] = { label = "Trinket 2", tex = "Trinket", tokens = { INVTYPE_TRINKET = true } },
    [16] = { label = "Main hand", tex = "MainHand", tokens = { INVTYPE_WEAPON = true, INVTYPE_2HWEAPON = true, INVTYPE_WEAPONMAINHAND = true } },
    [17] = { label = "Off hand", tex = "SecondaryHand", tokens = { INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true } },
    [18] = { label = "Ranged", tex = "Ranged", tokens = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true, INVTYPE_RELIC = true } },
}
B.LEFT = { 1, 2, 3, 15, 5, 9, 10 }
B.RIGHT = { 6, 7, 8, 11, 12, 13, 14 }
B.BOTTOM = { 16, 17, 18 }
B.ORDER = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
local ORDER_AT = {}
for i, slot in ipairs(B.ORDER) do ORDER_AT[slot] = i end
-- The first slot of a move ({ { item, slot }, ... }) in slot order.
function B.FirstSlot(move)
    local first
    for _, mv in ipairs(move) do
        if not first or (ORDER_AT[mv[2]] or 99) < (ORDER_AT[first] or 99) then first = mv[2] end
    end
    return first
end
local PAIR = { [11] = 12, [12] = 11, [13] = 14, [14] = 13 }
B.PAIR = PAIR
-- Off-hand weapons need dual wield (DW_TOKENS go in slot 17 only then).
local DW_TOKENS = { INVTYPE_WEAPON = true, INVTYPE_WEAPONOFFHAND = true }

-- Who can dual wield: the game's own spell when it answers (Dual Wield,
-- 674), else the classes that learn it (warriors and hunters at 20, rogues).
local DW_SPELL = 674
local DW_CLASS = { WARRIOR = 20, ROGUE = 1, HUNTER = 20 }
function B.CanDualWield(setup)
    if setup and setup.canDW ~= nil then return setup.canDW and true or false end
    if setup and setup.dw then return true end
    local fn = IsPlayerSpell or IsSpellKnown
    if type(fn) == "function" and not (setup and setup.planned) then
        local known = S.Call(fn, DW_SPELL)
        if known == true then return true end
    end
    local lvl = DW_CLASS[setup and setup.class or ""]
    return lvl ~= nil and (setup.level or 0) >= lvl
end

-- Does an item of this equip location go in `slot`?
function B.Fits(token, slot, canDW)
    local s = B.SLOTS[slot]
    if not s or type(token) ~= "string" then return false end
    if s.tokens[token] then return true end
    if slot == 17 and DW_TOKENS[token] then return canDW and true or false end
    return false
end

-- Armor kinds by item subclass (class 4); cloaks, rings, necks and trinkets
-- carry no kind (everyone wears them).
B.ARMOR = { { key = "cloth", label = "Cloth", sub = 1 }, { key = "leather", label = "Leather", sub = 2 },
    { key = "mail", label = "Mail", sub = 3 }, { key = "plate", label = "Plate", sub = 4 } }
local ARMOR_OF = { [1] = "cloth", [2] = "leather", [3] = "mail", [4] = "plate" }
local NO_KIND = { INVTYPE_CLOAK = true, INVTYPE_FINGER = true, INVTYPE_NECK = true, INVTYPE_TRINKET = true, INVTYPE_HOLDABLE = true,
    INVTYPE_SHIELD = true }

-- What each class can wear (the game's rules: mail / plate from level 40).
local WEAR = {
    WARRIOR = { "cloth", "leather", "mail", plate = 40 }, PALADIN = { "cloth", "leather", "mail", plate = 40 },
    HUNTER = { "cloth", "leather", mail = 40 }, SHAMAN = { "cloth", "leather", mail = 40 },
    ROGUE = { "cloth", "leather" }, DRUID = { "cloth", "leather" },
    MAGE = { "cloth" }, PRIEST = { "cloth" }, WARLOCK = { "cloth" },
}
function B.Wearable(class, level)
    local w = WEAR[class or ""]
    local out = {}
    if not w then
        for _, a in ipairs(B.ARMOR) do out[a.key] = true end
        return out
    end
    for _, k in ipairs(w) do out[k] = true end
    for k, lvl in pairs(w) do if type(k) == "string" and (level or 0) >= lvl then out[k] = true end end
    return out
end

---------------------------------------------------------------------------
-- The simulator's options (tool options on Your gear, kept in loot.opts)
---------------------------------------------------------------------------
B.LENGTHS = { 60, 180, 300 }
B.PRESETS = { { key = "none", label = "None" }, { key = "current", label = "Your current buffs" },
    { key = "raid", label = "Raid ready" }, { key = "custom", label = "Custom" } }

-- { targetOffset, length, front, spec, mods }: the same table every run of
-- this page asks for, so its results share one fingerprint.
function B.SimOptions()
    local o = {}
    -- The page's own target (its "Your level" chip included); the Loot page's runs go by context
    -- (Sim.ContextTargetOffset), so in a dungeon or raid this page names its level.
    local t = Num(Opt("simTarget"))
    local sm = Sim()
    if (t and t > 0) or (sm and sm.ContextTargetOffset and sm.ContextTargetOffset() ~= 0) then
        o.targetOffset = max(0, min(3, floor(t or 0)))
    end
    local len = Num(Opt("simLength"))
    if len and len ~= 180 then o.length = len end
    if Opt("simFront") then o.front = true end
    -- The spec and rotation: "Played as" in the Goal menu (LootGoals), else the old spec chips' key.
    local G = ns.LootGoals
    if G and G.PlayedAs then
        o.spec, o.variant = G.PlayedAs()
    else
        local spec = Opt("bisSpec")
        if type(spec) == "string" and spec ~= "" then o.spec = spec end
    end
    local buffs = Opt("simBuffs")
    if type(buffs) == "table" and buffs.preset and buffs.preset ~= "none" then o.mods = buffs end
    return o
end

function B.Setup()
    local Sm = Sim()
    if not Sm then return nil, "model" end
    -- No main-hand weapon for a model that swings one: the engine refuses ("nomh").
    return Sm.CurrentSetup(B.SimOptions())
end

function B.Fingerprint()
    local Sm = Sim()
    if not Sm then return nil end
    return Sm.Fingerprint(B.SimOptions())
end

function B.PresetLabel(preset)
    local Sm = Sim()
    local labels = Sm and Sm.Buffs and Sm.Buffs.PRESET_LABELS
    if labels and preset and labels[preset] then return labels[preset] end
    for _, p in ipairs(B.PRESETS) do if p.key == (preset or "none") then return p.key == "none" and "None (your own gear)" or p.label end end
    return tostring(preset or "none")
end

local WHY = {
    combat = "not in combat", secret = "the game hides part of your character now (?)", model = "no model for your class yet (?)",
    spec = "which spec? pick one in the filter", unreadable = "the game gave no stats (?)", loading = "an item is still loading (?)",
    weapon = "a weapon's damage is unknown (?)", slot = "that item cannot go there with what you hold", skill = "your skill with that weapon is unknown (?)",
    form = "leave your shapeshift form first", busy = "another simulation keeps starting", setup = "no setup",
    nomh = "no main-hand weapon (?)", running = "a Best in Slot search is running",
}
function B.Why(why) return WHY[why or ""] or tostring(why or "?") end

---------------------------------------------------------------------------
-- Items: names, links, gains
---------------------------------------------------------------------------
local function ItemName(id)
    local lt = L()
    local name = lt and lt.ItemName and lt.ItemName(id)
    return name or ("item " .. tostring(id))
end
B.ItemName = ItemName

local function ItemInfo(id)
    local lt = L()
    return lt and lt.Item and lt.Item(id) or nil
end

local QUALITY_HEX = { [0] = "|cff9d9d9d", "|cffffffff", "|cff1eff00", "|cff0070dd", "|cffa335ee", "|cffff8000", "|cffe6cc80" }
local function QualityHex(q)
    local c = type(q) == "number" and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if type(c) == "table" and type(c.hex) == "string" and c.hex:find("^|c") then return c.hex end
    return QUALITY_HEX[q or 1] or HEX.white
end
-- quiet: never asks the client (lists of many items: only rows on screen may ask).
function B.ItemText(id, quiet)
    if not id then return Muted("empty") end
    local it = ItemInfo(id)
    local name = quiet and (it and it.name or ("item " .. id)) or ItemName(id)
    return QualityHex(it and it.quality) .. name .. "|r"
end

local function ItemIcon(id)
    local fn = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
    local icon = fn and S.Call(fn, id)
    if icon then return icon end
    local it = ItemInfo(id)
    return it and it.icon or "Interface\\Icons\\INV_Misc_QuestionMark"
end
B.ItemIcon = ItemIcon

-- What you wear now: { [slot] = itemId } (secret links: nil, the slot shows "?").
function B.Worn()
    local out, hidden = {}, {}
    for _, slot in ipairs(B.ORDER) do
        local link = GetInventoryItemLink and S.Call(GetInventoryItemLink, "player", slot)
        if S.IsSecret and S.IsSecret(link) then hidden[slot] = true
        elseif type(link) == "string" then out[slot] = tonumber(link:match("item:(%d+)")) end
    end
    return out, hidden
end

-- Do you own it (worn, in your bags or bank)?
function B.Owned(id, worn)
    worn = worn or B.Worn()
    for _, v in pairs(worn) do if v == id then return true end end
    local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
    local n = fn and S.Call(fn, id, true)
    return type(n) == "number" and n > 0
end

-- A gain table this page made itself (a saved simulation, an estimate, the search's own
-- number) with the effects it leaves out marked as Loot.Gain marks them (Loot.MarkEffects):
-- its figure then carries the same mark everywhere. The item's stats are read only when the
-- client has them (nothing counted needs them).
function B.Effects(g, id, slot)
    local lt = L()
    if not (lt and lt.MarkEffects) or type(g) ~= "table" then return g end
    local Sm = Sim()
    local cached = C_Item and C_Item.IsItemDataCachedByID and S.Call(C_Item.IsItemDataCachedByID, id)
    local new = Sm and Sm.ItemStats and cached == true and Sm.ItemStats(id) or nil
    lt.MarkEffects(g, id, slot, type(new) == "table" and new or nil)
    return g
end

-- An item's gain in a slot for what you wear now: pct, err, kind ("sim" /
-- "estimate"), g (a gain table in Loot.Gain's shape: est, same), or nil + why
-- (unknown: "?"). Loot.Gain first, with its own rules (an unknown worn item
-- of a pair, a secret, an item loading: "?"); only when it has nothing for
-- this gear yet ("run", or a weapon it cannot estimate), the saved
-- simulations of this page's options, then the estimate. No pcall around it:
-- inside a job its memo may pause (yield), which a pcall cannot carry.
local FALLBACK = { run = true, needsSim = true, nosim = true }
function B.Gain(id, slot)
    local lt = L()
    if lt and lt.Gain then
        local g, why = lt.Gain(id, slot)
        if type(g) == "table" and g ~= ns.UNKNOWN and Num(g.pct) then return g.pct, g.err, g.est and "estimate" or "sim", g end
        if not FALLBACK[why or ""] then return nil, why end
    end
    local Sm = Sim()
    if not Sm then return nil, "nosim" end
    local fp, mv = B.Fingerprint()
    if fp then
        local g = Sm.Gain(id, slot, fp, mv)
        if g and Num(g.pct) and not g.old then
            -- Its rule marks and effects (Loot.MarkEffects): a gain a rule can flip is "±?", never a firm figure.
            return g.pct, g.err, "sim", B.Effects({ pct = g.pct, err = g.err, same = g.same, flags = g.flags, source = "simulator",
                rules = g.rules, ruleFlips = g.ruleFlips }, id, slot)
        end
    end
    local est, eerr, flips = B.EstimateQuiet(id, slot, fp, mv)
    if Num(est) then return est, eerr, "estimate", B.Effects({ pct = est, err = eerr, est = true, source = "weights", ruleFlips = flips }, id, slot) end
    return nil, "run"
end

-- The stat-weight estimate (shown "≈") without asking the client for any
-- item: lists show many items, and only rows on screen may ask. nil when the
-- weights, your DPS or the item's stats are not known; weapons need a sim.
function B.EstimateQuiet(id, slot, fp, mv)
    local Sm = Sim()
    if not (Sm and fp) or slot == 16 or slot == 17 or slot == 18 then return nil end
    local weights = Sm.Weights(fp, mv)
    local run = Sm.LastRun(fp, mv)
    if not weights or weights.old or not run or not run.dps or run.dps <= 0 then return nil end
    local new = Sm.ItemStats(id)
    -- An item proc the simulator runs: the weights cannot value it (a sim can).
    if not new or new.proc then return nil end
    local link = GetInventoryItemLink and S.Call(GetInventoryItemLink, "player", slot)
    local old = {}
    if type(link) == "string" then
        old = Sm.ItemStats(tonumber(link:match("item:(%d+)")), link)
        if not old then return nil end
    end
    local over = type(Opt("weights")) == "table" and Opt("weights") or {}
    -- Your own weights over the simulator's (both sides, no error of their own).
    local ws = weights.stats
    if next(over) then
        ws = {}
        for stat, wt in pairs(weights.stats) do ws[stat] = wt end
        for stat, v in pairs(over) do if Num(v) and weights.stats[stat] then ws[stat] = { w = v, wd = v, err = 0, errd = 0 } end end
    end
    local pct, err = Sm.EstimateDelta(new, old, ws, run.dps)
    -- The flips at ranged rules' ends (Loot's own check, on these weights).
    local lt = L()
    local flips = pct and (weights.ranges or new.scrit or old.scrit or new.spellCritRating) and lt and lt.EstimateFlips
        and lt.EstimateFlips({ wRanges = weights.ranges, wfull = ws, dps = run.dps }, new, old, err) or nil
    return pct, err, flips
end

-- A gain table (Loot.Gain's shape) as every surface shows it: Loot's
-- formatters (GainShort, GainTone, GainMark), so "≈", "≈ same", the tones and an uncounted
-- effect's mark match the page, the tooltip, the roll note and the Auction House column.
local function GainFmt(g)
    local lt = L()
    if lt and lt.GainShort and lt.GainTone then
        local tone = lt.GainTone(g)
        if tone == "unknown" then return Unknown("?"), tone end
        -- A gain a rule or the target can flip: "±?" (Loot.RuleMarks), as on the Loot page; every
        -- other partly unknown part by its side (Loot.GainMark).
        if type(g) == "table" and g.ruleFlips and not (g.ruleFlip or g.targetFlip) and lt.RuleMarks then lt.RuleMarks(g) end
        local mark = lt.GainMark and lt.GainMark(g)
        if not mark and type(g) == "table" and g.flip then mark = " \194\177?" end
        if mark then return Style.ToneHex("t1") .. lt.GainShort(g) .. "|r" .. Unknown(mark), "plain" end
        return Style.TagText(lt.GainShort(g), tone == "good" and "good" or "muted"), tone
    end
    if not (type(g) == "table" and Num(g.pct)) then return Unknown("?"), "unknown" end
    local tone = (g.pct > 0 and not g.same) and "good" or "plain"
    if g.same or math.abs(g.pct) < 0.05 then return Style.TagText(Style.Approx() .. " same", "muted"), "plain" end
    return Style.TagText((g.est and (Style.Approx() .. " ") or "") .. string.format("%+.1f%%", g.pct), tone == "good" and "good" or "muted"), tone
end
B.GainFmt = GainFmt

-- A simulated pct ± err (a search's own number) in Loot.Gain's shape.
-- flip: a rule's ends flip it (the search's gain, a slot's saved "r"): "±?".
local function SimGain(pct, err, flip)
    if not Num(pct) then return nil end
    return { pct = pct, err = err, same = Num(err) and abs(pct) < 2 * err or false, source = "simulator", flip = flip or nil }
end
B.SimGain = SimGain

function B.GainText(id, slot)
    local pct, _, _, g = B.Gain(id, slot)
    if not pct then return Unknown("?"), "unknown" end
    return GainFmt(g)
end

---------------------------------------------------------------------------
-- Sets: Set 1 / Set 2 (loot.sets[n] = { [slot] = itemId }), planned talents
-- (loot.sets["t" .. n] = { [talent key] = rank }), your picks over the
-- search's choice (loot.bisPick[band] = { [slot] = itemId })
---------------------------------------------------------------------------
local function Mine(create)
    local lt = L()
    return lt and lt.Mine and lt.Mine(create) or nil
end

local function SetTable(key, create)
    local c = Mine(create)
    if not c then return nil end
    if type(c.sets) ~= "table" then
        if not create then return nil end
        c.sets = {}
    end
    local t = c.sets[key]
    if type(t) ~= "table" then
        if not create then return nil end
        t = {}
        c.sets[key] = t
    end
    return t
end

-- The set picker's choice: "bis", 1 or 2 (shared by Sheet and Planner).
function B.CurrentSet()
    local v = Opt("bisSet")
    if v == 1 or v == "1" then return 1 elseif v == 2 or v == "2" then return 2 end
    return "bis"
end
function B.PickSet(which)
    if which ~= 1 and which ~= 2 then which = "bis" end
    Opt("bisSet", which)
    B.Changed()
end

function B.SetLabel(which)
    if which == 1 then return "Set 1" elseif which == 2 then return "Set 2" end
    return "Best in Slot"
end

-- A set's items (a copy): nil when the set was never made.
function B.SetItems(n)
    local t = SetTable(n, false)
    if not t then return nil end
    local out = {}
    for slot, id in pairs(t) do if Num(slot) and Num(id) then out[slot] = id end end
    return out
end

-- A new set starts as what you wear.
function B.StartSet(n)
    local t = SetTable(n, true)
    if not t then return false end
    wipe(t)
    for slot, id in pairs(B.Worn()) do t[slot] = id end
    Changed("loot")
    return true
end

-- id nil = "None" (the slot empty). A two-hand weapon empties the off hand.
function B.SetSlot(which, slot, id)
    if which == "bis" then return B.Pick(slot, id) end
    if not SetTable(which, false) then B.StartSet(which) end
    local t = SetTable(which, true)
    if not t then return false end
    t[slot] = id
    local it = id and ItemInfo(id)
    if slot == 16 and it and it.slot == "INVTYPE_2HWEAPON" then t[17] = nil end
    if slot == 17 and id and t[16] then
        local mh = ItemInfo(t[16])
        if mh and mh.slot == "INVTYPE_2HWEAPON" then t[16] = nil end
    end
    Changed("loot")
    return true
end

-- Your pick over the search's choice for a slot at your level band.
function B.Pick(slot, id)
    local c = Mine(true)
    if not c then return false end
    c.bisPick = type(c.bisPick) == "table" and c.bisPick or {}
    local band = B.Band()
    local t = c.bisPick[band]
    if type(t) ~= "table" then t = {} c.bisPick[band] = t end
    t[slot] = id
    Changed("loot")
    return true
end

function B.Picks(band)
    local c = Mine(false)
    local t = c and type(c.bisPick) == "table" and c.bisPick[band or B.Band()]
    return type(t) == "table" and t or {}
end

function B.ClearPicks()
    local c = Mine(false)
    if c and type(c.bisPick) == "table" then c.bisPick[B.Band()] = nil Changed("loot") end
end

---------------------------------------------------------------------------
-- Planned talents per set: the simulator's talent table for your class,
-- named and ordered by the client's own talent trees where it has them.
---------------------------------------------------------------------------
local function TalentData(class)
    local Sm = Sim()
    local c = Sm and Sm.ClientData and Sm.ClientData()
    return c and c.talents and c.talents[class] or nil
end

local function SpellName(id)
    if ns.Conditions and ns.Conditions.SpellName then
        local n = ns.Conditions.SpellName(id)
        if n then return n end
    end
    local fn = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
    local n = fn and S.Call(fn, id)
    return type(n) == "string" and n or nil
end

-- The client's talent trees (Classic API): name -> { tab, tier, column, max }.
local function ClientTrees()
    local out = {}
    if type(GetNumTalentTabs) ~= "function" or type(GetTalentInfo) ~= "function" then return out end
    local tabs = S.Call(GetNumTalentTabs)
    for tab = 1, Num(tabs) or 0 do
        local n = GetNumTalents and S.Call(GetNumTalents, tab)
        for i = 1, Num(n) or 0 do
            local name, _, tier, column, _, maxRank = S.CallMulti(6, GetTalentInfo, tab, i)
            if type(name) == "string" then out[name] = { tab = tab, tier = Num(tier) or 0, column = Num(column) or 0, max = Num(maxRank) } end
        end
    end
    return out
end

-- { { key, name, max, tab, tier } } in tree order (client) else by name.
function B.Talents(class)
    local list = TalentData(class)
    if not list then return {} end
    local trees = ClientTrees()
    local out = {}
    for key, t in pairs(list) do
        local name = SpellName(t.ranks and t.ranks[1]) or key
        local tree = trees[name]
        out[#out + 1] = { key = key, name = name, max = (tree and tree.max) or t.max or (t.ranks and #t.ranks) or 1,
            tab = tree and tree.tab or 9, tier = tree and tree.tier or 0, column = tree and tree.column or 0, client = tree ~= nil }
    end
    table.sort(out, function(a, b)
        if a.tab ~= b.tab then return a.tab < b.tab end
        if a.tier ~= b.tier then return a.tier < b.tier end
        if a.column ~= b.column then return a.column < b.column end
        return a.key < b.key
    end)
    return out
end

-- The build string (our own): "t1.<class>.<one digit per talent, in key order>".
local function KeyOrder(class)
    local list = TalentData(class)
    local keys = {}
    for key in pairs(list or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
end

function B.TalentString(class, ranks)
    if not class or not TalentData(class) then return nil end
    local digits = {}
    for i, key in ipairs(KeyOrder(class)) do digits[i] = tostring(max(0, min(9, floor(Num(ranks and ranks[key]) or 0)))) end
    return "t1." .. class:lower() .. "." .. table.concat(digits)
end

-- ranks or nil, why.
function B.ParseTalents(text, class)
    text = tostring(text or ""):gsub("%s+", "")
    local cls, digits = text:match("^t1%.(%a+)%.(%d+)$")
    if not cls then return nil, "not a build string (t1.<class>.<digits>)" end
    class = class or PlayerClass()
    if not class or cls:upper() ~= class then return nil, "a build for another class (" .. cls .. ")" end
    local keys = KeyOrder(class)
    if #digits ~= #keys then return nil, "made for another version of the talent table" end
    local byKey = {}
    for _, t in ipairs(B.Talents(class)) do byKey[t.key] = t end
    local out = {}
    for i, key in ipairs(keys) do
        local r = tonumber(digits:sub(i, i))
        if byKey[key] and r > (byKey[key].max or 5) then return nil, "a rank above the talent's maximum" end
        if r > 0 then out[key] = r end
    end
    return out
end

function B.SetTalents(n)
    local t = SetTable("t" .. tostring(n), false)
    if not t or next(t) == nil then return nil end
    local out = {}
    for k, r in pairs(t) do if Num(r) and r > 0 then out[k] = r end end
    return out
end

-- ranks nil: the set uses your live talents again.
function B.SetSetTalents(n, ranks)
    local c = Mine(true)
    if not c then return false end
    c.sets = type(c.sets) == "table" and c.sets or {}
    if not ranks then
        c.sets["t" .. tostring(n)] = nil
    else
        local t = {}
        for k, r in pairs(ranks) do if Num(r) and r > 0 then t[k] = floor(r) end end
        c.sets["t" .. tostring(n)] = t
    end
    Changed("loot")
    return true
end

function B.TalentPoints(ranks)
    local n = 0
    for _, r in pairs(ranks or {}) do n = n + (Num(r) or 0) end
    return n
end

-- The setup with planned talents: ranks and values swapped, the spec
-- re-read from them (your override wins). Talents that change your
-- character sheet (crit, stats) stay as the sheet shows them: noted.
function B.WithTalents(setup, ranks, spec)
    local Sm = Sim()
    local list = TalentData(setup.class)
    if not (Sm and list and ranks) then return setup end
    local s = Sm.Copy(setup)
    s.model, s.classStats = setup.model, setup.classStats
    s.talents, s.tv = {}, {}
    for key, t in pairs(list) do
        local r = Num(ranks[key]) or 0
        s.talents[key] = r
        s.tv[key] = Sm.TalentValue(setup.class, key, t, r)
    end
    local ok, sp = pcall(s.model.Spec, s)
    if spec and s.model.specs and s.model.specs[spec] then s.spec = spec elseif ok and sp then s.spec = sp end
    s.fp = nil
    s.planned = true
    if Sm.Note then Sm.Note(s, "planned talents: talents that change your character sheet count as your sheet shows them now") end
    return s
end

---------------------------------------------------------------------------
-- Saved results: lootSim.bis[band] (packed strings, at most MAX_BANDS)
-- "v1|at|model|preset|spec|dps|total|err|filter|slot:item:pct:err:flag;..."
-- flag "w": you wear it. item 0: the slot left empty.
-- Set runs: lootSim.bis["set<n>"] = "s1|at|model|preset|dps|err|wornDps|wornErr|fp|talents"
---------------------------------------------------------------------------
B.MAX_BANDS = 6

function B.Band(level)
    level = level or PlayerLevel()
    return level and ("L" .. level) or "L?"
end

local function SimStore(create)
    local Sm = Sim()
    return Sm and Sm.CharStore and Sm.CharStore(create) or nil
end

local function F(v) return v and string.format("%.4g", v) or "" end

function B.SaveResult(res)
    local c = SimStore(true)
    if not c then return false end
    local parts = {}
    for _, slot in ipairs(B.ORDER) do
        local e = res.slots[slot]
        if e then
            -- 5th field: w = worn; a = needs a level above yours (6th field: that level); u = usability
            -- unknown; c = a close call; x = an effect not counted; f = a rule's ends flip its gain ("±?").
            local flags = (e.worn and "w" or "") .. (e.above and "a" or "") .. (e.useUnknown and "u" or "")
                .. (e.close and "c" or "") .. (e.effect and "x" or "")
                -- whose effect: y = the item it replaces, z = a set bonus (x alone: the pick's)
                .. (e.effectWho == "worn" and "y" or e.effectWho == "set" and "z" or e.effectWho == "wornset" and "v" or "")
                .. (e.round and "r" or "") .. (e.flip and "f" or "")
            -- 7th field: a close call's runner-up (item id); 8th: the slot whose figure a pair / triple
            -- shares (this slot says "with <it>"); 9th: the item the pick replaces.
            local f = { slot, e.item or 0, F(e.pct), F(e.err), flags, e.above or "", e.runnerUp or "", e.with or "", e.alts or "" }
            while #f > 5 and f[#f] == "" do f[#f] = nil end
            parts[#parts + 1] = table.concat(f, ":")
        end
    end
    c.bis[res.band] = table.concat({ "v1", res.at or time(), res.model or 0, res.preset or "none", res.spec or "",
        F(res.dps), F(res.total), F(res.err), res.filter or "", table.concat(parts, ";") }, "|")
        -- 11th field, only on an estimate (Forever spell values the game's text did not give).
        .. ((res.estimate or res.partial) and ("|" .. (res.estimate and "e" or "")) or "")
        -- 12th field: p = the total is partly unknown (a slot's effect is not counted).
        .. (res.partial and "|p" or "")
    -- Bands kept: the newest few (set records stay).
    local bands = {}
    for k, v in pairs(c.bis) do
        if type(k) == "string" and k:match("^L") and type(v) == "string" then
            bands[#bands + 1] = { k = k, at = tonumber((select(2, strsplit("|", v)))) or 0 }
        end
    end
    if #bands > B.MAX_BANDS then
        table.sort(bands, function(a, b) return a.at > b.at end)
        for i = B.MAX_BANDS + 1, #bands do c.bis[bands[i].k] = nil end
    end
    Changed("lootSim")
    return true
end

-- { band, at, model, preset, spec, dps, total, err, filter, old, slots = { [slot] = { item, pct, err, worn } } } or nil.
function B.Result(band)
    band = band or B.Band()
    local c = SimStore(false)
    local rec = c and c.bis and c.bis[band]
    if type(rec) ~= "string" then return nil end
    local v, at, model, preset, spec, dps, total, err, filter, list, est, partial = strsplit("|", rec)
    if v ~= "v1" then return nil end
    local out = { band = band, at = tonumber(at), model = tonumber(model), preset = preset ~= "" and preset or "none",
        spec = spec ~= "" and spec or nil, dps = tonumber(dps), total = tonumber(total), err = tonumber(err), filter = filter, slots = {},
        estimate = est == "e" or nil, partial = partial == "p" or nil }
    for part in (list or ""):gmatch("[^;]+") do
        local slot, item, pct, e, flag, above, runner, with, was = strsplit(":", part)
        slot, item, flag = tonumber(slot), tonumber(item), flag or ""
        if slot then
            out.slots[slot] = { item = item ~= 0 and item or nil, pct = tonumber(pct), err = tonumber(e), worn = flag:find("w", 1, true) ~= nil,
                above = flag:find("a", 1, true) and tonumber(above) or nil, useUnknown = flag:find("u", 1, true) and true or nil,
                close = flag:find("c", 1, true) and true or nil, effect = flag:find("x", 1, true) and true or nil,
                effectWho = flag:find("y", 1, true) and "worn" or flag:find("z", 1, true) and "set"
                    or flag:find("v", 1, true) and "wornset" or nil,
                runnerUp = tonumber(runner or ""), with = tonumber(with or ""), alts = (was and was ~= "") and was or nil,
                round = flag:find("r", 1, true) and true or nil, flip = flag:find("f", 1, true) and true or nil }
        end
    end
    local Sm = Sim()
    local model = Sm and Sm.ModelFor and Sm.ModelFor(PlayerClass())
    if model and out.model and Sm.ModelVersion then out.old = Sm.ModelVersion(model) ~= out.model end
    return out
end

-- The Best in Slot set to show and simulate: the search's items with your
-- picks over them: { [slot] = itemId }, or nil without a search or picks.
function B.BisItems(band)
    local res = B.Result(band)
    local picks = B.Picks(band)
    if not res and next(picks) == nil then return nil end
    local out = {}
    if res then for slot, e in pairs(res.slots) do out[slot] = e.item end end
    if not res then for slot, id in pairs(B.Worn()) do out[slot] = id end end
    for slot, id in pairs(picks) do out[slot] = id end
    return out
end

function B.Items(which)
    if which == "bis" then return B.BisItems() end
    return B.SetItems(which)
end

local function SaveSetRun(which, rec)
    local c = SimStore(true)
    if not c then return end
    c.bis["set" .. tostring(which)] = table.concat({ "s1", time(), rec.model or 0, rec.preset or "none", F(rec.dps), F(rec.err),
        F(rec.wornDps), F(rec.wornErr), rec.fp or "", rec.talents or "" }, "|")
    Changed("lootSim")
end

-- A set's last simulation: { dps, err, wornDps, wornErr, pct, at, preset, fp, old } or nil.
function B.SetRun(which)
    local c = SimStore(false)
    local rec = c and c.bis and c.bis["set" .. tostring(which)]
    if type(rec) ~= "string" then return nil end
    local v, at, model, preset, dps, err, wdps, werr, fp, talents = strsplit("|", rec)
    if v ~= "s1" then return nil end
    local out = { at = tonumber(at), model = tonumber(model), preset = preset ~= "" and preset or "none", dps = tonumber(dps),
        err = tonumber(err), wornDps = tonumber(wdps), wornErr = tonumber(werr), fp = fp ~= "" and fp or nil,
        talents = talents ~= "" and talents or nil }
    if out.dps and out.wornDps and out.wornDps > 0 then
        out.pct = (out.dps - out.wornDps) / out.wornDps * 100
        out.pctErr = sqrt((out.err or 0) ^ 2 + (out.wornErr or 0) ^ 2) / out.wornDps * 100
    end
    local now = B.Fingerprint()
    out.stale = now ~= nil and out.fp ~= nil and out.fp ~= now
    return out
end

---------------------------------------------------------------------------
-- The filter (a tool option on the Sheet, loot.opts.bisFilter)
---------------------------------------------------------------------------
B.SOURCES = { { key = "quest", label = "Quests" }, { key = "dungeon", label = "Dungeons" }, { key = "raid", label = "Raids" },
    { key = "rare", label = "Rare" }, { key = "crafted", label = "Crafted" }, { key = "world", label = "World" },
    { key = "vendor", label = "Vendor" } }
B.CHANCES = { 0, 1, 5, 10, 25 }

-- { src = { key = on }, armor = { key = on }, minChance, unknown (show items of unknown chance) }
function B.Filter()
    local raw = Opt("bisFilter")
    raw = type(raw) == "table" and raw or {}
    local f = { src = {}, armor = {}, minChance = Num(raw.minChance) or 0, unknown = raw.unknown and true or false }
    for _, s in ipairs(B.SOURCES) do
        local v
        if type(raw.src) == "table" then v = raw.src[s.key] end
        f.src[s.key] = v ~= false
    end
    local wear = B.Wearable(PlayerClass(), PlayerLevel())
    for _, a in ipairs(B.ARMOR) do
        local v
        if type(raw.armor) == "table" then v = raw.armor[a.key] end
        if v == nil then v = wear[a.key] or false end
        f.armor[a.key] = v and true or false
    end
    return f
end

function B.SetFilter(field, key, value)
    local raw = Opt("bisFilter")
    raw = type(raw) == "table" and raw or {}
    if field == "src" or field == "armor" then
        raw[field] = type(raw[field]) == "table" and raw[field] or {}
        raw[field][key] = value and true or false
    else
        raw[field] = value
    end
    Opt("bisFilter", raw)
    B.Changed()
end

function B.ResetFilter()
    Opt("bisFilter", {})
    B.Changed()
end

-- A short signature of the filter (saved with a result: "made with another filter").
function B.FilterSig(f)
    f = f or B.Filter()
    local parts = {}
    for _, s in ipairs(B.SOURCES) do if f.src[s.key] then parts[#parts + 1] = s.key:sub(1, 2) end end
    parts[#parts + 1] = "/"
    for _, a in ipairs(B.ARMOR) do if f.armor[a.key] then parts[#parts + 1] = a.key:sub(1, 1) end end
    parts[#parts + 1] = "/" .. tostring(f.minChance) .. (f.unknown and "u" or "")
    return table.concat(parts)
end

function B.FilterText(f)
    f = f or B.Filter()
    local on = {}
    for _, s in ipairs(B.SOURCES) do if f.src[s.key] then on[#on + 1] = s.label end end
    local text = #on == #B.SOURCES and "Every source" or (#on > 0 and table.concat(on, " · ") or "No source")
    if f.minChance > 0 then text = text .. "  ·  " .. f.minChance .. "%+" end
    return text
end

---------------------------------------------------------------------------
-- Candidates: gear for your level from the data (drops, quests, crafting,
-- vendors), each item once with every kind of source it has. Built from the
-- data only, in steps (a background job): kept until the data or level changes.
---------------------------------------------------------------------------
local BELOW, ABOVE, HIGHER = 15, 1, 10   -- level window: 15 below, 1 above; "Higher levels" 10 above

local function SourceKind(src)
    local k = src.kind
    if k == "boss" or k == "trash" then
        local inst = src.instance and L() and L().Instance and L().Instance(src.instance)
        return inst and inst.kind == "raid" and "raid" or "dungeon"
    end
    if k == "rare" then return "rare" end
    if k == "mob" or k == "shared" or k == "world" then return "world" end
    if k == "quest" then return "quest" end
    if k == "crafted" then return "crafted" end
    if k == "vendor" then return "vendor" end
    return nil
end

local CERTAIN = 100

local function Record(out, seen, id, level, token, sub, cls, reqLevel)
    if seen[id] then return end
    local lt = L()
    if not (lt and lt.ItemSources) then return end
    local kinds, ref = {}, (reqLevel and reqLevel > 0) and reqLevel or nil
    for _, src in ipairs(lt.ItemSources(id)) do
        local kind = SourceKind(src)
        local side = src.side
        if kind and (side == nil or not lt.SideShown or lt.SideShown(side) ~= false) then
            local c = (src.guaranteed or kind == "crafted" or kind == "quest" or kind == "vendor") and CERTAIN or Num(src.chance) or -1
            if kinds[kind] == nil or c > kinds[kind] then kinds[kind] = c end
            if not ref and kind == "quest" and Num(src.level) then ref = max(1, src.level - 2) end
        end
    end
    if next(kinds) == nil then return end
    if not ref then return end
    if ref > level + HIGHER or ref < level - BELOW then return end
    seen[id] = true
    out[#out + 1] = { id = id, token = token, level = ref, kinds = kinds,
        armor = (cls == 4 and not NO_KIND[token]) and ARMOR_OF[sub] or nil }
end

local function BuildPool(level)
    local out, seen = {}, {}
    local d = ns.LOOT_DATA
    local lt = L()
    local equip = lt and lt.EQUIP_LOC or {}
    local fits = {}
    for _, s in pairs(B.SLOTS) do for tok in pairs(s.tokens) do fits[tok] = true end end
    for tok in pairs(DW_TOKENS) do fits[tok] = true end
    for _, bucket in pairs(d and d.item or {}) do
        for id, rest in string.gmatch(bucket, "\n?(%d+)\t([^\n]*)") do
            local _, q, req, inv, cs = strsplit("\t", rest)
            q, req, inv = tonumber(q), tonumber(req) or 0, tonumber(inv)
            local token = inv and equip[inv]
            if q and q >= 2 and token and fits[token] and req <= level + HIGHER and (req == 0 or req >= level - BELOW) then
                local cls, sub = (cs or ""):match("^(%d+)%.(%d+)$")
                Record(out, seen, tonumber(id), level, token, tonumber(sub), tonumber(cls), req)
            end
        end
        Data.Step()
    end
    -- Crafted gear the item table does not hold (ProfessionData's recipes).
    local pd = ns.ProfessionData
    local n = 0
    for _, r in pairs(pd and pd.recipes or {}) do
        local id = r.creates
        if id and not seen[id] then
            local it = ItemInfo(id)
            if it and it.slot and fits[it.slot] and (it.quality or 0) >= 2 and Num(it.reqLevel) and it.reqLevel > 0 then
                Record(out, seen, id, level, it.slot, it.subclass, it.class, it.reqLevel)
            end
        end
        n = n + 1
        if n % 50 == 0 then Data.Step() end
    end
    return out
end

local function PoolName(level)
    local lt = L()
    return "lootbis:pool:" .. tostring(level) .. ":" .. tostring(lt and lt.SideKey and lt.SideKey() or "both")
end

-- Every candidate for `level` (built now; call inside a job, or PoolSoon).
function B.Pool(level)
    if not level then return {} end
    if B.poolOverride then return B.poolOverride(level) end
    return Data.Memo(PoolName(level), tostring(ns.LOOT_DATA and ns.LOOT_DATA.v), function() return BuildPool(level) end)
end

-- The pool when it is built, else nil and a background build starts.
function B.PoolSoon(level)
    if not level then return {} end
    if B.poolOverride or Data.Peek(PoolName(level)) or not (Data.Clock and Data.Clock()) then return B.Pool(level) end
    Data.Background("job:" .. PoolName(level), function() B.Pool(level) end, nil,
        { done = function() B.Changed() end })
    return nil
end

-- Does a candidate pass the filter? ok, why ("chance" when only an unknown chance kept it out).
function B.Allowed(rec, f, level, higher)
    if rec.level > level + (higher and HIGHER or ABOVE) then return false, "level" end
    if rec.armor and not f.armor[rec.armor] then return false, "armor" end
    local lt = L()
    if lt and lt.Usable and lt.Usable(rec.id) == false then return false, "usable" end
    local anyKind, unknownOnly = false, false
    for kind, c in pairs(rec.kinds) do
        if f.src[kind] then
            anyKind = true
            if c >= CERTAIN or (c >= 0 and c >= f.minChance) or (c < 0 and f.minChance <= 0) then return true end
            if c < 0 then unknownOnly = true end
        end
    end
    if not anyKind then return false, "source" end
    if unknownOnly then
        if f.unknown then return true end
        return false, "chance"
    end
    return false, "chance-low"
end

-- Candidates per slot: { [slot] = { ids } }, and how many an unknown chance
-- left out. Thousands of records, each asking whether you can use the item:
-- it steps (inside a job), and the page reads it through B.CandidatesFor /
-- B.CandidatesSoon, never in the frame that draws.
local CAND_STEP = 4
function B.Candidates(pool, f, level, canDW, higher)
    local out, unknown = {}, 0
    -- The world-drop index first, in its own steps (each record asks whether only quests give it).
    local lt = L()
    if lt and lt.WorldDropIndex then lt.WorldDropIndex() end
    for _, slot in ipairs(B.ORDER) do out[slot] = {} end
    for i, rec in ipairs(pool or {}) do
        if i % CAND_STEP == 0 then Data.Step() end
        local ok, why = B.Allowed(rec, f, level, higher)
        if ok then
            for _, slot in ipairs(B.ORDER) do
                if B.Fits(rec.token, slot, canDW) then
                    local list = out[slot]
                    list[#list + 1] = rec.id
                end
            end
        elseif why == "chance" then
            unknown = unknown + 1
        end
    end
    return out, unknown
end

-- What the candidates depend on: the pool (level, side, data), the filter,
-- dual wield, Higher levels, what you can use (proficiencies).
local function CandKey(level, f, canDW, higher)
    local lt = L()
    return PoolName(level) .. "|" .. tostring(ns.LOOT_DATA and ns.LOOT_DATA.v) .. "|" .. B.FilterSig(f) .. "|"
        .. tostring(canDW and true or false) .. "|" .. tostring(higher and true or false) .. "|"
        .. tostring(lt and lt.ProficiencyKey and lt.ProficiencyKey() or "")
end

-- The candidates as a memo, one per use (purpose "pick", "filter",
-- "search": each asks with its own filter): { key, cands, unknown }. Built
-- now (inside a job: in steps).
function B.CandidatesFor(purpose, f, level, canDW, higher)
    local key = CandKey(level, f, canDW, higher)
    local function Build()
        local pool = B.Pool(level)
        local out, unknown = B.Candidates(pool, f, level, canDW, higher)
        return { key = key, cands = out, unknown = unknown }
    end
    -- A pool handed in (tests) is not the data's: never kept.
    if B.poolOverride then return Build() end
    return Data.Memo("lootbis:cands:" .. purpose, key, Build)
end

-- The memo when built for this key, else nil and a background build starts;
-- landed() once it is built (the overlay fills itself again).
function B.CandidatesSoon(purpose, f, level, canDW, higher, landed)
    if not level then return nil end
    if B.poolOverride or not (Data.Clock and Data.Clock()) then return B.CandidatesFor(purpose, f, level, canDW, higher) end
    local v = Data.Peek("lootbis:cands:" .. purpose)
    if type(v) == "table" and v.key == CandKey(level, f, canDW, higher) then return v end
    Data.Background("job:lootbis:cands:" .. purpose, function() B.CandidatesFor(purpose, f, level, canDW, higher) end, nil,
        { done = landed })
    return nil
end

---------------------------------------------------------------------------
-- Building a set's setup from yours: items swapped in (main hand before the
-- off hand, so a two-hand weapon gives way to main hand + off hand), a slot
-- emptied ("None"), planned talents.
---------------------------------------------------------------------------
local function RemoveItem(Sm, setup, slot)
    local id = setup.items and setup.items[slot]
    if not id then return setup end
    if slot == 16 then return nil, "slot" end
    if slot == 18 and setup.class == "HUNTER" then return nil, "slot" end
    local old, why = Sm.ItemStats(id, setup.links and setup.links[slot], true)
    if not old then return nil, why or "loading" end
    local s = Sm.Copy(setup)
    s.model, s.classStats = setup.model, setup.classStats
    Sm.AddStats(s, old, -1)
    s.items[slot] = nil
    if s.links then s.links[slot] = nil end
    if slot == 17 then s.oh, s.dw = nil, false end
    s.fp = nil
    return s
end

-- setup, or nil + why + the slot that refused.
function B.Assemble(base, items, ranks, spec)
    local Sm = Sim()
    if not (Sm and base) then return nil, "setup" end
    local s = base
    local order = { 16, 17 }
    for _, slot in ipairs(B.ORDER) do if slot ~= 16 and slot ~= 17 then order[#order + 1] = slot end end
    for _, slot in ipairs(order) do
        local want, have = items[slot], s.items and s.items[slot]
        if want ~= have then
            local why
            if want then s, why = Sm.WithItem(s, want, slot) else s, why = RemoveItem(Sm, s, slot) end
            if not s then return nil, why, slot end
        end
    end
    if ranks then s = B.WithTalents(s, ranks, spec) end
    if s == base then
        s = Sm.Copy(base)
        s.model, s.classStats = base.model, base.classStats
        s.fp = nil
    end
    return s
end

---------------------------------------------------------------------------
-- The Best in Slot search
---------------------------------------------------------------------------
-- top: candidates per slot the weights keep; procs: items with a proc the weights
-- cannot value, kept on top of those (per slot); rounds: improvement rounds at most;
-- setCombos: set combinations tried per round at most.
B.TUNE = { top = 5, procs = 3, leaders = 2, ringLeaders = 3, short = 40, full = nil, error = nil, seed = 1, rounds = 4,
    setCombos = 6 }
-- Picking a move among dozens: a winner must beat the set by WIN_ERRORS errors (at 2
-- errors about one zero-gain move in 40 gets through on noise alone), then win again on
-- fights it was not picked on: VERIFY_ERRORS errors on a seed block of its own (round k:
-- seed + VERIFY_BLOCK x k), and the final set is measured on another (FINAL_BLOCK), so
-- neither the set nor its DPS leans on the fights that chose it. A move that wins its
-- check by less than CLOSE_ERRORS errors is a close call, marked on its slot. A round of
-- at most FEW_MOVES moves picks at VERIFY_ERRORS (a few comparisons are not dozens).
B.WIN_ERRORS, B.VERIFY_ERRORS, B.CLOSE_ERRORS, B.FEW_MOVES = 3, 2, 3, 3
B.VERIFY_BLOCK = 2000011        -- far from Sim.VARIANT_BLOCK (1000003)
B.FINAL_BLOCK = 97
B.SET_BLOCK, B.FULL_BLOCK = 50, 60   -- the set phase's check, the full phase's fights
B.CHECK_BLOCKS = 4                   -- seed blocks the set check's slots are spread over

-- The bar of an improvement round's pick: WIN_ERRORS among many moves, VERIFY_ERRORS among a few.
function B.RoundBar(nMoves) return nMoves > B.FEW_MOVES and B.WIN_ERRORS or B.VERIFY_ERRORS end
-- A check on fights of its own: "take" (past CLOSE_ERRORS), "close" (past VERIFY_ERRORS), "reject".
function B.CheckVerdict(pct, err)
    if not (Num(pct) and Num(err)) or pct <= 0 or pct <= B.VERIFY_ERRORS * err then return "reject" end
    if pct < B.CLOSE_ERRORS * err then return "close" end
    return "take"
end
B.PHASES = { weights = "stat weights", fast = "rating every candidate", short = "short sims", full = "full sims of the leaders",
    set = "the assembled set", reopt = "improving the set", final = "the final set" }
local PHASE_SPAN = { weights = { 0, 0.1 }, fast = { 0.1, 0.15 }, short = { 0.15, 0.45 }, full = { 0.45, 0.75 },
    set = { 0.75, 0.88 }, reopt = { 0.88, 0.95 }, final = { 0.95, 1 } }

local search          -- the running search (ctx), or nil
local lastSearch      -- the last one (finished, stopped): { phase, why, log }
local POOL_JOB = "lootbis"

-- How long a search has left: the work left (1 - progress, the phases' shares of the search's
-- fights) over the rate this search has kept so far (progress per second of running time, paused time
-- left out), smoothed, at whatever speed setting runs it. Shown only once ETA_MIN_SECONDS of rate are
-- measured; recomputed at most every ETA_EVERY seconds (the text is kept between); "about N min"
-- rounded to whole minutes, "less than a minute" under one.
B.ETA_MIN_SECONDS, B.ETA_EVERY, B.ETA_SMOOTH = 5, 3, 0.3
B.ETA_FORMAT, B.ETA_SOON = "about %d min", "less than a minute"
local function Now() return type(GetTime) == "function" and (Num(GetTime()) or 0) or 0 end

-- The text for `left` seconds (nil: none yet).
function B.EtaText(left)
    if not Num(left) or left < 0 then return nil end
    if left < 60 then return B.ETA_SOON end
    return string.format(B.ETA_FORMAT, floor(left / 60 + 0.5))
end

-- The estimate's state, advanced with the running time and progress (ctx: the search).
function B.EtaStep(ctx, progress, paused, now)
    now = now or Now()
    local last = ctx.etaLast or now
    ctx.etaLast = now
    if not paused then ctx.etaRun = (ctx.etaRun or 0) + max(0, now - last) end
    if paused or (ctx.etaRun or 0) < B.ETA_MIN_SECONDS or not Num(progress) or progress <= 0 then return ctx.etaText end
    if ctx.etaAt and now - ctx.etaAt < B.ETA_EVERY then return ctx.etaText end
    ctx.etaAt = now
    local rate = progress / ctx.etaRun
    ctx.etaRate = ctx.etaRate and (ctx.etaRate + B.ETA_SMOOTH * (rate - ctx.etaRate)) or rate
    local left = ctx.etaRate > 0 and (1 - progress) / ctx.etaRate or nil
    -- From the set check on, the runs still possible bound it from below: every improvement round
    -- left may take a move (its pick and its check: two runs), then the final run, each as long as
    -- the longest run seen (the phases' fixed shares cannot know how many rounds take moves).
    local bound = B.EtaBound(ctx, now)
    if bound and (not left or bound > left) then left = bound end
    ctx.etaText = left and B.EtaText(left) or nil
    return ctx.etaText
end

B.ETA_BOUND_PHASES = { set = true, reopt = true, final = true }
function B.EtaBound(ctx, now)
    if not (Num(ctx.longestRun) and ctx.longestRun > 0 and B.ETA_BOUND_PHASES[ctx.phase]) then return nil end
    local maxRounds = (ctx.tune and ctx.tune.rounds) or 4
    local runs
    if ctx.phase == "final" then runs = 1
    elseif ctx.phase == "set" then runs = maxRounds * 2 + 2
    else runs = max(0, maxRounds - (ctx.rounds or 0)) * 2 + 1 end
    local into = Num(ctx.runStartAt) and max(0, (now or Now()) - ctx.runStartAt) or 0
    return max(0, runs * ctx.longestRun - into)
end

function B.State()
    local ctx = search
    if not ctx then
        local l = lastSearch
        return { running = false, phase = l and l.phase, why = l and l.why, log = l and l.log }
    end
    local Sm = Sim()
    local st = Sm and Sm.State() or {}
    local span = PHASE_SPAN[ctx.phase] or { 0, 0 }
    local inner = (ctx.phase == "fast") and (ctx.fastProgress or 0) or (st.running and st.progress or 0)
    -- The rounds share their span: each round its part, in turn.
    if ctx.phase == "reopt" then
        local maxRounds = max(1, (ctx.tune and ctx.tune.rounds) or 4)
        inner = min(1, ((ctx.rounds or 0) + inner) / maxRounds)
    end
    local paused = (ctx.waiting ~= nil) or (st.paused and true or false)
    -- Never backwards: a phase of several runs (the weapon tries, a round's pick and its check)
    -- starts each run at zero, and the bar holds where it was until the new run passes it.
    local progress = max(ctx.progressShown or 0, span[1] + (span[2] - span[1]) * inner)
    ctx.progressShown = progress
    return { running = true, phase = ctx.phase, label = B.PHASES[ctx.phase], waiting = ctx.waiting ~= nil,
        paused = paused, progress = progress, eta = B.EtaStep(ctx, progress, paused),
        log = ctx.log, presetLabel = ctx.presetLabel }
end

function B.Running() return search ~= nil end

function B.Changed()
    Changed("loot")
    if B.UpdateBar then B.UpdateBar() end
    if B.RefreshPage then B.RefreshPage() end
end

local function Log(ctx, phase, fields)
    fields = fields or {}
    fields.phase = phase
    ctx.log[#ctx.log + 1] = fields
end

local function Finish(ctx, why)
    if search ~= ctx then return end
    search = nil
    lastSearch = { phase = why and "stopped" or "done", why = why, log = ctx.log, result = ctx.result }
    if ctx.onDone then ns.SafeCall(ctx.onDone, ctx.result, why) end
    B.Changed()
    Changed("lootSim")
end

-- One simulator run of the chain; `after(result)` continues it. A step due
-- in combat waits until combat ends (PLAYER_REGEN_ENABLED).
local function Run(ctx, phase, setup, opts, after)
    if search ~= ctx or ctx.stop then return end
    ctx.phase = phase
    if InCombat() then
        ctx.waiting = function() Run(ctx, phase, setup, opts, after) end
        B.Changed()
        return
    end
    ctx.waiting = nil
    local Sm = Sim()
    opts.save = opts.save or false
    opts.seed = opts.seed or ctx.seed
    ctx.runs = ctx.runs + 1
    local startedAt = Now()
    ctx.runStartAt = startedAt
    local ok, why = Sm.Run(setup, opts, function(res, stopped)
        ctx.inSim = nil
        -- The longest run so far (wall time, a pause included: the bound errs long).
        ctx.longestRun = max(ctx.longestRun or 0, Now() - startedAt)
        if search ~= ctx or ctx.stop then return end
        if not res then return Finish(ctx, stopped == "stopped" and "another simulation started" or tostring(stopped or "stopped")) end
        local okAfter, err = pcall(after, res)
        if not okAfter then
            ns.SafeCall(error, "Best in Slot search: " .. tostring(err), 0)
            Finish(ctx, "error")
        end
    end)
    ctx.inSim = ok and true or nil
    if not ok then
        if why == "combat" then
            ctx.waiting = function() Run(ctx, phase, setup, opts, after) end
        else
            Finish(ctx, B.Why(why))
        end
    end
    B.Changed()
end

local function GainsBy(res)
    local out = {}
    for _, g in ipairs(res.gains or {}) do
        out[g.item .. ":" .. g.slot] = g
    end
    return out
end

-- The weaker of a pair (rings, trinkets): the slot whose worn item your
-- weights value less (the empty one first; unknown: the second slot).
local function Weaker(ctx, a, b)
    local Sm = Sim()
    local function Value(slot)
        local id = ctx.base.items[slot]
        if not id then return -math.huge end
        local st = Sm.ItemStats(id, ctx.base.links and ctx.base.links[slot])
        if not st then return nil end
        local v = 0
        for stat, w in pairs(ctx.weights) do v = v + (st[stat] or 0) * w end
        return v
    end
    local va, vb = Value(a), Value(b)
    if va and vb and va < vb then return a, b end
    return b, a
end

local function WeaponDps(w) return w and w.speed and w.speed > 0 and (w.min + w.max) / 2 / w.speed or 0 end

-- The fast estimate of an item in a slot (pct of your DPS) from the weights;
-- a weapon's damage counts as attack power (1 weapon DPS = 14 AP; an off hand half).
local function Estimate(ctx, id, slot)
    local Sm = Sim()
    local new = Sm.ItemStats(id)
    if not new then return nil end
    local base = ctx.base
    local oldId = base.items[slot]
    local old = {}
    if oldId then old = Sm.ItemStats(oldId, base.links and base.links[slot]) or {} end
    local d = 0
    for stat, w in pairs(ctx.weights) do d = d + ((new[stat] or 0) - (old[stat] or 0)) * w end
    if (slot == 16 or slot == 17) and ctx.weights.ap and new.weapon then
        local cur = slot == 16 and base.mh or base.oh
        local gain = WeaponDps(new.weapon) - WeaponDps(cur)
        d = d + gain * 14 * ctx.weights.ap * (slot == 17 and 0.5 or 1)
    end
    return d / ctx.dps * 100
end

-- The marks a picked item carries on the result: the level it needs when
-- above yours (the filter lets one level above through), and whether the
-- game could not say you can use it (class or proficiency unknown).
function B.Marks(id, level)
    local it = ItemInfo(id)
    local req = it and Num(it.reqLevel)
    local above = (req and level and req > level) and req or nil
    local lt = L()
    local unknown = lt and lt.Usable and lt.Usable(id) == nil or nil
    return above, unknown or nil
end

local function Top(list, n, key)
    table.sort(list, function(a, b)
        local x, y = a[key], b[key]
        if x == nil and y == nil then return a.id < b.id end
        if x == nil then return false end
        if y == nil then return true end
        if x ~= y then return x > y end
        return a.id < b.id
    end)
    local out = {}
    for i = 1, min(n, #list) do out[i] = list[i] end
    return out
end

local function Is2H(id)
    local it = ItemInfo(id)
    if it and it.slot then return it.slot == "INVTYPE_2HWEAPON" end
    local Sm = Sim()
    local kind = Sm and Sm.WeaponKind(id)
    return kind == "2h"
end

-- Phase "final": the result, saved for your level band.
-- Does the simulator leave out an effect of the item (Sim.EffectNotCounted: true or "unknown")?
local function NotCounted(id)
    local Sm = Sim()
    if not (id and Sm and Sm.EffectNotCounted) then return false end
    local ok, nc = pcall(Sm.EffectNotCounted, id)
    return ok and nc and true or false
end

-- The slots whose set bonus changes between what you wear and the set, where the bonus that comes
-- or goes is "effect not counted" (SimSets): { [slot] = true }.
local function NcSetSlots(ctx)
    local SS = ns.SimSets
    local out = {}
    if not (SS and SS.Counts and SS.Set and SS.SetOf) then return out end
    local okA, before = pcall(SS.Counts, ctx.base)
    local okB, after = pcall(SS.Counts, { items = ctx.set })
    if not (okA and okB) then return out end
    local nc = {}
    for setId in pairs(before) do nc[setId] = true end
    for setId in pairs(after) do nc[setId] = true end
    for setId in pairs(nc) do
        local a, b = before[setId] or 0, after[setId] or 0
        local set = a ~= b and SS.Set(setId)
        local hit = false
        for _, bo in ipairs(set and set.bonuses or {}) do
            if bo.kind == "nc" and bo.t > math.min(a, b) and bo.t <= math.max(a, b) then hit = true end
        end
        if hit then
            for _, slot in ipairs(B.ORDER) do
                local id = ctx.set[slot]
                -- "set": the pick completes or joins the bonus; "wornset": wearing it breaks one you have on.
                if id and id ~= ctx.base.items[slot] and SS.SetOf(id) == setId then out[slot] = b > a and "set" or "wornset" end
                local w = ctx.base.items[slot]
                if w and w ~= id and SS.SetOf(w) == setId then out[slot] = out[slot] or (b > a and "set" or "wornset") end
            end
        end
    end
    return out
end

local function Conclude(ctx, setDps, setErr)
    local base = ctx.baseDps
    local slots = {}
    local partial = false
    local ncSlots = NcSetSlots(ctx)
    for _, slot in ipairs(B.ORDER) do
        local id = ctx.set[slot]
        local worn = ctx.base.items[slot]
        local e = { item = id, worn = id ~= nil and id == worn }
        local g = (ctx.checked and ctx.checked[(id or 0) .. ":" .. slot]) or ctx.full[(id or 0) .. ":" .. slot] or ctx.fullOH[(id or 0) .. ":" .. slot]
            or (PAIR[slot] and ctx.full[(id or 0) .. ":" .. PAIR[slot]])
        if e.worn then e.pct, e.err = 0, 0
        elseif g and g.with then e.with, e.round = g.with, true
        elseif g and g.pct then e.pct, e.err, e.round, e.flip = g.pct, g.err, g.round, (g.rangeFlips or g.rankFlips) and true or nil end
        -- The slot's next best picks on the main run (best first, up to three): the hover of a pick that
        -- may not be in the game yet names the best of them that is not marked so.
        if id and not e.worn then
            local alts = {}
            for _, c in pairs(ctx.full) do
                if c.slot == slot and c.item ~= id and c.item ~= worn and Num(c.pct) and c.pct > 0 then alts[#alts + 1] = c end
            end
            table.sort(alts, function(a, b) if a.pct ~= b.pct then return a.pct > b.pct end return a.item < b.item end)
            for i = 1, math.min(3, #alts) do e.alts = (e.alts and (e.alts .. "/") or "") .. alts[i].item end
        end
        if id and not e.worn then
            e.above, e.useUnknown = B.Marks(id, ctx.level)
            -- Won its place by less than CLOSE_ERRORS errors: a close call, said on the slot.
            e.close = ctx.close and ctx.close[slot] == id or nil
            e.runnerUp = e.close and ctx.runnerUp and ctx.runnerUp[slot] or nil
            -- An effect the simulator does not count, on the pick or on the item it replaces (as
            -- Loot.Gain says it for one item), or a set bonus it gains or loses that is not
            -- counted: the slot's figure leaves it out, said on the slot.
            local who = (NotCounted(id) and "pick") or (NotCounted(worn) and "worn") or ncSlots[slot] or nil
            e.effect, e.effectWho = who and true or nil, who
            if e.effect then partial = true end
        end
        if id or worn then slots[slot] = e end
    end
    -- An off hand a two-hand pick empties: its effect leaves with it (said on the main hand).
    local oh = ctx.base.items[17]
    if not ctx.set[17] and oh and slots[16] and not slots[16].worn and NotCounted(oh) then
        slots[16].effect, slots[16].effectWho = true, slots[16].effectWho or "worn"
        partial = true
    end
    local total, err
    if base and base > 0 and setDps then
        total = (setDps - base) / base * 100
        err = sqrt((setErr or 0) ^ 2 + (ctx.baseErr or 0) ^ 2) / base * 100
    end
    local Sm = Sim()
    local res = { band = ctx.band, at = time(), model = Sm.ModelVersion(ctx.base.model), preset = ctx.preset, spec = ctx.base.spec,
        dps = setDps, total = total, err = err, filter = ctx.filterSig, slots = slots, estimate = ctx.base.estimate and true or nil,
        rounds = ctx.rounds, partial = partial or nil }
    ctx.result = res
    Log(ctx, "final", { dps = setDps, total = total })
    if ctx.save ~= false then B.SaveResult(res) end
    Finish(ctx, nil)
end
B.Conclude = Conclude

-- The single swaps tried against the set: each slot's leaders and your worn
-- item; rings and trinkets: every leader of the pair in both places.
local function Alternatives(ctx, items)
    local out, seen = {}, {}
    local function Add(id, slot)
        if not id or items[slot] == id then return end
        local other = PAIR[slot]
        if other and items[other] == id then return end
        if slot == 17 and items[16] and Is2H(items[16]) then return end
        local k = id .. ":" .. slot
        if seen[k] then return end
        seen[k] = true
        out[#out + 1] = { { id, slot } }
    end
    for _, slot in ipairs(B.ORDER) do
        for _, id in ipairs(ctx.leaders[slot] or {}) do Add(id, slot) end
        Add(ctx.base.items[slot], slot)
    end
    for slot, other in pairs(PAIR) do
        for _, id in ipairs(ctx.leaders[other] or {}) do Add(id, slot) end
    end
    return out
end

-- Set combinations: a set's pieces among the candidates (the fast pass found
-- them, ctx.setPieces), the best piece per slot (two for a ring or trinket
-- pair), swapped in together. A bonus that needs two or more pieces is never
-- seen one swap at a time. Only when the pieces reach a bonus.
local function SetCombos(ctx, items)
    local out = {}
    local SS = ns.SimSets
    if not SS then return out end
    local ids = {}
    for setId in pairs(ctx.setPieces or {}) do ids[#ids + 1] = setId end
    table.sort(ids)
    for _, setId in ipairs(ids) do
        local bySlot = ctx.setPieces[setId]
        local set = SS.Set(setId)
        local need
        for _, b in ipairs(set and set.bonuses or {}) do if not need or b.t < need then need = b.t end end
        if need then
            local move, used, moved = {}, {}, {}
            for _, slot in ipairs(B.ORDER) do
                local list = bySlot[slot]
                if list then
                    local other = PAIR[slot]
                    local places = other and { min(slot, other), max(slot, other) } or { slot }
                    local k = 1
                    for _, id in ipairs(list) do
                        local place = places[k]
                        if not place then break end
                        if not used[id] then
                            used[id] = true
                            moved[place] = true
                            if items[place] ~= id then move[#move + 1] = { id, place } end
                            k = k + 1
                        end
                    end
                end
            end
            -- Pieces of the set already in it (in other slots) count toward the bonus.
            local count = 0
            for slot, id in pairs(items) do
                if not moved[slot] and SS.SetOf(id) == setId then count = count + 1 end
            end
            for place in pairs(moved) do count = count + 1 end
            if #move >= 1 and count >= need then out[#out + 1] = move end
        end
        if #out >= (ctx.tune.setCombos or 6) then break end
    end
    return out
end

-- A move applied to a copy of the set (a two-hand weapon empties the off
-- hand); nil when it puts one item in both places of a pair, or an off hand
-- next to a two-hand weapon.
local function Applied(items, move)
    local t = {}
    for k, v in pairs(items) do t[k] = v end
    for _, mv in ipairs(move) do
        t[mv[2]] = mv[1]
        if mv[2] == 16 and Is2H(mv[1]) then t[17] = nil end
    end
    if t[17] and t[16] and Is2H(t[16]) then return nil end
    for a, b in pairs(PAIR) do if t[a] and t[a] == t[b] then return nil end end
    return t
end

-- Two moves that touch different slots (both weapon slots count as one place).
local function Compatible(a, b)
    local used = {}
    for _, mv in ipairs(a) do used[(mv[2] == 17) and 16 or mv[2]] = true end
    for _, mv in ipairs(b) do if used[(mv[2] == 17) and 16 or mv[2]] then return false end end
    return true
end

local function Merge(a, b)
    local m = {}
    for _, mv in ipairs(a) do m[#m + 1] = mv end
    for _, mv in ipairs(b) do m[#m + 1] = mv end
    return m
end

-- The moves that beat the set past their noise (k errors), best first.
local function Wins(res, k)
    k = k or 2
    local out = {}
    for _, g in ipairs(res.gains or {}) do
        -- A gain a rule's ends flip (sign or rank) is a close call, never a firm win.
        if g.combo and g.pct and g.err and g.pct > 0 and g.pct > k * g.err and not g.rangeFlips and not g.rankFlips then
            out[#out + 1] = g
        end
    end
    table.sort(out, function(a, b) return a.pct > b.pct end)
    return out
end
B.Wins = Wins

-- The seed of a run that must share no fights with the runs before it.
local function VerifySeed(ctx, block) return (ctx.seed or 1) + B.VERIFY_BLOCK * block end
B.VerifySeed = VerifySeed

B.Wins = Wins

local Improve

-- Takes a move: the set changes, the next round starts from it. `close`: it won its
-- check by less than CLOSE_ERRORS errors (the slots it changes are marked).
local function Take(ctx, move, round, close, g)
    local items = Applied(ctx.set, move)
    local setup = items and B.Assemble(ctx.base, items, ctx.ranks, ctx.spec)
    if not setup then return false end
    ctx.changed = ctx.changed or {}
    ctx.close = ctx.close or {}
    ctx.runnerUp = ctx.runnerUp or {}
    for _, mv in ipairs(move) do
        ctx.changed[#ctx.changed + 1] = { slot = mv[2], item = mv[1], was = ctx.set[mv[2]], round = round, close = close or nil }
        ctx.close[mv[2]] = close and mv[1] or nil
        -- The slot's figure: this move's own check (paired, on its own fights), not the full phase's.
        if g and Num(g.pct) and Num(g.err) then
            ctx.checked = ctx.checked or {}
            -- A pair or triple: its figure once, on its first slot in slot order; the others say "with <that slot>".
            local first = B.FirstSlot(move)
            if mv[2] == first then
                ctx.checked[mv[1] .. ":" .. mv[2]] = { pct = g.pct, err = g.err, item = mv[1], round = true }
            else
                ctx.checked[mv[1] .. ":" .. mv[2]] = { item = mv[1], with = first, round = true }
            end
        end
        -- The runner-up of a close call: what the slot held, the item the check measured it against.
        ctx.runnerUp[mv[2]] = close and ctx.set[mv[2]] or nil
    end
    ctx.set = items
    Improve(ctx, setup, round + 1)
    return true
end

-- Improvement rounds to a fixed point: every single swap and set combination
-- is measured against the set in one run (paired fights). The best winner is
-- taken; when two or three winners touch different slots, the pair and the
-- triple are measured with it in a second run and the best of the three is
-- taken (a second hit item stops paying once the first is in: only a run
-- tells). A round with no winner past its noise ends the search, and so does
-- the last round (tune.rounds): at most two runs a round.
Improve = function(ctx, setup, round)
    ctx.rounds = round - 1
    local function Final()
        return Run(ctx, "final", setup, { fights = ctx.fullFights, error = ctx.error, seed = VerifySeed(ctx, B.FINAL_BLOCK),
            variant = ctx.variant },
            function(fin) Conclude(ctx, fin.dps, fin.err) end)
    end
    if round > (ctx.tune.rounds or 4) then return Final() end
    local moves = Alternatives(ctx, ctx.set)
    local combos = SetCombos(ctx, ctx.set)
    for _, m in ipairs(combos) do moves[#moves + 1] = m end
    local items = {}
    for i, m in ipairs(moves) do items[i] = { combo = m } end
    Run(ctx, "reopt", setup, { items = items, fights = ctx.fullFights, error = ctx.error }, function(res)
        local wins = Wins(res, B.RoundBar(#moves))
        Log(ctx, "reopt", { round = round, tried = #moves, sets = #combos, better = #wins, dps = res.dps })
        if #wins == 0 then return Final() end
        -- Every winner gets its check, however far ahead it looks: the main run picked it among
        -- the moves, and a rare big loss (a proc, a desync) can miss all of that run's fights.
        -- The best winner, then up to two more that touch other slots.
        local chain = { wins[1].combo }
        for i = 2, #wins do
            if #chain >= 3 then break end
            local last = chain[#chain]
            local m = Merge(last, wins[i].combo)
            if Compatible(last, wins[i].combo) and Applied(ctx.set, m) then chain[#chain + 1] = m end
        end
        -- The check: the winner (and the pair / triple built on it) on fights of their own.
        local verify = {}
        for i, m in ipairs(chain) do verify[i] = { combo = m } end
        Run(ctx, "reopt", setup, { items = verify, fights = ctx.fullFights, error = ctx.error, seed = VerifySeed(ctx, round) },
            function(r2)
                local best
                for _, g in ipairs(r2.gains or {}) do
                    if B.CheckVerdict(g.pct, g.err) ~= "reject" and (not best or g.pct > best.pct) then best = g end
                end
                local close = best and B.CheckVerdict(best.pct, best.err) == "close" or nil
                Log(ctx, "reopt", { round = round, together = #chain, took = best and #best.combo or 0, close = close })
                if not best or not Take(ctx, best.combo, round, close, best) then Final() end
            end)
    end)
end

-- The set phase's picks against what you wear, on a seed block of their own (B.SET_BLOCK), the slots
-- spread over B.CHECK_BLOCKS blocks so one lucky block does not make every slot firm: each pick (a
-- weapon change as one) past VERIFY_ERRORS stays, a close call under CLOSE_ERRORS, anything else goes
-- back to what you wear. Its figures are the slot's (paired against what you wear, unbiased).
local function CheckSet(ctx, setup, after)
    local wornItems = ctx.base.items
    local entries, weapon = {}, {}
    for _, slot in ipairs(B.ORDER) do
        local id = ctx.set[slot]
        if id ~= wornItems[slot] then
            if slot == 16 or slot == 17 then
                if id then weapon[#weapon + 1] = { id, slot } end
            elseif id then
                entries[#entries + 1] = { id, slot }
            end
        end
    end
    local weaponChanged = ctx.set[16] ~= wornItems[16] or ctx.set[17] ~= wornItems[17]
    if weaponChanged and weapon[1] then entries[#entries + 1] = { combo = weapon } end
    -- Every pick is checked, however far ahead it stood on the full run (see Improve).
    if not entries[1] then return after(setup) end
    Run(ctx, "set", ctx.base, { items = entries, fights = ctx.fullFights, error = ctx.error, seed = VerifySeed(ctx, B.SET_BLOCK),
        blocks = math.min(B.CHECK_BLOCKS, #entries), variant = ctx.variant }, function(res)
        ctx.checked, ctx.close, ctx.runnerUp = ctx.checked or {}, ctx.close or {}, ctx.runnerUp or {}
        local back, kept, close = false, 0, 0
        for _, g in ipairs(res.gains or {}) do
            local verdict = B.CheckVerdict(g.pct, g.err)
            local slots = {}
            if g.combo then slots = { 16, 17 } else slots = { g.slot } end
            -- A weapon pair checked together: its figure once, on its first slot holding an item.
            local first
            for _, slot in ipairs(slots) do if not first and ctx.set[slot] then first = slot end end
            for _, slot in ipairs(slots) do
                local id = ctx.set[slot]
                if verdict == "reject" then
                    ctx.set[slot] = wornItems[slot]
                    back = true
                else
                    if id and slot == first then ctx.checked[id .. ":" .. slot] = { pct = g.pct, err = g.err, item = id }
                    elseif id then ctx.checked[id .. ":" .. slot] = { item = id, with = first } end
                    if verdict == "close" then
                        ctx.close[slot], ctx.runnerUp[slot] = id, wornItems[slot]
                    end
                end
            end
            if verdict == "close" then close = close + 1 elseif verdict == "take" then kept = kept + 1 end
        end
        Log(ctx, "set", { checked = #entries, kept = kept, close = close })
        if back then
            setup = B.Assemble(ctx.base, ctx.set, ctx.ranks, ctx.spec)
            if not setup then return Finish(ctx, "no set could be put together") end
        end
        after(setup)
    end)
end

local function SetPhase(ctx)
    -- Each slot: the best leader that beats what you wear, else what you wear.
    local items = {}
    for slot, id in pairs(ctx.base.items) do items[slot] = id end
    local function Best(slot, src, exclude)
        local pick
        for _, id in ipairs(ctx.leaders[slot] or {}) do
            local g = src[id .. ":" .. slot]
            if g and g.pct and g.pct > 0 and id ~= exclude and (not pick or g.pct > pick.pct) then pick = g end
        end
        return pick
    end
    for _, slot in ipairs(B.ORDER) do
        if slot ~= 16 and slot ~= 17 and not PAIR[slot] then
            local g = Best(slot, ctx.full)
            if g then items[slot] = g.item end
        end
    end
    -- Pairs: the two best distinct items (each measured in the weaker place);
    -- the second goes where the stronger worn one was. The re-optimization
    -- round tries your worn ones back in either place.
    for _, pair in ipairs({ { 11, 12 }, { 13, 14 } }) do
        local weak = ctx.weak[pair[1]]
        local strong = PAIR[weak]
        local first = Best(weak, ctx.full)
        if first then
            items[weak] = first.item
            local second = Best(weak, ctx.full, first.item)
            if second then items[strong] = second.item end
            if items[strong] == first.item then items[strong] = ctx.base.items[weak] end
        end
    end
    -- Weapons: two-hand against main hand + off hand, each tried as a whole set.
    local twoH, oneH
    for _, id in ipairs(ctx.leaders[16] or {}) do
        local g = ctx.full[id .. ":16"]
        if g and g.pct then
            if Is2H(id) then
                if not twoH or g.pct > twoH.pct then twoH = g end
            elseif not oneH or g.pct > oneH.pct then oneH = g end
        end
    end
    local oh
    for _, id in ipairs(ctx.leaders[17] or {}) do
        local g = ctx.fullOH[id .. ":17"]
        if g and g.pct and g.pct > 0 and (not oh or g.pct > oh.pct) then oh = g end
    end
    local worn16, worn17 = ctx.base.items[16], ctx.base.items[17]
    local wornOneHand = ctx.base.mh ~= nil and ctx.base.mh.kind ~= "2h"
    local tries, seen = {}, {}
    local function Try(label, mh, offh)
        if not mh and label ~= "what you hold" then return end
        local key = tostring(mh) .. ":" .. tostring(offh)
        if seen[key] then return end
        seen[key] = true
        local t = {}
        for k, v in pairs(items) do t[k] = v end
        t[16], t[17] = mh, offh
        tries[#tries + 1] = { label = label, items = t }
    end
    Try("what you hold", worn16, worn17)
    if twoH and twoH.pct > 0 then Try("two-hand", twoH.item, nil) end
    if oneH then Try("main hand + off hand", oneH.item, oh and oh.item or (wornOneHand and worn17) or nil) end
    if oh and wornOneHand then Try("off hand", worn16, oh.item) end
    Log(ctx, "set", { tries = #tries })
    local best
    local i = 0
    local function NextTry()
        i = i + 1
        local t = tries[i]
        if not t then
            if not best then return Finish(ctx, "no set could be put together") end
            ctx.set = best.items
            ctx.weapons = best.label
            -- The picks are checked on fights of their own, as a round's move is; the rounds start from what stays.
            return CheckSet(ctx, best.setup, function(setup) Improve(ctx, setup, 1) end)
        end
        local setup = B.Assemble(ctx.base, t.items, ctx.ranks, ctx.spec)
        if not setup then return NextTry() end
        if #tries == 1 then
            best = { items = t.items, setup = setup, label = t.label }
            return NextTry()
        end
        Run(ctx, "set", setup, { fights = ctx.fullFights, error = ctx.error }, function(res)
            Log(ctx, "set", { weapons = t.label, dps = res.dps })
            if not best or res.dps > best.dps then best = { items = t.items, setup = setup, label = t.label, dps = res.dps } end
            NextTry()
        end)
    end
    NextTry()
end

local function FullPhase(ctx)
    local leaders, list = {}, {}
    for _, slot in ipairs(B.ORDER) do
        local n = PAIR[slot] and ctx.tune.ringLeaders or ctx.tune.leaders
        local rows = {}
        local src = slot == 17 and ctx.shortOH or ctx.short
        for _, id in ipairs(ctx.shortlist[slot] or {}) do
            local g = src[id .. ":" .. slot]
            if g and g.pct then rows[#rows + 1] = { id = id, pct = g.pct } end
        end
        -- Main hand: the best two-hand and the best one-hand weapons both go on.
        if slot == 16 then
            local two, one = {}, {}
            for _, r in ipairs(rows) do if Is2H(r.id) then two[#two + 1] = r else one[#one + 1] = r end end
            rows = {}
            for _, r in ipairs(Top(two, n, "pct")) do rows[#rows + 1] = r end
            for _, r in ipairs(Top(one, n, "pct")) do rows[#rows + 1] = r end
        else
            rows = Top(rows, n, "pct")
        end
        leaders[slot] = {}
        for _, r in ipairs(rows) do leaders[slot][#leaders[slot] + 1] = r.id end
        if slot ~= 17 then for _, r in ipairs(rows) do list[#list + 1] = { r.id, slot } end end
    end
    -- Pairs: one list for both places (measured in the weaker one).
    for slot, other in pairs(PAIR) do
        if #leaders[slot] == 0 then leaders[slot] = leaders[other] end
    end
    ctx.leaders = leaders
    Log(ctx, "full", { items = #list, oh = #(leaders[17] or {}) })
    -- The leaders' full sims on fights of their own (not the short pass's: its luck picked them).
    Run(ctx, "full", ctx.base, { items = list, fights = ctx.fullFights, error = ctx.error, variant = ctx.variant,
        seed = VerifySeed(ctx, B.FULL_BLOCK) }, function(res)
        ctx.full = GainsBy(res)
        ctx.baseDps, ctx.baseErr = res.dps, res.err
        local ohList = {}
        for _, id in ipairs(leaders[17] or {}) do ohList[#ohList + 1] = { id, 17 } end
        ctx.fullOH = {}
        if #ohList == 0 or not ctx.ohBase then return SetPhase(ctx) end
        Run(ctx, "full", ctx.ohBase, { items = ohList, fights = ctx.fullFights, error = ctx.error, variant = ctx.variant,
            seed = VerifySeed(ctx, B.FULL_BLOCK) }, function(r2)
            ctx.fullOH = GainsBy(r2)
            SetPhase(ctx)
        end)
    end)
end

local function ShortPhase(ctx)
    local list = {}
    for _, slot in ipairs(B.ORDER) do
        if slot ~= 17 then
            for _, id in ipairs(ctx.shortlist[slot] or {}) do list[#list + 1] = { id, slot } end
        end
    end
    Log(ctx, "short", { items = #list, fights = ctx.tune.short })
    Run(ctx, "short", ctx.base, { items = list, fights = ctx.tune.short, minFights = ctx.tune.short, variant = ctx.variant }, function(res)
        ctx.short = GainsBy(res)
        -- The off hand needs a main hand that leaves it room: your own when it
        -- is one-handed, else the best one-hand weapon of the short sims
        -- (WithItem refuses an off hand next to a two-hand weapon).
        local ohIds = ctx.shortlist[17] or {}
        ctx.shortOH = {}
        if #ohIds == 0 then return FullPhase(ctx) end
        local ohBase = ctx.base
        if not ctx.base.mh or ctx.base.mh.kind == "2h" then
            local best
            for _, id in ipairs(ctx.shortlist[16] or {}) do
                local g = ctx.short[id .. ":16"]
                if not Is2H(id) and g and g.pct and (not best or g.pct > best.pct) then best = g end
            end
            ohBase = best and Sim().WithItem(ctx.base, best.item, 16) or nil
        end
        if not ohBase then
            ctx.shortlist[17] = {}
            return FullPhase(ctx)
        end
        ctx.ohBase = ohBase
        local ohList = {}
        for _, id in ipairs(ohIds) do ohList[#ohList + 1] = { id, 17 } end
        Run(ctx, "short", ohBase, { items = ohList, fights = ctx.tune.short, minFights = ctx.tune.short, variant = ctx.variant }, function(r2)
            ctx.shortOH = GainsBy(r2)
            FullPhase(ctx)
        end)
    end)
end

-- The fast pass: every candidate rated by the weights (a stepped job). A
-- pair's candidates are rated once, in its weaker place.
local function FastPhase(ctx)
    ctx.phase = "fast"
    ctx.weak = {}
    for _, pair in ipairs({ { 11, 12 }, { 13, 14 } }) do
        local weak = Weaker(ctx, pair[1], pair[2])
        ctx.weak[pair[1]], ctx.weak[pair[2]] = weak, weak
    end
    local function Work()
        local Sm = Sim()
        local cands, unknown = ctx.cands, 0
        if not cands and ctx.pool then
            cands, unknown = B.Candidates(ctx.pool, ctx.filter, ctx.level, ctx.canDW)
        elseif not cands then
            local v = B.CandidatesFor("search", ctx.filter, ctx.level, ctx.canDW)
            cands, unknown = v.cands, v.unknown
        end
        ctx.unknownChance = unknown
        local places = {}
        for _, slot in ipairs(B.ORDER) do
            if not PAIR[slot] or ctx.weak[slot] == slot then places[#places + 1] = slot end
        end
        local total, done = 0, 0
        for _, slot in ipairs(places) do total = total + #(cands[slot] or {}) end
        local shortlist, loading, rated, kept = {}, 0, 0, 0
        for _, slot in ipairs(B.ORDER) do shortlist[slot] = {} end
        -- What the weights cannot value: an item's proc (the client table's
        -- procs: Hand of Justice's extra attacks) and a set bonus. Proc items
        -- go on past the weights' cut (tune.procs a slot, best estimate
        -- first); set pieces are gathered per set for the set combinations.
        local c = Sm.ClientData and Sm.ClientData()
        local procs = c and c.procs or {}
        local SS = ns.SimSets
        local pieces = {}
        for _, slot in ipairs(places) do
            local rows = {}
            local other = PAIR[slot]
            for _, id in ipairs(cands[slot] or {}) do
                if id ~= ctx.base.items[slot] and not (other and id == ctx.base.items[other]) then
                    if Sm.ItemStats(id) then
                        local est = Estimate(ctx, id, slot)
                        rows[#rows + 1] = { id = id, est = est, proc = procs["i" .. id] ~= nil }
                        rated = rated + 1
                        local setId = SS and SS.SetOf(id)
                        if setId and SS.Set(setId) then
                            local bySlot = pieces[setId]
                            if not bySlot then bySlot = {} pieces[setId] = bySlot end
                            local list = bySlot[slot]
                            if not list then list = {} bySlot[slot] = list end
                            list[#list + 1] = { id = id, est = est }
                        end
                    else
                        loading = loading + 1
                    end
                end
                done = done + 1
                ctx.fastProgress = total > 0 and done / total or 1
                Data.Step()
            end
            local top = Top(rows, ctx.tune.top, "est")
            local inTop = {}
            for _, r in ipairs(top) do
                shortlist[slot][#shortlist[slot] + 1] = r.id
                inTop[r.id] = true
            end
            local extra = 0
            for _, r in ipairs(rows) do   -- sorted by estimate (Top sorted them in place)
                if extra >= (ctx.tune.procs or 3) then break end
                if r.proc and not inTop[r.id] then
                    shortlist[slot][#shortlist[slot] + 1] = r.id
                    extra = extra + 1
                    kept = kept + 1
                end
            end
        end
        -- A set counts when two or more of its pieces (or one, with pieces you
        -- wear) are candidates; each slot's pieces best estimate first.
        local sets, nSets = {}, 0
        for setId, bySlot in pairs(pieces) do
            local n = 0
            for _, list in pairs(bySlot) do n = n + #list end
            for _, id in pairs(ctx.base.items) do if SS.SetOf(id) == setId then n = n + 1 end end
            if n >= 2 then
                local out = {}
                for slot, list in pairs(bySlot) do
                    out[slot] = {}
                    for _, r in ipairs(Top(list, 2, "est")) do out[slot][#out[slot] + 1] = r.id end
                end
                sets[setId] = out
                nSets = nSets + 1
            end
            Data.Step()
        end
        ctx.shortlist, ctx.loading, ctx.rated, ctx.kept, ctx.setPieces, ctx.nSets = shortlist, loading, rated, kept, sets, nSets
    end
    local function Done()
        if search ~= ctx or ctx.stop then return end
        if not ctx.shortlist then return Finish(ctx, "the candidate list failed") end
        local n = 0
        for _, ids in pairs(ctx.shortlist) do n = n + #ids end
        Log(ctx, "fast", { rated = ctx.rated, loading = ctx.loading, unknown = ctx.unknownChance, shortlisted = n, kept = ctx.kept,
            sets = ctx.nSets })
        ShortPhase(ctx)
    end
    local Sm = Sim()
    Data.Background(POOL_JOB, Work, nil, { budget = Sm.Budget, paused = InCombat, done = Done })
end

-- Starts a search. opts (all optional): setup (hand-built: tests, a set's
-- talents), pool (candidate records), cands ({ [slot] = { ids } }), tune,
-- save (default true), onDone(result, why). Returns true, or false + why.
function B.Search(opts)
    opts = opts or {}
    if search then return false, "running" end
    if InCombat() then return false, "combat" end
    local Sm = Sim()
    if not Sm then return false, "model" end
    local base, why = opts.setup, nil
    if not base then base, why = B.Setup() end
    if not base then return false, why end
    local tune = {}
    for k, v in pairs(B.TUNE) do tune[k] = v end
    for k, v in pairs(opts.tune or {}) do tune[k] = v end
    local ctx = { base = base, level = base.level or PlayerLevel() or 60, tune = tune, seed = tune.seed or 1, runs = 0, log = {},
        filter = opts.filter or B.Filter(), pool = opts.pool, cands = opts.cands, onDone = opts.onDone, save = opts.save,
        canDW = B.CanDualWield(base), fullFights = tune.full, error = tune.error, ranks = opts.ranks, spec = opts.spec }
    ctx.band = opts.band or B.Band(ctx.level)
    ctx.filterSig = B.FilterSig(ctx.filter)
    ctx.preset = base.mods and base.mods.preset or "none"
    ctx.presetLabel = Sm.PresetLabel and Sm.PresetLabel(base) or B.PresetLabel(ctx.preset)
    search = ctx
    lastSearch = nil
    -- Stat weights and your DPS: saved ones for this fingerprint, else a run.
    local fp = base.fp
    local w = fp and Sm.Weights(fp, Sm.ModelVersion(base.model))
    local last = fp and Sm.LastRun(fp, Sm.ModelVersion(base.model))
    if w and not w.old and last and last.dps and last.dps > 0 and next(w.stats) and not opts.fresh then
        ctx.weights, ctx.dps = {}, last.dps
        for stat, v in pairs(w.stats) do ctx.weights[stat] = v.w or 0 end
        Log(ctx, "weights", { saved = true })
        FastPhase(ctx)
    else
        Run(ctx, "weights", base, { weights = true, save = fp ~= nil }, function(res)
            ctx.weights, ctx.dps = {}, res.dps
            ctx.variant = res.variant
            for stat, v in pairs(res.weights or {}) do ctx.weights[stat] = v.w or 0 end
            Log(ctx, "weights", { dps = res.dps })
            if not (res.dps and res.dps > 0) then return Finish(ctx, "your DPS came out 0") end
            FastPhase(ctx)
        end)
    end
    B.Changed()
    return true
end

-- Stops the search (computation only); its running step ends too. Only
-- its own: the gains runner's run (during the fast pass, a job of ours, not
-- a simulator run) goes on, and its queue stays.
function B.Stop()
    local ctx = search
    if not ctx then return false end
    ctx.stop = true
    ctx.waiting = nil
    search = nil
    lastSearch = { phase = "stopped", why = "stopped", log = ctx.log }
    if Data.Cancel then Data.Cancel(POOL_JOB) end
    local Sm = Sim()
    if ctx.inSim and Sm and Sm.State().running then Sm.Stop() end
    ctx.inSim = nil
    B.Changed()
    -- The gains runner waits while a search runs: it may go on now.
    Changed("lootSim")
    return true
end

-- The search button's click: start (refused in combat, says why) or stop.
function B.StartSearch()
    if search then return B.Stop() end
    local ok, why = B.Search()
    if not ok then ns.Print("the Best in Slot search did not start: " .. B.Why(why) .. ".") end
    return ok
end

---------------------------------------------------------------------------
-- Simulating your gear and a set (Your gear's Simulate, the Planner)
---------------------------------------------------------------------------
local gearRun     -- { result } of the last Simulate on Your gear (this session)
local setBusy     -- which set is simulating now

function B.LastGearResult() return gearRun end

function B.SimulateGear()
    if InCombat() then return false, "combat" end
    if search then return false, "running" end
    local Sm = Sim()
    if not Sm then return false, "model" end
    local setup, why = B.Setup()
    if not setup then return false, why end
    local ok, w2 = Sm.Run(setup, { weights = true }, function(res)
        if res then gearRun = res end
        B.Changed()
    end)
    B.Changed()
    return ok, w2
end

-- Simulates a set ("bis", 1, 2) against what you wear: two runs on one
-- seed (your gear, then the set). Planned talents apply to that set only.
function B.SimulateSet(which, onDone)
    if InCombat() then return false, "combat" end
    if search then return false, "running" end
    local Sm = Sim()
    if not Sm then return false, "model" end
    local items = B.Items(which)
    if not items then return false, "no set yet" end
    local base, why = B.Setup()
    if not base then return false, why end
    local ranks = which ~= "bis" and B.SetTalents(which) or nil
    local set, swhy, slot = B.Assemble(base, items, ranks, B.SimOptions().spec)
    if not set then return false, B.Why(swhy) .. (slot and (" (" .. B.SLOTS[slot].label .. ")") or "") end
    setBusy = which
    local fp = base.fp
    local ok, rwhy = Sm.Run(base, { seed = 1 }, function(worn)
        if not worn then setBusy = nil B.Changed() return end
        Sm.Run(set, { seed = 1, save = false }, function(res)
            setBusy = nil
            if res then
                SaveSetRun(which, { model = Sm.ModelVersion(base.model), preset = base.mods and base.mods.preset or "none",
                    dps = res.dps, err = res.err, wornDps = worn.dps, wornErr = worn.err, fp = fp,
                    talents = ranks and B.TalentString(base.class, ranks) or nil })
            end
            if onDone then ns.SafeCall(onDone, res) end
            B.Changed()
        end)
    end)
    if not ok then setBusy = nil return false, rwhy end
    B.Changed()
    return true
end

function B.SetBusy() return setBusy end

---------------------------------------------------------------------------
-- Export: your character as the simulator sees it (a copy box)
---------------------------------------------------------------------------
function B.ExportText()
    local Sm = Sim()
    if not Sm then return nil, "model" end
    local setup, why = B.Setup()
    if not setup then return nil, why end
    local lines = {}
    lines[#lines + 1] = ns.NAME .. " simulator export (v1)"
    local model = setup.model
    lines[#lines + 1] = string.format("class=%s level=%d spec=%s%s", tostring(setup.class), setup.level or 0, tostring(setup.spec),
        setup.ambiguous and " (which spec?)" or "")
    local st = setup.stats or {}
    local keys = { "str", "agi", "sta", "int", "spi", "ap", "rap", "crit", "hit", "sp", "scrit", "shit", "mana", "haste" }
    local parts = {}
    for _, k in ipairs(keys) do
        local v = st[k]
        if setup.sources and setup.sources[k] == "unknown" then parts[#parts + 1] = k .. "=?"
        elseif Num(v) then parts[#parts + 1] = k .. "=" .. string.format("%.4g", v) end
    end
    lines[#lines + 1] = "stats: " .. table.concat(parts, " ")
    parts = {}
    for slot = 1, 19 do
        local id = setup.items and setup.items[slot]
        if id then
            local e = setup.enchants and setup.enchants[slot]
            parts[#parts + 1] = slot .. "=" .. id .. ((e and e ~= 0) and ("+" .. e) or "")
        end
    end
    lines[#lines + 1] = "items: " .. table.concat(parts, " ")
    lines[#lines + 1] = "talents: " .. tostring(B.TalentString(setup.class, setup.talents) or "?")
    local tg = setup.target or {}
    lines[#lines + 1] = string.format("target: level %s, %s, armor %s; fight %d s", tostring(tg.level), tg.front and "front" or "behind",
        tostring(tg.armor), setup.length or 180)
    lines[#lines + 1] = "buffs: " .. (Sm.PresetLabel and Sm.PresetLabel(setup) or "None")
    local run = Sm.LastRun(setup.fp, Sm.ModelVersion(model))
    if run and run.dps then
        lines[#lines + 1] = string.format("dps: %.1f +- %.1f (%d fights%s)", run.dps, run.err or 0, run.fights or 0, run.old and ", old model" or "")
    else
        lines[#lines + 1] = "dps: ? (not simulated yet)"
    end
    lines[#lines + 1] = "model: " .. tostring(Sm.ModelVersion(model))
    return table.concat(lines, "\n")
end

function B.Export()
    local text, why = B.ExportText()
    if not text then
        ns.Print("nothing to export: " .. B.Why(why) .. ".")
        return false
    end
    if ns.Utils and ns.Utils.Copy then return ns.Utils.Copy(text, "simulator export") end
    ns.Print(text)
    return true
end

---------------------------------------------------------------------------
-- Wishlist: Add my BiS (each BiS item you do not own and have not wished)
---------------------------------------------------------------------------
function B.BisMissing()
    local items = B.BisItems()
    local out = {}
    if not items then return out end
    local lt = L()
    local worn = B.Worn()
    local seen = {}
    for _, slot in ipairs(B.ORDER) do
        local id = items[slot]
        if id and not seen[id] and not B.Owned(id, worn) and not (lt and lt.Wish and lt.Wish(id)) then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    return out
end

-- A pick's standing: "same" (inside 2 errors of what you wear: no measured gain), "close"
-- (a close call), or nil (a measured gain, or no search figure: a pick of your own). Second: true
-- when its slot leaves out an effect.
function B.PickStanding(id)
    local res = B.Result()
    for _, e in pairs(res and res.slots or {}) do
        if e.item == id then
            if e.close then return "close", e.effect end
            if Num(e.pct) and Num(e.err) and math.abs(e.pct) < 2 * e.err then return "same", e.effect end
            return nil, e.effect
        end
    end
end

-- The wishlist note of a pick: "Best in Slot", with its marks.
function B.WishNote(standing, effect, why)
    local marks = {}
    if standing == "close" then marks[#marks + 1] = "close call" end
    if why == "unreleased" then marks[#marks + 1] = B.UNRELEASED_MARK
    elseif effect then marks[#marks + 1] = "effect not counted" end
    return marks[1] and ("Best in Slot (" .. table.concat(marks, ", ") .. ")") or "Best in Slot"
end

-- Adds the set's missing items to the wishlist. A close call, or a pick about the same as what you wear
-- (it may still be an upgrade), goes on with the note "Best in Slot (close call)"; the line says how many.
function B.AddBisToWishlist()
    local lt = L()
    if not (lt and lt.SetWish) then return 0 end
    local n, close = 0, 0
    for _, id in ipairs(B.BisMissing()) do
        local standing, effect = B.PickStanding(id)
        -- A pick shown "≈ same" may still be a real upgrade: added, marked a close call (never dropped silently).
        if standing == "same" then standing = "close" end
        if lt.SetWish(id, true, B.WishNote(standing, effect, Sim() and Sim().EffectWhy and Sim().EffectWhy(id) == "unreleased" and "unreleased" or nil)) then
            n = n + 1
            if standing == "close" then close = close + 1 end
        end
    end
    -- Real plurals; a clause whose count is 0 is left out.
    local parts = {}
    if n > 0 then
        parts[#parts + 1] = Plural(n, "Best in Slot item") .. " added to your wishlist" .. (close > 0 and
            (" (" .. close .. (close == 1 and " is a close call" or " are close calls") .. ")") or "") .. "."
    end
    local text = parts[1] and table.concat(parts, " ") or "nothing to add: you own or wished every Best in Slot item."
    ns.Print(text)
    return n, close
end

---------------------------------------------------------------------------
-- The paper doll: a DressUpModel set to you, the set's items tried on
-- (cosmetic only; never in combat; dressed again only when the set changes)
---------------------------------------------------------------------------
local function MakeModel(parent)
    local m = CreateFrame("DressUpModel", nil, parent)
    m.sig = nil
    function m:Dress(items, wear)
        local parts = { wear and "wear" or "set" }
        for _, slot in ipairs(B.ORDER) do parts[#parts + 1] = tostring(items and items[slot] or "") end
        local sig = table.concat(parts, ",")
        if sig == self.sig or InCombat() then return false end
        self.sig = sig
        pcall(self.SetUnit, self, "player")
        if not wear and items then
            if self.Undress then pcall(self.Undress, self) end
            for _, slot in ipairs(B.ORDER) do
                local id = items[slot]
                if id then pcall(self.TryOn, self, "item:" .. id) end
            end
        end
        return true
    end
    return m
end
B.MakeModel = MakeModel

---------------------------------------------------------------------------
-- A slot cell: icon, name (quality colour), gain; the press rule (a click
-- acts on the item it was pressed on)
---------------------------------------------------------------------------
local CELL_H, ICON = 44, 34
local CELL_NARROW, CELL_ICON_ONLY, MODEL_MIN = 120, 52, 110

local function MakeCell(parent, slot, align)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(CELL_H)
    b.slot, b.align = slot, align
    b.sel = Style.Texture(b, "BACKGROUND", COLORS.selected)
    b.sel:SetAllPoints()
    b.sel:Hide()
    b.selEdge = Style.Border(b, COLORS.accent)
    for _, x in ipairs(b.selEdge) do x:Hide() end
    b.hl = Style.Texture(b, "HIGHLIGHT", COLORS.hover)
    b.hl:SetAllPoints()
    -- The icon: 34 with the item's quality edge (Style's item icon).
    b.iconEdge = Style.Texture(b, "ARTWORK", COLORS.lineStrong)
    b.iconEdge:SetSize(ICON, ICON)
    b.iconFill = Style.Texture(b, "ARTWORK", COLORS.raise)
    b.iconFill:SetDrawLayer("ARTWORK", 1)
    b.iconFill:SetPoint("TOPLEFT", b.iconEdge, "TOPLEFT", 1, -1)
    b.iconFill:SetPoint("BOTTOMRIGHT", b.iconEdge, "BOTTOMRIGHT", -1, 1)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetDrawLayer("ARTWORK", 2)
    b.icon:SetPoint("TOPLEFT", b.iconEdge, "TOPLEFT", 1, -1)
    b.icon:SetPoint("BOTTOMRIGHT", b.iconEdge, "BOTTOMRIGHT", -1, 1)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.worn = Style.Texture(b, "OVERLAY", COLORS.good)
    b.worn:SetSize(11, 11)
    b.worn:SetPoint("BOTTOMRIGHT", b.iconEdge, "BOTTOMRIGHT", 3, -3)
    b.worn:Hide()
    b.frame = b.iconEdge
    local j = align == "RIGHT" and "RIGHT" or "LEFT"
    b.name = Style.Text(b, "itemName", j)
    b.gain = Style.Text(b, "meta", j)
    if align == "RIGHT" then
        b.iconEdge:SetPoint("RIGHT", -6, 0)
        b.name:SetPoint("TOPRIGHT", b.iconEdge, "TOPLEFT", -10, -1)
        b.name:SetPoint("LEFT", 2, 0)
        b.gain:SetPoint("TOPRIGHT", b.name, "BOTTOMRIGHT", 0, -2)
        b.gain:SetPoint("LEFT", 2, 0)
    else
        b.iconEdge:SetPoint("LEFT", 6, 0)
        b.name:SetPoint("TOPLEFT", b.iconEdge, "TOPRIGHT", 10, -1)
        b.name:SetPoint("RIGHT", -2, 0)
        b.gain:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -2)
        b.gain:SetPoint("RIGHT", -2, 0)
    end
    function b:SetSelected(on)
        self.sel:SetShown(on and true or false)
        for _, x in ipairs(self.selEdge) do x:SetShown(on and true or false) end
    end
    -- Under CELL_NARROW wide (the item pane open beside Your gear or the Planner): the icon
    -- alone, 40 square in the cell's middle; the name and the gain go to the tooltip.
    function b:SetCompact(on)
        on = on and true or false
        if self.compact == on then return end
        self.compact = on
        self.iconEdge:ClearAllPoints()
        if on then
            self.iconEdge:SetSize(40, 40)
            self.iconEdge:SetPoint("CENTER", 0, 0)
        else
            self.iconEdge:SetSize(ICON, ICON)
            if self.align == "RIGHT" then self.iconEdge:SetPoint("RIGHT", -6, 0) else self.iconEdge:SetPoint("LEFT", 6, 0) end
        end
        self.name:SetShown(not on)
        self.gain:SetShown(not on)
    end
    b.have = Style.Text(b, "meta")
    b.have:SetPoint("BOTTOMRIGHT", b.frame, "BOTTOMRIGHT", 1, 0)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnMouseDown", function(self) self.pressKey = tostring(self.itemId) .. ":" .. self.slot end)
    b:SetScript("OnHide", function(self) self.pressKey = nil end)
    b:SetScript("OnClick", function(self, button)
        local key = self.pressKey
        self.pressKey = nil
        if key and key ~= tostring(self.itemId) .. ":" .. self.slot then return end
        if self.onClick then self.onClick(self, button) end
    end)
    b:SetScript("OnEnter", function(self)
        local lines = {}
        -- Icon-only: the second line (slot, gain or worn, source) leads the tooltip.
        if self.compact and (self.gain:GetText() or "") ~= "" then lines[#lines + 1] = self.gain:GetText() end
        if self.tipLines then for _, l in ipairs(self.tipLines) do lines[#lines + 1] = l end end
        local link = self.itemId and L() and L().ItemLink and L().ItemLink(self.itemId)
        if link and ns.Tooltip.Item then
            ns.Tooltip.Item(self, link, lines)
        else
            local out = { self.itemId and ItemName(self.itemId) or B.SLOTS[self.slot].label }
            for _, l in ipairs(lines) do out[#out + 1] = l end
            ns.Tooltip.Text(self, out)
        end
    end)
    b:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
    -- id, the second line's gain part, the tooltip lines, owned (worn: the tag), the source text,
    -- and for an empty slot what line 2 says: "unknown" (no search yet: ?) or else muted "empty".
    function b:Fill(id, gainText, tipLines, owned, source, emptyAs)
        self.itemId = id
        self.tipLines = tipLines
        local label = B.SLOTS[self.slot].label
        local q
        if id then
            local info = ItemInfo(id)
            local qq = type(info) == "table" and info.quality
            if type(qq) == "number" then local r, g, bb = Style.QualityColor(QualityHex(qq) .. "x") q = { r, g, bb } end
            self.name:SetText(B.ItemText(id))
        else
            self.name:SetText(Muted(label))
        end
        Style.PaintItemIcon(self, { icon = id and ItemIcon(id) or nil, quality = q, iconState = owned and "worn" or nil })
        if not id then
            local ok = pcall(self.icon.SetTexture, self.icon, "Interface\\PaperDoll\\UI-PaperDoll-Slot-" .. B.SLOTS[self.slot].tex)
            self.icon:SetShown(ok and true or false)
        end
        if not id then
            -- Line 1 already names the slot: line 2 says what is (not) there.
            self.gain:SetText(emptyAs == "unknown" and Unknown("?") or Muted("empty"))
            self.have:SetText("")
            return
        end
        local parts = { label }
        if owned then parts[#parts + 1] = Style.TagText("worn", "good")
        elseif gainText and gainText ~= "" then parts[#parts + 1] = gainText end
        if source and source ~= "" and not owned then parts[#parts + 1] = Muted(source) end
        self.gain:SetText(table.concat(parts, Muted(" \194\183 ")))
        self.have:SetText("")
    end
    return b
end

---------------------------------------------------------------------------
-- The view: Sheet | Your gear | Planner
---------------------------------------------------------------------------
local VIEWS = { { key = "sheet", label = "Sheet" }, { key = "gear", label = "Your gear" }, { key = "planner", label = "Planner" } }
local VIEW_OF = { sheet = "sheet", yourgear = "gear", gear = "gear", sim = "gear", planner = "planner", plan = "planner" }
local sub = "sheet"
local view
local COL_W = 220

local function Norm(s) return (tostring(s or ""):lower():gsub("[^%w]", "")) end

function B.Sub() return sub end
-- The view (built on its first use: the page builds a new view on the frame after it opens).
function B.View()
    if not view then
        local U = LUI()
        local all = U and U.Frame and U.Frame() and U.Views and U.Views()
        if all then local _ = all.bis end
    end
    return view
end

-- In a frame the addon's background work has used (a search step's end, the page's own redraw
-- for the same change), the redraw waits for a frame of its own; a click's is drawn at once.
local function RefreshPage()
    local U = LUI()
    if not (U and U.IsShown and U.IsShown() and U.state and U.state.view == "bis") then return end
    if U.RefreshNext and Data and Data.FrameUsed and Data.FrameUsed() >= (Data.ROOM_MS or 0.8) then
        U.RefreshNext()
    else
        U.Refresh()
    end
end
B.RefreshPage = RefreshPage

-- Opens the Best in Slot tab on a view (sheet / gear / planner).
function B.Open(which)
    local U = LUI()
    if not U then return false end
    local label
    for _, v in ipairs(VIEWS) do if v.key == (VIEW_OF[Norm(which)] or which) then label = v.label end end
    return U.ShowPage("bis", label)
end

-- One row of chips that act like a choice (Select) or switches.
local function ChoiceChips(parent, defs, onPick)
    local c = Style.Chips(parent, defs, function(key, on) onPick(key, on) end)
    return c
end

local function SpecLabel(setup)
    local m = setup and setup.model
    return m and m.specs and m.specs[setup.spec] or (setup and setup.spec) or "?"
end

local function ClassName()
    local name = UnitClass and S.Call(UnitClass, "player")
    return type(name) == "string" and name or "?"
end

-- The gain text for an item in a set's slot: the search's own number for the
-- BiS set, else the item's gain for what you wear (≈ an estimate, ? unknown).
-- A slot's marks: "effect not counted" (the unknown tone, as on the lists) before "close call"
-- (muted, t4: never the bad tone). B.CLOSE_HOVER and the runner-up go to the hover.
B.CLOSE_HOVER = "Won its check by less than 3 errors: the runner-up may be as good."
B.EFFECT_MARK, B.CLOSE_MARK = "effect not counted", "close call"
B.CLASSIC_WHY = "Classic stats used (Forever's may differ)"
local function CloseMark() return (HEX.t4 or HEX.muted) .. B.CLOSE_MARK .. "|r" end
B.CloseMark = CloseMark

-- A set bonus the swap gains or loses is not counted (the lists' wording).
local function SetWhy()
    local words = L() and L().ROLL_TEXT
    return words and words.setNC or "its set bonus is not counted"
end

-- Does the item count Classic stats (a Forever item the client's tables do not hold)?
local function IsClassic(id)
    local Sm = Sim()
    local why = Sm and Sm.EffectWhy and Sm.EffectWhy(id)
    return why == "classic" or why == "unreleased"
end
local function IsUnreleased(id)
    local Sm = Sim()
    return Sm and Sm.EffectWhy and Sm.EffectWhy(id) == "unreleased" or false
end
B.UNRELEASED_MARK = "may not be in the game yet"
-- A spell rating counted at an assumed rate: marked either way (±?), as Classic stats.
local function IsRatingGuess(id)
    local Sm = Sim()
    return Sm and Sm.EffectWhy and Sm.EffectWhy(id) == "rating" or false
end

-- Why the pick's effect is not counted (the reason line the lists' roll note gives).
local function EffectWhy(id)
    if IsUnreleased(id) then return "may not be in the game yet (Classic stats shown)" end
    if IsClassic(id) then return B.CLASSIC_WHY end
    local Sw = Sim()
    local why = Sw and Sw.EffectWhy and Sw.EffectWhy(id)
    if why == "partial" then return "its stats are not fully loaded yet" end
    if why == "stats" then return "its Forever stats are not known until it loads" end
    if why == "rating" then
        local st = Sw.ItemStats and Sw.ItemStats(id)
        local lt = L()
        return lt and lt.RATING_GUESS and lt.RATING_GUESS[type(st) == "table" and st.ratingGuess or "crit"] or nil
    end
    local Sm = Sim()
    local ok, nc = false, nil
    if Sm and Sm.EffectNotCounted then ok, nc = pcall(Sm.EffectNotCounted, id) end
    if ok and nc == "unknown" then return "its effect can't be read" end
    local lt = L()
    local kind = lt and lt.EffectKind and lt.EffectKind(id) or "proc"
    local words = lt and lt.ROLL_TEXT
    return words and words[kind .. "NC"] or "its effect is not counted"
end

-- The gain text for an item in a set's slot: the search's own number for the
-- BiS set, else the item's gain for what you wear (≈ an estimate, ? unknown).
-- Second: the slot's marks { effect, close, runnerUp, why } (nil when none);
-- noClose: the close call goes to the hover only (the line has no room for both).
local function CellGain(which, slot, id, res, wornNow, noClose)
    if not id then return "" end
    if wornNow[slot] == id then return Muted("what you wear") end
    if which == "bis" and res and res.slots[slot] and res.slots[slot].item == id then
        local e = res.slots[slot]
        local unreleased = e.effect and IsUnreleased(id) or nil
        -- A pick that may not be in the game yet: the runner-up is the best other pick you can get, else
        -- the hover says what you keep (never the worn item as a runner-up).
        local alt, other
        if unreleased then
            for a in tostring(e.alts or ""):gmatch("%d+") do
                a = tonumber(a)
                if not IsUnreleased(a) and a ~= wornNow[slot] then alt = a break end
            end
            other = not alt or nil
        end
        local runnerUp = e.runnerUp
        if unreleased then runnerUp = nil end
        local marks = (e.effect or e.close or e.round) and { effect = e.effect, close = e.close, round = e.round, with = e.with,
            runnerUp = unreleased and alt or runnerUp, other = other,
            why = e.effect and (e.effectWho == "worn" and "your worn item's effect is not counted"
                or e.effectWho == "wornset" and "your worn set bonus is not counted"
                or e.effectWho == "set" and SetWhy() or EffectWhy(id)) or nil, classic = e.effect and IsClassic(id) or nil } or nil
        -- The search may pick what you cannot wear yet (one level above) or
        -- what the game could not say you can use: marked, never silent.
        local mark = (e.above and ("  " .. Unknown("level " .. e.above)) or "") .. (e.useUnknown and ("  " .. Unknown("usable?")) or "")
            .. (e.effect and ("  " .. Unknown((e.effectWho == nil or e.effectWho == "pick") and (IsUnreleased(id) and B.UNRELEASED_MARK
                or (IsClassic(id) or IsRatingGuess(id)) and "\194\177?") or B.EFFECT_MARK)) or "") .. ((e.close and not noClose) and ("  " .. CloseMark()) or "")
        -- A pair or triple's figure is said once, on its first slot: the others say "with <that slot>".
        if e.with then return Muted("with " .. tostring(B.SLOTS[e.with] and B.SLOTS[e.with].label or e.with)) .. mark, marks end
        if e.pct then return (GainFmt(SimGain(e.pct, e.err, e.flip))) .. mark, marks end
        if mark ~= "" then return (B.GainText(id, slot)) .. mark, marks end
    end
    return (B.GainText(id, slot))
end
B.CellGain = CellGain

-- The hover lines of a slot's marks.
local function MarkTips(tip, marks, closeMoved)
    if not marks then return end
    -- The reason alone, in the unknown tone; a close call's approved line (muted), never a bare "close call".
    if marks.effect then
        tip[#tip + 1] = Unknown(tostring(marks.why))
    end
    if marks.close then tip[#tip + 1] = Muted(B.CLOSE_HOVER) end
    if marks.runnerUp then tip[#tip + 1] = Muted("Runner-up: ") .. B.ItemText(marks.runnerUp) end
    -- Nothing you can get beats what you wear: the slot's other options (never the worn item named).
    if marks.other then tip[#tip + 1] = Muted(B.OTHER_OPTIONS) end
    -- A figure an improvement round measured: against the set of that round, not what you wear.
    if marks.round then tip[#tip + 1] = Muted(B.ROUND_HOVER) end
end
B.ROUND_HOVER = "Measured against the set before this change, not what you wear."
B.OTHER_OPTIONS = "Other options"
B.MarkTips = MarkTips

---------------------------------------------------------------------------
-- Overlays: the filter, the slot picker, the planned talents
---------------------------------------------------------------------------
local function Overlay(parent, title)
    local c = Style.Card(parent, title)
    c:SetFrameLevel((parent:GetFrameLevel() or 1) + 20)
    c.bg2 = Style.Texture(c, "BACKGROUND", COLORS.window)
    c.bg2:SetAllPoints()
    c:EnableMouse(true)
    c.close = Style.Button(c, "Close", 60, function() c:Hide() end, nil, { small = true })
    c.close:SetPoint("TOPRIGHT", -6, -4)
    c:Hide()
    return c
end

local function BuildFilter(v)
    local c = Overlay(v, "Filter")
    c:SetPoint("TOPLEFT", v.body, "TOPLEFT", 40, 0)
    c:SetPoint("TOPRIGHT", v.body, "TOPRIGHT", -40, 0)
    c:SetHeight(250)
    c.sub:SetText("what the search may pick from")
    local p = c.content
    local y = -4
    local function Label(text)
        local t = Style.Text(p, "label")
        t:SetPoint("TOPLEFT", 8, y)
        t:SetText(text)
        return t
    end
    -- With Loot goals (LootGoals.lua) one "Goal: X" button opens the title bar's Goal menu, whose
    -- "Played as" row pins the spec and rotation; without it, the spec chips as before.
    local Goals = ns.LootGoals
    Label(Goals and "Goal" or "Spec to rate")
    c.specHolder = CreateFrame("Frame", nil, p)
    c.specHolder:SetPoint("TOPLEFT", 120, y + 2)
    c.specHolder:SetSize(400, 20)
    if Goals then
        local hex = { muted = HEX.muted, unknown = Style.ToneHex and Style.ToneHex("unknown") or HEX.muted, brass = HEX.gold }
        local function Redraw() if ns.LootUI and ns.LootUI.Refresh then ns.LootUI.Refresh() end B.Changed() end
        c.goal = Style.Button(c.specHolder, "", 300, nil, { "Goal", "What the search rates gear for, and the spec and "
            .. "rotation it is played as. The same menu as the Goal button in the title bar." }, { small = true })
        c.goal:SetPoint("TOPLEFT")
        c.goal:SetScript("OnClick", function(self)
            local function Reopen(items) Style.OpenDropdown(self, items) end
            Style.OpenDropdown(self, Goals.MenuItems(Redraw, hex, Reopen))
        end)
        c.goal.opens = "the Goal menu"
    end
    y = y - 30
    Label("Sources")
    c.src = Style.Chips(p, B.SOURCES, function(key, on) B.SetFilter("src", key, on) end)
    c.src:SetPoint("TOPLEFT", 120, y + 2)
    y = y - 30
    Label("Armor")
    c.armor = Style.Chips(p, B.ARMOR, function(key, on) B.SetFilter("armor", key, on) end)
    c.armor:SetPoint("TOPLEFT", 120, y + 2)
    y = y - 30
    Label("Minimum chance")
    local defs = {}
    for _, n in ipairs(B.CHANCES) do defs[#defs + 1] = { key = n, label = n == 0 and "Any" or (n .. "%") } end
    c.chance = Style.Chips(p, defs, function(key) B.SetFilter("minChance", nil, key) end)
    c.chance:SetPoint("TOPLEFT", 120, y + 2)
    y = y - 30
    c.unknown = Style.Text(p, "meta")
    c.unknown:SetPoint("TOPLEFT", 8, y)
    c.unknown:SetPoint("RIGHT", -150, 0)
    c.showUnknown = Style.Button(p, "Show them", 110, function()
        local f = B.Filter()
        B.SetFilter("unknown", nil, not f.unknown)
    end, "Items whose drop chance nobody knows: off, the minimum chance leaves them out; on, they count as passing it.", { small = true })
    c.showUnknown:SetPoint("TOPRIGHT", -8, y + 2)
    y = y - 30
    c.reset = Style.Button(p, "Reset", 70, function() B.ResetFilter() end, "Every source, the armor you can wear, any chance.", { small = true })
    c.reset:SetPoint("TOPLEFT", 8, y)
    c.note = Style.Text(p, "meta")
    c.note:SetPoint("LEFT", c.reset, "RIGHT", 10, 0)
    -- A width, not a second point on the panel's right edge: that point's middle pulled the line
    -- up onto the chance chips.
    c.note:SetWidth(520)
    c.note:SetText(Muted("The next search uses it. Rated items stay until you search again."))
    function c:Fill()
        local f = B.Filter()
        for _, s in ipairs(B.SOURCES) do self.src:SetOn(s.key, f.src[s.key]) end
        for _, a in ipairs(B.ARMOR) do self.armor:SetOn(a.key, f.armor[a.key]) end
        self.chance:Select(f.minChance)
        -- Spec: from your talents, or one you pick (a tool option); with goals, the Goal button.
        local Sm = Sim()
        local model = Sm and Sm.ModelFor(PlayerClass())
        local specs = { { key = "", label = "From talents" } }
        if model and model.specs then
            local keys = {}
            for k in pairs(model.specs) do keys[#keys + 1] = k end
            table.sort(keys)
            for _, k in ipairs(keys) do specs[#specs + 1] = { key = k, label = model.specs[k] } end
        end
        local sig = #specs .. tostring(model)
        local bisSpec = Opt("bisSpec") or ""
        if Goals then bisSpec = Goals.ButtonText() .. "|" .. Goals.PlayedLabel() end
        -- "n left out: chance unknown", from the candidates once they are
        -- built (in the background; the overlay fills itself again then).
        local level = PlayerLevel()
        local cv
        if f.minChance > 0 and level then
            cv = B.CandidatesSoon("filter", f, level, B.CanDualWield({ class = PlayerClass(), level = level }), false, function()
                if self:IsShown() then self:Fill() end
            end)
        end
        -- A page redraw with nothing changed leaves the overlay as it is.
        local fillSig = B.FilterSig(f) .. "|" .. sig .. "|" .. bisSpec .. "|" .. tostring(cv and cv.key)
        if self.fillSig == fillSig then return end
        self.fillSig = fillSig
        if self.goal then
            if self.goal.goalText ~= bisSpec then   -- set only when it changed (measured on every set)
                self.goal.goalText = bisSpec
                self.goal:SetLabel(Goals.ButtonText():gsub("^For: ", "") .. Muted("  \194\183  played as "
                    .. Goals.PlayedLabel()) .. "  " .. Style.Arrow("down"))
            end
        elseif self.specSig ~= sig then
            if self.spec then self.spec:Hide() end
            self.spec = Style.Chips(self.specHolder, specs, function(key)
                Opt("bisSpec", key ~= "" and key or nil)
                if Sm and Sm.Invalidate then Sm.Invalidate() end
                B.Changed()
            end)
            self.spec:SetPoint("TOPLEFT")
            self.specSig = sig
        end
        if self.spec then self.spec:Select(bisSpec) end
        local n = cv and cv.unknown
        if f.minChance > 0 and not cv then
            self.unknown:SetText(Muted("Counting items of unknown chance..."))
            self.showUnknown:SetLabel(f.unknown and "Leave them out" or "Show them")
            self.showUnknown:SetEnabled(true)
        elseif f.minChance > 0 then
            self.unknown:SetText((n and n > 0) and (Plural(n, "item") .. " left out: chance unknown" .. (f.unknown and Muted("  (shown: counted as passing)") or ""))
                or Muted("Items of unknown chance: " .. (f.unknown and "counted as passing" or "left out")))
            self.showUnknown:SetLabel(f.unknown and "Leave them out" or "Show them")
            self.showUnknown:SetEnabled(true)
        else
            self.unknown:SetText(Muted("Any chance: items of unknown chance are in."))
            self.showUnknown:SetEnabled(false, "only with a minimum chance")
        end
    end
    return c
end

-- The slot picker's rows for a slot: { key, rows = { { id, norm, pct,
-- text, gain, from } } } with each row's gain worked out once (a memo,
-- built in steps inside a job); typing in its search only filters these.
local function GainsKey()
    local lt = L()
    return tostring(lt and lt.GainKey and lt.GainKey() or "") .. "|" .. tostring(B.Fingerprint()) .. "|" .. Data.Key({ "lootSim" })
end
local function PickKey(slot, f, level, canDW, higher)
    return CandKey(level, f, canDW, higher) .. "|" .. tostring(slot) .. "|" .. GainsKey()
end

function B.PickRows(slot, f, level, canDW, higher)
    local key = PickKey(slot, f, level, canDW, higher)
    local function Build()
        local cv = B.CandidatesFor("pick", f, level, canDW, higher)
        local byId = {}
        for i, r in ipairs(B.Pool(level)) do
            byId[r.id] = r
            if i % 200 == 0 then Data.Step() end
        end
        local rows = {}
        for _, id in ipairs(cv.cands[slot] or {}) do
            local info = ItemInfo(id)
            local name = info and info.name or ("item " .. id)
            local pct, _, _, g = B.Gain(id, slot)
            local rec = byId[id]
            local from = {}
            for kind in pairs(rec and rec.kinds or {}) do from[#from + 1] = kind end
            table.sort(from)
            rows[#rows + 1] = { id = id, norm = Norm(name), pct = pct, text = B.ItemText(id, true),
                gain = pct and (GainFmt(g)) or Unknown("?"), from = Muted(table.concat(from, ", ")) }
            Data.Step()
        end
        return { key = key, rows = rows }
    end
    if B.poolOverride then return Build() end
    return Data.Memo("lootbis:pick", key, Build)
end

-- The rows when built for this key, else nil and a background build starts.
function B.PickSoon(slot, f, level, canDW, higher, landed)
    if B.poolOverride or not (Data.Clock and Data.Clock()) then return B.PickRows(slot, f, level, canDW, higher) end
    local v = Data.Peek("lootbis:pick")
    if type(v) == "table" and v.key == PickKey(slot, f, level, canDW, higher) then return v end
    Data.Background("job:lootbis:pick", function() B.PickRows(slot, f, level, canDW, higher) end, nil, { done = landed })
    return nil
end

-- A picker row drawn when it scrolls into view (its icon asks the client).
local function PickRow(r)
    return { itemId = r.id, text = r.text, icon = ItemIcon(r.id), cols = { r.gain, r.from } }
end

-- The slot picker: candidates for a slot with their gain, search, armor
-- chips, None, Higher levels.
local SEARCH_WAIT = 0.15   -- s after the last key press before the list filters
local function BuildPicker(v)
    local c = Overlay(v, "Pick")
    c:SetSize(356, 360)
    if c.SetFrameStrata then c:SetFrameStrata("DIALOG") end
    local p = c.content
    c.search = Style.SearchBox(p, function(text)
        c.find = text
        c.typed = (c.typed or 0) + 1
        local mine = c.typed
        if C_Timer and C_Timer.After then
            ns.After(SEARCH_WAIT, function() if mine == c.typed and c:IsShown() then c:Fill() end end)
        else
            c:Fill()
        end
    end, "Search this slot")
    c.search:SetPoint("TOPLEFT", 4, -4)
    c.search:SetWidth(170)
    c.none = Style.Button(p, "None", 60, function()
        B.SetSlot(B.CurrentSet(), c.slot, nil)
        c:Hide()
    end, "Leaves the slot empty in this set.", { small = true })
    c.none:SetPoint("LEFT", c.search, "RIGHT", 6, 0)
    c.higher = Style.Switch(p, function(on) c.higherOn = on c:Fill() end, { "Higher levels", "Adds gear up to 10 levels above yours." })
    c.higher:SetPoint("LEFT", c.none, "RIGHT", 10, 0)
    c.higherText = Style.Text(p, "meta")
    c.higherText:SetPoint("LEFT", c.higher, "RIGHT", 4, 0)
    c.higherText:SetText("Higher levels")
    c.armor = Style.Chips(p, B.ARMOR, function() c:Fill() end)
    c.armor:SetPoint("TOPLEFT", 4, -30)
    local holder = CreateFrame("Frame", nil, p)
    holder:SetPoint("TOPLEFT", 0, -56)
    holder:SetPoint("BOTTOMRIGHT")
    c.list = Style.List(holder, { colWidths = { 70, 90 }, columns = { name = "Item", "Gain", "From" },
        itemKey = function(item) return item.itemId end,
        onClick = function(item)
            if not item.itemId then return end
            if sub == "planner" then
                B.SetSlot(B.CurrentSet(), c.slot, item.itemId)
            else
                local U = LUI()
                if U and U.ShowItem then U.ShowItem(item.itemId) end
            end
            c:Hide()
        end,
        menu = function(item, row) return item.itemId and L() and L().ItemMenu and L().ItemMenu(row, item.itemId) or nil end })
    function c:Open(slot)
        self.slot = slot
        -- Beside the slot it belongs to: right of a left-hand slot, left of a right-hand one, above a weapon.
        local cell = v.cells[slot]
        self:ClearAllPoints()
        if cell and cell.align == "RIGHT" then self:SetPoint("TOPRIGHT", cell, "TOPLEFT", -8, 0)
        elseif cell and cell.index then self:SetPoint("BOTTOMLEFT", cell, "TOPLEFT", 0, 8)
        elseif cell then self:SetPoint("TOPLEFT", cell, "TOPRIGHT", 8, 0)
        else self:SetPoint("CENTER", v, "CENTER", 0, 0) end
        local h = v.body and v.body:GetHeight() or 360
        self:SetHeight(math.min(360, math.max(240, h)))
        self.title:SetText((B.SLOTS[slot] and B.SLOTS[slot].label) or "Pick")
        self.find = ""
        self.fillSig = nil
        self.search:SetText("")
        local f = B.Filter()
        for _, a in ipairs(B.ARMOR) do self.armor:SetOn(a.key, f.armor[a.key]) end
        self.none:SetEnabled(slot ~= 16 and not (slot == 18 and PlayerClass() == "HUNTER"), "a set needs this weapon")
        self:Show()
        self:Fill()
    end
    function c:Fill()
        if not self.slot then return end
        self.title:SetText(B.SLOTS[self.slot].label)
        self.sub:SetText("for " .. B.SetLabel(B.CurrentSet()))
        local level = PlayerLevel()
        if not level then
            self.fillSig = nil
            self.list:SetItems({ { text = Unknown("?") .. Muted("  your level is hidden by the game") } })
            return
        end
        local f = B.Filter()
        for _, a in ipairs(B.ARMOR) do f.armor[a.key] = self.armor:IsOn(a.key) end
        f.minChance, f.unknown = 0, true
        local canDW = B.CanDualWield({ class = PlayerClass(), level = level })
        local slot = self.slot
        local data = B.PickSoon(slot, f, level, canDW, self.higherOn, function()
            if self:IsShown() and self.slot == slot then self:Fill() end
        end)
        if not data then
            self.fillSig = nil
            self.list:SetItems({ { text = Muted("Rating gear for this slot...") } })
            return
        end
        -- A page redraw with nothing new keeps the list as it is.
        local find = Norm(self.find)
        local sig = data.key .. "|" .. find .. "|" .. tostring(B.poolOverride)
        if self.fillSig == sig then return end
        self.fillSig = sig
        local rows = {}
        for _, r in ipairs(data.rows) do
            if find == "" or r.norm:find(find, 1, true) then
                rows[#rows + 1] = Data.Row(PickRow, r, { itemId = r.id, sort = { [1] = r.pct or -1e9 } })
            end
        end
        if #rows == 0 then rows[1] = { text = Muted("Nothing for this slot with these filters.") } end
        self.list:SetItems(rows)
    end
    return c
end

-- The planned talents of a set: click a talent for one more rank,
-- right-click for one less; a build string to copy or paste.
local function BuildTalents(v)
    local c = Overlay(v, "Planned talents")
    c:SetPoint("TOPLEFT", v.center, "TOPLEFT", 0, 0)
    c:SetPoint("BOTTOMRIGHT", v.center, "BOTTOMRIGHT", 0, 0)
    local p = c.content
    c.live = Style.Button(p, "Use live talents", 120, function()
        B.SetSetTalents(c.set, nil)
        c:Fill()
    end, "This set uses the talents you have now.", { small = true })
    c.live:SetPoint("TOPLEFT", 4, -4)
    c.fromLive = Style.Button(p, "Start from mine", 120, function()
        local setup = B.Setup()
        B.SetSetTalents(c.set, setup and setup.talents or {})
        c:Fill()
    end, "Copies the talents you have now into this set's plan.", { small = true })
    c.fromLive:SetPoint("LEFT", c.live, "RIGHT", 6, 0)
    c.export = Style.Button(p, "Copy build", 90, function()
        local s = B.TalentString(PlayerClass(), B.SetTalents(c.set) or {})
        if s and ns.Utils then ns.Utils.Copy(s, "talent build") end
    end, "This set's planned talents as a short text (ours), ready to copy.", { small = true })
    c.export:SetPoint("LEFT", c.fromLive, "RIGHT", 6, 0)
    c.box = Style.SearchBox(p, function() end, "Paste a build (t1.<class>.<digits>)")
    c.box:SetPoint("TOPLEFT", 4, -30)
    c.box:SetWidth(240)
    c.import = Style.Button(p, "Import", 70, function()
        local ranks, why = B.ParseTalents(c.box:GetText())
        if not ranks then c.msg:SetText(HEX.bad .. tostring(why) .. "|r") return end
        B.SetSetTalents(c.set, ranks)
        c.box:SetText("")
        c.msg:SetText(Muted("imported"))
        c:Fill()
    end, "Reads a build string made by Copy build.", { small = true })
    c.import:SetPoint("LEFT", c.box, "RIGHT", 6, 0)
    c.msg = Style.Text(p, "meta")
    c.msg:SetPoint("LEFT", c.import, "RIGHT", 8, 0)
    c.msg:SetPoint("RIGHT", -4, 0)
    local holder = CreateFrame("Frame", nil, p)
    holder:SetPoint("TOPLEFT", 0, -56)
    holder:SetPoint("BOTTOMRIGHT")
    c.list = Style.List(holder, { colWidths = { 60 }, columns = { name = "Talent (click +1, right-click -1)", "Rank" },
        itemKey = function(item) return item.key end,
        onClick = function(item, button)
            if not item.key then return end
            local ranks = B.SetTalents(c.set) or {}
            local r = (ranks[item.key] or 0) + (button == "RightButton" and -1 or 1)
            ranks[item.key] = max(0, min(item.max or 5, r))
            B.SetSetTalents(c.set, ranks)
            c:Fill()
        end })
    function c:Open(set)
        self.set = set
        self.msg:SetText("")
        self:Show()
        self:Fill()
    end
    function c:Fill()
        local ranks = B.SetTalents(self.set)
        self.title:SetText("Planned talents")
        self.sub:SetText(B.SetLabel(self.set) .. "  ·  " .. (ranks and (B.TalentPoints(ranks) .. " points") or "your live talents"))
        local rows = {}
        for _, t in ipairs(B.Talents(PlayerClass())) do
            local r = ranks and ranks[t.key] or 0
            rows[#rows + 1] = { key = t.key, max = t.max, text = (r > 0 and White(t.name) or Muted(t.name)) .. (t.client and "" or Muted("  (sim)")),
                cols = { r .. "/" .. t.max } }
        end
        if #rows == 0 then rows[1] = { text = Muted("No talent table for your class.") } end
        self.list:SetItems(rows)
    end
    return c
end

---------------------------------------------------------------------------
-- Your gear: DPS, abilities, stat priority, inputs, options, export
---------------------------------------------------------------------------
local function MakeLine(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.label = Style.Text(f, "meta")
    f.label:SetPoint("TOPLEFT", 4, -1)
    f.label:SetPoint("RIGHT", -4, 0)
    f.value = Style.Text(f, "body")
    if f.value.SetWordWrap then f.value:SetWordWrap(true) end
    f.value:SetJustifyV("TOP")
    f.value:SetPoint("TOPLEFT", f.label, "BOTTOMLEFT", 0, -2)
    f.value:SetPoint("RIGHT", -4, 0)
    return f
end

-- A heading in the 262 panel: the label alone, its side text as a muted note under it.
local function Head(s, title, side)
    local U = LUI()
    U.Title(s, title)
    if side and side ~= "" then U.Note(s, Muted(side)) end
end

-- Chips wrapped into rows of the given width; returns the height they take.
local function WrapChips(chips, width)
    local x, y = 0, 0
    for _, b in ipairs(chips.chips) do
        local w = b:GetWidth() or 40
        if x > 0 and x + w > width then x, y = 0, y + 24 end
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", x, -y)
        x = x + w + 4
    end
    chips:SetWidth(math.max(1, width))
    chips:SetHeight(y + 20)
    return y + 20
end

local function Line(s, label, value)
    local f = s:Take("bline", MakeLine)
    f.label:SetText(Muted(label))
    f.value:SetText(value or "")
    f.value:SetWidth(math.max(40, s.w - 8))
    s:Put(f, 13 + 2 + math.max(14, f.value:GetStringHeight() or 14) + 5)
    return f
end

local function MakeShare(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.label = Style.Text(f, "body")
    f.label:SetPoint("LEFT", 4, 0)
    f.label:SetWidth(110)
    f.value = Style.Text(f, "meta", "RIGHT")
    f.value:SetPoint("RIGHT", -4, 0)
    f.value:SetWidth(40)
    f.meter = Style.Meter(f, 6)
    f.meter:SetPoint("LEFT", f.label, "RIGHT", 6, 0)
    f.meter:SetPoint("RIGHT", f.value, "LEFT", -6, 0)
    return f
end

-- Two lines in the panel: rank and stat, the sim's value under them; your own number (box) and its tag at the right.
local function MakeWeight(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.tag = Style.Text(f, "meta", "RIGHT")
    f.tag:SetPoint("RIGHT", -4, 0)
    f.tag:SetWidth(40)
    f.box = Style.SearchBox(f, function(text)
        if f.filling or not f.stat then return end
        B.SetWeight(f.stat, tonumber(text))
    end, "yours")
    f.box:SetWidth(54)
    f.box:SetPoint("RIGHT", f.tag, "LEFT", -4, 0)
    f.rank = Style.Text(f, "meta")
    f.rank:SetPoint("TOPLEFT", 4, -2)
    f.rank:SetWidth(18)
    f.label = Style.Text(f, "body")
    -- The rank on the stat's line (tops aligned), the figures under it.
    f.label:SetPoint("TOPLEFT", f.rank, "TOPRIGHT", 2, 1)
    f.label:SetPoint("RIGHT", f.box, "LEFT", -6, 0)
    f.value = Style.Text(f, "meta")
    f.value:SetPoint("TOPLEFT", f.label, "BOTTOMLEFT", 0, -2)
    f.value:SetPoint("RIGHT", f.box, "LEFT", -6, 0)
    return f
end

-- A label over its chips; the chips wrap to the width given (PutChipRow).
local function MakeChipRow(defs, onPick)
    return function(parent)
        local f = CreateFrame("Frame", nil, parent)
        f.label = Style.Text(f, "meta")
        f.label:SetPoint("TOPLEFT", 4, -1)
        f.label:SetPoint("RIGHT", -4, 0)
        f.chips = Style.Chips(f, defs, onPick)
        f.chips:SetPoint("TOPLEFT", 4, -16)
        return f
    end
end

local function PutChipRow(s, f)
    local h = WrapChips(f.chips, s.w - 8)
    s:Put(f, ((f.label:GetText() or "") ~= "" and 16 or 0) + h + 6)
    if (f.label:GetText() or "") == "" then
        f.chips:ClearAllPoints()
        f.chips:SetPoint("TOPLEFT", 4, 0)
    else
        f.chips:ClearAllPoints()
        f.chips:SetPoint("TOPLEFT", 4, -16)
    end
end

-- The player's own weights (loot.opts.weights = { [stat] = DPS per point }):
-- labelled "yours" wherever they are shown.
function B.Overrides()
    local w = Opt("weights")
    return type(w) == "table" and w or {}
end
function B.SetWeight(stat, value)
    local w = {}
    for k, v in pairs(B.Overrides()) do w[k] = v end
    w[stat] = Num(value)
    Opt("weights", w)
end

local STAT_NAMES = { ap = "Attack power", rap = "Ranged attack power", str = "Strength", agi = "Agility", sta = "Stamina", int = "Intellect",
    spi = "Spirit", crit = "Crit %", hit = "Hit %", sp = "Spell power", scrit = "Spell crit %", shit = "Spell hit %", haste = "Haste %",
    skill = "Weapon skill", mp5 = "Mana per 5 s", mana = "Mana", dps = "Weapon DPS" }
B.STAT_NAMES = STAT_NAMES

-- The item Your gear compares with what you wear ("Simulate this item" in
-- any item menu): this session only.
local compared
function B.Compared() return compared end
function B.Compare(id, open)
    compared = tonumber(id)
    if open ~= false and compared then B.Open("gear") end
    RefreshPage()
end

-- The game's own damage meter (the 12.x engine): your DPS of the last
-- fight, read out of combat only, and only when the value is a readable
-- number (not secret). The calls and fields are [VERIFY on Forever]: the
-- probe prints what the client has. nil + why ("combat", "none", "secret",
-- "unreadable") otherwise; the player can then type a measured DPS.
function B.MeterDps()
    if InCombat() then return nil, "combat" end
    local DM = C_DamageMeter
    if type(DM) ~= "table" or type(DM.GetCombatSessionFromType) ~= "function" then return nil, "none" end
    local E = type(Enum) == "table" and Enum or {}
    local sessionType = E.DamageMeterSessionType and (E.DamageMeterSessionType.Current or E.DamageMeterSessionType.Last) or 1
    local meterType = E.DamageMeterType and E.DamageMeterType.DamageDone or 0
    local ok, session = pcall(DM.GetCombatSessionFromType, sessionType, meterType)
    if not ok or S.IsSecret(session) or type(session) ~= "table" then return nil, "unreadable" end
    local list = session.combatSources
    if S.IsSecret(list) or type(list) ~= "table" then return nil, "unreadable" end
    for _, src in ipairs(list) do
        if type(src) == "table" and S.Value(src.isLocalPlayer) == true then
            local dps = S.Value(src.amountPerSecond)
            if type(dps) == "number" and dps == dps and dps > 0 then return dps end
            return nil, "secret"
        end
    end
    return nil, "unreadable"
end

local function MakeCompare(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.label = Style.Text(f, "body")
    f.label:SetPoint("TOPLEFT", 4, -2)
    f.label:SetPoint("RIGHT", -70, 0)
    f.value = Style.Text(f, "meta")
    if f.value.SetWordWrap then f.value:SetWordWrap(true) end
    f.value:SetJustifyV("TOP")
    f.value:SetPoint("TOPLEFT", f.label, "BOTTOMLEFT", 0, -3)
    f.value:SetPoint("RIGHT", -4, 0)
    f.clear = Style.Button(f, "Clear", 60, function() B.Compare(nil, false) end, "Stops comparing this item.", { small = true })
    f.clear:SetPoint("TOPRIGHT", -4, -2)
    return f
end

local function MakeMeasure(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.label = Style.Text(f, "meta")
    f.label:SetPoint("TOPLEFT", 4, -1)
    f.label:SetText(Muted("Your measured DPS"))
    f.box = Style.SearchBox(f, function() end, "e.g. 480")
    f.box:SetWidth(80)
    f.box:SetPoint("TOPLEFT", 4, -16)
    f.save = Style.Button(f, "Save", 60, function()
        local dps = tonumber((f.box:GetText() or ""):match("^%s*([%d%.]+)%s*$"))
        local lt = L()
        if not (dps and dps > 0) then
            ns.Print("type the DPS a meter showed you for a fight on a target dummy (a number).")
            return
        end
        local ok, why = lt and lt.AddCheck and lt.AddCheck(f.sim, dps, "typed")
        if not ok then ns.Print("not saved: " .. (why == "run" and "simulate your gear first" or tostring(why)) .. ".") return end
        f.box:SetText("")
        RefreshPage()
    end, { "Save", "Keeps this comparison of your measured DPS with the simulation (the last " .. 20 .. " are kept)." }, { small = true })
    f.save:SetPoint("LEFT", f.box, "RIGHT", 6, 0)
    f.meter = Style.Button(f, "", 200, function()
        local dps = B.MeterDps()
        local lt = L()
        if dps and lt and lt.AddCheck and lt.AddCheck(f.sim, dps, "meter") then RefreshPage() end
    end, { "Compare with your last fight", "Your DPS from the game's own damage meter (out of combat), against the simulation." },
        { small = true })
    f.meter:SetPoint("TOPLEFT", 4, -42)
    return f
end

local inputsCache = {}
local function CurrentSetupCached()
    local fp = B.Fingerprint()
    if fp and inputsCache.fp == fp and inputsCache.setup then return inputsCache.setup end
    local setup, why = B.Setup()
    inputsCache.fp, inputsCache.setup, inputsCache.why = fp, setup, why
    return setup, why
end

local function FillGear(v)
    local s = v.scroll
    local U = LUI()
    s:Begin()
    local Sm = Sim()
    local setup, why = CurrentSetupCached()
    if not setup then why = inputsCache.why or why end
    local fp, mv = B.Fingerprint()
    local run = Sm and fp and Sm.LastRun(fp, mv)
    local live = gearRun and gearRun.fp == fp and gearRun or nil
    -- Damage.
    Head(s, "Your damage", setup and (SpecLabel(setup) .. " " .. ClassName() .. "  ·  level " .. tostring(setup.level)) or nil)
    local st = Sm and Sm.State() or {}
    if st.running and not search then
        Line(s, "Simulating", (st.paused and Unknown("paused (combat)") or string.format("%d%%", floor((st.progress or 0) * 100))))
    end
    if not setup then
        U.Note(s, Unknown("?") .. Muted("  can't simulate you now: " .. B.Why(why) .. "."))
    elseif run and run.dps then
        local lt = L()
        local rough, off = false, nil
        if lt and lt.ModelRough then rough, off = lt.ModelRough() end
        Line(s, "DPS", White(string.format("%.1f", run.dps)) .. Muted(string.format("  ± %.1f  ·  %d fights", run.err or 0, run.fights or 0))
            .. (run.old and ("  " .. Style.TagText("old model", "threshold")) or "")
            .. (rough and ("  " .. Style.TagText("rough", "threshold") .. Muted(string.format("  your measured DPS differs by %.0f%%", off or 0))) or ""))
        Line(s, "Buffs", Sm.PresetLabel and Sm.PresetLabel(setup) or B.PresetLabel(run.preset))
        if setup.ambiguous then Line(s, "Spec", Unknown("which spec?") .. Muted("  pick one in the Sheet's filter")) end
        if setup.model.damageOnly and setup.model.damageOnly[setup.spec] then Line(s, "Note", Muted("damage only (this spec's healing or threat is not simulated)")) end
        for _, note in ipairs((live and live.notes) or {}) do Line(s, "Note", Muted(note)) end
    else
        Line(s, "DPS", Unknown("?") .. Muted("  not simulated yet: Simulate"))
    end
    -- Simulate, Stop and Export are the toolbar's (one of each on the page).
    s:Gap(8)
    -- The item "Simulate this item" asked for, against what you wear.
    local lt = L()
    if compared and lt and lt.Gain then
        Head(s, "Compared item", "Simulate this item: against what you wear")
        local f = s:Take("bcompare", MakeCompare)
        f.label:SetText(B.ItemText(compared))
        local g, gwhy = lt.Gain(compared)
        local state = lt.GainQueued and lt.GainQueued(compared)
        local text = lt.GainLong(g, gwhy)
        if state == "running" then
            text = Muted("Simulating it now...  ") .. text
        elseif state == "queued" then
            text = Muted("queued: simulated after the runs before it  ") .. text
        end
        f.value:SetText((text:gsub("\n", "  ·  ")))
        f.value:SetWidth(math.max(40, s.w - 8))
        f:Show()
        s:Put(f, 22 + math.max(13, f.value:GetStringHeight() or 13) + 4)
        s:Gap(8)
    end
    -- Your measured DPS against the simulation (the game's meter when it is
    -- readable out of combat, else typed).
    if setup and run and run.dps then
        Head(s, "Check against your own DPS", "a dummy fight: same target level and length")
        local f = s:Take("bmeasure", MakeMeasure)
        f.sim = run.dps
        local meter = B.MeterDps()
        f.meter:SetShown(meter ~= nil)
        if meter then f.meter:SetLabel(string.format("Compare with your last fight (%.0f)", meter)) end
        s:Put(f, meter and 66 or 42)
        local list = lt and lt.Checks and lt.Checks() or {}
        local lastCheck = list[#list]
        if lastCheck then
            Line(s, "Last check", string.format("simulated %.0f  ·  measured %.0f  ·  %.0f%% off", lastCheck.sim, lastCheck.measured, lastCheck.off)
                .. Muted("  (" .. (lastCheck.source == "meter" and "the game's meter" or "typed") .. ")"))
        end
        U.Note(s, Muted(ns.NAME .. " doesn't read other addons' meters. If your last two checks miss by more than 10%, results are marked rough."))
        s:Gap(8)
    end
    -- Abilities.
    if run and next(run.shares) then
        Head(s, "Abilities", "share of your damage")
        local rows = {}
        for k, v in pairs(run.shares) do rows[#rows + 1] = { k = k, v = v } end
        table.sort(rows, function(a, b) return a.v > b.v end)
        for i = 1, min(10, #rows) do
            local f = s:Take("bshare", MakeShare)
            local spell = setup and setup.spells and setup.spells[rows[i].k]
            local name = spell and spell.id and SpellName(spell.id) or rows[i].k
            f.label:SetText(name)
            f.meter:SetValue(rows[i].v, 1, "accent")
            f.value:SetText(string.format("%.1f%%", rows[i].v * 100))
            s:Put(f, 18)
        end
        if run.miss then
            Line(s, "Misses · dodges · crits", string.format("%.1f%% · %.1f%% · %.1f%%", run.miss * 100, (run.dodge or 0) * 100, (run.crit or 0) * 100))
        end
        s:Gap(8)
    end
    -- Stat priority: the sim's weights, your own over them.
    local weights = Sm and fp and Sm.Weights(fp, mv)
    Head(s, "Stat priority", weights and "DPS per point, from your own sim" or nil)
    if weights and next(weights.stats) then
        local over = B.Overrides()
        local rows = {}
        for stat, w in pairs(weights.stats) do rows[#rows + 1] = { stat = stat, w = Num(over[stat]) or w.w or 0, err = w.err, sim = w.w } end
        table.sort(rows, function(a, b) return a.w > b.w end)
        for i, r in ipairs(rows) do
            local f = s:Take("bweight", MakeWeight)
            f.stat = r.stat
            f.rank:SetText(Muted(i .. "."))
            f.label:SetText(STAT_NAMES[r.stat] or r.stat)
            f.value:SetText(string.format("%.3f", r.sim or 0) .. Muted(string.format(" ± %.3f", r.err or 0)))
            f.filling = true
            f.box:SetText(Num(over[r.stat]) and tostring(over[r.stat]) or "")
            f.filling = nil
            f.tag:SetText(Num(over[r.stat]) and Style.TagText("yours", "accent") or "")
            s:Put(f, 32)
        end
        U.Note(s, Muted("Type your own number to override one (labelled \"yours\"); empty = the sim's."))
    else
        U.Note(s, Muted("Simulate to get your stat weights (they come with every run of your gear)."))
    end
    s:Gap(8)
    -- What the sim read.
    Head(s, "Inputs", "what the simulator read from the game")
    if setup then
        local stx = setup.stats
        local function V(k, fmt)
            if setup.sources and setup.sources[k] == "unknown" then return Unknown("?") end
            local x = stx[k]
            return Num(x) and string.format(fmt or "%.0f", x) or Unknown("?")
        end
        Line(s, "Strength · Agility · Stamina", V("str") .. " · " .. V("agi") .. " · " .. V("sta"))
        Line(s, "Intellect · Spirit", V("int") .. " · " .. V("spi"))
        Line(s, "Attack power · ranged", V("ap") .. " · " .. V("rap"))
        Line(s, "Crit · hit", V("crit", "%.2f%%") .. " · " .. V("hit", "%.1f%%"))
        Line(s, "Spell power · crit · hit", V("sp") .. " · " .. V("scrit", "%.2f%%") .. " · " .. V("shit", "%.1f%%"))
        if stx.mana then Line(s, "Mana", V("mana")) end
        local function W(w, label)
            if not w then return end
            Line(s, label, string.format("%d-%d, %.2f s", w.min or 0, w.max or 0, w.speed or 0) .. Muted("  " .. tostring(w.source or "")))
        end
        W(setup.mh, "Main hand")
        W(setup.oh, "Off hand")
        Line(s, "Weapon skill", tostring(setup.skill and setup.skill.mh or "?") .. Muted("  " .. tostring(setup.sources and setup.sources.skill or "")))
        local tg = setup.target or {}
        Line(s, "Target", "level " .. tostring(tg.level) .. ", armor " .. tostring(tg.armor) .. ", " .. (tg.front and "from the front" or "from behind"))
    else
        U.Note(s, Unknown("?") .. Muted("  " .. B.Why(why)))
    end
    s:Gap(8)
    -- Options (tool options, kept with the page).
    Head(s, "Options", "every run of this page uses them")
    local target = s:Take("bopt-target", MakeChipRow({ { key = 0, label = "Your level" }, { key = 1, label = "+1" }, { key = 2, label = "+2" },
        { key = 3, label = "+3 (boss)" } }, function(key) Opt("simTarget", key) B.Changed() end))
    target.label:SetText("Target level")
    target.chips:Select(Num(Opt("simTarget")) or 0)
    PutChipRow(s, target)
    local lengths = {}
    for _, l in ipairs(B.LENGTHS) do lengths[#lengths + 1] = { key = l, label = (l / 60) .. " min" } end
    local len = s:Take("bopt-length", MakeChipRow(lengths, function(key) Opt("simLength", key) B.Changed() end))
    len.label:SetText("Fight length")
    len.chips:Select(Num(Opt("simLength")) or 180)
    PutChipRow(s, len)
    local front = s:Take("bopt-front", MakeChipRow({ { key = "behind", label = "Behind" }, { key = "front", label = "Front" } },
        function(key) Opt("simFront", key == "front") B.Changed() end))
    front.label:SetText("You attack from")
    front.chips:Select(Opt("simFront") and "front" or "behind")
    PutChipRow(s, front)
    local presets = {}
    for _, p in ipairs(B.PRESETS) do presets[#presets + 1] = { key = p.key, label = p.label } end
    local buffs = s:Take("bopt-buffs", MakeChipRow(presets, function(key)
        local cur = Opt("simBuffs")
        local on = type(cur) == "table" and cur.on or {}
        Opt("simBuffs", { preset = key, on = on })
        if Sm and Sm.Invalidate then Sm.Invalidate() end
        B.Changed()
    end))
    buffs.label:SetText("Buffs")
    local cur = Opt("simBuffs")
    local preset = type(cur) == "table" and cur.preset or "none"
    buffs.chips:Select(preset)
    PutChipRow(s, buffs)
    if preset == "custom" and Sm and Sm.Buffs and Sm.Buffs.Switches then
        local on = type(cur) == "table" and type(cur.on) == "table" and cur.on or {}
        local list = Sm.Buffs.Switches()
        local defs = {}
        for _, sw in ipairs(list) do
            if sw.available ~= false then defs[#defs + 1] = { key = sw.key, label = sw.label } end
        end
        -- Four switches a part (each part's chips wrap to the panel).
        for i = 1, #defs, 4 do
            local part = {}
            for j = i, min(#defs, i + 3) do part[#part + 1] = defs[j] end
            local row = s:Take("bopt-custom" .. i, MakeChipRow(part, function(key, onNow)
                local now = Opt("simBuffs")
                local t = {}
                for k, x in pairs(type(now) == "table" and type(now.on) == "table" and now.on or {}) do t[k] = x end
                t[key] = onNow and true or nil
                Opt("simBuffs", { preset = "custom", on = t })
                if Sm.Invalidate then Sm.Invalidate() end
                B.Changed()
            end))
            row.label:SetText(i == 1 and "Custom" or "")
            for _, d in ipairs(part) do row.chips:SetOn(d.key, on[d.key] and true or false) end
            PutChipRow(s, row)
        end
    end
    U.Note(s, Muted("Results name the buffs they used. Speed: Settings › Loot › Simulator."))
    s:End()
end

---------------------------------------------------------------------------
-- Planner: set compare and its talents line
---------------------------------------------------------------------------
-- Does a rule's end flip a slot of the search's result (its total then partly unknown: "±?")?
-- No table made (the Sheet and the Planner draw with or without a result).
function B.TotalFlip(res)
    if type(res) ~= "table" or type(res.slots) ~= "table" then return nil end
    for _, e in pairs(res.slots) do if type(e) == "table" and e.flip then return true end end
    return nil
end

local function CompareRows()
    local rows = {}
    local Sm = Sim()
    local fp, mv = B.Fingerprint()
    local run = Sm and fp and Sm.LastRun(fp, mv)
    rows[#rows + 1] = { key = "worn", label = "What you wear", dps = run and run.dps, err = run and run.err, pct = run and 0 or nil }
    for _, which in ipairs({ 1, 2, "bis" }) do
        local r = B.SetRun(which)
        local label = B.SetLabel(which)
        local items = B.Items(which)
        local e = { key = tostring(which), which = which, label = label, made = items ~= nil }
        if r then
            e.dps, e.err, e.pct, e.pctErr, e.stale, e.preset = r.dps, r.err, r.pct, r.pctErr, r.stale, r.preset
        elseif which == "bis" then
            local res = B.Result()
            if res and res.total then
                e.pct, e.pctErr, e.dps, e.preset = res.total, res.err, res.dps, res.preset
                e.flip = B.TotalFlip(res)
            end
        end
        rows[#rows + 1] = e
    end
    -- A total a rule's ends can flip is never "best".
    local best
    for _, e in ipairs(rows) do if e.pct and not e.flip and (not best or e.pct > best.pct) then best = e end end
    if best then best.best = true end
    return rows
end
B.CompareRows = CompareRows

local function BuildCompare(v)
    local c = Style.Card(v.center, "Compare sets")
    c.talents = Style.Button(c.content, "Talents", 80, function()
        local which = B.CurrentSet()
        if which == "bis" then return end
        v.EnsureOverlays()
        v.talentsPane:Open(which)
    end, "Planned talents for this set (used only when this set is simulated).", { small = true })
    c.talents:SetPoint("BOTTOMRIGHT", -4, 4)
    c.talentText = Style.Text(c.content, "meta")
    c.talentText:SetPoint("BOTTOMLEFT", 4, 8)
    c.talentText:SetPoint("RIGHT", c.talents, "LEFT", -6, 0)
    -- Why the toolbar's Simulate this set is off, said on the card (a disabled button never stays silent).
    c.why = Style.Text(c.content, "meta")
    c.why:SetPoint("TOPLEFT", 4, -(4 * 17 + 6))
    c.why:SetPoint("RIGHT", -4, 0)
    if c.why.SetWordWrap then c.why:SetWordWrap(true) end
    c.rows = {}
    for i = 1, 4 do
        local r = CreateFrame("Frame", nil, c.content)
        r:SetHeight(16)
        r:SetPoint("TOPLEFT", 2, -(i - 1) * 17 - 2)
        r:SetPoint("TOPRIGHT", -2, -(i - 1) * 17 - 2)
        r.label = Style.Text(r, "body")
        r.label:SetPoint("LEFT", 2, 0)
        r.label:SetWidth(120)
        r.value = Style.Text(r, "body")
        r.value:SetPoint("LEFT", r.label, "RIGHT", 4, 0)
        r.value:SetPoint("RIGHT", -2, 0)
        c.rows[i] = r
    end
    function c:Fill()
        local list = CompareRows()
        for i, r in ipairs(self.rows) do
            local e = list[i]
            r.label:SetText(e.label .. (e.best and ("  " .. Style.TagText("best", "good")) or ""))
            local text
            -- A total a rule's ends flip: muted and "±?", as on the Sheet.
            local tone = e.flip and "muted" or Tone(e.pct)
            local flip = e.flip and " \194\177?" or ""
            if e.dps then
                text = White(string.format("%.1f", e.dps)) .. Muted(string.format(" ± %.1f", e.err or 0))
                if e.key ~= "worn" and e.pct then text = text .. "   " .. Style.ToneHex(tone) .. Pct(e.pct, e.pctErr) .. flip .. "|r" end
            elseif e.pct then
                text = Style.ToneHex(tone) .. Pct(e.pct, e.pctErr) .. flip .. "|r"
            else
                text = Unknown("?") .. Muted(e.made == false and "  not made yet" or "  not simulated")
            end
            if e.stale then text = text .. "  " .. Style.TagText("gear changed", "threshold") end
            if e.preset and e.preset ~= "none" then text = text .. Muted("  · " .. B.PresetLabel(e.preset)) end
            r.value:SetText(text)
        end
        self.why:SetText(v.runWhy and Muted("Simulate this set: " .. v.runWhy .. ".") or "")
        local which = B.CurrentSet()
        if which == "bis" then
            self.talentText:SetText(Muted("Talents: live"))
            self.talents:SetEnabled(false, "Best in Slot uses your live talents")
        else
            local ranks = B.SetTalents(which)
            self.talentText:SetText(Muted("Talents: ") .. (ranks and (B.TalentPoints(ranks) .. " planned") or "live"))
            self.talents:SetEnabled(true)
        end
    end
    return c
end

---------------------------------------------------------------------------
-- Building and filling the view
---------------------------------------------------------------------------
local function ProgressText(st)
    if not st.running then return "" end
    local text = (st.label or "searching") .. string.format("  %d%%", floor((st.progress or 0) * 100))
        .. (st.eta and (" \194\183 " .. Muted(st.eta)) or "")
    if st.paused then text = text .. "  " .. Unknown("paused (combat)") end
    return text
end
B.ProgressText = ProgressText

local function BuildView(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    view = v
    -- Toolbar (28): who is rated, the level, the filter; right: SET picker, the view's one primary button.
    v.toolbar = CreateFrame("Frame", nil, v)
    v.toolbar:SetPoint("TOPLEFT")
    v.toolbar:SetPoint("TOPRIGHT")
    v.toolbar:SetHeight(28)
    v.title = Style.Text(v.toolbar, "hero")
    v.title:SetPoint("LEFT", 0, 0)
    v.sub = Style.Text(v.toolbar, "meta")
    v.sub:SetPoint("BOTTOMLEFT", v.title, "BOTTOMRIGHT", 8, 2)
    v.run = Style.Button(v.toolbar, "Run Best in Slot search", 160, function()
        local Sm = Sim()
        local st = Sm and Sm.State and Sm.State() or {}
        if sub == "gear" and st.running and not search then Sm.Stop()
        elseif sub == "gear" then
            local ok, why = B.SimulateGear()
            if not ok then ns.Print("not simulated: " .. B.Why(why) .. ".") end
        elseif sub == "planner" then B.SimulateSet(B.CurrentSet())
        else B.StartSearch() end
    end, function()
        return search and "Stops the search." or { "Finds the best gear for your level from the places the filter allows: "
            .. "a fast pass by your stat weights, short sims of the top five per slot, full sims of the leaders, the set, "
            .. "then one re-optimization round. Takes a few minutes at smooth speed; you can close the page. Computation only." }
    end, { kind = "primary" })
    v.run.opens = "Sheet: the Best in Slot search; Your gear: one simulation; Planner: the set's simulation (computation only)"
    v.export = Style.Button(v.toolbar, "Export", 70, function() B.Export() end, "Your character and gear as text to copy.", nil)
    v.setLabel = Style.Text(v.toolbar, "label")
    v.setLabel:SetText("SET")
    v.filterBtn = Style.Button(v.toolbar, "", 220, function()
        v.EnsureOverlays()
        if v.filter:IsShown() then v.filter:Hide() else v.filter:Fill() v.filter:Show() end
    end, "The filter: spec to rate, sources, armor, minimum chance.", { small = true })
    v.filterBtn.opens = "the filter panel"
    -- How items are rated (Settings › Loot › Simulator › Rate items by): one
    -- click opens the setting (its one home), this only says which.
    v.rateBy = Style.Button(v, "", 190, function()
        if ns.Options and ns.Options.OpenSection then ns.Options.OpenSection("loot", "Rate items by") end
    end, { "Rate items by", "Gains come from the simulator (each item's own simulation) or from your stat weights. "
        .. "Change it in Settings › Loot › Simulator." }, { small = true })
    v.rateBy:Hide()
    -- The run strip (26, only while a run goes on): SIMULATING, a meter, the step.
    v.strip = CreateFrame("Frame", nil, v)
    v.strip:SetPoint("TOPLEFT", v.toolbar, "BOTTOMLEFT", 0, -8)
    v.strip:SetPoint("TOPRIGHT", v.toolbar, "BOTTOMRIGHT", 0, -8)
    v.strip:SetHeight(26)
    v.strip.bg = Style.Texture(v.strip, "BACKGROUND", COLORS.accent)
    v.strip.bg:SetAlpha(0.08)
    v.strip.bg:SetAllPoints()
    Style.Border(v.strip, COLORS.accent)
    v.strip.label = Style.Text(v.strip, "label")
    v.strip.label:SetTextColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3])
    v.strip.label:SetText("SIMULATING")
    v.strip.label:SetPoint("LEFT", 8, 0)
    v.meter = Style.Meter(v.strip, 5)
    v.meter:SetPoint("LEFT", v.strip.label, "RIGHT", 10, 0)
    v.meter:SetWidth(220)
    v.progress = Style.Text(v.strip, "meta")
    v.progress:SetPoint("LEFT", v.meter, "RIGHT", 10, 0)
    v.progress:SetPoint("RIGHT", -8, 0)
    v.strip:Hide()
    -- The weapons row: bottom of C, 44 high.
    v.weapons = CreateFrame("Frame", nil, v)
    v.weapons:SetPoint("BOTTOMLEFT")
    v.weapons:SetPoint("BOTTOMRIGHT")
    v.weapons:SetHeight(CELL_H)
    v.body = CreateFrame("Frame", nil, v)
    v.body:SetPoint("TOPLEFT", v.toolbar, "BOTTOMLEFT", 0, -8)
    v.body:SetPoint("BOTTOMRIGHT", v.weapons, "TOPRIGHT", 0, 8)
    -- The doll (Sheet and Planner).
    v.doll = CreateFrame("Frame", nil, v.body)
    v.doll:SetAllPoints()
    v.cells = {}
    v.leftCol = CreateFrame("Frame", nil, v.doll)
    v.leftCol:SetPoint("TOPLEFT")
    v.leftCol:SetPoint("BOTTOMLEFT")
    v.leftCol:SetWidth(COL_W)
    v.rightCol = CreateFrame("Frame", nil, v.doll)
    v.rightCol:SetPoint("TOPRIGHT")
    v.rightCol:SetPoint("BOTTOMRIGHT")
    v.rightCol:SetWidth(COL_W)
    for i, slot in ipairs(B.LEFT) do
        local c = MakeCell(v.leftCol, slot, "LEFT")
        c:SetPoint("TOPLEFT", 0, -(i - 1) * (CELL_H + 6))
        c:SetPoint("TOPRIGHT", 0, -(i - 1) * (CELL_H + 6))
        v.cells[slot] = c
    end
    for i, slot in ipairs(B.RIGHT) do
        local c = MakeCell(v.rightCol, slot, "RIGHT")
        c:SetPoint("TOPLEFT", 0, -(i - 1) * (CELL_H + 6))
        c:SetPoint("TOPRIGHT", 0, -(i - 1) * (CELL_H + 6))
        v.cells[slot] = c
    end
    v.center = CreateFrame("Frame", nil, v.doll)
    v.center:SetPoint("TOPLEFT", v.leftCol, "TOPRIGHT", 12, 0)
    v.center:SetPoint("BOTTOMRIGHT", v.rightCol, "BOTTOMLEFT", -12, 0)
    v.centerBg = Style.Texture(v.center, "BACKGROUND", COLORS.well)
    v.centerBg:SetAllPoints()
    Style.Border(v.center, COLORS.line)
    -- One set picker in the toolbar, shared by Sheet and Planner: Best in Slot · Set 1 · Set 2.
    v.sets = Style.Chips(v.toolbar, { { key = "bis", label = "Best in Slot" }, { key = 1, label = "Set 1" }, { key = 2, label = "Set 2" } },
        function(key) B.PickSet(key) end)
    -- Lays the toolbar out for its width: row 1 the heading (left) and the buttons (right) with
    -- the filter between them when all fit; otherwise the filter on a row of its own under the
    -- heading, and the buttons too when the heading leaves them no room. Nothing overlaps.
    function v:LayoutToolbar()
        local W = self.toolbar:GetWidth() or 0
        if W < 100 then W = 900 end
        local function Width(f) return f:IsShown() and (f:GetWidth() or 0) or 0 end
        local function TextW(fs) return (fs:GetText() or "") ~= "" and (fs:GetStringWidth() or 0) or 0 end
        local headW = TextW(self.title) + 8 + TextW(self.sub)
        -- The filter sized to its label.
        if self.filterBtn:IsShown() then
            self.filterBtn:SetWidth(math.floor(TextW(self.filterBtn.label) + 16 + 0.5))
        end
        local filterW = Width(self.filterBtn)
        -- The buttons, right to left: run, export, sets, SET.
        local rightW = Width(self.run)
        if self.export:IsShown() then rightW = rightW + 6 + Width(self.export) end
        if self.sets:IsShown() then rightW = rightW + 8 + Width(self.sets) + 6 + TextW(self.setLabel) end
        local rowY = { 0, -34, -68 }
        local filterRow, buttonsRow = 1, 1
        if headW + (filterW > 0 and (10 + filterW) or 0) + 12 + rightW > W then
            filterRow = filterW > 0 and 2 or 1
            if headW + 12 + rightW > W then buttonsRow = 2 end
            if buttonsRow == 2 and filterW > 0 and filterW + 12 + rightW > W then buttonsRow = 3 end
        end
        local rows = math.max(filterRow, buttonsRow)
        self.toolbar:SetHeight(28 + (rows - 1) * 34)
        self.title:ClearAllPoints()
        self.title:SetPoint("TOPLEFT", self.toolbar, "TOPLEFT", 0, -1)
        self.filterBtn:ClearAllPoints()
        if filterRow == 1 then
            self.filterBtn:SetPoint("LEFT", self.sub, "RIGHT", 10, 0)
        else
            self.filterBtn:SetPoint("TOPLEFT", self.toolbar, "TOPLEFT", 0, rowY[filterRow] - 5)
        end
        self.run:ClearAllPoints()
        self.run:SetPoint("TOPRIGHT", self.toolbar, "TOPRIGHT", 0, rowY[buttonsRow] - 3)
        self.export:ClearAllPoints()
        self.export:SetPoint("RIGHT", self.run, "LEFT", -6, 0)
        self.sets:ClearAllPoints()
        self.sets:SetPoint("RIGHT", self.export:IsShown() and self.export or self.run, "LEFT", -8, 0)
        self.setLabel:ClearAllPoints()
        self.setLabel:SetPoint("RIGHT", self.sets, "LEFT", -6, 0)
        self.toolbarRows = rows
    end
    -- At the model's top: What I wear · +30.5% → · Best in Slot; a meta line under it.
    v.wear = Style.Views(v.center, { { key = "wear", label = "What I wear" }, { key = "set", label = "Best in Slot" } }, function(key)
        Opt("bisWear", key == "wear")
        B.Changed()
    end)
    v.wear:SetPoint("TOP", 0, -10)
    v.total = Style.Text(v.center, "body", "CENTER")
    v.total:SetPoint("TOP", v.wear, "BOTTOM", 0, -4)
    v.found = Style.Text(v.center, "meta", "CENTER")
    v.found:SetPoint("TOP", v.total, "BOTTOM", 0, -8)
    v.found:SetPoint("LEFT", v.center, "LEFT", 6, 0)
    v.found:SetPoint("RIGHT", v.center, "RIGHT", -6, 0)
    if v.found.SetWordWrap then v.found:SetWordWrap(true) end
    -- Weapons: three cells of equal width, 12 apart, each on a raise fill with a line edge.
    for i, slot in ipairs(B.BOTTOM) do
        local c = MakeCell(v.weapons, slot, "LEFT")
        c.bg = Style.Texture(c, "BACKGROUND", COLORS.raise)
        c.bg:SetAllPoints()
        Style.Border(c, COLORS.line)
        v.cells[slot] = c
        c.index = i
    end
    v.weapons:SetScript("OnSizeChanged", function(self, w)
        w = w or self:GetWidth() or 300
        -- A size of 0 (the row not laid out yet, a hidden parent) keeps the last layout: three cells
        -- of no width would all sit at the left edge, on top of each other.
        if w < 60 then return end
        local cw = floor((w - 24) / 3)
        for _, slot in ipairs(B.BOTTOM) do
            local c = v.cells[slot]
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", (c.index - 1) * (cw + 12), 0)
            c:SetWidth(cw)
        end
    end)
    v.weapons:GetScript("OnSizeChanged")(v.weapons, 900)
    v.toolbar:SetScript("OnSizeChanged", function(_, w)
        if w and w ~= v.toolbarW and v.LayoutToolbar then v.toolbarW = w v:LayoutToolbar() end
    end)
    -- The right panel (Your gear, Planner): 262 wide.
    v.panel = CreateFrame("Frame", nil, v.body)
    v.panel:SetPoint("TOPRIGHT")
    v.panel:SetPoint("BOTTOMRIGHT")
    v.panel:SetWidth(262)
    v.compare = BuildCompare(v)
    v.compare:SetParent(v.panel)
    v.compare:SetPoint("TOPLEFT", v.panel, "TOPLEFT", 0, 0)
    v.compare:SetPoint("TOPRIGHT", v.panel, "TOPRIGHT", 0, 0)
    v.compare:SetHeight(Style.M.cardHeader + 118)
    v.model = MakeModel(v.center)
    -- Under the count line, 6 clear (it may wrap to two lines in a narrow model).
    v.model:SetPoint("TOP", v.found, "BOTTOM", 0, -6)
    v.model:SetPoint("LEFT", v.center, "LEFT", 4, 0)
    v.model:SetPoint("RIGHT", v.center, "RIGHT", -4, 0)
    v.model:SetPoint("BOTTOM", v.center, "BOTTOM", 0, 24)
    v.modelNote = Style.Text(v.center, "meta", "CENTER")
    v.modelNote:SetTextColor(COLORS.t4[1], COLORS.t4[2], COLORS.t4[3])
    v.modelNote:SetPoint("BOTTOM", 0, 8)
    -- The three columns: slots | model | slots (Sheet: model 300); with the panel: model 190.
    function v:Columns()
        local withPanel = sub ~= "sheet"
        local W = self.body:GetWidth() or 900
        local H = self.body:GetHeight() or 400
        local modelW = withPanel and 190 or 300
        local panelW = withPanel and 262 or 0
        local gaps = 12 * (withPanel and 3 or 2)
        -- Narrow (the item pane open): the model gives way down to MODEL_MIN so an icon-only
        -- cell still has its 40 square; under CELL_NARROW a cell shows its icon alone.
        local need = 2 * CELL_ICON_ONLY
        if W - modelW - panelW - gaps < need then modelW = math.max(MODEL_MIN, W - panelW - gaps - need) end
        local side = math.max(CELL_ICON_ONLY, floor((W - modelW - panelW - gaps) / 2))
        for _, c in pairs(self.cells) do
            if not c.index then c:SetCompact(side < CELL_NARROW) end
        end
        self.leftCol:SetWidth(side)
        self.rightCol:ClearAllPoints()
        self.rightCol:SetPoint("TOPLEFT", self.leftCol, "TOPRIGHT", 12 + modelW + 12, 0)
        self.rightCol:SetPoint("BOTTOMLEFT", self.leftCol, "BOTTOMRIGHT", 12 + modelW + 12, 0)
        self.rightCol:SetWidth(side)
        self.panel:SetShown(withPanel)
        -- Seven slots a side, spread evenly over the height.
        local gap = math.max(0, (H - 7 * CELL_H) / 6)
        for i, slot in ipairs(B.LEFT) do
            local c = self.cells[slot]
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", self.leftCol, "TOPLEFT", 0, -floor((i - 1) * (CELL_H + gap) + 0.5))
            c:SetPoint("TOPRIGHT", self.leftCol, "TOPRIGHT", 0, -floor((i - 1) * (CELL_H + gap) + 0.5))
        end
        for i, slot in ipairs(B.RIGHT) do
            local c = self.cells[slot]
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", self.rightCol, "TOPLEFT", 0, -floor((i - 1) * (CELL_H + gap) + 0.5))
            c:SetPoint("TOPRIGHT", self.rightCol, "TOPRIGHT", 0, -floor((i - 1) * (CELL_H + gap) + 0.5))
        end
        self.modelNote:SetShown(modelW > 190)
    end
    for slot, c in pairs(v.cells) do
        c.onClick = function(self, button)
            if button == "RightButton" then
                local lt = L()
                local menu = self.itemId and lt and lt.ItemMenu and lt.ItemMenu(self, self.itemId)
                if menu then Style.ContextMenu(self, menu) end
                return
            end
            -- Sheet and Planner: the slot picker beside the slot.
            v.EnsureOverlays()
            v.picker:Open(slot)
        end
    end
    -- Your gear: the same sheet; the panel holds its three cards (your damage, stat priority, what was read).
    v.gear = CreateFrame("Frame", nil, v.panel)
    v.gear:SetAllPoints()
    v.gearModel = v.model
    v.scroll = LUI().Scroller(v.gear)
    -- Overlays (the filter, the slot picker, planned talents): built on a later frame, or when first
    -- used. With the doll and its cells they made the tab's first open one frame of about 6,000
    -- counts of 100 instructions (3.6 ms); each piece now comes in its own frame.
    function v.EnsureOverlays()
        if not v.filter then v.filter = BuildFilter(v) end
        if not v.picker then v.picker = BuildPicker(v) end
        if not v.talentsPane then v.talentsPane = BuildTalents(v) end
    end
    local U = LUI()
    if U and U.Later and ns.Data.Clock and ns.Data.Clock() then
        U.Later(function() if not v.filter then v.filter = BuildFilter(v) end end)
        U.Later(function() if not v.picker then v.picker = BuildPicker(v) end end)
        U.Later(function() if not v.talentsPane then v.talentsPane = BuildTalents(v) end end)
    else
        v.EnsureOverlays()
    end
    -- The progress line while a search runs (text only, four times a second).
    local acc = 0
    v:SetScript("OnUpdate", function(self, dt)
        acc = acc + (dt or 0)
        if acc < 0.25 then return end
        acc = 0
        local st = B.State()
        if st.running then
            self.progress:SetText(ProgressText(st))
            self.meter:SetValue(st.progress or 0, 1, st.paused and "threshold" or "accent")
        end
    end)
    -- The floating bar follows the page: shown only while the page is closed.
    local f = LUI().Frame and LUI().Frame()
    if f and f.HookScript then
        f:HookScript("OnShow", function() B.UpdateBar() end)
        f:HookScript("OnHide", function() B.UpdateBar() end)
    end

    function v:Footer()
        if sub == "gear" then return "Your gear against a target dummy that never fights back. Unknown inputs show ?: the simulator never guesses them." end
        return Style.Approx() == "~" and "A gain is the simulated DPS change against what you wear (~ an estimate from your stat weights, ? not known)."
            or "A gain is the simulated DPS change against what you wear (\226\137\136 an estimate from your stat weights, ? not known)."
    end

    function v:Refresh()
        self.EnsureOverlays()
        local Sm = Sim()
        local st = B.State()
        -- Header.
        local setup = CurrentSetupCached()
        local level = PlayerLevel()
        self.title:SetText(setup and (SpecLabel(setup) .. " " .. ClassName()) or ClassName())
        self.sub:SetText("level " .. (level and tostring(level) or Unknown("?")) .. (setup and setup.ambiguous and ("  " .. Unknown("which spec?")) or ""))
        self.filterBtn:SetLabel("Filter: " .. B.FilterText() .. "  " .. Style.Arrow("down"))
        local runLabel = (sub == "gear" and "Simulate") or (sub == "planner" and "Simulate this set") or "Run Best in Slot search"
        local simSt = Sm and Sm.State and Sm.State() or {}
        local stopping = (st.running and sub == "sheet") or (sub == "gear" and simSt.running and not st.running)
        self.run:SetLabel(stopping and "Stop" or runLabel)
        self.run:SetWidth(sub == "sheet" and 160 or (sub == "gear" and 84 or 120))
        self.run:SetKind(stopping and nil or "primary")
        self.runWhy = nil
        if sub == "gear" then
            local setup, why = CurrentSetupCached()
            if not setup then why = inputsCache.why or why end
            self.run:SetEnabled(stopping or (setup ~= nil and not InCombat() and not st.running and Sm ~= nil),
                (Sm == nil and "no simulator") or (InCombat() and "not in combat") or (st.running and "a Best in Slot search is running") or B.Why(why))
        elseif sub == "planner" then
            -- The Planner's one Simulate (the compare card has none): the set picked above against what you wear.
            local busy = B.SetBusy()
            local can = Sm ~= nil and busy == nil and not InCombat() and not st.running and B.Items(B.CurrentSet()) ~= nil
            local why = (Sm == nil and "no simulator") or (busy and "simulating") or (InCombat() and "not in combat")
                or (st.running and "a search is running") or (B.CurrentSet() == "bis" and "no Best in Slot search yet") or "no items picked for this set yet"
            self.run:SetEnabled(can, why)
            self.runWhy = not can and why or nil
        else
            self.run:SetEnabled(st.running or (not InCombat() and Sm ~= nil), InCombat() and "not in combat" or "no simulator")
        end
        self.export:SetShown(sub == "gear")
        self.sets:SetShown(sub ~= "gear")
        self.setLabel:SetShown(sub ~= "gear")
        self.filterBtn:SetShown(sub == "sheet")
        self:LayoutToolbar()
        self.strip:SetShown(st.running and true or false)
        self.body:ClearAllPoints()
        self.body:SetPoint("TOPLEFT", st.running and self.strip or self.toolbar, "BOTTOMLEFT", 0, -8)
        self.body:SetPoint("BOTTOMRIGHT", self.weapons, "TOPRIGHT", 0, 8)
        self:Columns()
        if st.running then
            self.progress:SetText(ProgressText(st))
            self.meter:SetValue(st.progress or 0, 1, st.paused and "threshold" or "accent")
            self.meter:Show()
        else
            local res = B.Result()
            local text
            if st.phase == "stopped" and st.why then
                text = Muted("Search stopped: " .. tostring(st.why) .. ".")
            elseif res then
                local ago = res.at and floor((time() - res.at) / 3600) or nil
                text = Muted("Search for level " .. tostring(level) .. (ago and (", " .. (ago < 1 and "this hour" or (ago .. " h ago"))) or "")
                    .. "  ·  buffs: " .. B.PresetLabel(res.preset) .. (res.filter ~= B.FilterSig() and "  ·  made with another filter" or ""))
                    .. (res.old and ("  " .. Style.TagText("old model", "threshold")) or "")
            else
                text = Muted("No search for your level yet. It takes a few minutes at smooth speed; you can close the page.")
            end
            self.progress:SetText(text)
            self.meter:Hide()
        end
        local onGear = sub == "gear"
        self.doll:Show()
        self.gear:SetShown(onGear)
        self.compare:SetShown(sub == "planner")
        local lt = L()
        local rate = lt and lt.RateBy and lt.RateBy() or "simulator"
        self.rateBy:SetLabel(Muted("Rated by: ") .. (rate == "weights" and "stat weights" or "simulator") .. Muted("  >"))
        if onGear then
            self.filter:Hide()
            self.picker:Hide()
            self.talentsPane:Hide()
            -- The same sheet, with what you wear now.
            local worn = B.Worn()
            local _, hiddenWorn = B.Worn()
            for slot, c in pairs(self.cells) do
                c:Fill(worn[slot], nil, { Muted("Right-click: item menu.") }, false, nil, hiddenWorn[slot] and "unknown" or nil)
                c:SetSelected(false)
            end
            self.wear:Hide()
            self.total:SetText(Muted("What you wear now"))
            self.found:SetText("")
            self.model:Dress(nil, true)
            FillGear(self)
            return
        end
        self.wear:Show()
        -- Sheet and Planner: the set picker, the doll, the cells.
        local which = B.CurrentSet()
        self.sets:Select(which)
        local items = B.Items(which)
        local wear = Opt("bisWear") and true or false
        self.wear.buttons[2].text:SetText(B.SetLabel(which))
        self.wear:Select(wear and "wear" or "set")
        local res = which == "bis" and B.Result() or nil
        local run = which ~= "bis" and B.SetRun(which) or nil
        local total, totalErr = res and res.total, res and res.err
        -- A slot whose gain a rule's ends flip leaves the total partly unknown too.
        local totalFlip = B.TotalFlip(res)
        if run and run.pct then total, totalErr = run.pct, run.pctErr end
        -- No set yet (before a search, an empty planned set): neither the total nor the count line;
        -- the line under the model says what to do.
        -- A Forever search on spell values the game's text did not give is an estimate (≈).
        local approx = (res and res.estimate) and (Unknown(Style.Approx()) .. " ") or ""
        local partialMark = (res and res.partial) and Unknown(lt and lt.NOT_COUNTED_MARK or " +?") or ""
        self.total:SetText(not items and "" or total and (approx .. (GainFmt(SimGain(total, totalErr, totalFlip))) .. partialMark .. (Num(totalErr) and Muted(string.format(" ±%.1f", totalErr)) or "")
            .. "  " .. Style.Arrow("right")) or (Unknown("?") .. "  " .. Style.Arrow("right")))
        local worn, hidden = B.Worn()
        local show = (wear or not items) and worn or items
        for slot, c in pairs(self.cells) do
            local id = show[slot]
            local gain, marks = "", nil
            if not wear and items then gain, marks = CellGain(which, slot, id, res, worn) end
            if hidden[slot] and (wear or not items) then gain, marks = Unknown("?"), nil end
            -- Both marks on a line too narrow for them: "effect not counted" stays, "close call"
            -- moves to the hover (measured on the cell as filled last time).
            local closeMoved = false
            if marks and marks.effect and marks.close and c.gain and c.gain.GetStringWidth and c.gain.GetWidth then
                local okW, w = pcall(c.gain.GetWidth, c.gain)
                local prev = c.gain:GetText()
                local plain = table.concat({ B.SLOTS[slot].label, gain }, Muted(" \194\183 "))
                c.gain:SetText(plain)
                local okS, sw = pcall(c.gain.GetStringWidth, c.gain)
                c.gain:SetText(prev)
                if okW and okS and type(w) == "number" and type(sw) == "number" and w > 0 and sw > w + 0.5 then
                    closeMoved = true
                    gain = CellGain(which, slot, id, res, worn, true)
                end
            end
            local tip = {}
            if id and not wear and items then tip[#tip + 1] = Muted("Gain: ") .. gain end
            MarkTips(tip, marks, closeMoved)
            tip[#tip + 1] = Muted(sub == "planner" and "Click: pick an item for this slot. Right-click: item menu." or "Click: where it comes from. Right-click: item menu.")
            local srcText
            if id and not wear and items and not B.Owned(id, worn) and lt and lt.Sources then
                local best
                for _, src in ipairs(lt.Sources(id) or {}) do
                    local cc = (src.kind == "quest" and 100) or (type(src.chance) == "number" and src.chance) or -1
                    if not best or cc > best.c then best = { c = cc, src = src } end
                end
                if best then
                    srcText = tostring(best.src.name or best.src.kind) .. (type(best.src.chance) == "number" and best.src.kind ~= "quest"
                        and string.format(" %d%%", floor(best.src.chance + 0.5)) or "")
                end
            end
            c:Fill(id, gain, tip, id and (wear or not items or B.Owned(id, worn)) and worn[slot] == id, srcText,
                (hidden[slot] or (not items and not wear)) and "unknown" or nil)
            c:SetSelected(self.picker:IsShown() and self.picker.slot == slot)
        end
        local res2 = which == "bis" and B.Result() or nil
        local nworn = 0
        for _, sl in ipairs(B.ORDER) do if items and items[sl] and worn[sl] == items[sl] then nworn = nworn + 1 end end
        local rateBy = lt and lt.RateBy and lt.RateBy() or "simulator"
        self.found:SetText(not items and "" or Muted((res2 and res2.at and ("found " .. floor((time() - res2.at) / 3600) .. " h ago \194\183 ") or "")
            .. nworn .. " of " .. #B.ORDER .. " worn \194\183 rated by " .. (rateBy == "weights" and "stat weights" or "simulation")))
        if not items and not wear then
            self.modelNote:SetText(Muted(which == "bis" and "Run the Best in Slot search to fill this sheet." or ("Pick items in the Planner to make " .. B.SetLabel(which) .. ".")))
        else
            self.modelNote:SetText("")
        end
        local onPlanner = sub == "planner"
        self.compare:SetShown(onPlanner)
        self.modelNote:SetText(self.modelNote:GetText() ~= "" and self.modelNote:GetText() or Muted("your character in the gear shown \194\183 drag to turn"))
        if onPlanner then self.compare:Fill() end
        self.model:Dress(show, wear or not items)
        if self.filter:IsShown() then self.filter:Fill() end
        if self.picker:IsShown() then self.picker:Fill() end
        if self.talentsPane:IsShown() then
            if onPlanner and which ~= "bis" then self.talentsPane:Fill() else self.talentsPane:Hide() end
        end
    end
    return v
end

-- The tab's own state from Loot page opens: view label or word.
local function Show(which, arg)
    local key = VIEW_OF[Norm(which)]
    if key then sub = key end
    if type(arg) == "table" and arg.set then B.PickSet(arg.set) end
    return true
end

---------------------------------------------------------------------------
-- The floating progress bar (Style.FloatBar): while a search runs and the
-- page is closed; lootSimBar (Settings › Loot; Home › On screen; the bar's
-- own switch). It never first appears in combat.
---------------------------------------------------------------------------
local bar

local function SetBarSetting(on)
    local Nav = ns.Nav
    if not (Nav and Nav.SetPiece and Nav.SetPiece("simbar", on)) then
        local d = ns.DB and ns.DB()
        if d then d.lootSimBar = on and true or false end
    end
    B.UpdateBar()
end

local function FillBar()
    if not bar then return end
    local st = B.State()
    bar.text:SetText(st.running and ProgressText(st) or Muted("done"))
    bar.meter:SetValue(st.progress or 0, 1, st.paused and "threshold" or "accent")
    bar.floatBar:Refresh()
end

local function BuildBar()
    bar = Style.FloatFrame(ns.FRAME .. "LootSimBar", 300, Style.FLOAT_BAR + 46, { strata = "MEDIUM",
        locked = function() return Opt("barLock") and true or false end,
        moved = function(self)
            local p, _, rp, x, y = self:GetPoint(1)
            Opt("barPos", { p, rp, x, y })
        end })
    local pos = Opt("barPos")
    if type(pos) == "table" and pos[1] then
        bar:ClearAllPoints()
        bar:SetPoint(pos[1], UIParent, pos[2] or pos[1], Num(pos[3]) or 0, Num(pos[4]) or 0)
    else
        bar:ClearAllPoints()
        bar:SetPoint("TOP", UIParent, "TOP", 0, -120)
    end
    Style.FloatBar(bar, { page = "loot", tab = "bis", title = "Best in Slot", settings = "loot",
        lock = { get = function() return Opt("barLock") and true or false end, set = function(on) Opt("barLock", on and true or false) end },
        switch = { get = function() return Setting("lootSimBar") ~= false end, set = function(on) SetBarSetting(on) end, glyph = "bell",
            tooltip = { "Show this bar", "Off: the search goes on without it (Home › On screen turns it back on)." } } })
    if ns.Options and ns.Options.Bind then ns.Options.Bind("lootSimBar", "quick", "float/simbar") end
    bar.text = Style.Text(bar, "body")
    bar.text:SetPoint("TOPLEFT", 8, -(Style.FLOAT_BAR + 6))
    bar.text:SetPoint("RIGHT", -70, 0)
    bar.stop = Style.Button(bar, "Stop", 56, function() B.Stop() end, "Stops the Best in Slot search (computation only).", { small = true })
    bar.stop:SetPoint("TOPRIGHT", -6, -(Style.FLOAT_BAR + 4))
    bar.meter = Style.Meter(bar, 5)
    bar.meter:SetPoint("BOTTOMLEFT", 8, 8)
    bar.meter:SetPoint("BOTTOMRIGHT", -8, 8)
    local acc = 0
    bar:SetScript("OnUpdate", function(self, dt)
        acc = acc + (dt or 0)
        if acc < 0.25 then return end
        acc = 0
        FillBar()
    end)
    bar:Hide()
end

function B.Bar() return bar end
function B.BuildBar()
    if not bar then BuildBar() end
    return bar
end

function B.UpdateBar()
    local st = B.State()
    local U = LUI()
    local pageOpen = U and U.IsShown and U.IsShown() or false
    local want = st.running and not pageOpen and Setting("lootSimBar") ~= false
    if not want then
        if bar then bar:Hide() end
        return
    end
    if bar and bar:IsShown() then FillBar() return end
    -- Never first in combat: PLAYER_REGEN_ENABLED tries again.
    if InCombat() then return end
    if not bar then BuildBar() end
    Style.RaiseFloat(bar)
    bar:Show()
    FillBar()
end

---------------------------------------------------------------------------
-- For you's set card (LootUI calls UI.SetCardData) and the Wishlist's
-- "Add my Best in Slot" and "not on the list" card (hooks LootUI calls).
---------------------------------------------------------------------------
-- An item's best source as a drop row: { item, chance, from, where, reward }.
local function BestSource(id)
    local lt = L()
    local best
    for _, src in ipairs(lt and lt.Sources and lt.Sources(id) or {}) do
        local c = (src.kind == "quest" and 100) or (type(src.chance) == "number" and src.chance) or -1
        if not best or c > best.c then best = { c = c, src = src } end
    end
    local src = best and best.src
    if not src then return { item = id } end
    local place = src.instance and lt.Instance and lt.Instance(src.instance)
    local row = { item = id, chance = src.chance, from = src.id, where = src.name and (src.name .. (place and (" \194\183 " .. place.name) or "")) or nil }
    if src.kind == "quest" then row.reward = "reward" elseif src.kind == "crafted" then row.reward = "crafted" end
    return row, best.c
end

-- { have, total, band, toGo, frac, slots = { { slot, id, state } }, worn, toget, unknown, closest } or nil (no search yet).
local function SetCardData(level)
    local res = B.Result()
    local items = res and B.BisItems()
    if not items then return nil end
    local worn = B.Worn()
    local out = { slots = {}, worn = 0, toget = 0, unknown = 0, total = #B.ORDER, have = 0,
        band = "for level " .. tostring(level or PlayerLevel() or "?"), closest = {} }
    local want = {}
    for _, slot in ipairs(B.ORDER) do
        local id = items[slot]
        local state
        if not id then state = "unknown" out.unknown = out.unknown + 1
        elseif B.Owned(id, worn) then state = "worn" out.worn = out.worn + 1 out.have = out.have + 1
        else
            state = "toget"
            -- A close call or a pick about the same as what you wear: counted apart (no sure gain).
            if B.PickStanding(id) then out.unsure = (out.unsure or 0) + 1 else out.toget = out.toget + 1 end
            want[#want + 1] = id
        end
        out.slots[#out.slots + 1] = { slot = slot, id = id or worn[slot], state = state }
    end
    out.frac = out.total > 0 and out.have / out.total or 0
    out.toGo = Num(res.total) and res.total or ns.UNKNOWN
    out.toGoErr = Num(res.err)
    out.partial = res.partial
    -- Closest to get: the items to get, the surest source first.
    local rows = {}
    for _, id in ipairs(want) do
        local row, c = BestSource(id)
        -- A close call or a pick about the same as what you wear: marked on the row (as "+ N close calls").
        if row and B.PickStanding(id) then row.unsure = true end
        rows[#rows + 1] = { row = row, c = c or -1 }
    end
    table.sort(rows, function(a, b) if a.c ~= b.c then return a.c > b.c end return a.row.item < b.row.item end)
    for i = 1, math.min(3, #rows) do out.closest[i] = rows[i].row end
    return out
end
B.SetCardData = SetCardData

-- "Add my Best in Slot" at the right of the Wishlist's toolbar.
local function WishlistHook(v, toolbar)
    local b = Style.Button(toolbar or v, "Add my Best in Slot", 130, function() B.AddBisToWishlist() end,
        "Puts each Best in Slot item you do not own on your wishlist.", { small = true })
    b:SetPoint("RIGHT", toolbar or v, "RIGHT", 0, 0)
    b.opens = "puts the Best in Slot items you do not own on the wishlist"
    -- Disabled, the reason also shows beside it (short; the tooltip has the whole sentence).
    b.whyText = Style.Text(toolbar or v, "meta")
    b.whyText:SetPoint("RIGHT", b, "LEFT", -8, 0)
    b.whyText:SetTextColor(COLORS.t3[1], COLORS.t3[2], COLORS.t3[3])
    function b:Refresh()
        local missing = B.BisMissing()
        local all = B.BisItems() ~= nil
        self:SetEnabled(#missing > 0, all and "you own or wished every Best in Slot item" or "no Best in Slot search yet")
        self.whyText:SetText(#missing > 0 and "" or (all and "all on the list" or "no search yet"))
        self.whyText:SetShown(#missing == 0)
    end
    return b
end

-- The last card of the Wishlist: the set's items not on the list, with empty stars.
local function WishlistMore(s, v)
    local U = LUI()
    local items = B.BisItems()
    if not (items and U and U.WishDrop) then return end
    local worn = B.Worn()
    local lt = L()
    local missing, total = {}, 0
    for _, slot in ipairs(B.ORDER) do
        local id = items[slot]
        if id then
            total = total + 1
            if not B.Owned(id, worn) and not (lt and lt.Wish and lt.Wish(id)) then missing[#missing + 1] = id end
        end
    end
    if #missing == 0 then return end
    s:Gap(8)
    local h = 26 + #missing * 44 + 2
    local card = s:Take("biscard", function(p)
        local c = Style.Card(p, "From your Best in Slot set, not on the list")
        c:SetLink("Best in Slot", function() B.Open("sheet") end)
        c.link.opens = "Best in Slot › Sheet"
        return c
    end)
    s:At(card, 0, s.y, s.w, h)
    card:SetFrameLevel(math.max(0, (s.child:GetFrameLevel() or 1)))
    card.sub:SetText(#missing .. " of " .. total)
    s.y = s.y + 26
    for _, id in ipairs(missing) do
        local row = BestSource(id)
        s:Lazy("drop", U.MakeDropRow, U.FillDrop, row, 44, 0)
    end
    s.y = s.y + 2
end

---------------------------------------------------------------------------
-- /talod loot bis | sim [gear|bis|stop] | export (Loot.Slash hands them here)
---------------------------------------------------------------------------
local function SimUsage()
    ns.Print("use " .. ns.Cmd.Text("loot", "sim") .. " (your gear), " .. ns.Cmd.Text("loot", "sim gear") .. ", "
        .. ns.Cmd.Text("loot", "sim bis") .. " or " .. ns.Cmd.Text("loot", "sim stop") .. ".")
end

function B.Slash(word, more)
    word = (word or ""):lower()
    more = (more or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if word == "bis" then
        B.Open(more ~= "" and more or sub)
        return true
    end
    if word == "export" then
        B.Export()
        return true
    end
    if word == "sim" then
        if more == "" then B.Open("gear") return true end
        if more == "gear" then
            B.Open("gear")
            local ok, why = B.SimulateGear()
            if not ok then ns.Print("not simulated: " .. B.Why(why) .. ".") end
            return true
        end
        if more == "bis" then
            B.Open("sheet")
            if not search then
                local ok, why = B.Search()
                if not ok then ns.Print("the Best in Slot search did not start: " .. B.Why(why) .. ".") end
            end
            return true
        end
        if more == "stop" then
            local stopped = B.Stop()
            local Sm = Sim()
            if not stopped and Sm and Sm.State().running then stopped = Sm.Stop() end
            ns.Print(stopped and "simulation stopped." or "nothing was running.")
            return true
        end
        SimUsage()
        return true
    end
    return false
end

---------------------------------------------------------------------------
-- /talod probe: what this client answers for Best in Slot [VERIFY on Forever]
---------------------------------------------------------------------------
function B.ProbeLines()
    local out = {}
    local m = CreateFrame("DressUpModel")
    local function Has(name) return type(m[name]) == "function" and "yes" or "no" end
    out[#out + 1] = string.format("bis: DressUpModel SetUnit=%s Undress=%s TryOn=%s", Has("SetUnit"), Has("Undress"), Has("TryOn"))
    m:Hide()
    local fn = IsPlayerSpell or IsSpellKnown
    out[#out + 1] = "bis: Dual Wield (674) known=" .. (type(fn) == "function" and tostring(S.Call(fn, DW_SPELL)) or "no API")
        .. ", by class table=" .. tostring(DW_CLASS[PlayerClass() or ""] ~= nil)
    local tabs = type(GetNumTalentTabs) == "function" and S.Call(GetNumTalentTabs) or nil
    local client, total = 0, 0
    for _, t in ipairs(B.Talents(PlayerClass())) do
        total = total + 1
        if t.client then client = client + 1 end
    end
    out[#out + 1] = string.format("bis: talent tabs=%s, planner talents named by the client's trees %d of %d", tostring(tabs), client, total)
    local DM = C_DamageMeter
    local dps, why = B.MeterDps()
    out[#out + 1] = "bis: damage meter C_DamageMeter=" .. (type(DM) == "table" and "yes" or "no")
        .. ", GetCombatSessionFromType=" .. ((type(DM) == "table" and type(DM.GetCombatSessionFromType) == "function") and "yes" or "no")
        .. ", your last fight: " .. (dps and string.format("%.1f DPS", dps) or tostring(why))
    local res = B.Result()
    out[#out + 1] = "bis: search for " .. B.Band() .. ": " .. (res and string.format("saved, total %s, preset %s", tostring(res.total), res.preset) or "none")
    return out
end

---------------------------------------------------------------------------
-- Registration: the tab, the For you and Wishlist hooks, events
---------------------------------------------------------------------------
do
    local U = LUI()
    if U and U.AddTab then
        U.AddTab({ key = "bis", label = "Best in Slot", before = "wishlist", views = VIEWS, build = BuildView, show = Show,
            selected = function() return sub end,
            onView = function(key) B.Open(key) end,
            words = { "bis", "bestinslot", "best" },
            viewWords = { sheet = true, yourgear = true, planner = true },
            hint = { "Best in Slot", "The search finds your best gear from the places the filter allows; nothing is ever equipped." } })
        U.SetCardData = SetCardData
        U.wishlistHook = WishlistHook
        U.wishlistMore = WishlistMore
        -- A slot of For you's set card: Best in Slot › Sheet with that slot's picker.
        U.OpenSlotPicker = function(slot)
            B.Open("sheet")
            if view and view.EnsureOverlays then view.EnsureOverlays() end
            if slot and view and view.picker and view.picker.Open then view.picker:Open(slot) end
        end
    end
end

-- Settings › Loot › Simulator: the bar's one home (with the Loot core only:
-- the section is the core's).
if ns.Loot and ns.Options and ns.Options.AddSettings then
    ns.Options.AddSettings({
        { id = "loot.set.simBar", key = "lootSimBar", label = "Show the simulator progress bar when the page is closed", home = "settings/loot",
            type = "preference", quick = "Home > On screen; the bar's switch" },
    })
end
if ns.Loot and ns.Options and ns.Options.AddSection then
    local W = ns.Options.Widgets
    ns.Options.AddSection("loot", { groups = {
        { label = "Simulator", build = function(p, y)
            return (W.Checkbox(p, y, "lootSimBar", "Show the simulator progress bar when the page is closed",
                "A small bar with the Best in Slot search's progress and a Stop button, while it runs and the Loot page is closed. "
                .. "It never first appears in combat.", nil, nil, { onChange = function() B.UpdateBar() end }))
        end },
    } })
end

local function OnEvent(event)
    if event == "PLAYER_REGEN_ENABLED" then
        local ctx = search
        if ctx and ctx.waiting and not InCombat() then
            local go = ctx.waiting
            ctx.waiting = nil
            go()
        end
        B.UpdateBar()
        if view and view:IsShown() then RefreshPage() end
    elseif event == "PLAYER_REGEN_DISABLED" then
        if view and view:IsShown() then RefreshPage() end
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        inputsCache = {}
        if view and view:IsShown() then RefreshPage() end
    end
end

-- A step that waited for combat: PLAYER_REGEN_ENABLED may come while the
-- combat flag is still set (pet, group), and Run then waits again; the
-- first tick out of combat goes on.
local function Tick()
    local ctx = search
    if ctx and ctx.waiting and not InCombat() then
        local go = ctx.waiting
        ctx.waiting = nil
        go()
    end
end

ns.RegisterModule("LootBis", {
    events = { "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "PLAYER_EQUIPMENT_CHANGED" },
    onEvent = OnEvent,
    tick = Tick,
    init = function()
        -- The page redraws when a result lands (simulator runs, set runs).
        if Data and Data.Watch then
            local soon = Data.Coalesce(function() RefreshPage() B.UpdateBar() end, 0.5)
            Data.Watch("lootSim", function() soon() end)
        end
    end,
})
