-- The class models after their check: one
-- scenario per fault, each failing on the models before the fix. Druid
-- form haste, a hunter's "+Attack Power" items, cooldown talents on the
-- game's base cooldown, Winter's Chill per client, Demonic Sacrifice with
-- Ruin, Efficiency on a game cost, Improved Battle Shout leaving the sheet,
-- Trueshot Aura's party value, Forever's Shadowform, mana per 5 for the
-- hybrids, points per level, weight stats, Flurry charges, a cat without a
-- finisher, Bestial Wrath's mana, Moonfire and Nature's Grace, Forever's Fire
-- Power, Bloodthirst's ranks, Forever talent readings, isolated test talents.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return math.abs(a - b) <= tol end
local function has(list, x) for _, v in ipairs(list or {}) do if v == x then return true end end return false end

-- (low + high) / 2 + points per level up to the holder's maximum level.
local function At(holder, row, level)
    local v = (row[3] + row[4]) / 2
    if (row[8] or 0) ~= 0 and (holder.maxLevel or 0) > 0 then
        v = v + row[8] * math.max(0, math.min(level, holder.maxLevel) - (holder.level or 0))
    end
    return v
end
local function Row(effs, ...)
    for _, e in ipairs(effs or {}) do
        for i = 1, select("#", ...) do if e[1] == select(i, ...) then return e end end
    end
end

local function weaponTooltips(list)
    C_TooltipInfo = { GetItemByID = function(id)
        local w = list[id]
        if not w then return { lines = {} } end
        return { lines = { { leftText = w[1] .. " - " .. w[2] .. " Damage", rightText = string.format("Speed %.2f", w[3]) } } }
    end }
end

---------------------------------------------------------------------------
-- HIGH 1: Cat / Bear Form haste from the form's speed, not the staff's
---------------------------------------------------------------------------
scenarios.sim_model_druid_form_haste = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.units.player.level = 60
    MOCK.class = "DRUID"
    MOCK.items[19361] = { classID = 2, subclassID = 10, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(19361, "Big Staff")
    weaponTooltips({ [19361] = { 100, 200, 3.2 } })              -- a readable 3.2 s staff
    GetShapeshiftFormID = function() return 1 end
    UnitDamage = function() return 70, 80, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 1.0 end
    local setup, why = Sim.CurrentSetup()
    check(setup and setup.spec == "cat", "cat setup (" .. tostring(why) .. ")")
    -- Before: haste = 3.2 / 1.0 - 1 = 220 %.
    check(setup.stats.haste == 0 and setup.mh.speed == 1.0, "Cat Form at 1.0 s: no haste (" .. tostring(setup.stats.haste) .. ")")
    -- Closed form: one white swing a second.
    local res = Sim.Execute(setup, { fights = 40, minFights = 40, seed = 3, variant = "shred_bite" })
    local perSec = res.outcomes.white.n / 40 / 180
    check(perSec > 0.9 and perSec < 1.1, string.format("white swings per second %.3f (about 1)", perSec))
    -- A real haste (sheet 0.8 s in Cat Form): 25 %.
    UnitAttackSpeed = function() return 0.8 end
    setup = Sim.CurrentSetup()
    check(approx(setup.stats.haste, 25, 1e-9) and setup.mh.speed == 1.0, "0.8 s in Cat Form: 25 % haste " .. setup.stats.haste)
    -- Bear Form: 2.5 s whatever the staff.
    GetShapeshiftFormID = function() return 5 end
    UnitAttackSpeed = function() return 2.5 end
    setup = Sim.CurrentSetup()
    check(setup and setup.spec == "bear" and setup.stats.haste == 0 and setup.mh.speed == 2.5, "Bear Form at 2.5 s: no haste")
    -- An item swap in form keeps the paws and the haste.
    weaponTooltips({ [19361] = { 100, 200, 3.2 }, [19362] = { 120, 220, 3.4 } })
    MOCK.items[19362] = { classID = 2, subclassID = 10, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 25 } }
    local s2 = Sim.WithItem(setup, 19362, 16)
    check(s2 and s2.mh.kind == "paw" and s2.stats.haste == 0, "a staff swap in form: paws, no haste")
end

