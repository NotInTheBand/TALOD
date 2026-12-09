-- Sell junk kinds and quality (Market.lua, Market.Junk): whatever the
-- vendor-vs-Auction House math says, Sell junk keeps consumables, ammo (and
-- all in a quiver or ammo pouch), reagents, trade goods, keys, fishing gear,
-- quest items, gear that is not grey, and anything you wear or keep in a set;
-- it sells nothing better than its quality setting (sellJunkQuality: gray and
-- white by default, or gray only), nothing of unknown quality, and an item
-- marked Always sell by hand is the one way past the kind and the quality.
-- The chat line links to every item sold this session and names the
-- vendor's Buyback tab.
local scenarios, T = ...
local check, boot, printed = T.check, T.boot, T.printed

-- name, quality, max stack, sell price, class, subclass, bind, equip slot.
-- Every one has an Auction House price under its vendor price, so the
-- price math alone would call each of them junk.
local ITEMS = {
    [7001] = { "Plain Trinket", 1, 20, 40, 15, 0, 0 },                  -- white vendor trash: the only white that sells
    [7002] = { "Gray Shard", 0, 20, 30, 15, 0, 0 },                     -- grey
    [7010] = { "Tough Jerky", 1, 20, 25, 0, 5, 0 },                     -- food
    [7011] = { "Minor Healing Potion", 1, 5, 25, 0, 1, 0 },             -- potion
    [7012] = { "Linen Bandage", 1, 20, 25, 0, 7, 0 },                   -- bandage
    [7013] = { "Scroll of Stamina", 1, 5, 25, 0, 4, 0 },                -- scroll
    [7020] = { "Rough Arrow", 1, 200, 1, 6, 2, 0 },                     -- ammo
    [7030] = { "Flash Powder", 1, 20, 25, 5, 0, 0 },                    -- reagent (reagent class)
    [7031] = { "Symbol of Kings", 1, 20, 25, 15, 1, 0 },                -- reagent (miscellaneous "Reagent")
    [7040] = { "Linen Cloth", 1, 20, 25, 7, 5, 0 },                     -- trade goods
    [7041] = { "Tigerseye", 2, 20, 25, 3, 0, 0 },                       -- gem (profession material)
    [7050] = { "Gnomeregan Key", 1, 1, 25, 13, 0, 0 },                  -- key
    [7060] = { "Fishing Pole", 1, 1, 25, 2, 20, 0, "INVTYPE_2HWEAPON" },-- fishing pole
    [7070] = { "Torn Letter", 1, 1, 25, 12, 0, 4 },                     -- quest item
    [7080] = { "Simple Shirt", 1, 1, 25, 4, 1, 2, "INVTYPE_BODY" },     -- white gear you could wear
    [7081] = { "Gray Gloves", 0, 1, 25, 4, 1, 0, "INVTYPE_HAND" },      -- grey gear you wear right now
    [7090] = { "Murky Thing", nil, 20, 25, 15, 0, 0 },                  -- quality unknown
}
-- A lure in FishingGear's list (filed as miscellaneous here, so only the
-- fishing list keeps it).
local LURE = 6529
ITEMS[LURE] = { "Shiny Bauble", 1, 20, 25, 15, 0, 0 }

local function link(id)
    return "|cffffffff|Hitem:" .. id .. "::::::::20:::::|h[" .. ITEMS[id][1] .. "]|h|r"
end
local function put(bag, slot, id, n)
    MOCK.bags[bag] = MOCK.bags[bag] or {}
    MOCK.bags[bag][slot] = link(id)
    MOCK.bagCounts[bag .. ":" .. slot] = n or 1
end

