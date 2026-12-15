-- Layout for the mock: resolves every frame's rectangle from its anchors the
-- way the client does (both edges anchored: the size follows; one edge and a
-- size: the other edge follows), so layout checks can measure the Loot page
-- and the layout traces can give real sizes. Loaded with dofile by the
-- scenarios that need it; Layout.Enable() makes GetWidth / GetHeight / GetLeft
-- ... answer from the anchors, Layout.Settle() fires OnSizeChanged where a
-- resolved size changed (the client does that on its own).
local Layout = {}
local W = MOCK.Widget
local raw = { GetWidth = W.GetWidth, GetHeight = W.GetHeight }
Layout.raw = raw

local root, rootRect
local cache

-- Text width estimate for a font string with no width of its own: a share of
-- the font size per character (Friz Quadrata is wider than the narrow body font).
local function Plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "  ")) end
local function FontOf(f)
    local o = f._fontObject
    if type(o) == "table" then return o._file or "", o._fontSize or 12 end
    return "", 12
end
function Layout.TextWidth(f)
    local file, size = FontOf(f)
    local per = (tostring(file):find("FRIZ") and 0.56 or 0.47)
    local n = 0
    for _ in Plain(f._text):gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + 1 end
    return math.ceil(n * size * per)
end
function Layout.TextHeight(f)
    local _, size = FontOf(f)
    -- One line per line break the text holds.
    local lines = 1
    for _ in tostring(f._text or ""):gmatch("\n") do lines = lines + 1 end
    return math.ceil(size * 1.15) * lines
end

local H = { LEFT = "l", RIGHT = "r", CENTER = "c", TOP = "c", BOTTOM = "c", TOPLEFT = "l", TOPRIGHT = "r", BOTTOMLEFT = "l", BOTTOMRIGHT = "r" }
local V = { TOP = "t", BOTTOM = "b", CENTER = "c", LEFT = "c", RIGHT = "c", TOPLEFT = "t", TOPRIGHT = "t", BOTTOMLEFT = "b", BOTTOMRIGHT = "b" }

