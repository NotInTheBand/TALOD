-- The damage simulator (Sim.lua, SimClassesWarrior.lua): closed forms for
-- white swings and spells, the attack table's shares, determinism and paired
-- errors, the job's pacing (budget per frame, combat pause, never started in
-- combat), secret inputs, the result cache, and a smoke run of every Warrior
-- variant on both clients.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function approx(a, b, tol) return math.abs(a - b) <= tol end

-- A bare model: one weapon swinging (no abilities), or one spell on a timer.
local function whiteModel(Sim)
    return Sim.RegisterModel({
        class = "TESTWHITE", version = 1, specs = { w = "White" },
        Spec = function() return "w" end,
        Variants = function() return { { "w", "white only" } } end,
        Start = function(f)
            local function Swing(ff, tm)
                ff.swings = ff.swings + 1
                Sim.WhiteSwing(ff, "mh")
                Sim.At(tm, ff.t + ff.setup.mh.speed)
            end
            f.swings = 0
            Sim.At(Sim.Timer(f, Swing), f.setup.mh.speed)
        end,
        Act = function() end,
        weightStats = { "ap" },
    })
end

local SPELL_BASE, SPELL_COEF, SPELL_EVERY = 500, 0.5, 2.0
local function spellModel(Sim)
    return Sim.RegisterModel({
        class = "TESTSPELL", version = 1, specs = { s = "Spell" },
        Spec = function() return "s" end,
        Variants = function() return { { "s", "one spell" } } end,
        Start = function(f)
            local function Cast(ff, tm)
                Sim.SpellHit(ff, "testSpell", 3, SPELL_BASE, SPELL_COEF, { binary = true })
                Sim.At(tm, ff.t + SPELL_EVERY)
            end
            Sim.At(Sim.Timer(f, Cast), SPELL_EVERY)
        end,
        Act = function() end,
    })
end

local function whiteSetup(Sim, fields)
    local s = {
        class = "TESTWHITE", level = 60, spec = "w", model = Sim.ModelFor("TESTWHITE"),
        stats = { ap = 1000, crit = 10, hit = 0 },
        mh = { min = 100, max = 200, speed = 2.5, kind = "2h", type = "sword" },
        target = { level = 60 }, length = 180,
    }
    for k, v in pairs(fields or {}) do s[k] = v end
    return Sim.BuildSetup(s)
end

-- E[floor(L / s) / L] for a fight length L uniform in [0.9, 1.1] x len.
local function swingsPerSecond(len, speed)
    local n, sum = 4000, 0
    for i = 1, n do
        local L = len * (0.9 + 0.2 * (i - 0.5) / n)
        sum = sum + math.floor(L / speed) / L
    end
    return sum / n
end

-- 15: one weapon, no talents: the closed form within 3 errors.
scenarios.sim_white_damage_closed_form = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    whiteModel(Sim)
    for _, targetLevel in ipairs({ 60, 63 }) do
        local setup = whiteSetup(Sim, { target = { level = targetLevel } })
        local res = Sim.Execute(setup, { fights = 300, minFights = 300, seed = 7 })
        local tb = Sim.MeleeTable(60, 300, targetLevel, 0, "white", false, false)
        local crit = math.max(0, 10 - tb.critLoss)
        local hit = 100 - tb.miss - tb.dodge - tb.glance - crit
        local avg = 150 + 1000 / 14 * 2.5
        local armor = 1 - Sim.ArmorReduction(setup.target.armor, 60)
        local glanceAvg = (tb.glanceLow + tb.glanceHigh) / 2
        local perSwing = avg * armor * (hit + 2 * crit + tb.glance * glanceAvg) / 100
        local want = perSwing * swingsPerSecond(180, 2.5)
        check(res.fights == 300, "300 fights: " .. res.fights)
        check(math.abs(res.dps - want) <= 3 * res.err,
            string.format("level %d: dps %.2f vs closed form %.2f (err %.2f)", targetLevel, res.dps, want, res.err))
    end
end

