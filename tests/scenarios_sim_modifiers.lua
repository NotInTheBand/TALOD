-- Set bonuses / racials (SimSets.lua) and buff switches (SimBuffs.lua) on one
-- setup: Kings, The Human Spirit, a set bonus's stats and an item swap must
-- each land exactly once, in closed form, under the presets None and Raid
-- ready; a gain saved with both its set flags and its preset reads back, and
-- records in the older shapes still read.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return math.abs(a - b) <= (tol or 1e-9) end

-- A melee test model (role "melee" for Raid ready): one weapon swinging.
local function modsModel(Sim)
    if Sim.ModelFor("TESTMODS") then return Sim.ModelFor("TESTMODS") end
    local function Swing(f, tm)
        Sim.WhiteSwing(f, "mh")
        Sim.At(tm, f.t + f.setup.mh.speed / f.hasteMul)
    end
    return Sim.RegisterModel({
        class = "TESTMODS", version = 1, specs = { w = "White" },
        Spec = function() return "w" end,
        Variants = function() return { { "w", "white only" } } end,
        Start = function(f) Sim.At(Sim.Timer(f, Swing), f.setup.mh.speed) end,
        Act = function() end,
        weightStats = { "ap" },
    })
end

-- A Human (Alliance: Kings in the raid set) with two pieces of a 3-piece set
-- worn and a plain chest in slot 5. The sheet is the game's: The Human Spirit
-- is already in its Spirit.
local function modsSetup(Sim)
    return Sim.BuildSetup({
        class = "TESTMODS", level = 60, spec = "w", model = Sim.ModelFor("TESTMODS"), race = "Human", faction = "Alliance",
        classStats = { apPerStr = 2, apPerAgi = 1, agiPerCrit60 = 20 },
        stats = { ap = 1000, crit = 10, hit = 0, str = 200, agi = 100, sta = 100, int = 50, spi = 105 },
        mh = { min = 100, max = 200, speed = 2.6, kind = "2h", type = "sword" },
        target = { level = 60 }, length = 180, items = { [1] = 9301, [3] = 9302, [5] = 9300 }, procs = {},
    })
end

-- The sheet's primary stats a preset's switches move, from the client's data:
-- flat points (each scaled by the racial as it lands) and the product of the
-- percent buffs (on the whole sheet).
local function expected(Sim, setup, stat, racial)
    local c, all = Sim.ClientData()
    local meta = {}
    for _, m in ipairs(all.switchList) do meta[m.key] = m end
    local flat, pct = 0, 1
    for _, key in ipairs(setup.mods and setup.mods.active or {}) do
        local m, d = meta[key], c.switches[key]
        if m.cat ~= "debuff" and not m.use and not m.hand then
            for k, v in pairs(d.m) do
                if k == stat or k == "all" then flat = flat + v end
                if k == "pct" or k == "pct_" .. stat then pct = pct * (1 + v / 100) end
            end
        end
    end
    return flat * racial, pct
end