---------------------------------------------------------------------------
-- HIGH 2: "+Attack Power" items raise a hunter's ranged attack power
---------------------------------------------------------------------------
scenarios.sim_model_hunter_item_ap = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.items[19371] = { equipLoc = "INVTYPE_NECK", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 60 } }
    MOCK.items[19372] = { equipLoc = "INVTYPE_NECK", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 60, ITEM_MOD_RANGED_ATTACK_POWER_SHORT = 60 } }
    MOCK.items[19373] = { equipLoc = "INVTYPE_NECK", stats = { ITEM_MOD_MELEE_ATTACK_POWER_SHORT = 60 } }
    MOCK.items[19374] = { equipLoc = "INVTYPE_NECK", stats = { ITEM_MOD_STAMINA_SHORT = 5 } }
    local a = Sim.ItemStats(19371)
    check(a and a.ap == 60 and a.rap == 60, "+60 Attack Power: 60 melee and 60 ranged")
    local b = Sim.ItemStats(19372)
    check(b and b.ap == 60 and b.rap == 60, "the game names the ranged part: counted once (" .. tostring(b and b.rap) .. ")")
    local c = Sim.ItemStats(19373)
    check(c and c.ap == 60 and c.rap == nil, "melee-only attack power: no ranged")
    local s = T.simSetups.hunter(Sim, "mm")
    s.items = { [2] = 19374 }
    local with = Sim.WithItem(s, 19371, 2)
    local plain = Sim.WithItem(s, 19374, 2)
    check(with and approx(with.stats.rap, s.stats.rap + 60, 1e-9), "the item's 60 lands on ranged attack power")
    local x = Sim.Execute(plain, { fights = 60, minFights = 60, seed = 4, variant = "aimed_multi" })
    local y = Sim.Execute(with, { fights = 60, minFights = 60, seed = 4, variant = "aimed_multi" })
    check(y.dps > x.dps, string.format("a hunter gains from +Attack Power: %.2f > %.2f", y.dps, x.dps))
end

---------------------------------------------------------------------------
-- HIGH 3: GetSpellBaseCooldown is the base: cooldown talents still apply
---------------------------------------------------------------------------
scenarios.sim_model_base_cooldown = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    local mb = Sim.ReadSpells("PRIEST", 60).mindBlast
    local arcane = Sim.ReadSpells("HUNTER", 60).arcaneShot
    local judge = Sim.ReadSpells("PALADIN", 60).judgement
    MOCK.spellCooldowns = { [mb.id] = 8000, [arcane.id] = 6000, [judge.id] = 10000 }
    local e = Sim.ReadSpells("PRIEST", 60).mindBlast
    check(e.cd == 8000 and not e.cdGame and e.cdFrom == "game (base)", "the game's base cooldown, not marked talent-aware")
    -- Improved Mind Blast 5/5.
    local pr = T.simSetups.caster(Sim, "PRIEST", "shadow")
    local plan = Sim.Prepare(pr, "sh_full")
    local want = (8000 + pr.tv.impMindBlast) / 1000
    check(pr.tv.impMindBlast < 0 and approx(plan.model.mindBlast.cd, want, 1e-9),
        string.format("Mind Blast %.2f s with Improved Mind Blast (want %.2f)", plan.model.mindBlast.cd, want))
    -- Improved Arcane Shot 5/5.
    local h = T.simSetups.hunter(Sim, "mm")
    plan = Sim.Prepare(h, "multi_arcane")
    want = 6 + h.tv.impArcaneShot / 1000
    check(h.tv.impArcaneShot < 0 and approx(plan.model.arcane.cd, want, 1e-9),
        string.format("Arcane Shot %.2f s with Improved Arcane Shot (want %.2f)", plan.model.arcane.cd, want))
    -- Improved Judgement 2/2.
    local pa = T.simSetups.paladin(Sim, "ret")
    plan = Sim.Prepare(pa, "soc")
    want = 10 + pa.tv.impJudgement / 1000
    check(pa.tv.impJudgement < 0 and approx(plan.model.judge.cd, want, 1e-9),
        string.format("Judgement %.2f s with Improved Judgement (want %.2f)", plan.model.judge.cd, want))
end

---------------------------------------------------------------------------
-- HIGH 4 + LOW: Winter's Chill per client; Era's only on Frost spells
---------------------------------------------------------------------------
scenarios.sim_model_winters_chill = function()
    -- Forever: the talent only feeds Cone of Cold (client text): no change to a Frostbolt mage.
    local ns = boot(16001)
    local Sim = ns.Sim
    local with = T.simSetups.caster(Sim, "MAGE", "frost", { talents = { wintersChill = 5 }, mana = 1e9 })
    local without = T.simSetups.caster(Sim, "MAGE", "frost", { talents = {}, mana = 1e9 })
    local a = Sim.Execute(with, { fights = 40, minFights = 40, seed = 5, variant = "frost_bolt" })
    local b = Sim.Execute(without, { fights = 40, minFights = 40, seed = 5, variant = "frost_bolt" })
    check(a.dps == b.dps, string.format("Forever: Winter's Chill adds no crit (%.2f vs %.2f)", a.dps, b.dps))
    -- Era: Frost spells +2 % crit per stack; Fire Blast none.
    ns = boot(11509)
    Sim = ns.Sim
    local s = T.simSetups.caster(Sim, "MAGE", "frost", { talents = { wintersChill = 5 }, mana = 1e9, scrit = 8 })
    local r = Sim.Execute(s, { fights = 300, minFights = 300, seed = 6, variant = "frost_blast" })
    local function landedCrit(o) return o.crit / (1 - (o.resist or 0)) end
    local fb = r.outcomes.fireBlast
    local se = math.sqrt(0.08 * 0.92 / (fb.n * (1 - fb.resist)))
    check(math.abs(landedCrit(fb) - 0.08) <= 4 * se,
        string.format("Era: Fire Blast crit %.4f = the sheet's 8 %% (Winter's Chill is Frost only)", landedCrit(fb)))
    check(landedCrit(r.outcomes.frostbolt) > 0.08 + 0.05,
        string.format("Era: Frostbolt crit %.4f with the stacks", landedCrit(r.outcomes.frostbolt)))
