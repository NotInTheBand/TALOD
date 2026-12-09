-- Sell junk (Market.lua, Market.Junk): the junk rule (vendor price against
-- the Auction House after the cut and the listing deposit (the game's, else
-- learned from your posts, else a share of the vendor price, at least 1
-- copper), shared by the stack), what is never junk, the tooltip line, the settings,
-- and the sale at a vendor: only on MERCHANT_SHOW with the setting on, after
-- a full scan of this realm-faction within sellJunkScanHours, out of combat,
-- not with Shift; paced, cheapest first, each slot checked again, stopped on
-- close, re-counted with a growing gap; the chat total from the money that
-- came in for our own sales; one line and no more tries when the game refuses; and
-- nothing else in the addon using a bag item while a vendor is open.
local scenarios, T = ...
local check, boot, printed = T.check, T.boot, T.printed

-- name, quality, max stack, sell price, class, bind (GetItemInfo order below).
-- Ids no recipe in the profession data uses (a recipe reagent is kept by id).
local ITEMS = {
    [3300] = { "Rabbit's Foot", 0, 10, 9, 15, 0 },        -- grey, AH never seen
    [5000] = { "Broken Fang", 0, 20, 50, 15, 0 },         -- grey, the AH pays far more
    [6000] = { "Chipped Figurine", 1, 20, 20, 15, 0 },          -- white, the AH pays a little more than the vendor, less after the deposit
    [9703] = { "Silver Trinket", 1, 20, 60, 15, 0 },        -- white, the AH pays far more
    [9702] = { "Odd Gizmo", 1, 20, 33, 15, 0 },           -- white, no AH price: unknown
    [9100] = { "Quest Note", 1, 1, 10, 12, 4 },           -- quest
    [9200] = { "Blue Ring", 3, 1, 500, 4, 2 },            -- rare, AH under vendor
    [9300] = { "Hearth Token", 1, 1, 0, 15, 1 },          -- no vendor price
    [9400] = { "Torn Cloth", 0, 20, 7, 15, 0 },           -- grey, AH never seen
    [9500] = { "Bound Belt", 2, 1, 100, 4, 1 },           -- bound green
    [9600] = { "Cheap Cloak", 2, 1, 300, 4, 2 },          -- green, AH under vendor
}
local CACHED = {}

local function link(id) return "|cff9d9d9d|Hitem:" .. id .. "::::::::20:::::|h[" .. ITEMS[id][1] .. "]|h|r" end

local function put(slot, id, n)
    MOCK.bags[0][slot] = link(id)
    MOCK.bagCounts["0:" .. slot] = n or 1
end

