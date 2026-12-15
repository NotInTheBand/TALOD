-- Dungeon entrance pins on the world map (LootPins.lua; build spec section 16):
-- the provider is added once and never in combat, pins only on the entrance's
-- zone map, shared entrances merged with a count tag, the wishlist star, the
-- game's atlas or the fallback tile, tooltip lines and tones, clicks and
-- menus, the lit ring, the setting, nothing that touches the map in combat,
-- Classic Era, and the frame cost of a zone change. loot_pins_trace writes the
-- layout trace (tests/trace_loot.py).
local scenarios, T = ...
local check, boot = T.check, T.boot
-- The helpers sit beside this file (a built package, run with --root, has no tests/ of its own).
local HERE = ((debug.getinfo(1, "S").source or ""):gsub(string.char(92), "/"):match("^@(.*)/[^/]+$")) or (ADDON_DIR .. "/tests")
local Layout = dofile(HERE .. "/layout.lua")
local Trace = loadfile(HERE .. "/trace.lua")(Layout)

local function realMs() return os.clock() * 1000 end
local cpuMs = TALOD_CPU_MS or realMs
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "*")) end

local TIRISFAL, WESTFALL, ELWYNN, KALIMDOR = 1420, 1436, 1429, 1414
local SM = { 1891, 1892, 1893, 1894 }

