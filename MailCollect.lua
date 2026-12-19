-- TALOD - Auction mail: take the Auction House's letters in your mailbox, one
-- letter per press (D-1985..1989).
--
-- The panel beside the open mailbox lists, before the first press, every
-- letter it will take and in which order: sold auctions (money) first, then
-- money from outbids, then auctions won, then expired and cancelled auctions
-- coming back. One press of Take next = one letter, as one game call
-- (AutoLootMailItem: its money and its items; TakeInboxMoney / TakeInboxItem
-- where the client has no AutoLootMailItem). The next press waits for the
-- server's answer to the last one (MAIL_INBOX_UPDATE), and every press reads
-- the mailbox again, so a letter that moved is never taken in its place.
--
-- Never: a letter with cash on delivery (it would spend your money), a
-- letter from a player, a letter still pending, a letter the game does not
-- describe (a hidden value, no header); an item letter while your bags are
-- full; a take from a timer or an event; anything in combat. The game's own
-- confirmation windows are never answered here. Treated as a protected call
-- (one per press) until a TALOT check says which mail calls Forever lets
-- addons make without a press ([VERIFY]).
--
-- When the mailbox closes after a press took something: one chat line with
-- what was taken. Nothing is saved but the panel's switch (mailCollectPanel).

local ADDON_NAME, ns = ...
local S = ns.Secret
local Style = ns.Style
local HEX = Style.HEX

local Mail = {}
ns.MailCollect = Mail

local ANSWER_WAIT = 3       -- seconds a take waits for the server's answer before the next press may go
local ROWS_SHOWN = 8

-- Order of the kinds (lower first). Pending sales carry no money yet.
local ORDER = { sold = 1, outbid = 2, won = 3, expired = 4, cancelled = 5 }
local KIND_TEXT = { sold = "sold", outbid = "outbid", won = "won", expired = "expired", cancelled = "cancelled" }

local function db() return ns.DB() end
local function Num(x) return type(x) == "number" and x == x and x or nil end

local open = false
local pending            -- { at } a take the server has not answered yet
local session = { letters = 0, money = 0, items = 0 }
local panel

local function Attachments(i)
    local max = Num(ATTACHMENTS_MAX_RECEIVE) or 16
    local n, first, firstID = 0, nil, nil
    for j = 1, max do
        local name, itemID, _, count = S.CallMulti(4, GetInboxItem, i, j)
        if name or itemID then
            n = n + (Num(count) or 1)
            first = first or j
            firstID = firstID or Num(itemID)
        end
    end
    return n, first, firstID
end

-- The auction letters to take, in order: { { index, kind, item, money, items,
-- firstItem, text } }. A letter with anything unknown is not in the list.
function Mail.List()
    local out = {}
    local n = Num(S.Call(GetInboxNumItems))
    if not n then return out end
    for i = 1, n do
        local _, _, sender, subject, money, cod, _, _, _, _, _, canReply = S.CallMulti(12, GetInboxHeaderInfo, i)
        money, cod = Num(money), Num(cod)
        if money and cod == 0 and (type(sender) == "string" or type(subject) == "string") then
            local text, kind, info = ns.Economy.DescribeMail(i)
            local status = kind == "auction" and type(info) == "table" and info.status or nil
            -- Expired, cancelled and outbid letters are known by their subject only,
            -- which a player can copy: take them only when the client says the letter
            -- can't be answered (the house's letters can't). Unknown skips the letter.
            -- Sold and won letters carry the house's invoice. [VERIFY] canReply on Forever.
            if ORDER[status] and (status == "sold" or status == "won" or canReply == false) then
                local items, firstItem, itemID = Attachments(i)
                if money > 0 or items > 0 then
                    out[#out + 1] = { index = i, kind = status, item = info.item, money = money, items = items,
                        firstItem = firstItem, itemID = itemID, text = text }
                end
            end
        end
    end
    table.sort(out, function(a, b)
        if ORDER[a.kind] ~= ORDER[b.kind] then return ORDER[a.kind] < ORDER[b.kind] end
        return a.index < b.index
    end)
    return out
end

