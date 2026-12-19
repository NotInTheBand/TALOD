-- TALOD - the Groups page: Now (the group you are in, live, with its
-- members, chat, loot and timeline) and History (every party and raid in one
-- list; a row opens that group in full, Back returns to the list).

local ADDON_NAME, ns = ...
local S = ns.Secret
local Style = ns.Style
local COLORS, HEX = Style.COLORS, Style.HEX
local Groups, Data = ns.Groups, ns.Data

local UI = {}
ns.GroupsUI = UI

local PAD = 12
local frame
local views = {}
-- view: now / history / session (one group of History, opened from its row).
-- chip: all / party / raid. mode / nowMode: members / chat / loot / timeline.
local state = { view = "now", chip = "all", mode = "members", nowMode = "members" }
-- Copy names: the part each group copies next (a list over Groups.NAMES_MAX comes in parts).
local namesPart = {}

local function Hex(c) return string.format("|cff%02x%02x%02x", (c[1] or 1) * 255, (c[2] or 1) * 255, (c[3] or 1) * 255) end
local function Muted(s) return HEX.muted .. s .. "|r" end
local function White(s) return HEX.white .. s .. "|r" end
local function Name(key, classFile) return Hex(ns.ClassColor(classFile)) .. Groups.Short(key) .. "|r" end

local function Dur(secs)
    secs = math.floor(secs or 0)
    if secs < 60 then return secs .. " s" end
    if secs < 3600 then return math.floor(secs / 60) .. " min" end
    return string.format("%d h %02d", math.floor(secs / 3600), math.floor(secs % 3600 / 60))
end

local function When(t) return t and date("%b %d %H:%M", t) or "?" end
local function Clock(t) return t and date("%H:%M", t) or "?" end

local ROLE = { TANK = "tank", HEALER = "healer", DAMAGER = "damage", MAINTANK = "main tank", MAINASSIST = "main assist" }
local LEAD = { [2] = "leader", [1] = "assist" }
local KIND = { party = "Party", raid = "Raid" }

local function Note(parent)
    local fs = Style.Text(parent, "GameFontDisable", "CENTER")
    fs:SetPoint("TOPLEFT", 20, -60)
    fs:SetPoint("RIGHT", -20, 0)
    return fs
end

local function Open(id)
    state.session = id
    UI.Show("session")
end

-- "Raid · Molten Core" etc.
local function Title(s)
    local kind = s.bg and "Battleground" or KIND[s.kind] or "?"
    local zones = Groups.Zones(s)
    return kind .. (zones[1] and (" · " .. zones[1][1]) or "")
end

