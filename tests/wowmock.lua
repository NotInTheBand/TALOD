-- Minimal WoW API mock for offline smoke tests (Lua 5.1). Not loaded by the game.
-- It models only what TALOD touches , loosely: frames remember scripts,
-- points, shown state and text; units come from MOCK.units; item range checks
-- compare MOCK distances with the probe item ranges.

MOCK = {
    iface = 11509,
    time = 100,
    prints = {},
    sounds = {},
    events = {},       -- [frame] = { event = true }
    frames = {},
    units = {},
    secretMode = false, -- when true, values wrapped with MOCK.Secret() are secret
    combatLog = false,
}

---------------------------------------------------------------------------
-- Secrets
---------------------------------------------------------------------------
local secretMeta = {
    __index = function() error("attempt to index a secret value", 2) end,
    -- MOCK.secretConcat: as on the newer engine, joining a secret gives a secret.
    __concat = function()
        if MOCK.secretConcat then return MOCK.Secret("") end
        error("attempt to concatenate a secret value", 2)
    end,
    __lt = function() error("attempt to compare a secret value", 2) end,
    __le = function() error("attempt to compare a secret value", 2) end,
    __call = function() error("attempt to call a secret value", 2) end,
    __tostring = function() error("attempt to tostring a secret value", 2) end,
}
local secrets = setmetatable({}, { __mode = "k" })
function MOCK.Secret(v)
    local s = setmetatable({}, secretMeta)
    secrets[s] = v
    return s
end
-- MOCK.SecretNumbers[n] = true: the plain number n is secret too (the real client's secrets are
-- the values themselves); read through the functions the addon captured at load (secrets = true).
MOCK.SecretNumbers = {}
local function isSecret(v)
    if type(v) == "number" then return MOCK.SecretNumbers[v] == true end
    return type(v) == "table" and secrets[v] ~= nil
end
-- For the mock's own sinks and the tests: a secret's value, and whether it was one.
function MOCK.Reveal(v)
    if isSecret(v) then
        if type(v) == "number" then return v, true end
        return secrets[v], true
    end
    return v, false
end

