-- TALOD - Holdings: what each character holds in its bags, bank and mailbox,
-- saved for TALOA's Portfolio (the value of what you own beside your live
-- listings). TALOD only records it; nothing here is shown in game.
--
-- Saved per character: TALODDB.holdings[char] = { v = 1,
--   bags = { t, i, b }, bank = { t, i, b }, mail = { t, i, more } }
--   t    = when that part was read (time()); a part never read is absent
--   i    = { [itemID] = units } every stack of an item summed
--   b    = { [itemID] = units } of those, the ones bound to you (bags and
--          bank, only where the client can tell: absent on Classic Era)
--   more = letters the mailbox did not show (the game shows the first 50)
-- Each part is replaced whole when it is read, never merged:
--   bags: at logout and /reload (PLAYER_LOGOUT), and when the bank or the
--         mailbox closes (bags 0..NUM_BAG_SLOTS and the reagent bag);
--   bank: while the bank is open (BANKFRAME_OPENED, then
--         PLAYERBANKSLOTS_CHANGED / BAG_UPDATE_DELAYED, registered only until
--         BANKFRAME_CLOSED): BANK_CONTAINER and bags NUM_BAG_SLOTS + 1 ..
--         NUM_BAG_SLOTS + NUM_BANKBAGSLOTS; a client that does not name all
--         three is never asked for the bank;
--   mail: each MAIL_INBOX_UPDATE: the craft tracker's read of the open
--         mailbox, whole (CraftTrack.OnInbox hands it over: one read, not two).
-- Contract: TALOA's TC22 holdings contract (TALOA reads it; the save is the interface).

local ADDON_NAME, ns = ...
local S = ns.Secret

local H = {}
ns.Holdings = H
H.V = 1

local function Num(x) return type(x) == "number" and x == x and x or nil end
local function db() return ns.DB() end

local function Store()
    if type(db().holdings) ~= "table" then db().holdings = {} end
    return db().holdings
end

local function Mine()
    local key = ns.Gear.CharKey()
    if not key then return nil end
    local s = Store()
    local h = s[key]
    if type(h) ~= "table" then h = {} s[key] = h end
    h.v = H.V
    return h
end

function H.Get(charKey)
    local s = db().holdings
    local h = type(s) == "table" and s[charKey or ns.Gear.CharKey() or ""]
    return type(h) == "table" and h or nil
end

-- The bank's bag IDs as the client names them, or nil (never guessed: a
-- client call takes only values the client itself names).
function H.BankBagIDs()
    local main, carried, extra = Num(BANK_CONTAINER), Num(NUM_BAG_SLOTS), Num(NUM_BANKBAGSLOTS)
    if not (main and carried and extra) then return nil end
    local out = { main }
    for bag = carried + 1, carried + extra do out[#out + 1] = bag end
    return out
end

-- { i, b } over the bags `which` (Utils.EachBagSlot's which, or a list of bag IDs).
local function Read(which)
    local items, bound = {}, nil
    local tell = ns.Utils.CanTellBound()
    if tell then bound = {} end
    ns.Utils.EachBagSlot(function(bag, slot, link)
        local id = tonumber(link:match("item:(%d+)"))
        if not id then return end
        local n = ns.Utils.SlotCount(bag, slot)
        items[id] = (items[id] or 0) + n
        if tell and ns.Utils.SlotBound(bag, slot) then bound[id] = (bound[id] or 0) + n end
    end, which)
    if bound and not next(bound) then bound = nil end
    return items, bound
end

function H.ReadBags()
    local h = Mine()
    if not h then return end
    local i, b = Read()
    h.bags = { t = time(), i = i, b = b }
end

local bankOpen = false
function H.ReadBank()
    local ids = bankOpen and H.BankBagIDs()
    local h = ids and Mine()
    if not h then return end
    local i, b = Read(ids)
    h.bank = { t = time(), i = i, b = b }
end

-- mail: { [itemID] = { a, o } } as CraftTrack.ReadInbox gives it.
function H.FromInbox(mail)
    local h = type(mail) == "table" and Mine()
    if not h then return end
    local i = {}
    for id, c in pairs(mail) do
        local n = (Num(c.a) or 0) + (Num(c.o) or 0)
        if n > 0 then i[id] = n end
    end
    local shown, total = S.CallMulti(2, GetInboxNumItems)
    shown, total = Num(shown), Num(total)
    h.mail = { t = time(), i = i, more = (shown and total and total > shown) and (total - shown) or nil }
end

-- Bank and bag changes matter only while the bank is open: they are
-- registered on its own frame then, and dropped when it closes (a handler on
-- every bag change of the session costs each one an allocation).
local bankFrame
local BANK_EVENTS = { "PLAYERBANKSLOTS_CHANGED", "BAG_UPDATE_DELAYED" }
local function WatchBank(on)
    if on and not bankFrame then
        bankFrame = CreateFrame("Frame")
        bankFrame:SetScript("OnEvent", function() ns.SafeCall(H.ReadBank) end)
    end
    if not bankFrame then return end
    for _, event in ipairs(BANK_EVENTS) do
        if on then ns.RegisterEventSafe(bankFrame, event) else pcall(bankFrame.UnregisterEvent, bankFrame, event) end
    end
end

-- No default: a default would put an empty table in the save before the store
-- registry runs, which then reads it as an unversioned store and logs an update
-- (D-2006). The store is made on its first write, like lootSim.
ns.RegisterModule("Holdings", {
    events = { "PLAYER_LOGOUT", "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "MAIL_CLOSED" },
    onEvent = function(event)
        if event == "PLAYER_LOGOUT" then
            H.ReadBags()
        elseif event == "BANKFRAME_OPENED" then
            bankOpen = true
            WatchBank(true)
            H.ReadBank()
        elseif event == "BANKFRAME_CLOSED" then
            if bankOpen then H.ReadBags() end
            bankOpen = false
            WatchBank(false)
        elseif event == "MAIL_CLOSED" then
            H.ReadBags()
        end
    end,
})

H.IsBankOpen = function() return bankOpen end
