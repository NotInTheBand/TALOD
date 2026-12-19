-- TALOD 0.36.12: the guild chat export never locks up on many sessions.
-- An export window with more sessions (S rows) than the block's room used to
-- be cut just before its first chat line; after that receipt the next export
-- cut at the same place again and returned nothing, so the line was never
-- sent. Now the block is cut at the end of the last session that leaves room,
-- and every line goes out over the following exports.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function setupGuild()
    MOCK.SetGuild({ roster = {
        { name = "Alpha", rank = 0, level = 60, classFile = "WARRIOR", online = true },
        { name = "Bravo", rank = 3, level = 30, classFile = "MAGE", online = true },
    } })
    local ns = boot(11509)
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
    TALODDB.guildChatRecord = true
    ns.GuildChat.Recheck()
    ns.GuildActivity.Recheck()
    return ns
end

local function exportAll(GC, opts, limit)
    local sent, rounds, empty = {}, 0, 0
    while rounds < (limit or 40) do
        local lines, n, info = GC.ExportBlock(nil, nil, 0, opts)
        if not lines then break end
        rounds = rounds + 1
        local c = 0
        for _, l in ipairs(lines) do
            local text = l:match("^C%^%d+%^Alpha%^Mockrealm%^(.+)$")
            if text then sent[text] = (sent[text] or 0) + 1 c = c + 1 end
        end
        if c == 0 then empty = empty + 1 end
        local crc = string.format("%08x", rounds)
        check(GC.NoteExport(info.from, info.to, n, crc, "C") and GC.Receipt(info.to, crc, true) == true, "receipted " .. rounds)
    end
    return sent, rounds, empty
end

local function sessions(ns, t0, count, chatAt)
    for i = 0, count - 1 do
        local a = t0 + i * 3600
        MOCK.now = a
        MOCK.Tick(1.1)
        if chatAt and chatAt[i] then
            MOCK.FireEvent("CHAT_MSG_GUILD", chatAt[i], "Alpha-Mockrealm")
        end
        MOCK.now = a + 60
        MOCK.Tick(1.1)
    end
end

