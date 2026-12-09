-- Economy 1 (mockups economy-1-brief): the AH helper takes a look read inside
-- the look's 10-minute window (last-seen `l`) and at the open house (the Era
-- neutral one); Deals over a partial ladder read "at least"; an unknown
-- deposit shows ?; the Gold page says its totals are being reworked.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function itemInfo()
    function GetItemInfo(id)
        if id == 2589 then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
    end
end

local function legacyAH(lists)
    function GetNumAuctionItems(kind)
        local l = lists[kind] or {}
        return #l, l.total or #l
    end
    function GetAuctionItemInfo(kind, i)
        local r = (lists[kind] or {})[i]
        if not r then return nil end
        return r[1], 0, r[2], 1, true, 1, "", 10, 1, r[3], 0, false, nil, r[4], nil, r.sold and 1 or 0, r[5]
    end
    function GetAuctionItemTimeLeft() return 3 end
end

local function start()
    itemInfo()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns
end

-- The helper waits for item 2589 from a click at `at`.
local function waitFor(H, at)
    H.state.queue = { { id = 2589, name = "Linen Cloth" } }
    H.state.index = 1
    H.state.results = {}
    H.state.waiting = { id = 2589, at = at, clock = GetTime() }
end

scenarios.econ1_helper_result_inside_look = function()
    local ns = start()
    local P, H = ns.Prices, ns.AHHelper
    local now = time()
    -- A look 5 minutes ago; the click search now reads the item again (same look).
    P.Record(2589, 100, 20, now - 300, 2, "Linen Cloth")
    waitFor(H, now)
    P.Record(2589, 90, 25, now, 3, "Linen Cloth", nil, true)
    H.CheckResult()
    local r = H.state.results[2589]
    check(r and not r.none and r.p == 90, "the search's read counts: " .. tostring(r and (r.none and "none" or r.p)))
    local e = P.Entry(2589)
    check(e.t == now - 300 and e.l == now, "first and last sighting: " .. tostring(e.t) .. " / " .. tostring(e.l))
    -- Saved and loaded again: the store check keeps l (it checks p and t only).
    local saved = TALODDB
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    ns = boot(11509, { db = saved })
    P, H = ns.Prices, ns.AHHelper
    check(P.Entry(2589) and P.Entry(2589).l == now and P.Entry(2589).t == now - 300, "l kept across a load")
    -- A look with one sighting writes no l (it is t).
    P.Record(2589, 80, 10, now + 4000, 1)
    check(P.Entry(2589).l == nil, "a new look: no l")
    -- Nothing read after the click: still none (after the wait).
    waitFor(H, now + 5000)
    MOCK.Tick(30)
    H.CheckResult()
    r = H.state.results[2589]
    check(r and r.none, "no read after the click: none listed")
end

scenarios.econ1_helper_neutral_house = function()
    local ns = start()
    local P, H = ns.Prices, ns.AHHelper
    legacyAH({})
    AuctionFrame = AuctionFrame or CreateFrame("Frame", "AuctionFrame", UIParent)
    MOCK.units.npc = { exists = true, name = "Auctioneer Beardo", faction = "Steamwheedle Cartel" }
    MOCK.FireEvent("AUCTION_HOUSE_SHOW") MOCK.RunTimers()
    check(P.HouseKey():find("%-Neutral$"), "at the neutral house")
    local now = time()
    waitFor(H, now)
    P.Record(2589, 120, 5, now, 1, "Linen Cloth", nil, true)
    H.CheckResult()
    local r = H.state.results[2589]
    check(r and not r.none and r.p == 120, "read at the neutral house counts: " .. tostring(r and (r.none and "none" or r.p)))
    check(P.Entry(2589) == nil, "your faction's prices untouched")
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")
    GetNumAuctionItems, GetAuctionItemInfo, GetAuctionItemTimeLeft = nil, nil, nil
end