-- 16: a spell's damage per cast is base + coefficient x spell power; the DPS
-- matches hit chance and crits.
scenarios.sim_spell_closed_form = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    spellModel(Sim)
    local sp = 300
    local setup = Sim.BuildSetup({ class = "TESTSPELL", level = 60, spec = "s", model = Sim.ModelFor("TESTSPELL"),
        stats = { sp = sp, spell = { [3] = sp }, scrit = 0, shit = 0 }, target = { level = 60 }, length = 180 })
    local plan = Sim.Prepare(setup, "s")
    local _, f = Sim.Fight(setup, plan, 3, 1)
    local h = f.hits.testSpell
    check(h and h[Sim.HIT] > 10, "casts landed")
    check(approx(f.dmg.testSpell / h[Sim.HIT], SPELL_BASE + SPELL_COEF * sp, 1e-6),
        "per cast = base + coef x SP: " .. f.dmg.testSpell / h[Sim.HIT])
    -- With crits: the mean over many fights.
    setup.stats.scrit = 20
    local res = Sim.Execute(setup, { fights = 300, minFights = 300, seed = 11 })
    local hitChance = Sim.SpellHitChance(60, 60, 0)
    check(hitChance == 96, "96 % against your level: " .. hitChance)
    local perCast = (SPELL_BASE + SPELL_COEF * sp) * hitChance / 100 * (1 + 0.2 * 0.5)
    local want = perCast * swingsPerSecond(180, SPELL_EVERY)
    check(math.abs(res.dps - want) <= 3 * res.err, string.format("spell dps %.2f vs %.2f (err %.2f)", res.dps, want, res.err))
    -- Spell hit by level, partial resists.
    check(Sim.SpellHitChance(60, 63, 0) == 83 and Sim.SpellHitChance(60, 62, 0) == 94, "spell hit 94 / 83")
    check(Sim.SpellHitChance(60, 63, 20) == 99, "spell hit capped at 99")
    check(approx(Sim.AverageResist(60, 63, 0), 0.75 * 24 / 300, 1e-9), "level resistance 8 per level")
end

-- 17: miss, dodge, glancing and crit shares match the table.
scenarios.sim_attack_table = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    whiteModel(Sim)
    -- The table itself (Classic numbers against a level 63 boss with 300 skill).
    local tb = Sim.MeleeTable(60, 300, 63, 0, "white", false, false)
    check(approx(tb.miss, 8, 1e-9) and approx(tb.dodge, 6.5, 1e-9) and approx(tb.glance, 40, 1e-9),
        string.format("boss table miss %.2f dodge %.2f glance %.2f", tb.miss, tb.dodge, tb.glance))
    check(approx((tb.glanceLow + tb.glanceHigh) / 2, 0.65, 1e-9), "glancing hits do 65 % at 15 skill short")
    local dw = Sim.MeleeTable(60, 300, 63, 0, "white", true, false)
    check(approx(dw.miss, 8 + 19, 1e-9), "dual wield miss: " .. dw.miss)
    local hit9 = Sim.MeleeTable(60, 300, 63, 9, "yellow", false, false)
    check(approx(hit9.miss, 0, 1e-9), "9 % hit caps special attacks against a boss (the first 1 % is lost)")
    local eq = Sim.MeleeTable(60, 300, 60, 0, "white", false, true)
    check(approx(eq.miss, 5, 1e-9) and eq.parry > 0 and eq.block > 0, "from the front: parry and block")

    for _, dual in ipairs({ false, true }) do
        local setup = whiteSetup(Sim, { target = { level = 63 }, stats = { ap = 1000, crit = 25, hit = 3 } })
        if dual then setup.dw = true end
        local res = Sim.Execute(setup, { fights = 300, minFights = 300, seed = 5 })
        local o = res.outcomes.white
        local want = Sim.MeleeTable(60, 300, 63, 3, "white", dual, false)
        local function near(share, pct, what)
            local p = pct / 100
            local se = math.sqrt(math.max(p * (1 - p), 1e-6) / o.n)
            check(math.abs(share - p) <= 4 * se, string.format("%s %s: %.4f vs %.4f", dual and "DW" or "2H", what, share, p))
        end
        near(o.miss, want.miss, "miss")
        near(o.dodge, want.dodge, "dodge")
        near(o.glance, want.glance, "glance")
        near(o.crit, math.max(0, math.min(25 - want.critLoss, 100 - want.miss - want.dodge - want.glance)), "crit")
    end
end

