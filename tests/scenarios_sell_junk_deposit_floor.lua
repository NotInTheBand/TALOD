-- The Auction House deposit's floor (AuctionDesk.MinDeposit): 1 silver a
-- listing on WoW Forever (the game charges it; a patch note said 1 copper),
-- 1 copper on Classic Era. Sell junk weighs the vendor against the Auction
-- House after the cut and that deposit, so a cheap item that would lose money
-- on the Auction House is junk on Forever; a stack shares one listing's
-- deposit. Deposits saved below the floor read as the floor and never teach
-- the junk rate. The tooltip line says the same as the rule.
local scenarios, T = ...
local check, boot = T.check, T.boot

-- name, quality, max stack, sell price, class, subclass, bind.
local ITEMS = {
    [9601] = { "Dull Pebble", 1, 1, 100, 15, 0, 0 },     -- one at a time, vendor 1s (AH 212c)
    [9604] = { "Dim Pebble", 1, 1, 100, 15, 0, 0 },      -- the same at AH 210c
    [9602] = { "Bent Nail", 1, 20, 10, 15, 0, 0 },       -- stacks of 20, vendor 10c (AH 16c)
    [9605] = { "Rusty Nail", 1, 20, 10, 15, 0, 0 },      -- the same at AH 15c
    [9603] = { "Old Figurine", 1, 20, 20, 15, 0, 0 },    -- for learned posts
}

local function link(id)
    return "|cffffffff|Hitem:" .. id .. "::::::::20:::::|h[" .. ITEMS[id][1] .. "]|h|r"
end

