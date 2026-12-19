-- TALOD - small helpers shared by every window.
--
-- Copy: addons cannot write the clipboard, so "copy" means the text in a box,
-- selected, for the player's own Ctrl+C. One popup serves every caller (guild
-- names, the Credits page's Discord invite and donation name).
--
-- Bags: every module that reads your bags goes through Utils.BagIDs /
-- EachBagSlot / ScanBags, so all of them see the same bags as the game and
-- as bag addons. On the newer engine (Forever) the reagent bag is bag 5
-- (Enum.BagIndex.ReagentBag); bag UIs such as EllesmereUIBags show it and
-- merge every stack of an item into one button with the total. On Classic
-- Era bag 5 is the first bank bag, so it counts only where the client names
-- a reagent bag. Counts are summed over every slot, so they match a merged
-- button; the slot list keeps where each stack really is (a merged button
-- hands only one of them to a mail or trade).

local ADDON_NAME, ns = ...
local Style = ns.Style
local S = ns.Secret

local Utils = {}
ns.Utils = Utils

-- A count and its noun: "0 recipes", "1 recipe", "2 recipes" (many: the plural
-- when it is not the noun and "s"; shown: the count as written, e.g. 1,234).
-- PluralWord: the noun alone, for a count printed elsewhere (string.format).
function Utils.PluralWord(n, one, many) return n == 1 and one or (many or (one .. "s")) end
-- A count that is not a number (nil, a hidden value) reads as the unknown mark: "? recipes".
function Utils.Plural(n, one, many, shown)
    if shown == nil and type(n) ~= "number" then return tostring(ns.UNKNOWN or "?") .. " " .. (many or (one .. "s")) end
    return tostring(shown or n) .. " " .. Utils.PluralWord(n, one, many)
end
ns.Plural, ns.PluralWord = Utils.Plural, Utils.PluralWord

StaticPopupDialogs[ns.POPUP .. "COPY"] = {
    -- The second %s: Utils.Copy's optional lines under it ("" without).
    text = "Ctrl+C copies the %s, Escape closes.%s",
    button1 = CLOSE or "Close",
    hasEditBox = true,
    editBoxWidth = 260,
    OnShow = function(self, data)
        local box = self.editBox or (self.GetEditBox and self:GetEditBox())
        if not box then return end
        -- The game's popup caps its box at 255 letters: a longer text (the
        -- session export) would be cut, and the put-back below would never
        -- match. 0 = no cap, for this showing only. [VERIFY] copybig: a box
        -- of several hundred KB stays responsive.
        if type(data) == "string" and #data > 255 and box.SetMaxLetters then
            box:SetMaxLetters(0)
            self.copyUncapped = true
        end
        box:SetText(data or "")
        box:SetFocus()
        box:HighlightText()
    end,
    OnHide = function(self)
        if not self.copyUncapped then return end
        self.copyUncapped = nil
        local box = self.editBox or (self.GetEditBox and self:GetEditBox())
        if box and box.SetMaxLetters then box:SetMaxLetters(255) end
    end,
    EditBoxOnEnterPressed = function(self) self:GetParent():Hide() end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    EditBoxOnTextChanged = function(self, data)
        -- Typing over it puts the text back, so a stray key never copies the wrong text.
        if data and self:GetText() ~= data then self:SetText(data) self:HighlightText() end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
}

---------------------------------------------------------------------------
-- Sorting big lists
---------------------------------------------------------------------------
-- table.sort with a Lua comparator makes one Lua call per comparison:
-- thousands of items (every ladder, every recruit) are a long step that
-- background work cannot pause in. SortBy sorts by a text key in one C
-- call instead; equal keys keep their order.
local NUM_SPAN = 1e12           -- copper and times fit; beyond is clamped

