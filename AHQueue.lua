-- TALOD - Auction House queue: cancel your undercut auctions and post again
-- what came back, one auction per press (D-1990..1996). WoW Forever's
-- Auction House (C_AuctionHouse) only.
--
-- The panel beside the open Auction House holds the steps in order, each with
-- what, how many, at what price and what it costs (the deposit a post pays;
-- the deposit a cancel leaves behind), all visible before the first press.
-- The player adds them:
--   * Cancel undercut: one cancel for each of your auctions a fresh look
--     (Auction desk, Desk.FRESH) shows undercut, with the price it would go
--     back up at.
--   * Post again: for each item this session's cancels or the Auction mail
--     panel brought back that is in your bags now, one post at the price the
--     Sell page would suggest (Market.PostPrice), never one a vendor beats
--     after the cut, at the length of your usual posts.
-- One press = the first step, as one game call (CancelAuction, PostCommodity
-- or PostItem). The step leaves the queue when the house confirms it
-- (AUCTION_CANCELED, AUCTION_HOUSE_AUCTION_CREATED); a step the game did
-- not take stays. Every press checks the step against the house and the
-- bags again: an auction no longer listed, an item that moved, a price
-- read too long ago or anything the game hides stops the queue there. The
-- queue is this session's only: it empties when the Auction House closes
-- and when a fight starts, and it never adds steps by itself. The game's
-- own confirmation windows are never answered here.

local ADDON_NAME, ns = ...
local S = ns.Secret
local Style = ns.Style
local HEX = Style.HEX

local Q = {}
ns.AHQueue = Q

local ANSWER_WAIT = 5        -- seconds a step waits for the house's answer before the next press may go
local DURATION_HOURS = { 12, 24, 48 }   -- the modern house's lengths (1, 2, 3)

local function Num(x) return type(x) == "number" and x == x and x or nil end
local function Money(c) return ns.Professions.Money(c) end
local function AH() return type(C_AuctionHouse) == "table" and C_AuctionHouse or nil end

local open = false
local steps = {}             -- { { kind = "cancel"/"post", id, count, unit, aid, duration, deposit } }
local pending                -- { step, at }
local back = {}              -- [itemID] = true: what this session's cancels / letters brought back
local session = { cancel = 0, post = 0 }
local panel

-- Whether this client's house has what the queue calls.
function Q.Supported()
    local A = AH()
    return A ~= nil and type(A.CancelAuction) == "function" and type(A.PostCommodity) == "function"
        and type(A.PostItem) == "function" and type(A.GetNumOwnedAuctions) == "function"
        and type(A.GetOwnedAuctionInfo) == "function" and type(ItemLocation) == "table"
        and type(ItemLocation.CreateFromBagAndSlot) == "function"
end

function Q.Steps() return steps end
function Q.IsOpen() return open end
function Q.Busy() return pending ~= nil and GetTime() - pending.at < ANSWER_WAIT end
function Q.Back() return back end

---------------------------------------------------------------------------
-- What the house and the bags say now
---------------------------------------------------------------------------
-- Your live auctions: { [auctionID] = { id, count, unit } }. Nil when the
-- house does not say (a hidden value, no list).
local function Owned()
    local A = AH()
    local n = A and Num(S.Call(A.GetNumOwnedAuctions))
    if not n then return nil end
    local out = {}
    for i = 1, n do
        local info = S.Call(A.GetOwnedAuctionInfo, i)
        if type(info) == "table" then
            local aid, qty, buyout = Num(S.Value(info.auctionID)), Num(S.Value(info.quantity)), Num(S.Value(info.buyoutAmount))
            local key = info.itemKey
            local id = type(key) == "table" and Num(S.Value(key.itemID)) or nil
            -- status 1 = sold, waiting for the money: never cancelled.
            if aid and id and qty and qty > 0 and S.Value(info.status) ~= 1 then
                out[aid] = { id = id, count = qty, unit = buyout }
            end
        end
    end
    return out
end
Q.Owned = Owned

-- The slots holding the item in the general bags: { { bag, slot, n } }, total.
local function Slots(id)
    local e = ns.Utils.ScanBags("general")[id]
    if not e then return {}, 0 end
    return e.slots, e.n
end

local function Location(bag, slot)
    local ok, loc = pcall(ItemLocation.CreateFromBagAndSlot, ItemLocation, bag, slot)
    return ok and loc or nil
