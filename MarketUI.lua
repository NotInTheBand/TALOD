-- TALOD - the Auction House page (Trade > Auction House), ordered the way a
-- visit goes: Today (what needs you), Buy (Deals | Bids), Sell (your bags),
-- Sell junk (Sold | Always sell | Never sell), My auctions (Auctions | By item) and Prices (every item you have seen, with
-- the price graph, and for an item with a full look its ladder, own-it-all
-- and reset plans). Numbers come from Market.lua and AuctionDesk.lua; Today,
-- My auctions and the control plan are built in AuctionDeskUI.lua, which
-- loads later and hands its parts in at build time. Nothing here buys or
-- posts; a search at the Auction House is one per click.

local ADDON_NAME, ns = ...
local Style = ns.Style
local COLORS, HEX = Style.COLORS, Style.HEX
local Market, Prices = ns.Market, ns.Prices

local UI = {}
ns.MarketUI = UI

local PAD = 12
-- view: the shown view (today, deals, bids, sell, mine, sellthrough, prices);
-- the tab follows from it. buyView / mineView: each tab's last view.
local state = { view = "today", search = "", selected = nil, buyView = "deals", mineView = "mine", junkView = "junksold",
    mineFilter = "all", priceFilter = "all" }
local frame
local views = {}

local TABS = {
    { key = "today", label = "Today" }, { key = "buy", label = "Buy" }, { key = "sell", label = "Sell" },
    { key = "junk", label = "Sell junk" }, { key = "mine", label = "My auctions" }, { key = "prices", label = "Prices" },
}
local TAB_VIEWS = {
    buy = { { key = "deals", label = "Deals" }, { key = "bids", label = "Bids" } },
    mine = { { key = "mine", label = "Auctions" }, { key = "sellthrough", label = "By item" } },
    junk = { { key = "junksold", label = "Sold" }, { key = "junkalways", label = "Always sell" },
        { key = "junknever", label = "Never sell" } },
}
local VIEW_TAB = { today = "today", deals = "buy", bids = "buy", sell = "sell", mine = "mine", sellthrough = "mine",
    prices = "prices", junksold = "junk", junkalways = "junk", junknever = "junk" }
UI.TABS, UI.TAB_VIEWS, UI.VIEW_TAB = TABS, TAB_VIEWS, VIEW_TAB

local function db() return ns.DB() end

local function Money(c)
    if not c then return HEX.dim .. "-|r" end
    return ns.Professions.Money(c)
end

-- Percent with its tone, an age by freshness, supply text, and a click that
-- also searches an open Auction House: one copy, in ProfessionsUI.lua.
local Shared = ns.ProfessionsUI
local Pct, AgeText, ShowOnAH, Supply = Shared.Pct, Shared.AgeText, Shared.ShowOnAH, Shared.Supply
UI.Pct, UI.ShowOnAH = Pct, ShowOnAH

local function Signed(c)
    if not c then return HEX.dim .. "-|r" end
    return (c >= 0 and HEX.good or HEX.bad) .. (ns.AuctionDesk and ns.AuctionDesk.Signed(c) or Money(c)) .. "|r"
end

-- One item on Prices, from anywhere on the page (its detail opens there).
local function OpenPrices(id, full)
    if id then state.selected = id end
    if full and id and Prices.Ladder(id) then state.priceFilter, state.focusControl = "full", true
    elseif id and not Prices.Ladder(id) then state.priceFilter = "all" end
    if id and state.search ~= "" then
        state.search = ""
        if views.prices then views.prices.search:SetText("") end
    end
    state.view = "prices"
    UI.Refresh()
end
UI.OpenPrices = OpenPrices

---------------------------------------------------------------------------
-- Prices: list + detail (with the control plan for an item with a full look)
---------------------------------------------------------------------------
-- The change cell of Lowest and Supply: "new" (muted) while this is the
-- only look, as there is nothing earlier to compare with; else the change.
local function Change(x, looks)
    if (looks or 0) <= 1 then return HEX.muted .. "new|r" end
    return Pct(x)
end
UI.Change = Change

