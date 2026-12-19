-- Members › Export (ExportUI.lua) and the marks editor in Groups › History ›
-- one group (GroupsUI.lua): officers only, every state of the tab drawn,
-- build → the copy box, the receipt typed with or without its dash, a fight
-- turning the steps off, the "Clear exported" confirmation, mark toggles with
-- the filled-in ones, the 80-letter note, and the command.
local scenarios, T = ...
local check, boot, slash, printed = T.check, T.boot, T.slash, T.printed

local NOW = 1800000000
local P0 = 1799990000

local function setup(guild)
    MOCK.now = NOW
    GetServerTime = function() return time() + 125 end
    MOCK.SetGuild(guild)
    local ns = boot(11509)
    if ns.GuildActivity and ns.GuildActivity.Recheck then ns.GuildActivity.Recheck() end
    return ns
end

local MEMBER = { rankName = "Member", rankIndex = 3, can = { invite = true } }

local function mem(key, cls, lvl, join, left, secs)
    return { key = key, cls = cls, lvl = lvl, join = join, left = left, secs = secs }
end

-- A closed, packed record of this character.
local function add(ns, r, members)
    local G = ns.Groups
    local d = G.Store()
    d.n = d.n + 1
    r.id = r.id or d.n
    r.c = r.c or ns.Store.Me()
    r.kind = r.kind or "party"
    r.packed = true
    r.last = r.last or r.stop
    r.zones = r.zones or { ["The Deadmines"] = 3000 }
    r.zi = r.zi or { ["The Deadmines"] = "party" }
    r.m = {}
    for _, m in ipairs(members or {}) do r.m[#r.m + 1] = G.PackMember(m) end
    d.list[#d.list + 1] = r
    ns.Data.Changed("groups")
    return r
end

local function party(ns, start, stop)
    start = start or P0
    stop = stop or (start + 3600)
    -- Buddy is in your guild: a guild party, ticked for you (an export
    -- ticks only guild and event parties by itself).
    local buddy = mem("Buddy-Mockrealm", "WARRIOR", 24, start, stop, stop - start)
    buddy.g = (ns.Guild.Mine())
    return add(ns, { kind = "party", start = start, stop = stop }, {
        buddy,
        mem("Healy-Mockrealm", "PRIEST", 25, start + 1200, stop, stop - start - 1200),
        mem("Odd-Mockrealm", "ROGUE", 22, nil, stop, 1800),
    })
end

-- The chat lines the bundle tests use (accepted by the receiving side's rules).
local CHAT_LINES = { "TALOD-CHAT^1", "X^1^1800001000^1800005000^1", "K^0^Guild Master", "S^1800001000^1800005000", "P^1800003600^Mira^Mockrealm",
    "C^1800001200^Mira^Mockrealm^hello", "H^1800003600^1800007199^2", "M^1800001300^1800001300^join^sys^Mira^Mockrealm^^^^" }

-- A stand-in for the kept guild chat: storage share, lines, exports, clears.
local function chatStub(ns, o)
    o = o or {}
    local stub = { pct = o.pct or 10, recording = o.recording ~= false, exports = o.exports or {}, cleared = 0,
        receipts = {}, skipped = { name = o.skippedName or 0, empty = 0 } }
    local rec = { c = {}, h = {}, m = {} }
    for i = 1, (o.lines or 0) do rec.c[i] = (NOW - 3600 + i * 60) .. "^Mira-Mockrealm^line " .. i end
    for i = 1, (o.events or 0) do rec.m[i] = (NOW - 3000 + i) .. "^join" end
    stub.rec = rec
    local CAP = 4 * 1048576
    stub.Usage = function() return math.floor(CAP * stub.pct / 100), CAP, stub.pct end
    stub.Record = function() return stub.rec end
    stub.Recording = function() return stub.recording end
    stub.Skipped = function() return stub.skipped end
    stub.Exports = function() return stub.exports end
    stub.ClearExported = function() stub.cleared = stub.cleared + 1 return true end
    if o.block then
        stub.ExportBlock = function(_, _, offset)
            local copy = {}
            for i, l in ipairs(CHAT_LINES) do copy[i] = l end
            return copy, #copy - 2, { from = 1800001000, to = 1800005000, off = offset, seq = 1, rows = #copy - 2 }
        end
        stub.NoteExport = function() return true end
        stub.Receipt = function(toUnix, crc)
            stub.receipts[#stub.receipts + 1] = { toUnix, crc }
            return true
        end
    end
    ns.GuildChat = stub
    return stub
end

-- The End of day page in the page list (officers only).
local function eodListed(ns)
    for _, page in ipairs(ns.Nav.Pages()) do
        if page.key == "endofday" then return true end
    end
    return false
end

local function openTab(ns)
    slash("guild export")
    local v = ns.ExportUI.view
    if v then v:Refresh() end
    return v
end

-- Runs a build started from the tab until it lands.
local function finish(ns)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(6)
    local frames = 0
    while ns.ExportUI.state.building and frames < 5000 do MOCK.Tick(0.05) frames = frames + 1 end
    return not ns.ExportUI.state.building
end

local function listRow(list, s)
    for _, item in ipairs(list.all or {}) do
        if item.build then item:build() item.build = nil end
        if item.s == s then return item end
    end
end

---------------------------------------------------------------------------
-- Officers only
---------------------------------------------------------------------------
scenarios.export_ui_officers_only = function()
    local ns = setup(MEMBER)
    check(ns.ExportUI and ns.ExportUI.Officer() == false, "a member is not an officer")
    check(not eodListed(ns), "End of day left out of the page list for a member")
    -- Asked for by name, it opens and says why nothing works.
    ns.Nav.Go("endofday")
    check(TALODEndOfDayWindow:IsShown(), "End of day opens by name for a member")
    local mv = ns.ExportUI.view
    if mv then mv:Refresh() end
    check(mv and mv.build.enabled == false and mv.build.why == "officers only", "a member: Build export is off, officers only")
    TALODEndOfDayWindow:Hide()
    MOCK.prints = {}
    slash("guild export")
    check(printed("Only officers can export."), "the command says officers only")
    check(ns.ExportUI.PageStatus() == nil, "no rail tag for a member")

    local ns2 = setup()
    check(eodListed(ns2), "End of day in the page list for an officer")
    local members = ns2.Nav.Page("members")
    for _, t in ipairs(members.tabs) do check(t.key ~= "export", "Members has no export tab now") end
end

---------------------------------------------------------------------------
-- Every state draws, with the words and tones of the board
---------------------------------------------------------------------------
scenarios.export_ui_states = function()
    local ns = setup()
    local UI, G = ns.ExportUI, ns.Groups

    -- Nothing to export: no closed groups, no chat.
    local stub = chatStub(ns, { lines = 0 })
    local v = openTab(ns)
    check(v and TALODEndOfDayWindow:IsShown() and ns.GuildUI.state.view == "export", "the tab opens")
    check(not v.warn:IsShown(), "no storage notice under 70%")
    check(v.build.enabled == false and v.build.why == "nothing new", "nothing new: build off")
    check(v.buildNote:GetText():find("No closed groups or new chat", 1, true), "nothing new: said so")
    check(v.copy.enabled == false and v.check.enabled == true, "copy off, check on")
    check(v.clear.enabled == false and v.clear.why == "Nothing exported yet", "clear off")

    -- Storage at 70%, 90%, full: the notice and the rail tag.
    stub.rec.c[1] = (NOW - 600) .. "^Mira-Mockrealm^hi"
    stub.pct = 72
    v:Refresh()
    check(v.warn:IsShown() and v.warn.tag.value == "72% full" and v.warn.tag.tone == "threshold", "70%: threshold notice")
    local st = UI.PageStatus()
    check(st and st.tone == "threshold" and st.count == "72%" and st.tab == nil, "70%: rail tag")
    stub.pct = 93
    v:Refresh()
    check(v.warn.tag.value == "93% full" and v.warn.tag.tone == "danger", "90%: danger notice")
    check(v.warn.text:GetText():find("Export now", 1, true), "90%: export now")
    stub.pct = 100
    stub.rec.lost = NOW - 7200
    v:Refresh()
    check(v.warn.tag.value == "Full" and v.warn.tag.tone == "danger", "full: Full tag")
    check(v.warn.text:GetText():find("Guild chat up to ", 1, true)
        and v.warn.text:GetText():find(" has been dropped to make room. Export to keep the rest.", 1, true), "full: dropped up to a time")
    stub.rec.lost = NOW - 3 * 86400
    v:Refresh()
    check(v.warn.text:GetText():find("^Guild chat up to %d%d %a+ %d%d:%d%d has been dropped"), "full, an older day: the date is named")
    stub.rec.lost = nil
    v:Refresh()
    check(v.warn.text:GetText() == "Some older guild chat has been dropped to make room. Export to keep the rest.", "full, time unknown: no time, no count")
    st = UI.PageStatus()
    check(st and st.count == "full" and st.tone == "danger", "full: rail tag")
    stub.pct, stub.rec.lost = 10, nil

    -- Setting off: chat not kept, the settings link shows.
    stub.recording = false
    stub.rec.c = {}
    v:Refresh()
    check(v.foot:GetText():find("Guild chat not kept", 1, true), "setting off: said in the foot")
    check(v.settingsLink:IsShown(), "setting off: settings link")
    stub.recording = true
    v:Refresh()
    check(not v.settingsLink:IsShown(), "recording: no settings link")

    -- Closed groups: one cut at 24 h, and more than 32.
    local long = party(ns, P0 - 400000, P0 - 400000 + 90000)
    for i = 1, 33 do party(ns, P0 - 200000 + i * 5000) end
    v:Refresh()
    check(v.build.enabled == true, "groups ticked: build on")
    local row = listRow(v.list, long)
    check(row and type(row.cols[3]) == "table" and row.cols[3].tone == "threshold" and not row.text:find("cut at 24 h", 1, true),
        "a group over 24 h shows it in its Length (threshold tag), not in its Group text")
    check(v.foot:GetText():find("34 groups wait: the oldest 32 go now", 1, true), "more than 32: said in the foot")

    -- In a fight: build and copy off.
    MOCK.units.player.combat = true
    MOCK.FireEvent("PLAYER_REGEN_DISABLED")
    v:Refresh()
    check(v.build.enabled == false and v.build.why == "Not in a fight", "fight: build off")
    check(v.copy.enabled == false and v.copy.why == "Not in a fight", "fight: copy off")
    check(v.buildNote:GetText():find("Not in a fight", 1, true), "fight: said so")
    check(UI.Build() == false and UI.Copy() == false, "fight: build and copy refuse")
    MOCK.units.player.combat = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")

    -- Building, then a fight stops it.
    v:Refresh()
    check(UI.Build() == true, "build started")
    v:Refresh()
    check(v.build.enabled == false and v.build.why == "building", "building: build off")
    check(v.build.label:GetText():find("Building", 1, true), "building: label")
    MOCK.units.player.combat = true
    MOCK.FireEvent("PLAYER_REGEN_DISABLED")
    check(UI.state.stopped == true and not UI.state.building, "a fight stops the build")
    MOCK.units.player.combat = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    v:Refresh()
    check(v.buildNote:GetText():find("Stopped: a fight started", 1, true), "stopped: said so")

    -- Built: the oldest 32 taken, the rest wait; size in the foot.
    MOCK.popup = nil
    check(UI.Build() == true, "build again")
    check(finish(ns), "the build lands")
    v:Refresh()
    local r = UI.state.result
    check(r and r.valid and r.blocks == 32, "32 groups built: " .. tostring(r and r.blocks))
    check(v.foot:GetText():find("Size", 1, true) and v.foot:GetText():find("32 groups", 1, true), "size in the foot")
    check(UI.RowState(long) ~= "Skipped", "a taken group is not skipped")
end

---------------------------------------------------------------------------
-- The stage line while a build runs
---------------------------------------------------------------------------
scenarios.export_ui_progress = function()
    local ns = setup()
    local UI, E = ns.ExportUI, ns.Export
    chatStub(ns, { lines = 2, block = true })
    for i = 1, 3 do party(ns, P0 - 50000 + i * 5000) end
    local v = openTab(ns)

    -- The words for each stage.
    local real = E.Progress
    E.Progress = function() return "groups", 4, 12, true end
    check(UI.ProgressText() == "Building… groups 4 of 12, then guild chat", "groups stage, chat next")
    E.Progress = function() return "groups", 2, 5, false end
    check(UI.ProgressText() == "Building… groups 2 of 5", "groups stage, no chat")
    E.Progress = function() return "chat", 5, 5, true end
    check(UI.ProgressText() == "Building… guild chat", "chat stage")
    E.Progress = function() return nil end
    check(UI.ProgressText() == "Building…", "no stage known")
    E.Progress = real
    check(E.Progress() == nil, "no build: no stage")

    -- A real build passes through the stages; no percent anywhere.
    local seen, realStep = {}, ns.Data.Step
    ns.Data.Step = function(...)
        seen[UI.ProgressText()] = true
        return realStep(...)
    end
    check(UI.Build() == true, "build started")
    v:Refresh()
    check(v.buildNote:GetText():find("^Building…"), "the line names the build: " .. tostring(v.buildNote:GetText()))
    local ok = finish(ns)
    ns.Data.Step = realStep
    check(ok, "the build lands")
    check(seen["Building… groups 2 of 3, then guild chat"], "groups stage seen")
    check(seen["Building… guild chat"], "chat stage seen")
    for text in pairs(seen) do check(not text:find("%%"), "no percent: " .. text) end
    check(E.Progress() == nil, "done: no stage")
end

---------------------------------------------------------------------------
-- Skipped and "?" rows: judged by the writer's own checks
---------------------------------------------------------------------------
scenarios.export_ui_judge = function()
    local ns = setup()
    local UI, E, G = ns.ExportUI, ns.Export, ns.Groups
    chatStub(ns, { lines = 0 })
    local a = party(ns, P0 - 30000)
    local b = party(ns, P0 - 20000)
    local v = openTab(ns)
    check(E.Judge(a) == "ok" and UI.JudgeOf(a) == "ok" and UI.RowState(a) == "Guild party", "a readable guild party is ready and ticked")

    -- The exporter's own name unreadable: every row Skipped, with the reason.
    local realMe = ns.Guild.Me
    ns.Guild.Me = function() return nil end
    local res, why = E.Judge(a)
    check(res == "skip" and why == "exname", "judged: skip, exname")
    local text, tone, tip = UI.RowState(a)
    check(text == "Skipped" and tone == "threshold", "row: Skipped")
    check(tip == "Skipped: your own name can't be read, and your guild's bot needs it.", "tooltip gives why: " .. tostring(tip))
    v:Refresh()
    check(v.build.enabled == false and v.build.why == "nothing new", "nothing ready: build off")
    ns.Guild.Me = realMe
    check(UI.JudgeOf(a) == "ok", "readable again: ready")

    -- Two groups starting the same minute: the second is Skipped, as the writer does.
    local twin = party(ns, P0 - 30000)
    check(UI.RowState(twin) == "Skipped" and select(3, UI.RowState(twin)):find("same minute", 1, true), "same start: Skipped")

    -- A record the checks cannot read: "?", unknown tone, never ticked.
    local realMarks = G.Marks
    G.Marks = function(s, key)
        if s == b then error("unreadable record") end
        return realMarks(s, key)
    end
    MOCK.Tick(61)   -- judgements are kept a minute
    local judged = E.JudgeAll({})
    check(judged[b] and judged[b][1] == "unknown", "judged: unknown")
    local t2, tone2 = UI.RowState(b)
    check(t2 == "?" and tone2 == "unknown", "row: ? in the unknown tone")
    check(UI.Build() == true and finish(ns), "built")
    local taken = {}
    for _, s in ipairs(UI.state.result and UI.state.result.records or {}) do taken[s] = true end
    check(taken[a] and not taken[b] and not taken[twin], "only the ready group goes in")
    G.Marks = realMarks
end

---------------------------------------------------------------------------
-- Guild chat rows left out: one line, only the parts that are not zero
---------------------------------------------------------------------------
scenarios.export_ui_chat_dropped = function()
    local ns = setup()
    local UI = ns.ExportUI
    local stub = chatStub(ns, { lines = 2, block = true })
    local real = stub.ExportBlock
    stub.ExportBlock = function(...)
        local lines, rows, info = real(...)
        info.dropped = { c = 2, h = 0, m = 1 }
        return lines, rows, info
    end
    party(ns)
    local v = openTab(ns)
    MOCK.popup = nil
    v.build:Click()
    check(finish(ns), "the build lands")
    v:Refresh()
    local foot = v.foot:GetText()
    check(foot:find("Left out: 2 chat lines, 1 log entry (they could not be sent as they were).", 1, true),
        "one line, the non-zero parts: " .. foot)
    check(not foot:find("hidden-line", 1, true), "a zero part not named")
    check(not foot:find("guild chat lines, hidden-line counts", 1, true), "not also in the general list")
end

---------------------------------------------------------------------------
-- Build → copy box; receipt with and without the dash; a wrong one
---------------------------------------------------------------------------
scenarios.export_ui_build_copy_receipt = function()
    local ns = setup()
    local UI, E, G = ns.ExportUI, ns.Export, ns.Groups
    local stub = chatStub(ns, { lines = 2, block = true })
    local s = party(ns)
    local v = openTab(ns)
    MOCK.popup = nil
    v.build:Click()
    check(UI.state.building == true, "Build export starts the build")
    check(MOCK.popup == nil, "nothing shown before the build lands")
    check(finish(ns), "the build lands")
    local r = UI.state.result
    check(r and r.valid, "a valid bundle")
    check(MOCK.popup == ns.POPUP .. "COPY" and MOCK.popupData == r.text, "the copy box opens with the bundle")
    v:Refresh()
    check(v.copy.enabled == true, "copy on after the build")
    MOCK.popup = nil
    v.copy:Click()
    check(MOCK.popup == ns.POPUP .. "COPY" and MOCK.popupData == r.text, "Show to copy opens it again")

    -- The foot's last export: a receipt without A (the website's) leaves its groups waiting for their own.
    local last = function() local ex = G.Store().exports return ex[#ex] end
    check(UI.LastState(last()) == "not confirmed yet", "before a receipt: " .. UI.LastState(last()))
    UI.CheckReceipt(E.ReceiptCode(r.crc, r.to, r.rows, "R"))
    check(not G.IsSubmitted(s) and UI.LastState(last()) == "confirmed; its groups wait for their own receipt",
        "a receipt without A: " .. UI.LastState(last()))

    -- A wrong code: said so, the typed code stays.
    local code = E.ReceiptCode(r.crc, r.to, r.rows, "A")
    local wrong = code:sub(1, 7) .. (code:sub(8) == "0" and "1" or "0")
    v.code:SetText(E.ShowCode(wrong))
    v.check:Click()
    check(UI.state.receipt and UI.state.receipt.ok == false, "a wrong receipt is not matched")
    check(v.code:GetText() == E.ShowCode(wrong), "the typed code stays to be fixed")
    check(v.rcResult:GetText():find("isn't for a recent export", 1, true), "not matched: said so")
    v.code:SetText("12x4")
    v.check:Click()
    check(v.rcResult:GetText():find("Type the 8 letters", 1, true), "not a code: the form explained")

    -- Without the dash: matched, the group marked Exported, the box cleared.
    v.code:SetText(code)
    v.check:Click()
    check(UI.state.receipt.ok == true and G.IsSubmitted(s), "matched without the dash")
    check(v.code:GetText() == "", "the box empties on a match")
    check(v.rcResult:GetText():find("Groups confirmed: 1 group marked Exported", 1, true), "matched: said so")
    check(UI.RowState(s) == "Exported" and UI.ReceiptOf(s) == E.ShowCode(code), "the row shows Exported with its receipt")
    check(UI.LastState(last()) == "confirmed", "the groups' receipt too: " .. UI.LastState(last()))

    -- D-2333: dark words on the accent fill lose the shadow; light ones (a dark accent) and other text keep it.
    check(ns.Style.DarkOnAccent({ 0.1, 0.05, 0.02 }) and not ns.Style.DarkOnAccent({ 0.96, 0.95, 0.92 }),
        "dark onAccent drops the shadow, light keeps it")
    -- Under a look with a dark onAccent (forced here, then put back).
    local oa = ns.Style.COLORS.onAccent
    local o1, o2, o3 = oa[1], oa[2], oa[3]
    oa[1], oa[2], oa[3] = 0.1, 0.05, 0.02
    -- An accent tag that turns plain gets its shadow back; plain tags never touch it.
    local tg = ns.Style.Tag(UIParent)
    local ta, tcalls = nil, 0
    tg.text.SetShadowColor = function(_, r, g, b2, a) ta = a; tcalls = tcalls + 1 end
    tg:Set("Plain", "plain")
    check(tcalls == 0, "a plain tag leaves the shadow alone")
    tg:Set("Mine", "accent")
    check(ta == 0, "dark accent tag: no shadow")
    tg:Set("Plain", "plain")
    check(ta == 0.85 and tcalls == 2, "accent then plain: the shadow back")
    -- The primary button: dark onAccent drops it, disabled or another kind brings it back.
    local b = ns.Style.Button(UIParent, "Goes in", 80, function() end)
    local shadowA, bcalls = nil, 0
    b.label.SetShadowColor = function(_, r, g, b2, a) shadowA = a; bcalls = bcalls + 1 end
    b:Paint()
    check(bcalls == 0, "a plain button leaves the shadow alone")
    b:SetKind("primary")
    check(shadowA == 0, "dark primary: no shadow")
    b:SetEnabled(false)
    check(shadowA == 0.85, "disabled primary: the shadow back")
    b:SetEnabled(true)
    check(shadowA == 0, "enabled again: off again")
    b:SetKind("send")
    check(shadowA == 0.85, "another kind: the shadow back")
    -- A light onAccent keeps it.
    oa[1], oa[2], oa[3] = 0.96, 0.95, 0.92
    tg:Set("Mine", "accent")
    check(ta == 0.85, "light accent tag: shadow kept")
    oa[1], oa[2], oa[3] = o1, o2, o3

    -- With the dash (chat too): the chat side told.
    local both = E.ShowCode(E.ReceiptCode(r.crc, r.to, r.rows, "AC"))
    check(both:find("-", 1, true) == 5, "shown with a dash: " .. both)
    v.code:SetText(both)
    v.code:Fire("OnEnterPressed")
    check(UI.state.receipt.ok == true and #stub.receipts == 1, "matched with the dash, Enter checks")
    check(v.rcResult:GetText():find("Chat confirmed", 1, true), "chat confirmed: said so")

    -- Include again: back in the next export.
    UI.IncludeAgain(s)
    check(not G.IsSubmitted(s) and UI.RowState(s) == "In the next export", "Include again")
end

---------------------------------------------------------------------------
-- "Clear exported chat": a confirmation, never without it
---------------------------------------------------------------------------
scenarios.export_ui_clear_confirm = function()
    local ns = setup()
    local UI = ns.ExportUI
    local stub = chatStub(ns, { lines = 10, exports = { { to = NOW - 3600 + 300, off = 0, crc = "0badc0de" } } })
    local v = openTab(ns)
    check(v.clear.enabled == true, "clear on: an export carried chat")
    MOCK.popup = nil
    v.clear:Click()
    check(MOCK.popup == ns.POPUP .. "CLEAR_EXPORTED", "the confirmation opens")
    check(stub.cleared == 0, "nothing cleared before the answer")
    check(MOCK.popupShown and MOCK.popupShown:find("5 lines", 1, true), "the count in the text: " .. tostring(MOCK.popupShown))
    check(MOCK.popupShown:find("No receipt has confirmed them yet", 1, true), "unconfirmed said so")
    check(StaticPopupDialogs[MOCK.popup].button1 == "Clear 5 lines", "the button names the count")
    MOCK.AcceptPopup()
    check(stub.cleared == 1, "Clear: cleared once")

    -- In a fight: off, and the ask refuses.
    MOCK.units.player.combat = true
    v:Refresh()
    check(v.clear.enabled == false and v.clear.why == "Not in a fight", "fight: clear off")
    MOCK.popup = nil
    check(UI.AskClear() == false and MOCK.popup == nil, "fight: no confirmation")
    MOCK.units.player.combat = false
end

---------------------------------------------------------------------------
-- Marks editor: toggles, filled-in marks, LATE ?, the 80-letter note
---------------------------------------------------------------------------
scenarios.export_ui_marks = function()
    local ns = setup()
    local G, GUI = ns.Groups, ns.GroupsUI
    local s = party(ns)
    G.PrefillMarks(s)
    local p = GUI.BuildMarks(UIParent)
    -- In game the editor sits in the sized History view; the mock gives an
    -- unsized frame 20 px, room for one row.
    p.rows:SetHeight(400)
    p:Fill(s)
    local function rowOf(key)
        for _, r in ipairs(p.pool) do
            if r:IsShown() and r.member and r.member.key == key then return r end
        end
    end
    local healy, odd, buddy = rowOf("Healy-Mockrealm"), rowOf("Odd-Mockrealm"), rowOf("Buddy-Mockrealm")
    check(healy and odd and buddy, "a row per member")

    -- Filled in: LATE auto, the join time in the threshold tone, a tooltip that says why.
    check(healy.toggles.LATE.label:GetText() == "LATE auto" and healy.toggles.LATE.on == true, "Healy: LATE auto")
    check(healy.cells[5]:GetText():find(ns.Style.ToneHex("threshold"), 1, true), "the join time in the threshold tone")
    check(healy.tips.LATE[1] == "Late (filled in)", "auto tooltip")
    -- Join time unknown: LATE ?, never filled in.
    check(odd.toggles.LATE.label:GetText() == "LATE ?" and not odd.toggles.LATE.on, "unknown join: LATE ?")
    check(odd.tips.LATE[2]:find("Join time unknown", 1, true), "unknown join: tooltip")

    -- Toggles: one click one mark; a filled-in one taken off.
    buddy.toggles.BENCH:Click()
    check(("," .. G.Marks(s, "Buddy-Mockrealm") .. ","):find(",BENCH,", 1, true), "BENCH on")
    p:Fill(s)
    buddy = rowOf("Buddy-Mockrealm")
    check(buddy.toggles.BENCH.on == true, "BENCH shown on")
    buddy.toggles.BENCH:Click()
    check(not (("," .. G.Marks(s, "Buddy-Mockrealm") .. ","):find(",BENCH,", 1, true)), "BENCH off again")
    healy.toggles.LATE:Click()
    p:Fill(s)
    healy = rowOf("Healy-Mockrealm")
    check(not (("," .. G.Marks(s, "Healy-Mockrealm") .. ","):find(",LATE,", 1, true)), "auto LATE taken off")
    check(healy.toggles.LATE.label:GetText() == "LATE" and not healy.toggles.LATE.on, "LATE plain after the click")

    -- The note: 80 letters at most, counted in letters, counter in tones.
    buddy.note:SetText(string.rep("a", 95))
    buddy.note:Fire("OnEditFocusLost")
    check(#G.Note(s, "Buddy-Mockrealm") == 80, "cut to 80: " .. #G.Note(s, "Buddy-Mockrealm"))
    check(buddy.note.count:GetText():find("80/80", 1, true) and buddy.note.count:IsShown(), "80/80 shown")
    buddy.note:SetText(string.rep("\195\137", 90))
    buddy.note:Fire("OnEditFocusLost")
    check(G.Note(s, "Buddy-Mockrealm") == string.rep("\195\137", 80), "accents: 80 letters, cut at a whole letter")
    buddy.note:SetText(string.rep("b", 72))
    buddy.note:Fire("OnTextChanged")
    check(buddy.note.count:GetText():find("72/80", 1, true)
        and buddy.note.count:GetText():find(ns.Style.ToneHex("threshold"), 1, true), "72: threshold tone")
    buddy.note:SetText("short")
    buddy.note:Fire("OnEditFocusLost")
    check(G.Note(s, "Buddy-Mockrealm") == "short" and not buddy.note.count:IsShown(), "a short note: no counter")

    -- The bench card: a typed name, a wrong one, the × button.
    p.bench.name:SetText("Benchy")
    p.bench.note:SetText(string.rep("n", 90))
    p.bench.add:Click()
    local bench = G.Bench(s)
    check(#bench == 1 and bench[1]:find("^Benchy"), "benched: " .. tostring(bench[1]))
    check(#G.Note(s, bench[1]) == 80, "the bench note cut to 80")
    p.bench.name:SetText("not a name!")
    p.bench.add:Click()
    check(#G.Bench(s) == 1 and p.bench.result:GetText():find("Not a player name", 1, true), "a wrong name refused")
    check(ns.ExportUI.MarksSummary(s):find("1 bench", 1, true), "the export list counts the bench")
end

---------------------------------------------------------------------------
-- The command and the Groups title bar
---------------------------------------------------------------------------
scenarios.export_ui_command = function()
    local ns = setup()
    local UI, E, G = ns.ExportUI, ns.Export, ns.Groups
    chatStub(ns, { lines = 0 })
    local s = party(ns)

    slash("guild export")
    check(TALODEndOfDayWindow:IsShown() and ns.GuildUI.state.view == "export", "guild export opens the tab")
    TALODEndOfDayWindow:Hide()
    slash("members export")
    check(TALODEndOfDayWindow:IsShown() and ns.GuildUI.state.view == "export", "members export opens the tab")

    -- From a group: ticked and in focus.
    UI.state.off[s] = true
    UI.OpenWith(s)
    check(UI.state.off[s] == nil and UI.state.focus == s, "the group shown is ticked")

    -- A receipt from the command: one line per answer.
    check(UI.Build() == true and finish(ns), "built")
    local r = UI.state.result
    local code = E.ShowCode(E.ReceiptCode(r.crc, r.to, r.rows, "A"))
    MOCK.prints = {}
    slash("guild export " .. code)
    check(printed("Groups confirmed: 1 group marked Exported"), "the command checks a receipt")
    check(G.IsSubmitted(s), "the group marked")
    MOCK.prints = {}
    slash("guild export zz")
    check(printed("Type the 8 letters"), "a bad code explained")

    -- Groups title bar: Export for officers.
    slash("groups")
    local gw = TALODGroupsWindow
    check(gw and gw.export and gw.export:IsShown(), "Export in the Groups title bar for an officer")
end

-- The login's warm-up builds the Members page but not its Export tab: the tab
-- (and its list) is made the first time it is shown.
scenarios.export_ui_built_on_first_show = function()
    local ns = setup()
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 60 / 0.016 do MOCK.Tick(0.016) end
    for _ = 1, 4000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    check(not ns.Data.Busy(), "the warm-up finished")
    check(ns.GuildUI.membersFrame ~= nil, "the warm-up built the Members page")
    check(ns.ExportUI.view == nil, "but not its Export tab")
    local v = openTab(ns)
    check(v ~= nil and ns.ExportUI.view == v, "the tab is built when shown")
    check(v.build ~= nil and v.list ~= nil, "with its list and buttons")
end

-- The stage line follows the build job itself: the Export tab has no tick.
scenarios.export_ui_progress_no_tick = function()
    local ns = setup()
    local UI = ns.ExportUI
    for _, m in ipairs(ns.modules) do
        if m.name == "ExportUI" then check(m.tick == nil, "the Export tab has no per-frame tick") end
    end
    chatStub(ns, { lines = 2, block = true })
    for i = 1, 3 do party(ns, P0 - 50000 + i * 5000) end
    local v = openTab(ns)
    local seen, realStep = {}, ns.Data.Step
    ns.Data.Step = function(...)
        seen[v.buildNote:GetText() or ""] = true
        return realStep(...)
    end
    check(UI.Build() == true, "build started")
    local ok = finish(ns)
    ns.Data.Step = realStep
    check(ok, "the build lands")
    check(seen["Building… groups 2 of 3, then guild chat"], "the line showed the groups stage during the job")
    check(seen["Building… guild chat"], "and the chat stage")
end

---------------------------------------------------------------------------
-- The rail tag: threshold from 70%, danger from 90% (as the tab's tag), full
---------------------------------------------------------------------------
scenarios.export_ui_rail_tag_tones = function()
    local ns = setup()
    local UI = ns.ExportUI
    local stub = chatStub(ns, { lines = 1 })
    stub.pct = 69
    check(UI.PageStatus() == nil, "69%: no rail tag")
    for _, c in ipairs({ { 70, "threshold" }, { 89, "threshold" }, { 90, "danger" }, { 95, "danger" } }) do
        stub.pct = c[1]
        local st = UI.PageStatus()
        check(st and st.tone == c[2] and st.count == c[1] .. "%" and st.text == "Guild chat storage " .. c[1] .. "% full"
            and st.tab == nil, c[1] .. "%: " .. c[2] .. ", the percentage shown: " .. tostring(st and st.tone) .. " " .. tostring(st and st.count))
    end
    stub.pct = 100
    local st = UI.PageStatus()
    check(st and st.tone == "danger" and st.count == "full" and st.text == "Guild chat storage full", "100%: full, danger")
end

---------------------------------------------------------------------------
-- Guild chat shortened to fit: the foot names the time where it stopped
---------------------------------------------------------------------------
-- The bundle tests' chat lines moved so the one chat line is at `at` (client
-- time), reported as shortened (`cut`) like GuildChat.ExportBlock does.
local function cutBlock(stub, at, cut)
    stub.ExportBlock = function(_, _, offset)
        local delta = at + (offset or 0) - 1800001200
        local copy = {}
        for i, l in ipairs(CHAT_LINES) do
            copy[i] = l:gsub("%d%d%d%d%d%d%d%d%d%d", function(n) return tostring(tonumber(n) + delta) end)
        end
        return copy, #copy - 2, { from = 1800001000 + delta, to = 1800005000 + delta, off = offset, seq = 1,
            rows = #copy - 2, cut = cut }
    end
end

scenarios.export_ui_chat_cut_foot = function()
    local ns = setup()
    local UI = ns.ExportUI
    local d = date("*t")
    -- Noon of the day the screen calls today, and three days before.
    local noon = time({ year = d.year, month = d.month, day = d.day, hour = 12, min = 0, sec = 0 })
    local cases = {
        { at = noon, want = "^Guild chat after 12:00 waits for the next export%.$", what = "today: the clock" },
        { at = noon - 3 * 86400, want = "^Guild chat after %d%d %a+ 12:00 waits for the next export%.$", what = "an older day: the date too" },
    }
    for _, c in ipairs(cases) do
        local stub = chatStub(ns, { lines = 2, block = true })
        cutBlock(stub, c.at, true)
        party(ns)
        local v = openTab(ns)
        v.build:Click()
        check(finish(ns), c.what .. ": the build lands")
        check(UI.state.report and UI.state.report.chatCut == c.at, c.what .. ": the last line's time kept: "
            .. tostring(UI.state.report and UI.state.report.chatCut))
        v:Refresh()
        local hit
        for line in (v.foot:GetText() or ""):gmatch("[^\n]+") do
            local plain = line:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
            if plain:find(c.want) then hit = line end
        end
        check(hit, c.what .. ": " .. tostring(v.foot:GetText()))
        check(hit and hit:find(ns.Style.ToneHex("threshold"), 1, true) == 1, c.what .. ": threshold tone")
    end
    -- Not shortened: no such line; nothing went in: the old line only.
    local stub = chatStub(ns, { lines = 2, block = true })
    cutBlock(stub, noon, false)
    party(ns)
    local v = openTab(ns)
    v.build:Click()
    check(finish(ns), "whole: the build lands")
    v:Refresh()
    check(UI.state.report.chatCut == nil and not v.foot:GetText():find("waits for the next export", 1, true),
        "whole: no shortened line")
    UI.state.report = { byWhy = { chat_big = 1 }, chatCut = noon }
    v:Refresh()
    local foot = v.foot:GetText()
    check(foot:find("Too big for one export: the guild chat waits for the next one.", 1, true)
        and not foot:find("Guild chat after", 1, true), "no chat fits: the old line, as it was")
end

---------------------------------------------------------------------------
-- Where the export goes: "your guild's bot or website" (0.40.0: the person
-- asked for the website to import it), never "website" alone.
---------------------------------------------------------------------------
local function OnlyBotOrWebsite(text)
    local low = text:lower()
    local at = low:find("website", 1, true)
    while at do
        if low:sub(math.max(1, at - 7), at - 1) ~= "bot or " then return false end
        at = low:find("website", at + 1, true)
    end
    return true
end

scenarios.export_ui_no_website = function()
    local ns = setup()
    for _, file in ipairs({ "ExportUI.lua", "Export.lua", "GroupsUI.lua", "Commands.lua", "Navigation.lua" }) do
        local f = assert(io.open(ADDON_DIR .. "/" .. file, "rb"))
        local text = f:read("*a")
        f:close()
        check(OnlyBotOrWebsite(text), file .. ": \"website\" only as \"bot or website\"")
    end
    for key, why in pairs(ns.Export.WHY) do
        check(OnlyBotOrWebsite(why), "Export.WHY." .. key)
    end
    local help = table.concat(ns.Cmd.HelpLines and ns.Cmd.HelpLines() or {}, "\n")
    check(help:find("guild's bot or website", 1, true) and OnlyBotOrWebsite(help), "the command help says the bot or website")
    check(not OnlyBotOrWebsite("paste it on the website"), "the check itself refuses \"website\" alone")
end

---------------------------------------------------------------------------
-- Clear: the unconfirmed warning on its own line, threshold; with a receipt none
---------------------------------------------------------------------------
scenarios.export_ui_clear_text = function()
    local ns = setup()
    local UI = ns.ExportUI
    chatStub(ns, { lines = 10, exports = { { to = NOW - 3600 + 300, off = 0, crc = "0badc0de" } } })
    local text = UI.ClearText()
    local warn = "\n" .. ns.Style.ToneHex("threshold")
        .. "No receipt has confirmed them yet, so clear them only once your guild's bot has them.|r\n"
        .. ns.Style.HEX.muted .. "Your guild's bot won't get these lines from you.|r\n\n"
    check(text and text:find("They went out in your last export.\n", 1, true), "the count line ends: " .. tostring(text))
    check(text:find(warn, 1, true), "no receipt: its own line, threshold, then the muted line: " .. tostring(text))
    check(text:sub(-#"Lines after that stay. This can't be undone.") == "Lines after that stay. This can't be undone.",
        "the closing words stay")

    ns.Groups.Store().exports = { { crc = "0badc0de", rc = "1a2b3c4d" } }
    text = UI.ClearText()
    check(text:find("They went out in your last export (receipt 1a2b-3c4d).\n\nLines after that stay. This can't be undone.", 1, true),
        "receipt: named, no warning: " .. tostring(text))
    check(not text:find("No receipt", 1, true) and not text:find("won't get these lines", 1, true), "receipt: no warning")
end

---------------------------------------------------------------------------
-- What is ticked by itself: guild parties and event parties, never a
-- pick-up group (the person, 2026-12-15: a party with members of your guild
-- is guild metrics for the bot; anything else is picked by hand).
---------------------------------------------------------------------------
scenarios.export_ui_ticks_guild_and_event_only = function()
    local ns = setup()
    local UI, G = ns.ExportUI, ns.Groups
    chatStub(ns, { lines = 0 })
    local function pug(start)
        return add(ns, { kind = "party", start = start, stop = start + 3600 }, {
            mem("Stranger-Mockrealm", "MAGE", 24, start, start + 3600, 3600),
            mem("Other-Mockrealm", "PRIEST", 25, start, start + 3600, 3600),
        })
    end
    local guildP = party(ns, P0 - 40000)
    local pick = pug(P0 - 30000)
    local evt = pug(P0 - 20000)
    G.SetEvent(evt, true)
    -- A member of another guild does not make a guild party.
    local other = pug(P0 - 10000)
    other.m = { G.PackMember({ key = "Far-Mockrealm", cls = "MAGE", lvl = 24, join = other.start, left = other.stop,
        secs = 3600, g = "Somebody Else" }) }
    -- A record from before a guild change is judged by the guild it saw.
    local old = pug(P0 - 5000)
    old.me = { g = "Old Guild" }
    old.m = { G.PackMember({ key = "Pal-Mockrealm", cls = "MAGE", lvl = 24, join = old.start, left = old.stop,
        secs = 3600, g = "Old Guild" }) }
    local v = openTab(ns)

    check(UI.Mates(old) == 1 and UI.Wanted(old), "judged by the guild the record saw (Review OPT-1)")
    check(UI.Mates(guildP) == 1 and UI.Mates(pick) == 0 and UI.Mates(other) == 0, "guild members counted by their guild")
    check(UI.Wanted(guildP) and UI.Wanted(evt), "a guild party and an event party are ticked for you")
    check(not UI.Wanted(pick) and not UI.Wanted(other), "a pick-up group is not ticked")
    local text, tone, why = UI.RowState(pick)
    check(text == "Not ticked" and why == "No other member of your guild was in it. Tick it to send it.", "a pick-up group says why: " .. tostring(why))
    check((UI.RowState(evt)) == "Event party" and (UI.RowState(guildP)) == "Guild party", "states name why they are ticked")
    check(select(2, UI.RowState(evt)) == "accentHi" and select(2, UI.RowState(guildP)) == "accentHi",
        "drawn as accent text, not a filled tag like the Goes in button (Design OI-4)")
    local row = listRow(v.list, pick)
    check(row ~= nil, "the pick-up group is listed")

    -- Ticking by hand: it goes in; unticking a guild party leaves it out.
    UI.Toggle(pick)
    check(UI.Wanted(pick) and (UI.RowState(pick)) == "Ticked", "ticked by hand, and says so")
    UI.Toggle(guildP)
    check(not UI.Wanted(guildP) and (UI.RowState(guildP)) == "Left out", "a guild party unticked by hand is left out")

    -- Tick none, then all.
    v.none:Click()
    check(not UI.Wanted(guildP) and not UI.Wanted(evt) and not UI.Wanted(pick), "Tick none: nothing ticked")
    v.all:Click()
    check(UI.Wanted(guildP) and UI.Wanted(evt) and UI.Wanted(pick) and UI.Wanted(other), "Tick all: everything ticked")
    UI.state.on[old], UI.state.off[old] = nil, true

    -- Back to the defaults: the build takes the guild and event parties only.
    for k in pairs(UI.state.on) do UI.state.on[k] = nil end
    for k in pairs(UI.state.off) do UI.state.off[k] = nil end
    UI.state.ver = UI.state.ver + 1
    check(UI.Build() == true and finish(ns), "built")
    local took = {}
    for _, s in ipairs(UI.state.result.records or {}) do took[s] = true end
    check(took[guildP] and took[evt] and not took[pick] and not took[other],
        "the export holds the guild party and the event party only")
end