-- Text whose byte order is the numeric order (desc: high first). Two
-- decimals; nil and NaN count as the lowest.
function Utils.NumKey(v, desc)
    v = tonumber(v)
    if not v or v ~= v then v = -NUM_SPAN end
    if v > NUM_SPAN then v = NUM_SPAN elseif v < -NUM_SPAN then v = -NUM_SPAN end
    if desc then v = -v end
    return string.format("%016.2f", v + NUM_SPAN)
end

-- keyOf(item) -> a string key; nil or ns.UNKNOWN sorts last, whichever way
-- the keys run (a hidden value is never ranked as small or large).
local LAST = "\255\255"
-- An item link's item level (detailed when the client has it), nil unknown.
function Utils.ItemLevel(link)
    if type(link) ~= "string" then return nil end
    local fn = (C_Item and C_Item.GetDetailedItemLevelInfo) or GetDetailedItemLevelInfo
    if type(fn) == "function" then
        local ok, ilvl = pcall(fn, link)
        if ok and type(ilvl) == "number" and ilvl > 0 then return ilvl end
    end
    local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if type(info) == "function" then
        local ok, _, _, _, ilvl = pcall(info, link)
        if ok and type(ilvl) == "number" and ilvl > 0 then return ilvl end
    end
    return nil
end

-- The keys sorted in pieces with step() between them (a background job's
-- Data.Step): runs of RUN keys each sorted, then merged pairwise. The keys
-- are unique (the index is in them), so the order is the same as one sort.
-- less (optional): a comparator that orders every pair (no two equal), as
-- table.sort's; without it the keys are compared with <.
local RUN, MERGE_STEP = 64, 256
local function SortInSteps(keys, step, less)
    local n = #keys
    local slice = {}
    for lo = 1, n, RUN do
        local hi = math.min(lo + RUN - 1, n)
        for i = lo, hi do slice[i - lo + 1] = keys[i] end
        for i = #slice, hi - lo + 2, -1 do slice[i] = nil end
        table.sort(slice, less)
        for i = lo, hi do keys[i] = slice[i - lo + 1] end
        step()
    end
    local src, dst, width, moved = keys, {}, RUN, 0
    while width < n do
        for lo = 1, n, 2 * width do
            local mid, hi = math.min(lo + width - 1, n), math.min(lo + 2 * width - 1, n)
            local i, j, k = lo, mid + 1, lo
            while i <= mid or j <= hi do
                if j > hi or (i <= mid and (less and not less(src[j], src[i]) or (not less and src[i] <= src[j]))) then
                    dst[k], i = src[i], i + 1
                else
                    dst[k], j = src[j], j + 1
                end
                k, moved = k + 1, moved + 1
                if moved % MERGE_STEP == 0 then step() end
            end
        end
        src, dst, width = dst, src, width * 2
    end
    return src
end

