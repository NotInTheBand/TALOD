-- TALOD - Store: the save-file handler.
--
-- Every store in the saved data (a top-level key of the saved variable) is
-- defined in DEFS below, in one list: how it is keyed (scope), its version
-- and the migrations up to it, a check run at every login that moves
-- unusable entries to the quarantine (instead of letting them break a
-- window), and how its entries name the character that gathered them.
-- Main calls Store.Load() after the defaults are merged and before any
-- module starts.
--
-- Characters: every character of the account gets a small number in
-- TALODDB.chars ({ ids = { [Name-Realm] = n }, names = { [n] = Name-Realm },
-- info = { [n] = { class, race, faction, realm, level, full, first, last } }, n }).
-- Account-wide logs carry that number as `c` on each entry (a field of its
-- own in string records), so a view can show the account or one character.
-- Entries from before this have no `c`: unknown, never guessed, except where
-- another record names the character (fishing sessions; your own Audit looks).
--
-- Tamper seal: the data that leaves this client for officers (recruiting,
-- play time, profession ranks) is sealed at logout: a checksum of it mixed
-- with a salt kept in the file and, when the game gives it, the account's
-- BattleTag. At the next login, data that no longer matches its seal was
-- changed outside the game: the seal is marked "edited" for SEAL_KEEP days
-- and officers are told along with what is shared (GuildSync A2). This is a
-- deterrent, not security: the method is in this file and anyone who reads
-- it can forge a seal. It stops a hand edit of the saved file, and a file
-- copied from another account (another BattleTag). Receivers never trust a
-- seal on its own: GuildSync checks what is possible, Audit compares with
-- the server's figures.
--
-- Legacy: saved data from another version is either brought up to date or
-- cleared, never left half-read (see "Legacy" below): retired keys
-- (RETIRED), keys no code declares any more (only when an older version
-- saved the file), settings whose shape changed, stores older than their
-- `floor` or whose migration failed, and stores saved by a newer version
-- (parked untouched until a version that reads them is back).
--
-- TALODDB.store = { v = { [key] = version }, addon = version that saved the
-- file, salt, seals = { [name] = { h, t, bt, v, from } }, edited = { [name] = { t } },
-- since = { [name] = time of the first seal }, quarantine = { { t, key, path,
-- reason, value, ver } }, cleaned = { { t, id, n, auto, c } } (Cleanup.lua's
-- runs, newest last), legacy = { { t, key, what, from, to } } (newest last),
-- parked = { [key] = { v, data, t, ver } } (stores a newer version saved),
-- plus kept copies [key .. "#older" / "#failed" .. n] (what an older version
-- gathered meanwhile, a store whose update failed): at most MAX_KEPT per
-- store; only past that is the oldest copy dropped (noted in /talod data).
-- The parked store itself ([key]) is never dropped. }.

local ADDON_NAME, ns = ...
local S = ns.Secret

local Store = {}
ns.Store = Store

local MAX_QUARANTINE = 200
local KEEP_VALUE = 4000        -- characters of a quarantined value kept (bigger: described only)
local BT_WAIT = 60             -- seconds a seal check waits for the BattleTag before it says "unknown"

local function db() return ns.DB() end

local function Num(x) return type(x) == "number" and x == x end      -- not NaN
local function Tab(x) return type(x) == "table" end
local function Str(x) return type(x) == "string" end

