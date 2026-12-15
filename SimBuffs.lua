-- TALOD - SimBuffs: buff switches for a simulation (setup.mods).
--
-- What a run may count on top of your gear: consumables (flasks, elixirs,
-- food, weapon oils and stones, scrolls, juju and Blasted Lands items,
-- potions used in the fight), world buffs, party buffs and target debuffs.
-- Every number comes from the client's own spell tables (SimData.lua, the
-- "buff switches" section of tools/gen_sim.py); which switch goes with which
-- (one flask, the elixir rule, one temporary enchant per hand, Windfury Totem
-- taking the main hand, one major armor debuff) and the presets are ours,
-- each with its source in docs/DATA.md ("Buff switches").
--
-- Presets (Sim.CurrentSetup({ mods = ... }), Sim.Fingerprint({ mods = ... })):
--   none     "None (your own gear)": the default and the behaviour before the
--            switches: the buffs you have are taken off your sheet.
--   current  "Your current buffs": what the game reports active stays on the
--            sheet (labelled "with your current buffs").
--   raid     "Raid ready": your buffs off, then a typical raid set for your
--            role (melee / ranged / caster) and faction.
--   custom   your buffs off, then the switches in `on` (key -> true).
-- The preset and its switches are part of the fingerprint, and every result
-- names its preset (result.preset, Sim.LastRun / Gain / Weights .preset).
--
-- The Loot page keeps the choice in the `loot` store's free `opts` table:
--   opts.simBuffs = { preset = "none" | "current" | "raid" | "custom", on = { [key] = true } }
-- A planner (hand-built setup) calls Sim.Buffs.Apply(setup, mods) after
-- Sim.BuildSetup. Nothing here reads the game in a fight.
local ADDON_NAME, ns = ...
local Sim = ns.Sim
if not Sim then return end

local B = {}
Sim.Buffs = B

local max = math.max
local S = ns.Secret
local HIT = Sim.HIT
local PRIMARY = { "str", "agi", "sta", "int", "spi" }

B.PRESETS = { "none", "current", "raid", "custom" }
B.PRESET_LABELS = { none = "None (your own gear)", current = "Your current buffs", raid = "Raid ready", custom = "Custom" }

-- Why a switch did not apply (setup.mods.dropped[key]), as the page shows it.
B.WHY = {
    client = "not on this client",
    faction = "your faction cannot get it",
    own = "you give it yourself",
    weapon = "no weapon it fits",
    power = "you do not use that resource",
    stack = "does not stack with another switch",
    ownOnly = "only its caster's own damage on this client",
    form = "not in your shapeshift form",
    raid = "no effect inside a raid instance",
}
-- Reasons shown as a muted note rather than a why-line (the switch still works elsewhere).
B.WHY_MUTED = { raid = true }

-- Switches the generated tables do not hold yet, by the client's own text. Forever: Might of
-- Stormwind (spell 460939, a 1-hour world buff; its tooltip on 1.60.1.70938: +300 health, 15 %
-- haste to all spells and attacks, 10 mana every 5 s, no effect while in a raid instance).
local HAND = {
    forever = {
        { meta = { key = "mightOfStormwind", label = "Might of Stormwind", cat = "world", faction = "Alliance", noRaid = true,
            spell = 460939, forever = 460939 },
          data = { id = 460939, m = { haste = 15, castHaste = 15, mp5 = 10, health = 300 }, dur = 3600000 } },
    },
}
local function HandList() return HAND[ns.IS_FOREVER and "forever" or "era"] or {} end
B.HAND = HAND

