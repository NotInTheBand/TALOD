-- Audit fixes (0.31.1), trade area: prices, the Auction House desk, the craft
-- tracker, gold tracking. One scenario per finding, each failing on 0.31.0.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function Items()
    function GetItemInfo(id)
        if id == 2589 then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
        if id == 2996 then return "Bolt of Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132890, 40, 7, 5, 0 end
        if id == 2320 then return "Coarse Thread", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132891, 2, 7, 5, 0 end
    end
end

local function setup(interface)
    Items()
    local ns = boot(interface or 11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns
end

-- market-1: a full read after a browse row in the same visit keeps its units
-- and auction count (the browse row's count is not the market).
scenarios.audit_trade_m1_rough_then_fresh = function()
    local ns = setup(16001)
    local Pr = ns.Prices
    local now = time()
    Pr.Record(2589, 40, 999, now, nil, "Linen Cloth", true)
    local e = Pr.Record(2589, 30, 200, now + 5, 12, "Linen Cloth", false, true)
    check(e.p == 30 and e.n == 200 and e.a == 12 and e.b == nil,
        "fresh read after browse: p=" .. tostring(e.p) .. " n=" .. tostring(e.n) .. " a=" .. tostring(e.a))
    -- A non-fresh exact sighting after a browse keeps the visit's largest count.
    Pr.Record(2996, 400, 50, now, nil, "Bolt of Linen Cloth", true)
    local b = Pr.Record(2996, 300, 20, now + 5, 4, "Bolt of Linen Cloth")
    check(b.p == 300 and b.n == 50 and b.a == 4 and b.b == nil, "exact after browse: n=" .. tostring(b.n))
end

-- market-2: /talod ah <item> on an item whose last look held only bid-only
-- auctions says so instead of a Lua error; a partial name prefers a ladder
-- with buyouts.
scenarios.audit_trade_m2_bid_only_slash = function()
    local ns = setup(11509)
    local Pr = ns.Prices
    local now = time()
    Pr.RecordLadder(2589, { { nil, 5, "Bob" }, { nil, 3, "Ann" } }, false, now, true)
    MOCK.prints = {}
    local ok, err = pcall(SlashCmdList.TALOD, "ah Linen Cloth")
    check(ok, "no error on a bid-only ladder: " .. tostring(err))
    check(T.printed("bid"), "says the last look held only bids")
    -- "linen" matches both; the bolt has buyouts, so its plan is the one shown.
    Pr.Record(2996, 300, 20, now, 2, "Bolt of Linen Cloth")
    Pr.RecordLadder(2996, { { 300, 10, "Bob" }, { 320, 10, "Ann" } }, false, now, true)
    MOCK.prints = {}
    ok, err = pcall(SlashCmdList.TALOD, "ah linen")
    check(ok, "no error on a partial name: " .. tostring(err))
    check(T.printed("20 units"), "the ladder with buyouts is shown")
end

local function FindNode(node, id)
    if node.id == id and not node.root then return node end
    for _, ch in ipairs(node.children or {}) do
        local f = FindNode(ch, id)
        if f then return f end
    end
end

-- market-3: a buyout confirmed by the money leaving is not counted again by
-- the "You won an auction" line that follows it.
scenarios.audit_trade_m3_won_after_money = function()
    MOCK.skillLines = { { "Professions", true, true }, { "Tailoring", false, nil, 60, 0, 0, 75 } }
    local ns = setup(11509)
    local Track = ns.CraftTrack
    ns.Prices.Record(2589, 30, 200, time(), 10, "Linen Cloth")
    check(Track.Start(ns.ProfessionData.recipes[2385], 4), "tracking starts")
    MOCK.auctionLink = MOCK.ItemLink(2589, "Linen Cloth")
    PlaceAuctionBid("list", 1, 500)
    MOCK.money = MOCK.money - 500
    MOCK.FireEvent("PLAYER_MONEY")
    local function Bought()
        local n = 0
        for _, b in ipairs(Track.Current().buys or {}) do if b.id == 2589 then n = n + b.n end end
        return n
    end
    check(Bought() == 5, "money first: 5 bought, got " .. Bought())
    MOCK.FireEvent("CHAT_MSG_SYSTEM", "You won an auction for Linen Cloth")
    check(Bought() == 5, "won line after the money adds nothing, got " .. Bought())
    -- A later won line of its own (a bid won hours later) still counts one.
    MOCK.Tick(16)
    MOCK.FireEvent("CHAT_MSG_SYSTEM", "You won an auction for Linen Cloth")
    check(Bought() == 6, "a separate win counts, got " .. Bought())
end

local function legacyPage(rows, total)
    function GetNumAuctionItems(kind) if kind == "list" then return #rows, total or #rows end return 0, 0 end
    function GetAuctionItemInfo(kind, i)
        local r = kind == "list" and rows[i]
        if not r then return nil end
        return "x", 0, r[1], 2, true, 1, "", r[2], r[3], r[4], r[5], r[6], nil, r[7], nil, 0, r[8]
    end
    function GetAuctionItemTimeLeft(kind, i) return rows[i] and rows[i][9] end
end

-- market-4 (partly): auctions of your other characters on this realm, where the
-- list names the owner, are yours: no undercutting your own alt.
scenarios.audit_trade_m4_alt_listing = function()
    local ns = setup(11509)
    local Pr, M = ns.Prices, ns.Market
    local me = UnitName("player")
    local realm = GetRealmName()
    local alt = ns.Store.CharId("Myalt-" .. realm, true)
    ns.Store.CharId("Faraway-Elsewhere", true)
    check(alt, "alt registered")
    -- 20 Linen at 20c (alt), 20 at 30c (you), 20 at 40c (a stranger), 5 at 10c from a namesake on another realm's character.
    legacyPage({
        { 20, 0, 1, 400, 0, false, "Myalt", 2589, 3 },
        { 20, 0, 1, 600, 0, false, me, 2589, 3 },
        { 20, 0, 1, 800, 0, false, "Stranger", 2589, 3 },
    })
    MOCK.FireEvent("AUCTION_ITEM_LIST_UPDATE")
    local L = Pr.Ladder(2589)
    check(L and L.mine == 40, "you and your alt hold 40: " .. tostring(L and L.mine))
    local s = M.Stats(2589)
    local others = M.OthersLowest(2589, s)
    check(others == 40, "cheapest other seller is the stranger at 40c: " .. tostring(others))
    -- A character of another realm is not yours here.
    legacyPage({ { 20, 0, 1, 200, 0, false, "Faraway", 2996, 3 } })
    MOCK.FireEvent("AUCTION_ITEM_LIST_UPDATE")
    local B = Pr.Ladder(2996)
    check(B and B.mine == 0, "another realm's character does not count")
end

-- market-5: in Days mode an old day (past the kept looks) whose highest look
-- was a joke listing is marked like the overpriced looks, so it does not set
-- the price scale.
scenarios.audit_trade_m5_chart_old_day = function()
    local ns = setup(11509)
    local Pr, Chart = ns.Prices, ns.PriceChart
    local now = time()
    local today = Pr.DayKey(now)
    local noon = Pr.DayNoon(today - 40)
    Pr.Record(2589, 30, 50, noon - 3 * 3600, 5, "Linen Cloth")
    Pr.Record(2589, 500000, 1, noon + 3 * 3600, 1)
    for d = 35, 1, -1 do
        Pr.Record(2589, 29 + d % 3, 50, Pr.DayNoon(today - d), 5)
    end
    local pts = Chart.Data(2589, "days")
    local old = pts[1]
    check(old.day == today - 40 and old.hi == 500000, "the old day is in the summary: " .. tostring(old.hi))
    check(old.hiOver, "its joke high is marked overpriced")
    check(not old.over, "its lowest (30c) is not")
    -- The drawn scale stays near the real prices.
    ns.MarketUI.Show("prices")
    ns.MarketUI.state.selected = 2589
    ns.MarketUI.Refresh()
    local chart = ns.MarketUI.views.prices.chart
    check(chart.shownMode == "days" and chart.scaleHi and chart.scaleHi < 100, "scale top: " .. tostring(chart.scaleHi))
end

-- market-6 (partly): when 1c under the cheapest auction nets less than a
-- vendor pays, the "Post at" line says to sell to a vendor.
scenarios.audit_trade_m6_post_under_vendor = function()
    local ns = setup(11509)
    local Pr, M = ns.Prices, ns.Market
    local now = time()
    -- Coarse Thread: vendor 2c (GetItemInfo above); the cheapest auction 2c a unit.
    for d = 3, 1, -1 do Pr.Record(2320, 2, 20, now - d * 86400, 1, "Coarse Thread") end
    Pr.Record(2320, 2, 20, now, 1)
    local post, _, _, _, _, vendor = M.PostPrice(2320)
    check(post and post < 2, "posting 1c under: " .. tostring(post))
    check(vendor == 2, "a vendor pays more: " .. tostring(vendor))
    ns.MarketUI.Show("prices")
    ns.MarketUI.state.selected = 2320
    ns.MarketUI.Refresh()
    local line
    local rows = ns.MarketUI.views.prices.detail.all or ns.MarketUI.views.prices.detail.items or {}
    for i, r in ipairs(rows) do
        if r.label == "Post at" then line = rows[i + 1] and rows[i + 1].text end
    end
    check(line and line:find("Sell to a vendor", 1, true), "Post at warns: " .. tostring(line))
    -- An item the AH pays well for: no warning.
    for d = 3, 1, -1 do Pr.Record(2589, 100, 20, now - d * 86400, 1, "Linen Cloth") end
    Pr.Record(2589, 100, 20, now, 1)
    check(select(6, M.PostPrice(2589)) == nil, "no vendor note when the AH pays more")
end

local function econSetup(opts)
    opts = opts or {}
    Items()
    MOCK.money = 10000
    local db = opts.off and { economyEnabled = false } or nil
    local ns = boot(opts.iface or 11509, { db = db })
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(2.2) MOCK.Tick(0.3)
    return ns
end

local function changed() MOCK.FireEvent("PLAYER_MONEY") MOCK.FireEvent("BAG_UPDATE_DELAYED") MOCK.Tick(0.5) end

-- economy-1: tracking turned off and on again starts over: the gap is not one
-- transaction, and the window open when it stopped is forgotten.
scenarios.audit_trade_e1_toggle_gap = function()
    local ns = econSetup()
    local c = ns.Economy.Char()
    MOCK.units.npc = { exists = true, name = "Innkeeper Farley" }
    MOCK.FireEvent("MERCHANT_SHOW")
    TALODDB.economyEnabled = false
    MOCK.FireEvent("MERCHANT_CLOSED")
    MOCK.money = MOCK.money + 500000          -- 50g from questing while off
    changed()
    TALODDB.economyEnabled = true
    MOCK.Tick(0.5)
    local before = #c.log
    MOCK.money = MOCK.money + 10
    changed()
    MOCK.Tick(5)
    local e = c.log[#c.log]
    check(#c.log == before + 1 and e.amount == 10, "only the 10c after the switch is recorded: " .. tostring(e and e.amount))
    check(e.kind ~= "vendor", "not booked to the vendor that closed while off: " .. tostring(e.kind))
    -- Off with no window, on, then a real vendor purchase: the gap is not merged into it.
    TALODDB.economyEnabled = false
    MOCK.money = MOCK.money + 500000
    changed()
    TALODDB.economyEnabled = true
    MOCK.Tick(0.5)
    MOCK.FireEvent("MERCHANT_SHOW")
    MOCK.money = MOCK.money - 100
    changed()
    e = c.log[#c.log]
    check(e.amount == -100, "the vendor spend alone: " .. tostring(e.amount))
end

-- economy-2: tracking off at login, turned on later: recording starts without
-- waiting for a loading screen.
scenarios.audit_trade_e2_off_at_login = function()
    local ns = econSetup({ off = true })
    TALODDB.economyEnabled = true
    MOCK.Tick(2.5) MOCK.Tick(0.5)
    local c = ns.Economy.Char()
    MOCK.FireEvent("MERCHANT_SHOW")
    MOCK.money = MOCK.money - 300
    changed()
    local e = c.log[#c.log]
    check(e and e.amount == -300, "recorded after turning it on: " .. tostring(e and e.amount))
end

-- economy-3: a repair and a sale settled together (auto-repair plus auto-sell
-- on opening a vendor) are two entries: the repair under Repairs, the sale
-- under Vendor.
scenarios.audit_trade_e3_repair_and_sale = function()
    local repairCost = 5000
    function GetRepairAllCost() return repairCost, repairCost > 0 end
    function RepairAllItems() end
    MOCK.bags[0][1] = MOCK.ItemLink(2589, "Linen Cloth")
    MOCK.bags[0][2] = MOCK.ItemLink(2589, "Linen Cloth")
    local ns = econSetup()
    local c = ns.Economy.Char()
    MOCK.FireEvent("MERCHANT_SHOW")
    -- Same frame: one Linen sold (13c), everything repaired (50s).
    MOCK.bags[0][1] = nil
    RepairAllItems()
    repairCost = 0
    MOCK.money = MOCK.money + 13 - 5000
    changed()
    local n = #c.log
    local a, b = c.log[n - 1], c.log[n]
    check(a and a.kind == "repair" and a.amount == -5000, "repair entry: " .. tostring(a and a.kind) .. " " .. tostring(a and a.amount))
    check(b and b.kind == "vendor" and b.amount == 13 and b.lost, "sale entry: " .. tostring(b and b.amount))
    local day = c.days[date("%Y-%m-%d", time())]
    check(day.by.repair == -5000 and day.by.vendor == 13, "day split: " .. tostring(day.by.repair) .. " / " .. tostring(day.by.vendor))
    -- The repair's money a settle later than the sale: the sale stays whole.
    repairCost = 3000
    RepairAllItems()
    repairCost = 0
    MOCK.bags[0][2] = nil
    MOCK.money = MOCK.money + 13
    changed()
    check(c.log[#c.log].kind == "vendor" and c.log[#c.log].amount == 13, "sale alone: " .. tostring(c.log[#c.log].amount))
    MOCK.money = MOCK.money - 3000
    changed()
    check(c.log[#c.log].kind == "repair" and c.log[#c.log].amount == -3000, "repair alone")
end

-- economy-4 (partly): during a post of several listings, a settle with only
-- deposit money makes no listing: the post's deposits all reach its listings.
scenarios.audit_trade_e4_deposit_only_batch = function()
    MOCK.money = 100000
    C_AuctionHouse = { PostItem = function() end }
    MOCK.bags[0][1] = MOCK.ItemLink(2589, "Linen Cloth")
    MOCK.bagCounts["0:1"] = 20
    local ns = econSetup({ iface = 16001 })
    local c = ns.Economy.Char()
    MOCK.FireEvent("AUCTION_HOUSE_SHOW")
    C_AuctionHouse.PostItem({}, 1, 20, nil, 1300)
    local gone = 0
    local function batch(items, deposits)
        gone = gone + items
        MOCK.bagCounts["0:1"] = 20 - gone
        if gone == 20 then MOCK.bags[0][1] = nil end
        MOCK.money = MOCK.money - 69 * deposits
        changed()
    end
    batch(12, 11) batch(0, 1) batch(3, 3) batch(3, 3) batch(1, 1) batch(1, 1)
    local n, sum = 0, 0
    for _, a in ipairs(c.auctions or {}) do n, sum = n + 1, sum + (a.deposit or 0) end
    check(n == 20 and sum == 1380, "20 listings, 1380c deposits: " .. n .. " " .. sum)
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")
    C_AuctionHouse = nil
end

-- economy-5: auction purchase labels: a Classic bid on an auction with no
-- buyout is a bid; a Forever buyout through PlaceBid names the item.
scenarios.audit_trade_e5_purchase_labels = function()
    local ns = econSetup()
    local c = ns.Economy.Char()
    function GetAuctionItemInfo() return "Linen Cloth", 132889, 5, 1, true, 5, nil, 100, 10, 0 end
    MOCK.FireEvent("AUCTION_HOUSE_SHOW")
    PlaceAuctionBid("list", 1, 120)
    MOCK.money = MOCK.money - 120
    changed()
    local e = c.log[#c.log]
    check(e.kind == "auction" and e.sub == "bid" and e.detail:find("^Bid on Linen Cloth"), "classic bid: "
        .. tostring(e.sub) .. " " .. tostring(e.detail))
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")
end

scenarios.audit_trade_e5_forever_buyout = function()
    MOCK.money = 100000
    C_AuctionHouse = {
        PlaceBid = function() end,
        GetAuctionInfoByID = function(id)
            if id == 123456 then
                return { itemKey = { itemID = 2589 }, itemLink = MOCK.ItemLink(2589, "Linen Cloth"), quantity = 1,
                    buyoutAmount = 5000, bidAmount = 0 }
            end
        end,
    }
    local ns = econSetup({ iface = 16001 })
    local c = ns.Economy.Char()
    MOCK.FireEvent("AUCTION_HOUSE_SHOW")
    C_AuctionHouse.PlaceBid(123456, 5000)
    MOCK.money = MOCK.money - 5000
    changed()
    local e = c.log[#c.log]
    check(e.kind == "auction" and e.sub == "bought" and e.detail == "Bought Linen Cloth", "forever buyout: "
        .. tostring(e.sub) .. " " .. tostring(e.detail))
    -- A bid under the buyout stays a bid, named too.
    C_AuctionHouse.PlaceBid(123456, 2000)
    MOCK.money = MOCK.money - 2000
    changed()
    e = c.log[#c.log]
    check(e.sub == "bid" and e.detail == "Bid on Linen Cloth", "forever bid: " .. tostring(e.detail))
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")
    C_AuctionHouse = nil
end

-- economy-6: the Transactions list merges the characters' logs (each already
-- in time order) instead of sorting every entry with a Lua comparator.
scenarios.audit_trade_e6_merge_logs = function()
    local ns = econSetup()
    local realm = GetRealmName()
    local base = time() - 3 * 86400
    for ci, name in ipairs({ "Alpha", "Beta", "Gamma" }) do
        local log = {}
        for i = 1, 2000 do log[i] = { t = base + i * 60 + ci * 7, kind = "loot", amount = ci, zone = "Z" } end
        TALODDB.economy[name .. "-" .. realm] = { log = log, days = {} }
    end
    ns.Data.Changed("economy")
    local biggest = 0
    local sort = table.sort
    table.sort = function(list, cmp)
        if cmp and #list > biggest then biggest = #list end
        return sort(list, cmp)
    end
    local order = {}
    local Row = ns.Data.Row
    ns.Data.Row = function(make, arg, fields)
        if type(arg) == "table" and arg.e then order[#order + 1] = arg.e.t end
        return Row(make, arg, fields)
    end
    ns.EconomyUI.ShowPage("transactions", nil, "all")
    for _ = 1, 20 do MOCK.Tick(0.1) end
    table.sort = sort
    ns.Data.Row = Row
    check(#order >= 6000, "every entry listed: " .. #order)
    for i = 2, #order do
        if order[i] > order[i - 1] then check(false, "newest first, broken at " .. i) end
    end
    check(biggest < 100, "no comparator sort over the entries: " .. biggest)
end

-- economy-7 (partly): a log at its cap (newest 5000 entries) is said in the
-- Transactions title, so its net is not read as the whole range's.
scenarios.audit_trade_e7_log_cap_shown = function()
    local ns = econSetup()
    local log = {}
    local base = time() - 5 * 86400
    for i = 1, 5000 do log[i] = { t = base + i * 60, kind = "loot", amount = 1, zone = "Z" } end
    TALODDB.economy["Busy-" .. GetRealmName()] = { log = log, days = {} }
    ns.Data.Changed("economy")
    ns.EconomyUI.ShowPage("transactions", nil, "all")
    for _ = 1, 20 do MOCK.Tick(0.1) end
    local title = ns.EconomyUI.views.transactions.card.title:GetText()
    check(title:find("newest 5000", 1, true), "title says the log is capped: " .. title)
    -- Without a capped log nothing is said.
    TALODDB.economy["Busy-" .. GetRealmName()] = nil
    ns.Data.Changed("economy")
    ns.EconomyUI.ShowPage("transactions", nil, "all")
    for _ = 1, 20 do MOCK.Tick(0.1) end
    title = ns.EconomyUI.views.transactions.card.title:GetText()
    check(not title:find("newest", 1, true), "no note without a capped log: " .. title)
end

-- economy-8: no window priority table that nothing reads: a money change goes
-- to a trade first, then to the newest open window (the decision), and the
-- code says only that.
scenarios.audit_trade_e8_context_order = function()
    local f = assert(io.open(ADDON_DIR .. "/Economy.lua", "rb"))
    local src = f:read("*a")
    f:close()
    check(not src:find("local PRIORITY", 1, true), "no unused PRIORITY table")
    check(not src:find("highest priority first", 1, true), "no priority-order comment")
    -- The order itself: the newest open window wins over an older one.
    local ns = econSetup()
    local c = ns.Economy.Char()
    MOCK.FireEvent("MAIL_SHOW")
    MOCK.Tick(1)
    MOCK.FireEvent("MERCHANT_SHOW")
    MOCK.money = MOCK.money - 40
    changed()
    check(c.log[#c.log].kind ~= "mail", "the newest window (vendor) takes it: " .. tostring(c.log[#c.log].kind))
end

-- Saved-data review F6: on Forever a "First-Realm" key whose surname is known
-- does not make the bare first name yours (another player can have it);
-- the surname forms are. Without a known surname the first name still counts.
scenarios.audit_trade_my_names_forever_surname = function()
    local ns = setup(16001)
    local realm = GetRealmName()
    local c = TALODDB.chars
    local alt = ns.Store.CharId("Alt-" .. realm, true)
    c.own = c.own or {}
    c.own["Alt-" .. realm] = "Alt Stone-" .. realm
    ns.Store.CharId("Bare-" .. realm, true)
    local set = ns.Prices.MyNames()
    check(alt and not set["Alt"] and not set["Alt-" .. realm], "the bare first name of a key with a known surname is not yours")
    check(set["Alt Stone"] and set["Alt Stone-" .. realm], "its full name is")
    check(set["Bare"], "a key with no known surname still counts by its name")
    -- Classic Era: names have no surname; unchanged.
    local ns2 = setup(11509)
    ns2.Store.CharId("Myalt-" .. GetRealmName(), true)
    check(ns2.Prices.MyNames()["Myalt"], "Era: the alt's name is yours")
end
