-- Auction mail (D-1985..1989): the panel lists the Auction House's letters in
-- order before the first press; one press takes one letter; never a COD or
-- player letter, never with full bags for items, never in combat, never two
-- takes before the server answers; one chat line when the mailbox closes.
local scenarios, T = ...
local check, boot, printed = T.check, T.boot, T.printed

local function setup()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns
end

local function Letters()
    MOCK.inbox = {
        { sender = "Buddy", subject = "hi", money = 500 },
        { sender = "Auction House", subject = "Auction expired: Linen Cloth", items = { { 2589, "Linen Cloth", 20 } } },
        { sender = "Auction House", subject = "Auction successful: Copper Bar", invoice = "seller", item = "Copper Bar", money = 1200 },
        { sender = "Auction House", subject = "Auction won: Silk Cloth", invoice = "buyer", item = "Silk Cloth",
            items = { { 4306, "Silk Cloth", 5 } } },
        { sender = "Stranger", subject = "Auction successful: fake", money = 0, cod = 900, items = { { 4306, "Silk Cloth", 1 } } },
    }
end

scenarios.mail_collect_list = function()
    local ns = setup()
    local Mail = ns.MailCollect
    Letters()
    local rows = Mail.List()
    check(#rows == 3, "three Auction House letters: " .. #rows)
    check(rows[1].kind == "sold" and rows[1].money == 1200, "sold first")
    check(rows[2].kind == "won" and rows[2].items == 5, "won next")
    check(rows[3].kind == "expired" and rows[3].items == 20, "expired last")
    for _, r in ipairs(rows) do check(r.index ~= 1 and r.index ~= 5, "never a player's or a COD letter") end
    local ok, msg = Mail.Step()
    check(not ok and msg:find("mailbox first"), "closed mailbox: " .. tostring(msg))
end

scenarios.mail_collect_step = function()
    local ns = setup()
    local Mail = ns.MailCollect
    Letters()
    local taken = {}
    function AutoLootMailItem(i)
        taken[#taken + 1] = i
        table.remove(MOCK.inbox, i)
    end
    MOCK.freeSlots = 10
    MOCK.FireEvent("MAIL_SHOW")
    check(Mail.IsShown(), "the panel shows at the mailbox")
    check(Mail.frame().take.label:GetText():find("Copper Bar"), "Take next names the first letter")
    MOCK.units.player.combat = true
    check(not Mail.Step() and #taken == 0, "never in combat")
    MOCK.units.player.combat = false
    local ok, msg = Mail.Step()
    check(ok and #taken == 1 and taken[1] == 3, "one press: the sold letter (index 3): " .. tostring(taken[1]))
    -- No second take before the server answers.
    ok, msg = Mail.Step()
    check(not ok and msg:find("waiting") and #taken == 1, "waits for the answer")
    MOCK.FireEvent("MAIL_INBOX_UPDATE")
    -- The letters moved up one: the won letter is now index 3, read again at the press.
    ok = Mail.Step()
    check(ok and taken[2] == 3 and #MOCK.inbox == 3, "won letter, by its new place")
    MOCK.FireEvent("MAIL_INBOX_UPDATE")
    -- Bags full: the item letter stays.
    MOCK.freeSlots = 0
    ok, msg = Mail.Step()
    check(not ok and msg:find("bags are full") and #taken == 2, "bags full: " .. tostring(msg))
    MOCK.freeSlots = 4
    Mail.frame().take:Fire("OnClick", "LeftButton")
    check(#taken == 3 and taken[3] == 2, "expired letter from the button")
    MOCK.FireEvent("MAIL_INBOX_UPDATE")
    ok, msg = Mail.Step()
    check(not ok and msg:find("no Auction House letters") and #taken == 3, "player and COD letters stay")
    -- Events and timers never take a letter.
    Letters()
    MOCK.FireEvent("MAIL_INBOX_UPDATE")
    MOCK.Tick(5)
    check(#taken == 3, "no take from an event or a timer")
    MOCK.FireEvent("MAIL_CLOSED")
    check(not Mail.IsShown(), "hidden with the mailbox")
    check(printed("auction mail: 3 letters taken"), "one chat line at the close")
    -- Off: no panel.
    ns.DB().mailCollectPanel = false
    MOCK.FireEvent("MAIL_SHOW")
    check(not Mail.IsShown(), "switched off")
    MOCK.FireEvent("MAIL_CLOSED")
end

-- Review C2 (Q-MAIL-1): a letter known by its subject only is taken only when
-- the client says it can't be answered; a player's copy of the subject, or an
-- unknown answer, stays. Design QU-1: a long name gives way to the status.
scenarios.mail_collect_house_only = function()
    local ns = setup()
    local Mail = ns.MailCollect
    MOCK.inbox = {
        { sender = "Auction House", subject = "Auction expired: Linen Cloth", items = { { 2589, "Linen Cloth", 20 } } },
        { sender = "Auction House", subject = "Auction expired: Copper Bar", canReply = true, items = { { 2840, "Copper Bar", 5 } } },
        { sender = "Auction House", subject = "Auction cancelled: Silk Cloth", canReply = "unknown", items = { { 4306, "Silk Cloth", 5 } } },
        { sender = "Auction House", subject = "Auction successful: Copper Bar", invoice = "seller", item = "Copper Bar", money = 1200,
            canReply = "unknown" },
    }
    local rows = Mail.List()
    check(#rows == 2, "the house's expired letter and the sold invoice: " .. #rows)
    check(rows[1].index == 4 and rows[2].index == 1, "sold, then the expired letter the house sent")
    local text = Mail.RowText({ item = "Runecloth Bandage of the Long Name", kind = "cancelled", money = 0, items = 1 })
    check(text:find("cancelled", 1, true) and text:find("...", 1, true), "the name is cut, the status stays: " .. text)
    check(Mail.Clip("Linen Cloth", 21) == "Linen Cloth", "a short name stays whole")
end
