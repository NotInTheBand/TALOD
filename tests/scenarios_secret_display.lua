-- Hidden values drawn through the widgets (ns.SecretDisplay): the bar, the
-- amounts and percent by the column's width, the bar's colour from the
-- curve, the power colour, the cast's name and time, the tooltip lines and
-- the Enemies panel's detail bar. They are drawn out of combat and in a
-- fight, on a friendly and on an enemy's plate; in a battleground or arena
-- they stay "? HP" / "?"; a piece a widget refuses falls back alone. Each check
-- has a mutant (the piece removed) that must fail.
local scenarios, T = ...
local check, boot, plateAdd = T.check, T.boot, T.plateAdd

---------------------------------------------------------------------------
-- The 12.x calls the mock has not: curves, percents, abbreviations, durations
---------------------------------------------------------------------------
local function Evaluate(curve, x)
    local p = curve.points
    if #p == 0 then return nil end
    local step = curve.kind == Enum.LuaCurveType.Step
    local at = p[1]
    for i = 1, #p do
        if p[i].x <= x then at = p[i] else
            if not step and i > 1 then
                local a, b = p[i - 1], p[i]
                local t = (x - a.x) / (b.x - a.x)
                if type(a.y) == "table" then
                    return CreateColor(a.y.r + (b.y.r - a.y.r) * t, a.y.g + (b.y.g - a.y.g) * t, a.y.b + (b.y.b - a.y.b) * t, 1)
                end
                return a.y + (b.y - a.y) * t
            end
            break
        end
    end
    return at.y
end

local function NewCurve(color)
    local c = { points = {}, color = color }
    function c:SetType(k) self.kind = k end
    function c:AddPoint(x, y) self.points[#self.points + 1] = { x = x, y = y } end
    return c
end

local function hiddenField(unit, field)
    local u = MOCK.units[unit]
    return MOCK.secretMode and u and u.secret and u.secret[field] and true or false
end

-- opts.noStep: a client without the step curve type.
local function install(opts)
    opts = opts or {}
    MOCK.refuse = MOCK.refuse or {}
    Enum = Enum or {}
    Enum.LuaCurveType = opts.noStep and { Linear = 0 } or { Linear = 0, Step = 1 }
    Enum.StatusBarInterpolation = { Immediate = 0, ExponentialEaseOut = 1 }
    Enum.StatusBarTimerDirection = { ElapsedTime = 0, RemainingTime = 1 }
    CreateColor = function(r, g, b, a)
        return { r = r, g = g, b = b, a = a or 1, GetRGBA = function(self) return self.r, self.g, self.b, self.a end }
    end
    C_CurveUtil = {
        CreateCurve = function() return NewCurve(false) end,
        CreateColorCurve = function() return NewCurve(true) end,
    }
    local function percent(unit, cur, max, field, curve)
        local hidden = hiddenField(unit, field)
        local frac = (MOCK.Reveal(cur)) / math.max(1, (MOCK.Reveal(max)))
        local y = Evaluate(curve, frac)
        if curve.color then
            if MOCK.refuse.colorCurve then error("UnitHealthPercent(): colour curve refused", 2) end
            if not hidden then return y end
            return { GetRGBA = function() return MOCK.Secret(y.r), MOCK.Secret(y.g), MOCK.Secret(y.b), MOCK.Secret(1) end }
        end
        if MOCK.refuse.percent then error("UnitHealthPercent(): refused", 2) end
        if hidden then return MOCK.Secret(y) end
        return y
    end
    UnitHealthPercent = function(unit, _, curve) return percent(unit, UnitHealth(unit), UnitHealthMax(unit), "health", curve) end
    UnitPowerPercent = function(unit, _, _, curve) return percent(unit, UnitPower(unit), UnitPowerMax(unit), "power", curve) end
    -- The text as the bar's own formatter writes it ([VERIFY] the client's own: "1.3K"?).
    AbbreviateNumbers = function(n)
        if MOCK.refuse.abbrev then error("AbbreviateNumbers(): refused", 2) end
        local v, hidden = MOCK.Reveal(n)
        local s
        if v < 10000 then s = tostring(math.floor(v + 0.5))
        elseif v < 1000000 then s = string.format("%.1fK", v / 1000)
        else s = string.format("%.1fM", v / 1000000) end
        if hidden then return MOCK.Secret(s) end
        return s
    end
    local function duration(unit, field)
        if MOCK.refuse.duration then error("duration refused", 2) end
        local u = MOCK.units[unit]
        if not (u and u[field]) then return nil end
        local hidden = hiddenField(unit, field)
        return { GetRemainingDuration = function() if hidden then return MOCK.Secret(1.4) end return 1.4 end }
    end
    UnitCastingDuration = function(unit) return duration(unit, "casting") end
    UnitChannelDuration = function(unit) return duration(unit, "channel") end
    -- name, ..., notInterruptible (8th for a cast, 7th for a channel).
    local function info(unit, field, at)
        local u = MOCK.units[unit]
        if not (u and u[field]) then return nil end
        local name = u[field]
        if hiddenField(unit, field) then name = MOCK.Secret(name) end
        local out = { name }
        out[at] = u.notInterruptible or false
        return unpack(out, 1, at)
    end
    UnitCastingInfo = function(unit) return info(unit, "casting", 8) end
    UnitChannelInfo = function(unit) return info(unit, "channel", 7) end
end

---------------------------------------------------------------------------
-- The world: one friendly player (Buddy) on the Friendly tab
---------------------------------------------------------------------------
local HIDDEN = { health = true, healthMax = true, power = true, powerMax = true, casting = true, channel = true }

local function start(iface, opts)
    opts = opts or {}
    local forever = iface == 16001
    install(opts)   -- before the boot too: a curve made while it loads sees this client's types
    local ns = boot(iface, { secrets = forever })
    if forever then MOCK.secretMode = true end
    install(opts)
    MOCK.textTakesSecrets, MOCK.colorTakesSecrets, MOCK.barsTakeSecrets = forever, forever, forever
    if opts.barsRefuse then MOCK.barsTakeSecrets = false end
    TALODDB.panelRows = 12
    if opts.colorblind then TALODDB.colorblind = true end
    local fields = { guid = "Player-4372-0B0DD001", name = "Buddy", health = 1327, healthMax = 3500,
        power = 2140, powerMax = 3000, powerType = 0, secret = forever and HIDDEN or nil }
    for k, v in pairs(opts.unit or {}) do fields[k] = v end
    local unit = opts.enemy and MOCK.Enemy(fields) or MOCK.Friend(fields)
    plateAdd("nameplate1", unit)
    ns.Overview.Select(opts.tab or "friendly")
    MOCK.Tick(0.3)
    return ns
