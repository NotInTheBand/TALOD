-- TALOD - dungeon and raid entrance pins on the game's world map (Loot page,
-- build spec section 16): one pin per entrance on the zone map that holds it,
-- the game's own entrance icon (else a square accent tile with the Loot glyph),
-- a count tag on a shared entrance, a star when something on your wishlist
-- drops there, a tooltip, and clicks that open Loot › Journal or mark the
-- entrance (one waypoint per click).
--
-- Static places only (entrances from the Loot data): nothing live, no creature
-- or player positions, nothing sent. Setting lootMapPins (on by default; Settings
-- › Loot › Map, Home › On screen); off empties the map at once.
--
-- How it touches the map, and why:
-- * One data provider of our own, added once with WorldMapFrame:AddDataProvider,
--   only out of combat (at PLAYER_LOGIN, else at the next PLAYER_REGEN_ENABLED).
--   It is never removed: with the setting off it draws nothing.
-- * The pins are our own Buttons on the map's canvas. The map's pin pools,
--   pin templates and pin positioning are never used: those run inside the
--   map's own code, and anything an addon puts there can spread into it.
-- * TALOD never opens, switches or closes the world map in combat (on the
--   newer engine C_RestrictedActions says when addons are held back; Classic
--   Era has no such API and only combat lockdown counts). A click in combat
--   opens only the Loot page.
--
-- New file (a game restart loads it): other files reach it through
-- `ns.LootPins`, guarded.
local ADDON_NAME, ns = ...

local Style = ns.Style
local COLORS = Style.COLORS

local P = {}
ns.LootPins = P

P.PIN = 22          -- the icon, on screen at every zoom
P.HIT = 26          -- the hit area
P.MERGE = 0.015     -- entrances closer than this on the map are one pin
P.LEVEL_NAME = "PIN_FRAME_LEVEL_DUNGEON_ENTRANCE"
P.LEVEL_FALLBACK = 2000
P.ATLAS = { dungeon = "Dungeon", raid = "Raid" }
P.HIGHLIGHT_ATLAS = "common-roundhighlight"
-- The lit ring: the same soft round glow in accent; without it, a 1 unit
-- accent square outline of RING x RING that pulses the same way.
P.RING_ATLAS = "common-roundhighlight"
P.RING = 26
P.PULSE = { from = 1, to = 2.6, alphaFrom = 0.9, seconds = 1.2 }

local function DB() return ns.DB and ns.DB() end
local function L() return ns.Loot end
local function UI() return ns.LootUI end
local function Num(x) return type(x) == "number" and x == x end

function P.Enabled()
    local d = DB()
    return not (d and d.lootMapPins == false)
end

---------------------------------------------------------------------------
-- Combat and restrictions
---------------------------------------------------------------------------
-- True while TALOD must leave the world map alone: combat lockdown, or (12.x)
-- the game's addon restrictions. Era has no C_RestrictedActions. An answer
-- that cannot be read counts as restricted (second value "unknown"): a click
-- then leaves the map open. [VERIFY] the 12.x function names.
function P.Restricted()
    if InCombatLockdown and InCombatLockdown() then return true, "combat" end
    if ns.InCombat and ns.InCombat() then return true, "combat" end
    local R = C_RestrictedActions
    if type(R) ~= "table" then return false end
    for _, name in ipairs({ "IsAddOnRestrictionActive", "IsRestricted" }) do
        local fn = R[name]
        if type(fn) == "function" then
            local ok, v = pcall(fn)
            if not ok then return true, "unknown" end
            v = ns.Secret and ns.Secret.Value(v) or v
            if v == true then return true, "restricted" end
            if v == nil then return true, "unknown" end
        end
    end
    return false
end

---------------------------------------------------------------------------
-- The game's art, asked once per name
---------------------------------------------------------------------------
local atlasKnown = {}
function P.HasAtlas(name)
    if atlasKnown[name] ~= nil then return atlasKnown[name] end
    local ok, info = false, nil
    if C_Texture and type(C_Texture.GetAtlasInfo) == "function" then ok, info = pcall(C_Texture.GetAtlasInfo, name) end
    atlasKnown[name] = (ok and type(info) == "table") and true or false
    return atlasKnown[name]
end

