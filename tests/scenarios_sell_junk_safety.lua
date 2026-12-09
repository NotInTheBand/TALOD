-- Sell junk safety (Market.lua, Market.Junk): what a wrong sale would cost
-- the player is kept. Old prices are unknown; items bought back or bought
-- during the visit stay; a deposit learned from posts that paid the minimum
-- never makes a valuable item junk; a refusal that arrives after the call
-- stops it for the session; the chat total counts a sale only once its slot
-- is empty; turning it off stops it; gear whose bound state is unknown stays;
-- "Always sell" never sells a bound item; every sale checks again that a
-- vendor is open and nothing else (cursor, trade, mail, bank, auction) is;
-- a neutral auction house's scan is not this faction's; random-suffix items
-- are not priced by their base item; nothing is used while a spell waits
-- for an item target; a stack that grew at the vendor stays.
local scenarios, T = ...
local check, boot, printed = T.check, T.boot, T.printed

-- name, quality, max stack, sell price, class, bind, equip slot.
local ITEMS = {
    [3300] = { "Rabbit's Foot", 0, 10, 9, 15, 0 },
    [9400] = { "Torn Cloth", 0, 20, 7, 15, 0 },
    [6000] = { "Chipped Figurine", 1, 20, 20, 15, 0 },
    [9700] = { "Old Robe", 2, 1, 300, 4, 2, "INVTYPE_ROBE" },     -- green BoE
    [9800] = { "Worn Boots", 2, 1, 300, 4, 2, "INVTYPE_FEET" },   -- green BoE (equipped once = soulbound)
    [9801] = { "Bound Belt", 2, 1, 100, 4, 1, "INVTYPE_WAIST" },  -- green BoP
    [9701] = { "Old Trinket", 1, 1, 300, 15, 0 },                 -- white, not gear
    [9900] = { "Iron Idol", 1, 20, 50, 15, 0 },                     -- the AH pays 4x the vendor price
    [9010] = { "Pebble", 1, 20, 1, 15, 0 },                    -- cheap stack (posts paid the minimum)
    [9020] = { "Tin Charm", 1, 20, 25, 15, 0 },                      -- the AH pays a little under the vendor
    [9030] = { "Copper Charm", 1, 20, 25, 15, 0 },                   -- the same
}

local function link(id, suffix)
    return "|cff9d9d9d|Hitem:" .. id .. "::::::" .. (suffix or "") .. "::20:::::|h[" .. ITEMS[id][1] .. "]|h|r"
end
local function put(slot, id, n, suffix)
    MOCK.bags[0][slot] = link(id, suffix)
    MOCK.bagCounts["0:" .. slot] = n or 1
end

