-- TALOD - Craft tracker window: a floating window for one recipe (opened
-- from the Market's Crafting tab): what you need, the cheapest route (buy or
-- make each part), what is in your bags or mailbox, and a Craft next button
-- (one click = one game command, CraftTrack.CraftNext).

local ADDON_NAME, ns = ...
local Style = ns.Style
local COLORS, HEX = Style.COLORS, Style.HEX
local Track = ns.CraftTrack

local UI = {}
ns.CraftTrackUI = UI

local frame
local preview          -- { r, n }: a recipe shown but not tracked yet

local function db() return ns.DB() end
local function Money(c)
    if not c then return HEX.dim .. "?|r" end
    return ns.Professions.Money(c)
end
local function Name(id) return ns.Market.ItemText(id) end

local CANNOT_WHY = { skill = "skill too low", unlearned = "not learned" }

-- One node's status: what you hold, what is coming, what to buy or make.
local function Status(node)
    local parts = {}
    if node.have >= node.need then
        return HEX.good .. "in your bags|r"
    end
    if node.have > 0 then parts[#parts + 1] = HEX.white .. node.have .. " in bags|r" end
    if node.mailA > 0 then parts[#parts + 1] = HEX.gold .. node.mailA .. " in the mailbox (Auction House)|r" end
    if node.mailO > 0 then parts[#parts + 1] = HEX.gold .. node.mailO .. " in the mailbox|r" end
    if node.crafts then
        parts[#parts + 1] = HEX.accent .. "make " .. node.crafts .. "x|r"
    elseif node.buy then
        parts[#parts + 1] = HEX.gold .. "buy " .. node.buy .. "|r" .. HEX.muted
            .. (node.unit and ("  " .. Money(math.floor(node.unit + 0.5)) .. ((node.src == "ladder" and node.buy > 1) and " each on average" or " each"))
                or "  no price yet") .. "|r"
            .. ((node.short and node.unit) and (HEX.bad .. "  ·  no price for " .. node.short .. "|r") or "")
    end
    return table.concat(parts, HEX.muted .. "  ·  |r")
end

local function NodeRows(node, depth, out)
    local text = Name(node.id) .. "  " .. Status(node)
    if node.crafts and node.r then
        text = text .. HEX.muted .. "  (" .. node.r.name .. ", " .. node.r.prof .. ")|r"
    elseif node.cannot and not node.crafts and node.left > 0 then
        local r = node.cannot[1]
        local _, why = Track.CanCraft(r, ns.Gear.CharKey())
        text = text .. HEX.dim .. "  you can't make it: " .. r.prof .. " " .. r.skill .. (CANNOT_WHY[why] and (", " .. CANNOT_WHY[why]) or "") .. "|r"
    end
    out[#out + 1] = {
        label = node.need .. " x", text = text, icon = ns.Professions.ItemIcon(node.id), indent = depth * 14,
        cols = { node.buy and (node.cost and Money(math.floor(node.cost + 0.5))
                or (node.unit and (Money(math.floor(node.unit * (node.buy - (node.short or 0)) + 0.5)) .. HEX.bad .. "+?|r") or Money(nil)))
            or (HEX.dim .. "-|r") },
        id = node.id,
        tooltip = function(o)
            local lines = { Name(node.id), string.format("Need %d: %d in bags, %d in the mailbox from the Auction House, %d in other letters.",
                node.need, node.have, node.mailA, node.mailO) }
            -- Mailbox counts are as of the last time the mailbox was read.
            if node.mailA + node.mailO > 0 then
                local t = ns.CraftTrack.Current()
                local at = t and t.mailT
                lines[#lines + 1] = HEX.muted .. "Mailbox as of " .. (at and ns.Prices.Age(at) or "your last visit") .. " (and buys since).|r"
            end
            if node.crafts then
                lines[#lines + 1] = "Cheapest: make it (" .. Money(math.floor(node.unit + 0.5)) .. " each in materials)."
            elseif node.buy then
                lines[#lines + 1] = "Buy: " .. ns.Professions.PriceText(node.id) .. "."
                if node.src == "ladder" and node.cost then
                    lines[#lines + 1] = string.format("%d along the listings you saw: %s.", node.buy, Money(math.floor(node.cost + 0.5)))
                elseif node.estimated then
                    lines[#lines + 1] = HEX.muted .. "Every listing not seen: the lowest price for each, an estimate.|r"
                end
                if node.short then
                    lines[#lines + 1] = HEX.bad .. string.format("No price for %d: more than the Auction House listed when you looked.", node.short) .. "|r"
                end
            end
            lines[#lines + 1] = HEX.muted .. "Click: its prices.|r"
            ns.Tooltip.Text(o, lines)
        end,
    }
    for _, ch in ipairs(node.children or {}) do NodeRows(ch, depth + 1, out) end
end

local function Rows(plan)
    local out = {}
    out[#out + 1] = { header = true, text = "What you need" .. HEX.muted .. "  (cheapest route: buy, or make what you can)|r" }
    for _, ch in ipairs(plan.root.children) do NodeRows(ch, 0, out) end
    if #plan.root.children == 0 then out[#out + 1] = { text = HEX.muted .. "No materials.|r" } end

    out[#out + 1] = { header = true, text = "Crafts, in order" }
    if #plan.steps == 0 then
        out[#out + 1] = { text = HEX.good .. "All done.|r" }
    end
    for i, step in ipairs(plan.steps) do
        local missing = {}
        for _, ch in ipairs(step.children) do
            if ch.have < ch.need then missing[#missing + 1] = (ch.need - ch.have) .. " " .. Name(ch.id) end
        end
        out[#out + 1] = { label = i .. ".", text = Name(step.r.creates) .. " x" .. step.crafts .. HEX.muted .. "  " .. step.r.prof .. "|r"
                .. (step == plan.next and (HEX.t2 .. "  next|r") or ""),
            cols = { step.ready and (HEX.good .. "ready|r") or (HEX.muted .. "waiting|r") },
            tooltip = function(o)
                ns.Tooltip.Text(o, { step.r.name, step.ready and "Everything for it is in your bags."
                    or ("Still missing in your bags: " .. table.concat(missing, ", ") .. ".") })
            end }
    end
    return out
end

local function CurrentPlan()
    if preview then return Track.Plan(preview.r, preview.n) end
    return Track.Plan()
end

local function Build()
    -- A floating piece: the hud surface and the floating title bar (TALOD
    -- button = Professions > Profit, settings, hide). Escape still closes it.
    frame = Style.FloatFrame(ns.FRAME .. "CraftTrack", 520, 546, { strata = "HIGH", escape = true,
        moved = function(self)
            local left, top = self:GetLeft(), self:GetTop()
            if left and top then db().craftTrackPos = { math.floor(left + 0.5), math.floor(top + 0.5) } end
        end })
    frame:Hide()
    local pos = db().craftTrackPos
    if type(pos) == "table" and pos[1] and pos[2] then
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[1], pos[2])
    end
    frame.bar = Style.FloatBar(frame, { page = "prof", tab = "profit", title = "Craft", settings = "professions",
        hide = function()
            local Nav = ns.Nav
            if not (Nav and Nav.SetPiece and Nav.SetPiece("tracker", false)) then frame:Hide() end
        end,
        hideTip = { "Hide", "The craft stays tracked. Home, On screen or a double-click on a recipe in Professions, Profit shows it again." } })
    frame.title = frame.bar.title

    local TOP = Style.FLOAT_BAR + 14
    frame.iconHolder, frame.icon = Style.IconFrame(frame, 32)
    frame.iconHolder:SetPoint("TOPLEFT", 14, -TOP)
    frame.name = Style.Text(frame, "GameFontNormalLarge")
    frame.name:SetPoint("TOPLEFT", frame.iconHolder, "TOPRIGHT", 8, -1)
    frame.name:SetPoint("RIGHT", -14, 0)
    frame.sub = Style.Text(frame, "GameFontDisableSmall")
    frame.sub:SetPoint("TOPLEFT", frame.name, "BOTTOMLEFT", 0, -3)
    frame.sub:SetPoint("RIGHT", -14, 0)

    -- How many crafts.
    frame.minus = Style.Button(frame, "-", 22, function(_, button)
        local plan = CurrentPlan()
        local n = plan and plan.count or 1
        UI.SetCount(n - (IsShiftKeyDown and IsShiftKeyDown() and 5 or 1))
    end, "One fewer (Shift: five).", { title = "Crafts" })
    frame.minus:SetPoint("TOPLEFT", 14, -TOP - 42)
    frame.count = Style.Text(frame, "GameFontHighlight", "CENTER")
    frame.count:SetPoint("LEFT", frame.minus, "RIGHT", 4, 0)
    frame.count:SetWidth(90)
    frame.plus = Style.Button(frame, "+", 22, function()
        local plan = CurrentPlan()
        local n = plan and plan.count or 1
        UI.SetCount(n + (IsShiftKeyDown and IsShiftKeyDown() and 5 or 1))
    end, "One more (Shift: five).", { title = "Crafts" })
    frame.plus:SetPoint("LEFT", frame.count, "RIGHT", 4, 0)
    -- Max only sets the count; Craft next still sends one command per click.
    frame.max = Style.Button(frame, "Max", 44, function(self)
        if not self:IsEnabled() then return end
        local plan = CurrentPlan()
        local n = plan and Track.MaxCount(plan.r)
        if n then UI.SetCount(n) end
    end, function()
        local plan = CurrentPlan()
        local lines = { "As many crafts as the materials in your bags make now (not counting the mailbox, or what you would make or buy first)." }
        if plan and plan.done > 0 then lines[#lines + 1] = "Crafts already done count in the total." end
        if plan and Track.OnePerClick(plan.r) then lines[#lines + 1] = "The game makes this one per click." end
        return lines
    end, { title = "Max" })
    frame.max:SetPoint("LEFT", frame.plus, "RIGHT", 6, 0)
    frame.track = Style.Button(frame, "", 120, function()
        if preview then
            Track.Start(preview.r, preview.n)
            preview = nil
        else
            Track.Stop()
            frame:Hide()
        end
        UI.Refresh()
    end, function()
        return preview and "Follow this craft: materials you buy on the Auction House or collect are counted as they come, "
            .. "and the AH helper searches what is still missing first." or "Stop following this craft."
    end, { title = "Tracking" })
    frame.track:SetPoint("TOPRIGHT", -14, -TOP - 42)
    -- Queue it: adds this recipe and what is left of its count to the
    -- crafting queue and shows the queue (it changes a list, sends nothing).
    frame.queue = Style.Button(frame, "Queue it", 76, function()
        local plan = CurrentPlan()
        if not plan then return end
        local _, msg = Track.QueueAdd(plan.r, math.max(1, plan.left))
        if msg then ns.Print(msg) end
        if ns.CraftQueueUI then ns.CraftQueueUI.Open() end
    end, function()
        local q = #Track.Queue()
        return { "Add this recipe and its count to the crafting queue: several recipes made in order, one press per step.",
            q > 0 and (HEX.muted .. q .. (q == 1 and " recipe" or " recipes") .. " queued now.|r") or nil }
    end, { title = "Crafting queue" })
    frame.queue:SetPoint("RIGHT", frame.track, "LEFT", -6, 0)
    frame.summary = Style.Text(frame, "GameFontHighlightSmall")
    frame.summary:SetPoint("TOPLEFT", 14, -TOP - 72)
    frame.summary:SetPoint("RIGHT", -14, 0)

    local holder = CreateFrame("Frame", nil, frame)
    holder:SetPoint("TOPLEFT", 10, -TOP - 92)
    holder:SetPoint("BOTTOMRIGHT", -10, 48)
    frame.list = Style.List(holder, { labelWidth = 40, colWidths = { 64 }, onClick = function(item)
        if item.id and ns.Prices.Entry(item.id) and ns.MarketUI then
            ns.MarketUI.state.selected = item.id
            ns.MarketUI.Show("prices")
        end
    end })

    frame.craft = Style.Button(frame, "", 300, function()
        -- Crafting a previewed recipe starts tracking it (counts what follows).
        if preview then
            Track.Start(preview.r, preview.n)
            preview = nil
        end
        local _, msg = Track.CraftNext()
        ns.Print(msg)
        UI.Refresh()
    end, "One click starts one craft: the next step whose materials are in your bags, with its count (like the Create "
        .. "button). Open the profession's window first. The next click starts the next step.", { title = "Craft next", height = 26, kind = "send" })
    frame.craft:SetPoint("BOTTOMLEFT", 14, 14)
    -- Once the recipe is made: Sell it opens AH › Sell with the product
    -- picked (it opens a page and sends nothing).
    frame.sellIt = Style.Button(frame, "Sell it >", 90, function()
        local plan = CurrentPlan()
        if not (plan and plan.r and plan.r.creates and ns.MarketUI and ns.MarketUI.OpenSell) then return end
        ns.MarketUI.OpenSell(plan.r.creates, { id = plan.r.creates, n = plan.count * (plan.r.makes or 1), r = plan.r })
    end, "Auction House, Sell, with what you made picked: where its price comes from.", { title = "Sell it", height = 26 })
    frame.sellIt:SetPoint("BOTTOMRIGHT", -14, 14)
    frame.sellIt:Hide()
    frame.note = Style.Text(frame, "GameFontDisableSmall")
    frame.note:SetPoint("LEFT", frame.craft, "RIGHT", 10, 0)
    frame.note:SetPoint("RIGHT", -14, 0)
end

function UI.SetCount(n)
    n = math.max(1, math.min(999, math.floor(n)))
    if preview then preview.n = n else Track.SetCount(n) end
    UI.Refresh()
end

function UI.Refresh()
    if not frame or not frame:IsShown() then return end
    local plan = CurrentPlan()
    if not plan then frame:Hide() return end
    local r = plan.r
    frame.icon:SetTexture(ns.Professions.ItemIcon(r.creates))
    frame.bar:SetCount(preview and "preview" or "tracked")
    frame.name:SetText(Name(r.creates) .. ((r.makes or 1) ~= 1 and (" x" .. r.makes) or ""))
    frame.sub:SetText(r.name .. "  ·  " .. r.prof .. " " .. r.skill
        .. (plan.canCraft and (plan.why == "unread" and "  ·  open your " .. r.prof .. " window once to confirm you know it" or "")
            or (HEX.gold .. "  ·  you cannot make this yet (" .. (CANNOT_WHY[plan.why] or plan.why or "?") .. ")|r")))
    frame.count:SetText(plan.count .. (plan.count == 1 and " craft" or " crafts")
        .. (plan.done > 0 and (HEX.muted .. "  (" .. math.min(plan.done, plan.count) .. " done)|r") or ""))
    frame.track:SetLabel(preview and (HEX.good .. "Track it|r") or "Stop tracking")
    frame.max:SetEnabled(Track.MaxCount(r) ~= nil, "no materials for it in your bags.")
    frame.queue:SetEnabled(plan.left > 0, "All made.")
    local parts = { "Still to buy: " .. HEX.white .. Money(math.floor(plan.buyCost + 0.5)) .. "|r"
        .. (plan.unpriced > 0 and (HEX.bad .. " + " .. plan.unpriced .. " without a price|r") or "") }
    if plan.value then
        if plan.valueSrc == "vendor" and plan.valueAtLeast then
            -- Sells on the AH, supply not seen: the vendor's price is what is sure.
            parts[#parts + 1] = "worth at least " .. Money(plan.value) .. HEX.muted .. " (what a vendor pays)|r"
        elseif plan.valueSrc == "vendor" then
            parts[#parts + 1] = "a vendor pays " .. Money(plan.value)
        else
            parts[#parts + 1] = "sells for " .. (plan.valueAtLeast and "at least " or "") .. Money(plan.value) .. " after the cut"
                .. ((plan.atVendor or 0) > 0 and (HEX.muted .. " (" .. plan.atVendor .. " to a vendor)|r") or "")
        end
    end
    if plan.left <= 0 then parts = { HEX.good .. "Done: " .. plan.count .. " made.|r" } end
    frame.summary:SetText(table.concat(parts, HEX.muted .. "  ·  |r"))
    frame.list:SetItems(Rows(plan))
    local step = plan.next
    frame.craft:SetLabel(step and ("Craft next: " .. Name(step.r.creates) .. " x" .. step.crafts) or (HEX.muted .. "Craft next|r"))
    local made = not preview and plan.left <= 0 and r.creates ~= nil
    frame.sellIt:SetShown(made)
    frame.note:SetText(preview and "Not tracked yet." or (step and "" or (plan.left > 0 and "Get the materials first." or "")))
end

-- Open the window on a recipe: the tracked one, or a preview of another.
function UI.Open(r)
    if not frame then Build() end
    local t = Track.Current()
    if r and not (t and ns.ProfessionData.recipes[t.id] == r) then
        preview = { r = r, n = 1 }
    elseif not r and not t then
        return false
    else
        preview = nil
    end
    frame:Show()
    UI.Refresh()
    return true
end

function UI.IsShown() return frame ~= nil and frame:IsShown() end
UI.frame = function() return frame end

ns.Data.Window(UI, { "crafttrack", "bags", "prices", "skills", "crafts" })

---------------------------------------------------------------------------
-- Craft queue window (D-1980..1983): the queue in order, what each step
-- still lacks, what the whole queue still has to buy, and one Craft next
-- button (one press = one step, CraftTrack.QueueStep). Moving, counting and
-- removing only change the list; nothing here sends but Craft next.
---------------------------------------------------------------------------
local QUI = {}
ns.CraftQueueUI = QUI
local qframe
local qsel = 1      -- the selected entry (its place in the queue)

local function QHide()
    local Nav = ns.Nav
    if not (Nav and Nav.SetPiece and Nav.SetPiece("queue", false)) then qframe:Hide() end
end

local function QRows(st)
    local out = {}
    out[#out + 1] = { header = true, text = "In order" .. HEX.muted .. "  (one press makes one step, with its count)|r" }
    if #st.rows == 0 then
        out[#out + 1] = { text = HEX.muted .. "Empty. In the craft tracker, Queue it adds its recipe and count.|r" }
    end
    for _, row in ipairs(st.rows) do
        local r, e = row.r, row.e
        local text, col
        if not r then
            text = HEX.bad .. "A recipe " .. ns.NAME .. " does not know: remove it.|r"
            col = HEX.bad .. "stops|r"
        else
            text = Name(r.creates) .. " x" .. row.left .. HEX.muted .. "  " .. r.prof
                .. ((e.made or 0) > 0 and ("  ·  " .. e.made .. " of " .. e.n .. " made") or "") .. "|r"
                .. (row.i == 1 and (HEX.t2 .. "  next|r") or "")
            col = row.ready and (HEX.t2 .. (row.canMake < row.left and ("ready " .. row.canMake) or "ready") .. "|r")
                or (HEX.muted .. "waiting|r")
        end
        out[#out + 1] = { label = row.i .. ".", text = text, cols = { col }, icon = r and ns.Professions.ItemIcon(r.creates) or nil,
            qi = row.i, selected = row.i == qsel,
            tooltip = function(o)
                local lines = { r and r.name or "?" }
                if r then
                    lines[#lines + 1] = string.format("%d crafts left of %d.", row.left, e.n)
                    if row.ready then
                        lines[#lines + 1] = row.canMake < row.left
                            and string.format("Your bags make %d now; the rest waits for materials.", row.canMake)
                            or "Everything for it is in your bags."
                    end
                    if #row.missing > 0 then
                        local m = {}
                        for _, x in ipairs(row.missing) do m[#m + 1] = x.n .. " " .. Name(x.id) end
                        lines[#lines + 1] = "Still missing (after the steps above it): " .. table.concat(m, ", ") .. "."
                    end
                end
                lines[#lines + 1] = HEX.muted .. "Click: select it (move, count, remove).|r"
                ns.Tooltip.Text(o, lines)
            end }
    end
    if #st.shop > 0 then
        out[#out + 1] = { header = true, text = "Still to buy for the whole queue" }
        for _, x in ipairs(st.shop) do
            out[#out + 1] = { label = x.n .. " x", text = Name(x.id) .. HEX.muted
                    .. (x.unit and ("  " .. Money(math.floor(x.unit + 0.5)) .. ((x.src == "ladder" and x.n > 1) and " each on average" or " each")) or "  no price yet")
                    .. "|r" .. (x.short and x.unit and (HEX.bad .. "  ·  no price for " .. x.short .. "|r") or ""),
                icon = ns.Professions.ItemIcon(x.id), id = x.id,
                cols = { x.cost and Money(math.floor(x.cost + 0.5))
                    or (x.unit and (Money(math.floor(x.partial + 0.5)) .. HEX.bad .. "+?|r") or Money(nil)) },
                tooltip = function(o)
                    ns.Tooltip.Text(o, { Name(x.id), "Buy: " .. ns.Professions.PriceText(x.id) .. ".",
                        HEX.muted .. "Click: its prices.|r" })
                end }
        end
    end
    return out
end

local function QBuild()
    qframe = Style.FloatFrame(ns.FRAME .. "CraftQueue", 520, 480, { strata = "HIGH", escape = true,
        moved = function(self)
            local left, top = self:GetLeft(), self:GetTop()
            if left and top then db().craftQueuePos = { math.floor(left + 0.5), math.floor(top + 0.5) } end
        end })
    qframe:Hide()
    local pos = db().craftQueuePos
    if type(pos) == "table" and pos[1] and pos[2] then
        qframe:ClearAllPoints()
        qframe:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos[1], pos[2])
    end
    qframe.bar = Style.FloatBar(qframe, { page = "prof", tab = "profit", title = "Craft queue", settings = "professions",
        hide = QHide,
        hideTip = { "Hide", "The queue stays. The craft tracker's Queue it button, Home, On screen or /" .. ns.NAME:lower() .. " queue shows it again." } })

    local TOP = Style.FLOAT_BAR + 12
    qframe.summary = Style.Text(qframe, "GameFontHighlightSmall")
    qframe.summary:SetPoint("TOPLEFT", 14, -TOP)
    qframe.summary:SetPoint("RIGHT", -14, 0)

    local holder = CreateFrame("Frame", nil, qframe)
    holder:SetPoint("TOPLEFT", 10, -TOP - 20)
    holder:SetPoint("BOTTOMRIGHT", -10, 78)
    qframe.list = Style.List(holder, { labelWidth = 40, colWidths = { 64 }, onClick = function(item)
        if item.qi then
            qsel = item.qi
            QUI.Refresh()
        elseif item.id and ns.Prices.Entry(item.id) and ns.MarketUI then
            ns.MarketUI.state.selected = item.id
            ns.MarketUI.Show("prices")
        end
    end })

    -- The selected entry: move, count, remove. None of them sends anything.
    local function Sel() return Track.Queue()[qsel] end
    qframe.up = Style.Button(qframe, "Up", 44, function()
        qsel = Track.QueueMove(qsel, -1) or qsel
        QUI.Refresh()
    end, "Move the selected recipe one place up.", { title = "Up" })
    qframe.up:SetPoint("BOTTOMLEFT", 14, 48)
    qframe.down = Style.Button(qframe, "Down", 52, function()
        qsel = Track.QueueMove(qsel, 1) or qsel
        QUI.Refresh()
    end, "Move the selected recipe one place down.", { title = "Down" })
    qframe.down:SetPoint("LEFT", qframe.up, "RIGHT", 4, 0)
    qframe.minus = Style.Button(qframe, "-", 22, function()
        local e = Sel()
        if e then Track.QueueSetCount(qsel, e.n - (IsShiftKeyDown and IsShiftKeyDown() and 5 or 1)) end
        QUI.Refresh()
    end, "One craft fewer (Shift: five).", { title = "Crafts" })
    qframe.minus:SetPoint("LEFT", qframe.down, "RIGHT", 10, 0)
    qframe.plus = Style.Button(qframe, "+", 22, function()
        local e = Sel()
        if e then Track.QueueSetCount(qsel, e.n + (IsShiftKeyDown and IsShiftKeyDown() and 5 or 1)) end
        QUI.Refresh()
    end, "One craft more (Shift: five).", { title = "Crafts" })
    qframe.plus:SetPoint("LEFT", qframe.minus, "RIGHT", 4, 0)
    qframe.remove = Style.Button(qframe, "Remove", 70, function()
        Track.QueueRemove(qsel)
        QUI.Refresh()
    end, "Take the selected recipe out of the queue.", { title = "Remove" })
    qframe.remove:SetPoint("LEFT", qframe.plus, "RIGHT", 10, 0)
    qframe.clear = Style.Button(qframe, "Clear", 60, function()
        Track.QueueClear()
        qsel = 1
        QUI.Refresh()
    end, "Empty the queue. Nothing made so far is undone.", { title = "Clear", kind = "danger" })
    qframe.clear:SetPoint("BOTTOMRIGHT", -14, 48)

    -- The one button that sends.
    qframe.craft = Style.Button(qframe, "", 330, function()
        local _, msg = Track.QueueStep()
        if msg then ns.Print(msg) end
        QUI.Refresh()
    end, "One press starts one step: the first recipe in the queue, with what is left of its count (like the Create "
        .. "button with a count). Open its profession window first. The next press starts the next step; a press while "
        .. "a step is still being made does nothing.", { title = "Craft next", height = 26, kind = "send" })
    qframe.craft:SetPoint("BOTTOMLEFT", 14, 14)
    qframe.note = Style.Text(qframe, "GameFontDisableSmall")
    qframe.note:SetPoint("LEFT", qframe.craft, "RIGHT", 10, 0)
    qframe.note:SetPoint("RIGHT", -14, 0)
end

function QUI.Refresh()
    if not qframe or not qframe:IsShown() then return end
    local st = Track.QueueStatus()
    local n = #st.rows
    if qsel > n then qsel = math.max(1, n) end
    local crafts = 0
    for _, row in ipairs(st.rows) do crafts = crafts + row.left end
    qframe.bar:SetCount(n == 0 and "empty" or (n .. (n == 1 and " recipe" or " recipes")))
    local parts = { n == 0 and (HEX.muted .. "Nothing queued.|r")
        or (HEX.white .. crafts .. (crafts == 1 and " craft" or " crafts") .. "|r" .. HEX.muted .. " in " .. n
            .. (n == 1 and " recipe" or " recipes") .. "|r") }
    if n > 0 then
        parts[#parts + 1] = #st.shop == 0 and (HEX.good .. "nothing to buy|r")
            or ("still to buy: " .. HEX.white .. Money(math.floor(st.buyCost + 0.5)) .. "|r"
                .. (st.unpriced > 0 and (HEX.bad .. " + " .. st.unpriced .. " without a price|r") or ""))
    end
    qframe.summary:SetText(table.concat(parts, HEX.muted .. "  ·  |r"))
    qframe.list:SetItems(QRows(st))
    local has = st.rows[qsel] ~= nil
    qframe.up:SetEnabled(has and qsel > 1, "Select a recipe below the first.")
    qframe.down:SetEnabled(has and qsel < n, "Select a recipe above the last.")
    qframe.minus:SetEnabled(has, "Select a recipe first.")
    qframe.plus:SetEnabled(has, "Select a recipe first.")
    qframe.remove:SetEnabled(has, "Select a recipe first.")
    qframe.clear:SetEnabled(n > 0, "The queue is empty.")
    local first = st.rows[1]
    local busy = Track.QueueBusy()
    qframe.craft:SetLabel(first and first.r and ("Craft next: " .. Name(first.r.creates) .. " x" .. first.left)
        or (HEX.muted .. "Craft next|r"))
    qframe.craft:SetEnabled(first ~= nil and first.r ~= nil and not busy,
        busy and "Still making the last step." or (first and "A recipe " .. ns.NAME .. " does not know is first: remove it." or "The queue is empty."))
    qframe.note:SetText(first and first.r and not first.ready and "Get its materials first." or "")
end

-- Registered at the first open, not at login: a window registered at load
-- shifts the numbers of every window after it (the work gates name their
-- prebuild / warm jobs by them) and adds a watcher to every bags or prices
-- change of a session that never opens the queue.
local watched = false

function QUI.Open()
    if not watched then
        watched = true
        ns.Data.Window(QUI, { "crafttrack", "bags", "prices", "crafts" })
    end
    if not qframe then QBuild() end
    qframe:Show()
    QUI.Refresh()
    return true
end

function QUI.IsShown() return qframe ~= nil and qframe:IsShown() end
QUI.frame = function() return qframe end