-- 18: the same seed gives the same numbers; two setups compared fight by
-- fight have a much smaller error than two separate runs.
scenarios.sim_deterministic = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    whiteModel(Sim)
    local setup = whiteSetup(Sim)
    local a = Sim.Execute(setup, { fights = 100, minFights = 100, seed = 42 })
    local b = Sim.Execute(setup, { fights = 100, minFights = 100, seed = 42 })
    check(a.dps == b.dps and a.err == b.err, "same seed, same result")
    local c = Sim.Execute(setup, { fights = 100, minFights = 100, seed = 43 })
    check(c.dps ~= a.dps, "another seed, another result")
    -- Paired: +50 attack power through the weights path.
    local w = Sim.Execute(setup, { fights = 200, minFights = 200, seed = 42, weights = true })
    local ap = w.weights.ap
    check(ap and ap.w > 0, "attack power is worth something: " .. tostring(ap and ap.w))
    local pairedErr = ap.err * Sim.WEIGHT_STEP.ap
    local unpairedErr = math.sqrt(2) * w.err
    check(pairedErr < unpairedErr / 3, string.format("paired error %.3f vs unpaired %.3f", pairedErr, unpairedErr))
    -- Closed form of the AP weight: per swing damage x AP/14 x speed.
    local res = Sim.Execute(setup, { fights = 200, minFights = 200, seed = 42 })
    local perAp = res.dps / (150 + 1000 / 14 * 2.5) * (2.5 / 14)
    check(math.abs(ap.w - perAp) <= 3 * ap.err + 1e-3, string.format("AP weight %.4f vs %.4f", ap.w, perAp))
end

-- A full Warrior setup from plain fields (level 60, Classic numbers).
local function warriorSetup(Sim, spec, weapons, extra)
    local spells = Sim.ReadSpells("WARRIOR", 60)
    local talents = {}
    if spec == "arms" then
        talents = { mortalStrike = 1, impale = 2, twoHandSpec = 3, deepWounds = 3, impHeroicStrike = 3, angerManagement = 1,
            impOverpower = 2, impSlam = 2, swordSpec = 5 }
    elseif spec == "fury" then
        talents = { bloodthirst = 1, flurry = 3, cruelty = 5, unbridledWrath = 5, dualWieldSpec = 5, impBattleShout = 5,
            deathWish = 1, impExecute = 2, impale = 2, deepWounds = 3 }
    else
        talents = { impHeroicStrike = 3 }
    end
    local c = Sim.ClientData()
    local tv = {}
    for key, rank in pairs(talents) do
        local t = c.talents.WARRIOR[key]
        tv[key] = t and Sim.TalentValue("WARRIOR", key, t, rank) or 0
    end
    local s = {
        class = "WARRIOR", level = 60, spec = spec, model = Sim.ModelFor("WARRIOR"), talents = talents, tv = tv,
        spells = spells, classStats = { apPerStr = 2, apPerAgi = 0, agiPerCrit60 = 20 }, agiPerCrit = 20,
        stats = { ap = 1400, crit = 22, hit = 6, str = 400, agi = 200 },
        target = { level = 63 }, length = 180,
        items = { [16] = 1, [17] = weapons == "dw" and 2 or nil },
    }
    if weapons == "dw" then
        s.mh = { min = 110, max = 205, speed = 2.7, kind = "1h", type = "sword" }
        s.oh = { min = 60, max = 112, speed = 1.8, kind = "1h", type = "sword" }
    else
        s.mh = { min = 225, max = 338, speed = 3.8, kind = "2h", type = "sword" }
    end
    for k, v in pairs(extra or {}) do s[k] = v end
    return Sim.BuildSetup(s)
end
T.simSetups = T.simSetups or {}; T.simSetups.warrior = warriorSetup

