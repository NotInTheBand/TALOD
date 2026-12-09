-- Economy 1b (mockups economy-1-brief, PLAN "Economy plan" Q-A): the profit
-- price rule. Buying walks a fresh ladder (under 24 h, not replaced by a newer
-- look), "at most" on a partial one, else the usual price ("about", only while
-- its newest look is at most 14 days old), else Auctionator from today or
-- yesterday ("about"), else ?; the Wowhead average is never a price. A crafted
-- item counts at the lower of usual and the q-th unit on other sellers' ladder
-- (thin cheap tiers skipped); bag materials at what they would sell for. The
-- totals carry a mark (about / at least / at most) and a colour only when the
-- sign is certain.
local scenarios, T = ...
local check, boot = T.check, T.boot

local DAY = 86400

local function start(classic)
    MOCK.skillLines = { { "Professions", true, true }, { "Tailoring", false, nil, 60, 0, 0, 75 } }
    function GetItemInfo(id)
        if id == 2589 then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
        if id == 2996 then return "Bolt of Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132890, 40, 7, 5, 0 end
    end
    local ns = boot(11509, { db = { classicLook = classic or nil } })
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    return ns
end

-- Looks of an item `ago` seconds back each (oldest first): { ago, price, units }.
local function looks(ns, id, name, list)
    for _, l in ipairs(list) do ns.Prices.Record(id, l[2], l[3] or 20, time() - l[1], 4, name) end
end

local function ladder(ns, id, ago, rows, partial)
    return ns.Prices.RecordLadder(id, rows, partial, time() - ago, false)
end

-- #5: the Wowhead average (Linen Cloth has one in the built-in list) never prices anything.
scenarios.econ1b_wowhead_never_a_price = function()
    local ns = start()
    local P = ns.Professions
    local p, src = P.ItemPrice(2589)
    check(src == "unknown", "Linen never seen: no price, not the Wowhead average: " .. tostring(src) .. " " .. tostring(p))
    local c, info = P.BuyCost(2589, 10)
    check(c == nil and info.src == "unknown" and info.short == 10, "buying 10 never-seen Linen: ? for all 10: "
        .. tostring(c) .. " " .. tostring(info.src) .. " short " .. tostring(info.short))
    check(not P.PriceText(2589):find("Wowhead", 1, true), "no Wowhead words: " .. P.PriceText(2589))
end

-- A ladder over 24 h old is not today's market: the usual price stands in, marked about.
scenarios.econ1b_buy_old_ladder_is_usual = function()
    local ns = start()
    looks(ns, 2589, "Linen Cloth", { { 3 * DAY, 30 }, { 2 * DAY, 30 } })
    ladder(ns, 2589, 2 * DAY, { { 25, 50, "Seller" } })
    local c, info = ns.Professions.BuyCost(2589, 10)
    check(c == 300 and info.src == "usual" and info.mark == "about", "2-day-old ladder: usual 30c x 10, about: "
        .. tostring(c) .. " " .. tostring(info.src) .. " " .. tostring(info.mark))
    -- A fresh whole ladder is walked, exact.
    looks(ns, 2589, "Linen Cloth", { { 60, 25 } })
    ladder(ns, 2589, 60, { { 25, 4, "Seller" }, { 40, 20, "Other" } })
    c, info = ns.Professions.BuyCost(2589, 10)
    check(c == 4 * 25 + 6 * 40 and info.src == "ladder" and info.mark == "exact", "fresh whole ladder walked, exact: "
        .. tostring(c) .. " " .. tostring(info.src) .. " " .. tostring(info.mark))
    -- Units past a whole ladder's end have no price.
    c, info = ns.Professions.BuyCost(2589, 30)
    check(c == nil and info.short == 6, "past the ladder's end: ? for 6 units: " .. tostring(c) .. " short " .. tostring(info.short))
end

-- A fresh partial ladder that covers the units: at most.
scenarios.econ1b_buy_partial_at_most = function()
    local ns = start()
    looks(ns, 2589, "Linen Cloth", { { 60, 30 } })
    ladder(ns, 2589, 60, { { 30, 20, "Seller" } }, true)
    local c, info = ns.Professions.BuyCost(2589, 10)
    check(c == 300 and info.mark == "atMost", "partial ladder: at most 300: " .. tostring(c) .. " " .. tostring(info.mark))
    check(ns.Market.BasisText(info):find("first listings only", 1, true), "basis says first listings only: "
        .. ns.Market.BasisText(info))
end

