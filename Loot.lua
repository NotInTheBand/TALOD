-- TALOD - Loot: where gear comes from (bosses, trash, rares, world mobs,
-- quests, crafting), for the Loot page, tooltips and the wishlist.
-- Game first: whatever the client answers at run time (item names, stats,
-- slots, quality; zone and instance names; quest titles) is read from it;
-- LootData.lua (tools/gen_loot.py) fills only what it cannot answer: which
-- creature drops what and the Classic chance, bosses, rares and their camps,
-- quests that reward gear, and a compact item row so lists and the search
-- work before the client has loaded an item.
--
-- Two sections: data access (reads LootData.lua) and the core under it: the
-- saved stores (declared in Store.lua), the wishlist, drops you saw in your
-- own loot windows, the wishlist drop alert, the item tooltip lines,
-- waypoints, the item menu, Settings › Loot and /talod loot.
-- This file is new: until a game restart loads it, nothing else may need it
-- (every caller checks ns.Loot first). Its stores and settings are declared
-- in Store.lua and Core.lua, so a /reload without it keeps them as they are.

local ADDON_NAME, ns = ...
local Loot = ns.Loot or {}
ns.Loot = Loot

---------------------------------------------------------------------------
-- Data access
---------------------------------------------------------------------------
-- Every accessor works without LootData.lua (a game restart is needed the
-- first time it ships): it then answers empty lists and nil. Nothing here
-- runs at login; decoded rows are built on first use and kept as memos
-- (keyed by the data version, so they never go stale).

local S = ns.Secret
local Data = ns.Data
local tonumber, tostring, type, pairs, ipairs = tonumber, tostring, type, pairs, ipairs
local strfind, strsub, strlower, strgmatch, strmatch = string.find, string.sub, string.lower, string.gmatch, string.match
-- Forever has only C_Item.GetItemInfo; older clients only the global. Looked up at each call.
local function ItemInfoFn() return (C_Item and C_Item.GetItemInfo) or GetItemInfo end

local BUCKET = 256
local KIND = { d = "dungeon", r = "raid" }
local DATA_KEY = "nodata"

local function D() return ns.LOOT_DATA end
local function Key()
    local d = D()
    return d and ("v" .. tostring(d.v) .. d.generated) or DATA_KEY
end
local function Memo(name, build) return Data.Memo(name, Key(), build) end

local function Split(s, sep)
    local out = {}
    if not s or s == "" then return out end
    local pattern = "([^" .. sep .. "]*)"
    local i = 0
    for part in strgmatch(s .. sep, pattern .. sep) do
        i = i + 1
        out[i] = part
    end
    return out
end

local function Num(s) return tonumber(s) end