-- extra: rows put in before "Every look" (the control plan).
local function DetailRows(id, extra)
    local out = {}
    local s = Market.Stats(id)
    local name, _, _, sell, bind = Market.ItemInfo(id)
    if not s then
        out[1] = { text = HEX.muted .. "Not seen on the Auction House yet.|r" }
        for _, r in ipairs(extra or {}) do out[#out + 1] = r end
        return out
    end
    out[#out + 1] = { header = true, text = "Now" }
    out[#out + 1] = { label = "Lowest", text = HEX.white .. Money(s.p) .. "|r each  ·  " .. AgeText(s.t)
            .. (s.overNow and (HEX.bad .. "  overpriced|r") or ""), cols = { Change(s.trend, s.looks) },
        tooltip = function(o) ns.Tooltip.Text(o, { "Lowest buyout per unit at your last look.",
            s.trendBase and ("Right: against your earlier looks (the middle of each day: " .. Money(math.floor(s.trendBase + 0.5)) .. ").")
                or "Right: against your earlier looks (none yet).",
            s.usual and ("Usual price " .. Money(math.floor(s.usual + 0.5)) .. (s.usualStale and ", from old looks only" or "") .. ".") or nil,
            s.overNow and string.format("Over %dx the usual price: the cheap ones are gone or the price was not per unit. "
                .. "Left out of the usual; selling counts the usual price instead.", Market.OUTLIER_FACTOR) or nil }) end }
    out[#out + 1] = { label = "Supply", text = Supply(s.n, s.a), cols = { Change(s.supplyTrend, s.looks) },
        tooltip = function(o) ns.Tooltip.Text(o, { "Auctions and units listed at your last look.",
            s.avgN and string.format("Usually %s. Right: now against that.", ns.Plural(math.floor(s.avgN + 0.5), "unit"))
                or (s.looks > 1 and "Too few looks with a unit count for a usual supply." or "One look so far.") }) end }
    -- The usual price's own age: its newest look, "old" past the 14 days the
    -- profit rule trusts it (a months-old usual is not this week's market).
    local ut = s.usualT
    local usualAge = ut and (HEX.muted .. "  ·  newest " .. AgeText(ut)
        .. ((time() - ut > Market.USUAL_MAX_AGE) and (HEX.gold .. "  old|r") or "") .. "|r") or ""
    out[#out + 1] = { label = "Usual", text = string.format("%s  ·  low %s  ·  high %s  ·  %d %s", Money(s.usual and math.floor(s.usual + 0.5)),
        Money(s.low), Money(s.high), s.looks, s.looks == 1 and "look" or "looks") .. usualAge,
        tooltip = function(o) ns.Tooltip.Text(o, { "Usual price", string.format("The middle (median) of your looks, leaving out the overpriced "
            .. "ones (over %dx the middle; marked red in the graph and under Every look) and the thin cheap ones (under half of it "
            .. "with one auction or few units). Low and high: of the looks kept.", Market.OUTLIER_FACTOR) }) end }
    local craft = Market.CraftCost(id)
    if craft then
        local each = math.floor(craft.each + 0.5)
        local diff = s.p and s.p > 0 and (each - s.p) / s.p or nil
        out[#out + 1] = { label = "Craft", text = HEX.white .. Money(each) .. "|r" .. HEX.muted
                .. (craft.spare and " each, making one batch (whole stacks: materials left over)  ·  " or " each  ·  ") .. craft.r.name
                .. (craft.estimated and "  (partly the usual price: about)" or "") .. "|r",
            cols = { Pct(diff) },
            tooltip = function(o) ns.Tooltip.Text(o, { "Crafting price", "Materials of the cheapest recipe that makes it: a vendor, "
                .. "the listings you read in the last day, else the usual price over 14 days; divided by how many it makes.",
                "Right: against the lowest now (green = cheaper to craft).",
                craft.estimated and "Some materials have no listings read in the last day: their usual price stands in (about)." or nil }) end }
    end
    if s.over > 0 then
        out[#out + 1] = { label = "Overpriced", text = HEX.bad .. s.over .. (s.over == 1 and " look" or " looks") .. "|r" .. HEX.muted
            .. "  left out (up to " .. Money(s.highAll) .. ")|r" }
    end
    out[#out + 1] = { header = true, text = "Selling it" }
    local post, _, atUsual, onlyMine, stack, vendorPays = Market.PostPrice(id)
    out[#out + 1] = { label = "Post at", text = HEX.white .. Money(post) .. "|r"
        .. ((stack and stack > 1 and post) and (HEX.white .. " (" .. Money(post * stack) .. " for " .. stack .. ")|r") or "") .. HEX.muted
        .. (atUsual and "  each: the usual price (the lowest now is odd)"
            or onlyMine and "  each: your own price (only your auctions were listed at your last look)"
            or "  each: 1c under the cheapest auction (its whole stack) at your last look")
        .. ((s.t and time() - s.t > 3600) and ", look again first" or "") .. "|r" }
    if vendorPays then
        out[#out + 1] = { label = "", text = HEX.bad .. "Sell to a vendor: it pays " .. Money(vendorPays)
            .. " each, the AH nets " .. Money(Market.Net(post)) .. " at that price.|r" }
    end
    local fair = Market.FairPrice(id)
    out[#out + 1] = { label = "AH nets", text = Money(Market.Net(fair)) .. HEX.muted .. "  each after the " .. math.floor(Market.CUT * 100) .. "% cut"
        .. (atUsual and ", at the usual price" or "") .. "|r" }
    out[#out + 1] = { label = "Vendor", text = sell and sell > 0 and Money(sell) or (HEX.muted .. "cannot be sold to a vendor|r") }
    if bind == 1 then out[#out + 1] = { label = "", text = HEX.bad .. "Binds when picked up: no auction for you.|r" } end
    local mv = Market.Movement(id)
    local ev = Market.MovementLines(mv)
    out[#out + 1] = { label = "Moves", text = mv.hex .. mv.label .. "|r" .. HEX.muted .. "  " .. ev[1] .. "|r" }
    if ev[2] then out[#out + 1] = { label = "", text = HEX.muted .. ev[2] .. "|r" } end
    local sales = mv.sales
    if sales.sold > 0 or sales.listed > 0 or (sales.overdue or 0) > 0 or sales.expired > 0 then
        out[#out + 1] = { label = "You", text = string.format("sold %d auctions (%d units)%s%s%s", sales.sold, sales.units,
            sales.perUnit and (", " .. Money(math.floor(sales.perUnit)) .. " each") or "",
            (sales.listed > 0 and (", " .. sales.listed .. " listed now") or "")
                .. ((sales.overdue or 0) > 0 and (", " .. sales.overdue .. " may have ended") or ""),
            sales.expired > 0 and (", " .. sales.expired .. " expired / cancelled") or "") }
        local rate = Market.SellRateText(sales)
        if rate then
            out[#out + 1] = { label = "Sells", text = (sales.hard and HEX.bad or "") .. rate .. (sales.hard and "  ·  hard to sell|r" or "")
                .. (sales.depositLost > 0 and (HEX.muted .. "  ·  " .. Money(sales.depositLost) .. " deposits lost|r") or ""),
                tooltip = function(o) ns.Tooltip.Text(o, { "Your sell rate", "Auctions of it that sold, of those that ended (every character). "
                    .. string.format("Once %d have ended, values everywhere count it: this share sells at the AH price after the cut, "
                        .. "the rest comes back and is worth the vendor price less the deposit.", Market.SELL_MIN_ENDED) }) end }
        end
    end
    out[#out + 1] = { header = true, text = "Other prices" }
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if api and api.GetAuctionPriceByItemID then
        -- With the day of its scan: a price of unknown age is said to be so.
        local ap, at = Prices.FromAuctionator(id)
        out[#out + 1] = { label = "Auctionator", text = ap and (Money(ap) .. HEX.muted .. "  " .. (at and Prices.Age(at, "auctionator") or "age unknown") .. "|r")
            or (HEX.muted .. "no price|r") }
    end
    local d = ns.ProfessionData and ns.ProfessionData.items[id]
    if d and d.ah then out[#out + 1] = { label = "Wowhead", text = Money(d.ah) .. HEX.muted .. "  Classic Era average (not this server)|r" } end
    if d and d.vendor then out[#out + 1] = { label = "Vendor sells", text = Money(d.vendor) } end

    local made, used = Market.MadeBy(id), Market.UsedIn(id)
    if #made > 0 then
        out[#out + 1] = { header = true, text = "Made by" }
        for _, r in ipairs(made) do
            local pr = Market.CraftProfit(r)
            local makes = r.makes or 1
            out[#out + 1] = { label = r.prof:sub(1, 12), text = r.name .. HEX.muted .. "  " .. r.skill .. "  ·  materials " .. Money(pr.cost)
                .. (makes ~= 1 and string.format(" for %s (%s each)", makes, Money(pr.cost / makes)) or "")
                .. (pr.unknown and " + materials with no price" or (pr.guessed and " (partly estimated)" or "")) .. "|r",
                cols = { pr.profit and ((pr.profit >= 0 and HEX.good or (HEX.bad .. "-")) .. Money(math.abs(pr.profit)) .. "|r") or "" } }
        end
    end
    if #used > 0 then
        out[#out + 1] = { header = true, text = "Used in  " .. HEX.muted .. "(" .. ns.Plural(#used, "recipe") .. ")|r" }
        for i, r in ipairs(used) do
            if i > 10 then out[#out + 1] = { label = "", text = HEX.muted .. "and " .. (#used - 10) .. " more|r" } break end
            out[#out + 1] = { label = r.prof:sub(1, 12), text = r.name .. HEX.muted .. "  " .. r.skill .. "|r" }
        end
    end
    for _, r in ipairs(extra or {}) do out[#out + 1] = r end
    out[#out + 1] = { header = true, text = "Every look" }
    local points = Market.Points(id)
    for i = #points, 1, -1 do
        local pt = points[i]
        out[#out + 1] = { label = date("%b %d %H:%M", pt.t), text = Money(pt.p) .. " each"
            .. (pt.over and (HEX.bad .. "  overpriced, left out|r") or "") .. (pt.b and (HEX.muted .. "  (browse)|r") or ""),
            cols = { HEX.muted .. Supply(pt.n, pt.a) .. "|r" } }
    end
    return out
end
UI.DetailRows = DetailRows

-- "  ·  craft 1g 20s" on a Prices row, green when crafting is cheaper than
-- the lowest buyout, "~" when a material is priced at its usual price (about).
local function CraftTag(id, lowest)
    local craft = Market.CraftCost(id)
    if not craft then return "" end
    local each = math.floor(craft.each + 0.5)
    return HEX.muted .. "  ·  craft " .. ((lowest and each < lowest) and HEX.good or "") .. (craft.estimated and "~" or "")
        .. Money(each) .. "|r"
end

-- One row of the Prices tab (built when drawn: Data.List).
-- Gear rows: the gain for you (Loot.Gain, the number the Loot page and the
-- tooltip show); other rows leave the column empty.
-- Whether an item is gear, kept per id once the game named it (a full scan's thousands of items are
-- asked on every gains pass and redraw; each answer was a guarded game call).
local isGear = {}
local function IsGear(id)
    local v = isGear[id]
    if v ~= nil then return v end
    local L = ns.Loot
    if not (L and L.GainSlots) then return false end
    if not L.GainSlotsKept then return L.GainSlots(id) ~= nil end
    local slots, keep = L.GainSlotsKept(id)
    v = slots ~= nil
    if keep then isGear[id] = v end
    return v
end

local function GainCol(id)
    local L = ns.Loot
    if not (L and L.GainCell and IsGear(id)) then return "" end
    return L.GainCell(id)
end

-- A gear row's tooltip: the item's own, whose gain section (Loot.GainSection) writes the
-- gain once: the figure, an uncounted effect's mark and why, what it was measured against.
-- When that section wrote nothing (switched off, the item still loading) the row adds the
-- long line itself (Loot.TipGainLine).
local function GainTip(id)
    return function(owner)
        local t = ns.Tooltip.Open(owner)
        t:Item("item:" .. id)
        ns.Loot.TipGainLine(t, id)
        t:Show()
    end
end
UI.GainTip = GainTip

local function PriceRow(it)
    local _, icon = Market.ItemInfo(it.id)
    local gain = GainCol(it.id)
    return {
        icon = icon,
        text = Market.ItemText(it.id) .. (Prices.Ladder(it.id) and (HEX.muted .. "  · ladder|r") or "")
            .. HEX.muted .. "  " .. Supply(it.e.n, it.e.a) .. "|r" .. CraftTag(it.id, it.e.p),
        cols = { AgeText(it.e.t), it.s.overNow and (HEX.bad .. "over|r") or Pct(it.s.trend), HEX.white .. Money(it.e.p) .. "|r", gain },
        sort = { it.e.t, it.s.trend, it.e.p },
        tooltip = gain ~= "" and GainTip(it.id) or nil,
    }
end

-- A full scan leaves thousands of items: the sorted list is kept until a
-- price or the search changes (a minute at most, for the ages),
-- and only the rows on screen are formatted. Also built ahead (warm-up).
-- Each item is its own lazy list row (Data.Row, PriceRow when drawn): a
-- price change used to make the list wrap all 5,000+ again in the redraw.
-- The number of items with a full look, kept per prices version: a walk
-- over thousands of ladders on every redraw. LadderCountKept: the last count
-- while the background job counts again (nil before any).
local function LadderKey() return ns.Data.Key("prices") .. "|" .. tostring(Prices.RealmKey()) end
local function LadderCount()
    return ns.Data.Memo("market:laddercount", LadderKey(), function()
        local n = 0
        for _ in pairs(Prices.AllLadders()) do n = n + 1 end
        return { n = n }
    end).n
end
local function LadderCountKept()
    local D = ns.Data
    if not (D.Clock and D.Clock()) or D.Has("market:laddercount", LadderKey()) then return LadderCount() end
    local v = D.Peek("market:laddercount")
    return v and v.n
end

local priceGainKey -- the gain key the Prices rows were last built with
local priceGen = { v = 0 }  -- moved on with a new gain key: every row formats again (Data.Row gen)
local warmedGainKey         -- the gain key whose gains were last read ahead (job:market:gains)

-- The gains of the gear rows, read ahead in a background job (each one is a
-- small computation; the rows on screen were a few ms in one frame), the
-- first `upTo` rows or all of them.
local function WarmGains(items, upTo)
    local L = ns.Loot
    if not (L and L.Gain and L.GainSlots) then return end
    for i, it in ipairs(items) do
        if upTo and i > upTo then break end
        if IsGear(it.id) then L.Gain(it.id) end
        ns.Data.Step()
    end
end
local PRICE_JOB, PRICE_AGE = "job:market:prices", 300
local function PriceKey()
    return ns.Data.Key("prices") .. "|" .. tostring(Prices.RealmKey()) .. "|" .. state.search
end
local function PriceItemsNow()
    local search = state.search
    -- Newest look first; the column titles sort it otherwise.
    return ns.Data.Memo("market:prices", PriceKey(), function()
        local out = {}
        for id, e in pairs(Prices.All()) do
            local name = Market.ItemInfo(id)
            if search == "" or name:lower():find(search, 1, true) then
                -- A pause point before the item's statistics too: the item's name and its
                -- statistics are each their own stretch.
                ns.Data.Step()
                local it = { id = id, e = e, name = name, s = Market.Stats(id), time = e.t }
                -- Each row's age, late name and tags are formatted again
                -- when drawn a minute later (the list itself is kept).
                out[#out + 1] = ns.Data.Row(PriceRow, it, it, 60, priceGen)
            end
            ns.Data.Step()
        end
        return ns.Utils.SortBy(out, function(x) return ns.Utils.NumKey(x.e.t, true) end, true)
    -- Nothing here moves with the clock; the age picks up item names the
    -- game's item cache sends later.
    end, PRICE_AGE)
end

-- The items for the list: built in a background job (thousands of items'
-- statistics were 70-190 ms in the frame that opened the tab), the last list
-- (or none, loading = true) meanwhile; the tab redraws when it lands.
local EMPTY = {}
local function PriceItems()
    local D = ns.Data
    if not (D.Clock and D.Clock()) or (D.InJob and D.InJob()) or D.Has("market:prices", PriceKey(), PRICE_AGE) then
        return PriceItemsNow(), false
    end
    if not D.JobState(PRICE_JOB) then
        D.Background(PRICE_JOB, function()
            local items = PriceItemsNow()
            -- The first screenful formatted here: thirty rows' names, supply
            -- and recipe tags were 3-5 ms in the frame that showed them.
            WarmGains(items, 60)
            for i = 1, math.min(40, #items) do
                Style.ReadyRow(items[i])
                D.Step()
            end
            -- What the redraw that shows them reads too: kept, not walked in its frame.
            Prices.Count()
            LadderCount()
            if Market.WarmUsedIn then Market.WarmUsedIn() end
            -- The redraw that shows them: in a frame of its own, not the one of this job's last slice.
            if UI.RefreshNext and UI.IsShown and UI.IsShown() and state.view == "prices" then UI.RefreshNext() end
        end, nil, { budget = D.UI_BUDGET })
    end
    return D.Peek("market:prices") or EMPTY, true
end

local PRICE_COLUMNS = { name = "Item", "Seen", "Trend", "Price", "Gain" }
local CONTROL_COLUMNS = { name = "Item", "Own it all", "Best reset", "Top seller", "" }
-- The full-look view has one column fewer: its 4th is kept as a column left out (false), so the
-- list hides the "Gain" title and cells it drew there for all items, instead of leaving them over
-- "Top seller" (a list only visits the columns it has: Design LF-3, D-2274).
local PRICE_WIDTHS, CONTROL_WIDTHS = { 58, 46, 64, 50 }, { 84, 80, 60, false }

-- The send button on the detail card: one search per click, only while the
-- Auction House is open.
local function SearchButtonState(id)
    local H = ns.AHHelper
    if not H or not id then return false, "pick an item first" end
    if not H.IsOpen() then return false, "open the Auction House first" end
    if H.state and H.state.scan then return false, "a full scan is running" end
    return true
end

local function BuildPrices(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.left = Style.Card(v, "Seen on the Auction House")
    v.left:SetPoint("TOPLEFT")
    v.left:SetPoint("BOTTOMLEFT")
    v.left:SetWidth(470)
    local top = CreateFrame("Frame", nil, v.left.content)
    top:SetPoint("TOPLEFT", 6, -4)
    top:SetPoint("TOPRIGHT", -6, -4)
    top:SetHeight(48)
    v.search = Style.SearchBox(top, function(text)
        state.search = (text or ""):lower()
        UI.Refresh()
    end, "Search items...")
    v.search:SetPoint("TOPLEFT")
    v.search:SetPoint("TOPRIGHT")
    v.chips = Style.Chips(top, { { key = "all", label = "All items" }, { key = "full", label = "With a full look" } }, function(key)
        state.priceFilter = key
        UI.Refresh()
    end)
    v.chips:SetPoint("TOPLEFT", 0, -26)
    local holder = CreateFrame("Frame", nil, v.left.content)
    holder:SetPoint("TOPLEFT", 0, -56)
    holder:SetPoint("BOTTOMRIGHT")
    v.list = Style.List(holder, { colWidths = PRICE_WIDTHS, columns = PRICE_COLUMNS, time = true, keepOrder = true,
        selected = function(item) return item.id ~= nil and item.id == state.selected end,
        -- Right-click: the Loot page's item menu (Where from?) when it is loaded; never a search.
        menu = function(item, row) return item.id and ns.Utils.LootMenu(row, item.id) or nil end,
        onClick = function(item)
            if item.id then state.selected = item.id UI.Refresh() ShowOnAH(item.id) end
        end })

    v.right = Style.Card(v, "")
    v.right:SetPoint("TOPLEFT", v.left, "TOPRIGHT", 10, 0)
    v.right:SetPoint("BOTTOMRIGHT")
    v.lookup = Style.Button(v.right, "Search at the Auction House", 200, function(self)
        local ok, why = SearchButtonState(state.selected)
        if not ok then ns.Print(why .. ".") return end
        local done, msg = ns.AHHelper.Lookup(state.selected, true)
        if not done and msg then ns.Print(msg) end
    end, { "One search for this item in the Auction House window: one click, one search.",
        "Only while the Auction House is open." }, { kind = "send", small = true })
    v.lookup:SetPoint("TOPRIGHT", -6, -(Style.M.cardHeader - 18) / 2)
    v.right.sub:SetPoint("RIGHT", v.lookup, "LEFT", -8, 0)
    -- The price graph on top, the detail under it.
    v.chart = ns.PriceChart.New(v.right.content)
    v.chart:SetPoint("TOPLEFT", 2, -2)
    v.chart:SetPoint("TOPRIGHT", -2, -2)
    v.chart:SetHeight(150)
    local detailHolder = CreateFrame("Frame", nil, v.right.content)
    detailHolder:SetPoint("TOPLEFT", 0, -158)
    detailHolder:SetPoint("BOTTOMRIGHT")
    v.detail = Style.List(detailHolder, { labelWidth = 74, colWidths = { 110 }, onClick = function(item)
        if item.id and item.id ~= state.selected and Prices.Entry(item.id) then OpenPrices(item.id) end
    end })

    function v:Footer()
        if state.priceFilter == "full" then
            return "Items with a full look (a full scan or an exact search). Reset = buy the cheapest tiers, relist 1c under the "
                .. "next seller's auction. A plan is arithmetic on what you saw: " .. ns.NAME .. " never buys or posts."
        end
        return "Logged as you browse the Auction House: lowest buyout per unit, auctions and units listed. "
            .. "Usual = the middle of your looks, overpriced ones (over " .. Market.OUTLIER_FACTOR .. "x) marked red and left out; "
            .. "% = the price now against your earlier looks (green = cheaper)."
    end

    function v:Refresh()
        local full = state.priceFilter == "full"
        local Desk, DeskUI = ns.AuctionDesk, ns.AuctionDeskUI
        if full and not (Desk and DeskUI) then full, state.priceFilter = false, "all" end
        self.chips:Select(full and "full" or "all")
        local n, newest = Prices.CountKept()
        self.chips:SetCount("all", n)
        self.chips:SetCount("full", LadderCountKept())
        if self.mode ~= (full and "full" or "all") then
            self.mode = full and "full" or "all"
            self.list.colWidths = full and CONTROL_WIDTHS or PRICE_WIDTHS
            self.list:SetColumns(full and CONTROL_COLUMNS or PRICE_COLUMNS)
        end
        if full then
            -- Best reset first; the column titles sort it otherwise.
            local markets = Desk.Markets("profit", state.search)
            if state.selected and not Prices.Ladder(state.selected) then state.selected = nil end
            if not state.selected and markets[1] then state.selected = markets[1].id end
            ns.Data.List(self.list, {
                name = "market:control", key = { tostring(markets) }, maxAge = 60, row = DeskUI.MarketRow,
                empty = state.search ~= "" and "Nothing matches." or "No ladders yet: a full scan (or an exact search of one item) shows every auction of an item.",
                build = function(add)
                    for _, p in ipairs(markets) do add(p, { id = p.id }) end
                end,
            })
            self.left.sub:SetText(string.format("%d with a full look  ·  %s", #markets, Prices.RealmKey() or "?"))
        else
            local items, loading = PriceItems()
            if state.selected and not Prices.Entry(state.selected) then state.selected = nil end
            -- A search that hides the chosen item: the first match is chosen.
            if state.selected and state.search ~= "" then
                local shown = false
                for _, it in ipairs(items) do if it.id == state.selected then shown = true break end end
                if not shown then state.selected = nil end
            end
            if not state.selected and items[1] then state.selected = items[1].id end
            -- The items are the list's rows (lazy Data.Row each, formatted when
            -- drawn and again a minute later): handed over as they are, no
            -- second list of thousands made in the redraw.
            local gainKey = ns.Loot and ns.Loot.GainKey and ns.Loot.GainKey() or ""
            if #items == 0 then
                local empty = loading and "Reading prices…" or state.search ~= "" and "Nothing matches."
                    or "Nothing yet: browse or search the Auction House and prices appear here."
                self.list:SetItems({ { text = HEX.muted .. empty .. "|r" } })
            elseif gainKey ~= priceGainKey and (warmedGainKey == gainKey or not (ns.Data.Clock and ns.Data.Clock())) then
                -- A new gain key, its gains read: each row is formatted again
                -- before it is next sorted, searched or drawn (its Gain column),
                -- on screen or not, and the list sorted again (in the
                -- background when big).
                priceGainKey = gainKey
                priceGen.v = priceGen.v + 1
                self.list.all = items
                self.list:Resort()
            elseif gainKey ~= priceGainKey then
                -- The gains are read first in the background; the rows keep the
                -- last ones until then.
                if not ns.Data.JobState("job:market:gains") then
                    ns.Data.Background("job:market:gains", function()
                        WarmGains(items)
                        warmedGainKey = gainKey
                        if UI.RefreshNext and UI.IsShown() and state.view == "prices" then UI.RefreshNext() end
                    end, nil, { budget = ns.Data.UI_BUDGET })
                end
                self.list:SetItems(items)
            else
                self.list:SetItems(items)
            end
            self.left.sub:SetText(string.format("%s items  ·  %s  ·  newest look %s", n and tostring(n) or "?",
                Prices.RealmKey() or "?", newest and Prices.Age(newest) or "-"))
        end
        -- Rows are kept; the selection is drawn from state (opts.selected).
        self.list:Draw()

        local id = state.selected
        local ok, why = SearchButtonState(id)
        self.lookup:SetEnabled(ok, why)
        if id then
            self.right.title:SetText(Market.ItemText(id))
            local s = Market.Stats(id)
            -- In a falling market the recent level, as the desk counts it (Design LF-1, D-2273).
            local lag = s and s.usual and Market.Lag(id, s)
            local usualText = s and s.usual and ((lag and lag.recent and lag.recent < s.usual)
                and (Money(math.floor(lag.recent + 0.5)) .. " recent") or Money(math.floor(s.usual + 0.5))) or Money(nil)
            self.right.sub:SetText(s and string.format("%s now%s  ·  usual %s  ·  %s", Money(s.p), s.overNow and (HEX.bad .. " (overpriced)|r") or "",
                usualText, Supply(s.n, s.a)) or "")
            -- The control plan, only for an item with a full look.
            local extra, plan
            if Desk and DeskUI and Prices.Ladder(id) then
                plan = Desk.Detail(id)
                if plan then extra = DeskUI.ControlRows(plan) end
            end
            self.hasControl = extra ~= nil
            local rows = DetailRows(id, extra)
            self.detail:SetItems(rows)
            if state.focusControl then
                state.focusControl = nil
                -- Opened for its ladder (/talod ah <item>): the plan at the top.
                for i, r in ipairs(rows) do
                    if r.control then self.detail.offset = i - 1 self.detail:Draw() break end
                end
            end
            self.chart:SetItem(id)
        else
            self.hasControl = false
            self.right.title:SetText("")
            self.right.sub:SetText("")
            self.detail:SetItems({})
            self.chart:SetItem(nil)
        end
    end
    return v
end

---------------------------------------------------------------------------
-- Sell: your bags
---------------------------------------------------------------------------
-- Built when drawn: the colour codes follow the look chosen at login.
local function Verdict(key)
    if key == "ah" then return HEX.good .. "Auction House|r" end
    if key == "vendor" then return HEX.gold .. "Vendor|r" end
    if key == "unseen" then return HEX.muted .. "check the AH|r" end
    return HEX.dim .. "no value|r"
end

-- "Why this price?": the right card of Sell for the picked item, every
-- number with where it came from (lowest now, usual, what you get after
-- the cut, the deposit). Nothing is posted for you: the game's own Create
-- Auction does that.
local function DayShape(t) return date("%a ", t) .. tonumber(date("%d", t)) .. date(" %b", t) end
local function TermTip(key)
    local t = Market.TERMS and Market.TERMS[key]
    return t and function(o) ns.Tooltip.Text(o, { t[1], t[2] }) end or nil
end
local function WhyRows(id)
    local out = {}
    if not id then
        out[1] = { text = HEX.muted .. "Click an item in your bags to see where its price comes from.|r" }
        return out
    end
    local e = Prices.Entry(id)
    local cut = math.floor(Market.CUT * 100 + 0.5)
    if e and type(e.p) == "number" and type(e.t) == "number" then
        local supply = {}
        if type(e.a) == "number" and e.a > 0 then supply[#supply + 1] = e.a .. (e.a == 1 and " auction" or " auctions") end
        if type(e.n) == "number" and e.n > 0 then supply[#supply + 1] = e.n .. " units" end
        out[#out + 1] = { label = "Lowest now", text = HEX.white .. Money(e.p) .. "|r" .. HEX.muted .. " each|r", tooltip = TermTip("lowestNow") }
        out[#out + 1] = { label = "", text = HEX.muted .. Market.LookWord(id, e.t) .. (#supply > 0 and ("  ·  " .. table.concat(supply, ", ")) or "") .. "|r" }
    else
        out[#out + 1] = { label = "Lowest now", text = ns.UnknownText("?") .. HEX.muted .. "  (never seen on the Auction House)|r", tooltip = TermTip("lowestNow") }
    end
    local u, ut, st = Market.UsualPrice(id)
    if u then
        out[#out + 1] = { label = "Usual", text = HEX.white .. Money(math.floor(u + 0.5)) .. "|r" .. HEX.muted .. " each|r", tooltip = TermTip("usual") }
        out[#out + 1] = { label = "", text = HEX.muted .. ((st and st.few and st.looks) and ("usual from " .. st.looks .. (st.looks == 1 and " look" or " looks"))
            or ((st and st.looks or 0) .. " looks over 14 days")) .. (ut and (", last " .. DayShape(ut)) or "") .. "|r" }
    else
        out[#out + 1] = { label = "Usual", text = ns.UnknownText("?") .. HEX.muted .. "  ("
            .. (ut and ("last seen " .. DayShape(ut) .. ": older than 14 days") or "not enough looks yet") .. ")|r", tooltip = TermTip("usual") }
    end
    if e and type(e.p) == "number" then
        out[#out + 1] = { label = "You get", text = HEX.white .. Money(Market.NetTotal(e.p)) .. "|r" .. HEX.muted .. " each at lowest now|r", tooltip = TermTip("cut") }
        out[#out + 1] = { label = "", text = HEX.muted .. "after the " .. cut .. "% Auction House cut|r" }
    end
    local dep = ns.AuctionDesk and ns.AuctionDesk.Deposit and ns.AuctionDesk.Deposit(id, 1)
    if dep then
        local _, learned = ns.AuctionDesk.DepositRate()
        out[#out + 1] = { label = "Deposit", text = HEX.white .. Money(dep) .. "|r" .. HEX.muted .. " each|r", tooltip = TermTip("deposit") }
        out[#out + 1] = { label = "", text = HEX.muted .. "kept if it doesn't sell  ·  " .. ((learned or 0) > 0 and "from your posts" or "a guess: none of your posts read yet") .. "|r" }
    else
        out[#out + 1] = { label = "Deposit", text = ns.UnknownText("?") .. HEX.muted .. "  (no vendor price to base it on)|r", tooltip = TermTip("deposit") }
    end
    out[#out + 1] = { label = "", text = HEX.muted .. "Under the lowest by a copper sells first.|r" }
    out[#out + 1] = { label = "", text = HEX.muted .. "Far under the usual price gives gold away.|r" }
    return out
end
UI.WhyRows = WhyRows

local function BuildSell(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.card = Style.Card(v, "Your bags")
    v.card:SetPoint("TOPLEFT")
    v.card:SetPoint("BOTTOMLEFT")
    v.card:SetWidth(470)
    v.list = Style.List(v.card.content, { colWidths = { 110, 90, 90 }, search = true, hint = "Search your bags...", onClick = function(item)
        if item.back then
            state.sellFrom = nil
            if ns.ProfessionsUI and ns.ProfessionsUI.OpenProfitBags then ns.ProfessionsUI.OpenProfitBags(item.back) end
            return
        end
        if not item.id then return end
        -- One search per click on an open Auction House; the item's price
        -- story shows in the right card.
        state.sellPick = item.id
        ShowOnAH(item.id)
        UI.Refresh()
    end, menu = function(item) return item.id and Market.Junk and Market.Junk.ItemMenu(item.id) or nil end })

    -- Built on the first refresh of Sell, not at login: a login makes no
    -- new strings for a card nobody opened (frame_warmup_strings caps).
    function v:BuildWhy()
        if self.why then return end
        local v = self
        v.why = Style.Card(v, "Why this price?")
        v.why:SetPoint("TOPLEFT", v.card, "TOPRIGHT", 10, 0)
        v.why:SetPoint("BOTTOMRIGHT")
        local whyHolder = CreateFrame("Frame", nil, v.why.content)
        whyHolder:SetPoint("TOPLEFT")
        whyHolder:SetPoint("BOTTOMRIGHT", 0, 52)
        v.whyList = Style.List(whyHolder, { labelWidth = 74 })
        v.again = Style.Button(v.why.content, "Search again", 100, function()
            if state.sellPick then ShowOnAH(state.sellPick) end
        end, "One search for this item on the open Auction House.", { title = "Search again", kind = "send" })
        v.again:SetPoint("BOTTOMLEFT", 4, 26)
        v.prices = Style.Button(v.why.content, "Prices", 70, function()
            if state.sellPick then OpenPrices(state.sellPick) end
        end, "Its prices and graph.", { title = "Prices" })
        v.prices:SetPoint("LEFT", v.again, "RIGHT", 6, 0)
        v.postNote = Style.Text(v.why.content, "GameFontDisableSmall")
        v.postNote:SetPoint("BOTTOMLEFT", 4, 6)
        v.postNote:SetPoint("RIGHT", -4, 0)
        v.postNote:SetText("You post with the game's own Create Auction. Nothing is posted for you.")
    end

    function v:Footer()
        return "AH = the lowest price at your last look, after the " .. math.floor(Market.CUT * 100)
            .. "% cut; with your sell rate known, the unsold share at the vendor price and the deposit count too. "
            .. "Click an item: why its price is what it is (and one search on an open Auction House)."
    end

    function v:Refresh()
        local list = Market.SellList()
        local rows, totalAH, totalVendor, unseen, old = {}, 0, 0, 0, 0
        local current
        for _, e in ipairs(list) do
            if e.verdict ~= current then
                current = e.verdict
                local titles = { ah = "Sell on the Auction House", unseen = "Not seen on the Auction House: look it up there",
                    vendor = "Sell to a vendor", keep = "No vendor or auction value" }
                rows[#rows + 1] = { header = true, text = titles[e.verdict], sortId = "sell", cols = { "Where", "Vendor", "AH after cut" } }
            end
            if e.verdict == "ah" then
                totalAH = totalAH + (e.expected or e.net or 0) * e.n
                if e.stale then old = old + 1 end
            end
            if e.verdict == "vendor" then totalVendor = totalVendor + (e.vendor or 0) * e.n end
            if e.verdict == "unseen" then unseen = unseen + 1 end
            local _, icon = Market.ItemInfo(e.id)
            rows[#rows + 1] = {
                id = e.id, icon = icon, link = e.link,
                text = Market.ItemText(e.id) .. HEX.muted .. "  x" .. e.n .. "|r" .. (e.bound and "" or Market.MoveTag(e.id))
                    -- An old price (or one of unknown age) is not today's market: said on the row.
                    .. ((e.verdict == "ah" and e.stale) and (HEX.gold .. "  · old price: look again|r") or ""),
                cols = { Verdict(e.verdict),
                    e.vendor and e.vendor > 0 and Money(e.vendor * e.n) or (HEX.dim .. "-|r"),
                    -- The number the verdict and the total use: expected with your sell rate, else if it sells.
                    (e.expected or e.net) and Money((e.expected or e.net) * e.n) or (HEX.dim .. "-|r") },
                tooltip = function(owner)
                    local lines = { Market.ItemText(e.id) .. "  x" .. e.n }
                    if e.p then
                        lines[#lines + 1] = string.format("AH: %s each (%s%s%s), %s after the cut", Money(e.p),
                            e.over and "usual price: the lowest now is overpriced, " or "",
                            e.src == "auctionator" and "Auctionator, " or "", Prices.Age(e.t, e.src), Money(e.net))
                        -- Under a whole stack the price to type is the stack's, floored so it
                        -- stays under (a per-unit 4.9c shown as "5c" x 20 is over 99c).
                        local post, _, _, _, stack, vendorPays = Market.PostPrice(e.id)
                        if post and stack and stack > 1 then
                            lines[#lines + 1] = string.format("Post at %s for each %d (%s for all %d)", Money(math.floor(post * stack + 1e-6)),
                                stack, Money(math.floor(post * e.n + 1e-6)), e.n)
                        elseif post then
                            lines[#lines + 1] = string.format("Post at %s each (%s for all %d)", Money(post), Money(post * e.n), e.n)
                        end
                        if vendorPays then
                            lines[#lines + 1] = "A vendor pays more than that post nets: sell to a vendor."
                        end
                    else
                        lines[#lines + 1] = "Not seen on the Auction House yet."
                    end
                    lines[#lines + 1] = "Vendor: " .. ((e.vendor and e.vendor > 0) and (Money(e.vendor) .. " each") or "no")
                    local rate = Market.SellRateText(e.sales)
                    if rate then
                        lines[#lines + 1] = (e.hard and HEX.bad or "") .. "You: " .. rate .. (e.hard and " — hard to sell|r" or "")
                        if e.expected and e.net and e.expected ~= e.net then
                            lines[#lines + 1] = string.format("Counted at %s each: %s each if it sells, %d%% sell rate, the unsold "
                                .. "share at the vendor price less %s deposit (%s for all %d if every one sells).", Money(e.expected),
                                Money(e.net), Market.RatePct(e.rate) or 0, Money(e.deposit or 0), Money(e.net * e.n), e.n)
                        end
                    end
                    if e.bound then lines[#lines + 1] = HEX.bad .. "Bound to you: no auction for these.|r" end
                    ns.Tooltip.Text(owner, lines)
                end,
            }
        end
        if #rows == 0 then rows[1] = { text = HEX.muted .. "Your bags are empty (or could not be read).|r" } end
        -- Come from the craft tracker: a notice naming it, and the way back.
        local from = state.sellFrom
        if from then
            table.insert(rows, 1, { back = from.r or true, text = "You just made " .. from.n .. " " .. Market.ItemText(from.id)
                .. HEX.muted .. ". From the craft tracker.  |r" .. HEX.accent .. "< Back to Profit|r",
                tooltip = function(o) ns.Tooltip.Text(o, { "Back to Profit", "Professions, Profit, with In my bags on." }) end })
        end
        self.list:SetItems(rows)
        -- The picked item: the one you came with, else the first for the AH.
        local pick = state.sellPick
        if not pick then
            for _, e in ipairs(list) do if e.verdict == "ah" then pick = e.id break end end
        end
        state.sellPick = pick
        self:BuildWhy()
        self.why.title:SetText(pick and ("Why this price?  " .. Market.ItemText(pick)) or "Why this price?")
        self.whyList:SetItems(WhyRows(pick))
        local open = ns.AHHelper and ns.AHHelper.IsOpen and ns.AHHelper.IsOpen()
        self.again:SetEnabled((pick and open) and true or false, not pick and "Pick an item first." or "Open the Auction House first: one search per press.")
        self.prices:SetEnabled((pick and Prices.Entry(pick)) and true or false, "Not seen on the Auction House yet.")
        self.card.sub:SetText(string.format("Auction House about %s after the cut%s  ·  vendor %s  ·  %s not seen on the AH",
            Money(totalAH), old > 0 and string.format(" (%d from old prices)", old) or "", Money(totalVendor), ns.Plural(unseen, "item")))
    end
    return v
end

---------------------------------------------------------------------------
-- Sell junk: Sold (what it sold this session) | Always sell | Never sell.
-- Sales live until logout (Market.Junk.session); the lists are the
-- account's per-item marks. Rows are built when drawn (Data.List), so the
-- lists stay cheap at their full size (1000 sales, any number of marks).
---------------------------------------------------------------------------
local Junk = Market.Junk
local S = ns.Secret

local function IdOfLink(link) return tonumber(tostring(link or ""):match("item:(%d+)")) end
-- "[Name]" of an item link as plain coloured text (the row's own colour code kept).
local function LinkText(link)
    if type(link) ~= "string" then return nil end
    -- A link without its name (a cold item cache): the name the game has for its id.
    return (link:gsub("|H.-|h%[(.-)%]|h", function(n) return n ~= "" and n or (ns.LinkItemName(link) or ns.UnknownText("?")) end))
end

local SOLD_COLUMNS = { name = "Item", "Coins", "Count", "Sold at" }

-- The item menu (Always sell / Never sell / Clear) with the page redrawn
-- right after a pick (a data change alone redraws within a second).
local function JunkMenu(id)
    local m = id and Junk.ItemMenu(id)
    if not m then return nil end
    for _, it in ipairs(m.items) do
        local pick = it.pick
        if pick then it.pick = function() pick() UI.Refresh() end end
    end
    return m
end

-- An item's icon in one game call (a row of a 1000-row list is built when
-- drawn, searched or sorted: it must stay cheap).
local function ItemIcon(id)
    local fn = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
    local icon = type(fn) == "function" and S.Call(fn, id) or nil
    return icon or 134400
end
UI.ItemIcon = ItemIcon

-- Newest first by e.at (unknown last), without a Lua comparator: whole-number
-- keys (time x 2^20 + place) sort as numbers.
local function NewestFirst(list)
    local keys, byKey, SPAN = {}, {}, 1048576
    for i, e in ipairs(list) do
        local k = (4e9 - (e.at or 0)) * SPAN + i
        keys[i], byKey[k] = k, e
    end
    table.sort(keys)
    for i, k in ipairs(keys) do list[i] = byKey[k] end
    return list
end
UI.NewestFirst = NewestFirst

-- The rows themselves, kept between rebuilds: per sale (weak keys) and per
-- item on each list.
local soldRows = setmetatable({}, { __mode = "k" })
local markRows = { always = {}, never = {} }

-- A sale never changes once made, so its row is formatted once and kept
-- with it (weak keys: gone with the session list): sorting, searching or a
-- new sale then rebuilds 1000 rows from what was formatted, and new sales
-- are formatted in the background (FormatSoon below) before anyone looks.
local soldFormatted = setmetatable({}, { __mode = "k" })

-- One sale: amounts in coins (ns.WithCoins), the item's own tooltip on hover.
local function SoldRow(e)
    local f = soldFormatted[e]
    if f then return f end
    f = ns.WithCoins(function()
        local id = Junk.SaleId and Junk.SaleId(e) or IdOfLink(e.link)
        local coins, when = ns.Money(e.copper), date("%H:%M", e.at)
        local text = LinkText(e.link) or (id and Market.ItemText(id)) or ns.UnknownText("?")
        return {
            icon = id and ItemIcon(id) or nil, link = e.link, text = text,
            cols = { coins, tostring(e.n), HEX.muted .. when .. "|r" },
            sort = { e.copper, e.n, e.at },
            -- What a search reads, without colour codes (one string per sale).
            search = (text .. " " .. when):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""),
            tooltip = function(owner)
                local extra = { { string.format("Sell junk sold %d for %s at %s.", e.n, ns.Money(e.copper), when), "gold" },
                    { Junk.BUYBACK_SHORT .. ".", "muted" },
                    { "Right-click: Always sell, Never sell or Clear.", "muted" } }
                if type(e.link) == "string" then ns.Tooltip.Item(owner, e.link, extra)
                else ns.Tooltip.Text(owner, { "?", extra[1][1] }) end
            end,
        }
    end)
    soldFormatted[e] = f
    return f
end
UI.SoldRow = SoldRow

local function BuildJunkSold(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.card = Style.Card(v, "Sold by Sell junk")
    v.card:SetAllPoints()
    v.list = Style.List(v.card.content, { colWidths = { 96, 46, 60 }, columns = SOLD_COLUMNS, search = true,
        hint = "Search what sold...", menu = function(item) return JunkMenu(item.id) end })

    function v:Footer()
        return "Sell junk: " .. Junk.StatusText() .. "  ·  Right-click a row: Always sell, Never sell or Clear. "
            .. "The list is gone after logout or /reload."
    end

    function v:Refresh()
        local data = ns.Data.List(self.list, {
            name = "market:junksold", sources = { "junk" }, row = SoldRow,
            empty = "Nothing sold by Sell junk this session.",
            build = function(_, raw)
                local s, units, copper = Junk.session, 0, 0
                for i = #s, 1, -1 do
                    local e = s[i]
                    units, copper = units + (e.n or 0), copper + (e.copper or 0)
                    -- One row per sale for the session: a new sale adds one, the
                    -- rest come back as they were (built, searched, sorted).
                    local r = soldRows[e]
                    if not r then
                        r = ns.Data.Row(SoldRow, e, { key = e, id = Junk.SaleId and Junk.SaleId(e) or IdOfLink(e.link) })
                        soldRows[e] = r
                    end
                    raw(r)
                end
                return { sales = #s, units = units, copper = copper }
            end,
        })
        self.card.sub:SetText((data.sales > 0 and ns.WithCoins(function()
                return string.format("%d item%s for %s  ·  ", data.units, data.units == 1 and "" or "s", ns.Money(data.copper))
            end) or "") .. Junk.BUYBACK_SHORT)
    end
    return v
end

-- The item on the cursor (picked up from the bags), or nil.
local function CursorItem()
    if type(GetCursorInfo) ~= "function" then return nil end
    local kind, id, link = S.CallMulti(3, GetCursorInfo)
    if kind ~= "item" then return nil end
    return tonumber(id) or IdOfLink(link)
end

-- Where the item on the cursor was picked up: "bag" (its bag slot is locked
-- while it is held), "equipped" (its equipment slot is), else nil (the game
-- does not say: the bank, mail, a merchant...).
local function CursorSource(id)
    if not id then return nil end
    for slot = 0, 19 do
        local locked = type(IsInventoryItemLocked) == "function" and S.Call(IsInventoryItemLocked, slot)
        if locked == true and type(GetInventoryItemID) == "function" and S.Call(GetInventoryItemID, "player", slot) == id then
            return "equipped"
        end
    end
    local info = C_Container and C_Container.GetContainerItemInfo
    local found
    ns.Utils.EachBagSlot(function(bag, slot, link)
        if found or IdOfLink(link) ~= id then return end
        local locked
        if type(info) == "function" then
            local t = S.Value(S.Call(info, bag, slot))
            locked = type(t) == "table" and S.Value(t.isLocked) or nil
        elseif type(GetContainerItemInfo) == "function" then
            locked = S.Value(select(3, S.CallMulti(3, GetContainerItemInfo, bag, slot)))
        end
        if locked == true then found = "bag" end
    end)
    return found
end

local MARK_FOOT = {
    always = "Sell junk sells these at a vendor even when the prices say keep. " .. Junk.HAND_WHY
        .. " Never worn, set, refundable, quest, bound or unknown-quality items.",
    never = "Sell junk never sells these, whatever they are worth.",
}

-- An item on a list: its link, icon and name, formatted once per item (a
-- name the game has not loaded yet is asked for and formatted again later).
local markFormatted = {}

local function MarkItem(id)
    local f = markFormatted[id]
    if f then return f end
    -- One game call: the link carries the name in its quality colour.
    local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local link
    if type(info) == "function" then link = select(2, S.CallMulti(2, info, id)) end
    if type(link) ~= "string" then
        if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
        return { icon = ItemIcon(id), text = HEX.muted .. "item " .. id .. " (not loaded yet)|r", search = "item " .. id }
    end
    local text = LinkText(link)
    f = { link = link, icon = ItemIcon(id), text = text,
        search = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. " " .. id }
    markFormatted[id] = f
    return f
end

local function MarkRow(e)
    local id, which = e.id, e.which
    local f = MarkItem(id)
    return {
        icon = f.icon, link = f.link, search = f.search, loaded = f.link ~= nil,
        text = which == "always" and (f.text .. HEX.muted .. " · " .. Junk.HAND_ROW .. "|r") or f.text,
        cols = { e.at and date("%Y-%m-%d", e.at) or ns.UNKNOWN },
        sort = { e.at },
        tooltip = function(owner)
            local extra = { { Junk.MARK_LABEL[which] .. (e.at and (" since " .. date("%Y-%m-%d %H:%M", e.at)) or
                " (added before dates were kept)"), "gold" } }
            if which == "always" then extra[#extra + 1] = { Junk.HAND_WHY, "bad" } end
            extra[#extra + 1] = { "Click: take it off this list. Right-click: move it or clear it.", "muted" }
            ns.Tooltip.Item(owner, f.link or ("item:" .. id), extra)
        end,
    }
end

-- Sales and marked items formatted in the background, a few ms a frame,
-- after each change (and in the warm-up after login).
local function FormatAll()
    local n = 0
    for _, e in ipairs(Junk.session) do
        if not soldFormatted[e] then
            SoldRow(e)
            n = n + 1
            if n % 32 == 0 then ns.Data.Step() end
        end
        if not soldRows[e] then
            soldRows[e] = ns.Data.Row(SoldRow, e, { key = e, id = Junk.SaleId and Junk.SaleId(e) or IdOfLink(e.link) })
        end
    end
    for id in pairs(type(ns.DB().sellJunkMarks) == "table" and ns.DB().sellJunkMarks or {}) do
        if type(id) == "number" and not markFormatted[id] then
            MarkItem(id)
            n = n + 1
            if n % 32 == 0 then ns.Data.Step() end
        end
    end
    -- The list rows too: opening Always sell / Never sell the first time then
    -- reuses them (as every later open does) instead of making 1000 at once.
    for _, which in ipairs({ "always", "never" }) do
        local rows = markRows[which]
        for _, e in ipairs(Junk.MarkList(which)) do
            local r = rows[e.id]
            if not r or r.at ~= e.at then
                e.which = which
                rows[e.id] = ns.Data.Row(MarkRow, e, { id = e.id, at = e.at })
                n = n + 1
                if n % 64 == 0 then ns.Data.Step() end
            end
        end
    end
    if Junk.WarmNames then Junk.WarmNames() end
end
UI.FormatJunkRows = FormatAll
ns.Data.Watch("junk", function() ns.Data.Background("junk:rows", FormatAll) end)
UI.MarkRow = MarkRow

local function BuildJunkMarks(parent, which)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.which = which
    v.card = Style.Card(v, Junk.MARK_LABEL[which])
    v.card:SetAllPoints()
    local content = v.card.content

    local function Say(text, tone)
        v.status:SetText(text and ((tone and Style.ToneHex(tone) or "") .. text .. (tone and "|r" or "")) or "")
    end
    v.Say = Say

    local function Added(ok, line)
        if ok then
            v.input:SetText("")
            v.input:ClearFocus()
            UI.Refresh()
        end
        Say(line, ok and "good" or "bad")
    end

    -- Dropped from the bags (on the box or the list): onto this list. Only an
    -- item picked up from the bags: one taken off your character (a weapon
    -- swap let go off target) or from where the game does not say is not
    -- added. The item stays on the cursor (never cleared or placed here).
    function v:AddFromCursor()
        local id = CursorItem()
        if not id then return false end
        local from = CursorSource(id)
        if from ~= "bag" then
            Say(from == "equipped" and "Not added: you wear that item. Take it off into your bags first."
                or "Not added: the game does not say where that item came from. Drop it from your bags.", "bad")
            return false
        end
        local mark, at = Junk.Mark(id)
        local ok, line = Junk.AddItem(which, id)
        if ok and Junk.Mark(id) == which and mark ~= which then
            self.undo = { id = id, mark = mark, at = at, added = which }
            self.undoButton:Show()
        end
        Added(ok, line)
        return ok
    end

    function v:AddTyped()
        local id = IdOfLink(self.input:GetText())
        local mark, at
        if id then mark, at = Junk.Mark(id) end
        local ok, line = Junk.AddFromText(which, self.input:GetText())
        if ok and id and Junk.Mark(id) == which and mark ~= which then
            self.undo = { id = id, mark = mark, at = at, added = which }
            self.undoButton:Show()
        end
        Added(ok, line)
    end

    -- One click on a row: off the list, with Undo for the slip of a finger.
    function v:Remove(id)
        local mark, at = Junk.Mark(id)
        if mark ~= which then return end
        Junk.SetMark(id, nil)
        self.undo = { id = id, mark = mark, at = at }
        self.undoButton:Show()
        UI.Refresh()
        Say("Took " .. Market.ItemText(id) .. " off " .. Junk.MARK_LABEL[which] .. ".", "muted")
    end

    -- Undoes the last add or removal here, only while the item is still
    -- where that left it (moved to the other list since: it stays there).
    function v:Undo()
        local u = self.undo
        if not u then return end
        self.undo = nil
        self.undoButton:Hide()
        local now = Junk.Mark(u.id)
        if now ~= u.added then
            Say("Not undone: " .. Market.ItemText(u.id) .. " is " .. (now and ("on " .. Junk.MARK_LABEL[now]) or "on no list")
                .. " now.", "bad")
            return
        end
        -- Back as it was, with its own date (none when it had none).
        Junk.SetMark(u.id, u.mark, u.at, u.at == nil)
        UI.Refresh()
        if u.added then
            Say("Took " .. Market.ItemText(u.id) .. " off " .. Junk.MARK_LABEL[u.added]
                .. (u.mark and (" (back on " .. Junk.MARK_LABEL[u.mark] .. ")") or "") .. ".", "muted")
        else
            Say("Put " .. Market.ItemText(u.id) .. " back on " .. Junk.MARK_LABEL[u.mark] .. ".", "good")
        end
    end

    local bar = CreateFrame("Frame", nil, content)
    bar:SetPoint("TOPLEFT", 4, -4)
    bar:SetPoint("TOPRIGHT", -4, -4)
    bar:SetHeight(24)
    v.drop = Style.Button(bar, "+", 24, function() v:AddFromCursor() end,
        "Drag an item from your bags onto this box (or anywhere on the list) to add it to "
            .. Junk.MARK_LABEL[which] .. ".", { height = 24, title = "Drop an item" })
    v.drop:SetPoint("LEFT", 0, 0)
    v.drop:SetScript("OnReceiveDrag", function() v:AddFromCursor() end)
    v.undoButton = Style.Button(bar, "Undo", 60, function() v:Undo() end, "Undoes the last add or removal on this list.", { height = 22 })
    v.undoButton:SetPoint("RIGHT", 0, 0)
    v.undoButton:Hide()
    v.add = Style.Button(bar, "Add", 60, function() v:AddTyped() end,
        "Adds the item in the box: a link (Shift-click an item), an ID, or the item's whole name.",
        { kind = "primary", height = 22 })
    v.add:SetPoint("RIGHT", v.undoButton, "LEFT", -6, 0)
    v.input = Style.SearchBox(bar, function(text) v:Suggest(text) end, "Add: Shift-click an item, or type its name or ID")
    v.input:SetPoint("LEFT", v.drop, "RIGHT", 6, 0)
    v.input:SetPoint("RIGHT", v.add, "LEFT", -6, 0)
    v.input:SetScript("OnEnterPressed", function() v:AddTyped() end)
    v.status = Style.Text(content, "GameFontDisableSmall")
    v.status:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 2, -4)
    v.status:SetPoint("RIGHT", content, "RIGHT", -6, 0)
    v.status:SetJustifyH("LEFT")
    v.status:SetHeight(14)
    local holder = CreateFrame("Frame", nil, content)
    holder:SetPoint("TOPLEFT", 0, -50)
    holder:SetPoint("BOTTOMRIGHT", 0, 0)
    v.list = Style.List(holder, { colWidths = { 96 }, columns = { name = "Item", "Added" }, search = true,
        hint = "Search " .. Junk.MARK_LABEL[which] .. "...",
        onClick = function(item, button) if item.id and button ~= "RightButton" then v:Remove(item.id) end end,
        menu = function(item) return JunkMenu(item.id) end,
        onDrop = function() v:AddFromCursor() end })

    -- What the typed text finds: one item ready to add, or names to choose from.
    function v:Suggest(text)
        text = text or ""
        if text:gsub("%s", "") == "" then Say(nil) return end
        local id = IdOfLink(text)
        if id then Say("Ready: " .. Market.ItemText(id) .. ". Enter or Add.", "good") return end
        local list, more = Junk.Suggest(text, 5)
        if #list == 0 then Say(#text >= 2 and "No item with that in its name (only items the game has loaded or "
            .. ns.NAME .. " has seen)." or nil, "muted") return end
        local names = {}
        for i, s in ipairs(list) do names[i] = s.name end
        Say("Matches: " .. table.concat(names, ", ") .. (more and ", ..." or "") .. ". Type the whole name, an ID or Shift-click it.", "muted")
    end

    function v:Footer()
        return MARK_FOOT[which] .. " Account-wide."
    end

    function v:Refresh()
        -- soon: a change of the list (an add by name, a removal) rebuilds it in background
        -- steps, the rows shown stay meanwhile: the walk and sort of a thousand marks were most
        -- of the click's frame.
        local data = ns.Data.List(self.list, {
            name = "market:junk" .. which, sources = { "junk" }, row = MarkRow, soon = true,
            empty = which == "always"
                and "Nothing on Always sell. Drop an item here, Shift-click one into the box, or right-click it on Sold or Sell."
                or "Nothing on Never sell. Drop an item here, Shift-click one into the box, or right-click it on Sold or Sell.",
            build = function(_, raw)
                local list = NewestFirst(Junk.MarkList(which))
                -- Rows kept per item while its date stays (and its name was loaded).
                local old, now = markRows[which], {}
                for i, e in ipairs(list) do
                    -- A pause point every 64 (raw rows do not step by themselves).
                    if i % 64 == 0 then ns.Data.Step() end
                    local r = old[e.id]
                    if not r or r.at ~= e.at or r.loaded == false then
                        e.which = which
                        r = ns.Data.Row(MarkRow, e, { id = e.id, at = e.at })
                    end
                    now[e.id] = r
                    raw(r)
                end
                markRows[which] = now
                return { count = #list }
            end,
        })
        self.card.sub:SetText(string.format("%d item%s  ·  %s", data.count, data.count == 1 and "" or "s",
            which == "always" and "sold whatever their kind or quality" or "never sold"))
    end
    return v
end

-- Shift-click on an item puts its link in the box that has the keyboard
-- (after the game's own handler: nothing of the game's is replaced).
-- Tried again at each page open until one of the game's functions is there.
local hookedInsert, hookedUtil = false, false
local function HookLinkInsert()
    if type(hooksecurefunc) ~= "function" then return end
    local function Insert(link) UI.InsertLink(link) end
    if not hookedInsert and type(ChatEdit_InsertLink) == "function" then
        hookedInsert = true
        hooksecurefunc("ChatEdit_InsertLink", Insert)
    end
    if not hookedUtil and type(ChatFrameUtil) == "table" and type(ChatFrameUtil.InsertLink) == "function" then
        hookedUtil = true
        hooksecurefunc(ChatFrameUtil, "InsertLink", Insert)
    end
end
function UI.InsertLink(link)
    if type(link) ~= "string" or not link:find("item:", 1, true) then return false end
    for _, key in ipairs({ "junkalways", "junknever" }) do
        local v = views[key]
        if v and v.input and v:IsVisible() and v.input.HasFocus and v.input:HasFocus() then
            v.input:SetText(link)
            v:Suggest(link)
            return true
        end
    end
    return false
end

---------------------------------------------------------------------------
-- Buy > Deals: one list, the Market's columns (each, usual, under) and the
-- desk's (units under the deal price, their cost, the gain)
---------------------------------------------------------------------------
local DEAL_COLUMNS = { name = "Item", "Gain", "Cost", "Units", "Under", "Usual", "Each" }

local function DealGain(d)
    if d.totalGain then return Signed(d.totalGain) end
    if d.gainIfAll then return HEX.muted .. "if all |r" .. Signed(d.gainIfAll) end
    return HEX.good .. "+" .. Money(d.gain) .. "|r" .. HEX.muted .. " each|r"
end

-- "falling 18% in 14 d": the slide Market.Lag measured, once it is Market.FALL_TAG or more.
-- How much: a share, or "more than half" past 50% (a straight-line slide read
-- as 100% would say "worth nothing", which a few days cannot show).
local function FallWords(fall)
    if fall > 0.5 then return "more than half" end
    return string.format("%d%%", math.floor(fall * 100 + 0.5))
end

-- The row's short form (narrow rows cut a long tag): past half, "falling
-- fast"; the tooltip keeps the full sentence.
local function FallTag(d)
    if not d.fall or d.fall < Market.FALL_TAG then return "" end
    if d.fall > 0.5 then return HEX.gold .. "  · falling fast|r" end
    return HEX.gold .. string.format("  · falling %s in %d d", FallWords(d.fall), Market.USUAL_DAYS) .. "|r"
end
UI.DealFallTag = FallTag
UI.DealFallWords = FallWords

local function DealRow(d)
    local _, icon = Market.ItemInfo(d.id)
    -- A partial ladder: the units and their cost are a floor.
    local floor = d.atLeast and (HEX.muted .. ">= |r") or ""
    local each = d.p or d.s.p
    local usual = math.floor(d.usual + 0.5)
    local under = (each and d.usual > 0) and (each / d.usual - 1) or nil
    return {
        icon = icon,
        text = Market.ItemText(d.id) .. HEX.muted .. "  " .. Supply(d.s.n, d.s.a) .. "  ·  " .. Prices.Age(d.s.t) .. "|r" .. Market.MoveTag(d.id)
            .. FallTag(d),
        cols = { DealGain(d), d.cost and (floor .. Money(d.cost)) or ns.UNKNOWN, d.units and (floor .. tostring(d.units)) or ns.UNKNOWN,
            under and Pct(under) or ns.UNKNOWN, HEX.muted .. Money(usual) .. "|r", HEX.white .. Money(each) .. "|r" },
        sort = { d.totalGain or d.gainIfAll or d.gain, d.cost, d.units, under and -under, usual, each },
        tooltip = function(owner)
            local Desk = ns.AuctionDesk
            local t = ns.Tooltip.Open(owner)
            t:Title(Market.ItemText(d.id))
            t:Pair("Now", Money(each) .. " each")
            t:Pair("Usual", Money(usual) .. " (" .. ns.Plural(d.s.looks or 0, "look") .. ")")
            if d.usualAll and d.usual < d.usualAll then
                t:Line(string.format("Recent days sold lower: %s over %d days, %s lately. The deal counts from the lower price.",
                    Money(math.floor(d.usualAll + 0.5)), Market.USUAL_DAYS, Money(usual)), "muted")
            end
            if d.fall and d.fall >= Market.FALL_TAG then
                t:Line(string.format("The price is falling: %s%s in %d days. It may keep going down after you buy.",
                    d.fall > 0.5 and "" or "about ", FallWords(d.fall), Market.USUAL_DAYS), "gold")
            end
            t:Line(string.format("Each resold at the usual price brings %s after the cut: +%s.", Money(Market.Net(d.usual)), Money(d.gain)))
            if d.units and d.totalGain then
                t:Line(string.format("%s at the deal price cost %s; expected with your sell rate: %s.", ns.Plural(d.units, "unit"), Money(d.cost),
                    Desk and Desk.Signed(d.totalGain) or Money(d.totalGain)))
            elseif d.units then
                t:Line(string.format("%s at the deal price cost %s; if all resold: %s (no sell rate of yours yet).", ns.Plural(d.units, "unit"),
                    Money(d.cost), Desk and Desk.Signed(d.gainIfAll or 0) or Money(d.gainIfAll)))
            else
                t:Line("How many are listed at that price: search it on the Auction House (a full look).", "muted")
            end
            if d.units and d.atLeast then
                t:Line("At least: the last look did not show every auction, so more may be listed at that price.", "muted")
            end
            t:Note("Look " .. Prices.Age(d.s.t) .. ": check it is still there.")
            t:Hint("Click: search it in the open Auction House (one search per click).")
            t:Show()
        end,
    }
end

UI.DealRow = DealRow

local function BuildDeals(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.card = Style.Card(v, "Deals")
    v.card:SetAllPoints()
    v.list = Style.List(v.card.content, { colWidths = { 110, 74, 48, 52, 70, 74 }, columns = DEAL_COLUMNS, search = true,
        time = true, hint = "Search deals...", onClick = function(item)
        if item.id then OpenPrices(item.id) ShowOnAH(item.id) end
    end })

    function v:Footer()
        return string.format("Listed at most %d%% of the usual price (%d+ looks), or of the recent lower price when recent days sold lower. Units and gain: every unit under that price, resold at "
            .. "the usual price after the cut and the deposit. A click searches it at the open Auction House: one search per click.",
            Market.DEAL_FACTOR * 100, Market.DEAL_LOOKS)
    end

    function v:Refresh()
        local Desk = ns.AuctionDesk
        local data = ns.Data.List(self.list, {
            name = "market:deals", sources = { "prices", "economy" }, key = Prices.RealmKey(), maxAge = 60, row = DealRow,
            empty = "No deals at your last looks. The more you browse, the better \"usual\" gets.",
            build = function(add)
                -- The desk's list: the Market's deals with their depth (none that are all yours).
                local deals = Desk and Desk.Deals() or Market.Deals()
                for _, d in ipairs(deals) do add(d, { id = d.id, time = d.s.t }) end
                return { count = #deals }
            end,
        })
        self.card.sub:SetText((data.count == 1 and "1 item under its usual price" or (data.count .. " items under their usual price"))
            .. "  ·  click one for its prices")
    end
    return v
end

---------------------------------------------------------------------------
-- Buy > Bids: auctions whose next bid is under the item's price, soonest to end first
---------------------------------------------------------------------------
-- "by 14:30": the latest the auction can end (its band at your look).
local function EndsBy(ends, now)
    return HEX.white .. "by " .. date(ends - now > 20 * 3600 and "%a %H:%M" or "%H:%M", ends) .. "|r"
end

local function BidRow(d)
    local r, now = d.r, time()
    local _, icon = Market.ItemInfo(d.id)
    local tags = {}
    if r.high then tags[#tags + 1] = HEX.good .. "you are the high bidder|r" end
    if r.bids and not r.high then tags[#tags + 1] = HEX.gold .. "has bids|r" end
    return {
        icon = icon,
        text = Market.ItemText(d.id) .. (r.count > 1 and (HEX.muted .. "  x" .. r.count .. "|r") or "")
            .. (#tags > 0 and ("  " .. table.concat(tags, HEX.muted .. ", |r")) or "")
            .. HEX.muted .. "  ·  seen " .. Prices.Age(d.t) .. "|r",
        cols = { EndsBy(r.ends, now), HEX.white .. Money(r.next) .. "|r", Money(d.price and math.floor(d.price * r.count + 0.5)),
            d.saving and (HEX.good .. "+" .. Money(d.saving) .. HEX.muted .. " (" .. math.floor(d.pct * 100) .. "%)|r") or (HEX.dim .. "?|r") },
        sort = { r.ends, r.next, d.price and d.price * r.count or -1, d.pct or -1 },
        tooltip = function(owner)
            local t = ns.Tooltip.Open(owner)
            t:Title(Market.ItemText(d.id) .. (r.count > 1 and ("  x" .. r.count) or ""))
            t:Pair("Next bid", Money(r.next) .. (r.count > 1 and ("  (" .. Money(math.floor(r.unit + 0.5)) .. " each)") or ""))
            t:Pair("Its buyout", r.buyout and Money(r.buyout) or "none")
            t:Pair("Item price", d.price and (Money(math.floor(d.price + 0.5)) .. " each") or "?")
            if d.usual then t:Pair("Usual", Money(math.floor(d.usual + 0.5)) .. " each") end
            if d.resale then
                t:Pair("Resold", (d.resale >= 0 and "+" or "-") .. Money(math.abs(math.floor(d.resale + 0.5))), d.resale >= 0 and "good" or "bad")
                t:Note("At the usual price after the " .. math.floor(Market.CUT * 100) .. "% cut, less the bid (deposit not counted).")
            end
            local band = Prices.BANDS[d.api] and r.band and Prices.BANDS[d.api][r.band]
            t:Pair("Time left", band and (band[2] .. " at your look, " .. Prices.Age(d.t)) or "unknown")
            t:Note("Others can still outbid you until it ends, and the game raises the next bid each time. "
                .. "The numbers are from your last look: check them in the Auction House before you bid.")
            t:Hint("Click: search it in the open Auction House.")
            t:Show()
        end,
    }
end

local function BuildBids(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.card = Style.Card(v, "Bids under the price")
    v.card:SetAllPoints()
    v.list = Style.List(v.card.content, { colWidths = { 76, 80, 80, 110 }, search = true, time = true, onClick = function(item)
        if item.id then ShowOnAH(item.id) end
    end })

    function v:Footer()
        return "Auctions you saw on the AH whose next bid is under the item's price (lowest buyout, or usual when that is overpriced). "
            .. "\"by\" = the latest it can end. Others can outbid you: check before you bid."
    end

    function v:Refresh()
        -- Rebuilt when a price or bid changes, else once a minute (ended auctions drop off).
        local data = ns.Data.List(self.list, {
            name = "market:bids", sources = { "prices" }, key = Prices.RealmKey(), maxAge = 60, row = BidRow,
            build = function(add, raw)
                local cols = { "Ends", "Next bid", "Price", "Saving" }
                local current, unpriced, n = nil, {}, 0
                local now = time()
                for _, d in ipairs(Market.Bids()) do
                    if not d.saving then
                        unpriced[#unpriced + 1] = d
                    else
                        -- Grouped by the time left from now (the latest it can end), not
                        -- by the band at looks taken hours apart: the list's order.
                        local title = "Time left unknown"
                        if d.r.band then
                            local left = d.r.ends - now
                            title = "Ends within " .. Market.Duration(left)
                            for _, band in ipairs(Prices.BANDS[d.api] or Prices.BANDS.legacy) do
                                if left <= band[1] then title = "Ends within " .. Market.Duration(band[1]) break end
                            end
                        end
                        if title ~= current then
                            current = title
                            raw({ header = true, text = title, sortId = "bids", cols = cols })
                        end
                        add(d, { id = d.id, time = d.t })
                        n = n + 1
                    end
                end
                if #unpriced > 0 then
                    raw({ header = true, text = "No price to compare" .. HEX.muted .. "  (search the item on the AH)|r", sortId = "bids", cols = cols })
                    for _, d in ipairs(unpriced) do add(d, { id = d.id, time = d.t }) end
                end
                if n == 0 and #unpriced == 0 then
                    raw({ text = HEX.muted .. "No bids under the price at your last looks. Search items (or run a full scan) "
                        .. "and auctions you can bid on for less appear here, soonest to end first.|r" })
                end
                return { count = n, unpriced = #unpriced }
            end,
        })
        self.card.sub:SetText(string.format("%s under the price%s  ·  click one to search it in the AH", ns.Plural(data.count, "auction"),
            data.unpriced > 0 and string.format(", %d without a price", data.unpriced) or ""))
    end
    return v
end

---------------------------------------------------------------------------
-- My auctions > By item: how your own auctions ended, worst sellers first
---------------------------------------------------------------------------
local function SellThroughRow(e)
    local s = e.sales
    local icon
    if e.id then icon = select(2, Market.ItemInfo(e.id)) end
    return {
        icon = icon,
        text = (e.id and Market.ItemText(e.id) or (HEX.white .. (e.name or "?") .. "|r"))
            .. (s.listed > 0 and (HEX.muted .. "  ·  " .. s.listed .. " listed now|r") or "")
            .. ((s.overdue or 0) > 0 and (HEX.muted .. "  ·  " .. s.overdue .. " may have ended|r") or ""),
        cols = { (s.rate and ((s.hard and HEX.bad or "") .. Market.RatePct(s.rate) .. "% likely" .. (s.hard and "|r" or ""))
                or (HEX.dim .. "?|r")) .. HEX.muted .. string.format("  %d/%d|r", s.sold, s.ended),
            s.failed > 0 and (HEX.bad .. s.failed .. " unsold|r" .. (s.depositLost > 0 and (HEX.muted .. " -" .. Money(s.depositLost) .. "|r") or ""))
                or (HEX.dim .. "-|r"),
            s.perUnit and Money(math.floor(s.perUnit)) or (HEX.dim .. "-|r") },
        tooltip = function(owner)
            local lines = { e.name or "?", Market.SellRateText(s) or "Nothing ended yet." }
            lines[#lines + 1] = string.format("%d expired, %d cancelled, deposits lost %s", s.expired - s.cancelled, s.cancelled, Money(s.depositLost))
            if s.perUnit then lines[#lines + 1] = "Sold for " .. Money(math.floor(s.perUnit)) .. " each on average (after the cut, your deposit back not counted)." end
            -- With the age: a date without its year reads as this year's.
            if s.lastFailed then lines[#lines + 1] = "Last unsold: " .. date("%b %d %Y", s.lastFailed) .. " (" .. Market.DaysAgo(s.lastFailed) .. ")" end
            if s.last then lines[#lines + 1] = "Last sold: " .. date("%b %d %Y", s.last) .. " (" .. Market.DaysAgo(s.last) .. ")" end
            if (s.overdue or 0) > 0 then
                lines[#lines + 1] = s.overdue .. " may have ended: past their end time, and no auction letter seen for them yet."
            end
            if e.id then
                local value, how, info = Market.SaleValue(e.id)
                lines[#lines + 1] = "Counted at " .. Money(value) .. " each: " .. Market.SaleValueText(how, info)
            end
            ns.Tooltip.Text(owner, lines)
        end,
    }
end

local function BuildSellThrough(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.card = Style.Card(v, "What sells and what does not")
    v.card:SetAllPoints()
    v.list = Style.List(v.card.content, { colWidths = { 110, 110, 90 }, search = true, time = true, onClick = function(item)
        ShowOnAH(item.id)
        if item.id and Prices.Entry(item.id) then OpenPrices(item.id) end
    end })

    function v:Footer()
        return "Every auction you posted (all characters), closed by the auction letters. Under " .. math.floor(Market.HARD_RATE * 100)
            .. "% sold with 2+ failures = hard to sell. Values everywhere use your sell rate once " .. Market.SELL_MIN_ENDED .. " have ended."
    end

    function v:Refresh()
        -- Every auction of every character: kept until the economy data changes.
        local data = ns.Data.List(self.list, {
            name = "market:sellthrough", sources = { "economy" }, row = SellThroughRow,
            empty = "No auctions yet: post something and how it ends shows up here.",
            build = function(add, raw)
                local current
                local d = { sold = 0, failed = 0, lost = 0 }
                -- Grouped, worst first; the list's own order (worst sell rate first) is kept inside a group.
                -- Under SELL_MIN_ENDED ended auctions there is no rate: "too few", never "sells".
                local GROUP_ORDER = { hard = 1, mixed = 2, few = 3, good = 4, open = 5 }
                local list = Market.SellThroughList()
                for i, e in ipairs(list) do
                    local s = e.sales
                    -- The smoothed rate never reaches 1: "sells" is none unsold or a chance the movement calls fast.
                    e.group = s.ended == 0 and "open" or (not s.rate and "few") or (s.hard and "hard")
                        or ((s.unsold == 0 or s.rate >= 0.75) and "good" or "mixed")
                    e.order = i
                end
                table.sort(list, function(a, b)
                    if a.group ~= b.group then return GROUP_ORDER[a.group] < GROUP_ORDER[b.group] end
                    return a.order < b.order
                end)
                for _, e in ipairs(list) do
                    local s = e.sales
                    if e.group ~= current then
                        current = e.group
                        raw({ header = true, text = ({ hard = "Hard to sell", mixed = "Sometimes unsold", good = "Sells",
                            few = "Too few ended to tell", open = "Listed, nothing ended yet" })[e.group],
                            sortId = "sellthrough", cols = { "Sell chance", "Unsold", "Average sale" } })
                    end
                    d.sold, d.failed, d.lost = d.sold + s.sold, d.failed + s.failed, d.lost + s.depositLost
                    local last = math.max(s.last or 0, s.lastFailed or 0)
                    add(e, { id = e.id, time = last > 0 and last or nil })
                end
                return d
            end,
        })
        self.card.sub:SetText(string.format("%d sold  ·  %d unsold  ·  %s in deposits lost",
            data.sold, data.failed, Money(data.lost)))
    end
    return v
end

---------------------------------------------------------------------------
-- Title bar: Full scan, the scan panel, the scan log
---------------------------------------------------------------------------
-- The full scan's state for its button: enabled, why not, label.
local function FullScanState()
    local H = ns.AHHelper
    if not H then return false, "no scan panel on this client", "Full scan" end
    if H.state and H.state.scan then
        if H.state.scan.reading then return false, "the full scan is being read", "Reading the scan..." end
        return true, nil, "Stop the full scan"
    end
    local wait = H.NextFullScan()
    if wait > 0 then
        return false, "the server allows one full scan every 15 minutes", string.format("Full scan in %d:%02d", math.floor(wait / 60), wait % 60)
    end
    if not H.IsOpen() then return false, "open the Auction House first", "Full scan" end
    return true, nil, "Full scan"
end

-- One click = one full scan (or stops the one waiting for its answer): the
-- same call and the same limits as the scan panel's button.
local function FullScanClick()
    local ok, why = FullScanState()
    if not ok then ns.Print((why or "not now") .. ".") return end
    local done, msg = ns.AHHelper.FullScan()
    if not done and msg then ns.Print(msg) end
    UI.Refresh()
end
UI.FullScanClick = FullScanClick

function UI.ScanLogLines()
    local log = db().ahScanLog
    local lines = { ns.TITLE .. ": full scans, newest first" }
    if type(log) ~= "table" or #log == 0 then
        lines[#lines + 1] = "No full scans logged yet."
        return lines
    end
    local H = ns.AHHelper
    for i = #log, math.max(1, #log - 9), -1 do
        local e = log[i]
        local text = H and H.ScanText(e) or tostring(e.result)
        lines[#lines + 1] = date("%b %d %H:%M", e.t) .. "  " .. (e.realm or "?") .. "  "
            .. (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    end
    return lines
end

-- The scan log in the report window (the same lines the command prints).
function UI.ShowScanLog()
    local lines = UI.ScanLogLines()
    if ns.Probe and ns.Probe.ShowText then ns.Probe.ShowText(table.concat(lines, "\n"))
    else for _, l in ipairs(lines) do ns.Print(l) end end
end

local function ScanPanelShown()
    local p = ns.AHHelper and ns.AHHelper.Panel()
    return db().ahHelper and true or false, p ~= nil and p:IsShown()
end

local function ToggleScanPanel()
    local H = ns.AHHelper
    if not H then return end
    db().ahHelper = not db().ahHelper
    if db().ahHelper then
        H.Show()
    else
        local p = H.Panel()
        if p then p:Hide() end
    end
    UI.Refresh()
end
UI.ToggleScanPanel = ToggleScanPanel

local function RefreshHeader()
    if not frame then return end
    local ok, why, label = FullScanState()
    frame.fullScan:SetLabel(label)
    frame.fullScan:SetEnabled(ok, why)
    local on = ScanPanelShown()
    frame.scanPanel:SetLabel("Scan panel: " .. (on and "shown" or "hidden"))
    frame.scanPanel:SetOn(on)
    frame:SetStatus("Auction house: " .. (Prices.RealmKey() or "?"))
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
-- Profit for crafts moved to Professions.
-- bags: with In my bags on ("Worth making?"), as from AH › Today's "Crafts that pay".
-- AH › Sell with one item picked (the craft tracker's "Sell it"): from =
-- { id, n, r } names where you came from, with a way back to Profit.
function UI.OpenSell(id, from)
    state.sellPick = id
    state.sellFrom = from
    return UI.ShowPage("sell")
end

function UI.OpenProfit(bags)
    if bags and ns.ProfessionsUI and ns.ProfessionsUI.OpenProfitBags then return ns.ProfessionsUI.OpenProfitBags() end
    if ns.Nav and ns.Nav.Go and ns.Nav.Go("prof", "profit") then return true end
    if ns.ProfessionsUI and ns.ProfessionsUI.ShowPage then
        ns.ProfessionsUI.ShowPage("profit")
        return true
    end
    ns.Print("crafting for profit is now on the Professions page (Profit).")
    return false
end

local BUILDERS = {
    { key = "deals", build = BuildDeals }, { key = "bids", build = BuildBids }, { key = "sell", build = BuildSell },
    { key = "sellthrough", build = BuildSellThrough }, { key = "prices", build = BuildPrices },
    { key = "junksold", build = BuildJunkSold },
    { key = "junkalways", build = function(body) return BuildJunkMarks(body, "always") end },
    { key = "junknever", build = function(body) return BuildJunkMarks(body, "never") end },
}

local function SelectView(key)
    state.view = key
    UI.Refresh()
end

local function SelectTab(tab)
    if TAB_VIEWS[tab] then SelectView(state[tab .. "View"] or TAB_VIEWS[tab][1].key)
    else SelectView(tab) end
end

local function Build()
    frame = Style.Window(ns.FRAME .. "MarketWindow", "Auction House", nil, nil,
        { nav = "ah", settings = "ah", section = "Trade", hidden = true })
    -- Title bar, right to left: scan log, scan panel, full scan.
    frame.scanLog = frame.header:Add(Style.Button(frame, "Scan log", 76, function() UI.ShowScanLog() end,
        "The last full scans, in the report window. Also " .. ns.Cmd.Text("ah", "log") .. ".", { small = true }))
    frame.scanPanel = frame.header:Add(Style.Button(frame, "Scan panel: shown", 130, function() ToggleScanPanel() end,
        "The panel next to the Auction House: full scan and the one-search-per-click list. Also " .. ns.Cmd.Text("ah", "scan") .. ".",
        { small = true, title = "Scan panel" }))
    if ns.Options and ns.Options.Bind then ns.Options.Bind("ahHelper", "quick", "ah") end
    frame.fullScan = frame.header:Add(Style.Button(frame, "Full scan", 140, function() FullScanClick() end,
        "Every auction at once (one every 15 minutes, at the Auction House): the price ladders the plans work from. One click, one scan.",
        { kind = "send", small = true, title = "Full scan" }))
    -- The wait counts down while the page is open.
    local since = 0
    frame:HookScript("OnUpdate", function(_, elapsed)
        since = since + (elapsed or 0)
        if since >= 1 then since = 0 RefreshHeader() end
    end)

    local tabHolder = CreateFrame("Frame", nil, frame)
    tabHolder:SetPoint("TOPLEFT", PAD, -44)
    tabHolder:SetPoint("TOPRIGHT", -PAD, -44)
    tabHolder:SetHeight(26)
    frame.tabs = Style.Tabs(tabHolder, TABS, SelectTab)
    frame.switches = {}
    for tab, defs in pairs(TAB_VIEWS) do
        local sw = Style.Views(tabHolder, defs, SelectView)
        sw:SetPoint("RIGHT", tabHolder, "RIGHT", 0, 0)
        sw:Hide()
        frame.switches[tab] = sw
    end
    local line = Style.HLine(frame)
    line:SetPoint("TOPLEFT", PAD, -70)
    line:SetPoint("TOPRIGHT", -PAD, -70)
    local body = CreateFrame("Frame", nil, frame)
    body:SetPoint("TOPLEFT", PAD, -80)
    body:SetPoint("BOTTOMRIGHT", -PAD, 34)
    frame.body = body
    frame.footer = Style.Text(frame, "GameFontDisableSmall")
    -- Built after login a view at a time (Data.Step pauses only there; the
    -- page opened meanwhile finishes the rest first, Data.Window).
    local DeskUI = ns.AuctionDeskUI
    if DeskUI and DeskUI.BuildToday then views.today = DeskUI.BuildToday(body, UI) end
    ns.Data.Step()
    if DeskUI and DeskUI.BuildMine then views.mine = DeskUI.BuildMine(body, UI) end
    for _, def in ipairs(BUILDERS) do
        ns.Data.Step(ns.Data.VIEW_MS)
        views[def.key] = def.build(body)
    end
    frame.footer:SetPoint("BOTTOMLEFT", PAD + 2, 12)
    frame.footer:SetPoint("RIGHT", -PAD, 0)
    frame:HookScript("OnShow", function() UI.Refresh() end)
    HookLinkInsert()
end

function UI.Refresh()
    if not frame or not frame:IsShown() then return end
    if not views[state.view] then state.view = views.today and "today" or "prices" end
    local tab = VIEW_TAB[state.view]
    if TAB_VIEWS[tab] then state[tab .. "View"] = state.view end
    RefreshHeader()
    frame.tabs:Select(tab)
    for key, sw in pairs(frame.switches) do
        sw:SetShown(key == tab)
        if key == tab then sw:Select(state.view) end
    end
    for key, v in pairs(views) do v:SetShown(key == state.view) end
    local v = views[state.view]
    v:Refresh()
    frame.footer:SetText(v:Footer() or "")
end

local TAB_ALIAS = { today = "today", buy = "buy", sell = "sell", mine = "mine", ["my auctions"] = "mine", prices = "prices",
    price = "prices", overview = "today", junk = "junk", ["sell junk"] = "junk" }
local MINE_FILTERS = { all = true, listed = true, sold = true, expired = true, cancelled = true }

-- Nav's entry point: tab (today / buy / sell / mine / prices, "ah/" allowed),
-- view (Deals / Bids / Auctions / By item, label or key), arg (an item id to
-- select on Prices, a search text for Prices, or a status for My auctions).
function UI.ShowPage(tab, view, arg)
    if not frame then Build() end
    HookLinkInsert()
    tab = tab and tostring(tab):lower():gsub("^ah/", "") or nil
    tab = tab and TAB_ALIAS[tab] or nil
    local key
    local want = view and tostring(view):lower() or nil
    if tab and TAB_VIEWS[tab] then
        for _, def in ipairs(TAB_VIEWS[tab]) do
            if want and (want == def.key or want == def.label:lower() or (want == "byitem" and def.key == "sellthrough")
                or (want == "auctions" and def.key == "mine")) then key = def.key end
        end
        key = key or state[tab .. "View"]
    elseif tab then
        key = tab
    end
    if key and views[key] then state.view = key end
    if type(arg) == "number" then
        -- One item: nothing may hide it (a search, or a filter it is not in).
        state.selected = arg
        if not Prices.Ladder(arg) then state.priceFilter = "all" end
        if state.search ~= "" then
            state.search = ""
            views.prices.search:SetText("")
        end
    elseif type(arg) == "string" and arg ~= "" then
        local a = arg:lower()
        if state.view == "mine" and MINE_FILTERS[a] then
            state.mineFilter = a
        elseif state.view == "prices" then
            state.search = a
            views.prices.search:SetText(arg)
        end
    end
    frame:Show()
    UI.Refresh()
    return true
end

-- Old view keys of the Market window: prices, sell, crafting, deals, bids,
-- sellthrough. view nil: where you left the page. search: Prices' search.
local OLD_VIEW = { prices = { "prices" }, sell = { "sell" }, deals = { "buy", "deals" }, bids = { "buy", "bids" },
    sellthrough = { "mine", "sellthrough" }, today = { "today" }, buy = { "buy" }, mine = { "mine" }, junk = { "junk", "junksold" } }

function UI.Show(view, search)
    if view == "crafting" then return UI.OpenProfit() end
    local to = view and OLD_VIEW[view]
    if to then return UI.ShowPage(to[1], to[2], search) end
    return UI.ShowPage(nil, nil, search)
end

-- Open, or close when it already shows that view (any view when nil).
function UI.Toggle(view)
    if view == "crafting" then return UI.OpenProfit() end
    local to = view and OLD_VIEW[view]
    local shownView = to and (to[2] or state[to[1] .. "View"] or to[1])
    if frame and frame:IsShown() and (not view or shownView == state.view) then frame:Hide() else UI.Show(view) end
end

function UI.IsShown() return frame ~= nil and frame:IsShown() end
function UI.Frame() return frame end

-- The Home line and the rail tag: what the Today page computes.
function UI.PageStatus()
    local Desk = ns.AuctionDesk
    if not Desk then return nil end
    -- Read every few seconds by the page list: only what is kept (built in
    -- the background when the data moved on), never a walk in that frame.
    local sum = Desk.SummaryKept and Desk.SummaryKept() or Desk.Summary()
    if not sum then return { text = "…" } end
    -- Resets and deals walk every ladder: only what Today or the warm-up
    -- already built, never a build from the rail or Home.
    local opps, deals = ns.Data.Peek("desk:opportunities"), ns.Data.Peek("desk:deals")
    local _, newest = Prices.CountKept()
    local text = string.format("%d listed · %d undercut", sum.listed, sum.undercut)
        .. (opps and (" · " .. ns.Plural(#opps, "reset")) or "")
        .. (deals and (" · " .. ns.Plural(#deals, "deal")) or "")
        .. (newest and (" · look " .. Prices.Age(newest)) or " · no look yet")
    return { text = text, tone = sum.undercut > 0 and "bad" or nil, undercut = sum.undercut }
end

UI.state, UI.views = state, views
-- Redrawn when prices (an AH page), your auctions or your recipes change.
-- Frames, the Prices list and Today's numbers (a plan per ladder) are built
-- after login, before the first open. Bags only matter to the Sell tab.
ns.Data.Window(UI, { "prices", "economy", "skills", "crafts", "bags", "junk" }, {
    shows = function(src)
        if src == "bags" then return state.view == "sell" end
        if src == "junk" then return VIEW_TAB[state.view] == "junk" end
        return true
    end,
    warmSources = { "prices", "economy", "skills", "crafts", "bags" },
    -- Every item's statistics, the desk's plans: the longest warm-up on a big
    -- save, in 1 ms slices (Data.Window).
    warmBudget = 1,
    prebuild = function() if not frame then Build() end end,
    -- A pause point between the pieces: each is its own stretch (one piece's end and the
    -- next one's setup were a single stretch of a few ms on a big save).
    warm = function()
        local Step = ns.Data.Step
        PriceItems()
        Step()
        -- The names the Sell junk lists' add box searches, and their rows.
        if Market.Junk and Market.Junk.NameIndex then Market.Junk.NameIndex() end
        Step()
        FormatAll()
        Step()
        local Desk = ns.AuctionDesk
        if not Desk then return end
        Desk.Summary()
        Step()
        Desk.Opportunities()
        Step()
        Desk.Markets("profit", state.search)
        Step()
        Desk.Deals()
        Step()
        Desk.NotWorthIt()
        Step()
        Desk.DepositRate()
        Step()
        Market.CraftList(ns.Gear.CharKey(), "known")
    end,
})
