-- A save of a large real save's size and shape, for the frame and allocation
-- gates: as many entries per store as a long-played account holds, with
-- made-up names, texts and values only. Deterministic (its own generator, no
-- math.random, no clock reads), so every run and both clients get the same
-- bytes.
--
-- Usage (from a scenario file, after boot):
--   local Save = assert(loadfile(dir .. "/fixture_save.lua"))()
--   local info = Save.Fill(ns)
-- Writes the stores the way the addon keeps them (packed where the addon packs:
-- economy and gear through their own packers, guild events and settled recruits
-- through Guild's), then tells Data each source changed. Returns the counts.
--
-- Sizes (Save.SIZE) are counts and distributions read from a large save, never
-- its contents. lootSeen is not in that save (it is new in 0.35.0): its sizes
-- are chosen to match the groups history (a long-played level 60).

local Save = {}

Save.SIZE = {
    prices = 5863,          -- items with a price; 141 of them with no earlier look
    priceNoHistory = 141,
    pricedLoot = 879,       -- of them, items in the addon's loot data (the rest: trade goods and the like)
    -- looks per item (quantiles of the earlier-look counts, 0..30)
    looks = { { 0.25, 6 }, { 0.50, 11 }, { 0.75, 18 }, { 0.90, 25 }, { 1.00, 30 } },
    ladders = 5862,
    tiers = { { 0.25, 1 }, { 0.50, 3 }, { 0.75, 6 }, { 0.90, 12 }, { 1.00, 30 } },
    ladderMore = 94,
    economy = 3033,         -- entries (2958 packed after login + the live ones)
    econLive = 75,          -- of them, still tables in the save (a session's newest; packed by the job after login)
    auctions = 150,         -- Economy's auction listings
    econDays = 8,
    snapshots = 282, ledger = 281, acquired = 560, gearSeen = 1219,
    -- still tables in the save (the rest packed): a session's newest, packed by the job after login
    gearLive = { snapshots = 11, ledger = 21, acquired = 20 },
    gearLinks = 1150,       -- distinct item links in the gear log (its dictionary held 1199)
    econLinks = 1200,       -- and in the economy log (1224)
    recruits = 1589,        -- live recruit records
    cold = 2290,            -- settled ones (packed to cold strings: a real save's cold index)
    members = 434, guildEvents = 1563, guildLog = 616,
    lootKills = 1000, lootItems = 1500,
    wishes = 300,
}

-- Park-Miller, seeded: the same sequence everywhere.
local function Rng(seed)
    local x = seed % 2147483647
    if x <= 0 then x = x + 2147483646 end
    return function(n)
        x = (x * 16807) % 2147483647
        return n and (x % n) + 1 or x / 2147483647
    end
end

-- A value from quantiles { { q, v } }: linear between the points, from 1.
local function FromQuantiles(rng, qs, low)
    local u = rng()
    local q0, v0 = 0, low or 1
    for _, p in ipairs(qs) do
        if u <= p[1] then
            local f = (u - q0) / math.max(1e-9, p[1] - q0)
            return math.max(low or 1, math.floor(v0 + f * (p[2] - v0) + 0.5))
        end
        q0, v0 = p[1], p[2]
    end
    return qs[#qs][2]
end

local SYL = { "ar", "bel", "cor", "dun", "el", "fen", "gar", "hol", "isk", "jor", "kel", "lun", "mor", "nim",
    "or", "pel", "quor", "ras", "sel", "tam", "ul", "vor", "wen", "yar", "zel" }
local function Word(rng, n)
    local w = ""
    for _ = 1, n do w = w .. SYL[rng(#SYL)] end
    return w:sub(1, 1):upper() .. w:sub(2)
end
local function Person(rng) return Word(rng, 2) .. "-Fixrealm" end

local QUALITY = { "ffffffff", "ff1eff00", "ff0070dd", "ffa335ee" }
local function Link(id, rng)
    return "|c" .. QUALITY[id % #QUALITY + 1] .. "|Hitem:" .. id .. "::::::::60:::::::|h[Fixture Item " .. id .. "]|h|r"
end

-- Item ids from the addon's own loot data (an item pane opens on them), in a
-- fixed order.
local function ItemIds(ns)
    local idx = ns.Loot.SearchIndex()
    local ids, seen = {}, {}
    for i = 1, idx.n do
        local id = idx.id[i]
        if idx.kind[i] == "item" and not seen[id] then seen[id] = true ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
end

-- The priced items: pricedLoot of the loot items, spread over them, then ids no
-- data knows (as many as the rest).
local function PricedIds(loot)
    local S = Save.SIZE
    local out = {}
    local step = #loot / S.pricedLoot
    for i = 1, S.pricedLoot do out[i] = loot[math.floor((i - 1) * step) + 1] end
    local extra = 190000
    while #out < S.prices do extra = extra + 1 out[#out + 1] = extra end
    return out
end

-- Creature ids from the loot data (bosses, rares, mobs), in a fixed order.
local function CreatureIds(ns)
    local D = ns.LOOT_DATA or {}
    local out, seen = {}, {}
    for _, part in ipairs({ "boss", "rare", "mob" }) do
        local keys = {}
        for k in pairs(D[part] or {}) do keys[#keys + 1] = k end
        table.sort(keys)
        for _, k in ipairs(keys) do
            for cid in tostring(D[part][k]):gmatch("r?(%d+)") do
                cid = tonumber(cid)
                if cid and not seen[cid] then seen[cid] = true out[#out + 1] = cid end
            end
        end
    end
    return out
end

local DAY = 86400

local function Prices(ns, rng, now, loot)
    local S = Save.SIZE
    local ids = PricedIds(loot)
    local key = ns.Prices.RealmKey()
    local all = ns.DB().prices
    all[key] = all[key] or {}
    local realm = all[key]
    local me = ns.Store.Me()
    for i = 1, S.prices do
        local id = ids[i]
        local base = 100 + rng(200000)
        local looks = i <= S.priceNoHistory and 0 or FromQuantiles(rng, S.looks)
        local h, d
        if looks > 0 then
            local parts = {}
            local t = now - 6 * DAY + rng(3600)
            for k = 1, looks do
                t = t + math.floor(5 * DAY / (looks + 1)) + rng(600)
                local p = math.max(1, math.floor(base * (0.7 + rng() * 0.6)))
                local n = rng(40)
                parts[k] = t .. ":" .. p .. ":" .. n .. ":" .. math.max(1, math.floor(n / (1 + rng(3)))) .. ":" .. (me or "") .. ":"
            end
            h = table.concat(parts, ",")
            local days, first = {}, ns.Prices.DayKey(now - 6 * DAY)
            for k = 0, math.min(5, looks) do
                local lo = math.floor(base * (0.7 + rng() * 0.2))
                days[#days + 1] = (first + k) .. ":" .. lo .. ":" .. (lo + rng(base)) .. ":" .. rng(60)
            end
            d = table.concat(days, ",")
        end
        realm[id] = { p = base, t = now - rng(DAY), n = rng(60), a = rng(20), c = me, scan = now - DAY,
            name = rng() < 0.8 and ("Fixture Item " .. id) or nil, h = h, d = d }
    end
    -- Ladders: every buyout of an item at its last full look.
    local lall = ns.DB().ladders
    lall[key] = lall[key] or {}
    local ladders = lall[key]
    for i = 1, S.ladders do
        local id = ids[i]
        local tiers = FromQuantiles(rng, S.tiers)
        local parts, p = {}, realm[id].p
        for k = 1, tiers do
            parts[k] = p .. ":" .. rng(20)
            p = p + rng(math.max(2, math.floor(p / 10)))
        end
        ladders[id] = { l = table.concat(parts, ","), t = now - DAY, a = tiers + rng(5), c = me,
            more = i % math.floor(S.ladders / S.ladderMore) == 0 and rng(40) or nil }
    end
end

local KINDS = { "auction", "auction", "auction", "other", "other", "vendor", "vendor", "loot", "quest", "training",
    "repair", "flight", "mail" }

local function Economy(ns, rng, now, ids, live)
    local S = Save.SIZE
    local c = ns.Economy.Char()
    local pool = {}
    for i = 1, S.econLinks do pool[i] = ids[(i * 5) % #ids + 1] end
    local log = {}
    local zones = { "Fixture Vale", "Fixture Hollow", "Fixture Reach", "Fixture Spire" }
    for i = 1, S.economy do
        local kind = KINDS[rng(#KINDS)]
        local e = { t = now - 30 * DAY + i * 800 + rng(300), kind = kind, amount = rng(40000) - 15000,
            zone = zones[rng(#zones)], level = 60 }
        if kind == "vendor" or kind == "loot" or kind == "mail" then
            e.gained = { { Link(pool[rng(#pool)], rng), rng(5) } }
            if kind == "vendor" then e.detail = Word(rng, 2) .. " " .. Word(rng, 2) end
        elseif kind == "auction" then
            e.sub = rng(2) == 1 and "sold" or "posted"
            e.listing = i
            e.detail = "Fixture auction " .. i
        elseif kind == "quest" then
            e.detail = "Fixture quest " .. rng(400)
        end
        log[i] = e
    end
    -- Older first, then whatever the login already wrote.
    for _, e in ipairs(c.log) do log[#log + 1] = e end
    c.log = log
    c.days = c.days or {}
    for k = 1, S.econDays do
        c.days[date("%Y-%m-%d", now - k * DAY)] = { inc = rng(90000), exp = rng(50000), by = { loot = rng(5000) }, money = rng(900000) }
    end
    c.auctions = c.auctions or {}
    for i = 1, S.auctions do
        local id = ids[rng(#ids)]
        c.auctions[#c.auctions + 1] = { id = i, t = now - 10 * DAY + i * 3000, name = "Fixture Item " .. id, count = rng(20),
            buyout = rng(90000), deposit = rng(500), duration = 24, status = rng(3) == 1 and "sold" or "ended",
            ended = now - 9 * DAY + i * 3000, closedAt = now - 9 * DAY + i * 3000, received = rng(80000), profit = rng(20000) }
    end
    -- opts.live (a save as a session leaves it): the newest econLive entries stay tables; else
    -- everything the packer packs is packed.
    local tail = {}
    if live then
        local extra = S.econLive - ns.Economy.LIVE_KEEP
        for i = #c.log - extra + 1, #c.log do tail[#tail + 1] = c.log[i] end
        for _ = 1, extra do c.log[#c.log] = nil end
    end
    ns.Economy.PackChar(c)
    for _, e in ipairs(tail) do c.log[#c.log + 1] = e end
end

local SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17 }

local function Gear(ns, rng, now, all, live)
    local S = Save.SIZE
    local g = ns.Gear.Char()
    -- The links come from a pool of the log's size (a dictionary past Gear's look size would be compacted).
    local ids = {}
    for i = 1, S.gearLinks do ids[i] = all[(i * 11) % #all + 1] end
    local function Items()
        local items = {}
        for _, slot in ipairs(SLOTS) do items[slot] = Link(ids[rng(#ids)], rng) end
        return items
    end
    local function Stats()
        return { str = 100 + rng(200), agi = 50 + rng(150), sta = 120 + rng(200), armor = 2000 + rng(4000), hp = 3000 + rng(3000),
            dodge = rng(900) / 100, crit = rng(1500) / 100, speed = 2 + rng(18) / 10, dps = 40 + rng(400) / 10 }
    end
    local snaps, ledger, acquired = {}, {}, {}
    for i = 1, S.snapshots do
        snaps[i] = { t = now - 60 * DAY + i * 1800, level = math.min(60, 40 + math.floor(i / 14)), zone = "Fixture Vale",
            items = Items(), stats = Stats(), reason = i == 1 and "first" or "equip", talents = "31/5/15#1", passives = "p1",
            form = "none", weapon = "none" }
    end
    for i = 1, S.ledger do
        local slot = SLOTS[rng(#SLOTS)]
        ledger[i] = { kind = rng(8) == 1 and "level" or "gear", t = now - 60 * DAY + i * 1800 + 60, level = 60, zone = "Fixture Vale",
            snapTime = now - 60 * DAY + i * 1800, changes = { { slot = slot, old = Link(ids[rng(#ids)], rng), new = Link(ids[rng(#ids)], rng),
            src = { kind = "loot", detail = Word(rng, 3), zone = "Fixture Vale", level = 60, t = now - 60 * DAY + i * 1800 - 120 } } },
            delta = { sta = rng(10), armor = rng(60) }, itemDelta = { ITEM_MOD_STAMINA_SHORT = rng(10) } }
    end
    for i = 1, S.acquired do
        acquired[i] = { t = now - 60 * DAY + i * 900, link = Link(ids[rng(#ids)], rng), kind = rng(3) == 1 and "vendor" or "loot",
            detail = Word(rng, 3), zone = "Fixture Vale", level = 60, cost = rng(3) == 1 and rng(9000) or nil }
    end
    for _, s in ipairs(g.snapshots) do snaps[#snaps + 1] = s end
    for _, e in ipairs(g.ledger) do ledger[#ledger + 1] = e end
    for _, a in ipairs(g.acquired) do acquired[#acquired + 1] = a end
    g.snapshots, g.ledger, g.acquired = snaps, ledger, acquired
    for i = 1, S.gearSeen do g.seen[all[(i * 7) % #all + 1]] = true end
    -- opts.live: each list keeps gearLive of its newest as tables (the packer keeps fewer).
    local tails = {}
    if live then
        for name, keep in pairs(S.gearLive) do
            local list, tail = g[name], {}
            local extra = keep - ns.Gear.SPECS[name].keep
            for i = #list - extra + 1, #list do tail[#tail + 1] = list[i] end
            for _ = 1, extra do list[#list] = nil end
            tails[name] = tail
        end
    end
    ns.Gear.PackChar(g)
    for name, tail in pairs(tails) do
        for _, e in ipairs(tail) do g[name][#g[name] + 1] = e end
    end
end

-- The player's own guild (rank 1 of a real guild's size: its roster in the mock, so the Guild
-- page's warm-up has a roster and a cold index to walk): recruits, settled ones packed cold,
-- members, events, log.
local function Guild(ns, rng, now)
    local S = Save.SIZE
    local G = ns.Guild
    local root = ns.DB().guild
    root.guilds = root.guilds or {}
    MOCK.SetGuild({ name = "Fixture Guild", rankName = "Officer", rankIndex = 1 })
    MOCK.FixtureRoster(S.members)
    local g = { members = {}, log = {}, recruits = {}, cold = {}, dict = {}, rules = {}, ranks = { "Leader", "Officer",
        "Veteran", "Member", "Recruit" }, namesV = 2, chatV = 2, events = {}, sentSince = now - 90 * DAY }
    root.guilds[G.Key() or "Fixture Guild-Mockrealm"] = g
    local me = "Tester-Fixrealm"
    local classes = { "WARRIOR", "MAGE", "PRIEST", "ROGUE", "HUNTER", "DRUID", "WARLOCK", "PALADIN" }
    local function Recruit(t, status)
        return { status = status, t = t, invited = t, by = me, level = 1 + rng(59), classFile = classes[rng(#classes)],
            name = Word(rng, 2), race = "Human", zone = "Fixture Vale", src = "plate", first = t - 60, seq = rng(9000),
            whisper = "Fixture opener " .. rng(4), echo = "Fixture opener " .. rng(4), echoT = t, chat = {} }
    end
    -- Settled ones (older than Guild's cold age): packed by Guild itself below.
    for i = 1, S.cold do g.recruits[Person(rng) .. i] = Recruit(now - 40 * DAY + i * 60, "asked") end
    G.PackAll(g, now)
    for i = 1, S.recruits do
        local status = (i % 30 == 0 and "joined") or (i % 27 == 0 and "notfound") or (i % 59 == 0 and "skipped") or "asked"
        g.recruits[Person(rng) .. "x" .. i] = Recruit(now - DAY + i * 20, status)
    end
    for i = 1, S.members do
        g.members["Member" .. i .. "-Mockrealm"] = { classFile = classes[rng(#classes)], lastOnline = now - rng(30 * DAY), level = 1 + rng(59),
            note = "", online = rng(10) == 1, rank = rng(5) - 1, rankName = g.ranks[rng(5)], since = now - rng(200 * DAY), zone = "Fixture Vale" }
    end
    for i = 1, S.guildEvents do
        g.events[i] = G.PackEvent({ t = now - 90 * DAY + i * 4000, k = rng(3) == 1 and "join" or "invite", a = Person(rng), b = Person(rng), rank = rng(5) })
    end
    for i = 1, S.guildLog do
        g.log[i] = { t = now - 90 * DAY + i * 9000, k = rng(4) == 1 and "rank" or "join", n = Person(rng), c = 1, to = rng(5), from = rng(2) == 1 and rng(5) or nil }
    end
end

-- Drops you saw: kills per creature and items per creature (Loot's packed records).
local function LootSeen(ns, rng, now, ids)
    local S = Save.SIZE
    local PackList = ns.Store.PackList
    local d = ns.DB().lootSeen
    if type(d) ~= "table" then d = {} ns.DB().lootSeen = d end
    d.kills, d.items = d.kills or {}, d.items or {}
    local cids = CreatureIds(ns)
    local me = ns.Store.Me()
    local used, have = {}, {}
    for i = 1, math.min(S.lootKills, #cids) do
        local cid = cids[(i * 13) % #cids + 1]
        if not have[cid] then
            used[#used + 1] = cid
            have[cid] = true
            local first = now - 50 * DAY + rng(20 * DAY)
            d.kills[cid] = PackList({ rng(30), first, first + rng(25 * DAY), me }, 4, "|")
        end
    end
    for i = 1, S.lootItems do
        local id = ids[(i * 3) % #ids + 1]
        local parts = {}
        for k = 1, 1 + rng(3) do parts[k] = used[rng(#used)] .. ":" .. rng(6) end
        table.sort(parts)
        d.items[id] = PackList({ table.concat(parts, ","), me }, 2, "|")
    end
end

-- Everything above, then the groups history (tests/fixture_groups.lua) and the
-- wishes. dir: the folder holding fixture_groups.lua.
function Save.Fill(ns, dir, opts)
    opts = opts or {}
    local rng = Rng(opts.seed or 60001)
    local now = time()
    local ids = ItemIds(ns)
    Prices(ns, rng, now, ids)
    Economy(ns, rng, now, ids, opts.live)
    Gear(ns, rng, now, ids, opts.live)
    Guild(ns, rng, now)
    LootSeen(ns, rng, now, ids)
    local groups = assert(loadfile(dir .. "/fixture_groups.lua"))().Fill(ns, { seed = opts.seed or 60001 })
    -- Cleaned today, as a played save is (cleanLast): the daily cleanup is not what these gates time.
    ns.DB().cleanLast = now
    for _, src in ipairs({ "prices", "economy", "gear", "guild", "lootSeen", "groups" }) do ns.Data.Changed(src) end
    return { prices = Save.SIZE.prices, groups = groups }
end

return Save
