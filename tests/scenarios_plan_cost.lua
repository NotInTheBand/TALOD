-- Professions > Plan steps: the cost stays in one column. A row without a
-- Craft button keeps the button's room empty, so its cost lines up with the
-- cost of a row that has one (and never sits under the Craft buttons).
-- Style.List does this for every list with row buttons: a row with columns
-- that the button skips (Recruit > Invited after an answer) keeps the room too.
local scenarios, T = ...
local check, boot = T.check, T.boot

-- The x of a frame's RIGHT point (negative: from the row's right edge).
local function RightX(f)
    for _, p in ipairs((f and f._points) or {}) do if p[1] == "RIGHT" then return p[2] end end
end

local function Shown(list, item)
    for _, r in ipairs(list.rows) do if r:IsShown() and r.item == item then return r end end
end

local function planSetup()
    MOCK.skillLines = { { "Professions", true, true }, { "Tailoring", false, nil, 60, 0, 0, 75 } }
    for i = 1, 5 do MOCK.bags[0][i] = MOCK.ItemLink(2589, "Linen Cloth") end
    function GetItemInfo(id)
        if id == 2589 then return "Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132889, 13, 7, 5, 0 end
        if id == 2996 then return "Bolt of Linen Cloth", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132890, 40, 7, 5, 0 end
        if id == 2320 then return "Coarse Thread", nil, 1, 5, 0, "Trade Goods", "Cloth", 20, "", 132891, 2, 7, 5, 0 end
    end
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local now = time()
    ns.Prices.Record(2589, 30, 200, now, 10, "Linen Cloth")
    ns.Prices.Record(2996, 300, 20, now, 4, "Bolt of Linen Cloth")
    TALODDB.profPlanProf = "Tailoring"
    TALODDB.profPlanTargets["Tailoring"] = 75
    local P = ns.ProfessionsUI
    P.ShowPage("plan")
    local v = P.views.plan
    v.steps:SetHeight(900)
    v.steps:Fire("OnSizeChanged")
    return ns, v
end

-- A mixed list in Plan steps: a cost row without Craft, a row with Craft
-- and a cost, the title row: one cost column, left of the Craft buttons.
scenarios.plan_cost_one_column = function()
    local ns, v = planSetup()
    local list = v.steps
    -- A real recipe from the plan, so the list's own Craft button is used.
    local craft
    for _, item in ipairs(list.items) do if item.craft then craft = item.craft break end end
    check(craft, "the plan has a Make line with a Craft button")
    local head = { header = true, text = "Steps", cols = { "Cost" } }
    local plain = { label = "", text = "Get 4 x Linen Cloth", cols = { "1s 20c" } }
    local withCraft = { label = "", text = "Make 2 x Bolt", craft = craft, cols = { "60c" } }
    list:SetItems({ head, plain, withCraft })
    local rp, rc, rh = Shown(list, plain), Shown(list, withCraft), Shown(list, head)
    check(rp and rc and rh, "the three rows are drawn")
    check(rc.rowButton and rc.rowButton:IsShown(), "the Make row has its Craft button")
    check(not (rp.rowButton and rp.rowButton:IsShown()), "the Get row has no button")
    local xp, xc, xh = RightX(rp.cols[1]), RightX(rc.cols[1]), RightX(rh.cols[1])
    check(xp ~= nil and xp == xc, "cost without Craft at " .. tostring(xp) .. ", with Craft at " .. tostring(xc))
    check(xh == xc, "the Cost title over its cells: " .. tostring(xh) .. " / " .. tostring(xc))
    local rbLeft = RightX(rc.rowButton) - rc.rowButton:GetWidth()
    check(xp <= rbLeft - 6, "the cost is not under the Craft buttons: " .. tostring(xp) .. " vs button left " .. rbLeft)
end