---------------------------------------------------------------------------
-- Checksums
---------------------------------------------------------------------------
-- A value as text, the same every time for the same content: keys sorted,
-- strings with their length (no separator can be faked), numbers that are
-- not whole rounded to 4 decimals (the saved file keeps fewer digits than
-- memory, and a seal must survive the round trip).
local TYPE_ORDER = { number = 1, string = 2, boolean = 3 }
local function KeyLess(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return (TYPE_ORDER[ta] or 9) < (TYPE_ORDER[tb] or 9) end
    if ta == "number" or ta == "string" then return a < b end
    return tostring(a) < tostring(b)
end

local floor, format = math.floor, string.format
local putYield, putCount = false, 0     -- a background digest pauses every PUT_STEP values
local PUT_STEP = 1000      -- the text is the same whatever the pause points

local function NumberText(v)
    if v ~= v then return "nan" end
    if v == floor(v) then return (v > -1e14 and v < 1e14) and tostring(v) or format("%.0f", v) end
    return format("%.4f", v)
end
Store.NumberText = NumberText

local function Put(buf, v, depth)
    if putYield then
        putCount = putCount + 1
        if putCount >= PUT_STEP then putCount = 0 coroutine.yield() end
    end
    local t = type(v)
    if t == "table" then
        if depth > 16 then buf[#buf + 1] = "{..}" return end
        local keys, n, kind, mixed = {}, 0, nil, false
        for k in pairs(v) do
            n = n + 1
            keys[n] = k
            local tk = type(k)
            if kind == nil then kind = tk elseif tk ~= kind then mixed = true end
            -- A background digest walks its own copy: it may pause mid-walk.
            if putYield and n % PUT_STEP == 0 then coroutine.yield() end
        end
        -- All strings or all numbers (nearly always): the built-in order is
        -- KeyLess's, without a Lua call per comparison. A big table's keys in a
        -- background digest are sorted in pieces (the same order: keys are unique).
        local less = (mixed or (kind ~= "string" and kind ~= "number")) and KeyLess or nil
        if putYield and n > PUT_STEP and ns.Utils and ns.Utils.SortPieces then
            keys = ns.Utils.SortPieces(keys, coroutine.yield, less)
        else
            table.sort(keys, less)
        end
        buf[#buf + 1] = "{"
        for _, k in ipairs(keys) do
            Put(buf, k, depth + 1)
            buf[#buf + 1] = "="
            Put(buf, v[k], depth + 1)
            buf[#buf + 1] = ";"
        end
        buf[#buf + 1] = "}"
    elseif t == "number" then
        buf[#buf + 1] = NumberText(v)
    elseif t == "string" then
        buf[#buf + 1] = #v .. ":" .. v
    elseif t == "boolean" then
        buf[#buf + 1] = v and "T" or "F"
    else
        buf[#buf + 1] = "?"
    end
end

function Store.Serialize(v)
    local buf = {}
    Put(buf, v, 0)
    return table.concat(buf)
end

-- The value a Store.Serialize text holds (a kept copy set aside whole).
-- Numbers come back as written (not whole ones to 4 decimals); a cut-off
-- table ("{..}"), a NaN or an unknown type is an error.
function Store.Deserialize(s)
    if type(s) ~= "string" then error("not a text", 0) end
    local pos, sub, n = 1, string.sub, #s
    local Value
    Value = function()
        local c = sub(s, pos, pos)
        if c == "{" then
            if sub(s, pos, pos + 3) == "{..}" then error("a table cut off", 0) end
            pos = pos + 1
            local t = {}
            while sub(s, pos, pos) ~= "}" do
                if pos > n then error("a table that does not end", 0) end
                local k = Value()
                if sub(s, pos, pos) ~= "=" then error("no = at " .. pos, 0) end
                pos = pos + 1
                local v = Value()
                if sub(s, pos, pos) ~= ";" then error("no ; at " .. pos, 0) end
                pos = pos + 1
                if k == nil then error("a key that is nil", 0) end
                t[k] = v
            end
            pos = pos + 1
            return t
        elseif c == "T" then pos = pos + 1 return true
        elseif c == "F" then pos = pos + 1 return false
        end
        local len = s:match("^(%d+):", pos)
        if len then
            local from = pos + #len + 1
            pos = from + tonumber(len)
            if pos - 1 > n then error("a text cut off", 0) end
            return sub(s, from, pos - 1)
        end
        local num = s:match("^%-?[%d%.]+[eE]?[%+%-]?%d*", pos)
        local v = num and tonumber(num)
        if not v then error("an unknown value at " .. pos, 0) end
        pos = pos + #num
        return v
    end
    local v = Value()
    if pos ~= n + 1 then error("text after the value", 0) end
    return v
end

-- Two polynomial checksums over the bytes, each below 2^32 (every product
-- stays exact in a double).
local M1, M2 = 4294967291, 4294967279
-- Login hashes megabytes (every recruit): eight bytes per read, and two
-- bytes folded before each modulo. The value is the same as one byte at a
-- time (h < 2^32, so h * 263^2 + ... < 2^49 stays exact).
local P1, P2 = 257 * 257, 263 * 263
local function Hash(s, h1, h2)
    h1, h2 = h1 or 2166136261, h2 or 1540483477
    local byte = string.byte
    local n = #s
    local i = 1
    while i + 7 <= n do
        local a, b, c, d, e, f, g, h = byte(s, i, i + 7)
        h1 = (h1 * P1 + (a + 1) * 257 + b + 1) % M1
        h2 = (h2 * P2 + (a * 7 + 3) * 263 + b * 7 + 3) % M2
        h1 = (h1 * P1 + (c + 1) * 257 + d + 1) % M1
        h2 = (h2 * P2 + (c * 7 + 3) * 263 + d * 7 + 3) % M2
        h1 = (h1 * P1 + (e + 1) * 257 + f + 1) % M1
        h2 = (h2 * P2 + (e * 7 + 3) * 263 + f * 7 + 3) % M2
        h1 = (h1 * P1 + (g + 1) * 257 + h + 1) % M1
        h2 = (h2 * P2 + (g * 7 + 3) * 263 + h * 7 + 3) % M2
        i = i + 8
    end
    for j = i, n do
        local b = byte(s, j)
        h1 = (h1 * 257 + b + 1) % M1
        h2 = (h2 * 263 + b * 7 + 3) % M2
    end
    return h1, h2
end
Store.Hash = Hash

function Store.Digest(v)
    return string.format("%08x%08x", Hash(Store.Serialize(v)))
end

---------------------------------------------------------------------------
-- Packed values
---------------------------------------------------------------------------
-- Every Lua table costs memory of its own (about 60 bytes, plus 40 per
-- field rounded up to a power of two), and the whole saved file sits in
-- memory while you play. Records that are read far more than they are
-- written are kept as one string instead. Each value is tagged: "" nil,
-- "T" / "F" a boolean, "n<number>", "s<text>" with the separators escaped
-- (%XX), so any value comes back exactly. "@" is escaped too (since 0.33.1):
-- it marks an ordered map, and an unescaped "@d2" in a text (a mail subject)
-- looked like a dictionary place to the clean-up. Older texts with a plain
-- "@" still read back (Unesc only undoes %XX).
local SEPARATORS = "[%%|;~,:#@]"
local function Esc(s) return (s:gsub(SEPARATORS, function(c) return string.format("%%%02X", c:byte()) end)) end
-- Packed logs are read by the thousand in one window build: most values hold
-- no escape at all (plain find, no new string), and the rest look the code
-- up in a table instead of calling a function per match.
local UNESC = {}
for i = 0, 255 do
    local h = string.format("%02X", i)
    UNESC[h], UNESC[h:lower()] = string.char(i), string.char(i)
end
local function Unesc(s)
    if not s:find("%", 1, true) then return s end
    return (s:gsub("%%(%x%x)", UNESC))
end
Store.Unesc = Unesc

local B_S, B_N, B_T, B_F = ("s"):byte(), ("n"):byte(), ("T"):byte(), ("F"):byte()

function Store.PackValue(v)
    local t = type(v)
    if v == nil then return "" end
    if t == "boolean" then return v and "T" or "F" end
    if t == "number" then return (v == v and v ~= math.huge and v ~= -math.huge) and ("n" .. tostring(v)) or "" end
    if t == "string" then return "s" .. Esc(v) end
    return nil      -- a table or anything else: not packable
end

function Store.UnpackValue(s)
    local tag = s:byte(1)
    if tag == B_S then return Unesc(s:sub(2)) end
    if tag == B_N then return tonumber(s:sub(2)) end
    if tag == B_T then return true end
    if tag == B_F then return false end
    return nil
end

-- values[1..n] joined by `sep` (one of | ; ~ , :), or nil when one cannot be packed.
function Store.PackList(values, n, sep)
    local parts = {}
    for i = 1, n do
        local p = Store.PackValue(values[i])
        if not p then return nil end
        parts[i] = p
    end
    return table.concat(parts, sep)
end

-- The raw fields of a packed list (still tagged), in order.
function Store.SplitList(s, sep)
    local out, n, pos = {}, 0, 1
    while true do
        local i = s:find(sep, pos, true)
        n = n + 1
        if not i then out[n] = s:sub(pos) return out end
        out[n] = s:sub(pos, i - 1)
        pos = i + 1
    end
end

---------------------------------------------------------------------------
-- Packed records (economy log, gear snapshots / ledger / sources)
---------------------------------------------------------------------------
-- One record = its kind's fixed fields in order, then every other field as
-- one tree (empty when there is none), joined by "|". A field is a packed
-- value (above), "d<i>" (the i-th text of the owner's dictionary: one item
-- link is written thousands of times), a table "#" items "~" (items joined
-- by ",": a list's values in order, then "key:value" for the rest, keys
-- sorted) or, for a map with known keys, "@" + values in a fixed key order
-- joined by ";". Escaped texts hold none of these marks, so every split is
-- a plain find. A new field goes before the tree, at the end of its kind's
-- list. Numbers are written as tostring writes them when that reads back
-- exactly, else with 17 digits: tostring keeps 14, the saved file keeps 17,
-- and packing must not change a value.
local MAX_DEPTH = 8
local function IsLink(s) return s:byte(1) == 124 and s:byte(2) == 99 and s:find("|H", 3, true) ~= nil end

local function NumText(v)
    local s = tostring(v)
    if tonumber(s) ~= v then s = format("%.17g", v) end
    return s
end

local Tree
local function Token(v, intern, depth)
    local t = type(v)
    if v == nil then return "" end
    if t == "boolean" then return v and "T" or "F" end
    if t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return nil end
        return "n" .. NumText(v)
    end
    if t == "string" then
        if intern and IsLink(v) then
            local i = intern(v)
            if i then return "d" .. i end
        end
        return "s" .. Esc(v)
    end
    if t == "table" then return Tree(v, intern, depth + 1) end
    return nil
end

local function KeyToken(k)
    local t = type(k)
    if t == "string" then return "s" .. Esc(k) end
    if t == "number" then return (k == k and k ~= math.huge and k ~= -math.huge) and ("n" .. NumText(k)) or nil end
    if t == "boolean" then return k and "T" or "F" end
    return nil
end

Tree = function(v, intern, depth)
    if depth > MAX_DEPTH then return nil end
    local parts, n = {}, 0
    while v[n + 1] ~= nil do
        n = n + 1
        local tok = Token(v[n], intern, depth)
        if not tok then return nil end
        parts[n] = tok
    end
    local keys = {}
    for k in pairs(v) do
        if not (type(k) == "number" and k >= 1 and k <= n and k == floor(k)) then keys[#keys + 1] = k end
    end
    if #keys > 1 then table.sort(keys, KeyLess) end
    for _, k in ipairs(keys) do
        local kt, vt = KeyToken(k), Token(v[k], intern, depth)
        if not kt or not vt then return nil end
        parts[#parts + 1] = kt .. ":" .. vt
    end
    return "#" .. table.concat(parts, ",") .. "~"
end

local B_D, B_HASH, B_AT, B_TILDE, B_COLON, B_COMMA = ("d"):byte(), ("#"):byte(), ("@"):byte(), ("~"):byte(), (":"):byte(), (",")
    :byte()

local function Untoken(tok, dict)
    if tok == "" then return nil end
    if tok:byte(1) == B_D then
        local text = dict and dict[tonumber(tok:sub(2))]
        if type(text) ~= "string" then error("no dictionary text " .. tok, 0) end
        return text
    end
    return Store.UnpackValue(tok)
end

-- A value starting at i: the value and the position after it.
local function Parse(s, i, dict)
    if s:byte(i) == B_HASH then
        local t, n = {}, 0
        i = i + 1
        if s:byte(i) == B_TILDE then return t, i + 1 end
        while true do
            local v
            v, i = Parse(s, i, dict)
            if s:byte(i) == B_COLON then
                local k = v
                v, i = Parse(s, i + 1, dict)
                if k == nil then error("a key that is nil", 0) end
                t[k] = v
            else
                n = n + 1
                t[n] = v
            end
            local c = s:byte(i)
            if c == B_COMMA then i = i + 1
            elseif c == B_TILDE then return t, i + 1
            else error("a table that does not end", 0) end
        end
    end
    local j = s:find("[~,:|;]", i) or (#s + 1)
    return Untoken(s:sub(i, j - 1), dict), j
end

local function Field(f, order, dict)
    local c = f:byte(1)
    if c == B_HASH then
        local v, j = Parse(f, 1, dict)
        if j ~= #f + 1 then error("text after a table", 0) end
        return v
    end
    if c == B_AT and order then
        local out, i = {}, 0
        for tok in (f:sub(2) .. ";"):gmatch("([^;]*);") do
            i = i + 1
            local key = order[i]
            if key == nil then error("more values than keys", 0) end
            out[key] = Untoken(tok, dict)
        end
        return out
    end
    return Untoken(f, dict)
end

-- A map with keys from `order` only and plain values, as "@v1;v2;..." (nil
-- when it does not fit: it then goes as a tree).
local function Ordered(map, order, set, intern)
    if type(map) ~= "table" then return nil end
    for k, v in pairs(map) do
        if not set[k] or type(v) == "table" then return nil end
    end
    local parts, last = {}, 0
    for i, k in ipairs(order) do
        local tok = Token(map[k], intern, 0)
        if not tok then return nil end
        parts[i] = tok
        if tok ~= "" then last = i end
    end
    return "@" .. table.concat(parts, ";", 1, last)
end

-- spec = { fields = { key, ... }, maps = { [key] = { key order } } } (sets
-- are added here once). Returns the string, or nil when the record cannot be
-- written exactly (a NaN, a function, a key that is a table): it then stays
-- a table.
local function Spec(spec)
    if spec.sets then return spec end
    spec.sets, spec.known = {}, {}
    for _, k in ipairs(spec.fields) do spec.known[k] = true end
    for key, order in pairs(spec.maps or {}) do
        local set = {}
        for _, k in ipairs(order) do set[k] = true end
        spec.sets[key] = set
    end
    return spec
end

function Store.PackRecord(rec, spec, intern)
    if type(rec) ~= "table" then return nil end
    spec = Spec(spec)
    local parts, fields = {}, spec.fields
    for i, k in ipairs(fields) do
        local v, tok = rec[k], nil
        if spec.sets[k] then tok = Ordered(v, spec.maps[k], spec.sets[k], intern) end
        tok = tok or Token(v, intern, 0)
        if not tok then return nil end
        parts[i] = tok
    end
    local rest
    for k, v in pairs(rec) do
        if not spec.known[k] then rest = rest or {} rest[k] = v end
    end
    local tok = ""
    if rest then
        tok = Tree(rest, intern, 1)
        if not tok then return nil end
    end
    parts[#fields + 1] = tok
    return table.concat(parts, "|")
end

-- The record a packed string holds, or nil and why when it cannot be read.
function Store.UnpackRecord(s, spec, dict)
    if type(s) ~= "string" then return nil, "not a text" end
    spec = Spec(spec)
    local ok, out = pcall(function()
        local f = Store.SplitList(s, "|")
        local fields = spec.fields
        if #f < #fields + 1 then error("too few fields", 0) end
        local rec = {}
        for i, k in ipairs(fields) do rec[k] = Field(f[i], spec.maps and spec.maps[k], dict) end
        local rest = f[#f]
        if rest ~= "" then
            local more = Field(rest, nil, dict)
            if type(more) ~= "table" then error("the last field is not a table", 0) end
            for k, v in pairs(more) do rec[k] = v end
        end
        return rec
    end)
    if ok then return out end
    return nil, out
end

-- Some fields of a packed record without the rest (a list showing a few
-- fields of many records). plan = Store.FieldPlan(spec, names, raw): `names`
-- decoded, `raw` kept as their packed text. UnpackFields returns a table
-- with those fields, or nil when the record has fewer fields than its kind.
function Store.FieldPlan(spec, names, raw)
    spec = Spec(spec)
    local plan = { n = #spec.fields }
    for i, k in ipairs(spec.fields) do
        for _, x in ipairs(names or {}) do if x == k then plan[i] = { k, false, spec.maps and spec.maps[k] } end end
        for _, x in ipairs(raw or {}) do if x == k then plan[i] = { k, true } end end
    end
    return plan
end

-- One shared function under the pcall (no closure made per record: a page's first open unpacks
-- thousands). nil when a field is missing.
local find, sub = string.find, string.sub
local function UnpackInto(s, plan, dict)
    local rec, pos = {}, 1
    for i = 1, plan.n do
        local bar = find(s, "|", pos, true)
        if not bar then return nil end
        local p = plan[i]
        if p then
            local text = sub(s, pos, bar - 1)
            if p[2] then rec[p[1]] = text else rec[p[1]] = Field(text, p[3], dict) end
        end
        pos = bar + 1
    end
    return rec
end

function Store.UnpackFields(s, plan, dict)
    if type(s) ~= "string" then return nil end
    local ok, rec = pcall(UnpackInto, s, plan, dict)
    if ok then return rec end
    return nil
end

-- The first field of a packed record (its time) without a decode.
function Store.RecordTime(s)
    if type(s) ~= "string" then return nil end
    return tonumber(s:match("^n([^|]*)"))
end

-- A per-owner dictionary of texts (item links): `list` is saved, append
-- only (a packed record points at a place in it); the index is rebuilt from
-- it per session. Returns intern(text) -> place.
local dictIndex = setmetatable({}, { __mode = "k" })
-- step (optional): called every 128 texts (a background packing job: Data.Step), so a
-- dictionary of a thousand links is not one stretch. The index is kept only once whole.
local function DictIndex(list, step)
    local index = dictIndex[list]
    if not index then
        index = {}
        for i, text in ipairs(list) do
            if type(text) == "string" and index[text] == nil then index[text] = i end
            if step and i % 128 == 0 then step() end
        end
        dictIndex[list] = index
    end
    return index
end

-- The field a value is written as (a lookup: nothing is added to the
-- dictionary), to find records by one field without a decode.
function Store.FieldToken(v, list)
    if type(v) == "string" and list and IsLink(v) then
        local i = DictIndex(list)[v]
        if i then return "d" .. i end
    end
    return Token(v, nil, 0)
end

function Store.Interner(list, step)
    local index = DictIndex(list, step)
    return function(text)
        local i = index[text]
        if not i then
            i = #list + 1
            list[i] = text
            index[text] = i
        end
        return i
    end
end

-- Rewrites the dictionary to the texts the packed records still use (older
-- records were trimmed): every string of `lists` is renumbered in place and
-- the new dictionary is returned. A "d<n>" right after a mark is always a
-- dictionary place (an escaped text holds no mark); "@" counts only at the
-- start of a field (an ordered map), since texts packed before 0.33.1 may
-- hold a plain "@" ("meet @d2"), never right after "|" (a text starts "s").
-- `share`: leave it all alone (nil) while more than this share of the
-- dictionary is still used.
function Store.CompactDict(lists, old, share)
    local used, order = {}, {}
    for _, list in ipairs(lists) do
        for _, s in ipairs(list) do
            if type(s) == "string" then
                for i in ("|" .. s):gmatch("[|#,:;]@?d(%d+)") do
                    i = tonumber(i)
                    if not used[i] then used[i] = true order[#order + 1] = i end
                end
            end
        end
    end
    if share and #order > #old * share then return nil end
    table.sort(order)
    local new, map = {}, {}
    for n, i in ipairs(order) do new[n] = old[i] map[tostring(i)] = tostring(n) end
    for _, list in ipairs(lists) do
        for j, s in ipairs(list) do
            if type(s) == "string" then
                local out = ("|" .. s):gsub("([|#,:;]@?)d(%d+)", function(mark, i) return mark .. "d" .. (map[i] or i) end)
                list[j] = out:sub(2)
            end
        end
    end
    dictIndex[old] = nil
    return new
end

---------------------------------------------------------------------------
-- Characters
---------------------------------------------------------------------------
local function Chars()
    local c = db().chars
    if not Tab(c) then c = {} db().chars = c end
    c.ids = Tab(c.ids) and c.ids or {}
    c.names = Tab(c.names) and c.names or {}
    c.info = Tab(c.info) and c.info or {}
    c.n = Num(c.n) and c.n or 0
    return c
end

-- Forever keys. UnitName("player") there gives the first name and the
-- surname; before 0.32.0 the key was "First-Realm", so two characters of
-- the account with one first name on one realm shared one key (and every
-- per-character store). Now each character gets "First Surname-Realm",
-- except a character that already has data under its old key: it keeps
-- that key (nothing moves, and an older version, which still builds
-- "First-Realm", finds the same data). Who owns an old key is decided once
-- and kept in chars.own[old key] = "First Surname-Realm". When the saved
-- data shows two different characters wrote under one old key (two full
-- names for it in the registry, guild play time, your own Audit looks or
-- an owner already recorded), nothing is guessed: the key is listed in
-- chars.shared and left as it was (still shown as its own character, never
-- merged or deleted), and both characters keep their own new keys.
local function NoSpace(x) return (tostring(x or ""):gsub("[%s']", ""):lower()) end

-- The same character: "First Surname-Realm" in any realm spelling.
local function SameChar(a, b)
    if not Str(a) or not Str(b) then return false end
    -- A name holds no hyphen, a realm may ("Azjol-Nerub"): split at the first one.
    local na, ra = a:match("^([^%-]+)%-(.+)$")
    local nb, rb = b:match("^([^%-]+)%-(.+)$")
    if not na or not nb then return a == b end
    return na == nb and NoSpace(ra) == NoSpace(rb)
end

-- Full names ("First Surname-Realm") the saved data links to the old key
-- `short` ("First-Realm"): characters that may have written under it.
local function Claimants(short)
    local first, realm = short:match("^([^%-]+)%-(.+)$")
    local out = {}
    if not first then return out end
    local function Add(full)
        if not Str(full) then return end
        local name, r = full:match("^([^%-]+)%-(.+)$")
        if not name or not name:find(" ", 1, true) or name:match("^(%S+)") ~= first or NoSpace(r) ~= NoSpace(realm) then return end
        for _, f in ipairs(out) do if SameChar(f, full) then return end end
        out[#out + 1] = full
    end
    local c = Chars()
    local id = c.ids[short]
    Add(id and Tab(c.info[id]) and c.info[id].full or nil)
    local mine = db().guildMyNames
    Add(Tab(mine) and mine[short] or nil)
    for full in pairs(Tab(db().guildActivity) and db().guildActivity or {}) do Add(full) end
    local audit = db().audit
    for full, rec in pairs(Tab(audit) and Tab(audit.chars) and audit.chars or {}) do
        if Tab(rec) and rec.own then Add(full) end
    end
    return out
end
Store.Claimants = Claimants

local function MarkShared(c, short, names)
    c.shared = Tab(c.shared) and c.shared or {}
    local rec = Tab(c.shared[short]) and c.shared[short] or { t = time(), names = {} }
    rec.names = Tab(rec.names) and rec.names or {}
    for _, full in ipairs(names) do
        local known = false
        for _, f in ipairs(rec.names) do if SameChar(f, full) then known = true end end
        if not known then rec.names[#rec.names + 1] = full end
    end
    local fresh = c.shared[short] == nil
    c.shared[short] = rec
    if fresh then
        ns.Print("two characters named " .. tostring(short:match("^[^%-]+")) .. " shared one saved record before this version. "
            .. "It is kept as it was, not merged; each character now keeps its own (" .. ns.Cmd.Text("data") .. ").")
    end
end

-- The key for this character (first, surname, realm as the game gives them).
local function KeyFor(first, surname, realm)
    local short = realm and (first .. "-" .. realm) or first
    if not (ns.IS_FOREVER and Str(surname) and surname ~= "" and realm and NoSpace(surname) ~= NoSpace(realm)) then return short end
    local unique = first .. " " .. surname .. "-" .. realm
    local c = Chars()
    if c.ids[unique] then return unique end
    if not c.ids[short] then return unique end              -- a character new to this file
    if Tab(c.shared) and c.shared[short] then return unique end
    c.own = Tab(c.own) and c.own or {}
    local owner = c.own[short]
    local claim = Claimants(short)
    local mine, others = false, {}
    for _, full in ipairs(claim) do
        local own = c.ids[(full:match("^(.+)%-[^%-]+$") or full) .. "-" .. realm]
        if SameChar(full, unique) then mine = true
        -- A character that already has its own key was judged at its own
        -- login (new then, or flagged): what it gathered since (play time,
        -- looks) is no sign it wrote under the old key.
        elseif not own and not (Str(owner) and SameChar(full, owner)) then others[#others + 1] = full end
    end
    if Str(owner) then
        if SameChar(owner, unique) and #others == 0 then return short end
        if SameChar(owner, unique) or mine or #others > 0 then
            -- The owner and another character both wrote under it.
            others[#others + 1] = owner
            if not SameChar(owner, unique) then others[#others + 1] = unique end
            MarkShared(c, short, others)
            return unique
        end
        return unique                                        -- a new character with the same first name
    end
    if #others == 0 then
        c.own[short] = unique
        return short
    end
    if mine or #others > 1 then
        if mine then others[#others + 1] = unique end
        MarkShared(c, short, others)
        return unique
    end
    c.own[short] = others[1]                                 -- the one character it belongs to; this one is new
    return unique
end

-- This character's realm as GetRealmName gives it ("Some Realm"), or nil
-- while it cannot be told. The game can give an empty realm, at login or
-- for a whole session (Forever): saved as "", every realm-faction key was
-- "-Alliance" (prices, ladders, bids, full scans, listings) and every name
-- lost its realm. Never "" then; asked in this order:
-- 1. GetRealmName;
-- 2. a character on record from the same server: the GUID ("Player-<server>-<id>")
--    names the server, and a character's record keeps its GUID and realm;
-- 3. GetNormalizedRealmName ("SomeRealm"), when a realm on record reads the
--    same without spaces and hyphens (that one's spelling is kept: keys
--    written in other sessions use it).
-- Found once a session (a realm never changes while you play); while
-- nothing answers, asked again at most once a second (hot paths ask).
local realmNow, realmTry
local function NoSpace(r) return (tostring(r):gsub("[%s%-]", "")) end
local function ServerOf(guid) return type(guid) == "string" and guid:match("^Player%-(%d+)%-") or nil end
Store.ServerOf = ServerOf

-- A realm on record for this GUID's server, else nil.
function Store.RealmOfServer(server)
    local c = server and db() and db().chars
    if not (Tab(c) and Tab(c.info)) then return nil end
    for _, info in pairs(c.info) do
        if Tab(info) and Str(info.realm) and info.realm ~= "" and ServerOf(info.guid) == server then return info.realm end
    end
    return nil
end

function Store.Realm()
    if realmNow then return realmNow end
    local now = type(GetTime) == "function" and GetTime() or 0
    if realmTry and now >= realmTry and now - realmTry < 1 then return nil end
    local r = S.Call(GetRealmName)
    if not (Str(r) and r ~= "") then
        r = Store.RealmOfServer(ServerOf(S.Call(UnitGUID, "player")))
    end
    if not r then
        local norm = GetNormalizedRealmName and S.Call(GetNormalizedRealmName)
        local c = Str(norm) and norm ~= "" and db() and db().chars
        if Tab(c) and Tab(c.info) then
            for _, info in pairs(c.info) do
                if Tab(info) and Str(info.realm) and info.realm ~= "" and NoSpace(info.realm) == NoSpace(norm) then r = info.realm break end
            end
        end
    end
    if r then
        realmNow, realmTry = r, nil
    else
        realmTry = now
    end
    return r
end

local keyCache
-- The game's first name and realm, and the surname (nil while unreadable).
local function PlayerNames()
    local name, surname = S.CallMulti(2, UnitName, "player")
    local realm = Store.Realm()
    if type(name) ~= "string" or name == "" then return nil end
    realm = type(realm) == "string" and realm ~= "" and realm or nil
    surname = S.Value(surname)
    return name, Str(surname) and surname ~= "" and surname or nil, realm
end

-- "Name-Realm" (Forever: see KeyFor): the key every per-character store uses.
-- Forever, surname still unreadable: the short key only while no other
-- character with this first name is on record (Store.Me() explains), else
-- nil. Handing out the short key there put the gold, gear and skills of a
-- second character with the same first name onto the first one's records
-- (and its login balance into his daily total); every caller skips a nil
-- key, so nothing is written until the surname shows.
function Store.CharKey()
    if keyCache then return keyCache end
    local name, surname, realm = PlayerNames()
    if not name then return nil end
    if not db() then return realm and (name .. "-" .. realm) or name end
    local key = KeyFor(name, surname, realm)
    if not ns.IS_FOREVER or surname then
        keyCache = key      -- decided once a session
        return key
    end
    local mine, how = Store.SurnamelessKey(key)
    if how == "self" then keyCache = mine end       -- known by its GUID: decided
    if how == "self" or how == "free" then return mine end
    return nil
end

-- A character's number, created on first use with `create`.
function Store.CharId(name, create)
    if not Str(name) or name == "" or not db() then return nil end
    local c = Chars()
    local id = c.ids[name]
    -- A bare key once placed by its GUID (chars.alias) is that character.
    if not id and Tab(c.alias) and Str(c.alias[name]) then id = c.ids[c.alias[name]] end
    if id or not create then return id end
    c.n = c.n + 1
    id = c.n
    c.ids[name], c.names[id] = id, name
    c.info[id] = { first = time() }
    return id
end

function Store.CharName(id)
    local c = db() and db().chars
    return Tab(c) and Tab(c.names) and c.names[id] or nil
end

local meId, meName
local inWorld          -- GetTime() of PLAYER_ENTERING_WORLD this session
local guessed          -- placed without the surname (none on record with this first name)
local waitSaid         -- the "waiting for the surname" line was printed this session
local loadAt, loadKind, surnameLogged   -- the surname timing line (LogSurname)
-- Another character is playing (tests): everything about "me" is read again.
function Store.ForgetMe()
    meId, meName, keyCache, inWorld, guessed, waitSaid = nil, nil, nil, nil, nil, nil
    realmNow, realmTry = nil, nil
    loadAt, loadKind, surnameLogged = nil, nil, nil
end

-- Forever: how long the surname takes, one line a session in
-- chars.surnameLog (newest last, at most SURNAME_LOG):
-- "<at>|<kind>|<guild>|<secs>". at = entering the world (account clock);
-- kind = login, reload or ? (the game's own flags on that event); guild = y,
-- n or ? when the key is decided; secs = seconds from entering the world to
-- the surname, or none when this character was placed (by its GUID or a
-- short key) before the surname was readable. No names, no GUIDs. Read by /talod probe (Store.SurnameSummary).
local SURNAME_LOG = 20
Store.SURNAME_LOG = SURNAME_LOG
local SURNAME_LINE = "^(%d+)|([%a?]+)|([yn?])|(%w+)$"
local function SurnameLine(s)
    if not Str(s) then return nil end
    local at, kind, guild, secs = s:match(SURNAME_LINE)
    if not at or not (kind == "login" or kind == "reload" or kind == "?") then return nil end
    if secs ~= "none" and not secs:match("^%d+$") then return nil end
    return tonumber(at), kind, guild, secs == "none" and "none" or tonumber(secs)
end
Store.SurnameLine = SurnameLine

-- Forever: is the surname readable yet? The first Store.Me() runs at
-- ADDON_LOADED, and the surname may come later [VERIFY: when Forever's
-- UnitName gives it; /talod probe "Surname at load"]. Until it does, the
-- first name alone cannot tell two characters apart, so which key this
-- character may use is decided by Store.SurnamelessKey: its GUID on a
-- registry entry ("self"), no other character with this first name on record
-- ("free": the short key at world entry), records from before GUIDs were kept
-- that name one character only ("single": that key after SURNAME_WAIT in the
-- world, as 0.34.0 did), else nothing until the surname shows, however long
-- (two different full names, or a name only another source knows: guessing put
-- a namesake's records on the other character's key for good). After
-- SURNAME_WAIT in the world, held back, it says so once in chat.
local SURNAME_WAIT = 60
Store.SURNAME_WAIT = SURNAME_WAIT
local function NameKnown() return not ns.IS_FOREVER or keyCache ~= nil end
local function MyGuid()
    local g = S.Call(UnitGUID, "player")
    return Str(g) and g ~= "" and g or nil
end

-- short: "First-Realm" of this character (surname unreadable). Returns the
-- key and how it was decided: "self" | "free" | "single", or nil (held).
function Store.SurnamelessKey(short)
    local c = db() and db().chars
    if not Tab(c) or not Str(short) then return short, "free" end
    -- Its GUID on a full "First Surname-Realm" entry decides, realm readable or
    -- not. With neither surname nor realm the key was a bare "First": it
    -- matched nothing and became a second number for the same character.
    local guid = MyGuid()
    local bare = short:match("^([^%-]+)")
    if guid and bare then
        local hit, many
        for key, id in pairs(Tab(c.ids) and c.ids or {}) do
            local i = Tab(c.info) and c.info[id]
            if Str(key) and Tab(i) and i.guid == guid and key:sub(1, #bare + 1) == bare .. " " and key:find("-", 1, true) then
                if hit and hit ~= key then many = true end
                hit = hit or key
            end
        end
        if many then return nil end        -- one GUID on two full names: never guessed
        if hit then
            if hit ~= short then
                c.alias = Tab(c.alias) and c.alias or {}
                c.alias[short] = hit
            end
            return hit, "self"
        end
    end
    local first, realm = short:match("^([^%-]+)%-(.+)$")
    if not first then
        -- No realm either: without its GUID, who this is is unknown.
        if ns.IS_FOREVER and not guid then return nil end
        return short, "free"
    end
    local head, tail = first .. " ", "-" .. realm
    local ids, info = Tab(c.ids) and c.ids or {}, Tab(c.info) and c.info or {}
    -- Registry entries for this first name here: the short key and any
    -- "First Surname-Realm" key.
    local entries = {}
    for key, id in pairs(ids) do
        if Str(key) and (key == short or (key:sub(1, #head) == head and key:sub(-#tail) == tail)) then
            entries[#entries + 1] = { key = key, info = Tab(info[id]) and info[id] or {} }
        end
    end
    local otherGuid = false
    for _, e in ipairs(entries) do
        if Str(e.info.guid) then
            if guid and e.info.guid == guid then return e.key, "self" end
            otherGuid = true
        end
    end
    -- The different characters the saved data names for this first name.
    local names = {}
    local function Add(full)
        if not Str(full) then return end
        for _, f in ipairs(names) do if SameChar(f, full) then return end end
        names[#names + 1] = full
    end
    local shortFull
    for _, e in ipairs(entries) do
        if e.key == short then
            if Str(e.info.full) and e.info.full:find(" ", 1, true) then shortFull = e.info.full end
            Add(shortFull)
        else
            Add(Str(e.info.full) and e.info.full or e.key)
        end
    end
    if Tab(c.own) then Add(c.own[short]) end
    for _, full in ipairs(Claimants(short)) do Add(full) end
    if #names == 0 and not otherGuid then return short, "free" end
    -- Old data: one character known, on the short key itself, no GUID kept.
    -- The first name alone cannot tell that owner from a new namesake whose
    -- surname is not readable yet; class and race can tell most of them
    -- apart (both readable at load). Recorded on the owner's entry, they must
    -- match; not recorded yet (NoteMe records them once placed), they are not
    -- asked. A namesake of the same class and race still lands here: the
    -- known limit until the owner's GUID is on record.
    if #names == 1 and not otherGuid and shortFull and SameChar(names[1], shortFull) then
        local id = ids[short]
        if not Store.SameKind(Tab(info[id]) and info[id] or {}) then return nil end
        return short, "single", shortFull
    end
    return nil
end

-- Class and race of this character against a registry entry: false when the
-- entry has one recorded and this character's differs or cannot be read
-- (unknown is never a match).
function Store.SameKind(entry)
    if Str(entry.class) then
        local class = S.Value(select(2, S.CallMulti(2, UnitClass, "player")))
        if not Str(class) or class ~= entry.class then return false end
    end
    if Str(entry.race) then
        local race = S.Value(select(2, S.CallMulti(2, UnitRace, "player")))
        if not Str(race) or race ~= entry.race then return false end
    end
    return true
end

-- Forever, surname unreadable: the key this character may be placed on now
-- (in the world; "single" only after the wait), else nil.
local function LogSurname()
    if surnameLogged or not ns.IS_FOREVER or not inWorld or not db() then return end
    surnameLogged = true
    -- The surname itself, not the key: its GUID places a character without it.
    local _, surname = PlayerNames()
    local without = surname == nil
    local g = IsInGuild and S.Call(IsInGuild)
    local guild = g == true and "y" or g == false and "n" or "?"
    local secs = without and "none" or tostring(math.max(0, math.floor(GetTime() - inWorld + 0.5)))
    local c = Chars()
    local log = Tab(c.surnameLog) and c.surnameLog or {}
    log[#log + 1] = (loadAt or time()) .. "|" .. (loadKind or "?") .. "|" .. guild .. "|" .. secs
    while #log > SURNAME_LOG do table.remove(log, 1) end
    c.surnameLog = log
end

-- "surname: 20 sessions - 4 at once, 8 waited (median 3 s), 8 without it
-- (login 5, reload 3; in a guild 8)", or nil with no line kept.
function Store.SurnameSummary()
    local c = db() and db().chars
    local log = Tab(c) and Tab(c.surnameLog) and c.surnameLog or {}
    local n, once, waits, without, login, reload, guild = 0, 0, {}, 0, 0, 0, 0
    for _, s in ipairs(log) do
        local at, kind, g, secs = SurnameLine(s)
        if at then
            n = n + 1
            if secs == "none" then
                without = without + 1
                if kind == "login" then login = login + 1 elseif kind == "reload" then reload = reload + 1 end
                if g == "y" then guild = guild + 1 end
            elseif secs == 0 then
                once = once + 1
            else
                waits[#waits + 1] = secs
            end
        end
    end
    if n == 0 then return nil end
    table.sort(waits)
    local median = ""
    if #waits > 0 then
        local m = #waits % 2 == 1 and waits[(#waits + 1) / 2] or (waits[#waits / 2] + waits[#waits / 2 + 1]) / 2
        median = string.format(" (median %s s)", m % 1 == 0 and tostring(m) or string.format("%.1f", m))
    end
    return string.format("surname: %d session%s - %d at once, %d waited%s, %d without it (login %d, reload %d; in a guild %d)",
        n, n == 1 and "" or "s", once, #waits, median, without, login, reload, guild)
end

local function ShortKeyNow()
    if not inWorld then return nil end
    local name, surname, realm = PlayerNames()
    if not name or surname then return nil end
    local key, how, owner = Store.SurnamelessKey(realm and (name .. "-" .. realm) or name)
    if how == "single" and GetTime() - inWorld < SURNAME_WAIT then return nil end
    if how == "single" and owner then
        -- Saves from before owners were recorded (0.32.0 and earlier): the
        -- entry's full name is the owner. Recorded now, so a surname that shows
        -- later moves a namesake to its own key (Reattach) and never writes
        -- its name onto the owner's entry (NoteMe).
        local c = Chars()
        c.own = Tab(c.own) and c.own or {}
        if not Str(c.own[key]) then c.own[key] = owner end
    end
    return key
end
Store.surnameAtLoad = nil   -- true / false once the first Store.Me() ran (probe)

-- This character's number (nil until the game gives the name; on Forever,
-- until the surname is readable: nothing is tagged meanwhile).
function Store.Me()
    if meId then return meId end
    if not db() then return nil end
    local name = Store.CharKey()
    -- The probe's question: was the surname itself readable (not: was a key
    -- found, which the GUID gives without it).
    if Store.surnameAtLoad == nil and PlayerNames() then
        Store.surnameAtLoad = not ns.IS_FOREVER or select(2, PlayerNames()) ~= nil
    end
    if not name or not NameKnown() then
        name = ShortKeyNow()
        if not name then return nil end
        -- Placed without the surname: this key stays all session (no split
        -- between Me() and the per-character stores once the surname shows).
        keyCache, guessed = name, true
    end
    meName = name
    meId = Store.CharId(name, true)
    if meId then LogSurname() end
    Store.NoteMe()
    -- Whose records are whose was unknown until now (Forever: the surname
    -- wait): windows that sort records by character draw again.
    if meId and ns.Data and ns.Data.Changed then ns.Data.Changed("me") end
    return meId
end

-- Still waiting for the surname SURNAME_WAIT seconds into the world: said
-- once a session, so a character whose records do not grow knows why.
local function SayWaiting()
    if waitSaid or meId or not ns.IS_FOREVER or not inWorld or GetTime() - inWorld < SURNAME_WAIT then return end
    local name, surname, realm = PlayerNames()
    if not name or surname then return end
    -- Neither realm nor GUID readable: held because who this is is unknown,
    -- not because of another character's records (nothing to say).
    if not realm and not MyGuid() then return end
    -- Only when held back by another character's records.
    if select(2, Store.SurnamelessKey(realm and (name .. "-" .. realm) or name)) then return end
    waitSaid = true
    ns.Print("the game has not given this character's surname yet, and another character named " .. name
        .. " has records here: nothing is recorded for this one until the surname shows (" .. ns.Cmd.Text("data") .. ").")
end

function Store.IsMe(id) return id ~= nil and id == Store.Me() end

-- Placed on the short key without the surname, and the surname shows now:
-- when that key's recorded owner is another character, this one moves to
-- its own key and number together (what was tagged meanwhile stays where
-- it went; nothing else is touched). The owner himself stays.
local function Reattach()
    if not (guessed and meId and ns.IS_FOREVER) then return end
    local _, surname = S.CallMulti(2, UnitName, "player")
    surname = S.Value(surname)
    if not Str(surname) or surname == "" then return end
    guessed = nil
    local first, realm = tostring(meName):match("^([^%-]+)%-(.+)$")
    local c = Chars()
    local owner = first and Tab(c.own) and c.own[meName]
    if not Str(owner) or SameChar(owner, first .. " " .. surname .. "-" .. realm) then return end
    keyCache, meId, meName = nil, nil, nil
    Store.Me()
end
Store.Reattach = Reattach

-- What the registry knows of this character, refreshed at login and logout.
function Store.NoteMe()
    if not meId then return end
    local c = Chars()
    local ok, full = pcall(function() return ns.Guild and ns.Guild.Me and ns.Guild.Me() end)
    -- A key whose recorded owner is another character (this one was placed
    -- there without its surname): nothing of this one is written onto it.
    local owner = Tab(c.own) and meName and c.own[meName]
    if ok and Str(owner) and Str(full) and full:find(" ", 1, true) and not SameChar(owner, full) then return end
    local info = c.info[meId] or { first = time() }
    c.info[meId] = info
    info.class = S.Value(select(2, S.CallMulti(2, UnitClass, "player"))) or info.class
    info.race = S.Value(select(2, S.CallMulti(2, UnitRace, "player"))) or info.race
    info.faction = S.Call(UnitFactionGroup, "player") or info.faction
    -- Never "": an empty realm on record made every realm-faction key "-Faction".
    -- A record saved with "" keeps noRealm until Prices.FixRealmless has moved
    -- what was saved under "-Faction" (it says whose data that was).
    if info.realm == "" then info.noRealm = true end
    info.realm = Store.Realm() or (info.realm ~= "" and info.realm or nil)
    local level = S.Call(UnitLevel, "player")
    if Num(level) then info.level = level end
    -- Never a full name without a surname (Forever: "First Surname-Realm").
    if ok and Str(full) and (not ns.IS_FOREVER or full:find(" ", 1, true)) then
        info.full = full
        -- Forever: the GUID tells this character from a namesake while a
        -- later login cannot read the surname yet (Store.SurnamelessKey).
        if ns.IS_FOREVER then info.guid = MyGuid() or info.guid end
    end
    info.last = time()
end

-- Every character on record: { id, name, info } by name.
function Store.Chars()
    local c = Chars()
    local out = {}
    for id, name in pairs(c.names) do
        -- A number joined into another (Store.JoinSplit) is that character.
        if not (Tab(c.info[id]) and c.info[id].joined) then out[#out + 1] = { id = id, name = name, info = c.info[id] or {} } end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- Stamps a log entry with this character; returns it.
function Store.Tag(entry)
    if Tab(entry) then entry.c = Store.Me() end
    return entry
end

-- The character number of a full name ("First Surname-Realm" on Forever), via
-- the registry's `full` or the guild's own-names list; nil when unknown.
function Store.CharIdOfFull(full)
    if not Str(full) then return nil end
    local c = Chars()
    for id, info in pairs(c.info) do if info.full == full then return id end end
    local mine = db().guildMyNames
    for short, f in pairs(Tab(mine) and mine or {}) do
        if f == full then return c.ids[short] end
    end
    return c.ids[full]
end

-- A per-character key ("Name-Realm") becomes a registered character.
local function Adopt(map)
    for name in pairs(Tab(map) and map or {}) do
        if Str(name) and name:find("-", 1, true) then Store.CharId(name, true) end
    end
end

---------------------------------------------------------------------------
-- Quarantine
---------------------------------------------------------------------------
local report        -- the running Load: { dropped = n, migrated = { key = from } }

local function Meta()
    local m = db().store
    if not Tab(m) then m = {} db().store = m end
    m.v = Tab(m.v) and m.v or {}
    m.seals = Tab(m.seals) and m.seals or {}
    m.edited = Tab(m.edited) and m.edited or {}
    m.since = Tab(m.since) and m.since or {}
    m.quarantine = Tab(m.quarantine) and m.quarantine or {}
    m.cleaned = Tab(m.cleaned) and m.cleaned or {}
    m.legacy = Tab(m.legacy) and m.legacy or {}
    m.parked = Tab(m.parked) and m.parked or {}
    if not Str(m.salt) or #m.salt < 8 then
        m.salt = string.format("%08x%08x", math.random(0, 0x7fffffff), (time() * 7919 + math.random(0, 0xffff)) % 0x7fffffff)
    end
    return m
end
Store.Meta = Meta

local function Keep(value)
    if type(value) == "table" then
        local text = Store.Serialize(value)
        return #text <= KEEP_VALUE and text or ("(a table, " .. #text .. " characters: too big to keep)")
    end
    if type(value) == "string" and #value > KEEP_VALUE then return value:sub(1, KEEP_VALUE) .. "..." end
    return value
end

-- whole: a whole store or setting set aside (Aside). Past the cap the
-- oldest single entry goes first (the one just added included), so a login
-- with hundreds of unreadable entries never pushes out the one record of a
-- store that was cleared. keepAll: the value is kept as given, whatever its
-- size (a kept copy of a store moved here past its cap); such an entry is
-- marked `copy`: it is the only copy of what it holds, so the set-aside
-- cleanup rule never removes it (Store.IsKeptCopy).
function Store.Quarantine(key, path, reason, value, whole, keepAll)
    local list = Meta().quarantine
    list[#list + 1] = { t = time(), key = key, path = path, reason = reason, value = keepAll and value or Keep(value), ver = ns.VERSION,
        whole = whole or nil, copy = keepAll and true or nil }
    -- Past the cap: the oldest single entry, else the oldest whole one that
    -- is not a kept copy (the only copy of what it holds: never dropped).
    while #list > MAX_QUARANTINE do
        local drop
        for i = 1, #list do
            if not (Tab(list[i]) and list[i].whole) then drop = i break end
        end
        if not drop then
            for i = 1, #list do
                if not Store.IsKeptCopy(list[i]) then drop = i break end
            end
        end
        if not drop then break end
        table.remove(list, drop)
    end
    if report then report.dropped = report.dropped + 1 end
end

-- Keeps the entries of an array that pass ok(e), in order; the rest go to the quarantine.
-- A set-aside entry that is a whole kept copy of a store (moved here past
-- the cap of kept copies): never removed by a cleanup rule.
function Store.IsKeptCopy(e)
    return Tab(e) and e.whole and (e.copy or (Str(e.reason) and e.reason:find("^kept copy past the cap") ~= nil)) and true or false
end

local function List(key, path, list, ok, why)
    if list == nil then return nil end
    if not Tab(list) then
        Store.Quarantine(key, path, "not a list", list)
        return {}
    end
    local n, j = #list, 0
    for i = 1, n do
        local e = list[i]
        if ok(e) then
            j = j + 1
            if j ~= i then list[j] = e end
        else
            Store.Quarantine(key, path .. "[" .. i .. "]", why, e)
        end
    end
    for i = j + 1, n do list[i] = nil end
    return list
end
Store.List = List

-- Keeps the values of a map that pass ok(v, k); the rest go to the quarantine.
local function Map(key, path, map, ok, why)
    if map == nil then return nil end
    if not Tab(map) then
        Store.Quarantine(key, path, "not a table", map)
        return {}
    end
    local bad
    for k, v in pairs(map) do
        if not ok(v, k) then bad = bad or {} bad[#bad + 1] = k end
    end
    for _, k in ipairs(bad or {}) do
        Store.Quarantine(key, path .. "." .. tostring(k), why, map[k])
        map[k] = nil
    end
    return map
end
Store.Map = Map

local function IsLogEntry(e) return Tab(e) and Num(e.t) end

-- A packed record starts with its time; one that could not be packed stays a table.
local function IsPacked(e) return (Str(e) and e:match("^n%-?%d") ~= nil) or IsLogEntry(e) end

-- A text dictionary keeps its places (a packed record points at one): a bad
-- entry is blanked, never removed.
local function Dict(key, path, list)
    if list == nil then return nil end
    if not Tab(list) then
        Store.Quarantine(key, path, "not a list", list)
        return {}
    end
    for i = 1, #list do
        if not Str(list[i]) then
            Store.Quarantine(key, path .. "[" .. i .. "]", "not a text", list[i])
            list[i] = ""
        end
    end
    return list
end

local function PackedCount(c, live, packed)
    if not Tab(c) then return 0 end
    return #(Tab(c[live]) and c[live] or {}) + #(Tab(c[packed]) and c[packed] or {})
end

---------------------------------------------------------------------------
-- The stores
---------------------------------------------------------------------------
-- { key, scope, label, version, migrate = { [n] = fn(data) }, floor, check =
-- fn(data) -> data, count = fn(data) -> entries, byChar = fn(data, add):
-- add(character number or nil, n) per entry }.
-- floor: the oldest saved version still migrated. Raising it lets the
-- migrations below it be deleted: older data is cleared as legacy instead.
-- scope: "account" (one for the account; entries tagged `c`), "char" (keyed
-- by Name-Realm), "realm" (keyed by Realm-Faction; entries tagged `c`),
-- "guild" (per guild; entries tagged `c` or by name), "observed" (keyed by the
-- player looked at; each look names who looked), "meta".
local function CountMap(t)
    local n = 0
    for _ in pairs(Tab(t) and t or {}) do n = n + 1 end
    return n
end

-- A per-character store counted by its keys.
local function ByName(data, add, size)
    for name, v in pairs(Tab(data) and data or {}) do add(Store.CharId(name), size and size(v) or 1) end
end

-- The last comma field of a string record (census point, fishing cast) as a character number.
local function LastField(s, index)
    if not Str(s) then return nil end
    local i, n = 0, nil
    for piece in (s .. ","):gmatch("([^,]*),") do
        i = i + 1
        if i == index then n = tonumber(piece) break end
    end
    return n
end
Store.Field = LastField

local CAST_CHAR = 16           -- fishing cast field: the character that cast (census points end in ",#<n>")
Store.CAST_CHAR = CAST_CHAR

-- Fishing casts and threats from before tagging: the session that covers
-- their time names the character.
local function TagFishingFromSessions(f)
    local spans, all = {}, {}
    for _, s in ipairs(Tab(f.sessions) and f.sessions or {}) do all[#all + 1] = s end
    all[#all + 1] = f.session
    for _, s in ipairs(all) do
        local id = Tab(s) and Num(s.start) and (s.cid or Store.CharId(s.char, s.char ~= "?"))
        if id then spans[#spans + 1] = { s.start - 60, (Num(s.last) and s.last or s.start) + 60, id } end
    end
    local function Who(t)
        if not Num(t) then return nil end
        for _, sp in ipairs(spans) do if t >= sp[1] and t <= sp[2] then return sp[3] end end
    end
    if #spans == 0 then return end
    for i, rec in ipairs(Tab(f.casts) and f.casts or {}) do
        if Str(rec) then
            local fields = { strsplit(",", rec) }
            if #fields < CAST_CHAR then
                local id = Who(tonumber(fields[1]))
                if id then
                    for j = #fields + 1, CAST_CHAR - 1 do fields[j] = "" end
                    fields[CAST_CHAR] = id
                    f.casts[i] = table.concat(fields, ",")
                end
            end
        end
    end
    for _, t in ipairs(Tab(f.threats) and f.threats or {}) do
        if Tab(t) and t.c == nil then t.c = Who(t.t) end
    end
end

Store.DEFS = {
    { key = "players", scope = "account", label = "Journal players (KoS, avoid, notes)",
        check = function(d) return Map("players", "players", d, Tab, "not a player record") end,
        count = CountMap,
        byChar = function(d, add)
            for _, rec in pairs(d) do
                for id in pairs(Tab(rec.pc) and rec.pc or {}) do add(id, 1) end
                if not Tab(rec.pc) then add(nil, 1) end
            end
        end },
    { key = "journal", scope = "account", label = "Journal sightings",
        check = function(d) return List("journal", "journal", d, function(e) return IsLogEntry(e) and Str(e.key) end, "not a sighting") end,
        count = function(d) return #d end,
        byChar = function(d, add) for _, e in ipairs(d) do add(e.c, 1) end end },
    { key = "census", scope = "account", label = "Census points",
        check = function(d)
            if not Tab(d) then Store.Quarantine("census", "census", "not a table", d) return nil end
            d.points = List("census", "census.points", d.points, Str, "not a point")
            d.cells = Map("census", "census.cells", d.cells, Tab, "not a map's cells")
            return d
        end,
        count = function(d) return #(d.points or {}) end,
        byChar = function(d, add) for _, p in ipairs(d.points or {}) do add(tonumber(p:match(",#(%d+)$")), 1) end end },
    -- v3: settled snapshots, ledger entries and item sources packed into
    -- strings (Gear.PackSome, a background job after login) with the item links
    -- in a dictionary per character; read through Gear.Snapshots / Ledger /
    -- Acquired. v2 data is valid v3 data (nothing packed yet), so the step
    -- itself changes nothing: older versions park a v3 store instead of
    -- reading half of it.
    { key = "gear", scope = "char", label = "Gear ledger", version = 3,
        migrate = { [2] = Adopt },
        needs = { "Gear", "GearUI" },
        merge = function(d, older) ns.Gear.MergeOlder(d, older) end,
        check = function(d)
            d = Map("gear", "gear", d, Tab, "not a character's gear")
            for name, c in pairs(d or {}) do
                local p = "gear." .. name
                for _, list in ipairs({ "snapshots", "ledger", "acquired" }) do
                    c[list] = List("gear", p .. "." .. list, c[list], IsLogEntry, "not a gear record")
                end
                for _, list in ipairs({ "snapPack", "ledgerPack", "acquiredPack" }) do
                    c[list] = List("gear", p .. "." .. list, c[list], IsPacked, "not a packed gear record")
                end
                c.links = Dict("gear", p .. ".links", c.links)
            end
            return d
        end,
        count = function(d) local n = 0 for _, c in pairs(d) do n = n + PackedCount(c, "ledger", "ledgerPack") end return n end,
        byChar = function(d, add) ByName(d, add, function(c) return PackedCount(c, "ledger", "ledgerPack") end) end },
    { key = "skills", scope = "char", label = "Skills and crafting",
        migrate = { [2] = Adopt },
        check = function(d) return Map("skills", "skills", d, Tab, "not a character's skills") end,
        count = CountMap,
        byChar = function(d, add) ByName(d, add, function(c) return #(Tab(c.log) and c.log or {}) end) end },
    -- v3: settled log entries packed into strings in `packed` (oldest first,
    -- before `log`) with the item links in `links` (Economy.PackSome, a
    -- background job after login); read through Economy.Count / Entry. v2 data
    -- is valid v3 data, so the step changes nothing.
    { key = "economy", scope = "char", label = "Economy log", version = 3,
        migrate = { [2] = Adopt },
        needs = { "Economy", "EconomyUI" },
        merge = function(d, older) ns.Economy.MergeOlder(d, older) end,
        check = function(d)
            d = Map("economy", "economy", d, Tab, "not a character's economy")
            for name, c in pairs(d or {}) do
                c.log = List("economy", "economy." .. name .. ".log", c.log, IsLogEntry, "not a log entry")
                c.packed = List("economy", "economy." .. name .. ".packed", c.packed, IsPacked, "not a packed log entry")
                c.links = Dict("economy", "economy." .. name .. ".links", c.links)
            end
            return d
        end,
        count = function(d) local n = 0 for _, c in pairs(d) do n = n + PackedCount(c, "log", "packed") end return n end,
        byChar = function(d, add) ByName(d, add, function(c) return PackedCount(c, "log", "packed") end) end },
    -- v3: each item's earlier looks packed into one string (Prices.Looks).
    -- v4: daily summaries re-keyed from the UTC day to the local day (Prices.RekeyDays).
    { key = "prices", scope = "realm", label = "Auction prices", version = 4,
        migrate = { [3] = function(d) ns.Prices.PackStore(d) end, [4] = function(d) ns.Prices.RekeyDays(d) end },
        check = function(d)
            d = Map("prices", "prices", d, Tab, "not a realm's prices")
            for realm, items in pairs(d or {}) do
                Map("prices", "prices." .. realm, items, function(e) return Tab(e) and Num(e.p) and Num(e.t) end, "not a price")
            end
            return d
        end,
        count = function(d) local n = 0 for _, r in pairs(d) do n = n + CountMap(r) end return n end,
        byChar = function(d, add) for _, r in pairs(d) do for _, e in pairs(r) do add(e.c, 1) end end end },
    { key = "ladders", scope = "realm", label = "Auction ladders",
        check = function(d)
            d = Map("ladders", "ladders", d, Tab, "not a realm's ladders")
            for realm, items in pairs(d or {}) do
                Map("ladders", "ladders." .. realm, items, function(e) return Tab(e) and Str(e.l) end, "not a ladder")
            end
            return d
        end,
        count = function(d) local n = 0 for _, r in pairs(d) do n = n + CountMap(r) end return n end,
        byChar = function(d, add) for _, r in pairs(d) do for _, e in pairs(r) do add(e.c, 1) end end end },
    -- v3: lists read before 0.9.4 divided a commodity's unit price by its quantity again. They are only the
    -- Auctions tab as last seen, so drop them: the posting log stands in until the tab is opened again.
    { key = "ahOwned", scope = "char", label = "Your auction listings", version = 3,
        migrate = { [2] = Adopt, [3] = function(d) for name in pairs(d) do d[name] = nil end end },
        check = function(d) return Map("ahOwned", "ahOwned", d, Tab, "not a listing list") end,
        count = CountMap, byChar = function(d, add) ByName(d, add) end },
    { key = "ahBids", scope = "realm", label = "Auction bids under the buyout",
        check = function(d)
            d = Map("ahBids", "ahBids", d, Tab, "not a realm's bids")
            for realm, items in pairs(d or {}) do
                Map("ahBids", "ahBids." .. realm, items, function(e) return Tab(e) and Num(e.t) and Tab(e.l) end, "not a bid look")
            end
            return d
        end,
        count = function(d) local n = 0 for _, r in pairs(d) do n = n + CountMap(r) end return n end,
        byChar = function(d, add) for _, r in pairs(d) do for _, e in pairs(r) do add(e.c, 1) end end end },
    { key = "ahScanLog", scope = "account", label = "Full scan log",
        check = function(d) return List("ahScanLog", "ahScanLog", d, IsLogEntry, "not a scan entry") end,
        count = function(d) return #d end,
        byChar = function(d, add) for _, e in ipairs(d) do add(e.c, 1) end end },
    { key = "fishing", scope = "account", label = "Fishing casts",
        migrate = { [2] = function(f) if Tab(f) then TagFishingFromSessions(f) end end },
        check = function(f)
            if not Tab(f) then Store.Quarantine("fishing", "fishing", "not a table", f) return nil end
            f.casts = List("fishing", "fishing.casts", f.casts, Str, "not a cast")
            f.threats = List("fishing", "fishing.threats", f.threats, IsLogEntry, "not a threat")
            f.sessions = List("fishing", "fishing.sessions", f.sessions, Tab, "not a session")
            f.spots = Map("fishing", "fishing.spots", f.spots, Tab, "not a map's spots")
            return f
        end,
        count = function(f) return #(f.casts or {}) end,
        byChar = function(f, add) for _, c in ipairs(f.casts or {}) do add(LastField(c, CAST_CHAR), 1) end end },
    { key = "craftTrack", scope = "char", label = "Tracked craft and mailbox counts",
        check = function(d)
            d = Map("craftTrack", "craftTrack", d, Tab, "not a character's tracked craft")
            for name, c in pairs(d or {}) do
                c.mail = Map("craftTrack", "craftTrack." .. name .. ".mail", c.mail, Tab, "not a mailbox count")
                c.buys = List("craftTrack", "craftTrack." .. name .. ".buys", c.buys, function(b) return Tab(b) and Num(b.id) and Num(b.n) end, "not a purchase")
            end
            return d
        end,
        count = CountMap, byChar = function(d, add) ByName(d, add) end },
    -- Holdings.lua: bags, bank and mailbox per character, for TALOA's Portfolio.
    { key = "holdings", scope = "char", label = "Bags, bank and mailbox (for TALOA)",
        check = function(d)
            d = Map("holdings", "holdings", d, Tab, "not a character's holdings")
            for name, h in pairs(d or {}) do
                for _, part in ipairs({ "bags", "bank", "mail" }) do
                    local x = h[part]
                    if x ~= nil and not (Tab(x) and Num(x.t) and Tab(x.i)) then
                        Store.Quarantine("holdings", "holdings." .. name .. "." .. part, "not a holdings read", x)
                        h[part] = nil
                    elseif x then
                        local path = "holdings." .. name .. "." .. part
                        Map("holdings", path .. ".i", x.i, Num, "not a unit count")
                        x.b = Map("holdings", path .. ".b", x.b, Num, "not a unit count")
                    end
                end
            end
            return d
        end,
        count = CountMap, byChar = function(d, add) ByName(d, add) end },
    { key = "fishSwap", scope = "char", label = "Fishing weapon swap",
        migrate = { [2] = Adopt },
        check = function(d) return Map("fishSwap", "fishSwap", d, Tab, "not a weapon pair") end,
        count = CountMap, byChar = function(d, add) ByName(d, add) end },
    -- v3: the guild event log's entries packed into strings (Guild.Event).
    -- v4: settled recruits as one string each in g.cold, repeated texts in g.dict (Guild.MigrateCold).
    -- v6: Forever recruits whose invite the game refused (or never confirmed) are "asked" (Guild.AskedFromSent).
    { key = "guild", scope = "guild", label = "Guild (roster log, recruits)", version = 6,
        migrate = { [3] = function(d) ns.Guild.PackEvents(d) end, [4] = function(d) ns.Guild.MigrateCold(d) end,
            [6] = function(d) ns.Guild.AskedFromSent(d) end },
        check = function(d)
            if not Tab(d) then Store.Quarantine("guild", "guild", "not a table", d) return nil end
            d.guilds = Map("guild", "guild.guilds", d.guilds, Tab, "not a guild")
            for key, g in pairs(d.guilds or {}) do
                local p = "guild.guilds." .. key
                g.members = Map("guild", p .. ".members", g.members, Tab, "not a member")
                g.recruits = Map("guild", p .. ".recruits", g.recruits, Tab, "not a recruit")
                -- A cold record is one string (Guild.ColdField); a name in both maps keeps its live record.
                g.cold = Map("guild", p .. ".cold", g.cold, function(s, full) return Str(s) and not (g.recruits and g.recruits[full]) end,
                    "not a cold recruit")
                -- The dictionary keeps its places (a cold string points at one): a bad entry is blanked, never removed.
                if g.dict ~= nil and not Tab(g.dict) then
                    Store.Quarantine("guild", p .. ".dict", "not a list", g.dict)
                    g.dict = {}
                end
                for i, text in ipairs(g.dict or {}) do
                    if not Str(text) then
                        Store.Quarantine("guild", p .. ".dict[" .. i .. "]", "not a text", text)
                        g.dict[i] = ""
                    end
                end
                g.log = List("guild", p .. ".log", g.log, IsLogEntry, "not a log entry")
                g.events = List("guild", p .. ".events", g.events, function(e)
                    return (Str(e) and e:match("^n%d") ~= nil) or IsLogEntry(e)
                end, "not a guild event")
            end
            return d
        end,
        count = function(d) local n = 0 for _, g in pairs(d.guilds or {}) do n = n + #(g.log or {}) end return n end,
        byChar = function(d, add) for _, g in pairs(d.guilds or {}) do for _, e in ipairs(g.log or {}) do add(e.c, 1) end end end },
    -- Guild chat kept for the session export (GuildChat.lua): guilds = { [guild key] =
    -- { [character number] = { c, p, s, m = packed strings, h = { [hour] = "t,t" },
    -- open, exports, cursor, ... } } }. Only the cap and a receipt remove lines.
    { key = "guildChat", scope = "guild", label = "Guild chat kept for the export", version = 1,
        check = function(d)
            if not Tab(d) then Store.Quarantine("guildChat", "guildChat", "not a table", d) return nil end
            d.guilds = Map("guildChat", "guildChat.guilds", d.guilds, Tab, "not a guild") or {}
            for gk, chars in pairs(d.guilds) do
                local gp = "guildChat.guilds." .. tostring(gk)
                Map("guildChat", gp, chars, Tab, "not a character's record")
                for ck, r in pairs(chars) do
                    local p = gp .. "." .. tostring(ck)
                    local function Packed(field, pattern, why)
                        r[field] = List("guildChat", p .. "." .. field, r[field], function(e)
                            return Str(e) and e:find(pattern) ~= nil
                        end, why)
                    end
                    Packed("c", "^%d+|[^|]*|[^|]*|[^|]+$", "not a chat line")
                    Packed("p", "^%d+|[^|]", "not an hour seen online")
                    Packed("s", "^%d+,%d+$", "not a span")
                    Packed("m", "^%d+|%d+|%a+|%a+|", "not a guild event")
                    r.h = Map("guildChat", p .. ".h", r.h, function(v, k)
                        return Num(k) and Str(v) and v:find("^%d[%d,]*$") ~= nil
                    end, "not an hour of lines not kept")
                    r.exports = List("guildChat", p .. ".exports", r.exports, function(e)
                        return Tab(e) and Num(e.from) and Num(e.to) and Str(e.crc)
                    end, "not an export")
                    if r.open ~= nil and not (Tab(r.open) and Num(r.open[1]) and Num(r.open[2])) then
                        Store.Quarantine("guildChat", p .. ".open", "not a span", r.open)
                        r.open = nil
                    end
                    for _, f in ipairs({ "cursor", "cursorL", "seq", "last", "lost", "gen" }) do
                        if r[f] ~= nil and not Num(r[f]) then
                            Store.Quarantine("guildChat", p .. "." .. f, "not a number", r[f])
                            r[f] = nil
                        end
                    end
                end
            end
            return d
        end,
        count = function(d)
            local n = 0
            for _, chars in pairs(d.guilds or {}) do for _, r in pairs(chars) do n = n + #(r.c or {}) end end
            return n
        end,
        byChar = function(d, add)
            for _, chars in pairs(d.guilds or {}) do for ck, r in pairs(chars) do add(ck, #(r.c or {})) end end
        end },
    { key = "guildActivity", scope = "char", label = "Play time (shared)",
        check = function(d)
            d = Map("guildActivity", "guildActivity", d, Tab, "not a character's play time")
            for name, days in pairs(d or {}) do
                -- No day has more than 86400 seconds: anything else was not counted by the addon.
                Map("guildActivity", "guildActivity." .. name, days, function(s, day)
                    return Num(s) and s >= 0 and s <= 86400 and Str(day) and day:match("^%d%d%d%d%-%d%d%-%d%d$") ~= nil
                end, "impossible play time")
            end
            return d
        end,
        count = CountMap,
        byChar = function(d, add)
            for name, days in pairs(d) do add(Store.CharId(name) or Store.CharIdOfFull(name), CountMap(days)) end
        end },
    -- v3: optional fields for the session export (sub, so, me, marks, notes,
    -- bench per record; exports beside the list). v2 data is valid v3 data, so
    -- the step adds nothing; an older version parks a v3 store and what it
    -- gathers meanwhile is merged back (Groups.MergeOlder).
    { key = "groups", scope = "account", label = "Parties and raids", version = 3,
        migrate = { [3] = function() end },
        needs = { "Groups" },
        merge = function(d, older) ns.Groups.MergeOlder(d, older) end,
        check = function(d)
            if not Tab(d) then Store.Quarantine("groups", "groups", "not a table", d) return nil end
            local function Session(s) return Tab(s) and Num(s.id) and Num(s.start) and Tab(s.m) end
            d.list = List("groups", "groups.list", d.list, Session, "not a group")
            if d.cur ~= nil and not Session(d.cur) then
                Store.Quarantine("groups", "groups.cur", "not a group", d.cur)
                d.cur = nil
            end
            -- The export's fields: a wrong shape is set aside, the record stays.
            local function Fields(s, path)
                if s.sub ~= nil and not Str(s.sub) then Store.Quarantine("groups", path .. ".sub", "not a checksum", s.sub) s.sub = nil end
                if s.so ~= nil and not Num(s.so) then Store.Quarantine("groups", path .. ".so", "not a number", s.so) s.so = nil end
                if s.evt ~= nil and not Num(s.evt) then Store.Quarantine("groups", path .. ".evt", "not a time", s.evt) s.evt = nil end
                if s.arc ~= nil and s.arc ~= false and not Num(s.arc) then Store.Quarantine("groups", path .. ".arc", "not a time", s.arc) s.arc = nil end
                for _, f in ipairs({ "me", "marks", "notes", "bench", "auto" }) do
                    if s[f] ~= nil and not Tab(s[f]) then Store.Quarantine("groups", path .. "." .. f, "not a table", s[f]) s[f] = nil end
                end
                if s.marks then Map("groups", path .. ".marks", s.marks, function(v, k) return Str(v) and Str(k) end, "not a mark") end
                if s.notes then Map("groups", path .. ".notes", s.notes, function(v, k) return Str(v) and Str(k) end, "not a note") end
                if s.auto then Map("groups", path .. ".auto", s.auto, function(v, k) return Str(v) and Str(k) end, "not a mark") end
                if s.bench then s.bench = List("groups", path .. ".bench", s.bench, Str, "not a name") end
            end
            for i, s in ipairs(d.list or {}) do Fields(s, "groups.list." .. i) end
            if d.cur then Fields(d.cur, "groups.cur") end
            if d.exports ~= nil then
                d.exports = List("groups", "groups.exports", d.exports, function(e)
                    return Tab(e) and Str(e.crc) and Num(e.to) and Num(e.rows)
                end, "not an export")
            end
            return d
        end,
        count = function(d) return #(d.list or {}) + (d.cur and 1 or 0) end,
        byChar = function(d, add)
            for _, s in ipairs(d.list or {}) do add(s.c, 1) end
            if d.cur then add(d.cur.c, 1) end
        end },
    -- When each item went on Sell junk's Always sell / Never sell list ({ [itemID] = time });
    -- the marks themselves stay in the setting sellJunkMarks, which every 0.34 version reads.
    { key = "sellJunkMarkedAt", scope = "account", label = "Sell junk lists: when each item was added",
        check = function(d) return Map("sellJunkMarkedAt", "sellJunkMarkedAt", d,
            function(v, k) return Num(v) and Num(k) end, "not an item and a time") end,
        count = CountMap },
    { key = "guildShare", scope = "account", label = "Guild sharing consent",
        check = function(d) return Map("guildShare", "guildShare", d, function(v) return type(v) == "boolean" end, "not a yes / no") end,
        count = CountMap },
    { key = "audit", scope = "observed", label = "Audit looks",
        migrate = { [2] = function(a)
            -- Your own looks were taken by that character.
            for full, c in pairs(Tab(a) and Tab(a.chars) and a.chars or {}) do
                local id = Tab(c) and c.own and Store.CharIdOfFull(full)
                for _, s in ipairs(Tab(c) and Tab(c.snaps) and c.snaps or {}) do
                    if Tab(s) and s.src == "self" and s.by == nil then s.by = id end
                end
            end
        end },
        check = function(a)
            if not Tab(a) then Store.Quarantine("audit", "audit", "not a table", a) return nil end
            a.chars = Map("audit", "audit.chars", a.chars, Tab, "not a character record")
            for full, c in pairs(a.chars or {}) do
                c.snaps = List("audit", "audit.chars." .. full .. ".snaps", c.snaps, function(s) return IsLogEntry(s) and Tab(s.v) end, "not a look")
            end
            return a
        end,
        count = function(a) local n = 0 for _, c in pairs(a.chars or {}) do n = n + #(c.snaps or {}) end return n end,
        byChar = function(a, add) for _, c in pairs(a.chars or {}) do for _, s in ipairs(c.snaps or {}) do add(s.by, 1) end end end },
    -- Loot (Loot.lua): defined here so the checks run whether or not the Loot
    -- files are loaded yet (they need a game restart the first time).
    -- Per character: { wish = { [itemID] = { at, note } }, sets = { [n] = { [slot] = itemID } },
    -- bisPick = { [band] = { [slot] = itemID } }, hide = { [itemID] = true }, opts = { ... } }.
    { key = "loot", scope = "char", label = "Loot (wishlist, sets, page options)", version = 1,
        check = function(d)
            d = Map("loot", "loot", d, Tab, "not a character's loot")
            local function ItemMap(path, t, ok, why)
                return Map("loot", path, t, function(v, k) return Num(k) and k > 0 and ok(v) end, why)
            end
            local function SlotSet(s) return Tab(s) and true end
            for name, c in pairs(d or {}) do
                local p = "loot." .. tostring(name)
                c.wish = ItemMap(p .. ".wish", c.wish, function(w)
                    return Tab(w) and Num(w.at) and (w.note == nil or Str(w.note))
                end, "not a wishlist entry")
                c.hide = ItemMap(p .. ".hide", c.hide, function(v) return v == true end, "not a hidden item")
                c.sets = Map("loot", p .. ".sets", c.sets, SlotSet, "not a set")
                for n, set in pairs(c.sets or {}) do
                    Map("loot", p .. ".sets." .. tostring(n), set, function(id) return Num(id) and id > 0 end, "not an item id")
                end
                c.bisPick = Map("loot", p .. ".bisPick", c.bisPick, SlotSet, "not a pick list")
                for band, set in pairs(c.bisPick or {}) do
                    Map("loot", p .. ".bisPick." .. tostring(band), set, function(id) return Num(id) and id > 0 end, "not an item id")
                end
                if c.opts ~= nil and not Tab(c.opts) then
                    Store.Quarantine("loot", p .. ".opts", "not a table", c.opts)
                    c.opts = nil
                end
            end
            return d
        end,
        count = function(d) local n = 0 for _, c in pairs(d) do n = n + CountMap(c.wish) end return n end,
        byChar = function(d, add) ByName(d, add, function(c) return CountMap(c.wish) end) end },
    -- Drops seen in your loot windows, for the account (never shared), packed:
    -- kills = { [creatureID] = PackList{ n, first, last, c } "|" },
    -- items = { [itemID] = PackList{ "creatureID:n,...", c } "|" }. c: the character that last added to it.
    { key = "lootSeen", scope = "account", label = "Drops you saw", version = 1,
        check = function(d)
            if not Tab(d) then Store.Quarantine("lootSeen", "lootSeen", "not a table", d) return nil end
            local function Packed(s, k) return Num(k) and k > 0 and Str(s) and s:find("|", 1, true) ~= nil end
            d.kills = Map("lootSeen", "lootSeen.kills", d.kills, Packed, "not a kill record")
            d.items = Map("lootSeen", "lootSeen.items", d.items, Packed, "not a drop record")
            return d
        end,
        count = function(d) return CountMap(d.kills) + CountMap(d.items) end,
        byChar = function(d, add)
            for _, list in ipairs({ d.kills or {}, d.items or {} }) do
                for _, s in pairs(list) do add(tonumber((s:match("|n(%d+)$"))), 1) end
            end
        end },
    -- The simulator's results (Sim.lua), per character: packed strings per gear
    -- fingerprint, each naming the model version that made it. v1; never
    -- migrated: a format change raises `floor` and the results are made again.
    { key = "lootSim", scope = "char", label = "Simulator results", version = 1, floor = 1,
        check = function(d)
            d = Map("lootSim", "lootSim", d, Tab, "not a character's results")
            for name, c in pairs(d or {}) do
                local p = "lootSim." .. name
                for _, k in ipairs({ "runs", "gains", "weights", "bis" }) do
                    c[k] = Map("lootSim", p .. "." .. k, c[k], Str, "not a packed result")
                end
                c.checks = List("lootSim", p .. ".checks", c.checks, Str, "not a check")
                c.order = List("lootSim", p .. ".order", c.order, Str, "not a fingerprint")
            end
            return d
        end,
        count = function(d) local n = 0 for _, c in pairs(d) do n = n + CountMap(c.runs) + CountMap(c.gains) end return n end,
        byChar = function(d, add) ByName(d, add) end },
}

local BY_KEY = {}
for _, def in ipairs(Store.DEFS) do
    def.version = def.version or 2
    BY_KEY[def.key] = def
end
function Store.Def(key) return BY_KEY[key] end

---------------------------------------------------------------------------
-- Seals: what is shared with officers
---------------------------------------------------------------------------
-- { name, v (bump when get changes: an old seal then counts as "new", not
-- "edited"), keep (days an "edited" mark stays: longer than the data is
-- shared), get = fn(from) -> the sealed value, copy (get builds a fresh table
-- nothing else changes: digested in the background), window (get takes the
-- records of the last `keep` days: `from` is saved with the seal and handed
-- back at the next login, so the clock moving between logout and login
-- changes nothing) }. Seal names are GuildSync's category keys.
local function SharedSkills()
    local out = {}
    for name, c in pairs(Tab(db().skills) and db().skills or {}) do
        local mine = {}
        for skill, s in pairs(Tab(c) and Tab(c.current) and c.current or {}) do
            if Tab(s) and (s.cat == "Professions" or s.cat == "Secondary Skills") then mine[skill] = { s.rank, s.max } end
        end
        out[name] = mine
    end
    return out
end

-- The recruiting seal covers the invites of the last RECRUIT_DAYS days;
-- officers receive the last 30 (GuildSync), and a whole history (100,000
-- invites after a long run) took seconds to serialize at logout. A record
-- outside the window is one officers never receive. The window's start is
-- not sealed itself: moving it in the saved file changes the set of records
-- digested, which the seal catches like any other edit.
local RECRUIT_DAYS = 35

local function SharedRecruits(from)
    if not Num(from) then from = time() - RECRUIT_DAYS * 86400 end
    local out = {}
    local guilds = Tab(db().guild) and db().guild.guilds
    for key, g in pairs(Tab(guilds) and guilds or {}) do
        local mine = {}
        for full, r in pairs(Tab(g) and Tab(g.recruits) and g.recruits or {}) do
            if Tab(r) and Num(r.invited) and r.invited >= from then
                mine[full] = { r.invited, r.status, r.replied and true or false, r.by }
            end
        end
        -- The cold records give the same four values, read from the string
        -- (a save from before v4 has none: its packed records keep these as fields).
        -- Most of a long history is outside the window: its `t` (one plain find)
        -- is never older than the invite, so a record is decoded only when `t`
        -- is inside. The newest-first list Guild keeps is not used here: it is
        -- the current guild's, built through Guild.Data(), which reads the
        -- guild from the game (not there yet at login) and settles records.
        local G = ns.Guild
        for full, s in pairs(Tab(g) and Tab(g.cold) and g.cold or {}) do
            if Str(s) and G and G.ColdHot then
                local t = G.ColdField(s, "t", g)
                if Num(t) and t >= from then
                    local status, _, invited, by, _, _, replied = G.ColdHot(s, g)
                    if Num(invited) and invited >= from then mine[full] = { invited, status, replied and true or false, by } end
                end
            end
        end
        out[key] = mine
    end
    return out
end

-- Exactly Store.Serialize(SharedRecruits(from)), built from the records
-- without the table per record and the generic walk: at logout this was
-- most of the seal's cost with every recent invite inside the window
-- (tests/scenarios_store.lua compares the two). Two steps: a snapshot (the
-- live records' four values and the cold strings, which never change in
-- place; taken at login before anything writes), then the text, which a
-- login builds in the background digest (it pauses between records).
local function Field(i, v)
    if v == nil then return "" end
    local t = type(v)
    if t == "number" then return i .. "=" .. NumberText(v) .. ";" end
    if t == "string" then return i .. "=" .. #v .. ":" .. v .. ";" end
    if t == "boolean" then return i .. "=" .. (v and "T" or "F") .. ";" end
    return i .. "=?;"
end

local function RecruitSnapshot(from)
    if not Num(from) then from = time() - RECRUIT_DAYS * 86400 end
    local guilds = Tab(db().guild) and db().guild.guilds
    local snap = { from = from, keys = {}, by = {} }
    for key, g in pairs(Tab(guilds) and guilds or {}) do
        if not Str(key) then return nil end        -- an odd key: the generic path
        local live, cold = {}, {}
        for full, r in pairs(Tab(g) and Tab(g.recruits) and g.recruits or {}) do
            if Tab(r) and Num(r.invited) and r.invited >= from then
                if not Str(full) then return nil end
                live[full] = Field(1, r.invited) .. Field(2, r.status) .. Field(3, r.replied and true or false) .. Field(4, r.by)
            end
        end
        for full, c in pairs(Tab(g) and Tab(g.cold) and g.cold or {}) do
            if Str(c) then
                if not Str(full) then return nil end
                cold[full] = c
            end
        end
        snap.keys[#snap.keys + 1] = key
        snap.by[key] = { live = live, cold = cold, dict = Tab(g) and g.dict or nil, g = g }
    end
    table.sort(snap.keys)
    return snap
end

-- pause: yield every few hundred records (inside the login digest).
local function SnapshotText(snap, pause)
    local G, from = ns.Guild, snap.from
    local sealFields = G and G.ColdSealFields
    local out = { "{" }
    local n = 0
    for _, key in ipairs(snap.keys) do
        local part = snap.by[key]
        local names, body = {}, {}
        for full, text in pairs(part.live) do
            n = n + 1
            if pause and n % 200 == 0 then coroutine.yield() end
            names[#names + 1] = full
            body[full] = text
        end
        for full, c in pairs(part.cold) do
            n = n + 1
            if pause and n % 100 == 0 then coroutine.yield() end
            local t, inv, status, replied, by
            if sealFields then t, inv, status, replied, by = sealFields(c, part.dict) end
            if t and t >= from then
                local invited = inv and tonumber(inv)
                if inv and invited and invited >= from then
                    -- The packed digits are NumberText's own text for a whole number (both tostring).
                    local invText = (inv:find("^%-?%d+$") and invited > -1e14 and invited < 1e14) and inv or NumberText(invited)
                    if body[full] == nil then names[#names + 1] = full end
                    body[full] = "1=" .. invText .. ";" .. (status and ("2=" .. #status .. ":" .. status .. ";") or "")
                        .. (replied and "3=T;" or "3=F;") .. (by and ("4=" .. #by .. ":" .. by .. ";") or "")
                elseif not inv and G.ColdHot then
                    -- Not a plain number: the full reader decides, as SharedRecruits does.
                    local st2, _, invited2, by2, _, _, rep2 = G.ColdHot(c, part.g)
                    if Num(invited2) and invited2 >= from then
                        if body[full] == nil then names[#names + 1] = full end
                        body[full] = Field(1, invited2) .. Field(2, st2) .. Field(3, rep2 and true or false) .. Field(4, by2)
                    end
                end
            end
        end
        -- Names are unique: sorted in pieces in the login digest, the same order.
        if pause and #names > 256 and ns.Utils and ns.Utils.SortPieces then
            names = ns.Utils.SortPieces(names, coroutine.yield)
        else
            table.sort(names)
        end
        out[#out + 1] = #key .. ":" .. key .. "={"
        for _, full in ipairs(names) do out[#out + 1] = #full .. ":" .. full .. "={" .. body[full] .. "};" end
        out[#out + 1] = "};"
    end
    out[#out + 1] = "}"
    return table.concat(out)
end

local function SharedRecruitsText(from, pause)
    local snap = RecruitSnapshot(from)
    return snap and SnapshotText(snap, pause) or nil
end
Store.SharedRecruitsText = SharedRecruitsText

Store.SEALS = {
    { name = "recruiting", v = 2, keep = RECRUIT_DAYS, get = SharedRecruits, text = SharedRecruitsText,
        snapshot = RecruitSnapshot, snapshotText = SnapshotText, copy = true, window = true },
    { name = "activity", v = 1, keep = 65, get = function() return db().guildActivity end },
    { name = "prof", v = 1, keep = 7, get = SharedSkills, copy = true },
}
local SEAL = {}
for _, s in ipairs(Store.SEALS) do SEAL[s.name] = s end

local digests = {}      -- [name] = digest of the data as loaded
local digestFailed = {} -- [name] = true: reading the data at login raised an error (not checked)
local states = {}       -- [name] = "ok" | "edited" | "new" | "unknown" | nil (not checked yet)
local verifyWait        -- GetTime() the check started waiting for the BattleTag

local function BattleTag()
    if type(BNGetInfo) ~= "function" then return nil end
    local ok, _, tag = pcall(BNGetInfo)
    tag = ok and S.Value(tag) or nil
    return Str(tag) and tag ~= "" and tag or nil
end

-- The seal: both checksums of everything that goes in, each folded a few
-- rounds through x -> (x * 40503 + rotated other lane) mod a prime (40503:
-- the golden ratio's 16-bit multiplier). No meaning beyond making a seal
-- tedious to compute by hand.
local function SealOf(name, digest, salt, tag, editedT)
    local h1, h2 = Hash(table.concat({ name, digest, salt, tag or "", tostring(editedT or "") }, "|"))
    for _ = 1, 3 do
        h1 = (h1 * 40503 + math.floor(h2 / 65536) + (h2 % 65536) * 65536 % M1) % M1
        h2 = (h2 * 40503 + math.floor(h1 / 256)) % M2
    end
    return string.format("%08x%08x", h1, h2)
end

-- A big guild's recruiting is megabytes of text: serializing and hashing it
-- in the login frame was most of the login cost. A seal whose get() builds
-- a fresh copy (`copy`) already holds the data exactly as loaded, so it is
-- serialized and hashed over the next frames (BUDGET_MS each); the others
-- are read at once. Anything that needs the result sooner (a seal state
-- asked for, logout) finishes it then.
local HASH_CHUNK = 16384        -- bytes hashed between pauses (a multiple of 8: the digest is the same)
local BUDGET_MS = 2             -- per frame (as Data's background work)
local hashing = {}              -- coroutines still digesting, in order
local hashFrame

local function Resume(co)
    putYield = true
    local ok, err = coroutine.resume(co)
    putYield, putCount = false, 0
    if not ok then ns.SafeCall(error, "seal digest: " .. tostring(err), 0) end
    return coroutine.status(co) == "dead"
end

-- Works through the digests for `ms` milliseconds (all of them without a
-- clock or with `ms` nil); true when nothing is left.
local function HashSome(ms)
    local clock = ms and debugprofilestop
    local stop = clock and (clock() + ms)
    while hashing[1] do
        if Resume(hashing[1]) then table.remove(hashing, 1) end
        if stop and clock() >= stop then break end
    end
    return hashing[1] == nil
end

-- value: the sealed value, or its text already, or { snapshot, toText }
-- (a seal with `snapshot`: the text is built here, pausing).
local function Digester(name, value)
    return coroutine.create(function()
        local text
        if type(value) == "string" then text = value
        elseif type(value) == "table" and value.toText then text = value.toText(value.snapshot, true)
        else text = Store.Serialize(value) end
        -- The text built, a pause before the hashing starts.
        coroutine.yield()
        local h1, h2
        for i = 1, #text, HASH_CHUNK do
            h1, h2 = Hash(text:sub(i, i + HASH_CHUNK - 1), h1, h2)
            coroutine.yield()
        end
        if not h1 then h1, h2 = Hash("") end
        digests[name] = string.format("%08x%08x", h1, h2)
    end)
end

-- The window a seal was taken over, as saved with it (nil: none saved).
local function WindowFrom(m, s)
    local rec = s.window and m.seals[s.name]
    return Tab(rec) and Num(rec.from) and rec.from or nil
end

local function DigestAll()
    wipe(hashing)
    local m = Meta()
    for _, s in ipairs(Store.SEALS) do
        local value
        digestFailed[s.name] = not ns.SafeCall(function()
            local from = WindowFrom(m, s)
            local snap = s.snapshot and s.snapshot(from)
            if snap then value = { snapshot = snap, toText = s.snapshotText }
            else value = s.text and s.text(from) end
            if value == nil then value = s.get(from) end
        end)
        if s.copy then
            digests[s.name] = nil
            hashing[#hashing + 1] = Digester(s.name, value)
        else
            digests[s.name] = Store.Digest(value)
        end
    end
end

local verifyPending     -- the login check runs once the hashing is done

-- Finishes the login check now (the hashing too).
local function Settle()
    if not verifyPending then return end
    HashSome(nil)
    if hashFrame then hashFrame:Hide() end
    verifyPending = nil
    if not Store.Verify(false) then verifyWait = GetTime() end
end

hashFrame = CreateFrame("Frame")
hashFrame:Hide()
hashFrame:SetScript("OnUpdate", function()
    if HashSome(BUDGET_MS) then Settle() end
end)

-- Compares the loaded data with the seals of the last logout. `force`: stop
-- waiting for the BattleTag (seals that used it become "unknown").
function Store.Verify(force)
    local m = Meta()
    local tag = BattleTag()
    local now = time()
    local waiting = false
    for _, s in ipairs(Store.SEALS) do
        local rec = m.seals[s.name]
        local mark = m.edited[s.name]
        local markT = Tab(mark) and mark.t or nil
        -- The mark is part of the seal: compared as saved, dropped only after.
        local expired = Num(markT) and now - markT > s.keep * 86400
        if not Tab(rec) or rec.v ~= s.v or not Str(rec.h) then
            if expired then m.edited[s.name], mark = nil, nil end
            states[s.name] = mark and "edited" or "new"
        elseif digestFailed[s.name] or (s.copy and digests[s.name] == nil) then
            -- Our own error reading it, not an edit.
            states[s.name] = mark and "edited" or "unknown"
        elseif rec.bt and not tag then
            if force then states[s.name] = mark and "edited" or "unknown" else waiting = true end
        else
            local fresh = SealOf(s.name, digests[s.name] or "", m.salt, rec.bt and tag or nil, markT)
            if fresh ~= rec.h then
                m.edited[s.name] = { t = now }
                states[s.name] = "edited"
            elseif expired then
                m.edited[s.name] = nil
                states[s.name] = "ok"
            else
                states[s.name] = mark and "edited" or "ok"
            end
        end
    end
    if waiting then return false end
    verifyWait = nil
    return true
end

-- At logout (after every module): seals what will be shared next time.
function Store.SealAll()
    if not db() then return end
    -- An edit found at this login must be marked before the new seal covers it.
    Settle()
    local m = Meta()
    local tag = BattleTag()
    Store.NoteMe()
    for _, s in ipairs(Store.SEALS) do
        local digest
        local from = s.window and (time() - s.keep * 86400) or nil
        ns.SafeCall(function()
            local text = s.text and s.text(from)
            if text then digest = string.format("%08x%08x", Hash(text)) else digest = Store.Digest(s.get(from)) end
        end)
        local mark = m.edited[s.name]
        local markT = Tab(mark) and mark.t or nil
        if digest then
            m.seals[s.name] = { h = SealOf(s.name, digest, m.salt, tag, markT), t = time(), bt = tag and true or nil, v = s.v, from = from }
            m.since[s.name] = m.since[s.name] or time()
        else
            -- Our own error, not an edit: no seal (the next login reads "not
            -- sealed yet"; an edit mark already there stays), never a seal of
            -- nothing that the real data would then fail.
            m.seals[s.name] = nil
        end
    end
end

-- "ok" (matches the seal of the last logout), "edited" (changed outside
-- the game, within the mark's days), "new" (never sealed yet), "unknown"
-- (could not be checked), and when the seal chain began.
function Store.SealState(name)
    if not SEAL[name] then return nil end
    Settle()
    local m = db() and Meta()
    return states[name] or "unknown", m and m.since[name] or nil
end

---------------------------------------------------------------------------
-- Legacy
---------------------------------------------------------------------------
-- Top-level keys no longer used. [key] = why (removed at the next login), or
-- fn(value, data) that carries what is worth keeping into its new home first.
-- A key renamed or dropped goes here, so players who update lose nothing
-- silently and keep nothing that no code reads.
Store.RETIRED = {
    guildWhoBracket = "the /who level bracket setting was removed",
    versionAnnounced = "the version check no longer announces a release unprompted",
    -- The whisper limit used to be Guild's own.
    guildWhisperBurst = function(v, d) if d.outboxBurst == nil then d.outboxBurst = v end end,
}

-- Top-level keys written without a default (and not a store above).
-- tests/run.py fails when a scenario leaves a key that is not declared
-- anywhere, so the unknown-key sweep never takes data a module still uses.
Store.EXTRA_KEYS = {
    store = true, chars = true, errorLog = true, lastProbe = true, cleanAuto = true, cleanLast = true,
    fishAutoLootLast = true, fishSoundLast = true, fishSoundRestore = true, guildAckSeen = true,
    guildMessageIndex = true, guildMessages = true, guildMyNames = true, outboxBurst = true, profPlanProf = true,
    fishAutoLootRestore = true, craftTrackPos = true, craftQueuePos = true,
    sellJunkGrayDefault = true,   -- Sell junk's one-time switch to Gray only (0.34.4)
    overviewWidth = true,         -- the Overview's dragged width; nil = each tab's natural width (0.35.1)
    refusals = true,              -- this session's calls the game refused (Probe.lua: 3 kept, the rest counted) (0.35.2)
    panelCombatCheck = true,      -- the Overview's fight-start check: lockdown and protection, last 5 fights (0.36.10)
    refusalLog = true,            -- the game's refusals naming TALOD, one short line per name a session, last 20 (0.36.11)
}

local MAX_LEGACY = 100
local KEEP_KEYS = 50           -- a set-aside table with more top-level keys than this is described, not copied

-- Sets a whole store or setting aside without serializing a big one at login.
local function Aside(key, reason, v)
    if Tab(v) then
        local n = 0
        for _ in pairs(v) do n = n + 1 if n > KEEP_KEYS then break end end
        if n > KEEP_KEYS then v = "(a table of more than " .. KEEP_KEYS .. " entries: too big to keep)" end
    end
    -- Counted once as legacy, not again as an unreadable entry.
    local before = report and report.dropped
    Store.Quarantine(key, key, reason, v, true)
    if before then report.dropped = before end
end

local function Note(key, what, from, to)
    local list = Meta().legacy
    list[#list + 1] = { t = time(), key = key, what = what, from = from, to = to }
    while #list > MAX_LEGACY do table.remove(list, 1) end
    if report then
        report.legacy[#report.legacy + 1] = key
        if what ~= "updated" then report.cleared = report.cleared + 1 end
    end
end

-- "0.11.2" -> { 0, 11, 2 }; nil when it is not a version ("?", a dev string).
local function Parts(v)
    if not Str(v) or not v:match("^%d+[%.%d]*$") then return nil end
    local out = {}
    for n in v:gmatch("%d+") do out[#out + 1] = tonumber(n) end
    return out
end

-- -1 when a is older than b, 0 the same, 1 newer, nil when either is unreadable.
function Store.CompareVersions(a, b)
    local pa, pb = Parts(a), Parts(b)
    if not pa or not pb then return nil end
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x < y and -1 or 1 end
    end
    return 0
end

local function DefaultCopy(key)
    local d = ns.defaults and ns.defaults[key]
    if not Tab(d) then return d end
    local t = {}
    ns.CopyDefaults(t, d)
    return t
end

-- Every top-level key this version declares.
local function Known(key)
    return BY_KEY[key] ~= nil or (ns.defaults and ns.defaults[key] ~= nil) or Store.EXTRA_KEYS[key]
        or (ns.Main and ns.Main.POSITION_KEYS and ns.Main.POSITION_KEYS[key]) or false
end

Store.Known = Known

function Store.Unknown()
    local out = {}
    for key in pairs(db() or {}) do
        if not Known(key) and not Store.RETIRED[key] then out[#out + 1] = tostring(key) end
    end
    table.sort(out)
    return out
end

-- Before the stores are migrated. `older`: the file was saved by an older
-- version (or before versions were recorded): only then are undeclared keys
-- legacy. A newer version's keys are left alone, so going back a version
-- and forward again loses nothing.
local function SweepKeys(older)
    local d = db()
    for key, why in pairs(Store.RETIRED) do
        if d[key] ~= nil then
            if type(why) == "function" then ns.SafeCall(why, d[key], d) end
            Aside(key, "retired", d[key])
            d[key] = nil
            Note(key, type(why) == "string" and why or "carried over and removed")
        end
    end
    if older then
        for _, key in ipairs(Store.Unknown()) do
            Aside(key, "not used by this version", d[key])
            d[key] = nil
            Note(key, "not used by this version")
        end
    end
    -- A setting that changed shape (a switch that became a list, or back)
    -- would break whatever reads it: back to its default. Stores have checks.
    for key, def in pairs(ns.defaults or {}) do
        local v = d[key]
        if v ~= nil and not BY_KEY[key] and Tab(def) ~= Tab(v) then
            Aside(key, "setting of another shape", v)
            d[key] = DefaultCopy(key)
            Note(key, "reset to its default (its shape changed)")
        end
    end
end

-- A kept copy of a store beside the parked ones ("older" / "failed").
-- Each trip back to an older version or failed update adds one; past
-- MAX_KEPT copies of one kind of one store (each kind has its own cap, so
-- trips to an older version never push out a failed update's copy) the
-- oldest of that kind moves to the set-aside list, whole (serialized), so
-- the parked copies cannot pile up and nothing is deleted here (the
-- set-aside list has its own cap and cleanup rule). Returns the slot.
local MAX_KEPT = 3
Store.MAX_KEPT = MAX_KEPT
local function KeepCopy(m, key, kind, entry)
    local prefix, slots = key .. "#" .. kind, {}
    for slot, p in pairs(m.parked) do
        if type(slot) == "string" and slot:sub(1, #prefix) == prefix and Tab(p) then slots[#slots + 1] = slot end
    end
    table.sort(slots, function(a, b)
        local ta, tb = m.parked[a].t, m.parked[b].t
        ta, tb = Num(ta) and ta or 0, Num(tb) and tb or 0
        if ta ~= tb then return ta < tb end
        return a < b
    end)
    while #slots >= MAX_KEPT do
        local old = table.remove(slots, 1)
        local copy = m.parked[old]
        m.parked[old] = nil
        local before = report and report.dropped
        Store.Quarantine(key, old, "kept copy past the cap of " .. MAX_KEPT, Store.Serialize(copy), true, true)
        if before then report.dropped = before end
        Note(key, "moved the oldest kept copy (" .. old .. ") to the set-aside entries: " .. MAX_KEPT .. " are kept")
    end
    local n, slot = 1, key .. "#" .. kind
    while m.parked[slot] ~= nil do n = n + 1 slot = key .. "#" .. kind .. n end
    m.parked[slot] = entry
    return slot
end

-- One store before it is migrated. Returns the data and the version to
-- migrate from, or nil when it was cleared, parked or is new.
local function Bring(def, m)
    local key, d = def.key, db()
    local data = d[key]
    local parked = m.parked[key]
    -- A store a newer version saved, and this one can read it again.
    if Tab(parked) and Num(parked.v) and parked.v <= def.version then
        -- What the older version gathered meanwhile is kept whole beside the
        -- parked stores (a quarantine entry would keep only a size note of
        -- it). An older version's Bring looks only at parked[key], so it
        -- leaves this copy alone.
        if data ~= nil and not (Tab(data) and next(data) == nil) then
            local slot = KeepCopy(m, key, "older", { v = m.v[key] or 1, data = data, t = time(), ver = m.addon, older = true })
            Note(key, "kept whole what an older version gathered meanwhile (" .. slot .. ")")
        end
        data, d[key] = parked.data, parked.data
        m.v[key] = parked.v
        m.parked[key] = nil
        Note(key, "restored from version " .. tostring(parked.ver or "?"), parked.v, def.version)
    end
    if data == nil then return nil end
    -- Data saved before the handler existed is version 1.
    local from = m.v[key] or 1
    if from > def.version then
        -- This version cannot read it, and an older check would cut it to
        -- what it understands: keep it untouched for the newer version.
        m.parked[key] = { v = from, data = data, t = time(), ver = m.addon }
        d[key] = DefaultCopy(key)
        Note(key, "saved by a newer version: kept aside until it is back", from, def.version)
        return nil
    end
    if def.floor and from < def.floor then
        Aside(key, "too old to bring up to date (v" .. from .. ")", data)
        d[key] = DefaultCopy(key)
        Note(key, "cleared: saved in a format this version no longer reads", from, def.version)
        return nil
    end
    return data, from
end

-- The migration steps of one store; a failed step sets the store aside
-- (half-migrated data would break the windows that read it).
local function Migrate(def, data, from)
    for n = from + 1, def.version do
        local fn = def.migrate and def.migrate[n]
        if fn and not ns.SafeCall(fn, data) then
            -- Kept whole beside the parked stores (a quarantine entry keeps
            -- only a size note of a big table), as the failed step left it:
            -- steps before n were done, step n may be partly done.
            local slot = KeepCopy(Meta(), def.key, "failed", { v = n - 1, failed = n, data = data, t = time(), ver = ns.VERSION })
            Aside(def.key, "update to v" .. n .. " failed", "kept whole in store.parked." .. slot)
            db()[def.key] = DefaultCopy(def.key)
            Note(def.key, "cleared: the update to this version failed", from, def.version)
            return false
        end
    end
    if from < def.version then
        report.migrated[def.key] = from
        Note(def.key, "updated", from, def.version)
    end
    return true
end

-- A legacy note that is no loss (no "cleared" chat line for it).
local function Quiet(key, what, from, to)
    Note(key, what, from, to)
    if report then report.cleared = report.cleared - 1 end
end

-- A store's readers this load (def.needs: modules, each with `READS[key]`
-- at least the store's version). A /reload during an update's copy can load
-- the new Store.lua beside an old reader: the store then stays at its saved
-- version (no migration, no merge), the old reader reads what it knows, and
-- the next full load updates it.
local function Ready(def)
    for _, name in ipairs(def.needs or {}) do
        local mod = ns[name]
        local reads = Tab(mod) and Tab(mod.READS) and mod.READS[def.key]
        if not (Num(reads) and reads >= def.version) then return false end
    end
    return true
end
Store.Ready = Ready

-- A copy of saved data (no functions or cycles in a saved file; a table
-- reached twice stays one table).
local function DeepCopy(v, seen)
    if not Tab(v) then return v end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local out = {}
    seen[v] = out
    for k, x in pairs(v) do out[DeepCopy(k, seen)] = DeepCopy(x, seen) end
    return out
end

-- What an older version gathered while this store was parked (kept whole in
-- store.parked["<key>#older..."] by Bring), merged back oldest copy first:
-- the copy is brought up to this version, then def.merge(data, copy). Both
-- the parked copy and the store are worked on as copies and the store is
-- swapped in only when every step succeeded: a merge that fails part-way
-- would otherwise leave half its records in the store and the whole copy
-- parked, and the next load would add them again. A merged copy leaves the
-- parked list (its records are in the store now); one that fails stays
-- where it is, untouched, and so does the store (what the failed try set
-- aside is taken back: the copy still holds it).
-- A copy moved to the set-aside list past the cap (Store.IsKeptCopy) is
-- merged back the same way, then leaves that list; one that cannot be read
-- or merged stays there as it is.
local function MergeBack(def, m)
    if not def.merge or not Tab(db()[def.key]) then return end
    local prefix, slots, copies = def.key .. "#older", {}, {}
    local function Fits(p) return Tab(p) and p.older and Num(p.v) and p.v <= def.version end
    for slot, p in pairs(m.parked) do
        if Str(slot) and slot:sub(1, #prefix) == prefix and Fits(p) then
            slots[#slots + 1] = slot
            copies[slot] = p
        end
    end
    local q = Meta().quarantine
    for _, e in ipairs(q) do
        if Store.IsKeptCopy(e) and e.key == def.key and Str(e.path) and e.path:sub(1, #prefix) == prefix
            and e.mergeFailed ~= ns.VERSION then
            local ok, p = pcall(Store.Deserialize, e.value)
            if ok and Fits(p) then
                slots[#slots + 1] = e
                copies[e] = p
            end
        end
    end
    local function Name(x) return Str(x) and x or tostring(x.path) end
    table.sort(slots, function(a, b)
        local ta, tb = copies[a].t, copies[b].t
        ta, tb = Num(ta) and ta or 0, Num(tb) and tb or 0
        if ta ~= tb then return ta < tb end
        if Str(a) ~= Str(b) then return not Str(a) end      -- set aside first: older
        return Name(a) < Name(b)
    end)
    for _, slot in ipairs(slots) do
        local p = copies[slot]
        local qBefore, dropped = {}, report and report.dropped
        for i = 1, #q do qBefore[i] = q[i] end
        local copy, data = nil, nil
        local ok = ns.SafeCall(function() copy, data = DeepCopy(p.data), DeepCopy(db()[def.key]) end) and Tab(copy) and Tab(data)
        for n = p.v + 1, def.version do
            local fn = ok and def.migrate and def.migrate[n]
            if fn then ok = ns.SafeCall(fn, copy) end
        end
        if ok and def.check then
            ok = ns.SafeCall(function() copy = def.check(copy) end) and Tab(copy)
        end
        if ok then ok = ns.SafeCall(def.merge, data, copy) end
        if ok then
            db()[def.key] = data
            if Str(slot) then
                m.parked[slot] = nil
            else
                for i = #q, 1, -1 do if q[i] == slot then table.remove(q, i) break end end
            end
            Quiet(def.key, "merged back what an older version gathered meanwhile (" .. Name(slot) .. ")")
        else
            for i = 1, math.max(#q, #qBefore) do q[i] = qBefore[i] end
            if report then report.dropped = dropped end
            local mark = Str(slot) and p or slot
            if mark.mergeFailed ~= ns.VERSION then
                mark.mergeFailed = ns.VERSION
                Quiet(def.key, "could not merge back what an older version gathered (" .. Name(slot) .. "): kept as it was")
            end
        end
    end
end

-- The version a store's data has this session (nil before Load).
function Store.SavedVersion(key)
    local m = db() and db().store
    return Tab(m) and Tab(m.v) and m.v[key] or nil
end

-- What the last logins changed, newest last.
function Store.LegacyLog() return Meta().legacy end
function Store.Parked() return Meta().parked end

---------------------------------------------------------------------------
-- One character on two numbers (Forever, before 0.36.7)
---------------------------------------------------------------------------
-- Placed with neither surname nor realm readable, a character got a bare
-- "First" key and a second number (Store.SurnamelessKey now finds it by its
-- GUID). Its records are joined into its full "First Surname-Realm" entry:
-- only numbers whose registry entries hold the same GUID, never a key whose
-- GUID differs or is unknown. All or nothing: what a step changes is
-- copied first and put back when any step fails.
local function FullKey(k) return Str(k) and k:find(" ", 1, true) ~= nil and k:find("-", 1, true) ~= nil end
local function FirstOf(k) return Str(k) and (k:match("^(%S+) ") or k:match("^([^%-]+)")) or nil end

-- { { full = key, to = id, keys = { bare keys }, from = { ids } } }
-- An old "First-Realm" key with a recorded owner (chars.own) or one that two
-- characters wrote under (chars.shared) is never joined: those keep their
-- own record by design (see the Forever keys above).
function Store.SplitPairs()
    -- Read only: no registry yet (a first login) is nothing to join, and is
    -- left as it is (Chars() would make one at load).
    local c = db() and db().chars
    if not (Tab(c) and Tab(c.ids) and Tab(c.info)) then return {} end
    local groups = {}
    local own, shared = Tab(c.own) and c.own or {}, Tab(c.shared) and c.shared or {}
    for key, id in pairs(c.ids) do
        local i = c.info[id]
        if Str(key) and Num(id) and Tab(i) and Str(i.guid) and own[key] == nil and shared[key] == nil then
            groups[i.guid] = groups[i.guid] or {}
            table.insert(groups[i.guid], { key = key, id = id })
        end
    end
    local out = {}
    for _, list in pairs(groups) do
        local full, bare = {}, {}
        for _, e in ipairs(list) do
            if FullKey(e.key) then
                local known = false
                for _, f in ipairs(full) do if SameChar(f.key, e.key) then known = true end end
                if not known then full[#full + 1] = e end
            else
                bare[#bare + 1] = e
            end
        end
        -- One full name for the GUID: never two characters joined.
        if #full == 1 and #bare > 0 then
            local f, p = full[1], { full = full[1].key, to = full[1].id, keys = {}, from = {} }
            local seen = {}
            for _, b in ipairs(bare) do
                if FirstOf(b.key) == FirstOf(f.key) then
                    p.keys[#p.keys + 1] = b.key
                    if b.id ~= f.id and not seen[b.id] then seen[b.id] = true p.from[#p.from + 1] = b.id end
                end
            end
            if #p.keys > 0 then out[#out + 1] = p end
        end
    end
    table.sort(out, function(a, b) return a.to < b.to end)
    return out
end

-- Account, realm and guild stores: entries of number `from` become `to`.
local function SetC(e, f, from, to) if Tab(e) and e[f] == from then e[f] = to end end
local function EachIn(t, fn) for _, e in ipairs(Tab(t) and t or {}) do fn(e) end end
-- A packed string whose field `index` (or last field, index nil) is the number.
local function ReField(s, sep, index, from, to, tagged)
    if not Str(s) then return s end
    local f = Store.SplitList(s, sep)
    local i = index or #f
    local want = tagged and ("n" .. from) or tostring(from)
    if f[i] ~= want then return s end
    f[i] = tagged and ("n" .. to) or tostring(to)
    return table.concat(f, sep)
end
Store.RECHAR = {
    players = function(d, from, to)
        for _, rec in pairs(d) do
            if Tab(rec) then
                local pc = Tab(rec.pc) and rec.pc
                if pc and Tab(pc[from]) then
                    if Tab(pc[to]) then
                        for k, v in pairs(pc[from]) do if Num(v) then pc[to][k] = (Num(pc[to][k]) and pc[to][k] or 0) + v end end
                    else
                        pc[to] = pc[from]
                    end
                    pc[from] = nil
                end
                SetC(rec, "listBy", from, to)
                SetC(rec, "noteBy", from, to)
            end
        end
    end,
    journal = function(d, from, to) EachIn(d, function(e) SetC(e, "c", from, to) end) end,
    census = function(d, from, to)
        local pts = Tab(d.points) and d.points or {}
        local tail, new = ",#" .. from, ",#" .. to
        for i, p in ipairs(pts) do
            if Str(p) and p:sub(-#tail) == tail then pts[i] = p:sub(1, -#tail - 1) .. new end
        end
    end,
    prices = function(d, from, to) for _, r in pairs(d) do for _, e in pairs(Tab(r) and r or {}) do SetC(e, "c", from, to) end end end,
    ladders = function(d, from, to) for _, r in pairs(d) do for _, e in pairs(Tab(r) and r or {}) do SetC(e, "c", from, to) end end end,
    ahBids = function(d, from, to) for _, r in pairs(d) do for _, e in pairs(Tab(r) and r or {}) do SetC(e, "c", from, to) end end end,
    ahScanLog = function(d, from, to) EachIn(d, function(e) SetC(e, "c", from, to) end) end,
    fishing = function(f, from, to)
        local casts = Tab(f.casts) and f.casts or {}
        for i, s in ipairs(casts) do casts[i] = ReField(s, ",", CAST_CHAR, from, to) end
        EachIn(f.threats, function(t) SetC(t, "c", from, to) end)
        EachIn(f.sessions, function(s) SetC(s, "cid", from, to) end)
        SetC(f.session, "cid", from, to)
        for _, g in pairs(Tab(f.goals) and Tab(f.goals.first) and f.goals.first or {}) do SetC(g, "c", from, to) end
    end,
    guild = function(d, from, to)
        for _, g in pairs(Tab(d.guilds) and d.guilds or {}) do
            EachIn(g.log, function(e) SetC(e, "c", from, to) end)
            for _, r in pairs(Tab(g.recruits) and g.recruits or {}) do
                if Tab(r) then EachIn(r.chat, function(e) SetC(e, "c", from, to) end) end
            end
        end
    end,
    -- Kept per character number: moved whole; when both numbers hold a record
    -- the other one stays where it is (its export marks are its own).
    guildChat = function(d, from, to)
        for _, chars in pairs(Tab(d.guilds) and d.guilds or {}) do
            if Tab(chars) and chars[from] ~= nil and chars[to] == nil then chars[to], chars[from] = chars[from], nil end
        end
    end,
    groups = function(d, from, to)
        EachIn(d.list, function(s) SetC(s, "c", from, to) end)
        SetC(d.cur, "c", from, to)
        EachIn(d.exports, function(e) SetC(e, "c", from, to) end)
    end,
    audit = function(a, from, to)
        for _, c in pairs(Tab(a.chars) and a.chars or {}) do
            if Tab(c) then EachIn(c.snaps, function(s) SetC(s, "by", from, to) end) end
        end
    end,
    lootSeen = function(d, from, to)
        for _, list in ipairs({ d.kills, d.items }) do
            for k, s in pairs(Tab(list) and list or {}) do list[k] = ReField(s, "|", nil, from, to, true) end
        end
    end,
}

-- Char-scope stores: the bare key's record joins the full key's. Logs merge
-- in time order (the store's own merge); a store without one keeps the bare
-- key's record (the newer: used since the split) and sets the other aside
-- whole, never deleted.
local function JoinNames(def, d, bare, full)
    if not Tab(d) or d[bare] == nil then return end
    local b = d[bare]
    d[bare] = nil
    if d[full] == nil then
        d[full] = b
    elseif def.merge then
        def.merge(d, { [full] = b })
    else
        local before = report and report.dropped
        Store.Quarantine(def.key, def.key .. "." .. full, "joined with this character's other record (kept: the newer)", d[full], true, true)
        if before then report.dropped = before end
        d[full] = b
    end
end

-- The seals need nothing here: Store.Load takes their digests from the data
-- exactly as loaded, before this join, so the check compares the logout's
-- seal with what that logout sealed ("ok" stays "ok", "edited" stays
-- "edited"); the next logout seals the joined data.

-- The registry's own extras: chars.alias (bare key -> full key, both
-- strings) and chars.surnameLog (at most SURNAME_LOG readable lines). Anything
-- else there is set aside, never deleted.
function Store.CheckCharsExtras()
    local c = db() and db().chars
    if not Tab(c) then return end
    if c.alias ~= nil then
        if not Tab(c.alias) then
            Store.Quarantine("chars", "chars.alias", "not a list of names", c.alias)
            c.alias = nil
        else
            local bad = {}
            for k, v in pairs(c.alias) do if not (Str(k) and Str(v) and k ~= "" and v ~= "") then bad[#bad + 1] = k end end
            for _, k in ipairs(bad) do
                Store.Quarantine("chars", "chars.alias." .. tostring(k), "unreadable name", c.alias[k])
                c.alias[k] = nil
            end
        end
    end
    if c.surnameLog ~= nil then
        local log = c.surnameLog
        if not Tab(log) then
            Store.Quarantine("chars", "chars.surnameLog", "not a list", log)
            c.surnameLog = nil
            return
        end
        local keep, n = {}, 0
        for k, v in pairs(log) do
            if Num(k) and k >= 1 and k % 1 == 0 then n = math.max(n, k) end
            if not (Num(k) and k >= 1 and k % 1 == 0) then
                Store.Quarantine("chars", "chars.surnameLog." .. tostring(k), "unreadable line", v)
            end
        end
        for i = 1, n do
            local v = log[i]
            if SurnameLine(v) then keep[#keep + 1] = v
            elseif v ~= nil then Store.Quarantine("chars", "chars.surnameLog." .. i, "unreadable line", v) end
        end
        if #keep > SURNAME_LOG then
            local over = {}
            for i = 1, #keep - SURNAME_LOG do over[i] = keep[i] end
            Store.Quarantine("chars", "chars.surnameLog", "more than " .. SURNAME_LOG .. " lines: the oldest set aside", over)
            local last = {}
            for i = #keep - SURNAME_LOG + 1, #keep do last[#last + 1] = keep[i] end
            keep = last
        end
        c.surnameLog = keep
    end
end

-- Runs the joins; returns how many numbers were joined (0: nothing to do).
function Store.JoinSplit()
    local found = Store.SplitPairs()
    if #found == 0 then return 0 end
    local d, c = db(), Chars()
    -- What is touched, copied first.
    local touched, copies = {}, {}
    for _, def in ipairs(Store.DEFS) do
        local data = d[def.key]
        if data ~= nil then
            local hit = false
            for _, p in ipairs(found) do
                if def.scope == "char" then
                    for _, k in ipairs(p.keys) do if Tab(data) and data[k] ~= nil then hit = true end end
                elseif Store.RECHAR[def.key] and def.byChar and #p.from > 0 then
                    local want = {}
                    for _, id in ipairs(p.from) do want[id] = true end
                    ns.SafeCall(function() def.byChar(data, function(id) if want[id] then hit = true end end) end)
                    -- byChar counts the main lists only: the stores whose other fields carry a number are always walked.
                    if def.key == "players" or def.key == "fishing" or def.key == "guild" or def.key == "groups" then hit = true end
                end
            end
            if hit then touched[#touched + 1] = def copies[def.key] = DeepCopy(data) end
        end
    end
    -- Already joined (the bare key names the full entry) and nothing written
    -- under the bare key since (an older version writes there): nothing to do.
    local numbers = 0
    for _, p in ipairs(found) do numbers = numbers + #p.from end
    if numbers == 0 and #touched == 0 then return 0 end
    local charsCopy, cleanedCopy = DeepCopy(d.chars), DeepCopy(Meta().cleaned)
    local q = Meta().quarantine
    local qn = #q
    local ok = ns.SafeCall(function()
        for _, p in ipairs(found) do
            for _, def in ipairs(touched) do
                local data = d[def.key]
                if def.scope == "char" then
                    for _, k in ipairs(p.keys) do JoinNames(def, data, k, p.full) end
                else
                    for _, from in ipairs(p.from) do Store.RECHAR[def.key](data, from, p.to) end
                end
            end
            for _, from in ipairs(p.from) do EachIn(Meta().cleaned, function(e) SetC(e, "c", from, p.to) end) end
            -- The registry: every bare key names the full entry; the old
            -- number keeps its name (an older version still reads records it
            -- tagged) but no GUID, so it is never joined again.
            local info = c.info[p.to] or {}
            c.info[p.to] = info
            for _, from in ipairs(p.from) do
                local o = c.info[from]
                if Tab(o) then
                    if Num(o.first) and (not Num(info.first) or o.first < info.first) then info.first = o.first end
                    if Num(o.last) and (not Num(info.last) or o.last > info.last) then info.last = o.last end
                    o.guid, o.joined = nil, p.to
                end
            end
            c.alias = Tab(c.alias) and c.alias or {}
            for _, k in ipairs(p.keys) do c.ids[k], c.alias[k] = p.to, p.full end
        end
    end)
    if not ok then
        for _, def in ipairs(touched) do d[def.key] = copies[def.key] end
        d.chars, Meta().cleaned = charsCopy, cleanedCopy
        for i = #q, qn + 1, -1 do q[i] = nil end
        Store.Quarantine("chars", "chars", "joining one character's two records failed: left as it was", nil)
        return 0
    end
    local n = 0
    for _, p in ipairs(found) do n = n + #p.from end
    if n > 0 then
        ns.Print("characters whose surname loaded late were saved twice; their data is joined again.")
    end
    return n
end

---------------------------------------------------------------------------
-- Load
---------------------------------------------------------------------------
-- Runs once, before the modules start: seals are checked against the data
-- exactly as it was loaded, then each store is migrated and checked.
-- `fresh`: no saved data existed (a first install). Automatic cleanup is
-- decided here once: on for a first install, off for an update, so an
-- update never deletes data its owner did not agree to.
function Store.Load(fresh)
    if not db() then return end
    if db().cleanAuto == nil then db().cleanAuto = fresh and true or false end
    report = { dropped = 0, migrated = {}, legacy = {}, cleared = 0 }
    for k in pairs(states) do states[k] = nil end
    local m = Meta()
    DigestAll()
    Store.Me()
    -- Older: saved by an older version, or before the version was recorded.
    local cmp = Store.CompareVersions(m.addon, ns.VERSION)
    local older = not fresh and (m.addon == nil or cmp == -1)
    ns.SafeCall(SweepKeys, older)
    for _, def in ipairs(Store.DEFS) do
        local data, from = Bring(def, m)
        local ready = Ready(def)
        if data ~= nil and not ready and from < def.version then
            -- An old reader is loaded: left at its version for it (the
            -- check takes both shapes), updated by the next full load.
            if def.check then
                local checked, ran = nil, false
                ns.SafeCall(function() checked, ran = def.check(data), true end)
                if ran then db()[def.key] = checked end
            end
            m.v[def.key] = from
            Quiet(def.key, "left at v" .. from .. " for this load: a file that reads it is from an older version", from, def.version)
        else
            if data ~= nil and Migrate(def, data, from) and def.check then
                local checked, ran = nil, false
                ns.SafeCall(function() checked, ran = def.check(data), true end)
                if ran then db()[def.key] = checked end
            end
            m.v[def.key] = def.version
            if ready then MergeBack(def, m) end
        end
    end
    ns.SafeCall(Store.CheckCharsExtras)
    -- After every store is at this version; the seals' digests were taken
    -- above (DigestAll), from the data as loaded.
    ns.SafeCall(Store.JoinSplit)
    -- A newer file stays marked newer, so its keys are never swept.
    if cmp ~= 1 then m.addon = ns.VERSION end
    verifyPending = true
    if hashing[1] then hashFrame:Show() else Settle() end
    local done = report
    report = nil
    if done.cleared > 0 then
        ns.Print("saved data from another version: " .. done.cleared .. " old part" .. (done.cleared == 1 and " was" or "s were")
            .. " cleared or kept aside (" .. ns.Cmd.Text("data") .. " lists them).")
    end
    if done.dropped > 0 then
        ns.Print(done.dropped .. " unreadable saved entr" .. (done.dropped == 1 and "y was" or "ies were")
            .. " set aside (" .. ns.Cmd.Text("data") .. " shows them).")
    end
    return done
end

-- For Cleanup.lua: the set-aside list and the log of cleanup runs.
function Store.Quarantined() return Meta().quarantine end

-- Deletes the set-aside entries but the kept copies of whole saved data
-- (Store.IsKeptCopy: the only copy of older gold / gear history, merged back
-- when their store can take them). Returns how many went and how many stay.
function Store.ClearSetAside()
    local q = Meta().quarantine
    local j, n = 0, 0
    for i = 1, #q do
        local e = q[i]
        if Store.IsKeptCopy(e) then
            j = j + 1
            q[j] = e
        else
            n = n + 1
        end
    end
    for i = #q, j + 1, -1 do q[i] = nil end
    return n, j
end

-- Set-aside entries a delete would remove (all but kept copies), and kept copies.
function Store.SetAsideCounts()
    local q = Meta().quarantine
    local kept = 0
    for _, e in ipairs(q) do if Store.IsKeptCopy(e) then kept = kept + 1 end end
    return #q - kept, kept
end
function Store.CleanLog() return Meta().cleaned end

---------------------------------------------------------------------------
-- Report: account and characters
---------------------------------------------------------------------------
-- { { def, total, chars = { [id or "?"] = n } } } for every defined store.
function Store.Report()
    local out = {}
    for _, def in ipairs(Store.DEFS) do
        local data = db()[def.key]
        local row = { def = def, total = 0, chars = {} }
        if data ~= nil then
            row.total = def.count and def.count(data) or 0
            if def.byChar then
                def.byChar(data, function(id, n)
                    local k = id or "?"
                    row.chars[k] = (row.chars[k] or 0) + (n or 1)
                end)
            end
        end
        out[#out + 1] = row
    end
    return out
end

local STATE_TEXT = { ok = "sealed, unchanged", edited = "EDITED outside the game", new = "not sealed yet (seals at logout)",
    unknown = "not checked (BattleTag not readable)" }
Store.STATE_TEXT = STATE_TEXT

function Store.ReportText()
    local lines = { ns.NAME .. " " .. tostring(ns.VERSION) .. " saved data", "" }
    lines[#lines + 1] = "Characters:"
    for _, c in ipairs(Store.Chars()) do
        local i = c.info
        lines[#lines + 1] = string.format("  #%d %s%s  level %s %s%s", c.id, c.name, Store.IsMe(c.id) and " (you)" or "",
            tostring(i.level or "?"), tostring(i.class or "?"), i.last and ("  last " .. date("%Y-%m-%d", i.last)) or "")
    end
    local shared = Chars().shared
    if Tab(shared) and next(shared) then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "Records two characters shared before 0.32.0 (one first name on one realm; kept as they were, not merged):"
        for short, rec in pairs(shared) do
            local names = Tab(rec) and Tab(rec.names) and table.concat(rec.names, ", ") or "?"
            lines[#lines + 1] = string.format("  %s: %s; each now keeps its own record", tostring(short), names)
        end
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Stores (entries: account / by character):"
    for _, row in ipairs(Store.Report()) do
        local parts = {}
        for _, c in ipairs(Store.Chars()) do
            if row.chars[c.id] then parts[#parts + 1] = c.name .. " " .. row.chars[c.id] end
        end
        if row.chars["?"] then parts[#parts + 1] = "unknown " .. row.chars["?"] end
        lines[#lines + 1] = string.format("  %s [%s, v%d]: %d%s", row.def.label, row.def.scope, row.def.version, row.total,
            #parts > 0 and ("  (" .. table.concat(parts, ", ") .. ")") or "")
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Shared with officers (tamper seal):"
    for _, s in ipairs(Store.SEALS) do
        local state, since = Store.SealState(s.name)
        lines[#lines + 1] = "  " .. s.name .. ": " .. (STATE_TEXT[state] or state) .. (since and ("  (sealed since " .. date("%Y-%m-%d", since) .. ")") or "")
    end
    local legacy = Meta().legacy
    if #legacy > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "Data from other versions (updated or cleared, newest last):"
        for i = math.max(1, #legacy - 30), #legacy do
            local e = legacy[i]
            lines[#lines + 1] = string.format("  %s  %s: %s%s", date("%Y-%m-%d %H:%M", e.t or 0), tostring(e.key), tostring(e.what),
                e.from and e.to and string.format(" (v%s -> v%s)", tostring(e.from), tostring(e.to)) or "")
        end
    end
    for key, p in pairs(Meta().parked) do
        if Tab(p) and p.failed then
            lines[#lines + 1] = string.format("  update failed, kept whole as it stopped: %s (v%s, step to v%s, %s)", tostring(key),
                tostring(p.v), tostring(p.failed), date("%Y-%m-%d", Num(p.t) and p.t or 0))
        elseif Tab(p) and p.older then
            lines[#lines + 1] = string.format("  gathered while an older version ran, kept whole: %s (v%s, %s)", tostring(key),
                tostring(p.v), date("%Y-%m-%d", Num(p.t) and p.t or 0))
        else
            lines[#lines + 1] = string.format("  kept for a newer version: %s (v%s, from %s)", tostring(key), tostring(Tab(p) and p.v), tostring(Tab(p) and p.ver or "?"))
        end
    end
    local q = Meta().quarantine
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Set aside (unreadable entries, newest last): " .. #q
    for i = math.max(1, #q - 40), #q do
        local e = q[i]
        lines[#lines + 1] = string.format("  %s  %s  %s: %s", date("%Y-%m-%d %H:%M", e.t or 0), tostring(e.path), tostring(e.reason),
            tostring(e.value):sub(1, 200))
    end
    return table.concat(lines, "\n")
end

local function Slash(command, rest)
    if command ~= "data" then return false end
    local arg = ((rest or ""):match("^(%S*)") or ""):lower()
    if arg == "clear" then
        local n, kept = Store.ClearSetAside()
        ns.Print(n .. " set-aside entries deleted." .. (kept > 0 and (" " .. kept .. " kept copies of whole saved data stay "
            .. "(merged back when that data can take them).") or ""))
    elseif ns.Probe and ns.Probe.ShowText then
        ns.Probe.ShowText(Store.ReportText())
    else
        ns.Print(Store.ReportText())
    end
    return true
end

ns.RegisterModule("Store", {
    tick = function()
        if not meId then Store.Me() end     -- Forever: placed once the surname is readable
        if not meId then SayWaiting() end
        if guessed then Reattach() end
        if verifyWait and (BattleTag() or GetTime() - verifyWait >= BT_WAIT) then Store.Verify(true) end
    end,
    events = { "PLAYER_LEVEL_UP", "PLAYER_ENTERING_WORLD" },
    onEvent = function(event, ...)
        if event == "PLAYER_ENTERING_WORLD" then
            if not inWorld then
                local initial, reloading = ...
                loadAt = time()
                loadKind = initial == true and "login" or reloading == true and "reload" or "?"
            end
            inWorld = inWorld or GetTime()
            if not meId then Store.Me() return end
            -- Placed before entering the world (the full name was readable).
            LogSurname()
        end
        Store.NoteMe()
    end,
    slash = Slash,
})
