-- Best in Slot search (LootBis.lua), 0.35.0: the three sets a greedy pick
-- per slot gets wrong. Hit past the cap over four slots (one hit item and
-- three attack power items beat any other mix), a two-piece ring set whose
-- bonus only pays with both rings in, and Hand of Justice, whose proc the
-- stat weights cannot see (the weights alone rank it sixth of six). Each
-- search must land on the better set; the frame budget holds while it runs.
-- Also: the BiS marks (an item one level above you, one whose usability is
-- unknown).
local scenarios, T = ...
local check, boot = T.check, T.boot

local function ticksUntil(cond, n, dt)
    for _ = 1, n or 6000 do
        if cond() then return true end
        MOCK.Tick(dt or 0.02)
    end
    return cond()
end

local function has(list, x) for _, v in ipairs(list or {}) do if v == x then return true end end return false end

-- A bare model: white swings; weights on attack power and hit.
local function bisModel(Sim)
    if Sim.ModelFor("BISTEST") then return Sim.ModelFor("BISTEST") end
    return Sim.RegisterModel({
        class = "BISTEST", version = 1, specs = { w = "White" },
        Spec = function() return "w" end,
        Variants = function() return { { "w", "white only" } } end,
        Start = function(f)
            local function Swing(ff, tm)
                Sim.WhiteSwing(ff, "mh")
                Sim.At(tm, ff.t + ff.setup.mh.speed / ff.hasteMul)
            end
            Sim.At(Sim.Timer(f, Swing), 0.0001)
        end,
        Act = function() end,
        weightStats = { "ap", "hit" },
    })
end

local WEAPONS = {}
local function weaponTooltips()
    C_TooltipInfo = { GetItemByID = function(id)
        local w = WEAPONS[id]
        if not w then return { lines = {} } end
        return { lines = { { leftText = w[1] .. " - " .. w[2] .. " Damage", rightText = string.format("Speed %.2f", w[3]) } } }
    end }
end

local function item(id, equipLoc, stats, weapon)
    local it = { equipLoc = equipLoc, stats = stats or {} }
    if weapon then
        it.classID, it.subclassID = 2, weapon.sub or (equipLoc == "INVTYPE_2HWEAPON" and 8 or 7)
        WEAPONS[id] = { weapon[1], weapon[2], weapon[3] }
    end
    MOCK.items[id] = it
    return id
end
local function ap(n) return { ITEM_MOD_ATTACK_POWER_SHORT = n } end
local function hit(n) return { ITEM_MOD_HIT_RATING_SHORT = n } end

-- A level 60 character with a two-hand sword, against a level 60 target (5 % to the hit cap).
local function baseSetup(Sim, worn)
    weaponTooltips()
    item(991600, "INVTYPE_2HWEAPON", {}, { 100, 150, 3.0 })
    local items = { [16] = 991600 }
    for slot, id in pairs(worn or {}) do items[slot] = id end
    return Sim.BuildSetup({
        class = "BISTEST", level = 60, spec = "w", model = bisModel(Sim), canDW = false,
        classStats = { apPerStr = 2, apPerAgi = 0 }, stats = { ap = 1000, crit = 5, hit = 0, str = 100, agi = 0 },
        mh = { min = 100, max = 150, speed = 3.0, kind = "2h", type = "sword" },
        target = { level = 60, armor = 0 }, length = 60, items = items,
    })
end

local function search(ns, opts)
    local B = ns.LootBis
    local landed, why
    opts.onDone = function(res, w) landed, why = res, w or "done" end
    opts.save = false
    local ok, err = B.Search(opts)
    check(ok, "search started: " .. tostring(err))
    check(ticksUntil(function() return why ~= nil end, 60000), "search ended")
    check(why == "done", "finished: " .. tostring(why))
    return landed
end

local TUNE = { short = 40, full = 300, error = 0.05 }

-- The DPS of a set (the same engine, many fights), to state the gap in the notes.
local function setDps(ns, base, items)
    local s = ns.LootBis.Assemble(base, items)
    local res = ns.Sim.Execute(s, { fights = 400, minFights = 400, seed = 11 })
    return res.dps
end
local function report(name, d)
    io.stderr:write(string.format("BIS35 %s: search %.3f, greedy set %.3f, better set %.3f (%+.2f%%)" .. string.char(10), name, d.found or 0,
        d.greedy or 0, d.best or 0, d.greedy and d.greedy > 0 and (d.best - d.greedy) / d.greedy * 100 or 0))
end
BIS35_DPS = BIS35_DPS or {}

---------------------------------------------------------------------------
-- 1. Hit past the cap over four slots: one hit item, three attack power
---------------------------------------------------------------------------
scenarios.loot_bis35_hit_overflow = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local base = baseSetup(Sim)
    local cands, hits, aps = {}, {}, {}
    for i, slot in ipairs({ 1, 10, 7, 8 }) do
        local tok = ({ "INVTYPE_HEAD", "INVTYPE_HAND", "INVTYPE_LEGS", "INVTYPE_FEET" })[i]
        hits[slot] = item(992000 + slot, tok, hit(5))
        aps[slot] = item(992100 + slot, tok, ap(60))
        cands[slot] = { hits[slot], aps[slot] }
    end
    local res = search(ns, { setup = base, cands = cands, tune = TUNE })
    BIS35_DPS.hit = { found = res.dps, greedy = setDps(ns, base, { [16] = 991600, [1] = hits[1], [10] = hits[10], [7] = aps[7], [8] = aps[8] }),
        best = setDps(ns, base, { [16] = 991600, [1] = hits[1], [10] = aps[10], [7] = aps[7], [8] = aps[8] }) }
    report("hit overflow", BIS35_DPS.hit)
    local nHit, nAp, picked = 0, 0, {}
    for _, slot in ipairs({ 1, 10, 7, 8 }) do
        local id = res.slots[slot] and res.slots[slot].item
        if id == hits[slot] then nHit = nHit + 1 elseif id == aps[slot] then nAp = nAp + 1 end
        picked[slot] = id
    end
    check(nHit == 1 and nAp == 3, string.format("one hit item, three attack power items (got %d hit, %d AP)", nHit, nAp))