---------------------------------------------------------------------------
-- Data
---------------------------------------------------------------------------
local metaCache
-- Every switch's meta in list order: the generated list, then this client's hand entries.
local metaList, metaListOf
local function MetaList()
    local _, all = Sim.ClientData()
    if metaListOf ~= all or not metaList then
        -- Built once per data table (the page lists the switches at every draw).
        metaList, metaListOf = {}, all
        for _, m in ipairs(all and all.switchList or {}) do metaList[#metaList + 1] = m end
        for _, h in ipairs(HandList()) do metaList[#metaList + 1] = h.meta end
    end
    return metaList
end
B.MetaList = MetaList
local function Meta(key)
    if not metaCache then
        metaCache = {}
        for i, m in ipairs(MetaList()) do
            metaCache[m.key] = m
            m.order = i
        end
    end
    return metaCache[key]
end
B.Meta = Meta

local function Switch(key)
    local c = Sim.ClientData()
    local d = c and c.switches and c.switches[key]
    if d then return d end
    for _, h in ipairs(HandList()) do if h.meta.key == key then return h.data end end
    return nil
end
B.Switch = Switch

-- Are you inside a raid instance (GetInstanceInfo's kind)? false when the game does not say.
local function InRaid()
    if type(GetInstanceInfo) ~= "function" then return false end
    local ok, _, kind = pcall(GetInstanceInfo)
    return ok and kind == "raid" or false
end
B.InRaid = InRaid

local function Rule()
    local _, all = Sim.ClientData()
    local rules = all and all.switchRules or {}
    return rules[ns.IS_FOREVER and "forever" or "era"] or "slots"
end
B.Rule = Rule

-- Switches shown by the client's own name of their spell (the data holds a
-- short fallback): read by spell id on each client, its Forever copy first.
local CLIENT_NAMED = { songflower = true, mightOfStormwind = true }
local function SpellName(id)
    if type(id) ~= "number" then return nil end
    local name
    if C_Spell and C_Spell.GetSpellName then name = S.Call(C_Spell.GetSpellName, id) end
    if (type(name) ~= "string" or name == "") and type(GetSpellInfo) == "function" then name = S.Call(GetSpellInfo, id) end
    return type(name) == "string" and name ~= "" and name or nil
end
function B.Label(m)
    if not (m and CLIENT_NAMED[m.key]) then return m and m.label end
    return (ns.IS_FOREVER and SpellName(m.forever)) or SpellName(m.spell) or m.label
end

-- Every switch in list order: { key, label, cat, available (this client) }.
function B.Switches()
    local out = {}
    for _, m in ipairs(MetaList()) do
        out[#out + 1] = { key = m.key, label = B.Label(m), cat = m.cat, available = Switch(m.key) ~= nil }
    end
    return out
end

---------------------------------------------------------------------------
-- Options
---------------------------------------------------------------------------
-- mods (opts.mods / loot opts.simBuffs) -> { preset, on, faction } or nil for
-- "none" (the default: nothing changes).
function B.Normalize(mods)
    if mods == nil then return nil end
    if type(mods) == "string" then mods = { preset = mods } end
    if type(mods) ~= "table" then return nil end
    local preset = mods.preset or (type(mods.on) == "table" and "custom") or "none"
    if preset == "none" or not B.PRESET_LABELS[preset] then return nil end
    local out = { preset = preset, on = {}, faction = mods.faction }
    if preset == "custom" and type(mods.on) == "table" then
        for k, v in pairs(mods.on) do
            if v and v ~= 0 and Meta(k) then out.on[k] = true end
        end
    end
    return out
end

-- A short key for a set of options (the fingerprint cache).
function B.Key(mods)
    local m = B.Normalize(mods)
    if not m then return "" end
    if m.preset ~= "custom" then return m.preset end
    local keys = {}
    for k in pairs(m.on) do keys[#keys + 1] = k end
    table.sort(keys)
    return "custom=" .. table.concat(keys, ",")
end

---------------------------------------------------------------------------
-- Raid ready: a typical raid set per role (docs/DATA.md "Buff switches")
---------------------------------------------------------------------------
-- Role by class and spec: tanks and healers are simulated for damage, so a
-- healer's set is the caster's.
local ROLE = {
    WARRIOR = "melee", ROGUE = "melee", HUNTER = "ranged", MAGE = "caster", WARLOCK = "caster", PRIEST = "caster",
    PALADIN = { holy = "caster" }, SHAMAN = { ele = "caster", resto = "caster" }, DRUID = { balance = "caster", resto = "caster" },
}
function B.Role(setup)
    local r = ROLE[setup.class or ""]
    if type(r) == "table" then return r[setup.spec or ""] or "melee" end
    return r or "melee"
end

-- The school elixir a caster spec drinks first (its main school).
local SCHOOL_ELIXIR = {
    MAGE = { fire = "elixirFirepower", frost = "elixirFrostPower" },
    WARLOCK = { affliction = "elixirShadowPower", destruction = "elixirShadowPower", demonology = "elixirShadowPower" },
    PRIEST = { shadow = "elixirShadowPower" },
}
local WORLD = { "rallyingCry", "songflower", "warchiefsBlessing", "spiritOfZandalar", "dmfDamage", "fengus", "moldar", "slipkik" }
local RAID = {
    melee = { "windfuryTotem", "elixirMongoose", "elixirGiants", "winterfallFirewater", "roids", "scorpok", "foodDumplings",
        "stoneElementalMH", "stoneElementalOH", "potionMightyRage", "jujuFlurry", WORLD,
        "kings", "might", "markOfTheWild", "fortitude", "battleShout", "trueshotAura", "leaderOfThePack",
        "strengthOfEarth", "graceOfAir", "sunderArmor", "faerieFire", "curseRecklessness" },
    ranged = { "elixirMongoose", "jujuMight", "scorpok", "foodSquid", WORLD,
        "kings", "markOfTheWild", "fortitude", "arcaneIntellect", "wisdom", "trueshotAura", "leaderOfThePack",
        "graceOfAir", "manaSpring", "sunderArmor", "faerieFire", "curseRecklessness" },
    caster = { "flaskSupremePower", "elixirGreaterArcane", "elixirMageblood", "elixirGreaterIntellect", "oilBrilliantWizard",
        "foodRunnTum", "cerebralCortex", "potionMajorMana", "runeDemonic", WORLD,
        "kings", "wisdom", "markOfTheWild", "fortitude", "arcaneIntellect", "manaSpring", "moonkinAura",
        "curseElements", "curseShadow", "shadowWeaving", "improvedScorch" },
}
-- Classes that keep their own temporary weapon enchants in a raid (poisons, imbues).
local KEEP_OWN = {
    ROGUE = { stoneElementalMH = true, stoneElementalOH = true },
    SHAMAN = { windfuryTotem = true, stoneElementalMH = true, stoneElementalOH = true },
}

function B.RaidSet(setup)
    local role = B.Role(setup)
    local out, seen = {}, {}
    local function add(k)
        if type(k) == "table" then for _, x in ipairs(k) do add(x) end return end
        if seen[k] or (KEEP_OWN[setup.class or ""] or {})[k] then return end
        seen[k] = true
        out[#out + 1] = k
    end
    if role == "caster" then
        local school = SCHOOL_ELIXIR[setup.class or ""]
        if school and school[setup.spec or ""] then add(school[setup.spec]) end
    end
    add(RAID[role])
    return out
end

---------------------------------------------------------------------------
-- Which switches apply (the game's stacking rules)
---------------------------------------------------------------------------
-- What your own model already gives (it is in your rotation): the switch adds nothing.
local OWN = {
    battleShout = function(s) return s.class == "WARRIOR" and s.spells and s.spells.battleShout ~= nil end,
    trueshotAura = function(s) return s.class == "HUNTER" and (s.talents and s.talents.trueshot or 0) > 0 end,
}
-- Debuffs your own model stacks up itself: another player's full stacks go to
-- the model (setup.extStacks), which then never lets them fall off.
local EXT = {
    shadowWeaving = function(s) return s.class == "PRIEST" and (s.talents and s.talents.shadowWeaving or 0) > 0 end,
    improvedScorch = function(s) return s.class == "MAGE" and (s.talents and s.talents.impScorch or 0) > 0 end,
}

local SHARP = { axe = true, sword = true, dagger = true, polearm = true }
local BLUNT = { mace = true, staff = true, fist = true }

local function WeaponFits(setup, meta)
    if setup.form == "cat" or setup.form == "bear" then return false, "form" end
    local w = setup[meta.hand]
    if meta.key == "oilBrilliantWizard" or meta.key == "oilBrilliantMana" then
        return w ~= nil or (setup.items and setup.items[16] ~= nil), "weapon"
    end
    if not w then return false, "weapon" end
    if meta.weapon == "sharp" then return SHARP[w.type or ""] == true, "weapon" end
    if meta.weapon == "blunt" then return BLUNT[w.type or ""] == true, "weapon" end
    return true
end

local function PowerFits(setup, meta)
    if meta.power == "rage" then return setup.class == "WARRIOR" or setup.form == "bear" end
    if meta.power == "mana" then return (setup.stats and setup.stats.mana or 0) > 0 end
    return true
end

-- The switches that apply, in order, and why the others do not:
-- active = { key, ... }, dropped = { key = reason (B.WHY) }.
function B.Resolve(setup, mods)
    local list = {}
    if mods.preset == "raid" then
        list = B.RaidSet(setup)
    elseif mods.preset == "custom" then
        for _, m in ipairs(MetaList()) do
            if mods.on[m.key] then list[#list + 1] = m.key end
        end
    end
    -- Windfury Totem's enchant replaces the main hand's temporary one (oil,
    -- stone, poison, imbue): it goes first so it takes the hand.
    for i, k in ipairs(list) do
        if k == "windfuryTotem" and i > 1 then
            table.remove(list, i)
            table.insert(list, 1, k)
            break
        end
    end
    local rule = Rule()
    local taken, active, dropped = {}, {}, {}
    for _, key in ipairs(list) do
        local meta, d = Meta(key), Switch(key)
        local why
        if not meta or not d then
            why = "client"
        elseif mods.preset == "raid" and meta.faction and meta.faction ~= setup.faction then
            why = "faction"
        elseif meta.noRaid and (mods.preset == "raid" or InRaid()) then
            -- No effect in a raid instance: never in a raid fight, even when switched on.
            why = "raid"
        elseif OWN[key] and OWN[key](setup) then
            why = "own"
        elseif meta.hand then
            local ok, w = WeaponFits(setup, meta)
            if not ok then why = w end
        elseif meta.power and not PowerFits(setup, meta) then
            why = "power"
        elseif meta.cat == "debuff" then
            -- Forever's Shadow Weaving / Fire Vulnerability raise only their caster's damage.
            for k in pairs(d.m or {}) do
                if k:sub(1, 9) == "takenOwn_" then why = "ownOnly" end
            end
        end
        if not why then
            local groups = { meta.group, (rule == "slots" and meta.slot) and ("slot:" .. meta.slot) or false,
                (rule == "groups" and meta.eraGroup) and ("era:" .. meta.eraGroup) or false,
                (d.cat and d.cat > 0) and ("cd:" .. d.cat) or false }
            for i = 1, 4 do
                local g = groups[i]
                if g and taken[g] then why = "stack" break end
            end
            if not why then
                for i = 1, 4 do if groups[i] then taken[groups[i]] = key end end
                active[#active + 1] = key
            end
        end
        if why then dropped[key] = why end
    end
    return active, dropped
end

---------------------------------------------------------------------------
-- Onto the setup
---------------------------------------------------------------------------
local function Scrits(st)
    if not st.scrits then
        st.scrits = {}
        for school = 2, 7 do st.scrits[school] = st.scrit or 0 end
    end
    return st.scrits
end

-- A weapon's damage from a stone switch (setup.mods.weapon[hand]) onto the
-- weapon in that hand; WithItem calls it for a new weapon.
function B.OnWeapon(setup, hand)
    local info = setup.mods and setup.mods.weapon and setup.mods.weapon[hand]
    local w = setup[hand]
    if not info or not w or w.modDmg then return end
    if info.kind == "sharp" and not SHARP[w.type or ""] then return end
    if info.kind == "blunt" and not BLUNT[w.type or ""] then return end
    w.min, w.max, w.modDmg = w.min + info.dmg, w.max + info.dmg, info.dmg
end

-- The stats of a known temporary enchant (enchant ID -> switch mods), or nil.
local function EnchantMods(id)
    local c = Sim.ClientData()
    for _, d in pairs(c and c.switches or {}) do
        if d.m and d.m.enchant == id then return d.m end
    end
    return nil
end

local SHEET_KEYS = { "ap", "rap", "crit", "scrit", "sp", "hit", "shit" }

local function SheetMods(setup, mm, sign)
    local st = setup.stats
    for _, k in ipairs(SHEET_KEYS) do
        if mm[k] then Sim.AddStat(setup, k, sign * mm[k]) end
    end
    if mm.mp5 then st.mp5 = (st.mp5 or 0) + sign * mm.mp5 end
end

-- A temporary weapon enchant switch onto its hand: the old one leaves (its
-- proc, a rogue's poison, its stats when the switches know them).
local function WeaponSwitch(setup, m, key, meta, d)
    local hand, mm = meta.hand, d.m
    setup.tempEnchants = setup.tempEnchants or {}
    local old = setup.tempEnchants[hand]
    if old then
        local procs = setup.procs or {}
        for i = #procs, 1, -1 do
            if procs[i].key == "e" .. old and procs[i].hand == hand then table.remove(procs, i) end
        end
        if setup.poisons then setup.poisons[hand] = nil end
        local known = EnchantMods(old)
        if known then SheetMods(setup, known, -1) end
        m.replaced[hand] = old
    end
    setup.tempEnchants[hand] = mm.enchant
    if mm.proc then
        -- Windfury Totem: an extra main-hand swing with bonus attack power (the proc spell).
        local pm = mm.proc.m or {}
        m.wf = { chance = mm.proc.chance or 0, ap = pm.ap or 0, n = pm.extra or 1 }
    end
    SheetMods(setup, mm, 1)
    if mm.weaponDmg then
        m.weapon[hand] = { dmg = mm.weaponDmg, kind = meta.weapon }
        B.OnWeapon(setup, hand)
    end
end

-- A target debuff: armor (never below 0: Sim.Prepare), resistances (never
-- below 0), damage taken per school, flat damage taken per school.
local function Debuff(setup, m, key, d)
    local mm, stacks = d.m, d.stacks or 1
    if EXT[key] and EXT[key](setup) then
        setup.extStacks = setup.extStacks or {}
        setup.extStacks[key] = stacks
        return
    end
    local tg = setup.target
    for k, v in pairs(mm) do
        local base, school = k:match("^(%a+)_(%d)$")
        school = tonumber(school)
        if k == "armor" then
            setup.armorPen = (setup.armorPen or 0) + v * stacks
            m.armor = m.armor + v * stacks
        elseif base == "resist" then
            tg.resist = tg.resist or {}
            tg.resist[school] = max(0, (tg.resist[school] or 0) - v)
        elseif base == "taken" then
            m.taken[school] = (m.taken[school] or 1) * (1 + v * stacks / 100)
        elseif base == "takenFlat" then
            m.takenFlat[school] = (m.takenFlat[school] or 0) + v
        end
    end
end

-- Switches onto a setup (Sim.CurrentSetup calls it after taking your buffs
-- off; a planner calls it after Sim.BuildSetup). setup.mods = { preset,
-- label, active, dropped, print, ... }. Returns the setup.
function B.Apply(setup, mods)
    mods = B.Normalize(mods)
    if not mods then
        setup.mods = nil
        return setup
    end
    if mods.faction and not setup.faction then setup.faction = mods.faction end
    local m = { preset = mods.preset, label = B.PRESET_LABELS[mods.preset], active = {}, dropped = {}, taken = {},
        takenFlat = {}, done = {}, uses = {}, weapon = {}, replaced = {}, notes = {}, armor = 0 }
    setup.mods = m
    if mods.preset == "current" then
        m.print = "current"
        return setup
    end
    local active, dropped = B.Resolve(setup, mods)
    m.active, m.dropped = active, dropped
    local st = setup.stats
    local flat, pct = {}, {}
    local sums = {}
    for _, key in ipairs(active) do
        local meta, d = Meta(key), Switch(key)
        if meta.cat == "debuff" then
            Debuff(setup, m, key, d)
        elseif meta.use then
            local u = { key = key, kind = meta.use, power = meta.power, cd = (d.cd or 0) / 1000, dur = (d.dur or 0) / 1000, m = d.m }
            m.uses[#m.uses + 1] = u
        elseif meta.hand then
            WeaponSwitch(setup, m, key, meta, d)
        else
            for k, v in pairs(d.m) do
                if type(v) == "number" then
                    local base, school = k:match("^(%a+)_(%d)$")
                    if k == "all" then
                        for _, s in ipairs(PRIMARY) do flat[s] = (flat[s] or 0) + v end
                    elseif k == "str" or k == "agi" or k == "sta" or k == "int" or k == "spi" then
                        flat[k] = (flat[k] or 0) + v
                    elseif k == "pct" then
                        for _, s in ipairs(PRIMARY) do pct[s] = (pct[s] or 1) * (1 + v / 100) end
                    elseif k:sub(1, 4) == "pct_" then
                        pct[k:sub(5)] = (pct[k:sub(5)] or 1) * (1 + v / 100)
                    elseif k == "haste" then
                        st.haste = ((1 + (st.haste or 0) / 100) * (1 + v / 100) - 1) * 100
                    elseif k == "done" then
                        for s = 1, 7 do m.done[s] = (m.done[s] or 1) * (1 + v / 100) end
                    elseif base == "done" then
                        m.done[tonumber(school)] = (m.done[tonumber(school)] or 1) * (1 + v / 100)
                    elseif k == "castHaste" then
                        -- Cast speed: every cast's time / (1 + this) (Sim.Fight's castMul).
                        st.castHaste = ((1 + (st.castHaste or 0) / 100) * (1 + v / 100) - 1) * 100
                    else
                        sums[k] = (sums[k] or 0) + v
                    end
                end
            end
        end
    end
    -- Flat stats first, then the percent buffs on the whole (Kings counts the
    -- Mark of the Wild's points), then everything else.
    for _, s in ipairs(PRIMARY) do
        if flat[s] and st[s] then Sim.AddStat(setup, s, flat[s]) end
    end
    for _, s in ipairs(PRIMARY) do
        local mul = pct[s]
        if mul and mul ~= 1 and st[s] then
            -- The sheet already holds every multiplier (talents, racials, an
            -- earlier percent buff): divide by the engine's one path
            -- (Sim.StatMul) so AddStat lands exactly st * (mul - 1).
            local have = Sim.StatMul(setup, s)
            if have <= 0 then have = 1 end
            Sim.AddStat(setup, s, st[s] * (mul - 1) / have)
            setup.statPct = setup.statPct or {}
            setup.statPct[s] = (setup.statPct[s] or 1) * mul
        end
    end
    for k, v in pairs(sums) do
        local base, school = k:match("^(%a+)_(%d)$")
        school = tonumber(school)
        if base == "sp" then
            st.spell[school] = (st.spell[school] or st.sp or 0) + v
        elseif base == "scrit" then
            local sc = Scrits(st)
            sc[school] = (sc[school] or st.scrit or 0) + v
        elseif k == "mp5" then
            st.mp5 = (st.mp5 or 0) + v
        elseif k == "mana" then
            if st.mana then st.mana = st.mana + v end
        elseif k == "extra" or k == "enchant" or k == "weaponDmg" then
            -- weapon-only parts: handled with the weapon switches
        else
            Sim.AddStat(setup, k, v)
        end
    end
    local keys = {}
    for _, k in ipairs(active) do keys[#keys + 1] = k end
    table.sort(keys)
    m.print = mods.preset .. ":" .. table.concat(keys, ",")
    return setup
end

-- "Your current buffs": the sheet stays as the game reports it; percent stat
-- buffs it can name still scale an item's stats (Kings on a new ring).
function B.KeepCurrent(setup, buffIds)
    local c = Sim.ClientData()
    local table_ = c and c.buffs or {}
    for _, id in ipairs(buffIds or {}) do
        local b = table_[id] or B.AsBuff(id)
        if b and (b.pct or b.pcts) then
            setup.statPct = setup.statPct or {}
            for _, s in ipairs(PRIMARY) do
                local mul = (1 + (b.pct or 0) / 100) * (1 + ((b.pcts or {})[s] or 0) / 100)
                if mul ~= 1 then setup.statPct[s] = (setup.statPct[s] or 1) * mul end
            end
        end
    end
    setup.buffs = { subtracted = {}, unknown = #(buffIds or {}),
        label = #(buffIds or {}) > 0 and "with your current buffs" or nil }
end

-- A switch's aura in the shape of the subtraction table (Sim.lua
-- SubtractBuffs), so "none" takes it off your sheet; nil for an aura that is
-- no switch. Target debuffs never sit on you.
local byId, byIdFor, noRaidIds
function B.AsBuff(id)
    local c = Sim.ClientData()
    if not c then return nil end
    if byIdFor ~= c then
        byId, byIdFor, noRaidIds = {}, c, {}
        local all = {}
        for key, d in pairs(c.switches or {}) do all[key] = d end
        for _, h in ipairs(HandList()) do all[h.meta.key] = all[h.meta.key] or h.data end
        for key, d in pairs(all) do
            local meta = Meta(key)
            if d.id and meta and meta.cat ~= "debuff" and not meta.hand then
                local b = {}
                for k, v in pairs(d.m or {}) do
                    if type(v) == "number" then
                        local base, school = k:match("^(%a+)_(%d)$")
                        school = tonumber(school)
                        if k == "sp" then b.spell = (b.spell or 0) + v
                        elseif k == "pct" then b.pct = (b.pct or 0) + v
                        elseif k:sub(1, 4) == "pct_" then b.pcts = b.pcts or {} b.pcts[k:sub(5)] = v
                        elseif base == "sp" then b.spells = b.spells or {} b.spells[school] = v
                        elseif base == "scrit" then b.scrits = b.scrits or {} b.scrits[school] = v
                        elseif k == "str" or k == "agi" or k == "sta" or k == "int" or k == "spi" or k == "all" or k == "ap"
                            or k == "rap" or k == "crit" or k == "scrit" or k == "haste" or k == "mana" or k == "mp5"
                            or k == "castHaste" then
                            b[k] = (b[k] or 0) + v
                        end
                    end
                end
                if not next(b) then b.none = 0 end
                byId[d.id] = b
                if meta.noRaid then noRaidIds[d.id] = true end
            end
        end
    end
    return byId[id]
end

-- An aura of yours that does nothing where you are (a switch with no effect inside a raid
-- instance, Might of Stormwind): none of its values are on your sheet, so none leave it.
function B.Inert(id)
    if not B.AsBuff(id) or not (noRaidIds and noRaidIds[id]) then return false end
    return InRaid()
end

---------------------------------------------------------------------------
-- In the fight
---------------------------------------------------------------------------
-- DoT keys whose damage has a school (Sim.Deal): a spell's own key takes its
-- school from the spell table; the models' tick keys are named here. Ignite is
-- left out: its ticks come from a crit that already took the target's debuffs.
local DEAL_ALIAS = { fireballDot = 3, pyroblastDot = 3, immolateDot = 3, holyFireDot = 2, flameShockDot = 3,
    moonfireDot = 7, consecration = 2, sealOfRighteousness = 2, deadlyPoison = 4, serpentSting = 4, insectSwarm = 4 }
local MASK_SCHOOL = { [2] = 2, [4] = 3, [8] = 4, [16] = 5, [32] = 6, [64] = 7 }

local function DealSchools(setup)
    local out = {}
    for key, e in pairs(setup.spells or {}) do
        local school = type(e) == "table" and MASK_SCHOOL[e.school or 0]
        if school then out[key] = school end
    end
    for key, school in pairs(DEAL_ALIAS) do out[key] = school end
    return out
end

-- Windfury Totem: an extra main-hand swing with the bonus attack power; never
-- from an extra attack (noExtra) and never a second one inside it.
local function WindfuryFire(f, me)
    if f.extraDepth then return false end
    f.extraDepth = true
    f.ap = f.ap + me.ap
    for _ = 1, me.n do Sim.WhiteSwing(f, "mh", "windfuryTotem") end
    f.ap = f.ap - me.ap
    f.extraDepth = nil
end

-- What a used item adds while it lasts (attack power, crit, haste), worked
-- out once per run on a copy of the setup with the class's own conversions.
local function UseGains(setup, mm)
    local s = Sim.Copy(setup)
    s.model, s.classStats = setup.model, setup.classStats
    for _, k in ipairs({ "str", "agi", "ap", "crit" }) do
        if mm[k] then Sim.AddStat(s, k, mm[k]) end
    end
    return s.stats.ap - setup.stats.ap, s.stats.crit - setup.stats.crit
end

-- Per run: the target's debuffs per school, the proc, the used items.
function B.Prepare(setup, plan)
    local m = setup.mods
    if not m or m.preset == "current" then return end
    if next(m.taken) or next(m.takenFlat) or next(m.done) then
        plan.taken, plan.takenFlat = {}, {}
        for school = 1, 7 do
            plan.taken[school] = (m.taken[school] or 1) * (m.done[school] or 1)
            plan.takenFlat[school] = m.takenFlat[school] or 0
        end
        plan.dealSchool = DealSchools(setup)
    end
    plan.physDone = m.done[1]
    if m.wf and setup.mh then
        plan.procs[#plan.procs + 1] = { key = "windfuryTotem", hand = "mh", chance = m.wf.chance, noExtra = true,
            fire = WindfuryFire, ap = m.wf.ap, n = m.wf.n }
    end
    if #m.uses > 0 then
        plan.uses = {}
        for _, u in ipairs(m.uses) do
            local ap, crit = UseGains(setup, u.m)
            local r = u.m.restore
            plan.uses[#plan.uses + 1] = { key = u.key, kind = u.kind, power = u.power, cd = max(u.cd, 1), dur = u.dur,
                ap = ap, crit = crit, haste = 1 + (u.m.haste or 0) / 100,
                restore = r and (r.low + r.high) / 2 or 0, need = r and r.high or 0 }
        end
    end
    plan.buffs = (plan.physDone and plan.physDone ~= 1) or plan.uses ~= nil or nil
end

-- How often a mana item checks whether it pays (s).
B.CHECK = 5

local function UseEnds(f, tm)
    local u = tm.arg
    if not u.up then return end
    u.up = false
    f.ap, f.crit, f.hasteMul = f.ap - u.ap, f.crit - u.crit, f.hasteMul / u.haste
end

local function Use(f, u)
    Sim.Record(f, u.key, HIT, 0)
    u.used = u.used + 1
    if u.restore > 0 then
        if u.power == "rage" then
            local r = f.rage + u.restore
            f.rage = r > 100 and 100 or r
        else
            local cap = f.setup.stats.mana or 0
            local mana = f.mana + u.restore
            f.mana = mana > cap and cap or mana
        end
    end
    if u.dur > 0 and (u.ap ~= 0 or u.crit ~= 0 or u.haste ~= 1) then
        if not u.up then
            u.up = true
            f.ap, f.crit, f.hasteMul = f.ap + u.ap, f.crit + u.crit, f.hasteMul * u.haste
        end
        Sim.At(u.endTimer, f.t + u.dur)
    end
end

-- Rage and timed items at the pull and again when their cooldown is over;
-- mana items when the mana you miss covers the most they restore.
local function UseTick(f, tm)
    local u = tm.arg
    if u.power == "mana" then
        local cap = f.setup.stats.mana or 0
        if cap - f.mana >= u.need then
            Use(f, u)
            Sim.At(tm, f.t + u.cd)
        else
            Sim.At(tm, f.t + B.CHECK)
        end
        return
    end
    Use(f, u)
    Sim.At(tm, f.t + u.cd)
end

-- Per fight, after the model's Start (Sim.Fight).
function B.Start(f)
    local plan = f.plan
    if plan.physDone and plan.physDone ~= 1 then f.physMul = f.physMul * plan.physDone end
    local uses = plan.uses
    if not uses then return end
    for _, u in ipairs(uses) do
        u.up, u.used = false, 0
        u.endTimer = Sim.Timer(f, UseEnds, u)
        u.timer = Sim.Timer(f, UseTick, u)
        Sim.At(u.timer, 0)
    end
end

---------------------------------------------------------------------------
-- /talod probe
---------------------------------------------------------------------------
function B.ProbeLines(call)
    local lines = {}
    local n, total = 0, 0
    for _, s in ipairs(B.Switches()) do
        total = total + 1
        if s.available then n = n + 1 end
    end
    lines[1] = string.format("buff switches: faction=%s  elixir rule=%s  switches on this client=%d of %d",
        call(UnitFactionGroup, "player"), Rule(), n, total)
    -- Switch auras you have now [VERIFY Forever's world buff IDs: 1304xxx].
    local have = {}
    if ns.Conditions and ns.Conditions.ReadBuffs then
        local ok, text = pcall(ns.Conditions.ReadBuffs)
        local c = Sim.ClientData()
        for id in tostring(ok and text or ""):gmatch("(%d+)") do
            for key, d in pairs(c and c.switches or {}) do
                if d.id == tonumber(id) then have[#have + 1] = key .. "=" .. id end
            end
        end
    end
    table.sort(have)
    lines[2] = "   switch auras on you: " .. (#have > 0 and table.concat(have, " ") or "none")
    return lines
end
