-- The Loot sign-off fixture (fixture_loot_signoff.lua) recorded through the
-- addon's own code and written out for an emulated client:
--   TALOD_FIXTURE_OUT=<dir> python tests/run.py --only loot_fixture_export
-- writes <dir>/fixture.lua (TALODDB as the game saves it: the wishlist, the
-- kills seen, the character registry) and <dir>/world.json (the warrior, his
-- gear, and the stat amounts of every item the screens show). Without the
-- variable it only checks that the fixture records.
local scenarios, T = ...
local check = T.check
local HERE = ((debug.getinfo(1, "S").source or ""):gsub(string.char(92), "/"):match("^@(.*)/[^/]+$")) or (ADDON_DIR .. "/tests")
local F = dofile(HERE .. "/fixture_loot_signoff.lua")

local function Keys(t)
    local out = {}
    for k in pairs(t) do out[#out + 1] = k end
    table.sort(out, function(a, b)
        if type(a) == type(b) and (type(a) == "number" or type(a) == "string") then return a < b end
        return type(a) == "number"
    end)
    return out
end

local function Lua(v, indent)
    indent = indent or ""
    local t = type(v)
    if t == "string" then return string.format("%q", v) end
    if t == "number" or t == "boolean" then return tostring(v) end
    if t ~= "table" then return "nil" end
    local inner = indent .. "    "
    local parts = {}
    for _, k in ipairs(Keys(v)) do
        local key = type(k) == "string" and k:match("^[%a_][%w_]*$") and k or ("[" .. Lua(k) .. "]")
        parts[#parts + 1] = inner .. key .. " = " .. Lua(v[k], inner) .. ","
    end
    if #parts == 0 then return "{}" end
    return "{\n" .. table.concat(parts, "\n") .. "\n" .. indent .. "}"
end

local function Json(v, indent)
    indent = indent or ""
    local t = type(v)
    if t == "string" then return '"' .. v:gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"' end
    if t == "number" then return (v == math.floor(v) and string.format("%d", v)) or string.format("%.4g", v) end
    if t == "boolean" then return tostring(v) end
    if t ~= "table" then return "null" end
    local inner = indent .. "  "
    if #v > 0 then
        local parts = {}
        for _, x in ipairs(v) do parts[#parts + 1] = Json(x, inner) end
        return "[" .. table.concat(parts, ", ") .. "]"
    end
    local parts = {}
    for _, k in ipairs(Keys(v)) do parts[#parts + 1] = inner .. Json(tostring(k)) .. ": " .. Json(v[k], inner) end
    if #parts == 0 then return "{}" end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
end

-- A Forever login as the emulated client's character (its name, realm and GUID).
local function Boot()
    local P = F.PLAYER
    MOCK.iface = 16001
    MOCK.units.player = { exists = true, guid = P.guid, name = P.name, level = P.level, faction = P.faction }
    GetRealmName = function() return P.realm end
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.Tick(0.3)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD", true, false)
    -- The character key is settled once the wait for a surname is over.
    for _ = 1, (ns.Store.SURNAME_WAIT or 60) + 2 do MOCK.Tick(1) end
    return ns
end

scenarios.loot_fixture_export = function()
    local ns = Boot()
    check(ns.Store.Me() ~= nil, "the character has a key")
    F.ApplyMock(ns)
    F.Record(ns)
    MOCK.Tick(1)
    local L = ns.Loot
    for _, id in ipairs(F.WISHES) do check(L.Wish(id), "wished " .. id) end
    local herod = L.Bosses(1893)[1]
    check(herod and herod.id == F.KILLS[1].boss, "Herod is the Cathedral's first boss")
    local ids = F.ItemIds(ns)
    check(#ids > 60, "items of the six places: " .. #ids)
    MOCK.FireEvent("PLAYER_LOGOUT")
    local out = os.getenv("TALOD_FIXTURE_OUT")
    if not out or out == "" then return end
    local P = F.PLAYER
    local items = {}
    for _, id in ipairs(ids) do
        local d = F.ItemData(ns, id)
        if d then
            local e = { stats = d.stats }
            if d.damage then e.damage, e.speed = d.damage, d.speed end
            items[tostring(id)] = e
        end
    end
    local known = {}
    for _, sp in ipairs(F.KNOWN_SPELLS) do known[tostring(sp)] = true end
    local equipped = {}
    for slot, id in pairs(F.EQUIPPED) do equipped[tostring(slot)] = id end
    local world = {
        realm = P.realm,
        player = { name = P.name, guid = P.guid, class = P.class, race = P.race, sex = P.sex, level = P.level,
            stats = P.stats, armor = P.armor, attackPower = P.attackPower, attackSpeed = P.attackSpeed, damage = P.damage,
            crit = P.crit, dodge = P.dodge, parry = P.parry, knownSpells = known },
        equipped = equipped,
        items = items,
    }
    local f = assert(io.open(out .. "/fixture.lua", "w"))
    f:write("-- Loot sign-off fixture: " .. P.name .. ", level " .. P.level .. " " .. P.class:lower() .. " (tests/fixture_loot_signoff.lua)\n")
    f:write("TALODDB = " .. Lua(TALODDB) .. "\n")
    f:close()
    f = assert(io.open(out .. "/world.json", "w"))
    f:write(Json(world) .. "\n")
    f:close()
end
