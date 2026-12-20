-- TALOD - client compatibility layer. Loads first.
--
-- WoW Forever (game type "camelot") is the 12.1 engine with vanilla content. It
-- reports WOW_PROJECT_MAINLINE, so it is detected by interface range only:
-- Classic Era reports 115xx, Forever 16xxx, retail 12xxxx.
--
-- Forever runs under the 12.x addon restrictions: unit APIs can hand back
-- secret values, the combat log is not available to addons, and several
-- legacy globals are gone. Every client difference TALOD cares about is
-- funneled through this file.

local ADDON_NAME, ns = ...

local iface = select(4, GetBuildInfo())
ns.interfaceVersion = tonumber(iface) or 0
ns.IS_FOREVER = ns.interfaceVersion >= 16000 and ns.interfaceVersion < 20000
ns.IS_ERA = ns.interfaceVersion > 0 and ns.interfaceVersion < 16000
ns.FLAVOR = ns.IS_FOREVER and "forever" or (ns.IS_ERA and "era" or "other")
ns.FLAVOR_NAME = ns.IS_FOREVER and "WoW Forever" or (ns.IS_ERA and "Classic Era" or "unsupported client")

ns.CHAT_PREFIX = ns.ICON_TAG .. " " .. ns.TITLE

---------------------------------------------------------------------------
-- Secret values
---------------------------------------------------------------------------
-- type() is safe on a secret; ==, <, truthiness, concatenation, strsplit and
-- table indexing are not. Every unit read goes through these helpers, and a
-- secret is treated as "unknown".
local S = {}
ns.Secret = S

local issecretvalue = issecretvalue
local canaccessvalue = canaccessvalue

function S.IsReadable(v)
    if type(v) == "nil" then return false end
    if type(canaccessvalue) == "function" then
        local ok, readable = pcall(canaccessvalue, v)
        return ok and readable == true
    end
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, v)
        return ok and not secret
    end
    return true
end

-- True when v is a secret (as opposed to nil or readable).
function S.IsSecret(v)
    if type(v) == "nil" then return false end
    return not S.IsReadable(v)
end

-- v when readable, otherwise nil.
function S.Value(v)
    if S.IsReadable(v) then return v end
    return nil
end

-- Calls fn(...) protected. Returns its first result when readable; the second
-- return is true when the call worked but the value was secret.
function S.Call(fn, ...)
    if type(fn) ~= "function" then return nil, false end
    local ok, v = pcall(fn, ...)
    if not ok then return nil, false end
    if type(v) == "nil" then return nil, false end
    if S.IsReadable(v) then return v, false end
    return nil, true
end

-- Like S.Call, but returns up to `count` results, each nil when secret.
-- Up to four results without a table (unit reads call this several times a
-- read, a dozen reads a tick: two tables per call were most of the garbage).
local Value = S.Value

-- The first n of the values given, each through Value, without a table.
local function Firsts(n, v, ...)
    if n <= 0 then return end
    if n == 1 then return Value(v) end
    return Value(v), Firsts(n - 1, ...)
end

-- Up to 17 results (item info, auction rows) into locals: the two tables
-- of the general path were ~900 bytes a call, and Market.ItemInfo alone is
-- called some 20,000 times by the warm-up after login.
local function CallLocals(count, fn, ...)
    local ok, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15, a16, a17 = pcall(fn, ...)
    if not ok then return end
    return Firsts(count, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15, a16, a17)
end

function S.CallMulti(count, fn, ...)
    if type(fn) ~= "function" then return end
    if count <= 4 then
        local ok, a, b, c, d = pcall(fn, ...)
        if not ok then return end
        if count == 1 then return Value(a) end
        if count == 2 then return Value(a), Value(b) end
        if count == 3 then return Value(a), Value(b), Value(c) end
        return Value(a), Value(b), Value(c), Value(d)
    end
    if count <= 17 then return CallLocals(count, fn, ...) end
    local results = { pcall(fn, ...) }
    if not results[1] then return end
    local out = {}
    for i = 1, count do out[i] = Value(results[i + 1]) end
    return unpack(out, 1, count)
end