-- The plan as built: every cost cell (steps, Get lines, training) in one
-- column, left of the Craft buttons of the Make lines.
scenarios.plan_cost_built_plan = function()
    local ns, v = planSetup()
    local list = v.steps
    local xs, buttonLeft = {}, nil
    for _, r in ipairs(list.rows) do
        if r:IsShown() and r.item then
            if r.rowButton and r.rowButton:IsShown() then
                buttonLeft = RightX(r.rowButton) - r.rowButton:GetWidth()
            end
            if r.item.cols and r.cols[1] and r.cols[1]:IsShown() then xs[#xs + 1] = RightX(r.cols[1]) end
        end
    end
    check(buttonLeft, "a Make line with a Craft button is drawn")
    check(#xs >= 2, "cost cells drawn: " .. #xs)
    for i, x in ipairs(xs) do
        check(x == xs[1], "cost " .. i .. " at " .. tostring(x) .. ", first at " .. tostring(xs[1]))
        check(x <= buttonLeft - 6, "cost " .. i .. " left of the Craft buttons: " .. tostring(x) .. " vs " .. buttonLeft)
    end
end

-- Style.List itself: a row the button skips keeps the button's room when it
-- has columns; a text-only row (no columns) keeps its full width.
scenarios.list_row_button_room = function()
    local ns = boot(16001)
    local Style = ns.Style
    local holder = CreateFrame("Frame", nil, UIParent)
    local list = Style.List(holder, { colWidths = { 60 }, rowButtonWidth = 50,
        rowButton = function(item) if item.btn then return { label = "Go", width = 50 } end end })
    list:SetHeight(400)
    list:Fire("OnSizeChanged")
    local a = { text = "with", btn = true, cols = { "1" } }
    local b = { text = "without", cols = { "2" } }
    local c = { text = "a note, no columns" }
    list:SetItems({ a, b, c })
    local ra, rb, rc = Shown(list, a), Shown(list, b), Shown(list, c)
    check(ra and rb and rc, "rows drawn")
    check(RightX(ra.cols[1]) == RightX(rb.cols[1]), "same column: " .. tostring(RightX(ra.cols[1])) .. " / " .. tostring(RightX(rb.cols[1])))
    check(RightX(rb.text) == RightX(ra.text), "the text ends at the same place: " .. tostring(RightX(rb.text)) .. " / " .. tostring(RightX(ra.text)))
    check(RightX(rc.text) == -6, "a row without columns keeps its width: " .. tostring(RightX(rc.text)))
end

-- A row with a button and no columns (a Make line): its text runs into the
-- empty cost room and stops 6 before the button (0.36.11; before, it also
-- stopped before the cost column) and is cut there, never drawn under it; a cut line without a
-- tooltip of its own shows whole in one.
scenarios.list_text_stops_before_button = function()
    local ns = boot(16001)
    local Style = ns.Style
    local holder = CreateFrame("Frame", nil, UIParent)
    local list = Style.List(holder, { colWidths = { 60 }, rowButtonWidth = 74,
        rowButton = function(item) if item.btn then return { label = "Craft 9", width = 74 } end end })
    list:SetHeight(400)
    list:Fire("OnSizeChanged")
    local make = { text = "Make 9 x Brown Linen Vest -> Tailoring 53 · sells 31c each, a long line", btn = true }
    local note = { text = "a note, no button, no columns" }
    list:SetItems({ make, note })
    local rm, rn = Shown(list, make), Shown(list, note)
    check(rm and rn and rm.rowButton and rm.rowButton:IsShown(), "rows drawn, the Make row with its button")
    local buttonLeft = RightX(rm.rowButton) - rm.rowButton:GetWidth()
    check(RightX(rm.text) == buttonLeft - 6, "the Make text ends 6 before the button: " .. tostring(RightX(rm.text)) .. " vs button left " .. buttonLeft)
    check(RightX(rn.text) == -6, "a row without a button keeps its width: " .. tostring(RightX(rn.text)))
    -- Cut with "...": the tooltip shows the whole line.
    local shown
    local orig = ns.Tooltip.Text
    ns.Tooltip.Text = function(owner, l) shown = l return orig(owner, l) end
    rm.text.IsTruncated = function() return true end
    rm:GetScript("OnEnter")(rm)
    check(shown and shown[1] == make.text, "a cut line shows whole in its tooltip: " .. tostring(shown and shown[1]))
    shown = nil
    rn.text.IsTruncated = function() return false end
    rn:GetScript("OnEnter")(rn)
    check(shown == nil, "a line that fits has no tooltip")
    ns.Tooltip.Text = orig
end

-- Plan steps as built: no step text runs under a Craft button.
scenarios.plan_make_text_before_craft = function()
    local ns, v = planSetup()
    local n = 0
    for _, r in ipairs(v.steps.rows) do
        if r:IsShown() and r.item and r.rowButton and r.rowButton:IsShown() then
            n = n + 1
            local buttonLeft = RightX(r.rowButton) - r.rowButton:GetWidth()
            check(RightX(r.text) <= buttonLeft - 6, "Make text ends before Craft: " .. tostring(RightX(r.text)) .. " vs " .. buttonLeft)
        end
    end
    check(n > 0, "Make lines with Craft drawn")
end

-- Make lines have no cost: their text runs into the empty cost room and
-- stops 6 before the Craft button (Design, 0.36.9 follow-up), not before the
-- cost column.
scenarios.plan_make_text_into_cost_room = function()
    local ns, v = planSetup()
    local n = 0
    for _, r in ipairs(v.steps.rows) do
        if r:IsShown() and r.item and not r.item.cols and r.rowButton and r.rowButton:IsShown() then
            n = n + 1
            local buttonLeft = RightX(r.rowButton) - r.rowButton:GetWidth()
            check(RightX(r.text) == buttonLeft - 6, "Make text stops 6 before Craft: " .. tostring(RightX(r.text)) .. " vs " .. (buttonLeft - 6))
        end
    end
    check(n > 0, "Make lines with Craft drawn")
    -- A row with a cost keeps stopping before its cost column.
    for _, r in ipairs(v.steps.rows) do
        if r:IsShown() and r.item and r.item.cols and r.cols[1] and r.cols[1]:IsShown() then
            check(RightX(r.text) < RightX(r.cols[1]), "a costed line stops before its cost")
        end
    end
end
