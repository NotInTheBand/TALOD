-- TALOD - every tooltip the addon writes goes through here, so they all
-- read the same: one set of line kinds (title, line, label → value, more,
-- note, hint) and one set of tones. Modules never call GameTooltip:AddLine /
-- AddDoubleLine / SetText / SetOwner themselves (tests/run.py checks it).
--
-- Three ways in:
--   Tip.Text(owner, { title, line, ... })      plain text tooltip
--   Tip.Item(owner, link, extra)               the game's item tooltip + lines
--   local t = Tip.Open(owner) ... t:Show()     anything else (builder below)
-- and, for the game's own item tooltips (bags, bank, chat links):
--   Tip.AddItemSection(key, order, fn(t, id))  lines under every item tooltip
--   Tip.AddItemExtra(key, { show, hide })      a frame shown with the tooltip

local ADDON_NAME, ns = ...

local Tip = {}
ns.Tooltip = Tip

---------------------------------------------------------------------------
-- Tones: what a color means, never a raw RGB in a module. Safety tones go
-- through ns.GetColor (colorblind aware), read at the time of the line.
---------------------------------------------------------------------------
local TONES = {
    title = { 1, 1, 1 }, text = { 1, 1, 1 }, value = { 1, 1, 1 },
    label = { 0.8, 0.8, 0.8 },
    muted = { 0.62, 0.62, 0.62 }, dim = { 0.45, 0.45, 0.45 },
    good = { 0.25, 1, 0.25 }, bad = { 1, 0.31, 0.31 }, gold = { 1, 0.82, 0 },
    hint = { 0.3, 1, 0.3 }, source = { 0.78, 0.71, 0.55 },
    accent = { 1, 0.50, 0.25 }, compare = { 0.35, 0.63, 1 },
}
local SAFETY = { safe = true, threshold = true, danger = true, unknown = true }
Tip.TONES = TONES

-- A tone name, an {r, g, b} list or an {r =, g =, b =} table → r, g, b.
local function RGB(tone, fallback)
    if type(tone) == "table" then
        if tone.r then return tone.r, tone.g, tone.b end
        return tone[1], tone[2], tone[3]
    end
    if SAFETY[tone] then
        local c = ns.GetColor(tone)
        return c[1], c[2], c[3]
    end
    local c = TONES[tone] or TONES[fallback] or TONES.text
    return c[1], c[2], c[3]
end
Tip.RGB = RGB

---------------------------------------------------------------------------
-- Builder: one per tooltip frame, reset by Open / On.
---------------------------------------------------------------------------
local Builder = {}
Builder.__index = Builder
local builders = setmetatable({}, { __mode = "k" })

local function Bind(tooltip, empty)
    local t = builders[tooltip]
    if not t then
        t = setmetatable({ tip = tooltip }, Builder)
        builders[tooltip] = t
    end
    t.n = empty and 0 or 1
    t.header = nil
    -- Set again by Tip.Open: a builder is kept per tooltip, and the game's
    -- item tooltip (Tip.On) must never be placed as a row's.
    t.rowOwner = nil
    return t
end

-- A builder on GameTooltip, owned by `owner`, empty. A row's tooltip
-- (owner.tipRow, no anchor asked for) is placed when shown (Tip.PlaceOnRow).
local Unwrap
function Tip.Open(owner, anchor)
    Unwrap()
    -- anchor "ROW": a list row's tooltip whatever its owner says (the Loot page's item rows).
    local onRow = anchor == "ROW" or (anchor == nil and type(owner) == "table" and owner.tipRow == true)
    GameTooltip:SetOwner(owner, onRow and "ANCHOR_NONE" or anchor or "ANCHOR_RIGHT")
    local t = Bind(GameTooltip, true)
    t.rowOwner = onRow and owner or nil
    t.gainId = nil   -- set by the item tooltip's gain section when it writes the gain
    return t
end

