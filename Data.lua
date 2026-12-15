-- TALOD - Data: how the addon's logs reach the windows. Every kind of
-- data (economy, prices, guild, fishing, gear, skills, crafts) is a source
-- with a version; the module that writes it calls Data.Changed(name), the
-- windows that show it watch it (Data.Window), and their lists are built
-- through Data.List: kept until a source or the view's filters change, rows
-- formatted only when they scroll into view, redraws from game events at
-- most once a second. Walking a 5000-entry log on every loot is what made
-- the big windows lag. Big builds also run in the background (below), so
-- the first open after login and the open after a full scan do not stall.

local ADDON_NAME, ns = ...
local Style = ns.Style
local HEX = Style.HEX

local Data = {}
ns.Data = Data

---------------------------------------------------------------------------
-- Background work
---------------------------------------------------------------------------
-- A build over a few thousand items (a desk plan per ladder after a full
-- scan, every price in the Market) is a visible hitch when a window does it
-- in the frame it opens. Jobs run in a coroutine a few milliseconds per
-- frame instead, never in combat:
--  * warm-up: a while after login, each window's opts.prebuild (its frames)
--    and opts.warm (the memos its first tab reads) from Data.Window;
--  * revalidation: a memo whose last build was slow, asked for by an open
--    window after its key changed or its maxAge passed, gives the window
--    the value it had and is rebuilt here; the window redraws when it is.
-- Builds pause at Data.Step (Data.Memo and Data.List's add call it). It must
-- never be reached through pcall: Lua 5.1 cannot yield across one.
-- Per frame. The frame rule is 4 ms: a slice ends a little past its budget
-- (one step), so the budget is set under it. A stretch between two steps can
-- be 2 ms on a big save (one item's statistics over a long price history, or
-- the garbage collector's share of what a stretch allocates), so half.
local BUDGET_MS = 2
-- Jobs a window waits on (a big list's sort, its rows read ahead): the same.
Data.UI_BUDGET = 2
-- What building one of a window's views (or its title bar) may take on a big
-- save: the `expect` of the Data.Step before one (it measured 1-1.7 ms).
Data.VIEW_MS = 1.5
local START_MS = 1      -- a slice this old starts no further job
local PREBUILD_MS = 1.5  -- a window prebuild's share of a frame (its pieces are big and few)
local SLOW_MS = 8       -- a build this slow is rebuilt in the background
local WARM_DELAY = 5    -- seconds after login before the warm-up
local WARM_TRIES = 3    -- a warm-up whose data keeps changing under it gives up (the window builds on open)

-- Milliseconds, or nil without debugprofilestop (the test mock): every
-- build then counts as fast and jobs run to the end in one frame.
local function Clock() return debugprofilestop and debugprofilestop() or nil end
Data.Clock = Clock

---------------------------------------------------------------------------
-- Timings (/talod perf)
---------------------------------------------------------------------------
-- The slowest work seen this session, measured in the client: what a frame
-- costs there (widgets, the game's Lua, other addons' garbage) is what the
-- offline tests cannot show. kind: "redraw", "build", "background",
-- "event", "tick"; name: what ran. Not saved.
local timings = {}

function Data.Time(kind, name, ms)
    if not ms then return end
    local byName = timings[kind]
    if not byName then byName = {} timings[kind] = byName end
    local t = byName[name]
    if not t then t = { n = 0, total = 0, max = 0 } byName[name] = t end
    t.n, t.total = t.n + 1, t.total + ms
    if ms > t.max then t.max = ms end
end

-- { { kind, name, n, avg, max } }, slowest single run first.
function Data.Timings()
    local out = {}
    for kind, byName in pairs(timings) do
        for name, t in pairs(byName) do
            if type(name) == "table" then
                -- A window: named after its module in ns (MarketUI, GuildUI...).
                local label = "?"
                for k, v in pairs(ns) do if v == name then label = k break end end
                name = label
            end
            out[#out + 1] = { kind = kind, name = tostring(name), n = t.n, avg = t.total / t.n, max = t.max }
        end
    end
    table.sort(out, function(a, b) return a.max > b.max end)
    return out
end

function Data.ResetTimings() wipe(timings) end

---------------------------------------------------------------------------
-- Whole frames (/talod perf frames)
---------------------------------------------------------------------------
-- The timings above are per piece of work: a slice and a redraw in one frame
-- each look fine, and a hitch from the collector or another addon is not
-- there at all. While watching (off until asked; nothing saved), every frame's
-- whole length (the game's elapsed between frames) is kept as the worst per
-- second for WATCH_KEEP seconds, with the addon's own share of it (the work
-- the addon's entry points timed in that frame: events, ticks, background
-- slices, redraws, the Loot page's staged fills) and the page that was open.
local WATCH_KEEP = 300
-- { buckets = { [second] = { ms, share, page, maxShare } }, at / share (the frame the share is
-- for: its GetTime, one value per frame), prevAt / prevShare (the frame before), seen (the
-- frame of the watcher's last run), depth, since }
local watch
local watcher

-- The share is kept per frame (GetTime): the watcher's elapsed is the length of the frame
-- before its own, and it is paired with that frame's share whichever OnUpdate ran first
-- (the game does not say in what order frames get theirs).
local function AddShare(w, ms)
    local now = GetTime()
    if w.at ~= now then
        w.prevAt, w.prevShare = w.at, w.share
        w.at, w.share = now, 0
    end
    w.share = w.share + ms
end

-- Around one of the addon's entry points: its time counts as the addon's
-- share of the frame (nested entries once). Clock reads only while watching.
function Data.SpendBegin()
    if not watch then return nil end
    watch.depth = watch.depth + 1
    return watch.depth == 1 and Clock() or false
end
function Data.SpendEnd(t0)
    if t0 == nil or not watch then return end
    watch.depth = math.max(0, watch.depth - 1)
    if t0 then
        local t1 = Clock()
        if t1 then AddShare(watch, t1 - t0) end
    end
end

-- fn wrapped so its time counts in the share (hooks, chat filters, timers the game calls).
-- Not watching: one check, then fn.
local function SpendRet(t0, ...)
    Data.SpendEnd(t0)
    return ...
end
function Data.Spending(fn)
    return function(...)
        if not watch then return fn(...) end
        return SpendRet(Data.SpendBegin(), fn(...))
    end
end

local function WatchFrame(_, elapsed)
    local w = watch
    if not w then return end
    local now = GetTime()
    local last = w.seen
    w.seen = now
    -- Between frames no entry point is running: an entry that errored before its end
    -- must not keep the next frames' share at nothing.
    w.depth = 0
    if not last or last == now then return end
    local ms = (elapsed or 0) * 1000
    local share = (w.at == last and w.share) or (w.prevAt == last and w.prevShare) or 0
    local sec = math.floor(last)
    local b = w.buckets[sec]
    if not b then
        b = { ms = 0, share = 0, maxShare = 0 }
        w.buckets[sec] = b
        local old = sec - WATCH_KEEP
        for s in pairs(w.buckets) do if s < old then w.buckets[s] = nil end end
    end
    if ms > b.ms then
        b.ms, b.share = ms, share
        b.page = ns.Nav and ns.Nav.CurrentPage and ns.Nav.CurrentPage() or nil
    end
    if share > b.maxShare then b.maxShare = share end
end

-- Starts (true) or stops (false) watching whole frames; nil: whether it is on.
function Data.WatchFrames(on)
    if on == nil then return watch ~= nil end
    if on and not watch then
        watch = { buckets = {}, share = 0, depth = 0, since = GetTime() }
        watcher = watcher or CreateFrame("Frame")
        watcher:SetScript("OnUpdate", WatchFrame)
        watcher:Show()
    elseif not on and watch then
        watch = nil
        if watcher then watcher:SetScript("OnUpdate", nil) watcher:Hide() end
    end
    return watch ~= nil
end

-- Over the last `seconds` (default 60): the worst frame { ms, share, page, at },
-- the frame with the largest addon share { ms = share, at, page }, and the
-- seconds watched; nil when not watching.
function Data.FrameReport(seconds)
    local w = watch
    if not w then return nil end
    seconds = tonumber(seconds) or 60
    local now = GetTime()
    local from = math.floor(now) - seconds
    local worst, mine = nil, nil
    local rows = {}
    for sec, b in pairs(w.buckets) do
        if sec >= from then
            rows[#rows + 1] = { at = sec, ms = b.ms, share = b.share, page = b.page, maxShare = b.maxShare }
            if not worst or b.ms > worst.ms then worst = rows[#rows] end
            if not mine or b.maxShare > mine.maxShare then mine = rows[#rows] end
        end
    end
    table.sort(rows, function(a, b) return a.ms > b.ms end)
    return { worst = worst, mine = mine, rows = rows, watched = math.min(seconds, now - w.since), now = now }
end

local jobs, queued = {}, {}   -- waiting jobs in order; name -> job
local seq = 0                 -- the order jobs were asked for in (job.seq)
local current                 -- the job being run (it may span frames)
local thread, sliceEnd        -- its coroutine while resumed; when its slice ends
local startAt = math.huge     -- set at login
local drawing                 -- a Data.Window window is redrawing: true, or "ready" (redraw after rebuilds)
local drawingSources          -- that window's sources
local windows = {}            -- Data.Window windows' redraws for rebuilt data
local landed = {}             -- memo names rebuilt since the last "ready" redraw
local driver
local RunToEnd                -- below

-- Where a build may pause: when it runs as a job and its slice is used up,
-- or would be by the time the next step is over (a step as long as the last
-- one), so a slice ends inside its budget rather than one step past it.
-- Data.TEST_YIELD (the offline harness's yielding mode, no clock there):
-- every step yields and the job is resumed at once, so a yield reached
-- through pcall / xpcall fails in the tests as it would on a slow frame.
-- expect (optional, ms): how long the stretch after this step may take when
-- the last one says nothing of it (the next of a window's views to build): the
-- slice ends here unless that much is left. Never in a slice that has barely
-- started, so a stretch longer than the budget still gets its turn.
-- Returns true when it paused (the walk goes on in a later frame).
local stepAt
-- Inside a pcall a pause would be an error (Lua 5.1 cannot yield across it) and the call would
-- fail: a caller that wraps work in pcall holds the pause points meanwhile (Data.HoldSteps).
local held = 0
function Data.HoldSteps(n)
    held = math.max(0, held + n)
    return true
end
local sliceStart                -- when this frame's slice started
local EXPECT_AFTER = 0.25       -- ms of a slice used before `expect` can end it
function Data.Step(expect)
    if held > 0 then return end
    if thread and coroutine.running() == thread then
        if not sliceEnd then
            if Data.TEST_YIELD then coroutine.yield() return true end
            return
        end
        local t = Clock()
        if not t then return end
        local gap = stepAt and (t - stepAt) or 0
        if expect and expect > gap and sliceStart and t - sliceStart >= EXPECT_AFTER then gap = expect end
        stepAt = t
        if t + gap >= sliceEnd then
            stepAt = nil
            coroutine.yield()
            return true
        end
    end
end

-- A job that keeps its own smaller share of a frame (the version check's
-- signature steps) gives up its turn here: the other jobs run in the rest of
-- this frame's slice, and it goes on from where it stopped in a later frame
-- (never twice in one frame), in its turn: ahead of the jobs asked for after
-- it, even one that started meanwhile and has not ended.
local PAUSE = {}
function Data.Pause()
    if thread and coroutine.running() == thread then coroutine.yield(PAUSE) end
end

-- True while a job of that name is waiting, running or paused.
function Data.Pending(name) return queued[name] ~= nil end

local function Versions(names)
    local parts = {}
    for i, name in ipairs(names) do parts[i] = tostring(Data.Version(name)) end
    return table.concat(parts, ",")
end

-- job = { name, run, sources (dropped when one changes after the request:
-- its key is out of date, and a walk it paused may meet new keys), again
-- (start over instead: the warm-up; a revalidation is asked for again by the
-- next redraw), done (after a finished run) }.
local function Queue(job)
    job.versions = Versions(job.sources or {})
    local old = queued[job.name]
    if old then
        -- Not started yet: the newest request replaces it (a newer key). A
        -- paused one that had started (opts.paused) starts over with the new
        -- request. One that gave up its turn (Data.Pause) is started and left
        -- to finish, like the running one: the request runs after it.
        if old ~= current and not old.yielded then
            for k, v in pairs(job) do old[k] = v end
            old.thread = nil
        elseif old.thread and coroutine.running() == old.thread then
            -- Asked from inside the running job itself (its last steps start
            -- the next one): queued once this one has ended, never dropped.
            old.follow = job
        else
            -- Asked again while it runs (its data changed, a page redrew): kept,
            -- and queued once this one ends or is dropped. Ignoring it left a
            -- page on "Loading..." when the running one was then dropped.
            old.newer = job
        end
        return
    end
    queued[job.name] = job
    seq = seq + 1
    job.seq = seq
    jobs[#jobs + 1] = job
    if driver then driver:Show() end
end

-- Back in line by when it was asked for: ahead of every job asked for after it.
local function InLine(job)
    for i, j in ipairs(jobs) do
        if (j.seq or 0) > (job.seq or 0) then table.insert(jobs, i, job) return end
    end
    jobs[#jobs + 1] = job
end

local function Finish(job)
    current, queued[job.name] = nil, nil
    job.thread, job.yielded = nil, nil
end

-- Once the queue is empty, open windows redraw with what was rebuilt: from
-- the next frame on, one open window per frame. A redraw in the frame of the
-- last job, or every open window in one frame, went past the budget. They
-- also redraw to ask again for a Data.Lazy rebuild that was dropped (its data
-- changed under it): nothing else may come to ask, and the page would keep
-- the old value.
-- True while more windows wait for their turn.
local redrawAt                -- the last window redrawn for what landed (nil: start over)
local landing = false         -- inside Landed's own redraw (the runner's slice, with no job in it)
local askAgain = false
local function Landed()
    if not next(landed) and not askAgain then return false end
    -- A new round takes the ask; one raised during the round asks once more.
    if not redrawAt then askAgain = false end
    local i = redrawAt or 0
    while i < #windows do
        i = i + 1
        landing = true
        local ok, drew = pcall(windows[i])
        landing = false
        if not ok then ns.SafeCall(error, drew, 0) end
        if ok and drew then
            redrawAt = i
            if i < #windows then return true end
        end
    end
    redrawAt = nil
    wipe(landed)
    return false
end

-- One frame's work: the runner's slice is not the only work of the addon in a frame. A window's
-- staged fill (the Loot page's parts drawn a frame later, a list's rows) or a redraw from a click
-- can land in the same frame, and each was within its own budget while the two together went
-- past 4 ms (an item pane's 3 ms redraw beside the groups index's 1.5 ms slice). So that work
-- counts itself here (Data.WorkBegin / WorkEnd), the runner starts no slice in a frame that has
-- used FRAME_FULL_MS already and gives a slice only what is left of its budget, and a staged
-- fill that finds the runner's slice in its frame waits for the next frame (Data.Yield), which
-- the runner then leaves to it, whichever of the two the game runs first.
local FRAME_FULL_MS = 1
-- A staged fill or a redraw for changed data does not start in a frame that has used this much
-- already: it waits for the next one (Data.Yield). Its own cost (a redraw is up to 3 ms) then fits.
local ROOM_MS = 0.8
Data.ROOM_MS = ROOM_MS
local usedAt, usedMs = nil, 0  -- the frame (GetTime) and what the addon's counted work used in it
local yieldAt                  -- the frame in which a staged fill asked for the next one
local workDepth = 0
local workT0, workAt            -- the outermost piece of work now running: its start, its frame
local afterList, afterAt        -- Data.AfterFrame
local frameLess = 0            -- what the frame had used when the runner's slice started
local sliceAt                  -- the frame (GetTime) the runner's slice (or what a job left for this frame) is running in

function Data.FrameAdd(ms)
    local now = GetTime()
    if usedAt ~= now then usedAt, usedMs = now, 0 end
    usedMs = usedMs + (ms or 0)
end

-- Milliseconds of the addon's counted work in this frame so far, the piece still running
-- included: a finished job's `done` runs inside the runner's slice, and a redraw it asked for
-- there saw an empty frame (the slice is added only at its end) and was drawn on top of it.
function Data.FrameUsed()
    local now = GetTime()
    local ms = usedAt == now and usedMs or 0
    if workT0 then
        -- A piece that errored before its end is not this frame's.
        if workAt ~= now or workDepth == 0 then
            workT0 = nil
        else
            local t = Clock()
            if t then ms = ms + (t - workT0) end
        end
    end
    return ms
end

-- A staged fill waits for the next frame: the runner leaves that frame to it.
function Data.Yield() yieldAt = GetTime() end

-- Around a piece of work outside the runner (nested pieces count once).
function Data.WorkBegin()
    workDepth = workDepth + 1
    if workDepth > 1 then return false end
    workT0, workAt = Clock(), GetTime()
    return workT0 or false
end
function Data.WorkEnd(t0)
    workDepth = math.max(0, workDepth - 1)
    if t0 then
        workT0 = nil
        local t1 = Clock()
        if t1 then Data.FrameAdd(t1 - t0) end
    end
end

-- fn on the next frame, before that frame's slice: for what a finished job's done callback would
-- otherwise do in the frame of its last slice (the simulator starting its next run). Without a
-- clock (the test mock) it runs at once.
afterList = {}
function Data.AfterFrame(fn)
    if not Clock() then return fn() end
    afterList[#afterList + 1] = fn
    afterAt = afterAt or GetTime()
    if driver then driver:Show() end
end

-- A job's own per-frame budget (opts.budget: ms, or a function returning
-- ms); nil = the shared BUDGET_MS.
local function JobBudget(job)
    local b = job.budget
    if type(b) == "function" then
        local ok, v = pcall(b)
        b = ok and v or nil
    end
    return type(b) == "number" and b > 0 and b or nil
end

local slices = 0   -- counts slices: a job that paused in this one is not resumed in it again

local function RunSlice()
    drawing = nil
    if InCombatLockdown and InCombatLockdown() then return end
    -- Before the warm-up's start only jobs that cannot wait run (opts.early:
    -- Sell junk sorting your bags at a vendor opened right after login).
    local warming = GetTime() < startAt
    if warming and not (current and current.early) then
        local found
        for i, j in ipairs(jobs) do
            if j.early then found = i break end
        end
        if not found then return end
        if found > 1 then table.insert(jobs, 1, table.remove(jobs, found)) end
    end
    slices = slices + 1
    -- A job that gave up its turn (Data.Pause) in an earlier frame goes on
    -- before a job asked for after it, even one in the middle of its walk:
    -- that one waits in line, started (never restarted or replaced).
    if current then
        for _, j in ipairs(jobs) do
            if j.pausedIn and j.pausedIn < slices and (j.seq or 0) < (current.seq or 0) and (not warming or j.early) then
                current.yielded = true
                InLine(current)
                current = nil
                break
            end
        end
    end
    local t0 = Clock()
    sliceStart = t0
    sliceEnd = t0 and (t0 + BUDGET_MS - frameLess)
    local last = t0   -- for /talod perf: the slice's own clock reads, no extra ones
    local skipped = 0 -- paused jobs passed over this frame
    local worked      -- a job ran in this slice
    while true do
        local ran
        local job = current
        if not job then
            if not jobs[1] then
                -- Nothing left to build: from the next frame on, one window
                -- per frame redraws with what landed.
                -- A redraw may queue a job (a slow memo, a list's sort): the
                -- driver stays shown for it (a hidden frame gets no OnUpdate).
                if not worked and not Landed() and not jobs[1] and not current then driver:Hide() end
                return
            end
            -- A job's first stretch before it can pause (a window's frames,
            -- a memo's setup) may take ms: after another job ran, the next
            -- one waits for a fresh slice unless this one is still young.
            if worked and t0 and Clock() - t0 >= START_MS then return end
            -- The first in line, passing over a job that gave up its turn in
            -- this slice (Data.Pause): it goes on next frame, never twice in one.
            local at
            for i, j in ipairs(jobs) do
                if j.pausedIn ~= slices and (not warming or j.early) then at = i break end
            end
            if not at then return end
            job = table.remove(jobs, at)
            job.yielded, job.pausedIn = nil, nil
            current = job
            if not job.thread then
                if job.again then job.versions = Versions(job.sources or {}) end
                job.thread = coroutine.create(job.run)
            end
        end
        -- A paused job (opts.paused: one that must wait a while) keeps its
        -- place in its own walk and waits at the back; the jobs behind it run.
        local okPaused, isPaused = true, false
        if job.paused then okPaused, isPaused = pcall(job.paused) end
        if okPaused and isPaused then
            current = nil
            jobs[#jobs + 1] = job
            skipped = skipped + 1
            if skipped >= #jobs then return end
            job = nil
        elseif t0 then
            -- Its own budget (or the shared one), counted from the start of
            -- this frame's slice: a job behind a big-budget one gets no more
            -- than its own.
            sliceEnd = t0 + (JobBudget(job) or BUDGET_MS) - frameLess
        end
        if job and Versions(job.sources or {}) ~= job.versions then
            -- Its data changed since it was asked for, or while it was
            -- paused: a table it was walking may have new keys, and `next`
            -- cannot go on over those.
            Finish(job)
            -- A source that changes every second (a scan) would restart it
            -- forever: garbage every frame for nothing.
            job.tries = (job.tries or 0) + 1
            if job.again and job.tries < WARM_TRIES then Queue(job) end
            if job.lazy then askAgain = true end
            if job.follow then local nx = job.follow job.follow = nil Queue(nx) end
            if job.newer then
                -- The request made meanwhile is the current one.
                local nx = job.newer
                job.newer = nil
                Queue(nx)
            elseif job.done and (job.doneAlways or job.dropDone) then
                -- A caller waiting on it hears that it ended (it asks again;
                -- dropDone: told on a drop, not after an error, which would
                -- only fail again).
                ns.SafeCall(job.done)
            end
            job = nil
        end
        if job then
            thread = job.thread
            -- The first step's gap counts from here: a piece before it (no step yet in
            -- this slice) predicts the next one as well as any later step does.
            stepAt = t0 and Clock() or nil
            ran, worked = job.name, true
            local ok, err = coroutine.resume(thread)
            while ok and Data.TEST_YIELD and not sliceEnd and coroutine.status(thread) == "suspended" do
                ok, err = coroutine.resume(thread)
            end
            thread = nil
            if ok and err == PAUSE and coroutine.status(job.thread) == "suspended" then
                -- It gives up its turn: back in line by when it was asked for (ahead of the jobs asked for after
                -- it), still queued (Data.Pending), resumed in a later frame from its own coroutine (no pcall between resume and yield).
                -- The rest of this slice goes to the jobs behind it.
                current, job.yielded, job.pausedIn = nil, true, slices
                InLine(job)
                if driver then driver:Show() end
                job = nil
            elseif not ok then
                Finish(job)
                ns.SafeCall(error, "background " .. job.name .. ": " .. tostring(err), 0)
                if job.follow then local nx = job.follow job.follow = nil Queue(nx) end
                -- A caller waiting on the job hears of its end either way.
                if job.done and job.doneAlways then ns.SafeCall(job.done) end
                if job.newer then local nx = job.newer job.newer = nil Queue(nx) end
            elseif coroutine.status(job.thread) == "dead" then
                Finish(job)
                if job.follow then local nx = job.follow job.follow = nil Queue(nx) end
                if job.done then ns.SafeCall(job.done) end
                if job.newer then local nx = job.newer job.newer = nil Queue(nx) end
                -- The last one: the windows redraw from the next frame on
                -- (Data.Busy stays true until they have).
                if not jobs[1] then return end
            end
        end
        local t = Clock()
        if ran and last and t and t - last >= 1 then Data.Time("background", ran, t - last) end
        last = t
        if not t or t >= sliceEnd then return end
        -- It paused because its next stretch would pass the end (Data.Step):
        -- resumed now, it would run that stretch anyway.
        if job and job.thread and coroutine.status(job.thread) == "suspended" then return end
    end
end

driver = CreateFrame("Frame")
driver:Hide()
driver:SetScript("OnUpdate", function()
    workDepth, held, workT0 = 0, 0, nil
    local now = GetTime()
    -- What a finished job left for the next frame (Data.AfterFrame) runs first; the slice gets what
    -- is left of the frame.
    if afterList[1] and afterAt ~= now then
        local list = afterList
        afterList, afterAt = {}, nil
        local spend = watch and Data.SpendBegin()
        local work = Data.WorkBegin()
        -- A redraw asked for in here waits for a frame of its own, as one asked for in a slice does.
        sliceAt = now
        for _, fn in ipairs(list) do ns.SafeCall(fn) end
        sliceAt = nil
        Data.WorkEnd(work)
        if spend ~= nil then Data.SpendEnd(spend) end
    end
    if yieldAt and yieldAt ~= now then
        -- A staged fill waited in the frame before: this frame is its.
        yieldAt = nil
        return
    end
    local used = Data.FrameUsed()
    if used >= FRAME_FULL_MS then return end
    local spend = watch and Data.SpendBegin()
    local work = Data.WorkBegin()
    frameLess, sliceAt = used, now
    RunSlice()
    frameLess, sliceAt = 0, nil
    Data.WorkEnd(work)
    if spend ~= nil then Data.SpendEnd(spend) end
end)

-- Runs fn() as a background job (replacing one of that name not started
-- yet), dropped when one of `sources` changes before it is done. For a
-- module's own long walk: put Data.Step() in its loops.
-- opts (optional): budget = ms per frame for this job (or a function giving
-- them; default BUDGET_MS), paused = function() -> true while the job must
-- wait (it resumes where it stopped; other jobs run meanwhile), done =
-- function called once the job has ended and left the queue (also after an
-- error, or when dropped because its data changed; not when cancelled), so it
-- may queue a job of the same name; early = runs before the warm-up's start
-- too (work a player is waiting on, like Sell junk at a vendor).
function Data.Background(name, fn, sources, opts)
    Queue({ name = name, run = fn, sources = sources, budget = opts and opts.budget, paused = opts and opts.paused,
        done = opts and opts.done, doneAlways = opts and opts.done and true or nil, early = opts and opts.early })
end

-- "running" (resumed this frame or mid-walk), "waiting" (queued) or nil.
function Data.JobState(name)
    local job = queued[name]
    if not job then return nil end
    return (job == current or job.thread) and "running" or "waiting"
end

-- Drops a job of that name, started or not (its walk ends where it paused).
function Data.Cancel(name)
    local job = queued[name]
    if not job then return false end
    for i = #jobs, 1, -1 do if jobs[i] == job then table.remove(jobs, i) end end
    if current == job then current = nil end
    queued[name] = nil
    job.thread = nil
    return true
end

-- A started job paused between slices, run to its end now (a window opened
-- while its frames were being built: the rest are built first, in the click).
local prebuilds = {}
function RunToEnd(job)
    if queued[job.name] ~= job or not job.thread or coroutine.status(job.thread) ~= "suspended" then return end
    if thread ~= nil then return end          -- from inside a job: it finishes in its own slices
    local wasEnd = sliceEnd
    thread, sliceEnd, stepAt = job.thread, nil, nil
    local ok, err = true, nil
    while ok and coroutine.status(job.thread) == "suspended" do ok, err = coroutine.resume(job.thread) end
    thread, sliceEnd = nil, wasEnd
    for i = #jobs, 1, -1 do if jobs[i] == job then table.remove(jobs, i) end end
    if current == job then current = nil end
    queued[job.name], job.thread = nil, nil
    if not ok then ns.SafeCall(error, "background " .. job.name .. ": " .. tostring(err), 0) end
    if job.done then ns.SafeCall(job.done) end
end

-- Every window build paused mid-way finished now (Nav.Go, before a page opens).
function Data.FinishBuilds()
    for _, job in ipairs(prebuilds) do RunToEnd(job) end
end

-- The name of the job being run (inside its slice), or nil.
function Data.Running() return current and current.name or nil end

-- True while background work is waiting or running.
function Data.Busy() return current ~= nil or #jobs > 0 or next(landed) ~= nil or afterList[1] ~= nil end

-- True while a background job of that name waits or runs.
function Data.Queued(name) return queued[name] ~= nil end

-- True inside a background job's own thread (its walk may yield there).
local function InJob() return thread ~= nil and coroutine.running() == thread end
Data.InJob = InJob

-- Watchers called from inside a job's thread would redraw there, and a
-- redraw reads memos, whose Data.Step may yield: through the redraw's
-- xpcall that is an error ("attempt to yield across a C-call boundary") and
-- a half-drawn window. Changes made by a job tell their watchers on the next
-- frame instead, outside the thread.
local deferred, deferList, flushAsked = {}, {}, false
local function Flush()
    flushAsked = false
    local list = deferList
    deferred, deferList = {}, {}
    for _, name in ipairs(list) do Data.Notify(name) end
end
local function Defer(name)
    if not deferred[name] then
        deferred[name] = true
        deferList[#deferList + 1] = name
    end
    if flushAsked then return end
    flushAsked = true
    if C_Timer and C_Timer.After then ns.After(0, Flush) end
end

---------------------------------------------------------------------------
-- Memo and coalesced calls
---------------------------------------------------------------------------
-- Derived data (totals, merged histories, sorted rows) kept until `key`
-- changes, or `maxAge` seconds pass when given (for what the key cannot see,
-- like "days ago" moving on). Callers must not change the result.
local memo, serial = {}, 0
local lazy = {}     -- [memo name] = ms: rebuilt in the background once a build took this long (Data.Lazy)

-- A memo an open window shows that is rebuilt on every event (a reply on
-- Recruit > Invited): once a build of it took `ms` or more, an open window
-- keeps the value it had and the new one comes from the background in steps,
-- so the event's frame stays within the budget even when one build is under
-- SLOW_MS. A quick build (a short list) stays in place.
local LAZY_MS = 2
function Data.Lazy(name, ms) lazy[name] = ms or LAZY_MS end

local function Make(name, key, build)
    serial = serial + 1
    local mine, t0 = serial, Clock()
    local value = build()
    local t1 = Clock()
    -- Item-keyed memos are thousands of names: only builds worth a look.
    if t0 and t1 and t1 - t0 >= 1 then Data.Time("build", name, t1 - t0) end
    local c = memo[name]
    -- A window built the same thing while this job was paused: keep that
    -- one, callers may already hold it.
    if c and c.key == key and c.serial > mine then return c.value end
    memo[name] = { key = key, at = GetTime(), value = value, serial = mine,
        slow = t0 ~= nil and t1 ~= nil and t1 - t0 >= (lazy[name] or SLOW_MS) }
    return value
end

-- srcs: the sources the value comes from (default: the open window's); a
-- background rebuild is dropped only when one of these changes under it.
function Data.Memo(name, key, build, maxAge, srcs)
    Data.Step()
    local c = memo[name]
    if c and c.key == key and (not maxAge or GetTime() - c.at < maxAge) then return c.value end
    -- A slow build an open window asks for again: the value it had now, the
    -- new one from the background. One whose key moved on again as soon as
    -- it landed is built here: a key that never holds must not loop.
    if c and c.slow and drawing and not (drawing == "ready" and landed[name]) then
        Queue({ name = "memo:" .. name, sources = srcs or drawingSources, lazy = lazy[name] ~= nil,
            run = function() Make(name, key, build) end, done = function() landed[name] = true redrawAt = nil end,
            dropDone = true })
        return c.value
    end
    return Make(name, key, build)
end

-- The value a memo holds now, built or not for the current key; nil when it
-- was never built. For status lines read on every redraw: they must not start
-- a slow build that the warm-up after login does in the background.
function Data.Peek(name)
    local c = memo[name]
    return c and c.value or nil
end

-- A memo built only in the background: its value when built for `key` (and
-- younger than maxAge), else nil while a job builds it (asked for in a
-- window's redraw: the open windows redraw when it lands; done(value), when
-- given, runs then too). For counts a page shows that would otherwise walk a
-- whole store in the click. Without a clock (the test mock) it is built at
-- once. The second value: what it held for an older key, if any.
function Data.Later(name, key, build, maxAge, done, sources)
    local c = memo[name]
    if c and c.key == key and (not maxAge or GetTime() - c.at < maxAge) then return c.value end
    if not Clock() or InJob() then return Make(name, key, build) end
    local forWindow = drawing ~= nil
    Queue({ name = "memo:" .. name, sources = sources or drawingSources,
        run = function()
            -- Another job may have built it for this key meanwhile.
            local m = memo[name]
            if m and m.key == key and (not maxAge or GetTime() - m.at < maxAge) then return end
            Make(name, key, build)
        end,
        done = function()
            if forWindow then
                landed[name] = true
                redrawAt = nil
            end
            if done then local m = memo[name] done(m and m.value) end
        end, dropDone = true })
    return nil, c and c.value
end

-- True when the memo holds a value built for `key` (and younger than maxAge):
-- Data.Memo would return it without a build.
function Data.Has(name, key, maxAge)
    local c = memo[name]
    return c ~= nil and c.key == key and (not maxAge or GetTime() - c.at < maxAge)
end

-- Drops every memo whose name starts with `prefix` (all of them without one).
function Data.Forget(prefix)
    for name in pairs(memo) do
        if not prefix or name:sub(1, #prefix) == prefix then memo[name] = nil end
    end
end

-- fn wrapped so that calls run it at most once per `gap` seconds: the first
-- right away, the rest folded into one call when the gap is over.
function Data.Coalesce(fn, gap)
    local last, pending = nil, false
    return function()
        if pending then return end
        local now = GetTime()
        local wait = last and (last + gap - now) or 0
        if wait <= 0 or not (C_Timer and C_Timer.After) then
            last = now
            fn()
            return
        end
        pending = true
        ns.After(wait, function()
            pending = false
            last = GetTime()
            fn()
        end)
    end
end

---------------------------------------------------------------------------
-- Sources
---------------------------------------------------------------------------
local sources = {}

local function Get(name)
    local s = sources[name]
    if not s then
        s = { version = 0, watchers = {} }
        sources[name] = s
    end
    return s
end

-- Declares a source. opts.sig() -> string: a cheap look at the data (counts,
-- the newest entry) so a write that forgot Data.Changed still shows.
function Data.Source(name, opts)
    local s = Get(name)
    if opts and opts.sig then s.sig = opts.sig end
    return s
end

-- The data changed: lists built on it are rebuilt, windows showing it redraw.
-- Goes up with every change of any source (Navigation's kept page statuses).
local changes = 0
function Data.Serial() return changes end

function Data.Changed(name)
    local s = Get(name)
    s.version = s.version + 1
    changes = changes + 1
    if InJob() then return Defer(name) end
    for _, fn in ipairs(s.watchers) do ns.SafeCall(fn, name) end
end

-- Changed without telling the windows yet (one per price in a full scan);
-- Data.Notify once the batch is in.
function Data.Bump(name)
    local s = Get(name)
    s.version = s.version + 1
    changes = changes + 1
end

function Data.Notify(name)
    if InJob() then return Defer(name) end
    for _, fn in ipairs(Get(name).watchers) do ns.SafeCall(fn, name) end
end

function Data.Version(name) return Get(name).version end

function Data.Watch(name, fn)
    local w = Get(name).watchers
    w[#w + 1] = fn
end

-- A string that changes whenever one of these sources does.
function Data.Key(names)
    if type(names) == "string" then names = { names } end
    local parts = {}
    for _, name in ipairs(names or {}) do
        local s = Get(name)
        parts[#parts + 1] = name .. "#" .. s.version
        if s.sig then
            local ok, sig = pcall(s.sig)
            parts[#parts + 1] = ok and tostring(sig) or "?"
        end
    end
    return table.concat(parts, ";")
end

---------------------------------------------------------------------------
-- Windows and lists
---------------------------------------------------------------------------
-- Makes UI (with Refresh and IsShown) redraw when one of `names` changes,
-- only while it is open, at most once a second per source (a busy source,
-- like a scan every second, never holds back a rare one). opts.shows(name)
-- -> false skips a change the open tab does not show (a scan while on the
-- roster). Sets UI.RefreshSoon for other data-driven calls.
-- Background work (see above): opts.prebuild() creates the window's frames
-- and opts.warm() reads the memos its first tab shows, both a while after
-- login, so the first open is not the one that builds them. The warm-up
-- starts over when one of opts.warmSources (default: names) changes: name
-- only what it reads, never a source that changes every second. UI.Refresh is
-- wrapped: slow memos it reads are rebuilt in the background.
function Data.Window(UI, names, opts)
    opts = opts or {}
    local refresh, ready = UI.Refresh, false
    local RedrawNext
    local function WithStack(message)
        return tostring(message) .. "\n" .. (debugstack and debugstack(2, 12, 0) or "")
    end
    function UI.Refresh()
        -- Asked from inside a job's thread: drawn on a later frame (see Defer), one the
        -- runner's next slice is not in. The same for one asked in the runner's slice outside
        -- the thread (a finished job's `done`, what it left for the next frame): the slice
        -- and a redraw of up to 3 ms in one frame went past the frame rule.
        if InJob() or (sliceAt and not landing and sliceAt == GetTime() and Clock() and C_Timer and C_Timer.After) then
            RedrawNext()
            return
        end
        local was, wasSources = drawing, drawingSources
        drawing, drawingSources = ready and "ready" or true, names
        ready = false
        local spend = watch and Data.SpendBegin()
        local work = Data.WorkBegin()
        local t0 = Clock()
        -- Put back even when the redraw errors: a stuck flag would give
        -- every later caller (slash, tooltips) old values.
        local ok, err = xpcall(refresh, WithStack)
        Data.WorkEnd(work)
        if spend ~= nil then Data.SpendEnd(spend) end
        drawing, drawingSources = was, wasSources
        local t1 = Clock()
        if t0 and t1 then Data.Time("redraw", UI, t1 - t0) end
        if not ok then error(err, 0) end
    end
    -- A redraw for changed data (coalesced, from an event or a job's change) in a frame the
    -- runner's slice or another redraw has used, or asked for inside the slice itself (a
    -- finished job's `done`): on the next frame, which the runner leaves to it.
    local asked = false
    local function Redraw()
        if not UI.IsShown() then return end
        if Clock() and (sliceAt == GetTime() or Data.FrameUsed() >= ROOM_MS) and C_Timer and C_Timer.After then
            Data.Yield()
            RedrawNext()
            return
        end
        UI.Refresh()
    end
    local function Asked()
        asked = false
        Redraw()
    end
    -- A redraw a background job asks for once its result is in (UI.RefreshNext): after this
    -- frame, in a frame of its own; asked several times, drawn once.
    function RedrawNext()
        if not (C_Timer and C_Timer.After) or asked then return end
        asked = true
        ns.After(0, Asked)
    end
    UI.RefreshNext = RedrawNext
    UI.RefreshSoon = Data.Coalesce(Redraw, opts.gap or 1)
    for _, name in ipairs(names) do
        local soon = Data.Coalesce(Redraw, opts.gap or 1)
        Data.Watch(name, function(src)
            if UI.IsShown() and (not opts.shows or opts.shows(src)) then soon() end
        end)
    end
    -- True when it redrew.
    windows[#windows + 1] = function()
        if UI.IsShown() then
            ready = true
            UI.Refresh()
            return true
        end
        return false
    end
    local id = #windows
    if opts.prebuild then
        -- A window's frames are built a view at a time (its Build may pause
        -- between views): opened meanwhile, the rest is built first.
        -- A window's title bar and first view come in a slice of their own,
        -- not after other jobs in the same one (Data.Step's expect).
        local job = { name = "prebuild:" .. id, run = function() Data.Step(Data.VIEW_MS) opts.prebuild() end, budget = PREBUILD_MS }
        prebuilds[#prebuilds + 1] = job
        Queue(job)
        for _, k in ipairs({ "ShowPage", "Show", "Toggle" }) do
            local f = UI[k]
            if type(f) == "function" then UI[k] = function(...) RunToEnd(job) return f(...) end end
        end
    end
    -- opts.warmBudget: ms per frame for a warm-up nothing waits on whose
    -- walk is long on a big save (smaller slices, so a frame that also pays
    -- for something outside the addon's control, such as the Lua runtime
    -- growing its tables, stays under the frame rule).
    if opts.warm then
        Queue({ name = "warm:" .. id, run = opts.warm, sources = opts.warmSources or names, again = true,
            budget = opts.warmBudget })
    end
end


-- A row whose fields come from make(arg) when it is first drawn or searched
-- (Style.List calls `build`). `fields` are set now: what sorting or
-- filtering needs (time, id, header).
-- One shared build function (Style.List calls it once, then drops it): a
-- closure per row was garbage for every row of a big list on each rebuild.
-- every (seconds): the row is formatted again when drawn that long after its
-- last format (ages, late item names), without the list being rebuilt.
local function BuildRow(self)
    local make, arg = self._make, self._arg
    if self._gen then self._genAt = self._gen.v end
    if self._every then self._at = GetTime() end
    if not (self._every or self._gen) then self._make, self._arg = nil, nil end
    for k, v in pairs(make(arg)) do self[k] = v end
end

-- gen (optional): a shared { v = number }; moving v on formats every such row
-- again before it is next sorted, searched or drawn (Style.List).
function Data.Row(make, arg, fields, every, gen)
    local row = fields or {}
    row._make, row._arg, row.build = make, arg, BuildRow
    if every or gen then row._rebuild = BuildRow end
    if every then row._every = every end
    if gen then row._gen = gen end
    return row
end

-- Fills a Style.List from data, kept between redraws.
-- spec = {
--   name     unique memo name ("economy:transactions"),
--   sources  source names the rows come from,
--   key      the view's own filters (a value or a list: scope, range, sort...),
--   maxAge   seconds, when rows show ages ("5 min ago"),
--   build    function(add, raw) -> extra table or nil: add(arg, fields) a lazy
--            row made by spec.row(arg); raw(row) a ready row (headers),
--   row      function(arg) -> row fields,
--   empty    text when there are no rows,
--   after    function(extra) run inside the same build once the rows are in
--            (derived data that must change with them, e.g. groups),
--   soon     true: a build the current rows lack runs as a background job
--            (the build must step: add does, raw does not), the last rows
--            (or "Loading…") stay meanwhile and the window redraws when it
--            lands; extra.loading is then true,
-- }
-- Returns the extra table (counts, totals) with .rows.
local LOADING = { rows = {}, loading = true }
function Data.List(list, spec)
    local key = spec.key
    if type(key) == "table" then
        local parts = {}
        for i = 1, #key do parts[i] = tostring(key[i]) end
        key = table.concat(parts, "|")
    end
    local full = Data.Key(spec.sources) .. "|" .. tostring(key)
    local function Build()
        local rows = {}
        local function add(arg, fields)
            Data.Step()
            rows[#rows + 1] = Data.Row(spec.row, arg, fields)
        end
        local function raw(row) rows[#rows + 1] = row end
        local extra = spec.build(add, raw) or {}
        extra.rows = rows
        if spec.after then spec.after(extra) end
        return extra
    end
    if spec.soon and Clock() and not InJob() and not Data.Has(spec.name, full, spec.maxAge) then
        local job, name = "list:" .. spec.name, spec.name
        -- Always asked: a newer request (filters, data) replaces a waiting one
        -- or follows a running one.
        Queue({ name = job, sources = spec.sources,
            run = function() Data.Memo(name, full, Build, spec.maxAge, spec.sources) end,
            done = function() landed[name] = true redrawAt = nil end, dropDone = true, budget = Data.UI_BUDGET })
        local c = memo[name]
        local v = c and c.value
        if list then
            list:SetItems(v and #v.rows > 0 and v.rows or { { text = HEX.muted .. "Loading…|r" } })
        end
        if not v then return LOADING end
        local out = {}
        for k, x in pairs(v) do out[k] = x end
        out.loading = true
        return out
    end
    local v = Data.Memo(spec.name, full, Build, spec.maxAge, spec.sources)
    if list then
        -- The placeholder goes outside the memo: the kept table never changes.
        list:SetItems(#v.rows > 0 and v.rows or (spec.empty and { { text = HEX.muted .. spec.empty .. "|r" } } or {}))
    end
    return v
end

---------------------------------------------------------------------------
-- Bags (a live game read, not a log, but read by several modules per redraw)
---------------------------------------------------------------------------
-- { [itemID] = { n, link } } over bags 0-4 (Economy.ScanBags), shared: kept
-- until the bags change, a second at most. Economy reads its own copy (it
-- compares before and after each change). Callers must not change it.
function Data.Bags()
    return Data.Memo("bags", Data.Key("bags"), function()
        return (ns.Economy and ns.Economy.ScanBags and ns.Economy.ScanBags()) or {}
    end, 1)
end

-- Registered first (Data.lua loads before the modules), so the "bags"
-- source has moved on before any module handles the same event.
ns.RegisterModule("Data", {
    -- The warm-up waits for the loading screen and the other addons.
    init = function()
        startAt = GetTime() + WARM_DELAY
        if #jobs > 0 then driver:Show() end
    end,
    -- PLAYERBANKSLOTS_CHANGED: the bank's own slots (not a bag) count in
    -- GetItemCount(id, true), which profession plans read.
    events = { "BAG_UPDATE", "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED", "PLAYERBANKSLOTS_CHANGED" },
    onEvent = function() Data.Changed("bags") end,
})
