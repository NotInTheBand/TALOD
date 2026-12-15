-- Guild chat export, P rows: one per hour and member by the site's member key
-- (lowercase name-realm, as Export.MemberKey). A second spelling of a member
-- already in that hour is kept once, the first spelling, and counted in
-- dropped.p; the same spelling twice is one row and no loss.
local scenarios, T = ...
local check, boot = T.check, T.boot

scenarios.guildchat_p_case_dedupe = function()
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
    local GC = ns.GuildChat
    local t0 = MOCK.now - MOCK.now % 3600 + 7200
    for m = 0, 6 do
        MOCK.now = t0 + m * 300 + 30
        if m == 2 then MOCK.FireEvent("CHAT_MSG_GUILD", "hello", "Alpha-Mockrealm") end
        MOCK.Tick(m % 12 == 0 and 61 or 1.1)
    end
    MOCK.now = t0 + 3600 + 60
    local rec = GC.Record()
    check(rec and rec.p[1] and rec.p[1]:find("|Alpha^Mockrealm", 1, true), "the hour holds Alpha: " .. tostring(rec and rec.p[1]))
    -- A second entry for the same hour (a set-back clock, an old save) with
    -- Alpha in another case, Alpha again as is, and Bravo.
    local t = tonumber(rec.p[1]:match("^(%d+)"))
    table.insert(rec.p, 2, (t + 120) .. "|ALPHA^mockrealm|Alpha^Mockrealm|Bravo^Mockrealm")
    local lines, _, info = GC.ExportBlock(nil, nil, 0)
    check(lines ~= nil, "exported")
    local alpha, bravo, total = 0, 0, 0
    for _, l in ipairs(lines or {}) do
        if l:sub(1, 2) == "P^" then
            total = total + 1
            if l:lower():find("%^alpha%^mockrealm$") then alpha = alpha + 1 end
            if l:find("%^Bravo%^Mockrealm$") then bravo = bravo + 1 end
            if l:find("ALPHA", 1, true) then check(false, "the second spelling is not sent: " .. l) end
        end
    end
    check(alpha == 1, "Alpha once in the hour: " .. alpha)
    check(bravo == 1, "Bravo once: " .. bravo)
    check(info.dropped and info.dropped.p == 1, "the case collision is counted: " .. tostring(info.dropped and info.dropped.p))
end