---------------------------------------------------------------------------
-- A row's tooltip: above the row, at its left edge; below it when there is
-- no room above; never past a screen edge (moved in from the right, and at
-- the bottom edge when it fits neither above nor below). Worked out in
-- screen pixels, so the row's and the tooltip's scales may differ. Returns
-- "above", "below" or nil (no edges yet: the middle of the screen).
---------------------------------------------------------------------------
local ROW_GAP = 2
-- A row's tooltip is at most ROW_TIP_MAX wide (or the screen less
-- ROW_TIP_MARGIN): a longer left line is given that width and wraps, and the
-- game sizes the box from the wrapped lines when shown again. The lines are
-- the game's own (GameTooltipTextLeftN), shared with every tooltip, so the
-- width is given back (0 = sized by its text) at the next open and on hide.
local ROW_TIP_MAX, ROW_TIP_MARGIN, ROW_TIP_PAD, ROW_TIP_BOTTOM = 420, 16, 20, 4
local ROW_PAIR_GAP = 20       -- the game's space between a label and its value
local wrapped = {}
Unwrap = function()
    for i = #wrapped, 1, -1 do
        local fs = wrapped[i]
        wrapped[i] = nil
        fs:SetWidth(0)
    end
end
local unwrapHooked = false

-- The widest a row tooltip's line may be (in the tooltip's own scale).
local function RowCap(tip)
    local ts, us = tip:GetEffectiveScale() or 1, UIParent:GetEffectiveScale() or 1
    local sw = (UIParent:GetWidth() or 0) * us / ts
    return math.min(ROW_TIP_MAX, sw - ROW_TIP_MARGIN) - ROW_TIP_PAD
end
Tip.RowCap = RowCap

-- Returns true when a line was given the capped width.
function Tip.WrapRow(tip)
    local name = tip.GetName and tip:GetName()
    local n = tip.NumLines and tip:NumLines()
    if type(name) ~= "string" or type(n) ~= "number" then return false end
    local cap = RowCap(tip)
    if cap <= 0 then return false end
    local any = false
    for i = 1, n do
        local left, right = _G[name .. "TextLeft" .. i], _G[name .. "TextRight" .. i]
        local rightText = right and right.IsShown and right:IsShown() and right:GetText()
        local sw2 = left and left.GetStringWidth and left:GetStringWidth()
        -- A label + value line keeps its layout; only a line of its own wraps.
        if type(sw2) == "number" and sw2 > cap and not (type(rightText) == "string" and rightText ~= "" and rightText ~= " ") then
            left:SetWidth(cap)
            if left.SetWordWrap then left:SetWordWrap(true) end
            wrapped[#wrapped + 1] = left
            any = true
        end
    end
    if any and not unwrapHooked and tip == GameTooltip and tip.HookScript then
        unwrapHooked = true
        tip:HookScript("OnHide", Unwrap)
    end
    return any
end

function Tip.PlaceOnRow(tip, owner)
    tip:ClearAllPoints()
    local left, top, bottom = owner:GetLeft(), owner:GetTop(), owner:GetBottom()
    local w, h = tip:GetWidth(), tip:GetHeight()
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
    if not (left and top and bottom and w and h and sw and sh and w > 0 and h > 0) then
        -- Never anchored to the row itself: a row may be a secure
        -- (protected) button, and the tooltip would take on its protection.
        tip:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
        return nil
    end
    local os, ts, us = owner:GetEffectiveScale() or 1, tip:GetEffectiveScale() or 1, UIParent:GetEffectiveScale() or 1
    left, top, bottom = left * os, top * os, bottom * os
    w, h, sw, sh = w * ts, h * ts, sw * us, sh * us
    local gap = ROW_GAP * ts
    local x = math.max(0, math.min(left, sw - w))
    if top + gap + h <= sh then
        tip:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x / ts, (top + gap) / ts)
        return "above"
    end
    local y = math.min(sh, math.max(h, bottom - gap))
    tip:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / ts, y / ts)
    return "below"
end

-- A builder appending to a tooltip someone else filled (the game's item
-- tooltip). `header`: shown once, above the first line added.
function Tip.On(tooltip, header)
    local t = Bind(tooltip, false)
    t.header = header
    return t
end

function Builder:Header()
    if not self.header then return end
    local h = self.header
    self.header = nil
    self:Line(h, "accent", false)
end