end

-- "commodity" / "item" / nil (unknown) for the item in a slot.
local function Kind(loc)
    local A = AH()
    if not (A and loc and type(A.GetItemCommodityStatus) == "function") then return nil end
    local st = Num(S.Call(A.GetItemCommodityStatus, loc))
    if st == 2 then return "commodity" end
    if st == 1 then return "item" end
    return nil
end

-- Your usual length (1, 2, 3) from your own posts, else 24 h.
local function UsualDuration()
    local hours = ns.AuctionDesk and select(4, ns.AuctionDesk.DepositRate()) or nil
    if hours then
        for i, h in ipairs(DURATION_HOURS) do if math.abs(h - hours) < 1 then return i end end
    end
    return 2
end

local function Deposit(step)
    local A = AH()
    if not A then return nil end
    if step.kind == "post" then
        if step.commodity and type(A.CalculateCommodityDeposit) == "function" then
            return Num(S.Call(A.CalculateCommodityDeposit, step.id, step.duration, step.count))
        end
        if step.loc and type(A.CalculateItemDeposit) == "function" then
            return Num(S.Call(A.CalculateItemDeposit, step.loc, step.duration, step.count))
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- Building the queue (the player's presses; none of them sends anything)
---------------------------------------------------------------------------
local function Has(kind, key, value)
    for _, s in ipairs(steps) do if s.kind == kind and s[key] == value then return true end end
    return false
end

-- Adds a cancel for each of your auctions undercut at a fresh look. Returns
-- how many were added, and a message.
function Q.AddUndercut()
    if not Q.Supported() then return 0, "this Auction House cannot be used from here." end
    local owned = Owned()
    if not owned then return 0, "your auctions are not known yet: open the Auctions tab once." end
    local aids = {}
    for aid in pairs(owned) do aids[#aids + 1] = aid end
    table.sort(aids)
    local added = 0
    for _, aid in ipairs(aids) do
        local a = owned[aid]
        local st = a.unit and ns.AuctionDesk.Standing(a.id, a.unit) or nil
        if st and st.state == "undercut" and st.repost and not Has("cancel", "aid", aid) then
            steps[#steps + 1] = { kind = "cancel", aid = aid, id = a.id, count = a.count, unit = a.unit, repost = st.repost,
                age = st.age }
            added = added + 1
        end
    end
    Q.Refresh()
    if added == 0 then return 0, "none of your auctions is undercut at a look from the last hour." end
    return added, string.format("%d %s to cancel.", added, added == 1 and "auction" or "auctions")
end

-- Adds a post for each item brought back this session that is in your bags.
function Q.AddReposts()
    if not Q.Supported() then return 0, "this Auction House cannot be used from here." end
    local added, skipped = 0, {}
    local ids = {}
    for id in pairs(back) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local slots, n = Slots(id)
        if n > 0 and not Has("post", "id", id) then
            local post, _, _, onlyMine, _, vendor = ns.Market.PostPrice(id)
            local loc = slots[1] and Location(slots[1].bag, slots[1].slot)
            local kind = Kind(loc)
            if not post or onlyMine then
                skipped[#skipped + 1] = ns.Market.ItemText(id) .. " (no price to post under)"
            elseif vendor then
                skipped[#skipped + 1] = ns.Market.ItemText(id) .. " (a vendor pays more)"
            elseif not kind then
                skipped[#skipped + 1] = ns.Market.ItemText(id) .. " (the house does not say how it lists)"
            else
                local unit = math.max(1, math.floor(post + 1e-6))
                local step = { kind = "post", id = id, count = kind == "commodity" and n or 1, unit = unit,
                    commodity = kind == "commodity", duration = UsualDuration(), loc = loc, slot = slots[1] }
                step.deposit = Deposit(step)
                -- Review C3: a post never goes out at a deposit the panel can't show.
                if not step.deposit then
                    skipped[#skipped + 1] = ns.Market.ItemText(id) .. " (the house does not say the deposit)"
                else
                    steps[#steps + 1] = step
                    added = added + 1
                end
            end
        end
    end
    Q.Refresh()
    local msg = added > 0 and string.format("%d to post again.", added) or "nothing brought back is in your bags to post."
    if #skipped > 0 then msg = msg .. " Left out: " .. table.concat(skipped, ", ") .. "." end
    return added, msg
end

function Q.Remove(i)
    if not steps[i] then return end
    if pending and pending.step == steps[i] then pending = nil end
    table.remove(steps, i)
    Q.Refresh()
end

function Q.Clear()
    steps, pending = {}, nil
    Q.Refresh()
end

---------------------------------------------------------------------------
-- One press
---------------------------------------------------------------------------
function Q.Step()
    if not open then return false, "open the Auction House first." end
    if ns.InCombat() then return false, "not in combat." end
    if Q.Busy() then return false, "waiting for the Auction House to answer the last step: press again." end
    local step = steps[1]
    if not step then return false, "the Auction House queue is empty." end
    local A = AH()
    local name = ns.Market.ItemText(step.id)
    if step.kind == "cancel" then
        local owned = Owned()
        local a = owned and owned[step.aid]
        if not owned then return false, "your auctions are not known right now: the queue stops." end
        if not (a and a.id == step.id and a.count == step.count) then
            return false, name .. " is no longer listed as it was (sold or changed): remove it from the queue."
        end
        -- Review C4: the undercut is read again at the press. A look older than an
        -- hour (Desk.FRESH), or one that no longer shows a cheaper auction, stops.
        local st = ns.AuctionDesk.Standing(step.id, step.unit)
        if not (st and st.state == "undercut" and st.repost) then
            return false, name .. " no longer shows undercut at a look from the last hour: look again, or remove it."
        end
        if st.repost ~= step.repost then step.repost, step.age = st.repost, st.age Q.Refresh() end
        local ok = pcall(A.CancelAuction, step.aid)
        if not ok then return false, "the game did not cancel it." end
        pending = { step = step, at = GetTime() }
        return true, "cancelling " .. name .. " x" .. step.count .. "."
    end
    -- A post: the bags still hold it where it was, at the price shown.
    local slots, n = Slots(step.id)
    local first = slots[1]
    if not (first and step.slot and first.bag == step.slot.bag and first.slot == step.slot.slot) or n < step.count then
        return false, name .. " moved in your bags: remove it and add it again."
    end
    local loc = Location(first.bag, first.slot)
    local kind = Kind(loc)
    if (kind == "commodity") ~= (step.commodity == true) or not kind then
        return false, "the house does not say how " .. name .. " lists right now: the queue stops."
    end
    -- Review C3: the deposit and your money are read again; either unknown stops.
    local deposit, money = Deposit(step), Num(S.Call(GetMoney))
    if not deposit then return false, "the house does not say the deposit for " .. name .. ": the queue stops." end
    if not money then return false, "your money is not known right now: the queue stops." end
    if deposit ~= step.deposit then
        step.deposit = deposit
        Q.Refresh()
        return false, "the deposit for " .. name .. " is now " .. Money(deposit) .. ": press again to post at it."
    end
    if money < deposit then return false, "not enough money for the deposit." end
    local ok
    if step.commodity then
        ok = pcall(A.PostCommodity, loc, step.duration, step.count, step.unit)
    else
        ok = pcall(A.PostItem, loc, step.duration, step.count, nil, step.unit * step.count)
    end
    if not ok then return false, "the game did not post it." end
    pending = { step = step, at = GetTime() }
    return true, string.format("posting %s x%d at %s each.", name, step.count, Money(step.unit))
end

-- The house confirmed the pending step: it leaves the queue.
local function Done(kind)
    local p = pending
    if not (p and p.step.kind == kind) then return end
    pending = nil
    for i, s in ipairs(steps) do
        if s == p.step then table.remove(steps, i) break end
    end
    if kind == "cancel" then
        session.cancel = session.cancel + 1
        back[p.step.id] = true
    else
        session.post = session.post + 1
    end
    Q.Refresh()
end
Q.Done = Done

-- What the Auction mail panel took that came back (expired, cancelled).
function Q.CameBack(id)
    if type(id) == "number" then back[id] = true end
end

local function Close(why)
    if session.cancel + session.post > 0 then
        ns.Print(string.format("Auction House queue: %d cancelled, %d posted%s.", session.cancel, session.post, why or ""))
    end
    session = { cancel = 0, post = 0 }
    steps, pending = {}, nil
    if panel then panel:Hide() end
end

---------------------------------------------------------------------------
-- The panel
---------------------------------------------------------------------------
-- Shortens the name so the row's price and deposit always show: the name
-- gives way first (Design QU-1). Never cuts inside a multi-byte character.
local ROW_CHARS = 38          -- about what a row shows before the New price column
local function Clip(text, n)
    if #text <= n then return text end
    local cut = math.max(1, n - 2)
    while cut > 1 and (text:byte(cut + 1) or 0) >= 0x80 and text:byte(cut + 1) < 0xC0 do cut = cut - 1 end
    return text:sub(1, cut) .. "..."
end
Q.Clip = Clip

-- The item's name in its quality colour, cut to leave `rest` characters.
local function RowName(id, rest)
    local text = ns.Market.ItemText(id)
    local colour, inner = text:match("^(|c%x%x%x%x%x%x%x%x)(.-)|r$")
    if not inner then return Clip(text, math.max(8, ROW_CHARS - rest)) end
    return colour .. Clip(inner, math.max(8, ROW_CHARS - rest)) .. "|r"
end

local function StepRow(i, s)
    local name = ns.Market.ItemText(s.id)
    if s.kind == "cancel" then
        local tail = "  at " .. (s.unit and Money(s.unit) or "?")
        return { label = i .. ".", text = HEX.gold .. "Cancel|r " .. RowName(s.id, 7 + #(" x" .. s.count) + #tail)
                .. " x" .. s.count .. HEX.muted .. tail .. "|r",
            cols = { Money(math.floor(s.repost + 0.5)) },
            tooltip = function(o)
                ns.Tooltip.Text(o, { "Cancel " .. name, string.format("%d listed at %s each; a look %s showed it undercut.",
                    s.count, s.unit and Money(s.unit) or "?", ns.Prices.Age(time() - (s.age or 0))),
                    "To be the lowest again: " .. Money(math.floor(s.repost + 0.5)) .. " each.",
                    "Cancelling keeps none of the deposit you paid. The items come back by mail." })
            end }
    end
    local tail = "  " .. DURATION_HOURS[s.duration] .. "h · dep " .. (s.deposit and Money(s.deposit) or "?")
    return { label = i .. ".", text = HEX.t2 .. "Post|r " .. RowName(s.id, 5 + #(" x" .. s.count) + #tail - 1)
            .. " x" .. s.count .. HEX.muted .. tail .. "|r",
        cols = { Money(s.unit) },
        tooltip = function(o)
            ns.Tooltip.Text(o, { "Post " .. name, string.format("%d at %s each for %d h.", s.count, Money(s.unit), DURATION_HOURS[s.duration]),
                "Deposit: " .. (s.deposit and Money(s.deposit) or "not known") .. ".",
                HEX.muted .. "The price is the Sell page's suggestion: under the cheapest other seller at your last look.|r" })
        end }
end

local function Build()
    panel = Style.FloatFrame(ns.FRAME .. "AHQueue", 440, 330, { strata = "HIGH", escape = true })
    panel.bar = Style.FloatBar(panel, { page = "ah", title = "Auction queue", settings = "ah",
        hide = function() panel:Hide() end,
        hideTip = { "Hide", "The queue stays until the Auction House closes; it shows again the next time the Auction House opens. Settings, Auction House turns it off." } })
    panel.cancel = Style.Button(panel, "Cancel undercut", 120, function()
        local _, msg = Q.AddUndercut()
        panel.message = msg
        Q.Refresh()
    end, "Adds a cancel for each of your auctions a look from the last hour shows undercut. Nothing is sent until you press Next.",
        { title = "Cancel undercut" })
    panel.cancel:SetPoint("TOPLEFT", 14, -Style.FLOAT_BAR - 8)
    panel.repost = Style.Button(panel, "Post again", 96, function()
        local _, msg = Q.AddReposts()
        panel.message = msg
        Q.Refresh()
    end, "Adds a post for each item that came back this session (cancelled, or taken from Auction House letters) and is in "
        .. "your bags, at the Sell page's price. Nothing is sent until you press Next.", { title = "Post again" })
    panel.repost:SetPoint("LEFT", panel.cancel, "RIGHT", 6, 0)
    panel.clear = Style.Button(panel, "Clear", 60, function() Q.Clear() end, "Empty the queue.", { title = "Clear", kind = "danger" })
    panel.clear:SetPoint("TOPRIGHT", -14, -Style.FLOAT_BAR - 8)
    local holder = CreateFrame("Frame", nil, panel)
    holder:SetPoint("TOPLEFT", 10, -Style.FLOAT_BAR - 36)
    holder:SetPoint("BOTTOMRIGHT", -10, 70)
    panel.list = Style.List(holder, { labelWidth = 22, colWidths = { 76 },
        -- The row's x only takes the step out (it sends nothing).
        rowButton = function(item)
            if not item.qi then return nil end
            return { label = "x", width = 22, tooltip = "Take it out of the queue.", onClick = function(it) Q.Remove(it.qi) end }
        end, rowButtonWidth = 22 })
    panel.next = Style.Button(panel, "", 412, function()
        local _, msg = Q.Step()
        panel.message = msg
        Q.Refresh()
    end, "One press sends the first step to the Auction House: one cancel or one post. The next press sends the next, once "
        .. "the house has answered. Every step is checked again before it goes.", { title = "Next", height = 26, kind = "send" })
    panel.next:SetPoint("BOTTOMLEFT", 14, 36)
    panel.note = Style.Text(panel, "GameFontDisableSmall")
    panel.note:SetPoint("BOTTOMLEFT", 14, 12)
    panel.note:SetPoint("RIGHT", -14, 0)
end

function Q.Refresh()
    if not (panel and panel:IsShown()) then return end
    local list, deposits, cancels, posts = { { header = true, text = "In order", cols = { "New price" } } }, 0, 0, 0
    for i, s in ipairs(steps) do
        local row = StepRow(i, s)
        row.qi = i
        list[#list + 1] = row
        if s.kind == "post" then posts = posts + 1 deposits = deposits + (s.deposit or 0) else cancels = cancels + 1 end
    end
    if #steps == 0 then
        list = { { text = HEX.muted .. "Empty. Cancel undercut and Post again add steps; nothing is sent until you press Next.|r" } }
    end
    panel.list:SetItems(list)
    panel.bar:SetCount(#steps > 0 and tostring(#steps) or "")
    local busy = Q.Busy()
    local first = steps[1]
    panel.next:SetLabel(first and ((first.kind == "cancel" and "Next: cancel " or "Next: post ") .. ns.Market.ItemText(first.id))
        or (HEX.muted .. "Next|r"))
    panel.next:SetEnabled(first ~= nil and not busy, busy and "Waiting for the Auction House to answer." or "The queue is empty.")
    panel.clear:SetEnabled(#steps > 0, "The queue is empty.")
    panel.note:SetText(panel.message or (#steps > 0 and (HEX.muted .. cancels .. " to cancel, " .. posts .. " to post"
        .. (deposits > 0 and (", deposits " .. Money(deposits)) or "") .. ".|r") or ""))
end

function Q.Show()
    if not (Q.Supported() and ns.DB().ahQueuePanel) then return false end
    if not panel then Build() end
    panel:ClearAllPoints()
    -- Beside the scan panel when it shows, else beside the Auction House.
    local scan = _G[ns.FRAME .. "AHPanel"]
    local host = AuctionHouseFrame
    if scan and scan.IsShown and scan:IsShown() then
        panel:SetPoint("TOPLEFT", scan, "TOPRIGHT", 6, 0)
    elseif host and host.IsShown and host:IsShown() then
        panel:SetPoint("TOPLEFT", host, "TOPRIGHT", 6, 0)
    else
        panel:SetPoint("RIGHT", UIParent, "RIGHT", -40, -120)
    end
    panel.message = nil
    panel:Show()
    Q.Refresh()
    return true
end
function Q.IsShown() return panel ~= nil and panel:IsShown() end
Q.frame = function() return panel end

ns.RegisterModule("AHQueue", {
    defaults = { ahQueuePanel = true },
    events = { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_CANCELED", "AUCTION_HOUSE_AUCTION_CREATED",
        "PLAYER_REGEN_DISABLED" },
    onEvent = function(event)
        if event == "AUCTION_HOUSE_SHOW" then
            open = true
            -- After the scan panel (AHHelper shows on the same event), so it sits beside it.
            if C_Timer and C_Timer.After then C_Timer.After(0, Q.Show) else Q.Show() end
        elseif event == "AUCTION_HOUSE_CLOSED" then
            open = false
            Close()
        elseif event == "PLAYER_REGEN_DISABLED" then
            if #steps > 0 then ns.Print("Auction House queue emptied: a fight started.") end
            steps, pending = {}, nil
            Q.Refresh()
        elseif event == "AUCTION_CANCELED" then
            Done("cancel")
        elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
            Done("post")
        end
    end,
})
