-- TALOD - the Gold page (Trade > Gold, /talod gold): money for the whole
-- account (or one character), in the shared Style. Tabs: Overview (tiles,
-- gold over time, by source, per day), Transactions (filterable list),
-- Trades (with whom, what went each way). Your auctions are on the Auction
-- House page (My auctions).

local ADDON_NAME, ns = ...
local Economy = ns.Economy
local Style = ns.Style
local COLORS, HEX = Style.COLORS, Style.HEX
local FormatMoney = Economy.FormatMoney

local UI = {}
ns.EconomyUI = UI
-- Reads the log only through Economy.Count / Entry (packed entries: store v3).
UI.READS = { economy = 3 }

local PAD = 12
local RANGES = { { 1, "Today" }, { 7, "7 days" }, { 30, "30 days" }, { 0, "All" } }
local state = { view = "overview", scope = "all", range = 7, hidden = {} }
UI.state = state
local frame
local views = {}

local function db() return ns.DB() end
local KIND_LABEL = {}
for _, k in ipairs(Economy.KINDS) do KIND_LABEL[k.key] = k.label end

local function RangeStart()
    if state.range == 0 then return nil end
    return Economy.DayStart(nil, state.range - 1)
end

local function RangeLabel()
    for _, r in ipairs(RANGES) do if r[1] == state.range then return r[2] end end
    return "?"
end

local function ScopeLabel()
    return state.scope == "all" and "All characters" or state.scope
end

local function Today(t) return date("%Y-%m-%d", t) end