end

---------------------------------------------------------------------------
-- 2. A two-piece ring set: +20 AP each and +30 AP for both, against +30 / +29 rings
---------------------------------------------------------------------------
scenarios.loot_bis35_ring_set = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    c.sets[990031] = { n = "Twin Rings", b = "2:990032:stat:ap=30" }
    c.setItems = c.setItems .. "992201:990031,992202:990031,"
    ns.SimSets.ResetCache()
    local setA, setB = item(992201, "INVTYPE_FINGER", ap(20)), item(992202, "INVTYPE_FINGER", ap(20))
    local r30, r29 = item(992203, "INVTYPE_FINGER", ap(30)), item(992204, "INVTYPE_FINGER", ap(29))
    local base = baseSetup(Sim)
    local rings = { setA, setB, r30, r29 }
    local res = search(ns, { setup = base, cands = { [11] = rings, [12] = rings }, tune = TUNE })
    BIS35_DPS.rings = { found = res.dps, greedy = setDps(ns, base, { [16] = 991600, [11] = r30, [12] = r29 }),
        best = setDps(ns, base, { [16] = 991600, [11] = setA, [12] = setB }) }
    report("ring set", BIS35_DPS.rings)
    local got = { res.slots[11] and res.slots[11].item, res.slots[12] and res.slots[12].item }
    check(has(got, setA) and has(got, setB), "both set rings: " .. tostring(got[1]) .. " / " .. tostring(got[2]))
end

---------------------------------------------------------------------------
-- 3. Hand of Justice (+20 AP, 2 % extra attack) against five +22..+26 AP trinkets
---------------------------------------------------------------------------
scenarios.loot_bis35_proc_trinket = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    check(Sim.ClientData().procs.i11815, "Hand of Justice in the proc table")
    local hoj = item(11815, "INVTYPE_TRINKET", ap(20))
    local list = { hoj }
    for i = 22, 26 do list[#list + 1] = item(992300 + i, "INVTYPE_TRINKET", ap(i)) end
    local base = baseSetup(Sim)
    local res = search(ns, { setup = base, cands = { [13] = list, [14] = list }, tune = TUNE })
    BIS35_DPS.hoj = { found = res.dps, greedy = setDps(ns, base, { [16] = 991600, [13] = 992325, [14] = 992326 }),
        best = setDps(ns, base, { [16] = 991600, [13] = hoj, [14] = 992326 }) }
    report("Hand of Justice", BIS35_DPS.hoj)
    local got = { res.slots[13] and res.slots[13].item, res.slots[14] and res.slots[14].item }
    check(has(got, hoj) and has(got, 992326), "Hand of Justice and the +26 trinket: " .. tostring(got[1]) .. " / " .. tostring(got[2]))
    local fast = 0
    for _, e in ipairs(ns.LootBis.State().log) do if e.phase == "fast" then fast = e.kept or 0 end end
    check(fast >= 1, "the fast pass kept the proc item past the weights' cut")
end

---------------------------------------------------------------------------
-- Marks: an item one level above you, an item the game cannot say you can use
---------------------------------------------------------------------------
scenarios.loot_bis35_marks = function()
    local ns = boot(11509)
    local B, L = ns.LootBis, ns.Loot
    local item, usable = L.Item, L.Usable
    L.Item = function(id)
        if id == 992401 then return { id = id, reqLevel = 61, quality = 3 } end
        if id == 992402 then return { id = id, reqLevel = 58, quality = 3 } end
        return item(id)
    end
    L.Usable = function(id)
        if id == 992402 then return nil end
        if id == 992401 then return true end
        return usable(id)
    end
    local above, unknown = B.Marks(992401, 60)
    check(above == 61 and not unknown, "one level above: marked with its level")
    above, unknown = B.Marks(992402, 60)
    check(above == nil and unknown == true, "usability unknown: marked")
    -- Saved with the result and read back; an older reader sees only "worn" (the 5th field).
    B.SaveResult({ band = B.Band(60), at = time(), model = 1, preset = "none", dps = 100, total = 1, err = 0.1, filter = "",
        slots = { [1] = { item = 992401, pct = 1, err = 0.1, above = 61 }, [5] = { item = 992402, pct = 2, err = 0.1, useUnknown = true },
            [16] = { item = 991600, pct = 0, err = 0, worn = true } }, estimate = true })
    local res = B.Result(B.Band(60))
    check(res.slots[1].above == 61 and not res.slots[1].useUnknown and not res.slots[1].worn, "level mark read back")
    check(res.slots[5].useUnknown and not res.slots[5].above, "usable? mark read back")
    check(res.slots[16].worn and not res.slots[16].above, "worn read back")
    check(res.estimate == true, "an estimate read back")
    L.Item, L.Usable = item, usable
end
