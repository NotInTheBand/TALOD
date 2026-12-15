-- Layout traces of a window in the mock (tests/trace_loot.py writes them):
-- every shown frame and region with its name, parent, type, strata, level,
-- layer, rect (GetRect: left, bottom, width, height, y up, the window centred
-- on a 1920 x 1080 screen), anchors, alpha; text with its role, font, size,
-- colour, justify and wrap; textures with their file / file id / atlas,
-- texcoords, vertex colour, gradient, mask and, for art, the chain the code
-- tries and the entry it took; what a click opens where the code says.
-- Needs tests/layout.lua enabled with the window as its root.
local Layout = ...
local Trace = {}
local SCREEN = { 1920, 1080 }

-- Names: the frame's global name, else the field that holds it on an owner
-- ("pane.head.close"), else a list entry ("scroll.drop[3]"), else type#n.
local function Labels(top)
    local owner = {}
    local function Note(v, o, key)
        if type(v) == "table" and v._kind and not owner[v] then owner[v] = { o, key } end
    end
    for _, x in ipairs(MOCK.frames) do
        for k, v in pairs(x) do
            if type(k) == "string" and k:sub(1, 1) ~= "_" and type(v) == "table" then
                if v._kind then Note(v, x, k)
                elseif k ~= "items" and k ~= "all" then
                    for i, w in ipairs(v) do Note(w, x, k .. "[" .. i .. "]") end
                    if k == "used" or k == "pools" or k == "lazyPool" then
                        for kind, list in pairs(v) do
                            if type(list) == "table" then for i, w in ipairs(list) do Note(w, x, kind .. "[" .. i .. "]") end end
                        end
                    end
                end
            end
        end
        if type(x.lazy) == "table" then
            local n = {}
            for _, e in ipairs(x.lazy) do
                if e.frame then
                    n[e.kind] = (n[e.kind] or 0) + 1
                    owner[e.frame] = owner[e.frame] or { x, e.kind .. "[" .. n[e.kind] .. "]" }
                end
            end
        end
    end
    local names, count = {}, {}
    local function Name(f, depth)
        if names[f] then return names[f] end
        if depth > 30 then return "?" end
        local n
        if f._name then n = f._name
        elseif owner[f] and owner[f][1] ~= f then n = Name(owner[f][1], depth + 1) .. "." .. owner[f][2]
        else
            local p = f._parent
            local base = p and Name(p, depth + 1) or "?"
            count[base] = (count[base] or 0) + 1
            n = base .. "." .. f._kind .. "#" .. count[base]
        end
        names[f] = n
        return n
    end
    return Name
end

local function RoleOf(fs)
    local o = fs._fontObject
    if type(o) == "table" and o.role then return o.role, o end
    for role, font in pairs(ns_Style().FONTS) do if font == o then return role, o end end
    if type(o) == "string" then return o, nil end
    if fs._template then return fs._template, nil end
    return nil, o
end
function ns_Style() return MOCK.ns.Style end

local function Round(v) return math.floor(v * 100 + 0.5) / 100 end
local function Rgba(c) if not c then return nil end return { Round(c[1] or 1), Round(c[2] or 1), Round(c[3] or 1), Round(c[4] or 1) } end

-- The page's own spec bits a frame carries (the trace reads them, the game never does).
local function Extra(f, e)
    if f.opens then e.opens = f.opens end
    if f.placeholder then e.placeholder = f.placeholder end
    if f.role and f._kind == "FontString" then e.role = f.role end
end

