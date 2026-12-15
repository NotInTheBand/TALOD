-- Economy plan step 3 (docs PLAN "Economy plan", board EconWorkflow states 3 to 6):
-- "Worth making?". Professions › Profit › In my bags compares making a recipe
-- and selling it against selling its materials as they are, both after the
-- cut by the profit rule; a "Sure?" tag says how good the prices are; the
-- detail is a receipt of the two sums with each price's source; Craft N is one
-- game command for what your bags make. The craft tracker's "Sell it" opens
-- AH › Sell with the product picked, a way back, and "Why this price?".
local scenarios, T = ...
local check, boot = T.check, T.boot

local DAY = 86400
local LINEN, BOLT = 2589, 2996

local function start(opts)
    opts = opts or {}
    MOCK.skillLines = { { "Professions", true, true }, { "Tailoring", false, nil, 60, 0, 0, 75 } }
    function GetItemInfo(id)
        if id == LINEN then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
        if id == BOLT then return "Bolt of Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132890, opts.boltVendor or 40, 7, 5, 0 end
    end
    local ns = boot(11509, { db = { classicLook = opts.classic or nil } })
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    -- 30 Linen Cloth in the bags: 15 bolts.
    MOCK.bags[0][1] = MOCK.ItemLink(LINEN, "Linen Cloth")
    MOCK.bagCounts["0:1"] = opts.linen or 30
    MOCK.FireEvent("BAG_UPDATE_DELAYED")
    return ns
end

local function looks(ns, id, name, list)
    for _, l in ipairs(list) do ns.Prices.Record(id, l[2], l[3] or 20, time() - l[1], 4, name) end
end

local function boltRecipe(ns)
    for _, x in ipairs(ns.Professions.Recipes("Tailoring")) do if x.creates == BOLT then return x end end
end

local function plain(s) return (tostring(s or "")):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end

local function receiptText(rows)
    local out = {}
    for _, row in ipairs(rows) do
        local cols = {}
        for _, c in ipairs(row.cols or {}) do cols[#cols + 1] = type(c) == "table" and tostring(c.tag) or plain(c) end
        out[#out + 1] = plain((row.label or "") .. " " .. (row.text or "")) .. " | " .. table.concat(cols, " ")
    end
    return table.concat(out, "\n")
end

local function bagsPage(ns)
    local P = ns.ProfessionsUI
    P.profit.bags, P.profit.sel = true, nil
    P.ShowPage("profit")
    P.Refresh()
    local pr
    for _, item in ipairs(P.views.profit.list.all) do if item.pr and item.pr.r.creates == BOLT then pr = item.pr break end end
    return P, pr
end

-- The two sums by the profit rule, after the cut, rounded once per side.
scenarios.econ3_worth_making_sums = function()
    local ns = start()
    looks(ns, LINEN, "Linen Cloth", { { 3 * DAY, 30 }, { 2 * DAY, 30 }, { DAY, 30 } })
    looks(ns, BOLT, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 } })
    local r = boltRecipe(ns)
    local w = ns.Market.WorthMaking(r, 15)
    -- 2 Linen at usual 30 = 60, the 5% cut 3, you'd get 57; the bolt 300, cut 15, 285.
    check(w.matGross == 60 and w.matCut == 3 and w.matGet == 57 and w.matMark == "about",
        "materials side: 60 - 3 = 57, about: " .. tostring(w.matGross) .. " " .. tostring(w.matCut) .. " " .. tostring(w.matGet) .. " " .. tostring(w.matMark))
    check(w.sale.each == 300 and w.sale.cut == 15 and w.sale.get == 285 and w.sale.mark == "about",
        "product side: 300 - 15 = 285: " .. tostring(w.sale.each) .. " " .. tostring(w.sale.cut) .. " " .. tostring(w.sale.get))
    check(w.diff == 228 and w.mark == "about", "making pays more by about 228: " .. tostring(w.diff) .. " " .. tostring(w.mark))
    -- x 15: 15 bolts (20 listed) at 285, against 30 Linen at 28.5.
    check(w.batch == 15 * 285 - 855 and w.batchMark == "about", "x 15 from your bags: " .. tostring(w.batch))
    check(w.batchSplit and w.batchSplit.atAH == 15 and w.batchSplit.atVendor == 0, "x 15: all 15 within the 20 listed")
    check(w.sure == "about" and w.sureTone == "plain", "Sure?: about (usual prices): " .. tostring(w.sure))
    -- Old looks: the tag says so.
    local ns2 = start()
    looks(ns2, LINEN, "Linen Cloth", { { 12 * DAY, 30 }, { 11 * DAY, 30 }, { 10 * DAY, 30 } })
    looks(ns2, BOLT, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 } })
    w = ns2.Market.WorthMaking(boltRecipe(ns2), 15)
    check(w.sure == "old price" and w.sureTone == "threshold" and w.diff == 228, "a 10-day-old price still sums, tagged old price: "
        .. tostring(w.sure) .. " " .. tostring(w.diff))
