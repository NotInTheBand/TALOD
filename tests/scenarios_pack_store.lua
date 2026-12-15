-- The economy log and the gear lists packed (store v3): every record kind
-- comes back exactly, the pages show the same rows and totals before and
-- after packing, a heavy save is packed over many frames, a bad entry is set
-- aside, an old reader loaded beside the new Store.lua keeps the store at
-- v2, and what an older version gathered while the store was parked is
-- merged back.
local scenarios, T = ...
local check, boot = T.check, T.boot

local DAY = 86400
local REALM = "Mockrealm"
local ODD = "100% sure | a;b~c,d:e #1 @x \\ \"q\" d12"

local function same(a, b, path)
    path = path or "record"
    if type(a) ~= type(b) then return false, path .. ": " .. tostring(a) .. " vs " .. tostring(b) end
    if type(a) ~= "table" then return a == b, path .. ": " .. tostring(a) .. " vs " .. tostring(b) end
    for k, v in pairs(a) do
        local ok, why = same(v, b[k], path .. "." .. tostring(k))
        if not ok then return false, why end
    end
    for k in pairs(b) do if a[k] == nil then return false, path .. "." .. tostring(k) .. " extra" end end
    return true
end

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

local function Link(id, name, color)
    return "|cff" .. (color or "1eff00") .. "|Hitem:" .. id .. "::::::::20:::::::|h[" .. name .. "]|h|r"
end
local CLOTH, SWORD, HELM, RING = Link(2589, "Linen Cloth", "ffffff"), Link(25, "Worn Shortsword", "ffffff"),
    Link(2001, "Helm of Tests", "0070dd"), Link(3001, "Ring | of ; odd ~ names", "a335ee")

-- Every kind of economy entry 0.32.0 writes, plus fields it never wrote.
local function EconEntries(now)
    return {
        { t = now - 900, kind = "vendor", amount = -100, zone = "Elwynn Forest", level = 20, detail = "Smith Argus",
            gained = { { CLOTH, 2 } }, lost = { { SWORD, 1 } } },
        { t = now - 890, kind = "repair", amount = -500, zone = "Elwynn Forest", level = 20, detail = "Smith Argus" },
        { t = now - 880, t2 = now - 800, kind = "loot", amount = 42, count = 3, value = 120, zone = ODD, level = 20,
            gained = { { HELM, 1 }, { RING, 5 } } },
        { t = now - 700, kind = "quest", amount = 1000, zone = "Elwynn Forest", level = 21, detail = "Lost Necklace" },
        { t = now - 600, kind = "trade", amount = 5000, zone = "Goldshire", level = 21, detail = "Buddy",
            gave = { { link = CLOTH, n = 2 } }, got = {}, gaveMoney = 0, gotMoney = 5000 },
        { t = now - 590, kind = "transfer", amount = -2000, detail = "to Alt: hi", level = 21 },
        { t = now - 500, kind = "auction", sub = "sold", listing = 7, refund = 300, amount = 12000, detail = "Auction sold: Helm to Bo" },
        { t = now - 490, kind = "auction", sub = "posted", listing = 8, amount = -60, lost = { { RING, 5 } },
            detail = "Listed " .. RING .. " x5  ·  buyout 1g" },
        { t = now - 400, kind = "mail", amount = 0, detail = ODD, gained = { { SWORD, 1 } }, why = "a field 0.32.0 never wrote",
            nested = { a = { 1, 2, { b = true, [2.5] = false } }, [5] = "x", [true] = -0.125 } },
        { t = now - 300, kind = "other", amount = -123456789012 },
        { t = now - 200, kind = "loot", amount = 0, value = 3.25, t2 = now - 150, gained = { { "not a link [x]", 1 } } },
        { t = now - 100, kind = "flight", amount = -55, detail = "", zone = "Stormwind City", level = 22 },
    }
end

-- Gear records of every shape 0.32.0 writes.
local function GearRecords(now)
    local items = { [1] = HELM, [2] = Link(3002, "Amulet"), [11] = RING, [16] = SWORD }
    local stats = { str = 45, agi = 30, sta = 26, armor = 90, hp = 410, dodge = 5.37, crit = 4.12, speed = 2.6, dps = 7.35,
        resFire = 10 }
    local snaps = {
        { t = now - 900, level = 20, zone = "Elwynn Forest", items = items, stats = stats, reason = "first", talents = "2/0/0#1",
            passives = "p1", form = "none", weapon = "none" },
        { t = now - 800, level = 20, zone = ODD, items = { [1] = HELM }, stats = { hp = 100 }, reason = "equip", partial = true,
            buffs = 2, buffList = "1,2" },
        { t = now - 700, level = 21, items = {}, stats = {}, reason = "manual", name = ODD, repaired = true,
            extra = { 1, { x = "y" } } },
        { t = now - 600, level = 21, items = { [1] = HELM, [30] = "odd slot" }, stats = { str = 1, mystery = 2 }, reason = "level" },
    }
    local ledger = {
        { kind = "gear", t = now - 800, level = 20, zone = "Elwynn Forest", snapTime = now - 800,
            changes = { { slot = 1, old = SWORD, new = HELM, src = { kind = "vendor", detail = "Smith", zone = "Goldshire", level = 20,
                t = now - 850, cost = 325 } }, { slot = 11, new = RING } },
            delta = { sta = 4, armor = 12.5 }, itemDelta = { ITEM_MOD_STAMINA_SHORT = 4 }, buffsChanged = true, offline = true },
        { kind = "talents", t = now - 700, level = 21, delta = { sta = 2 }, hidden = true, snapTime = now - 700,
            talentsBefore = "2/0/0", talentsAfter = "3/0/0", talentsGained = { "Deflection 2 -> 3" }, talentsLost = {},
            passivesGained = { "Sword Specialization" } },
        { kind = "level", t = now - 600, level = 22, zone = ODD, repaired = true, levelChanged = true },
    }
    local acquired = {
        { t = now - 860, link = HELM, kind = "vendor", zone = "Goldshire", level = 20, cost = 325 },
        { t = now - 750, link = RING, kind = "loot", detail = "Defias Thug", zone = ODD, level = 20 },
        { t = now - 740, link = "plain text", kind = "other" },
    }
    return snaps, ledger, acquired
