-- 0.34.5 frame work: an item's price statistics (Market.BuildStats) pause
-- between looks when built in a background job, and give the same result as
-- a build in one go, also when other builds run while one is paused.
local scenarios, T = ...
local check, boot = T.check, T.boot

-- Every field of a statistics table, compared as numbers / booleans / nil.
local FIELDS = { "base", "medN", "keepExact", "countN", "p", "t", "n", "a", "looks", "usual", "usualBefore", "usualT",
    "usualStale", "usualBeforeT", "usualBeforeStale", "trendBase", "low", "high", "highAll", "over", "overNow",
    "underNow", "roughNow", "few", "prev", "trend", "avgN", "supplyTrend" }

local function differ(a, b)
    if (a == nil) ~= (b == nil) then return "one side nil" end
    if not a then return nil end
    for k in pairs(a) do
        local known = false
        for _, f in ipairs(FIELDS) do if f == k then known = true break end end
        if not known then return "unlisted field " .. tostring(k) end
    end
    for _, f in ipairs(FIELDS) do
        if a[f] ~= b[f] then return f .. " " .. tostring(a[f]) .. " vs " .. tostring(b[f]) end
    end
end

-- Items with every kind of history the statistics read: many looks a day and
-- one a day, browse rows, unknown and thin supply, overpriced and underpriced
-- looks, a lasting rise, looks older than the usual window (stale).
local function fill(ns, count)
    local P = ns.Prices
    local now = time()
    local ids = {}
    local seed = 12345
    local function rnd(n)
        seed = (seed * 1103515245 + 12345) % 2147483648
        return seed % n
    end
    for i = 1, count do
        local id = 900000 + i
        ids[#ids + 1] = id
        local looks = 1 + rnd(31)
        local base = 50 + rnd(5000)
        local oldStart = (i % 7 == 0) and 40 or 0          -- every seventh item only has old looks
        for k = looks, 1, -1 do
            local t = now - oldStart * 86400 - k * (i % 3 == 0 and 3 * 3600 or 86400) - rnd(1800)
            local p = base
            local roll = rnd(10)
            if roll == 0 then p = base * 5 elseif roll == 1 then p = math.max(1, math.floor(base / 4)) end
            if i % 5 == 0 and k < looks / 2 then p = base * 3 end   -- a lasting rise
            local qty = (rnd(4) == 0) and nil or (1 + rnd(200))
            local rough = rnd(6) == 0
            P.Record(id, p, qty, t, 1 + rnd(20), "Test Item " .. i, rough)
        end
    end
    return ids
end

scenarios.market_stats_paused_identical = function()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 40 do MOCK.Tick(0.25) end
    local M, P, D = ns.Market, ns.Prices, ns.Data
    for _ = 1, 400 do if not D.Busy() then break end MOCK.Tick(0.25) end
    local ids = fill(ns, 300)
    -- The reference: each item built in one go, outside any job (nothing pauses).
    local want = {}
    for _, id in ipairs(ids) do want[id] = M.BuildStats(P.Entry(id)) end
    -- A clock that moves at every read: a job's slice ends after a few steps,
    -- so builds pause inside their looks.
    local ms = 0
    debugprofilestop = function() ms = ms + 0.05 return ms end
    local frame = 0
    local step0 = D.Step
    local pausedInside = 0
    D.Step = function()
        local f = frame
        step0()
        if frame ~= f then
            local i = debug.getinfo(2, "S")
            if i and tostring(i.short_src):find("Market.lua", 1, true) then pausedInside = pausedInside + 1 end
        end
    end
    local got, done = {}, false
    D.Background("test:stats", function()
        for _, id in ipairs(ids) do got[id] = M.BuildStats(P.Entry(id)) end
        done = true
    end)
    -- Between frames, builds in the frame (a window's redraw) for other items
    -- and for the item the job may be paused in.
    local frameSide = 0
    for n = 1, 20000 do
        if done then break end
        frame = frame + 1
        MOCK.Tick(0.016)
        local id = ids[(n * 37) % #ids + 1]
        local d = differ(M.BuildStats(P.Entry(id)), want[id])
        check(not d, "a build in the frame while the job is paused, item " .. id .. ": " .. tostring(d))
        frameSide = frameSide + 1
    end
    D.Step = step0
    check(done, "the job ended")
    check(pausedInside >= 10, "the builds paused inside the statistics: " .. pausedInside)
    for _, id in ipairs(ids) do
        local d = differ(got[id], want[id])
        check(not d, "item " .. id .. " built with pauses: " .. tostring(d))
    end
    -- And the memo the windows read gives the same.
    for i = 1, 20 do
        local id = ids[i]
        local d = differ(M.Stats(id), want[id])
        check(not d, "Market.Stats " .. id .. ": " .. tostring(d))
    end
    print(string.format("statistics of %d items: %d pauses inside a build, %d builds in frames between them", #ids,
        pausedInside, frameSide))
    debugprofilestop = nil
end

-- An item's looks are read from the bytes (no string per field): the same
-- columns as the old read by captures and tonumber, for every kind of field.
local function OldColumns(h)
    local T, P, N, A, B, count = {}, {}, {}, {}, {}, 0
    local pos, len = 1, #h
    while pos <= len do
        local first, last, t, p, n, a, _, b = string.find(h, "^([^:,]*):([^:,]*):([^:,]*):([^:,]*):([^:,]*):([^:,]*)", pos)
        if first and (last == len or string.byte(h, last + 1) == 44) then
            t, p = tonumber(t), tonumber(p)
            if t and p then
                count = count + 1
                T[count], P[count], N[count], A[count], B[count] = t, p, tonumber(n), tonumber(a), tonumber(b) ~= nil
            end
            pos = last + 2
        else
            local comma = string.find(h, ",", pos, true)
            if not comma then break end
            pos = comma + 1
        end
    end
    return { t = T, p = P, n = N, a = A, b = B, count = count }
end

scenarios.prices_columns_without_strings = function()
    local ns = boot(11509)
    local Pr = ns.Prices
    local fields = { "", "0", "7", "007", "1762891234", "12.5", "-3", "+4", " 12", "12 ", "1e3", "0x1F", "abc", "1.",
        ".5", "123456789012345", "1234567890123456", "12345678901234567890", "9", "250000" }
    local seed = 99
    local function pick()
        seed = (seed * 1103515245 + 12345) % 2147483648
        return fields[seed % #fields + 1]
    end
    local cases = { "", ",", "1:2:3:4:5:6", "1:2:3:4:5", "1:2:3:4:5:6:7", "1:2:3:4:5:6,,8:9:::1:", "x:y,1:2:3:4:5:6" }
    for _ = 1, 400 do
        local looks = {}
        for k = 1, 1 + seed % 6 do
            looks[k] = table.concat({ pick(), pick(), pick(), pick(), pick(), pick() }, ":")
            seed = (seed * 69069 + 1) % 4294967296
        end
        cases[#cases + 1] = table.concat(looks, ",")
    end
    for _, h in ipairs(cases) do
        local want, got = OldColumns(h), Pr.LookColumns({ h = h })
        local same = want.count == got.count
        for i = 1, want.count do
            if want.t[i] ~= got.t[i] or want.p[i] ~= got.p[i] or want.n[i] ~= got.n[i] or want.a[i] ~= got.a[i]
                or want.b[i] ~= got.b[i] then same = false end
        end
        check(same, "the same columns as tonumber for " .. string.format("%q", h))
    end
end

---------------------------------------------------------------------------
-- Interned strings a warm-up makes (the twin of the allocation cap)
---------------------------------------------------------------------------
-- Every new string Lua interns grows its string table, and when the table is
-- full the next one rehashes every string in the runtime in one go (a frame of
-- several ms on a big save). That rehash is the runtime's, like the
-- collector's; how many strings TALOD's own work makes is ours. Counted, not
-- timed: Lua's string table (tests/run.py STRT: size, nuse) read before and
-- after a login and its warm-up on a saved table, collected first and the
-- collector stopped meanwhile, so every string made is still in nuse; no clock,
-- so every job runs to its end in the same order each time. Capped at the
-- count measured when the cap was set: any rise fails.
local WARM_STRINGS = {
    -- [fixture .. iface] = most new interned strings from the login to the end of the warm-up
    -- (the same count on every run)
    -- 0.35.0 (from 306 / 30,061): the Loot page and the simulator warm up after login: item names and
    -- links for gains and Best in Slot's candidates, the generated loot data's rows split into strings
    -- (instances, bosses, quests, the search index), the simulator's spell and talent keys. The real-sized
    -- save is also in a guild of real size now (434 members, 2,290 settled recruits): the Guild page's
    -- warm-up interns their names and cold records.
    small16001 = 7671, small11509 = 7670,
    -- The Journal item-click fix (0.35.0): the crafted-sources index (memo lootCrafted) is built in the
    -- Loot page's warm-up now, not at the first item click: one more on the large save.
    large16001 = 44859, large11509 = 44858,
}
local function warmStrings(iface, large)
    check(STRT ~= nil, "Lua's string table cannot be read here (tests/run.py string_table): nothing to count")
    if large then MOCK.SetGuild() end
    local ns = boot(iface)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    if large then T.realSized(ns) end
    for _ = 1, 4000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    -- A /reload on that saved table.
    MOCK.FireEvent("PLAYER_LOGOUT")
    MOCK.ClearFrames()
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    debugprofilestop = nil
    ns = boot(iface, { db = TALODDB })
    collectgarbage("collect")
    collectgarbage("stop")
    local _, n0 = STRT()
    MOCK.FireEvent("PLAYER_LOGIN")
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 60 / 0.016 do MOCK.Tick(0.016) end
    for _ = 1, 4000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    local _, n1 = STRT()
    collectgarbage("restart")
    check(not ns.Data.Busy(), "the warm-up finished")
    local made = n1 - n0
    local key = (large and "large" or "small") .. iface
    local cap = WARM_STRINGS[key]
    print(string.format("interned strings made by a login and its warm-up, %s save, %d: %d (cap %s)",
        large and "real-sized" or "small", iface, made, tostring(cap)))
    if os.getenv and os.getenv("TALOD_FRAME_REPORT") and io and io.stderr then
        io.stderr:write(string.format("STRINGS %s %d" .. string.char(10), key, made))
    end
    check(cap ~= nil, "no cap set for " .. key)
    check(made <= cap, string.format("at most %d new interned strings: %d", cap or 0, made))
end
scenarios.frame_warmup_strings_small = function() warmStrings(16001, false) end
scenarios.frame_warmup_strings_small_era = function() warmStrings(11509, false) end
scenarios.frame_warmup_strings_large = function() warmStrings(16001, true) end
scenarios.frame_warmup_strings_large_era = function() warmStrings(11509, true) end
