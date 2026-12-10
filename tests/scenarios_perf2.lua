local scenarios, T = ...
local check, boot = T.check, T.boot

-- Settings on a real-sized save: the page (13 sections, hundreds of controls)
-- is built on its first open a part at a time, the click building only the
-- first parts and the next frames the rest (it built everything in the click:
-- about 15 ms offline). Login builds none of it. Held to the frame rule is
-- the addon's own Lua in the worst of those frames: its CPU time times the
-- share of its Lua instructions that ran in the addon's files, not in the
-- mock's frames and widgets (tests/wowmock.lua; the game does those in C),
-- counted over the same open on the same save. That figure is an estimate of
-- the addon's Lua only, a floor for the frames' cost in the game (which adds
-- its own widget work); what the change claims is checked without a clock:
-- the click leaves part of the page for the next frames. The page built is
-- the one a build in the click makes (every row in its section, at its place).
local cpuMs = TALOD_CPU_MS or function() return os.clock() * 1000 end

local function relogin()
    MOCK.FireEvent("PLAYER_LOGOUT")
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    return boot(16001, { db = TALODDB })
end

local function settle(ns)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 40000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
end

local function layout(ns)
    local out, n = {}, 0
    for _, row in ipairs(ns.Options.SETTINGS) do
        local r = ns.Options.Row(row.key)
        if r then
            out[row.key] = tostring(r.section) .. "@" .. tostring(r.y)
            n = n + 1
        end
    end
    for _, sec in ipairs(ns.Options.SECTIONS) do out["#" .. sec.key] = tostring(ns.Options.SectionTop(sec.key)) end
    return out, n
end

