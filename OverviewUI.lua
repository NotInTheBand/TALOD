-- The Overview's widgets inside the panel frame (Panel.lua owns the frame,
-- its title bar, the Enemies tab's rows and every secure target button):
-- the tab strip with its "»" fold, the column headers, the dense rows of the
-- other tabs, and the tab and column menus.

local ADDON_NAME, ns = ...
local S = ns.Secret
local SD = ns.SecretDisplay
local Style = ns.Style
local OV = ns.Overview

local UI = {}
ns.OverviewUI = UI

local function db() return ns.DB() end

local COLORS, HEX = Style.COLORS, Style.HEX
local ROW_HEIGHT = OV.ROW_HEIGHT
local PAD_L, PAD_R, GAP = 9, 6, 6
local NAME_WIDE, NAME_NARROW = 140, 100
local TAGS_PER_ROW = 5
local vitals = {}
local tagScratch = {}

---------------------------------------------------------------------------
-- Layout: which columns fit, at which widths. Columns hide whole, in their
-- fold order; Range and Name never.
---------------------------------------------------------------------------
local layout = { cols = {}, folded = 0 }
UI.layout = layout

local function Avail()
    if UI.maxWidth then return UI.maxWidth end
    local w = UIParent and UIParent:GetWidth() or 1024
    return math.floor(w / math.max(0.5, db().panelScale or 1)) - 40
end
UI.Avail = Avail

local function ColOn(def, id)
    if id == "range" or id == "name" then return true end
    -- The suggestion's tag lives in Tags: it stays while suggestions are on.
    if id == "tags" and db().overviewSuggest then return true end
    return def.cols[id] and true or false
end
UI.ColOn = ColOn

-- The piece's width: the player's (overviewWidth, once a width was dragged)
-- or the tab's own (what it was before the piece could be resized: its
-- columns at their default shares), between 300 and 1200 or the screen.
UI.MIN_WIDTH, UI.MAX_WIDTH = 300, 1200
function UI.MaxWidth()
    return math.max(UI.MIN_WIDTH, math.min(UI.MAX_WIDTH, Avail()))
end

-- The narrowest a column goes; past that, columns fold whole. Name's 90 is
-- for the name and level after the 16 px class icon, so its cell is 106.
local NAME_ICON = 16
local MIN = { range = 62, name = 90 + NAME_ICON, health = 48, power = 40, casting = 60, target = 54, by = 36, tags = 70, auras = 40 }
UI.MIN = MIN
-- A header too wide for its column uses its short form (the whole name in its tooltip).
local SHORT = { health = "HP", casting = "Cast", by = "By", target = "Tgt" }
UI.SHORT = SHORT

