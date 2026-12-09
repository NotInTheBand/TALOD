-- Refused calls (Probe.lua): when the game refuses one of TALOD's calls
-- (ADDON_ACTION_BLOCKED / FORBIDDEN naming TALOD, fired inside the call),
-- the first 3 distinct event + function names are kept with one stack each,
-- a count, first and last time and the combat flag; further names only add
-- to "other". Another addon's refusals are ignored, nothing goes to chat,
-- /talod probe shows it, and once full a refusal takes no stack.
local scenarios, T = ...
local check, boot, slash = T.check, T.boot, T.slash

-- Counts stack captures (the game's debugstack; plain Lua has none).
local function countStacks()
    local n = { 0 }
    -- From its caller on, as the game's (a C function, no frame of its own).
    debugstack = function() n[1] = n[1] + 1 return debug.traceback("", 2) end
    return n
end

local function probeText()
    slash("probe")
    return table.concat(TALODDB.lastProbe, "\n")
end

-- A call of ours the game refuses, from a function the stack names.
local function RefusedCaller()
    C_GuildInfo.Invite("Someone")
end

scenarios.refusal_log = function()
    local ns = boot(11509)
    local stacks = countStacks()
    MOCK.prints = {}

    -- The real case: a protected call the game keeps for its own UI.
    MOCK.forbidden["C_GuildInfo.Invite"] = true
    RefusedCaller()
    local log = TALODDB.refusals
    check(type(log) == "table" and #log.kept == 1, "first refusal kept")
    local e = log.kept[1]
    check(e.event == "ADDON_ACTION_FORBIDDEN" and e.fn == "UNKNOWN()" and e.count == 1, "event, function, count")
    check(e.combat == false and type(e.first) == "number" and e.last == e.first, "combat flag and times")
    local found = false
    for _, line in ipairs(e.stack) do if line:find("scenarios_refusal_log") then found = true end end
    check(found, "stack names the caller: " .. table.concat(e.stack, " | "))
    check(not table.concat(e.stack, " "):find("Probe%.lua"), "dispatch frames trimmed")
    RefusedCaller()
    check(e.count == 2 and #log.kept == 1 and stacks[1] == 1, "the same refusal counts, no second stack")
    -- In combat later: the flag turns on.
    MOCK.units.player.combat = true
    RefusedCaller()
    check(e.combat == true and e.count == 3, "in combat noted")
    MOCK.units.player.combat = false
    MOCK.forbidden["C_GuildInfo.Invite"] = nil

    -- Another addon's refusal: ignored.
    MOCK.FireEvent("ADDON_ACTION_BLOCKED", "OtherAddon", "UNKNOWN()")
    MOCK.FireEvent("ADDON_ACTION_FORBIDDEN", "OtherAddon", "SomethingElse()")
    check(#log.kept == 1 and log.other == 0 and e.count == 3, "another addon ignored")

    -- Distinct names up to 3, then "other".
    -- From inside a game function (a C one: string.gsub here, its event fired
    -- from code in no addon file, as the game's own) the probe names it.
    string.gsub("x", ".", assert(loadstring("MOCK.FireEvent('ADDON_ACTION_BLOCKED', ADDON_NAME, 'UNKNOWN()')", "=game")))
    -- The stack as the client writes it: our dispatch, the game's own (a
    -- deep [C] one among them), the refused function under a pcall, then ours.
    local plain = debugstack
    debugstack = function()
        stacks[1] = stacks[1] + 1
        return table.concat({
            "[Interface/AddOns/TALOD/Probe.lua]:380: in function <Interface/AddOns/TALOD/Probe.lua:378>",
            "[Interface/AddOns/TALOD/Probe.lua]:420: in function 'OnRefusal'",
            "[C]: in function 'xpcall'",
            "[Interface/AddOns/TALOD/Compat.lua]:243: in function 'SafeCall'",
            "[Interface/AddOns/TALOD/Main.lua]:518: in function <Interface/AddOns/TALOD/Main.lua:508>",
            "[C]: ?",
            "[C]: in function 'securecallfunction'",
            "[C]: ?",
            "[C]: in function 'IsItemInRange'",
            "[C]: in function 'pcall'",
            "[Interface/AddOns/TALOD/Core.lua]:439: in function <Interface/AddOns/TALOD/Core.lua:435>",
            "[Interface/AddOns/TALOD/Core.lua]:470: in function 'RunChecker'",
        }, "\n") .. "\n"
    end
    MOCK.FireEvent("ADDON_ACTION_BLOCKED", ADDON_NAME, "C_FriendList.SendWho()")
    debugstack = plain
    check(#log.kept == 3 and stacks[1] == 3, "three distinct kept")
    MOCK.FireEvent("ADDON_ACTION_FORBIDDEN", ADDON_NAME, "Fourth()")
    MOCK.FireEvent("ADDON_ACTION_BLOCKED", ADDON_NAME, "Fifth()")
    check(#log.kept == 3 and log.other == 2 and stacks[1] == 3, "capped at 3, other counts the rest")

    -- Cost once full: 1000 refusals (about 16 s at 60 a second) take no stack and no new kept entry.
    for i = 1, 1000 do
        MOCK.FireEvent("ADDON_ACTION_FORBIDDEN", ADDON_NAME, i % 2 == 0 and "UNKNOWN()" or "Sixth()")
    end
    check(stacks[1] == 3, "no stack once full: " .. stacks[1])
    check(e.count == 503 and log.other == 502 and #log.kept == 3, "counted: " .. e.count .. " / " .. log.other)
    -- The handler itself, without the mock's dispatch: no string, table or closure per refusal.
    local name = ADDON_NAME
    collectgarbage("collect")
    collectgarbage("stop")
    local kb = collectgarbage("count")
    for i = 1, 1000 do
        ns.Probe.OnRefusal("ADDON_ACTION_FORBIDDEN", name, i % 2 == 0 and "UNKNOWN()" or "Sixth()")
    end
    local grown = (collectgarbage("count") - kb) * 1024
    collectgarbage("restart")
    check(grown == 0 and stacks[1] == 3, "no allocation once full: " .. grown .. " bytes")
    check(e.count == 1003 and log.other == 1002, "counted directly")

    -- The probe shows it.
    local text = probeText()
    check(text:find("refused calls this session: 3 kept, 1002 other", 1, true), "probe header")
    check(text:find("ADDON_ACTION_FORBIDDEN UNKNOWN() x1003  in combat=yes", 1, true), "probe entry")
    check(text:find("    at [^\n]*scenarios_refusal_log"), "probe stack line: " .. table.concat(e.stack, " | "))
    check(text:find("ADDON_ACTION_BLOCKED UNKNOWN() via gsub x1", 1, true), "probe names the game function: " .. table.concat(log.kept[2].stack, " | "))
    -- The client's form: our frame by file and line, the function right above it.
    local real = table.concat(log.kept[3].stack, " | ")
    check(text:find("ADDON_ACTION_BLOCKED C_FriendList.SendWho() via IsItemInRange x1", 1, true), "via in the client's form: " .. real)
    check(text:find("\n    at Core.lua:439: in function <Core.lua:435>\n    at Core.lua:470: in function 'RunChecker'", 1, true),
        "frames in the client's form: " .. real)
    check(not text:find("securecallfunction", 1, true) and not text:find("    at [C]", 1, true), "no dispatch [C] line shown: " .. real)

    -- Nothing in chat or a popup from the refusals (the probe's own line aside).
    for _, line in ipairs(MOCK.prints) do
        check(tostring(line):find("probe done", 1, true), "chat: " .. tostring(line))
    end
    check(not MOCK.popup, "no popup")

    -- A new session starts empty.
    MOCK.FireEvent("PLAYER_LOGOUT")
    check(TALODDB.refusals == log, "saved at logout")
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    boot(11509, { db = TALODDB })
    check(TALODDB.refusals == nil, "cleared at the next load")
    check(probeText():find("refused calls: none this session", 1, true), "probe says none")
    debugstack = nil
end
