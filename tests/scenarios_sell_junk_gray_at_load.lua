-- Sell junk's one-time switch to Gray only (0.34.4) when a vendor window is
-- already open at login: an old 0.34.3 save (Gray and white written in, no
-- sellJunkGrayDefault, Sell junk on, prices and a fresh scan) gets
-- MERCHANT_SHOW during or right after loading, before the first tick. The
-- switch must have run before that visit classifies or sells anything: only
-- grays go, no white is sold, one chat line, the switch recorded.
local scenarios, T = ...
local check, boot = T.check, T.boot

local NOTE = "Sell junk now sells gray items only by default"

-- name, quality, max stack, sell price, class, bind (GetItemInfo order below).
local ITEMS = {
    [3300] = { "Rabbit's Foot", 0, 10, 9, 15, 0 },        -- grey, AH never seen: sells
    [9400] = { "Torn Cloth", 0, 20, 7, 15, 0 },           -- grey, AH never seen: sells
    [6000] = { "Chipped Figurine", 1, 20, 20, 15, 0 },    -- white, junk under Gray and white
    [9703] = { "Silver Trinket", 1, 20, 60, 15, 0 },      -- white, the AH pays far more
}
local WHITE = { [6000] = true, [9703] = true }

local function link(id) return "|cff9d9d9d|Hitem:" .. id .. "::::::::20:::::|h[" .. ITEMS[id][1] .. "]|h|r" end

local function put(slot, id, n)
    MOCK.bags[0][slot] = link(id)
    MOCK.bagCounts["0:" .. slot] = n or 1
end

local function notes()
    local n = 0
    for _, line in ipairs(MOCK.prints) do if tostring(line):find(NOTE, 1, true) then n = n + 1 end end
    return n
end

-- What the saved data said at each point of the visit.
local seen

local function state(where)
    seen[#seen + 1] = { where = where, flag = TALODDB.sellJunkGrayDefault, q = TALODDB.sellJunkQuality }
end

local function vendor()
    MOCK.sold = {}
    C_Container.UseContainerItem = function(bag, slot)
        state("sale")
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

-- A 0.34.3-shaped save with prices and a fresh full scan, built by a first
-- session and turned back into the old shape.
local function oldSave(iface)
    MOCK.bags[0] = {}
    MOCK.money = 10000
    function GetItemInfo(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it[1], link(id), it[2], 10, 1, "", "", it[3], "", 134000 + id, it[4], it[5], 0, it[6]
    end
    MerchantFrame = CreateFrame("Frame", "MerchantFrame", UIParent)
    local ns = boot(iface, { db = { welcomeShown = true, distanceHintShown = true } })
    local now = time()
    -- AH looks: Chipped Figurine 22c (junk after the cut and deposit), Silver Trinket 200c.
    for id, p in pairs({ [6000] = 22, [9703] = 200 }) do ns.Prices.Record(id, p, 20, now - 3600, 3, ITEMS[id][1]) end
    TALODDB.ahFullScanDone = { [ns.Prices.RealmKey()] = now - 3600 }
    TALODDB.ahScanLog = {}
    MOCK.FireEvent("PLAYER_LOGOUT")
    -- The old shape: Gray and white written in, no record of the switch.
    TALODDB.sellJunk = true
    TALODDB.sellJunkQuality = "white"
    TALODDB.sellJunkGrayDefault = nil
    return TALODDB
end

-- The next login, with the vendor window opening at `when`:
--   "loaded": right after ADDON_LOADED, before PLAYER_LOGIN;
--   "world":  after PLAYER_LOGIN and PLAYER_ENTERING_WORLD;
-- either way before the first tick.
local function login(iface, db, when)
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    MOCK.prints, MOCK.usedItems = {}, {}
    seen = {}
    MOCK.bags[0] = {}
    put(1, 6000, 20)
    put(2, 9703, 20)
    put(3, 3300, 5)
    put(4, 9400, 3)
    vendor()
    MerchantFrame = CreateFrame("Frame", "MerchantFrame", UIParent)
    -- T.boot without its tick.
    MOCK.iface = iface
    TALODDB = db
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Tester", level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    -- Watch every classification and the start of the visit (both are
    -- reached through the Junk table).
    local J = ns.Market.Junk
    local classify, show = J.Classify, J.OnMerchantShow
    J.Classify = function(...) state("classify") return classify(...) end
    J.OnMerchantShow = function(...) state("show") return show(...) end
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    if when == "loaded" then MOCK.FireEvent("MERCHANT_SHOW") end
    MOCK.FireEvent("PLAYER_LOGIN")
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    if when == "world" then MOCK.FireEvent("MERCHANT_SHOW") end
    for _ = 1, 40 do MOCK.Tick(0.25) end
    MOCK.FireEvent("MERCHANT_CLOSED")
    for _ = 1, 10 do MOCK.Tick(0.25) end
    return ns
end

local function atLoad(iface, when)
    local db = oldSave(iface)
    check(db.sellJunkQuality == "white" and db.sellJunkGrayDefault == nil and db.sellJunk == true, "the old save's shape")
    login(iface, db, when)
    local shows, classified, sales = 0, 0, 0
    for _, s in ipairs(seen) do
        check(s.flag == true and s.q == "gray",
            when .. ": the switch ran before the visit's " .. s.where .. " (flag " .. tostring(s.flag) .. ", quality "
            .. tostring(s.q) .. ")")
        if s.where == "show" then shows = shows + 1 end
        if s.where == "classify" then classified = classified + 1 end
        if s.where == "sale" then sales = sales + 1 end
    end
    check(shows == 1, when .. ": the vendor window reached Sell junk once: " .. shows)
    check(classified > 0 and sales > 0, when .. ": the visit classified and sold: " .. classified .. " / " .. sales)
    local grays = 0
    for _, id in ipairs(MOCK.sold) do
        check(not WHITE[id], when .. ": no white sold: " .. id)
        grays = grays + 1
    end
    check(grays == 2, when .. ": both grays sold: " .. table.concat(MOCK.sold, ","))
    check(MOCK.bags[0][1] and MOCK.bags[0][2], when .. ": the whites stay in the bag")
    check(notes() == 1, when .. ": one chat line: " .. notes())
    check(TALODDB.sellJunkGrayDefault == true and TALODDB.sellJunkQuality == "gray", when .. ": the switch recorded")
end

scenarios.sell_junk_gray_at_load_loaded = function() atLoad(16001, "loaded") end
scenarios.sell_junk_gray_at_load_loaded_era = function() atLoad(11509, "loaded") end
scenarios.sell_junk_gray_at_load_world = function() atLoad(16001, "world") end
scenarios.sell_junk_gray_at_load_world_era = function() atLoad(11509, "world") end