-- Every log entry in scope and range, newest first, with its character.
-- Each character's log is already in time order (appended as it happens), so
-- the logs are merged from their newest ends: no sort over thousands of
-- entries. A log stops at its first entry older than the range (a merged
-- loot entry's t2 is before the next entry's time).
local function Entries(filter)
    local out = {}
    local since = RangeStart()
    local logs = {}
    for key, c in pairs(Economy.Scope(state.scope)) do
        local n = Economy.Count(c)
        if n > 0 then logs[#logs + 1] = { c = c, i = n, char = key } end
    end
    -- Few characters: a fixed order for entries of the same second.
    table.sort(logs, function(a, b) return tostring(a.char) < tostring(b.char) end)
    -- A log's newest entry not yet taken, in range (nil when none is left).
    -- Packed entries are decoded here: each once (the head is kept until taken).
    local function Head(l)
        if l.at == l.i then return l.head end
        while l.i >= 1 do
            local e = Economy.Entry(l.c, l.i)
            ns.Data.Step()
            if type(e) == "table" and type(e.t) == "number" then
                if since and (e.t2 or e.t) < since then l.i = 0 return nil end
                l.at, l.head = l.i, e
                return e
            end
            l.i = l.i - 1
        end
        return nil
    end
    while true do
        local best, bestE
        for _, l in ipairs(logs) do
            local e = Head(l)
            if e and (not bestE or e.t > bestE.t) then best, bestE = l, e end
        end
        if not best then break end
        best.i = best.i - 1
        if not filter or filter(bestE) then out[#out + 1] = { e = bestE, char = best.char } end
    end
    return out
end

-- True when a log in scope is at its cap and the range reaches past its
-- oldest kept entry: older entries of the range were dropped from the log
-- (the day totals keep them).
local function Capped()
    local since = RangeStart()
    for _, c in pairs(Economy.Scope(state.scope)) do
        local n = Economy.Count(c)
        local first = n > 0 and Economy.Entry(c, 1) or nil
        if n >= (Economy.MAX_LOG or math.huge) and type(first) == "table" and (not since or (first.t or 0) > since) then
            return true
        end
    end
    return false
end

-- A tab's own filters, for Data.List (the data itself is the "economy" source).
local function ViewKey(...)
    return { state.scope, tostring(RangeStart()), ... }
end

local function HiddenKey()
    local parts = {}
    for _, k in ipairs(Economy.KINDS) do if state.hidden[k.key] then parts[#parts + 1] = k.key end end
    return table.concat(parts, ",")
end

local function ItemsText(list, max)
    if not list or #list == 0 then return nil end
    local parts = {}
    for i, it in ipairs(list) do
        if i > (max or 2) then parts[#parts + 1] = HEX.muted .. "+" .. (#list - (max or 2)) .. " more|r" break end
        local link, n = it[1] or it.link, it[2] or it.n
        parts[#parts + 1] = (n and n > 1 and (n .. "x ") or "") .. tostring(link or "?")
    end
    return table.concat(parts, ", ")
end

local Paint = Style.PaintToggle

local function CharShort(key)
    return state.scope == "all" and (HEX.muted .. tostring(key):match("^([^-]+)") .. "|r  ") or ""
end

local function EntryTooltip(owner, item)
    local e = item.e
    local lines = { (KIND_LABEL[e.kind] or e.kind) .. (e.detail and (": " .. e.detail) or ""),
        date("%b %d %H:%M", e.t) .. ((e.t2 and e.t2 ~= e.t) and (" - " .. date("%H:%M", e.t2)) or "")
            .. (e.zone and ("  ·  " .. e.zone) or "") .. (e.level and ("  ·  level " .. e.level) or ""),
        "Character: " .. tostring(item.char) }
    if e.amount ~= 0 then lines[#lines + 1] = "Money: " .. FormatMoney(e.amount, true) end
    -- How the kind was told: the game never says why money moved.
    lines[#lines + 1] = HEX.muted .. "Kind from: " .. Economy.KindBasisText(e.kb) .. "|r"
    if e.gave or e.got then
        lines[#lines + 1] = "You gave: " .. (ItemsText(e.gave, 7) or "nothing") .. "  " .. FormatMoney(e.gaveMoney or 0)
        lines[#lines + 1] = "You got: " .. (ItemsText(e.got, 7) or "nothing") .. "  " .. FormatMoney(e.gotMoney or 0)
    else
        if e.gained then lines[#lines + 1] = "Got: " .. ItemsText(e.gained, 10) end
        if e.lost then lines[#lines + 1] = "Gave: " .. ItemsText(e.lost, 10) end
    end
    if e.refund then lines[#lines + 1] = "Your own money back (bid or deposit): " .. FormatMoney(e.refund) .. HEX.muted .. "  not income|r" end
    if e.value then lines[#lines + 1] = "Items' vendor value: " .. FormatMoney(e.value) end
    -- The kept items at your Auction House prices (after the cut).
    if ns.Prices and ns.Market and e.gained then
        -- Whole copper as the seller is paid; items with no price are said, never 0.
        local ah, priced = 0, 0
        for _, it in ipairs(e.gained) do
            local id = type(it[1]) == "string" and tonumber(it[1]:match("item:(%d+)")) or nil
            local p = id and ns.Prices.Get(id)
            if p then ah, priced = ah + ns.Market.NetTotal(p * (it[2] or 1)), priced + 1 end
        end
        if priced > 0 then
            lines[#lines + 1] = "On the Auction House: " .. FormatMoney(ah) .. HEX.muted .. " (after the cut, your last looks"
                .. (priced < #e.gained and (string.format("; %d of %d items priced", priced, #e.gained)) or "") .. ")|r"
        end
    end
    if e.kind == "transfer" then lines[#lines + 1] = HEX.muted .. "Between your own characters: not income or spending for the account.|r" end
    ns.Tooltip.Text(owner, lines)
end
UI.EntryTooltip = EntryTooltip

local function EntryRow(item)
    local e = item.e
    local items
    if e.gave or e.got then
        local gave, got = ItemsText(e.gave), ItemsText(e.got)
        items = (got and ("got " .. got) or "") .. ((got and gave) and "  ·  " or "") .. (gave and ("gave " .. gave) or "")
    else
        local gained, lost = ItemsText(e.gained), ItemsText(e.lost)
        items = (gained and ("+ " .. gained) or "") .. ((gained and lost) and "  ·  " or "") .. (lost and ("- " .. lost) or "")
    end
    local text = CharShort(item.char) .. HEX.gold .. (KIND_LABEL[e.kind] or e.kind) .. "|r"
        .. (e.detail and ("  " .. e.detail) or "") .. (e.count and e.count > 1 and (HEX.muted .. "  x" .. e.count .. "|r") or "")
        .. ((items and items ~= "" and not (e.sub == "posted")) and ("  " .. items) or "")
    return { label = date("%b %d %H:%M", e.t), text = text,
        cols = { e.amount ~= 0 and FormatMoney(e.amount, true) or (HEX.dim .. "-|r") },
        tooltip = function(owner) EntryTooltip(owner, item) end }
end

local DRILL_LINES = { "Click: the items behind it", "Each item with what you got and gave, and the money of the lines it was alone on." }
local function DRILL_TIP(owner) ns.Tooltip.Text(owner, DRILL_LINES) end

-- One item behind a source (Economy.Behind).
local function DrillRow(x)
    local name = x.id and ns.Market and ns.Market.ItemText(x.id) or (HEX.white .. tostring(x.name) .. "|r")
    local parts = {}
    if x.gotN > 0 then parts[#parts + 1] = "got x" .. x.gotN end
    if x.gaveN > 0 then parts[#parts + 1] = "gave x" .. x.gaveN end
    if x.soldN > 0 then parts[#parts + 1] = "sold x" .. x.soldN end
    local money = x.money
    if x.soldN > 0 then money = money + x.received end
    local known = x.lines > 0 or x.soldN > 0
    return {
        text = name .. HEX.muted .. "  " .. table.concat(parts, "  ") .. "|r",
        cols = { known and FormatMoney(money, true) or ns.UnknownText("?") },
        tooltip = function(owner)
            local l = { tostring(x.name) }
            if x.gotN > 0 then l[#l + 1] = "Got: " .. x.gotN end
            if x.gaveN > 0 then l[#l + 1] = "Gave: " .. x.gaveN end
            if x.lines > 0 then l[#l + 1] = string.format("%d %s with only this item: %s", x.lines, x.lines == 1 and "line" or "lines", FormatMoney(x.money, true, true)) end
            if x.shared > 0 then l[#l + 1] = HEX.muted .. string.format("On %d %s with other items too: counted under \"several items\".", x.shared, x.shared == 1 and "line" or "lines") .. "|r" end
            if x.soldN > 0 then
                l[#l + 1] = string.format("Sold %d by auction: %s from the letters", x.soldN, FormatMoney(x.received, false, true))
                    .. (x.receivedUnknown > 0 and string.format(" (+ %d with no payment read)", x.receivedUnknown) or "")
            end
            if not known then l[#l + 1] = HEX.muted .. "Its money is on lines with other items, so it is not split.|r" end
            l[#l + 1] = HEX.muted .. ((x.id and ns.Prices and ns.Prices.Entry(x.id)) and "Click: its prices." or "Click: its lines (Transactions).") .. "|r"
            ns.Tooltip.Text(owner, l)
        end,
    }
end

UI.DrillRow = DrillRow

---------------------------------------------------------------------------
-- Overview
---------------------------------------------------------------------------
local function BuildOverview(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.tiles = {}
    for i = 1, 6 do
        local t = CreateFrame("Frame", nil, v)
        t:SetHeight(58)
        local bg = Style.Texture(t, "BACKGROUND", COLORS.tile)
        bg:SetAllPoints()
        Style.Border(t, COLORS.cardBorder)
        t.label = Style.Text(t, "GameFontDisableSmall")
        t.label:SetPoint("TOPLEFT", 10, -8)
        t.label:SetPoint("RIGHT", -8, 0)
        t.value = Style.Text(t, "GameFontHighlightLarge")
        t.value:SetPoint("TOPLEFT", 10, -24)
        t.value:SetPoint("RIGHT", -8, 0)
        t.sub = Style.Text(t, "GameFontDisableSmall")
        t.sub:SetPoint("BOTTOMLEFT", 10, 6)
        t.sub:SetPoint("RIGHT", -8, 0)
        t:EnableMouse(true)
        -- Built when shown, inside ns.WithCoins: the amounts show the coin icons.
        t:SetScript("OnEnter", function(self) if self.tip then ns.WithCoins(self.tip, self) end end)
        t:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
        v.tiles[i] = t
    end
    v:SetScript("OnSizeChanged", function(self)
        local w = ((self:GetWidth() or 870) - 5 * 8) / 6
        for i, t in ipairs(self.tiles) do
            t:ClearAllPoints()
            t:SetWidth(w)
            t:SetPoint("TOPLEFT", (i - 1) * (w + 8), 0)
        end
    end)
    v:GetScript("OnSizeChanged")(v)

    -- Gold over time.
    v.chartCard = Style.Card(v, "Gold over time")
    v.chartCard:SetPoint("TOPLEFT", 0, -66)
    v.chartCard:SetPoint("BOTTOMLEFT")
    v.chartCard:SetWidth(520)
    local plot = CreateFrame("Frame", nil, v.chartCard.content)
    plot:SetPoint("TOPLEFT", 64, -12)
    plot:SetPoint("BOTTOMRIGHT", -14, 26)
    plot:EnableMouse(true)
    v.plot = plot
    plot.grid, plot.labels, plot.lines, plot.dots, plot.ticks = {}, {}, {}, {}, {}
    for i = 1, 4 do
        plot.grid[i] = Style.HLine(plot, i == 1 and { 1, 1, 1, 0.2 } or COLORS.grid)
        plot.labels[i] = Style.Text(plot, "GameFontDisableSmall", "RIGHT")
        plot.labels[i]:SetWidth(60)
    end
    plot.cross = Style.Texture(plot, "OVERLAY", COLORS.cross)
    plot.cross:SetWidth(1)
    plot.cross:Hide()
    plot.empty = Style.Text(plot, "GameFontDisable", "CENTER")
    plot.empty:SetPoint("CENTER")

    function plot:Draw(series)
        for _, l in pairs(self.lines) do l:Hide() end
        for _, d in pairs(self.dots) do d:Hide() end
        for _, t in pairs(self.ticks) do t:Hide() end
        self.series = series
        local n = #series
        self.empty:SetText(n == 0 and "No gold history yet." or "")
        self.empty:SetShown(n == 0)
        for i = 1, 4 do self.grid[i]:SetShown(n > 0) self.labels[i]:SetShown(n > 0) end
        if n == 0 then return end
        local lo, hi = math.huge, -math.huge
        for _, p in ipairs(series) do lo, hi = math.min(lo, p[2]), math.max(hi, p[2]) end
        local pad = math.max(100, (hi - lo) * 0.1)
        lo, hi = math.max(0, lo - pad), hi + pad
        local W, H = self:GetWidth() or 420, self:GetHeight() or 300
        if W < 10 or H < 10 then return end
        local function X(i) return n > 1 and (i - 1) / (n - 1) * (W - 12) + 6 or W / 2 end
        local function Y(m) return (m - lo) / (hi - lo) * H end
        self.X = X
        for i = 1, 4 do
            local f = (i - 1) / 3
            local y = f * H
            self.grid[i]:ClearAllPoints()
            self.grid[i]:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", 0, y)
            self.grid[i]:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", 0, y)
            self.labels[i]:ClearAllPoints()
            self.labels[i]:SetPoint("RIGHT", self, "BOTTOMLEFT", -6, y)
            self.labels[i]:SetText(FormatMoney(math.floor(lo + (hi - lo) * f)))
        end
        for i, p in ipairs(series) do
            -- A point that counts fewer characters than the account has is drawn
            -- faint, and no line joins points over different characters: the
            -- step would read as a gain or a loss.
            local alpha = p.n and p.of and p.n < p.of and 0.45 or 1
            if i > 1 and self.CreateLine and series[i - 1].n == p.n then
                local l = self.lines[i - 1]
                if not l then
                    l = self:CreateLine(nil, "ARTWORK")
                    if l.SetThickness then l:SetThickness(2) end
                    self.lines[i - 1] = l
                end
                l:SetColorTexture(COLORS.bar[1], COLORS.bar[2], COLORS.bar[3], alpha)
                l:SetStartPoint("BOTTOMLEFT", self, X(i - 1), Y(series[i - 1][2]))
                l:SetEndPoint("BOTTOMLEFT", self, X(i), Y(p[2]))
                l:Show()
            end
            local d = self.dots[i]
            if not d then d = Style.Texture(self, "OVERLAY", COLORS.bar) d:SetSize(7, 7) self.dots[i] = d end
            if d.SetAlpha then d:SetAlpha(alpha) end
            d:ClearAllPoints()
            d:SetPoint("CENTER", self, "BOTTOMLEFT", X(i), Y(p[2]))
            d:Show()
        end
        local labels = math.min(n, 5)
        for k = 1, labels do
            local idx = labels == 1 and 1 or math.floor((k - 1) * (n - 1) / (labels - 1) + 1.5)
            local t = self.ticks[k]
            if not t then t = Style.Text(self, "GameFontDisableSmall", "CENTER") t:SetWidth(70) self.ticks[k] = t end
            t:ClearAllPoints()
            t:SetPoint("TOP", self, "BOTTOMLEFT", X(idx), -6)
            t:SetText(series[idx][1]:sub(6))
            t:Show()
        end
    end
    plot:SetScript("OnUpdate", function(self)
        local series = self.series
        if not series or #series == 0 or not self.X or not (self.IsMouseOver and self:IsMouseOver()) then
            if self.hovering then self.hovering = nil self.cross:Hide() ns.Tooltip.Hide() end
            return
        end
        local scale = self.GetEffectiveScale and self:GetEffectiveScale() or 1
        local cx = (GetCursorPosition()) / scale - (self:GetLeft() or 0)
        local best, bestD
        for i = 1, #series do
            local d = math.abs(self.X(i) - cx)
            if not bestD or d < bestD then best, bestD = i, d end
        end
        if best == self.hovering then return end
        self.hovering = best
        self.cross:ClearAllPoints()
        self.cross:SetPoint("TOP", self, "TOPLEFT", self.X(best), 0)
        self.cross:SetPoint("BOTTOM", self, "BOTTOMLEFT", self.X(best), 0)
        self.cross:Show()
        local p, prev = series[best], series[best - 1]
        -- The hover readout in coins, as every price tooltip.
        local lines = ns.WithCoins(function()
            local l = { p[1], "Gold: " .. FormatMoney(p[2]) }
            if p.n and p.of and p.n < p.of then
                l[#l + 1] = p.n .. " of " .. p.of .. " characters: the others had no reading yet"
            end
            if prev and prev.n == p.n then
                l[#l + 1] = "Change: " .. FormatMoney(p[2] - prev[2], true)
            elseif prev then
                l[#l + 1] = "Change: not counted, another character's gold first counted here"
            end
            if p[3] then
                l[#l + 1] = "in " .. FormatMoney(p[3].inc) .. "   out " .. FormatMoney(p[3].exp)
                for k, val in pairs(p[3].by) do l[#l + 1] = (KIND_LABEL[k] or k) .. "  " .. FormatMoney(val, true) end
            end
            return l
        end)
        ns.Tooltip.Text(self, lines)
    end)
    plot:SetScript("OnSizeChanged", function() if v:IsShown() then v:Refresh() end end)

    -- By source and per day.
    v.side = Style.Card(v, "Where it came from")
    v.side:SetPoint("TOPLEFT", v.chartCard, "TOPRIGHT", 10, 0)
    v.side:SetPoint("BOTTOMRIGHT")
    -- A source clicked: the items behind it (state.drill); an item clicked:
    -- its prices when the Auction House saw it, else its lines.
    function v.OnSource(item)
        if item.kind then
            state.drill = item.kind
            UI.Refresh()
        elseif item.back then
            state.drill = nil
            UI.Refresh()
        elseif item.drillItem then
            local x = item.drillItem
            if x.id and ns.Prices and ns.Prices.Entry(x.id) and ns.MarketUI and ns.MarketUI.OpenPrices then
                ns.MarketUI.OpenPrices(x.id)
            else
                UI.ShowLines(item.drillKind)
            end
        end
    end
    v.sources = Style.List(v.side.content, { colWidths = { 110 }, onClick = function(item) v.OnSource(item) end })

    function v:Footer() return "Money for " .. ScopeLabel() .. ". Transfers between your own characters are not income or spending for the account." end

    -- The items behind one source, from the log's lines of that kind in
    -- scope and range (built in the background: a full log is thousands of
    -- packed lines). total: the kind's total from the day totals.
    function v:Drill(total)
        local kind = state.drill
        local label = KIND_LABEL[kind] or kind
        self.side.title:SetText("Behind " .. label)
        local data = ns.Data.List(self.sources, {
            name = "economy:drill", sources = { "economy" }, key = ViewKey(kind), soon = true,
            row = DrillRow,
            build = function(add, raw)
                local sold = kind == "auction" and Economy.SoldSince(state.scope, RangeStart()) or nil
                local b = Economy.Behind(Entries(function(e) return e.kind == kind end), sold)
                raw({ back = true, text = HEX.accent .. "< All sources|r" })
                raw({ header = true, text = "Items", cols = { "Money" } })
                for _, x in ipairs(b.items) do add(x, { drillItem = x, drillKind = kind }) end
                if #b.items == 0 then raw({ text = HEX.muted .. "No items on these lines.|r" }) end
                if b.several.n > 0 then
                    raw({ text = HEX.muted .. b.several.n .. (b.several.n == 1 and " line" or " lines") .. " with several items|r",
                        cols = { FormatMoney(b.several.money, true) } })
                end
                if b.none.n > 0 then
                    raw({ text = HEX.muted .. b.none.n .. (b.none.n == 1 and " line" or " lines") .. " with no item"
                        .. (kind == "auction" and " (sale letters, deposits, refunds)" or "") .. "|r",
                        cols = { FormatMoney(b.none.money, true) } })
                end
                return { total = b.total, capped = Capped() }
            end,
        })
        if data.total == nil then
            self.side.sub:SetText(RangeLabel() .. "  ·  …")
            return
        end
        self.side.sub:SetText(RangeLabel() .. "  ·  " .. label .. " " .. FormatMoney(total or data.total, true)
            .. (data.capped and (HEX.muted .. "  ·  older lines dropped from the log|r") or ""))
    end

    function v:Refresh()
        local since = RangeStart()
        local rangeLabel = RangeLabel()
        local total, chars = Economy.AllCharacters()
        local money = total
        if state.scope ~= "all" then
            money = nil
            for _, row in ipairs(chars) do if row[1] == state.scope then money = row[2] end end
        end
        local now = time()
        local tInc, tExp = Economy.ScopeTotals(state.scope, Economy.DayStart(now))
        local rInc, rExp, by = Economy.ScopeTotals(state.scope, since)
        local bestK, bestV, worstK, worstV
        for k, val in pairs(by) do
            if k ~= "transfer" then
                if val > 0 and (not bestV or val > bestV) then bestK, bestV = k, val end
                if val < 0 and (not worstV or val < worstV) then worstK, worstV = k, val end
            end
        end
        local sNet, sHour, sMoved
        if state.scope == "all" or state.scope == ns.Gear.CharKey() then
            local _
            sNet, sHour, _, sMoved = Economy.Session()
        end
        local function sessionTip(owner)
            local l = { "This session", "Gold gained or spent since you logged in, without gold moved between your own characters." }
            if sMoved and sMoved ~= 0 then l[#l + 1] = "Moved to / from your characters: " .. FormatMoney(sMoved, true) end
            ns.Tooltip.Text(owner, l)
        end
        local function charTip(owner)
            local l = { "Gold by character" }
            for _, row in ipairs(chars) do
                l[#l + 1] = row[1] .. "  " .. FormatMoney(row[2]) .. HEX.muted .. "  " .. (row[3] and ("as of " .. row[3]) or "now") .. "|r"
            end
            l[#l + 1] = HEX.muted .. "Other characters: their gold when you last played them.|r"
            ns.Tooltip.Text(owner, l)
        end
        local data = {
            { "Gold now", FormatMoney(money), state.scope == "all" and (#chars .. " characters") or state.scope, charTip },
            { "Today", FormatMoney(tInc - tExp, true), "in " .. FormatMoney(tInc) .. "  out " .. FormatMoney(tExp) },
            { rangeLabel .. " net", FormatMoney(rInc - rExp, true), "in " .. FormatMoney(rInc) .. "  out " .. FormatMoney(rExp) },
            { "This session", sNet and FormatMoney(sNet, true) or "-", sHour and (FormatMoney(sHour, true) .. " per hour") or "per hour after 5 min", sessionTip },
            { "Best income", bestK and KIND_LABEL[bestK] or "-", bestV and FormatMoney(bestV, true) or "" },
            { "Biggest cost", worstK and KIND_LABEL[worstK] or "-", worstV and FormatMoney(worstV, true) or "" },
        }
        for i, tile in ipairs(self.tiles) do
            tile.label:SetText(data[i][1])
            tile.value:SetText(data[i][2])
            tile.sub:SetText(data[i][3])
            tile.tip = data[i][4]
        end

        local days, order = Economy.ScopeDays(state.scope)
        local series = {}
        local from = since and Today(since) or nil
        -- Each point: { day, gold, the day, n = characters counted, of = characters
        -- with readings }. A day before another character's first reading counts
        -- only the characters read by then.
        for _, day in ipairs(order) do
            local d = days[day]
            local gold = d.money or d.part
            if (not from or day >= from) and gold then
                series[#series + 1] = { day, gold, d, n = d.have, of = d.of }
            end
        end
        if money then
            local today = Today(now)
            -- Gold now counts every character with gold on record (this one live).
            local n = state.scope == "all" and #chars or 1
            local last = series[#series]
            if last and last[1] == today then last[2], last.n, last.of = money, n, math.max(n, last.of or n)
            elseif not from or today >= from then series[#series + 1] = { today, money, days[today], n = n, of = n } end
        end
        -- The subtitle compares points over the same characters: the last run of
        -- points that count as many characters as the newest one.
        local first = #series
        while first > 1 and series[first - 1].n == series[#series].n do first = first - 1 end
        local fewer = first > 1
        self.chartCard.title:SetText("Gold over time  " .. HEX.muted .. ScopeLabel() .. "  ·  " .. rangeLabel .. "|r")
        self.chartCard.sub:SetText(#series - first + 1 > 1
            and ((fewer and ("from " .. series[first][1]:sub(6) .. ": ") or "from ") .. FormatMoney(series[first][2]) .. " to " .. FormatMoney(series[#series][2])
                .. "  (" .. FormatMoney(series[#series][2] - series[first][2], true) .. ")"
                .. (fewer and (HEX.muted .. "  ·  earlier days count fewer characters|r") or ""))
            or (fewer and (HEX.muted .. "earlier days count fewer characters|r") or "one point per day: gold at the end of the day"))
        self.plot:Draw(series)

        local rows = { { header = true, text = "By source" } }
        local kinds = {}
        for k, val in pairs(by) do kinds[#kinds + 1] = { k, val } end
        table.sort(kinds, function(a, b) return a[2] > b[2] end)
        local maxAbs = 0
        for _, kv in ipairs(kinds) do maxAbs = math.max(maxAbs, math.abs(kv[2])) end
        for _, kv in ipairs(kinds) do
            rows[#rows + 1] = { text = KIND_LABEL[kv[1]] or kv[1], cols = { FormatMoney(kv[2], true) }, kind = kv[1],
                bar = { math.abs(kv[2]), maxAbs, color = kv[2] >= 0 and { 0.30, 0.70, 0.35 } or { 0.80, 0.30, 0.30 } },
                tooltip = DRILL_TIP }
        end
        if #kinds == 0 then rows[#rows + 1] = { text = HEX.muted .. "Nothing yet in this range.|r" } end
        rows[#rows + 1] = { header = true, text = "Per day" }
        local maxDay = 0
        for _, day in ipairs(order) do
            if not from or day >= from then maxDay = math.max(maxDay, math.abs(days[day].inc - days[day].exp)) end
        end
        for i = #order, 1, -1 do
            local day = order[i]
            if from and day < from then break end
            local d = days[day]
            local net = d.inc - d.exp
            rows[#rows + 1] = { text = day, cols = { FormatMoney(net, true) },
                bar = { math.abs(net), maxDay, color = net >= 0 and { 0.30, 0.70, 0.35 } or { 0.80, 0.30, 0.30 } },
                tooltip = function(owner)
                    local lines = { day, "in " .. FormatMoney(d.inc) .. "   out " .. FormatMoney(d.exp) }
                    for k, val in pairs(d.by) do lines[#lines + 1] = (KIND_LABEL[k] or k) .. "  " .. FormatMoney(val, true) end
                    if d.money then lines[#lines + 1] = "Gold at the end: " .. FormatMoney(d.money)
                    elseif d.part then
                        lines[#lines + 1] = "Gold at the end: " .. FormatMoney(d.part) .. "  (" .. d.have .. " of " .. d.of .. " characters)"
                    end
                    ns.Tooltip.Text(owner, lines)
                end }
        end
        if state.drill then
            self:Drill(by[state.drill])
        else
            self.side.title:SetText("Where it came from")
            self.sources:SetItems(rows)
            self.side.sub:SetText(rangeLabel .. "  ·  net " .. FormatMoney(rInc - rExp, true))
        end
    end
    return v
end

---------------------------------------------------------------------------
-- Transactions
---------------------------------------------------------------------------
local function BuildTransactions(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.card = Style.Card(v, "Transactions")
    v.card:SetAllPoints()
    v.card.sub:SetText("Click a kind to hide it, right-click for only that kind.")
    local chipRow = CreateFrame("Frame", nil, v.card.content)
    chipRow:SetPoint("TOPLEFT", 6, -4)
    chipRow:SetPoint("TOPRIGHT", -6, -4)
    chipRow:SetHeight(22)
    v.chips = {}
    local x = 0
    for _, k in ipairs(Economy.KINDS) do
        local chip = Style.Button(chipRow, k.label, 74, function(_, button)
            if button == "RightButton" then
                local solo = true
                for _, other in ipairs(Economy.KINDS) do
                    if (other.key == k.key) == (state.hidden[other.key] == true) then solo = false end
                end
                for _, other in ipairs(Economy.KINDS) do state.hidden[other.key] = (not solo and other.key ~= k.key) or nil end
            else
                state.hidden[k.key] = not state.hidden[k.key] or nil
            end
            UI.Refresh()
        end, "Click: show or hide. Right-click: only this kind (again: all).", { height = 20, title = k.label })
        chip:SetPoint("TOPLEFT", x, 0)
        chip.key = k.key
        x = x + 77
        v.chips[#v.chips + 1] = chip
    end
    local holder = CreateFrame("Frame", nil, v.card.content)
    holder:SetPoint("TOPLEFT", 0, -30)
    holder:SetPoint("BOTTOMRIGHT")
    v.list = Style.List(holder, { labelWidth = 86, colWidths = { 110 }, search = true, hint = "Search items, names, kinds..." })

    function v:Footer() return "Read from the window you had open. Repairs: vendor spending with no item change. Loot in one zone is merged." end

    function v:Refresh()
        for _, chip in ipairs(self.chips) do Paint(chip, not state.hidden[chip.key]) end
        local data = ns.Data.List(self.list, {
            name = "economy:transactions", sources = { "economy" }, key = ViewKey(HiddenKey()),
            row = EntryRow, empty = "No transactions in this range (or all kinds are hidden).",
            -- Decoding every packed entry in the click was a 60-80 ms frame on a full log.
            soon = true,
            build = function(add)
                local net = 0
                for _, item in ipairs(Entries(function(e) return not state.hidden[e.kind] end)) do
                    add(item)
                    if item.e.kind ~= "transfer" or state.scope ~= "all" then net = net + item.e.amount end
                end
                return { net = net, capped = Capped() }
            end,
        })
        if data.net == nil then
            self.card.title:SetText("Transactions  " .. HEX.muted .. "…  ·  " .. ScopeLabel() .. "  ·  " .. RangeLabel() .. "|r")
            return
        end
        self.card.title:SetText("Transactions  " .. HEX.muted .. #data.rows .. "  ·  " .. ScopeLabel() .. "  ·  " .. RangeLabel() .. "|r  "
            .. FormatMoney(data.net, true)
            .. (data.capped and (HEX.muted .. "  ·  newest " .. Economy.MAX_LOG .. " per character (Overview has the full totals)|r") or ""))
    end
    return v
end

---------------------------------------------------------------------------
-- Trades
---------------------------------------------------------------------------
local function TradeRow(item)
    local e = item.e
    local partner = e.detail or "?"
    local gave = ItemsText(e.gave, 3)
    local got = ItemsText(e.got, 3)
    return {
        label = date("%b %d %H:%M", e.t),
        text = CharShort(item.char) .. (e.kind == "transfer" and (HEX.compare .. "transfer|r  ") or "") .. HEX.gold .. tostring(partner) .. "|r"
            .. (got and ("  got " .. got) or "") .. (gave and ("  gave " .. gave) or "")
            .. ((e.gotMoney or 0) > 0 and ("  got " .. FormatMoney(e.gotMoney)) or "")
            .. ((e.gaveMoney or 0) > 0 and ("  gave " .. FormatMoney(e.gaveMoney)) or ""),
        cols = { e.amount ~= 0 and FormatMoney(e.amount, true) or (HEX.dim .. "-|r") },
        tooltip = function(owner) EntryTooltip(owner, item) end,
    }
end

local function BuildTrades(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.card = Style.Card(v, "Trades")
    v.card:SetAllPoints()
    v.list = Style.List(v.card.content, { labelWidth = 86, colWidths = { 110 }, search = true, hint = "Search players, items..." })
    function v:Footer() return "Trades with other players, and mail and trades between your own characters (transfers)." end
    function v:Refresh()
        local data = ns.Data.List(self.list, {
            name = "economy:trades", sources = { "economy" }, key = ViewKey(),
            row = TradeRow, empty = "No trades in this range.", soon = true,
            build = function(add)
                local partners, n = {}, 0
                for _, item in ipairs(Entries(function(e) return e.kind == "trade" or e.kind == "transfer" end)) do
                    -- One player however many letters (each subject is its own detail),
                    -- with or without your realm in the name.
                    local partner = Economy.PartnerKey(item.e.detail) or "?"
                    if not partners[partner] then partners[partner], n = true, n + 1 end
                    add(item)
                end
                return { partners = n }
            end,
        })
        if data.partners == nil then
            self.card.title:SetText("Trades  " .. HEX.muted .. "…  ·  " .. ScopeLabel() .. "  ·  " .. RangeLabel() .. "|r")
            return
        end
        self.card.title:SetText("Trades  " .. HEX.muted .. #data.rows .. " with " .. data.partners .. " players  ·  " .. ScopeLabel() .. "  ·  " .. RangeLabel() .. "|r")
    end
    return v
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local VIEWS = {
    { key = "overview", label = "Overview", build = BuildOverview },
    { key = "transactions", label = "Transactions", build = BuildTransactions },
    { key = "trades", label = "Trades", build = BuildTrades },
}

local function Build()
    frame = Style.Window(ns.FRAME .. "EconomyWindow", "Gold", nil, nil,
        { nav = "gold", settings = "gold", section = "Trade", hidden = true })

    -- Title bar, right to left: the character, then the range shared by every tab.
    frame.scope = frame.header:Add(Style.Button(frame, "", 170, function(_, button)
        local keys = { "all" }
        for key in pairs(db().economy) do keys[#keys + 1] = key end
        table.sort(keys, function(a, b) if a == "all" then return true elseif b == "all" then return false end return a < b end)
        local i = 1
        for n, key in ipairs(keys) do if key == state.scope then i = n end end
        i = i + (button == "RightButton" and -1 or 1)
        if i > #keys then i = 1 elseif i < 1 then i = #keys end
        state.scope = keys[i]
        UI.Refresh()
    end, "All characters together, or one. Left-click: next. Right-click: previous.", { small = true, title = "Character" }))
    Style.AttachDropdown(frame.scope, function()
        local list = { { key = "all", label = "All characters" } }
        local keys = {}
        for key in pairs(db().economy) do keys[#keys + 1] = key end
        table.sort(keys)
        for _, key in ipairs(keys) do list[#list + 1] = { key = key, label = key } end
        return Style.ChoiceItems(list, state.scope, function(key) state.scope = key UI.Refresh() end)
    end)
    frame.ranges = {}
    for i = #RANGES, 1, -1 do
        local r = RANGES[i]
        local b = frame.header:Add(Style.Button(frame, r[2], 58, function() state.range = r[1] UI.Refresh() end, nil, { small = true }))
        b.range = r[1]
        frame.ranges[#frame.ranges + 1] = b
    end

    local tabHolder = CreateFrame("Frame", nil, frame)
    tabHolder:SetPoint("TOPLEFT", PAD, -44)
    tabHolder:SetPoint("TOPRIGHT", -PAD, -44)
    tabHolder:SetHeight(26)
    frame.tabs = Style.Tabs(tabHolder, VIEWS, function(key) state.view = key UI.Refresh() end)
    local line = Style.HLine(frame)
    line:SetPoint("TOPLEFT", PAD, -70)
    line:SetPoint("TOPRIGHT", -PAD, -70)

    local body = CreateFrame("Frame", nil, frame)
    body:SetPoint("TOPLEFT", PAD, -78)
    body:SetPoint("BOTTOMRIGHT", -PAD, 34)
    -- Built after login a view at a time (Data.Step pauses only between views in
    -- the prebuild job; the window's Show runs the rest first if it opens meanwhile).
    for _, def in ipairs(VIEWS) do
        ns.Data.Step(ns.Data.VIEW_MS)
        views[def.key] = def.build(body)
    end
    frame.footer = Style.Text(frame, "GameFontDisableSmall")
    frame.footer:SetPoint("BOTTOMLEFT", PAD + 2, 12)
    frame.footer:SetPoint("RIGHT", -PAD, 0)
    frame:HookScript("OnShow", function() UI.Refresh() end)
end

function UI.Refresh()
    if not frame or not frame:IsShown() then return end
    if not views[state.view] then state.view = "overview" end
    if state.scope ~= "all" and not db().economy[state.scope] then state.scope = "all" end
    frame.scope:SetLabel(ScopeLabel() .. "  >")
    for _, b in ipairs(frame.ranges) do b:SetOn(b.range == state.range) end
    frame:SetStatus(UI.PageStatus().text)
    frame.tabs:Select(state.view)
    for key, v in pairs(views) do v:SetShown(key == state.view) end
    local v = views[state.view]
    v:Refresh()
    frame.footer:SetText(v:Footer() or "")
end

local TAB_ALIAS = { overview = "overview", transactions = "transactions", trades = "trades" }

-- Nav's entry point: tab (overview / transactions / trades, "gold/" allowed);
-- arg: a character to show ("all" for every one). The auctions that were a
-- tab here open the Auction House page's My auctions.
-- Transactions with only one kind shown (a drill-down's way to the lines).
function UI.ShowLines(kind)
    for _, k in ipairs(Economy.KINDS) do state.hidden[k.key] = (k.key ~= kind) or nil end
    state.view = "transactions"
    return UI.ShowPage("transactions")
end

function UI.ShowPage(tab, view, arg)
    tab = tab and tostring(tab):lower():gsub("^gold/", "") or nil
    if tab == "auctions" and ns.MarketUI and ns.MarketUI.ShowPage then return ns.MarketUI.ShowPage("mine", "auctions") end
    if not frame then Build() end
    if tab and TAB_ALIAS[tab] then state.view = TAB_ALIAS[tab] end
    if type(arg) == "string" and (arg == "all" or db().economy[arg]) then state.scope = arg end
    frame:Show()
    UI.Refresh()
    return true
end

function UI.Show(view)
    return UI.ShowPage(view)
end

function UI.Toggle(view)
    if frame and frame:IsShown() and (not view or view == state.view) then frame:Hide() else UI.Show(view) end
end

-- The Home line and the rail tag: gold made or spent today, every character.
function UI.PageStatus()
    local inc, exp = Economy.ScopeTotals("all", Economy.DayStart(time()))
    local net = (inc or 0) - (exp or 0)
    return { text = "Today " .. FormatMoney(net, true), tone = net > 0 and "good" or (net < 0 and "bad" or nil), net = net }
end

function UI.IsShown() return frame ~= nil and frame:IsShown() end
UI.views = views
-- Redrawn when the economy data changes (a loot, a sale), once a second at most.
-- Frames and the Overview's totals and gold history are built after login.
ns.Data.Window(UI, { "economy" }, {
    prebuild = function() if not frame then Build() end end,
    warm = function()
        Economy.ScopeTotals(state.scope, Economy.DayStart())
        Economy.ScopeTotals(state.scope, RangeStart())
        Economy.ScopeDays(state.scope)
    end,
})