-- 25: every Warrior variant runs on both clients, DPS above 0, every ability fires.
local WANT = {
    ms_ww = { "white", "mortalStrike", "whirlwind", "heroicStrike", "execute", "deepWounds", "battleShout", "bloodrage" },
    ms_slam = { "white", "mortalStrike", "slam", "overpower", "heroicStrike", "execute", "deepWounds" },
    bt_ww_40 = { "white", "whiteOH", "bloodthirst", "whirlwind", "heroicStrike", "execute", "deathWish", "deepWounds" },
    bt_ww_60 = { "white", "whiteOH", "bloodthirst", "whirlwind", "execute" },   -- Heroic Strike over 60 rage is rare unbuffed
    dmg_50 = { "white", "heroicStrike", "execute" },
}
local function warriorSmoke(iface)
    return function()
        local ns = boot(iface)
        local Sim = ns.Sim
        check(Sim.ModelFor("WARRIOR") and Sim.ModelFor("DEATHKNIGHT") == nil, "a Warrior model, none for a class the game has not got (?)")
        for _, case in ipairs({ { "arms", "2h" }, { "fury", "dw" }, { "fury", "2h" }, { "prot", "2h" } }) do
            local setup = warriorSetup(Sim, case[1], case[2])
            for _, v in ipairs(Sim.ModelFor("WARRIOR").Variants(setup)) do
                local res = Sim.Execute(setup, { fights = 25, minFights = 25, seed = 3, variant = v[1] })
                check(res and res.dps > 0, case[1] .. " " .. v[1] .. ": DPS above 0")
                for _, key in ipairs(WANT[v[1]] or {}) do
                    if not (key == "whiteOH" and case[2] ~= "dw") then
                        local o = res.outcomes[key]
                        check(o and o.n > 0, string.format("%s %s %s: %s fired", iface, case[1], v[1], key))
                    end
                end
            end
            -- The variant pick runs on its own seed block, then the winner on the main block.
            local res = Sim.Execute(setup, { fights = 20, minFights = 20, seed = 3 })
            check(res.variant ~= nil and res.dps > 0, case[1] .. ": a variant was picked")
        end
        -- Talents matter: two-hand specialization adds damage.
        local base = warriorSetup(Sim, "arms", "2h")
        local without = warriorSetup(Sim, "arms", "2h")
        without.tv.twoHandSpec = 0
        local a = Sim.Execute(base, { fights = 40, minFights = 40, seed = 9, variant = "ms_ww" })
        local b = Sim.Execute(without, { fights = 40, minFights = 40, seed = 9, variant = "ms_ww" })
        check(a.dps > b.dps, string.format("two-hand specialization: %.1f > %.1f", a.dps, b.dps))
    end
end
scenarios.sim_warrior_smoke_era = function() warriorSmoke(11509)() end
scenarios.sim_warrior_smoke_forever = function() warriorSmoke(16001)() end

-- 19: combat mid-job: it waits, then resumes; never starts in combat.
scenarios.sim_paused_in_combat = function()
    local ms = 0
    debugprofilestop = function() return ms end
    local ns = boot(11509)
    local Sim, D = ns.Sim, ns.Data
    local step = D.Step
    D.Step = function() ms = ms + 0.25 step() end     -- each step stands for a quarter ms of work
    MOCK.Tick(6)                                       -- past the login delay
    local setup = warriorSetup(Sim, "arms", "2h")
    MOCK.units.player.combat = true
    local ok, why = Sim.Run(setup, { fights = 40, minFights = 40, variant = "ms_ww" })
    check(not ok and why == "combat", "never starts in combat")
    MOCK.lockdown = true
    MOCK.units.player.combat = false
    check(not Sim.Run(setup, { fights = 40 }), "nor during the lockdown")
    MOCK.lockdown = false
    local landed
    check(Sim.Run(setup, { fights = 40, minFights = 40, variant = "ms_ww", save = false }, function(r) landed = r end), "starts out of combat")
    -- The warm-up's jobs after login go first; then the run's first fights.
    for _ = 1, 500 do
        MOCK.Tick(0.02)
        if Sim.State().fights > 0 then break end
    end
    local before = Sim.State()
    check(before.running and not before.paused and before.fights > 0 and before.fights < 40, "running: " .. before.fights)
    MOCK.units.player.combat = true
    for _ = 1, 20 do MOCK.Tick(0.02) end
    local during = Sim.State()
    check(during.paused and during.fights == before.fights, "paused in combat at " .. during.fights)
    MOCK.units.player.combat = false
    for _ = 1, 2000 do
        if landed then break end
        MOCK.Tick(0.02)
    end
    check(landed and landed.fights == 40 and not Sim.State().running, "resumed and finished")
    D.Step = step
    debugprofilestop = nil
end