-- A column's share of the row: the width it has at the tab's natural width,
-- or the share a dragged column line left (a number in the tab's cols).
local function Share(def, id)
    local v = def.cols and def.cols[id]
    if type(v) == "number" and v > 0 then return v end
    if id == "name" then return NAME_WIDE end
    return OV.COLUMN[id] and OV.COLUMN[id].wide or 60
end
UI.Share = Share

local function Shared(def)
    for _, c in ipairs(OV.COLUMNS) do
        if type(def.cols and def.cols[c.id]) == "number" then return true end
    end
    return false
end
UI.Shared = Shared

-- Forever: who in your group targets a unit can't be counted, so Targeted
-- by starts folded ("+N columns"): out of the tab's own width, and shown only
-- on a piece wide enough for every column with it.
local function StartsFolded(id) return id == "by" and OV.MarkersOnly and OV.MarkersOnly() end
UI.StartsFolded = StartsFolded

-- The tab's own width: its columns at their shares (never under 344, the
-- Enemies tab's width).
local natural = {}   -- the last answer, kept until the tab, its columns or the suggestion change
function UI.Natural(def)
    local suggest = db().overviewSuggest
    if natural.def == def and natural.cols == def.cols and natural.suggest == suggest and natural.w then
        return natural.w
    end
    local sum, n = PAD_L + PAD_R, 0
    for _, c in ipairs(OV.COLUMNS) do
        if ColOn(def, c.id) and not StartsFolded(c.id) then sum, n = sum + Share(def, c.id), n + 1 end
    end
    natural.def, natural.cols, natural.suggest = def, def.cols, suggest
    natural.w = math.max(344, math.floor(sum + math.max(0, n - 1) * GAP + 0.5))
    return natural.w
end

local foldScratch, colScratch, fixScratch = {}, {}, {}
-- Lays the tab's columns out on a piece `width` wide. Every column gets its
-- share of the row; one at its minimum stays there while the others shrink;
-- when nothing can shrink, columns fold whole, in their fold order.
function UI.Layout(def, width)
    width = math.floor(width or UI.Natural(def))
    local stamp = OV.Tabs and tostring(db().overviewTabs and db().overviewTabs.stamp or 0)
    if layout.def == def and layout.at == width and layout.stamp == stamp and layout.suggest == db().overviewSuggest then
        return layout
    end
    layout.def, layout.at, layout.stamp, layout.suggest = def, width, stamp, db().overviewSuggest
    for k in pairs(foldScratch) do foldScratch[k] = nil end
    local folded = 0
    if StartsFolded("by") and ColOn(def, "by") and width < UI.Natural(def) + Share(def, "by") + GAP then
        foldScratch.by, folded = true, 1
    end
    local function Room()
        local n, mins = 0, 0
        for i = #colScratch, 1, -1 do colScratch[i] = nil end
        for _, c in ipairs(OV.COLUMNS) do
            if ColOn(def, c.id) and not foldScratch[c.id] then
                n = n + 1
                colScratch[n] = c.id
                mins = mins + (MIN[c.id] or 40)
            end
        end
        return width - PAD_L - PAD_R - math.max(0, n - 1) * GAP, mins
    end
    local room, mins = Room()
    while mins > room do
        local pick, low = nil, math.huge
        for _, c in ipairs(OV.COLUMNS) do
            if c.fold and ColOn(def, c.id) and not foldScratch[c.id] and c.fold < low
                and not (c.id == "tags" and db().overviewSuggest) then
                pick, low = c.id, c.fold
            end
        end
        if not pick then break end
        foldScratch[pick] = true
        folded = folded + 1
        room, mins = Room()
    end
    -- Shares, with the columns that reach their minimum held there.
    for k in pairs(fixScratch) do fixScratch[k] = nil end
    local k
    for _ = 1, #colScratch + 1 do
        local free, fixed = 0, 0
        for _, id in ipairs(colScratch) do
            if fixScratch[id] then fixed = fixed + MIN[id] else free = free + Share(def, id) end
        end
        k = free > 0 and (room - fixed) / free or 1
        local more = false
        for _, id in ipairs(colScratch) do
            if not fixScratch[id] and Share(def, id) * k < MIN[id] then fixScratch[id], more = true, true end
        end
        if not more then break end
    end
    for i = #layout.cols, 1, -1 do layout.cols[i] = nil end
    local x, used, nameAt = PAD_L, 0, nil
    for i, id in ipairs(colScratch) do
        local w = fixScratch[id] and MIN[id] or math.max(MIN[id], math.floor(Share(def, id) * k))
        layout.cols[i] = { id = id, x = 0, w = w, min = fixScratch[id] and true or false }
        used = used + w
        if id == "name" then nameAt = i end
    end
    -- Whole pixels: the rest of the row goes to the Name column.
    if nameAt and used < room then layout.cols[nameAt].w = layout.cols[nameAt].w + (room - used) end
    for _, c in ipairs(layout.cols) do
        c.x = x
        x = x + c.w + GAP
    end
    layout.nameCol = nameAt and layout.cols[nameAt] or nil
    layout.narrow, layout.folded, layout.scale = k < 0.999, folded, k
    layout.width = width
    return layout
end

---------------------------------------------------------------------------
-- Menus
---------------------------------------------------------------------------
function UI.TabMenu(owner, def)
    local items = { { header = "Show" } }
    local npcsOn = db().overviewNPCs
    for _, k in ipairs(OV.KINDS) do
        local it = { label = k[2], check = def.kinds[k[1]] and true or false,
            pick = function() OV.Toggle(def, "kinds", k[1]) end }
        if k.npc and not npcsOn then it.disabled, it.why = true, "NPCs are off in Settings" end
        items[#items + 1] = it
    end
    items[#items + 1] = { header = "Only" }
    for _, k in ipairs(OV.ONLY) do
        items[#items + 1] = { label = k[2], check = def.only[k[1]] and true or false,
            pick = function() OV.Toggle(def, "only", k[1]) end }
    end
    if def.custom then
        items[#items + 1] = { label = "Rename", pick = function()
            StaticPopup_Show(ns.POPUP .. "OVERVIEW_RENAME", nil, nil, def)
        end }
        local at, n = OV.Place(def)
        local left = { label = "Move left", pick = function() OV.Move(def, -1) end }
        if not at or at <= 1 then left.disabled, left.why = true, "already first" end
        local right = { label = "Move right", pick = function() OV.Move(def, 1) end }
        if not at or at >= n then right.disabled, right.why = true, "already last" end
        items[#items + 1] = left
        items[#items + 1] = right
        items[#items + 1] = { label = "Delete", tone = "bad", pick = function() OV.Delete(def) end }
    else
        items[#items + 1] = { label = "Rename", disabled = true, notes = { { "your tabs only", "muted" } } }
        items[#items + 1] = { label = "Hide this tab", pick = function() OV.Hide(def, true) end }
    end
    return Style.ContextMenu(owner, { title = def.name, sub = def.custom and "your tab" or "built-in tab", items = items })
end

local SORT_TEXT = { range = "Range, nearest first" }
function UI.ColumnMenu(owner, def)
    local items = {}
    for _, c in ipairs(OV.COLUMNS) do
        if c.always then
            items[#items + 1] = { label = c.label, check = true, disabled = true, notes = { { "always", "muted" } } }
        else
            local it = { label = c.label, check = ColOn(def, c.id), pick = function() OV.Toggle(def, "cols", c.id) end }
            if c.id == "tags" and db().overviewSuggest then
                it.disabled, it.why = true, "kept while Suggest a target is on"
            end
            items[#items + 1] = it
        end
    end
    items[#items + 1] = { label = "Sort: " .. SORT_TEXT.range, selected = def.sort == "range" and not def.desc,
        pick = function()
            if def.sort ~= "range" then OV.SetSort(def, "range") end
            if def.desc then OV.SetSort(def, "range") end
        end }
    local fight = InCombatLockdown()
    local cols = { label = "Reset column widths", pick = function() UI.ResetShares(def) end }
    if fight then cols.disabled, cols.why = true, "after combat"
    elseif not Shared(def) then cols.disabled, cols.why = true, "already default" end
    items[#items + 1] = cols
    local size = { label = "Reset size", notes = { { "fits columns \195\151 " .. ((ns.defaults and ns.defaults.panelRows) or 8), "muted" } },
        pick = function() if ns.Panel.ResetSize then ns.Panel.ResetSize(true, true) end end }
    if fight then size.disabled, size.why = true, "after combat"
    elseif not (ns.Panel.Sized and ns.Panel.Sized()) then size.disabled, size.why = true, "already default" end
    items[#items + 1] = size
    return Style.ContextMenu(owner, { title = "Columns", sub = "on " .. def.name, items = items })
end

local function MoreMenu(owner, folded)
    local items = {}
    local cur = OV.Current()
    for _, t in ipairs(folded) do
        items[#items + 1] = { label = t.name, selected = t == cur, pick = function() OV.Select(t.id) end }
    end
    local hidden = db().overviewTabs and db().overviewTabs.hidden
    for _, t in ipairs(OV.Tabs(true)) do
        if type(hidden) == "table" and hidden[t.id] then
            items[#items + 1] = { label = "Show " .. t.name, pick = function() OV.Hide(t, false) OV.Select(t.id) end }
        end
    end
    local custom = db().overviewTabs and db().overviewTabs.custom
    if not (type(custom) == "table" and #custom >= OV.MAX_CUSTOM) then
        items[#items + 1] = { label = "Add a tab", pick = function() UI.AddTab() end }
    end
    return Style.ContextMenu(owner, { title = "More tabs", items = items })
end

function UI.AddTab()
    local t = OV.Add()
    if t then StaticPopup_Show(ns.POPUP .. "OVERVIEW_RENAME", nil, nil, t) end
    return t
end

---------------------------------------------------------------------------
-- Tab strip: one row; tabs past the width fold into "»".
---------------------------------------------------------------------------
local function TabButton(strip, i)
    local b = strip.tabs[i]
    if b then return b end
    b = CreateFrame("Button", nil, strip)
    b:SetHeight(OV.STRIP - 2)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("LEFT", 6, 0)
    b.text:SetWordWrap(false)
    b.line = Style.Texture(b, "ARTWORK", COLORS.accent)
    b.line:SetHeight(2)
    b.line:SetPoint("BOTTOMLEFT", 2, 0)
    b.line:SetPoint("BOTTOMRIGHT", -2, 0)
    b.hl = Style.Texture(b, "HIGHLIGHT", COLORS.hoverStrong)
    b.hl:SetAllPoints()
    b:SetScript("OnClick", function(self, button)
        if not self.def then return end
        if button == "RightButton" then UI.TabMenu(self, self.def) else OV.Select(self.def.id) end
    end)
    b:SetScript("OnEnter", function(self)
        if self.def then ns.Tooltip.Text(self, { self.def.name, "Click: show this tab. Right-click: edit it." }) end
    end)
    b:SetScript("OnLeave", function(self) ns.Tooltip.HideFor(self) end)
    strip.tabs[i] = b
    return b
end

local function SmallButton(parent, text, tip)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(18, OV.STRIP - 2)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("CENTER")
    b.text:SetText(text)
    b.hl = Style.Texture(b, "HIGHLIGHT", COLORS.hoverStrong)
    b.hl:SetAllPoints()
    b:SetScript("OnEnter", function(self) ns.Tooltip.Text(self, { tip }) end)
    b:SetScript("OnLeave", function(self) ns.Tooltip.HideFor(self) end)
    return b
end

local function Strip(frame)
    if frame.ovStrip then return frame.ovStrip end
    local strip = CreateFrame("Frame", nil, frame)
    strip:SetHeight(OV.STRIP)
    strip.tabs, strip.folded = {}, {}
    strip.line = Style.HLine(strip)
    strip.line:SetPoint("BOTTOMLEFT", 0, 0)
    strip.line:SetPoint("BOTTOMRIGHT", 0, 0)
    strip.add = SmallButton(strip, "+", "Add a tab")
    strip.add:SetScript("OnClick", function() UI.AddTab() end)
    strip.more = SmallButton(strip, "»", "More tabs")
    strip.more:SetScript("OnClick", function(self) MoreMenu(self, strip.folded) end)
    frame.ovStrip = strip
    return strip
end

local countList = {}
-- The strip's counts: the current tab's is its list (UI.shownCount, set by
-- the panel); the others are counted one tab a tick, in turn, so a count is
-- at most a few ticks old and a tick never counts every tab.
local tabCounts, countTurn, countTick = {}, 0, nil
local function TabCount(t, def, i, n)
    local tick = OV.TickId()
    local turn = countTick ~= tick and countTurn % n + 1 == i
    if turn then countTick, countTurn = tick, i end
    if t == def and UI.shownCount then
        tabCounts[t.id] = UI.shownCount
    elseif turn or tabCounts[t.id] == nil then
        tabCounts[t.id] = #OV.Collect(t, countList)
    end
    return tabCounts[t.id]
end
UI.TabCount = TabCount

-- Draws the strip at y; returns the y under it.
function UI.DrawStrip(frame, def, width, y, counts)
    local strip = Strip(frame)
    strip:ClearAllPoints()
    strip:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, y)
    strip:SetWidth(width - 2)
    local tabs = OV.Tabs()
    local custom = db().overviewTabs and db().overviewTabs.custom
    local canAdd = not (type(custom) == "table" and #custom >= OV.MAX_CUSTOM)
    local room = width - 8 - 22
    local x, shown = 4, 0
    for i = #strip.folded, 1, -1 do strip.folded[i] = nil end
    for i, t in ipairs(tabs) do
        local b = TabButton(strip, i)
        b.def = t
        local label = t.name
        if counts then
            label = label .. " " .. HEX.muted .. TabCount(t, def, i, #tabs) .. "|r"
        end
        b.text:SetText(t == def and (HEX.white .. label .. "|r") or (Style.ToneHex("t3") .. label .. "|r"))
        local w = math.floor((b.text:GetStringWidth() or 40) + 12.5)
        if #strip.folded == 0 and x + w <= room then
            b:SetWidth(w)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", strip, "TOPLEFT", x, -1)
            b.line:SetShown(t == def)
            b:Show()
            x, shown = x + w + 2, shown + 1
        else
            b:Hide()
            strip.folded[#strip.folded + 1] = t
        end
    end
    for i = #tabs + 1, #strip.tabs do strip.tabs[i]:Hide() strip.tabs[i].def = nil end
    local folded = #strip.folded > 0
    strip.more:SetShown(folded)
    strip.add:SetShown(not folded and canAdd)
    local last = folded and strip.more or strip.add
    last:ClearAllPoints()
    last:SetPoint("TOPLEFT", strip, "TOPLEFT", folded and (width - 26) or x, -1)
    strip.shown = shown
    strip:Show()
    return y - OV.STRIP
end

---------------------------------------------------------------------------
-- Column headers: click sorts (again: reverse); right-click the column menu.
---------------------------------------------------------------------------
-- The sort mark: the game's own arrow (it ships with every client; a "▲" may
-- be missing from the game's fonts).
local ARROW_UP = "|TInterface\\Buttons\\Arrow-Up-Up:10:10|t"
local ARROW_DOWN = "|TInterface\\Buttons\\Arrow-Down-Up:10:10|t"

local function HeadCell(head, i)
    local b = head.cells[i]
    if b then return b end
    b = CreateFrame("Button", nil, head)
    b:SetHeight(OV.COLHEAD)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    b.text:SetPoint("LEFT", 0, 0)
    b.text:SetWordWrap(false)
    b.text:SetJustifyH("LEFT")
    b:SetScript("OnClick", function(self, button)
        if not head.def then return end
        if button == "RightButton" then UI.ColumnMenu(self, head.def) else OV.SetSort(head.def, self.col) end
    end)
    -- A short header ("HP") names its column in full on hover.
    -- Health on Forever: the game may hide it, and a hidden one sorts last.
    b:SetScript("OnEnter", function(self)
        local hidden = ns.IS_FOREVER and self.col == "health"
        if not (self.full or hidden) then return end
        local t = ns.Tooltip.Open(self)
        t:Title(self.full or (OV.COLUMN.health and OV.COLUMN.health.label) or "Health")
        if hidden then t:Note("Hidden health can't be sorted.") end
        t:Show()
    end)
    b:SetScript("OnLeave", function(self) ns.Tooltip.HideFor(self) end)
    head.cells[i] = b
    return b
end

local function Head(frame)
    if frame.ovHead then return frame.ovHead end
    local head = CreateFrame("Frame", nil, frame)
    head:SetHeight(OV.COLHEAD)
    head.cells = {}
    head.more = CreateFrame("Button", nil, head)
    head.more:SetHeight(OV.COLHEAD)
    head.more.text = head.more:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    head.more.text:SetPoint("RIGHT", 0, 0)
    head.more:SetScript("OnClick", function(self) if head.def then UI.ColumnMenu(self, head.def) end end)
    frame.ovHead = head
    return head
end

local drawnHead   -- the header DrawHeader last drew (UI.Forget clears what it kept)
local HEADMEMO = { "_y", "_w", "_lbl", "_srt", "_dsc", "_hx", "_hw", "_tw", "_n", "_t", "_at",
    "_fitId", "_fitW", "_fitS", "_fitT" }
local function ForgetHead(b)
    if type(b) ~= "table" then return end
    for _, k in ipairs(HEADMEMO) do b[k] = nil end
end

-- A header label's width, set only when it changed.
local function HeadTextWidth(b, w)
    if b._tw ~= w then
        b._tw = w
        b.text:SetWidth(w)
    end
end

function UI.DrawHeader(frame, def, L, y)
    local head = Head(frame)
    head.def = def
    drawnHead = head
    -- Placed, sized and labelled again only when something changed.
    if head._y ~= y or head._w ~= L.width then
        head._y, head._w = y, L.width
        head:ClearAllPoints()
        head:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, y)
        head:SetWidth(L.width - 2)
    end
    local lastX = 0
    for i, c in ipairs(L.cols) do
        local col = OV.COLUMN[c.id]
        local b = HeadCell(head, i)
        b.col = c.id
        local sorted = def.sort == c.id
        -- The label is measured again only when the column, its width, the
        -- sort arrow or the text size changed.
        if b._fitId ~= c.id or b._fitW ~= c.w or b._fitS ~= sorted or b._fitT ~= Style.textSize then
            b._fitId, b._fitW, b._fitS, b._fitT = c.id, c.w, sorted, Style.textSize
            local label, full = col.label, nil
            local short = SHORT[c.id] or col.short
            if short then
                b.text:SetText(label)
                if (b.text:GetStringWidth() or 0) > c.w - (sorted and 13 or 1) then label, full = short, col.label end
            end
            b._fitLabel, b.full, b._fitDirty = label, full, true
        end
        local label = b._fitLabel
        local desc = sorted and def.desc and true or false
        if b._lbl ~= label or b._srt ~= sorted or b._dsc ~= desc or b._fitDirty then
            b._lbl, b._srt, b._dsc, b._fitDirty = label, sorted, desc, nil
            if sorted then
                b.text:SetText(HEX.white .. label .. "|r " .. (desc and ARROW_DOWN or ARROW_UP))
            else
                b.text:SetText(label)
            end
        end
        if b._hx ~= c.x or b._hw ~= c.w then
            b._hx, b._hw = c.x, c.w
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", head, "TOPLEFT", c.x - 1, 0)
            b:SetWidth(c.w)
        end
        HeadTextWidth(b, c.w)
        if not b:IsShown() then b:Show() end
        lastX = c.x + c.w
    end
    for i = #L.cols + 1, #head.cells do head.cells[i]:Hide() end
    UI.DrawLines(frame, head, def, L)
    if L.folded > 0 then
        if head.more._n ~= L.folded or head.more._t ~= Style.textSize then
            head.more._n, head.more._t = L.folded, Style.textSize
            head.more.text:SetText(Style.ToneHex("accent") .. "+" .. L.folded .. " columns|r")
            head.more:SetWidth(math.floor((head.more.text:GetStringWidth() or 60) + 4))
        end
        if not head.more._at then
            head.more._at = true
            head.more:ClearAllPoints()
            head.more:SetPoint("TOPRIGHT", head, "TOPRIGHT", -PAD_R, 0)
        end
        if not head.more:IsShown() then head.more:Show() end
        -- The column under "+N columns" keeps its label in the room left of it.
        local lastCell = head.cells[#L.cols]
        local c = L.cols[#L.cols]
        local room = L.width - PAD_R - head.more:GetWidth() - 4 - c.x
        if lastCell and lastX > L.width - PAD_R - head.more:GetWidth() then
            HeadTextWidth(lastCell, math.max(room, 1))
        end
    else
        head.more:Hide()
    end
    head:Show()
    return y - OV.COLHEAD
end

function UI.Hide(frame)
    if frame.ovHead then frame.ovHead:Hide() end
    UI.CancelLine()
end

---------------------------------------------------------------------------
-- Column lines: between two headers, unlocked and out of combat only. Drag
-- one: the two columns either side change, the piece keeps its width; the
-- layout is drawn once, on release. Double-click: those two back to default.
---------------------------------------------------------------------------
local lineDrag   -- the line being dragged
local function Cursor(f)
    local x = GetCursorPosition()
    local scale = f:GetEffectiveScale() or 1
    if not x or scale <= 0 then return nil end
    return x / scale
end

local function Readout(frame)
    if frame.ovReadout then return frame.ovReadout end
    local r = CreateFrame("Frame", nil, frame)
    r:SetHeight(16)
    r:SetFrameLevel((frame:GetFrameLevel() or 1) + 40)
    r.bg = Style.Texture(r, "BACKGROUND", COLORS.accent)
    r.bg:SetAllPoints()
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.text:SetPoint("CENTER", 0, 0)
    r:Hide()
    frame.ovReadout = r
    return r
end
UI.Readout = Readout

local function SetReadout(r, text)
    r.text:SetText(text)
    r:SetWidth(math.floor((r.text:GetStringWidth() or 60) + 12.5))
end
UI.SetReadout = SetReadout

local function Guide(frame)
    if frame.ovGuide then return frame.ovGuide end
    local g = frame:CreateTexture(nil, "OVERLAY")
    g:SetWidth(1)
    g:Hide()
    frame.ovGuide = g
    return g
end

-- The readout's names: the short form where there is one ("HP 78").
local function ColName(id)
    local col = OV.COLUMN[id]
    return SHORT[id] or col.short or col.label
end

local function PaintLine(b, on, drag)
    local c = on and COLORS.accent or COLORS.lineStrong
    b.line:SetColorTexture(c[1], c[2], c[3], on and 1 or c[4] or 1)
    b.line:ClearAllPoints()
    if on then
        b.line:SetPoint("TOP", b, "TOP", 0, 0)
        b.line:SetPoint("BOTTOM", b, "BOTTOM", 0, 0)
        b.line:SetWidth(2)
    else
        b.line:SetPoint("TOP", b, "TOP", 0, -3)
        b.line:SetPoint("BOTTOM", b, "BOTTOM", 0, 3)
        b.line:SetWidth(1)
    end
    local frame = b.frame
    local g = Guide(frame)
    if on then
        local a = COLORS.accent
        g:SetColorTexture(a[1], a[2], a[3], drag and 1 or 0.4)
        g:ClearAllPoints()
        g:SetPoint("TOP", b, "BOTTOM", 0, 0)
        g:SetHeight(math.max(1, (b:GetBottom() or 0) - (frame:GetBottom() or 0) - 2))
        g:Show()
    elseif not lineDrag then
        g:Hide()
    end
end

local function LineTip(b)
    if lineDrag then return end
    local a, z = OV.COLUMN[b.left], OV.COLUMN[b.right]
    ns.Tooltip.Text(b, { a.label .. " | " .. z.label, "Drag to make one wider and the other narrower.",
        "Double-click: these two back to default." })
end

local function FollowLine(b)
    local d = lineDrag
    if not d then return end
    local x = Cursor(b.frame)
    if not x then return end
    local total = d.w1 + d.w2
    local w1 = math.floor(d.w1 + (x - d.x0) + 0.5)
    local at = nil
    if w1 <= d.min1 then w1, at = d.min1, 1 elseif total - w1 <= d.min2 then w1, at = total - d.min2, 2 end
    d.n1, d.n2 = w1, total - w1
    b:ClearAllPoints()
    b:SetPoint("TOP", b:GetParent(), "TOPLEFT", d.base + w1 + GAP / 2, 0)
    local r = Readout(b.frame)
    if at then
        SetReadout(r, ColName(at == 1 and b.left or b.right) .. " " .. (at == 1 and d.n1 or d.n2) .. " \194\183 narrowest")
    else
        SetReadout(r, ColName(b.left) .. " " .. d.n1 .. " \194\183 " .. ColName(b.right) .. " " .. d.n2)
    end
    r:ClearAllPoints()
    r:SetPoint("BOTTOM", b, "TOP", 0, 2)
    r:Show()
end

local function StopLine(b, keep)
    local d = lineDrag
    if not d then return end
    lineDrag = nil
    b._ovX = nil
    b:SetScript("OnUpdate", nil)
    Readout(b.frame):Hide()
    PaintLine(b, keep and b:IsMouseOver() and true or false)
    if not keep or not d.n1 or d.n1 == d.w1 then return end
    local cols = {}
    for k, v in pairs(d.def.cols) do cols[k] = v end
    -- The new widths as shares, so they hold through later resizes.
    local s1, s2 = Share(d.def, b.left), Share(d.def, b.right)
    cols[b.left] = math.floor(s1 * d.n1 / math.max(1, d.w1) * 10 + 0.5) / 10
    cols[b.right] = math.floor(s2 * d.n2 / math.max(1, d.w2) * 10 + 0.5) / 10
    OV.SetCols(d.def, cols)
end

-- Combat started, or the header went: the drag goes back to where it began.
function UI.CancelLine()
    if lineDrag then StopLine(lineDrag.b, false) end
end
function UI.LineDragging() return lineDrag ~= nil end

-- Every dragged line of the tab back to default (a, b: only those two).
function UI.ResetShares(def, a, b)
    if InCombatLockdown() then return false end
    local cols, changed = {}, false
    for k, v in pairs(def.cols) do
        if type(v) == "number" and (not a or k == a or k == b) then cols[k], changed = true, true else cols[k] = v end
    end
    if changed then OV.SetCols(def, cols) end
    return changed
end

local function LineButton(head, i)
    head.lines = head.lines or {}
    local b = head.lines[i]
    if b then return b end
    b = CreateFrame("Button", nil, head)
    b:SetSize(6, OV.COLHEAD)
    b:SetFrameLevel((head:GetFrameLevel() or 1) + 5)
    b.line = b:CreateTexture(nil, "OVERLAY")
    b:SetScript("OnEnter", function(self)
        if lineDrag then return end
        PaintLine(self, true)
        if SetCursor then pcall(SetCursor, "UI_RESIZE_CURSOR") end
        LineTip(self)
    end)
    b:SetScript("OnLeave", function(self)
        if not lineDrag then PaintLine(self, false) end
        if ResetCursor then pcall(ResetCursor) end
        ns.Tooltip.HideFor(self)
    end)
    b:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" or InCombatLockdown() or not head.L then return end
        local L, c1, c2 = head.L, nil, nil
        for _, c in ipairs(L.cols) do
            if c.id == self.left then c1 = c elseif c.id == self.right then c2 = c end
        end
        local x = Cursor(self.frame)
        if not (c1 and c2 and x) then return end
        ns.Tooltip.HideFor(self)
        lineDrag = { b = self, def = head.def, x0 = x, w1 = c1.w, w2 = c2.w, base = c1.x,
            min1 = MIN[c1.id] or 40, min2 = MIN[c2.id] or 40 }
        PaintLine(self, true, true)
        self:SetScript("OnUpdate", FollowLine)
    end)
    b:SetScript("OnMouseUp", function(self) StopLine(self, true) end)
    b:SetScript("OnDoubleClick", function(self)
        UI.CancelLine()
        if head.def then UI.ResetShares(head.def, self.left, self.right) end
    end)
    head.lines[i] = b
    return b
end

-- The lines between the headers (none while locked or in a fight).
function UI.DrawLines(frame, head, def, L)
    head.L = L
    local on = not db().panelLocked and not InCombatLockdown()
    -- Locked or in a fight: nothing to do once they are hidden.
    if not on and head._linesOff then return end
    head._linesOff = not on or nil
    local n = 0
    if on then
        for i = 1, #L.cols - 1 do
            local c, nx = L.cols[i], L.cols[i + 1]
            local b = LineButton(head, i)
            b.frame, b.left, b.right = frame, c.id, nx.id
            if not (lineDrag and lineDrag.b == b) then
                local x = c.x + c.w + GAP / 2 - 1
                if b._ovX ~= x then
                    b._ovX = x
                    b:ClearAllPoints()
                    b:SetPoint("TOP", head, "TOPLEFT", x, 0)
                end
                if not b.painted then b.painted = true PaintLine(b, false) end
            end
            if not b:IsShown() then b:Show() end
            n = i
        end
    else
        UI.CancelLine()
    end
    if head.lines and head._linesN ~= n then
        head._linesN = n
        for i = n + 1, #head.lines do head.lines[i]:Hide() end
    end
    if n == 0 and frame.ovGuide and frame.ovGuide:IsShown() then frame.ovGuide:Hide() end
end

---------------------------------------------------------------------------
-- Rows of the column tabs
---------------------------------------------------------------------------
local wrows = {}
UI.rows = wrows

local function Cell(r, layer)
    local fs = r:CreateFontString(nil, layer or "OVERLAY", "GameFontHighlightSmall")
    fs:SetHeight(14)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
    return fs
end

-- The bars' text: 9 pt, outlined.
local function BarFont(fs)
    local file, _, flags = fs:GetFont()
    if file then fs:SetFont(file, 9, flags and flags ~= "" and flags or "OUTLINE") end
end

local function Bar(r, height)
    local holder = CreateFrame("Frame", nil, r)
    holder:SetHeight(height)
    holder.bg = Style.Texture(holder, "BACKGROUND", COLORS.shade)
    holder.bg:SetAllPoints()
    holder.bar = CreateFrame("StatusBar", nil, holder)
    holder.bar:SetPoint("TOPLEFT", 1, -1)
    holder.bar:SetPoint("BOTTOMRIGHT", -1, 1)
    holder.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    holder.bar:SetMinMaxValues(0, 1)
    holder.hatch = holder:CreateTexture(nil, "ARTWORK")
    holder.hatch:SetAllPoints()
    holder.hatch:Hide()
    holder.text = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    holder.text:SetPoint("CENTER", 0, 0)
    BarFont(holder.text)
    return holder
end

function UI.Row(frame, i)
    local r = wrows[i]
    if r then return r end
    r = CreateFrame("Frame", nil, frame)
    r:SetHeight(ROW_HEIGHT)
    r:EnableMouse(true)
    r.tipRow = true
    r:SetScript("OnEnter", function(self)
        Style.Fill(self.hover, COLORS.hoverStrong)
        self.hover:Show()
        if ns.Panel.ShowTooltip then ns.Panel.ShowTooltip(self, self.entry, false) end
    end)
    r:SetScript("OnLeave", function(self) self.hover:Hide() ns.Tooltip.HideFor(self) end)
    r.bg = Style.Texture(r, "BACKGROUND")
    r.bg:SetAllPoints()
    r.hover = Style.Texture(r, "BORDER")
    r.hover:SetAllPoints()
    r.hover:Hide()
    r.accent = Style.Texture(r, "ARTWORK")
    r.accent:SetWidth(3)
    r.accent:SetPoint("TOPLEFT")
    r.accent:SetPoint("BOTTOMLEFT")
    r.outline = Style.Border(r, COLORS.t1)
    for _, e in ipairs(r.outline) do e:Hide() end
    r.range = Cell(r)
    r.iconFrame, r.icon = Style.IconFrame(r, 12)
    r.name = Cell(r)
    r.level = Cell(r)
    r.level:SetJustifyH("CENTER")
    r.level:SetWidth(18)
    r.health = Bar(r, 11)
    r.power = Bar(r, 9)
    r.casting = Cell(r)
    r.target = Cell(r)
    r.by = Cell(r)
    r.tags = {}
    r.tagMore = Cell(r)
    r.auras = {}
    wrows[i] = r
    return r
end

-- A dense row redraws four times a second with mostly the same anchors,
-- widths, text and colours: each widget call is made only when its value
-- changed since the row last drew it (UI.Forget starts over, on a restyle).
-- The last values sit on the widget itself (_ovX, _ovT, ...); each widget
-- has one row as its parent, so x alone names its anchor.
local NIL = {}
local function At(w, r, x)   -- w's LEFT on the row's TOPLEFT, x to the right
    if w._ovX == x then return end
    w._ovX = x
    w:ClearAllPoints()
    w:SetPoint("LEFT", r, "TOPLEFT", x, -ROW_HEIGHT / 2)
end
local function Text(fs, text)
    local v = text
    if v == nil then v = NIL end
    if fs._ovT == v then return end
    fs._ovT = v
    fs:SetText(text)
end
local function Width(w, n)
    if w._ovW == n then return end
    w._ovW = n
    w:SetWidth(n)
end
local function Color(fs, c)
    local a, b, d = c[1], c[2], c[3]
    if fs._ovR == a and fs._ovG == b and fs._ovB == d then return end
    fs._ovR, fs._ovG, fs._ovB = a, b, d
    fs:SetTextColor(a, b, d)
end

local function BarColor(bar, c)
    local a, b, d = c[1], c[2], c[3]
    if bar._ovR ~= a or bar._ovG ~= b or bar._ovB ~= d then
        bar._ovR, bar._ovG, bar._ovB = a, b, d
        bar:SetStatusBarColor(a, b, d)
    end
end

-- The widest band's two texts ("38%" left, "1327 / 3500" right), made on first use.
local function Sides(holder)
    if not holder.left then
        holder.left = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        holder.left:SetPoint("LEFT", 4, 0)
        BarFont(holder.left)
        holder.right = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        holder.right:SetPoint("RIGHT", -4, 0)
        BarFont(holder.right)
    end
    return holder.left, holder.right
end

-- left / right: the split band's texts (nil: none, emptied if the bar has
-- them; Amounts makes the two font strings when it first writes them).
local function SetBarText(holder, w, frac, text, color, left, right)
    Width(holder, w)
    holder.hatch:Hide()
    if frac then
        local bar = holder.bar
        if bar._ovHidden then
            bar._ovHidden, bar._ovV = nil, nil
            bar:SetMinMaxValues(0, 1)
        end
        local value = frac < 0 and 0 or frac > 1 and 1 or frac
        if bar._ovV ~= value then bar._ovV = value bar:SetValue(value) end
        local a, b, d = color[1], color[2], color[3]
        if bar._ovR ~= a or bar._ovG ~= b or bar._ovB ~= d then
            bar._ovR, bar._ovG, bar._ovB = a, b, d
            bar:SetStatusBarColor(a, b, d)
        end
        holder.bar:Show()
    else
        holder.bar:Hide()
    end
    Text(holder.text, text)
    if holder.left then
        Text(holder.left, left or "")
        Text(holder.right, right or "")
    end
    holder:Show()
end

-- "? HP" / "?" in the unknown tone, made once (UI.Forget drops them on a refresh).
local unknownText = {}
local function Unknown(text)
    local t = unknownText[text]
    if not t then
        t = ns.ColorCode("unknown") .. text .. "|r"
        unknownText[text] = t
    end
    return t
end

-- Readable amounts by the column's width (SD.HEALTH_LAYOUT / POWER_LAYOUT):
-- the same pieces a hidden value gets. The callers make them again only
-- when a number or the width changed (h._ovA, _ovM, _ovLw); the texts, the
-- fill, the layout row and the health band (the safety tones, colour-blind
-- aware: green above half, yellow above a quarter, red below) are kept on the
-- holder until then. A palette change forgets them (UI.Forget).
local PAIR, format = "%.0f / %.0f", string.format
local function Amounts(holder, layout, w, cur, max, health)
    local row = holder._ovRow
    if holder._ovLw ~= w or not row then row = SD.Layout(layout, w) holder._ovRow = row end
    holder._ovA, holder._ovM, holder._ovLw = cur, max, w
    -- One string per text where it can (the frame's garbage): whole
    -- numbers under 10,000 as SD.Short writes them.
    local frac, text, piece = cur / max, nil, row.center or row.right
    if piece == "both" then
        if cur < 10000 and max < 10000 then
            text = format(PAIR, cur, max)
        else
            text = SD.Short(cur) .. " / " .. SD.Short(max)
        end
    elseif piece == "pct" then
        text = format(SD.FORMAT.pct, frac * 100)
    else
        text = SD.Short(cur)
    end
    if row.left then
        Sides(holder)
        holder._ovC, holder._ovL, holder._ovRt = "", format(SD.FORMAT.pct, frac * 100), text
    else
        holder._ovC, holder._ovL, holder._ovRt = text, nil, nil
    end
    holder._ovF = frac
    if health then
        local state = frac > 0.5 and "safe" or frac > 0.25 and "threshold" or "danger"
        if holder._ovState ~= state then holder._ovState, holder._ovBand = state, ns.GetColor(state) end
    end
end

-- A hidden value: the bar takes it as it is, and its colour from the curve
-- (health) or the power type; the text through ns.SecretDisplay. Where the
-- game hides more (SD.SinksAllowed false: a battleground or an arena) or a
-- widget refuses a piece, that piece falls back alone: the grey
-- fill (SD.NEUTRAL), the hatch over a bar that refused, "? HP" / "?".
local DRAWN = {}   -- a text the widget holds that the memo cannot know
local function HiddenCell(holder, w, layout, unit, value, valueRaw, max, maxRaw, color, health, powerType)
    Width(holder, w)
    local allowed = SD.SinksAllowed(unit)
    local bar = holder.bar
    bar._ovHidden, bar._ovV = true, nil
    if SD.Bar(bar, value, valueRaw, max, maxRaw) then
        holder.hatch:Hide()
        if health and allowed and SD.Color(bar, "SetStatusBarColor", unit) then
            bar._ovR = nil
        else
            BarColor(bar, color)
        end
        if not bar:IsShown() then bar:Show() end
    else
        bar:SetMinMaxValues(0, 1)
        bar:Hide()
        Style.Hatch(holder.hatch, 0.6)
        holder.hatch:Show()
    end
    if not holder:IsShown() then holder:Show() end
    local drawn = false
    if allowed then
        local row = SD.Layout(layout, w)
        local left, right = holder.left, holder.right
        if row.left then left, right = Sides(holder) end
        local pctRaw
        if health then pctRaw = SD.HealthPercent(unit) else pctRaw = SD.PowerPercent(unit, powerType) end
        drawn = SD.DrawAmounts(row, holder.text, left, right, SD.Amount(value, valueRaw), SD.Amount(max, maxRaw), pctRaw)
    end
    if drawn then
        holder.text._ovT = DRAWN
        if holder.left then holder.left._ovT, holder.right._ovT = DRAWN, DRAWN end
    else
        Text(holder.text, health and Unknown("? HP") or Unknown("?"))
        if holder.left then Text(holder.left, "") Text(holder.right, "") end
    end
end

local function HealthCell(r, c, e, v)
    local h = r.health
    if e.dead then return SetBarText(h, c.w, nil, HEX.muted .. "Dead|r") end
    if not e.unit then return SetBarText(h, c.w, nil, HEX.muted .. "–|r") end
    local hp, max, w = v.hp, v.hpMax, c.w
    if hp and max then
        if h._ovA ~= hp or h._ovM ~= max or h._ovLw ~= w then Amounts(h, SD.HEALTH_LAYOUT, w, hp, max, true) end
        return SetBarText(h, w, h._ovF, h._ovC, h._ovBand, h._ovL, h._ovRt)
    end
    HiddenCell(h, w, SD.HEALTH_LAYOUT, e.unit, v.hp, v.hpRaw, v.hpMax, v.hpMaxRaw, SD.NEUTRAL, true)
end

local function PowerCell(r, c, e, v)
    local h = r.power
    if not e.unit or e.dead then return SetBarText(h, c.w, nil, HEX.muted .. "–|r") end
    local p, max, w = v.power, v.powerMax, c.w
    if p and max then
        if h._ovA ~= p or h._ovM ~= max or h._ovLw ~= w then Amounts(h, SD.POWER_LAYOUT, w, p, max) end
        return SetBarText(h, w, h._ovF, h._ovC, ns.PowerColor(v.powerToken))
    end
    if type(v.powerRaw) ~= "nil" or type(v.powerMaxRaw) ~= "nil" then
        local color = v.powerToken and ns.PowerColor(v.powerToken) or SD.NEUTRAL
        return HiddenCell(h, w, SD.POWER_LAYOUT, e.unit, v.power, v.powerRaw, v.powerMax, v.powerMaxRaw, color, false, v.powerType)
    end
    SetBarText(h, c.w, nil, HEX.muted .. "–|r")
end

-- The cast: its name (hidden, through the text where the game lets it;
-- else "Casting ?"), the time left at the cell's right and a thin bar the
-- game runs from its own duration object (none where it refuses).
local function CastBar(r)
    local b = r.castBar
    if b then return b end
    b = CreateFrame("StatusBar", nil, r)
    b:SetHeight(2)
    b:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    local c = ns.GetColor("threshold")
    b:SetStatusBarColor(c[1], c[2], c[3])
    b:Hide()
    b.time = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.time:SetJustifyH("RIGHT")
    BarFont(b.time)
    b.time:Hide()
    r.castBar = b
    return b
end
local TIME_W = 24
local function CastCell(r, c, e, v)
    local fs = r.casting
    At(fs, r, c.x)
    local unit = e.unit
    local cast = v and unit and v.casting
    local b = r.castBar
    if not cast then
        -- No cast: the text alone (the common case, kept short).
        if b and b._ovOn then b._ovOn = nil b:Hide() b.time:Hide() end
        Width(fs, c.w)
        Text(fs, v and OV.CastText(e, v) or (HEX.muted .. "–|r"))
        fs:Show()
        return
    end
    local timer, time = false, false
    local hidden = cast == "?"
    local allowed = (not hidden) or SD.SinksAllowed(unit)
    if hidden and allowed and SD.CastName(fs, v.castingRaw) then
        fs._ovT = DRAWN
    else
        Text(fs, OV.CastText(e, v))
    end
    if allowed then
        b = CastBar(r)
        timer = SD.CastTimer(b, unit, v.channeling)
        time = SD.CastTime(b.time, unit, v.channeling)
    end
    if b then
        b._ovOn = (timer or time) and true or nil
        if timer then
            b:ClearAllPoints()
            b:SetPoint("BOTTOMLEFT", r, "TOPLEFT", c.x, -ROW_HEIGHT + 2)
            b:SetWidth(c.w)
            b:Show()
        elseif b:IsShown() then
            b:Hide()
        end
        if time then
            b.time:ClearAllPoints()
            b.time:SetPoint("RIGHT", r, "TOPLEFT", c.x + c.w, -ROW_HEIGHT / 2)
            b.time:Show()
        elseif b.time:IsShown() then
            b.time:Hide()
        end
    end
    Width(fs, time and (c.w - TIME_W) or c.w)
    fs:Show()
end

-- The three cells by themselves (a row, its column { x, w }, the entry and its vitals).
UI.HealthCell, UI.PowerCell, UI.CastCell = HealthCell, PowerCell, CastCell

local function Tag(r, j)
    local t = r.tags[j]
    if not t then t = Style.Tag(r) r.tags[j] = t end
    return t
end

-- Tags left to right while they fit; a narrow piece shows the strongest
-- and "+N". Out-of-view rows say how long ago.
local function TagsCell(r, c, e, narrow)
    local list = OV.TagList(e, tagScratch)
    local x, shown, faded = c.x, 0, nil
    local limit = narrow and 1 or TAGS_PER_ROW
    for j = 1, list.n do
        local it = list[j]
        if it.tone == "faded" then
            faded = it.text
        elseif shown < limit then
            local t = Tag(r, shown + 1)
            if it.tone == "unknownWord" then
                t:Set("", "unknown")
                t.text:SetText(ns.ColorCode("unknown") .. it.text .. "|r")
                t.shown = it.text
                t:SetWidth(math.floor((t.text:GetStringWidth() or 30) + 10.5))
            else
                t:Set(it.text, it.tone, it.glyph)
            end
            local w = t:GetWidth() or 30
            if x + w > c.x + c.w - (narrow and 18 or 0) and shown > 0 then
                t:Hide()
                limit = shown
            else
                At(t, r, x)
                t:Show()
                shown, x = shown + 1, x + w + 3
            end
        end
    end
    -- Only the tags shown last time need hiding (r.tagsOn): the others are.
    for j = shown + 1, math.min(r.tagsOn or #r.tags, #r.tags) do r.tags[j]:Hide() end
    r.tagsOn = shown
    local rest = list.n - shown - (faded and 1 or 0)
    At(r.tagMore, r, x)
    if faded then
        Text(r.tagMore, HEX.muted .. faded .. "|r")
        Width(r.tagMore, c.x + c.w - x)
        r.tagMore:Show()
    elseif rest > 0 then
        Text(r.tagMore, HEX.muted .. "+" .. rest .. "|r")
        Width(r.tagMore, 24)
        r.tagMore:Show()
    else
        r.tagMore:Hide()
    end
end

local buffs, debuffs = {}, {}
local function AurasCell(r, c, e)
    local n = 0
    if e.unit then
        local fit = math.floor(c.w / 14)
        local nb, hb = ns.ReadAuras(e.unit, "HELPFUL", 40, buffs)
        local nd, hd = ns.ReadAuras(e.unit, "HARMFUL", 40, debuffs)
        local hidden = hb + hd > 0
        local function Put(a, harmful)
            if n >= fit - (hidden and 1 or 0) then return end
            n = n + 1
            local icon = r.auras[n]
            if not icon then
                icon = r:CreateTexture(nil, "ARTWORK")
                icon:SetSize(12, 12)
                icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                r.auras[n] = icon
            end
            if a.icon then icon:SetTexture(a.icon)
            elseif not pcall(icon.SetTexture, icon, a.iconRaw) then icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark") end
            At(icon, r, c.x + (n - 1) * 14)
            icon:Show()
        end
        for i = 1, nd do Put(debuffs[i], true) end
        for i = 1, nb do Put(buffs[i], false) end
        if hidden and n < fit then
            n = n + 1
            local icon = r.auras[n] or r:CreateTexture(nil, "ARTWORK")
            r.auras[n] = icon
            icon:SetSize(12, 12)
            icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
            At(icon, r, c.x + (n - 1) * 14)
            icon:Show()
        end
    end
    for j = n + 1, #r.auras do r.auras[j]:Hide() end
end

local function PlaceText(fs, r, c, text)
    At(fs, r, c.x)
    Width(fs, c.w)
    Text(fs, text)
    fs:Show()
end

local CLASS_ICONS = "Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"

-- Fills a dense row; returns its height.
function UI.FillRow(r, e, def, L, index)
    r.entry = e
    Width(r, L.width - 2)
    local list = ns.ListOf(e.key)
    local edge = OV.Edge(e, list)
    r.edgeTone = edge
    local edgeKey = edge or NIL
    if r._ovEdge ~= edgeKey then
        r._ovEdge = edgeKey
        ns.Panel.PaintEdge(r.accent, edge)
    end
    local fill = edge == "suggested" and 2 or index % 2
    if r._ovFill ~= fill then
        r._ovFill = fill
        if edge == "suggested" then
            r.bg:SetColorTexture(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 0.13)
        else
            Style.Fill(r.bg, index % 2 == 0 and COLORS.stripe or COLORS.clear)
        end
    end
    local isTarget = e.unit and edge ~= "suggested" and S.Call(UnitIsUnit, e.unit, "target") or false
    for _, t in ipairs(r.outline) do t:SetShown(isTarget and true or false) end
    local v = e.unit and ns.ReadVitals(e.unit, vitals, OV.KnownHealth(e)) or nil
    local on = r.on or {}
    r.on = on
    for k in pairs(on) do on[k] = nil end
    for _, c in ipairs(L.cols) do
        on[c.id] = true
        if c.id == "range" then
            PlaceText(r.range, r, c, OV.RangeText(e, L.narrow))
        elseif c.id == "name" then
            At(r.iconFrame, r, c.x)
            local tc = e.classFile and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[e.classFile]
            local iconKey = tc or NIL
            if r.icon._ovIcon ~= iconKey then
                r.icon._ovIcon = iconKey
                if tc then
                    r.icon:SetTexture(CLASS_ICONS)
                    r.icon:SetTexCoord(tc[1], tc[2], tc[3], tc[4])
                else
                    r.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
                    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                end
            end
            local cc = e.classFile and ns.ClassColor(e.classFile) or (e.hostile and ns.GetColor("danger")) or COLORS.t1
            At(r.name, r, c.x + 16)      -- NAME_ICON
            Width(r.name, c.w - 38)      -- NAME_ICON + 22
            Text(r.name, ns.Panel.DisplayName(e) or ns.UnknownText("?"))
            Color(r.name, cc)
            if not r.level._ovAt then
                r.level._ovAt = true
                r.level:ClearAllPoints()
                r.level:SetPoint("LEFT", r.name, "RIGHT", 2, 0)
            end
            local known = e.level or e.skull
            local lc = known and ns.LevelColor(e) or ns.GetColor("unknown")
            Text(r.level, ns.LevelText(e))
            Color(r.level, lc)
            r.level:Show()
        elseif c.id == "health" then
            At(r.health, r, c.x)
            HealthCell(r, c, e, v or vitals)
        elseif c.id == "power" then
            At(r.power, r, c.x)
            PowerCell(r, c, e, v or vitals)
        elseif c.id == "casting" then
            -- A row that never showed a cast: the plain text, as other columns.
            if r.castBar or (v and v.casting) then
                CastCell(r, c, e, v)
            else
                PlaceText(r.casting, r, c, v and OV.CastText(e, v) or (HEX.muted .. "–|r"))
            end
        elseif c.id == "target" then
            PlaceText(r.target, r, c, v and OV.TargetText(e, v) or (HEX.muted .. "–|r"))
        elseif c.id == "by" then
            PlaceText(r.by, r, c, OV.ByText(e))
        elseif c.id == "tags" then
            TagsCell(r, c, e, c.w < 150)
        elseif c.id == "auras" then
            AurasCell(r, c, e)
        end
    end
    if not on.power then r.power:Hide() end
    if not on.health then r.health:Hide() end
    if not on.casting then
        r.casting:Hide()
        if r.castBar then r.castBar:Hide() r.castBar.time:Hide() r.castBar._ovOn = nil end
    end
    if not on.target then r.target:Hide() end
    if not on.by then r.by:Hide() end
    if not on.tags then
        for _, t in ipairs(r.tags) do t:Hide() end
        r.tagsOn = 0
        r.tagMore:Hide()
    end
    if not on.auras then for _, a in ipairs(r.auras) do a:Hide() end end
    local alpha = e.unit and 1 or 0.55
    if r._ovAlpha ~= alpha then r._ovAlpha = alpha r:SetAlpha(alpha) end
    r:Show()
    return ROW_HEIGHT
end

-- Restyled (theme, fonts): every dense row draws in full again.
local MEMO = { "_ovX", "_ovT", "_ovW", "_ovR", "_ovG", "_ovB", "_ovV", "_ovEdge", "_ovFill", "_ovIcon",
    "_ovAt", "_ovAlpha", "_ovY", "_ovParent", "_ovA", "_ovM", "_ovC", "_ovL", "_ovRt", "_ovLw", "_ovF", "_ovBand", "_ovState", "_ovRow" }
local function ForgetIn(t)
    if type(t) ~= "table" then return end
    for _, k in ipairs(MEMO) do t[k] = nil end
end
function UI.Forget()
    for k in pairs(unknownText) do unknownText[k] = nil end
    if drawnHead then
        ForgetHead(drawnHead) ForgetHead(drawnHead.more)
        for _, b in ipairs(drawnHead.cells or {}) do ForgetHead(b) end
    end
    for _, r in ipairs(wrows) do
        ForgetIn(r)
        for k, w in pairs(r) do
            if k ~= "entry" and type(w) == "table" then
                ForgetIn(w)
                ForgetIn(w.bar) ForgetIn(w.text) ForgetIn(w.hatch) ForgetIn(w.left) ForgetIn(w.right)
                if k == "tags" or k == "auras" or k == "outline" then
                    for _, x in ipairs(w) do ForgetIn(x) end
                end
            end
        end
    end
end

-- Places a dense row at y below the panel's top.
function UI.PlaceRow(frame, r, y)
    if r._ovY == y and r._ovParent == frame then return end
    r._ovY, r._ovParent = y, frame
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, y)
end

function UI.HideRows(from)
    for i = from or 1, #wrows do
        wrows[i]:Hide()
        wrows[i].entry = nil
    end
end

---------------------------------------------------------------------------
-- Sorting the column tabs (Range by bracket, never by a distance; a hidden
-- value sorts last either way; out of view last of all).
---------------------------------------------------------------------------
local sortCol, sortDesc = "range", false
local keys = setmetatable({}, { __mode = "k" })
-- In a fight the item checks are refused: rows with a bracket first, then the
-- "? yd" rows in their order before the fight (preFight: entry -> its place in
-- the last Range sort out of combat), then out of view.
local preFight = setmetatable({}, { __mode = "k" })
local fightRange = false

local function Key(e)
    if not e.unit then return nil end
    if sortCol == "range" then
        if e.rangeOK then return e.lo or 0 end
        if fightRange then return nil end   -- after the bracketed rows (Before)
        return 0   -- unknown sorts as close, never below a known far one
    elseif sortCol == "name" then
        return tostring(e.name or "~")
    elseif sortCol == "health" then
        local f = OV.facts[e]
        return f and f.pct or nil
    elseif sortCol == "power" then
        local p = S.Call(UnitPower, e.unit)
        local m = S.Call(UnitPowerMax, e.unit)
        if type(p) == "number" and type(m) == "number" and m > 0 then return p / m end
        return nil
    elseif sortCol == "casting" then
        local cast, secret = S.Call(UnitCastingInfo, e.unit)
        if secret then return nil end
        return cast and 0 or 1
    elseif sortCol == "target" then
        local has, secret = S.Call(UnitExists, e.unit .. "target")
        if secret then return nil end
        return has and 0 or 1
    elseif sortCol == "by" then
        local f = OV.facts[e]
        return -((f and f.by or 0) + (f and f.you and 1 or 0))
    elseif sortCol == "tags" then
        local edge = OV.Edge(e, ns.ListOf(e.key))
        return (edge == "suggested" and 0) or (edge == "danger" and 1) or (edge == "fact" and 2) or (edge == "unknown" and 3) or 4
    end
    return 0
end

local function Before(a, b)
    local ka, kb = keys[a], keys[b]
    local la, lb = a.unit and 0 or 1, b.unit and 0 or 1
    if la ~= lb then return la < lb end
    if not a.unit then return (a.lastSeen or 0) > (b.lastSeen or 0) end
    if ka == false or kb == false then
        if ka ~= kb then return kb == false end
        if fightRange then
            local pa, pb = preFight[a] or math.huge, preFight[b] or math.huge
            if pa ~= pb then return pa < pb end
        end
    elseif ka ~= kb then
        if sortDesc then return ka > kb end
        return ka < kb
    end
    return tostring(a.key or "") < tostring(b.key or "")
end

function UI.Sort(list, def)
    if def.sort == "threat" then return list end
    sortCol, sortDesc = def.sort or "range", def.desc and true or false
    fightRange = sortCol == "range" and ns.RangeChecksRefused()
    for _, e in ipairs(list) do
        local k = Key(e)
        if k == nil then k = false end
        keys[e] = k
    end
    table.sort(list, Before)
    if sortCol == "range" and not fightRange then
        for i, e in ipairs(list) do preFight[e] = i end
    end
    return list
end