end

-- Profit › In my bags: Sure? / Vs selling / Make, sorted by the result.
local function bagsList(classic)
    local ns = start({ classic = classic })
    local look = classic and "classic" or "ledger"
    looks(ns, LINEN, "Linen Cloth", { { 3 * DAY, 30 }, { 2 * DAY, 30 }, { DAY, 30 } })
    looks(ns, BOLT, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 } })
    local P, pr = bagsPage(ns)
    check(pr and pr.worth, look .. ": the bolt row carries its result")
    if not pr then return end
    local cols = P.ProfitRow(pr).cols
    check(type(cols[1]) == "table" and cols[1].tag == "about", look .. ": Sure? tag: " .. tostring(type(cols[1]) == "table" and cols[1].tag))
    check(plain(cols[2]):find("^~ %+2s 28c") and not cols[2]:find(ns.Style.HEX.good, 1, true), look .. ": Vs selling about +2s 28c, not green: " .. plain(cols[2]))
    check(plain(cols[3]) == "15", look .. ": make 15: " .. plain(cols[3]))
    local head
    for _, item in ipairs(P.views.profit.list.all) do if item.header and item.cols then head = item break end end
    check(head and head.cols[1] == "Sure?" and head.cols[2] == "Vs selling", look .. ": the column titles")
    -- The receipt.
    local v = P.views.profit
    check(plain(v.right.title:GetText()):find("^Worth making%?"), look .. ": title: " .. plain(v.right.title:GetText()))
    check(plain(v.right.sub:GetText()):find("^about %+2s 28c a craft$"), look .. ": subtitle: " .. plain(v.right.sub:GetText()))
    local text = receiptText(P.ReceiptRows(pr))
    for _, want in ipairs({ "Sell the materials", "2 x Linen Cloth  at about 30c | 60c", "usual over 14 days  ·  3 looks, last",
        "The 5% Auction House cut | -3c", "You'd get | ~57c", "Or make and sell 1 Bolt of Linen Cloth", "1 x Bolt of Linen Cloth  at about 3s",
        "-15c", "You'd get | ~2s 85c", "Making pays more by", "2s 85c - 57c | ~ +2s 28c", "if it sells (deposit not counted)",
        "x 15 from your bags", "Will it sell?" }) do
        check(text:find(want, 1, true), look .. ": receipt has '" .. want .. "'\n" .. text)
    end
    check(not text:find("Wowhead", 1, true) and not text:find("guaranteed", 1, true), look .. ": no Wowhead, no promises")
    check(not text:find("listed at your last look", 1, true), look .. ": all 15 within the market: no vendor line")
    -- More than the market listed (Design E36-1): the receipt names the
    -- vendor part, so a batch below crafts x one craft reads as it is.
    local saved, savedN = pr.worth, pr.canMake
    pr.worth, pr.canMake = ns.Market.WorthMaking(pr.r, 25), 25
    local sp = pr.worth.batchSplit
    check(sp and sp.atAH == 20 and sp.atVendor == 5 and sp.units == 25, look .. ": x 25 against 20 listed: 20 at the AH, 5 to a vendor")
    local big = receiptText(P.ReceiptRows(pr))
    check(big:find("Only 20 listed at your last look:", 1, true) and big:find("20 at about 2s 85c each, after the cut", 1, true)
        and big:find("5 at a vendor's", 1, true), look .. ": the vendor part is named\n" .. big)
    pr.worth, pr.canMake = saved, savedN
    -- Buttons: Craft 15 (send), Search off while the Auction House is shut.
    check(v.bar:IsShown() and plain(v.craftBtn.label:GetText()) == "Craft 15", look .. ": Craft 15")
    check(v.craftBtn.kind == "send" and v.searchBtn.kind == "send" and v.trackBtn.kind ~= "send", look .. ": send kinds")
    check(not v.searchBtn.enabled, look .. ": Search is off with the AH shut")
    -- Off the chip: the old detail and no bar.
    P.profit.bags = false
    P.Refresh()
    check(not v.bar:IsShown() and not plain(v.right.title:GetText()):find("Worth making", 1, true), look .. ": the chip off: Profit as before")