-- Unique keys sorted in pieces with step() between them (any pause: a
-- background digest's coroutine.yield); the order of one table.sort.
-- Returns the sorted list (a new table).
function Utils.SortPieces(keys, step, less) return SortInSteps(keys, step, less) end

-- list sorted by less (a comparator that orders every pair, as table.sort's)
-- in a background job, with Data.Step between pieces: the same order as one
-- table.sort, which it is outside a job. Returns the sorted list (a new table
-- when sorted in steps).
function Utils.SortInSteps(list, less)
    local D = ns.Data
    if not (D and D.InJob and D.InJob()) or #list <= RUN then
        table.sort(list, less)
        return list
    end
    return SortInSteps(list, D.Step, less)
end

-- Code points the session export may not carry in any field: control (Cc),
-- format (Cf: soft hyphen, zero-width and bidi marks, tags), the line and
-- paragraph separators U+2028 / U+2029, the default-ignorable characters
-- (fillers, variation selectors) and every space other than U+0020 (Zs).
-- They look like nothing or like a space, so a name holding one could pass
-- for another. One list for the whole export: free text gets a space, a name
-- or realm holding one is left out and counted.
local FORMAT_RANGES = {
    { 0x00A0, 0x00A0 }, { 0x00AD, 0x00AD }, { 0x034F, 0x034F }, { 0x0600, 0x0605 }, { 0x061C, 0x061C },
    { 0x06DD, 0x06DD }, { 0x070F, 0x070F }, { 0x0890, 0x0891 }, { 0x08E2, 0x08E2 }, { 0x115F, 0x1160 },
    { 0x1680, 0x1680 }, { 0x17B4, 0x17B5 }, { 0x180B, 0x180F }, { 0x2000, 0x200F }, { 0x2028, 0x202F },
    { 0x205F, 0x206F }, { 0x3000, 0x3000 }, { 0x3164, 0x3164 }, { 0xFE00, 0xFE0F }, { 0xFEFF, 0xFEFF },
    { 0xFFA0, 0xFFA0 }, { 0xFFF0, 0xFFFB }, { 0x110BD, 0x110BD }, { 0x110CD, 0x110CD }, { 0x13430, 0x1343F },
    { 0x1BCA0, 0x1BCA3 }, { 0x1D173, 0x1D17A }, { 0xE0000, 0xE0FFF },
}
function Utils.FormatChar(cp)
    if cp < 32 or (cp >= 127 and cp <= 159) then return true end
    if cp < 160 then return false end
    -- The common letters in between (CJK, Hangul syllables) skip the list.
    if (cp >= 0x4E00 and cp <= 0x9FFF) or (cp >= 0xAC00 and cp <= 0xD7A3) then return false end
    for _, r in ipairs(FORMAT_RANGES) do
        if cp < r[1] then return false end
        if cp <= r[2] then return true end
    end
    return false
end

-- No time in a session export is older than 2024-01-01 00:00 UTC (the
-- receiving side refuses one): a row or record before it comes from a clock
-- set wrong, and is left out and counted, never moved.
Utils.EXPORT_FLOOR = 1704067200

-- Combining marks (U+0300-036F, 1AB0-1AFF, 1DC0-1DFF, 20D0-20FF, FE20-FE2F).
-- The receiving side compares names after Unicode normalization, which Lua
-- cannot do: a name holding one is left out and counted, never guessed.
function Utils.CombiningMark(cp)
    return (cp >= 0x300 and cp <= 0x36F) or (cp >= 0x1AB0 and cp <= 0x1AFF) or (cp >= 0x1DC0 and cp <= 0x1DFF)
        or (cp >= 0x20D0 and cp <= 0x20FF) or (cp >= 0xFE20 and cp <= 0xFE2F)
end

-- Removes entries from list until at most keep are left, each time the one
-- with the oldest at (the first of equals). A list refreshed in place is not
-- in time order: trimming from the front would drop what was just refreshed.
function Utils.TrimOldest(list, keep)
    while #list > keep do
        local at, old = 1, nil
        for i, x in ipairs(list) do
            local t = type(x) == "table" and tonumber(x.at) or -math.huge
            if old == nil or t < old then at, old = i, t end
        end
        table.remove(list, at)
    end
end

-- a < b by bytes. Lua's < on strings follows the client's collation (strcoll):
-- "abe" before "Zed", accents moved, a different order per locale. Text that
-- must come out the same on every client (an export, a checksum) sorts with
-- this. Four bytes a turn: keys there often share a long prefix.
local byte = string.byte
function Utils.ByteLess(a, b)
    if a == b then return false end
    local la, lb = #a, #b
    local n = la < lb and la or lb
    local i = 1
    while i + 3 <= n do
        local a1, a2, a3, a4 = byte(a, i, i + 3)
        local b1, b2, b3, b4 = byte(b, i, i + 3)
        if a1 ~= b1 then return a1 < b1 end
        if a2 ~= b2 then return a2 < b2 end
        if a3 ~= b3 then return a3 < b3 end
        if a4 ~= b4 then return a4 < b4 end
        i = i + 4
    end
    while i <= n do
        local x, y = byte(a, i), byte(b, i)
        if x ~= y then return x < y end
        i = i + 1
    end
    return la < lb
end

-- step (optional): true (Data.Step), or a function called between pieces of
-- the work in a background job, for lists of thousands. Data.Step outside a
-- job never pauses, so then one plain sort is used.
-- bytes (optional): true compares the keys by bytes (Utils.ByteLess), the
-- same order on every client; without it Lua's < (the client's collation).
function Utils.SortBy(list, keyOf, step, bytes)
    local keyLess = bytes and Utils.ByteLess or nil
    local keys, byKey = {}, {}
    local D = ns.Data
    if step == true then step = D and D.Step or nil end
    if step and D and step == D.Step and D.InJob and not D.InJob() then step = nil end
    if step then
        -- In steps: the keys and the places sorted together (no joined
        -- string and lookup entry per item: thousands of them were garbage
        -- enough for a collector pause inside a step). Same order.
        local K, order = {}, {}
        for i, item in ipairs(list) do
            -- keyOf may read an item's statistics: a pause every 16.
            if i % 16 == 0 then step() end
            local key = keyOf(item)
            if key == nil or key == ns.UNKNOWN then key = LAST else key = tostring(key) end
            K[i], order[i] = key, i
        end
        local function less(a, b)
            local ka, kb = K[a], K[b]
            if ka ~= kb then
                if keyLess then return keyLess(ka, kb) end
                return ka < kb
            end
            return a < b
        end
        order = SortInSteps(order, step, less)
        local items = {}
        for i, at in ipairs(order) do
            if i % 512 == 0 then step() end
            items[i] = list[at]
        end
        -- Put back in one go: the list is never seen half in the new order.
        for i, item in ipairs(items) do list[i] = item end
        return list
    end
    for i, item in ipairs(list) do
        if step and i % 64 == 0 then step() end
        local key = keyOf(item)
        if key == nil or key == ns.UNKNOWN then key = LAST else key = tostring(key) end
        local k = key .. "\1" .. string.format("%07d", i)
        keys[i], byKey[k] = k, item
    end
    if step then keys = SortInSteps(keys, step, keyLess) else table.sort(keys, keyLess) end
    for i, k in ipairs(keys) do list[i] = byKey[k] end
    return list
end

-- what: the word in "Ctrl+C copies the <what>" ("name", "invite link", ...).
-- extra: optional plain lines shown under it (the /ginvite step shows the
-- conversation there), never in the box that is copied.
function Utils.Copy(text, what, extra)
    if type(text) ~= "string" or text == "" then return false end
    if type(StaticPopup_Show) ~= "function" then
        ns.Print(text)
        return true
    end
    extra = (type(extra) == "string" and extra ~= "") and ("\n\n" .. extra) or ""
    local box = StaticPopup_Show(ns.POPUP .. "COPY", what or "text", extra, text)
    -- The game's popup shares the DIALOG strata with TALOD's windows: raised,
    -- so the box is never drawn under the window that opened it.
    if box and box.Raise then box:Raise() end
    return true
end

-- A Style button that opens the copy box. getText: a string, or a function
-- returning one (nil: nothing to copy, the click does nothing).
-- The Loot page's item menu (Where from?, Link in chat, Try on, Wishlist)
-- for an item row on another page: a list's opts.menu returns it. nil while
-- the Loot page is not loaded (its files need a game restart): the row's
-- right-click then does what it did before. item: an id or an item link.
function Utils.LootMenu(owner, item)
    local L = ns.Loot
    if not (L and L.ItemMenu) then return nil end
    local id = type(item) == "number" and item or (type(item) == "string" and tonumber(item:match("item:(%d+)")))
    if not id then return nil end
    return L.ItemMenu(owner, id)
end

function Utils.CopyButton(parent, label, width, getText, what, tooltip)
    return Style.Button(parent, label, width, function()
        local text = getText
        if type(getText) == "function" then text = getText() end
        Utils.Copy(text, what)
    end, tooltip or "Shows it ready to copy (Ctrl+C): the game cannot put text on the clipboard itself.")
end

---------------------------------------------------------------------------
-- Bags
---------------------------------------------------------------------------
local function Num(x) return type(x) == "number" and x == x and x or nil end

local function ContainerAPI()
    local C = C_Container
    return (C and C.GetContainerNumSlots) or GetContainerNumSlots, (C and C.GetContainerItemLink) or GetContainerItemLink
end

-- The reagent bag's ID on this client, or nil (Classic Era has none).
function Utils.ReagentBag()
    local idx = Enum and Enum.BagIndex
    return idx and Num(idx.ReagentBag) or nil
end

-- Bag IDs you carry: backpack and bags, plus the reagent bag unless
-- which == "general" (free space for loot, gear: the reagent bag holds
-- only reagents).
function Utils.BagIDs(which)
    local out = {}
    local last = Num(NUM_BAG_SLOTS) or 4
    for bag = 0, last do out[#out + 1] = bag end
    -- Only a reagent bag past the carried ones: an index inside 0..last would
    -- count that bag twice.
    local reagent = Utils.ReagentBag()
    if reagent and reagent > last and which ~= "general" then out[#out + 1] = reagent end
    return out
end

-- Units in one slot (1 when the game does not say), and whether the game said.
function Utils.SlotCount(bag, slot)
    local info = C_Container and C_Container.GetContainerItemInfo
    local n
    if type(info) == "function" then
        local t = S.Value(S.Call(info, bag, slot))
        n = type(t) == "table" and Num(S.Value(t.stackCount)) or nil
    elseif type(GetContainerItemInfo) == "function" then
        n = Num(select(2, S.CallMulti(2, GetContainerItemInfo, bag, slot)))
    end
    if n then return n, true end
    return 1, false
end

-- fn(bag, slot, link) for every item you carry (which: see BagIDs), or in
-- the bags of a list of bag IDs the client named (Holdings: the bank).
function Utils.EachBagSlot(fn, which)
    local numSlots, itemLink = ContainerAPI()
    if type(numSlots) ~= "function" or type(itemLink) ~= "function" then return end
    for _, bag in ipairs(type(which) == "table" and which or Utils.BagIDs(which)) do
        for slot = 1, Num(S.Call(numSlots, bag)) or 0 do
            local link = S.Call(itemLink, bag, slot)
            if type(link) == "string" then fn(bag, slot, link) end
        end
    end
end

-- { [itemID] = { n = total, link, slots = { { bag, slot, n } } } }: every
-- stack of an item summed, the way a merging bag UI shows it.
function Utils.ScanBags(which)
    local out = {}
    Utils.EachBagSlot(function(bag, slot, link)
        local id = tonumber(link:match("item:(%d+)"))
        if not id then return end
        local n = Utils.SlotCount(bag, slot)
        local e = out[id]
        if not e then
            e = { n = 0, link = link, slots = {} }
            out[id] = e
        elseif not ns.LinkNamed(e.link) and ns.LinkNamed(link) then
            e.link = link   -- a named link to show when one slot has it (a cold cache reads some without)
        end
        e.n = e.n + n
        e.slots[#e.slots + 1] = { bag = bag, slot = slot, n = n }
    end, which)
    return out
end

-- Whether the item in one slot is bound to you: true / false, nil when the
-- game does not say. The item's template only says how it binds; a
-- bind-on-equip item you wore once is bound, and only a vendor takes it.
function Utils.SlotBound(bag, slot)
    local isBound = C_Item and C_Item.IsBound
    local IL = ItemLocation
    if type(isBound) ~= "function" or type(IL) ~= "table" or type(IL.CreateFromBagAndSlot) ~= "function" then return nil end
    local ok, loc = pcall(IL.CreateFromBagAndSlot, IL, bag, slot)
    if not ok or not loc then return nil end
    local b = S.Call(isBound, loc)
    if type(b) == "boolean" then return b end
    return nil
end

-- Whether this client can say if a bag item is bound (Classic Era cannot).
function Utils.CanTellBound()
    local IL = ItemLocation
    return C_Item ~= nil and type(C_Item.IsBound) == "function" and type(IL) == "table"
        and type(IL.CreateFromBagAndSlot) == "function"
end

-- How many of an item you carry (bags and reagent bag). The game's own
-- count when it is higher than the scan (a bag the scan does not know).
function Utils.ItemCount(id)
    local bags = ns.Data and ns.Data.Bags() or Utils.ScanBags()
    local n = bags[id] and bags[id].n or 0
    local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
    local game = type(fn) == "function" and Num(S.Call(fn, id)) or nil
    return math.max(n, game or 0)
end

---------------------------------------------------------------------------
-- Chat links to a place: a chat line that names a page or a Settings
-- section ends with a link that opens it. Only where the client has the
-- addon link type (its own handler knows "addon:" links, so a click on one
-- never reaches the item tooltip, which would refuse an unknown link);
-- elsewhere the line stays as it was. The click opens a TALOD page only,
-- never the chat box.
---------------------------------------------------------------------------
function Utils.LinksSupported()
    return type(LinkTypes) == "table" and LinkTypes.addon ~= nil and type(SetItemRef) == "function"
        and type(hooksecurefunc) == "function"
end

-- route: page[/tab][#view] (as Nav.Go), e.g. "settings/data", "prof/profit".
-- Returns " [label]" as a link, or "" without addon links.
function Utils.PlaceLink(route, label)
    if not Utils.LinksSupported() then return "" end
    return " " .. Style.HEX.accent .. "|Haddon:" .. ns.NAME .. ":go:" .. route .. "|h[" .. label .. "]|h|r"
end

-- A link that runs one of the addon's own actions when clicked (a list
-- printed to chat, say): Utils.LINK_ACTIONS[key] = fn. "" without addon links.
Utils.LINK_ACTIONS = {}
function Utils.ActionLink(key, label)
    if not Utils.LinksSupported() then return "" end
    return " " .. Style.HEX.accent .. "|Haddon:" .. ns.NAME .. ":do:" .. key .. "|h[" .. label .. "]|h|r"
end

function Utils.RunLinkAction(key)
    local fn = Utils.LINK_ACTIONS[key]
    if type(fn) ~= "function" then return false end
    fn()
    return true
end

function Utils.OpenRoute(route)
    local base, view = tostring(route):match("^([^#]*)#?(.*)$")
    local page, tab = base:match("^([^/]+)/?(.*)$")
    if not page or not (ns.Nav and ns.Nav.Go) then return false end
    return ns.Nav.Go(page, tab ~= "" and tab or nil, view ~= "" and view or nil)
end

local linksHooked = false
function Utils.HookLinks()
    if linksHooked or not Utils.LinksSupported() then return false end
    linksHooked = true
    local prefix = "addon:" .. ns.NAME .. ":go:"
    local doPrefix = "addon:" .. ns.NAME .. ":do:"
    -- After the game's own handler: a hook taints nothing, and a modified
    -- click (Shift puts the link into an open chat box) is left to the game.
    hooksecurefunc("SetItemRef", function(link)
        if type(link) ~= "string" then return end
        if link:sub(1, #doPrefix) == doPrefix then
            if IsModifiedClick and IsModifiedClick() then return end
            ns.SafeCall(Utils.RunLinkAction, link:sub(#doPrefix + 1))
            return
        end
        if link:sub(1, #prefix) ~= prefix then return end
        if IsModifiedClick and IsModifiedClick() then return end
        ns.SafeCall(Utils.OpenRoute, link:sub(#prefix + 1))
    end)
    return true
end
Utils.HookLinks()