end

local function fail(msg) error(msg, 0) end
local function expect(cond, msg) if not cond then fail(msg) end end

local function row(ns)
    for _, r in ipairs(ns.OverviewUI.rows) do
        if r:IsShown() and r.entry and r.entry.name == "Buddy" then return r end
    end
    fail("Buddy's row is on the tab")
end

-- A cell drawn at a chosen width (the column's width decides the text).
local function draw(ns, kind, w)
    local r = row(ns)
    local v = ns.ReadVitals(r.entry.unit)
    local UI = ns.OverviewUI
    local c = { w = w, x = 0 }
    if kind == "health" then UI.HealthCell(r, c, r.entry, v) return r.health end
    if kind == "power" then UI.PowerCell(r, c, r.entry, v) return r.power end
    UI.CastCell(r, c, r.entry, v)
    return r
end

local function text(fs) return fs and fs:IsShown() ~= false and fs:GetText() or nil end
local function hex(c)
    if not c then return "none" end
    return string.format("%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end
local function same(c, want) return hex(c) == hex(want) end

local function unknown(ns, s) return ns.ColorCode("unknown") .. s .. "|r" end

---------------------------------------------------------------------------
-- The probes: each boots, draws, and fails with a message (pcall'd below)
---------------------------------------------------------------------------
local P = {}

-- Out of combat, a friendly plate, the default 84 px: "1327 / 3500" centred, through the widget.
function P.drawn84()
    local ns = start(16001)
    local h = draw(ns, "health", 84)
    expect(h.text:GetText() == "1327 / 3500", "84 px: 1327 / 3500, got " .. tostring(h.text:GetText()))
    expect(h.text._secretText, "84 px: drawn from the hidden pieces")
    expect(not h.left or h.left:GetText() == "", "84 px: no left text")
    local lo, hi = h.bar:GetMinMaxValues()
    expect(hi == 3500 and h.bar:GetValue() == 1327, "the bar holds 1327 of 3500")
    expect(not h.hatch:IsShown(), "no hatch")
end

-- 140 px: "38%" left, "1327 / 3500" right.
function P.split140()
    local ns = start(16001)
    local h = draw(ns, "health", 140)
    expect(h.left and h.left:GetText() == "38%", "140 px: 38% left, got " .. tostring(h.left and h.left:GetText()))
    expect(h.right:GetText() == "1327 / 3500", "140 px: 1327 / 3500 right, got " .. tostring(h.right:GetText()))
    expect(h.text:GetText() == "", "140 px: nothing centred")
end

-- 52 px: the current amount only.
function P.cur52()
    local ns = start(16001)
    local h = draw(ns, "health", 52)
    expect(h.text:GetText() == "1327", "52 px: 1327, got " .. tostring(h.text:GetText()))
end

-- Power: the current at 46 px, current / max at 90 px, in the power type's colour.
function P.power()
    local ns = start(16001)
    local p = draw(ns, "power", 46)
    expect(p.text:GetText() == "2140", "46 px: 2140, got " .. tostring(p.text:GetText()))
    expect(same(p.bar._barColor, ns.PowerColor("MANA")), "mana: the mana colour, got " .. hex(p.bar._barColor))
    p = draw(ns, "power", 90)
    expect(p.text:GetText() == "2140 / 3000", "90 px: 2140 / 3000, got " .. tostring(p.text:GetText()))
end

-- Rage: its own colour; an unknown type: the neutral fill.
function P.powerColor()
    local ns = start(16001, { unit = { powerType = 1, power = 40, powerMax = 100 } })
    local p = draw(ns, "power", 46)
    expect(same(p.bar._barColor, ns.PowerColor("RAGE")), "rage: the rage colour, got " .. hex(p.bar._barColor))
    MOCK.units.nameplate1.powerType = 9
    p = draw(ns, "power", 46)
    expect(same(p.bar._barColor, ns.SecretDisplay.NEUTRAL), "unknown type: the neutral fill, got " .. hex(p.bar._barColor))
end

-- Above 10K: 12.4K / 15.1K, readable and hidden alike.
function P.big()
    local ns = start(16001, { unit = { health = 12400, healthMax = 15100 } })
    local h = draw(ns, "health", 84)
    expect(h.text:GetText() == "12.4K / 15.1K", "hidden 12.4K / 15.1K, got " .. tostring(h.text:GetText()))
    MOCK.units.nameplate1.secret = nil
    h = draw(ns, "health", 84)
    expect(h.text:GetText() == "12.4K / 15.1K", "readable 12.4K / 15.1K, got " .. tostring(h.text:GetText()))
end

-- A readable row and a hidden row look the same at every width.
function P.alike()
    local ns = start(16001)
    local got = {}
    for _, w in ipairs({ 52, 84, 140 }) do
        local h = draw(ns, "health", w)
        got[w] = { h.text:GetText(), h.left and h.left:GetText() or "", h.right and h.right:GetText() or "" }
    end
    MOCK.units.nameplate1.secret = nil
    for _, w in ipairs({ 52, 84, 140 }) do
        local h = draw(ns, "health", w)
        local r = { h.text:GetText(), h.left and h.left:GetText() or "", h.right and h.right:GetText() or "" }
        expect(table.concat(r, "|") == table.concat(got[w], "|"), w .. " px: readable " .. table.concat(r, "|")
            .. " vs hidden " .. table.concat(got[w], "|"))
    end
end

-- The amount refused: the percent alone.
function P.amountRefused()
    local ns = start(16001)
    MOCK.refuse.abbrev = true
    local h = draw(ns, "health", 84)
    expect(h.text:GetText() == "38%", "amount refused: 38%, got " .. tostring(h.text:GetText()))
end

-- Both refused: "? HP".
function P.bothRefused()
    local ns = start(16001)
    MOCK.refuse.abbrev, MOCK.refuse.percent = true, true
    local h = draw(ns, "health", 84)
    expect(h.text:GetText() == unknown(ns, "? HP"), "both refused: ? HP, got " .. tostring(h.text:GetText()))
end

-- The text refused: "? HP", no error.
function P.textRefused()
    local ns = start(16001)
    MOCK.refuse.text = true
    local h = draw(ns, "health", 140)
    expect(h.text:GetText() == unknown(ns, "? HP"), "text refused: ? HP, got " .. tostring(h.text:GetText()))
    expect(h.left:GetText() == "" and h.right:GetText() == "", "text refused: the sides empty")
end

-- The bar refused: the hatch; the text still drawn.
function P.barRefused()
    local ns = start(16001, { barsRefuse = true })
    local h = draw(ns, "health", 84)
    expect(h.hatch:IsShown() and not h.bar:IsShown(), "bar refused: the hatch")
    expect(h.text:GetText() == "1327 / 3500", "bar refused: the text alone, got " .. tostring(h.text:GetText()))
end

local function fallback(ns, label)
    local h = draw(ns, "health", 84)
    expect(h.text:GetText() == unknown(ns, "? HP"), label .. ": ? HP, got " .. tostring(h.text:GetText()))
    expect(same(h.bar._barColor, ns.SecretDisplay.NEUTRAL), label .. ": the neutral fill, got " .. hex(h.bar._barColor))
    local p = draw(ns, "power", 46)
    expect(p.text:GetText() == unknown(ns, "?"), label .. ": power ?, got " .. tostring(p.text:GetText()))
end

-- In a fight and on an enemy's plate: drawn the same as out of combat.
local function drawnHere(ns, label)
    local h = draw(ns, "health", 84)
    expect(h.text:GetText() == "1327 / 3500" and h.text._secretText, label .. ": 1327 / 3500 drawn, got " .. tostring(h.text:GetText()))
    expect(h.bar._colorSecret and same(h.bar._barColor, ns.GetColor("threshold")), label .. ": the curve's colour, got " .. hex(h.bar._barColor))
    local p = draw(ns, "power", 46)
    expect(p.text:GetText() == "2140", label .. ": power 2140, got " .. tostring(p.text:GetText()))
end
function P.combat()
    local ns = start(16001)
    MOCK.lockdown = true
    MOCK.units.player.combat = true
    drawnHere(ns, "in combat")
end
function P.battleground()
    local ns = start(16001)
    MOCK.instance = "pvp"
    fallback(ns, "battleground")
    MOCK.instance = "arena"
    fallback(ns, "arena")
end
function P.enemyPlate()
    local ns = start(16001, { enemy = true, tab = "all" })
    drawnHere(ns, "enemy plate")
end

-- The colour from the curve, through the widget: 15% red, 38% yellow, 82% green.
local function bands(opts, label)
    local ns = start(16001, opts)
    for _, t in ipairs({ { 525, "danger" }, { 1327, "threshold" }, { 2870, "safe" } }) do
        MOCK.units.nameplate1.health = t[1]
        local h = draw(ns, "health", 84)
        expect(h.bar._colorSecret, label .. t[1] .. ": the colour from the hidden curve")
        expect(same(h.bar._barColor, ns.GetColor(t[2])), label .. t[1] .. ": " .. t[2] .. ", got " .. hex(h.bar._barColor))
    end
    return ns
end
function P.curve() bands(nil, "") end
function P.curveLinear() bands({ noStep = true }, "linear ") end

-- The curve refused (or the colour refused by the widget): the neutral fill, the text still drawn.
function P.curveRefused()
    local ns = start(16001)
    MOCK.refuse.colorCurve = true
    local h = draw(ns, "health", 84)
    expect(same(h.bar._barColor, ns.SecretDisplay.NEUTRAL), "curve refused: neutral, got " .. hex(h.bar._barColor))
    expect(h.text:GetText() == "1327 / 3500", "curve refused: the text still drawn")
end
function P.colorRefused()
    local ns = start(16001)
    MOCK.refuse.color = true
    local h = draw(ns, "health", 84)
    expect(same(h.bar._barColor, ns.SecretDisplay.NEUTRAL), "colour refused: neutral, got " .. hex(h.bar._barColor))
end

-- A widget that takes no hidden colour (MOCK.colorTakesSecrets off): the
-- neutral fill, the text still drawn, no error. A hidden part painted
-- anywhere outside SD.Color's pcall raises the widget's error.
function P.colorOff()
    local ns = start(16001)
    MOCK.colorTakesSecrets = false
    local h = draw(ns, "health", 84)
    expect(same(h.bar._barColor, ns.SecretDisplay.NEUTRAL), "no hidden colour: neutral, got " .. hex(h.bar._barColor))
    expect(h.text:GetText() == "1327 / 3500", "no hidden colour: the text still drawn, got " .. tostring(h.text:GetText()))
end

-- Colour-blind on: the readable and the hidden bar both get its bands (the curve made again).
function P.colorblind()
    local ns = start(16001)
    draw(ns, "health", 84)
    TALODDB.colorblind = true
    MOCK.units.nameplate1.health = 2870
    local h = draw(ns, "health", 84)
    expect(same(h.bar._barColor, ns.COLORBLIND_COLORS.safe), "hidden, colour-blind: its safe tone, got " .. hex(h.bar._barColor))
    MOCK.units.nameplate1.secret = nil
    h = draw(ns, "health", 84)
    expect(same(h.bar._barColor, ns.COLORBLIND_COLORS.safe), "readable, colour-blind: its safe tone, got " .. hex(h.bar._barColor))
end

-- The cast: the hidden name through the text, the time and the bar from the duration.
function P.cast()
    local ns = start(16001, { unit = { casting = "Flash Heal" } })
    local r = draw(ns, "cast", 112)
    expect(r.casting:GetText() == "Flash Heal" and r.casting._secretText, "the hidden name drawn, got " .. tostring(r.casting:GetText()))
    expect(r.castBar and r.castBar:IsShown() and r.castBar._timer, "the cast bar runs the duration")
    expect(r.castBar._timer[3] == Enum.StatusBarTimerDirection.ElapsedTime, "a cast fills up")
    expect(r.castBar.time:IsShown() and r.castBar.time:GetText() == "1.4", "the time left: 1.4, got " .. tostring(r.castBar.time:GetText()))
end
function P.channel()
    local ns = start(16001, { unit = { channel = "Mind Flay" } })
    local r = draw(ns, "cast", 112)
    expect(r.casting:GetText() == "Mind Flay", "the channel's name, got " .. tostring(r.casting:GetText()))
    expect(r.castBar._timer and r.castBar._timer[3] == Enum.StatusBarTimerDirection.RemainingTime, "a channel empties")
end
function P.castNameRefused()
    local ns = start(16001, { unit = { casting = "Flash Heal" } })
    MOCK.refuse.text = true
    local r = draw(ns, "cast", 112)
    expect(r.casting:GetText() == ns.Style.HEX.white .. "Casting|r " .. unknown(ns, "?"), "name refused: Casting ?, got "
        .. tostring(r.casting:GetText()))
end
function P.castTimeRefused()
    local ns = start(16001, { unit = { casting = "Flash Heal" } })
    MOCK.refuse.timer, MOCK.refuse.duration = true, true
    local r = draw(ns, "cast", 112)
    expect(not (r.castBar and r.castBar:IsShown()), "time refused: no bar")
    expect(not (r.castBar and r.castBar.time:IsShown()), "time refused: no time")
    expect(r.casting:GetText() == "Flash Heal", "time refused: the name still drawn")
end
function P.castTimerRefused()
    local ns = start(16001, { unit = { casting = "Flash Heal" } })
    MOCK.refuse.timer = true
    local r = draw(ns, "cast", 112)
    expect(not (r.castBar and r.castBar:IsShown()), "timer refused: no bar")
end
-- In a fight: drawn; in a battleground: "Casting ?" and no bar.
function P.castFight()
    local ns = start(16001, { unit = { casting = "Flash Heal" } })
    MOCK.lockdown = true
    local r = draw(ns, "cast", 112)
    expect(r.casting:GetText() == "Flash Heal", "in a fight: the name drawn, got " .. tostring(r.casting:GetText()))
    expect(r.castBar and r.castBar:IsShown(), "in a fight: the bar")
    MOCK.lockdown, MOCK.instance = false, "pvp"
    r = draw(ns, "cast", 112)
    expect(r.casting:GetText() == ns.Style.HEX.white .. "Casting|r " .. unknown(ns, "?"), "battleground: Casting ?")
    expect(not (r.castBar and r.castBar:IsShown()), "battleground: no bar")
end

-- The row's tooltip.
local function tipLines()
    local out = {}
    for i = 1, GameTooltip:NumLines() do
        local l, r = _G["GameTooltipTextLeft" .. i], _G["GameTooltipTextRight" .. i]
        out[#out + 1] = { l and l:GetText() or "", r and r:GetText() or "" }
    end
    return out
end
local function tipValue(label)
    for _, l in ipairs(tipLines()) do
        if tostring(l[1]):find(label, 1, true) then return l[2] end
    end
    return nil
end
local function tip(ns)
    local r = row(ns)
    r:Fire("OnLeave")
    r:Fire("OnEnter")
end
function P.tooltip()
    local ns = start(16001, { unit = { casting = "Flash Heal" } })
    tip(ns)
    local hp = tipValue("Health")
    expect(hp == "1327 / 3500 · 38%", "Health 1327 / 3500 · 38%, got " .. tostring(hp))
    local mana = tipValue(type(MANA) == "string" and MANA or "Mana")
    expect(mana == "2140 / 3000", "Mana 2140 / 3000, got " .. tostring(mana))
    expect(tipValue("Casting") == "Flash Heal", "Casting Flash Heal, got " .. tostring(tipValue("Casting")))
    local int = tipValue("Interruptible")
    expect(int and int:find("?", 1, true), "Interruptible ? on Forever, got " .. tostring(int))
end
function P.tooltipRefused()
    local ns = start(16001)
    MOCK.refuse.abbrev, MOCK.refuse.percent = true, true
    tip(ns)
    expect(tipValue("Health") == nil, "every piece refused: no Health line (never ?), got " .. tostring(tipValue("Health")))
end
function P.tooltipCastRefused()
    local ns = start(16001, { unit = { casting = "Flash Heal" } })
    MOCK.refuse.text = true
    tip(ns)
    local c = tipValue("Casting")
    expect(c and c:find("?", 1, true), "name refused: Casting ?, got " .. tostring(c))
end
function P.tooltipEnemy()
    local ns = start(16001, { enemy = true, tab = "all" })
    tip(ns)
    local hp = tipValue("Health")
    expect(hp == "1327 / 3500 · 38%", "enemy plate: Health 1327 / 3500 · 38%, got " .. tostring(hp))
    MOCK.instance = "pvp"
    tip(ns)
    hp = tipValue("Health")
    expect(hp and hp:find("?", 1, true), "battleground: Health ?, got " .. tostring(hp))
end

-- The Enemies panel's detail bar (90 px): drawn, also on an enemy; "? HP" in a battleground.
local function detail(opts, ns)
    ns = ns or start(16001, opts)
    ns.Overview.Select("enemies")
    MOCK.Tick(0.3)
    for _, r in ipairs(TALODPanel.rows) do
        if r:IsShown() and r.entry and r.entry.name == "Buddy" and r.detail and r.detail:IsShown() then return ns, r.detail end
    end
    fail("Buddy's detail line on the Enemies panel")
end
function P.detailDrawn()
    local ns, det = detail({ enemy = true, unit = { friend = true } })
    expect(det.hpText:GetText() == "1327 / 3500", "detail bar: 1327 / 3500, got " .. tostring(det.hpText:GetText()))
    expect(same(det.hp._barColor, ns.GetColor("threshold")), "detail bar: the curve colour, got " .. hex(det.hp._barColor))
end
function P.detailEnemy()
    local ns, det = detail({ enemy = true })
    expect(det.hpText:GetText() == "1327 / 3500", "detail bar on an enemy: 1327 / 3500, got " .. tostring(det.hpText:GetText()))
    expect(same(det.hp._barColor, ns.GetColor("threshold")), "detail bar on an enemy: the curve colour, got " .. hex(det.hp._barColor))
    MOCK.instance = "pvp"
    ns, det = detail(nil, ns)
    expect(det.hpText:GetText() == unknown(ns, "? HP"), "detail bar in a battleground: ? HP, got " .. tostring(det.hpText:GetText()))
    expect(same(det.hp._barColor, ns.SecretDisplay.NEUTRAL), "detail bar in a battleground: neutral, got " .. hex(det.hp._barColor))
end

-- End to end: the Friendly tab draws Buddy's row by itself out of combat.
function P.tab()
    local ns = start(16001)
    MOCK.Tick(0.3)
    local h = row(ns).health
    expect(h.text:GetText() == "1327 / 3500", "the tab's row: 1327 / 3500, got " .. tostring(h.text:GetText()))
end

---------------------------------------------------------------------------
-- The checks and their mutants
---------------------------------------------------------------------------
local misses = {}
local function Edit(old, new)
    return function(text)
        text = text:gsub("\r\n", "\n")
        local a, b = text:find(old, 1, true)
        if not a then misses[#misses + 1] = old:sub(1, 60) return text end
        return text:sub(1, a - 1) .. new .. text:sub(b + 1)
    end
end

local function holds(name)
    local ok, err = pcall(P[name])
    check(ok, name .. ": " .. tostring(err))
end
local function breaks(name, edits)
    misses = {}
    MOCK.sourceEdits = edits
    local ok, err = pcall(P[name])
    MOCK.sourceEdits = nil
    check(#misses == 0, "mutation anchor found: " .. tostring(misses[1]))
    check(not ok, name .. ": the mutant is caught")
    return err
end

local MUTANTS = {
    drawn84 = { ["OverviewUI.lua"] = Edit("    if allowed then\n        local row = SD.Layout(layout, w)", "    if false then\n        local row = SD.Layout(layout, w)") },
    split140 = { ["Compat.lua"] = Edit('    { min = 120, left = "pct", right = "both" },\n', "") },
    cur52 = { ["Compat.lua"] = Edit('    { min = 0, center = "cur" },', '    { min = 0, center = "both" },') },
    power = { ["Compat.lua"] = Edit('    { min = 90, center = "both" },', '    { min = 900, center = "both" },') },
    powerColor = { ["OverviewUI.lua"] = Edit("local color = v.powerToken and ns.PowerColor(v.powerToken) or SD.NEUTRAL", "local color = SD.NEUTRAL") },
    big = { ["Compat.lua"] = Edit("    if n < 10000 then return string.format", "    if n < 100000 then return string.format") },
    alike = { ["OverviewUI.lua"] = Edit('local PAIR, format = "%.0f / %.0f"', 'local PAIR, format = "%.0f/%.0f"') },
    amountRefused = { ["Compat.lua"] = Edit('    if hasPct and pcall(center.SetFormattedText, center, FMT.pct, pctRaw) then return "pct" end\n', "") },
    bothRefused = { ["OverviewUI.lua"] = Edit('Text(holder.text, health and Unknown("? HP") or Unknown("?"))', 'Text(holder.text, "")') },
    -- The pcall around the amounts' text removed.
    textRefused = { ["Compat.lua"] = Edit("    if piece == \"both\" then return (pcall(fs.SetFormattedText, fs, FMT.both, aRaw, bRaw)) end",
        "    if piece == \"both\" then fs:SetFormattedText(FMT.both, aRaw, bRaw) return true end") },
    -- The pcall around the bar's value removed.
    barRefused = { ["Compat.lua"] = Edit("    return (pcall(bar.SetValue, bar, value or valueRaw))", "    bar:SetValue(value or valueRaw) return true") },
    combat = { ["Compat.lua"] = Edit("    local _, kind = S.CallMulti(2, IsInInstance)\n", "    if ns.InCombat() then return false end\n    local _, kind = S.CallMulti(2, IsInInstance)\n") },
    battleground = { ["Compat.lua"] = Edit('    return kind ~= "pvp" and kind ~= "arena"', "    return true") },
    enemyPlate = { ["Compat.lua"] = Edit('    return kind ~= "pvp" and kind ~= "arena"', '    return kind ~= "pvp" and kind ~= "arena" and (S.Call(UnitIsFriend, "player", unit)) == true') },
    -- A hidden bar painted green without the sink.
    curve = { ["OverviewUI.lua"] = Edit('if health and allowed and SD.Color(bar, "SetStatusBarColor", unit) then',
        'if health and allowed then BarColor(bar, ns.GetColor("safe")) elseif false then') },
    curveLinear = { ["Compat.lua"] = Edit("        c:AddPoint(0.249, low)\n", "") },
    -- The pcall around the curve call removed.
    curveRefused = { ["Compat.lua"] = Edit("    local ok, color = pcall(UnitHealthPercent, unit, true, curve)", "    local ok, color = true, UnitHealthPercent(unit, true, curve)") },
    -- The pcall around the colour sink removed.
    colorRefused = { ["Compat.lua"] = Edit("    return (pcall(Paint, target, method, color))", "    Paint(target, method, color) return true") },
    colorOff = { ["OverviewUI.lua"] = Edit("            BarColor(bar, color)", "            bar:SetStatusBarColor(valueRaw or 0, 0, 0)") },
    colorblind = { ["Compat.lua"] = Edit("    if curves.palette == palette then return curves end", "    if curves.palette ~= nil then return curves end") },
    cast = { ["OverviewUI.lua"] = Edit("if hidden and allowed and SD.CastName(fs, v.castingRaw) then", "if false then") },
    channel = { ["Compat.lua"] = Edit("local dir = channel and (D and D.RemainingTime or 1) or (D and D.ElapsedTime or 0)", "local dir = D and D.ElapsedTime or 0") },
    -- The pcall around the name removed.
    castNameRefused = { ["Compat.lua"] = Edit("    return (pcall(fs.SetText, fs, nameRaw))", "    fs:SetText(nameRaw) return true") },
    -- The pcall around the duration call removed.
    castTimeRefused = { ["Compat.lua"] = Edit("    local ok, d = pcall(fn, unit)\n    if ok then return d end", "    local d = fn(unit)\n    if d then return d end") },
    -- The pcall around the timer removed.
    castTimerRefused = { ["Compat.lua"] = Edit("    return (pcall(bar.SetTimerDuration, bar, d, interp, dir))", "    bar:SetTimerDuration(d, interp, dir) return true") },
    castFight = { ["OverviewUI.lua"] = Edit("local allowed = (not hidden) or SD.SinksAllowed(unit)", "local allowed = true") },
    tooltip = { ["Panel.lua"] = Edit("if not ns.IS_FOREVER then no = select", "if true then no = select") },
    tooltipRefused = { ["Compat.lua"] = Edit("    if pct then return t:PairFormatted(label, tone, FMT.pct, pctRaw) end\n    return false",
        '    if pct then return t:PairFormatted(label, tone, FMT.pct, pctRaw) end\n    return t:Pair(label, "?", "unknown")') },
    -- The pcall around the tooltip's text removed.
    tooltipCastRefused = { ["Compat.lua"] = Edit("    return (pcall(fs.SetFormattedText, fs, fmt, ...))", "    fs:SetFormattedText(fmt, ...) return true") },
    tooltipEnemy = { ["Panel.lua"] = Edit("    local allowed = SD.SinksAllowed(e.unit)\n    if e.dead", "    local allowed = true\n    if e.dead") },
    detailDrawn = { ["Panel.lua"] = Edit("    if not (allowed and SD.DrawAmounts(row, det.hpText", "    if not (false and SD.DrawAmounts(row, det.hpText") },
    detailEnemy = { ["Panel.lua"] = Edit("    local allowed = SD.SinksAllowed(unit)\n    if shown then", "    local allowed = true\n    if shown then") },
    tab = { ["OverviewUI.lua"] = Edit("    HiddenCell(h, w, SD.HEALTH_LAYOUT, e.unit, v.hp, v.hpRaw, v.hpMax, v.hpMaxRaw, SD.NEUTRAL, true)",
        '    SetBarText(h, c.w, nil, Unknown("? HP"))') },
}


local function mutant(name)
    local err = breaks(name, MUTANTS[name])
    print("mutant " .. name .. ": " .. tostring(err):sub(1, 160))
    -- The mutant's own errors are how it fails; the runner fails a scenario on any.
    if TALODDB then TALODDB.errorLog = {} end
end
scenarios.secret_display_drawn84 = function() holds("drawn84") end
scenarios.secret_display_drawn84_mutant = function() mutant("drawn84") end
scenarios.secret_display_split140 = function() holds("split140") end
scenarios.secret_display_split140_mutant = function() mutant("split140") end
scenarios.secret_display_cur52 = function() holds("cur52") end
scenarios.secret_display_cur52_mutant = function() mutant("cur52") end
scenarios.secret_display_power = function() holds("power") end
scenarios.secret_display_power_mutant = function() mutant("power") end
scenarios.secret_display_powerColor = function() holds("powerColor") end
scenarios.secret_display_powerColor_mutant = function() mutant("powerColor") end
scenarios.secret_display_big = function() holds("big") end
scenarios.secret_display_big_mutant = function() mutant("big") end
scenarios.secret_display_alike = function() holds("alike") end
scenarios.secret_display_alike_mutant = function() mutant("alike") end
scenarios.secret_display_amountRefused = function() holds("amountRefused") end
scenarios.secret_display_amountRefused_mutant = function() mutant("amountRefused") end
scenarios.secret_display_bothRefused = function() holds("bothRefused") end
scenarios.secret_display_bothRefused_mutant = function() mutant("bothRefused") end
scenarios.secret_display_textRefused = function() holds("textRefused") end
scenarios.secret_display_textRefused_mutant = function() mutant("textRefused") end
scenarios.secret_display_barRefused = function() holds("barRefused") end
scenarios.secret_display_barRefused_mutant = function() mutant("barRefused") end
scenarios.secret_display_combat = function() holds("combat") end
scenarios.secret_display_combat_mutant = function() mutant("combat") end
scenarios.secret_display_battleground = function() holds("battleground") end
scenarios.secret_display_battleground_mutant = function() mutant("battleground") end
scenarios.secret_display_enemyPlate = function() holds("enemyPlate") end
scenarios.secret_display_enemyPlate_mutant = function() mutant("enemyPlate") end
scenarios.secret_display_curve = function() holds("curve") end
scenarios.secret_display_curve_mutant = function() mutant("curve") end
scenarios.secret_display_curveLinear = function() holds("curveLinear") end
scenarios.secret_display_curveLinear_mutant = function() mutant("curveLinear") end
scenarios.secret_display_curveRefused = function() holds("curveRefused") end
scenarios.secret_display_curveRefused_mutant = function() mutant("curveRefused") end
scenarios.secret_display_colorRefused = function() holds("colorRefused") end
scenarios.secret_display_colorRefused_mutant = function() mutant("colorRefused") end
scenarios.secret_display_colorOff = function() holds("colorOff") end
scenarios.secret_display_colorOff_mutant = function() mutant("colorOff") end
scenarios.secret_display_colorblind = function() holds("colorblind") end
scenarios.secret_display_colorblind_mutant = function() mutant("colorblind") end
scenarios.secret_display_cast = function() holds("cast") end
scenarios.secret_display_cast_mutant = function() mutant("cast") end
scenarios.secret_display_channel = function() holds("channel") end
scenarios.secret_display_channel_mutant = function() mutant("channel") end
scenarios.secret_display_castNameRefused = function() holds("castNameRefused") end
scenarios.secret_display_castNameRefused_mutant = function() mutant("castNameRefused") end
scenarios.secret_display_castTimeRefused = function() holds("castTimeRefused") end
scenarios.secret_display_castTimeRefused_mutant = function() mutant("castTimeRefused") end
scenarios.secret_display_castTimerRefused = function() holds("castTimerRefused") end
scenarios.secret_display_castTimerRefused_mutant = function() mutant("castTimerRefused") end
scenarios.secret_display_castFight = function() holds("castFight") end
scenarios.secret_display_castFight_mutant = function() mutant("castFight") end
scenarios.secret_display_tooltip = function() holds("tooltip") end
scenarios.secret_display_tooltip_mutant = function() mutant("tooltip") end
scenarios.secret_display_tooltipRefused = function() holds("tooltipRefused") end
scenarios.secret_display_tooltipRefused_mutant = function() mutant("tooltipRefused") end
scenarios.secret_display_tooltipCastRefused = function() holds("tooltipCastRefused") end
scenarios.secret_display_tooltipCastRefused_mutant = function() mutant("tooltipCastRefused") end
scenarios.secret_display_tooltipEnemy = function() holds("tooltipEnemy") end
scenarios.secret_display_tooltipEnemy_mutant = function() mutant("tooltipEnemy") end
scenarios.secret_display_detailDrawn = function() holds("detailDrawn") end
scenarios.secret_display_detailDrawn_mutant = function() mutant("detailDrawn") end
scenarios.secret_display_detailEnemy = function() holds("detailEnemy") end
scenarios.secret_display_detailEnemy_mutant = function() mutant("detailEnemy") end
scenarios.secret_display_tab = function() holds("tab") end
scenarios.secret_display_tab_mutant = function() mutant("tab") end

-- Era: values are readable; the same layout and the safety tones, no hidden path.
scenarios.secret_display_era = function()
    local ns = start(11509, { unit = { casting = "Flash Heal" } })
    local h = draw(ns, "health", 84)
    check(h.text:GetText() == "1327 / 3500", "Era 84 px: 1327 / 3500, got " .. tostring(h.text:GetText()))
    check(same(h.bar._barColor, ns.GetColor("threshold")), "Era 38%: the threshold tone, got " .. hex(h.bar._barColor))
    h = draw(ns, "health", 140)
    check(h.left:GetText() == "38%" and h.right:GetText() == "1327 / 3500", "Era 140 px: 38% | 1327 / 3500")
    tip(ns)
    check(tipValue("Interruptible") == "yes", "Era: Interruptible yes, got " .. tostring(tipValue("Interruptible")))
    local r = draw(ns, "cast", 112)
    check(r.casting:GetText():find("Flash Heal", 1, true), "Era: the cast's name")
end

---------------------------------------------------------------------------
-- traces352: every state as text, for the design review
-- (TALOD_OV_TRACE names the file; %IFACE% becomes era / forever)
---------------------------------------------------------------------------
local CHAR = 4.6   -- the 9 pt bar font, per letter (an estimate)
local function plain(s)
    s = tostring(s or "")
    return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function est(s) return #(plain(s):gsub("[\128-\191]", "")) * CHAR end

local function traces352(iface)
    local forever = iface == 16001
    local out = {}
    local function line(s) out[#out + 1] = s end
    local function toneOf(ns, c)
        if not c then return "none" end
        for _, k in ipairs({ "safe", "threshold", "danger" }) do
            if same(c, ns.GetColor(k)) then return k end
        end
        if same(c, ns.SecretDisplay.NEUTRAL) then return "neutral t4" end
        for _, k in ipairs({ "MANA", "RAGE", "ENERGY" }) do if same(c, ns.PowerColor(k)) then return k:lower() end end
        return "other"
    end
    local function cell(ns, label, kind, w)
        local h = draw(ns, kind, w)
        local parts = {}
        local ctr, l, r = text(h.text), h.left and h.left:GetText() or "", h.right and h.right:GetText() or ""
        if l ~= "" or r ~= "" then
            parts[#parts + 1] = string.format("left \"%s\" | right \"%s\"", plain(l), plain(r))
            local need = est(l) + est(r) + 12
            parts[#parts + 1] = string.format("(~%d of %d px)", need, w)
        else
            parts[#parts + 1] = string.format("\"%s\"%s", plain(ctr), (ctr or ""):find("^|c") and " [unknown tone]" or "")
            parts[#parts + 1] = string.format("(~%d of %d px)", est(ctr) + 8, w)
        end
        local bar = h.bar
        local bc = bar and bar._barColor
        parts[#parts + 1] = h.hatch:IsShown() and "bar: hatched" or string.format("bar %s/%s %s #%s%s",
            tostring(bar:GetValue()), tostring(select(2, bar:GetMinMaxValues())), toneOf(ns, bc), hex(bc),
            bar._colorSecret and " (from the hidden curve)" or "")
        line(string.format("  %-34s %3d px  %s", label, w, table.concat(parts, "  ")))
    end
    -- Each block starts clean: no refusal, fight or instance left from the
    -- one before, and the earlier copy of the addon stopped (its frames,
    -- events and timers dropped), so it cannot draw over this one.
    local base
    local function each(label, opts, fn)
        if not base then
            base = #MOCK.frames
        else
            local keep = {}
            for i = 1, base do keep[MOCK.frames[i]] = true end
            for i = #MOCK.frames, base + 1, -1 do MOCK.frames[i] = nil end
            for frame in pairs(MOCK.events) do if not keep[frame] then MOCK.events[frame] = nil end end
            MOCK.timers = {}
        end
        MOCK.refuse, MOCK.lockdown, MOCK.instance = {}, false, nil
        if TALODDB then TALODDB.colorblind = nil end
        local ok, err = pcall(function()
            local ns = start(iface, opts)
            fn(ns)
        end)
        if not ok then line("  !! " .. label .. ": " .. tostring(err)) check(false, label .. ": " .. tostring(err)) end
    end

    line("TALOD 0.35.2 hidden values on the Overview: " .. (forever and "Forever (health, power and casts hidden; widgets draw them)" or "Era (every value readable)"))
    line("Buddy: a friendly player's plate, 1327 / 3500 health (38%), 2140 / 3000 mana, out of combat unless said.")
    line("Width estimate: " .. CHAR .. " px per letter (9 pt outline), 4 px padding each side.")
    line("")
    line("A. Health by the column's width")
    each("A", nil, function(ns)
        for _, w in ipairs({ 140, 120, 119, 84, 64, 63, 52, 48 }) do cell(ns, "health", "health", w) end
    end)
    line("")
    line("B. Power")
    each("B", nil, function(ns)
        cell(ns, "mana", "power", 46)
        cell(ns, "mana", "power", 90)
    end)
    each("B rage", { unit = { powerType = 1, power = 40, powerMax = 100 } }, function(ns)
        cell(ns, "rage", "power", 46)
        cell(ns, "rage", "power", 90)
    end)
    each("B none", { unit = { powerType = 9 } }, function(ns) cell(ns, "unknown power type", "power", 46) end)
    line("")
    line("C. Above 10K (12400 / 15100)")
    each("C", { unit = { health = 12400, healthMax = 15100 } }, function(ns)
        for _, w in ipairs({ 140, 84, 64, 52 }) do cell(ns, "12.4K / 15.1K", "health", w) end
    end)
    line("")
    line("D. The bands (15 / 38 / 82%)")
    for _, cb in ipairs({ false, true }) do
        each("D", { colorblind = cb }, function(ns)
            for _, hp in ipairs({ 525, 1327, 2870 }) do
                MOCK.units.nameplate1.health = hp
                cell(ns, (cb and "colour-blind " or "") .. math.floor(hp / 35 + 0.5) .. "%", "health", 84)
            end
        end)
    end
    if forever then
        each("D linear", { noStep = true }, function(ns)
            for _, hp in ipairs({ 525, 871, 875, 1745, 1750, 2870 }) do
                MOCK.units.nameplate1.health = hp
                cell(ns, "no step type, " .. string.format("%.1f", hp / 35) .. "%", "health", 84)
            end
        end)
    end
    line("")
    line("E. In a fight and on an enemy's plate (drawn); battleground and arena (fallbacks)")
    each("E combat", nil, function(ns)
        MOCK.lockdown = true
        cell(ns, "in combat", "health", 84)
        cell(ns, "in combat", "power", 46)
    end)
    each("E bg", nil, function(ns)
        MOCK.instance = "pvp"
        cell(ns, "battleground", "health", 84)
        MOCK.instance = "arena"
        cell(ns, "arena", "health", 84)
    end)
    each("E enemy", { enemy = true, tab = "all" }, function(ns)
        cell(ns, "enemy plate", "health", 84)
        cell(ns, "enemy plate", "power", 46)
        MOCK.lockdown = true
        cell(ns, "enemy plate in combat", "health", 140)
        MOCK.lockdown = false
        MOCK.instance = "pvp"
        cell(ns, "enemy plate in a battleground", "health", 84)
    end)
    line("")
    line("F. A widget refuses a piece (forced)")
    local forced = {
        { "amount refused", { abbrev = true } }, { "percent refused", { percent = true } },
        { "amount and percent refused", { abbrev = true, percent = true } }, { "text refused", { text = true } },
        { "curve refused", { colorCurve = true } }, { "colour refused", { color = true } },
    }
    for _, f in ipairs(forced) do
        each("F", nil, function(ns)
            for k, v in pairs(f[2]) do MOCK.refuse[k] = v end
            cell(ns, f[1], "health", 84)
            cell(ns, f[1], "health", 140)
        end)
    end
    each("F bar", { barsRefuse = true }, function(ns) cell(ns, "bar refused", "health", 84) end)
    line("")
    line("G. Casting (112 px column)")
    local function castLine(ns, label)
        local r = draw(ns, "cast", 112)
        local b = r.castBar
        line(string.format("  %-34s name \"%s\"  time %s  bar %s", label, plain(r.casting:GetText()),
            (b and b.time:IsShown()) and ("\"" .. tostring(b.time:GetText()) .. "\"") or "none",
            (b and b:IsShown()) and ((b._timer and b._timer[3] == 1) and "empties (channel)" or "fills (cast)") or "none"))
    end
    each("G", { unit = { casting = "Flash Heal" } }, function(ns)
        castLine(ns, "cast")
        MOCK.lockdown = true
        castLine(ns, "cast in combat")
        MOCK.lockdown = false
        MOCK.instance = "pvp"
        castLine(ns, "cast in a battleground")
        MOCK.instance = nil
        MOCK.refuse.text = true
        castLine(ns, "name refused")
        MOCK.refuse.text = nil
        MOCK.refuse.timer, MOCK.refuse.duration = true, true
        castLine(ns, "time refused")
    end)
    each("G channel", { unit = { channel = "Mind Flay" } }, function(ns) castLine(ns, "channel") end)
    line("")
    line("H. The row's tooltip")
    local function tipTrace(ns, label)
        tip(ns)
        line("  " .. label .. ":")
        for _, l in ipairs(tipLines()) do
            if l[1] ~= "" or l[2] ~= "" then line(string.format("    %-16s %s", plain(l[1]), plain(l[2]))) end
        end
    end
    each("H", { unit = { casting = "Flash Heal" } }, function(ns) tipTrace(ns, "friendly, casting") end)
    each("H refused", nil, function(ns)
        MOCK.refuse.abbrev, MOCK.refuse.percent = true, true
        tipTrace(ns, "every health piece refused")
    end)
    each("H enemy", { enemy = true, tab = "all" }, function(ns) tipTrace(ns, "enemy plate") end)
    each("H combat", nil, function(ns)
        MOCK.lockdown = true
        tipTrace(ns, "in combat")
    end)
    each("H bg", { enemy = true, tab = "all" }, function(ns)
        MOCK.instance = "pvp"
        tipTrace(ns, "enemy plate in a battleground")
    end)
    line("")
    line("I. The Enemies panel's detail bar (90 px)")
    for _, d in ipairs({ { "friendly-flagged", { enemy = true, unit = { friend = true } } }, { "enemy", { enemy = true } },
            { "enemy in a fight", { enemy = true }, "fight" }, { "enemy in a battleground", { enemy = true }, "pvp" } }) do
        each("I", d[2], function(ns)
            if d[3] == "fight" then MOCK.lockdown = true elseif d[3] then MOCK.instance = d[3] end
            ns.Overview.Select("enemies")
            MOCK.Tick(0.3)
            for _, r in ipairs(TALODPanel.rows) do
                if r:IsShown() and r.entry and r.detail and r.detail:IsShown() then
                    line(string.format("  %-34s \"%s\"  bar %s #%s%s", d[1], plain(r.detail.hpText:GetText()),
                        toneOf(ns, r.detail.hp._barColor), hex(r.detail.hp._barColor), r.detail.hatch:IsShown() and " [hatched]" or ""))
                end
            end
        end)
    end
    line("")
    line("J. Comparison: three ways to write the health (84 and 140 px)")
    local variants = {
        { "percent only", { { min = 0, center = "pct" } } },
        { "current / max", { { min = 0, center = "both" } } },
        { "both", { { min = 0, left = "pct", right = "both" } } },
    }
    for _, hp in ipairs({ { 1327, 3500 }, { 12400, 15100 } }) do
        each("J", { unit = { health = hp[1], healthMax = hp[2] } }, function(ns)
            local SD = ns.SecretDisplay
            local keep = SD.HEALTH_LAYOUT
            for _, w in ipairs({ 84, 140 }) do
                local cols = {}
                for _, v in ipairs(variants) do
                    SD.HEALTH_LAYOUT = v[2]
                    ns.OverviewUI.Forget()   -- the kept texts are for the layout before
                    local h = draw(ns, "health", w)
                    local l, r = h.left and h.left:GetText() or "", h.right and h.right:GetText() or ""
                    local s, need
                    if l ~= "" or r ~= "" then
                        s, need = "[" .. plain(l) .. " .. " .. plain(r) .. "]", est(l) + est(r) + 12
                    else
                        s, need = "[" .. plain(h.text:GetText()) .. "]", est(h.text:GetText()) + 8
                    end
                    cols[#cols + 1] = string.format("%s: %-22s ~%d px%s", v[1], s, need, need > w and " (clips)" or "")
                end
                line(string.format("  %5d / %-5d %3d px | %s", hp[1], hp[2], w, table.concat(cols, " | ")))
            end
            SD.HEALTH_LAYOUT = keep
        end)
    end
    line("  Chosen (board v50 / v51): both from 120 px, current / max from 64 px, current below.")
    line("")
    line("Dead: \"Dead\" muted (range column and bar). Neutral fill: t4 #" .. hex({ 0x80 / 255, 0x86 / 255, 0x92 / 255 }) .. ".")
    local path = os.getenv and os.getenv("TALOD_OV_TRACE")
    if path and path ~= "" then
        local fh = io.open((path:gsub("%%IFACE%%", forever and "forever" or "era")), "wb")
        if fh then fh:write(table.concat(out, "\n"), "\n") fh:close() end
    end
end
scenarios.secret_display_traces352_era = function() traces352(11509) end
scenarios.secret_display_traces352_forever = function() traces352(16001) end