end
scenarios.econ3_bags_list_ledger = function() bagsList(false) end
scenarios.econ3_bags_list_classic = function() bagsList(true) end

-- One missing price: every sum it feeds is ?, with the sentence naming it,
-- and Search looks that item up.
scenarios.econ3_unknown_names_the_price = function()
    local ns = start({ boltVendor = 0 })
    -- No vendor price either (the built-in list's too): nothing can stand in.
    local d = ns.ProfessionData.items[BOLT]
    if d then d.sell = nil end
    looks(ns, LINEN, "Linen Cloth", { { 3 * DAY, 30 }, { 2 * DAY, 30 }, { DAY, 30 } })
    local w = ns.Market.WorthMaking(boltRecipe(ns), 15)
    check(w.diff == nil and w.mark == "unknown" and w.missing and w.missing.id == BOLT, "the bolt never seen: ?")
    check(w.sure == "not seen" and w.sureTone == "unknown", "Sure?: not seen: " .. tostring(w.sure))
    local P, pr = bagsPage(ns)
    check(pr, "the bolt row is listed")
    if not pr then return end
    check(type(P.ProfitRow(pr).cols[1]) == "table" and P.ProfitRow(pr).cols[1].tone == "unknown", "Sure? in the unknown tone")
    local text = receiptText(P.ReceiptRows(pr))
    check(text:find("Bolt of Linen Cloth's price is missing, so this can't be worked out.", 1, true), "the sentence:\n" .. text)
    check(text:find("Search it once with the Auction House open", 1, true), "how to fill it in")
    check(P.views.profit.searchId == BOLT, "Search looks up the missing item")
end

-- A loss says which choice pays more and points to Plan.
scenarios.econ3_loss_points_to_plan = function()
    local ns = start()
    looks(ns, LINEN, "Linen Cloth", { { 3 * DAY, 200 }, { 2 * DAY, 200 }, { DAY, 200 } })
    looks(ns, BOLT, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 } })
    local P, pr = bagsPage(ns)
    check(pr and pr.worth.diff == 285 - 380, "a loss: " .. tostring(pr and pr.worth.diff))
    if not pr then return end
    local loss
    for _, row in ipairs(P.ReceiptRows(pr)) do if row.go == "plan" then loss = row end end
    check(loss and plain(loss.text):find("Selling the materials pays more. Make it only for skill (Plan tab).", 1, true), "the loss sentence")
    local went
    local real = ns.Nav.Go
    ns.Nav.Go = function(page, tab) went = page .. "/" .. tostring(tab) return true end
    local cols = P.ProfitRow(pr).cols
    ns.Nav.Go = real
    check(not cols[2]:find(ns.Style.HEX.bad, 1, true), "an about loss is not drawn red: " .. plain(cols[2]))
    check(went == nil, "nothing navigates by itself")
end

