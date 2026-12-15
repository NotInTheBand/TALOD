-- Loot item pane, "In your groups" (the 0.34.4 index, on the rebuilt pane): on a big groups history
-- (tests/fixture_groups.lua, a large save's size) the pane's first open and
-- the redraw after a group line once five minutes have passed stay within the
-- frame rule, and the index gives what the old whole-log read gave.
local scenarios, T = ...
local check, boot = T.check, T.boot

local cpu = TALOD_CPU_MS or function() return os.clock() * 1000 end
local LIMIT = 4.07          -- the frame rule: 4 ms target, 4.07 accepted

local function fixture()
    local dir = (EXTRA_SCENARIO_FILES[1] or ""):match("^(.*)/[^/]*$") or (ADDON_DIR .. "/tests")
    return assert(loadfile(dir .. "/fixture_groups.lua"))()
end

local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local function noErrors(what)
    local log = TALODDB and TALODDB.errorLog or {}
    check(#log == 0, what .. ": " .. tostring(log[1] and (log[1].message or log[1].stack)))
end

-- The item pane's "In your groups" pair as "In your groups: value" (plain), or nil when the
-- pane is not showing. Asking for "Seen in your groups" reads the pair (the pane's line).
local function shownText(needle)
    local f = MOCK.ns.LootUI.Frame and MOCK.ns.LootUI.Frame()
    local p = f and f.pane
    if not (p and p:IsShown()) then return nil end
    for _, l in ipairs(p.lines or {}) do
        local line = plain(l)
        if line:find("^In your groups: ") then
            line = line:gsub("^In your groups: ", "Seen in your groups: ")
            if line:find(needle, 1, true) then return line end
        end
    end
end

-- What 0.34.3 computed in the redraw: every group's loot decoded.
local function oldSeen(G)
    local out = {}
    for _, s in ipairs(G.Sessions() or {}) do
        for _, x in ipairs(G.Loot(s) or {}) do
            local id = type(x) == "table" and type(x[3]) == "string" and tonumber(x[3]:match("item:(%d+)"))
            if id then
                local e = out[id]
                if not e then e = { n = 0 } out[id] = e end
                e.n = e.n + 1
                if type(x[1]) == "number" and (not e.last or x[1] > e.last) then e.last = x[1] end
            end
        end
    end
    return out
end

-- nil when equal, else the first difference.
local function differ(a, b)
    for id, e in pairs(a) do
        local f = b[id]
        if not f then return "item " .. id .. " missing" end
        if f.n ~= e.n or f.last ~= e.last then
            return string.format("item %d: %s/%s vs %s/%s", id, tostring(f.n), tostring(f.last), tostring(e.n), tostring(e.last))
        end
    end
    for id in pairs(b) do if not a[id] then return "item " .. id .. " extra" end end
end

-- Every frame (the action, then each OnUpdate pass) until the background is
-- idle, on this thread's CPU clock. As in the other frame tests, the mock's
-- own frame loop (an idle tick) is taken off and the collector's pauses (the
-- client's business) are left out: collected before, stopped meanwhile.
-- peek() runs after the action's frame is timed (reading the screen is the test's own work).
local record
local function frames(ns, action, peek)
    local slices = T.sliceWatch(ns)
    local idle = {}
    for i = 1, 31 do local b = cpu() MOCK.Tick(0) idle[i] = cpu() - b end
    table.sort(idle)
    idle = idle[16]
    collectgarbage("collect")
    collectgarbage("stop")
    slices.worst = 0
    local t0 = cpu()
    action()
    local open = cpu() - t0
    if peek then peek() end
    local worst, n, costs = open, 0, { open }
    for i = 1, 4000 do
        local t = cpu()
        MOCK.Tick(0.016)
        local ms = cpu() - t - idle
        n = n + 1
        costs[#costs + 1] = ms
        if ms > worst then worst = ms end
        if i > 3 and not ns.Data.Busy() and not ns.LootUI.LaterBusy() then break end
    end
    collectgarbage("restart")
    record(costs, slices.worst)
    return worst, open, n
end

-- Held to the frame rule under load and once: a scenario runs three to five
-- times (a fresh load each time, the first on a fresh Lua state's first load)
-- and each measurement is held by T.frameRule: the first run's worst frame,
-- the median of the runs' worst frames, and each frame at its cheapest over the
-- runs. body(run) measures with frames(); the costs are kept per measurement
-- in run order. Returns { { label, open (cheapest), first, median, held } }.
local measured, current
record = function(costs, slice)
    current = current + 1
    local m = measured[current] or { slices = {} }
    measured[current] = m
    m[#m + 1] = costs
    m.slices[#m.slices + 1] = slice
end
local function fresh()
    MOCK.ClearFrames()
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    TALODDB = nil
end
local function steady(labels, body)
    measured = {}
    for run = 1, 5 do
        if run > 1 then fresh() end
        current = 0
        body(run)
        local over = false
        for _, runs in ipairs(measured) do if T.frameHeld(runs) > LIMIT then over = true end end
        if run >= 3 and not over then break end
    end
    local out = {}
    for k, runs in ipairs(measured) do
        local _, floor = T.frameHeld(runs)
        -- The background read takes about 1 ms a frame (SEEN_SLICE): its slices stay well under Data's 2.
        local r = T.frameRule(labels[k] or ("measurement " .. k), runs, nil, runs.slices, 2)
        r.open = floor[1]
        out[k] = r
    end
    return out
end

local function report(what, worst, open, n)
    if os.getenv and os.getenv("TALOD_FRAME_REPORT") and io and io.stderr then
        io.stderr:write(string.format("FRAMES %s: open %.2f ms, worst %.2f ms, %d frames" .. string.char(10), what, open, worst, n))
    end
end

local function setup(iface, open)
    local ns = boot(iface, { playerLevel = 60 })
    TALODDB.cleanAuto = false
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local info = fixture().Fill(ns, { open = open })
    if open then MOCK.SetGroup({ MOCK.Friend({ name = "Buddy", guid = "Player-1-B" }) }) end
    -- Login settled (the warm-up has run), then the Loot page is opened.
    for _ = 1, 600 do MOCK.Tick(0.016) end
    for _ = 1, 4000 do if not ns.Data.Busy() and not ns.LootUI.LaterBusy() then break end MOCK.Tick(0.016) end
    check(ns.Nav.Go("loot"), "the Loot page opens")
    for _ = 1, 4000 do if not ns.Data.Busy() and not ns.LootUI.LaterBusy() then break end MOCK.Tick(0.016) end
    return ns, ns.LootUI, info
end

---------------------------------------------------------------------------
-- The item pane's first open
---------------------------------------------------------------------------
local firstOpenRun
local function firstOpen(iface)
    local r = steady({ "item pane first open " .. iface }, function() firstOpenRun(iface) end)[1]
    check(r.open <= LIMIT, string.format("the open's own frame %.2f ms", r.open))
    check(r.held <= LIMIT, string.format("worst frame from the open until idle %.2f ms", r.held))
end
firstOpenRun = function(iface)
    local ns, UI, info = setup(iface)
    check(info.sessions == 75 and info.loot == 2800 and info.kinds == 526, "a large save's size: "
        .. info.sessions .. " groups, " .. info.loot .. " loot lines, " .. info.kinds .. " items")
    local id = info.ids[1]
    debugprofilestop = PERF_MS or cpu
    local loading
    local worst, open, n = frames(ns, function() UI.ShowItem(id) end,
        function() loading = shownText("Seen in your groups") end)
    debugprofilestop = nil
    report("item pane first open " .. iface, worst, open, n)
    check(UI.state.item == id and UI.IsShown(), "the item pane is open")
    check(loading == nil or loading:find("Seen in your groups: \226\128\166  reading", 1, true),
        "until the index lands the pair says ... reading (never the unknown tag): " .. tostring(loading))
    local want = oldSeen(ns.Groups)[id]
    local line = shownText("Seen in your groups")
    check(want and line and line:find("Seen in your groups: " .. want.n .. " times", 1, true),
        "once landed the pane shows the count: " .. tostring(line) .. " (want " .. tostring(want and want.n) .. ")")
    noErrors("item pane first open")
end
scenarios.groups_seen_first_open_frames = function() firstOpen(16001) end
scenarios.groups_seen_first_open_frames_era = function() firstOpen(11509) end

---------------------------------------------------------------------------
-- A group line with the pane open, five minutes later
---------------------------------------------------------------------------
local GREEN = "|cff1eff00|Hitem:%d::::::::60:::::::|h[Fixture Item %d]|h|r"

local lineLaterRun
local function lineLater(iface)
    local r = steady({ "chat line after 5 min " .. iface, "loot line after 5 min " .. iface }, function() lineLaterRun(iface) end)
    check(r[1].held <= LIMIT, string.format("a chat line: worst frame %.2f ms", r[1].held))
    check(r[2].held <= LIMIT, string.format("a loot line: worst frame %.2f ms", r[2].held))
end
lineLaterRun = function(iface)
    local ns, UI, info = setup(iface, 40)
    check(ns.Groups.Current(), "in a group")
    local id = info.ids[1]
    UI.ShowItem(id)
    debugprofilestop = PERF_MS or cpu
    for _ = 1, 4000 do if not ns.Data.Busy() and not ns.LootUI.LaterBusy() then break end MOCK.Tick(0.016) end
    local before = oldSeen(ns.Groups)[id].n
    check(shownText("Seen in your groups: " .. before .. " times"), "the pane shows " .. before)
    local worstAll = 0
    -- Five minutes on (Groups' own decode memos are older than that), then a
    -- chat line and the pane's next redraw.
    MOCK.time, MOCK.now = MOCK.time + 301, MOCK.now + 301
    local worst, open, n = frames(ns, function()
        MOCK.FireEvent("CHAT_MSG_PARTY", "fixture says hi", "Buddy-Mockrealm")
        UI.Refresh()
    end)
    report("chat line after 5 min " .. iface, worst, open, n)
    worstAll = math.max(worstAll, worst)
    -- Five more minutes, then a loot line of the item shown.
    MOCK.time, MOCK.now = MOCK.time + 301, MOCK.now + 301
    local shown
    worst, open, n = frames(ns, function()
        MOCK.FireEvent("CHAT_MSG_LOOT", "Buddy receives loot: " .. string.format(GREEN, id, id) .. ".")
        UI.Refresh()
    end, function() shown = shownText("Seen in your groups") end)
    report("loot line after 5 min " .. iface, worst, open, n)
    check(shown and shown:find("Seen in your groups: " .. (before + 1) .. " times", 1, true),
        "counted in the same redraw, no read of the whole log: " .. tostring(shown))
    check(ns.Data.JobState("memo:lootui:groupsSeen") == nil, "no background read for one new line")
    debugprofilestop = nil
    noErrors("lines later")
end
scenarios.groups_seen_line_after_five_minutes = function() lineLater(16001) end
scenarios.groups_seen_line_after_five_minutes_era = function() lineLater(11509) end

---------------------------------------------------------------------------
-- Same results as the whole-log read, through every kind of change
---------------------------------------------------------------------------
scenarios.groups_seen_identical = function()
    local ns = boot(16001, { playerLevel = 60 })
    TALODDB.cleanAuto = false
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local info = fixture().Fill(ns, { open = 390 })
    MOCK.SetGroup({ MOCK.Friend({ name = "Buddy", guid = "Player-1-B" }) })
    for _ = 1, 50 do MOCK.Tick(0.1) end
    local G, UI = ns.Groups, ns.LootUI
    debugprofilestop = PERF_MS or cpu
    local function seenNow()
        local idx
        for _ = 1, 4000 do
            idx = UI.GroupsSeen()
            if idx then break end
            MOCK.Tick(0.016)
        end
        return idx
    end
    local function same(what, inline)
        local idx = inline and UI.GroupsSeen() or seenNow()
        check(idx ~= nil, what .. ": " .. (inline and "kept up in place" or "the index landed"))
        local diff = idx and differ(oldSeen(G), idx)
        check(not diff, what .. ": same as the whole-log read (" .. tostring(diff) .. ")")
    end
    local function loot(itemId, who)
        MOCK.FireEvent("CHAT_MSG_LOOT", (who or "Buddy") .. " receives loot: " .. string.format(GREEN, itemId, itemId) .. ".")
    end
    same("first read")
    -- New lines in the open group: counted where they are.
    for i = 1, 5 do loot(info.ids[i]) end
    same("five loot lines", true)
    -- Past Groups' cap (400 a group): the oldest lines go.
    for i = 1, 30 do loot(info.ids[(i % 7) + 1]) MOCK.now = MOCK.now + 1 end
    same("past the cap", true)
    check(#G.Current().loot == 400, "the open group holds 400 lines: " .. #G.Current().loot)
    -- The same line twice in one second, and a newer time for an old item.
    loot(info.ids[3]) loot(info.ids[3])
    MOCK.now = MOCK.now + 3600
    loot(info.ids[#info.ids])
    same("repeats and a newer time", true)
    -- A chat line only.
    MOCK.FireEvent("CHAT_MSG_PARTY", "fixture says hi", "Buddy-Mockrealm")
    same("a chat line", true)
    -- Many lines at once (more than a redraw reads): read again in the background.
    for i = 1, 60 do loot(info.ids[(i % 11) + 1]) end
    same("sixty lines at once")
    -- The group ends; a new one starts and loots.
    MOCK.SetGroup(nil)
    for _ = 1, 10 do MOCK.now = MOCK.now + 1 MOCK.Tick(1) end
    check(G.Current() == nil, "the group ended")
    same("the group closed", true)
    MOCK.SetGroup({ MOCK.Friend({ name = "Healy", guid = "Player-1-H" }) })
    for _ = 1, 3 do MOCK.now = MOCK.now + 1 MOCK.Tick(1) end
    check(G.Current() ~= nil, "a new group")
    loot(info.ids[2], "Healy")
    loot(info.ids[9], "Healy")
    same("a new group's loot", true)
    -- A closed group deleted: read again.
    local list = G.Store().list
    local victim
    for i = #list, 1, -1 do if list[i].loot and #list[i].loot > 50 then victim = list[i].id break end end
    check(G.Delete(victim), "a closed group deleted")
    ns.Data.Changed("groups")
    same("a closed group deleted")
    -- The cleanup rule drops the oldest groups (exported ones only: a group
    -- not yet exported is kept).
    local cutoff = list[20].stop + 1
    for _, s in ipairs(list) do s.sub = "deadbeef" end
    check(G.DropOld(cutoff, true) > 0, "old groups cleaned up")
    ns.Data.Changed("groups")
    same("old groups cleaned up")
    -- The open group deleted.
    check(G.Delete(G.Current().id), "the open group deleted")
    same("the open group deleted", true)
    debugprofilestop = nil
    -- Without a clock (no frames to spread over) it is read at once.
    table.remove(ns.Groups.Store().list, 1)
    ns.Data.Changed("groups")
    local idx = UI.GroupsSeen()
    check(idx and not differ(oldSeen(G), idx), "without a clock: read at once, the same")
    noErrors("identical")
end

-- A small history is read in the redraw: no "?" line, no background job.
scenarios.groups_seen_small_history_inline = function()
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 400 do MOCK.Tick(0.016) end
    debugprofilestop = PERF_MS or cpu
    MOCK.SetGroup({ MOCK.Friend({ name = "Buddy", guid = "Player-1-B" }) })
    for _ = 1, 3 do MOCK.now = MOCK.now + 1 MOCK.Tick(1) end
    MOCK.FireEvent("CHAT_MSG_LOOT", "Buddy receives loot: " .. string.format(GREEN, 5193, 5193) .. ".")
    local UI = ns.LootUI
    local idx = UI.GroupsSeen()
    check(idx and idx[5193] and idx[5193].n == 1, "read at once")
    local lines = plain(table.concat(UI.OtherPages(5193), "\n"))
    check(lines:find("Seen in your groups: 1 time", 1, true), "the line: " .. lines)
    debugprofilestop = nil
end

---------------------------------------------------------------------------
-- Fixes: many new groups between redraws, a failed read, the build's
-- slice, unreadable data after the index exists
---------------------------------------------------------------------------

-- 40 new closed groups of 40 lines each since the last redraw: the redraw
-- reads at most a few dozen lines in place; the rest is read in the background,
-- and the result is the same as the whole-log read.
local manyGroupsRun
local function manyGroups(iface)
    local r = steady({ "40 new groups x 40 lines " .. iface }, function() manyGroupsRun(iface) end)[1]
    check(r.open <= LIMIT, string.format("the redraw after 40 new groups %.2f ms", r.open))
    check(r.held <= LIMIT, string.format("worst frame until idle %.2f ms", r.held))
end
manyGroupsRun = function(iface)
    local ns, UI, info = setup(iface)
    UI.ShowItem(info.ids[1])
    debugprofilestop = PERF_MS or cpu
    for _ = 1, 4000 do if not ns.Data.Busy() and not ns.LootUI.LaterBusy() then break end MOCK.Tick(0.016) end
    check(UI.GroupsSeen() ~= nil, "the index landed")
    local G = ns.Groups
    local d = G.Store()
    local now = time()
    for g = 1, 40 do
        d.n = d.n + 1
        local loot = {}
        for i = 1, 40 do
            local id = info.ids[(g * 7 + i) % #info.ids + 1]
            loot[i] = ns.Store.PackList({ now + g * 100 + i, "Fixer Vale-Fixrealm", string.format(GREEN, id, id), 1 }, 4, "|")
        end
        d.list[#d.list + 1] = { id = d.n, c = ns.Store.Me(), kind = "party", start = now + g * 100, last = now + g * 100 + 60,
            stop = now + g * 100 + 60, size = 2, m = {}, packed = true, names = "Fixer", zones = {}, zl = {}, deaths = 0, loot = loot }
    end
    ns.Data.Changed("groups")
    local worst, open, n = frames(ns, function() UI.Refresh() end)
    report("40 new groups x 40 lines " .. iface, worst, open, n)
    local idx = UI.GroupsSeen()
    check(idx ~= nil, "read again in the background")
    local diff = idx and differ(oldSeen(G), idx)
    check(not diff, "same as the whole-log read: " .. tostring(diff))
    debugprofilestop = nil
    noErrors("many groups")
end
scenarios.groups_seen_many_new_groups = function() manyGroups(16001) end
scenarios.groups_seen_many_new_groups_era = function() manyGroups(11509) end

-- The background read fails: "?" without "reading", and it is not asked
-- again on every redraw until the groups data changes.
scenarios.groups_seen_failed_read = function()
    local ns, UI, info = setup(16001)
    local G = ns.Groups
    debugprofilestop = PERF_MS or cpu
    local sessions0 = G.Sessions
    local calls = 0
    -- Fine for the redraw's own count, broken inside the background read.
    G.Sessions = function(...)
        if ns.Data.InJob() then calls = calls + 1 error("fixture: unreadable") end
        return sessions0(...)
    end
    UI.ShowItem(info.ids[1])
    for _ = 1, 200 do MOCK.Tick(0.016) end
    for _ = 1, 10 do UI.Refresh() MOCK.Tick(0.016) end
    local line = shownText("Seen in your groups")
    check(line and line:find("Seen in your groups: ?", 1, true) and not line:find("reading", 1, true),
        "after a failed read: the unknown tag, no 'reading': " .. tostring(line))
    check(line and line:find("could not read", 1, true), "says it could not read: " .. tostring(line))
    check(calls <= 2, "not read again on every redraw: " .. calls)
    -- The data changes (and is readable again): read again, the count shows.
    G.Sessions = sessions0
    ns.Data.Changed("groups")
    UI.Refresh()
    for _ = 1, 4000 do if not ns.Data.Busy() and not ns.LootUI.LaterBusy() then break end MOCK.Tick(0.016) end
    local want = oldSeen(G)[info.ids[1]]
    line = shownText("Seen in your groups")
    check(line and line:find("Seen in your groups: " .. want.n .. " times", 1, true), "read again once it changed: " .. tostring(line))
    debugprofilestop = nil
    TALODDB.errorLog = {}
end

-- The background read keeps its slice well under the frame rule: at most
-- about 1 ms of its own work a frame on the fake clock.
scenarios.groups_seen_build_slice_margin = function()
    local ns = boot(16001, { playerLevel = 60 })
    TALODDB.cleanAuto = false
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    fixture().Fill(ns, {})
    for _ = 1, 600 do MOCK.Tick(0.016) end
    -- A fake clock: each loot line read costs 0.01 ms.
    local c = { ms = 0 }
    debugprofilestop = function() c.ms = c.ms + 0.0005 return c.ms end
    local split0 = ns.Store.SplitList
    ns.Store.SplitList = function(...) c.ms = c.ms + 0.01 return split0(...) end
    check(ns.LootUI.GroupsSeen() == nil, "read in the background")
    local worst, frames = 0, 0
    while ns.Data.Busy() and frames < 2000 do
        local t0 = c.ms
        MOCK.Tick(0.016)
        worst = math.max(worst, c.ms - t0)
        frames = frames + 1
    end
    ns.Store.SplitList = split0
    check(ns.LootUI.GroupsSeen() ~= nil, "landed")
    check(worst <= 1.1, string.format("worst slice of the read %.2f ms (fake clock)", worst))
    debugprofilestop = nil
end

-- The index exists, then the groups data cannot be read: "?" instead of the
-- old count.
scenarios.groups_seen_unreadable_after_index = function()
    local ns, UI, info = setup(16001)
    UI.ShowItem(info.ids[1])
    debugprofilestop = PERF_MS or cpu
    for _ = 1, 4000 do if not ns.Data.Busy() and not ns.LootUI.LaterBusy() then break end MOCK.Tick(0.016) end
    check(shownText("times"), "the count shows")
    local G = ns.Groups
    -- The groups store cannot be read at all.
    local sessions0 = G.Sessions
    G.Sessions = function() error("fixture: unreadable") end
    ns.Data.Changed("groups")
    pcall(UI.Refresh)
    local line = shownText("Seen in your groups")
    check(line and line:find("Seen in your groups: ?", 1, true), "unreadable: ? instead of the old count: " .. tostring(line))
    -- Readable again, but one group's loot is not a list: still ?, never a
    -- count that leaves that group out.
    G.Sessions = sessions0
    G.Store().list[3].loot = "not a list"
    ns.Data.Changed("groups")
    pcall(UI.Refresh)
    for _ = 1, 4000 do if not ns.Data.Busy() and not ns.LootUI.LaterBusy() then break end MOCK.Tick(0.016) end
    pcall(UI.Refresh)
    line = shownText("Seen in your groups")
    check(line and line:find("Seen in your groups: ?", 1, true), "a loot log that is not a list: ?: " .. tostring(line))
    debugprofilestop = nil
    TALODDB.errorLog = {}
end
