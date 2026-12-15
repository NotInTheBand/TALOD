-- The Loot page's sign-off fixture: one level 38 warrior, what he wears, his
-- wishlist, three kills of Herod, and a finished simulator run with mixed
-- gains (up, down, about the same, a later level, not usable, estimates
-- from the weights). Used by the layout traces (scenarios_loot_ui.lua,
-- opts.gains) and written out as a SavedVariables-shaped file plus a world
-- description for an emulated client (scenarios_loot_fixture.lua).
-- Item stat amounts come from the page's own item table (LootData), so the
-- figures stay those of the real items; icons are the client's file ids.
local F = {}

F.PLAYER = {
    name = "Emutester", realm = "Emulated Realm", guid = "Player-1-0A000001",
    class = "WARRIOR", race = "Human", sex = 2, level = 38, faction = "Alliance",
    -- What the character sheet shows with the gear below on (unbuffed).
    stats = { str = 152, agi = 78, sta = 138, int = 27, spi = 46 }, armor = 1826,
    -- The character sheet's melee figures with the Korg Bat (61-92, 3.1):
    -- attack power 2 x Str + 3 x level - 20, damage = weapon + AP / 14 x speed.
    attackPower = 398, attackSpeed = 3.1, damage = { 149, 180 }, crit = 8.9, dodge = 6.4, parry = 5,
}