local function FreeSlots()
    local fn = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
    if type(fn) ~= "function" then return nil end
    local free, known = 0, false
    for bag = 0, 4 do
        local n, family = S.CallMulti(2, fn, bag)
        n, family = Num(n), Num(family)
        -- Only plain bags take any item; a profession bag may refuse it.
        if n and family == 0 then free, known = free + n, true end
    end
    return known and free or nil
end

function Mail.IsOpen() return open end
function Mail.Busy() return pending ~= nil and GetTime() - pending.at < ANSWER_WAIT end

-- One press: the first letter of the list. Returns ok, message.
function Mail.Step()
    if not open then return false, "open your mailbox first." end
    if ns.InCombat() then return false, "not in combat." end
    if Mail.Busy() then return false, "waiting for the mailbox to answer the last letter: press again." end
    local row = Mail.List()[1]
    if not row then return false, "no Auction House letters left." end
    if row.items > 0 then
        local free = FreeSlots()
        if free == nil then return false, "your free bag space is not known: take it by hand." end
        if free <= 0 then return false, "your bags are full." end
    end
    local ok
    if type(AutoLootMailItem) == "function" then
        ok = pcall(AutoLootMailItem, row.index)
    elseif row.money > 0 and type(TakeInboxMoney) == "function" then
        ok = pcall(TakeInboxMoney, row.index)
    elseif row.firstItem and type(TakeInboxItem) == "function" then
        ok = pcall(TakeInboxItem, row.index, row.firstItem)
    end
    if not ok then return false, "the game did not take the letter." end
    pending = { at = GetTime() }
    -- Expired and cancelled auctions coming back: the Auction House queue may post them again.
    if (row.kind == "expired" or row.kind == "cancelled") and ns.AHQueue and row.itemID then ns.AHQueue.CameBack(row.itemID) end
    session.letters, session.money, session.items = session.letters + 1, session.money + row.money, session.items + row.items
    return true, "took " .. Mail.RowText(row, true) .. "."
end

-- Shortens a name to n characters, ending it with "...", so a row's status and
-- money always show: the name gives way first (Design QU-1). Never cuts inside
-- a multi-byte character.
local function Clip(text, n)
    if #text <= n then return text end
    local cut = n - 2
    while cut > 1 and (text:byte(cut + 1) or 0) >= 0x80 and text:byte(cut + 1) < 0xC0 do cut = cut - 1 end
    return text:sub(1, cut) .. "..."
end
Mail.Clip = Clip

-- The row fits about 24 characters before its money column.
local ROW_CHARS = 24

