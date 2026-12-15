-- TALOD - Guild bank gifts: what members gave the guild's bank.
--
-- Two ways a guild keeps a bank, both recorded (D-1833):
--   window  the game's guild bank window. Its money log and item logs list
--           deposits as "who, what, how long ago". Read when the window is
--           open: the money log is asked for once per opening (one server
--           request, never repeated or retried), an item log only when the
--           game's own window has asked for it (the player opened that tab's
--           log). [VERIFY] whether WoW Forever has a guild bank window at all;
--           without one these calls are missing and nothing happens.
--   alt     a character the guild uses as its bank ("This character is the
--           guild bank", per character). Gold and items a guild member mails
--           it are recorded when the letter is taken (the game's take
--           functions are hooked, never called), and a trade is recorded when
--           it completes and this character gave nothing back (a swap or a
--           sale is not a gift).
--
-- Only members on your own roster count (a name the roster does not know is
-- not guessed at), never your own characters, never a COD or returned letter.
-- Nothing is sent anywhere: the records wait on this computer for the
-- end-of-day export once TALOBot reads them (a later step).
--
-- Data per guild (Guild.Data()): bank = { gifts = { { t, who, r, m | (i, n), c } },
-- taken = { [letter key] = time } }. t = when (the window's logs say "N hours
-- ago": an estimate to the hour, older ones to the day), who = the roster key,
-- r = "w" window / "m" mail / "t" trade, m = copper, i = item id, n = count,
-- c = the character that saw it (Store.Me()).

local ADDON_NAME, ns = ...
local S = ns.Secret
local Guild = ns.Guild

local Bank = {}
ns.GuildBank = Bank

local MAX_GIFTS = 3000
local TAKEN_KEEP = 31 * 86400     -- a letter lives 30 days: its "taken" mark a day more
local QUERY_GAP = 5                -- seconds between two money log requests (window reopened)
local HOUR = 3600
local DAY = 86400

local function db() return ns.DB() end
local function Num(v) v = S.Value(v) return type(v) == "number" and v or nil end
local function Str(v) v = S.Value(v) return type(v) == "string" and v ~= "" and v or nil end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
function Bank.Recording() return db().guildBankRecord == true end

-- Whether this character is the guild's bank (per character, per guild).
function Bank.IsAlt(g)
    g = g or Guild.Data()
    local me = ns.Store.Me()
    return g ~= nil and me ~= nil and type(g.bankAlts) == "table" and g.bankAlts[me] == true
end

function Bank.SetAlt(on)
    local g = Guild.Data()
    local me = ns.Store.Me()
    if not g or not me then return false end
    if type(g.bankAlts) ~= "table" then g.bankAlts = {} end
    g.bankAlts[me] = on and true or nil
    if next(g.bankAlts) == nil then g.bankAlts = nil end
    ns.Data.Changed("guild.bank")
    return true
end

---------------------------------------------------------------------------
-- Records
---------------------------------------------------------------------------
local function Store(g)
    if type(g.bank) ~= "table" then g.bank = {} end
    local b = g.bank
    if type(b.gifts) ~= "table" then b.gifts = {} end
    if type(b.taken) ~= "table" then b.taken = {} end
    return b
end

-- The roster key of a guild member, or nil: unknown names, your own
-- characters and members who left are not counted.
function Bank.Member(g, name)
    name = Str(name)
    if not name or not g then return nil end
    if ns.Economy and ns.Economy.IsOwn and ns.Economy.IsOwn(name) then return nil end
    local key = ns.GuildActivity and ns.GuildActivity.MemberKey(g, name) or Guild.FromFull(name)
    local m = key and g.members[key]
    if not m or m.missing then return nil end
    return key
end

local function ItemID(link)
    link = Str(link)
    return link and tonumber(link:match("item:(%d+)")) or nil
end

local function Add(g, rec)
    local b = Store(g)
    rec.c = ns.Store.Me()
    b.gifts[#b.gifts + 1] = rec
    if #b.gifts > MAX_GIFTS then
        local keep = {}
        for i = #b.gifts - MAX_GIFTS + 1, #b.gifts do keep[#keep + 1] = b.gifts[i] end
        b.gifts = keep
    end
    ns.Data.Changed("guild.bank")
    return rec
end

---------------------------------------------------------------------------
-- Route 1: the guild bank window's logs
---------------------------------------------------------------------------
-- "years, months, days, hours ago" -> a time. The game counts a month as
-- [VERIFY] 30 days; reads of one entry agree with each other either way.
local function Ago(now, years, months, days, hours)
    local h = ((((Num(years) or 0) * 12 + (Num(months) or 0)) * 30 + (Num(days) or 0)) * 24) + (Num(hours) or 0)
    return now - h * HOUR, h
end

-- How far apart two reads of one log line may place it: the log rounds down
-- to the hour (to the day once it says days).
local function Slack(hoursAgo) return hoursAgo < 24 and 2 * HOUR or 2 * DAY end

local function Sig(who, m, i, n)
    return who .. "|" .. (m and ("m" .. m) or ("i" .. tostring(i) .. "x" .. tostring(n)))
end

-- One pass over what the logs hold now. Each line is matched to at most one
-- window record of the same member and gift near its time; the rest are new.
-- A line read twice is one record, and two equal gifts an hour apart stay two.
function Bank.ReadLogs()
    if not Bank.Recording() then return 0 end
    local g = Guild.Data()
    if not g then return 0 end
    local now = time()
    local lines = {}
    if type(GetNumGuildBankMoneyTransactions) == "function" and type(GetGuildBankMoneyTransaction) == "function" then
        for i = 1, Num(S.Call(GetNumGuildBankMoneyTransactions)) or 0 do
            local kind, name, amount, y, mo, d, h = S.CallMulti(7, GetGuildBankMoneyTransaction, i)
            if Str(kind) == "deposit" and (Num(amount) or 0) > 0 then
                lines[#lines + 1] = { name = name, m = Num(amount), y = y, mo = mo, d = d, h = h }
            end
        end
    end
    if type(GetNumGuildBankTabs) == "function" and type(GetNumGuildBankTransactions) == "function"
        and type(GetGuildBankTransaction) == "function" then
        for tab = 1, Num(S.Call(GetNumGuildBankTabs)) or 0 do
            for i = 1, Num(S.Call(GetNumGuildBankTransactions, tab)) or 0 do
                local kind, name, link, count, _, _, y, mo, d, h = S.CallMulti(10, GetGuildBankTransaction, tab, i)
                local id = ItemID(link)
                if Str(kind) == "deposit" and id then
                    lines[#lines + 1] = { name = name, i = id, n = Num(count) or 1, y = y, mo = mo, d = d, h = h }
                end
            end
        end
    end
    if #lines == 0 then return 0 end
    local b = Store(g)
    -- The window records by gift, each usable once in this pass.
    local pool = {}
    for _, rec in ipairs(b.gifts) do
        if rec.r == "w" then
            local key = Sig(rec.who, rec.m, rec.i, rec.n)
            pool[key] = pool[key] or {}
            pool[key][#pool[key] + 1] = rec
        end
    end
    local used, added = {}, 0
    for _, line in ipairs(lines) do
        local who = Bank.Member(g, line.name)
        if who then
            local t, hoursAgo = Ago(now, line.y, line.mo, line.d, line.h)
            local best, gap
            for _, rec in ipairs(pool[Sig(who, line.m, line.i, line.n)] or {}) do
                local dt = math.abs(rec.t - t)
                if not used[rec] and dt <= Slack(hoursAgo) and (not gap or dt < gap) then best, gap = rec, dt end
            end
            if best then
                used[best] = true
            else
                local rec = Add(g, { t = t, who = who, r = "w", m = line.m, i = line.i, n = line.i and line.n or nil })
                used[rec] = true
                added = added + 1
            end
        end
    end
    return added
end

-- The window opened: ask once for the money log (the game's window asks for
-- the item logs itself when the player opens one), and read what is there.
local lastQuery = -math.huge
function Bank.Opened()
    if not Bank.Recording() then return end
    local now = GetTime()
    -- The money log's number is the client's own (its tab count + 1); without it, nothing is asked (hard rule 3).
    if now - lastQuery >= QUERY_GAP and type(QueryGuildBankLog) == "function" and type(MAX_GUILDBANK_TABS) == "number" then
        lastQuery = now
        pcall(QueryGuildBankLog, MAX_GUILDBANK_TABS + 1)
    end
    Bank.ReadLogs()
end

---------------------------------------------------------------------------
-- Route 2: the bank character's mail and trades
---------------------------------------------------------------------------
-- A letter's key: who, what, and when it expires (to the 10 minutes), so a
-- take clicked twice (bags full, slow server) is one gift.
local function LetterKey(index, part)
    local _, _, sender, subject, money, _, daysLeft = S.CallMulti(7, GetInboxHeaderInfo, index)
    local left = Num(daysLeft)
    local expires = left and math.floor((time() + left * DAY) / 600) or "?"
    return table.concat({ tostring(Str(sender)), tostring(Str(subject)), tostring(Num(money)), tostring(expires), part }, "|")
end

-- withMoney / withItem: what this take moves (item = attachment number, or
-- true for every attachment).
function Bank.Taking(index, withMoney, withItem)
    if type(index) ~= "number" or not Bank.Recording() then return 0 end
    local g = Guild.Data()
    if not g or not Bank.IsAlt(g) then return 0 end
    local _, _, sender, _, money, cod, _, itemCount, _, wasReturned = S.CallMulti(10, GetInboxHeaderInfo, index)
    if (Num(cod) or 0) > 0 or S.Value(wasReturned) == true then return 0 end
    local who = Bank.Member(g, sender)
    if not who then return 0 end
    local b = Store(g)
    local now, added = time(), 0
    local function Once(part, rec)
        local key = LetterKey(index, part)
        if b.taken[key] then return end
        b.taken[key] = now
        rec.t, rec.who, rec.r = now, who, "m"
        Add(g, rec)
        added = added + 1
    end
    if withMoney and (Num(money) or 0) > 0 then Once("m", { m = Num(money) }) end
    -- Attachment numbers only up to the client's own limit; without it, no attachment is read (hard rule 3).
    local max = type(ATTACHMENTS_MAX_RECEIVE) == "number" and ATTACHMENTS_MAX_RECEIVE or nil
    if withItem and max then
        local from, to = 1, max
        if type(withItem) == "number" then
            if withItem < 1 or withItem > max then return added end
            from, to = withItem, withItem
        end
        if (Num(itemCount) or max) > 0 then
            for j = from, to do
                local link = type(GetInboxItemLink) == "function" and S.Call(GetInboxItemLink, index, j) or nil
                local id = ItemID(link) or Num(select(2, S.CallMulti(2, GetInboxItem, index, j)))
                local count = Num(select(4, S.CallMulti(4, GetInboxItem, index, j)))
                if id and count and count > 0 then Once("i" .. j, { i = id, n = count }) end
            end
        end
    end
    -- Old "taken" marks: the letter is gone by now.
    for key, at in pairs(b.taken) do
        if now - at > TAKEN_KEEP then b.taken[key] = nil end
    end
    return added
end

local hooked = false
local function HookMail()
    if hooked or type(hooksecurefunc) ~= "function" then return end
    hooked = true
    if type(TakeInboxMoney) == "function" then hooksecurefunc("TakeInboxMoney", function(i) Bank.Taking(i, true, false) end) end
    if type(TakeInboxItem) == "function" then hooksecurefunc("TakeInboxItem", function(i, j) Bank.Taking(i, false, j or true) end) end
    if type(AutoLootMailItem) == "function" then hooksecurefunc("AutoLootMailItem", function(i) Bank.Taking(i, true, true) end) end
end

-- The trade window: who, and what each side has put in once someone accepts.
local trade
function Bank.TradeShow()
    local name, second = S.CallMulti(2, UnitName, "NPC")
    name = Str(name)
    trade = name and { name = Guild.FullName and Guild.FullName(name, Str(second)) or name } or nil
end

-- Slots 1..MAX_TRADABLE_ITEMS are traded; the last slot (the enchant slot) "will not be traded", so neither side's
-- item there counts. Without the client's own count, nothing is read and the trade is no gift (hard rule 3).
function Bank.TradeAccept()
    if not trade then return end
    if type(MAX_TRADABLE_ITEMS) ~= "number" then trade.offer = nil return end
    local t = { get = {}, gave = false }
    for i = 1, MAX_TRADABLE_ITEMS do
        if Str(S.Call(GetTradePlayerItemLink, i)) then t.gave = true end
        local id = ItemID(S.Call(GetTradeTargetItemLink, i))
        if id then
            t.get[#t.get + 1] = { i = id, n = Num(select(3, S.CallMulti(3, GetTradeTargetItemInfo, i))) or 1 }
        end
    end
    if (Num(S.Call(GetPlayerTradeMoney)) or 0) > 0 then t.gave = true end
    t.m = Num(S.Call(GetTargetTradeMoney)) or 0
    trade.offer = t
end

-- The game says the trade went through: a gift when this character gave nothing.
function Bank.TradeDone()
    local tr = trade
    trade = nil
    if not tr or not tr.offer or tr.offer.gave or not Bank.Recording() then return 0 end
    local g = Guild.Data()
    if not g or not Bank.IsAlt(g) then return 0 end
    local who = Bank.Member(g, tr.name)
    if not who then return 0 end
    local now, added = time(), 0
    if tr.offer.m > 0 then Add(g, { t = now, who = who, r = "t", m = tr.offer.m }) added = added + 1 end
    for _, it in ipairs(tr.offer.get) do
        Add(g, { t = now, who = who, r = "t", i = it.i, n = it.n })
        added = added + 1
    end
    return added
end

---------------------------------------------------------------------------
-- Reading
---------------------------------------------------------------------------
-- A member's gifts: copper given, items given (units), gifts, last time.
function Bank.Totals(full, g)
    g = g or Guild.Data()
    local out = { money = 0, items = 0, gifts = 0 }
    local b = g and g.bank
    for _, rec in ipairs(b and b.gifts or {}) do
        if rec.who == full then
            out.gifts = out.gifts + 1
            if rec.m then out.money = out.money + rec.m else out.items = out.items + (rec.n or 1) end
            if not out.last or rec.t > out.last then out.last = rec.t end
        end
    end
    return out
end

-- Every gift kept for this guild, oldest first (a copy of the list).
function Bank.Gifts(g)
    g = g or Guild.Data()
    local out = {}
    for i, rec in ipairs(g and g.bank and g.bank.gifts or {}) do out[i] = rec end
    return out
end

---------------------------------------------------------------------------
-- Module
---------------------------------------------------------------------------
-- The engine's interaction type for the guild bank (Enum.PlayerInteractionType.GuildBanker).
local GUILD_BANKER = 10

local function OnEvent(event, ...)
    if event == "GUILDBANKFRAME_OPENED" then
        Bank.Opened()
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
        local kind = Num(...)
        local want = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.GuildBanker or GUILD_BANKER
        if kind == want then Bank.Opened() end
    elseif event == "GUILDBANKLOG_UPDATE" then
        Bank.ReadLogs()
    elseif event == "TRADE_SHOW" then
        Bank.TradeShow()
    elseif event == "TRADE_ACCEPT_UPDATE" then
        Bank.TradeAccept()
    elseif event == "UI_INFO_MESSAGE" then
        local _, msg = ...
        msg = Str(msg)
        if msg and type(ERR_TRADE_COMPLETE) == "string" and msg == ERR_TRADE_COMPLETE then Bank.TradeDone() end
    end
end

ns.RegisterModule("GuildBank", {
    defaults = { guildBankRecord = false },
    init = HookMail,
    events = { "GUILDBANKFRAME_OPENED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "GUILDBANKLOG_UPDATE", "TRADE_SHOW",
        "TRADE_ACCEPT_UPDATE", "UI_INFO_MESSAGE" },
    onEvent = OnEvent,
})