-- The game's world map as far as a data provider sees it, plus counters of
-- every call that would touch the map (TALOD may make none in combat).
local function InstallMap(opts)
    opts = opts or {}
    MOCK.Widget.SetScale = function(self, s) self._scale = s end
    MOCK.Widget.GetScale = function(self) return self._scale or 1 end
    MOCK.mapCalls = { combat = {}, all = {} }
    local function Called(what)
        MOCK.mapCalls.all[what] = (MOCK.mapCalls.all[what] or 0) + 1
        if MOCK.lockdown then MOCK.mapCalls.combat[#MOCK.mapCalls.combat + 1] = what end
    end
    MapCanvasDataProviderMixin = {
        OnAdded = function(self, map) self.owningMap = map end,
        GetMap = function(self) return self.owningMap end,
        RemoveAllData = function() end, RefreshAllData = function() end,
        OnShow = function() end, OnHide = function() end,
        OnMapChanged = function(self) self:RefreshAllData() end,
        OnCanvasScaleChanged = function() end,
    }
    CreateFromMixins = function(...)
        local t = {}
        for i = 1, select("#", ...) do for k, v in pairs((select(i, ...))) do t[k] = v end end
        return t
    end
    local wm = CreateFrame("Frame", "WorldMapFrame", UIParent)
    wm:SetSize(1002, 668)
    wm:SetPoint("CENTER")
    wm:Hide()
    local canvas = CreateFrame("Frame", nil, wm)
    canvas:SetSize(1002, 668)
    canvas:SetPoint("TOPLEFT")
    canvas:SetFrameLevel(10)
    wm.canvasFrame, wm.providers, wm.adds, wm.scale, wm.mapID = canvas, {}, 0, 1, TIRISFAL
    function wm:AddDataProvider(p)
        Called("AddDataProvider")
        self.adds = self.adds + 1
        self.providers[#self.providers + 1] = p
        p:OnAdded(self)
    end
    function wm:GetCanvas() return self.canvasFrame end
    function wm:GetCanvasScale() return self.scale end
    function wm:GetMapID() return self.mapID end
    function wm:SetMapID(id) Called("SetMapID") self:Browse(id) end
    -- The player's own browsing and zooming (the game's code, not TALOD's).
    function wm:Browse(id)
        self.mapID = id
        for _, p in ipairs(self.providers) do p:OnMapChanged() end
    end
    function wm:Zoom(s)
        self.scale = s
        for _, p in ipairs(self.providers) do p:OnCanvasScaleChanged() end
    end
    function wm:GetPinFrameLevelsManager()
        if opts.noLevels then return nil end
        return { GetValidFrameLevel = function(_, name) return name == "PIN_FRAME_LEVEL_DUNGEON_ENTRANCE" and 1500 or nil end }
    end
    wm:HookScript("OnShow", function(self) for _, p in ipairs(self.providers) do p:OnShow() p:RefreshAllData() end end)
    wm:HookScript("OnHide", function(self) for _, p in ipairs(self.providers) do p:OnHide() end end)
    local atlases = { Dungeon = true, Raid = true, ["common-roundhighlight"] = true }
    C_Texture = { GetAtlasInfo = function(name)
        if opts.noAtlas then return nil end
        return atlases[name] and { width = 32, height = 32 } or nil
    end }
    HideUIPanel = function(f) Called("HideUIPanel") f:Hide() end
    ShowUIPanel = function(f) Called("ShowUIPanel") f:Show() end
    ToggleWorldMap = function() Called("ToggleWorldMap") end
    C_Map.OpenWorldMap = function() Called("OpenWorldMap") end
    UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { uiMapID = m, position = { x = x, y = y } } end }
    C_Map.SetUserWaypoint = function(p) MOCK.waypoint = p end
    C_Map.GetUserWaypoint = function() return MOCK.waypoint end
    C_Map.ClearUserWaypoint = function() MOCK.waypoint = nil end
    MOCK.mapNames[TIRISFAL], MOCK.mapNames[WESTFALL] = "Tirisfal Glades", "Westfall"
    return wm
end

local function Boot(iface, opts)
    opts = opts or {}
    debugprofilestop = function() return cpuMs() end
    local ns = boot(iface or 16001, { playerLevel = opts.level or 38, without = opts.without, db = opts.db })
    MOCK.units.player.level = opts.level or 38
    local wm = InstallMap(opts)
    if opts.combat then MOCK.lockdown = true end
    MOCK.FireEvent("PLAYER_LOGIN")
    MOCK.Tick(0.1)
    return ns, wm
end

local function Open(wm, id)
    if not wm:IsShown() then wm:Show() end
    wm:Browse(id)
end

local function PinFor(ns, id)
    for _, b in ipairs(ns.LootPins.Shown()) do
        for _, inst in ipairs(b.group.insts) do if inst.id == id then return b end end
    end
end

-- A recorder on GameTooltip: what the shared tooltip module wrote.
local function RecordTip()
    local lines = {}
    GameTooltip.SetText = function(_, t, r, g, b) lines[#lines + 1] = { kind = "title", text = t, c = { r, g, b } } end
    GameTooltip.AddLine = function(_, t, r, g, b) lines[#lines + 1] = { kind = "line", text = t, c = { r, g, b } } end
    GameTooltip.AddDoubleLine = function(_, l, v, lr, lg, lb, r, g, b)
        lines[#lines + 1] = { kind = "pair", text = l, value = v, c = { r, g, b } }
    end
    return lines
end

---------------------------------------------------------------------------
-- The provider: once, never in combat
---------------------------------------------------------------------------
scenarios.loot_pins_attach_once = function()
    local ns, wm = Boot(16001)
    check(ns.LootPins and ns.LootPins.Attached(), "attached at PLAYER_LOGIN")
    check(wm.adds == 1, "added once, got " .. wm.adds)
    MOCK.FireEvent("PLAYER_LOGIN")
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    MOCK.FireEvent("ADDON_LOADED", "Blizzard_WorldMap")
    ns.LootPins.Attach()
    check(wm.adds == 1, "still once after more logins, combat ends and a direct call: " .. wm.adds)
    check(ns.LootPins.Provider().owningMap == wm, "the provider knows its map")
end

scenarios.loot_pins_attach_combat_deferred = function()
    local ns, wm = Boot(16001, { combat = true })
    check(wm.adds == 0 and not ns.LootPins.Attached(), "nothing added at a login in combat")
    local _, why, deferred = ns.LootPins.Status()
    check(deferred and why:find("combat"), "deferred: " .. tostring(why))
    MOCK.lockdown = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    check(wm.adds == 1 and ns.LootPins.Attached(), "added when combat ended")
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    check(wm.adds == 1, "once")
    check(#MOCK.mapCalls.combat == 0, "no map call in combat")
end

-- 12.x: the game's addon restrictions hold the provider back like combat.
-- A restriction function that cannot be read never keeps the provider out.
scenarios.loot_pins_restriction_unreadable = function()
    local ns = boot(16001, { playerLevel = 38 })
    local wm = InstallMap()
    C_RestrictedActions = { IsAddOnRestrictionActive = function() error("needs an argument") end }
    MOCK.FireEvent("PLAYER_LOGIN")
    check(wm.adds == 1 and ns.LootPins.Attached(), "attached out of combat although the answer is unreadable")
    C_RestrictedActions = nil
end

scenarios.loot_pins_restricted_actions = function()
    local ns = boot(16001, { playerLevel = 38 })
    local wm = InstallMap()
    local held = true
    C_RestrictedActions = { IsAddOnRestrictionActive = function() return held end }
    MOCK.FireEvent("PLAYER_LOGIN")
    check(wm.adds == 0 and ns.LootPins.Restricted(), "restricted: not added")
    held = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
    check(wm.adds == 1, "added once the restriction lifted")
    C_RestrictedActions = { IsAddOnRestrictionActive = function() error("bad call") end }
    check(ns.LootPins.Restricted(), "an answer that cannot be read counts as restricted")
    -- A click then leaves the map open; the provider (already added) is not affected.
    Open(wm, WESTFALL)
    ns.LootPins.Shown()[1]:Fire("OnClick", "LeftButton")
    check(wm:IsShown() and not MOCK.mapCalls.all.HideUIPanel, "unreadable restriction: the map is left open")
    C_RestrictedActions = nil
end

---------------------------------------------------------------------------
-- Where pins show
---------------------------------------------------------------------------
scenarios.loot_pins_zone_only = function()
    local ns, wm = Boot(16001)
    Open(wm, TIRISFAL)
    local shown = ns.LootPins.Shown()
    check(#shown == 1, "Tirisfal: one pin (the four Scarlet Monastery wings merged), got " .. #shown)
    check(#shown[1].group.insts == 4 and shown[1].group.name == "Scarlet Monastery", "shared: " .. tostring(shown[1].group.name))
    for i, inst in ipairs(shown[1].group.insts) do check(inst.id == SM[i], "wings by level") end
    wm:Browse(WESTFALL)
    shown = ns.LootPins.Shown()
    check(#shown == 1 and shown[1].group.insts[1].id == 36, "Westfall: the Deadmines only")
    wm:Browse(ELWYNN)
    check(#ns.LootPins.Shown() == 0, "Elwynn: no entrance, no pin")
    wm:Browse(KALIMDOR)
    check(#ns.LootPins.Shown() == 0, "a continent map: no pins")
    -- Every pin TALOD knows sits on its entrance's zone map, nowhere else.
    for zone, groups in pairs(ns.LootPins.Index()) do
        for _, g in ipairs(groups) do
            for _, inst in ipairs(g.insts) do check(inst.entrance.zone == zone, inst.name .. " on its zone") end
        end
    end
    -- Lower and Upper Blackrock Spire share one door.
    local brs
    for _, g in ipairs(ns.LootPins.Groups(1428)) do if #g.insts == 2 then brs = g end end
    check(brs and brs.name == "Blackrock Spire", "LBRS + UBRS: " .. tostring(brs and brs.name))
end

scenarios.loot_pins_position_and_scale = function()
    local ns, wm = Boot(16001)
    Open(wm, WESTFALL)
    local b = ns.LootPins.Shown()[1]
    local e = b.group
    local p = b._points[#b._points]
    check(p[1] == "CENTER" and p[3] == "TOPLEFT" and p[2] == wm:GetCanvas(), "CENTER to the canvas TOPLEFT")
    check(math.abs(p[4] - 1002 * e.x) < 1e-6 and math.abs(p[5] + 668 * e.y) < 1e-6, "x, y at scale 1")
    check(b:GetWidth() == 26 and b:GetHeight() == 26, "hit area 26")
    check(b.icon:GetWidth() == 22 and b.icon:GetHeight() == 22, "icon 22")
    wm:Zoom(2.5)
    p = b._points[#b._points]
    check(math.abs(b:GetScale() - 0.4) < 1e-9, "counter-scaled: 1 / canvas scale")
    check(math.abs(p[4] - 1002 * e.x / 0.4) < 1e-6 and math.abs(p[5] + 668 * e.y / 0.4) < 1e-6, "offsets in the pin's own units")
    check(b:GetFrameLevel() == 1500, "frame level from the pin levels manager")
end

scenarios.loot_pins_level_fallback = function()
    local ns, wm = Boot(16001, { noLevels = true })
    Open(wm, WESTFALL)
    local b = ns.LootPins.Shown()[1]
    check(b:GetFrameLevel() == 10 + 2000, "no manager: canvas level + 2000, got " .. tostring(b:GetFrameLevel()))
end

---------------------------------------------------------------------------
-- Look
---------------------------------------------------------------------------
scenarios.loot_pins_atlas = function()
    local ns, wm = Boot(16001)
    Open(wm, WESTFALL)
    local b = ns.LootPins.Shown()[1]
    check(b.look == "atlas" and b.icon._atlas == "Dungeon" and b.icon:IsShown(), "the game's Dungeon atlas")
    check(not b.tile:IsShown() and not b.badge:IsShown(), "no tile, no count on a single entrance")
    wm:Browse(1428)
    local brs
    for _, x in ipairs(ns.LootPins.Shown()) do if #x.group.insts == 2 then brs = x end end
    check(brs and brs.badge:IsShown() and brs.badge.text:GetText() == "2", "shared BRS: count 2")
    -- A raid entrance uses the Raid atlas (Molten Core's door sits in BRD's zone in the data, or Onyxia's Lair).
    local raid
    for zone, groups in pairs(ns.LootPins.Index()) do
        for _, g in ipairs(groups) do if g.kind == "raid" then raid = raid or { zone, g } end end
    end
    if raid then
        wm:Browse(raid[1])
        local r
        for _, x in ipairs(ns.LootPins.Shown()) do if x.group == raid[2] then r = x end end
        check(r and r.icon._atlas == "Raid", "raid: the Raid atlas")
    end
end

scenarios.loot_pins_atlas_fallback = function()
    local ns, wm = Boot(16001, { noAtlas = true })
    Open(wm, WESTFALL)
    local b = ns.LootPins.Shown()[1]
    check(b.look == "fallback" and not b.icon:IsShown(), "no atlas: the fallback")
    check(b.tile:IsShown() and b.edge:IsShown() and b.glyph:IsShown(), "accent tile, black edge, glyph")
    check(b.edge:GetWidth() == 22 and b.tile:GetWidth() == 20, "22 square with a 1 unit edge")
    local c = b.tile._colorTex
    local a = ns.Style.COLORS.accent
    check(c and math.abs(c[1] - a[1]) < 1e-6 and math.abs(c[2] - a[2]) < 1e-6, "accent fill")
    check(b.glyph:GetWidth() == 14, "glyph 14")
    check(b.ring.look == "outline" and b.ring.atlas == nil, "no ring atlas: the outline")
    b:Fire("OnEnter")
    check(b.edge:GetWidth() == 25, "hover without the highlight atlas: 15% larger")
    b:Fire("OnLeave")
    check(b.edge:GetWidth() == 22, "back to 22")
end

scenarios.loot_pins_count_badge = function()
    local ns, wm = Boot(16001)
    Open(wm, TIRISFAL)
    local b = ns.LootPins.Shown()[1]
    check(b.badge:IsShown() and b.badge.text:GetText() == "4", "count 4 on the Scarlet Monastery pin")
    check(b.badge:GetHeight() == 13 and b.badge:GetWidth() >= 13, "13 high")
    local p = b.badge._points[1]
    check(p[1] == "CENTER" and p[2] == b.edge and p[3] == "BOTTOMRIGHT", "over the bottom-right corner")
    local c = b.badge.bg._colorTex
    check(c[1] == 0 and c[2] == 0 and c[3] == 0, "black fill")
end

scenarios.loot_pins_wishlist_star = function()
    local ns, wm = Boot(16001)
    local L = ns.Loot
    local r = L.Drops("instance", 1893)[1]
    L.SetWish(r.item, true)
    ns.LootUI.WishData()
    Open(wm, TIRISFAL)
    local b = ns.LootPins.Shown()[1]
    check(b.star:IsShown(), "a wished Armory drop: the star on the Scarlet Monastery pin")
    local p = b.star._points[1]
    check(p[2] == b.edge and p[3] == "TOPRIGHT", "star over the top-right corner")
    check(b.star:GetWidth() == 12 and b.star.tone == "accent", "12, accent")
    wm:Browse(WESTFALL)
    check(not ns.LootPins.Shown()[1].star:IsShown(), "no wish at the Deadmines: no star")
end

---------------------------------------------------------------------------
-- Tooltip
---------------------------------------------------------------------------
local SAFETY = { safe = true, threshold = true, danger = true }

scenarios.loot_pins_tooltip = function()
    local ns, wm = Boot(16001)
    local P = ns.LootPins
    Open(wm, WESTFALL)
    local lines = RecordTip()
    local b = P.Shown()[1]
    b:Fire("OnEnter")
    check(GameTooltip:IsOwned(b), "the shared tooltip, owned by the pin")
    check(lines[1].kind == "title" and lines[1].text == "The Deadmines", "title: the name")
    check(lines[2].kind == "line" and plain(lines[2].text) == "Dungeon  ·  5 players", "kind and size: " .. plain(lines[2].text))
    check(lines[3].kind == "pair" and lines[3].text == "Level" and plain(lines[3].value):find("17–26.*below your level"),
        "level 38 at the Deadmines: below your level: " .. plain(lines[3].value))
    check(lines[4].text == "For you" and plain(lines[4].value) == "? upgrades", "no gains yet: the unknown tag")
    check(lines[5].kind == "line" and lines[5].text == "Click: open in Loot › Journal", "hint")
    local data = P.TipLines(b.group)
    check(data[3].tone == "muted" and data[4].tone == "unknown", "tones: muted level, unknown upgrades")
    for _, l in ipairs(data) do check(not SAFETY[l.tone or ""], "never a safety tone") end
    b:Fire("OnLeave")
    check(not GameTooltip:IsShown(), "hidden on leave")

    -- A level that fits is plain; one above you says "from".
    MOCK.units.player.level = 20
    check(P.LevelValue(b.group.insts[1])[2] == "value", "level 20 at the Deadmines: plain")
    MOCK.units.player.level = 12
    local v = P.LevelValue(b.group.insts[1])
    check(v[2] == "muted" and plain(v[1]):find("from 17"), "level 12: muted, from 17")
    check(P.LevelValue({ name = "X" })[2] == "unknown" and plain(P.LevelValue({ name = "X" })[1]) == "?", "unknown level: the unknown tag")
    MOCK.units.player.level = 38

    -- Upgrades known: count in the trade tone, wishlist in accent; nothing better muted.
    local UI = ns.LootUI
    local at = UI.UpgradesAt
    UI.UpgradesAt = function(id) if id == 36 then return { ups = 3, score = 1.2 } end return { ups = 0, score = 0 } end
    local fy = P.ForYouValue(b.group.insts[1])
    check(fy[2] == "good" and plain(fy[1]) == "3 upgrades", "3 upgrades: " .. plain(fy[1]))

    -- Shared: one pair per wing, then "choose a wing".
    wm:Browse(TIRISFAL)
    local s = P.Shown()[1]
    local d = P.TipLines(s.group)
    check(d[1].text == "Scarlet Monastery", "shared title")
    check(plain(d[2].text) == "Dungeon  ·  4 wings  ·  5 players", "shared kind line: " .. plain(d[2].text))
    local wings = {}
    for _, l in ipairs(d) do if l.kind == "pair" then wings[#wings + 1] = l end end
    check(#wings == 4 and wings[1].text == "Graveyard" and wings[4].text == "Cathedral", "one pair per wing, by level")
    check(plain(wings[1].value):find("nothing better"), "graveyard: nothing better")
    check(d[#d].kind == "hint" and d[#d].text == "Click: choose a wing", "shared hint")
    for _, l in ipairs(d) do check(not SAFETY[l.tone or ""], "never a safety tone (shared)") end
    UI.UpgradesAt = at
end

---------------------------------------------------------------------------
-- Clicks, menus, the lit ring
---------------------------------------------------------------------------
scenarios.loot_pins_clicks = function()
    local ns, wm = Boot(16001)
    local P, UI = ns.LootPins, ns.LootUI
    Open(wm, WESTFALL)
    local b = P.Shown()[1]
    b:Fire("OnClick", "LeftButton")
    check(UI.IsShown() and UI.state.instance == 36 and UI.state.view == "instance", "left: Loot › Journal on the Deadmines")
    check(not wm:IsShown() and MOCK.mapCalls.all.HideUIPanel == 1, "out of combat the map closes first")
    UI.Frame():Hide()

    -- In combat: the map stays, only the page opens.
    Open(wm, WESTFALL)
    b = P.Shown()[1]
    MOCK.lockdown = true
    b:Fire("OnClick", "LeftButton")
    check(UI.IsShown() and wm:IsShown(), "in combat: the page opens, the map is left alone")
    check(#MOCK.mapCalls.combat == 0, "no map call in combat: " .. table.concat(MOCK.mapCalls.combat, ", "))
    MOCK.lockdown = false
    UI.Frame():Hide()

    -- Shared: a wing menu with Mark entrance under a divider.
    wm:Browse(TIRISFAL)
    local s = P.Shown()[1]
    s:Fire("OnClick", "LeftButton")
    local m = P.lastMenu
    check(m and m.title == "Scarlet Monastery" and #m.items == 6, "wing menu: 4 wings, a divider, Mark entrance")
    check(m.items[1].label == "Graveyard" and m.items[1].notes[1][1] == "26–36", "wing with its level as a note")
    check(m.items[5].header ~= nil and m.items[6].label == "Mark entrance" and m.items[6].notes[1][1] == "one waypoint", "divider, Mark entrance")
    m.items[3].pick()
    check(UI.state.instance == 1893 and #UI.state.wings == 4, "a wing opens with its siblings")
    UI.Frame():Hide()

    -- Right click on a single pin: Open in Loot, Mark entrance.
    Open(wm, WESTFALL)
    P.Shown()[1]:Fire("OnClick", "RightButton")
    m = P.lastMenu
    check(#m.items == 2 and m.items[1].label == "Open in Loot" and m.items[2].label == "Mark entrance", "single: right-click menu")
    check(plain(m.sub) == "Dungeon  ·  level 17–26", "header: kind and level: " .. plain(m.sub))
    m.items[1].pick()
    check(UI.state.instance == 36, "Open in Loot opens the Deadmines")
    UI.Frame():Hide()

    -- Right click on a shared pin: the same wing menu as a left click.
    Open(wm, TIRISFAL)
    s = P.Shown()[1]
    s:Fire("OnClick", "RightButton")
    m = P.lastMenu
    check(#m.items == 6 and m.items[1].label == "Graveyard" and m.items[5].header ~= nil and m.items[6].label == "Mark entrance",
        "shared: right click = the wing menu")
    check(plain(m.sub) == "open a wing in Loot › Journal", "wing menu sub")

    -- Mark entrance: one waypoint, the pin lit while the map shows it, until it closes.
    m.items[6].pick()
    check(MOCK.waypoint and MOCK.waypoint.uiMapID == TIRISFAL, "one waypoint")
    s = P.Shown()[1]
    check(s.ring:IsShown() and s._scripts.OnUpdate, "lit: the ring pulses")
    s:Fire("OnUpdate", 0.6)
    check(math.abs(s.ring:GetScale() - 1.8) < 1e-6 and math.abs(s.ring._alpha - 0.45) < 1e-6, "half way: scale 1.8, alpha 0.45")
    s:Fire("OnClick", "RightButton")
    check(P.lastMenu.items[6].notes[1][1] == "marked", "the menu says marked")
    local onUpdates = 0
    for _, x in ipairs(P.pins) do if x:IsShown() and x._scripts.OnUpdate then onUpdates = onUpdates + 1 end end
    check(onUpdates == 1, "the lit pin is the only OnUpdate")
    wm:Browse(WESTFALL)
    check(not P.Shown()[1].ring:IsShown(), "other zone: not lit")
    wm:Hide()
    Open(wm, TIRISFAL)
    check(not P.Shown()[1].ring:IsShown(), "after the map closed: no longer lit")

    -- The page's own Mark entrance lights the pin the next time the map shows the zone.
    wm:Hide()
    ns.Loot.Waypoint(WESTFALL, 0.382, 0.775, "The Deadmines entrance")
    Open(wm, WESTFALL)
    check(P.Shown()[1].ring:IsShown(), "the page's mark lights the pin")

    -- A redraw between press and release: the click does nothing.
    wm:Browse(TIRISFAL)
    s = P.Shown()[1]
    s:Fire("OnMouseDown")
    s.group = P.Groups(WESTFALL)[1]
    P.lastMenu = nil
    UI.Frame():Hide()
    s:Fire("OnClick", "LeftButton")
    check(not UI.IsShown() and P.lastMenu == nil, "acts on the entrance pressed only")
end

-- In combat the player browses, zooms, opens and closes the map and clicks pins:
-- TALOD makes no world map call.
scenarios.loot_pins_combat_no_map_calls = function()
    local ns, wm = Boot(16001)
    local P = ns.LootPins
    MOCK.lockdown = true
    wm:Show()
    wm:Browse(TIRISFAL)
    wm:Zoom(1.8)
    wm:Browse(WESTFALL)
    local b = P.Shown()[1]
    b:Fire("OnEnter")
    b:Fire("OnLeave")
    b:Fire("OnClick", "LeftButton")
    b:Fire("OnClick", "RightButton")
    P.lastMenu.items[1].pick()
    P.lastMenu.items[2].pick()    -- Mark entrance: refused in combat by the waypoint itself
    check(MOCK.waypoint == nil, "no waypoint in combat")
    wm:Browse(TIRISFAL)
    P.Shown()[1]:Fire("OnClick", "LeftButton")
    P.lastMenu.items[2].pick()
    wm:Hide()
    MOCK.FireEvent("PLAYER_REGEN_DISABLED")
    check(#MOCK.mapCalls.combat == 0, "map calls in combat: " .. table.concat(MOCK.mapCalls.combat, ", "))
    check(wm.adds == 1, "the provider was added once, before combat")
    MOCK.lockdown = false
end

---------------------------------------------------------------------------
-- The setting
---------------------------------------------------------------------------
scenarios.loot_pins_setting = function()
    local ns, wm = Boot(16001)
    local P = ns.LootPins
    check(TALODDB.lootMapPins == true, "on by default")
    Open(wm, TIRISFAL)
    check(#P.Shown() == 1, "pins with the setting on")
    check(ns.Nav.SetPiece("mappins", false) == true, "Home › On screen switch")
    check(TALODDB.lootMapPins == false and #P.Shown() == 0, "off: the map empties at once")
    wm:Browse(WESTFALL)
    check(#P.Shown() == 0, "off: no pins on any map")
    ns.Nav.SetPiece("mappins", true)
    check(#P.Shown() == 1, "on again: back without a reload")
    local row
    for _, r in ipairs(ns.Options.SETTINGS) do if r.key == "lootMapPins" then row = r end end
    check(row and row.home == "settings/loot" and row.label == "Dungeon entrances on the world map", "one home: Settings › Loot")
    local piece
    for _, p in ipairs(ns.Nav.PIECES) do if p.key == "mappins" then piece = p end end
    check(piece and piece.label == "Dungeon entrance pins" and piece.state(true) == "on the world map", "Home › On screen row")
    -- The Map group in Settings › Loot.
    local found = false
    for _, s in ipairs(ns.Options.SECTIONS) do
        if s.key == "loot" then for _, g in ipairs(s.groups) do if g == "Map" then found = true end end end
    end
    check(found, "Settings › Loot › Map")
    -- Probe lines (research check C.12).
    local lines = table.concat(ns.Loot.ProbeLines(), "\n")
    check(lines:find("map pins: provider attached") and lines:find("atlas Dungeon found") and lines:find("1500"), "probe lines")
end

---------------------------------------------------------------------------
-- Classic Era: no C_RestrictedActions, same pins
---------------------------------------------------------------------------
scenarios.loot_pins_era = function()
    C_RestrictedActions = nil
    local ns, wm = Boot(11509)
    check(ns.LootPins.Attached() and wm.adds == 1, "Era: attached")
    Open(wm, WESTFALL)
    local b = ns.LootPins.Shown()[1]
    check(b and b.group.insts[1].id == 36, "Era: the Deadmines pin")
    check(not ns.LootPins.Restricted(), "Era: not restricted out of combat")
    b:Fire("OnEnter")
    b:Fire("OnClick", "LeftButton")
    check(ns.LootUI.IsShown(), "Era: the click opens the page")
end

-- The world map API missing (another client, or an error): no pins, no error.
scenarios.loot_pins_no_map_api = function()
    local ns = boot(16001, { playerLevel = 38 })
    MOCK.FireEvent("PLAYER_LOGIN")
    local a, why = ns.LootPins.Status()
    check(not a and why == "no world map provider API", "no API: " .. tostring(why))
    check(ns.LootPins.Refresh() == 0, "refresh draws nothing")
end

---------------------------------------------------------------------------
-- Unrelated instances at one spot, the ring
-- fallback, the star's cell and its text fallback, the hint colour, a single
-- pin with a wish.
---------------------------------------------------------------------------
-- A dungeon and a raid at one spot (no such spot in the data today): not wings.
local function Unrelated(ns)
    local L = ns.Loot
    local brd, mc = L.Instance(230), L.Instance(409)
    local function Copy(inst)
        local c = {}
        for k, v in pairs(inst) do c[k] = v end
        c.entrance = { zone = 1428, x = 0.5, y = 0.5 }
        return c
    end
    local list = { Copy(brd), Copy(mc) }
    ns.LootPins.Index = function() return ns.LootPins.BuildIndex(list) end
    return list
end

scenarios.loot_pins_unrelated = function()
    local ns, wm = Boot(16001)
    local P, UI = ns.LootPins, ns.LootUI
    check(P.Groups(TIRISFAL)[1].wings == true, "Scarlet Monastery: wings (one parent)")
    local brs
    for _, g in ipairs(P.Groups(1428)) do if #g.insts == 2 then brs = g end end
    check(brs and brs.wings == true, "Blackrock Spire: wings")
    Unrelated(ns)
    Open(wm, 1428)
    local b = P.Shown()[1]
    local g = b.group
    check(#g.insts == 2 and g.wings == false, "a dungeon and a raid at one spot: not wings")
    check(b.icon._atlas == "Raid" and g.kind == "raid", "the Raid icon when any of them is a raid")
    local d = P.TipLines(g)
    check(plain(d[2].text) == "2 instances", "muted line: 2 instances: " .. plain(d[2].text))
    for _, l in ipairs(d) do check(not plain(l.text):find("players") and not plain(l.text):find("wings"), "no players / wings line") end
    check(d[3].text == "Blackrock Depths" and d[4].text == "Molten Core", "pairs: the full names")
    check(d[#d].text == "Click: choose an instance", "hint: " .. d[#d].text)
    b:Fire("OnClick", "LeftButton")
    local m = P.lastMenu
    check(plain(m.sub) == "open in Loot › Journal", "menu sub: " .. plain(m.sub))
    check(m.items[1].label == "Blackrock Depths" and m.items[2].label == "Molten Core" and m.items[4].label == "Mark entrance", "menu items")
    b:Fire("OnClick", "RightButton")
    check(#P.lastMenu.items == 4 and P.lastMenu.items[4].label == "Mark entrance", "right click: the same menu")
    P.lastMenu.items[2].pick()
    check(UI.state.instance == 409 and UI.state.wings == nil, "an unrelated instance opens alone (no wing chips)")
end

scenarios.loot_pins_ring = function()
    local ns, wm = Boot(16001)
    local P = ns.LootPins
    check(P.RING_ATLAS == "common-roundhighlight" and P.RING == 26, "the ring's atlas named in code, 26")
    Open(wm, WESTFALL)
    local b = P.Shown()[1]
    check(b.ring.look == "atlas" and b.ring.atlas == P.RING_ATLAS and b.ring.tex._atlas == P.RING_ATLAS, "ring: the atlas")
    check(b.ring:GetWidth() == 26 and b.ring:GetHeight() == 26, "26 x 26")
end

scenarios.loot_pins_ring_fallback = function()
    local ns, wm = Boot(16001, { noAtlas = true })
    local P = ns.LootPins
    Open(wm, WESTFALL)
    P.Shown()[1]:Fire("OnClick", "RightButton")
    P.lastMenu.items[2].pick()
    local b = P.Shown()[1]
    check(b.ring:IsShown() and b.ring.look == "outline" and not b.ring.tex, "no atlas: the outline")
    check(b.ring:GetWidth() == 26 and b.ring:GetHeight() == 26, "outline 26 x 26")
    check(b.ring.edges and #b.ring.edges == 4, "four 1 unit edges")
    local a = ns.Style.COLORS.accent
    for _, e in ipairs(b.ring.edges) do
        local c = e._colorTex or e._vertex
        check(c and math.abs(c[1] - a[1]) < 1e-6 and math.abs(c[2] - a[2]) < 1e-6, "accent edge")
    end
    b:Fire("OnUpdate", 0.6)
    check(math.abs(b.ring:GetScale() - 1.8) < 1e-6 and math.abs(b.ring._alpha - 0.45) < 1e-6, "pulses the same way")
end

-- Glyphs2.tga is 128 x 32 with four 32 unit cells; cell 0 is the star.
scenarios.loot_pins_star_glyph = function()
    local ns, wm = Boot(16001)
    local P = ns.LootPins
    check(ns.Style.GLYPHS2.star == 0, "the star is cell 0 of the sheet")
    local star = P.StarText()
    check(star and star:find(ns.Style.MEDIA2, 1, true) and star:find(":12:12:0:0:128:32:0:32:0:32:", 1, true), "inline star: cell 0")
    local L = ns.Loot
    L.SetWish(L.Drops("instance", 1893)[1].item, true)
    ns.LootUI.WishData()
    Open(wm, TIRISFAL)
    local armory
    for _, l in ipairs(P.TipLines(P.Shown()[1].group)) do if l.text == "Armory" then armory = l end end
    check(armory and armory.value:find("|T", 1, true) and plain(armory.value):find("1 %*"), "Armory: 1 and the star: " .. plain(armory.value))
end

local function StarFallback(missing)
    MOCK.missingFiles = MOCK.missingFiles or {}
    local prefix = "Interface\\AddOns\\" .. ADDON_NAME .. "\\media\\textures\\"
    for _, f in ipairs(missing) do MOCK.missingFiles[prefix .. f] = true end
    local ns, wm = Boot(16001)
    local P = ns.LootPins
    check(P.StarText() == nil, "no media: no inline star (media " .. tostring(ns.Style.HasMedia()) .. ", glyphs2 " .. tostring(ns.Style.HasGlyphs2()) .. ", " .. tostring(ns.Style.MEDIA2) .. ")")
    local L = ns.Loot
    L.SetWish(L.Drops("instance", 1893)[1].item, true)
    ns.LootUI.WishData()
    Open(wm, TIRISFAL)
    local armory
    for _, l in ipairs(P.TipLines(P.Shown()[1].group)) do if l.text == "Armory" then armory = l end end
    check(armory and not armory.value:find("|T", 1, true) and plain(armory.value):find("1 on your wishlist"),
        "no media: 1 on your wishlist: " .. plain(armory and armory.value))
    check(armory.value:find(ns.Style.ToneHex("accent") .. "1 on your wishlist|r", 1, true), "in accent")
end
scenarios.loot_pins_star_no_glyphs2 = function() StarFallback({ "Glyphs2.tga" }) end
scenarios.loot_pins_star_no_media = function() StarFallback({ "Glyphs.tga", "Glyphs2.tga", "Hatch.tga", "Shadow.tga" }) end

-- The hint goes through the tooltip module's :Hint, in its hint tone, like every TALOD tooltip.
scenarios.loot_pins_hint_tone = function()
    local ns, wm = Boot(16001, { db = { classicLook = false } })
    Open(wm, WESTFALL)
    local lines = RecordTip()
    local b = ns.LootPins.Shown()[1]
    b:Fire("OnEnter")
    local hint = lines[#lines]
    local want = ns.Tooltip.TONES.hint
    check(hint.text == "Click: open in Loot › Journal" and hint.c[1] == want[1] and hint.c[2] == want[2] and hint.c[3] == want[3],
        "hint in Tooltip's hint tone")
end

-- A single pin with a wish: For you reads "? upgrades · 1 on your wishlist".
scenarios.loot_pins_single_wish = function()
    local ns, wm = Boot(16001)
    local L = ns.Loot
    L.SetWish(L.Drops("instance", 36)[1].item, true)
    ns.LootUI.WishData()
    Open(wm, WESTFALL)
    local d = ns.LootPins.TipLines(ns.LootPins.Shown()[1].group)
    check(d[4].text == "For you" and plain(d[4].value) == "? upgrades  ·  1 on your wishlist", "For you: " .. plain(d[4].value))
    check(d[4].value:find(ns.Style.ToneHex("accent") .. "1 on your wishlist|r", 1, true), "the wish in accent")
    check(ns.LootPins.Shown()[1].star:IsShown(), "and the star on the pin")
end

---------------------------------------------------------------------------
-- Frame cost: a zone change (first one builds the index)
---------------------------------------------------------------------------
scenarios.loot_pins_frame_cost = function()
    return T.frameRuns(function(run)
        local fr = {}
        local ns, wm = Boot(16001)
        local worst, worstWhat = 0, ""
        wm:Show()
        -- The collector's own pauses are the client's business: collected before each, stopped while measured.
        for _, zone in ipairs({ TIRISFAL, WESTFALL, 1428, 1418, ELWYNN, 1444, TIRISFAL, 1423, WESTFALL }) do
            collectgarbage("collect")
            collectgarbage("stop")
            local a = cpuMs()
            wm:Browse(zone)
            local used = cpuMs() - a
            collectgarbage("restart")
            if used > worst then worst, worstWhat = used, tostring(zone) end
            if zone == TIRISFAL then check(#ns.LootPins.Shown() == 1, "pins drawn while measured") end
        end
        collectgarbage("collect")
        collectgarbage("stop")
        local a = cpuMs()
        wm:Zoom(2)
        local zoom = cpuMs() - a
        collectgarbage("restart")
        print(string.format("budget: map pins zone change worst %.3f ms (map %s), zoom %.3f ms", worst, worstWhat, zoom))
        fr["loot_pins_frame_cost: zone change worst"] = worst
        fr["loot_pins_frame_cost: zoom"] = zoom
        return fr
    end)
end

---------------------------------------------------------------------------
-- The layout trace: Tirisfal Glades (one shared entrance, lit) and Westfall
-- (one single entrance), each with its pins and the tooltip lines.
---------------------------------------------------------------------------
local function Rgba(c) return { c[1], c[2], c[3], c[4] or 1 } end

local function PinTrace(ns, wm, zoneName, mapID, w, h, extra, tipFor, zoom)
    local P = ns.LootPins
    wm:Browse(mapID)
    local scene = CreateFrame("Frame", "MapPinsScene", UIParent)
    scene:SetSize(w, h)
    scene:SetPoint("CENTER")
    local canvas = wm:GetCanvas()
    canvas:SetParent(scene)
    canvas:ClearAllPoints()
    canvas:SetAllPoints(scene)
    canvas._explicitW, canvas._explicitH = true, true
    canvas:SetSize(w, h)
    local bg = scene:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.55, 0.47, 0.31, 1)
    scene.placeholder = "the game's zone map: " .. zoneName
    wm:Browse(mapID)
    if zoom then wm:Zoom(zoom) end
    -- Trace names: the pin's entrance (a mock field; the game's pins are unnamed).
    for _, b in ipairs(P.Shown()) do b._name = "MapPin[" .. b.group.name .. "]" end
    Layout.Enable()
    Layout.Root(scene, w, h)
    Layout.Settle()
    local t = Trace.Window(scene, "map-pins", w, h, extra, function(f)
        local x = f
        while x do if x == scene then return true end x = x._parent end
        return false
    end)
    t.title = zoneName
    t.placeholder = "the game's zone map (" .. zoneName .. ", uiMapID " .. mapID .. "): only TALOD's pins are traced"
    local pins = {}
    for _, b in ipairs(P.Shown()) do
        local g = b.group
        local tip = {}
        for _, l in ipairs(P.TipLines(g)) do
            tip[#tip + 1] = { kind = l.kind, text = l.text, textPlain = plain(l.text), value = l.value, valuePlain = l.value and plain(l.value) or nil,
                tone = l.tone, role = l.kind == "title" and "GameTooltipHeaderText" or "GameTooltipText" }
        end
        pins[#pins + 1] = {
            name = g.name, insts = #g.insts, mapID = mapID, x = g.x, y = g.y,
            hit = { b:GetWidth(), b:GetHeight() }, icon = { P.PIN, P.PIN }, scale = b:GetScale(), canvasScale = wm:GetCanvasScale(),
            onScreen = P.PIN * b:GetScale() * wm:GetCanvasScale(),
            frameLevel = b:GetFrameLevel(), look = b.look, atlas = b.atlas,
            fallback = { tile = { P.PIN, P.PIN }, fill = "accent", edge = "black 1", glyph = "chest (else diamond) 14 onAccent" },
            highlight = P.HasAtlas(P.HIGHLIGHT_ATLAS) and ("atlas " .. P.HIGHLIGHT_ATLAS) or "icon 15% larger",
            badge = b.badge:IsShown() and { text = b.badge.text:GetText(), role = "label", tone = "t1", fill = "black", height = 13,
                width = b.badge:GetWidth(), anchor = { "CENTER", "icon", "BOTTOMRIGHT", -1, 2 } } or nil,
            star = b.star:IsShown() and { glyph = "star", size = 12, tone = "accent", anchor = { "CENTER", "icon", "TOPRIGHT", -1, -1 } } or nil,
            lit = b.ring:IsShown() and { ring = b.ring.look, atlas = b.ring.atlas or "none: 1 unit accent square outline",
                size = { b.ring:GetWidth(), b.ring:GetHeight() }, tone = "accent", pulse = { scale = { P.PULSE.from, P.PULSE.to },
                alpha = { P.PULSE.alphaFrom, 0 }, seconds = P.PULSE.seconds } } or nil,
            tooltip = { anchor = "ANCHOR_RIGHT", via = "ns.Tooltip", lines = tip },
            menus = { left = #g.insts > 1 and P.WingMenu(g) or "opens Loot › Journal on " .. g.insts[1].name, right = P.RightMenu(g) },
        }
        -- Menus as plain data (no functions).
        for _, k in ipairs({ "left", "right" }) do
            local m = pins[#pins].menus[k]
            if type(m) == "table" then
                local items = {}
                for _, it in ipairs(m.items) do
                    items[#items + 1] = it.header and { divider = true } or { label = it.label, note = it.notes and plain(it.notes[1][1]) or nil }
                end
                pins[#pins].menus[k] = { title = m.title, sub = plain(m.sub), items = items }
            end
        end
    end
    t.pins = pins
    -- Each tooltip drawn as a box right of its pin, so the render shows the lines and tones.
    -- The tooltip module's own tones (Tooltip.lua TONES; unknown through ns.GetColor), as :Line / :Pair / :Hint use them.
    local TONE = {}
    for k, v in pairs(ns.Tooltip.TONES) do TONE[k] = v end
    TONE.unknown = ns.GetColor("unknown")
    local placed = {}
    for i, b in ipairs(P.Shown()) do
      local drawTip = false
      for _, inst in ipairs(b.group.insts) do if not tipFor or tipFor[inst.id] then drawTip = true end end
      if drawTip then
        local r = Layout.Rect(b)
        local ox, oy = math.floor((1920 - w) / 2), math.floor((1080 - h) / 2)
        local lines = pins[i].tooltip.lines
        local bh = 14 + #lines * 16
        local bw = 300
        -- ANCHOR_RIGHT; the game keeps a tooltip on screen: here, inside the crop.
        local sl, st = ox + r.r + 6, (1080 - oy - h) + r.t
        local left, top = sl, st
        if r.r + 6 + bw > w then left = ox + r.l - 6 - bw end
        local cropTop, cropBottom = 1080 - oy, 1080 - oy - h
        if top > cropTop then top = cropTop end
        if top - bh < cropBottom then top = cropBottom + bh end
        -- Two tooltips never show at once in the game: here they are stacked so both can be read.
        for _, u in ipairs(placed) do
            if left < u[1] + u[3] and u[1] < left + bw and top > u[2] - u[4] and u[2] > top - bh then top = u[2] - u[4] - 8 end
        end
        placed[#placed + 1] = { left, top, bw, bh }
        local root = "MapPinsScene.tooltip[" .. i .. "]"
        t.frames[#t.frames + 1] = { name = root, parent = "MapPinsScene", type = "Frame", strata = "TOOLTIP", level = 1, alpha = 1, depth = 1,
            rect = { left, top - bh, bw, bh }, anchors = { { "TOPLEFT", t.frames[1].name, "TOPRIGHT", 6, 0 } }, synthetic = "GameTooltip, drawn by the game from these lines" }
        t.frames[#t.frames + 1] = { name = root .. ".bg", parent = root, type = "Texture", strata = "TOOLTIP", level = 1, layer = "BACKGROUND", sublevel = 0,
            alpha = 1, depth = 2, rect = { left, top - bh, bw, bh }, solid = { 0.06, 0.06, 0.07, 0.95 } }
        for j, l in ipairs(lines) do
            local y = top - 6 - j * 16
            local c = TONE[l.tone] or TONE.value
            local size = l.kind == "title" and 14 or 12
            t.frames[#t.frames + 1] = { name = root .. ".line" .. j, parent = root, type = "FontString", strata = "TOOLTIP", level = 2, layer = "OVERLAY",
                sublevel = 0, alpha = 1, depth = 2, rect = { left + 8, y, bw - 16, 16 }, text = l.kind == "pair" and l.text or l.text,
                role = l.role, font = "Fonts\\FRIZQT__.TTF", size = size, rgba = l.kind == "pair" and Rgba(TONE.label) or Rgba(c),
                justifyH = "LEFT", justifyV = "MIDDLE", wrap = false, tone = l.kind == "pair" and "label" or l.tone }
            if l.kind == "pair" then
                t.frames[#t.frames + 1] = { name = root .. ".value" .. j, parent = root, type = "FontString", strata = "TOOLTIP", level = 2, layer = "OVERLAY",
                    sublevel = 0, alpha = 1, depth = 2, rect = { left + 8, y, bw - 16, 16 }, text = l.value, role = l.role, font = "Fonts\\FRIZQT__.TTF",
                    size = 12, rgba = Rgba(TONE[l.tone] or TONE.value), justifyH = "RIGHT", justifyV = "MIDDLE", wrap = false, tone = l.tone }
            end
        end
      end
    end
    canvas:SetParent(wm)
    canvas:ClearAllPoints()
    canvas:SetPoint("TOPLEFT")
    canvas._allPoints = nil
    scene:Hide()
    return t
end

-- tipFor: the instance ids whose pins get their tooltip drawn.
scenarios.loot_pins_trace = function()
    local function Scene(o)
        local ns, wm = Boot(16001, { level = o.level, noAtlas = o.noAtlas })
        Layout.Enable()
        MOCK.mapNames[1428] = "Burning Steppes"
        local L = ns.Loot
        for _, from in ipairs(o.wishes) do L.SetWish(L.Drops("instance", from)[1].item, true) end
        ns.LootUI.WishData()
        wm:Show()
        wm:Browse(o.mapID)
        local pin = PinFor(ns, o.mark)
        pin:Fire("OnClick", "RightButton")
        local items = ns.LootPins.lastMenu.items
        items[#items].pick()
        local t = PinTrace(ns, wm, o.zoneName, o.mapID, 700, 420, o.fixture, o.tipFor, o.zoom)
        t.screen = o.name
        for _, p in ipairs(t.pins) do check(math.abs(p.onScreen - 22) < 1e-9, o.name .. ": 22 on screen, got " .. p.onScreen) end
        if TRACE_OUT then TRACE_OUT[#TRACE_OUT + 1] = { name = o.name .. "-700x420", json = t, text = Trace.Text(t) } end
        return t
    end
    -- Burning Steppes: Blackrock Depths (single) and Blackrock Spire (Lower + Upper, shared), Molten Core and
    -- Blackwing Lair (raids); a level 56 hunter, wishes from Lower Blackrock Spire and Blackrock Depths, Mark
    -- entrance on the Spire.
    local t = Scene({ level = 56, name = "map-pins", zoneName = "Burning Steppes", mapID = 1428, wishes = { 2291, 230 }, mark = 2291,
        tipFor = { [230] = true, [2291] = true },
        fixture = "level 56 Alliance hunter; one wish from Lower Blackrock Spire and one from Blackrock Depths; Mark entrance used on Blackrock Spire; no gains yet" })
    local shared, single = 0, 0
    for _, p in ipairs(t.pins) do if p.insts > 1 then shared = shared + 1 else single = single + 1 end end
    check(shared >= 1 and single >= 1, "map-pins: one single and one shared entrance")
    -- The same zoomed in (canvas scale 2): the pins stay 22 on screen.
    Scene({ level = 56, name = "map-pins-zoom2", zoneName = "Burning Steppes (zoomed, canvas scale 2)", mapID = 1428, wishes = { 2291 }, mark = 2291,
        tipFor = {}, zoom = 2,
        fixture = "canvas scale 2: pin scale 0.5, on screen 22; the crop shows the map's top-left quarter" })
    -- Tirisfal Glades: a shared entrance (Scarlet Monastery, four wings) at level 38.
    Scene({ level = 38, name = "map-pins-tirisfal", zoneName = "Tirisfal Glades", mapID = TIRISFAL, wishes = { 1893 }, mark = 1891,
        tipFor = { [1891] = true },
        fixture = "level 38 Alliance hunter; one wish from the Armory; Mark entrance used on Scarlet Monastery; no gains yet" })
    -- No entrance art in the client: the accent tile and the outline ring.
    Scene({ level = 56, name = "map-pins-fallback", zoneName = "Burning Steppes (no entrance atlas)", mapID = 1428, wishes = { 2291 }, mark = 2291,
        tipFor = {}, noAtlas = true,
        fixture = "C_Texture.GetAtlasInfo answers nothing: fallback tiles and the 26 x 26 outline ring" })
end

-- Settings › Loot › Map (its one home, on by default) and Home › On screen.
local function WindowTrace(ns, f, name, fixture, keep)
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    f:SetSize(940, 620)
    Layout.Root(f, 940, 620)
    Layout.Settle()
    local t = Trace.Window(f, name, 940, 620, fixture, keep)
    if TRACE_OUT then TRACE_OUT[#TRACE_OUT + 1] = { name = name .. "-940x620", json = t, text = Trace.Text(t) } end
    return t
end

scenarios.loot_pins_trace_settings = function()
    local ns = Boot(16001)
    Layout.Enable()
    ns.Options.OpenSection("loot")
    for _ = 1, 50 do MOCK.Tick(0.02) end
    -- Scrolled so the Map group sits near the top of the page.
    local label
    for _, x in ipairs(MOCK.frames) do
        if x._kind == "FontString" and x._text == "Dungeon entrances on the world map" and x._parent and x._parent._kind == "CheckButton" then label = x end
    end
    check(label, "the Map row exists")
    local cb = label._parent
    local scroll = cb._parent
    while scroll and scroll._kind ~= "ScrollFrame" do scroll = scroll._scrollParent or scroll._parent end
    local y = cb._points[1] and cb._points[1][3] or 0
    if type(cb._points[1][2]) == "number" then y = cb._points[1][3] end
    if scroll then
        -- The page was built before the layout helper watched scroll children.
        if scroll._child then scroll._child._scrollParent = scroll end
        scroll:SetVerticalScroll(math.max(0, -y - 90))
    end
    for _ = 1, 10 do MOCK.Tick(0.02) end
    Layout.Settle()
    local f = _G[ns.FRAME .. "OptionsWindow"]
    check(f and f:IsShown(), "Settings open")
    local t = WindowTrace(ns, f, "settings-loot-map", "Settings › Loot, scrolled to the Map group: its one row, on by default")
    local row
    for _, x in ipairs(t.frames) do if x.text == "Dungeon entrances on the world map" then row = x end end
    if not row then
        local chain = {}
        local x = label
        while x do chain[#chain + 1] = tostring(x._kind) .. ":" .. tostring(x._shown) .. ":" .. tostring(Layout.Rect(x) ~= nil) x = x._parent end
        check(false, "the row is traced (scroll " .. tostring(scroll and scroll._vscroll) .. ", y " .. tostring(y) .. ") " .. table.concat(chain, " < "))
    end
    check(cb:GetChecked(), "checked")
    check(TALODDB.lootMapPins == true, "on by default")
    ns.Nav.Go("home")
    MOCK.Tick(0.1)
    local home = _G[ns.FRAME .. "MainMenu"]
    check(home and home:IsShown(), "Home open")
    t = WindowTrace(ns, home, "home-on-screen", "Home, the On screen card with the Dungeon entrance pins row")
    local pinsRow
    for _, x in ipairs(t.frames) do if x.text == "Dungeon entrance pins" then pinsRow = x end end
    check(pinsRow, "Home row traced")
end