-- The anchor list of a frame: { point, rel, relPoint, x, y }.
local function Points(f)
    local out = {}
    if f._allPoints then
        local rel = f._allPoints ~= true and f._allPoints or f._parent
        out[1] = { "TOPLEFT", rel, "TOPLEFT", 0, 0 }
        out[2] = { "BOTTOMRIGHT", rel, "BOTTOMRIGHT", 0, 0 }
    end
    for _, p in ipairs(f._points or {}) do
        local point, a, b, c, d = p[1], p[2], p[3], p[4], p[5]
        local rel, relPoint, x, y
        if type(a) == "table" then rel, relPoint, x, y = a, b or point, c, d
        elseif type(a) == "string" then rel, relPoint, x, y = _G[a], b or point, c, d
        elseif type(a) == "number" then rel, relPoint, x, y = f._parent, point, a, b
        else rel, relPoint, x, y = f._parent, point, 0, 0 end
        out[#out + 1] = { point, rel or f._parent, relPoint or point, x or 0, y or 0 }
    end
    return out
end
Layout.Points = Points

local Rect

local function Edge(rect, which)
    if which == "l" then return rect.l elseif which == "r" then return rect.r
    elseif which == "t" then return rect.t elseif which == "b" then return rect.b
    elseif which == "cx" then return (rect.l + rect.r) / 2 else return (rect.t + rect.b) / 2 end
end

-- { l, r, t, b } in UI units, y up; nil for a frame that is not placed.
Rect = function(f)
    if f == nil then return nil end
    if f == root then return rootRect end
    if cache[f] ~= nil then return cache[f] or nil end
    cache[f] = false   -- a loop resolves to "not placed"
    local l, r, cx, t, b, cy
    -- A scroll child sits at its scroll frame's top left, moved by the scroll.
    local sf = f._scrollParent
    if sf then
        local pr = Rect(sf)
        if pr then
            l, t = pr.l, pr.t + (sf._vscroll or 0)
        end
    end
    for _, p in ipairs(Points(f)) do
        local pr = Rect(p[2])
        if pr then
            local hx = H[p[3]] == "c" and "cx" or H[p[3]]
            local vy = V[p[3]] == "c" and "cy" or V[p[3]]
            local x, y = Edge(pr, hx) + p[4], Edge(pr, vy) + p[5]
            local h, v = H[p[1]], V[p[1]]
            if h == "l" then l = x elseif h == "r" then r = x else cx = x end
            if v == "t" then t = y elseif v == "b" then b = y else cy = y end
        end
    end
    -- A size never set is 0 (the client's), except the mock's own frames made before the layout.
    local w = (f._explicitW or not Layout.enabled) and f._width or 0
    local hgt = (f._explicitH or not Layout.enabled) and f._height or 0
    if f._kind == "FontString" then
        -- A width of 0 is the client's "as wide as its text" (SetWidth(0) clears a width).
        if not f._explicitW or (f._width or 0) == 0 then w = Layout.TextWidth(f) end
        if not f._explicitH then hgt = Layout.TextHeight(f) end
    end
    if l and r then w = r - l
    elseif l then r = l + w
    elseif r then l = r - w
    elseif cx then l, r = cx - w / 2, cx + w / 2 end
    if t and b then hgt = t - b
    elseif t then b = t - hgt
    elseif b then t = b + hgt
    elseif cy then t, b = cy + hgt / 2, cy - hgt / 2 end
    if not (l and t) then return nil end
    local rect = { l = l, r = r, t = t, b = b }
    cache[f] = rect
    return rect
end
Layout.Rect = function(f) return Rect(f) end

function Layout.Reset() cache = setmetatable({}, { __mode = "k" }) end

-- The window (or any frame) as the root: w x h with its top left at (0, h).
function Layout.Root(f, w, h)
    root = f
    rootRect = { l = 0, r = w, t = h, b = 0 }
    Layout.Reset()
end

function Layout.Enable()
    Layout.Reset()
    function W:GetWidth()
        cache = cache or {}
        local r = root and Rect(self)
        if r then return r.r - r.l end
        return raw.GetWidth(self)
    end
    function W:GetHeight()
        local r = root and Rect(self)
        if r then return r.t - r.b end
        return raw.GetHeight(self)
    end
    function W:GetLeft() local r = root and Rect(self) return r and r.l end
    function W:GetRight() local r = root and Rect(self) return r and r.r end
    function W:GetTop() local r = root and Rect(self) return r and r.t end
    function W:GetBottom() local r = root and Rect(self) return r and r.b end
    function W:GetStringWidth() return Layout.TextWidth(self) end
    function W:GetStringHeight() return Layout.TextHeight(self) end
    local setW, setH, setSize = W.SetWidth, W.SetHeight, W.SetSize
    function W:SetWidth(v) self._explicitW = true Layout.Reset() return setW(self, v) end
    function W:SetHeight(v) self._explicitH = true Layout.Reset() return setH(self, v) end
    function W:SetSize(a, b) self._explicitW, self._explicitH = true, true Layout.Reset() return setSize(self, a, b) end
    local sp, cap = W.SetPoint, W.ClearAllPoints
    function W:SetPoint(...) Layout.Reset() return sp(self, ...) end
    function W:ClearAllPoints() Layout.Reset() return cap(self) end
    local sap = W.SetAllPoints
    function W:SetAllPoints(rel) Layout.Reset() return sap(self, rel) end
    local st = W.SetText
    function W:SetText(t) if self._kind == "FontString" then Layout.Reset() end return st(self, t) end
    local ssc = W.SetScrollChild
    function W:SetScrollChild(c) if c then c._scrollParent = self end return ssc(self, c) end
    local svs = W.SetVerticalScroll
    function W:SetVerticalScroll(v) Layout.Reset() return svs(self, v) end
    Layout.enabled = true
end

-- Shown on screen: it and every parent shown.
function Layout.Visible(f)
    local x = f
    while x do
        if x._shown == false then return false end
        if x == root then return true end
        x = x._parent
    end
    return false
end

-- OnSizeChanged where a resolved size changed, until nothing changes (the client's own pass).
function Layout.Settle(rounds)
    for _ = 1, rounds or 4 do
        local changed = false
        for _, f in ipairs(MOCK.frames) do
            local fn = f._scripts and f._scripts.OnSizeChanged
            if fn and Layout.Visible(f) then
                local r = Rect(f)
                if r then
                    local w, h = r.r - r.l, r.t - r.b
                    if f._settled == nil or math.abs(f._settled[1] - w) > 0.01 or math.abs(f._settled[2] - h) > 0.01 then
                        f._settled = { w, h }
                        fn(f, w, h)
                        changed = true
                    end
                end
            end
        end
        if not changed then return end
    end
end

-- Every visible region under a frame, parents before children, in creation order.
function Layout.Tree(top)
    local kids = {}
    for _, f in ipairs(MOCK.frames) do
        local p = f._parent
        if p then
            local list = kids[p]
            if not list then list = {} kids[p] = list end
            list[#list + 1] = f
        end
    end
    local out = {}
    local function Walk(f, depth)
        out[#out + 1] = { f = f, depth = depth }
        for _, c in ipairs(kids[f] or {}) do
            if c._shown ~= false then Walk(c, depth + 1) end
        end
    end
    Walk(top, 0)
    return out
end

return Layout
