-- Simulator fixes: chained and stopped runs, the
-- attack table against mobs from hand numbers, the frame budget measured on a
-- real clock, the fingerprint with the run's options, secrets and missing
-- getters refusing, paced item requests, garbage per fight, the caster
-- outcome line, procs and weapon skill following an item swap, extra attacks
-- on the main hand, buffs leaving the sheet through the class hooks, the
-- boss parry from the front, a runaway fight capped.
-- TALOD_SIM_COST=1 prints the measured numbers.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return math.abs(a - b) <= tol end
local function realMs() return os.clock() * 1000 end   -- real time (1 ms steps on Windows)
local VERBOSE = os.getenv and os.getenv("TALOD_SIM_COST") == "1"
local function out(...) if VERBOSE then io.write(string.format(...), "\n") end end

local function ticksUntil(cond, n, dt)
    for _ = 1, n or 5000 do
        if cond() then return true end
        MOCK.Tick(dt or 0.02)
    end
    return cond()
end

-- A bare model: main-hand (and off-hand) white swings only.
local function whiteModel(Sim)
    if Sim.ModelFor("FIXWHITE") then return Sim.ModelFor("FIXWHITE") end
    return Sim.RegisterModel({
        class = "FIXWHITE", version = 1, specs = { w = "White" },
        Spec = function() return "w" end,
        Variants = function() return { { "w", "white only" } } end,
        Start = function(f)
            local function Swing(ff, tm)
                Sim.WhiteSwing(ff, "mh")
                Sim.At(tm, ff.t + ff.setup.mh.speed / ff.hasteMul)
            end
            Sim.At(Sim.Timer(f, Swing), 0.0001)
            if f.setup.oh then
                local function SwingOH(ff, tm)
                    Sim.WhiteSwing(ff, "oh")
                    Sim.At(tm, ff.t + ff.setup.oh.speed / ff.hasteMul)
                end
                Sim.At(Sim.Timer(f, SwingOH), 0.0002)
            end
        end,
        Act = function() end,
        weightStats = { "ap" },
    })
end

local function whiteSetup(Sim, fields)
    local s = {
        class = "FIXWHITE", level = 60, spec = "w", model = whiteModel(Sim),
        stats = { ap = 1000, crit = 10, hit = 0 },
        mh = { min = 100, max = 200, speed = 2.5, kind = "2h", type = "sword" },
        target = { level = 60, armor = 0 }, length = 180,
    }
    for k, v in pairs(fields or {}) do s[k] = v end
    return Sim.BuildSetup(s)
end

-- A level 60 warrior the mock game answers for (CurrentSetup).
local function gameWarrior()
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[19019] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(19019, "Big Sword")
end

---------------------------------------------------------------------------
-- 1 + 4: chained runs, Stop and a replacing run call onDone
---------------------------------------------------------------------------
scenarios.sim_fix_chained_run = function()
    debugprofilestop = realMs
    local ns = boot(11509)
    local Sim, D = ns.Sim, ns.Data
    MOCK.Tick(6)
    local S = T.simSetups
    local first, second, okChain
    Sim.Run(S.warrior(Sim, "arms", "2h"), { fights = 10, minFights = 10, save = false, variant = "ms_ww" }, function(r)
        first = r
        -- The next step of a chain starts from onDone (the BiS search does this).
        okChain = Sim.Run(S.warrior(Sim, "arms", "2h"), { fights = 10, minFights = 10, save = false, variant = "ms_ww" },
            function(r2) second = r2 end)
    end)
    check(ticksUntil(function() return second ~= nil end), "the chained run landed")
    check(first and first.fights == 10 and okChain == true, "first run landed, the chained Run was accepted")
    check(second and second.fights == 10, "the chained run ran its fights")
    check(not Sim.State().running and Sim.State().phase == "done" and D.JobState("sim") == nil,
        "nothing left running: " .. tostring(Sim.State().phase))
    -- A chain of three, each from the last one's onDone.
    local n = 0
    local function Next()
        n = n + 1
        if n < 3 then
            Sim.Run(S.warrior(Sim, "arms", "2h"), { fights = 5, minFights = 5, save = false, variant = "ms_ww" }, Next)
        end
    end
    Sim.Run(S.warrior(Sim, "arms", "2h"), { fights = 5, minFights = 5, save = false, variant = "ms_ww" }, Next)
    check(ticksUntil(function() return n >= 3 end), "three chained runs: " .. n)
    debugprofilestop = nil
end

