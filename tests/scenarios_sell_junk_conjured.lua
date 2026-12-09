-- Sell junk never sells a conjured item or food or drink unless the player
-- put that very item on Always sell; a conjured one then still waits for
-- the player's yes in chat (each session). Conjured is read from the game's
-- tooltip ("Conjured Item"), food and drink from the class or the tooltip,
-- so a class or quality read wrong on a client never lets one through.
local scenarios, T = ...
local check, boot = T.check, T.boot

-- name, quality, max stack, sell price, class, subclass, bind.
local ITEMS = {
    [8101] = { "Conjured Purified Water", 1, 20, 1, 0, 5, 0 },   -- as the game files it
    [8102] = { "Conjured Fresh Water", 0, 20, 1, 15, 0, 0 },     -- class and quality read wrong (grey trash)
    [8103] = { "Stale Bread", 0, 20, 5, 15, 0, 0 },              -- food read as grey trash
    [8104] = { "Moldy Cheese", 0, 20, 5, 0, 5, 0 },              -- grey food, filed as food
    [8105] = { "Broken Fang", 0, 20, 30, 15, 0, 0 },             -- true grey junk
}
local TIPS = {
    [8101] = { "Conjured Item", "Use: Restores 436 mana over 24 sec. Must remain seated while drinking." },
    [8102] = { "Conjured Item", "Use: Restores 151 mana over 18 sec. Must remain seated while drinking." },
    [8103] = { "Use: Restores 61 health over 18 sec. Must remain seated while eating." },
    [8104] = { "Use: Restores 61 health over 18 sec. Must remain seated while eating." },
}

local function link(id)
    return "|cffffffff|Hitem:" .. id .. "::::::::20:::::|h[" .. ITEMS[id][1] .. "]|h|r"
end
local function put(bag, slot, id, n)
    MOCK.bags[bag] = MOCK.bags[bag] or {}
    MOCK.bags[bag][slot] = link(id)
    MOCK.bagCounts[bag .. ":" .. slot] = n or 1
end

local function setup(iface)
    MOCK.bags[0] = {}
    MOCK.money = 10000
    MOCK.sold = {}
    C_Container.UseContainerItem = function(bag, slot)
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
    function GetItemInfo(id)
        local it = ITEMS[id]
        if not it then return nil end
        return it[1], link(id), it[2], 10, 1, "", "", it[3], "", 134000 + id, it[4], it[5], it[6], it[7]
    end
    for id, lines in pairs(TIPS) do MOCK.tooltipLines[id] = lines end
    MerchantFrame = CreateFrame("Frame", "MerchantFrame", UIParent)
    local ns = boot(iface)
    TALODDB.sellJunkQuality = "white"
    -- Greys never seen on the Auction House go too (the old rule would sell every one here).
    TALODDB.sellJunkGrayNoData = true
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    TALODDB.ahFullScanDone = { [ns.Prices.RealmKey()] = time() - 3600 }
    TALODDB.ahScanLog = {}
    ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }
    C_Item.IsBound = function() return false end
    return ns
end
local function ticks(n) for _ = 1, n or 1 do MOCK.Tick(0.25) end end
local function visit()
    MOCK.sold = {}
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    TALODDB.sellJunk = true
    MOCK.FireEvent("MERCHANT_SHOW") ticks(60) MOCK.FireEvent("MERCHANT_CLOSED")
    table.sort(MOCK.sold)
    return table.concat(MOCK.sold, ",")
end
-- How many chat lines match.
local function said(pattern)
    local n = 0
    for _, l in ipairs(MOCK.prints) do if tostring(l):find(pattern) then n = n + 1 end end
    return n
end

local function conjured(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    local function why(id, ctx)
        local v, info = J.Classify(id, ctx or { units = 1 })
        return v, info.why
    end
    -- The item alone (tooltips) and in a bag slot: every path keeps them.
    put(0, 1, 8101, 20) put(0, 2, 8102, 20) put(0, 3, 8103, 5) put(0, 4, 8104, 5) put(0, 5, 8105, 1)
    for slot, id in ipairs({ 8101, 8102, 8103, 8104 }) do
        for _, ctx in ipairs({ { units = 1 }, { bag = 0, slot = slot, link = link(id), units = 5, facts = J.SlotFacts(0, slot) } }) do
            local v, w = why(id, ctx)
            check(v == "keep", ITEMS[id][1] .. " kept: " .. tostring(v) .. " " .. tostring(w))
        end
    end
    check(select(2, why(8102)) == "conjured item", "conjured, whatever the class read: " .. tostring(select(2, why(8102))))
    check(select(2, why(8103)) == "food or drink", "food by its tooltip: " .. tostring(select(2, why(8103))))
    check(select(2, why(8104)) == "food or drink", "food by its class: " .. tostring(select(2, why(8104))))
    check((why(8105)) == "junk", "true grey junk still junk")
    -- At the vendor: only the grey fang goes.
    check(visit() == "8105", "only true junk sold: " .. table.concat(MOCK.sold, ","))
    put(0, 5, 8105, 1)

    -- Always sell on the conjured water (two stacks now): still kept until the yes in chat.
    put(0, 6, 8101, 5)
    J.SetMark(8101, "always")
    local v, w = why(8101)
    check(v == "keep" and w == J.CONJURED_WHY, "marked conjured: waits for the yes: " .. tostring(w))
    local asked = "is conjured, so it stays even on Always sell%. To sell it until you log out or reload, type /talod ah junk conjured 8101%."
    local before = said(asked)
    check(visit() == "8105", "marked conjured not sold without the yes: " .. table.concat(MOCK.sold, ","))
    check(said(asked) == before + 1, "the chat line asks once in the visit, for both stacks: " .. (said(asked) - before))
    check(said("|Hitem:8101:"), "the line names the item by its link")
    put(0, 5, 8105, 1)
    -- The next visit asks again, once.
    before = said(asked)
    check(visit() == "8105", "still not sold without the yes")
    check(said(asked) == before + 1, "the next visit asks again, once: " .. (said(asked) - before))
    put(0, 5, 8105, 1)
    -- The yes (the command), then it sells.
    SlashCmdList.TALOD("ah junk conjured 8101") MOCK.RunTimers()
    check((why(8101)) == "junk", "after the yes: junk")
    check(visit() == "8101,8101,8105", "the water sells after the yes (both stacks): " .. table.concat(MOCK.sold, ","))
    -- The yes needs the mark.
    local ok = J.ConfirmConjured("8102")
    check(not ok and (why(8102)) == "keep", "no yes without Always sell")

    -- Food on Always sell: the player's own choice, sold (not conjured: no yes needed).
    J.SetMark(8103, "always")
    check((why(8103)) == "junk", "marked food sells")
    -- A tooltip that cannot be read: a consumable on Always sell waits for the yes too.
    MOCK.tooltipUnreadable[8104] = true
    J.SetMark(8104, "always")
    check(select(2, why(8104)) == J.CONJURED_WHY, "unreadable tooltip: treated as conjured")
    MOCK.tooltipUnreadable[8104] = nil
end
scenarios.sell_junk_conjured_forever = function() conjured(16001) end
scenarios.sell_junk_conjured_era = function() conjured(11509) end
