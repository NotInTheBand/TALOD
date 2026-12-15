-- Holdings for TALOA's Portfolio (Holdings.lua): bags at logout and when the
-- bank or mailbox closes, the bank while it is open, the mailbox with each
-- read the craft tracker makes; each part replaced whole, never merged.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function setup()
    function GetItemInfo(id) return "Item " .. id, nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 10, 7, 5, 0 end
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns
end

scenarios.holdings_bags_bank_mail = function()
    local ns = setup()
    local H = ns.Holdings
    MOCK.bags[0][1] = MOCK.ItemLink(2589, "Linen Cloth")
    MOCK.bags[0][2] = MOCK.ItemLink(2589, "Linen Cloth")
    MOCK.bagCounts["0:1"], MOCK.bagCounts["0:2"] = 20, 7
    MOCK.bags[1] = { [3] = MOCK.ItemLink(2996, "Bolt of Linen Cloth") }
    check(H.Get() == nil or H.Get().bags == nil, "nothing read before logout")

    -- Logout: the bags, summed per item.
    MOCK.FireEvent("PLAYER_LOGOUT")
    local h = H.Get()
    check(h and h.v == 1 and h.bags and type(h.bags.t) == "number", "bags read at logout")
    check(h.bags.i[2589] == 27 and h.bags.i[2996] == 1, "stacks summed: " .. tostring(h.bags.i[2589]))
    check(h.bank == nil and h.mail == nil, "bank and mail not read yet")

    -- The bank: its own slots (-1) and bank bag 5; bag 11 is past NUM_BANKBAGSLOTS.
    MOCK.bags[-1] = { [1] = MOCK.ItemLink(2320, "Coarse Thread") }
    MOCK.bagCounts["-1:1"] = 40
    MOCK.bags[5] = { [2] = MOCK.ItemLink(2589, "Linen Cloth") }
    MOCK.bags[11] = { [1] = MOCK.ItemLink(9999, "Not a bank bag") }
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    check(H.Get().bank == nil, "bag changes with the bank shut are not a bank read")
    MOCK.FireEvent("BANKFRAME_OPENED")
    h = H.Get()
    check(h.bank and h.bank.i[2320] == 40 and h.bank.i[2589] == 1, "bank read at open")
    check(h.bank.i[9999] == nil and h.bank.i[2996] == nil, "only the bank's bags: " .. tostring(h.bank.i[2996]))
    -- Taken out while open: the bank is read again, whole.
    MOCK.bags[-1][1] = nil
    MOCK.FireEvent("PLAYERBANKSLOTS_CHANGED")
    check(H.Get().bank.i[2320] == nil and H.Get().bank.i[2589] == 1, "bank replaced whole on a change")
    MOCK.bags[0][4] = MOCK.ItemLink(2320, "Coarse Thread")
    MOCK.bagCounts["0:4"] = 40
    MOCK.FireEvent("BANKFRAME_CLOSED")
    check(H.Get().bags.i[2320] == 40, "bags read when the bank closes")
    MOCK.bags[5][2] = nil
    MOCK.FireEvent("PLAYERBANKSLOTS_CHANGED")
    check(H.Get().bank.i[2589] == 1, "after closing, bank changes are not read")

    -- The mailbox: the craft tracker's read, summed per item, AH and other letters alike.
    MOCK.inbox[1] = { sender = "Auction House", subject = "Auction won: Linen Cloth", invoice = "buyer", item = "Linen Cloth",
        items = { { 2589, "Linen Cloth", 5 } } }
    MOCK.inbox[2] = { sender = "Buddy", subject = "stuff", items = { { 2589, "Linen Cloth", 2 }, { 2320, "Coarse Thread", 3 } } }
    MOCK.FireEvent("MAIL_INBOX_UPDATE")
    h = H.Get()
    check(h.mail and h.mail.i[2589] == 7 and h.mail.i[2320] == 3 and h.mail.more == nil, "mail read: " .. tostring(h.mail and h.mail.i[2589]))
    MOCK.inbox = {}
    MOCK.FireEvent("MAIL_INBOX_UPDATE")
    check(next(H.Get().mail.i) == nil, "an empty mailbox empties the mail part")
    MOCK.FireEvent("MAIL_CLOSED")
    check(H.Get().bags.i[2320] == 40, "bags read when the mailbox closes")
    MOCK.bags[-1], MOCK.bags[1], MOCK.bags[5], MOCK.bags[11] = nil, nil, nil, nil
end

-- A client that does not name the bank's bags is never asked for them.
scenarios.holdings_bank_unnamed = function()
    local ns = setup()
    local was = NUM_BANKBAGSLOTS
    NUM_BANKBAGSLOTS = nil
    MOCK.bags[-1] = { [1] = MOCK.ItemLink(2320, "Coarse Thread") }
    check(ns.Holdings.BankBagIDs() == nil, "no bank bag list")
    MOCK.FireEvent("BANKFRAME_OPENED")
    local h = ns.Holdings.Get()
    check(h == nil or h.bank == nil, "no bank read")
    MOCK.FireEvent("BANKFRAME_CLOSED")
    NUM_BANKBAGSLOTS = was
    MOCK.bags[-1] = nil
    -- A broken part is set aside at load, the rest kept.
    TALODDB.holdings = TALODDB.holdings or {}
    TALODDB.holdings["Bad-Realm"] = { v = 1, bags = { t = 1, i = { [5] = 2, [6] = "x" } }, bank = "nope" }
    TALODDB.holdings = ns.Store.Def("holdings").check(TALODDB.holdings)
    local bad = TALODDB.holdings["Bad-Realm"]
    check(bad.bank == nil and bad.bags.i[5] == 2 and bad.bags.i[6] == nil, "checked: bad parts out")
end
