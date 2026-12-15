-- The login warm-up on a save the size of a real one (Forever): every frame
-- of the background work after login stays within the 4 ms rule (4.07) on the
-- CPU clock, the first login on the save as written included; 3.5 ms is the
-- margin aimed for (reported). The collector runs outside the
-- frames (collected before, stopped while a frame is timed, a step of it
-- between frames), as its pauses are the client's business. A full collect
-- every hundred frames left the next frame 0.6-1 ms slower for the same work
-- (the whole heap walked just before it), a cost of the test, not of the frame.
local scenarios, T = ...
local check, boot = T.check, T.boot

local cpuMs = TALOD_CPU_MS or function() return os.clock() * 1000 end
local LIMIT = 4.07          -- the frame rule (4 ms, 4.07 accepted): asserted
local TARGET = 3.5          -- the margin aimed for: reported, not asserted (a busy machine moves it)
-- Lua instructions in one step of a login seal digest (counted, not timed:
-- the same on any machine). On this save one step of 0.34.3 built every
-- recruit's text and hashed its first 16 KB (262,300); now the longest step
-- is one 16 KB hash chunk (191,900).
local DIGEST_STEP = 220000
local digestWhere
local COUNT_EVERY = 100

-- A /reload on the same saved table: the old frames and events are gone.
local function reload(iface)
    MOCK.FireEvent("PLAYER_LOGOUT")
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    return boot(iface, { db = TALODDB })
end

