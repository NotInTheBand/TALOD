-- Deals in a sliding market (Auditor finding 2026-11-17). The usual price is a
-- median over 14 days, so while an item slides down it stays above every
-- recent price and Deals listed items that were only following the market.
-- Deals now count from the lower of the usual price and the recent level (the
-- median of the 4 newest day values within 7 days), and a slide of 10% or more
-- over 14 days is named on the row ("falling X% in 14 d") and in its tooltip.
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

-- One item: a look at noon of each day `daysAgo` (newest last) at `prices`,
-- 50 units each, and the latest look an hour ago at `now`.
local function item(ns, id, prices, now, latest)
    local Pr = ns.Prices
    local realm = ns.DB().prices[Pr.RealmKey()] or {}
    ns.DB().prices[Pr.RealmKey()] = realm
    local t = time() - 3600
    local today = Pr.DayKey(t)
    local looks = {}
    for i, p in ipairs(prices) do
        local day = today - (#prices - i + 1)
        looks[#looks + 1] = { t = Pr.DayNoon(day), p = p, n = 50, a = 10, c = 1 }
    end
    realm[id] = { p = latest, t = t, n = 50, a = 10, c = 1, name = "Item " .. id, h = Pr.PackLooks(looks) }
end

local function find(list, id)
    for _, d in ipairs(list) do if d.id == id then return d end end
end

scenarios.deals_lag_falling_market = function()
    local ns = setup()
    local M = ns.Market
    -- Sliding 5% of the start a day for 12 days: 1000 .. 450; now 420. The 14-day
    -- usual (low median of the day lows) is 700, so 420 was a "deal" at 60%;
    -- the recent level is 500 and 420 is 84% of it: following the slide, no deal.
    local slide = {}
    for i = 1, 12 do slide[i] = 1000 - (i - 1) * 50 end
    item(ns, 501, slide, nil, 420)
    -- The same slide and a real drop under it: 300 is 60% of the recent level.
    item(ns, 502, slide, nil, 300)
    -- A flat market with a dip: 600 against 1000 every day, a deal as before.
    local flat = {}
    for i = 1, 12 do flat[i] = 1000 end
    item(ns, 503, flat, nil, 600)
    ns.Data.Changed("prices")

    local s1 = M.Stats(501)
    check(s1 and s1.usualBefore and 420 <= s1.usualBefore * M.DEAL_FACTOR,
        "the 14-day usual alone calls 420 a deal: usual " .. tostring(s1 and s1.usualBefore))
    local lag = M.Lag(501)
    check(lag and lag.recent and lag.recent >= 500 and lag.recent <= 550, "recent level: " .. tostring(lag and lag.recent))
    check(lag.slope and math.abs(lag.slope + 50) < 1e-6, "Theil-Sen slope -50 a day: " .. tostring(lag.slope))
    check(lag.fall >= M.FALL_TAG, "falling share: " .. tostring(lag.fall))

    local deals = M.Deals()
    check(find(deals, 501) == nil, "an item following the slide down is no deal")
    local d2 = find(deals, 502)
    check(d2 ~= nil, "a real drop under the slide is still a deal")
    check(d2 and d2.usual == lag.recent and d2.usualAll == s1.usualBefore,
        "it counts from the recent level: " .. tostring(d2 and d2.usual) .. " vs " .. tostring(lag.recent))
    check(d2 and math.abs(d2.gain - (M.Net(d2.usual) - 300)) < 1e-6, "its gain is resold at the recent level")
    check(d2 and d2.fall >= M.FALL_TAG, "and carries the slide")
    local d3 = find(deals, 503)
    check(d3 and d3.usual == M.Stats(503).usualBefore and d3.fall == 0, "a flat market: the usual price, no slide")

    -- The row names the slide; the flat one does not.
    local UI = ns.MarketUI
    local r2, r3 = UI.DealRow(d2), UI.DealRow(d3)
    -- -50 a day on a usual of 700 is 100% in 14 days: past half the row says "falling fast", never "100%".
    check(r2.text:find("falling fast", 1, true), "the row says falling fast (short form): " .. r2.text)
    check(not r2.text:find("100%", 1, true), "no 100% on the row")
    check(UI.DealFallTag({ fall = 0.18 }):find("falling 18% in 14 d", 1, true), "a share under half: " .. UI.DealFallTag({ fall = 0.18 }))
    check(UI.DealFallTag({ fall = 0.05 }) == "", "under 10%: no tag")
    check(not r3.text:find("falling"), "the flat row does not")
end

scenarios.deals_lag_robust_slope = function()
    local ns = setup()
    local M = ns.Market
    -- Theil-Sen keeps the slope of the many days, not of one odd one.
    local pts = {}
    for d = 1, 10 do pts[d] = { d, 1000 } end
    pts[10][2] = 100
    check(M.TheilSen(pts) == 0, "one odd day leaves a flat slope flat: " .. tostring(M.TheilSen(pts)))
    check(M.TheilSen({ { 1, 10 } }) == nil, "one day: no slope")
    -- A rising market never reads as falling, and its recent level is above the usual.
    local rise = {}
    for i = 1, 12 do rise[i] = 500 + i * 40 end
    item(ns, 601, rise, nil, 400)
    ns.Data.Changed("prices")
    local lag = M.Lag(601)
    check(lag and lag.fall == 0 and lag.slope > 0, "rising: no fall")
    local d = find(M.Deals(), 601)
    check(d and d.usual == M.Stats(601).usualBefore, "rising: the usual price stands")
    -- Too few days: no slope, and the recent level from what there is.
    item(ns, 602, { 1000, 1000 }, nil, 500)
    ns.Data.Changed("prices")
    local l2 = M.Lag(602)
    check(l2 and l2.slope == nil and l2.fall == 0 and l2.recent == 1000, "two days: no slope")
end
