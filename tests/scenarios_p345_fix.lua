-- 0.34.5 gate fixes: the market's turnover reads its own columns (not a
-- global another addon may set), the login warm-up gives every look parse a
-- scratch table, the warm-up and every page hold up with each pause point
-- yielding (Data.TEST_YIELD), and a window whose build failed is built again.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function looks(ns, count)
    local P = ns.Prices
    local now = time()
    local ids = {}
    for i = 1, count do
        local id = 910000 + i
        ids[i] = id
        for k = 12, 1, -1 do
            P.Record(id, 100 + (i * 37 + k * 13) % 900, 1 + (i + k) % 15, now - k * 5 * 3600 - i, 2, "Item " .. id)
        end
    end
    return ids
end

-- Market.MoveKey and Market.Demand read the looks as columns. Another addon
-- leaving a global `cols` (here a string) must not reach them.
scenarios.market_turnover_own_columns = function()
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local M = ns.Market
    local ids = looks(ns, 40)
    local fresh, calls = 0, 0
    local LookColumns = ns.Prices.LookColumns
    ns.Prices.LookColumns = function(e, into)
        calls = calls + 1
        if into == nil then fresh = fresh + 1 end
        return LookColumns(e, into)
    end
    local before = {}
    for _, id in ipairs(ids) do before[id] = { M.MoveKey(id), M.Demand(id) } end
    rawset(_G, "cols", "left by another addon")
    local ok, err = pcall(function()
        for _, id in ipairs(ids) do
            local key = M.MoveKey(id)
            local demand = M.Demand(id)
            check(key == before[id][1] and demand == before[id][2], "same verdict with a global `cols` about: " .. id)
        end
    end)
    rawset(_G, "cols", nil)
    ns.Prices.LookColumns = LookColumns
    check(ok, "a global `cols` breaks the market's turnover: " .. tostring(err))
    check(calls > 0, "the turnover read the looks: " .. calls)
    check(fresh == 0, "every look parse had a scratch table: " .. fresh .. " of " .. calls .. " made fresh tables")
end

-- The login warm-up on a real-sized save: every look parse gets a scratch
-- table (0.34.5 before the fix: two in three made fresh ones, ~24 MB on the
-- real save), and what it allocates is reported (TALOD_FRAME_REPORT).
local function warmAlloc(iface)
    local ns = boot(iface)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    T.realSized(ns)
    for _ = 1, 4000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    MOCK.FireEvent("PLAYER_LOGOUT")
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    debugprofilestop = nil
    ns = boot(iface, { db = TALODDB })
    local fresh, calls = 0, 0
    local LookColumns = ns.Prices.LookColumns
    ns.Prices.LookColumns = function(e, into)
        calls = calls + 1
        if into == nil then fresh = fresh + 1 end
        return LookColumns(e, into)
    end
    collectgarbage("collect")
    collectgarbage("stop")
    local kb0 = collectgarbage("count")
    MOCK.FireEvent("PLAYER_LOGIN")
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 60 / 0.016 do MOCK.Tick(0.016) end
    for _ = 1, 4000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    local kb = collectgarbage("count") - kb0
    collectgarbage("restart")
    ns.Prices.LookColumns = LookColumns
    check(not ns.Data.Busy(), "the warm-up finished")
    print(string.format("login warm-up, real-sized save, %d: %.0f KB allocated, %d look parses, %d without scratch",
        iface, kb, calls, fresh))
    if os.getenv and os.getenv("TALOD_FRAME_REPORT") and io and io.stderr then
        io.stderr:write(string.format("WARMALLOC %d %.0f %d %d" .. string.char(10), iface, kb, calls, fresh))
    end
    check(fresh == 0, "every look parse in the warm-up had a scratch table: " .. fresh .. " of " .. calls)
end
scenarios.warmup_look_scratch = function() warmAlloc(16001) end
scenarios.warmup_look_scratch_era = function() warmAlloc(11509) end

-- Data.TEST_YIELD: every pause point yields and the job goes on at once, so a
-- pause reached through pcall / a metamethod / a C call fails here as it
-- would on a slow frame. The login warm-up, then every page, tab and view.
scenarios.warmup_test_yield = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    ns.Data.TEST_YIELD = true
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    T.realSized(ns)
    looks(ns, 30)
    for _ = 1, 60 / 0.016 do MOCK.Tick(0.016) end
    for _ = 1, 8000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    check(not ns.Data.Busy(), "the warm-up finished with every step yielding")
    for _, page in ipairs(ns.Nav.PAGES) do
        ns.Nav.Go(page.key)
        for _ = 1, 4 do MOCK.Tick(0.016) end
        for _, tab in ipairs(page.tabs or {}) do
            ns.Nav.Go(page.key, tab.key)
            for _ = 1, 4 do MOCK.Tick(0.016) end
            for _, view in ipairs(tab.views or {}) do
                ns.Nav.Go(page.key, tab.key, view)
                for _ = 1, 4 do MOCK.Tick(0.016) end
            end
        end
    end
    for _ = 1, 8000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    ns.Data.TEST_YIELD = nil
    local log = TALODDB.errorLog or {}
    check(#log == 0, "no error with every step yielding: " .. tostring(log[1] and log[1].message))
end

-- Every window built after login pauses before each of its views
-- (Data.Step(Data.VIEW_MS)): the pauses counted per file over a login. A
-- removed pause point (one view built straight after another) fails here; the
-- mock's views are too light for a frame test to see it.
local VIEW_PAUSES = { ["GearUI.lua"] = 9, ["EconomyUI.lua"] = 3, ["MarketUI.lua"] = 8, ["GuildUI.lua"] = 11 }
scenarios.prebuild_view_pauses = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    local D = ns.Data
    local Step, seen = D.Step, {}
    D.Step = function(expect, ...)
        if expect == D.VIEW_MS and D.InJob() then
            local i = debug.getinfo(2, "S")
            local file = i and tostring(i.short_src):match("[^/\]+$")
            if file then seen[file] = (seen[file] or 0) + 1 end
        end
        return Step(expect, ...)
    end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 8000 do if not D.Busy() then break end MOCK.Tick(0.016) end
    D.Step = Step
    check(not D.Busy(), "the warm-up finished")
    local parts = {}
    for file in pairs(VIEW_PAUSES) do parts[#parts + 1] = file .. " " .. (seen[file] or 0) end
    table.sort(parts)
    print("view pauses in the windows built after login: " .. table.concat(parts, ", "))
    for file, want in pairs(VIEW_PAUSES) do
        check((seen[file] or 0) >= want, string.format("%s pauses before each view: %d (at least %d)", file, seen[file] or 0, want))
    end
end
