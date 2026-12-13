-- TALOD - the Overview (the Enemies nearby panel, grown tabs). A strip of
-- filter tabs (Overview.lua, OverviewUI.lua) sits over the rows; the first
-- tab, Enemies, is the panel as it was: one row per enemy player, live ones
-- sorted by threat, then recently seen ones fading out. Hover for details,
-- click a live row to target it (out of combat).
--
-- Targeting is a protected action, so clicks go through secure action buttons
-- (type "target", unit = the enemy's nameplate token). Secure buttons cannot
-- be moved, shown or hidden in combat: they are detached and hidden when
-- combat starts and come back when it ends.

local ADDON_NAME, ns = ...
local S = ns.Secret
local SD = ns.SecretDisplay

local Panel = {}
ns.Panel = Panel

local Style = ns.Style
local ROW_HEIGHT, DETAIL_HEIGHT, WIDTH, FOOTER, SUGLINE = 18, 15, 344, 22, 16
local HEADER = Style.FLOAT_BAR + 2   -- the floating title bar, then the rows
local INSET = 6                     -- content inset inside a row (after the accent bar)
local AURA_SIZE, AURA_X, AURA_FIT = 13, 186 + INSET, 10
local frame, rows, clicks = nil, {}, {}
local vitals, buffs, debuffs = {}, {}, {}          -- scratch, refilled per row
local tipVitals, tipBuffs, tipDebuffs = {}, {}, {} -- scratch for the tooltip
-- The power's name where the game gives none (the client's MANA, RAGE, ... strings come first).
local POWER_NAMES = { MANA = "Mana", RAGE = "Rage", ENERGY = "Energy", FOCUS = "Focus" }
local combatLocked = false
-- A button change asked for in combat: done at PLAYER_REGEN_ENABLED.
Panel.pendingClicks = false

local function db() return ns.DB() end

local CLASS_ICONS = "Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"
local FALLBACK_TCOORDS = {
    WARRIOR = {0, 0.25, 0, 0.25}, MAGE = {0.25, 0.49609375, 0, 0.25}, ROGUE = {0.49609375, 0.7421875, 0, 0.25},
    DRUID = {0.7421875, 0.98828125, 0, 0.25}, HUNTER = {0, 0.25, 0.25, 0.5}, SHAMAN = {0.25, 0.49609375, 0.25, 0.5},
    PRIEST = {0.49609375, 0.7421875, 0.25, 0.5}, WARLOCK = {0.7421875, 0.98828125, 0.25, 0.5},
    PALADIN = {0, 0.25, 0.5, 0.75},
}

