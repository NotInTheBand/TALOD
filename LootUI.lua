-- TALOD - the Loot page: For you (Overview, All upgrades), Journal (dungeons
-- and raids: each boss a heading with its drops under it), Open world (zones,
-- rares to hunt, mobs, gear quests) and Wishlist; the Loot search in the
-- title bar with a results view, and one item detail pane shared by every tab.
--
-- Game first: names, icons and quality come from the client when it has the
-- item (asked for only for what is on screen), TALOD's own data before that.
-- Unknown is never safe: a gain the simulator has not computed (all of them
-- in this version) is "?", a chance nobody published is "?" and the row
-- stays in the list. Nothing here loots, rolls, equips or chats: a map marker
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
local PANE_W = 300
local DROP_H = 22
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

local function Plural(n, one, many) return n .. " " .. (n == 1 and one or (many or (one .. "s"))) end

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
local asked, failed = {}, {}   -- this session: every id requested; ids the server could not load
local pending, pendingN = {}, 0 -- id -> when asked, while unanswered
local queue, queued = {}, {}   -- ids waiting to be sent, in order
local pump

local function Pending(id, ok)
    if not pending[id] then return false end
    pending[id] = nil
    pendingN = math.max(0, pendingN - 1)
    if not ok then failed[id] = true end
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
pump:SetScript("OnUpdate", Pump)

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
    return out
end
UI.ItemShown = ItemShown

-- The gain every number calls (Loot.Gain): unknown in this version.
local function GainValue(id)
    local g = Call("Gain", id)
    if type(g) == "number" and g == g then return g end
    return nil
end

local function GainCell(id)
    local g = GainValue(id)
    if not g then return ns.UNKNOWN end
    return { tag = string.format("%+.1f%%", g), tone = g > 0 and "good" or "plain" }
end

local function GainText(id)
    local g = GainValue(id)
    if not g then return Unknown("?") end
    return string.format("%+.1f%%", g)
end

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
local function ItemTip(owner, id, extra)
    local t = ns.Tooltip.Open(owner)
    if not t:Item("item:" .. id) then t:Title(ItemShown(id).name) end
    for _, l in ipairs(extra or {}) do t:Line(l[1], l[2]) end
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

local QUEST_TAG = { done = { "done", "plain" }, log = { "in your log", "accent" }, open = { "not started", "plain" } }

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
    { "LoadingScreens", { 0, 1, 0, 1, 4 / 3, 0.7 } },
    { "UI%-EJ%-LOREBG", { 0, 1, 0, 1, 1.6, 0.4 } },
    { "UI%-LFG%-BACKGROUND", { 0, 1, 0, 1, 2, 0.5 } },
}
local FILE_ID_CROP = { 0, 1, 0, 1, 4 / 3, 0.7 }   -- a loading screen's file id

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
local function SetArt(tex, instanceId, w, h)
    local entry = artFound[instanceId]
    if entry == nil then
        entry = false
        for _, e in ipairs(List("Art", instanceId)) do
            if FileThere(e) ~= false then
                local ok, loaded = pcall(tex.SetTexture, tex, e)
                -- Only a load the client confirms: anything else could draw as a green box.
                if ok and loaded == true then entry = e break end
            end
        end
        artFound[instanceId] = entry
    end
    if not entry then
        tex:Hide()
        return false
    end
    local ok, loaded = pcall(tex.SetTexture, tex, entry)
    if not ok or loaded ~= true then
        artFound[instanceId] = false
        tex:Hide()
        return false
    end
    Cover(tex, CropOf(entry), w, h)
    tex:Show()
    return true, entry
end
UI.SetArt = SetArt
UI.ForgetArt = function() artFound = {} end

---------------------------------------------------------------------------
-- Portraits: a round face from a creature's display id, else a disc with
-- its level (no stand-in face); the player's own from the live unit.
---------------------------------------------------------------------------
local MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local maskOK

local function CanMask(tex)
    if maskOK == nil then
        maskOK = false
        if tex.SetMask then
            local there = FileThere(MASK)
            maskOK = there == true
        end
    end
    return maskOK
end

local function MakePortrait(parent, size)
    local p = CreateFrame("Frame", nil, parent)
    p:SetSize(size, size)
    p.disc = Style.Texture(p, "BACKGROUND", COLORS.well)
    p.disc:SetAllPoints()
    p.face = p:CreateTexture(nil, "ARTWORK")
    p.face:SetAllPoints()
    if CanMask(p.face) then
        pcall(p.face.SetMask, p.face, MASK)
        pcall(p.disc.SetMask, p.disc, MASK)
    end
    p.big = Style.Text(p, "figure", "CENTER")
    p.big:SetPoint("CENTER")
    p.badge = CreateFrame("Frame", nil, p)
    p.badge:SetSize(math.max(14, math.floor(size * 0.42)), 13)
    p.badge:SetPoint("BOTTOMLEFT", -2, -2)
    p.badge.bg = Style.Texture(p.badge, "BACKGROUND", COLORS.band)
    p.badge.bg:SetAllPoints()
    Style.Border(p.badge, COLORS.lineStrong)
    p.badge.text = Style.Text(p.badge, "label", "CENTER")
    p.badge.text:SetPoint("CENTER", 0, 0)
    -- displayId: a creature's (nil: no face); unit: a live unit instead.
    function p:Set(displayId, level, unit)
        local lv = type(level) == "number" and tostring(level) or "?"
        local drawn = false
        if unit and SetPortraitTexture then
            drawn = pcall(SetPortraitTexture, self.face, unit)
        elseif type(displayId) == "number" and displayId > 0 and SetPortraitTextureFromCreatureDisplayID then
            drawn = pcall(SetPortraitTextureFromCreatureDisplayID, self.face, displayId)
        end
        self.face:SetShown(drawn and true or false)
        self.drawn = drawn and true or false
        self.big:SetText(drawn and "" or (lv == "?" and Unknown("?") or lv))
        self.badge.text:SetText(lv == "?" and Unknown("?") or lv)
        self.badge:SetShown(drawn and true or false)
    end
    return p
end
UI.MakePortrait = MakePortrait