-- 60 sessions an hour apart (the gap ends each), chat lines in the second
-- and the last; a block holds 50 rows. Every line reaches the bot.
scenarios.r0312_chat_export_many_sessions = function()
    local ns = setupGuild()
    local GC = ns.GuildChat
    local t0 = MOCK.now - MOCK.now % 3600 + 7200
    sessions(ns, t0, 60, { [1] = "early", [59] = "late" })
    MOCK.now = t0 + 60 * 3600
    local sent, rounds = exportAll(GC, { maxRows = 50 })
    check(sent["early"] == 1 and sent["late"] == 1,
        "both lines sent once over " .. rounds .. " exports: " .. tostring(sent["early"]) .. " / " .. tostring(sent["late"]))
    -- D-2337: a receipt keeps the lines until Tidy up removes what the live site confirmed.
    ns.GuildChat.TidyConfirmed()
    check(#ns.GuildChat.Record().c == 0, "nothing left held after Tidy up")
end

-- The same by bytes: the room the bundle leaves the chat block is small.
scenarios.r0312_chat_export_many_sessions_bytes = function()
    local ns = setupGuild()
    local GC = ns.GuildChat
    local t0 = MOCK.now - MOCK.now % 3600 + 7200
    sessions(ns, t0, 60, { [1] = "early", [59] = "late" })
    MOCK.now = t0 + 60 * 3600
    local sent, rounds = exportAll(GC, { maxBytes = 900 })
    check(sent["early"] == 1 and sent["late"] == 1,
        "both lines sent once over " .. rounds .. " exports: " .. tostring(sent["early"]) .. " / " .. tostring(sent["late"]))
end

-- Design (0.36.11 sign-off): a row's tooltip with a wrapped line gets 4 more
-- at the bottom; one without keeps the game's size.
scenarios.r0312_wrapped_tooltip_padding = function()
    local ns = boot(11509)
    local Tip = ns.Tooltip
    local function row()
        local r = CreateFrame("Button", nil, UIParent)
        r.tipRow = true
        r._l, r._t, r._b = 200, 500, 482
        r:SetSize(300, 18)
        return r
    end
    MOCK.textWidth = function(fs) return #(fs._text or "") * 8 end
    GameTooltip._width = 300
    -- The game sizes the box at each Show; the mock keeps one height, so set it back.
    local show = GameTooltip.Show
    GameTooltip.Show = function(self) self._height = 100 return show(self) end
    Tip.Open(row()):Title(string.rep("long words ", 10)):Show()
    check(GameTooltip:GetHeight() == 104, "wrapped: 4 more at the bottom: " .. tostring(GameTooltip:GetHeight()))
    Tip.Open(row()):Title("short"):Show()
    check(GameTooltip:GetHeight() == 100, "not wrapped: the game's size: " .. tostring(GameTooltip:GetHeight()))
    GameTooltip.Show = show
    MOCK.textWidth = nil
end

-- Review R0312-1: the lockout through P rows. Many members online through
-- one long session make P rows by the hundred; with chat early in it, the
-- block's room is set (a) by rows to just what K + S + P take, (b) by bytes
-- to just under K + S + P and a chat line. Every line ships once, and no
-- export comes back empty while lines are held.
local function bigGuild(n)
    local roster = {}
    for i = 1, n do
        -- Names are letters only (the game's rule; NameOk refuses digits).
        roster[i] = { name = "Memb" .. string.char(97 + i % 26) .. string.char(97 + math.floor(i / 26)), rank = i == 1 and 0 or 3, level = 60, classFile = "WARRIOR", online = true }
    end
    roster[1].name = "Alpha"
    MOCK.SetGuild({ roster = roster })
    local ns = boot(11509)
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
    TALODDB.guildChatRecord = true
    ns.GuildChat.Recheck()
    ns.GuildActivity.Recheck()
    return ns
end

local function longSession(ns, t0, hours, chatAt)
    for m = 0, hours * 12 do
        MOCK.now = t0 + m * 300 - 10
        if chatAt[m] then MOCK.FireEvent("CHAT_MSG_GUILD", chatAt[m], "Alpha-Mockrealm") end
        -- The roster pass (once a minute of play) notes who is online this hour.
        MOCK.Tick(m % 12 == 0 and 61 or 1.1)
    end
end

-- Rows and bytes the K, S and P lines of the whole window take.
local function prefix(GC)
    local lines = GC.ExportBlock(nil, nil, 0, { maxRows = 100000, maxBytes = 10000000 })
    local rows, bytes, c = 0, 0, 0
    for i = 3, #(lines or {}) do
        local k = lines[i]:sub(1, 1)
        if k == "K" or k == "S" or k == "P" then rows, bytes = rows + 1, bytes + #lines[i] + 1 end
        if k == "C" then c = c + 1 end
    end
    return rows, bytes, c
end

local function shipsAll(ns, opts, want)
    local GC = ns.GuildChat
    local sent, rounds = {}, 0
    while rounds < 60 do
        local lines, n, info = GC.ExportBlock(nil, nil, 0, opts)
        if not lines then break end
        rounds = rounds + 1
        for _, l in ipairs(lines) do
            local text = l:match("^C%^%d+%^Alpha%^Mockrealm%^(.+)$")
            if text then sent[text] = (sent[text] or 0) + 1 end
        end
        local crc = string.format("%08x", rounds)
        check(GC.NoteExport(info.from, info.to, n, crc, "C") and GC.Receipt(info.to, crc, true) == true, "receipted " .. rounds)
    end
    for _, w in ipairs(want) do check(sent[w] == 1, "'" .. w .. "' sent once over " .. rounds .. " exports: " .. tostring(sent[w])) end
    GC.TidyConfirmed()   -- D-2337: Tidy up removes what was confirmed
    check(#GC.Record().c == 0, "no line left held after " .. rounds .. " exports and Tidy up")
end

scenarios.r0312_chat_export_p_heavy_rows = function()
    local ns = bigGuild(30)
    local t0 = MOCK.now - MOCK.now % 3600 + 7200
    longSession(ns, t0, 10, { [0] = "early", [100] = "later" })
    MOCK.now = t0 + 10 * 3600 + 60
    local rows, _, c = prefix(ns.GuildChat)
    check(rows > 200 and c == 2, "P-heavy window: " .. rows .. " K/S/P rows, " .. c .. " chat lines")
    shipsAll(ns, { maxRows = rows }, { "early", "later" })
end

scenarios.r0312_chat_export_near_cap_bytes = function()
    local ns = bigGuild(30)
    local t0 = MOCK.now - MOCK.now % 3600 + 7200
    longSession(ns, t0, 10, { [0] = "early", [100] = "later" })
    MOCK.now = t0 + 10 * 3600 + 60
    local _, bytes = prefix(ns.GuildChat)
    -- Just under: K, S and P fit with 10 bytes to spare; a chat line does not.
    shipsAll(ns, { maxBytes = bytes + 10 }, { "early", "later" })
end

-- Property (Review R0312-1): over random windows (guild size, sessions and
-- gaps, chat lines, a row or byte room from tight to roomy), exports with
-- receipts until nothing is left ship every chat line exactly once.
scenarios.r0312_chat_export_random_windows = function()
    local seed = 31211
    for trial = 1, 8 do
        seed = (seed * 1103515245 + 12345) % 2147483648
        math.randomseed(seed)
        for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
        for k in pairs(MOCK.events) do MOCK.events[k] = nil end
        MOCK.timers = {}
        local members = math.random(3, 30)
        local ns = bigGuild(members)
        local GC = ns.GuildChat
        local t = MOCK.now - MOCK.now % 3600 + 7200
        local want, n = {}, 0
        for _ = 1, math.random(2, 12) do
            local steps = math.random(1, 36)               -- 5 minutes to 3 hours
            for m = 0, steps do
                MOCK.now = t + m * 300 - 10
                if math.random() < 0.15 then
                    n = n + 1
                    local text = "line" .. string.char(97 + n % 26) .. string.char(97 + math.floor(n / 26) % 26) .. n
                    MOCK.FireEvent("CHAT_MSG_GUILD", text, "Alpha-Mockrealm")
                    want[#want + 1] = text
                end
                MOCK.Tick((MOCK.now % 3600 < 300) and 61 or 1.1)
            end
            t = t + steps * 300 + math.random(1, 48) * 600   -- a gap: 10 minutes to 8 hours
        end
        MOCK.now = t
        local rows, bytes = prefix(GC)
        local opts
        if math.random() < 0.5 then
            opts = { maxRows = math.max(2 * (members + 12), math.floor(rows * (0.3 + math.random() * 0.8))) }
        else
            opts = { maxBytes = math.max(2 * (members * 24 + 400), math.floor(bytes * (0.3 + math.random() * 0.8))) }
        end
        local sent, rounds = {}, 0
        while rounds < 200 do
            local lines, cnt, info = GC.ExportBlock(nil, nil, 0, opts)
            if not lines then break end
            rounds = rounds + 1
            for _, l in ipairs(lines) do
                local text = l:match("^C%^%d+%^Alpha%^Mockrealm%^(.+)$")
                if text then sent[text] = (sent[text] or 0) + 1 end
            end
            local crc = string.format("%08x", rounds)
            check(GC.NoteExport(info.from, info.to, cnt, crc, "C") and GC.Receipt(info.to, crc, true) == true, "trial " .. trial .. " receipted " .. rounds)
        end
        local where = "trial " .. trial .. " (seed " .. seed .. ", " .. members .. " members, " .. #want .. " lines, rows "
            .. rows .. ", bytes " .. bytes .. ", room " .. tostring(opts.maxRows or opts.maxBytes) .. ", " .. rounds .. " exports)"
        for _, w in ipairs(want) do check(sent[w] == 1, where .. ": '" .. w .. "' sent " .. tostring(sent[w])) end
        GC.TidyConfirmed()   -- D-2337: Tidy up removes what was confirmed
        check(#GC.Record().c == 0, where .. ": no line left held after Tidy up")
    end
end
