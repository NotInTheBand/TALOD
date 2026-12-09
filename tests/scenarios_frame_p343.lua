-- Frame budget (0.34.3): background work stays under 4 ms a frame, and the
-- first open of a big page never decodes a whole log in the click. A fake
-- profiler clock makes the slices deterministic: each read moves it on, and
-- the work a test charges to it (ms per entry) moves it further.
local scenarios, T = ...
local check, boot = T.check, T.boot

-- A clock the test drives: `per` ms each read, plus what work adds.
local function FakeClock(per)
    local c = { ms = 0, per = per or 0.001 }
    debugprofilestop = function() c.ms = c.ms + c.per return c.ms end
    return c
end

-- Frames until the background queue is empty (redraws included).
local function settle(ns, limit)
    local frames = 0
    while ns.Data.Busy() and frames < (limit or 5000) do MOCK.Tick(0.02) frames = frames + 1 end
    return frames
end

-- Runs one frame and returns how far the fake clock moved in it.
local function frameCost(clock)
    local t0 = clock.ms
    MOCK.Tick(0.02)
    return clock.ms - t0
end

---------------------------------------------------------------------------
-- Data: slices and the redraw after the last job
---------------------------------------------------------------------------

-- A job whose pause points come 0.3 ms apart: a slice ends past its budget
-- by at most one stretch, and the whole frame stays at 4 ms or under.
scenarios.frame_slice_under_four_ms = function()
    local clock = FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    settle(ns)
    local done = false
    ns.Data.Background("test:walk", function()
        for _ = 1, 400 do
            clock.ms = clock.ms + 0.3
            ns.Data.Step()
        end
        done = true
    end)
    local worst, frames = 0, 0
    while not done and frames < 1000 do
        worst = math.max(worst, frameCost(clock))
        frames = frames + 1
    end
    check(done, "the walk finished")
    check(frames > 20, "spread over frames: " .. frames)
    check(worst <= 4.0, "worst frame at most 4 ms: " .. string.format("%.2f", worst))
    debugprofilestop = nil
end

-- The windows redraw with what landed from the next frame on, one per frame,
-- never in the frame of the job that finished.
scenarios.frame_landed_redraw_next_frame = function()
    FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    settle(ns)
    local built, draws = false, { 0, 0 }
    local shown = { true, true }
    local UIs = {}
    for i = 1, 2 do
        local UI = {}
        UI.IsShown = function() return shown[i] end
        UI.Refresh = function()
            draws[i] = draws[i] + 1
            if i == 1 then
                ns.Data.Later("test:landed", "k", function() built = true return { 1 } end)
            end
        end
        ns.Data.Window(UI, { "test" })
        UIs[i] = UI
    end
    settle(ns)
    draws[1], draws[2] = 0, 0
    UIs[1].Refresh()
    check(draws[1] == 1 and not built, "the redraw queued the build")
    local frames = 0
    while not built and frames < 100 do MOCK.Tick(0.02) frames = frames + 1 end
    check(built, "built in the background")
    check(draws[1] == 1 and draws[2] == 0, "no redraw in the frame of the last job: " .. draws[1] .. "/" .. draws[2])
    MOCK.Tick(0.02)
    check(draws[1] + draws[2] == 2, "one window redrew in the next frame: " .. draws[1] .. "/" .. draws[2])
    MOCK.Tick(0.02)
    check(draws[1] == 2 and draws[2] == 1, "the other in the frame after: " .. draws[1] .. "/" .. draws[2])
    settle(ns)
    check(not ns.Data.Busy(), "then idle")
    debugprofilestop = nil
end