-- A usual whose newest look is over 14 days old is never a price.
scenarios.econ1b_usual_too_old = function()
    local ns = start()
    looks(ns, 2589, "Linen Cloth", { { 21 * DAY, 30 }, { 20 * DAY, 32 } })
    local c, info = ns.Professions.BuyCost(2589, 10)
    check(c == nil and info.src == "unknown", "looks 20 days old: ? (" .. tostring(c) .. " " .. tostring(info.src) .. ")")
    local why = ns.Market.BasisText(info)
    check(why:find("older than 14 days", 1, true), "the reason names the age: " .. why)
    check(ns.Market.SellPrice(2589, 1) == nil, "and it is no sale price either")
end

-- Auctionator: the last fallback, only from today or yesterday, about.
scenarios.econ1b_auctionator_recent_only = function()
    local ns = start()
    local age = 1
    Auctionator = { API = { v1 = {
        GetAuctionPriceByItemID = function(_, id) return id == 2589 and 90 or nil end,
        GetAuctionAgeByItemID = function() return age end,
    } } }
    local c, info = ns.Professions.BuyCost(2589, 4)
    check(c == 360 and info.src == "auctionator" and info.mark == "about", "Auctionator yesterday: about 360: "
        .. tostring(c) .. " " .. tostring(info.src) .. " " .. tostring(info.mark))
    check(ns.Market.BasisText(info) == "Auctionator, yesterday", "words: " .. ns.Market.BasisText(info))
    age = 3
    c, info = ns.Professions.BuyCost(2589, 4)
    check(c == nil and info.src == "unknown", "Auctionator 3 days old: ? (" .. tostring(c) .. " " .. tostring(info.src) .. ")")
    Auctionator = nil
end

-- The crafted item: the lower of usual and now at depth; a thin cheap tier skipped.
scenarios.econ1b_sell_at_depth = function()
    local ns = start()
    local M = ns.Market
    looks(ns, 2996, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 }, { 60, 100 } })
    ladder(ns, 2996, 60, { { 100, 1, "Bait" }, { 250, 2, "A" }, { 280, 10, "B" } })
    local sp = M.SellPrice(2996, 1)
    check(sp and sp.p == 250 and sp.kind == "depth" and sp.mark == "exact" and sp.skipped,
        "1st unit: the thin 100c bait skipped, 250 exact: " .. tostring(sp and sp.p) .. " " .. tostring(sp and sp.kind))
    sp = M.SellPrice(2996, 3)
    check(sp and sp.p == 280, "3rd unit: 280: " .. tostring(sp and sp.p))
    check(M.BasisText(sp):find("^3rd cheapest listing, your search %d%d:%d%d$"), "words: " .. M.BasisText(sp))
    -- Depth above the usual: the usual, about.
    ladder(ns, 2996, 60, { { 400, 10, "A" } })
    sp = M.SellPrice(2996, 1)
    check(sp and sp.p == 300 and sp.kind == "usual" and sp.mark == "about", "depth 400 over usual 300: usual, about: "
        .. tostring(sp and sp.p) .. " " .. tostring(sp and sp.kind))
    check(M.BasisText(sp) == "usual over 14 days", "words: " .. M.BasisText(sp))
    -- A partial ladder may lower it, never raise it.
    ladder(ns, 2996, 60, { { 260, 5, "A" } }, true)
    sp = M.SellPrice(2996, 1)
    check(sp and sp.p == 260 and sp.mark == "atMost", "partial 260 under usual: at most 260: " .. tostring(sp and sp.p)
        .. " " .. tostring(sp and sp.mark))
end

scenarios.econ1b_total_marks = function()
    local ns = start()
    local TM, Sure = ns.Market.TotalMark, ns.Market.SignSure
    check(TM("exact", "exact") == "exact", "exact + exact")
    check(TM("about", "exact") == "about" and TM("exact", "about") == "about", "any about: about")
    check(TM("exact", "atMost") == "atLeast", "cost at most, sale exact: at least")
    check(TM("atMost", "exact") == "atMost", "sale at most, cost exact: at most")
    check(TM("atMost", "atMost") == "about", "both at most: about")
    check(TM("unknown", "exact") == "unknown" and TM("exact", nil) == "unknown", "any ?: ?")
    check(Sure(5, "exact") and Sure(5, "atLeast") and not Sure(-5, "atLeast"), "at least: sure above 0 only")
    check(Sure(-5, "atMost") and not Sure(5, "atMost") and not Sure(5, "about"), "at most: sure below 0; about never")
    check(ns.Market.Ordinal(1) == "1st" and ns.Market.Ordinal(2) == "2nd" and ns.Market.Ordinal(3) == "3rd"
        and ns.Market.Ordinal(11) == "11th" and ns.Market.Ordinal(12) == "12th" and ns.Market.Ordinal(21) == "21st"
        and ns.Market.Ordinal(112) == "112th", "English ordinals")