-- Like S.Call, but a secret result comes back as the second return instead of
-- being dropped. 12.x widgets (StatusBar:SetValue, Texture:SetTexture, ...)
-- may display secrets addons cannot read, so the raw value is only ever handed
-- to a widget setter inside pcall, within a draw — never compared, formatted,
-- used as a key or read. It may stay on a table as a plain value until the next
-- read replaces it: the Overview facts keep the last sample's hpRaw / hpMaxRaw
-- until the next sample. The name holding it always ends in Raw.
function S.CallRaw(fn, ...)
    if type(fn) ~= "function" then return nil, nil end
    local ok, v = pcall(fn, ...)
    if not ok or type(v) == "nil" then return nil, nil end
    if S.IsReadable(v) then return v, nil end
    return nil, v
end

-- Describes a value for /talod probe: "SECRET", "nil", or its tostring().
function S.Describe(v)
    if type(v) == "nil" then return "nil" end
    if not S.IsReadable(v) then return "SECRET" end
    return tostring(v)
end

---------------------------------------------------------------------------
-- Hidden values on screen (ns.SecretDisplay)
---------------------------------------------------------------------------
-- Every draw of a value the game hides goes through here: the bar, the
-- percent, the amounts, the bar's colour, the tooltip line, the cast's name
-- and time. A hidden value (S.CallRaw's second result, in a name ending in
-- Raw) is only handed to a widget, inside pcall: never compared, tested,
-- joined, counted or read back (no GetValue, GetText or GetRGBA into logic).
-- Each piece has its own pcall; a piece the widget refuses drops out alone.
local SD = {}
ns.SecretDisplay = SD