function MOCK.EnableSecrets()
    issecretvalue = function(v) return isSecret(v) end
    canaccessvalue = function(v) return not isSecret(v) end
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------
local Widget = {}
function MOCK_NOOP() return nil end
local widgetMeta = { __index = function(t, k)
    local m = Widget[k]
    if m then return m end
    -- Unknown methods (capitalized, like WoW's) are harmless no-ops returning nil.
    -- One shared no-op (a new closure per lookup would be garbage the client never makes:
    -- its widget methods exist; the allocation gate counts what the addon allocates).
    if type(k) == "string" and k:match("^%u") then return MOCK_NOOP end
    return nil
end }

local function NewWidget(kind, name, parent)
    local w = setmetatable({ _kind = kind, _name = name, _parent = parent, _shown = true, _scripts = {}, _points = {},
        _text = "", _value = 0, _min = 0, _max = 1, _checked = false, _width = 100, _height = 20, _alpha = 1 }, widgetMeta)
    if name then _G[name] = w end
    MOCK.frames[#MOCK.frames + 1] = w
    w._idx = #MOCK.frames
    return w
end
MOCK.NewWidget = NewWidget
-- The frames that ever had an OnUpdate, so a tick visits those only (in creation
-- order, as a walk over every frame would): the client never charges an addon's
-- frame for walking its other widgets, and the frame-budget scenarios time ticks.
MOCK.updaters, MOCK.updList = {}, {}
-- Every frame dropped (a fresh load in the same Lua state): the frames and the OnUpdate list.
function MOCK.ClearFrames()
    for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
    MOCK.updaters, MOCK.updList = {}, {}
end
local function Updater(w, event)
    if event ~= "OnUpdate" or MOCK.updaters[w] then return end
    MOCK.updaters[w] = true
    local list, idx = MOCK.updList, w._idx or 0
    local a, b = 1, #list + 1
    while a < b do
        local m = math.floor((a + b) / 2)
        if (list[m]._idx or 0) > idx then b = m else a = m + 1 end
    end
    table.insert(list, a, w)
    -- Inserted at or before the frame a tick is running: that frame moved one on.
    if MOCK.updPos and a <= MOCK.updPos then MOCK.updPos = MOCK.updPos + 1 end
end

function Widget:GetName() return self._name end
-- A button pressed by a key binding or /click: its OnClick runs (inside the press).
function Widget:Click(button) return self:Fire("OnClick", button or "LeftButton", false) end
function Widget:IsMouseOver() return self._mouseOver == true end
function Widget:GetObjectType() return self._kind end
function Widget:SetScript(event, fn) self._scripts[event] = fn if fn then Updater(self, event) end end
-- Keyboard: a frame with keys on gets every press (MOCK.KeyDown); without
-- propagation it would eat them (MOCK.keysEaten counts that).
function Widget:EnableKeyboard(on) self._keyboard = on and true or false; MOCK.keyFrames[self] = on or nil end
function Widget:SetPropagateKeyboardInput(on)
    if MOCK.lockdown then error("SetPropagateKeyboardInput: blocked in combat", 2) end
    self._propagate = on and true or false
end
function Widget:GetPropagateKeyboardInput() return self._propagate == true end
function Widget:GetScript(event) return self._scripts[event] end
function Widget:HookScript(event, fn)
    local old = self._scripts[event]
    self._scripts[event] = function(...) if old then old(...) end fn(...) end
    Updater(self, event)
end
function Widget:Fire(event, ...) local fn = self._scripts[event]; if fn then return MOCK.Script(fn, self, ...) end end
function Widget:Show()
    local was = self._shown; self._shown = true
    if not was then self:Fire("OnShow") end
end
function Widget:Hide()
    local was = self._shown; self._shown = false
    if was then self:Fire("OnHide") end
end
function Widget:SetShown(v) if v then self:Show() else self:Hide() end end
function Widget:IsShown() return self._shown end
function Widget:IsVisible() return self._shown end
function Widget:IsForbidden() return false end
function Widget:IsProtected() return false end
function Widget:SetPoint(...) self._points[#self._points + 1] = { ... } end
function Widget:ClearAllPoints() self._points = {} self._allPoints = nil end
function Widget:GetPoint(i)
    local p = self._points[i or 1]
    if not p then return "CENTER", UIParent, "CENTER", 0, 0 end
    local rel = p[2]
    if type(rel) == "string" then rel = _G[rel] end
    return p[1], rel, p[3], p[4], p[5]
end
function Widget:SetParent(p) self._parent = p end
function Widget:GetParent() return self._parent end
-- Like the game: a frame whose size changes runs its OnSizeChanged.
local function Resized(self, w, h)
    local changed = self._width ~= w or self._height ~= h
    self._width, self._height = w, h
    if changed then self:Fire("OnSizeChanged", w, h) end
end
function Widget:SetSize(w, h) Resized(self, w, h) end
function Widget:SetWidth(w) Resized(self, w, self._height) end
function Widget:SetHeight(h) Resized(self, self._width, h) end
function Widget:GetWidth() return self._width end
function Widget:GetHeight() return self._height end
function Widget:SetAlpha(a) self._alpha = a end
function Widget:GetAlpha() return self._alpha end
-- MOCK.textTakesSecrets: a font string draws a secret (as 12.x widgets may);
-- it keeps what it shows for the tests, and _secretText says it was hidden.
-- Without it, or with MOCK.refuse.text, it raises an error on a secret.
local function Unwrapped(n, ...)
    local args, hidden = { ... }, false
    for i = 1, n do
        if isSecret(args[i]) then args[i], hidden = secrets[args[i]], true end
    end
    return args, hidden
end
function Widget:SetText(t)
    if type(t) == "table" and isSecret(t) then
        if not MOCK.textTakesSecrets or (MOCK.refuse and MOCK.refuse.text) then error("FontString:SetText(): secret refused", 2) end
        self._text, self._secretText = secrets[t], true
        return
    end
    -- (A nil written to a missing key grows the table in 5.1: only clear one that is set.)
    self._text = t
    if self._secretText then self._secretText = nil end
end
function Widget:GetText() return self._text end
function Widget:SetFormattedText(fmt, ...)
    if MOCK.textTakesSecrets then
        local n = select("#", ...)
        local args, hidden = Unwrapped(n, ...)
        if hidden and MOCK.refuse and MOCK.refuse.text then error("FontString:SetFormattedText(): secret refused", 2) end
        self._text, self._secretText = string.format(fmt, unpack(args, 1, n)), hidden or nil
        return
    end
    self._text = string.format(fmt, ...)
    if self._secretText then self._secretText = nil end
end
function Widget:GetStringHeight() return 14 end
-- Line spacing kept so tests can read it back.
function Widget:SetSpacing(s) self._spacing = s end
function Widget:GetSpacing() return self._spacing or 0 end
-- A test may give text a width (MOCK.textWidth(fs)); else 100.
function Widget:GetStringWidth() return MOCK.textWidth and MOCK.textWidth(self) or 100 end
-- No layout engine: a test sets _truncated on a font string to say the game cut it with "...".
function Widget:IsTruncated() return self._truncated == true end
function Widget:SetTextColor(r, g, b, a) self._color = { r, g, b, a } end
function Widget:GetTextColor() local c = self._color or { 1, 1, 1 } return c[1], c[2], c[3], c[4] or 1 end
-- Colours kept so tests can read them back (the look's tones).
function Widget:SetColorTexture(r, g, b, a) self._colorTex = { r, g, b, a or 1 } self._texture = nil end
-- MOCK.colorTakesSecrets: a colour from secret parts is drawn (_colorSecret
-- says so). Without it, or with MOCK.refuse.color, a secret part raises an
-- error (as the text does). No table for a plain colour (the frame's garbage).
local function Plain(v) if isSecret(v) then return secrets[v] end return v end
local function SecretColor(self, r, g, b, a)
    if not (isSecret(r) or isSecret(g) or isSecret(b) or isSecret(a)) then
        if MOCK.colorTakesSecrets then self._colorSecret = false end
        return r, g, b, a
    end
    if not MOCK.colorTakesSecrets or (MOCK.refuse and MOCK.refuse.color) then
        error("SetStatusBarColor(): secret refused", 3)
    end
    self._colorSecret = true
    return Plain(r), Plain(g), Plain(b), Plain(a)
end
function Widget:SetVertexColor(r, g, b, a)
    r, g, b, a = SecretColor(self, r, g, b, a)
    self._vertex = { r, g, b, a or 1 }
end
function Widget:SetStatusBarColor(r, g, b, a)
    r, g, b, a = SecretColor(self, r, g, b, a)
    self._barColor = { r, g, b, a or 1 }
end
-- 12.x status bars run a duration object themselves; MOCK.refuse.timer: refused.
function Widget:SetTimerDuration(d, interpolation, direction)
    if MOCK.refuse and MOCK.refuse.timer then error("StatusBar:SetTimerDuration(): refused", 2) end
    self._timer = { d, interpolation, direction }
end
function Widget:SetFontObject(font) self._fontObject = font end
function Widget:GetFont() return "Fonts\\FRIZQT__.TTF", 14, "" end
function Widget:SetFont(file, size, flags) self._fontSize = size end
function Widget:CreateFontString(name, layer, template)
    local f = NewWidget("FontString", name, self)
    f._layer, f._template = layer or "ARTWORK", template
    return f
end
function Widget:CreateTexture(name, layer, template, sublevel)
    local t = NewWidget("Texture", name, self)
    t._layer, t._sublevel = layer or "ARTWORK", sublevel or 0
    return t
end
-- What the layout checks and the layout traces read back (tests/layout.lua); the
-- game draws these, the mock only keeps them.
function Widget:SetAllPoints(rel) self._allPoints = rel or true end
function Widget:SetDrawLayer(layer, sublevel) self._layer, self._sublevel = layer, sublevel or 0 end
function Widget:GetDrawLayer() return self._layer or "ARTWORK", self._sublevel or 0 end
function Widget:SetFrameStrata(s) self._strata = s end
function Widget:GetFrameStrata()
    if self._strata then return self._strata end
    local p = self._parent
    return p and p.GetFrameStrata and p:GetFrameStrata() or "MEDIUM"
end
function Widget:SetJustifyH(j) self._justifyH = j end
function Widget:SetJustifyV(j) self._justifyV = j end
function Widget:SetWordWrap(on) self._wrap = on and true or false end
function Widget:SetBlendMode(m) self._blend = m end
function Widget:SetDesaturated(on) self._desaturated = on and true or false end
function Widget:SetGradient(orientation, a, b) self._gradientRaw = { orientation, a, b } end
function Widget:SetAtlas(name) self._atlas = name self._texture = nil return true end
function Widget:SetMask(path) self._mask = path ~= "" and path or nil end
function Widget:SetHorizTile(on) self._horizTile = on and true or false end
function Widget:SetVertTile(on) self._vertTile = on and true or false end
function Widget:SetHitRectInsets(l, r, t, b) self._hitInsets = { l, r, t, b } end
MOCK.Widget = Widget
-- Textures keep what they were given (path, texcoords) so tests can read it back.
-- Like the game since texture paths are checked: true when the file loads.
-- MOCK.missingFiles[path] = true plays a file the client does not see yet
-- (added since the game started: a /reload does not load new files).
function Widget:SetTexture(path)
    self._texture = path
    self._colorTex = nil
    if path ~= nil and MOCK.missingFiles and MOCK.missingFiles[path] then return false end
    return true
end
function Widget:GetTexture() return self._texture end
function Widget:SetTexCoord(...) self._texCoord = { ... } end
function Widget:GetTexCoord()
    local c = self._texCoord or { 0, 1, 0, 1 }
    return c[1], c[2], c[3], c[4]
end
function Widget:CreateLine(name) return NewWidget("Line", name, self) end
-- Edges for snapping tests: set _l/_r/_t/_b on a frame.
function Widget:GetLeft() return self._l end
function Widget:GetRight() return self._r end
function Widget:GetTop() return self._t end
function Widget:GetBottom() return self._b end
-- Clamped to the screen: the resolved rect is moved inside it (as the client does).
function Widget:SetClampedToScreen(on) self._clamped = on and true or false end
function Widget:IsClampedToScreen() return self._clamped == true end
-- Moving: as the client leaves a frame it moved, StopMovingOrSizing anchors it
-- to the screen with no relative frame (GetPoint's second value is nil): its
-- BOTTOMLEFT at its current place. MOCK.dragTo = { x, y } (UI units, its
-- bottom left) plays where the mouse took it.
function Widget:StartMoving() self._moving = true end
function Widget:StopMovingOrSizing()
    if not self._moving then return end
    self._moving = nil
    local l, b = self:GetRect()
    if MOCK.dragTo then
        local e = self:GetEffectiveScale()
        l, b = MOCK.dragTo[1] / e, MOCK.dragTo[2] / e
    end
    if not l then return end
    local p = { "BOTTOMLEFT", nil, "BOTTOMLEFT", l, b }
    p._screen = true
    self._points, self._allPoints = { p }, nil
end
-- Scale: SetScale is kept; the effective scale is the product up the parent chain.
function Widget:SetScale(s) self._scale = s end
function Widget:GetScale() return self._scale or 1 end
function Widget:GetEffectiveScale()
    local s, f, n = 1, self, 0
    while f and n < 64 do
        s = s * (f._scale or 1)
        f, n = f._parent, n + 1
    end
    return s
end
-- left, bottom, width, height from the anchors (UIParent is the screen), as the
-- client resolves them, in screen units (each frame's offsets and size times its
-- effective scale); edges set on a frame (_l, _b) win. nil when not placed.
local H_EDGE = { LEFT = "l", RIGHT = "r", TOPLEFT = "l", TOPRIGHT = "r", BOTTOMLEFT = "l", BOTTOMRIGHT = "r" }
local V_EDGE = { TOP = "t", BOTTOM = "b", TOPLEFT = "t", TOPRIGHT = "t", BOTTOMLEFT = "b", BOTTOMRIGHT = "b" }
local function ScreenRect(f, depth)
    local e = f:GetEffectiveScale()
    if f == UIParent then return 0, 0, UIParent._width * e, UIParent._height * e end
    if f._l and f._b then
        return f._l * e, f._b * e, ((f._r or f._l + f._width) - f._l) * e, ((f._t or f._b + f._height) - f._b) * e
    end
    if (depth or 0) > 20 then return nil end
    local pts = {}
    if f._allPoints then
        local rel = f._allPoints ~= true and f._allPoints or f._parent
        pts[1] = { "TOPLEFT", rel, "TOPLEFT", 0, 0 }
        pts[2] = { "BOTTOMRIGHT", rel, "BOTTOMRIGHT", 0, 0 }
    end
    for _, p in ipairs(f._points) do
        local point, a, b, c, d = p[1], p[2], p[3], p[4], p[5]
        if type(a) == "string" then a = _G[a] end
        if type(a) == "number" then pts[#pts + 1] = { point, f._parent, point, a, b }
        elseif a == nil and p._screen then pts[#pts + 1] = { point, UIParent, b or point, c or 0, d or 0 }
        elseif a == nil then pts[#pts + 1] = { point, f._parent, point, 0, 0 }
        else pts[#pts + 1] = { point, a, b or point, c or 0, d or 0 } end
    end
    local l, r, cx, t, bt, cy
    for _, p in ipairs(pts) do
        local rel = p[2] or UIParent
        local rl, rb, rw, rh = ScreenRect(rel, (depth or 0) + 1)
        if rl then
            local hx, vy = H_EDGE[p[3]], V_EDGE[p[3]]
            local x = (hx == "l" and rl or hx == "r" and rl + rw or rl + rw / 2) + p[4] * e
            local y = (vy == "b" and rb or vy == "t" and rb + rh or rb + rh / 2) + p[5] * e
            local h, v = H_EDGE[p[1]], V_EDGE[p[1]]
            if h == "l" then l = x elseif h == "r" then r = x else cx = x end
            if v == "t" then t = y elseif v == "b" then bt = y else cy = y end
        end
    end
    local w, hgt = f._width * e, f._height * e
    if l and r then w = r - l elseif r then l = r - w elseif cx and not l then l = cx - w / 2 end
    if t and bt then hgt = t - bt elseif t then bt = t - hgt elseif cy and not bt then bt = cy - hgt / 2 end
    if not (l and bt) then return nil end
    if f._clamped then
        local _, _, SW, SH = ScreenRect(UIParent)
        l = math.max(0, math.min(l, SW - w))
        bt = math.max(0, math.min(bt, SH - hgt))
    end
    return l, bt, w, hgt
end
MOCK.ScreenRect = function(f) return ScreenRect(f) end
-- In the frame's own units, as GetRect answers.
local function MockRect(f)
    local l, b, w, h = ScreenRect(f)
    if not l then return nil end
    local e = f:GetEffectiveScale()
    return l / e, b / e, w / e, h / e
end
-- MOCK.staleRects: GetRect answers with the layout as it was when the frame
-- began (MOCK.Tick); a frame anchored or sized since then still reads its old
-- place. A robustness check for code that must not depend on measuring right
-- after it lays out, not the client's behaviour (it resolves a rect on
-- request). MOCK.FreshRect is the layout as it is now.
local staleRect = setmetatable({}, { __mode = "k" })
function MOCK.SnapRects()
    for k in pairs(staleRect) do staleRect[k] = nil end
    for _, f in ipairs(MOCK.frames) do
        local l, b, w, h = MockRect(f)
        if l then staleRect[f] = { l, b, w, h } end
    end
end
function MOCK.FreshRect(f) return MockRect(f) end
function Widget:GetRect()
    -- MOCK.noRectWhenHidden: a hidden frame has no rect (whether the client answers is not known).
    if MOCK.noRectWhenHidden and not self._shown then return nil end
    local s = MOCK.staleRects and staleRect[self]
    if s then return s[1], s[2], s[3], s[4] end
    return MockRect(self)
end
function Widget:GetCenter()
    -- WoW Forever: addons may not measure nameplates ("restricted regions").
    if MOCK.restrictPlates and self._isPlate then
        error("NamePlate:GetCenter(): Action[FrameMeasurement] failed because[Can't measure restricted regions]")
    end
    return self._cx, self._cy
end
function Widget:SetChecked(v) self._checked = v and true or false end
function Widget:GetChecked() return self._checked end
-- MOCK.barsTakeSecrets: a status bar draws a secret value (as 12.x widgets
-- may); off, a secret makes it raise an error as before.
function Widget:SetMinMaxValues(a, b)
    if MOCK.barsTakeSecrets then
        if isSecret(a) then a = secrets[a] end
        if isSecret(b) then b = secrets[b] end
    end
    self._min, self._max = a, b
end
function Widget:GetMinMaxValues() return self._min, self._max end
function Widget:SetValue(v)
    if MOCK.barsTakeSecrets and isSecret(v) then v = secrets[v] end
    v = math.max(self._min, math.min(self._max, v))
    self._value = v
    self:Fire("OnValueChanged", v, true)
end
function Widget:GetValue() return self._value end
function Widget:GetVerticalScroll() return self._vscroll or 0 end
function Widget:SetVerticalScroll(v) self._vscroll = v end
function Widget:GetFontString() return self._fs end
function Widget:SetScrollChild(c) self._child = c end
function Widget:RegisterEvent(event)
    if event == "COMBAT_LOG_EVENT_UNFILTERED" and MOCK.iface >= 16000 and MOCK.iface < 20000 then
        error("Frame:RegisterEvent(): COMBAT_LOG_EVENT_UNFILTERED is restricted", 2)
    end
    MOCK.events[self] = MOCK.events[self] or {}
    MOCK.events[self][event] = true
end
-- Only for these units (the event's first argument), like the game.
function Widget:RegisterUnitEvent(event, ...)
    self:RegisterEvent(event)
    local units = {}
    for i = 1, select("#", ...) do units[select(i, ...)] = true end
    MOCK.events[self][event] = units
end
function Widget:UnregisterEvent(event)
    if MOCK.events[self] then MOCK.events[self][event] = nil end
end
function Widget:GetID() return self._id or 1 end
function Widget:SetAttribute(k, v) self._attr = self._attr or {}; self._attr[k] = v end
function Widget:GetAttribute(k) return self._attr and self._attr[k] end
function Widget:IsOwned(owner) return self._owner == owner end
function Widget:SetOwner(owner) self._owner = owner end
-- As in the client: a frame with no level of its own sits one above its parent.
function Widget:GetFrameLevel()
    if self._level then return self._level end
    local p = self._parent
    return (p and p.GetFrameLevel and p:GetFrameLevel() + 1) or 1
end
function Widget:SetFrameLevel(l) self._level = l end

-- Protected frames in combat. A secure button is protected; a frame a protected
-- frame anchors to becomes protected too, and so do the frames that one is
-- anchored to. It stays protected once it was (the stricter reading: whether
-- the client lets go when the anchor is cleared is not known). In combat the game
-- refuses showing, hiding, moving or sizing a protected frame, and attributes
-- on a secure one: nothing happens and ADDON_ACTION_BLOCKED fires (no Lua
-- error). Kept in MOCK.blocked, so run.py fails the scenario. w._protected:
-- "secure" or "anchor". Only protected frames carry the checking methods (their
-- own fields), so every other frame costs nothing extra (the work gates count
-- instructions).
local PROTECTED_CALLS = { "Show", "Hide", "SetPoint", "ClearAllPoints", "SetAllPoints", "SetSize", "SetWidth",
    "SetHeight", "SetParent", "SetAttribute" }
local Protect
local function ProtectAnchors(w, depth)
    if depth > 20 then return end
    if w._allPoints then Protect(w._allPoints ~= true and w._allPoints or w._parent, depth) end
    for _, p in ipairs(w._points) do
        local rel = p[2]
        if type(rel) == "string" then rel = _G[rel] end
        if type(rel) == "table" then Protect(rel, depth) end
    end
end
Protect = function(w, depth, why)
    if w == nil or w == UIParent or w == WorldFrame or w._protected then return end
    w._protected = why or "anchor"
    for _, m in ipairs(PROTECTED_CALLS) do
        if m ~= "SetAttribute" or w._protected == "secure" then
            w[m] = function(self, ...)
                if MOCK.lockdown then
                    MOCK.blocked[#MOCK.blocked + 1] = (self._name or "frame") .. ":" .. m .. " in combat"
                    return
                end
                Widget[m](self, ...)
                if m == "SetPoint" or m == "SetAllPoints" then ProtectAnchors(self, 0) end
            end
        end
    end
    ProtectAnchors(w, (depth or 0) + 1)
end

function CreateFrame(kind, name, parent, template)
    if template and MOCK.missingTemplates and MOCK.missingTemplates[template] then
        error("Couldn't find inherited node: " .. template, 2)
    end
    local w = NewWidget(kind, name, parent)
    w._template = template
    if template == "SecureActionButtonTemplate" then Protect(w, 0, "secure") end
    if template == "UIPanelButtonTemplate" then w._fs = NewWidget("FontString", nil, w) end
    if template and template:find("CheckButton") then w.Text = NewWidget("FontString", nil, w) end
    return w
end

-- Protected frames, as the game has them. A frame made from a secure template
-- is protected; a frame a protected frame is anchored to becomes protected too
-- (and so does the frame that one is anchored to, and so on), and stays so after
-- the anchor is cleared: the strictest reading of the game's rule ([VERIFY] in
-- game; TALOE keeps it the same way). In combat lockdown a protected frame's
-- position, size and visibility calls do nothing and raise ADDON_ACTION_BLOCKED
-- (no Lua error): kept in MOCK.blocked, so the scenario fails. UIParent is the
-- game's own and never counts.
local function Protect(w, kind)
    if not w or type(w) ~= "table" or w == UIParent or w._protected then return end
    w._protected = kind
    -- Protection follows the anchor chain upward.
    for _, p in ipairs(w._points or {}) do
        local rel = p[2]
        if type(rel) == "string" then rel = _G[rel] end
        if type(rel) == "table" then Protect(rel, "anchor") elseif w._parent then Protect(w._parent, "anchor") end
    end
end
MOCK.Protect = Protect
local plainCreate = CreateFrame
function CreateFrame(kind, name, parent, template)
    local w = plainCreate(kind, name, parent, template)
    if template and tostring(template):find("Secure") then w._protected = "explicit" end
    return w
end
function Widget:IsProtected() return self._protected ~= nil, self._protected == "explicit" end
local plainSetPoint = Widget.SetPoint
function Widget:SetPoint(point, rel, ...)
    if self._protected then
        local r = rel
        if type(r) == "string" then r = _G[r] end
        if type(r) ~= "table" then r = self._parent end
        Protect(r, "anchor")
    elseif type(rel) == "table" and rel._protected and false then
        -- (anchoring a plain frame to a protected one protects nothing)
    end
    -- A frame already protected (by an anchor) that anchors itself passes it on.
    return plainSetPoint(self, point, rel, ...)
end
function Widget:SetAllPoints(rel)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", rel or self._parent, "TOPLEFT", 0, 0)
    self:SetPoint("BOTTOMRIGHT", rel or self._parent, "BOTTOMRIGHT", 0, 0)
end
local GUARDED = { "SetPoint", "SetAllPoints", "ClearAllPoints", "SetSize", "SetWidth", "SetHeight", "Show", "Hide",
    "SetShown", "SetScale", "StartMoving", "StopMovingOrSizing" }
for _, fn in ipairs(GUARDED) do
    local plain = Widget[fn] or function() end
    Widget[fn] = function(self, ...)
        if MOCK.lockdown and self._protected and not MOCK.secureContext then
            local label = (self._name or self._kind or "Frame") .. ":" .. fn .. "()"
            MOCK.blocked[#MOCK.blocked + 1] = label
            MOCK.protectedBlocked = MOCK.protectedBlocked or {}
            MOCK.protectedBlocked[#MOCK.protectedBlocked + 1] = label
            return
        end
        return plain(self, ...)
    end
end
-- Edges without a layout engine: a frame's left and top follow its first
-- anchor's frame plus the offsets (the anchor points' names are ignored);
-- UIParent is 0 .. its size. Frames given _l / _t keep them.
local function Edge(self, key, depth)
    local own = self[key]
    if own then return own end
    if self == UIParent then return key == "_l" and 0 or UIParent._height end
    if (depth or 0) > 30 then return nil end
    local p = self._points and self._points[1]
    if not p then return nil end
    local rel, x, y = p[2], 0, 0
    if type(rel) == "string" then rel = _G[rel] end
    if type(rel) == "table" then x, y = tonumber(p[4]) or 0, tonumber(p[5]) or 0
    else rel, x, y = self._parent, tonumber(p[2]) or 0, tonumber(p[3]) or 0 end
    if not rel then return nil end
    local base = Edge(rel, key, (depth or 0) + 1)
    if not base then return nil end
    return base + (key == "_l" and x or y)
end
function Widget:GetLeft() return Edge(self, "_l") end
function Widget:GetTop() return Edge(self, "_t") end
function Widget:GetBottom()
    if self._b then return self._b end
    local t, h = self:GetTop(), self:GetHeight()
    return t and h and t - h or nil
end
function Widget:GetRight()
    if self._r then return self._r end
    local l, w = self:GetLeft(), self:GetWidth()
    return l and w and l + w or nil
end
-- State drivers: "[combat] hide; show" on "visibility", run when combat starts
-- and ends (MOCK.EnterCombat / LeaveCombat), inside the game's own code.
MOCK.stateDrivers = {}
function RegisterStateDriver(frame, state, values)
    if MOCK.lockdown then MOCK.blocked[#MOCK.blocked + 1] = "RegisterStateDriver" return end
    MOCK.stateDrivers[frame] = { state = state, values = values }
end
function UnregisterStateDriver(frame, state) MOCK.stateDrivers[frame] = nil end
local function RunStateDrivers()
    MOCK.secureContext = true
    for f, d in pairs(MOCK.stateDrivers) do
        if d.state == "visibility" then
            local inCombat = MOCK.lockdown
            local hide = inCombat and tostring(d.values):find("%[combat%]%s*hide")
            if hide then f:Hide() else f:Show() end
        end
    end
    MOCK.secureContext = false
end
MOCK.RunStateDrivers = RunStateDrivers
-- Combat as the game runs it: PLAYER_REGEN_DISABLED before lockdown, the
-- state drivers once it starts; at the end lockdown goes first, then
-- PLAYER_REGEN_ENABLED.
function MOCK.EnterCombat()
    MOCK.FireEvent("PLAYER_REGEN_DISABLED")
    MOCK.lockdown = true
    RunStateDrivers()
end
function MOCK.LeaveCombat()
    MOCK.lockdown = false
    RunStateDrivers()
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
end

UIParent = NewWidget("Frame", "UIParent")
UIParent._width, UIParent._height = 1920, 1080
WorldFrame = NewWidget("Frame", "WorldFrame")
TargetFrame = NewWidget("Frame", "TargetFrame", UIParent)
GameTooltip = NewWidget("GameTooltip", "GameTooltip", UIParent)
-- Its lines as the game keeps them: GameTooltipTextLeftN / TextRightN.
GameTooltip._lines = 0
local function TipLine(tip, n)
    local name = tip:GetName()
    local left, right = _G[name .. "TextLeft" .. n], _G[name .. "TextRight" .. n]
    if not left then
        left, right = NewWidget("FontString", name .. "TextLeft" .. n, tip), NewWidget("FontString", name .. "TextRight" .. n, tip)
        _G[name .. "TextLeft" .. n], _G[name .. "TextRight" .. n] = left, right
    end
    return left, right
end
function GameTooltip:ClearLines()
    for i = 1, self._lines do
        local l, r = TipLine(self, i)
        l._text, r._text, l._secretText, r._secretText = "", "", nil, nil
    end
    self._lines = 0
end
function GameTooltip:SetOwner(owner, anchor) self._owner, self._anchor = owner, anchor self:ClearLines() end
function GameTooltip:NumLines() return self._lines end
-- The wrap flag of each line is kept on its left string (_tipWrap).
function GameTooltip:SetText(t, r, g, b, a, wrap)
    self:ClearLines()
    self._lines = 1
    self._text = t
    local l = TipLine(self, 1)
    l:SetText(t)
    l._tipWrap = wrap and true or false
end
function GameTooltip:AddLine(t, r, g, b, wrap)
    self._lines = self._lines + 1
    local l = TipLine(self, self._lines)
    l:SetText(t)
    l._tipWrap = wrap and true or false
end
function GameTooltip:AddDoubleLine(a, b)
    self._lines = self._lines + 1
    local l, r = TipLine(self, self._lines)
    l:SetText(a)
    r:SetText(b)
end
-- An item on GameTooltip runs the game's item post-call (OnTooltipSetItem) only when a scenario turns
-- MOCK.itemTooltips on: the allocation and frame gates hover rows with the addon's tooltip sections.
function GameTooltip:SetHyperlink(link)
    if not MOCK.itemTooltips then return end
    self._itemLink = link
    self:Fire("OnTooltipSetItem")
end
function GameTooltip:GetItem()
    local link = self._itemLink
    return link and link:match("%[(.-)%]"), link
end
SettingsPanel = NewWidget("Frame", "SettingsPanel", UIParent)
SettingsPanel._shown = false
MOCK.missingFiles = {}
-- Font objects (CreateFont): a named Font widget with SetFont / GetFont.
function CreateFont(name)
    local f = NewWidget("Font", name)
    f.SetFont = function(self, file, size, flags) self._file, self._fontSize, self._flags = file, size, flags return true end
    f.GetFont = function(self) return self._file or "Fonts\\ARIALN.TTF", self._fontSize or 12, self._flags or "" end
    return f
end
-- The client's own font objects with the files and sizes the game gives them: the
-- GameFont family is Friz Quadrata, chat and numbers are Arial Narrow.
for font, spec in pairs({ GameFontNormal = { "FRIZQT__.TTF", 12 }, GameFontNormalLarge = { "FRIZQT__.TTF", 16 },
    GameFontNormalHuge = { "FRIZQT__.TTF", 20 }, GameFontHighlight = { "FRIZQT__.TTF", 12 },
    GameFontHighlightSmall = { "FRIZQT__.TTF", 10 }, GameFontDisable = { "FRIZQT__.TTF", 12 },
    GameFontDisableSmall = { "FRIZQT__.TTF", 10 }, ChatFontNormal = { "ARIALN.TTF", 14 },
    NumberFontNormal = { "ARIALN.TTF", 14, "OUTLINE" } }) do
    local f = NewWidget("Font", font)
    f._file, f._fontSize, f._flags = "Fonts\\" .. spec[1], spec[2], spec[3] or ""
    f.GetFont = function(self) return self._file, self._fontSize, self._flags end
    f.SetFont = function(self, file, size, flags) self._file, self._fontSize, self._flags = file, size, flags return true end
    _G[font] = f
end
-- A creature's portrait by display id (both clients): the texture keeps the id it was given.
function SetPortraitTextureFromCreatureDisplayID(tex, displayId) tex._portraitDisplay = displayId end
STANDARD_TEXT_FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"

---------------------------------------------------------------------------
-- Globals
---------------------------------------------------------------------------
function GetBuildInfo() return "1.0.0", "99999", "Jan 1 2026", MOCK.iface end
function GetTime() return MOCK.time end
function CombatLogGetCurrentEventInfo() return unpack(MOCK.cleu or {}) end
MOCK.lockdown = false
function InCombatLockdown() return MOCK.lockdown end
function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    MOCK.prints[#MOCK.prints + 1] = table.concat(parts, " ")
end
function strsplit(sep, str)
    local out = {}
    for piece in (str .. sep):gmatch("(.-)" .. sep:gsub("%-", "%%-")) do out[#out + 1] = piece end
    return unpack(out)
end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
date = os.date
MOCK.now = os.time()
-- TALOD_MOCK_CLOCK=HH:MM runs every scenario at that local time of today
-- (checks for day-boundary flakes: 00:05, 23:55). os.time() follows it.
do
    local forced = os.getenv and os.getenv("TALOD_MOCK_CLOCK")
    local h, m = type(forced) == "string" and forced:match("^(%d+):(%d+)$")
    if h then
        local d = os.date("*t")
        MOCK.now = os.time({ year = d.year, month = d.month, day = d.day, hour = tonumber(h), min = tonumber(m), sec = 0 })
        local realTime, start, base = os.time, os.time(), MOCK.now
        os.time = function(t) if t then return realTime(t) end return base + (realTime() - start) end
        local realDate = os.date
        date = function(fmt, t) return realDate(fmt, t or time()) end
        os.date = function(fmt, t) return realDate(fmt, t or os.time()) end
    end
end
time = function(t)
    if t then return os.time(t) end
    if MOCK.wallFollow then return math.floor(MOCK.now + MOCK.wallFollow + (MOCK.time - MOCK.wallBase)) end
    return MOCK.now
end
-- time() moves with GetTime() from now on, `phase` seconds into its whole second
-- (0 <= phase < 1). MOCK.now still shifts it (a clock set back or forward).
function MOCK.FollowClock(phase) MOCK.wallFollow, MOCK.wallBase = phase or 0, MOCK.time end
-- A fixed date and time for every clock the addon reads (time(), date(), os.time(),
-- os.date()): figures that depend on where "now" falls (day and hour buckets of data placed
-- relative to it) are then the same on any day, at any hour.
function MOCK.PinClock(stamp)
    MOCK.realTime = MOCK.realTime or os.time
    MOCK.realDate = MOCK.realDate or os.date
    local realTime, realDate = MOCK.realTime, MOCK.realDate
    MOCK.now = stamp
    os.time = function(t) if t then return realTime(t) end return MOCK.now end
    date = function(fmt, t) return realDate(fmt, t or time()) end
    os.date = function(fmt, t) return realDate(fmt, t or os.time()) end
end
MOCK.class = "WARRIOR"
function UnitClass(unit) return MOCK.class, MOCK.class end
MOCK.stealthed = false
function IsStealthed() return MOCK.stealthed end
function IsMounted() return false end
MOCK.shift = false
function IsShiftKeyDown() return MOCK.shift end
MOCK.playerPos = nil   -- { x, y } world yards; nil = UnitPosition unavailable
function UnitPosition(unit)
    if unit ~= "player" or not MOCK.playerPos then return nil end
    return MOCK.playerPos.y, MOCK.playerPos.x, 0, 0
end
function GetUnitSpeed(unit) local u = MOCK.units[unit]; return u and u.speed or 0 end
-- Moves the player and updates distances: the target from MOCK.mobPos, and
-- any unit with its own .pos.
function MOCK.MovePlayer(x, y)
    MOCK.playerPos = { x = x, y = y }
    local t = MOCK.units.target
    if t and MOCK.mobPos then
        local dx, dy = x - MOCK.mobPos.x, y - MOCK.mobPos.y
        t.distance = math.sqrt(dx * dx + dy * dy)
    end
    for _, u in pairs(MOCK.units) do
        if u.pos then
            local dx, dy = x - u.pos.x, y - u.pos.y
            u.distance = math.sqrt(dx * dx + dy * dy)
        end
    end
end
MOCK.facing = 0
function GetPlayerFacing() return MOCK.facing end
MOCK.talents = nil  -- { { name=, rank= }, ... } in one tab
function GetNumTalentTabs() return MOCK.talents and 1 or 0 end
function GetNumTalents() return MOCK.talents and #MOCK.talents or 0 end
function GetTalentInfo(tab, i) local t = MOCK.talents[i]; return t.name, nil, 1, 1, t.rank, 3 end
function GetSpellInfo(id) if id == 13958 then return "Master of Deception" end end
SlashCmdList = {}
StaticPopupDialogs = {}
function StaticPopup_Show(which, text1, text2, data)
    MOCK.popup, MOCK.popupText, MOCK.popupText2, MOCK.popupData = which, text1, text2, data
    -- The text as the game formats it (nil when the format would fail there).
    local dialog = StaticPopupDialogs[which]
    local ok, shown = pcall(string.format, dialog and dialog.text or "", text1, text2)
    MOCK.popupShown = ok and shown or nil
end
function MOCK.AcceptPopup()
    local dialog = StaticPopupDialogs[MOCK.popup]
    -- No OnAccept (a Close-only box like the copy box): the button just closes it.
    if dialog.OnAccept then dialog.OnAccept(nil, MOCK.popupData) end
    MOCK.popup, MOCK.popupData = nil, nil
end
UISpecialFrames = {}
SOUNDKIT = { RAID_WARNING = 8959, ALARM_CLOCK_WARNING_3 = 12889, READY_CHECK = 8960 }
function PlaySound(kit) MOCK.sounds[#MOCK.sounds + 1] = kit end
YES, NO = "Yes", "No"
function GetZoneText() return "Elwynn Forest" end
function GetSubZoneText() return MOCK.subzone or "" end
function GetRealmName() return "Mockrealm" end

C_Timer = { After = function(_, fn) MOCK.timers = MOCK.timers or {}; MOCK.timers[#MOCK.timers + 1] = fn end }
function MOCK.RunTimers()
    local timers = MOCK.timers or {}
    MOCK.timers = {}
    for _, fn in ipairs(timers) do fn() end
end

MOCK.cvars = { nameplateMaxDistance = "20", cameraFov = "90" }
MOCK.zoom = 10
function GetCameraZoom() return MOCK.zoom end
MOCK.mouseDown = false
function IsMouseButtonDown() return MOCK.mouseDown end
MOCK.cursorX, MOCK.cursorY, MOCK.cursorDy = 0, 0, 0
function GetCursorPosition() return MOCK.cursorX, MOCK.cursorY end
function GetCursorDelta() local dy = MOCK.cursorDy; MOCK.cursorDy = 0; return 0, dy end
-- MOCK.focus: the frame under the cursor (nil = the open world).
function GetMouseFoci() return { MOCK.focus or WorldFrame } end
C_CVar = {
    GetCVar = function(name) return MOCK.cvars[name] end,
    SetCVar = function(name, value) MOCK.cvars[name] = value; return true end,
    GetCVarDefault = function(name) return MOCK.cvarDefaults[name] end,
}
MOCK.cvarDefaults = { Sound_EnableSFX = "1", Sound_SFXVolume = "1.0", Sound_MusicVolume = "0.4",
    Sound_AmbienceVolume = "0.6", Sound_EnableSoundWhenGameIsInBG = "0", Sound_EnableAllSound = "1" }
-- Map positions: the player's from MOCK.mapX/mapY on MOCK.mapID; a unit's from
-- its mapX/mapY fields (group members). nil x means "no position".
MOCK.mapID, MOCK.mapX, MOCK.mapY = 1429, 0.42, 0.65
MOCK.mapNames = { [1429] = "Elwynn Forest", [1453] = "Stormwind City" }
C_Map = {
    GetBestMapForUnit = function(unit)
        if unit == "player" then return MOCK.mapID end
        local u = MOCK.units[unit]
        return u and u.exists and (u.mapID or MOCK.mapID) or nil
    end,
    GetPlayerMapPosition = function(mapID, unit)
        local x, y
        if unit == "player" then x, y = MOCK.mapX, MOCK.mapY
        else local u = MOCK.units[unit]; if u then x, y = u.mapX, u.mapY end end
        if not x then return nil end
        return { GetXY = function() return x, y end }
    end,
    -- A map the mock has no name for answers without one (the addon's own data names it), never a made-up "Map <id>".
    GetMapInfo = function(mapID) return { mapID = mapID, name = MOCK.mapNames[mapID] } end,
}
-- Gear: MOCK.items[id] = { equipLoc, stats = { ITEM_MOD_STAMINA_SHORT = 3, ... } },
-- MOCK.equipped[slot] = link, MOCK.bags[bag][slot] = link. Your stats are a
-- base plus what the equipped items give, plus MOCK.buffStamina.
MOCK.items, MOCK.equipped, MOCK.bags, MOCK.money = {}, {}, { [0] = {} }, 10000
-- The bank as the client names it: the bank's own slots (-1) and bank bags 5-10.
BANK_CONTAINER, NUM_BAG_SLOTS, NUM_BANKBAGSLOTS = -1, 4, 6
MOCK.buffStamina = 0
function MOCK.ItemLink(id, name) return "|cff1eff00|Hitem:" .. id .. "::::::::20:::::|h[" .. name .. "]|h|r" end
function GetInventoryItemLink(unit, slot) if unit == "player" then return MOCK.equipped[slot] end end
local function gearSum(key)
    local total = 0
    for _, link in pairs(MOCK.equipped) do
        local it = MOCK.items[tonumber(link:match("item:(%d+)"))]
        total = total + (it and it.stats and it.stats[key] or 0)
    end
    return total
end
local STAT_KEYS = { "ITEM_MOD_STRENGTH_SHORT", "ITEM_MOD_AGILITY_SHORT", "ITEM_MOD_STAMINA_SHORT", "ITEM_MOD_INTELLECT_SHORT", "ITEM_MOD_SPIRIT_SHORT" }
-- MOCK.statsHidden: your stats are secret (WoW Forever in combat).
MOCK.levelStamina = 0
function UnitStat(unit, i)
    local base = 20 + i
    local v = base + gearSum(STAT_KEYS[i]) + (i == 3 and (MOCK.buffStamina + MOCK.levelStamina) or 0)
    if MOCK.statsHidden then return MOCK.Secret(base), MOCK.Secret(v), MOCK.Secret(0), MOCK.Secret(0) end
    return base, v, v - base, 0
end
function UnitArmor(unit)
    local v = 40 + gearSum("RESISTANCE0_NAME")
    if MOCK.statsHidden then return MOCK.Secret(40), MOCK.Secret(v), MOCK.Secret(v), 0, 0 end
    return 40, v, v, 0, 0
end
function UnitAttackPower() return 60, 0, 0 end
function GetCritChance() return 5.25 end
-- Hit, spell power, spell crit and spell hit getters of the Classic client (0 unless a scenario sets them).
function GetHitModifier() return 0 end
function GetSpellHitModifier() return 0 end
function GetSpellBonusDamage() return 0 end
function GetSpellCritChance() return 0 end
-- A spell's unmodified (base) cooldown and global cooldown in ms, as the client's
-- GetSpellBaseCooldown: MOCK.spellCooldowns[id] = ms; nothing for other spells.
function GetSpellBaseCooldown(id)
    local cd = MOCK.spellCooldowns and MOCK.spellCooldowns[id]
    if cd then return cd, 1500 end
end
function GetMoney() return MOCK.money end
function GetTitleText() return MOCK.questTitle end
C_Container = {
    GetContainerNumSlots = function(bag) return MOCK.bags[bag] and 16 or 0 end,
    GetContainerItemLink = function(bag, slot) return MOCK.bags[bag] and MOCK.bags[bag][slot] end,
    -- Stack sizes: MOCK.bagCounts["bag:slot"], default 1.
    GetContainerItemInfo = function(bag, slot)
        if not (MOCK.bags[bag] and MOCK.bags[bag][slot]) then return nil end
        return { stackCount = MOCK.bagCounts[bag .. ":" .. slot] or 1 }
    end,
    -- A click on a bag item; MOCK.usedItems records (bag, slot).
    UseContainerItem = function(bag, slot) MOCK.usedItems[#MOCK.usedItems + 1] = { bag, slot } end,
}
MOCK.usedItems = {}
MOCK.bagCounts = {}

-- Skills tab lines: { name, isHeader, isExpanded, rank, temp, mod, max }.
MOCK.skillLines = {}
function GetNumSkillLines() return #MOCK.skillLines end
function GetSkillLineInfo(i) local l = MOCK.skillLines[i]; if l then return unpack(l, 1, 7) end end

-- hooksecurefunc(name, fn) / (table, name, fn): runs fn after the original.
function hooksecurefunc(a, b, c)
    local tbl, name, fn = _G, a, b
    if type(a) == "table" then tbl, name, fn = a, b, c end
    local orig = tbl[name]
    tbl[name] = function(...)
        local r = { orig(...) }
        fn(...)
        return unpack(r)
    end
end
-- Auction house (classic API): posting reads the item in the sell slot.
MOCK.sellItem = { "Copper Bar", 1 }
function GetAuctionSellItemInfo() return MOCK.sellItem[1], 133217, MOCK.sellItem[2], 1, true, 10, 10, MOCK.sellItem[2], MOCK.sellItem[2], 2840 end
function PostAuction() end
function PlaceAuctionBid() end
function GetAuctionItemInfo() return "Linen Cloth", 132889, 5, 1, true, 5, nil, 100, 10, 500 end
MOCK.inbox = {}
-- canReply (12th): the house's letters can't be answered. m.canReply = "unknown" answers nil.
function GetInboxHeaderInfo(i)
    local m = MOCK.inbox[i]
    if not m then return end
    local canReply = m.canReply
    if canReply == nil then canReply = m.sender ~= "Auction House" elseif canReply == "unknown" then canReply = nil end
    return nil, nil, m.sender, m.subject, m.money or 0, m.cod or 0, 30, 0, false, false, false, canReply, false
end
function GetInboxInvoiceInfo(i) local m = MOCK.inbox[i]; if m and m.invoice then return m.invoice, m.item, m.player end end
-- The server answers a take later: the letter still shows its money when the
-- hooks run. MOCK.mailLater = true holds the money until MOCK.AnswerMail().
MOCK.mailAnswers = {}
function TakeInboxMoney(i)
    local m = MOCK.inbox[i]
    if not m then return end
    local money = m.money or 0
    if MOCK.mailLater then MOCK.mailAnswers[#MOCK.mailAnswers + 1] = money else MOCK.money = MOCK.money + money end
end
function MOCK.AnswerMail()
    for _, money in ipairs(MOCK.mailAnswers) do MOCK.money = MOCK.money + money end
    MOCK.mailAnswers = {}
end
function TakeInboxItem() end
-- Letters' items: MOCK.inbox[i].items = { { itemID, name, count } }.
function GetInboxNumItems() return #MOCK.inbox, #MOCK.inbox end
function GetInboxItem(i, j)
    local it = MOCK.inbox[i] and MOCK.inbox[i].items and MOCK.inbox[i].items[j]
    if it then return it[2], it[1], 134400, it[3] or 1, 1, true end
end
function GetInboxItemLink(i, j)
    local it = MOCK.inbox[i] and MOCK.inbox[i].items and MOCK.inbox[i].items[j]
    if it then return MOCK.ItemLink(it[1], it[2]) end
end
ATTACHMENTS_MAX_RECEIVE = 16
ERR_AUCTION_WON_S = "You won an auction for %s"
-- The auction row's link (classic list): MOCK.auctionLink.
MOCK.auctionLink = nil
function GetAuctionItemLink() return MOCK.auctionLink end
function AutoLootMailItem() end
function SendMail() end

C_EventUtils = { IsEventValid = function(event) return true end }

MOCK.settingsCategories = {}
Settings = {
    RegisterCanvasLayoutCategory = function(frame, name)
        local cat = { frame = frame, name = name, GetID = function() return 42 end }
        return cat
    end,
    RegisterAddOnCategory = function(cat) MOCK.settingsCategories[#MOCK.settingsCategories + 1] = cat end,
    OpenToCategory = function(id)
        SettingsPanel:Show()
        for _, cat in ipairs(MOCK.settingsCategories) do
            if cat:GetID() == id then cat.frame:SetParent(SettingsPanel); cat.frame:Show() end
        end
    end,
}

---------------------------------------------------------------------------
-- Items and range
---------------------------------------------------------------------------
local ITEM_RANGE = { [8149] = 5, [9606] = 10, [4559] = 15, [1191] = 20, [13289] = 25, [835] = 30, [18904] = 35, [4945] = 40 }
-- WoW Forever in combat: the item and interact range checks are refused. The
-- call does nothing (no error, so pcall says ok) and fires
-- ADDON_ACTION_BLOCKED inside it; kept in MOCK.blocked, so the scenario fails.
-- MOCK.rangeCalls counts every call (on Classic Era too).
MOCK.rangeCalls = { item = 0, interact = 0 }
local function RangeRefused(name)
    local forever = (MOCK.iface or 0) >= 16000 and (MOCK.iface or 0) < 20000
    if not (MOCK.lockdown and forever) then return false end
    MOCK.blocked[#MOCK.blocked + 1] = name
    MOCK.FireEvent("ADDON_ACTION_BLOCKED", "TALOD", "UNKNOWN()")
    return true
end
local function inRange(itemID, unit)
    MOCK.rangeCalls.item = MOCK.rangeCalls.item + 1
    if RangeRefused("C_Item.IsItemInRange") then return end
    local u = MOCK.units[unit]
    if not u or not u.exists or ITEM_RANGE[itemID] == nil then return nil end
    if MOCK.rangeRestricted then return nil end
    local result = u.distance <= ITEM_RANGE[itemID]
    if MOCK.secretRange then return MOCK.Secret(result) end
    return result
end
C_Item = {
    IsItemInRange = inRange,
    GetItemInfoInstant = function(id)
        if type(id) == "string" then
            local n = tonumber(id:match("item:(%d+)"))
            local it = n and MOCK.items[n]
            if not it then return nil end
            return n, "Armor", "Mail", it.equipLoc or "", it.icon or (134000 + n), it.classID, it.subclassID
        end
        if ITEM_RANGE[id] then return id end
        local it = MOCK.items[id]
        if it then return id, "Armor", "Mail", it.equipLoc or "", it.icon or (134000 + id), it.classID, it.subclassID end
    end,
    GetItemStats = function(link)
        local n = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        local it = n and MOCK.items[n]
        if not it or it.uncached then return nil end
        local out = {}
        for k, v in pairs(it.stats or {}) do out[k] = v end
        -- A link's random bonus (its 7th field, "... of the Bear"): MOCK.suffixStats[suffix] is added
        -- only while MOCK.suffixCounted (a client that counts it); else the plain item's stats.
        if MOCK.suffixCounted and type(link) == "string" then
            local sfx = tonumber(link:match("item:%-?%d+:[^:|]*:[^:|]*:[^:|]*:[^:|]*:[^:|]*:(%-?%d+)") or "")
            for k, v in pairs(sfx and MOCK.suffixStats and MOCK.suffixStats[sfx] or {}) do out[k] = (out[k] or 0) + v end
        end
        return out
    end,
    GetItemNameByID = function(id) return "Item " .. id end,
    RequestLoadItemDataByID = function() end,
    -- As Forever's client answers: an item it has loaded (a MOCK.items entry, not .uncached) is
    -- cached; any other is not (the generated rows serve it).
    IsItemDataCachedByID = function(id)
        local it = MOCK.items[tonumber(id) or 0]
        return it ~= nil and not it.uncached
    end,
    -- The item's Use or Equip spell: name, spell id (MOCK.items[id].spell = { name, id }); nil when it
    -- has none or the client lacks it.
    GetItemSpell = function(item)
        local n = type(item) == "string" and tonumber(item:match("item:(%d+)")) or tonumber(item)
        local it = n and MOCK.items[n]
        if not it or it.uncached or type(it.spell) ~= "table" then return nil end
        return it.spell[1], it.spell[2]
    end,
}
IsItemInRange = inRange
function CheckInteractDistance(unit, index)
    MOCK.rangeCalls.interact = MOCK.rangeCalls.interact + 1
    if RangeRefused("CheckInteractDistance") then return end
    local u = MOCK.units[unit]
    if not u or not u.exists then return nil end
    if MOCK.rangeRestricted then return nil end
    local result = u.distance <= (index == 3 and 8 or 28)
    if MOCK.secretRange then return MOCK.Secret(result) end
    return result
end

---------------------------------------------------------------------------
-- Units
---------------------------------------------------------------------------
local function unitField(unit, field)
    local u = MOCK.units[unit]
    if not u then return nil end
    local v = u[field]
    if MOCK.secretMode and u.secret and u.secret[field] then return MOCK.Secret(v) end
    return v
end

function UnitExists(unit)
    local u = MOCK.units[unit]
    if u then return u.exists or false end
    -- "<unit>target": the mob's target, which the mock only knows as the player.
    if unit:sub(-6) == "target" and unit ~= "target" then
        local base = MOCK.units[unit:sub(1, -7)]
        return base ~= nil and base.targetsPlayer == true
    end
    return false
end
function UnitGUID(unit) return unitField(unit, "guid") end
function UnitName(unit) return unitField(unit, "name") end
function UnitLevel(unit) return unitField(unit, "level") end
function UnitClassification(unit) return unitField(unit, "classification") or "normal" end
function UnitCreatureType(unit) return unitField(unit, "creatureType") or "Humanoid" end
function UnitIsDeadOrGhost(unit) return unitField(unit, "dead") or false end
function UnitCanAttack(_, unit) return unitField(unit, "canAttack") end
function UnitReaction(unit) return unitField(unit, "reaction") end
function UnitIsEnemy(_, unit) return unitField(unit, "enemy") end
function UnitIsTrivial(unit) return unitField(unit, "trivial") or false end
function UnitAffectingCombat(unit) local u = MOCK.units[unit]; return u and u.combat or false end
function UnitIsUnit(a, b)
    local ua, ub = MOCK.units[a], MOCK.units[b]
    if a == b then return ua ~= nil and ua.exists end
    if b == "player" and ua and ua.isSelf then return true end
    if a:sub(-6) == "target" and a ~= "target" then
        local base = MOCK.units[a:sub(1, -7)]
        if base and base.targetsPlayer and b == "player" then return true end
        return false
    end
    return ua ~= nil and ub ~= nil and ua.exists and ub.exists and ua.guid == ub.guid
end
function UnitDetailedThreatSituation(_, unit)
    local u = MOCK.units[unit]
    if u and u.threat then return true, 3, 100, 100, 1000 end
    return nil
end

-- Auras: unit.buffs for "HELPFUL", unit.debuffs otherwise. { spellId, name,
-- icon, count, duration, expires, dispel, secret (fields secret), opaque
-- (the whole aura secret) }.
MOCK.NO_AURAS = {}
C_UnitAuras = {
    -- points: the aura's values when the entry has them ({ 290 }); secret in secret mode.
    -- No aura: nothing allocated (the client's call makes no Lua garbage for a nil answer; a fresh
    -- empty table here counted 64 B in the allocation gates' steps that build a setup).
    GetPlayerAuraBySpellID = function(id)
        local p = MOCK.units.player
        for _, aura in ipairs(p and p.buffs or MOCK.NO_AURAS) do
            if aura.spellId == id then
                local pts = aura.points
                if MOCK.secretMode and aura.secret and pts then pts = { MOCK.Secret(pts[1]) } end
                return { spellId = aura.spellId, name = aura.name or "Aura", points = pts }
            end
        end
        return nil
    end,
    GetAuraDataByIndex = function(unit, index, filter)
        local u = MOCK.units[unit]
        local list = u and ((filter and filter:find("HELPFUL")) and u.buffs or u.debuffs)
        local aura = list and list[index]
        if not aura then return nil end
        if MOCK.secretMode and aura.opaque then return MOCK.Secret({}) end
        if MOCK.secretMode and aura.secret then
            return { spellId = MOCK.Secret(aura.spellId), name = MOCK.Secret("x"), icon = MOCK.Secret(aura.icon or 136000),
                applications = MOCK.Secret(0), duration = MOCK.Secret(0), expirationTime = MOCK.Secret(0) }
        end
        return { spellId = aura.spellId, name = aura.name or "Aura", icon = aura.icon or 136000,
            applications = aura.count or 0, duration = aura.duration or 0, expirationTime = aura.expires or 0,
            dispelName = aura.dispel }
    end,
}

MOCK.plates = {}
C_NamePlate = {
    GetNamePlateForUnit = function(unit)
        local u = MOCK.units[unit]
        if not u or not u.exists or not u.plate then return nil end
        MOCK.plates[unit] = MOCK.plates[unit] or NewWidget("Frame", nil, WorldFrame)
        MOCK.plates[unit]._isPlate = true
        MOCK.plates[unit].UnitFrame = rawget(MOCK.plates[unit], "UnitFrame") or NewWidget("Button", nil, MOCK.plates[unit])
        return MOCK.plates[unit]
    end,
}

---------------------------------------------------------------------------
-- Helpers for tests
---------------------------------------------------------------------------
-- Events, OnUpdate and timers run outside any key press or click: a
-- protected call made there is blocked (see Protected).
local function NoInput(fn, ...)
    local was = MOCK.hardware
    MOCK.hardware = false
    local ok, err = pcall(fn, ...)
    MOCK.hardware = was
    if not ok then error(err, 0) end
end

-- Key bindings: [action] = { keys }.
MOCK.keyFrames, MOCK.keysEaten = {}, 0
MOCK.bindings = { MOVEFORWARD = { "W", "UP" }, MOVEBACKWARD = { "S" }, STRAFELEFT = { "A" }, STRAFERIGHT = { "D" },
    JUMP = { "SPACE" } }
function GetBindingKey(action) return unpack(MOCK.bindings[action] or {}) end
function GetBindingAction(key)
    for action, keys in pairs(MOCK.bindings) do
        for _, k in ipairs(keys) do if k == key then return action end end
    end
    return ""
end
local function Unbind(key)
    for action, keys in pairs(MOCK.bindings) do
        for i = #keys, 1, -1 do if keys[i] == key then table.remove(keys, i) end end
    end
end
function SetBinding(key, action)
    if MOCK.lockdown then error("SetBinding: blocked in combat", 2) end
    Unbind(key)
    if action then MOCK.bindings[action] = MOCK.bindings[action] or {}; table.insert(MOCK.bindings[action], key) end
    return true
end
function SetBindingClick(key, button, mouse)
    return SetBinding(key, "CLICK " .. button .. ":" .. (mouse or "LeftButton"))
end
MOCK.savedBindings = 0
function SaveBindings() MOCK.savedBindings = MOCK.savedBindings + 1 end
function GetCurrentBindingSet() return 1 end
-- A key press: frames with keys on see it inside the press (protected calls
-- count as the press's).
function MOCK.KeyDown(key)
    local was = MOCK.hardware
    MOCK.hardware = true
    local ok, err = pcall(function()
        for frame in pairs(MOCK.keyFrames) do
            if frame:IsShown() ~= false then
                if not frame._propagate then MOCK.keysEaten = MOCK.keysEaten + 1 end
                frame:Fire("OnKeyDown", key)
            end
        end
    end)
    MOCK.hardware = was
    if not ok then error(err, 0) end
end

-- A mouse press: GLOBAL_MOUSE_DOWN arrives inside it, so protected calls made
-- from its handlers count as the click's (the game's behavior is [VERIFY]).
function MOCK.MouseDown(button)
    local was = MOCK.hardware
    MOCK.hardware = true
    local ok, err = pcall(function()
        for frame, events in pairs(MOCK.events) do
            if events.GLOBAL_MOUSE_DOWN then frame:Fire("OnEvent", "GLOBAL_MOUSE_DOWN", button or "LeftButton") end
        end
    end)
    MOCK.hardware = was
    if not ok then error(err, 0) end
end

function MOCK.FireEvent(event, ...)
    NoInput(function(...)
        for frame, events in pairs(MOCK.events) do
            local want = events[event]
            if want == true or (type(want) == "table" and want[(...)]) then frame:Fire("OnEvent", event, ...) end
        end
    end, ...)
end

function MOCK.Visible(f)
    local n = 0
    while f do
        if f._shown == false then return false end
        f = f._parent
        n = n + 1
        if n > 64 then break end
    end
    return true
end

MOCK.lateEvents = {}
function MOCK.Tick(seconds)
    seconds = seconds or 0.2
    -- Events held for the next frame (one frame, 16 ms, after the call).
    if #MOCK.lateEvents > 0 then
        local held = MOCK.lateEvents
        MOCK.lateEvents = {}
        MOCK.time = MOCK.time + 0.016
        seconds = math.max(0, seconds - 0.016)
        for _, e in ipairs(held) do MOCK.FireEvent(e[1], e[2], e[3]) end
    end
    MOCK.time = MOCK.time + seconds
    if MOCK.staleRects then MOCK.SnapRects() end
    NoInput(function()
        local list = MOCK.updList
        MOCK.updPos = 1
        while MOCK.updPos <= #list do
            local frame = list[MOCK.updPos]
            -- A frame a scenario dropped from MOCK.frames (an earlier copy of the addon) gets no
            -- OnUpdate, as with the frame list the older mock walked. Skipped, never removed: a
            -- scenario may swap MOCK.frames out for one tick and put it back.
            local dropped = frame._idx and MOCK.frames[frame._idx] ~= frame
            local fn = frame._scripts.OnUpdate
            -- As in the game: only a visible frame (shown, and its parents) gets OnUpdate.
            if fn and not dropped and MOCK.Visible(frame) then fn(frame, seconds or 0.2) end
            MOCK.updPos = MOCK.updPos + 1
        end
        MOCK.updPos = nil
        -- Timers stand for the next frame: with staleRects, the layout is laid out by then.
        if MOCK.staleRects then MOCK.SnapRects() end
        MOCK.RunTimers()
    end)
end

function MOCK.Hostile(fields)
    local u = { exists = true, guid = "Creature-0-4372-0-1-6-0000ABCDEF", name = "Kobold Vermin", level = 5,
        canAttack = true, reaction = 2, enemy = true, distance = 22, plate = true, classification = "normal" }
    for k, v in pairs(fields or {}) do u[k] = v end
    return u
end

function MOCK.LoadAddon(dir, files, addonName)
    local ns = {}
    for _, file in ipairs(files) do
        -- MOCK.sourceEdits[file](text) -> text: a mutation run loads a changed copy (tests only).
        -- Chunk names as the game gives them ("@<addon>/<file>"), never the folder the tests run
        -- from: an error message carries its chunk name, and a caught error's string would make the
        -- exact allocation figures follow the length of the checkout's path.
        local chunk, err
        local editFn = MOCK.sourceEdits and MOCK.sourceEdits[file]
        local fh = assert(io.open(dir .. "/" .. file, "rb"))
        local text = fh:read("*a")
        fh:close()
        if editFn then text = editFn(text) end
        chunk, err = loadstring(text, "@" .. tostring(addonName or "addon") .. "/" .. file)
        if not chunk then error("load " .. file .. ": " .. tostring(err)) end
        chunk(addonName, ns)
    end
    MOCK.ns = ns
    return ns
end

---------------------------------------------------------------------------
-- TALOD additions: players, PvP flags, zones, groups, addon messages
---------------------------------------------------------------------------
-- Player units: MOCK.Enemy{...} / MOCK.Friend{...}. Fields: name, realm,
-- class, race, level, guild, pvp, friend, isPlayer, distance, plate.
function UnitIsPlayer(unit)
    if unit == "player" then return true end
    return unitField(unit, "isPlayer") or false
end
function UnitName(unit)
    local u = MOCK.units[unit]
    if not u then return nil end
    return unitField(unit, "name"), unitField(unit, "realm")
end
function UnitClass(unit)
    local u = MOCK.units[unit]
    if unit == "player" or not u or not u.class then return MOCK.class, MOCK.class end
    if MOCK.secretMode and u.secret and u.secret.class then return MOCK.Secret("x"), MOCK.Secret("x") end
    return u.class:sub(1, 1) .. u.class:sub(2):lower(), u.class
end
function UnitRace(unit)
    if unit == "player" then return MOCK.race or "Human", MOCK.race or "Human" end   -- MOCK.race: e.g. "Troll", "Gnome"
    local race = unitField(unit, "race")
    return race, race
end
function GetGuildInfo(unit) return unitField(unit, "guild") end
MOCK.playerPvP = false
function UnitIsPVP(unit)
    if unit == "player" then return MOCK.playerPvP end
    return unitField(unit, "pvp") or false
end
function UnitIsPVPFreeForAll() return false end
function UnitIsFriend(_, unit) return unitField(unit, "friend") or false end
function UnitPlayerControlled(unit) return unitField(unit, "playerControlled") or false end
function UnitFactionGroup(unit) return unitField(unit, "faction") end
function UnitHealth(unit) local v = unitField(unit, "health"); if v == nil then return 100 end return v end
function UnitHealthMax(unit) local v = unitField(unit, "healthMax"); if v == nil then return 100 end return v end
function UnitPower(unit) return unitField(unit, "power") or 0 end
function UnitPowerMax(unit) return unitField(unit, "powerMax") or 0 end
function UnitPowerType(unit)
    local u = MOCK.units[unit]
    local t = u and u.powerType or 0
    return t, ({ [0] = "MANA", [1] = "RAGE", [3] = "ENERGY" })[t]
end
function UnitCastingInfo(unit) return unitField(unit, "casting") end
function UnitChannelInfo(unit) return nil end
function UnitPVPRank(unit) return unitField(unit, "rank") or 0 end
function GetPVPRankInfo(rank)
    if rank >= 5 then return "Rank " .. (rank - 4), rank - 4 end
    return nil, 0
end
MOCK.pvpTimer = nil   -- ms remaining, or nil
function IsPVPTimerRunning() return MOCK.pvpTimer ~= nil end
function GetPVPTimer() return MOCK.pvpTimer or 301000 end
MOCK.zone, MOCK.zonePvP = "Elwynn Forest", "friendly"
function GetZoneText() return MOCK.zone end
function GetZonePVPInfo() return MOCK.zonePvP, MOCK.zonePvPFFA or false, nil end
MOCK.inGroup, MOCK.inGuild = false, false
function IsInGroup() return MOCK.inGroup end
function IsInRaid() return MOCK.inRaid == true end
function IsInGuild() return MOCK.inGuild end
-- Custom channels: joined at once unless MOCK.channelsFull or MOCK.channelsLocked[name]
-- (a password or a ban); MOCK.channels[name] = id.
MOCK.channels, MOCK.channelsLocked = {}, {}
function JoinTemporaryChannel(name)
    if MOCK.channelsFull or MOCK.channelsLocked[name] then return end
    local n = 4
    for _ in pairs(MOCK.channels) do n = n + 1 end
    MOCK.channels[name] = MOCK.channels[name] or n + 1
end
function GetChannelName(name) local id = MOCK.channels[name]; if id then return id, name end; return 0, nil end
function LeaveChannelByName(name) MOCK.channels[name] = nil end
-- TOC fields a scenario sets (MOCK.metadata = { Version = "1.2.3" }); none by default.
function GetAddOnMetadata(_, field) return MOCK.metadata and MOCK.metadata[field] or nil end
function GetNumGroupMembers() return MOCK.groupSize or (MOCK.inGroup and 2 or 0) end
-- Group rosters: MOCK.SetGroup({ units }, raid) puts Friend units at party1.. (or raid1..,
-- the player last), MOCK.SetGroup(nil) leaves. Unit fields also read here: connected,
-- afk, leader, assist, role, subgroup, raidRank, zone, ml.
function MOCK.SetGroup(members, raid)
    for token in pairs(MOCK.units) do
        if token:find("^party%d") or token:find("^raid%d") then MOCK.units[token] = nil end
    end
    if not members then
        MOCK.inGroup, MOCK.inRaid, MOCK.groupSize = false, false, nil
        return
    end
    MOCK.inGroup, MOCK.inRaid, MOCK.groupSize = true, raid and true or false, #members + 1
    for i, u in ipairs(members) do MOCK.units[(raid and "raid" or "party") .. i] = u end
    if raid then MOCK.units["raid" .. (#members + 1)] = { exists = true, isPlayer = true, name = "Me", isSelf = true } end
end
function UnitIsConnected(unit) local u = MOCK.units[unit]; if not u then return false end; return u.connected ~= false end
function UnitIsAFK(unit) local u = MOCK.units[unit]; return u and u.afk or false end
function UnitIsGroupLeader(unit) if unit == "player" then return MOCK.leader or false end; local u = MOCK.units[unit]; return u and u.leader or false end
function UnitIsGroupAssistant(unit) local u = MOCK.units[unit]; return u and u.assist or false end
function UnitGroupRolesAssigned(unit) local u = MOCK.units[unit]; return u and u.role or "NONE" end
function GetRaidRosterInfo(i)
    local u = MOCK.units["raid" .. i]
    if not u then return nil end
    return u.name, u.raidRank or 0, u.subgroup or 1, u.level, nil, u.class, u.zone, u.connected ~= false, u.dead or false, u.raidRole, u.ml or false
end
function GetInstanceInfo() return MOCK.instance and MOCK.instance[1] or MOCK.zone, MOCK.instance and MOCK.instance[2] or "none" end
MOCK.addonMessages = {}
C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return true end,
    IsAddonMessagePrefixRegistered = function() return true end,
    SendAddonMessage = function(prefix, text, channel, target)
        MOCK.addonMessages[#MOCK.addonMessages + 1] = { prefix, text, channel, target }
        return true
    end,
}
-- Nameplates know their unit token (as the real ones do), and "target" /
-- "mouseover" resolve to the plate of the nameplate unit with the same GUID.
C_NamePlate.GetNamePlateForUnit = function(unit)
    local u = MOCK.units[unit]
    if not u or not u.exists then return nil end
    local token = unit
    if not unit:find("^nameplate") then
        token = nil
        for t, other in pairs(MOCK.units) do
            if t:find("^nameplate") and other.exists and other.guid == u.guid then token = t end
        end
        if not token then
            if not u.plate then return nil end
            token = unit
        end
    end
    if not MOCK.units[token].plate then return nil end
    MOCK.plates[token] = MOCK.plates[token] or NewWidget("Frame", nil, WorldFrame)
    local plate = MOCK.plates[token]
    plate._isPlate = true
    plate.namePlateUnitToken = token
    plate.UnitFrame = rawget(plate, "UnitFrame") or NewWidget("Button", nil, plate)
    return plate
end

function MOCK.Enemy(fields)
    local u = { exists = true, isPlayer = true, guid = "Player-4372-0ABCDEF0", name = "Shadowfang", class = "ROGUE",
        race = "Orc", level = 24, canAttack = true, enemy = true, pvp = true, distance = 22, plate = true, faction = "Horde" }
    for k, v in pairs(fields or {}) do u[k] = v end
    return u
end

function MOCK.Friend(fields)
    local u = { exists = true, isPlayer = true, guid = "Player-4372-0F00F00F", name = "Buddy", class = "PRIEST",
        race = "Human", level = 24, canAttack = false, enemy = false, friend = true, pvp = false, distance = 10,
        plate = true, faction = "Alliance" }
    for k, v in pairs(fields or {}) do u[k] = v end
    return u
end

---------------------------------------------------------------------------
-- Fishing: loot window, lure (temporary weapon enchant), equipped item IDs,
-- free bag slots.
---------------------------------------------------------------------------
-- MOCK.loot = { fishing = true, { id, name, count }, ... } while the window is open.
MOCK.loot = nil
function IsFishingLoot() return MOCK.loot ~= nil and MOCK.loot.fishing == true end
function GetNumLootItems() return MOCK.loot and #MOCK.loot or 0 end
function GetLootSlotLink(slot)
    local l = MOCK.loot and MOCK.loot[slot]
    return l and MOCK.ItemLink(l[1], l[2]) or nil
end
function GetLootSlotInfo(slot)
    local l = MOCK.loot and MOCK.loot[slot]
    if not l then return nil end
    return 133900 + l[1] % 100, l[2], l[3] or 1, nil, 1, false
end
MOCK.lureMs = nil     -- ms left on the main-hand temporary enchant, nil = none
MOCK.lureEnchant = 263
function GetWeaponEnchantInfo()
    if MOCK.lureMs then return true, MOCK.lureMs, 0, MOCK.lureEnchant, false, 0, 0, 0 end
    return false, 0, 0, 0, false, 0, 0, 0
end
MOCK.equippedIDs = {}
function GetInventoryItemID(unit, slot) if unit == "player" then return MOCK.equippedIDs[slot] end end
-- Cursor equips: PickupContainerItem puts a bag item on the cursor (refused
-- while MOCK.bagLocked["bag:slot"]), EquipCursorItem(slot) equips it.
MOCK.bagLocked, MOCK.cursor = {}, nil
C_Container.GetContainerItemInfo = function(bag, slot)
    if not (MOCK.bags[bag] and MOCK.bags[bag][slot]) then return nil end
    -- An item held on the cursor keeps its slot locked, as in the game.
    local held = MOCK.cursor and MOCK.cursor.bag == bag and MOCK.cursor.slot == slot
    return { stackCount = MOCK.bagCounts[bag .. ":" .. slot] or 1, isLocked = MOCK.bagLocked[bag .. ":" .. slot] == true or held or false }
end
C_Container.PickupContainerItem = function(bag, slot)
    if MOCK.cursor or MOCK.bagLocked[bag .. ":" .. slot] then return end
    local link = MOCK.bags[bag] and MOCK.bags[bag][slot]
    if link then MOCK.cursor = { bag = bag, slot = slot, link = link } end
end
-- An equipped item picked up: its equipment slot is locked while it is held.
function PickupInventoryItem(slot)
    if MOCK.cursor then return end
    local id = MOCK.equippedIDs[slot]
    local link = MOCK.equipped and MOCK.equipped[slot] or (id and ("|cffffffff|Hitem:" .. id .. "::::::::|h[Item " .. id .. "]|h|r"))
    if link then MOCK.cursor = { inv = slot, link = link } end
end
function IsInventoryItemLocked(slot) return MOCK.cursor ~= nil and MOCK.cursor.inv == slot end
function CursorHasItem() return MOCK.cursor ~= nil end
function ClearCursor() MOCK.cursor = nil end
function EquipCursorItem(slot)
    local c = MOCK.cursor
    if not c then return end
    MOCK.cursor = nil
    MOCK.bags[c.bag][c.slot] = nil
    MOCK.equippedIDs[slot] = tonumber(c.link:match("item:(%d+)"))
    MOCK.equipCalls = (MOCK.equipCalls or 0) + 1
end
MOCK.freeSlots = 16
-- Tooltip data (the modern engine's C_TooltipInfo): the item's name, then
-- MOCK.tooltipLines[id]; nil for ids in MOCK.tooltipUnreadable.
MOCK.tooltipLines, MOCK.tooltipUnreadable = {}, {}
local function TipFor(id)
    if not id or MOCK.tooltipUnreadable[id] then return nil end
    local lines = { { leftText = "Item " .. id } }
    for _, t in ipairs(MOCK.tooltipLines[id] or {}) do lines[#lines + 1] = { leftText = t } end
    -- The game's own last line of an item with a vendor price (money, no text).
    lines[#lines + 1] = { type = 11 }
    return { lines = lines }
end
C_TooltipInfo = {
    GetBagItem = function(bag, slot)
        local l = MOCK.bags[bag] and MOCK.bags[bag][slot]
        return TipFor(l and tonumber(l:match("item:(%d+)")))
    end,
    GetItemByID = function(id) return TipFor(id) end,
}
C_Container.GetContainerNumFreeSlots = function(bag) return bag == 0 and MOCK.freeSlots or 0, 0 end

---------------------------------------------------------------------------
-- Guild: your guild, the roster, permissions, invites, whispers, /who.
---------------------------------------------------------------------------
-- MOCK.guild = { name, rankName, rankIndex, ranks = { [0] = "Guild Master", ... },
--   can = { invite = true, promote = true }, roster = { { name, rank, level, classFile,
--   online, offline = { y, m, d, h }, zone, note }, ... } } or nil (no guild).
MOCK.guild = nil
MOCK.whispers, MOCK.guildInvites, MOCK.promoted, MOCK.whoQueries, MOCK.whoResults = {}, {}, {}, {}, {}
MOCK.demoted, MOCK.rankSets = {}, {}
MOCK.rosterRequests = 0
function IsInGuild() return MOCK.guild ~= nil or MOCK.inGuild end
local unitGuildInfo = GetGuildInfo
function GetGuildInfo(unit)
    if unit == "player" then
        local g = MOCK.guild
        if not g then return nil end
        return g.name, g.rankName, g.rankIndex
    end
    return unitGuildInfo(unit)
end
local function can(what) return MOCK.guild ~= nil and MOCK.guild.can ~= nil and MOCK.guild.can[what] == true end
function CanGuildInvite() return can("invite") end
function CanGuildPromote() return can("promote") end
function CanGuildDemote() return can("demote") end
function GetNumGuildMembers()
    local r = MOCK.guild and MOCK.guild.roster or {}
    local online = 0
    for _, m in ipairs(r) do if m.online then online = online + 1 end end
    return #r, online
end
function GetGuildRosterInfo(i)
    local m = MOCK.guild and MOCK.guild.roster[i]
    if not m then return nil end
    local rankName = MOCK.guild.ranks[m.rank]
    return m.name .. "-Mockrealm", rankName, m.rank, m.level, m.classFile, m.zone, m.note or "", "", m.online and 1 or nil, 0, m.classFile
end
function GetGuildRosterLastOnline(i)
    local m = MOCK.guild and MOCK.guild.roster[i]
    if not m or m.online or not m.offline then return nil end
    return unpack(m.offline)
end
-- Guild's roster read runs as a background job ("guild:roster") from the tick that saw the update:
-- the frames until it is done.
function MOCK.RosterSettle()
    local D = MOCK.ns and MOCK.ns.Data
    for _ = 1, 400 do
        if not (D and D.Pending("guild:roster")) then return end
        MOCK.Tick(0.02)
    end
end

function GuildControlGetNumRanks()
    local n = 0
    for _ in pairs(MOCK.guild and MOCK.guild.ranks or {}) do n = n + 1 end
    return n
end
function GuildControlGetRankName(i) return MOCK.guild and MOCK.guild.ranks[i - 1] end
-- Calls the game takes only during a key press or mouse click. A scenario's
-- own calls count as clicks (MOCK.hardware); events, OnUpdate and timers do
-- not. Outside one the game does nothing and fires ADDON_ACTION_BLOCKED (no
-- Lua error): kept in MOCK.blocked, and tests/run.py fails the scenario.
MOCK.hardware, MOCK.blocked = true, {}
-- Functions kept for the game's own UI: MOCK.forbidden[name] = true. A call
-- does nothing and fires ADDON_ACTION_FORBIDDEN inside the call ("UNKNOWN()",
-- as the game names it), with no Lua error.
MOCK.forbidden = {}
local function Protected(name, fn)
    return function(...)
        if MOCK.forbidden[name] then
            MOCK.FireEvent("ADDON_ACTION_FORBIDDEN", "TALOD", "UNKNOWN()")
            return
        end
        if not MOCK.hardware then
            MOCK.blocked[#MOCK.blocked + 1] = name
            return
        end
        return fn(...)
    end
end
C_GuildInfo = {
    GuildRoster = function() MOCK.rosterRequests = MOCK.rosterRequests + 1 end,
    Invite = Protected("C_GuildInfo.Invite", function(name) MOCK.guildInvites[#MOCK.guildInvites + 1] = name end),
}
GuildPromote = Protected("GuildPromote", function(name) MOCK.promoted[#MOCK.promoted + 1] = name end)
GuildDemote = Protected("GuildDemote", function(name) MOCK.demoted[#MOCK.demoted + 1] = name end)
-- The game's own rank pick: roster index, rank counted from 1 (1 = guild master).
SetGuildMemberRank = Protected("SetGuildMemberRank", function(index, rankOrder)
    MOCK.rankSets[#MOCK.rankSets + 1] = { index, rankOrder }
end)
-- Rank permission flags: MOCK.guild.flags = { [rank] = { [flag] = true } } (nil: the client does not tell).
C_GuildInfo.GuildControlGetRankFlags = function(rankOrder)
    local f = MOCK.guild and MOCK.guild.flags
    return f and f[rankOrder - 1] or nil
end
-- Party invites and Battle.net friend requests (the game's confirm window).
MOCK.partyInvites, MOCK.bnetRequests, MOCK.bnetConnected = {}, {}, true
C_PartyInfo = { InviteUnit = Protected("C_PartyInfo.InviteUnit", function(name) MOCK.partyInvites[#MOCK.partyInvites + 1] = name end) }
function BNFeaturesEnabledAndConnected() return MOCK.bnetConnected end
function BNCheckBattleTagInviteToGuildMember(name) MOCK.bnetRequests[#MOCK.bnetRequests + 1] = "member:" .. name end
function BNCheckBattleTagInviteToUnit(unit) MOCK.bnetRequests[#MOCK.bnetRequests + 1] = "unit:" .. unit end
-- The game's report window (you pick the reason and send it there).
MOCK.reports = {}
Enum = Enum or {}
Enum.ReportType = Enum.ReportType or { Chat = 0, InWorld = 1 }
ReportInfo = { CreateReportInfoFromType = function(_, kind) return { reportType = kind } end }
PlayerLocation = {
    CreateFromChatLineID = function(_, id) return { lineID = id } end,
    CreateFromGUID = function(_, guid) return { guid = guid } end,
}
ReportFrame = { InitiateReport = function(_, info, name, where)
    MOCK.reports[#MOCK.reports + 1] = { kind = info.reportType, name = name, lineID = where.lineID, guid = where.guid }
end }
function SendChatMessage(text, kind, lang, target)
    -- A hidden value sent to chat is a fault: counted, never recorded as a line.
    if type(text) ~= "string" or isSecret(text) then
        MOCK.chatFaults = (MOCK.chatFaults or 0) + 1
        return
    end
    if kind == "WHISPER" then MOCK.whispers[#MOCK.whispers + 1] = { text = text, target = target } end
    if kind == "PARTY" or kind == "RAID" or kind == "INSTANCE_CHAT" then
        MOCK.groupLines = MOCK.groupLines or {}
        MOCK.groupLines[#MOCK.groupLines + 1] = { text = text, channel = kind }
    end
end
-- MOCK.instance = "party" / "raid" / ... (or { name, kind }, as GetInstanceInfo
-- reads it) while inside one; nil outside.
function IsInInstance()
    local i = MOCK.instance
    return i ~= nil, (type(i) == "table" and i[2]) or i or "none"
end
-- MOCK.instance = "party" / "raid" / ... while inside one; nil outside.
-- MOCK.whoResults = { { fullName, fullGuildName, level, filename, area, raceStr }, ... }
C_FriendList = {
    SendWho = function(text) MOCK.whoQueries[#MOCK.whoQueries + 1] = text end,
    GetNumWhoResults = function() return #MOCK.whoResults, #MOCK.whoResults end,
    GetWhoInfo = function(i) return MOCK.whoResults[i] end,
}
-- Sets up your guild with a roster and fires the roster update.
-- A guild roster of n made-up members (a real guild's size for the warm-up gates).
function MOCK.FixtureRoster(n)
    local classes = { "WARRIOR", "MAGE", "PRIEST", "ROGUE", "HUNTER", "DRUID", "WARLOCK", "PALADIN" }
    local roster = {}
    for i = 1, n do
        roster[i] = { name = "Member" .. i, rank = i % 5, level = 1 + (i * 37) % 60, classFile = classes[1 + i % 8],
            zone = "Fixture Vale", online = i % 9 == 0, note = (i % 7 == 0) and ("alt of Member" .. (i - 1)) or "" }
    end
    if MOCK.guild then MOCK.guild.roster = roster end
    return roster
end

-- A guild history of a real save's size (opt-in, for the tests that ask for
-- it): `events` packed event-log strings in the addon's format ("t|k|a|b|rank",
-- about 70 characters each, oldest first over 90 days) and a `logN`-entry
-- roster log, made-up names only (Era's and Forever's forms); eventsRead and eventsSince set as after a
-- read. pack: Guild.PackEvent. inviters: names whose invites it holds (one in
-- every few invites is theirs). Returns the decoded events as tables (oldest first).
function MOCK.FixtureGuildHistory(g, pack, now, events, logN, inviters)
    local seed = 12345
    local function rng(n) seed = (seed * 1103515245 + 12345) % 2147483648 return 1 + seed % n end
    -- One in three in Forever's form ("First Surname-Realm"), the rest Era's.
    local function name()
        local n = rng(1500)
        if n % 3 == 0 then return "Fix" .. n .. " Ashfield-Fixture Realm" end
        return "Fixplayer" .. n .. "-Fixturerealm"
    end
    local ranks = { "Initiate", "Member", "Veteran", "Officer" }
    local span = 90 * 86400
    local out = {}
    g.events, g.log = {}, {}
    for i = 1, events do
        local t = now - span + math.floor(i * span / (events + 1))
        local roll, k, a, b = rng(20), nil, nil, nil
        if roll <= 10 then
            k, a, b = "invite", rng(3) == 1 and inviters[rng(#inviters)] or name(), name()
        elseif roll <= 15 then
            k, a = "join", name()
        elseif roll <= 17 then
            k, a = "quit", name()
        elseif roll <= 18 then
            k, a, b = "remove", name(), name()
        else
            k, a, b = rng(2) == 1 and "promote" or "demote", name(), name()
        end
        local e = { t = t, k = k, a = a, b = b, rank = ranks[rng(#ranks)] }
        out[i] = e
        g.events[i] = pack(e)
    end
    for i = 1, logN do
        local roll = rng(10)
        local k = (roll <= 6 and "join") or (roll <= 9 and "rank") or "leave"
        g.log[i] = { t = now - span + math.floor(i * span / (logN + 1)) + 30, k = k, n = name(), c = 1,
            to = k == "rank" and rng(5) or nil, from = k == "rank" and rng(5) or nil }
    end
    g.eventsRead, g.eventsSince = now, now - span
    return out
end

function MOCK.SetGuild(fields)
    MOCK.guild = { name = "Brave Souls", rankName = "Officer", rankIndex = 1,
        ranks = { [0] = "Guild Master", [1] = "Officer", [2] = "Veteran", [3] = "Member", [4] = "Initiate" },
        can = { invite = true, promote = true }, roster = {} }
    for k, v in pairs(fields or {}) do MOCK.guild[k] = v end
end

-- Guild event log: MOCK.guildEvents = { { type, player1, player2, rank, years, months, days, hours }, ... }
MOCK.guildEvents, MOCK.eventLogQueries = {}, 0
function QueryGuildEventLog() MOCK.eventLogQueries = MOCK.eventLogQueries + 1 end
function GetNumGuildEvents() return #MOCK.guildEvents end
function GetGuildEventInfo(i) local e = MOCK.guildEvents[i]; if e then return unpack(e, 1, 8) end end
-- Chat filters: MOCK.ChatHidden(event, text, name) is true when a filter hides the line.
MOCK.chatFilters = {}
function ChatFrame_AddMessageEventFilter(event, fn)
    MOCK.chatFilters[event] = MOCK.chatFilters[event] or {}
    table.insert(MOCK.chatFilters[event], fn)
end
function MOCK.ChatHidden(event, ...)
    for _, fn in ipairs(MOCK.chatFilters[event] or {}) do
        if fn(nil, event, ...) then return true end
    end
    return false
end

-- The text a chat frame would show after the filters (nil when hidden).
function MOCK.ChatText(event, text, ...)
    local args = { text, ... }
    for _, fn in ipairs(MOCK.chatFilters[event] or {}) do
        local out = { fn(nil, event, unpack(args)) }
        if out[1] then return nil end
        if #out > 1 then args = { select(2, unpack(out)) } end
    end
    return args[1], args
end

---------------------------------------------------------------------------
-- Allocation accounting (the Loot page's allocation gate, tests/scenarios_loot_ui.lua).
-- The client keeps widgets in C; the mock builds them as Lua tables, so the
-- heap's growth during a frame mixes the addon's garbage with the mock's own.
-- MOCK.TrackAlloc() wraps every widget method and CreateFrame / CreateFont:
-- what a call allocates is the mock's (MOCK.alloc.mockKB), except the scripts
-- it runs (Fire: OnShow, OnClick, OnSizeChanged...), which are the addon's.
-- Addon garbage = heap growth - mockKB, the collector stopped meanwhile.
-- Global API stand-ins (GetItemInfo, C_Map...) stay counted as the addon's:
-- the client also hands the addon a new table or string there.
---------------------------------------------------------------------------
MOCK.alloc = { on = false, depth = 0, mockKB = 0, inner = 0 }
local function Pack(...) return { n = select("#", ...), ... } end
function MOCK.Script(fn, ...)
    local st = MOCK.alloc
    if not st.on or st.depth == 0 then return fn(...) end
    st.depth = 0
    local m0 = collectgarbage("count")
    local r = Pack(fn(...))
    st.inner = st.inner + (collectgarbage("count") - m0)
    st.depth = 1
    return unpack(r, 1, r.n)
end
local function Wrap(f)
    return function(...)
        local st = MOCK.alloc
        if not st.on or st.depth > 0 then return f(...) end
        st.depth = 1
        local inner0 = st.inner
        local m0 = collectgarbage("count")
        local r = Pack(f(...))
        st.mockKB = st.mockKB + (collectgarbage("count") - m0) - (st.inner - inner0)
        st.depth = 0
        return unpack(r, 1, r.n)
    end
end
function MOCK.TrackAlloc(on)
    local st = MOCK.alloc
    if on and not st.wrapped then
        st.wrapped = true
        for k, f in pairs(Widget) do if type(f) == "function" and k ~= "Fire" then Widget[k] = Wrap(f) end end
        CreateFrame, CreateFont = Wrap(CreateFrame), Wrap(CreateFont)
    end
    st.on = on and true or false
    st.depth, st.mockKB, st.inner = 0, 0, 0
end
