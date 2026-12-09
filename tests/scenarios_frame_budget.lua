-- The frame budget on big pages (CPU clock): Auction House › Prices with
-- 6,000 items (first open, a sort by each column, a redraw a minute later).
-- In a frame: the work
-- an action does at once, each background job's slice, and the redraw a
-- landing job asks for. The sorted order is the one a single sort gives.
local scenarios, T = ...
local check, boot = T.check, T.boot

local cpuMs = TALOD_CPU_MS or function() return os.clock() * 1000 end
local LIMIT = 4.07          -- the frame rule: 4 ms target, 4.07 accepted

local function noErrors(what)
    local log = TALODDB and TALODDB.errorLog or {}
    check(#log == 0, what .. ": " .. tostring(log[1] and (log[1].message or log[1].stack)))
end

-- Times each coroutine.resume (a job's slice) and what a tick does outside them.
local function meter(D)
    local m = { slice = 0, outside = 0, action = 0, what = "" }
    local resume = coroutine.resume
    local inJob = 0
    coroutine.resume = function(co, ...)
        local a = cpuMs()
        local r = { n = 0 }
        local function keep(...) r.n = select("#", ...) for i = 1, r.n do r[i] = select(i, ...) end end
        keep(resume(co, ...))
        local t = cpuMs() - a
        inJob = inJob + t
        if t > m.slice then m.slice, m.sliceWhat = t, m.label end
        return unpack(r, 1, r.n)
    end
    -- The mock's own frame loop (thousands of frames' OnUpdate) is not the
    -- addon's: an idle tick is taken off.
    local idle = {}
    for i = 1, 30 do local b = cpuMs() MOCK.Tick(0.016) idle[i] = cpuMs() - b end
    table.sort(idle)
    m.idle = idle[15]
    -- The collector's own pauses (a full step over the whole heap, the
    -- client's business) are left out: collected before, stopped meanwhile.
    function m.run(label, fn)
        collectgarbage("collect")
        collectgarbage("stop")
        m.label = label
        inJob = 0
        local a = cpuMs()
        fn()
        local t = cpuMs() - a - inJob
        if t > m.action then m.action, m.what = t, label end
        for _ = 1, 40000 do
            if not D.Busy() and _ > 3 then break end
            inJob = 0
            local b = cpuMs()
            MOCK.Tick(0.016)
            local o = cpuMs() - b - inJob - m.idle
            if o > m.outside then m.outside, m.outsideWhat = o, label end
        end
        collectgarbage("restart")
    end
    function m.restore() coroutine.resume = resume end
    return m
end

local function bestOf(fn)
    local best
    for _ = 1, 3 do
        local r = fn()
        if not best or r.worst < best.worst then best = r end
        if r.ok then break end
    end
    return best
end

-- 6,000 items logged at the Auction House (profession items, then others).
local function priceSave(ns, first)
    local ids = {}
    for _, id in ipairs(first or {}) do ids[#ids + 1] = id end
    local prof = {}
    for id in pairs(ns.ProfessionData.items) do prof[#prof + 1] = id end
    table.sort(prof)
    for _, id in ipairs(prof) do if #ids >= 6000 then break end ids[#ids + 1] = id end
    for i = 1, 6000 do if #ids >= 6000 then break end ids[#ids + 1] = 800000 + i end
    local now = time()
    local seen, unique = {}, 0
    for i, id in ipairs(ids) do
        if not seen[id] then seen[id], unique = true, unique + 1 end
        ns.Prices.Record(id, 100 + i, 3, now - 86400 - i, 2)
        ns.Prices.Record(id, 120 + (i * 7919) % 5000, 3, now - i, 2)
        -- A full scan: every item's ladder.
        ns.Prices.RecordLadder(id, { { 120 + i % 50, 2, "Al" }, { 200, 5, "Bo" } }, false, now - i)
    end
    ns.Data.Changed("prices")
    for _ = 1, 4000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    return unique, ids[1]
end

-- Price column (3), high first: each row's own price in order.
local function priceOrderWrong(ns, list)
    local prev
    for i, it in ipairs(list.items) do
        if it.id then
            local p = ns.Prices.Entry(it.id).p
            if prev and p > prev then return i end
            prev = p
        end
    end
end

scenarios.frame_budget_prices = function()
    debugprofilestop = cpuMs
    local ns = boot(11509)
    -- The daily cleanup (once, a while after login) walks every price on its own: not this page.
    TALODDB.cleanAuto = false
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local D, M = ns.Data, ns.MarketUI
    for _ = 1, 400 do MOCK.Tick(0.016) end
    local unique, ids1 = priceSave(ns)
    local r = bestOf(function()
        local m = meter(D)
        -- A full scan just landed (every price new) and the list is unsorted.
        local list = M.views.prices and M.views.prices.list
        if list then wipe(list.sorts) list.sortVer = list.sortVer + 1 end
        local frame = _G[ns.FRAME .. "MarketWindow"]
        if frame then frame:Hide() end
        ns.Prices.Record(ids1, 99, 1, time(), 1)
        D.Changed("prices")
        m.run("first open", function() M.ShowPage("prices") end)
        list = M.views.prices.list
        for col = 0, 3 do
            m.run("sort by column " .. col, function() list:SortBy("*", col) end)
            m.run("flip column " .. col, function() list:SortBy("*", col) end)
            m.run("unsort column " .. col, function() list:SortBy("*", col) end)
        end
        m.run("sort by price", function() list:SortBy("*", 3) end)
        MOCK.time = MOCK.time + 61
        m.run("redraw a minute later", function() M.Refresh() end)
        -- Browsing with the list sorted: a price seen, the page redrawn.
        m.run("a price seen, sorted", function()
            ns.Prices.Record(ids1, 5000, 1, time(), 1)
            D.Changed("prices")
            M.Refresh()
        end)
        MOCK.time = MOCK.time + 301
        m.run("five minutes later, sorted", function() M.Refresh() end)
        m.run("a sort click after that", function() list:SortBy("*", 2) end)
        m.run("sort by price again", function()
            while not (list.sorts["*"] and list.sorts["*"].col == 3 and not list.sorts["*"].flip) do list:SortBy("*", 3) end
        end)
        -- The page list asks every page for its status every few seconds.
        m.run("page status after a price", function()
            ns.Prices.Record(ids1, 5001, 1, time(), 1)
            D.Changed("prices")
            M.PageStatus()
        end)
        m.restore()
        local rows = 0
        for _, it in ipairs(list.items) do if it.id then rows = rows + 1 end end
        local wrong = priceOrderWrong(ns, list)
        local worst = math.max(m.action, m.slice, m.outside)
        return { ok = worst <= LIMIT and not wrong and rows == unique, worst = worst, m = m, wrong = wrong, rows = rows }
    end)
    debugprofilestop = nil
    local m = r.m
    check(r.rows == unique and unique > 5900, "every item listed: " .. r.rows .. " of " .. unique)
    check(not r.wrong, "sorted by price, high first (row " .. tostring(r.wrong) .. ")")
    check(m.action <= LIMIT, string.format("an action's own frame %.2f ms (%s)", m.action, m.what))
    check(m.slice <= LIMIT, string.format("a background slice %.2f ms (%s)", m.slice, tostring(m.sliceWhat)))
    check(m.outside <= LIMIT, string.format("a frame's work outside the jobs %.2f ms (%s)", m.outside, tostring(m.outsideWhat)))
    noErrors("prices")
end

scenarios.frame_budget_gear_first_open = function()
    debugprofilestop = cpuMs
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local D = ns.Data
    local now = time()
    local c = ns.Gear.Char()
    local link = "|cffffffff|Hitem:2589::::::::|h[Linen Cloth]|h|r"
    -- A full save: the caps (500 snapshots, 1000 ledger entries, 1000 items).
    c.ledger, c.acquired, c.snapshots = {}, {}, c.snapshots or {}
    for i = 1, 1000 do
        c.ledger[i] = { t = now - (1000 - i) * 60, kind = "equip", level = 20, changes = { { slot = 1, new = link } }, delta = { 1 } }
        c.acquired[i] = { t = now - i, link = link }
    end
    for i = #c.snapshots + 1, 500 do
        c.snapshots[i] = { t = now - (500 - i) * 600, items = { [1] = link }, stats = { sta = 3, armor = 5 }, reason = "equip", level = 20 }
    end
    D.Changed("gear")
    -- After login: the warm-up has run; then the gear data changes (below).
    for _ = 1, 4000 do if not D.Busy() then break end MOCK.Tick(0.016) end
    local r = bestOf(function()
        local m = meter(D)
        local win = _G[ns.FRAME .. "CharacterWindow"]
        if win then win:Hide() end
        -- A new snapshot since it was last open: its lists are read again.
        D.Changed("gear")
        m.run("gear first open", function() ns.GearUI.Show("gear") end)
        for _, view in ipairs({ "ledger", "sources", "progress", "gear" }) do
            m.run("gear " .. view, function() ns.GearUI.Show(view) end)
        end
        m.restore()
        local worst = math.max(m.action, m.slice, m.outside)
        return { ok = worst <= LIMIT, worst = worst, m = m }
    end)
    debugprofilestop = nil
    local m = r.m
    check(#ns.GearUI.views.gear.snaps.items >= 500, "every snapshot listed")
    check(m.action <= LIMIT, string.format("an action's own frame %.2f ms (%s)", m.action, m.what))
    check(m.slice <= LIMIT, string.format("a background slice %.2f ms (%s)", m.slice, tostring(m.sliceWhat)))
    check(m.outside <= LIMIT, string.format("a frame's work outside the jobs %.2f ms (%s)", m.outside, tostring(m.outsideWhat)))
    noErrors("gear")
end