end

---------------------------------------------------------------------------
-- HIGH 5: Ruin + Demonic Sacrifice keeps the sacrifice's Shadow damage
---------------------------------------------------------------------------
scenarios.sim_model_ds_ruin = function()
    for _, iface in ipairs({ 11509, 16001 }) do
        local ns = boot(iface)
        local Sim = ns.Sim
        local talents = { ruin = 1, demonicSacrifice = 1, devastation = 5, bane = 5, impShadowBolt = 5, cataclysm = 5 }
        local s = T.simSetups.caster(Sim, "WARLOCK", "destruction", { talents = talents })
        local WL = Sim.ModelFor("WARLOCK")
        check(WL.Spec(s) == "destruction", iface .. ": DS / Ruin reads as Destruction")
        local keys = {}
        for _, v in ipairs(WL.Variants(s)) do keys[#keys + 1] = v[1] end
        check(has(keys, "des_sac"), iface .. ": a sacrificing variant (" .. table.concat(keys, ", ") .. ")")
        local sac = Sim.Execute(s, { fights = 60, minFights = 60, seed = 7, variant = "des_sac" })
        local bolt = Sim.Execute(T.simSetups.caster(Sim, "WARLOCK", "destruction", { talents = talents }),
            { fights = 60, minFights = 60, seed = 7, variant = "des_bolt" })
        check(sac.outcomes.demonicSacrifice and sac.dps > bolt.dps * 1.08,
            string.format("%d: the sacrifice's Shadow damage counts: %.1f vs %.1f", iface, sac.dps, bolt.dps))
        local auto = Sim.Execute(T.simSetups.caster(Sim, "WARLOCK", "destruction", { talents = talents }), { fights = 30, minFights = 30, seed = 8 })
        check(auto.variant == "des_sac" or auto.variant == "des_sac_corr", iface .. ": a sacrificing variant wins the pick (" .. tostring(auto.variant) .. ")")
    end
end

---------------------------------------------------------------------------
-- MEDIUM 6: Efficiency is not taken off a cost the game reported
---------------------------------------------------------------------------
scenarios.sim_model_efficiency_game_cost = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local h = T.simSetups.hunter(Sim, "mm")
    local base = h.spells.aimedShot.cost
    local plan = Sim.Prepare(h, "aimed_multi")
    check(h.tv.efficiency < 0 and approx(plan.model.aimed.cost, base * (1 + h.tv.efficiency / 100), 1e-9),
        "table cost: Efficiency applied")
    h.spells.aimedShot.cost, h.spells.aimedShot.costGame = 279, true
    plan = Sim.Prepare(h, "aimed_multi")
    check(plan.model.aimed.cost == 279, "the game's cost (talents included) as it is: " .. plan.model.aimed.cost)
end

---------------------------------------------------------------------------
-- MEDIUM 7: your own Improved Battle Shout leaves the sheet whole
---------------------------------------------------------------------------
scenarios.sim_model_battle_shout_buff = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    local ranks = c.talents.WARRIOR.impBattleShout.ranks
    local shout = 25289
    local b = c.buffs[shout]
    check(b and b.ap == 232, "Battle Shout (rank 7) in the buff table: 232")
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 1290, 0, 0 end        -- 1000 + the shout with 5/5: 290
    MOCK.items[19019] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(19019, "Big Sword")
    IsPlayerSpell = function(id) return id == ranks[5] or id == shout end
    MOCK.units.player.buffs = { { spellId = shout, name = "Battle Shout" } }
    local setup, why = Sim.CurrentSetup()
    check(setup and setup.talents.impBattleShout == 5, "5/5 Improved Battle Shout read (" .. tostring(why) .. ")")
    check(approx(setup.stats.ap, 1000, 1e-9), "the whole shout (290) leaves the sheet: AP " .. setup.stats.ap)
    local plan = Sim.Prepare(setup, "bt_ww_40")
    check(plan.model.bs and approx(plan.model.bs.ap, 290, 1e-9), "and the model puts 290 back")
    MOCK.units.player.buffs = nil
end

---------------------------------------------------------------------------
-- MEDIUM 8 (partly): Trueshot Aura's party value on both sides
---------------------------------------------------------------------------
scenarios.sim_model_trueshot_party = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local b = Sim.ClientData().buffs[20906]
    check(b and b.ap == 100 and b.rap == 100, "Trueshot Aura rank 3 takes 100 / 100 off the sheet (" .. tostring(b and b.rap) .. ")")
    local h = T.simSetups.hunter(Sim, "mm")
    local plan = Sim.Prepare(h, "aimed_multi")
    check(plan.model.tsa and plan.model.tsa.rap == b.rap, "the MM hunter puts back the same " .. tostring(plan.model.tsa and plan.model.tsa.rap))
end

---------------------------------------------------------------------------
-- MEDIUM 9: Forever's Shadowform crit bonus and Shadow mana cost
---------------------------------------------------------------------------
scenarios.sim_model_forever_shadowform = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    local s = T.simSetups.caster(Sim, "PRIEST", "shadow")
    local plan = Sim.Prepare(s, "sh_full").model
    check(plan.form and approx(plan.mindBlast.opts.critMul, 2.0, 1e-9), "Forever: Shadow crits x2.0 in Shadowform " .. plan.mindBlast.opts.critMul)
    check(approx(plan.mindBlast.costMul, 0.5, 1e-9), "Forever: Shadow spells cost half (table cost)")
    s.spells.mindBlast.costGame = true
    s.buffs = { subtracted = { s.spells.shadowform.id } }
    plan = Sim.Prepare(s, "sh_full").model
    check(approx(plan.mindBlast.costMul, 1, 1e-9), "a cost read in Shadowform already has the cut")
    ns = boot(11509)
    Sim = ns.Sim
    plan = Sim.Prepare(T.simSetups.caster(Sim, "PRIEST", "shadow"), "sh_full").model
    check(plan.form and plan.mindBlast.opts.critMul == 1.5 and plan.mindBlast.costMul == 1, "Era's Shadowform: neither")
end

---------------------------------------------------------------------------
-- MEDIUM 10: mana per 5 for Paladin and Shaman
---------------------------------------------------------------------------
scenarios.sim_model_hybrid_mp5 = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    for _, case in ipairs({ { "shaman", "ele", "lb" }, { "paladin", "ret", "soc_cons" } }) do
        local function make(mp5)
            local s = T.simSetups[case[1]](Sim, case[2], { length = 300 })
            s.stats.mana, s.stats.regen, s.stats.regenCast, s.stats.mp5 = 2500, 2, 0, mp5
            return s
        end
        local a = Sim.Execute(make(0), { fights = 40, minFights = 40, seed = 9, variant = case[3] })
        local b = Sim.Execute(make(40), { fights = 40, minFights = 40, seed = 9, variant = case[3] })
        check(b.dps > a.dps, string.format("%s: +40 mana per 5 is worth damage (%.2f > %.2f)", case[1], b.dps, a.dps))
    end
end

---------------------------------------------------------------------------
-- MEDIUM 11 + LOW: points per level (hybrids, druid, Arcane Missiles)
---------------------------------------------------------------------------
scenarios.sim_model_points_per_level = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    -- Shaman: Lightning Bolt, Chain Lightning, Flametongue, Rockbiter.
    local sh = T.simSetups.shaman(Sim, "ele")
    local p = Sim.Prepare(sh, "lb_cl").model
    for _, k in ipairs({ { "lightningBolt", "lb" }, { "chainLightning", "cl" } }) do
        local e = sh.spells[k[1]]
        local row = Row(e.eff, 2)
        local want = At(e, row, 60)
        check(want > (row[3] + row[4]) / 2 and approx(p[k[2]].base, want, 1e-9),
            string.format("%s %.1f with its points per level (want %.1f)", k[1], p[k[2]].base, want))
    end
    local enh = T.simSetups.shaman(Sim, "enh")
    p = Sim.Prepare(enh, "ft").model
    local ft = enh.spells.flametongueWeapon.refs[1]
    local frow = Row(ft.eff, 3, 2)
    local fwant = At(ft, frow, 60) * enh.mh.speed / 100 * (1 + (enh.tv.elementalWeaponsFT or 0) / 100)
    local proc
    for _, x in ipairs(p.procs) do if x.key == "flametongue" then proc = x end end
    check(ft.maxLevel and At(ft, frow, 60) > (frow[3] + frow[4]) / 2 and proc and approx(proc.base, fwant, 1e-9),
        string.format("Flametongue %.2f per hit (want %.2f)", proc and proc.base or -1, fwant))
    local list = c.spells.SHAMAN.rockbiterWeapon
    local rb
    for i = #list, 1, -1 do if (list[i].level or 0) <= 60 then rb = list[i] break end end
    local ench = Row(rb.eff, 54, 360)[5]
    local rref = rb.refs[1]
    local rrow = Row(rref.eff, 6)
    enh.tempEnchants = { mh = ench }
    p = Sim.Prepare(enh, "wf").model
    check(rref.maxLevel and approx(-p.apAdjust, At(rref, rrow, 60), 1e-9) and At(rref, rrow, 60) > (rrow[3] + rrow[4]) / 2,
        string.format("Rockbiter %.1f AP with its points per level", -p.apAdjust))
    -- Paladin: Seal of Righteousness per swing and its Judgement.
    local pa = T.simSetups.paladin(Sim, "ret")
    p = Sim.Prepare(pa, "sor").model
    local sor = pa.spells.sealOfRighteousness.refs[1]
    local value = At(sor, sor.eff[2], 60)
    check(sor.maxLevel and value > (sor.eff[2][3] + sor.eff[2][4]) / 2 and approx(p.sor.hit, value * pa.mh.speed / 100, 1e-9),
        string.format("Seal of Righteousness %.2f per swing", p.sor.hit))
    if p.sor.judge then
        check(approx(p.sor.judge.base, At(sor, sor.eff[1], 60), 1e-9), "Judgement of Righteousness with its points per level")
    end
    -- Druid: Wrath and Moonfire.
    local d = T.simSetups.druid(Sim, "balance")
    p = Sim.Prepare(d, "wrath").model
    local w = d.spells.wrath
    local wrow = Row(w.eff, 2)
    check(At(w, wrow, 60) > (wrow[3] + wrow[4]) / 2 and approx(p.nuke.base, At(w, wrow, 60), 1e-9),
        string.format("Wrath %.1f with its points per level", p.nuke.base))
    -- Mage: Arcane Missiles below its top rank (the missile spell's own levels).
    local m = T.simSetups.caster(Sim, "MAGE", "arcane")
    local ranks = c.spells.MAGE.arcaneMissiles
    local am = ranks[#ranks - 1]
    m.spells.arcaneMissiles = am
    p = Sim.Prepare(m, "arc_missiles").model
    local mrow = Row(am.tr, 2)
    local mwant = At({ level = am.trLevel, maxLevel = am.trMaxLevel }, mrow, 60)
    check(am.trMaxLevel and mwant > (mrow[3] + mrow[4]) / 2 and approx(p.arcaneMissiles.mBase, mwant, 1e-9),
        string.format("Arcane Missiles %.1f per missile (want %.1f)", p.arcaneMissiles.mBase, mwant))
end

---------------------------------------------------------------------------
-- MEDIUM 12 + LOW: weight stats name every stat the fight uses, per spec
---------------------------------------------------------------------------
scenarios.sim_model_weight_stats = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local function list(class, spec)
        local w = Sim.ModelFor(class).weightStats
        if type(w) == "function" then return w({ spec = spec, talents = {}, tv = {} }) end
        return w
    end
    check(has(list("SHAMAN", "enh"), "str"), "Enhancement: Strength")
    check(has(list("SHAMAN", "ele"), "spi") and has(list("SHAMAN", "ele"), "mp5"), "Elemental: Spirit and mana per 5")
    check(has(list("PALADIN", "ret"), "int") and has(list("PALADIN", "ret"), "mp5"), "Paladin: Intellect and mana per 5")
    for _, class in ipairs({ "MAGE", "WARLOCK", "PRIEST" }) do check(has(list(class, "x"), "mp5"), class .. ": mana per 5") end
    local cat, bal = list("DRUID", "cat"), list("DRUID", "balance")
    check(not has(cat, "sp") and not has(cat, "int") and has(cat, "agi"), "cat: no spell stats")
    check(not has(bal, "ap") and not has(bal, "agi") and has(bal, "sp") and has(bal, "mp5"), "balance: no melee stats")
    -- The estimate counts an Enhancement shaman's Strength now.
    local s = T.simSetups.shaman(Sim, "enh")
    local res = Sim.Execute(s, { fights = 30, minFights = 30, seed = 2, variant = "wf", weights = true })
    check(res.weights.str and res.weights.str.w > 0, "a Strength weight above 0")
end

---------------------------------------------------------------------------
-- LOW: a crit right after a crit leaves 3 Flurry charges (warrior, shaman)
---------------------------------------------------------------------------
scenarios.sim_model_flurry_charges = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local white, yellow = Sim.WhiteSwing, Sim.YellowHit
    -- Every attack crits.
    Sim.WhiteSwing = function(f, hand) f.model.OnWeaponHit(f, hand, Sim.CRIT, 100, false) return Sim.CRIT end
    Sim.YellowHit = function(f, key, hand) f.model.OnWeaponHit(f, hand, Sim.CRIT, 100, true) return Sim.CRIT end
    for _, case in ipairs({ { "WARRIOR", T.simSetups.warrior(Sim, "fury", "dw"), "bt_ww_40" },
                            { "SHAMAN", T.simSetups.shaman(Sim, "enh"), "wf" } }) do
        local model = Sim.ModelFor(case[1])
        local act, lowest = model.Act, 99
        model.Act = function(f) if f.t > 1 then lowest = math.min(lowest, f.flurry) end return act(f) end
        Sim.Fight(case[2], Sim.Prepare(case[2], case[3]), 1, 1)
        model.Act = act
        check(lowest == 3, case[1] .. ": every swing crits, Flurry stays at 3 charges (lowest " .. lowest .. ")")
    end
    Sim.WhiteSwing, Sim.YellowHit = white, yellow
end

---------------------------------------------------------------------------
-- LOW: a cat without Ferocious Bite keeps building at 5 combo points
---------------------------------------------------------------------------
scenarios.sim_model_cat_no_finisher = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local s = T.simSetups.druid(Sim, "cat")
    s.spells.ferociousBite = nil
    local res = Sim.Execute(s, { fights = 30, minFights = 30, seed = 3, variant = "shred_bite" })
    local per = res.outcomes.shred.n / 30
    check(per > 20, string.format("no finisher known: %.1f Shreds per fight (energy-bound, no idling)", per))
end

---------------------------------------------------------------------------
-- LOW: Bestial Wrath pays its mana
---------------------------------------------------------------------------
scenarios.sim_model_bestial_wrath_mana = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local s = T.simSetups.hunter(Sim, "bm")
    s.stats.regen, s.stats.regenCast = 0, 0
    local plan = Sim.Prepare(s, "multi_arcane")
    local p = plan.model
    p.multi, p.arcane, p.sting, p.rapid, p.aimed = nil, nil, nil, nil, nil
    check(p.bw, "Bestial Wrath in the plan")
    p.bw.cost = 100
    local _, f = Sim.Fight(s, plan, 1, 1)
    check(f.mana == s.stats.mana - 200, string.format("two Bestial Wraths cost 200 mana: %.0f left of %.0f", f.mana, s.stats.mana))
end

---------------------------------------------------------------------------
-- LOW: a Moonfire crit starts Nature's Grace
---------------------------------------------------------------------------
scenarios.sim_model_moonfire_grace = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local s = T.simSetups.druid(Sim, "balance")
    s.stats.scrit = 100
    local plan = Sim.Prepare(s, "wrath")
    plan.model.nuke, plan.model.is = nil, nil                  -- Moonfire only
    local _, f = Sim.Fight(s, plan, 1, 1)
    check(plan.model.grace > 0 and f.graceUp == true, "a Moonfire crit: the next cast is faster")
end

---------------------------------------------------------------------------
-- LOW: Forever's Fire Power counts your Fire effects on the target
---------------------------------------------------------------------------
scenarios.sim_model_forever_fire_power = function()
    local ns = boot(16001)
    local Sim = ns.Sim
    local s = T.simSetups.caster(Sim, "MAGE", "fire", { mana = 1e9 })
    local per = s.tv.firePower
    local plan = Sim.Prepare(s, "fire_plain")
    check(per > 0 and plan.model.firePowerPer == per, "Forever: Fire Power per effect " .. tostring(plan.model.firePowerPer))
    local seen, lo, hi = 0, 99, 0
    local hitFn = Sim.SpellHit
    Sim.SpellHit = function(f, key, school, ...)
        if school == 3 and f.smul then
            local m = f.smul[3]
            seen = seen + 1
            lo, hi = math.min(lo, m), math.max(hi, m)
        end
        return hitFn(f, key, school, ...)
    end
    for i = 1, 5 do Sim.Fight(s, plan, 2, i) end
    Sim.SpellHit = hitFn
    check(seen > 0 and lo == 1, "no Fire effect on the target yet: no bonus")
    check(hi > 1 and hi <= 1 + 4 * per / 100 + 1e-9, string.format("with burns and Ignite up: x%.3f (at most x%.3f)", hi, 1 + 4 * per / 100))
end

---------------------------------------------------------------------------
-- LOW: generator: Era Bloodthirst ranks are the ability; Forever talent readings
---------------------------------------------------------------------------
scenarios.sim_model_generated_ranks = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    for _, e in ipairs(Sim.ClientData().spells.WARRIOR.bloodthirst) do
        check(e.cost > 0 and e.cd > 0, "Era Bloodthirst rank " .. e.id .. ": a cost and a cooldown (no helper spells)")
    end
    local bt = Sim.ReadSpells("WARRIOR", 48).bloodthirst
    check(bt and bt.cost > 0, "level 48: a real rank " .. tostring(bt and bt.id))
    ns = boot(16001)
    Sim = ns.Sim
    local c = Sim.ClientData()
    -- Neither is in Forever's live trait trees: no Forever character has them.
    check(c.talents.PRIEST.forceOfWill.gone and Sim.TalentValue("PRIEST", "forceOfWill", c.talents.PRIEST.forceOfWill, 5) == 0,
        "Forever Force of Will: not in the live tree")
    check(c.talents.WARLOCK.impImmolate.gone and Sim.TalentValue("WARLOCK", "impImmolate", c.talents.WARLOCK.impImmolate, 5) == 0,
        "Forever Improved Immolate: not in the live tree")
    -- Forever values per rank are the trait curve: Lethality 10 / 20 (the spell holds Era's rank-1 6).
    check(Sim.TalentValue("ROGUE", "lethality", c.talents.ROGUE.lethality, 2) == 20, "Forever Lethality 2/2: 20 %")
end

---------------------------------------------------------------------------
-- LOW (tests): the caster builder hands out its own talent table
---------------------------------------------------------------------------
scenarios.sim_model_test_talents_isolated = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local a = T.simSetups.caster(Sim, "MAGE", "frost")
    a.talents.iceShards = 0
    local b = T.simSetups.caster(Sim, "MAGE", "frost")
    check(b.talents.iceShards == 5, "a second frost mage keeps Ice Shards 5/5")
end

---------------------------------------------------------------------------
-- LOW (physical 10): Slice and Dice does not take every finisher
---------------------------------------------------------------------------
scenarios.sim_model_rogue_snd = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    -- Every Slice and Dice after the opener is a 5-point one (before: recast at 2 points
    -- whenever it fell off, ahead of every finisher: daggers 33 Eviscerates to 686).
    local record, early = Sim.Record, 0
    Sim.Record = function(f, key, ...)
        if key == "sliceAndDice" then
            if f.sndSeen and f.cp < 5 then early = early + 1 end
            f.sndSeen = true
        end
        return record(f, key, ...)
    end
    local counts = {}
    for _, w in ipairs({ "dagger", "sword" }) do
        local s = T.simSetups.rogue(Sim, w == "dagger" and "assassination" or "combat", w)
        local model = s.model
        local start = model.Start
        model.Start = function(f) f.sndSeen = nil return start(f) end
        local res = Sim.Execute(s, { fights = 60, minFights = 60, seed = 4, variant = "snd_evisc" })
        model.Start = start
        counts[w] = { res.outcomes.sliceAndDice.n, res.outcomes.eviscerate and res.outcomes.eviscerate.n or 0 }
    end
    Sim.Record = record
    check(early == 0, "no Slice and Dice below 5 combo points after the opener (" .. early .. ")")
    -- Before (audit, 150 fights): swords 577 Eviscerates to 1227 Slice and Dice.
    check(counts.sword[2] > counts.sword[1] * 0.75, string.format("swords: %d Eviscerates vs %d Slice and Dice", counts.sword[2], counts.sword[1]))
    check(counts.dagger[2] > 33, string.format("daggers: %d Eviscerates (33 before)", counts.dagger[2]))
end

---------------------------------------------------------------------------
-- LOW (physical 16): a stand-in ranged crit / skill is labelled
---------------------------------------------------------------------------
scenarios.sim_model_hunter_sources = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.units.player.level = 60
    MOCK.class = "HUNTER"
    MOCK.items[19350] = { classID = 2, subclassID = 2, equipLoc = "INVTYPE_RANGED", stats = { ITEM_MOD_AGILITY_SHORT = 10 } }
    MOCK.equipped[18] = MOCK.ItemLink(19350, "Big Bow")
    UnitRangedDamage = function() return 2.6, 280, 380, 0, 0, 1 end
    UnitRangedAttackPower = function() return 1000, 0, 0 end
    GetRangedCritChance = function() return 12 end
    UnitRangedAttack = function() return 300, 0 end
    local s = Sim.CurrentSetup()
    check(s and s.sources.rcrit == "game" and s.sources.rangedSkill == "game", "read: game")
    GetRangedCritChance, UnitRangedAttack = function() return nil end, nil
    s = Sim.CurrentSetup()
    check(s and s.stats.rcrit == s.stats.crit and s.sources.rcrit == "melee crit" and s.sources.rangedSkill == "level",
        "unreadable: melee crit and level x 5, labelled")
end

-- A cost the client gives only as a share of base mana (Forever's Arcane Shot: 11 %): with no cost
-- from the game it is costPct x base mana at your level, labelled derived, never free.
scenarios.sim_model_percent_cost = function()
    -- Secrets on from the boot: the addon's own secret test (Compat.lua) is the mock's.
    local ns = boot(16001, { secrets = true })
    local Sim = ns.Sim
    GetSpellPowerCost = nil
    if C_Spell then C_Spell.GetSpellPowerCost = nil end
    -- Your own base mana from the game: a Forever level-17 priest, 844 mana, 53 Intellect (read in game,
    -- client 1.60.1.70938: the game's Arcane Shot cost 36 = 11 % of 329); another class or level: the table.
    UnitClass = function() return "Priest", "PRIEST" end
    UnitLevel = function() return 17 end
    UnitPowerMax = function() return 844 end
    UnitStat = function(_, i) if i == 4 then return 53, 53, 0, 0 end return 20, 20, 0, 0 end
    local worn = {}
    GetInventoryItemLink = function(unit, slot) return unit == "player" and worn[slot] or nil end
    -- Forever has only C_Item.GetItemStats (no global GetItemStats): the read must use it.
    local itemStats = {}
    GetItemStats = nil
    C_Item = C_Item or {}
    C_Item.GetItemStats = function(link) return itemStats[link] end
    local bm, from = Sim.BaseMana("PRIEST", 17)
    check(bm == 329 and from == "game", "priest 17 base mana from the game: 329 (got " .. tostring(bm) .. " " .. tostring(from) .. ")")
    -- Gear that adds maximum mana is taken off: 944 mana with a "+100 mana" item is still 329.
    UnitPowerMax = function() return 944 end
    worn[5] = "item:1234:0:0:0"
    itemStats[worn[5]] = { ITEM_MOD_MANA_SHORT = 100 }
    bm, from = Sim.BaseMana("PRIEST", 17)
    check(bm == 329 and from == "game", "a +100 mana item is no base mana (got " .. tostring(bm) .. ")")
    -- ... and a "+N mana" enchant (SimData manaEnchants).
    local enchId, enchMana
    for id, v in pairs(Sim.ClientData().manaEnchants or {}) do if not enchId or id < enchId then enchId, enchMana = id, v end end
    check(enchId and enchMana > 0, "the client's +mana enchants are listed")
    UnitPowerMax = function() return 944 + enchMana end
    worn[5] = "item:1234:" .. enchId .. ":0:0"
    itemStats[worn[5]] = { ITEM_MOD_MANA_SHORT = 100 }
    bm = Sim.BaseMana("PRIEST", 17)
    check(bm == 329, "a +mana enchant is no base mana (got " .. tostring(bm) .. ")")
    -- A worn enchant the client's table does not list: unknown, so the table (labelled), never a guessed 0.
    worn[5] = "item:1234:999999:0:0"
    itemStats[worn[5]] = { ITEM_MOD_MANA_SHORT = 100 }
    bm, from = Sim.BaseMana("PRIEST", 17)
    check(bm == 389 and from == "table", "an unknown enchant: the table (got " .. tostring(bm) .. " " .. tostring(from) .. ")")
    -- A hidden mana stat: unknown, the table.
    worn[5] = "item:1234:0:0:0"
    itemStats[worn[5]] = { ITEM_MOD_MANA_SHORT = MOCK.Secret(100) }
    bm, from = Sim.BaseMana("PRIEST", 17)
    check(bm == 389 and from == "table", "a hidden mana stat: the table (got " .. tostring(bm) .. " " .. tostring(from) .. ")")
    -- The real client's secret is the number itself: 50 mana on an item, 844 + 50 maximum mana. Read
    -- as a number it would give 329 from the game; hidden, it is unknown: the table.
    UnitPowerMax = function() return 844 + 50 end
    itemStats[worn[5]] = { ITEM_MOD_MANA_SHORT = 50 }
    MOCK.SecretNumbers[50] = true
    bm, from = Sim.BaseMana("PRIEST", 17)
    MOCK.SecretNumbers[50] = nil
    check(bm == 389 and from == "table", "a hidden number as the mana stat: the table (got " .. tostring(bm) .. " " .. tostring(from) .. ")")
    -- The control: the same 50, not hidden, is read: 329 from the game.
    bm, from = Sim.BaseMana("PRIEST", 17)
    check(bm == 329 and from == "game", "the same 50 not hidden: 329 from the game (got " .. tostring(bm) .. " " .. tostring(from) .. ")")
    -- An equipped item that cannot be read: not from the game, the table (labelled).
    itemStats[worn[5]] = nil
    bm, from = Sim.BaseMana("PRIEST", 17)
    check(bm == 389 and from == "table", "unreadable gear: the table (got " .. tostring(bm) .. " " .. tostring(from) .. ")")
    worn[5] = nil
    bm, from = Sim.BaseMana("PRIEST", 18)
    check(bm == 399 and from == "table", "another level: the table (" .. tostring(bm) .. ")")
    -- The table's ends: level 1, and above 60 the level-60 value, never 0; a class without mana: none.
    check(Sim.BaseMana("PRIEST", 1) == 110 and Sim.BaseMana("PRIEST", 70) == Sim.BaseMana("PRIEST", 60)
        and (Sim.BaseMana("PRIEST", 61) or 0) > 0 and Sim.BaseMana("PRIEST", 0) == 110, "base mana at the table's ends")
    check(Sim.BaseMana("WARRIOR", 60) == nil, "a warrior has no base mana")
    UnitPowerMax = nil
    local a34, a60 = Sim.ReadSpells("HUNTER", 34).arcaneShot, Sim.ReadSpells("HUNTER", 60).arcaneShot
    check(a34 and a34.cost == 100 and not a34.costGame and a34.costFrom == "table",
        "Arcane Shot at 34: 11 % of 910 base mana = 100, from the table (got " .. tostring(a34 and a34.cost) .. " " .. tostring(a34 and a34.costFrom) .. ")")
    check(a60 and a60.cost == 189, "Arcane Shot at 60: 11 % of 1720 = 189 (got " .. tostring(a60 and a60.cost) .. ")")
    for _, e in ipairs(Sim.ClientData().spells.HUNTER.arcaneShot) do
        check(e.costPct == 11, "Arcane Shot rank " .. e.id .. ": 11 % of base mana")
    end
    -- The table's use is recorded on the setup (setup.derived) for the gain code.
    local s = { class = "HUNTER", spells = Sim.ReadSpells("HUNTER", 60) }
    Sim.RecordDerived(s)
    check(s.derived and s.derived[1] == "baseMana:table", "a cost from the table: setup.derived says so")
    -- Every percent-cost spell of every class resolves to a cost above 0, at levels 1, 60 and 70.
    for _, lvl in ipairs({ 1, 60, 70 }) do
        for class in pairs(Sim.ClientData().spells) do
            for key, e in pairs(Sim.ReadSpells(class, lvl)) do
                if (e.costPct or 0) > 0 and (e.power or 0) == 0 then
                    check(e.cost > 0, class .. " " .. key .. " at " .. lvl .. ": a percent cost is never free")
                end
            end
        end
    end
end

