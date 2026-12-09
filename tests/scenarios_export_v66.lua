-- Members › Export after Design's export-v66 rulings: another character's
-- State reads "Gathered by <name>" (no realm when it is yours; the full
-- Name-Realm stays in the tooltip), a State tag never draws past its column,
-- a group over 24 h shows it in its Length cell (threshold tag) and not in its
-- Group text, and the receipt's answer lines sit one per line with a gap.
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
    r.m = { G.PackMember({ key = "Buddy-Mockrealm", cls = "WARRIOR", lvl = 24, join = r.start, left = r.stop, secs = 3000 }),
        G.PackMember({ key = "Healy-Mockrealm", cls = "PRIEST", lvl = 25, join = r.start, left = r.stop, secs = 3000 }) }
    d.list[#d.list + 1] = r
    ns.Data.Changed("groups")
    return r
end
local function party(ns, i, c, len)
    local start = P0 - 100000 + i * 5000
    len = len or 3600
    return add(ns, { start = start, stop = start + len, last = start + len, c = c })
end

local function noChat(ns)
    local rec = { c = {}, h = {}, m = {} }
    ns.GuildChat = { Usage = function() return 0, 4 * 1048576, 0 end, Record = function() return rec end,
        Recording = function() return true end, Skipped = function() return { name = 0, empty = 0 } end,
        Exports = function() return {} end, ClearExported = function() return true end }
end

local function open(ns)
    slash("guild export")
    local v = ns.ExportUI.view
    if v then v:Refresh() end
    return v
end
local function chip(v, key)
    for _, b in ipairs(v.chips.chips) do if b.key == key then b:Fire("OnClick", "LeftButton") end end
    v:Refresh()
end
local function item(v, s)
    for _, it in ipairs(v.list.all or {}) do
        if it.build then it:build() it.build = nil end
        if it.s == s then return it end
    end
end
local function drawn(v, s)
    for _, r in ipairs(v.list.rows or {}) do
        if r:IsShown() and r.item and r.item.s == s then return r end
    end
end
local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function tipLines(ns, owner, s)
    local got
    local real = ns.Tooltip.Text
    ns.Tooltip.Text = function(_, lines) got = lines end
    local it = item(ns.ExportUI.view, s)
    it.tooltip(owner)
    ns.Tooltip.Text = real
    local out = {}
    for i, l in ipairs(got or {}) do out[i] = plain(l) end
    return table.concat(out, "\n")
end

-- (a) Gathered by: the bare name on your own realm, Name-Realm on another;
-- the tooltip keeps the full key.
scenarios.export_v66_gathered_bare_name = function()
    local ns = setup()
    noChat(ns)
    local home = ns.Store.CharId("Thalor-Mockrealm", true)
    local away = ns.Store.CharId("Vesk-Farrealm", true)
    local two = ns.Store.CharId("Anna Bell-Mockrealm", true)
    local a = party(ns, 1, home)
    local b = party(ns, 2, away)
    local c = party(ns, 3, two)
    local v = open(ns)
    chip(v, "all")
    local text, _, why = ns.ExportUI.RowState(a)
    check(text == "Gathered by Thalor", "own realm, bare name: " .. tostring(text))
    check(why == "Gathered by Thalor-Mockrealm: export it from that character.", "tooltip keeps Name-Realm: " .. tostring(why))
    text = ns.ExportUI.RowState(b)
    check(text == "Gathered by Vesk-Farrealm", "another realm keeps it: " .. tostring(text))
    text = ns.ExportUI.RowState(c)
    check(text == "Gathered by Anna", "first name only: " .. tostring(text))
    local tip = tipLines(ns, v, a)
    check(tip:find("Gathered by Thalor-Mockrealm: export it from that character.", 1, true), "row tooltip: " .. tip)
end

-- (a) A State tag wider than its column is cut inside the column, never over Marks.
scenarios.export_v66_state_tag_fits_column = function()
    local ns = setup()
    noChat(ns)
    MOCK.textWidth = function(fs) return #(fs._text or "") * 7 end
    local away = ns.Store.CharId("Bartholomewlongname-Averyveryfarawayrealm", true)
    local s = party(ns, 1, away)
    local v = open(ns)
    chip(v, "all")
    local r = drawn(v, s)
    check(r ~= nil, "the row is drawn")
    local tag = r and r.colTags and r.colTags[1]
    local w = v.list.colWidths[1]
    check(tag and tag:IsShown(), "State drawn as a tag")
    check(tag and tag:GetWidth() <= w, "the tag stays in its column: " .. tostring(tag and tag:GetWidth()) .. " > " .. tostring(w))
    check(tag and tag.cut == true, "the tag says it was cut")
    -- A short one is not cut.
    local mine = party(ns, 2)
    v:Refresh()
    local r2 = drawn(v, mine)
    local tag2 = r2 and r2.colTags and r2.colTags[1]
    check(tag2 and not tag2.cut, "a tag that fits is not cut")
    MOCK.textWidth = nil
end

-- (b) cut at 24 h: in the Length cell as a threshold tag, not in the Group text;
-- the tooltip keeps its line.
scenarios.export_v66_cut_in_length = function()
    local ns = setup()
    noChat(ns)
    local long = party(ns, 1, nil, 30 * 3600)
    local short = party(ns, 2)
    local v = open(ns)
    local it = item(v, long)
    check(it and not plain(it.text):find("cut at 24 h", 1, true), "Group text is plain: " .. tostring(it and plain(it.text)))
    local len = it and it.cols[3]
    check(type(len) == "table" and len.tag == "30 h 00" and len.tone == "threshold", "Length is a threshold tag: "
        .. tostring(type(len) == "table" and (len.tag .. "/" .. tostring(len.tone)) or len))
    local it2 = item(v, short)
    check(it2 and type(it2.cols[3]) == "string" and plain(it2.cols[3]) == "1 h 00", "a short group's Length is plain text: " .. tostring(it2 and it2.cols[3]))
    local tip = tipLines(ns, v, long)
    check(tip:find("Cut at 24 h: your guild's bot takes a day per group; the last 6 h 00 are left out.", 1, true), "tooltip line kept: " .. tip)
end

-- (c) Step 3's answer: one line each, a gap between the Groups and Chat lines,
-- the normal line spacing inside a wrapped one.
scenarios.export_v66_receipt_lines_spaced = function()
    local ns = setup()
    noChat(ns)
    local v = open(ns)
    local E = ns.Export
    E.CheckReceipt = function()
        return { ok = true, parts = "AC", marked = 0, chat = false, chatWhy = "order", export = { to = NOW - 7200, ids = { 1 } } }
    end
    v.code:SetText("1a2b-3c4d")
    v.check:Click()
    local rc = v.rcResult
    local text = plain(rc:GetText())
    check(text:find("Groups: already marked Exported. Nothing changed.", 1, true) and text:find("Chat: made before a newer receipt", 1, true),
        "both answer lines: " .. text)
    check(type(rc.lines) == "table" and #rc.lines >= 2 and rc.lines[1]:IsShown() and rc.lines[2]:IsShown(), "one font string per answer line")
    if type(rc.lines) == "table" and rc.lines[2] then
        local _, rel, _, _, dy = rc.lines[2]:GetPoint(1)
        check(rel == rc.lines[1] and type(dy) == "number" and dy <= -4, "a gap under the Groups line: " .. tostring(dy))
        check(rc.lines[1]._spacing ~= nil and rc.lines[1]._spacing >= 2, "normal line spacing: " .. tostring(rc.lines[1]._spacing))
        check(plain(rc.lines[2]:GetText()):find("^Chat:"), "the Chat line second: " .. plain(rc.lines[2]:GetText()))
    end
    -- One answer: one line shown, the rest hidden.
    E.CheckReceipt = function() return { ok = false, why = "nomatch" } end
    v.check:Click()
    check(rc.lines[1]:IsShown() and not (rc.lines[2] and rc.lines[2]:IsShown()), "one answer, one line")
end
