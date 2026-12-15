-- 0.35.0 simulator math: wakes (a cooldown never waits for an unrelated
-- event), a DoT refreshed at its end keeps its last tick, the generated data
-- pinned (golden values), Forever spell values read from the game's text first
-- (else marked an estimate), the probe lines, the gain flags (a proc enchant
-- leaving with its weapon, a guessed spec, an unread ranged crit).
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return math.abs(a - b) <= tol end
local function has(list, x) for _, v in ipairs(list or {}) do if v == x then return true end end return false end

-- A caster with only the spells named (the rest of the spellbook removed).
local function only(Sim, class, spec, keys, fields)
    local s = T.simSetups.caster(Sim, class, spec, fields)
    local keep = {}
    for _, k in ipairs(keys) do keep[k] = s.spells[k] end
    s.spells = keep
    return s
end

---------------------------------------------------------------------------
-- Wakes: Mind Blast only (Improved Mind Blast 5/5: 5.5 s) casts every 5.5 s
---------------------------------------------------------------------------
-- A cast starts at 0, 5.5, 11 ... and lands 1.5 s later, inside the fight:
-- casts = ceil((len - 1.5) / 5.5), len uniform on 270..330 s -> about 54.8.
scenarios.sim35_wake_cooldown = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local s = only(Sim, "PRIEST", "shadow", { "mindBlast" }, { talents = { impMindBlast = 5 }, mana = 1e9, length = 300 })
    local plan = Sim.Prepare(s, "sh_full")
    local casts, fights = 0, 60
    for i = 1, fights do
        local _, f = Sim.Fight(s, plan, 7, i)
        local h = f.hits.mindBlast
        local n = 0
        for j = 1, 8 do n = n + (h and h[j] or 0) end
        casts = casts + n
    end
    local per = casts / fights
    check(approx(per, 54.8, 0.7), string.format("Mind Blast casts per 300 s fight: %.2f (by hand 54.8)", per))
    -- Many wakes at once: all kept, in order, each once.
    local f = { t = 0, wakes = {}, nWakes = 0, wake = { at = math.huge } }
    for _, at in ipairs({ 5, 1.5, 3, 1.5, 9, 0, -1 }) do Sim.WakeAt(f, at) end
    check(f.nWakes == 4 and f.wakes[1] == 1.5 and f.wakes[4] == 9 and f.wake.at == 1.5,
        "wakes sorted, duplicates and past times dropped: " .. table.concat(f.wakes, ","))
end

---------------------------------------------------------------------------
-- A DoT refreshed so the new one lands at the old one's last tick keeps it
---------------------------------------------------------------------------
scenarios.sim35_dot_refresh_last_tick = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local s = only(Sim, "WARLOCK", "affliction", { "corruption" }, { talents = {}, mana = 1e9, length = 300, targetLevel = 60 })
    local plan = Sim.Prepare(s, "aff_bolt")
    local landed, ticks = 0, 0
    for i = 1, 40 do
        local _, f = Sim.Fight(s, plan, 3, i)
        local d = f.dots.corruption
        local h = f.hits.corruption
        local hits = h and h[Sim.HIT] or 0
        local nt = d.tick > 0 and math.floor(f.dmg.corruption / d.tick + 0.5) or 0
        ticks = ticks + nt
        landed = landed + (hits - nt)
    end
    -- The last cast of each fight is cut by the fight's end: at most one short per fight.
    local per = ticks / landed
    check(per > 5.75, string.format("Corruption ticks per landed cast: %.2f of 6", per))
end

