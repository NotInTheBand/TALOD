-- 0.34.3 review fixes: background lists asked for again while their job
-- runs, the driver kept for a job a redraw queued, a dropped job's follow-up,
-- the Sell junk lists' adds, and small Guild / Sell junk details.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function FakeClock(per)
    local c = { ms = 0, per = per or 0.001 }
    debugprofilestop = function() c.ms = c.ms + c.per return c.ms end
    return c
end

local function settle(ns, limit)
    for _ = 1, limit or 3000 do
        if not ns.Data.Busy() then return end
        MOCK.Tick(0.02)
    end
end

-- Every step of a background build costs `ms` on the fake clock: a build of
-- a few hundred rows spans many frames.
local function SlowSteps(ns, clock, ms)
    local step0 = ns.Data.Step
    ns.Data.Step = function() clock.ms = clock.ms + ms return step0() end
    return function() ns.Data.Step = step0 end
end

-- Opens a page, waits until its list job is mid-walk, changes its data, and
-- checks the list does not stay on "Loading..." (5 s of frames after).
local function ChangeMidBuild(ns, clock, open, job, source, list, rows)
    local restore = SlowSteps(ns, clock, 0.05)
    open()
    local frames = 0
    while ns.Data.JobState(job) ~= "running" and frames < 200 do MOCK.Tick(0.02) frames = frames + 1 end
    MOCK.Tick(0.02)
    check(ns.Data.JobState(job) == "running", job .. " is mid-walk: " .. tostring(ns.Data.JobState(job))
        .. " (gear view " .. tostring(ns.GearUI.state and ns.GearUI.state.view) .. ")")
    ns.Data.Changed(source)
    settle(ns)
    for _ = 1, 250 do MOCK.Tick(0.02) end
    restore()
    local l = list()
    local first = l.all and l.all[1]
    check(not (first and tostring(first.text):find("Loading", 1, true)), job .. ": not stuck on Loading (rows " .. #(l.all or {}) .. ")")
    check(#(l.all or {}) >= rows, job .. ": rows listed: " .. #(l.all or {}))
end

local function EconomyLog(ns, n)
    local key = ns.Gear.CharKey()
    local now = time()
    local log = {}
    for i = 1, n do
        local trade = i % 3 == 0
        log[i] = { t = now - 3000 + i, amount = i % 2 == 0 and 25 or -10, kind = trade and "trade" or "loot",
            zone = "Elwynn Forest", detail = trade and ("Bob" .. i % 7) or nil }
    end
    TALODDB.economy[key] = TALODDB.economy[key] or {}
    TALODDB.economy[key].log = log
    ns.Data.Changed("economy")
    return log
end

scenarios.fix_transactions_change_mid_build = function()
    local clock = FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    EconomyLog(ns, 1500)
    settle(ns)
    ChangeMidBuild(ns, clock, function() ns.Nav.Go("gold", "transactions") end, "list:economy:transactions", "economy",
        function() return ns.EconomyUI.views.transactions.list end, 1500)
    debugprofilestop = nil
end

scenarios.fix_trades_change_mid_build = function()
    local clock = FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    EconomyLog(ns, 1500)
    settle(ns)
    ChangeMidBuild(ns, clock, function() ns.Nav.Go("gold", "trades") end, "list:economy:trades", "economy",
        function() return ns.EconomyUI.views.trades.list end, 500)
    debugprofilestop = nil
end

-- The Gear page's two background lists: Ledger › Changes and New items.
local function GearLog(ns)
    local key = ns.Gear.CharKey()
    local now = time()
    local g = { snapshots = {}, ledger = {}, acquired = {}, seen = {} }
    for i = 1, 400 do
        g.ledger[i] = { t = now - 100000 + i * 60, kind = "equip", level = 20, zone = "Elwynn Forest", snapTime = now - 100000 + i * 60,
            changes = { { slot = 1, before = MOCK.ItemLink(2000 + i, "Old " .. i), after = MOCK.ItemLink(3000 + i, "New " .. i) } },
            delta = { str = 1 } }
        g.acquired[i] = { t = now - 100000 + i * 60, link = MOCK.ItemLink(4000 + i, "Gear " .. i), kind = "loot", zone = "Elwynn Forest" }
    end
    TALODDB.gear[key] = g
    ns.Data.Changed("gear")
end

scenarios.fix_gear_ledger_change_mid_build = function()
    local clock = FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    GearLog(ns)
    settle(ns)
    ChangeMidBuild(ns, clock, function() ns.Nav.Go("gear", "ledger", "changes") end, "list:gear:ledger", "gear",
        function() return ns.GearUI.views.ledger.list end, 400)
    debugprofilestop = nil
end

scenarios.fix_gear_sources_change_mid_build = function()
    local clock = FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    GearLog(ns)
    settle(ns)
    ChangeMidBuild(ns, clock, function() ns.Nav.Go("gear", "ledger", "New items") end, "list:gear:sources", "gear",
        function() return ns.GearUI.views.sources.list end, 400)
    debugprofilestop = nil
end

-- Settings: a rule's data changes while its preview is being counted.
scenarios.fix_settings_count_change_mid_count = function()
    local clock = FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    settle(ns)
    local rule = ns.Cleanup.rules.priceHistory
    local run0 = rule.run
    rule.run = function(...)
        clock.ms = clock.ms + 3
        ns.Data.Step()
        clock.ms = clock.ms + 3
        ns.Data.Step()
        return run0(...)
    end
    ns.Nav.Go("settings")
    MOCK.Tick(0.02)
    check(ns.Data.JobState("memo:clean:priceHistory") == "running", "counting: " .. tostring(ns.Data.JobState("memo:clean:priceHistory")))
    ns.Data.Changed("prices")
    settle(ns)
    for _ = 1, 500 do MOCK.Tick(0.02) end
    local counting = 0
    for _, f in ipairs(MOCK.frames) do
        local t = f.GetText and f:GetText()
        if type(t) == "string" and t:find("Counting", 1, true) and f:IsVisible() then counting = counting + 1 end
    end
    check(counting == 0, "no line still says Counting: " .. counting)
    rule.run = run0
    debugprofilestop = nil
end

-- The redraw after the last job queues another job: it runs (the driver is
-- not hidden with it waiting; the mock skips hidden frames' OnUpdate, as the game).
scenarios.fix_landed_redraw_job_runs = function()
    FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    settle(ns)
    local ran = false
    local UI = {}
    UI.IsShown = function() return true end
    UI.Refresh = function()
        ns.Data.Later("fix:landed", "k", function() return { 1 } end)
        if ns.Data.Peek("fix:landed") then ns.Data.Background("fix:second", function() ran = true end) end
    end
    ns.Data.Window(UI, { "fixsrc" })
    UI.Refresh()
    local frames = 0
    while not ran and frames < 500 do MOCK.Tick(0.02) frames = frames + 1 end
    check(ran, "the job the landed redraw queued ran (frames " .. frames .. ")")
    debugprofilestop = nil
end

-- The mock gives no OnUpdate to a hidden frame (as the game).
scenarios.fix_mock_hidden_no_update = function()
    boot(11509)
    local n = 0
    local parent = CreateFrame("Frame", nil, UIParent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetScript("OnUpdate", function() n = n + 1 end)
    MOCK.Tick(0.1)
    check(n == 1, "shown: updated")
    f:Hide()
    MOCK.Tick(0.1)
    check(n == 1, "hidden: not updated")
    f:Show() parent:Hide()
    MOCK.Tick(0.1)
    check(n == 1, "parent hidden: not updated")
end

-- A job asked for from inside a running job (its follow-up) still runs when
-- the first one is dropped because its data changed.
scenarios.fix_dropped_job_keeps_follow = function()
    local clock = FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    settle(ns)
    local D = ns.Data
    local runs, follows = 0, 0
    local function Ask(follow)
        D.Background("fix:chain", function()
            if follow then follows = follows + 1 return end
            runs = runs + 1
            -- A follow-up of the same name, asked for from inside the walk.
            Ask(true)
            for _ = 1, 50 do clock.ms = clock.ms + 1 D.Step() end
        end, { "fixchain" })
    end
    Ask(false)
    MOCK.Tick(0.02)
    check(D.JobState("fix:chain") == "running", "the first walk paused")
    D.Changed("fixchain")
    settle(ns)
    check(runs == 1 and follows == 1, "the follow-up ran after the drop: " .. runs .. "/" .. follows)
    debugprofilestop = nil
end

-- A request made while the job runs replaces nothing and is not lost: it
-- runs after the running one ends.
scenarios.fix_newer_request_after_running = function()
    local clock = FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    settle(ns)
    local D = ns.Data
    local runs = {}
    local function Ask(tag)
        D.Background("fix:newer", function()
            runs[#runs + 1] = tag
            for _ = 1, 20 do clock.ms = clock.ms + 1 D.Step() end
        end)
    end
    Ask("first")
    MOCK.Tick(0.02)
    Ask("second")
    settle(ns)
    check(table.concat(runs, ",") == "first,second", "both ran, in order: " .. table.concat(runs, ","))
    debugprofilestop = nil
end

---------------------------------------------------------------------------
-- Guild
---------------------------------------------------------------------------
-- Forever: the same-realm check is Classic Era's; on Forever it never runs,
-- even while the surname is unreadable (names are not split then).
scenarios.fix_guild_realm_check_era_only = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    local G = ns.Guild
    check(not G.SplitNames(), "names not split yet (no surname)")
    local g = G.Data()
    local t = time() - 300
    g.recruits["Far Away-Otherrealm"] = { name = "Far Away", status = "invited", invited = t, t = t, invites = 1 }
    ns.Data.Bump("guild")
    MOCK.Tick(3)
    local r, full = G.InvitedRecruit("Far Away-Mockrealm")
    check(r and full == "Far Away-Otherrealm", "Forever: found whatever the realm part: " .. tostring(full))
end

-- Era keeps it: the same name on another realm is another player.
scenarios.fix_guild_realm_check_era_kept = function()
    MOCK.SetGuild()
    local ns = boot(11509)
    local G = ns.Guild
    local g = G.Data()
    local t = time() - 300
    g.recruits["Far Away-Otherrealm"] = { name = "Far Away", status = "invited", invited = t, t = t, invites = 1 }
    ns.Data.Bump("guild")
    MOCK.Tick(3)
    check(G.InvitedRecruit("Far Away-Mockrealm") == nil, "Era: another realm is another player")
end

-- The old openers' walk over cold records reads each record after its
-- pause: one removed meanwhile is not written back.
scenarios.fix_guild_cold_walk_reads_after_pause = function()
    local clock = FakeClock()
    MOCK.SetGuild()
    local ns = boot(11509)
    local G, D = ns.Guild, ns.Data
    local g = G.Data()
    local now = time()
    local t = now - 30 * 86400
    for i = 1, 12 do
        g.recruits["Old" .. i .. "-Mockrealm"] = { status = "declined", t = t, invited = t, by = "Me-Mockrealm", name = "Old" .. i,
            first = t, invites = 1, seq = 1, ack = false, whisper = "hello there " .. i, echo = "hello there " .. i, echoT = t,
            chat = { { t = t, me = true, text = "hello there " .. i, c = 1 } } }
    end
    G.PackAll(g, now)
    local cold = 0
    for _ in pairs(g.cold or {}) do cold = cold + 1 end
    check(cold == 12, "packed cold: " .. cold)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    settle(ns)
    local restore = SlowSteps(ns, clock, 3)
    local done = false
    D.Background("fix:openers", function() G.StripOldOpeners(now, true) done = true end)
    MOCK.Tick(0.02)
    check(not done and D.JobState("fix:openers") == "running", "the walk paused")
    -- Removed while it waits (no guild change told): never written back.
    for full in pairs(g.cold) do g.cold[full] = nil end
    settle(ns)
    restore()
    local left = {}
    for full in pairs(g.cold) do left[#left + 1] = full end
    check(done and #left == 0, "nothing written back: " .. table.concat(left, ","))
    debugprofilestop = nil
end