scenarios.perf2_settings_first_open_frame = function()
    MOCK.SetGuild()
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    T.realSized(ns)
    for _ = 1, 4000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    -- The page built in the click (no clock: no pause).
    ns = relogin()
    ns.Options.Open()
    local clicked, rowsN = layout(ns)
    ns.Options.Toggle()
    local LIMIT = T.FRAME_LIMIT
    local best, untouched, partial, frames = math.huge, true, true, 0
    for run = 1, 3 do
        ns = relogin()
        debugprofilestop = cpuMs
        settle(ns)
        untouched = untouched and ns.Options.SectionTop("general") == nil and not ns.Options.IsBuilt()
        local idle = {}
        for i = 1, 15 do local b = cpuMs() MOCK.Tick(0.016) idle[i] = cpuMs() - b end
        table.sort(idle)
        collectgarbage("collect")
        collectgarbage("stop")
        local t = cpuMs()
        ns.Nav.Go("settings")
        local click = cpuMs() - t
        partial = partial and not ns.Options.IsBuilt()
        local worst, n = click, 0
        while not ns.Options.IsBuilt() and n < 400 do
            local b = cpuMs()
            MOCK.Tick(0.016)
            n = n + 1
            worst = math.max(worst, cpuMs() - b - idle[8])
        end
        collectgarbage("restart")
        frames = n
        print(string.format("Settings first open, run %d: click %.2f ms, worst frame %.2f ms with the mock's frames, "
            .. "built over %d more frames", run, click, worst, n))
        best = math.min(best, worst)
        if run >= 2 and best <= LIMIT then break end
    end
    -- The addon's share of the open's Lua instructions, same open on a new login.
    local again = relogin()
    debugprofilestop = cpuMs
    settle(again)
    local own, all = 0, 0
    debug.sethook(function()
        local i = debug.getinfo(2, "S")
        local src = i and tostring(i.short_src) or ""
        all = all + 1
        if src:find("%.lua$") and not src:find("[/\\]tests[/\\]") then own = own + 1 end
    end, "", 100)
    again.Nav.Go("settings")
    for _ = 1, 400 do if again.Options.IsBuilt() then break end MOCK.Tick(0.016) end
    debug.sethook()
    debugprofilestop = nil
    again.Options.Toggle()
    local share = all > 0 and own / all or 1
    local mine = best * share
    print(string.format("Settings first open, worst frame: %.2f ms, %.0f%% of it the addon's own Lua: %.2f ms", best, share * 100, mine))
    check(all > 100, "the open was sampled: " .. all)
    check(untouched, "login and its warm-up build none of the page")
    check(partial, "the click that opens it builds only the first parts, the next frames the rest")
    check(frames > 0 and frames < 400, "the rest is built over the next frames: " .. frames)
    check(mine <= LIMIT, string.format("each frame of Settings' first open on a real-sized save within the frame rule: "
        .. "the addon's own %.2f ms (%.2f ms with the mock's frames; limit %.2f)", mine, best, LIMIT))
    check(ns.Options.IsShown() and ns.Options.IsBuilt(), "the page is open and whole")
    local spread = layout(ns)
    local diff = {}
    for k, v in pairs(clicked) do if spread[k] ~= v and #diff < 4 then diff[#diff + 1] = k .. " " .. tostring(spread[k]) .. " vs " .. v end end
    for k, v in pairs(spread) do if clicked[k] == nil and #diff < 4 then diff[#diff + 1] = k .. " only in the spread build" end end
    check(rowsN > 100, "the click build has the page's rows: " .. rowsN)
    check(#diff == 0, "the page built over frames is the one built in a click: " .. table.concat(diff, "; "))
    check(TALODDB.errorLog == nil or #TALODDB.errorLog == 0, "no error: " .. tostring(TALODDB.errorLog and TALODDB.errorLog[1] and TALODDB.errorLog[1].message))
end

-- Between the parts of the first open's build, a control another page builds
-- is not taken for a Settings row (its home stays its own); closed half-built,
-- the page waits and goes on when it is open again; a section asked for
-- (OpenSection) has the rest built at once.
scenarios.perf2_settings_spread_build_keeps_homes = function()
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 4000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    local ms = 0
    debugprofilestop = function() ms = ms + 1 return ms end    -- each read 1 ms: a share ends at each step
    ns.Nav.Go("settings")
    check(ns.Options.SectionTop("general") ~= nil and not ns.Options.IsBuilt(), "the click built the first parts only")
    local other = CreateFrame("Frame")
    ns.Options.Widgets.Checkbox(other, -10, "perf2Probe", "A control on another page", "Not a setting of the Settings page.")
    check(ns.Options.Row("perf2Probe") == nil, "a control built meanwhile on another page is no Settings row")
    MOCK.Tick(0.016)
    ns.Options.Toggle()
    check(not ns.Options.IsShown(), "closed half-built")
    local top = layout(ns)
    for _ = 1, 20 do MOCK.Tick(0.016) end
    local still = layout(ns)
    local same = true
    for k, v in pairs(still) do if top[k] ~= v then same = false end end
    check(same and not ns.Options.IsBuilt(), "a closed page is not built further")
    ns.Nav.Go("settings")
    for _ = 1, 2000 do if ns.Options.IsBuilt() then break end MOCK.Tick(0.016) end
    check(ns.Options.IsBuilt() and ns.Options.SectionTop("advanced") ~= nil, "open again, it went on to the end")
    debugprofilestop = nil
    TALODDB.perf2Probe = nil
    -- A section asked for in the middle of a build: the rest at once, then scrolled.
    ns = relogin()
    settle(ns)
    ms = 0
    debugprofilestop = function() ms = ms + 1 return ms end
    ns.Nav.Go("settings")
    check(not ns.Options.IsBuilt(), "a new session's first open builds over frames again")
    ns.Options.OpenSection("advanced")
    debugprofilestop = nil
    check(ns.Options.IsBuilt() and ns.Options.SectionTop("advanced") ~= nil, "OpenSection builds the rest at once")
    check(TALODDB.errorLog == nil or #TALODDB.errorLog == 0, "no error: " .. tostring(TALODDB.errorLog and TALODDB.errorLog[1] and TALODDB.errorLog[1].message))
end
