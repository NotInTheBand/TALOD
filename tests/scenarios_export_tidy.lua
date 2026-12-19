-- End of day's Tidy up (D-2335..2338): offered only once the live site confirmed every part the last export
-- carried (groups, chat, roster, bank gifts); a test copy's receipt ("T-1a2b-3c4d", Review R1) marks but never
-- counts. Tidy up archives the confirmed group records and guild bank gifts (arc), removes the confirmed chat,
-- and leaves everything else alone (R3); archived records leave Exported and All for the Archived chip, Restore
-- and Include again clear arc; the 30-day purge (with one login of slack, R4); the caps drop archived first (R4);
-- the chat cap removes confirmed chat before recording would stop (R2); an archived record is never built (R5).
local scenarios, T = ...
local check, boot = T.check, T.boot

local NOW = 1800000000
local P0 = 1799990000
local KEY = "Brave Souls-Mockrealm"
local DAY = 86400

local ROSTER = {
    { name = "Tester", rank = 1, level = 60, classFile = "PALADIN", online = true },
    { name = "Bravo", rank = 3, level = 30, classFile = "MAGE", online = true },
    { name = "Charlie", rank = 3, level = 20, classFile = "PRIEST", online = true },
}

local LOG = { money = {}, tabs = { {} } }
local function bankApi()
    LOG.money, LOG.tabs = {}, { {} }
    function GetNumGuildBankMoneyTransactions() return #LOG.money end
    function GetGuildBankMoneyTransaction(i)
        local e = LOG.money[i]
        return e[1], e[2], e[3], e[4], e[5], e[6], e[7]
    end
    function GetNumGuildBankTabs() return #LOG.tabs end
    function GetNumGuildBankTransactions(tab) return #LOG.tabs[tab] end
    function GetGuildBankTransaction(tab, i)
        local e = LOG.tabs[tab][i]
        return e[1], e[2], e[3], e[4], 1, nil, e[5], e[6], e[7], e[8]
    end
    function QueryGuildBankLog() end
    MAX_GUILDBANK_TABS = 8
end

local function setup()
    MOCK.now = NOW
    GetServerTime = function() return time() end
    bankApi()
    MOCK.SetGuild({ roster = ROSTER })
    local ns = boot(11509)
    TALODDB.guildTrackRecord = false    -- on by default; these scenarios turn it on where they want reads
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
    TALODDB.guildBankRecord = true
    TALODDB.guildChatRecord = true
    ns.GuildChat.Recheck()
    ns.GuildActivity.Recheck()
    return ns
end

local function mem(key, cls, lvl, join, left, secs)
    return { key = key, cls = cls, lvl = lvl, join = join, left = left, secs = secs }
end

