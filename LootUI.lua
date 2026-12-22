-- TALOD - the Loot page: For you (Overview, All upgrades), Journal (dungeons
-- and raids: each boss a heading with its drops under it), Open world (zones,
-- rares to hunt, mobs, gear quests) and Wishlist; the Loot search in the
-- title bar with a results view, and one item detail pane shared by every tab.
--
-- Game first: names, icons and quality come from the client when it has the
-- item (asked for only for what is on screen), TALOD's own data before that.
-- Unknown is never safe: a gain nothing can tell (Loot.Gain: simulated, or
-- "≈" estimated from your stat weights until simulated) is "?", a chance
-- nobody published is "?" and the row stays in the list. Nothing here loots, rolls, equips or chats: a map marker
-- is one click = one waypoint, the Auction House search one click = one
-- search while the Auction House is open, Try on never in combat.
--
-- Loot.lua (data access + core) is guarded everywhere: the page still opens
-- with what exists.

local ADDON_NAME, ns = ...
local S = ns.Secret
local Style = ns.Style
local COLORS, HEX = Style.COLORS, Style.HEX
local Data = ns.Data

local UI = {}
ns.LootUI = UI

local PAD, GAP = 12, 8
local PANE_W, PANE_W_INST = 270, 250
local DROP_H, COMPACT_H = Style.ITEM_ROW_H or 44, Style.ITEM_ROW_COMPACT_H or 38
local frame
local views = {}

-- view: overview / upgrades (For you), journal / instance (Journal), world,
-- wishlist, results (the search's full list, over the tab it was opened from).
local state = { view = "overview", kind = "dungeon", chip = "all", slot = "all", source = "all", find = "",
    camp = {}, back = nil }
UI.state = state

local TAB_OF = { overview = "foryou", upgrades = "foryou", journal = "journal", instance = "journal", world = "world",
    wishlist = "wishlist" }

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local function L() return ns.Loot end
local function Muted(s) return HEX.muted .. tostring(s) .. "|r" end
local function White(s) return HEX.white .. tostring(s) .. "|r" end
local function Unknown(s) return ns.UnknownText(s) end

-- A Loot accessor's result, or a fallback when the function is missing.
local function Call(name, ...)
    local lt = L()
    local fn = lt and lt[name]
    if type(fn) ~= "function" then return nil end
    return fn(...)
end

local function List(name, ...)
    local v = Call(name, ...)
    return type(v) == "table" and v or {}
end

-- Is a drop row of this faction side shown to this character (Loot.SideShown: your faction's rows,
-- both on a cross-faction class, unknown faction or "Both factions")? Without the core: yes.
local function SideShown(side)
    if side == nil then return true end
    local v = Call("SideShown", side)
    return v ~= false
end
UI.SideShown = SideShown

-- Loot.Drops rows this character is shown (the other faction's rows left out, see SideShown).
-- A new list only when something is left out: the memo's rows are never changed.
local function DropList(kind, id)
    local rows = List("Drops", kind, id)
    for i = 1, #rows do
        if not SideShown(rows[i].side) then
            local out = {}
            for _, r in ipairs(rows) do if SideShown(r.side) then out[#out + 1] = r end end
            return out
        end
    end
    return rows
end
UI.DropList = DropList

-- A saved setting (core's defaults); nil when unset.
local function Setting(key)
    local d = ns.DB and ns.DB()
    return d and d[key]
end

-- The page's own tool options (My level only, zone filter, hints seen): saved
-- per character through Loot.PageOption; this session only without it.
local session = {}
local function PageOpt(key, value)
    local lt = L()
    if lt and type(lt.PageOption) == "function" then
        if value == nil then return lt.PageOption(key) end
        return lt.PageOption(key, value)
    end
    if value == nil then return session[key] end
    session[key] = value
    return value
end

local function InCombat()
    if InCombatLockdown and InCombatLockdown() then return true end
    return ns.InCombat and ns.InCombat() or false
end

local function PlayerLevel()
    local l = UnitLevel and S.Call(UnitLevel, "player")
    if type(l) == "number" and l > 0 then return l end
    return nil
end

local function Band(minL, maxL)
    if not minL then return Unknown("?") end
    if not maxL or maxL == minL then return tostring(minL) end
    return minL .. "–" .. maxL
end

local function Plural(n, one, many) return ns.Plural(n, one, many) end

-- The page's text in the roles (ledger look): Style's shared box, notice and list keep templates
-- for the classic look; here they get the roles of spec 2.
local function Roles(fs, role)
    if fs and fs.SetFontObject and Style.IsLedger() and type(Style.FONTS[role]) == "table" then fs:SetFontObject(Style.FONTS[role]) end
end
UI.Roles = Roles
local function RoleBox(box)
    Roles(box, "body")
    Roles(box.hint, "meta")
    if box.clear then Roles(box.clear.x, "meta") end
end

-- A button that opens a choice list on a click (the label carries its ▾).
local function Dropdown(button, items)
    button:SetScript("OnClick", function(self) Style.OpenDropdown(self, items()) end)
    button.opens = button.opens or "a choice list"
end

local function ItemIdOf(v)
    if type(v) == "number" then return v > 0 and math.floor(v) or nil end
    if type(v) == "string" then return tonumber(v:match("item:(%d+)")) or tonumber(v:match("^%s*(%d+)%s*$")) end
    return nil
end

---------------------------------------------------------------------------
-- Items: what a row shows
---------------------------------------------------------------------------
local QUALITY_HEX = { [0] = "|cff9d9d9d", "|cffffffff", "|cff1eff00", "|cff0070dd", "|cffa335ee", "|cffff8000", "|cffe6cc80" }

local function QualityHex(q)
    if type(q) ~= "number" then return HEX.white end
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if type(c) == "table" and type(c.hex) == "string" and c.hex:find("^|c") then return c.hex end
    return QUALITY_HEX[q] or HEX.white
end

local SLOT_TEXT = { INVTYPE_HEAD = "Head", INVTYPE_NECK = "Neck", INVTYPE_SHOULDER = "Shoulder", INVTYPE_BODY = "Shirt",
    INVTYPE_CHEST = "Chest", INVTYPE_ROBE = "Chest", INVTYPE_WAIST = "Waist", INVTYPE_LEGS = "Legs", INVTYPE_FEET = "Feet",
    INVTYPE_WRIST = "Wrist", INVTYPE_HAND = "Hands", INVTYPE_FINGER = "Finger", INVTYPE_TRINKET = "Trinket",
    INVTYPE_CLOAK = "Back", INVTYPE_WEAPON = "One-hand", INVTYPE_SHIELD = "Shield", INVTYPE_2HWEAPON = "Two-hand",
    INVTYPE_WEAPONMAINHAND = "Main hand", INVTYPE_WEAPONOFFHAND = "Off hand", INVTYPE_HOLDABLE = "Held in off hand",
    INVTYPE_RANGED = "Ranged", INVTYPE_RANGEDRIGHT = "Ranged", INVTYPE_THROWN = "Thrown", INVTYPE_RELIC = "Relic",
    INVTYPE_BAG = "Bag", INVTYPE_TABARD = "Tabard", INVTYPE_AMMO = "Ammo", INVTYPE_QUIVER = "Quiver" }

local function SlotText(token)
    if type(token) ~= "string" or token == "" then return nil end
    local g = _G[token]
    if type(g) == "string" and g ~= "" then return g end
    return SLOT_TEXT[token]
end

-- The slot filter of All upgrades: one entry per paper-doll place.
local SLOTS = {
    { key = "all", label = "All slots" },
    { key = "head", label = "Head", INVTYPE_HEAD = true }, { key = "neck", label = "Neck", INVTYPE_NECK = true },
    { key = "shoulder", label = "Shoulder", INVTYPE_SHOULDER = true }, { key = "back", label = "Back", INVTYPE_CLOAK = true },
    { key = "chest", label = "Chest", INVTYPE_CHEST = true, INVTYPE_ROBE = true },
    { key = "wrist", label = "Wrist", INVTYPE_WRIST = true }, { key = "hands", label = "Hands", INVTYPE_HAND = true },
    { key = "waist", label = "Waist", INVTYPE_WAIST = true }, { key = "legs", label = "Legs", INVTYPE_LEGS = true },
    { key = "feet", label = "Feet", INVTYPE_FEET = true }, { key = "finger", label = "Finger", INVTYPE_FINGER = true },
    { key = "trinket", label = "Trinket", INVTYPE_TRINKET = true },
    { key = "main", label = "Weapons", INVTYPE_WEAPON = true, INVTYPE_2HWEAPON = true, INVTYPE_WEAPONMAINHAND = true },
    { key = "off", label = "Off hand", INVTYPE_SHIELD = true, INVTYPE_WEAPONOFFHAND = true, INVTYPE_HOLDABLE = true },
    { key = "ranged", label = "Ranged", INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true, INVTYPE_RELIC = true },
}
local NOT_GEAR = { INVTYPE_BAG = true, INVTYPE_AMMO = true, INVTYPE_QUIVER = true, INVTYPE_BODY = true, INVTYPE_TABARD = true,
    INVTYPE_NON_EQUIP = true, INVTYPE_NON_EQUIP_IGNORE = true }

local function SubclassText(it)
    if not (it and it.class and it.subclass) then return nil end
    local fn = (C_Item and C_Item.GetItemSubClassInfo) or GetItemSubClassInfo
    local name = fn and S.Call(fn, it.class, it.subclass)
    return type(name) == "string" and name ~= "" and name or nil
end

-- Items asked from the client: only for rows drawn on screen (Want is called
-- where a row is shown, never from a row builder or a memo), a few per frame
-- through one queue, each id once a session whatever the answer (an item the
-- server cannot load is never asked again: no request loop). A redraw follows
-- a successful answer (GET_ITEM_INFO_RECEIVED -> source "lootItems"); an
-- answer that never comes frees its slot after WANT_TIMEOUT.
local WANT_PER_FRAME = 4       -- requests sent per frame at most
local WANT_OUT = 40            -- requests waiting for an answer at most
local WANT_TIMEOUT = 10        -- seconds before an unanswered request gives up its slot
local asked, failed, answered = {}, {}, {}   -- this session: every id requested; ids the server could not load
local pending, pendingN = {}, 0 -- id -> when asked, while unanswered
local queue, queued = {}, {}   -- ids waiting to be sent, in order
local pump

local function Pending(id, ok)
    if not pending[id] then return false end
    pending[id] = nil
    pendingN = math.max(0, pendingN - 1)
    if not ok then failed[id] = true else answered[id] = true end
    return true
end

local function Pump()
    local now = GetTime()
    for id, at in pairs(pending) do
        if now - at > WANT_TIMEOUT then Pending(id, false) end
    end
    if not (frame and frame:IsShown()) then
        -- Nothing on screen: what was waiting is no longer looked at.
        for _, id in ipairs(queue) do queued[id] = nil end
        wipe(queue)
    end
    local sent = 0
    while queue[1] and sent < WANT_PER_FRAME and pendingN < WANT_OUT do
        local id = table.remove(queue, 1)
        queued[id] = nil
        if not asked[id] then
            asked[id] = true
            pending[id] = now
            pendingN = pendingN + 1
            sent = sent + 1
            if ns.RequestItem then ns.RequestItem(id) end
        end
    end
    if not queue[1] and pendingN == 0 then pump:Hide() end
end

pump = CreateFrame("Frame")
pump:Hide()
-- Counted in the addon's share of the frame (/talod perf frames).
pump:SetScript("OnUpdate", Data.Spending(Pump))

local function Want(id, it)
    if not id or asked[id] or queued[id] or (it and it.loaded) then return end
    queued[id] = true
    queue[#queue + 1] = id
    pump:Show()
end
UI.Wanted = function() return asked end
UI.WantState = function() return { asked = asked, failed = failed, pending = pending, queue = queue, pendingN = pendingN } end

-- A Style.List asks for the items of the rows it draws, and only those.
local function WantDrawn(list)
    local draw = list.Draw
    list.Draw = function(self, ...)
        draw(self, ...)
        local first = (self.offset or 0) + 1
        for i = first, math.min(#self.items, first + (self.visible or 0) - 1) do
            local item = self.items[i]
            local id = item and (item.itemId or (item.result and item.result.kind == "item" and item.result.id))
            if id and not item.loaded then Want(id) end
        end
    end
    return list
end

-- { id, it, name (quality coloured, or ? when nothing knows it), plain, sub, icon, link, loaded }
local function ItemShown(id)
    local it = Call("Item", id)
    local out = { id = id, it = it }
    if type(it) == "table" then
        out.plain = it.name
        out.icon = it.icon
        out.link = it.link
        out.loaded = it.loaded and true or false
        out.quality = it.quality
        local parts = {}
        local slot = SlotText(it.slot)
        if slot then parts[#parts + 1] = slot end
        local sub = SubclassText(it)
        if sub and sub ~= slot then parts[#parts + 1] = sub end
        out.sub = table.concat(parts, " · ")
        out.slot = it.slot
        out.reqLevel = it.reqLevel
    end
    if type(out.plain) == "string" and out.plain ~= "" then
        out.name = QualityHex(out.quality) .. out.plain .. "|r"
    else
        out.name = Unknown("item " .. tostring(id))
    end
    out.icon = out.icon or "Interface\\Icons\\INV_Misc_QuestionMark"
    -- Loading: nothing knows its name yet and the client has not said it has no such item.
    out.failed = (failed[id] or (answered[id] and not out.plain)) and true or nil
    return out
end
UI.ItemShown = ItemShown

-- The gain every number calls (Loot.Gain, Loot.lua's Gains section): the long line a row's
-- tooltip shows (the list cells: Loot.GainCell, Style.GainText).
local function GainText(id)
    local lt = L()
    if not (lt and lt.Gain and lt.GainLong) then return Unknown("?") end
    return lt.GainLong(lt.Gain(id))
end
UI.GainText = GainText


-- "30%" (+ " Classic" when long), or ? when nobody published it.
local function ChanceText(chance, long)
    if type(chance) ~= "number" then return Unknown("?") end
    local t = chance == math.floor(chance) and string.format("%d%%", chance)
        or (chance < 0.1 and "<0.1%" or string.format("%.1f%%", chance))
    return t .. (long and Muted(" Classic") or "")
end

-- "seen 2 of 14" from your own loot windows, or nil.
local function SeenText(itemId, creatureId)
    local lt = L()
    if not (lt and lt.SeenFrom and creatureId and creatureId > 0) then return nil end
    local n, kills = lt.SeenFrom(itemId, creatureId)
    if type(kills) ~= "number" or kills <= 0 then return nil end
    return "seen " .. tostring(n or 0) .. " of " .. kills
end

-- "3 times", or ? when the count cannot be trusted: a 0 while recording is
-- off, or before any loot window gave a readable source, is unknown, not zero.
function UI.SeenCountText(seen)
    if type(seen) ~= "number" then return Unknown("?") end
    if seen > 0 then return White(Plural(seen, "time")) end
    local readable = Call("SeenReadable")
    if readable == "off" then return Unknown("?") .. Muted("  recording off (Settings › Loot)") end
    if readable ~= true then return Unknown("?") .. Muted("  no loot window has named its source yet") end
    return White(Plural(seen, "time"))
end

local function Wished(id)
    local lt = L()
    return lt and lt.Wish and lt.Wish(id) ~= nil or false
end

local function ToggleWish(id)
    local lt = L()
    if not (lt and lt.SetWish) then
        ns.Print("the wishlist needs a game restart (new files).")
        return
    end
    lt.SetWish(id, not Wished(id))
end

-- Shift-click (the game's chat-link click) puts the link into an open chat
-- line; Ctrl-click (its dressing-room click) is Try on, refused in combat.
-- The game's own handler is not called: it opens the dressing room panel.
function UI.ModifiedClick(id)
    local function Mod(kind, key)
        if IsModifiedClick then return IsModifiedClick(kind) and true or false end
        return key and key() and true or false
    end
    if Mod("CHATLINK", IsShiftKeyDown) then
        local lt = L()
        if lt and lt.LinkInChat then lt.LinkInChat(id) end
        return true
    end
    if Mod("DRESSUP", IsControlKeyDown) then
        UI.TryOn(id)
        return true
    end
    return false
end

-- Loot.ItemMenu (core) for a right-click on any item.
local function ItemMenu(owner, id)
    local m = Call("ItemMenu", owner, id)
    if type(m) == "table" then Style.ContextMenu(owner, m) end
end
UI.ItemMenuFor = ItemMenu

-- The game's item tooltip with a few page lines under it.
-- anchor "ROW": a list row's, by the pointer over the row, kept on the screen (Tooltip.Open).
-- gain: the gain once (Loot.TipGainLine: the item tooltip's own line, else the row's).
local function ItemTip(owner, id, extra, anchor, gain)
    local t = ns.Tooltip.Open(owner, anchor)
    if not t:Item("item:" .. id) then t:Title(ItemShown(id).name) end
    for _, l in ipairs(extra or {}) do t:Line(l[1], l[2]) end
    local lt = gain and L()
    if lt and lt.TipGainLine then lt.TipGainLine(t, id) end
    t:Hint("Click: where it comes from. Right-click: menu.")
    t:Show()
end

---------------------------------------------------------------------------
-- Places: you are here, the instance you are in, map markers
---------------------------------------------------------------------------
local function MapHere()
    local m = C_Map and C_Map.GetBestMapForUnit and S.Call(C_Map.GetBestMapForUnit, "player")
    return type(m) == "number" and m or nil
end

-- The zone of the data you stand in (walking up the map's parents).
local function ZoneHere()
    local m = MapHere()
    for _ = 1, 4 do
        if not m then return nil end
        if Call("Zone", m) then return m end
        local info = C_Map and C_Map.GetMapInfo and S.Call(C_Map.GetMapInfo, m)
        m = type(info) == "table" and S.Value(info.parentMapID) or nil
    end
    return nil
end

-- Wings that share one game map (Scarlet Monastery, Dire Maul, Blackrock
-- Spire): the subzones the game names inside each (English client text, as
-- GetSubZoneText gives it; sources in docs/DATA.md). A word of the wing's
-- name -> its subzones. Another language's names match nothing: the page
-- then lists the wings to pick from, never guesses one.
local WING_SUBZONES = {
    { "graveyard", { "forlorn cloister", "chamber of atonement", "honor's tomb" } },
    { "library", { "huntsman's cloister", "gallery of treasures", "athenaeum" } },
    { "armory", { "training grounds", "footman's armory", "crusader's armory", "hall of champions" } },
    { "cathedral", { "chapel gardens", "crusader's chapel", "scarlet cathedral" } },
    { "east", { "warpwood quarter", "the hidden reach", "the conservatory", "the shrine of eldretharr" } },
    { "west", { "capital gardens", "court of the highborne", "prison of immol'thar" } },
    { "north", { "gordok commons", "halls of destruction" } },
    { "lower", { "hordemar city", "mok'doom", "tazz'alaor", "skitterweb tunnels", "the storehouse", "chamber of battle" } },
    { "upper", { "dragonspire hall", "hall of binding", "the rookery", "hall of blackhand", "blackrock stadium", "the beast's lair" } },
    { "main gate", { "king's square", "market row", "crusaders' square", "the scarlet bastion", "the hall of lights", "the hoard" } },
    { "service entrance", { "elders' square", "the gauntlet", "slaughter square", "the ziggurats", "festival lane" } },
}
UI.WING_SUBZONES = WING_SUBZONES

local function WingBySubzone(list, sub)
    local lower = sub:lower()
    for _, inst in ipairs(list) do
        local name = (inst.name or ""):lower()
        for _, w in ipairs(WING_SUBZONES) do
            if name:find(w[1], 1, true) then
                for _, z in ipairs(w[2]) do
                    if lower == z or lower:find(z, 1, true) then return inst.id end
                end
            end
        end
        -- A wing named after its subzone ("...: Graveyard" in a "Graveyard" subzone).
        local wing = name:match(":%s*(.+)$")
        if wing and lower:find(wing, 1, true) then return inst.id end
    end
    return nil
end

-- The instance you are in, or nil and the wings to pick from when the map
-- has several and the subzone does not tell which.
local function InstanceHere()
    if not GetInstanceInfo then return nil end
    local _, kind, _, _, _, _, _, mapID = S.CallMulti(8, GetInstanceInfo)
    if type(mapID) ~= "number" or kind == "none" or kind == nil then return nil end
    local list = List("InstancesOnMap", mapID)
    if #list <= 1 then return list[1] and list[1].id or nil end
    local sub = GetSubZoneText and S.Call(GetSubZoneText)
    if type(sub) == "string" and sub ~= "" then
        local id = WingBySubzone(list, sub)
        if id then return id end
    end
    return nil, list
end
UI.InstanceHere = InstanceHere

-- One click = one waypoint (Loot.Waypoint refuses in combat and from a job).
local function Mark(mapId, x, y, label)
    if InCombat() then
        ns.Print("no map marker in combat: try again when it ends.")
        return false
    end
    local lt = L()
    if lt and lt.Waypoint then return lt.Waypoint(mapId, x, y, label) end
    ns.Print((label or "place") .. string.format(": %.1f, %.1f", (x or 0) * 100, (y or 0) * 100))
    return false
end

-- A button on a pooled part (a card, a heading, a row) acts on what it showed
-- when the press began: the page redraws while items load, and a redraw
-- between press and release must not put the click on another item or place.
-- keyOf(button) names what it shows now.
local function GuardPress(b, keyOf)
    b:HookScript("OnMouseDown", function(self) self.pressed, self.pressKey = true, keyOf(self) end)
    b:HookScript("OnHide", function(self) self.pressed, self.pressKey = nil, nil end)
    function b:SamePress()
        if not self.pressed then return true end   -- a key binding or /click: as it is
        local k = self.pressKey
        self.pressed, self.pressKey = nil, nil
        if k == keyOf(self) then return true end
        ns.Print("the list changed under the click: nothing done. Click again.")
        return false
    end
    return b
end
UI.GuardPress = GuardPress

---------------------------------------------------------------------------
-- Quests: the client's status where it can be read
---------------------------------------------------------------------------
-- "done", "log" (in your quest log), "open" (neither), or nil (unreadable).
local function QuestState(id)
    local done
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then done = S.Call(C_QuestLog.IsQuestFlaggedCompleted, id)
    elseif IsQuestFlaggedCompleted then done = S.Call(IsQuestFlaggedCompleted, id) end
    if done == true then return "done" end
    local index
    if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then index = S.Call(C_QuestLog.GetLogIndexForQuestID, id)
    elseif GetQuestLogIndexByID then index = S.Call(GetQuestLogIndexByID, id) end
    if type(index) == "number" and index > 0 then return "log" end
    if done == false and (index ~= nil or not (C_QuestLog and C_QuestLog.GetLogIndexForQuestID) and not GetQuestLogIndexByID) then
        return "open"
    end
    return nil
end
UI.QuestState = QuestState

local QUEST_TAG = { done = { "done", "plain" }, log = { "in your log", "accent" }, open = { "not started", "plain" },
    ready = { "ready to turn in", "good" }, available = { "available", "plain" }, locked = { "locked", "muted" } }
UI.QUEST_TAG = QUEST_TAG

-- The full status (Loot.QuestStatus: done / ready / log / locked / available), else the short one.
local function QuestStatus(q)
    local lt = L()
    if lt and lt.QuestStatus then return lt.QuestStatus(q.id, q) end
    return QuestState(q.id)
end
UI.QuestStatus = QuestStatus

local function QuestTitle(q)
    local lt = L()
    if lt and lt.QuestInfo then
        local title = lt.QuestInfo(q.id)
        if type(title) == "string" and title ~= "" then return title end
    end
    return q.name or ("quest " .. tostring(q.id))
end

---------------------------------------------------------------------------
-- Art: the instance's picture from the game's own files (Loot.Art order),
-- each probed before use; none found = TALOD's plain surface.
---------------------------------------------------------------------------
-- Where the picture sits in each kind of file: { left, right, top, bottom,
-- pixel aspect of that part, how far down to keep when cropping }.
local ART_KIND = {
    { "UI%-EJ%-DUNGEONBUTTON", { 0, 0.68, 0, 0.75, 1.81, 0.5 } },
    { "LoadingScreens", { 0, 1, 0, 1, 4 / 3, 0.62 } },
    { "UI%-EJ%-LOREBG", { 0, 1, 0, 1, 1.6, 0.4 } },
    { "UI%-LFG%-BACKGROUND", { 0, 1, 0, 1, 2, 0.5 } },
}
local FILE_ID_CROP = { 0, 1, 0, 1, 4 / 3, 0.62 }   -- a loading screen's file id

local function CropOf(entry)
    if type(entry) == "number" then return FILE_ID_CROP end
    for _, k in ipairs(ART_KIND) do
        if tostring(entry):find(k[1]) then return k[2] end
    end
    return { 0, 1, 0, 1, 1, 0.5 }
end

-- Fills w x h from the part of the file that holds the picture.
local function Cover(tex, crop, w, h)
    local l, r, t, b, aspect, keepY = crop[1], crop[2], crop[3], crop[4], crop[5], crop[6]
    w, h = math.max(1, w or 1), math.max(1, h or 1)
    local target = w / h
    if aspect > target then
        local cut = (r - l) * (1 - target / aspect) / 2
        l, r = l + cut, r - cut
    else
        local keep = (b - t) * aspect / target
        t = t + ((b - t) - keep) * (keepY or 0.5)
        b = t + keep
    end
    tex:SetTexCoord(l, r, t, b)
end

-- false when the file is known missing, true when known there, nil when
-- only setting it can tell.
local function FileThere(entry)
    if type(entry) == "number" then
        if entry > 0 then return nil end
        return false
    end
    if type(entry) ~= "string" or entry == "" then return false end
    if type(GetFileIDFromPath) == "function" then
        local id = S.Call(GetFileIDFromPath, entry)
        return type(id) == "number" and id > 0
    end
    return nil
end

local artFound = {}   -- [instance id] = file entry or false, this session (files do not change)

-- Draws instance id's art on tex (w x h); false when it fell back to the plain surface.
-- band = true: a band, the instance's loading screen first (spec 3.1); a tile: the Dungeon Journal picture first (3.2).
local function ArtChain(instanceId, band)
    local chain = List("Art", instanceId)
    if not band then return chain end
    local first, rest = {}, {}
    for _, e in ipairs(chain) do
        if type(e) == "number" or tostring(e):find("LoadingScreens", 1, true) then first[#first + 1] = e else rest[#rest + 1] = e end
    end
    for _, e in ipairs(rest) do first[#first + 1] = e end
    return first
end

local function SetArt(tex, instanceId, w, h, band)
    local key = band and (tostring(instanceId) .. ":band") or instanceId
    local entry = artFound[key]
    if entry == nil then
        entry = false
        for _, e in ipairs(ArtChain(instanceId, band)) do
            if FileThere(e) ~= false then
                local ok, loaded = pcall(tex.SetTexture, tex, e)
                -- Only a load the client confirms: anything else could draw as a green box.
                if ok and loaded == true then entry = e break end
            end
        end
        artFound[key] = entry
    end
    if not entry then
        tex.artEntry, tex.artChain = nil, ArtChain(instanceId, band)
        tex:Hide()
        return false
    end
    local ok, loaded = pcall(tex.SetTexture, tex, entry)
    if not ok or loaded ~= true then
        artFound[key] = false
        tex:Hide()
        return false
    end
    Cover(tex, CropOf(entry), w, h)
    -- What the trace reads: the entry the chain resolved and the chain itself (the fallback order).
    tex.artEntry, tex.artChain = entry, ArtChain(instanceId, band)
    tex:Show()
    return true, entry
end
UI.SetArt = SetArt
UI.ForgetArt = function() artFound = {} end

---------------------------------------------------------------------------
-- Portraits (Style.Portrait): p:Set(displayId, level, unit) keeps the old call.
---------------------------------------------------------------------------
local function MakePortrait(parent, size, round)
    local p = Style.Portrait(parent, size, round)
    function p:Set(displayId, level, unit)
        if unit then self:SetPlayer(level) elseif displayId then self:SetDisplay(displayId, level) else self:SetNone(level) end
    end
    return p
end
UI.MakePortrait = MakePortrait

---------------------------------------------------------------------------
-- A stacked scroll area of pooled parts (cards, headings, drop rows)
---------------------------------------------------------------------------
-- Parts a screen builds a frame later, one per frame (a first open shows at once, the rest follows).
-- One frame holds all of the addon's work: a part (a staged redraw is up to 3 ms) does not run in a
-- frame where the background runner already used LATER_ROOM_MS; it waits for the next frame,
-- which the runner leaves to it (Data.Yield). (A field: the file's main chunk is at Lua's local limit.)
UI.LATER_ROOM_MS = Data.ROOM_MS or 0.8
-- A redraw whose view took this long fills the item pane on the next frame (UI.Refresh).
UI.PANE_LATER_MS = 2
local later = {}
local laterFrame = CreateFrame("Frame")
laterFrame:Hide()
laterFrame:SetScript("OnUpdate", function(self)
    if Data.FrameUsed and Data.FrameUsed() >= UI.LATER_ROOM_MS then
        Data.Yield()
        return
    end
    local spend = Data.SpendBegin and Data.SpendBegin()
    local work = Data.WorkBegin and Data.WorkBegin()
    local fn = table.remove(later, 1)
    if fn then ns.SafeCall(fn) end
    if not later[1] then self:Hide() end
    if work ~= nil then Data.WorkEnd(work) end
    if spend ~= nil then Data.SpendEnd(spend) end
end)
local function Later(fn) later[#later + 1] = fn laterFrame:Show() end
UI.Later = Later
function UI.LaterBusy() return later[1] ~= nil end
-- fn on a frame after this one: a background job's last slice and the redraw it asks for never share a frame.
local function NextFrame(fn)
    local at = GetTime()
    local function go()
        if GetTime() == at then Later(go) return end
        fn()
    end
    Later(go)
end
UI.NextFrame = NextFrame

-- A frame's share for filling list parts (ms); the rest goes on the next frame.
local BUILD_MS = 2.4
UI.BUILD_MS = BUILD_MS
local Clock = debugprofilestop or (GetTimePreciseSec and function() return GetTimePreciseSec() * 1000 end) or nil
function UI.SetClock(fn) Clock = fn end
-- The frame's start (GetTime is one value per frame): the page's refresh and every list's fill share BUILD_MS.
-- shareParts: the lazy parts filled in the current share, by every list's fill.
local frameAt, frameStart, shareParts = nil, nil, 0
local function FrameStart(reset)
    if not Clock then return nil end
    local now = GetTime()
    -- A list's staged fill on a later frame: what the addon already did in that frame (the
    -- background runner's slice) counts too. A redraw (reset) starts its own share: a staged one
    -- runs only in a frame the runner left (the part queue above), a click's is the click's.
    if reset or frameAt ~= now then
        frameAt, frameStart = now, Clock() - ((not reset and Data.FrameUsed) and Data.FrameUsed() or 0)
        shareParts = 0
    end
    return frameStart
end
UI.FrameStart = FrameStart
-- What the last lazy part of each kind cost to fill (ms): the fill stops before one that would not fit.
local partCost = {}

local function Scroller(parent)
    local s = CreateFrame("ScrollFrame", nil, parent)
    s:SetAllPoints()
    local child = CreateFrame("Frame", nil, s)
    child:SetSize(400, 10)
    s:SetScrollChild(child)
    s.child, s.pools, s.used, s.y, s.w = child, {}, {}, 0, 400
    s.thumb = Style.Texture(s, "OVERLAY", COLORS.t4)
    s.thumb:SetWidth(3)
    s.thumb:Hide()
    s:EnableMouseWheel(true)
    function s:Width()
        local w = self:GetWidth() or 0
        if w < 60 then w = parent:GetWidth() or 0 end
        if w < 60 then w = 600 end
        return math.floor(w - 8)
    end
    function s:PlaceThumb()
        local h = self:GetHeight() or 0
        local total = self.y or 0
        if total <= h + 1 or h <= 0 then self.thumb:Hide() return end
        local th = math.max(16, h * h / total)
        local off = self:GetVerticalScroll() or 0
        self.thumb:ClearAllPoints()
        self.thumb:SetPoint("TOPRIGHT", self, "TOPRIGHT", 0, -(h - th) * off / math.max(1, total - h))
        self.thumb:SetHeight(th)
        self.thumb:Show()
    end
    function s:ScrollTo(v)
        local max = math.max(0, (self.y or 0) - (self:GetHeight() or 0))
        v = math.max(0, math.min(max, v or 0))
        self:SetVerticalScroll(v)
        self.scrollOff = v
        self:PlaceThumb()
        self:ShowLazy()
        if self.onView then self.onView(self) end
    end
    s:SetScript("OnMouseWheel", function(self, delta) self:ScrollTo((self:GetVerticalScroll() or self.scrollOff or 0) - delta * 66) end)
    -- Lazy parts (drop rows: an instance has hundreds): only a place is kept
    -- for each until it scrolls near the view; then a pooled frame is filled.
    -- drawn: the entries with a frame, in list order; ordered: every entry placed by Lazy
    -- (each below the last), so the ones near the view are found by halving.
    s.lazy, s.lazyPool, s.drawn, s.ordered = {}, {}, {}, true
    function s:Begin()
        for kind, list in pairs(self.used) do
            local pool = self.pools[kind]
            for _, f in ipairs(list) do
                f:Hide()
                pool[#pool + 1] = f
            end
        end
        self.used = {}
        for _, e in ipairs(self.drawn) do
            if e.frame then
                e.frame:Hide()
                local pool = self.lazyPool[e.kind]
                if not pool then pool = {} self.lazyPool[e.kind] = pool end
                pool[#pool + 1] = e.frame
                e.frame = nil
            end
        end
        self.lazy, self.drawn, self.ordered = {}, {}, true
        self.y = 0
        self.w = self:Width()
        child:SetWidth(self.w)
    end
    -- A part drawn only near the view: fill(frame, data) when it gets there.
    -- sig (optional): what else the fill shows besides data (the data's version, a selection).
    -- The entry's stamp (optional, set by the caller): stamp(data), read when the frame is filled and
    -- again before it is put back: what may change under a row with no data change recorded (the
    -- client's answer for its item).
    -- A pooled frame last filled with the same data, sig, stamp and width is put back as it was,
    -- without the fill (a redraw that changes nothing in a row does not draw the row again).
    function s:Lazy(kind, make, fill, data, h, x, sig)
        local n = #self.lazy + 1
        local e = { kind = kind, make = make, fill = fill, data = data, top = self.y, h = h, x = x or 0, w = self.w - (x or 0), i = n,
            sig = sig }
        local last = self.lazy[n - 1]
        if last and (last.top > e.top or last.top + last.h > e.top + h) then self.ordered = false end
        self.lazy[n] = e
        self.y = self.y + h
        return e
    end
    -- The same at a given place (grid tiles), the cursor left where it is.
    function s:LazyAt(kind, make, fill, data, x, y, w, h)
        local n = #self.lazy + 1
        local e = { kind = kind, make = make, fill = fill, data = data, top = y, h = h, x = x, w = w, i = n }
        self.lazy[n] = e
        self.ordered = false
        return e
    end
    local MARGIN = 200
    function s:ViewRange()
        local off, h = self:GetVerticalScroll() or self.scrollOff or 0, self:GetHeight() or 0
        if h < 40 then h = 600 end
        return off - MARGIN, off + h + MARGIN
    end
    -- Fills the lazy parts near the view, puts back the ones far from it. Filling
    -- stops after BUILD_MS of a frame and goes on the next frame (a first open
    -- of a long list never takes one long frame).
    function s:ShowLazy()
        local lo, hi = self:ViewRange()
        local lazy = self.lazy
        -- Put back the drawn parts far from the view (in list order, as the pools expect).
        local keep = {}
        for _, e in ipairs(self.drawn) do
            local near = e.top + e.h >= lo and e.top <= hi
            if not near and e.frame then
                e.frame:Hide()
                local pool = self.lazyPool[e.kind]
                if not pool then pool = {} self.lazyPool[e.kind] = pool end
                pool[#pool + 1] = e.frame
                e.frame = nil
            elseif e.frame then
                keep[#keep + 1] = e
            end
        end
        -- The parts to look at: all, or (in order) the first near the view by halving, up to the view's end.
        local first, last = 1, #lazy
        if self.ordered and last > 0 then
            local a, b = 1, last + 1
            while a < b do
                local m = math.floor((a + b) / 2)
                local e = lazy[m]
                if e.top + e.h >= lo then b = m else a = m + 1 end
            end
            first = a
        end
        local start = FrameStart()
        local more, added = false, false
        local filled = 0
        for i = first, last do
            local e = lazy[i]
            if self.ordered and e.top > hi then break end
            local near = e.top + e.h >= lo and e.top <= hi
            if near and not e.frame then
                -- Stop before a part that would run past the frame's share (its kind's last cost),
                -- once this share has filled one (in this call or an earlier one in the same frame):
                -- a heavy card never starts at the end of a frame.
                local t0 = start and Clock()
                if t0 and (t0 - start > BUILD_MS or ((filled > 0 or shareParts > 0) and t0 - start + (partCost[e.kind] or 0) > BUILD_MS)) then more = true break end
                filled = filled + 1
                if start then shareParts = shareParts + 1 end
                local pool = self.lazyPool[e.kind]
                local f, same
                if e.sig ~= nil and pool then
                    for k = #pool, 1, -1 do
                        local p = pool[k]
                        if p.filledData == e.data and p.filledSig == e.sig and p.filledW == e.w
                            and (e.stamp == nil or p.filledStamp == e.stamp(e.data)) then
                            f, same = table.remove(pool, k), true
                            break
                        end
                    end
                end
                f = f or (pool and table.remove(pool)) or e.make(child)
                f:ClearAllPoints()
                f:SetPoint("TOPLEFT", child, "TOPLEFT", e.x, -e.top)
                f:SetSize(e.w, e.h)
                f.top = e.top
                e.frame = f
                f:Show()
                if not same then
                    e.fill(f, e.data)
                    if e.stamp then f.filledStamp = e.stamp(e.data) end
                end
                f.filledData, f.filledSig, f.filledW = e.data, e.sig, e.w
                keep[#keep + 1] = e
                added = true
                if t0 and not same then partCost[e.kind] = Clock() - t0 end
            end
        end
        if added then table.sort(keep, function(x, y) return x.i < y.i end) end
        self.drawn = keep
        self.building = more or nil
        if more then
            self:SetScript("OnUpdate", function(sf)
                local spend = Data.SpendBegin and Data.SpendBegin()
                local work = Data.WorkBegin and Data.WorkBegin()
                sf:SetScript("OnUpdate", nil)
                sf:ShowLazy()
                if sf.onView then sf.onView(sf) end
                if work ~= nil then Data.WorkEnd(work) end
                if spend ~= nil then Data.SpendEnd(spend) end
            end)
        end
    end
    -- Every lazy part's data of a kind (drawn or not).
    function s:Entries(kind)
        local out = {}
        for _, e in ipairs(self.lazy) do if not kind or e.kind == kind then out[#out + 1] = e end end
        return out
    end
    -- Scrolls so a lazy part is in view (tests, "show me this row").
    function s:Reveal(e)
        self:ScrollTo(math.max(0, e.top - 40))
    end
    function s:Take(kind, make)
        local pool = self.pools[kind]
        if not pool then pool = {} self.pools[kind] = pool end
        local f = table.remove(pool) or make(child)
        local used = self.used[kind]
        if not used then used = {} self.used[kind] = used end
        used[#used + 1] = f
        f:Show()
        return f
    end
    function s:Put(f, h, x, w)
        x = x or 0
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", child, "TOPLEFT", x, -self.y)
        f:SetSize(w or (self.w - x), h)
        f.top = self.y
        self.y = self.y + h
        return f
    end
    function s:At(f, x, y, w, h)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", child, "TOPLEFT", x, -y)
        f:SetSize(w, h)
        f.top = y
        return f
    end
    function s:Gap(n) self.y = self.y + (n or 6) end
    function s:End()
        child:SetHeight(math.max(1, self.y))
        self:ScrollTo(self:GetVerticalScroll() or self.scrollOff or 0)
    end
    function s:Top() self:SetVerticalScroll(0) self.scrollOff = 0 self:PlaceThumb() end
    -- The parts of a kind shown now (tests and on-screen loading).
    function s:Used(kind)
        local out = {}
        for _, f in ipairs(self.used[kind] or {}) do out[#out + 1] = f end
        for _, e in ipairs(self.drawn) do if e.kind == kind and e.frame then out[#out + 1] = e.frame end end
        return out
    end
    return s
end
UI.Scroller = Scroller

-- A list that keeps its places (the upgrades list, below): every drawn lazy part's frame back to its
-- pool, as Begin does, without placing the list again. Not a method: each scroller's own closure was
-- bytes on every view's first open.
function UI.ReleaseDrawn(s)
    for _, e in ipairs(s.drawn) do
        if e.frame then
            e.frame:Hide()
            local pool = s.lazyPool[e.kind]
            if not pool then pool = {} s.lazyPool[e.kind] = pool end
            pool[#pool + 1] = e.frame
            e.frame = nil
        end
    end
    s.drawn = {}
end
-- s:Lazy for a long list of one kind of row: what every row shares (kind, make, fill, h, x, w) is
-- kept once, in the metatable `mt` the entries read it through, so each of a thousand entries holds
-- only its data, place and index (about a third of the memory, and of the garbage when the list is
-- placed again).
function UI.LazyShared(s, mt, data)
    local n = #s.lazy + 1
    local h = mt.__index.h
    local e = setmetatable({ data = data, top = s.y, i = n }, mt)
    local last = s.lazy[n - 1]
    if last and (last.top > e.top or last.top + last.h > e.top + h) then s.ordered = false end
    s.lazy[n] = e
    s.y = s.y + h
    return e
end

-- A scroller's drawn parts whose stamp moved since their fill are filled again (an item answered
-- with no data change recorded, then a redraw that keeps the rows as drawn). One function for every
-- scroller (not a method: each scroller's own closure was 40 bytes on every view's first open).
function UI.Restamp(s)
    for _, e in ipairs(s.drawn) do
        local f = e.frame
        if f and e.stamp then
            local now = e.stamp(e.data)
            if f.filledStamp ~= now then
                e.fill(f, e.data)
                f.filledStamp = now
            end
        end
    end
end

-- Rows scrolled into view ask the client for their items (one request each).
local function LoadVisible(s)
    local lo, hi = s:ViewRange()
    for _, kind in ipairs({ "drop", "reward" }) do
        for _, r in ipairs(s:Used(kind)) do
            if r.itemId and r:IsShown() then Want(r.itemId, r.info and r.info.it) end
        end
    end
    -- Rare cards (a few drop rows each) near the view.
    for _, c in ipairs(s:Used("rare")) do
        if (c.top or 0) <= hi and (c.top or 0) + 200 >= lo then
            for _, r in ipairs(c.rows or {}) do
                if r:IsShown() and r.itemId then Want(r.itemId, r.info and r.info.it) end
            end
        end
    end
end

-- A section title with a rule: "BOSSES  6".
local function MakeTitle(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.text = Style.Text(f, "label")
    f.text:SetPoint("BOTTOMLEFT", 0, 2)
    f.sub = Style.Text(f, "meta")
    f.sub:SetPoint("LEFT", f.text, "RIGHT", 8, 0)
    f.rule = Style.HLine(f, COLORS.line)
    f.rule:SetPoint("BOTTOMLEFT", 0, 1)
    f.rule:SetPoint("BOTTOMRIGHT", 0, 1)
    return f
end

-- A group's label line (14 high), then 5 to what follows.
local function Title(s, text, sub)
    local f = s:Take("title", MakeTitle)
    f.text:SetText(string.upper(text))
    local c = COLORS.t4
    f.text:SetTextColor(c[1], c[2], c[3])
    f.sub:SetText(sub or "")
    f.rule:Hide()
    s:Put(f, 14)
    s:Gap(5)
    return f
end

-- A wrapped note line.
local function MakeNote(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.text = Style.Text(f, "meta")
    if f.text.SetWordWrap then f.text:SetWordWrap(true) end
    f.text:SetPoint("TOPLEFT", 2, -2)
    f.text:SetPoint("RIGHT", -2, 0)
    f.text:SetJustifyV("TOP")
    return f
end

local function Note(s, text, x)
    local f = s:Take("note", MakeNote)
    f.text:SetText(text)
    f.text:SetWidth(math.max(40, s.w - (x or 0) - 4))
    s:Put(f, math.max(16, (f.text:GetStringHeight() or 14) + 6), x)
    return f
end
UI.Title, UI.Note = Title, Note

---------------------------------------------------------------------------
-- Item rows (Style.ItemRow, 44 high) and compact drops (Style.ItemRowCompact,
-- 38 high): icon with its quality edge, name in its quality colour, slot ·
-- source · seen, chance, the gain (Loot.Gain: known, ≈ estimate, ≈ same, at a
-- later level, not for you, ?) and the wishlist star (one click). Click: the
-- item pane; right-click: the item menu. A click acts on the item the press
-- began on.
---------------------------------------------------------------------------
local function QualityRGB(q)
    local r, g, b = Style.QualityColor(QualityHex(q) .. "x")
    return { r, g, b }
end
UI.QualityRGB = QualityRGB

-- The Overview's line when no firm upgrade is listed but some drops may be one (made again
-- only when the unknown tone changes).
do
    local maybeHex, maybeLine
    function UI.MaybeLine()
        local h = Style.ToneHex("unknown")
        if h ~= maybeHex then maybeHex, maybeLine = h, h .. "No sure upgrade yet: some drops may be one. See All upgrades.|r" end
        return maybeLine
    end
end

-- An item's gain in Style.GainText's form. Release A (no simulator) and
-- anything the gains cannot tell: unknown. An effect the gain does not count, on the new or
-- the worn item (as the roll note): mark (Loot.GainMark) and nothingCounted;
-- such a gain is never a firm upgrade.
-- UI.gainSaid: the last GainSpec's stated condition (Loot: g.guessR.said), for the item detail.
local GainSpec
do
local function SpecOf(lt, g, reqLevel)
    if g == ns.UNKNOWN or type(g) ~= "table" or type(g.pct) ~= "number" then return { kind = "unknown" } end
    local mark = lt.GainMark and lt.GainMark(g) or nil
    local nothing = mark and g.nothingCounted or nil
    if g.same then return { kind = "same", value = g.pct, mark = mark, nothingCounted = nothing } end
    local lvl = PlayerLevel()
    if reqLevel and lvl and reqLevel > lvl then
        return { kind = "later", value = g.pct, at = reqLevel, mark = mark, nothingCounted = nothing }
    end
    if g.est then return { kind = "estimate", value = g.pct, mark = mark, nothingCounted = nothing } end
    return { kind = "known", value = g.pct, err = g.err, mark = mark, nothingCounted = nothing, lighter = g.lighter }
end
function GainSpec(id, notFor, reqLevel)
    UI.gainSaid = nil
    if notFor then return { kind = "no" } end
    local lt = L()
    if not (lt and lt.Gain) then return { kind = "unknown" } end
    local g = lt.Gain(id)
    UI.gainSaid = type(g) == "table" and g.guessR and g.guessR.said or nil
    return SpecOf(lt, g, reqLevel)
end
UI.GainSpec = GainSpec

-- The second goal's figure for a row (LootGoals.Second, D-2024): { label, gain = (GainSpec's
-- form) }, or nil without a second goal. "Not for you" has no second figure (the main says it).
function UI.Gain2Spec(id, notFor, reqLevel)
    if notFor then return nil end
    local lt = L()
    if not (lt and lt.Gain2) then return nil end
    local g, _, goal = lt.Gain2(id)
    if not goal then return nil end
    local G = ns.LootGoals
    return { label = G and G.Short(goal) or goal, gain = SpecOf(lt, g, reqLevel) }
end
end

-- What a row shows for a drop / reward row = { item, chance, from, where, label, reward, side }.
local REWARD_CHANCE = { reward = "quest", choice = "quest", crafted = "crafted", vendor = "vendor", world = "world drop" }
local function DropSpec(row, info)
    local id = row.item
    info = info or ItemShown(id)
    local notFor = Call("Usable", id) == false
    local parts = {}
    if info.sub and info.sub ~= "" then parts[#parts + 1] = info.sub end
    if row.label and row.label ~= "" then parts[#parts + 1] = tostring(row.label) end
    if row.where and row.where ~= "" then parts[#parts + 1] = tostring(row.where) end
    local narrow = table.concat(parts, " \194\183 ")
    local seen = not row.reward and SeenText(id, row.from) or nil
    if seen then parts[#parts + 1] = seen end
    -- row.extra: one more part at the end of line 2 (All upgrades: the auction price).
    if row.extra and row.extra ~= "" then
        parts[#parts + 1] = row.extra
        narrow = (narrow ~= "" and (narrow .. " \194\183 ") or "") .. row.extra
    end
    local tags = {}
    -- row.tag: a tag of the row's own first (All upgrades: the source).
    if row.tag then tags[#tags + 1] = row.tag end
    local sideName = row.side and L() and L().SIDE_NAME and L().SIDE_NAME[row.side]
    if sideName then tags[#tags + 1] = { sideName, "plain" } end
    -- An uncounted effect is the mark after the figure (Style.GainText); the row's tooltip says why.
    local gain = GainSpec(id, notFor, info.reqLevel)
    -- Lighter armor than you wear there (Survival goal): a plain fact, not a warning (look §7).
    if gain.lighter then tags[#tags + 1] = { "lighter armor", "plain" } end
    local chance
    if row.reward == "none" then chance = nil
    elseif row.reward then chance = REWARD_CHANCE[row.reward] or "quest"
    else chance = row.chance end
    return { id = id, name = info.plain or ("item " .. tostring(id)), quality = QualityRGB(info.quality), icon = info.icon,
        loading = not info.plain and not info.failed, sub = table.concat(parts, " \194\183 "), subNarrow = narrow, tags = tags, chance = chance,
        gain = gain, gain2 = UI.Gain2Spec(id, notFor, info.reqLevel), wished = Wished(id), selected = state.item == id }, notFor, seen
end
UI.DropSpec = DropSpec

local function MakeDropRow(parent, compact)
    local r = compact and Style.ItemRowCompact(parent) or Style.ItemRow(parent)
    if r.star then
        r.star:SetScript("OnClick", function(self)
            if not self:SamePress() then return end
            local id = r.itemId
            if id then ToggleWish(id) end
        end)
        GuardPress(r.star, function() return r.itemId end)
        r.star:SetScript("OnEnter", function(self)
            local on = r.itemId and Wished(r.itemId)
            ns.Tooltip.Text(self, { on and "On your wishlist" or "Add to your wishlist", on and "Click: take it off." or "Click: " .. ns.NAME .. " tells you once when it drops." })
        end)
        r.star:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
        r.star.opens = "toggles the wishlist"
    end
    r.opens = "the item pane (right-click: the item menu)"
    r:SetScript("OnMouseDown", function(self) self.pressed, self.pressId = true, self.itemId end)
    r:SetScript("OnHide", function(self) self.pressed, self.pressId = nil, nil end)
    r:SetScript("OnClick", function(self, button)
        local id = self.itemId
        if self.pressed then
            local was = self.pressId
            self.pressed, self.pressId = nil, nil
            if was ~= id then
                ns.Print("the list changed under the click: nothing done. Click again.")
                return
            end
        end
        if not id then return end
        if button == "RightButton" then ItemMenu(self, id) return end
        if UI.ModifiedClick(id) then return end
        UI.ShowItem(id)
    end)
    r:SetScript("OnEnter", function(self)
        if not self.itemId then return end
        local extra = {}
        if self.chanceLine then extra[#extra + 1] = { self.chanceLine } end
        if self.seenLine then extra[#extra + 1] = { self.seenLine, "muted" } end
        ItemTip(self, self.itemId, extra, "ROW", true)
    end)
    r:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
    return r
end
local function MakeCompactRow(parent) return MakeDropRow(parent, true) end
UI.MakeDropRow, UI.MakeCompactRow = MakeDropRow, MakeCompactRow

local function FillDrop(r, row)
    local id = row.item
    local info = ItemShown(id)
    r.itemId, r.item, r.info = id, id, info
    local spec, notFor, seen = DropSpec(row, info)
    if r.compact then spec.sub = info.sub ~= "" and info.sub or SlotText(info.slot) or "" end
    -- Closest to get: a close call, or a pick about the same as what you wear, says so.
    if r.compact and row.unsure then
        spec.sub = spec.sub .. "  " .. ((Style.HEX and Style.HEX.t4) or Style.ToneHex("muted")) .. "close call|r"
    end
    r:Set(spec)
    r.notForYou = notFor or nil
    -- What the tests and the trace read: the gain shown (a tag or the figure) and the chance.
    r.gain = r.gainTag:IsShown() and r.gainTag or r.gainText
    r.gainText.tone = spec.gain.kind
    r.chance = r.chanceTag:IsShown() and r.chanceTag or r.chanceText
    local sideName = row.side and L() and L().SIDE_NAME and L().SIDE_NAME[row.side]
    if row.reward then
        r.chanceLine = row.reward == "choice" and "Quest reward: you pick one." or (REWARD_CHANCE[row.reward] == "quest" and "Quest reward.") or nil
    else
        r.chanceLine = type(row.chance) == "number" and ("Chance: " .. ChanceText(row.chance, true)
            .. (sideName and Muted("  (" .. sideName .. " loot: that faction's chance)") or ""))
            or ("Chance: " .. Unknown("?") .. Muted("  nobody published it; drops you see count below"))
    end
    r.seenLine = seen and ("You " .. seen:gsub("^seen", "saw it") .. " looted corpses.") or nil
end
UI.FillDrop = FillDrop

-- What a drop row shows of the client's answer for its item: whether the client has the item, and
-- whether its request gave up. An answer that came unasked or late (after its request gave up)
-- records no data change; a pooled row filled before it is not put back, and the item-only redraw
-- of a place fills it again.
function UI.DropStamp(row)
    local id = row.item
    if not id then return 0 end
    local has = C_Item and C_Item.IsItemDataCachedByID and S.Call(C_Item.IsItemDataCachedByID, id) == true
    return (has and 1 or 0) + (failed[id] and 2 or 0)
end

-- A drop row in a scroller: filled only when it scrolls near the view.
local function Drop(s, row, x, kind, sig)
    local e = s:Lazy(kind or "drop", MakeDropRow, FillDrop, row, DROP_H, x, sig)
    if sig ~= nil then e.stamp = UI.DropStamp end
    return e
end

---------------------------------------------------------------------------
-- Instance tiles (Style.ArtTile) and bands (Style.ArtBand)
---------------------------------------------------------------------------
local function InstanceCounts(id)
    local quests = #List("Quests", id)
    local bosses = 0
    for _, b in ipairs(List("Bosses", id)) do if not b.rare then bosses = bosses + 1 end end
    return bosses, quests
end

local WishData, WishCounts   -- defined with the Wishlist

local function InstanceTip(owner, inst)
    local t = ns.Tooltip.Open(owner)
    t:Title(inst.name)
    local bosses, quests = InstanceCounts(inst.id)
    t:Pair("Level", Band(inst.minLevel, inst.maxLevel))
    -- The group size Loot.Instance gives (the game's group finder first); ? when nothing says.
    local size = Call("SizeText", inst) or (type(inst.size) == "number" and tostring(inst.size)) or "?"
    if size == "?" then t:Pair("Players", "?", "unknown") else t:Pair("Players", tostring(size)) end
    local zone = inst.zone and Call("Zone", inst.zone)
    if zone then t:Pair("Zone", zone.name) end
    t:Pair("Bosses", tostring(bosses))
    t:Pair("Quests with gear", tostring(quests))
    local up = UI.UpgradesAt and UI.UpgradesAt(inst.id)
    t:Pair("Upgrades", up and (tostring(up.ups) .. (up.score > 0 and string.format("  ·  %+.1f%% expected a run", up.score) or "")
        .. ((up.partly or 0) > 0 and ("  ·  " .. up.partly .. " partly unknown") or "")) or Unknown("?"))
    local w = WishCounts()[inst.id]
    if w then t:Pair("On your wishlist", tostring(w), "accent") end
    if inst.forever then t:Note("New on " .. (ns.FLAVOR_NAME or "this client") .. ": drop chances are unknown until you see drops.") end
    t:Hint("Click: bosses, their drops and quests.")
    t:Show()
end

-- The tags a tile or band carries: upgrades (good), quests (compare), "from 42" (plain), no data yet (unknown).
-- A tile's (no opts) are kept per place until one of their counts changes: a redraw of the
-- grid makes none (treat them as read-only; a band's are its own, it adds to them).
local PlaceTags
do
local NO_OPTS, tileTags = {}, {}
function PlaceTags(inst, opts)
    local tile = opts == nil
    opts = opts or NO_OPTS
    local ids = inst.wings
    local ups, partly, unknownGain, quests = 0, 0, 0, 0
    for i = 1, ids and #ids or 1 do
        local id = ids and ids[i] or inst.id
        local up = UI.UpgradesAt and UI.UpgradesAt(id)
        if up then ups, partly, unknownGain = ups + (up.ups or 0), partly + (up.partly or 0), unknownGain + (up.unknownGain or 0) end
        quests = quests + (Call("QuestCount", id) or #List("Quests", id))
    end
    local lvl = PlayerLevel()
    local from = not opts.long and lvl and inst.minLevel and lvl < inst.minLevel and inst.minLevel or false
    local kept = tile and tileTags[inst.id]
    if kept and kept.ups == ups and kept.partly == partly and kept.unknownGain == unknownGain and kept.quests == quests
        and kept.from == from and kept.forever == (inst.forever and true or false) then
        return kept.tags
    end
    local tags = {}
    -- The place's upgrades as its pin says them (UI.PlaceGainParts): upgrades, partly unknown, ?.
    if UI.PlaceGainParts then UI.PlaceGainParts(ups, partly, unknownGain, tags) end
    if quests > 0 then tags[#tags + 1] = { Plural(quests, "quest") .. (opts.long and " with gear" or ""), "compare" } end
    local w = opts.wish and WishCounts()[inst.id]
    if w then tags[#tags + 1] = { w .. " on your wishlist", "accent" } end
    if from then tags[#tags + 1] = { "from " .. from, "plain" } end
    if inst.forever then tags[#tags + 1] = { "no data yet", "unknown" } end
    if tile and inst.id ~= nil then
        tileTags[inst.id] = { tags = tags, ups = ups, partly = partly, unknownGain = unknownGain, quests = quests, from = from,
            forever = inst.forever and true or false }
    end
    return tags
end
end
UI.PlaceTags = PlaceTags

local function ArtOf(id, band) return function(tex, w, h) return SetArt(tex, id, w, h, band) end end
UI.ArtOf = ArtOf

local function MakeArtCard(parent)
    local b = Style.ArtTile(parent)
    b.onEnter = function(self) if self.inst then InstanceTip(self, self.inst) end end
    b:SetScript("OnMouseDown", function(self) self.pressId = self.inst and self.inst.id end)
    b:SetScript("OnClick", function(self)
        local id = self.inst and self.inst.id
        if self.pressId ~= nil and self.pressId ~= id then self.pressId = nil return end
        self.pressId = nil
        if self.onPick then self.onPick(self) return end
        if id then UI.ShowInstance(id, self.wings) end
    end)
    b.opens = "Journal › that instance"
    return b
end

-- opts: nameOnly (the instance list's 40 high tiles), level = false, selected, short (the narrow list).
local function FillArtCard(b, inst, w, h, opts)
    opts = opts or {}
    b.inst = inst
    b.onPick, b.wings = opts.onPick, opts.wings or inst.wings
    local level = not opts.nameOnly and opts.level ~= false and ("Level " .. Band(inst.minLevel, inst.maxLevel)) or nil
    b:Set({ art = ArtOf(inst.id), name = opts.name or inst.name, sub = opts.sub, level = level,
        tags = not opts.nameOnly and (opts.tags or PlaceTags(inst)) or nil, selected = opts.selected })
end

local CARD_H = 96

-- Places of several wings ("Scarlet Monastery: Armory", ... on one game map): one
-- tile each in every list, at the place of its first wing. The tile opens the wing
-- for your level (the first whose band holds it, else the first still ahead of you,
-- else the last); the wing chips then switch between them. A place stands for its
-- wings: name, band and tags cover them all; the rest reads the opened wing.
local Places
do
    local wingGroups = {}
    local function WingsOf(inst)
        local prefix = type(inst.name) == "string" and inst.name:match("^(.-): ")
        if not (prefix and inst.map) then return nil end
        local key = tostring(inst.kind) .. "|" .. tostring(inst.map) .. "|" .. prefix .. "|" .. tostring(ns.LOOT_DATA and ns.LOOT_DATA.v)
        local g = wingGroups[key]
        if g == nil then
            local list = {}
            for _, i in ipairs(List("Instances", inst.kind)) do
                if i.map == inst.map and type(i.name) == "string" and i.name:sub(1, #prefix + 2) == prefix .. ": " then list[#list + 1] = i end
            end
            table.sort(list, function(a, b)
                if (a.minLevel or 0) ~= (b.minLevel or 0) then return (a.minLevel or 0) < (b.minLevel or 0) end
                return a.id < b.id
            end)
            g = #list > 1 and { name = prefix, list = list } or false
            wingGroups[key] = g
        end
        return g or nil
    end
    UI.WingsOf = WingsOf

    local function WingFor(g, level)
        local list = g.list
        if level then
            for _, w in ipairs(list) do if w.minLevel and level >= w.minLevel and level <= (w.maxLevel or w.minLevel) then return w end end
            for _, w in ipairs(list) do if w.minLevel and w.minLevel > level then return w end end
            return list[#list]
        end
        return list[1]
    end

    -- One place for a group of wings: the opened wing's fields, the group's name, band and wings.
    local placeOf = setmetatable({}, { __mode = "k" })
    local function PlaceFor(g, level)
        local pick = WingFor(g, level)
        local key = tostring(level)
        local cache = placeOf[g]
        if not cache then cache = {} placeOf[g] = cache end
        if cache[key] then return cache[key] end
        local lo, hi, ids = nil, nil, {}
        for _, w in ipairs(g.list) do
            ids[#ids + 1] = w.id
            if w.minLevel and (not lo or w.minLevel < lo) then lo = w.minLevel end
            local m = w.maxLevel or w.minLevel
            if m and (not hi or m > hi) then hi = m end
        end
        local place = setmetatable({ name = g.name, minLevel = lo, maxLevel = hi, wings = ids, wingList = g.list, place = true },
            { __index = pick })
        cache[key] = place
        return place
    end

    -- A list with each group of wings as one place (where its first wing stood).
    function Places(list, level)
        local out, seen = {}, {}
        for _, inst in ipairs(list or {}) do
            local g = WingsOf(inst)
            if g then
                if not seen[g] then seen[g] = true out[#out + 1] = PlaceFor(g, level) end
            else
                out[#out + 1] = inst
            end
        end
        return out
    end
    UI.Places = Places
end

-- A grid of tiles: cols columns over the scroller's width, h high, 8 apart.
local function Grid(s, kind, make, n, cols, heightOf, fill)
    if n <= 0 then return end
    cols = math.max(1, cols)
    local w = math.floor((s.w - (cols - 1) * GAP) / cols)
    local i = 1
    while i <= n do
        local rowH = 0
        for k = i, math.min(n, i + cols - 1) do rowH = math.max(rowH, type(heightOf) == "function" and heightOf(k) or heightOf) end
        for k = i, math.min(n, i + cols - 1) do
            s:LazyAt(kind, make, function(f, d) fill(f, d.k, d.w, d.h) end, { k = k, w = w, h = rowH }, (k - i) * (w + GAP), s.y, w, rowH)
        end
        s.y = s.y + rowH + GAP
        i = i + cols
    end
end

-- The Journal grid's columns: 4, 3 when C is narrower than 880.
local function GridCols(s) return (s.w + 8) < 872 and 3 or 4 end

local function InstanceGrid(s, list, cols)
    Grid(s, "card", MakeArtCard, #list, cols or GridCols(s), CARD_H, function(f, k, w, h) FillArtCard(f, list[k], w, h) end)
end

-- A band (Style.ArtBand) with the page's two buttons: Open (primary) and Mark.
local function MakeBanner(parent, opts)
    local b = Style.ArtBand(parent, opts)
    local function InstKey() return b.inst and b.inst.id end
    b.open = Style.Button(b, "Open dungeon", 110, function()
        if not b.open:SamePress() then return end
        if b.inst then UI.ShowInstance(b.inst.id) end
    end, nil, { kind = "primary" })
    GuardPress(b.open, InstKey)
    b.open.opens = "Journal › that instance"
    b.mark = Style.Button(b, "Mark on map", 100, function()
        if not b.mark:SamePress() then return end
        local e = b.inst and b.inst.entrance
        if e then Mark(e.zone, e.x, e.y, b.inst.name .. " entrance") end
    end, "Sets one map marker on the entrance. Nothing else.")
    GuardPress(b.mark, InstKey)
    b.mark.opens = "one waypoint on the entrance (out of combat)"
    b.open:Hide()
    b.mark:Hide()
    return b
end

local function EntranceWhy(inst)
    if not (inst and inst.entrance) then return ns.NAME .. " does not know where its entrance is" end
    if InCombat() then return "not in combat" end
    return nil
end

-- o = { kicker, nameSize, line2, tags (more after the place's own), open = true, mark = label | false,
--   markSmall, note (no place: the line under the name), emptyName }
local function FillBanner(b, inst, o)
    o = o or {}
    b.inst = inst
    if not inst then
        b:Set({ kicker = o.kicker, name = o.emptyName or "Nothing to suggest", nameSize = o.nameSize, meta = o.note, tags = o.tags })
        return
    end
    local zone = inst.zone and Call("Zone", inst.zone)
    local bosses = InstanceCounts(inst.id)
    local parts = { "Level " .. Band(inst.minLevel, inst.maxLevel) }
    if zone then parts[#parts + 1] = zone.name end
    parts[#parts + 1] = Plural(bosses, "boss", "bosses")
    local tags = PlaceTags(inst, { long = true, wish = true })
    for _, t in ipairs(o.tags or {}) do tags[#tags + 1] = t end
    local buttons = {}
    if o.open then
        b.open:SetLabel(inst.kind == "raid" and "Open raid" or "Open dungeon")
        buttons[#buttons + 1] = b.open
    end
    if o.mark ~= false then
        b.mark:SetLabel(o.mark or "Mark on map")
        b.mark:SetSize(o.markSmall and 96 or 100, o.markSmall and 18 or 22)
        buttons[#buttons + 1] = b.mark
        local why = EntranceWhy(inst)
        b.mark:SetEnabled(why == nil, why)
    end
    b:Set({ art = ArtOf(inst.id, true), kicker = o.kicker, name = inst.name, nameSize = o.nameSize, meta = table.concat(parts, "  \194\183  "),
        line2 = o.line2, tags = tags, buttons = buttons })
end

---------------------------------------------------------------------------
-- Ranking by level (Release A has no gains: level fit only, and says so)
---------------------------------------------------------------------------
-- Whose territory a zone is (UiMap id; Classic zones): an instance there is
-- a trip through enemy land for the other faction. Contested and unknown
-- zones are nobody's. Source: each zone's warcraft.wiki.gg page (docs/DATA.md).
local ZONE_SIDE = {
    [1429] = "Alliance", [1436] = "Alliance", [1433] = "Alliance", [1431] = "Alliance", [1426] = "Alliance",
    [1432] = "Alliance", [1438] = "Alliance", [1439] = "Alliance", [1453] = "Alliance", [1455] = "Alliance",
    [1457] = "Alliance", [1437] = "Alliance",
    [1411] = "Horde", [1412] = "Horde", [1413] = "Horde", [1420] = "Horde", [1421] = "Horde", [1454] = "Horde",
    [1456] = "Horde", [1458] = "Horde",
}
UI.ZONE_SIDE = ZONE_SIDE

-- "Alliance" / "Horde", or nil when the game does not say.
local function MyFaction()
    local f = UnitFactionGroup and S.Call(UnitFactionGroup, "player")
    return (f == "Alliance" or f == "Horde") and f or nil
end

-- True when the instance lies in the other faction's territory.
local function EnemyGround(inst, faction)
    local side = faction and inst and inst.zone and ZONE_SIDE[inst.zone]
    return side ~= nil and side ~= faction
end
UI.EnemyGround = EnemyGround

local function Ranked(kind, level)
    local faction = MyFaction()
    return Data.Memo("lootui:rank:" .. kind, tostring(level) .. "|" .. tostring(faction) .. "|" .. tostring(ns.LOOT_DATA and ns.LOOT_DATA.v), function()
        local out = { fits = {}, coming = {}, rest = {}, forever = {} }
        for _, inst in ipairs(List("Instances", kind)) do
            local lo, hi = inst.minLevel, inst.maxLevel or inst.minLevel
            if inst.forever and not lo then out.forever[#out.forever + 1] = inst
            elseif level and lo and level >= lo and level <= hi then out.fits[#out.fits + 1] = inst
            elseif level and lo and lo > level and lo <= level + 5 then out.coming[#out.coming + 1] = inst
            else out.rest[#out.rest + 1] = inst end
        end
        -- Your side's and contested ground first, then nearest the middle of
        -- its band: the place you outgrow last.
        table.sort(out.fits, function(a, b)
            local ea, eb = EnemyGround(a, faction), EnemyGround(b, faction)
            if ea ~= eb then return eb end
            local da = math.abs(level - (a.minLevel + (a.maxLevel or a.minLevel)) / 2)
            local db = math.abs(level - (b.minLevel + (b.maxLevel or b.minLevel)) / 2)
            if da ~= db then return da < db end
            return a.minLevel < b.minLevel
        end)
        return out
    end)
end
UI.Ranked = Ranked

-- The first place of a list that has data: a place with no data yet is never ranked best
-- (it shows in the grid with its unknown tag only).
function UI.FirstWithData(list)
    for _, inst in ipairs(list or {}) do if not inst.forever then return inst end end
    return nil
end

local function Best(level)
    if not level then return nil end
    return UI.FirstWithData(Ranked("dungeon", level).fits) or (level >= 55 and UI.FirstWithData(Ranked("raid", level).fits)) or nil
end

-- Home's "best: <place>": the name, or nil while the level is hidden.
function UI.BestPlace()
    local b = Best(PlayerLevel())
    return b and b.name or nil
end

---------------------------------------------------------------------------
-- Hint strips: one per tab, until dismissed; never in combat
---------------------------------------------------------------------------
local HINTS = {
    -- One sentence each (spec 5: the hint strip is one line, 34 high).
    foryou = { "For you", "Picks your best next step: the place and the items that gain you the most, ? where nothing can tell." },
    journal = { "Journal", "Each boss is a heading with its drops under it; Mark entrance sets one waypoint per click." },
    world = { "Open world", "Rares and quests worth hunting, zone by zone; Mark on map sets one waypoint per click." },
    wishlist = { "Wishlist", "Star an item anywhere in Loot and " .. ns.NAME .. " tells you once when it drops; it never rolls or loots." },
}

local function HintSeen(tab) return PageOpt("hint:" .. tab) and true or false end

-- Settings › General "Show first-visit hints" (pageHints) turns every hint
-- strip off; switched on again, the dismissed ones come back (ResetHints).
local function HintFor(tab)
    if Setting("pageHints") == false then return nil end
    if not HINTS[tab] or HintSeen(tab) or InCombat() then return nil end
    return HINTS[tab]
end
UI.HintFor = HintFor

function UI.ResetHints()
    local n = 0
    for tab in pairs(HINTS) do
        if HintSeen(tab) then PageOpt("hint:" .. tab, false) n = n + 1 end
    end
    if UI.IsShown() then UI.Refresh() end
    return n
end

---------------------------------------------------------------------------
-- For you › Overview
---------------------------------------------------------------------------
local function SpecText()
    local C = ns.Conditions
    if not (C and C.ReadTalents) then return Unknown("?") end
    local ok, t = pcall(C.ReadTalents)
    if not ok or type(t) ~= "table" or type(t.tabs) ~= "table" or #t.tabs == 0 then return Unknown("?") end
    local best, top, ties = nil, -1, 0
    for _, tab in ipairs(t.tabs) do
        local n = tonumber(tab.spent) or 0
        if n > top then best, top, ties = tab, n, 1 elseif n == top then ties = ties + 1 end
    end
    if top <= 0 then return Muted("no talents yet") end
    if ties > 1 then return Unknown("which spec?") end
    return best.name or Unknown("?")
end

local function ZoneText()
    local z = GetRealZoneText and S.Call(GetRealZoneText)
    if type(z) ~= "string" or z == "" then z = GetZoneText and S.Call(GetZoneText) end
    return type(z) == "string" and z ~= "" and z or Unknown("?")
end

local function MaxLevel()
    local m = GetMaxPlayerLevel and S.Call(GetMaxPlayerLevel)
    if type(m) == "number" and m > 0 then return m end
    return type(MAX_PLAYER_LEVEL) == "number" and MAX_PLAYER_LEVEL or 60
end

-- { level, name, class, spec, zone, xp, xpMax, rested } with ? for what the game hides.
function UI.CharacterFacts()
    local f = {}
    f.level = PlayerLevel()
    local name = UnitName and S.Call(UnitName, "player")
    f.name = type(name) == "string" and name or nil
    local className, classFile = nil, nil
    if UnitClass then className, classFile = S.CallMulti(2, UnitClass, "player") end
    f.class, f.classFile = type(className) == "string" and className or nil, type(classFile) == "string" and classFile or nil
    f.spec = SpecText()
    f.zone = ZoneText()
    local xp = UnitXP and S.Call(UnitXP, "player")
    local xpMax = UnitXPMax and S.Call(UnitXPMax, "player")
    f.xp = type(xp) == "number" and xp or nil
    f.xpMax = type(xpMax) == "number" and xpMax > 0 and xpMax or nil
    local rested = GetXPExhaustion and S.Call(GetXPExhaustion)
    f.rested = type(rested) == "number" and rested or nil
    f.restedKnown = GetXPExhaustion ~= nil and (rested ~= nil or not select(2, S.Call(GetXPExhaustion)))
    f.max = f.level and f.level >= MaxLevel()
    return f
end

local BuildOverview
do
    local function BuildCharacterCard(parent)
        local c = Style.Panel(parent)
        c.portrait = MakePortrait(c, 64)
        c.portrait:SetPoint("TOPLEFT", 10, -10)
        c.name = Style.Text(c, "hero")
        c.name:SetPoint("TOPLEFT", c.portrait, "TOPRIGHT", 12, 0)
        c.name:SetPoint("RIGHT", -10, 0)
        c.class = Style.Text(c, "body")
        c.class:SetPoint("TOPLEFT", c.name, "BOTTOMLEFT", 0, -3)
        c.class:SetPoint("RIGHT", -10, 0)
        c.zone = Style.Text(c, "meta")
        c.zone:SetPoint("TOPLEFT", c.class, "BOTTOMLEFT", 0, -3)
        c.zone:SetPoint("RIGHT", -10, 0)
        c.levelText = Style.Text(c, "body")
        c.levelText:SetTextColor(COLORS.t3[1], COLORS.t3[2], COLORS.t3[3])
        c.levelText:SetPoint("TOPLEFT", c.portrait, "BOTTOMLEFT", 0, -10)
        c.xpText = Style.Text(c, "body", "RIGHT")
        c.xpText:SetPoint("TOP", c.levelText, "TOP", 0, 0)
        c.xpText:SetPoint("RIGHT", -10, 0)
        c.meter = Style.Meter(c, 7)
        c.meter:SetPoint("TOPLEFT", c.levelText, "BOTTOMLEFT", 0, -4)
        c.meter:SetPoint("RIGHT", -10, 0)
        local XP = { 0.54, 0.36, 1 }
        function c:Fill()
            local f = UI.CharacterFacts()
            self.facts = f
            self.portrait:SetPlayer(f.level)
            local cc = f.classFile and ns.ClassColor and ns.ClassColor(f.classFile)
            self.name:SetText(f.name or Unknown("?"))
            if type(cc) == "table" then self.name:SetTextColor(cc[1] or 1, cc[2] or 1, cc[3] or 1) end
            self.class:SetText((f.class or Unknown("?")) .. "  \194\183  " .. f.spec)
            self.zone:SetText(f.zone)
            self.levelText:SetText("Level " .. (f.level and tostring(f.level) or Unknown("?")))
            if f.max then
                self.xpText:SetText("max level")
                self.meter:SetValue(1, 1, XP)
            elseif f.level and f.xp and f.xpMax then
                local pct = math.floor(f.xp / f.xpMax * 100)
                local rested = f.rested and f.rested > 0 and "  \194\183  rested" or (f.restedKnown and "" or ("  \194\183  rested " .. Unknown("?")))
                self.xpText:SetText(pct .. "% to level " .. (f.level + 1) .. rested)
                self.meter:SetValue(f.xp, f.xpMax, XP)
            else
                self.xpText:SetText("experience " .. Unknown("?"))
                self.meter:SetUnknown()
            end
        end
        return c
    end

    -- The 17 slots in paper-doll order (the set card's grid, Best in Slot's sheet).
    local DOLL = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
    UI.DOLL = DOLL

    -- What the set card shows: Best in Slot's (LootBis.lua sets UI.SetCardData)
    -- or, without the simulator, what you wear.
    -- { have, total, band, toGo, frac, slots = { { slot, id, state } }, worn, toget, unknown, closest = { drop rows }, bis = bool }
    local function WornSet()
        local out = { slots = {}, worn = 0, toget = 0, unknown = 0, total = #DOLL }
        for _, slot in ipairs(DOLL) do
            local id = GetInventoryItemID and S.Call(GetInventoryItemID, "player", slot)
            if type(id) ~= "number" then
                local link = GetInventoryItemLink and S.Call(GetInventoryItemLink, "player", slot)
                id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
            end
            out.slots[#out.slots + 1] = { slot = slot, id = id, state = id and "worn" or "toget" }
            if id then out.worn = out.worn + 1 else out.toget = out.toget + 1 end
        end
        return out
    end
    UI.WornSet = WornSet

    local function MakeSlotIcon(parent)
        local b = CreateFrame("Button", nil, parent)
        b:SetSize(34, 34)
        b.iconEdge = Style.Texture(b, "ARTWORK", COLORS.lineStrong)
        b.iconEdge:SetAllPoints()
        b.iconFill = Style.Texture(b, "ARTWORK", COLORS.raise)
        b.iconFill:SetDrawLayer("ARTWORK", 1)
        b.iconFill:SetPoint("TOPLEFT", 1, -1)
        b.iconFill:SetPoint("BOTTOMRIGHT", -1, 1)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetDrawLayer("ARTWORK", 2)
        b.icon:SetPoint("TOPLEFT", 1, -1)
        b.icon:SetPoint("BOTTOMRIGHT", -1, 1)
        b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b.worn = Style.Texture(b, "OVERLAY", COLORS.good)
        b.worn:SetSize(11, 11)
        b.worn:SetPoint("BOTTOMRIGHT", 3, -3)
        b.worn:Hide()
        b:SetScript("OnEnter", function(self)
            if self.itemId then ItemTip(self, self.itemId) else ns.Tooltip.Text(self, { self.slotName or "?", "Nothing here yet." }) end
        end)
        b:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
        b:SetScript("OnClick", function(self)
            if UI.OpenSlotPicker then UI.OpenSlotPicker(self.slot) elseif self.itemId then UI.ShowItem(self.itemId) end
        end)
        b.opens = "Best in Slot › Sheet with that slot's picker"
        return b
    end

    local SLOT_ART = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [15] = "Chest", [5] = "Chest", [9] = "Wrists", [10] = "Hands",
        [6] = "Waist", [7] = "Legs", [8] = "Feet", [11] = "Finger", [12] = "Finger", [13] = "Trinket", [14] = "Trinket",
        [16] = "MainHand", [17] = "SecondaryHand", [18] = "Ranged" }
    local function FillSlotIcon(b, e)
        b.slot, b.itemId = e.slot, e.id
        local info = e.id and ItemShown(e.id)
        if info then Want(e.id, info.it) end
        Style.PaintItemIcon(b, { icon = info and info.icon, quality = info and QualityRGB(info.quality),
            iconState = e.state == "unknown" and "unknown" or (e.state == "toget" and e.id and "toget") or (e.state == "worn" and "worn") or nil })
        b.icon:SetAlpha(1)
        if not e.id and e.state ~= "unknown" then
            -- An empty slot: the paper doll's own slot art, faint (the sheet's empty look).
            local tex = SLOT_ART[e.slot]
            local ok = tex and pcall(b.icon.SetTexture, b.icon, "Interface\\PaperDoll\\UI-PaperDoll-Slot-" .. tex)
            if ok then
                b.icon:SetTexCoord(0, 1, 0, 1)
                b.icon:SetAlpha(0.35)
                b.icon:Show()
            else
                b.icon:Hide()
            end
        else
            b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        end
    end

    local function BuildSetCard(parent)
        local c = Style.Card(parent, "Your Best in Slot set")
        c:SetLink("Open", function() if UI.OpenSlotPicker then UI.OpenSlotPicker(nil) end end)
        local p = c.content
        c.figure = Style.Text(p, "hero")
        c.figure:SetPoint("TOPLEFT", 6, -6)
        c.band = Style.Text(p, "meta")
        c.band:SetPoint("BOTTOMLEFT", c.figure, "BOTTOMRIGHT", 8, 3)
        c.toGo = Style.Text(p, "body", "RIGHT")
        c.toGo:SetPoint("BOTTOMRIGHT", c.figure, "BOTTOMRIGHT", 0, 0)
        c.toGo:SetPoint("RIGHT", -6, 0)
        c.meter = Style.Meter(p, 5)
        c.meter:SetPoint("TOPLEFT", 6, -42)
        c.meter:SetPoint("RIGHT", -6, 0)
        c.note = Style.Text(p, "meta")
        if c.note.SetWordWrap then c.note:SetWordWrap(true) end
        c.icons = {}
        c.legend = CreateFrame("Frame", nil, p)
        c.legend:SetHeight(15)
        c.legend.tags, c.legend.texts = {}, {}
        for i = 1, 3 do
            c.legend.tags[i] = Style.Tag(c.legend)
            c.legend.texts[i] = Style.Text(c.legend, "body")
        end
        c.closestLabel = Style.Text(p, "label")
        c.closestLabel:SetText("CLOSEST TO GET")
        c.closestRule = Style.HLine(p, COLORS.line)
        c.closest = {}
        c.opens = "Best in Slot › Sheet"

        function c:Fill(level)
            local data = UI.SetCardData and UI.SetCardData(level) or nil
            local bis = data ~= nil
            -- Without Best in Slot (Release A) the card is what you wear, with no link to a tab that is not there.
            if ns.LootBis then
                self.title:SetText("Your Best in Slot set")
                self:SetLink("Open", function() if UI.OpenSlotPicker then UI.OpenSlotPicker(nil) end end)
            else
                self.title:SetText("What you wear")
                self:SetLink(nil)
            end
            data = data or WornSet()
            self.data = data
            local w = (p:GetWidth() or 278)
            local y = 6
            if bis then
                self.figure:SetText(tostring(data.have or 0) .. " of " .. tostring(data.total or #DOLL))
                self.band:SetText(data.band or "")
                if type(data.toGo) == "number" then
                    -- With its error; green only past 2 errors above what you wear, else muted; a total
                    -- that leaves out an effect carries the unknown mark.
                    local err = type(data.toGoErr) == "number" and data.toGoErr or nil
                    local firm = err and data.toGo > 2 * err
                    -- "+4.2% +? ± 0.6 to go": the figure, the unknown mark, the error in t4.
                    local tone = Style.ToneHex(firm and "good" or "muted")
                    self.toGo:SetText(tone .. string.format("%+.1f%%", data.toGo) .. "|r"
                        .. (data.partial and (" " .. ns.UnknownText("+?")) or "")
                        .. (err and (" " .. Style.ToneHex("t4") .. string.format("\194\177 %.1f", err) .. "|r") or "")
                        .. tone .. " to go|r")
                elseif data.toGo == ns.UNKNOWN then self.toGo:SetText(Style.TagText("?", "unknown") .. " to go") else self.toGo:SetText("") end
                self.figure:Show() self.band:Show() self.toGo:Show() self.meter:Show()
                if data.frac then self.meter:SetValue(data.frac, nil, "accent") else self.meter:SetUnknown() end
                y = 6 + 26 + 10 + 5 + 10
                self.note:Hide()
            else
                self.figure:Hide() self.band:Hide() self.toGo:Hide() self.meter:Hide()
            end
            -- The 17 slots: 6 columns spread to the inner width, 9 between rows.
            local cols, size = 6, 34
            local inner = math.max(cols * size, w - 12)
            local step = (inner - size) / (cols - 1)
            for i, e in ipairs(data.slots) do
                local b = self.icons[i]
                if not b then b = MakeSlotIcon(p) self.icons[i] = b end
                local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", p, "TOPLEFT", 6 + math.floor(col * step + 0.5), -(y + row * (size + 9)))
                b.slotName = SlotText(nil)
                FillSlotIcon(b, e)
                b:Show()
            end
            for i = #data.slots + 1, #self.icons do self.icons[i]:Hide() end
            local rows = math.ceil(#data.slots / cols)
            y = y + rows * size + (rows - 1) * 9 + 10
            -- Legend: worn, to get, unknown.
            local L_ = self.legend
            L_:ClearAllPoints()
            L_:SetPoint("TOPLEFT", p, "TOPLEFT", 6, -y)
            L_:SetPoint("RIGHT", p, "RIGHT", -6, 0)
            local parts = { { "worn", "good", data.worn or 0 }, { "to get", "plain", data.toget or 0 }, { "?", "unknown", data.unknown or 0 } }
            local prev
            for i, part in ipairs(parts) do
                local tag, txt = L_.tags[i], L_.texts[i]
                tag:Set(part[1], part[2], false)
                tag:ClearAllPoints()
                if prev then tag:SetPoint("LEFT", prev, "RIGHT", 10, 0) else tag:SetPoint("LEFT", 0, 0) end
                txt:ClearAllPoints()
                txt:SetPoint("LEFT", tag, "RIGHT", 4, 0)
                txt:SetText(part[2] == "unknown" and (part[3] .. " unknown") or (part[1] == "to get" and (data.unsure or 0) > 0
                    and (tostring(part[3]) .. Style.ToneHex("muted") .. " + " .. data.unsure .. (data.unsure == 1 and " close call" or " close calls") .. "|r"))
                    or tostring(part[3]))
                prev = txt
                local on = part[2] ~= "unknown" or part[3] > 0
                tag:SetShown(on) txt:SetShown(on)
            end
            y = y + 15 + 10
            if not bis then
                -- Without the simulator: the one sentence of this screen about what is not built.
                self.note:ClearAllPoints()
                self.note:SetPoint("TOPLEFT", p, "TOPLEFT", 6, -y)
                self.note:SetPoint("RIGHT", p, "RIGHT", -6, 0)
                self.note:SetText(Style.ToneHex("t3") .. (ns.Sim and "No Best in Slot search yet: Best in Slot runs it."
                    or "Best in Slot arrives with the simulator") .. "|r")
                self.note:Show()
                self.closestLabel:Hide() self.closestRule:Hide()
                for _, r in ipairs(self.closest) do r:Hide() end
                return
            end
            self.closestLabel:ClearAllPoints()
            self.closestLabel:SetPoint("TOPLEFT", p, "TOPLEFT", 6, -y)
            self.closestRule:ClearAllPoints()
            self.closestRule:SetPoint("LEFT", self.closestLabel, "RIGHT", 8, 0)
            self.closestRule:SetPoint("RIGHT", p, "RIGHT", -6, 0)
            self.closestLabel:Show() self.closestRule:Show()
            y = y + 14 + 6
            local room = (p:GetHeight() or 0) - y - 4
            local fit = math.max(0, math.min(3, math.floor((room + 4) / (COMPACT_H + 4))))
            local list = data.closest or {}
            for i = 1, 3 do
                local row = list[i]
                local r = self.closest[i]
                if row and i <= fit then
                    if not r then r = MakeCompactRow(p) self.closest[i] = r end
                    r:ClearAllPoints()
                    r:SetPoint("TOPLEFT", p, "TOPLEFT", 6, -(y + (i - 1) * (COMPACT_H + 4)))
                    r:SetPoint("RIGHT", p, "RIGHT", -6, 0)
                    r:SetHeight(COMPACT_H)
                    r:Show()
                    FillDrop(r, row)
                    Want(row.item, r.info and r.info.it)
                elseif r then
                    r:Hide()
                end
            end
        end
        return c
    end

    function BuildOverview(parent)
        local v = CreateFrame("Frame", nil, parent)
        v:SetAllPoints()
        -- Left column: the character, then the set, full height, 286 wide.
        v.left = CreateFrame("Frame", nil, v)
        v.left:SetPoint("TOPLEFT")
        v.left:SetPoint("BOTTOMLEFT")
        v.left:SetWidth(286)
        v.card = BuildCharacterCard(v.left)
        v.card:SetPoint("TOPLEFT")
        v.card:SetPoint("TOPRIGHT")
        v.card:SetHeight(122)
        v.set = BuildSetCard(v.left)
        v.set:SetPoint("TOPLEFT", v.card, "BOTTOMLEFT", 0, -GAP)
        v.set:SetPoint("BOTTOMRIGHT")
        -- Right column: the band, Next upgrades, three dungeon tiles.
        v.right = CreateFrame("Frame", nil, v)
        v.right:SetPoint("TOPLEFT", v.left, "TOPRIGHT", GAP, 0)
        v.right:SetPoint("BOTTOMRIGHT")
        v.banner = MakeBanner(v.right)
        v.banner:SetPoint("TOPLEFT")
        v.banner:SetPoint("TOPRIGHT")
        v.banner:SetHeight(176)
        v.more = CreateFrame("Frame", nil, v.right)
        v.more:SetPoint("BOTTOMLEFT")
        v.more:SetPoint("BOTTOMRIGHT")
        v.more:SetHeight(14 + 5 + 110)
        v.moreLabel = Style.Text(v.more, "label")
        v.moreLabel:SetPoint("TOPLEFT", 0, 0)
        v.moreLabel:SetText("MORE DUNGEONS FOR YOUR LEVEL")
        v.tiles = {}
        v.next = Style.Card(v.right, "Next upgrades")
        v.next:OneLine()
        v.next:SetPoint("TOPLEFT", v.banner, "BOTTOMLEFT", 0, -GAP)
        v.next:SetPoint("TOPRIGHT", v.banner, "BOTTOMRIGHT", 0, -GAP)
        v.next:SetPoint("BOTTOM", v.more, "TOP", 0, GAP)
        v.next:SetLink("All upgrades", function() UI.ShowPage("foryou", "All upgrades") end)
        v.next.link.opens = "For you › All upgrades"
        v.scroll = Scroller(v.next.content)
        v.scroll.onView = LoadVisible
        v.empty = Style.Text(v.next.content, "body", "CENTER")
        v.empty:SetTextColor(COLORS.t3[1], COLORS.t3[2], COLORS.t3[3])
        v.empty:SetPoint("LEFT", 8, 0)
        v.empty:SetPoint("RIGHT", -8, 0)

        function v:Footer() return nil end

        -- Rows that fit the Next upgrades card: never cut, never scrolled (3 to 5; fewer only when the window is too short).
        function v:RowsFit()
            -- The card's content (under its header, whatever the look's header height): whole rows only.
            local h = self.next.content:GetHeight() or 0
            -- Not laid out yet (no height): the spec's three.
            if (self.next:GetHeight() or 0) < 26 + DROP_H then return 3 end
            return math.max(1, math.min(5, math.floor(h / DROP_H)))
        end

        function v:Refresh()
            local total = self:GetHeight() or 538
            local small = total < 480
            -- The band gives way (down to 112) so Next upgrades always holds two rows.
            local room = total - (14 + 5 + 110) - 2 * GAP - ((self.next.oneLine or 26) + 8 + 2 * DROP_H)
            self.banner:SetHeight(math.max(112, math.min(small and 150 or 176, math.floor(room))))
            self.card:Fill()
            local level = self.card.facts.level
            -- The set card and the tiles: the frames after the first (the first open shows at once).
            if self.warm then self.set:Fill(level) else Later(function() if self:IsShown() then self.set:Fill(level) end end) end
            -- The band: the place with the most expected gain per run (lootBest); by level until gains are known.
            local best = level and UI.BestSoon(level) or nil
            local pick = best and best.best
            local sim = ns.Sim ~= nil
            if pick then
                FillBanner(self.banner, pick.inst, { kicker = "Best for you right now", nameSize = 30, open = true,
                    line2 = sim and UI.BestNote(pick) or "ranked by level and drop chance" })
            elseif level then
                FillBanner(self.banner, Best(level), { kicker = "Best for you right now", nameSize = 30, open = true,
                    line2 = "ranked by level and drop chance" })
            else
                FillBanner(self.banner, nil, { kicker = "Best for you right now", nameSize = 30, emptyName = "Your level is hidden",
                    note = "Your level is hidden (?): pick a place in the Journal", tags = { { "?", "unknown" } } })
            end
            -- Next upgrades: the best item per slot by expected gain. Never gear the game says you cannot use.
            local n = self:RowsFit()
            local rows = level and UI.UpgradesSoon(level, "all", "all") or nil
            local nextUp = UI.NextUpgrades(rows, n)
            -- Without the simulator no gain is known: the sub says how the rows were picked.
            self.next.sub:SetText(not ns.Sim and (level and "by level and drop chance" or "")
                or rows and UI.GainCountText(rows.up, rows.partly, rows.unknownGain, " in All upgrades") or "")
            local s = self.scroll
            s:Begin()
            local listed = 0
            for _, r in ipairs(nextUp) do
                Drop(s, { item = r.item, chance = r.c.chance, from = r.c.from, where = r.c.where, reward = r.c.source == "quest" and "reward" or nil })
                listed = listed + 1
            end
            if #nextUp == 0 and level and rows and not ns.Sim then
                -- Release A (no simulator): the estimate list, gear for your level, best chance first.
                for _, c in ipairs(UI.CandidatesSoon(level, "all", "all") or {}) do
                    if listed >= n then break end
                    if Call("Usable", c.item) ~= false then
                        Drop(s, { item = c.item, chance = c.chance, from = c.from, where = c.where, reward = c.source == "quest" and "reward" or nil })
                        listed = listed + 1
                    end
                end
            end
            s:End()
            self.empty:ClearAllPoints()
            self.empty:SetPoint("TOP", self.next.content, "TOP", 0, -math.floor((self.next.content:GetHeight() or 150) / 3))
            self.empty:SetPoint("LEFT", 8, 0)
            self.empty:SetPoint("RIGHT", -8, 0)
            -- Still working the list out: the loading line, never "nothing better" before anything is known.
            local loading = level and not rows
            -- No firm upgrade, but drops that may be one (partly unknown, ?): never "nothing better".
            -- (One fixed line, the count is on the line above: the page redraws often while it builds.)
            local maybe = rows and ((rows.partly or 0) + (rows.unknownGain or 0)) or 0
            self.empty:SetText(listed == 0 and (loading and (HEX.muted .. "Loading\226\128\166|r")
                or (maybe > 0 and UI.MaybeLine())
                or ("Nothing better than what you wear, as far as " .. ns.NAME .. " knows.")) or "")
            self.empty:SetShown(listed == 0)
            -- More dungeons for your level: three tiles, 110 high, equal widths, left-aligned when fewer.
            if not self.warm then
                self.warm = true
                Later(function() if self:IsShown() then self:Refresh() end end)
                return
            end
            local r = level and Ranked("dungeon", level) or nil
            local list = {}
            local top = pick and pick.inst or Best(level)
            if r then
                for _, i in ipairs(Places(r.fits, level)) do
                    -- A place with no data yet is shown in the Journal's grid only, never picked here.
                    local same = i == top or i.forever
                    for _, id in ipairs(i.wings or {}) do if top and id == top.id then same = true end end
                    if not same then list[#list + 1] = i end
                end
            end
            local w = math.floor(((self.more:GetWidth() or 626) - 2 * GAP) / 3)
            for i = 1, 3 do
                local t = self.tiles[i]
                if list[i] then
                    if not t then t = MakeArtCard(self.more) self.tiles[i] = t end
                    t:ClearAllPoints()
                    t:SetPoint("TOPLEFT", self.more, "TOPLEFT", (i - 1) * (w + GAP), -(14 + 5))
                    t:SetSize(w, 110)
                    t:Show()
                    FillArtCard(t, list[i], w, 110)
                elseif t then
                    t:Hide()
                end
            end
        end
        return v
    end
end

---------------------------------------------------------------------------
-- For you › All upgrades: gear for your level, gains ? (no gains yet)
---------------------------------------------------------------------------
local SOURCES = { { key = "all", label = "All" }, { key = "dungeon", label = "Dungeons" }, { key = "raid", label = "Raids" },
    { key = "world", label = "Open world" }, { key = "quest", label = "Quests" } }

local function SlotMatch(slotKey, token)
    if slotKey == "all" then return true end
    for _, s in ipairs(SLOTS) do if s.key == slotKey then return s[token] == true end end
    return false
end

-- Gear for `level` from places that fit it: { item, chance, from, where, source, kind }, each item
-- once (its best source), best chance first; a quest reward counts as certain (you pick or get it),
-- never as an unknown chance. Built from the data only (never from what the client has loaded),
-- kept until the data or the level changes.
local QUEST_CERTAIN = 100

local function Effective(c)
    if c.source == "quest" or c.guaranteed then return QUEST_CERTAIN end
    return c.chance or -1
end

local function CandsName(level, source, slot)
    return "lootui:cands:" .. tostring(level) .. ":" .. (source or "all") .. ":" .. (slot or "all") .. ":" .. tostring(MyFaction())
        .. ":" .. tostring(Call("SideKey") or "both")
end

local function BuildCandidates(level, source, slot)
    local faction = MyFaction()
    local best, out = {}, {}
    -- ref: the level the item is for: a quest's own level (its rewards carry
    -- required level 0, "no requirement"), else the item's required level.
    local function consider(item, chance, from, where, src, kind, ref)
        local had = best[item]
        local c = { item = item, chance = chance, from = from, where = where, source = src, kind = kind }
        if had then
            if Effective(c) > Effective(had) then had.chance, had.from, had.where, had.source, had.kind = chance, from, where, src, kind end
            return
        end
        local it = Call("Item", item)
        if type(it) ~= "table" or NOT_GEAR[it.slot or ""] or not it.slot then return end
        if it.quality and it.quality < 2 then return end
        local lvl = ref
        if not lvl and it.reqLevel and it.reqLevel > 0 then lvl = it.reqLevel end
        if lvl and (lvl > level + 1 or lvl < level - 10) then return end
        if not SlotMatch(slot or "all", it.slot) then return end
        c.slot = it.slot
        best[item] = c
        out[#out + 1] = c
    end
    -- A step per row (each new item is decoded): one instance's or zone's
    -- rows in one go were stretches of 1-3 ms in the build.
    local function considerStep(...)
        consider(...)
        Data.Step()
    end
    local function quest(q)
        if faction and q.side and ((q.side == "A" and faction ~= "Alliance") or (q.side == "H" and faction ~= "Horde")) then return end
        if q.minLevel and q.minLevel > level + 1 then return end
        -- A quest a few levels above you is still one to do soon.
        local ref = q.level and math.max(1, q.level - 2) or nil
        for _, item in ipairs(q.reward or {}) do considerStep(item, nil, nil, QuestTitle(q), "quest", "quest", ref) end
        for _, item in ipairs(q.choice or {}) do considerStep(item, nil, nil, QuestTitle(q), "quest", "quest", ref) end
    end
    local function instances(kind)
        local r = Ranked(kind, level)
        local list = {}
        for _, i in ipairs(r.fits) do list[#list + 1] = i end
        for _, i in ipairs(r.coming) do if i.minLevel <= level + 2 then list[#list + 1] = i end end
        return list
    end
    for _, kind in ipairs({ "dungeon", "raid" }) do
        if source == "all" or source == kind or source == "quest" then
            for _, inst in ipairs(instances(kind)) do
                if source ~= "quest" then
                    for _, row in ipairs(DropList("instance", inst.id)) do considerStep(row.item, row.chance, row.from, inst.name, kind, row.kind) end
                end
                if source == "all" or source == "quest" then
                    for _, q in ipairs(List("Quests", inst.id)) do quest(q) Data.Step() end
                end
                Data.Step()
            end
        end
    end
    if source == "all" or source == "world" or source == "quest" then
        for _, z in ipairs(List("Zones")) do
            if z.minLevel and level >= z.minLevel - 2 and level <= (z.maxLevel or z.minLevel) then
                if source ~= "quest" then
                    for _, c in ipairs(List("Rares", z.id)) do
                        for _, row in ipairs(DropList("rare", c.id)) do considerStep(row.item, row.chance, c.id, c.name .. " · " .. z.name, "world", "rare") end
                    end
                    for _, c in ipairs(List("Mobs", z.id)) do
                        for _, row in ipairs(DropList("mob", c.id)) do considerStep(row.item, row.chance, c.id, c.name .. " · " .. z.name, "world", "mob") end
                    end
                end
                if source == "all" or source == "quest" then
                    for _, q in ipairs(List("Quests", z.id)) do quest(q) Data.Step() end
                end
                Data.Step()
            end
        end
    end
    -- Certain (quest rewards) and best chance first; an unknown chance is kept,
    -- after the known ones. Bucketed by whole percent, no comparator over
    -- hundreds of rows: within a bucket the exact chance, then the item id.
    local buckets = {}
    for _, c in ipairs(out) do
        local e = Effective(c)
        local k = e < 0 and -1 or math.floor(e)
        local b = buckets[k]
        if not b then b = {} buckets[k] = b end
        b[#b + 1] = c
    end
    -- One item once (best[item]): no two rows are equal, so a bucket sorted
    -- in steps (a big one was a long stretch at the end) is in one sort's order.
    local function less(x, y)
        local ex, ey = Effective(x), Effective(y)
        if ex ~= ey then return ex > ey end
        if (x.source == "quest") ~= (y.source == "quest") then return x.source == "quest" end
        return x.item < y.item
    end
    local sorted = {}
    for k = QUEST_CERTAIN, -1, -1 do
        local b = buckets[k]
        if b then
            if #b > 1 then b = ns.Utils.SortInSteps(b, less) end
            for _, c in ipairs(b) do sorted[#sorted + 1] = c end
            Data.Step()
        end
    end
    return sorted
end

function UI.Candidates(level, source, slot)
    if not level then return {} end
    return Data.Memo(CandsName(level, source, slot), tostring(ns.LOOT_DATA and ns.LOOT_DATA.v), function()
        return BuildCandidates(level, source or "all", slot or "all")
    end)
end

-- The candidates when they are built, else nil and a background build starts
-- (a page's first open must not walk every instance in its frame).
local function CandidatesSoon(level, source, slot)
    if not level then return {} end
    local name = CandsName(level, source, slot)
    -- Without a clock (the offline harness) every build counts as fast.
    if Data.Peek(name) or not (Data.Clock and Data.Clock()) then return UI.Candidates(level, source, slot) end
    Data.Background("job:" .. name, function()
        UI.Candidates(level, source, slot)
        UI.RefreshNext()
    end)
    return nil
end
UI.CandidatesSoon = CandidatesSoon

---------------------------------------------------------------------------
-- Gains on the page: All upgrades by expected gain (lootUpgrades), the best
-- place for you (lootBest), Next upgrades, Upgrades only, the run-status
-- line. The memos are built in the background (Data.Step), never in the
-- frame that draws them; the page redraws when they land.
---------------------------------------------------------------------------
do
local SEEN_MIN = 20   -- looted corpses before the chance you saw replaces the Classic one
UI.SEEN_MIN = SEEN_MIN

local function GainKey()
    local lt = L()
    return lt and lt.GainKey and lt.GainKey() or "nogain"
end

-- A gain known as a number (a table from Loot.Gain), or nil (`?`) + why.
local function GainOf(id)
    local lt = L()
    if not (lt and lt.Gain) then return nil, "nosim" end
    local g, why = lt.Gain(id)
    if type(g) ~= "table" or g == ns.UNKNOWN or type(g.pct) ~= "number" then return nil, why end
    return g
end
-- Loot.GainClass: "up" (a firm upgrade), "partly" (partly unknown), "unknown", "none" (no gain).
local function ClassOf(g)
    local lt = L()
    return lt and lt.GainClass and lt.GainClass(g) or "unknown"
end
-- A firm upgrade only: counted above the noise, nothing left out.
local function IsUp(g) return g ~= nil and ClassOf(g) == "up" end

-- A reward whose gain is ? that may still be gear for you: a weapon or armour (anything else,
-- a potion or a recipe, is no gear), not a one-hander against the two-hander you hold, not one
-- the item says is for other classes (Loot.ItemClassAllowed: its mask, kept per item), and of
-- a kind your class can use: its class and subclass (the client's instant info) through the
-- class-gear rule (Junk.ClassCanUse), on one table reused. (A class quest's rewards for other
-- classes are left out with the quest, in ScorePlace.)
local NOT_GEAR = { slot = true, twoHand = true }
local gearProbe = {}
function UI.MaybeGear(item, why)
    if NOT_GEAR[why or ""] then return false end
    if Call("ItemClassAllowed", item) == false then return false end
    local M = ns.Market
    local J = M and M.Junk
    local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not (J and J.ClassCanUse and instant) then return true end
    local ok, _, _, _, _, _, cls, sub = pcall(instant, item)
    if not ok or type(cls) ~= "number" then return true end
    local C = J.CLASS
    if C and cls ~= C.weapon and cls ~= C.armor then return false end
    gearProbe.class, gearProbe.sub = cls, sub
    return J.ClassCanUse(gearProbe) ~= false
end

-- The one count every place shows (Home, the Overview, the All upgrades header, a place's
-- score and tooltips): a gain of class `class` (Loot.GainClass) into counts.up (firm upgrades),
-- counts.partly (partly unknown), counts.unknownGain (?) or counts.none (no gain; only where
-- counts has that field: nobody shows it).
local COUNT_FIELD = { up = "up", partly = "partly", unknown = "unknownGain", none = "none" }
function UI.CountGain(counts, class)
    local k = COUNT_FIELD[class] or "unknownGain"
    if k == "none" and counts.none == nil then return end
    counts[k] = (counts[k] or 0) + 1
end
-- "2 upgrades  ·  4 partly unknown  ·  1 unknown" from such counts: the upgrades always (even
-- 0), the other terms only when above zero. One string a call (built when a page opens).
-- suffix: added when a partly unknown or ? term is there (the Overview's " in All upgrades").
function UI.GainCountText(up, partly, unknownGain, suffix)
    up, partly, unknownGain = up or 0, partly or 0, unknownGain or 0
    local word = up == 1 and " upgrade" or " upgrades"
    suffix = suffix or ""
    if partly > 0 then
        if unknownGain > 0 then return up .. word .. "  \194\183  " .. partly .. " partly unknown  \194\183  " .. unknownGain .. " unknown" .. suffix end
        return up .. word .. "  \194\183  " .. partly .. " partly unknown" .. suffix
    end
    if unknownGain > 0 then return up .. word .. "  \194\183  " .. unknownGain .. " unknown" .. suffix end
    return up .. word
end
UI.GainOf, UI.IsUp, UI.GainClassOf = GainOf, IsUp, ClassOf
function UI.IsUpgrade(id) return IsUp((GainOf(id))) end

-- "Upgrades only": whether item id stays, counted in `counter`. A firm upgrade stays; so do a
-- partly unknown gain and an unknown one (they may be upgrades: their figure with its mark, or
-- "?", says which they are), counted as partlyUp / unknownUp; only no gain is hidden (notUp).
function UI.UpKeep(id, counter)
    local lt = L()
    local g = lt and lt.Gain and lt.Gain(id)
    local class = ClassOf(g)
    if class == "none" then counter.notUp = (counter.notUp or 0) + 1 return false end
    if class == "partly" then counter.partlyUp = (counter.partlyUp or 0) + 1
    elseif class == "unknown" then counter.unknownUp = (counter.unknownUp or 0) + 1 end
    return true
end

-- What "Upgrades only" hid and kept, as note parts: { hidden, kept } (each nil when empty).
function UI.UpKeepNotes(counter, unit)
    local hidden, kept
    if (counter.notUp or 0) > 0 then hidden = Plural(counter.notUp, unit) .. " with no gain for you" end
    local k = {}
    if (counter.partlyUp or 0) > 0 then k[#k + 1] = counter.partlyUp .. " partly unknown" end
    if (counter.unknownUp or 0) > 0 then k[#k + 1] = counter.unknownUp .. " with gain ?" end
    if #k > 0 then kept = table.concat(k, ", ") .. " (they may be upgrades)" end
    return hidden, kept
end

-- The chance (0..100) an expected gain uses: what you saw over SEEN_MIN or
-- more looted corpses of that creature, else the Classic one; nil unknown.
local function ChanceFor(item, creature, classic)
    local lt = L()
    if lt and lt.SeenFrom and type(creature) == "number" and creature > 0 then
        local n, kills = lt.SeenFrom(item, creature)
        if type(kills) == "number" and kills >= SEEN_MIN then return (n or 0) / kills * 100, true end
    end
    return type(classic) == "number" and classic or nil, false
end
UI.ChanceFor = ChanceFor

-- A memo built off the frame: its value when built for `key`, else the last
-- one (or nil) while a background job builds the new one.
local function Soon(name, key, build)
    local v = Data.Peek(name)
    if type(v) == "table" and v.key == key then return v, true end
    -- Without a clock (the offline harness) every build counts as fast.
    if not (Data.Clock and Data.Clock()) then return build(), true end
    if not Data.JobState("job:" .. name) then
        Data.Background("job:" .. name, function()
            build()
            UI.RefreshNext()
        end)
    end
    return v, false
end

-- lootUpgrades: the candidates for your level with their gains, rows
-- { c, item, g, why, chance, seen, certain, ev, group } in this order:
-- 1 upgrades with a known (or certain) chance by expected gain (gain ×
-- chance), 2 upgrades with an unknown chance by gain, 3 gain unknown (?) by
-- chance, 4 no gain by gain. Groups 1 and 2 hold the firm upgrades and the
-- partly unknown gains (Loot.GainClass: they may be upgrades), sorted by the
-- counted figure. Counts (UI.CountGain): n, up (firm), partly, unknownGain.
function UI.UpgradesKey(level, source, slot)
    return GainKey() .. "|" .. Data.Key({ "lootSeen" }) .. "|" .. CandsName(level, source, slot)
end

function UI.Upgrades(level, source, slot)
    source, slot = source or "all", slot or "all"
    if not level then return { key = "", n = 0, up = 0, unknownGain = 0 } end
    local key = UI.UpgradesKey(level, source, slot)
    return Data.Memo("lootUpgrades:" .. source .. ":" .. slot, key, function()
        local rows = { key = key, n = 0, up = 0, partly = 0, unknownGain = 0 }
        for _, c in ipairs(UI.Candidates(level, source, slot)) do
            local g, why = GainOf(c.item)
            local r = { c = c, item = c.item, g = g, why = why }
            if c.source == "quest" or c.guaranteed then
                r.chance, r.certain = 100, true
            else
                r.chance, r.seen = ChanceFor(c.item, c.from, c.chance)
            end
            -- Classified and counted here, a step a row (UI.CountGain).
            local class = g and ClassOf(g) or "unknown"
            -- Kept on the row: Next upgrades reads it on every redraw (the list is memoized by the gains' key).
            r.class = class
            if class == "unknown" then r.group = 3
            elseif class == "none" then r.group = 4
            elseif r.chance then r.group, r.ev = 1, g.pct * r.chance / 100
            else r.group = 2 end
            rows.n = rows.n + 1
            UI.CountGain(rows, class)
            rows[#rows + 1] = r
            Data.Step()
        end
        local NumKey = ns.Utils.NumKey
        -- Sorted in steps: a thousand rows at the end of the walk were one long stretch.
        ns.Utils.SortBy(rows, function(r)
            if r.group == 1 then return "1" .. NumKey(r.ev, true) end
            if r.group == 3 then return "3" .. NumKey(r.chance or -1, true) end
            return r.group .. NumKey(r.g.pct, true)
        end, Data.Step)
        -- Home's Loot line counts this list: read again (Nav.StatusChanged).
        if source == "all" and slot == "all" then
            if UI.CountsFresh then UI.CountsFresh(rows) end
            if ns.Nav and ns.Nav.StatusChanged then ns.Nav.StatusChanged("loot") end
        end
        return rows
    end)
end

function UI.UpgradesSoon(level, source, slot)
    if not level then return nil, true end
    source, slot = source or "all", slot or "all"
    return Soon("lootUpgrades:" .. source .. ":" .. slot, UI.UpgradesKey(level, source, slot),
        function() return UI.Upgrades(level, source, slot) end)
end

-- Next upgrades: the best item per slot (a pair is one slot) by expected
-- gain, upgrades with a known chance first; never what you cannot use.
local GROUP_OF = {}
for _, s in ipairs(SLOTS) do
    for k, v in pairs(s) do if v == true then GROUP_OF[k] = s.key end end
end
function UI.NextUpgrades(rows, n)
    local out, used = {}, {}
    for _, r in ipairs(rows or {}) do
        -- Rows are sorted by group: past the upgrades (unknown, not better) nothing more qualifies.
        -- Only firm upgrades: a partly unknown gain is listed on All upgrades, marked.
        if #out >= (n or 3) or r.group > 2 then break end
        -- The row's class from the list's build (UI.Upgrades); a slot already taken is skipped
        -- before the usable check (the walk passes many partly unknown rows on every redraw).
        local gk = GROUP_OF[r.c.slot or ""] or r.c.slot or "?"
        if not used[gk] and (r.class or ClassOf(r.g)) == "up" and Call("Usable", r.item) ~= false then
            used[gk] = true
            out[#out + 1] = r
        end
    end
    return out
end

-- One place's expected gain per run: Σ over its drops of gain × chance (the
-- chance you saw when you have enough looted corpses, else Classic), plus
-- the gain of its quest rewards (a choice: the best one). Drops with an
-- unknown chance are counted, not added; a ? gain and a partly unknown one are
-- counted apart, never added (only firm upgrades score).
local function ScorePlace(inst, level, faction)
    local e = { inst = inst, score = 0, ups = 0, unknownChance = 0, unknownGain = 0 }
    local lo = inst.minLevel or level
    e.fit = math.abs(level - (lo + (inst.maxLevel or lo)) / 2)
    for _, row in ipairs(DropList("instance", inst.id)) do
        if Call("Usable", row.item) ~= false then
            local g = GainOf(row.item)
            local class = ClassOf(g)
            if class ~= "up" then
                UI.CountGain(e, class)
            else
                e.ups = e.ups + 1
                local ch = ChanceFor(row.item, row.from, row.chance)
                if ch then e.score = e.score + g.pct * ch / 100 else e.unknownChance = e.unknownChance + 1 end
            end
        end
        Data.Step()
    end
    for _, q in ipairs(List("Quests", inst.id)) do
        local enemy = faction and q.side and ((q.side == "A" and faction ~= "Alliance") or (q.side == "H" and faction ~= "Horde"))
        -- A class quest for other classes gives you nothing (its rewards are theirs).
        if not enemy and Call("QuestForMe", q) == false then enemy = true end
        if not enemy then
            -- The class first: whether you can use it is read only for a firm or a partly
            -- unknown gain (reading it allocates). A reward whose gain is ? counts with the
            -- place's ? gains from the gain alone (no usability read).
            for _, item in ipairs(q.reward or {}) do
                local g, why = GainOf(item)
                local class = ClassOf(g)
                if class == "unknown" then
                    if UI.MaybeGear(item, why) then UI.CountGain(e, class) end
                elseif (class == "up" or class == "partly") and Call("Usable", item) ~= false then
                    if class == "up" then e.score, e.ups = e.score + g.pct, e.ups + 1
                    else UI.CountGain(e, class) end
                end
            end
            -- A choice: the best firm one; else one that may be (partly unknown, then ?).
            local pick, maybe, unknown
            for _, item in ipairs(q.choice or {}) do
                local g, why = GainOf(item)
                local class = ClassOf(g)
                if class == "up" and (not pick or g.pct > pick) and Call("Usable", item) ~= false then pick = g.pct
                elseif class == "partly" and not maybe and Call("Usable", item) ~= false then maybe = true
                elseif class == "unknown" and not unknown and UI.MaybeGear(item, why) then unknown = true end
            end
            if pick then e.score, e.ups = e.score + pick, e.ups + 1
            elseif maybe then UI.CountGain(e, "partly")
            elseif unknown then UI.CountGain(e, "unknown") end
        end
        Data.Step()
    end
    return e
end
UI.ScorePlace = ScorePlace

-- lootBest: every dungeon and raid that fits your level, best expected gain
-- per run first; ties by the number of upgrades, then the level fit.
-- { key, list, byId, best (nil while no place has an upgrade) }.
function UI.BestKey(level)
    return GainKey() .. "|" .. Data.Key({ "lootSeen" }) .. "|" .. tostring(level) .. "|" .. tostring(MyFaction()) .. "|"
        .. tostring(Call("SideKey")) .. "|" .. tostring(ns.LOOT_DATA and ns.LOOT_DATA.v)
end

function UI.BestFor(level)
    if not level then return nil end
    local key = UI.BestKey(level)
    return Data.Memo("lootBest", key, function()
        local faction = MyFaction()
        local out = { key = key, list = {}, byId = {} }
        for _, kind in ipairs({ "dungeon", "raid" }) do
            for _, inst in ipairs(Ranked(kind, level).fits) do
                local e = ScorePlace(inst, level, faction)
                out.list[#out.list + 1] = e
                out.byId[inst.id] = e
            end
        end
        table.sort(out.list, function(a, b)
            if a.score ~= b.score then return a.score > b.score end
            if a.ups ~= b.ups then return a.ups > b.ups end
            if a.fit ~= b.fit then return a.fit < b.fit end
            return tostring(a.inst.name) < tostring(b.inst.name)
        end)
        local top
        for _, e in ipairs(out.list) do if not e.inst.forever then top = e break end end
        out.best = top and (top.score > 0 or top.ups > 0) and top or nil
        -- Home's Loot line names the best place: read again (Nav.StatusChanged).
        if ns.Nav and ns.Nav.StatusChanged then ns.Nav.StatusChanged("loot") end
        return out
    end)
end

function UI.BestSoon(level)
    if not level then return nil, true end
    return Soon("lootBest", UI.BestKey(level), function() return UI.BestFor(level) end)
end

function UI.BestNote(e)
    return string.format("Expected gain per run %+.1f%%", e.score) .. "  ·  " .. UI.GainCountText(e.ups, e.partly)
        .. (e.unknownChance > 0 and ("  ·  + " .. Plural(e.unknownChance, "drop") .. " with unknown chance") or "")
end

-- A place's upgrades from the last lootBest (cards, tooltips; never builds).
function UI.UpgradesAt(id)
    local v = Data.Peek("lootBest")
    return type(v) == "table" and v.byId and v.byId[id] or nil
end

function UI.UpgradesText(id)
    local e = UI.UpgradesAt(id)
    if not e then return "upgrades " .. Unknown("?") end
    return Plural(e.ups, "upgrade") .. (e.score > 0 and string.format(" (%+.1f%% a run)", e.score) or "")
        .. ((e.partly or 0) > 0 and ("  \194\183  " .. e.partly .. " partly unknown") or "")
        .. (e.unknownGain > 0 and ("  ·  " .. e.unknownGain .. " drops with gain " .. Unknown("?")) or "")
end

-- Home's "best: <place>": the last lootBest, else the level fit (never builds).
function UI.BestPlace()
    local v = Data.Peek("lootBest")
    if type(v) == "table" and v.best then return v.best.inst.name end
    local b = Best(PlayerLevel())
    return b and b.name or nil
end

-- Home's upgrade count: the last All upgrades list (never builds): firm upgrades, partly
-- unknown, ?; nil when not built. While it is built again for a new key (a gear change, a new
-- run): nil, nil, nil, true (its old counts are not current).
-- (The key is worked out again only when the list or a source the gains follow changed: it
-- reads your fingerprint, too dear for every redraw.)
local staleOf, staleSerial, staleNow
local function GainSerial()
    local V = Data.Version
    if not V then return 0 end
    return V("lootSim") + V("gear") + V("lootRun")
end
-- A list just built is current: no key to work out for it.
function UI.CountsFresh(rows) staleOf, staleSerial, staleNow = rows, GainSerial(), false end
function UI.UpgradeCount()
    local v = Data.Peek("lootUpgrades:all:all")
    if type(v) ~= "table" then return nil end
    local serial = GainSerial()
    if staleOf ~= v or staleSerial ~= serial then
        local level = PlayerLevel()
        staleOf, staleSerial = v, serial
        staleNow = level ~= nil and v.key ~= UI.UpgradesKey(level, "all", "all")
        -- Out of date: "upgrades …" until the list is built again (the Loot page or the run
        -- after login builds it, and it lands through Nav.StatusChanged); never started from
        -- here (a status read on Home or another page would cost a whole build).
        if staleNow then return nil, nil, nil, true end
    end
    if staleNow then return nil, nil, nil, true end
    return v.up, v.partly or 0, v.unknownGain or 0
end

-- A place's upgrades in a few words (map pins, place tooltips): { text, tone }. Firm upgrades
-- in the good tone; with none, what may be (partly unknown, ?) in the unknown tone; "nothing
-- better" only when every drop is known to gain nothing. e: a place from UI.UpgradesAt.
-- The parts of a place's upgrades, in order (pins and tiles say the same): firm upgrades
-- (good), partly unknown (unknown, the first left out of a tile row that does not fit), the
-- ? tag; appended to `into` as tag specs. Nothing when all three are zero.
-- The tag specs are kept (one per count; the ? tag's two are constants): a tile redraw makes none.
do
    local Q_TAG, Q_TAG_OPT = { "upgrades", "unknown" }, { "upgrades", "unknown", optional = true }
    local upTags, partlyTags = {}, {}
    function UI.PlaceGainParts(ups, partly, unknownGain, into)
        if ups > 0 then
            local t = upTags[ups]
            if not t then t = { Plural(ups, "upgrade"), "good" } upTags[ups] = t end
            into[#into + 1] = t
        end
        if partly > 0 then
            local t = partlyTags[partly]
            if not t then t = { partly .. " partly unknown", "unknown", optional = true } partlyTags[partly] = t end
            into[#into + 1] = t
        end
        if unknownGain > 0 then into[#into + 1] = (ups + partly > 0) and Q_TAG_OPT or Q_TAG end
        return into
    end
    -- A pin's words, kept per (upgrades, partly unknown, ?) count: a hover makes nothing new.
    local words = {}
    function UI.PlaceGainWords(e)
        if type(e) ~= "table" then return { Style.TagText("upgrades", "unknown"), "unknown" } end
        local ups, partly, unknownGain = e.ups or 0, e.partly or 0, e.unknownGain or 0
        if ups == 0 and partly == 0 and unknownGain == 0 then return { Style.ToneHex("muted") .. "nothing better|r", "muted" } end
        local key = ups < 1000 and partly < 1000 and unknownGain < 1000 and ((ups * 1000 + partly) * 1000 + unknownGain) or nil
        local hit = key and words[key]
        if hit then return hit end
        local parts = {}
        for i, p in ipairs(UI.PlaceGainParts(ups, partly, unknownGain, {})) do
            parts[i] = p[2] == "good" and (Style.ToneHex("good") .. p[1] .. "|r")
                or (p[1] == "upgrades" and Style.TagText("upgrades", "unknown")) or (Style.ToneHex("unknown") .. p[1] .. "|r")
        end
        hit = { table.concat(parts, Style.ToneHex("muted") .. "  \194\183  |r"), ups > 0 and "good" or "unknown" }
        if key then words[key] = hit end
        return hit
    end
end

-- The gains runner's pick after a weights run (inside a background job):
-- weapons nobody simulated (weights cannot rate them), then the best
-- estimates, never what you cannot use.
local WEAPON = { INVTYPE_WEAPON = true, INVTYPE_2HWEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true,
    INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true }
UI.MAX_WEAPONS = 4
function UI.TopItems(n)
    local level = PlayerLevel()
    if not level then return {} end
    local rows = UI.Upgrades(level, "all", "all")
    -- Loot.Usable holds the pause points while it reads an item (it works inside a pcall), and
    -- one read is up to 1.5 ms: a pause before each that ends the slice unless that much is left.
    local function Usable(item)
        Data.Step(Data.VIEW_MS)
        return Call("Usable", item) ~= false
    end
    local out, weapons = {}, 0
    for i, r in ipairs(rows) do
        if i % 32 == 0 then Data.Step() end
        if weapons >= UI.MAX_WEAPONS or #out >= n then break end
        if r.group == 3 and r.why == "needsSim" and WEAPON[r.c.slot or ""] and Usable(r.item) then
            out[#out + 1] = r.item
            weapons = weapons + 1
        end
    end
    for i, r in ipairs(rows) do
        if i % 32 == 0 then Data.Step() end
        if #out >= n then break end
        if r.g and r.g.est and IsUp(r.g) and Usable(r.item) then out[#out + 1] = r.item end
    end
    return out
end

-- Gear's slot numbers -> the slot filter of All upgrades.
local SLOT_KEY = { [1] = "head", [2] = "neck", [3] = "shoulder", [15] = "back", [5] = "chest", [9] = "wrist", [10] = "hands",
    [6] = "waist", [7] = "legs", [8] = "feet", [11] = "finger", [12] = "finger", [13] = "trinket", [14] = "trinket",
    [16] = "main", [17] = "off", [18] = "ranged" }
UI.SLOT_KEY = SLOT_KEY

-- Gear › Gear, a slot: All upgrades for that slot.
function UI.ShowUpgradesForSlot(gearSlot)
    state.slot = SLOT_KEY[tonumber(gearSlot) or 0] or "all"
    state.item = nil
    return UI.ShowPage("foryou", "All upgrades")
end

-- "Upgrades only": a tool option of the page (saved per character).
function UI.UpgradesOnly() return PageOpt("upgrades") and true or false end

function UI.UpgradesSwitch(parent)
    local label = Style.Text(parent, "body", "RIGHT")
    local sw = Style.Switch(parent, function(on)
        PageOpt("upgrades", on and true or false)
        UI.Refresh()
    end, { "Upgrades only", "Shows drops that gain you, and those that may: a gain partly unknown or ? stays, marked so. "
        .. "Drops with no gain for you are hidden and counted." })
    sw:SetPoint("TOPRIGHT", 0, -4)
    label:SetPoint("RIGHT", sw, "LEFT", -6, 0)
    label:SetText("Upgrades only")
    return sw, label
end

-- What "Upgrades only" hid on a page (counters filled by UI.UsableRows).
function UI.UpgradesNote(s, counter)
    if not UI.UpgradesOnly() then return end
    local hidden, kept = UI.UpKeepNotes(counter, "drop")
    if hidden then Note(s, Muted("Hidden (Upgrades only): " .. hidden .. ".")) end
    if kept then Note(s, Muted("Kept (Upgrades only): " .. kept .. ".")) end
end

-- The run-status line on For you: what the simulator does for your gains
-- (running / paused (combat) / old model / ...), with Run my gains. Its text
-- follows the run while it is shown (twice a second, the line only).
local function StatusText()
    local lt = L()
    local st = lt and lt.SimStatus and lt.SimStatus()
    return st or { kind = "nosim", text = "the simulator needs a game restart (new files)" }
end

-- The run strip (spec 13): accent-tinted, while gains or a Best in Slot run go on; with
-- lootSimAuto off it says the gains are not up to date and holds the page's one Run now.
local function MakeRunStrip(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(26)
    f.bg = Style.Texture(f, "BACKGROUND", COLORS.accent)
    f.bg:SetAlpha(0.08)
    f.bg:SetAllPoints()
    Style.Border(f, COLORS.accent)
    f.label = Style.Text(f, "label")
    f.label:SetTextColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3])
    f.label:SetPoint("LEFT", 8, 0)
    f.label:SetText("SIMULATING")
    f.meter = Style.Meter(f, 5)
    f.meter:SetPoint("LEFT", f.label, "RIGHT", 10, 0)
    f.meter:SetWidth(220)
    f.what = Style.Text(f, "body")
    f.what:SetTextColor(COLORS.t1[1], COLORS.t1[2], COLORS.t1[3])
    f.what:SetPoint("LEFT", f.meter, "RIGHT", 10, 0)
    f.more = Style.Text(f, "meta")
    f.more:SetPoint("LEFT", f.what, "RIGHT", 8, 0)
    f.stop = Style.Button(f, "Stop", 50, function()
        local lt = L()
        if f.mode == "stale" then
            if lt and lt.RunGains then lt.RunGains("mine") end
        elseif lt and lt.StopGains then lt.StopGains() end
        f:Sync()
    end, "Stops the run: computation only, nothing else changes.", { small = true })
    f.stop:SetPoint("RIGHT", -6, 0)
    f.more:SetPoint("RIGHT", f.stop, "LEFT", -8, 0)
    f.stop.opens = "stops the gains run / Run now (computation only)"
    -- true when it has something to say.
    function f:Sync()
        local st = StatusText()
        self.kind = st.kind
        local running = st.kind == "running" or st.kind == "paused" or st.kind == "queued"
        local stale = not running and Setting("lootSimAuto") == false and (st.kind == "none" or st.kind == "old")
        self.mode = running and "run" or (stale and "stale") or nil
        if running then
            self.label:SetText("SIMULATING")
            self.meter:Show()
            self.meter:SetValue(st.progress or 0, nil, "accent")
            self.what:SetText(tostring(st.text or ""))
            self.more:SetText(st.kind == "paused" and "waits while you are in combat" or "waits while you are in combat")
            self.stop:SetLabel("Stop")
            self.stop:SetKind(nil)
        elseif stale then
            self.label:SetText("GAINS")
            self.meter:Hide()
            self.what:SetText("Gains are not up to date")
            self.more:SetText("")
            self.stop:SetLabel("Run now")
            self.stop:SetKind("primary")
            local why = InCombat() and "not in combat" or nil
            self.stop:SetEnabled(why == nil, why)
        end
        return self.mode ~= nil
    end
    f:SetScript("OnUpdate", function(self, elapsed)
        self.wait = (self.wait or 0) + (elapsed or 0)
        if self.wait < 0.5 then return end
        self.wait = 0
        if self.mode == "run" then
            local had = self.mode
            self:Sync()
            if self.mode ~= had then UI.RefreshSoon() end
        end
    end)
    return f
end
UI.MakeRunStrip = MakeRunStrip

-- The old run-status row is gone from the lists (15a #14: the run strip under the tab bar holds it).
function UI.StatusRow(s) return nil end
UI.SimStatusText = StatusText

-- Gear › Ledger: what the simulator predicted for this item's stat change
-- against what Gear measured on your character sheet, and the gain each
-- makes with your weights (lines for the item detail).
local LEDGER_LABEL = { str = "Str", agi = "Agi", sta = "Sta", int = "Int", spi = "Spi", ap = "AP", rap = "RAP", crit = "Crit",
    hit = "Hit", spell = "Spell", scrit = "Spell crit", shit = "Spell hit", mana = "Mana" }
local LEDGER_PCT = { crit = true, hit = true, scrit = true, shit = true }
local function Signed(k, v)
    if LEDGER_PCT[k] then return string.format("%+.2f%%", v) end
    return string.format("%+d", math.floor(v + (v >= 0 and 0.5 or -0.5)))
end
function UI.LedgerLines(id)
    local lt = L()
    if not (lt and lt.LedgerCheck) then return nil end
    local c, why = lt.LedgerCheck(id)
    if not c then return { Muted("Gear's ledger: " .. tostring(why)) } end
    local parts, off = {}, 0
    for _, r in ipairs(c.rows) do
        if not r.ok then off = off + 1 end
        parts[#parts + 1] = (r.ok and "" or HEX.gold) .. (LEDGER_LABEL[r.key] or r.key) .. " " .. Signed(r.key, r.predicted)
            .. " / " .. Signed(r.key, r.measured) .. (r.ok and "" or "|r")
    end
    local lines = { "Predicted / measured (Gear): " .. (#parts > 0 and table.concat(parts, ", ") or Muted("no change")) }
    if c.predictedGain and c.measuredGain then
        lines[#lines + 1] = "Gain: predicted " .. Style.Approx() .. " " .. string.format("%+.1f%%", c.predictedGain) .. ", measured " .. Style.Approx() .. " "
            .. string.format("%+.1f%%", c.measuredGain) .. Muted("  (your weights)")
    end
    if off > 0 then lines[#lines + 1] = Muted(Plural(off, "stat") .. " differ: a buff, a talent or an effect the tooltips do not list") end
    return lines
end

-- Gear › Ledger › New items, a row: the item detail with that comparison.
function UI.ShowLedgerItem(id)
    id = ItemIdOf(id)
    if not id then return false end
    state.ledger = id
    return UI.ShowItem(id)
end

end

local KIND_WORD, StarSpec, StarDrawn, BuildUpgrades
do
    KIND_WORD = { boss = "boss", trash = "trash", rare = "rare", mob = "mob", quest = "quest reward" }
    local SOURCE_TAG = { dungeon = { "Dungeon", "plain" }, raid = { "Raid", "plain" }, world = { "World", "plain" }, quest = { "Quest", "compare" },
        crafted = { "Crafted", "accent" }, ah = { "Auction", "plain" } }

    -- The star of a dense list (All upgrades, search results): the list's row button, 22 wide,
    -- drawn as the star glyph; one click toggles the wishlist (never selects the row).
    local STAR_W = 22
    function StarSpec(item)
        if not item.itemId then return nil end
        local on = Wished(item.itemId)
        return { label = "", width = STAR_W, star = on, tooltip = { on and "On your wishlist" or "Add to your wishlist",
            on and "Click: take it off." or "Click: " .. ns.NAME .. " tells you once when it drops." },
            onClick = function(it) if it.itemId then ToggleWish(it.itemId) end end }
    end
    UI.StarSpec = StarSpec

    -- Paints the stars of the rows a list drew (its row buttons): filled accent on, outline t4 off.
    function StarDrawn(list)
        local draw = list.Draw
        list.Draw = function(self, ...)
            draw(self, ...)
            for _, r in ipairs(self.rows or {}) do
                local rb = r.rowButton
                if rb and rb:IsShown() then
                    if not rb.star then
                        rb.star = Style.Glyph(rb, "staroff", 13, "t4")
                        rb.star:SetPoint("CENTER")
                        rb:SetHeight(STAR_W - 4)
                        rb.opens = "toggles the wishlist"
                    end
                    local on = r.item and r.item.itemId and Wished(r.item.itemId)
                    rb.star:SetGlyph(on and "star" or "staroff")
                    rb.star:SetTone(on and "accent" or "t4")
                end
            end
        end
        return list
    end
    UI.StarDrawn = StarDrawn

    local UP_CHIPS = { { key = "all", label = "All" }, { key = "dungeon", label = "Dungeon" }, { key = "quest", label = "Quest" },
        { key = "world", label = "World" }, { key = "crafted", label = "Crafted" }, { key = "ah", label = "Auction House" } }

    function BuildUpgrades(parent)
        local v = CreateFrame("Frame", nil, parent)
        v:SetAllPoints()
        v.chips = Style.Chips(v, UP_CHIPS, function(key)
            state.source = key
            UI.Refresh()
        end)
        v.chips:SetPoint("TOPLEFT", 0, 0)
        v.slot = Style.Button(v, "", 120, nil, "Pick a slot.", { title = "Slot", small = true })
        v.slot:SetPoint("LEFT", v.chips, "RIGHT", 8, 0)
        Dropdown(v.slot, function()
            return Style.ChoiceItems(SLOTS, state.slot, function(key) state.slot = key UI.Refresh() end)
        end)
        v.against = Style.Text(v, "meta", "RIGHT")
        v.against:SetPoint("TOPRIGHT", 0, -4)
        v.against:SetText("against what you wear now")
        v.card = Style.Card(v, "")
        v.card:SetPoint("TOPLEFT", 0, -(22 + GAP))
        v.card:SetPoint("BOTTOMRIGHT")
        v.card.title:SetText("Upgrades")
        -- Item rows (44 high: icon 34, name, slot · from · auction, source tag, chance, gain, star) under
        -- the group lines, each drawn only near the view (a level's list is a thousand rows).
        v.scroll = Scroller(v.card.content)
        v.scroll.onView = LoadVisible
        local function FillUp(f, it)
            local r = it.up
            local c = r.c
            local price = Call("AuctionPrice", c.item)
            local st = SOURCE_TAG[c.source] or SOURCE_TAG[c.kind]
            -- One source tag a row: a quest reward's chance cell already reads "quest".
            local tag = c.source ~= "quest" and (st and { st[1], st[2] } or { "?", "unknown" }) or nil
            FillDrop(f, { item = c.item, from = c.from, where = c.where, reward = c.source == "quest" and "reward" or nil,
                chance = r.seen and r.chance or c.chance, tag = tag,
                extra = type(price) == "number" and ("auction " .. ns.Money(price)) or nil })
            if r.seen and type(r.chance) == "number" then f.chanceLine = "Chance: " .. ChanceText(r.chance, true) .. Muted("  (what you saw)") end
            if r.ev or (r.g and r.g.nothingCounted) then
                local lt = L()
                local mark = lt and lt.GainMark and lt.GainMark(r.g)
                if r.g and r.g.nothingCounted then
                    f.seenLine = "Expected gain: " .. Unknown("?") .. Muted(" (its effect is not counted)")
                elseif mark then
                    f.seenLine = "Expected gain: " .. Style.ToneHex("t1") .. string.format("%+.2f%%", r.ev) .. "|r" .. Unknown(mark)
                        .. Muted(" (counted part \195\151 drop chance)")
                else
                    f.seenLine = "Expected gain: " .. string.format("%+.2f%%", r.ev) .. Muted(" (gain \195\151 drop chance)")
                end
            end
        end
        -- The list's rows (Data.List fills it; tests read items): drawn into the scroller.
        v.list = { items = {} }
        function v.list.SetItems(list, items)
            local s = v.scroll
            -- The same rows (a refresh with nothing new in the list): the drawn rows are filled again
            -- (selection, stars), the places stay.
            if items == list.items and s.lazy[1] and s:Width() == s.w then
                for _, e in ipairs(s.drawn) do if e.frame then e.fill(e.frame, e.data) end end
                s:ShowLazy()
                return
            end
            -- The same shape (a gains update moves rows within the same groups: the same headers, the
            -- same count of rows under each): every place stays, each row's place takes its new row, and
            -- the drawn rows go back to the pool, as a new list's do, for ShowLazy to fill again within
            -- its share of the frame. Placing a thousand rows again on every update was most of this
            -- redraw and of its garbage, in the frame the page is drawn in.
            local shape = s.shape
            if shape and #items == shape.n and s.lazy[1] and s:Width() == s.w then
                local same = true
                for i, it in ipairs(items) do
                    local arg = it._arg
                    local want = shape[i]
                    if it.header or (arg and arg.header) then
                        if want ~= (it.text or (arg and arg.text) or "") then same = false break end
                    elseif not (it.up and want == true) then
                        same = false
                        break
                    end
                end
                if same then
                    list.items = items
                    UI.ReleaseDrawn(s)
                    local lazy, j = s.lazy, 0
                    for _, it in ipairs(items) do
                        if it.up then
                            j = j + 1
                            lazy[j].data = it
                        end
                    end
                    s:ShowLazy()
                    if s.onView then s.onView(s) end
                    return
                end
            end
            list.items = items
            s:Begin()
            -- What every row shares, for this width (Begin measured it).
            local mt = s.rowShape
            if not (mt and mt.__index.w == s.w) then
                mt = { __index = { kind = "drop", make = MakeDropRow, fill = FillUp, h = DROP_H, x = 0, w = s.w } }
                s.rowShape = mt
            end
            -- What the same-shape path above compares: a header's text, or true for an item row; none
            -- when the list holds anything else (a state line). One table, kept.
            shape = s.shapeBuf or {}
            s.shapeBuf, shape.n = shape, #items
            for i, it in ipairs(items) do
                local arg = it._arg
                if it.header or (arg and arg.header) then
                    if s.y > 0 then s:Gap(6) end
                    local text = it.text or (arg and arg.text) or ""
                    if shape then shape[i] = text end
                    Title(s, text)
                elseif it.up then
                    if shape then shape[i] = true end
                    UI.LazyShared(s, mt, it)
                else
                    shape = nil
                    -- A state line (loading, empty): body t3, at a third of the card's height.
                    local h = math.max(40, math.floor((v.card.content:GetHeight() or 300) / 3))
                    s:Gap(h - 20)
                    local n = s:Take("note", MakeNote)
                    n.text:SetText(it.text or "")
                    n.text:SetJustifyH("CENTER")
                    n.text:SetWidth(math.max(40, s.w - 4))
                    s:Put(n, 20)
                end
            end
            s.shape = shape
            s:End()
        end
        -- the list's own note line (tests read it): what the gain is counted against
        v.note = Style.Text(v.card, "meta")
        v.note:Hide()

        function v:Footer() return nil end

        function v:Refresh()
            local src = state.source
            if src ~= "all" and src ~= "dungeon" and src ~= "quest" and src ~= "world" and src ~= "crafted" and src ~= "ah" then src = "all" state.source = "all" end
            self.chips:Select(src)
            for _, s in ipairs(SLOTS) do if s.key == state.slot then self.slot:SetLabel(s.label .. "  " .. Style.Arrow("down")) end end
            local level = PlayerLevel()
            local usableOnly = UI.UsableOnly()
            local prof = usableOnly and tostring(Call("ProficiencyKey")) or "-"
            -- Crafted and Auction House: no candidate source yet (counts 0).
            local listSource = (src == "crafted" or src == "ah") and "none" or src
            local rows = level and listSource ~= "none" and UI.UpgradesSoon(level, listSource, state.slot) or nil
            -- The foot names what the gain counts for the goal (Leveling below level 60, D-3300).
            self.card:SetFoot(ns.LootGoals and ns.LootGoals.GainFoot(Style.Approx() == "~" and "~" or "\226\137\136")
                or "Gain: your damage with the item against what you wear now; ~ = estimated from your stat weights.")
            if level and listSource ~= "none" and not rows then
                self.list:SetItems({ { text = Muted("Working out your gains for level " .. level .. "...") } })
                self.note:SetText(Muted("Working out your gains..."))
                return
            end
            -- Chip counts from the whole list: counted once per list (a thousand rows walked on
            -- every refresh was a fifth of the redraw).
            local all = level and UI.UpgradesSoon(level, "all", state.slot) or nil
            if all then
                local counts = self.countsOf == all and self.counts
                if not counts then
                    counts = { all = 0, dungeon = 0, quest = 0, world = 0, crafted = 0, ah = 0 }
                    for _, r in ipairs(all) do
                        counts.all = counts.all + 1
                        local k = r.c.source
                        if counts[k] then counts[k] = counts[k] + 1 end
                    end
                    self.countsOf, self.counts = all, counts
                end
                for key, n in pairs(counts) do self.chips:SetCount(key, n) end
                -- A source with nothing is not offered (All always is).
                for key, n in pairs(counts) do
                    if key ~= "all" then self.chips:SetChipShown(key, n > 0 or src == key) end
                end
            end
            local spec = {
                name = "lootui:upgrades", sources = { "loot", "lootSeen", "lootItems" },
                key = { tostring(level), src, state.slot, tostring(usableOnly), prof, tostring(Call("SideKey")), rows and rows.key or "" },
                empty = level and (listSource == "none" and "Nothing from this source in " .. ns.NAME .. "'s data yet." or "Nothing for your level here.")
                    or "Your level is hidden (?): pick a place in the Journal.",
                build = function(add)
                    local counts = { n = 0, unknown = 0, hidden = 0, up = 0, unknownGain = 0, partly = 0 }
                    local groups = { {}, {}, {}, {} }
                    local lvl = PlayerLevel()
                    for _, r in ipairs(rows or {}) do
                        local c = r.c
                        if usableOnly and Call("Usable", c.item) == false then
                            counts.hidden = counts.hidden + 1
                        else
                            counts.n = counts.n + 1
                            if type(c.chance) ~= "number" and c.source ~= "quest" then counts.unknown = counts.unknown + 1 end
                            -- A row with an uncounted effect is partly unknown, not an upgrade (Loot.GainClass).
                            UI.CountGain(counts, UI.GainClassOf(r.g))
                            -- Groups: you can wear these now, from a later level, unknown; what the
                            -- game says is not for you last, in its own group, never among the gains.
                            local g = r.group == 3 and 3 or ((c.reqLevel and lvl and c.reqLevel > lvl) and 2 or 1)
                            if Call("Usable", c.item) == false then g = 4 end
                            groups[g][#groups[g] + 1] = r
                        end
                        -- A step a row: the usability read is per item (a level's list is a thousand).
                        Data.Step()
                    end
                    local heads = { "You can wear these now", "From a later level", "Unknown", "Not for you" }
                    for g = 1, 4 do
                        if #groups[g] > 0 then
                            add({ header = true, text = heads[g] .. " \194\183 " .. #groups[g] })
                            for _, r in ipairs(groups[g]) do add(r, { itemId = r.c.item, up = r }) end
                        end
                    end
                    return counts
                end,
                row = function(r)
                    if r.header then return r end
                    local c = r.c
                    -- The rows are drawn as item rows (FillUp: gain, chance, source, tooltip); this
                    -- keeps what the list itself reads (item, search, sort).
                    local info = ItemShown(c.item)
                    return {
                        itemId = c.item, loaded = info.loaded, icon = info.icon, link = info.link or (QualityHex(info.quality) .. "x"),
                        text = info.name, search = (info.plain or "") .. " " .. (c.where or ""),
                        sort = { [3] = c.source == "quest" and QUEST_CERTAIN or r.chance },
                    }
                end,
            }
            -- The first build of the list (a thousand candidates) runs in background steps; the card
            -- says Loading until it lands (a later rebuild of a slow list goes there too, Data.Memo).
            if not Data.Peek(spec.name) and Data.Clock and Data.Clock() then
                self.list:SetItems({ { text = Style.ToneHex("t3") .. "Loading\226\128\166|r" } })
                Data.Background("job:lootui:upgrades", function()
                    Data.List(nil, spec)
                    NextFrame(function() if self:IsShown() then UI.Refresh() end end)
                end)
                return
            end
            local data = Data.List(self.list, spec)
            self.card.title:SetText(Plural(data.n or 0, "item"))
            self.card.sub:SetText(UI.GainCountText(data.up, data.partly, data.unknownGain or 0)
                .. ((data.hidden or 0) > 0 and ("  \194\183  " .. data.hidden .. " you cannot use hidden") or ""))
            self.note:SetText(Muted((data.n or 0) .. " items for level " .. (level or "?") .. "  ·  " .. Plural(data.up or 0, "upgrade")
                .. ((data.partly or 0) > 0 and ("  ·  " .. data.partly .. " partly unknown") or "")
                .. "  ·  " .. (data.unknownGain or 0) .. " with gain ") .. Unknown("?") .. Muted("  ·  " .. (data.unknown or 0)
                .. " with an unknown chance (listed)" .. ((data.hidden or 0) > 0 and ("  ·  " .. data.hidden .. " you cannot use hidden") or "")))
        end
        return v
    end
end

---------------------------------------------------------------------------
local BuildJournal, MakeBossHead, Marked, CountText, KillsText, QuestWhere, QuestList, QuestRow, QuestRowH
do
    -- Journal: the card grid
    ---------------------------------------------------------------------------
    function BuildJournal(parent)
        local v = CreateFrame("Frame", nil, parent)
        v:SetAllPoints()
        v.toolbar = CreateFrame("Frame", nil, v)
        v.toolbar:SetPoint("TOPLEFT")
        v.toolbar:SetPoint("TOPRIGHT")
        v.toolbar:SetHeight(28)
        v.title = Style.Text(v.toolbar, "hero")
        v.title:SetPoint("LEFT", 0, 0)
        v.sub = Style.Text(v.toolbar, "meta")
        v.sub:SetPoint("BOTTOMLEFT", v.title, "BOTTOMRIGHT", 8, 2)
        v.mineLabel = Style.Text(v.toolbar, "body", "RIGHT")
        v.mineLabel:SetTextColor(COLORS.t1[1], COLORS.t1[2], COLORS.t1[3])
        v.mine = Style.Switch(v.toolbar, function(on)
            PageOpt("myLevel", on and true or false)
            UI.Refresh()
        end, { "My level only", "Shows only the places that fit your level (a tool of this page, saved per character)." })
        v.mineLabel:SetPoint("RIGHT", 0, 0)
        v.mine:SetPoint("RIGHT", v.mineLabel, "LEFT", -6, 0)
        v.mineLabel:SetText("My level only")
        v.banner = MakeBanner(v)
        v.banner:SetPoint("TOPLEFT", v.toolbar, "BOTTOMLEFT", 0, -GAP)
        v.banner:SetPoint("TOPRIGHT", v.toolbar, "BOTTOMRIGHT", 0, -GAP)
        v.banner:SetHeight(112)
        v.holder = CreateFrame("Frame", nil, v)
        v.holder:SetPoint("TOPLEFT", v.banner, "BOTTOMLEFT", 0, -GAP)
        v.holder:SetPoint("BOTTOMRIGHT")
        v.scroll = Scroller(v.holder)

        function v:Footer() return nil end

        function v:Refresh()
            local kind = state.kind
            local level = PlayerLevel()
            local mine = PageOpt("myLevel") and true or false
            self.mine:SetOn(mine)
            local all = List("Instances", kind)
            local r = Ranked(kind, level)
            self.title:SetText(kind == "raid" and "Raids" or "Dungeons")
            self.sub:SetText(#all .. " in the game  \194\183  " .. (level and (#r.fits .. " for level " .. level) or ("your level " .. Unknown("?"))))
            -- The band: the best place for you (dungeons; raids: the first that fits).
            local best = level and kind == "dungeon" and UI.BestSoon(level) or nil
            local pick = best and best.best and best.best.inst or (level and UI.FirstWithData(r.fits)) or nil
            local showBand = pick ~= nil or not level
            self.banner:SetShown(showBand)
            self.holder:ClearAllPoints()
            if showBand then self.holder:SetPoint("TOPLEFT", self.banner, "BOTTOMLEFT", 0, -GAP)
            else self.holder:SetPoint("TOPLEFT", self.toolbar, "BOTTOMLEFT", 0, -GAP) end
            self.holder:SetPoint("BOTTOMRIGHT")
            if pick then
                FillBanner(self.banner, pick, { kicker = "Best for you right now", nameSize = 24, open = true, mark = false })
            elseif not level then
                FillBanner(self.banner, nil, { kicker = "Best for you right now", nameSize = 24, emptyName = "Your level is hidden",
                    note = "Your level is hidden (?): pick a place in the Journal", tags = { { "?", "unknown" } } })
            end
            local s = self.scroll
            s:Begin()
            -- In a map of several wings the subzone did not name: its wings first.
            local wings = state.hereWings
            if wings and #wings > 0 then
                Title(s, "You are here", "pick your wing")
                InstanceGrid(s, wings)
            end
            if level then
                -- A group with no tiles shows no label.
                local fits = Places(r.fits, level)
                if #fits > 0 then
                    Title(s, "For your level \194\183 " .. level)
                    InstanceGrid(s, fits)
                end
                -- A place already listed for your level is not listed again as coming up.
                local listed = {}
                for _, i in ipairs(fits) do listed[i.name] = true end
                local coming = {}
                for _, i in ipairs(Places(r.coming, level)) do if not listed[i.name] then coming[#coming + 1] = i end end
                if #coming > 0 then
                    Title(s, "Coming up")
                    InstanceGrid(s, coming)
                end
            else
                local list = {}
                for _, i in ipairs(Places(r.rest)) do list[#list + 1] = i end
                Title(s, kind == "raid" and "All raids" or "All dungeons")
                InstanceGrid(s, list)
            end
            if #r.forever > 0 then
                Title(s, "New on " .. (ns.FLAVOR_NAME or "this client"))
                InstanceGrid(s, Places(r.forever, level))
            end
            if level and not mine and #r.rest > 0 then
                Title(s, kind == "raid" and "All raids" or "All dungeons")
                InstanceGrid(s, Places(r.rest, level))
            end
            s:End()
        end
        return v
    end

    ---------------------------------------------------------------------------
    -- Journal: one instance. Left: the instance list (art tiles, name only);
    -- right: its band, the mode bar (Loot, the wings to jump to), the boss
    -- list (each boss a heading with its drops under it) and the quests column.
    ---------------------------------------------------------------------------
    function MakeBossHead(parent)
        local f = CreateFrame("Frame", nil, parent)
        f.bg = Style.Texture(f, "BACKGROUND", COLORS.tile)
        f.bg:SetAllPoints()
        f.rule = Style.HLine(f, COLORS.line)
        f.rule:SetPoint("BOTTOMLEFT")
        f.rule:SetPoint("BOTTOMRIGHT")
        f.portrait = Style.Portrait(f, 28, true)
        f.portrait:SetPoint("LEFT", 8, 0)
        f.name = Style.TextAt(f, "cardTitle", 14)
        f.name:SetPoint("LEFT", f.portrait, "RIGHT", 10, 0)
        f.sub = Style.Text(f, "meta")
        f.sub:SetPoint("LEFT", f.name, "RIGHT", 8, 0)
        f.right = Style.Text(f, "body", "RIGHT")
        f.right:SetPoint("RIGHT", -8, 0)
        f.rightTag = Style.Tag(f)
        f.rightTag:SetPoint("RIGHT", -8, 0)
        f.rightTag:Hide()
        f.sub:SetPoint("RIGHT", f.right, "LEFT", -8, 0)
        f.opens = "nothing (its drops are listed under it)"
        -- Boss model: shown while the pointer is on the heading; a click keeps it (selects the boss). Cosmetic.
        f:EnableMouse(true)
        f:SetScript("OnEnter", function(self) if UI.BossModelHover then UI.BossModelHover(self, true) end end)
        f:SetScript("OnLeave", function(self) if UI.BossModelHover then UI.BossModelHover(self, false) end end)
        f:SetScript("OnMouseUp", function(self) if UI.SelectBoss then UI.SelectBoss(self) end end)
        -- A heading's best gain: "best +11.0%", "nothing better" (t4) or the unknown tag.
        function f:SetBest(rows)
            local best, unknown, any = nil, false, false
            local lt = L()
            for _, row in ipairs(rows or {}) do
                any = true
                local g = lt and lt.Gain and lt.Gain(row.item)
                local class = UI.GainClassOf and UI.GainClassOf(g) or "unknown"
                -- Partly unknown and ? are never a firm best (Loot.GainClass).
                if class == "unknown" or class == "partly" then unknown = true
                elseif class == "up" and (not best or g.pct > best) then best = g.pct end
            end
            self.rightTag:Hide()
            self.right:Show()
            if best then
                self.right:SetText(Style.ToneHex("t3") .. "best |r" .. Style.ToneHex("good") .. string.format("%+.1f%%", best) .. "|r")
            elseif unknown or not any then
                self.right:SetText("")
                self.right:Hide()
                self.rightTag:Set("?", "unknown", false)
                self.rightTag:Show()
            else
                self.right:SetText(Style.ToneHex("t4") .. "nothing better|r")
            end
        end
        return f
    end
    UI.MakeBossHead = MakeBossHead

    -- The boss model beside its heading (plan §4: a model frame from the
    -- creature display id, SetDisplayInfo [VERIFY both clients]). One frame for
    -- the page, made on first use; cosmetic only.
    local bossModel
    -- The selected boss heading (UI.selectedHead): shared with the Journal view drawn further down,
    -- which is outside this block (a local here was a global there).
    local function BossModelFrame(parent)
        if bossModel then return bossModel end
        local ok, m = pcall(CreateFrame, "PlayerModel", nil, parent)
        if not ok or not m then return nil end
        m:SetSize(140, 170)
        m.bg = Style.Texture(m, "BACKGROUND", COLORS.band)
        m.bg:SetAllPoints()
        Style.Border(m, COLORS.border)
        m.label = Style.Text(m, "meta", "CENTER")
        m.label:SetPoint("BOTTOM", 0, 4)
        bossModel = m
        return m
    end

    -- Shows the model for a heading (nil hides it). true when shown.
    function UI.ShowBossModel(head)
        if not (head and head.display and head:IsShown()) then
            if bossModel then bossModel:Hide() bossModel.bossId = nil end
            return false
        end
        local m = BossModelFrame(head:GetParent())
        if not m then return false end
        m:SetParent(head:GetParent())
        m:SetFrameLevel((head:GetFrameLevel() or 1) + 20)
        m:ClearAllPoints()
        m:SetPoint("TOPRIGHT", head, "BOTTOMRIGHT", -150, -2)
        if m.display ~= head.display then
            local ok = pcall(m.SetDisplayInfo, m, head.display)
            if not ok then m:Hide() return false end
            m.display = head.display
        end
        m.bossId = head.bossId
        m.label:SetText(Muted(head.bossName or ""))
        m:Show()
        return true
    end

    function UI.BossModel() return bossModel end

    function UI.BossModelHover(head, on)
        if on then return UI.ShowBossModel(head) end
        if UI.selectedHead and UI.selectedHead.bossId == state.boss and UI.selectedHead:IsShown() then return UI.ShowBossModel(UI.selectedHead) end
        return UI.ShowBossModel(nil)
    end

    -- A click on a boss heading keeps its model up (a second click lets it go).
    function UI.SelectBoss(head)
        if not (head and head.bossId) then return false end
        if state.boss == head.bossId then
            state.boss, UI.selectedHead = nil, nil
            UI.ShowBossModel(nil)
            return false
        end
        state.boss, UI.selectedHead = head.bossId, head
        return UI.ShowBossModel(head)
    end

    -- The camp a Mark on map click marks: one waypoint per click, the next camp
    -- on the next click.
    function UI.MarkCamp(cr, zoneId)
        local camps = cr and cr.camps or {}
        if #camps == 0 then return false end
        local i = (state.camp[cr.id] or 0) % #camps + 1
        local zone = cr.zone or zoneId
        if Mark(zone, camps[i].x, camps[i].y, cr.name .. (#camps > 1 and (" (camp " .. i .. " of " .. #camps .. ")") or "")) then
            state.camp[cr.id] = i
            state.marked = { id = cr.id, map = zone, x = camps[i].x, y = camps[i].y }
            return true
        end
        return false
    end

    -- "marked": our map marker is on this creature's camp and still the one we set.
    function Marked(cr)
        local m = state.marked
        if not (m and cr and m.id == cr.id) then return false end
        local ours = Call("OurWaypoint")
        if type(ours) ~= "table" or type(ours.x) ~= "number" then return false end
        return ours.map == m.map and math.abs(ours.x - m.x) < 1e-4 and math.abs(ours.y - m.y) < 1e-4
    end
    UI.Marked = Marked

    local function DropCounts(rows)
        local unknown = 0
        for _, r in ipairs(rows) do if type(r.chance) ~= "number" then unknown = unknown + 1 end end
        return #rows, unknown
    end

    function CountText(rows)
        local n, unknown = DropCounts(rows)
        return Plural(n, "drop") .. (unknown > 0 and (Muted("  ·  ") .. Unknown(unknown .. " chance unknown")) or "")
    end

    function KillsText(cid)
        local lt = L()
        if not (lt and lt.Kills and cid and cid > 0) then return nil end
        local n = lt.Kills(cid)
        if type(n) ~= "number" or n <= 0 then return nil end
        return "you saw " .. Plural(n, "kill")
    end

    -- A quest of the quests column: 30 high, its name over a meta line; at the
    -- right the reward's gain (the best of its rewards) or a tag; Mark giver /
    -- Mark turn-in under it when the place is known.
    local QUEST_BTN_H = 23
    -- A quest row's text block: name and one meta line (ledger); the classic look's wider
    -- face gives the meta line two lines (never cut).
    local function QH() return Style.IsLedger() and 30 or 42 end
    local function MakeQuestRow(p)
        local f = CreateFrame("Frame", nil, p)
        f.name = Style.Text(f, "body")
        f.name:SetPoint("TOPLEFT", 8, -2)
        f.meta = Style.Text(f, "meta")
        f.meta:SetPoint("TOPLEFT", f.name, "BOTTOMLEFT", 0, -1)
        f.gain = Style.Text(f, "body", "RIGHT")
        f.gain:SetPoint("TOPRIGHT", -8, -8)
        f.tag = Style.Tag(f)
        f.tag:SetPoint("TOPRIGHT", -8, -8)
        f.name:SetPoint("RIGHT", f.gain, "LEFT", -6, 0)
        f.meta:SetPoint("RIGHT", f.gain, "LEFT", -6, 0)
        -- One click, one map marker (never from a tick, refused in combat by Mark).
        f.mark = Style.Button(f, "Mark giver", 74, function()
            if not f.mark:SamePress() then return end
            local step = f.next
            local g = step and step.giver or (f.quest and f.quest.giver)
            if g and g.zone then Mark(g.zone, g.x, g.y, (g.name or "quest giver") .. " (" .. (step and tostring(step.name) or QuestTitle(f.quest)) .. ")") end
        end, "Sets one map marker on the quest giver (a chain: the giver of its first step not done).", { small = true })
        GuardPress(f.mark, function() return f.quest and f.quest.id end)
        f.mark:SetPoint("TOPLEFT", 8, -QH())
        if not Style.IsLedger() then
            if f.meta.SetWordWrap then f.meta:SetWordWrap(true) end
            if f.meta.SetMaxLines then f.meta:SetMaxLines(2) end
            f.meta:SetJustifyH("LEFT")
        end
        f.mark.opens = "one waypoint on the quest giver (out of combat)"
        f.turnin = Style.Button(f, "Mark turn-in", 80, function()
            if not f.turnin:SamePress() then return end
            local g = f.quest and f.quest.turnin
            if g and g.zone then Mark(g.zone, g.x, g.y, (g.name or "turn-in") .. " (" .. QuestTitle(f.quest) .. ")") end
        end, "Sets one map marker where the quest is turned in.", { small = true })
        GuardPress(f.turnin, function() return f.quest and f.quest.id end)
        f.turnin:SetPoint("LEFT", f.mark, "RIGHT", 4, 0)
        f.turnin.opens = "one waypoint on the turn-in (out of combat)"
        return f
    end

    local QUEST_GROUP = { ready = 1, log = 2, available = 3, open = 3, locked = 4, done = 5 }
    local QUEST_GROUP_LABEL = { "Ready to turn in", "In your log", "Available", "Locked", "Done" }

    function QuestWhere(g, who)
        if not (g and g.zone and g.x) then return ns.NAME .. " does not know where the " .. who .. " stands" end
        if InCombat() then return "not in combat" end
        return nil
    end

    local function FillQuestRow(f, q, st, lockWhy)
        f.quest = q
        local done, locked = st == "done", st == "locked"
        f.name:SetText(QuestTitle(q))
        local tc = (done or locked) and COLORS.t3 or COLORS.t1
        f.name:SetTextColor(tc[1], tc[2], tc[3])
        local meta = {}
        -- Locked by level: "level 42 · from 39" (the quest's level, then the level it opens at).
        local from = type(lockWhy) == "string" and lockWhy:match("^level (%d+)$")
        if lockWhy and not from then meta[#meta + 1] = lockWhy end
        local lt = L()
        local chain = lt and lt.QuestChain and q.chain and #q.chain > 0 and lt.QuestChain(q) or nil
        f.next, f.steps = nil, chain
        if chain then
            local doneSteps = 0
            for _, c in ipairs(chain) do
                if c.status == "done" then doneSteps = doneSteps + 1 elseif not f.next then f.next = c.step end
            end
            meta[#meta + 1] = "step " .. (doneSteps + 1) .. " of " .. (#chain + 1)
        end
        if q.level then meta[#meta + 1] = "level " .. tostring(q.level) end
        if from then meta[#meta + 1] = (q.level and "from " or "level ") .. from end
        if q.side == "A" then meta[#meta + 1] = "Alliance" elseif q.side == "H" then meta[#meta + 1] = "Horde" end
        f.meta:SetText(table.concat(meta, " \194\183 "))
        -- The reward's gain, as an item row shows it (body size), or a tag.
        local best
        for _, id in ipairs(q.choice or {}) do local g = GainSpec(id) if not best or (g.value or -1e9) > (best.value or -1e9) then best = g end end
        for _, id in ipairs(q.reward or {}) do local g = GainSpec(id) if not best or (g.value or -1e9) > (best.value or -1e9) then best = g end end
        f.tag:Hide()
        f.gain:Show()
        if done then
            f.gain:SetText(Style.ToneHex("t4") .. "done|r")
        elseif not best then
            f.gain:SetText("")
        else
            local g = Style.GainText(best)
            if g.text then f.gain:SetText(g.text .. (g.err and (Style.ToneHex("t3") .. g.err .. "|r") or ""))
            else f.gain:SetText("") f.gain:Hide() f.tag:Set(g.tag[1], g.tag[2], false) f.tag:Show() end
        end
        -- A chain not done yet: Mark marks the giver of its first step not done.
        local giver = f.next and f.next.giver or q.giver
        f.mark:SetLabel(f.next and "Mark next step" or "Mark giver")
        f.mark:SetWidth(f.next and 92 or 74)
        local why, twhy = QuestWhere(giver, "giver"), QuestWhere(q.turnin, "turn-in")
        local showMark = not done and (giver ~= nil or q.turnin ~= nil)
        f.mark:SetShown(showMark and giver ~= nil)
        f.turnin:SetShown(showMark and q.turnin ~= nil and (st == "ready" or st == "log"))
        if f.turnin:IsShown() and not f.mark:IsShown() then f.turnin:ClearAllPoints() f.turnin:SetPoint("TOPLEFT", 8, -QH())
        else f.turnin:ClearAllPoints() f.turnin:SetPoint("LEFT", f.mark, "RIGHT", 4, 0) end
        f.mark:SetEnabled(why == nil, why)
        f.turnin:SetEnabled(twhy == nil, twhy)
        f.status, f.lockWhy = st, lockWhy
        return (f.mark:IsShown() or f.turnin:IsShown()) and (QH() + QUEST_BTN_H) or QH()
    end

    -- A quest row's height before it is drawn: 30, and 23 more when it shows a Mark button.
    function QuestRowH(q, st)
        if st == "done" then return QH() end
        local lt = L()
        local chain = lt and lt.QuestChain and q.chain and #q.chain > 0 and lt.QuestChain(q) or nil
        local nextStep
        for _, c in ipairs(chain or {}) do if c.status ~= "done" then nextStep = c.step break end end
        local giver = nextStep and nextStep.giver or q.giver
        if giver ~= nil or (q.turnin ~= nil and (st == "ready" or st == "log")) then return QH() + QUEST_BTN_H end
        return QH()
    end

    -- The quests column: groups by status, each quest a row.
    function QuestList(s, quests)
        local groups = { {}, {}, {}, {}, {} }
        for _, q in ipairs(quests) do
            local st, lockWhy = QuestStatus(q)
            local g = QUEST_GROUP[st or ""] or 3
            groups[g][#groups[g] + 1] = { q = q, st = st, lockWhy = lockWhy }
        end
        for gi = 1, 5 do
            local list = groups[gi]
            if #list > 0 then
                Title(s, QUEST_GROUP_LABEL[gi] .. " \194\183 " .. #list)
                for _, e in ipairs(list) do
                    s:Lazy("quest", MakeQuestRow, function(f, d) FillQuestRow(f, d.q, d.st, d.lockWhy) end, e, QuestRowH(e.q, e.st))
                    s:Gap(4)
                end
            end
        end
    end
    UI.QuestList = QuestList

    -- Kept for the other screens: a quest under a zone (Open world cards use the same row).
    function QuestRow(s, q, x)
        local f = s:Take("quest", MakeQuestRow)
        local st, lockWhy = QuestStatus(q)
        local h = FillQuestRow(f, q, st, lockWhy)
        s:Put(f, h, x)
    end
end

-- "Only what I can use": a title-bar option of the page (saved per character, every
-- tab), hides armor and weapons the game says you cannot use; unknown stays listed.
function UI.UsableOnly() return PageOpt("usable") and true or false end

-- A counter that goes up when what the character can use changes (a weapon skill or armor learned:
-- Loot.ProficiencyKey). Read again only after a skill event (SKILL_LINES_CHANGED,
-- LEARNED_SPELL_IN_TAB, SPELLS_CHANGED: some proficiencies arrive with that alone), so a redraw does not ask the client every proficiency. 0 until the first
-- such event (the first read after it counts as a change).
do
    local profKey, profDirty = nil, false
    UI.profGen = 0
    function UI.ProfGen()
        if profDirty then
            profDirty = false
            local k = Call("ProficiencyKey")
            if k ~= profKey then profKey, UI.profGen = k, UI.profGen + 1 end
        end
        return UI.profGen
    end
    function UI.SkillsChanged() profDirty = true end
end

-- The page filters on a list of drop rows: "Only what I can use" (a known false hides)
-- and "Upgrades only" (UI.UpKeep: no gain is hidden and counted; a firm upgrade stays,
-- and so do a partly unknown and an unknown gain, marked, counted as kept).
function UI.UsableRows(rows, counter)
    local out = {}
    local usable, ups = UI.UsableOnly(), UI.UpgradesOnly and UI.UpgradesOnly()
    for _, r in ipairs(rows) do
        if usable and Call("Usable", r.item) == false then
            counter.hidden = (counter.hidden or 0) + 1
        elseif ups and not UI.UpKeep(r.item, counter) then
            -- hidden (counted by UI.UpKeep)
        else
            out[#out + 1] = r
        end
    end
    return out
end

-- "Shared drops" of a place (zone-wide tables, the world bosses' random blues): one
-- collapsed line; a click lists them.
local function SharedLine(s, place)
    local rows = DropList("shared", place)
    if #rows == 0 then return end
    local open = state.sharedOpen == place
    local b = s:Take("shared", function(p)
        local btn = Style.Button(p, "", 300, nil, "The place's shared drops: rare items many creatures there can drop.", { small = true })
        btn:SetScript("OnClick", function(self)
            if not self:SamePress() then return end
            state.sharedOpen = state.sharedOpen ~= self.place and self.place or nil
            UI.Refresh()
        end)
        GuardPress(btn, function(self) return self.place end)
        return btn
    end)
    b.place = place
    b:SetLabel((open and "v  " or ">  ") .. "Also drops (shared, rare): " .. Plural(#rows, "item"))
    s:Put(b, 22, 8, 300)
    s:Gap(4)
    if open then
        for _, row in ipairs(rows) do Drop(s, { item = row.item, chance = row.chance, kind = "shared", side = row.side }, 0, "drop") end
        s:Gap(6)
    end
end
UI.SharedLine = SharedLine

local BuildInstance
do
    local INST_LIST_W, QUESTS_W = 132, 250
    -- The sources a drop row of the place shows (the page's own; a change elsewhere, such as a
    -- guild scan, leaves the drawn rows as they are when an item is clicked).
    local ROW_SOURCES = { "loot", "lootSeen", "lootItems", "lootSim", "lootRun" }
    -- A drop row of a narrow list (no chance column), one per row while the row lives: drawn again
    -- with the same row, it comes back from the pool as it was (Lazy's sig).
    local narrowOf = setmetatable({}, { __mode = "k" })
    local function NarrowRow(row)
        local n = narrowOf[row]
        if not n then
            n = { item = row.item, from = row.from, side = row.side, chance = false }
            narrowOf[row] = n
        end
        return n
    end

    function BuildInstance(parent)
        local v = CreateFrame("Frame", nil, parent)
        v:SetAllPoints()
        -- The instance list: "‹ All dungeons" then 40 high tiles (name only), 6 apart.
        v.list = CreateFrame("Frame", nil, v)
        v.list:SetPoint("TOPLEFT")
        v.list:SetPoint("BOTTOMLEFT")
        v.list:SetWidth(INST_LIST_W)
        v.back = CreateFrame("Button", nil, v.list)
        v.back:SetHeight(16)
        v.back:SetPoint("TOPLEFT")
        v.back:SetPoint("TOPRIGHT")
        v.back.text = Style.Text(v.back, "body")
        v.back.text:SetPoint("LEFT")
        v.back.text:SetTextColor(COLORS.accentHi[1], COLORS.accentHi[2], COLORS.accentHi[3])
        v.back:SetScript("OnClick", function() UI.ShowPage("journal", state.kind == "raid" and "Raids" or "Dungeons", { grid = true }) end)
        v.back.opens = "Journal › the card grid"
        v.listHolder = CreateFrame("Frame", nil, v.list)
        v.listHolder:SetPoint("TOPLEFT", 0, -(16 + 6))
        v.listHolder:SetPoint("BOTTOMRIGHT")
        v.places = Scroller(v.listHolder)
        -- The right side: band, mode bar, boss list, quests column.
        v.main = CreateFrame("Frame", nil, v)
        v.main:SetPoint("TOPLEFT", v.list, "TOPRIGHT", GAP, 0)
        v.main:SetPoint("BOTTOMRIGHT")
        v.head = MakeBanner(v.main)
        v.head:SetPoint("TOPLEFT")
        v.head:SetPoint("TOPRIGHT")
        v.head:SetHeight(96)
        v.mode = CreateFrame("Frame", nil, v.main)
        v.mode:SetPoint("TOPLEFT", v.head, "BOTTOMLEFT", 0, -GAP)
        v.mode:SetPoint("TOPRIGHT", v.head, "BOTTOMRIGHT", 0, -GAP)
        v.mode:SetHeight(22)
        -- The Map view is not in this pass: the mode bar holds Loot alone, then the wings to jump to.
        -- While Loot is the only view its chip is hidden (a lone chip switches nothing).
        v.views = Style.Views(v.mode, { { key = "loot", label = "Loot" } }, function() end)
        v.views:SetPoint("LEFT", 0, 0)
        v.views:Select("loot")
        v.views:Hide()
        v.jumpLabel = Style.Text(v.mode, "label")
        v.jumpLabel:SetPoint("LEFT", v.mode, "LEFT", 0, 0)
        v.jumpLabel:SetText("JUMP TO")
        v.chips = {}
        v.quests = Style.Card(v.main, "Quests")
        v.quests:OneLine()
        v.quests.sub:SetText("from your quest log")
        v.quests:SetPoint("TOPRIGHT", v.mode, "BOTTOMRIGHT", 0, -GAP)
        v.quests:SetPoint("BOTTOMRIGHT")
        v.quests:SetWidth(QUESTS_W)
        v.questScroll = Scroller(v.quests.content)
        v.bosses = Style.Panel(v.main)
        v.bosses:SetPoint("TOPLEFT", v.mode, "BOTTOMLEFT", 0, -GAP)
        v.bosses:SetPoint("BOTTOMRIGHT", v.quests, "BOTTOMLEFT", -GAP, 0)
        v.bossHolder = CreateFrame("Frame", nil, v.bosses)
        v.bossHolder:SetPoint("TOPLEFT", 1, -1)
        v.bossHolder:SetPoint("BOTTOMRIGHT", -1, 1)
        v.scroll = Scroller(v.bossHolder)
        v.scroll.onView = LoadVisible

        function v:Footer() return nil end

        -- The pane open beside it: the quests column hides, the boss list keeps the rest.
        function v:Columns(paneOpen)
            self.quests:SetShown(not paneOpen)
            self.bosses:ClearAllPoints()
            self.bosses:SetPoint("TOPLEFT", self.mode, "BOTTOMLEFT", 0, -GAP)
            if paneOpen then self.bosses:SetPoint("BOTTOMRIGHT", self.main, "BOTTOMRIGHT", 0, 0)
            else self.bosses:SetPoint("BOTTOMRIGHT", self.quests, "BOTTOMLEFT", -GAP, 0) end
        end

        function v:FillList(inst)
            local s = self.places
            local kind = inst and inst.kind or state.kind
            -- The list of places changes with the place, its kind, your level, the loot data's
            -- version and the list's width only (its tiles are names and art): an item clicked in the
            -- place (its pane opening) or an item's info arriving leaves it as drawn (it was most of
            -- every item click on a long list).
            local key = tostring(kind) .. "|" .. tostring(inst and inst.id) .. "|" .. tostring(PlayerLevel()) .. "|"
                .. tostring(s.w) .. "|" .. tostring(ns.LOOT_DATA and ns.LOOT_DATA.v)
            if self.listKey == key then return end
            self.listKey = key
            s:Begin()
            local all = List("Instances", kind)
            local classic, new = {}, {}
            for _, i in ipairs(Places(all, PlayerLevel())) do if i.forever then new[#new + 1] = i else classic[#classic + 1] = i end end
            -- 40 high tiles, drawn near the view only (a long list costs nothing off screen).
            local sel = inst and inst.id
            local function Selected(i)
                if i.id == sel then return true end
                for _, id in ipairs(i.wings or {}) do if id == sel then return true end end
                return false
            end
            local function FillPlace(t, i)
                FillArtCard(t, i, s.w, 40, { nameOnly = true, selected = Selected(i) })
                if t.name.SetWordWrap then t.name:SetWordWrap(true) end
                if t.name.SetMaxLines then t.name:SetMaxLines(2) end
            end
            -- A name too long for one line wraps to two in a 54 high tile, never cut.
            if not self.measure then
                -- Shown but clear: a hidden string may not measure.
                self.measure = Style.TextAt(self, "cardTitle", 14)
                self.measure:SetAlpha(0)
            end
            local room = s.w - 16
            local function Tiles(list)
                for _, i in ipairs(list) do
                    self.measure:SetText(i.name or "")
                    s:Lazy("place", MakeArtCard, FillPlace, i, (self.measure:GetStringWidth() or 0) > room and 54 or 40)
                    s:Gap(6)
                end
            end
            Tiles(classic)
            if #new > 0 then
                Title(s, "New on " .. (ns.FLAVOR_NAME or "this client"))
                Tiles(new)
            end
            s:End()
        end

        function v:FillChips(inst)
            for _, c in ipairs(self.chips) do c:Hide() end
            local wings = state.wings
            local has = wings ~= nil and #wings > 1
            self.jumpLabel:SetShown(has)
            -- No chip to show: the mode bar takes no room; the list and Quests sit 8 under the band.
            self.mode:ClearAllPoints()
            self.mode:SetPoint("TOPLEFT", self.head, "BOTTOMLEFT", 0, has and -GAP or 0)
            self.mode:SetPoint("TOPRIGHT", self.head, "BOTTOMRIGHT", 0, has and -GAP or 0)
            self.mode:SetHeight(has and 22 or 0.001)
            if not has then return end
            local prev = self.jumpLabel
            for i, wid in ipairs(wings) do
                local w = Call("Instance", wid)
                if w then
                    local c = self.chips[i]
                    if not c then
                        c = Style.Button(self.mode, "", 90, function(b)
                            if not b:SamePress() then return end
                            if b.wing then UI.ShowInstance(b.wing) end
                        end, "Opens this wing.", { small = true })
                        GuardPress(c, function(b) return b.wing end)
                        c.opens = "that wing's bosses and drops"
                        self.chips[i] = c
                    end
                    c.wing = w.id
                    local n = 0
                    for _, b in ipairs(List("Bosses", w.id)) do if not b.rare then n = n + 1 end end
                    c:SetLabel((w.name:match(":%s*(.+)$") or w.name) .. "  " .. Style.ToneHex("t3") .. n .. "|r")
                    c:SetWidth(math.max(60, math.floor((c.label:GetStringWidth() or 60) + 16)))
                    c:SetOn(w.id == inst.id)
                    c:ClearAllPoints()
                    c:SetPoint("LEFT", prev, "RIGHT", prev == self.jumpLabel and 8 or 4, 0)
                    c:Show()
                    prev = c
                end
            end
        end

        function v:FillQuests(inst)
            -- The other faction's quests are not listed while the page shows your side only.
            local side = Call("SideKey")
            local quests = {}
            for _, q in ipairs(List("Quests", inst.id)) do
                if not (q.side and (side == "A" or side == "H") and q.side ~= side) then quests[#quests + 1] = q end
            end
            local q = self.questScroll
            q:Begin()
            QuestList(q, quests)
            if #quests == 0 then Note(q, Style.ToneHex("t3") .. "No quest with gear known here.|r") end
            q:End()
        end

        function v:Refresh()
            local inst = state.instance and Call("Instance", state.instance)
            self.back.text:SetText(state.kind == "raid" and "\226\128\185 All raids" or "\226\128\185 All dungeons")
            self:FillList(inst)
            self:Columns(state.item ~= nil)
            local s = self.scroll
            -- An item of the place clicked (the pane opening, or already open): the drops stay as
            -- drawn (the same rows, filters, width and data: the pane takes the quests column's
            -- place, the boss list keeps its width); only the rows of the item selected before and
            -- the one selected now are filled again. Drawing the whole place again was most of
            -- every item click on a long place (Uldaman, Scholomance).
            -- What a drop row shows besides its row (Lazy's sig): a row drawn again with the same
            -- data and selection is put back as it was (the pane opening redraws the place: only the
            -- selected row is filled again).
            local pageSig = tostring(UI.UsableOnly()) .. "|" .. tostring(UI.UpgradesOnly()) .. "|" .. tostring(Call("SideKey"))
                .. "|" .. tostring(PlayerLevel())
            -- A skill learned changes "not for you" and what Only what I can use hides (counted only
            -- once one changed: the key keeps its length until then).
            local prof = UI.ProfGen()
            if prof > 0 then pageSig = pageSig .. "|" .. prof end
            local narrowNow = state.item ~= nil and (self.bosses:GetWidth() or 400) < 300
            local key = inst and (tostring(inst.id) .. "|" .. tostring(narrowNow) .. "|" .. tostring(state.boss)
                .. "|" .. tostring(self.bosses:GetWidth()) .. "|" .. tostring(s:Width()) .. "|" .. pageSig .. "|" .. ns.Data.Key(ROW_SOURCES))
            -- A row's sig is the drops key: a pooled row is put back only when the place, widths,
            -- filters and the page's own data (ROW_SOURCES) are as at its fill; a change elsewhere (bags,
            -- prices, a guild scan) shows nothing in a drop row and keeps it. The client's answer for
            -- its item is its stamp (UI.DropStamp).
            local rowSig = key
            if key and key == self.dropsKey and state.item ~= self.dropsItem and not s.building then
                local was = self.dropsItem
                self.dropsItem = state.item
                -- Every row of the two items, drawn or not (one drawn later must not come back from
                -- the pool with the old selection).
                for _, e in ipairs(s.lazy) do
                    local item = e.kind == "drop" and type(e.data) == "table" and e.data.item
                    if item and (item == was or item == state.item) then
                        e.sig = item == state.item and (rowSig .. "*") or rowSig
                        local f = e.frame
                        if f then
                            e.fill(f, e.data)
                            f.filledSig, f.filledStamp = e.sig, e.stamp and e.stamp(e.data)
                        end
                    end
                end
                -- Drawn rows whose item the client answered since their fill (late or unasked: no data
                -- change recorded) are filled again.
                UI.Restamp(s)
                -- The pane closed: the quests column shows again.
                if state.item == nil then self:FillQuests(inst) end
                -- Rows near the view that have no frame yet (the view grew since) are drawn now, and
                -- ask the client for their items as a scroll's do.
                s:ShowLazy()
                if s.onView then s.onView(s) end
                UI.ShowBossModel(UI.selectedHead)
                return
            end
            self.dropsKey, self.dropsItem = key, state.item
            s:Begin()
            if not inst then
                FillBanner(self.head, nil, { nameSize = 24, note = "Pick a dungeon or raid in the Journal." })
                self:FillChips({})
                s:End()
                self.questScroll:Begin()
                self.questScroll:End()
                return
            end
            local bosses = List("Bosses", inst.id)
            FillBanner(self.head, inst, { nameSize = 24, mark = "Mark entrance", markSmall = true })
            self:FillChips(inst)
            local usableOnly = UI.UsableOnly() or UI.UpgradesOnly()
            self.hidden, self.notUp, self.unknownUp, self.partlyUp = 0, 0, 0, 0
            UI.selectedHead = nil
            local narrow = narrowNow
            local wing = inst.name:match(":%s*(.+)$")
            local function FillHead(h, d)
                local b = d.boss
                h.portrait:Show()
                if not b then
                    h.bossId, h.display, h.bossName = nil, nil, nil
                    h.portrait:SetBlank()
                    h.portrait:Hide()
                    h.name:SetText("From the soldiers in every wing")
                    h.sub:SetText("")
                else
                    if b.display then h.portrait:SetDisplay(b.display, b.level) else h.portrait:SetNone(b.level) end
                    h.bossId, h.display, h.bossName = b.id, b.display, b.name
                    if state.boss and state.boss == b.id then UI.selectedHead = h end
                    h.name:SetText(tostring(b.name) .. (b.rare and ("  " .. Style.TagText("Rare", "plain")) or ""))
                    local sub = {}
                    if wing then sub[#sub + 1] = wing end
                    local kills = KillsText(b.id)
                    if kills then sub[#sub + 1] = kills end
                    h.sub:SetText(table.concat(sub, " \194\183 "))
                end
                h.name:SetTextColor(COLORS.t1[1], COLORS.t1[2], COLORS.t1[3])
                -- The name keeps its whole width; the muted text after it gives way first.
                h.name:SetWidth(math.ceil((h.name:GetStringWidth() or 100) + 1))
                h:SetBest(d.rows)
            end
            for _, b in ipairs(bosses) do
                local rows = b.id and b.id > 0 and DropList("creature", b.id) or {}
                if usableOnly then rows = UI.UsableRows(rows, self) end
                s:Lazy("boss", MakeBossHead, FillHead, { boss = b, rows = rows }, 34)
                for _, row in ipairs(rows) do
                    Drop(s, narrow and NarrowRow(row) or row, 0, nil, row.item == state.item and (rowSig .. "*") or rowSig)
                end
            end
            local trash = DropList("trash", inst.id)
            if usableOnly then trash = UI.UsableRows(trash, self) end
            if #trash > 0 then
                s:Lazy("boss", MakeBossHead, FillHead, { rows = trash }, 34)
                for _, row in ipairs(trash) do Drop(s, row, 0, nil, row.item == state.item and (rowSig .. "*") or rowSig) end
            end
            UI.UpgradesNote(s, self)
            SharedLine(s, inst.id)
            s:End()
            -- Quests: the column beside the drops, hidden while the item pane is open (filled again
            -- when it shows).
            if state.item == nil then self:FillQuests(inst) end
            self.quests:SetFoot("Mark sets one waypoint per click. Status is read from your quest log; what " .. ns.NAME .. " cannot read is ?.")
            -- The selected boss keeps its model (another instance or a redraw without it: none).
            UI.ShowBossModel(UI.selectedHead)
        end
        return v
    end
end

---------------------------------------------------------------------------
local BuildWorld
do
    -- Open world: zones on the left, the zone's band and its cards on the right
    ---------------------------------------------------------------------------
    local ZONE_FILTERS = { { key = "level", label = "For my level" }, { key = "all", label = "All zones" } }

    -- A card: a rare, a mob worth killing or a quest that gives gear. Header (portrait 44,
    -- name, kind tag, camps / place), up to three compact drops, "+n more", Mark on map.
    local CARD_DROPS = 3
    local function MakeRareCard(parent)
        local c = Style.Panel(parent)
        c.portrait = Style.Portrait(c, 44, true)
        c.portrait:SetPoint("TOPLEFT", 8, -8)
        c.name = Style.TextAt(c, "cardTitle", 14)
        c.name:SetPoint("TOPLEFT", c.portrait, "TOPRIGHT", 10, -4)
        c.name:SetPoint("RIGHT", -8, 0)
        c.tag = Style.Tag(c)
        c.tag:SetPoint("TOPLEFT", c.name, "BOTTOMLEFT", 0, -4)
        -- The header's second line: the kind tag, then "2 camps" (or the giver's place) on the same line.
        -- One anchor only: a RIGHT point on the card would pull the line to the card's middle.
        c.sub = Style.Text(c, "meta")
        c.sub:SetPoint("LEFT", c.tag, "RIGHT", 6, 0)
        c.rows = {}
        c.map = Style.Button(c, "Mark on map", 120, function()
            if not c.map:SamePress() then return end
            if c.creature then UI.MarkCamp(c.creature, state.zone)
            elseif c.quest and c.quest.giver and c.quest.giver.zone then
                local g = c.quest.giver
                Mark(g.zone, g.x, g.y, (g.name or "quest giver") .. " (" .. QuestTitle(c.quest) .. ")")
            end
            UI.Refresh()
        end, "One map marker on a camp; click again for the next camp.", { small = true })
        GuardPress(c.map, function() return (c.creature and c.creature.id) or (c.quest and c.quest.id) end)
        c.map:SetPoint("BOTTOMLEFT", 8, 8)
        c.map:SetPoint("BOTTOMRIGHT", -8, 8)
        c.map.opens = "one waypoint on the camp (the next camp on the next click), out of combat"
        c.marked = Style.Tag(c)
        c.marked:SetPoint("TOPRIGHT", -8, -8)
        c.marked:Hide()
        -- "+n more": the rare's whole drop list in the item pane's place.
        c.moreBtn = CreateFrame("Button", nil, c)
        c.moreBtn:SetHeight(16)
        c.moreBtn.text = Style.Text(c.moreBtn, "body")
        c.moreBtn.text:SetPoint("LEFT")
        c.moreBtn.text:SetTextColor(COLORS.accentHi[1], COLORS.accentHi[2], COLORS.accentHi[3])
        c.moreBtn:SetScript("OnClick", function(self)
            if not self:SamePress() then return end
            if c.creature then UI.ShowRare(c.creature.id) end
        end)
        GuardPress(c.moreBtn, function() return c.creature and c.creature.id end)
        c.moreBtn.opens = "the rare's full drop list"
        c.moreBtn:Hide()
        return c
    end

    -- 8 + 44 header + 6 + up to three 38 high drops 4 apart + the "+n more" line + 6 + 18 button + 8.
    local function RareHeight(rows)
        local n = math.min(CARD_DROPS, #rows)
        return 8 + 44 + 6 + n * COMPACT_H + math.max(0, n - 1) * 4 + (#rows > CARD_DROPS and 20 or 0) + (n == 0 and 18 or 0) + 6 + 18 + 8
    end

    local function FillRareCard(c, e)
        local cr, q, rows = e.creature, e.quest, e.rows
        c.creature, c.quest = cr, q
        if cr then
            if cr.display then c.portrait:SetDisplay(cr.display, cr.level) else c.portrait:SetNone(cr.level) end
            c.name:SetText(tostring(cr.name))
            c.tag:Set(e.kind == "mob" and "Mob" or "Rare", "plain", false)
            c.sub:SetText(Plural(#(cr.camps or {}), "camp"))
        else
            -- No face for a quest: the quest glyph in the square, never an empty box.
            c.portrait:SetIcon("Interface\\GossipFrame\\AvailableQuestIcon", q.level)
            c.name:SetText(QuestTitle(q))
            c.tag:Set("Quest", "compare", false)
            local g = q.giver
            local z = g and g.zone and Call("Zone", g.zone)
            c.sub:SetText(g and ((g.name or "?") .. (z and (" \194\183 " .. z.name) or "")) or "")
        end
        c.name:SetTextColor(COLORS.t1[1], COLORS.t1[2], COLORS.t1[3])
        -- A name too long for one line wraps to two (from the portrait's top); the tag line moves down with it.
        local nameRoom = math.floor((e.w or c:GetWidth() or 200) - 8 - 44 - 10 - 8)
        local two = (c.name:GetStringWidth() or 0) > nameRoom
        if c.name.SetWordWrap then c.name:SetWordWrap(two) end
        if c.name.SetMaxLines then c.name:SetMaxLines(two and 2 or 1) end
        c.name:ClearAllPoints()
        c.name:SetPoint("TOPLEFT", c.portrait, "TOPRIGHT", 10, two and 0 or -4)
        c.name:SetPoint("RIGHT", -8, 0)
        c.tag:ClearAllPoints()
        c.tag:SetPoint("TOPLEFT", c.name, "BOTTOMLEFT", 0, two and -2 or -4)
        -- Header text right of the portrait: card - 8 - 44 - 10 ... - 8; the line after the tag gets the rest.
        local room = math.floor((e.w or c:GetWidth() or 200) - 8 - 44 - 10 - 8 - (c.tag:GetWidth() or 30) - 6)
        c.sub:SetWidth(math.max(20, room))
        local y = 8 + 44 + 6
        for i = 1, CARD_DROPS do
            local row = rows[i]
            local r = c.rows[i]
            if row then
                if not r then r = MakeCompactRow(c) c.rows[i] = r end
                r:ClearAllPoints()
                r:SetPoint("TOPLEFT", 8, -y)
                r:SetPoint("TOPRIGHT", -8, -y)
                r:SetHeight(COMPACT_H)
                FillDrop(r, row)
                r:Show()
                y = y + COMPACT_H + 4
            elseif r then
                r:Hide()
            end
        end
        -- A rare with no known drop: one muted line, never an empty body.
        if not c.none then
            c.none = Style.Text(c, "meta")
            c.none:SetTextColor(COLORS.t3[1], COLORS.t3[2], COLORS.t3[3])
            c.none:SetText("no gear known")
        end
        c.none:ClearAllPoints()
        c.none:SetPoint("TOPLEFT", 8, -(y + 2))
        c.none:SetShown(#rows == 0)
        c.moreBtn:ClearAllPoints()
        c.moreBtn:SetPoint("TOPLEFT", 8, -y)
        c.moreBtn:SetPoint("RIGHT", -8, 0)
        c.moreBtn:SetShown(cr ~= nil and #rows > CARD_DROPS)
        if #rows > CARD_DROPS then c.moreBtn.text:SetText("+" .. (#rows - CARD_DROPS) .. " more") end
        local marked = cr and Marked(cr)
        c.marked:SetShown(marked and true or false)
        if marked then c.marked:Set("marked", "accent", false) end
        local why
        if cr then
            local camps = #(cr.camps or {})
            local done = state.camp[cr.id]
            c.map:SetLabel(camps > 1 and ("Mark on map  " .. ((done or 0) % camps + 1) .. "/" .. camps) or "Mark on map")
            why = camps == 0 and ns.NAME .. " knows no camp for it" or (InCombat() and "not in combat") or nil
        else
            c.map:SetLabel("Mark giver")
            why = QuestWhere(q.giver, "giver")
        end
        c.map:SetEnabled(why == nil, why)
    end

    local function MakeZoneRow(p)
        local b = CreateFrame("Button", nil, p)
        b.sel = Style.Texture(b, "BACKGROUND", COLORS.selected)
        b.sel:SetAllPoints()
        b.bar = Style.Texture(b, "BORDER", COLORS.accent)
        b.bar:SetPoint("TOPLEFT")
        b.bar:SetPoint("BOTTOMLEFT")
        b.bar:SetWidth(2)
        b.hl = Style.Texture(b, "HIGHLIGHT", COLORS.hover)
        b.hl:SetAllPoints()
        b.name = Style.Text(b, "body")
        b.name:SetTextColor(COLORS.t1[1], COLORS.t1[2], COLORS.t1[3])
        b.name:SetPoint("LEFT", 8, 0)
        b.here = Style.Tag(b)
        b.here:SetPoint("LEFT", b.name, "RIGHT", 6, 0)
        b.level = Style.Text(b, "body", "RIGHT")
        b.level:SetPoint("RIGHT", -8, 0)
        b.level:SetWidth(44)
        b.rares = Style.Text(b, "meta", "RIGHT")
        b.rares:SetPoint("RIGHT", b.level, "LEFT", -8, 0)
        b:SetScript("OnMouseDown", function(self) self.pressId = self.zoneId end)
        b:SetScript("OnClick", function(self)
            if self.pressId ~= nil and self.pressId ~= self.zoneId then self.pressId = nil return end
            self.pressId = nil
            if self.zoneId then state.zone, state.rare = self.zoneId, nil UI.Refresh() end
        end)
        b:SetScript("OnEnter", function(self) if self.tip then self.tip(self) end end)
        b:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
        b.opens = "that zone's band and cards"
        return b
    end

    function BuildWorld(parent)
        local v = CreateFrame("Frame", nil, parent)
        v:SetAllPoints()
        v.left = Style.Card(v, "Zones")
        v.left:SetPoint("TOPLEFT")
        v.left:SetPoint("BOTTOMLEFT")
        v.left:SetWidth(220)
        v.filter = Style.Button(v.left, "", 100, function()
            PageOpt("zones", PageOpt("zones") == "all" and "level" or "all")
            UI.Refresh()
        end, "Zones for your level, or every zone (a tool of this page).", { small = true })
        v.filter:SetPoint("RIGHT", v.left, "TOPRIGHT", -6, -13)
        Dropdown(v.filter, function()
            return Style.ChoiceItems(ZONE_FILTERS, PageOpt("zones") == "all" and "all" or "level", function(key)
                PageOpt("zones", key)
                UI.Refresh()
            end)
        end)
        v.left:SetFoot("The number is how many rares " .. ns.NAME .. " knows there.")
        v.zones = Scroller(v.left.content)
        v.right = CreateFrame("Frame", nil, v)
        v.right:SetPoint("TOPLEFT", v.left, "TOPRIGHT", GAP, 0)
        v.right:SetPoint("BOTTOMRIGHT")
        v.band = Style.ArtBand(v.right)
        v.band:SetPoint("TOPLEFT")
        v.band:SetPoint("TOPRIGHT")
        v.band:SetHeight(84)
        v.upLabel = Style.Text(v.band, "body", "RIGHT")
        v.upLabel:SetTextColor(COLORS.t1[1], COLORS.t1[2], COLORS.t1[3])
        v.upLabel:SetDrawLayer("OVERLAY")
        v.up = Style.Switch(v.band, function(on)
            PageOpt("upgrades", on and true or false)
            UI.Refresh()
        end, { "Upgrades only", "Shows drops that gain you, and those that may: a gain partly unknown or ? stays, marked so. "
            .. "Drops with no gain for you are hidden and counted." })
        v.upLabel:SetPoint("BOTTOMRIGHT", v.band, "BOTTOMRIGHT", -14, 12)
        v.up:SetPoint("RIGHT", v.upLabel, "LEFT", -6, 0)
        v.upLabel:SetText("Upgrades only")
        local holder = CreateFrame("Frame", nil, v.right)
        holder:SetPoint("TOPLEFT", v.band, "BOTTOMLEFT", 0, -GAP)
        holder:SetPoint("BOTTOMRIGHT")
        v.scroll = Scroller(holder)
        v.scroll.onView = LoadVisible
        v.empty = Style.Text(holder, "body", "CENTER")
        v.empty:SetTextColor(COLORS.t3[1], COLORS.t3[2], COLORS.t3[3])

        function v:Footer() return nil end

        function v:Refresh()
            local level = PlayerLevel()
            local all = PageOpt("zones") == "all" or not level
            self.filter:SetLabel((all and "All zones" or "For my level") .. "  " .. Style.Arrow("down"))
            local here = ZoneHere()
            local list = {}
            for _, z in ipairs(List("Zones")) do
                local fits = level and z.minLevel and level >= z.minLevel - 2 and level <= (z.maxLevel or z.minLevel) + 2
                if all or fits or z.id == here or z.id == state.zone then list[#list + 1] = z end
            end
            if not state.zone or not Call("Zone", state.zone) then state.zone = here or (list[1] and list[1].id) end
            local zs = self.zones
            zs:Begin()
            local function FillZone(b, z)
                b.zoneId = z.id
                b.name:SetText(z.name)
                b.here:SetShown(z.id == here)
                if z.id == here then b.here:Set("here", "accent", false) end
                -- The number alone (the column's foot says what it counts): the name gets the room.
                b.rares:SetText(tostring(z.rares or 0))
                b.level:SetText(z.minLevel and Band(z.minLevel, z.maxLevel) or Unknown("?"))
                -- The name (and the "here" tag after it) end before the rare count: a long name is cut, never the count.
                local room = (b:GetWidth() or 200) - 8 - 8 - 44 - 8 - math.ceil(b.rares:GetStringWidth() or 40) - 8
                    - (z.id == here and ((b.here:GetWidth() or 30) + 6) or 0)
                b.name:SetWidth(0)
                local nw = math.ceil(b.name:GetStringWidth() or 0)
                b.name:SetWidth(math.max(20, math.min(nw, math.floor(room))))
                local sel = z.id == state.zone
                b.sel:SetShown(sel)
                b.bar:SetShown(sel)
                b.tip = function(owner) ns.Tooltip.Text(owner, { z.name, "Level " .. Band(z.minLevel, z.maxLevel),
                    Plural(z.rares or 0, "rare") .. " " .. ns.NAME .. " knows", z.id == here and "You are here." or nil }) end
            end
            for _, z in ipairs(list) do zs:Lazy("zone", MakeZoneRow, FillZone, z, 26) end
            if #list == 0 then Note(zs, Style.ToneHex("t3") .. "No zone known.|r") end
            zs:End()
            local z = state.zone and Call("Zone", state.zone)
            local s = self.scroll
            s:Begin()
            self.empty:Hide()
            if not z then
                self.band:Set({ name = "Pick a zone", nameSize = 24 })
                s:End()
                return
            end
            -- A zone's quests are read from the data the first time (a hundred lines: 1.4 ms on the
            -- zone's first open): in background steps, the cards without them until they land.
            local quests
            if Data.Clock and Data.Clock() and Call("QuestsKept", z.id) == false then
                quests = {}
                local zid = z.id
                if not Data.JobState("job:lootui:quests") then
                    Data.Background("job:lootui:quests", function()
                        local lt = L()
                        if lt and lt.Quests then lt.Quests(zid) end
                        NextFrame(function() if UI.IsShown() then UI.Refresh() end end)
                    end, nil, { budget = Data.UI_BUDGET })
                end
            else
                quests = List("Quests", z.id)
            end
            local rares, mobs = List("Rares", z.id), List("Mobs", z.id)
            local usableOnly = UI.UsableOnly() or UI.UpgradesOnly()
            self.up:SetOn(UI.UpgradesOnly())
            self.hidden, self.notUp, self.unknownUp, self.partlyUp = 0, 0, 0, 0
            local tags = {}
            if z.id == here then tags[#tags + 1] = { "you are here", "accent" } end
            self.band:Set({ art = z.art, name = z.name, nameSize = 24, tags = tags,
                meta = "Level " .. Band(z.minLevel, z.maxLevel) .. "  \194\183  " .. Plural(#rares, "rare") .. "  \194\183  "
                    .. Plural(#quests, "quest") .. " with gear" })
            -- One rare's whole drop list ("+n more" on its card).
            local rare = state.rare and Call("Creature", state.rare)
            if rare and (rare.zone == z.id or not rare.zone) then
                local back = s:Take("link", function(p)
                    return Style.Button(p, "", 160, function() UI.ShowRare(nil) end, "Back to the zone.", { small = true })
                end)
                back:SetLabel("\226\128\185 " .. tostring(z.name))
                s:Put(back, 22, 0, 160)
                s:Gap(6)
                local rows3 = DropList("rare", rare.id)
                if usableOnly then rows3 = UI.UsableRows(rows3, self) end
                local h = s:Take("boss", MakeBossHead)
                h.portrait:Show()
                if rare.display then h.portrait:SetDisplay(rare.display, rare.level) else h.portrait:SetNone(rare.level) end
                h.bossId, h.display, h.bossName = rare.id, rare.display, rare.name
                h.name:SetText(tostring(rare.name) .. "  " .. Style.TagText("Rare", "plain"))
                h.sub:SetText(Plural(#(rare.camps or {}), "camp"))
                h:SetBest(rows3)
                s:Put(h, 34)
                for _, row in ipairs(rows3) do Drop(s, { item = row.item, chance = row.chance, from = row.from, kind = row.kind, side = row.side }, 0) end
                s:End()
                return
            end
            state.rare = nil
            -- Cards: rares, then mobs worth killing, then quests that give gear.
            local cards = {}
            for _, cr in ipairs(rares) do
                local rows = DropList("rare", cr.id)
                if usableOnly then rows = UI.UsableRows(rows, self) end
                cards[#cards + 1] = { creature = cr, rows = rows, kind = "rare" }
            end
            for _, cr in ipairs(mobs) do
                local rows = DropList("mob", cr.id)
                if usableOnly then rows = UI.UsableRows(rows, self) end
                cards[#cards + 1] = { creature = cr, rows = rows, kind = "mob" }
            end
            for _, q in ipairs(quests) do
                local rows = {}
                for _, id in ipairs(q.choice or {}) do rows[#rows + 1] = { item = id, reward = "choice" } end
                for _, id in ipairs(q.reward or {}) do rows[#rows + 1] = { item = id, reward = "reward" } end
                cards[#cards + 1] = { quest = q, rows = rows, kind = "quest" }
            end
            local cols = (s.w + 8) < 560 and 2 or 3
            Grid(s, "rare", MakeRareCard, #cards, cols, function(k) return RareHeight(cards[k].rows) end,
                function(f, k, w) cards[k].w = w FillRareCard(f, cards[k]) end)
            SharedLine(s, z.id)
            s:End()
            if #cards == 0 then
                self.empty:ClearAllPoints()
                self.empty:SetPoint("TOP", holder, "TOP", 0, -math.floor((holder:GetHeight() or 300) / 3))
                self.empty:SetPoint("LEFT", 8, 0)
                self.empty:SetPoint("RIGHT", -8, 0)
                self.empty:SetText(ns.NAME .. " knows no rares here.")
                self.empty:Show()
            end
        end
        return v
    end
end

---------------------------------------------------------------------------
-- Wishlist: where to go (left), items by where they drop (right)
---------------------------------------------------------------------------
-- { wishes, groups = { { key, kind, id, name, level, rows = { { item, chance, from, label } } } },
--   byInstance = { [id] = n }, byZone = { [id] = n }, sources = n }
WishData = function()
    -- Where items come from does not change when the client loads them: keyed on the wishlist only.
    return Data.Memo("lootui:wish", Data.Key({ "loot" }) .. "|" .. tostring(ns.LOOT_DATA and ns.LOOT_DATA.v) .. "|"
        .. tostring(Call("SideKey")), function()
        local wishes = List("Wishes")
        local groups, byKey = {}, {}
        local byInstance, byZone = {}, {}
        local sources = {}
        local function group(key, kind, id, name, level)
            local g = byKey[key]
            if not g then
                g = { key = key, kind = kind, id = id, name = name, level = level, rows = {} }
                byKey[key] = g
                groups[#groups + 1] = g
            end
            return g
        end
        for _, w in ipairs(wishes) do
            local id = w.id
            local best
            local function eff(src)
                if src.kind == "vendor" then return QUEST_CERTAIN - 1 end
                if src.guaranteed or src.kind == "quest" then return QUEST_CERTAIN end
                if src.kind == "crafted" then return 50 end
                if src.kind == "shared" then return (src.chance or 0) / 100 - 1 end
                if src.kind == "world" then return -0.75 end
                return src.chance or -0.5
            end
            for _, src in ipairs(List("Sources", id)) do
                -- the other faction's rows are not this character's source (SideShown)
                if SideShown(src.side) and (not best or eff(src) > eff(best)) then best = src end
            end
            Data.Step()
            if best and best.kind == "shared" then
                local place = best.instance and Call("Instance", best.instance) or (best.zone and Call("Zone", best.zone))
                local key = best.instance and ("i" .. best.instance) or ("z" .. tostring(best.zone))
                local g = group(key, best.instance and "instance" or "zone", best.instance or best.zone, place and place.name or "?",
                    place and place.minLevel)
                g.rows[#g.rows + 1] = { item = id, chance = best.chance, label = "shared drop" }
                if best.instance then byInstance[best.instance] = (byInstance[best.instance] or 0) + 1
                elseif best.zone then byZone[best.zone] = (byZone[best.zone] or 0) + 1 end
                sources["s" .. tostring(best.id)] = true
            end
            if best and best.kind == "shared" then
                -- grouped above
            elseif best and (best.kind == "boss" or best.kind == "trash" or best.kind == "rare" or best.kind == "mob") then
                local label = best.name or "?"
                if best.instance then
                    local inst = Call("Instance", best.instance)
                    local g = group("i" .. best.instance, "instance", best.instance, inst and inst.name or "?", inst and inst.minLevel)
                    g.rows[#g.rows + 1] = { item = id, chance = best.chance, from = best.id, label = best.kind == "trash" and "trash" or label }
                    byInstance[best.instance] = (byInstance[best.instance] or 0) + 1
                elseif best.zone then
                    local z = Call("Zone", best.zone)
                    local g = group("z" .. best.zone, "zone", best.zone, z and z.name or ns.UnknownText("?"), z and z.minLevel)
                    g.rows[#g.rows + 1] = { item = id, chance = best.chance, from = best.id, label = label }
                    byZone[best.zone] = (byZone[best.zone] or 0) + 1
                else
                    local g = group("other", "other", nil, "Other places")
                    g.rows[#g.rows + 1] = { item = id, chance = best.chance, from = best.id, label = label }
                end
                sources[best.kind .. ":" .. tostring(best.id)] = true
            elseif best and best.kind == "quest" then
                local g = group("quests", "quests", nil, "Quests")
                g.rows[#g.rows + 1] = { item = id, label = best.name or "?", quest = best.id, reward = best.choice and "choice" or "reward" }
                sources["q" .. tostring(best.id)] = true
            elseif best and best.kind == "crafted" then
                local g = group("crafted", "crafted", nil, "Crafted")
                g.rows[#g.rows + 1] = { item = id, label = (best.profession or "?") .. (best.skill and (" " .. best.skill) or ""), reward = "crafted" }
                sources["c" .. tostring(best.id)] = true
            elseif best and best.kind == "vendor" then
                local g = group("vendors", "vendors", nil, "Vendors")
                g.rows[#g.rows + 1] = { item = id, label = best.name or "?", reward = "vendor" }
                sources["v" .. tostring(best.id)] = true
            elseif best and best.kind == "world" then
                local g = group("world", "world", nil, "Random world drops")
                g.rows[#g.rows + 1] = { item = id, label = "mobs level " .. tostring(best.minLevel) .. "-" .. tostring(best.maxLevel), reward = "world" }
            else
                local g = group("none", "none", nil, "No known source")
                g.rows[#g.rows + 1] = { item = id, label = "random drop, vendor or not in " .. ns.NAME .. "'s data", reward = "none" }
            end
        end
        -- Instances by level, then zones by level, then quests, crafted, the rest.
        local ORDER = { instance = 1, zone = 2, other = 3, quests = 4, crafted = 5, vendors = 6, world = 7, none = 8 }
        table.sort(groups, function(a, b)
            local oa, ob = ORDER[a.kind] or 9, ORDER[b.kind] or 9
            if oa ~= ob then return oa < ob end
            local la, lb = a.level or 999, b.level or 999
            if la ~= lb then return la < lb end
            return tostring(a.name) < tostring(b.name)
        end)
        for _, g in ipairs(groups) do
            table.sort(g.rows, function(a, b)
                if tostring(a.label) ~= tostring(b.label) then return tostring(a.label) < tostring(b.label) end
                return a.item < b.item
            end)
        end
        local n = 0
        for _ in pairs(sources) do n = n + 1 end
        return { wishes = wishes, groups = groups, byInstance = byInstance, byZone = byZone, sources = n }
    end)
end
UI.WishData = function() return WishData() end

-- The wishlist grouped, or nil while its first build runs in the background
-- (hundreds of items: where each comes from). Later rebuilds read the
-- per-item sources already kept, and run here.
local function WishDataSoon()
    if Data.Peek("lootui:wish") or not (Data.Clock and Data.Clock()) then return WishData() end
    Data.Background("job:lootui:wish", function()
        WishData()
        UI.RefreshNext()
    end)
    return nil
end
UI.WishDataSoon = WishDataSoon

-- Wished items per instance for cards and banners ({} until the wishlist is sorted).
WishCounts = function()
    local w = WishDataSoon()
    return w and w.byInstance or {}
end

StaticPopupDialogs[ns.POPUP .. "LOOT_CLEAR_WISH"] = {
    text = "Clear your wishlist (%s)? This cannot be undone.",
    button1 = YES or "Yes",
    button2 = NO or "No",
    OnAccept = function() UI.ClearWishlist(true) end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

-- Asks first; confirmed: takes every item off this character's wishlist.
function UI.ClearWishlist(confirmed)
    local wishes = List("Wishes")
    if #wishes == 0 then return 0 end
    if not confirmed then
        StaticPopup_Show(ns.POPUP .. "LOOT_CLEAR_WISH", Plural(#wishes, "item"))
        return nil
    end
    local n = 0
    for _, w in ipairs(wishes) do
        if Call("SetWish", w.id, false) then n = n + 1 end
    end
    ns.Print(Plural(n, "item") .. " taken off your wishlist.")
    return n
end

local BuildWishlist
do
    -- A wished item as a drop row (its group: where it drops best).
    local function WishDrop(r)
        local row = { item = r.item, chance = r.chance, from = r.from, label = r.label }
        if r.reward then row.reward = r.reward end
        return row
    end
    UI.WishDrop = WishDrop

    -- A group's card background in the scroller (behind its strip and rows).
    local function MakeGroupCard(p)
        local f = Style.Panel(p)
        f:SetFrameLevel(math.max(0, (p:GetFrameLevel() or 1)))
        return f
    end

    local function MakeStrip(p)
        local b = MakeBanner(p, { strip = true })
        b.open:Hide()
        -- The name opens the place (the group strip's link); the tile on the left only scrolls.
        b.link = CreateFrame("Button", nil, b)
        b.link:SetAllPoints(b.name)
        b.link:SetScript("OnClick", function()
            if b.group and b.group.kind == "instance" then UI.ShowInstance(b.group.id)
            elseif b.group and b.group.kind == "zone" then UI.ShowZone(b.group.id) end
        end)
        b.link.opens = "Journal › that instance (Open world for a zone)"
        return b
    end

    local WHERE_TILE_H, STRIP_H = 54, 34

    -- A Where to go tile (data: the group and its rows shown).
    local function FillWhere(t, d)
        local g, keep = d.g, d.keep
        local inst = g.kind == "instance" and Call("Instance", g.id) or nil
        local bosses, seenB = {}, {}
        for _, r in ipairs(keep) do
            local lab = tostring(r.label or "")
            if lab ~= "" and not seenB[lab] then seenB[lab] = true bosses[#bosses + 1] = lab end
        end
        t.inst = inst
        t.groupKey = g.key
        t.onPick = function(self) local v = UI.Views().wishlist if v then v:Jump(self.groupKey) end end
        t.opens = "scrolls to that place's group (stays on the Wishlist)"
        -- A wing: the place's name on line 1, the wing first on line 2 ("Armory · Herod"), never a cut name.
        local name = tostring(g.name)
        local place, wing = name:match("^(.-):%s*(.+)$")
        if place then name = place table.insert(bosses, 1, wing) end
        t:Set({ art = inst and ArtOf(inst.id) or nil, name = name, sub = table.concat(bosses, " · "),
            tags = { { tostring(#keep), "accent" } }, selected = state.wishGroup == g.key })
    end

    local function FillGroupCard(card)
        local child = card:GetParent()
        card:SetFrameLevel(math.max(0, (child and child:GetFrameLevel() or 1)))
    end

    -- A group's strip: name, level and zone, Mark on map for an instance.
    local function FillStrip(strip, g)
        strip.group = g
        local place = g.kind == "instance" and Call("Instance", g.id) or (g.kind == "zone" and Call("Zone", g.id)) or nil
        local meta = {}
        if place and place.minLevel then meta[#meta + 1] = "Level " .. Band(place.minLevel, place.maxLevel) end
        local zone = g.kind == "instance" and place and place.zone and Call("Zone", place.zone)
        if zone then meta[#meta + 1] = zone.name end
        strip.inst = g.kind == "instance" and place or nil
        local child = strip:GetParent()
        strip:SetFrameLevel((child and child:GetFrameLevel() or 1) + 2)
        local buttons = {}
        if strip.inst then
            strip.mark:SetLabel("Mark on map")
            strip.mark:SetSize(90, 18)
            local why = EntranceWhy(strip.inst)
            strip.mark:SetEnabled(why == nil, why)
            buttons[1] = strip.mark
        end
        strip:Set({ art = strip.inst and ArtOf(strip.inst.id) or nil, name = tostring(g.name), meta = table.concat(meta, " · "), buttons = buttons })
    end

    function BuildWishlist(parent)
        local v = CreateFrame("Frame", nil, parent)
        v:SetAllPoints()
        v.left = Style.Card(v, "Where to go")
        v.left:SetPoint("TOPLEFT")
        v.left:SetPoint("BOTTOMLEFT")
        v.left:SetWidth(200)
        v.clear = Style.Button(v.left, "Clear wishlist\226\128\166", 110, function() UI.ClearWishlist(false) end,
            "Takes every item off your wishlist. Asks first.", { kind = "danger", small = true })
        v.clear:SetPoint("BOTTOMLEFT", 8, 8)
        v.clear.opens = "asks, then clears the wishlist"
        v.clearRule = Style.HLine(v.left, COLORS.line)
        v.clearRule:SetPoint("BOTTOMLEFT", 1, 8 + 18 + 8)
        v.clearRule:SetPoint("BOTTOMRIGHT", -1, 8 + 18 + 8)
        v.whereHolder = CreateFrame("Frame", nil, v.left)
        v.whereHolder:SetPoint("TOPLEFT", v.left.content, "TOPLEFT", 4, -4)
        v.whereHolder:SetPoint("BOTTOMRIGHT", v.left, "BOTTOMRIGHT", -8, 8 + 18 + 8 + 4)
        v.where = Scroller(v.whereHolder)
        -- The toolbar: "4 items", "from 4 sources", Alert when one drops (+ quick switch), Add my Best in Slot.
        v.toolbar = CreateFrame("Frame", nil, v)
        v.toolbar:SetPoint("TOPLEFT", v.left, "TOPRIGHT", GAP, 0)
        v.toolbar:SetPoint("TOPRIGHT")
        v.toolbar:SetHeight(28)
        v.count = Style.Text(v.toolbar, "hero")
        v.count:SetPoint("LEFT", 0, 0)
        v.sources = Style.Text(v.toolbar, "meta")
        v.sources:SetPoint("BOTTOMLEFT", v.count, "BOTTOMRIGHT", 8, 2)
        v.alert = Style.Switch(v.toolbar, function(on)
            local d = ns.DB and ns.DB()
            if d then d.lootWishAlert = on and true or false end
            if ns.Data then ns.Data.Changed("loot") end
        end, { "Alert when one drops", "One alert when a wished item shows in a loot window or a roll, through your alert settings." })
        v.alert:SetPoint("LEFT", v.sources, "RIGHT", 8, 0)
        if ns.Options and ns.Options.Bind then ns.Options.Bind("lootWishAlert", "quick", "loot/wishlist") end
        v.alertLabel = Style.Text(v.toolbar, "body")
        v.alertLabel:SetTextColor(COLORS.t1[1], COLORS.t1[2], COLORS.t1[3])
        v.alertLabel:SetPoint("LEFT", v.alert, "RIGHT", 6, 0)
        v.alertLabel:SetText("Alert when one drops")
        v.quickTag = Style.Tag(v.toolbar)
        v.quickTag:SetPoint("LEFT", v.alertLabel, "RIGHT", 6, 0)
        v.quickTag:Set("quick switch", "compare", false)
        -- "Add my Best in Slot" (LootBis.lua, Release B: guarded).
        if UI.wishlistHook then v.extra = UI.wishlistHook(v, v.toolbar) end
        v.holder = CreateFrame("Frame", nil, v)
        v.holder:SetPoint("TOPLEFT", v.toolbar, "BOTTOMLEFT", 0, -GAP)
        v.holder:SetPoint("BOTTOMRIGHT")
        v.scroll = Scroller(v.holder)
        v.scroll.onView = LoadVisible
        v.empty = Style.Text(v.holder, "body", "CENTER")
        v.empty:SetTextColor(COLORS.t3[1], COLORS.t3[2], COLORS.t3[3])

        function v:Footer() return nil end

        -- A Where to go tile: selects its group here, scrolls to it; never leaves the tab.
        function v:Jump(key)
            state.wishGroup = key
            local top = self.groupTop and self.groupTop[key]
            if top then self.scroll:ScrollTo(top) end
            for _, t in ipairs(self.where:Used("where")) do
                t.selected = t.groupKey == key
                t:Paint()
            end
        end

        function v:Refresh()
            if self.extra and self.extra.Refresh then self.extra:Refresh() end
            local d = ns.DB and ns.DB()
            self.alert:SetOn(not d or d.lootWishAlert ~= false)
            local w = WishDataSoon()
            local ws, s = self.where, self.scroll
            -- Nothing it shows moved (the list, its gains, the items read, the widths): the parts
            -- already placed stay, only the ones near the view are filled (300 wishes are 300
            -- placed rows). The Best in Slot card under it reads its own data: built every time.
            local sig = w and not UI.wishlistMore and table.concat({ tostring(w), tostring(UI.UpgradesOnly()), tostring(Call("GainKey")),
                Data.Key({ "loot", "lootSeen", "lootItems" }), ws:Width(), s:Width(), tostring(state.wishGroup) }, "|") or nil
            if sig and sig == self.sig then
                ws:ShowLazy()
                s:ShowLazy()
                return
            end
            self.sig = sig
            ws:Begin()
            s:Begin()
            self.empty:Hide()
            if not w then
                self.count:SetText("")
                self.sources:SetText(Muted("Sorting your wishlist by where each item drops..."))
                ws:End()
                s:End()
                return
            end
            local n = #w.wishes
            self.count:SetText(Plural(n, "item"))
            self.sources:SetText("")
            self.clear:SetEnabled(n > 0, "the wishlist is empty")
            self.left.sub:SetText(Plural(0, "place"))
            if n == 0 then
                ws:End()
                s:End()
                self.empty:ClearAllPoints()
                self.empty:SetPoint("TOP", self.holder, "TOP", 0, -math.floor((self.holder:GetHeight() or 300) / 3))
                self.empty:SetPoint("LEFT", 8, 0)
                self.empty:SetPoint("RIGHT", -8, 0)
                self.empty:SetText("Your wishlist is empty. Star an item anywhere in Loot.")
                self.empty:Show()
                return
            end
            -- Upgrades only (the page's tool option, UI.UpKeep): no gain is hidden and counted.
            local upOnly = UI.UpgradesOnly()
            self.notUp, self.unknownUp, self.partlyUp = 0, 0, 0
            self.groupTop = {}
            -- Places first (their order), then one card for quest rewards, crafted and the rest.
            local groups, rest = {}, { key = "rest", kind = "rest", name = "Quest rewards, crafted and other sources", rows = {} }
            for _, g in ipairs(w.groups) do
                if g.kind == "instance" or g.kind == "zone" then groups[#groups + 1] = g
                else for _, r in ipairs(g.rows) do rest.rows[#rest.rows + 1] = r end end
            end
            if #rest.rows > 0 then groups[#groups + 1] = rest end
            local tiles, cards = 0, 0
            for _, g in ipairs(groups) do
                local keep = {}
                for _, r in ipairs(g.rows) do
                    local ok = true
                    if upOnly then ok = UI.UpKeep(r.item, self) end
                    if ok then keep[#keep + 1] = r end
                end
                if #keep > 0 then
                    -- Where to go: places (instances and zones) as 54 high tiles, drawn near the view only.
                    if g.kind == "instance" or g.kind == "zone" then
                        tiles = tiles + 1
                        ws:Lazy("where", MakeArtCard, FillWhere, { g = g, keep = keep }, WHERE_TILE_H)
                        ws:Gap(6)
                    end
                    -- The group: a card with its strip and its item rows, each drawn near the view only.
                    cards = cards + 1
                    local top = s.y
                    self.groupTop[g.key] = top
                    local h = STRIP_H + #keep * DROP_H + 2
                    s:LazyAt("groupcard", MakeGroupCard, FillGroupCard, g, 0, top, s.w, h)
                    s:Lazy("strip", MakeStrip, FillStrip, g, STRIP_H)
                    for _, r in ipairs(keep) do Drop(s, WishDrop(r), 0) end
                    s:Gap(2 + GAP)
                end
            end
            -- Counts that agree with what shows: places = the Where to go tiles, sources = the group cards.
            self.left.sub:SetText(Plural(tiles, "place"))
            self.sources:SetText("from " .. Plural(cards, "source"))
            -- What Upgrades only hid and kept, then one line under the lists: what the alert does.
            if upOnly then UI.UpgradesNote(s, self) end
            Note(s, Style.ToneHex("t4") .. "When one of these shows in a loot window or a roll, " .. ns.NAME
                .. " says so once, through your alert settings. It never rolls or loots.|r")
            if UI.wishlistMore then ns.SafeCall(UI.wishlistMore, s, self) end
            ws:End()
            s:End()
            if state.wishGroup and self.groupTop[state.wishGroup] == nil then state.wishGroup = nil end
        end
        return v
    end
end

---------------------------------------------------------------------------
local BuildResults, OnSearchText
do
    -- Search: the title-bar box, its instant results, the results view
    ---------------------------------------------------------------------------
    local KIND_LABEL = { instance = "Dungeon", zone = "Zone", boss = "Boss", quest = "Quest", item = "Item", mob = "Mob" }
    local RESULT_CHIPS = { { key = "all", label = "All" }, { key = "instance", label = "Instances" }, { key = "boss", label = "Mobs" },
        { key = "quest", label = "Quests" }, { key = "zone", label = "Zones" }, { key = "item", label = "Items" } }
    -- Index kinds that count under another chip / instant-results group.
    local CHIP_OF = { mob = "boss" }

    -- Opens what a result names: an instance or zone, a boss's instance (a rare's zone), a quest's place, an item.
    function UI.OpenResult(r)
        if type(r) ~= "table" then return false end
        UI.CloseQuick()
        if r.kind == "instance" then return UI.ShowInstance(r.id)
        elseif r.kind == "zone" then return UI.ShowZone(r.id)
        elseif r.kind == "item" then return UI.ShowItem(r.id)
        elseif r.kind == "boss" or r.kind == "mob" then
            local c = Call("Creature", r.id)
            if c and c.instance then return UI.ShowInstance(c.instance) end
            if c and c.zone then return UI.ShowZone(c.zone) end
            for _, inst in ipairs(List("Instances")) do
                for _, b in ipairs(List("Bosses", inst.id)) do if b.id == r.id then return UI.ShowInstance(inst.id) end end
            end
        elseif r.kind == "quest" then
            local q = Call("Quest", r.id)
            if q and q.instances and q.instances[1] then return UI.ShowInstance(q.instances[1]) end
            if q and q.zone then return UI.ShowZone(q.zone) end
        end
        return false
    end

    -- The search over Loot's index, without sorting every match: hits go into
    -- buckets by (where the text matches, kind, name length) in index order,
    -- which is exactly Loot.Search's order; results are read off the buckets
    -- until `limit`. counts: matches per kind, all of them. One pass over the
    -- index, no comparator: a one-letter search stays a millisecond or two.
    local KIND_RANK = { instance = 1, zone = 2, boss = 3, quest = 4, item = 5, mob = 6 }
    local PLACE = { instance = true, zone = true }

    local function IndexReady()
        return Data.Peek("lootIndex") ~= nil
    end

    -- Builds Loot's search index in steps (a background job), once; done() after.
    local indexing = false
    function UI.WarmIndex(done)
        if IndexReady() then if done then done() end return true end
        local lt = L()
        if not (lt and lt.SearchIndex) then return false end
        if not (Data.Clock and Data.Clock()) then
            lt.SearchIndex()   -- the offline harness: no frames to spread it over
            if done then done() end
            return true
        end
        if indexing then return false end
        indexing = true
        Data.Background("lootui:index", function()
            lt.SearchIndex()
            indexing = false
            -- The box or the results wait on it: a window's share of the frame, and what waits runs on a later frame.
            if done then NextFrame(done) end
        end, nil, { budget = Data.UI_BUDGET })
        return false
    end
    UI.IndexReady = IndexReady

    -- perGroup: `limit` applies to each of places, bosses, quests and items.
    function UI.SearchTop(text, limit, kind, perGroup)
        local out, counts = {}, { all = 0 }
        local lt = L()
        if type(text) ~= "string" or not (lt and lt.SearchIndex) then return out, counts end
        local q = text:gsub("^%s+", ""):gsub("%s+$", ""):lower()
        if q == "" then return out, counts end
        local idx = lt.SearchIndex()
        local find, sub = string.find, string.sub
        local inWord = "[%s%p]" .. q:gsub("%p", "%%%0")
        local buckets, maxLen = {}, 0
        for i = 1, idx.n do
            -- Inside a background job (the results view), the walk pauses at the frame's share.
            if i % 128 == 0 then Data.Step() end
            local s = idx.lower[i]
            local at = find(s, q, 1, true)
            if at then
                local k = idx.kind[i]
                local ck = CHIP_OF[k] or k
                counts[ck] = (counts[ck] or 0) + 1
                counts.all = counts.all + 1
                if not kind or kind == "all" or ck == kind or (kind == "place" and PLACE[k]) then
                    local where = at == 1 and 0 or (find(sub(s, at - 1, at - 1), "[%s%p]") and 1) or 2
                    if where == 2 and find(s, inWord) then where = 1 end
                    local len = #s
                    if len > maxLen then maxLen = len end
                    local key = (where * 8 + (KIND_RANK[k] or 7)) * 512 + math.min(len, 511)
                    local b = buckets[key]
                    if not b then b = {} buckets[key] = b end
                    b[#b + 1] = i
                end
            end
        end
        limit = limit or 100
        local per = {}
        for where = 0, 2 do
            for rank = 1, 7 do
                for len = 1, math.min(maxLen, 511) do
                    local b = buckets[(where * 8 + rank) * 512 + len]
                    if b then
                        for _, i in ipairs(b) do
                            local k = idx.kind[i]
                            if perGroup then
                                local g = PLACE[k] and "place" or CHIP_OF[k] or k
                                if (per[g] or 0) < limit then
                                    per[g] = (per[g] or 0) + 1
                                    out[#out + 1] = { kind = k, id = idx.id[i], label = idx.label[i], sub = idx.sub[i] }
                                end
                            else
                                if #out >= limit then return out, counts end
                                out[#out + 1] = { kind = k, id = idx.id[i], label = idx.label[i], sub = idx.sub[i] }
                            end
                        end
                    end
                end
            end
        end
        return out, counts
    end

    -- The results view's per-category lists (plan §17: items / mobs / quests /
    -- places with columns, sort by a column title, and filters). Facts are read
    -- once per result for the filters; an unknown fact never passes a set filter
    -- (it is left out and counted, never guessed).
    local RCOLS = {
        all = { labelWidth = 60, colWidths = { 40 }, columns = { name = "Name", label = "Kind", "Gain" } },
        item = { labelWidth = 0, colWidths = { 120, 54, 44, 140, 100 }, columns = { name = "Item", "Gain", "Chance", "Level", "From", "Slot" } },
        boss = { labelWidth = 44, colWidths = { 44, 40, 120 }, columns = { name = "Name", label = "Type", "Level", "Drops", "Where" } },
        quest = { labelWidth = 110, colWidths = { 40, 130 }, columns = { name = "Quest", label = "Status", "Level", "Where" } },
        instance = { labelWidth = 60, colWidths = { 50, 40 }, columns = { name = "Place", label = "Kind", "Level", "Players" } },
        zone = { labelWidth = 60, colWidths = { 50 }, columns = { name = "Zone", label = "Kind", "Level" } },
    }
    local SOURCE_CAT = { boss = "drop", trash = "drop", rare = "drop", mob = "drop", shared = "drop", drop = "drop",
        quest = "quest", crafted = "crafted", vendor = "vendor", world = "world" }
    local SOURCE_LABEL = { drop = "Drop", quest = "Quest", crafted = "Crafted", vendor = "Vendor", world = "World drop" }
    local MOB_TYPE = { boss = "Boss", rare = "Rare", mob = "Mob" }
    local RFILTERS = {
        item = {
            { field = "slot", label = "Slot", options = SLOTS },
            { field = "quality", label = "Quality", options = { { key = "all", label = "Any quality" }, { key = 2, label = "Uncommon and better" },
                { key = 3, label = "Rare and better" }, { key = 4, label = "Epic" } } },
            { field = "level", label = "Level", options = { { key = "all", label = "Any level" }, { key = "now", label = "Usable at your level" },
                { key = "near", label = "Your level, 5 either side" } } },
            { field = "source", label = "Source", options = { { key = "all", label = "Any source" }, { key = "drop", label = "Drops" },
                { key = "quest", label = "Quests" }, { key = "crafted", label = "Crafted" }, { key = "vendor", label = "Vendors" },
                { key = "world", label = "World drops" } } },
        },
        boss = { { field = "type", label = "Type", options = { { key = "all", label = "Every type" }, { key = "boss", label = "Bosses" },
            { key = "rare", label = "Rares" }, { key = "mob", label = "Mobs" } } } },
        quest = { { field = "status", label = "Status", options = { { key = "all", label = "Any status" }, { key = "available", label = "Available" },
            { key = "log", label = "In your log" }, { key = "ready", label = "Ready to turn in" }, { key = "done", label = "Done" },
            { key = "locked", label = "Locked" } } } },
        instance = { { field = "kind", label = "Kind", options = { { key = "all", label = "Dungeons and raids" }, { key = "dungeon", label = "Dungeons" },
            { key = "raid", label = "Raids" } } } },
    }
    UI.RESULT_COLUMNS, UI.RESULT_FILTERS = RCOLS, RFILTERS

    -- The filter values of a chip this session ({ field = key }).
    function UI.ResultFilter(chip, field, value)
        state.rf = state.rf or {}
        state.rf[chip] = state.rf[chip] or {}
        if field ~= nil and value ~= nil then state.rf[chip][field] = value end
        return state.rf[chip]
    end

    local function ResultFacts(r)
        local f = {}
        if r.kind == "item" then
            local it = Call("Item", r.id)
            f.slot, f.quality, f.level = it and it.slot, it and it.quality, it and it.reqLevel
            f.sources = {}
            for _, s in ipairs(List("ItemSources", r.id)) do
                local c = SOURCE_CAT[s.kind]
                if c then
                    f.sources[c] = true
                    f.source = f.source or c
                end
                -- From: the source with the best known chance.
                if type(s.chance) == "number" and (not f.chance or s.chance > f.chance) then f.chance, f.from = s.chance, s.name end
                if not f.from and s.name then f.from = s.name end
            end
        elseif r.kind == "boss" or r.kind == "mob" then
            local c = Call("Creature", r.id)
            -- Type: an open-world mob; a rare (the open world's, or one an instance's list marks rare);
            -- else a boss of its instance (the creature's own rank says "rare elite" for many bosses).
            if r.kind == "mob" then f.type = "mob"
            elseif c and c.instance then
                f.type = "boss"
                for _, b in ipairs(List("Bosses", c.instance)) do if b.id == r.id and b.rare then f.type = "rare" end end
            else f.type = c and c.zone and "rare" or "boss" end
            f.level = c and (c.minLevel or c.level)
            f.levelText = f.level and Band(f.level, c.maxLevel) or nil
            f.where = r.sub
        elseif r.kind == "quest" then
            local q = Call("Quest", r.id)
            f.level = q and q.level
            if q then
                f.status, f.lockWhy = QuestStatus(q)
                local inst = q.instances and q.instances[1] and Call("Instance", q.instances[1])
                local z = not inst and q.zone and Call("Zone", q.zone)
                f.where = (inst and inst.name) or (z and z.name) or nil
            end
        elseif r.kind == "instance" then
            local inst = Call("Instance", r.id)
            f.type, f.level, f.size = inst and inst.kind, inst and inst.minLevel, inst and inst.size
            f.levelText = f.level and Band(f.level, inst.maxLevel) or nil
        elseif r.kind == "zone" then
            local z = Call("Zone", r.id)
            f.level = z and z.minLevel
            f.levelText = f.level and Band(f.level, z.maxLevel) or nil
        end
        return f
    end
    UI.ResultFacts = ResultFacts

    -- Facts kept between redraws (a results list redraws for every item the client
    -- answers): an item's until the client answers that item, every one when the
    -- Loot data or the kills seen move. A quest's status follows the quest log, so it is read each time.
    local kept = { facts = {}, searches = {} }
    function kept.Facts(r)
        if r.kind == "quest" then return ResultFacts(r) end
        local key = Data.Key({ "loot", "lootSeen" })
        if key ~= kept.factsKey then kept.facts, kept.factsKey = {}, key end
        local id = r.kind .. ":" .. tostring(r.id)
        local f = kept.facts[id]
        if not f then f = ResultFacts(r) kept.facts[id] = f end
        return f
    end
    function kept.Has(r)
        return r.kind == "quest" or (kept.factsKey == Data.Key({ "loot", "lootSeen" }) and kept.facts[r.kind .. ":" .. tostring(r.id)] ~= nil)
    end
    function UI.ForgetFacts(itemId) kept.facts["item:" .. tostring(itemId)] = nil end

    -- The last searches (text and chip), kept while the index is the same one.
    function kept.Search(text, chip, build)
        local idx = Data.Peek("lootIndex")
        if idx ~= kept.index then kept.searches, kept.index = {}, idx end
        local key = text .. "\0" .. chip
        local s = kept.searches[key]
        if not s and build then
            local found, counts = UI.SearchTop(text, 300, chip)
            s = { found = found, counts = counts }
            local n = 0
            for _ in pairs(kept.searches) do n = n + 1 end
            if n >= 8 then kept.searches = {} end
            kept.searches[key] = s
        end
        return s
    end

    -- The search and its results' facts as a background job (the first look at a
    -- search reads every match's sources); done() on a later frame.
    function kept.Job(text, chip, done)
        if Data.JobState("job:lootui:search") then return end
        Data.Background("job:lootui:search", function()
            local s = kept.Search(text, chip, true)
            Data.Step()
            if chip ~= "all" then
                for _, r in ipairs(s.found) do
                    kept.Facts(r)
                    Data.Step()
                end
            end
            NextFrame(done)
        end, nil, { budget = Data.UI_BUDGET })
    end

    -- true, or false + "unknown" when an unknown fact kept the result out.
    local function ResultPasses(chip, f, flt, me)
        local function set(v) return v ~= nil and v ~= "all" end
        if chip == "item" then
            if set(flt.slot) then
                if not f.slot then return false, "unknown" end
                if not SlotMatch(flt.slot, f.slot) then return false end
            end
            if set(flt.quality) then
                if type(f.quality) ~= "number" then return false, "unknown" end
                if f.quality < flt.quality then return false end
            end
            if set(flt.level) then
                if type(f.level) ~= "number" or not me then return false, "unknown" end
                if flt.level == "now" and f.level > me then return false end
                if flt.level == "near" and math.abs(f.level - me) > 5 then return false end
            end
            if set(flt.source) then
                if not next(f.sources or {}) then return false, "unknown" end
                if not f.sources[flt.source] then return false end
            end
        elseif chip == "boss" then
            if set(flt.type) and f.type ~= flt.type then return false end
        elseif chip == "quest" then
            if set(flt.status) then
                if not f.status then return false, "unknown" end
                if f.status ~= flt.status then return false end
            end
        elseif chip == "instance" then
            if set(flt.kind) then
                if not f.type then return false, "unknown" end
                if f.type ~= flt.kind then return false end
            end
        end
        return true
    end
    UI.ResultPasses = ResultPasses

    -- A level the data gives (0 is "none given": the unknown tag, never 0).
    function kept.Known(level) return type(level) == "number" and level > 0 and level or nil end
    -- The gain cell: the plain figure in its colour (Style.GainText, as every list), "at 42"
    -- after a later one, "not for you" muted; unknown is the unknown tag. Sorted by the figure.
    function kept.GainFigure(id, reqLevel)
        local spec = GainSpec(id, Call("Usable", id) == false, reqLevel)
        local t = Style.GainText(spec)
        if t.text then return t.text .. (t.tag and (" " .. Muted(t.tag[1])) or ""), spec.value end
        if spec.kind == "no" then return Muted("not for you"), nil end
        return ns.UNKNOWN, nil
    end
    local function ResultRow(r, chip, f)
        local row = { result = r, key = r.kind .. ":" .. tostring(r.id), label = KIND_LABEL[r.kind] or r.kind }
        if chip and chip ~= "all" and f then
            local U = ns.UNKNOWN
            row.text = HEX.white .. tostring(r.label) .. "|r"
            if r.kind == "item" then
                local info = ItemShown(r.id)
                row.itemId, row.loaded, row.icon = r.id, info.loaded, info.icon
                row.link = info.link or (QualityHex(info.quality) .. "x")
                row.text = info.plain and info.name or row.text
                row.label = nil
                local gain, gv = kept.GainFigure(r.id, info.reqLevel)
                row.cols = { gain, f.chance and ChanceText(f.chance) or (f.source == "quest" and Style.TagText("Quest", "compare")) or U,
                    kept.Known(f.level) or U, f.from or (SOURCE_LABEL[f.source] or U), SlotText(f.slot) or U }
                row.sort = { [1] = gv }
                row.tooltip = function(owner) ItemTip(owner, r.id) end
            elseif r.kind == "boss" or r.kind == "mob" then
                row.label = MOB_TYPE[f.type] or "?"
                local n = #DropList("creature", r.id)
                row.cols = { f.levelText or U, n, f.where or U }
            elseif r.kind == "quest" then
                local tag = f.status and QUEST_TAG[f.status]
                row.label = tag and Style.TagText(tag[1], tag[2]) or Style.TagText("?", "unknown")
                row.cols = { kept.Known(f.level) or U, f.where or U }
            elseif r.kind == "instance" then
                row.label = f.type == "raid" and "Raid" or (f.type == "dungeon" and "Dungeon" or Unknown("?"))
                row.cols = { f.levelText or U, f.size or U }
            elseif r.kind == "zone" then
                row.cols = { f.levelText or U }
            end
            return row
        end
        if r.kind == "item" then
            local info = ItemShown(r.id)
            row.itemId, row.loaded = r.id, info.loaded
            row.icon = info.icon
            row.link = info.link or (QualityHex(info.quality) .. "x")
            row.text = (info.plain and info.name or HEX.white .. tostring(r.label) .. "|r") .. (info.sub ~= "" and info.sub and Muted("  " .. info.sub) or "")
            local gain, gv = kept.GainFigure(r.id, info.reqLevel)
            row.cols = { gain }
            row.sort = { [1] = gv }
            row.tooltip = function(owner) ItemTip(owner, r.id) end
        else
            row.text = HEX.white .. tostring(r.label) .. "|r" .. (r.sub and Muted("  " .. tostring(r.sub)) or "")
            row.cols = { "" }
        end
        return row
    end

    function BuildResults(parent)
        local v = CreateFrame("Frame", nil, parent)
        v:SetAllPoints()
        -- Toolbar: "‹ Back", the search box (210), the category chips with counts; the category's
        -- filters and the count under them; one card with the list.
        v.back = CreateFrame("Button", nil, v)
        v.back:SetSize(44, 22)
        v.back:SetPoint("TOPLEFT", 0, 0)
        v.back.text = Style.Text(v.back, "body")
        v.back.text:SetPoint("LEFT")
        v.back.text:SetTextColor(COLORS.accentHi[1], COLORS.accentHi[2], COLORS.accentHi[3])
        v.back.text:SetText("\226\128\185 Back")
        v.back:SetScript("OnClick", function() UI.CloseResults() end)
        v.back.opens = "the tab and view the search came from"
        -- The search itself is the title bar's box (typing there redraws these results).
        v.chips = Style.Chips(v, RESULT_CHIPS, function(key)
            state.chip = key
            UI.Refresh()
        end)
        v.chips:SetPoint("LEFT", v.back, "RIGHT", 8, 0)
        v.what = Style.Text(v, "meta", "RIGHT")
        v.what:SetPoint("TOPRIGHT", 0, -32)
        v.up, v.upLabel = UI.UpgradesSwitch(v)
        v.up:ClearAllPoints()
        v.upLabel:ClearAllPoints()
        v.upLabel:SetPoint("RIGHT", v.what, "LEFT", -12, 0)
        v.up:SetPoint("RIGHT", v.upLabel, "LEFT", -6, 0)
        -- Filters of the chosen category: one dropdown button each.
        v.filterBtns = {}
        for i = 1, 4 do
            local b = Style.Button(v, "", 150, nil, "Filter this list.", { small = true })
            b:SetScript("OnClick", function(self)
                local def = self.def
                if not def then return end
                local items = {}
                local cur = UI.ResultFilter(state.chip)[def.field] or "all"
                for _, o in ipairs(def.options) do
                    items[#items + 1] = { label = o.label, selected = o.key == cur, pick = function()
                        UI.ResultFilter(state.chip, def.field, o.key)
                        UI.Refresh()
                    end }
                end
                Style.OpenDropdown(self, items)
            end)
            b:Hide()
            v.filterBtns[i] = b
        end
        v.card = Style.Card(v, "Results")
        v.card:SetPoint("TOPLEFT", 0, -(28 + 22 + GAP))
        v.card:SetPoint("BOTTOMRIGHT")
        v.card:SetFoot("An unknown chance or gain sorts after the known ones, in its own place, never as 0.")
        local holder = v.card.content
        v.holder = v.card
        v.list = StarDrawn(WantDrawn(Style.List(holder, { labelWidth = 60, colWidths = { 40 }, columns = { name = "Name", label = "Kind", "Gain" },
            rowButton = StarSpec, rowButtonWidth = 22,
            itemKey = function(item) return item.key end,
            onClick = function(item) if item.result then UI.OpenResult(item.result) end end,
            menu = function(item, row) return item.result and item.result.kind == "item" and Call("ItemMenu", row, item.result.id) or nil end })))
        v.layout = "all"

        function v:Footer() return "Strictly a search: type in the box above. Click a column title to sort; places open in the Journal or Open world, items beside the list." end

        -- Columns and filter buttons for the chosen chip.
        -- The view's width: the window's content left of the item pane.
        function v:Room()
            local w = self:GetWidth() or 0
            if w < 200 then w = (self:GetParent() and self:GetParent():GetWidth()) or 700 end
            return math.floor(w)
        end
        -- Filter buttons as wide as their labels, in rows inside the view; the card starts
        -- under the last row. The first row ends 8 before the Upgrades only switch, which keeps
        -- its place left of the count at the right; a button that does not fit there goes to
        -- the next row, and when none fits beside the switch the filters start on the row under.
        function v:PlaceFilters()
            local room = self:Room()
            local function SW(fs) return fs and fs.GetStringWidth and (fs:GetStringWidth() or 0) or 0 end
            self.whatW = SW(self.what)
            local group = self.whatW + 12 + SW(self.upLabel) + 6 + (self.up:GetWidth() or 0)
            local firstRoom = room - group - 8
            local x, y, rows = 0, 0, 0
            for _, b in ipairs(self.filterBtns) do
                if b:IsShown() then
                    local w = math.floor(math.min(room, (b.label and b.label:GetStringWidth() or 120) + 22) + 0.5)
                    b:SetWidth(w)
                    local rowRoom = y == 0 and firstRoom or room
                    if x + w > rowRoom and (x > 0 or y == 0) then x, y = 0, y + 26 end
                    if rows == 0 then rows = 1 end
                    if y / 26 + 1 > rows then rows = y / 26 + 1 end
                    b:ClearAllPoints()
                    b:SetPoint("TOPLEFT", x, -28 - y)
                    x = x + w + 4
                end
            end
            return math.max(1, rows)
        end
        -- The filter rows and the card under them.
        function v:PlaceTop()
            local rows = self:PlaceFilters()
            self.holder:ClearAllPoints()
            self.holder:SetPoint("TOPLEFT", 0, -(28 + rows * 26 - 4 + GAP))
            self.holder:SetPoint("BOTTOMRIGHT")
        end
        -- Item columns for the list's width: Item flexible (150 at least), From cut first,
        -- Slot dropped under 560. cols[1] is the rightmost (Gain).
        function v:ItemCols()
            local L = (self.holder:GetWidth() or 0) - 8
            if L < 200 then L = self:Room() - 8 end
            local slot = L >= 560 and 100 or false
            local fixed = 84 + 54 + 44 + 22 + 6 * 5 + 44 + (slot and (slot + 6) or 0)
            local from = math.max(0, math.min(140, L - fixed - 150))
            if from < 50 then from = false end
            local widths = { 84, 54, 44, from, slot }
            local key = tostring(from) .. "|" .. tostring(slot)
            return widths, key
        end

        function v:Layout(chip)
            local defs = RFILTERS[chip] or {}
            local flt = UI.ResultFilter(chip)
            for i, b in ipairs(self.filterBtns) do
                local def = defs[i]
                b.def = def
                if def then
                    local cur, label = flt[def.field] or "all", nil
                    for _, o in ipairs(def.options) do if o.key == cur then label = o.label end end
                    b:SetLabel(def.label .. ": " .. tostring(label or cur))
                    b:Show()
                else
                    b:Hide()
                end
            end
            self:PlaceTop()
            local cols = RCOLS[chip] or RCOLS.all
            local widths, key = cols.colWidths, chip
            if chip == "item" then
                local w, k = self:ItemCols()
                widths, key = w, chip .. "|" .. k
            end
            -- The gain column names a goal other than Damage ("Survival", D-2026): its figures are that
            -- goal's. The short name fits the column; the narrow one widens for it.
            local G = ns.LootGoals
            local main = G and G.Main() or "damage"
            local head = main ~= "damage" and G.Short(main) or nil
            local columns = cols.columns
            if head then
                key = key .. "|" .. head
                self.goalCols = self.goalCols or {}
                local gc = self.goalCols[chip .. "|" .. head]
                if not gc then
                    gc = {}
                    for k, val in pairs(cols.columns) do gc[k] = val end
                    gc[1] = head
                    self.goalCols[chip .. "|" .. head] = gc
                end
                columns = gc
                if chip ~= "item" and widths[1] and widths[1] < 56 then
                    self.goalWidths = self.goalWidths or {}
                    local gw = self.goalWidths[chip]
                    if not gw then
                        gw = {}
                        for i, w in ipairs(widths) do gw[i] = w end
                        gw[1] = 56
                        self.goalWidths[chip] = gw
                    end
                    widths = gw
                end
            end
            if self.layout ~= key then
                local sameChip = self.layoutChip == chip
                self.layout, self.layoutChip = key, chip
                self.list.labelWidth = cols.labelWidth
                self.list.colWidths = widths
                -- Only the widths moved (the pane opened, a resize): measured again at the next
                -- draw, which SetItems below makes; new titles draw now.
                self.list:SetColumns(columns, true)
            end
        end

        function v:Refresh()
            local text = state.find or ""
            local chip = state.chip or "all"
            self.chips:Select(chip)
            self.up:SetOn(UI.UpgradesOnly())
            self:Layout(chip)
            self.hiddenUnknown, self.notUp, self.unknownUp, self.partlyUp = 0, 0, 0, 0
            self.what:SetText("")
            local catName = ({ all = "All results", instance = "Instances", boss = "Bosses", quest = "Quests", zone = "Zones", item = "Items" })[chip] or "Results"
            self.card.title:SetText(catName)
            self.card.sub:SetText(text ~= "" and ("matching \"" .. text .. "\"") or "")
            if text:gsub("%s", "") == "" then
                for _, c in ipairs(RESULT_CHIPS) do
                    self.chips:SetCount(c.key, nil)
                    self.chips:SetChipShown(c.key, true)
                end
                self.list:SetItems({})
                return
            end
            if not IndexReady() then
                UI.WarmIndex(function() if UI.IsShown() then UI.Refresh() end end)
                if not IndexReady() then
                    self.list:SetItems({ { text = Muted("Indexing... results show in a moment.") } })
                    return
                end
            end
            -- Found and its facts kept: drawn now; else worked out in the background first.
            local s = kept.Search(text, chip)
            -- (A few facts missing, as after the client answers an item: read now.)
            local ready = s ~= nil
            if ready and chip ~= "all" then
                local missing = 0
                for _, r in ipairs(s.found) do
                    if not kept.Has(r) then
                        missing = missing + 1
                        if missing > 8 then ready = false break end
                    end
                end
            end
            if not ready then
                if Data.Clock and Data.Clock() then
                    kept.Job(text, chip, function() if self:IsShown() then UI.Refresh() end end)
                    self.list:SetItems({ { text = Style.ToneHex("t3") .. "Searching\226\128\166|r" } })
                    return
                end
                s = kept.Search(text, chip, true)
            end
            local found, counts = s.found, s.counts
            -- A kind with no result is not offered (All, and the chip you are on, always are).
            for _, c in ipairs(RESULT_CHIPS) do
                local n = counts[c.key] or 0
                self.chips:SetCount(c.key, n)
                if c.key ~= "all" then self.chips:SetChipShown(c.key, n > 0 or chip == c.key) end
            end
            local flt, me = UI.ResultFilter(chip), PlayerLevel()
            local upOnly = UI.UpgradesOnly()
            -- Rows are made when drawn; a category's facts are read now (its filters need them).
            local rows = {}
            for _, r in ipairs(found) do
                local keep, f = true, nil
                if chip ~= "all" then
                    f = kept.Facts(r)
                    local ok, why = ResultPasses(chip, f, flt, me)
                    if not ok then
                        keep = false
                        if why == "unknown" then self.hiddenUnknown = self.hiddenUnknown + 1 end
                    end
                end
                -- Upgrades only (UI.UpKeep): no gain is hidden and counted; partly unknown and ? stay.
                if keep and upOnly and r.kind == "item" then keep = UI.UpKeep(r.id, self) end
                if keep then
                    rows[#rows + 1] = Data.Row(function(rr) return ResultRow(rr, chip, f) end, r, { key = r.kind .. ":" .. tostring(r.id), result = r,
                        itemId = r.kind == "item" and r.id or nil })
                end
            end
            local notes = {}
            if self.hiddenUnknown > 0 then notes[#notes + 1] = Plural(self.hiddenUnknown, "result") .. " left out: not known for that filter (?)" end
            local upHidden, upKept
            if upOnly then upHidden, upKept = UI.UpKeepNotes(self, "item") end
            if upHidden then notes[#notes + 1] = upHidden end
            if #notes > 0 then
                self.card.sub:SetText(self.card.sub:GetText() .. "  \194\183  hidden: " .. table.concat(notes, ", "))
            end
            if upKept then self.card.sub:SetText(self.card.sub:GetText() .. "  \194\183  kept: " .. upKept) end
            local unit = chip == "item" and "item" or "result"
            self.what:SetText(Plural(#rows, unit))
            -- The count's width moves the first row's end (the switch keeps 8 from the filters).
            if (self.what:GetStringWidth() or 0) ~= self.whatW then self:PlaceTop() end
            self.list:SetItems(#rows > 0 and rows or { { text = Style.ToneHex("t3") .. (#found > 0 and "Nothing passes the filters."
                or ("Nothing found for \"" .. text .. "\".")) .. "|r" } })
        end
        return v
    end

    -- The instant results under the box: a few per kind, then "Show all".
    local quick
    local QUICK_PER = 3

    -- The menu under the box (420 wide, right edges aligned): the query line (30) with
    -- "Show all n" at its right, then per group a label line and up to three rows of
    -- 34: an icon 26 (items) or a glyph, the name with the typed part on an accent
    -- tint, a meta line at the right. A click opens the result.
    local QK = { W = 420, Q = 30, ROW = 34, LABEL = 20,
        GLYPH = { instance = "banner", zone = "home", boss = "swords", mob = "swords", quest = "info" } }

    function QK.MakeRow(parent)
        local b = CreateFrame("Button", nil, parent)
        b:SetHeight(QK.ROW)
        b:RegisterForClicks("LeftButtonUp")
        b.hl = Style.Texture(b, "HIGHLIGHT", COLORS.hover)
        b.hl:SetAllPoints()
        b.iconEdge = Style.Texture(b, "ARTWORK", COLORS.lineStrong)
        b.iconEdge:SetSize(26, 26)
        b.iconEdge:SetPoint("LEFT", 10, 0)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetDrawLayer("ARTWORK", 2)
        b.icon:SetPoint("TOPLEFT", b.iconEdge, "TOPLEFT", 1, -1)
        b.icon:SetPoint("BOTTOMRIGHT", b.iconEdge, "BOTTOMRIGHT", -1, 1)
        b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        b.glyph = Style.Glyph(b, "banner", 16, "t3")
        b.glyph:SetPoint("CENTER", b.iconEdge, "CENTER")
        b.meta = Style.Text(b, "meta", "RIGHT")
        b.meta:SetPoint("RIGHT", -10, 0)
        b.name = Style.Text(b, "body")
        b.name:SetPoint("LEFT", b.iconEdge, "RIGHT", 10, 0)
        b.name:SetPoint("RIGHT", b.meta, "LEFT", -8, 0)
        if b.name.SetWordWrap then b.name:SetWordWrap(false) end
        -- The typed part of the name, on an accent tint (measured on a twin of the name).
        b.hit = Style.Texture(b, "BORDER", COLORS.accent)
        b.hit:SetAlpha(0.28)
        b.hit:SetHeight(16)
        b.measure = Style.Text(b, "body")
        b.measure:Hide()
        GuardPress(b, function(self) return self.item and self.item.key end)
        b:SetScript("OnClick", function(self)
            if not self:SamePress() then return end
            local item = self.item
            if item and item.result then UI.OpenResult(item.result) end
        end)
        b:SetScript("OnEnter", function(self)
            local item = self.item
            if item and item.tooltip then item.tooltip(self) end
        end)
        b:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
        b.opens = "the result: an item beside the list, a boss or place in the Journal"
        return b
    end

    local function BuildQuick()
        quick = CreateFrame("Frame", ns.FRAME .. "LootSearchResults", UIParent)
        quick:SetFrameStrata("FULLSCREEN_DIALOG")
        quick:SetClampedToScreen(true)
        quick:EnableMouse(true)
        quick:SetSize(QK.W, 200)
        Style.Surface(quick, "menu")
        quick.query = CreateFrame("Frame", nil, quick)
        quick.query:SetPoint("TOPLEFT", 0, 0)
        quick.query:SetPoint("TOPRIGHT", 0, 0)
        quick.query:SetHeight(QK.Q)
        quick.query.glyph = Style.Glyph(quick.query, "search", 12, "t3")
        quick.query.glyph:SetPoint("LEFT", 10, 0)
        quick.query.rule = Style.HLine(quick.query, COLORS.line)
        quick.query.rule:SetPoint("BOTTOMLEFT")
        quick.query.rule:SetPoint("BOTTOMRIGHT")
        quick.showAll = CreateFrame("Button", nil, quick.query)
        quick.showAll:SetHeight(QK.Q)
        quick.showAll:SetPoint("RIGHT", -10, 0)
        quick.showAll.text = Style.Text(quick.showAll, "body", "RIGHT")
        quick.showAll.text:SetPoint("RIGHT")
        quick.showAll.text:SetTextColor(COLORS.accentHi[1], COLORS.accentHi[2], COLORS.accentHi[3])
        quick.showAll:SetScript("OnClick", function() UI.ShowAll() end)
        quick.showAll.opens = "every match in the results view"
        quick.query.text = Style.Text(quick.query, "body")
        quick.query.text:SetPoint("LEFT", quick.query.glyph, "RIGHT", 8, 0)
        quick.query.text:SetPoint("RIGHT", quick.showAll, "LEFT", -8, 0)
        if quick.query.text.SetWordWrap then quick.query.text:SetWordWrap(false) end
        quick.rows, quick.labels, quick.notes = {}, {}, {}
        -- What the menu shows (tests read items, as they did the list's).
        quick.list = { items = {} }
        quick:SetScript("OnUpdate", function(self)
            if not (frame and frame:IsShown()) then self:Hide() end
        end)
        quick:Hide()
        if UISpecialFrames then table.insert(UISpecialFrames, ns.FRAME .. "LootSearchResults") end
    end

    -- Paints one result row: the name, its typed part tinted, the meta line.
    function QK.FillRow(b, item, typed)
        b.item = item
        local r = item.result
        local name, meta = tostring(r.label or ""), r.sub
        if r.kind == "item" then
            local info = ItemShown(r.id)
            if not info.loaded then Want(r.id, info.it) end
            name = info.plain or name
            meta = info.sub ~= "" and info.sub or nil
            b.icon:SetTexture(info.icon)
            b.icon:Show()
            b.iconEdge:Show()
            local q = QualityRGB(info.quality)
            b.iconEdge:SetColorTexture(q[1], q[2], q[3], 1)
            b.glyph:Hide()
            b.name:SetTextColor(q[1], q[2], q[3])
        else
            b.icon:Hide()
            b.iconEdge:Hide()
            b.glyph:SetGlyph(QK.GLYPH[r.kind] or "circle")
            b.glyph:SetTone("t3")
            b.glyph:Show()
            local c = COLORS.t1
            b.name:SetTextColor(c[1], c[2], c[3])
        end
        b.name:SetText(name)
        b.meta:SetText(meta and tostring(meta) or (KIND_LABEL[r.kind] or ""))
        local at = typed ~= "" and name:lower():find(typed:lower(), 1, true)
        if at then
            b.measure:SetText(name:sub(1, at - 1))
            local x = at > 1 and (b.measure:GetStringWidth() or 0) or 0
            b.measure:SetText(name:sub(at, at + #typed - 1))
            local w = b.measure:GetStringWidth() or 0
            b.hit:ClearAllPoints()
            b.hit:SetPoint("LEFT", b.name, "LEFT", x - 1, 0)
            b.hit:SetWidth(math.max(1, w + 2))
            b.hit:Show()
        else
            b.hit:Hide()
        end
    end

    -- Lays the menu out for rows (UI.QuickRows' list, or one message line).
    function QK.Draw(rows, typed)
        quick.list.items = rows
        for _, b in ipairs(quick.rows) do b:Hide() end
        for _, l in ipairs(quick.labels) do l:Hide() end
        for _, n in ipairs(quick.notes) do n:Hide() end
        quick.query.text:SetText(typed)
        local total
        for _, it in ipairs(rows) do if it.showAll then total = it.total end end
        quick.showAll.text:SetText(total and ("Show all " .. total) or "")
        quick.showAll:SetWidth(math.max(1, quick.showAll.text:GetStringWidth() or 60))
        quick.showAll:SetShown(total ~= nil)
        local y, nr, nl, nn = QK.Q + 4, 0, 0, 0
        for _, it in ipairs(rows) do
            if it.header then
                nl = nl + 1
                local l = quick.labels[nl]
                if not l then
                    l = Style.Text(quick, "label")
                    quick.labels[nl] = l
                end
                l:SetText(string.upper(it.text))
                local c = COLORS.t4
                l:SetTextColor(c[1], c[2], c[3])
                l:ClearAllPoints()
                l:SetPoint("TOPLEFT", 10, -(y + 4))
                l:Show()
                y = y + QK.LABEL
            elseif it.result then
                nr = nr + 1
                local b = quick.rows[nr]
                if not b then
                    b = QK.MakeRow(quick)
                    quick.rows[nr] = b
                end
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", 0, -y)
                b:SetPoint("TOPRIGHT", 0, -y)
                QK.FillRow(b, it, typed)
                b:Show()
                y = y + QK.ROW
            elseif not it.showAll then
                nn = nn + 1
                local n = quick.notes[nn]
                if not n then
                    n = Style.Text(quick, "body")
                    quick.notes[nn] = n
                end
                n:SetText(it.text or "")
                local c = COLORS.t3
                n:SetTextColor(c[1], c[2], c[3])
                n:ClearAllPoints()
                n:SetPoint("TOPLEFT", 10, -(y + 8))
                n:SetPoint("RIGHT", -10, 0)
                n:Show()
                y = y + QK.Q
            end
        end
        quick:SetHeight(y + 6)
    end

    function UI.CloseQuick() if quick then quick:Hide() end end

    -- The rows the box shows for text (tests read them).
    -- Up to three per kind (the best matches, in Loot.Search's order), then
    -- "Show all N". Never sorts every match.
    function UI.QuickRows(text)
        local rows = {}
        local found, counts = UI.SearchTop(text, QUICK_PER, nil, true)
        local total = counts.all or 0
        if total == 0 then return rows, 0 end
        local ORDER = { { "Items", "item" }, { "Bosses", "boss" }, { "Quests", "quest" }, { "Places", "place" } }
        for _, o in ipairs(ORDER) do
            local n = 0
            for _, r in ipairs(found) do
                if (PLACE[r.kind] and "place" or CHIP_OF[r.kind] or r.kind) == o[2] then
                    n = n + 1
                    if n == 1 then rows[#rows + 1] = { header = true, text = o[1] } end
                    rows[#rows + 1] = ResultRow(r)
                end
            end
        end
        rows[#rows + 1] = { key = "showall", showAll = true, total = total, text = HEX.accent .. "Show all " .. total .. "  >|r" }
        return rows, total
    end

    -- Instant results: drawn SEARCH_DELAY after the last keystroke (typing a
    -- word runs one search, not one per letter); "indexing..." while the index
    -- is still being built in steps (it starts when the box first gets focus).
    local SEARCH_DELAY = 0.25
    local typedSerial = 0

    local function ShowQuick()
        if not (frame and frame.search and frame:IsShown()) then return end
        if state.typed:gsub("%s", "") == "" then UI.CloseQuick() return end
        if not quick then BuildQuick() end
        local rows
        if #(state.typed:gsub("%s", "")) < 2 then
            -- One letter matches thousands of names: wait for the next one (Enter still shows all).
            rows = { { text = Muted("Type one more letter, or press Enter for every match.") } }
        elseif not IndexReady() then
            UI.WarmIndex(ShowQuick)
            rows = IndexReady() and UI.QuickRows(state.typed) or { { text = Muted("Indexing... results show in a moment.") } }
        else
            rows = UI.QuickRows(state.typed)
        end
        if #rows == 0 then rows = { { text = Muted("Nothing by that name.") } } end
        quick:ClearAllPoints()
        quick:SetPoint("TOPRIGHT", frame.search, "BOTTOMRIGHT", 0, -2)
        quick:Show()
        QK.Draw(rows, state.typed or "")
    end
    UI.ShowQuick = ShowQuick

    function OnSearchText(text)
        state.typed = text or ""
        if not (frame and frame.search) then return end
        if state.typed:gsub("%s", "") == "" then UI.CloseQuick() return end
        typedSerial = typedSerial + 1
        local mine = typedSerial
        -- While the results show, the box is their search: they follow the text (no instant list over them).
        local function Show()
            if state.view == "results" and frame:IsShown() then
                UI.CloseQuick()
                if state.typed:gsub("%s", "") ~= "" then state.find = state.typed UI.Refresh() end
                return
            end
            ShowQuick()
        end
        if not (C_Timer and C_Timer.After) then Show() return end
        ns.After(SEARCH_DELAY, function() if mine == typedSerial then Show() end end)
    end

    -- "Show all": the results view over the current tab.
    function UI.ShowAll(text)
        text = text or state.typed or ""
        typedSerial = typedSerial + 1   -- a pending instant list is not shown over the results
        UI.CloseQuick()
        if text:gsub("%s", "") == "" then return false end
        if state.view ~= "results" then state.back = state.view end
        state.find, state.chip = text, "all"
        state.view = "results"
        if frame and frame.search and frame.search:GetText() ~= text then
            state.settingText = true
            frame.search:SetText(text)
            state.settingText = nil
        end
        UI.Open()
        return true
    end

    function UI.CloseResults()
        state.view = state.back or "overview"
        if state.view == "results" then state.view = "overview" end
        state.back = nil
        UI.Refresh()
    end

    -- Go to's "Search loot for ..." row and /talod loot find.
    function UI.Search(text) return UI.ShowAll(tostring(text or "")) end
end

---------------------------------------------------------------------------
-- Item detail pane: beside the tab, with Back
---------------------------------------------------------------------------
local function AHWhy()
    local AH = ns.AHHelper
    if not (AH and AH.Lookup and AH.IsOpen) then return "no Auction House helper" end
    if not AH.IsOpen() then return "open the Auction House first" end
    return nil
end

local function SourceRows(id)
    local rows = {}
    local other = 0
    for _, src in ipairs(List("ItemSources", id)) do
        local row = { key = src.kind .. ":" .. tostring(src.id) .. (src.side or "") }
        local sideName = src.side and L() and L().SIDE_NAME and L().SIDE_NAME[src.side]
        if not SideShown(src.side) then
            other = other + 1
            row = nil
        elseif src.kind == "world" then
            -- D.world: any mob of that level band may drop it (the Classic world-drop tables).
            row.label = "World"
            row.name, row.place, row.chance, row.src = "Random world drop", "mobs level " .. tostring(src.minLevel) .. "-" .. tostring(src.maxLevel), ns.UNKNOWN, src
            row.text = White("Random world drop") .. Muted("  mobs level " .. tostring(src.minLevel) .. "-" .. tostring(src.maxLevel) .. " anywhere")
                .. (sideName and Muted("  ·  " .. sideName .. " loot") or "")
            row.cols = { Unknown("?") }
            row.tooltip = function(owner) ns.Tooltip.Text(owner, { "Random world drop", "Any creature of level "
                .. tostring(src.minLevel) .. "-" .. tostring(src.maxLevel) .. " can drop it (Classic world-drop tables). "
                .. "The chance per kill is tiny and not listed (?)." }) end
        elseif src.kind == "vendor" then
            local place = src.zone and Call("Zone", src.zone)
            row.label = "Vendor"
            row.name, row.place, row.chance, row.src = src.name or "?", place and place.name or nil, "sold", src
            row.text = White(src.name or "?") .. (place and Muted("  " .. place.name) or "")
            row.cols = { Muted("sold") }
            row.open = function() if src.zone then UI.ShowZone(src.zone) end end
            row.tooltip = function(owner) ns.Tooltip.Text(owner, { tostring(src.name), place and place.name or nil,
                "Sold by this vendor (Classic database). Reputation or rank the vendor asks for is not checked here: "
                .. "the merchant window says.", Muted("Click: open its zone.") }) end
        elseif src.kind == "quest" then
            local q = Call("Quest", src.id) or src
            local st = QuestState(src.id)
            row.label = "Quest"
            row.name, row.place, row.chance, row.src = q and QuestTitle(q) or src.name or "?", "level " .. tostring(src.level or "?")
                .. (src.choice and " \194\183 pick one" or ""), st and QUEST_TAG[st][1] or ns.UNKNOWN, src
            row.text = White(q and QuestTitle(q) or src.name or "?") .. Muted("  level " .. tostring(src.level or "?"))
                .. (src.choice and Muted("  ·  pick one") or "")
            row.cols = { st and QUEST_TAG[st][1] or Unknown("?") }
            row.open = function()
                if src.instance then UI.ShowInstance(src.instance) elseif src.zone then UI.ShowZone(src.zone) end
            end
        elseif src.kind == "shared" then
            -- src.id is a place, not a creature: no "seen" counts.
            local place = src.instance and Call("Instance", src.instance) or (src.zone and Call("Zone", src.zone))
            row.label = "Shared"
            row.name, row.place, row.chance, row.src = "Shared drop", place and place.name or "?", type(src.chance) == "number" and ChanceText(src.chance) or ns.UNKNOWN, src
            row.text = White("Shared drop in " .. (place and place.name or "?")) .. Muted("  rare, many creatures there")
            row.cols = { ChanceText(src.chance, true) }
            row.open = function()
                if src.instance then UI.ShowInstance(src.instance) elseif src.zone then UI.ShowZone(src.zone) end
            end
        elseif src.kind == "crafted" then
            row.label = "Crafted"
            row.name, row.place, row.chance, row.src = src.name or "?", tostring(src.profession or "?") .. (src.skill and (" " .. src.skill) or ""), "", src
            row.text = White(src.name or "?") .. Muted("  " .. tostring(src.profession or "?") .. (src.skill and (" " .. src.skill) or ""))
            row.cols = { "" }
        else
            row.label = KIND_WORD[src.kind] and (src.kind:sub(1, 1):upper() .. src.kind:sub(2)) or "Drop"
            local place = src.instance and Call("Instance", src.instance) or (src.zone and Call("Zone", src.zone))
            row.text = White(src.name or "?") .. (place and Muted("  " .. place.name) or "")
            local seen = SeenText(id, src.id)
            row.cols = { ChanceText(src.chance, true) .. (seen and Muted("  " .. seen) or "") }
            row.label = (src.kind == "boss" and "Boss") or row.label
            row.name, row.place, row.src = src.name or "?", (place and place.name or "") .. (seen and (" \194\183 " .. seen) or ""), src
            row.chance = type(src.chance) == "number" and ChanceText(src.chance) or ns.UNKNOWN
            if sideName then row.text = row.text .. "  " .. Style.TagText(sideName, "plain") end
            row.open = function()
                if src.instance then UI.ShowInstance(src.instance) elseif src.zone then UI.ShowZone(src.zone) end
            end
            row.tooltip = function(owner)
                ns.Tooltip.Text(owner, { tostring(src.name), place and place.name or nil, "Chance: " .. ChanceText(src.chance, true),
                    seen and ("You " .. seen:gsub("^seen", "saw it") .. " looted corpses.") or nil, Muted("Click: open it.") })
            end
        end
        if row then rows[#rows + 1] = row end
    end
    if other > 0 then
        -- The other faction's loot (see Loot.SideShown): said, not listed; "Both factions" lists it.
        rows[#rows + 1] = { key = "otherside", text = Muted(Plural(other, "source") .. " for the other faction only  ·  "
            .. "\"Both factions\" in the Journal shows them") }
    elseif #rows == 0 then
        rows[1] = { text = Muted("No known source: a white vendor item, or not in " .. ns.NAME .. "'s data.") }
    end
    return rows
end

-- Read-only lines from other pages, each only when that page is loaded:
-- seen in your groups (Groups' loot log), worth ~x (prices you saw on the
-- Auction House: only tradeable items are listed there), you can make it
-- (Professions).
--
-- Seen in your groups: item id -> { n, last } over Groups' loot log. Decoding
-- every saved group's loot in a redraw took 16-18 ms on a big save, so the
-- index is read once in the background (a step per line, a small share of a
-- frame) and then kept up to date from what changed: only the open group's
-- log grows, and past Groups' cap it drops its oldest lines. A closed group
-- never changes; when one goes (deleted, cleaned up, past the group cap) the
-- index is read again in the background. Until it lands the pane says "..."
-- (reading); a read that failed says "?" and is tried again once the groups
-- data changes. Groups' loot lines are read as Groups.Loot decodes them
-- (fields 1 and 3 of the packed line).
-- One block: its locals stay out of the file's main chunk (Lua's 200 limit).
local GroupsSeen, SeenForget
do
local SEEN_SMALL = 100      -- a history this small is read in the redraw
local SEEN_INLINE = 40      -- new lines read in one redraw, all groups together; more: the background
local SEEN_SLICE = 1        -- ms of the background read per frame (Data's slice is 2: margin under the 4 ms rule)
local SEEN_JOB = "memo:lootui:groupsSeen"
local seenState, seenGen = nil, 0
local seenStarted, seenEnded, seenFailedAt = 0, 0, nil
local seenLanded, seenAsked     -- { gen, st } of the last read that ended; the gen last queued

-- A group's loot lines (nil: none). Anything else is data this cannot read:
-- an error, so the line says "?" rather than a count that leaves it out.
local function SeenList(s)
    local list = s.loot
    if list ~= nil and type(list) ~= "table" then error("groups: a loot log that is not a list", 0) end
    return list
end

-- (item id, time) of one packed loot line { t, who, link, count }.
local function SeenLine(raw)
    if type(raw) ~= "string" then return nil end
    local f = ns.Store.SplitList(raw, "|")
    local link = f[3] and ns.Store.UnpackValue(f[3])
    local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
    if not id then return nil end
    local t = f[1] and ns.Store.UnpackValue(f[1])
    return id, type(t) == "number" and t or nil
end

local function SeenCount(idx, id, t)
    local e = idx[id]
    if not e then e = { n = 0 } idx[id] = e end
    e.n = e.n + 1
    if t and (not e.last or t > e.last) then e.last = t end
end

-- The open group: its lines (raw, id, time) kept to follow drops at the front.
local function SeenOpen(st, s)
    local rec = { open = true, n = 0, raw = {}, ids = {}, ts = {}, cn = {}, cl = {} }
    st.recs[s], st.opens[rec] = rec, true
    return rec
end

local function SeenAppend(st, rec, raw)
    local id, t = SeenLine(raw)
    local n = rec.n + 1
    rec.n, rec.raw[n], rec.ids[n], rec.ts[n] = n, raw, id or false, t or false
    if not id then return end
    SeenCount(st.idx, id, t)
    rec.cn[id] = (rec.cn[id] or 0) + 1
    if t and (not rec.cl[id] or t > rec.cl[id]) then rec.cl[id] = t end
end

-- A closed group: only what tells that it changed.
local function SeenClosed(st, s, list, n)
    st.recs[s] = { loot = list, n = n, first = list and list[1], last = list and list[n] }
end

local function SeenCloseLast(st, id, t)
    if t and (not st.closedL[id] or t > st.closedL[id]) then st.closedL[id] = t end
end

-- The read (Data.Step per line; the job's own budget keeps each slice small).
-- The open group's lines are taken as they are when it gets there: they may
-- change while this walks.
local function SeenBuild()
    seenStarted = seenStarted + 1
    local mine = seenStarted
    local G = ns.Groups
    local st = { idx = {}, recs = {}, opens = {}, closedL = {}, v = Data.Version("groups") }
    local cur = G.Current and G.Current()
    local sessions = G.Sessions() or {}
    for _, s in ipairs(sessions) do
        local list = SeenList(s)
        local n = list and #list or 0
        if s == cur then
            local copy = {}
            for i = 1, n do copy[i] = list[i] end
            local rec = SeenOpen(st, s)
            for i = 1, n do
                SeenAppend(st, rec, copy[i])
                Data.Step()
            end
        else
            for i = 1, n do
                local id, t = SeenLine(list[i])
                if id then
                    SeenCount(st.idx, id, t)
                    SeenCloseLast(st, id, t)
                end
                Data.Step()
            end
            SeenClosed(st, s, list, n)
        end
        Data.Step()
    end
    seenEnded = mine
    return st
end

-- How many of the open group's old lines (raw[1..old]) left at the front:
-- the rest still in place at the start of list. d = old (all gone) always fits.
local function SeenDropped(raw, old, list, n)
    for d = 0, old do
        local keep = old - d
        if keep == 0 then return d end
        if keep <= n and list[1] == raw[d + 1] and list[keep] == raw[old] then
            local same = true
            for i = 2, keep - 1 do
                if list[i] ~= raw[d + i] then same = false break end
            end
            if same then return d end
        end
    end
    return old
end

-- The open group's log now: lines gone at the front and new ones at the end.
-- False when more is new than `left` (what this redraw may still read);
-- else true and how many were read.
local function SeenAdvance(st, rec, list, n, left)
    local old = rec.n
    local d = SeenDropped(rec.raw, old, list, n)
    local keep = old - d
    if n - keep > left then return false end
    if d == 0 and n == keep then return true, 0 end
    local idx, recLast, idxLast = st.idx, nil, nil
    for i = 1, d do
        local id, t = rec.ids[i], rec.ts[i]
        if id then
            local c = rec.cn[id] - 1
            if c == 0 then rec.cn[id], rec.cl[id] = nil, nil
            else
                rec.cn[id] = c
                if t and t == rec.cl[id] then recLast = recLast or {} recLast[id] = true end
            end
            local e = idx[id]
            e.n = e.n - 1
            if e.n == 0 then idx[id] = nil
            elseif t and t == e.last then idxLast = idxLast or {} idxLast[id] = true end
        end
    end
    if d > 0 then
        local raw, ids, ts = {}, {}, {}
        for i = d + 1, old do raw[i - d], ids[i - d], ts[i - d] = rec.raw[i], rec.ids[i], rec.ts[i] end
        rec.raw, rec.ids, rec.ts, rec.n = raw, ids, ts, keep
    end
    for i = keep + 1, n do SeenAppend(st, rec, list[i]) end
    local added = n - keep
    if recLast then
        for id in pairs(recLast) do if rec.cn[id] then rec.cl[id] = nil end end
        for i = 1, rec.n do
            local id, t = rec.ids[i], rec.ts[i]
            if id and recLast[id] and t and (not rec.cl[id] or t > rec.cl[id]) then rec.cl[id] = t end
        end
    end
    if idxLast then
        for id in pairs(idxLast) do
            local e = idx[id]
            if e then
                local last = st.closedL[id]
                for r in pairs(st.opens) do
                    local t = r.cl[id]
                    if t and (not last or t > last) then last = t end
                end
                e.last = last
            end
        end
    end
    return true, added
end

-- Brings the index up to the groups store; false: read it all again.
local function SeenSync(st)
    local G = ns.Groups
    local cur = G.Current and G.Current()
    local seen = {}
    -- New lines read here, over every group: many new groups at once go to the background.
    local left = SEEN_INLINE
    for _, s in ipairs(G.Sessions() or {}) do
        local list = SeenList(s)
        local n = list and #list or 0
        local rec = st.recs[s]
        if not rec then
            if n > left then return false end
            rec = SeenOpen(st, s)
        end
        seen[s] = true
        if rec.open then
            local ok, added = SeenAdvance(st, rec, list or {}, n, left)
            if not ok then return false end
            left = left - added
            if s ~= cur then
                -- Closed now: it never changes again.
                for id, t in pairs(rec.cl) do SeenCloseLast(st, id, t) end
                st.opens[rec] = nil
                SeenClosed(st, s, list, n)
            end
        elseif rec.loot ~= list or rec.n ~= n or (n > 0 and (list[1] ~= rec.first or list[n] ~= rec.last)) then
            return false
        end
    end
    for s, rec in pairs(st.recs) do
        if not seen[s] then
            if rec.open then
                -- The open group went (deleted, or too short to keep): its lines leave.
                if not SeenAdvance(st, rec, {}, 0, 0) then return false end
                st.opens[rec] = nil
            elseif rec.n > 0 then
                return false
            end
            st.recs[s] = nil
        end
    end
    st.v = Data.Version("groups")
    return true
end

-- The background read for this generation: the index once it landed, else
-- nil (queued now if it is not already). Without a clock (no frames to
-- spread it over) it is read at once. The open windows redraw on the frame
-- after it lands, never in the frame of its last slice.
local function SeenLater()
    if seenLanded and seenLanded.gen == seenGen then return seenLanded.st end
    if not Data.Clock() then
        local st = SeenBuild()
        seenLanded = { gen = seenGen, st = st }
        return st
    end
    if seenAsked ~= seenGen or not Data.JobState(SEEN_JOB) then
        seenAsked = seenGen
        local gen = seenGen
        Data.Background(SEEN_JOB, function()
            local st = SeenBuild()
            seenLanded = { gen = gen, st = st }
        end, nil, { budget = SEEN_SLICE, done = function()
            UI.NextFrame(function() if UI.IsShown() then UI.Refresh() end end)
        end })
    end
    return nil
end

-- After an error reading it: nothing kept is used again.
function SeenForget() seenState, seenGen, seenLanded = nil, seenGen + 1, nil end

-- The index; or nil and "reading" while the background reads it, nil and
-- "failed" when that read stopped on an error (asked again once the groups
-- data changes, not on every redraw).
function GroupsSeen()
    local G = ns.Groups
    if not (G and G.Sessions) then return {} end
    local st = seenState
    if st and st.v ~= Data.Version("groups") then
        -- Half brought up to date if this errors: never used again.
        seenState = nil
        if SeenSync(st) then seenState = st else st, seenGen = nil, seenGen + 1 end
    end
    if st then return st.idx end
    if seenStarted ~= seenEnded and not Data.JobState(SEEN_JOB) then
        local v = Data.Version("groups")
        seenFailedAt = seenFailedAt or v
        if seenFailedAt == v then return nil, "failed" end
        seenFailedAt, seenEnded, seenGen = nil, seenStarted, seenGen + 1
    end
    local total = 0
    for _, s in ipairs(G.Sessions() or {}) do
        local list = SeenList(s)
        total = total + (list and #list or 0)
    end
    if total <= SEEN_SMALL then
        st = SeenBuild()
    else
        st = SeenLater()
        if not st then return nil, "reading" end
        -- Built a while ago: brought up to now (or read again).
        if st.v ~= Data.Version("groups") and not SeenSync(st) then
            seenGen = seenGen + 1
            SeenLater()
            return nil, "reading"
        end
    end
    seenState = st
    return st.idx
end
end
UI.GroupsSeen = GroupsSeen

-- The groups index for one redraw: the index, or nil and "reading" / "failed".
-- A read that errors here logs it and drops what was kept: "?", never the
-- count from before.
local function SeenIndex()
    local ok, index, why = pcall(GroupsSeen)
    if not ok then
        ns.SafeCall(error, "groups seen: " .. tostring(index), 0)
        SeenForget()
        return nil, "failed"
    end
    return index, why
end

function UI.OtherPages(id)
    local lines = {}
    local index, why = SeenIndex()
    local seen = index and index[id]
    if not index then
        lines[#lines + 1] = "Seen in your groups: " .. (why == "failed" and (Unknown("?") .. Muted("  (could not read your group history)"))
            or (Style.ToneHex("t3") .. "\226\128\166  reading|r"))
    elseif seen then
        lines[#lines + 1] = "Seen in your groups: " .. White(Plural(seen.n, "time"))
            .. (seen.last and Muted("  (last " .. date("%b %d", seen.last) .. ")") or "")
    end
    local M = ns.Market
    local Money = ns.Professions and ns.Professions.Money
    if M and M.Stats and Money then
        local ok, st = pcall(M.Stats, id)
        if ok and type(st) == "table" and type(st.usual) == "number" and st.usual > 0 then
            lines[#lines + 1] = "Worth ~" .. Money(math.floor(st.usual + 0.5)) .. Muted("  usual Auction House price you saw")
        end
    end
    local Track = ns.CraftTrack
    if M and M.MadeBy and Track and Track.CanCraft and ns.Gear and ns.Gear.CharKey then
        local ok, recipes = pcall(M.MadeBy, id)
        if ok and type(recipes) == "table" and #recipes > 0 then
            local can
            for _, r in ipairs(recipes) do
                local ok2, yes = pcall(Track.CanCraft, r, ns.Gear.CharKey())
                if ok2 and yes then can = r break end
            end
            local r = can or recipes[1]
            local what = tostring(r.prof or "?") .. (r.skill and (" " .. r.skill) or "")
            lines[#lines + 1] = can and ("You can make it" .. Muted("  (" .. what .. ")")) or Muted("Made with " .. what .. ": not by this character yet")
        end
    end
    return lines
end
UI.SourceRows = SourceRows

local BuildPane
do
    -- A source row of the pane: 32 high, the kind as a tag in a 52 wide column, the name
    -- over the place, the chance at the right (or the unknown tag). A click opens it.
    local SOURCE_TONE = { Boss = "bad", Trash = "bad", Rare = "bad", Mob = "bad", Drop = "bad", Quest = "compare", Crafted = "accent",
        World = "plain", Vendor = "plain", Shared = "plain" }
    local function MakeSourceRow(p)
        local b = CreateFrame("Button", nil, p)
        b.hl = Style.Texture(b, "HIGHLIGHT", COLORS.hover)
        b.hl:SetAllPoints()
        b.tag = Style.Tag(b)
        b.tag:SetPoint("LEFT", 8, 0)
        b.name = Style.Text(b, "body")
        b.name:SetTextColor(COLORS.t1[1], COLORS.t1[2], COLORS.t1[3])
        b.name:SetPoint("TOPLEFT", 8 + 52, -3)
        b.place = Style.Text(b, "meta")
        b.place:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -2)
        b.chance = Style.Text(b, "body", "RIGHT")
        b.chance:SetPoint("RIGHT", -8, 0)
        b.unknown = Style.Tag(b)
        b.unknown:SetPoint("RIGHT", -8, 0)
        b.name:SetPoint("RIGHT", b.chance, "LEFT", -6, 0)
        b.place:SetPoint("RIGHT", b.chance, "LEFT", -6, 0)
        b:SetScript("OnClick", function(self) if self.row and self.row.open then self.row.open() end end)
        b:SetScript("OnEnter", function(self) if self.row and self.row.tooltip then self.row.tooltip(self) end end)
        b:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
        b.opens = "that boss's instance, or the instance's quests"
        return b
    end

    local function FillSourceRow(b, row)
        b.row = row
        if row.label then
            b.tag:Set(row.label, SOURCE_TONE[row.label] or "plain", false)
            b.tag:Show()
        else
            b.tag:Hide()
        end
        b.name:SetText(row.name or row.text or "")
        b.place:SetText(row.place or "")
        local c = row.chance
        if c == ns.UNKNOWN or c == nil and row.chanceUnknown then
            b.chance:SetText("") b.unknown:Set("?", "unknown", false) b.unknown:Show()
        else
            b.unknown:Hide()
            b.chance:SetText(type(c) == "string" and c or (row.cols and row.cols[1]) or "")
            -- The chance is never cut: its column is as wide as its text (34 at least).
            b.chance:SetWidth(math.max(34, math.ceil((b.chance:GetStringWidth() or 30) + 2)))
        end
    end

    local PAIR_H = 17
    local function MakePair(p)
        local f = CreateFrame("Frame", nil, p)
        f:SetHeight(PAIR_H)
        f.label = Style.Text(f, "body")
        f.label:SetTextColor(COLORS.t3[1], COLORS.t3[2], COLORS.t3[3])
        f.label:SetPoint("LEFT", 0, 0)
        f.value = Style.Text(f, "body", "RIGHT")
        f.value:SetTextColor(COLORS.t1[1], COLORS.t1[2], COLORS.t1[3])
        -- The value takes the room from the label's end (+8) to the pane's edge and is cut inside it.
        f.value:SetPoint("RIGHT", 0, 0)
        f.value:SetPoint("LEFT", f.label, "RIGHT", 8, 0)
        if f.value.SetWordWrap then f.value:SetWordWrap(false) end
        if f.value.SetMaxLines then f.value:SetMaxLines(1) end
        if f.label.SetWordWrap then f.label:SetWordWrap(false) end
        f.tag = Style.Tag(f)
        f.tag:SetPoint("RIGHT", 0, 0)
        f.tag:Hide()
        return f
    end

    function BuildPane(parent)
        local p = Style.Panel(parent)
        p.head = CreateFrame("Button", nil, p)
        p.head:SetPoint("TOPLEFT", 0, 0)
        p.head:SetPoint("TOPRIGHT", 0, 0)
        p.head:SetHeight(32)
        p.head:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        p.iconEdge = Style.Texture(p.head, "ARTWORK", COLORS.lineStrong)
        p.iconEdge:SetSize(26, 26)
        p.iconEdge:SetPoint("LEFT", 8, 0)
        p.iconFill = Style.Texture(p.head, "ARTWORK", COLORS.raise)
        p.iconFill:SetDrawLayer("ARTWORK", 1)
        p.iconFill:SetPoint("TOPLEFT", p.iconEdge, "TOPLEFT", 1, -1)
        p.iconFill:SetPoint("BOTTOMRIGHT", p.iconEdge, "BOTTOMRIGHT", -1, 1)
        p.icon = p.head:CreateTexture(nil, "ARTWORK")
        p.icon:SetDrawLayer("ARTWORK", 2)
        p.icon:SetPoint("TOPLEFT", p.iconEdge, "TOPLEFT", 1, -1)
        p.icon:SetPoint("BOTTOMRIGHT", p.iconEdge, "BOTTOMRIGHT", -1, 1)
        p.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        p.worn = Style.Texture(p.head, "OVERLAY", COLORS.good)
        p.worn:SetSize(1, 1)
        p.worn:Hide()
        p.close = Style.IconButton(p.head, "close", function() UI.CloseItem() end, "Closes the item.", { small = true })
        p.close:SetPoint("RIGHT", -6, 0)
        p.close.opens = "closes the item pane"
        p.name = Style.Text(p.head, "cardTitle")
        p.name:SetPoint("LEFT", p.iconEdge, "RIGHT", 8, 0)
        p.name:SetPoint("RIGHT", p.close, "LEFT", -6, 0)
        p.rule = Style.HLine(p, COLORS.line)
        p.rule:SetPoint("TOPLEFT", 1, -32)
        p.rule:SetPoint("TOPRIGHT", -1, -32)
        p.head:SetScript("OnClick", function(self, button)
            if not state.item then return end
            if button == "RightButton" then ItemMenu(self, state.item) end
        end)
        p.head:SetScript("OnEnter", function(self) if state.item then ItemTip(self, state.item) end end)
        p.head:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
        p.type = Style.Text(p, "meta")
        p.type:SetPoint("TOPLEFT", 8, -(32 + 6))
        p.type:SetPoint("RIGHT", -8, 0)
        p.wish = Style.Button(p, "Add to wishlist", 118, function()
            if state.item then ToggleWish(state.item) UI.Refresh() end
        end, ns.NAME .. " tells you once when it drops. It never rolls or loots.", { small = true })
        p.wish:SetPoint("TOPLEFT", 8, -(32 + 6 + 14 + 6))
        p.wish.opens = "toggles the wishlist"
        p.tryon = Style.Button(p, "Try on", 70, function()
            if state.preview and state.preview == state.item then state.preview = nil UI.Refresh() return end
            UI.TryOn(state.item)
        end, "Your character wearing this item, here in the pane. Never in combat; nothing is equipped.", { small = true })
        -- 250 wide holds two of the three: the wishlist button on its own row, Try on and Simulate under it.
        p.tryon:SetPoint("TOPLEFT", p.wish, "BOTTOMLEFT", 0, -6)
        p.tryon.opens = "your character wearing it, in the pane (off in combat)"
        -- Simulate this item (Release B): one computation (paused in combat, never started in it).
        p.sim = Style.Button(p, "Simulate", 64, function()
            local lt = L()
            if state.item and lt and lt.SimulateItem then lt.SimulateItem(state.item) end
            UI.Refresh()
        end, { "Simulate this item", "Works out this item's gain for you in the background. Computation only: nothing is equipped." },
            { small = true })
        p.sim:SetPoint("LEFT", p.tryon, "RIGHT", 6, 0)
        p.sim.opens = "one gain run for this item (computation only)"
        local function Section(text)
            local t = Style.Text(p, "label")
            t:SetText(text)
            -- The rule runs from the label to the pane's edge on the label's line: one anchor
            -- (two points on different lines would put it between them), its width set at fill.
            local rule = Style.HLine(p, COLORS.line)
            rule:SetPoint("LEFT", t, "RIGHT", 8, 0)
            t.rule = rule
            return t
        end
        p.sectionRules = function()
            local w = p:GetWidth() or 250
            for _, t in ipairs({ p.fromTitle, p.forTitle, p.seenTitle }) do
                t.rule:SetWidth(math.max(0, math.floor(w - 16 - (t:GetStringWidth() or 100) - 8)))
            end
        end
        p.fromTitle = Section("WHERE IT COMES FROM")
        p.fromTitle:SetPoint("TOPLEFT", 8, -(32 + 6 + 14 + 6 + 18 + 6 + 18 + 10))
        p.sourcesHolder = CreateFrame("Frame", nil, p)
        p.sourcesHolder:SetPoint("TOPLEFT", p.fromTitle, "BOTTOMLEFT", -8, -4)
        p.sourcesHolder:SetPoint("RIGHT", p, "RIGHT", 0, 0)
        p.sources = Scroller(p.sourcesHolder)
        -- Try on: TALOD's own preview of your character wearing the item, in place of the source list.
        p.model = CreateFrame("DressUpModel", nil, p)
        p.model:SetPoint("TOPLEFT", p.sourcesHolder, "TOPLEFT", 4, 0)
        p.model:SetPoint("BOTTOMRIGHT", p.sourcesHolder, "BOTTOMRIGHT", -4, 0)
        p.model:Hide()
        -- The bottom: Search AH (send) at the left, Mark on map at the right, a line on why Search AH is off.
        p.why = Style.Text(p, "meta")
        p.why:SetTextColor(COLORS.t4[1], COLORS.t4[2], COLORS.t4[3])
        p.why:SetPoint("BOTTOMLEFT", 8, 8)
        p.why:SetPoint("RIGHT", -8, 0)
        p.ah = Style.Button(p, "Search AH", 96, function() UI.SearchAH(state.item) end,
            "One search for this item in the Auction House window, per click.", { kind = "send", small = true })
        p.ah:SetPoint("BOTTOMLEFT", 8, 8 + 14)
        p.ah.opens = "one Auction House search (the AH open)"
        p.mark = Style.Button(p, "Mark on map", 92, function()
            if not p.mark:SamePress() then return end
            local src = p.markSource
            local inst = src and src.instance and Call("Instance", src.instance)
            if inst and inst.entrance then Mark(inst.entrance.zone, inst.entrance.x, inst.entrance.y, inst.name .. " entrance") end
        end, "Sets one map marker on the entrance of the place it drops in.", { small = true })
        GuardPress(p.mark, function() return state.item end)
        p.mark:SetPoint("BOTTOMRIGHT", -8, 8 + 14)
        p.mark.opens = "one waypoint on the place it drops in (out of combat)"
        p.foot = Style.Text(p, "meta")
        if p.foot.SetWordWrap then p.foot:SetWordWrap(true) end
        p.foot:SetTextColor(COLORS.t4[1], COLORS.t4[2], COLORS.t4[3])
        p.foot:SetPoint("BOTTOMLEFT", p.ah, "TOPLEFT", 0, 8)
        p.foot:SetPoint("RIGHT", -8, 0)
        p.foot:SetHeight(26)
        p.seenTitle = Section("SEEN AND WORTH")
        p.forTitle = Section("FOR YOU")
        p.pairs = {}
        p.sourcesHolder:SetHeight(40)
        -- What tests and the trace read: every pair as "Label: value", one a line.
        p.lines = {}
        p.facts = { GetText = function() return table.concat(p.lines, "\n") end }

        local function Pairs(list, below)
            local y = 0
            for _, pr in ipairs(list) do
                local f = p.pairs[pr.i]
                if not f then f = MakePair(p) p.pairs[pr.i] = f end
                f:ClearAllPoints()
                f:SetPoint("TOPLEFT", below, "BOTTOMLEFT", 0, -(4 + y))
                f:SetPoint("RIGHT", p, "RIGHT", -8, 0)
                f.label:SetText(pr[1])
                if type(pr[2]) == "table" then
                    f.value:SetText("") f.tag:Set(pr[2][1], pr[2][2], false) f.tag:Show()
                    p.lines[#p.lines + 1] = pr[1] .. ": " .. (pr[2][2] == "unknown" and ((pr[2][1] == "?" or pr[2][1] == "") and "?" or ("? " .. pr[2][1])) or pr[2][1])
                        .. (pr[3] and ("  " .. pr[3]) or "")
                else
                    f.tag:Hide() f.value:SetText(pr[2] or "")
                    p.lines[#p.lines + 1] = pr[1] .. ": " .. tostring(pr[2] or "") .. (pr[3] and ("  " .. pr[3]) or "")
                end
                f:Show()
                y = y + PAIR_H
            end
            return y
        end

        function p:Fill(id)
            local info = ItemShown(id)
            Want(id, info.it)
            self.lines = {}
            p.lines = self.lines
            Style.PaintItemIcon(self, { icon = info.icon, quality = QualityRGB(info.quality), loading = not info.plain and not info.failed })
            self.name:SetText(info.plain and info.name or info.failed and (Unknown("?") .. Muted("  item " .. id)) or (Style.ToneHex("t3") .. "Loading\226\128\166|r"))
            local parts = {}
            if info.sub and info.sub ~= "" then parts[#parts + 1] = info.sub end
            if info.reqLevel then parts[#parts + 1] = "level " .. info.reqLevel end
            local it = info.it
            if type(it) == "table" and it.bind then parts[#parts + 1] = tostring(it.bind) end
            self.type:SetText(#parts > 0 and table.concat(parts, " \194\183 ") or Style.TagText("?", "unknown"))
            local wished = Wished(id)
            self.wish:SetLabel(wished and ("On my wishlist " .. Style.Arrow("check")) or "Add to wishlist")
            self.wish:SetOn(wished)
            self.wish:SetEnabled(L() and L().SetWish ~= nil, "the wishlist needs a game restart (new files)")
            local combat = InCombat()
            self.tryon:SetEnabled(not combat, "not in combat")
            local preview = state.preview == id and not combat
            if not preview and state.preview then state.preview = nil end
            self.tryon:SetLabel(preview and "Sources" or "Try on")
            self.model:SetShown(preview)
            self.sourcesHolder:SetShown(not preview)
            if preview then
                pcall(self.model.SetUnit, self.model, "player")
                pcall(self.model.TryOn, self.model, info.link or ("item:" .. id))
            end
            local simWhy = (not ns.Sim and "the simulator needs a game restart (new files)") or (combat and "not in combat")
                or (not (L() and L().GainSlots and L().GainSlots(id)) and "not gear") or nil
            self.sim:SetShown(ns.Sim ~= nil)
            self.sim:SetEnabled(simWhy == nil, simWhy)
            -- Where it comes from.
            local s = self.sources
            s:Begin()
            self.markSource = nil
            for _, row in ipairs(SourceRows(id)) do
                if row.label then
                    -- Drawn near the view only: a world drop has dozens of sources (49 rows were most of
                    -- that item's click).
                    s:Lazy("source", MakeSourceRow, FillSourceRow, row, 32)
                    if not self.markSource and row.src and row.src.instance then self.markSource = row.src end
                else
                    Note(s, row.text, 8)
                end
            end
            s:End()
            -- For you.
            local notFor = Call("Usable", id) == false   -- read once: it reads the item's tooltip
            local g = GainSpec(id, notFor, info.reqLevel)
            local gt = Style.GainText(g)
            local forYou = {}
            local n = 0
            local function Add(list, label, value, extra) n = n + 1 list[#list + 1] = { label, value, extra, i = n } end
            -- With a goal other than Damage, or a second goal beside it, the rows name their goals (D-2024).
            local G = ns.LootGoals
            local g2 = UI.Gain2Spec(id, notFor, info.reqLevel)
            local main = G and G.Main()
            local gainLabel = (G and (g2 or main ~= "damage")) and ("For " .. G.Short(main)) or "Gain"
            if gt.text then Add(forYou, gainLabel, gt.text .. (gt.err and (Style.ToneHex("t3") .. gt.err .. "|r") or ""), gt.tag and gt.tag[1] or nil)
            else Add(forYou, gainLabel, gt.tag) end
            if g2 then
                local t2 = Style.GainText(g2.gain)
                local label2 = g2.label .. " (also shown)"
                if t2.text then Add(forYou, label2, t2.text .. (t2.err and (Style.ToneHex("t3") .. t2.err .. "|r") or ""), t2.tag and t2.tag[1] or nil)
                else Add(forYou, label2, t2.tag) end
            end
            local slots = L() and L().GainSlots and L().GainSlots(id)
            if slots and slots[1] and GetInventoryItemLink then
                local link, hidden = S.Call(GetInventoryItemLink, "player", slots[1])
                -- A link read without its name (a cold item cache) is named by the game (ns.LinkItemName); nil while unknown.
                local name = not hidden and type(link) == "string" and ns.LinkItemName(link)
                -- "nothing" only for an empty slot: a hidden or unreadable link is the unknown tag.
                if name then Add(forYou, "You wear", (link:match("|c%x+") or "") .. name .. "|r")
                elseif hidden or link ~= nil then Add(forYou, "You wear", { "?", "unknown" }, "the game does not say")
                else Add(forYou, "You wear", Style.ToneHex("t3") .. "nothing|r") end
            end
            if g.mark then Add(forYou, "Effect", Style.ToneHex("unknown") .. ((L().GainWhy(L().Gain(id))) or "effect not counted") .. "|r") end
            -- The condition every gain is rated under (GainSpec's), said here and in the hover only.
            if UI.gainSaid then Add(forYou, "Target", { UI.gainSaid, "plain" }) end
            local lvl = PlayerLevel()
            if info.reqLevel and lvl and info.reqLevel > lvl then Add(forYou, "Usable", "from level " .. info.reqLevel) end
            if Call("Usable", id) == false then Add(forYou, "Usable", { "not for you", "plain" }) end
            -- Opened from Gear's ledger: predicted against measured.
            if state.ledger == id then
                for _, l in ipairs(UI.LedgerLines(id) or {}) do Add(forYou, "Ledger", l) end
            end
            -- Seen and worth.
            local seenList = {}
            Add(seenList, "You saw it drop", UI.SeenCountText(Call("Seen", id)))
            -- While the groups index is read: "..." and "reading" (the roll note's loading state); the
            -- unknown tag only when it cannot answer at all.
            local gIndex, gWhy = SeenIndex()
            local gs = gIndex and gIndex[id]
            if not gIndex and gWhy ~= "failed" then Add(seenList, "In your groups", Style.ToneHex("t3") .. "\226\128\166  reading|r")
            elseif not gIndex then Add(seenList, "In your groups", { "?", "unknown" }, "could not read your group history")
            else Add(seenList, "In your groups", gs and Plural(gs.n, "time") or Style.ToneHex("t3") .. "not seen|r") end
            local worth
            for _, l in ipairs(UI.OtherPages(id)) do if l:find("^Worth") then worth = l:gsub("^Worth ", "") end end
            if worth then Add(seenList, "Auction House", worth)
            elseif type(it) == "table" and it.bind == "binds when picked up" then Add(seenList, "Auction House", Style.ToneHex("t3") .. "binds when picked up|r")
            else Add(seenList, "Auction House", { "no price", "unknown" }) end
            -- Place the blocks from the bottom up: buttons, footnote, seen and worth, for you.
            local why = AHWhy()
            self.ah:SetEnabled(why == nil, why)
            self.why:SetText(why and ("Search AH: " .. why .. ".") or "")
            local mwhy = not self.markSource and "no place it drops in is known" or (InCombat() and "not in combat") or nil
            self.mark:SetEnabled(mwhy == nil, mwhy)
            self.foot:SetText("Chances are the Classic database's. What you saw is counted from your own loot windows.")
            -- Sections stack from the top, 10 apart: the sources as tall as they are (scrolling only
            -- when the pane cannot hold them), For you, Seen and worth; the footnote and buttons at the bottom.
            local seenH = #seenList * PAIR_H + 4
            local forH = #forYou * PAIR_H + 4
            for _, f in ipairs(self.pairs) do f:Hide() end
            local top = 32 + 6 + 14 + 6 + 18 + 6 + 18 + 10 + 14 + 4
            local bottom = 8 + 14 + 22 + 8 + 26 + 10
            local room = (self:GetHeight() or 520) - top - bottom - (10 + 14 + forH) - (10 + 14 + seenH)
            local srcH = preview and math.max(120, room) or math.max(32, math.min(s.y or 0, room))
            self.sourcesHolder:SetHeight(srcH)
            s:End()
            self.forTitle:ClearAllPoints()
            self.forTitle:SetPoint("TOPLEFT", self.sourcesHolder, "BOTTOMLEFT", 8, -10)
            self.seenTitle:ClearAllPoints()
            self.seenTitle:SetPoint("TOPLEFT", self.forTitle, "BOTTOMLEFT", 0, -(forH + 10))
            self.sectionRules()
            Pairs(forYou, self.forTitle)
            Pairs(seenList, self.seenTitle)
            -- The other pages' read-only lines the pairs do not hold (you can make it, ...).
            for _, l in ipairs(UI.OtherPages(id)) do if not l:find("^Worth") and not l:find("^Seen in your groups") then self.lines[#self.lines + 1] = l end end
        end
        return p
    end
end

-- Try on: the item detail shows your character wearing it (a model of the
-- pane's own: no game panel is opened). Cosmetic; refused in combat.
function UI.TryOn(id)
    id = ItemIdOf(id)
    if not id then return false end
    if InCombat() then
        ns.Print("Try on waits until combat ends.")
        return false, "combat"
    end
    state.item, state.preview = id, id
    UI.Open()
    return true
end

-- One Auction House search for the item per click, only while the AH is open.
function UI.SearchAH(id)
    id = ItemIdOf(id)
    local why = AHWhy()
    if not id or why then
        if why then ns.Print("Search AH: " .. why .. ".") end
        return false
    end
    local ok, msg = ns.AHHelper.Lookup(id, true)
    if msg then ns.Print(msg) end
    return ok
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local TABS = { { key = "foryou", label = "For you" }, { key = "journal", label = "Journal" }, { key = "world", label = "Open world" },
    { key = "wishlist", label = "Wishlist" } }
local VIEWS = {
    foryou = { { key = "overview", label = "Overview" }, { key = "upgrades", label = "All upgrades" } },
    journal = { { key = "dungeon", label = "Dungeons" }, { key = "raid", label = "Raids" } },
}

local TAB_WORD = { foryou = "foryou", ["for"] = "foryou", journal = "journal", dungeons = "journal", raids = "journal",
    world = "world", openworld = "world", rares = "world", wishlist = "wishlist", wish = "wishlist" }
local VIEW_WORD = { overview = "overview", allupgrades = "upgrades", upgrades = "upgrades", dungeons = "dungeon", dungeon = "dungeon",
    raids = "raid", raid = "raid" }

-- Tabs another file adds (LootBis.lua: Best in Slot), before Build:
-- def = { key, label, before = tab key, views = { { key, label } },
--   build(parent) -> view (Refresh, Footer), show(view, arg) (the tab's own
--   state), selected() -> view key, onView(key), words = { typed words },
--   viewWords = { [normalized word] = view }, hint = { title, text } }.
local EXTRA, EXTRA_VIEW = {}, {}
function UI.AddTab(def)
    if type(def) ~= "table" or not def.key or EXTRA[def.key] then return false end
    EXTRA[def.key] = def
    local at = #TABS
    for i, t in ipairs(TABS) do if t.key == def.before then at = i - 1 break end end
    table.insert(TABS, at + 1, { key = def.key, label = def.label })
    if def.views then VIEWS[def.key] = def.views end
    TAB_OF[def.key] = def.key
    for _, w in ipairs(def.words or {}) do TAB_WORD[w] = def.key end
    for w in pairs(def.viewWords or {}) do EXTRA_VIEW[w] = def.key end
    if def.hint then HINTS[def.key] = def.hint end
    return true
end
function UI.ExtraTab(key) return EXTRA[key] end

local function TabShown(key)
    local lt = L()
    if lt and lt.TabShown then return lt.TabShown(key) ~= false end
    return true
end

local function CurrentTab()
    if state.view == "results" then return TAB_OF[state.back or "overview"] or "foryou" end
    return TAB_OF[state.view] or "foryou"
end

-- The tab bar: the tabs lootTabs keeps, plus the one open now (a link opens a hidden tab for that visit).
local function LayoutTabs()
    local cur = CurrentTab()
    local defs, sig = {}, {}
    for _, t in ipairs(TABS) do
        if TabShown(t.key) or t.key == cur then
            defs[#defs + 1] = t
            sig[#sig + 1] = t.key
        end
    end
    sig = table.concat(sig, ",")
    if sig ~= frame.tabSig then
        if frame.tabs then for _, b in ipairs(frame.tabs) do b:Hide() end end
        frame.tabs = Style.Tabs(frame.tabHolder, defs, function(key) UI.ShowPage(key) end)
        frame.tabSig = sig
    end
    -- Search results light no tab (they sit over the tab they came from).
    frame.tabs:Select(state.view ~= "results" and cur or nil)
    local n = Call("WishCount") or #List("Wishes")
    frame.tabs:SetTag("wishlist", n > 0 and tostring(n) or nil, "plain")
end
UI.TabKeys = function() return frame and frame.tabSig or "" end

-- The title bar's tool options (spec 1, 15a #11): "Only what I can use", the faction
-- dropdown and the character picker, once for every tab, saved per character.
local function FactionLabel()
    local why = Call("BothSidesWhy")
    if why then return "Both factions" end
    local side = Call("MySide")
    return side == "A" and "Alliance" or (side == "H" and "Horde" or "Both factions")
end

local function BuildTools()
    frame.usableBtn = Style.Button(frame, "Only what I can use", 122, function()
        PageOpt("usable", not UI.UsableOnly())
        UI.Refresh()
    end, { "Only what I can use", "Hides armor and weapons your character cannot use (from the proficiencies the game says you know). "
        .. "Items the game says nothing about stay. Every tab; saved per character." }, { small = true })
    frame.usableBtn.opens = "toggles Only what I can use (every tab)"
    frame.faction = Style.Button(frame, "", 96, nil, { "Faction", "Your faction's loot, or both factions' (each has its own chance). "
        .. "Both for a Horde paladin or an Alliance shaman, and while the game does not say your faction." }, { small = true })
    Dropdown(frame.faction, function()
        local mine = Call("MySide")
        local name = mine == "A" and "Alliance" or (mine == "H" and "Horde" or nil)
        local items = {}
        if name then items[#items + 1] = { label = name, selected = not PageOpt("sides"), pick = function() PageOpt("sides", false) UI.Refresh() end } end
        items[#items + 1] = { label = "Both factions", selected = PageOpt("sides") and true or false, pick = function() PageOpt("sides", true) UI.Refresh() end }
        return items
    end)
    frame.faction.opens = "the faction dropdown"
    -- The character picker: the Loot page reads the character you play; the others are listed, not opened.
    frame.who = Style.Button(frame, "", 110, nil, { "Character", "The Loot page shows the character you are playing." }, { small = true })
    Dropdown(frame.who, function()
        local name = UnitName and S.Call(UnitName, "player")
        return { { label = type(name) == "string" and name or "?", selected = true, pick = function() end } }
    end)
    frame.who.opens = "the character picker"
    -- The Goal picker (LootGoals.lua, a new file: none without it): what every gain is rated for.
    if ns.LootGoals then
        frame.goal = Style.Button(frame, "", 172, nil, { "Goal", "What every gain on the Loot page is rated for: Damage "
            .. "(the simulator), Survival (tank) or Leveling (mobs per hour). Automatic is Leveling below level 60, then "
            .. "follows your talents. Saved for this character." }, { small = true })
        local function Reopen(items) Style.OpenDropdown(frame.goal, items) end
        Dropdown(frame.goal, function()
            return ns.LootGoals.MenuItems(function() UI.Refresh() end,
                { muted = Style.ToneHex("t3"), unknown = Style.ToneHex("unknown"), brass = HEX.gold }, Reopen)
        end)
        frame.goal.opens = "the Goal menu"
    end
    -- With the Goal button the title bar is full: the search box gives up room first, and the
    -- usable switch shows its short name (its tooltip keeps the long one).
    if frame.goal then
        frame.usableBtn:SetLabel("Usable")
        frame.usableBtn:SetWidth(64)
        frame.usableShort = true
    end
    frame.header:Add(frame.who)
    if frame.goal then frame.header:Add(frame.goal) end
    frame.header:Add(frame.faction)
    frame.header:Add(frame.usableBtn)
end

-- Home's "talents changed" note opens the Goal menu (LootGoals.HOME_NOTE).
function UI.OpenGoalMenu()
    if frame and frame.goal and frame.goal:IsShown() then
        local f = frame.goal:GetScript("OnClick")
        if f then f(frame.goal, "LeftButton") end
    end
end

local function SyncTools()
    frame.usableBtn:SetOn(UI.UsableOnly())
    local why = Call("BothSidesWhy")
    frame.faction:SetLabel(FactionLabel() .. "  " .. Style.Arrow("down"))
    frame.faction:SetEnabled(why == nil or why == "picked", why == "class" and "your class takes both factions' loot"
        or (why == "unknown" and "the game does not say your faction") or nil)
    local name = UnitName and S.Call(UnitName, "player")
    frame.who:SetLabel((type(name) == "string" and name or "?") .. "  " .. Style.Arrow("down"))
    if frame.goal then
        -- Set only when it changed: a button's label is measured again on every set.
        local t = ns.LootGoals.ButtonText()
        if frame.goal.goalText ~= t then frame.goal.goalText = t frame.goal:SetLabel(t .. "  " .. Style.Arrow("down")) end
    end
end

local C_TOP, C_PAD = 72, 10
local BUILDERS, ViewOf
local HINT_H = 34

local function Build()
    frame = Style.Window(ns.FRAME .. "LootWindow", "Loot", nil, nil, { nav = "loot", settings = "loot", section = "Character" })
    -- The Loot search in the title bar.
    frame.search = Style.SearchBox(frame, function(text)
        if not state.settingText then OnSearchText(text) end
    end, ns.LootGoals and "Search items, bosses, places" or "Search items, bosses, quests, places")
    frame.search:SetWidth(226)
    RoleBox(frame.search)
    frame.search:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        UI.ShowAll(self:GetText())
    end)
    -- The search index is built in steps the first time the box gets focus
    -- (never at login): by the time a word is typed it is usually there.
    frame.search:HookScript("OnEditFocusGained", function() UI.WarmIndex() end)
    frame.search:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        UI.CloseQuick()
    end)
    BuildTools()
    if frame.goal then frame.search:SetWidth(176) end
    frame.header:Add(frame.search)

    frame.tabHolder = CreateFrame("Frame", nil, frame)
    frame.tabHolder:SetPoint("TOPLEFT", C_PAD, -(Style.M.titleBar + 4))
    frame.tabHolder:SetPoint("TOPRIGHT", -C_PAD, -(Style.M.titleBar + 4))
    frame.tabHolder:SetHeight(28)
    frame.viewSwitch = {}
    for tab, defs in pairs(VIEWS) do
        local sw = Style.Views(frame.tabHolder, defs, function(key)
            if EXTRA[tab] then EXTRA[tab].onView(key)
            elseif tab == "foryou" then UI.ShowPage("foryou", key == "upgrades" and "All upgrades" or "Overview")
            else UI.ShowPage("journal", key == "raid" and "Raids" or "Dungeons", { grid = true }) end
        end)
        sw:SetPoint("RIGHT", 0, 0)
        sw:Hide()
        frame.viewSwitch[tab] = sw
    end
    local line = Style.HLine(frame)
    line:SetPoint("TOPLEFT", frame.tabHolder, "BOTTOMLEFT", 0, 0)
    line:SetPoint("TOPRIGHT", frame.tabHolder, "BOTTOMRIGHT", 0, 0)

    -- C: the content frame every screen anchors to.
    frame.c = CreateFrame("Frame", nil, frame)
    frame.c:SetPoint("TOPLEFT", C_PAD, -C_TOP)
    frame.c:SetPoint("BOTTOMRIGHT", -C_PAD, C_PAD)
    -- The first-visit hint strip (one per tab): 34 high at the top of C; the rest moves down 42.
    frame.hint = Style.Notice(nil, nil, { flat = true, parent = frame.c, width = 560, tone = "plain" })
    frame.hint:SetPoint("TOPLEFT", frame.c, "TOPLEFT", 0, 0)
    frame.hint:SetPoint("RIGHT", frame.c, "RIGHT", 0, 0)
    frame.hint:Hide()
    -- The run strip (spec 13 / 15a #14): under the tab bar on For you while the first gains run.
    frame.run = UI.MakeRunStrip(frame.c)
    frame.run:SetPoint("TOPLEFT", frame.c, "TOPLEFT", 0, 0)
    frame.run:SetPoint("TOPRIGHT", frame.c, "TOPRIGHT", 0, 0)
    frame.run:Hide()

    frame.body = CreateFrame("Frame", nil, frame.c)
    frame.content = CreateFrame("Frame", nil, frame.body)
    -- Each view is built the first time it shows (a first open builds one screen, not eight).
    BUILDERS = { overview = BuildOverview, upgrades = BuildUpgrades, journal = BuildJournal, instance = BuildInstance,
        world = BuildWorld, wishlist = BuildWishlist, results = BuildResults }
    for key, def in pairs(EXTRA) do BUILDERS[key] = def.build end
    -- The item pane is built the first time an item opens.

    -- No page footer: each screen's one line lives in its cards or the hint strip.
    frame.footer = Style.Text(frame, "meta")
    frame.footer:Hide()
    frame:HookScript("OnShow", function()
        UI.Refresh()
    end)
    frame:HookScript("OnHide", function(self) self.everShown = nil UI.CloseQuick() end)
end

-- A view, built on first use.
ViewOf = function(key)
    local v = views[key]
    if v or not (BUILDERS and BUILDERS[key]) then return v end
    v = BUILDERS[key](frame.content)
    v:Hide()
    views[key] = v
    -- Built in this frame, by whatever asked: its first fill waits for the next one.
    UI.builtAt = { view = key, at = GetTime() }
    return v
end

-- The pane's width: 270, 250 inside an instance.
local function PaneWidth() return state.view == "instance" and PANE_W_INST or PANE_W end
UI.PaneWidth = PaneWidth

local function PlaceBody(top)
    frame.body:ClearAllPoints()
    frame.body:SetPoint("TOPLEFT", frame.c, "TOPLEFT", 0, -top)
    frame.body:SetPoint("BOTTOMRIGHT", frame.c, "BOTTOMRIGHT", 0, 0)
    frame.content:ClearAllPoints()
    frame.content:SetPoint("TOPLEFT")
    frame.content:SetPoint("BOTTOMLEFT")
    if frame.pane and frame.pane:IsShown() then
        frame.pane:ClearAllPoints()
        frame.pane:SetPoint("TOPRIGHT")
        frame.pane:SetPoint("BOTTOMRIGHT")
        frame.pane:SetWidth(PaneWidth())
        frame.content:SetPoint("RIGHT", frame.pane, "LEFT", -GAP, 0)
    else
        frame.content:SetPoint("RIGHT")
    end
end

local function RefreshHint(tab)
    local h = HintFor(tab)
    if not h then
        frame.hint:Hide()
        return 0
    end
    -- One flat line: the page's name in t1, the sentence in t3, cut with "..." when it does not fit.
    frame.hint:Set({ headline = Style.ToneHex("t1") .. h[1] .. "|r  " .. Style.ToneHex("t3") .. h[2] .. "|r", buttons = { { label = "Got it", width = 70, onClick = function()
        PageOpt("hint:" .. tab, true)
        UI.Refresh()
    end, tooltip = "Hides this note on this tab." } } })
    frame.hint:SetHeight(HINT_H)
    Roles(frame.hint.headline, "body")
    Roles(frame.hint.sub, "meta")
    local hl = frame.hint.headline
    if hl.SetWordWrap then hl:SetWordWrap(false) end
    if hl.SetMaxLines then hl:SetMaxLines(1) end
    hl:SetWidth(math.max(100, math.floor((frame.c:GetWidth() or 920) - 18 - 70 - 24)))
    frame.hint.sub:SetText("")
    frame.hint.sub:Hide()
    for _, b in ipairs(frame.hint.buttons or {}) do Roles(b.text, "body") end
    frame.hint:Show()
    return HINT_H
end

function UI.Refresh()
    if not frame or not frame:IsShown() then return end
    FrameStart(true)
    if not (BUILDERS and BUILDERS[state.view]) then state.view = "overview" end
    -- A view not built yet is built on the next frame (the window, its tabs and the hint show
    -- now: a window's first open never pays for both), then filled on the frame after.
    if not views[state.view] and Clock and not (UI.deferAt and UI.deferAt.view == state.view and UI.deferAt.at ~= GetTime()) then
        if not (UI.deferAt and UI.deferAt.view == state.view) then
            UI.deferAt = { view = state.view, at = GetTime() }
            Later(function() if frame:IsShown() then UI.Refresh() end end)
        end
        for _, v in pairs(views) do v:Hide() end
        LayoutTabs()
        SyncTools()
        return
    end
    UI.deferAt = nil
    -- A view built in this frame (now, or by an earlier refresh of the same frame) fills on the next.
    if not views[state.view] then UI.builtAt = { view = state.view, at = GetTime() } end
    local built = UI.builtAt and UI.builtAt.view == state.view and UI.builtAt.at == GetTime()
    local cur = ViewOf(state.view)
    local tab = CurrentTab()
    LayoutTabs()
    SyncTools()
    for key, sw in pairs(frame.viewSwitch) do
        local on = key == tab and state.view ~= "results"
        sw:SetShown(on)
        if on then sw:Select(EXTRA[key] and EXTRA[key].selected() or (key == "foryou" and state.view or state.kind)) end
    end
    local newPane = state.item and not frame.pane
    if newPane then frame.pane = BuildPane(frame.body) end
    if frame.pane then frame.pane:SetShown(state.item ~= nil) end
    -- The top of C: the hint strip, else the run strip on For you while gains run.
    local top = RefreshHint(tab)
    local run = top == 0 and tab == "foryou" and state.view ~= "results" and frame.run:Sync()
    frame.run:SetShown(run and true or false)
    if run then top = 26 end
    PlaceBody(top > 0 and (top + GAP) or 0)
    for key, v in pairs(views) do v:SetShown(key == state.view) end
    local v = cur
    local staged = Clock ~= nil and (built or newPane)
    if staged then
        Later(function() if frame:IsShown() then UI.Refresh() end end)
    else
        v:Refresh()
        if state.item then
            -- The view's redraw took most of this frame (a big place with the pane open): the pane
            -- is filled on the next frame, so the two never add up past the frame rule.
            local start = Clock and FrameStart()
            if start and Clock() - start > UI.PANE_LATER_MS then
                local want = state.item
                Later(function()
                    if frame:IsShown() and state.item == want and frame.pane and frame.pane:IsShown() then frame.pane:Fill(want) end
                end)
            else
                frame.pane:Fill(state.item)
            end
        end
    end
    frame.footer:SetText(v:Footer() or "")
    local st = UI.PageStatus()
    frame:SetStatus(st and st.text or "")
    -- Whole phrases only: drop the last ones until the rest fits, never one cut mid-phrase.
    local fs, parts = frame.status, st and st.parts
    if fs and parts and #parts > 1 then
        if fs.SetWordWrap then fs:SetWordWrap(false) end
        local room = fs:GetWidth() or 0
        local n = #parts
        while n > 1 and room > 0 and (fs:GetStringWidth() or 0) > room + 0.5 do
            n = n - 1
            fs:SetText(table.concat(parts, "  ·  ", 1, n))
        end
    end
end

---------------------------------------------------------------------------
-- Page contract and opening
---------------------------------------------------------------------------
function UI.Open()
    if not frame then Build() end
    frame.everShown = true
    if frame:IsShown() then UI.Refresh() else frame:Show() end
    UI.openedAt = GetTime()
    return true
end

-- The page drawn again on a later frame (once, however often it is asked for meanwhile).
function UI.RedrawLater()
    if UI.redrawQueued then return end
    UI.redrawQueued = true
    Later(function()
        UI.redrawQueued = nil
        if frame and frame:IsShown() then UI.Refresh() end
    end)
end

function UI.ShowItem(id)
    id = ItemIdOf(id)
    if not id then return false end
    if state.ledger ~= id then state.ledger = nil end
    state.item = id
    -- Opened in the same click as its place (a link or a menu: ShowInstance, then ShowItem): the
    -- page was drawn a moment ago, and a second whole redraw in the same frame went past 4 ms.
    -- The page is drawn with the item on the next frame.
    if Clock and frame and frame:IsShown() and UI.openedAt == GetTime() then
        UI.RedrawLater()
        return true
    end
    return UI.Open()
end

function UI.CloseItem()
    state.item, state.ledger = nil, nil
    UI.Refresh()
end

-- wings: the wings of the place it is one of (an umbrella word: sm, diremaul,
-- brs, strat), shown as buttons above it to pick another.
function UI.ShowInstance(id, wings)
    local inst = Call("Instance", id)
    if not inst then return false end
    if type(wings) == "table" and #wings > 1 then
        state.wings = wings
    elseif state.wings then
        local keep = false
        for _, w in ipairs(state.wings) do if w == inst.id then keep = true end end
        if not keep then state.wings = nil end
    end
    -- A wing opened on its own (a search, a quest, a drop): its place's wing chips all the same.
    if not state.wings then
        local g = UI.WingsOf(inst)
        if g then
            state.wings = {}
            for _, w in ipairs(g.list) do state.wings[#state.wings + 1] = w.id end
        end
    end
    state.instance, state.kind, state.view = inst.id, inst.kind == "raid" and "raid" or "dungeon", "instance"
    if frame and frame.pane then frame.pane:Hide() end
    -- The place shown again from its top: drawn whole (the item-only redraw keeps rows as drawn).
    if views.instance then
        views.instance.dropsKey = nil
        views.instance.scroll:Top()
    end
    return UI.Open()
end

function UI.ShowZone(id)
    if not Call("Zone", id) then return false end
    state.zone, state.view, state.rare = tonumber(id) or id, "world", nil
    if views.world then views.world.scroll:Top() end
    return UI.Open()
end

-- One rare's whole drop list in Open world (its card's "+N more drops"); nil: back to the zone.
function UI.ShowRare(id)
    local cr = id and Call("Creature", id)
    if id and not cr then return false end
    state.rare = cr and cr.id or nil
    if cr and cr.zone then state.zone = cr.zone end
    state.view = "world"
    if views.world then views.world.scroll:Top() end
    return UI.Open()
end

-- The instance you are in, when lootAutoOpen and it changed since the last
-- time. A map of several wings whose subzone tells none: the Journal's cards
-- with those wings first ("You are here"), never a guessed wing.
local autoFor
local function AutoOpen()
    if Setting("lootAutoOpen") == false then return false end
    local here, wings = InstanceHere()
    state.hereWings = wings
    if not here and not wings then autoFor = nil return false end
    local key = here or ("wings:" .. tostring(wings[1] and wings[1].id))
    if key == autoFor then return false end
    autoFor = key
    if not here then
        state.kind = wings[1] and wings[1].kind == "raid" and "raid" or "dungeon"
        state.view = "journal"
        return true
    end
    local inst = Call("Instance", here)
    if not inst then return false end
    state.instance, state.kind, state.view = inst.id, inst.kind == "raid" and "raid" or "dungeon", "instance"
    return true
end
UI.AutoOpen = AutoOpen

local function Norm(s) return (tostring(s or ""):lower():gsub("[^%w]", "")) end

-- tab: foryou / journal / world / wishlist (key or label); view: Overview / All upgrades, Dungeons / Raids;
-- arg: { item = id } (item detail), { instance = id }, { zone = id }, { find = text } (results),
-- { grid = true } (the Journal's cards), or a number (Journal: an instance, Open world: a zone, else an
-- item), an item link, or text to search.
function UI.ShowPage(tab, view, arg)
    local opening = not (frame and frame:IsShown() and frame.everShown)
    if not frame then Build() end
    local t = TAB_WORD[Norm(tab)]
    local vw = VIEW_WORD[Norm(view)] or VIEW_WORD[Norm(tab)]
    if type(arg) ~= "table" and arg ~= nil then
        if type(arg) == "number" then
            if t == "journal" then arg = { instance = arg } elseif t == "world" then arg = { zone = arg } else arg = { item = arg } end
        elseif type(arg) == "string" and arg:find("item:%d+") then arg = { item = ItemIdOf(arg) }
        elseif type(arg) == "string" then arg = { find = arg } end
    end
    arg = arg or {}
    if arg.find then return UI.ShowAll(arg.find) end
    if arg.slot then return UI.ShowUpgradesForSlot(arg.slot) end
    if arg.ledger and arg.item then return UI.ShowLedgerItem(arg.item) end
    if arg.instance then
        if UI.ShowInstance(arg.instance, arg.wings) then return true end
    end
    if arg.zone then
        if UI.ShowZone(arg.zone) then return true end
    end
    -- Any open of the page inside an instance (lootAutoOpen): the Journal on
    -- it, once per visit, unless the open names something else to show.
    if opening and not (arg.grid or arg.item) and t ~= "journal" and not EXTRA[t or ""] and AutoOpen() then
        return UI.Open()
    end
    -- A tab another file added (Best in Slot): its own views and state.
    local extra = t and EXTRA[t] and t or (not t and (EXTRA_VIEW[Norm(view)] or EXTRA_VIEW[Norm(tab)])) or nil
    if extra then
        state.view = extra
        EXTRA[extra].show(view or (not t and tab) or nil, arg)
        if arg.item then state.item = ItemIdOf(arg.item) end
        return UI.Open()
    end
    if t == "foryou" or (not t and (vw == "overview" or vw == "upgrades")) then
        state.view = vw == "upgrades" and "upgrades" or (vw == "overview" and "overview") or (TAB_OF[state.view] == "foryou" and state.view) or "overview"
    elseif t == "journal" or vw == "dungeon" or vw == "raid" then
        if vw == "dungeon" or vw == "raid" then state.kind = vw end
        if not (arg.grid or arg.item) and AutoOpen() then
            -- opened on the instance you are in
        elseif arg.grid or vw or state.view ~= "instance" then
            state.view = "journal"
        end
    elseif t == "world" then
        state.view = "world"
    elseif t == "wishlist" then
        state.view = "wishlist"
    elseif not t and state.view == "results" then
        -- no tab: stay where the page was
    end
    if arg.item then state.item = ItemIdOf(arg.item) end
    return UI.Open()
end

function UI.Show(tab) return UI.ShowPage(tab) end
function UI.Toggle(tab)
    if frame and frame:IsShown() and not tab then frame:Hide() else UI.ShowPage(tab) end
end
function UI.IsShown() return frame ~= nil and frame:IsShown() end
function UI.Frame() return frame end
-- Every view, each built when first asked for (tests and the trace ask for them).
local viewsProxy = setmetatable({}, { __index = function(_, key) if not frame then return nil end return ViewOf(key) end })
function UI.Views() return viewsProxy end
function UI.PageHidden() return false end

-- Home and the page list.
-- Asked by the page list and by every refresh of the page: worked out again only when
-- what it reads moves (the wishes and page options are the loot source, the kills
-- lootSeen; the best place and the upgrade count are kept values). 300 wishes are
-- sorted and walked each time.
-- Kept against each thing it reads, compared one by one (no key string made per refresh).
local status = {}
function UI.PageStatus()
    local lt = L()
    local up, partly, unknownGain, building = UI.UpgradeCount()
    local lv, sv = Data.Version("loot"), Data.Version("lootSeen")
    local best, home = UI.BestPlace(), lt and lt.HomeStatus
    local s = status
    if s.value and s.lv == lv and s.sv == sv and s.best == best and s.home == home and s.building == building
        and s.up == up and s.partly == partly and s.unknownGain == unknownGain then
        return s.value
    end
    s.lv, s.sv, s.best, s.home, s.building = lv, sv, best, home, building
    s.up, s.partly, s.unknownGain = up, partly, unknownGain
    s.value = UI.PageStatusNow()
    return s.value
end
function UI.PageStatusNow()
    local st = Call("HomeStatus")
    if type(st) == "table" then return st end
    local n = Call("WishCount") or #List("Wishes")
    return { text = (n > 0 and (Plural(n, "item") .. " on your wishlist  ·  ") or "") .. "upgrades " .. Unknown("?") }
end

-- The memos For you reads, built in the warm-up a while after login (background steps), so the
-- first open only draws (spec: 4 ms worst frame on a first open too).
Data.Window(UI, { "loot", "lootSeen", "lootItems", "lootSim", "lootRun" }, {
    warm = function()
        Call("Zones")
        Call("Instances")
        -- Crafted sources: the item pane reads them on every item; built here, not in a click.
        Call("CraftedIndex")
        local level = PlayerLevel()
        if not level then return end
        Ranked("dungeon", level)
        UI.Candidates(level, "all", "all")
        UI.Upgrades(level, "all", "all")
        UI.BestFor(level)
        if WishData then WishData() end
    end,
    warmSources = { "loot" },
})

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function OnEvent(event, ...)
    if event == "GET_ITEM_INFO_RECEIVED" then
        -- success == false: the server has no such item. It stays asked (never
        -- requested again this session) and nothing redraws for it.
        local id, success = ...
        id = tonumber(id)
        -- Facts read from the client before it had this item are read again.
        if id and UI.ForgetFacts then UI.ForgetFacts(id) end
        if id and Pending(id, success ~= false) and success ~= false then Data.Changed("lootItems") end
    elseif event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" or event == "AUCTION_HOUSE_SHOW"
        or event == "AUCTION_HOUSE_CLOSED" or event == "ZONE_CHANGED_NEW_AREA" or event == "PLAYER_LEVEL_UP" then
        -- Try on's preview goes the moment combat starts.
        if event == "PLAYER_REGEN_DISABLED" and state.preview then
            state.preview = nil
            if frame and frame.pane then frame.pane.model:Hide() end
        end
        if event == "ZONE_CHANGED_NEW_AREA" then
            local here, wings = InstanceHere()
            if not here and not wings then autoFor, state.hereWings = nil, nil end
        end
        if UI.IsShown() then UI.RefreshSoon() end
    elseif event == "SKILL_LINES_CHANGED" or event == "LEARNED_SPELL_IN_TAB" or event == "SPELLS_CHANGED" then
        UI.SkillsChanged()
    end
end

ns.RegisterModule("LootUI", {
    init = function() Data.Source("lootItems") end,
    events = { "GET_ITEM_INFO_RECEIVED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "AUCTION_HOUSE_SHOW",
        "AUCTION_HOUSE_CLOSED", "ZONE_CHANGED_NEW_AREA", "PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED", "LEARNED_SPELL_IN_TAB",
        "SPELLS_CHANGED" },
    onEvent = OnEvent,
})
