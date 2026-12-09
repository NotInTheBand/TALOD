-- Sell junk, 0.34.3 round (Market.lua, Market.Junk):
--   - a vendor visit never sorts the bags in one frame: the profession plan
--     list and every slot are read in background steps, each frame from the
--     vendor's open to the last sale stays within 4.07 ms of CPU, and nothing
--     is sold before the whole list is sorted;
--   - the plan list is kept until the plan's own data changes (not by a
--     loot, a sale or money), and the junk line in a tooltip never builds it
--     in the hover's frame ("?" first, the tooltip redrawn once it lands);
--   - kept by id: Light Feather, leatherworking scales, Darkmoon Faire
--     turn-ins, recipe reagents and quest items filed as Miscellaneous › Junk;
--   - a grey that opens (lockbox, junkbox) is kept; other greys sell;
--   - an item whose quest status is unknown, or in a bag of unknown kind, is
--     kept, marked Always sell or not;
--   - "Use:" lines behind a colour code, tooltips with only the name, and
--     readable pages keep a white;
--   - Always sell never overrides set, wishlist, plan, worn or refundable items.
local scenarios, T = ...
local check, boot = T.check, T.boot

-- name, quality, max stack, sell price, class, subclass, bind, equip slot.
local ITEMS = {
    [7001] = { "Plain Trinket", 1, 20, 40, 15, 0, 0 },
    [7002] = { "Gray Shard", 0, 20, 30, 15, 0, 0 },
    [17056] = { "Light Feather", 1, 20, 7, 15, 0, 0 },
    [8154] = { "Scorpid Scale", 1, 20, 250, 15, 0, 0 },
    [15416] = { "Black Dragonscale", 1, 20, 1000, 15, 0, 0 },
    [5134] = { "Small Furry Paw", 1, 20, 92, 15, 0, 0 },
    [11407] = { "Torn Bear Pelt", 0, 20, 108, 15, 0, 0 },
    [19933] = { "Glowing Scorpid Blood", 1, 20, 2080, 15, 0, 0 },
    [1468] = { "Murloc Fin", 1, 20, 28, 15, 0, 0 },                     -- a recipe reagent (profession data)
    [2725] = { "Green Hills of Stranglethorn - Page 1", 1, 1, 375, 15, 0, 0 }, -- a quest asks for it
    [7101] = { "Battered Junkbox", 0, 1, 30, 15, 0, 0 },
    [7102] = { "Rusty Lockbox", 0, 1, 30, 15, 0, 0 },
    [7103] = { "Grimy Gear", 0, 20, 30, 15, 0, 0 },
    [7104] = { "Dusty Coin", 1, 20, 40, 15, 0, 0 },
    [7105] = { "Odd Stone", 1, 20, 40, 15, 0, 0 },
    [7106] = { "Old Page", 1, 20, 40, 15, 0, 0 },
    [7107] = { "Frayed Rope", 1, 20, 40, 15, 0, 0 },
    [7108] = { "Mystery Lump", 1, 20, 40, nil, nil, nil },             -- class and bind unknown
    [7109] = { "Plain Trinket II", 1, 20, 40, nil, 0, 0 },              -- class unknown, bind known
}
-- 40 different junk items for the frame test (grey and white vendor trash).
for k = 1, 40 do ITEMS[7200 + k] = { "Junk Bit " .. k, k % 2, 20, 20 + k, 15, 0, 0 } end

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
    ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }
    C_Item.IsBound = function() return false end
    return ns
end
local function ticks(n) for _ = 1, n or 1 do MOCK.Tick(0.25) end end
local function why(J, id, ctx)
    ctx = ctx or {}
    ctx.units = ctx.units or 1
    local v, info = J.Classify(id, ctx)
    return v, info.why
end

---------------------------------------------------------------------------
-- Frames at the vendor: a Cooking plan and 40 junk items
---------------------------------------------------------------------------
-- Each frame is timed on this thread's CPU clock (TALOD_CPU_MS, tests/run.py),
-- so a pause of the test process never counts. The addon's own clock (its
-- background slices) is the real millisecond clock, as the game's profiler.
local cpu = TALOD_CPU_MS or function() return os.clock() * 1000 end
local function realClock() debugprofilestop = PERF_MS or cpu end

local function cookingPlan(ns)
    TALODDB.profPlanProf = "Cooking"
    TALODDB.profPlanTargets = { Cooking = 300 }
end