---------------------------------------------------------------------------
-- Entrances by map: { [uiMapID] = { { key, zone, x, y, insts = { inst, ... } } } }
-- Spots within MERGE of any spot of a group join it; wings sorted by level.
---------------------------------------------------------------------------
local function Near(a, b) return math.abs(a.x - b.x) <= P.MERGE and math.abs(a.y - b.y) <= P.MERGE
    and ((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) <= P.MERGE ^ 2 end

local function CommonName(insts)
    if #insts == 1 then return insts[1].name end
    local head = insts[1].name:match("^(.-):")
    if head then
        local all = true
        for _, inst in ipairs(insts) do if inst.name:match("^(.-):") ~= head then all = false break end end
        if all then return head end
    end
    -- "Lower Blackrock Spire" and "Upper Blackrock Spire": the words they end with.
    local words = {}
    for w in insts[1].name:gmatch("%S+") do words[#words + 1] = w end
    local keep = #words
    for i = 2, #insts do
        local other = {}
        for w in insts[i].name:gmatch("%S+") do other[#other + 1] = w end
        local n = 0
        while n < keep and n < #other and words[#words - n] == other[#other - n] do n = n + 1 end
        keep = n
    end
    if keep > 0 then return table.concat(words, " ", #words - keep + 1) end
    local names = {}
    for _, inst in ipairs(insts) do names[#names + 1] = inst.name end
    return table.concat(names, " / ")
end
P.CommonName = CommonName

local function WingName(inst, shared)
    if shared and inst.name:sub(1, #shared + 1) == shared .. ":" then
        return (inst.name:sub(#shared + 2):gsub("^%s+", ""))
    end
    return inst.name
end
P.WingName = WingName

-- list: the instances (the Loot data's by default; tests pass their own).
local function BuildIndex(list)
    local byMap = {}
    local lt = L()
    for _, inst in ipairs(list or (lt and lt.Instances and lt.Instances()) or {}) do
        local e = inst.entrance
        if type(e) == "table" and Num(e.zone) and Num(e.x) and Num(e.y) then
            local list = byMap[e.zone]
            if not list then list = {} byMap[e.zone] = list end
            local into
            for _, g in ipairs(list) do
                for _, s in ipairs(g.spots) do if Near(s, e) then into = g break end end
                if into then break end
            end
            if into then
                into.insts[#into.insts + 1] = inst
                into.spots[#into.spots + 1] = e
            else
                list[#list + 1] = { zone = e.zone, x = e.x, y = e.y, insts = { inst }, spots = { e } }
            end
        end
    end
    for zone, list in pairs(byMap) do
        for i, g in ipairs(list) do
            table.sort(g.insts, function(a, b)
                local la, lb = a.minLevel or 999, b.minLevel or 999
                if la ~= lb then return la < lb end
                return a.name < b.name
            end)
            -- The pin sits at the spots' middle.
            local sx, sy = 0, 0
            for _, s in ipairs(g.spots) do sx, sy = sx + s.x, sy + s.y end
            g.x, g.y = sx / #g.spots, sy / #g.spots
            g.key = zone .. ":" .. i
            g.name = CommonName(g.insts)
            -- Wings of one place share its instance map (Scarlet Monastery, Blackrock Spire); anything
            -- else at one spot is unrelated instances. The Raid icon when any of them is a raid.
            local parent = g.insts[1].map
            g.wings = #g.insts > 1 and parent ~= nil
            g.kind = "dungeon"
            for _, inst in ipairs(g.insts) do
                if inst.map ~= parent then g.wings = false end
                if inst.kind == "raid" then g.kind = "raid" end
            end
        end
    end
    return byMap
end

P.BuildIndex = BuildIndex

function P.Index()
    local D = ns.Data
    if D and D.Memo and D.Key then return D.Memo("lootPins", D.Key({ "loot" }), BuildIndex) end
    return BuildIndex()
end

function P.Groups(mapID) return P.Index()[mapID] or {} end

---------------------------------------------------------------------------
-- What a pin says
---------------------------------------------------------------------------
local function PlayerLevel()
    local l = UnitLevel and ns.Secret and ns.Secret.Call(UnitLevel, "player")
    return (Num(l) and l > 0) and l or nil
end

local function Plural(n, one) return n .. " " .. (n == 1 and one or (one .. "s")) end
local function Hex(tone) return Style.ToneHex(tone) end

-- Wished items per instance from the last sorted wishlist (never built here:
-- a refresh only reads; the page builds it in the background).
local function WishCounts()
    local v = ns.Data and ns.Data.Peek and ns.Data.Peek("lootui:wish")
    if type(v) == "table" and type(v.byInstance) == "table" then return v.byInstance end
    local ui = UI()
    if ui and ui.WishDataSoon and not P.askedWish then
        P.askedWish = true
        pcall(ui.WishDataSoon)
    end
    return {}
end

local function Upgrades(id)
    local ui = UI()
    return ui and ui.UpgradesAt and ui.UpgradesAt(id) or nil
end

-- The level band as { text, tone }: plain when it fits you, muted with a word
-- when it does not, the unknown tag when not known. Never a safety tone.
function P.LevelValue(inst)
    local lo, hi = inst.minLevel, inst.maxLevel
    if not Num(lo) then return { Style.TagText("?", "unknown"), "unknown" } end
    local band = (Num(hi) and hi ~= lo) and (lo .. "\226\128\147" .. hi) or tostring(lo)
    local lvl = PlayerLevel()
    if lvl and Num(hi) and lvl > hi then return { band .. "  \194\183  below your level", "muted" } end
    if lvl and lvl < lo then return { band .. "  \194\183  from " .. lo, "muted" } end
    return { band, "value" }
end

-- "For you": { text (with colour codes), tone }. The place's upgrades in the Loot page's words
-- (LootUI.PlaceGainWords: firm upgrades; else partly unknown or ? in the unknown tone; "nothing
-- better" only when every drop gains nothing).
local function PlaceWords(up)
    local ui = UI()
    if ui and ui.PlaceGainWords then return ui.PlaceGainWords(up) end
    return { Style.TagText("upgrades", "unknown"), "unknown" }
end
function P.ForYouValue(inst)
    local up = Upgrades(inst.id)
    local wish = WishCounts()[inst.id]
    local words = PlaceWords(up)
    local parts, tone = { words[1] }, words[2]
    if wish and wish > 0 then parts[#parts + 1] = Hex("accent") .. wish .. " on your wishlist|r" end
    return { table.concat(parts, Hex("muted") .. "  \194\183  |r"), tone, wish = wish }
end

local function KindWord(kind) return kind == "raid" and "Raid" or "Dungeon" end

local function SizePart(inst)
    local s = L() and L().SizeText and L().SizeText(inst) or nil
    if s == nil or s == tostring(ns.UNKNOWN) or s == "?" then return Style.TagText("?", "unknown") .. Hex("muted") .. " players" end
    return s .. " players"
end

-- The star glyph inline (Glyphs2.tga is 128 x 32, four 32 cells; cell 0 is
-- the filled star, Style.GLYPHS2.star), or nil when the media is missing.
local function StarText()
    if Style.HasMedia() and Style.HasGlyphs2 and Style.HasGlyphs2() then
        local c = Style.ToneColor("accent")
        return string.format("|T%s:12:12:0:0:128:32:0:32:0:32:%d:%d:%d|t", Style.MEDIA2,
            math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
    end
    return nil
end
P.StarText = StarText

-- A wing's wishlist count: "1" and the star, or "1 on your wishlist" without the media.
local function WishMark(n)
    local star = StarText()
    if star then return Hex("accent") .. n .. "|r " .. star end
    return Hex("accent") .. n .. " on your wishlist|r"
end

-- The tooltip as data: { { "title" | "line" | "pair" | "hint", text, value, tone } }.
-- The renderer (P.ShowTip) and the tests read the same list.
function P.TipLines(g)
    local out = {}
    local function Add(kind, text, value, tone) out[#out + 1] = { kind = kind, text = text, value = value, tone = tone } end
    if #g.insts == 1 then
        local inst = g.insts[1]
        Add("title", inst.name, nil, "title")
        Add("line", KindWord(inst.kind) .. "  \194\183  " .. SizePart(inst), nil, "muted")
        local lv = P.LevelValue(inst)
        Add("pair", "Level", lv[1], lv[2])
        local fy = P.ForYouValue(inst)
        Add("pair", "For you", fy[1], fy[2])
        Add("hint", "Click: open in Loot \226\128\186 Journal", nil, "hint")
        return out
    end
    Add("title", g.name, nil, "title")
    if g.wings then
        Add("line", KindWord(g.kind) .. "  \194\183  " .. #g.insts .. " wings  \194\183  " .. SizePart(g.insts[1]), nil, "muted")
    else
        Add("line", #g.insts .. " instances", nil, "muted")
    end
    for _, inst in ipairs(g.insts) do
        local lv = P.LevelValue(inst)
        local fy = P.ForYouValue(inst)
        local up = Upgrades(inst.id)
        local upText = PlaceWords(up)[1]
        local value = (lv[2] == "unknown" and lv[1] or (Hex(lv[2] == "value" and "t1" or "muted") .. lv[1]:gsub("  \194\183  .*$", "") .. "|r"))
            .. "  " .. upText .. ((fy.wish and fy.wish > 0) and (Hex("muted") .. "  \194\183  |r" .. WishMark(fy.wish)) or "")
        Add("pair", g.wings and WingName(inst, g.name) or inst.name, value, lv[2] == "muted" and "muted" or (up and "value" or "unknown"))
    end
    Add("hint", g.wings and "Click: choose a wing" or "Click: choose an instance", nil, "hint")
    return out
end

function P.ShowTip(pin)
    local g = pin.group
    if not g then return end
    local Tip = ns.Tooltip
    local t = Tip.Open(pin, "ANCHOR_RIGHT")
    for _, l in ipairs(P.TipLines(g)) do
        if l.kind == "title" then t:Title(l.text)
        elseif l.kind == "line" then t:Line(l.text, l.tone)
        elseif l.kind == "pair" then t:Pair(l.text, l.value, (l.tone == "unknown" or l.tone == "good") and "value" or l.tone)
        elseif l.kind == "hint" then t:Hint(l.text) end
    end
    t:Show()
end

---------------------------------------------------------------------------
-- Clicks
---------------------------------------------------------------------------
local function CloseMapIfAllowed()
    if P.Restricted() then return false end
    local map = WorldMapFrame
    if map and map.IsShown and map:IsShown() and HideUIPanel then
        pcall(HideUIPanel, map)
        return true
    end
    return false
end

-- Loot › Journal on one instance; wings: the ids of the shared entrance.
function P.OpenInstance(id, wings)
    CloseMapIfAllowed()
    local lt = L()
    if not (lt and lt.Open) then return false end
    local arg = { instance = id }
    if type(wings) == "table" and #wings > 1 then arg.wings = wings end
    return lt.Open("journal", nil, arg)
end

local function WingIds(g)
    local ids = {}
    for _, inst in ipairs(g.insts) do ids[#ids + 1] = inst.id end
    return ids
end

-- The waypoint whose lit pin the map has already shown and closed: a pin is
-- lit while our own mark sits on it, until the map closes once.
local done
local seen        -- our mark, once a pin showed it lit since the map opened

local function OurMark(g)
    local ours = L() and L().OurWaypoint and L().OurWaypoint()
    if type(ours) ~= "table" or ours.map ~= g.zone then return nil end
    for _, s in ipairs(g.spots) do
        if math.abs((ours.x or -1) - s.x) < 1e-3 and math.abs((ours.y or -1) - s.y) < 1e-3 then return ours end
    end
    if math.abs((ours.x or -1) - g.x) < 1e-3 and math.abs((ours.y or -1) - g.y) < 1e-3 then return ours end
    return nil
end

function P.Mark(g)
    local lt = L()
    if not (lt and lt.Waypoint) then return false end
    local inst = g.insts[1]
    local e = inst.entrance or g
    local ok = lt.Waypoint(g.zone, e.x, e.y, g.name .. " entrance")
    if ok then
        done = nil
        P.Refresh()
    end
    return ok
end

local function LevelBand(g)
    local lo, hi
    for _, inst in ipairs(g.insts) do
        if Num(inst.minLevel) then lo = math.min(lo or 999, inst.minLevel) end
        if Num(inst.maxLevel) then hi = math.max(hi or 0, inst.maxLevel) end
    end
    if not lo then return Style.TagText("?", "unknown") end
    return (hi and hi ~= lo) and (lo .. "\226\128\147" .. hi) or tostring(lo)
end

function P.WingMenu(g)
    local items = {}
    local ids = WingIds(g)
    for _, inst in ipairs(g.insts) do
        local lv = P.LevelValue(inst)
        -- Wings open with their siblings as chips; unrelated instances alone.
        items[#items + 1] = { label = g.wings and WingName(inst, g.name) or inst.name,
            notes = { { (lv[1]:gsub("  \194\183  .*$", "")), "muted" } },
            pick = function() P.OpenInstance(inst.id, g.wings and ids or nil) end }
    end
    items[#items + 1] = { header = "" }
    items[#items + 1] = { label = "Mark entrance", notes = { { OurMark(g) and "marked" or "one waypoint", "muted" } },
        pick = function() P.Mark(g) end }
    return { title = g.name, sub = g.wings and "open a wing in Loot \226\128\186 Journal" or "open in Loot \226\128\186 Journal",
        items = items }
end

-- Right click: a shared pin gets the same menu as a left click; a single
-- pin gets Open in Loot and Mark entrance.
function P.RightMenu(g)
    if #g.insts > 1 then return P.WingMenu(g) end
    local first = g.insts[1]
    return { title = g.name, sub = KindWord(g.kind) .. "  \194\183  level " .. LevelBand(g), items = {
        { label = "Open in Loot", pick = function() P.OpenInstance(first.id) end },
        { label = "Mark entrance", notes = { { OurMark(g) and "marked" or "one waypoint", "muted" } }, pick = function() P.Mark(g) end },
    } }
end

function P.Click(pin, button)
    local g = pin.group
    if not g then return end
    ns.Tooltip.HideFor(pin)
    if button == "RightButton" then
        P.lastMenu = P.RightMenu(g)
        Style.ContextMenu(pin, P.lastMenu)
    elseif #g.insts > 1 then
        P.lastMenu = P.WingMenu(g)
        Style.ContextMenu(pin, P.lastMenu)
    else
        P.lastMenu = nil
        P.OpenInstance(g.insts[1].id)
    end
end

---------------------------------------------------------------------------
-- Pins: our own Buttons on the canvas, reused
---------------------------------------------------------------------------
local map, canvas, provider
local pins, used = {}, 0
P.pins = pins

local function PinLevel()
    local level
    local ok = pcall(function()
        local mgr = map.GetPinFrameLevelsManager and map:GetPinFrameLevelsManager()
        if mgr and mgr.GetValidFrameLevel then level = mgr:GetValidFrameLevel(P.LEVEL_NAME) end
    end)
    if ok and Num(level) then return level, "manager" end
    local base = canvas and canvas.GetFrameLevel and canvas:GetFrameLevel() or 1
    return base + P.LEVEL_FALLBACK, "fallback"
end

local function Pulse(self, elapsed)
    local r = self.ring
    self.t = ((self.t or 0) + (elapsed or 0)) % P.PULSE.seconds
    local f = self.t / P.PULSE.seconds
    r:SetScale(P.PULSE.from + (P.PULSE.to - P.PULSE.from) * f)
    r:SetAlpha(P.PULSE.alphaFrom * (1 - f))
end

local function NewPin()
    local b = CreateFrame("Button", nil, canvas)
    b:SetSize(P.HIT, P.HIT)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    -- Fallback tile: black edge, accent fill, the Loot glyph.
    b.edge = b:CreateTexture(nil, "ARTWORK", nil, 0)
    b.edge:SetSize(P.PIN, P.PIN)
    b.edge:SetPoint("CENTER")
    b.edge:SetColorTexture(0, 0, 0, 1)
    b.tile = b:CreateTexture(nil, "ARTWORK", nil, 1)
    b.tile:SetSize(P.PIN - 2, P.PIN - 2)
    b.tile:SetPoint("CENTER")
    Style.Fill(b.tile, COLORS.accent)
    b.glyph = Style.Glyph(b, "chest", 14, "onAccent", "OVERLAY")
    b.glyph:SetPoint("CENTER")
    -- The game's entrance icon.
    b.icon = b:CreateTexture(nil, "ARTWORK", nil, 2)
    b.icon:SetSize(P.PIN, P.PIN)
    b.icon:SetPoint("CENTER")
    b.hl = b:CreateTexture(nil, "BACKGROUND")
    b.hl:SetSize(P.PIN + 10, P.PIN + 10)
    b.hl:SetPoint("CENTER")
    b.hl:Hide()
    -- Count tag (bottom-right) and wishlist star (top-right).
    b.badge = CreateFrame("Frame", nil, b)
    b.badge:SetHeight(13)
    b.badge:SetPoint("CENTER", b.edge, "BOTTOMRIGHT", -1, 2)
    b.badge.bg = b.badge:CreateTexture(nil, "BACKGROUND")
    b.badge.bg:SetAllPoints()
    b.badge.bg:SetColorTexture(0, 0, 0, 1)
    b.badge.text = Style.Text(b.badge, "label", "CENTER")
    b.badge.text:SetPoint("CENTER", 0, 0)
    b.badge.text:SetTextColor(COLORS.t1[1], COLORS.t1[2], COLORS.t1[3], 1)
    b.star = Style.Glyph(b, "star", 12, "accent", "OVERLAY")
    b.star:SetPoint("CENTER", b.edge, "TOPRIGHT", -1, -1)
    -- Lit: a ring that pulses outward.
    b.ring = CreateFrame("Frame", nil, b)
    b.ring:SetSize(P.RING, P.RING)
    b.ring:SetPoint("CENTER")
    if P.HasAtlas(P.RING_ATLAS) then
        b.ring.tex = b.ring:CreateTexture(nil, "BACKGROUND")
        b.ring.tex:SetAllPoints()
        b.ring.tex:SetAtlas(P.RING_ATLAS)
        b.ring.tex:SetVertexColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
        b.ring.look, b.ring.atlas = "atlas", P.RING_ATLAS
    else
        -- The client lacks the glow: a 1 unit accent square outline, pulsing the same way.
        b.ring.edges = Style.Border(b.ring, COLORS.accent)
        b.ring.look, b.ring.atlas = "outline", nil
    end
    b.ring:Hide()
    b:SetScript("OnEnter", function(self)
        if P.HasAtlas(P.HIGHLIGHT_ATLAS) then
            self.hl:SetAtlas(P.HIGHLIGHT_ATLAS)
            self.hl:Show()
        else
            local s = math.floor(P.PIN * 1.15 + 0.5)
            self.icon:SetSize(s, s)
            self.edge:SetSize(s, s)
            self.tile:SetSize(s - 2, s - 2)
        end
        P.ShowTip(self)
    end)
    b:SetScript("OnLeave", function(self)
        self.hl:Hide()
        self.icon:SetSize(P.PIN, P.PIN)
        self.edge:SetSize(P.PIN, P.PIN)
        self.tile:SetSize(P.PIN - 2, P.PIN - 2)
        ns.Tooltip.HideFor(self)
    end)
    -- The click acts on the entrance the pin showed when the press began.
    b:SetScript("OnMouseDown", function(self) self.pressKey = self.group and self.group.key end)
    b:SetScript("OnClick", function(self, button)
        local k = self.pressKey
        self.pressKey = nil
        if k and self.group and k ~= self.group.key then return end
        P.Click(self, button)
    end)
    return b
end

local function CanvasScale()
    local s = map and map.GetCanvasScale and map:GetCanvasScale()
    return (Num(s) and s > 0) and s or 1
end

local function Place(b)
    local g = b.group
    local scale = 1 / CanvasScale()
    b:SetScale(scale)
    local w, h = canvas:GetWidth() or 0, canvas:GetHeight() or 0
    b:ClearAllPoints()
    -- Offsets are in the pin's own units: divided by its scale.
    b:SetPoint("CENTER", canvas, "TOPLEFT", (w * g.x) / scale, -(h * g.y) / scale)
end

local function Fill(b, g)
    b.group = g
    local name = P.ATLAS[g.kind] or P.ATLAS.dungeon
    if P.HasAtlas(name) then
        b.icon:SetAtlas(name)
        b.icon:Show()
        b.edge:Hide() b.tile:Hide() b.glyph:Hide()
        b.look, b.atlas = "atlas", name
    else
        b.icon:Hide()
        b.edge:Show() b.tile:Show() b.glyph:Show()
        b.look, b.atlas = "fallback", nil
    end
    local n = #g.insts
    if n > 1 then
        b.badge.text:SetText(tostring(n))
        b.badge:SetWidth(math.max(13, math.floor((b.badge.text:GetStringWidth() or 6) + 6)))
        b.badge:Show()
    else
        b.badge:Hide()
    end
    local wishes = WishCounts()
    local wished = false
    for _, inst in ipairs(g.insts) do if (wishes[inst.id] or 0) > 0 then wished = true break end end
    b.star:SetShown(wished)
    -- Lit after our Mark entrance, until the map closes.
    local ours = OurMark(g)
    local on = ours ~= nil and ours ~= done
    b.lit = on and ours or nil
    if on then
        seen = ours
        b.ring:Show()
        b.t = 0
        b:SetScript("OnUpdate", Pulse)
    else
        b.ring:Hide()
        b:SetScript("OnUpdate", nil)
    end
    b:SetFrameLevel((PinLevel()))
end

function P.HideAll()
    for i = 1, #pins do
        local b = pins[i]
        b:Hide()
        b:SetScript("OnUpdate", nil)
        b.group, b.lit = nil, nil
    end
    used = 0
end

-- Where the client draws its own entrance icon on this map (12.x encounter
-- journal answer), so TALOD adds no second one. [VERIFY C.9]
local function GameEntrances(mapID)
    local EJ = C_EncounterJournal
    if not (EJ and type(EJ.GetDungeonEntrancesForMap) == "function") then return nil end
    local ok, list = pcall(EJ.GetDungeonEntrancesForMap, mapID)
    if not ok or type(list) ~= "table" or #list == 0 then return nil end
    local out = {}
    for _, e in ipairs(list) do
        local pos = e.position
        local x, y
        if type(pos) == "table" then
            if pos.GetXY then local okXY, a, b = pcall(pos.GetXY, pos) if okXY then x, y = a, b end else x, y = pos.x, pos.y end
        end
        if Num(x) and Num(y) then out[#out + 1] = { x = x, y = y } end
    end
    return #out > 0 and out or nil
end
P.GameEntrances = GameEntrances

function P.Refresh()
    if not (map and canvas) then return 0 end
    P.HideAll()
    if not P.Enabled() then return 0 end
    local mapID = map.GetMapID and map:GetMapID()
    if not Num(mapID) then return 0 end
    local game = GameEntrances(mapID)
    for _, g in ipairs(P.Groups(mapID)) do
        local skip = false
        if game then for _, e in ipairs(game) do if Near(e, g) then skip = true break end end end
        if not skip then
            used = used + 1
            local b = pins[used]
            if not b then b = NewPin() pins[used] = b end
            Fill(b, g)
            Place(b)
            b:Show()
        end
    end
    return used
end

function P.Rescale()
    for i = 1, used do if pins[i].group then Place(pins[i]) end end
end

function P.Shown()
    local out = {}
    for i = 1, used do if pins[i]:IsShown() then out[#out + 1] = pins[i] end end
    return out
end

---------------------------------------------------------------------------
-- The provider: added once, out of combat
---------------------------------------------------------------------------
local attached, deferred, why = false, false, "not tried"

local function MakeProvider()
    local p = CreateFromMixins(MapCanvasDataProviderMixin)
    function p:OnAdded(owningMap)
        map = owningMap
        self.owningMap = owningMap
        canvas = owningMap.GetCanvas and owningMap:GetCanvas() or owningMap
    end
    function p:OnRemoved() P.HideAll() end
    function p:RemoveAllData() P.HideAll() end
    function p:RefreshAllData() P.Refresh() end
    function p:OnShow() end
    function p:OnMapChanged() P.Refresh() end
    function p:OnCanvasScaleChanged() P.Rescale() end
    -- The map closed: a lit pin has been seen; it stays dark until the next mark.
    function p:OnHide()
        if seen then done, seen = seen, nil end
        P.HideAll()
    end
    return p
end

function P.Attach()
    if attached then return true end
    -- Out of combat lockdown is what matters for adding it; an unreadable
    -- restriction answer does not hold it back for ever.
    local held, reason = P.Restricted()
    if held and reason ~= "unknown" then
        deferred, why = true, "waiting for combat to end"
        return false, why
    end
    local wm = WorldMapFrame
    if not (wm and type(wm.AddDataProvider) == "function" and type(MapCanvasDataProviderMixin) == "table"
        and type(CreateFromMixins) == "function") then
        why = "no world map provider API"
        return false, why
    end
    local ok, err = pcall(function()
        provider = MakeProvider()
        wm:AddDataProvider(provider)
        if not map then provider:OnAdded(wm) end
    end)
    if ok then
        attached, deferred, why = true, false, "attached"
    else
        provider, why = nil, "failed: " .. tostring(err)
    end
    return attached, why
end

function P.Attached() return attached end
function P.Status() return attached, why, deferred end
function P.Provider() return provider end

-- The setting changed (Settings, Home): the map follows at once.
function P.SettingChanged()
    if map and map.IsShown and map:IsShown() then P.Refresh() elseif not P.Enabled() then P.HideAll() end
end

---------------------------------------------------------------------------
-- Probe lines (/talod probe, research check C.12)
---------------------------------------------------------------------------
local function ProbeLines()
    local out = {}
    local a, w = P.Status()
    out[#out + 1] = "map pins: provider " .. (a and "attached" or ("not attached (" .. tostring(w) .. ")"))
        .. ", setting " .. (P.Enabled() and "on" or "off")
    out[#out + 1] = "map pins: atlas Dungeon " .. (P.HasAtlas("Dungeon") and "found" or "missing") .. ", Raid "
        .. (P.HasAtlas("Raid") and "found" or "missing") .. ", " .. P.HIGHLIGHT_ATLAS .. " "
        .. (P.HasAtlas(P.HIGHLIGHT_ATLAS) and "found" or "missing")
    local level, from = "?", "no map"
    if map then
        local ok = pcall(function()
            local mgr = map.GetPinFrameLevelsManager and map:GetPinFrameLevelsManager()
            if mgr and mgr.GetValidFrameLevel then level = tostring(mgr:GetValidFrameLevel(P.LEVEL_NAME)) from = "manager" end
        end)
        if not ok or from ~= "manager" then from = "fallback" end
    end
    out[#out + 1] = "map pins: frame level " .. P.LEVEL_NAME .. " " .. level .. " (" .. from .. "), restricted now: "
        .. (P.Restricted() and "yes" or "no")
    return out
end
P.ProbeLines = ProbeLines

do
    local lt = L()
    if lt and lt.ProbeLines then
        local before = lt.ProbeLines
        function lt.ProbeLines()
            local out = before() or {}
            local ok, lines = pcall(ProbeLines)
            if ok then for _, l in ipairs(lines) do out[#out + 1] = l end end
            return out
        end
    end
end

---------------------------------------------------------------------------
-- Settings › Loot › Map (its one home) and the module
---------------------------------------------------------------------------
if ns.Loot and ns.Options and ns.Options.AddSettings then
    ns.Options.AddSettings({
        { id = "loot.set.mapPins", key = "lootMapPins", label = "Dungeon entrances on the world map", home = "settings/loot",
            type = "preference", quick = "Home > On screen" },
    })
end
if ns.Loot and ns.Options and ns.Options.AddSection then
    local W = ns.Options.Widgets
    ns.Options.AddSection("loot", { groups = {
        { label = "Map", build = function(p, y)
            return (W.Checkbox(p, y, "lootMapPins", "Dungeon entrances on the world map",
                "The game's entrance icon over each dungeon and raid entrance on its zone map. Hover: what is in it for you; "
                .. "click: open it in Loot. Places only: nothing live is shown, nothing is sent.", nil, nil,
                { onChange = function() P.SettingChanged() end }))
        end },
    } })
end

-- The world map may load after login on some clients: try again when it does.
local loader = CreateFrame("Frame")
if ns.RegisterEventSafe then ns.RegisterEventSafe(loader, "ADDON_LOADED") end
loader:SetScript("OnEvent", function(_, _, name)
    if attached or name ~= "Blizzard_WorldMap" then return end
    if ns.SafeCall then ns.SafeCall(P.Attach) else pcall(P.Attach) end
end)

ns.RegisterModule("LootPins", {
    defaults = { lootMapPins = true },
    events = { "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED" },
    onEvent = function(event)
        if attached then return end
        if event == "PLAYER_REGEN_ENABLED" and not deferred then return end
        P.Attach()
    end,
})