---------------------------------------------------------------------------
-- Gold > Transactions: shown at once, the log read in the background
---------------------------------------------------------------------------
scenarios.frame_gold_transactions_first_open = function()
    local clock = FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local key = ns.Gear.CharKey()
    local now = time()
    local log = {}
    for i = 1, 1500 do log[i] = { t = now - 3000 + i, amount = i % 2 == 0 and 25 or -10, kind = "loot", zone = "Elwynn Forest" } end
    TALODDB.economy[key] = TALODDB.economy[key] or {}
    TALODDB.economy[key].log = log
    ns.Data.Changed("economy")
    settle(ns)
    local E = ns.Economy
    local reads, entry0 = 0, E.Entry
    -- Reading an entry costs time in the game (a packed one is decoded).
    E.Entry = function(...) reads = reads + 1 clock.ms = clock.ms + 0.02 return entry0(...) end
    ns.Nav.Go("gold", "transactions")
    check(ns.EconomyUI.IsShown(), "the page is open")
    check(reads < 10, "the click reads no log: " .. reads)
    local v = ns.EconomyUI.views.transactions
    local first = v.list.all and v.list.all[1]
    check(first and tostring(first.text):find("Loading", 1, true), "a loading line meanwhile: " .. tostring(first and first.text))
    local worst = 0
    for _ = 1, 400 do
        if not ns.Data.Busy() then break end
        worst = math.max(worst, frameCost(clock))
    end
    check(not ns.Data.Busy(), "done in the background")
    check(#v.list.all == 1500, "every entry listed once it landed: " .. #v.list.all)
    check(worst <= 4.0, "worst background frame at most 4 ms: " .. string.format("%.2f", worst))
    E.Entry = entry0
    debugprofilestop = nil
end

---------------------------------------------------------------------------
-- Settings: the cleanup previews are counted in the background
---------------------------------------------------------------------------
scenarios.frame_settings_first_open_counts_later = function()
    FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    settle(ns)
    local runs = 0
    for _, rule in ipairs(ns.Cleanup.rules) do
        local run0 = rule.run
        rule.run = function(...) runs = runs + 1 return run0(...) end
    end
    ns.Nav.Go("settings")
    check(ns.Options.IsShown(), "Settings open")
    check(runs == 0, "no rule counted in the click: " .. runs)
    settle(ns)
    check(runs > 0, "counted in the background: " .. runs)
    -- The lines show the numbers now.
    local counting = false
    for _, f in ipairs(MOCK.frames) do
        local t = f.GetText and f:GetText()
        if type(t) == "string" and t:find("Counting", 1, true) and f:IsVisible() then counting = true end
    end
    check(not counting, "no line still says Counting")
    debugprofilestop = nil
end

-- Without a clock (no frames to spread over) the counts are made at once.
scenarios.frame_cleanup_preview_now_without_clock = function()
    local ns = boot(11509)
    for _, rule in ipairs(ns.Cleanup.rules) do
        check(type(ns.Cleanup.Preview(rule, true)) == "number", rule.id .. " counted at once")
    end
end

---------------------------------------------------------------------------
-- Automatic cleanup: each rule counted in the background before it runs
---------------------------------------------------------------------------
scenarios.frame_cleanup_auto_counts_in_background = function()
    local clock = FakeClock()
    local ns = boot(11509)
    TALODDB.cleanAuto = true
    TALODDB.cleanLast = 0
    local P = ns.Prices
    local now = time()
    local ids = {}
    for id in pairs(ns.ProfessionData.items) do ids[#ids + 1] = id end
    table.sort(ids)
    for i = 1, 400 do P.Record(ids[i], 100 + i, 5, now - 3600, 1) end
    ns.Data.Changed("prices")
    local inline, applied = {}, {}
    for _, rule in ipairs(ns.Cleanup.rules) do
        local run0 = rule.run
        rule.run = function(cutoff, apply, keep)
            -- Every item of a walk costs time in the game.
            clock.ms = clock.ms + 0.002
            if apply then applied[#applied + 1] = rule.id
            elseif not ns.Data.InJob() then inline[#inline + 1] = rule.id end
            return run0(cutoff, apply, keep)
        end
    end
    -- The price walk: each look read costs 0.05 ms.
    local db = TALODDB.prices
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local worst, frames = 0, 0
    local t0 = clock.ms
    while (TALODDB.cleanLast == 0 or ns.Cleanup.Running()) and frames < 4000 do
        local before = clock.ms
        MOCK.Tick(0.2)
        worst = math.max(worst, clock.ms - before)
        frames = frames + 1
    end
    check(TALODDB.cleanLast > 0, "the automatic run finished")
    check(#inline == 0, "no rule counted in a tick: " .. table.concat(inline, ","))
    check(#applied == 0, "nothing old, so no rule ran: " .. table.concat(applied, ","))
    check(worst <= 4.0, "worst frame at most 4 ms: " .. string.format("%.2f", worst))
    check(db ~= nil, "prices kept")
    debugprofilestop = nil
end

-- Something old: counted in the background, then removed by the rule.
scenarios.frame_cleanup_auto_still_removes = function()
    FakeClock()
    local ns = boot(11509)
    TALODDB.cleanAuto = true
    TALODDB.cleanLast = 0
    TALODDB.cleanArchive = false
    local P = ns.Prices
    local ids = {}
    for id in pairs(ns.ProfessionData.items) do ids[#ids + 1] = id end
    table.sort(ids)
    local old = time() - 400 * 86400
    for i = 1, 30 do P.Record(ids[i], 100 + i, 5, old, 1) end
    P.Record(ids[31], 50, 5, time(), 1)
    ns.Data.Changed("prices")
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local frames = 0
    while (TALODDB.cleanLast == 0 or ns.Cleanup.Running()) and frames < 4000 do MOCK.Tick(0.2) frames = frames + 1 end
    check(TALODDB.cleanLast > 0, "the run finished")
    local left = 0
    for _ in pairs(TALODDB.prices[P.RealmKey()] or {}) do left = left + 1 end
    check(left == 1, "the items not seen for 400 days are gone: " .. left)
    check(T.printed("cleanup removed"), "said in chat")
    debugprofilestop = nil
end

---------------------------------------------------------------------------
-- The page list: statuses kept while nothing changes
---------------------------------------------------------------------------
scenarios.frame_page_statuses_kept = function()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 50 do MOCK.Tick(0.2) end
    ns.Nav.Go("gold", "overview")
    for _ = 1, 50 do MOCK.Tick(0.2) end
    local calls, perTick = 0, 0
    local spied = {}
    -- Enemies, Groups and Fishing read live game state: read on every redraw (cheap).
    local live = { enemies = true, groups = true, fishing = true }
    for _, page in ipairs(ns.Nav.PAGES) do
        local M = page.module and ns[page.module]
        if M and type(M.PageStatus) == "function" and not spied[M] and not live[page.key] then
            spied[M] = true
            local f = M.PageStatus
            M.PageStatus = function(...) calls = calls + 1 return f(...) end
        end
    end
    -- 20 s, nothing changes: kept (each read again at most once, when 30 s old).
    local changes = {}
    local changed0 = ns.Data.Changed
    ns.Data.Changed = function(name) changes[#changes + 1] = name return changed0(name) end
    for _ = 1, 100 do MOCK.Tick(0.2) end
    ns.Data.Changed = changed0
    print("changes: " .. table.concat(changes, ","))
    local pages = 0
    for _ in pairs(spied) do pages = pages + 1 end
    check(calls <= pages, "statuses kept while nothing changes: " .. calls .. " (" .. table.concat(changes, ",") .. ")")
    -- A change: read again, never more than one page a tick.
    local idle = calls
    ns.Data.Changed("economy")
    local most = 0
    for _ = 1, 100 do
        local before = calls
        MOCK.Tick(0.2)
        most = math.max(most, calls - before)
    end
    check(calls > idle, "read again after a change: " .. idle .. " -> " .. calls)
    check(most <= 1, "at most one page status per tick: " .. most)
end

-- What a status says moves to the page list without waiting for the 3 s redraw.
scenarios.frame_page_status_change_shows = function()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    ns.Nav.Go("gold", "overview")
    for _ = 1, 20 do MOCK.Tick(0.2) end
    local n = 0
    local M = ns.EconomyUI
    local f = M.PageStatus
    M.PageStatus = function() n = n + 1 return { text = "x", count = tostring(n), tone = "accent" } end
    ns.Data.Changed("economy")
    for _ = 1, 100 do MOCK.Tick(0.2) end
    local st = ns.Nav.Status("gold")
    check(st and st.count == tostring(n), "the kept status is the newest read: " .. tostring(st and st.count) .. " / " .. n)
    M.PageStatus = f
end

---------------------------------------------------------------------------
-- Gear > Progress: the first open decodes what it draws, not every snapshot
---------------------------------------------------------------------------
scenarios.frame_gear_progress_first_open = function()
    FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local G, St = ns.Gear, ns.Store
    local key = G.CharKey()
    local now = time()
    local g = { snapshots = {}, ledger = {}, acquired = {}, seen = {} }
    for i = 1, 400 do
        local partial = i % 9 == 0
        g.snapshots[i] = { t = now - 100000 + i * 60, level = 10 + math.floor(i / 20), zone = "Elwynn Forest", reason = "equip",
            items = {}, buffs = 0, stats = partial and { hp = 100 } or { str = 20 + i, sta = 30 + i % 3, armor = 90 },
            partial = partial or nil }
    end
    TALODDB.gear[key] = g
    G.PackChar(g)
    check(#(g.snapPack or {}) == 390, "packed: " .. #(g.snapPack or {}))
    ns.Data.Forget()
    ns.Data.Changed("gear")
    local decodes = 0
    local unpack0 = St.UnpackRecord
    St.UnpackRecord = function(...) decodes = decodes + 1 return unpack0(...) end
    ns.Nav.Go("gear", "progress")
    St.UnpackRecord = unpack0
    check(decodes <= 60, "the click decodes no more than it draws: " .. decodes)
    for _ = 1, 300 do
        MOCK.Tick(0.05)
        if not tostring(ns.GearUI.views.progress.overview.sub:GetText()):find("Reading", 1, true) then break end
    end
    -- The tiles say what the full list says.
    local v = ns.GearUI.views.progress
    local snaps = G.Snapshots(g)
    local last = snaps[#snaps]
    local str
    for _, t in ipairs(v.tiles or {}) do if t.key == "str" and t:IsShown() then str = t end end
    check(str, "a Strength tile: " .. tostring(v.overview.sub:GetText()) .. " view=" .. tostring(ns.GearUI.state and ns.GearUI.state.view))
    check(tostring(str.value:GetText()):find(tostring(last.stats.str), 1, true),
        "the newest readable value: " .. tostring(str.value:GetText()) .. " / " .. tostring(last.stats.str))
    check(v.overview.sub:GetText():find("400 snapshots", 1, true), "the count: " .. tostring(v.overview.sub:GetText()))
    debugprofilestop = nil
end

-- With entries to remove (cleanup on, the archive off): counted and removed
-- in background steps; no frame over 4 ms when each entry walked costs time.
scenarios.frame_cleanup_auto_removes_in_steps = function()
    local clock = FakeClock()
    local ns = boot(11509)
    TALODDB.cleanAuto = true
    TALODDB.cleanLast = 0
    TALODDB.cleanArchive = false
    local P = ns.Prices
    local old, now = time() - 400 * 86400, time()
    for i = 1, 3000 do P.Record(100000 + i, 100 + i, 5, i % 3 == 0 and now or old, 1) end
    ns.Data.Changed("prices")
    -- Each entry a walk reads costs 0.01 ms (a step per entry).
    local step0 = ns.Data.Step
    ns.Data.Step = function() clock.ms = clock.ms + 0.01 return step0() end
    local inline = 0
    for _, rule in ipairs(ns.Cleanup.rules) do
        local run0 = rule.run
        rule.run = function(...)
            if not ns.Data.InJob() then inline = inline + 1 end
            return run0(...)
        end
    end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local worst, frames = 0, 0
    while (TALODDB.cleanLast == 0 or ns.Cleanup.Running()) and frames < 20000 do
        local before = clock.ms
        MOCK.Tick(0.05)
        worst = math.max(worst, clock.ms - before)
        frames = frames + 1
    end
    ns.Data.Step = step0
    check(TALODDB.cleanLast > 0, "the automatic run finished")
    local left = 0
    for _ in pairs(TALODDB.prices[P.RealmKey()] or {}) do left = left + 1 end
    check(left == 1000, "the items not seen for 400 days are gone: " .. left)
    check(inline == 0, "no rule walked in a tick: " .. inline)
    check(worst <= 4.0, "worst frame at most 4 ms: " .. string.format("%.2f", worst))
    check(T.printed("cleanup removed"), "said in chat")
    debugprofilestop = nil
end

-- Windows built after login a view at a time: the Auction House page opened
-- while its build is paused finishes it first (one window, every view).
scenarios.frame_prebuild_paused_then_open = function()
    local clock = FakeClock()
    local ns = boot(11509)
    -- Each view costs 2 ms: the build pauses between views.
    local step0 = ns.Data.Step
    ns.Data.Step = function() clock.ms = clock.ms + 2 return step0() end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local paused = false
    for _ = 1, 2000 do
        MOCK.Tick(0.05)
        if _G.TALODMarketWindow and not ns.MarketUI.views.prices then paused = true break end
    end
    ns.Data.Step = step0
    check(paused, "the build paused between views")
    local made = 0
    for _, f in ipairs(MOCK.frames) do if f._name == "TALODMarketWindow" or (f.GetName and f:GetName() == "TALODMarketWindow") then made = made + 1 end end
    ns.Nav.Go("ah", "prices")
    check(ns.MarketUI.IsShown(), "the page opened")
    check(ns.MarketUI.views.prices and ns.MarketUI.views.today, "every view built")
    local after = 0
    for _, f in ipairs(MOCK.frames) do if f._name == "TALODMarketWindow" or (f.GetName and f:GetName() == "TALODMarketWindow") then after = after + 1 end end
    check(after == made, "one window, not a second: " .. made .. " -> " .. after)
    for _ = 1, 200 do MOCK.Tick(0.05) end
    check(#(TALODDB.errorLog or {}) == 0, "no error: " .. tostring(TALODDB.errorLog and TALODDB.errorLog[1] and TALODDB.errorLog[1].message))
    debugprofilestop = nil
end

-- Typing in a big list's search box: the rows are read for searching in the
-- background (each formatted the first time), the last results shown
-- meanwhile; no frame over 4 ms; the result is what a one-pass search gives.
scenarios.frame_list_search_big = function()
    local clock = FakeClock()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    settle(ns)
    local parent = CreateFrame("Frame", nil, UIParent)
    parent:SetSize(600, 400)
    local list = ns.Style.List(parent, { search = true })
    local made = 0
    local function make(i)
        made = made + 1
        clock.ms = clock.ms + 0.05       -- formatting a row costs time in the game
        return { text = "Item " .. i .. (i % 7 == 0 and " copper" or " linen"), cols = { tostring(i) } }
    end
    local rows = {}
    for i = 1, 3000 do rows[i] = ns.Data.Row(make, i, { id = i }) end
    list:SetItems(rows)
    local drawn = made
    local t0 = clock.ms
    list.searchBox:SetText("coppe")
    local onChange = list.searchBox:GetScript("OnTextChanged")
    if onChange then onChange(list.searchBox, true) end
    local click = clock.ms - t0
    check(made - drawn < 100, "the key press formats no more than a screenful: " .. (made - drawn))
    check(click <= 4.0, "the key press at most 4 ms: " .. string.format("%.2f", click))
    local worst = 0
    for _ = 1, 2000 do
        if not ns.Data.Busy() and #list.items < 1000 then break end
        worst = math.max(worst, frameCost(clock))
    end
    MOCK.RunTimers()
    check(#list.items == 428, "every copper row found: " .. #list.items)
    check(worst <= 4.0, "worst frame at most 4 ms: " .. string.format("%.2f", worst))
    -- The next key press filters at once (the rows are read).
    list.searchBox:SetText("copper")
    if onChange then onChange(list.searchBox, true) end
    check(#list.items == 428, "the next letter at once: " .. #list.items)
    debugprofilestop = nil
end