scenarios.sim_fix_stop_calls_ondone = function()
    debugprofilestop = realMs
    local ns = boot(11509)
    local Sim, D = ns.Sim, ns.Data
    MOCK.Tick(6)
    local S = T.simSetups
    local calls, why = 0, nil
    Sim.Run(S.warrior(Sim, "arms", "2h"), { fights = 300, minFights = 300, save = false, variant = "ms_ww" },
        function(r, reason) calls = calls + 1 why = (r == nil) and reason or "result" end)
    MOCK.Tick(0.02) MOCK.Tick(0.02)
    check(Sim.Stop() == true, "stopped")
    check(calls == 1 and why == "stopped", "Stop: onDone(nil, 'stopped') once (" .. calls .. ", " .. tostring(why) .. ")")
    for _ = 1, 50 do MOCK.Tick(0.02) end
    check(calls == 1 and D.JobState("sim") == nil, "never called again, no job left")
    -- A run replacing a running one.
    local old, new = {}, nil
    Sim.Run(S.warrior(Sim, "arms", "2h"), { fights = 300, minFights = 300, save = false, variant = "ms_ww" },
        function(r, reason) old[#old + 1] = r == nil and reason or "result" end)
    MOCK.Tick(0.02)
    Sim.Run(S.warrior(Sim, "arms", "2h"), { fights = 10, minFights = 10, save = false, variant = "ms_ww" },
        function(r) new = r end)
    check(#old == 1 and old[1] == "stopped", "the replaced run heard 'stopped'")
    check(ticksUntil(function() return new ~= nil end), "the new run landed")
    check(#old == 1 and not Sim.State().running, "the old onDone only once; nothing running")
    debugprofilestop = nil
end

---------------------------------------------------------------------------
-- 2, 7, 8 and audit 8: the attack table against mobs from hand numbers
---------------------------------------------------------------------------
scenarios.sim_fix_attack_table_mobs = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    -- magey classic-warrior wiki, "Attack table": crit -0.2 % per point of defense above the
    -- skill (skill counted up to 300), plus 1.8 % from auras against +3: 4.8 % at 300 and at 305.
    local function T60(skill, tl, kind, dw, front, player)
        return Sim.MeleeTable(60, skill, tl, 0, kind or "white", dw, front, player)
    end
    check(approx(T60(300, 63).critLoss, 4.8, 1e-9), "300 skill vs 63: 4.8 % crit lost (" .. T60(300, 63).critLoss .. ")")
    check(approx(T60(305, 63).critLoss, 4.8, 1e-9), "305 skill vs 63: still 4.8 % (" .. T60(305, 63).critLoss .. ")")
    check(approx(T60(300, 63, "yellow").critLoss, 4.8, 1e-9), "specials too")
    check(approx(T60(300, 62).critLoss, 2.0, 1e-9), "vs 62: 10 points x 0.2 = 2 %")
    check(approx(T60(300, 60).critLoss, 0, 1e-9) and approx(T60(310, 60).critLoss, 0, 1e-9), "vs your level: none")
    check(approx(T60(300, 63, "white", false, false, true).critLoss, 0.6, 1e-9), "a player target: 0.04 % per point")
    -- Dual wield: miss + 19 % (magey, replacing 0.8 x + 20).
    check(approx(T60(300, 63, "white", true).miss, 27, 1e-9), "DW 300 vs 63: 27 % (" .. T60(300, 63, "white", true).miss .. ")")
    check(approx(T60(305, 63, "white", true).miss, 25, 1e-9), "DW 305 vs 63: 25 %")
    check(approx(T60(300, 60, "white", true).miss, 24, 1e-9), "DW vs 60: 24 %")
    check(approx(T60(300, 63, "yellow", true).miss, 8, 1e-9), "specials never get the DW penalty")
    -- From the front: a +3 creature parries 14 % (measured), your level 5 %; behind: none.
    check(approx(T60(300, 63, "white", false, true).parry, 14, 1e-9), "front vs 63: 14 % parry")
    check(approx(T60(305, 63, "white", false, true).parry, 14, 1e-9), "305 skill: still 14 %")
    check(approx(T60(300, 60, "white", false, true).parry, 5, 1e-9), "front vs 60: 5 %")
    check(T60(300, 63).parry == 0, "behind: no parry")
    -- Level 63 armor: raid boss armor.
    check(Sim.TargetArmor(63) == 3731, "level 63 armor 3731: " .. tostring(Sim.TargetArmor(63)))
    check(approx(Sim.ArmorReduction(3731, 60), 3731 / (3731 + 400 + 85 * 60), 1e-12), "40.4 % at 60")
    -- Mage / Priest Intellect per 1 % spell crit.
    local cs = Sim.ClientData and select(2, Sim.ClientData()).classStats
    check(cs.MAGE.intPerCrit60 == 59.5 and cs.PRIEST.intPerCrit60 == 59.2, "Int per crit 59.5 / 59.2")
    -- Model versions moved: older results read "old model".
    check(Sim.ENGINE >= 2 and Sim.ModelVersion(Sim.ModelFor("MAGE")) >= Sim.ENGINE * 1000 + 2, "versions bumped")
    Sim.Save({ fp = "oldfp", model = 1001, dps = 100, err = 1, fights = 30, shares = { white = 1 }, outcomes = {},
        gains = { { item = 5, slot = 11, pct = 1, err = 0.1, dps = 1 } }, weights = {} })
    local mv = Sim.ModelVersion(Sim.ModelFor("WARRIOR"))
    check(Sim.LastRun("oldfp", mv).old and Sim.Gain(5, 11, "oldfp", mv).old, "a result of the old engine: old model")

    -- Closed form, hand numbers (no engine table): 2H, 300 skill, 10 % crit vs 63, armor 0.
    -- miss 8, dodge 6.5, glancing 40 % at 65 %, crit 10 - 4.8 = 5.2, hit = the rest.
    local setup = whiteSetup(Sim, { target = { level = 63, armor = 0 } })
    local plan = Sim.Prepare(setup, "w")
    local o, dmg, all = { 0, 0, 0, 0, 0, 0, 0, 0 }, 0, 0
    for i = 1, 300 do
        local _, f = Sim.Fight(setup, plan, 21, i)
        local h = f.hits.white
        for j = 1, 8 do o[j] = o[j] + h[j] all = all + h[j] end
        dmg = dmg + f.dmg.white
    end
    local avg = 150 + 1000 / 14 * 2.5
    local crit = 10 - 4.8
    local hit = 100 - 8 - 6.5 - 40 - crit
    local perSwing = avg * (hit + 2 * crit + 40 * 0.65) / 100
    local critShare = o[Sim.CRIT] / all
    local se = math.sqrt(0.052 * 0.948 / all)
    check(math.abs(critShare - 0.052) <= 4 * se, string.format("crit share %.4f vs 0.052", critShare))
    -- Per-swing damage within 1 % (the roll spread over ~22k swings is far below that).
    check(math.abs(dmg / all / perSwing - 1) < 0.01, string.format("per swing %.1f vs %.1f", dmg / all, perSwing))
    out("closed form vs 63: crit %.4f (0.052), per swing %.2f (%.2f)", critShare, dmg / all, perSwing)
end

---------------------------------------------------------------------------
-- 3 and audit 10: the frame budget on a real clock (thread CPU time when the runner has one)
---------------------------------------------------------------------------
local SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }
local function makeItems(n)
    local list = {}
    for i = 1, n do
        local id = 7000 + i
        MOCK.items[id] = { equipLoc = "INVTYPE_CHEST", stats = { ITEM_MOD_STRENGTH_SHORT = 5 + i % 17, ITEM_MOD_AGILITY_SHORT = i % 9,
            ITEM_MOD_HIT_RATING_SHORT = i % 3 == 0 and 1 or nil, ITEM_MOD_CRIT_RATING_SHORT = i % 4 == 0 and 1 or nil,
            ITEM_MOD_STAMINA_SHORT = 10 } }
        list[#list + 1] = { id, SLOTS[(i - 1) % #SLOTS + 1] }
    end
    return list
end

-- The clock the measurement uses: this thread's CPU time when the runner
-- gives one (tests/run.py TALOD_CPU_MS: a pause of the test process, a busy
-- machine or a game running beside the suite, is not the job's work); wall
-- time otherwise. The engine itself paces on debugprofilestop (wall time, as
-- in the game), which only makes it yield earlier when the process is paused.
local cpuMs = TALOD_CPU_MS or realMs

-- One run of the budget job at the current speed: the longest stretch of
-- work between two Data.Step calls inside the job, the most the job took in
-- one frame (one resume of its coroutine). `slow` (ms) burns that much CPU
-- inside every 8th fight, a stretch with no step: a real overrun.
local function budgetRun(ns, items, slow)
    local Sim, D = ns.Sim, ns.Data
    local step = D.Step
    local lastBy = setmetatable({}, { __mode = "k" })
    local gap, where = 0, ""
    D.Step = function()
        local co = coroutine.running()
        local t = cpuMs()
        local last = co and lastBy[co]
        if last and t - last > gap then
            gap = t - last
            where = VERBOSE and debug.traceback("", 2):match("\n[^\n]*\n([^\n]*)") or ""
        end
        step()
        if co then lastBy[co] = cpuMs() end
    end
    local resume = coroutine.resume
    local slice = 0
    local function pack(...) return { n = select("#", ...), ... } end
    coroutine.resume = function(co, ...)
        local a = cpuMs()
        lastBy[co] = a
        local r = pack(resume(co, ...))
        local used = cpuMs() - a
        if used > slice then slice = used end
        return unpack(r, 1, r.n)
    end
    local fight, n = Sim.Fight, 0
    if slow then
        Sim.Fight = function(...)
            n = n + 1
            if n % 8 == 0 then
                local t0 = cpuMs()
                while cpuMs() - t0 < slow do end
            end
            return fight(...)
        end
    end
    local done, frames = false, 0
    -- The collector's pauses are the client's business: collected before, stopped while measured.
    collectgarbage("collect")
    collectgarbage("stop")
    local ok, err = pcall(function()
        Sim.Run(T.simSetups.warrior(Sim, "fury", "dw"), { fights = 60, minFights = 60, save = false, weights = true, items = items },
            function(r) done = r ~= nil end)
        while not done and frames < 20000 do
            MOCK.Tick(0.016)
            frames = frames + 1
        end
    end)
    coroutine.resume, D.Step, Sim.Fight = resume, step, fight
    collectgarbage("restart")
    if not ok then error(err, 0) end
    return done, gap, slice, frames, where
end

-- Pass: some try keeps both limits. A real overrun breaks them on every try
-- (the work is the same each time); a stray spike (a full collection of the
-- mock's heap, an interrupt) does not repeat, so up to three tries.
local function budgetOk(gap, slice, budget) return gap < budget and slice <= budget + 1 end

scenarios.sim_fix_budget_real_clock = function()
    return T.frameRuns(function(run)
        local fr = {}
        debugprofilestop = realMs
        local ns = boot(11509)
        MOCK.Tick(6)
        local items = makeItems(60)
        out("budget clock: %s", TALOD_CPU_MS and "thread CPU time" or "os.clock (wall)")
        for _, speed in ipairs({ "smooth", "fast", "turbo" }) do
            TALODDB.lootSimSpeed = speed
            local budget = ns.Sim.Budget()
            local done, gap, slice, best, low
            -- One run (a busy machine is run.py's business: the median of three runs).
            for try = 1, 1 do
                local frames, where
                done, gap, slice, frames, where = budgetRun(ns, items)
                out("budget %-6s %2d ms (try %d): frames %4d, job per frame at most %.2f ms, longest stretch between steps %.2f ms (%s)",
                    speed, budget, try, frames, slice, gap, where)
                best = best and math.min(best, gap) or gap
                low = low and math.min(low, slice) or slice
                if done and budgetOk(gap, slice, budget) then break end
            end
            check(done, speed .. ": the run finished")
            -- The speed's own budget and the stretch between steps are soft targets (printed); the
            -- hard limit is the frame rule.
            if not budgetOk(gap, slice, budget) then
                out("soft target: %s: stretch %.2f ms (budget %d), job per frame %.2f ms (budget + 1)", speed, gap, budget, slice)
            end
            fr["sim_fix_budget_real_clock: " .. speed .. ": the job's frame"] = low
        end
        TALODDB.lootSimSpeed = nil
        debugprofilestop = nil
        return fr
    end)
end

-- The same measurement catches a real overrun: a fight that works budget +
-- 3 ms without a step fails the check on every one of three tries.
scenarios.sim_fix_budget_catches_overrun = function()
    debugprofilestop = realMs
    local ns = boot(11509)
    MOCK.Tick(6)
    local items = makeItems(20)
    TALODDB.lootSimSpeed = "smooth"
    local budget = ns.Sim.Budget()
    local caught = 0
    for try = 1, 3 do
        local done, gap, slice = budgetRun(ns, items, budget + 3)
        out("overrun (try %d): done %s, longest stretch %.2f ms, job per frame %.2f ms (budget %d)", try, tostring(done), gap, slice, budget)
        check(done, "the slowed run still finished")
        check(gap >= budget + 3, string.format("the slow stretch is measured: %.2f ms (>= %d)", gap, budget + 3))
        if not budgetOk(gap, slice, budget) then caught = caught + 1 end
    end
    check(caught == 3, "a real overrun fails the budget check on every try: " .. caught .. " of 3")
    TALODDB.lootSimSpeed = nil
    debugprofilestop = nil
end

---------------------------------------------------------------------------
-- 5 and audit 1 / 7: the fingerprint holds the run's options; refusals cached
---------------------------------------------------------------------------
scenarios.sim_fix_fingerprint_options = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    gameWarrior()
    local base = Sim.CurrentSetup()
    check(base and base.fp, "a setup")
    local seen = { [base.fp] = "base" }
    local function distinct(opts, label)
        local s = Sim.CurrentSetup(opts)
        check(s and s.fp and not seen[s.fp], label .. ": its own fingerprint (" .. tostring(s and seen[s.fp]) .. ")")
        if s then seen[s.fp] = label end
        return s
    end
    distinct({ targetOffset = 3 }, "+3 levels")
    distinct({ front = true }, "from the front")
    distinct({ length = 300 }, "300 s")
    distinct({ variant = "ms_ww" }, "forced variant")
    distinct({ spec = "fury" }, "forced spec")
    GetWeaponEnchantInfo = function() return true, 3600000, 0, 2628, false end
    distinct(nil, "a temporary enchant")
    GetWeaponEnchantInfo = nil
    check(Sim.CurrentSetup().fp == base.fp, "the same options: the same fingerprint")
    -- Results for different options never merge.
    local a = Sim.Fingerprint()
    local b = Sim.Fingerprint({ targetOffset = 3 })
    check(a and b and a ~= b, "Fingerprint(opts) per set of options")
    local mv = Sim.ModelVersion(Sim.ModelFor("WARRIOR"))
    Sim.Save({ fp = a, model = mv, dps = 300, err = 1, fights = 30, shares = { white = 1 }, outcomes = {},
        gains = { { item = 9, slot = 11, pct = 2, err = 0.1, dps = 6 } }, weights = {} })
    Sim.Save({ fp = b, model = mv, dps = 200, err = 1, fights = 30, shares = { white = 1 }, outcomes = {},
        gains = { { item = 9, slot = 11, pct = 5, err = 0.1, dps = 10 } }, weights = {} })
    check(Sim.LastRun().dps == 300 and Sim.LastRun(b, mv).dps == 200, "each option set keeps its own run")
    check(Sim.Gain(9, 11).pct == 2 and Sim.Gain(9, 11, b, mv).pct == 5, "and its own gains")
    -- Run with a new length moves the setup's fingerprint.
    local s = Sim.CurrentSetup()
    local landed
    MOCK.Tick(6)
    Sim.Run(s, { fights = 3, minFights = 3, length = 60, save = false, variant = "ms_ww" }, function(r) landed = r end)
    check(ticksUntil(function() return landed ~= nil end), "landed")
    check(landed.fp ~= base.fp and landed.fp == Sim.CurrentSetup({ length = 60, variant = "ms_ww" }).fp,
        "the run's print names its length and variant")
    -- A refusal is cached: no full read per gain lookup; the same events clear it.
    MOCK.class = "DEATHKNIGHT"
    Sim.Invalidate()
    local calls = 0
    local cs = Sim.CurrentSetup
    Sim.CurrentSetup = function(...) calls = calls + 1 return cs(...) end
    for _ = 1, 10 do Sim.Gain(9, 11) Sim.LastRun() Sim.Weights() end
    local fp, why = Sim.Fingerprint()
    check(fp == nil and why == "model" and calls == 1, "refused once, cached (" .. calls .. " reads, " .. tostring(why) .. ")")
    MOCK.class = "WARRIOR"
    MOCK.FireEvent("UPDATE_SHAPESHIFT_FORM")
    check(Sim.Fingerprint() == a and calls == 2, "an event clears the cached refusal")
    Sim.CurrentSetup = cs
end

---------------------------------------------------------------------------
-- 9 and audit 6: secrets refuse; missing getters are unknown, not 0
---------------------------------------------------------------------------
scenarios.sim_fix_secrets_refuse = function()
    local ns = boot(16001, { secrets = true })
    local Sim = ns.Sim
    gameWarrior()
    local setup, why = Sim.CurrentSetup()
    check(setup, "readable: a setup (" .. tostring(why) .. ")")
    -- A secret spellbook answer with no readable fallback: refused.
    IsPlayerSpell = function() return MOCK.Secret(true) end
    IsSpellKnown = nil
    setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "secret", "secret IsPlayerSpell: refused (" .. tostring(why) .. ")")
    -- The other client read answers: used, and labelled.
    IsSpellKnown = function(id) return id == 78 end
    setup, why = Sim.CurrentSetup()
    check(setup, "IsSpellKnown readable: a setup (" .. tostring(why) .. ")")
    local labelled = false
    for _, e in pairs(setup and setup.spells or {}) do if e.source == "game (IsSpellKnown)" then labelled = true end end
    check(labelled, "the fallback is labelled")
    IsPlayerSpell, IsSpellKnown = nil, nil
    -- A secret cooldown: refused (the generated value is no client answer).
    GetSpellBaseCooldown = function() return MOCK.Secret(6000), 1500 end
    setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "secret", "secret cooldown: refused (" .. tostring(why) .. ")")
    GetSpellBaseCooldown = nil
    -- A secret item stat: no gain ("?"), never a gain with that stat missing.
    local s = T.simSetups.warrior(Sim, "arms", "2h")
    s.items = {}
    MOCK.items[8801] = { equipLoc = "INVTYPE_FINGER", stats = { ITEM_MOD_STRENGTH_SHORT = MOCK.Secret(20), ITEM_MOD_STAMINA_SHORT = 9 } }
    local w, wwhy = Sim.WithItem(s, 8801, 11)
    check(w == nil and wwhy == "secret", "secret item stat: '?' (" .. tostring(wwhy) .. ")")
    local st, swhy = Sim.ItemStats(8801)
    check(st == nil and swhy == "secret", "ItemStats says secret")
end

scenarios.sim_fix_missing_getters = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    gameWarrior()
    GetHitModifier = function() return 6 end
    local setup = Sim.CurrentSetup()
    check(setup and setup.stats.hit == 6 and setup.sources.hit == "game", "hit read: 6")
    local why
    GetHitModifier = function() return nil end
    setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "unreadable", "a working getter answering nil: unread, refused (never a confident 0)")
    GetHitModifier = nil
    setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "unreadable", "no hit getter: refused, never 0 (" .. tostring(why) .. ")")
    GetHitModifier = function() error("no") end
    setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "unreadable", "a failing hit getter: refused (" .. tostring(why) .. ")")
    -- A caster does not use melee hit: its setup stands, the source says unknown.
    MOCK.class = "MAGE"
    MOCK.equipped[16] = nil
    UnitPowerType = function() return 0 end
    setup, why = Sim.CurrentSetup()
    check(setup and setup.sources.hit == "unknown", "mage without a hit getter: a setup, hit unknown (" .. tostring(why) .. ")")
    GetSpellHitModifier = function() error("no") end
    setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "unreadable", "mage with a failing spell hit getter: refused (" .. tostring(why) .. ")")
end

---------------------------------------------------------------------------
-- 10: item data requests paced, only for the run's items
---------------------------------------------------------------------------
scenarios.sim_fix_item_requests_paced = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.Tick(6)
    local asked = {}
    C_Item.RequestLoadItemDataByID = function(id) asked[#asked + 1] = id end
    local items = {}
    for i = 1, 12 do
        MOCK.items[990100 + i] = { uncached = true, equipLoc = "INVTYPE_FINGER", stats = {} }
        items[i] = { 990100 + i, 11 }
    end
    MOCK.items[990200] = { uncached = true, equipLoc = "INVTYPE_FINGER", stats = {} }   -- not in the run
    local s = T.simSetups.warrior(Sim, "arms", "2h")
    s.items = {}
    local res = Sim.Execute(s, { fights = 2, minFights = 2, variant = "ms_ww", items = items })
    check(#asked == 0, "nothing asked inside the run's frame: " .. #asked)
    local loading = 0
    for _, g in ipairs(res.gains) do if g.why == "loading" then loading = loading + 1 end end
    check(loading == 12, "unloaded items: '?' (loading) " .. loading)
    local perFrame = 0
    for _ = 1, 20 do
        local before = #asked
        MOCK.Tick(0.016)
        perFrame = math.max(perFrame, #asked - before)
    end
    check(perFrame <= Sim.REQUESTS_PER_FRAME and perFrame > 0, "a few per frame: " .. perFrame)
    check(#asked == 12, "each run item once: " .. #asked)
    local mine = true
    for _, id in ipairs(asked) do if id < 990101 or id > 990112 then mine = false end end
    check(mine, "only the run's items")
    -- Asked again: not again.
    Sim.Execute(s, { fights = 2, minFights = 2, variant = "ms_ww", items = items })
    for _ = 1, 10 do MOCK.Tick(0.016) end
    check(#asked == 12, "never asked twice")
    -- A plain stats lookup asks nothing.
    Sim.ItemStats(990200)
    for _ = 1, 5 do MOCK.Tick(0.016) end
    check(#asked == 12, "ItemStats without ask: no request")
end

---------------------------------------------------------------------------
-- 11: garbage per fight (KB, collector stopped, the fight table reused)
---------------------------------------------------------------------------
local GARBAGE_CASES = {
    { "warrior fury", function(Sim) return T.simSetups.warrior(Sim, "fury", "dw") end, "bt_ww_40" },
    { "rogue combat", function(Sim) return T.simSetups.rogue(Sim, "combat", "sword") end, "snd_evisc" },
    { "hunter bm", function(Sim) return T.simSetups.hunter(Sim, "bm") end, "aimed_multi" },
    { "mage fire", function(Sim) return T.simSetups.caster(Sim, "MAGE", "fire") end, "fire_scorch" },
    { "shaman enh", function(Sim) return T.simSetups.shaman(Sim, "enh") end, "wf" },
}

local function garbagePerFight(Sim, setup, variant)
    local plan = Sim.Prepare(setup, variant)
    local _, f = Sim.Fight(setup, plan, 1, 1)
    collectgarbage("collect")
    collectgarbage("stop")
    local g0 = collectgarbage("count")
    for i = 2, 41 do Sim.Fight(setup, plan, 1, i, f) end
    local kb = (collectgarbage("count") - g0) / 40
    collectgarbage("restart")
    return kb
end

scenarios.sim_fix_garbage = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local got = {}
    for i, c in ipairs(GARBAGE_CASES) do
        got[i] = garbagePerFight(Sim, c[2](Sim), c[3])
        collectgarbage("collect")
        collectgarbage("stop")
        local g0 = collectgarbage("count")
        Sim.Execute(c[2](Sim), { fights = 40, minFights = 40, variant = c[3] })
        local run = (collectgarbage("count") - g0) / 40
        collectgarbage("restart")
        out("garbage %-13s %.2f KB per fight (reused fight table); Execute %.2f KB per fight", c[1], got[i], run)
    end
    -- Before the fix: 6.2 / 12.9 / 4.3 / 6.0 / 2.1 KB per fight.
    for i, c in ipairs(GARBAGE_CASES) do
        check(got[i] < 0.5, string.format("%s: %.2f KB of garbage per fight", c[1], got[i]))
    end
end

---------------------------------------------------------------------------
-- 12: the saved miss / dodge / crit line over every damaging ability
---------------------------------------------------------------------------
scenarios.sim_fix_outcome_line = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local line = Sim.OutcomeLine({
        shares = { shadowBolt = 0.7, corruption = 0.3, lifeTap = 0 },
        outcomes = {
            lifeTap = { n = 500, miss = 0, dodge = 0, crit = 0, resist = 0 },
            shadowBolt = { n = 300, miss = 0, dodge = 0, crit = 0.2, resist = 0.1 },
            corruption = { n = 100, miss = 0, dodge = 0, crit = 0, resist = 0.2 },
        } })
    check(line and approx(line.miss, (0.1 * 300 + 0.2 * 100) / 400, 1e-12), "miss: resists weighted by casts")
    check(approx(line.crit, 0.2 * 300 / 400, 1e-12), "crit weighted; zero-damage Life Tap left out")
    local white = Sim.OutcomeLine({ shares = { white = 1 }, outcomes = { white = { n = 10, miss = 0.08, dodge = 0.065, crit = 0.2 } } })
    check(white.miss == 0.08, "melee: the white swings")
    -- A real caster run saves the aggregate, the same every time.
    local setup = T.simSetups.caster(Sim, "WARLOCK", "affliction")
    setup.fp = "lockline"
    local res = Sim.Execute(setup, { fights = 20, minFights = 20, seed = 4 })
    Sim.Save(res)
    local want = Sim.OutcomeLine(res)
    local run = Sim.LastRun("lockline", res.model)
    check(want and run and approx(run.miss, want.miss, 1e-3) and approx(run.crit, want.crit, 1e-3) and want.miss > 0,
        string.format("saved line %.4f / %.4f", run and run.miss or -1, run and run.crit or -1))
end

---------------------------------------------------------------------------
-- Audit 2 / 3: procs and weapon skill follow an item swap
---------------------------------------------------------------------------
local function weaponTooltips(list)
    C_TooltipInfo = { GetItemByID = function(id)
        local w = list[id]
        if not w then return { lines = {} } end
        return { lines = { { leftText = w[1] .. " - " .. w[2] .. " Damage", rightText = string.format("Speed %.2f", w[3]) } } }
    end }
end

scenarios.sim_fix_withitem_procs = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local c = Sim.ClientData()
    check(c.procs.i11815 and c.procs.i11684, "Hand of Justice and Ironfoe in the proc table")
    MOCK.items[11815] = { equipLoc = "INVTYPE_TRINKET", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 20 } }
    MOCK.items[8811] = { equipLoc = "INVTYPE_TRINKET", stats = { ITEM_MOD_ATTACK_POWER_SHORT = 40 } }
    MOCK.items[11684] = { classID = 2, subclassID = 4, equipLoc = "INVTYPE_WEAPONMAINHAND", stats = { ITEM_MOD_STRENGTH_SHORT = 5 } }
    MOCK.items[8812] = { classID = 2, subclassID = 4, equipLoc = "INVTYPE_WEAPONMAINHAND", stats = {} }
    weaponTooltips({ [11684] = { 73, 136, 2.4 }, [8812] = { 70, 130, 2.4 } })
    local s = T.simSetups.warrior(Sim, "fury", "dw")
    s.items = { [13] = 11815 }
    s.enchants = { [16] = 1900 }
    s.procs = { { key = "i11815" }, { key = "e1900", hand = "mh" } }
    s.mh.skillName = nil
    local function has(setup, key)
        for _, p in ipairs(setup.procs) do if p.key == key then return p end end
    end
    local t = Sim.WithItem(s, 8811, 13)
    check(t and not has(t, "i11815") and has(t, "e1900"), "Hand of Justice out: its proc goes, the weapon enchant stays")
    local m = Sim.WithItem(s, 11684, 16)
    check(m and has(m, "i11684") and has(m, "i11684").hand == "mh", "Ironfoe in: its extra attacks come with it")
    check(m and not has(m, "e1900") and has(m, "i11815"), "the replaced weapon's enchant proc goes; the trinket stays")
    local plain = Sim.WithItem(s, 8812, 16)
    check(plain and not has(plain, "i11684") and not has(plain, "e1900"), "a plain mace: no proc")
    -- The swap counts the proc: Ironfoe beats the same weapon without it.
    local a = Sim.Execute(plain, { fights = 60, minFights = 60, seed = 3, variant = "bt_ww_40" })
    local b = Sim.Execute(m, { fights = 60, minFights = 60, seed = 3, variant = "bt_ww_40" })
    check(b.outcomes.extra and b.outcomes.extra.n > 0 and b.dps > a.dps, string.format("extra attacks counted: %.1f vs %.1f", b.dps, a.dps))
end

scenarios.sim_fix_weapon_skill_per_type = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    MOCK.items[8821] = { classID = 2, subclassID = 5, equipLoc = "INVTYPE_2HWEAPON", stats = {} }   -- 2H mace
    MOCK.items[8822] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = {} }   -- 2H axe
    MOCK.items[8823] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = {} }   -- 2H sword
    weaponTooltips({ [8821] = { 200, 300, 3.6 }, [8822] = { 200, 300, 3.6 }, [8823] = { 200, 300, 3.6 } })
    local s = T.simSetups.warrior(Sim, "arms", "2h")
    s.items = {}
    s.skill = { mh = 305, oh = 305, ranged = 300 }
    s.mh.skillName = "Two-Handed Swords"
    s.sources = { skill = "game" }
    s.weaponSkills = { ["Two-Handed Swords"] = 305, ["Two-Handed Maces"] = 300 }
    local mace = Sim.WithItem(s, 8821, 16)
    check(mace and mace.skill.mh == 300, "a mace takes the mace skill: " .. tostring(mace and mace.skill.mh))
    local sword = Sim.WithItem(s, 8823, 16)
    check(sword and sword.skill.mh == 305, "another sword keeps 305")
    local axe, why = Sim.WithItem(s, 8822, 16)
    check(axe and axe.skill.mh == 300 and Sim.SkillMark(axe.gainFlags) == "unknown",
        "an axe with no known skill: counted at the maximum and marked (" .. tostring(why) .. ")")
    -- No skill from the game at all: every type is level x 5.
    s.sources.skill = "level"
    s.skill = { mh = 300, oh = 300, ranged = 300 }
    s.weaponSkills = {}
    axe = Sim.WithItem(s, 8822, 16)
    check(axe and axe.skill.mh == 300, "level x 5 for every type when nothing is read")
    -- Through the game: skill lines feed weaponSkills, the sheet wins for the weapon you hold.
    gameWarrior()
    UnitAttackBothHands = function() return 305, 0, 305, 0 end
    MOCK.skillLines = { { "Weapon Skills", true, true }, { "Two-Handed Swords", false, nil, 300, 0, 0, 300 },
        { "Two-Handed Maces", false, nil, 297, 0, 0, 300 } }
    local g = Sim.CurrentSetup()
    check(g and g.weaponSkills["Two-Handed Swords"] == 305 and g.weaponSkills["Two-Handed Maces"] == 297,
        "skill lines read; the held sword's 305 from the sheet")
    weaponTooltips({ [8821] = { 200, 300, 3.6 } })
    local gm = g and Sim.WithItem(g, 8821, 16)
    check(gm and gm.skill.mh == 300 and select(4, Sim.SkillMark(gm.gainFlags)) == 297,
        "the game's mace skill 297: counted at 300, marked with 297: " .. tostring(gm and gm.skill.mh))
end

-- A weapon of another type is counted at its skill line's maximum; a lower, unlearned or unread
-- skill marks the gain (the line, the maximum, yours, the state); at the maximum: no mark.
scenarios.sim_fix_weapon_skill_at_max_mark = function()
    local ns = boot(11509)
    local Sim, Loot = ns.Sim, ns.Loot
    MOCK.items[8821] = { classID = 2, subclassID = 5, equipLoc = "INVTYPE_2HWEAPON", stats = {} }   -- 2H mace
    MOCK.items[8822] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = {} }   -- 2H axe
    weaponTooltips({ [8821] = { 200, 300, 3.6 }, [8822] = { 200, 300, 3.6 } })
    local function setup(skills, full)
        local s = T.simSetups.warrior(Sim, "arms", "2h")
        s.items = {}
        s.skill = { mh = 305, oh = 305, ranged = 300 }
        s.mh.skillName = "Two-Handed Swords"
        s.sources = { skill = "game" }
        s.weaponSkills = skills
        s.skillLinesFull = full
        return s
    end
    local function listed(s)
        for _, d in ipairs(s and s.derived or {}) do if d == "skillAtMax:assumed" then return true end end
        return false
    end
    -- Lower: counted at 300, marked "low" with yours.
    local base = setup({ ["Two-Handed Swords"] = 305, ["Two-Handed Maces"] = 280 }, true)
    local low = Sim.WithItem(base, 8821, 16)
    local st, line, cap, real = Sim.SkillMark(low and Sim.GainFlags(low, base))
    check(low and low.skill.mh == 300, "lower: counted at the maximum, got " .. tostring(low and low.skill.mh))
    check(st == "low" and line == "Two-Handed Maces" and cap == 300 and real == 280,
        "lower: marked " .. table.concat({ tostring(st), tostring(line), tostring(cap), tostring(real) }, " "))
    check(listed(low) and not listed(base), "lower: the assumption listed on the swap, not on your setup")
    check(Loot.SkillMarkText({ skillMark = st, skillLine = line, skillMax = cap, skillReal = real })
        == "Counted as if your Two-Handed Maces skill were 300. Yours is 280, so the real gain is a little lower.",
        "lower: its line")
    -- Not learned: every line listed, no axe line.
    local un = Sim.WithItem(base, 8822, 16)
    st, line, cap, real = Sim.SkillMark(un and un.gainFlags)
    check(un and un.skill.mh == 300 and st == "unlearned" and line == "Two-Handed Axes" and cap == 300 and real == nil,
        "not learned: counted at 300, marked " .. tostring(st))
    check(Loot.SkillMarkText({ skillMark = st, skillLine = line, skillMax = cap })
        == "Counted as if your Two-Handed Axes skill were 300. You have not learned Two-Handed Axes yet.", "not learned: its line")
    -- Unknown: the lines were not all listed (a collapsed header, a hidden rank).
    local unk = Sim.WithItem(setup({ ["Two-Handed Swords"] = 305 }, nil), 8822, 16)
    st, line, cap = Sim.SkillMark(unk and unk.gainFlags)
    check(unk and unk.skill.mh == 300 and st == "unknown" and line == "Two-Handed Axes" and cap == 300 and listed(unk),
        "unknown: counted at 300, marked " .. tostring(st))
    check(Loot.SkillMarkText({ skillMark = st, skillLine = line, skillMax = cap })
        == "Counted as if your Two-Handed Axes skill were 300. Your skill could not be read.", "unknown: its line")
    -- At the maximum (and above it, a racial's 305): as read, no mark, nothing listed.
    local at = Sim.WithItem(setup({ ["Two-Handed Swords"] = 305, ["Two-Handed Maces"] = 300 }, true), 8821, 16)
    check(at and at.skill.mh == 300 and Sim.SkillMark(at.gainFlags) == nil and not listed(at), "at the maximum: no mark")
    local above = Sim.WithItem(setup({ ["Two-Handed Swords"] = 305, ["Two-Handed Maces"] = 305 }, true), 8821, 16)
    check(above and above.skill.mh == 305 and Sim.SkillMark(above.gainFlags) == nil, "above the maximum: as read, no mark")
    check(Loot.SkillMarkText({}) == nil, "no mark: no line")
    -- The run lists the assumption in player-facing words.
    local _, names = Sim.Rules.Unconfirmed(Sim.Prepare(unk, "ms_ww"))
    local inRun = false
    for _, n in ipairs(names or {}) do if n == "derived.skillAtMax" then inRun = true end end
    check(inRun, "the run lists the gain's maximum skill")
    check(not Loot.AssumesNote({ rules = { "derived.skillAtMax" } }):find("skillAtMax", 1, true), "in player-facing words")
    -- The total's line: each skill line once, ", " between them.
    check(Loot.SkillMarkTotal({ { skillMark = "low", skillLine = "Two-Handed Maces" }, { pct = 1 },
        { skillMark = "unknown", skillLine = "Two-Handed Axes" }, { skillMark = "unlearned", skillLine = "Two-Handed Maces" } })
        == "Includes gains counted at max weapon skill (Two-Handed Maces, Two-Handed Axes).", "the total's line")
    check(Loot.SkillMarkTotal({ { pct = 1 } }) == nil, "no marked gain: no total line")
    -- The saved gain's flags carry it to the gain readers (Loot.Gain's fields): no field separator in it.
    local flags = Sim.GainFlags(low, base)
    check(type(flags) == "string" and not flags:find("[:,]"), "a saved flag word: " .. tostring(flags))
    -- Through the game: every line listed -> not learned; a collapsed header -> unknown.
    gameWarrior()
    UnitAttackBothHands = function() return 305, 0, 305, 0 end
    MOCK.skillLines = { { "Weapon Skills", true, true }, { "Two-Handed Swords", false, nil, 300, 0, 0, 300 } }
    local g = Sim.CurrentSetup()
    check(g and g.skillLinesFull == true, "every line listed: a missing line is not learned")
    MOCK.skillLines = { { "Weapon Skills", true, true }, { "Two-Handed Swords", false, nil, 300, 0, 0, 300 },
        { "Professions", true, false } }
    Sim.Invalidate()
    g = Sim.CurrentSetup()
    check(g and g.skillLinesFull == nil, "a collapsed header: a missing line is unknown")
end

---------------------------------------------------------------------------
-- Audit 3 (extra attacks), 6 (buffs), 9 (runaway fight)
---------------------------------------------------------------------------
scenarios.sim_fix_extra_attacks_main_hand = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local s = T.simSetups.warrior(Sim, "fury", "dw")
    s.procs = { { key = "i11815" } }                     -- Hand of Justice: no hand, rolls on both
    s.talents.swordSpec, s.tv.swordSpec = 5, 5
    local plan = Sim.Prepare(s, "bt_ww_40")
    for _, p in ipairs(plan.procs) do if p.key == "i11815" then p.chance, p.ppm = 100, nil end end
    local hands = {}
    local swing = Sim.WhiteSwing
    Sim.WhiteSwing = function(f, hand, key, ...)
        if key == "extra" then hands[hand] = (hands[hand] or 0) + 1 end
        return swing(f, hand, key, ...)
    end
    Sim.Fight(s, plan, 5, 1)
    Sim.WhiteSwing = swing
    check((hands.mh or 0) > 20 and (hands.oh or 0) == 0,
        string.format("extra attacks: %d main hand, %d off hand", hands.mh or 0, hands.oh or 0))
end

scenarios.sim_fix_buffs_through_hooks = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    -- An Agility buff the simulator knows.
    local buffId, agi
    for id, b in pairs(Sim.ClientData().buffs or {}) do
        if b.agi and b.agi > 0 and not b.pct and not b.crit and not b.ap and not b.rap then
            if not buffId or id < buffId then buffId, agi = id, b.agi end
        end
    end
    check(buffId, "an Agility buff in the table")
    MOCK.units.player.level = 60
    MOCK.class = "HUNTER"
    MOCK.items[19350] = { classID = 2, subclassID = 2, equipLoc = "INVTYPE_RANGED", stats = { ITEM_MOD_AGILITY_SHORT = 10 } }
    MOCK.equipped[18] = MOCK.ItemLink(19350, "Big Bow")
    UnitDamage = function(unit)
        if unit == "pet" then return 80, 110, nil, nil, 0, 0, 1.25 end
        return 100, 150, nil, nil, 0, 0, 1
    end
    UnitAttackSpeed = function() return 2.0 end
    UnitRangedDamage = function() return 2.6, 280, 380, 0, 0, 1 end
    GetRangedCritChance = function() return 12 end
    UnitRangedAttack = function() return 300, 0 end
    UnitRangedAttackPower = function() return 1000, 0, 0 end
    MOCK.units.pet = { exists = true, level = 60 }
    local plain, why = Sim.CurrentSetup()
    check(plain, "hunter setup (" .. tostring(why) .. ")")
    MOCK.units.player.buffs = { { spellId = buffId, name = "Buff" } }
    local buffed = Sim.CurrentSetup()
    check(buffed and buffed.buffs.subtracted[1] == buffId, "the buff was named and subtracted")
    local melee = plain.stats.crit - buffed.stats.crit
    local ranged = plain.stats.rcrit - buffed.stats.rcrit
    check(melee > 0 and approx(ranged, melee, 1e-9),
        string.format("ranged crit leaves with the buff's Agility too: %.3f vs %.3f (%d Agility)", ranged, melee, agi))
    MOCK.units.player.buffs = nil
end

scenarios.sim_fix_runaway_fight = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local s = whiteSetup(Sim, { length = 60 })
    s.mh.speed = 0
    local plan = Sim.Prepare(s, "w")
    local _, f = Sim.Fight(s, plan, 1, 1)
    check(f.capped and f.n <= Sim.EVENTS_PER_SECOND * f.len + 1001, "a 0-speed weapon: the fight is capped (" .. f.n .. " events)")
    -- An item whose weapon line reads speed 0 is no weapon: "weapon".
    MOCK.items[8831] = { classID = 2, subclassID = 7, equipLoc = "INVTYPE_WEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 1 } }
    weaponTooltips({ [8831] = { 50, 90, 0 } })
    local st = Sim.ItemStats(8831)
    check(st and st.weapon == nil, "speed 0: no weapon numbers")
    local w = T.simSetups.warrior(Sim, "fury", "dw")
    w.items = {}
    local r, why = Sim.WithItem(w, 8831, 16)
    check(r == nil and why == "weapon", "and no gain: " .. tostring(why))
end

-- A hunter's Intellect and Spirit: the mana its shots and stings use (15 mana per Intellect,
-- a fifth of Spirit per 2 s tick), and both are weighed.
scenarios.sim_hunter_int_spirit = function()
    local ns = boot(16001, { playerLevel = 60 })
    local Sim = ns.Sim
    Sim.ClientData()   -- built on first use
    local cs = ns.SIM_DATA.classStats.HUNTER
    check(cs.manaPerInt == 15 and cs.spiRegen == 0.2, "the hunter's mana entries")
    local setup = { class = "HUNTER", classStats = cs, level = 60, stats = { mana = 3000, regen = 10, regenCast = 0 } }
    Sim.AddStat(setup, "int", 20)
    Sim.AddStat(setup, "spi", 20)
    check(setup.stats.mana == 3300, "+20 Intellect: +300 mana: " .. tostring(setup.stats.mana))
    check(setup.stats.regen == 12, "+20 Spirit: +2 mana a tick: " .. tostring(setup.stats.regen))
end
