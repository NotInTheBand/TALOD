-- Members › Export when this character's name is not known yet (Forever:
-- Store.Me() is nil during the surname wait) and when groups can't go in:
-- nothing says "Not exported" or "nothing new" while it is unknown, the tab
-- draws again on its own once the name is known, another character's groups
-- and groups that can't go in stay out of the Not exported count, and step 1
-- says what goes in (Design's cases a-d, one and many). Marks with none set
-- read "none".
local scenarios, T = ...
local check, boot, slash = T.check, T.boot, T.slash

local NOW = 1800000000
local P0 = 1799990000

local function setup()
    MOCK.now = NOW
    GetServerTime = function() return time() + 125 end
    MOCK.SetGuild()
    local ns = boot(11509)
    if ns.GuildActivity and ns.GuildActivity.Recheck then ns.GuildActivity.Recheck() end
    return ns
end

-- A closed, packed record (of character c, else this one).
local function add(ns, r)
    local G = ns.Groups
    local d = G.Store()
    d.n = d.n + 1
    r.id = r.id or d.n
    r.c = r.c or ns.Store.Me()
    r.kind = r.kind or "party"
    r.packed = true
    r.zones = r.zones or { ["The Deadmines"] = 3000 }
    r.zi = r.zi or { ["The Deadmines"] = "party" }
    -- Buddy is in your guild: a guild party, ticked for you.
    r.m = { G.PackMember({ key = "Buddy-Mockrealm", cls = "WARRIOR", lvl = 24, join = r.start, left = r.stop, secs = 3000,
            g = (ns.Guild.Mine()) }),
        G.PackMember({ key = "Healy-Mockrealm", cls = "PRIEST", lvl = 25, join = r.start, left = r.stop, secs = 3000 }) }
    d.list[#d.list + 1] = r
    ns.Data.Changed("groups")
    return r
end
local function party(ns, i, c)
    local start = P0 - 100000 + i * 5000
    return add(ns, { start = start, stop = start + 3600, last = start + 3600, c = c })
end

-- Guild chat kept: lines and events.
local function chat(ns, lines, events)
    local rec = { c = {}, h = {}, m = {} }
    for i = 1, lines or 0 do rec.c[i] = (NOW - 3600 + i * 60) .. "^Mira-Mockrealm^line " .. i end
    for i = 1, events or 0 do rec.m[i] = (NOW - 3000 + i) .. "^join" end
    local CAP = 4 * 1048576
    ns.GuildChat = { Usage = function() return 0, CAP, 0 end, Record = function() return rec end,
        Recording = function() return true end, Skipped = function() return { name = 0, empty = 0 } end,
        Exports = function() return {} end, ClearExported = function() return true end }
end

local function open(ns)
    slash("guild export")
    local v = ns.ExportUI.view
    if v then v:Refresh() end
    return v
end

local function rows(v)
    local out = {}
    for _, item in ipairs(v.list.all or {}) do
        if item.build then item:build() item.build = nil end
        if item.s then out[#out + 1] = item end
    end
    return out
end
local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function chipCount(v, key)
    for _, b in ipairs(v.chips.chips) do if b.key == key then return b.count:GetText() end end
end
local function ticked(v) return tonumber((v.foot:GetText() or ""):match("(%d+) groups? ticked")) end
local function stateCells(v)
    local out = {}
    for _, item in ipairs(rows(v)) do
        local c = item.cols[1]
        out[#out + 1] = type(c) == "table" and c.tag or plain(c)
    end
    return out
end

-- The name unknown at first, then known, the tab left open.
scenarios.export_me_waits_then_draws = function()
    local ns = setup()
    chat(ns, 0, 0)
    for i = 1, 43 do party(ns, i) end
    local realMe = ns.Store.Me
    ns.Store.Me = function() return nil end
    local v = open(ns)
    local Q = ns.UnknownText("?")
    -- Nothing says Not exported or nothing new while it is unknown: the tab
    -- opens on Not exported, and every group is listed there with "?".
    check(#stateCells(v) == 43, "all 43 groups listed while the name is unknown: " .. #stateCells(v))
    for _, item in ipairs(v.list.all or {}) do
        check(not plain(item.text):find("No closed groups", 1, true), "no empty-list text while unknown: " .. plain(item.text))
    end
    for _, s in ipairs(stateCells(v)) do check(s == "?", "a row while the name is unknown: " .. tostring(s)) end
    local _, tone = ns.ExportUI.RowState(ns.Groups.Store().list[1])
    check(tone == "unknown", "the row in the unknown tone: " .. tostring(tone))
    check(chipCount(v, "new") == Q, "Not exported count unknown: " .. tostring(chipCount(v, "new")))
    local note = plain(v.buildNote:GetText())
    check(note:find("Waiting for your character's name...", 1, true) and note:find("up to a minute", 1, true) and not note:find("No closed groups", 1, true),
        "step 1 waits: " .. note)
    check(v.build.enabled == false and v.build.why == "Waiting for your character's name.", "build off: " .. tostring(v.build.why))
    local foot = plain(v.foot:GetText())
    check(not foot:find("groups ticked", 1, true) and foot:find("Waiting for your character's name...", 1, true), "size waits: " .. foot)
    local all = plain(v.foot:GetText()) .. note
    check(not all:find("Not exported", 1, true) and not all:find("nothing new", 1, true), "no Not exported / nothing new text")
    -- Let every background job land first, so only the "me" change can draw
    -- the tab again (a landed job redraws open windows too).
    for _ = 1, 40 do MOCK.Tick(0.25) end
    check(not ns.Data.Busy(), "no job left before the name shows")
    for _, s in ipairs(stateCells(v)) do check(s == "?", "still unknown after the jobs: " .. tostring(s)) end
    -- The name shows (Store says so on "me"); the tab is not reopened.
    ns.Store.Me = realMe
    ns.Data.Changed("me")
    for _ = 1, 10 do MOCK.Tick(0.25) end
    check(ticked(v) == 43 and chipCount(v, "new") == "43", "once known, without reopening: 43 listed, all 43 ticked: "
        .. tostring(ticked(v)) .. " / " .. tostring(chipCount(v, "new")))
    for _, s in ipairs(stateCells(v)) do check(s == "Guild party", "a row once known: " .. tostring(s)) end
    check(v.build.enabled == true, "build on once known")
end

-- Store tells the windows when this character's number becomes known.
scenarios.export_me_store_fires = function()
    local ns = setup()
    local before = ns.Data.Version and ns.Data.Version("me") or 0
    -- Store.Me() caches the number: a first call fires "me" once.
    local fired = 0
    local store = ns.Store
    local up = function(fn, name)
        local i = 1
        while true do
            local n, val = debug.getupvalue(fn, i)
            if not n then return nil end
            if n == name then return i end
            i = i + 1
        end
    end
    local idx = up(store.Me, "meId")
    check(idx ~= nil, "Store.Me keeps its number")
    debug.setupvalue(store.Me, idx, nil)
    local id = store.Me()
    check(id ~= nil and (ns.Data.Version("me") or 0) > before, "a number found: \"me\" changed: "
        .. tostring(before) .. " -> " .. tostring(ns.Data.Version("me")))
    local v1 = ns.Data.Version("me")
    store.Me()
    check(ns.Data.Version("me") == v1, "asked again: no new change")
end

-- Another character's groups and groups that can't go in: out of the count,
-- in the foot, each with its reason; the button empty and off.
scenarios.export_cant_go_and_other = function()
    local ns = setup()
    chat(ns, 0, 0)
    local me = ns.Store.Me()
    local other = ns.Store.CharId("Alt-Mockrealm", true)
    party(ns, 1)
    party(ns, 2, other)
    party(ns, 3, other)
    local bad = party(ns, 4)
    bad.stop, bad.last = nil, nil
    local v = open(ns)
    check(chipCount(v, "new") == "1", "Not exported counts what can go: " .. tostring(chipCount(v, "new")))
    local text, tone, why = ns.ExportUI.RowState(bad)
    check(text == "Can't go in" and tone == "threshold" and why == "Can't go in: it has no end time.",
        "can't go in: " .. tostring(text) .. " / " .. tostring(why))
    check(not why:find("deleted", 1, true), "no promise about keeping it (cleanup's byte cap may drop it)")
    local foot = plain(v.foot:GetText())
    check(foot:find("1 can't go in", 1, true), "the foot counts it: " .. foot)
    check(foot:find("2 groups gathered by your other characters", 1, true), "the foot counts the others: " .. foot)
    local text2 = ns.ExportUI.RowState(ns.Groups.Store().list[2])
    check(text2:find("^Gathered by "), "another character's: " .. tostring(text2))
    -- All chip: the row buttons of the ones that can't go are empty, off, with the why.
    v.chips.chips[4]:Fire("OnClick", "LeftButton")   -- All (after Archived, D-2338)
    v:Refresh()
    local seen = 0
    for _, item in ipairs(rows(v)) do
        if item.s == bad or item.s.c == other then
            local spec = ns.ExportUI.RowButton(item)
            if spec then
                seen = seen + 1
                check(spec.label == "" and spec.enabled == false and type(spec.why) == "string" and spec.why ~= "",
                    "button empty and off, with its why: '" .. tostring(spec.label) .. "' " .. tostring(spec.why))
            end
        end
    end
    check(seen == 3, "three buttons checked: " .. seen)
    -- Marks: none.
    check(ns.ExportUI.MarksSummary(bad) == "none", "marks: none")
    local cell = ns.ExportUI.MarksCell(bad)
    check(type(cell) == "string" and plain(cell) == "none" and cell:find(ns.Style.HEX.muted, 1, true), "the Marks cell: none, muted")
end

-- Step 1, Design's cases a-d (one and many).
scenarios.export_step1_notes = function()
    local ns = setup()
    local N = ns.ExportUI.NoteText
    local function is(text, tone, want, wantTone, label)
        check(text == want and tone == wantTone, label .. ": " .. tostring(text) .. " (" .. tostring(tone) .. ")")
    end
    local t, tn = N(0, 0, false, false)
    is(t, tn, "No closed groups or new chat since your last export.", "muted", "a: nothing")
    t, tn = N(3, 2, false, false)
    is(t, tn, "None ticked: only guild and event parties are ticked for you. Tick any other group that should go in.", "muted", "b: none ticked, no chat")
    t, tn = N(3, 2, true, false)
    is(t, tn, "No groups ticked: only the chat below goes in.", "muted", "b: none ticked, chat")
    t, tn = N(3, 2, false, true)
    is(t, tn, "No groups ticked: only the chat below goes in.", "muted", "b: none ticked, events")
    t, tn = N(3, 0, false, false)
    is(t, tn, "3 groups listed, none can go in yet. Point at a row's state to see why.", "threshold", "c: many")
    t, tn = N(1, 0, false, false)
    is(t, tn, "The 1 group listed can't go in yet. Point at its state to see why.", "threshold", "c: one")
    t, tn = N(1, 0, false, true)
    is(t, tn, "The 1 group listed can't go in yet; only guild events go in.", "muted", "c: one, events")
    t, tn = N(1, 0, true, false)
    is(t, tn, "The 1 group listed can't go in yet; only the chat below goes in.", "muted", "c: one, chat")
    t, tn = N(3, 0, false, true)
    is(t, tn, "None of the 3 groups can go in yet; only guild events go in.", "muted", "c: many, events")
    t, tn = N(3, 0, true, false)
    is(t, tn, "None of the 3 groups can go in yet; only the chat below goes in.", "muted", "c: many, chat")
    t, tn = N(0, 0, true, true)
    is(t, tn, "No groups: only the new chat below goes in.", "muted", "d: chat")
    t, tn = N(0, 0, false, true)
    is(t, tn, "No groups or chat: only guild events go in.", "muted", "d: events only")
    -- On the tab: c, one group that can't go in, no chat: build off with the threshold note.
    chat(ns, 0, 0)
    local bad = party(ns, 1)
    bad.start = nil
    local v = open(ns)
    check(v.build.enabled == false and plain(v.buildNote:GetText()) == "The 1 group listed can't go in yet. Point at its state to see why.",
        "on the tab: c, one: " .. plain(v.buildNote:GetText()))
    -- b on the tab: two that can go, none ticked, no chat.
    local a1, a2 = party(ns, 2), party(ns, 3)
    ns.ExportUI.state.off[a1], ns.ExportUI.state.off[a2] = true, true
    ns.ExportUI.state.ver = (ns.ExportUI.state.ver or 0) + 1
    v:Refresh()
    check(v.build.enabled == false and plain(v.buildNote:GetText()) == "None ticked: only guild and event parties are ticked for you. Tick any other group that should go in.",
        "on the tab: b: " .. plain(v.buildNote:GetText()))
    -- d on the tab: chat only, no groups of this character.
    ns.Groups.Store().list = {}
    ns.Data.Changed("groups")
    chat(ns, 5, 0)
    v:Refresh()
    check(v.build.enabled == true and plain(v.buildNote:GetText()) == "No groups: only the new chat below goes in.",
        "on the tab: d: " .. plain(v.buildNote:GetText()))
end

-- No groups at all while the name is unknown: the list waits, it never says
-- there is nothing to export.
scenarios.export_me_waits_empty_list = function()
    local ns = setup()
    chat(ns, 0, 0)
    local realMe = ns.Store.Me
    ns.Store.Me = function() return nil end
    local v = open(ns)
    local texts = {}
    for _, item in ipairs(v.list.all or {}) do texts[#texts + 1] = plain(item.text) end
    local all = table.concat(texts, " / ")
    check(all:find("Waiting for your character's name...", 1, true) and not all:find("No closed groups", 1, true),
        "the empty list waits: " .. all)
    ns.Store.Me = realMe
    ns.Data.Changed("me")
    for _ = 1, 10 do MOCK.Tick(0.25) end
    texts = {}
    for _, item in ipairs(v.list.all or {}) do texts[#texts + 1] = plain(item.text) end
    all = table.concat(texts, " / ")
    check(all:find("No closed groups to export.", 1, true), "once known, the usual empty text: " .. all)
end

-- A group that passes every check above it yet is no candidate (here: still
-- open, which the list never shows) reads "Can't go in" with the catch-all.
scenarios.export_cant_go_catch_all = function()
    local ns = setup()
    chat(ns, 0, 0)
    local s = party(ns, 1)
    local isOpen = ns.Groups.IsOpen
    ns.Groups.IsOpen = function(x) if x == s then return true end return isOpen(x) end
    local text, tone, why = ns.ExportUI.RowState(s)
    ns.Groups.IsOpen = isOpen
    check(text == "Can't go in" and tone == "threshold" and why == "Can't go in: the export can't read this group.",
        "catch-all: " .. tostring(text) .. " / " .. tostring(why))
end

-- The list draws its State and Marks cells: State a keyed tag ({ tag = , tone = },
-- what Style.List draws, searches and sorts), never an empty box; Marks "none"
-- as muted text. "?" while the name is unknown, then Not exported and Can't go in.
scenarios.export_cells_draw = function()
    local ns = setup()
    local Style = ns.Style
    chat(ns, 0, 0)
    local n1 = party(ns, 1)
    local bad = party(ns, 2)
    bad.stop, bad.last = nil, nil
    local function cells(v, want)
        local seen = {}
        for _, item in ipairs(rows(v)) do
            local c = item.cols[1]
            check(type(c) == "table" and type(c.tag) == "string" and c.tag ~= "" and type(c.tone) == "string",
                "State is a keyed tag: " .. tostring(type(c) == "table" and (c.tag or c[1]) or c))
            local text = Style.CellText(c)
            check(type(text) == "string" and text ~= "", "State reads as text: " .. tostring(text))
            seen[#seen + 1] = tostring(text)
            local m = Style.CellText(item.cols[2])
            check(type(m) == "string" and plain(m) ~= "", "Marks reads as text: " .. tostring(m))
        end
        local all = table.concat(seen, ", ")
        for _, w in ipairs(want) do check(all:find(w, 1, true), "a State cell reads " .. w .. ": " .. all) end
        return seen
    end
    local realMe = ns.Store.Me
    ns.Store.Me = function() return nil end
    local v = open(ns)
    local unknown = cells(v, { "?" })
    for _, item in ipairs(rows(v)) do
        check(item.cols[1].tone == "unknown" and Style.SortValue(item.cols[1]) == nil, "? is the unknown tag, sorted last")
    end
    check(#unknown == 2, "both listed while unknown: " .. #unknown)
    ns.Store.Me = realMe
    ns.Data.Changed("me")
    for _ = 1, 10 do MOCK.Tick(0.25) end
    v.chips.chips[4]:Fire("OnClick", "LeftButton")   -- All
    v:Refresh()
    cells(v, { "Guild party", "Can't go in" })
    -- Marks "none": muted text, not a tag; searched and sorted as "none".
    local m = ns.ExportUI.MarksCell(n1)
    check(type(m) == "string" and plain(m) == "none" and m:find(Style.HEX.muted, 1, true), "Marks none, muted text: " .. tostring(m))
    check(Style.SortValue(m) == "none", "Marks sorts as none: " .. tostring(Style.SortValue(m)))
    for _, item in ipairs(rows(v)) do
        if item.s == bad then check(Style.SortValue(item.cols[1]) == "can't go in", "State sorts by its label: " .. tostring(Style.SortValue(item.cols[1]))) end
    end
end

-- The column titles sit over their own cells (Start, Group, Length, Marks,
-- State); nothing titles the row buttons' room. A title row has no button,
-- so the list keeps that room empty on it.
scenarios.export_headers_over_cells = function()
    local ns = setup()
    chat(ns, 0, 0)
    party(ns, 1)
    local v = open(ns)
    local list = v.list
    local head = list.head
    check(head and head.cols, "the title row is drawn")
    local function x(f)
        local p = f and f._points and f._points[1]
        return p and p[1] == "RIGHT" and p[2] or nil
    end
    local function textRight(r)
        for _, p in ipairs(r.text._points or {}) do if p[1] == "RIGHT" then return p[2] end end
    end
    local row
    for _, r in ipairs(list.rows) do if r.item and r.item.s and r:IsShown() then row = r break end end
    check(row and row.rowButton and row.rowButton:IsShown(), "a row with its button")
    local rbRight = row.rowButton._points[1][2]   -- -6: the button's right edge
    local rbLeft = rbRight - (row.rowButton:GetWidth() or 0)
    local titles = { "State", "Marks", "Length" }
    for c = 1, 3 do
        local hx = x(head.cols[c])
        local cell = (c == 1) and row.colTags and row.colTags[1] or row.cols[c]
        local cx = x(cell)
        check(plain(head.cols[c]:GetText()) == titles[c], "title " .. c .. ": " .. plain(head.cols[c]:GetText()))
        check(hx ~= nil and hx == cx, titles[c] .. " over its cells: title at " .. tostring(hx) .. ", cells at " .. tostring(cx))
        check(hx <= rbLeft - 6, titles[c] .. " not over the row buttons: " .. tostring(hx) .. " vs button left " .. rbLeft)
    end
    check(textRight(head) == textRight(row), "Group over its text: " .. tostring(textRight(head)) .. " / " .. tostring(textRight(row)))
end