-- A player's name as the panel writes it. Forever: "First Surname" when the
-- game gave the surname (UnitName's second value), else the first name
-- alone, never a guessed surname. Other clients and NPCs: the name as is.
function Panel.DisplayName(e)
    local name = e and e.name
    if name == nil or name == "" then return nil end
    if type(name) ~= "string" then return name end
    local second, G = e.realm, ns.Guild
    -- Kept on the entry: the same name and second value give the same text (no new string each update).
    if e.dnName == name and e.dnSecond == second and e.dnText then return e.dnText end
    local out = name
    if type(second) == "string" and second ~= "" and not name:find(" ", 1, true)
        and G and G.SplitNames and G.Normal and G.SplitNames() then
        local full = G.Normal(name .. "-" .. second)
        if type(full) == "string" and full:find(" ", 1, true) then out = (full:gsub("%-.*$", "")) end
    end
    e.dnName, e.dnSecond, e.dnText = name, second, out
    return out
end
local DisplayName = Panel.DisplayName

local function SetClassIcon(tex, classFile)
    local coords = (CLASS_ICON_TCOORDS and classFile and CLASS_ICON_TCOORDS[classFile]) or FALLBACK_TCOORDS[classFile or ""]
    if coords then
        tex:SetTexture(CLASS_ICONS)
        tex:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
    else
        tex:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end
end

---------------------------------------------------------------------------
-- Tooltip
---------------------------------------------------------------------------
local function AuraNames(list, n, hidden)
    local parts = {}
    for i = 1, n do
        local a = list[i]
        local s = a.name or "?"
        if a.count and a.count > 1 then s = s .. " x" .. a.count end
        if a.expires and a.duration and a.duration > 0 then
            local left = a.expires - GetTime()
            if left > 0 then s = s .. " (" .. ns.FormatAge(left) .. ")" end
        end
        if a.notable then s = ns.ColorCode(a.notable == "cc" and "threshold" or "danger") .. s .. "|r" end
        parts[#parts + 1] = s
    end
    if hidden > 0 then parts[#parts + 1] = ns.ColorCode("unknown") .. hidden .. " hidden by the game|r" end
    return #parts > 0 and table.concat(parts, ", ") or "none"
end

-- Live state in words. Hidden values read "?", never a reassuring default.
local function AddLiveLines(t, e)
    local v = ns.ReadVitals(e.unit, tipVitals)
    -- "Health 1327 / 3500 · 38%"; hidden, the same through the widgets where
    -- the game lets them draw it (a refused piece drops out, and the line
    -- with it when nothing is left), "?" where it does not.
    local allowed = SD.SinksAllowed(e.unit)
    if e.dead then
        t:Pair("Health", Style.HEX.muted .. "Dead|r")
    elseif v.hp and v.hpMax then
        t:Pair("Health", SD.Short(v.hp) .. " / " .. SD.Short(v.hpMax) .. " · " .. math.floor(v.hp / v.hpMax * 100 + 0.5) .. "%")
    elseif allowed and (type(v.hpRaw) ~= "nil" or type(v.hpMaxRaw) ~= "nil") then
        SD.TooltipLine(t, "Health", nil, SD.Amount(v.hp, v.hpRaw), SD.Amount(v.hpMax, v.hpMaxRaw), SD.HealthPercent(e.unit))
    else
        t:Pair("Health", "?", "unknown")
    end
    local label = v.powerToken and _G[v.powerToken]
    label = type(label) == "string" and label or POWER_NAMES[v.powerToken or ""] or "Power"
    if v.power and v.powerMax then
        t:Pair(label, SD.Short(v.power) .. " / " .. SD.Short(v.powerMax), ns.PowerColor(v.powerToken))
    elseif allowed and (type(v.powerRaw) ~= "nil" or type(v.powerMaxRaw) ~= "nil") then
        SD.TooltipLine(t, label, v.powerToken and ns.PowerColor(v.powerToken) or nil,
            SD.Amount(v.power, v.powerRaw), SD.Amount(v.powerMax, v.powerMaxRaw), nil)
    end
    if v.targetingYou == true then
        t:Pair("Targeting", "YOU", "danger")
    elseif v.targetingYou == nil then
        t:Pair("Targeting", "?", "unknown")
    else
        t:Pair("Targeting", v.targetName or "nobody")
    end
    if v.casting == "?" then
        if not (allowed and t:PairFormatted("Casting", "threshold", "%s", v.castingRaw)) then t:Pair("Casting", "?", "unknown") end
    elseif v.casting then
        t:Pair("Casting", v.casting, "threshold")
    end
    if v.casting then
        -- Forever hides whether a cast can be interrupted: no mark, "?" here.
        local no
        if not ns.IS_FOREVER then no = select(v.channeling and 7 or 8, S.CallMulti(8, v.channeling and UnitChannelInfo or UnitCastingInfo, e.unit)) end
        if type(no) == "boolean" then t:Pair("Interruptible", no and "no" or "yes") else t:Pair("Interruptible", "?", "unknown") end
    end
    t:Pair("In combat", v.inCombat == nil and "?" or (v.inCombat and "yes" or "no"), v.inCombat == nil and "unknown" or nil)
    local nb, hb = ns.ReadAuras(e.unit, "HELPFUL", 40, tipBuffs)
    local nd, hd = ns.ReadAuras(e.unit, "HARMFUL", 40, tipDebuffs)
    local buffs, debuffs = AuraNames(tipBuffs, nb, hb), AuraNames(tipDebuffs, nd, hd)
    local none = Style.HEX.muted .. "none|r"
    t:Line("Buffs: " .. (buffs == "none" and none or buffs), "good")
    t:Line("Debuffs: " .. (debuffs == "none" and none or debuffs), "bad")
end

local function ShowTooltip(owner, e, clickable)
    if not e then return end
    local t = ns.Tooltip.Open(owner)
    local unitShown = e.unit and t:Unit(e.unit) or false
    -- The Overview's other units (NPCs, friendly players, your group) have
    -- no PvP, rank or journal lines.
    local other = e.ovPlate or e.ovGroup
    if not unitShown then t:Title(other and (DisplayName(e) or "?") or ns.Alerts.Describe(e, true)) end
    local inRange = e.unit and (e.rangeOK == false and (ns.ColorCode("unknown") .. "? yd|r")) or nil
    t:Pair("Distance", inRange or (e.unit and ns.FormatRange(e.lo, e.hi)) or "not in view")
    if e.vanished then
        t:Line("Nameplate vanished close by: probably stealthed.", "danger")
    elseif not e.unit then
        t:Note("Last seen " .. ns.FormatAge(GetTime() - (e.lastSeen or 0)) .. " ago.")
    end
    if e.hostile == nil then
        t:Line(other and "The game hides whether this unit is hostile." or "The game hides whether this player is hostile.", "unknown")
    end
    if other then
        -- (no PvP line)
    elseif e.flagged == true then
        t:Line("PvP flagged", "danger")
    elseif e.flagged == nil then
        t:Line("PvP: ?", "unknown")
    else
        t:Line("Not PvP flagged", "label")
    end
    if not other and e.rankName then t:Pair("Honor rank", e.rankName .. " (" .. e.rankNumber .. ")") end
    if not other and not unitShown and e.race then t:Pair("Race", e.race) end
    if e.unit then AddLiveLines(t, e) end
    if ns.Overview then ns.Overview.AddTooltipLines(t, e) end
    if not other and e.keyed and ns.Journal then
        -- A split name opens the note as the row shows it ("Lyrah Shadeleaf"), not as its key.
        local shown = DisplayName(e)
        local label = type(shown) == "string" and shown:find(" ", 1, true) and shown or nil
        t:Note(ns.Journal.Describe(e.key, label))
    end
    if clickable and not (combatLocked or InCombatLockdown()) then
        t:Hint("Click: target")
    elseif e.unit and db().panelClickTarget and (combatLocked or InCombatLockdown()) then
        -- Only in a fight, the Suggested row too, after the seen note.
        t:Hint(ns.Overview and ns.Overview.COMBAT_HINT or "In combat: click the nameplate to target.")
        t:Note("Names can't target in a fight: the game doesn't let the panel move its buttons then.")
    end
    t:Show()
end
Panel.ShowTooltip = ShowTooltip

local function HideTooltip(self)
    ns.Tooltip.HideFor(self)
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function SmallFont(fs, size)
    local file, _, flags = fs:GetFont()
    if file then fs:SetFont(file, size, flags and flags ~= "" and flags or "OUTLINE") end
end

-- Second line of a live row: health bar (HP numbers, not percent) with a
-- thin power bar under it, state tags, then aura icons.
local function CreateDetail(r)
    local det = CreateFrame("Frame", nil, r)
    det:SetPoint("TOPLEFT", r, "TOPLEFT", 0, -ROW_HEIGHT)
    det:SetSize(WIDTH - 2, DETAIL_HEIGHT)
    det.bg = det:CreateTexture(nil, "BACKGROUND")
    det.bg:SetPoint("TOPLEFT", 18 + INSET, 0)
    det.bg:SetSize(92, 13)
    Style.Fill(det.bg, Style.COLORS.shade)
    det.hp = CreateFrame("StatusBar", nil, det)
    det.hp:SetPoint("TOPLEFT", 19 + INSET, -1)
    det.hp:SetSize(90, 9)
    det.hp:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    det.power = CreateFrame("StatusBar", nil, det)
    det.power:SetPoint("TOPLEFT", 19 + INSET, -10)
    det.power:SetSize(90, 2)
    det.power:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    -- Health the game hides: the hatch over the bar (a solid unknown fill
    -- without the texture file), and "? HP".
    det.hatch = det.hp:CreateTexture(nil, "ARTWORK")
    det.hatch:SetAllPoints(det.hp)
    det.hatch:Hide()
    det.hpText = det.hp:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    det.hpText:SetPoint("CENTER", 0, 0)
    SmallFont(det.hpText, 9)
    det.tags = det:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    det.tags:SetPoint("TOPLEFT", 114 + INSET, -1)
    det.tags:SetWidth(70)
    det.tags:SetJustifyH("LEFT")
    det.tags:SetWordWrap(false)
    SmallFont(det.tags, 9)
    det.auras = {}
    return det
end

local function AuraIcon(det, j)
    local a = det.auras[j]
    if a then return a end
    a = CreateFrame("Frame", nil, det)
    a:SetSize(AURA_SIZE, AURA_SIZE)
    a:SetPoint("TOPLEFT", AURA_X + (det.auraShift or 0) + (j - 1) * (AURA_SIZE + 1), 0)
    a.border = a:CreateTexture(nil, "BACKGROUND")
    a.border:SetAllPoints()
    a.icon = a:CreateTexture(nil, "ARTWORK")
    a.icon:SetPoint("TOPLEFT", 1, -1)
    a.icon:SetPoint("BOTTOMRIGHT", -1, 1)
    a.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    a.count = a:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    a.count:SetPoint("BOTTOMRIGHT", 2, -1)
    SmallFont(a.count, 8)
    det.auras[j] = a
    return a
end

local function Row(i)
    local r = rows[i]
    if r then return r end
    r = CreateFrame("Frame", nil, frame)
    r:SetSize(WIDTH - 2, ROW_HEIGHT)
    r:EnableMouse(true)
    r.tipRow = true
    r:SetScript("OnEnter", function(self)
        Style.Fill(self.hover, Style.COLORS.hoverStrong)
        self.hover:Show()
        ShowTooltip(self, self.entry, false)
    end)
    r:SetScript("OnLeave", function(self) self.hover:Hide() HideTooltip(self) end)
    r.bg = Style.Texture(r, "BACKGROUND")
    r.bg:SetAllPoints()
    r.hover = Style.Texture(r, "BORDER")
    r.hover:SetPoint("TOPLEFT")
    r.hover:SetPoint("TOPRIGHT")
    r.hover:SetHeight(ROW_HEIGHT)
    r.hover:Hide()
    r.accent = Style.Texture(r, "ARTWORK")
    r.accent:SetWidth(3)
    r.accent:SetPoint("TOPLEFT")
    r.accent:SetPoint("BOTTOMLEFT")
    r.iconFrame, r.icon = Style.IconFrame(r, 16)
    r.iconFrame:SetPoint("TOPLEFT", INSET - 1, -1)
    local function Text(width, justify, x)
        local fs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", x + INSET, -2)
        fs:SetSize(width, 14)
        fs:SetJustifyH(justify)
        fs:SetWordWrap(false)
        return fs
    end
    r.name = Text(98, "LEFT", 18)
    r.level = Text(22, "CENTER", 118)
    r.info = Text(98, "LEFT", 142)
    r.dist = Text(62, "RIGHT", 240)
    r.age = Text(30, "RIGHT", 302)
    r.width = WIDTH
    r.detail = CreateDetail(r)
    rows[i] = r
    return r
end

-- The target buttons' holder: a frame of its own on UIParent, never anchored
-- to the panel. A protected frame anchored to a row would make that row, and
-- through it the panel, protected: the panel could then not grow, shrink or
-- move in a fight (blocked SetHeight / SetPoint). The holder covers the screen
-- and takes no mouse; each button sits on it by the row's screen position. The
-- game hides it for every fight (a state driver), so no button can sit over a
-- row that moved. Made out of combat only (the buttons are).
local holder
local function Holder()
    if holder then return holder end
    local h = ns.CreateFrameSafe("Frame", ns.FRAME .. "PanelClicks", UIParent, "SecureHandlerStateTemplate")
    h:SetAllPoints(UIParent)
    if RegisterStateDriver then RegisterStateDriver(h, "visibility", "[combat] hide; show") end
    holder = h
    return h
end
Panel.Holder = function() return holder end

local function ClickButton(i)
    local b = clicks[i]
    if b then return b end
    b = CreateFrame("Button", nil, Holder(), "SecureActionButtonTemplate")
    b:RegisterForClicks("AnyUp", "AnyDown")
    b:SetAttribute("type", "target")
    -- Over a row's name: its tooltip is the row's (Tooltip.PlaceOnRow).
    b.tipRow = true
    -- Over the name: the row lightens, the name cell gets a light box and
    -- the name its underline (Panel.NameHover); the tooltip ends in "Click: target".
    b:SetScript("OnEnter", function(self)
        Panel.NameHover(self.row, true)
        ShowTooltip(self, self.entry, true)
    end)
    b:SetScript("OnLeave", function(self)
        Panel.NameHover(self.row, false)
        HideTooltip(self)
    end)
    b:Hide()
    clicks[i] = b
    return b
end

-- The name cell's light box (white 10%, an inset line) and the name's
-- underline in its class colour, made on first hover.
local function NameBox(r)
    if r.nameBox then return r.nameBox end
    local box = CreateFrame("Frame", nil, r)
    box.fill = box:CreateTexture(nil, "BORDER")
    box.fill:SetAllPoints()
    box.fill:SetColorTexture(1, 1, 1, 0.10)
    box.edge = Style.Border(box, Style.COLORS.lineStrong)
    box:Hide()
    r.nameBox = box
    r.underline = r:CreateTexture(nil, "OVERLAY")
    r.underline:SetHeight(1)
    r.underline:Hide()
    return box
end

function Panel.NameHover(r, on)
    if not r then return end
    if r.hover then
        if on then Style.Fill(r.hover, Style.COLORS.hoverStrong) end
        r.hover:SetShown(on and true or false)
    end
    local box = NameBox(r)
    if not on or combatLocked or InCombatLockdown() then
        box:Hide()
        r.underline:Hide()
        return
    end
    local c = r.nameCell
    if c then
        box:ClearAllPoints()
        box:SetPoint("TOPLEFT", r, "TOPLEFT", c[1], 0)
        box:SetSize(c[2], c[3])
    end
    box:Show()
    local fs = r.name
    local w = math.min(fs:GetStringWidth() or 0, fs:GetWidth() or 0)
    local cc = (r.entry and r.entry.classFile and ns.ClassColor(r.entry.classFile)) or Style.COLORS.t1
    r.underline:SetColorTexture(cc[1], cc[2], cc[3], 1)
    r.underline:ClearAllPoints()
    r.underline:SetPoint("TOPLEFT", fs, "BOTTOMLEFT", 0, 2)
    r.underline:SetWidth(math.max(1, w))
    r.underline:Show()
end

-- In combat a secure button is never shown, moved or given a unit: the
-- change is queued for PLAYER_REGEN_ENABLED. The button covers the row's
-- name cell (class icon, name, level): x, w on the row, h high.
local function PlaceClick(i, r, e, x, w, h)
    if combatLocked or InCombatLockdown() then
        Panel.pendingClicks = true
        return
    end
    local b = ClickButton(i)
    if not (e and e.unit and db().panelClickTarget) then
        if b:IsShown() then b:Hide() end
        return
    end
    if b.unit ~= e.unit then
        b:SetAttribute("unit", e.unit)
        b.unit = e.unit
    end
    x, w, h = x or 0, w or 140, h or ROW_HEIGHT
    b.entry = e
    r.nameCell = r.nameCell or {}
    r.nameCell[1], r.nameCell[2], r.nameCell[3] = x, w, h
    -- The name cell's place on the screen, in the holder's units: the button
    -- is never anchored to the row. A row not laid out yet has no edges: the
    -- button waits for the next update.
    local left, top = r:GetLeft(), r:GetTop()
    if not (left and top) then
        if b:IsShown() then b:Hide() end
        Panel.pendingClicks = true
        return
    end
    local k = (r:GetEffectiveScale() or 1) / (holder:GetEffectiveScale() or 1)
    local bx, by, bw, bh = (left + x) * k, top * k, w * k, h * k
    b.row = r
    -- Placed again only when the cell moved (the same place each update otherwise).
    if b._x ~= bx or b._y ~= by or b._w ~= bw or b._h ~= bh then
        b._x, b._y, b._w, b._h = bx, by, bw, bh
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", holder, "BOTTOMLEFT", bx, by)
        b:SetSize(bw, bh)
    end
    local strata, level = frame:GetFrameStrata(), frame:GetFrameLevel() + 10
    if b:GetFrameStrata() ~= strata then b:SetFrameStrata(strata) end
    if b:GetFrameLevel() ~= level then b:SetFrameLevel(level) end
    if not b:IsShown() then b:Show() end
end

-- Readable numbers are written as "1234 / 2000". A secret value is handed to
-- the bar and text as is (12.x widgets may show what addons cannot read);
-- if the widget refuses it, the bar is grey and reads "? HP".
local function SetBar(bar, value, valueRaw, max, maxRaw)
    if value and max then
        bar:SetMinMaxValues(0, max)
        bar:SetValue(math.max(0, math.min(value, max)))
        return true
    end
    -- type() only: a hidden value may never meet a truth test or comparison.
    if type(value or valueRaw) ~= "nil" and type(max or maxRaw) ~= "nil" then
        if pcall(bar.SetMinMaxValues, bar, 0, max or maxRaw) and pcall(bar.SetValue, bar, value or valueRaw) then
            return true
        end
    end
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(1)
    return false
end

-- The detail bar is 90 px: the amounts, centred ("1327 / 3500"), in the
-- bands' colours; hidden, the same through ns.SecretDisplay where the game
-- lets it draw (else the grey fill and "? HP"; the hatch when the bar refuses).
local DETAIL_W = 90
local function SetHealth(det, v, dead, unit)
    det.hatch:Hide()
    if dead then
        SetBar(det.hp, 0, nil, 1, nil)
        det.hpText:SetText(Style.HEX.muted .. "Dead|r")
        return
    end
    local row = SD.Layout(SD.HEALTH_LAYOUT, DETAIL_W)
    local shown = SetBar(det.hp, v.hp, v.hpRaw, v.hpMax, v.hpMaxRaw)
    if shown and v.hp and v.hpMax then
        local frac = v.hp / v.hpMax
        local c = ns.GetColor(frac > 0.5 and "safe" or frac > 0.25 and "threshold" or "danger")
        det.hp:SetStatusBarColor(c[1], c[2], c[3])
        local cur = SD.Short(v.hp)
        det.hpText:SetText(row.center == "cur" and cur or (cur .. " / " .. SD.Short(v.hpMax)))
        return
    end
    local allowed = SD.SinksAllowed(unit)
    if shown then
        if not (allowed and SD.Color(det.hp, "SetStatusBarColor", unit)) then
            local c = SD.NEUTRAL
            det.hp:SetStatusBarColor(c[1], c[2], c[3])
        end
    else
        local c = ns.GetColor("unknown")
        det.hp:SetStatusBarColor(c[1] * 0.45, c[2] * 0.45, c[3] * 0.45)
        Style.Hatch(det.hatch, 0.6)
        det.hatch:Show()
    end
    if not (allowed and SD.DrawAmounts(row, det.hpText, nil, nil, SD.Amount(v.hp, v.hpRaw),
        SD.Amount(v.hpMax, v.hpMaxRaw), SD.HealthPercent(unit))) then
        det.hpText:SetText(ns.ColorCode("unknown") .. "? HP|r")
    end
end

local function SetPower(det, v)
    local shown = SetBar(det.power, v.power, v.powerRaw, v.powerMax, v.powerMaxRaw)
    local c = v.powerToken and ns.PowerColor(v.powerToken) or SD.NEUTRAL
    det.power:SetStatusBarColor(c[1], c[2], c[3])
    det.power:SetShown(shown)
end

-- Short tags, most urgent first; the tooltip spells them out. Unknown shows
-- with "?", never as absent.
local function Tags(e, v)
    local t = {}
    if v.targetingYou == true then t[#t + 1] = ns.ColorCode("danger") .. "@you|r"
    elseif v.targetingYou == nil then t[#t + 1] = ns.ColorCode("unknown") .. "@?|r" end
    if e.flagged == true then t[#t + 1] = ns.ColorCode("danger") .. "PvP|r"
    elseif e.flagged == nil then t[#t + 1] = ns.ColorCode("unknown") .. "PvP?|r" end
    if v.casting then t[#t + 1] = ns.ColorCode("threshold") .. "cast|r" end
    if v.inCombat == true then t[#t + 1] = "cbt"
    elseif v.inCombat == nil then t[#t + 1] = ns.ColorCode("unknown") .. "cbt?|r" end
    return table.concat(t, " ")
end

local BUFF_BORDER, DEBUFF_BORDER = Style.COLORS.auraBuff, Style.COLORS.auraDebuff
local order, orderHarm = {}, {}

-- Important first: the enemy's big cooldowns, crowd control on them, other
-- debuffs, other buffs. One slot is kept for "?" when the game hid some.
local function FillAuras(det, unit, max)
    local nb, hb = ns.ReadAuras(unit, "HELPFUL", 40, buffs)
    local nd, hd = ns.ReadAuras(unit, "HARMFUL", 40, debuffs)
    local n = 0
    local function Add(list, count, harmful, notable)
        for i = 1, count do
            local a = list[i]
            if (a.notable ~= nil) == notable then
                n = n + 1
                order[n], orderHarm[n] = a, harmful
            end
        end
    end
    Add(buffs, nb, false, true)
    Add(debuffs, nd, true, true)
    Add(debuffs, nd, true, false)
    Add(buffs, nb, false, false)
    local hidden = hb + hd > 0
    local slots = math.min(max, AURA_FIT)
    local shown = math.max(0, math.min(n, hidden and slots - 1 or slots))
    for j = 1, shown do
        local a, icon = order[j], AuraIcon(det, j)
        if a.icon then
            icon.icon:SetTexture(a.icon)
        elseif not pcall(icon.icon.SetTexture, icon.icon, a.iconRaw) then
            icon.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        end
        local c = (a.notable == "buff" and ns.GetColor("danger")) or (a.notable == "cc" and ns.GetColor("threshold"))
            or (orderHarm[j] and DEBUFF_BORDER) or BUFF_BORDER
        icon.border:SetColorTexture(c[1], c[2], c[3], 1)
        icon.count:SetText(a.count and a.count > 1 and a.count or "")
        icon.spellId, icon.unknown = a.spellId, nil
        icon:Show()
    end
    if hidden and slots > 0 then
        shown = shown + 1
        local icon = AuraIcon(det, shown)
        icon.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        local hc = ns.GetColor("unknown")
        icon.border:SetColorTexture(hc[1], hc[2], hc[3], 1)
        icon.count:SetText("")
        icon.spellId, icon.unknown = nil, true
        icon:Show()
    end
    for j = shown + 1, #det.auras do det.auras[j]:Hide() end
end

-- Returns true when the detail line is shown (live entry, setting on).
local function FillDetails(r, e)
    local det = r.detail
    if not (e.unit and db().panelDetails) then
        det:Hide()
        return false
    end
    local v = ns.ReadVitals(e.unit, vitals)
    SetHealth(det, v, e.dead, e.unit)
    SetPower(det, v)
    -- The Suggested tag rides in the detail line (this tab has no Tags
    -- column); the aura icons move right to make room.
    local suggested = ns.Overview and ns.Overview.IsSuggested(e)
    local shift = suggested and 42 or 0
    if (det.auraShift or 0) ~= shift then
        det.auraShift = shift
        det.tags:SetWidth(70 + shift)
        for j, a in ipairs(det.auras) do
            a:ClearAllPoints()
            a:SetPoint("TOPLEFT", AURA_X + shift + (j - 1) * (AURA_SIZE + 1), 0)
        end
    end
    local tags = Tags(e, v)
    if suggested then tags = (tags ~= "" and (tags .. " ") or "") .. Style.ToneHex("accent") .. "Suggested|r" end
    det.tags:SetText(tags)
    FillAuras(det, e.unit, math.min(db().panelMaxAuras or AURA_FIT, suggested and AURA_FIT - 3 or AURA_FIT))
    det:Show()
    return true
end

-- Left edge: what makes this row matter at a glance (your lists, a
-- vanished stealther, hidden hostility), as a tone.
local function RowEdge(e, list)
    if e.vanished or list == "kos" then return "danger" end
    if list == "avoid" then return "threshold" end
    if e.hostile == nil then return "unknown" end
    return nil
end

-- Hidden hostility is a dashed violet edge (the hatch); without the texture
-- file a solid one in the unknown tone. Other tones are solid.
-- The Overview adds "suggested" (the accent, wider) and "fact" (neutral).
local function PaintEdge(t, tone)
    t:SetShown(tone ~= nil)
    if not tone then return end
    t:SetWidth(tone == "suggested" and 5 or 3)
    if tone == "unknown" and Style.HasMedia() then
        Style.Hatch(t, 1)
        return
    end
    t:SetVertexColor(1, 1, 1, 1)
    local c = (tone == "suggested" and Style.COLORS.accent) or (tone == "fact" and Style.COLORS.t3) or ns.GetColor(tone)
    t:SetColorTexture(c[1], c[2], c[3], 1)
    t.hatched = nil
end
Panel.PaintEdge = PaintEdge

-- The Enemies rows at another piece width: the guild / class column takes
-- the difference, range and age keep to the right edge.
local function RowWidth(r, width)
    if r.width == width then return end
    r.width = width
    local extra = width - WIDTH
    r:SetWidth(width - 2)
    r.detail:SetWidth(width - 2)
    r.info:SetWidth(math.max(20, 98 + extra))
    r.dist:ClearAllPoints()
    r.dist:SetPoint("TOPLEFT", 240 + extra + INSET, -2)
    r.age:ClearAllPoints()
    r.age:SetPoint("TOPLEFT", 302 + extra + INSET, -2)
end

-- Fills a row; returns its height.
local function FillRow(r, e, now, index, width)
    r.entry = e
    RowWidth(r, width or WIDTH)
    SetClassIcon(r.icon, e.classFile)
    local cc = ns.ClassColor(e.classFile)
    r.name:SetText(DisplayName(e) or "Unknown")
    r.name:SetTextColor(cc[1], cc[2], cc[3])
    local lc = ns.LevelColor(e)
    r.level:SetText(ns.LevelText(e))
    r.level:SetTextColor(lc[1], lc[2], lc[3])
    local list = ns.ListOf(e.key)
    local info = e.guild and ("<" .. e.guild .. ">") or (e.className or ns.ClassName(e.classFile))
    if list == "kos" then info = ns.ColorCode("danger") .. "KoS|r " .. info
    elseif list == "avoid" then info = ns.ColorCode("threshold") .. "avoid|r " .. info end
    if e.hostile == nil then info = ns.ColorCode("unknown") .. "?|r " .. info end
    r.info:SetText(info)
    r.edgeTone = ns.Overview and ns.Overview.Edge(e, list) or RowEdge(e, list)
    PaintEdge(r.accent, r.edgeTone)
    if r.edgeTone == "suggested" then
        local c = Style.COLORS.accent
        r.bg:SetColorTexture(c[1], c[2], c[3], 0.13)
    else
        Style.Fill(r.bg, index % 2 == 0 and Style.COLORS.stripe or Style.COLORS.clear)
    end
    if e.vanished then
        r.dist:SetText(ns.ColorCode("danger") .. "vanished|r")
    elseif e.dead then
        r.dist:SetText(ns.Hex(ns.COLORS.dim) .. "dead|r")
    elseif e.unit then
        r.dist:SetText(e.rangeOK and ns.FormatRange(e.lo, e.hi) or (ns.ColorCode("unknown") .. "? yd|r"))
    else
        -- Left view: faded, and says so (its last range is no longer true).
        r.dist:SetText(ns.Hex(ns.COLORS.dim) .. "out of view|r")
    end
    r.age:SetText(e.unit and "now" or ns.FormatAge(now - (e.lastSeen or now)))
    r:SetAlpha(e.unit and 1 or 0.55)
    local height = FillDetails(r, e) and ROW_HEIGHT + DETAIL_HEIGHT or ROW_HEIGHT
    r:SetHeight(height)
    r:Show()
    return height
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
local function SavePosition(self)
    local point, _, relPoint, x, y = self:GetPoint(1)
    db().panelPoint = { point or "CENTER", "UIParent", relPoint or "CENTER", math.floor((x or 0) + 0.5), math.floor((y or 0) + 0.5) }
end

function Panel.RestorePosition()
    if not frame then return end
    local p = db().panelPoint or ns.defaults.panelPoint
    frame:ClearAllPoints()
    frame:SetPoint(p[1], UIParent, p[3], p[4], p[5])
end

function Panel.ResetPosition()
    db().panelPoint = { unpack(ns.defaults.panelPoint) }
    Panel.RestorePosition()
end

local function Bind(key)
    if ns.Options and ns.Options.Bind then ns.Options.Bind(key, "quick", "float/panel") end
end

-- The hide button: the panel carries secure target buttons, so hiding it
-- waits until combat ends (Home's switch does the same).
function Panel.HideFromBar()
    local Nav = ns.Nav
    local result = Nav and Nav.SetPiece and Nav.SetPiece("panel", false)
    if result == "wait" then
        ns.Print("Overview: hides when combat ends.")
    elseif not result then
        if InCombatLockdown() then return "wait" end
        db().panelShown = false
        ns.Refresh()
    end
    return result
end

---------------------------------------------------------------------------
-- Size: the right edge sets the width, the bottom edge the rows, the corner
-- both; unlocked and out of combat only. While dragging only an outline and
-- a readout move; the piece lays out once, on release.
---------------------------------------------------------------------------
local MIN_ROWS, MAX_ROWS = 3, 30

function Panel.Rows(d)
    return math.max(1, math.min(MAX_ROWS, math.floor(tonumber(d.panelRows) or 8)))
end

-- The piece's width: overviewWidth once a width was dragged, else the tab's
-- own (Enemies 344, a column tab its columns), between 300 and 1200 (or the screen).
function Panel.Width(d, def)
    local UI = ns.OverviewUI
    if not UI then return WIDTH end
    local natural = (def and def.layout ~= "enemies") and UI.Natural(def) or WIDTH
    local w = tonumber(d.overviewWidth) or natural
    return math.floor(math.max(UI.MIN_WIDTH, math.min(UI.MaxWidth(), w)) + 0.5)
end

-- True when the size is not the default (a width dragged, or rows not 8).
function Panel.Sized()
    local d = db()
    return d.overviewWidth ~= nil or Panel.Rows(d) ~= ((ns.defaults and ns.defaults.panelRows) or 8)
end

function Panel.ResetSize(width, rows)
    if combatLocked or InCombatLockdown() then return false end
    local d = db()
    if width then d.overviewWidth = nil end
    if rows then d.panelRows = (ns.defaults and ns.defaults.panelRows) or 8 end
    ns.Refresh()
    return true
end

local sizing   -- the drag in progress
local function SizeCursor()
    local x, y = GetCursorPosition()
    local scale = frame:GetEffectiveScale() or 1
    if not x or not y or scale <= 0 then return nil end
    return x / scale, y / scale
end

local function Outline()
    if frame.sizeOutline then return frame.sizeOutline end
    local o = CreateFrame("Frame", nil, frame)
    o:SetFrameLevel((frame:GetFrameLevel() or 1) + 45)
    o.edge = Style.Border(o, Style.COLORS.accent)
    o.readout = CreateFrame("Frame", nil, o)
    o.readout:SetHeight(16)
    o.readout:SetPoint("BOTTOMRIGHT", o, "BOTTOMRIGHT", -4, 4)
    o.readout.bg = Style.Texture(o.readout, "BACKGROUND", Style.COLORS.accent)
    o.readout.bg:SetAllPoints()
    o.readout.text = o.readout:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    o.readout.text:SetPoint("CENTER", 0, 0)
    o:Hide()
    frame.sizeOutline = o
    return o
end

local function FollowSize()
    local s = sizing
    if not s then return end
    local x, y = SizeCursor()
    if not x then return end
    if s.w then s.nw = math.floor(math.max(s.minW, math.min(s.maxW, s.w0 + x - s.x0)) + 0.5) end
    if s.h then
        s.nr = math.max(MIN_ROWS, math.min(s.maxR, s.r0 + math.floor((s.y0 - y) / s.rowH + 0.5)))
    end
    local o = Outline()
    local w = s.nw or s.w0
    local h = s.base + (s.nr or s.r0) * s.rowH
    o:ClearAllPoints()
    o:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    o:SetSize(w, h)
    o.readout.text:SetText(w .. " \195\151 " .. (s.nr or s.r0) .. " rows")
    o.readout:SetWidth(math.floor((o.readout.text:GetStringWidth() or 60) + 12.5))
    o:Show()
end

local function StartSize(handle, w, h)
    local d = db()
    if d.panelLocked or combatLocked or InCombatLockdown() then return end
    local x, y = SizeCursor()
    local UI = ns.OverviewUI
    if not (x and UI) then return end
    ns.Tooltip.HideFor(handle)
    local rowH = Panel.rowHeight or ROW_HEIGHT
    local r0 = Panel.Rows(d)
    -- The piece without its rows, then room for r0 rows.
    local base = (frame:GetHeight() or 0) - (Panel.rowsHeight or 0)
    local fit = math.floor(((frame:GetTop() or 768) - (UIParent:GetBottom() or 0) - base) / rowH)
    sizing = { handle = handle, w = w, h = h, x0 = x, y0 = y, w0 = math.floor((frame:GetWidth() or WIDTH) + 0.5),
        r0 = r0, rowH = rowH, base = base, minW = UI.MIN_WIDTH, maxW = UI.MaxWidth(),
        maxR = math.max(MIN_ROWS, math.min(MAX_ROWS, fit)) }
    handle:SetScript("OnUpdate", FollowSize)
    FollowSize()
end

-- keep: the new size is saved (release); else it goes back (combat started).
local function StopSize(keep)
    local s = sizing
    if not s then return end
    sizing = nil
    s.handle:SetScript("OnUpdate", nil)
    if frame.sizeOutline then frame.sizeOutline:Hide() end
    if not keep then return end
    local d, changed = db(), false
    if s.nw and s.nw ~= s.w0 then d.overviewWidth, changed = s.nw, true end
    if s.nr and s.nr ~= s.r0 then d.panelRows, changed = s.nr, true end
    if changed then ns.Refresh() end
end

function Panel.CancelResize() StopSize(false) end
function Panel.Resizing() return sizing ~= nil end

local function Sizer(kind)
    local b = CreateFrame("Button", nil, frame)
    b:SetFrameLevel((frame:GetFrameLevel() or 1) + 25)
    b.kind = kind
    if kind ~= "corner" then
        b.mark = b:CreateTexture(nil, "OVERLAY")
        local a = Style.COLORS.accent
        b.mark:SetColorTexture(a[1], a[2], a[3], 1)
        if kind == "right" then
            b.mark:SetPoint("TOPRIGHT") b.mark:SetPoint("BOTTOMRIGHT") b.mark:SetWidth(2)
        else
            b.mark:SetPoint("BOTTOMLEFT") b.mark:SetPoint("BOTTOMRIGHT") b.mark:SetHeight(2)
        end
        b.mark:Hide()
    end
    local w, h = kind ~= "bottom", kind ~= "right"
    b:SetScript("OnEnter", function(self)
        if sizing then return end
        if self.mark then self.mark:Show() end
        if self.paint then self.paint(true) end
        if kind == "right" then
            ns.Tooltip.Text(self, { "Width", "Drag to make the piece wider or narrower.", "Double-click: back to the tab's own width." })
        elseif kind == "bottom" then
            ns.Tooltip.Text(self, { "Rows", "Drag to show more or fewer rows.", "Double-click: back to 8 rows." })
        else
            ns.Tooltip.Text(self, { "Resize", "Drag to change the width and the rows.", "Double-click: back to the default size." })
        end
    end)
    b:SetScript("OnLeave", function(self)
        if not sizing then
            if self.mark then self.mark:Hide() end
            if self.paint then self.paint(false) end
        end
        ns.Tooltip.HideFor(self)
    end)
    b:SetScript("OnMouseDown", function(self, button) if button == "LeftButton" then StartSize(self, w, h) end end)
    b:SetScript("OnMouseUp", function(self)
        StopSize(true)
        if self.mark then self.mark:SetShown(self:IsMouseOver() and true or false) end
        if self.paint then self.paint(self:IsMouseOver() and true or false) end
    end)
    b:SetScript("OnDoubleClick", function()
        StopSize(false)
        Panel.ResetSize(w, h)
    end)
    b:Hide()
    return b
end

local function Sizers()
    if frame.sizers then return frame.sizers end
    local right, bottom = Sizer("right"), Sizer("bottom")
    right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER)
    right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 14)
    right:SetWidth(6)
    bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 0)
    bottom:SetHeight(6)
    -- The corner: the size grip's mark, its own drag.
    local corner = Sizer("corner")
    corner:SetSize(14, 14)
    corner:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 1)
    corner.lines = {}
    if corner.CreateLine then
        for i, k in ipairs({ 4, 8, 12 }) do
            local l = corner:CreateLine(nil, "OVERLAY")
            if l.SetThickness then l:SetThickness(1) end
            if l.SetStartPoint then
                l:SetStartPoint("BOTTOMRIGHT", corner, -k, 2)
                l:SetEndPoint("BOTTOMRIGHT", corner, -2, k)
            end
            corner.lines[i] = l
        end
    end
    corner.paint = function(on)
        local c = on and Style.COLORS.accent or Style.COLORS.t3
        for _, l in ipairs(corner.lines) do
            if l.SetColorTexture then l:SetColorTexture(c[1], c[2], c[3], on and 1 or 0.7) end
        end
    end
    corner.paint(false)
    frame.sizers = { right, bottom, corner }
    return frame.sizers
end

-- The edges and the corner: shown while unlocked and out of combat.
function Panel.DrawSizers(d)
    if not frame then return end
    local on = not d.panelLocked and not combatLocked and not InCombatLockdown() and ns.OverviewUI ~= nil
    -- Drawn again only when they come or go.
    if frame._sizersOn == on then return end
    frame._sizersOn = on
    if not on and not frame.sizers then return end
    for _, b in ipairs(Sizers()) do
        if b:IsShown() ~= on then b:SetShown(on) end
    end
    if not on then StopSize(false) end
end

local function Create()
    frame = CreateFrame("Frame", ns.FRAME .. "Panel", UIParent)
    frame.rows = rows
    frame:SetSize(WIDTH, HEADER + ROW_HEIGHT * 4 + FOOTER)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    Style.Surface(frame, "hud")
    -- Unlocked: drag anywhere. Locked: Shift + drag still moves it.
    frame:SetScript("OnDragStart", function(self)
        if db().panelLocked and not IsShiftKeyDown() then return end
        self:StartMoving()
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePosition(self)
        -- The target buttons follow at once, not at the next update.
        Panel.Update()
    end)
    -- Hidden by any path (not only Update's): the invisible target buttons
    -- leave with it, or a click on the empty screen would still target.
    frame:HookScript("OnHide", function() Panel.HideClicks() end)
    frame:SetScript("OnMouseWheel", function(_, delta)
        local was = Panel.scroll or 0
        Panel.scroll = math.max(0, math.min(Panel.scrollMax or 0, was - (delta or 0)))
        if Panel.scroll ~= was then Panel.Update() end
    end)

    -- The floating title bar: TALOD button (this page; right-click: any
    -- page), mute, lock, settings, hide.
    local bar = Style.FloatBar(frame, {
        page = "enemies", title = "Overview", settings = "enemies",
        -- Alerts on / off: the same switch as Settings > Alerts and /talod alerts.
        -- The panel keeps listing enemies either way; only the notifications stop.
        switch = { glyph = "bell", offGlyph = "belloff", offLabel = "Muted",
            get = function() return db().alertsEnabled end,
            set = function(on)
                db().alertsEnabled = on and true or false
                ns.Print("enemy alerts " .. (db().alertsEnabled and "on." or "muted (the panel still lists enemies)."))
                ns.Refresh()
            end,
            -- Mute stops kill-on-sight alerts too (Alerts.ShouldAlert, vanish): said so.
            tooltip = function()
                return db().alertsEnabled and { "Enemy alerts on", "Center text, sound and chat when an enemy appears."
                        .. (db().alertCrowd and " Several at once are shown as one line." or ""), hint = "Click: mute" }
                    or { "Enemy alerts muted", "No center text, sound or chat, kill-on-sight players and vanished stealthers included. "
                        .. "The list and count still show every enemy.", hint = "Click: turn alerts on" }
            end },
        lock = { get = function() return db().panelLocked end,
            set = function(v) db().panelLocked = v and true or false ns.Refresh() end },
        -- Between the lock and the gear, unlocked only: every column line of the tab back to default.
        between = { glyph = "reset",
            shown = function() return not db().panelLocked end,
            click = function()
                local OV, UI = ns.Overview, ns.OverviewUI
                if OV and UI and not InCombatLockdown() then UI.ResetShares(OV.Current()) end
            end,
            -- In a fight the click does nothing; the tooltip says so last.
            tooltip = function()
                local t = { "Reset column widths", "Every column of this tab back to its default width.", "The piece keeps its size." }
                if InCombatLockdown() then t[#t + 1] = Style.HEX.muted .. "Resize after combat|r" end
                return t
            end },
        hide = function() Panel.HideFromBar() end,
        hideTip = { "Hide the Overview", "It carries the target buttons the game locks in combat, so in combat it hides when combat ends. "
            .. "Home, On screen shows it again." },
    })
    Bind("alertsEnabled")
    Bind("panelLocked")
    Bind("panelShown")
    frame.title, frame.count = bar.title, bar.count
    frame.lock, frame.alerts = bar.lock, bar.switch

    frame.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.empty:SetPoint("TOPLEFT", 10, -HEADER - 3)
    frame.empty:SetText("No enemy players seen.")

    frame.footerLine = Style.HLine(frame)
    frame.footerLine:SetPoint("BOTTOMLEFT", 1, FOOTER - 2)
    frame.footerLine:SetPoint("BOTTOMRIGHT", -1, FOOTER - 2)
    frame.footer = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.footer:SetPoint("BOTTOMLEFT", 9, 6)
    frame.footer:SetPoint("RIGHT", frame, "RIGHT", -9, 0)
    frame.footer:SetJustifyH("LEFT")
    frame.footer:SetWordWrap(false)
    -- In a fight: the combat strip in the danger tint.
    frame.footerBg = Style.Texture(frame, "BACKGROUND")
    frame.footerBg:SetPoint("BOTTOMLEFT", 1, 1)
    frame.footerBg:SetPoint("BOTTOMRIGHT", -1, 1)
    frame.footerBg:SetHeight(FOOTER - 3)
    frame.footerBg:Hide()
    frame.combatTag = Style.Tag(frame)
    frame.combatTag:SetPoint("BOTTOMLEFT", 7, 4)
    frame.combatTag:Hide()
    frame.footerRight = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.footerRight:SetPoint("BOTTOMRIGHT", -9, 6)
    frame.footerRight:SetJustifyH("RIGHT")
    frame.footerRight:SetWordWrap(false)
    -- A footer line cut with "..." shows whole in its tooltip. The strip takes
    -- the mouse only for the tooltip where the client allows it, so a drag on
    -- it still moves the panel; otherwise it hands the drag on.
    local hit = CreateFrame("Frame", nil, frame)
    hit:SetPoint("BOTTOMLEFT", 1, 1)
    hit:SetPoint("BOTTOMRIGHT", -1, 1)
    hit:SetHeight(FOOTER - 3)
    if hit.SetMouseMotionEnabled and hit.SetMouseClickEnabled then
        hit:SetMouseMotionEnabled(true)
        hit:SetMouseClickEnabled(false)
    else
        hit:EnableMouse(true)
        hit:RegisterForDrag("LeftButton")
        hit:SetScript("OnDragStart", function() local f = frame:GetScript("OnDragStart") if f then f(frame) end end)
        hit:SetScript("OnDragStop", function() local f = frame:GetScript("OnDragStop") if f then f(frame) end end)
    end
    hit:SetScript("OnEnter", function(self)
        local fs, full = frame.footer, frame.footer.full
        if not (full and full ~= "" and fs:IsShown()) then return end
        if fs.IsTruncated and not fs:IsTruncated() then return end
        ns.Tooltip.Text(self, { full })
    end)
    hit:SetScript("OnLeave", HideTooltip)
    hit:Hide()
    frame.footerHit = hit
    -- "Suggested none" with its reason on hover (Suggest a target on).
    frame.sugHit = CreateFrame("Frame", nil, frame)
    frame.sugHit:SetHeight(SUGLINE)
    frame.sugHit:EnableMouse(true)
    frame.sug = frame.sugHit:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.sug:SetPoint("LEFT", 8, 0)
    frame.sug:SetPoint("RIGHT", -8, 0)
    frame.sug:SetJustifyH("LEFT")
    frame.sug:SetWordWrap(false)
    frame.sugHit:SetScript("OnEnter", function(self) if ns.Overview then ns.Overview.NoneTooltip(self) end end)
    frame.sugHit:SetScript("OnLeave", HideTooltip)
    frame.sugHit:Hide()

    Panel.RestorePosition()
    Panel.ApplyStyle()
end

function Panel.ApplyStyle()
    if not frame then return end
    frame:SetScale(db().panelScale or 1)
    local locked = db().panelLocked
    frame.floatBar:Refresh()
    -- Unlocked shows in the accent color so a movable panel is obvious.
    local c = locked and Style.COLORS.border or Style.COLORS.accent
    frame:SetBorderColor(c[1], c[2], c[3], locked and 1 or 0.9)
end

-- The bar's count: enemies in view (danger), then players in view whose
-- hostility the game hides ("N ?", unknown), then recent ones. Never a bare
-- "0" while hidden ones are in view.
function Panel.CountText(list)
    local hostile, hidden, recent, npc, friendly = 0, 0, 0, 0, 0
    local OV = ns.Overview
    for _, e in ipairs(list) do
        local kind = OV and OV.Kind(e)
        if kind == "hostileNPCs" or kind == "neutralNPCs" or kind == "friendlyNPCs" then
            if e.unit then npc = npc + 1 end
        elseif not e.unit then recent = recent + 1
        elseif e.hostile == nil then hidden = hidden + 1
        elseif e.hostile == false then friendly = friendly + 1
        else hostile = hostile + 1 end
    end
    local parts = {}
    if hostile > 0 or hidden == 0 then
        parts[1] = (hostile > 0 and ns.ColorCode("danger") or Style.HEX.white) .. hostile .. "|r"
    end
    if hidden > 0 then parts[#parts + 1] = ns.ColorCode("unknown") .. hidden .. " ?|r" end
    local text = table.concat(parts, " + ")
    if recent > 0 then text = text .. Style.HEX.muted .. "  +" .. recent .. " recent|r" end
    if friendly > 0 then text = text .. Style.HEX.muted .. " · " .. friendly .. " friendly|r" end
    if npc > 0 then text = text .. Style.HEX.muted .. " · " .. npc .. " NPC|r" end
    return text
end

-- "Target <name> <range, key spells>" (the footer out of combat, and its
-- right side in a fight), or nil without a target.
local function TargetLine()
    local targetText = ns.Plates and ns.Plates.TargetText(false)
    if not targetText then return nil end
    local name = S.CallMulti(1, UnitName, "target")
    local _, classFile = S.CallMulti(2, UnitClass, "target")
    local who = name and (ns.Hex(ns.ClassColor(classFile)) .. name .. "|r ") or ""
    return Style.HEX.muted .. "Target|r " .. who .. targetText
end

-- The footer: one line inside the panel. In a fight the combat strip in the
-- danger tint and one string after its tag: the target line, or without a
-- target the hint (never both, never over each other). Out of combat the
-- target line and "click a name to target". A line too long is cut with
-- "..." and shows whole in its tooltip. Returns its height (0 when there is
-- nothing to say).
Panel.COMBAT_FOOTER = "Rows only show. Click the nameplate to target."
local function DrawFooter(d)
    local inCombat = combatLocked or InCombatLockdown()
    local target = TargetLine()
    frame.footerBg:SetShown(inCombat)
    frame.combatTag:SetShown(inCombat)
    frame.footer:ClearAllPoints()
    local text, right
    if inCombat then
        frame.footerBg:SetColorTexture(ns.GetColor("danger")[1], ns.GetColor("danger")[2], ns.GetColor("danger")[3], 0.10)
        frame.combatTag:Set("In combat", "danger", false)
        text = target or Panel.COMBAT_FOOTER
        -- Bottom edges on both ends (the tag sits at 4, the line at 6): a
        -- "RIGHT" on the panel would pull the line to the panel's middle.
        frame.footer:SetPoint("BOTTOMLEFT", frame.combatTag, "BOTTOMRIGHT", 6, 2)
    else
        text = target
        right = (target and d.panelClickTarget) and (Style.HEX.muted .. "click a name to target|r") or nil
        frame.footer:SetPoint("BOTTOMLEFT", 9, 6)
    end
    if right then
        frame.footer:SetPoint("RIGHT", frame.footerRight, "LEFT", -8, 0)
    else
        frame.footer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -9, 6)
    end
    frame.footer:SetText(text or "")
    frame.footer.full = text
    frame.footerRight:SetText(right or "")
    local shown = inCombat or target ~= nil
    frame.footer:SetShown(shown)
    frame.footerRight:SetShown(shown and right ~= nil)
    frame.footerLine:SetShown(shown)
    frame.footerHit:SetShown(shown)
    return shown and FOOTER or 0, target ~= nil
end

-- Without Overview.lua and OverviewUI.lua (new files: the game loads them
-- at its next restart, not at a /reload) the panel is the Enemies list.
local function UpdateEnemiesList(d, now)
    local list = ns.Spotter.Sorted()
    local maxRows = Panel.Rows(d)
    frame.floatBar:SetCount(Panel.CountText(list))
    if frame:GetWidth() ~= WIDTH then frame:SetWidth(WIDTH) end
    local shown = math.min(#list, maxRows)
    local y = -HEADER
    for i = 1, shown do
        local r = Row(i)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, y)
        y = y - FillRow(r, list[i], now, i, WIDTH)
        PlaceClick(i, r, list[i], 3, INSET + 137, ROW_HEIGHT)
    end
    if shown == 0 then y = -HEADER - ROW_HEIGHT end
    for i = shown + 1, #rows do
        rows[i]:Hide()
        rows[i].entry = nil
    end
    for i = shown + 1, #clicks do PlaceClick(i, nil, nil) end
    frame.empty:ClearAllPoints()
    frame.empty:SetPoint("TOPLEFT", 10, -HEADER - 3)
    frame.empty:SetText("No enemy players seen.")
    frame.empty:SetShown(shown == 0)
    frame.sugHit:Hide()
    local footerH, hasTarget = DrawFooter(d)
    frame:SetHeight(-y + (footerH > 0 and footerH or 6) + 4)
    if shown == 0 and not hasTarget and d.panelHideEmpty and d.panelLocked then
        frame:Hide()
    else
        frame:Show()
    end
end

local ovList, wideShown = {}, false
-- Safety net: should anything protected still hang on the panel in a fight,
-- its layout waits for the end of combat instead of a blocked call per update.
local function GeometryLocked()
    if not (InCombatLockdown() and frame.IsProtected) then return false end
    if frame:IsProtected() then
        Panel.pendingLayout = true
        return true
    end
    return false
end

function Panel.Update()
    if not frame then return end
    if GeometryLocked() then return end
    local d = db()
    if not d.enabled or not d.panelShown then
        frame:Hide()
        -- The target buttons sit on UIParent: they go with the panel.
        for i = 1, #clicks do PlaceClick(i, nil, nil) end
        return
    end
    local now = GetTime()
    local OV, UI = ns.Overview, ns.OverviewUI
    if not (OV and UI) then return UpdateEnemiesList(d, now) end
    local def = OV.Current()
    local enemiesTab = def.layout == "enemies"
    local list = OV.Collect(def, ovList)
    OV.Compute(def, list, now)
    if not enemiesTab then UI.Sort(list, def) end
    local maxRows = Panel.Rows(d)
    frame.floatBar:SetCount(Panel.CountText(list))

    local width = Panel.Width(d, def)
    local L = not enemiesTab and UI.Layout(def, width) or nil
    if frame:GetWidth() ~= width then frame:SetWidth(width) end
    UI.shownCount = #list
    local y = UI.DrawStrip(frame, def, width, -HEADER, L and not L.narrow)
    if L then y = UI.DrawHeader(frame, def, L, y) else UI.Hide(frame) end
    local top = y

    -- More units than rows: the wheel scrolls the list (the count still counts every unit).
    local first = math.max(0, math.min(Panel.scroll or 0, #list - maxRows))
    Panel.scroll, Panel.scrollMax = first, math.max(0, #list - maxRows)
    local wheel = #list > maxRows
    if frame._wheel ~= wheel then frame._wheel = wheel frame:EnableMouseWheel(wheel) end
    local nameCol = L and L.nameCol
    local shown = math.min(#list - first, maxRows)
    for i = 1, shown do
        local r
        local e = list[first + i]
        if L then
            r = UI.Row(frame, i)
            UI.PlaceRow(frame, r, y)
            y = y - UI.FillRow(r, e, def, L, first + i)
            -- The button covers the Name cell exactly, never the gap to Health.
            PlaceClick(i, r, e, nameCol and nameCol.x or 0, nameCol and nameCol.w or 140, OV.ROW_HEIGHT)
        else
            r = Row(i)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, y)
            y = y - FillRow(r, e, now, first + i, width)
            PlaceClick(i, r, e, 3, INSET + 137, ROW_HEIGHT)
        end
    end
    Panel.rowsHeight, Panel.rowsShown = top - y, shown
    Panel.rowHeight = L and OV.ROW_HEIGHT or (d.panelDetails and ROW_HEIGHT + DETAIL_HEIGHT or ROW_HEIGHT)
    if shown == 0 then y = top - ROW_HEIGHT end
    -- The other tab kind's rows, and rows past the list.
    for i = L and 1 or shown + 1, #rows do
        rows[i]:Hide()
        rows[i].entry = nil
    end
    if L then UI.HideRows(shown + 1) elseif wideShown then UI.HideRows(1) end
    wideShown = L ~= nil
    for i = shown + 1, #clicks do PlaceClick(i, nil, nil) end
    frame.empty:ClearAllPoints()
    frame.empty:SetPoint("TOPLEFT", 10, top - 3)
    frame.empty:SetText(enemiesTab and "No enemy players seen." or "Nothing on this tab right now.")
    frame.empty:SetShown(shown == 0)

    -- "Suggested none · N units have hidden values" (Suggest a target on).
    local none = OV.NoneText()
    local footerH, hasTarget = DrawFooter(d)
    if none then
        frame.sug:SetText(none)
        frame.sugHit:ClearAllPoints()
        frame.sugHit:SetPoint("BOTTOMLEFT", 1, footerH > 0 and FOOTER or 2)
        frame.sugHit:SetPoint("BOTTOMRIGHT", -1, footerH > 0 and FOOTER or 2)
        frame.sugHit:Show()
    else
        frame.sugHit:Hide()
    end
    frame:SetHeight(-y + (footerH > 0 and footerH or 6) + (none and SUGLINE or 0) + 4)
    Panel.DrawSizers(d)

    if shown == 0 and not hasTarget and d.panelHideEmpty and d.panelLocked then
        frame:Hide()
    else
        frame:Show()
    end
end

-- The panel was hidden: its target buttons go too. In lockdown a secure
-- button is never touched (the holder is hidden for the fight anyway): the
-- change waits for the end of combat, when Update places them again.
function Panel.HideClicks()
    if combatLocked or InCombatLockdown() then
        Panel.pendingClicks = true
        return
    end
    for i = 1, #clicks do PlaceClick(i, nil, nil) end
end

-- Before combat lockdown: detach and hide every secure button so nothing
-- protected depends on the panel during combat.
-- In-game check (kept in saved data, read after a /reload): at the start of
-- each fight, whether the game's lockdown had already begun when this ran and
-- whether the panel or its first row counted as protected; then the same one
-- update into the fight. Short lines, the last 5 fights.
local function Flag(v) return v and "1" or "0" end
local function Prot(f)
    if not (f and f.IsProtected) then return "-" end
    local p, explicit = f:IsProtected()
    return explicit and "E" or Flag(p)
end
local function CheckLine(stage)
    return stage .. " L" .. Flag(InCombatLockdown()) .. " P" .. Prot(frame) .. " R" .. Prot(rows[1] or (ns.OverviewUI and ns.OverviewUI.rows and ns.OverviewUI.rows[1]))
end
local function RecordCheck(line, append)
    local d = db()
    local log = type(d.panelCombatCheck) == "table" and d.panelCombatCheck or {}
    d.panelCombatCheck = log
    if append and log[1] then
        log[1] = log[1] .. " | " .. line
    else
        table.insert(log, 1, tostring(ns.VERSION) .. " " .. line)
        while #log > 5 do table.remove(log) end
    end
end
Panel.CheckLine = CheckLine

local function EnterCombat()
    RecordCheck(CheckLine("start"))
    Panel.checkPending = true
    combatLocked = true
    Panel.CancelResize()
    if ns.OverviewUI and ns.OverviewUI.CancelLine then ns.OverviewUI.CancelLine() end
    Panel.DrawSizers(db())
    for _, b in ipairs(clicks) do
        b:Hide()
        b:ClearAllPoints()
        -- No anchor now: after combat PlaceClick must place it again.
        b.row, b._x, b._y, b._w, b._h = nil, nil, nil, nil, nil
    end
end

-- A nameplate token goes to another unit as soon as its plate is removed:
-- a button still holding it would target someone else until the next tick.
-- Out of combat only (in combat the buttons are hidden already).
local function PlateChanged(token)
    if combatLocked or InCombatLockdown() or not token then return end
    for _, b in ipairs(clicks) do
        if b.unit == token and b:IsShown() and not (b.entry and b.entry.unit == token) then b:Hide() end
    end
end

local function Tick()
    if Panel.checkPending and InCombatLockdown() then
        Panel.checkPending = nil
        RecordCheck(CheckLine("in"), true)
    end
    Panel.Update()
end

ns.RegisterModule("Panel", {
    init = Create,
    tick = Tick,
    refresh = function()
        Panel.ApplyStyle()
        if ns.OverviewUI and ns.OverviewUI.Forget then ns.OverviewUI.Forget() end
        Panel.Update()
    end,
    events = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "NAME_PLATE_UNIT_REMOVED", "NAME_PLATE_UNIT_ADDED" },
    onEvent = function(event, unit)
        if event == "NAME_PLATE_UNIT_REMOVED" or event == "NAME_PLATE_UNIT_ADDED" then
            PlateChanged(unit)
        elseif event == "PLAYER_REGEN_DISABLED" then
            EnterCombat()
        else
            -- Combat over: the queued button changes happen now.
            combatLocked = false
            Panel.pendingClicks = false
            Panel.pendingLayout = nil
            Panel.checkPending = nil
            Panel.Update()
        end
    end,
})
