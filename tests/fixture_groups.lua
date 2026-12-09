-- A big groups history for frame tests: as many closed groups, loot lines per
-- group and distinct items as a large real save holds, with made-up names and
-- texts only. Deterministic (its own generator, no math.random), so every run
-- and both clients see the same data.
--
-- Usage (from a scenario file):
--   local Fixture = assert(loadfile(dir .. "/fixture_groups.lua"))()
--   local info = Fixture.Fill(ns, { open = 40 })
-- Fills ns.Groups.Store() with the closed groups (and, with opts.open, an open
-- party holding that many loot lines). Returns { ids = item ids by how often
-- they were looted (most first), sessions = n, loot = n }.

local Fixture = {}

-- The shape only: loot lines per closed group (75 groups, 2800 lines), how
-- many items were looted how many times (526 items; the last bucket holds
-- the rest), chat lines and timeline events in all.
Fixture.LOOT_PER_GROUP = { 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 3, 3, 3, 3, 3, 3, 3, 4, 4, 4, 4, 4, 4, 5, 6,
    6, 7, 7, 8, 8, 9, 9, 9, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, 14, 15, 17, 22, 23, 26, 28, 30, 31, 32, 45, 52,
    59, 63, 63, 64, 72, 75, 80, 89, 106, 144, 146, 154, 178, 193, 216, 234, 290 }
Fixture.TIMES_LOOTED = { { 1, 251 }, { 2, 101 }, { 3, 39 }, { 4, 25 }, { 5, 13 }, { 6, 14 }, { 7, 10 }, { 8, 7 },
    { 9, 11 }, { 10, 7 }, { 11, 5 }, { 12, 7 }, { 13, 3 }, { 14, 3 }, { 16, 1 }, { 17, 3 }, { 19, 2 }, { 20, 2 },
    { 21, 2 }, { 27, 1 }, { 28, 3 }, { 29, 2 }, { "rest", 14 } }
Fixture.CHAT_LINES = 1682
Fixture.EVENTS = 354
Fixture.MULTIPLE = 0.13      -- share of lines with a count above 1

-- Park-Miller, seeded: the same sequence everywhere.
local function Rng(seed)
    local x = seed % 2147483647
    if x <= 0 then x = x + 2147483646 end
    return function(n)
        x = (x * 16807) % 2147483647
        return n and (x % n) + 1 or x / 2147483647
    end
end

local SYL = { "ar", "bel", "cor", "dun", "el", "fen", "gar", "hol", "isk", "jor", "kel", "lun", "mor", "nim",
    "or", "pel", "quor", "ras", "sel", "tam", "ul", "vor", "wen", "yar", "zel" }
