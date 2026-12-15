-- Loot in chat (Market.lua, LootChat): the vendor and Auction House price to
-- the right of your loot lines, patterns from the game's own strings, stacks
-- as totals, unknown as "?", secret lines untouched, group members' lines
-- only when set, one build per line across chat frames, the cost per line;
-- the coin icons in chat and tooltips (ns.Money).
local scenarios, T = ...
local check, boot = T.check, T.boot

-- The game's strings (enUS), as both clients define them.
local STRINGS = {
    LOOT_ITEM_SELF = "You receive loot: %s.", LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d.",
    LOOT_ITEM_PUSHED_SELF = "You receive item: %s.", LOOT_ITEM_PUSHED_SELF_MULTIPLE = "You receive item: %sx%d.",
    LOOT_ITEM_CREATED_SELF = "You create: %s.", LOOT_ITEM_CREATED_SELF_MULTIPLE = "You create: %sx%d.",
    LOOT_ITEM = "%s receives loot: %s.", LOOT_ITEM_MULTIPLE = "%s receives loot: %sx%d.",
    LOOT_ITEM_PUSHED = "%s receives item: %s.", LOOT_ITEM_PUSHED_MULTIPLE = "%s receives item: %sx%d.",
}

local LEATHER = "|cffffffff|Hitem:4234::::::::20:::::::|h[Heavy Leather]|h|r"
local WOOL = "|cffffffff|Hitem:2592::::::::20:::::::|h[Wool Cloth]|h|r"
local BOUND = "|cff1eff00|Hitem:9001::::::::20:::::::|h[Bound Ring]|h|r"
local GREY = "|cff9d9d9d|Hitem:3300::::::::20:::::::|h[Rabbit's Foot]|h|r"
local QUEST = "|cffffffff|Hitem:9100::::::::20:::::::|h[Quest Note]|h|r"
local UNCACHED = "|cffffffff|Hitem:199999::::::::20:::::::|h[Odd Thing]|h|r"

local function setup(iface, opts)
    for k, v in pairs(STRINGS) do _G[k] = v end
    function GetItemInfo(id)
        -- name, link, quality, level, minLevel, type, subType, stack, equipLoc, icon, sellPrice, classID, subclassID, bindType
        if id == 4234 then return "Heavy Leather", nil, 1, 30, 0, "Trade Goods", "Leather", 20, "", 134256, 60, 7, 6, 0 end
        if id == 2592 then return "Wool Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132911, 33, 7, 5, 0 end
        if id == 9001 then return "Bound Ring", nil, 2, 20, 15, "Armor", "Misc", 1, "INVTYPE_FINGER", 133345, 250, 4, 0, 1 end
        if id == 3300 then return "Rabbit's Foot", nil, 0, 1, 0, "Junk", "Junk", 10, "", 133854, 9, 15, 0, 0 end
        if id == 9100 then return "Quest Note", nil, 1, 1, 0, "Quest", "Quest", 1, "", 134327, 0, 12, 0, 4 end
    end
    local ns = boot(iface, opts)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns
end

-- Coin icons back to letters, colors dropped: "Vendor 1s 80c  AH 3s (usual)".
local function plain(s)
    s = tostring(s or "")
    s = s:gsub("|T[^|]*GoldIcon[^|]*|t", "g"):gsub("|T[^|]*SilverIcon[^|]*|t", "s"):gsub("|T[^|]*CopperIcon[^|]*|t", "c")
    return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local lineID = 1000
-- What a chat frame shows for this loot line (a fresh line id each time).
local function shown(text)
    lineID = lineID + 1
    return MOCK.ChatText("CHAT_MSG_LOOT", text, "Tester", "", "", "", "", 0, 0, "", 0, lineID)
