-- Guild chat kept for the session export (GuildChat.lua): the strip rule,
-- capture (officers only, behind guildChatRecord), the P / S / M / K / H
-- lines, the cap, receipts and the cursor, the store check. Names are made up.
local scenarios, T = ...
local check, boot = T.check, T.boot

local KEY = "Brave Souls-Mockrealm"

local ROSTER = {
    { name = "Alpha", rank = 0, level = 60, classFile = "WARRIOR", online = true },
    { name = "Bravo", rank = 3, level = 30, classFile = "MAGE", online = true },
    { name = "Charlie", rank = 3, level = 20, classFile = "PRIEST", offline = { 0, 0, 3, 0 } },
    { name = "Echo", rank = 2, level = 40, classFile = "ROGUE", offline = { 0, 0, 1, 0 } },
}

local function roster()
    local out = {}
    for i, m in ipairs(ROSTER) do
        local c = {}
        for k, v in pairs(m) do c[k] = v end
        out[i] = c
    end
    return out
end

local function readRoster()
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
end

local function setup(guild, opts)
    guild = guild or {}
    guild.roster = guild.roster or roster()
    MOCK.SetGuild(guild)
    local ns = boot(11509, opts)
    readRoster()
    return ns
end

-- An hour start well after setup (times only move forward).
local function hourAhead()
    return MOCK.now - MOCK.now % 3600 + 7200
end

local function switch(ns, on)
    TALODDB.guildChatRecord = on
    ns.GuildChat.Recheck()
    ns.GuildActivity.Recheck()
end

local function rec(ns) return ns.GuildChat.Record() end

local function count(pattern)
    local n = 0
    for _, line in ipairs(MOCK.prints) do
        if line:find(pattern) then n = n + 1 end
    end
    return n
end

