-- Economy plan step 6 (docs PLAN "Economy plan", SUG-002 candidate C,
-- "Where did my gold go?"): a source on Gold › Overview opens the items
-- behind it; the rows add up to the source's total; an item opens its
-- prices, or its lines.
local scenarios, T = ...
local check, boot = T.check, T.boot

local LINEN = 2589

-- Step 6, Gold drill-down (SUG-002 candidate C, "Where did my gold go?"):
-- a source on Gold › Overview opens the items behind it; the rows add up
-- to the source's total; an item opens its prices, or its lines.
scenarios.econ6_gold_drill = function()
    local ns = boot(16001)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(2.2)
    local E = ns.Economy
    local LINK = "|cffffffff|Hitem:" .. LINEN .. "::|h[Linen Cloth]|h|r"
    local OTHER = "|cffffffff|Hitem:4306::|h[Silk Cloth]|h|r"
    local now = time()
    local entries = {
        { e = { t = now - 60, kind = "vendor", amount = 40, lost = { { LINK, 4 } } } },
        { e = { t = now - 50, kind = "vendor", amount = 25, lost = { { LINK, 2 } } } },
        { e = { t = now - 40, kind = "vendor", amount = 90, lost = { { LINK, 1 }, { OTHER, 3 } } } },
        { e = { t = now - 30, kind = "vendor", amount = -15 } },
    }
    local b = E.Behind(entries)
    check(b.total == 140, "the kind's total: " .. b.total)
    local linen = b.items[1]
    check(linen and linen.id == LINEN and linen.gaveN == 7 and linen.lines == 2 and linen.money == 65 and linen.shared == 1,
        "Linen: gave 7, alone on 2 lines worth 65, shared on 1")
    check(b.several.n == 1 and b.several.money == 90 and b.none.n == 1 and b.none.money == -15, "several and none apart")
    local sum = b.several.money + b.none.money
    for _, x in ipairs(b.items) do sum = sum + x.money end
    check(sum == b.total, "the rows add up to the total: " .. sum)
    -- Sold auctions name their items (the sale letters do not).
    local sold = { { a = { name = LINK, count = 20, received = 600 } }, { a = { name = LINK, count = 5 } } }
    local b2 = E.Behind({ { e = { t = now, kind = "auction", amount = 600 } } }, sold)
    check(b2.items[1].soldN == 25 and b2.items[1].received == 600 and b2.items[1].receivedUnknown == 1, "sold by auction, one payment unread")
    -- On the page: the source row opens the items, an item opens its prices.
    local c = E.Char()
    c.log = c.log or {}
    for _, x in ipairs(entries) do c.log[#c.log + 1] = x.e end
    ns.Data.Changed("economy")
    ns.Prices.Record(LINEN, 10, 20, now - 3600, 4, "Linen Cloth")
    local UI = ns.EconomyUI
    UI.ShowPage("overview")
    local v = UI.views.overview
    local src
    -- The day totals give the source rows: one vendor day.
    local today = date("%Y-%m-%d")
    c.days = c.days or {}
    c.days[today] = c.days[today] or { inc = 0, exp = 0, by = {} }
    c.days[today].by.vendor = 140
    ns.Data.Changed("economy")
    UI.Refresh()
    for _, row in ipairs(v.sources.all or v.sources.items or {}) do if row.kind == "vendor" then src = row end end
    check(src, "Vendor is a source row with its kind")
    if not src then return end
    v.OnSource(src)
    for _ = 1, 200 do MOCK.Tick(0.016) end
    UI.Refresh()
    local items = v.sources.all or v.sources.items or {}
    local row
    for _, r in ipairs(items) do if r.drillItem and r.drillItem.id == LINEN then row = r end end
    check(v.side.title:GetText():find("Behind Vendor", 1, true), "the card says what it shows: " .. tostring(v.side.title:GetText()))
    check(row, "Linen Cloth is behind Vendor")
    if not row then return end
    -- Design E36-2/E36-3: counts read as counts, the hover's money as text.
    local plain = function(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local shown = UI.DrillRow(row.drillItem)
    check(plain(shown.text):find("gave x7", 1, true) and not plain(shown.text):find("-7", 1, true), "count as gave x7: " .. plain(shown.text))
    ns.WithCoins(shown.tooltip, UIParent)
    local tip = {}
    for i = 1, GameTooltip:NumLines() do local l = _G["GameTooltipTextLeft" .. i] tip[i] = plain(l and l:GetText()) end
    tip = table.concat(tip, " | ")
    check(tip:find("2 lines with only this item: +65c", 1, true) and not tip:find("|T", 1, true), "hover money as text: " .. tip)
    local opened
    local real = ns.MarketUI.OpenPrices
    ns.MarketUI.OpenPrices = function(id) opened = id end
    v.OnSource(row)
    ns.MarketUI.OpenPrices = real
    check(opened == LINEN, "its prices open")
    local back
    for _, r in ipairs(items) do if r.back then back = r end end
    v.OnSource(back)
    check(v.side.title:GetText() == "Where it came from", "back to every source")
end