-- Every frame (event or OnUpdate pass) from the vendor's open until the
-- sale has ended and reported, timed on the CPU clock. As in the frame
-- budget tests: the mock's own frame loop (an idle tick) is taken off, and the
-- collector's own pauses (a full step over the whole heap, the client's
-- business) are left out: collected before, stopped meanwhile.
local function vendorFrames(ns, frameSecs)
    local idle = {}
    for i = 1, 31 do local b = cpu() MOCK.Tick(0) idle[i] = cpu() - b end
    table.sort(idle)
    idle = idle[16]
    local costs = {}
    local slices = T.sliceWatch(ns)
    collectgarbage("collect")
    collectgarbage("stop")
    slices.worst = 0
    local t0 = cpu()
    MOCK.FireEvent("MERCHANT_SHOW")
    costs[1] = cpu() - t0
    local J = ns.Market.Junk
    for _ = 1, 4000 do
        local t = cpu()
        MOCK.Tick(frameSecs or 0.02)
        costs[#costs + 1] = cpu() - t - idle
        if not J.Running() and (not J.last or J.last.reported) and #MOCK.sold > 0 then break end
    end
    collectgarbage("restart")
    return costs, idle, slices.worst
end

-- One vendor visit with 40 junk items in the bags and every list cold (the
-- plan, prices, bags), as after a loot and a skill-up: each frame's CPU ms.
local function visit(ns)
    MOCK.sold = {}
    MOCK.bags[0], MOCK.bags[1], MOCK.bags[2] = {}, {}, {}
    for k = 1, 40 do put(math.floor((k - 1) / 16), (k - 1) % 16 + 1, 7200 + k, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    ticks(2)
    ns.Data.Forget()
    ns.Data.Changed("skills")
    realClock()
    local costs, idle, slice = vendorFrames(ns)
    debugprofilestop = nil
    local sold = #MOCK.sold
    MOCK.FireEvent("MERCHANT_CLOSED")
    ticks(2)
    return costs, sold, idle, slice
end

-- Three to five visits, the first right after the load (once-a-session work,
-- like the kept-items list, is paid there). T.frameRule holds the first
-- visit's worst frame, the median of the visits' worst frames, and each frame
-- at its cheapest over the visits. And the plan list is never built in a frame
-- of its own: only in background steps (0.34.2 built it in the vendor's open
-- frame), counted, not timed.
local function frameCheck(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    cookingPlan(ns)
    ns.Data.Changed("skills")
    -- How long the plan list takes in one go (what 0.34.2 paid at the open) is
    -- timed after the visits: the first visit finds everything cold.
    local inFrame, inJob = 0, 0
    local build = J.BuildReagents
    J.BuildReagents = function(...)
        if coroutine.running() then inJob = inJob + 1 else inFrame = inFrame + 1 end
        return build(...)
    end
    local runs, slices = {}, {}
    for run = 1, 5 do
        local costs, sold, _, slice = visit(ns)
        check(sold == 40, "all 40 junk items sold: " .. sold)
        runs[run], slices[run] = costs, slice
        if run >= 3 and T.frameHeld(runs) <= 4.07 then break end
    end
    J.BuildReagents = build
    local planIn = inJob
    collectgarbage("collect")
    ns.Data.Forget()
    ns.Data.Changed("skills")
    local t = cpu()
    build()
    local planMs = cpu() - t
    local _, floor = T.frameHeld(runs)
    local r = T.frameRule("vendor visits (" .. iface .. ")", runs, nil, slices)
    local line = string.format("vendor visits %d: plan in one go %.2f ms, open %.2f ms at its cheapest, first visit %.2f ms, "
        .. "worst frame median %.2f ms, each frame at its cheapest %.2f ms; plan built %d in background steps, %d in a frame",
        #runs, planMs, floor[1], r.first, r.median, r.held, planIn, inFrame)
    print(line)
    if os.getenv and os.getenv("TALOD_FRAME_REPORT") and io and io.stderr then io.stderr:write(line .. string.char(10)) end
    check(planMs >= 8, string.format("the fixture's plan is a big one: %.2f ms in one go", planMs))
    check(inFrame == 0 and planIn >= 1, string.format("the plan list built only in background steps: %d in a frame, %d in steps", inFrame, planIn))
    check(floor[1] <= 4.07, string.format("the vendor's open frame %.2f ms", floor[1]))
end
scenarios.sell_junk_p343_frames_cooking = function() frameCheck(16001) end
scenarios.sell_junk_p343_frames_cooking_era = function() frameCheck(11509) end

-- The plan list survives what a vendor visit, a loot or money changes, and
-- is built again when the plan's own data changes.
scenarios.sell_junk_p343_plan_key = function()
    local ns = setup(16001)
    local J = ns.Market.Junk
    cookingPlan(ns)
    local builds, build = 0, J.BuildReagents
    J.BuildReagents = function() builds = builds + 1 return build() end
    J.Reagents()
    check(builds == 1, "built once: " .. builds)
    for _, src in ipairs({ "bags", "economy" }) do ns.Data.Changed(src) end
    MOCK.Tick(120)
    J.Reagents()
    check(builds == 1, "a loot, money and two minutes later: not rebuilt: " .. builds)
    ns.Data.Changed("skills")
    J.Reagents()
    check(builds == 2, "a skill change: rebuilt: " .. builds)
    TALODDB.profPlanTargets.Cooking = 225
    J.Reagents()
    check(builds == 3, "the plan's target changed: rebuilt: " .. builds)
    TALODDB.profPlanProf = "First Aid"
    J.Reagents()
    check(builds == 4, "another profession: rebuilt: " .. builds)
    J.BuildReagents = build
end

---------------------------------------------------------------------------
-- The junk line in a tooltip: never the plan build in the hover's frame
---------------------------------------------------------------------------
local function tooltipCheck(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    TALODDB.sellJunkTooltip = true
    cookingPlan(ns)
    put(0, 1, 7001, 1)
    local function lines(id)
        local out = {}
        local t = { Pair = function(_, a, b) out[#out + 1] = tostring(a) .. " | " .. tostring(b) end,
            More = function(_, a) out[#out + 1] = "  " .. tostring(a) end, Line = function(_, a) out[#out + 1] = tostring(a) end }
        J.TooltipSection(t, id)
        return table.concat(out, "\n")
    end
    -- The list built once (an earlier hover, a visit), then a loot.
    realClock()
    J.Reagents()
    for _ = 1, 400 do MOCK.Tick(0.02) if not ns.Data.Busy() then break end end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    ns.Data.Changed("economy")
    collectgarbage("collect")
    local t = cpu()
    local text = lines(7001)
    local ms = cpu() - t
    local firstHover = ms
    check(ms <= 4.07, string.format("first hover after a loot %.2f ms", ms))
    check(text:find("Junk", 1, true), "the junk line shows: " .. text)
    -- The plan's data changed: the hover does not build it; the last list serves.
    ns.Data.Changed("skills")
    local builds, build = 0, J.BuildReagents
    J.BuildReagents = function() builds = builds + 1 return build() end
    collectgarbage("collect")
    t = cpu()
    text = lines(7001)
    ms = cpu() - t
    check(builds == 0, "no plan build in the hover: " .. builds)
    check(ms <= 4.07, string.format("hover after a skill change %.2f ms", ms))
    check(text:find("Junk", 1, true) and not text:find("Junk | ?", 1, true), "the last list serves meanwhile: " .. text)
    for _ = 1, 400 do MOCK.Tick(0.02) if not ns.Data.Busy() then break end end
    -- No list built yet at all: "?" until the background build lands, then
    -- the tooltip is drawn again while it still shows the item.
    builds = 0
    ns.Data.Forget("junk:reagents")
    ns.Data.Changed("skills")
    GameTooltip:Show()
    local redrawn = 0
    GameTooltip.GetItem = function() return "Plain Trinket", link(7001) end
    GameTooltip.RefreshData = function() redrawn = redrawn + 1 end
    text = lines(7001)
    check(text:find("Junk | ?", 1, true) and builds == 0, "before the first build: Junk ?: " .. text)
    local worst = 0
    for _ = 1, 400 do
        local f = cpu()
        MOCK.Tick(0.02)
        worst = math.max(worst, cpu() - f)
        if not ns.Data.Busy() then break end
    end
    check(builds == 1, "built in the background: " .. builds)
    check(redrawn == 1, "the tooltip drawn again: " .. redrawn)
    check(worst <= 4.07, string.format("background build frames %.2f ms worst", worst))
    if os.getenv and os.getenv("TALOD_FRAME_REPORT") and io and io.stderr then
        io.stderr:write(string.format("TOOLTIP %d: first hover after a loot %.2f ms, after a skill change %.2f ms, background build worst frame %.2f ms" .. string.char(10),
            iface, firstHover, ms, worst))
    end
    text = lines(7001)
    check(not text:find("?", 1, true), "then the real line: " .. text)
    -- Another item shown by then: not redrawn.
    ns.Data.Changed("skills")
    GameTooltip.GetItem = function() return "Gray Shard", link(7002) end
    lines(7001)
    for _ = 1, 400 do MOCK.Tick(0.02) if not ns.Data.Busy() then break end end
    check(redrawn == 1, "another item on the tooltip: left alone: " .. redrawn)
    GameTooltip.GetItem, GameTooltip.RefreshData = nil, nil
    J.BuildReagents = build
    debugprofilestop = nil
end
scenarios.sell_junk_p343_tooltip_hover = function() tooltipCheck(16001) end
scenarios.sell_junk_p343_tooltip_hover_era = function() tooltipCheck(11509) end

---------------------------------------------------------------------------
-- Kept by id; greys that open; tooltip edge cases; unknown quest status and
-- bag kind; Always sell's limits
---------------------------------------------------------------------------
local function idsCheck(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    check((why(J, 7001)) == "junk", "plain white vendor trash still sells")
    for _, e in ipairs({ { 17056, "Light Feather" }, { 8154, "Scorpid Scale" }, { 15416, "Black Dragonscale" },
        { 5134, "Small Furry Paw (Darkmoon)" }, { 19933, "Glowing Scorpid Blood (Darkmoon)" },
        { 1468, "Murloc Fin (a recipe reagent)" }, { 2725, "Stranglethorn page (a quest asks for it)" } }) do
        local v, w = why(J, e[1])
        check(v == "keep", e[2] .. " kept: " .. tostring(v) .. " " .. tostring(w))
    end
    -- A grey turn-in on the list too.
    local v, w = why(J, 11407)
    check(v == "keep", "Torn Bear Pelt (grey, Darkmoon) kept: " .. tostring(v) .. " " .. tostring(w))
    -- The quest list came from the generator.
    check(#J.QUEST_IDS > 10, "quest list filled: " .. #J.QUEST_IDS)
    -- Always sell set by hand still sells one (it overrides kinds and lists).
    J.SetMark(17056, "always")
    check((why(J, 17056)) == "junk", "Light Feather marked Always sell: sold")
    J.SetMark(17056, nil)
end
scenarios.sell_junk_p343_kept_ids = function() idsCheck(16001) end
scenarios.sell_junk_p343_kept_ids_era = function() idsCheck(11509) end

local function greyCheck(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    put(0, 1, 7101, 1) put(0, 2, 7102, 1) put(0, 3, 7103, 1) put(0, 4, 7002, 1)
    local function slot(s, id) return why(J, id, { bag = 0, slot = s, bagFamily = 0, facts = J.SlotFacts(0, s) }) end
    local LOCKED_TEXT = rawget(_G, "LOCKED") or "Locked"
    local OPEN_TEXT = rawget(_G, "ITEM_OPENABLE") or "<Right Click to Open>"
    MOCK.tooltipLines[7102] = { LOCKED_TEXT }
    MOCK.tooltipLines[7101] = { OPEN_TEXT }
    local v, w = slot(2, 7102)
    check(v == "keep" and w:find("opens", 1, true), "grey lockbox (Locked line) kept: " .. tostring(w))
    v, w = slot(1, 7101)
    check(v == "keep" and w:find("opens", 1, true), "grey junkbox (Right Click to Open) kept: " .. tostring(w))
    -- The slot says it has loot.
    MOCK.tooltipLines[7101] = nil
    local info = C_Container.GetContainerItemInfo
    C_Container.GetContainerItemInfo = function(bag, s)
        local r = info(bag, s)
        if r and bag == 0 and s == 1 then r.hasLoot = true end
        return r
    end
    v, w = slot(1, 7101)
    check(v == "keep", "grey with loot in it kept: " .. tostring(w))
    C_Container.GetContainerItemInfo = info
    -- A grey whose tooltip has no such line sells.
    v, w = slot(3, 7103)
    check(v == "junk", "a plain grey sells: " .. tostring(w))
    -- Unreadable tooltip: kept only when it looks openable.
    MOCK.tooltipUnreadable[7101], MOCK.tooltipUnreadable[7103] = true, true
    v = slot(1, 7101)
    check(v == "keep", "unreadable junkbox kept")
    v = slot(3, 7103)
    check(v == "junk", "unreadable plain grey still sells")
    local TI = C_TooltipInfo
    C_TooltipInfo = nil
    check((slot(4, 7002)) == "junk", "no tooltip data at all: a plain grey still sells")
    check((slot(1, 7101)) == "keep", "no tooltip data at all: a junkbox kept")
    C_TooltipInfo = TI
    MOCK.tooltipUnreadable[7101], MOCK.tooltipUnreadable[7103] = nil, nil
    -- At the vendor: the lockbox and the junkbox stay, the plain greys go.
    MOCK.tooltipLines[7101] = { OPEN_TEXT }
    TALODDB.sellJunk = true
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(60) MOCK.FireEvent("MERCHANT_CLOSED")
    table.sort(MOCK.sold)
    check(MOCK.bags[0][1] ~= nil and MOCK.bags[0][2] ~= nil and #MOCK.sold == 2 and MOCK.sold[1] == 7002 and MOCK.sold[2] == 7103,
        "junkbox and lockbox stayed, the plain greys sold: " .. table.concat(MOCK.sold, ","))
    MOCK.tooltipLines[7101], MOCK.tooltipLines[7102] = nil, nil
end
scenarios.sell_junk_p343_grey_opens = function() greyCheck(16001) end
scenarios.sell_junk_p343_grey_opens_era = function() greyCheck(11509) end

local function tipCheck(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    local USE = rawget(_G, "ITEM_SPELL_TRIGGER_ONUSE") or "Use:"
    MOCK.tooltipLines[7104] = { "|cff00ff00" .. USE .. " Summons a thing.|r" }
    local v, w = why(J, 7104)
    check(v == "keep" and w:find("Use:", 1, true), "a coloured Use: line keeps a white: " .. tostring(w))
    MOCK.tooltipLines[7106] = { rawget(_G, "ITEM_READABLE") or "<Right Click to Read>" }
    v, w = why(J, 7106)
    check(v == "keep" and w:find("read", 1, true), "a readable white kept: " .. tostring(w))
    -- Only the name line: the data is not all there.
    local byId = C_TooltipInfo.GetItemByID
    C_TooltipInfo.GetItemByID = function(id)
        if id == 7105 then return { lines = { { leftText = "Odd Stone" } } } end
        return byId(id)
    end
    v, w = why(J, 7105)
    check(v == "keep" and w:find("could not be read", 1, true), "only the name line: kept: " .. tostring(w))
    C_TooltipInfo.GetItemByID = byId
    MOCK.tooltipLines[7104], MOCK.tooltipLines[7106] = nil, nil
    MOCK.tooltipLines[7105] = { "Sell Price: 40" }
    check((why(J, 7105)) == "junk", "the same white with a full tooltip sells")
    MOCK.tooltipLines[7105] = nil
end
scenarios.sell_junk_p343_tooltip_lines = function() tipCheck(16001) end
scenarios.sell_junk_p343_tooltip_lines_era = function() tipCheck(11509) end

local function unknownCheck(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    -- Class and bind unknown, no slot quest answer: kept even when marked.
    J.SetMark(7108, "always")
    local v, w = why(J, 7108)
    check(v == "keep" and w:find("quest", 1, true), "Always sell, quest status unknown: kept: " .. tostring(w))
    J.SetMark(7108, nil)
    -- An unknown item class is kept (unmarked).
    v, w = why(J, 7109)
    check(v == "keep", "unknown item class kept: " .. tostring(w))
    -- A bag whose kind the game does not say: never sold from, even marked.
    put(1, 1, 7001, 1)
    local fam = C_Container.GetContainerNumFreeSlots
    C_Container.GetContainerNumFreeSlots = function(bag) if bag == 1 then return nil end return fam(bag) end
    check(J.BagFamily(1) == nil, "bag 1's kind is unknown")
    v, w = why(J, 7001, { bag = 1, slot = 1, bagFamily = J.BagFamily(1), facts = J.SlotFacts(1, 1) })
    check(v == "keep" and w:find("unknown kind", 1, true), "unknown bag kind: kept: " .. tostring(w))
    J.SetMark(7001, "always")
    check((why(J, 7001, { bag = 1, slot = 1, bagFamily = J.BagFamily(1), facts = J.SlotFacts(1, 1) })) == "keep",
        "unknown bag kind, marked: kept")
    J.SetMark(7001, nil)
    TALODDB.sellJunk = true
    put(0, 1, 7001, 1)
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(60) MOCK.FireEvent("MERCHANT_CLOSED")
    check(#MOCK.sold == 1 and MOCK.bags[1][1] ~= nil, "at the vendor: the backpack copy sold, the other stayed: " .. #MOCK.sold)
    C_Container.GetContainerNumFreeSlots = fam
end
scenarios.sell_junk_p343_unknown_kept = function() unknownCheck(16001) end
scenarios.sell_junk_p343_unknown_kept_era = function() unknownCheck(11509) end

-- A quest answer the bag slot gives as a secret (hidden by the game) is
-- unknown, not "no": the item is kept, marked Always sell or not, and with the
-- class unknown too. A readable "no" still sells. Both the C_Container call
-- and the older global one.
local function hiddenQuest(iface, legacy)
    MOCK.EnableSecrets()   -- before the load: the addon reads the game's secret checks then
    local ns = setup(iface)
    local J = ns.Market.Junk
    local answer = "hidden flag"
    local function info()
        if answer == "hidden flag" then return MOCK.Secret(false), nil end
        if answer == "hidden id" then return false, MOCK.Secret(0) end
        return false, nil
    end
    if legacy then
        C_Container.GetContainerItemQuestInfo = nil
        GetContainerItemQuestInfo = function() return info() end
    else
        C_Container.GetContainerItemQuestInfo = function()
            local isQuest, id = info()
            return { isQuestItem = isQuest, questID = id }
        end
    end
    local function ctxFor(bag, slot)
        return { bag = bag, slot = slot, bagFamily = J.BagFamily(bag), facts = J.SlotFacts(bag, slot) }
    end
    put(0, 1, 7002, 1)   -- gray vendor trash, class and bind known
    put(0, 2, 7108, 1)   -- class and bind unknown
    for _, a in ipairs({ "hidden flag", "hidden id" }) do
        answer = a
        local sf = J.SlotFacts(0, 1)
        check(sf.quest == nil, a .. ": the slot's quest answer is unknown, not no: " .. tostring(sf.quest))
        local v, w = why(J, 7002, ctxFor(0, 1))
        check(v == "keep" and w and w:find("quest", 1, true), a .. ": kept: " .. tostring(v) .. " " .. tostring(w))
        J.SetMark(7002, "always")
        v, w = why(J, 7002, ctxFor(0, 1))
        check(v == "keep" and w and w:find("quest", 1, true), a .. ", Always sell: kept: " .. tostring(v) .. " " .. tostring(w))
        J.SetMark(7002, nil)
        J.SetMark(7108, "always")
        v, w = why(J, 7108, ctxFor(0, 2))
        check(v == "keep", a .. ", class unknown too, Always sell: kept: " .. tostring(v) .. " " .. tostring(w))
        J.SetMark(7108, nil)
    end
    answer = "no"
    check(J.SlotFacts(0, 1).quest == false, "a readable no is no")
    check((why(J, 7002, ctxFor(0, 1))) == "junk", "a readable no: sold")
    -- At the vendor: nothing sold while the answer is hidden; sold once it reads "no".
    MOCK.bags[0][2] = nil
    TALODDB.sellJunk = true
    answer = "hidden flag"
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    MOCK.FireEvent("MERCHANT_SHOW") ticks(60) MOCK.FireEvent("MERCHANT_CLOSED")
    check(#MOCK.sold == 0, "at the vendor, hidden answer: nothing sold: " .. #MOCK.sold)
    answer = "no"
    ticks(8)
    MOCK.FireEvent("MERCHANT_SHOW") ticks(60) MOCK.FireEvent("MERCHANT_CLOSED")
    check(#MOCK.sold == 1, "at the vendor, readable no: sold: " .. #MOCK.sold)
end
scenarios.sell_junk_p343_quest_hidden = function() hiddenQuest(16001) end
scenarios.sell_junk_p343_quest_hidden_era = function() hiddenQuest(11509) end
scenarios.sell_junk_p343_quest_hidden_legacy = function() hiddenQuest(11509, true) end

-- Always sell never overrides a set, the wishlist, the plan, worn or refundable items.
local function alwaysLimits(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    J.SetMark(7001, "always")
    check((why(J, 7001)) == "junk", "marked, nothing else: sold")
    C_EquipmentSet = { GetEquipmentSetIDs = function() return { 1 } end, GetItemIDs = function() return { [13] = 7001 } end }
    local v, w = why(J, 7001)
    check(v == "keep" and w:find("set", 1, true), "marked, in a set: kept: " .. tostring(w))
    C_EquipmentSet = nil
    local wish = ns.Loot.Wish
    ns.Loot.Wish = function(id) return id == 7001 end
    v, w = why(J, 7001)
    check(v == "keep" and w:find("wishlist", 1, true), "marked, on the wishlist: kept: " .. tostring(w))
    ns.Loot.Wish = wish
    v, w = why(J, 7001, { reagents = { [7001] = true } })
    check(v == "keep" and w:find("plan", 1, true), "marked, in the plan: kept: " .. tostring(w))
    MOCK.equippedIDs[13] = 7001
    v, w = why(J, 7001)
    check(v == "keep" and w:find("wearing", 1, true), "marked, worn: kept: " .. tostring(w))
    MOCK.equippedIDs[13] = nil
    v, w = why(J, 7001, { facts = { refund = true } })
    check(v == "keep" and w:find("refund", 1, true), "marked, refundable: kept: " .. tostring(w))
    J.SetMark(7001, nil)
end
scenarios.sell_junk_p343_always_limits = function() alwaysLimits(16001) end
scenarios.sell_junk_p343_always_limits_era = function() alwaysLimits(11509) end

-- Classic Era has no RefreshData: the redraw never runs another frame's
-- OnEnter (it could taint a Blizzard button or set off other addons); only a
-- bag slot holding the item is shown again with SetBagItem.
scenarios.sell_junk_p343_refresh_era = function()
    local ns = setup(11509)
    local Tip = ns.Tooltip
    put(0, 3, 7001, 1)
    GameTooltip:Show()
    GameTooltip.RefreshData = false   -- the client has none (the mock answers any method)
    GameTooltip.GetItem = function() return "Plain Trinket", link(7001) end
    local entered, setBag = 0, {}
    GameTooltip.SetBagItem = function(_, bag, slot) setBag[#setBag + 1] = bag .. ":" .. slot end
    local bagFrame = CreateFrame("Frame", "ContainerFrame1", UIParent)
    bagFrame.GetID = function() return 0 end
    local button = CreateFrame("Button", "ContainerFrame1Item3", bagFrame)
    button.GetID = function() return 3 end
    button:SetScript("OnEnter", function() entered = entered + 1 end)
    GameTooltip.GetOwner = function() return button end
    check(Tip.RefreshItem(7001) == true, "a bag slot with the item: redrawn")
    check(entered == 0, "its OnEnter was never run: " .. entered)
    check(#setBag == 1 and setBag[1] == "0:3", "shown again from its bag slot: " .. table.concat(setBag, ","))
    -- Any other owner: left alone until the next hover.
    local other = CreateFrame("Button", "SomeAddonButton", UIParent)
    other:SetScript("OnEnter", function() entered = entered + 1 end)
    GameTooltip.GetOwner = function() return other end
    check(Tip.RefreshItem(7001) == false and entered == 0 and #setBag == 1, "another owner: no redraw, no OnEnter")
    -- A bag slot that no longer holds that item: left alone.
    GameTooltip.GetOwner = function() return button end
    MOCK.bags[0][3] = link(7002)
    check(Tip.RefreshItem(7001) == false and entered == 0 and #setBag == 1, "the slot holds another item: no redraw")
    GameTooltip.GetItem, GameTooltip.GetOwner, GameTooltip.SetBagItem, GameTooltip.RefreshData = nil, nil, nil, nil
end

-- 0.34.4: every quest answer from the bag slot that is not a readable yes or
-- no is unknown, so the item is kept, Always sell too: none at all (nil), an
-- error, a secret, or something that is not a yes / no. The older global call
-- (used only without C_Container's) may answer nil for an ordinary item: nil
-- there is "no" for ordinary junk, but an Always sell item of unknown class
-- still needs a readable no. A readable "not a quest item" sells. Each case is
-- a real vendor visit, with Always sell off and on.
local function questAnswers(iface, legacy)
    MOCK.EnableSecrets()
    local ns = setup(iface)
    local J = ns.Market.Junk
    local answer
    -- What the game gives back: isQuest, questID (or an error).
    local function info()
        if answer == "error" then error("quest info failed") end
        if answer == "nil" then return nil, nil end
        if answer == "secret" then return MOCK.Secret(false), nil end
        if answer == "not boolean" then return 0, "x" end
        return false, nil        -- "no": a readable not-a-quest-item
    end
    if legacy then
        C_Container.GetContainerItemQuestInfo = nil
        GetContainerItemQuestInfo = function() return info() end
    else
        C_Container.GetContainerItemQuestInfo = function()
            local isQuest, id = info()
            if answer == "nil" then return nil end
            return { isQuestItem = isQuest, questID = id }
        end
    end
    TALODDB.sellJunk = true
    local function visit(mark)
        MOCK.bags[0] = {}
        put(0, 1, 7002, 1)   -- gray vendor trash, class and bind known
        put(0, 2, 7109, 1)   -- class unknown, bind known
        J.SetMark(7002, mark)
        J.SetMark(7109, mark)
        MOCK.sold = {}
        MOCK.FireEvent("BAG_UPDATE_DELAYED")
        ticks(8)
        MOCK.FireEvent("MERCHANT_SHOW") ticks(60) MOCK.FireEvent("MERCHANT_CLOSED")
        ticks(8)
        J.SetMark(7002, nil)
        J.SetMark(7109, nil)
        table.sort(MOCK.sold)
        return table.concat(MOCK.sold, ",")
    end
    local tag = (legacy and "global call, " or "") .. iface .. ": "
    if legacy then
        answer = "nil"
        local sold = visit(nil)
        check(sold == "7002", tag .. "nil: ordinary junk sells as before: " .. sold)
        sold = visit("always")
        check(sold == "7002", tag .. "nil, Always sell: the unknown-class item kept, the gray sold: " .. sold)
    end
    for _, a in ipairs(legacy and { "error", "secret", "not boolean" } or { "nil", "error", "secret", "not boolean" }) do
        answer = a
        check(J.SlotFacts(0, 1).quest == nil or not MOCK.bags[0][1], tag .. a .. ": not read as no")
        local sold = visit(nil)
        check(sold == "", tag .. a .. ": nothing sold: " .. sold)
        sold = visit("always")
        check(sold == "", tag .. a .. ", Always sell: nothing sold: " .. sold)
    end
    answer = "no"
    local sold = visit(nil)
    check(sold == "7002", tag .. "readable no: the gray trash sold: " .. sold)
    sold = visit("always")
    check(sold == "7002,7109", tag .. "readable no, Always sell: both sold: " .. sold)
end
scenarios.sell_junk_p344_quest_answers = function() questAnswers(16001) end
scenarios.sell_junk_p344_quest_answers_era = function() questAnswers(11509) end
scenarios.sell_junk_p344_quest_answers_legacy = function() questAnswers(16001, true) end
scenarios.sell_junk_p344_quest_answers_legacy_era = function() questAnswers(11509, true) end

-- 0.36.5: the vendor's first tick keeps room for the game's own merchant
-- window. The sort's first slice gets 1 ms; the slices after it take the
-- shared budget, so the sale is not slowed. The budget each slice is given is
-- read as the job asks for it (no clock, no noise); the first tick's whole
-- frame, on the CPU clock at its cheapest over three visits, stays 0.5 ms
-- under the limit.
local function firstTicks(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    cookingPlan(ns)
    -- The budget the sort asks for, slice by slice (nil = the shared one).
    local given
    local background = ns.Data.Background
    ns.Data.Background = function(name, fn, sources, opts)
        if name == J.SORT_JOB and given then
            opts = opts or {}
            local b = opts.budget
            opts.budget = function()
                local v = b
                if type(b) == "function" then v = b() end
                given[#given + 1] = v or "shared"
                return v
            end
        end
        return background(name, fn, sources, opts)
    end
    local firsts, seconds, frames, solds, budgets = {}, {}, {}, {}, {}
    for visitNo = 1, 3 do
        MOCK.sold = {}
        MOCK.bags[0], MOCK.bags[1], MOCK.bags[2] = {}, {}, {}
        for k = 1, 40 do put(math.floor((k - 1) / 16), (k - 1) % 16 + 1, 7200 + k, 1) end
        MOCK.FireEvent("BAG_UPDATE_DELAYED")
        ticks(2)
        ns.Data.Forget()
        ns.Data.Changed("skills")
        realClock()
        local idle = {}
        for i = 1, 31 do local b = cpu() MOCK.Tick(0) idle[i] = cpu() - b end
        table.sort(idle)
        idle = idle[16]
        collectgarbage("collect")
        collectgarbage("stop")
        ns.Data.ResetTimings()
        given = {}
        budgets[visitNo] = given
        MOCK.FireEvent("MERCHANT_SHOW")
        local sliceN = 0
        local function sortMs()
            for _, t in ipairs(ns.Data.Timings() or {}) do
                if t.kind == "background" and t.name == J.SORT_JOB then return t.max end
            end
        end
        local open = sortMs()
        if open then sliceN = 1 firsts[visitNo] = open end
        for _ = 1, 4000 do
            if sliceN >= 2 then break end
            ns.Data.ResetTimings()
            local t = cpu()
            MOCK.Tick(0.02)
            local cost = cpu() - t - idle
            local ms = sortMs()
            if ms then
                sliceN = sliceN + 1
                if sliceN == 1 then firsts[visitNo], frames[visitNo] = ms, cost else seconds[visitNo] = ms end
            end
        end
        collectgarbage("restart")
        debugprofilestop = nil
        for _ = 1, 4000 do
            if not J.Running() and (not J.last or J.last.reported) and #MOCK.sold > 0 then break end
            MOCK.Tick(0.02)
        end
        solds[visitNo] = #MOCK.sold
        MOCK.FireEvent("MERCHANT_CLOSED")
        ticks(2)
    end
    local function least(t) local m for _, v in pairs(t) do if not m or v < m then m = v end end return m end
    ns.Data.Background = background
    local first, second, frame = least(firsts), least(seconds), least(frames)
    print(string.format("vendor first tick (%d): sort's first slice %.2f ms, second %.2f ms, first tick's frame %.2f ms (at their cheapest)",
        iface, first or -1, second or -1, frame or -1))
    for k = 1, 3 do
        local b = budgets[k]
        check(solds[k] == 40, "visit " .. k .. ": all 40 junk items sold: " .. tostring(solds[k]))
        check(type(b[1]) == "number" and b[1] <= 1, "visit " .. k .. ": the sort's first slice gets 1 ms: " .. tostring(b[1]))
        check(#b >= 2 and b[2] == "shared", "visit " .. k .. ": the slices after it take the shared budget: " .. tostring(b[2]))
    end
    check(frame and frame <= 4.07 - 0.5, string.format("the first tick's frame keeps 0.5 ms headroom: %.2f ms", frame or -1))
end
scenarios.sell_junk_first_tick = function() firstTicks(16001) end
scenarios.sell_junk_first_tick_era = function() firstTicks(11509) end

-- The shorter first slice changes nothing the player sees: the same items
-- sold in the same order, each on the same tick, and the "N junk items sold
-- for" line on the same tick as with today's first slice. A fake clock (each
-- read 0.02 ms on) makes the sort's slices the same on every machine; the
-- visits run with today's first slice and with the new one, in turn.
local function timeline(ns, firstMs)
    local J = ns.Market.Junk
    J.SORT_FIRST_MS = firstMs
    MOCK.sold = {}
    MOCK.bags[0], MOCK.bags[1], MOCK.bags[2] = {}, {}, {}
    for k = 1, 40 do put(math.floor((k - 1) / 16), (k - 1) % 16 + 1, 7200 + k, 1) end
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    ticks(2)
    ns.Data.Forget()
    ns.Data.Changed("skills")
    local fake = 0
    debugprofilestop = function() fake = fake + 0.02 return fake end
    MOCK.prints = {}
    local sales, line, sorted = {}, nil, nil
    MOCK.FireEvent("MERCHANT_SHOW")
    for tick = 1, 4000 do
        MOCK.Tick(0.02)
        local r = J.Run()
        if not sorted and (not r or not r.sorting) then sorted = tick end
        for k = #sales + 1, #MOCK.sold do sales[k] = MOCK.sold[k] .. "@" .. tick end
        if not line then
            for _, p in ipairs(MOCK.prints) do
                local n = p:match("(%d+) junk items? sold for")
                if n then line = n .. "@" .. tick break end
            end
        end
        if line and not J.Running() then break end
    end
    debugprofilestop = nil
    MOCK.FireEvent("MERCHANT_CLOSED")
    ticks(2)
    return table.concat(sales, " "), line, sorted
end

local function sameSale(iface)
    local ns = setup(iface)
    local J = ns.Market.Junk
    TALODDB.sellJunk = true
    cookingPlan(ns)
    local new = J.SORT_FIRST_MS
    timeline(ns, new)   -- once-a-session work is paid here
    local oldSales, oldLine, oldSorted = timeline(ns, 2)
    local newSales, newLine, newSorted = timeline(ns, new)
    local againSales, againLine = timeline(ns, 2)
    J.SORT_FIRST_MS = new
    print("sale timeline (" .. iface .. "): sorted at frame " .. tostring(oldSorted) .. " today, " .. tostring(newSorted)
        .. " new; line today " .. tostring(oldLine) .. ", new " .. tostring(newLine)
        .. "; first sales today " .. oldSales:sub(1, 40) .. " / new " .. newSales:sub(1, 40))
    check(oldSales == againSales and oldLine == againLine, "the fake clock gives the same visit twice")
    check(select(2, oldSales:gsub("@", "")) == 40, "today: all 40 sold")
    check(newSales == oldSales, "the same items, in the same order, each on the same tick")
    -- Today's order, written out: bag by bag, slot by slot.
    local ids = {}
    for id in newSales:gmatch("(%d+)@") do ids[#ids + 1] = tonumber(id) end
    local inOrder = #ids == 40
    for k = 1, #ids do if ids[k] ~= 7200 + k then inOrder = false end end
    check(inOrder, "sold bag by bag, slot by slot, as today: " .. newSales:sub(1, 60))
    check(newLine ~= nil and newLine == oldLine, "the chat line on the same tick: " .. tostring(oldLine) .. " / "
        .. tostring(newLine))
end
scenarios.sell_junk_first_tick_same_sale = function() sameSale(16001) end
scenarios.sell_junk_first_tick_same_sale_era = function() sameSale(11509) end
