-- The guild roster block of the End of day export (TALOD-ROSTER v1, Export.RosterBlock): every field the client
-- gives, only from a complete read, officer notes only when the game lets this character read them, members the
-- format can't carry left out and counted (never a guess), the block between the groups and the guild chat, the
-- receipt's R part, and Export.Validate's roster rules. The expected lines are written out by hand; the bundle is
-- also run through a separate roster check written here from the spec (TALOD-ROSTER version 1).
local scenarios, T = ...
local check, boot = T.check, T.boot

local NOW = 1800000000
local SERVER = NOW + 125

local function setup(members, can)
    MOCK.now = NOW
    GetServerTime = function() return time() + 125 end
    MOCK.SetGuild({ roster = members or {} })
    MOCK.guild.can.viewOfficer = can
    CanViewOfficerNote = function() return MOCK.guild ~= nil and MOCK.guild.can.viewOfficer == true end
    local ns = boot(11509)
    -- Bank gifts and roster reads are on by default; these scenarios are about the roster block alone.
    TALODDB.guildBankRecord, TALODDB.guildTrackRecord = false, false
    -- The client's member list arrives (Review EOD-T1: the block is as old as this).
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    return ns
end

-- The mock's roster rows carry what GetGuildRosterInfo returns; this one adds the officer note and status.
local plainInfo = GetGuildRosterInfo
local function withExtras()
    GetGuildRosterInfo = function(i)
        local m = MOCK.guild and MOCK.guild.roster[i]
        if not m then return nil end
        local name, rankName, rank, level, cls, zone, note, _, online, _, classFile = plainInfo(i)
        if m.fullName then name = m.fullName end
        return name, rankName, rank, level, cls, zone, note, m.onote or "", online, m.status or 0, classFile
    end
end

local function members()
    return {
        { name = "Tester", rank = 1, level = 60, classFile = "PALADIN", zone = "Orgrimmar", note = "main tank", online = true,
            onote = "loot council", status = 1 },
        { name = "Mira", rank = 4, level = 23, classFile = "MAGE", zone = "Stormwind City", note = "", online = false,
            offline = { 0, 0, 2, 3 }, onote = "alt of Rogan" },
        { name = "Rogan", rank = 0, level = 60, classFile = "WARRIOR", zone = "", note = "GM", online = true, status = 2 },
        { name = "Quiet", rank = 3, level = 41, classFile = "PRIEST", zone = "Darnassus", note = "", online = false },
    }
end

local RANKS = { "K^0^Guild Master", "K^1^Officer", "K^2^Veteran", "K^3^Member", "K^4^Initiate" }
local TWO_DAYS_3H = ((2 * 24) + 3) * 3600