end
-- The price part after the game's line: under it by default (one line break
-- in the same message, then the prices), to its right when set.
local function suffix(text)
    local out = shown(text)
    if out == text then return nil end
    check(out:sub(1, #text) == text, "the game's line is kept whole, the prices after it")
    local rest = out:sub(#text + 1)
    if TALODDB.lootChatPlace ~= "inline" then
        check(rest:sub(1, 1) == "\n" and not rest:find("\n", 2, true), "exactly one line break, before the prices: " .. rest)
        rest = rest:sub(2)
    else
        check(not rest:find("\n", 1, true), "on the same line: no line break")
    end
    return plain(rest)
end

local function linesCheck(iface)
    local ns = setup(iface)
    local now = time()
    for i, p in ipairs({ 100, 104, 96 }) do ns.Prices.Record(4234, p, 50, now - (4 - i) * 86400, 5, "Heavy Leather") end
    check(ns.Market.LootChat.registered, "the chat filter is registered")

    -- Yours, one and a stack (the stack's total: 3 x 60c vendor, 3 x 100c usual AH).
    check(suffix("You receive loot: " .. LEATHER .. ".") == "  Vendor 60c  AH 1s (usual)", "one: " .. tostring(suffix("You receive loot: " .. LEATHER .. ".")))
    check(suffix("You receive loot: " .. LEATHER .. "x3.") == "  Vendor 1s 80c  AH 3s (usual)", "stack total: " .. tostring(suffix("You receive loot: " .. LEATHER .. "x3.")))
    -- Pushed (quest rewards, mail) and created (crafts), one and several.
    check(suffix("You receive item: " .. LEATHER .. ".") == "  Vendor 60c  AH 1s (usual)", "pushed")
    check(suffix("You receive item: " .. LEATHER .. "x2.") == "  Vendor 1s 20c  AH 2s (usual)", "pushed stack")
    check(suffix("You create: " .. LEATHER .. ".") == "  Vendor 60c  AH 1s (usual)", "created")
    check(suffix("You create: " .. LEATHER .. "x5.") == "  Vendor 3s  AH 5s (usual)", "created stack")

    -- No AH price seen: "AH ?", never 0. Not cached: "?" for what is unknown.
    check(suffix("You receive loot: " .. WOOL .. "x2.") == "  Vendor 66c  AH ?", "unknown AH: " .. tostring(suffix("You receive loot: " .. WOOL .. "x2.")))
    check(suffix("You receive loot: " .. UNCACHED .. ".") == "  Vendor ?  AH ?", "uncached: " .. tostring(suffix("You receive loot: " .. UNCACHED .. ".")))
    -- Bound on pickup / grey: no AH; nothing for a vendor: no Vendor; neither: the line as it was.
    check(suffix("You receive loot: " .. BOUND .. ".") == "  Vendor 2s 50c", "bound: vendor only")
    check(suffix("You receive loot: " .. GREY .. "x4.") == "  Vendor 36c", "grey: vendor only")
    check(suffix("You receive loot: " .. QUEST .. ".") == nil, "quest item: untouched")

    -- Other lines: untouched (gold, other chat, someone else's loot by default).
    check(suffix("You loot 5 Copper") == nil, "money line untouched")
    check(MOCK.ChatText("CHAT_MSG_GUILD", "You receive loot: " .. LEATHER .. ".") == "You receive loot: " .. LEATHER .. ".", "guild chat untouched")
    local other = "Buddy receives loot: " .. LEATHER .. "x2."
    check(suffix(other) == nil, "group member's loot untouched by default")
    TALODDB.lootChatGroup = true
    check(suffix(other) == "  Vendor 1s 20c  AH 2s (usual)", "group member's loot when set: " .. tostring(suffix(other)))
    check(suffix("Buddy receives item: " .. LEATHER .. ".") == "  Vendor 60c  AH 1s (usual)", "group member's pushed item")
    TALODDB.lootChatGroup = false

    -- Which prices.
    TALODDB.lootChatPriceKind = "vendor"
    check(suffix("You receive loot: " .. LEATHER .. "x3.") == "  Vendor 1s 80c", "vendor only")
    TALODDB.lootChatPriceKind = "ah"
    check(suffix("You receive loot: " .. LEATHER .. "x3.") == "  AH 3s (usual)", "AH only")
    check(suffix("You receive loot: " .. GREY .. ".") == nil, "AH only, grey: untouched")
    TALODDB.lootChatPriceKind = "both"
    -- Off: every line as the game wrote it.
    TALODDB.lootChatPrices = false
    check(suffix("You receive loot: " .. LEATHER .. "x3.") == nil, "setting off")
    TALODDB.lootChatPrices = true

    -- The words muted, the coins in white with the game's coin icons.
    local out = shown("You receive loot: " .. LEATHER .. "x3.")
    check(out:find(ns.Style.HEX.muted .. "Vendor|r |cffffffff1|TInterface\\MoneyFrame\\UI-SilverIcon", 1, true), "muted word, white coins: " .. out)
    check(not out:find("%d[gsc] ") and not out:find("%d[gsc]$"), "no 1g 1s 1c letters")

    -- Positional formats (other languages): the item and count found by argument number.
    local p, args = ns.Market.LootChat.Pattern("%2$s erhält Beute: %1$sx%3$d.")
    check(p and args[1] == 2 and args[2] == 1 and args[3] == 3, "positional arguments")
    return ns
end

scenarios.loot_chat_lines = function() linesCheck(11509) end
scenarios.loot_chat_lines_forever = function() linesCheck(16001) end

-- 12.x can make chat arguments secret: the line is left exactly as it is.
scenarios.loot_chat_secret = function()
    local ns = setup(16001, { secrets = true })
    local secret = MOCK.Secret("You receive loot: " .. LEATHER .. ".")
    local out = MOCK.ChatText("CHAT_MSG_LOOT", secret, "Tester", "", "", "", "", 0, 0, "", 0, 77)
    check(rawequal(out, secret), "secret line untouched")
    TALODDB.lootChatPlace = "inline"
    out = MOCK.ChatText("CHAT_MSG_LOOT", secret, "Tester", "", "", "", "", 0, 0, "", 0, 79)
    check(rawequal(out, secret), "secret line untouched on the same-line setting too")
    TALODDB.lootChatPlace = "below"
    -- A secret line id: still read as a line, never used as a key.
    local text = "You receive loot: " .. LEATHER .. "."
    out = MOCK.ChatText("CHAT_MSG_LOOT", text, "Tester", "", "", "", "", 0, 0, "", 0, MOCK.Secret(78))
    check(type(out) == "string" and out:find("Vendor", 1, true), "secret line id: the text still gets its prices")
    -- The coin formatter never takes a secret for a number.
    check(ns.Money(MOCK.Secret(100)) == "?" and ns.Coins(nil) == "?", "unknown money is ?")
end

-- Where the prices go: under the loot line (default: one message with one
-- line break, never a second chat line) or on the same line; switching
-- rebuilds, and the cache still serves the other chat frames.
scenarios.loot_chat_place = function()
    local ns = setup(16001)
    local LC = ns.Market.LootChat
    check(TALODDB.lootChatPlace == "below", "default: under the line")
    ns.Prices.Record(4234, 100, 50, time() - 3600, 5, "Heavy Leather")
    local text = "You receive loot: " .. LEATHER .. "x3."
    local function frame(n, id) return select(2, LC.Filter({ n }, "CHAT_MSG_LOOT", text, "Tester", "", "", "", "", 0, 0, "", 0, id)) end
    local built, hits = LC.stats.built, LC.stats.hits
    local a, b = frame(1, 7001), frame(2, 7001)
    check(a == b and LC.stats.built == built + 1 and LC.stats.hits == hits + 1, "one build, the other frame reuses it")
    local _, breaks = a:gsub("\n", "")
    check(breaks == 1 and a:sub(1, #text + 1) == text .. "\n" and plain(a:sub(#text + 2)) == "  Vendor 1s 80c  AH 3s (usual)",
        "one message: the line, one break, the prices: " .. plain(a))
    -- The same line.
    TALODDB.lootChatPlace = "inline"
    local c = frame(1, 7001)
    check(c == text .. a:sub(#text + 2), "on the same line: the same prices after the line: " .. plain(c))
    check(not c:find("\n", 1, true), "no line break")
    built = LC.stats.built
    check(frame(2, 7001) == c and LC.stats.built == built, "cached again for the other frame")
    TALODDB.lootChatPlace = "below"
    check(frame(1, 7002) == a, "back under the line")
    check(ns.Market.LootChat.ProbeNote():find("under the loot line", 1, true), "probe names the place")
end

-- Cost: once per chat frame per line. The first frame builds, the others
-- reuse it; a few thousand lines stay well under a frame's budget.
scenarios.loot_chat_cost = function()
    local ns = setup(11509)
    local LC = ns.Market.LootChat
    ns.Prices.Record(4234, 100, 50, time() - 3600, 5, "Heavy Leather")
    local text = "You receive loot: " .. LEATHER .. "x3."
    local function frame(n, id) return LC.Filter({ n }, "CHAT_MSG_LOOT", text, "Tester", "", "", "", "", 0, 0, "", 0, id) end

    -- Three chat frames show the loot: one build, two reuses, the same text.
    local built, hits = LC.stats.built, LC.stats.hits
    local _, a = frame(1, 5001)
    local _, b = frame(2, 5001)
    local _, c = frame(3, 5001)
    check(a and a == b and b == c, "the same text in every frame")
    check(LC.stats.built == built + 1 and LC.stats.hits == hits + 2, "one build, two cache hits: built "
        .. (LC.stats.built - built) .. ", hits " .. (LC.stats.hits - hits))
    -- Other chat in between is no work at all (not a loot line).
    local _, none = LC.Filter(nil, "CHAT_MSG_LOOT", "You loot 5 Copper", "Tester", "", "", "", "", 0, 0, "", 0, 5002)
    check(none == nil, "money line: nothing")

    -- The cache stays bounded however many lines go by.
    local N = 3000
    -- This thread's CPU (os.clock is wall time on Windows).
    local function clock() return (TALOD_CPU_MS and TALOD_CPU_MS() / 1000 or os.clock()) end
    local t0 = clock()
    for i = 1, N do frame(1, 10000 + i) end
    local first = (clock() - t0) / N
    t0 = clock()
    for i = 1, N do frame(2, 10000 + i) frame(3, 10000 + i) end
    local again = (clock() - t0) / (2 * N)
    print(string.format("loot chat cost: %.1f us per line (first frame), %.1f us per later frame", first * 1e6, again * 1e6))
    LOOT_CHAT_COST = { first = first, again = again }
    -- A soft target (a machine-speed figure): printed, never asserted; the frame rule is gated elsewhere.
    if first >= 0.002 then print("soft target: over 2 ms a line in the test runtime: " .. first) end
    -- The last lines are still cached (64 kept): frames 2 and 3 of the last ones reuse.
    hits = LC.stats.hits
    frame(2, 10000 + N) frame(3, 10000 + N)
    check(LC.stats.hits == hits + 2, "recent lines reused")
    hits, built = LC.stats.hits, LC.stats.built
    frame(2, 10001)
    check(LC.stats.built == built + 1, "an old line fell out of the bounded cache and is built again")
end

-- Coins in tooltips: item tooltip prices, a list row's tooltip; windows keep text.
scenarios.loot_chat_tooltip_coins = function()
    local ns = setup(11509)
    local now = time()
    for i, p in ipairs({ 12500, 12600, 12400 }) do ns.Prices.Record(4234, p, 50, now - (4 - i) * 86400, 5, "Heavy Leather") end
    local tip = {}
    local add = GameTooltip.AddDoubleLine
    GameTooltip.AddDoubleLine = function(_, l, r) tip[#tip + 1] = tostring(l) .. " | " .. tostring(r) end
    TALODDB.tooltipPrices = true
    ns.Tooltip.ItemLines(GameTooltip, 4234)
    GameTooltip.AddDoubleLine = add
    local text = table.concat(tip, " || ")
    check(text:find("UI-GoldIcon", 1, true) and text:find("UI-SilverIcon", 1, true), "item tooltip price in coins: " .. text)
    check(plain(text):find("Auction | 1g 24s each", 1, true), "the amount: " .. plain(text))
    check(not text:find("%dg ") and not text:find("%ds "), "no letters left in the tooltip")

    -- Windows keep text; a tooltip being built gets coins.
    check(ns.Professions.Money(12450) == "1g 24s" and ns.Money(95) == "95c" and ns.Money(0) == "0c", "window text unchanged")
    check(plain(ns.WithCoins(ns.Professions.Money, 12450)) == "1g 24s", "the same amount in coins")
    check(ns.Money(12450) == "1g 24s", "and back to text after")
    -- An error inside still restores the text form.
    check(not pcall(ns.WithCoins, function() error("boom") end) and ns.Money(5) == "5c", "scope restored after an error")

    -- The price graph's readout.
    local lines = ns.WithCoins(ns.PriceChart.PointLines, { t = now, p = 12500, n = 50, a = 5 }, "looks")
    check(plain(table.concat(lines, "\n")):find("Lowest 1g 25s each", 1, true), "graph readout in coins")

    -- The game's own coin string when the client has it.
    local seen
    GetCoinTextureString = function(c) seen = c return "GAME" .. c end
    check(ns.Coins(12345) == "GAME12300" and seen == 12300, "the game's coin string, copper left out from 1 gold")
    GetCoinTextureString = nil
    C_CurrencyInfo = C_CurrencyInfo or {}
    C_CurrencyInfo.GetCoinTextureString = function(c) return "NEW" .. c end
    check(ns.Coins(250) == "NEW250", "the newer engine's coin string")
    C_CurrencyInfo.GetCoinTextureString = nil
end
