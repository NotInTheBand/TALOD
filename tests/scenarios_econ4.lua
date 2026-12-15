-- Economy plan step 4 (docs PLAN "Economy plan", Review's briefing econ-briefing.md):
-- correctness part 2. #1 every Gold line says how its kind was told (the game
-- never says why money moved): a window guess, the trade window, a letter or
-- your own action. #6 bids from a result list the game says is not whole are
-- a part (no saving until a complete look). #11 the deposit's minimum is per
-- auction (a non-stacking item is one auction a unit), and posts that paid
-- only the minimum do not set the learned share. Source and age lines: the
-- usual price's own age, Auctionator's day, the loot chat's source, gold per
-- character as of when it was read, the tracker's mailbox read.
local scenarios, T = ...
local check, boot = T.check, T.boot

local DAY = 86400
local function plain(s) return (tostring(s or "")):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end

-- #1: the kind's basis on each line, and in words on the row's tooltip.
scenarios.econ4_kind_basis = function()
    MOCK.items[4001] = { equipLoc = "", stats = {} }
    MOCK.bags[0][1] = MOCK.ItemLink(4001, "Junk")
    MOCK.money = 10000
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(2.2) MOCK.Tick(0.3)
    local c = ns.Economy.Char()
    local function changed() MOCK.FireEvent("PLAYER_MONEY") MOCK.FireEvent("BAG_UPDATE_DELAYED") MOCK.Tick(0.5) end
    MOCK.units.npc = { exists = true, name = "Innkeeper Farley" }
    MOCK.FireEvent("MERCHANT_SHOW")
    MOCK.bags[0][1] = nil
    MOCK.money = MOCK.money + 25
    changed()
    check(c.log[#c.log].kind == "vendor" and c.log[#c.log].kb == "open", "vendor sale: a guess from the open window: " .. tostring(c.log[#c.log].kb))
    MOCK.FireEvent("MERCHANT_CLOSED")
    -- Money moving right after the window closed: still booked to it, and said to be so.
    MOCK.money = MOCK.money - 7
    changed()
    check(c.log[#c.log].kb == "closed", "within the grace after closing: " .. tostring(c.log[#c.log].kb))
    MOCK.Tick(4)
    -- No window at all.
    MOCK.money = MOCK.money + 3
    changed()
    check(c.log[#c.log].kind == "other" and c.log[#c.log].kb == "none", "no window: other, none")
    -- Words on the tooltip; an older line without it says so.
    local got
    local real = ns.Tooltip.Text
    ns.Tooltip.Text = function(_, lines) got = plain(table.concat(lines, "\n")) end
    ns.EconomyUI.EntryTooltip(UIParent, { e = c.log[1], char = "me" })
    local first = got
    ns.EconomyUI.EntryTooltip(UIParent, { e = { t = time(), kind = "vendor", amount = 5 }, char = "me" })
    ns.Tooltip.Text = real
    check(first:find("Kind from: a guess: that window was open", 1, true), "tooltip words: " .. first)
    check(got:find("Kind from: not recorded (an older line)", 1, true), "older line: " .. got)
    -- Packed and read back: the basis survives (it rides in the record's tree).
    local packed = ns.Store.PackRecord(c.log[1], ns.Economy.ENTRY)
    local back = ns.Store.UnpackRecord(packed, ns.Economy.ENTRY)
    check(back and back.kb == "open", "packed and read back: " .. tostring(back and back.kb))
end

-- #6: bids read from a result list that is not whole are a part.
scenarios.econ4_modern_bids_partial = function()
    function GetItemInfo(id)
        if id == 7002 then return "Blue Cloak", nil, 3, 30, 25, "Armor", "Cloth", 1, "INVTYPE_CLOAK", 133762, 500, 4, 1, 2 end
    end
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local Pr, M = ns.Prices, ns.Market
    local now = time()
    Pr.Record(7002, 2000, 2, now - 2 * DAY, 2, "Blue Cloak")
    Pr.Record(7002, 2000, 2, now - DAY, 2)
    local whole = false
    C_AuctionHouse = {
        GetNumItemSearchResults = function() return 2 end,
        GetItemSearchResultInfo = function(_, i)
            if i == 1 then return { quantity = 1, buyoutAmount = 2000, minBid = 900, timeLeft = 0, owners = { "Al" } } end
            return { quantity = 1, buyoutAmount = 1900, timeLeft = 0, owners = { "Cy" } }
        end,
        HasFullItemSearchResults = function() return whole end,
    }
    MOCK.FireEvent("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 7002 })
    local b = Pr.Bids(7002)
    check(b and b.partial, "the game says the list is not whole: the bids are a part")
    local list = M.Bids()
    check(#list == 1 and list[1].saving == nil, "no saving shown against a part: " .. tostring(list[1] and list[1].saving))
    whole = true
    MOCK.FireEvent("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 7002 })
    b = Pr.Bids(7002)
    check(b and not b.partial, "a whole list: complete")
    list = M.Bids()
    check(#list == 1 and list[1].saving == 1000, "saving against the whole list's 1900: " .. tostring(list[1] and list[1].saving))
end

-- #11: the minimum deposit per auction, and minimum posts left out of the share.
scenarios.econ4_deposit_per_auction = function()
    function GetItemInfo(id)
        if id == 7001 then return "Green Ring", nil, 2, 20, 15, "Armor", "Misc", 1, "INVTYPE_FINGER", 133345, 250, 4, 0, 2 end
        if id == 2589 then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
    end
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local D = ns.AuctionDesk
    local floor = D.MinDeposit()
    -- A ring does not stack: 5 rings are 5 auctions, each pays at least the minimum.
    local dep = D.DepositFor(250, 5, 0.05, 7001)
    check(dep == 5 * math.max(floor, 13), "5 rings: 5 minimums: " .. tostring(dep))
    -- Linen stacks: one post, one minimum.
    dep = D.DepositFor(13, 5, 0.05, 2589)
    check(dep == math.max(floor, math.floor(13 * 5 * 0.05 + 0.5)), "5 linen: one post: " .. tostring(dep))
    -- The learned share: posts that paid only the minimum say nothing about it.
    local c = ns.Economy.Char()
    local ring = MOCK.ItemLink(7001, "Green Ring")
    c.auctions = {}
    for i = 1, 5 do c.auctions[i] = { id = i, t = time() - 3600, name = ring, count = 1, deposit = 300, duration = "24 h", status = "listed" } end
    for i = 6, 15 do c.auctions[i] = { id = i, t = time() - 3600, name = ring, count = 1, deposit = floor, duration = "24 h", status = "listed" } end
    ns.Economy.Changed()
    local rate = D.DepositRate()
    check(math.abs(rate - 300 / 250) < 1e-9, "share from the posts over the minimum: " .. tostring(rate))
end

-- Source and age: the usual price's own age, Auctionator's day, the loot chat's source.
scenarios.econ4_source_and_age = function()
    function GetItemInfo(id)
        if id == 2589 then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
    end
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    for _, ago in ipairs({ 22 * DAY, 21 * DAY, 20 * DAY }) do ns.Prices.Record(2589, 30, 20, time() - ago, 4, "Linen Cloth") end
    local p, word = ns.Market.LootChat.AHPrice(2589)
    check(p == 30 and word == "usual, old", "loot chat: an old usual says so: " .. tostring(word))
    -- The Prices tab's Usual row carries its newest look and "old".
    local rows = ns.MarketUI.DetailRows and ns.MarketUI.DetailRows(2589) or nil
    if rows then
        local usual
        for _, r in ipairs(rows) do if r.label == "Usual" then usual = plain(r.text) end end
        check(usual and usual:find("newest", 1, true) and usual:find("old", 1, true), "Usual row: " .. tostring(usual))
    end
    -- Auctionator's price with its day; the loot chat names it.
    Auctionator = { API = { v1 = {
        GetAuctionPriceByItemID = function(_, id) return id == 2589 and 44 or nil end,
        GetAuctionAgeByItemID = function() return 0 end,
    } } }
    p, word = ns.Market.LootChat.AHPrice(2589)
    check(p == 44 and word == "Auctionator", "Auctionator newer: named: " .. tostring(word))
    Auctionator = nil
    -- Gold by character: as of the day it was read.
    local c = ns.Economy.Char("Alt-Realm")
    c.days["2026-12-01"] = { inc = 0, exp = 0, money = 5000 }
    local _, list = ns.Economy.AllCharacters()
    local alt
    for _, row in ipairs(list) do if row[1] == "Alt-Realm" then alt = row end end
    check(alt and alt[3] == "2026-12-01", "an alt's gold carries its day: " .. tostring(alt and alt[3]))
end