-- First line of an empty tooltip is its title (the game's bigger font).
function Builder:Title(text, tone)
    if text == nil then return self end
    if self.n == 0 then
        local r, g, b = RGB(tone, "title")
        -- A row's tooltip wraps every line of its own (its width is capped).
        if self.rowOwner then self.tip:SetText(text, r, g, b, 1, true) else self.tip:SetText(text, r, g, b) end
        self.n = 1
        return self
    end
    return self:Line(text, tone or "title", false)
end

-- A left-aligned line; wraps unless wrap == false.
function Builder:Line(text, tone, wrap)
    if text == nil then return self end
    if self.n == 0 then return self:Title(text, tone) end
    self:Header()
    local r, g, b = RGB(tone, "text")
    self.tip:AddLine(text, r, g, b, wrap ~= false or self.rowOwner ~= nil)
    self.n = self.n + 1
    return self
end

-- label on the left, value on the right.
function Builder:Pair(label, value, tone, labelTone)
    if value == nil then return self end
    if self.n == 0 then self:Title(" ") end
    self:Header()
    local lr, lg, lb = RGB(labelTone, "label")
    local r, g, b = RGB(tone, "value")
    local tip = self.tip
    tip:AddDoubleLine(label or " ", tostring(value), lr, lg, lb, r, g, b)
    self.n = self.n + 1
    -- A row's tooltip is capped in width, and the game cuts a value that does
    -- not fit beside its label ("10c ea..."): such a line becomes one line,
    -- "Label: value", that wraps (Tip.WrapRow), never cut. Built from our own
    -- label and value, never read back from the line.
    if self.rowOwner then
        local name, n = tip.GetName and tip:GetName(), tip.NumLines and tip:NumLines()
        local left = type(name) == "string" and type(n) == "number" and _G[name .. "TextLeft" .. n]
        local right = left and _G[name .. "TextRight" .. n]
        local lw, rw = left and left:GetStringWidth(), right and right:GetStringWidth()
        if type(lw) == "number" and type(rw) == "number" and lw + rw + ROW_PAIR_GAP > RowCap(tip) then
            left:SetText((label and label ~= " " and (label .. ": ") or "")
                .. string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
                .. tostring(value) .. "|r")
            right:SetText("")
            right:Hide()
        end
    end
    return self
end

-- label on the left; on the right fmt with values the game may hide (its
-- widgets show what addons cannot read): the line's own text takes them in
-- pcall. False when it refused them (the right side is left blank).
function Builder:PairFormatted(label, tone, fmt, ...)
    local SD = ns.SecretDisplay
    if SD and SD.Fits and not SD.Fits(fmt, ...) then return false end
    if self.n == 0 then self:Title(" ") end
    self:Header()
    local tip = self.tip
    local lr, lg, lb = RGB(nil, "label")
    local r, g, b = RGB(tone, "value")
    tip:AddDoubleLine(label or " ", " ", lr, lg, lb, r, g, b)
    self.n = self.n + 1
    local name = tip.GetName and tip:GetName()
    local n = tip.NumLines and tip:NumLines()
    local fs = type(name) == "string" and type(n) == "number" and _G[name .. "TextRight" .. n]
    if not fs then return false end
    if pcall(fs.SetFormattedText, fs, fmt, ...) then return true end
    fs:SetText("")
    return false
end

-- A detail under the last Pair, on the right (muted by default).
function Builder:More(text, tone)
    if text == nil or text == "" then return self end
    return self:Pair(" ", text, tone or "muted")
end

function Builder:Note(text) return self:Line(text, "muted") end
function Builder:Hint(text) return self:Line(text, "hint") end
function Builder:Blank() return self:Line(" ", "text", false) end

-- Several lines at once: strings, or { text, tone } / { text, r, g, b }.
function Builder:Lines(list)
    for _, l in ipairs(list or {}) do
        if type(l) == "table" then
            if type(l[2]) == "number" then self:Line(l[1], { l[2], l[3] or 1, l[4] or 1 })
            else self:Line(l[1], l[2]) end
        else
            self:Line(l)
        end
    end
    return self
end

-- The game's own tooltip for an item link / a unit; true when it worked.
function Builder:Item(link)
    if type(link) ~= "string" then return false end
    local ok = pcall(self.tip.SetHyperlink, self.tip, link)
    if ok then self.n = math.max(self.n, 1) end
    return ok
end

function Builder:Spell(id)
    if type(id) ~= "number" or not self.tip.SetSpellByID then return false end
    local ok = pcall(self.tip.SetSpellByID, self.tip, id)
    if ok then self.n = math.max(self.n, 1) end
    return ok
end

function Builder:Unit(unit)
    if not unit then return false end
    local ok = pcall(self.tip.SetUnit, self.tip, unit)
    if ok then self.n = math.max(self.n, 1) end
    return ok
end

-- Where the tooltip sits, for owners that place it themselves (charts).
function Builder:Place(point, relative, relPoint, x, y)
    self.tip:ClearAllPoints()
    self.tip:SetPoint(point, relative, relPoint, x, y)
    return self
end

function Builder:Show()
    self.tip:Show()
    -- Its size is known once shown: capped (wrapped and shown again to
    -- size the box), then placed.
    if self.rowOwner then
        if Tip.WrapRow(self.tip) then
            self.tip:Show()
            -- Room under the last wrapped line, so its descenders never sit on
            -- the border (the box is sized again at the next Show).
            local h = self.tip:GetHeight()
            if type(h) == "number" and h > 0 then self.tip:SetHeight(h + ROW_TIP_BOTTOM) end
        end
        Tip.PlaceOnRow(self.tip, self.rowOwner)
    end
    return self
end

---------------------------------------------------------------------------
-- Shortcuts
---------------------------------------------------------------------------
-- lines[1] is the title, the rest wrap in white.
-- lines.hint (optional): a last line in the hint tone ("Click: ...").
function Tip.Text(owner, lines, anchor)
    local t = Tip.Open(owner, anchor)
    for i, line in ipairs(lines or {}) do
        if i == 1 then t:Title(line) else t:Line(line) end
    end
    if type(lines) == "table" and lines.hint then t:Hint(lines.hint) end
    return t:Show()
end

-- The item's own tooltip, then `extra` lines ({ text, tone } or { text, r, g, b }).
function Tip.Item(owner, link, extra)
    if type(link) ~= "string" then return end
    local t = Tip.Open(owner)
    t:Item(link)
    t:Lines(extra)
    return t:Show()
end

function Tip.Hide() GameTooltip:Hide() end

-- Hides only when `owner` still has it (another frame may have taken it).
function Tip.HideFor(owner)
    if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
end

-- An OnLeave script that hides the tooltip.
function Tip.OnLeave() GameTooltip:Hide() end

---------------------------------------------------------------------------
-- The game's item tooltips: one hook, sections from the modules.
---------------------------------------------------------------------------
local sections, extras, extraList = {}, {}, {}

-- fn(t, id) adds lines with the builder; order sorts the sections.
function Tip.AddItemSection(key, order, fn)
    for i = #sections, 1, -1 do
        if sections[i].key == key then table.remove(sections, i) end
    end
    sections[#sections + 1] = { key = key, order = order or 50, fn = fn }
    table.sort(sections, function(a, b) return a.order < b.order end)
end

-- spec.show(tooltip, id) / spec.hide(): a frame that goes with GameTooltip
-- (the price graph). hide runs when the tooltip hides or is cleared.
function Tip.AddItemExtra(key, spec)
    if not extras[key] then extraList[#extraList + 1] = key end
    extras[key] = spec
end

local function HideExtras()
    for _, key in ipairs(extraList) do
        local h = extras[key].hide
        if h then ns.SafeCall(h) end
    end
end

local extraHooked
local function HookExtras(tooltip)
    if extraHooked or not tooltip.HookScript then return end
    extraHooked = true
    tooltip:HookScript("OnHide", HideExtras)
    pcall(tooltip.HookScript, tooltip, "OnTooltipCleared", HideExtras)
end

-- Every section's lines for item `id` on `tooltip`, under one header.
function Tip.ItemLines(tooltip, id)
    if tooltip == GameTooltip then
        HookExtras(tooltip)
        for _, key in ipairs(extraList) do
            local s = extras[key].show
            if s then ns.SafeCall(s, tooltip, id) end
        end
    end
    if type(id) ~= "number" then return end
    local t = Tip.On(tooltip, ns.TITLE)
    -- Amounts under item tooltips show the coin icons (ns.Money).
    for _, s in ipairs(sections) do ns.SafeCall(ns.WithCoins, s.fn, t, id) end
    if t.header == nil then tooltip:Show() end   -- resize when lines were added
end

-- Draws the game's item tooltip again when it still shows item `id` (a
-- section's data landed from the background after the hover). The newer
-- engine re-reads its data. Classic Era has no RefreshData: only a bag slot
-- button that still holds the item is shown again (SetBagItem for its bag
-- and slot); any other owner waits for the next hover. Another frame's
-- OnEnter is never run (it could taint a Blizzard button or set off other
-- addons). True when it was redrawn.
function Tip.RefreshItem(id)
    local tip = GameTooltip
    if not tip or type(tip.IsShown) ~= "function" or not tip:IsShown() then return false end
    if type(tip.GetItem) ~= "function" then return false end
    local ok, _, link = pcall(tip.GetItem, tip)
    link = ok and ns.Secret.Value(link) or nil
    local shown = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
    if not shown or shown ~= id then return false end
    if type(tip.RefreshData) == "function" then return (pcall(tip.RefreshData, tip)) end
    if type(tip.SetBagItem) ~= "function" or type(tip.GetOwner) ~= "function" then return false end
    local okOwner, owner = pcall(tip.GetOwner, tip)
    if not okOwner or type(owner) ~= "table" or type(owner.GetID) ~= "function" or type(owner.GetParent) ~= "function" then
        return false
    end
    local okP, parent = pcall(owner.GetParent, owner)
    if not okP or type(parent) ~= "table" or type(parent.GetID) ~= "function" then return false end
    local okB, bag = pcall(parent.GetID, parent)
    local okS, slot = pcall(owner.GetID, owner)
    bag, slot = okB and ns.Secret.Value(bag) or nil, okS and ns.Secret.Value(slot) or nil
    if type(bag) ~= "number" or type(slot) ~= "number" then return false end
    -- Only a slot that holds this very item: then the owner is that bag slot.
    local C = C_Container or {}
    local linkFn = C.GetContainerItemLink or GetContainerItemLink
    if type(linkFn) ~= "function" then return false end
    local okL, inSlot = pcall(linkFn, bag, slot)
    inSlot = okL and ns.Secret.Value(inSlot) or nil
    if type(inSlot) ~= "string" or tonumber(inSlot:match("item:(%d+)")) ~= id then return false end
    return (pcall(tip.SetBagItem, tip, bag, slot))
end

local hooked = false
function Tip.HookItems()
    if hooked then return end
    hooked = true
    -- Newer engine: one hook for every item tooltip.
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            local id = type(data) == "table" and ns.Secret.Value(data.id) or nil
            if tooltip == GameTooltip or tooltip == ItemRefTooltip then
                -- Counted in the addon's share of the frame (/talod perf frames).
                local D = ns.Data
                local spend = D and D.SpendBegin and D.SpendBegin()
                pcall(Tip.ItemLines, tooltip, id)
                if spend ~= nil then D.SpendEnd(spend) end
            end
        end)
        return
    end
    -- Classic Era: OnTooltipSetItem.
    for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
        if tip and tip.HookScript then
            tip:HookScript("OnTooltipSetItem", function(self)
                local D = ns.Data
                local spend = D and D.SpendBegin and D.SpendBegin()
                local _, link = self:GetItem()
                local id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
                pcall(Tip.ItemLines, self, id)
                if spend ~= nil then D.SpendEnd(spend) end
            end)
        end
    end
end

---------------------------------------------------------------------------
-- Reading an item's lines without showing anything: a hidden tooltip of our
-- own (never shown, never hooked), for a client with no C_TooltipInfo (the
-- simulator's "Equip:" lines on Classic Era). { { leftText, rightText }, ... },
-- nil when it cannot be read, nil + true when a line was secret.
---------------------------------------------------------------------------
local scanner
function Tip.ScanItemLines(itemId)
    if type(CreateFrame) ~= "function" or not WorldFrame or not itemId then return nil end
    local name = ns.FRAME .. "ScanTooltip"
    if not scanner then
        local ok, frame = pcall(CreateFrame, "GameTooltip", name, nil, "GameTooltipTemplate")
        if not ok or type(frame) ~= "table" or not frame.SetHyperlink or not frame.NumLines then return nil end
        scanner = frame
    end
    local ok = pcall(function()
        scanner:SetOwner(WorldFrame, "ANCHOR_NONE")
        scanner:ClearLines()
        scanner:SetHyperlink("item:" .. itemId)
    end)
    if not ok then return nil end
    local S = ns.Secret
    local okN, n = pcall(scanner.NumLines, scanner)
    n = okN and type(n) == "number" and n or 0
    local lines = {}
    for i = 1, n do
        local l, r = _G[name .. "TextLeft" .. i], _G[name .. "TextRight" .. i]
        local lt = l and l.GetText and l:GetText()
        local rt = r and r.GetText and r:GetText()
        if S and (S.IsSecret(lt) or S.IsSecret(rt)) then
            scanner:Hide()
            return nil, true
        end
        lines[i] = { leftText = lt, rightText = rt }
    end
    scanner:Hide()
    return lines
end

ns.RegisterModule("Tooltip", {
    init = function() Tip.HookItems() end,
})
