-- Economy 2a: Gold and auction figures that were false. The all-characters
-- gold chart keeps the days before another character was first read (and
-- never calls that character's gold a gain); Trades counts players, not mail
-- subjects; a listing past its end is not "listed now"; the craft tracker
-- does not say "after the cut" for vendor money.
local scenarios, T = ...
local check, boot = T.check, T.boot

local LINEN = 2589

local function plain(text) return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local function tipLines()
    local out = {}
    for i = 1, GameTooltip:NumLines() do
        local l = _G["GameTooltipTextLeft" .. i]
        out[i] = plain(l and l:GetText())
    end
    return out
end

local function has(lines, pattern)
    for _, l in ipairs(lines) do if l:find(pattern, 1, true) then return l end end
end

local function setup()
    function GetItemInfo(id)
        if id == LINEN then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
    end
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns
end

local function day(money) return { inc = 0, exp = 0, by = {}, money = money } end

-- Two characters: Main read on 11-05 and 11-08, Alt first read on 11-08.
local function twoCharacters(ns)
    TALODDB.economy = {
        ["Main-Mockrealm"] = { log = {}, auctions = {}, days = { ["2026-11-05"] = day(1000000), ["2026-11-08"] = day(1000000) } },
        ["Alt-Mockrealm"] = { log = {}, auctions = {}, days = { ["2026-11-08"] = day(10000000) } },
    }
    ns.Data.Changed("economy")
end

-- The chart's point for a day, and its index.
local function point(series, dayKey)
    for i, p in ipairs(series) do if p[1] == dayKey then return p, i end end
end

scenarios.econ2a_gold_chart_keeps_history = function()
    local ns = setup()
    twoCharacters(ns)
    -- The day before Alt's first reading: known for the characters read by then
    -- (a part), never a sum of every character (money stays unknown).
    local out = ns.Economy.ScopeDays("all")
    local d5 = out["2026-11-05"]
    check(d5.money == nil, "not every character known: no account total")
    check(d5.part == 1000000 and d5.have == 1 and d5.of == 2, "Main's gold kept as a part, 1 of 2 characters: "
        .. tostring(d5.part) .. " " .. tostring(d5.have) .. "/" .. tostring(d5.of))
    check(out["2026-11-08"].money == 11000000 and out["2026-11-08"].have == 2, "both read: the total")

    local UI = ns.EconomyUI
    UI.Toggle()
    UI.state.scope, UI.state.range, UI.state.view = "all", 0, "overview"
    UI.Refresh()
    local plot = UI.views.overview.plot
    plot._width, plot._height = 400, 300
    UI.Refresh()
    local p5, i5 = point(plot.series, "2026-11-05")
    local p8, i8 = point(plot.series, "2026-11-08")
    check(p5 and p5[2] == 1000000 and p5.n == 1 and p5.of == 2, "11-05 stays on the chart, for 1 of 2 characters")
    check(p8 and p8[2] == 11000000 and p8.n == 2 and i8 == i5 + 1, "11-08 next, for both")
    -- No line between points that count different characters.
    check(not (plot.lines[i5] and plot.lines[i5]:IsShown()), "no line from 1 character to 2")

    -- Hover 11-08: Alt's 10,000,000 is not a change.
    plot.IsMouseOver = function() return true end
    plot.GetLeft = function() return 0 end
    MOCK.cursorX = plot.X(i8)
    plot.hovering = nil
    plot:Fire("OnUpdate")
    local lines = tipLines()
    check(plot.hovering == i8, "hover on 11-08")
    check(not has(lines, "+1000g"), "Alt's gold is not shown as a gain: " .. table.concat(lines, " | "))
    check(has(lines, "Change: not counted, another character's gold first counted here"), "the hover says why the change is not counted: " .. table.concat(lines, " | "))
    check(not has(lines, "Change: ?"), "no bare ? for the change")
    -- Hover 11-05: says how many characters it covers.
    MOCK.cursorX = plot.X(i5)
    plot.hovering = nil
    plot:Fire("OnUpdate")
    lines = tipLines()
    check(has(lines, "1 of 2 characters"), "the part point says so: " .. table.concat(lines, " | "))

    -- The subtitle compares like with like: from 11-08 on, not from Main alone.
    local sub = plain(UI.views.overview.chartCard.sub:GetText())
    check(not sub:find("+1000g", 1, true), "subtitle change is not Alt's gold: " .. sub)
    check(sub:find("fewer characters", 1, true), "subtitle says earlier days count fewer characters: " .. sub)

    -- One character: its own readings, as before.
    local one = ns.Economy.ScopeDays("Main-Mockrealm")
    check(one["2026-11-05"].money == 1000000, "one character: its own readings")
end

scenarios.econ2a_trades_count_players = function()
    local ns = setup()
    local c = ns.Economy.Char()
    local now = time()
    c.log = {
        { t = now - 50, kind = "transfer", amount = 100, detail = "from Alt: loan" },
        { t = now - 40, kind = "transfer", amount = 200, detail = "from Alt: more gold" },
        { t = now - 30, kind = "transfer", amount = -300, detail = "to Alt: back" },
        { t = now - 20, kind = "trade", amount = 50, detail = "Bob" },
        { t = now - 10, kind = "trade", amount = 60, detail = "Bob" },
    }
    ns.Data.Changed("economy")
    local UI = ns.EconomyUI
    UI.Toggle()
    UI.state.scope, UI.state.range, UI.state.view = "all", 0, "trades"
    UI.Refresh()
    for _ = 1, 30 do MOCK.Tick(0.1) end
    UI.Refresh()
    local title = plain(UI.views.trades.card.title:GetText())
    check(title:find("5 with 2 players", 1, true), "Alt and Bob, not one player per mail subject: " .. title)
    check(ns.Economy.Partner("from Alt: loan") == "Alt" and ns.Economy.Partner("to Alt-Other Realm: x: y") == "Alt-Other Realm"
        and ns.Economy.Partner("Bob") == "Bob", "partner names")
end

scenarios.econ2a_listed_now_not_past_end = function()
    local ns = setup()
    local c = ns.Economy.Char()
    local now = time()
    local link = MOCK.ItemLink(LINEN, "Linen Cloth")
    c.auctions = {
        { name = link, count = 5, t = now - 3 * 86400, duration = "48 h", status = "listed", buyout = 500 },
        { name = link, count = 2, t = now - 3600, duration = "48 h", status = "listed", buyout = 200 },
        { name = link, count = 1, t = now - 3600, status = "listed", buyout = 100 },
    }
    ns.Data.Changed("economy")
    ns.Market.InvalidateSales()
    local s = ns.Market.MySales(LINEN)
    check(s.listed == 3, "listed now: the 2 in time and the 1 with no known end, not the 5 past their end: " .. tostring(s.listed))
    check(s.overdue == 5, "the 5 past their end: " .. tostring(s.overdue))

    -- By item: "5 may have ended" (muted), never "ended?"; the tooltip says why.
    local UI = ns.MarketUI
    ns.Nav.Go("ah", "mine", "By item")
    for _ = 1, 30 do MOCK.Tick(0.1) end
    local list = UI.views.sellthrough.list
    list._height = 4000
    list:Draw()
    local made
    for _, r in ipairs(list.rows) do
        if r:IsShown() and r.item and not r.item.header and plain(r.item.text):find("Linen Cloth", 1, true) then made = r.item end
    end
    check(made, "a By item row for Linen Cloth")
    local text = plain(made.text)
    check(text:find("3 listed now", 1, true) and text:find("5 may have ended", 1, true) and not text:find("ended?", 1, true),
        "By item words: " .. text)
    made.tooltip(UIParent)
    check(has(tipLines(), "no auction letter seen for them yet"), "the tooltip says why: " .. table.concat(tipLines(), " | "))
end

scenarios.econ2a_tracker_vendor_words = function()
    local ns = setup()
    MOCK.skillLines = { { "Professions", true, true }, { "Tailoring", false, nil, 60, 0, 0, 75 } }
    local Track, UI = ns.CraftTrack, ns.CraftTrackUI
    local vest = ns.ProfessionData.recipes[2385]       -- Brown Linen Vest: no AH look, a vendor price
    check(Track.Start(vest, 2), "tracking starts")
    local plan = Track.Plan()
    check(plan.value and plan.value > 0 and plan.valueSrc == "vendor", "the vest's value is vendor money: "
        .. tostring(plan.value) .. " " .. tostring(plan.valueSrc))
    check(UI.Open(), "window opens")
    UI.Refresh()
    local text = plain(UI.frame().summary:GetText())
    check(not text:find("after the cut", 1, true), "vendor money is not 'after the cut': " .. text)
    check(text:find("vendor pays", 1, true), "it says a vendor pays it: " .. text)

    -- One vest listed at the last look: one at the AH after the cut, the other to a vendor.
    ns.Prices.Record(vest.creates, 5000, 1, time(), 1, "Brown Linen Vest")
    plan = Track.Plan()
    check(plan.valueSrc == "ah" and plan.atVendor == 1, "one at the AH, one to a vendor: " .. tostring(plan.valueSrc) .. " " .. tostring(plan.atVendor))
    UI.Refresh()
    text = plain(UI.frame().summary:GetText())
    check(text:find("after the cut (1 to a vendor)", 1, true), "AH money after the cut, the rest named: " .. text)
end

-- Review INFO E2A-2: one player counted once whether a line names them with
-- their realm or without it (a name alone is on your realm).
scenarios.econ2a_trades_same_player_with_realm = function()
    local ns = setup()
    local c = ns.Economy.Char()
    local now = time()
    local realm = GetRealmName()
    c.log = {
        { t = now - 50, kind = "transfer", amount = 100, detail = "from Alt: loan" },
        { t = now - 40, kind = "trade", amount = 50, detail = "Alt-" .. realm },
        { t = now - 30, kind = "trade", amount = 60, detail = "Bob" },
        { t = now - 20, kind = "trade", amount = 70, detail = "Bob-Other Realm" },
    }
    ns.Data.Changed("economy")
    local key = ns.Economy.PartnerKey
    check(key and key("from Alt: loan") == key("Alt-" .. realm), "Alt and Alt-<your realm>: one player")
    check(key("Bob") ~= key("Bob-Other Realm"), "Bob here and Bob on another realm: two players")
    local UI = ns.EconomyUI
    UI.Toggle()
    UI.state.scope, UI.state.range, UI.state.view = "all", 0, "trades"
    UI.Refresh()
    for _ = 1, 30 do MOCK.Tick(0.1) end
    UI.Refresh()
    local title = plain(UI.views.trades.card.title:GetText())
    check(title:find("4 with 3 players", 1, true), "Alt once, Bob twice (two realms): " .. title)
end

-- Review INFO E2A2-1: a name holds no hyphen and a realm may ("Azjol-Nerub"),
-- so a "Name-Realm" splits at the first hyphen.
scenarios.econ2a_hyphenated_realm = function()
    local ns = setup()
    local E = ns.Economy
    -- One player, the realm written with its hyphen or with a space.
    check(E.PartnerKey("Alt-Azjol-Nerub") == E.PartnerKey("to Alt-Azjol Nerub: hi"),
        "Alt on Azjol-Nerub, both spellings: " .. tostring(E.PartnerKey("Alt-Azjol-Nerub")) .. " / " .. tostring(E.PartnerKey("to Alt-Azjol Nerub: hi")))
    check(E.PartnerKey("Alt-Azjol-Nerub") ~= E.PartnerKey("Alt"), "not the Alt on your realm")
end

scenarios.econ2a_hyphenated_realm_own = function()
    local ns = setup()
    local E = ns.Economy
    -- Your own character on a hyphenated realm is yours.
    TALODDB.economy["Alt-Azjol-Nerub"] = { log = {}, auctions = {}, days = {} }
    check(E.IsOwn("Alt-Azjol-Nerub"), "Alt-Azjol-Nerub is your character")
    check(E.IsOwn("Alt-Azjol Nerub"), "also with the realm's space")
    check(not E.IsOwn("Alt-Nerub"), "Alt on another realm is not")
    -- The server's full name on such a realm (economy[key].full).
    TALODDB.economy["Other-Mockrealm"] = { log = {}, auctions = {}, days = {}, full = "Other Surname-Azjol-Nerub" }
    check(E.IsOwn("Other Surname-Azjol-Nerub"), "the full name with a hyphenated realm is yours")
end

scenarios.econ2a_hyphenated_realm_claimant = function()
    local ns = setup()
    -- Store: the old key "First-Azjol-Nerub" is claimed by "First Surname-Azjol-Nerub".
    TALODDB.guildMyNames = { ["First-Azjol-Nerub"] = "First Surname-Azjol-Nerub" }
    local out = ns.Store.Claimants("First-Azjol-Nerub")
    check(#out == 1 and out[1] == "First Surname-Azjol-Nerub", "claimant on a hyphenated realm: " .. #out)
end

-- Review condition E2A21-C1: on WoW Forever the game hands names back as
-- "First-Surname[-Realm]"; PartnerKey reads them the server's way
-- ("First Surname-Realm") before splitting at the first hyphen.
scenarios.econ2a_hyphenated_realm_forever = function()
    MOCK.SetGuild({ roster = { { name = "Aalina Windsong", rank = 1, level = 30, online = true } } })
    GetRealmName = function() return "Mockrealm" end
    MOCK.iface = 16001
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Aalina", realm = "Windsong", level = 30,
        faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.Tick(0.3)
    local G, E = ns.Guild, ns.Economy
    check(G.SplitNames(), "Forever names")
    -- Azjol-Nerub learned the way the addon learns it: a name the server wrote.
    check(not G.IsRealm("Azjol-Nerub"), "Azjol-Nerub not known yet")
    local full = G.FromFull("Kael Dawnstrider-Azjol-Nerub")
    check(full == "Kael Dawnstrider-Azjol-Nerub", "the server's name kept whole: " .. tostring(full))
    check(not G.IsRealm("Nerub") and not G.IsRealm("Dawnstrider-Azjol"), "no half realm learned")
    check(G.IsRealm("Azjol-Nerub"), "Azjol-Nerub known")
    local K = E.PartnerKey
    check(K("First-Surname-Azjol-Nerub") == K("First Surname-Azjol-Nerub"),
        "the game's and the server's spelling, one player: " .. tostring(K("First-Surname-Azjol-Nerub")) .. " / " .. tostring(K("First Surname-Azjol-Nerub")))
    check(K("First-Surname") == K("First Surname") and K("First Surname") == K("First Surname-Mockrealm"),
        "bare, on your realm: " .. tostring(K("First-Surname")) .. " / " .. tostring(K("First Surname")))
    check(K("Bob-Azjol-Nerub") == "bob-azjolnerub" and K("Bob-Azjol-Nerub") ~= K("Bob Azjol-Nerub"),
        "Bob on Azjol-Nerub, not Bob Azjol on Nerub: " .. tostring(K("Bob-Azjol-Nerub")))
end