end

-- From your bags: the materials count at what they would sell for (usual, after the cut).
scenarios.econ1b_bags_count_at_sale = function()
    local ns = start()
    looks(ns, 2589, "Linen Cloth", { { 3 * DAY, 30 }, { 2 * DAY, 30 }, { DAY, 30 } })
    looks(ns, 2996, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 } })
    local r
    for _, x in ipairs(ns.Professions.Recipes("Tailoring")) do if x.creates == 2996 then r = x break end end
    local profit, mark = ns.Market.BatchProfit(r, 1)
    -- Bolt: usual 300 after the 5% cut = 285; 2 Linen at usual 30 after the cut = 57.
    check(profit == 228 and mark == "about", "one bolt from your bags: about +228 (" .. tostring(profit) .. " " .. tostring(mark) .. ")")
end

-- The Profit cells: a mark in front, colour only when the sign is certain.
local function cells(classic)
    local ns = start(classic)
    local look = classic and "classic" or "ledger"
    looks(ns, 2589, "Linen Cloth", { { 3 * DAY, 30 }, { 2 * DAY, 30 }, { DAY, 30 } })
    looks(ns, 2996, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 } })
    local P = ns.ProfessionsUI
    P.ShowPage("profit")
    local pr
    for _, item in ipairs(P.views.profit.list.all) do if item.pr and item.pr.r.creates == 2996 then pr = item.pr break end end
    check(pr and pr.priced and pr.mark == "about", look .. ": bolt profit is about (usual prices): " .. tostring(pr and pr.mark))
    if not pr then return end
    P.profit.cols = "profit"
    local cols = P.ProfitRow(pr).cols
    check(cols[2]:find("~", 1, true) and not cols[2]:find(ns.Style.HEX.good, 1, true), look .. ": about profit: ~, no green: " .. cols[2])
    check(cols[1]:find("~", 1, true), look .. ": about materials: ~: " .. cols[1])
    local exact = {}
    for k, v in pairs(pr) do exact[k] = v end
    exact.mark, exact.costMark = "exact", "exact"
    cols = P.ProfitRow(exact).cols
    check(cols[2]:find(ns.Style.HEX.good, 1, true) and not cols[2]:find("~", 1, true), look .. ": exact profit keeps its green: " .. cols[2])
    -- The detail names the basis and always shows the cut.
    local text = {}
    for _, row in ipairs(P.ProfitDetailRows(pr)) do text[#text + 1] = (row.label or "") .. " " .. (row.text or "") end
    text = table.concat(text, "\n")
    check(text:find("usual over 14 days", 1, true), look .. ": detail names the usual basis")
    check(text:find("5% Auction House cut", 1, true), look .. ": the cut line")
    check(not text:find("Wowhead", 1, true), look .. ": no Wowhead")
    -- The detail card's subtitle carries the mark too, never a plain green profit.
    P.profit.sel = pr.r
    P.Refresh()
    local sub = P.views.profit.right.sub:GetText() or ""
    check(sub:find("about", 1, true) and not sub:find(ns.Style.HEX.good, 1, true), look .. ": subtitle marked: " .. sub)
    check(not (P.views.profit:Footer()):find("Wowhead", 1, true), look .. ": footer without Wowhead")
end
scenarios.econ1b_profit_cells_ledger = function() cells(false) end
scenarios.econ1b_profit_cells_classic = function() cells(true) end

-- Design's sign-off fixes (design-econ1b-signoff.md): a space between a mark and
-- a signed number, ? instead of ">=0c" when no material price is known, the
-- tooltip heading "Profit is about, because:", ">= at least" in the footer, and
-- "cheapest listing" (not "cheapest 1 listed") when buying one unit.
local function plain(s) return (s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end
local function designFixes(classic)
    local ns = start(classic)
    local look = classic and "classic" or "ledger"
    looks(ns, 2589, "Linen Cloth", { { 3 * DAY, 30 }, { 2 * DAY, 30 }, { DAY, 30 } })
    looks(ns, 2996, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 } })
    local P = ns.ProfessionsUI
    P.ShowPage("profit")
    P.profit.cols = "profit"
    local pr
    for _, item in ipairs(P.views.profit.list.all) do if item.pr and item.pr.r.creates == 2996 then pr = item.pr break end end
    check(pr and pr.mark == "about", look .. ": bolt profit is about")
    if not pr then return end
    local row = P.ProfitRow(pr)
    local cols = row.cols
    check(plain(cols[2]):find("^~ [%+%-]"), look .. ": profit cell '~ +...': " .. plain(cols[2]))
    check(plain(cols[3]):find("^~ [%+%-]"), look .. ": margin cell '~ +...%': " .. plain(cols[3]))
    check(plain(cols[1]):find("^~%d"), look .. ": an unsigned cost stays tight: " .. plain(cols[1]))
    local neg = {}
    for k, v in pairs(pr) do neg[k] = v end
    neg.mark, neg.profit, neg.margin = "atLeast", -87, -0.87
    cols = P.ProfitRow(neg).cols
    check(plain(cols[2]):find("^>= %-"), look .. ": '>= -87c': " .. plain(cols[2]))
    check(plain(cols[3]):find("^>= %-87%%"), look .. ": '>= -87%': " .. plain(cols[3]))
    -- No material price known at all: ?, like Margin and Profit beside it.
    local none = {}
    for k, v in pairs(pr) do none[k] = v end
    none.unknown, none.cost, none.priced, none.profit, none.margin = true, 0, false, nil, nil
    cols = P.ProfitRow(none).cols
    check(plain(cols[1]) == "?", look .. ": no price known: ?, not '>=0c': " .. plain(cols[1]))
    -- The tooltip heading over the reasons.
    local got
    local real = ns.Tooltip.Text
    ns.Tooltip.Text = function(_, lines) got = lines end
    row.tooltip(UIParent)
    ns.Tooltip.Text = real
    local joined = plain(table.concat(got or {}, "\n"))
    check(joined:find("Profit is about, because:", 1, true) and not joined:find("about this", 1, true),
        look .. ": tooltip heading: " .. joined)
    local foot = P.views.profit:Footer()
    check(foot:find(">= at least", 1, true), look .. ": footer legend has '>= at least': " .. foot)
    -- One unit bought off a fresh list: "cheapest listing", never "cheapest 1 listed".
    local words = ns.Market.BasisText({ src = "ladder", n = 1, t = time() - 60, id = 2589 })
    check(words:find("^cheapest listing, ") and not words:find("1 listed", 1, true), look .. ": one unit: " .. words)