-- Equipped slot -> item (all from the page's item table).
F.EQUIPPED = {
    [1] = 6686,    -- Tusken Helm: Raging Berserker's Helm is the upgrade
    [2] = 7731,    -- Ghostshard Talisman (a Graveyard drop: "the same")
    [3] = 14767,   -- Enduring Pauldrons: Herod's Shoulder is a small step up
    [5] = 4074,    -- Mail Combat Armor
    [6] = 10329,   -- Scarlet Belt (also a Cathedral drop: "the same")
    [7] = 9396,    -- Legguards of the Vault: Scarlet Leggings at level 38
    [8] = 10332,   -- Scarlet Boots
    [9] = 6413,    -- Chief Brigadier Bracers
    [10] = 9445,   -- Grubbis Paws
    [11] = 7686,   -- Ironspine's Eye
    [12] = 2262,   -- Mark of Kern
    [15] = 4726,   -- Chief Brigadier Cloak
    [16] = 1679,   -- Korg Bat (two-hand): Ravager up, Illusionary Rod down
}

-- Proficiencies of a level 38 warrior: cloth, leather, mail, shields and every weapon but wands;
-- plate only from level 40 (so plate drops read "not for you" for now).
F.KNOWN_SPELLS = { 9078, 9077, 8737, 9116, 196, 197, 198, 199, 200, 201, 202, 227, 264, 266, 1180, 2567, 5011, 15590 }

F.WISHES = { 7719, 10330, 7717, 7726 }

-- Seen kills: three loot windows of Herod, each with his helm.
F.KILLS = { { boss = 3975, instance = 1893, item = 7719, name = "Raging Berserker's Helm", times = 3 } }

-- The places the sign-off screens show; every drop of these gets stats.
F.INSTANCES = { 1891, 1892, 1893, 1894, 70, 129 }

-- A finished run for what he wears (traces only: the emulated client runs
-- the simulator itself). pct per item and slot; items left out are
-- estimated from the weights.
F.GAINS = {
    { item = 7719, slot = 1, pct = 4.2, err = 0.3 },      -- up
    { item = 10330, slot = 7, pct = 6.1, err = 0.4 },     -- up, needs level 38
    { item = 7718, slot = 3, pct = 0.6, err = 0.3 },      -- a small step
    { item = 7717, slot = 16, pct = 3.4, err = 0.5 },     -- up
    { item = 7713, slot = 16, pct = -3.4, err = 0.4 },    -- down
    { item = 10329, slot = 6, pct = 0, err = 0.2 },       -- the one he wears: the same
    { item = 7731, slot = 2, pct = 0, err = 0.2 },        -- the same
    { item = 7726, slot = 17, pct = 2.8, err = 0.6 },     -- a later level (39)
    { item = 7723, slot = 16, pct = -1.2, err = 0.5 },    -- later level and down
    { item = 10758, slot = 16, pct = 5.5, err = 0.5 },    -- Razorfen Downs, up
}
F.WEIGHTS = { str = { w = 1.0, err = 0.02 }, agi = { w = 0.55, err = 0.02 }, sta = { w = 0.05, err = 0.01 },
    ap = { w = 0.5, err = 0.01 }, crit = { w = 9.0, err = 0.2 }, armor = { w = 0.002, err = 0.001 } }
-- Not usable: the Necrotic Wand (no wands for a warrior) and every plate piece until level 40.

-- The client's icon file ids (Item.db2 IconFileDataID, Forever) for the items the screens show.
F.ICONS = {
    [1679] = 133476, [2262] = 133357, [4074] = 132635, [4614] = 133294, [4643] = 133754, [4726] = 133754,
    [6413] = 132617, [6686] = 133077, [6802] = 135317, [6803] = 135138, [6829] = 135328, [6830] = 132395,
    [6831] = 135311, [7682] = 135124, [7684] = 135036, [7685] = 134334, [7686] = 133346, [7687] = 133056,
    [7688] = 132750, [7689] = 135302, [7690] = 132966, [7691] = 133130, [7708] = 135466, [7709] = 134587,
    [7710] = 135155, [7711] = 132666, [7712] = 135036, [7713] = 135466, [7714] = 135643, [7717] = 135575,
    [7718] = 135032, [7719] = 133127, [7720] = 133101, [7721] = 133039, [7722] = 133276, [7723] = 133488,
    [7724] = 132953, [7726] = 134951, [7731] = 133293, [7746] = 133434, [7747] = 134948, [7749] = 134335,
    [7750] = 135054, [7751] = 132537, [7756] = 132941, [9387] = 132587, [9388] = 132615, [9389] = 135056,
    [9390] = 132951, [9394] = 133127, [9396] = 134590, [9398] = 132536, [9401] = 135325, [9404] = 134948,
    [9407] = 134581, [9408] = 135165, [9409] = 132618, [9410] = 132946, [9411] = 135033, [9412] = 135616,
    [9413] = 133049, [9414] = 134586, [9415] = 135009, [9416] = 135131, [9418] = 135357, [9419] = 133054,
    [9445] = 132951, [9522] = 134956, [9626] = 132400, [9627] = 134249, [10328] = 132629, [10329] = 132495,
    [10330] = 134583, [10331] = 132953, [10332] = 132536, [10333] = 132602, [10358] = 132603, [10359] = 132541,
    [10710] = 133346, [10711] = 133289, [10758] = 135355, [10761] = 135344, [10762] = 132658, [10763] = 133111,
    [10764] = 132747, [10765] = 132943, [10767] = 134963, [10768] = 132500, [10769] = 134335, [10770] = 133729,
    [10771] = 132513, [10772] = 132417, [10774] = 135059, [10775] = 132743, [10776] = 133769, [10777] = 132966,
    [10823] = 135345, [10824] = 133294, [11118] = 135241, [11262] = 134333, [11310] = 135036, [11311] = 133760,
    [14767] = 135052, [17039] = 133728, [17042] = 135610, [17043] = 132647, [17508] = 134948, [19507] = 135058,
    [19508] = 132610, [19509] = 132545,
}

-- The game's GetItemStats keys from the page's stat codes.
local MOD = { str = "ITEM_MOD_STRENGTH_SHORT", agi = "ITEM_MOD_AGILITY_SHORT", sta = "ITEM_MOD_STAMINA_SHORT",
    int = "ITEM_MOD_INTELLECT_SHORT", spi = "ITEM_MOD_SPIRIT_SHORT", hp = "ITEM_MOD_HEALTH_SHORT", mana = "ITEM_MOD_MANA_SHORT",
    arm = "RESISTANCE0_NAME", resholy = "RESISTANCE1_NAME", resfire = "RESISTANCE2_NAME", resnature = "RESISTANCE3_NAME",
    resfrost = "RESISTANCE4_NAME", resshadow = "RESISTANCE5_NAME", resarcane = "RESISTANCE6_NAME" }
F.MOD = MOD

-- One item as the client would answer it: { stats = { ITEM_MOD_* = n }, damage, speed, icon, ... }.
function F.ItemData(ns, id)
    local it = ns.Loot.Item(id)
    if type(it) ~= "table" then return nil end
    local stats = {}
    for code, v in pairs(it.stats or {}) do if MOD[code] then stats[MOD[code]] = v end end
    if it.armor and not stats.RESISTANCE0_NAME then stats.RESISTANCE0_NAME = it.armor end
    local out = { stats = stats, icon = F.ICONS[id], name = it.name, quality = it.quality, reqLevel = it.reqLevel,
        equipLoc = it.slot, classID = it.class, subclassID = it.subclass }
    if type(it.damage) == "table" and it.damage.min and it.speed then
        out.damage, out.speed = { it.damage.min, it.damage.max }, it.speed
    end
    return out
end

-- Every item the fixture needs: drops of the places, quest rewards there, wishes, worn.
function F.ItemIds(ns)
    local seen, out = {}, {}
    local function add(id) if id and not seen[id] then seen[id] = true out[#out + 1] = id end end
    for _, inst in ipairs(F.INSTANCES) do
        for _, r in ipairs(ns.Loot.Drops("instance", inst) or {}) do add(r.item) end
        for _, q in ipairs(ns.Loot.Quests(inst) or {}) do
            for _, id in ipairs(q.choice or {}) do add(id) end
            for _, id in ipairs(q.reward or {}) do add(id) end
        end
    end
    for _, id in ipairs(F.WISHES) do add(id) end
    for _, id in pairs(F.EQUIPPED) do add(id) end
    table.sort(out)
    return out
end

-- The mock client (tests/wowmock.lua): the warrior, his gear and the items' stats and icons.
function F.ApplyMock(ns)
    local P = F.PLAYER
    MOCK.class = P.class
    MOCK.units.player.level = P.level
    UnitDamage = function() return P.damage[1], P.damage[2], nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return P.attackSpeed end
    UnitAttackPower = function() return P.attackPower, 0, 0 end
    GetCritChance = function() return P.crit end
    local known = {}
    for _, sp in ipairs(F.KNOWN_SPELLS) do known[sp] = true end
    IsPlayerSpell = function(id) return known[id] == true end
    for _, id in ipairs(F.ItemIds(ns)) do
        local d = F.ItemData(ns, id)
        if d then
            MOCK.items[id] = { classID = d.classID, subclassID = d.subclassID, equipLoc = d.equipLoc, stats = d.stats,
                icon = d.icon }
        end
    end
    for slot, id in pairs(F.EQUIPPED) do
        local d = MOCK.items[id]
        MOCK.equipped[slot] = MOCK.ItemLink(id, (ns.Loot.Item(id) or {}).name or ("Item " .. id))
        MOCK.equippedIDs[slot] = id
    end
    if ns.Sim and ns.Sim.Invalidate then ns.Sim.Invalidate() end
end

-- Wishes and kills through the page's own code (the saved data the game would write).
function F.Record(ns)
    local L = ns.Loot
    for _, id in ipairs(F.WISHES) do L.SetWish(id, true) end
    for _, k in ipairs(F.KILLS) do
        for i = 1, k.times do
            MOCK.loot = { { k.item, k.name, 1 } }
            GetLootSlotInfo = function(slot) if slot == 1 then return F.ICONS[k.item] or 134000, k.name, 1, nil, 3, false end end
            GetLootSourceInfo = function(slot) if slot == 1 then return "Creature-0-4372-0-1-" .. k.boss .. "-00000" .. i, 1 end end
            MOCK.FireEvent("LOOT_READY", false)
            MOCK.FireEvent("LOOT_OPENED", false)
            MOCK.loot = nil
            MOCK.FireEvent("LOOT_CLOSED")
        end
    end
end

-- A finished run for what he wears now (mock traces): F.GAINS and F.WEIGHTS.
function F.SaveRun(ns)
    local Sim = ns.Sim
    if not (Sim and Sim.Fingerprint and Sim.Save) then return false end
    local fp, mv = Sim.Fingerprint()
    if not fp then return false end
    local gains = {}
    for _, g in ipairs(F.GAINS) do gains[#gains + 1] = { item = g.item, slot = g.slot, pct = g.pct, err = g.err, dps = g.pct * 5 } end
    Sim.Save({ fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 }, outcomes = {},
        gains = gains, weights = F.WEIGHTS })
    ns.Data.Changed("lootSim")
    return true
end

return F