local function combined(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        modsModel(Sim)
        local c = Sim.ClientData()
        c.sets[990101] = { n = "Combo Set", b = "3:990111:stat:str=20,spi=10" }
        c.setItems = c.setItems .. "9301:990101,9302:990101,9303:990101,"
        MOCK.items[9300] = { equipLoc = "INVTYPE_CHEST", stats = {} }
        MOCK.items[9301] = { equipLoc = "INVTYPE_HEAD", stats = {} }
        MOCK.items[9302] = { equipLoc = "INVTYPE_SHOULDER", stats = {} }
        MOCK.items[9303] = { equipLoc = "INVTYPE_CHEST", stats = { ITEM_MOD_SPIRIT_SHORT = 10 } }
        ns.SimSets.ResetCache()
        local hsPct = c.racials.humanSpirit.spi
        local hs = 1 + hsPct / 100
        local label = tostring(iface)
        for _, preset in ipairs({ "none", "raid" }) do
            local s = Sim.Buffs.Apply(modsSetup(Sim), preset)
            local tag = label .. " " .. preset
            check(s.statMul and approx(s.statMul.spi, hs), tag .. ": The Human Spirit is the racial multiplier")
            check(s.setCounts[990101] == 2, tag .. ": two pieces worn")
            local fSpi, pSpi = expected(Sim, s, "spi", hs)
            local fStr, pStr = expected(Sim, s, "str", 1)
            if preset == "raid" then
                local kings = false
                for _, k in ipairs(s.mods.active) do if k == "kings" then kings = true end end
                check(kings and pSpi >= 1.1 - 1e-9, tag .. ": Kings is on (Alliance)")
            else
                check(s.mods == nil and pSpi == 1 and fSpi == 0, tag .. ": no switches")
            end
            -- The sheet: (game Spirit + flat Spirit x racial) x percent buffs. The
            -- racial is in the game's Spirit already: Kings' share must not get it again.
            check(approx(s.stats.spi, (105 + fSpi) * pSpi),
                string.format("%s: Spirit %.4f = (105 + %.2f) x %.4f", tag, s.stats.spi, fSpi, pSpi))
            check(approx(s.stats.str, (200 + fStr) * pStr),
                string.format("%s: Strength %.4f = (200 + %.2f) x %.4f", tag, s.stats.str, fStr, pStr))
            -- The swap: the third piece (+10 Spirit itself) completes the bonus
            -- (+20 Strength, +10 Spirit). Each point gets racial and Kings once.
            local w = Sim.WithItem(s, 9303, 5)
            check(w and w.gainFlags == "c3", tag .. ": the swap completes the 3-piece bonus: " .. tostring(w and w.gainFlags))
            check(approx(w.stats.spi - s.stats.spi, (10 + 10) * hs * pSpi),
                string.format("%s: Spirit +%.4f = 20 x %.2f x %.4f", tag, w.stats.spi - s.stats.spi, hs, pSpi))
            check(approx(w.stats.str - s.stats.str, 20 * pStr),
                string.format("%s: Strength +%.4f = 20 x %.4f", tag, w.stats.str - s.stats.str, pStr))
            check(approx(w.stats.ap - s.stats.ap, 20 * pStr * 2 + (w.stats.agi - s.stats.agi)),
                tag .. ": attack power from the Strength, once")
            -- And back: the bonus leaves exactly.
            local back = Sim.WithItem(w, 9300, 5)
            check(approx(back.stats.spi, s.stats.spi) and approx(back.stats.str, s.stats.str) and back.gainFlags == "b3",
                tag .. ": taking it off restores the sheet and says it breaks the bonus")
            -- A gain with both its set flags and its preset round-trips through the store.
            s.fp = "modtest" .. preset
            local res = Sim.Execute(s, { fights = 12, minFights = 12, seed = 5, items = { { 9303, 5 } } })
            check(res.preset == preset and res.gains[1] and res.gains[1].flags == "c3", tag .. ": the result row")
            Sim.Save(res)
            local g = Sim.Gain(9303, 5, s.fp, res.model)
            check(g and g.flags == "c3" and g.preset == preset and not g.old,
                string.format("%s: saved gain flags %s, preset %s", tag, tostring(g and g.flags), tostring(g and g.preset)))
            check(Sim.LastRun(s.fp, res.model).preset == preset, tag .. ": the run names its preset")
        end
        -- Record shapes: the run has 10 fields (preset 10th; later fields: an estimate's mark, the
        -- unconfirmed rules, what a proc would see), the gain 7 (flags 7th; an 8th: its rule marks);
        -- the older shapes (9 / 6 fields) still read, as "none" and no flags.
        local store = ns.DB().lootSim[ns.Store.CharKey()]
        local run = store.runs.modtestraid
        local gain = store.gains.modtestraid
        check(select("#", strsplit("|", run)) >= 10 and select(10, strsplit("|", run)) == "raid", "run record: the preset 10th")
        check(select("#", strsplit(":", gain)) >= 7 and select(7, strsplit(":", gain)) == "c3", "gain record: the flags 7th")
        local old = table.concat({ strsplit("|", run) }, "|", 1, 9)
        store.runs.modtestold = old
        store.gains.modtestold = table.concat({ strsplit(":", gain) }, ":", 1, 6)
        local lr = Sim.LastRun("modtestold")
        local og = Sim.Gain(9303, 5, "modtestold")
        check(lr and lr.preset == "none" and lr.dps ~= nil, "a 9-field run reads as preset none")
        check(og and og.flags == nil and og.preset == "none" and og.pct ~= nil, "a 6-field gain reads without flags")
    end
end
scenarios.sim_mods_kings_racial_set_swap_era = function() combined(11509)() end
scenarios.sim_mods_kings_racial_set_swap_forever = function() combined(16001)() end