-- Written from the spec, apart from Export.Validate: lines of one block, header first.
local function SpecCheck(lines, exporter)
    local function f(l) local t = {} for x in (l .. "^"):gmatch("([^%^]*)%^") do t[#t + 1] = x end return t end
    if lines[1] ~= "TALOD-ROSTER^1" then return false, "head" end
    local y = f(lines[2])
    if #y ~= 5 or y[1] ~= "Y" then return false, "Y" end
    local read, count = tonumber(y[2]), tonumber(y[3])
    local i, lastK, n, seen, self = 3, -1, 0, {}, false
    while lines[i] and lines[i]:sub(1, 2) == "K^" do
        local k = f(lines[i])
        if #k ~= 3 or tonumber(k[2]) <= lastK or tonumber(k[2]) > 9 then return false, "K" end
        lastK, i = tonumber(k[2]), i + 1
    end
    while lines[i] do
        local m = f(lines[i])
        if #m ~= 12 or m[1] ~= "N" then return false, "N fields " .. i end
        local lvl, rk = tonumber(m[5]), tonumber(m[6])
        if not m[4]:match("^[A-Z]+$") or not lvl or lvl < 1 or lvl > 99 or not rk or rk > 9 then return false, "N values" end
        if m[7] == "1" and (m[8] ~= "" ) then return false, "last online while online" end
        if m[8] ~= "" and tonumber(m[8]) > read then return false, "last after read" end
        if m[9] ~= "" and (m[7] ~= "1" or (m[9] ~= "AFK" and m[9] ~= "DND")) then return false, "status" end
        if y[4] == "0" and m[12] ~= "" then return false, "officer note" end
        local key = (m[2] .. "-" .. m[3]):lower()
        if seen[key] then return false, "twice" end
        seen[key] = true
        if m[2] .. "-" .. m[3] == exporter then self = true end
        n, i = n + 1, i + 1
    end
    if n ~= count then return false, "count" end
    if not self then return false, "exporter" end
    return true
end

scenarios.export_roster_block = function()
    local ns = setup(members(), false)
    withExtras()
    local lines, info = ns.Export.RosterBlock(SERVER)
    GetGuildRosterInfo = plainInfo
    check(lines ~= nil, "a block: " .. tostring(info))
    local want = { "TALOD-ROSTER^1", "Y^" .. SERVER .. "^4^0^0" }
    for _, k in ipairs(RANKS) do want[#want + 1] = k end
    -- Rank, then name; officer notes left empty (the game says this character can't read them).
    want[#want + 1] = "N^Rogan^Mockrealm^WARRIOR^60^0^1^^DND^^GM^"
    want[#want + 1] = "N^Tester^Mockrealm^PALADIN^60^1^1^^AFK^Orgrimmar^main tank^"
    want[#want + 1] = "N^Quiet^Mockrealm^PRIEST^41^3^0^^^Darnassus^^"
    want[#want + 1] = "N^Mira^Mockrealm^MAGE^23^4^0^" .. (SERVER - TWO_DAYS_3H) .. "^^Stormwind City^^"
    check(#lines == #want, "line count " .. #lines)
    for i = 1, #want do check(lines[i] == want[i], "line " .. i .. ": " .. tostring(lines[i])) end
    check(info.members == 4 and info.skipped == 0 and info.notes == false and info.read == SERVER, "info")
    check(SpecCheck(lines, "Tester-Mockrealm"), "the spec's rules")
end

scenarios.export_roster_officer_notes = function()
    local ns = setup(members(), true)
    withExtras()
    local lines, info = ns.Export.RosterBlock(SERVER)
    GetGuildRosterInfo = plainInfo
    check(info.notes == true and lines[2] == "Y^" .. SERVER .. "^4^1^0", "Y says officer notes were read")
    local found = {}
    for _, l in ipairs(lines) do found[l] = true end
    check(found["N^Tester^Mockrealm^PALADIN^60^1^1^^AFK^Orgrimmar^main tank^loot council"], "own officer note")
    check(found["N^Mira^Mockrealm^MAGE^23^4^0^" .. (SERVER - TWO_DAYS_3H) .. "^^Stormwind City^^alt of Rogan"], "Mira's")
    check(SpecCheck(lines, "Tester-Mockrealm"), "the spec's rules")
end

scenarios.export_roster_incomplete = function()
    -- Not in a guild.
    local ns = setup(members(), false)
    MOCK.guild = nil
    check(select(2, ns.Export.RosterBlock(SERVER)) == "noguild", "no guild")
    -- No members listed yet.
    ns = setup({}, false)
    check(select(2, ns.Export.RosterBlock(SERVER)) == "empty", "empty roster")
    -- An index without a name: the read is not complete, nothing goes out.
    ns = setup(members(), false)
    local real = GetGuildRosterInfo
    GetGuildRosterInfo = function(i) if i == 3 then return nil end return real(i) end
    check(select(2, ns.Export.RosterBlock(SERVER)) == "read", "a hole in the read")
    -- An error from the client's call.
    GetGuildRosterInfo = function(i) if i == 2 then error("boom") end return real(i) end
    check(select(2, ns.Export.RosterBlock(SERVER)) == "read", "a call that failed")
    GetGuildRosterInfo = real
    -- The roster grew during the read.
    local count = GetNumGuildMembers
    local calls = 0
    GetNumGuildMembers = function() calls = calls + 1 if calls > 1 then return 5, 1 end return count() end
    check(select(2, ns.Export.RosterBlock(SERVER)) == "moved", "the count moved")
    GetNumGuildMembers = count
    -- Over 1000 members: no block (the format's cap).
    GetNumGuildMembers = function() return 1001, 0 end
    check(select(2, ns.Export.RosterBlock(SERVER)) == "big", "over 1000")
    GetNumGuildMembers = count
end

scenarios.export_roster_skipped = function()
    local list = members()
    list[#list + 1] = { name = "Bad1", rank = 3, level = 30, classFile = "MAGE", online = false }      -- a digit in the name
    list[#list + 1] = { name = "Lowly", rank = 3, level = 0, classFile = "MAGE", online = false }      -- level unknown
    list[#list + 1] = { name = "Noclass", rank = 3, level = 10, classFile = nil, online = false }       -- class unknown
    list[#list + 1] = { name = "Highrank", rank = 12, level = 10, classFile = "MAGE", online = false } -- not a rank 0-9
    local ns = setup(list, false)
    local lines, info = ns.Export.RosterBlock(SERVER)
    check(lines and info.members == 4 and info.skipped == 4, "4 sent, 4 counted: " .. tostring(info and info.skipped))
    check(lines[2] == "Y^" .. SERVER .. "^4^0^4", "Y carries the count")
    check(SpecCheck(lines, "Tester-Mockrealm"), "the spec's rules")
end

scenarios.export_roster_forever_names = function()
    local list = members()
    list[#list + 1] = { name = "Lyrah", fullName = "Lyrah Shadeleaf-ClassicBetaPvP2", rank = 3, level = 25,
        classFile = "DRUID", zone = "Teldrassil", online = false }
    local ns = setup(list, false)
    withExtras()
    local lines = ns.Export.RosterBlock(SERVER)
    GetGuildRosterInfo = plainInfo
    local found = false
    for _, l in ipairs(lines) do
        if l == "N^Lyrah Shadeleaf^ClassicBetaPvP2^DRUID^25^3^0^^^Teldrassil^^" then found = true end
    end
    check(found, "first name and surname, and the member's own realm")
end

scenarios.export_roster_text = function()
    -- "^", "|" and control characters become spaces; long text in several scripts is cut to fit the line.
    local list = members()
    list[1].note = "a^b|c\td"
    local long = string.rep("\226\130\172", 64)  -- 64 euro signs, 3 bytes each
    list[2].zone, list[2].note, list[2].onote = long, long, long
    local ns = setup(list, true)
    withExtras()
    local lines = ns.Export.RosterBlock(SERVER)
    GetGuildRosterInfo = plainInfo
    local tester, mira
    for _, l in ipairs(lines) do
        if l:find("^N%^Tester%^") then tester = l end
        if l:find("^N%^Mira%^") then mira = l end
    end
    check(tester == "N^Tester^Mockrealm^PALADIN^60^1^1^^AFK^Orgrimmar^a b c d^loot council", "cleaned: " .. tostring(tester))
    check(mira and #mira <= 480, "within 480 bytes: " .. tostring(mira and #mira))
    check(mira and mira:find(string.rep("\226\130\172", 32), 1, true) and not mira:find(string.rep("\226\130\172", 33), 1, true),
        "cut to 32 characters a field")
end

-- The bundle text for lines 1..n (END added with its count and CRC).
local function bundle(E, lines)
    local body = table.concat(lines, "\n") .. "\n"
    return body .. "END^" .. (#lines - 1) .. "^" .. E.Crc(body) .. "\n"
end

scenarios.export_roster_compose = function()
    local ns = setup(members(), false)
    local E = ns.Export
    -- Without opts.roster the bundle is as before.
    local plain = E.Compose({ chat = false })
    check(plain == nil, "nothing to send without a roster")
    local r = E.Compose({ roster = true, chat = false })
    check(r and r.roster and r.roster.members == 4, "roster in the bundle")
    check(r.text:find("\nTALOD-ROSTER^1\nY^", 1, true) ~= nil, "after the G line")
    local ok, _, why = E.Validate(r.text)
    check(ok == true, "valid: " .. tostring(why))
    -- TALOD_SAMPLE_OUT: the bundle for tests/session_check.py (the independent checker).
    local out = os and os.getenv and os.getenv("TALOD_SAMPLE_OUT")
    if out and out ~= "" then
        local f = io.open(out, "wb")
        if f then f:write(r.text) f:close() end
    end
    local entry = ns.Groups.Store().exports[#ns.Groups.Store().exports]
    check(entry.roster == 4 and entry.crc == r.crc, "remembered for the receipt")

    -- The roster's R part: kept as "Roster sent", nothing removed.
    local code = E.ReceiptCode(r.crc, 0, r.rows, "R")
    local res = E.CheckReceipt(code)
    check(res.ok and res.parts == "R" and res.roster == 4 and res.marked == 0, "R matched")
    local sent = ns.Groups.Store().rosterSent
    check(sent and sent.n == 4 and sent.at == NOW and sent.rc == E.NormalCode(code), "roster sent kept")
    -- Every combination is a candidate.
    local c = E.ReceiptCandidates(entry)
    for _, p in ipairs({ "A", "C", "AC", "R", "AR", "CR", "ACR" }) do check(c[p] ~= nil, "candidate " .. p) end

    -- A bundle the roster could not join (not in a guild) still goes out with its other parts.
    local ns2 = setup(members(), false)
    MOCK.guild.roster = {}
    local r2, rep2 = ns2.Export.Compose({ roster = true, chat = false })
    check(r2 == nil and rep2.byWhy.roster_empty ~= nil, "nothing to send, and why")
end

scenarios.export_roster_validate = function()
    local ns = setup(members(), false)
    local E = ns.Export
    local r = E.Compose({ roster = true, chat = false })
    local lines = {}
    for l in r.text:gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
    lines[#lines] = nil -- END
    local function with(i, v)
        local copy = {}
        for k, l in ipairs(lines) do copy[k] = l end
        copy[i] = v
        return E.Validate(bundle(E, copy))
    end
    check(E.Validate(bundle(E, lines)) == true, "rebuilt bundle valid")
    -- Line 4 is Y; the N lines follow the five K lines (10..13).
    local y = lines[4]
    check(y:find("^Y%^"), "Y at line 4")
    local function refused(wantWhy, ok, _, why)
        check(ok == false and type(why) == "string" and why:find(wantWhy, 1, true), wantWhy .. ": " .. tostring(why))
    end
    refused("Y members differs", with(4, (y:gsub("%^4%^0%^0$", "^5^0^0"))))
    refused("Y line", with(4, (y:gsub("%^0%^0$", "^0"))))
    refused("Y officerNotes", with(4, (y:gsub("%^0%^0$", "^2^0"))))
    refused("officer note not readable", with(11, "N^Tester^Mockrealm^PALADIN^60^1^1^^AFK^Orgrimmar^main tank^secret"))
    refused("N last online", with(11, "N^Tester^Mockrealm^PALADIN^60^1^1^" .. (NOW) .. "^^^^"))
    refused("N status", with(12, "N^Quiet^Mockrealm^PRIEST^41^3^0^^DND^^^"))
    refused("N class / level", with(12, "N^Quiet^Mockrealm^PRIEST^0^3^0^^^^^"))
    refused("N twice", with(12, "N^tester^mockrealm^PRIEST^41^3^0^^^^^"))
    refused("no exporter N line", with(11, "N^Other^Mockrealm^PALADIN^60^1^1^^AFK^^^"))
    refused("roster K line", with(9, "K^2^Member"))
end

scenarios.export_roster_ui = function()
    local ns = setup(members(), false)
    local UI = ns.ExportUI
    -- Before a build: the count the game lists now.
    check(UI.RosterLine(nil):find("Guild roster  ", 1, true) and UI.RosterLine(nil):find("4 members, read at the build", 1, true),
        "before a build: " .. UI.RosterLine(nil))
    -- After a build that carried it.
    local rep = { left = {}, roster = { members = 4, skipped = 2, notes = false } }
    local line = UI.RosterLine(rep)
    check(line:find("4 members", 1, true) and line:find("officer notes not readable at your rank", 1, true)
        and line:find("2 left out: your guild's bot or website can't take them", 1, true), "after a build: " .. line)
    rep.roster.notes, rep.roster.skipped = true, 0
    line = UI.RosterLine(rep)
    check(line:find("officer notes included", 1, true) and not line:find("can't take", 1, true), "with officer notes: " .. line)
    -- A build it could not join: why, without the count prefix.
    line = UI.RosterLine({ left = { { why = "roster_moved", n = 1, text = ns.Export.WHY.roster_moved } } })
    check(line:find("Guild roster not added", 1, true) and line:find("(changed while it was read: build again in a moment)", 1, true),
        "not added: " .. line)
    -- The build itself asks for the roster, and the receipt's answer names it.
    local r = ns.Export.Compose({ roster = true, chat = false })
    local out = UI.CheckReceipt(ns.Export.ReceiptCode(r.crc, 0, r.rows, "R"))
    check(out.ok and out.lines[1][1] == "Roster confirmed: 4 members sent." and out.lines[1][2] == "good", "receipt line")
    check(UI.RosterLine(nil):find("last confirmed ", 1, true), "last confirmed shown")
    local asked
    local build = ns.Export.Build
    ns.Export.Build = function(opts) asked = opts return true end
    ns.InCombat = ns.InCombat or function() return false end
    UI.Build()
    ns.Export.Build = build
    check(asked ~= nil and asked.roster == true, "the tab's build carries the roster")
end

-- Review EOD-T1: the client's member list is as old as its last GUILD_ROSTER_UPDATE. The Y line carries that time
-- (last online is judged from it); a copy older than rosterFresh is refused, and a fresh one is asked for.
scenarios.export_roster_cache_age = function()
    local ns = setup(members(), false)
    withExtras()
    local L = ns.Export.LIMITS
    -- 100 seconds after the list arrived: Y is the list's time, and Mira's last online moves with it.
    MOCK.time = MOCK.time + 100
    local lines, info = ns.Export.RosterBlock(SERVER)
    check(lines ~= nil and lines[2] == "Y^" .. (SERVER - 100) .. "^4^0^0", "Y is the list's time: " .. tostring(lines and lines[2]))
    check(info.read == SERVER - 100, "info.read")
    local mira
    for _, l in ipairs(lines) do if l:find("^N%^Mira") then mira = l end end
    check(mira == "N^Mira^Mockrealm^MAGE^23^4^0^" .. (SERVER - 100 - TWO_DAYS_3H) .. "^^Stormwind City^^", "Mira: " .. tostring(mira))
    -- Past rosterFresh: refused, and the roster asked for again.
    MOCK.time = MOCK.time + L.rosterFresh
    local asked = MOCK.rosterRequests
    check(select(2, ns.Export.RosterBlock(SERVER)) == "old", "an old list is refused")
    check(MOCK.rosterRequests == asked + 1, "a fresh list is asked for")
    -- The fresh list arrives: read again.
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    lines = ns.Export.RosterBlock(SERVER)
    check(lines ~= nil and lines[2] == "Y^" .. SERVER .. "^4^0^0", "fresh again")
    GetGuildRosterInfo = plainInfo
    -- The foot line names the reason in the officer's words.
    local why = ns.Export.WHY and ns.Export.WHY.roster_old or ""
    check(why:find("open the guild window, then build again", 1, true) ~= nil, "the reason: " .. why)
end

