-- Frame cost and garbage: work that must not decode, rebuild or allocate per
-- item when the answer does not need it (price history count, Prices tab,
-- login warm-up, Desk keys, roster read, item info, plate tick, unit events).
local scenarios, T = ...
local check, boot = T.check, T.boot

local DAY = 86400

-- Looks as the old cleanup read them: every look decoded, kept / gone split.
local function Expected(P, e, cutoff)
    local looks, kept, gone = P.Looks(e), {}, {}
    for _, x in ipairs(looks) do
        if x.t < cutoff then gone[#gone + 1] = x else kept[#kept + 1] = x end
    end
    return #gone, P.PackLooks(kept), P.PackLooks(gone), #kept < #looks
end

-- The price history rule counts without a table per look: nothing old =
-- no look decoded at all; the counts and what is kept / archived are the
-- same as a full decode.
scenarios.eff_price_history_count = function()
    local ns = boot(11509)
    TALODDB.auctionPrices = true
    local P, rule = ns.Prices, ns.Cleanup.rules.priceHistory
    local realm = {}
    TALODDB.prices[P.RealmKey()] = realm
    local now = MOCK.now
    local function Look(t, p) return t .. ":" .. p .. ":5:1:1:" end
    for id = 1, 400 do
        local parts = {}
        for i = 1, 20 do parts[i] = Look(now - (40 - i) * DAY - id, 100 + i) end
        realm[id] = { p = 100, t = now, n = 5, h = table.concat(parts, ",") }
    end
    local calls = 0
    local looks = P.Looks
    P.Looks = function(e) calls = calls + 1 return looks(e) end
    -- Days 60: nothing older (the oldest look is 39 days back).
    check(ns.Cleanup.Preview(rule) == 0, "nothing old to count")
    check(calls == 0, "nothing old: no look decoded (" .. calls .. " entries decoded)")
    -- A second realm and odd entries: a broken look, a broken first look, an
    -- old table history (before Store v3), an entry with no history.
    local other = {}
    TALODDB.prices["Other-Horde"] = other
    other[7] = { p = 1, t = now, h = Look(now - 90 * DAY, 5) .. ",broken," .. Look(now - 80 * DAY, 6) .. "," .. Look(now - DAY, 7) }
    other[8] = { p = 1, t = now, h = "broken," .. Look(now - 70 * DAY, 6) .. "," .. Look(now, 7) }
    other[9] = { p = 1, t = now, h = { { now - 100 * DAY, 4, 2 }, { now - 2 * DAY, 5, 3 } } }
    other[10] = { p = 1, t = now }
    other[11] = { p = 1, t = now, h = Look(now - 90 * DAY, 5) .. "," .. Look(now - 80 * DAY, 6) }
    ns.Data.Changed("prices")
    for _, days in ipairs({ 60, 30, 25, 15 }) do
        local cutoff = now - days * DAY
        local want, wantKept, wantGone = 0, {}, {}
        local saved = P.Looks
        P.Looks = looks
        for _, r in ipairs({ { P.RealmKey(), realm }, { "Other-Horde", other } }) do
            for id, e in pairs(r[2]) do
                if e.h then
                    local n, kept, gone, changed = Expected(P, e, cutoff)
                    want = want + n
                    if changed then wantKept[r[1] .. "/" .. id], wantGone[r[1] .. "/" .. id] = kept or false, gone end
                end
            end
        end
        P.Looks = saved
        calls = 0
        local n = rule.run(cutoff, false)
        check(n == want, days .. " days: counted " .. tostring(n) .. ", a full decode counts " .. want)
        if days == 60 then check(calls <= 3, "only entries with old looks decoded: " .. calls) end
        if days <= 25 then
            -- Apply on copies: kept looks and the archived text match a full decode.
            local got = {}
            local copy = {}
            for _, r in ipairs({ { P.RealmKey(), realm }, { "Other-Horde", other } }) do
                copy[r[1]] = {}
                for id, e in pairs(r[2]) do copy[r[1]][id] = e.h end
            end
            local removed = rule.run(cutoff, true, function(key, value) got[key] = value end)
            check(removed == want, "applied count")
            for key, gone in pairs(wantGone) do
                check(got[key] == gone, key .. " archived " .. tostring(got[key]) .. " want " .. tostring(gone))
            end
            for key in pairs(got) do check(wantGone[key], key .. " archived but nothing old") end
            for _, r in ipairs({ { P.RealmKey(), realm }, { "Other-Horde", other } }) do
                for id, e in pairs(r[2]) do
                    local key = r[1] .. "/" .. id
                    local want = wantKept[key]
                    if want == nil then
                        check(e.h == copy[r[1]][id], key .. " untouched")
                    else
                        check(e.h == (want or nil), key .. " kept " .. tostring(e.h) .. " want " .. tostring(want))
                    end
                end
            end
            check(rule.run(cutoff, false) == 0, "nothing old after the trim")
        end
    end
    P.Looks = looks
end

-- The AH Prices tab after a price change: the sort keys pause with the
-- background build, the item list is the list's rows (no second set of
-- thousands of rows made in the redraw), the item count is kept per prices
-- version, and an unfiltered list does not walk its rows for a count.
scenarios.eff_prices_tab_redraw = function()
    local ms = 0
    debugprofilestop = function() ms = ms + 1 return ms end
    local ns = boot(11509)
    local D, U, Pr = ns.Data, ns.Utils, ns.Prices
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    -- SortBy pauses in its key loop when asked to (a job's slice is used up).
    local list, done = {}, false
    for i = 1, 2000 do list[i] = { v = (i * 7919) % 2000 } end
    MOCK.time = MOCK.time + 10
    local frames = 0
    while D.Busy() and frames < 5000 do MOCK.Tick(0.02) frames = frames + 1 end
    D.Background("eff:sort", function() U.SortBy(list, function(x) return U.NumKey(x.v) end, true) done = true end)
    MOCK.Tick(0.02)
    check(not done, "the sort keys pause with the job")
    frames = 0
    while D.Busy() and frames < 5000 do MOCK.Tick(0.02) frames = frames + 1 end
    check(done, "the sort finished")
    for i = 2, #list do check(list[i - 1].v <= list[i].v, "sorted") end
    local now = time()
    local ids = {}
    for id in pairs(ns.ProfessionData.items) do ids[#ids + 1] = id end
    table.sort(ids)
    for i = 1, 200 do Pr.Record(ids[i], 100 + i, 10, now - i, 2) end
    D.Changed("prices")
    local n, newest = Pr.Count()
    check(n == 200 and newest == now - 1, "count " .. tostring(n))
    check(D.Peek("prices:count") ~= nil, "the count is kept per prices version")
    local M = ns.MarketUI
    M.ShowPage("prices")
    frames = 0
    while D.Busy() and frames < 5000 do MOCK.Tick(0.02) frames = frames + 1 end
    M.Refresh()
    local v = M.views.prices
    check(#v.list.all == 200, "every item listed: " .. #v.list.all)
    check(v.list.all[1].e and v.list.all[1].id, "the rows are the kept items, not a second set")
    check(v.list.all[1].time == now - 1, "newest first")
    debugprofilestop = nil
end

-- Item info (called some 20,000 times by the warm-up) and other wide game
-- reads make no table per call; the values and the count returned are the
-- same, a secret value still comes back as nil.
scenarios.eff_item_info_no_tables = function()
    local ns = boot(11509, { secrets = true })
    local S = ns.Secret
    local function Info(id)
        return "Linen Cloth", "link", 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 0, 0
    end
    GetItemInfo = Info
    if C_Item then C_Item.GetItemInfo = Info end
    local name, icon, quality, sell, bind = ns.Market.ItemInfo(2589)
    check(name == "Linen Cloth" and icon == 132889 and quality == 1 and sell == 13 and bind == 0, "the item's info")
    check(select("#", S.CallMulti(11, Info)) == 11, "exactly the values asked for")
    check(select("#", S.CallMulti(17, Info)) == 17, "seventeen asked: seventeen back")
    local a, b, c = S.CallMulti(6, function() return 1, MOCK.Secret(2), 3, 4, 5, 6 end)
    check(a == 1 and b == nil and c == 3, "a secret comes back nil")
    check(select("#", S.CallMulti(6, error)) == 0, "a failed call returns nothing")
    collectgarbage("collect")
    collectgarbage("stop")
    local before = collectgarbage("count")
    for _ = 1, 2000 do ns.Market.ItemInfo(2589) end
    local kb = collectgarbage("count") - before
    collectgarbage("restart")
    check(kb < 100, string.format("2000 item reads made %.0f KB of garbage", kb))
end

-- The login warm-up: the guild's two windows are built one per step, and a
-- page opened between the two steps builds the rest once (no second window).
scenarios.eff_warmup_guild_windows = function()
    local ms = 0
    debugprofilestop = function() ms = ms + 5 return ms end
    local made = {}
    local create = CreateFrame
    CreateFrame = function(kind, name, ...)
        if name then made[name] = (made[name] or 0) + 1 end
        return create(kind, name, ...)
    end
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.time = MOCK.time + 10
    local recruit, members = ns.FRAME .. "GuildWindow", ns.FRAME .. "MembersWindow"
    local frames = 0
    while not made[recruit] and frames < 5000 do MOCK.Tick(0.02) frames = frames + 1 end
    check(made[recruit] == 1 and not made[members], "the recruit window first, the members window in a later step")
    ns.Nav.Go("members")
    check(made[members] == 1, "opening the page builds the rest")
    frames = 0
    while ns.Data.Busy() and frames < 5000 do MOCK.Tick(0.02) frames = frames + 1 end
    check(made[recruit] == 1 and made[members] == 1, "each window made once")
    CreateFrame = create
    debugprofilestop = nil
end

-- The Auction desk and your sales read only the auction logs: a gold change
-- elsewhere (a vendor sale, loot) keeps their plans; a post or a letter that
-- closes an auction rebuilds them.
scenarios.eff_desk_auction_key = function()
    local ns = boot(11509)
    local M, Desk, D = ns.Market, ns.AuctionDesk, ns.Data
    local c = ns.Economy.Char()
    c.auctions = c.auctions or {}
    c.auctions[#c.auctions + 1] = { id = 1, t = time() - 3600, name = "Linen Cloth", count = 5, buyout = 500,
        duration = "24 hours", status = "listed", deposit = 20 }
    D.Changed("economy")
    local sales, plans = 0, 0
    local buildSales, buildOpps = M.BuildSalesIndex, Desk.BuildOpportunities
    M.BuildSalesIndex = function(...) sales = sales + 1 return buildSales(...) end
    Desk.BuildOpportunities = function(...) plans = plans + 1 return buildOpps(...) end
    M.SalesIndex()
    Desk.Opportunities()
    check(sales == 1 and plans == 1, "built once")
    -- A vendor sale: the gold log moves, the auction log does not.
    c.log[#c.log + 1] = { t = time(), kind = "vendor", amount = 125 }
    D.Changed("economy")
    M.SalesIndex()
    Desk.Opportunities()
    check(sales == 1 and plans == 1, "a vendor sale keeps the desk: " .. sales .. " / " .. plans)
    -- The auction sold (a letter closes it in place): rebuilt.
    c.auctions[#c.auctions].status, c.auctions[#c.auctions].received = "sold", 475
    D.Changed("economy")
    M.SalesIndex()
    Desk.Opportunities()
    check(sales == 2 and plans == 2, "a sold auction rebuilds: " .. sales .. " / " .. plans)
    -- A new post.
    c.auctions[#c.auctions + 1] = { id = 2, t = time(), name = "Wool Cloth", count = 1, status = "listed" }
    D.Changed("economy")
    M.SalesIndex()
    check(sales == 3, "a post rebuilds")
    M.BuildSalesIndex, Desk.BuildOpportunities = buildSales, buildOpps
end

-- A roster read of a big guild makes no table per member; joins, a member
-- gone from the roster and a shorter roster after a longer one still read right.
scenarios.eff_roster_read = function()
    MOCK.SetGuild({})
    local ns = boot(11509)
    local G = ns.Guild
    local r = {}
    for i = 1, 400 do
        r[i] = { name = "Member" .. i, rank = 3, level = 20 + i % 40, classFile = "WARRIOR", zone = "Elwynn Forest",
            online = i % 3 == 0, offline = { 0, 1, 2, 3 } }
    end
    MOCK.guild.roster = r
    check(G.ReadRoster(), "first read")
    r[5].level = 60
    G.ReadRoster()
    collectgarbage("collect")
    collectgarbage("stop")
    local before = collectgarbage("count")
    local ok, changed = G.ReadRoster()
    local kb = collectgarbage("count") - before
    collectgarbage("restart")
    check(ok and not changed, "nothing new")
    check(kb < 64, string.format("a 400-member read made %.0f KB of garbage", kb))
    local g = G.Data()
    check(g.members["Member5-Mockrealm"].level == 60 and g.members["Member6-Mockrealm"].online, "fields read")
    table.remove(r, 1)
    local ok2, changed2 = G.ReadRoster()
    check(ok2 and changed2 and g.members["Member1-Mockrealm"].missing, "a member gone from the roster is noted")
    check(g.count == 399, "count " .. tostring(g.count))
end

-- The busy tick: a plate's facts are read into one table per unit token,
-- refilled each tick (no table per plate per tick); reads outside a tick get
-- their own; the census, whose pass spans ticks, keeps the fields it writes.
scenarios.eff_tick_facts_reused = function()
    local ns = boot(11509)
    MOCK.units.nameplate1 = MOCK.Enemy({ guid = "Player-1-E1", name = "Grim", level = 30 })
    ns.BeginTickReads()
    local f1 = ns.ReadPlayerUnit("nameplate1")
    ns.EndTickReads()
    MOCK.Tick(0.25)
    MOCK.units.nameplate1 = MOCK.Enemy({ guid = "Player-1-E2", name = "Other", level = 12 })
    ns.BeginTickReads()
    local f2 = ns.ReadPlayerUnit("nameplate1")
    ns.EndTickReads()
    check(f1 and f2 and f1 == f2, "one facts table per token, refilled")
    check(f2.name == "Other" and f2.level == 12 and f2.guid == "Player-1-E2" and f2.hostile == true, "refilled with the new unit")
    local a, b = ns.ReadPlayerUnit("nameplate1"), ns.ReadPlayerUnit("nameplate1")
    check(a and b and a ~= b and a ~= f2, "reads outside a tick are their own")
    MOCK.units.nameplate2 = MOCK.Friend({ guid = "Player-1-F1", name = "Pal" })
    ns.BeginTickReads()
    local f3 = ns.ReadPlayerFacts("nameplate1")
    ns.EndTickReads()
    check(f3 == f2 and f3.skull == nil and f3.rankName == nil, "no field left from an earlier read")
end

-- Every unit's events: Safety listens to UNIT_FACTION for you only, and
-- nothing listens to every unit's casts until a probe asks for them.
scenarios.eff_unit_events = function()
    local ns = boot(11509)
    local function listeners(event)
        local all, units = 0, 0
        for _, events in pairs(MOCK.events) do
            if events[event] == true then all = all + 1 elseif type(events[event]) == "table" then units = units + 1 end
        end
        return all, units
    end
    local all, units = listeners("UNIT_FACTION")
    check(all == 0 and units >= 1, "UNIT_FACTION for the player only: " .. all .. " / " .. units)
    check(listeners("UNIT_SPELLCAST_START") == 0, "no frame takes every unit's casts before a probe")
    MOCK.units.nameplate1 = MOCK.Enemy({ guid = "Player-1-E1", name = "Grim" })
    MOCK.FireEvent("UNIT_SPELLCAST_START", "nameplate1", "Cast-1", 133)
    T.slash("probe")
    check(listeners("UNIT_SPELLCAST_START") == 1, "the probe counts casts from now on")
    MOCK.FireEvent("UNIT_SPELLCAST_START", "nameplate1", "Cast-2", 133)
    MOCK.FireEvent("UNIT_SPELLCAST_START", "target", "Cast-3", 133)
    T.slash("probe")
    local text = table.concat(TALODDB.lastProbe, "\n")
    check(text:find("since the first probe: events=1 from players=1", 1, true), "one nameplate cast counted")
    -- Your flag still redraws the indicator from the player's event.
    local ok = pcall(MOCK.FireEvent, "UNIT_FACTION", "player")
    check(ok, "player faction event")
end

-- Functions nothing called are gone (no caller by name or by a built string).
scenarios.eff_dead_functions = function()
    local ns = boot(11509)
    for _, path in ipairs({ { "Journal", "ListMembers" }, { "Journal", "ByZone" }, { "Guild", "Candidate" },
        { "Guild", "HandsFreeStep" }, { "Nav", "RefreshMenu" }, { "Nav", "Palette" },
        { "PriceChart", "TooltipFrame" }, { "Prices", "LastQuery" } }) do
        check(ns[path[1]] and ns[path[1]][path[2]] == nil, path[1] .. "." .. path[2] .. " is gone")
    end
    check(ns.ItemExists == nil, "ns.ItemExists is gone")
end

-- Helpers that were copied between files are one function each.
scenarios.eff_shared_helpers = function()
    local ns = boot(11509)
    local M, P = ns.MarketUI, ns.ProfessionsUI
    check(M.Pct and M.Pct == P.Pct and M.ShowOnAH == P.ShowOnAH, "Pct and ShowOnAH: one copy")
    check(P.Pct(0.125):find("+13%", 1, true) and P.Pct(-0.125):find("-13%", 1, true), "half away from zero both ways")
    check(P.Supply(5, 2) == "2 auctions, 5 units" and P.Supply() == "supply ?", "supply text")
    check(ns.Guild.ShowCheck and ns.GuildUI.ShowCheck == ns.Guild.ShowCheck, "the invite check: one copy")
    check(type(ns.Utils.ItemLevel) == "function" and ns.Utils.ItemLevel(nil) == nil, "item level in Utils")
    check(type(ns.Style.PaintToggle) == "function", "the toggle paint in Style")
end

-- Auditor (efficiency-1 leftover): looks out of time order (the clock set
-- back) behind a recent first look are still counted and trimmed, and a look
-- recorded after the clock went back is filed in time order.
scenarios.eff_price_history_out_of_order = function()
    local ns = boot(11509)
    TALODDB.auctionPrices = true
    local P, rule = ns.Prices, ns.Cleanup.rules.priceHistory
    local realm = {}
    TALODDB.prices[P.RealmKey()] = realm
    local now = MOCK.now
    local function Look(t, p) return t .. ":" .. p .. ":5:1:1:" end
    realm[1] = { p = 100, t = now, n = 5, h = Look(now - DAY, 10) .. "," .. Look(now - 90 * DAY, 11) }
    ns.Data.Changed("prices")
    check(rule.run(now - 60 * DAY, false) == 1, "the old look behind a recent one is counted: " .. rule.run(now - 60 * DAY, false))
    rule.run(now - 60 * DAY, true)
    local looks = P.Looks(realm[1])
    check(#looks == 1 and looks[1].p == 10, "and trimmed: " .. #looks)
    -- Recording while the clock goes back: the history stays in time order.
    realm[2] = nil
    P.Record(2, 50, 5, now, 1, "Thing")
    P.Record(2, 60, 5, now + 2 * 3600, 1, "Thing")
    P.Record(2, 70, 5, now - 5 * DAY, 1, "Thing")
    P.Record(2, 80, 5, now + 3 * 3600, 1, "Thing")
    local h = P.Looks(realm[2])
    local ordered = true
    for i = 2, #h do if h[i].t < h[i - 1].t then ordered = false end end
    check(#h == 3 and ordered, "history in time order: " .. #h .. " " .. tostring(ordered))
end

-- Auditor (efficiency-4 leftover): the Prices list is kept for 5 minutes,
-- but a row drawn more than a minute after it was formatted shows a fresh
-- age (and late item names, tags) without the list being rebuilt.
scenarios.eff_prices_row_age_fresh = function()
    local ns = boot(11509)
    TALODDB.auctionPrices = true
    ns.Prices.Record(2589, 30, 20, time(), 1, "Linen Cloth")
    ns.MarketUI.Show("prices")
    MOCK.Tick(1)
    local v = ns.MarketUI.views.prices
    check(v and v.list, "the Prices list")
    local row
    for _, it in ipairs(v.list.all or {}) do if it.id == 2589 then row = it end end
    check(row, "the item's row")
    ns.Style.ReadyRow(row)
    local first = row.cols and row.cols[1]
    MOCK.now = MOCK.now + 180
    MOCK.Tick(61)
    ns.Style.ReadyRow(row)
    check(row.cols[1] ~= first and tostring(row.cols[1]):find("3 min", 1, true), "fresh age: " .. tostring(first) .. " -> " .. tostring(row.cols[1]))
end

-- Review 0.34.1 F4: a history that goes back in time and then has a look
-- whose time cannot be read is left as it is (no error), and the ordering
-- job still finishes: the other out-of-order history is put in order.
scenarios.eff_price_history_unreadable_time = function()
    local ns = boot(11509)
    local P = ns.Prices
    local realm = {}
    TALODDB.prices[P.RealmKey()] = realm
    local bad = "200:10:5:1:1:,100:11:5:1:1:,:5:5:1:1:"
    realm[1] = { p = 10, t = MOCK.now, n = 5, h = bad }
    realm[2] = { p = 10, t = MOCK.now, n = 5, h = "300:10:5:1:1:,100:11:5:1:1:" }
    local ok, err = pcall(P.OrderHistories)
    check(ok, "no error: " .. tostring(err))
    check(realm[1].h == bad, "the unreadable history left as it is: " .. tostring(realm[1].h))
    check(realm[2].h == "100:11:5:1:1:,300:10:5:1:1:", "the other one ordered: " .. tostring(realm[2].h))
end
