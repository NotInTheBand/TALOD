-- Auction House queue (D-1990..1996): cancel undercut auctions and post again
-- what came back, one auction per press; every step checked again at the
-- press; nothing sent by a button that only builds the queue, an event or a
-- timer; the queue empties when the house closes or a fight starts.
local scenarios, T = ...
local check, boot, printed = T.check, T.boot, T.printed

local COPPER, LINEN = 2840, 2589

local function setup(calls)
    MOCK.money = 100000
    local owned = {
        { auctionID = 11, itemKey = { itemID = COPPER }, quantity = 20, buyoutAmount = 150, status = 0 },
        { auctionID = 12, itemKey = { itemID = LINEN }, quantity = 10, buyoutAmount = 40, status = 0 },
        { auctionID = 13, itemKey = { itemID = COPPER }, quantity = 5, buyoutAmount = 150, status = 1 },
    }
    C_AuctionHouse = {
        GetNumOwnedAuctions = function() return #owned end,
        GetOwnedAuctionInfo = function(i) return owned[i] end,
        CancelAuction = function(aid) calls[#calls + 1] = { "cancel", aid } end,
        PostCommodity = function(loc, d, q, u) calls[#calls + 1] = { "commodity", loc.bag, loc.slot, d, q, u } end,
        PostItem = function(loc, d, q, bid, buyout) calls[#calls + 1] = { "item", loc.bag, loc.slot, d, q, buyout } end,
        GetItemCommodityStatus = function() return 2 end,
        CalculateCommodityDeposit = function(id, d, q) return 30 * q end,
    }
    ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }
    function GetItemInfo(id)
        if id == COPPER then return "Copper Bar", nil, 1, 10, 0, "Trade Goods", "Metal & Stone", 20, "", 133217, 10, 7, 7, 0 end
        if id == LINEN then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
    end
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns, owned
end

scenarios.ah_queue_cancel = function()
    local calls = {}
    local ns, owned = setup(calls)
    local Q = ns.AHQueue
    check(Q.Supported(), "Forever's house")
    -- A fresh look: copper at 120 (yours at 150: undercut), linen at 50 (yours at 40: lowest).
    ns.Prices.Record(COPPER, 120, 100, time(), 6, "Copper Bar")
    ns.Prices.Record(LINEN, 50, 100, time(), 6, "Linen Cloth")
    local ok, msg = Q.Step()
    check(not ok and msg:find("Auction House first"), "closed: " .. tostring(msg))
    MOCK.FireEvent("AUCTION_HOUSE_SHOW")
    MOCK.RunTimers()
    check(Q.IsShown(), "the panel shows at the house")
    local n = Q.AddUndercut()
    check(n == 1 and #Q.Steps() == 1, "one undercut auction (the sold one and the lowest are left)")
    local s = Q.Steps()[1]
    check(s.kind == "cancel" and s.aid == 11 and s.count == 20 and s.repost == 119, "cancel step: " .. tostring(s.repost))
    check(#calls == 0, "building the queue sends nothing")
    check(Q.AddUndercut() == 0 and #Q.Steps() == 1, "never twice")
    MOCK.units.player.combat = true
    check(not Q.Step() and #calls == 0, "never in combat")
    MOCK.units.player.combat = false
    ok = Q.Step()
    check(ok and #calls == 1 and calls[1][1] == "cancel" and calls[1][2] == 11, "one press, one cancel")
    ok, msg = Q.Step()
    check(not ok and msg:find("waiting") and #calls == 1, "waits for the answer")
    MOCK.FireEvent("AUCTION_CANCELED", 11)
    check(#Q.Steps() == 0 and Q.Back()[COPPER], "confirmed: off the queue, copper came back")
    -- An auction that changed since it was queued stops the queue.
    ns.Prices.Record(LINEN, 30, 100, time(), 6, "Linen Cloth")
    check(Q.AddUndercut() == 2, "linen now undercut too (and copper's own still listed)")
    owned[1].quantity = 3
    ok, msg = Q.Step()
    check(not ok and msg:find("no longer listed") and #calls == 1, "changed auction: " .. tostring(msg))
    Q.Remove(1)
    ok = Q.Step()
    check(ok and calls[2][2] == 12, "after removing it, the next")
    -- A fight empties it; the house closing ends the session with one line.
    MOCK.FireEvent("PLAYER_REGEN_DISABLED")
    check(#Q.Steps() == 0, "a fight empties the queue")
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")
    check(not Q.IsShown() and printed("Auction House queue: 1 cancelled, 0 posted"), "one line at the close")
end

scenarios.ah_queue_post = function()
    local calls = {}
    local ns = setup(calls)
    local Q = ns.AHQueue
    ns.Prices.Record(COPPER, 120, 100, time(), 6, "Copper Bar")
    MOCK.FireEvent("AUCTION_HOUSE_SHOW")
    MOCK.RunTimers()
    check(Q.AddReposts() == 0, "nothing came back yet")
    -- Copper came back (a cancel, or an expired letter taken at the mailbox).
    Q.CameBack(COPPER)
    MOCK.bags[0] = { MOCK.ItemLink(COPPER, "Copper Bar") }
    MOCK.bagCounts["0:1"] = 20
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    local n, msg = Q.AddReposts()
    check(n == 1, "one post: " .. tostring(msg))
    local s = Q.Steps()[1]
    check(s.kind == "post" and s.count == 20 and s.unit == 119 and s.deposit == 600 and s.commodity, "post step: " .. tostring(s.unit))
    check(#calls == 0, "nothing sent yet")
    -- Not enough money for the deposit: nothing is sent.
    MOCK.money = 100
    local ok, m = Q.Step()
    check(not ok and m:find("deposit") and #calls == 0, "deposit: " .. tostring(m))
    MOCK.money = 100000
    -- The item moved in the bags: the queue stops there.
    MOCK.bags[0] = { nil, MOCK.ItemLink(COPPER, "Copper Bar") }
    MOCK.bagCounts["0:2"] = 20
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    ok, m = Q.Step()
    check(not ok and m:find("moved") and #calls == 0, "moved: " .. tostring(m))
    Q.Clear()
    Q.AddReposts()
    ok = Q.Step()
    local c = calls[1]
    check(ok and c and c[1] == "commodity" and c[2] == 0 and c[3] == 2 and c[5] == 20 and c[6] == 119, "one post with the shown count and price")
    MOCK.FireEvent("AUCTION_HOUSE_AUCTION_CREATED")
    check(#Q.Steps() == 0, "confirmed")
    -- Events and timers never send a step.
    Q.AddReposts()
    MOCK.FireEvent("OWNED_AUCTIONS_UPDATED")
    MOCK.Tick(10)
    check(#calls == 1, "no step from an event or a timer")
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")
    check(#Q.Steps() == 0, "the house closing empties it")
    -- Off: no panel.
    ns.DB().ahQueuePanel = false
    MOCK.FireEvent("AUCTION_HOUSE_SHOW")
    MOCK.RunTimers()
    check(not Q.IsShown(), "switched off")
end

-- Review C3 (Q-AH-1), C4 (Q-AH-2) and Design QU-1: a post goes out only at a
-- deposit the panel shows and with your money known; a cancel only while a
-- look from the last hour still shows the undercut; a long name gives way
-- to the deposit in the row.
scenarios.ah_queue_checks = function()
    local calls = {}
    local ns = setup(calls)
    local Q = ns.AHQueue
    ns.Prices.Record(COPPER, 120, 100, time(), 6, "Copper Bar")
    MOCK.FireEvent("AUCTION_HOUSE_SHOW")
    MOCK.RunTimers()
    -- C4: the undercut is read again at the press.
    check(Q.AddUndercut() == 1, "copper undercut at a fresh look")
    ns.Prices.Record(COPPER, 160, 100, time(), 6, "Copper Bar", nil, true)
    local ok, msg = Q.Step()
    check(not ok and msg:find("no longer shows undercut") and #calls == 0, "cheaper one gone: " .. tostring(msg))
    ns.Prices.Record(COPPER, 120, 100, time(), 6, "Copper Bar", nil, true)
    ns.Prices.Entry(COPPER).t = time() - 4000
    ok, msg = Q.Step()
    check(not ok and msg:find("no longer shows undercut") and #calls == 0, "look over an hour old: " .. tostring(msg))
    Q.Clear()
    -- C3: unknown deposit at the add: left out.
    ns.Prices.Entry(COPPER).t = time()
    Q.CameBack(COPPER)
    MOCK.bags[0] = { MOCK.ItemLink(COPPER, "Copper Bar") }
    MOCK.bagCounts["0:1"] = 20
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    local deposit = function(id, d, q) return nil end
    C_AuctionHouse.CalculateCommodityDeposit = function(...) return deposit(...) end
    local n, m = Q.AddReposts()
    check(n == 0 and m:find("does not say the deposit"), "unknown deposit left out: " .. tostring(m))
    deposit = function(id, d, q) return 30 * q end
    check(Q.AddReposts() == 1, "known deposit: queued")
    -- Unknown at the press: stops.
    deposit = function() return nil end
    ok, msg = Q.Step()
    check(not ok and msg:find("does not say the deposit") and #calls == 0, "deposit unknown at the press: " .. tostring(msg))
    -- Changed at the press: shown first, the next press posts at it.
    deposit = function(id, d, q) return 40 * q end
    ok, msg = Q.Step()
    check(not ok and msg:find("is now") and Q.Steps()[1].deposit == 800 and #calls == 0, "deposit changed: " .. tostring(msg))
    -- Money unknown: stops.
    local money = MOCK.money
    MOCK.money = nil
    ok, msg = Q.Step()
    check(not ok and msg:find("money is not known") and #calls == 0, "money unknown: " .. tostring(msg))
    MOCK.money = money
    ok = Q.Step()
    check(ok and #calls == 1 and calls[1][1] == "commodity", "then it posts")
    -- QU-1: the name gives way, never the deposit.
    check(Q.Clip("Copper Bar", 38) == "Copper Bar", "a short name stays whole")
    local long = Q.Clip(string.rep("Long name ", 6), 20)
    check(#long <= 21 and long:find("...", 1, true), "a long name is cut: " .. long)
end
