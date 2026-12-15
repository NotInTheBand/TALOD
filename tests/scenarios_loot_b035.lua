-- 0.35.0: the Best in Slot tab's setting without a saved entry
-- (Settings' changed mark and reset), the Prices list sorted by Gain after
-- new gains, and a copy that loads the new Navigation.lua with the 0.34.0
-- Brand.lua.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function noErrors(what)
    local log = TALODDB and TALODDB.errorLog or {}
    check(#log == 0, what .. ": " .. tostring(log[1] and (log[1].message or log[1].stack)))
end

---------------------------------------------------------------------------
-- Settings: "Tabs to show: Best in Slot" defaults to shown with no entry
---------------------------------------------------------------------------
scenarios.loot_b035_bis_tab_setting = function()
    local ns = boot(16001, { playerLevel = 60 })
    local O, L = ns.Options, ns.Loot
    O.Open()
    local function listed()
        for _, r in ipairs(O.Results("", "changed")) do if r.key == "lootTabs.bis" then return true end end
        return false
    end
    check(TALODDB.lootTabs.bis == nil, "no entry saved")
    check(O.Default("lootTabs.bis") == true, "its default is shown: " .. tostring(O.Default("lootTabs.bis")))
    check(not O.IsChanged("lootTabs.bis") and not listed(), "not changed at first")
    L.SetTabShown("bis", false)
    check(O.IsChanged("lootTabs.bis") and listed(), "hidden: changed, listed under Changed")
    L.SetTabShown("bis", true)
    check(not O.IsChanged("lootTabs.bis") and not listed(), "shown again: not changed")
    L.SetTabShown("bis", false)
    O.ResetKey("lootTabs.bis")
    check(L.TabShown("bis"), "reset shows the tab again")
    check(not O.IsChanged("lootTabs.bis"), "and it is no longer changed")
    -- The other tabs keep their saved defaults.
    check(O.Default("lootTabs.foryou") == true and O.Default("lootTabs.wishlist") == true, "other tabs")
    noErrors("bis tab setting")
end

---------------------------------------------------------------------------
-- Auction House › Prices sorted by Gain after a new gain key
---------------------------------------------------------------------------
local FIRST = 900001
local COUNT = 60
scenarios.loot_b035_prices_gain_sort = function()
    function GetItemInfo(id)
        if id >= FIRST and id < FIRST + COUNT then
            return "Gear " .. (id - FIRST), nil, 2, 30, 0, "Armor", "Plate", 1, "INVTYPE_CHEST", 132889, 100, 4, 4, 0
        end
    end
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local now = time()
    for i = 0, COUNT - 1 do ns.Prices.Record(FIRST + i, 100 + i, 1, now - i, 1, "Gear " .. i) end
    ns.Data.Changed("prices")
    -- Gains: item i gains i % (first) or COUNT - i % (after the new run).
    local L = ns.Loot
    local key, flip = "run1", false
    local function pct(id) local i = id - FIRST return flip and (COUNT - i) or i end
    local saved = { GainKey = L.GainKey, GainSlots = L.GainSlots, GainCell = L.GainCell }
    L.GainKey = function() return key end
    L.GainSlots = function(id) return id >= FIRST and id < FIRST + COUNT and { 5 } or nil end
    L.GainCell = function(id) return { tag = string.format("+%d.0%%", pct(id)), tone = "good", sort = pct(id) } end
    local M = ns.MarketUI
    M.ShowPage("prices")
    local v = M.views.prices
    local list = v.list
    local GAIN = 4
    local function order()
        local ids = {}
        for _, it in ipairs(list.items) do if it.id then ids[#ids + 1] = it.id end end
        return ids
    end
    -- Sorted by Gain (high first): every row built with the first gains.
    list:SortBy("*", GAIN)
    local ids = order()
    check(#ids == COUNT, "every item listed: " .. #ids)
    check(ids[1] == FIRST + COUNT - 1, "first gains: the highest index first")
    check((list.visible or COUNT) < COUNT, "some rows are off screen")
    -- A new run: new key, gains reversed. The page redraws, still sorted by
    -- Gain: rows off screen must sort by their new gain too.
    key, flip = "run2", true
    M.Refresh()
    ids = order()
    local wrong
    for n = 2, #ids do
        if pct(ids[n - 1]) < pct(ids[n]) then wrong = n break end
    end
    check(not wrong, "sorted by the new gains" .. (wrong and (": row " .. wrong .. " " .. pct(ids[wrong - 1]) .. " before "
        .. pct(ids[wrong])) or ""))
    check(ids[1] == FIRST + 0, "the new highest first: " .. tostring(ids[1] and ids[1] - FIRST))
    L.GainKey, L.GainSlots, L.GainCell = saved.GainKey, saved.GainSlots, saved.GainCell
    noErrors("prices gain sort")
end

---------------------------------------------------------------------------
-- A copy caught mid-way: the new Navigation.lua with the 0.34.0 Brand.lua
-- (no BINDING_BIS)
---------------------------------------------------------------------------
scenarios.loot_b035_mixed_brand = function()
    local real = loadfile
    loadfile = function(path, ...)
        local chunk, err = real(path, ...)
        if chunk and path:find("Brand%.lua$") then
            return function(name, ns)
                chunk(name, ns)
                ns.BINDING_BIS = nil   -- the 0.34.0 Brand.lua has no Best in Slot binding
            end
        end
        return chunk, err
    end
    local ok, err = pcall(boot, 16001)
    loadfile = real
    check(ok, "loads: " .. tostring(err))
    local ns = MOCK.ns
    check(ns.Nav and ns.Nav.Go, "the page menu module is there")
    check(_G["BINDING_NAME_" .. ns.NAME:upper() .. "_BIS"] == "Best in Slot", "the binding's name is set")
    noErrors("mixed Brand.lua")
end
