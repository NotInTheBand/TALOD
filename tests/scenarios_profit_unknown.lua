-- Profit and AH › Prices: a value nobody knows reads "?" in the unknown tone
-- (never a dim dash, which reads as "none"), in the row cells, the Market
-- columns and the detail pane, in both looks; a real 0% stays 0% and a
-- "free" margin stays "free".
local scenarios, T = ...
local check, boot = T.check, T.boot

local function setup(classic)
    MOCK.skillLines = { { "Professions", true, true }, { "Tailoring", false, nil, 60, 0, 0, 75 } }
    for i = 1, 5 do MOCK.bags[0][i] = MOCK.ItemLink(2589, "Linen Cloth") end
    function GetItemInfo(id)
        if id == 2589 then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
        if id == 2996 then return "Bolt of Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132890, 40, 7, 5, 0 end
    end
    local ns = boot(11509, { db = { classicLook = classic or nil } })
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    ns.Prices.Record(2589, 30, 200, time(), 10, "Linen Cloth")
    ns.Prices.Record(2996, 300, 20, time(), 4, "Bolt of Linen Cloth")
    return ns
end

local function copy(t) local o = {} for k, v in pairs(t) do o[k] = v end return o end

local function unknownCells(classic)
    local ns = setup(classic)
    local look = classic and "classic" or "ledger"
    local P = ns.ProfessionsUI
    local Q = ns.UnknownText("?")
    check(Q:find("?", 1, true) and Q ~= "?", look .. ": the unknown form is a coloured ?")
    P.ShowPage("profit")
    local v = P.views.profit
    local base
    for _, item in ipairs(v.list.all) do if item.pr and item.pr.priced then base = item.pr break end end
    check(base ~= nil, look .. ": a priced recipe to start from")
    if not base then return end

    -- Profit columns: cost, profit and margin unknown.
    P.profit.cols = "profit"
    local pr = copy(base)
    pr.cost, pr.profit, pr.margin, pr.unknown, pr.guessed, pr.priced = nil, nil, nil, nil, nil, false
    local cols = P.ProfitRow(pr).cols
    check(cols[1] == Q and cols[2] == Q and cols[3] == Q, look .. ": unknown cost, profit, margin read ?: "
        .. table.concat(cols, " | "))
    -- The lower bound stays a lower bound, never a plain number.
    pr = copy(base)
    pr.unknown, pr.cost = 2, 150
    local c1 = P.ProfitRow(pr).cols[1]
    check(c1:find(">=", 1, true) and c1:find(ns.Professions.Money(150), 1, true), look .. ": >= lower bound kept: " .. c1)
    -- "free" and a real 0% stay.
    pr = copy(base)
    pr.priced, pr.cost, pr.margin = true, 0, nil
    check(P.MarginText(pr):find("free", 1, true), look .. ": free stays free: " .. P.MarginText(pr))
    pr = copy(base)
    pr.priced, pr.margin = true, 0
    check(P.MarginText(pr):find("0%", 1, true) and not P.MarginText(pr):find("?", 1, true), look .. ": a 0% margin stays 0%: "
        .. P.MarginText(pr))
    check(P.Pct(0):find("0%", 1, true) and not P.Pct(0):find("?", 1, true), look .. ": a 0% trend stays 0%: " .. P.Pct(0))
    check(P.Pct(nil) == Q, look .. ": no trend reads ?: " .. P.Pct(nil))
    check(ns.MarketUI.Pct(nil) == Q, look .. ": AH › Prices shares it: " .. ns.MarketUI.Pct(nil))

    -- Market columns: no value, no listing count, no seen date.
    P.profit.cols = "market"
    pr = copy(base)
    pr.value, pr.seen, pr.priced = nil, nil, false
    cols = P.ProfitRow(pr).cols
    check(cols[1] == Q and cols[2] == Q and cols[3] == Q, look .. ": market cells with nothing known read ?: "
        .. table.concat(cols, " | "))
    P.profit.cols = "profit"

    -- Detail pane: the selected recipe's lines with unknown profit, margin and trend.
    local Market = ns.Market
    local stats = Market.Stats
    Market.Stats = function() return { p = 100, t = nil, trend = nil, n = nil } end
    pr = copy(base)
    pr.profit, pr.margin, pr.unknown = nil, nil, nil
    local rows = P.ProfitDetailRows(pr)
    Market.Stats = stats
    local profitLine, lowest
    for _, r in ipairs(rows) do
        if r.label == "Profit" then profitLine = r end
        if r.label == "Lowest" then lowest = r end
    end
    check(profitLine and profitLine.text:find(Q, 1, true) and not profitLine.text:find("-|r", 1, true),
        look .. ": detail profit and margin read ?: " .. tostring(profitLine and profitLine.text))
    check(lowest and lowest.cols[1] == Q and lowest.text:find(Q, 1, true), look .. ": detail trend and seen read ?")
end
scenarios.profit_unknown_ledger = function() unknownCells(false) end
scenarios.profit_unknown_classic = function() unknownCells(true) end