-- The fill of a hidden bar whose colour the game refused: t4 (#808692).
SD.NEUTRAL = { 0x80 / 255, 0x86 / 255, 0x92 / 255 }

-- The one rule for drawing hidden values through the sinks below, or "? HP"
-- / "?" instead. TALOT 0.4.3 r043 drew every sink out of combat on a
-- friendly player's plate; TALOT 0.4.4 drew every one in a fight and on an
-- enemy's plate as well. Battlegrounds and arenas are not proven yet, so
-- they keep the fallback (a sink that errors falls back on its own).
function SD.SinksAllowed(unit)
    if type(unit) ~= "string" then return false end
    local _, kind = S.CallMulti(2, IsInInstance)
    return kind ~= "pvp" and kind ~= "arena"
end

-- The curves, made from plain points: once, and again only when the
-- colour-blind setting changes (the bands are the safety tones).
local curves = {}
local function Palette()
    local d = ns.DB and ns.DB()
    return (d and d.colorblind) and true or false
end
local function Tone(state)
    local c = ns.GetColor(state)
    return CreateColor(c[1], c[2], c[3], 1)
end
local function MakePercent(CU, types)
    local c = CU.CreateCurve()
    if types and types.Linear then c:SetType(types.Linear) end
    c:AddPoint(0, 0)
    c:AddPoint(1, 100)
    return c
end
-- The health colour: red below a quarter, yellow below half, green from
-- half (a step curve; where there is none, a linear one held at each edge).
local function MakeColor(CU, types)
    local low, mid, good = Tone("danger"), Tone("threshold"), Tone("safe")
    local c = CU.CreateColorCurve()
    if types and types.Step then
        c:SetType(types.Step)
        c:AddPoint(0, low)
        c:AddPoint(0.25, mid)
        c:AddPoint(0.5, good)
    else
        if types and types.Linear then c:SetType(types.Linear) end
        c:AddPoint(0, low)
        c:AddPoint(0.249, low)
        c:AddPoint(0.25, mid)
        c:AddPoint(0.499, mid)
        c:AddPoint(0.5, good)
    end
    return c
end
function SD.Curves()
    local palette = Palette()
    if curves.palette == palette then return curves end
    curves.palette, curves.pct, curves.color = palette, nil, nil
    local CU = C_CurveUtil
    if type(CU) ~= "table" then return curves end
    local types = Enum and Enum.LuaCurveType
    local ok, c = pcall(MakePercent, CU, types)
    if ok then curves.pct = c end
    if type(CreateColor) == "function" then
        ok, c = pcall(MakeColor, CU, types)
        if ok then curves.color = c end
    end
    return curves
end

-- The bar from the value as it is (readable or hidden). True when the widget took both.
function SD.Bar(bar, value, valueRaw, max, maxRaw)
    if type(value or valueRaw) == "nil" or type(max or maxRaw) == "nil" then return false end
    if not pcall(bar.SetMinMaxValues, bar, 0, max or maxRaw) then return false end
    return (pcall(bar.SetValue, bar, value or valueRaw))
end

-- The health colour from the curve straight into the widget: the colour's
-- parts are hidden and never read. False when a step is refused (the caller
-- fills NEUTRAL).
local function Paint(target, method, color) target[method](target, color:GetRGBA()) end
function SD.Color(target, method, unit)
    local curve = SD.Curves().color
    if type(curve) == "nil" or type(UnitHealthPercent) ~= "function" then return false end
    local ok, color = pcall(UnitHealthPercent, unit, true, curve)
    if not ok or type(color) == "nil" then return false end
    return (pcall(Paint, target, method, color))
end

-- The pieces: a percent (0 to 100, hidden) and an amount as text (hidden).
function SD.HealthPercent(unit)
    local curve = SD.Curves().pct
    if type(curve) == "nil" or type(UnitHealthPercent) ~= "function" then return nil end
    local ok, pctRaw = pcall(UnitHealthPercent, unit, true, curve)
    if ok then return pctRaw end
    return nil
end
-- powerType: the plain number UnitPowerType gave (nil: no percent).
function SD.PowerPercent(unit, powerType)
    local curve = SD.Curves().pct
    if type(powerType) ~= "number" or type(curve) == "nil" or type(UnitPowerPercent) ~= "function" then return nil end
    local ok, pctRaw = pcall(UnitPowerPercent, unit, powerType, false, curve)
    if ok then return pctRaw end
    return nil
end
function SD.Amount(value, valueRaw)
    if type(value or valueRaw) == "nil" or type(AbbreviateNumbers) ~= "function" then return nil end
    local ok, textRaw = pcall(AbbreviateNumbers, value or valueRaw)
    if ok then return textRaw end
    return nil
end

-- A readable amount the way the bar writes it: whole under 10,000, then 12.4K, 1.2M.
function SD.Short(n)
    if n < 10000 then return string.format("%.0f", n) end
    if n < 1000000 then return string.format("%.1fK", n / 1000) end
    return string.format("%.1fM", n / 1000000)
end

-- What the bar's text shows, by the column's width (the design's table:
-- a new layout is a change here, not in the code). Pieces: "pct" (38%),
-- "both" (1327 / 3500), "cur" (1327). "Fits" is the width alone, never a
-- measured string: current / max from 64 px, the widest pair ("12.4K /
-- 15.1K" in the 9 pt bar font, about 54 px) with 4 px each side.
SD.HEALTH_LAYOUT = {
    { min = 120, left = "pct", right = "both" },
    { min = 64, center = "both" },
    { min = 0, center = "cur" },
}
SD.POWER_LAYOUT = {
    { min = 90, center = "both" },
    { min = 0, center = "cur" },
}
-- The percent rounded ("%.0f"), as the readable one is.
SD.FORMAT = { pct = "%.0f%%", both = "%s / %s", cur = "%s", tipBoth = "%s / %s · %.0f%%" }
function SD.Layout(layout, w)
    for i = 1, #layout do
        if w >= layout[i].min then return layout[i] end
    end
    return layout[#layout]
end

local FMT = SD.FORMAT
local function Write(fs, piece, aRaw, bRaw)
    if piece == "both" then return (pcall(fs.SetFormattedText, fs, FMT.both, aRaw, bRaw)) end
    return (pcall(fs.SetFormattedText, fs, FMT.cur, aRaw))
end

-- Hidden amounts into a bar's text by the layout row: center, and left /
-- right for a split row (nil when the bar has none). Returns "split",
-- "amounts", "pct" or false (nothing drawn: the caller writes "? HP" / "?").
-- An amount refused: the percent alone; both refused: false.
function SD.DrawAmounts(row, center, left, right, curRaw, maxRaw, pctRaw)
    local hasCur, hasMax, hasPct = type(curRaw) ~= "nil", type(maxRaw) ~= "nil", type(pctRaw) ~= "nil"
    local piece = row.center or row.right
    local amounts = hasCur and piece ~= "pct" and (piece == "cur" or hasMax)
    if row.left and left and right and amounts and hasPct then
        if pcall(left.SetFormattedText, left, FMT.pct, pctRaw) and Write(right, piece, curRaw, maxRaw) then
            center:SetText("")
            return "split"
        end
    end
    if left then left:SetText("") end
    if right then right:SetText("") end
    if amounts and Write(center, piece, curRaw, maxRaw) then return "amounts" end
    if hasPct and pcall(center.SetFormattedText, center, FMT.pct, pctRaw) then return "pct" end
    return false
end

-- A tooltip line ("Health 1327 / 3500 · 38%", "Mana 2140 / 3000") from
-- hidden pieces: each piece tried in pcall on a hidden scratch text first;
-- the line is left out when nothing is left (never "?").
local scratch
local function Scratch()
    if not scratch then
        local f = CreateFrame("Frame")
        f:Hide()
        scratch = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    end
    return scratch
end
-- True when a text takes fmt with these pieces (tried on the hidden scratch
-- text, so a tooltip line is added only once it will hold them).
function SD.Fits(fmt, ...)
    local fs = Scratch()
    return (pcall(fs.SetFormattedText, fs, fmt, ...))
end
function SD.TooltipLine(t, label, tone, curRaw, maxRaw, pctRaw)
    local fs = Scratch()
    local amounts = type(curRaw) ~= "nil" and type(maxRaw) ~= "nil"
        and pcall(fs.SetFormattedText, fs, FMT.both, curRaw, maxRaw)
    local pct = type(pctRaw) ~= "nil" and pcall(fs.SetFormattedText, fs, FMT.pct, pctRaw)
    if amounts and pct then return t:PairFormatted(label, tone, FMT.tipBoth, curRaw, maxRaw, pctRaw) end
    if amounts then return t:PairFormatted(label, tone, FMT.both, curRaw, maxRaw) end
    if pct then return t:PairFormatted(label, tone, FMT.pct, pctRaw) end
    return false
end

-- The cast. Whether a unit casts is plain; its name and time may be hidden.
-- The name through the text (false: the caller writes "Casting ?").
function SD.CastName(fs, nameRaw)
    if type(nameRaw) == "nil" then return false end
    return (pcall(fs.SetText, fs, nameRaw))
end
-- The time: the bar runs it from the game's own duration object (the addon
-- reads no time). False when there is none or the bar refuses it (no bar, no time).
local function Duration(unit, channel)
    local fn = channel and UnitChannelDuration or UnitCastingDuration
    if type(fn) ~= "function" then return nil end
    local ok, d = pcall(fn, unit)
    if ok then return d end
    return nil
end
function SD.CastTimer(bar, unit, channel)
    if type(bar.SetTimerDuration) ~= "function" then return false end
    local d = Duration(unit, channel)
    if type(d) == "nil" then return false end
    local I, D = Enum and Enum.StatusBarInterpolation, Enum and Enum.StatusBarTimerDirection
    local interp = I and I.Immediate or 0
    local dir = channel and (D and D.RemainingTime or 1) or (D and D.ElapsedTime or 0)
    return (pcall(bar.SetTimerDuration, bar, d, interp, dir))
end
-- The seconds left as text ("1.4"), from the same object.
local function Left(fs, d) fs:SetFormattedText("%.1f", d:GetRemainingDuration(0)) end
function SD.CastTime(fs, unit, channel)
    local d = Duration(unit, channel)
    if type(d) == "nil" then return false end
    return (pcall(Left, fs, d))
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
function ns.IsEventValid(event)
    if C_EventUtils and C_EventUtils.IsEventValid then
        local ok, valid = pcall(C_EventUtils.IsEventValid, event)
        if ok and valid == false then return false end
    end
    return true
end

-- Registers only events the client knows, and never lets a restricted event
-- raise an error at load time.
function ns.RegisterEventSafe(frame, event)
    if not ns.IsEventValid(event) then return false end
    local ok = pcall(frame.RegisterEvent, frame, event)
    return ok
end

-- A UNIT_* event for one unit only. Registered plainly, UNIT_SPELLCAST_* and
-- the like arrive for every nameplate and group member (hundreds a second in
-- a battleground) just to be dropped by the handler. Handlers still check the
-- unit: without RegisterUnitEvent this falls back to the plain registration.
function ns.RegisterUnitEventSafe(frame, event, unit)
    if not ns.IsEventValid(event) then return false end
    if frame.RegisterUnitEvent and pcall(frame.RegisterUnitEvent, frame, event, unit) then return true end
    return (pcall(frame.RegisterEvent, frame, event))
end

---------------------------------------------------------------------------
-- CVars, items, misc
---------------------------------------------------------------------------
function ns.GetCVarNumber(name)
    local value
    if C_CVar and C_CVar.GetCVar then
        value = S.Call(C_CVar.GetCVar, name)
    elseif GetCVar then
        value = S.Call(GetCVar, name)
    end
    return tonumber(value)
end

function ns.SetCVarValue(name, value)
    if C_CVar and C_CVar.SetCVar then
        return (ns.ProtectedCall or pcall)(C_CVar.SetCVar, name, tostring(value))
    elseif SetCVar then
        return (ns.ProtectedCall or pcall)(SetCVar, name, tostring(value))
    end
    return false
end

ns.IsItemInRange = (C_Item and C_Item.IsItemInRange) or IsItemInRange

function ns.RequestItem(itemID)
    if C_Item and C_Item.RequestLoadItemDataByID then
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
end

-- Item identity. The game hands out the same item's link with an empty name
-- ("|h[]|h") while its item cache is cold (seen by the hundred in saved data,
-- during a full Auction House scan and after login), so a whole link is never
-- an item's identity: its item string is (id, enchant, gems, suffix, ...).
-- Item string fields (after "item:"), the same on Era and Forever:
--   1 id, 2 enchant, 3-6 gems, 7 suffix (random property), 8 unique id,
--   9 link level, 10 specialization, then upgrade / context / bonus fields.
-- Fields 9 and 10 describe the character reading the link, not the item: the
-- game rewrites them at a level-up (late, after the event) and on a
-- specialization change, so they are not part of the identity.
-- ns.ItemString(link): the link's item string as the game wrote it (the text
-- itself when it holds none).
function ns.ItemString(link)
    if type(link) ~= "string" then return nil end
    return link:match("|H(item:[^|]*)|h") or link
end
local KEY_HEAD = "^(item:" .. ("[^:]*:"):rep(8) .. ")([^:]*)(.*)$"
-- ns.ItemKey(link): the item string with the link level and specialization
-- blanked (the text itself when it holds no item string). Keys saved by older
-- versions carry those fields: compare through ItemKey on both sides.
function ns.ItemKey(link)
    local s = ns.ItemString(link)
    if not s then return nil end
    local head, level, rest = s:match(KEY_HEAD)
    if not head then return s end
    local spec, tail = rest:match("^:([^:]*)(.*)$")
    if level == "" and (spec == nil or spec == "") then return s end
    return head .. (spec and (":" .. tail) or "")
end
-- Whether two links (or nils) are the same item.
function ns.SameItem(a, b)
    if a == b then return true end
    if a == nil or b == nil then return false end
    a, b = ns.ItemString(a), ns.ItemString(b)
    return a == b or ns.ItemKey(a) == ns.ItemKey(b)
end
-- A link that carries the item's name.
function ns.LinkNamed(link)
    return type(link) == "string" and link:find("|h%[[^%]]+%]|h") ~= nil
end
-- The one of two links of an item to show: a named one when there is one.
function ns.NamedLink(a, b)
    if b == nil or ns.LinkNamed(a) then return a end
    if a == nil or ns.LinkNamed(b) then return b end
    return a
end
-- Whether a link's item may be named apart from its item id ("... of the Eagle"): its
-- name is then not the name of its item id. Era: a random suffix in field 7. Forever:
-- the suffix is a bonus id (fields 14 on; field 13 counts them, field 7 stays empty).
local BONUS_COUNT = "^item:" .. ("[^:]*:"):rep(12) .. "(%-?%d+)"
function ns.LinkSuffixed(link)
    local s = ns.ItemString(link)
    if not s then return false end
    local v = tonumber(s:match("^item:%-?%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:(%-?%d+)") or "")
    if v ~= nil and v ~= 0 then return true end
    local n = tonumber(s:match(BONUS_COUNT) or "")
    return n ~= nil and n > 0
end
-- The item's name from its link; an empty one is asked of the game by the
-- link (the name with its suffix), then by the item id, never by id for an
-- item with a random suffix (that gives the base name, "Bandit Cinch" for
-- "Bandit Cinch of the Eagle"). nil when the game does not know it yet.
function ns.LinkItemName(link)
    if type(link) ~= "string" then return nil end
    local name = link:match("|h%[(.-)%]|h")
    if name and name ~= "" then return name end
    local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if type(fn) ~= "function" then return nil end
    if ns.ItemString(link):sub(1, 5) == "item:" then
        local n = S.Value(S.Call(fn, link))
        if type(n) == "string" and n ~= "" then return n end
    end
    if ns.LinkSuffixed(link) then return nil end
    local id = tonumber(link:match("item:(%d+)"))
    if id then
        local n = S.Value(S.Call(fn, id))
        if type(n) == "string" and n ~= "" then return n end
    end
    return nil
end

-- "solo", "party" or "raid", and the group size.
function ns.GroupState()
    local size = GetNumGroupMembers and (S.Call(GetNumGroupMembers)) or 0
    if IsInRaid and S.Call(IsInRaid) == true then return "raid", size end
    if (IsInGroup and S.Call(IsInGroup) == true) or (size or 0) > 1 then return "party", size end
    return "solo", 1
end

function ns.InCombat()
    return (S.Call(UnitAffectingCombat, "player")) == true
end

-- The zone's PvP type: "contested", "hostile", "friendly", "sanctuary",
-- "arena", "combat" or nil, plus whether the zone is free-for-all, plus the
-- controlling faction. C_PvP.GetZonePVPInfo answers pvpType, isSubZonePvP,
-- factionName (its documented order): its second value is not free-for-all.
-- The client's own zone text calls a zone free-for-all when pvpType is
-- "arena", so that is what is read there; an unknown type stays unknown (nil).
-- The old global answers pvpType, isFFA, faction.
function ns.ZonePvPInfo()
    if C_PvP and C_PvP.GetZonePVPInfo then
        local ok, pvpType, _, faction = pcall(C_PvP.GetZonePVPInfo)
        if not ok then return nil end
        pvpType = S.Value(pvpType)
        local isFFA = nil
        if type(pvpType) == "string" then isFFA = pvpType == "arena" end
        return pvpType, isFFA, S.Value(faction)
    end
    if not GetZonePVPInfo then return nil end
    local ok, pvpType, isFFA, faction = pcall(GetZonePVPInfo)
    if not ok then return nil end
    return S.Value(pvpType), S.Value(isFFA), S.Value(faction)
end

-- Creates a frame from a template, falling back to a bare frame when the
-- template does not exist on this client.
function ns.CreateFrameSafe(frameType, name, parent, template)
    if template then
        local ok, frame = pcall(CreateFrame, frameType, name, parent, template)
        if ok and frame then return frame, true end
    end
    return CreateFrame(frameType, name, parent), false
end

-- Runs fn protected. TALOD errors are kept in TALODDB.errorLog (with
-- a stack) and shown in a copyable window by /talod errors, because chat cannot
-- be copied. Each distinct error is announced once per session.
local announced = {}
-- A small number for a table, the same for its life (weak: gone with the table): for names that
-- must tell objects apart (a memo or a job per list). Its address (tostring) differs from run to
-- run, and as a table key it moved how the names' table grew, and so what a step allocates.
local objectIds, nextObjectId = setmetatable({}, { __mode = "k" }), 0
function ns.ObjectId(t)
    local id = objectIds[t]
    if not id then
        nextObjectId = nextObjectId + 1
        id = nextObjectId
        objectIds[t] = id
    end
    return id
end

-- A timer (C_Timer.After) whose callback counts in the addon's share of its frame while
-- /talod perf frames watches (Data.Spending); not watching, the callback as it is (no wrapper,
-- no garbage).
function ns.After(seconds, fn)
    local D = ns.Data
    if D and D.WatchFrames and D.WatchFrames() and D.Spending then fn = D.Spending(fn) end
    return C_Timer.After(seconds, fn)
end

-- One handler for every call: SafeCall runs for each event, handler and
-- module tick, and a closure (plus an argument table) per call was a steady
-- stream of garbage the collector then stalls frames for.
local function ErrorHandler(message)
    local stack = debugstack and debugstack(2, 12, 0) or ""
    return tostring(message) .. "\n" .. stack
end
-- WoW's xpcall passes extra arguments on; plain Lua 5.1's (the test mock) does not.
local XPCALL_ARGS = select(2, xpcall(function(a) return a end, ErrorHandler, true)) == true

function ns.SafeCall(fn, ...)
    local ok, err
    if XPCALL_ARGS then
        ok, err = xpcall(fn, ErrorHandler, ...)
    elseif select("#", ...) == 0 then
        ok, err = xpcall(fn, ErrorHandler)
    else
        local args, n = { ... }, select("#", ...)
        ok, err = xpcall(function() return fn(unpack(args, 1, n)) end, ErrorHandler)
    end
    if ok then return true end
    local db = ns.DB()
    if type(db) ~= "table" then
        -- Before startup there is nowhere to keep it: show it plainly.
        print(ns.CHAT_PREFIX .. ": |cffff5555error|r " .. tostring(err))
    else
        db.errorLog = type(db.errorLog) == "table" and db.errorLog or {}
        local first = err:match("^[^\n]*") or err
        local entry
        for _, e in ipairs(db.errorLog) do
            if e.message == first then entry = e break end
        end
        if entry then
            entry.count = (entry.count or 1) + 1
            entry.last = date("%Y-%m-%d %H:%M:%S")
        else
            table.insert(db.errorLog, 1, { message = first, stack = err, count = 1,
                first = date("%Y-%m-%d %H:%M:%S"), last = date("%Y-%m-%d %H:%M:%S"),
                version = ns.VERSION, client = ns.FLAVOR })
            while #db.errorLog > 30 do table.remove(db.errorLog) end
        end
        if not announced[first] then
            announced[first] = true
            print(ns.CHAT_PREFIX .. ": |cffff5555error|r caught and logged — type |cffffffff" .. ns.Cmd.Text("errors") .. "|r to copy it.")
        end
    end
    return false
end

function ns.ShowErrors()
    local log = ns.DB() and ns.DB().errorLog or {}
    if #log == 0 then
        ns.Print("no errors logged.")
        return
    end
    local lines = { ns.NAME .. " " .. tostring(ns.VERSION) .. " errors (" .. ns.FLAVOR .. "), newest first:", "" }
    for i, e in ipairs(log) do
        lines[#lines + 1] = string.format("#%d  x%d  first %s  last %s  (v%s %s)", i, e.count or 1,
            tostring(e.first), tostring(e.last), tostring(e.version), tostring(e.client))
        lines[#lines + 1] = tostring(e.stack or e.message)
        lines[#lines + 1] = ""
    end
    if ns.Probe and ns.Probe.ShowText then ns.Probe.ShowText(table.concat(lines, "\n")) end
end

-- Optional modules register here so they can be removed by deleting their
-- TOC lines: { defaults = {...}, init = fn, refresh = fn, events = {...},
-- playerEvents = {...} (UNIT_* events wanted for "player" only),
-- onEvent = fn(event, ...), tick = fn(elapsed), slash = fn(command, rest) ->
-- handled }. command is the id from Commands.lua (its words and help live there). Defaults are merged into ns.defaults at load,
-- before SavedVariables are read.
ns.modules = {}
function ns.RegisterModule(name, module)
    module.name = name
    ns.modules[#ns.modules + 1] = module
    ns.modules[name] = module
    if module.defaults and ns.defaults then
        for key, value in pairs(module.defaults) do
            if ns.defaults[key] == nil then ns.defaults[key] = value end
        end
    end
end

function ns.Print(msg)
    print(ns.CHAT_PREFIX .. ": " .. tostring(msg))
end

function ns.PlaySoundKit(kit)
    if not kit or not PlaySound then return end
    pcall(PlaySound, kit, "Master")
end
