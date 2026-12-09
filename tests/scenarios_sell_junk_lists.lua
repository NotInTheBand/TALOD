-- Sell junk's own area on the Auction House page (MarketUI.lua, Market.lua):
-- Auction House › Sell junk with three views. Sold: every sale of the session
-- with its icon, link tooltip, count and coins, the Buyback note, an empty
-- state, opened from the chat line's [what sold] link and from Settings ›
-- Auction House, the same entries /talod ah junk prints. Always sell and
-- Never sell: the account's per-item marks with the date each was added;
-- items go on by a typed link / ID / whole name, Shift-click into the box, a
-- drop from the bags, the right-click menu (Sold rows, Sell rows, the lists),
-- or /talod ah junk always|never add|remove; one click takes one off (Undo),
-- the menu moves it. An item on Always sell sells even when its kind is
-- protected, never from a quiver, ammo pouch or soul bag. The dates are a
-- Store.DEFS store (sellJunkMarkedAt) with its load check. Frame cost at 1000
-- entries per list.
local scenarios, T = ...
local check, boot = T.check, T.boot

-- name, quality, max stack, sell price, class, subclass, bind, equip slot.
local ITEMS = {
    [7001] = { "Plain Trinket", 1, 20, 40, 15, 0, 0 },          -- white vendor trash: sells by the rule
    [7002] = { "Gray Shard", 0, 20, 30, 15, 0, 0 },             -- grey: sells by the rule
    [7010] = { "Tough Jerky", 1, 20, 25, 0, 5, 0 },             -- food: protected
    [7011] = { "Spiced Jerky", 1, 20, 25, 0, 5, 0 },            -- food: protected
    [7040] = { "Coarse Weft", 1, 20, 25, 7, 5, 0 },             -- trade goods: protected
    [7070] = { "Torn Letter", 1, 1, 25, 12, 0, 4 },             -- quest item
    [7095] = { "Twin Stone", 1, 20, 25, 15, 0, 0 },             -- two items share this name
    [7096] = { "Twin Stone", 1, 20, 25, 15, 0, 0 },
}

-- The client finds a loaded item by its whole name (one of two of a name).
local byName
local function BYNAME()
    if not byName then
        byName = {}
        for k, it in pairs(ITEMS) do
            local low = it[1]:lower()
            if not byName[low] or k < byName[low] then byName[low] = k end
        end
    end
    return byName
end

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

local function setup(iface, links)
    if links then
        LinkTypes = { addon = function() end }
        function SetItemRef() end
        function IsModifiedClick() return false end
    else
        LinkTypes = nil
    end
    MOCK.bags[0] = {}
    MOCK.money = 10000
    vendor()
    function GetItemInfo(id)
        if type(id) == "string" then
            local n = tonumber(id:match("item:(%d+)"))
            if n then id = n else id = BYNAME()[id:lower()] end
        end
        local it = ITEMS[id]
        if not it then return nil end
        return it[1], link(id), it[2], 10, 1, "", "", it[3], it[8] or "", 134000 + id, it[4], it[5], it[6], it[7]
    end
    -- Names only for the items this test knows (the mock names any number).
    C_Item.GetItemNameByID = function(id) local it = ITEMS[id] return it and it[1] or nil end
    -- The cursor: an item picked up from the bags.
    function GetCursorInfo()
        local c = MOCK.cursor
        if not c then return nil end
        return "item", tonumber(c.link:match("item:(%d+)")), c.link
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
    ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }
    C_Item.IsBound = function() return false end
    return ns
end

local function ticks(n) for _ = 1, n or 1 do MOCK.Tick(0.25) end end
local function plain(s)
    s = tostring(s or "")
    return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|H.-|h", ""):gsub("|h", ""))
end
-- A chat line holding `text` (colour codes and coin icons left out).
local function said(text)
    for _, l in ipairs(MOCK.prints) do if plain(l):find(text, 1, true) then return true end end
    return false
end

local function visit()
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(40) MOCK.FireEvent("MERCHANT_CLOSED") ticks(10)
end