-- 21: a job never takes more than its per-frame budget in the mock clock.
scenarios.sim_budget = function()
    local ms = 0
    debugprofilestop = function() return ms end
    local ns = boot(11509)
    local Sim, D = ns.Sim, ns.Data
    local step = D.Step
    D.Step = function() ms = ms + 0.25 step() end
    MOCK.Tick(6)
    -- The login warm-up's jobs (other pages, 5 s after login) done first: on this mock clock they
    -- would run in the simulator's measured frames with no cost of their own.
    for _ = 1, 2000 do MOCK.Tick(0.02) if not D.Busy() then break end end
    check(not D.Busy(), "the warm-up is done before the run")
    local setup = warriorSetup(Sim, "fury", "dw")
    for _, speed in ipairs({ "smooth", "fast", "turbo" }) do
        TALODDB.lootSimSpeed = speed
        local budget = Sim.SPEEDS[speed]
        check(Sim.Budget() == budget, speed .. " budget " .. Sim.Budget())
        local done
        Sim.Run(setup, { fights = 60, minFights = 60, variant = "bt_ww_40", save = false }, function() done = true end)
        local frames, worst = 0, 0
        -- Beside the modelled clock (which paces the job), each frame on the real CPU clock too.
        local cpu = TALOD_CPU_MS or function() return os.clock() * 1000 end
        local real = {}
        while not done and frames < 5000 do
            local t0 = ms
            collectgarbage("stop")
            local c0 = cpu()
            MOCK.Tick(0.02)
            real[#real + 1] = cpu() - c0
            collectgarbage("restart")
            local used = ms - t0
            if used > worst then worst = used end
            frames = frames + 1
        end
        check(done, speed .. ": finished")
        check(budget <= ns.Sim.SLICE_MAX and worst <= 4.07 + 1e-9, string.format("%s: worst frame %.2f ms (slice %.1f, frame budget 4.07)", speed, worst, budget))
        check(frames > 1, speed .. ": spread over frames (" .. frames .. ")")
        T.frameRule("simulator " .. speed .. ", CPU clock", { real })
    end
    TALODDB.lootSimSpeed = nil
    -- Other jobs keep the shared budget.
    check(D.JobState("sim") == nil, "the job is gone when done")
    D.Step = step
    debugprofilestop = nil
end

-- 20: a secret stat refuses the run ("?"), never a guess.
scenarios.sim_secret_input = function()
    local ns = boot(16001, { secrets = true })
    local Sim = ns.Sim
    MOCK.class = "WARRIOR"
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    MOCK.statsHidden = true
    local setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "secret", "secret stats: refused (" .. tostring(why) .. ")")
    MOCK.statsHidden = false
    UnitAttackPower = function() return MOCK.Secret(900), 0, 0 end
    setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "secret", "secret attack power: refused (" .. tostring(why) .. ")")
    UnitAttackPower = function() return 900, 0, 0 end
    MOCK.items[19019] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(19019, "Big Sword")
    setup, why = Sim.CurrentSetup()
    check(setup and setup.spec and setup.mh and setup.mh.kind == "2h", "readable: a setup (" .. tostring(why) .. ")")
    check(setup.sources.stats == "game" and setup.sources.armor == "generated", "sources named")
    check(setup.ambiguous, "no talents read: the spec is a guess, marked")
    -- Nothing simulated yet: no number, the caller shows "?".
    check(Sim.Gain(19019, 16) == nil, "no gain before a run")
    MOCK.units.player.combat = true
    setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "combat", "refused in combat")
    MOCK.units.player.combat = false
    MOCK.class = "DEATHKNIGHT"
    setup, why = Sim.CurrentSetup()
    check(setup == nil and why == "model", "no model: ?")
end