---------------------------------------------------------------------------
-- Forever spell values: the game's own text first
---------------------------------------------------------------------------
-- The game's descriptions as the mock answers them (C_Spell.GetSpellDescription).
local TEXT = {
    [25304] = "Launches a bolt of frost at the enemy, causing 500 to 540 Frost damage and slowing movement speed by 40% for 9 sec.",
    [9912] = "Causes 120 to 135 Nature damage to the target.",
    [9835] = "Burns the enemy for 135 to 158 Arcane damage and then an additional 240 Arcane damage over 12 sec.",
    [20904] = "An aimed shot that increases ranged damage by 350.",
    [15208] = "Casts a bolt of lightning at the target for 380 to 420 Nature damage.",
    [10314] = "Causes 520 to 560 Holy damage to an Undead or Demon target.",
    [25311] = "Corrupts the target, causing 438 Shadow damage over 18 sec.",
}
local function spellTexts(texts)
    C_Spell = C_Spell or {}
    C_Spell.GetSpellDescription = function(id) return texts[id] end
end

scenarios.sim35_spell_text_parse = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    local p = Sim.ParseSpellText(TEXT[9835])
    check(p.lo == 135 and p.hi == 158 and p.dot == 240 and p.dotSec == 12, "direct and periodic parts")
    check(Sim.ParseSpellText(TEXT[20904]).bonus == 350, "a shot's bonus")
    check(Sim.ParseSpellText("Slams the opponent, causing weapon damage plus 87.").bonus == 87, "weapon damage plus N")
    check(Sim.ParseSpellText("Mind Flay: causing 426 Shadow damage over 3 sec.").lo == nil, "a channel is periodic, not direct")
    check(Sim.ParseSpellText("Launches Arcane Missiles, causing 230 Arcane damage each second for 5 sec.").each == 230, "missiles")
    check(Sim.ParseSpellText("Deals |cffffffff1,234|r Fire damage.").lo == 1234, "colors and thousands separators")
end