-- Craft N: one press, one game command for what the bags make.
scenarios.econ3_craft_n_one_command = function()
    local ns = start()
    looks(ns, LINEN, "Linen Cloth", { { 3 * DAY, 30 }, { 2 * DAY, 30 }, { DAY, 30 } })
    looks(ns, BOLT, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 } })
    local P, pr = bagsPage(ns)
    check(pr, "bolt row")
    if not pr then return end
    local calls = {}
    local real = ns.Professions.Craft
    ns.Professions.Craft = function(r, n) calls[#calls + 1] = { r = r, n = n } return false, "open your Tailoring window first." end
    local v = P.views.profit
    v.craftBtn.enabled = true
    v.craftBtn:Fire("OnClick", "LeftButton")
    ns.Professions.Craft = real
    check(#calls == 1 and calls[1].n == 15 and calls[1].r.creates == BOLT, "one call, count 15: " .. #calls)
    -- And the real command refuses in combat.
    MOCK.inCombat = true
    local ok, msg = ns.Professions.Craft(pr.r, 15)
    MOCK.inCombat = false
    check(not ok, "never in combat: " .. tostring(msg))
end

-- AH › Today's "Crafts that pay" opens Profit with In my bags on.
scenarios.econ3_crafts_that_pay_opens_bags = function()
    local ns = start()
    ns.ProfessionsUI.profit.bags = false
    ns.MarketUI.OpenProfit(true)
    check(ns.ProfessionsUI.profit.bags == true, "In my bags on")
    ns.ProfessionsUI.profit.bags = false
    ns.MarketUI.OpenProfit()
    check(ns.ProfessionsUI.profit.bags == false, "from elsewhere it stays as it was")
end

-- The craft tracker, once made: Sell it opens AH › Sell with the product picked,
-- the notice and the way back; the right card says why the price is what it is.
scenarios.econ3_sell_it_and_why = function()
    local ns = start()
    looks(ns, LINEN, "Linen Cloth", { { 3 * DAY, 30 }, { 2 * DAY, 30 }, { DAY, 30 } })
    looks(ns, BOLT, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 }, { 60, 290 } })
    local r = boltRecipe(ns)
    ns.DB().craftLogEnabled = true
    ns.CraftTrack.Start(r, 2)
    local UI = ns.CraftTrackUI
    UI.Open()
    check(not UI.frame().sellIt:IsShown(), "Sell it waits until the recipe is made")
    ns.Professions.RecordCraft(r.id)
    ns.Professions.RecordCraft(r.id)
    UI.Refresh()
    check(UI.frame().sellIt:IsShown(), "made: Sell it shows")
    check(UI.frame().sellIt.kind ~= "send", "Sell it opens a page and sends nothing")
    UI.frame().sellIt:Fire("OnClick", "LeftButton")
    local st = ns.MarketUI.state
    check(st.view == "sell" and st.sellPick == BOLT and st.sellFrom and st.sellFrom.n == 2, "AH › Sell with the bolt picked")
    local v = ns.MarketUI.views.sell
    v:Refresh()
    local first = v.list.all[1]
    check(first and first.back and plain(first.text):find("You just made 2 Bolt of Linen Cloth. From the craft tracker.", 1, true)
        and plain(first.text):find("< Back to Profit", 1, true), "the notice: " .. plain(first and first.text))
    check(plain(v.why.title:GetText()):find("Why this price%?  Bolt of Linen Cloth"), "the right card: " .. plain(v.why.title:GetText()))
    local text = receiptText(ns.MarketUI.WhyRows(BOLT))
    for _, want in ipairs({ "Lowest now 2s 90c each", "your search", "Usual 3s each", "looks over 14 days", "You get 2s 75c each at lowest now",
        "after the 5% Auction House cut", "Deposit", "kept if it doesn't sell", "Under the lowest by a copper sells first." }) do
        check(text:find(want, 1, true), "why: '" .. want .. "'\n" .. text)
    end
    check(plain(v.postNote:GetText()):find("Nothing is posted for you", 1, true), "posting stays the game's")
    check(v.again.kind == "send" and not v.again.enabled, "Search again: send kind, off with the AH shut")
    -- Back: Profit with In my bags on.
    ns.ProfessionsUI.profit.bags = false
    ns.MarketUI.Refresh()
    v.list:Draw()
    local row
    for _, x in ipairs(v.list.rows or {}) do if x.item and x.item.back and x:IsShown() then row = x end end
    check(row, "the notice row is drawn")
    if row then
        row:Fire("OnMouseDown")
        row:Fire("OnClick", "LeftButton")
    end
    check(ns.ProfessionsUI.profit.bags == true and st.sellFrom == nil, "Back to Profit: In my bags on, the notice gone")
end

-- Plain words on hover for the dotted terms.
scenarios.econ3_term_tooltips = function()
    local ns = start()
    looks(ns, LINEN, "Linen Cloth", { { 3 * DAY, 30 }, { 2 * DAY, 30 }, { DAY, 30 } })
    looks(ns, BOLT, "Bolt of Linen Cloth", { { 3 * DAY, 300 }, { 2 * DAY, 300 }, { DAY, 300 } })
    local P, pr = bagsPage(ns)
    if not pr then check(false, "bolt row") return end
    local seen = {}
    local real = ns.Tooltip.Text
    ns.Tooltip.Text = function(_, lines) seen[plain(lines[1])] = plain(lines[2]) end
    for _, row in ipairs(P.ReceiptRows(pr)) do if row.tooltip then row.tooltip(UIParent) end end
    for _, row in ipairs(ns.MarketUI.WhyRows(BOLT)) do if row.tooltip then row.tooltip(UIParent) end end
    ns.Tooltip.Text = real
    for _, term in ipairs({ "Usual price", "After the cut", "Deposit", "Sell chance", "Lowest now" }) do
        check(seen[term] and #seen[term] > 20, "tooltip for " .. term .. ": " .. tostring(seen[term]))
    end
    for k, v in pairs(seen) do
        check(not v:lower():find("auto", 1, true) and not v:lower():find("guarantee", 1, true), "plain words: " .. k)
    end
end