function Mail.RowText(row, plain)
    local what = (row.item and row.item ~= "") and row.item or "?"
    local parts = {}
    if row.money > 0 then parts[#parts + 1] = ns.Professions.Money(row.money) end
    if row.items > 0 then parts[#parts + 1] = row.items .. (row.items == 1 and " item" or " items") end
    local tail = #parts > 0 and (" (" .. table.concat(parts, ", ") .. ")") or ""
    if plain then return what .. ", " .. KIND_TEXT[row.kind] .. tail end
    return Clip(what, math.max(8, ROW_CHARS - 2 - #KIND_TEXT[row.kind])) .. HEX.muted .. "  " .. KIND_TEXT[row.kind] .. "|r",
        table.concat(parts, "  ")
end

-- The session's one chat line, when the mailbox closes after a take.
local function Summary()
    if session.letters == 0 then return end
    ns.Print(string.format("auction mail: %d %s taken%s%s.", session.letters, session.letters == 1 and "letter" or "letters",
        session.money > 0 and (", " .. ns.Professions.Money(session.money)) or "",
        session.items > 0 and (", " .. session.items .. (session.items == 1 and " item" or " items")) or ""))
    session = { letters = 0, money = 0, items = 0 }
end

---------------------------------------------------------------------------
-- The panel beside the mailbox (built the first time the mailbox opens)
---------------------------------------------------------------------------
local function Build()
    panel = Style.FloatFrame(ns.FRAME .. "MailPanel", 330, 300, { strata = "HIGH", escape = true })
    panel.bar = Style.FloatBar(panel, { page = "ah", title = "Auction mail", settings = "ah",
        hide = function() panel:Hide() end,
        hideTip = { "Hide", "Hides it until the mailbox opens again. Settings, Auction House turns it off for good." } })
    panel.summary = Style.Text(panel, "GameFontHighlightSmall")
    panel.summary:SetPoint("TOPLEFT", 14, -Style.FLOAT_BAR - 8)
    panel.summary:SetPoint("RIGHT", -14, 0)
    local holder = CreateFrame("Frame", nil, panel)
    holder:SetPoint("TOPLEFT", 10, -Style.FLOAT_BAR - 26)
    holder:SetPoint("BOTTOMRIGHT", -10, 70)
    panel.list = Style.List(holder, { labelWidth = 22, colWidths = { 96 } })
    panel.take = Style.Button(panel, "", 302, function()
        local _, msg = Mail.Step()
        panel.message = msg
        Mail.Refresh()
    end, "One press takes one letter: the first in the list, its money and its items. The next press takes the next, once "
        .. "the mailbox has answered. Letters with cash on delivery and letters from players are never taken here.",
        { title = "Take next", height = 26, kind = "send" })
    panel.take:SetPoint("BOTTOMLEFT", 14, 36)
    panel.note = Style.Text(panel, "GameFontDisableSmall")
    panel.note:SetPoint("BOTTOMLEFT", 14, 12)
    panel.note:SetPoint("RIGHT", -14, 0)
end

function Mail.Refresh()
    if not (panel and panel:IsShown()) then return end
    local rows = Mail.List()
    local money, items = 0, 0
    for _, r in ipairs(rows) do money, items = money + r.money, items + r.items end
    panel.bar:SetCount(#rows > 0 and tostring(#rows) or "")
    panel.summary:SetText(#rows == 0 and (HEX.good .. "No Auction House letters left.|r")
        or (HEX.white .. #rows .. (#rows == 1 and " letter|r" or " letters|r") .. HEX.muted .. "  ·  |r"
            .. (money > 0 and ns.Professions.Money(money) or "") .. (money > 0 and items > 0 and (HEX.muted .. "  ·  |r") or "")
            .. (items > 0 and (items .. (items == 1 and " item" or " items")) or "")))
    local list = {}
    for i, r in ipairs(rows) do
        if i > ROWS_SHOWN then
            list[#list + 1] = { text = HEX.muted .. "and " .. (#rows - ROWS_SHOWN) .. " more|r" }
            break
        end
        local text, col = Mail.RowText(r)
        list[#list + 1] = { label = i .. ".", text = text, cols = { col } }
    end
    panel.list:SetItems(list)
    local busy = Mail.Busy()
    local first = rows[1]
    panel.take:SetLabel(first and ("Take next: " .. ((first.item and first.item ~= "") and first.item or "?")) or (HEX.muted .. "Take next|r"))
    panel.take:SetEnabled(first ~= nil and not busy, busy and "Waiting for the mailbox to answer." or "No Auction House letters left.")
    panel.note:SetText(panel.message or (HEX.muted .. "Order: sold, outbid, won, expired, cancelled.|r"))
end

function Mail.Show()
    if not db().mailCollectPanel then return end
    if not panel then Build() end
    panel:ClearAllPoints()
    local host = MailFrame
    if host and host.IsShown and host:IsShown() then
        panel:SetPoint("TOPLEFT", host, "TOPRIGHT", 6, 0)
    else
        panel:SetPoint("RIGHT", UIParent, "RIGHT", -40, 0)
    end
    panel.message = nil
    panel:Show()
    Mail.Refresh()
end

function Mail.IsShown() return panel ~= nil and panel:IsShown() end
Mail.frame = function() return panel end

ns.RegisterModule("MailCollect", {
    defaults = { mailCollectPanel = true },
    events = { "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE" },
    onEvent = function(event)
        if event == "MAIL_SHOW" then
            open, pending = true, nil
            Mail.Show()
        elseif event == "MAIL_CLOSED" then
            open, pending = false, nil
            if panel then panel:Hide() end
            Summary()
        elseif event == "MAIL_INBOX_UPDATE" then
            pending = nil
            Mail.Refresh()
        end
    end,
})
