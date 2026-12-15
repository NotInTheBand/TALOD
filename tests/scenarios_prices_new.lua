-- AH › Prices detail: with only one look there is nothing earlier to compare
-- with, so the change cell of Lowest and Supply reads "new" in the muted
-- tone (not "?", which means unknown), and Usual says "1 look". From the
-- second look on, the change shows as before.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function row(rows, label)
    for _, r in ipairs(rows) do if r.label == label then return r end end
end

local function detailNew(classic)
    function GetItemInfo(id)
        if id == 2592 then return "Wool Cloth", nil, 1, 12, 0, "Trade Goods", "Cloth", 20, "", 132911, 33, 7, 5, 0 end
    end
    local ns = boot(11509, { db = { classicLook = classic or nil } })
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local look = classic and "classic" or "ledger"
    local UI, HEX = ns.MarketUI, ns.Style.HEX
    ns.Prices.Record(2592, 40, 120, time() - 3 * 86400, 6, "Wool Cloth")
    local rows = UI.DetailRows(2592)
    local low, supply, usual = row(rows, "Lowest"), row(rows, "Supply"), row(rows, "Usual")
    check(low and supply and usual, look .. ": the three rows")
    if not (low and supply and usual) then return end
    check(low.cols[1] == HEX.muted .. "new|r", look .. ": Lowest change reads new, muted: " .. tostring(low.cols[1]))
    check(supply.cols[1] == HEX.muted .. "new|r", look .. ": Supply change reads new, muted: " .. tostring(supply.cols[1]))
    check(plain(usual.text):find(" 1 look  ·  newest ", 1, true) ~= nil, look .. ": one look, singular: " .. plain(usual.text))
    -- A second look: the change shows again, and "looks" is plural.
    ns.Prices.Record(2592, 60, 100, time(), 5, "Wool Cloth")
    rows = UI.DetailRows(2592)
    low, supply, usual = row(rows, "Lowest"), row(rows, "Supply"), row(rows, "Usual")
    check(plain(low.cols[1]) ~= "new" and plain(supply.cols[1]) ~= "new", look .. ": with an earlier look, no new: "
        .. plain(low.cols[1]) .. " / " .. plain(supply.cols[1]))
    check(plain(usual.text):find(" 2 looks  ·  newest ", 1, true) ~= nil, look .. ": two looks: " .. plain(usual.text))
    -- Only those two rows: the Craft row's change is untouched (Pct as before).
    check(UI.Change(nil, 2) == UI.Pct(nil), look .. ": an unknown change with earlier looks stays unknown")
end

scenarios.prices_detail_new_ledger = function() detailNew(false) end
scenarios.prices_detail_new_classic = function() detailNew(true) end