-- The real save's sizes (counted on a copy): 5,863 items seen at the Auction
-- House with about 13 looks each and a ladder, 2,995 money entries, 1,589
-- live and 423 cold recruits.
local function realSized(ns)
    local P = ns.Prices
    local ids = {}
    for id in pairs(ns.ProfessionData.items) do ids[#ids + 1] = id end
    table.sort(ids)
    for i = 1, 5900 do if #ids >= 5900 then break end ids[#ids + 1] = 800000 + i end
    while #ids > 5900 do ids[#ids] = nil end
    local now = time()
    for i, id in ipairs(ids) do
        local name = "Item " .. id
        for k = 13, 1, -1 do
            P.Record(id, 100 + (i * 7919 + k * 31) % 5000, 1 + (i + k) % 20, now - k * 86400 - i, 2, name)
        end
        P.RecordLadder(id, { { 120 + i % 50, 2, "Al" }, { 200, 5, "Bo" }, { 350, 9, "Cy" } }, false, now - i)
    end
    local key = ns.Gear.CharKey()
    local log = {}
    for i = 1, 2995 do
        log[i] = { t = now - 3000 * 60 + i * 60, amount = i % 2 == 0 and 25 or -10, kind = i % 3 == 0 and "vendor" or "loot",
            zone = "Elwynn Forest" }
    end
    TALODDB.economy[key] = TALODDB.economy[key] or {}
    TALODDB.economy[key].log = log
    local g = ns.Guild.Data()
    if g then
        local old = now - 40 * 86400
        for i = 1, 423 do
            g.recruits["Cold" .. i .. "-Mockrealm"] = { status = "declined", t = old, invited = old, by = "Me-Mockrealm",
                name = "Cold" .. i, first = old, invites = 1, seq = 1, ack = false, whisper = "hello " .. i, echo = "hello " .. i,
                echoT = old, chat = { { t = old, me = true, text = "hello " .. i, c = 1 } } }
        end
        ns.Guild.PackAll(g, now)
        for i = 1, 1589 do
            local t = now - (i % 20) * 3600
            g.recruits["Live" .. i .. "-Mockrealm"] = { status = i % 4 == 0 and "invited" or "declined", t = t, invited = t,
                by = "Me-Mockrealm", name = "Live" .. i, first = t, invites = 1, seq = 1, ack = false, whisper = "hi " .. i }
        end
    end
    ns.Data.Changed("prices")
    ns.Data.Changed("economy")
    ns.Data.Changed("guild")
end

T.realSized = realSized   -- tests/scenarios_frame_p345.lua (the warm-up's strings)

-- Lua's string table doubling (a rehash of every interned string, the
-- runtime's housekeeping like the collector's) is not counted as TALOD's work;
-- everything else in the frame it lands in is. It is found by measurement only:
-- the table's size (tests/run.py STRT) read before and after each frame. Near
-- a doubling (fewer than ARM free places at the frame's start) a count hook
-- samples the CPU clock and the size every SAMPLE_EVERY Lua instructions, on
-- the main thread and in every coroutine resumed in the frame; the time
-- between the two samples where the size changed is the rehash (with at most
-- SAMPLE_EVERY instructions of our own work beside it; the samples' own cost,
-- measured, is taken off every sampled frame). That frame is held to
-- the rule with that interval taken off; a doubling in a frame that was not
-- sampled takes nothing off. Never more than a doubling of that size costs
-- on its own (tests/run.py REHASH_MS, with REHASH_MARGIN): C work in the same
-- interval (a sort, a gsub: no Lua instruction samples between them) is the
-- addon's.
local ARM, SAMPLE_EVERY = 20000, 1000
local REHASH_MARGIN = 1.25
local function rehashOff(gap, to)
    local own = REHASH_MS and REHASH_MS(to)
    if not own then return gap end
    return math.min(gap, own * REHASH_MARGIN)
end
-- The mock's idle frame with every frame's OnUpdate run, less the same
-- without them: what the addon costs on every frame once its work is done
-- (none during play). Held to IDLE_LIMIT; the frame figures take the whole
-- idle tick off, so this is where a cost on every frame shows. Measured at
-- 0.32-0.34 ms in the mock (0.34.5): the limit is that and a margin, so a new
-- cost on every frame (a 1 ms one is tested below) fails.
local IDLE_LIMIT = 0.6
-- The first login on the save as written starts this close to a doubling (a
-- test table holds the strings that fill it), so its warm-up crosses one and
-- the rule above is exercised on every run.
local FILL_LEFT = 3000
-- The collector's step between two frames (collectgarbage "step" size).
local GC_STEP = 64

-- One login on that save: the worst frame of the first 60 s, the mock's own
-- frame loop (an idle tick after the warm-up) taken off. fill: start near a
-- string table doubling. mutant (tests of the test): sort = a C sort of about
-- 6 ms in the frame that doubles the string table; busy = 1 ms on every frame.
local function login(fill, mutant)
    check(STRT ~= nil, "Lua's string table cannot be read here (tests/run.py string_table)")
    -- The resize sampling (above).
    local armed, lastT, lastSize, gap, samples = false, 0, 0, 0, 0
    local function sample()
        local t, size = STRT_SAMPLE()
        if size ~= lastSize then gap = gap + (t - lastT) end
        lastT, lastSize = t, size
        samples = samples + 1
    end
    -- What one sample costs (the test's own instrument, not TALOD's work): taken
    -- off a sampled frame once per sample.
    local perSample
    do
        local t = cpuMs()
        for _ = 1, 2000 do sample() end
        perSample = (cpuMs() - t) / 2000
    end
    -- The login seal digests' coroutines (Store.lua): the Lua instructions
    -- each resume runs, counted by a hook on that coroutine.
    local create, resume = coroutine.create, coroutine.resume
    local store, digestWorst = setmetatable({}, { __mode = "k" }), 0
    coroutine.create = function(fn)
        local co = create(fn)
        local i = debug.getinfo(fn, "S")
        if i and tostring(i.short_src):find("Store.lua", 1, true) then store[co] = true end
        return co
    end
    coroutine.resume = function(co, ...)
        if not store[co] then
            if not armed then return resume(co, ...) end
            debug.sethook(co, sample, "", SAMPLE_EVERY)
            local r = { resume(co, ...) }
            if coroutine.status(co) ~= "dead" then debug.sethook(co) end
            return unpack(r)
        end
        local n, k = 0, 0
        debug.sethook(co, function()
            n = n + COUNT_EVERY
            k = k + COUNT_EVERY
            if armed and k >= SAMPLE_EVERY then k = 0 sample() end
        end, "", COUNT_EVERY)
        local r = { resume(co, ...) }
        if coroutine.status(co) ~= "dead" then debug.sethook(co) end
        if n > digestWorst then
            local where = {}
            for lv = 1, 6 do
                local i = coroutine.status(co) ~= "dead" and debug.getinfo(co, lv, "Sl")
                if not i then break end
                where[#where + 1] = tostring(i.short_src):match("[^/\\]+$") .. ":" .. tostring(i.currentline)
            end
            digestWhere = table.concat(where, " < ")
        end
        digestWorst = math.max(digestWorst, n)
        return unpack(r)
    end
    local ns = reload(16001)
    debugprofilestop = cpuMs
    local slices = T.sliceWatch(ns)
    -- A slice's own work: the rehash measured in it is taken off too (capped).
    slices.gap = function() return gap > 0 and rehashOff(gap, (STRT())) or 0 end
    -- Measured now, not inside a timed frame.
    if REHASH_MS then
        local size = STRT()
        REHASH_MS(size * 2)
        REHASH_MS(size * 4)
    end
    if mutant and mutant.busy then
        local f = CreateFrame("Frame")
        f:SetScript("OnUpdate", function()
            local t = cpuMs()
            while cpuMs() - t < 1 do end
        end)
    end
    if mutant and mutant.sort then
        -- table.sort calibrated here to more than the rule can ever take off
        -- a doubling frame (LIMIT + REHASH_MARGIN x that doubling's own cost,
        -- + 2 ms: the floor checked below + 1.5 ms, so a run under load still
        -- clears the floor), then the strings that double the table, interned in C (gsub
        -- with a table: each match is made a string), in the first frame within
        -- 3,000 of a doubling. C work that large must stay the addon's whatever
        -- the rehash measured; a fixed size depended on the real rehash sharing
        -- the frame.
        local size0 = STRT()
        local bound = REHASH_MS and REHASH_MS(size0 * 2)
        check(bound ~= nil, "the doubling's own cost cannot be measured here (tests/run.py rehash_ms)")
        local target = LIMIT + REHASH_MARGIN * bound + 2
        mutant.to, mutant.bound, mutant.target = size0 * 2, bound, target
        local function shuffled(n)
            local a, seed = {}, 7
            for i = 1, n do seed = (seed * 1103515245 + 12345) % 2147483648 a[i] = seed end
            return a
        end
        local n = 20000
        for _ = 1, 4 do
            local a = shuffled(n)
            local t = cpuMs()
            table.sort(a)
            local d = cpuMs() - t
            n = math.floor(n * target / math.max(d, 0.05))
        end
        -- The calibration above can miss in the frame by more than the 1.5 ms
        -- kept over the floor (a sort timed apart runs a little faster or
        -- slower than the same sort inside the frame). Smaller shuffled lists,
        -- made here, are sorted after the main one until the target is reached,
        -- so the C work in that frame reaches the target whatever the miss;
        -- one of them is an eighth of the main sort, well inside the 2.5x guard.
        local spares = {}
        for k = 1, 16 do spares[k] = shuffled(math.max(1000, math.floor(n / 8))) end
        local list, nums = shuffled(n), {}
        for i = 1, 3500 do nums[i] = i end
        local text = "zqm" .. table.concat(nums, " zqm")
        nums = nil
        local f = CreateFrame("Frame")
        f:SetScript("OnUpdate", function()
            if not list then return end
            local size, nuse = STRT()
            if size - nuse >= 3000 then return end
            local t = cpuMs()
            table.sort(list)
            local k = 0
            while cpuMs() - t < target and k < #spares do
                k = k + 1
                table.sort(spares[k])
            end
            mutant.sortMs = cpuMs() - t
            spares = nil
            string.gsub(text, "%w+", {})
            list = nil
        end)
    end
    collectgarbage("collect")
    local pad
    if fill then
        local size, nuse = STRT()
        pad = {}
        for i = 1, size - nuse - FILL_LEFT do pad[i] = string.format("frame~fill~%d", i) end
    end
    MOCK.FireEvent("PLAYER_LOGIN")
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    local costs, resized = {}, {}
    slices.worst = 0
    for i = 1, 60 / 0.016 do
        collectgarbage("step", GC_STEP)
        collectgarbage("stop")
        local s0, n0 = STRT()
        armed, gap, samples = s0 - n0 < ARM, 0, 0
        if armed then
            lastT, lastSize = STRT_SAMPLE()
            debug.sethook(sample, "", SAMPLE_EVERY)
        end
        local t = cpuMs()
        MOCK.Tick(0.016)
        costs[i] = cpuMs() - t
        if armed then
            debug.sethook()
            sample()
            costs[i] = costs[i] - samples * perSample
        end
        local s1 = STRT()
        if s1 ~= s0 then resized[#resized + 1] = { at = i, from = s0, to = s1, cost = costs[i], gap = armed and gap or nil } end
        armed = false
        collectgarbage("restart")
    end
    pad = nil
    local slice = slices.worst
    slices.gap = nil
    local frames = 0
    while ns.Data.Busy() and frames < 20000 do MOCK.Tick(0.016) frames = frames + 1 end
    local idle, bare = {}, {}
    for i = 1, 30 do
        collectgarbage("stop")
        local t = cpuMs()
        MOCK.Tick(0.016)
        idle[i] = cpuMs() - t
        -- The same tick with no frame's OnUpdate (the mock's loop and timers only).
        local frames = MOCK.frames
        MOCK.frames = {}
        t = cpuMs()
        MOCK.Tick(0.016)
        bare[i] = cpuMs() - t
        MOCK.frames = frames
        collectgarbage("restart")
    end
    table.sort(idle)
    table.sort(bare)
    local idleOwn = idle[15] - bare[15]
    print(string.format("idle frame after the warm-up: %.3f ms, without the frames' OnUpdate %.3f ms: the addon's %.3f ms (limit %.2f)",
        idle[15], bare[15], idleOwn, IDLE_LIMIT))
    coroutine.create, coroutine.resume = create, resume
    local worst = 0
    for i, c in ipairs(costs) do
        costs[i] = c - idle[15]
        worst = math.max(worst, costs[i])
    end
    -- The frames with a doubling: held with the rehash taken off (one frame per doubling).
    for _, r in ipairs(resized) do
        r.off = r.gap and rehashOff(r.gap, r.to) or nil
        if r.off then costs[r.at] = costs[r.at] - r.off end
        r.own = costs[r.at]
        print(string.format("string table %d -> %d in frame %d: %.2f ms, the rehash %s, our own work %.2f ms",
            r.from, r.to, r.at, r.cost - idle[15], r.gap and string.format("%.2f ms measured, %.2f taken off (alone %s)", r.gap,
                r.off, REHASH_MS and REHASH_MS(r.to) and string.format("%.2f", REHASH_MS(r.to)) or "?") or "not sampled (nothing taken off)",
            costs[r.at]))
    end
    local at = 1
    for i, c in ipairs(costs) do if c > costs[at] then at = i end end
    print(string.format("this login's worst frame: %d, %.2f ms", at, costs[at]))
    return worst, ns, digestWorst, costs, slice, resized, idleOwn
end

scenarios.frame_login_warmup_real_size = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    realSized(ns)
    -- The first login is on the save as written, nothing warmed: its first-time
    -- work (packing, every memo's first build) is measured with the rest.
    -- Then two to four more logins on the same save. The frame rule holds for
    -- the first login's worst frame, for the median of the logins' worst frames,
    -- and for each frame at its cheapest over the logins (T.frameRule).
    local runs, digest, slices, resizes, idles = {}, 0, {}, {}, {}
    for i = 1, 5 do
        local _, n, d, costs, slice, resized, idleOwn = login(i == 1)
        resizes[i] = #resized
        idles[i] = idleOwn
        ns = n
        runs[i], slices[i] = costs, slice
        digest = math.max(digest, d)
        if i >= 3 and T.frameHeld(runs) <= LIMIT then break end
    end
    local r = T.frameRule("login warm-up, real-sized save", runs, nil, slices)
    print(string.format("target %.1f ms for the median: %s; longest seal digest step %d instructions (%s)", TARGET,
        r.median <= TARGET and "met" or "not met on this machine now", digest, tostring(digestWhere)))
    check(resizes[1] >= 1, "the first login crossed a string table doubling (the rule for it was exercised): " .. resizes[1])
    table.sort(idles)
    local idleMedian = idles[math.floor((#idles + 1) / 2)]
    check(idleMedian <= IDLE_LIMIT, string.format("the addon's own idle frame (every frame in play) %.3f ms (limit %.2f)",
        idleMedian, IDLE_LIMIT))
    -- The seal digests at login run beside the warm-up's slices: each of their
    -- steps stays short (the recruits' text was built in one).
    check(digest <= DIGEST_STEP, string.format("each seal digest step at %d instructions or under: %d", DIGEST_STEP, digest))
    check(not ns.Data.Busy(), "the warm-up finished")
    local log = TALODDB.errorLog or {}
    check(#log == 0, "no error: " .. tostring(log[1] and log[1].message))
    debugprofilestop = nil
end

-- A warm-up with its own smaller budget (the Auction House page's) keeps it: a frame that also
-- pays for a runtime hiccup (the string table growing on a big save) keeps
-- its margin. Fake clock: each step of the warm walk costs 0.25 ms.
scenarios.frame_warmup_small_slices = function()
    local ms = 0
    debugprofilestop = function() ms = ms + 0.001 return ms end
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 4000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    local UI = { IsShown = function() return false end, Refresh = function() end }
    local done, steps = false, 0
    ns.Data.Window(UI, { "p344warm" }, { warmBudget = 1, warm = function()
        for _ = 1, 400 do
            ms = ms + 0.25
            steps = steps + 1
            ns.Data.Step()
        end
        done = true
    end })
    local worst = 0
    for _ = 1, 4000 do
        if done then break end
        local a = ms
        MOCK.Tick(0.016)
        worst = math.max(worst, ms - a)
    end
    check(done, "the warm-up finished")
    check(worst <= 1.5, string.format("each warm-up slice about 1 ms: worst %.2f ms", worst))
    debugprofilestop = nil
end

-- Tests of the test: what the rules above must catch.
-- A C sort of about 6 ms in the frame that doubles the string table is the
-- addon's work, not the rehash: that frame is over the rule.
scenarios.frame_login_rehash_cap_catches_c_work = function()
    check(REHASH_MS ~= nil and REHASH_MS(262144) ~= nil, "the rehash cost cannot be measured here (tests/run.py rehash_ms)")
    MOCK.SetGuild()
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    realSized(ns)
    local mut = { sort = true }
    local _, n, _, _, _, resized = login(true, mut)
    check(#resized >= 1, "the mutant's frame doubled the string table")
    local own, to = -math.huge, nil
    for _, r in ipairs(resized) do
        if r.own and r.own > own then own, to = r.own, r.to end
    end
    print(string.format("the mutant's sort: target %.2f ms (rule %.2f + %.2f x the doubling to %d alone %.2f ms + 2), sorted %.2f ms",
        mut.target, LIMIT, REHASH_MARGIN, mut.to, mut.bound, mut.sortMs or -1))
    check(to == mut.to, "the doubling the sort was sized for is the one in that frame: " .. tostring(to) .. " / " .. mut.to)
    -- Only a sort too short proves nothing: it must be past the most the rule
    -- can take off that frame (half the headroom kept). A longer one cannot
    -- weaken the claim (the deduction is capped whatever the sort costs); the
    -- 2.5x cap is a run-time guard against a broken calibration, not the rule.
    local floor = LIMIT + REHASH_MARGIN * mut.bound + 0.5
    check(mut.sortMs and mut.sortMs >= floor, string.format(
        "the sort is past the most the rule takes off: %.2f ms, floor %.2f (rule %.2f + %.2f x %.2f + 0.5)",
        mut.sortMs or -1, floor, LIMIT, REHASH_MARGIN, mut.bound))
    check(mut.sortMs <= mut.target * 2.5, string.format(
        "run-time guard (calibration broke), not the frame rule: the sort took %.2f ms for a target of %.2f (cap 2.5x)",
        mut.sortMs, mut.target))
    check(own > LIMIT, string.format("a sort over the most the rule takes off stays the addon's work: %.2f ms left (rule %.2f)", own, LIMIT))
    check(not n.Data.Busy(), "the warm-up finished")
    debugprofilestop = nil
end

-- 1 ms on every frame: the idle frame check fails.
scenarios.frame_login_idle_catches_every_frame_cost = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    realSized(ns)
    local _, n, _, _, _, _, idleOwn = login(false, { busy = true })
    check(idleOwn > IDLE_LIMIT, string.format("1 ms on every frame shows in the idle frame: %.3f ms (limit %.2f)", idleOwn, IDLE_LIMIT))
    check(not n.Data.Busy(), "the warm-up finished")
    debugprofilestop = nil
end