local function setup(iface)
    MOCK.bags[0] = {}
    function GetItemInfo(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it[1], link(id), it[2], 10, 1, "", "", it[3], "", 134000 + id, it[4], it[5], it[6], it[7]
    end
    local ns = boot(iface)
    TALODDB.sellJunkQuality = "white"   -- whites weighed too (the player's Gray and white)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    TALODDB.ahFullScanDone = { [ns.Prices.RealmKey()] = time() - 3600 }
    TALODDB.ahScanLog = {}
    ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }
    C_Item.IsBound = function() return false end
    return ns
end

-- The verdict for `units` of an item priced p on the Auction House.
local function verdict(ns, id, p, units)
    ns.Prices.Record(id, p, 20, time() - 60, 3, ITEMS[id][1])
    local v, info = ns.Market.Junk.Classify(id, { units = units or 1 })
    return v, info
end

local function boundary(iface)
    local ns = setup(iface)
    local J, Desk = ns.Market.Junk, ns.AuctionDesk
    local forever = iface == 16001
    check(Desk.MinDeposit() == (forever and 100 or 1), "the floor: " .. tostring(Desk.MinDeposit()))
    -- One unit, vendor 1s. Forever: net = 0.95 p - 100.
    --   p 212: 101.4c > 100 -> kept; p 210: 99.5c < 100 -> junk.
    -- Era (1c floor): both are kept, the AH pays about twice the vendor.
    local v, info = verdict(ns, 9601, 212)
    check(v == "keep", "1 unit just above the floor's break-even: kept: " .. tostring(v) .. " " .. tostring(info.why))
    local share = 0.15 * J.Durations()[1] / J.Durations()[2]
    check(info.deposit == (forever and 100 or math.max(1, math.floor(100 * share + 0.5))), "1 unit: the deposit " .. tostring(info.deposit))
    v, info = verdict(ns, 9604, 210)
    check(v == (forever and "junk" or "keep"), "1 unit just below: " .. (forever and "junk" or "kept on Era") .. ": " .. tostring(v)
        .. " net " .. tostring(info.net))
    -- A stack of 20 at vendor 10c: one listing, 1s over 20 units = 5c each.
    --   p 16: 15.2 - 5 = 10.2 > 10 -> kept; p 15: 14.25 - 5 = 9.25 < 10 -> junk.
    v, info = verdict(ns, 9602, 16, 20)
    check(v == "keep", "a stack of 20 just above: kept: " .. tostring(v) .. " net " .. tostring(info.net))
    if forever then check(info.deposit == 100 and math.abs(info.net - (16 * 0.95 - 5)) < 1e-6, "the stack's net: " .. tostring(info.net)) end
    v, info = verdict(ns, 9605, 15, 20)
    check(v == (forever and "junk" or "keep"), "a stack of 20 just below: " .. tostring(v) .. " net " .. tostring(info.net))
    -- The same item, one unit held: the whole 1s on it.
    v = ns.Market.Junk.Classify(9602, { units = 1 })
    check(v == (forever and "junk" or "keep"), "one unit of it: " .. tostring(v))
    -- The game's own figure: raised to the floor on Forever, as it is on Era's path.
    local saved = C_AuctionHouse
    C_AuctionHouse = { CalculateCommodityDeposit = function(_, _, n) return 1 * n end }
    local dep, from = J.Deposit(9602, 20)
    check(from == "game" and dep == (forever and 100 or 20), "the game's figure: " .. tostring(dep) .. " " .. tostring(from))
    C_AuctionHouse = saved
    -- The posting value (Market.SaleValue) counts its listing's floor too.
    check(Desk.DepositUnit(9602, 20) == (forever and 5 or 10 * Desk.DepositRate()), "a unit's share of a stack's deposit: "
        .. tostring(Desk.DepositUnit(9602, 20)))
    check(Desk.DepositUnit(9602) == (forever and 100 or 10 * Desk.DepositRate()), "one unit posted alone: " .. tostring(Desk.DepositUnit(9602)))
    check(Desk.Deposit(9602, 1) == (forever and 100 or math.max(1, math.floor(10 * Desk.DepositRate() + 0.5))), "a plan's deposit")
end
scenarios.sell_junk_deposit_floor_forever = function() boundary(16001) end
scenarios.sell_junk_deposit_floor_era = function() boundary(11509) end

-- A posting log from before: deposits of 1c and 30c (under the 1s floor)
-- and one of 400c for 20 (above it).
local function learned(iface)
    local ns = setup(iface)
    local J, Desk = ns.Market.Junk, ns.AuctionDesk
    local forever = iface == 16001
    local hours = J.Durations()
    local function post(n, dep, count)
        return { id = n, t = time() - 600 * n, name = MOCK.ItemLink(9603, "Old Figurine"), count = count, buyout = 500,
            deposit = dep, duration = hours[1] .. " h", status = "listed" }
    end
    TALODDB.economy = TALODDB.economy or {}
    TALODDB.economy[ns.Gear.CharKey()] = { log = {}, days = {}, auctions = { post(1, 1, 1), post(2, 30, 20) } }
    ns.Market.InvalidateSales() ns.Data.Forget("desk:deposit")
    local low, posts = Desk.LowestDeposit()
    check(posts == 2 and low == (forever and 100 or 1), "lowest deposit charged, read with the floor: " .. tostring(low))
    local rate, n = Desk.JunkDepositRate()
    if forever then
        check(n == 0, "posts at or under the floor teach nothing: " .. tostring(n))
        local dep, from = J.Deposit(9603, 20)
        check(from == "formula" and dep == 100, "the formula, at the floor: " .. tostring(dep) .. " " .. tostring(from))
    else
        check(n == 1 and math.abs(rate - 30 / 400) < 1e-9, "Era: the 30c post teaches as before: " .. tostring(n) .. " " .. tostring(rate))
    end
    TALODDB.economy[ns.Gear.CharKey()].auctions[3] = post(3, 400, 20)
    ns.Market.InvalidateSales() ns.Data.Forget("desk:deposit")
    local dep, from = J.Deposit(9603, 20)
    if forever then
        check(from == "learned" and dep == 400, "a post above the floor teaches: " .. tostring(dep) .. " " .. tostring(from))
    else
        check(from == "learned", "Era: learned: " .. tostring(from))
    end
    -- The saved log is never changed.
    local a = TALODDB.economy[ns.Gear.CharKey()].auctions
    check(a[1].deposit == 1 and a[2].deposit == 30, "the saved deposits are as they were")
    TALODDB.economy[ns.Gear.CharKey()] = nil
end
scenarios.sell_junk_deposit_floor_learned = function() learned(16001) end
scenarios.sell_junk_deposit_floor_learned_era = function() learned(11509) end

-- The tooltip's junk line: the same verdict, with the floor in its net.
local function tooltip(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    local forever = iface == 16001
    TALODDB.sellJunkTooltip = true
    local function plain(x)
        x = tostring(x or "")
        x = x:gsub("|T[^|]*GoldIcon[^|]*|t", "g"):gsub("|T[^|]*SilverIcon[^|]*|t", "s"):gsub("|T[^|]*CopperIcon[^|]*|t", "c")
        return (x:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    end
    local function lines(id)
        local out = {}
        local t = { Pair = function(_, a, b) out[#out + 1] = tostring(a) .. " | " .. plain(b) end,
            More = function(_, a) out[#out + 1] = "  " .. tostring(a) end, Line = function(_, a) out[#out + 1] = tostring(a) end }
        J.TooltipSection(t, id)
        return table.concat(out, " / ")
    end
    ns.Prices.Record(9604, 210, 20, time() - 60, 3, "Dim Pebble")
    local text = lines(9604)
    if forever then
        check(text:find("Junk | vendor 1s vs AH 99c net", 1, true), "Forever: junk, the 1s deposit in the net: " .. text)
    else
        check(text:find("Keep | AH ", 1, true), "Era: kept: " .. text)
    end
end
scenarios.sell_junk_deposit_floor_tooltip = function() tooltip(16001) end
scenarios.sell_junk_deposit_floor_tooltip_era = function() tooltip(11509) end

-- Market.SaleValue (the Auction House value per unit every list multiplies by
-- the units): a stackable unit carries its share of the listing it goes up in
-- (a full stack unless told how many), not the whole 1 silver floor.
local function saleValueShare(iface)
    local ns = setup(iface)
    local M, Desk = ns.Market, ns.AuctionDesk
    local forever = iface == 16001
    local MySales = M.MySales
    M.MySales = function() return { rate = 0.5 } end
    ns.Prices.Record(9602, 16, 20, time() - 60, 3, ITEMS[9602][1])
    ns.Prices.Record(9601, 212, 1, time() - 60, 3, ITEMS[9601][1])
    local _, _, info = M.SaleValue(9602)
    local _, _, four = M.SaleValue(9602, { units = 4 })
    local _, _, many = M.SaleValue(9602, { units = 500 })
    local _, _, single = M.SaleValue(9601)
    M.MySales = MySales
    check(info.deposit == Desk.DepositUnit(9602, 20), "a stack's share: " .. tostring(info.deposit))
    if forever then
        check(info.deposit == 5, "1 silver over a stack of 20: 5c a unit: " .. tostring(info.deposit))
        check(four.deposit == 25, "4 units in one listing: 25c each: " .. tostring(four.deposit))
        check(many.deposit == 5, "never more than a stack in one listing: " .. tostring(many.deposit))
        check(single.deposit == 100, "a one-at-a-time item carries the whole floor: " .. tostring(single.deposit))
        check(math.abs(info.expected - (0.5 * info.net + 0.5 * (10 - 5))) < 1e-9, "the value with the share: " .. tostring(info.expected))
    else
        check(info.deposit == 10 * Desk.DepositRate(), "Era: unchanged above the floor: " .. tostring(info.deposit))
    end
end
scenarios.sale_value_stack_share_forever = function() saleValueShare(16001) end
scenarios.sale_value_stack_share_era = function() saleValueShare(11509) end