-- The rows a list shows (headers left out), drawn tall enough for all.
local function rows(list)
    local h = list._height
    list._height = 4000
    list:Draw()
    list._height = h
    local out = {}
    for _, r in ipairs(list.rows) do
        if r:IsShown() and r.item and not r.item.header then out[#out + 1] = r end
    end
    return out
end
local function rowWith(list, text)
    for _, r in ipairs(rows(list)) do
        if plain(r.item.text):find(text, 1, true) then return r end
    end
end
local function view(ns, key) return ns.MarketUI.views[key] end
local function menuPick(label)
    local menu = TALODContextMenu
    if not (menu and menu:IsShown()) then return false end
    for _, r in ipairs(rows(menu.list)) do
        if plain(r.item.text):find(label, 1, true) == 1 then r:Fire("OnClick", "LeftButton") return true end
    end
    return false
end

---------------------------------------------------------------------------
-- 1. The Sold list shows the sales with their coins, and the note
---------------------------------------------------------------------------
scenarios.sell_junk_sold_page = function()
    local ns = setup(16001, true)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    put(0, 1, 7001, 3)
    put(0, 2, 7002, 2)
    visit()
    check(#J.session == 2, "two sales: " .. #J.session)
    check(ns.Nav.Go("ah", "junk", "Sold"), "the page opens on Sell junk › Sold")
    local v = view(ns, "junksold")
    check(v and v:IsShown() and ns.MarketUI.state.view == "junksold", "the Sold view shows")
    local shown = rows(v.list)
    check(#shown == 2, "one row per sale: " .. #shown)
    for _, r in ipairs(shown) do
        local e
        for _, s in ipairs(J.session) do if r.item.link == s.link then e = s end end
        check(e ~= nil, "the row is a sale: " .. plain(r.item.text))
        if e then
            check(r.item.icon ~= nil, "an icon")
            check(plain(r.item.text):find(ITEMS[tonumber(e.link:match("item:(%d+)"))][1], 1, true), "the item's name")
            check(r.item.cols[1] == ns.Coins(e.copper), "its coins (coin icons): " .. tostring(r.item.cols[1]))
            check(r.item.cols[1]:find("CopperIcon", 1, true) or r.item.cols[1]:find("SilverIcon", 1, true), "drawn as coins")
            check(r.item.cols[2] == tostring(e.n), "the count: " .. tostring(r.item.cols[2]))
        end
    end
    -- Newest first; the trinket stack (3 x 40c) brought 1s 20c.
    check(rowWith(v.list, "Plain Trinket").item.cols[1] == ns.Coins(120), "the trinkets brought 1s 20c")
    check(v.card.sub:GetText():find("Buy back at a vendor (last 12, until logout)", 1, true), "the Buyback note")
    check(plain(v.card.sub:GetText()):find("5 items for", 1, true), "the total: " .. plain(v.card.sub:GetText()))
    -- Hover: the item's own tooltip with the sale under it.
    local got
    local item = ns.Tooltip.Item
    ns.Tooltip.Item = function(_, l, extra) got = { l, extra } end
    rowWith(v.list, "Gray Shard"):Fire("OnEnter")
    ns.Tooltip.Item = item
    check(got and got[1] == link(7002) and plain(got[2][1][1]):find("sold 2 for", 1, true), "the link tooltip with the sale")
    -- A third sale redraws the open list.
    put(0, 3, 7001, 1)
    view(ns, "junksold"):Hide()
    visit()
    ns.Nav.Go("ah", "junk", "Sold")
    check(#rows(view(ns, "junksold").list) == 3, "the new sale is listed")
    LinkTypes = nil
end

---------------------------------------------------------------------------
-- 2. Nothing sold: the empty state
---------------------------------------------------------------------------
scenarios.sell_junk_sold_empty = function()
    local ns = setup(11509, false)
    ns.Nav.Go("ah", "junk", "Sold")
    local v = view(ns, "junksold")
    check(v and v:IsShown(), "the Sold view opens")
    local r = v.list.items[1]
    check(#v.list.items == 1 and plain(r and r.text):find("Nothing sold by Sell junk this session", 1, true),
        "the empty state: " .. plain(r and r.text))
    check(v.card.sub:GetText():find("Buy back at a vendor (last 12, until logout)", 1, true), "the note stays")
    check(plain(v:Footer()):find("Sell junk:", 1, true), "the footer says where Sell junk stands")
end

---------------------------------------------------------------------------
-- 3. The chat line's link and the Settings buttons open it
---------------------------------------------------------------------------
scenarios.sell_junk_sold_ways_in = function()
    local ns = setup(16001, true)
    local J = ns.Market.Junk
    ns.Utils.HookLinks()
    TALODDB.sellJunk = true
    put(0, 1, 7001, 2)
    visit()
    local raw
    for i = #MOCK.prints, 1, -1 do if tostring(MOCK.prints[i]):find("junk item") then raw = MOCK.prints[i] break end end
    check(raw and raw:find("|Haddon:" .. ns.NAME .. ":do:junklist|h[what sold]", 1, true), "the chat line links: " .. tostring(raw))
    -- The link opens the Sold list (no chat dump).
    MOCK.prints = {}
    SetItemRef("addon:" .. ns.NAME .. ":do:junklist", "[what sold]", "LeftButton")
    check(ns.MarketUI.IsShown() and ns.MarketUI.state.view == "junksold", "the link opens Auction House › Sell junk › Sold")
    check(not said("Sell junk sold this session"), "and prints nothing")
    ns.MarketUI.Frame():Hide()
    -- Settings › Auction House › Sell junk: three buttons.
    ns.Options.OpenSection("ah")
    local b = J.settingsButtons
    check(b and b.sold and b.always and b.never, "the buttons are built")
    b.sold:Click()
    check(ns.MarketUI.IsShown() and ns.MarketUI.state.view == "junksold", "What it sold opens the Sold list")
    b.always:Click()
    check(ns.MarketUI.state.view == "junkalways", "Always sell list opens Always sell")
    b.never:Click()
    check(ns.MarketUI.state.view == "junknever", "Never sell list opens Never sell")
    -- Without addon links the line names the command.
    LinkTypes = nil
    check(J.ListLink():find(plain(ns.Cmd.Text("ah", "junk")), 1, true), "no links: the command")
end

---------------------------------------------------------------------------
-- 4. The command prints the same entries the list shows
---------------------------------------------------------------------------
scenarios.sell_junk_sold_command = function()
    local ns = setup(16001, true)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    put(0, 1, 7001, 3)
    put(0, 2, 7002, 2)
    visit()
    put(0, 3, 7002, 1)
    visit()
    ns.Nav.Go("ah", "junk", "Sold")
    local listed = {}
    for _, r in ipairs(rows(view(ns, "junksold").list)) do listed[#listed + 1] = plain(r.item.text) .. "|" .. plain(r.item.cols[2]) end
    MOCK.prints = {}
    T.slash("ah junk")
    local lines = {}
    for _, l in ipairs(MOCK.prints) do
        local p = plain(l)
        local name, n = p:match("%[(.-)%] x(%d+)")
        if name then lines[#lines + 1] = name .. "|" .. n end
    end
    check(#lines == 3 and #listed == 3, "three entries each: " .. #lines .. ", " .. #listed)
    for i = 1, 3 do check(lines[i] == listed[i], "entry " .. i .. ": " .. tostring(lines[i]) .. " = " .. tostring(listed[i])) end
    check(said("Buyback tab"), "the command keeps the Buyback reminder")
end

---------------------------------------------------------------------------
-- 5. Right-click: Always sell / Never sell (one click each, on and off), Clear
---------------------------------------------------------------------------
scenarios.sell_junk_sold_menu = function()
    local ns = setup(16001, true)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    put(0, 1, 7001, 1)
    visit()
    ns.Nav.Go("ah", "junk", "Sold")
    MOCK.cursorX, MOCK.cursorY = 300, 300
    local function menu() rowWith(view(ns, "junksold").list, "Plain Trinket"):Fire("OnClick", "RightButton") end
    menu()
    check(TALODContextMenu and TALODContextMenu:IsShown(), "right-click opens the menu")
    check(menuPick("Always sell") and J.Mark(7001) == "always", "Always sell: one click marks it")
    check(TALODDB.sellJunkMarks[7001] == "always" and type(TALODDB.sellJunkMarkedAt[7001]) == "number",
        "in the existing marks, with the time it was added")
    menu()
    check(menuPick("Never sell") and J.Mark(7001) == "never", "Never sell: one click moves it")
    menu()
    check(menuPick("Never sell") and J.Mark(7001) == nil, "again: off the list")
    menu()
    local clear
    for _, r in ipairs(rows(TALODContextMenu.list)) do if plain(r.item.text):find("Clear", 1, true) then clear = r end end
    check(clear and clear.item.pick == nil, "Clear: nothing to clear")
    menuPick("Always sell")
    menu()
    check(menuPick("Clear") and J.Mark(7001) == nil and TALODDB.sellJunkMarkedAt[7001] == nil, "Clear takes it off")
    -- The same menu on Auction House › Sell rows.
    put(0, 2, 7040, 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    ns.Nav.Go("ah", "sell")
    local r = rowWith(view(ns, "sell").list, "Coarse Weft")
    r:Fire("OnClick", "RightButton")
    check(menuPick("Never sell") and J.Mark(7040) == "never", "Sell rows: the same menu")
    -- Each entry's tooltip is lines (it used to be a bare string).
    local m = J.ItemMenu(7040)
    check(type(m.items[1].tooltip) == "table" and m.items[2].selected, "menu tooltips are lines; the current list marked")
end

---------------------------------------------------------------------------
-- 6. Always sell / Never sell: add, remove, move, dates
---------------------------------------------------------------------------
scenarios.sell_junk_lists_add_remove = function()
    local ns = setup(16001, true)
    local J = ns.Market.Junk
    ns.Nav.Go("ah", "junk", "Always sell")
    local v = view(ns, "junkalways")
    check(v and v:IsShown(), "Always sell opens")
    check(plain(v.list.items[1] and v.list.items[1].text):find("Nothing on Always sell", 1, true), "empty at first")
    local function typed(text)
        v.input:SetText(text)
        v.input:Fire("OnTextChanged")
        v.input:Fire("OnEnterPressed")
        return plain(v.status:GetText())
    end
    -- A link, an ID, a whole name (any case).
    check(typed(link(7010)):find("Added Tough Jerky to Always sell", 1, true) and J.Mark(7010) == "always", "by link")
    check(v.input:GetText() == "", "the box is emptied")
    check(typed("7040"):find("Added Coarse Weft", 1, true) and J.Mark(7040) == "always", "by ID")
    check(typed("plain trinket"):find("Added Plain Trinket", 1, true) and J.Mark(7001) == "always", "by whole name")
    -- Not found and two of a name: never a guess.
    local s = typed("Plain")
    check(s:find("Not found", 1, true) and J.Mark(7002) == nil, "a part of a name adds nothing: " .. s)
    check(v.input:GetText() == "Plain", "the typed text stays")
    s = typed("Unheard Of Thing")
    check(s:find('Not found: "Unheard Of Thing"', 1, true), "an unknown name: not found")
    s = typed("999999")
    check(s:find("Not found: no item 999999", 1, true), "an unknown ID: not found")
    s = typed("Twin Stone")
    check(s:find("2 items are named", 1, true) and s:find("7095", 1, true) and s:find("7096", 1, true)
        and J.Mark(7095) == nil and J.Mark(7096) == nil, "two items of a name: the IDs, nothing added: " .. s)
    -- While typing: matches suggested, none picked.
    v.input:SetText("jerk")
    v.input:Fire("OnTextChanged")
    s = plain(v.status:GetText())
    check(s:find("Matches:", 1, true) and s:find("Spiced Jerky", 1, true) and J.Mark(7011) == nil, "suggestions: " .. s)
    -- Rows: icon, name in its quality colour, the date added, the plain warning.
    local list = rows(v.list)
    check(#list == 3, "three on the list: " .. #list)
    local r = rowWith(v.list, "Tough Jerky")
    check(r.item.icon ~= nil and r.item.text:find("|cff", 1, true), "icon and quality colour")
    check(r.item.cols[1] == date("%Y-%m-%d", TALODDB.sellJunkMarkedAt[7010]), "the date added: " .. tostring(r.item.cols[1]))
    check(plain(r.item.text):find("Tough Jerky · Sold whatever its kind or quality (conjured: once you confirm)", 1, true)
        and not plain(r.item.text):find("Applies to every copy", 1, true), "the row says the short rule: " .. plain(r.item.text))
    local got
    local item = ns.Tooltip.Item
    ns.Tooltip.Item = function(_, l, extra) got = extra end
    r:Fire("OnEnter")
    ns.Tooltip.Item = item
    local tipText = ""
    for _, e in ipairs(got or {}) do tipText = tipText .. plain(e[1]) .. "\n" end
    check(tipText:find("Sold whatever its kind or quality (a conjured item only once you confirm it, see chat). Applies to every copy. Never from quiver, ammo, soul or profession bags.", 1, true), "the tooltip says it too: " .. tipText)
    local menuTip = table.concat(J.ItemMenu(7010).items[1].tooltip, "\n")
    check(menuTip:find("Sold whatever its kind or quality (a conjured item only once you confirm it, see chat). Applies to every copy. Never from quiver, ammo, soul or profession bags.", 1, true), "and the menu: " .. menuTip)
    -- One click removes; Undo puts it back with its date.
    local at = TALODDB.sellJunkMarkedAt[7010]
    MOCK.now = MOCK.now + 100
    r:Fire("OnClick", "LeftButton")
    check(J.Mark(7010) == nil and v.undoButton:IsShown(), "one click takes it off")
    check(#rows(v.list) == 2, "two left")
    v.undoButton:Click()
    check(J.Mark(7010) == "always" and TALODDB.sellJunkMarkedAt[7010] == at, "Undo: back, with its old date")
    -- Move: Never sell from the row's menu; it leaves Always sell.
    MOCK.cursorX, MOCK.cursorY = 300, 300
    rowWith(v.list, "Coarse Weft"):Fire("OnClick", "RightButton")
    check(menuPick("Never sell") and J.Mark(7040) == "never", "moved by the menu")
    check(not rowWith(v.list, "Coarse Weft"), "gone from Always sell")
    ns.Nav.Go("ah", "junk", "Never sell")
    local nv = view(ns, "junknever")
    check(rowWith(nv.list, "Coarse Weft") ~= nil, "on Never sell")
    check(not plain(rowWith(nv.list, "Coarse Weft").item.text):find("protected", 1, true), "no Always-sell warning there")
    -- Adding an item that is on the other list moves it, with a new date.
    nv.input:SetText("Plain Trinket")
    nv.input:Fire("OnEnterPressed")
    check(J.Mark(7001) == "never" and plain(nv.status:GetText()):find("Moved Plain Trinket from Always sell to Never sell", 1, true),
        "adding moves: " .. plain(nv.status:GetText()))
    check(TALODDB.sellJunkMarkedAt[7001] == time(), "the date it went on Never sell")
end

---------------------------------------------------------------------------
-- 7. Drag from the bags and Shift-click into the box
---------------------------------------------------------------------------
scenarios.sell_junk_lists_drop_and_link = function()
    local ns = setup(11509, false)
    local J = ns.Market.Junk
    ChatEdit_InsertLink = function() return false end
    ns.Nav.Go("ah", "junk", "Never sell")
    local v = view(ns, "junknever")
    -- Picked up from the bags, let go on the drop box.
    put(0, 1, 7040, 5)
    C_Container.PickupContainerItem(0, 1)
    check(MOCK.cursor ~= nil, "on the cursor")
    v.drop:Fire("OnReceiveDrag")
    check(J.Mark(7040) == "never" and MOCK.cursor ~= nil, "dropped on the box: added, the item left on the cursor")
    check(MOCK.bags[0][1] ~= nil, "the item itself stays in the bag")
    ClearCursor()
    -- A click on a row while an item is on the cursor: nothing added, the row left alone.
    put(0, 2, 7001, 1)
    C_Container.PickupContainerItem(0, 2)
    local r = rows(v.list)[1]
    r:Fire("OnMouseDown")
    r:Fire("OnClick", "LeftButton")
    check(J.Mark(7001) == nil and J.Mark(7040) == "never", "a click on a row: nothing added, nothing taken off")
    -- Let go on a row (a drop): added.
    r:Fire("OnReceiveDrag")
    check(J.Mark(7001) == "never", "dropped on a row: added")
    ClearCursor()
    -- And on the empty part of the list.
    put(0, 3, 7002, 1)
    C_Container.PickupContainerItem(0, 3)
    v.list:Fire("OnReceiveDrag")
    check(J.Mark(7002) == "never", "dropped on the list")
    ClearCursor()
    -- Nothing on the cursor: the drop box does nothing.
    v.drop:Click()
    check(#J.MarkList("never") == 3, "an empty click adds nothing")
    -- Shift-click: the game puts the link where the keyboard is; the box takes it.
    v.input.HasFocus = function() return true end
    ChatEdit_InsertLink(link(7010))
    check(v.input:GetText() == link(7010), "the link is in the box")
    check(plain(v.status:GetText()):find("Ready: Tough Jerky", 1, true), "ready to add")
    v.input:Fire("OnEnterPressed")
    check(J.Mark(7010) == "never", "Enter adds it")
    -- A box without the keyboard is left alone.
    v.input.HasFocus = function() return false end
    ChatEdit_InsertLink(link(7011))
    check(v.input:GetText() == "", "no focus: nothing put in the box")
end

---------------------------------------------------------------------------
-- 8. /talod ah junk always|never add|remove <item>, /talod ah junk lists
---------------------------------------------------------------------------
scenarios.sell_junk_lists_commands = function()
    local ns = setup(16001, true)
    local J = ns.Market.Junk
    MOCK.prints = {}
    T.slash("ah junk always add " .. link(7010))
    check(J.Mark(7010) == "always" and said("Added Tough Jerky to Always sell"), "always add <link>")
    T.slash("ah junk never add 7040")
    check(J.Mark(7040) == "never", "never add <ID>")
    T.slash("ah junk always add Plain Trinket")
    check(J.Mark(7001) == "always", "always add <name>")
    T.slash("ah junk never add Plain Trinket")
    check(J.Mark(7001) == "never" and said("Moved Plain Trinket"), "never add moves it")
    MOCK.prints = {}
    T.slash("ah junk always add Plain")
    check(said("Not found") and J.Mark(7002) == nil, "a part of a name: not found")
    T.slash("ah junk always remove Coarse Weft")
    check(J.Mark(7040) == "never" and said("is not on Always sell"), "remove from the wrong list: nothing")
    T.slash("ah junk never remove coarse weft")
    check(J.Mark(7040) == nil and said("Took Coarse Weft off Never sell"), "never remove <name>")
    MOCK.prints = {}
    T.slash("ah junk lists")
    check(said("Always sell (1):") and said("Tough Jerky") and said("Never sell (1):") and said("Plain Trinket"),
        "lists: both lists")
    check(said(date("%Y-%m-%d", TALODDB.sellJunkMarkedAt[7010])), "with the date added")
    MOCK.prints = {}
    T.slash("ah junk wobble")
    check(said("junk lists"), "anything else: how to use it")
    MOCK.prints = {}
    T.slash("ah junk")
    check(said("Sell junk:") and said("nothing sold this session"), "the bare command as before")
end

---------------------------------------------------------------------------
-- 9. The lists at a vendor: listed food sells, unlisted not, never from an
--    ammo pouch; Never sell keeps what the rule would sell; protected stays
---------------------------------------------------------------------------
scenarios.sell_junk_lists_at_vendor = function()
    local ns = setup(16001, true)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    local fam = C_Container.GetContainerNumFreeSlots
    C_Container.GetContainerNumFreeSlots = function(bag)
        if bag == 1 then return 10, 2 end   -- an ammo pouch
        if bag == 2 then return 10, 4 end   -- a soul bag
        return fam(bag)
    end
    J.AddItem("always", 7010)              -- Tough Jerky: food, on Always sell
    J.AddItem("always", 7070)              -- a quest item on Always sell: still kept
    J.AddItem("never", 7001)               -- Plain Trinket: the rule would sell it
    put(0, 1, 7010, 4)                     -- listed food in the backpack
    put(0, 2, 7011, 4)                     -- unlisted food
    put(1, 1, 7010, 2)                     -- listed food in the ammo pouch
    put(2, 1, 7010, 3)                     -- listed food in the soul bag
    put(0, 3, 7001, 2)                     -- on Never sell
    put(0, 4, 7002, 1)                     -- a grey: the rule sells it
    put(0, 5, 7070, 1)                     -- the quest item
    visit()
    local soldIds = {}
    for _, id in ipairs(MOCK.sold) do soldIds[id] = (soldIds[id] or 0) + 1 end
    check(soldIds[7010] == 1 and MOCK.bags[0][1] == nil, "listed food sells (the backpack stack)")
    check(MOCK.bags[1][1] ~= nil, "listed food in an ammo pouch stays")
    check(MOCK.bags[2][1] ~= nil, "listed food in a soul bag stays")
    check(not soldIds[7011] and MOCK.bags[0][2] ~= nil, "unlisted food stays")
    check(not soldIds[7001] and MOCK.bags[0][3] ~= nil, "Never sell keeps what the rule would sell")
    check(soldIds[7002] == 1, "the grey sells by the rule")
    check(not soldIds[7070] and MOCK.bags[0][5] ~= nil, "a quest item stays, listed or not")
    local verdict, info = J.Classify(7010, { units = 4 })
    check(verdict == "junk" and info.why == "Sold whatever its kind or quality (a conjured item only once you confirm it, see chat). Applies to every copy. Never from quiver, ammo, soul or profession bags.", "the junk line says why: " .. tostring(info.why))
    C_Container.GetContainerNumFreeSlots = fam
end

---------------------------------------------------------------------------
-- 10. The dates are a store: a bad shape is set aside, never deleted
---------------------------------------------------------------------------
scenarios.sell_junk_lists_store = function()
    local ns = boot(16001)
    TALODDB.sellJunkMarks = { [7010] = "always", [7001] = "never" }
    TALODDB.sellJunkMarkedAt = { [7010] = 1700000000, [7001] = "yesterday", bad = 5 }
    ns.Store.Load()
    local m = TALODDB.sellJunkMarkedAt
    check(m[7010] == 1700000000 and m[7001] == nil and m.bad == nil, "good entries kept, bad ones out")
    local q, seen = TALODDB.store.quarantine, {}
    for _, e in ipairs(q or {}) do if e.key == "sellJunkMarkedAt" then seen[#seen + 1] = e.path end end
    check(#seen == 2, "both bad entries set aside: " .. table.concat(seen, ", "))
    check(TALODDB.sellJunkMarks[7001] == "never", "the mark itself is untouched")
    TALODDB.sellJunkMarkedAt = "oops"
    ns.Store.Load()
    check(type(TALODDB.sellJunkMarkedAt) == "table", "a wrong shape becomes an empty table")
    local whole = false
    for _, e in ipairs(TALODDB.store.quarantine) do
        if e.key == "sellJunkMarkedAt" and e.path == "sellJunkMarkedAt" and e.value == "oops" then whole = true end
    end
    check(whole, "and the old value is set aside")
    check(ns.Store.Known("sellJunkMarkedAt"), "a declared key (no sweep)")
end

---------------------------------------------------------------------------
-- 11. The interface map has the new tab, views, controls and commands
---------------------------------------------------------------------------
scenarios.sell_junk_lists_ui_map = function()
    local dir = (EXTRA_SCENARIO_FILES[1] or ""):match("^(.*)/[^/]*$") or (ADDON_DIR .. "/tests")
    local map = assert(loadfile(dir .. "/ui_map.lua"))()
    local ah
    for _, g in ipairs(map.nav) do for _, p in ipairs(g.pages) do if p.key == "ah" then ah = p end end end
    local tabs = table.concat(ah.tabs, ",")
    check(tabs == "Today,Buy,Sell,Sell junk,My auctions,Prices", "the tab: " .. tabs)
    check(table.concat(ah.views["Sell junk"] or {}, ",") == "Sold,Always sell,Never sell", "its views")
    for _, route in ipairs({ "ah/junk", "ah/junk#Sold", "ah/junk#Always sell", "ah/junk#Never sell" }) do
        check(map.locations[route] ~= nil, "location " .. route)
    end
    for _, id in ipairs({ "ah.junk.sold.list", "ah.junk.sold.menu", "ah.junk.lists.add", "ah.junk.lists.drop",
        "ah.junk.lists.remove", "ah.junk.lists.undo", "ah.junk.lists.menu", "ah.set.junk.buttons",
        "ah.cmd.junk-lists", "ah.cmd.junk-mark", "ah.link.junklist" }) do
        check(map.nodes[id] ~= nil, "node " .. id)
    end
    local cmds = {}
    for _, row in ipairs(map.commands) do cmds[row.id] = row end
    check(cmds["ah.cmd.junk"] and cmds["ah.cmd.junk"].ui == "ah/junk", "the command's place is the Sold list")
    check(cmds["ah.cmd.junk-lists"] and cmds["ah.cmd.junk-mark"], "the new commands")
end

---------------------------------------------------------------------------
-- 12. Frame cost: 1000 sales, 1000 Always sell, 1000 Never sell
---------------------------------------------------------------------------
-- Each step is what one frame does after one click, key or event, timed on
-- this thread's CPU clock (TALOD_CPU_MS, tests/run.py; os.clock is wall time on
-- Windows), the collector stopped while a step is timed (its pauses are the
-- client's business) and a step of it between them. Each step runs several
-- times (what it needs set up again runs outside the timing). The first five
-- times of every step are five runs for T.frameRule: run k is each step's k-th
-- time, so run 1 is every step done for the first time; it holds the first
-- run's worst, the median of the runs' worsts and each step at its cheapest.
-- A busy machine adds CPU time to single frames (a sibling hardware thread,
-- the shared cache): the first run is one sample per step, so the rule is
-- judged over up to 3 fresh loads, each frame at its cheapest
-- (T.frameRuleFresh). mutant: the near-miss test of that, a first-time cost
-- just over the limit in the menu pick of every load, which must still fail.
local function junkFrames(mutant)
    local ns = setup(16001, true)
    local J = ns.Market.Junk
    -- 1000 sales and 1000 items on each list, all names cached by the game;
    -- 4000 more names in the auction looks (the add box's search).
    local N = 1000
    for i = 1, 3 * N + 4000 do
        local id = 20000 + i
        ITEMS[id] = { "Thing " .. i, i % 3, 20, 10 + i % 50, 15, 0, 0 }
    end
    TALODDB.sellJunkMarkedAt = TALODDB.sellJunkMarkedAt or {}
    for i = 1, N do
        local id = 20000 + i
        J.session[#J.session + 1] = { link = link(id), n = 1 + i % 5, copper = 37 * i, at = time() - (N - i) * 5 }
        TALODDB.sellJunkMarks[id + N] = "always"
        TALODDB.sellJunkMarks[id + 2 * N] = "never"
        TALODDB.sellJunkMarkedAt[id + N] = time() - i * 60
        TALODDB.sellJunkMarkedAt[id + 2 * N] = time() - i * 60
    end
    byName = nil
    BYNAME()
    for i = 3 * N + 1, 3 * N + 4000 do ns.Prices.Record(20000 + i, 5, 1, time() - 600, 1, "Thing " .. i) end
    ns.Data.Changed("junk")
    -- The page is built and its warm-up (the name index) done after login.
    ns.Nav.Go("ah", "today")
    J.NameIndex()
    ns.MarketUI.FormatJunkRows()
    local UI = ns.MarketUI
    local function list(key) return view(ns, key).list end
    -- The first row on screen (the list as tall as the window shows it).
    local function first(l) l:Draw() for _, r in ipairs(l.rows) do if r:IsShown() and r.item and not r.item.header then return r end end end

    local cpu = TALOD_CPU_MS or function() return os.clock() * 1000 end
    local RUNS = 5
    local frames, worst, worstName = {}, 0, ""
    local runs = {}
    for k = 1, RUNS do runs[k] = {} end
    local function frame(name, reps, prep, fn)
        local total, most = 0, 0
        for k = 1, reps do
            if prep then prep(k) end
            collectgarbage("step", 64)
            collectgarbage("stop")
            local t0 = cpu()
            fn(k)
            if mutant and k == 1 and name == mutant.step then
                while cpu() - t0 < mutant.ms do end
            end
            local ms = cpu() - t0
            collectgarbage("restart")
            total, most = total + ms, math.max(most, ms)
            if k <= RUNS then runs[k][#runs[k] + 1] = ms end
        end
        local avg = total / reps
        frames[#frames + 1] = string.format("%s %.2f (max %.2f, x%d)", name, avg, most, reps)
        if most > worst then worst, worstName = most, name end
    end
    local function cold() ns.Data.Changed("junk") end

    frame("open Sold, list built (1000 sales)", 10, function() UI.Frame():Hide() cold() end,
        function() ns.Nav.Go("ah", "junk", "Sold") end)
    frame("redraw Sold", 20, nil, function() UI.Refresh() end)
    frame("scroll Sold", 20, nil, function(k) list("junksold").offset = (k * 37) % 970 list("junksold"):Draw() end)
    frame("first search key over 1000 new rows", 5, function()
        local box = list("junksold").searchBox
        box:SetText("") box:Fire("OnTextChanged")
        cold() UI.Refresh()
    end, function()
        local box = list("junksold").searchBox
        box:SetText("t") box:Fire("OnTextChanged")
    end)
    frame("next search keys", 20, nil, function(k)
        local box = list("junksold").searchBox
        box:SetText(k % 2 == 0 and "thing 9" or "thing 99") box:Fire("OnTextChanged")
    end)
    local box = list("junksold").searchBox
    box:SetText("") box:Fire("OnTextChanged")
    frame("sort by coins over 1000 new rows", 6, function() cold() UI.Refresh() end, function()
        list("junksold"):SortBy("*", 1)
    end)
    list("junksold").sorts = {}
    list("junksold"):SortBy("*", 1)
    frame("a sale lands, sorted list open", 10, nil, function(k)
        J.AddSold(link(20000 + k), 1, 10)
        UI.Refresh()
    end)
    frame("open Always sell, list built (1000)", 10, function() UI.Frame():Hide() cold() end,
        function() ns.Nav.Go("ah", "junk", "Always sell") end)
    frame("scroll Always sell", 20, nil, function(k) list("junkalways").offset = (k * 41) % 970 list("junkalways"):Draw() end)
    local v = view(ns, "junkalways")
    frame("a key in the add box (5000 names)", 20, nil, function(k)
        v.input:SetText(k % 2 == 0 and "thing 41" or "zzz nothing") v.input:Fire("OnTextChanged")
    end)
    frame("add by name (Enter)", 10, function(k) v.input:SetText("Thing " .. (4500 + k)) end, function()
        v.input:Fire("OnEnterPressed")
        UI.Refresh()
    end)
    list("junkalways").offset = 0
    frame("remove by one click", 10, nil, function()
        first(list("junkalways")):Fire("OnClick", "LeftButton")
        UI.Refresh()
    end)
    frame("open Never sell, list built (1000)", 10, function() UI.Frame():Hide() cold() end,
        function() ns.Nav.Go("ah", "junk", "Never sell") end)
    MOCK.cursorX, MOCK.cursorY = 300, 300
    -- The menu's row is found when the menu opens (untimed): the test's own
    -- search draws the menu 4000 px tall, about 130 rows the first time, which
    -- the game never does (the menu draws its few rows when it opens).
    local pick
    frame("menu pick: move to Always sell", 10, function()
        list("junknever").offset = 0
        first(list("junknever")):Fire("OnClick", "RightButton")
        pick = nil
        for _, r in ipairs(rows(TALODContextMenu.list)) do
            if plain(r.item.text):find("Always sell", 1, true) == 1 then pick = r end
        end
    end, function()
        pick:Fire("OnClick", "LeftButton")
        UI.Refresh()
    end)
    print("Sell junk lists, one frame each, ms CPU in the test client: " .. table.concat(frames, "; "))
    print(string.format("worst single frame: %.2f ms (%s)", worst, worstName))
    check(#J.MarkList("always") == N + 10, "add 10, remove 10, move 10 in: " .. #J.MarkList("always"))
    check(#J.MarkList("never") == N - 10, "10 moved out of Never sell: " .. #J.MarkList("never"))
    return runs
end

scenarios.sell_junk_lists_frame_budget = function()
    T.frameRuleFresh("Sell junk lists, one frame per step", junkFrames(), 3)
end

-- The near-miss mutant: the menu pick's first frame made 0.25 ms over the limit
-- in every load. Judged the same way, it fails after all 3 loads.
scenarios.sell_junk_lists_frame_budget_mutant = function()
    local over = T.FRAME_LIMIT + 0.25
    local verdict, loads = T.frameRuleFresh("Sell junk lists (near-miss mutant)",
        junkFrames({ step = "menu pick: move to Always sell", ms = over }), 3, true)
    check(loads == 3, "the mutant used every fresh load: " .. tostring(loads))
    check(not verdict.ok and verdict.first >= over, string.format("a first-time frame %.2f ms over the limit still fails: first %.2f ms",
        over - T.FRAME_LIMIT, verdict.first))
end

---------------------------------------------------------------------------
-- 13. Thieves' Tools, the shaman totems and Soul Shard are tools: kept
---------------------------------------------------------------------------
-- Filed here as white vendor trash (miscellaneous, subclass Junk) with an
-- Auction House price under the vendor's, so only the tool list keeps them.
local TOOLS = { [5060] = "Thieves' Tools", [5175] = "Earth Totem", [5176] = "Fire Totem", [5177] = "Water Totem",
    [5178] = "Air Totem", [6265] = "Soul Shard" }
for id, name in pairs(TOOLS) do ITEMS[id] = { name, 1, 20, 25, 15, 0, 0 } end

scenarios.sell_junk_tools_kept = function()
    local ns = setup(16001, true)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    local slot = 0
    for id, name in pairs(TOOLS) do
        check(J.Tools()[id], name .. " is on the tool list")
        local v, info = J.Classify(id, { units = 1 })
        check(v == "keep" and info.why == "a tool", name .. ": kept as a tool (" .. tostring(v) .. ", " .. tostring(info.why) .. ")")
        slot = slot + 1
        put(0, slot, id, 1)
    end
    -- The control: plain vendor trash of the same kind still sells.
    put(0, slot + 1, 7001, 1)
    visit()
    for id, name in pairs(TOOLS) do
        for _, sold in ipairs(MOCK.sold) do check(sold ~= id, name .. " not sold at the vendor") end
    end
    local trinket = false
    for _, sold in ipairs(MOCK.sold) do if sold == 7001 then trinket = true end end
    check(trinket, "the plain trinket sold (the visit ran)")
end

---------------------------------------------------------------------------
-- 14. Equipped during a visit, before the game says the gear changed: a
--     grey copy of it in the bags is kept (worn items read live)
---------------------------------------------------------------------------
ITEMS[7081] = { "Gray Gloves", 0, 1, 25, 4, 1, 0, "INVTYPE_HAND" }

scenarios.sell_junk_worn_live = function()
    local ns = setup(16001, true)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    put(0, 1, 7002, 1)      -- a grey shard, sold first (cheapest)
    put(0, 2, 7081, 1)      -- grey gloves: junk by the rule while nobody wears a pair
    check((J.Classify(7081, { units = 1 })) == "junk", "grey gloves in the bags: junk")
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW")
    -- The visit's lists are built; a pair of the same gloves goes on now,
    -- and PLAYER_EQUIPMENT_CHANGED has not come yet.
    MOCK.equippedIDs[10] = 7081
    ticks(40)
    MOCK.FireEvent("MERCHANT_CLOSED")
    ticks(10)
    local gloves = false
    for _, sold in ipairs(MOCK.sold) do if sold == 7081 then gloves = true end end
    check(not gloves and MOCK.bags[0][2] ~= nil, "the grey copy of what you just put on is kept")
    check(MOCK.sold[1] == 7002, "the shard sold (the visit ran)")
    check(J.WornNow(7081) and not J.WornNow(7002), "worn now, read live")
    MOCK.equippedIDs[10] = nil
end

---------------------------------------------------------------------------
-- 0.34.3 review: adds only from the bags, an Undo for adds, stale Undo, dates
---------------------------------------------------------------------------
local function lists(ns, label, key)
    ns.Nav.Go("ah", "junk", label)
    return view(ns, key)
end

-- An item picked up from your character (a weapon swap let go on the list)
-- is not added, and the cursor is left as it was.
scenarios.sell_junk_lists_equipped_not_added = function()
    local ns = setup(16001, false)
    local J = ns.Market.Junk
    local v = lists(ns, "Always sell", "junkalways")
    MOCK.equipped[16] = link(7001)
    MOCK.equippedIDs[16] = 7001
    PickupInventoryItem(16)
    check(MOCK.cursor ~= nil, "the weapon is on the cursor")
    v.drop:Fire("OnReceiveDrag")
    v.list:Fire("OnReceiveDrag")
    v.drop:Click()
    check(J.Mark(7001) == nil, "not added from an equipment slot")
    check(plain(v.status:GetText()):find("you wear", 1, true), "says why: " .. plain(v.status:GetText()))
    check(MOCK.cursor ~= nil and MOCK.cursor.inv == 16, "the cursor left alone")
    ClearCursor()
    -- From where the game does not say: not added either.
    MOCK.cursor = { link = link(7002) }
    v.drop:Fire("OnReceiveDrag")
    check(J.Mark(7002) == nil, "unknown source: not added")
    check(plain(v.status:GetText()):find("does not say", 1, true), "says why: " .. plain(v.status:GetText()))
    ClearCursor()
end

-- An add has the same Undo as a removal.
scenarios.sell_junk_lists_add_undo = function()
    local ns = setup(16001, false)
    local J = ns.Market.Junk
    local v = lists(ns, "Always sell", "junkalways")
    put(0, 1, 7001, 1)
    C_Container.PickupContainerItem(0, 1)
    v.drop:Fire("OnReceiveDrag")
    check(J.Mark(7001) == "always", "added from the bags")
    ClearCursor()
    check(v.undoButton:IsShown(), "Undo offered for the add")
    v.undoButton:Click()
    check(J.Mark(7001) == nil and TALODDB.sellJunkMarkedAt[7001] == nil, "the add undone, no date left")
    -- An add that moved it from Never sell: Undo puts it back there with its date.
    J.SetMark(7002, "never", 1700000000)
    put(0, 2, 7002, 1)
    C_Container.PickupContainerItem(0, 2)
    v.drop:Fire("OnReceiveDrag")
    ClearCursor()
    check(J.Mark(7002) == "always", "moved to Always sell")
    v.undoButton:Click()
    local mark, at = J.Mark(7002)
    check(mark == "never" and at == 1700000000, "back on Never sell with its date: " .. tostring(mark) .. " " .. tostring(at))
end

-- A stale Undo never moves an item from the other list.
scenarios.sell_junk_lists_stale_undo = function()
    local ns = setup(16001, false)
    local J = ns.Market.Junk
    local v = lists(ns, "Always sell", "junkalways")
    J.SetMark(7001, "always")
    v:Remove(7001)
    check(J.Mark(7001) == nil and v.undoButton:IsShown(), "taken off, Undo offered")
    J.SetMark(7001, "never")                  -- moved by a menu meanwhile
    v.undoButton:Click()
    check(J.Mark(7001) == "never", "left on Never sell")
    check(plain(v.status:GetText()):find("Not undone", 1, true), "says why: " .. plain(v.status:GetText()))
end

-- Undo of a mark kept from before dates puts it back with no date.
scenarios.sell_junk_lists_undo_keeps_no_date = function()
    local ns = setup(16001, false)
    local J = ns.Market.Junk
    local v = lists(ns, "Always sell", "junkalways")
    TALODDB.sellJunkMarks[7001] = "always"
    if TALODDB.sellJunkMarkedAt then TALODDB.sellJunkMarkedAt[7001] = nil end
    v:Remove(7001)
    v.undoButton:Click()
    local mark, at = J.Mark(7001)
    check(mark == "always" and at == nil, "back without a date: " .. tostring(mark) .. " " .. tostring(at))
    check(not (TALODDB.sellJunkMarkedAt and TALODDB.sellJunkMarkedAt[7001]), "no date saved")
end

-- A date kept for an item on no list (an older version took it off) is kept
-- in the save but never shown, even when that version marks it again.
scenarios.sell_junk_lists_orphan_date_hidden = function()
    TALODDB = { sellJunkMarkedAt = { [7002] = 1700000000 } }
    local ns = setup(16001, false)
    local J = ns.Market.Junk
    check(TALODDB.sellJunkMarkedAt and TALODDB.sellJunkMarkedAt[7002] == 1700000000, "kept in the save")
    TALODDB.sellJunkMarks = TALODDB.sellJunkMarks or {}
    TALODDB.sellJunkMarks[7002] = "never"   -- as the older version marks it
    local mark, at = J.Mark(7002)
    check(mark == "never" and at == nil, "the old date not shown: " .. tostring(at))
    -- Marked again here: a fresh date, shown.
    J.SetMark(7002, "always")
    local _, at2 = J.Mark(7002)
    check(at2 == time(), "a new mark has its own date: " .. tostring(at2))
end

---------------------------------------------------------------------------
-- 15. The warm-up prepares the lists' rows: the first open makes none
---------------------------------------------------------------------------
scenarios.sell_junk_lists_rows_warm = function()
    local ns = setup(16001, true)
    local J = ns.Market.Junk
    TALODDB.sellJunkMarkedAt = TALODDB.sellJunkMarkedAt or {}
    for i = 1, 50 do
        local id = 21000 + i
        ITEMS[id] = { "Warm " .. i, 1, 20, 30, 15, 0, 0 }
        J.session[#J.session + 1] = { link = link(id), n = 1, copper = 10 * i, at = time() - i }
        TALODDB.sellJunkMarks[id + 100] = i % 2 == 0 and "always" or "never"
        ITEMS[id + 100] = { "Marked " .. i, 1, 20, 30, 15, 0, 0 }
        TALODDB.sellJunkMarkedAt[id + 100] = time() - i * 60
    end
    byName = nil
    ns.Data.Changed("junk")
    ns.Nav.Go("ah", "today")
    ns.MarketUI.FormatJunkRows()
    local made, real = 0, ns.Data.Row
    ns.Data.Row = function(...) made = made + 1 return real(...) end
    for _, which in ipairs({ "Sold", "Always sell", "Never sell" }) do
        made = 0
        ns.Nav.Go("ah", "junk", which)
        check(made == 0, which .. ": the first open made " .. made .. " rows (the warm-up should have)")
        check(#view(ns, which == "Sold" and "junksold" or which == "Always sell" and "junkalways" or "junknever").list.items > 0,
            which .. ": the list shows its items")
    end
    ns.Data.Row = real
end