local function vendor()
    MOCK.sold = {}
    C_Container.UseContainerItem = function(bag, slot)
        MOCK.usedItems[#MOCK.usedItems + 1] = { bag, slot }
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

local function setup(iface)
    MOCK.bags[0] = {}
    MOCK.money = 10000
    vendor()
    function GetItemInfo(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it[1], link(id), it[2], 10, 1, "", "", it[3], it[8] or "", 134000 + id, it[4], it[5], it[6], it[7]
    end
    MerchantFrame = CreateFrame("Frame", "MerchantFrame", UIParent)
    local ns = boot(iface)
    -- Whites are weighed too: the player chose Gray and white (Gray only is the default).
    TALODDB.sellJunkQuality = "white"
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    TALODDB.ahFullScanDone = { [ns.Prices.RealmKey()] = time() - 3600 }
    TALODDB.ahScanLog = {}
    -- The Auction House pays half the vendor price for every one of them.
    for id, it in pairs(ITEMS) do
        if it[4] > 1 then ns.Prices.Record(id, math.floor(it[4] / 2), 20, time() - 600, 3, it[1]) end
    end
    -- A client that says whether a bag item is bound: none is.
    ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }
    C_Item.IsBound = function() return false end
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

---------------------------------------------------------------------------
-- Each kind that is never junk, with the price math saying junk
---------------------------------------------------------------------------
local function kindsCheck(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    local function why(id, ctx)
        ctx = ctx or {}
        ctx.units = ctx.units or 1
        local v, info = J.Classify(id, ctx)
        return v, info.why
    end
    -- The plain white trinket passes every rule and sells by default.
    check((why(7001)) == "junk", "plain white vendor trash: junk by default")
    local expect = {
        { 7010, "food", "food or drink" }, { 7011, "potion", "consumable" }, { 7012, "bandage", "consumable" },
        { 7013, "scroll", "consumable" }, { 7020, "ammo", "ammo" }, { 7030, "reagent", "reagent" },
        { 7031, "miscellaneous reagent", "reagent" }, { 7040, "trade goods", "trade goods" },
        { 7041, "gem", "trade goods" }, { 7050, "key", "key" }, { 7060, "fishing pole", "fishing" },
        { LURE, "lure", "fishing" }, { 7070, "quest item", "quest" }, { 7080, "white gear", "gear you could use" },
    }
    for _, e in ipairs(expect) do
        local v, w = why(e[1])
        check(v == "keep" and tostring(w):find(e[3], 1, true), e[2] .. " kept: " .. tostring(v) .. " " .. tostring(w))
    end
    -- Not only the tracked plan: every trade good, with no plan at all.
    check(not J.Reagents()[7040], "no plan holds Linen Cloth")
    -- Anything in a quiver or ammo pouch, and on the key ring.
    local fam = C_Container.GetContainerNumFreeSlots
    C_Container.GetContainerNumFreeSlots = function(bag) if bag == 1 then return 10, 1 end if bag == 2 then return 10, 2 end return fam(bag) end
    put(1, 1, 7001, 1)
    put(2, 1, 7001, 1)
    check((why(7001, { bag = 1, slot = 1, bagFamily = J.BagFamily(1) })) == "keep", "in a quiver: kept")
    check((why(7001, { bag = 2, slot = 1, bagFamily = J.BagFamily(2) })) == "keep", "in an ammo pouch: kept")
    check((why(7001, { bag = J.KEYRING, slot = 1, bagFamily = J.BagFamily(J.KEYRING) })) == "keep", "on the key ring: kept")
    -- Worn now (a grey pair of gloves) and in an equipment set.
    check((why(7081)) == "junk", "grey gloves in the bags: the rule decides")
    MOCK.equippedIDs[10] = 7081
    check(select(2, why(7081)) == "you are wearing one", "grey gloves you wear: kept")
    MOCK.equippedIDs[10] = nil
    C_EquipmentSet = { GetEquipmentSetIDs = function() return { 1 } end, GetItemIDs = function() return { [10] = 7081 } end }
    check(select(2, why(7081)) == "in an equipment set", "in a set: kept")
    C_EquipmentSet = nil
    -- At the vendor: every kind in the bags, only the trinket and the grey go.
    MOCK.bags[1], MOCK.bags[2] = nil, nil
    C_Container.GetContainerNumFreeSlots = fam
    MOCK.bags[0] = {}
    local slot = 0
    for id in pairs(ITEMS) do
        if id ~= 7090 then slot = slot + 1 put(0, slot, id, 1) end
    end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    TALODDB.sellJunk = true
    MOCK.FireEvent("MERCHANT_SHOW") ticks(60) MOCK.FireEvent("MERCHANT_CLOSED")
    table.sort(MOCK.sold)
    check(#MOCK.sold == 3 and MOCK.sold[1] == 7001 and MOCK.sold[2] == 7002 and MOCK.sold[3] == 7081,
        "only the white trinket, the grey shard and the grey gloves sold: " .. table.concat(MOCK.sold, ","))
end
scenarios.sell_junk_kinds_kept = function() kindsCheck(16001) end
scenarios.sell_junk_kinds_kept_era = function() kindsCheck(11509) end

-- In a quiver at the vendor: the bag's family keeps it (Classic Era).
scenarios.sell_junk_quiver_bag = function()
    local ns = setup(11509)
    local fam = C_Container.GetContainerNumFreeSlots
    C_Container.GetContainerNumFreeSlots = function(bag) if bag == 1 then return 10, 1 end return fam(bag) end
    put(1, 1, 7001, 1)
    put(0, 1, 7001, 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    TALODDB.sellJunk = true
    MOCK.FireEvent("MERCHANT_SHOW") ticks(40) MOCK.FireEvent("MERCHANT_CLOSED")
    check(MOCK.bags[1][1] ~= nil and MOCK.bags[0][1] == nil, "the one in the quiver stays, the one in the backpack sells")
    C_Container.GetContainerNumFreeSlots = fam
    check(ns.Market.Junk.BagFamily(0) == 0, "a plain bag: no family")
end

---------------------------------------------------------------------------
-- Quality
---------------------------------------------------------------------------
scenarios.sell_junk_quality_cap = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    local d = TALODDB
    check(ns.defaults.sellJunkQuality == "gray", "default: gray only")
    check(d.sellJunkQuality == "white" and J.QualityCap() == 1, "chosen: gray and white")
    check((J.Classify(7002, { units = 1 })) == "junk", "a grey sells")
    check((J.Classify(7001, { units = 1 })) == "junk", "a white that passes every rule sells by default")
    -- A white trinket the Auction House pays more for: the rule keeps it.
    ITEMS[7101] = { "Dear Trinket", 1, 20, 40, 15, 0, 0 }
    ns.Prices.Record(7101, 400, 20, time() - 60, 3, "Dear Trinket")
    check((J.Classify(7101, { units = 1 })) == "keep", "a white the AH pays more for: kept")
    ITEMS[7101] = nil
    d.sellJunkQuality = "gray"
    check(J.QualityCap() == 0, "gray only")
    local v, info = J.Classify(7001, { units = 1 })
    check(v == "keep" and info.why:find("gray only", 1, true), "gray only: a white is kept: " .. tostring(info.why))
    check((J.Classify(7002, { units = 1 })) == "junk", "gray only: a grey still sells")
    d.sellJunkQuality = "nonsense"
    check(J.QualityCap() == 0, "an unknown choice is gray only")
    d.sellJunkQuality = "white"
    -- Green is never sold by the rule; the white default does not reach it.
    ITEMS[7100] = { "Green Charm", 2, 20, 40, 15, 0, 0 }
    ns.Prices.Record(7100, 20, 20, time() - 60, 3, "Green Charm")
    v, info = J.Classify(7100, { units = 1 })
    check(v == "keep" and info.why == "better than white", "a green is kept: " .. tostring(info.why))
    -- Marked Always sell by hand for that very item: past the cap and the kind.
    J.SetMark(7100, "always")
    check((J.Classify(7100, { units = 1 })) == "junk", "a green marked by hand: sold")
    J.SetMark(7100, nil)
    check((J.Classify(7010, { units = 1 })) == "keep", "food not marked: kept")
    J.SetMark(7010, "always")
    check((J.Classify(7010, { units = 1 })) == "junk", "food marked by hand: sold")
    check(J.ItemMenu(7010).items[1].tooltip[2] == J.HAND_WHY,
        "the Always sell tooltip")
    check((J.Classify(7011, { units = 1 })) == "keep", "the mark is for that item only: the potion stays")
    J.SetMark(7010, nil)
    d.sellJunkQuality = "gray"
    J.SetMark(7001, "always")
    check((J.Classify(7001, { units = 1 })) == "junk", "gray only, a white marked by hand: sold")
    J.SetMark(7001, nil)
    d.sellJunkQuality = "white"
    -- Unknown quality: never sold, marked or not.
    v, info = J.Classify(7090, { units = 1 })
    check(v == "unknown" and info.why == "quality unknown", "quality unknown: never sold: " .. tostring(v))
    J.SetMark(7090, "always")
    check((J.Classify(7090, { units = 1 })) == "unknown", "quality unknown, marked: still never sold")
    J.SetMark(7090, nil)
    -- The slot's quality stands in when the item's own is not said.
    check((J.Classify(7090, { units = 1, facts = { quality = 0 } })) == "junk", "the bag slot says grey: the rule decides")
    -- At the vendor under Gray only: the white stays, the grey goes.
    d.sellJunkQuality = "gray"
    put(0, 1, 7001, 1)
    put(0, 2, 7002, 1)
    put(0, 3, 7090, 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    d.sellJunk = true
    MOCK.FireEvent("MERCHANT_SHOW") ticks(40) MOCK.FireEvent("MERCHANT_CLOSED")
    check(MOCK.bags[0][1] ~= nil and MOCK.bags[0][2] == nil and MOCK.bags[0][3] ~= nil,
        "gray only: the white and the unknown stay, the grey sold")
    ITEMS[7100] = nil
end

scenarios.sell_junk_quality_setting = function()
    local ns = setup(11509)
    local O = ns.Options
    check(ns.defaults.sellJunkQuality == "gray", "default: gray only")
    check(O.Setting("sellJunkQuality") and O.Setting("sellJunkQuality").home == "settings/ah", "one row in Settings > Auction House")
    local choices = ns.Market.Junk.QUALITY_CHOICES
    check(#choices == 2 and choices[1].label == "Gray and white" and choices[2].label == "Gray only", "the two choices")
    O.OpenSection("ah")
    local b = O.Bindings()
    check(b.sellJunkQuality and b.sellJunkQuality["settings/ah"], "bound there")
    local map = T.uiMap and T.uiMap() or nil
    if map then
        local found
        for _, s in ipairs(map.settings or {}) do if s.key == "sellJunkQuality" then found = s end end
        check(found and found.home == "settings/ah", "ui_map: its one home")
    end
end

---------------------------------------------------------------------------
-- The chat line: every item sold this session, and the Buyback tab
---------------------------------------------------------------------------
scenarios.sell_junk_sold_list = function()
    LinkTypes = { addon = function() end }
    function SetItemRef() end
    function IsModifiedClick() return false end
    local ns = setup(16001)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    put(0, 1, 7001, 3)
    put(0, 2, 7002, 2)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(40) MOCK.FireEvent("MERCHANT_CLOSED") ticks(10)
    local line = soldLine()
    check(line and line:find("5 junk items sold for", 1, true), "sold line: " .. tostring(line))
    check(line and line:find("[what sold]", 1, true), "it links to the list: " .. tostring(line))
    check(line and line:find("The vendor's Buyback tab holds the last 12 until you log out.", 1, true), "the Buyback reminder")
    local raw
    for i = #MOCK.prints, 1, -1 do if tostring(MOCK.prints[i]):find("junk item") then raw = MOCK.prints[i] break end end
    check(raw and raw:find("|Haddon:" .. ns.NAME .. ":do:junklist|h", 1, true), "an addon link: " .. tostring(raw))
    -- A second visit: the list holds every sale of the session.
    put(0, 3, 7001, 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(40) MOCK.FireEvent("MERCHANT_CLOSED") ticks(10)
    check(#J.session == 3, "three sales this session: " .. #J.session)
    -- The link opens the Sold list on the Auction House page (since 0.34.3).
    MOCK.prints = {}
    SetItemRef("addon:" .. ns.NAME .. ":do:junklist", "[what sold]", "LeftButton")
    check(ns.MarketUI.IsShown() and ns.MarketUI.state.view == "junksold", "the click opens the Sold list")
    -- The printed list, where the page cannot open, names every sale.
    J.PrintSession()
    local names = 0
    for _, l in ipairs(MOCK.prints) do
        local p = plain(l)
        if p:find("Plain Trinket", 1, true) or p:find("Gray Shard", 1, true) then names = names + 1 end
    end
    check(names == 3, "every item sold named: " .. names)
    check(printed("Buyback tab holds the last 12"), "the list ends with the Buyback reminder")
    ns.MarketUI.Frame():Hide()
    -- Another addon's link and a modified click do nothing.
    MOCK.prints = {}
    SetItemRef("addon:Other:do:junklist", "x", "LeftButton")
    function IsModifiedClick() return true end
    SetItemRef("addon:" .. ns.NAME .. ":do:junklist", "x", "LeftButton")
    check(#MOCK.prints == 0, "left alone")
    -- /talod ah junk lists them too.
    function IsModifiedClick() return false end
    MOCK.prints = {}
    T.slash("ah junk")
    check(printed("Plain Trinket") and printed("Buyback tab"), "the command lists them")
    LinkTypes = nil
end

-- Without addon links (an older client): the line names the command instead.
scenarios.sell_junk_sold_list_no_links = function()
    LinkTypes = nil
    local ns = setup(11509)
    TALODDB.sellJunk = true
    put(0, 1, 7002, 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(40) MOCK.FireEvent("MERCHANT_CLOSED") ticks(10)
    local line = soldLine()
    check(line and line:find("What sold: " .. plain(ns.Cmd.Text("ah", "junk")), 1, true), "the command: " .. tostring(line))
    check(line and line:find("Buyback tab", 1, true), "the Buyback reminder: " .. tostring(line))
end

---------------------------------------------------------------------------
-- Whites: only plain vendor trash (miscellaneous, subclass Junk) is weighed
---------------------------------------------------------------------------
local function whitesCheck(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    local extra = {
        [7201] = { "Recipe: Tasty Stew", 1, 1, 40, 9, 5, 0, nil, "recipe" },
        [7202] = { "Cat Carrier", 1, 1, 40, 15, 2, 0, nil, "companion pet" },
        [7203] = { "Light Armor Kit", 1, 20, 40, 8, 0, 0, nil, "armor kit" },
        [7204] = { "Glyph of Something", 1, 20, 40, 16, 1, 0, nil, "glyph" },
        [7205] = { "Festive Toy", 1, 1, 40, 15, 4, 0, nil, "miscellaneous Other" },
        [6219] = { "Arclight Spanner", 1, 1, 40, 15, 0, 0, nil, "tool by id (misc Junk)" },
        [4471] = { "Flint and Tinder", 1, 1, 40, 15, 0, 0, nil, "a recipe's tool from the profession data" },
    }
    for id, it in pairs(extra) do
        ITEMS[id] = it
        ns.Prices.Record(id, 20, 20, time() - 600, 3, it[1])
    end
    for id, it in pairs(extra) do
        local v, info = J.Classify(id, { units = 1 })
        check(v == "keep", "white " .. it[9] .. " kept: " .. tostring(v) .. " " .. tostring(info.why))
    end
    check((J.Classify(7001, { units = 1 })) == "junk", "white misc Junk with no tool or open flag: sells")
    -- A lockbox: the bag slot says it can be opened.
    ITEMS[7206] = { "Battered Junkbox", 1, 1, 40, 15, 0, 0 }
    ns.Prices.Record(7206, 20, 20, time() - 600, 3, "Battered Junkbox")
    check((J.Classify(7206, { units = 1 })) == "junk", "the same box with nothing saying it opens: the rule")
    local info = C_Container.GetContainerItemInfo
    C_Container.GetContainerItemInfo = function(bag, slot)
        local t = info(bag, slot)
        if t and bag == 0 and slot == 1 then t.hasLoot = true end
        return t
    end
    put(0, 1, 7206, 1)
    check((J.Classify(7206, { units = 1, bag = 0, slot = 1, facts = J.SlotFacts(0, 1) })) == "keep", "a lockbox (opens): kept")
    C_Container.GetContainerItemInfo = info
    -- Or its tooltip says Locked.
    MOCK.tooltipLines[7206] = { "Locked" }
    check((J.Classify(7206, { units = 1, bag = 0, slot = 1, facts = J.SlotFacts(0, 1) })) == "keep", "a locked box: kept")
    MOCK.bags[0][1] = nil
    -- A white trinket with a Use: line, and one whose tooltip cannot be read.
    ITEMS[7208] = { "Odd Whistle", 1, 1, 40, 15, 0, 0 }
    ns.Prices.Record(7208, 20, 20, time() - 600, 3, "Odd Whistle")
    check((J.Classify(7208, { units = 1 })) == "junk", "no Use: line: the rule")
    MOCK.tooltipLines[7208] = { "Use: Blow the whistle." }
    local v0, i0 = J.Classify(7208, { units = 1 })
    check(v0 == "keep" and i0.why == "white with a Use: effect", "a Use: line: kept: " .. tostring(i0.why))
    MOCK.tooltipLines[7208] = nil
    MOCK.tooltipUnreadable[7208] = true
    v0, i0 = J.Classify(7208, { units = 1 })
    check(v0 == "keep" and i0.why:find("could not be read", 1, true), "tooltip unreadable: kept: " .. tostring(i0.why))
    local TI = C_TooltipInfo
    C_TooltipInfo = nil
    MOCK.tooltipUnreadable[7208] = nil
    check((J.Classify(7208, { units = 1 })) == "keep", "no tooltip data on this client: kept")
    check((J.Classify(7002, { units = 1 })) == "junk", "a grey needs no tooltip")
    C_TooltipInfo = TI
    ITEMS[7208] = nil
    -- A soul shard in a soul bag; a marked item in a quiver.
    local fam = C_Container.GetContainerNumFreeSlots
    C_Container.GetContainerNumFreeSlots = function(bag)
        if bag == 1 then return 10, 4 end
        if bag == 2 then return 10, 1 end
        if bag == 3 then return 10, 32 end
        if bag == 4 then return 10, 2 end
        return fam(bag)
    end
    ITEMS[7207] = { "Soul Shard", 1, 20, 40, 15, 0, 0 }
    ns.Prices.Record(7207, 20, 20, time() - 600, 3, "Soul Shard")
    put(1, 1, 7207, 1)
    local v, why = J.Classify(7207, { units = 1, bag = 1, slot = 1, bagFamily = J.BagFamily(1) })
    check(v == "keep" and why.why == "in a soul bag", "soul bag: kept: " .. tostring(why.why))
    J.SetMark(7001, "always")
    put(2, 1, 7001, 1)
    check((J.Classify(7001, { units = 1, bag = 2, slot = 1, bagFamily = J.BagFamily(2) })) == "keep", "marked, in a quiver: kept")
    put(4, 1, 7001, 1)
    check((J.Classify(7001, { units = 1, bag = 4, slot = 1, bagFamily = J.BagFamily(4) })) == "keep", "marked, in an ammo pouch: kept")
    put(3, 1, 7001, 1)
    check((J.Classify(7001, { units = 1, bag = 3, slot = 1, bagFamily = J.BagFamily(3) })) == "keep", "marked, in a herb bag: kept")
    J.SetMark(7001, nil)
    -- At the vendor: only the backpack's plain trash goes.
    TALODDB.sellJunk = true
    put(0, 2, 7001, 1)
    put(0, 3, 7202, 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(60) MOCK.FireEvent("MERCHANT_CLOSED")
    table.sort(MOCK.sold)
    check(#MOCK.sold == 1 and MOCK.sold[1] == 7001 and MOCK.bags[2][1] ~= nil and MOCK.bags[1][1] ~= nil,
        "only the plain trinket in the backpack sold: " .. table.concat(MOCK.sold, ","))
    C_Container.GetContainerNumFreeSlots = fam
    for id in pairs(extra) do ITEMS[id] = nil end
    ITEMS[7206], ITEMS[7207] = nil, nil
end
scenarios.sell_junk_whites_allowlist = function() whitesCheck(16001) end
scenarios.sell_junk_whites_allowlist_era = function() whitesCheck(11509) end

---------------------------------------------------------------------------
-- Frame cost: the plan list is built once per visit, never by a sale
---------------------------------------------------------------------------
local function frameCheck(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    -- This thread's CPU clock (tests/run.py; os.clock is wall time on Windows).
    local cpu = TALOD_CPU_MS or function() return os.clock() * 1000 end
    -- A profession plan that takes 8 ms to build (a large one does in game).
    local builds, build = 0, J.BuildReagents
    J.BuildReagents = function()
        builds = builds + 1
        local t = cpu()
        while cpu() - t < 8 do end
        return build()
    end
    -- The Sell junk part of each frame (its tick: the sale step and the report),
    -- over three to five visits (T.frameRule: the first visit's worst, the median
    -- of the visits' worsts, each frame at its cheapest); the collector stopped
    -- while a frame runs, a step of it between frames.
    local spent, step, due = 0, J.Step, J.ReportDue
    J.Step = function(...) local t = cpu() step(...) spent = spent + cpu() - t end
    J.ReportDue = function(...) local t = cpu() due(...) spent = spent + cpu() - t end
    local runs = {}
    for run = 1, 5 do
        MOCK.sold = {}
        MOCK.bags[0] = {}
        for s = 1, 12 do put(0, s, s % 2 == 0 and 7001 or 7002, 1) end
        MOCK.FireEvent("BAG_UPDATE_DELAYED")
        ticks(2)
        builds = 0
        ns.Data.Changed("crafttrack")       -- the plan changed before the visit: built once at the vendor
        MOCK.FireEvent("MERCHANT_SHOW")
        local costs = {}
        for i = 1, 120 do
            spent = 0
            collectgarbage("step", 64)
            collectgarbage("stop")
            MOCK.Tick(0.25)
            collectgarbage("restart")
            costs[i] = spent
        end
        runs[run] = costs
        MOCK.FireEvent("MERCHANT_CLOSED")
        check(#MOCK.sold == 12, "everything sold: " .. #MOCK.sold)
        check(builds <= 1, "the plan was built at most once this visit: " .. builds)
        ticks(2)
        if run >= 3 and T.frameHeld(runs) <= T.FRAME_LIMIT then break end
    end
    J.Step, J.ReportDue = step, due
    T.frameRule("Sell junk at the vendor (" .. iface .. ")", runs)
    -- Equipment changing mid-visit refreshes the worn and set lists, not the plan.
    builds = 0
    for s = 1, 6 do put(0, s, 7002, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(1)
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 10, false)
    ticks(60)
    MOCK.FireEvent("MERCHANT_CLOSED")
    check(builds <= 1, "equipment change: no plan rebuild: " .. builds)
    check(#MOCK.sold == 18, "the visit still sold everything: " .. #MOCK.sold)
    J.BuildReagents = build
end
scenarios.sell_junk_frame_plan = function() frameCheck(16001) end
scenarios.sell_junk_frame_plan_era = function() frameCheck(11509) end

-- Each spell check is asked on its own: no SpellIsTargeting, a spell on the cursor.
scenarios.sell_junk_spell_check_each = function()
    local ns = setup(16001)
    TALODDB.sellJunk = true
    for s = 1, 3 do put(0, s, 7002, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    SpellIsTargeting = nil
    CursorHasSpell = function() return true end
    MOCK.FireEvent("MERCHANT_SHOW") ticks(30) MOCK.FireEvent("MERCHANT_CLOSED")
    check(#MOCK.usedItems == 0, "a spell on the cursor, no SpellIsTargeting: nothing used: " .. #MOCK.usedItems)
    CursorHasSpell = nil
    check(not ns.Market.Junk.Running(), "no sale running")
end
