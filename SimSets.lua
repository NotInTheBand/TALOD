-- TALOD - SimSets: the modifiers every character can have, outside the class
-- models: item set bonuses, weapon enchant notes, racials, and the probes for
-- runes (engravings) and gems. Plugged into the engine as one extra
-- (Sim.RegisterExtra: ReadGame, Build, OnItem, Prepare, ProbeLine).
--
-- Game first: which set an item belongs to is the game's answer
-- (GetItemInfo's set ID) when it has loaded the item, the client tables'
-- ItemSet pieces otherwise; the pieces you wear are counted from what you
-- wear; your race and racials from UnitRace / IsPlayerSpell; your sheet
-- already holds every active stat bonus, racial stat multiplier and racial
-- weapon skill (UnitStat, UnitAttackPower, UnitAttackBothHands, the skill
-- lines), so nothing is added to it: only what an item swap changes is.
-- What the game cannot tell (what a bonus does, proc rates, racial values)
-- comes from SimData.lua (tools/gen_sim.py, sources in docs/DATA.md).
--
-- A bonus whose effect the simulator cannot model says "effect not counted"
-- (in the run's notes and the gain's notes), never 0 and never silent.

local ADDON_NAME, ns = ...
local Sim = ns.Sim
if not Sim then return end
local S = ns.Secret

local SS = {}
ns.SimSets = SS

local max = math.max

local function Num(v) return type(v) == "number" and v == v and v or nil end

---------------------------------------------------------------------------
-- Set data (SimData: sets[id] = { n = name, b = "t:spell:kind[:payload];..." },
-- setItems = ",item:set,...,")
---------------------------------------------------------------------------
local decoded, generated = {}, {}

local function Client() return (Sim.ClientData()) end

-- A set's name and bonuses (decoded once): { id, name, bonuses = { { t, spell,
-- kind, st = { key = v }, pct, keys = { CLASS = { keys } }, why } } }.
function SS.Set(setId)
    if not setId then return nil end
    local hit = decoded[setId]
    if hit ~= nil then return hit or nil end
    local c = Client()
    local raw = c and c.sets and c.sets[setId]
    if type(raw) ~= "table" then
        decoded[setId] = false
        return nil
    end
    local out = { id = setId, name = raw.n, bonuses = {} }
    for part in tostring(raw.b or ""):gmatch("[^;]+") do
        local t, spell, kind, payload = part:match("^(%d+):(%d+):(%a+):?(.*)$")
        if t then
            local b = { t = tonumber(t), spell = tonumber(spell), kind = kind }
            if kind == "stat" then
                b.st = {}
                for k, v in payload:gmatch("([^,=]+)=([^,]+)") do b.st[k] = tonumber(v) end
            elseif kind == "mod" then
                local pct, rest = payload:match("^([^@]+)@?(.*)$")
                b.pct, b.keys = tonumber(pct) or 0, {}
                for cls, list in (rest or ""):gmatch("([^/=]+)=([^/]+)") do
                    local keys = {}
                    for k in list:gmatch("[^+]+") do keys[#keys + 1] = k end
                    b.keys[cls] = keys
                end
            elseif kind == "nc" then
                b.why = payload
            end
            out.bonuses[#out.bonuses + 1] = b
        end
    end
    decoded[setId] = out
    return out
end

-- Item -> set from the client tables: one pattern search in the packed string
-- per item (remembered), no table of every piece built.
local function GeneratedSet(itemId)
    local hit = generated[itemId]
    if hit ~= nil then return hit or nil end
    local c = Client()
    local all = c and c.setItems
    local id = type(all) == "string" and tonumber(all:match("," .. itemId .. ":(%d+),")) or nil
    generated[itemId] = id or false
    return id
end

local function Pack(...) return select("#", ...), { ... } end

-- The set an item belongs to: setId (or nil), source. Game first:
-- GetItemInfo's 16th return (the set ID) once the client has the item
-- [VERIFY on Forever: /talod probe prints it]; the client tables' pieces
-- while it has not (source "generated"). nil + "secret" when the game hid it.
local setCache = {}
function SS.SetOf(itemId, link)
    if not itemId then return nil end
    local hit = setCache[itemId]
    if hit ~= nil then return hit or nil, "game" end
    local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if type(fn) == "function" then
        local n, r = Pack(pcall(fn, link or itemId))
        if r[1] and r[2] ~= nil and n >= 17 then
            local v = r[17]
            if S.IsSecret(v) then return nil, "secret" end
            v = Num(v)
            setCache[itemId] = (v and v > 0) and v or false
            return setCache[itemId] or nil, "game"
        end
    end
    return GeneratedSet(itemId), "generated"
end

function SS.ResetCache() wipe(setCache) wipe(decoded) wipe(generated) end

-- Pieces worn per set: { [setId] = n } (sets the simulator holds bonuses for).
function SS.Counts(setup)
    local out = {}
    for slot = 1, 19 do
        local id = setup.items and setup.items[slot]
        if id then
            local setId = SS.SetOf(id, setup.links and setup.links[slot])
            if setId and SS.Set(setId) then out[setId] = (out[setId] or 0) + 1 end
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Notes
---------------------------------------------------------------------------
local function Note(setup, text)
    setup.notes = setup.notes or {}
    for _, line in ipairs(setup.notes) do if line == text then return end end
    setup.notes[#setup.notes + 1] = text
end

-- Gain flags ("b3;c4x") -> readable lines: what a swap breaks or completes.
function SS.SetFlagNotes(flags)
    local out = {}
    for part in tostring(flags or ""):gmatch("[^;]+") do
        local what, n, x = part:match("^(%a)(%d+)(x?)$")
        if what then
            out[#out + 1] = string.format("%s your %s-piece bonus%s", what == "b" and "breaks" or "completes", n,
                x == "x" and " (effect not counted)" or "")
        end
    end
    return out
end

-- Every gain flag as the one text a gain line shows ("" when none): the set
-- bonuses' and the engine's words (Sim.FLAG_TEXT: a proc enchant left on the
-- old weapon, a guessed spec, an unread ranged crit, an estimate).
-- Kept per flags string (a gain list asks for the same few again and again).
local flagNotesMemo = {}
function SS.FlagNotes(flags)
    local key = tostring(flags or "")
    local hit = flagNotesMemo[key]
    if hit then return hit end
    local out = Sim.FlagNotes and Sim.FlagNotes(flags) or SS.SetFlagNotes(flags)
    local text = table.concat(out, "  \194\183  ")
    flagNotesMemo[key] = text
    return text
end

---------------------------------------------------------------------------
-- Applying bonuses to a setup (only what a swap changes: the sheet has the rest)
---------------------------------------------------------------------------
local HANDS = { "mh", "oh", "ranged" }

local function ApplyStats(setup, st, sign)
    for key, v in pairs(st) do
        local amount = v * sign
        local school = key:match("^sp(%d)$")
        local skill = key:match("^skill:(.+)$")
        if school then
            local sch = tonumber(school)
            setup.stats.spell[sch] = (setup.stats.spell[sch] or 0) + amount
        elseif skill then
            for _, hand in ipairs(HANDS) do
                local w = hand == "ranged" and setup.ranged or setup[hand]
                local name = w and w.skillName
                if hand == "ranged" and not name then
                    local _, _, _, sub = Sim.WeaponKind(setup.items and setup.items[18])
                    name = Sim.SKILL_BY_SUBCLASS[sub]
                end
                if name == skill and setup.skill[hand] then setup.skill[hand] = setup.skill[hand] + amount end
            end
            if setup.weaponSkills and setup.weaponSkills[skill] then
                setup.weaponSkills[skill] = setup.weaponSkills[skill] + amount
            end
        else
            Sim.AddStat(setup, key, amount)
        end
    end
end

local function HasProc(setup, key)
    for i, p in ipairs(setup.procs or {}) do if p.key == key then return i end end
end

-- A bonus coming in (sign 1) or leaving (-1). `sheet`: the stats are already
-- on the sheet (a bonus active when the game was read): only procs / modifiers.
local function Bonus(setup, set, b, sign, sheet)
    if b.kind == "stat" then
        if not sheet then ApplyStats(setup, b.st, sign) end
    elseif b.kind == "proc" then
        local key = "s" .. b.spell
        local i = HasProc(setup, key)
        setup.procs = setup.procs or {}
        if sign > 0 and not i then setup.procs[#setup.procs + 1] = { key = key }
        elseif sign < 0 and i then table.remove(setup.procs, i) end
    elseif b.kind == "mod" then
        setup.setMods = setup.setMods or {}
        setup.setMods[b.spell] = sign > 0 and { pct = b.pct, keys = b.keys } or nil
    end
end

local function NcText(set, b)
    return string.format("%s (%d): effect not counted", set.name or "set", b.t)
end

---------------------------------------------------------------------------
-- Racials
---------------------------------------------------------------------------
local POWER_OF = { WARRIOR = 1, ROGUE = 3 }

-- Which racials you have and their values: setup.racials, setup.statMul.
local function Racials(setup)
    local c = Client()
    local R = c and c.racials
    if type(R) ~= "table" then return end
    local known = setup.racialKnown
    local out = {}
    for key, r in pairs(R) do
        local have
        if known and known[key] ~= nil then have = known[key] ~= false
        else have = setup.race ~= nil and setup.race == r.race end
        if have then
            local e = { data = r }
            if r.cast then
                local want = known and type(known[key]) == "number" and known[key] or nil
                local power = POWER_OF[setup.class] or 0
                for _, cast in ipairs(r.cast) do
                    if (want and cast.id == want) or (not want and (cast.power == nil or cast.power == power)) then
                        e.cast = cast
                        break
                    end
                end
                e.cast = e.cast or r.cast[1]
            end
            out[key] = e
        end
    end
    setup.racials = out
    -- Stat multipliers the sheet already has (UnitStat / UnitPowerMax report
    -- them): an item's Intellect / Spirit gets them on top (AddStat).
    local mul = {}
    local em, hs = out.expansiveMind, out.humanSpirit
    if em and em.data.int then mul.int = 1 + em.data.int / 100 end
    if em and em.data.mana then mul.mana = 1 + em.data.mana / 100 end
    if hs and hs.data.spi then mul.spi = 1 + hs.data.spi / 100 end
    if next(mul) then setup.statMul = mul end
end

-- What a setup's fight uses: melee (attack power on weapons), ranged (a
-- hunter's shots), spell (spell power). From the model's weight stats.
local function Uses(setup)
    local ws = setup.model and setup.model.weightStats
    if type(ws) == "function" then
        local ok, list = pcall(ws, setup)
        ws = ok and list or nil
    end
    local melee, ranged, spell = false, false, false
    for _, k in ipairs(type(ws) == "table" and ws or {}) do
        if k == "ap" or k == "str" or k == "agi" then melee = true end
        if k == "rap" then ranged = true end
        if k == "sp" then spell = true end
    end
    if setup.class == "HUNTER" or ranged then return false, true, spell end
    return melee, false, spell
end

-- One racial cooldown in a fight: used when ready (and the GCD / cast is
-- free, if it has one), paid from rage / energy / mana, its effect for its
-- duration. No closures per fight: the entry holds the state.
local function Undo(f, e)
    if e.haste then f.hasteMul = f.hasteMul / e.haste end
    if e.apAmt then f.ap = f.ap - e.apAmt end
    if e.spAmt then f.spBonus = (f.spBonus or 0) - e.spAmt end
end

local function RacialTick(f, tm)
    local e = tm.arg
    if e.phase == "end" then
        Undo(f, e)
        e.phase = "use"
        Sim.At(tm, e.nextReady)
        return
    end
    if e.gcd > 0 and not Sim.Free(f) then
        Sim.At(tm, max(f.gcdEnd, f.castEnd))
        return
    end
    if e.power == 1 then
        if (f.rage or 0) < e.cost / 10 then Sim.At(tm, f.t + 0.5) return end
        f.rage = f.rage - e.cost / 10
    elseif e.power == 3 then
        if (f.energy or 0) < e.cost then Sim.At(tm, f.t + 0.5) return end
        f.energy = f.energy - e.cost
    elseif e.power == 0 and e.mana > 0 then
        if (f.mana or 0) < e.mana then Sim.At(tm, f.t + 1) return end
        f.mana = f.mana - e.mana
    end
    if e.hasteMul then
        e.haste = e.hasteMul
        f.hasteMul = f.hasteMul * e.haste
    end
    if e.apFlat then e.apAmt = e.apFlat f.ap = f.ap + e.apAmt end
    if e.apPct then e.apAmt = f.ap * e.apPct / 100 f.ap = f.ap + e.apAmt end
    if e.spFlat then e.spAmt = e.spFlat f.spBonus = (f.spBonus or 0) + e.spAmt end
    Sim.Record(f, e.key, Sim.HIT, 0)
    if e.gcd > 0 then Sim.UseGCD(f, e.gcd / 1000) end
    e.phase = "end"
    e.nextReady = f.t + e.cd
    Sim.At(tm, f.t + e.dur)
end

local function StartRacial(f, e)
    e.phase, e.haste, e.apAmt, e.spAmt = "use", nil, nil, nil
    Sim.At(Sim.Timer(f, RacialTick, e), 0)
end

local function CooldownEntry(setup, key, r)
    local cast = r.cast
    local cs = setup.classStats or {}
    local mana = 0
    if cast.power == 0 and (cast.costPct or 0) > 0 then
        -- Base mana (what Intellect did not add) [VERIFY]: the cost is a share of it.
        local m = setup.stats.mana or 0
        local base = m - (setup.stats.int or 0) * (cs.manaPerInt or 15)
        mana = max(0, base) * cast.costPct / 100
    end
    return { fn = StartRacial, key = key, gcd = cast.gcd or 0, power = cast.power, cost = cast.cost or 0, mana = mana,
        cd = (cast.cd or 0) / 1000, dur = (r.data.dur or 0) / 1000 }
end

---------------------------------------------------------------------------
-- The extra
---------------------------------------------------------------------------
local X = {}

-- Game reads: race, the racials the spellbook knows, base attack power,
-- engravings (runes) and gems you wear.
function X.ReadGame(setup, read)
    local _, race = read(2, UnitRace, "player")
    setup.race = type(race) == "string" and race or nil
    setup.sources.race = setup.race and "game" or "unknown"
    local c = Client()
    local known = {}
    for key, r in pairs(c and c.racials or {}) do
        local ids = {}
        for _, cast in ipairs(r.cast or {}) do ids[#ids + 1] = cast.id end
        for _, id in ipairs(r.ids or {}) do ids[#ids + 1] = id end
        local any, answered = nil, false
        for _, id in ipairs(ids) do
            local k, src = Sim.Known(id)
            if src and src ~= "secret" then answered = true end
            if k then any = id break end
        end
        if any then known[key] = any elseif answered then known[key] = false end
    end
    setup.racialKnown = known
    local base = read(1, UnitAttackPower, "player")
    if Num(base) and setup.stats then setup.stats.apBase = base end
    -- Runes (Season of Discovery-style engravings) [VERIFY on Forever]: recorded, not counted.
    if C_Engraving and type(C_Engraving.GetRuneForEquipmentSlot) == "function" then
        local on = true
        if type(C_Engraving.IsEngravingEnabled) == "function" then on = read(1, C_Engraving.IsEngravingEnabled) and true or false end
        if on then
            setup.runes = {}
            for slot = 1, 19 do
                local info = read(1, C_Engraving.GetRuneForEquipmentSlot, slot)
                if type(info) == "table" then
                    local name = S.Value(info.name)
                    setup.runes[slot] = name or true
                    Note(setup, "rune " .. tostring(name or slot) .. ": effect not counted")
                end
            end
        end
    end
    -- Gems: their stats are on your sheet; an item swap keeps them and a meta
    -- gem's effect is not modelled [VERIFY on Forever: does it have sockets?].
    for slot = 1, 19 do
        local link = setup.links and setup.links[slot]
        if type(link) == "string" then
            local g1, g2, g3, g4 = link:match("item:%-?%d+:%-?%d*:(%-?%d*):(%-?%d*):(%-?%d*):(%-?%d*)")
            for _, g in ipairs({ g1, g2, g3, g4 }) do
                if (tonumber(g) or 0) > 0 then
                    setup.gems = (setup.gems or 0) + 1
                end
            end
        end
    end
    if setup.gems then Note(setup, "gems: kept on a swap, meta effects not counted") end
    return true
end

-- Every setup (game or hand-built): the sets you wear with their procs and
-- ability modifiers (their stats are on the sheet already), what cannot be
-- counted, your racials.
function X.Build(setup)
    if setup.setsBuilt then return end
    setup.setsBuilt = true
    local counts = SS.Counts(setup)
    setup.setCounts = counts
    for setId, n in pairs(counts) do
        local set = SS.Set(setId)
        for _, b in ipairs(set.bonuses) do
            if b.t <= n then
                Bonus(setup, set, b, 1, true)
                if b.kind == "nc" then Note(setup, NcText(set, b)) end
            end
        end
    end
    -- Weapon enchants the proc table names but cannot count (Demonslaying: demons only).
    local c = Client()
    for slot = 16, 17 do
        local e = setup.enchants and setup.enchants[slot]
        local p = e and c and c.procs and c.procs["e" .. e]
        if p and p.kind == "nc" then Note(setup, (p.label or "enchant") .. ": effect not counted") end
    end
    Racials(setup)
end

-- An item swap: the sets' piece counts before and after; each bonus that
-- comes or goes moves its stats / proc / modifier, and the gain notes say
-- "breaks your 3-piece bonus" / "completes your 4-piece bonus" (with
-- "effect not counted" when that bonus is one the simulator cannot model).
function X.OnItem(new, old, itemId, slot)
    local before = old.setCounts or SS.Counts(old)
    local after = SS.Counts(new)
    new.setCounts = after
    local notes, flags = {}, {}
    local seen = {}
    local function Diff(setId)
        if seen[setId] then return end
        seen[setId] = true
        local a, b = before[setId] or 0, after[setId] or 0
        if a == b then return end
        local set = SS.Set(setId)
        local byT = {}
        for _, bonus in ipairs(set.bonuses) do
            local lost, won = bonus.t <= a and bonus.t > b, bonus.t <= b and bonus.t > a
            if lost or won then
                Bonus(new, set, bonus, won and 1 or -1, false)
                local row = byT[bonus.t]
                if not row then
                    row = { t = bonus.t, won = won }
                    byT[bonus.t] = row
                    row.i = #flags + 1
                    flags[row.i] = row
                end
                if bonus.kind == "nc" then row.nc = true end
            end
        end
        for _, row in pairs(byT) do row.set = set.name end
    end
    for setId in pairs(before) do Diff(setId) end
    for setId in pairs(after) do Diff(setId) end
    table.sort(flags, function(x, y) return x.t < y.t end)
    local codes = {}
    for _, row in ipairs(flags) do
        codes[#codes + 1] = (row.won and "c" or "b") .. row.t .. (row.nc and "x" or "")
        notes[#notes + 1] = string.format("%s your %d-piece %s bonus%s", row.won and "completes" or "breaks", row.t,
            row.set or "set", row.nc and " (effect not counted)" or "")
    end
    new.gainNotes = notes[1] and notes or nil
    -- The sets' codes first; a flag the swap set before (the weapon skill's, Sim's SkillAtMax) stays.
    local sets = codes[1] and table.concat(codes, ";") or nil
    if sets and new.gainFlags then new.gainFlags = sets .. ";" .. new.gainFlags
    elseif sets then new.gainFlags = sets end
    return true
end

-- Per run: ability damage bonuses (keyMul), Command's pet damage, the racial
-- cooldowns this spec can use.
function X.Prepare(setup, plan)
    local pct = {}
    for _, m in pairs(setup.setMods or {}) do
        for _, key in ipairs(m.keys and m.keys[setup.class] or {}) do pct[key] = (pct[key] or 0) + m.pct end
    end
    local r = setup.racials or {}
    if r.command and r.command.data.pct then
        -- The Imp's damage is the model's own; a hunter pet read from the game
        -- (UnitDamage's percent) already has it [VERIFY].
        pct.imp = (pct.imp or 0) + r.command.data.pct
        if setup.pet and setup.pet.source ~= "game" then pct.pet = (pct.pet or 0) + r.command.data.pct end
    end
    local km
    for key, v in pairs(pct) do
        km = km or {}
        km[key] = 1 + v / 100
    end
    plan.keyMul = km
    local melee, ranged, spell = Uses(setup)
    local starts
    local b = r.berserking
    if b and b.cast and b.data.dur then
        local v = ranged and b.data.ranged or melee and b.data.melee or nil
        if v then
            local e = CooldownEntry(setup, "berserking", b)
            -- At full health (the dummy never hits back) the lowest value [VERIFY].
            e.hasteMul = 1 + v / 100
            starts = starts or {}
            starts[#starts + 1] = e
        end
        if spell and not (melee or ranged) and b.data.castPct then Note(setup, "Berserking: casting speed not counted") end
    end
    local bf = r.bloodFury
    if bf and bf.cast and bf.data.dur then
        local e = CooldownEntry(setup, "bloodFury", bf)
        local d, use = bf.data, false
        if d.apBasePct then
            -- Era: base melee attack power only (no ranged, no spell power).
            if melee and setup.stats.apBase then e.apFlat = setup.stats.apBase * d.apBasePct / 100 use = true
            elseif melee then Note(setup, "Blood Fury: base attack power unknown, not counted") end
        else
            if melee and d.apPct then e.apPct = d.apPct use = true end
            if ranged and d.rapPct then e.apPct = d.rapPct use = true end
            if spell and d.spPct then e.spFlat = (setup.stats.sp or 0) * d.spPct / 100 use = use or e.spFlat > 0 end
        end
        if use then
            starts = starts or {}
            starts[#starts + 1] = e
        end
    end
    plan.starts = starts
end

-- /talod probe: what this client answers for sets, racials, runes and gems.
function X.ProbeLine(call, setup)
    local lines = {}
    local link = GetInventoryItemLink and S.Call(GetInventoryItemLink, "player", 5)
    local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local n, r = 0, {}
    if type(link) == "string" and type(info) == "function" then n, r = Pack(pcall(info, link)) end
    local setId = r[1] and r[17]
    lines[#lines + 1] = string.format("sets: GetItemInfo(chest) returns %d values, set ID (16th) = %s  GetItemSetInfo=%s  C_Item.GetItemSetInfo=%s",
        max(0, n - 1), S.Describe(setId), call(GetItemSetInfo, Num(S.Value(setId)) or 0),
        call(C_Item and C_Item.GetItemSetInfo, Num(S.Value(setId)) or 0))
    if setup then
        local parts = {}
        for id, cnt in pairs(setup.setCounts or {}) do
            local set = SS.Set(id)
            parts[#parts + 1] = string.format("%s %d", set and set.name or id, cnt)
        end
        lines[#lines + 1] = "   worn sets: " .. (parts[1] and table.concat(parts, ", ") or "none")
            .. "  race=" .. tostring(setup.race)
    end
    local ids = { 20554, 26296, 26297, 20572, 20575, 20576, 20591, 20598, 26290, 20595, 20597, 20864, 20574 }
    local known = {}
    for _, id in ipairs(ids) do known[#known + 1] = id .. "=" .. call(IsPlayerSpell, id) end
    lines[#lines + 1] = "racials: UnitRace=" .. call(UnitRace, "player") .. "  IsPlayerSpell " .. table.concat(known, " ")
    lines[#lines + 1] = "   UnitRangedAttack=" .. call(UnitRangedAttack, "player") .. "  UnitAttackPower=" .. call(UnitAttackPower, "player")
        .. "  UnitStat(int)=" .. call(UnitStat, "player", 4) .. "  UnitStat(spi)=" .. call(UnitStat, "player", 5)
    lines[#lines + 1] = "runes: C_Engraving=" .. tostring(C_Engraving ~= nil)
        .. "  IsEngravingEnabled=" .. call(C_Engraving and C_Engraving.IsEngravingEnabled)
        .. "  chest rune=" .. call(C_Engraving and C_Engraving.GetRuneForEquipmentSlot, 5)
    lines[#lines + 1] = "gems: GetItemGem=" .. tostring(type(GetItemGem) == "function" or (C_Item and type(C_Item.GetItemGem) == "function") or false)
        .. "  head gem 1=" .. call((C_Item and C_Item.GetItemGem) or GetItemGem, GetInventoryItemLink and S.Call(GetInventoryItemLink, "player", 1) or "", 1)
        .. "  GetItemNumSockets=" .. tostring(C_Item ~= nil and C_Item.GetItemNumSockets ~= nil)
    return lines
end

SS.Extra = Sim.RegisterExtra(X)