-- A closed, packed guild party of this character (Bravo is in your guild).
local function party(ns, start)
    local G = ns.Groups
    local d = G.Store()
    d.n = d.n + 1
    local stop = start + 3600
    local bravo = mem("Bravo-Mockrealm", "MAGE", 30, start, stop, 3600)
    bravo.g = (ns.Guild.Mine())
    local r = { id = d.n, c = ns.Store.Me(), kind = "party", start = start, stop = stop, last = stop, packed = true,
        zones = { ["The Deadmines"] = 3000 }, zi = { ["The Deadmines"] = "party" }, m = {} }
    for _, m in ipairs({ bravo, mem("Odd-Mockrealm", "ROGUE", 22, start, stop, 3600) }) do r.m[#r.m + 1] = G.PackMember(m) end
    d.list[#d.list + 1] = r
    ns.Data.Changed("groups")
    return r
end

local function bank() return TALODDB.guild.guilds[KEY].bank end

-- Two gifts read from the window.
local function gifts()
    LOG.money[1] = { "deposit", "Bravo", 5000, 0, 0, 0, 2 }
    LOG.tabs[1][1] = { "deposit", "Charlie-Mockrealm", MOCK.ItemLink(2589, "Linen Cloth"), 20, 0, 0, 3, 5 }
    MOCK.FireEvent("GUILDBANKFRAME_OPENED")
    return bank()
end

local function say(t, text)
    MOCK.now = t
    MOCK.FireEvent("CHAT_MSG_GUILD", text, "Bravo-Mockrealm")
    MOCK.Tick(1.1)
end

-- Two groups, two gifts and three chat lines, built into one bundle (everything ticked).
local function built(ns)
    local s1, s2 = party(ns, P0), party(ns, P0 + 4000)
    gifts()
    say(NOW + 60, "one")
    say(NOW + 120, "two")
    say(NOW + 180, "three")
    MOCK.now = NOW + 240
    local r = ns.Export.Compose({ roster = true })
    check(r and r.chat and r.blocks == 2 and r.bank, "built: 2 groups, chat, bank")
    return r, s1, s2
end

local function code(ns, r, parts) return ns.Export.ReceiptCode(r.crc, r.to, r.rows, parts) end

local function said(out, pattern)
    for _, l in ipairs(out.lines) do if l[1]:find(pattern, 1, true) then return l end end
    return nil
end

local function openTab(ns)
    T.slash("guild export")
    local v = ns.ExportUI.view
    if v then v:Refresh() end
    return v
end

---------------------------------------------------------------------------
-- Sure: every part the last export carried, confirmed by the live site
---------------------------------------------------------------------------
scenarios.export_tidy_sure = function()
    local ns = setup()
    local E, UI = ns.Export, ns.ExportUI
    check(E.TidyState() == "none" and UI.TidyOffer() == nil, "no export yet: no line")
    local r = built(ns)
    check(E.Carried(ns.Groups.Store().exports[#ns.Groups.Store().exports]) == "ACRB", "carried A, C, R and B")
    check(UI.TidyOffer() == nil, "nothing confirmed yet: no line at all")

    -- The website's receipt first: the groups' receipt is still missing.
    local out = UI.CheckReceipt(E.ShowCode(code(ns, r, "CRB")))
    check(out.ok and said(out, "Chat confirmed"), "the website's receipt matched")
    check(not said(out, "cleared"), "Check no longer says the chat is cleared (D-2337)")
    local st, missing = E.TidyState()
    check(st == "waiting" and missing == "A", "waiting for A: " .. tostring(st) .. " " .. tostring(missing))
    local text, tone, ready = UI.TidyOffer()
    check(text == "Tidy up comes once the group records' receipt is typed: your guild's bot sends it in a DM once you confirm them."
        and tone == "muted" and not ready, "not ready: says what is missing: " .. tostring(text))
    local v = openTab(ns)
    check(not v.tidy:IsShown(), "no button while it waits")
    check(v.rcResult:GetText():find("Tidy up comes once", 1, true), "the line is under the answer lines")
    check(#ns.GuildChat.Record().c == 3, "the chat stays until Tidy up")

    -- Then A: ready, the counts.
    UI.CheckReceipt(code(ns, r, "A"))
    check(E.TidyState() == "ready", "every part confirmed: ready")
    text, tone, ready = UI.TidyOffer()
    check(text == "Your guild's bot has these. Tidy up archives 2 group records and 2 guild bank gifts and removes 3 chat lines."
        and ready, "the offer's counts (Design T-1): " .. tostring(text))
    v:Refresh()
    check(v.tidy:IsShown() and v.tidy.enabled ~= false, "the Tidy up… button shows")
    check(UI.TidyText() == "2 group records and 2 guild bank gifts move to Archived and are removed after 30 days. "
        .. "Archived can show them again until then.\n\n3 guild chat lines are removed now. Your guild's bot keeps them for 90 days.",
        "the popup's words (Design T-2): " .. UI.TidyText())
end

-- Each part missing in turn keeps the offer away.
local function without(typed, missing)
    local ns = setup()
    local r = built(ns)
    ns.ExportUI.CheckReceipt(code(ns, r, typed))
    local st, left = ns.Export.TidyState()
    check(st == "waiting" and left == missing, typed .. " typed: waits for " .. missing .. ": " .. tostring(left))
    local _, _, ready = ns.ExportUI.TidyOffer()
    check(not ready and ns.ExportUI.AskTidy() == false, typed .. ": no offer, no popup")
    local g, b, c = ns.Export.Tidy()
    check(g + b + c == 0 and #ns.GuildChat.Record().c == 3, typed .. ": Tidy refuses, the chat stays")
end
scenarios.export_tidy_without_a = function() without("CRB", "A") end
scenarios.export_tidy_without_c = function() without("ARB", "C") end
scenarios.export_tidy_without_r = function() without("ACB", "R") end
scenarios.export_tidy_without_b = function() without("ACR", "B") end

-- A bundle with no groups: A is not waited for.
scenarios.export_tidy_no_groups = function()
    local ns = setup()
    gifts()
    say(NOW + 60, "only chat")
    MOCK.now = NOW + 120
    local r = ns.Export.Compose({ roster = true })
    check(r and r.blocks == 0, "no groups in it")
    ns.ExportUI.CheckReceipt(code(ns, r, "CRB"))
    check(ns.Export.TidyState() == "ready", "no groups carried: ready without A")
    local text = ns.ExportUI.TidyOffer()
    check(text == "Your guild's bot has these. Tidy up archives 2 guild bank gifts and removes 1 chat line.", "counts: " .. tostring(text))
end

-- Review R1 / TIDY-1: a test copy's receipt is matched but marks nothing, and Tidy up never follows it.
scenarios.export_tidy_test_receipt = function()
    local ns = setup()
    local E, UI, G = ns.Export, ns.ExportUI, ns.Groups
    check(E.NormalCode("T-1a2b-3c4d") == "1a2b3c4d" and E.IsTestCode("t-1A2B3C4D") and not E.IsTestCode("1a2b-3c4d"),
        "T- is read and told apart")
    local r, s1 = built(ns)
    local rec = ns.GuildChat.Record()
    local cursor = rec.cursor
    local out = UI.CheckReceipt("T-" .. E.ShowCode(code(ns, r, "ACRB")))
    check(out.ok and out.res.test, "a test receipt is matched")
    check(not G.IsSubmitted(s1) and bank().gifts[1].s ~= true and rec.cursor == cursor and rec.liveL == nil,
        "and marks nothing: groups, gifts and the chat cursor as they were")
    check(#out.lines == 1 and said(out, "nothing is marked, and it all goes out again in your next export"), "one line says so")
    check(E.TidyState() == "test", "test: " .. E.TidyState())
    local text, _, ready = UI.TidyOffer()
    check(text == "This receipt came from a test copy of the site: nothing to tidy." and not ready, "the line: " .. tostring(text))
    check(E.TidyPlan().total == 0 and UI.AskTidy() == false, "nothing to tidy, no popup")
    local g, b, c = E.Tidy()
    check(g + b + c == 0 and not G.IsArchived(s1) and #rec.c == 3, "Tidy refuses")
    local tv = openTab(ns)
    local _, n = tv.rcResult:GetText():gsub("test copy of the site", "")
    check(n == 1, "step 3 says it once: " .. tv.rcResult:GetText())
end

-- TIDY-1: after a test copy's receipt, the next export carries everything again, and the live site's receipt
-- for that export lets Tidy up take only what the live site got.
scenarios.export_tidy_test_then_live = function()
    local ns = setup()
    local E, UI, G = ns.Export, ns.ExportUI, ns.Groups
    local r1, s1, s2 = built(ns)
    UI.CheckReceipt("T-" .. E.ShowCode(code(ns, r1, "CRB")))
    UI.CheckReceipt("T-" .. E.ShowCode(code(ns, r1, "A")))
    say(NOW + 300, "four")
    MOCK.now = NOW + 360
    local r2 = E.Compose({ roster = true })
    check(r2 and r2.blocks == 2, "the next export carries both groups again: " .. tostring(r2 and r2.blocks))
    for _, w in ipairs({ "one", "two", "three", "four" }) do
        check(r2.text:find("\nC^%d+^[^\n]*%^" .. w .. "\n"), "the next export carries the chat line " .. w)
    end
    check(r2.bank and r2.bank.gifts == 2, "and both gifts: " .. tostring(r2.bank and r2.bank.gifts))
    UI.CheckReceipt(code(ns, r2, "CRB"))
    UI.CheckReceipt(code(ns, r2, "A"))
    check(E.TidyState() == "ready", "the live receipts: ready")
    local g, b, c = E.Tidy()
    check(g == 2 and b == 2 and c == 4, "Tidy up takes what the live site got: " .. g .. " " .. b .. " " .. c)
    check(G.IsArchived(s1) and G.IsArchived(s2), "both groups archived")
end

---------------------------------------------------------------------------
-- Tidy up: archive, not delete; Archived chip; Restore; Include again
---------------------------------------------------------------------------
scenarios.export_tidy_archive = function()
    local ns = setup()
    local E, UI, G = ns.Export, ns.ExportUI, ns.Groups
    local r, s1, s2 = built(ns)
    -- Not in the bundle: a group still waiting, and a gift made after the build.
    local later = party(ns, P0 + 8000)
    UI.CheckReceipt(code(ns, r, "CRB"))
    UI.CheckReceipt(code(ns, r, "A"))
    -- Marks changed after the export: it must be sent again, never archived (R3).
    local changed = party(ns, P0 + 12000)
    changed.sub, changed.chg = r.crc, true
    -- A gift the receipt's range covers but not marked sent is never archived (R3).
    LOG.money[2] = { "deposit", "Charlie", 900, 0, 0, 0, 0 }
    MOCK.FireEvent("GUILDBANKFRAME_OPENED")
    local b = bank()
    check(#b.gifts == 3 and b.gifts[3].s ~= true, "a gift after the build, not sent")
    local stray = { t = time() - 60, who = "Bravo-Mockrealm", r = "w", m = 5, c = ns.Store.Me(), q = 1 }
    b.gifts[4] = stray
    local v = openTab(ns)
    MOCK.popup = nil
    v.tidy:Click()
    check(MOCK.popup == ns.POPUP .. "TIDY_UP", "Tidy up… opens the confirmation")
    check(#ns.GuildChat.Record().c == 3, "nothing happens before the confirmation")
    MOCK.prints = {}
    StaticPopupDialogs[ns.POPUP .. "TIDY_UP"].OnAccept()
    check(G.IsArchived(s1) and G.IsArchived(s2) and s1.arc == time(), "both groups archived now")
    check(#G.Store().list == 4, "archived, not deleted")
    check(changed.arc == nil, "a group changed after its export is not archived")
    check(stray.arc == nil, "a gift not marked sent is not archived")
    b.gifts[4] = nil
    check(not G.IsArchived(later) and later.arc == nil and not G.IsSubmitted(later), "a group not confirmed is untouched (R3)")
    check(b.gifts[1].arc and b.gifts[2].arc and b.gifts[3].arc == nil, "the sent gifts archived, the new one untouched")
    check(#ns.GuildChat.Record().c == 0, "the confirmed chat removed")
    local printed = table.concat(MOCK.prints, "\n")
    check(printed:find("Tidied up: 2 group records archived, 2 guild bank gifts archived, 3 guild chat lines removed.", 1, true),
        "one line says what was done: " .. printed)
    check(v.rcResult:GetText():find("Tidied up: 2 group records archived", 1, true), "and step 3 says it")
    check(UI.TidyOffer() == nil, "nothing left to tidy: no line")

    -- The chips.
    v:Refresh()
    local seen = {}
    for _, key in ipairs({ "done", "all", "arc" }) do
        UI.state.chip = key
        v:Refresh()
        local ids = {}
        for _, item in ipairs(v.list.all or {}) do
            if item.build then item:build() item.build = nil end
            if item.s then ids[#ids + 1] = item.s.id end
        end
        seen[key] = "," .. table.concat(ids, ",") .. ","
    end
    check(not seen.done:find("," .. s1.id .. ",", 1, true), "Exported leaves archived records out: " .. seen.done)
    check(seen.all:find("," .. s1.id .. ",", 1, true), "All lists them too (Design TD-1): " .. seen.all)
    check(seen.arc:find("," .. s1.id .. ",", 1, true) and seen.arc:find("," .. s2.id .. ",", 1, true) and seen.all:find("," .. later.id .. ",", 1, true),
        "Archived lists them: " .. seen.arc)
    local text, tone = UI.RowState(s1)
    check(text == "Kept until " .. date("%d %b", time() + 30 * DAY) and tone == "muted", "the row state (fits its cell): " .. text)
    UI.state.chip = "arc"
    v:Refresh()
    check(v.foot:GetText():find("Also archived  ", 1, true) and v.foot:GetText():find("2 guild bank gifts", 1, true),
        "the Archived foot counts the gifts: " .. v.foot:GetText())
    -- The Groups page leaves them out and counts them.
    check(ns.GroupsUI.ExportState(s1) == "Archived", "the group's own page says Archived")

    -- Restore: back under Exported, never built again (R5).
    local spec = UI.RowButton({ s = s1 })
    check(spec and spec.label == "Restore", "the row's button is Restore")
    spec.onClick()
    check(not G.IsArchived(s1) and G.IsSubmitted(s1) and UI.RowState(s1) == "Exported", "Restore: Exported again")
    local again = E.TidyPlan()
    for _, s in ipairs(again.groups) do check(s ~= s1, "a restored record is not offered again") end
    check(UI.TidyOffer() == nil, "nothing to offer after Restore")
    local cands = {}
    for _, s in ipairs(E.Candidates()) do cands[s] = true end
    check(not cands[s1] and not cands[s2], "neither archived nor restored records are built again (R5)")
    -- Include again clears arc too (R3).
    UI.IncludeAgain(s2)
    check(s2.arc == nil and not G.IsSubmitted(s2), "Include again: no longer archived")
    cands = {}
    for _, s in ipairs(E.Candidates()) do cands[s] = true end
    check(cands[s2], "and it goes in the next export")
end

---------------------------------------------------------------------------
-- The 30-day purge, with one login of slack (R4)
---------------------------------------------------------------------------
scenarios.export_tidy_purge = function()
    local ns = setup()
    local E, G = ns.Export, ns.Groups
    local d = G.Store()
    local base = time()
    local function rec(arc)
        local s = party(ns, P0 - 100000)
        s.sub, s.arc = "aaaa0001", arc
        return s
    end
    local old, young, future = rec(base - 31 * DAY), rec(base - 29 * DAY), rec(base + 400 * DAY)
    local b = gifts()
    b.gifts[1].s, b.gifts[1].arc = true, base - 31 * DAY
    b.gifts[2].s, b.gifts[2].arc = true, base - 29 * DAY
    -- First login with archived records: nothing goes (no earlier check to lean on).
    local g, n = E.PurgeArchived(base, true)
    check(g == 0 and n == 0 and d.arcCheck == base and d.arcPrev == nil, "first check: only noted")
    -- The next login, a day on: due at the check before (31 days): gone. 29 days: kept. In the future: kept.
    g, n = E.PurgeArchived(base + 60, true)
    local left = {}
    for _, s in ipairs(d.list) do left[s] = true end
    check(g == 1 and not left[old] and left[young] and left[future], "31 days goes, 29 stays, the future is ignored")
    check(n == 1 and #b.gifts == 1 and b.gifts[1].arc == base - 29 * DAY, "the same for gifts")
    -- A clock set far ahead in one session removes nothing that session (it was not due at the last login).
    g, n = E.PurgeArchived(base + 365 * DAY, true)
    left = {}
    for _, s in ipairs(d.list) do left[s] = true end
    check(g == 0 and left[young], "a wild clock removes nothing at once")
    -- Tidy up's own purge never moves the checks on: a wild clock in one session, then a login with the
    -- clock right, removes nothing that was not due at the login before.
    local before, beforeCheck = d.arcPrev, d.arcCheck
    E.PurgeArchived(base + 730 * DAY)
    check(d.arcPrev == before and d.arcCheck == beforeCheck, "after Tidy up: the login's checks stay")
    -- The last login saw a clock far ahead (arcCheck); this one has it right: an archive time after now is
    -- never due, however far ahead the last check was.
    d.arcCheck = base + 500 * DAY
    young.arc = base + 70 * DAY
    g = E.PurgeArchived(base + 61, true)
    left = {}
    for _, s in ipairs(d.list) do left[s] = true end
    check(g == 0 and left[young] and left[future], "an archive time in the future is never due")
    young.arc = base - 29 * DAY
    -- Nothing archived: the checks are dropped (no stray keys in the saved data).
    G.Restore(young)
    G.Restore(future)
    for _, x in ipairs(b.gifts) do x.arc = nil end
    E.PurgeArchived(base + 400 * DAY, true)
    check(d.arcPrev == nil and d.arcCheck == nil, "nothing archived: no checks kept")
end

-- R4: the guild bank cap (3000 gifts) takes archived gifts first, then the oldest.
scenarios.export_tidy_bank_cap = function()
    local ns = setup()
    local b = gifts()
    local me = ns.Store.Me()
    b.gifts = {}
    for i = 1, 3000 do b.gifts[i] = { t = time() - 90000 + i, who = "Bravo-Mockrealm", r = "w", m = i, c = me, q = i, s = true } end
    local oldest, archived = b.gifts[1], b.gifts[2500]
    archived.arc = time() - 10
    b.seq = 3000
    LOG.money = { { "deposit", "Charlie", 77, 0, 0, 0, 0 } }
    LOG.tabs = { {} }
    MOCK.FireEvent("GUILDBANKFRAME_OPENED")
    local left = {}
    for _, x in ipairs(bank().gifts) do left[x] = true end
    check(#bank().gifts == 3000 and not left[archived] and left[oldest], "the archived gift went, the oldest stayed")
end

-- R4: the caps take archived records first, oldest archive first.
scenarios.export_tidy_caps = function()
    local ns = setup()
    local G = ns.Groups
    local d = G.Store()
    local keep = G.MAX_SESSIONS
    G.MAX_SESSIONS = 4
    local exported = party(ns, P0 - 50000)
    exported.sub = "aaaa0001"
    local a1, a2 = party(ns, P0 - 40000), party(ns, P0 - 30000)
    a1.sub, a1.arc = "aaaa0001", time() - 100
    a2.sub, a2.arc = "aaaa0001", time() - 200
    party(ns, P0 - 20000)
    party(ns, P0 - 10000)
    G.Trim()
    local left = {}
    for _, s in ipairs(d.list) do left[s] = true end
    check(#d.list == 4 and not left[a2] and left[a1] and left[exported], "over by one: the oldest archive goes, the Exported record stays")
    G.MAX_SESSIONS = keep
end

---------------------------------------------------------------------------
-- R2: the chat cap removes confirmed chat before recording would stop
---------------------------------------------------------------------------
scenarios.export_tidy_chat_cap = function()
    local ns = setup()
    local GC = ns.GuildChat
    local r = built(ns)
    ns.ExportUI.CheckReceipt(code(ns, r, "ACRB"))
    local rec = GC.Record()
    check(GC.Confirmed() == 3, "three confirmed lines wait")
    -- Fill the storage with confirmed lines (older than the cursor).
    local big = string.rep("x", 3000)
    local t0 = rec.cursorL - 2000
    local filler = {}
    for i = 1, 1100 do filler[i] = (t0 + i) .. "|Bravo-Mockrealm|" .. big end
    for _, l in ipairs(rec.c) do filler[#filler + 1] = l end
    rec.c = filler
    -- The size estimate is rebuilt on the next change.
    local live = rec.liveL
    rec.liveL = 0
    GC.TidyConfirmed()
    rec.liveL = live
    local _, _, pct = GC.Usage()
    check(pct >= 100, "over the cap: " .. pct .. "%")
    MOCK.prints = {}
    say(NOW + 600, "new after the receipt")
    local last = rec.c[#rec.c]
    check(last and last:find("new after the receipt", 1, true), "the new line is recorded")
    check(#rec.c == 1 and rec.lost == nil, "the confirmed lines went, nothing unconfirmed was lost")
    check(table.concat(MOCK.prints, "\n"):find("lines your guild's bot already confirmed were removed to keep recording", 1, true),
        "one line says so")
end

-- Storage notice: with confirmed chat waiting and Tidy up ready, it says Tidy up frees it.
scenarios.export_tidy_storage_note = function()
    local ns = setup()
    local GC = ns.GuildChat
    local r = built(ns)
    ns.ExportUI.CheckReceipt(code(ns, r, "ACRB"))
    local rec = GC.Record()
    local big = string.rep("x", 3000)
    local filler = {}
    for i = 1, 820 do filler[i] = (rec.cursorL - 2000 + i) .. "|Bravo-Mockrealm|" .. big end
    for _, l in ipairs(rec.c) do filler[#filler + 1] = l end
    rec.c = filler
    local live = rec.liveL
    rec.liveL = 0
    GC.TidyConfirmed()
    rec.liveL = live
    local _, _, pct = GC.Usage()
    check(pct >= 70 and pct < 90, "70% or more: " .. pct)
    local v = openTab(ns)
    check(v.warn:IsShown() and v.warn.text:GetText():find("Tidy up frees it.", 1, true), "the notice: " .. tostring(v.warn.text:GetText()))
    check(v.foot:GetText():find("no new lines yet", 1, true), "confirmed chat is not counted as new: " .. v.foot:GetText())
end