-- The vendor: a sale takes the item now and pays on the next tick.
-- MOCK.vendorRefuseLate: the game's refusal arrives a frame after the call.
-- MOCK.vendorDrop(bag, slot) -> true: dropped unseen. MOCK.moneyFirst: the
-- money arrives before the bag shows the item gone.
local function vendor()
    MOCK.sold = {}
    C_Container.UseContainerItem = function(bag, slot)
        MOCK.usedItems[#MOCK.usedItems + 1] = { bag, slot }
        if MOCK.vendorRefuseLate then
            C_Timer.After(0, function() MOCK.FireEvent("ADDON_ACTION_FORBIDDEN", ADDON_NAME, "UseContainerItem()") end)
            return
        end
        if MOCK.vendorDrop and MOCK.vendorDrop(bag, slot) then return end
        local l = MOCK.bags[bag] and MOCK.bags[bag][slot]
        if not l then return end
        local id = tonumber(l:match("item:(%d+)"))
        local n = MOCK.bagCounts[bag .. ":" .. slot] or 1
        MOCK.sold[#MOCK.sold + 1] = id
        local function take() MOCK.bags[bag][slot], MOCK.bagCounts[bag .. ":" .. slot] = nil, nil end
        local function pay()
            -- MOCK.vendorPay(bag, slot, id, n): what the vendor pays (a damaged item pays less).
            MOCK.money = MOCK.money + (MOCK.vendorPay and MOCK.vendorPay(bag, slot, id, n) or ITEMS[id][4] * n)
            MOCK.FireEvent("PLAYER_MONEY")
        end
        if MOCK.moneyFirst then
            pay()
            C_Timer.After(0, function() C_Timer.After(0, function() take() MOCK.FireEvent("BAG_UPDATE_DELAYED") end) end)
            return
        end
        take()
        C_Timer.After(0, function() pay() MOCK.FireEvent("BAG_UPDATE_DELAYED") end)
    end
end

local function setup(iface)
    MOCK.bags[0] = {}
    MOCK.money = 10000
    vendor()
    function GetItemInfo(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it[1], link(id), it[2], 10, 1, "", "", it[3], it[7] or "", 134000 + id, it[4], it[5], 0, it[6]
    end
    MerchantFrame = CreateFrame("Frame", "MerchantFrame", UIParent)
    local ns = boot(iface)
    -- Whites are weighed too: the player chose Gray and white (Gray only is the default).
    TALODDB.sellJunkQuality = "white"
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    TALODDB.sellJunk = true
    TALODDB.ahFullScanDone = { [ns.Prices.RealmKey()] = time() - 3600 }
    TALODDB.ahScanLog = {}
    return ns
end
local function ticks(n) for _ = 1, n or 1 do MOCK.Tick(0.25) end end
local function plain(s)
    s = tostring(s or "")
    s = s:gsub("|T[^|]*GoldIcon[^|]*|t", "g"):gsub("|T[^|]*SilverIcon[^|]*|t", "s"):gsub("|T[^|]*CopperIcon[^|]*|t", "c")
    return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function soldLine()
    for i = #MOCK.prints, 1, -1 do
        local l = plain(MOCK.prints[i])
        if l:find("junk item") then return l end
    end
end
local function tipLines(ns, id)
    local out = {}
    local add = GameTooltip.AddDoubleLine
    GameTooltip.AddDoubleLine = function(_, l, r) out[#out + 1] = { l = tostring(l), r = plain(tostring(r)) } end
    ns.Tooltip.ItemLines(GameTooltip, id)
    GameTooltip.AddDoubleLine = add
    local keep, on = {}, false
    for _, e in ipairs(out) do
        if e.l == "Junk" or e.l == "Keep" then on = true elseif e.l ~= " " then on = false end
        if on then keep[#keep + 1] = (e.l == " " and "" or (e.l .. " | ")) .. e.r end
    end
    return table.concat(keep, " || ")
end
-- A client that says whether a bag item is bound (bound: { ["bag:slot"] = true }).
local function canTellBound(bound)
    ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }
    C_Item.IsBound = function(loc) return (bound or {})[loc.bag .. ":" .. loc.slot] == true end
end

---------------------------------------------------------------------------
-- 1. Old prices
---------------------------------------------------------------------------
scenarios.sell_junk_stale_price = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    canTellBound()
    -- Last seen on the AH 90 days ago, not in today's full scan: unknown, never sold.
    ns.Prices.Record(9701, 280, 1, time() - 90 * 86400, 1, "Old Trinket")
    local v, info = J.Classify(9701, { units = 1 })
    check(v == "unknown" and info.why == "price too old", "a 90-day-old price is unknown: " .. tostring(v) .. " " .. tostring(info.why))
    check(tipLines(ns, 9701):find("Junk | ? || price too old", 1, true), "tooltip: ? price too old: " .. tipLines(ns, 9701))
    put(1, 9701, 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(30) MOCK.FireEvent("MERCHANT_CLOSED")
    check(#MOCK.sold == 0, "never sold: " .. #MOCK.sold)
    -- Older than the last full scan (by more than its read), but within the hours: still too old.
    TALODDB.ahFullScanDone[ns.Prices.RealmKey()] = time() - 600
    ns.Prices.Record(9020, 24, 20, time() - 3 * 3600, 3, "Tin Charm")
    check((J.Classify(9020, { units = 20 })) == "unknown", "older than the last full scan: unknown")
    -- Seen in that scan: the rule decides.
    ns.Prices.Record(9020, 24, 20, time() - 600, 3, "Tin Charm")
    check((J.Classify(9020, { units = 20 })) == "junk", "fresh price: the rule decides")
    -- Older than sellJunkScanHours (no scan known): unknown.
    TALODDB.ahFullScanDone = {}
    TALODDB.sellJunkScanHours = 2
    ns.Prices.Record(9030, 24, 20, time() - 3 * 3600, 3, "Copper Charm")
    check((J.Classify(9030, { units = 20 })) == "unknown", "older than the scan hours: unknown")
    TALODDB.sellJunkScanHours = 4
    check((J.Classify(9030, { units = 20 })) == "junk", "within the scan hours (no scan known): the rule decides")
    TALODDB.sellJunkScanHours = 12
    TALODDB.ahFullScanDone = { [ns.Prices.RealmKey()] = time() - 3600 }
    -- Only an Auctionator price, older than the scan: unknown; a fresh one decides.
    local old = ns.Prices.Get
    ns.Prices.Get = function(id) if id == 9900 then return 30, time() - 5 * 86400, "auctionator" end return old(id) end
    check((J.Classify(9900, { units = 1 })) == "unknown", "an old Auctionator price: unknown")
    ns.Prices.Get = function(id) if id == 9900 then return 30, time() - 60, "auctionator" end return old(id) end
    check((J.Classify(9900, { units = 1 })) == "junk", "a fresh Auctionator price decides")
    -- Flagged stale by SaleValue: unknown.
    ns.Prices.Get = function(id) if id == 9900 then return 30, nil, "auctionator" end return old(id) end
    check((J.Classify(9900, { units = 1 })) == "unknown", "a price of unknown age: unknown")
    ns.Prices.Get = old
    -- A grey with an old price saying the AH pays more: kept (unknown), never junk.
    ns.Prices.Record(3300, 500, 5, time() - 30 * 86400, 1, "Rabbit's Foot")
    check((J.Classify(3300, { units = 5 })) == "unknown", "grey, old price above the vendor: kept")
    -- A grey with an old price under the vendor: the "never seen" setting decides.
    ns.Prices.Record(9400, 2, 5, time() - 30 * 86400, 1, "Torn Cloth")
    check((J.Classify(9400, { units = 1 })) == "junk", "grey, old price under the vendor, setting on: junk")
    TALODDB.sellJunkGrayNoData = false
    check((J.Classify(9400, { units = 1 })) == "unknown", "setting off: unknown")
end

---------------------------------------------------------------------------
-- 2 + 3. Only what was in the bags when the vendor opened
---------------------------------------------------------------------------
scenarios.sell_junk_buyback = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    for s = 1, 6 do put(s, 9400, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW")
    ticks(3)
    check(#MOCK.sold >= 1 and MOCK.bags[0][1] == nil, "slot 1 sold first: " .. #MOCK.sold)
    -- The player buys it back (it lands in slot 1 again).
    MOCK.money = MOCK.money - 7
    MOCK.FireEvent("PLAYER_MONEY")
    put(1, 9400, 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    ticks(60)
    check(MOCK.bags[0][1] ~= nil, "bought back during the visit: stays")
    MOCK.FireEvent("MERCHANT_CLOSED")
    ticks(10)
    -- Kept for the session: the next visit leaves it too.
    MOCK.usedItems = {}
    MOCK.FireEvent("MERCHANT_SHOW") ticks(30) MOCK.FireEvent("MERCHANT_CLOSED")
    check(MOCK.bags[0][1] ~= nil and #MOCK.usedItems == 0, "kept at the next visit")
    local v, info = J.Classify(9400, { units = 1 })
    check(v == "keep" and info.why:find("bought it back", 1, true), "verdict: " .. tostring(v) .. " " .. tostring(info.why))
    check(tipLines(ns, 9400):find("Never sell", 1, true), "tooltip offers Never sell: " .. tipLines(ns, 9400))
    -- The game's buyback button: whatever comes back is kept for the session.
    local idx = 1
    function GetBuybackItemLink(i) return i == idx and link(3300) or nil end
    BuybackItem = BuybackItem or function() end
    J.HookBuyback()
    BuybackItem(1)
    check((J.Classify(3300, { units = 1 })) == "keep", "bought back with the game's button: kept")
end

scenarios.sell_junk_bought_midrun = function()
    local ns = setup(16001)
    for s = 1, 4 do put(s, 9400, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW")
    ticks(1)
    -- Bought from the vendor: lands in a new slot.
    put(10, 3300, 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    ticks(60)
    check(MOCK.bags[0][10] ~= nil, "an item that arrived after the vendor opened is not sold in that visit")
    check(not MOCK.bags[0][1] and not MOCK.bags[0][4], "the junk present at the start sold")
    MOCK.FireEvent("MERCHANT_CLOSED")
    -- A slot present at the start whose item changed: the new item stays.
    MOCK.bags[0] = {}
    for s = 1, 4 do put(s, 9400, 1) end
    MOCK.FireEvent("MERCHANT_SHOW")
    ticks(1)
    put(4, 3300, 1)
    ticks(60)
    check(MOCK.bags[0][4] == link(3300), "a new item in an old slot stays")
    MOCK.FireEvent("MERCHANT_CLOSED")
end

---------------------------------------------------------------------------
-- 4. Learned deposit
---------------------------------------------------------------------------
scenarios.sell_junk_learned_floor = function()
    local ns = setup(11509)
    canTellBound()
    local c = { log = {}, days = {}, auctions = {} }
    -- Five posts of 20 Pebble (vendor 1c) that each paid 100c (a 1 s minimum).
    for i = 1, 5 do
        c.auctions[i] = { id = i, t = time() - 600 * i, name = MOCK.ItemLink(9010, "Pebble"), count = 20, buyout = 400,
            deposit = 100, duration = "2 h", status = "listed" }
    end
    TALODDB.economy = TALODDB.economy or {}
    TALODDB.economy[ns.Gear.CharKey()] = c
    ns.Market.InvalidateSales() ns.Data.Forget("desk:deposit")
    ns.Prices.Record(9900, 200, 20, time() - 600, 3, "Iron Idol")
    local v, info = ns.Market.Junk.Classify(9900, { units = 1 })
    check(v == "keep", "Iron Bar (AH 4x the vendor) stays: " .. tostring(v) .. " deposit " .. tostring(info.deposit) .. " " .. tostring(info.depositFrom))
    check((info.deposit or 0) < 50, "deposit not inflated by minimum posts: " .. tostring(info.deposit))
    -- Posts above the minimum still teach the rate: 3 posts of 20 Chipped Figurine paying 3s.
    for i = 6, 8 do
        c.auctions[i] = { id = i, t = time() - 600 * i, name = MOCK.ItemLink(6000, "Chipped Figurine"), count = 20, buyout = 500,
            deposit = 300, duration = "2 h", status = "listed" }
    end
    ns.Market.InvalidateSales() ns.Data.Forget("desk:deposit")
    local rate, n = ns.AuctionDesk.JunkDepositRate()
    check(n == 3 and math.abs(rate - 300 / 400) < 1e-6, "rate from the posts over the minimum: " .. tostring(rate) .. " n " .. tostring(n))
    local _, nAll = ns.AuctionDesk.DepositRate()
    check(nAll == 8, "plans still count every post: " .. tostring(nAll))
end

---------------------------------------------------------------------------
-- 5. A refusal after the call returns
---------------------------------------------------------------------------
scenarios.sell_junk_refused_late = function()
    local ns = setup(16001)
    for s = 1, 4 do put(s, 9400, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.vendorRefuseLate = true
    MOCK.prints = {}
    MOCK.FireEvent("MERCHANT_SHOW") ticks(80) MOCK.FireEvent("MERCHANT_CLOSED")
    local first = #MOCK.usedItems
    MOCK.FireEvent("MERCHANT_SHOW") ticks(80) MOCK.FireEvent("MERCHANT_CLOSED")
    check(first == 1 and #MOCK.usedItems == first, "a late refusal stops it for the session: " .. first .. " then " .. #MOCK.usedItems)
    check(ns.Market.Junk.state.refused, "refused for the session")
    local n = 0
    for _, l in ipairs(MOCK.prints) do if l:find("does not let") then n = n + 1 end end
    check(n == 1, "the one line: " .. n)
    check(not printed("vendor took nothing"), "no other line")
    -- Another addon's refusal is not ours.
    MOCK.vendorRefuseLate = nil
end

---------------------------------------------------------------------------
-- 6. Money
---------------------------------------------------------------------------
scenarios.sell_junk_money_overclaim = function()
    local ns = setup(11509)
    local J = ns.Market.Junk
    put(1, 3300, 5)   -- 45c
    put(2, 9400, 3)   -- 21c, dropped by the server
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.vendorDrop = function(bag, slot) return slot == 2 end
    MOCK.prints = {}
    MOCK.FireEvent("MERCHANT_SHOW")
    ticks(3)
    -- Another addon sells something for 21c.
    MOCK.money = MOCK.money + 21
    MOCK.FireEvent("PLAYER_MONEY")
    ticks(80)
    MOCK.vendorDrop = nil
    local line = soldLine()
    check(J.last.received == 45, "only our 45c: " .. tostring(J.last.received))
    check(line and line:find("5 junk items sold for 45c", 1, true) and line:find("(3 the vendor did not take)", 1, true),
        "no unit both sold and stayed: " .. tostring(line))
    check(#J.session == 1, "the session list holds only what sold: " .. #J.session)
    MOCK.FireEvent("MERCHANT_CLOSED")
    -- The money arrives before the bag shows the item gone: still counted.
    MOCK.bags[0] = {}
    put(1, 3300, 2) put(2, 9400, 1)
    MOCK.moneyFirst = true
    MOCK.prints = {}
    MOCK.FireEvent("MERCHANT_SHOW")
    ticks(80)
    MOCK.moneyFirst = nil
    check(J.last.received == 25 and soldLine() and soldLine():find("3 junk items sold for 25c", 1, true),
        "money before the bag: " .. tostring(J.last.received) .. " " .. tostring(soldLine()))
    MOCK.FireEvent("MERCHANT_CLOSED")
end

---------------------------------------------------------------------------
-- 7. Turned off during a sale
---------------------------------------------------------------------------
scenarios.sell_junk_off_midrun = function()
    local ns = setup(16001)
    for s = 1, 10 do put(s, 9400, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW")
    ticks(2)
    local n = #MOCK.usedItems
    check(n > 0, "started")
    TALODDB.sellJunk = false
    ticks(60)
    check(#MOCK.usedItems == n, "turning it off stops the sale: " .. n .. " then " .. #MOCK.usedItems)
    check(not ns.Market.Junk.Running(), "no sale running")
    MOCK.FireEvent("MERCHANT_CLOSED")
end

---------------------------------------------------------------------------
-- 8 + 9. Bound
---------------------------------------------------------------------------
scenarios.sell_junk_bound_unknown = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    ns.Prices.Record(9800, 50, 1, time() - 600, 3, "Worn Boots")
    put(1, 9800, 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    -- Unmarked green gear is kept by its kind before anything else.
    check(select(2, J.Classify(9800, { units = 1 })).why == "gear you could use", "green gear: kept by its kind")
    J.SetMark(9800, "always")
    -- No C_Item.IsBound (Classic Era): gear that may be bound stays, marked or not.
    local v, info = J.Classify(9800, { units = 1, bag = 0, slot = 1, facts = J.SlotFacts(0, 1) })
    check(v == "keep" and info.why:find("may be bound", 1, true), "bound state unknown: kept: " .. tostring(v) .. " " .. tostring(info.why))
    check((J.Classify(9800, { units = 1 })) == "keep", "tooltip verdict too")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(30) MOCK.FireEvent("MERCHANT_CLOSED")
    check(#MOCK.sold == 0, "not sold")
    -- Not gear (no equip slot, not armor or weapon): the rule decides.
    ns.Prices.Record(9020, 22, 20, time() - 600, 3, "Tin Charm")
    check((J.Classify(9020, { units = 20 })) == "junk", "not gear: the rule decides")
    -- A client that says: unbound -> the rule; bound -> kept.
    canTellBound({ ["0:2"] = true })
    put(2, 9800, 1)
    check((J.Classify(9800, { units = 1, bag = 0, slot = 1, facts = J.SlotFacts(0, 1) })) == "junk", "known unbound, marked by hand: sold")
    check((J.Classify(9800, { units = 1, bag = 0, slot = 2, facts = J.SlotFacts(0, 2) })) == "keep", "known bound: kept")
    J.SetMark(9800, nil)
end

scenarios.sell_junk_always_bound = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    canTellBound({ ["0:1"] = true })
    J.SetMark(9801, "always")
    check((J.Classify(9801, { units = 1 })) == "keep", "Always sell never sells a bound green (BoP)")
    put(1, 9800, 1)
    J.SetMark(9800, "always")
    check((J.Classify(9800, { units = 1, bag = 0, slot = 1, facts = J.SlotFacts(0, 1) })) == "keep", "nor one bound since")
    C_Item.IsBound, ItemLocation = nil, nil
    check((J.Classify(9800, { units = 1, bag = 0, slot = 1, facts = J.SlotFacts(0, 1) })) == "keep", "nor gear that may be bound")
    -- On a grey or a white it still sells whatever the AH pays.
    J.SetMark(6000, "always")
    ns.Prices.Record(6000, 900, 20, time() - 600, 3, "Chipped Figurine")
    check((J.Classify(6000, { units = 20 })) == "junk", "Always sell on a white: sold")
    local menu = J.ItemMenu(9801)
    local tip = table.concat(menu.items[1].tooltip, " ")
    check(tip:find("Sold whatever its kind or quality (a conjured item only once you confirm it, see chat). Applies to every copy. Never from quiver, ammo, soul or profession bags.", 1, true),
        "the menu says plainly what Always sell does: " .. tip)
end

---------------------------------------------------------------------------
-- 10. Second gate before every sale
---------------------------------------------------------------------------
scenarios.sell_junk_second_gate = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    local function fill() MOCK.bags[0] = {} for s = 1, 6 do put(s, 9400, 1) end MOCK.FireEvent("BAG_UPDATE_DELAYED") end
    -- The vendor window went away without its close event: stops.
    fill()
    MOCK.FireEvent("MERCHANT_SHOW")
    ticks(2)
    local n = #MOCK.usedItems
    MerchantFrame:Hide()
    ticks(40)
    check(#MOCK.usedItems == n and not J.Running(), "no vendor window: stopped: " .. n .. " then " .. #MOCK.usedItems)
    MOCK.FireEvent("MERCHANT_CLOSED")
    MerchantFrame:Show()
    -- The game says no merchant interaction: nothing used.
    fill()
    MOCK.usedItems = {}
    C_PlayerInteractionManager = { IsInteractingWithNpcOfType = function() return false end }
    MOCK.FireEvent("MERCHANT_SHOW") ticks(30) MOCK.FireEvent("MERCHANT_CLOSED")
    check(#MOCK.usedItems == 0, "no merchant interaction: nothing used")
    C_PlayerInteractionManager = { IsInteractingWithNpcOfType = function(kind) return kind == (Enum and Enum.PlayerInteractionType
        and Enum.PlayerInteractionType.Merchant or 5) end }
    -- An item on the cursor: nothing used.
    MOCK.cursor = { item = 6000 }
    MOCK.FireEvent("MERCHANT_SHOW") ticks(30) MOCK.FireEvent("MERCHANT_CLOSED")
    check(#MOCK.usedItems == 0, "item on the cursor: nothing used")
    MOCK.cursor = nil
    -- A trade, mail, bank or auction window open: nothing used (the item would go there).
    for _, name in ipairs({ "TradeFrame", "SendMailFrame", "BankFrame", "AuctionFrame" }) do
        _G[name] = CreateFrame("Frame", name, UIParent)
        MOCK.FireEvent("MERCHANT_SHOW") ticks(30) MOCK.FireEvent("MERCHANT_CLOSED")
        check(#MOCK.usedItems == 0, name .. " open: nothing used")
        _G[name]:Hide()
    end
    -- All clear: sells.
    MOCK.FireEvent("MERCHANT_SHOW") ticks(40) MOCK.FireEvent("MERCHANT_CLOSED")
    local left = 0
    for s = 1, 6 do if MOCK.bags[0][s] then left = left + 1 end end
    check(left == 0 and #MOCK.usedItems > 0, "all clear: sells, left " .. left)
    C_PlayerInteractionManager = nil
end

---------------------------------------------------------------------------
-- 11. Neutral auction house, EllesmereUI's setting, random suffixes
---------------------------------------------------------------------------
scenarios.sell_junk_neutral_house = function()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local rows = { { "Salt", 10, 300, 4289 } }
    C_AuctionHouse = {
        SendSearchQuery = function() end,
        MakeItemKey = function(id) return { itemID = id } end,
        ReplicateItems = function() end,
        GetNumReplicateItems = function() return #rows end,
        GetReplicateItemInfo = function(i)
            local r = rows[i + 1]
            if not r then return nil end
            return r[1], nil, r[2], nil, nil, nil, nil, nil, nil, r[3], nil, nil, nil, nil, nil, nil, r[4]
        end,
    }
    AuctionHouseFrame = CreateFrame("Frame", "AuctionHouseFrame", UIParent)
    local H = ns.AHHelper
    local function scan()
        TALODDB.ahFullScan = {}
        H.FullScan()
        MOCK.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
        for _ = 1, 15 do MOCK.Tick(0.3) end
        MOCK.RunTimers() MOCK.RunTimers()
    end
    -- A goblin auctioneer (a faction that is not yours): the neutral house.
    MOCK.units.npc = { exists = true, name = "Auctioneer Beardo", faction = "Steamwheedle Cartel" }
    MOCK.FireEvent("AUCTION_HOUSE_SHOW") MOCK.RunTimers()
    scan()
    check(H.LastFullScan() == nil, "a neutral house scan is not this faction's: " .. tostring(H.LastFullScan()))
    local neutral = H.HouseKey()
    check(neutral:find("Neutral", 1, true) and H.LastFullScan(neutral) == time(), "kept under the neutral house: " .. tostring(neutral))
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")
    -- No faction said: in Tanaris (Gadgetzan) it is the neutral house; in a city, yours.
    MOCK.units.npc = { exists = true, name = "Auctioneer Beardo" }
    local map = MOCK.mapID
    MOCK.mapID = 1446
    check(H.HouseKey() == neutral, "no faction said, in Tanaris: neutral")
    MOCK.mapID = 1453
    check(H.HouseKey() == ns.Prices.RealmKey(), "no faction said, in a city: this faction's")
    MOCK.mapID = map
    -- This faction's auctioneer: counts.
    MOCK.units.npc = { exists = true, name = "Auctioneer Fitch", faction = "Alliance" }
    MOCK.FireEvent("AUCTION_HOUSE_SHOW") MOCK.RunTimers()
    MOCK.time = MOCK.time + 1000
    scan()
    check(H.LastFullScan() == time(), "this faction's house counts")
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")
    C_AuctionHouse = nil
end

scenarios.sell_junk_clash_known_path = function()
    -- EllesmereUI keeps its auto-sell in EllesmereUIDB.autoSellJunk; nothing else is read.
    EllesmereUIDB = { autoSellJunk = true }
    local ns = setup(16001)
    local J = ns.Market.Junk
    check(J.OtherAutoSell() == true, "its setting read")
    EllesmereUIDB = { autoSellJunk = false }
    check(J.OtherAutoSell() == false, "off there")
    EllesmereUIDB = { profiles = { Default = { bags = { autoSellJunk = true } } } }
    EllesmereUIBagsDB = { sellJunk = true }
    check(J.OtherAutoSell() ~= true, "other paths are not walked")
    EllesmereUIDB, EllesmereUIBagsDB = nil, nil
    check(J.OtherAutoSell() == nil, "not there: unknown")
end

scenarios.sell_junk_random_suffix = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    canTellBound()
    ns.Prices.Record(9700, 50, 1, time() - 600, 3, "Old Robe")
    put(1, 9700, 1, "1199")   -- "of the Monkey"
    put(2, 9700, 1)           -- no suffix
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(40) MOCK.FireEvent("MERCHANT_CLOSED")
    check(MOCK.bags[0][1] ~= nil, "a random-suffix item is not priced by its base item: kept")
    check(MOCK.bags[0][2] ~= nil, "the plain one: green gear you could use, kept")
    check(J.Classify(9700, { units = 1, link = "|Hitem:9700::::::1199::20:::::|h" }) == "keep", "kept by its kind")
end

---------------------------------------------------------------------------
-- 12. A spell waiting for an item target; stacks grown at the vendor
---------------------------------------------------------------------------
-- A spell waiting for its item target (Disenchant, an enchant, a stone, a
-- poison): "using" a bag item would put the spell on it. Nothing is used,
-- and the sale stops.
scenarios.sell_junk_spell_targeting = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    for s = 1, 4 do put(s, 9400, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.usedItems = {}
    local targeting = true
    SpellIsTargeting = function() return targeting end
    MOCK.FireEvent("MERCHANT_SHOW") ticks(30)
    check(#MOCK.usedItems == 0 and not J.Running(), "a spell waiting for a target: nothing used: " .. #MOCK.usedItems)
    MOCK.FireEvent("MERCHANT_CLOSED")
    -- It starts waiting during the sale: the sale stops before the next use.
    targeting = false
    MOCK.FireEvent("MERCHANT_SHOW") ticks(1)
    local n = #MOCK.usedItems
    targeting = true
    ticks(30)
    check(#MOCK.usedItems == n and not J.Running(), "targeting mid-sale: stopped after " .. n)
    MOCK.FireEvent("MERCHANT_CLOSED")
    -- A spell on the cursor: the same.
    targeting = false
    CursorHasSpell = function() return true end
    MOCK.usedItems = {}
    MOCK.bags[0] = {} for s = 1, 4 do put(s, 9400, 1) end
    MOCK.FireEvent("MERCHANT_SHOW") ticks(30) MOCK.FireEvent("MERCHANT_CLOSED")
    check(#MOCK.usedItems == 0, "a spell on the cursor: nothing used")
    CursorHasSpell, SpellIsTargeting = nil, nil
end

-- Units bought at the vendor that the game stacks onto a junk stack: that
-- stack is kept (it holds what you just bought), and the chat line says so.
scenarios.sell_junk_stack_grew = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    put(1, 9400, 3)
    for s = 2, 6 do put(s, 9400, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW")
    -- Bought 2 more before the first sale reached slot 1: they merge into it.
    MOCK.bagCounts["0:1"] = 5
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    ticks(80)
    check(MOCK.bags[0][1] ~= nil and MOCK.bagCounts["0:1"] == 5, "the stack that grew stays")
    local left = 0
    for s = 2, 6 do if MOCK.bags[0][s] then left = left + 1 end end
    check(left == 0, "the rest sold, left " .. left)
    MOCK.FireEvent("MERCHANT_CLOSED")
    ticks(10)
    check(soldLine() and plain(soldLine()):find("5 kept: you added to the stack", 1, true), "said: " .. plain(soldLine()))
end

-- A stack split during the visit and then grown again (bought units merged
-- in) never sells: the lowest count seen is the one compared.
scenarios.sell_junk_shrink_then_grow = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    put(1, 9400, 5)
    for s = 2, 4 do put(s, 3300, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW")
    -- Split 2 off (into a slot that was empty) and hold the stack meanwhile.
    MOCK.bagCounts["0:1"] = 3
    put(9, 9400, 2)
    MOCK.bagLocked["0:1"] = true
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    for _ = 1, 80 do
        ticks(1)
        if J.Run() and J.Run().count == 3 then break end
    end
    check(J.Run() and J.Run().count == 3, "re-counted with the split stack")
    -- Bought 2 back: they merge into it.
    MOCK.bagCounts["0:1"] = 5
    MOCK.bagLocked["0:1"] = nil
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    ticks(80)
    check(MOCK.bags[0][1] ~= nil and MOCK.bagCounts["0:1"] == 5, "the stack that grew back stays")
    check(MOCK.bags[0][9] ~= nil, "the split-off part was not there at the start: stays")
    MOCK.FireEvent("MERCHANT_CLOSED")
    ticks(10)
    check(soldLine() and plain(soldLine()):find("5 kept: you added to the stack", 1, true), "said: " .. plain(soldLine()))
end

-- A slot whose count the game does not say: kept, and the chat line says so.
scenarios.sell_junk_count_unknown = function()
    setup(16001)
    local info = C_Container.GetContainerItemInfo
    local noCount = { ["0:1"] = true, ["0:2"] = true }
    C_Container.GetContainerItemInfo = function(bag, slot)
        local t = info(bag, slot)
        if t and noCount[bag .. ":" .. slot] then t.stackCount = nil end
        return t
    end
    put(1, 9400, 4)
    put(2, 9400, 3)
    for s = 3, 4 do put(s, 3300, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW")
    -- Slot 2's count shows after the start: still unknown when it began.
    noCount["0:2"] = nil
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    ticks(80)
    check(MOCK.bags[0][1] ~= nil, "count never said: kept")
    check(MOCK.bags[0][2] ~= nil, "count unknown at the start: kept")
    check(MOCK.bags[0][3] == nil and MOCK.bags[0][4] == nil, "the rest sold")
    MOCK.FireEvent("MERCHANT_CLOSED")
    ticks(10)
    local l = plain(soldLine())
    check(l:find("kept: count unknown", 1, true) and not l:find("added to the stack", 1, true), "said: " .. l)
end

-- Classic Era: a price read at a neutral (goblin) auction house is kept
-- under that house, never under your faction, so Sell junk never sells on it.
scenarios.sell_junk_neutral_prices = function()
    local ns = setup(11509)
    local J, P = ns.Market.Junk, ns.Prices
    AuctionHouseFrame = AuctionHouseFrame or CreateFrame("Frame", "AuctionHouseFrame", UIParent)
    -- Your faction's house: Tin Charm 40c (the vendor pays 25c): kept.
    P.Record(9020, 40, 20, time() - 1800, 3, "Tin Charm")
    check((J.Classify(9020, { units = 20 })) == "keep", "faction price 40c: kept")
    -- A goblin auctioneer: 22c there.
    MOCK.units.npc = { exists = true, name = "Auctioneer Beardo", faction = "Steamwheedle Cartel" }
    MOCK.FireEvent("AUCTION_HOUSE_SHOW") MOCK.RunTimers()
    local house = ns.AHHelper.HouseKey()
    check(house ~= P.RealmKey(), "a neutral house: " .. tostring(house))
    P.Record(9020, 22, 20, time(), 3, "Tin Charm")
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")
    MOCK.units.npc = nil
    check(P.Get(9020) == 40, "your faction's price stays 40c: " .. tostring(P.Get(9020)))
    check(TALODDB.prices[house] and TALODDB.prices[house][9020], "kept under the neutral house")
    check((J.Classify(9020, { units = 20 })) == "keep", "still kept")
    put(1, 9020, 20)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW")
    ticks(40)
    MOCK.FireEvent("MERCHANT_CLOSED")
    check(MOCK.bags[0][1] ~= nil, "nothing sold on the neutral price")
end

-- A post whose length cannot be read never teaches Sell junk's deposit (it
-- is not taken as the usual length); a bare "3" saved on WoW Forever is the
-- game's 48 h code, not 3 hours.
scenarios.sell_junk_deposit_duration = function()
    local ns = setup(16001)
    local c = { log = {}, days = {}, auctions = {} }
    c.auctions[1] = { id = 1, t = time() - 600, name = MOCK.ItemLink(9010, "Pebble"), count = 20, buyout = 400,
        deposit = 1, duration = "24 h", status = "listed" }
    for i = 2, 4 do
        c.auctions[i] = { id = i, t = time() - 600 * i, name = MOCK.ItemLink(6000, "Chipped Figurine"), count = 20, buyout = 500,
            deposit = 300, duration = "?", status = "listed" }
    end
    TALODDB.economy = TALODDB.economy or {}
    TALODDB.economy[ns.Gear.CharKey()] = c
    ns.Market.InvalidateSales() ns.Data.Forget("desk:deposit")
    local _, n = ns.AuctionDesk.JunkDepositRate()
    check(n == 0, "unreadable lengths teach nothing: " .. tostring(n))
    check(select(2, ns.Market.Junk.Deposit(6000, 20)) == "formula", "the formula for the chosen length")
    -- The game's code "3" (48 h on Forever).
    for i = 2, 4 do c.auctions[i].duration = "3" end
    ns.Market.InvalidateSales() ns.Data.Forget("desk:deposit")
    local _, n3, hourly = ns.AuctionDesk.JunkDepositRate()
    check(n3 == 3 and hourly and math.abs(hourly - (300 / 400) / 48) < 1e-9,
        "\"3\" is 48 h: " .. tostring(n3) .. " " .. tostring(hourly))
end

-- A damaged item pays less than its sell price: the chat line still counts
-- it (its slot emptied) with what the game paid.
scenarios.sell_junk_damaged_payout = function()
    setup(16001)
    put(1, 9400, 1)
    put(2, 3300, 1)
    MOCK.vendorPay = function(bag, slot, id, n) if slot == 2 then return 6 end end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW")
    ticks(40)
    MOCK.FireEvent("MERCHANT_CLOSED")
    ticks(20)
    MOCK.vendorPay = nil
    check(MOCK.bags[0][1] == nil and MOCK.bags[0][2] == nil, "both sold")
    local l = plain(soldLine())
    check(l:find("2 junk items sold for 13c", 1, true), "said: " .. l)
end

---------------------------------------------------------------------------
-- The Auditor's r33 findings, as worded (mockups r33-junk-3 / -4 / -5)
---------------------------------------------------------------------------
-- r33-junk-3 (Classic Era): a price read at a neutral (goblin) auction house
-- is not filed in your faction's table with a fresh time, so a faction full
-- scan's 40c is not replaced by Gadgetzan's 22c and nothing is sold on it.
scenarios.sell_junk_r33_neutral_fresh_time = function()
    local ns = setup(11509)
    local J, P = ns.Market.Junk, ns.Prices
    AuctionHouseFrame = AuctionHouseFrame or CreateFrame("Frame", "AuctionHouseFrame", UIParent)
    TALODDB.ahFullScanDone[P.RealmKey()] = time() - 7200
    P.Record(9030, 40, 200, time() - 7300, 10, "Copper Charm")
    local before = TALODDB.prices[P.RealmKey()][9030]
    local t0 = before and before.t
    check(t0 and (J.Classify(9030, { units = 20 })) == "keep", "faction price 40c: kept")
    -- At Gadgetzan; the game does not say the auctioneer's faction.
    C_Map = C_Map or {}
    local map = C_Map.GetBestMapForUnit
    C_Map.GetBestMapForUnit = function() return 1446 end
    MOCK.FireEvent("AUCTION_HOUSE_SHOW") MOCK.RunTimers()
    P.Record(9030, 22, 5, time() - 60, 1, "Copper Charm")
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")
    C_Map.GetBestMapForUnit = map
    local e = TALODDB.prices[P.RealmKey()][9030]
    check(e.p == 40 and e.t == t0, "your faction's table: price and time unchanged: " .. tostring(e.p) .. " " .. tostring(e.t - t0))
    check((J.Classify(9030, { units = 20 })) == "keep", "still kept")
    put(1, 9030, 20)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(40) MOCK.FireEvent("MERCHANT_CLOSED")
    check(MOCK.bags[0][1] ~= nil, "nothing sold on the neutral price")
end

-- r33-junk-4: the learned deposit share is taken for Sell junk's chosen
-- length, never your posts' usual length. Era, 24 h posts at a 45% share:
-- with their length unreadable they teach nothing (the 2 h formula); with
-- it readable the share is scaled to 2 h. Mithril (vendor 100c, AH 140c)
-- stays either way.
scenarios.sell_junk_r33_deposit_chosen_length = function()
    local ns = setup(11509)
    local J = ns.Market.Junk
    ITEMS[9910] = { "Mithril Charm", 1, 20, 100, 15, 0 }
    local c = { log = {}, days = {}, auctions = {} }
    for i = 1, 3 do
        c.auctions[i] = { id = i, t = time() - 600 * i, name = MOCK.ItemLink(6000, "Chipped Figurine"), count = 20, buyout = 900,
            deposit = 180, duration = "?", status = "listed" }
    end
    c.auctions[4] = { id = 4, t = time() - 6000, name = MOCK.ItemLink(6000, "Chipped Figurine"), count = 1, buyout = 30,
        deposit = 9, duration = "?", status = "listed" }
    TALODDB.economy = TALODDB.economy or {}
    TALODDB.economy[ns.Gear.CharKey()] = c
    ns.Market.InvalidateSales() ns.Data.Forget("desk:deposit")
    ns.Prices.Record(9910, 140, 100, time() - 600, 5, "Mithril Charm")
    local v, info = J.Classify(9910, { units = 1 })
    check(v == "keep" and info.deposit <= 5, "length unreadable: deposit for the chosen length: " .. tostring(v) .. " "
        .. tostring(info.deposit) .. " " .. tostring(info.depositFrom))
    -- The same posts with their 24 h length readable: learned, scaled to 2 h.
    for i = 1, 3 do c.auctions[i].duration = "24 h" end
    ns.Market.InvalidateSales() ns.Data.Forget("desk:deposit")
    v, info = J.Classify(9910, { units = 1 })
    check(v == "keep" and info.depositFrom == "learned" and info.deposit <= 5,
        "length readable: learned share at 2 h: " .. tostring(v) .. " " .. tostring(info.deposit) .. " " .. tostring(info.depositFrom))
end

-- r33-junk-5: a sale paid less than sell price x count (the repair cost of a
-- damaged item comes off) is still counted, at what the game paid; also when
-- its money arrives merged with another sale's in one change.
scenarios.sell_junk_r33_repair_cost = function()
    setup(16001)
    for s = 1, 2 do put(s, 9400, 1) end
    MOCK.vendorPay = function(bag, slot) if slot == 1 then return 5 end end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(60) MOCK.FireEvent("MERCHANT_CLOSED") ticks(20)
    MOCK.vendorPay = nil
    local l = plain(soldLine())
    check(l:find("2 junk items sold for 12c", 1, true), "one paid 5c of 7c: " .. l)
    -- Both payments in one money change (16c for two 9c items, one damaged);
    -- other slots and items (a slot sold from that holds the item again
    -- counts as bought back).
    MOCK.prints = {}
    for s = 3, 4 do put(s, 3300, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    local due, owed = false, 0
    C_Container.UseContainerItem = function(bag, slot)
        MOCK.usedItems[#MOCK.usedItems + 1] = { bag, slot }
        if not MOCK.bags[bag][slot] then return end
        MOCK.bags[bag][slot], MOCK.bagCounts[bag .. ":" .. slot] = nil, nil
        owed = owed + (slot == 3 and 7 or 9)
        MOCK.FireEvent("BAG_UPDATE_DELAYED")
        if not due then
            due = true
            C_Timer.After(0.6, function() MOCK.money = MOCK.money + owed owed = 0 due = false MOCK.FireEvent("PLAYER_MONEY") end)
        end
    end
    MOCK.FireEvent("MERCHANT_SHOW") ticks(60) MOCK.FireEvent("MERCHANT_CLOSED") ticks(20)
    l = plain(soldLine())
    check(l:find("2 junk items sold for 16c", 1, true), "paid together, one short: " .. l)
end

-- Review 0.34.1 F3: two damaged junk items (7c each) are sold; before their
-- money (5c, 4c) comes in, 10c from somewhere else (another addon selling)
-- arrives. The 10c fits "both at once" (14c), but it is not ours: the chat
-- line counts 9c, never 10c. With two different items the stranger's money is
-- not claimed either.
local function sellWithStranger(pays, _, stranger)
    MOCK.prints = {}
    local first = true
    C_Container.UseContainerItem = function(bag, slot)
        MOCK.usedItems[#MOCK.usedItems + 1] = { bag, slot }
        if not MOCK.bags[bag][slot] then return end
        MOCK.bags[bag][slot], MOCK.bagCounts[bag .. ":" .. slot] = nil, nil
        MOCK.FireEvent("BAG_UPDATE_DELAYED")
        if first then
            first = false
            C_Timer.After(0.1, function() MOCK.money = MOCK.money + stranger MOCK.FireEvent("PLAYER_MONEY") end)
        end
        local pay = pays[slot]
        C_Timer.After(1.0 + slot * 0.4, function() MOCK.money = MOCK.money + pay MOCK.FireEvent("PLAYER_MONEY") end)
    end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(60) MOCK.FireEvent("MERCHANT_CLOSED") ticks(30)
    return plain(soldLine())
end

scenarios.sell_junk_short_not_strangers_money = function()
    setup(16001)
    for s = 1, 2 do put(s, 9400, 1) end
    local l = sellWithStranger({ 5, 4 }, nil, 10)
    check(not l:find("for 10c", 1, true), "the stranger's 10c is not claimed: " .. l)
    check(l:find("2 junk items sold for 9c", 1, true), "what the two paid: " .. l)
    -- Two different items (7c and 9c), paid 5c and 6c, a stranger's 12c first.
    put(3, 9400, 1)
    put(4, 3300, 1)
    l = sellWithStranger({ [3] = 5, [4] = 6 }, nil, 12)
    check(not l:find("for 12c", 1, true) and not l:find("for 1%dc"), "never the stranger's money: " .. l)
end