end
scenarios.econ1b_design_fixes_ledger = function() designFixes(false) end
scenarios.econ1b_design_fixes_classic = function() designFixes(true) end

-- Review R2-1: a profit whose mark is unknown never reads "Profit is , because:";
-- an exact one has no reasons tooltip at all.
scenarios.econ1b_unknown_profit_tooltip = function()
    local ns = start()
    looks(ns, 2589, "Linen Cloth", { { 3 * DAY, 30 }, { 2 * DAY, 30 }, { DAY, 30 } })
    looks(ns, 2996, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 } })
    local P = ns.ProfessionsUI
    P.ShowPage("profit")
    P.profit.cols = "profit"
    local pr
    for _, item in ipairs(P.views.profit.list.all) do if item.pr and item.pr.r.creates == 2996 then pr = item.pr break end end
    check(pr, "bolt row")
    if not pr then return end
    local u = {}
    for k, v in pairs(pr) do u[k] = v end
    u.mark, u.why = "unknown", { "Linen Cloth: ? (older than 14 days)" }
    local got
    local real = ns.Tooltip.Text
    ns.Tooltip.Text = function(_, lines) got = table.concat(lines, "\n") end
    for _, row in ipairs(P.ProfitDetailRows(u)) do
        if row.label == "Profit" and row.tooltip then row.tooltip(UIParent) end
    end
    local detail = got or ""
    got = nil
    P.ProfitRow(u).tooltip(UIParent)
    local rowTip = got or ""
    local e = {}
    for k, v in pairs(pr) do e[k] = v end
    e.mark, e.why = "exact", { "Linen Cloth: cheapest listing" }
    local exactTip
    for _, row in ipairs(P.ProfitDetailRows(e)) do if row.label == "Profit" then exactTip = row.tooltip end end
    ns.Tooltip.Text = real
    check(not detail:find("Profit is ,", 1, true) and detail:find("Profit unknown, because:", 1, true), "detail tooltip: " .. detail)
    check(not rowTip:find("Profit is ,", 1, true) and rowTip:find("Profit unknown, because:", 1, true), "row tooltip: " .. rowTip)
    check(exactTip == nil, "an exact profit has no reasons tooltip")
end