-- The vendor: a sale takes the item now and pays on the next tick (the
-- server answers later). MOCK.vendorDrop(bag, slot) -> true drops the sale
-- unseen; MOCK.vendorRefuse fires ADDON_ACTION_FORBIDDEN inside the call
-- unless it is a click.
local function vendor()
    MOCK.sold = {}
    C_Container.UseContainerItem = function(bag, slot)
        MOCK.usedItems[#MOCK.usedItems + 1] = { bag, slot }
        if MOCK.vendorRefuse and not MOCK.hardware then
            MOCK.FireEvent("ADDON_ACTION_FORBIDDEN", ADDON_NAME, "UseContainerItem()")
            return
        end
        if MOCK.vendorDrop and MOCK.vendorDrop(bag, slot) then return end
        local l = MOCK.bags[bag] and MOCK.bags[bag][slot]
        if not l then return end
        local id = tonumber(l:match("item:(%d+)"))
        local n = MOCK.bagCounts[bag .. ":" .. slot] or 1
        MOCK.bags[bag][slot], MOCK.bagCounts[bag .. ":" .. slot] = nil, nil
        MOCK.sold[#MOCK.sold + 1] = id
        C_Timer.After(0, function()
            MOCK.money = MOCK.money + ITEMS[id][4] * n
            MOCK.FireEvent("PLAYER_MONEY")
            MOCK.FireEvent("BAG_UPDATE_DELAYED")
        end)
    end
end

local function setup(iface, opts)
    opts = opts or {}
    MOCK.bags[0] = {}
    MOCK.money = 10000
    vendor()
    function GetItemInfo(id)
        local it = ITEMS[id]
        if not it or CACHED[id] == false then return nil end
        return it[1], link(id), it[2], 10, 1, "", "", it[3], "", 134000 + id, it[4], it[5], 0, it[6]
    end
    MerchantFrame = CreateFrame("Frame", "MerchantFrame", UIParent)
    local ns = boot(iface, opts)
    -- Whites are weighed too: the player chose Gray and white (Gray only is the default).
    TALODDB.sellJunkQuality = "white"
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local now = time()
    -- AH looks: Broken Fang 500c, Chipped Figurine 22c, Silver Trinket 200c, Blue Ring 100c, Cheap Cloak 50c.
    for id, p in pairs({ [5000] = 500, [6000] = 22, [9703] = 200, [9200] = 100, [9600] = 50 }) do
        ns.Prices.Record(id, p, 20, now - 3600, 3, ITEMS[id][1])
    end
    return ns
end

-- A full scan of this realm-faction read whole `hoursAgo` hours ago (nil: none).
local function scanned(ns, hoursAgo, key)
    TALODDB.ahFullScanDone = {}
    TALODDB.ahScanLog = {}
    if hoursAgo then TALODDB.ahFullScanDone[key or ns.Prices.RealmKey()] = time() - math.floor(hoursAgo * 3600) end
end

local function ticks(n, dt) for _ = 1, n or 1 do MOCK.Tick(dt or 0.25) end end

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

---------------------------------------------------------------------------
-- The rule
---------------------------------------------------------------------------
local function depositCheck(iface)
    local ns = setup(iface)
    local J, M = ns.Market.Junk, ns.Market
    local hours = J.Durations()
    check(#hours == 3 and hours[1] == (iface == 16001 and 12 or 2) and hours[3] == (iface == 16001 and 48 or 24),
        "the client's own lengths: " .. table.concat(hours, "/"))
    check(J.DurationIndex() == 1 and J.DurationChoices()[1].label:find("shortest"), "default: the shortest")
    -- No posts of your own and no answer from the game: the default share
    -- for this length, never under the floor: 1 silver a listing on WoW
    -- Forever, 1 copper on Classic Era.
    local floor = iface == 16001 and 100 or 1
    local share = 0.15 * hours[1] / hours[2]
    local d1 = J.Deposit(6000, 20)
    check(d1 == math.max(floor, math.floor(20 * 20 * share + 0.5)), "the share for a stack, or the floor: " .. tostring(d1))
    check(J.MinDeposit() == floor, "the floor: " .. tostring(J.MinDeposit()))
    ITEMS[9010] = { "Copper Bit", 1, 20, 1, 7, 0 }
    check(J.Deposit(9010, 1) == floor, "a 1c item: the floor: " .. tostring(J.Deposit(9010, 1)))
    ITEMS[9010] = nil
    -- A dear item: the share itself (15% at the middle length, scaled to the shortest).
    ITEMS[9900] = { "Gold Bar", 1, 20, 10000, 7, 0 }
    check(J.Deposit(9900, 1) == math.floor(10000 * share + 0.5), "share of the vendor price: " .. tostring(J.Deposit(9900, 1)))
    TALODDB.sellJunkDuration = 3
    check(J.Deposit(9900, 1) == math.floor(10000 * 0.15 * hours[3] / hours[2] + 0.5), "longer auction, bigger deposit")
    TALODDB.sellJunkDuration = 1
    -- The stack shares one deposit.
    local _, one = J.Classify(6000, { units = 1 })
    local _, stack = J.Classify(6000, { units = 20 })
    check(math.abs(one.net - (22 * (1 - M.CUT) - J.Deposit(6000, 1))) < 1e-6, "one unit: " .. tostring(one.net))
    check(math.abs(stack.net - (22 * (1 - M.CUT) - J.Deposit(6000, 20) / 20)) < 1e-6, "a stack of 20: " .. tostring(stack.net))
    -- A cheap white the AH pays a little more for: on Classic Era (1 copper
    -- floor) it is kept; on WoW Forever the 1 silver deposit of its one
    -- listing makes it junk.
    ITEMS[9020] = { "Thread Spool", 1, 20, 20, 15, 0 }
    ns.Prices.Record(9020, 25, 20, time() - 3600, 3, "Thread Spool")
    local v20 = J.Classify(9020, { units = 1 })
    check(v20 == (iface == 16001 and "junk" or "keep"), "a cheap item worth a little more on the AH: " .. tostring(v20))
    ITEMS[9020] = nil
    -- Learned from your own posts: 40c for 20 Chipped Figurine (vendor 20c) for 2 h / 12 h
    -- (a post that paid the lowest deposit seen, maybe the game's minimum, is left out).
    TALODDB.economy = TALODDB.economy or {}
    -- (Forever: posts of 400c, above its 1 silver floor.)
    local paid = iface == 16001 and 400 or 40
    TALODDB.economy[ns.Gear.CharKey()] = { log = {}, days = {}, auctions = { { id = 1, t = time() - 600,
        name = MOCK.ItemLink(6000, "Chipped Figurine"), count = 20, buyout = 500, deposit = paid, duration = hours[1] .. " h", status = "listed" },
        { id = 2, t = time() - 900, name = MOCK.ItemLink(6000, "Chipped Figurine"), count = 1, buyout = 25, deposit = 1,
        duration = hours[1] .. " h", status = "listed" } } }
    ns.Market.InvalidateSales() ns.Data.Forget("desk:deposit")
    local dl, fromL = J.Deposit(6000, 20)
    check(dl == paid and fromL == "learned", "the deposit learned from your posts: " .. tostring(dl) .. " " .. tostring(fromL))
    TALODDB.economy[ns.Gear.CharKey()] = nil
    ns.Market.InvalidateSales() ns.Data.Forget("desk:deposit")
    -- More than a full stack: still one auction of the max stack.
    local _, big = J.Classify(6000, { units = 45 })
    check(big.units == 20 and math.abs(big.net - stack.net) < 1e-6, "capped at the max stack")
    -- The game's own deposit when it gives one (the modern house).
    local saved = C_AuctionHouse
    C_AuctionHouse = { CalculateCommodityDeposit = function(id, dur, n) return 37 * n end }
    local dep, from = J.Deposit(6000, 20)
    check(dep == 740 and from == "game", "the game's deposit: " .. tostring(dep) .. " " .. tostring(from))
    C_AuctionHouse = saved
    -- Classic Era's own figure, for the item in the Auction House's sell slot only.
    if iface == 11509 then
        function GetAuctionSellItemInfo() return "Chipped Figurine", 1, 20, 1, true, 0, 0, 20, 20, 6000 end
        function CalculateAuctionDeposit(dur, n, stacks) return 3 * n end
        local dg, fromG = J.Deposit(6000, 20)
        check(dg == 60 and fromG == "game", "Era: the game's deposit for the item in the sell slot: " .. tostring(dg))
        check(select(2, J.Deposit(9900, 1)) ~= "game", "Era: another item is not asked")
        GetAuctionSellItemInfo, CalculateAuctionDeposit = nil, nil
    end
    ITEMS[9900] = nil
end
scenarios.sell_junk_deposit = function() depositCheck(11509) end
scenarios.sell_junk_deposit_forever = function() depositCheck(16001) end

scenarios.sell_junk_rules = function()
    local ns = setup(16001)
    local J, M = ns.Market.Junk, ns.Market
    local function verdict(id, units) return (J.Classify(id, { units = units or 1 })) end
    -- The existing sale value rule gives a grey its AH price only when asked.
    local _, _, plainInfo = M.SaleValue(5000)
    local _, _, greyInfo = M.SaleValue(5000, { grey = true })
    check(plainInfo.p == nil and greyInfo.p == 500, "SaleValue: grey AH price on request: " .. tostring(greyInfo.p))
    -- Greys: TALOD's rule decides; one the AH pays more for is kept.
    check(verdict(5000, 20) == "keep", "grey kept when the AH beats the vendor")
    check(verdict(3300) == "junk", "grey never seen on the AH: junk (setting on)")
    TALODDB.sellJunkGrayNoData = false
    check(verdict(3300) == "unknown", "grey never seen, setting off: unknown, never sold")
    TALODDB.sellJunkGrayNoData = true
    -- Whites: the vendor against the AH after the cut and the deposit.
    check(verdict(6000, 20) == "junk", "vendor 20c >= AH 22c less cut and deposit share")
    check(verdict(9703, 20) == "keep", "AH pays more: kept")
    check(verdict(9702) == "unknown", "no AH price: unknown (?)")
    -- (a client that says whether an item is bound: this one is not)
    ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }
    C_Item.IsBound = function() return false end
    check(verdict(9600) == "keep", "green gear, AH under the vendor: kept (gear you could use, better than white)")
    J.SetMark(9600, "always")
    check(verdict(9600) == "junk", "green marked Always sell by hand: sold")
    J.SetMark(9600, nil)
    -- Never junk.
    check(verdict(9100) == "keep" and select(2, J.Classify(9100)).why == "quest item", "quest item")
    check(verdict(9300) == "keep" and select(2, J.Classify(9300)).why == "no vendor price", "no vendor price")
    check(verdict(9200) == "keep" and select(2, J.Classify(9200)).why == "Rare or better", "Rare kept")
    TALODDB.sellJunkRare = true
    check(verdict(9200) == "keep", "Rare allowed, not marked: still kept (above the quality cap)")
    J.SetMark(9200, "always")
    check(verdict(9200) == "junk", "Rare allowed and marked Always sell by hand: sold")
    J.SetMark(9200, nil)
    TALODDB.sellJunkRare = false
    check(verdict(9500) == "keep", "bound, not grey: kept")
    -- Equipment sets, refunds, plan materials, the wishlist.
    C_EquipmentSet = { GetEquipmentSetIDs = function() return { 1 } end, GetItemIDs = function() return { [15] = 9600 } end }
    check(verdict(9600) == "keep" and select(2, J.Classify(9600)).why == "in an equipment set", "set item")
    C_EquipmentSet = nil
    check(J.Classify(6000, { units = 20, facts = { refund = true } }) == "keep", "refundable")
    check(J.Classify(6000, { units = 20, reagents = { [6000] = true } }) == "keep", "plan / tracked craft material")
    ns.Loot = { Wish = function(id) return id == 6000 end }
    check(verdict(6000, 20) == "keep" and select(2, J.Classify(6000, { units = 20 })).why == "on your wishlist", "wishlist")
    ns.Loot = nil
    -- Marks from the item menu.
    J.SetMark(6000, "never")
    check(verdict(6000, 20) == "keep", "marked never sell")
    J.SetMark(9703, "always")
    check(verdict(9703, 20) == "junk", "marked always sell")
    J.SetMark(9100, "always")
    check(verdict(9100) == "keep", "a mark never sells a quest item")
    J.SetMark(6000, nil) J.SetMark(9703, nil) J.SetMark(9100, nil)
    check(verdict(6000, 20) == "junk", "back to the rule")
    local menu = J.ItemMenu(6000)
    check(menu and #menu.items == 3 and menu.items[3].disabled and not menu.items[1].selected and not menu.items[2].selected,
        "item menu: always / never / clear (nothing to clear)")
    menu.items[2].pick()
    check(TALODDB.sellJunkMarks[6000] == "never", "menu pick marks it")
    J.SetMark(6000, nil)
    -- Not in the item cache: unknown.
    CACHED[6000] = false
    check(verdict(6000) == "unknown", "not loaded: unknown")
    CACHED[6000] = nil
end

---------------------------------------------------------------------------
-- Tooltip and settings
---------------------------------------------------------------------------
scenarios.sell_junk_tooltip = function()
    local ns = setup(16001)
    put(1, 6000, 20)
    put(2, 9703, 20)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    ticks(2)
    scanned(ns, 2)
    local function lines(id)
        local out = {}
        local add = GameTooltip.AddDoubleLine
        GameTooltip.AddDoubleLine = function(_, l, r) out[#out + 1] = { l = tostring(l), r = plain(tostring(r)) } end
        ns.Tooltip.ItemLines(GameTooltip, id)
        GameTooltip.AddDoubleLine = add
        -- The Junk / Keep pair and the details under it.
        local keep, on = {}, false
        for _, e in ipairs(out) do
            if e.l == "Junk" or e.l == "Keep" then on = true elseif e.l ~= " " then on = false end
            if on then keep[#keep + 1] = (e.l == " " and "" or (e.l .. " | ")) .. e.r end
        end
        return table.concat(keep, " || ")
    end
    -- 22c x 0.95 = 20.9c, less the stack's share of its listing's deposit
    -- (WoW Forever's 1 silver minimum over 20: 5c): 15.9c, shown rounded down.
    local t = lines(6000)
    check(t:find("Junk | vendor 20c vs AH 15c net", 1, true), "junk line in coins: " .. t)
    -- 2s x 0.95 = 1s 90c, less 5c (the 1 silver minimum over the stack of 20; the share alone would be 4.5c).
    check(lines(9703):find("Keep | AH 1s 85c net vs vendor 60c", 1, true), "keep line: " .. lines(9703))
    check(lines(9702):find("Junk | ?", 1, true), "unknown: " .. lines(9702))
    check(lines(9100):find("Keep | quest item", 1, true), "never-junk reason: " .. lines(9100))
    check(not lines(6000):find("scan"), "fresh scan: no age")
    scanned(ns, 20)
    check(lines(6000):find("prices from a scan 20 h ago", 1, true), "old scan said: " .. lines(6000))
    scanned(ns, nil)
    check(lines(6000):find("no full scan yet", 1, true), "no scan said")
    TALODDB.sellJunkTooltip = false
    check(lines(6000) == "", "setting off: no line")
end

local function settingsCheck(iface)
    local ns = setup(iface)
    local d = TALODDB
    check(d.sellJunk == false, "off by default")
    check(d.sellJunkScanHours == 12 and d.sellJunkDuration == 1 and d.sellJunkRare == false and d.sellJunkGrayNoData == true
        and d.sellJunkTooltip == true, "defaults")
    local O = ns.Options
    for _, key in ipairs({ "sellJunk", "sellJunkScanHours", "sellJunkDuration", "sellJunkRare", "sellJunkGrayNoData", "sellJunkTooltip" }) do
        check(O.Setting(key) and O.Setting(key).home == "settings/ah", key .. " lives in Settings > Auction House")
    end
    O.OpenSection("ah")
    local b = O.Bindings()
    check(b.sellJunk and b.sellJunk["settings/ah"] and b.sellJunkScanHours and b.sellJunkScanHours["settings/ah"], "bound once there")
    check(ns.Market.Junk.StatusText():find("Off"), "status off")
    d.sellJunk = true
    scanned(ns, 3)
    check(plain(ns.Market.Junk.StatusText()):find("Sells at the next vendor") and plain(ns.Market.Junk.StatusText()):find("3 h ago"),
        "status: allowed, the scan's age: " .. plain(ns.Market.Junk.StatusText()))
    scanned(ns, 30)
    check(plain(ns.Market.Junk.StatusText()):find("Waiting"), "status: waiting")
    T.slash("ah junk")
    check(printed("Sell junk: ") and printed("nothing sold this session"), "/talod ah junk")
end
scenarios.sell_junk_settings = function() settingsCheck(11509) end
scenarios.sell_junk_settings_forever = function() settingsCheck(16001) end

---------------------------------------------------------------------------
-- At the vendor
---------------------------------------------------------------------------
-- Bags: 3 junk stacks (Torn Cloth 7c x3 = 21c, Rabbit's Foot 9c x5 = 45c,
-- Chipped Figurine 20c x20 = 400c), a keeper, an unknown.
local function stock()
    MOCK.bags[0] = {}
    put(1, 6000, 20)
    put(2, 9703, 20)
    put(3, 3300, 5)
    put(4, 9702, 2)
    put(5, 9400, 3)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
end

local function openVendor() MOCK.FireEvent("MERCHANT_SHOW") end
local function closeVendor() MOCK.FireEvent("MERCHANT_CLOSED") end

scenarios.sell_junk_fires = function()
    local ns = setup(16001)
    stock()
    scanned(ns, 1)
    -- Off (the default): nothing.
    openVendor() ticks(20) closeVendor()
    check(#MOCK.usedItems == 0, "off: nothing used")
    TALODDB.sellJunk = true
    -- Other events never sell.
    MOCK.FireEvent("BAG_UPDATE_DELAYED") MOCK.FireEvent("AUCTION_HOUSE_SHOW") MOCK.FireEvent("PLAYER_MONEY")
    ticks(20)
    check(#MOCK.usedItems == 0, "only the vendor window starts it")
    -- In combat: nothing.
    MOCK.lockdown = true
    openVendor() ticks(20) closeVendor()
    MOCK.lockdown = false
    check(#MOCK.usedItems == 0, "never in combat")
    -- Shift held while the vendor opens: skipped.
    MOCK.shift = true
    openVendor()
    MOCK.shift = false
    ticks(20) closeVendor()
    check(#MOCK.usedItems == 0, "Shift skips it")
    -- On, fresh scan: sells, cheapest first, never the keeper or the unknown.
    openVendor()
    check(#MOCK.usedItems == 0, "nothing inside the event: paced from the tick")
    ticks(30)
    check(#MOCK.sold == 3 and MOCK.sold[1] == 9400 and MOCK.sold[2] == 3300 and MOCK.sold[3] == 6000,
        "cheapest first: " .. table.concat(MOCK.sold, ","))
    check(MOCK.bags[0][2] and MOCK.bags[0][4], "keeper and unknown stay")
    local line = soldLine()
    check(line and line:find("28 junk items sold for 4s 66c", 1, true) and line:find("(2 kept: value unknown)", 1, true),
        "chat line: " .. tostring(line))
    check(#ns.Market.Junk.session == 3, "session list")
    -- Economy logs it as a vendor sale.
    closeVendor()
    ticks(20)
    local c = ns.Economy.Char()
    local found = false
    for _, e in ipairs(c.log) do if e.kind == "vendor" and (e.amount or 0) > 0 then found = true end end
    check(found, "Economy: a vendor entry")
end

scenarios.sell_junk_scan_gate = function()
    local ns = setup(11509)
    TALODDB.sellJunk = true
    local J = ns.Market.Junk
    local function visit()
        stock()
        MOCK.usedItems = {}
        openVendor() ticks(30) closeVendor()
        return #MOCK.usedItems
    end
    -- No scan: nothing sold, greys included; one line a session.
    scanned(ns, nil)
    MOCK.prints = {}
    check(visit() == 0, "no scan: no sale")
    check(printed("waiting for a full Auction House scan %(last: never%)"), "waiting line")
    local n = 0
    visit()
    for _, l in ipairs(MOCK.prints) do if l:find("waiting for a full") then n = n + 1 end end
    check(n == 1, "waiting line once a session: " .. n)
    -- Within the hours: sells.
    scanned(ns, 11.9)
    check(visit() > 0, "scan 11.9 h ago: sells")
    -- Past them: no sale.
    scanned(ns, 12.1)
    check(visit() == 0, "scan 12.1 h ago: no sale")
    -- Another realm-faction's scan: no sale.
    scanned(ns, 1, "Otherrealm-Horde")
    check(visit() == 0, "another realm-faction: no sale")
    -- A failed or cancelled scan in the log never counts; a done one does.
    scanned(ns, nil)
    local key = ns.Prices.RealmKey()
    TALODDB.ahScanLog = { { t = time() - 600, realm = key, ok = false, result = "cancelled" },
        { t = time() - 300, realm = key, ok = false, result = "the Auction House window closed during the read (10 / 50)" } }
    check(visit() == 0, "failed / partial scans: no sale")
    TALODDB.ahScanLog[#TALODDB.ahScanLog + 1] = { t = time() - 200, realm = key, ok = true, result = "done", rows = 5 }
    check(ns.AHHelper.LastFullScan() == time() - 200, "a done scan in the log counts")
    check(visit() > 0, "done scan: sells")
    -- Another length of the gate.
    TALODDB.sellJunkScanHours = 3
    scanned(ns, 2.9)
    check(visit() > 0, "3 h gate, 2.9 h: sells")
    scanned(ns, 3.1)
    check(visit() == 0, "3 h gate, 3.1 h: no sale")
    check(not J.Running(), "nothing left running")
end

-- AHHelper keeps the time a full scan was read whole, per realm-faction.
scenarios.sell_junk_scan_record = function()
    local ns = boot(16001)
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
    MOCK.FireEvent("AUCTION_HOUSE_SHOW")
    MOCK.RunTimers()
    local H = ns.AHHelper
    check(H.LastFullScan() == nil, "no scan yet")
    -- Cancelled before the answer: nothing recorded.
    TALODDB.ahFullScan = {}
    H.FullScan()
    H.CancelScan()
    check(H.LastFullScan() == nil, "cancelled: no scan")
    -- Read whole: recorded at the end.
    TALODDB.ahFullScan = {}
    H.FullScan()
    MOCK.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
    for _ = 1, 15 do MOCK.Tick(0.3) end
    MOCK.RunTimers() MOCK.RunTimers()
    local key = ns.Prices.RealmKey()
    check(TALODDB.ahFullScanDone[key] == time() and H.LastFullScan() == time(), "done: recorded for " .. tostring(key))
    check(H.LastFullScan("Otherrealm-Horde") == nil, "only for this realm-faction")
    C_AuctionHouse = nil
end

scenarios.sell_junk_pacing = function()
    local ns = setup(16001)
    TALODDB.sellJunk = true
    scanned(ns, 1)
    MOCK.bags[0] = {}
    for slot = 1, 10 do put(slot, 3300, 1 + (slot % 3)) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    openVendor()
    MOCK.Tick(0.25)
    check(#MOCK.usedItems <= ns.Market.Junk.SELL_PER_TICK, "a few per tick: " .. #MOCK.usedItems)
    MOCK.Tick(0.25)
    check(#MOCK.usedItems <= 2 * ns.Market.Junk.SELL_PER_TICK, "paced: " .. #MOCK.usedItems)
    -- Each slot checked right before its sale: another item put in a queued slot stays.
    local queued = ns.Market.Junk.Run().queue
    local last = queued[#queued]
    MOCK.bags[0][last.slot] = link(9703)
    ticks(60)
    for _, u in ipairs(MOCK.usedItems) do check(u[2] ~= last.slot, "the swapped slot was never sold") end
    check(MOCK.bags[0][last.slot] == link(9703), "the swapped item stays")
    check(#MOCK.sold == 9, "the other nine sold: " .. #MOCK.sold)
    closeVendor()
    -- Closing the vendor stops the sale at once.
    MOCK.bags[0] = {}
    for slot = 1, 8 do put(slot, 3300, 1) end
    MOCK.usedItems = {}
    openVendor()
    MOCK.Tick(0.25)
    local before = #MOCK.usedItems
    check(before > 0, "started")
    closeVendor()
    ticks(20)
    check(#MOCK.usedItems == before, "stopped on close")
    check(not ns.Market.Junk.Running(), "no sale running")
    -- Combat during a sale: it stops.
    MOCK.bags[0] = {}
    for slot = 1, 6 do put(slot, 3300, 1) end
    MOCK.usedItems = {}
    openVendor() MOCK.Tick(0.25)
    MOCK.FireEvent("PLAYER_REGEN_DISABLED")
    local n = #MOCK.usedItems
    ticks(20)
    check(#MOCK.usedItems == n and not ns.Market.Junk.Running(), "combat stops it")
    closeVendor()
end

scenarios.sell_junk_backoff = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    scanned(ns, 1)
    -- The server drops sales (every second of the first four, then every
    -- second of the next pass): the count falls, so it keeps going.
    MOCK.bags[0] = {}
    for slot = 1, 6 do put(slot, 3300, 1) end
    local calls = 0
    MOCK.vendorDrop = function() calls = calls + 1 return calls <= 4 and calls % 2 == 0 or calls == 5 end
    openVendor()
    local gaps = {}
    for _ = 1, 200 do
        MOCK.Tick(0.25)
        local r = J.Run()
        if r and r.waitUntil and gaps[#gaps] ~= r.gap then gaps[#gaps + 1] = r.gap end
        if not r then break end
    end
    closeVendor()
    local left = 0
    for slot = 1, 6 do if MOCK.bags[0][slot] then left = left + 1 end end
    check(left == 0, "falling count: everything sold in the end, left " .. left)
    check(#gaps >= 2 and gaps[2] > gaps[1], "the gap grows: " .. table.concat(gaps, ","))
    -- Everything dropped: flat count, waits longer, then stops and says so.
    MOCK.vendorDrop = function() return true end
    for slot = 1, 3 do put(slot, 3300, 1) end
    MOCK.prints = {}
    openVendor()
    local t0 = MOCK.time
    for _ = 1, 400 do MOCK.Tick(0.25) if not J.Running() then break end end
    ticks(10)
    check(not J.Running(), "flat count: stopped")
    check(J.last.flat == J.FLAT_PASSES and J.last.stayed == 3, "after " .. J.FLAT_PASSES .. " flat re-counts: " .. tostring(J.last.flat))
    local tries = 0
    for _, v in pairs(J.last.tries) do tries = math.max(tries, v) end
    check(tries <= J.MAX_TRIES, "each slot offered at most " .. J.MAX_TRIES .. " times: " .. tries)
    check(printed("the vendor took nothing %(3 items stayed%)"), "said what stayed")
    check(MOCK.time - t0 < 60, "gave up in time")
    closeVendor()
    MOCK.vendorDrop = nil
    -- Rising: an item that was not loaded comes in during the sale and is sold too.
    MOCK.bags[0] = {}
    put(1, 3300, 1) put(2, 9400, 1)
    CACHED[9400] = false
    openVendor()
    MOCK.Tick(0.25) MOCK.Tick(0.25)
    CACHED[9400] = nil
    for _ = 1, 100 do MOCK.Tick(0.25) if not J.Running() then break end end
    check(not MOCK.bags[0][1] and not MOCK.bags[0][2], "newly loaded junk sold in the same visit")
    closeVendor()
end

scenarios.sell_junk_money = function()
    local ns = setup(11509)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    scanned(ns, 1)
    MOCK.bags[0] = {}
    put(1, 3300, 5)   -- 45c
    put(2, 9400, 3)   -- 21c
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.prints = {}
    openVendor()
    MOCK.Tick(0.25)
    -- Another seller's money arrives during the sale (another addon selling a grey for 1s 23c): not ours.
    MOCK.money = MOCK.money + 123
    MOCK.FireEvent("PLAYER_MONEY")
    for _ = 1, 60 do MOCK.Tick(0.25) end
    local line = soldLine()
    check(line and line:find("8 junk items sold for 66c", 1, true), "only our own sales' money: " .. tostring(line))
    check(J.last.received == 66, "received " .. tostring(J.last.received))
    -- A sale the server never paid for is not counted either.
    MOCK.bags[0] = {}
    put(1, 3300, 2) put(2, 9400, 1)
    local paid = 0
    C_Container.UseContainerItem = function(bag, slot)
        MOCK.usedItems[#MOCK.usedItems + 1] = { bag, slot }
        local l = MOCK.bags[bag][slot]
        local id = tonumber(l:match("item:(%d+)"))
        local n = MOCK.bagCounts[bag .. ":" .. slot] or 1
        MOCK.bags[bag][slot] = nil
        paid = paid + 1
        if id == 3300 then
            C_Timer.After(0, function() MOCK.money = MOCK.money + ITEMS[id][4] * n MOCK.FireEvent("PLAYER_MONEY") end)
        end
    end
    closeVendor()
    MOCK.prints = {}
    openVendor()
    for _ = 1, 60 do MOCK.Tick(0.25) end
    line = soldLine()
    check(line and line:find("2 junk items sold for 18c", 1, true), "unpaid sale not counted: " .. tostring(line))
    closeVendor()
    vendor()
end

-- The game refuses addon sales: one chat line, no more tries this session,
-- and nothing on the vendor window asks for a click.
scenarios.sell_junk_refused = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    scanned(ns, 1)
    stock()
    MOCK.vendorRefuse = true
    MOCK.prints = {}
    -- Every frame made from now on: none may sit on the vendor window.
    local made = {}
    local create = CreateFrame
    CreateFrame = function(kind, name, parent, ...)
        local f = create(kind, name, parent, ...)
        if parent == MerchantFrame then made[#made + 1] = f end
        return f
    end
    openVendor()
    ticks(20)
    check(#MOCK.sold == 0 and J.state.refused, "refused: nothing sold")
    check(#MOCK.usedItems == 1, "stopped at the first refusal: " .. #MOCK.usedItems)
    check(printed("does not let") and printed("stops trying"), "one line says so")
    check(not J.Running(), "no sale running")
    closeVendor()
    -- Next vendors this session: no tries, no line, no button.
    MOCK.usedItems = {}
    for _ = 1, 3 do openVendor() ticks(20) closeVendor() end
    check(#MOCK.usedItems == 0, "no more attempts this session")
    local n = 0
    for _, l in ipairs(MOCK.prints) do if l:find("does not let") then n = n + 1 end end
    check(n == 1, "the line once: " .. n)
    CreateFrame = create
    check(#made == 0 and J.Button == nil and J.Click == nil, "nothing added to the vendor window, no click path")
    MOCK.vendorRefuse = nil
end

-- Nothing else in the addon uses a bag item while a vendor is open: the lure
-- buttons ("/use item:<lure>") stand down, and a use at a vendor is not
-- taken for a lure put on the pole.
scenarios.sell_junk_no_other_use = function()
    local ns = T.fishingSetup(11509)
    local G = ns.FishingGear
    MOCK.bags[0][1] = MOCK.ItemLink(6533, "Aquadynamic Fish Attractor")
    MOCK.bagCounts["0:1"] = 3
    MOCK.bags[0][2] = MOCK.ItemLink(6530, "Nightcrawlers")
    MOCK.bagCounts["0:2"] = 5
    G.Invalidate()
    MOCK.Tick(1.1) MOCK.Tick(0.6)
    local b = TALODFishingLureButton
    check(b and b:IsShown() and b:GetAttribute("macrotext") == "/use item:6533\n/use 16", "lure button before the vendor")
    MOCK.FireEvent("MERCHANT_SHOW")
    MOCK.Tick(0.6)
    check(not b:IsShown() and b:GetAttribute("macrotext") == nil, "vendor open: lure button cleared and hidden")
    local again = TALODFishingLureAgainButton
    check(not (again and again:IsShown() and again:GetAttribute("macrotext")), "lure-again button stands down")
    local before = G.LastLure()
    C_Container.UseContainerItem(0, 2)
    check(G.LastLure() == before, "a use at the vendor (a sale) is not a lure on the pole")
    MOCK.FireEvent("MERCHANT_CLOSED")
    MOCK.Tick(1.1) MOCK.Tick(0.6)
    check(b:IsShown() and b:GetAttribute("macrotext") == "/use item:6533\n/use 16", "back after the vendor")
    C_Container.UseContainerItem(0, 2)
    check(G.LastLure() == 6530, "away from vendors a bag use is remembered again")
end

-- EllesmereUI's auto-sell read read-only: one notice when both are on.
scenarios.sell_junk_clash = function()
    EllesmereUIDB = { autoSellJunk = true }
    local ns = setup(16001)
    local J = ns.Market.Junk
    check(J.OtherAutoSell() == true, "its setting read")
    MOCK.prints = {}
    openVendor() closeVendor()
    check(not printed("EllesmereUI"), "Sell junk off: no notice")
    TALODDB.sellJunk = true
    scanned(ns, 1)
    openVendor() closeVendor() openVendor() closeVendor()
    local n = 0
    for _, l in ipairs(MOCK.prints) do if l:find("EllesmereUI's Auto Sell Junk is also on") then n = n + 1 end end
    check(n == 1, "one notice: " .. n)
    check(EllesmereUIDB.autoSellJunk == true, "its setting untouched")
    EllesmereUIDB.autoSellJunk = false
    check(J.OtherAutoSell() == false, "off there: no clash")
    EllesmereUIDB = nil
    check(J.OtherAutoSell() == nil, "not there: unknown, no check")
end

-- The Loot page's wishlist (Loot.lua loaded): a wished item is never sold,
-- even when the junk rule alone would sell it; taken off the list, it is.
scenarios.sell_junk_wishlist_loot = function()
    local ns = setup(16001)
    check(ns.Loot and ns.Loot.SetWish, "Loot.lua loaded")
    local J = ns.Market.Junk
    stock()
    scanned(ns, 1)
    TALODDB.sellJunk = true
    check((J.Classify(6000, { units = 20 })) == "junk", "Chipped Figurine is junk by the rule")
    check(ns.Loot.SetWish(6000, true, "for a quest"), "wished")
    local verdict, info = J.Classify(6000, { units = 20 })
    check(verdict == "keep" and info.why == "on your wishlist", "wishlist keeps it: " .. tostring(info and info.why))
    openVendor() ticks(30) closeVendor()
    for _, id in ipairs(MOCK.sold) do check(id ~= 6000, "a wishlist item was sold") end
    check(#MOCK.sold == 2 and MOCK.bags[0][1], "the rest sold, the wished stack stays: " .. table.concat(MOCK.sold, ","))
    -- Off the list: the rule decides again.
    ns.Loot.SetWish(6000, false)
    ticks(20)
    MOCK.sold = {}
    openVendor() ticks(30) closeVendor()
    check(#MOCK.sold == 1 and MOCK.sold[1] == 6000, "off the wishlist, sold: " .. table.concat(MOCK.sold, ","))
end
