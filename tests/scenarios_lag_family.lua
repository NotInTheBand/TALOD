-- The rest of the market-lag family (after Deals, 0.47.0): the yardstick odd
-- looks are marked with (R10: a median of every look ever lagged a market that
-- moved), the desk's relist value, and the price that stands in for an odd
-- last look when a sale is valued. Each now follows the recent days, as Deals.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function setup()
    function GetItemInfo(id)
        return "Item " .. id, nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 10 + (id % 7) * 9, 7, 5, 0
    end
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns
end

-- One item from { daysAgo, price, units } looks (noon of that day, oldest
-- first) and the latest look an hour ago.
local function item(ns, id, looks, latest, latestN)
    local Pr = ns.Prices
    local realm = ns.DB().prices[Pr.RealmKey()] or {}
    ns.DB().prices[Pr.RealmKey()] = realm
    local t = time() - 3600
    local today = Pr.DayKey(t)
    local out = {}
    for _, x in ipairs(looks) do
        out[#out + 1] = { t = Pr.DayNoon(today - x[1]), p = x[2], n = x[3], a = x[3] > 1 and 4 or 1, c = 1 }
    end
    realm[id] = { p = latest, t = t, n = latestN or 6, a = (latestN or 6) > 1 and 4 or 1, c = 1, name = "Item " .. id,
        h = Pr.PackLooks(out) }
end

-- A slide: a look a day for 12 days, 1000 down to 450 (50 units each).
local function slide()
    local out = {}
    for i = 1, 12 do out[i] = { 13 - i, 1000 - (i - 1) * 50, 50 } end
    return out
end

scenarios.lag_family_pooled_base = function()
    local ns = setup()
    local M = ns.Market
    -- Months at 1000 (50 units), then the market settled at 400 for the last
    -- six days with a thinner supply (6 units). The old yardstick, the median
    -- of every look (1000), read each new look as a thin throwaway under half
    -- of it, and the usual price came from the old days only.
    local looks = {}
    for d = 60, 31, -1 do looks[#looks + 1] = { d, 1000, 50 } end
    for d = 6, 1, -1 do looks[#looks + 1] = { d, 400, 6 } end
    item(ns, 601, looks, 400, 6)
    -- Too few recent looks to mark with: every look sets the yardstick, as before.
    local few = {}
    for d = 60, 31, -1 do few[#few + 1] = { d, 1000, 50 } end
    few[#few + 1] = { 2, 400, 6 }
    item(ns, 602, few, 1000, 50)
    ns.Data.Changed("prices")

    local s = M.Stats(601)
    check(s and s.base == 400, "the yardstick is the recent days' level: " .. tostring(s and s.base))
    check(s.usual == 400 and not s.usualStale, "the usual price is the new level, from the recent days: " .. tostring(s.usual))
    check(not s.underNow and s.over == 0, "nothing at the new level is marked")
    for _, pt in ipairs(M.Points(601)) do
        check(not pt.under and not pt.over, "no look marked in the table form either (day " .. pt.t .. ")")
    end
    local _, base = M.MarkOverpriced(M.Points(601))
    check(base == 400, "MarkOverpriced: the same yardstick: " .. tostring(base))

    local s2 = M.Stats(602)
    check(s2 and s2.base == 1000, "one recent look: the yardstick of every look: " .. tostring(s2 and s2.base))
end

scenarios.lag_family_sale_value = function()
    local ns = setup()
    local M = ns.Market
    -- The slide, then a last look of one unit at 5000: an odd look, so the
    -- usual price stands in for it. The 14-day usual (700) is above where the
    -- market is now (~500): the sale is valued at the recent level.
    item(ns, 611, slide(), 5000, 1)
    -- A flat market with an odd last look: the usual price as before.
    local flat = {}
    for i = 1, 12 do flat[i] = { 13 - i, 1000, 50 } end
    item(ns, 612, flat, 5000, 1)
    ns.Data.Changed("prices")

    local s = M.Stats(611)
    check(s and s.overNow, "the last look is odd")
    local lag = M.Lag(611)
    check(lag and lag.recent and lag.recent < s.usual, "recent days sold lower: " .. tostring(lag and lag.recent) .. " vs " .. tostring(s.usual))
    local fair, _, odd = M.FairPrice(611)
    check(odd and fair == lag.recent, "the recent level stands in: " .. tostring(fair))
    local _, how, info = M.SaleValue(611)
    check(info.over and info.p == lag.recent, "SaleValue counts it: " .. tostring(info.p) .. " (" .. tostring(how) .. ")")
    check(math.abs(info.net - M.Net(lag.recent)) < 1e-6, "after the cut")

    local fair2, s2, odd2 = M.FairPrice(612)
    check(odd2 and fair2 == s2.usual and fair2 == 1000, "a flat market: the usual price: " .. tostring(fair2))
end

scenarios.lag_family_desk_relist = function()
    local ns = setup()
    local M, Desk, Pr = ns.Market, ns.AuctionDesk, ns.Prices
    -- The slide (latest 420, not odd) with a ladder to buy and relist under.
    item(ns, 621, slide(), 420, 50)
    local flat = {}
    for i = 1, 12 do flat[i] = { 13 - i, 1000, 50 } end
    item(ns, 622, flat, 600, 50)
    ns.Data.Changed("prices")
    local t = Pr.Entry(621).t
    Pr.RecordLadder(621, { { 420, 5, "Al" }, { 430, 5, "Bo" }, { 900, 5, "Cy" } }, false, t)
    Pr.RecordLadder(622, { { 600, 5, "Al" }, { 610, 5, "Bo" }, { 1200, 5, "Cy" } }, false, Pr.Entry(622).t)
    ns.Data.Changed("prices")
    Desk.Invalidate()

    local s = M.Stats(621)
    local lag = M.Lag(621)
    check(lag and lag.recent and lag.recent < s.usualBefore, "recent days sold lower")
    local plan = Desk.Detail(621)
    check(plan and plan.usual == lag.recent and plan.usualAll == s.usualBefore,
        "the relist is valued at the recent level: " .. tostring(plan and plan.usual) .. " (14 d " .. tostring(plan and plan.usualAll) .. ")")
    check(plan.fall and plan.fall >= M.FALL_TAG, "the plan carries the slide")
    for _, step in ipairs(plan.steps) do
        check(step.value == nil or step.value <= lag.recent, "no step valued above the recent level")
    end
    -- The row says so: the recent price, the 14-day one beside it, and the slide.
    local usualRow
    for _, r in ipairs(ns.AuctionDeskUI.ControlRows(plan)) do if r.label == "Usual" then usualRow = r end end
    check(usualRow and usualRow.text:find("recent", 1, true) and usualRow.text:find("over 14 d", 1, true), "Usual row: " .. tostring(usualRow and usualRow.text))
    check(usualRow.text:find("falling", 1, true) and usualRow.tooltip, "it names the slide and explains it")

    -- The item view's header counts the same recent level (Design LF-1).
    ns.AuctionDeskUI.Show("control", 621)
    for _ = 1, 40 do MOCK.Tick(0.05) end
    local v = ns.MarketUI.views and ns.MarketUI.views.prices
    local sub = v and v.right and v.right.sub and v.right.sub:GetText()
    check(sub and sub:find("recent", 1, true), "header: " .. tostring(sub))

    local plan2 = Desk.Detail(622)
    check(plan2 and plan2.usual == M.Stats(622).usualBefore and plan2.usual == plan2.usualAll, "a flat market: the usual price")
    for _, r in ipairs(ns.AuctionDeskUI.ControlRows(plan2)) do
        if r.label == "Usual" then check(not r.text:find("recent", 1, true) and not r.tooltip, "flat: no recent note") end
    end
end

-- Design LF-3: AH > Prices switches between all items (4 columns) and full looks (3); the 4th title
-- ("Gain") and its cells were left showing over "Top seller". The full-look view now keeps the 4th
-- as a column left out, so the list hides it.
scenarios.lag_family_fewer_columns = function()
    local ns = setup()
    local M, Pr = ns.Market, ns.Prices
    local looks = {}
    for i = 1, 12 do looks[i] = { 13 - i, 1000, 50 } end
    item(ns, 631, looks, 900, 50)
    Pr.RecordLadder(631, { { 900, 5, "Al" }, { 950, 5, "Bo" }, { 1500, 5, "Cy" } }, false, Pr.Entry(631).t)
    ns.Data.Changed("prices")
    local UI = ns.MarketUI
    UI.ShowPage("prices")
    for _ = 1, 40 do MOCK.Tick(0.05) end
    local v = UI.views.prices
    local head = v.list.head
    check(head and head.cols[4] and head.cols[4]:IsShown(), "all items: four titles")
    UI.state.priceFilter = "full"
    UI.Refresh()
    for _ = 1, 40 do MOCK.Tick(0.05) end
    check(not head.cols[4]:IsShown(), "full looks: the fourth title is hidden")
    check(head.cols[3]:IsShown() and head.cols[3]:GetText():find("Top seller", 1, true), "the third reads Top seller")
    for _, r in ipairs(v.list.rows) do
        check(not (r.cols[4] and r.cols[4]:IsShown()), "no row keeps a fourth cell")
    end
end
