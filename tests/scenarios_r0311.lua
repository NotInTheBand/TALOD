-- TALOD 0.36.11: row tooltips kept on the screen (Design's ruling, 0.36.10
-- sign-off) and the refusal log (the game's ADDON_ACTION_FORBIDDEN /
-- ADDON_ACTION_BLOCKED naming TALOD, kept in saved data).
local scenarios, T = ...
local check, boot = T.check, T.boot

local function row(l, t, h)
    local r = CreateFrame("Button", nil, UIParent)
    r.tipRow = true
    r._l, r._t, r._b = l, t, t - (h or 18)
    r:SetSize(300, h or 18)
    return r
end
local function tipAt()
    local p = GameTooltip._points and GameTooltip._points[1]
    return p and p[1], p and p[2], p and p[3], p and p[4], p and p[5]
end

-- Above the row at its left edge; in from the right edge; below when there
-- is no room above; at the bottom edge when it fits neither way.
scenarios.r0311_row_tooltip_on_screen = function()
    local ns = boot(11509)
    local Tip = ns.Tooltip
    GameTooltip._width, GameTooltip._height = 300, 100
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()

    Tip.Text(row(200, 500), { "Middle", "A line." })
    local pt, rel, rp, x, y = tipAt()
    check(GameTooltip._anchor == "ANCHOR_NONE", "placed by hand, not by the game's anchor: " .. tostring(GameTooltip._anchor))
    check(pt == "BOTTOMLEFT" and rel == UIParent and rp == "BOTTOMLEFT" and x == 200 and y == 502,
        "above the row at its left edge: " .. tostring(pt) .. " " .. tostring(x) .. "," .. tostring(y))

    Tip.Text(row(sw - 120, 500), { "Right edge", "A line." })
    pt, rel, rp, x, y = tipAt()
    check(pt == "BOTTOMLEFT" and x == sw - 300, "moved in from the right edge: x " .. tostring(x))

    Tip.Text(row(400, sh - 10), { "Top edge", "A line." })
    pt, rel, rp, x, y = tipAt()
    check(pt == "TOPLEFT" and x == 400 and y == sh - 10 - 18 - 2, "below the row at the top: " .. tostring(pt) .. " " .. tostring(y))

    Tip.Text(row(sw - 10, sh - 10), { "Corner", "A line." })
    pt, rel, rp, x, y = tipAt()
    check(pt == "TOPLEFT" and x == sw - 300 and x + 300 <= sw and y <= sh, "top right corner: on the screen")

    GameTooltip._height = sh
    Tip.Text(row(400, 60), { "Too tall", "A line." })
    pt, rel, rp, x, y = tipAt()
    check(pt == "TOPLEFT" and y == sh, "fits neither way: from the top edge down, never past it: " .. tostring(y))

    -- Not a row: the game's anchor, as before.
    GameTooltip._height = 100
    local b = CreateFrame("Button", nil, UIParent)
    Tip.Text(b, { "Button" })
    check(GameTooltip._anchor == "ANCHOR_RIGHT", "a button keeps ANCHOR_RIGHT")
    Tip.Text(row(200, 500), { "Asked anchor" }, "ANCHOR_LEFT")
    check(GameTooltip._anchor == "ANCHOR_LEFT", "an anchor asked for is kept")
end

-- The rows that carry tooltips are marked: list rows, the Overview's and the
-- panel's rows, the name buttons over them, the fishing HUD's rows.
scenarios.r0311_rows_marked = function()
    local ns = boot(11509)
    local list = ns.Style.List(UIParent, {})
    list:SetItems({ { text = "One" }, { text = "Two" } })
    check(list.rows[1] and list.rows[1].tipRow == true, "a list row is a tooltip row")
    T.plateAdd("nameplate1", MOCK.Enemy({ guid = "Player-4372-0000C001", name = "Grukk", level = 30 }))
    MOCK.Tick(0.3)
    local marked, buttons = 0, 0
    for _, f in ipairs(MOCK.frames) do
        if f.tipRow and f._template == "SecureActionButtonTemplate" then buttons = buttons + 1 end
    end
    -- The Enemies tab uses the panel's rows; the other tabs the Overview's.
    for _, rows in ipairs({ TALODPanel.rows or {}, (ns.OverviewUI and ns.OverviewUI.rows) or {} }) do
        for _, r in pairs(rows) do if r.tipRow then marked = marked + 1 end end
    end
    check(marked > 0, "Overview rows are tooltip rows")
    check(buttons > 0, "the name buttons over them too")
end