end

-- Every kind, through the codec and through the accessors after packing.
scenarios.pack_store_round_trip = function()
    local ns = boot(11509)
    local St, E, G = ns.Store, ns.Economy, ns.Gear
    local now = time()
    local entries = EconEntries(now)
    local dict = {}
    local intern = St.Interner(dict)
    for i, e in ipairs(entries) do
        local s = St.PackRecord(e, E.ENTRY, intern)
        check(type(s) == "string" and s:find("^n%d"), "entry " .. i .. " packs: " .. tostring(s))
        local back, why = St.UnpackRecord(s, E.ENTRY, dict)
        local ok, diff = same(e, back)
        check(ok, "entry " .. i .. " comes back exactly: " .. tostring(diff or why) .. " in " .. s)
    end
    check(#dict == 4, "each item link once in the dictionary: " .. #dict)
    check(St.PackRecord({ t = now, kind = "loot", amount = 0 / 0 }, E.ENTRY, intern) == nil, "a NaN is not written")

    -- Through the log: all but the newest stay as tables until packed.
    local c = { log = {}, days = {} }
    for i = 1, 4 do
        for _, e in ipairs(EconEntries(now - i * DAY)) do c.log[#c.log + 1] = copy(e) end
    end
    c.log[#c.log + 1] = { t = now, kind = "loot", amount = 1, bad = function() end }   -- cannot be packed
    for i = 1, 60 do c.log[#c.log + 1] = { t = now + i, kind = "loot", amount = i } end
    local want = copy(c.log)
    want[49].bad = c.log[49].bad
    local packed = E.PackChar(c)
    check(packed == #want - E.LIVE_KEEP and #c.log == E.LIVE_KEEP and #c.packed == packed, "settled entries packed: " .. packed)
    check(type(c.packed[49]) == "table", "an entry that cannot be written stays a table, in its place")
    check(E.Count(c) == #want, "count")
    for i = 1, #want do
        local ok, diff = same(want[i], E.Entry(c, i))
        check(ok, "entry " .. i .. " after packing: " .. tostring(diff))
    end
    check(#c.links == 4, "links shared by every packed entry: " .. #c.links)
    check(E.PackChar(c) == 0, "nothing more to pack")

    -- Gear: snapshots, ledger entries and sources.
    local snaps, ledger, acquired = GearRecords(now)
    local g = { snapshots = {}, ledger = {}, acquired = {}, seen = {} }
    for i = 1, 12 do
        for _, s in ipairs(snaps) do local x = copy(s) x.t = x.t + i g.snapshots[#g.snapshots + 1] = x end
        for _, e in ipairs(ledger) do local x = copy(e) x.t = x.t + i x.snapTime = x.snapTime and x.snapTime + i g.ledger[#g.ledger + 1] = x end
        for _, a in ipairs(acquired) do local x = copy(a) x.t = x.t + i g.acquired[#g.acquired + 1] = x end
    end
    local wantG = { snapshots = copy(g.snapshots), ledger = copy(g.ledger), acquired = copy(g.acquired) }
    check(G.PackChar(g) > 0 and #g.snapPack > 0 and #g.ledgerPack > 0 and #g.acquiredPack > 0, "gear packed")
    check(#g.snapshots == 10 and #g.acquired == 20, "the newest stay tables: " .. #g.snapshots .. " / " .. #g.acquired)
    for name, list in pairs(wantG) do
        check(G.Count(g, name) == #list, name .. " count")
        for i = 1, #list do
            local ok, diff = same(list[i], G.Item(g, name, i))
            check(ok, name .. " " .. i .. " after packing: " .. tostring(diff))
        end
    end
    -- A packed snapshot's stats as an ordered row, a whole list as an array.
    check(g.snapPack[1]:find("|@n45;n30;n26", 1, true), "stats in their fixed order: " .. g.snapPack[1])
    local all = G.Snapshots(g)
    check(#all == #wantG.snapshots and same(all[1], wantG.snapshots[1]), "the whole list")
end

-- The pages read the packed log as they read the tables: the same rows,
-- titles and totals.
local function EconPages(ns)
    local out = {}
    local UI = ns.EconomyUI
    for _, view in ipairs({ "transactions", "trades" }) do
        UI.ShowPage(view, nil, "all")
        for _ = 1, 4 do MOCK.Tick(0.1) end
        local v = UI.views[view]
        local rows = {}
        for _, it in ipairs(v.list.items) do
            ns.Style.ReadyRow(it)
            rows[#rows + 1] = tostring(it.label) .. "|" .. tostring(it.text) .. "|" .. tostring(it.cols and it.cols[1])
        end
        out[view] = { title = v.card.title:GetText(), rows = rows }
    end
    local inc, exp, by = ns.Economy.ScopeTotals("all", nil)
    out.totals = { inc, exp, copy(by) }
    out.days = copy((ns.Economy.ScopeDays("all")))
    return out
end

local function GearPages(ns)
    local out = {}
    local UI = ns.GearUI
    UI.Show("gear")
    UI.state.a, UI.state.b = 3, 1
    UI.Refresh()
    local v = UI.views.gear or UI.views.snapshots
    for _, name in ipairs({ "snaps", "items", "stats" }) do
        local rows = {}
        for _, it in ipairs(v[name].items) do
            ns.Style.ReadyRow(it)
            rows[#rows + 1] = tostring(it.label) .. "|" .. tostring(it.text) .. "|" .. tostring(it.cols and it.cols[1])
        end
        out[name] = rows
    end
    for _, view in ipairs({ "ledger", "sources" }) do
        UI.Show(view)
        local rows = {}
        for _, it in ipairs(UI.views[view].list.items) do
            ns.Style.ReadyRow(it)
            rows[#rows + 1] = tostring(it.label) .. "|" .. tostring(it.text)
        end
        out[view] = rows
    end
    UI.Show("progress")
    UI.state.stat = "sta"
    UI.Refresh()
    out.status = UI.PageStatus() and UI.PageStatus().text
    return out
end

local function PackedSave(now, n)
    local log = {}
    for i = 1, n do
        local e = copy(EconEntries(now - DAY)[(i - 1) % 12 + 1])
        e.t = now - 4 * DAY + i * 60
        if e.t2 then e.t2 = e.t + 30 end
        log[i] = e
    end
    local snaps, ledger, acquired = GearRecords(now)
    local g = { snapshots = {}, ledger = {}, acquired = {}, seen = {} }
    for i = 1, 30 do
        for _, s in ipairs(snaps) do local x = copy(s) x.t = now - 4 * DAY + i * 600 + #g.snapshots g.snapshots[#g.snapshots + 1] = x end
        for _, e in ipairs(ledger) do
            local x = copy(e) x.t = now - 4 * DAY + i * 600 + #g.ledger x.snapTime = x.t g.ledger[#g.ledger + 1] = x
        end
        for _, a in ipairs(acquired) do local x = copy(a) x.t = now - 4 * DAY + i * 600 + #g.acquired g.acquired[#g.acquired + 1] = x end
    end
    return {
        store = { v = { economy = 2, gear = 2 }, addon = "0.32.0" },
        economy = { ["Tester-" .. REALM] = { log = log, days = { [date("%Y-%m-%d", now - DAY)] = { inc = 9000, exp = 300, by = { loot = 42 }, money = 5000 } } } },
        gear = { ["Tester-" .. REALM] = g },
    }
end

local function WaitPacked(ns)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local frames = 0
    MOCK.Tick(6)
    while ns.Data.Busy() and frames < 5000 do MOCK.Tick(0.05) frames = frames + 1 end
    return frames
end

scenarios.pack_store_readers_same = function()
    local now = time()
    local ns = boot(11509, { db = PackedSave(now, 400) })
    local c = TALODDB.economy["Tester-" .. REALM]
    local g = TALODDB.gear["Tester-" .. REALM]
    check(ns.Store.SavedVersion("economy") == 3 and ns.Store.SavedVersion("gear") == 3, "both stores at v3")
    check(c.packed == nil and #c.log == 400, "nothing packed before login")
    local sig = ns.Economy.Signature()
    local before, gearBefore = EconPages(ns), GearPages(ns)
    -- The login job's work, here at once (pack_store_heavy_stepped runs the job itself).
    ns.Economy.PackSome()
    ns.Gear.PackSome()
    check(#c.packed == 350 and #c.log == 50, "settled entries packed after login: " .. tostring(c.packed and #c.packed))
    check(#g.snapPack > 0 and #g.ledgerPack > 0 and #g.acquiredPack > 0, "gear packed after login")
    check(ns.Economy.Signature() == sig, "the economy source sees no change")
    -- Rebuilt from the packed data (the lists and memos are dropped first).
    ns.Data.Forget()
    ns.Data.Changed("economy")
    ns.Data.Changed("gear")
    local after, gearAfter = EconPages(ns), GearPages(ns)
    local ok, diff = same(before, after, "gold")
    check(ok, "Gold page the same: " .. tostring(diff))
    check(#before.transactions.rows >= 300, "the rows were compared: " .. #before.transactions.rows)
    ok, diff = same(gearBefore, gearAfter, "gear")
    check(ok, "Gear page the same: " .. tostring(diff))
    check(#gearBefore.ledger > 90 and #gearBefore.snaps == 120, "gear rows compared")
    -- A packed snapshot can be deleted from the page; trimming reaches packed records.
    local n = ns.Gear.Count(g, "snapshots")
    ns.Gear.DeleteSnapshot("Tester-" .. REALM, 2)
    check(ns.Gear.Count(g, "snapshots") == n - 1 and #g.snapPack == n - 1 - #g.snapshots, "packed snapshot deleted")
end

-- A heavy save (10 characters at the 5000 cap, gear at its caps) is packed by
-- the background job in slices: no long frame at login or after it. The
-- clock is the test's own (each read moves it 0.5 ms), so a frame's work is
-- counted in records packed, the same on any machine.
scenarios.pack_store_heavy_stepped = function()
    local now = time()
    local db = PackedSave(now, 10)
    local base = EconEntries(now)
    local snaps, ledger, acquired = GearRecords(now)
    local chars = 10
    for k = 1, chars do
        local log = {}
        for i = 1, 5000 do
            local e = copy(base[(i - 1) % #base + 1])
            e.t = now - 30 * DAY + i * 300
            if e.t2 then e.t2 = e.t + 60 end
            if e.gained then e.gained[1][1] = Link(4000 + i % 700, "Item " .. i % 700) end
            log[i] = e
        end
        db.economy["Alt" .. k .. "-" .. REALM] = { log = log, days = {} }
    end
    local g = { snapshots = {}, ledger = {}, acquired = {}, seen = {} }
    for i = 1, 500 do local x = copy(snaps[(i - 1) % 4 + 1]) x.t = now - 30 * DAY + i * 100 g.snapshots[i] = x end
    for i = 1, 1000 do
        local x = copy(ledger[(i - 1) % 3 + 1]) x.t = now - 30 * DAY + i * 50 x.snapTime = x.t g.ledger[i] = x
        local a = copy(acquired[(i - 1) % 3 + 1]) a.t = now - 30 * DAY + i * 50 a.link = Link(6000 + i, "Gear " .. i) g.acquired[i] = a
    end
    db.gear["Alt1-" .. REALM] = g
    local first = copy(db.economy["Alt3-" .. REALM].log)
    collectgarbage("collect")

    -- A clock for the background slices (debugprofilestop is a game function the mock does not have).
    local fake = 0
    debugprofilestop = function() fake = fake + 0.5 return fake end
    -- This thread's CPU (os.clock is wall time on Windows).
    local function clock() return (TALOD_CPU_MS and TALOD_CPU_MS() / 1000 or os.clock()) end
    local t0 = clock()
    local ns = boot(11509, { db = db })
    local loadMs = (clock() - t0) * 1000
    check(ns.Store.SavedVersion("economy") == 3, "updated to v3")
    -- Memory is read as the first record is packed and once all are: the same login,
    -- warm-up and window frames built after it in both readings, only the packing
    -- between them. (The mock keeps each widget's state in a Lua table, the client in
    -- C: read at load, the thousands of frames the windows build after login counted
    -- against the packing.)
    local kbBefore, gcMs = nil, 0
    local packedNow = 0
    local pack = ns.Store.PackRecord
    ns.Store.PackRecord = function(...)
        if not kbBefore then
            local g0 = os.clock()
            collectgarbage("collect")
            kbBefore = collectgarbage("count")
            gcMs = (os.clock() - g0) * 1000
        end
        packedNow = packedNow + 1
        return pack(...)
    end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(6)
    local frames, worst, most = 0, 0, 0
    while ns.Data.Busy() and frames < 20000 do
        local s = clock()
        packedNow, gcMs = 0, 0
        MOCK.Tick(0.02)
        worst = math.max(worst, (clock() - s) * 1000 - gcMs)
        most = math.max(most, packedNow)
        frames = frames + 1
    end
    ns.Store.PackRecord = pack
    debugprofilestop = nil
    collectgarbage("collect")
    local kbAfter = collectgarbage("count")
    local c = TALODDB.economy["Alt3-" .. REALM]
    check(not ns.Data.Busy() and #c.packed == 5000 - ns.Economy.LIVE_KEEP, "every settled entry packed: " .. tostring(c.packed and #c.packed))
    check(frames > 100, "packed over many frames: " .. frames)
    check(most > 0 and most <= 300, "a few hundred records a frame at most: " .. most)
    check(loadMs < 5000, "load itself is quick: " .. string.format("%.0f", loadMs) .. " ms")
    for i = 1, 5000, 97 do
        local ok, diff = same(first[i], ns.Economy.Entry(c, i))
        check(ok, "entry " .. i .. " the same: " .. tostring(diff))
    end
    check(#TALODDB.gear["Alt1-" .. REALM].snapPack == 490, "snapshots packed")
    -- What packing saved, not the addon's own size: the same state with the
    -- heavy logs taken out is the base (the addon's code, frames, the rest of
    -- the save and this test's own copies), taken off both readings. The
    -- limit leaves the slack the whole-memory check (60%) left when it was
    -- set: 0.4 MB of 49.5, i.e. 4.2 of the 24.0 MB of logs.
    local KEPT = 0.175
    for k = 1, chars do TALODDB.economy["Alt" .. k .. "-" .. REALM] = nil end
    TALODDB.gear["Alt1-" .. REALM] = nil
    c = nil
    ns.Data.Forget()
    collectgarbage("collect")
    local kbBase = collectgarbage("count")
    local ratio = (kbAfter - kbBase) / (kbBefore - kbBase)
    check(kbBase < kbAfter and ratio < KEPT, string.format("memory %.1f -> %.1f MB over a base of %.1f MB: %.3f of the logs kept",
        kbBefore / 1024, kbAfter / 1024, kbBase / 1024, ratio))
    -- For a look (-v): CPU times depend on the machine and what else runs on it.
    print(string.format("pack_store_heavy_stepped: load %.0f ms, %d frames, most %d records and %.1f ms in one, memory %.1f -> %.1f MB, base %.1f MB, ratio %.3f (whole: %.3f)",
        loadMs, frames, most, worst, kbBefore / 1024, kbAfter / 1024, kbBase / 1024, ratio, kbAfter / kbBefore))
end

-- Unreadable entries of a packed store go to the quarantine; the rest stay.
scenarios.pack_store_quarantine_bad = function()
    local now = time()
    local good = {}
    local links = { HELM }
    local intern = nil
    local db = {
        store = { v = { economy = 3, gear = 3 }, addon = "0.33.0" },
        economy = { ["Tester-" .. REALM] = { log = { { t = now, kind = "loot", amount = 1 }, "not an entry" }, links = { HELM, 42 },
            packed = {}, days = {} } },
        gear = { ["Tester-" .. REALM] = { snapshots = {}, ledger = {}, acquired = {}, seen = {}, snapPack = { 7, "n" .. now .. "|n20" },
            links = "not a list" } },
    }
    local function load()
        MOCK.iface = 11509
        MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Tester", level = 20, faction = "Alliance" }
        return MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    end
    TALODDB = db
    local ns = load()
    local St = ns.Store
    local spec = ns.Economy.ENTRY
    local i = St.Interner(links)
    good[1] = St.PackRecord({ t = now - 60, kind = "vendor", amount = -5, gained = { { HELM, 1 } } }, spec, i)
    good[2] = St.PackRecord({ t = now - 50, kind = "quest", amount = 7, detail = ODD }, spec, i)
    local p = db.economy["Tester-" .. REALM].packed
    p[1], p[2], p[3], p[4], p[5] = good[1], 17, "garbage without a time", good[2], { t = now - 40, kind = "loot", amount = 3 }
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.Tick(0.3)
    local c = TALODDB.economy["Tester-" .. REALM]
    check(#c.packed == 3 and c.packed[1] == good[1] and c.packed[2] == good[2], "the readable packed entries kept in order")
    check(#c.log == 1 and c.links[1] == HELM and c.links[2] == "", "a bad link blanked in its place, a bad log entry out")
    local q, paths = St.Quarantined(), {}
    for _, e in ipairs(q) do paths[#paths + 1] = e.path end
    local text = table.concat(paths, " ")
    for _, want in ipairs({ "economy.Tester-Mockrealm.packed[2]", "economy.Tester-Mockrealm.packed[3]", "economy.Tester-Mockrealm.log[2]",
        "economy.Tester-Mockrealm.links[2]", "gear.Tester-Mockrealm.snapPack[1]", "gear.Tester-Mockrealm.links" }) do
        check(text:find(want, 1, true), "set aside: " .. want .. " in " .. text)
    end
    local e = ns.Economy.Entry(c, 1)
    check(e and e.gained[1][1] == HELM and ns.Economy.Entry(c, 2).detail == ODD, "the rest reads back")
    check(ns.Economy.Count(c) == 4, "count")
    check(ns.Gear.Count(TALODDB.gear["Tester-" .. REALM], "snapshots") == 1, "the readable gear record kept")
end

-- A /reload during the copy can load the new Store.lua beside an old reader:
-- the store stays at v2 (no packing, no merge) until a full load.
scenarios.pack_store_needs_guard = function()
    local now = time()
    TALODDB = PackedSave(now, 200)
    MOCK.iface = 11509
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Tester", level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    ns.EconomyUI.READS = nil          -- EconomyUI.lua still the old file
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.Tick(0.3)
    check(ns.Store.SavedVersion("economy") == 2, "economy left at v2 for the old reader")
    check(ns.Store.SavedVersion("gear") == 3, "gear (its readers new) updated")
    WaitPacked(ns)
    local c = TALODDB.economy["Tester-" .. REALM]
    check(c.packed == nil and #c.log == 200, "nothing packed beside an old reader")
    check(#TALODDB.gear["Tester-" .. REALM].snapPack > 0, "gear packed")
    local said
    for _, e in ipairs(ns.Store.LegacyLog()) do if e.key == "economy" and tostring(e.what):find("left at v2", 1, true) then said = true end end
    check(said, "the legacy log says why")
    check(not T.printed("cleared or kept aside"), "no chat line about cleared data")
end

-- 0.32.0 parks a v3 store (newer than it reads) and gathers into a fresh
-- one; the update back restores it and merges what was gathered.
scenarios.pack_store_parked_merge_back = function()
    local now = time()
    -- What 0.33.0 saved: packed.
    local ns = boot(11509, { db = PackedSave(now - 2 * DAY, 120) })
    WaitPacked(ns)
    local key = "Tester-" .. REALM
    local saved = TALODDB
    local econ, gear = saved.economy[key], saved.gear[key]
    check(econ.packed and #econ.packed > 0 and gear.snapPack and #gear.snapPack > 0, "packed by the new version")
    local wantEcon, wantSnaps = {}, {}
    for i = 1, ns.Economy.Count(econ) do wantEcon[i] = copy(ns.Economy.Entry(econ, i)) end
    for i = 1, ns.Gear.Count(gear, "snapshots") do wantSnaps[i] = copy(ns.Gear.Item(gear, "snapshots", i)) end
    econ.nextAuction, econ.auctions = 3, { { id = 1, t = now - 3 * DAY, status = "sold" }, { id = 3, t = now - 3 * DAY, status = "listed" } }

    -- 0.32.0's load: both stores parked whole, fresh ones gathered meanwhile.
    local m = saved.store
    m.parked = m.parked or {}
    m.parked.economy = { v = 3, data = { [key] = econ }, t = now - DAY, ver = "0.32.0" }
    m.parked.gear = { v = 3, data = { [key] = gear }, t = now - DAY, ver = "0.32.0" }
    m.v.economy, m.v.gear, m.addon = 2, 2, "0.32.0"
    local today = date("%Y-%m-%d", now - 3600)
    local olderDay = { inc = 700, exp = 20, by = { loot = 700, repair = -20 }, money = 99999 }
    saved.economy = { [key] = { log = {
        { t = now - 3600, kind = "loot", amount = 700, gained = { { HELM, 1 } } },
        { t = now - 3500, kind = "auction", sub = "posted", listing = 1, amount = -20 } },
        days = { [today] = olderDay }, auctions = { { id = 1, t = now - 3500, status = "listed", name = "x" } }, nextAuction = 1 } }
    saved.gear = { [key] = { snapshots = { { t = now - 3600, level = 23, items = {}, stats = { sta = 1 }, reason = "first" } },
        ledger = {}, acquired = { { t = now - 3590, link = RING, kind = "loot" } }, seen = { [RING] = true }, level = 23 } }
    local restoredDay = econ.days[today] and copy(econ.days[today])

    -- The new version again.
    local ns2 = boot(11509, { db = saved })
    local e2, g2 = TALODDB.economy[key], TALODDB.gear[key]
    local parked = TALODDB.store.parked
    for slot in pairs(parked) do
        check(not tostring(slot):find("^economy") and not tostring(slot):find("^gear"), "nothing left parked: " .. tostring(slot))
    end
    check(ns2.Economy.Count(e2) == #wantEcon + 2, "every entry back, and the two gathered: " .. ns2.Economy.Count(e2))
    for i = 1, #wantEcon do
        local ok, diff = same(wantEcon[i], ns2.Economy.Entry(e2, i))
        check(ok, "restored entry " .. i .. ": " .. tostring(diff))
    end
    local last = ns2.Economy.Last(e2)
    check(last.listing == 4 and e2.auctions[#e2.auctions].id == 4 and e2.nextAuction == 4, "older auctions renumbered after the restored ones")
    local d = e2.days[today]
    check(d.money == 99999 and d.inc == (restoredDay and restoredDay.inc or 0) + 700, "days added together, the later gold kept")
    check(ns2.Gear.Count(g2, "snapshots") == #wantSnaps + 1 and ns2.Gear.Last(g2, "snapshots").level == 23, "the gathered snapshot follows")
    check(g2.seen[RING] and g2.level == 23, "seen items and character facts merged")
    local said
    for _, e in ipairs(ns2.Store.LegacyLog()) do if tostring(e.what):find("merged back", 1, true) then said = true end end
    check(said, "the legacy log says it was merged")
    check(#ns2.Store.Quarantined() == 0, "nothing set aside")
end

-- Records of a list by name, oldest first, and how often each shows.
local function Names(count, item)
    local list, seen = {}, {}
    for i = 1, count() do
        local r = item(i)
        local name = type(r) == "table" and (r.name or r.detail) or "?"
        list[#list + 1] = name
        seen[name] = (seen[name] or 0) + 1
    end
    return list, seen
end

-- Every record of `before` but `gone` once, `gone` never, `new` once.
local function KeptAll(before, seen, gone, new, what)
    for _, name in ipairs(before) do
        if name ~= gone then check(seen[name] == 1, what .. ": " .. name .. " kept once (" .. tostring(seen[name]) .. ")") end
    end
    check(seen[gone] == nil, what .. ": the removed " .. gone .. " stays gone")
    check(seen[new] == 1, what .. ": the new record kept")
end

-- While the packing job pauses, the player deletes a settled snapshot and a
-- new one is saved (or a save at the cap trims the oldest automatic one
-- behind a manual first one): the list keeps its length and first record,
-- but the packed batch no longer matches it. Nothing may come back or go.
scenarios.pack_store_pack_paused_change = function()
    local now = time()
    local ns = boot(11509, { db = PackedSave(now, 200) })
    local G, E = ns.Gear, ns.Economy
    local key = "Tester-" .. REALM
    local c = TALODDB.gear[key]
    check(not c.snapPack and #c.snapshots == 120, "nothing packed yet: " .. #c.snapshots)
    for i, s in ipairs(c.snapshots) do s.name = "S" .. i end
    local function snap(name, t) return { t = t, level = 30, items = {}, stats = { sta = 1 }, reason = "equip", name = name } end
    local function snaps()
        return Names(function() return G.Count(c, "snapshots") end, function(i) return G.Item(c, "snapshots", i) end)
    end
    local before = snaps()
    local fired
    local n = G.PackChar(c, function()
        if fired then return end
        fired = true
        G.DeleteSnapshot(key, 5)
        c.snapshots[#c.snapshots + 1] = snap("NEW", now + 100)
    end)
    check(fired and n > 0, "packed after the change: " .. n)
    local _, seen = snaps()
    KeptAll(before, seen, "S5", "NEW", "delete while paused")

    -- At the cap: the save trims the oldest automatic snapshot (the first is manual).
    local cap = { snapshots = {}, ledger = {}, acquired = {}, seen = {} }
    for i = 1, 500 do cap.snapshots[i] = snap("C" .. i, now - 1000 + i) end
    cap.snapshots[1].reason = "manual"
    local function capNames()
        return Names(function() return G.Count(cap, "snapshots") end, function(i) return G.Item(cap, "snapshots", i) end)
    end
    before = capNames()
    fired = nil
    n = G.PackChar(cap, function()
        if fired then return end
        fired = true
        cap.snapshots[#cap.snapshots + 1] = snap("NEW", now + 100)
        G.TrimAll(cap)
    end)
    check(fired and n > 0, "packed after the trim: " .. n)
    _, seen = capNames()
    KeptAll(before, seen, "C2", "NEW", "trim at the cap while paused")
    check(G.Item(cap, "snapshots", 1).name == "C1", "the manual first snapshot first")

    -- The gold log the same way (a removal and a new entry while paused).
    local e = TALODDB.economy[key]
    for i, x in ipairs(e.log) do x.detail = "E" .. i end
    local function entries() return Names(function() return E.Count(e) end, function(i) return E.Entry(e, i) end) end
    before = entries()
    fired = nil
    n = E.PackChar(e, function()
        if fired then return end
        fired = true
        table.remove(e.log, 5)
        e.log[#e.log + 1] = { t = now + 100, kind = "other", amount = 1, detail = "NEW" }
    end)
    check(fired and n > 0, "gold log packed after the change: " .. n)
    _, seen = entries()
    KeptAll(before, seen, "E5", "NEW", "gold log")
end

-- tostring keeps 14 digits; the saved file keeps 17: a packed number reads
-- back exactly (values and table keys, gold and gear).
scenarios.pack_store_numbers_exact = function()
    local ns = boot(11509)
    local St, E, G = ns.Store, ns.Economy, ns.Gear
    local now = time()
    local v = -18.823530197143558
    check(tonumber(tostring(v)) ~= v, "tostring alone loses this number")
    local third, key = 1 / 3, 0.1 + 0.2
    local dict = {}
    local intern = St.Interner(dict)
    local entry = { t = now, kind = "loot", amount = 7, value = v, nested = { [key] = third, x = { v, 2.5 } } }
    local s = St.PackRecord(entry, E.ENTRY, intern)
    local back = St.UnpackRecord(s, E.ENTRY, dict)
    local ok, diff = same(entry, back)
    check(ok, "gold entry exact: " .. tostring(diff) .. " in " .. tostring(s))
    check(back.value == v and back.nested[key] == third, "the numbers themselves")
    check(s:find("|n7|", 1, true) and s:find("^n" .. now), "short numbers written as before: " .. s)
    local ledger = { kind = "gear", t = now, level = 20, snapTime = now, itemDelta = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = v },
        delta = { dps = v, crit = third } }
    s = St.PackRecord(ledger, G.SPECS.ledger.spec, intern)
    ok, diff = same(ledger, St.UnpackRecord(s, G.SPECS.ledger.spec, dict))
    check(ok, "gear ledger exact: " .. tostring(diff) .. " in " .. tostring(s))
    local snap = { t = now, level = 20, items = {}, stats = { dodge = v, crit = third }, reason = "equip" }
    s = St.PackRecord(snap, G.SPECS.snapshots.spec, intern)
    ok, diff = same(snap, St.UnpackRecord(s, G.SPECS.snapshots.spec, dict))
    check(ok, "gear snapshot stats exact: " .. tostring(diff) .. " in " .. tostring(s))
end

-- 0.33.0 saved a packed economy; 0.32.0 parked it and gathered two entries
-- and a commodity auction sold in parts (posting group "1@t").
local function ParkedTrip(now)
    local ns = boot(11509, { db = PackedSave(now - 2 * DAY, 120) })
    WaitPacked(ns)
    local key = "Tester-" .. REALM
    local saved = TALODDB
    local econ = saved.economy[key]
    econ.nextAuction, econ.auctions = 3, { { id = 1, t = now - 3 * DAY, status = "sold" }, { id = 3, t = now - 3 * DAY, status = "listed" } }
    local restored = ns.Economy.Count(econ)
    local m = saved.store
    m.parked = m.parked or {}
    m.parked.economy = { v = 3, data = { [key] = econ }, t = now - DAY, ver = "0.32.0" }
    m.v.economy, m.addon = 2, "0.32.0"
    local tPost = now - 3500
    saved.economy = { [key] = { log = {
        { t = now - 3600, kind = "loot", amount = 700, gained = { { HELM, 1 } } },
        { t = tPost, kind = "auction", sub = "posted", listing = 1, amount = -20 } },
        days = { [date("%Y-%m-%d", now - 3600)] = { inc = 700, exp = 20, by = { loot = 700 }, money = 99999 } },
        auctions = { { id = 1, t = tPost, status = "listed", count = 5, of = "1@" .. tPost },
            { id = 2, t = tPost, status = "sold", count = 3, of = "1@" .. tPost } }, nextAuction = 2 } }
    return saved, key, restored, tPost
end

local function Reload(saved, stop)
    TALODDB = saved
    MOCK.iface = 11509
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Tester", level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    if stop then
        local merge = ns.Economy.MergeOlder
        ns.Economy.MergeOlder = function(d, older)
            merge(d, older)
            error("merge stopped part-way (test)")
        end
    end
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.Tick(0.3)
    return ns
end

-- A merge-back that fails part-way changes neither the store nor the parked
-- copy, so the next load does not add the same records again.
scenarios.pack_store_merge_back_fails_whole = function()
    local now = time()
    local saved, key, restored = ParkedTrip(now)
    local q0 = #saved.store.quarantine
    for round = 1, 2 do
        local ns = Reload(saved, true)
        local e = TALODDB.economy[key]
        check(ns.Economy.Count(e) == restored, "load " .. round .. ": the store as restored, nothing half merged: "
            .. ns.Economy.Count(e) .. " vs " .. restored)
        check(#e.auctions == 2 and e.nextAuction == 3, "load " .. round .. ": auctions untouched: " .. #e.auctions)
        local p = TALODDB.store.parked["economy#older"]
        check(p and p.data[key].auctions[1].id == 1 and p.data[key].log[2].listing == 1 and #p.data[key].log == 2,
            "load " .. round .. ": the parked copy kept as it was")
        check(#TALODDB.store.quarantine == q0, "load " .. round .. ": nothing set aside by the failed try")
        local found
        for _, x in ipairs(TALODDB.errorLog or {}) do if tostring(x.message):find("merge stopped part-way", 1, true) then found = true end end
        check(found, "load " .. round .. ": the error was the test's own")
        TALODDB.errorLog = {}
    end
    local notes = 0
    for _, x in ipairs(TALODDB.store.legacy) do if tostring(x.what):find("could not merge back", 1, true) then notes = notes + 1 end end
    check(notes == 1, "one legacy note for the failed merge: " .. notes)
    -- A load whose merge works brings the copy in once.
    local ns = Reload(saved, false)
    local e = TALODDB.economy[key]
    check(ns.Economy.Count(e) == restored + 2, "merged once: " .. ns.Economy.Count(e) .. " vs " .. restored + 2)
    check(TALODDB.store.parked["economy#older"] == nil, "nothing left parked")
    check(ns.Economy.Last(e).listing == 4 and e.auctions[#e.auctions].id == 5, "numbers shifted once")
end

-- New GearUI.lua beside an older Gear.lua (a /reload during the copy): the
-- page status reads the list itself.
scenarios.pack_store_gear_status_old_gear = function()
    local now = time()
    local ns = boot(11509, { db = PackedSave(now, 10) })
    local count, last = ns.Gear.Count, ns.Gear.Last
    ns.Gear.Count, ns.Gear.Last = nil, nil      -- Gear.lua still the 0.32.0 file
    local ok, st = pcall(ns.GearUI.PageStatus)
    ns.Gear.Count, ns.Gear.Last = count, last
    check(ok, "no error: " .. tostring(st))
    check(st and st.text:find("120 snapshots", 1, true), "status from the list: " .. tostring(st and st.text))
end

-- The set-aside cleanup rule never removes a whole kept copy of a store
-- (moved there past the cap of kept copies: the only copy of that data).
scenarios.pack_store_kept_copy_not_cleaned = function()
    local ns = boot(11509)
    local St = ns.Store
    local old = time() - 400 * DAY
    St.Quarantine("journal", "journal#older", "kept copy past the cap of 3", St.Serialize({ v = 2, data = { x = 1 } }), true, true)
    St.Quarantine("journal", "journal.x", "not a sighting", { bad = true })
    St.Quarantine("gear", "gear", "too old to bring up to date (v1)", { a = 1 }, true)
    -- As 0.33.0 wrote it before entries were marked.
    local q = St.Quarantined()
    q[#q + 1] = { t = old, key = "economy", path = "economy#older2", reason = "kept copy past the cap of 3", value = "{}", whole = true }
    for _, e in ipairs(q) do e.t = old end
    local rule = ns.Cleanup.rules.setAside
    local would = rule.run(time() - 30 * DAY, false)
    check(would == 2, "two entries would go: " .. would)
    check(rule.run(time() - 30 * DAY, true) == 2, "two removed")
    local paths = {}
    for _, e in ipairs(q) do paths[#paths + 1] = e.path end
    check(#q == 2 and paths[1] == "journal#older" and paths[2] == "economy#older2", "the kept copies stay: " .. table.concat(paths, " "))
end

-- Merged auctions get new numbers; their posting group follows them.
scenarios.pack_store_merge_back_posting_group = function()
    local now = time()
    local saved, key, _, tPost = ParkedTrip(now)
    Reload(saved, false)
    local a = TALODDB.economy[key].auctions
    local n = #a
    check(a[n - 1].id == 4 and a[n].id == 5, "renumbered after the restored ones: " .. tostring(a[n - 1].id) .. ", " .. tostring(a[n].id))
    check(a[n - 1].of == "4@" .. tPost and a[n].of == "4@" .. tPost, "the posting group follows: " .. tostring(a[n].of))
    for i = 1, n - 2 do check(a[i].of == nil, "restored auctions unchanged") end
end

-- An "@" in your own text (a mail subject, a snapshot name) is escaped when
-- packed, and the dictionary clean-up never renumbers "@d<n>" inside a text,
-- whether it was packed escaped (now) or not (0.33.0).
scenarios.pack_store_at_in_text = function()
    local ns = boot(16001)
    local St = ns.Store
    local spec = { fields = { "t", "link", "detail" } }
    local function L(i) return "|cff9d9d9d|Hitem:" .. (900 + i) .. "::::::::20:::::|h[Thing " .. i .. "]|h|r" end
    local texts = { "to Bob: meet @d2 tonight", "mats@d15 x20", "@d1", "Vendor @d7", "a@b", "@" }
    for _, text in ipairs(texts) do
        for _, old in ipairs({ false, true }) do
            local dict = { L(1), L(2), L(3) }
            local p = St.PackRecord({ t = 5, link = L(3), detail = text }, spec, St.Interner(dict))
            check(p and (old or not p:find("@d", 1, true)), "escaped when packed: " .. tostring(p))
            if old then p = p:gsub("%%40", "@") end          -- as 0.33.0 wrote it
            local rec = St.UnpackRecord(p, spec, dict)
            check(rec and rec.detail == text and rec.link == L(3), "reads back: " .. tostring(rec and rec.detail))
            local list = { p }
            local new = St.CompactDict({ list }, dict, nil)
            check(new and #new == 1 and new[1] == L(3), "one link still used: " .. tostring(new and #new))
            rec = St.UnpackRecord(list[1], spec, new)
            check(rec and rec.detail == text and rec.link == L(3),
                string.format("%s text %q kept after the clean-up: %q", old and "old" or "new", text, tostring(rec and rec.detail)))
        end
    end
    -- An ordered map whose first value is a link still renumbers.
    local dict = { L(1), L(2) }
    local spec2 = { fields = { "t", "m" }, maps = { m = { "a", "b" } } }
    local p = St.PackRecord({ t = 1, m = { a = L(2), b = "x@d1" } }, spec2, St.Interner(dict))
    local list = { p }
    local new = St.CompactDict({ list }, dict, nil)
    local rec = St.UnpackRecord(list[1], spec2, new)
    check(rec and rec.m.a == L(2) and rec.m.b == "x@d1", "a map's link renumbered, its text kept")
end

-- A kept copy moved to the set-aside list past the cap is merged back when
-- its store can take it, and the deletes of set-aside entries keep kept
-- copies (they are not entries that could not be read).
scenarios.pack_store_kept_copy_set_aside_merged = function()
    local now = time()
    local saved, key, restored = ParkedTrip(now)
    local ns = Reload(saved, true)
    local p = TALODDB.store.parked["economy#older"]
    check(p and p.older, "parked after the failed merge")
    TALODDB.errorLog = {}
    -- Past the cap: moved to the set-aside list whole, as KeepCopy does.
    TALODDB.store.parked["economy#older"] = nil
    ns.Store.Quarantine("economy", "economy#older", "kept copy past the cap of 3", ns.Store.Serialize(p), true, true)
    ns.Store.Quarantine("journal", "journal.x", "not a sighting", { bad = true })
    -- The deletes keep it.
    StaticPopupDialogs[ns.POPUP .. "SET_ASIDE_DELETE"].OnAccept()
    local q = TALODDB.store.quarantine
    check(#q == 1 and ns.Store.IsKeptCopy(q[1]), "Delete set-aside entries keeps the kept copy: " .. #q)
    ns.Store.Quarantine("journal", "journal.y", "not a sighting", { bad = true })
    T.slash("data clear")
    check(#q == 1 and ns.Store.IsKeptCopy(q[1]), "/talod data clear keeps the kept copy: " .. #q)
    -- Its store takes it: merged back once, and it leaves the list.
    ns = Reload(saved, false)
    local e = TALODDB.economy[key]
    check(ns.Economy.Count(e) == restored + 2, "merged from the set-aside list: " .. ns.Economy.Count(e) .. " vs " .. restored + 2)
    local left = 0
    for _, x in ipairs(TALODDB.store.quarantine) do if ns.Store.IsKeptCopy(x) then left = left + 1 end end
    check(left == 0, "no kept copy left: " .. left)
    ns = Reload(saved, false)
    check(ns.Economy.Count(TALODDB.economy[key]) == restored + 2, "not merged twice")
end