scenarios.econ1_deals_at_least = function()
    local ns = start()
    local P, Desk, MUI = ns.Prices, ns.AuctionDesk, ns.MarketUI
    local now = time()
    P.Record(2589, 100, 30, now - 3 * 86400, 3, "Linen Cloth")
    P.Record(2589, 100, 30, now - 2 * 86400, 3)
    P.Record(2589, 100, 30, now - 86400, 3)
    -- Today's look: 10c; its ladder from one page of a search with more pages (partial).
    P.Record(2589, 10, 15, now, 2, "Linen Cloth", nil, true)
    local rows = { { 10, 5, "Al" }, { 20, 10, "Bo" } }
    P.RecordLadder(2589, rows, true, now, true)
    Desk.Invalidate()
    local d = Desk.Deals()[1]
    check(d and d.units == 15 and d.atLeast == true, "partial ladder: at least: " .. tostring(d and d.units) .. " " .. tostring(d and d.atLeast))
    local row = MUI.DealRow(d)
    local cost, units = tostring(row.cols[2]), tostring(row.cols[3])
    check(cost:find(">=", 1, true) and units:find(">=", 1, true), "cells say at least: " .. cost .. " / " .. units)
    -- Design: one deal is "1 item under its usual price".
    MUI.ShowPage("buy", "deals")
    local sub = MUI.views.deals.card.sub:GetText() or ""
    check(sub:find("^1 item under its usual price"), "singular header: " .. sub)
    -- Every auction seen: exact.
    P.RecordLadder(2589, rows, false, now, true)
    Desk.Invalidate()
    d = Desk.Deals()[1]
    check(d and d.units == 15 and not d.atLeast, "whole ladder: exact: " .. tostring(d and d.atLeast))
    check(not tostring(MUI.DealRow(d).cols[3]):find(">=", 1, true), "exact cells")
    -- Whole, but the walk reached the end of the kept tiers with units above them: at least.
    local many = {}
    for i = 1, 31 do many[i] = { i, 1, "S" .. i } end
    P.RecordLadder(2589, many, false, now, true)
    Desk.Invalidate()
    d = Desk.Deals()[1]
    check(d and d.atLeast == true, "units above the kept tiers: at least: " .. tostring(d and d.atLeast))
end

scenarios.econ1_unknown_deposit = function()
    local ns = start()
    local ADUI = ns.AuctionDeskUI
    local link = MOCK.ItemLink(2589, "Linen Cloth")
    for _, status in ipairs({ "expired", "cancelled" }) do
        local row = ADUI.MineRow({ id = 2589, status = status, t = time() - 100, char = ns.Store.Me(),
            a = { name = link, count = 5, buyout = 500 } })
        check(row.cols[3] == ns.UNKNOWN, status .. ", deposit unknown: ? (" .. tostring(row.cols[3]) .. ")")
        row = ADUI.MineRow({ id = 2589, status = status, t = time() - 100, char = ns.Store.Me(),
            a = { name = link, count = 5, buyout = 500, deposit = 12 } })
        check(tostring(row.cols[3]):find("-", 1, true), status .. ", deposit known: lost shown")
    end
end

scenarios.econ1_gold_notice = function()
    local ns = start()
    local UI = ns.EconomyUI
    local W = function() return _G[ns.FRAME .. "EconomyWindow"] end
    for _, tab in ipairs({ "overview", "transactions", "trades" }) do
        UI.ShowPage(tab)
        local n = W().notice
        check(n and n:IsShown(), tab .. ": notice shown")
        check(n.headline:GetText() == "Totals are being reworked.", tab .. ": headline " .. tostring(n and n.headline:GetText()))
        local sub = n.sub:GetText() or ""
        if tab == "transactions" then
            check(sub == "Each line is a real change in your gold; where it came from is " .. ns.NAME .. "'s best guess.", tab .. ": " .. sub)
        else
            check(sub == "Some sums here may be off.", tab .. ": " .. sub)
        end
        check(n.closeButton == nil and #(n.buttons or {}) == 0, tab .. ": cannot be closed")
    end
end

-- Design (0.37.0 sign-off): a row tooltip never cuts its own text. A label +
-- value line too wide for the cap becomes one wrapped line "Label: value";
-- one that fits keeps its two columns.
scenarios.econ1_row_tooltip_pair_never_cut = function()
    local ns = start()
    local Tip = ns.Tooltip
    GameTooltip._width, GameTooltip._height = 300, 100
    MOCK.textWidth = function(fs) return #(fs._text or "") * 8 end
    local row = CreateFrame("Button", nil, UIParent)
    row.tipRow = true
    row:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 200, -500)
    row._width, row._height = 300, 20
    local t = Tip.Open(row)
    t:Title("Linen Cloth")
    t:Pair("Usual", "1s 20c (4 looks over 14 days, the newest an hour ago)")
    t:Pair("Now", "10c each")
    t:Show()
    local l2, r2 = GameTooltipTextLeft2, GameTooltipTextRight2
    local l3, r3 = GameTooltipTextLeft3, GameTooltipTextRight3
    local text = (l2:GetText() or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    check(text == "Usual: 1s 20c (4 looks over 14 days, the newest an hour ago)", "too wide: one line: " .. text)
    check((r2:GetText() or "") == "" and not r2:IsShown(), "its value column is emptied")
    check(l2:GetWidth() == 400, "and it wraps at the cap: " .. tostring(l2:GetWidth()))
    check(l3:GetText() == "Now" and r3:GetText() == "10c each" and r3:IsShown(), "a pair that fits keeps two columns")
    -- Not a row's tooltip: unchanged (no cap there).
    Tip.Hide()
    t = Tip.Open(CreateFrame("Button", nil, UIParent))
    t:Title("Plain"):Pair("Usual", "1s 20c (4 looks over 14 days, the newest an hour ago)"):Show()
    check(GameTooltipTextLeft2:GetText() == "Usual" and GameTooltipTextRight2:GetText():find("4 looks", 1, true), "plain tooltip: two columns")
    MOCK.textWidth = nil
end