-- What the game showed of a member, for tooltips.
local function MemberLines(m, s)
    local lines = { Name(m.key, m.cls) }
    local level = m.lvl and (m.lvl0 and m.lvl0 ~= m.lvl and (m.lvl0 .. " → " .. m.lvl) or tostring(m.lvl)) or "?"
    lines[#lines + 1] = "Level " .. level .. "  " .. (m.race or "") .. " " .. ns.ClassName(m.cls)
    if m.g then lines[#lines + 1] = HEX.gold .. "<" .. m.g .. ">|r" .. (m.gr and Muted("  " .. m.gr) or "") end
    local tags = {}
    if m.role then tags[#tags + 1] = ROLE[m.role] or m.role:lower() end
    if m.lead then tags[#tags + 1] = LEAD[m.lead] end
    if m.ml then tags[#tags + 1] = "master looter" end
    if m.sub then tags[#tags + 1] = "group " .. m.sub end
    if #tags > 0 then lines[#lines + 1] = table.concat(tags, ", ") end
    lines[#lines + 1] = "Grouped with you " .. White(Dur(m.secs)) .. Muted("  joined " .. Clock(m.join)
        .. (m.left and (", left " .. Clock(m.left)) or ""))
    lines[#lines + 1] = "Deaths seen " .. White(tostring(m.dead or 0)) .. "   offline " .. White(Dur(m.off or 0))
        .. "   AFK " .. White(Dur(m.afk or 0))
    lines[#lines + 1] = "Most health " .. (m.hp and White(ns.FormatNumber(m.hp)) or Style.TagText("", "unknown"))
        .. "   " .. (m.pw and (m.pw:sub(1, 1) .. m.pw:sub(2):lower()) or "Power") .. " "
        .. (m.pwm and White(ns.FormatNumber(m.pwm)) or Style.TagText("", "unknown"))
    if m.zone then lines[#lines + 1] = Muted("Last seen in " .. m.zone) end
    local others = Groups.With(m.key)
    if #others > 1 then lines[#lines + 1] = Muted("In " .. #others .. " of your groups") end
    local audit = ns.Audit and ns.Audit.Record(m.key)
    if audit and ns.AuditUI then
        lines[#lines + 1] = "Audit: " .. ns.AuditUI.Badge(ns.Audit.FlagsOf(m.key)) .. Muted("  (click: open the ledger)")
    end
    return lines
end

local function OpenAudit(key)
    if not (ns.Audit and ns.AuditUI and ns.Audit.Record(key)) then return false end
    ns.Audit.selected = key
    ns.AuditUI.Show("ledger")
    return true
end

---------------------------------------------------------------------------
-- One group's members, chat, loot or timeline (Now and History share it)
---------------------------------------------------------------------------
local MODES = { { key = "members", label = "Members" }, { key = "chat", label = "Chat" }, { key = "loot", label = "Loot" },
    { key = "timeline", label = "Timeline" } }
local COLUMNS = {
    members = { name = "Member", label = "Level", "Together", "Deaths", "Offline" },
    chat = { name = "Line", label = "Time" },
    loot = { name = "Item", label = "Time" },
    timeline = { name = "What happened", label = "Time" },
}

local function MemberRow(m, s)
    local tags = {}
    if m.lead then tags[#tags + 1] = LEAD[m.lead] end
    if m.role then tags[#tags + 1] = ROLE[m.role] or m.role:lower() end
    if m.sub then tags[#tags + 1] = "g" .. m.sub end
    return {
        key = m.key,
        label = m.lvl and (m.lvl0 and m.lvl0 ~= m.lvl and (m.lvl0 .. "→" .. m.lvl) or tostring(m.lvl)) or "?",
        text = Name(m.key, m.cls) .. (m.g and (HEX.gold .. "  <" .. m.g .. ">|r") or "") .. (#tags > 0 and Muted("  " .. table.concat(tags, ", ")) or ""),
        sort = { [1] = m.secs or 0, [2] = m.dead or 0, [3] = m.off or 0 },
        cols = { Dur(m.secs), (m.dead or 0) > 0 and (HEX.bad .. m.dead .. "|r") or Muted("0"), (m.off or 0) > 0 and Dur(m.off) or Muted("-") },
        tooltip = function(owner) ns.Tooltip.Text(owner, MemberLines(m, s)) end,
    }
end

local EVENT_TEXT = {
    join = "joined", back = "came back", left = "left", died = "died", raid = "the party became a raid", zone = "you went to",
}

-- A list that follows a mode switch: its columns change with the mode.
local function ModeList(holder)
    local list = Style.List(holder, { labelWidth = 52, colWidths = { 60, 46, 56 }, search = true, hint = "Search...",
        columns = COLUMNS.members,
        onClick = function(item) if item.key then OpenAudit(item.key) end end,
        -- Loot rows: the Loot page's item menu (Where from?) when it is loaded.
        menu = function(item, row) return item.link and ns.Utils.LootMenu(row, item.link) or nil end })
    local shown = "members"
    function list:Fill(name, s, mode)
        if shown ~= mode then
            shown = mode
            self:SetColumns(COLUMNS[mode])
        end
        local open = Groups.IsOpen(s)
        Data.List(self, {
            name = name, sources = { "groups" }, key = { s.id, mode }, maxAge = open and 5 or 300,
            empty = mode == "chat" and "No group chat." or mode == "loot" and "No loot seen." or "Nothing yet.",
            build = function(add, raw)
                if mode == "members" then
                    for _, m in ipairs(Groups.Members(s)) do raw(MemberRow(m, s)) end
                elseif mode == "chat" then
                    local chat = Groups.Chat(s)
                    for i = #chat, 1, -1 do
                        local c = chat[i]
                        add(c, { time = c[1], search = Groups.Short(c[2]) .. " " .. tostring(c[4]) })
                    end
                elseif mode == "loot" then
                    local loot = Groups.Loot(s)
                    for i = #loot, 1, -1 do
                        local l = loot[i]
                        add(l, { time = l[1], search = Groups.Short(l[2]) .. " " .. tostring(l[3]) })
                    end
                else
                    local ev = Groups.Events(s)
                    for i = #ev, 1, -1 do
                        local e = ev[i]
                        add(e, { time = e[1], search = tostring(e[2]) .. " " .. (e[3] and Groups.Short(e[3]) or "") })
                    end
                end
            end,
            row = function(x)
                if mode == "timeline" then
                    local kind, who = x[2], x[3]
                    local text
                    if kind == "zone" then text = "You went to " .. White(tostring(who))
                    elseif kind == "raid" then text = HEX.gold .. "The party became a raid|r"
                    else
                        text = (who and Groups.Short(who) or "?") .. " " .. (kind == "died" and (HEX.bad .. "died|r") or (EVENT_TEXT[kind] or tostring(kind)))
                    end
                    return { label = Clock(x[1]), sort = { label = x[1] }, text = text }
                end
                if mode == "chat" then
                    local ch = x[3]
                    local color = (ch == "w" and HEX.bad) or ((ch == "r" or ch == "R") and HEX.gold) or HEX.white
                    return { label = Clock(x[1]), sort = { label = x[1] },
                        text = Muted("[" .. (Groups.CHANNEL_NAMES[ch] or ch) .. "] ") .. Groups.Short(x[2]) .. ": " .. color .. tostring(x[4]) .. "|r",
                        tooltip = function(owner) ns.Tooltip.Text(owner, { Groups.Short(x[2]) .. Muted("  " .. When(x[1])), tostring(x[4]) }) end }
                end
                return { label = Clock(x[1]), sort = { label = x[1] },
                    text = Groups.Short(x[2]) .. ": " .. tostring(x[3]) .. ((x[4] or 1) > 1 and Muted(" x" .. x[4]) or ""),
                    link = x[3],
                    tooltip = function(owner) ns.Tooltip.Item(owner, x[3]) end }
            end,
        })
    end
    return list
end

-- The mode switch at the right of a card's header.
local function ModeSwitch(card, onSelect)
    local v = Style.Views(card, MODES, onSelect)
    v:SetPoint("TOPRIGHT", -6, -math.floor((Style.M.cardHeader - 20) / 2))
    -- Ledger: title and sub share the header line; classic: two lines.
    if not Style.IsLedger() then card.title:SetPoint("RIGHT", v, "LEFT", -8, 0) end
    card.sub:SetPoint("RIGHT", v, "LEFT", -8, 0)
    return v
end

---------------------------------------------------------------------------
-- Now: the group you are in, read live
---------------------------------------------------------------------------
local function BuildNow(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.card = Style.Card(v, "Your group now")
    v.card:SetAllPoints()
    v.modes = ModeSwitch(v.card, function(key) state.nowMode = key UI.Refresh() end)
    v.where = Style.Text(v.card.content, "GameFontHighlightSmall")
    v.where:SetPoint("TOPLEFT", 6, -6)
    v.where:SetPoint("RIGHT", -6, 0)
    local holder = CreateFrame("Frame", nil, v.card.content)
    holder:SetPoint("TOPLEFT", 0, -22)
    holder:SetPoint("BOTTOMRIGHT")
    v.list = Style.List(holder, { colWidths = { 60, 64, 50 }, search = true, hint = "Search names, guilds, classes...",
        columns = { name = "Member", "Health", "Together", "Deaths" },
        onClick = function(item) if item.key then OpenAudit(item.key) end end })
    local other = CreateFrame("Frame", nil, v.card.content)
    other:SetPoint("TOPLEFT", 0, -22)
    other:SetPoint("BOTTOMRIGHT")
    v.other = other
    v.modeList = ModeList(other)
    v.note = Note(v.card.content)
    local vitals = {}

    function v:Footer()
        return state.nowMode == "members" and "Health is read live; ? when the game hides it. Deaths: seen alive, then dead, while grouped."
            or "This group's record so far. History keeps it once the group ends."
    end

    function v:Refresh()
        local s = Groups.Current()
        local live = state.nowMode == "members"
        self.modes:Select(state.nowMode)
        self.modes:SetShown(s ~= nil)
        self.list:SetShown(s ~= nil and live)
        self.other:SetShown(s ~= nil and not live)
        self.where:SetShown(s ~= nil)
        self.note:SetShown(s == nil)
        if not s then
            self.card.title:SetText("Your group now")
            self.card.sub:SetText("")
            self.note:SetText(ns.DB().groupsLog and "You are not in a group. History lists the groups you were in."
                or "Group records are off (settings, Groups).")
            return
        end
        self.card.title:SetText(Title(s) .. (Groups.IsEvent(s) and (HEX.accent .. "  event|r") or ""))
        self.card.sub:SetText(Muted(Groups.MemberCount(s) .. " players · " .. Dur(Groups.Duration(s))))
        self.where:SetText(Muted("Now in ") .. White(s.zone or "?") .. Muted("  ·  since " .. When(s.start)
            .. (s.leader and ("  ·  led by " .. Groups.Short(s.leader)) or "") .. "  ·  " .. #(s.chat or {}) .. " chat lines  ·  "
            .. (s.deaths or 0) .. " deaths"))
        if not live then
            self.modeList:Fill("groups:now", s, state.nowMode)
            return
        end
        local rows = {}
        for _, m in ipairs(Groups.Members(s)) do
            if not m.left then
                local unit = Groups.UnitOf(m.key)
                local hp, hpMax, dead, off, afk
                if unit then
                    ns.ReadVitals(unit, vitals)
                    hp, hpMax = vitals.hp, vitals.hpMax
                    dead = S.Call(UnitIsDeadOrGhost, unit)
                    off = S.Call(UnitIsConnected, unit) == false
                    afk = UnitIsAFK and S.Call(UnitIsAFK, unit) == true
                end
                local tags = {}
                if off then tags[#tags + 1] = HEX.muted .. "offline|r"
                elseif dead == true then tags[#tags + 1] = HEX.bad .. "dead|r" end
                if afk then tags[#tags + 1] = HEX.gold .. "AFK|r" end
                if m.lead then tags[#tags + 1] = Muted(LEAD[m.lead]) end
                if m.role then tags[#tags + 1] = Muted(ROLE[m.role] or m.role:lower()) end
                if m.sub then tags[#tags + 1] = Muted("g" .. m.sub) end
                local pct = (hp and hpMax) and math.floor(hp / hpMax * 100 + 0.5) or nil
                local m2 = m
                rows[#rows + 1] = {
                    key = m.key,
                    search = Groups.Short(m.key) .. " " .. (m.g or "") .. " " .. ns.ClassName(m.cls),
                    text = Name(m.key, m.cls) .. Muted("  " .. tostring(m.lvl or "?")) .. (#tags > 0 and ("  " .. table.concat(tags, " ")) or ""),
                    bar = (hp and hpMax) and { hp, hpMax } or nil,
                    -- Health the game hides is unknown, never a number.
                    cols = { pct and ((pct < 35 and HEX.bad or HEX.white) .. pct .. "%|r") or ns.UNKNOWN, Muted(Dur(m.secs)),
                        (m.dead or 0) > 0 and (HEX.bad .. m.dead .. "|r") or Muted("0") },
                    tooltip = function(owner) ns.Tooltip.Text(owner, MemberLines(m2, s)) end,
                }
            end
        end
        if #rows == 0 then rows[1] = { text = Muted("Reading the group...") } end
        self.list:SetItems(rows)
    end
    return v
end

---------------------------------------------------------------------------
-- History: every party and raid, one list
---------------------------------------------------------------------------
local CHIPS = { { key = "all", label = "All" }, { key = "party", label = "Parties" }, { key = "raid", label = "Raids" } }
local EMPTY = { all = "No groups yet.", party = "No parties yet.", raid = "No raids yet." }

local function BuildHistory(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.chips = Style.Chips(v, CHIPS, function(key)
        state.chip = key
        UI.Refresh()
    end)
    v.chips:SetPoint("TOPLEFT", 0, 0)
    v.card = Style.Card(v, "Groups")
    v.card:SetPoint("TOPLEFT", 0, -28)
    v.card:SetPoint("BOTTOMRIGHT")
    v.card.sub:SetText("Newest first. Search a name to find who you played with.")
    v.list = Style.List(v.card.content, { labelWidth = 84, colWidths = { 60, 48, 48 }, search = true, time = true,
        hint = "Search players, zones...",
        columns = { name = "Group", label = "Started", "Length", "Players", "Chat" },
        onClick = function(item) if item.id then Open(item.id) end end })

    -- Archived records (End of day's Tidy up, D-2338) are left out and counted here.
    function v:Footer()
        local n = 0
        for _, s in ipairs(Groups.Sessions()) do
            if Groups.IsArchived(s) then n = n + 1 end
        end
        return "Click a group: its members, chat, loot and timeline."
            .. (n > 0 and ("  ·  " .. n .. " archived on End of day") or "")
    end

    function v:Refresh()
        self.chips:Select(state.chip)
        local chip = state.chip
        local data = Data.List(self.list, {
            name = "groups:history", sources = { "groups" }, key = { chip }, maxAge = 30, empty = EMPTY[chip],
            build = function(add)
                local counts = { all = 0, party = 0, raid = 0 }
                -- Archived records are counted in the footer and shown on End of day's Archived.
                for _, s in ipairs(Groups.Sessions()) do
                    if not Groups.IsArchived(s) then
                        counts.all = counts.all + 1
                        if counts[s.kind] then counts[s.kind] = counts[s.kind] + 1 end
                        if chip == "all" or s.kind == chip then
                            add(s, { id = s.id, time = s.start, search = Groups.SearchText(s) })
                        end
                    end
                end
                return counts
            end,
            row = function(s)
                local members = Groups.Members(s)
                local names = {}
                for i = 1, math.min(4, #members) do names[i] = Name(members[i].key, members[i].cls) end
                local more = #members - #names
                local open = Groups.IsOpen(s)
                return {
                    id = s.id,
                    label = When(s.start), sort = { label = s.start },
                    text = (open and (HEX.good .. "now|r  ") or "") .. (Groups.IsEvent(s) and (HEX.accent .. "event|r  ") or "")
                        .. Muted(Title(s) .. "  ") .. table.concat(names, ", ")
                        .. (more > 0 and Muted("  +" .. more) or ""),
                    accent = open and COLORS.accent or nil,
                    cols = { Dur(Groups.Duration(s)), tostring(Groups.MemberCount(s)), tostring(#(s.chat or {})) },
                    tooltip = function(owner)
                        local lines = { Title(s), When(s.start) .. " to " .. (open and "now" or When(s.stop)) .. Muted("  (" .. Dur(Groups.Duration(s)) .. ")") }
                        if s.c then lines[#lines + 1] = Muted("Your character: " .. tostring(ns.Store.CharName(s.c) or "?")) end
                        if s.leader then lines[#lines + 1] = "Led by " .. Groups.Short(s.leader) end
                        local zones = {}
                        for _, z in ipairs(Groups.Zones(s)) do zones[#zones + 1] = z[1] .. Muted(" " .. Dur(z[2])) end
                        if #zones > 0 then lines[#lines + 1] = "Where: " .. table.concat(zones, ", ") end
                        lines[#lines + 1] = (s.deaths or 0) .. " deaths seen · " .. #(s.loot or {}) .. " items looted"
                        lines[#lines + 1] = Muted("Click: open this group.")
                        ns.Tooltip.Text(owner, lines)
                    end,
                }
            end,
        })
        for _, c in ipairs(CHIPS) do self.chips:SetCount(c.key, data[c.key]) end
        self.card.title:SetText((chip == "raid" and "Raids" or chip == "party" and "Parties" or "Parties and raids")
            .. "  " .. Muted(tostring(data[chip] or 0)))
    end
    return v
end

---------------------------------------------------------------------------
-- Officers: marks, notes and the bench of one closed group (the export
-- carries them). Everyone else sees the plain member list.
---------------------------------------------------------------------------
local NOTE_MAX = 80
local MARK_BUTTONS = { { "BENCH", 44 }, { "LATE", 58 }, { "EARLY", 64 } }
local MARK_WORD = { BENCH = "benched", LATE = "late", EARLY = "early" }
-- Columns left of the toggles: title, width.
local MARK_COLS = { { "Name", 128 }, { "Class", 60 }, { "Lvl", 26 }, { "Rank", 70 }, { "Joined", 40 }, { "Left", 40 }, { "Time", 46 } }
local MROW = 24

local function Officer()
    return ns.Guild ~= nil and ns.Guild.Mine() ~= nil and ns.GuildActivity ~= nil and ns.GuildActivity.IAmOfficer() and true or false
end

local function HasMark(marks, token) return (("," .. marks .. ","):find("," .. token .. ",", 1, true)) ~= nil end

-- Counts for the summary line.
local function MarkCounts(s)
    local bench, late, early = #Groups.Bench(s), 0, 0
    for _, m in ipairs(Groups.Members(s)) do
        local marks = Groups.Marks(s, m.key)
        if HasMark(marks, "BENCH") then bench = bench + 1 end
        if HasMark(marks, "LATE") then late = late + 1 end
        if HasMark(marks, "EARLY") then early = early + 1 end
    end
    return bench, late, early
end

-- Letters, not bytes: the field's limit counts letters (accents are two bytes).
local function Letters(s) return select(2, s:gsub("[^\128-\191]", "")) end
-- A pasted or typed text past the limit is cut at a whole letter.
local function CutLetters(s, n)
    local count, i = 0, 1
    while i <= #s do
        local c = s:byte(i)
        local size = c >= 240 and 4 or c >= 224 and 3 or c >= 192 and 2 or 1
        count = count + 1
        if count > n then return s:sub(1, i - 1) end
        i = i + size
    end
    return s
end
UI.CutLetters = CutLetters

local function NoteCounter(fs, n)
    local tone = n >= NOTE_MAX and "danger" or n >= 70 and "threshold" or "muted"
    fs:SetText(Style.ToneHex(tone) .. n .. "/" .. NOTE_MAX .. "|r")
end

-- The note field: one line, 80 letters, saved on Enter or leaving it. A
-- redraw never overwrites the field while the officer types in it.
local function NoteBox(parent, onSave)
    local box = Style.SearchBox(parent, function() end, "add a note")
    if box.SetMaxLetters then box:SetMaxLetters(NOTE_MAX) end
    box.count = Style.Text(parent, "GameFontDisableSmall", "RIGHT")
    box.count:SetWidth(40)
    box:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        self.hint:SetShown(text == "")
        self.clear:SetShown(text ~= "")
        local n = Letters(text)
        NoteCounter(self.count, n)
        self.count:SetShown(self:HasFocus() or n >= 70)
    end)
    box:HookScript("OnEditFocusGained", function(self) self.count:Show() end)
    box:HookScript("OnEditFocusLost", function(self)
        if self.filling then return end
        local text = CutLetters((self:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", ""), NOTE_MAX)
        if text ~= self.saved then
            self.saved = text
            onSave(self, text)
        end
        local n = Letters(text)
        NoteCounter(self.count, n)
        self.count:SetShown(n >= 70)
    end)
    box:HookScript("OnEnter", function(self)
        ns.Tooltip.Text(self, { "Note", "One line, up to " .. NOTE_MAX .. " letters. Saved on Enter or when you leave the field.",
            Muted("^ and | become spaces when exported.") })
    end)
    box:HookScript("OnLeave", function() ns.Tooltip.Hide() end)
    function box:Put(text)
        text = text or ""
        if self:HasFocus() then return end
        self.saved = text
        if (self:GetText() or "") ~= text then
            self.filling = true
            self:SetText(text)
            self.filling = nil
        end
        local n = Letters(text)
        NoteCounter(self.count, n)
        self.count:SetShown(n >= 70)
    end
    return box
end

-- One toggle's look and tooltip for a member.
local function MarkTip(token, m, s, on, auto)
    local lines = {}
    local start, stop = s.start, s.stop or s.last
    local window = math.floor(Groups.MARK_WINDOW / 60)
    if token == "LATE" and type(m.join) ~= "number" then
        lines = { "Late", "Join time unknown: not filled in.", Muted(on and "Click: not late" or "Click: mark late") }
    elseif token == "EARLY" and type(m.left) ~= "number" and m.left ~= nil then
        lines = { "Left early", "Leave time unknown: not filled in.", Muted(on and "Click: not early" or "Click: mark left early") }
    elseif auto and token == "LATE" then
        lines = { "Late (filled in)", "Joined " .. Clock(m.join) .. ", " .. math.floor((m.join - start) / 60) .. " min after the start.",
            "More than " .. window .. " min after the start counts as late. You can change it.", Muted("Click: not late") }
    elseif auto and token == "EARLY" then
        lines = { "Left early (filled in)", "Left " .. Clock(m.left) .. ", " .. math.floor((stop - m.left) / 60) .. " min before the end.",
            "More than " .. window .. " min before the end counts as early. You can change it.", Muted("Click: not early") }
    else
        local word = MARK_WORD[token]
        lines = { token:sub(1, 1) .. token:sub(2):lower(), on and ("Marked " .. word .. " by you.") or ("Not " .. word .. "."),
            Muted(on and ("Click: not " .. word) or ("Click: mark " .. word)) }
    end
    return lines
end

local function MakeMarkRow(panel, i)
    local r = CreateFrame("Frame", nil, panel.rows)
    r:SetHeight(MROW)
    r.cells = {}
    local x = 4
    for c, col in ipairs(MARK_COLS) do
        local fs = Style.Text(r, "GameFontHighlightSmall")
        fs:SetPoint("LEFT", x, 0)
        fs:SetWidth(col[2])
        r.cells[c] = fs
        x = x + col[2] + 6
    end
    r.toggles = {}
    for t, def in ipairs(MARK_BUTTONS) do
        local token = def[1]
        local b = Style.Button(r, token, def[2], function()
            if r.member and panel.s then
                Groups.ToggleMark(panel.s, r.member.key, token)
                UI.Refresh()
            end
        end, function() return r.tips and r.tips[token] or nil end, { small = true, title = "" })
        b:SetPoint("LEFT", x, 0)
        x = x + def[2] + 4
        r.toggles[token] = b
    end
    r.note = NoteBox(r, function(_, text)
        if r.member and panel.s then Groups.SetNote(panel.s, r.member.key, text) end
    end)
    r.note:SetPoint("LEFT", x + 2, 0)
    r.note:SetPoint("RIGHT", -44, 0)
    r.note.count:SetPoint("RIGHT", -2, 0)
    return r
end

local function FillMarkRow(r, m, s)
    r.member = m
    local start, stop = s.start, s.stop or s.last
    local auto = Groups.AutoMarks(s, m.key)
    local marks = Groups.Marks(s, m.key)
    local lateAuto, earlyAuto = HasMark(auto, "LATE"), HasMark(auto, "EARLY")
    r.cells[1]:SetText(Name(m.key, m.cls))
    r.cells[2]:SetText(Muted(ns.ClassName(m.cls) or "?"))
    r.cells[3]:SetText(m.lvl and tostring(m.lvl) or ns.UNKNOWN)
    r.cells[4]:SetText(m.gr and Muted(m.gr) or Muted("-"))
    -- The time that filled a mark in is in the threshold tone.
    local joined = type(m.join) == "number" and Clock(m.join) or ns.UNKNOWN
    if lateAuto then joined = Style.ToneHex("threshold") .. joined .. "|r" end
    r.cells[5]:SetText(joined)
    local left = type(m.left) == "number" and Clock(m.left) or (m.left == nil and Muted(Clock(stop)) or ns.UNKNOWN)
    if earlyAuto then left = Style.ToneHex("threshold") .. left .. "|r" end
    r.cells[6]:SetText(left)
    r.cells[7]:SetText(m.secs and Dur(m.secs) or ns.UNKNOWN)
    r.tips = {}
    for _, def in ipairs(MARK_BUTTONS) do
        local token = def[1]
        local b = r.toggles[token]
        local on = HasMark(marks, token)
        local isAuto = (token == "LATE" and lateAuto) or (token == "EARLY" and earlyAuto)
        local label = token
        if token == "LATE" and type(m.join) ~= "number" then label = "LATE ?"
        elseif on and isAuto then label = token .. " auto" end
        b:SetLabel(label)
        b:SetOn(on)
        r.tips[token] = MarkTip(token, m, s, on, isAuto and on)
    end
    r.note:Put(Groups.Note(s, m.key))
end

-- The bench card: benched players with their notes, and Add.
local function BuildBench(panel)
    local card = Style.Card(panel, "Benched, not in the group")
    card:SetPoint("BOTTOMLEFT", 0, 0)
    card:SetPoint("BOTTOMRIGHT", 0, 0)
    card:SetHeight(128)
    card.sub:SetText(Muted("From your roster, or type a name."))
    local c = card.content
    local listHolder = CreateFrame("Frame", nil, c)
    listHolder:SetPoint("TOPLEFT", 0, 0)
    listHolder:SetPoint("BOTTOMLEFT", 0, 0)
    listHolder:SetPoint("RIGHT", c, "CENTER", 30, 0)
    card.list = Style.List(listHolder, { colWidths = { 150 }, rowButtonWidth = 24,
        itemKey = function(item) return item.key end,
        menu = function(item)
            if not item.key then return nil end
            return { title = Groups.Short(item.key), sub = "Benched, not in the group",
                items = { { label = "Remove from the bench", tone = "bad", pick = function()
                    if panel.s then Groups.RemoveBench(panel.s, item.key) UI.Refresh() end
                end } } }
        end,
        rowButton = function(item)
            if not item.key then return nil end
            return { label = "×", width = 24, tooltip = "Remove " .. Groups.Short(item.key) .. " from the bench.",
                onClick = function() if panel.s then Groups.RemoveBench(panel.s, item.key) UI.Refresh() end end }
        end })

    local right = CreateFrame("Frame", nil, c)
    right:SetPoint("TOPLEFT", listHolder, "TOPRIGHT", 10, 0)
    right:SetPoint("BOTTOMRIGHT", -4, 0)
    card.name = Style.SearchBox(right, function(text) card:Suggest(text) end, "Name or Name-Realm")
    card.name:SetPoint("TOPLEFT", 0, -2)
    card.name:SetPoint("RIGHT", right, "CENTER", -2, 0)
    if card.name.SetMaxLetters then card.name:SetMaxLetters(60) end
    card.note = Style.SearchBox(right, function() end, "note (optional)")
    card.note:SetPoint("TOPLEFT", right, "TOP", 2, -2)
    card.note:SetPoint("RIGHT", -58, 0)
    if card.note.SetMaxLetters then card.note:SetMaxLetters(NOTE_MAX) end
    card.result = Style.Text(right, "GameFontHighlightSmall")
    card.result:SetPoint("BOTTOMLEFT", 0, 2)
    card.result:SetPoint("RIGHT", 0, 0)

    local function Add(full)
        card.result:SetText("")
        local text = full or ((card.name:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", ""))
        if text == "" then return end
        local key = full or (ns.Guild and ns.Guild.FullName(text))
        local name = key and ns.Export and ns.Export.SplitKey(key)
        if not (name and ns.Export.NameOk(name)) then
            card.result:SetText(Style.TagText("Not a player name", "danger") .. Muted("  nothing added."))
            return
        end
        local note = CutLetters((card.note:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", ""), NOTE_MAX)
        if panel.s and Groups.AddBench(panel.s, key, note ~= "" and note or nil) then
            card.name:SetText("")
            card.note:SetText("")
            card.name:ClearFocus()
            card.note:ClearFocus()
            card.result:SetText(Muted(Groups.Short(key) .. " added to the bench."))
        else
            card.result:SetText(Muted(Groups.Short(key) .. " is on the bench already."))
        end
        UI.Refresh()
    end
    card.add = Style.Button(right, "Add", 52, function() Add() end, "Adds the typed name as it is.", { small = true })
    card.add:SetPoint("TOPRIGHT", 0, -4)
    card.name:SetScript("OnEnterPressed", function(self) self:ClearFocus() Add() end)
    card.note:SetScript("OnEnterPressed", function(self) self:ClearFocus() Add() end)

    -- Up to three roster names that start with what was typed.
    card.picks = {}
    for i = 1, 3 do
        local b = Style.Button(right, "", 150, function(self) if self.full then Add(self.full) end end,
            "Adds this member of your roster.", { small = true })
        b:SetPoint("TOPLEFT", 0, -28 - (i - 1) * 20)
        b:SetPoint("RIGHT", 0, 0)
        b:Hide()
        card.picks[i] = b
    end
    function card:Suggest(text)
        text = (text or ""):lower()
        local n = 0
        if #text >= 2 and ns.Guild and ns.Guild.Roster then
            for _, x in ipairs(ns.Guild.Roster()) do
                if x.full:lower():sub(1, #text) == text then
                    n = n + 1
                    local b = self.picks[n]
                    b.full = x.full
                    b:SetLabel(Groups.Short(x.full) .. Muted("  " .. tostring(ns.Guild.RankName(x.m.rank or 0) or "?")
                        .. " · " .. tostring(x.m.level or "?")))
                    b:Show()
                    if n == 3 then break end
                end
            end
        end
        for i = n + 1, 3 do self.picks[i]:Hide() end
    end

    function card:Fill(s)
        local rows = {}
        for _, key in ipairs(Groups.Bench(s)) do
            local note = Groups.Note(s, key)
            rows[#rows + 1] = { key = key, text = Groups.Short(key),
                cols = { note ~= "" and Muted(note) or Muted("no note") },
                tooltip = function(owner)
                    ns.Tooltip.Text(owner, { Groups.Short(key), "Benched, not in the group" .. (note ~= "" and (": " .. note) or "."),
                        Muted("Right-click: remove.") })
                end }
        end
        if #rows == 0 then rows[1] = { text = Muted("Nobody benched.") } end
        self.list:SetItems(rows)
    end
    return card
end

local function BuildMarks(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints()
    p.summary = Style.Text(p, "GameFontHighlightSmall")
    p.summary:SetPoint("TOPLEFT", 6, -4)
    p.summary:SetPoint("RIGHT", -6, 0)
    p.head = CreateFrame("Frame", nil, p)
    p.head:SetPoint("TOPLEFT", 0, -22)
    p.head:SetPoint("RIGHT", 0, 0)
    p.head:SetHeight(18)
    local x = 4
    for _, col in ipairs(MARK_COLS) do
        local fs = Style.Text(p.head, "GameFontDisableSmall")
        fs:SetPoint("LEFT", x, 0)
        fs:SetText(col[1])
        x = x + col[2] + 6
    end
    local mk = Style.Text(p.head, "GameFontDisableSmall")
    mk:SetPoint("LEFT", x, 0)
    mk:SetText("Marks")
    local nt = Style.Text(p.head, "GameFontDisableSmall")
    nt:SetPoint("LEFT", x + 44 + 58 + 64 + 14, 0)
    nt:SetText("Note")
    p.bench = BuildBench(p)
    p.rows = CreateFrame("Frame", nil, p)
    p.rows:SetPoint("TOPLEFT", p.head, "BOTTOMLEFT", 0, -2)
    p.rows:SetPoint("RIGHT", 0, 0)
    p.rows:SetPoint("BOTTOM", p.bench, "TOP", 0, 22)
    p.more = Style.Text(p, "GameFontDisableSmall")
    p.more:SetPoint("TOPLEFT", p.rows, "BOTTOMLEFT", 6, -4)
    p.pool, p.offset = {}, 0
    p:EnableMouseWheel(true)
    p:SetScript("OnMouseWheel", function(self, delta)
        self.offset = math.max(0, self.offset - delta * 3)
        self:Draw()
    end)

    function p:Draw()
        local s = self.s
        if not s then return end
        local members = self.members or {}
        local fit = math.max(1, math.floor(((self.rows:GetHeight() or 0) > 0 and self.rows:GetHeight() or MROW * 8) / MROW))
        self.offset = math.max(0, math.min(self.offset, #members - fit))
        for i = 1, fit do
            local m = members[self.offset + i]
            local r = self.pool[i]
            if m and not r then
                r = MakeMarkRow(self, i)
                r:SetPoint("TOPLEFT", 0, -(i - 1) * MROW)
                r:SetPoint("RIGHT", 0, 0)
                self.pool[i] = r
            end
            if r then
                r:SetShown(m ~= nil)
                if m then FillMarkRow(r, m, s) end
            end
        end
        for i = fit + 1, #self.pool do self.pool[i]:Hide() end
        local below = #members - self.offset - fit
        self.more:SetText(below > 0 and ("… " .. below .. " more (scroll)") or "")
    end

    function p:Fill(s)
        if self.s ~= s then self.offset = 0 end
        self.s = s
        self.members = Groups.Members(s)
        local bench, late, early = MarkCounts(s)
        self.summary:SetText("Marks: " .. White(bench .. " bench · " .. late .. " late · " .. early .. " early")
            .. Muted(" · late and early filled in from join and leave times"))
        self:Draw()
        self.bench:Fill(s)
    end
    return p
end
UI.BuildMarks = BuildMarks

-- The group's state for the export: text, tone, receipt or nil.
local function ExportState(s)
    if Groups.IsArchived(s) then return "Archived", "muted" end
    if Groups.ChangedAfterExport(s) then return "Changed after export", "threshold" end
    if Groups.IsSubmitted(s) then
        return "Exported", "good", ns.ExportUI and ns.ExportUI.ReceiptOf and ns.ExportUI.ReceiptOf(s) or nil
    end
    if ns.ExportUI and ns.ExportUI.state and ns.ExportUI.state.again[s] then return "In the next export", "accent" end
    return "Not exported", "muted"
end
UI.ExportState = ExportState

---------------------------------------------------------------------------
-- One group of History, in full, with Back
---------------------------------------------------------------------------
local function BuildSession(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.back = Style.Button(v, "< Back", 70, function() UI.Show("history") end, "Back to the list of groups.", { small = true })
    v.back:SetPoint("TOPLEFT", 0, 0)
    v.top = Style.Card(v, "")
    v.top:SetPoint("TOPLEFT", 0, -26)
    v.top:SetPoint("TOPRIGHT", 0, -26)
    v.top:SetHeight(104)
    v.summary = Style.Text(v.top.content, "GameFontHighlightSmall")
    v.summary:SetPoint("TOPLEFT", 8, -4)
    v.summary:SetPoint("RIGHT", -8, 0)
    if v.summary.SetSpacing then v.summary:SetSpacing(3) end

    v.body = Style.Card(v, "")
    v.body:SetPoint("TOPLEFT", v.top, "BOTTOMLEFT", 0, -8)
    v.body:SetPoint("BOTTOMRIGHT")
    v.modes = ModeSwitch(v.body, function(key) state.mode = key UI.Refresh() end)
    v.delete = Style.Button(v, "Delete", 70, function()
        if state.session and IsShiftKeyDown() then
            Groups.Delete(state.session)
            state.session = nil
            UI.Show("history")
        else
            ns.Print("Shift + click Delete to remove this group's record.")
        end
    end, "Shift + click: removes this group (members, chat, loot) from your saved data.", { small = true })
    v.delete:SetPoint("TOPRIGHT", 0, 0)
    v.list = ModeList(v.body.content)
    v.marks = BuildMarks(v.body.content)
    v.marks:Hide()
    v.empty = Note(v)
    -- The export state on the group's header (officers).
    v.again = Style.Button(v.top.content, "Include again", 96, function()
        local s = state.session and Groups.ById(state.session)
        if s and ns.ExportUI and ns.ExportUI.IncludeAgain then ns.ExportUI.IncludeAgain(s)
        elseif s then Groups.IncludeAgain(s) end
        UI.Refresh()
    end, "Puts this group in the next export once more (ticked on Guild > End of day).", { small = true })
    v.again:SetPoint("TOPRIGHT", -8, -2)
    v.exportTag = Style.Tag(v.top.content)
    v.receipt = Style.Text(v.top.content, "GameFontDisableSmall", "RIGHT")

    function v:Footer() return "Who was in the group and what the game showed of them while grouped. Unknown shows ?, never 0." end

    function v:Refresh()
        local s = state.session and Groups.ById(state.session)
        self.top:SetShown(s ~= nil)
        self.body:SetShown(s ~= nil)
        self.delete:SetShown(s ~= nil)
        self.empty:SetShown(s == nil)
        local officer = s ~= nil and Officer()
        local closed = s ~= nil and not Groups.IsOpen(s)
        self.exportTag:SetShown(officer and closed)
        self.receipt:SetShown(officer and closed)
        self.again:SetShown(officer and closed and Groups.IsSubmitted(s))
        if not s then
            self.empty:SetText("Pick a group in History.")
            return
        end
        local open = Groups.IsOpen(s)
        self.top.title:SetText(Title(s) .. (open and (HEX.good .. "  now|r") or "")
            .. (Groups.IsEvent(s) and (HEX.accent .. "  event|r") or ""))
        self.top.sub:SetText(When(s.start) .. " to " .. (open and "now" or When(s.stop)) .. "  ·  " .. Dur(Groups.Duration(s))
            .. (s.c and ("  ·  as " .. tostring(ns.Store.CharName(s.c) or "?")) or ""))
        local lines = {}
        local zones = {}
        for _, z in ipairs(Groups.Zones(s)) do
            zones[#zones + 1] = White(z[1]) .. (z[3] and Muted(" (" .. z[3] .. ")") or "") .. Muted(" " .. Dur(z[2]))
        end
        lines[#lines + 1] = "Where: " .. (#zones > 0 and table.concat(zones, ", ") or Muted("?"))
        lines[#lines + 1] = "Players: " .. White(tostring(Groups.MemberCount(s))) .. Muted(" (most at once " .. tostring(s.size or "?") .. ")")
            .. (s.leader and ("   Led by " .. White(Groups.Short(s.leader))) or "")
            .. (s.raidAt and s.kind == "raid" and Muted("   raid from " .. Clock(s.raidAt)) or "")
        lines[#lines + 1] = "Deaths seen: " .. White(tostring(s.deaths or 0)) .. "   Chat: " .. White(tostring(#(s.chat or {})))
            .. ((s.chatHidden or 0) > 0 and Muted(" (+" .. s.chatHidden .. " hidden by the game)") or "")
            .. ((s.chatDrop or 0) > 0 and Muted(" (" .. s.chatDrop .. " oldest dropped)") or "")
            .. "   Loot: " .. White(tostring(#(s.loot or {})))
        if (s.hidden or 0) > 0 then lines[#lines + 1] = Muted("Some reads of a member's name were hidden by the game: those are not listed.") end
        self.summary:SetText(table.concat(lines, "\n"))
        self.modes:Select(state.mode)
        self.body.title:SetText(Muted(Groups.MemberCount(s) .. " players"))
        if officer and closed then
            local text, tone, rc = ExportState(s)
            self.exportTag:Set(text, tone)
            self.exportTag:ClearAllPoints()
            if self.again:IsShown() then
                self.exportTag:SetPoint("RIGHT", self.again, "LEFT", -8, 0)
            else
                self.exportTag:SetPoint("TOPRIGHT", -8, -4)
            end
            self.receipt:ClearAllPoints()
            self.receipt:SetPoint("TOPRIGHT", self.exportTag, "BOTTOMRIGHT", 0, -4)
            self.receipt:SetText(rc and ("receipt " .. rc) or "")
            self.summary:SetPoint("RIGHT", self.exportTag, "LEFT", -12, 0)
        else
            self.summary:SetPoint("RIGHT", -8, 0)
        end
        -- Officers edit marks, notes and the bench of a closed group.
        local editing = officer and closed and s.packed and state.mode == "members"
        self.list:SetShown(not editing)
        self.marks:SetShown(editing and true or false)
        if editing then
            Groups.PrefillMarks(s)
            self.marks:Fill(s)
        else
            self.list:Fill("groups:session", s, state.mode)
        end
    end
    return v
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local TABS = { { key = "now", label = "Now" }, { key = "history", label = "History" } }
local TAB_OF = { now = "now", history = "history", session = "history" }

local function Build()
    frame = Style.Window(ns.FRAME .. "GroupsWindow", "Groups", nil, nil, { nav = "groups", settings = "groups", section = "World" })
    local top = Style.M.titleBar + 10
    local tabHolder = CreateFrame("Frame", nil, frame)
    tabHolder:SetPoint("TOPLEFT", PAD, -top)
    tabHolder:SetPoint("TOPRIGHT", -PAD, -top)
    tabHolder:SetHeight(26)
    frame.tabs = Style.Tabs(tabHolder, TABS, function(key) state.view = key UI.Refresh() end)
    local line = Style.HLine(frame)
    line:SetPoint("TOPLEFT", PAD, -(top + 26))
    line:SetPoint("TOPRIGHT", -PAD, -(top + 26))
    frame:SetStatus("")

    local body = CreateFrame("Frame", nil, frame)
    body:SetPoint("TOPLEFT", PAD, -(top + 34))
    body:SetPoint("BOTTOMRIGHT", -PAD, 34)
    views.now = BuildNow(body)
    views.history = BuildHistory(body)
    views.session = BuildSession(body)
    frame.announce = frame.header:Add(Style.Button(frame, "Announce: off", 110, function()
        ns.DB().groupsAnnounce = not ns.DB().groupsAnnounce
        UI.Refresh()
    end, function()
        return "On: tells your group in chat when you run out of mana or sit down to eat or drink, so they wait before "
            .. "the next pull. Which ones, the threshold and where: Settings > Groups > Announce to your group."
    end, { small = true, title = "Announce to group chat" }))
    if ns.Options and ns.Options.Bind then ns.Options.Bind("groupsAnnounce", "quick", "groups") end
    -- Officers: Guild > End of day, with the group shown here ticked.
    frame.export = frame.header:Add(Style.Button(frame, "Export", 60, function()
        if not ns.ExportUI then return end
        local s = state.view == "session" and state.session and Groups.ById(state.session) or nil
        ns.ExportUI.OpenWith(s)
    end, "Opens Guild > End of day, with this group ticked when one is open. You copy the export and paste it to your guild's bot or website.",
        { small = true, title = "Export for your guild's bot or website" }))
    -- Event hosts: flag the group as an event, then copy its names for the
    -- guild's bot, for the event's PAP (one paste there).
    frame.event = frame.header:Add(Style.Button(frame, "Event: off", 78, function()
        local s = UI.Shown()
        if not s then return end
        Groups.ToggleEvent(s)
        UI.Refresh()
    end, function()
        return "On: marks this group as an event party. Copy names then gives every character in it since you "
            .. "marked it, ready to paste into your guild's bot for the event's PAP."
    end, { small = true, title = "Event party" }))
    frame.names = frame.header:Add(Style.Button(frame, "Copy names", 100, function()
        local s = UI.Shown()
        if not s then return end
        local nextPart = Groups.CopyEventNames(s, namesPart[s.id])
        namesPart[s.id] = nextPart
        UI.Refresh()
    end, "Every character name of this event party on one line, ready to copy (Ctrl+C) and paste into your guild's "
        .. "bot for the event's PAP. Over " .. Groups.NAMES_MAX .. " names come in parts of " .. Groups.NAMES_MAX
        .. ": each press copies the next. The game cannot put text on the clipboard itself.",
        { small = true, title = "Copy names" }))
    frame.footer = Style.Text(frame, "GameFontDisableSmall")
    frame.footer:SetPoint("BOTTOMLEFT", PAD + 2, 12)
    frame.footer:SetPoint("RIGHT", -PAD, 0)
    frame:HookScript("OnShow", function() UI.Refresh() end)
end

function UI.Refresh()
    if not frame or not frame:IsShown() then return end
    if not views[state.view] then state.view = "now" end
    frame.tabs:Select(TAB_OF[state.view])
    for key, v in pairs(views) do v:SetShown(key == state.view) end
    local v = views[state.view]
    v:Refresh()
    frame.footer:SetText(v:Footer() or "")
    local st = UI.PageStatus()
    frame:SetStatus(st and st.text or "Not in a group")
    local on = ns.DB().groupsAnnounce and true or false
    frame.announce:SetLabel("Announce: " .. (on and "on" or "off"))
    frame.announce:SetOn(on)
    frame.export:SetShown(Officer() and ns.ExportUI ~= nil)
    local shown = UI.Shown()
    local evt = Groups.IsEvent(shown)
    frame.event:SetLabel("Event: " .. (evt and "on" or "off"))
    frame.event:SetOn(evt)
    frame.event:SetEnabled(shown ~= nil, "Open a group first: Now, or one in History.")
    local names = evt and Groups.EventNames(shown) or nil
    local _, part, parts = Groups.EventNamesText(shown, shown and namesPart[shown.id])
    frame.names:SetLabel(parts and parts > 1 and ("Copy part " .. part .. "/" .. parts) or "Copy names")
    frame.names:SetEnabled(names ~= nil and #names > 0,
        evt and "Nobody in this group could be named yet." or "Turn Event on for this group first.")
end

-- The group the window shows: the one you are in (Now) or the one opened
-- from History; nil on the History list.
function UI.Shown()
    if state.view == "now" then return Groups.Current() end
    if state.view == "session" and state.session then return Groups.ById(state.session) end
    return nil
end

-- Old and new names: now; history (all); parties / party, raids / raid
-- (History with that chip); session / group (one group, arg = its id).
local CHIP_OF = { parties = "party", party = "party", raids = "raid", raid = "raid", all = "all" }

-- The page contract: tab now / history; view a chip (All, Parties, Raids) or
-- "group" with arg = a group's id to open it.
function UI.ShowPage(tab, view, arg)
    if not frame then Build() end
    tab = type(tab) == "string" and tab:lower() or nil
    view = type(view) == "string" and view:lower() or nil
    local chip = CHIP_OF[view or ""] or CHIP_OF[tab or ""]
    if (view == "group" or view == "session" or tab == "group" or tab == "session") and (arg or state.session) then
        if arg then state.session = arg end
        state.view = "session"
    elseif tab == "now" then
        state.view = "now"
    elseif tab == "history" or chip then
        state.view = "history"
        if chip then state.chip = chip elseif tab == "history" and not view then state.chip = state.chip or "all" end
    end
    if frame:IsShown() then UI.Refresh() else frame:Show() end
    return true
end

function UI.Show(view) return UI.ShowPage(view) end

function UI.Toggle(view)
    if frame and frame:IsShown() and not view then frame:Hide() else UI.Show(view) end
end

function UI.IsShown() return frame ~= nil and frame:IsShown() end

-- Home and the page list: the group you are in.
function UI.PageStatus()
    local s = Groups.Current()
    if not s then return nil end
    return { text = (s.bg and "Battleground" or KIND[s.kind] or "Group") .. ": " .. Groups.MemberCount(s) .. " players, "
        .. Dur(Groups.Duration(s)), tone = "accent" }
end

function UI.Frame() return frame end
UI.views, UI.state = views, state
Data.Window(UI, { "groups", "groups.live" }, { shows = function(src) return src ~= "groups.live" or state.view == "now" end })

---------------------------------------------------------------------------
-- Settings tab
---------------------------------------------------------------------------
local QUALITIES = {
    { value = 0, label = "Everything" }, { value = 1, label = "Common and better" }, { value = 2, label = "Uncommon and better" },
    { value = 3, label = "Rare and better" }, { value = 4, label = "Epic and better" },
}

local function BuildSettings(parent, y)
    local W = ns.Options.Widgets
    y = W.Paragraph(parent, y, "Keeps a record of every party and raid you are in: who was there (class, level, guild, role, "
        .. "time grouped with you, deaths seen), where you went, the group's chat and the loot. One record per group, not per "
        .. "player: search a name in Parties or Raids to find every group you shared. Type |cffffffff" .. ns.Cmd.Text("groups")
        .. "|r for the window.", "GameFontHighlightSmall")
    y = W.Checkbox(parent, y, "groupsLog", "Keep a record of my parties and raids",
        "Off: nothing new is recorded; the records you have stay.")
    y = W.Checkbox(parent, y, "groupsChat", "Keep the group's chat (party, raid, raid warnings, instance)",
        "Up to " .. Groups.MAX_CHAT .. " lines per group; the oldest go first.")
    y = W.Checkbox(parent, y, "groupsLoot", "Keep the loot the group's loot messages show")
    y = W.Fine(parent, y)
    y = W.Cycle(parent, y, "groupsLootQuality", "Loot to keep", QUALITIES)
    return y
end

-- Where the game hides your mana: what "Out of mana" does there (nil: mana
-- can be read, or there is no mana bar).
local function OomNote()
    local state = Groups.OomState and Groups.OomState()
    if state == "spell" then
        return "The game hides your mana here, so the line goes out when you can no longer cast your cheapest spell."
    elseif state == "nospell" then
        return ns.Style.HEX.bad .. "Not now: " .. Groups.NO_SPELL_WHY .. ".|r"
    elseif state == "hidden" then
        return ns.Style.HEX.bad .. "Not now: " .. Groups.HIDDEN_WHY .. ".|r"
    end
end

local function BuildAnnounce(parent, y)
    local W = ns.Options.Widgets
    y = W.Paragraph(parent, y, "Tells your group in chat when you run out of mana or sit down to eat or drink, so they "
        .. "wait before the next pull. One line each time, with your mana or health and how long you need. Only your own "
        .. "mana, spells and buffs are read. Where the game hides your mana, \"out of mana\" means you can no longer cast "
        .. "your cheapest spell. Anything else the game hides is never said. Also " .. "|cffffffff"
        .. ns.Cmd.Text("groups", "announce") .. "|r.", "GameFontHighlightSmall")
    y = W.Checkbox(parent, y, "groupsAnnounce", "Announce to group chat",
        "Sends a message to your party for you. Off: nothing is said. The Groups page title bar has the same switch.")
    y = W.Checkbox(parent, y, "groupsAnnounceOom", "Out of mana",
        "One line when your mana drops below the threshold; again only after it has come back up.", nil, nil,
        { note = OomNote })
    y = W.Slider(parent, y, "groupsAnnounceOomPct", "Out of mana below", 5, 30, 5, "%d%%", nil, { note = function()
        local state = Groups.OomState and Groups.OomState()
        if state == "spell" or state == "hidden" or state == "nospell" then
            return ns.Style.HEX.muted .. "The game hides your mana here, so this percent isn't used: your cheapest "
                .. "spell decides instead.|r"
        end
    end })
    y = W.Checkbox(parent, y, "groupsAnnounceDrink", "Drinking", "One line when you sit down to drink.")
    y = W.Checkbox(parent, y, "groupsAnnounceEat", "Eating", "One line when you sit down to eat.")
    y = W.Checkbox(parent, y, "groupsAnnounceRaid", "Also in raids",
        "On: raid chat in a raid. Off: nothing is said while you are in a raid.")
    y = W.Checkbox(parent, y, "groupsAnnounceInstance", "Only in dungeons and raids",
        "On: nothing in the open world or in battlegrounds. Off: also in a group out in the world.")
    return y
end

ns.Options.AddSection("groups", {
    status = function()
        local n = #Groups.Sessions()
        local d, on = ns.DB(), {}
        if d.groupsAnnounce then
            if d.groupsAnnounceOom then on[#on + 1] = "out of mana" end
            if d.groupsAnnounceDrink then on[#on + 1] = "drinking" end
            if d.groupsAnnounceEat then on[#on + 1] = "eating" end
        end
        return n .. (n == 1 and " group kept" or " groups kept") .. (Groups.Current() and "  ·  in a group now" or "")
            .. "  ·  " .. (#on > 0 and ("announcing: " .. table.concat(on, ", ")) or "announcements off")
    end,
    groups = { { label = "What to keep", build = BuildSettings },
        { label = "Announce to your group", build = BuildAnnounce } },
})
