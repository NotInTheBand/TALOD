-- TALOD - Loot goals: what a gain is "better for" (phases 1 and 2).
-- Every gain names its goal. A character has a main goal that ranks every list; the goal list
-- depends on the class, the talents pick the automatic one, and a goal the player picked never
-- changes by itself. Three goals have a measure: Damage (the simulator, as before), Survival
-- (tank), a closed formula: swings to die against a level-matched attacker, and Leveling (solo):
-- mobs per hour against a mob of your level (kill time from Damage, rest time from what the mob
-- deals through your Survival table, eaten back with food and Spirit). Every other goal is
-- listed, disabled, with its reason: a goal without a measure is never shown under its own label
-- (unknown is never shown as safe).
-- Kept per character with the Loot page's own options (Loot.PageOption "lootGoal": nil =
-- automatic). This file is new: every caller checks ns.LootGoals first.

local ADDON_NAME, ns = ...
local G = ns.LootGoals or {}
ns.LootGoals = G

local S = ns.Secret
local type, tonumber, tostring, pairs, ipairs = type, tonumber, tostring, pairs, ipairs
local max, min, floor, abs = math.max, math.min, math.floor, math.abs
local EMPTY_LIST = {}

G.LEVEL_CAP = 60
-- A formula has no noise: under half a percent of your swings to die reads "≈ same" (plan §2).
G.SAME_PCT = 0.5

-- The goals, in menu order. measured: phase 1 has a measure for it; why: the disabled row's reason.
G.GOALS = {
    damage = { label = "Damage", short = "Damage", group = "group", measured = true },
    survival = { label = "Survival (tank)", short = "Survival", group = "group", measured = true },
    threat = { label = "Threat (tank)", short = "Threat", group = "group", why = "no threat measure yet" },
    healing = { label = "Healing", short = "Healing", group = "group", why = "no heal measure yet" },
    leveling = { label = "Leveling", short = "Leveling", group = "solo", measured = true },
    pvpsurvival = { label = "PvP survival", short = "PvP survival", group = "pvp", why = "no PvP measure yet" },
    pvpburst = { label = "PvP burst", short = "PvP burst", group = "pvp", why = "no PvP measure yet" },
}
G.ORDER = { "damage", "survival", "threat", "healing", "leveling", "pvpsurvival", "pvpburst" }
G.GROUPS = { { "group", "Group" }, { "solo", "Solo" }, { "pvp", "PvP" } }
-- The group goals each class can do (plan §1); Leveling and both PvP goals are every class's.
local TANKS = { damage = true, survival = true, threat = true }
G.CLASS = {
    WARRIOR = TANKS,
    PALADIN = { damage = true, survival = true, threat = true, healing = true },
    DRUID = { damage = true, survival = true, threat = true, healing = true },
    PRIEST = { damage = true, healing = true },
    SHAMAN = { damage = true, healing = true },
}
local DAMAGE_ONLY = { damage = true }
local EVERY_CLASS = { leveling = true, pvpsurvival = true, pvpburst = true }
-- The talents' pick (the simulator's spec for you): its tank and healer specs.
G.TANK_SPEC = { WARRIOR = "prot", PALADIN = "prot", DRUID = "bear" }
G.HEAL_SPEC = { PALADIN = { holy = true }, PRIEST = { discipline = true, holy = true }, SHAMAN = { resto = true },
    DRUID = { resto = true } }

-- Reads are kept for the frame they were made in while Loot's data stays the same (a page
-- option's write bumps the "loot" version): every gain read asks for the goal and the "Played as"
-- pin, and each page option read looks up the character's key (Loot.PageOption).
-- G.Gen() names the current (frame, loot version): readers that keep a result keep it for one Gen.
-- Each read is kept beside the Gen it was made in (never cleared: clearing a table's keys made
-- it grow again after every collection).
local NONE = {}
local optSeen, optSeenGen, optAt, optVer, gen = {}, {}, nil, nil, 0
function G.Gen()
    local Data = ns.Data
    local at, ver = GetTime and GetTime(), Data and Data.Version and Data.Version("loot")
    if at == nil or ver == nil then
        optAt = nil
        gen = gen + 1
        return gen
    end
    if at ~= optAt or ver ~= optVer then
        optAt, optVer = at, ver
        gen = gen + 1
    end
    return gen
end
local function PageOption(key, value)
    local L = ns.Loot
    if not (L and L.PageOption) then return nil end
    if value ~= nil then return L.PageOption(key, value) end
    local g = G.Gen()
    local v = optSeen[key]
    if optSeenGen[key] ~= g or v == nil then
        v = L.PageOption(key)
        optSeen[key], optSeenGen[key] = v == nil and NONE or v, g
        return v
    end
    if v == NONE then return nil end
    return v
end

local myClass
local function Class()
    if myClass then return myClass end
    local _, c = S.CallMulti(2, UnitClass, "player")
    if type(c) == "string" and S.IsReadable(c) then myClass = c end
    return myClass
end
G.Class = Class
-- Tests: another character in the same session.
function G.Reset() myClass = nil G.Forget() end

-- Can your class do goal `key` at all (measured or not)?
function G.Offered(key)
    if EVERY_CLASS[key] then return true end
    local c = Class()
    return ((c and G.CLASS[c]) or DAMAGE_ONLY)[key] == true
end

-- Has goal `key` a measure for your class? true, or false + the reason. Survival is a
-- formula for the three tank classes; Damage is the simulator's.
function G.Measured(key)
    local g = G.GOALS[key]
    if not g then return false, "no such goal" end
    if not G.Offered(key) then return false, "not a goal of your class" end
    if not g.measured then return false, g.why end
    return true
end

local function Level()
    local l = tonumber((S.Call(UnitLevel, "player")))
    return l
end