-- The line of `id` in a bucketed table ("\n<id>\t...") as its fields, or nil.
local function Line(tbl, id)
    id = tonumber(id)
    if not (tbl and id) then return nil end
    local bucket = tbl[math.floor(id / BUCKET)]
    if not bucket then return nil end
    local key = "\n" .. id .. "\t"
    local a = strfind(bucket, key, 1, true)
    if not a then return nil end
    local b = strfind(bucket, "\n", a + 1, true)
    return Split(strsub(bucket, a + #key, (b or #bucket + 1) - 1), "\t")
end

-- Only the first field (the name) of `id`'s line, or nil: a list showing a name
-- reads no more (a creature's whole record makes a table per camp).
local function FirstField(tbl, id)
    id = tonumber(id)
    if not (tbl and id) then return nil end
    local bucket = tbl[math.floor(id / BUCKET)]
    if not bucket then return nil end
    local key = "\n" .. id .. "\t"
    local a = strfind(bucket, key, 1, true)
    if not a then return nil end
    local s = a + #key
    local b = strfind(bucket, "[\t\n]", s)
    return strsub(bucket, s, (b or #bucket + 1) - 1)
end

-- Every line of a bucketed table: fn(id, rest) for each, Data.Step between.
local function EachLine(tbl, fn)
    if not tbl then return end
    for _, bucket in pairs(tbl) do
        for id, rest in strgmatch(bucket, "\n?(%d+)\t([^\n]*)") do
            fn(tonumber(id), rest)
        end
        Data.Step()
    end
end

local function IdList(s)
    local out = {}
    for part in strgmatch(s or "", "[^,]+") do out[#out + 1] = tonumber(part) or part end
    return out
end

-- "x,y;x,y" in thousandths -> { { x = 0.452, y = 0.613 }, ... }.
local function Camps(s)
    local out = {}
    for x, y in strgmatch(s or "", "(%d+),(%d+)") do out[#out + 1] = { x = tonumber(x) / 1000, y = tonumber(y) / 1000 } end
    return out
end

local function GameText(fn, ...)
    local v = S.Call(fn, ...)
    if type(v) == "string" and v ~= "" then return v end
end

---------------------------------------------------------------------------
-- Instances
---------------------------------------------------------------------------
local MAX_LEVEL = 60

-- A level band the client gives, when it looks like one: whole numbers, 1..MAX_LEVEL, min <= max,
-- no wider than 20 levels (a scaling dungeon answers 1-60 or 0s: not a band).
local function Band(lo, hi)
    lo, hi = S.Value(lo), S.Value(hi)
    if type(lo) ~= "number" or type(hi) ~= "number" then return nil end
    if lo < 1 or hi > MAX_LEVEL or lo > hi or hi - lo > 20 or lo ~= math.floor(lo) or hi ~= math.floor(hi) then return nil end
    return lo, hi
end

-- The group finder's answer for an instance (GetLFGDungeonInfo: name, type, subtype, min, max, rec,
-- minRec, maxRec, expansion, group, texture, difficulty, maxPlayers): the recommended band (else the
-- entry band) and the group size. Only on Forever, whose LFGDungeons ids the generator wrote; only
-- for an instance that is its entry alone (never a wing). [VERIFY] in game: /talod probe.
local function LfgInfo(lfg)
    if not (lfg and ns.IS_FOREVER and GetLFGDungeonInfo) then return nil end
    local _, _, _, minL, maxL, _, minRec, maxRec, _, _, _, _, maxPlayers = S.CallMulti(13, GetLFGDungeonInfo, lfg)
    local lo, hi = Band(minRec, maxRec)
    if not lo then lo, hi = Band(minL, maxL) end
    local size = S.Value(maxPlayers)
    if type(size) ~= "number" or size < 1 or size > 40 then size = nil end
    return lo, hi, size
end

local function DecodeInstance(id, s)
    local f = Split(s, "|")
    local ex, ey = strmatch(f[8] or "", "(%d+),(%d+)")
    local mapID = Num(f[9])
    local inst = {
        id = id, kind = KIND[f[1]] or f[1], name = f[2], dataName = f[2], minLevel = Num(f[3]), maxLevel = Num(f[4]),
        enterLevel = Num(f[5]), size = Num(f[6]), zone = Num(f[7]), map = mapID, forever = f[10] == "f",
        short = Split(f[11], ","), art = Split(f[12], ","), loadingScreen = Num(f[13]), lfg = Num(f[14]),
        source = "generated", levelSource = "generated", sizeSource = "generated",
    }
    if ex and inst.zone then inst.entrance = { zone = inst.zone, x = tonumber(ex) / 1000, y = tonumber(ey) / 1000 } end
    -- The client's own (localized) name for a whole map; wings keep ours ("Scarlet Monastery: Library").
    if mapID == id then
        local name = GetRealZoneText and GameText(GetRealZoneText, mapID)
        if name then inst.name, inst.nameSource = name, "game" end
    end
    -- Level band and size from the group finder where the client answers; the generated ones otherwise.
    local lo, hi, size = LfgInfo(inst.lfg)
    if lo then inst.minLevel, inst.maxLevel, inst.levelSource = lo, hi, "game" end
    if size then inst.size, inst.sizeSource = size, "game" end
    return inst
end

local function AllInstances()
    return Memo("lootInstances", function()
        local d, byId, list = D(), {}, {}
        for id, s in pairs(d and d.inst or {}) do
            local inst = DecodeInstance(id, s)
            byId[id] = inst
            list[#list + 1] = inst
        end
        table.sort(list, function(a, b)
            local la, lb = a.minLevel or 999, b.minLevel or 999
            if la ~= lb then return la < lb end
            return a.name < b.name
        end)
        return { byId = byId, list = list }
    end)
end

-- kind: "dungeon", "raid" or nil (all), ordered by level (Forever-only ones, level unknown, last).
function Loot.Instances(kind)
    local all = AllInstances().list
    if not kind then return all end
    local out = {}
    for _, inst in ipairs(all) do
        if inst.kind == kind then out[#out + 1] = inst end
    end
    return out
end

function Loot.Instance(id) return AllInstances().byId[tonumber(id) or id] end

-- The instances on one game map (GetInstanceInfo's map id): one, or the wings of it.
function Loot.InstancesOnMap(mapID)
    local out = {}
    for _, inst in ipairs(AllInstances().list) do
        if inst.map == mapID then out[#out + 1] = inst end
    end
    return out
end

---------------------------------------------------------------------------
-- Creatures (bosses, trash, rares, world mobs)
---------------------------------------------------------------------------
local RANK = { [0] = "normal", [1] = "elite", [2] = "rare elite", [3] = "boss", [4] = "rare" }

-- "item:chance[:A|H],..." -> rows { item, chance, side = "A" | "H" | nil }. A side is one
-- faction's loot (the Classic database's team condition: Paladin tier and librams for the
-- Alliance, Shaman tier and totems for the Horde) with that faction's own chance; an item
-- whose chance differs per faction has one row per side. Which side a player sees is the
-- core's choice (Loot.SideShown), never the data's.
local SIDE_NAME = { A = "Alliance", H = "Horde" }
Loot.SIDE_NAME = SIDE_NAME

local function Drops(s)
    local out = {}
    for item, chance, side in strgmatch(s or "", "(%d+):([%d%.]+):?(%a?)") do
        out[#out + 1] = { item = tonumber(item), chance = tonumber(chance), side = SIDE_NAME[side] and side or nil }
    end
    return out
end

-- { id, name, level, minLevel, maxLevel, display, rank, rare, instance | zone, camps, drops }
function Loot.Creature(cid)
    local d = D()
    local f = Line(d and d.cre, cid)
    if not f then return nil end
    local lo, hi = strmatch(f[2] or "", "^(%d+)%-?(%d*)$")
    local rank = Num(f[4]) or 0
    local c = { id = tonumber(cid), name = f[1], minLevel = Num(lo), maxLevel = Num(hi) or Num(lo), display = Num(f[3]),
        rank = rank, rankName = RANK[rank], rare = rank == 2 or rank == 4, source = "generated" }
    c.level = c.minLevel
    if c.display == 0 then c.display = nil end
    local wk, wid = strmatch(f[5] or "", "^(%a)(%d+)$")
    if wk == "i" then c.instance = tonumber(wid) elseif wk == "z" then c.zone = tonumber(wid) end
    c.dropText, c.camps = f[6], Camps(f[7])
    return c
end

local function BossKey(instanceId)
    local d = D()
    return d and d.boss and d.boss[instanceId]
end

-- Bosses in order: { id (creature id; a Forever boss with no known creature is -encounter id),
-- name, level, display, rare, order, encounter }.
function Loot.Bosses(instanceId)
    instanceId = tonumber(instanceId) or instanceId
    return Memo("lootBosses:" .. tostring(instanceId), function()
        local out = {}
        for i, entry in ipairs(Split(BossKey(instanceId), ",")) do
            local enc, name = strmatch(entry, "^e(%d+)=(.*)$")
            if enc then
                out[#out + 1] = { id = -tonumber(enc), encounter = tonumber(enc), name = name, order = i, source = "client" }
            else
                -- "r<cid>": a rare of the instance, after the bosses; a listed boss is a boss whatever its rank.
                local rare, cid = strmatch(entry, "^(r?)(%d+)$")
                local c = Loot.Creature(cid)
                if c then
                    c.order, c.rare = i, rare == "r"
                    out[#out + 1] = c
                end
            end
        end
        return out
    end)
end

local function CreatureKind(c)
    if c.instance then
        for _, b in ipairs(Loot.Bosses(c.instance)) do
            if b.id == c.id then return b.rare and "rare" or "boss" end
        end
        return "trash"
    end
    return c.rare and "rare" or "mob"
end

-- A place's drops from broad shared tables (D.shared: zone-wide drops, the world bosses' random
-- blues): rows { item, chance (best chance among the place's creatures), kind = "shared", place,
-- instance | zone }. Never part of a creature's own drops.
local function SharedDrops(place)
    local d = D()
    local out = Drops(d and d.shared and d.shared[place])
    local inInstance = d and d.inst and d.inst[place] ~= nil
    local inst = inInstance and Loot.Instance(place)
    for _, row in ipairs(out) do
        row.kind, row.place = "shared", place
        if inInstance then row.instance = place else row.zone = place end
        if inst and inst.forever then row.chance = nil end
    end
    return out
end

-- A quest's reward items as rows { item, chance = nil, guaranteed = true, kind = "quest", quest, choice }:
-- a quest reward is certain once the quest is done (choice = one of the rewards to pick), never an
-- unknown chance.
local function QuestRows(q, out, seen)
    out = out or {}
    if not q then return out end
    for _, list in ipairs({ { q.reward, false }, { q.choice, true } }) do
        for _, item in ipairs(list[1] or {}) do
            if type(item) == "number" and not (seen and seen[item]) then
                if seen then seen[item] = true end
                out[#out + 1] = { item = item, kind = "quest", quest = q.id, choice = list[2], guaranteed = true }
            end
        end
    end
    return out
end

-- Rows { item, chance (Classic %, or nil when unknown), kind, from = creature id }.
-- sourceKind: "boss" / "rare" / "mob" / "creature" (id = creature id; kind "boss" | "trash" | "rare" |
-- "mob"), "trash" (id = instance: each item once, with its best chance and the creature that gives
-- it), "instance" (bosses + trash), "shared" (id = instance or zone: its shared drops, kind "shared",
-- see SharedDrops), "quest" (id = quest id) / "quests" (id = instance or zone, each item once): quest
-- rewards, kind "quest", no chance, guaranteed = true.
function Loot.Drops(sourceKind, id)
    id = tonumber(id) or id
    if sourceKind == "shared" then
        return Memo("lootDrops:shared:" .. tostring(id), function() return SharedDrops(id) end)
    end
    if sourceKind == "quest" then
        return QuestRows(Loot.Quest(id))
    end
    if sourceKind == "quests" then
        return Memo("lootDrops:quests:" .. tostring(id), function()
            local out, seen = {}, {}
            for _, q in ipairs(Loot.Quests(id)) do QuestRows(q, out, seen) end
            return out
        end)
    end
    if sourceKind == "trash" or sourceKind == "instance" then
        return Memo("lootDrops:" .. sourceKind .. ":" .. tostring(id), function()
            local out, best = {}, {}
            if sourceKind == "instance" then
                for _, b in ipairs(Loot.Bosses(id)) do
                    for _, row in ipairs(Loot.Drops("creature", b.id)) do out[#out + 1] = row end
                end
            end
            local d = D()
            for _, cid in ipairs(IdList(d and d.trash and d.trash[id])) do
                for _, row in ipairs(Loot.Drops("creature", cid)) do
                    local key = row.item .. (row.side or "")
                    local had = best[key]
                    if not had then
                        row.kind = "trash"
                        best[key] = row
                        out[#out + 1] = row
                    elseif (row.chance or 0) > (had.chance or 0) then
                        had.chance, had.from = row.chance, row.from
                    end
                end
                Data.Step()
            end
            return out
        end)
    end
    local c = type(id) == "number" and id > 0 and Loot.Creature(id)
    if not c then return {} end
    local kind = CreatureKind(c)
    local inst = c.instance and Loot.Instance(c.instance)
    -- A Forever-only instance's chance is unknown: no public data (filled by drops you saw).
    local unknown = inst and inst.forever
    local out = Drops(c.dropText)
    for _, row in ipairs(out) do
        row.kind, row.from = kind, c.id
        if unknown then row.chance = nil end
    end
    return out
end

-- A creature's drop rows by item: { [item] = { row, row } } (one row, or one per faction).
-- Decoded once and kept: tooltips and the wishlist ask the same creatures over and over,
-- and re-decoding a boss's whole list per item was most of a tooltip's cost.
local function DropMap(cid)
    return Memo("lootDropMap:" .. cid, function()
        local m = {}
        for _, row in ipairs(Loot.Drops("creature", cid)) do
            local list = m[row.item]
            if not list then list = {} m[row.item] = list end
            list[#list + 1] = row
        end
        return m
    end)
end

-- One item's chance from one creature (nil: unknown), and the row's side ("A" / "H", or nil
-- when both factions roll it alike). side: the faction asking; without it, the first row.
function Loot.DropChance(cid, itemId, side)
    cid = tonumber(cid)
    if not cid then return nil end
    local list = DropMap(cid)[tonumber(itemId)]
    if not list then return nil end
    local pick = list[1]
    if side then
        for _, row in ipairs(list) do
            if row.side == nil or row.side == side then pick = row break end
        end
    end
    return pick.chance, pick.side
end

-- Random world drops (D.world): { minLevel, maxLevel, side } for an item any mob of that level
-- band may drop, or nil. A string search: the list is never decoded whole.
function Loot.WorldDrop(itemId)
    local d = D()
    itemId = tonumber(itemId)
    if not (d and type(d.world) == "string" and itemId) then return nil end
    local lo, hi, side = strmatch(d.world, "," .. itemId .. ":(%d+)%-(%d+):?(%a?),")
    if not lo then return nil end
    return { minLevel = tonumber(lo), maxLevel = tonumber(hi), side = SIDE_NAME[side] and side or nil }
end

---------------------------------------------------------------------------
-- Zones, rares, world mobs
---------------------------------------------------------------------------
local function AllZones()
    return Memo("lootZones", function()
        local d, byId, list = D(), {}, {}
        for id, s in pairs(d and d.zone or {}) do
            local f = Split(s, "|")
            local z = { id = id, name = f[1], minLevel = Num(f[2]), maxLevel = Num(f[3]), continent = Num(f[4]),
                forever = f[5] == "f", source = "generated" }
            -- The client's own name (localized) when it knows the map.
            local info = C_Map and C_Map.GetMapInfo and S.Call(C_Map.GetMapInfo, id)
            if type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
                z.name, z.nameSource = info.name, "game"
            end
            z.rares = #IdList(d.rare and d.rare[id])
            byId[id] = z
            list[#list + 1] = z
        end
        table.sort(list, function(a, b)
            local la, lb = a.minLevel or 999, b.minLevel or 999
            if la ~= lb then return la < lb end
            return a.name < b.name
        end)
        return { byId = byId, list = list }
    end)
end

function Loot.Zones() return AllZones().list end
function Loot.Zone(id) return AllZones().byId[tonumber(id) or id] end

local function CreatureList(tblName, zoneId)
    zoneId = tonumber(zoneId) or zoneId
    return Memo("loot" .. tblName .. ":" .. tostring(zoneId), function()
        local d, out = D(), {}
        for _, cid in ipairs(IdList(d and d[tblName] and d[tblName][zoneId])) do
            local c = Loot.Creature(cid)
            if c then out[#out + 1] = c end
        end
        table.sort(out, function(a, b)
            if (a.minLevel or 0) ~= (b.minLevel or 0) then return (a.minLevel or 0) < (b.minLevel or 0) end
            return a.name < b.name
        end)
        return out
    end)
end

-- Rares of a zone (UiMap id): creatures with camps { { x, y } } (0..1 on that zone's map).
function Loot.Rares(zoneId) return CreatureList("rare", zoneId) end
-- World mobs of a zone with notable gear drops (blue and better, or greens of 2 % and more).
function Loot.Mobs(zoneId) return CreatureList("mob", zoneId) end

---------------------------------------------------------------------------
-- Quests
---------------------------------------------------------------------------
-- "c123@1436:563,475" -> { kind = "npc", id = 123, zone = 1436, x = 0.563, y = 0.475 }
local function Place(s)
    if not s or s == "" then return nil end
    local k, id, rest = strmatch(s, "^(%a)(%d+)(.*)$")
    if not k then return nil end
    local p = { kind = k == "c" and "npc" or k == "o" and "object" or "item", id = tonumber(id) }
    local zone, x, y = strmatch(rest, "^@(%d+):(%d+),(%d+)$")
    if zone then
        p.zone, p.x, p.y = tonumber(zone), tonumber(x) / 1000, tonumber(y) / 1000
    end
    if p.kind == "npc" then
        local d = D()
        p.name = FirstField(d and d.cre, p.id)
    end
    return p
end

-- A quest's name from the data (its title when the game has none cached).
function Loot.QuestName(id)
    local d = D()
    return FirstField(d and d.quest, id)
end

function Loot.Quest(id)
    local d = D()
    local f = Line(d and d.quest, id)
    if not f then return nil end
    local q = { id = tonumber(id), name = f[1], level = Num(f[2]), minLevel = Num(f[3]), giver = Place(f[4]),
        turnin = Place(f[5]), choice = IdList(f[7]), reward = IdList(f[8]), side = f[9] ~= "" and f[9] or nil,
        classes = Num(f[10]) or 0, instances = {}, source = "generated" }
    for k, n in strgmatch(f[6] or "", "(%a)(%d+)") do
        if k == "i" then q.instances[#q.instances + 1] = tonumber(n) else q.zone = tonumber(n) end
    end
    -- The client's title (localized) when it has the quest cached.
    local title = C_QuestLog and C_QuestLog.GetTitleForQuestID and GameText(C_QuestLog.GetTitleForQuestID, q.id)
    if title then q.name, q.nameSource = title, "game" end
    return q
end

-- Quests that reward gear, for an instance id or a zone (UiMap id). Ordered by level.
function Loot.Quests(id)
    id = tonumber(id) or id
    return Memo("lootQuests:" .. tostring(id), function()
        local d, out = D(), {}
        if not d then return out end
        local list = (d.inst[id] and d.iquest and d.iquest[id]) or (d.zquest and d.zquest[id])
        for _, qid in ipairs(IdList(list)) do
            local q = Loot.Quest(qid)
            if q then out[#out + 1] = q end
        end
        table.sort(out, function(a, b)
            if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
            return a.name < b.name
        end)
        return out
    end)
end

---------------------------------------------------------------------------
-- Items: the client first, the generated row as fallback
---------------------------------------------------------------------------
-- Inventory type (item_template / ItemSparse) -> the client's equip location token.
local EQUIP_LOC = { [1] = "INVTYPE_HEAD", [2] = "INVTYPE_NECK", [3] = "INVTYPE_SHOULDER", [4] = "INVTYPE_BODY",
    [5] = "INVTYPE_CHEST", [6] = "INVTYPE_WAIST", [7] = "INVTYPE_LEGS", [8] = "INVTYPE_FEET", [9] = "INVTYPE_WRIST",
    [10] = "INVTYPE_HAND", [11] = "INVTYPE_FINGER", [12] = "INVTYPE_TRINKET", [13] = "INVTYPE_WEAPON",
    [14] = "INVTYPE_SHIELD", [15] = "INVTYPE_RANGED", [16] = "INVTYPE_CLOAK", [17] = "INVTYPE_2HWEAPON",
    [18] = "INVTYPE_BAG", [19] = "INVTYPE_TABARD", [20] = "INVTYPE_ROBE", [21] = "INVTYPE_WEAPONMAINHAND",
    [22] = "INVTYPE_WEAPONOFFHAND", [23] = "INVTYPE_HOLDABLE", [24] = "INVTYPE_AMMO", [25] = "INVTYPE_THROWN",
    [26] = "INVTYPE_RANGEDRIGHT", [27] = "INVTYPE_QUIVER", [28] = "INVTYPE_RELIC" }
Loot.EQUIP_LOC = EQUIP_LOC

-- The client's stat keys (GetItemStats) -> the generated row's codes.
local GAME_STAT = { ITEM_MOD_STRENGTH_SHORT = "str", ITEM_MOD_AGILITY_SHORT = "agi", ITEM_MOD_STAMINA_SHORT = "sta",
    ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_SPIRIT_SHORT = "spi", ITEM_MOD_HEALTH_SHORT = "hp",
    ITEM_MOD_MANA_SHORT = "mana", RESISTANCE0_NAME = "arm", RESISTANCE1_NAME = "resholy", RESISTANCE2_NAME = "resfire",
    RESISTANCE3_NAME = "resnature", RESISTANCE4_NAME = "resfrost", RESISTANCE5_NAME = "resshadow",
    RESISTANCE6_NAME = "resarcane" }

local function ItemRow(id)
    local d = D()
    return Line(d and d.item, id)
end

-- Stats of a generated row: { str = 5, arm = 120, ... }, effects { { kind = "equip"|"use"|"hit", spell } }.
local EFFECT = { e = "equip", u = "use", p = "hit" }
local function RowStats(s)
    local stats, effects = {}, {}
    for code, value in strgmatch(s or "", "(%a+) (%-?%d+)") do stats[code] = tonumber(value) end
    for kind, spell in strgmatch(" " .. (s or ""), " (%a)(%d+)") do
        effects[#effects + 1] = { kind = EFFECT[kind] or kind, spell = tonumber(spell) }
    end
    return stats, effects
end

local function Cached(id)
    if C_Item and C_Item.IsItemDataCachedByID then return S.Call(C_Item.IsItemDataCachedByID, id) == true end
    -- No way to ask: GetItemInfo on an item the client lacks is a server
    -- request, and lists read hundreds of items. The generated row it is.
    return false
end

-- { id, name, quality, reqLevel, itemLevel, slot (equip location token), invType, class, subclass, icon,
--   stats = { code = n }, effects, damage = { min, max }, extraDamage, speed (seconds), armor, set,
--   sources = "c639,q166", loaded (the client gave name / stats), statsSource = "game" | "generated" }
-- or nil when neither the client nor the data knows the item. Never asks the server: Loot.LoadItem does.
function Loot.Item(id)
    id = tonumber(id)
    if not id then return nil end
    local f = ItemRow(id)
    local it
    if f then
        local cls, sub = strmatch(f[5] or "", "^(%d+)%.(%d+)$")
        local stats, effects = RowStats(f[6])
        it = { id = id, name = f[1], quality = Num(f[2]), reqLevel = Num(f[3]), invType = Num(f[4]),
            class = Num(cls), subclass = Num(sub), stats = stats, effects = effects, armor = stats.arm,
            speed = Num(f[8]) and Num(f[8]) / 1000 or nil, set = Num(f[9]), sources = f[10], source = "generated",
            statsSource = "generated" }
        it.slot = EQUIP_LOC[it.invType]
        local lo, hi, extra = strmatch(f[7] or "", "^(%d+)%-(%d+)(.*)$")
        if lo then it.damage, it.extraDamage = { min = tonumber(lo), max = tonumber(hi) }, extra ~= "" and extra or nil end
    end
    -- Instant client data (no server request): slot, class, icon.
    local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local _, _, _, equipLoc, icon, classID, subclassID = S.CallMulti(7, instant, id)
    if equipLoc or icon then
        it = it or { id = id, stats = {}, effects = {}, source = "game" }
        if equipLoc and equipLoc ~= "" then it.slot = equipLoc end
        it.icon = icon or it.icon
        it.class, it.subclass = classID or it.class, subclassID or it.subclass
    end
    if not it then return nil end
    -- The full client data when it has the item: it wins over the generated row (Forever's own values).
    local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if info and Cached(id) then
        local name, link, quality, itemLevel, reqLevel = S.CallMulti(5, info, id)
        if name then
            it.name, it.link, it.quality, it.itemLevel, it.reqLevel = name, link, quality or it.quality, itemLevel,
                reqLevel or it.reqLevel
            it.loaded, it.source = true, "game"
            local getStats = (C_Item and C_Item.GetItemStats) or GetItemStats
            local raw = link and S.Call(getStats, link)
            if type(raw) == "table" then
                local stats = {}
                for k, v in pairs(raw) do
                    local code = GAME_STAT[k]
                    local n = S.Value(v)
                    if code and type(n) == "number" then stats[code] = n end
                end
                -- The generated row's equip effects stay (the client lists them only as tooltip text).
                it.stats, it.armor, it.statsSource = stats, stats.arm, "game"
                it.gameStats = raw
            end
        end
    end
    return it
end

-- Asks the client for one item (one request), then fn(item) once it is loaded. For what is on
-- screen or what a job the player started needs: never in bulk from a timer.
function Loot.LoadItem(id, fn)
    id = tonumber(id)
    if not id then return end
    if Item and Item.CreateFromItemID then
        local obj = Item:CreateFromItemID(id)
        if obj and obj.ContinueOnItemLoad and not (obj.IsItemEmpty and obj:IsItemEmpty()) then
            obj:ContinueOnItemLoad(function() if fn then ns.SafeCall(fn, Loot.Item(id)) end end)
            return
        end
    end
    if C_Item and C_Item.RequestLoadItemDataByID then S.Call(C_Item.RequestLoadItemDataByID, id) end
    -- Without the Item mixin the caller redraws on GET_ITEM_INFO_RECEIVED.
end

---------------------------------------------------------------------------
-- Where an item comes from
---------------------------------------------------------------------------
-- Crafted gear: ProfessionData recipes by the item they create (read only).
local function Crafted()
    return Memo("lootCrafted", function()
        local out = {}
        local pd = ns.ProfessionData
        for sid, r in pairs(pd and pd.recipes or {}) do
            if r.creates then
                local list = out[r.creates]
                if not list then list = {} out[r.creates] = list end
                list[#list + 1] = { kind = "crafted", id = sid, name = r.name, profession = r.prof, skill = r.skill }
            end
        end
        return out
    end)
end

-- Every known source: { kind = "boss" | "trash" | "rare" | "mob", id = creature id, name, chance, instance | zone }
-- { kind = "quest", id, name, level, choice = true when it is one reward to pick, chance = nil, guaranteed = true }
-- { kind = "crafted", id = recipe spell id, name, profession, skill }
-- { kind = "shared", id = place, place, name = "Shared drop", chance, instance | zone }: a broad shared
-- table of that place (zone-wide drops, the world bosses' random blues), for a collapsed "also drops" line.
-- { kind = "vendor", id = creature id, name, zone | instance, camps, guaranteed = true }: sold by a vendor.
-- { kind = "world", id = 0, name, minLevel, maxLevel, side }: a random world drop of mobs of that level band.
-- Drop rows carry side = "A" / "H" when they are one faction's loot (with that faction's chance).
-- Drops first (best chance first), then quests, crafting, vendors, shared drops, world drop.
function Loot.ItemSources(id)
    id = tonumber(id)
    local out = {}
    if not id then return out end
    local f = ItemRow(id)
    local drops, quests, shared = {}, {}, {}
    local vendors = {}
    for k, n in strgmatch(f and f[10] or "", "(%a)(%d+)") do
        n = tonumber(n)
        if k == "c" then
            local c = Loot.Creature(n)
            if c then
                -- One row per side when each faction has its own chance (or only one faction rolls it).
                for _, row in ipairs(DropMap(n)[id] or { {} }) do
                    drops[#drops + 1] = { kind = CreatureKind(c), id = n, name = c.name, chance = row.chance, side = row.side,
                        instance = c.instance, zone = c.zone, level = c.minLevel }
                end
            end
        elseif k == "v" then
            local c = Loot.Creature(n)
            if c then
                vendors[#vendors + 1] = { kind = "vendor", id = n, name = c.name, zone = c.zone, instance = c.instance,
                    camps = c.camps, guaranteed = true }
            end
        elseif k == "q" then
            local q = Loot.Quest(n)
            if q then
                local choice = false
                for _, item in ipairs(q.choice) do if item == id then choice = true end end
                quests[#quests + 1] = { kind = "quest", id = n, name = q.name, level = q.level, choice = choice,
                    instance = q.instances[1], zone = q.zone, side = q.side, guaranteed = true }
            end
        elseif k == "s" then
            for _, row in ipairs(Loot.Drops("shared", n)) do
                if row.item == id then
                    shared[#shared + 1] = { kind = "shared", id = n, place = n, name = "Shared drop", chance = row.chance,
                        instance = row.instance, zone = row.zone, side = row.side }
                end
            end
        end
    end
    local function byChance(a, b) return (a.chance or -1) > (b.chance or -1) end
    table.sort(drops, byChance)
    table.sort(shared, byChance)
    for _, s in ipairs(drops) do out[#out + 1] = s end
    for _, s in ipairs(quests) do out[#out + 1] = s end
    for _, s in ipairs(Crafted()[id] or {}) do out[#out + 1] = s end
    for _, s in ipairs(vendors) do out[#out + 1] = s end
    for _, s in ipairs(shared) do out[#out + 1] = s end
    local w = Loot.WorldDrop(id)
    if w then
        out[#out + 1] = { kind = "world", id = 0, name = "Random world drop", minLevel = w.minLevel, maxLevel = w.maxLevel,
            side = w.side }
    end
    return out
end

---------------------------------------------------------------------------
-- Short names, search, art
---------------------------------------------------------------------------
local function Normalize(s) return (strlower(s or ""):gsub("[%s%p]", "")) end

-- An instance id for a command word or name: a short name (dm, sfk, smgy ...), an umbrella word for
-- the wings of one place (sm, diremaul, brs, blackrock, strat: the first wing, and as a second return
-- the list of all of them, a new table), or the full name, any case, with or without spaces and
-- punctuation ("Dire Maul", "molten core", "blackrock depths", the client's own name too).
function Loot.ShortName(word)
    if type(word) ~= "string" then return nil end
    local d = D()
    if not d then return nil end
    local w = strlower((word:gsub("^%s+", ""):gsub("%s+$", "")))
    local n = Normalize(word)
    if n == "" then return nil end
    for _, key in ipairs({ w, n }) do
        local id = d.short and d.short[key]
        if id then return id end
        local group = d.group and d.group[key]
        if group then
            local list = IdList(group)
            return list[1], list
        end
    end
    -- "the deadmines" / "deadmines": the name with or without a leading article.
    local bare = (n:gsub("^the", ""))
    for _, inst in ipairs(AllInstances().list) do
        for _, name in ipairs({ inst.name, inst.dataName }) do
            local m = Normalize(name)
            if m == n or (bare ~= "" and (m:gsub("^the", "")) == bare) then return inst.id end
        end
    end
    return nil
end

-- The search index: parallel arrays (kind, id, label, sub, lower label), built on first search.
local function Index()
    return Memo("lootIndex", function()
        local kinds, ids, labels, subs, lowers = {}, {}, {}, {}, {}
        local n = 0
        local function add(kind, id, label, sub)
            if not label or label == "" then return end
            n = n + 1
            kinds[n], ids[n], labels[n], subs[n], lowers[n] = kind, id, label, sub, strlower(label)
        end
        for _, inst in ipairs(AllInstances().list) do
            add("instance", inst.id, inst.name, inst.minLevel and (inst.minLevel .. "-" .. (inst.maxLevel or "?")) or nil)
        end
        for _, z in ipairs(AllZones().list) do
            add("zone", z.id, z.name, z.minLevel and (z.minLevel .. "-" .. (z.maxLevel or "?")) or nil)
        end
        local d = D()
        if d then
            for _, inst in ipairs(AllInstances().list) do
                for _, b in ipairs(Loot.Bosses(inst.id)) do add("boss", b.id, b.name, inst.name) end
                Data.Step()
            end
            for zoneId, list in pairs(d.rare or {}) do
                local z = AllZones().byId[zoneId]
                for _, cid in ipairs(IdList(list)) do
                    local f = Line(d.cre, cid)
                    if f then add("boss", cid, f[1], z and z.name) end
                end
                Data.Step()
            end
            EachLine(d.quest, function(qid, rest)
                add("quest", qid, strmatch(rest, "^([^\t]*)"), nil)
            end)
            EachLine(d.item, function(iid, rest)
                add("item", iid, strmatch(rest, "^([^\t]*)"), nil)
            end)
        end
        return { n = n, kind = kinds, id = ids, label = labels, sub = subs, lower = lowers }
    end)
end
Loot.SearchIndex = Index

local KIND_RANK = { instance = 1, zone = 2, boss = 3, quest = 4, item = 5 }
local SEARCH_KIND = { all = true, instance = "instance", instances = "instance", zone = "zone", zones = "zone",
    boss = "boss", bosses = "boss", quest = "quest", quests = "quest", item = "item", items = "item",
    place = "place", places = "place" }

-- Results { kind = "instance" | "zone" | "boss" | "quest" | "item", id, label, sub } for part of a name;
-- kind: nil / "all", one of those, or "place" (instances and zones). Names that start with the text
-- first, then a word that starts with it, then the rest; places before bosses, quests and items;
-- shorter names first. limit: at most this many (default 100).
function Loot.Search(text, kind, limit)
    local out = {}
    if type(text) ~= "string" then return out end
    local q = strlower(text:gsub("^%s+", ""):gsub("%s+$", ""))
    if q == "" then return out end
    local want = SEARCH_KIND[kind or "all"]
    if not want then return out end
    local idx = Index()
    limit = limit or 100
    local hits = {}
    for i = 1, idx.n do
        local k = idx.kind[i]
        if want == true or k == want or (want == "place" and (k == "instance" or k == "zone")) then
            local s = idx.lower[i]
            local at = strfind(s, q, 1, true)
            if at then
                -- Where it matches: the name's start, a word's start, inside a word.
                local where = at == 1 and 0 or (strfind(strsub(s, at - 1, at - 1), "[%s%p]") and 1) or 2
                if where == 2 and strfind(s, "[%s%p]" .. q:gsub("%p", "%%%0")) then where = 1 end
                hits[#hits + 1] = { i = i, at = where, rank = KIND_RANK[k] or 9, len = #s }
            end
        end
    end
    table.sort(hits, function(a, b)
        if a.at ~= b.at then return a.at < b.at end
        if a.rank ~= b.rank then return a.rank < b.rank end
        if a.len ~= b.len then return a.len < b.len end
        return a.i < b.i
    end)
    for n = 1, math.min(limit, #hits) do
        local i = hits[n].i
        out[n] = { kind = idx.kind[i], id = idx.id[i], label = idx.label[i], sub = idx.sub[i] }
    end
    return out
end

-- The art chain of an instance, best first (plan §4): Dungeon Journal picture, the loading screen
-- (file id from the client's tables, then by name), journal lore background, group-finder background.
-- Each entry is a texture path or a file id; the page probes them (GetFileIDFromPath) and falls back
-- to its plain surface when none exists.
function Loot.Art(instanceId)
    local inst = Loot.Instance(instanceId)
    local out = {}
    if not inst then return out end
    for _, name in ipairs(inst.art) do out[#out + 1] = "Interface\\EncounterJournal\\UI-EJ-DUNGEONBUTTON-" .. name end
    if inst.loadingScreen then out[#out + 1] = inst.loadingScreen end
    for _, name in ipairs(inst.art) do out[#out + 1] = "Interface\\Glues\\LoadingScreens\\LoadScreen" .. name end
    for _, name in ipairs(inst.art) do out[#out + 1] = "Interface\\EncounterJournal\\UI-EJ-LOREBG-" .. name end
    for _, name in ipairs(inst.art) do out[#out + 1] = "Interface\\LFGFrame\\UI-LFG-BACKGROUND-" .. name end
    return out
end

---------------------------------------------------------------------------
-- /talod probe: what this client answers for the Loot page ([VERIFY] on Forever)
---------------------------------------------------------------------------
local function Has(fn) return type(fn) == "function" and "yes" or "no" end

function Loot.ProbeData(out)
    local D_ = D()
    out("loot data: %s (v%s, %s)  EJ_GetInstanceInfo=%s EJ_GetNumTiers=%s (%s) C_EncounterJournal=%s  GetLootSourceInfo=%s",
        D_ and "loaded" or "missing", tostring(D_ and D_.v), tostring(D_ and D_.generated), Has(EJ_GetInstanceInfo),
        Has(EJ_GetNumTiers), tostring(EJ_GetNumTiers and S.Call(EJ_GetNumTiers)), C_EncounterJournal and "yes" or "no",
        Has(GetLootSourceInfo))
    local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    out("   items: C_Item.IsItemDataCachedByID=%s GetItemInfo(19019)=%s GetItemStats=%s Item:CreateFromItemID=%s",
        Has(C_Item and C_Item.IsItemDataCachedByID), tostring(info and S.Call(info, 19019)),
        Has((C_Item and C_Item.GetItemStats) or GetItemStats), Item and Item.CreateFromItemID and "yes" or "no")
    local portrait = SetPortraitTextureFromCreatureDisplayID
    out("   places: GetRealZoneText(36)=%s C_Map.GetMapInfo(1436)=%s  quests: C_QuestLog.GetTitleForQuestID(166)=%s"
        .. "  art: GetFileIDFromPath=%s (EJ Deadmines %s, loading screen 131833)  portraits: SetPortraitTextureFromCreatureDisplayID=%s",
        tostring(GetRealZoneText and S.Call(GetRealZoneText, 36)),
        tostring(C_Map and C_Map.GetMapInfo and (S.Call(C_Map.GetMapInfo, 1436) or {}).name),
        tostring(C_QuestLog and C_QuestLog.GetTitleForQuestID and S.Call(C_QuestLog.GetTitleForQuestID, 166)),
        Has(GetFileIDFromPath),
        tostring(GetFileIDFromPath and S.Call(GetFileIDFromPath, "Interface\\EncounterJournal\\UI-EJ-DUNGEONBUTTON-Deadmines")),
        Has(portrait))
    local function lfg(id)
        local name, _, _, lo, hi, _, rlo, rhi, _, _, _, _, size = S.CallMulti(13, GetLFGDungeonInfo, id)
        return string.format("%s %s-%s rec %s-%s size %s", tostring(name), tostring(lo), tostring(hi), tostring(rlo),
            tostring(rhi), tostring(size))
    end
    out("   group finder: GetLFGDungeonInfo=%s  5 (Deadmines) %s  27 (Sunken Temple, size [VERIFY]) %s",
        Has(GetLFGDungeonInfo), GetLFGDungeonInfo and lfg(5) or "-", GetLFGDungeonInfo and lfg(27) or "-")
    local mapID = GetInstanceInfo and select(8, S.CallMulti(8, GetInstanceInfo))
    -- [VERIFY] on Forever: whether its server keeps Classic's faction split of Paladin / Shaman tier.
    out("   faction loot: you=%s  other side shown=%s  (Lawbringer / Earthfury rows show for: %s)",
        tostring(Loot.MySide and Loot.MySide()), tostring(Loot.BothSidesWhy and Loot.BothSidesWhy()),
        Loot.SideShown and ((Loot.SideShown("A") and "A" or "") .. (Loot.SideShown("H") and "H" or "")) or "-")
    out("   here: GetInstanceInfo map=%s -> %s", tostring(mapID),
        tostring(mapID and #Loot.InstancesOnMap(mapID) > 0 and Loot.InstancesOnMap(mapID)[1].name or "none"))
end

---------------------------------------------------------------------------
-- Core
---------------------------------------------------------------------------
-- In a block of its own: its locals stay apart from the data section above.
do
local S = ns.Secret
local Style = ns.Style
local HEX = Style.HEX

local function db() return ns.DB() end
local function Opt(key) local d = ns.DB() return d and d[key] end
local function Num(x) return type(x) == "number" and x == x end
local function InCombat()
    if InCombatLockdown and InCombatLockdown() then return true end
    return ns.InCombat and ns.InCombat() or false
end
local function Changed(source) if ns.Data then ns.Data.Changed(source) end end

-- A data accessor (data section, LootData.lua) when it exists: its results,
-- or nil when it is missing or fails. Never reached from a background job
-- (pcall cannot yield in Lua 5.1).
local function D(name, ...)
    local fn = Loot[name]
    if type(fn) ~= "function" then return nil end
    local ok, a, b = pcall(fn, ...)
    if not ok then return nil end
    return a, b
end
Loot.DataCall = D

-- Loot.ItemSources kept per item (tooltips refresh several times a second;
-- the wishlist and the item detail read the same rows). No pcall around the
-- memo: a background build may pause in it. Callers must not change the rows.
function Loot.Sources(itemId)
    local id = tonumber(itemId) or (type(itemId) == "string" and tonumber(itemId:match("item:(%d+)")))
    if not id or type(Loot.ItemSources) ~= "function" then return {} end
    local v = ns.LOOT_DATA and ns.LOOT_DATA.v
    return ns.Data.Memo("lootSrc:" .. id, tostring(v), function() return Loot.ItemSources(id) or {} end)
end

---------------------------------------------------------------------------
-- Can this character use an item? Armor and weapon proficiencies are spells
-- the game teaches (Cloth, Mail, Plate Mail, Shield, each weapon skill): read
-- live. true / false, or nil when the game does not say ("Usable by me" keeps
-- those rows; "not for you" shows only on a known false).
---------------------------------------------------------------------------
local ARMOR_SPELL = { [1] = 9078, [2] = 9077, [3] = 8737, [4] = 750, [6] = 9116 }
local RELIC_CLASS = { [7] = "PALADIN", [8] = "DRUID", [9] = "SHAMAN" }
local WEAPON_SPELL = { [0] = 196, [1] = 197, [2] = 264, [3] = 266, [4] = 198, [5] = 199, [6] = 200, [7] = 201, [8] = 202,
    [10] = 227, [13] = 15590, [15] = 1180, [16] = 2567, [18] = 5011, [19] = 5009 }
local CLOTH = 9078

local function Knows(spell)
    local fn = IsPlayerSpell or IsSpellKnown
    if type(fn) ~= "function" then return nil end
    local v = S.Call(fn, spell)
    if v == nil then return nil end
    return v == true
end

-- Every class wears cloth: a client that says otherwise does not answer
-- these spells (Forever [VERIFY]), and nothing it says counts.
local function ProficiencyReadable() return Knows(CLOTH) == true end
Loot.ProficiencyReadable = ProficiencyReadable

function Loot.Usable(itemId)
    local it = D("Item", itemId)
    if type(it) ~= "table" or not Num(it.class) then return nil end
    if it.class == 4 then
        if it.subclass == 0 then return true end
        local cls = RELIC_CLASS[it.subclass]
        if cls then
            local _, file = S.CallMulti(2, UnitClass, "player")
            if type(file) ~= "string" then return nil end
            return file == cls
        end
        local spell = ARMOR_SPELL[it.subclass]
        if not spell or not ProficiencyReadable() then return nil end
        return Knows(spell)
    elseif it.class == 2 then
        if it.subclass == 14 or it.subclass == 20 then return true end
        local spell = WEAPON_SPELL[it.subclass]
        if not spell or not ProficiencyReadable() then return nil end
        return Knows(spell)
    end
    return true
end

-- What the character can use, as one string ("PALADIN:1101..."): the class and each proficiency
-- spell's answer (1 known, 0 not, ? unknown). Lists that hide unusable gear key their memo on it,
-- so a newly trained weapon skill shows at once.
local PROF_SPELLS = {}
for _, sp in pairs(ARMOR_SPELL) do PROF_SPELLS[#PROF_SPELLS + 1] = sp end
for _, sp in pairs(WEAPON_SPELL) do PROF_SPELLS[#PROF_SPELLS + 1] = sp end
table.sort(PROF_SPELLS)
function Loot.ProficiencyKey()
    local _, file = S.CallMulti(2, UnitClass, "player")
    local parts = { type(file) == "string" and file or "?", ":" }
    local readable = ProficiencyReadable()
    for _, sp in ipairs(PROF_SPELLS) do
        local k = readable and Knows(sp)
        parts[#parts + 1] = k == true and "1" or (k == false and "0" or "?")
    end
    return table.concat(parts)
end

---------------------------------------------------------------------------
-- Faction loot. The Classic database gives some rows to one faction only
-- (Paladin tier and librams: Alliance; Shaman tier and totems: Horde), each
-- with that faction's own chance. Shown: rows of your faction; the other
-- faction's rows too when your class is one Classic gave only to the other
-- side (a Horde paladin or an Alliance shaman: WoW Forever has both; whether
-- its server keeps the Classic split is [VERIFY], so the row stays visible and
-- tagged), when the game does not say your faction (unknown is never hidden),
-- or when you pick "Both factions" on the page (page option "sides").
---------------------------------------------------------------------------
local OTHER_SIDE_CLASS = { A = "SHAMAN", H = "PALADIN" }   -- Classic: Horde-only / Alliance-only classes

-- "A" / "H", or nil when the game does not say.
function Loot.MySide()
    local f = UnitFactionGroup and S.Call(UnitFactionGroup, "player")
    return f == "Alliance" and "A" or (f == "Horde" and "H" or nil)
end

-- Why the other faction's rows show: "class" (cross-faction class), "unknown", "picked", or nil.
function Loot.BothSidesWhy()
    local mine = Loot.MySide()
    if not mine then return "unknown" end
    local _, file = S.CallMulti(2, UnitClass, "player")
    if type(file) == "string" and OTHER_SIDE_CLASS[mine] == file then return "class" end
    if Loot.PageOption("sides") then return "picked" end
    return nil
end

-- Is a row with this side shown to this character?
function Loot.SideShown(side)
    if side == nil then return true end
    if Loot.BothSidesWhy() then return true end
    return side == Loot.MySide()
end

-- "  (Alliance loot)" in muted text for a one-faction row, "" otherwise.
function Loot.SideTag(side)
    local name = side and Loot.SIDE_NAME and Loot.SIDE_NAME[side]
    return name and ("  " .. HEX.muted .. "(" .. name .. " loot)|r") or ""
end

-- "nil" / "A" / "H" / "both": what Loot.SideShown answers, for memo keys.
function Loot.SideKey()
    if Loot.BothSidesWhy() then return "both" end
    return Loot.MySide() or "both"
end

-- The one function every gain number calls. Release A has no simulator:
-- the gain is unknown, never 0 and never "no upgrade".
function Loot.Gain(itemId)
    return ns.UNKNOWN
end

-- What the character is for gain numbers (gear, talents, level): none yet.
function Loot.Fingerprint() return nil end

---------------------------------------------------------------------------
-- Items: the game first, the generated tables second
---------------------------------------------------------------------------
local function ItemId(v)
    if Num(v) then return v > 0 and math.floor(v) or nil end
    if type(v) == "string" then return tonumber(v:match("item:(%d+)")) or tonumber(v:match("^%s*(%d+)%s*$")) end
    return nil
end
Loot.ItemIdOf = ItemId

-- name, source ("game" / "generated"), or nil while neither knows it (the
-- client is asked to load it: the next look has it).
function Loot.ItemName(id)
    id = ItemId(id)
    if not id then return nil end
    local name = C_Item and C_Item.GetItemNameByID and S.Call(C_Item.GetItemNameByID, id)
    if type(name) ~= "string" or name == "" then local info = ItemInfoFn() name = info and S.Call(info, id) end
    if type(name) == "string" and name ~= "" then return name, "game" end
    if ns.RequestItem then ns.RequestItem(id) end
    local it = D("Item", id)
    if type(it) == "table" and type(it.name) == "string" then return it.name, "generated" end
    return nil
end

-- The item's link from the game (quality colour), or nil until it is loaded.
function Loot.ItemLink(id)
    id = ItemId(id)
    local info = ItemInfoFn()
    if not id or not info then return nil end
    local _, link = S.CallMulti(2, info, id)
    if type(link) == "string" and link:find("item:", 1, true) then return link end
    if ns.RequestItem then ns.RequestItem(id) end
    return nil
end

-- Item id from what a player typed: a link, a number, or a name the game has
-- loaded (else the Loot search, when its data is loaded).
function Loot.FindItem(text)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return nil end
    local id = ItemId(text)
    if id then return id end
    local info = ItemInfoFn()
    if info then
        local _, link = S.CallMulti(2, info, text)
        id = ItemId(link)
        if id then return id end
    end
    local results = D("Search", text, "item")
    if type(results) == "table" then
        local lower = text:lower()
        local first
        for _, r in ipairs(results) do
            if type(r) == "table" and (r.kind == "item" or r.kind == nil) and Num(r.id) then
                if type(r.label) == "string" and r.label:lower() == lower then return r.id end
                first = first or r.id
            end
        end
        return first
    end
    return nil
end

---------------------------------------------------------------------------
-- The character's loot store (Store.DEFS "loot", per character)
---------------------------------------------------------------------------
local function Mine(create)
    local key = ns.Store and ns.Store.CharKey()
    if not key or not db() then return nil end
    local all = db().loot
    if type(all) ~= "table" then
        if not create then return nil end
        all = {}
        db().loot = all
    end
    local c = all[key]
    if type(c) ~= "table" then
        if not create then return nil end
        c = {}
        all[key] = c
    end
    return c
end
Loot.Mine = Mine

-- The page's own tool options (My level only, filters): saved per character.
function Loot.PageOption(key, value)
    local c = Mine(value ~= nil)
    if value == nil then return c and type(c.opts) == "table" and c.opts[key] or nil end
    if not c then return value end   -- no character key (hidden name): this session only
    c.opts = type(c.opts) == "table" and c.opts or {}
    c.opts[key] = value
    Changed("loot")
    return value
end

---------------------------------------------------------------------------
-- Wishlist
---------------------------------------------------------------------------
local NOTE_MAX = 120

-- { at, note } when the item is on this character's wishlist, else nil.
function Loot.Wish(itemId)
    itemId = ItemId(itemId)
    local c = itemId and Mine(false)
    local w = c and type(c.wish) == "table" and c.wish[itemId]
    return type(w) == "table" and w or nil
end

-- on: add (or change its note); off: remove. Returns true when it changed.
function Loot.SetWish(itemId, on, note)
    itemId = ItemId(itemId)
    if not itemId then return false end
    if type(note) == "string" then
        note = note:gsub("^%s+", ""):gsub("%s+$", ""):sub(1, NOTE_MAX)
        if note == "" then note = nil end
    else
        note = nil
    end
    local c = Mine(on and true or false)
    if not c then return false end
    if on then
        c.wish = type(c.wish) == "table" and c.wish or {}
        local w = c.wish[itemId]
        if w and (note == nil or w.note == note) then return false end
        c.wish[itemId] = { at = w and w.at or time(), note = note or (w and w.note) }
    else
        if not (type(c.wish) == "table" and c.wish[itemId]) then return false end
        c.wish[itemId] = nil
    end
    Changed("loot")
    return true
end

-- { { id, at, note } }, oldest first.
function Loot.Wishes()
    local out = {}
    local c = Mine(false)
    for id, w in pairs(c and type(c.wish) == "table" and c.wish or {}) do
        out[#out + 1] = { id = id, at = w.at, note = w.note }
    end
    table.sort(out, function(a, b)
        if a.at ~= b.at then return (a.at or 0) < (b.at or 0) end
        return a.id < b.id
    end)
    return out
end

---------------------------------------------------------------------------
-- Drops you saw (Store.DEFS "lootSeen", account, packed)
---------------------------------------------------------------------------
-- When a loot window opens, the game names each slot's source (the corpse it
-- came from). Each creature corpse counts once per session, each item once
-- per corpse. Account only, never shared. A secret source or link is not
-- recorded: unknown is never guessed. [VERIFY] on Forever: GetLootSourceInfo
-- returns creature GUIDs, and they are readable.
local PackList, SplitList, Unpack = ns.Store.PackList, ns.Store.SplitList, ns.Store.UnpackValue
local MIN_QUALITY = 2          -- uncommon and up (a grey vendor item says nothing about where gear drops)
local MAX_LOOTED = 2000        -- corpses remembered this session

local function Seen(create)
    local d = db() and db().lootSeen
    if type(d) ~= "table" then
        if not create then return nil end
        d = {}
        db().lootSeen = d
    end
    if create then
        d.kills = type(d.kills) == "table" and d.kills or {}
        d.items = type(d.items) == "table" and d.items or {}
    end
    return d
end

-- n, first, last, c of a kill record.
local function ReadKill(s)
    if type(s) ~= "string" then return nil end
    local f = SplitList(s, "|")
    return Unpack(f[1] or ""), Unpack(f[2] or ""), Unpack(f[3] or ""), Unpack(f[4] or "")
end

-- { [creatureID] = n }, c of an item record.
local function ReadItem(s)
    local out = {}
    if type(s) ~= "string" then return out, nil end
    local f = SplitList(s, "|")
    local pairsText = Unpack(f[1] or "")
    for cid, n in tostring(pairsText or ""):gmatch("(%d+):(%d+)") do out[tonumber(cid)] = tonumber(n) end
    return out, Unpack(f[2] or "")
end

local function WriteItem(by, c)
    local ids = {}
    for cid in pairs(by) do ids[#ids + 1] = cid end
    table.sort(ids)
    local parts = {}
    for i, cid in ipairs(ids) do parts[i] = cid .. ":" .. by[cid] end
    return PackList({ table.concat(parts, ","), c }, 2, "|")
end

-- Corpses of creatureId you looted: n, first, last (times), or 0.
function Loot.Kills(creatureId)
    local d = Seen(false)
    local s = d and type(d.kills) == "table" and d.kills[creatureId]
    if not s then return 0 end
    local n, first, last = ReadKill(s)
    return n or 0, first, last
end

-- Times you saw itemId drop: total, { [creatureID] = n }.
function Loot.Seen(itemId)
    itemId = ItemId(itemId)
    local d = Seen(false)
    local s = itemId and d and type(d.items) == "table" and d.items[itemId]
    if not s then return 0, {} end
    local by = ReadItem(s)
    local total = 0
    for _, n in pairs(by) do total = total + n end
    return total, by
end

-- "seen 2 of 14": drops of itemId from creatureId against its corpses you looted.
function Loot.SeenFrom(itemId, creatureId)
    local _, by = Loot.Seen(itemId)
    return by[creatureId] or 0, (Loot.Kills(creatureId))
end

local looted, lootedN = {}, 0
local lastRead          -- the last loot window, for /talod probe

-- Can Loot.Seen's count be trusted as a count? "off" when "Record drops I see" is off, true once
-- a corpse was ever recorded (a kill on record, or this session's last window named a creature),
-- nil while no loot window has given a readable source (GetLootSourceInfo missing or secret on
-- this client: a 0 would then be an unknown shown as zero). Loot.Seen keeps its numeric contract.
function Loot.SeenReadable()
    if not Opt("lootRecordDrops") then return "off" end
    local d = Seen(false)
    if d and type(d.kills) == "table" and next(d.kills) then return true end
    if lastRead and (lastRead.creatures or 0) > 0 then return true end
    return nil
end

local function CreatureOf(guid)
    guid = S.Value(guid)
    if type(guid) ~= "string" then return nil, "secret" end
    local kind, _, _, _, _, npc = strsplit("-", guid)
    if kind ~= "Creature" and kind ~= "Vehicle" then return nil, kind or "?" end
    return tonumber(npc), kind
end

-- The GUIDs the game names as a slot's sources (guid, count, guid, count, ...).
local function SlotSources(slot)
    if type(GetLootSourceInfo) ~= "function" then return {} end
    local res = { pcall(GetLootSourceInfo, slot) }
    if not res[1] then return {} end
    local out = {}
    for i = 2, #res, 2 do out[#out + 1] = res[i] end
    return out
end

-- Reads the open loot window: { { id, link, quality, guids = { guid } } }.
local function ReadWindow()
    local n = S.Call(GetNumLootItems) or 0
    local slots = {}
    local summary = { slots = n, sources = 0, creatures = 0, secret = 0, other = {} }
    for slot = 1, n do
        local link = GetLootSlotLink and S.Call(GetLootSlotLink, slot)
        local id = type(link) == "string" and ItemId(link) or nil
        local quality = GetLootSlotInfo and select(5, S.CallMulti(5, GetLootSlotInfo, slot)) or nil
        local guids = {}
        for _, guid in ipairs(SlotSources(slot)) do
            summary.sources = summary.sources + 1
            local npc, kind = CreatureOf(guid)
            if npc then
                summary.creatures = summary.creatures + 1
                guids[#guids + 1] = { guid = S.Value(guid), npc = npc }
            elseif kind == "secret" then
                summary.secret = summary.secret + 1
            else
                summary.other[kind] = true
            end
        end
        slots[#slots + 1] = { id = id, link = link, quality = type(quality) == "number" and quality or nil, sources = guids }
    end
    lastRead = summary
    return slots
end

-- Loot windows that are not a corpse: Pick Pocket (the creature's GUID, but
-- alive: no kill, and its real drops come later) and skinning (a corpse
-- already counted, or someone else's). Spell ids: Pick Pocket 921; Skinning
-- 8613 / 8617 / 8618 / 10768 [VERIFY on Forever: /talod probe shows the
-- last window's kind].
local NOT_A_CORPSE = { [921] = "pickpocket", [8613] = "gather", [8617] = "gather", [8618] = "gather", [10768] = "gather" }
local CAST_WINDOW = 3          -- seconds from the cast to the loot window
local lastCast                 -- { kind, at }

function Loot.OnCast(unit, spellId)
    if unit ~= "player" then return end
    spellId = S.Value(spellId)
    local kind = type(spellId) == "number" and NOT_A_CORPSE[spellId]
    if kind then lastCast = { kind = kind, at = GetTime() } end
end

-- "pickpocket" / "gather" when this window is not a looted corpse, else nil.
local function WindowKind(slots)
    if lastCast and GetTime() - lastCast.at <= CAST_WINDOW then return lastCast.kind end
    -- A source you can see alive is not a corpse (Pick Pocket without the cast seen).
    local target = UnitGUID and S.Value(S.Call(UnitGUID, "target"))
    if type(target) == "string" then
        for _, s in ipairs(slots) do
            for _, src in ipairs(s.sources) do
                if src.guid == target and UnitIsDead and S.Call(UnitIsDead, "target") == false then return "pickpocket" end
            end
        end
    end
    return nil
end

-- At most this many creatures on record: past it, the ones looted longest
-- ago go (with the drops counted on them) down to CREATURES_KEEP. Bounded by
-- the game's content anyway; the cap keeps a years-old save small. The
-- cleanup rule (Settings › Data) still removes by age.
local MAX_CREATURES, CREATURES_KEEP = 4000, 3600
local creaturesN               -- kill records, counted once a session

-- now: { [creatureID] = true } looted in this call (kept over others of the same second).
local function TrimSeen(d, now)
    if not creaturesN then
        creaturesN = 0
        for _ in pairs(d.kills) do creaturesN = creaturesN + 1 end
    end
    if creaturesN <= MAX_CREATURES then return 0 end
    -- By rank, not by a cutoff time: many records can share one second (a
    -- frozen clock wrote 4001 alike, and a cutoff took them all). Oldest
    -- first; of one time, one looted earlier than this window first, then
    -- the lower creature number, so the same ones go every time. Exactly
    -- CREATURES_KEEP stay.
    local ids = {}
    for cid in pairs(d.kills) do ids[#ids + 1] = cid end
    local function Rank(cid)
        local _, _, last = ReadKill(d.kills[cid])
        local n = tonumber(cid)
        return string.format("%015d|%d|%015d|%s", Num(last) and math.max(0, math.floor(last)) or 0, now and now[cid] and 1 or 0,
            n and n >= 0 and n or 0, tostring(cid))
    end
    ns.Utils.SortBy(ids, Rank)
    local gone = {}
    for i = 1, #ids - CREATURES_KEEP do gone[ids[i]] = d.kills[ids[i]] end
    -- The archive keeps what the cap removes when the player archives cleanups and it is loaded
    -- (it is never loaded from here: a loot window is no time to load an addon).
    local keep
    local A = ns.Archive
    if Opt("cleanArchive") and A and A.Loaded and A.Loaded() and A.Put then
        keep = function(key, value) A.Put("lootSeen", key, value) end
    end
    local n = Loot.DropKills(gone, keep)
    creaturesN = nil
    return n
end
Loot.MAX_CREATURES, Loot.CREATURES_KEEP = MAX_CREATURES, CREATURES_KEEP

local function Record(slots)
    if not Opt("lootRecordDrops") then return 0 end
    if IsFishingLoot and S.Call(IsFishingLoot) == true then return 0 end
    local kind = WindowKind(slots)
    if lastRead then lastRead.kind = kind or "corpse" end
    if kind then return 0 end
    local now, me = time(), ns.Store.Me()
    local fresh = {}            -- guids of corpses first opened now
    for _, s in ipairs(slots) do
        for _, src in ipairs(s.sources) do
            if not looted[src.guid] and fresh[src.guid] == nil then fresh[src.guid] = src.npc end
        end
    end
    if not next(fresh) then return 0 end
    local d = Seen(true)
    local n = 0
    for guid, npc in pairs(fresh) do
        if lootedN >= MAX_LOOTED then wipe(looted) lootedN = 0 end
        looted[guid] = true
        lootedN = lootedN + 1
        local k, first = ReadKill(d.kills[npc])
        if not k and creaturesN then creaturesN = creaturesN + 1 end
        d.kills[npc] = PackList({ (k or 0) + 1, first or now, now, me }, 4, "|")
        n = n + 1
    end
    for _, s in ipairs(slots) do
        -- A quality the game hides is unknown: the generated row's quality
        -- decides, else the item is not counted (never guessed uncommon).
        local quality = s.quality
        if s.id and quality == nil then
            local it = D("Item", s.id)
            quality = type(it) == "table" and Num(it.quality) and it.quality or nil
        end
        if s.id and quality and quality >= MIN_QUALITY then
            local by
            for _, src in ipairs(s.sources) do
                if fresh[src.guid] then
                    by = by or ReadItem(d.items[s.id])
                    by[src.npc] = (by[src.npc] or 0) + 1
                end
            end
            if by then d.items[s.id] = WriteItem(by, me) end
        end
    end
    local npcs = {}
    for _, npc in pairs(fresh) do npcs[npc] = true end
    TrimSeen(d, npcs)
    Changed("lootSeen")
    return n
end
Loot.Record = Record

-- Hands a removed or rewritten record to the archive (keep), never losing it: a value the
-- archive cannot pack goes to the store's quarantine instead.
local function KeepRecord(keep, key, value)
    if not keep then return end
    local St = ns.Store
    if St and St.PackList and St.PackList({ 0, "", key, value }, 4, "|") == nil then
        if St.Quarantine then St.Quarantine("lootSeen", key, "could not be archived", value) end
        return
    end
    keep(key, value)
end
Loot.KeepRecord = KeepRecord

-- Cleanup rule: creatures not looted for N days, and the drops counted on them. With keep (the
-- archive), every kill record that goes and every item record before it is rewritten or removed
-- is kept whole first, so "seen X of Y" can be rebuilt from the archive.
function Loot.DropOldSeen(cutoff, apply, keep)
    local d = Seen(false)
    if not (d and type(d.kills) == "table") then return 0 end
    local gone, n = {}, 0
    for cid, s in pairs(d.kills) do
        ns.Data.Step()   -- in the background (Cleanup): the walk only reads; DropKills removes in one go
        local _, _, last = ReadKill(s)
        if not Num(last) or last < cutoff then gone[cid] = s n = n + 1 end
    end
    if not apply or n == 0 then return n end
    return Loot.DropKills(gone, keep)
end

-- Removes the kill records in gone ({ [creatureID] = record }) and every
-- item pair counted on them (kept first when keep is given). Returns how many.
function Loot.DropKills(gone, keep)
    local d = Seen(false)
    if not (d and type(d.kills) == "table") then return 0 end
    local n = 0
    for _ in pairs(gone) do n = n + 1 end
    if n == 0 then return 0 end
    creaturesN = nil
    for cid, s in pairs(gone) do
        KeepRecord(keep, "kill:" .. cid, s)
        d.kills[cid] = nil
    end
    for id, s in pairs(type(d.items) == "table" and d.items or {}) do
        local by, c = ReadItem(s)
        local changed = false
        for cid in pairs(by) do
            if gone[cid] then by[cid] = nil changed = true end
        end
        if changed then
            -- The original record, with the counts of the creatures that go, before it changes.
            KeepRecord(keep, "item:" .. id, s)
            if next(by) then
                d.items[id] = WriteItem(by, c)
            else
                d.items[id] = nil
            end
        end
    end
    Changed("lootSeen")
    return n
end

if ns.Cleanup and ns.Cleanup.Add then
    ns.Cleanup.Add({ id = "lootSeen", label = "Drops you saw", source = "lootSeen", off = true, archive = true,
        desc = "Creatures you looted and what they dropped, for the Loot page's \"seen\" counts. A creature not looted "
            .. "for this long goes, with the drops counted on it.",
        days = 365, min = 30, max = 1080, step = 30,
        run = function(cutoff, apply, keep) return Loot.DropOldSeen(cutoff, apply, keep) end })
end

---------------------------------------------------------------------------
-- Wishlist drop alert
---------------------------------------------------------------------------
-- Wished items in a loot window or a roll: one center line in its own tone
-- with its own sound (Alerts.Notice: any enemy line replaces it) and a chat
-- line, naming every wished item of that window (or of the rolls that start
-- together) at once: "Wishlist: A, B". Each item alerts again only after
-- WISH_ITEM_GAP; there is no gap between different items, so a second item is
-- never lost. It follows the alert settings (Settings › Alerts): the alerts
-- switch mutes it, and center text / sound / chat line each follow their own
-- switch; "Alert when a wishlist item drops" (lootWishAlert) is its own off
-- switch. Read only: nothing is looted or rolled. A secret link gives no alert.
local WISH_ITEM_GAP = 120     -- seconds before the same item alerts again
local wishAt = {}
Loot.WISH_ITEM_GAP = WISH_ITEM_GAP

-- Alerts for a list { { id, link } } from one window or one burst of rolls: one combined line.
-- Returns the number of items named (0: nothing said).
function Loot.WishAlerts(list, where)
    if not (Opt("enabled") and Opt("lootWishAlert")) then return 0 end
    if Opt("alertsEnabled") == false then return 0 end
    local now = GetTime()
    local names, seen = {}, {}
    for _, e in ipairs(list or {}) do
        local id = ItemId(e.id or e.link)
        if id and not seen[id] and Loot.Wish(id) and now - (wishAt[id] or -math.huge) >= WISH_ITEM_GAP then
            seen[id] = true
            wishAt[id] = now
            names[#names + 1] = (type(e.link) == "string" and e.link) or Loot.ItemName(id) or ("item " .. id)
        end
    end
    if #names == 0 then return 0 end
    local text = table.concat(names, ", ")
    local center, sound, chat = Opt("alertCenterText") ~= false, Opt("alertSound") ~= false, Opt("alertChat") ~= false
    local shown = false
    if center and ns.Alerts and ns.Alerts.Notice then
        shown = ns.Alerts.Notice("Wishlist: " .. text .. (where and ("  (" .. where .. ")") or ""), sound) and true or false
    end
    if sound and not shown and ns.PlaySoundKit and ns.Alerts and ns.Alerts.NOTICE_SOUND then ns.PlaySoundKit(ns.Alerts.NOTICE_SOUND) end
    if chat then
        ns.Print((#names == 1 and "a wishlist item " or (#names .. " wishlist items ")) .. (where == "roll" and
            (#names == 1 and "is up for a roll" or "are up for a roll") or "dropped") .. ": " .. text .. ".")
    end
    return #names
end

function Loot.WishAlert(itemId, link, where)
    return Loot.WishAlerts({ { id = itemId, link = link } }, where) > 0
end

function Loot.ResetAlerts() wishAt = {} end

local windowRead = false

local function OnLootWindow()
    if windowRead then return end
    windowRead = true
    local slots = ReadWindow()
    Record(slots)
    local list = {}
    for _, s in ipairs(slots) do
        if s.id then list[#list + 1] = { id = s.id, link = s.link } end
    end
    Loot.WishAlerts(list, "loot")
end

-- Rolls that start together (START_LOOT_ROLL fires once per item, in the same moment) are
-- gathered and said once, on the next frame; without a timer each is said at once.
local rollBatch
local function FlushRolls()
    local list = rollBatch
    rollBatch = nil
    if list then Loot.WishAlerts(list, "roll") end
end
Loot.FlushRolls = FlushRolls

local function OnRoll(rollId)
    rollId = S.Value(rollId)
    if rollId == nil or not GetLootRollItemLink then return end
    local link = S.Call(GetLootRollItemLink, rollId)
    if type(link) ~= "string" then return end
    local first = rollBatch == nil
    rollBatch = rollBatch or {}
    rollBatch[#rollBatch + 1] = { id = ItemId(link), link = link }
    if not (C_Timer and C_Timer.After) then FlushRolls() return end
    if first then C_Timer.After(0, FlushRolls) end
end

---------------------------------------------------------------------------
-- Item tooltips: source, quests, wishlist mark (Tooltip.lua's one block)
---------------------------------------------------------------------------
local KIND_LABEL = { boss = "Drops from", trash = "Trash in", rare = "Rare", mob = "Drops from", drop = "Drops from",
    crafted = "Crafted", vendor = "Sold by", container = "Found in" }
local MAX_SOURCES = 3

-- Chances are percentages (0..100) from the Classic database; nil is unknown.
-- A row of Loot.ItemSources: { kind, id (creature, quest or spell), name,
-- chance, instance (id) | zone (UiMap id), profession, skill }; label / sub
-- are read too. The place's name comes from the data section (the game's
-- name where it has one).
local function PlaceName(row)
    if type(row.sub) == "string" then return row.sub end
    if Num(row.instance) then
        local inst = D("Instance", row.instance)
        if type(inst) == "table" and type(inst.name) == "string" then return inst.name end
    end
    if Num(row.zone) then
        local zone = D("Zone", row.zone)
        if type(zone) == "table" and type(zone.name) == "string" then return zone.name end
    end
    if row.kind == "crafted" and type(row.profession) == "string" then
        return row.profession .. (Num(row.skill) and (" " .. row.skill) or "")
    end
    return nil
end

local function RowText(row)
    local label = row.label or row.name
    return type(label) == "string" and label or nil, PlaceName(row)
end

-- The creature of a drop row.
local function RowCreature(row)
    if Num(row.creature) then return row.creature end
    return Num(row.id) and row.id > 0 and row.id or nil
end

function Loot.ChanceText(chance)
    if Num(chance) then
        local text = chance == math.floor(chance) and string.format("%d%%", chance)
            or (chance < 0.1 and "<0.1%" or string.format("%.1f%%", chance))
        return text .. " " .. HEX.muted .. "Classic|r"
    end
    return ns.UnknownText("?")
end

local function ItemSources(id)
    local rows = Loot.Sources(id)
    return type(rows) == "table" and rows or {}
end

local function SourceSection(t, id)
    if not Opt("lootTipSource") then return end
    local shown, more = 0, 0
    for _, row in ipairs(ItemSources(id)) do
        if type(row) ~= "table" or not Loot.SideShown(row.side) then
            -- the other faction's row (see Loot.SideShown)
        elseif row.kind == "world" then
            if shown >= MAX_SOURCES then
                more = more + 1
            else
                shown = shown + 1
                t:Pair("Random world drop", "mobs level " .. tostring(row.minLevel) .. "-" .. tostring(row.maxLevel)
                    .. Loot.SideTag(row.side), "source")
            end
        elseif row.kind == "shared" then
            -- A broad shared table of a place (zone-wide drops, the world bosses' random blues): its id
            -- is a place, never a creature (no "you saw it" counts).
            if shown >= MAX_SOURCES then
                more = more + 1
            else
                shown = shown + 1
                t:Pair("Shared drop", (PlaceName(row) or "?") .. "  " .. Loot.ChanceText(row.chance) .. Loot.SideTag(row.side), "source")
            end
        elseif row.kind ~= "quest" then
            local label, sub = RowText(row)
            if label then
                if shown >= MAX_SOURCES then
                    more = more + 1
                else
                    shown = shown + 1
                    local drop = row.kind == "boss" or row.kind == "trash" or row.kind == "rare" or row.kind == "mob" or row.kind == "drop"
                    local value = label .. (drop and ("  " .. Loot.ChanceText(row.chance)) or "") .. Loot.SideTag(row.side)
                    t:Pair(KIND_LABEL[row.kind] or "Source", value, "source")
                    local parts = {}
                    if sub then parts[#parts + 1] = sub end
                    if drop and RowCreature(row) then
                        local n, kills = Loot.SeenFrom(id, RowCreature(row))
                        if kills > 0 then parts[#parts + 1] = "you saw it " .. n .. " of " .. kills .. " looted" end
                    end
                    if #parts > 0 then t:More(table.concat(parts, "  ·  ")) end
                end
            end
        end
    end
    if more > 0 then t:More("+" .. more .. " more: " .. ns.Cmd.Text("loot", "item <name>")) end
    local total = Loot.Seen(id)
    if shown == 0 and total > 0 then t:Pair("You saw it drop", total .. (total == 1 and " time" or " times"), "source") end
end

-- A quest's title and state from the game when it knows them.
function Loot.QuestInfo(questId)
    local title, state
    if C_QuestLog and C_QuestLog.GetTitleForQuestID then title = S.Call(C_QuestLog.GetTitleForQuestID, questId) end
    local done
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then done = S.Call(C_QuestLog.IsQuestFlaggedCompleted, questId)
    elseif IsQuestFlaggedCompleted then done = S.Call(IsQuestFlaggedCompleted, questId) end
    if done == true then
        state = "done"
    else
        local index
        if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then index = S.Call(C_QuestLog.GetLogIndexForQuestID, questId)
        elseif GetQuestLogIndexByID then index = S.Call(GetQuestLogIndexByID, questId) end
        if Num(index) and index > 0 then state = "in your log" end
    end
    if type(title) ~= "string" or title == "" then
        local name = D("QuestName", questId)
        title = type(name) == "string" and name or nil
    end
    return title, state
end

local function QuestSection(t, id)
    if not Opt("lootTipQuests") then return end
    local shown = 0
    for _, row in ipairs(ItemSources(id)) do
        if type(row) == "table" and row.kind == "quest" and shown < MAX_SOURCES then
            local qid = Num(row.quest) and row.quest or (Num(row.id) and row.id) or nil
            local title, state
            if qid then title, state = Loot.QuestInfo(qid) end
            title = title or (RowText(row))
            if title then
                shown = shown + 1
                t:Pair(shown == 1 and "Quest reward" or " ", title .. (state and ("  " .. HEX.muted .. "(" .. state .. ")|r") or ""), "source")
            end
        end
    end
end

local function WishSection(t, id)
    if not Opt("lootTipWish") then return end
    local w = Loot.Wish(id)
    if w then t:Pair("Wishlist", w.note or "on your wishlist", "accent") end
end

-- Line order in the one block: gain (Release B, 5), price 10, sells 20, source 30, quests 35.
ns.Tooltip.AddItemSection("loot-wish", 3, WishSection)
ns.Tooltip.AddItemSection("loot-source", 30, SourceSection)
ns.Tooltip.AddItemSection("loot-quests", 35, QuestSection)

---------------------------------------------------------------------------
-- Waypoints: one click = one map marker, never in combat, never from a timer
---------------------------------------------------------------------------
-- The game's user waypoint (C_Map) and super-tracking, guarded: on a client
-- without them (Classic Era [VERIFY]) the place goes to chat as coordinates.
-- Only our own marker is ever cleared. The map is never opened for you.
local ours                     -- { map, x, y } of the marker we set

local function MapName(mapId)
    local info = C_Map and C_Map.GetMapInfo and S.Call(C_Map.GetMapInfo, mapId)
    return type(info) == "table" and type(info.name) == "string" and info.name or nil
end

local function Coord(v)
    if not Num(v) then return nil end
    if v > 1 then v = v / 100 end
    return (v >= 0 and v <= 1) and v or nil
end

-- true, or false and why. label: what is marked ("Deadmines entrance").
function Loot.Waypoint(mapId, x, y, label)
    x, y = Coord(x), Coord(y)
    if not (Num(mapId) and x and y) then return false, "no place" end
    if InCombat() then
        ns.Print("no map marker in combat: try again when it ends.")
        return false, "combat"
    end
    -- A job or a timer is never a click.
    if coroutine.running() then return false, "not a click" end
    local where = (label and (label .. ": ") or "") .. (MapName(mapId) or ("map " .. mapId))
        .. string.format(" %.1f, %.1f", x * 100, y * 100)
    local set = false
    if C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
        local ok, point = pcall(UiMapPoint.CreateFromCoordinates, mapId, x, y)
        if ok and point and pcall(C_Map.SetUserWaypoint, point) then
            set = true
            ours = { map = mapId, x = x, y = y }
            if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
                pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
            end
        end
    end
    if set then
        ns.Print("marked " .. where .. ": open your map to see it.")
        return true
    end
    ns.Print(where .. " (this client has no map marker).")
    return false, "no marker"
end

-- Clears the marker only when it is still the one we set.
function Loot.ClearWaypoint()
    if not ours then return false end
    local mine = ours
    ours = nil
    if not (C_Map and C_Map.GetUserWaypoint and C_Map.ClearUserWaypoint) then return false end
    local ok, cur = pcall(C_Map.GetUserWaypoint)
    if not ok or type(cur) ~= "table" then return false end
    local x, y
    if cur.position and cur.position.GetXY then x, y = cur.position:GetXY() elseif cur.position then x, y = cur.position.x, cur.position.y end
    if cur.uiMapID ~= mine.map or not Num(x) or math.abs(x - mine.x) > 1e-4 or math.abs(y - mine.y) > 1e-4 then return false end
    return pcall(C_Map.ClearUserWaypoint) and true or false
end

function Loot.OurWaypoint() return ours end

---------------------------------------------------------------------------
-- Opening the page (LootUI.lua; nothing opens until it is loaded)
---------------------------------------------------------------------------
-- arg for LootUI.ShowPage: { item = id } (item detail), { instance = id }
-- (Journal on it), { find = text } (search results).
function Loot.Open(tab, view, arg)
    if ns.Nav and ns.Nav.Go and ns.Nav.Go("loot", tab, view, arg) then return true end
    ns.Print("the Loot page opens after a game restart (its files are new).")
    return false
end

function Loot.ShowItem(itemId)
    itemId = ItemId(itemId)
    if not itemId then return false end
    local UI = ns.LootUI
    if UI and UI.ShowItem then
        local ok = pcall(UI.ShowItem, itemId)
        if ok then return true end
    end
    return Loot.Open(nil, nil, { item = itemId })
end

---------------------------------------------------------------------------
-- Item menu (Style.ContextMenu spec): never sends, loots or equips
---------------------------------------------------------------------------
-- Puts the link in a chat line the player has open: nothing is sent. The
-- chat box is never opened from here (an edit box opened by addon code can
-- carry taint into the player's own /commands typed there later).
function Loot.LinkInChat(itemId)
    local link = Loot.ItemLink(itemId)
    if not link then return false, "not loaded" end
    if ChatEdit_InsertLink then
        local ok, done = pcall(ChatEdit_InsertLink, link)
        if ok and done then return true end
    end
    ns.Print("open the chat box first (Enter), then pick Link in chat again.")
    return false, "no chat line"
end

-- Try on: the Loot page's own preview model (never in combat). Without the
-- page loaded, the game's dressing room, out of combat only.
function Loot.TryOn(itemId)
    if InCombat() then
        ns.Print("Try on waits until combat ends.")
        return false, "combat"
    end
    local UI = ns.LootUI
    if UI and UI.TryOn then return UI.TryOn(itemId) end
    local link = Loot.ItemLink(itemId)
    if not link then return false, "not loaded" end
    local fn = DressUpItemLink or DressUpLink
    if not fn then return false, "no dressing room" end
    return pcall(fn, link) and true or false
end

function Loot.ItemMenu(owner, itemId)
    itemId = ItemId(itemId)
    if not itemId then return nil end
    local link = Loot.ItemLink(itemId)
    local wished = Loot.Wish(itemId) ~= nil
    local combat = InCombat()
    return {
        title = Loot.ItemName(itemId) or ("Item " .. itemId),
        items = {
            { label = "Link in chat", pick = function() Loot.LinkInChat(itemId) end, disabled = not link,
                why = "the game has not loaded this item yet", tooltip = { "Link in chat", "Puts the link in the chat line you have open (press Enter first). Nothing is sent." } },
            { label = "Try on", pick = function() Loot.TryOn(itemId) end, disabled = combat or not link,
                why = combat and "not in combat" or "the game has not loaded this item yet" },
            { label = wished and "Remove from wishlist" or "Add to wishlist", pick = function() Loot.SetWish(itemId, not wished) end },
            { label = "Where from?", pick = function() Loot.ShowItem(itemId) end },
        },
    }
end

---------------------------------------------------------------------------
-- Tabs on the page's bar (lootTabs): at least one stays on
---------------------------------------------------------------------------
Loot.TABS = { "foryou", "journal", "world", "wishlist" }

function Loot.TabShown(key)
    local t = Opt("lootTabs")
    if type(t) ~= "table" or t[key] == nil then return true end
    return t[key] and true or false
end

-- false when it would hide the last tab.
function Loot.SetTabShown(key, on)
    local d = db()
    if type(d.lootTabs) ~= "table" then d.lootTabs = {} end
    if not on then
        local left = 0
        for _, k in ipairs(Loot.TABS) do
            if k ~= key and Loot.TabShown(k) then left = left + 1 end
        end
        if left == 0 then
            ns.Print("at least one Loot tab stays on the bar.")
            return false
        end
    end
    d.lootTabs[key] = on and true or false
    Changed("loot")
    return true
end

---------------------------------------------------------------------------
-- Home line
---------------------------------------------------------------------------
-- "new" until the player has met the page (dismissed one of its hint strips
-- or wished an item: opening a page writes nothing), the best place for your
-- level, the wishlist and what of it you saw drop.
local function MetPage(wishes)
    if #wishes > 0 then return true end
    for _, tab in ipairs(Loot.TABS) do
        if Loot.PageOption("hint:" .. tab) ~= nil then return true end
    end
    return false
end

function Loot.HomeStatus()
    local wishes = Loot.Wishes()
    local seen = 0
    for _, w in ipairs(wishes) do if Loot.Seen(w.id) > 0 then seen = seen + 1 end end
    local parts = {}
    if not MetPage(wishes) then
        parts[#parts + 1] = Style.TagText("new", "accent") .. " where gear drops for your level, a wishlist that tells you when it drops"
    end
    local UI = ns.LootUI
    local best = UI and UI.BestPlace and UI.BestPlace()
    if type(best) == "string" then parts[#parts + 1] = "best: " .. best end
    if #wishes > 0 then
        parts[#parts + 1] = #wishes .. " on your wishlist"
    else
        parts[#parts + 1] = HEX.muted .. "wishlist empty|r"
    end
    if seen > 0 then parts[#parts + 1] = Style.TagText(seen .. (seen == 1 and " wishlist drop" or " wishlist drops") .. " seen", "accent") end
    parts[#parts + 1] = "upgrades " .. ns.UnknownText("?")
    return { text = table.concat(parts, "  ·  "), tab = #wishes > 0 and "wishlist" or "foryou" }
end

---------------------------------------------------------------------------
-- /talod probe
---------------------------------------------------------------------------
function Loot.ProbeLines()
    local out = {}
    -- Proficiency spells ("Usable by me", "not for you"): every class knows Cloth.
    local fn = IsPlayerSpell or IsSpellKnown
    local known = {}
    if type(fn) == "function" then
        for name, spell in pairs({ cloth = 9078, leather = 9077, mail = 8737, plate = 750, shield = 9116 }) do
            if Knows(spell) then known[#known + 1] = name end
        end
        table.sort(known)
    end
    out[#out + 1] = "loot: proficiency spells " .. (type(fn) ~= "function" and "no API" or
        ((ProficiencyReadable() and "readable" or "NOT readable (Cloth unknown)") .. ", known: " .. (#known > 0 and table.concat(known, " ") or "none")))
    local r = lastRead
    if not r then
        out[#out + 1] = "loot: no loot window read this session (open a corpse, then probe again)"
        return out
    end
    local other = {}
    for k in pairs(r.other) do other[#other + 1] = tostring(k) end
    table.sort(other)
    out[#out + 1] = string.format("loot: last window (%s) %d slots, %d sources: %d creatures readable, %d secret, other kinds: %s",
        tostring(r.kind or "?"), r.slots, r.sources, r.creatures, r.secret, #other > 0 and table.concat(other, " ") or "none")
    return out
end

---------------------------------------------------------------------------
-- Settings › Loot
---------------------------------------------------------------------------
if ns.Options and ns.Options.AddSettings then
    ns.Options.AddSettings({
        { id = "loot.set.tipSource", key = "lootTipSource", label = "Show where an item drops in its tooltip", home = "settings/loot", type = "preference" },
        { id = "loot.set.tipQuests", key = "lootTipQuests", label = "Show quests that reward an item in its tooltip", home = "settings/loot", type = "preference" },
        { id = "loot.set.tipWish", key = "lootTipWish", label = "Mark wishlist items in tooltips", home = "settings/loot", type = "preference" },
        { id = "loot.set.wishAlert", key = "lootWishAlert", label = "Alert when a wishlist item drops", home = "settings/loot", type = "preference", notify = true },
        { id = "loot.set.recordDrops", key = "lootRecordDrops", label = "Record drops I see", home = "settings/loot", type = "preference" },
        { id = "loot.set.autoOpen", key = "lootAutoOpen", label = "Open the Journal on the instance I am in", home = "settings/loot", type = "preference" },
        { id = "loot.set.tabs.foryou", key = "lootTabs.foryou", label = "Tabs to show: For you", home = "settings/loot", type = "preference" },
        { id = "loot.set.tabs.journal", key = "lootTabs.journal", label = "Tabs to show: Journal", home = "settings/loot", type = "preference" },
        { id = "loot.set.tabs.world", key = "lootTabs.world", label = "Tabs to show: Open world", home = "settings/loot", type = "preference" },
        { id = "loot.set.tabs.wishlist", key = "lootTabs.wishlist", label = "Tabs to show: Wishlist", home = "settings/loot", type = "preference" },
        { id = "core.data.rule.lootSeen.on", key = "cleanLootSeen", label = "Drops you saw: use this rule", home = "settings/data", type = "preference" },
        { id = "core.data.rule.lootSeen.days", key = "cleanLootSeenDays", label = "Drops you saw: older than (days)", home = "settings/data", type = "preference", fine = true },
    })
end

local function SeenSummary()
    local d = Seen(false)
    local kills, items = 0, 0
    for _ in pairs(d and type(d.kills) == "table" and d.kills or {}) do kills = kills + 1 end
    for _ in pairs(d and type(d.items) == "table" and d.items or {}) do items = items + 1 end
    return kills, items
end

-- The lines these switches add, drawn by the same sections the tooltip uses
-- on two sample items (a boss drop and a quest reward): Settings › Loot ›
-- Item tooltips shows it live under the switches.
local PREVIEW_DROP = 5193     -- Cape of the Brotherhood (Edwin VanCleef)
local PREVIEW_QUEST = 166     -- The Defias Brotherhood: its first reward

function Loot.TooltipPreview()
    local lines = {}
    local rec = {}
    function rec:Pair(label, value) lines[#lines + 1] = HEX.muted .. tostring(label) .. "|r  " .. tostring(value) end
    function rec:More(text) lines[#lines + 1] = "      " .. HEX.muted .. tostring(text) .. "|r" end
    function rec:Line(text) lines[#lines + 1] = tostring(text) end
    local ok = pcall(SourceSection, rec, PREVIEW_DROP)
    local q = D("Quest", PREVIEW_QUEST)
    local reward = type(q) == "table" and ((q.choice or {})[1] or (q.reward or {})[1])
    if ok and reward then pcall(QuestSection, rec, reward) end
    if Opt("lootTipWish") then rec:Pair("Wishlist", "on your wishlist") end
    if #lines == 0 then
        return HEX.muted .. "Preview: every Loot line is off; item tooltips show none.|r"
    end
    return HEX.muted .. "Preview (under an item's tooltip):|r\n" .. table.concat(lines, "\n")
end

local TAB_LABELS = { foryou = "For you", journal = "Journal", world = "Open world", wishlist = "Wishlist" }

if ns.Options and ns.Options.AddSection then
    local W = ns.Options.Widgets
    ns.Options.AddSection("loot", {
        status = function()
            local kills = SeenSummary()
            return #Loot.Wishes() .. " on your wishlist  ·  " .. kills .. " creatures looted on record"
        end,
        groups = {
            { label = "Item tooltips", build = function(p, y)
                y = W.Checkbox(p, y, "lootTipSource", "Show where an item drops in its tooltip",
                    "Who drops it and how often (Classic chances; ? where nobody knows), and how often you saw it.")
                y = W.Checkbox(p, y, "lootTipQuests", "Show quests that reward an item in its tooltip",
                    "The quest's name from the game when it knows it, and whether you did it.")
                y = W.Checkbox(p, y, "lootTipWish", "Mark wishlist items in tooltips")
                return (W.LiveText(p, y, 96, Loot.TooltipPreview))
            end },
            { label = "Alerts", build = function(p, y)
                return (W.Checkbox(p, y, "lootWishAlert", "Alert when a wishlist item drops",
                    "A line in the middle of the screen in its own colour and sound, and one in chat, when a wishlist item is in "
                    .. "your loot window or up for a roll. Any enemy alert replaces it. Nothing is looted or rolled for you."))
            end },
            { label = "Recording", build = function(p, y)
                y = W.Checkbox(p, y, "lootRecordDrops", "Record drops I see",
                    "When you open a corpse, the creature and its uncommon or better items are counted, for your account only "
                    .. "(never shared). The Journal shows them as \"seen 2 of 14\". The cleanup rule is in Settings › Data.")
                return (W.LiveText(p, y, 18, function()
                    local kills, items = SeenSummary()
                    return HEX.muted .. kills .. " creatures and " .. items .. " items on record.|r"
                end))
            end },
            { label = "Page", build = function(p, y)
                y = W.Checkbox(p, y, "lootAutoOpen", "Open the Journal on the instance I am in")
                for _, key in ipairs(Loot.TABS) do
                    y = W.Checkbox(p, y, key, "Tabs to show: " .. TAB_LABELS[key],
                        "Hiding a tab takes it off the bar only: a command or a link still opens it. At least one stays on.",
                        nil, "lootTabs", {
                            get = function() return Loot.TabShown(key) end,
                            set = function(on) Loot.SetTabShown(key, on) end,
                            onChange = function() if ns.Options.Refresh then ns.Options.Refresh() end end,
                        })
                end
                return y
            end },
        },
    })
end

---------------------------------------------------------------------------
-- /talod loot
---------------------------------------------------------------------------
local TAB_WORDS = { foryou = { "foryou" }, ["for"] = { "foryou" }, journal = { "journal" }, dungeons = { "journal", "Dungeons" },
    raids = { "journal", "Raids" }, world = { "world" }, rares = { "world" }, wishlist = { "wishlist" }, wish = { "wishlist" } }

local function Usage()
    ns.Print("use " .. ns.Cmd.Text("loot", "[foryou|journal|world|wishlist|<instance>]") .. ", "
        .. ns.Cmd.Text("loot", "find <text>") .. ", " .. ns.Cmd.Text("loot", "item <item>") .. " or "
        .. ns.Cmd.Text("loot", "wish add|remove <item>") .. ".")
end

function Loot.Slash(command, rest)
    if command ~= "loot" then return false end
    rest = rest or ""
    local word, more = rest:match("^(%S*)%s*(.-)$")
    local w = (word or ""):lower()
    if w == "" then
        Loot.Open()
        return true
    end
    if w == "wish" and more ~= "" then
        local verb, what = more:match("^(%S+)%s*(.-)$")
        verb = (verb or ""):lower()
        if verb ~= "add" and verb ~= "remove" then Usage() return true end
        local id = Loot.FindItem(what)
        if not id then
            ns.Print("no item \"" .. tostring(what) .. "\" known yet: shift-click its link into the command, or see it once.")
            return true
        end
        local name = Loot.ItemLink(id) or Loot.ItemName(id) or ("item " .. id)
        local changed = Loot.SetWish(id, verb == "add")
        ns.Print(name .. (verb == "add" and (changed and " is on your wishlist." or " was on your wishlist already.")
            or (changed and " is off your wishlist." or " was not on your wishlist.")))
        return true
    end
    if w == "find" then
        if more == "" then Usage() return true end
        Loot.Open(nil, nil, { find = more })
        return true
    end
    if w == "item" then
        local id = Loot.FindItem(more)
        if id then Loot.ShowItem(id) else ns.Print("no item \"" .. more .. "\" known yet.") end
        return true
    end
    local tab = TAB_WORDS[w]
    if tab and more == "" then
        Loot.Open(tab[1], tab[2])
        return true
    end
    -- Tab and verb words win over instance names. "journal dm", "dire maul",
    -- "the deadmines": the whole name first, then its first word.
    -- An umbrella word (sm, diremaul, brs, strat) opens the first wing with
    -- the others to pick from.
    local function OpenPlace(text)
        local instance, wings = D("ShortName", text)
        if instance == nil then return false end
        Loot.Open("journal", nil, { instance = instance, wings = wings })
        return true
    end
    if tab and tab[1] == "journal" and more ~= "" and OpenPlace(more) then return true end
    if OpenPlace(rest) or OpenPlace(w) then return true end
    Usage()
    return true
end

---------------------------------------------------------------------------
-- Module
---------------------------------------------------------------------------
local function OnEvent(event, ...)
    if event == "LOOT_READY" or event == "LOOT_OPENED" then
        OnLootWindow()
    elseif event == "LOOT_CLOSED" then
        windowRead = false
    elseif event == "START_LOOT_ROLL" then
        OnRoll((...))
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellId = ...
        Loot.OnCast(unit, spellId)
    end
end

ns.RegisterModule("Loot", {
    init = function()
        ns.Data.Source("loot")
        ns.Data.Source("lootSeen")
    end,
    events = { "LOOT_READY", "LOOT_OPENED", "LOOT_CLOSED", "START_LOOT_ROLL", "UNIT_SPELLCAST_SUCCEEDED" },
    onEvent = OnEvent,
    slash = Loot.Slash,
})
end