---------------------------------------------------------------------------
-- A stacked scroll area of pooled parts (cards, headings, drop rows)
---------------------------------------------------------------------------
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
    s.lazy, s.lazyPool = {}, {}
    function s:Begin()
        for kind, list in pairs(self.used) do
            local pool = self.pools[kind]
            for _, f in ipairs(list) do
                f:Hide()
                pool[#pool + 1] = f
            end
        end
        self.used = {}
        for _, e in ipairs(self.lazy) do
            if e.frame then
                e.frame:Hide()
                local pool = self.lazyPool[e.kind]
                if not pool then pool = {} self.lazyPool[e.kind] = pool end
                pool[#pool + 1] = e.frame
                e.frame = nil
            end
        end
        self.lazy = {}
        self.y = 0
        self.w = self:Width()
        child:SetWidth(self.w)
    end
    -- A part drawn only near the view: fill(frame, data) when it gets there.
    function s:Lazy(kind, make, fill, data, h, x)
        local e = { kind = kind, make = make, fill = fill, data = data, top = self.y, h = h, x = x or 0, w = self.w - (x or 0) }
        self.lazy[#self.lazy + 1] = e
        self.y = self.y + h
        return e
    end
    local MARGIN = 200
    function s:ViewRange()
        local off, h = self:GetVerticalScroll() or self.scrollOff or 0, self:GetHeight() or 0
        if h < 40 then h = 600 end
        return off - MARGIN, off + h + MARGIN
    end
    -- Fills the lazy parts near the view, puts back the ones far from it.
    function s:ShowLazy()
        local lo, hi = self:ViewRange()
        for _, e in ipairs(self.lazy) do
            local near = e.top + e.h >= lo and e.top <= hi
            if near and not e.frame then
                local pool = self.lazyPool[e.kind]
                local f = pool and table.remove(pool) or e.make(child)
                f:ClearAllPoints()
                f:SetPoint("TOPLEFT", child, "TOPLEFT", e.x, -e.top)
                f:SetSize(e.w, e.h)
                f.top = e.top
                e.frame = f
                f:Show()
                e.fill(f, e.data)
            elseif not near and e.frame then
                e.frame:Hide()
                local pool = self.lazyPool[e.kind]
                if not pool then pool = {} self.lazyPool[e.kind] = pool end
                pool[#pool + 1] = e.frame
                e.frame = nil
            end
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
        for _, e in ipairs(self.lazy) do if e.kind == kind and e.frame then out[#out + 1] = e.frame end end
        return out
    end
    return s
end
UI.Scroller = Scroller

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
    f.text:SetPoint("BOTTOMLEFT", 0, 5)
    f.sub = Style.Text(f, "meta")
    f.sub:SetPoint("LEFT", f.text, "RIGHT", 8, 0)
    f.rule = Style.HLine(f, COLORS.line)
    f.rule:SetPoint("BOTTOMLEFT", 0, 1)
    f.rule:SetPoint("BOTTOMRIGHT", 0, 1)
    return f
end

local function Title(s, text, sub)
    local f = s:Take("title", MakeTitle)
    f.text:SetText(string.upper(text))
    f.text:SetTextColor(COLORS.brass[1], COLORS.brass[2], COLORS.brass[3])
    f.sub:SetText(sub or "")
    s:Put(f, 24)
    s:Gap(4)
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

---------------------------------------------------------------------------
-- A drop row: icon, name in its quality colour, chance (Classic) or ?, what
-- you saw, the gain (? in this version) and the wishlist star. Click: the
-- item detail; right-click: the item menu. A click acts on the item the
-- press began on.
---------------------------------------------------------------------------
local STAR = "Interface\\Common\\ReputationStar"
local starOK

local function MakeDropRow(parent)
    local r = CreateFrame("Button", nil, parent)
    r:SetHeight(DROP_H)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.bg = Style.Texture(r, "BACKGROUND", COLORS.clear)
    r.bg:SetAllPoints()
    r.hl = Style.Texture(r, "HIGHLIGHT", COLORS.hover)
    r.hl:SetAllPoints()
    r.iconBorder, r.icon = Style.IconFrame(r, DROP_H - 4)
    r.iconBorder:SetPoint("LEFT", 4, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    -- The star: the game's reputation star when the client has it, else a text mark.
    r.star = CreateFrame("Button", nil, r)
    r.star:SetSize(18, 18)
    r.star:SetPoint("RIGHT", -2, 0)
    r.star.tex = r.star:CreateTexture(nil, "ARTWORK")
    r.star.tex:SetAllPoints()
    if starOK == nil then starOK = FileThere(STAR) == true end
    r.star.text = Style.Text(r.star, "body", "CENTER")
    r.star.text:SetPoint("CENTER")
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
    r.gain = Style.Tag(r)
    r.gain:SetPoint("RIGHT", r.star, "LEFT", -6, 0)
    r.seen = Style.Text(r, "meta", "RIGHT")
    r.seen:SetPoint("RIGHT", r.gain, "LEFT", -8, 0)
    r.chance = Style.Text(r, "body", "RIGHT")
    r.chance:SetPoint("RIGHT", r.seen, "LEFT", -8, 0)
    r.name = Style.Text(r, "body")
    r.name:SetPoint("LEFT", r.iconBorder, "RIGHT", 6, 0)
    r.name:SetPoint("RIGHT", r.chance, "LEFT", -8, 0)
    function r:SetStar(on)
        if starOK then
            local ok = pcall(self.star.tex.SetTexture, self.star.tex, STAR)
            if ok then
                self.star.tex:SetTexCoord(on and 0 or 0.5, on and 0.5 or 1, 0, 0.5)
                self.star.tex:Show()
                self.star.text:SetText("")
                return
            end
        end
        self.star.tex:Hide()
        self.star.text:SetText(on and (HEX.gold .. "*|r") or (HEX.dim .. "+|r"))
    end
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
        extra[#extra + 1] = { "Gain for you: " .. GainText(self.itemId) .. Muted("  (the simulator comes in the next version)") }
        ItemTip(self, self.itemId, extra)
    end)
    r:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
    return r
end

-- row = { item, chance, from (creature), kind, reward = "reward" | "choice" }
local function FillDrop(r, row)
    local id = row.item
    local info = ItemShown(id)
    r.itemId, r.item, r.info = id, id, info
    r.icon:SetTexture(info.icon)
    local hex = QualityHex(info.quality)
    r.iconBorder:SetColorTexture(Style.QualityColor(hex .. "x"))
    -- "not for you": only when the game says this character cannot use it.
    local notFor = row.checkUse and Call("Usable", id) == false
    local sideName = row.side and L() and L().SIDE_NAME and L().SIDE_NAME[row.side]
    r.name:SetText(info.name .. (notFor and ("  " .. Style.TagText("not for you", "plain")) or "")
        .. (sideName and ("  " .. Style.TagText(sideName, "plain")) or "")
        .. (info.sub ~= nil and info.sub ~= "" and Muted("  " .. info.sub) or ""))
    r.notForYou = notFor or nil
    if row.reward then
        r.chance:SetText(Muted(row.reward == "choice" and "pick one" or "reward"))
        r.chanceLine = row.reward == "choice" and "Quest reward: you pick one." or "Quest reward."
    else
        r.chance:SetText(ChanceText(row.chance))
        r.chanceLine = type(row.chance) == "number" and ("Chance: " .. ChanceText(row.chance, true)
            .. (sideName and Muted("  (" .. sideName .. " loot: that faction's chance)") or ""))
            or ("Chance: " .. Unknown("?") .. Muted("  nobody published it; drops you see count below"))
    end
    local seen = not row.reward and SeenText(id, row.from) or nil
    r.seen:SetText(seen and Muted(seen) or "")
    r.seenLine = seen and ("You " .. seen:gsub("^seen", "saw it") .. " looted corpses.") or nil
    local g = GainCell(id)
    if g == ns.UNKNOWN then r.gain:Set("?", "unknown") else r.gain:Set(g.tag, g.tone) end
    r:SetStar(Wished(id))
end
UI.FillDrop = FillDrop

-- A drop row in a scroller: filled only when it scrolls near the view.
local function Drop(s, row, x, kind)
    return s:Lazy(kind or "drop", MakeDropRow, FillDrop, row, DROP_H, x)
end

---------------------------------------------------------------------------
-- Cards with the instance's art (Journal grid, More dungeons, banner)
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
    if inst.size then t:Pair("Players", tostring(inst.size)) end
    local zone = inst.zone and Call("Zone", inst.zone)
    if zone then t:Pair("Zone", zone.name) end
    t:Pair("Bosses", tostring(bosses))
    t:Pair("Quests with gear", tostring(quests))
    t:Pair("Upgrades", Unknown("?"))
    local w = WishCounts()[inst.id]
    if w then t:Pair("On your wishlist", tostring(w), "accent") end
    if inst.forever then t:Note("New on " .. (ns.FLAVOR_NAME or "this client") .. ": drop chances are unknown until you see drops.") end
    t:Hint("Click: bosses, their drops, trash and quests.")
    t:Show()
end

local function MakeArtCard(parent)
    local b = CreateFrame("Button", nil, parent)
    b.plain = Style.Texture(b, "BACKGROUND", COLORS.band)
    b.plain:SetAllPoints()
    b.art = b:CreateTexture(nil, "BORDER")
    b.art:SetPoint("TOPLEFT", 1, -1)
    b.art:SetPoint("BOTTOMRIGHT", -1, 1)
    b.top = Style.Texture(b, "ARTWORK", { 0, 0, 0, 0.45 })
    b.top:SetPoint("TOPLEFT", 1, -1)
    b.top:SetPoint("TOPRIGHT", -1, -1)
    b.top:SetHeight(26)
    b.foot = Style.Texture(b, "ARTWORK", { 0, 0, 0, 0.55 })
    b.foot:SetPoint("BOTTOMLEFT", 1, 1)
    b.foot:SetPoint("BOTTOMRIGHT", -1, 1)
    b.foot:SetHeight(24)
    Style.Border(b, COLORS.cardBorder)
    b.name = Style.Text(b, "cardTitle")
    b.name:SetPoint("TOPLEFT", 8, -7)
    b.name:SetPoint("RIGHT", -8, 0)
    b.level = Style.Text(b, "meta")
    b.level:SetPoint("BOTTOMLEFT", 8, 7)
    b.tags = Style.Text(b, "meta", "RIGHT")
    b.tags:SetPoint("BOTTOMRIGHT", -8, 7)
    b:SetScript("OnEnter", function(self)
        self:SetBorderColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 0.9)
        if self.inst then InstanceTip(self, self.inst) end
    end)
    b:SetScript("OnLeave", function(self)
        local c = COLORS.cardBorder
        self:SetBorderColor(c[1], c[2], c[3], c[4] or 1)
        ns.Tooltip.Hide()
    end)
    b:SetScript("OnMouseDown", function(self) self.pressId = self.inst and self.inst.id end)
    b:SetScript("OnClick", function(self)
        local id = self.inst and self.inst.id
        if self.pressId ~= nil and self.pressId ~= id then self.pressId = nil return end
        self.pressId = nil
        if id then UI.ShowInstance(id) end
    end)
    return b
end

local function FillArtCard(b, inst, w, h)
    b.inst = inst
    b.hasArt = SetArt(b.art, inst.id, w - 2, h - 2)
    b.name:SetText(HEX.white .. inst.name .. "|r")
    b.level:SetText("Level " .. Band(inst.minLevel, inst.maxLevel))
    local tags = {}
    local _, quests = InstanceCounts(inst.id)
    if quests > 0 then tags[#tags + 1] = Plural(quests, "quest") end
    local w2 = WishCounts()[inst.id]
    if w2 then tags[#tags + 1] = HEX.accent .. w2 .. " wished|r" end
    if inst.forever then tags[#tags + 1] = HEX.gold .. "new|r" end
    b.tags:SetText(table.concat(tags, Muted("  ·  ")))
end

local CARD_W, CARD_H = 210, 112

-- A grid of cards (heightOf(i) for cards of different heights).
local function Grid(s, kind, make, n, minW, heightOf, fill)
    if n <= 0 then return end
    local cols = math.max(1, math.floor((s.w + GAP) / (minW + GAP)))
    local w = math.floor((s.w - (cols - 1) * GAP) / cols)
    local i = 1
    while i <= n do
        local rowH = 0
        for k = i, math.min(n, i + cols - 1) do rowH = math.max(rowH, type(heightOf) == "function" and heightOf(k) or heightOf) end
        for k = i, math.min(n, i + cols - 1) do
            local f = s:Take(kind, make)
            s:At(f, (k - i) * (w + GAP), s.y, w, rowH)
            fill(f, k, w, rowH)
        end
        s.y = s.y + rowH + GAP
        i = i + cols
    end
end

local function InstanceGrid(s, list)
    Grid(s, "card", MakeArtCard, #list, CARD_W, CARD_H, function(f, k, w, h) FillArtCard(f, list[k], w, h) end)
end

-- The big banner: art, name, a line, buttons.
local function MakeBanner(parent)
    local b = CreateFrame("Frame", nil, parent)
    b.plain = Style.Texture(b, "BACKGROUND", COLORS.band)
    b.plain:SetAllPoints()
    b.art = b:CreateTexture(nil, "BORDER")
    b.art:SetPoint("TOPLEFT", 1, -1)
    b.art:SetPoint("BOTTOMRIGHT", -1, 1)
    b.shade = Style.Texture(b, "ARTWORK", { 0, 0, 0, 0.55 })
    b.shade:SetPoint("TOPLEFT", 1, -1)
    b.shade:SetPoint("BOTTOMRIGHT", -1, 1)
    b.rule = Style.Texture(b, "OVERLAY", COLORS.accent)
    b.rule:SetPoint("BOTTOMLEFT", 1, 1)
    b.rule:SetPoint("BOTTOMRIGHT", -1, 1)
    b.rule:SetHeight(2)
    Style.Border(b, COLORS.cardBorder)
    b.kicker = Style.Text(b, "label")
    b.kicker:SetPoint("TOPLEFT", 14, -12)
    b.kicker:SetTextColor(COLORS.brass[1], COLORS.brass[2], COLORS.brass[3])
    b.name = Style.Text(b, "GameFontNormalHuge")
    b.name:SetPoint("TOPLEFT", b.kicker, "BOTTOMLEFT", 0, -4)
    b.name:SetPoint("RIGHT", -14, 0)
    b.sub = Style.Text(b, "body")
    b.sub:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -4)
    b.sub:SetPoint("RIGHT", -14, 0)
    b.note = Style.Text(b, "meta")
    b.note:SetPoint("TOPLEFT", b.sub, "BOTTOMLEFT", 0, -4)
    b.note:SetPoint("RIGHT", -230, 0)
    local function InstKey() return b.inst and b.inst.id end
    b.open = Style.Button(b, "Open", 110, function(self)
        if not b.open:SamePress() then return end
        if b.inst then UI.ShowInstance(b.inst.id) end
    end, nil, { kind = "primary" })
    GuardPress(b.open, InstKey)
    b.open:SetPoint("BOTTOMRIGHT", -14, 12)
    b.mark = Style.Button(b, "Mark entrance", 110, function(self)
        if not b.mark:SamePress() then return end
        local e = b.inst and b.inst.entrance
        if e then Mark(e.zone, e.x, e.y, b.inst.name .. " entrance") end
    end, "Sets one map marker on the entrance. Nothing else.")
    GuardPress(b.mark, InstKey)
    b.mark:SetPoint("RIGHT", b.open, "LEFT", -6, 0)
    return b
end

local function EntranceWhy(inst)
    if not (inst and inst.entrance) then return ns.NAME .. " does not know where its entrance is" end
    if InCombat() then return "not in combat" end
    return nil
end

local function FillBanner(b, inst, kicker, note, w, h)
    b.inst = inst
    b.kicker:SetText(string.upper(kicker or ""))
    if not inst then
        b.art:Hide()
        b.name:SetText(HEX.white .. "Nothing to suggest|r")
        b.sub:SetText(note or "")
        b.note:SetText("")
        b.open:Hide()
        b.mark:Hide()
        return
    end
    SetArt(b.art, inst.id, (w or 600) - 2, (h or 130) - 2)
    b.name:SetText(HEX.white .. inst.name .. "|r")
    local zone = inst.zone and Call("Zone", inst.zone)
    local bosses = InstanceCounts(inst.id)
    local parts = { "Level " .. Band(inst.minLevel, inst.maxLevel) }
    if zone then parts[#parts + 1] = zone.name end
    parts[#parts + 1] = Plural(bosses, "boss", "bosses")
    if inst.size then parts[#parts + 1] = inst.size .. " players" end
    b.sub:SetText(table.concat(parts, "  ·  "))
    b.note:SetText(note or "")
    b.open:Show()
    b.open:SetLabel(inst.kind == "raid" and "Open raid" or "Open dungeon")
    b.mark:Show()
    local why = EntranceWhy(inst)
    b.mark:SetEnabled(why == nil, why)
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

local function Best(level)
    if not level then return nil end
    return Ranked("dungeon", level).fits[1] or (level >= 55 and Ranked("raid", level).fits[1]) or nil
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
    foryou = { "For you", "Places rank by your level for now. Gains show ? until the simulator arrives in the next "
        .. "version: until then nothing here claims an item is an upgrade." },
    journal = { "Journal", "Each boss is a heading with its drops under it. Chances are the Classic database's; "
        .. "\"seen\" counts drops from your own loot windows. Mark entrance sets one map marker per click." },
    world = { "Open world", "Rares and mobs worth hunting, zone by zone. Show on map marks one camp per click; "
        .. "click again for the next camp." },
    wishlist = { "Wishlist", "Add items with the star on a drop or the item menu (right-click). " .. ns.NAME .. " tells you once "
        .. "when one drops; it never rolls or loots." },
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

local function BuildCharacterCard(parent)
    local c = Style.Card(parent, "You")
    c.portrait = MakePortrait(c.content, 52)
    c.portrait:SetPoint("TOPLEFT", 6, -6)
    c.name = Style.Text(c.content, "cardTitle")
    c.name:SetPoint("TOPLEFT", c.portrait, "TOPRIGHT", 10, -2)
    c.name:SetPoint("RIGHT", -6, 0)
    c.class = Style.Text(c.content, "body")
    c.class:SetPoint("TOPLEFT", c.name, "BOTTOMLEFT", 0, -3)
    c.class:SetPoint("RIGHT", -6, 0)
    c.zone = Style.Text(c.content, "meta")
    c.zone:SetPoint("TOPLEFT", c.class, "BOTTOMLEFT", 0, -3)
    c.zone:SetPoint("RIGHT", -6, 0)
    c.xpText = Style.Text(c.content, "meta")
    c.xpText:SetPoint("BOTTOMLEFT", 6, 16)
    c.xpText:SetPoint("RIGHT", -6, 0)
    c.meter = Style.Meter(c.content, 6)
    c.meter:SetPoint("BOTTOMLEFT", 6, 6)
    c.meter:SetPoint("BOTTOMRIGHT", -6, 6)
    function c:Fill()
        local f = UI.CharacterFacts()
        self.facts = f
        self.portrait:Set(nil, f.level, "player")
        local hex = f.classFile and ns.ClassColor and ("|cff" .. string.format("%02x%02x%02x", (ns.ClassColor(f.classFile)[1] or 1) * 255,
            (ns.ClassColor(f.classFile)[2] or 1) * 255, (ns.ClassColor(f.classFile)[3] or 1) * 255)) or HEX.white
        self.name:SetText(hex .. (f.name or "?") .. "|r")
        self.class:SetText((f.class or Unknown("?")) .. Muted("  ·  ") .. f.spec)
        self.zone:SetText(f.zone)
        if f.max then
            self.xpText:SetText("Level " .. f.level .. Muted("  ·  max level"))
            self.meter:SetValue(1, 1, "accent")
        elseif f.level and f.xp and f.xpMax then
            local pct = math.floor(f.xp / f.xpMax * 100)
            local rested = f.rested and f.rested > 0 and ("  ·  rested " .. math.floor(f.rested / f.xpMax * 100 + 0.5) .. "%")
                or (f.restedKnown and "" or ("  ·  rested " .. Unknown("?")))
            self.xpText:SetText("Level " .. f.level .. Muted("  ·  " .. pct .. "% to level " .. (f.level + 1) .. rested))
            self.meter:SetValue(f.xp, f.xpMax, "accent")
        else
            self.xpText:SetText("Level " .. (f.level and tostring(f.level) or Unknown("?")) .. Muted("  ·  experience ") .. Unknown("?"))
            self.meter:SetUnknown()
        end
    end
    return c
end

local function BuildOverview(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.top = CreateFrame("Frame", nil, v)
    v.top:SetPoint("TOPLEFT")
    v.top:SetPoint("TOPRIGHT")
    v.top:SetHeight(140)
    v.card = BuildCharacterCard(v.top)
    v.card:SetPoint("TOPLEFT")
    v.card:SetPoint("BOTTOMLEFT")
    v.card:SetWidth(270)
    v.banner = MakeBanner(v.top)
    v.banner:SetPoint("TOPLEFT", v.card, "TOPRIGHT", GAP, 0)
    v.banner:SetPoint("BOTTOMRIGHT")
    local holder = CreateFrame("Frame", nil, v)
    holder:SetPoint("TOPLEFT", v.top, "BOTTOMLEFT", 0, -GAP)
    holder:SetPoint("BOTTOMRIGHT")
    v.scroll = Scroller(holder)
    v.scroll.onView = LoadVisible

    function v:Footer() return "Ranked by your level only. Gains show ? until the simulator arrives (next version)." end

    function v:Refresh()
        self.card:Fill()
        local level = self.card.facts.level
        local best = Best(level)
        local note = level and "Ranked by your level only: gains (?) come with the simulator."
            or "Your level is hidden by the game (?): pick a place in the Journal."
        FillBanner(self.banner, best, "Best for you now", note, self.banner:GetWidth(), self.banner:GetHeight())
        local s = self.scroll
        s:Begin()
        -- Next upgrades: candidates from the best place, gain ? until the simulator.
        local ups = UI.CandidatesSoon(level, "all", "all")
        Title(s, "Next upgrades", level and ups and (Plural(#ups, "item") .. " for your level  ·  gains " .. Unknown("?")) or Unknown("?"))
        Note(s, Muted("Gains arrive with the simulator in the next version. Until then these are gear for your level from "
            .. "places that fit it, quest rewards and the best chance first, not upgrades " .. ns.NAME .. " has checked."))
        -- Next upgrades never list gear the game says you cannot use (Loot.Usable == false;
        -- unknown stays). Checked here, on the few rows shown, so a skill you just trained
        -- counts at once without rebuilding the candidates.
        local shown = 0
        for _, c in ipairs(ups or {}) do
            if shown >= 3 then break end
            if Call("Usable", c.item) ~= false then
                Drop(s, { item = c.item, chance = c.chance, from = c.from, reward = c.source == "quest" and "reward" or nil })
                shown = shown + 1
            end
        end
        if not ups then Note(s, Muted("Finding gear for your level...")) elseif shown == 0 then Note(s, Muted("Nothing to list yet.")) end
        local more = s:Take("link", function(p)
            return Style.Button(p, "All upgrades  >", 130, function() UI.ShowPage("foryou", "All upgrades") end, nil, { small = true })
        end)
        s:Put(more, 20, 0, 130)
        s:Gap(10)
        -- More dungeons for your level: art cards, then the ones coming up.
        local r = level and Ranked("dungeon", level) or nil
        local list = {}
        if r then for i = 2, #r.fits do list[#list + 1] = r.fits[i] end end
        Title(s, "More dungeons for your level", level and ("level " .. level) or Unknown("?"))
        if #list > 0 then InstanceGrid(s, list) else Note(s, Muted("No other dungeon fits your level.")) end
        if r and #r.coming > 0 then
            Title(s, "Coming up", "the next five levels")
            InstanceGrid(s, r.coming)
        end
        s:End()
    end
    return v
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
    local function quest(q)
        if faction and q.side and ((q.side == "A" and faction ~= "Alliance") or (q.side == "H" and faction ~= "Horde")) then return end
        if q.minLevel and q.minLevel > level + 1 then return end
        -- A quest a few levels above you is still one to do soon.
        local ref = q.level and math.max(1, q.level - 2) or nil
        for _, item in ipairs(q.reward or {}) do consider(item, nil, nil, QuestTitle(q), "quest", "quest", ref) end
        for _, item in ipairs(q.choice or {}) do consider(item, nil, nil, QuestTitle(q), "quest", "quest", ref) end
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
                    for _, row in ipairs(DropList("instance", inst.id)) do consider(row.item, row.chance, row.from, inst.name, kind, row.kind) end
                end
                if source == "all" or source == "quest" then
                    for _, q in ipairs(List("Quests", inst.id)) do quest(q) end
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
                        for _, row in ipairs(DropList("rare", c.id)) do consider(row.item, row.chance, c.id, c.name .. " · " .. z.name, "world", "rare") end
                    end
                    for _, c in ipairs(List("Mobs", z.id)) do
                        for _, row in ipairs(DropList("mob", c.id)) do consider(row.item, row.chance, c.id, c.name .. " · " .. z.name, "world", "mob") end
                    end
                end
                if source == "all" or source == "quest" then
                    for _, q in ipairs(List("Quests", z.id)) do quest(q) end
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
    local sorted = {}
    for k = QUEST_CERTAIN, -1, -1 do
        local b = buckets[k]
        if b then
            if #b > 1 then
                table.sort(b, function(x, y)
                    local ex, ey = Effective(x), Effective(y)
                    if ex ~= ey then return ex > ey end
                    if (x.source == "quest") ~= (y.source == "quest") then return x.source == "quest" end
                    return x.item < y.item
                end)
            end
            for _, c in ipairs(b) do sorted[#sorted + 1] = c end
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
        if C_Timer and C_Timer.After then C_Timer.After(0, function() if UI.IsShown() then UI.Refresh() end end) end
    end)
    return nil
end
UI.CandidatesSoon = CandidatesSoon

local KIND_WORD = { boss = "boss", trash = "trash", rare = "rare", mob = "mob", quest = "quest reward" }

local function BuildUpgrades(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.chips = Style.Chips(v, SOURCES, function(key)
        state.source = key
        UI.Refresh()
    end)
    v.chips:SetPoint("TOPLEFT", 0, 0)
    v.slot = Style.Button(v, "", 150, function(_, button)
        local i = 1
        for n, s in ipairs(SLOTS) do if s.key == state.slot then i = n end end
        i = i + (button == "RightButton" and -1 or 1)
        if i > #SLOTS then i = 1 elseif i < 1 then i = #SLOTS end
        state.slot = SLOTS[i].key
        UI.Refresh()
    end, "Left-click: next slot. Right-click: previous. Arrow: pick from a list.", { title = "Slot" })
    v.slot:SetPoint("TOPRIGHT", 0, 0)
    Style.AttachDropdown(v.slot, function()
        return Style.ChoiceItems(SLOTS, state.slot, function(key) state.slot = key UI.Refresh() end)
    end)
    v.usable, v.usableLabel = UI.UsableSwitch(v, v.slot)
    v.note = Style.Text(v, "meta")
    v.note:SetPoint("TOPLEFT", 0, -28)
    v.note:SetPoint("RIGHT", 0, 0)
    local holder = CreateFrame("Frame", nil, v)
    holder:SetPoint("TOPLEFT", 0, -46)
    holder:SetPoint("BOTTOMRIGHT")
    v.list = WantDrawn(Style.List(holder, { colWidths = { 40, 58, 210 }, search = true, hint = "Search items, places...",
        columns = { name = "Item", "Gain", "Chance", "Where" },
        itemKey = function(item) return item.itemId end,
        onClick = function(item) if item.itemId then UI.ShowItem(item.itemId) end end,
        menu = function(item, row) return item.itemId and Call("ItemMenu", row, item.itemId) or nil end }))

    function v:Footer() return "Chances are the Classic database's (? = unknown, still listed). Gains show ? until the simulator arrives." end

    function v:Refresh()
        self.chips:Select(state.source)
        for _, s in ipairs(SLOTS) do if s.key == state.slot then self.slot:SetLabel(s.label .. "  >") end end
        local level = PlayerLevel()
        local unknownN = 0
        local usableOnly = UI.UsableOnly()
        self.usable:SetOn(usableOnly)
        -- The proficiencies the game answers now: a skill trained since the last build shows at once.
        local prof = usableOnly and tostring(Call("ProficiencyKey")) or "-"
        if level and not CandidatesSoon(level, state.source, state.slot) then
            self.list:SetItems({ { text = Muted("Finding gear for your level...") } })
            self.note:SetText(Muted("Finding gear for your level..."))
            return
        end
        local data = Data.List(self.list, {
            name = "lootui:upgrades", sources = { "loot", "lootSeen", "lootItems" },
            key = { tostring(level), state.source, state.slot, tostring(usableOnly), prof, tostring(Call("SideKey")) },
            empty = level and "Nothing for your level here." or "Your level is hidden by the game (?): pick a place in the Journal.",
            build = function(add)
                local n, unknown, hidden = 0, 0, 0
                for _, c in ipairs(UI.Candidates(level, state.source, state.slot)) do
                    if usableOnly and Call("Usable", c.item) == false then
                        hidden = hidden + 1
                    else
                        n = n + 1
                        if type(c.chance) ~= "number" and c.source ~= "quest" then unknown = unknown + 1 end
                        add(c, { itemId = c.item })
                    end
                end
                return { n = n, unknown = unknown, hidden = hidden }
            end,
            row = function(c)
                local info = ItemShown(c.item)
                return {
                    itemId = c.item, loaded = info.loaded, icon = info.icon, link = info.link or (QualityHex(info.quality) .. "x"),
                    text = info.name .. (info.sub ~= "" and info.sub and Muted("  " .. info.sub) or ""),
                    search = (info.plain or "") .. " " .. (c.where or ""),
                    sort = { [2] = c.source == "quest" and QUEST_CERTAIN or c.chance },
                    cols = { GainCell(c.item), c.source == "quest" and Muted("reward") or ChanceText(c.chance),
                        Muted((KIND_WORD[c.kind] or "") .. "  ") .. (c.where or "") },
                    tooltip = function(owner)
                        ItemTip(owner, c.item, { { "From: " .. (c.where or "?") .. Muted("  (" .. (KIND_WORD[c.kind] or "?") .. ")") },
                            { "Chance: " .. (c.source == "quest" and "quest reward" or ChanceText(c.chance, true)) },
                            { "Gain for you: " .. GainText(c.item) } })
                    end,
                }
            end,
        })
        unknownN = data.unknown or 0
        self.note:SetText(Muted((data.n or 0) .. " items for level " .. (level or "?") .. "  ·  " .. unknownN
            .. " with an unknown chance (listed)" .. ((data.hidden or 0) > 0 and ("  ·  " .. data.hidden .. " you cannot use hidden") or "")
            .. "  ·  not ranked by gain yet: gains ") .. Unknown("?"))
    end
    return v
end

---------------------------------------------------------------------------
-- Journal: the card grid
---------------------------------------------------------------------------
local function BuildJournal(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.title = Style.Text(v, "title")
    v.title:SetPoint("TOPLEFT", 0, -2)
    v.sub = Style.Text(v, "meta")
    v.sub:SetPoint("LEFT", v.title, "RIGHT", 10, 0)
    v.mineLabel = Style.Text(v, "body", "RIGHT")
    v.mine = Style.Switch(v, function(on)
        PageOpt("myLevel", on and true or false)
        UI.Refresh()
    end, { "My level only", "Shows only the places that fit your level (a tool of this page, saved per character)." })
    v.mine:SetPoint("TOPRIGHT", 0, -4)
    v.mineLabel:SetPoint("RIGHT", v.mine, "LEFT", -6, 0)
    v.mineLabel:SetText("My level only")
    local holder = CreateFrame("Frame", nil, v)
    holder:SetPoint("TOPLEFT", 0, -26)
    holder:SetPoint("BOTTOMRIGHT")
    v.scroll = Scroller(holder)

    function v:Footer() return "Click a card: its bosses, their drops, trash and quests. Art is the game's own; a plain card where the client has none." end

    function v:Refresh()
        local kind = state.kind
        local level = PlayerLevel()
        local mine = PageOpt("myLevel") and true or false
        self.mine:SetOn(mine)
        local all = List("Instances", kind)
        local r = Ranked(kind, level)
        self.title:SetText(kind == "raid" and "Raids" or "Dungeons")
        self.sub:SetText(Muted(#all .. " in the game  ·  " .. (level and (#r.fits .. " for level " .. level) or ("your level " .. Unknown("?")))))
        local s = self.scroll
        s:Begin()
        -- In a map of several wings the subzone did not name: its wings first.
        local wings = state.hereWings
        if wings and #wings > 0 then
            Title(s, "You are here", "pick your wing")
            InstanceGrid(s, wings)
        end
        if kind == "dungeon" and level then
            local b = s:Take("banner", MakeBanner)
            s:Put(b, 128)
            FillBanner(b, r.fits[1], "Best for you right now", r.fits[1] and "Ranked by your level only: gains (?) come with the simulator." or
                ("No dungeon fits level " .. level .. "."), s.w, 128)
            s:Gap(10)
        end
        if level then
            Title(s, "For your level", "level " .. level)
            if #r.fits > 0 then InstanceGrid(s, r.fits) else Note(s, Muted("Nothing fits level " .. level .. ".")) end
            if #r.coming > 0 then
                Title(s, "Coming up", "the next five levels")
                InstanceGrid(s, r.coming)
            end
            if not mine and #r.rest > 0 then
                Title(s, kind == "raid" and "Other raids" or "Other dungeons")
                InstanceGrid(s, r.rest)
            end
        else
            Note(s, Muted("Your level is hidden by the game (?): every place is listed."))
            local list = {}
            for _, i in ipairs(r.rest) do list[#list + 1] = i end
            InstanceGrid(s, list)
        end
        if #r.forever > 0 then
            Title(s, "New on " .. (ns.FLAVOR_NAME or "this client"), "chances unknown until you see drops")
            InstanceGrid(s, r.forever)
        end
        s:End()
    end
    return v
end

---------------------------------------------------------------------------
-- Journal: one instance (header with art, boss headings with their drops,
-- trash, quests, entrance)
---------------------------------------------------------------------------
local function MakeBossHead(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.bg = Style.Texture(f, "BACKGROUND", COLORS.band)
    f.bg:SetAllPoints()
    f.portrait = MakePortrait(f, 34)
    f.portrait:SetPoint("LEFT", 6, 0)
    f.name = Style.Text(f, "cardTitle")
    f.name:SetPoint("TOPLEFT", f.portrait, "TOPRIGHT", 10, -2)
    f.name:SetPoint("RIGHT", -200, 0)
    f.sub = Style.Text(f, "meta")
    f.sub:SetPoint("TOPLEFT", f.name, "BOTTOMLEFT", 0, -3)
    f.sub:SetPoint("RIGHT", -200, 0)
    f.right = Style.Text(f, "meta", "RIGHT")
    f.right:SetPoint("RIGHT", -8, 0)
    -- Show on map (mob headings): one waypoint on the next camp per click.
    f.btn = Style.Button(f, "Show on map", 100, function()
        if not f.btn:SamePress() then return end
        if UI.MarkCamp(f.creature, f.zoneId) then UI.Refresh() end
    end, "One map marker on a camp; click again for the next camp.", { small = true })
    GuardPress(f.btn, function() return f.creature and f.creature.id end)
    f.btn:SetPoint("RIGHT", -8, 0)
    f.btn:Hide()
    f.marked = Style.Tag(f)
    f.marked:SetPoint("RIGHT", f.btn, "LEFT", -6, 0)
    f.marked:Hide()
    return f
end

-- The camp a Show on map click marks: one waypoint per click, the next camp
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
local function Marked(cr)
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

local function CountText(rows)
    local n, unknown = DropCounts(rows)
    return Plural(n, "drop") .. (unknown > 0 and (Muted("  ·  ") .. Unknown(unknown .. " chance unknown")) or "")
end

local function KillsText(cid)
    local lt = L()
    if not (lt and lt.Kills and cid and cid > 0) then return nil end
    local n = lt.Kills(cid)
    if type(n) ~= "number" or n <= 0 then return nil end
    return "you looted " .. Plural(n, "corpse")
end

local function QuestRow(s, q, x)
    local head = s:Take("quest", function(p)
        local f = CreateFrame("Frame", nil, p)
        f.name = Style.Text(f, "body")
        f.name:SetPoint("LEFT", 6, 0)
        f.name:SetPoint("RIGHT", -230, 0)
        f.tag = Style.Tag(f)
        f.tag:SetPoint("RIGHT", -120, 0)
        f.mark = Style.Button(f, "Mark giver", 100, function(self)
            if not f.mark:SamePress() then return end
            local g = f.quest and f.quest.giver
            if g and g.zone then Mark(g.zone, g.x, g.y, (g.name or "quest giver") .. " (" .. QuestTitle(f.quest) .. ")") end
        end, "Sets one map marker on the quest giver.", { small = true })
        GuardPress(f.mark, function() return f.quest and f.quest.id end)
        f.mark:SetPoint("RIGHT", -6, 0)
        return f
    end)
    head.quest = q
    local side = q.side == "A" and Muted("  Alliance") or (q.side == "H" and Muted("  Horde") or "")
    head.name:SetText(White(QuestTitle(q)) .. Muted("  level " .. tostring(q.level or "?")) .. side)
    local st = QuestState(q.id)
    if st then head.tag:Set(QUEST_TAG[st][1], QUEST_TAG[st][2]) else head.tag:Set("status", "unknown") end
    local g = q.giver
    local why = not (g and g.zone and g.x) and ns.NAME .. " does not know where the giver stands" or (InCombat() and "not in combat") or nil
    head.mark:SetEnabled(why == nil, why)
    s:Put(head, 22, x)
    for _, item in ipairs(q.choice or {}) do Drop(s, { item = item, reward = "choice" }, (x or 0) + 16, "reward") end
    for _, item in ipairs(q.reward or {}) do Drop(s, { item = item, reward = "reward" }, (x or 0) + 16, "reward") end
end

-- "Usable by me": a tool option of the page (saved per character), hides
-- armor and weapons the game says you cannot use; unknown stays listed.
function UI.UsableOnly() return PageOpt("usable") and true or false end

function UI.UsableRows(rows, counter)
    local out = {}
    for _, r in ipairs(rows) do
        if Call("Usable", r.item) == false then counter.hidden = (counter.hidden or 0) + 1 else out[#out + 1] = r end
    end
    return out
end

function UI.UsableSwitch(parent, rightOf)
    local label = Style.Text(parent, "body", "RIGHT")
    local sw = Style.Switch(parent, function(on)
        PageOpt("usable", on and true or false)
        UI.Refresh()
    end, { "Usable by me", "Hides armor and weapons your character cannot use (from the proficiencies the game says you know). "
        .. "Items the game says nothing about stay. A tool of this page, saved per character." })
    sw:SetPoint("RIGHT", rightOf, "LEFT", -14, 0)
    label:SetPoint("RIGHT", sw, "LEFT", -6, 0)
    label:SetText("Usable by me")
    return sw, label
end

-- "Both factions": a tool option of the page (saved per character): show the
-- other faction's loot too (Paladin tier for the Horde, Shaman tier for the
-- Alliance). Already on, and locked, for a class Classic gave only to the
-- other side (a Horde paladin or an Alliance shaman on WoW Forever) and while
-- the game does not say your faction.
function UI.SidesSwitch(parent, rightOf)
    local label = Style.Text(parent, "body", "RIGHT")
    local sw = Style.Switch(parent, function(on)
        PageOpt("sides", on and true or false)
        UI.Refresh()
    end, { "Both factions", "Shows the other faction's loot too (Classic gives Paladin tier and librams to the Alliance, "
        .. "Shaman tier and totems to the Horde; each faction has its own chance). Always on for a Horde paladin or an "
        .. "Alliance shaman, and while the game does not say your faction. A tool of this page, saved per character." })
    sw:SetPoint("RIGHT", rightOf, "LEFT", -14, 0)
    label:SetPoint("RIGHT", sw, "LEFT", -6, 0)
    label:SetText("Both factions")
    function sw:Sync()
        local why = Call("BothSidesWhy")
        self:SetOn(why ~= nil)
        if self.SetEnabled then self:SetEnabled(why == nil or why == "picked") end
    end
    return sw, label
end

-- "Also drops (shared, rare)": a place's drops from broad shared tables
-- (zone-wide drops, the world bosses' random blues), one collapsed line;
-- a click lists them (each with its best chance).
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
    s:Put(b, 22, 0, 300)
    s:Gap(4)
    if open then
        for _, row in ipairs(rows) do Drop(s, { item = row.item, chance = row.chance, kind = "shared", side = row.side }, 8, "drop") end
        s:Gap(6)
    end
end
UI.SharedLine = SharedLine

local function BuildInstance(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.back = Style.Button(v, "< All dungeons", 120, function() UI.ShowPage("journal", state.kind == "raid" and "Raids" or "Dungeons", { grid = true }) end,
        "Back to the cards.", { small = true })
    v.back:SetPoint("TOPLEFT", 0, 0)
    v.upLabel = Style.Text(v, "body", "RIGHT")
    v.up = Style.Switch(v, nil, { "Upgrades only", "Not yet: " .. ns.NAME .. " does not know your gains (?) until the simulator arrives in the next version." })
    v.up:SetPoint("TOPRIGHT", 0, -4)
    v.up:SetScript("OnClick", function() end)
    v.upLabel:SetPoint("RIGHT", v.up, "LEFT", -6, 0)
    v.upLabel:SetText(HEX.dim .. "Upgrades only|r")
    v.usable, v.usableLabel = UI.UsableSwitch(v, v.upLabel)
    v.sides, v.sidesLabel = UI.SidesSwitch(v, v.usableLabel)
    v.head = MakeBanner(v)
    v.head:SetPoint("TOPLEFT", 0, -26)
    v.head:SetPoint("TOPRIGHT", 0, -26)
    v.head:SetHeight(118)
    v.head.open:Hide()
    v.head.open.Show = function() end
    v.head.mark:ClearAllPoints()
    v.head.mark:SetPoint("BOTTOMRIGHT", -14, 12)
    local holder = CreateFrame("Frame", nil, v)
    holder:SetPoint("TOPLEFT", v.head, "BOTTOMLEFT", 0, -GAP)
    holder:SetPoint("BOTTOMRIGHT")
    v.scroll = Scroller(holder)
    v.scroll.onView = LoadVisible

    function v:Footer() return "Chances are the Classic database's; ? = nobody published it (still listed). Seen: from your own loot windows." end

    function v:Refresh()
        local inst = state.instance and Call("Instance", state.instance)
        self.back:SetLabel(state.kind == "raid" and "< All raids" or "< All dungeons")
        local s = self.scroll
        s:Begin()
        if not inst then
            FillBanner(self.head, nil, "", "Pick a dungeon or raid in the Journal.")
            s:End()
            return
        end
        local bosses = List("Bosses", inst.id)
        local quests = List("Quests", inst.id)
        local wished = WishCounts()[inst.id]
        FillBanner(self.head, inst, inst.kind == "raid" and "Raid" or "Dungeon", Plural(#quests, "quest") .. " with gear"
            .. (wished and ("  ·  " .. HEX.accent .. wished .. " on your wishlist|r") or "") .. "  ·  upgrades " .. Unknown("?")
            .. (inst.forever and ("  ·  " .. HEX.gold .. "chances unknown|r") or ""), self.head:GetWidth(), 118)
        if state.wings and #state.wings > 1 then
            local x = 0
            for _, wid in ipairs(state.wings) do
                local w = Call("Instance", wid)
                if w then
                    local btn = s:Take("wing", function(p)
                        local bb = Style.Button(p, "", 150, nil, "Open this wing.", { small = true })
                        bb:SetScript("OnClick", function(self)
                            if not self:SamePress() then return end
                            if self.wing then UI.ShowInstance(self.wing) end
                        end)
                        GuardPress(bb, function(self) return self.wing end)
                        return bb
                    end)
                    btn.wing = w.id
                    btn:SetLabel((w.id == inst.id and "> " or "") .. (w.name:match(":%s*(.+)$") or w.name))
                    if x + 150 > s.w then s.y = s.y + 24 x = 0 end
                    s:At(btn, x, s.y, 146, 22)
                    x = x + 150
                end
            end
            s.y = s.y + 28
        end
        local nBoss = 0
        for _, b in ipairs(bosses) do if not b.rare then nBoss = nBoss + 1 end end
        local usableOnly = UI.UsableOnly()
        self.usable:SetOn(usableOnly)
        self.sides:Sync()
        self.hidden = 0
        for i, b in ipairs(bosses) do
            local rows = b.id and b.id > 0 and DropList("creature", b.id) or {}
            if usableOnly then rows = UI.UsableRows(rows, self) end
            local h = s:Take("boss", MakeBossHead)
            h.portrait:Set(b.display, b.level)
            h.name:SetText(HEX.white .. tostring(b.name) .. "|r" .. (b.rare and ("  " .. Style.TagText("RARE", "compare")) or ""))
            local sub = { "Level " .. (b.level and Band(b.minLevel or b.level, b.maxLevel) or Unknown("?")) }
            if not b.rare then sub[#sub + 1] = "boss " .. i .. " of " .. nBoss end
            local kills = KillsText(b.id)
            if kills then sub[#sub + 1] = kills end
            h.sub:SetText(Muted(table.concat(sub, "  ·  ")))
            h.right:SetText(b.id and b.id > 0 and CountText(rows) or Unknown("drops unknown"))
            s:Put(h, 42)
            for _, row in ipairs(rows) do Drop(s, row, 8) end
            if b.id and b.id < 0 then
                Note(s, Muted("A boss of " .. (ns.FLAVOR_NAME or "this client") .. " no public database covers: its drops show here once you see them."), 8)
            end
            s:Gap(6)
        end
        local trash = DropList("trash", inst.id)
        if usableOnly then trash = UI.UsableRows(trash, self) end
        if usableOnly and self.hidden > 0 then
            Note(s, Muted(Plural(self.hidden, "drop") .. " hidden: armor or weapons you cannot use (Usable by me)."))
        end
        if #trash > 0 then
            local h = s:Take("boss", MakeBossHead)
            h.portrait:Set(nil, nil)
            h.portrait.big:SetText(Muted("-"))
            h.name:SetText(HEX.white .. "Trash|r")
            h.sub:SetText(Muted("the instance's other creatures; each item once, with its best chance"))
            h.right:SetText(CountText(trash))
            s:Put(h, 42)
            for _, row in ipairs(trash) do Drop(s, row, 8) end
            s:Gap(6)
        end
        SharedLine(s, inst.id)
        Title(s, "Quests with gear", Plural(#quests, "quest") .. "  ·  status from your quest log where the game shows it")
        if #quests == 0 then Note(s, Muted("None known.")) end
        for _, q in ipairs(quests) do QuestRow(s, q) end
        s:End()
    end
    return v
end

---------------------------------------------------------------------------
-- Open world: zones on the left, one zone on the right
---------------------------------------------------------------------------
local ZONE_FILTERS = { { key = "level", label = "Zones for my level" }, { key = "all", label = "All zones" } }

local function MakeRareCard(parent)
    local c = CreateFrame("Frame", nil, parent)
    c.bg = Style.Texture(c, "BACKGROUND", COLORS.raise)
    c.bg:SetAllPoints()
    Style.Border(c, COLORS.cardBorder)
    c.portrait = MakePortrait(c, 44)
    c.portrait:SetPoint("TOPLEFT", 8, -8)
    c.name = Style.Text(c, "cardTitle")
    c.name:SetPoint("TOPLEFT", c.portrait, "TOPRIGHT", 10, -2)
    c.name:SetPoint("RIGHT", -8, 0)
    c.tag = Style.Tag(c)
    c.tag:SetPoint("TOPLEFT", c.name, "BOTTOMLEFT", 0, -4)
    c.sub = Style.Text(c, "meta")
    c.sub:SetPoint("LEFT", c.tag, "RIGHT", 6, 0)
    c.sub:SetPoint("RIGHT", -8, 0)
    c.rows = {}
    c.more = Style.Text(c, "meta")
    c.map = Style.Button(c, "Show on map", 120, function(self)
        if not c.map:SamePress() then return end
        if c.creature then UI.MarkCamp(c.creature, state.zone) end
        UI.Refresh()
    end, "One map marker on a camp; click again for the next camp.")
    GuardPress(c.map, function() return c.creature and c.creature.id end)
    c.map:SetPoint("BOTTOMLEFT", 8, 8)
    c.map:SetPoint("BOTTOMRIGHT", -8, 8)
    c.marked = Style.Tag(c)
    c.marked:SetPoint("TOPRIGHT", -8, -8)
    c.marked:Hide()
    -- "+N more drops": opens the rare's whole drop list.
    c.moreBtn = Style.Button(c, "", 160, function()
        if not c.moreBtn:SamePress() then return end
        if c.creature then UI.ShowRare(c.creature.id) end
    end, "Every drop of this rare.", { small = true })
    GuardPress(c.moreBtn, function() return c.creature and c.creature.id end)
    c.moreBtn:Hide()
    return c
end

local RARE_DROPS = 5
local function RareHeight(cr, rows)
    return 64 + math.min(RARE_DROPS, #rows) * DROP_H + (#rows > RARE_DROPS and 24 or 0) + 36
end

local function FillRareCard(c, cr, rows)
    c.creature = cr
    c.portrait:Set(cr.display, cr.level)
    c.name:SetText(HEX.white .. tostring(cr.name) .. "|r")
    c.tag:Set("RARE", "compare", false)
    local camps = #(cr.camps or {})
    c.sub:SetText(Muted("Level " .. Band(cr.minLevel, cr.maxLevel) .. "  ·  " .. Plural(camps, "camp")))
    for i = 1, RARE_DROPS do
        local row = rows[i]
        local r = c.rows[i]
        if row then
            if not r then
                r = MakeDropRow(c)
                c.rows[i] = r
            end
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 4, -(60 + (i - 1) * DROP_H))
            r:SetPoint("TOPRIGHT", -4, -(60 + (i - 1) * DROP_H))
            FillDrop(r, { item = row.item, chance = row.chance, from = row.from, kind = row.kind, side = row.side, checkUse = true })
            r:Show()
        elseif r then
            r:Hide()
        end
    end
    c.more:SetText("")
    c.moreBtn:ClearAllPoints()
    c.moreBtn:SetPoint("TOPLEFT", 8, -(60 + math.min(RARE_DROPS, #rows) * DROP_H))
    c.moreBtn:SetShown(#rows > RARE_DROPS)
    if #rows > RARE_DROPS then c.moreBtn:SetLabel("+" .. (#rows - RARE_DROPS) .. " more drops  >") end
    local marked = Marked(cr)
    c.marked:SetShown(marked)
    if marked then c.marked:Set("marked", "accent", false) end
    local done = state.camp[cr.id]
    c.map:SetLabel(camps > 1 and ("Show on map  " .. ((done or 0) % camps + 1) .. "/" .. camps) or "Show on map")
    local why = camps == 0 and ns.NAME .. " knows no camp for it" or (InCombat() and "not in combat") or nil
    c.map:SetEnabled(why == nil, why)
end

local function BuildWorld(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.left = Style.Card(v, "Zones")
    v.left:SetPoint("TOPLEFT")
    v.left:SetPoint("BOTTOMLEFT")
    v.left:SetWidth(250)
    v.filter = Style.Button(v.left.content, "", 170, function()
        state.zoneFilter = PageOpt("zones") == "all" and "level" or "all"
        PageOpt("zones", state.zoneFilter == "all" and "all" or "level")
        UI.Refresh()
    end, "Zones for your level, or every zone (a tool of this page).", { small = true })
    v.filter:SetPoint("TOPLEFT", 2, -2)
    Style.AttachDropdown(v.filter, function()
        return Style.ChoiceItems(ZONE_FILTERS, PageOpt("zones") == "all" and "all" or "level", function(key)
            PageOpt("zones", key)
            UI.Refresh()
        end)
    end)
    local lh = CreateFrame("Frame", nil, v.left.content)
    lh:SetPoint("TOPLEFT", 0, -24)
    lh:SetPoint("BOTTOMRIGHT")
    v.zones = Style.List(lh, { colWidths = { 44, 26 },
        itemKey = function(item) return item.zoneId end,
        onClick = function(item) if item.zoneId then state.zone = item.zoneId UI.Refresh() end end })
    v.right = CreateFrame("Frame", nil, v)
    v.right:SetPoint("TOPLEFT", v.left, "TOPRIGHT", GAP, 0)
    v.right:SetPoint("BOTTOMRIGHT")
    v.name = Style.Text(v.right, "title")
    v.name:SetPoint("TOPLEFT", 0, -2)
    v.sub = Style.Text(v.right, "meta")
    v.sub:SetPoint("LEFT", v.name, "RIGHT", 10, 0)
    v.here = Style.Tag(v.right)
    v.here:SetPoint("LEFT", v.sub, "RIGHT", 8, 0)
    v.upLabel = Style.Text(v.right, "body", "RIGHT")
    v.up = Style.Switch(v.right, nil, { "Upgrades only", "Not yet: " .. ns.NAME .. " does not know your gains (?) until the simulator arrives in the next version." })
    v.up:SetScript("OnClick", function() end)
    v.up:SetPoint("TOPRIGHT", 0, -4)
    v.upLabel:SetPoint("RIGHT", v.up, "LEFT", -6, 0)
    v.upLabel:SetText(HEX.dim .. "Upgrades only|r")
    v.usable, v.usableLabel = UI.UsableSwitch(v.right, v.upLabel)
    v.sides, v.sidesLabel = UI.SidesSwitch(v.right, v.usableLabel)
    local holder = CreateFrame("Frame", nil, v.right)
    holder:SetPoint("TOPLEFT", 0, -26)
    holder:SetPoint("BOTTOMRIGHT")
    v.scroll = Scroller(holder)
    v.scroll.onView = LoadVisible

    function v:Footer() return "The number by a zone: rares " .. ns.NAME .. " knows there. Chances are the Classic database's; seen = from your own loot windows." end

    function v:Refresh()
        local level = PlayerLevel()
        local all = PageOpt("zones") == "all" or not level
        self.filter:SetLabel((all and "All zones" or "Zones for my level") .. "  >")
        local here = ZoneHere()
        local rows, ids = {}, {}
        for _, z in ipairs(List("Zones")) do
            local fits = level and z.minLevel and level >= z.minLevel - 2 and level <= (z.maxLevel or z.minLevel) + 2
            if all or fits or z.id == here or z.id == state.zone then
                ids[#ids + 1] = z.id
                rows[#rows + 1] = { zoneId = z.id, selected = z.id == state.zone,
                    text = HEX.white .. z.name .. "|r" .. (z.id == here and ("  " .. Style.TagText("here", "accent")) or ""),
                    cols = { z.minLevel and Band(z.minLevel, z.maxLevel) or Unknown("?"), Muted(tostring(z.rares or 0)) },
                    tooltip = function(owner) ns.Tooltip.Text(owner, { z.name, "Level " .. Band(z.minLevel, z.maxLevel),
                        Plural(z.rares or 0, "rare") .. " " .. ns.NAME .. " knows", z.id == here and "You are here." or nil }) end }
            end
        end
        if not state.zone or not Call("Zone", state.zone) then state.zone = here or ids[1] end
        for _, r in ipairs(rows) do r.selected = r.zoneId == state.zone end
        self.zones:SetItems(#rows > 0 and rows or { { text = Muted("No zone known.") } })
        local z = state.zone and Call("Zone", state.zone)
        local s = self.scroll
        s:Begin()
        if not z then
            self.name:SetText("")
            self.sub:SetText("")
            self.here:Hide()
            Note(s, Muted("Pick a zone."))
            s:End()
            return
        end
        local rares, mobs, quests = List("Rares", z.id), List("Mobs", z.id), List("Quests", z.id)
        local usableOnly = UI.UsableOnly()
        self.usable:SetOn(usableOnly)
        self.sides:Sync()
        self.hidden = 0
        self.name:SetText(z.name)
        self.sub:SetText(Muted("Level " .. Band(z.minLevel, z.maxLevel) .. "  ·  " .. Plural(#rares, "rare") .. "  ·  "
            .. Plural(#mobs, "mob") .. "  ·  " .. Plural(#quests, "quest") .. " with gear"))
        self.here:SetShown(z.id == here)
        if z.id == here then self.here:Set("you are here", "accent", false) end
        -- One rare's whole drop list ("+N more drops" on its card).
        local rare = state.rare and Call("Creature", state.rare)
        if rare and (rare.zone == z.id or not rare.zone) then
            local back = s:Take("link", function(p)
                return Style.Button(p, "", 160, function() UI.ShowRare(nil) end, "Back to the zone.", { small = true })
            end)
            back:SetLabel("< " .. tostring(z.name))
            s:Put(back, 22, 0, 160)
            s:Gap(6)
            local rows3 = DropList("rare", rare.id)
            if usableOnly then rows3 = UI.UsableRows(rows3, self) end
            local h = s:Take("boss", MakeBossHead)
            h.portrait:Set(rare.display, rare.level)
            h.name:SetText(HEX.white .. tostring(rare.name) .. "|r  " .. Style.TagText("RARE", "compare"))
            h.sub:SetText(Muted("Level " .. Band(rare.minLevel, rare.maxLevel) .. "  ·  " .. Plural(#(rare.camps or {}), "camp") .. "  ·  " .. CountText(rows3)))
            h.right:SetText("")
            h.creature, h.zoneId = rare, z.id
            h.btn:Show()
            local why = #(rare.camps or {}) == 0 and ns.NAME .. " knows no camp for it" or (InCombat() and "not in combat") or nil
            h.btn:SetEnabled(why == nil, why)
            local marked = Marked(rare)
            h.marked:SetShown(marked)
            if marked then h.marked:Set("marked", "accent", false) end
            s:Put(h, 42)
            for _, row in ipairs(rows3) do
                Drop(s, { item = row.item, chance = row.chance, from = row.from, kind = row.kind, side = row.side, checkUse = true }, 8)
            end
            s:End()
            return
        end
        state.rare = nil
        Title(s, "Rares to hunt", tostring(#rares))
        if #rares == 0 then Note(s, Muted("None known.")) end
        local dropsOf = {}
        for i, cr in ipairs(rares) do
            dropsOf[i] = DropList("rare", cr.id)
            if usableOnly then dropsOf[i] = UI.UsableRows(dropsOf[i], self) end
        end
        Grid(s, "rare", MakeRareCard, #rares, 230, function(k) return RareHeight(rares[k], dropsOf[k]) end,
            function(f, k) FillRareCard(f, rares[k], dropsOf[k]) end)
        Title(s, "Mobs worth killing", tostring(#mobs))
        if #mobs == 0 then Note(s, Muted("None known.")) end
        for _, cr in ipairs(mobs) do
            local rows2 = DropList("mob", cr.id)
            if usableOnly then rows2 = UI.UsableRows(rows2, self) end
            local h = s:Take("boss", MakeBossHead)
            h.portrait:Set(cr.display, cr.level)
            h.name:SetText(HEX.white .. tostring(cr.name) .. "|r")
            local camps = #(cr.camps or {})
            h.sub:SetText(Muted("Level " .. Band(cr.minLevel, cr.maxLevel) .. "  ·  " .. Plural(camps, "camp") .. "  ·  " .. CountText(rows2)))
            h.right:SetText("")
            h.creature, h.zoneId = cr, z.id
            h.btn:Show()
            local why = camps == 0 and ns.NAME .. " knows no camp for it" or (InCombat() and "not in combat") or nil
            h.btn:SetEnabled(why == nil, why)
            local marked = Marked(cr)
            h.marked:SetShown(marked)
            if marked then h.marked:Set("marked", "accent", false) end
            s:Put(h, 42)
            for _, row in ipairs(rows2) do Drop(s, row, 8) end
            s:Gap(6)
        end
        SharedLine(s, z.id)
        Title(s, "Quests with gear", Plural(#quests, "quest"))
        if #quests == 0 then Note(s, Muted("None known.")) end
        for _, q in ipairs(quests) do QuestRow(s, q) end
        s:End()
    end
    return v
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
                    local g = group("z" .. best.zone, "zone", best.zone, z and z.name or "?", z and z.minLevel)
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
        if C_Timer and C_Timer.After then C_Timer.After(0, function() if UI.IsShown() then UI.Refresh() end end) end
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

local function WishRow(r)
    local info = ItemShown(r.item)
    local seen = r.from and SeenText(r.item, r.from)
    local chance = (r.reward == "choice" and Muted("pick one")) or (r.reward == "reward" and Muted("reward"))
        or (r.reward == "crafted" and Muted("crafted")) or (r.reward == "vendor" and Muted("vendor"))
        or (r.reward == "world" and Muted("world drop")) or (r.reward == "none" and Unknown("?")) or ChanceText(r.chance)
    return { itemId = r.item, loaded = info.loaded, icon = info.icon, link = info.link or (QualityHex(info.quality) .. "x"),
        label = tostring(r.label or ""), text = info.name, search = info.plain,
        cols = { GainCell(r.item), seen and Muted(seen) or Muted("-"), chance },
        tooltip = function(owner) ItemTip(owner, r.item, { { "From: " .. tostring(r.label or "?") }, { "Gain for you: " .. GainText(r.item) } }) end }
end

local function BuildWishlist(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.left = Style.Card(v, "Where to go")
    v.left:SetPoint("TOPLEFT")
    v.left:SetPoint("BOTTOMLEFT")
    v.left:SetWidth(250)
    local lh = CreateFrame("Frame", nil, v.left.content)
    lh:SetPoint("TOPLEFT")
    lh:SetPoint("BOTTOMRIGHT", 0, 28)
    v.where = Style.List(lh, { colWidths = { 28 },
        itemKey = function(item) return item.groupKey end,
        onClick = function(item)
            if item.kind == "instance" then UI.ShowInstance(item.id)
            elseif item.kind == "zone" then UI.ShowZone(item.id) end
        end })
    v.clear = Style.Button(v.left.content, "Clear wishlist...", 130, function() UI.ClearWishlist(false) end,
        "Takes every item off your wishlist. Asks first.", { kind = "danger", small = true })
    v.clear:SetPoint("BOTTOMLEFT", 4, 4)
    v.right = Style.Card(v, "Wishlist")
    v.right:SetPoint("TOPLEFT", v.left, "TOPRIGHT", GAP, 0)
    v.right:SetPoint("BOTTOMRIGHT")
    v.note = Style.Text(v.right.content, "meta")
    v.note:SetPoint("TOPLEFT", 6, -4)
    v.note:SetPoint("RIGHT", -6, 0)
    v.note:SetText(Muted("When one of these shows in a loot window or a roll, " .. ns.NAME .. " says so once, through your alert settings. It never rolls or loots."))
    local rh = CreateFrame("Frame", nil, v.right.content)
    rh:SetPoint("TOPLEFT", 0, -22)
    rh:SetPoint("BOTTOMRIGHT")
    v.items = WantDrawn(Style.List(rh, { labelWidth = 150, colWidths = { 40, 76, 58 },
        columns = { name = "Item", label = "From", "Gain", "Seen", "Chance" },
        itemKey = function(item) return item.itemId end,
        onClick = function(item) if item.itemId then UI.ShowItem(item.itemId) end end,
        menu = function(item, row) return item.itemId and Call("ItemMenu", row, item.itemId) or nil end }))
    v.empty = Style.Text(v.right.content, "body", "CENTER")
    if v.empty.SetWordWrap then v.empty:SetWordWrap(true) end
    v.empty:SetPoint("TOPLEFT", 20, -60)
    v.empty:SetPoint("RIGHT", -20, 0)

    function v:Footer() return "Grouped by where each item drops best. Chances are the Classic database's; ? = unknown." end

    function v:Refresh()
        local w = WishDataSoon()
        if not w then
            self.items:SetItems({ { text = Muted("Sorting your wishlist by where each item drops...") } })
            self.where:SetItems({})
            return
        end
        local n = #w.wishes
        self.right.title:SetText(Plural(n, "item"))
        self.right.sub:SetText(n > 0 and ("from " .. Plural(w.sources, "source")) or "")
        self.clear:SetEnabled(n > 0, "the wishlist is empty")
        local where = {}
        for _, g in ipairs(w.groups) do
            if g.kind == "instance" or g.kind == "zone" then
                local tip = g.kind == "instance" and "Click: the instance in the Journal." or "Click: the zone in Open world."
                where[#where + 1] = { groupKey = g.key, kind = g.kind, id = g.id,
                    text = HEX.white .. tostring(g.name) .. "|r" .. (g.level and Muted("  " .. g.level .. "+") or ""),
                    cols = { tostring(#g.rows) }, tooltip = function(owner) ns.Tooltip.Text(owner, { tostring(g.name), Plural(#g.rows, "wished item"), tip }) end }
            end
        end
        self.where:SetItems(#where > 0 and where or { { text = Muted(n > 0 and "No place to go: see the list." or "Nothing yet.") } })
        local empty = n == 0
        self.items:SetShown(not empty)
        self.note:SetShown(not empty)
        self.empty:SetShown(empty)
        if empty then
            self.empty:SetText(Muted("Your wishlist is empty.\n\nAdd an item with the star on any drop, or right-click an item: "
                .. "Add to wishlist. Or type " .. ns.Cmd.Text("loot", "wish add <item>") .. "."))
            self.items:SetItems({})
            return
        end
        -- Rows are made when drawn (a wishlist can hold hundreds): headers now,
        -- each item's row when it scrolls into view.
        local rows = {}
        for _, g in ipairs(w.groups) do
            rows[#rows + 1] = { header = true, text = tostring(g.name) .. (g.level and Muted("  level " .. g.level .. "+") or "") }
            for _, r in ipairs(g.rows) do
                rows[#rows + 1] = Data.Row(WishRow, r, { itemId = r.item, label = tostring(r.label or "") })
            end
        end
        self.items:SetItems(rows)
    end
    return v
end

---------------------------------------------------------------------------
-- Search: the title-bar box, its instant results, the results view
---------------------------------------------------------------------------
local KIND_LABEL = { instance = "Dungeon", zone = "Zone", boss = "Boss", quest = "Quest", item = "Item" }
local RESULT_CHIPS = { { key = "all", label = "All" }, { key = "instance", label = "Instances" }, { key = "boss", label = "Bosses" },
    { key = "quest", label = "Quests" }, { key = "zone", label = "Zones" }, { key = "item", label = "Items" } }

-- Opens what a result names: an instance or zone, a boss's instance (a rare's zone), a quest's place, an item.
function UI.OpenResult(r)
    if type(r) ~= "table" then return false end
    UI.CloseQuick()
    if r.kind == "instance" then return UI.ShowInstance(r.id)
    elseif r.kind == "zone" then return UI.ShowZone(r.id)
    elseif r.kind == "item" then return UI.ShowItem(r.id)
    elseif r.kind == "boss" then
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
local KIND_RANK = { instance = 1, zone = 2, boss = 3, quest = 4, item = 5 }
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
        if C_Timer and C_Timer.After then C_Timer.After(0, function() if done then done() end end) end
    end)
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
        local s = idx.lower[i]
        local at = find(s, q, 1, true)
        if at then
            local k = idx.kind[i]
            counts[k] = (counts[k] or 0) + 1
            counts.all = counts.all + 1
            if not kind or kind == "all" or k == kind or (kind == "place" and PLACE[k]) then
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
                            local g = PLACE[k] and "place" or k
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

local function ResultRow(r)
    local row = { result = r, key = r.kind .. ":" .. tostring(r.id), label = KIND_LABEL[r.kind] or r.kind }
    if r.kind == "item" then
        local info = ItemShown(r.id)
        row.itemId, row.loaded = r.id, info.loaded
        row.icon = info.icon
        row.link = info.link or (QualityHex(info.quality) .. "x")
        row.text = (info.plain and info.name or HEX.white .. tostring(r.label) .. "|r") .. (info.sub ~= "" and info.sub and Muted("  " .. info.sub) or "")
        row.cols = { GainCell(r.id) }
        row.tooltip = function(owner) ItemTip(owner, r.id) end
    else
        row.text = HEX.white .. tostring(r.label) .. "|r" .. (r.sub and Muted("  " .. tostring(r.sub)) or "")
        row.cols = { "" }
    end
    return row
end

local function BuildResults(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()
    v.back = Style.Button(v, "< Back", 70, function() UI.CloseResults() end, "Back to the tab.", { small = true })
    v.back:SetPoint("TOPLEFT", 0, 0)
    v.what = Style.Text(v, "body")
    v.what:SetPoint("LEFT", v.back, "RIGHT", 10, 0)
    v.chips = Style.Chips(v, RESULT_CHIPS, function(key)
        state.chip = key
        UI.Refresh()
    end)
    v.chips:SetPoint("TOPLEFT", 0, -26)
    local holder = CreateFrame("Frame", nil, v)
    holder:SetPoint("TOPLEFT", 0, -52)
    holder:SetPoint("BOTTOMRIGHT")
    v.list = WantDrawn(Style.List(holder, { labelWidth = 60, colWidths = { 40 }, columns = { name = "Name", label = "Kind", "Gain" },
        itemKey = function(item) return item.key end,
        onClick = function(item) if item.result then UI.OpenResult(item.result) end end,
        menu = function(item, row) return item.result and item.result.kind == "item" and Call("ItemMenu", row, item.result.id) or nil end }))

    function v:Footer() return "Strictly a search: type in the box above. Places open in the Journal or Open world, items beside the list." end

    function v:Refresh()
        local text = state.find or ""
        self.chips:Select(state.chip)
        self.what:SetText(text ~= "" and ("Results for " .. White("\"" .. text .. "\"")) or Muted("Type in the search box."))
        if text:gsub("%s", "") == "" then
            for _, c in ipairs(RESULT_CHIPS) do self.chips:SetCount(c.key, nil) end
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
        local found, counts = UI.SearchTop(text, 300, state.chip)
        for _, c in ipairs(RESULT_CHIPS) do self.chips:SetCount(c.key, counts[c.key] or 0) end
        -- Rows are made when drawn.
        local rows = {}
        for _, r in ipairs(found) do
            rows[#rows + 1] = Data.Row(ResultRow, r, { key = r.kind .. ":" .. tostring(r.id), result = r,
                itemId = r.kind == "item" and r.id or nil })
        end
        self.list:SetItems(#rows > 0 and rows or { { text = Muted("Nothing by that name.") } })
    end
    return v
end

-- The instant results under the box: a few per kind, then "Show all".
local quick
local QUICK_PER = 3

local function BuildQuick()
    quick = CreateFrame("Frame", ns.FRAME .. "LootSearchResults", UIParent)
    quick:SetFrameStrata("FULLSCREEN_DIALOG")
    quick:SetClampedToScreen(true)
    quick:EnableMouse(true)
    quick:SetSize(380, 200)
    Style.Surface(quick, "menu")
    quick.holder = CreateFrame("Frame", nil, quick)
    quick.holder:SetPoint("TOPLEFT", 3, -3)
    quick.holder:SetPoint("BOTTOMRIGHT", -3, 3)
    quick.list = WantDrawn(Style.List(quick.holder, { labelWidth = 52, fallbackRows = 14,
        itemKey = function(item) return item.key end,
        onClick = function(item)
            if item.showAll then UI.ShowAll()
            elseif item.result then UI.OpenResult(item.result) end
        end }))
    quick:SetScript("OnUpdate", function(self)
        if not (frame and frame:IsShown()) then self:Hide() end
    end)
    quick:Hide()
    if UISpecialFrames then table.insert(UISpecialFrames, ns.FRAME .. "LootSearchResults") end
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
    local ORDER = { { "Places", "place" }, { "Bosses", "boss" }, { "Quests", "quest" }, { "Items", "item" } }
    for _, o in ipairs(ORDER) do
        local n = 0
        for _, r in ipairs(found) do
            if (PLACE[r.kind] and "place" or r.kind) == o[2] then
                n = n + 1
                if n == 1 then rows[#rows + 1] = { header = true, text = o[1] } end
                rows[#rows + 1] = ResultRow(r)
            end
        end
    end
    rows[#rows + 1] = { key = "showall", showAll = true, text = HEX.accent .. "Show all " .. total .. "  >|r" }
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
    quick:SetHeight(math.min(#rows, 14) * Style.ROW + 6)
    quick.list.visible = math.min(#rows, 14)
    quick.list.offset = 0
    quick:Show()
    quick.list:SetItems(rows)
end
UI.ShowQuick = ShowQuick

local function OnSearchText(text)
    state.typed = text or ""
    if not (frame and frame.search) then return end
    if state.typed:gsub("%s", "") == "" then UI.CloseQuick() return end
    typedSerial = typedSerial + 1
    local mine = typedSerial
    if not (C_Timer and C_Timer.After) then ShowQuick() return end
    C_Timer.After(SEARCH_DELAY, function() if mine == typedSerial then ShowQuick() end end)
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
            row.text = White("Random world drop") .. Muted("  mobs level " .. tostring(src.minLevel) .. "-" .. tostring(src.maxLevel) .. " anywhere")
                .. (sideName and Muted("  ·  " .. sideName .. " loot") or "")
            row.cols = { Unknown("?") }
            row.tooltip = function(owner) ns.Tooltip.Text(owner, { "Random world drop", "Any creature of level "
                .. tostring(src.minLevel) .. "-" .. tostring(src.maxLevel) .. " can drop it (Classic world-drop tables). "
                .. "The chance per kill is tiny and not listed (?)." }) end
        elseif src.kind == "vendor" then
            local place = src.zone and Call("Zone", src.zone)
            row.label = "Vendor"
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
            row.text = White("Shared drop in " .. (place and place.name or "?")) .. Muted("  rare, many creatures there")
            row.cols = { ChanceText(src.chance, true) }
            row.open = function()
                if src.instance then UI.ShowInstance(src.instance) elseif src.zone then UI.ShowZone(src.zone) end
            end
        elseif src.kind == "crafted" then
            row.label = "Crafted"
            row.text = White(src.name or "?") .. Muted("  " .. tostring(src.profession or "?") .. (src.skill and (" " .. src.skill) or ""))
            row.cols = { "" }
        else
            row.label = KIND_WORD[src.kind] and (src.kind:sub(1, 1):upper() .. src.kind:sub(2)) or "Drop"
            local place = src.instance and Call("Instance", src.instance) or (src.zone and Call("Zone", src.zone))
            row.text = White(src.name or "?") .. (place and Muted("  " .. place.name) or "")
            local seen = SeenText(id, src.id)
            row.cols = { ChanceText(src.chance, true) .. (seen and Muted("  " .. seen) or "") }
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
-- index is read once in the background (a step per line) and then kept up to
-- date from what changed: only the open group's log grows, and past Groups'
-- cap it drops its oldest lines. A closed group never changes; when one goes
-- (deleted, cleaned up, past the group cap) the index is read again in the
-- background. Until it lands the line says "?"; a read that failed says "?"
-- too and is tried again once the groups data changes. Groups' loot lines are
-- read as Groups.Loot decodes them (fields 1 and 3 of the packed line).
-- One block: its locals stay out of the file's main chunk (Lua's 200 limit).
local GroupsSeen, SeenForget
do
local SEEN_SMALL = 100      -- a history this small is read in the redraw
local SEEN_INLINE = 40      -- new lines read in one redraw, all groups together; more: the background
local SEEN_SLICE = 1        -- ms of the background read per frame (Data's slice is 2: margin under the 4 ms rule)
local SEEN_JOB = "memo:lootui:groupsSeen"
local seenState, seenGen = nil, 0
local seenStarted, seenEnded, seenFailedAt = 0, 0, nil

-- A group's loot lines (nil: none). Anything else is data this cannot read:
-- an error, so the line says "?" rather than a count that leaves it out.
local function SeenList(s)
    local list = s.loot
    if list ~= nil and type(list) ~= "table" then error("groups: a loot log that is not a list", 0) end
    return list
end

-- Data.Step, and a pause once this frame's share is used: the slice ends
-- well under the rule even with the frame's other work.
local seenFrame, seenSliceAt
local function SeenStep()
    local t = Data.InJob() and Data.Clock()
    if t then
        local now = GetTime()
        if seenFrame ~= now then
            seenFrame, seenSliceAt = now, t
        elseif t - seenSliceAt >= SEEN_SLICE then
            seenFrame = nil
            Data.Pause()
            return
        end
    end
    Data.Step()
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

-- The background read (Data.Step per line). The open group's lines are taken
-- as they are when it gets there: they may change while this walks.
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
                SeenStep()
            end
        else
            for i = 1, n do
                local id, t = SeenLine(list[i])
                if id then
                    SeenCount(st.idx, id, t)
                    SeenCloseLast(st, id, t)
                end
                SeenStep()
            end
            SeenClosed(st, s, list, n)
        end
        SeenStep()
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

-- After an error reading it: nothing kept is used again.
function SeenForget() seenState, seenGen = nil, seenGen + 1 end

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
    if seenStarted ~= seenEnded and not Data.Queued(SEEN_JOB) then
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
        st = Data.Later("lootui:groupsSeen", seenGen, SeenBuild, nil, nil, {})
        if not st then return nil, "reading" end
        -- Built a while ago: brought up to now (or read again).
        if st.v ~= Data.Version("groups") and not SeenSync(st) then
            seenGen = seenGen + 1
            Data.Later("lootui:groupsSeen", seenGen, SeenBuild, nil, nil, {})
            return nil, "reading"
        end
    end
    seenState = st
    return st.idx
end
end
UI.GroupsSeen = GroupsSeen

function UI.OtherPages(id)
    local lines = {}
    local ok, index, why = pcall(GroupsSeen)
    if not ok then
        -- The groups data cannot be read (now): "?", never the count from before.
        ns.SafeCall(error, "groups seen: " .. tostring(index), 0)
        SeenForget()
        index, why = nil, "failed"
    end
    local seen = index and index[id]
    if not index then
        lines[#lines + 1] = "Seen in your groups: " .. Unknown("?")
            .. Muted(why == "failed" and "  (could not read your group history)" or "  (reading your group history)")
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

local function BuildPane(parent)
    local p = CreateFrame("Frame", nil, parent)
    p.bg = Style.Texture(p, "BACKGROUND", COLORS.raise)
    p.bg:SetAllPoints()
    Style.Border(p, COLORS.cardBorder)
    p.back = Style.Button(p, "< Back", 70, function() UI.CloseItem() end, "Closes the item.", { small = true })
    p.back:SetPoint("TOPLEFT", 8, -8)
    p.head = CreateFrame("Button", nil, p)
    p.head:SetPoint("TOPLEFT", 8, -34)
    p.head:SetPoint("TOPRIGHT", -8, -34)
    p.head:SetHeight(40)
    p.head:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    p.iconBorder, p.icon = Style.IconFrame(p.head, 36)
    p.iconBorder:SetPoint("LEFT", 0, 0)
    p.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    p.name = Style.Text(p.head, "cardTitle")
    if p.name.SetWordWrap then p.name:SetWordWrap(true) end
    p.name:SetPoint("TOPLEFT", p.iconBorder, "TOPRIGHT", 8, 0)
    p.name:SetPoint("RIGHT", 0, 0)
    p.type = Style.Text(p.head, "meta")
    p.type:SetPoint("BOTTOMLEFT", p.iconBorder, "BOTTOMRIGHT", 8, 0)
    p.type:SetPoint("RIGHT", 0, 0)
    p.head:SetScript("OnClick", function(self, button)
        if not state.item then return end
        if button == "RightButton" then ItemMenu(self, state.item) end
    end)
    p.head:SetScript("OnEnter", function(self) if state.item then ItemTip(self, state.item) end end)
    p.head:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
    p.wish = Style.Button(p, "Add to wishlist", 128, function()
        if state.item then ToggleWish(state.item) UI.Refresh() end
    end, ns.NAME .. " tells you once when it drops. It never rolls or loots.", { small = true })
    p.wish:SetPoint("TOPLEFT", 8, -82)
    p.tryon = Style.Button(p, "Try on", 80, function()
        if state.preview and state.preview == state.item then state.preview = nil UI.Refresh() return end
        UI.TryOn(state.item)
    end, "Your character wearing this item, here in the pane. Never in combat; nothing is equipped.", { small = true })
    p.tryon:SetPoint("LEFT", p.wish, "RIGHT", 6, 0)
    p.ah = Style.Button(p, "Search AH", 110, function() UI.SearchAH(state.item) end,
        "One search for this item in the Auction House window, per click.", { kind = "send", small = true })
    p.ah:SetPoint("LEFT", p.tryon, "RIGHT", 6, 0)
    p.fromTitle = Style.Text(p, "label")
    p.fromTitle:SetPoint("TOPLEFT", 8, -110)
    p.fromTitle:SetText("WHERE IT COMES FROM")
    p.fromTitle:SetTextColor(COLORS.brass[1], COLORS.brass[2], COLORS.brass[3])
    local holder = CreateFrame("Frame", nil, p)
    holder:SetPoint("TOPLEFT", 4, -126)
    holder:SetPoint("BOTTOMRIGHT", -4, 132)
    p.sourcesHolder = holder
    p.sources = Style.List(holder, { labelWidth = 46, colWidths = { 110 },
        itemKey = function(item) return item.key end,
        onClick = function(item) if item.open then item.open() end end })
    -- Try on: TALOD's own preview of your character wearing the item, in
    -- place of the source list (no game panel opened; never in combat).
    p.model = CreateFrame("DressUpModel", nil, p)
    p.model:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
    p.model:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)
    p.model:Hide()
    p.facts = Style.Text(p, "body")
    if p.facts.SetWordWrap then p.facts:SetWordWrap(true) end
    p.facts:SetJustifyV("TOP")
    p.facts:SetPoint("BOTTOMLEFT", 8, 30)
    p.facts:SetPoint("RIGHT", -8, 0)
    p.facts:SetHeight(98)
    -- Gear: Enhance lists what fits this item's slot.
    p.enhance = Style.Button(p, "Enhance  >", 100, function()
        if ns.Nav and ns.Nav.Go then ns.Nav.Go("gear", "enhance") end
    end, "Gear > Enhance: enchants and kits that fit your gear.", { small = true })
    p.enhance:SetPoint("BOTTOMLEFT", 8, 6)

    function p:Fill(id)
        local info = ItemShown(id)
        Want(id, info.it)
        self.icon:SetTexture(info.icon)
        self.iconBorder:SetColorTexture(Style.QualityColor(QualityHex(info.quality) .. "x"))
        self.name:SetText(info.loaded and info.name or (info.plain and (info.name .. "  " .. Style.TagText("loading", "unknown")) or Unknown("?")))
        local parts = {}
        if info.sub and info.sub ~= "" then parts[#parts + 1] = info.sub end
        if info.reqLevel then parts[#parts + 1] = "level " .. info.reqLevel end
        self.type:SetText(Muted(#parts > 0 and table.concat(parts, "  ·  ") or "?"))
        self.wish:SetLabel(Wished(id) and "On your wishlist" or "Add to wishlist")
        self.wish:SetOn(Wished(id))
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
        local gear = info.slot and not NOT_GEAR[info.slot]
        self.enhance:SetShown(gear and ns.Enhance ~= nil and ns.Nav ~= nil and true or false)
        local why = AHWhy()
        self.ah:SetEnabled(why == nil, why)
        self.sources:SetItems(SourceRows(id))
        local seen = Call("Seen", id)
        local lines = { "Gain for you: " .. GainText(id) .. Muted("  (the simulator comes in the next version)") }
        lines[#lines + 1] = "You saw it drop: " .. UI.SeenCountText(seen)
        for _, l in ipairs(UI.OtherPages(id)) do lines[#lines + 1] = l end
        lines[#lines + 1] = Muted("Chances are the Classic database's. What you saw is counted from your own loot windows.")
        if not info.loaded then lines[#lines + 1] = Muted("Name and type from " .. ns.NAME .. "'s data until the game loads the item.") end
        self.facts:SetText(table.concat(lines, "\n"))
    end
    return p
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
    frame.tabs:Select(cur)
    local n = #List("Wishes")
    frame.tabs:SetTag("wishlist", n > 0 and tostring(n) or nil, "plain")
end
UI.TabKeys = function() return frame and frame.tabSig or "" end

local function Build()
    frame = Style.Window(ns.FRAME .. "LootWindow", "Loot", nil, nil, { nav = "loot", settings = "loot", section = "Character" })
    local top = Style.M.titleBar + 10
    -- The Loot search in the title bar.
    frame.search = Style.SearchBox(frame, function(text)
        if not state.settingText then OnSearchText(text) end
    end, "Search items, bosses, quests, places")
    frame.search:SetWidth(260)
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
    frame.header:Add(frame.search)

    frame.tabHolder = CreateFrame("Frame", nil, frame)
    frame.tabHolder:SetPoint("TOPLEFT", PAD, -top)
    frame.tabHolder:SetPoint("TOPRIGHT", -PAD, -top)
    frame.tabHolder:SetHeight(26)
    frame.viewSwitch = {}
    for tab, defs in pairs(VIEWS) do
        local sw = Style.Views(frame.tabHolder, defs, function(key)
            if tab == "foryou" then UI.ShowPage("foryou", key == "upgrades" and "All upgrades" or "Overview")
            else UI.ShowPage("journal", key == "raid" and "Raids" or "Dungeons", { grid = true }) end
        end)
        sw:SetPoint("TOPRIGHT", 0, -3)
        sw:Hide()
        frame.viewSwitch[tab] = sw
    end
    local line = Style.HLine(frame)
    line:SetPoint("TOPLEFT", PAD, -(top + 26))
    line:SetPoint("TOPRIGHT", -PAD, -(top + 26))

    -- The first-visit hint strip (one per tab, the same strip as Home's notice).
    frame.hint = Style.Notice(nil, nil, { flat = true, parent = frame, width = 560, tone = "accent" })
    frame.hint:SetPoint("TOPLEFT", PAD, -(top + 34))
    frame.hint:SetPoint("RIGHT", -PAD, 0)
    frame.hint:Hide()

    frame.body = CreateFrame("Frame", nil, frame)
    frame.content = CreateFrame("Frame", nil, frame.body)
    views.overview = BuildOverview(frame.content)
    views.upgrades = BuildUpgrades(frame.content)
    views.journal = BuildJournal(frame.content)
    views.instance = BuildInstance(frame.content)
    views.world = BuildWorld(frame.content)
    views.wishlist = BuildWishlist(frame.content)
    views.results = BuildResults(frame.content)
    frame.pane = BuildPane(frame.body)
    frame.pane:Hide()

    frame.footer = Style.Text(frame, "GameFontDisableSmall")
    frame.footer:SetPoint("BOTTOMLEFT", PAD + 2, 12)
    frame.footer:SetPoint("RIGHT", -PAD - 20, 0)
    frame:HookScript("OnShow", function()
        UI.Refresh()
    end)
    frame:HookScript("OnHide", function(self) self.everShown = nil UI.CloseQuick() end)
end

local function PlaceBody(hintH)
    local top = Style.M.titleBar + 10 + 34 + (hintH > 0 and (hintH + 8) or 0)
    frame.body:ClearAllPoints()
    frame.body:SetPoint("TOPLEFT", PAD, -top)
    frame.body:SetPoint("BOTTOMRIGHT", -PAD, 30)
    frame.content:ClearAllPoints()
    frame.content:SetPoint("TOPLEFT")
    frame.content:SetPoint("BOTTOMLEFT")
    if frame.pane:IsShown() then
        local w = math.min(PANE_W, math.max(220, math.floor((frame.body:GetWidth() or 800) * 0.42)))
        frame.pane:ClearAllPoints()
        frame.pane:SetPoint("TOPRIGHT")
        frame.pane:SetPoint("BOTTOMRIGHT")
        frame.pane:SetWidth(w)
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
    frame.hint:Set({ headline = h[1], sub = h[2], buttons = { { label = "Got it", width = 90, onClick = function()
        PageOpt("hint:" .. tab, true)
        UI.Refresh()
    end, tooltip = "Hides this note on this tab." } } })
    frame.hint:Show()
    return frame.hint:GetHeight() or 60
end

function UI.Refresh()
    if not frame or not frame:IsShown() then return end
    if not views[state.view] then state.view = "overview" end
    local tab = CurrentTab()
    LayoutTabs()
    for key, sw in pairs(frame.viewSwitch) do
        local on = key == tab and state.view ~= "results" and state.view ~= "instance"
        sw:SetShown(on)
        if on then sw:Select(key == "foryou" and state.view or state.kind) end
    end
    frame.pane:SetShown(state.item ~= nil)
    PlaceBody(RefreshHint(tab))
    for key, v in pairs(views) do v:SetShown(key == state.view) end
    local v = views[state.view]
    v:Refresh()
    if state.item then frame.pane:Fill(state.item) end
    frame.footer:SetText(v:Footer() or "")
    local st = UI.PageStatus()
    frame:SetStatus(st and st.text or "")
end

---------------------------------------------------------------------------
-- Page contract and opening
---------------------------------------------------------------------------
function UI.Open()
    if not frame then Build() end
    frame.everShown = true
    if frame:IsShown() then UI.Refresh() else frame:Show() end
    return true
end

function UI.ShowItem(id)
    id = ItemIdOf(id)
    if not id then return false end
    state.item = id
    return UI.Open()
end

function UI.CloseItem()
    state.item = nil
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
    state.instance, state.kind, state.view = inst.id, inst.kind == "raid" and "raid" or "dungeon", "instance"
    if frame and frame.pane then frame.pane:Hide() end
    if views.instance then views.instance.scroll:Top() end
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
local TAB_WORD = { foryou = "foryou", ["for"] = "foryou", journal = "journal", dungeons = "journal", raids = "journal",
    world = "world", openworld = "world", rares = "world", wishlist = "wishlist", wish = "wishlist" }
local VIEW_WORD = { overview = "overview", allupgrades = "upgrades", upgrades = "upgrades", dungeons = "dungeon", dungeon = "dungeon",
    raids = "raid", raid = "raid" }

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
    if arg.instance then
        if UI.ShowInstance(arg.instance, arg.wings) then return true end
    end
    if arg.zone then
        if UI.ShowZone(arg.zone) then return true end
    end
    -- Any open of the page inside an instance (lootAutoOpen): the Journal on
    -- it, once per visit, unless the open names something else to show.
    if opening and not (arg.grid or arg.item) and t ~= "journal" and AutoOpen() then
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
function UI.Views() return views end
function UI.PageHidden() return false end

-- Home and the page list.
function UI.PageStatus()
    local st = Call("HomeStatus")
    if type(st) == "table" then return st end
    local n = #List("Wishes")
    return { text = (n > 0 and (Plural(n, "item") .. " on your wishlist  ·  ") or "") .. "upgrades " .. Unknown("?") }
end

Data.Window(UI, { "loot", "lootSeen", "lootItems" })

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function OnEvent(event, ...)
    if event == "GET_ITEM_INFO_RECEIVED" then
        -- success == false: the server has no such item. It stays asked (never
        -- requested again this session) and nothing redraws for it.
        local id, success = ...
        id = tonumber(id)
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
    end
end

ns.RegisterModule("LootUI", {
    init = function() Data.Source("lootItems") end,
    events = { "GET_ITEM_INFO_RECEIVED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "AUCTION_HOUSE_SHOW",
        "AUCTION_HOUSE_CLOSED", "ZONE_CHANGED_NEW_AREA", "PLAYER_LEVEL_UP" },
    onEvent = OnEvent,
})