local function Name(rng)
    local a = SYL[rng(#SYL)] .. SYL[rng(#SYL)]
    local b = SYL[rng(#SYL)] .. SYL[rng(#SYL)] .. SYL[rng(#SYL)]
    return a:sub(1, 1):upper() .. a:sub(2) .. " " .. b:sub(1, 1):upper() .. b:sub(2) .. "-Fixrealm"
end

local QUALITY = { "ff1eff00", "ff0070dd", "ffa335ee" }
local function Link(id, rng)
    return "|c" .. QUALITY[rng(#QUALITY)] .. "|Hitem:" .. id .. "::::::::60:::::::|h[Fixture Item " .. id .. "]|h|r"
end

-- Item ids from the addon's own loot data (so an item pane opens on them),
-- in a fixed order.
local function ItemIds(ns, want)
    local idx = ns.Loot.SearchIndex()
    local ids, seen = {}, {}
    for i = 1, idx.n do
        local id = idx.id[i]
        if idx.kind[i] == "item" and not seen[id] then seen[id] = true ids[#ids + 1] = id end
    end
    table.sort(ids)
    local out, rng = {}, Rng(526)
    -- Spread over the whole range, not the first few hundred ids.
    local step = math.max(1, math.floor(#ids / want))
    for i = 1, want do out[i] = ids[((i - 1) * step + rng(step) - 1) % #ids + 1] end
    return out
end

local function Pack(ns, ...)
    local n = select("#", ...)
    return ns.Store.PackList({ ... }, n, "|")
end

function Fixture.Fill(ns, opts)
    opts = opts or {}
    local G = ns.Groups
    local d = G.Store()
    local rng = Rng(opts.seed or 16001)
    local total = 0
    for _, n in ipairs(Fixture.LOOT_PER_GROUP) do total = total + n end
    -- The items, each as often as the shape says; the rest go to the last bucket.
    local kinds, fixed = 0, 0
    for _, b in ipairs(Fixture.TIMES_LOOTED) do
        kinds = kinds + b[2]
        if b[1] ~= "rest" then fixed = fixed + b[1] * b[2] end
    end
    local ids = ItemIds(ns, kinds)
    local pool, byCount, k = {}, {}, 0
    for _, b in ipairs(Fixture.TIMES_LOOTED) do
        for j = 1, b[2] do
            k = k + 1
            local times = b[1]
            if times == "rest" then
                local left = total - fixed
                times = math.floor(left / b[2]) + ((j <= left % b[2]) and 1 or 0)
            end
            byCount[#byCount + 1] = { id = ids[k], n = times }
            for _ = 1, times do pool[#pool + 1] = ids[k] end
        end
    end
    -- Shuffled (Fisher-Yates on the fixed sequence).
    for i = #pool, 2, -1 do
        local j = rng(i)
        pool[i], pool[j] = pool[j], pool[i]
    end
    -- Groups in a shuffled order of sizes, oldest first, a few hours apart.
    local sizes = {}
    for i, n in ipairs(Fixture.LOOT_PER_GROUP) do sizes[i] = n end
    for i = #sizes, 2, -1 do
        local j = rng(i)
        sizes[i], sizes[j] = sizes[j], sizes[i]
    end
    local now = time()
    local start = now - #sizes * 6 * 3600
    local next, chatLeft, evLeft = 1, Fixture.CHAT_LINES, Fixture.EVENTS
    d.list = {}
    for g, n in ipairs(sizes) do
        d.n = (d.n or 0) + 1
        local t0 = start + (g - 1) * 6 * 3600
        local secs = 600 + n * 40 + rng(1800)
        local members, keys = {}, {}
        for m = 1, 1 + rng(4) do
            local key = Name(rng)
            keys[#keys + 1] = key
            members[#members + 1] = G.PackMember({ key = key, cls = "WARRIOR", race = "Human", lvl0 = 58, lvl = 60,
                join = t0, left = t0 + secs, secs = secs })
        end
        local loot = {}
        for i = 1, n do
            local count = rng() < Fixture.MULTIPLE and (1 + rng(4)) or 1
            loot[i] = Pack(ns, t0 + math.floor(i * secs / (n + 1)), keys[rng(#keys)], Link(pool[next], rng), count)
            next = next + 1
        end
        local chat = {}
        local groupsLeft = #sizes - g + 1
        local c = g == #sizes and chatLeft or math.min(chatLeft, math.floor(chatLeft / groupsLeft * (rng() * 2)))
        for i = 1, c do chat[i] = Pack(ns, t0 + i, keys[rng(#keys)], "p", "fixture line " .. i) end
        chatLeft = chatLeft - c
        local ev = {}
        local e = g == #sizes and evLeft or math.min(evLeft, math.floor(evLeft / groupsLeft * (rng() * 2)))
        for i = 1, e do ev[i] = Pack(ns, t0 + i * 30, "join", keys[rng(#keys)]) end
        evLeft = evLeft - e
        local names = {}
        for _, key in ipairs(keys) do names[#names + 1] = G.Short(key) end
        table.sort(names)
        d.list[g] = { id = d.n, c = ns.Store.Me(), kind = g % 40 == 0 and "raid" or "party", start = t0, last = t0 + secs,
            stop = t0 + secs, size = #keys + 1, m = members, packed = true, names = table.concat(names, " "),
            zones = { ["Fixture Vale"] = secs }, zl = { "Fixture Vale" }, deaths = 0,
            loot = n > 0 and loot or nil, chat = c > 0 and chat or nil, ev = e > 0 and ev or nil }
    end
    -- An open party (in the group now), with loot lines of its own.
    if opts.open then
        d.n = d.n + 1
        local key = Name(rng)
        local s = { id = d.n, c = ns.Store.Me(), kind = "party", start = now - 1800, last = now, size = 2, m = {},
            zones = {}, zl = {}, ev = {}, chat = {}, loot = {}, deaths = 0 }
        for i = 1, opts.open do
            s.loot[i] = Pack(ns, now - 1800 + i, key, Link(ids[rng(#ids)], rng), 1)
        end
        d.cur = s
    end
    table.sort(byCount, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.id < b.id end)
    local top = {}
    for i, e in ipairs(byCount) do top[i] = e.id end
    ns.Data.Changed("groups")
    return { ids = top, sessions = #d.list, loot = total, kinds = kinds }
end

return Fixture