-- Each class's damage spells take the game's numbers when its text reads.
scenarios.sim35_spell_text_game_first = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    spellTexts(TEXT)
    local function eff(e, kind, aura)
        for _, x in ipairs(e.eff) do if x[1] == kind and (not aura or x[2] == aura) then return x end end
    end
    local mage = Sim.ReadSpells("MAGE", 60)
    local fb = mage.frostbolt
    check(fb.text and eff(fb, 2)[3] == 500 and eff(fb, 2)[4] == 540, "Frostbolt 500-540 from the text (table 457-493)")
    check(Sim.ClientData().spells.MAGE.frostbolt[#Sim.ClientData().spells.MAGE.frostbolt].eff[2][3] == 457, "the table itself unchanged")
    local druid = Sim.ReadSpells("DRUID", 60)
    check(druid.wrath.text and eff(druid.wrath, 2)[3] == 120, "Wrath from the text")
    local mf = druid.moonfire
    check(eff(mf, 2)[3] == 135 and eff(mf, 2)[4] == 158 and eff(mf, 6, 3)[3] == 60, "Moonfire: direct and 240 / 4 ticks")
    check(not druid.starfire.text, "Starfire without text: the table")
    local hunter = Sim.ReadSpells("HUNTER", 60)
    check(hunter.aimedShot.text and eff(hunter.aimedShot, 121)[3] == 350, "Aimed Shot +350")
    check(Sim.ReadSpells("SHAMAN", 60).lightningBolt.text, "Lightning Bolt from the text")
    check(Sim.ReadSpells("PALADIN", 60).exorcism.text, "Exorcism from the text")
    local wl = Sim.ReadSpells("WARLOCK", 60)
    check(eff(wl.corruption, 6, 3)[3] == 73, "Corruption 438 / 6 ticks = 73")
    -- A text that already holds your spell power: the share comes off (nearer the table).
    spellTexts({ [25304] = "causing 963 to 1003 Frost damage" })
    local withSP = Sim.ReadSpells("MAGE", 60, nil, { [5] = 600 }).frostbolt
    check(withSP.textSP and math.abs(eff(withSP, 2)[3] - (963 - 0.814 * 600)) < 1e-6, "spell power taken off: "
        .. tostring(eff(withSP, 2)[3]))
    -- A misread far from the table (3x) is left out: the table stands.
    spellTexts({ [25304] = "causing 5 to 9 Frost damage" })
    check(not Sim.ReadSpells("MAGE", 60).frostbolt.text, "a misread is not used")
end

-- Closed form on the text's numbers: Frostbolt (spell level 60, no points per
-- level), no crit, a level 60 target: every landed cast = 520 + 0.814 x 500.
scenarios.sim35_spell_text_closed_form = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    spellTexts(TEXT)
    local s = T.simSetups.caster(Sim, "MAGE", "frost", { talents = {}, scrit = 0, targetLevel = 60, sp = 500, mana = 1e9 })
    local plan = Sim.Prepare(s, "frost_bolt")
    local dmg, n = 0, 0
    for i = 1, 30 do
        local _, f = Sim.Fight(s, plan, 5, i)
        local h = f.hits.frostbolt
        dmg, n = dmg + (f.dmg.frostbolt or 0), n + (h and h[Sim.HIT] or 0)
    end
    check(n > 0 and approx(dmg / n, 520 + 0.814 * 500, 0.01), string.format("per landed cast %.2f (by hand %.2f)", dmg / n, 520 + 0.814 * 500))
end

-- Unread on Forever: the result is an estimate (≈ note, flag); Era is not.
scenarios.sim35_estimate_marked = function()
    for _, iface in ipairs({ 16001, 11509 }) do
        local ns = boot(iface)
        local Sim = ns.Sim
        local s = T.simSetups.caster(Sim, "MAGE", "frost", { talents = {} })
        local names = Sim.MarkEstimate(s)
        if iface == 16001 then
            check(names and s.estimate, "Forever: an unread damage spell makes it an estimate")
            check(Sim.ESTIMATE_NOTE:find(Sim.APPROX, 1, true) == 1, "the note starts with ≈")
            check(table.concat(Sim.SpellTextLines(s), string.char(10)):find("frostbolt 25304", 1, true), "the probe names the spell")
            local res = Sim.Execute(s, { fights = 5, minFights = 5, seed = 1, items = {} })
            check(res.estimate == true and has(res.notes, Sim.ESTIMATE_NOTE) and not has(s.notes, Sim.ESTIMATE_NOTE),
                "the result is an estimate and says so (the setup's notes unchanged)")
            check(Sim.SetupGainFlags(s) == "est", "every gain carries the flag")
            -- Read from the text: no estimate.
            for _, e in pairs(s.spells) do e.text = true end
            check(Sim.MarkEstimate(s) == nil and not s.estimate, "every value read: no estimate")
        else
            check(Sim.MarkEstimate(s) == nil and not s.estimate, "Era: the tables are the game's own")
        end
    end
end

---------------------------------------------------------------------------
-- Gain flags: a proc enchant left on the old weapon, a guessed spec, an
-- unread ranged crit; the gain line shows them (Loot's note)
---------------------------------------------------------------------------
local function weaponTooltips(w)
    C_TooltipInfo = { GetItemByID = function(id)
        local x = w[id]
        if not x then return { lines = {} } end
        return { lines = { { leftText = x[1] .. " - " .. x[2] .. " Damage", rightText = string.format("Speed %.2f", x[3]) } } }
    end }
end

scenarios.sim35_gain_flags = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.items[8812] = { classID = 2, subclassID = 4, equipLoc = "INVTYPE_WEAPONMAINHAND", stats = {} }
    MOCK.items[8811] = { equipLoc = "INVTYPE_TRINKET", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 40 } }
    weaponTooltips({ [8812] = { 110, 205, 2.7 } })
    local s = T.simSetups.warrior(Sim, "fury", "dw")
    s.enchants = { [16] = 1900 }
    s.procs = { { key = "e1900", hand = "mh" } }
    s.mh.skillName = nil
    s.items = { [16] = 8813 }   -- the worn weapon (Crusader on it)
    MOCK.items[8813] = { classID = 2, subclassID = 7, equipLoc = "INVTYPE_WEAPON", stats = {} }
    local m, why = Sim.WithItem(s, 8812, 16)
    check(m, "the swap: " .. tostring(why))
    check(m and m.gainFlags == "enc" and has(m.gainNotes, Sim.FLAG_TEXT.enc), "the weapon's Crusader stays behind, said: "
        .. tostring(m and m.gainFlags))
    check(Sim.WithItem(s, 8811, 13).gainFlags == nil, "a trinket swap leaves the enchant alone: no flag")
    -- The setup's own flags ride on every gain of the run.
    s.ambiguous = true
    local res = Sim.Execute(s, { fights = 4, minFights = 4, seed = 1, items = { { 8812, 16 }, { 8811, 13 } } })
    check(res.gains[1].flags == "enc;spec" and res.gains[2].flags == "spec", "flags: " .. tostring(res.gains[1].flags)
        .. " / " .. tostring(res.gains[2].flags))
    -- A hunter whose ranged crit was unreadable (melee crit stood in).
    local h = T.simSetups.hunter and T.simSetups.hunter(Sim, "mm") or nil
    local hs = h or { sources = {} }
    hs.sources = hs.sources or {}
    hs.sources.rcrit = "melee crit"
    check(Sim.SetupGainFlags(hs) == "rcrit", "ranged crit unknown: flagged")
    local text = ns.SimSets.FlagNotes("b3;enc;spec;rcrit;est")
    for _, want in ipairs({ "breaks your 3-piece bonus", Sim.FLAG_TEXT.enc, "which spec?", "ranged crit unknown", Sim.APPROX .. " estimate" }) do
        check(text:find(want, 1, true), "the gain note says: " .. want)
    end
end

-- End to end: a saved gain with flags shows them on the gain line (Loot.Gain's note).
scenarios.sim35_gain_line_notes = function()
    local ns = boot(16001, { playerLevel = 60 })
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[990604] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.items[990603] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    MOCK.equipped[16] = MOCK.ItemLink(990604, "Big Sword")
    ns.Sim.Invalidate()
    local Sim = ns.Sim
    local fp, mv = Sim.Fingerprint()
    check(fp ~= nil, "a fingerprint: " .. tostring(mv))
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {}, weights = {},
        gains = { { item = 990603, slot = 11, pct = 2.5, err = 0.2, dps = 12.5, flags = "b3;enc;spec;rcrit" } } })
    ns.Data.Changed("lootSim")
    local g = ns.Loot.Gain(990603)
    check(type(g) == "table" and g.note, "a gain with a note")
    for _, want in ipairs({ "breaks your 3-piece bonus", "proc enchant", "which spec?", "ranged crit unknown" }) do
        check(g.note:find(want, 1, true), "the gain line says: " .. want .. " (" .. tostring(g.note) .. ")")
    end