-- The first line starting with prefix.
local function line(lines, prefix)
    for _, l in ipairs(lines or {}) do
        if l:sub(1, #prefix) == prefix then return l end
    end
    return nil
end

local function kinds(lines)
    local n = {}
    for i = 3, #(lines or {}) do
        local k = lines[i]:sub(1, 1)
        n[k] = (n[k] or 0) + 1
    end
    return n
end

-- Every line within the format's limits, blocks in order K S P C H M.
local function wellFormed(lines)
    local ORDER = { K = 1, S = 2, P = 3, C = 4, H = 5, M = 6 }
    check(lines[1] == "TALOD-CHAT^1", "header: " .. tostring(lines[1]))
    check(lines[2]:find("^X%^%d+%^%d+%^%d+%^1$") ~= nil, "X line: " .. tostring(lines[2]))
    local last = 0
    for i, l in ipairs(lines) do
        check(#l <= 480, "line " .. i .. " within 480 bytes")
        check(not l:find("[|\r\n]"), "line " .. i .. " has no bar or line end")
        if i > 2 then
            local o = ORDER[l:sub(1, 1)]
            check(o ~= nil and l:sub(2, 2) == "^", "line " .. i .. " has a known kind: " .. l)
            check(o >= last, "blocks in order at line " .. i .. ": " .. l)
            last = o or last
        end
    end
end

---------------------------------------------------------------------------
scenarios.guildchat_strip_rule = function()
    local ns = setup()
    local GC = ns.GuildChat
    local function plain(s) return GC.Clean(GC.Strip(s), 255) end
    check(plain("|cff1eff00|Hitem:2589::::|h[Linen Cloth]|h|r for sale") == "[Linen Cloth] for sale",
        "item link keeps its shown text: " .. plain("|cff1eff00|Hitem:2589::::|h[Linen Cloth]|h|r for sale"))
    check(plain("|Hplayer:Alpha-Mockrealm|hAlpha|h said so") == "[Alpha] said so", "player link bracketed")
    check(plain("|TInterface\\Icons\\INV_Misc_Coin_01:0|t 5 gold |A:atlas:0:0|a") == "5 gold", "textures and atlas icons go")
    check(plain("|cnGREEN_FONT_COLOR:green|r text") == "green text", "named colours go")
    check(plain("a||b") == "a b", "a typed bar becomes a space")
    check(plain("x^y") == "x y", "the separator becomes a space")
    check(plain("one|ntwo") == "one two", "a line break becomes a space")
    check(plain("tab\there") == "tab here", "control characters become a space")
    check(plain("a\226\128\168b") == "a b", "U+2028 becomes a space")
    check(plain("a\226\128\139b") == "a b", "a format character (U+200B) becomes a space")
    check(plain("caf\195\169") == "caf\195\169", "accents kept")
    check(plain("\255bad") == " bad", "a broken byte becomes a space where it stood")
    check(plain("  padded  ") == "padded", "the line's own spaces at the ends go")
    check(#plain(string.rep("x", 300)) == 255, "cut at 255 characters")
    check(#plain(string.rep("\195\169", 300)) == 510, "cut counts characters, not bytes")

    check(GC.ValidName("Alpha") and GC.ValidName("Lyrah Shadeleaf") and GC.ValidName("\195\137lise"), "names pass")
    check(not GC.ValidName("A") and not GC.ValidName("Al1") and not GC.ValidName("Ab  Cd")
        and not GC.ValidName("Ab Cd Ef") and not GC.ValidName(""), "odd names fail")
    local n, r = GC.NameRealm("Alpha-Mockrealm")
    check(n == "Alpha" and r == "Mockrealm", "name and realm")
    check(GC.NameRealm("A-Mockrealm") == nil, "a name failing the rule is left out")
end

---------------------------------------------------------------------------
scenarios.guildchat_member_records_nothing = function()
    local ns = setup({ rankName = "Member", rankIndex = 3, can = { invite = true } })
    local GC = ns.GuildChat
    switch(ns, true)
    check(GC.Recording() == false, "a member is not recording")
    MOCK.FireEvent("CHAT_MSG_GUILD", "hello", "Alpha-Mockrealm")
    MOCK.FireEvent("CHAT_MSG_SYSTEM", "Charlie has been kicked out of the guild by Alpha.")
    MOCK.FireEvent("GUILD_MOTD", "one")
    MOCK.FireEvent("GUILD_MOTD", "two")
    MOCK.Tick(61)
    check(TALODDB.guildChat == nil or rec(ns) == nil, "nothing kept for a member")
    check(GC.NoteSystem("kick", "Bravo-Mockrealm", "Alpha-Mockrealm") == false, "no events for a member")
    check(GC.ExportBlock(nil, nil, 0) == nil, "no export for a member")
    check(GC.Usage() == 0, "nothing used")
end

---------------------------------------------------------------------------
scenarios.guildchat_switch_on_off = function()
    local ns = setup()
    local GC = ns.GuildChat
    check(TALODDB.guildChatRecord == false, "off by default")
    local base = hourAhead() + 600
    MOCK.now = base
    ns.GuildChat.Recheck()
    MOCK.FireEvent("CHAT_MSG_GUILD", "before the switch", "Alpha-Mockrealm")
    MOCK.Tick(61)
    check(GC.Recording() == false and rec(ns) == nil, "officer, switch off: nothing kept")

    switch(ns, true)
    MOCK.now = base + 10
    MOCK.FireEvent("CHAT_MSG_GUILD", "on now", "Alpha-Mockrealm")
    local r = rec(ns)
    check(r and #r.c == 1, "switch on: the line is kept")
    MOCK.now = base + 20
    MOCK.Tick(1.1)
    check(r.open and r.open[1] == base + 9 and r.open[2] == base + 20, "the span follows the clock")

    switch(ns, false)
    MOCK.now = base + 30
    MOCK.FireEvent("CHAT_MSG_GUILD", "off again", "Alpha-Mockrealm")
    GC.NoteLine(MOCK.Secret("hidden"), "Alpha-Mockrealm")
    MOCK.Tick(1.1)
    r = rec(ns)
    check(#r.c == 1 and next(r.h) == nil, "switch off: no C and no H")
    check(r.open == nil and r.s[1] == (base + 9) .. "," .. (base + 20), "switch off closes the span")
    -- Guild events are not chat: kept whatever the switch.
    MOCK.now = base + 40
    MOCK.FireEvent("CHAT_MSG_SYSTEM", "Charlie has been kicked out of the guild by Alpha.")
    check(#r.m == 1, "an event is kept with the switch off")

    local lines, n = GC.ExportBlock(nil, nil, 0)
    check(lines ~= nil, "export with the switch off")
    wellFormed(lines)
    check(line(lines, "C^" .. (base + 10) .. "^Alpha^Mockrealm^on now"), "the line kept while on is exported")
    check(line(lines, "S^" .. (base + 9) .. "^" .. (base + 20)), "the span while on")
    check(kinds(lines).M == nil, "an event outside every span is not exported (the format has no unrecorded span)")
    check(n == #lines - 2, "row count: " .. tostring(n))
    check(#r.c == 1 and #r.m == 1, "turning it off deleted nothing")

    -- On again: a new span after the gap.
    switch(ns, true)
    MOCK.now = base + 400
    MOCK.FireEvent("CHAT_MSG_GUILD", "back", "Alpha-Mockrealm")
    check(#r.c == 2 and r.open and r.open[1] == base + 399, "on again: a new span")
end

---------------------------------------------------------------------------
-- Spec sample 1: a quiet hour (online, recording, nobody says anything).
scenarios.guildchat_sample_quiet_hour = function()
    local ns = setup()
    local GC = ns.GuildChat
    local hs = hourAhead()
    MOCK.now = hs
    switch(ns, true)
    MOCK.Tick(61)   -- the roster pass: who is online this hour
    for i = 1, 59 do
        MOCK.now = hs + i * 60
        MOCK.Tick(1.1)
    end
    local r = rec(ns)
    check(r and #r.p == 1, "one hour seen online: " .. tostring(r and #r.p))
    check(r.p[1] == hs .. "|Alpha^Mockrealm|Bravo^Mockrealm", "online members: " .. tostring(r.p[1]))
    local lines, n, info = GC.ExportBlock(nil, hs + 3599, 0)
    check(lines ~= nil, "exported")
    wellFormed(lines)
    check(lines[2] == "X^1^" .. (hs - 1) .. "^" .. (hs + 3599) .. "^1", "X line: " .. lines[2])
    check(line(lines, "K^0^Guild Master") and line(lines, "K^3^Member"), "rank names")
    check(line(lines, "S^" .. (hs - 1) .. "^" .. (hs + 3540)), "one span")
    check(line(lines, "P^" .. hs .. "^Alpha^Mockrealm") and line(lines, "P^" .. hs .. "^Bravo^Mockrealm"), "P rows")
    local k = kinds(lines)
    check(k.S == 1 and k.P == 2 and k.C == nil and k.H == nil and k.M == nil, "a quiet hour: K, S and P only")
    check(n == #lines - 2 and info.rows == n and info.seq == 1, "row count and seq")

    -- Someone new online in the same hour: the row is extended, never written twice.
    table.insert(MOCK.guild.roster, { name = "Delta", rank = 4, level = 10, classFile = "ROGUE", online = true })
    readRoster()
    GC.Recheck()
    MOCK.Tick(61)
    check(#r.p == 1 and r.p[1]:find("Delta^Mockrealm", 1, true), "same hour: one row, extended: " .. r.p[1])
end

---------------------------------------------------------------------------
-- Spec sample 2: a busy stretch with a hidden sender, a hidden line, a
-- repeated line and links.
scenarios.guildchat_sample_busy = function()
    local ns = setup(nil, { secrets = true })
    local GC = ns.GuildChat
    local hs = hourAhead()
    local base = hs + 600
    MOCK.now = base
    switch(ns, true)
    MOCK.FireEvent("CHAT_MSG_GUILD", "hello all", "Alpha-Mockrealm")
    MOCK.now = base + 30
    MOCK.FireEvent("CHAT_MSG_GUILD", "hello all", "Alpha-Mockrealm")
    MOCK.now = base + 60
    GC.NoteLine("anyone for |cff1eff00|Hitem:2589::::|h[Linen Cloth]|h|r?", MOCK.Secret("Bravo-Mockrealm"))
    MOCK.now = base + 90
    GC.NoteLine(MOCK.Secret("a hidden line"), "Alpha-Mockrealm")
    MOCK.now = base + 120
    MOCK.FireEvent("CHAT_MSG_GUILD", "lol", "X-Mockrealm")
    MOCK.now = base + 150
    MOCK.FireEvent("CHAT_MSG_GUILD", "|TInterface\\Icons\\INV_Misc_Coin_01:0|t", "Alpha-Mockrealm")
    MOCK.now = base + 180
    MOCK.FireEvent("CHAT_MSG_GUILD", "a^b||c", "Bravo-Mockrealm")
    MOCK.now = base + 200
    MOCK.FireEvent("CHAT_MSG_GUILD", string.rep("x", 300), "Alpha-Mockrealm")

    local r = rec(ns)
    check(#r.c == 5, "five lines kept: " .. #r.c)
    check(r.c[3] == (base + 60) .. "|||anyone for [Linen Cloth]?", "hidden sender: no name, never guessed: " .. r.c[3])
    check(r.h[hs] == (base + 90) .. "," .. (base + 120), "hidden line and odd name counted in H: " .. tostring(r.h[hs]))
    local skipped = GC.Skipped()
    check(skipped.name == 1 and skipped.empty == 1, "left out counted")

    local lines, n = GC.ExportBlock(nil, nil, 0)
    wellFormed(lines)
    local from, to = base - 1, base + 200
    check(lines[2] == "X^1^" .. from .. "^" .. to .. "^1", "X: " .. lines[2])
    check(line(lines, "S^" .. from .. "^" .. to), "one span")
    local c = {}
    for _, l in ipairs(lines) do if l:sub(1, 2) == "C^" then c[#c + 1] = l end end
    check(#c == 5, "five C rows")
    check(c[1] == "C^" .. base .. "^Alpha^Mockrealm^hello all" and c[2] == "C^" .. (base + 30) .. "^Alpha^Mockrealm^hello all",
        "a repeated line is kept twice")
    check(c[3] == "C^" .. (base + 60) .. "^^^anyone for [Linen Cloth]?", "hidden sender row: " .. c[3])
    check(c[4] == "C^" .. (base + 180) .. "^Bravo^Mockrealm^a b c", "separators cleaned: " .. c[4])
    check(c[5] == "C^" .. (base + 200) .. "^Alpha^Mockrealm^" .. string.rep("x", 255), "cut at 255")
    check(line(lines, "H^" .. from .. "^" .. to .. "^2"), "H: two lines not kept")
    check(n == #lines - 2, "row count")

    -- The offset moves every time; the stored ones stay client time.
    local l2 = GC.ExportBlock(nil, nil, 3600)
    check(l2 and l2[2] == "X^1^" .. (from + 3600) .. "^" .. (to + 3600) .. "^1", "offset applied: " .. tostring(l2 and l2[2]))
    check(line(l2, "C^" .. (base + 3600) .. "^Alpha"), "C times moved")
end

---------------------------------------------------------------------------
-- Spec sample 3: a promotion, a kick and a guild log entry, plus motd and
-- rank changes.
scenarios.guildchat_sample_events = function()
    local ns = setup()
    local GC = ns.GuildChat
    local base = hourAhead() + 600
    MOCK.now = base
    switch(ns, true)
    MOCK.Tick(1.1)
    MOCK.now = base + 60
    MOCK.FireEvent("CHAT_MSG_SYSTEM", "Alpha has promoted Bravo to Veteran.")
    MOCK.guild.roster[2].rank = 2
    readRoster()
    MOCK.now = base + 120
    MOCK.FireEvent("CHAT_MSG_SYSTEM", "Charlie has been kicked out of the guild by Alpha.")
    local g = TALODDB.guild.guilds[KEY]
    g.events = g.events or {}
    table.insert(g.events, ns.Guild.PackEvent({ t = base + 100, k = "join", a = "Delta-Mockrealm" }))
    table.insert(g.events, ns.Guild.PackEvent({ t = base + 110, k = "remove", a = "Alpha-Mockrealm", b = "Charlie-Mockrealm" }))

    -- The message of the day: the first read is only remembered.
    MOCK.now = base + 130
    MOCK.FireEvent("GUILD_MOTD", "Raid at 8")
    MOCK.now = base + 140
    MOCK.FireEvent("GUILD_MOTD", "Raid at 9")
    MOCK.now = base + 150
    MOCK.FireEvent("GUILD_MOTD", "Raid at 9")
    -- Rank names.
    MOCK.now = base + 160
    MOCK.FireEvent("GUILD_RANKS_UPDATE")
    MOCK.now = base + 170
    MOCK.guild.ranks[2] = "Elite"
    MOCK.FireEvent("GUILD_RANKS_UPDATE")
    MOCK.Tick(1.1)

    local lines = GC.ExportBlock(nil, nil, 0)
    check(lines ~= nil, "exported")
    wellFormed(lines)
    check(line(lines, "M^" .. (base + 60) .. "^" .. (base + 60) .. "^promote^sys^Bravo^Mockrealm^Alpha^Mockrealm^3^2"),
        "promotion from the system line")
    check(line(lines, "M^" .. (base + 120) .. "^" .. (base + 120) .. "^kick^sys^Charlie^Mockrealm^Alpha^Mockrealm^^"),
        "kick from the system line")
    local diff
    for _, l in ipairs(lines) do if l:find("^promote^diff^Bravo^Mockrealm^", 1, true) then diff = l end end
    check(diff and diff:find("%^" .. (base + 60) .. "%^promote") and diff:sub(-4) == "^3^2", "promotion from the roster: " .. tostring(diff))
    check(line(lines, "M^" .. (base + 100 - 3600) .. "^" .. (base + 100) .. "^join^log^Delta^Mockrealm^^^^"), "join from the guild log")
    check(line(lines, "M^" .. (base + 110 - 3600) .. "^" .. (base + 110) .. "^kick^log^Charlie^Mockrealm^Alpha^Mockrealm^^"),
        "kick from the guild log")
    check(line(lines, "M^" .. (base + 130) .. "^" .. (base + 140) .. "^motd^diff^^^^^^"), "motd change, text not kept")
    check(line(lines, "M^" .. (base + 160) .. "^" .. (base + 170) .. "^rankperm^diff^^^^^^"), "rank change")
    local motd = 0
    for _, l in ipairs(lines) do if l:find("^motd^", 1, true) then motd = motd + 1 end end
    check(motd == 1, "the same motd again adds nothing")
    -- M rows sorted by lo.
    local last = -1
    for _, l in ipairs(lines) do
        local lo = tonumber(l:match("^M%^(%d+)"))
        if lo then
            check(lo >= last, "M sorted: " .. l)
            last = lo
        end
    end
end

---------------------------------------------------------------------------
scenarios.guildchat_cap_warnings = function()
    local ns = setup()
    local GC = ns.GuildChat
    local base = hourAhead() + 600
    MOCK.now = base
    local _, cap = GC.Usage()
    check(cap == 3 * 1024 * 1024, "cap 3 MB")
    -- Old lines already near 70 %.
    local filler = {}
    local text = "|Alpha|Mockrealm|" .. string.rep("y", 400)
    local per = 10 + #text + 40
    for i = 1, math.floor(cap * 0.7 / per) - 1 do filler[i] = (base - 100000 + i) .. text end
    TALODDB.guildChat = { guilds = { [KEY] = { [ns.Store.Me()] = { c = filler } } } }
    switch(ns, true)
    local long = string.rep("z", 255)
    local function until_(cond, max)
        for _ = 1, max do
            if cond() then return true end
            GC.NoteLine(long, "Alpha-Mockrealm")
        end
        return cond()
    end
    local r = rec(ns)
    check(count("70%% full") == 0, "no warning below 70 %")
    check(until_(function() return r.warned == 70 end, 10), "70 % reached")
    check(count("70%% full") == 1, "70 % warned once")
    for _ = 1, 20 do GC.NoteLine(long, "Alpha-Mockrealm") end
    check(count("70%% full") == 1, "still once")
    check(until_(function() return r.warned == 90 end, 3000), "90 % reached")
    check(count("90%% full") == 1 and count("70%% full") == 1, "90 % warned once")
    check(until_(function() return r.lost ~= nil end, 2000), "the cap reached")
    check(count("is full") == 1, "full: said once")
    for _ = 1, 600 do GC.NoteLine(long, "Alpha-Mockrealm") end
    check(count("is full") == 1 and count("90%% full") == 1, "no repeat past the cap")
    local bytes, _, pct = GC.Usage()
    check(bytes <= cap and pct >= 90, "kept under the cap: " .. pct .. "%")
    check(r.lost < base, "only old lines went")
    check(not r.c[1]:find("yyyy", 1, true) or tonumber(r.c[1]:match("^(%d+)")) > r.lost, "the oldest went first")
    for _, s in ipairs(r.c) do
        if tonumber(s:match("^(%d+)")) <= r.lost then check(false, "a line at or before the cut is left: " .. s) break end
    end
    check(r.open and r.open[1] >= r.lost, "the span starts after the cut")
end

---------------------------------------------------------------------------
scenarios.guildchat_receipt_cursor = function()
    local ns = setup()
    local GC = ns.GuildChat
    local base = hourAhead() + 600
    MOCK.now = base
    switch(ns, true)
    local function say(t, text)
        MOCK.now = t
        MOCK.FireEvent("CHAT_MSG_GUILD", text, "Alpha-Mockrealm")
    end
    say(base, "one")
    say(base + 10, "two")
    local l1, n1, i1 = GC.ExportBlock(nil, nil, 0)
    check(i1.from == base - 1 and i1.to == base + 10 and i1.seq == 1, "first export from the oldest span")
    check(GC.NoteExport(i1.from, i1.to, n1, "aaaa0001", "C"), "export noted")
    check(select(2, GC.Receipt(i1.to, "bbbb0001")) == "nomatch", "a wrong CRC: nomatch")

    say(base + 20, "three")
    local _, n2, i2 = GC.ExportBlock(nil, nil, 0)
    check(i2.from == base - 1 and i2.seq == 2, "no receipt yet: from the oldest again, seq 2")
    GC.NoteExport(i2.from, i2.to, n2, "aaaa0002", "C")

    check(GC.Receipt(i1.to, "AAAA-0001", true) == true, "receipt typed with a dash and capitals")
    local r = rec(ns)
    -- D-2337: the receipt moves the cursor; its lines wait for Tidy up.
    check(r.cursor == base + 10 and #r.c == 3, "cursor moved, receipted lines kept for Tidy up")
    check(GC.Confirmed() == 2 and GC.LinesAfterCursor() == 1, "two confirmed, one after the cursor")
    check(GC.TidyConfirmed() == 2 and #r.c == 1 and r.c[1]:find("three", 1, true), "Tidy up removes the receipted lines")
    check(#GC.Exports() == 1, "receipted export dropped")
    check(select(2, GC.Receipt(i2.to, "aaaa0002")) == "order", "made from the older cursor: export again")
    check(select(2, GC.Receipt(i1.to, "aaaa0001")) == "nomatch", "the same receipt again does nothing")

    say(base + 30, "four")
    local l3, n3, i3 = GC.ExportBlock(nil, nil, 0)
    check(i3.from == base + 10 and i3.to == base + 30, "from the cursor")
    check(l3[2] == "X^3^" .. (base + 10) .. "^" .. (base + 30) .. "^1", "X: " .. l3[2])
    check(not line(l3, "C^" .. base .. "^") and line(l3, "C^" .. (base + 20) .. "^Alpha^Mockrealm^three")
        and line(l3, "C^" .. (base + 30) .. "^Alpha^Mockrealm^four"), "only what follows the cursor")
    GC.NoteExport(i3.from, i3.to, n3, "aaaa0003", "C")

    say(base + 40, "five")
    local _, n4, i4 = GC.ExportBlock(i3.to, nil, 0)
    GC.NoteExport(i4.from, i4.to, n4, "aaaa0004", "AC")
    check(select(2, GC.Receipt(i4.to, "aaaa0004")) == "earlier", "a later receipt waits for the earlier one")
    check(GC.Receipt(i3.to, "aaaa0003", true) == true and r.cursor == base + 30, "the earlier one first")
    check(GC.Receipt(i4.to, "aaaa0004", true) == true and r.cursor == base + 40, "then the later one")
    check(GC.TidyConfirmed() == 3 and #r.c == 0 and #GC.Exports() == 0, "everything receipted is gone after Tidy up")
    check(r.open == nil or r.open[1] >= base + 40, "the span starts at the cursor")
    check(GC.ExportBlock(nil, nil, 0) == nil, "nothing after the cursor yet")
end

---------------------------------------------------------------------------
scenarios.guildchat_clear_exported = function()
    -- One receipted export (the cursor), two more exports without a receipt,
    -- one line after them. Times relative to base so two runs compare.
    local function prepare()
        -- A fresh save each time: the runs compare only if none carries the last one's chat.
        local ns = setup(nil, { db = {} })
        local GC = ns.GuildChat
        local base = hourAhead() + 600
        switch(ns, true)
        local function say(t, text)
            MOCK.now = base + t
            MOCK.FireEvent("CHAT_MSG_GUILD", text, "Bravo-Mockrealm")
        end
        check(GC.ClearExported() == false, "nothing exported: nothing to clear")
        say(10, "one")
        local _, n0, i0 = GC.ExportBlock(nil, nil, 0)
        GC.NoteExport(i0.from, i0.to, n0, "cccc0000", "C")
        check(GC.Receipt(i0.to, "cccc0000") == true, "the first export receipted")
        say(20, "two")
        say(30, "three")
        local _, n1, i1 = GC.ExportBlock(nil, nil, 0)
        GC.NoteExport(i1.from, i1.to, n1, "cccc0001", "C")
        say(40, "four")
        local _, n2, i2 = GC.ExportBlock(nil, nil, 0)
        GC.NoteExport(i2.from, i2.to, n2, "cccc0002", "C")
        say(50, "five")
        return ns, GC, base, i1, i2
    end

    local ns, GC, base, i1, i2 = prepare()
    local r = rec(ns)
    local cursor, cursorL, seq, nExports = r.cursor, r.cursorL, r.seq, #GC.Exports()
    check(cursor == base + 10 and i1.from == cursor and i2.from == cursor, "both exports start at the cursor")
    check(GC.ClearExported() == true, "cleared")
    check(r.cursor == cursor and r.cursorL == cursorL and r.seq == seq and #GC.Exports() == nExports,
        "cursor, seq and exports untouched: " .. tostring(r.cursor) .. " " .. tostring(r.seq) .. " " .. #GC.Exports())
    check(r.lost == base + 40, "the cleared stretch is declared lost: " .. tostring(r.lost))
    check(#r.c == 1 and r.c[1]:find("five", 1, true), "lines up to the newest export gone: " .. #r.c)
    for _, sp in ipairs(r.s) do
        check(tonumber(sp:match("^(%d+)")) >= r.lost, "no kept span covers the cleared stretch: " .. sp)
    end
    check(r.open == nil or r.open[1] >= r.lost, "the open span starts after it")
    check(GC.ClearExported() == false, "again: nothing")
    check(ns.ExportUI.ClearPlan().n == 0, "the screen offers nothing more to clear")

    local lines = GC.ExportBlock(nil, nil, 0)
    check(lines and lines[2]:find("^X%^%d+%^" .. cursor .. "%^"), "the next export starts at the old cursor: " .. tostring(lines and lines[2]))
    check(line(lines, "C^" .. (base + 50) .. "^Bravo") and not line(lines, "C^" .. (base + 20) .. "^")
        and not line(lines, "C^" .. (base + 40) .. "^"), "only the line after the clear")
    for _, l in ipairs(lines) do
        local a = l:match("^S%^(%d+)%^")
        if a then check(tonumber(a) >= r.lost, "no S span over the cleared stretch: " .. l) end
    end

    -- Receipts for the exports made before the clear: the same answers as without it.
    -- order "12": the older export first, then the newer (made from the old
    -- cursor: export again), then the older again; "2": the newest alone.
    local function receipts(GC2, b, x1, x2, order)
        local out = {}
        local function add(ok, why) out[#out + 1] = tostring(ok) .. "," .. tostring(why) end
        local function state() out[#out + 1] = tostring(GC2.Record().cursor - b) .. "," .. #GC2.Exports() end
        if order == "12" then
            add(GC2.Receipt(x1.to, "cccc0001"))
            state()
            add(GC2.Receipt(x2.to, "cccc0002"))
            add(GC2.Receipt(x1.to, "cccc0001"))
        else
            add(GC2.Receipt(x2.to, "cccc0002"))
        end
        state()
        return table.concat(out, " | ")
    end
    local want = { ["12"] = "true,nil | 30,1 | false,order | false,nomatch | 30,1", ["2"] = "true,nil | 40,0" }
    for _, order in ipairs({ "12", "2" }) do
        local results = {}
        for _, clear in ipairs({ true, false }) do
            local _, GCx, bx, x1, x2 = prepare()
            if clear then check(GCx.ClearExported() == true, order .. ": cleared first") end
            results[clear] = receipts(GCx, bx, x1, x2, order)
        end
        check(results[true] == results[false] and results[false] == want[order],
            order .. ": receipts answer the same with and without a clear: " .. results[true] .. " / " .. results[false])
    end
end

---------------------------------------------------------------------------
scenarios.guildchat_fresh_store = function()
    local ns = setup()
    local GC = ns.GuildChat
    check(ns.Store.SavedVersion("guildChat") == 1, "store at version 1: " .. tostring(ns.Store.SavedVersion("guildChat")))
    check(GC.Usage() == 0 and #GC.Exports() == 0, "empty")
    check(GC.Receipt(1, "00000000") == false, "no receipt without an export")
    check(GC.ExportBlock(nil, nil, 0) == nil, "nothing to export")
end

scenarios.guildchat_store_check = function()
    local db = { guildChat = { guilds = {
        [KEY] = {
            [1] = {
                c = { "100|Alpha|Mockrealm|hi", "bad", 5, "101|||" },
                p = { "100|Alpha^Mockrealm", "x" },
                s = { "99,200", "x" },
                m = { "100|100|kick|sys|Charlie|Mockrealm|Alpha|Mockrealm||", "1|2" },
                h = { [3600] = "3601,3602", [7200] = {} },
                exports = { { from = 1, to = 2, crc = "0000abcd" }, { from = "x" } },
                open = { "a" },
                cursor = "later",
            },
            [2] = "junk",
        },
        ["Other Guild-Mockrealm"] = 5,
    } } }
    local ns = setup(nil, { db = db })
    local d = TALODDB.guildChat
    local r = d.guilds[KEY][1]
    check(#r.c == 1 and r.c[1] == "100|Alpha|Mockrealm|hi", "chat lines checked")
    check(#r.p == 1 and #r.s == 1 and #r.m == 1, "P, S, M checked")
    check(r.h[3600] == "3601,3602" and r.h[7200] == nil, "H checked")
    check(#r.exports == 1, "exports checked")
    check(r.open == nil and r.cursor == nil, "open span and cursor checked")
    check(d.guilds[KEY][2] == nil and d.guilds["Other Guild-Mockrealm"] == nil, "bad records dropped")
    local n = 0
    for _, q in ipairs(ns.Store.Quarantined()) do
        if q.key == "guildChat" then n = n + 1 end
    end
    check(n >= 10, "set aside, not lost: " .. n)
end

---------------------------------------------------------------------------
-- Byte order (see scenarios_export.lua): P and M rows, and the online names
-- kept per hour, sort the same on every client. Runs under a real collation
-- locale when the machine has one, so a sort left on < fails.
local E_ = "\195\137"   -- "É" in UTF-8
local function underLocale(fn)
    local set = os and os.setlocale
    local was = set and set(nil, "collate") or "C"
    local got
    if set then
        for _, l in ipairs({ "", "en_US.UTF-8", "English_United States.1252", "en-US", "de_DE.UTF-8" }) do
            if set(l, "collate") and (E_ .. "mile") < "Zoe" and "abe" < "Zed" then got = l break end
        end
        if not got then set(was, "collate") end
    end
    local ok, err = pcall(fn, got)
    if set then set(was, "collate") end
    if not ok then error(err, 0) end
end

local function index(lines, wanted)
    for i, l in ipairs(lines or {}) do if l == wanted then return i end end
    return nil
end

scenarios.guildchat_byte_order = function()
    underLocale(function(locale)
        local where = " (collation " .. tostring(locale or "C only") .. ")"
        local ns = setup({ roster = {
            { name = "Alpha", rank = 0, level = 60, classFile = "WARRIOR", online = true },
            { name = E_ .. "mile", rank = 3, level = 30, classFile = "MAGE", online = true },
            { name = "Zoe", rank = 3, level = 20, classFile = "PRIEST", online = true },
        } })
        local GC = ns.GuildChat
        local hs = hourAhead()
        MOCK.now = hs
        switch(ns, true)
        MOCK.Tick(61)
        local r = rec(ns)
        check(r and r.p[1] == hs .. "|Alpha^Mockrealm|Zoe^Mockrealm|" .. E_ .. "mile^Mockrealm",
            "online names kept by bytes: " .. tostring(r and r.p[1]) .. where)
        -- Two joins seen at the same moment: M rows by bytes too.
        local t = hs + 120
        r.m[#r.m + 1] = t .. "|" .. t .. "|join|sys|" .. E_ .. "mile|Mockrealm||||"
        r.m[#r.m + 1] = t .. "|" .. t .. "|join|sys|Zoe|Mockrealm||||"
        for i = 1, 10 do
            MOCK.now = hs + i * 60
            MOCK.Tick(1.1)
        end
        local lines = GC.ExportBlock(nil, nil, 0)
        check(lines ~= nil, "exported")
        wellFormed(lines)
        local pz, pe = index(lines, "P^" .. hs .. "^Zoe^Mockrealm"), index(lines, "P^" .. hs .. "^" .. E_ .. "mile^Mockrealm")
        check(pz and pe and pz < pe, "P rows by bytes: Zoe first" .. where)
        local mz = index(lines, "M^" .. t .. "^" .. t .. "^join^sys^Zoe^Mockrealm^^^^")
        local me = index(lines, "M^" .. t .. "^" .. t .. "^join^sys^" .. E_ .. "mile^Mockrealm^^^^")
        check(mz and me and mz < me, "M rows by bytes: Zoe first" .. where)
    end)
end

-- The same bundle noted twice (a re-export): one entry, where it stands.
scenarios.guildchat_reexport_once = function()
    local ns = setup()
    local GC = ns.GuildChat
    local base = hourAhead() + 600
    switch(ns, true)
    MOCK.now = base
    MOCK.FireEvent("CHAT_MSG_GUILD", "one", "Bravo-Mockrealm")
    local _, n, info = GC.ExportBlock(nil, nil, 0)
    check(GC.NoteExport(info.from, info.to, n, "dddd0001", "C"), "noted")
    check(GC.NoteExport(info.from, info.to, n, "dddd0001", "C"), "noted again")
    check(#GC.Exports() == 1, "one entry for one bundle: " .. #GC.Exports())
    MOCK.now = base + 10
    MOCK.FireEvent("CHAT_MSG_GUILD", "two", "Bravo-Mockrealm")
    local _, n2, info2 = GC.ExportBlock(nil, nil, 0)
    GC.NoteExport(info2.from, info2.to, n2, "dddd0002", "AC")
    MOCK.now = base + 20
    GC.NoteExport(info.from, info.to, n, "DDDD-0001", "C")
    local list = GC.Exports()
    check(#list == 2 and list[1].crc == "dddd0001" and list[2].crc == "dddd0002", "the first keeps its place")
    check(list[1].at == base + 20, "and is refreshed")
    check(GC.Receipt(info.to, "dddd0001") == true, "its receipt still works")
end

---------------------------------------------------------------------------
-- D-162: K, S, H, M, C rules, format characters and combining marks.
scenarios.guildchat_d162_text = function()
    local ns = setup()
    local GC = ns.GuildChat
    check(GC.Clean("a\224\162\144b") == "a b", "U+0890 becomes a space")
    check(GC.Clean("a\226\128\168b\226\128\169c") == "a b c", "line and paragraph separators")
    check(GC.ValidRealm("Mockrealm") and not GC.ValidRealm("Mocke\204\129realm"), "a realm with a combining mark")
    check(not GC.ValidName("Zoe\204\129"), "a name with a combining mark")
    switch(ns, true)
    MOCK.FireEvent("CHAT_MSG_GUILD", "hi", "Zoe\204\129-Mockrealm")
    check(GC.Skipped().name == 1 and #rec(ns).c == 0, "a sender with a combining mark is left out and counted")
end

scenarios.guildchat_d162_rows = function()
    local ns = setup()
    local GC = ns.GuildChat
    local hs = hourAhead()
    MOCK.now = hs
    switch(ns, true)
    MOCK.FireEvent("CHAT_MSG_GUILD", "one", "Alpha-Mockrealm")
    local r = rec(ns)
    -- A log written by hand: two spans that overlap, a third later.
    r.s = { (hs + 100) .. "," .. (hs + 500), (hs + 300) .. "," .. (hs + 900),
        (hs + 4 * 3600) .. "," .. (hs + 4 * 3600 + 600) }
    r.open = nil
    r.p = {}
    -- C: one line older than the one before it (the clock set back).
    r.c = { (hs + 200) .. "|Alpha|Mockrealm|first", (hs + 150) .. "|Alpha|Mockrealm|older",
        (hs + 400) .. "|Alpha|Mockrealm|later" }
    -- H: one hour inside a span, one in the gap between spans.
    r.h = { [hs] = tostring(hs + 200), [hs + 7200] = tostring(hs + 7300) }
    -- M: a join with no member, a motd that names one, a kick.
    r.m = { (hs + 200) .. "|" .. (hs + 200) .. "|join|sys||||||",
        (hs + 300) .. "|" .. (hs + 300) .. "|motd|diff|Zed|Mockrealm||||",
        (hs + 250) .. "|" .. (hs + 250) .. "|kick|sys|Zoe|Mockrealm|Alpha|Mockrealm||" }
    r.gen = (r.gen or 0) + 1
    local g = ns.Guild.Data()
    g.ranks = { [3] = "Member", [0] = "Guild Master", [12] = "Too far", [1] = "" }
    MOCK.now = hs + 5 * 3600

    local lines, n, info = GC.ExportBlock(nil, nil, 0)
    check(lines ~= nil, "exported")
    wellFormed(lines)
    local x = { lines[2]:match("^X%^%d+%^(%d+)%^(%d+)%^") }
    local xf, xt = tonumber(x[1]), tonumber(x[2])
    local K, S, C, H, M = {}, {}, {}, {}, {}
    for _, l in ipairs(lines) do
        local k = l:sub(1, 2)
        if k == "K^" then K[#K + 1] = l elseif k == "S^" then S[#S + 1] = l elseif k == "C^" then C[#C + 1] = l
        elseif k == "H^" then H[#H + 1] = l elseif k == "M^" then M[#M + 1] = l end
    end
    check(#K == 2 and K[1] == "K^0^Guild Master" and K[2] == "K^3^Member", "K: 0-9, unique, ascending: " .. table.concat(K, " / "))
    check(#S == 2 and S[1] == "S^" .. (hs + 100) .. "^" .. (hs + 900)
        and S[2] == "S^" .. (hs + 4 * 3600) .. "^" .. (hs + 4 * 3600 + 600), "S: overlapping spans joined: " .. table.concat(S, " / "))
    local spans, last = {}, nil
    for _, l in ipairs(S) do
        local a, b = l:match("^S%^(%d+)%^(%d+)$")
        a, b = tonumber(a), tonumber(b)
        check(a < b and a >= xf and b <= xt, "S inside X, from < to: " .. l)
        check(not last or a >= last, "S sorted, touching at most: " .. l)
        last = b
        spans[#spans + 1] = { a, b }
    end
    check(#C == 2 and C[1]:find("^first$") == nil and C[1] == "C^" .. (hs + 200) .. "^Alpha^Mockrealm^first"
        and C[2] == "C^" .. (hs + 400) .. "^Alpha^Mockrealm^later", "C by time, the older line left out: " .. table.concat(C, " / "))
    check(#H == 1 and H[1] == "H^" .. (hs + 100) .. "^" .. (hs + 3600) .. "^1", "H: only the hour inside a span: " .. table.concat(H, " / "))
    for _, l in ipairs(H) do
        local a, b = l:match("^H%^(%d+)%^(%d+)")
        a, b = tonumber(a), tonumber(b)
        local ok = false
        for _, sp in ipairs(spans) do if sp[1] < b and sp[2] >= a then ok = true end end
        check(a < b and ok, "H overlaps a span: " .. l)
    end
    check(#M == 2 and M[1] == "M^" .. (hs + 250) .. "^" .. (hs + 250) .. "^kick^sys^Zoe^Mockrealm^Alpha^Mockrealm^^"
        and M[2] == "M^" .. (hs + 300) .. "^" .. (hs + 300) .. "^motd^diff^^^^^^", "M: no member = left out, motd names none: "
        .. table.concat(M, " / "))
    check(info.dropped and info.dropped.c == 1 and info.dropped.h == 1 and info.dropped.m == 1, "each left-out row counted")
    check(n == #lines - 2, "row count")
end

---------------------------------------------------------------------------
-- Real bundles for the independent checker (tests/session_check.py): with
-- TALOD_BUNDLE_DIR set, writes att.txt (groups only), chat.txt (guild chat
-- only) and limits.txt (32 groups, one with 200 R and 100 B lines, and chat),
-- each with <name>.codes holding the A / C / AC receipt codes the addon
-- accepts. Without it the bundles are only built and checked here.
local function groupRecord(ns, start, stop, members, bench)
    local G = ns.Groups
    local d = G.Store()
    d.n = d.n + 1
    local s = { id = d.n, c = ns.Store.Me(), kind = #members > 4 and "raid" or "party", packed = true, start = start,
        stop = stop, last = stop, so = 0, zones = { Westfall = stop - start }, zi = { Westfall = "none" }, m = {} }
    for _, m in ipairs(members) do s.m[#s.m + 1] = G.PackMember(m) end
    d.list[#d.list + 1] = s
    for _, key in ipairs(bench or {}) do G.AddBench(s, key) end
    return s
end

local function made(i)
    local a, b, c = i % 26, math.floor(i / 26) % 26, math.floor(i / 676) % 26
    return "M" .. string.char(97 + a) .. string.char(97 + b) .. string.char(97 + c) .. "x"
end

local function people(prefix, n, start, stop)
    local out = {}
    for i = 1, n do
        out[i] = { key = made(i) .. prefix .. "-Mockrealm", cls = "MAGE", lvl = 30, join = start, left = stop,
            secs = stop - start - i }
    end
    return out
end

local function chatter(ns, base, n)
    switch(ns, true)
    MOCK.Tick(61)
    for i = 1, n do
        MOCK.now = base + i * 20
        MOCK.FireEvent("CHAT_MSG_GUILD", "line " .. i .. " |cff1eff00|Hitem:2589::::|h[Linen Cloth]|h|r ^ ok",
            (i % 2 == 0 and "Alpha" or "Bravo") .. "-Mockrealm")
        if i % 3 == 0 then MOCK.Tick(1.1) end
    end
end

-- The sample scenarios start 40 days back, so every time in a sample bundle
-- lies in the past (TIS refuses a time in the future).
local function pastSetup(...)
    MOCK.now = MOCK.now - 40 * 86400
    return setup(...)
end

local function dump(ns, name, r)
    check(r and r.text and r.crc, name .. ": built")
    local clock = os.time()
    for v in r.text:gmatch("%d+") do
        if #v == 10 then check(tonumber(v) < clock, name .. ": a time in the future: " .. v) end
    end
    local E = ns.Export
    check(E.Validate(r.text) == true, name .. ": the addon's own check")
    local dir = os.getenv and os.getenv("TALOD_BUNDLE_DIR")
    if not dir or dir == "" then return end
    local f = assert(io.open(dir .. "/" .. name .. ".txt", "wb"))
    f:write(r.text)
    f:close()
    f = assert(io.open(dir .. "/" .. name .. ".codes", "wb"))
    for _, parts in ipairs({ "A", "C", "AC" }) do
        f:write(parts .. " " .. E.ShowCode(E.ReceiptCode(r.crc, r.to or 0, r.rows, parts)) .. "\n")
    end
    f:close()
end

-- One scenario each: every boot in one Lua state adds an addon copy that
-- also hears the events.
scenarios.export_bundle_att = function()
    local ns = pastSetup()
    local base = MOCK.now - 3 * 86400
    local s = groupRecord(ns, base, base + 3600, people("", 4, base, base + 3600), { "Benchy-Mockrealm" })
    s.evt = base + 600   -- an event party (D-1503): the first block carries a V line
    groupRecord(ns, base + 7200, base + 9000, people("", 2, base + 7200, base + 9000))
    local r = ns.Export.Compose({ chat = false })
    check(r and r.blocks == 2 and not r.chat, "groups only")
    local _, vs = r.text:gsub("\nV%^event%^", "")
    check(vs == 1 and r.text:find("\nV^event^" .. (base + 600) .. "\n", 1, true), "one V line, for the flagged group")
    dump(ns, "att", r)
end

scenarios.export_bundle_chat = function()
    local ns = pastSetup()
    chatter(ns, hourAhead() + 600, 60)
    local r = ns.Export.Compose()
    check(r and r.blocks == 0 and r.chat, "chat only")
    dump(ns, "chat", r)
end

-- At the limits: 33 groups (32 go), one with 210 players and 110 benched, and chat.
scenarios.export_bundle_limits = function()
    local ns = pastSetup()
    local t = MOCK.now - 5 * 86400
    local bench = {}
    for i = 1, 110 do bench[i] = made(i + 1000) .. "-Mockrealm" end
    groupRecord(ns, t, t + 7200, people("", 210, t, t + 7200), bench)
    for i = 1, 32 do
        local s0 = t + 10000 + i * 4000
        groupRecord(ns, s0, s0 + 1800, people("", 3, s0, s0 + 1800))
    end
    chatter(ns, hourAhead() + 600, 300)
    local r = ns.Export.Compose()
    check(r and r.blocks == 32 and r.chat, "32 groups and chat: " .. tostring(r and r.blocks))
    check(r.text:find("\nB^", 1, true), "benched lines")
    local R, B = 0, 0
    local first = r.text:match("TALOD%-ATT%^1\n(.-)TALOD%-ATT")
    for l in first:gmatch("([^\n]*)\n") do
        if l:sub(1, 2) == "R^" then R = R + 1 elseif l:sub(1, 2) == "B^" then B = B + 1 end
    end
    check(R == 200 and B == 100, "the big group at 200 R and 100 B: " .. R .. " " .. B)
    dump(ns, "limits", r)
end

-- The list of exports is trimmed by age: a bundle made again (refreshed in
-- place at the front) stays; the oldest other one goes.
scenarios.guildchat_exports_trim_oldest = function()
    local ns = setup()
    local GC = ns.GuildChat
    switch(ns, true)
    MOCK.FireEvent("CHAT_MSG_GUILD", "one", "Bravo-Mockrealm")
    local t0 = MOCK.now
    for i = 1, 8 do
        MOCK.now = t0 + i
        GC.NoteExport(1000 + i, 2000 + i, 1, string.format("eeee%04d", i), "C")
    end
    MOCK.now = t0 + 20
    GC.NoteExport(1001, 2001, 1, "eeee0001", "C")
    MOCK.now = t0 + 21
    GC.NoteExport(1009, 2009, 1, "eeee0009", "C")
    local have = {}
    for _, x in ipairs(GC.Exports()) do have[x.crc] = true end
    check(#GC.Exports() == 8, "8 kept: " .. #GC.Exports())
    check(have.eeee0001 and have.eeee0009 and not have.eeee0002, "the refreshed one kept, the oldest other one gone")
end

---------------------------------------------------------------------------
-- D-167: ignorable characters and spaces, realms, the 2024 floor, H bounds.
scenarios.guildchat_d167_chars = function()
    local ns = setup()
    local GC = ns.GuildChat
    for i, ch in ipairs({ "\194\160", "\226\128\128", "\227\128\128", "\227\133\164", "\239\184\143", "\205\143" }) do
        check(GC.Clean("a" .. ch .. "b") == "a b", "becomes a space in free text: " .. i)
        check(not GC.ValidRealm("Mock" .. ch .. "realm"), "refused in a realm: " .. i)
        check(not GC.ValidName("Mi" .. ch .. "ra"), "refused in a name: " .. i)
    end
    check(GC.ValidRealm("Mock Realm") and not GC.ValidRealm("Mock  Realm"), "a doubled space refused in a realm")
    for _, lm in ipairs({ "\202\176", "\227\128\133", "\234\128\149" }) do
        check(not GC.ValidName("Mira" .. lm), "a modifier letter refused in a name")
    end
    check(GC.Clean("plain") == "plain", "ASCII untouched")
end

-- Rows from before 2024 (after the offset) are left out and counted, never
-- moved; the window starts at 2024 at the earliest.
scenarios.guildchat_d167_floor = function()
    local ns = setup()
    local GC = ns.GuildChat
    local FLOOR = 1704067200
    local hs = hourAhead()
    MOCK.now = hs
    switch(ns, true)
    MOCK.FireEvent("CHAT_MSG_GUILD", "one", "Alpha-Mockrealm")
    local r = rec(ns)
    -- The server clock puts hs at 2024-01-01 00:00 + 2 h: the first two hours
    -- of the record lie before 2024.
    local off = (FLOOR + 7200) - hs
    local h0 = hs - 4 * 3600   -- server FLOOR - 7200
    r.s = { h0 .. "," .. (hs + 3000) }
    r.open = nil
    r.p = { h0 .. "|Alpha^Mockrealm", hs .. "|Bravo^Mockrealm" }
    r.c = { (h0 + 100) .. "|Alpha|Mockrealm|old", (hs + 100) .. "|Alpha|Mockrealm|new" }
    r.h = { [h0] = tostring(h0 + 200), [hs] = tostring(hs + 200) }
    r.m = { (h0 + 300) .. "|" .. (h0 + 300) .. "|motd|diff||||||", (hs + 300) .. "|" .. (hs + 300) .. "|motd|diff||||||" }
    r.gen = (r.gen or 0) + 1
    MOCK.now = hs + 3600

    local lines, n, info = GC.ExportBlock(nil, nil, off)
    check(lines ~= nil, "exported")
    local xf = tonumber(lines[2]:match("^X%^%d+%^(%d+)%^"))
    check(xf and xf >= FLOOR, "X starts in 2024 at the earliest: " .. tostring(xf))
    for i = 2, #lines do
        for t in lines[i]:gmatch("%^(%d%d%d%d%d%d%d%d%d%d)%f[^%d]") do
            check(tonumber(t) >= FLOOR, "no time before 2024: " .. lines[i])
        end
    end
    local d = info and info.dropped or {}
    check(d.c == 1 and d.h == 1 and d.m == 1 and d.p == 1, "each old row counted: c " .. tostring(d.c) .. " h "
        .. tostring(d.h) .. " m " .. tostring(d.m) .. " p " .. tostring(d.p))
    local has = table.concat(lines, "\n")
    check(has:find("^new", 1, true) and not has:find("^old", 1, true), "the new line kept, the old one left out")
end

-- H: at most 100000 lines an hour (capped, noted), never longer than an hour.
scenarios.guildchat_d167_hcap = function()
    local ns = setup()
    local GC = ns.GuildChat
    local hs = hourAhead()
    MOCK.now = hs
    switch(ns, true)
    MOCK.FireEvent("CHAT_MSG_GUILD", "one", "Alpha-Mockrealm")
    local r = rec(ns)
    r.s = { (hs + 10) .. "," .. (hs + 3 * 3600) }
    r.open = nil
    r.p, r.c, r.m = {}, { (hs + 20) .. "|Alpha|Mockrealm|hi" }, {}
    local many = {}
    for i = 1, 100001 do many[i] = hs + 100 + i % 3000 end
    r.h = { [hs] = table.concat(many, ","), [hs + 3600] = tostring(hs + 3700) }
    many = nil
    r.gen = (r.gen or 0) + 1
    MOCK.now = hs + 4 * 3600
    local lines, n, info = GC.ExportBlock(nil, nil, 0)
    check(lines ~= nil, "exported")
    local H = {}
    for _, l in ipairs(lines) do if l:sub(1, 2) == "H^" then H[#H + 1] = l end end
    check(#H == 2, "two hours: " .. table.concat(H, " / "))
    for _, l in ipairs(H) do
        local a, b, c = l:match("^H%^(%d+)%^(%d+)%^(%d+)$")
        a, b, c = tonumber(a), tonumber(b), tonumber(c)
        check(b - a <= 3600 and c <= 100000, "within an hour, at most 100000: " .. l)
    end
    check(H[1]:match("%^(%d+)$") == "100000", "the full hour capped: " .. H[1])
    check(info.dropped and info.dropped.hcap == 1, "the cap noted")
end

-- U+3164 Hangul filler, as TIS's parser sample: a chat line starting with it,
-- a rank named only with it, a guild name starting with it. Each filler is a
-- space where it stood; the guild is the same bytes in G and in every R line
-- of a member of that guild. Written out as filler.txt with the others.
scenarios.export_bundle_filler = function()
    local F = "\227\133\164"
    local ns = pastSetup({ name = F .. "Brave Souls", rankName = "Officer", rankIndex = 1,
        ranks = { [0] = "Guild Master", [1] = "Officer", [2] = F .. F .. F, [3] = "Member" } })
    local g = ns.Guild.Data()
    if g then g.ranks = { [0] = "Guild Master", [1] = "Officer", [2] = F .. F .. F, [3] = "Member" } end
    local base = MOCK.now - 3 * 86400
    local mem = people("", 3, base, base + 3600)
    for _, m in ipairs(mem) do m.g, m.gr = F .. "Brave Souls", "Member" end
    mem[3].g, mem[3].gr = "Other Guild", "Recruit"
    groupRecord(ns, base, base + 3600, mem)
    switch(ns, true)
    MOCK.Tick(61)
    MOCK.now = hourAhead() + 600
    MOCK.FireEvent("CHAT_MSG_GUILD", F .. "hello from the filler", "Alpha-Mockrealm")
    MOCK.now = MOCK.now + 20
    MOCK.FireEvent("CHAT_MSG_GUILD", "a plain line", "Bravo-Mockrealm")
    MOCK.Tick(1.1)
    local r = ns.Export.Compose()
    check(r and r.blocks == 1 and r.chat, "groups and chat")
    local text = r.text
    check(not text:find(F, 1, true), "no filler left in the bundle")
    local gGuild = text:match("\nG%^([^%^\n]*)%^")
    check(gGuild == " Brave Souls", "G guild: the filler a space: [" .. tostring(gGuild) .. "]")
    local same, other = 0, 0
    for line in text:gmatch("\nR%^([^\n]*)") do
        local f = {}
        for v in (line .. "^"):gmatch("([^%^]*)%^") do f[#f + 1] = v end
        if f[5] == gGuild then same = same + 1 elseif f[5] == "Other Guild" then other = other + 1 end
    end
    -- The exporter and two members in that guild, one member in another.
    check(same == 3 and other == 1, "R guild bytes equal G's for members of that guild: " .. same .. " / " .. other)
    check(text:find("\nC%^%d+%^Alpha%^Mockrealm%^ hello from the filler\n"), "chat line: the filler a leading space")
    check(text:find("\nK^2^   \n", 1, true), "rank of fillers: three spaces")
    check(ns.Export.GuildText(F .. F) == "  " and not ns.Export.GuildText(F .. F):find("[^ ]"),
        "a guild of fillers only has nothing readable (refused by the existing guild check)")
    check(not ns.GuildChat.ValidRealm(" Mockrealm") and not ns.GuildChat.ValidRealm("Mockrealm ")
        and not ns.GuildChat.ValidRealm("Mock  realm") and not ns.Export.RealmOk(" Mockrealm"), "realms: no edge or doubled spaces")
    dump(ns, "filler", r)
end

-- An hour over the cap that is not sent (before 2024, or outside every span)
-- is counted under h only, never also as capped.
scenarios.guildchat_d167_hcap_sent_only = function()
    local ns = setup()
    local GC = ns.GuildChat
    local FLOOR = 1704067200
    local hs = hourAhead()
    MOCK.now = hs
    switch(ns, true)
    MOCK.FireEvent("CHAT_MSG_GUILD", "one", "Alpha-Mockrealm")
    local r = rec(ns)
    local off = (FLOOR + 7200) - hs
    local h0 = hs - 4 * 3600   -- server FLOOR - 7200: before 2024
    -- One span in 2024, a gap hour after it, a later span.
    r.s = { hs .. "," .. (hs + 1800), (hs + 3 * 3600) .. "," .. (hs + 3 * 3600 + 600) }
    r.open = nil
    r.p, r.m = {}, {}
    r.c = { (hs + 20) .. "|Alpha|Mockrealm|hi" }
    local function many(at)
        local t = {}
        for i = 1, 100001 do t[i] = at + 100 + i % 3000 end
        return table.concat(t, ",")
    end
    r.h = { [h0] = many(h0), [hs + 7200] = many(hs + 7200) }
    r.gen = (r.gen or 0) + 1
    MOCK.now = hs + 4 * 3600
    local lines, n, info = GC.ExportBlock(nil, nil, off)
    check(lines ~= nil, "exported")
    for _, l in ipairs(lines) do check(l:sub(1, 2) ~= "H^", "no H row sent: " .. l) end
    local d = info.dropped
    check(d.h == 2 and d.hcap == 0, "both hours under h only: h " .. tostring(d.h) .. " hcap " .. tostring(d.hcap))
end

-- The tick: not recording, it never looks the record up (no Store.Me, no
-- guild key) after the one check that closes a span left open; recording, it
-- keeps the open span within SPAN_STEP (5 s) of now; stopping closes it once.
scenarios.guildchat_tick_cheap = function()
    local ns = setup()
    local GC = ns.GuildChat
    switch(ns, false)
    MOCK.Tick(2.1)                     -- the first check since login
    -- Only the guild chat file's own lookups count (other modules call these too).
    local realMe, realKey, calls = ns.Store.Me, ns.Guild.Key, 0
    local function mine()
        local info = debug.getinfo(3, "S")
        if info and info.source and info.source:find("GuildChat%.lua$") then calls = calls + 1 end
    end
    ns.Store.Me = function(...) mine() return realMe(...) end
    ns.Guild.Key = function(...) mine() return realKey(...) end
    for _ = 1, 40 do MOCK.Tick(1.1) end
    check(calls == 0, "not recording: no record lookups in 44 s of ticks: " .. calls)
    ns.Store.Me, ns.Guild.Key = realMe, realKey
    switch(ns, true)
    MOCK.Tick(1.1)
    local r = rec(ns)
    check(r and r.open, "recording: a span is open")
    for _ = 1, 30 do MOCK.Tick(1.1) end
    check(time() - r.open[2] <= 5, "the open span stays within 5 s of now: " .. (time() - r.open[2]))
    switch(ns, false)
    MOCK.Tick(1.1)
    check(r.open == nil and #r.s >= 1, "stopping closes the span once")
end

-- D-172: the X window has no span and no age limit. An officer away 20 days
-- (cursor at day 0, two hours played on day 20) gets one bundle: X from the
-- cursor to now, holding those two hours, nothing cut, no second round.
-- Written out as absence.txt with the other samples.
scenarios.guildchat_d172_long_absence = function()
    local ns = pastSetup()
    local GC = ns.GuildChat
    local day0 = hourAhead() + 600
    MOCK.now = day0
    switch(ns, true)
    local function say(t, text, who)
        MOCK.now = t
        MOCK.FireEvent("CHAT_MSG_GUILD", text, (who or "Alpha") .. "-Mockrealm")
    end
    say(day0, "before the break")
    local _, n0, i0 = GC.ExportBlock(nil, nil, 0)
    check(i0 and GC.NoteExport(i0.from, i0.to, n0, "abcd0001", "C") and GC.Receipt(i0.to, "abcd0001", true) == true, "day 0 receipted")
    local r = rec(ns)
    local cursor = r.cursor
    check(cursor == day0, "cursor at day 0")
    -- Twenty days later: two hours online, a line every ten minutes.
    local back = day0 + 20 * 86400
    MOCK.now = back
    MOCK.Tick(1.1)
    for i = 0, 12 do
        say(back + i * 600, "line " .. i, i % 2 == 0 and "Alpha" or "Bravo")
        MOCK.Tick(1.1)
    end
    local now = back + 7200
    MOCK.now = now
    -- The whole bundle first (written out as the sample): one bundle, X from
    -- the day-0 cursor to now, valid.
    local whole = ns.Export.Compose()
    check(whole and whole.chat, "chat in the bundle")
    local x = whole.text:match("\n(X%^[^\n]*)\n")
    check(x and x:match("^X%^%d+%^(%d+)%^(%d+)%^1$") == tostring(cursor) and select(2, x:match("^X%^%d+%^(%d+)%^(%d+)")) == tostring(now),
        "the bundle's X runs from the cursor to now: " .. tostring(x))
    dump(ns, "absence", whole)
    local lines, n, info = GC.ExportBlock(nil, nil, 0)
    check(lines ~= nil, "exported")
    check(info.from == cursor and info.to == now and not info.cut, "X from the cursor to now, not cut: "
        .. tostring(info.from) .. " " .. tostring(info.to) .. " " .. tostring(info.cut))
    check(info.skip == nil, "no skip on a new export")
    check(lines[2] == "X^" .. info.seq .. "^" .. cursor .. "^" .. now .. "^1", "X line: " .. lines[2])
    local c = 0
    for _, l in ipairs(lines) do if l:sub(1, 2) == "C^" then c = c + 1 end end
    check(c == 13, "all thirteen lines of the two hours: " .. c)
    check(GC.NoteExport(info.from, info.to, n, "abcd0002", "C") and GC.Receipt(info.to, "abcd0002", true) == true, "one receipt")
    check(GC.ExportBlock(nil, nil, 0) == nil, "nothing new: no second round")
    check(GC.TidyConfirmed() == 14 and #r.c == 0, "Tidy up: nothing left (day 0's line too)")
end

-- D-172: a window too big for the row cap (83 rows: 40 spans, 40 lines, 3
-- ranks; cap 50) is cut (to moved earlier); the next
-- export starts at that receipt's cursor, and so on until all is sent: every
-- line once, from the oldest line held (20 days back, no cursor yet).
scenarios.guildchat_d172_cut_continues = function()
    local ns = setup()
    local GC = ns.GuildChat
    local t0 = hourAhead() + 600
    MOCK.now = t0
    switch(ns, true)
    local sent, want = {}, 40
    for i = 1, want do
        MOCK.now = t0 + (i - 1) * 43200        -- one line every 12 hours: 20 days
        MOCK.FireEvent("CHAT_MSG_GUILD", "n" .. i, "Alpha-Mockrealm")
        MOCK.Tick(1.1)
    end
    MOCK.now = t0 + want * 43200
    local r = rec(ns)
    local rounds, cuts, prevTo = 0, 0, nil
    while rounds < 30 do
        local lines, n, info = GC.ExportBlock(nil, nil, 0, { maxRows = 50 })
        if not lines then break end
        rounds = rounds + 1
        if prevTo then check(info.from == prevTo, "round " .. rounds .. " starts at the last receipt: " .. info.from .. " / " .. prevTo) end
        if info.cut then cuts = cuts + 1 end
        for _, l in ipairs(lines) do
            local text = l:match("^C%^%d+%^Alpha%^Mockrealm%^(n%d+)$")
            if text then
                check(not sent[text], "sent once: " .. text)
                sent[text] = true
            end
        end
        local crc = string.format("%08x", rounds)
        check(GC.NoteExport(info.from, info.to, n, crc, "C") and GC.Receipt(info.to, crc, true) == true, "receipted " .. rounds)
        prevTo = info.to
    end
    local got = 0
    for i = 1, want do if sent["n" .. i] then got = got + 1 end end
    check(cuts >= 1 and rounds >= 2, "cut and continued: " .. rounds .. " rounds, " .. cuts .. " cut")
    check(got == want, "every line sent once, the oldest too: " .. got .. " of " .. want)
    GC.TidyConfirmed()
    check(#r.c == 0, "nothing left held after Tidy up")
end

-- M1 (D-162 #1): a P hour only has to overlap a span. Recording starts at
-- hh:10: the hh:00 hour (Alpha, Bravo) is exported, nothing counted dropped.
scenarios.guildchat_p_midhour_login = function()
    local ns = pastSetup()
    local GC = ns.GuildChat
    local hs = hourAhead()
    MOCK.now = hs + 600
    switch(ns, true)
    MOCK.Tick(61)
    for i = 1, 10 do
        MOCK.now = hs + 600 + i * 60
        MOCK.Tick(1.1)
    end
    local r = rec(ns)
    local t = r and r.p[1] and tonumber(r.p[1]:match("^(%d+)"))
    check(t and t - t % 3600 == hs, "the hh:00 hour is held: " .. tostring(r and r.p[1]))
    local lines, n, info = GC.ExportBlock(nil, nil, 0)
    check(lines ~= nil, "exported")
    wellFormed(lines)
    check(line(lines, "P^" .. hs .. "^Alpha^Mockrealm") and line(lines, "P^" .. hs .. "^Bravo^Mockrealm"),
        "the hh:00 hour is sent: Alpha and Bravo")
    check(info.dropped and info.dropped.p == 0, "no P row dropped: " .. tostring(info.dropped and info.dropped.p))
    dump(ns, "p_midhour", ns.Export.Compose())
end

-- M1: the hour a receipt falls in. Export at hh:10, receipt; Delta comes
-- online at hh:30. The next export's P hh:00 holds Alpha, Bravo and Delta.
scenarios.guildchat_p_after_receipt = function()
    local ns = pastSetup()
    local GC = ns.GuildChat
    local hs = hourAhead()
    MOCK.now = hs + 480
    switch(ns, true)
    MOCK.Tick(61)
    for i = 1, 2 do
        MOCK.now = hs + 480 + i * 60
        MOCK.Tick(1.1)
    end
    local lines, n, info = GC.ExportBlock(nil, nil, 0)
    check(lines and line(lines, "P^" .. hs .. "^Alpha^Mockrealm"), "first export: hh:00 with Alpha")
    check(not (lines and line(lines, "P^" .. hs .. "^Delta^Mockrealm")), "first export: no Delta yet")
    check(GC.NoteExport(info.from, info.to, n, "abcd0101", "C") and GC.Receipt(info.to, "abcd0101") == true, "receipted at hh:10")
    for i = 1, 20 do
        MOCK.now = hs + 600 + i * 60
        MOCK.Tick(1.1)
    end
    table.insert(MOCK.guild.roster, { name = "Delta", rank = 4, level = 10, classFile = "ROGUE", online = true })
    readRoster()
    GC.Recheck()
    MOCK.Tick(61)
    for i = 1, 10 do
        MOCK.now = hs + 1800 + i * 60
        MOCK.Tick(1.1)
    end
    local r = rec(ns)
    check(r.p[1] and r.p[1]:find("Delta^Mockrealm", 1, true), "the hh:00 row now holds Delta: " .. tostring(r.p[1]))
    local l2, n2, i2 = GC.ExportBlock(nil, nil, 0)
    check(l2 ~= nil, "second export")
    wellFormed(l2)
    check(i2.from == info.to, "starts at the receipt")
    check(line(l2, "P^" .. hs .. "^Delta^Mockrealm"), "P hh:00 holds Delta")
    -- TIS merges presence as a set (insert-only): the hour that straddles a
    -- receipt goes out whole again.
    check(line(l2, "P^" .. hs .. "^Alpha^Mockrealm") and line(l2, "P^" .. hs .. "^Bravo^Mockrealm"),
        "the whole hh:00 set again: Alpha and Bravo with Delta")
    check(i2.dropped and i2.dropped.p == 0, "no P row dropped")
    dump(ns, "p_after_receipt", ns.Export.Compose())
end

-- L2: members are one per TIS name key (NFC + lowercase). "Mira" and "mira"
-- in one group: one R line, the other counted as listed twice; a bench
-- "MIRA" counted as benched-and-present; the bundle is never refused.
scenarios.export_member_case_dup = function()
    local ns = pastSetup()
    local base = MOCK.now - 3 * 86400
    local function m(key, secs)
        return { key = key, cls = "MAGE", lvl = 30, join = base, left = base + 3600, secs = secs }
    end
    groupRecord(ns, base, base + 3600, { m("Mira-Mockrealm", 3500), m("mira-Mockrealm", 3400),
        m("Oskar-Mockrealm", 3300) }, { "MIRA-Mockrealm", "Benny-Mockrealm", "BENNY-Mockrealm" })
    local r, rep = ns.Export.Compose({ chat = false })
    check(r and r.blocks == 1, "one block, not refused")
    local rm, bb = 0, 0
    for l in r.text:gmatch("[^\n]+") do
        if l:lower():match("^r%^mira%^mockrealm%^") then rm = rm + 1 end
        if l:lower():match("^b%^benny%^mockrealm%^") then bb = bb + 1 end
        check(not l:lower():match("^b%^mira%^"), "MIRA not benched beside the R line")
    end
    check(rm == 1, "one R line for Mira / mira: " .. rm)
    check(bb == 1, "one B line for Benny / BENNY: " .. bb)
    local function why(k) return rep.byWhy[k] and rep.byWhy[k].n or 0 end
    check(why("dup") == 1, "the second Mira counted as listed twice: " .. why("dup"))
    check(why("bench") == 2, "MIRA and BENNY counted under bench: " .. why("bench"))
    dump(ns, "member_case_dup", r)
end