-- The talents' pick: "survival" (a tank spec), "healing" (a healer spec) or "damage"; nil + the
-- spec when the simulator has no spec for you yet (it then reads "Damage").
function G.TalentsPick()
    local c = Class()
    if not c or not (G.TANK_SPEC[c] or G.HEAL_SPEC[c]) then return "damage" end
    local Sim, L = ns.Sim, ns.Loot
    -- Your talents' spec: a "Played as" pin is how the Damage figure is played, not a goal (D-2021).
    local spec = Sim and Sim.PrintSpec and Sim.PrintSpec(nil)
    if not spec then return "damage" end
    if spec == G.TANK_SPEC[c] then return "survival" end
    if G.HEAL_SPEC[c] and G.HEAL_SPEC[c][spec] then return "healing" end
    return "damage"
end

-- The automatic goal: (key, words for the menu's first row). Below the level cap it is Leveling,
-- at the cap the talents' pick; a goal without a measure yet falls to Damage and says so.
G.AUTO_WORDS = {
    talents = "now: %s, from your talents",
    later = "now: %s, from your talents (%s comes later)",
    level = "now: %s, until level %d",
}
function G.Auto()
    local pick = G.TalentsPick()
    local lvl = Level()
    local want = (lvl and lvl < G.LEVEL_CAP) and "leveling" or pick
    if want == "leveling" then return want, string.format(G.AUTO_WORDS.level, G.GOALS.leveling.label, G.LEVEL_CAP) end
    if G.Measured(want) then return want, string.format(G.AUTO_WORDS.talents, G.GOALS[want].label) end
    local use = G.Measured(pick) and pick or "damage"
    return use, string.format(G.AUTO_WORDS.later, G.GOALS[use].label, G.GOALS[want].label)
end

-- The main goal: (key, automatic). A picked goal that has no measure, or that your class does not
-- have, is not used (the automatic one is); it stays saved for when it has one.
-- Kept for one fingerprint and one picked value: every gain read asks for it.
local cacheFp, cacheOpt, cacheKey, cacheAuto
local cacheGen, playedGen, playedSpec, playedVariant
function G.Forget() cacheFp, cacheOpt, cacheKey, cacheAuto, optAt, cacheGen, playedGen = nil, nil, nil, nil, nil, nil, nil end
function G.Main(fp)
    -- Kept for the frame (G.Gen): asked without a print (the menu, the button, the second goal), or
    -- with the print it was worked out for (or worked out without one).
    if cacheKey and cacheGen == G.Gen() and (fp == nil or cacheFp == nil or fp == cacheFp) then
        if fp ~= nil then cacheFp = fp end
        return cacheKey, cacheAuto
    end
    local opt = PageOption("lootGoal")
    if fp ~= nil and fp == cacheFp and opt == cacheOpt and cacheKey then cacheGen = gen return cacheKey, cacheAuto end
    local key, auto
    local c = Class()
    if opt and G.GOALS[opt] and G.Measured(opt) then key, auto = opt, false
    elseif not c then key, auto = "damage", true
    else key, auto = G.Auto(), true end
    cacheFp, cacheOpt, cacheKey, cacheAuto, cacheGen = fp, opt, key, auto, gen
    return key, auto
end

-- The goal shown beside the main one (plan §1: one at most), or nil. Picking a tank goal shows
-- Damage beside it unless the player picked another; phase 1: Damage beside Survival.
function G.Second()
    local main = G.Main()
    local opt = PageOption("lootGoal2")
    if opt == "none" then return nil end
    if opt and opt ~= main and G.GOALS[opt] and G.Measured(opt) then return opt end
    if main == "survival" then return "damage" end
    return nil
end

local function Changed()
    G.Forget()
    if ns.Data and ns.Data.Changed then ns.Data.Changed("lootSim") end
end

-- Pick the main goal: a goal key, or "auto". Returns true, or false + why.
function G.Set(key)
    if key == "auto" or key == nil then
        PageOption("lootGoal", false)
        Changed()
        return true
    end
    local ok, why = G.Measured(key)
    if not ok then return false, why end
    PageOption("lootGoal", key)
    Changed()
    return true
end
function G.Set2(key)
    if key == nil or key == "none" then PageOption("lootGoal2", "none") Changed() return true end
    if key == "auto" then PageOption("lootGoal2", false) Changed() return true end
    local ok, why = G.Measured(key)
    if not ok then return false, why end
    PageOption("lootGoal2", key)
    Changed()
    return true
end

-- The command's words for each goal (/talod loot goal <word>).
G.WORDS = { auto = "auto", automatic = "auto", damage = "damage", dps = "damage", survival = "survival",
    survivaltank = "survival", tank = "survival", threat = "threat", threattank = "threat", healing = "healing",
    leveling = "leveling", pvpsurvival = "pvpsurvival", pvpburst = "pvpburst", none = "none" }

function G.Label(key) local g = G.GOALS[key] return g and g.label or tostring(key) end
function G.Short(key) local g = G.GOALS[key] return g and g.short or tostring(key) end

-- What a gain counts, for a list's foot line ("Gain: <words> with the item against what you wear
-- now"): one line per measured goal, read from the main goal.
G.GAIN_WORDS = {
    damage = "your damage",
    survival = "how many swings you take to die",
    leveling = "how many mobs of your level you kill per hour",
}
local FOOT = {}
-- The foot line for a gain list: (approx mark) -> text, one string per goal and mark (kept).
function G.GainFoot(mark)
    local key = G.Main()
    local words = G.GAIN_WORDS[key] or G.GAIN_WORDS.damage
    local byMark = FOOT[words]
    if not byMark then byMark = {} FOOT[words] = byMark end
    local text = byMark[mark]
    if not text then
        text = "Gain: " .. words .. " with the item against what you wear now; " .. mark .. " = estimated from your stat weights."
        byMark[mark] = text
    end
    return text
end

-- The title bar's button text: "For: Survival (tank) + Damage".
-- "(pinned)" follows a single Damage goal played as a picked spec or rotation (with a second goal the
-- bar has no room: the menu's "Played as" row says it, D-2023).
function G.ButtonText()
    local main = G.Main()
    local second = G.Second()
    if not second and main == "damage" and G.PlayedAs() then return "For: Damage (pinned)" end
    return "For: " .. (second and G.Short(main) or G.Label(main)) .. (second and ("  + " .. G.Short(second)) or "")
end

-- The Goal menu (Style.OpenDropdown rows): Automatic with what it picks, then the goals under
-- Group / Solo / PvP (a goal without a measure is a row marked "? not yet", its reason in the
-- row's tooltip, no pick), then the foot row "Also show: X ›", which opens its own short menu in
-- the same place (reopen(items)) with "‹ Back to Goal" at its foot. onPick(kind, key) runs after
-- a pick (the page redraws). hex: { muted, unknown, brass } colour codes.
function G.MenuItems(onPick, hex, reopen)
    hex = hex or {}
    local muted, unknown, brass = hex.muted or "", hex.unknown or "", hex.brass or ""
    local main, auto = G.Main()
    local items = {}
    local autoKey, why = G.Auto()
    items[#items + 1] = { label = "Automatic  " .. muted .. G.Short(autoKey) .. "|r", selected = auto,
        tooltip = { "Automatic", (why:gsub("^now: ", "Now ")) .. ". It moves with your level and talents; a goal you pick never does." },
        pick = function() G.Set("auto") if onPick then onPick("goal", "auto") end end }
    -- "Also show" sits second, not at the foot: the shared menu shows about ten rows before it
    -- scrolls, and a foot row would start out of sight.
    local second = G.Second()
    items[#items + 1] = { label = "Also show:  " .. muted .. (second and G.Short(second) or "None") .. "|r  \226\128\186",
        tooltip = { "Also show", "One more goal's figure beside the main one. Survival (tank) shows Damage beside it unless you pick another." },
        pick = reopen and function() reopen(G.AlsoItems(onPick, hex, reopen)) end or nil }
    -- "Played as" while Damage is shown (the main or the second goal): the simulator's spec and rotation.
    if main == "damage" or second == "damage" then
        items[#items + 1] = { label = "Played as:  " .. muted .. G.PlayedLabel() .. "|r  \226\128\186",
            tooltip = { "Played as", "The spec and rotation the Damage figure is played with. Auto: your talents' spec, "
                .. "and the rotation that does the most damage in each run." },
            pick = reopen and function() reopen(G.PlayedItems(onPick, hex, reopen)) end or nil }
    end
    -- A divider sets the two rows above off from the goal groups (Design G1-2).
    items[#items + 1] = { label = muted .. "\226\148\128\226\148\128\226\148\128\226\148\128\226\148\128\226\148\128\226\148\128\226\148\128\226\148\128\226\148\128\226\148\128\226\148\128|r" }
    for _, grp in ipairs(G.GROUPS) do
        local any = false
        for _, key in ipairs(G.ORDER) do
            local g = G.GOALS[key]
            if g.group == grp[1] and G.Offered(key) then
                if not any then items[#items + 1] = { label = brass .. grp[2] .. "|r" } any = true end
                local ok, reason = G.Measured(key)
                if ok then
                    items[#items + 1] = { label = "   " .. g.label, selected = not auto and main == key,
                        pick = function() G.Set(key) if onPick then onPick("goal", key) end end }
                else
                    items[#items + 1] = { label = "   " .. muted .. g.label .. "|r  " .. unknown .. "? not yet|r",
                        tooltip = { g.label, "Not measured yet: " .. tostring(reason) .. ". It cannot be picked until it is." } }
                end
            end
        end
    end
    return items
end

-- The "Also show" menu: None, then every other goal with a measure; "‹ Back to Goal" at its foot.
function G.AlsoItems(onPick, hex, reopen)
    hex = hex or {}
    local main = G.Main()
    local second = G.Second()
    local items = { { label = (hex.brass or "") .. "Also show|r" } }
    items[#items + 1] = { label = "   None", selected = second == nil,
        pick = function() G.Set2("none") if onPick then onPick("goal2", "none") end end }
    for _, key in ipairs(G.ORDER) do
        if key ~= main and G.Offered(key) and G.Measured(key) then
            items[#items + 1] = { label = "   " .. G.Label(key), selected = second == key,
                pick = function() G.Set2(key) if onPick then onPick("goal2", key) end end }
        end
    end
    items[#items + 1] = { label = (hex.muted or "") .. "\226\128\185 Back to Goal|r",
        pick = reopen and function() reopen(G.MenuItems(onPick, hex, reopen)) end or nil }
    return items
end

---------------------------------------------------------------------------
-- Played as (plan §3): the simulator's spec and rotation for the Damage goal
---------------------------------------------------------------------------
-- Saved per character as lootPlayedAs = { damage = { spec, variant } } (per goal; phase 1 has one
-- simulated goal). No spec = Auto: your talents' spec, and the rotation that does the most damage
-- in each run. A rotation is always pinned with its spec. A spec picked on Best in Slot before
-- goals (bisSpec) reads as the Damage pin until the first pick here replaces it: nothing is
-- written while gains are read (D-2021). Every run and every gain reads it (Loot.SimOpts,
-- LootBis.SimOptions); a rotation the model does not list for you is never run (Sim.HasVariant).
local function PlayedAs()
    local o = PageOption("lootPlayedAs")
    local d = type(o) == "table" and o.damage
    if type(d) == "table" then
        local spec = type(d.spec) == "string" and d.spec ~= "" and d.spec or nil
        return spec, (spec and type(d.variant) == "string" and d.variant ~= "") and d.variant or nil
    end
    if o == nil then
        local b = PageOption("bisSpec")
        if type(b) == "string" and b ~= "" then return b, nil end
    end
    return nil, nil
end
function G.PlayedAs()
    local g = G.Gen()
    if playedGen ~= g then playedSpec, playedVariant = PlayedAs() playedGen = g end
    return playedSpec, playedVariant
end

local function Model()
    local Sim = ns.Sim
    return Sim and Sim.ModelFor and Sim.ModelFor(Class()) or nil
end

-- Pin the spec (nil = Auto) and its rotation (nil = the best each run). true, or false + why.
function G.SetPlayedAs(spec, variant)
    if spec == nil and variant ~= nil then return false, "a rotation needs its spec" end
    local model = Model()
    if spec ~= nil and not (model and type(model.specs) == "table" and model.specs[spec]) then
        return false, "not a spec of your class"
    end
    if variant ~= nil then
        local found = false
        for _, s in ipairs(G.PlayedSpecs()) do
            if s.key == spec then for _, v in ipairs(s.variants) do if v.key == variant then found = true end end end
        end
        if not found then return false, "not a rotation of that spec" end
    end
    PageOption("lootPlayedAs", { damage = { spec = spec, variant = variant } })
    if PageOption("bisSpec") then PageOption("bisSpec", false) end   -- the pin lives here now
    local Sim = ns.Sim
    if Sim and Sim.Invalidate then Sim.Invalidate() end
    Changed()
    return true
end

-- Your class's specs and each one's rotations, as the simulator lists them for you (your off
-- hand and talents decide some lists): { { key, label, variants = { { key, label }, ... } }, ... }.
-- Read when the menu opens (a click), never while gains are read.
function G.PlayedSpecs()
    local model = Model()
    local out = {}
    if not (model and type(model.specs) == "table") then return out end
    local Sim = ns.Sim
    local base
    if Sim and Sim.CurrentSetup then
        local ok, setup = pcall(Sim.CurrentSetup, nil)
        if ok and type(setup) == "table" then base = setup end
    end
    local keys = {}
    for k in pairs(model.specs) do keys[#keys + 1] = k end
    table.sort(keys)
    local probe = { model = model, oh = base and base.oh, talents = base and base.talents, level = base and base.level }
    for _, k in ipairs(keys) do
        probe.spec = k
        local vs = {}
        local ok, list = false, nil
        if type(model.Variants) == "function" then ok, list = pcall(model.Variants, probe) end
        for _, v in ipairs(ok and type(list) == "table" and list or EMPTY_LIST) do
            if type(v) == "table" and type(v[1]) == "string" then
                vs[#vs + 1] = { key = v[1], label = type(v[2]) == "string" and v[2] or v[1] }
            end
        end
        G.ShortRotations(vs)
        out[#out + 1] = { key = k, label = tostring(model.specs[k]), variants = vs }
    end
    return out
end

-- Rotations of one spec whose names differ only past where a menu row cuts them ("Bloodthirst,
-- Whirlwind, Heroic Strike over 40 rage" / "... over 60 rage") get a short name that starts three words
-- before the first word that differs: "…Heroic Strike over 40 rage" (Design G2A-4). v.short, else none.
G.ROW_CUT = 34
local function Words(text)
    local w = {}
    for word in tostring(text):gmatch("%S+") do w[#w + 1] = word end
    return w
end
function G.ShortRotations(vs)
    if #vs < 2 then return end
    local words = {}
    for i, v in ipairs(vs) do words[i] = Words(v.label) end
    for i, v in ipairs(vs) do
        -- The first word where this name differs from any other in the spec.
        local diff
        for j = 1, #vs do
            if j ~= i then
                local n = 1
                while words[i][n] and words[i][n] == words[j][n] do n = n + 1 end
                if not diff or n > diff then diff = n end
            end
        end
        local head = table.concat(words[i], " ", 1, math.max(0, (diff or 1) - 1))
        if diff and #head > G.ROW_CUT then
            v.short = "\226\128\166" .. table.concat(words[i], " ", math.max(1, diff - 3))
        end
    end
end

-- The menu row's words: "Auto", "Fury" or "Fury, own rotation".
function G.PlayedLabel()
    local spec, variant = G.PlayedAs()
    if not spec then return "Auto" end
    local model = Model()
    local label = model and type(model.specs) == "table" and model.specs[spec] or spec
    return tostring(label) .. (variant and ", own rotation" or "")
end

-- The "Played as" menu: Auto, then each spec (its best rotation) with its rotations under it when
-- it has more than one; "‹ Back to Goal" at its foot. Wider than the button: rotation names are long
-- (a cut name has its whole text in the row's tooltip).
G.PLAYED_WIDTH = 330
function G.PlayedItems(onPick, hex, reopen)
    hex = hex or {}
    local muted, brass = hex.muted or "", hex.brass or ""
    local spec, variant = G.PlayedAs()
    local items = { width = G.PLAYED_WIDTH }
    items[1] = { label = brass .. "Played as|r  " .. muted .. "for Damage|r" }
    local function Pick(s, v)
        return function()
            G.SetPlayedAs(s, v)
            if onPick then onPick("playedAs", s) end
        end
    end
    items[#items + 1] = { label = "   Auto  " .. muted .. "your talents, best rotation|r", selected = spec == nil,
        tooltip = { "Auto", "Your talents' spec, and the rotation that does the most damage in each run." },
        pick = Pick(nil, nil) }
    for _, sp in ipairs(G.PlayedSpecs()) do
        local several = #sp.variants > 1
        items[#items + 1] = { label = "   " .. sp.label .. (several and ("  " .. muted .. "best rotation|r") or ""),
            selected = spec == sp.key and variant == nil,
            tooltip = { sp.label, several and "Played as " .. sp.label .. " whatever your talents, with the rotation "
                .. "that does the most damage in each run." or ("Played as " .. sp.label .. " whatever your talents.") },
            pick = Pick(sp.key, nil) }
        if several then
            for _, v in ipairs(sp.variants) do
                items[#items + 1] = { label = "      " .. (v.short or v.label), selected = spec == sp.key and variant == v.key,
                    tooltip = { sp.label .. ": this rotation", v.label }, pick = Pick(sp.key, v.key) }
            end
        end
    end
    items[#items + 1] = { label = muted .. "\226\128\185 Back to Goal|r",
        pick = reopen and function() reopen(G.MenuItems(onPick, hex, reopen)) end or nil }
    return items
end

---------------------------------------------------------------------------
-- Survival (tank): swings to die (plan §2)
---------------------------------------------------------------------------
-- Your health over the expected damage of one enemy swing, after armor and the single-roll attack
-- table (miss, dodge, parry, block, crit, crushing, hit) against a level-matched attacker (the
-- same target as the simulator's: your level outside instances, a boss's inside). One pass, no
-- fights: a formula, "exact" in the plan's words, with the rules below still [VERIFY] on Forever.
-- Block value is not counted (it needs the attacker's swing size, which no table gives): an item
-- that changes it is marked partly unknown. A hidden input is "?", never a guess.
G.RULES = {
    "[VERIFY] 10 health per Stamina",
    "[VERIFY] Agility per 1% dodge as per 1% crit (20 at level 60, scaled by level)",
    "[VERIFY] each Defense point: 0.04% miss, dodge, parry and block, 0.04% less crit taken",
    "[VERIFY] crushing blows: 2% per weapon skill over your level's, less 15%",
    "[VERIFY] item defense, dodge, parry and block read as points and percents",
    "[VERIFY] armor talents (Toughness, Thick Hide) not counted",
}
G.BEAR_ARMOR = { dire = 4.6, bear = 2.8 }   -- item armor in Dire Bear / Bear Form (Classic) [VERIFY]

local DEF_KEYS = {
    ITEM_MOD_STAMINA_SHORT = "sta", ITEM_MOD_AGILITY_SHORT = "agi", ITEM_MOD_STRENGTH_SHORT = "str",
    RESISTANCE0_NAME = "armor", ITEM_MOD_EXTRA_ARMOR_SHORT = "xarmor", ITEM_MOD_HEALTH_SHORT = "hp",
    ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = "def", ITEM_MOD_DODGE_RATING_SHORT = "dodge",
    ITEM_MOD_PARRY_RATING_SHORT = "parry", ITEM_MOD_BLOCK_RATING_SHORT = "block", ITEM_MOD_BLOCK_VALUE_SHORT = "bv",
    -- Leveling: Spirit (health while resting) and the mana stats it does not count yet.
    ITEM_MOD_SPIRIT_SHORT = "spi", ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_MANA_REGENERATION_SHORT = "mp5",
    ITEM_MOD_POWER_REGEN0_SHORT = "mp5", ITEM_MOD_MANA_SHORT = "mana",
}
G.DEF_KEYS = DEF_KEYS
local EMPTY = {}

-- An item's defensive stats ({ sta, agi, armor, def, dodge, parry, block, bv, ... }, zeros left
-- out), or nil + "loading" / "secret" / "unreadable".
function G.ItemStats(id, link)
    if not id then return nil, "unreadable" end
    local Sim = ns.Sim
    if Sim and Sim.ClientHas and not Sim.ClientHas(id, link) then return nil, "loading" end
    local fn = (C_Item and C_Item.GetItemStats) or GetItemStats
    if type(fn) ~= "function" then return nil, "unreadable" end
    local ok, t = pcall(fn, link or ("item:" .. id))
    if not ok then return nil, "unreadable" end
    if S.IsSecret(t) then return nil, "secret" end
    local out = {}
    if type(t) ~= "table" then return out end
    for k, v in pairs(t) do
        if S.IsSecret(k) or S.IsSecret(v) then return nil, "secret" end
        local key, n = DEF_KEYS[k], tonumber(v)
        if key and n and n ~= 0 then out[key] = (out[key] or 0) + n end
    end
    return out
end

-- Is item `id` a shield (Sim.WeaponKind's word for it)?
-- Armor kinds by weight (the game's armor subclasses), for the lighter-armor note (look §7).
G.ARMOR_KIND = { [1] = "Cloth", [2] = "Leather", [3] = "Mail", [4] = "Plate" }
-- An item's armor kind (1-4), or nil: not body armor, or the game did not say.
function G.ArmorKind(id)
    if id == nil then return nil end
    local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if type(instant) ~= "function" then return nil end
    local ok, _, _, _, _, _, classID, sub = pcall(instant, id)
    if not ok or S.IsSecret(classID) or S.IsSecret(sub) then return nil end
    if classID == 4 and type(sub) == "number" and G.ARMOR_KIND[sub] then return sub end
    return nil
end

-- "Mail: lighter than the plate you wear. Its Survival already counts the lower armor.", or nil.
function G.LighterLine(g)
    if type(g) ~= "table" or not g.lighter then return nil end
    return g.lighter .. ": lighter than the " .. tostring(g.lighterThan):lower() .. " you wear. Its Survival already counts the lower armor."
end

local function IsShield(id, link)
    local Sim = ns.Sim
    return Sim and Sim.WeaponKind and Sim.WeaponKind(link or id) == "shield" or false
end
G.IsShield = IsShield

-- You now, from the game: { hp, armor, def, dodge, parry, block (nil without a shield), level,
-- class, armorMult } or nil + "survivalInput" (an input the game hid or did not give).
function G.Base()
    local p = {}
    p.level = Level()
    p.hp = tonumber((S.Call(UnitHealthMax, "player")))
    p.armor = tonumber((select(2, S.CallMulti(2, UnitArmor, "player"))))
    local base, mod = S.CallMulti(2, UnitDefense, "player")
    if tonumber(base) then p.def = base + (tonumber(mod) or 0) end
    p.dodge = tonumber((S.Call(GetDodgeChance)))
    p.parry = tonumber((S.Call(GetParryChance)))
    local wl = GetInventoryItemLink and S.Call(GetInventoryItemLink, "player", 17)
    p.shield = type(wl) == "string" and IsShield(tonumber(wl:match("item:(%d+)")), wl) or false
    if p.shield then p.block = tonumber((S.Call(GetBlockChance))) end
    p.class = Class()
    -- Spirit (the effective value): Leveling's rest; Survival does not read it.
    p.spi = tonumber((select(2, S.CallMulti(2, UnitStat, "player", 5))))
    if not (p.level and p.hp and p.hp > 0 and p.armor and p.def and p.dodge and p.parry and (p.block or not p.shield)) then
        return nil, "survivalInput"
    end
    -- A druid's item armor counts many times over in bear form (the spec is Feral (Bear) when
    -- Survival is your goal): Dire Bear Form from level 40.
    p.armorMult = 1
    if p.class == "DRUID" then p.armorMult = p.level >= 40 and G.BEAR_ARMOR.dire or G.BEAR_ARMOR.bear end
    -- Agility per 1% dodge: the class's Agility per 1% crit (Sim data), scaled by level below 60.
    local Sim = ns.Sim
    local data = Sim and Sim.ClientData and select(2, Sim.ClientData())
    local cs = data and data.classStats and data.classStats[p.class or ""]
    p.agiPerDodge = cs and cs.agiPerCrit60 and cs.agiPerCrit60 * max(1, p.level) / 60 or nil
    return p
end

-- The attack table against `p` from an attacker of level `att`: the expected damage of one swing
-- as a share of a plain hit after armor, and the table's parts (for the item detail).
function G.Swing(p, att)
    local skill, own = att * 5, p.level * 5
    local diff = skill - own
    local parts = {}
    -- GetDodgeChance and friends already count your defense against your own level.
    local miss = max(0, 5 + (p.def - skill) * 0.04)
    local dodge = max(0, p.dodge - diff * 0.04)
    local parry = max(0, (p.parry or 0) - diff * 0.04)
    local block = p.block and max(0, p.block - diff * 0.04) or 0
    local crit = max(0, 5 + (skill - p.def) * 0.04)
    local crush = max(0, diff * 2 - 15)
    local left = 100
    local function Take(v) v = min(v, left) left = left - v return v end
    parts.miss, parts.dodge, parts.parry, parts.block = Take(miss), Take(dodge), Take(parry), Take(block)
    parts.crit, parts.crush = Take(crit), Take(crush)
    parts.hit = left
    local ar = 0
    local Sim = ns.Sim
    if Sim and Sim.ArmorReduction then ar = Sim.ArmorReduction(p.armor, att) end
    parts.armor = ar
    local share = (parts.hit + parts.block + parts.crit * 2 + parts.crush * 1.5) / 100 * (1 - ar)
    return share, parts
end

-- Swings to die for `p` against level `att` (nil when nothing reaches you).
function G.SwingsToDie(p, att)
    local share, parts = G.Swing(p, att)
    if share <= 0 then return nil, parts end
    return p.hp / share, parts
end

-- `p` with item stats `new` in place of `old` (both from G.ItemStats). shield: the shield you
-- would hold after the swap (true / false), nil = as now.
function G.Apply(p, new, old, shield)
    new, old = new or EMPTY, old or EMPTY
    local function D(k) return (new[k] or 0) - (old[k] or 0) end
    local q = {}
    for k, v in pairs(p) do q[k] = v end
    local dagi, ddef = D("agi"), D("def")
    q.hp = p.hp + 10 * D("sta") + D("hp")
    q.armor = max(0, p.armor + p.armorMult * D("armor") + D("xarmor") + 2 * dagi)
    q.def = p.def + ddef
    q.dodge = p.dodge + D("dodge") + 0.04 * ddef + (p.agiPerDodge and p.agiPerDodge > 0 and dagi / p.agiPerDodge or 0)
    q.parry = p.parry + D("parry") + 0.04 * ddef
    local has = shield
    if has == nil then has = p.shield end
    if has then
        -- A shield where you held none: the base 5% and your defense's share.
        local now = p.block or (5 + (p.def - p.level * 5) * 0.04)
        q.block = now + D("block") + 0.04 * ddef
    else
        q.block = nil
    end
    q.shield = has
    return q
end

-- The gain in % of your swings to die: (pct, before, after) or nil + why.
function G.SurvivalPct(p, q, att)
    local a = G.SwingsToDie(p, att)
    local b = G.SwingsToDie(q, att)
    if not a or not b or a <= 0 then return nil, "survivalInput" end
    return (b / a - 1) * 100, a, b
end

-- The attacker's level: the simulator's target (Sim.TargetOf), your level plus its offset.
function G.AttackerLevel(p)
    local Sim, L = ns.Sim, ns.Loot
    local off, known = 0, true
    if Sim and Sim.TargetOf then off, known = Sim.TargetOf(L and L.SimOpts and L.SimOpts() or nil) end
    return p.level + (off or 0), known
end

-- "effective health 13,403 → 13,939 · formula, exact": your health over the share of a plain hit
-- one swing deals after armor and the table, the same ratio as swings to die (whose swing size
-- no table gives, so it is never shown as a count of swings).
local function Thousands(n)
    local s = tostring(floor(n + 0.5))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end
function G.SwingsLine(g)
    if type(g) ~= "table" or not g.swings then return nil end
    return "effective health " .. Thousands(g.swings[1]) .. " \226\134\146 " .. Thousands(g.swings[2])
        .. "  \194\183  formula, exact"
end

---------------------------------------------------------------------------
-- Leveling (solo): mobs per hour (plan §2, phase 2)
---------------------------------------------------------------------------
-- One mob of your level after another: the time to kill it (its health over your simulated DPS),
-- the time to eat back what it dealt you (its damage per second through your Survival table,
-- over the kill), and a fixed time to find and pull the next one. The gain is the change in mobs
-- per hour. Your damage comes from the Damage goal's own gain (the simulator, or the estimate
-- from your stat weights), so everything it does not know stays unknown here too.
-- Not counted yet: mana (a caster drinks as well as eats: Intellect, Spirit's mana and mana per
-- 5 seconds mark a mana user's gain partly unknown), druid forms' armor, pets, pulling more
-- than one mob.
-- Short (a tooltip widens to its longest line, Design LV-1): the tooltip says the first and
-- "(N more in Loot settings)"; G.LEVEL_HELP is the full list with its sources (Loot settings, Goals).
G.LEVEL_RULES = {
    "[VERIFY] one mob at a time, 10 s between pulls",
    "[VERIFY] typical mob health and damage for your level",
    "[VERIFY] vendor food and Spirit regen while sitting",
    "[VERIFY] mana not counted yet",
}
-- Loot settings, Goals (Design LV-3): one short line per goal, Leveling's assumptions one per
-- line (the tooltip's "(N more in Loot settings)" points at a list you can count), then mana.
G.GOAL_HELP = {
    { "Damage", "the simulator's damage per second." },
    { "Survival (tank)", "how many swings of a level-matched attacker it takes to drop you." },
    { "Leveling", "how many mobs of your level you kill per hour, rests included. It assumes, not yet confirmed in game:" },
}
G.LEVEL_HELP = {
    "one mob at a time, and 10 seconds from a kill to the next pull",
    "typical mob health and damage for your level (the middle value of each level's normal creatures in the CMaNGOS 1.12 database)",
    "the best vendor food for your level plus Spirit's health regen while sitting (CMaNGOS)",
    "Stamina adds nothing, because every hit is eaten back",
}
G.MANA_HELP = "Mana is not counted yet: a caster's swap that moves Intellect, Spirit or mana shows +?."
G.BETWEEN = 10       -- seconds from one kill to the next pull [VERIFY]
G.SIT_REGEN = 1.5    -- out-of-combat health regen while sitting (CMaNGOS Player::RegenerateHealth)
-- Health per second from Spirit out of combat (CMaNGOS Unit::OCTRegenHPPerSpirit): { per Spirit, base }.
G.SPIRIT_HP = {
    DRUID = { 0.11, 1 }, HUNTER = { 0.43, -5.5 }, MAGE = { 0.11, 1 }, PALADIN = { 0.25, 0 }, PRIEST = { 0.15, 1.4 },
    ROGUE = { 0.84, -13 }, SHAMAN = { 0.28, -3.6 }, WARLOCK = { 0.12, 1.5 }, WARRIOR = { 1.26, -22.6 },
}
-- The classes that spend mana (their mana stats are not counted yet).
G.MANA_CLASS = { DRUID = true, HUNTER = true, MAGE = true, PALADIN = true, PRIEST = true, SHAMAN = true, WARLOCK = true }

-- BEGIN generated by tools/gen_leveling.py (do not edit by hand)
-- Mob health and damage per second by level (index = level): normal creatures, CMaNGOS Classic DB
-- medians made non-decreasing; vendor food: { required level, health per second while eating }.
-- Sources and refresh: docs/DATA.md "Leveling goal".
G.MOB_HP = { 42, 55, 71, 86, 102, 120, 137, 156, 176, 198, 222, 247, 273, 300, 328, 356, 386, 417, 449, 484, 542, 584, 629, 677, 726, 826, 882, 940, 998, 1052, 1217, 1278, 1343, 1407, 1476, 1688, 1766, 1845, 1929, 2015, 2282, 2377, 2471, 2566, 2660, 2998, 2998, 3221, 3340, 3460, 3873, 4007, 4126, 4126, 4126, 4126, 4126, 4126, 4126, 4126 }
G.MOB_DPS = { 1.6, 2.1, 2.1, 2.6, 3.7, 4.9, 5.0, 5.0, 5.9, 9.2, 9.2, 9.2, 9.2, 9.2, 10.4, 10.5, 10.5, 12.5, 12.8, 14.7, 16.3, 16.3, 17.9, 19.2, 19.2, 22.9, 22.9, 22.9, 23.2, 25.3, 25.3, 26.9, 27.7, 28.8, 30.9, 31.2, 33.3, 33.6, 34.9, 37.0, 37.9, 39.2, 40.2, 41.6, 44.0, 45.3, 46.4, 47.4, 49.6, 51.7, 53.0, 53.3, 56.2, 56.5, 66.7, 66.7, 66.7, 66.7, 66.7, 78.5 }
G.FOOD = { { 1, 3.4 }, { 5, 11.6 }, { 15, 23.0 }, { 25, 32.4 }, { 35, 46.4 }, { 45, 71.6 } }
-- END generated by tools/gen_leveling.py

-- Health per second while resting at `level`: the food you can buy, plus Spirit's regen sitting.
function G.RestRate(p)
    local food = 0
    for _, f in ipairs(G.FOOD) do if p.level >= f[1] then food = f[2] end end
    local sp = G.SPIRIT_HP[p.class or ""]
    local spirit = (sp and p.spi) and max(0, p.spi * sp[1] + sp[2]) * G.SIT_REGEN or 0
    return food + spirit
end

-- Mobs per hour for `p` (G.Base, Spirit read) dealing `dps` against a mob of your level:
-- (mobs per hour, kill seconds, rest seconds) or nil.
function G.MobsPerHour(p, dps)
    local lvl = p.level and max(1, min(#G.MOB_HP, floor(p.level)))
    if not (lvl and dps and dps > 0 and p.hp and p.hp > 0) then return nil end
    local kill = G.MOB_HP[lvl] / dps
    local share = G.Swing(p, p.level)
    local rate = G.RestRate(p)
    if rate <= 0 then return nil end
    local rest = kill * G.MOB_DPS[lvl] * share / rate
    return 3600 / (kill + rest + G.BETWEEN), kill, rest
end

-- `p` for Leveling: you, as you fight solo (a druid's item armor counts once: forms not counted).
function G.LevelBase(base)
    if not base or base.spi == nil then return nil, "levelingInput" end
    if base.armorMult == 1 then return base end
    local q = {}
    for k, v in pairs(base) do q[k] = v end
    q.armorMult = 1
    return q
end

-- `q` (G.Apply) with the swap's Spirit.
function G.ApplySpirit(q, p, new, old)
    q.spi = p.spi + ((new and new.spi) or 0) - ((old and old.spi) or 0)
    return q
end

-- Does a swap move a stat Leveling does not count yet (mana, for a class that uses it)?
function G.ManaUncounted(p, new, old)
    if not G.MANA_CLASS[p.class or ""] then return false end
    for _, k in ipairs({ "int", "mp5", "mana" }) do
        if ((new and new[k]) or 0) ~= ((old and old[k]) or 0) then return true end
    end
    -- Spirit's health part is counted, its mana part is not.
    return ((new and new.spi) or 0) ~= ((old and old.spi) or 0)
end
G.MANA_NC = "its mana is not counted yet"

-- "mobs per hour 41.2 → 43.0 · kill 18 s, rest 9 s"
function G.MobsLine(g)
    if type(g) ~= "table" or not g.mph then return nil end
    local m = g.mph
    return string.format("mobs per hour %.1f \226\134\146 %.1f  \194\183  kill %.0f s, rest %.0f s", m[1], m[2], m[3], m[4])
end
-- The measure's line under a gain: effective health (Survival) or mobs per hour (Leveling).
function G.MeasureLine(g)
    if type(g) ~= "table" then return nil end
    if g.swings then return G.SwingsLine(g) end
    if g.mph then return G.MobsLine(g) end
    return nil
end

---------------------------------------------------------------------------
-- Home: once when the talents' goal moves (plan §3, look §1)
---------------------------------------------------------------------------
-- The talents' pick last seen is kept per character (lootGoalSeen). When it changes: with
-- Automatic, Loot now rates by the new goal; with a picked goal, it still rates by that one. Said
-- once on Home (its one-time note strip, never a popup, never in combat). A pick without a measure
-- yet (Healing) is not news: nothing changes. Read only once the gains have read you (their memo
-- exists): Home never builds the simulator's print itself (D-2025).
local NOTE = { key = "lootGoal", headline = "", sub = "" }
G.HOME_NOTE = NOTE
function G.NoticeDue()
    if (InCombatLockdown and InCombatLockdown()) or (ns.InCombat and ns.InCombat()) then return false end
    local Data = ns.Data
    if not (Data and Data.Peek and Data.Peek("lootGain")) then return false end
    local c = Class()
    if not c then return false end
    -- Leveling (phase 2): the Automatic goal moves to it below the level cap, and off it at the
    -- cap. The Automatic goal last rated by is kept (lootGoalAuto); a character that never saw
    -- Leveling as its goal is told once when it arrives.
    local main, auto = G.Main()
    if auto then
        local seenA = PageOption("lootGoalAuto")
        if seenA ~= main then
            if main == "leveling" then
                NOTE.headline = "Loot now rates gear for Leveling"
                NOTE.sub = "Below level " .. G.LEVEL_CAP .. ", gains count how many mobs of your level you kill per hour, rests included."
                return true
            elseif seenA == "leveling" then
                NOTE.headline = "Loot now rates gear for " .. G.Label(main)
                NOTE.sub = "You reached level " .. G.LEVEL_CAP .. ": the Automatic goal follows your talents again."
                return true
            end
            PageOption("lootGoalAuto", main)   -- a move between talents' picks: said below
        end
        if main == "leveling" then return false end   -- the talents do not move Leveling
    end
    if not (G.TANK_SPEC[c] or G.HEAL_SPEC[c]) then return false end   -- one goal: nothing to move
    local pick = G.TalentsPick()
    if not G.Measured(pick) then return false end
    local seen = PageOption("lootGoalSeen")
    if seen == nil then PageOption("lootGoalSeen", pick) return false end   -- the first look: the baseline
    if seen == pick then return false end
    if not auto and main == pick then PageOption("lootGoalSeen", pick) return false end   -- your pick already
    if auto then
        NOTE.headline = "Loot now rates gear for " .. G.Label(main)
        NOTE.sub = "Your talents changed, and the Automatic goal follows them. Pick a goal in Loot's title bar to keep one."
    else
        NOTE.headline = "Your talents now point to " .. G.Label(pick)
        NOTE.sub = "Loot still rates gear for " .. G.Label(main) .. ", the goal you picked."
    end
    return true
end
function G.NoticeSeen()
    PageOption("lootGoalSeen", G.TalentsPick())
    local main, auto = G.Main()
    if auto then PageOption("lootGoalAuto", main) end
end
NOTE.shown = G.NoticeDue
NOTE.buttons = {
    { label = "Change", width = 80, onClick = function()
        G.NoticeSeen()
        if ns.Nav and ns.Nav.Go then ns.Nav.Go("loot", "foryou") end
        local UI = ns.LootUI
        if UI and UI.OpenGoalMenu then UI.OpenGoalMenu() end
    end },
    { label = "Got it", width = 80, onClick = function() G.NoticeSeen() end },
}
if ns.Nav and ns.Nav.AddHomeNote then ns.Nav.AddHomeNote(NOTE) end