end

---------------------------------------------------------------------------
-- Golden values: the generated data pinned. A regeneration that moves one of
-- these must change this table on purpose (with its source in docs/DATA.md).
-- { class, key, spell id, effect kind, aura or false, low, high, coefficient, per level, cast ms, cooldown ms }
---------------------------------------------------------------------------
local GOLDEN = {
    [11509] = {
        { "MAGE", "frostbolt", 25304, 2, false, 515, 555, 0.814, 3.2, 3000, 0 },
        { "MAGE", "fireball", 25306, 2, false, 596, 760, 1, 3.8, 3500, 0 },
        { "MAGE", "fireball", 25306, 6, 3, 19, 19, 0, 0, 3500, 0 },
        { "MAGE", "scorch", 10207, 2, false, 233, 275, 0.429, 2.1, 1500, 0 },
        { "WARLOCK", "shadowBolt", 25307, 2, false, 482, 538, 0.857, 3.1, 3000, 0 },
        { "WARLOCK", "corruption", 25311, 6, 3, 137, 137, 0.167, 0, 2000, 0 },
        { "WARLOCK", "immolate", 25309, 2, false, 279, 279, 0.2, 3.9, 2000, 0 },
        { "PRIEST", "mindBlast", 10947, 2, false, 503, 531, 0.429, 2.6, 1500, 8000 },
        { "PRIEST", "mindFlay", 18807, 6, 3, 142, 142, 0.15, 0, 0, 0 },
        { "PRIEST", "shadowWordPain", 10894, 6, 3, 142, 142, 0.167, 0, 0, 0 },
        { "DRUID", "wrath", 9912, 2, false, 236, 264, 0.571, 2.1, 2000, 0 },
        { "DRUID", "starfire", 25298, 2, false, 496, 584, 1, 3.1, 3500, 0 },
        { "DRUID", "moonfire", 9835, 2, false, 189, 221, 0.15, 3.3, 0, 0 },
        { "DRUID", "shred", 9830, 31, false, 225, 225, 1, 0, 0, 0 },
        { "SHAMAN", "lightningBolt", 15208, 2, false, 419, 467, 0.857, 2.4, 3000, 0 },
        { "SHAMAN", "earthShock", 10414, 2, false, 517, 545, 0.386, 3.1, 0, 6000 },
        -- Exorcism: the six trained ranks (Undead / Demon only); the rune series 415068-415073 is no rank.
        { "PALADIN", "exorcism", 10314, 2, false, 505, 563, 0.429, 3.2, 0, 15000 },
        { "PALADIN", "hammerOfWrath", 24239, 2, false, 504, 556, 0.429, 3.1, 1000, 6000 },
        { "HUNTER", "aimedShot", 20904, 121, false, 600, 600, 1, 0, 3000, 6000 },
        { "HUNTER", "multiShot", 25294, 121, false, 150, 150, 1, 0, 0, 10000 },
        { "HUNTER", "serpentSting", 25295, 6, 3, 111, 111, 0.2, 0, -1000000, 0 },
        { "WARRIOR", "mortalStrike", 21553, 121, false, 160, 160, 1, 0, 0, 6000 },
        { "WARRIOR", "heroicStrike", 25286, 17, false, 157, 157, 1, 0, 0, 0 },
        { "WARRIOR", "bloodthirst", 23894, 2, false, 45, 45, 1, 0, 0, 6000 },
        { "ROGUE", "sinisterStrike", 11294, 121, false, 68, 68, 1, 0, 0, 0 },
        { "ROGUE", "eviscerate", 31016, 2, false, 54, 162, 1, 0, 0, 0 },
    },
    -- Forever: the value +- half its SpellEffect.Variance (a range, as the game's text shows).
    [16001] = {
        { "MAGE", "frostbolt", 25304, 2, false, 457, 493, 0.814, 3.2, 3000, 0 },
        { "MAGE", "fireball", 25306, 2, false, 425, 541, 1, 3, 3500, 0 },
        { "WARLOCK", "shadowBolt", 25307, 2, false, 253, 283, 0.857, 1.9, 3000, 0 },
        { "WARLOCK", "corruption", 25311, 6, 3, 73, 73, 0.2, 0, 2000, 0 },
        { "PRIEST", "mindBlast", 10947, 2, false, 472, 498, 0.429, 2.6, 1500, 8000 },
        { "PRIEST", "mindFlay", 18807, 6, 3, 130, 130, 0.167, 0, 0, 0 },
        { "DRUID", "wrath", 9912, 2, false, 86, 96, 0.571, 1, 2000, 0 },
        { "DRUID", "starfire", 25298, 2, false, 490, 576, 1, 3.4, 3500, 0 },
        { "DRUID", "moonfire", 9835, 6, 3, 60, 60, 0.13, 0, 0, 0 },
        { "SHAMAN", "lightningBolt", 15208, 2, false, 334, 372, 0.714, 2.1, 2500, 0 },
        { "SHAMAN", "chainLightning", 10605, 2, false, 482, 538, 0.714, 3.3, 2500, 6000 },
        { "PALADIN", "exorcism", 10314, 2, false, 475, 529, 0.429, 3.2, 0, 15000 },
        { "HUNTER", "aimedShot", 20904, 121, false, 350, 350, 1, 0, 2000, 6000 },
        { "HUNTER", "arcaneShot", 14287, 2, false, 280, 280, 0, 0, -1000000, 6000 },
        { "WARRIOR", "mortalStrike", 21553, 121, false, 160, 160, 1, 0, 0, 6000 },
        { "WARRIOR", "slam", 11605, 17, false, 87, 87, 1, 0, 1500, 15000 },
        { "ROGUE", "eviscerate", 31016, 2, false, 54, 162, 1, 0, 0, 0 },
    },
}
-- Hand tables and constants: { path, value }.
local GOLDEN_MISC = {
    { { "armor", 63 }, 3731 }, { { "armor", 60 }, 3550 },
    { { "classStats", "MAGE", "intPerCrit60" }, 59.5 }, { { "classStats", "PRIEST", "intPerCrit60" }, 59.2 },
    { { "classStats", "WARLOCK", "intPerCrit60" }, 60.61 }, { { "classStats", "HUNTER", "agiPerCrit60" }, 53 },
    { { "classStats", "ROGUE", "agiPerCrit60" }, 29 }, { { "classStats", "WARRIOR", "apPerStr" }, 2 },
    { { "executePerRage", 5 }, 15 },
}

scenarios.sim35_golden_data = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local c, all = ns.Sim.ClientData()
        for _, g in ipairs(GOLDEN[iface]) do
            local class, key, id, kind, aura, lo, hi, coef, per, cast, cd = unpack(g)
            local list = c.spells[class] and c.spells[class][key]
            local e = list and list[#list]
            local label = string.format("%d %s %s", iface, class, key)
            check(e and e.id == id, label .. ": top rank " .. id .. " (got " .. tostring(e and e.id) .. ")")
            local x
            for _, y in ipairs(e.eff) do if y[1] == kind and (not aura or y[2] == aura) then x = y break end end
            check(x, label .. ": effect " .. kind)
            check(x[3] == lo and x[4] == hi, string.format("%s: %s-%s (got %s-%s)", label, lo, hi, tostring(x[3]), tostring(x[4])))
            check(approx(x[6] or 0, coef, 1e-9), string.format("%s: coefficient %s (got %s)", label, coef, tostring(x[6])))
            check(approx(x[8] or 0, per, 1e-9), string.format("%s: per level %s (got %s)", label, per, tostring(x[8])))
            check((e.cast or 0) == cast and (e.cd or 0) == cd, string.format("%s: cast %s cd %s (got %s %s)", label, cast, cd,
                tostring(e.cast), tostring(e.cd)))
        end
        for _, m in ipairs(GOLDEN_MISC) do
            local v = all
            for _, k in ipairs(m[1]) do v = type(v) == "table" and v[k] or nil end
            check(v == m[2], iface .. " " .. table.concat(m[1], ".") .. " = " .. tostring(m[2]) .. " (got " .. tostring(v) .. ")")
        end
        -- Procs (hand table): Crusader 1 PPM, Hand of Justice 2 % (Forever 1 % against the dummy, its
        -- client text; both with the client's 2 s internal cooldown).
        check(c.procs.e1900 and c.procs.e1900.ppm == 1, iface .. " Crusader 1 PPM")
        local hoj = iface == 16001 and 1 or 2
        check(c.procs.i11815 and c.procs.i11815.chance == hoj and c.procs.i11815.icd == 2,
            iface .. " Hand of Justice " .. hoj .. " %, 2 s cooldown")
    end
end

---------------------------------------------------------------------------
-- /talod probe: every class's damage spells, the text next to the table
---------------------------------------------------------------------------
scenarios.sim35_probe_spell_text = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    spellTexts(TEXT)
    local want = { DRUID = { "wrath", "moonfire", "starfire" }, SHAMAN = { "lightningBolt" }, PALADIN = { "exorcism" },
        HUNTER = { "aimedShot" }, MAGE = { "frostbolt" } }
    for class, keys in pairs(want) do
        local s = { class = class, spells = Sim.ReadSpells(class, 60) }
        Sim.MarkEstimate(s)
        local lines = Sim.SpellTextLines(s)
        local all = table.concat(lines, "\n")
        check(lines[1]:find("[VERIFY]", 1, true), class .. ": the probe header carries [VERIFY]")
        for _, key in ipairs(keys) do
            check(all:find("  " .. key .. " ", 1, true), class .. ": " .. key .. " listed")
        end
    end
    local d = { class = "DRUID", spells = Sim.ReadSpells("DRUID", 60) }
    Sim.MarkEstimate(d)
    local all = table.concat(Sim.SpellTextLines(d), "\n")
    check(all:find("wrath 9912: table hit:86-96", 1, true) and all:find("used hit:120-135", 1, true), "Wrath: table 86-96, text 120-135")
    check(all:find("starfire 25298: table hit:490-576", 1, true) and all:find("(generated, no text)", 1, true), "Starfire: table, no text")
    check(d.estimate, "Forever: Starfire unread, the result an estimate")
    -- The whole probe runs for a mock character and lists the spell text block.
    MOCK.class = "DRUID"
    MOCK.units.player.level = 60
    local ok, lines = pcall(Sim.ProbeLines)
    check(ok and type(lines) == "table", "the probe runs: " .. tostring(lines))
end

-- An estimate is saved with its run (an 11th field, only then) and read back.
scenarios.sim35_estimate_saved = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    Sim.Save({ fp = "esttest", model = 4001, dps = 300, err = 1, fights = 10, shares = { frostbolt = 1 }, outcomes = {},
        gains = {}, weights = {}, estimate = true })
    Sim.Save({ fp = "exacttest", model = 4001, dps = 300, err = 1, fights = 10, shares = { frostbolt = 1 }, outcomes = {},
        gains = {}, weights = {} })
    check(Sim.LastRun("esttest", 4001).estimate == true and not Sim.LastRun("exacttest", 4001).estimate, "read back")
    local store = ns.DB().lootSim[ns.Store.CharKey()]
    check(select("#", strsplit("|", store.runs.exacttest)) == 10, "a plain run keeps 10 fields")
end

---------------------------------------------------------------------------
-- Closed forms with the numbers written by hand (not read from the data):
-- the data and the engine both pinned. No talents, no crit, a level 60
-- target (no partial resist), 500 spell power, every landed cast.
---------------------------------------------------------------------------
scenarios.sim35_closed_form_by_hand = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local cases = {
        -- Frostbolt R11: (515 + 555) / 2 + 0.814 x 500 (spell level 60: no points per level).
        { "MAGE", "frost", "frostbolt", "frost_bolt", 535 + 0.814 * 500 },
        -- Mind Blast R9: (503 + 531) / 2 + 2.6 x (60 - 58) + 0.429 x 500.
        { "PRIEST", "shadow", "mindBlast", "sh_full", 517 + 2.6 * 2 + 0.429 * 500 },
        -- Shadow Bolt R10: (482 + 538) / 2 + 0.857 x 500.
        { "WARLOCK", "destruction", "shadowBolt", "des_bolt", 510 + 0.857 * 500 },
    }
    for _, c in ipairs(cases) do
        local class, spec, key, variant, want = c[1], c[2], c[3], c[4], c[5]
        local s = only(Sim, class, spec, { key }, { talents = {}, scrit = 0, targetLevel = 60, sp = 500, mana = 1e9 })
        local plan = Sim.Prepare(s, variant)
        local dmg, n = 0, 0
        for i = 1, 20 do
            local _, f = Sim.Fight(s, plan, 9, i)
            local h = f.hits[key]
            dmg, n = dmg + (f.dmg[key] or 0), n + (h and h[Sim.HIT] or 0)
        end
        -- The roll is uniform between low and high: the mean over many casts, within 1 %.
        check(n > 20 and approx(dmg / n, want, want * 0.01), string.format("%s per landed cast %.1f (by hand %.1f)", key, dmg / n, want))
    end
end