-- 22: results are kept per fingerprint: a gear change drops only what it
-- affects, an older model's numbers say "old model", the oldest go first.
scenarios.sim_fingerprint_cache = function()
    local ns = boot(11509)
    local Sim = ns.Sim
    local mv = Sim.ModelVersion(Sim.ModelFor("WARRIOR"))
    local function result(fp, item, pct)
        return { fp = fp, model = mv, dps = 500, err = 1, fights = 300, shares = { white = 1 },
            outcomes = { white = { miss = 0.08, dodge = 0.065, crit = 0.2 } }, gains = { { item = item, slot = 16, pct = pct, err = 0.1, dps = 5 } },
            weights = { ap = { w = 0.3, err = 0.01 } } }
    end
    Sim.Save(result("aaaa", 100, 2.5))
    Sim.Save(result("bbbb", 200, -1.0))
    local g = Sim.Gain(100, 16, "aaaa", mv)
    check(g and approx(g.pct, 2.5, 1e-9) and not g.old and not g.same, "gain kept for its fingerprint")
    check(Sim.Gain(200, 16, "aaaa", mv) == nil, "another fingerprint's item: not here")
    check(Sim.Gain(200, 16, "bbbb", mv) and Sim.Gain(100, 16, "aaaa", mv), "a new fingerprint drops nothing of the old one")
    -- Another item in a second run keeps the first.
    local r2 = result("aaaa", 101, 0.05)
    Sim.Save(r2)
    check(Sim.Gain(100, 16, "aaaa", mv) and Sim.Gain(101, 16, "aaaa", mv).same, "items add up; a tiny gain reads '≈ same'")
    -- A newer model: the old numbers stay, marked.
    local old = Sim.Gain(100, 16, "aaaa", mv + 1)
    check(old and old.old, "model version changed: old model")
    local run = Sim.LastRun("aaaa", mv + 1)
    check(run and run.old and approx(run.dps, 500, 1e-9) and approx(run.miss, 0.08, 1e-9), "last run read back, old model")
    local w = Sim.Weights("aaaa", mv)
    check(w and approx(w.stats.ap.w, 0.3, 1e-9) and not w.old, "weights read back")
    -- At most MAX_PRINTS fingerprints: the least recently written goes.
    for i = 1, Sim.MAX_PRINTS do Sim.Save(result("f" .. i, 300 + i, 1)) end
    check(Sim.Gain(200, 16, "bbbb", mv) == nil and Sim.Gain(100, 16, "aaaa", mv) == nil, "oldest fingerprints dropped")
    check(Sim.Gain(301, 16, "f1", mv) ~= nil, "newer ones kept")
    -- The store's check keeps good records and quarantines bad ones.
    local key = ns.Store.CharKey()
    TALODDB.lootSim[key].runs.bad = 5
    local def = ns.Store.Def("lootSim")
    local checked = def.check(TALODDB.lootSim)
    check(checked[key].runs.bad == nil and checked[key].runs.f1 ~= nil, "bad record set aside")
    -- A real fingerprint follows your gear.
    MOCK.units.player.level = 60
    UnitDamage = function() return 300, 400, nil, nil, 0, 0, 1 end
    UnitAttackSpeed = function() return 3.6 end
    MOCK.items[19019] = { classID = 2, subclassID = 8, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_STRENGTH_SHORT = 20 } }
    MOCK.items[19020] = { classID = 2, subclassID = 1, equipLoc = "INVTYPE_2HWEAPON", stats = { ITEM_MOD_AGILITY_SHORT = 20 } }
    MOCK.equipped[16] = MOCK.ItemLink(19019, "Big Sword")
    local fp1 = Sim.Fingerprint()
    check(fp1 and Sim.Fingerprint() == fp1, "fingerprint kept while nothing changes")
    MOCK.equipped[16] = MOCK.ItemLink(19020, "Big Axe")
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 16)
    local fp2 = Sim.Fingerprint()
    check(fp2 and fp2 ~= fp1, "a gear change: a new fingerprint")
end

-- Item gains through a job: paired, saved, read back for the slot.
scenarios.sim_item_gain = function()
    local ms = 0
    debugprofilestop = function() return ms end
    local ns = boot(11509)
    local Sim, D = ns.Sim, ns.Data
    local step = D.Step
    D.Step = function() ms = ms + 0.25 step() end
    MOCK.Tick(6)
    MOCK.items[501] = { stats = { ITEM_MOD_STRENGTH_SHORT = 10 }, equipLoc = "INVTYPE_FINGER" }
    MOCK.items[502] = { stats = { ITEM_MOD_STRENGTH_SHORT = 30, ITEM_MOD_HIT_RATING_SHORT = 1 }, equipLoc = "INVTYPE_FINGER" }
    local setup = warriorSetup(Sim, "arms", "2h", { items = { [11] = 501 }, fp = "ring" })
    local landed
    Sim.Run(setup, { fights = 120, minFights = 120, variant = "ms_ww", items = { { 502, 11 } } }, function(r) landed = r end)
    for _ = 1, 3000 do if landed then break end MOCK.Tick(0.02) end
    check(landed and #landed.gains == 1, "one gain")
    local g = landed.gains[1]
    check(g.pct and g.pct > 0 and g.err < g.pct, string.format("+20 Str +1%% hit is a gain: %.2f%% +- %.2f", g.pct or 0, g.err or 0))
    local mv = Sim.ModelVersion(Sim.ModelFor("WARRIOR"))
    -- A forced variant is part of the fingerprint: the run's own print, not the setup's "ring".
    check(landed.fp and landed.fp ~= "ring", "forced variant: its own fingerprint")
    local saved = Sim.Gain(502, 11, landed.fp, mv)
    check(saved and approx(saved.pct, g.pct, 1e-3 * math.max(1, math.abs(g.pct))), "saved for the fingerprint")
    -- An item the client has not loaded: no number.
    MOCK.items[990503] = { uncached = true, stats = {} }   -- an ID no generated data holds
    local s2, why = Sim.WithItem(setup, 990503, 11)
    check(s2 == nil and why == "loading", "unloaded item: ? (" .. tostring(why) .. ")")
    D.Step = step
    debugprofilestop = nil
end