-- One window: { screen, size, root, screenSize, look, fixture, title, frames }.
function Trace.Window(win, screen, w, h, fixture, keep)
    local Name = Labels(win)
    local ox, oy = math.floor((SCREEN[1] - w) / 2), math.floor((SCREEN[2] - h) / 2)
    local frames = {}
    local Style = ns_Style()
    for _, e in ipairs(Layout.Tree(win)) do
        local f = e.f
        local r = Layout.Rect(f)
        if r and Layout.Visible(f) and (not keep or keep(f)) then
            local out = { name = Name(f, 0), parent = f._parent and (f == win and "UIParent" or Name(f._parent, 0)) or nil,
                type = f._kind, depth = e.depth, alpha = Round(f._alpha or 1),
                rect = { Round(ox + r.l), Round(SCREEN[2] - oy - h + r.b), Round(r.r - r.l), Round(r.t - r.b) } }
            if f._kind == "Texture" or f._kind == "FontString" or f._kind == "Line" then
                local owner = f._parent
                out.strata = owner and owner.GetFrameStrata and owner:GetFrameStrata() or "MEDIUM"
                out.level = owner and owner.GetFrameLevel and owner:GetFrameLevel() or 1
                out.layer, out.sublevel = f._layer or "ARTWORK", f._sublevel or 0
            else
                out.strata = f.GetFrameStrata and f:GetFrameStrata() or "MEDIUM"
                out.level = f.GetFrameLevel and f:GetFrameLevel() or 1
                if f._kind == "ScrollFrame" then out.clips = true out.scroll = Round(f._vscroll or 0) end
            end
            local anchors = {}
            for _, p in ipairs(Layout.Points(f)) do
                anchors[#anchors + 1] = { p[1], p[2] and (p[2] == win._parent and "UIParent" or Name(p[2], 0)) or "?", p[3], Round(p[4]), Round(p[5]) }
            end
            if f == win then anchors = { { "CENTER", "UIParent", "CENTER", 0, 0 } } end
            out.anchors = anchors
            if f._kind == "FontString" then
                local role, font = RoleOf(f)
                out.text, out.role = tostring(f._text or ""), role
                if type(font) == "table" then
                    out.font, out.size, out.flags = font._file, font._fontSize, font._flags or ""
                    out.shadow = { offset = { 1, -1 }, rgba = { 0, 0, 0, 0.85 } }
                end
                out.rgba = Rgba(f._color or (type(font) == "table" and font._color) or { 1, 1, 1, 1 })
                out.justifyH = f._justifyH or "CENTER"
                out.justifyV = f._justifyV or "MIDDLE"
                out.wrap = f._wrap ~= false
            elseif f._kind == "Texture" then
                if f._atlas then out.atlas = f._atlas
                elseif type(f._texture) == "number" then out.fileID = f._texture
                elseif f._texture then out.file = f._texture end
                if f._colorTex then out.solid = Rgba(f._colorTex) end
                if f._texture == Style.WHITE and f.gradient then out.file = nil out.solid = nil end
                if f._texCoord then local c = {} for i, v in ipairs(f._texCoord) do c[i] = Round(v) end out.texcoord = c end
                if f._vertex then out.vertex = Rgba(f._vertex) end
                if f.gradient then
                    out.gradient = { orientation = f.gradient.orientation, min = Rgba(f.gradient.min), max = Rgba(f.gradient.max) }
                end
                if f._blend then out.blend = f._blend end
                if f._desaturated then out.desaturated = true end
                if f._horizTile then out.horizTile = true end
                if f._vertTile then out.vertTile = true end
                if f._mask or f.mask then out.masks = { f._mask or f.mask } out.masked = true out.mask = "circle" end
                if f.artChain then
                    out.artChain = f.artChain
                    out.artEntry = f.artEntry
                    out.artFallback = "no entry loads: the texture stays hidden; the base fill and Shade 1 show (spec 3.1)"
                end
                if f.cover then out.cover = f.cover end
            elseif f._kind == "PlayerModel" or f._kind == "DressUpModel" then
                out.unit = f._unit or "player"
            end
            Extra(f, out)
            frames[#frames + 1] = out
        end
    end
    return { screen = screen, size = { w, h }, root = Name(win, 0), screenSize = SCREEN, look = Style.Look and Style.Look() or "ledger",
        fixture = fixture, title = "Loot", frames = frames }
end

-- The readable tree: one line per frame, indented by depth.
function Trace.Text(t)
    local lines = { t.screen .. "  " .. t.size[1] .. "x" .. t.size[2] .. "  look " .. tostring(t.look) .. "  fixture: " .. tostring(t.fixture), "" }
    local base
    for _, f in ipairs(t.frames) do
        if not base then base = f.rect end
        local x, y = f.rect[1] - base[1], (base[2] + base[4]) - (f.rect[2] + f.rect[4])
        local s = string.rep("  ", f.depth) .. f.name .. "  [" .. f.type .. "]  " .. f.rect[3] .. "x" .. f.rect[4]
            .. "  @" .. x .. "," .. y
        local a = f.anchors and f.anchors[1]
        if a then s = s .. "  " .. a[1] .. "->" .. tostring(a[2]) .. ":" .. a[3] .. "(" .. a[4] .. "," .. a[5] .. ")" end
        if f.anchors and f.anchors[2] then local b = f.anchors[2] s = s .. " + " .. b[1] .. "->" .. tostring(b[2]) .. ":" .. b[3] .. "(" .. b[4] .. "," .. b[5] .. ")" end
        if f.layer then s = s .. "  " .. f.layer .. (f.sublevel ~= 0 and (":" .. f.sublevel) or "") end
        if f.type == "FontString" then
            s = s .. "  role=" .. tostring(f.role) .. " size=" .. tostring(f.size) .. " rgba=" .. table.concat(f.rgba or {}, ",")
                .. "  \"" .. f.text:gsub("\n", "|n") .. "\""
        elseif f.type == "Texture" then
            if f.file then s = s .. "  file=" .. tostring(f.file) end
            if f.fileID then s = s .. "  fileID=" .. f.fileID end
            if f.atlas then s = s .. "  atlas=" .. f.atlas end
            if f.solid then s = s .. "  solid=" .. table.concat(f.solid, ",") end
            if f.vertex then s = s .. "  vertex=" .. table.concat(f.vertex, ",") end
            if f.texcoord then s = s .. "  texcoord=" .. table.concat(f.texcoord, ",") end
            if f.gradient then s = s .. "  gradient=" .. f.gradient.orientation .. " " .. table.concat(f.gradient.min, ",") .. " -> " .. table.concat(f.gradient.max, ",") end
            if f.masked then s = s .. "  masked=circle" end
            if f.artChain then s = s .. "  art=" .. tostring(f.artEntry) .. " (chain " .. #f.artChain .. ")" end
        end
        if f.opens then s = s .. "  opens: " .. f.opens end
        lines[#lines + 1] = s
    end
    return table.concat(lines, "\n")
end

return Trace
