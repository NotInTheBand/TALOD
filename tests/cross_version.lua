-- Cross-version saved data (run by tests/cross_version.py after wowmock.lua):
-- one session of one addon version on a saved TALODDB, from login to logout,
-- and the saved tables as text. Compared by the Python side.
XV = {}

---------------------------------------------------------------------------
-- Saved tables as text: keys sorted, so two equal tables give equal text.
---------------------------------------------------------------------------
local function KeyOrder(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta < tb end
    if ta == "number" or ta == "string" then return a < b end
    return tostring(a) < tostring(b)
end

local function Scalar(v)
    local t = type(v)
    if t == "string" then return string.format("%q", v) end
    if t == "number" then
        if v ~= v then return "(0/0)" end
        if v == math.huge then return "(1/0)" end
        if v == -math.huge then return "(-1/0)" end
        if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%d", v) end
        return string.format("%.17g", v)
    end
    if t == "boolean" or t == "nil" then return tostring(v) end
    error("not saved data: a " .. t)
end

local function Write(v, out, seen)
    if type(v) ~= "table" then out[#out + 1] = Scalar(v) return end
    if seen[v] then error("a table saved twice (a cycle or a shared table)") end
    seen[v] = true
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, KeyOrder)
    out[#out + 1] = "{"
    for _, k in ipairs(keys) do
        out[#out + 1] = "[" .. Scalar(k) .. "]="
        Write(v[k], out, seen)
        out[#out + 1] = ","
    end
    out[#out + 1] = "}"
    seen[v] = nil
end

function XV.Serialize(v)
    local out = {}
    Write(v, out, {})
    return table.concat(out)
end

function XV.Parse(text)
    if text == nil or text == "" or text == "nil" then return nil end
    return assert(loadstring("return " .. text))()
end

-- Where two saved values differ: up to `max` paths ("a.b[3]: x -> y").
-- One entry of a saved table, as text ("nil" when missing).
function XV.Pick(text, key)
    local t = XV.Parse(text)
    return XV.Serialize(type(t) == "table" and t[key] or nil)
end

function XV.Diff(textA, textB, max)
    local out = {}
    local function Show(v)
        if type(v) == "table" then return "{...}" end
        local s = Scalar(v)
        return #s > 60 and s:sub(1, 57) .. "..." or s
    end
    local function Walk(a, b, path)
        if #out >= max then return end
        if type(a) ~= "table" or type(b) ~= "table" then
            if a ~= b and not (a ~= a and b ~= b) then out[#out + 1] = path .. ": " .. Show(a) .. " -> " .. Show(b) end
            return
        end
        local keys = {}
        for k in pairs(a) do keys[#keys + 1] = k end
        for k in pairs(b) do if a[k] == nil then keys[#keys + 1] = k end end
        table.sort(keys, KeyOrder)
        for _, k in ipairs(keys) do
            Walk(a[k], b[k], path .. (type(k) == "number" and ("[" .. k .. "]") or ("." .. tostring(k))))
        end
    end
    Walk(XV.Parse(textA), XV.Parse(textB), "")
    return out
end

-- Tables put together from several saved files: maps merged key by key,
-- of two lists the longer, of two values the first.
local function IsList(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n > 0 and n == #t
end

local function Merge(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        if a == nil then return b end
        return a
    end
    if IsList(a) or IsList(b) then return #b > #a and b or a end
    for k, v in pairs(b) do a[k] = Merge(a[k], v) end
    return a
end

function XV.MergeTexts(texts)
    local v
    for _, text in ipairs(texts) do v = Merge(v, XV.Parse(text)) end
    return XV.Serialize(v)
end

-- Top-level key -> its text, for the Python side to compare key by key.
function XV.SerializeTop(t)
    local out = {}
    for k, v in pairs(type(t) == "table" and t or {}) do out[tostring(k)] = XV.Serialize(v) end
    return out
end

---------------------------------------------------------------------------
-- Packed records (economy log, gear lists; store v3 since 0.33.0), read
-- here on their own, not with the addon's code: the comparisons see the
-- records whatever their packing. A record: fields joined by "|" (the fixed
-- ones, then a tree of the rest); a field: "" nil, T / F, n<number>,
-- s<text with %XX>, d<i> (the owner's `links`), "#...~" a table (values,
-- then key:value, joined by ","), "@a;b;..." a map in a fixed key order.
---------------------------------------------------------------------------
local STAT_KEYS = { "str", "agi", "sta", "int", "spi", "hp", "mana", "armor", "def", "dodge", "parry", "block", "ap", "rap",
    "crit", "rcrit", "hit", "dmgMin", "dmgMax", "speed", "dps", "spell", "heal", "scrit", "shit", "regen", "resFire",
    "resNature", "resFrost", "resShadow", "resArcane" }
local SLOT_IDS = {}
for i = 1, 19 do SLOT_IDS[i] = i end
local PACKED = {
    economy = { { live = "log", pack = "packed", fields = { "t", "kind", "amount", "zone", "level", "detail", "t2", "count",
        "value", "sub", "listing", "refund", "gained", "lost", "gave", "got", "gaveMoney", "gotMoney" } } },
    gear = {
        { live = "snapshots", pack = "snapPack", fields = { "t", "level", "zone", "reason", "name", "items", "stats", "buffs",
            "buffList", "talents", "passives", "form", "weapon", "partial", "repaired" }, maps = { items = SLOT_IDS, stats = STAT_KEYS } },
        { live = "ledger", pack = "ledgerPack", fields = { "t", "kind", "level", "zone", "snapTime", "changes", "delta", "itemDelta",
            "hidden", "repaired", "buffsChanged", "levelChanged", "talentsChanged", "formChanged", "weaponChanged", "offline",
            "talentsBefore", "talentsAfter", "talentsGained", "talentsLost", "passivesGained", "passivesLost" } },
        { live = "acquired", pack = "acquiredPack", fields = { "t", "link", "kind", "zone", "level", "detail", "cost" } },
    },
}

local function Unesc(s) return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)) end
local function Tok(t, links)
    if t == "" then return nil end
    local tag, rest = t:sub(1, 1), t:sub(2)
    if tag == "s" then return Unesc(rest) end
    if tag == "n" then return assert(tonumber(rest), "number " .. t) end
    if tag == "T" then return true end
    if tag == "F" then return false end
    if tag == "d" then return assert(links[tonumber(rest)], "link " .. t) end
    error("token " .. t)
end
local function Value(s, i, links)
    if s:sub(i, i) == "#" then
        local t, n = {}, 0
        i = i + 1
        if s:sub(i, i) == "~" then return t, i + 1 end
        while true do
            local v
            v, i = Value(s, i, links)
            if s:sub(i, i) == ":" then
                local k = v
                v, i = Value(s, i + 1, links)
                t[k] = v
            else
                n = n + 1
                t[n] = v
            end
            local c = s:sub(i, i)
            i = i + 1
            if c == "~" then return t, i end
            assert(c == ",", "table")
        end
    end
    local j = s:find("[~,:;]", i) or (#s + 1)
    return Tok(s:sub(i, j - 1), links), j
end
local function Record(s, kind, links)
    local f = {}
    for part in (s .. "|"):gmatch("([^|]*)|") do f[#f + 1] = part end
    local rec = {}
    for i, k in ipairs(kind.fields) do
        local x = f[i]
        if x:sub(1, 1) == "@" then
            local m, n = {}, 0
            for t in (x:sub(2) .. ";"):gmatch("([^;]*);") do n = n + 1 m[kind.maps[k][n]] = Tok(t, links) end
            rec[k] = m
        elseif x:sub(1, 1) == "#" then rec[k] = (Value(x, 1, links))
        else rec[k] = Tok(x, links) end
    end
    if f[#f] ~= "" then for k, v in pairs((Value(f[#f], 1, links))) do rec[k] = v end end
    return rec
end

-- One store's saved text with its packed records as tables (live lists
-- after the packed ones), as 0.32.0 kept them.
function XV.Unpack(key, text)
    local d = XV.Parse(text)
    if type(d) ~= "table" or not PACKED[key] then return text end
    for _, c in pairs(d) do
        if type(c) == "table" then
            for _, kind in ipairs(PACKED[key]) do
                local all = {}
                for _, s in ipairs(type(c[kind.pack]) == "table" and c[kind.pack] or {}) do
                    all[#all + 1] = type(s) == "string" and Record(s, kind, c.links or {}) or s
                end
                if #all > 0 or c[kind.pack] then
                    for _, r in ipairs(type(c[kind.live]) == "table" and c[kind.live] or {}) do all[#all + 1] = r end
                    c[kind.live] = all
                end
                c[kind.pack] = nil
            end
            c.links = nil
        end
    end
    return XV.Serialize(d)
end

-- Stores at a version newer than the old version reads, besides the packed
-- ones: it parks them whole and the new version merges back what it gathered.
-- groups: v3 (the session export's optional fields; v2 before, unversioned).
local NEWER = { groups = true }

-- The store's meta without what the update to v3 itself adds: the versions
-- of economy / gear / groups back to 2, their legacy notes and (keys) parked copies.
function XV.NormStore(text, dropParked)
    local m = XV.Parse(text)
    if type(m) ~= "table" then return text end
    for _, key in ipairs({ "economy", "gear", "groups" }) do
        if type(m.v) == "table" and m.v[key] == 3 then m.v[key] = 2 end
        if dropParked and type(m.parked) == "table" then
            for slot in pairs(m.parked) do
                if slot == key or tostring(slot):find("^" .. key .. "#") then m.parked[slot] = nil end
            end
        end
    end
    if type(m.legacy) == "table" then
        local keep = {}
        for _, e in ipairs(m.legacy) do
            if not (type(e) == "table" and (e.key == "economy" or e.key == "gear" or e.key == "groups")) then keep[#keep + 1] = e end
        end
        m.legacy = keep
    end
    return XV.Serialize(m)
end

-- A parked store's data (store.parked[key].data), unpacked.
function XV.ParkedData(storeText, key)
    local m = XV.Parse(storeText)
    local p = type(m) == "table" and type(m.parked) == "table" and m.parked[key]
    if type(p) ~= "table" then return "nil" end
    return XV.Unpack(key, XV.Serialize(p.data))
end

local function WithoutMergedGroups(d, fresh)
    -- Groups.MergeOlder: the fresh list's records appended with new ids, the
    -- fresh cur kept as cur (new id) when there was none, else closed into the
    -- list (stop, members' left and packing added). Matched without the id; a
    -- closed cur by its start. d.n counts down by what is taken out.
    local function Bare(r)
        local id = r.id
        r.id = nil
        local s = XV.Serialize(r)
        r.id = id
        return s
    end
    local drop, starts, n = {}, {}, 0
    for _, r in ipairs(type(fresh.list) == "table" and fresh.list or {}) do
        if type(r) == "table" then drop[Bare(r)] = (drop[Bare(r)] or 0) + 1 end
    end
    local cur = type(fresh.cur) == "table" and fresh.cur or nil
    if cur and type(d.cur) == "table" and Bare(d.cur) == Bare(cur) then
        d.cur = nil
        n = n + 1
    elseif cur and cur.start then
        starts[cur.start] = true
    end
    if type(d.list) == "table" then
        local keep = {}
        for _, r in ipairs(d.list) do
            local b = type(r) == "table" and Bare(r)
            if b and (drop[b] or 0) > 0 then
                drop[b] = drop[b] - 1
                n = n + 1
            elseif b and r.packed and starts[r.start] then
                starts[r.start] = nil
                n = n + 1
            else
                keep[#keep + 1] = r
            end
        end
        d.list = keep
    end
    if n > 0 and type(d.n) == "number" then d.n = d.n - n end
    return XV.Serialize(d)
end

-- `text` (an unpacked store) without the records of `fresh` (what an older
-- version gathered into a fresh store while it was parked, then merged back).
-- Packed stores by character and record; groups (NEWER) by its own merge.
function XV.WithoutMerged(key, text, freshText)
    local d, fresh = XV.Parse(text), XV.Parse(freshText)
    if NEWER[key] and type(d) == "table" and type(fresh) == "table" then return WithoutMergedGroups(d, fresh) end
    if type(d) ~= "table" or type(fresh) ~= "table" or not PACKED[key] then return text end
    for name, f in pairs(fresh) do
        local c = d[name]
        if type(c) == "table" and type(f) == "table" then
            for _, kind in ipairs(PACKED[key]) do
                local drop = {}
                for _, r in ipairs(type(f[kind.live]) == "table" and f[kind.live] or {}) do drop[XV.Serialize(r)] = true end
                if next(drop) and type(c[kind.live]) == "table" then
                    local keep = {}
                    for _, r in ipairs(c[kind.live]) do if not drop[XV.Serialize(r)] then keep[#keep + 1] = r end end
                    c[kind.live] = keep
                end
            end
        end
    end
    return XV.Serialize(d)
end

---------------------------------------------------------------------------
-- Loading the files as the game does: a file that errors is reported and
-- the next one still loads; an event handler that errors does not stop the
-- other frames.
---------------------------------------------------------------------------
XV.errors = {}
local function Note(where, err) XV.errors[#XV.errors + 1] = where .. ": " .. tostring(err) end

function XV.LoadFiles(files)
    local ns = {}
    for _, f in ipairs(files) do
        local chunk, err = loadfile(f.path)
        if not chunk then Note("load " .. f.name, err)
        else
            local ok, e = pcall(chunk, ADDON_NAME, ns)
            if not ok then Note("run " .. f.name, e) end
        end
    end
    MOCK.ns = ns
    return ns
end

function XV.Fire(event, ...)
    for frame, events in pairs(MOCK.events) do
        local want = events[event]
        if want == true or (type(want) == "table" and want[(...)]) then
            local ok, e = pcall(frame.Fire, frame, "OnEvent", event, ...)
            if not ok then Note(event, e) end
        end
    end
end

local function Try(what, fn, ...)
    local ok, e = pcall(fn, ...)
    if not ok then Note(what, e) end
    return ok
end
XV.Try = Try

---------------------------------------------------------------------------
-- One session: o = { files, db (text), archive (text), version, iface,
-- windows = true (open every page), settle = true (until the background work is done) }.
---------------------------------------------------------------------------
XV.SETTLE_TICKS = 100   -- 0.1 s each: 10 s more of play, the same in every settled session
function XV.Session(o)
    MOCK.iface = o.iface or 11509
    MOCK.metadata = { Version = o.version }
    XV.views = o.views
    -- Texture files added since the game started: a /reload does not see them.
    if o.noMedia then
        for _, f in ipairs({ "Glyphs.tga", "Hatch.tga", "Shadow.tga" }) do
            MOCK.missingFiles["Interface\\AddOns\\" .. ADDON_NAME .. "\\media\\textures\\" .. f] = true
        end
    end
    TALODDB = XV.Parse(o.db)
    local before = {}
    for _, e in ipairs(type(TALODDB) == "table" and type(TALODDB.errorLog) == "table" and TALODDB.errorLog or {}) do
        before[tostring(e.message)] = e.count or 1
    end
    _G[ADDON_NAME .. "ArchiveDB"] = XV.Parse(o.archive)
    -- o.surname: a Forever character's surname (the game gives it as UnitName's second value).
    MOCK.units.player = { exists = true, guid = o.guid or "Player-1-0001", name = o.playerName or "Tester", realm = o.surname,
        level = 20, faction = "Alliance" }
    -- o.blind: Forever with neither surname nor realm readable all session.
    local realmName = GetRealmName
    if o.blind then GetRealmName = function() return nil end end
    MOCK.SetGuild()
    MOCK.inGuild = true
    -- o.setup: Lua run before the addon loads (what the character wears and carries).
    if o.setup then assert(loadstring(o.setup))() end
    local ns = XV.LoadFiles(o.files)
    XV.Fire("ADDON_LOADED", ADDON_NAME)
    Try("tick", MOCK.Tick, 0.3)
    XV.Fire("PLAYER_ENTERING_WORLD")
    for _ = 1, 12 do Try("tick", MOCK.Tick, 0.5) end
    Try("timers", MOCK.RunTimers)
    if o.windows then XV.OpenAll(ns) end
    for _ = 1, 4 do Try("tick", MOCK.Tick, 0.5) end
    -- o.settle: play on until the background work after login is done (packing
    -- included), for the same game time in every settled session. What a session
    -- adds up per second played (guild chat watched: chatWatch) is compared between
    -- an old and a new session, so a version with more background work after login
    -- must not play a longer session than the other.
    if o.settle then
        for _ = 1, XV.SETTLE_TICKS do Try("tick", MOCK.Tick, 0.1) end
        if ns.Data and ns.Data.Busy and ns.Data.Busy() then
            Note("settle", "background work still running after " .. XV.SETTLE_TICKS / 10 .. " s of play")
        end
    end
    XV.Fire("PLAYER_LOGOUT")
    GetRealmName = realmName
    -- Errors this session caught (the saved log may hold an earlier one's).
    local log = type(TALODDB) == "table" and TALODDB.errorLog or {}
    for _, e in ipairs(type(log) == "table" and log or {}) do
        if (e.count or 1) > (before[tostring(e.message)] or 0) then Note("caught", e.stack or e.message) end
    end
    local stores = {}
    for _, def in ipairs(ns.Store and ns.Store.DEFS or {}) do stores[#stores + 1] = def.key end
    -- The character's gear records: "snapshots,ledger,acquired".
    local gear
    if ns.Gear and ns.Gear.Stats then
        local ok, s, l, a = pcall(ns.Gear.Stats)
        if ok then gear = s .. "," .. l .. "," .. a end
    end
    return {
        stores = stores,
        db = XV.SerializeTop(TALODDB),
        archive = XV.Serialize(_G[ADDON_NAME .. "ArchiveDB"]),
        errors = XV.errors,
        windows = XV.opened or {},
        gear = gear,
    }
end

-- Every page (and in a version with tabs in its page list, every tab and
-- view), Settings, and the floating pieces that are built at login.
function XV.OpenAll(ns)
    local Nav = ns.Nav
    XV.opened = {}
    local function Opened(name, ok) XV.opened[#XV.opened + 1] = name .. (ok and "" or " FAILED") end
    if Nav and Nav.Pages then
        for _, page in ipairs(Nav.Pages()) do
            local ok = Try("open " .. page.key, function() assert(Nav.Open(page.key), "Nav.Open false") end)
            Opened(page.key, ok)
            -- A version without tabs in its page list: each module's views
            -- (o.views[module] = { view keys }, read from its source).
            local mod = page.module and ns[page.module]
            if not Nav.Go and mod and mod.Show then
                for _, view in ipairs(XV.views and XV.views[page.module] or {}) do
                    Opened(page.key .. "/" .. view, Try("show " .. page.module .. " " .. view, mod.Show, view))
                end
            end
            if Nav.Go then
                for _, tab in ipairs(page.tabs or {}) do
                    if type(tab) == "table" and tab.key then
                        Opened(page.key .. "/" .. tab.key, Try("go " .. page.key .. "/" .. tab.key, Nav.Go, page.key, tab.key))
                        for _, v in ipairs(tab.views or {}) do
                            Try("go " .. page.key .. "/" .. tab.key .. "#" .. v, Nav.Go, page.key, tab.key, v)
                        end
                    end
                end
            end
        end
        if Nav.CloseAll then Try("close", Nav.CloseAll) end
    end
    if ns.Options and ns.Options.Open then Opened("options", Try("options", ns.Options.Open)) end
    Opened("panel", _G[ADDON_NAME .. "Panel"] ~= nil)
end