-- The refusal log kept across sessions (refusalLog): one short line per
-- refused name a session, newest first, the last 20; the event's letter, the
-- function, the count, the lockdown flag, our first file:line, the game's
-- function above it and the TALOD windows that were up. A bad saved value is
-- set aside, not used; /talod probe shows it.
scenarios.r0311_refusal_log_saved = function()
    local ns = boot(11509)
    debugstack = function() return debug.traceback("", 2) end
    TALODPanel:Show()
    MOCK.lockdown = true
    MOCK.forbidden["C_GuildInfo.Invite"] = true
    C_GuildInfo.Invite("Someone")
    C_GuildInfo.Invite("Someone")
    MOCK.forbidden["C_GuildInfo.Invite"] = nil
    MOCK.lockdown = false
    local log = TALODDB.refusalLog
    check(type(log) == "table" and #log == 1, "one line for one name: " .. tostring(log and #log))
    local l1 = log[1] or ""
    check(l1:find(" F UNKNOWN() x1 L1 at ", 1, true), "event, function, count, lockdown: " .. l1)
    check(l1:find("win [%w+]*panel"), "the panel was up: " .. l1)
    check(#l1 <= 160, "short: " .. #l1)
    -- The client's stack form: our frame and the game function above it.
    debugstack = function()
        return table.concat({
            "[Interface/AddOns/TALOD/Probe.lua]:380: in function <Interface/AddOns/TALOD/Probe.lua:378>",
            "[C]: in function 'securecallfunction'",
            "[C]: in function 'SpellStopCasting'",
            "[Interface/AddOns/TALOD/Guild.lua]:1643: in function 'Step'",
        }, "\n") .. "\n"
    end
    MOCK.FireEvent("ADDON_ACTION_BLOCKED", ADDON_NAME, "SpellStopCasting()")
    check(#log == 2 and log[1]:find(" B SpellStopCasting() x1 L0 at Guild.lua:1643 via SpellStopCasting win ", 1, true), "newest first, origin and via: " .. tostring(log[1]))
    MOCK.FireEvent("PLAYER_LOGOUT")
    check(#log == 2 and log[2]:find(" x2 ", 1, true), "final count written at logout: " .. tostring(log[2]))
    -- Not one of ours: nothing.
    MOCK.FireEvent("ADDON_ACTION_BLOCKED", "OtherAddon", "UNKNOWN()")
    check(#log == 2, "another addon's refusal is not logged")

    -- Next session: kept, and new lines go on top; capped at 20.
    local saved = TALODDB
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    ns = boot(11509, { db = saved })
    check(TALODDB.refusalLog and #TALODDB.refusalLog == 2, "kept across a load")
    -- Older sessions' lines fill it to 19 (each session keeps 3 names, then one "more" line).
    for i = 3, 19 do TALODDB.refusalLog[i] = "01-01 00:00 F Old" .. i .. "() x1 L0 at ? win none" end
    debugstack = function() return debug.traceback("", 2) end
    for i = 1, 25 do MOCK.FireEvent("ADDON_ACTION_FORBIDDEN", ADDON_NAME, "Name" .. i .. "()") end
    MOCK.FireEvent("PLAYER_LOGOUT")
    log = TALODDB.refusalLog
    check(#log == 20, "capped at 20: " .. #log)
    check(log[1]:find("+ 22 more refused under other names", 1, true), "the rest counted: " .. log[1])
    check(log[2]:find("Name3()", 1, true) and log[5]:find("SpellStopCasting", 1, true) and log[20]:find("Old16()", 1, true), "newest first, oldest dropped: " .. log[20])
    for _, line in ipairs(log) do check(#line <= 160, "short: " .. line) end
    local text
    T.slash("probe")
    text = table.concat(TALODDB.lastProbe, "\n")
    check(text:find("refusal log (saved, all sessions): 20 lines", 1, true), "probe line")
    for _, line in ipairs(TALODDB.lastProbe) do
        if line:find("refusal log (saved", 1, true) then check(#line <= 255, "the probe's line fits a chat line: " .. #line) end
    end

    -- A bad saved value is set aside at load.
    saved = TALODDB
    saved.refusalLog = { "ok", { "not a line" } }
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    boot(11509, { db = saved })
    check(TALODDB.refusalLog == nil, "bad log not used")
    local q, found = TALODDB.store and TALODDB.store.quarantine or {}, false
    for _, e in ipairs(q) do if e.key == "refusalLog" then found = true end end
    check(found, "set aside in the quarantine")
    debugstack = nil
end

-- Your listings name the house they were seen at (ahOwned[char].house, the
-- key prices there are filed under); realm keeps its meaning (your
-- realm-faction). Read at a neutral house on Classic Era: house is
-- "<realm>-Neutral", realm stays yours. An old save without house loads.
scenarios.r0311_owned_house = function()
    local ns = boot(11509)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    GetNumAuctionItems = function(which) return which == "owner" and 1 or 0 end
    GetAuctionItemInfo = function(which, i)
        if which ~= "owner" or i ~= 1 then return nil end
        return "Salt", nil, 10, nil, nil, nil, nil, 0, nil, 300, nil, nil, nil, nil, nil, 0, 4289
    end
    GetAuctionItemTimeLeft = function() return 4 end
    AuctionFrame = AuctionFrame or CreateFrame("Frame", "AuctionFrame", UIParent)
    MOCK.units.npc = { exists = true, name = "Auctioneer Beardo", faction = "Steamwheedle Cartel" }
    MOCK.FireEvent("AUCTION_HOUSE_SHOW") MOCK.RunTimers()
    local P = ns.Prices
    check(P.HouseKey():find("%-Neutral$"), "the open house is the neutral one: " .. tostring(P.HouseKey()))
    check(P.ReadOwnedLegacy() == 1, "one listing read")
    local key = ns.Gear.CharKey()
    local e = TALODDB.ahOwned[key]
    check(type(e) == "table" and e.realm == P.RealmKey(), "realm keeps its meaning: " .. tostring(e and e.realm))
    check(e.house == P.HouseKey() and e.house ~= e.realm, "house is where it was seen: " .. tostring(e.house))
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")
    -- At your own faction's house: the two agree.
    MOCK.units.npc = { exists = true, name = "Auctioneer", faction = UnitFactionGroup("player") }
    MOCK.FireEvent("AUCTION_HOUSE_SHOW") MOCK.RunTimers()
    P.ReadOwnedLegacy()
    e = TALODDB.ahOwned[key]
    check(e.house == e.realm and e.house == P.RealmKey(), "own house: house = realm: " .. tostring(e.house))
    MOCK.FireEvent("AUCTION_HOUSE_CLOSED")

    -- The store check keeps it, and an old save without it loads the same.
    local saved = TALODDB
    saved.ahOwned["Old-Realm"] = { t = time(), realm = P.RealmKey(), list = {} }
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    for k in pairs(MOCK.events) do MOCK.events[k] = nil end
    MOCK.timers = {}
    ns = boot(11509, { db = saved })
    check(TALODDB.ahOwned[key] and TALODDB.ahOwned[key].house == ns.Prices.RealmKey(), "house kept across a load")
    check(TALODDB.ahOwned["Old-Realm"] and TALODDB.ahOwned["Old-Realm"].house == nil, "an old entry loads as it was")
    check(ns.Prices.Owned("Old-Realm") ~= nil, "and is still read")
    GetNumAuctionItems, GetAuctionItemInfo, GetAuctionItemTimeLeft = nil, nil, nil
end

-- A row's tooltip is at most 420 wide (or the screen less 16): a longer line
-- of its own gets that width less the padding and wraps; a label + value line
-- keeps its layout; the game's lines get their width back on the next open
-- and on hide. A row with no edges yet: the tooltip goes to the middle of the
-- screen, never anchored to the row (a secure button there would pass its
-- protection on).
scenarios.r0311_row_tooltip_wrap = function()
    local ns = boot(11509)
    local Tip = ns.Tooltip
    GameTooltip._width, GameTooltip._height = 300, 100
    MOCK.textWidth = function(fs) return #(fs._text or "") * 8 end
    local long = "Make 25 x Brown Linen Shirt -> Tailoring 60 - sells 31c each (+8 made above), a long line"
    local t = Tip.Open(row(1500, 500))
    t:Title(long)
    GameTooltipTextLeft1.SetWordWrap = function(self, on) self._wrapSet = on end
    t:Pair("Cost", "10s"):Line("short"):Show()
    local l1, l2, l3 = GameTooltipTextLeft1, GameTooltipTextLeft2, GameTooltipTextLeft3
    check(l1:GetWidth() == 400, "the long line is capped (420 less 20 padding): " .. tostring(l1:GetWidth()))
    check(GameTooltipTextLeft1._wrapSet == true, "set to wrap")
    check(l1._tipWrap == true and l3._tipWrap == true, "a row's title and lines are added wrapping")
    check(l2:GetWidth() ~= 400 and l3:GetWidth() ~= 400, "a label + value line and a short line are left alone")
    Tip.Hide()
    check(l1:GetWidth() == 0, "its width is given back on hide: " .. tostring(l1:GetWidth()))
    -- A narrow screen: the screen less 16.
    local w = UIParent._width
    UIParent._width = 300
    t = Tip.Open(row(10, 200))
    t:Title(long):Show()
    check(GameTooltipTextLeft1:GetWidth() == 264, "screen less 16, less padding: " .. tostring(GameTooltipTextLeft1:GetWidth()))
    UIParent._width = w
    -- The next open gives it back too (another tooltip may reuse the line).
    Tip.Text(CreateFrame("Button", nil, UIParent), { "Other" })
    check(GameTooltipTextLeft1:GetWidth() == 0, "given back at the next open")
    MOCK.textWidth = nil
    -- The game's item tooltip, filled after a row's: never placed as a row's.
    t = Tip.Open(row(200, 500))
    t:Title("Row"):Show()
    local on = Tip.On(GameTooltip, "Header")
    check(on.rowOwner == nil, "Tip.On drops the row")
    Tip.Text(CreateFrame("Button", nil, UIParent), { "Plain" })
    check(GameTooltipTextLeft1._tipWrap == false, "a plain tooltip's title does not wrap")

    -- No edges yet: the middle of the screen, never the row.
    local r = CreateFrame("Button", nil, UIParent)
    r.tipRow = true
    Tip.Text(r, { "No edges" })
    local pt, rel = tipAt()
    check(rel == UIParent and pt == "CENTER", "fallback on UIParent: " .. tostring(pt) .. " " .. tostring(rel == r and "row" or rel))
end
