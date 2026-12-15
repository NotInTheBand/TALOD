-- Release B, last pieces: the simulator refuses a model that swings a
-- main-hand weapon when none can be read (a fishing pole, unarmed) with "?"
-- and the reason, everywhere (gains, the automatic re-run, Best in Slot).
local scenarios, T = ...
local check, boot = T.check, T.boot

local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function printed(word)
    for _, line in ipairs(MOCK.prints or {}) do if plain(line):find(word, 1, true) then return true end end
    return false
end

local POLE, SWORD, RING = 990811, 990812, 990813

-- A level 60 character of `class` the mock game answers for, holding `mh` (an item id or nil).
local function gameChar(iface, class, mh)
    local ns = boot(iface, { playerLevel = 60 })
    MOCK.class = class
    MOCK.units.player.level = 60
    UnitDamage = function() return 40, 60, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.0 end
    UnitAttackPower = function() return 900, 0, 0 end
    GetSpellBonusDamage = function() return 100 end
    GetSpellCritChance = function() return 5 end
    GetManaRegen = function() return 20, 5 end
    UnitPowerType = function() return class == "WARRIOR" and 1 or (class == "ROGUE" and 3 or 0) end
    UnitPowerMax = function() return 5000 end
    MOCK.items[POLE] = { classID = 2, subclassID = 20, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STAMINA_SHORT = 3 } }
    MOCK.items[SWORD] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.items[RING] = { classID = 4, subclassID = 0, equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = 10 } }
    MOCK.equipped[16] = mh and MOCK.ItemLink(mh, mh == POLE and "Fishing Pole" or "Big Sword") or nil
    ns.Sim.Invalidate()
    return ns
end

local function poleRefused(iface)
    return function()
        local ns = gameChar(iface, "WARRIOR", POLE)
        local Sim, L, B = ns.Sim, ns.Loot, ns.LootBis
        -- The engine: no main-hand weapon, refused with the reason.
        local setup, why = Sim.CurrentSetup()
        check(setup == nil and why == "nomh", "fishing pole: refused (" .. tostring(why) .. ")")
        check(Sim.WHY.nomh == "no main-hand weapon", "the reason's text")
        -- The automatic re-run after the gear change: nothing runs, no error, "?" with the reason.
        local runs, run = 0, Sim.Run
        Sim.Run = function(...) runs = runs + 1 return run(...) end
        for _ = 1, 34 do MOCK.Tick(0.5) end
        MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 16)
        for _ = 1, 10 do MOCK.Tick(0.5) end
        check(runs == 0, "the automatic re-run starts no fight")
        local st = L.SimStatus()
        check(st.kind == "refused" and plain(st.text):find("no main-hand weapon", 1, true), "status: " .. tostring(st.text))
        local g, gwhy = L.Gain(RING)
        check(g == ns.UNKNOWN and gwhy == "nomh", "a ring's gain: ? (" .. tostring(gwhy) .. ")")
        check(plain(L.GainLong(g, gwhy)):find("? ", 1, true) == 1 and plain(L.GainLong(g, gwhy)):find("no main-hand weapon", 1, true),
            "the long line: ? and the reason")
        -- Run my gains by hand: refused the same way, never a fight.
        L.RunGains("mine")
        for _ = 1, 10 do MOCK.Tick(0.5) end
        check(runs == 0 and L.SimStatus().kind == "refused", "Run my gains: refused")
        -- Best in Slot: the search does not start, says why; the views draw.
        local ok, bwhy = B.Search()
        check(ok == false and bwhy == "nomh" and B.Why(bwhy):find("no main-hand weapon", 1, true), "BiS search refused (" .. tostring(bwhy) .. ")")
        T.resetOutput()
        B.StartSearch()
        check(printed("no main-hand weapon"), "the search button says why")
        check(not B.Running() and runs == 0, "no search, no fight")
        for _, v in ipairs({ "Sheet", "Your gear", "Planner" }) do ns.LootUI.ShowPage("bis", v) end
        local okSet, swhy = B.SimulateGear()
        check(not okSet and swhy == "nomh", "Your gear's Simulate: refused (" .. tostring(swhy) .. ")")
        -- A hand-built setup without a main hand (the planner, BiS sets): Sim.Run refuses.
        local hand = T.simSetups.warrior(Sim, "arms", "2h")
        hand.mh = nil
        local rok, rwhy = Sim.Run(hand, {})
        check(rok == false and rwhy == "nomh", "Sim.Run: refused (" .. tostring(rwhy) .. ")")
        -- Swapping a pole into a warrior's main hand: refused per item, the other items still run.
        local armed = T.simSetups.warrior(Sim, "arms", "2h")
        armed.items[16] = nil   -- the hand-built sword has no item data to take off
        local s, wwhy = Sim.WithItem(armed, POLE, 16)
        check(s == nil and wwhy == "nomh", "WithItem pole: refused (" .. tostring(wwhy) .. ")")
        Sim.Run = run
        -- A sword back in hand: simulated again.
        MOCK.equipped[16] = MOCK.ItemLink(SWORD, "Big Sword")
        Sim.Invalidate()
        setup, why = Sim.CurrentSetup()
        check(setup ~= nil and setup.mh ~= nil, "a sword: a setup (" .. tostring(why) .. ")")
    end
end
scenarios.loot_b2_fishing_pole_era = function() poleRefused(11509)() end
scenarios.loot_b2_fishing_pole_forever = function() poleRefused(16001)() end

-- Which models need a weapon: melee ones; casters (Elemental) do not.
scenarios.loot_b2_needs_weapon_by_model = function()
    local ns = gameChar(11509, "PALADIN", nil)
    local Sim = ns.Sim
    local _, why = Sim.CurrentSetup()
    check(why == "nomh", "an unarmed paladin: refused (" .. tostring(why) .. ")")
    MOCK.class = "ROGUE"
    Sim.Invalidate()
    _, why = Sim.CurrentSetup()
    check(why == "nomh", "an unarmed rogue: refused (" .. tostring(why) .. ")")
    MOCK.class = "SHAMAN"
    Sim.Invalidate()
    local s
    s, why = Sim.CurrentSetup({ spec = "ele" })
    check(s ~= nil, "an Elemental shaman needs no weapon (" .. tostring(why) .. ")")
    s, why = Sim.CurrentSetup({ spec = "enh" })
    check(s == nil and why == "nomh", "an Enhancement shaman does (" .. tostring(why) .. ")")
    MOCK.class = "MAGE"
    s, why = Sim.CurrentSetup()
    check(s ~= nil, "a mage holding a fishing pole or nothing: fine (" .. tostring(why) .. ")")
    for class, need in pairs({ WARRIOR = true, ROGUE = true, PALADIN = true, HUNTER = false, DRUID = false, MAGE = false }) do
        local m = Sim.ModelFor(class)
        check(m and ((m.needsWeapon == true) == need), class .. ": needsWeapon " .. tostring(m and m.needsWeapon))
    end
end
