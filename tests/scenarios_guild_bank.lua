-- Guild bank gifts (GuildBank.lua, D-1833): the guild bank window's logs, and
-- the guild's bank character's letters and trades. Members on the roster only.
local scenarios, T = ...
local check, boot = T.check, T.boot

local KEY = "Brave Souls-Mockrealm"

local ROSTER = {
    { name = "Alpha", rank = 0, level = 60, classFile = "WARRIOR", online = true },
    { name = "Bravo", rank = 3, level = 30, classFile = "MAGE", online = true },
    { name = "Charlie", rank = 3, level = 20, classFile = "PRIEST", offline = { 0, 0, 3, 0 } },
}

local function setup(on)
    MOCK.SetGuild({ roster = ROSTER })
    local ns = boot(11509)
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
    TALODDB.guildBankRecord = on ~= false
    return ns
end

local function gifts() local b = TALODDB.guild.guilds[KEY].bank return b and b.gifts or {} end

-- The window's logs: money { kind, name, amount, y, mo, d, h }, items per tab { kind, name, link, count, y, mo, d, h }.
local LOG = { money = {}, tabs = {} }
local queries = {}
local function bankApi()
    LOG.money, LOG.tabs, queries = {}, { {} }, {}
    function GetNumGuildBankMoneyTransactions() return #LOG.money end
    function GetGuildBankMoneyTransaction(i)
        local e = LOG.money[i]
        return e[1], e[2], e[3], e[4], e[5], e[6], e[7]
    end
    function GetNumGuildBankTabs() return #LOG.tabs end
    function GetNumGuildBankTransactions(tab) return #LOG.tabs[tab] end
    function GetGuildBankTransaction(tab, i)
        local e = LOG.tabs[tab][i]
        return e[1], e[2], e[3], e[4], 1, nil, e[5], e[6], e[7], e[8]
    end
    function QueryGuildBankLog(tab) queries[#queries + 1] = tab end
    MAX_GUILDBANK_TABS = 8
end

scenarios.guild_bank_window = function()
    bankApi()
    local ns = setup(false)
    local B = ns.GuildBank
    LOG.money[1] = { "deposit", "Bravo", 5000, 0, 0, 0, 2 }
    MOCK.FireEvent("GUILDBANKFRAME_OPENED")
    MOCK.FireEvent("GUILDBANKLOG_UPDATE")
    check(#gifts() == 0 and #queries == 0, "off: nothing asked, nothing kept")

    TALODDB.guildBankRecord = true
    LOG.money[2] = { "withdraw", "Bravo", 900, 0, 0, 0, 1 }
    LOG.money[3] = { "deposit", "Zed", 700, 0, 0, 0, 1 }          -- not on the roster
    LOG.money[4] = { "deposit", "Bravo", 0, 0, 0, 0, 1 }            -- nothing given
    LOG.tabs[1][1] = { "deposit", "Charlie-Mockrealm", MOCK.ItemLink(2589, "Linen Cloth"), 20, 0, 0, 3, 5 }
    LOG.tabs[1][2] = { "withdraw", "Charlie", MOCK.ItemLink(2589, "Linen Cloth"), 5, 0, 0, 0, 1 }
    MOCK.FireEvent("GUILDBANKFRAME_OPENED")
    check(#queries == 1 and queries[1] == 9, "one money log request per opening: " .. tostring(queries[1]))
    local g = gifts()
    check(#g == 2, "a deposit of gold and one of items: " .. #g)
    check(g[1].who == "Bravo-Mockrealm" and g[1].m == 5000 and g[1].r == "w", "Bravo's gold")
    check(math.abs(g[1].t - (time() - 2 * 3600)) <= 1, "time from the log's hours")
    check(g[2].who == "Charlie-Mockrealm" and g[2].i == 2589 and g[2].n == 20, "Charlie's cloth")
    check(math.abs(g[2].t - (time() - (3 * 24 + 5) * 3600)) <= 1, "days and hours")

    -- Read again, and again an hour later (the log now says 3 hours): the same gifts.
    MOCK.FireEvent("GUILDBANKLOG_UPDATE")
    MOCK.now = MOCK.now + 3600
    LOG.money[1][7] = 3
    LOG.tabs[1][1][8] = 6
    MOCK.FireEvent("GUILDBANKLOG_UPDATE")
    check(#gifts() == 2, "read twice is one record: " .. #gifts())
    -- The log rounds down: 50 minutes later it can still say the same hours and days.
    MOCK.now = MOCK.now + 3000
    MOCK.FireEvent("GUILDBANKLOG_UPDATE")
    check(#gifts() == 2, "same hours later on: one record: " .. #gifts())
    MOCK.now = MOCK.now + 20 * 3600
    LOG.money[1][7] = 23
    MOCK.FireEvent("GUILDBANKLOG_UPDATE")
    check(#gifts() == 2, "the day-old line, same days 20 hours on: one record: " .. #gifts())

    -- Reopened at once: no second request.
    MOCK.FireEvent("GUILDBANKFRAME_OPENED")
    check(#queries == 1, "no request within 5 s")
    MOCK.Tick(6)
    MOCK.FireEvent("GUILDBANKFRAME_OPENED")
    check(#queries == 2, "a later opening asks again")

    -- The same gift given again an hour later is a second gift.
    LOG.money[5] = { "deposit", "Bravo", 5000, 0, 0, 0, 1 }
    MOCK.FireEvent("GUILDBANKLOG_UPDATE")
    check(#gifts() == 3, "two equal gifts stay two: " .. #gifts())
    MOCK.FireEvent("GUILDBANKLOG_UPDATE")
    check(#gifts() == 3, "and stay two on the next read")
    -- Two equal lines in one read (given twice within the hour): two gifts, also when read again.
    LOG.money[6] = { "deposit", "Alpha", 777, 0, 0, 0, 0 }
    MOCK.FireEvent("GUILDBANKLOG_UPDATE")
    check(#gifts() == 4, "Alpha's first gift")
    -- The same again within the hour, seen on the next read: a second gift, not the first one again.
    LOG.money[7] = { "deposit", "Alpha", 777, 0, 0, 0, 0 }
    MOCK.FireEvent("GUILDBANKLOG_UPDATE")
    MOCK.FireEvent("GUILDBANKLOG_UPDATE")
    check(#gifts() == 5, "two equal lines are two gifts: " .. #gifts())

    local t = B.Totals("Bravo-Mockrealm")
    check(t.money == 10000 and t.gifts == 2 and t.items == 0, "Bravo's totals: " .. t.money)
    check(B.Totals("Charlie-Mockrealm").items == 20, "Charlie's items")
    check(B.Totals("Alpha-Mockrealm").money == 1554, "Alpha's two gifts")
end

-- Letters: { sender, subject, money, cod, items = { { id, name, count } }, returned }.
local function inbox(letters)
    MOCK.inbox = letters
    function GetInboxHeaderInfo(i)
        local m = MOCK.inbox[i]
        if not m then return end
        return nil, nil, m.sender, m.subject, m.money or 0, m.cod or 0, 29.5, m.items and #m.items or 0, true,
            m.returned or false
    end
end

scenarios.guild_bank_alt_mail = function()
    local ns = setup()
    local B = ns.GuildBank
    inbox({
        { sender = "Bravo", subject = "for the bank", money = 10000, items = { { 2589, "Linen Cloth", 20 }, { 2770, "Copper Ore", 5 } } },
        { sender = "Bravo", subject = "COD", money = 0, cod = 500, items = { { 2589, "Linen Cloth", 1 } } },
        { sender = "Bravo", subject = "back", money = 300, returned = true },
        { sender = "Stranger", subject = "hi", money = 50 },
        { sender = "Charlie", subject = "my alt", money = 70 },
    })
    -- Charlie is also one of this account's characters: moving gold between your own is no gift.
    TALODDB.economy = TALODDB.economy or {}
    TALODDB.economy["Charlie-Mockrealm"] = TALODDB.economy["Charlie-Mockrealm"] or { log = {}, days = {} }
    TakeInboxMoney(1)
    check(#gifts() == 0, "not the bank character: nothing")

    B.SetAlt(true)
    check(B.IsAlt(), "this character is the bank")
    TakeInboxMoney(1)
    check(#gifts() == 1 and gifts()[1].m == 10000 and gifts()[1].r == "m", "Bravo's gold by mail")
    TakeInboxMoney(1)
    check(#gifts() == 1, "a second click on the same letter is the same gift")
    TakeInboxItem(1, 2)
    check(#gifts() == 2 and gifts()[2].i == 2770 and gifts()[2].n == 5, "one attachment")
    AutoLootMailItem(1)
    check(#gifts() == 3 and gifts()[3].i == 2589 and gifts()[3].n == 20, "the rest of the letter, nothing twice: " .. #gifts())
    AutoLootMailItem(2)
    TakeInboxMoney(3)
    TakeInboxMoney(4)
    TakeInboxMoney(5)
    check(#gifts() == 3, "COD, returned, strangers' and your own characters' letters are not gifts")

    B.SetAlt(false)
    check(not B.IsAlt() and TALODDB.guild.guilds[KEY].bankAlts == nil, "turned off, nothing left")
    TALODDB.guildBankRecord = false
    B.SetAlt(true)
    inbox({ { sender = "Bravo", subject = "x", money = 1 } })
    TakeInboxMoney(1)
    check(#gifts() == 3, "recording off: nothing")
end

local tradeCalls = 0
local function tradeApi(t)
    MAX_TRADABLE_ITEMS = 6
    function GetTradePlayerItemLink(i) tradeCalls = tradeCalls + 1 return t.give[i] end
    function GetTradeTargetItemLink(i) tradeCalls = tradeCalls + 1 return t.get[i] and MOCK.ItemLink(t.get[i][1], "Thing") or nil end
    function GetTradeTargetItemInfo(i) return "Thing", 1, t.get[i] and t.get[i][2] or nil end
    function GetPlayerTradeMoney() return t.giveMoney or 0 end
    function GetTargetTradeMoney() return t.getMoney or 0 end
    ERR_TRADE_COMPLETE = "Trade complete."
end

scenarios.guild_bank_alt_trade = function()
    local ns = setup()
    local t = { give = {}, get = { { 2589, 10 } }, getMoney = 2500 }
    tradeApi(t)
    MOCK.units.NPC = { exists = true, name = "Bravo" }
    -- Not the bank character: a trade is just a trade.
    MOCK.FireEvent("TRADE_SHOW")
    MOCK.FireEvent("TRADE_ACCEPT_UPDATE", 1, 1)
    MOCK.FireEvent("UI_INFO_MESSAGE", 0, "Trade complete.")
    check(#gifts() == 0, "not the bank character")
    ns.GuildBank.SetAlt(true)
    -- Another game message is not the trade completing.
    MOCK.FireEvent("TRADE_SHOW")
    MOCK.FireEvent("TRADE_ACCEPT_UPDATE", 1, 1)
    MOCK.FireEvent("UI_INFO_MESSAGE", 0, "Trade cancelled.")
    check(#gifts() == 0, "only the trade-complete message counts")
    MOCK.FireEvent("TRADE_SHOW")
    MOCK.FireEvent("TRADE_ACCEPT_UPDATE", 1, 1)
    MOCK.FireEvent("UI_INFO_MESSAGE", 0, "Trade complete.")
    local g = gifts()
    check(#g == 2, "gold and items given: " .. #g)
    check(g[1].who == "Bravo-Mockrealm" and g[1].m == 2500 and g[1].r == "t", "the gold")
    check(g[2].i == 2589 and g[2].n == 10, "the items")
    MOCK.FireEvent("UI_INFO_MESSAGE", 0, "Trade complete.")
    check(#gifts() == 2, "one trade, once")

    -- The enchant slot (7) is not traded: their item there is no gift, yours there is not giving.
    t.get = { [7] = { 6948, 1 } }
    t.getMoney = 0
    t.give = { [7] = MOCK.ItemLink(6218, "Rod") }
    MOCK.FireEvent("TRADE_SHOW")
    MOCK.FireEvent("TRADE_ACCEPT_UPDATE", 1, 1)
    MOCK.FireEvent("UI_INFO_MESSAGE", 0, "Trade complete.")
    check(#gifts() == 2, "nothing from the enchant slot: " .. #gifts())
    t.get = { [1] = { 2589, 3 } }
    MOCK.FireEvent("TRADE_SHOW")
    MOCK.FireEvent("TRADE_ACCEPT_UPDATE", 1, 1)
    MOCK.FireEvent("UI_INFO_MESSAGE", 0, "Trade complete.")
    check(#gifts() == 3 and gifts()[3].n == 3, "your enchant slot is not giving: " .. #gifts())
    t.give, t.get, t.getMoney = {}, { { 2589, 10 } }, 2500

    -- A swap (the bank gives gold back) is not a gift.
    t.giveMoney = 100
    MOCK.FireEvent("TRADE_SHOW")
    MOCK.FireEvent("TRADE_ACCEPT_UPDATE", 1, 1)
    MOCK.FireEvent("UI_INFO_MESSAGE", 0, "Trade complete.")
    check(#gifts() == 3, "a swap is not a gift")

    -- Cancelled: never completed.
    t.giveMoney = 0
    MOCK.FireEvent("TRADE_SHOW")
    MOCK.FireEvent("TRADE_ACCEPT_UPDATE", 1, 0)
    MOCK.FireEvent("TRADE_CLOSED")
    check(#gifts() == 3, "a trade that never completed")

    -- Someone not on the roster.
    MOCK.units.NPC = { exists = true, name = "Stranger" }
    MOCK.FireEvent("TRADE_SHOW")
    MOCK.FireEvent("TRADE_ACCEPT_UPDATE", 1, 1)
    MOCK.FireEvent("UI_INFO_MESSAGE", 0, "Trade complete.")
    check(#gifts() == 3, "not a member")
    check(ns.GuildBank.Totals("Bravo-Mockrealm").money == 2500, "Bravo's total")
end

-- Hard rule 3: the slot and log numbers come from the client's own constants. Without one, nothing is asked or read.
scenarios.guild_bank_client_constants = function()
    bankApi()
    MAX_GUILDBANK_TABS = nil
    local ns = setup()
    LOG.money[1] = { "deposit", "Bravo", 5000, 0, 0, 0, 2 }
    MOCK.FireEvent("GUILDBANKFRAME_OPENED")
    check(#queries == 0, "no MAX_GUILDBANK_TABS: no money log request")
    check(#gifts() == 1, "what the log already holds is still read")

    ns.GuildBank.SetAlt(true)
    ATTACHMENTS_MAX_RECEIVE = nil
    local reads = 0
    inbox({ { sender = "Bravo", subject = "bank", money = 40, items = { { 2589, "Linen Cloth", 2 } } } })
    local realItem, realLink = GetInboxItem, GetInboxItemLink
    function GetInboxItem(...) reads = reads + 1 return realItem(...) end
    function GetInboxItemLink(...) reads = reads + 1 return realLink(...) end
    AutoLootMailItem(1)
    TakeInboxItem(1, 1)
    check(reads == 0, "no ATTACHMENTS_MAX_RECEIVE: no attachment read: " .. reads)
    check(#gifts() == 2 and gifts()[2].m == 40, "the letter's gold still counts")

    local t = { give = {}, get = { { 2589, 10 } }, getMoney = 2500 }
    tradeApi(t)
    MAX_TRADABLE_ITEMS = nil
    TALODDB.economyEnabled = false   -- the economy log reads trades on its own; only this module is counted here
    tradeCalls = 0
    MOCK.units.NPC = { exists = true, name = "Bravo" }
    MOCK.FireEvent("TRADE_SHOW")
    MOCK.FireEvent("TRADE_ACCEPT_UPDATE", 1, 1)
    MOCK.FireEvent("UI_INFO_MESSAGE", 0, "Trade complete.")
    check(tradeCalls == 0, "no MAX_TRADABLE_ITEMS: no trade slot read")
    check(#gifts() == 2, "and no gift")
end

-- After 0.54.0: guild bank gifts and the ten-minute roster reads are on by default. A save
-- from before holds the old default (off), so both are switched on once; after
-- that the player's own choice stays.
scenarios.guild_records_on_by_default = function()
    local ns = boot(11509)
    check(TALODDB.guildBankRecord == true and TALODDB.guildTrackRecord == true, "new install: both on")
    check(ns.GuildBank.Recording() and ns.GuildTrack.Recording(), "and recording")
    check(TALODDB.guildBankRecordOn == true and TALODDB.guildTrackRecordOn == true, "the switch is marked done")
end

scenarios.guild_records_on_once_for_old_saves = function()
    TALODDB = { guildBankRecord = false, guildTrackRecord = false }
    local ns = boot(11509)
    check(TALODDB.guildBankRecord == true and TALODDB.guildTrackRecord == true, "old save with the old default: both on")
    check(ns.GuildBank.Recording() and ns.GuildTrack.Recording(), "and recording")
end

scenarios.guild_records_off_stays_off = function()
    TALODDB = { guildBankRecord = false, guildTrackRecord = false, guildBankRecordOn = true, guildTrackRecordOn = true }
    local ns = boot(11509)
    check(TALODDB.guildBankRecord == false and TALODDB.guildTrackRecord == false, "turned off after the switch: stays off")
    check(not ns.GuildBank.Recording() and not ns.GuildTrack.Recording(), "and not recording")
end
