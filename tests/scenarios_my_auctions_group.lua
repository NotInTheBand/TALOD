-- My auctions > Auctions, Group identical (ahMineGroup): one row for the same
-- item, stack, unit price, status and character with "xN"; the time range
-- applied before grouping; mixed unknowns said as "at least" (sold) or "at most" (a loss); group sums
-- equal the card's totals; off, the rows are as before.
local scenarios, T = ...
local check, boot = T.check, T.boot

local LINEN, WOOL = 2589, 2592

local function setup()
    function GetItemInfo(id)
        if id == LINEN then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
        if id == WOOL then return "Wool Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132911, 33, 7, 5, 0 end
    end
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns
end

local function auctions(ns, list)
    local c = ns.Economy.Char()
    c.auctions = list
    ns.Data.Changed("economy")
    ns.Market.InvalidateSales()
    ns.AuctionDesk.Invalidate()
end

-- 225 auctions of one seller: 180 linen x20 at 50c sold (10 recent, 170 older
-- than a week), 30 of them with no letter money; 30 linen x20 expired; 15 wool
-- x5 cancelled, 5 of them with no deposit known.
local function log(now)
    local linen, wool = MOCK.ItemLink(LINEN, "Linen Cloth"), MOCK.ItemLink(WOOL, "Wool Cloth")
    local list = {}
    for i = 1, 180 do
        local recent = i <= 10
        local closed = recent and (now - 86400) or (now - 20 * 86400)
        local a = { id = i, name = linen, count = 20, deposit = 60, duration = "48 h", status = "sold", buyout = 1000,
            received = 1010, t = closed - 3600, closedAt = closed }
        if i > 150 then a.received = nil end
        list[#list + 1] = a
    end
    for i = 181, 210 do
        list[#list + 1] = { id = i, name = linen, count = 20, deposit = 60, duration = "48 h", status = "expired", buyout = 1000,
            t = now - 10 * 86400, closedAt = now - 8 * 86400 }
    end
    for i = 211, 225 do
        local a = { id = i, name = wool, count = 5, deposit = 15, duration = "24 h",
            status = "cancelled", buyout = 500, t = now - 2 * 86400, closedAt = now - 2 * 86400 + 600 }
        if i > 220 then a.deposit = nil end
        list[#list + 1] = a
    end
    return list
end

local function rows(v)
    local out = {}
    for _, it in ipairs(v.list.items) do if not it.header and it.id then out[#out + 1] = it end end
    return out
end

scenarios.my_auctions_group_identical = function()
    local ns = setup()
    local now = time()
    auctions(ns, log(now))
    ns.MarketUI.ShowPage("mine", "auctions", "all")
    local v = ns.MarketUI.views.mine
    check(not ns.DB().ahMineGroup, "off by default")
    check(#rows(v) == 225, "off: one row per auction: " .. #rows(v))
    local sub = v.card.sub:GetText()

    -- On: 225 auctions in 4 groups (sold with money, sold... the same key: one sold group).
    v.group:Fire("OnClick", "LeftButton")
    check(ns.DB().ahMineGroup == true and v.group.on, "switch on")
    local g = rows(v)
    check(#g == 3, "three groups (sold linen, expired linen, cancelled wool): " .. #g)
    local by = {}
    for _, it in ipairs(g) do by[(it.text or ""):match("x(%d+)|r$") or "?"] = it end
    check(by["180"] and by["30"] and by["15"], "x180, x30, x15")
    check(v.card.sub:GetText() == sub, "the card's totals do not change with the switch")

    -- Group sums are the rows' own: 150 known sales of 1010 - 60, 30 unknown.
    local sold = by["180"].cols[3]
    check(type(sold) == "string" and sold:find(">=", 1, true),
        "mixed unknown says at least: " .. tostring(sold))
    check(by["180"].sort[3] == 150 * 950, "sold sum: " .. tostring(by["180"].sort[3]))
    local t = ns.Economy.AuctionTotals(ns.Economy.Char().auctions)
    check(by["180"].sort[3] == t.income, "equals the card's income: " .. tostring(t.income))
    check(by["30"].sort[3] == -30 * 60, "expired: deposits lost")
    check(by["15"].sort[3] == -10 * 15 and tostring(by["15"].cols[3]):find("<=", 1, true)
        and not tostring(by["15"].cols[3]):find(">=", 1, true), "cancelled: 10 known, 5 unknown: at most the known loss")
    check(-by["30"].sort[3] - by["15"].sort[3] == t.lost, "lost equals the card: " .. tostring(t.lost))

    -- The time range is applied before grouping: 7 days keeps the 10 recent sales and the 15 cancels.
    v.list:SetRange("week")
    g = rows(v)
    by = {}
    for _, it in ipairs(g) do by[(it.text or ""):match("x(%d+)|r$") or "?"] = it end
    check(#g == 2 and by["10"] and by["15"], "7 days: x10 sold, x15 cancelled: " .. #g)
    check(by["10"].sort[3] == 10 * 950 and not tostring(by["10"].cols[3]):find(">=", 1, true), "all known: a clean sum")

    -- A filter chip still applies.
    v.list:SetRange("all")
    ns.MarketUI.ShowPage("mine", "auctions", "expired")
    g = rows(v)
    check(#g == 1 and (g[1].text or ""):find("x30", 1, true), "Expired: one group")

    -- Off again: as before.
    ns.MarketUI.ShowPage("mine", "auctions", "all")
    v.group:Fire("OnClick", "LeftButton")
    check(not ns.DB().ahMineGroup and #rows(v) == 225, "off: 225 rows again")
end

-- The group's hover counts the auctions with no amount known.
scenarios.my_auctions_group_hover_counts_unknown = function()
    local ns = setup()
    auctions(ns, log(time()))
    ns.DB().ahMineGroup = true
    ns.MarketUI.ShowPage("mine", "auctions", "sold")
    local v = ns.MarketUI.views.mine
    local g = rows(v)
    check(#g == 1, "one sold group")
    local lines
    local text = ns.Tooltip.Text
    ns.Tooltip.Text = function(_, l) lines = l end
    g[1].tooltip({})
    ns.Tooltip.Text = text
    local all = table.concat(lines or {}, "\n")
    check(all:find("at least", 1, true) and all:find("30 of them with no amount known", 1, true), "hover: " .. all)
    -- A loss with unknown deposits: at most the known part.
    ns.MarketUI.ShowPage("mine", "auctions", "cancelled")
    g = rows(v)
    check(#g == 1, "one cancelled group")
    ns.Tooltip.Text = function(_, l) lines = l end
    g[1].tooltip({})
    ns.Tooltip.Text = text
    all = table.concat(lines or {}, "\n")
    check(all:find("at most", 1, true) and all:find("5 of them with no amount known", 1, true), "loss hover: " .. all)
    ns.DB().ahMineGroup = false
end
