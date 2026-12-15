-- Data.Pause: a job that pauses gives up its turn, so the other background
-- jobs run while it waits; it goes on later from where it stopped, runs once,
-- and an error after a pause is still reported.
local scenarios, T = ...
local check = T.check

local function bootData()
    local ms = 0
    debugprofilestop = function() ms = ms + 0.25 return ms end   -- a clock that moves at every read
    MOCK.iface = 11509
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Tester", level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.Tick(0.3)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 30 do MOCK.Tick(0.25) end   -- past the warm-up delay
    for _ = 1, 4000 do
        if not ns.Data.Busy() then break end
        MOCK.Tick(0.25)
    end
    check(not ns.Data.Busy(), "warm-up jobs done")
    return ns
end

scenarios.data_pause_yields_turn = function()
    local ns = bootData()
    local D = ns.Data
    local steps, other, runs = 0, false, 0
    D.Background("test:pauser", function()
        runs = runs + 1
        for _ = 1, 10 do
            steps = steps + 1
            D.Pause()
        end
    end)
    D.Background("test:other", function() other = true end)
    MOCK.Tick(0.25)
    MOCK.Tick(0.25)
    check(other, "the other job ran while the first one was paused")
    check(steps < 10 and D.Pending("test:pauser"), "the paused job is still waiting: " .. steps)
    for _ = 1, 20 do MOCK.Tick(0.25) end
    check(steps == 10 and runs == 1, "it went on from where it stopped, once: " .. steps .. " / " .. runs)
    check(not D.Pending("test:pauser"), "then done")
    -- One pause per frame at most: a paused job is not resumed again in the same frame.
    local frames, seen = 0, {}
    D.Background("test:frames", function()
        for _ = 1, 3 do
            seen[#seen + 1] = GetTime()
            D.Pause()
        end
    end)
    for _ = 1, 6 do MOCK.Tick(0.25) end
    check(#seen == 3 and seen[1] ~= seen[2] and seen[2] ~= seen[3], "one step a frame")
    -- An error after a pause is reported, and the job is not run again.
    local tries = 0
    D.Background("test:fails", function()
        tries = tries + 1
        D.Pause()
        error("broken after a pause")
    end)
    for _ = 1, 6 do MOCK.Tick(0.25) end
    local log = TALODDB.errorLog or {}
    check(#log == 1 and tostring(log[1].message):find("broken after a pause", 1, true), "the error is reported")
    check(tries == 1 and not D.Pending("test:fails"), "and the job is not run again")
    TALODDB.errorLog = {}   -- this test's own error
    debugprofilestop = nil
end

-- A request for a job that gave up its turn neither restarts nor replaces it:
-- the started walk finishes once, and the newer request runs after it.
scenarios.data_pause_request_while_yielded = function()
    local ns = bootData()
    local D = ns.Data
    local first, second, order = 0, 0, {}
    D.Background("test:walk", function()
        first = first + 1
        for _ = 1, 5 do D.Pause() end
        order[#order + 1] = "first"
    end)
    MOCK.Tick(0.25)
    check(first == 1 and D.Pending("test:walk"), "the walk started and gave up its turn")
    D.Background("test:walk", function()
        second = second + 1
        order[#order + 1] = "second"
    end)
    for _ = 1, 20 do MOCK.Tick(0.25) end
    check(first == 1, "the started walk was not run again: " .. first)
    check(second == 1, "the newer request ran once: " .. second)
    check(order[1] == "first" and order[2] == "second", "in order: " .. table.concat(order, ","))
    check(not D.Pending("test:walk"), "then done")
    debugprofilestop = nil
end

-- A job that gave up its turn goes on in its turn, the frame after: ahead of a
-- long walk asked for after it, not behind it until that walk ends. The walk
-- it overtakes is neither restarted nor replaced (a request for it meanwhile
-- runs after it), each runs once, and the paused job steps once a frame.
scenarios.data_pause_turn_before_later_job = function()
    local ns = bootData()
    local D = ns.Data
    local pauserRuns, pauserSteps, stepFrames = 0, 0, {}
    local walkRuns, walkDone, walkSteps, newerRuns = 0, false, 0, 0
    local asked = false
    D.Background("test:check", function()
        pauserRuns = pauserRuns + 1
        for i = 1, 8 do
            pauserSteps = pauserSteps + 1
            stepFrames[#stepFrames + 1] = GetTime()
            -- From inside its turn, while the walk waits in line: a new request for the walk (at the
            -- first step that finds the walk started: this clock moves at every read, and how many
            -- reads a frame makes before the walk starts is the runner's business, not this test's).
            if not asked and D.Pending("test:walk") and D.JobState("test:walk") == "running" then
                asked = true
                D.Background("test:walk", function() newerRuns = newerRuns + 1 end)
            end
            D.Pause()
        end
    end)
    MOCK.Tick(0.25)
    check(pauserSteps == 1, "the check took its first step: " .. pauserSteps)
    -- A long walk asked for after it: about 40 frames of steps on this clock.
    D.Background("test:walk", function()
        walkRuns = walkRuns + 1
        for _ = 1, 160 do
            walkSteps = walkSteps + 1
            D.Step()
        end
        walkDone = true
    end)
    local frames = 0
    while pauserSteps < 8 and frames < 200 do
        MOCK.Tick(0.25)
        frames = frames + 1
    end
    for _ = 1, 3 do MOCK.Tick(0.25) end
    check(pauserSteps == 8 and not D.Pending("test:check"), "the check ended")
    check(frames <= 10, "one step a frame, not behind the walk: " .. frames .. " frames")
    check(not walkDone and walkSteps > 0, "the walk was started and still runs: " .. walkSteps .. " steps")
    for i = 2, #stepFrames do
        check(stepFrames[i] ~= stepFrames[i - 1], "never two steps of the check in one frame")
    end
    for _ = 1, 4000 do
        if not D.Pending("test:walk") then break end
        MOCK.Tick(0.25)
    end
    check(walkDone and walkSteps == 160, "the walk ran to its end: " .. walkSteps)
    check(pauserRuns == 1 and walkRuns == 1, "each ran once: " .. pauserRuns .. " / " .. walkRuns)
    check(asked and newerRuns == 1, "the request made while the walk waited ran once, after it: "
        .. tostring(asked) .. " / " .. newerRuns)
    check(#(TALODDB.errorLog or {}) == 0, "no error")
    debugprofilestop = nil
end

-- Data.Step(expect): a step before a long stretch (a window's next view) ends
-- a slice that has not that much left, instead of running the stretch past
-- the budget; in a slice that has barely started it never stops (a stretch
-- longer than the whole budget still gets its turn: no job waits forever).
scenarios.data_step_expect = function()
    local ns = bootData()
    local D = ns.Data
    local ms = 0
    debugprofilestop = function() return ms end   -- moved by the jobs themselves
    -- Ten small steps (0.1 ms each), then a 1.4 ms view, six times over.
    local function views(expect)
        return function()
            for _ = 1, 6 do
                for _ = 1, 10 do
                    D.Step()
                    ms = ms + 0.1
                end
                D.Step(expect)
                ms = ms + 1.4
            end
        end
    end
    local function worstSlice(name, run)
        D.Background(name, run)
        local worst = 0
        for _ = 1, 80 do
            local a = ms
            MOCK.Tick(0.25)
            worst = math.max(worst, ms - a)
            if not D.Pending(name) then break end
        end
        check(not D.Pending(name), name .. " ended")
        return worst
    end
    local with = worstSlice("test:expect", views(D.VIEW_MS))
    local without = worstSlice("test:plain", views(nil))
    check(with <= 2.05, string.format("with expect, no slice past its 2 ms budget: worst %.2f ms", with))
    check(without > 2.05, string.format("without it the view runs past the budget (the case it is for): %.2f ms", without))
    -- An expected stretch longer than the budget: it still runs, never stuck.
    local n = 0
    D.Background("test:huge", function()
        for _ = 1, 4 do
            D.Step(10)
            n = n + 1
            ms = ms + 0.3
        end
    end)
    for _ = 1, 20 do
        MOCK.Tick(0.25)
        if not D.Pending("test:huge") then break end
    end
    check(n == 4 and not D.Pending("test:huge"), "a 10 ms expect still runs: " .. n)
    debugprofilestop = nil
end
