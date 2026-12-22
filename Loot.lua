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

-- Lines between two Data.Step calls in the long loops over the data (a 256-line bucket in one
-- go ran 0.5 ms and more: a slice that ends inside it goes over the frame budget).
local STEP_EVERY = 32

-- Every line of a bucketed table: fn(id, rest) for each, Data.Step every STEP_EVERY lines.
local function EachLine(tbl, fn)
    if not tbl then return end
    local n = 0
    for _, bucket in pairs(tbl) do
        for id, rest in strgmatch(bucket, "\n?(%d+)\t([^\n]*)") do
            fn(tonumber(id), rest)
            n = n + 1
            if n % STEP_EVERY == 0 then Data.Step() end
        end
        Data.Step()
    end
end

-- The first field (the name) of a bucketed table's line, without splitting the rest (a
-- creature's line holds its whole drop list).
local function FirstField(tbl, id)
    id = tonumber(id)
    if not (tbl and id) then return nil end
    local bucket = tbl[math.floor(id / BUCKET)]
    if not bucket then return nil end
    local key = "\n" .. id .. "\t"
    local a = strfind(bucket, key, 1, true)
    if not a then return nil end
    local from = a + #key
    local b = strfind(bucket, "[\t\n]", from)
    return strsub(bucket, from, (b or #bucket + 1) - 1)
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

-- Group sizes the game uses; any other answer (0, a secret, 1, 60) is not a size.
local SIZES = { [5] = true, [10] = true, [20] = true, [25] = true, [40] = true }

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
    if type(size) ~= "number" or not SIZES[size] then size = nil end
    return lo, hi, size
end

-- The size to show: the game's when it answers, except for a dungeon whose data (the client's
-- MapDifficulty table, read by the generator) says otherwise. The group finder may report the old
-- raid-group cap of 10 for a 5-player dungeon [VERIFY] in game:
-- /run print(select(13, GetLFGDungeonInfo(5))). Raids take the game's answer.
local function PickSize(inst, gameSize)
    if not gameSize then return end
    inst.sizeGame = gameSize
    if inst.size and inst.size ~= gameSize and inst.kind == "dungeon" then
        inst.sizeConflict = true
        return
    end
    inst.size, inst.sizeSource = gameSize, "game"
end

local function DecodeInstance(id, s)
    local f = Split(s, "|")
    local ex, ey = strmatch(f[8] or "", "(%d+),(%d+)")
    local mapID = Num(f[9])
    local inst = {
        id = id, kind = KIND[f[1]] or f[1], name = f[2], dataName = f[2], minLevel = Num(f[3]), maxLevel = Num(f[4]),
        enterLevel = Num(f[5]), size = Num(f[6]), zone = Num(f[7]), map = mapID,
        forever = strfind(f[10] or "", "f", 1, true) ~= nil,
        short = Split(f[11], ","), art = Split(f[12], ","), loadingScreen = Num(f[13]), lfg = Num(f[14]),
        source = "generated", levelSource = "generated", sizeSource = "generated",
    }
    if ex and inst.zone then inst.entrance = { zone = inst.zone, x = tonumber(ex) / 1000, y = tonumber(ey) / 1000 } end
    if not SIZES[inst.size or 0] then inst.size = nil end
    -- Flag m: the top of the band is from public announcements, not the client (one level per dungeon there).
    if inst.maxLevel and strfind(f[10] or "", "m", 1, true) then inst.maxLevelConfidence = "medium" end
    -- The client's own (localized) name for a whole map; wings keep ours ("Scarlet Monastery: Library").
    if mapID == id then
        local name = GetRealZoneText and GameText(GetRealZoneText, mapID)
        if name then inst.name, inst.nameSource = name, "game" end
    end
    -- Level band and size from the group finder where the client answers; the generated ones otherwise.
    local lo, hi, size = LfgInfo(inst.lfg)
    if lo then inst.minLevel, inst.maxLevel, inst.levelSource, inst.maxLevelConfidence = lo, hi, "game", nil end
    PickSize(inst, size)
    return inst
end

-- An instance's group size as text: the number, or "?" when neither the game nor the data knows it.
function Loot.SizeText(inst)
    local n = inst and inst.size
    return n and tostring(n) or tostring(ns.UNKNOWN)
end

local function AllInstances()
    return Memo("lootInstances", function()
        local d, byId, list = D(), {}, {}
        for id, s in pairs(d and d.inst or {}) do
            local inst = DecodeInstance(id, s)
            byId[id] = inst
            list[#list + 1] = inst
            if #list % 4 == 0 then Data.Step() end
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
                -- A step per boss: a raid's bosses decoded in one go were a
                -- long stretch of a background build (For you).
                for _, b in ipairs(Loot.Bosses(id)) do
                    for _, row in ipairs(Loot.Drops("creature", b.id)) do out[#out + 1] = row end
                    Data.Step()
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
-- band may drop, or nil. A string search, unless the index below is built: a search walks the
-- whole list in C (a tenth of a millisecond a call), thousands of times in Best in Slot's
-- candidates.
-- The index: [item] = its "lo-hi:side" text, built once (in steps inside a background job);
-- Loot.WorldDropIndex() builds it, WorldDrop only reads it when it is there.
local function WorldIndexBuild()
    local d, out, n = D(), {}, 0
    if not (d and type(d.world) == "string") then return out end
    for id, rest in strgmatch(d.world, ",(%d+):([^,]*)") do
        out[tonumber(id)] = rest
        n = n + 1
        if n % 128 == 0 then Data.Step() end
    end
    return out
end
function Loot.WorldDropIndex() return Memo("lootWorldIdx", WorldIndexBuild) end
function Loot.WorldDrop(itemId)
    local d = D()
    itemId = tonumber(itemId)
    if not (d and type(d.world) == "string" and itemId) then return nil end
    local lo, hi, side
    if Data.Has("lootWorldIdx", Key()) then
        local rest = Loot.WorldDropIndex()[itemId]
        if not rest then return nil end
        lo, hi, side = strmatch(rest, "^(%d+)%-(%d+):?(%a?)$")
    else
        lo, hi, side = strmatch(d.world, "," .. itemId .. ":(%d+)%-(%d+):?(%a?),")
    end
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
            -- Neither the game nor the data names it: the unknown tag, never "Map <id>".
            if type(z.name) ~= "string" or z.name == "" then z.name = ns.UnknownText("?") end
            z.rares = #IdList(d.rare and d.rare[id])
            byId[id] = z
            list[#list + 1] = z
            -- The client's map read per zone: a few per step.
            if #list % 4 == 0 then Data.Step() end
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
    -- The chain's earlier steps, first step first: { id, name, level, giver }.
    q.chain = {}
    for step in strgmatch(f[11] or "", "[^;]+") do
        local sid, sname, slevel, sgiver = strmatch(step, "^(%d+)~([^~]*)~(%-?%d*)~(.*)$")
        if sid then
            q.chain[#q.chain + 1] = { id = tonumber(sid), name = sname, level = Num(slevel), giver = Place(sgiver) }
        end
    end
    -- The client's title (localized) when it has the quest cached.
    local title = C_QuestLog and C_QuestLog.GetTitleForQuestID and GameText(C_QuestLog.GetTitleForQuestID, q.id)
    if title then q.name, q.nameSource = title, "game" end
    return q
end

-- Whether a bucketed table has a line for `id` (no fields read: nothing allocated past the key).
local function HasLine(tbl, id)
    id = tonumber(id)
    if not (tbl and id) then return false end
    local bucket = tbl[math.floor(id / BUCKET)]
    return bucket ~= nil and strfind(bucket, "\n" .. id .. "\t", 1, true) ~= nil
end

-- How many Loot.Quests(id) holds, without decoding them (a tile's tag; the list itself
-- is built when the place opens). Kept per place: tiles ask on every redraw, and the
-- data never changes in a session.
function Loot.QuestCount(id)
    id = tonumber(id) or id
    return Memo("lootQuestCount:" .. tostring(id), function()
        local d = D()
        if not d then return 0 end
        local list = (d.inst[id] and d.iquest and d.iquest[id]) or (d.zquest and d.zquest[id])
        local n = 0
        for _, qid in ipairs(IdList(list)) do if HasLine(d.quest, qid) then n = n + 1 end end
        return n
    end)
end

-- Whether Loot.Quests(id) is built (a page may build it in the background first).
function Loot.QuestsKept(id) return Data.Has("lootQuests:" .. tostring(tonumber(id) or id), Key()) end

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
            Data.Step()
        end
        table.sort(out, function(a, b)
            if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
            return a.name < b.name
        end)
        return out
    end)
end

-- A quest's status from the client's quest log (game first; nil = unreadable, "?"):
-- "done" (flagged completed), "ready" (in your log, objectives complete), "log" (in
-- your log), "locked" (an earlier chain step not done, your level too low, the
-- other faction's), "available" (none of those). why = what locks it.
local function QuestDone(id)
    local v
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then v = S.Call(C_QuestLog.IsQuestFlaggedCompleted, id)
    elseif IsQuestFlaggedCompleted then v = S.Call(IsQuestFlaggedCompleted, id) end
    if v == true or v == 1 then return true end
    if v == false or v == 0 then return false end
    return nil
end
Loot.QuestDone = QuestDone

local function QuestLogIndex(id)
    local index
    if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then index = S.Call(C_QuestLog.GetLogIndexForQuestID, id)
    elseif GetQuestLogIndexByID then index = S.Call(GetQuestLogIndexByID, id)
    else return nil, false end
    return (type(index) == "number" and index > 0) and index or nil, true
end

-- Objectives complete for a quest in the log [VERIFY both clients: C_QuestLog.IsComplete,
-- IsQuestComplete, GetQuestLogTitle's 6th return (1 = complete, -1 = failed)].
local function QuestComplete(id, index)
    local v
    if C_QuestLog and C_QuestLog.IsComplete then v = S.Call(C_QuestLog.IsComplete, id)
    elseif IsQuestComplete then v = S.Call(IsQuestComplete, id)
    elseif GetQuestLogTitle and index then v = select(6, S.CallMulti(8, GetQuestLogTitle, index)) end
    return v == true or v == 1
end

function Loot.QuestStatus(qid, q)
    q = q or Loot.Quest(qid)
    local id = tonumber(qid) or (q and q.id)
    if not id then return nil end
    local done = QuestDone(id)
    if done == true then return "done" end
    local index, readable = QuestLogIndex(id)
    if index then return QuestComplete(id, index) and "ready" or "log" end
    if done == nil or not readable then return nil end
    -- Not done, not in the log: locked or available.
    if q then
        for i = #(q.chain or {}), 1, -1 do
            local step = q.chain[i]
            local sd = QuestDone(step.id)
            if sd == nil then return nil end
            if not sd then return "locked", "first: " .. tostring(step.name or step.id) end
        end
        local lvl = S.Call(UnitLevel, "player")
        if type(lvl) == "number" and q.minLevel and lvl < q.minLevel then return "locked", "level " .. q.minLevel end
        if q.side then
            local fac = S.Call(UnitFactionGroup, "player")
            if type(fac) == "string" and fac:sub(1, 1) ~= q.side then return "locked", (q.side == "A" and "Alliance" or "Horde") .. " only" end
        end
    end
    return "available"
end

-- Status of each earlier step of a quest's chain, first step first:
-- { step, status } (status as Loot.QuestStatus, "done" / "log" / ... / nil).
function Loot.QuestChain(q)
    local out = {}
    for _, step in ipairs(q and q.chain or {}) do
        local st
        local d = QuestDone(step.id)
        if d == true then st = "done"
        else
            local index, readable = QuestLogIndex(step.id)
            if index then st = QuestComplete(step.id, index) and "ready" or "log"
            elseif d == false and readable then st = "open" end
        end
        out[#out + 1] = { step = step, status = st }
    end
    return out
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
-- statsPartial: the client's stats do not yet hold every stat the item has (the simulator's rule,
-- Sim.ItemStats' partial); its data arriving changes "lootItems" so what was built from it is built again.
local partialItems, itemReading = {}, false
Loot.partialItems = partialItems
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
                -- Complete? Only items with a list of expected stats are checked (cheap for the rest).
                local Sm = ns.Sim
                if not itemReading and Sm and Sm.ItemFx and Sm.EffectWhy then
                    -- Set first: ItemFx reads Loot.Item again for a Classic-row item.
                    itemReading = true
                    local okF, fx = pcall(Sm.ItemFx, id)
                    if okF and type(fx) == "table" and (fx.expect or fx.expectMin) then
                        local okW, w = pcall(Sm.EffectWhy, id)
                        if okW and w == "partial" then it.statsPartial, partialItems[id] = true, true end
                    end
                    itemReading = false
                end
            end
        end
    end
    return it
end

-- Does the item read like the plain item of a random bonus ("... of the Bear"), whose stats come
-- with the bonus it drops with? An uncommon armor piece with armor (and block) and nothing else,
-- in no set. The data has no field for it; checked against CMaNGOS item_template's
-- RandomProperty: 492 of the 507 generated rows of that shape have one, the other 15 are fixed
-- items that then show "?" (the safe side). Not caught here: weapons, and items with fixed stats
-- beside the bonus (the game's tooltip line catches those when it has the item, Sim.ItemStats).
-- item: an item id (its generated row is read), or a Loot.Item table (nothing read again).
local function RandomShape(quality, class, set, effects, stats)
    if quality ~= 2 or class ~= 4 or set then return false end
    if type(effects) == "table" and effects[1] then return false end
    for code in pairs(stats or {}) do
        if code ~= "arm" and code ~= "block" then return false end
    end
    return true
end
function Loot.RandomBonus(item)
    if type(item) == "table" then return RandomShape(item.quality, item.class, item.set, item.effects, item.stats) end
    local f = ItemRow(item)
    if not f then return false end
    local stats, effects = RowStats(f[6])
    return RandomShape(Num(f[2]), Num(strmatch(f[5] or "", "^(%d+)%.")), Num(f[9]), effects, stats)
end

-- The generated row's effects and set, without the client's data (Sim.ItemGuess): effects
-- { { kind, spell } }, set id; nil when the data has no row for the item.
function Loot.RowEffects(id)
    local f = ItemRow(tonumber(id))
    if not f then return nil end
    local _, effects = RowStats(f[6])
    return effects, Num(f[9])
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
-- Class restrictions. A mask of class ids (bit = 2^(id - 1), the nine Classic
-- classes). The game first: the item tooltip's "Classes:" line, read once per
-- item the client has cached (never a server request); then the generated
-- row (Forever ItemSparse / CMaNGOS AllowableClass). nil = unknown.
---------------------------------------------------------------------------
local CLASS_ID = { WARRIOR = 1, PALADIN = 2, HUNTER = 3, ROGUE = 4, PRIEST = 5, SHAMAN = 7, MAGE = 8, WARLOCK = 9, DRUID = 11 }
local CLASS_ALL = 1503
Loot.CLASS_ID, Loot.CLASS_ALL = CLASS_ID, CLASS_ALL

local function HasClass(mask, id) return math.floor(mask / 2 ^ (id - 1)) % 2 == 1 end
Loot.HasClass = HasClass

-- Class names as the tooltip writes them (localized, both genders, English too) -> class id.
local classByName
local function ClassByName()
    if classByName then return classByName end
    local t = {}
    for file, id in pairs(CLASS_ID) do t[strlower(file)] = id end
    for _, names in ipairs({ LOCALIZED_CLASS_NAMES_MALE, LOCALIZED_CLASS_NAMES_FEMALE }) do
        if type(names) == "table" then
            for file, name in pairs(names) do
                if CLASS_ID[file] and type(name) == "string" then t[strlower(name)] = CLASS_ID[file] end
            end
        end
    end
    classByName = t
    return t
end

-- The tooltip's answer: the mask of its "Classes:" line, CLASS_ALL when it has none, nil when
-- unreadable (not cached, no API, a secret line, a class name we do not know).
local function TooltipClasses(id)
    if not (C_TooltipInfo and C_TooltipInfo.GetItemByID) or not Cached(id) then return nil end
    local data, hidden = S.Call(C_TooltipInfo.GetItemByID, id)
    if hidden or type(data) ~= "table" or type(data.lines) ~= "table" or not data.lines[1] then return nil end
    local fmt = type(ITEM_CLASSES_ALLOWED) == "string" and ITEM_CLASSES_ALLOWED or "Classes: %s"
    local prefix = fmt:gsub("%%s.*$", "")
    for _, line in ipairs(data.lines) do
        local text = type(line) == "table" and line.leftText
        if S.IsSecret(text) then return nil end
        if type(text) == "string" and prefix ~= "" and strsub(text, 1, #prefix) == prefix then
            local mask, names, seen = 0, ClassByName(), {}
            for name in strgmatch(strsub(text, #prefix + 1), "[^,]+") do
                local cid = names[strlower((name:gsub("^%s+", ""):gsub("%s+$", "")))]
                if not cid then return nil end
                if not seen[cid] then seen[cid], mask = true, mask + 2 ^ (cid - 1) end
            end
            return mask
        end
    end
    return CLASS_ALL
end

local gameClasses = {}   -- item id -> the tooltip's mask (definite answers only: one number per item)

-- The classes that may use an item: mask, source ("game" | "generated"), or nil when unknown.
function Loot.ClassMask(id)
    id = tonumber(id)
    if not id then return nil end
    local g = gameClasses[id]
    if not g then
        g = TooltipClasses(id)
        if g then gameClasses[id] = g end
    end
    if g then return g, "game" end
    local d = D()
    local f = d and d.itemClasses and ItemRow(id)
    if not f then return nil end
    return Num(f[11]) or CLASS_ALL, "generated"
end

---------------------------------------------------------------------------
-- Where an item comes from
---------------------------------------------------------------------------
-- Crafted gear: ProfessionData recipes by the item they create (read only): [item] = the recipe's
-- spell id, or a list of them when several make it. Built in the Loot page's warm-up after login
-- (Loot.CraftedIndex), in steps: built inside an item click it was the whole of that click's frame
-- and more (every recipe of every profession). Only ids are kept; CraftedSources makes the rows.
local function Crafted()
    return Memo("lootCrafted", function()
        local out = {}
        local pd = ns.ProfessionData
        local n = 0
        for sid, r in pairs(pd and pd.recipes or {}) do
            n = n + 1
            if n % STEP_EVERY == 0 then Data.Step() end
            local item = r.creates
            if item then
                local had = out[item]
                if had == nil then out[item] = sid
                elseif type(had) == "table" then had[#had + 1] = sid
                else out[item] = { had, sid } end
            end
        end
        return out
    end)
end
function Loot.CraftedIndex() return Crafted() end

-- The crafted sources of an item, added to out.
local function CraftedSources(id, out)
    local c = Crafted()[id]
    if c == nil then return end
    local recipes = ns.ProfessionData and ns.ProfessionData.recipes or {}
    local function add(sid)
        local r = recipes[sid]
        if r then out[#out + 1] = { kind = "crafted", id = sid, name = r.name, profession = r.prof, skill = r.skill } end
    end
    if type(c) == "table" then for _, sid in ipairs(c) do add(sid) end else add(c) end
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
    CraftedSources(id, out)
    for _, s in ipairs(vendors) do out[#out + 1] = s end
    for _, s in ipairs(shared) do out[#out + 1] = s end
    local w = Loot.WorldDrop(id)
    if w then
        out[#out + 1] = { kind = "world", id = 0, name = "Random world drop", minLevel = w.minLevel, maxLevel = w.maxLevel,
            side = w.side }
    end
    return out
end

-- The classes a quest is for: its mask (CLASS_ALL when open to all).
function Loot.QuestClasses(q)
    local m = q and q.classes
    if type(m) ~= "number" or m <= 0 then return CLASS_ALL end
    local mask = 0
    for _, cid in pairs(CLASS_ID) do if HasClass(m, cid) then mask = mask + 2 ^ (cid - 1) end end
    return mask
end

-- An item only class quests give (no drop, vendor, shared drop, recipe or world drop): the classes
-- those quests are for; CLASS_ALL otherwise. Kept per item (a number each, bounded by the data).
local questOnly = {}
function Loot.QuestOnlyClasses(id)
    id = tonumber(id)
    if not id then return CLASS_ALL end
    local v = questOnly[id]
    if v then return v end
    v = CLASS_ALL
    local f = ItemRow(id)
    if f and f[10] and f[10] ~= "" and not strfind(f[10], "[csv]") and Crafted()[id] == nil and not Loot.WorldDrop(id) then
        local mask, any = 0, false
        for n in strgmatch(f[10], "q(%d+)") do
            local q = Loot.Quest(n)
            if not q then
                mask = CLASS_ALL
                any = true
                break
            end
            local m = Loot.QuestClasses(q)
            for _, cid in pairs(CLASS_ID) do
                if HasClass(m, cid) and not HasClass(mask, cid) then mask = mask + 2 ^ (cid - 1) end
            end
            any = true
        end
        if any then v = mask end
    end
    questOnly[id] = v
    return v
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
            if n % STEP_EVERY == 0 then Data.Step() end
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
                for i, cid in ipairs(IdList(list)) do
                    add("boss", cid, FirstField(d.cre, cid), z and z.name)
                    if i % 16 == 0 then Data.Step() end
                end
                Data.Step()
            end
            -- Open-world mobs with notable drops (kind "mob"; each once).
            local seenMob = {}
            for zoneId, list in pairs(d.mob or {}) do
                local z = AllZones().byId[zoneId]
                for i, cid in ipairs(IdList(list)) do
                    if not seenMob[cid] then
                        seenMob[cid] = true
                        add("mob", cid, FirstField(d.cre, cid), z and z.name)
                    end
                    if i % 16 == 0 then Data.Step() end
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

local KIND_RANK = { instance = 1, zone = 2, boss = 3, quest = 4, item = 5, mob = 6 }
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
    -- [VERIFY] the Forever dungeons' band tops (3267-3275) and Lower Spire's size (31).
    out("   group finder Forever: 3271 (Dalaran) %s  3273 (Thanes) %s  31 (Lower Spire) %s",
        GetLFGDungeonInfo and lfg(3271) or "-", GetLFGDungeonInfo and lfg(3273) or "-", GetLFGDungeonInfo and lfg(31) or "-")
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
-- or nil when it is missing or fails. Reached from background jobs too (Best in
-- Slot's candidates ask whether your class may use each item): the pause points
-- inside (a memo's Data.Step) are held while it runs, since pcall cannot yield
-- in Lua 5.1 and a pause there failed the call (the item then counted as for
-- every class).
local function D(name, ...)
    local fn = Loot[name]
    if type(fn) ~= "function" then return nil end
    local hold = Data.HoldSteps and Data.HoldSteps(1)
    local ok, a, b = pcall(fn, ...)
    if hold then Data.HoldSteps(-1) end
    if not ok then return nil end
    return a, b
end
Loot.DataCall = D

-- Loot.ItemSources kept per item (tooltips refresh several times a second;
-- the wishlist and the item detail read the same rows). No pcall around the
-- memo: a background build may pause in it. Callers must not change the rows.
-- At most SOURCES_KEPT items are kept (2-4 KB each): the one read longest ago goes first.
Loot.SOURCES_KEPT = 200
local srcUsed, srcCount, srcTick = {}, 0, 0

local function SourcesName(id) return "lootSrc:" .. id .. ":" end

local function TouchSources(id)
    srcTick = srcTick + 1
    if not srcUsed[id] then
        srcCount = srcCount + 1
        while srcCount > Loot.SOURCES_KEPT do
            local oldest, at
            for k, t in pairs(srcUsed) do
                if not at or t < at then oldest, at = k, t end
            end
            srcUsed[oldest], srcCount = nil, srcCount - 1
            ns.Data.Forget(SourcesName(oldest))
        end
    end
    srcUsed[id] = srcTick
end

function Loot.Sources(itemId)
    local id = tonumber(itemId) or (type(itemId) == "string" and tonumber(itemId:match("item:(%d+)")))
    if not id or type(Loot.ItemSources) ~= "function" then return {} end
    local v = ns.LOOT_DATA and ns.LOOT_DATA.v
    TouchSources(id)
    return ns.Data.Memo(SourcesName(id), tostring(v), function() return Loot.ItemSources(id) or {} end)
end

-- How many items' sources are kept now (tests, /talod memory).
function Loot.SourcesKept() return srcCount end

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
local CLASS_ID_OF = Loot.CLASS_ID
local CLASS_ALL_ = Loot.CLASS_ALL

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

-- This character's class id, or nil when the game does not say.
function Loot.MyClassId()
    local _, file = S.CallMulti(2, UnitClass, "player")
    return type(file) == "string" and CLASS_ID_OF[file] or nil
end

-- May this character's class use (and get) the item? true / false / nil (unknown: kept, tagged "?").
-- false when the item names other classes only (game tooltip, else the data), or when only quests
-- for other classes give it.
function Loot.ClassAllowed(itemId)
    local mask = D("ClassMask", itemId)
    local quest = D("QuestOnlyClasses", itemId) or CLASS_ALL_
    if mask == CLASS_ALL_ and quest == CLASS_ALL_ then return true end
    local cid = Loot.MyClassId()
    if not cid then return nil end
    if quest ~= CLASS_ALL_ and not Loot.HasClass(quest, cid) then return false end
    if not mask then return nil end
    return Loot.HasClass(mask, cid)
end

-- The item's own class mask without asking anything new (Loot.ClassAllowed reads the tooltip
-- and walks quests): the tooltip's answer already read, else the generated row's mask, its
-- field read in place and kept per item (a number). false when it names other classes only;
-- true or nil otherwise. For long lists of items.
local rowMask = {}
function Loot.ItemClassAllowed(itemId)
    local id = tonumber(itemId)
    if not id then return nil end
    local m = gameClasses[id]
    if not m then
        m = rowMask[id]
        if m == nil then
            m = false
            local d = ns.LOOT_DATA
            local bucket = d and d.itemClasses and d.item and d.item[math.floor(id / BUCKET)]
            local a = bucket and strfind(bucket, "\n" .. id .. "\t", 1, true)
            if a then
                -- A row without the field (open to all) ends before its 11th tab: a tab found
                -- past the row's end is the next row's and is not read.
                local eol = strfind(bucket, "\n", a + 1, true) or #bucket + 1
                local at = strfind(bucket, "\t", a + 1, true)
                for _ = 1, 10 do at = at and strfind(bucket, "\t", at + 1, true) end
                if at and at > eol then at = nil end
                local stop = at and strfind(bucket, "[\t\n]", at + 1)
                m = at and tonumber(strsub(bucket, at + 1, (stop or #bucket + 1) - 1)) or false
            end
            rowMask[id] = m
        end
    end
    if not m or m == CLASS_ALL then return true end
    local cid = Loot.QuestForMeClass and Loot.QuestForMeClass() or Loot.MyClassId()
    if not cid then return nil end
    return HasClass(m, cid)
end

-- Whether a quest is for your class: false when it is a class quest for other classes only,
-- nil when your class is not read. Allocates nothing (the class id is kept once read).
local myClassId
-- Your class id, read once (it never changes in a session).
function Loot.QuestForMeClass()
    myClassId = myClassId or Loot.MyClassId()
    return myClassId
end
function Loot.QuestForMe(q)
    local m = Loot.QuestClasses(q)
    if m == CLASS_ALL then return true end
    local cid = Loot.QuestForMeClass()
    if not cid then return nil end
    return HasClass(m, cid)
end

local function Proficient(it)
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

-- true / false, or nil when the game does not say (class restriction or proficiency unknown).
function Loot.Usable(itemId)
    local it = D("Item", itemId)
    if type(it) ~= "table" or not Num(it.class) then return nil end
    local allowed = Loot.ClassAllowed(it.id)
    if allowed == false then return false end
    local prof = Proficient(it)
    if prof == false then return false end
    if allowed == nil then return nil end
    return prof
end

-- "?" when Usable is unknown (the row stays listed), "" otherwise.
function Loot.UsableTag(itemId)
    return Loot.Usable(itemId) == nil and tostring(ns.UNKNOWN) or ""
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

-- Loot.Gain and Loot.Fingerprint: the Gains section at the end of this file.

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

-- { { id, at, note } }, oldest first. Kept until the wishlist changes (the page's
-- tab tag, title status and Home line read it on every redraw): treat it as read-only.
local function BuildWishes(c)
    local out = {}
    for id, w in pairs(c and type(c.wish) == "table" and c.wish or {}) do
        out[#out + 1] = { id = id, at = w.at, note = w.note }
    end
    table.sort(out, function(a, b)
        if a.at ~= b.at then return (a.at or 0) < (b.at or 0) end
        return a.id < b.id
    end)
    return out
end
local function WishKey(c)
    return ns.Data.Key({ "loot" }) .. "|" .. tostring(ns.Store and ns.Store.CharKey()) .. "|" .. tostring(c and c.wish)
end
function Loot.Wishes()
    local c = Mine(false)
    if not (ns.Data and ns.Data.Memo) then return BuildWishes(c) end
    return ns.Data.Memo("loot:wishes", WishKey(c), function() return BuildWishes(c) end)
end

-- How many items are on this character's wishlist (no sort).
function Loot.WishCount()
    local c = Mine(false)
    local n = 0
    for _ in pairs(c and type(c.wish) == "table" and c.wish or {}) do n = n + 1 end
    return n
end

-- Wished items you saw drop at least once (kept until the wishlist or the drops seen change).
function Loot.WishesSeen()
    local function count()
        local n = 0
        for _, w in ipairs(Loot.Wishes()) do if Loot.Seen(w.id) > 0 then n = n + 1 end end
        return n
    end
    if not (ns.Data and ns.Data.Memo) then return count() end
    return ns.Data.Memo("loot:wishesSeen", WishKey(Mine(false)) .. "|" .. ns.Data.Key({ "lootSeen" }), count)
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
        -- An unreadable date is unknown, not old: the record stays.
        if Num(last) and last < cutoff then gone[cid] = s n = n + 1 end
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
    local names, seen, ids = {}, {}, {}
    for _, e in ipairs(list or {}) do
        local id = ItemId(e.id or e.link)
        if id and not seen[id] and Loot.Wish(id) and now - (wishAt[id] or -math.huge) >= WISH_ITEM_GAP then
            seen[id] = true
            wishAt[id] = now
            ids[#ids + 1] = id
            names[#names + 1] = (type(e.link) == "string" and e.link) or Loot.ItemName(id) or ("item " .. id)
        end
    end
    if #names == 0 then return 0 end
    local text = table.concat(names, ", ")
    local center, sound, chat = Opt("alertCenterText") ~= false, Opt("alertSound") ~= false, Opt("alertChat") ~= false
    local shown = false
    if center and ns.Alerts and ns.Alerts.Notice then
        -- Line 2: on your wishlist · the boss · the gain (left out when unknown).
        local sub = { "on your wishlist" }
        if #ids == 1 then
            local src = Loot.Sources and Loot.Sources(ids[1])
            if src and src[1] and src[1].name then sub[#sub + 1] = tostring(src[1].name) end
            local g = Loot.Gain and Loot.Gain(ids[1])
            local line = Loot.AlertGain(g)
            if line then sub[#sub + 1] = line end
        end
        shown = ns.Alerts.Notice(text .. (#names == 1 and " dropped" or " dropped"), sound, table.concat(sub, " \194\183 ")) and true or false
    end
    -- An enemy line on screen: the wishlist goes to chat only (never over or before it).
    if center and not shown then chat = true end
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
    if first then ns.After(0, FlushRolls) end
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

local function SourceSection(t, id, always)
    if not always and not Opt("lootTipSource") then return end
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

-- A quest row for this character: its side shown (Loot.SideShown) and its class mask open to your
-- class. Unknown faction, class or quest: shown.
local function QuestForMe(row, qid)
    if Loot.SideShown and not Loot.SideShown(row.side) then return false end
    local q = qid and D("Quest", qid)
    local cid = Loot.MyClassId and Loot.MyClassId()
    if type(q) ~= "table" or not cid or not Loot.QuestClasses then return true end
    return Loot.HasClass(Loot.QuestClasses(q), cid)
end

local function QuestSection(t, id)
    if not Opt("lootTipQuests") then return end
    local shown = 0
    for _, row in ipairs(ItemSources(id)) do
        local qid = type(row) == "table" and row.kind == "quest" and (Num(row.quest) and row.quest or (Num(row.id) and row.id)) or nil
        if type(row) == "table" and row.kind == "quest" and shown < MAX_SOURCES and QuestForMe(row, qid) then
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
            -- One computation for this item (Gains section): never in combat, nothing equipped.
            { label = "Simulate this item", pick = function()
                -- Your gear (Best in Slot) shows the item compared with what you wear, and its result.
                if Loot.SimulateItem(itemId) and ns.LootBis and ns.LootBis.Compare then ns.LootBis.Compare(itemId) end
            end,
                disabled = combat or not ns.Sim or not (Loot.GainSlots and Loot.GainSlots(itemId)),
                why = combat and "not in combat" or (not ns.Sim and "the simulator needs a game restart (new files)" or "not gear"),
                tooltip = { "Simulate this item", "Works out this item's gain for you in the background (paused in combat). "
                    .. "Nothing is equipped." } },
        },
    }
end

---------------------------------------------------------------------------
-- Tabs on the page's bar (lootTabs): at least one stays on
---------------------------------------------------------------------------
Loot.TABS = { "foryou", "journal", "world", "bis", "wishlist" }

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

-- Home's Loot line. Once the gain lists are built: the status first, "best: <place> · 1 upgrade
-- · 3 partly unknown · 1 unknown · wishlist 6" (zero counts after the first left out, the
-- wishlist only when it has items), after an orange "new" while the page is new; while the
-- list is built again, "upgrades …" in place of the counts. Before: the page's
-- description lead-in, the best place by level, the wishlist (when it has items) and
-- "upgrades ?".
-- What the line reads of the wishlist (its size, the wished drops seen, whether you met the
-- page) is kept until the wishes, the drops seen or the character key change: the counts change
-- far more often (each gain list built), and the wishlist reads are the dear part.
local homeBase = {}
local function HomeBase()
    local Dt = ns.Data
    local lv, sv = Dt and Dt.Version("loot") or 0, Dt and Dt.Version("lootSeen") or 0
    local who = ns.Store and ns.Store.CharKey() or false
    local b = homeBase
    if not Dt or b.lv ~= lv or b.sv ~= sv or b.who ~= who then
        local wishes = Loot.Wishes()
        b.n, b.seen, b.met = #wishes, Loot.WishesSeen(), MetPage(wishes)
        b.lv, b.sv, b.who = lv, sv, who
    end
    return b
end
function Loot.HomeStatus()
    local base = HomeBase()
    local nWishes, seen, met = base.n, base.seen, base.met
    local parts = {}
    local UI = ns.LootUI
    local ups, partly, unknownGain, building = nil, nil, nil, nil
    if UI and UI.UpgradeCount then ups, partly, unknownGain, building = UI.UpgradeCount() end
    if type(ups) == "number" or building then
        if not met then parts[#parts + 1] = Style.TagText("new", "accent") end
        local best = UI.BestPlace and UI.BestPlace()
        if type(best) == "string" then parts[#parts + 1] = "best: " .. best end
        -- While the list is worked out again (a gear change, a new run): no counts of the old one.
        parts[#parts + 1] = building and ("upgrades " .. Style.ToneHex("t3") .. "\226\128\166|r") or UI.GainCountText(ups, partly, unknownGain)
        if nWishes > 0 then parts[#parts + 1] = "wishlist " .. nWishes end
        if seen > 0 then parts[#parts + 1] = Style.TagText(seen .. (seen == 1 and " wishlist drop" or " wishlist drops") .. " seen", "accent") end
        return { text = table.concat(parts, "  ·  "), parts = parts, tab = nWishes > 0 and "wishlist" or "foryou" }
    end
    if not met then
        parts[#parts + 1] = Style.TagText("new", "accent") .. " where gear drops for your level, a wishlist that tells you when it drops"
    end
    local best = UI and UI.BestPlace and UI.BestPlace()
    if type(best) == "string" then parts[#parts + 1] = "best: " .. best end
    if nWishes > 0 then parts[#parts + 1] = nWishes .. " on your wishlist" end
    if seen > 0 then parts[#parts + 1] = Style.TagText(seen .. (seen == 1 and " wishlist drop" or " wishlist drops") .. " seen", "accent") end
    parts[#parts + 1] = "upgrades " .. ns.UnknownText("?")
    return { text = table.concat(parts, "  ·  "), parts = parts, tab = nWishes > 0 and "wishlist" or "foryou" }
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
        { id = "loot.set.tipGain", key = "lootTipGain", label = "Show the gain in item tooltips", home = "settings/loot", type = "preference" },
        { id = "loot.set.rollAdvice", key = "lootRollAdvice", label = "Upgrade note beside loot rolls", home = "settings/loot", type = "preference", quick = "Roll note beside the game's roll frames (x)" },
        { id = "loot.set.simSpeed", key = "lootSimSpeed", label = "Simulator speed", home = "settings/loot", type = "preference" },
        { id = "loot.set.simAuto", key = "lootSimAuto", label = "Re-run my gains when my gear changes (out of combat)", home = "settings/loot", type = "preference" },
        { id = "loot.set.rateBy", key = "lootRateBy", label = "Rate items by", home = "settings/loot", type = "preference" },
        { id = "loot.set.tipSource", key = "lootTipSource", label = "Show where an item drops in its tooltip", home = "settings/loot", type = "preference" },
        { id = "loot.set.tipQuests", key = "lootTipQuests", label = "Show quests that reward an item in its tooltip", home = "settings/loot", type = "preference" },
        { id = "loot.set.tipWish", key = "lootTipWish", label = "Mark wishlist items in tooltips", home = "settings/loot", type = "preference" },
        { id = "loot.set.wishAlert", key = "lootWishAlert", label = "Alert when a wishlist item drops", home = "settings/loot", type = "preference", notify = true,
            quick = "Wishlist toolbar (quick switch)" },
        { id = "loot.set.recordDrops", key = "lootRecordDrops", label = "Record drops I see", home = "settings/loot", type = "preference" },
        { id = "loot.set.autoOpen", key = "lootAutoOpen", label = "Open the Journal on the instance I am in", home = "settings/loot", type = "preference" },
        { id = "loot.set.tabs.foryou", key = "lootTabs.foryou", label = "Tabs to show: For you", home = "settings/loot", type = "preference" },
        { id = "loot.set.tabs.journal", key = "lootTabs.journal", label = "Tabs to show: Journal", home = "settings/loot", type = "preference" },
        { id = "loot.set.tabs.world", key = "lootTabs.world", label = "Tabs to show: Open world", home = "settings/loot", type = "preference" },
        { id = "loot.set.tabs.bis", key = "lootTabs.bis", label = "Tabs to show: Best in Slot", home = "settings/loot", type = "preference" },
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

-- Where an item comes from, as the item tooltip's pairs ("Drops from" ...), whatever the
-- tooltip switch says (the roll note's hover).
function Loot.SourceLines(t, id) return SourceSection(t, id, true) end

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
    if Opt("lootTipGain") ~= false then rec:Pair("Gain for you", Loot.GainFigure(Loot.Gain(PREVIEW_DROP))) end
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

local TAB_LABELS = { foryou = "For you", journal = "Journal", world = "Open world", bis = "Best in Slot", wishlist = "Wishlist" }

if ns.Options and ns.Options.AddSection then
    local W = ns.Options.Widgets
    ns.Options.AddSection("loot", {
        status = function()
            local kills = SeenSummary()
            return #Loot.Wishes() .. " on your wishlist  ·  " .. kills .. " creatures looted on record"
        end,
        groups = {
            { label = "Item tooltips", build = function(p, y)
                y = W.Checkbox(p, y, "lootTipGain", "Show the gain in item tooltips",
                    "Your gain from the item, as % of your simulated DPS (" .. Style.Approx() .. " = estimated from your stat weights until it is "
                    .. "simulated; ? when nothing can tell).")
                y = W.Checkbox(p, y, "lootTipSource", "Show where an item drops in its tooltip",
                    "Who drops it and how often (Classic chances; ? where nobody knows), and how often you saw it.")
                y = W.Checkbox(p, y, "lootTipQuests", "Show quests that reward an item in its tooltip",
                    "The quest's name from the game when it knows it, and whether you did it.")
                y = W.Checkbox(p, y, "lootTipWish", "Mark wishlist items in tooltips")
                -- A little space between the preview's lines (they touched at the small font's own spacing).
                local yEnd, fs = W.LiveText(p, y, 110, Loot.TooltipPreview)
                if fs and fs.SetSpacing then fs:SetSpacing(2) end
                return yEnd
            end },
            { label = "Alerts", build = function(p, y)
                y = W.Checkbox(p, y, "lootWishAlert", "Alert when a wishlist item drops",
                    "A line in the middle of the screen in its own colour and sound, and one in chat, when a wishlist item is in "
                    .. "your loot window or up for a roll. Any enemy alert replaces it. Nothing is looted or rolled for you.")
                return (W.Checkbox(p, y, "lootRollAdvice", "Upgrade note beside loot rolls",
                    "A small note over the game's roll window: \"upgrade +2.4%\", \"not for you\" (only when the game says you "
                    .. "cannot use it) or ?. Read-only: it never rolls or picks. Its x turns it off."))
            end },
            { label = "Simulator", build = function(p, y)
                y = W.Cycle(p, y, "lootSimSpeed", "Simulator speed", { { value = "smooth", label = "Smooth (2 ms a frame)" },
                    { value = "fast", label = "Fast (3 ms a frame)" }, { value = "turbo", label = "Turbo (3.5 ms a frame)" } },
                    "How much of each frame a simulation may use. Every setting stays inside the frame budget; turbo finishes sooner. "
                    .. "It always pauses in combat.")
                y = W.Checkbox(p, y, "lootSimAuto", "Re-run my gains when my gear changes (out of combat)",
                    "After the login warm-up and after you change gear (never in combat), your gains are worked out again in the background "
                    .. "when your gear has none yet. "
                    .. "Computation only, no chat line: the new numbers simply appear.")
                y = W.Cycle(p, y, "lootRateBy", "Rate items by", { { value = "simulator", label = "Simulator" },
                    { value = "weights", label = "Stat weights" } },
                    "Simulator: each item's own simulated gain, an estimate (" .. Style.Approx() .. ") until it is simulated. Stat weights: every "
                    .. "number from your sim-derived stat weights (and your own, if you set them). Changes every gain: the page, "
                    .. "tooltips, the roll note and the Auction House column.")
                return (W.LiveText(p, y, 36, function()
                    local st = Loot.SimStatus and Loot.SimStatus()
                    return HEX.muted .. tostring(st and st.text or "") .. "|r"
                end))
            end },
            { label = "Goals", build = function(p, y)
                -- What each measured goal counts, and Leveling's assumptions with their sources
                -- (the tooltip names one and points here, Design LV-1).
                local G = ns.LootGoals
                if not G then return y end
                local HINT = "GameFontDisableSmall"
                for _, h in ipairs(G.GOAL_HELP) do
                    y = W.Paragraph(p, y, HEX.gold .. h[1] .. "|r: " .. h[2], HINT) + 6
                end
                -- The list sits under Leveling's line, a bullet each, closer together.
                for _, line in ipairs(G.LEVEL_HELP) do
                    y = W.Paragraph(p, y, "\226\128\162 " .. line, HINT) + 8
                end
                return (W.Paragraph(p, y - 6, G.MANA_HELP, HINT))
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
                local defs = {}
                for _, key in ipairs(Loot.TABS) do
                    defs[#defs + 1] = { key = "lootTabs." .. key, label = TAB_LABELS[key],
                        get = function() return Loot.TabShown(key) end,
                        set = function(on) return Loot.SetTabShown(key, on) end,
                        onChange = function() if ns.Options.Refresh then ns.Options.Refresh() end end }
                end
                y = W.ChipRow(p, y, "Tabs to show",
                    "Hiding a tab takes it off the bar only: a command or a link still opens it. At least one stays on.", defs)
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
    ns.Print("use " .. ns.Cmd.Text("loot", "[foryou|journal|world|bis|wishlist|<instance>]") .. ", "
        .. ns.Cmd.Text("loot", "find <text>") .. ", " .. ns.Cmd.Text("loot", "item <item>") .. ", "
        .. ns.Cmd.Text("loot", "wish add|remove <item>") .. ", " .. ns.Cmd.Text("loot", "sim [gear|bis|stop]") .. ", "
        .. ns.Cmd.Text("loot", "goal [auto|damage|survival|leveling]") .. ", " .. ns.Cmd.Text("loot", "goal2 [none|damage|survival|leveling]") .. ", "
        .. ns.Cmd.Text("loot", "playedas [auto|<spec> [<rotation number>]]") .. " or "
        .. ns.Cmd.Text("loot", "export") .. ".")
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
    -- The goal every gain is rated for (LootGoals.lua, a new file: guarded).
    if w == "goal" or w == "goal2" then
        local G = ns.LootGoals
        if not G then ns.Print("Loot goals open after a game restart (its file is new).") return true end
        local word = (more or ""):lower():gsub("[%s%(%)]", "")
        if word == "" then
            local main, auto = G.Main()
            local second = G.Second()
            ns.Print("Loot rates gear for " .. G.Label(main) .. (auto and " (automatic)" or "")
                .. (second and (", with " .. G.Label(second) .. " shown beside it") or "") .. ".")
            return true
        end
        local key = G.WORDS[word]
        if not key or (key == "none" and w == "goal") then Usage() return true end
        local ok, why = (w == "goal" and G.Set or G.Set2)(key)
        if not ok then
            ns.Print(G.Label(key) .. " cannot be picked yet: " .. tostring(why) .. ".")
        elseif w == "goal" then
            local main, auto = G.Main()
            ns.Print("Loot now rates gear for " .. G.Label(main) .. (auto and " (automatic)" or "") .. ".")
        else
            local second = G.Second()
            ns.Print(second and ("Loot now shows " .. G.Label(second) .. " beside your goal.") or "Loot now shows no second goal.")
        end
        return true
    end
    -- Played as: the spec and rotation the Damage figure is played with (LootGoals.lua).
    if w == "playedas" then
        local G = ns.LootGoals
        if not G then ns.Print("Loot goals open after a game restart (its file is new).") return true end
        local specWord, num = (more or ""):lower():match("^(%S*)%s*(%d*)")
        local specs = G.PlayedSpecs()
        if specWord == "" then
            local names = {}
            for _, sp in ipairs(specs) do names[#names + 1] = sp.key .. " (" .. #sp.variants .. ")" end
            ns.Print("Damage is played as " .. G.PlayedLabel() .. ". Specs and their rotations: "
                .. (#names > 0 and table.concat(names, ", ") or "none known") .. ".")
            return true
        end
        if specWord == "auto" then
            G.SetPlayedAs(nil, nil)
            ns.Print("Damage is played as Auto: your talents' spec and its best rotation.")
            return true
        end
        local pick
        for _, sp in ipairs(specs) do if sp.key == specWord or sp.label:lower() == specWord then pick = sp end end
        if not pick then Usage() return true end
        local n = tonumber(num)
        local v = n and pick.variants[n]
        if n and not v then ns.Print(pick.label .. " has " .. #pick.variants .. " rotations.") return true end
        local ok, why = G.SetPlayedAs(pick.key, v and v.key or nil)
        if not ok then ns.Print("cannot pin that: " .. tostring(why) .. ".") return true end
        ns.Print("Damage is played as " .. pick.label .. (v and (": " .. v.label) or ", its best rotation") .. ".")
        return true
    end
    -- Best in Slot words (bis, sim, export): LootBis.lua, a new file (guarded).
    if w == "bis" or w == "sim" or w == "export" then
        local B = ns.LootBis
        if B and B.Slash and B.Slash(w, more) then return true end
        ns.Print("Best in Slot opens after a game restart (its file is new).")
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

---------------------------------------------------------------------------
-- Gains (Release B): the one number behind every "better for you"
---------------------------------------------------------------------------
-- An item's gain is its simulated DPS change in its slot, as % of your
-- simulated DPS, with its error (Sim.Gain: saved per fingerprint of what you
-- wear). Until the item's own simulation lands it is estimated from your
-- sim-derived stat weights and shown "≈"; it is `?` when nothing can tell (no
-- model for your spec, a secret stat, an item not loaded, no weights yet, a
-- weapon nobody simulated), never 0. Rings, trinkets and one-hand weapons
-- count against the weaker of the pair: the slot whose swap gains most, the
-- same rule for the page, the tooltip line, the roll note and the AH column.
-- lootRateBy "weights" makes every number the weights' estimate (a weapon,
-- which weights cannot rate, keeps its simulation).
--
-- Reading gains never computes one. Computing is the gains runner's (below):
-- Sim's paced background job, never started in combat, paused in combat;
-- lootSimAuto starts it after the login warm-up (LOGIN_QUIET) and after a gear
-- change, when the gear has no current results.
--
-- Sim.lua loads after this file (TOC): ns.Sim is looked up at each call.
do
local S = ns.Secret
local Data = ns.Data
local Style = ns.Style
local HEX = Style.HEX
local abs, floor = math.abs, math.floor

local function Opt(key)
    local d = ns.DB and ns.DB()
    if type(d) ~= "table" then return nil end
    return d[key]
end
local function Num(x) return type(x) == "number" and x == x end
local function InCombat()
    if InCombatLockdown and InCombatLockdown() then return true end
    return ns.InCombat and ns.InCombat() or false
end
local function Changed(source) if ns.Data then ns.Data.Changed(source) end end
local function ItemId(v)
    if Num(v) then return v > 0 and floor(v) or nil end
    if type(v) == "string" then return tonumber(v:match("item:(%d+)")) or tonumber(v:match("^%s*(%d+)%s*$")) end
    return nil
end

-- Gear slot numbers an item goes in. Two for a pair: the gain is against the weaker one.
local SLOTS_OF = {
    INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 },
    INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 },
    INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 },
    INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
    INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 }, INVTYPE_HOLDABLE = { 17 },
    INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
}
Loot.SLOTS_OF = SLOTS_OF
local HAND = { [16] = true, [17] = true, [18] = true }

-- The slots of an item (game first: its equip location), or nil when it is no gear.
function Loot.GainSlots(itemId)
    local id = ItemId(itemId)
    if not id then return nil end
    local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local known, _, _, loc = S.CallMulti(4, instant, id)
    -- The drop data's slot only when the game did not answer: an answer with no slot (not
    -- equippable) stands, without a search of the drop data for every bag or AH item.
    if known == nil and type(Loot.Item) == "function" then
        local ok, it = pcall(Loot.Item, id)
        loc = ok and type(it) == "table" and it.slot or nil
    end
    return SLOTS_OF[loc or ""]
end

-- As GainSlots, and whether the answer can be kept: the game named the item (an item's slots never
-- change). For a list that asks of thousands of items again and again (the Prices tab's gains).
function Loot.GainSlotsKept(itemId)
    local slots = Loot.GainSlots(itemId)
    if slots then return slots, true end
    local id = ItemId(itemId)
    if not id then return nil, false end
    -- Not gear: kept only when the game named the item (an item it does not know yet is asked again).
    local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if type(instant) ~= "function" then return nil, false end
    local ok, known = pcall(instant, id)
    return nil, ok and known ~= nil and not S.IsSecret(known) or false
end

-- "simulator" (default) or "weights".
local RATE = { simulator = true, weights = true }
function Loot.RateBy()
    local v = Opt("lootRateBy")
    return RATE[v] and v or "simulator"
end

-- How items are rated, said once on Home (a note, never a popup at login);
-- dismissed per character (page option rateNoteSeen).
function Loot.RateNoteDue()
    return ns.Sim ~= nil and not Loot.PageOption("rateNoteSeen")
end
function Loot.DismissRateNote() Loot.PageOption("rateNoteSeen", true) end
if ns.Nav and ns.Nav.AddHomeNote then
    ns.Nav.AddHomeNote({
        key = "lootRateBy",
        shown = function() return Loot.RateNoteDue() end,
        headline = "Loot rates items for you",
        sub = "By the simulator (your own DPS) or by your stat weights; choose in Settings › Loot › Simulator › Rate items by.",
        buttons = {
            { label = "Open settings", width = 110, onClick = function()
                Loot.DismissRateNote()
                if ns.Options and ns.Options.OpenSection then ns.Options.OpenSection("loot", "Rate items by") end
            end },
            { label = "Got it", width = 80, onClick = Loot.DismissRateNote },
        },
    })
end

-- The run options every gain reads and every gains run uses (the buff preset
-- Best in Slot keeps in the page options; none by default: same fingerprint).
-- The buff preset and the "Played as" pin (LootGoals.PlayedAs: spec, rotation), or nil with
-- neither. One table, kept while its three parts stay the same (every gain read asks for it).
local simOpts, simOptsGen, simOptsAt
function Loot.SimOpts()
    -- Asked again in the same frame with no data changed (LootGoals.Gen): the same answer.
    local G0 = ns.LootGoals
    local gen = G0 and G0.Gen and G0.Gen()
    if gen and gen == simOptsGen then return simOptsAt end
    local o = Loot.PageOption and Loot.PageOption("simBuffs")
    local mods = (type(o) == "table" and type(o.preset) == "string" and o.preset ~= "none") and o or nil
    local G = ns.LootGoals
    local spec, variant
    if G and G.PlayedAs then spec, variant = G.PlayedAs() end
    if not (mods or spec) then simOptsGen, simOptsAt = gen, nil return nil end
    if not (simOpts and simOpts.mods == mods and simOpts.spec == spec and simOpts.variant == variant) then
        simOpts = { mods = mods, spec = spec, variant = variant }
    end
    simOptsGen, simOptsAt = gen, simOpts
    return simOpts
end

-- The player's own stat weights (Stat priority): { stat = DPS per point }.
local function Overrides()
    local o = Loot.PageOption and Loot.PageOption("weights")
    return type(o) == "table" and o or nil
end

-- The overrides as a key part ("" without any): a page option alone (a
-- switch, a hint) does not make every gain be worked out again.
local function WeightsKey()
    local o = Overrides()
    if not o then return "" end
    local parts = {}
    for k, v in pairs(o) do if Num(v) then parts[#parts + 1] = k .. "=" .. v end end
    table.sort(parts)
    return table.concat(parts, ",")
end

-- Why a gain is `?`, in words.
Loot.GAIN_WHY = {
    nosim = "the simulator needs a game restart (new files)",
    combat = "in combat: shown when it ends",
    secret = "the game hides one of your stats or this item's",
    model = "no simulator model for your class",
    spec = "which spec? Your talents do not say",
    unreadable = "the game did not answer for your character",
    form = "change back to your normal form to simulate",
    loading = "the item is not loaded yet",
    slot = "not gear",
    run = "not simulated yet: Run my gains",
    weapon = "a weapon's damage is not known yet",
    nomh = "no main-hand weapon",           -- the simulator's refusal (Sim.MissingWeapon)
    needsSim = "a weapon needs its own simulation: Simulate this item",
    suffix = "its stats come with a random bonus (\"of the Bear\"): not known here",
    worn = "your worn item could not be read",
    twoHand = "you hold a two-hander: it would give that up",
    unique = "you already wear one, and you can wear only one",
    uniqueUnknown = "may be unique: you already wear one",
    old = "measured by an older version",
    survivalInput = "the game did not give your armor, defense, dodge, parry or block",
    levelingInput = "the game did not give your Spirit, armor, defense, dodge or parry",
}

-- What a gain is computed from for what you wear now: the lootGain memo,
-- kept per fingerprint, model version, Rate by and saved results; items are
-- filled in as they are asked for.
-- The gain state in use (the memo keeps one): an item's data arriving clears what it read of that
-- item. Set outside the memo's build function: an upvalue there grows the closure made on every
-- call (about 24 KB over For you's job).
local curState
-- Moved when a worn item, or one a gain was read for, gets its data (Loot.ItemDataArrived): every
-- memo of gains is then read again (never a gain against a partial read that has since completed).
local itemGen = 0
-- goalFor: another goal's state (the second goal shown beside the main one, D-2024), kept in its
-- own memo ("lootGain2") so the two never push each other out.
-- The key's goal piece: "" for Damage (its key is built exactly as before), else "|<goal>", kept.
-- Part of the one concatenation: a second one made a new string on every read.
local GOAL_PIECE = { damage = "" }
function Loot.GoalPiece(goal)
    local p = GOAL_PIECE[goal]
    if not p then p = "|" .. tostring(goal) GOAL_PIECE[goal] = p end
    return p
end

-- inner: the Damage gains Leveling reads (their own memo, "lootGainLv": never the second goal's).
local function GainState(goalFor, inner)
    local Sim = ns.Sim
    if not Sim then return nil, "nosim" end
    local fp, mv = Sim.Fingerprint(Loot.SimOpts())
    local rate = Loot.RateBy()
    -- The main goal (LootGoals): Damage keeps the key it always had.
    local goal = goalFor or (ns.LootGoals and fp and ns.LootGoals.Main(fp)) or "damage"
    local key = tostring(fp) .. "|" .. tostring(mv) .. "|" .. rate .. "|" .. Data.Key({ "lootSim" }) .. "|" .. WeightsKey()
        .. (itemGen > 0 and ("|g" .. itemGen) or "") .. Loot.GoalPiece(goal)
    local state = Data.Memo(inner and "lootGainLv" or goalFor and "lootGain2" or "lootGain", key, function()
        local st = { fp = fp, mv = mv, rate = rate, items = {}, worn = {}, wornWhy = {}, wornWeapon = {}, simmed = {},
            wornId = {}, wornIds = {} }
        if not fp then
            st.why = type(mv) == "string" and mv or "unreadable"
            return st
        end
        local run = Sim.LastRun(fp, mv)
        st.dps = run and Num(run.dps) and run.dps > 0 and run.dps or nil
        -- A tank or healer spec: the model simulates its damage only (labelled on every gain line).
        st.damageOnly = Sim.DamageOnly and Sim.DamageOnly(Loot.SimOpts()) or nil
        -- The setup's words (a guessed spec, an unread ranged crit, an estimate): a weights
        -- estimate ("≈") carries them as a simulation's gain does.
        st.wFlags = Sim.PrintFlags and Sim.PrintFlags(Loot.SimOpts()) or nil
        local w = Sim.Weights(fp, mv)
        -- st.weights: DPS per point (the up side); st.wfull: both sides with their errors (the
        -- estimate, Sim.EstimateDelta); the rules the weights read and their range ends.
        if w then
            -- wfull: the saved weights' own table (no copy unless your own weights change it).
            st.weights, st.wfull, st.wOld, st.wPreset, st.wAt = {}, w.stats, w.old, w.preset, w.at
            for stat, v in pairs(w.stats) do
                if Num(v.w) then st.weights[stat] = v.w end
            end
            st.wRules, st.wRanges = w.rules, w.ranges
        end
        st.procCtx = run and run.procCtx or nil
        local over = Overrides()
        if over then
            local copied
            for stat, v in pairs(over) do
                if Num(v) then
                    st.weights = st.weights or {}
                    if not copied then
                        local full = {}
                        for k, x in pairs(st.wfull or {}) do full[k] = x end
                        st.wfull, copied = full, true
                    end
                    st.weights[stat], st.overridden = v, true
                    st.wfull[stat] = { w = v, wd = v, err = 0, errd = 0 }
                end
            end
        end
        -- Which items this fingerprint has a simulation for (one pass over the saved string).
        local rough, off = Loot.ModelRough()
        if rough then st.rough = string.format("rough model: your measured DPS differs by %.0f%%", off or 0) end
        local c = Sim.CharStore and Sim.CharStore(false)
        local rec = c and c.gains and c.gains[fp]
        if type(rec) == "string" then
            for id, slot in rec:gmatch("(%d+):(%d+):") do st.simmed[id .. ":" .. slot] = true end
        end
        return st
    end)
    -- The goal is set here, not inside the builder: one more upvalue there made every read 48 bytes dearer.
    if state.goal ~= goal then state.goal = goal end
    if not (goalFor or inner) then curState = state end
    return state
end
Loot.GainState = GainState

-- The key every memo of gains is kept by (lootBest, lootUpgrades): it moves
-- when your gear, the model, Rate by, a saved result or your weights do.
function Loot.GainKey()
    local Sim = ns.Sim
    if not Sim then return "nosim" end
    local fp, mv = Sim.Fingerprint(Loot.SimOpts())
    local goal = ns.LootGoals and fp and ns.LootGoals.Main(fp) or "damage"
    local key = tostring(fp) .. "|" .. tostring(mv) .. "|" .. Loot.RateBy() .. "|" .. Data.Key({ "lootSim" }) .. "|" .. WeightsKey()
        .. (itemGen > 0 and ("|g" .. itemGen) or "") .. Loot.GoalPiece(goal)
    return key
end

-- The stats of what you wear in a slot ({} when empty), or nil + why.
-- An item's data arrived (Sim.ItemDataArrived): the worn memos holding it are read again.
function Loot.ItemDataArrived(id)
    if partialItems[id] then
        partialItems[id] = nil
        Data.Changed("lootItems")
    end
    local st = curState
    if not st then return end
    -- An item you wear (read by Worn), or one a gain was read for: those gains are read again. A
    -- few lookups, nothing made (the event fires for every item the game loads).
    local hit = false
    do
        -- A gain read by the item's id while its stats were not known (an item read through its link, a
        -- random bonus, is not tracked; a complete one has nothing to gain).
        local h = st.items[id]
        local k = h and type(h.g) == "table" and h.g.effectKind
        if h and (k == "stats" or k == "classic" or k == "unreleased" or k == "partial" or (h.g == nil and h.why == "weapon")) then hit = true end
        for slot, wid in pairs(st.wornId) do
            -- Only a worn read that was not complete (never kept), and only once it reads complete now: a
            -- kept one has nothing to gain, one still partial would only be read again as it was.
            if wid == id and st.worn[slot] == nil and not hit then
                local now = ns.Sim and ns.Sim.ItemStats(id)
                if not (type(now) == "table" and now.partial) then hit = true end
            end
        end
    end
    if not hit then return end
    itemGen = itemGen + 1
    wipe(st.items)
end

-- Items whose reason changed (Sim: "may not be in the game yet" once their time is up): one change of
-- the gains if any of them had a gain read with the old reason.
function Loot.ItemsReasonChanged(ids)
    local st = curState
    if not st then return end
    for _, id in ipairs(ids) do
        local h = st.items[id]
        local k = h and type(h.g) == "table" and h.g.effectKind
        if k == "classic" then
            itemGen = itemGen + 1
            wipe(st.items)
            return
        end
    end
end

local function Worn(st, slot)
    local have = st.worn[slot]
    if have ~= nil then return have or nil, st.wornWhy[slot] end
    local link, hidden, failed = nil, false, false
    if GetInventoryItemLink then
        local ok, raw = pcall(GetInventoryItemLink, "player", slot)
        if not ok then failed = true
        elseif type(raw) ~= "nil" and not S.IsReadable(raw) then hidden = true
        else link = raw end
    end
    local stats, why, wid
    if failed then
        why = "unreadable"
    elseif hidden then
        why = "secret"
    elseif type(link) == "string" then
        local id = tonumber(link:match("item:(%d+)"))
        wid, st.wornId[slot] = id, id
        stats, why = ns.Sim.ItemStats(id, link)
        st.wornWeapon[slot] = ns.Sim.WeaponKind(link) ~= nil or nil
    else
        stats = {}
    end
    -- A worn item still loading, or not complete, is read again next time: a partial read
    -- (Sim.ItemStats' partial), or an item whose Forever stats are not known until it loads (no
    -- second read of a loaded one: its partial says it).
    local incomplete = type(stats) == "table" and stats.partial
    if not incomplete and wid and why ~= "game" and ns.Sim.EffectWhy then incomplete = ns.Sim.EffectWhy(wid) == "stats" end
    if why ~= "loading" and not incomplete then
        st.worn[slot] = stats or false
        st.wornWhy[slot] = why
    end
    return stats, why
end

-- A worn item that could not be read (a read that failed, came back secret, or stats the
-- game hides): "worn"; any other reason (still loading, a random bonus not counted) as it is.
local function WornWhy(why)
    if why == nil or why == "unreadable" or why == "secret" then return "worn" end
    return why
end

-- An item's modelled proc in the estimate (Sim.ProcEstimate): its share in % of your DPS and
-- that share's error, or nil + "unknown" (modelled, the estimate cannot tell) / "none".
local function ProcPart(st, id)
    local Sim = ns.Sim
    if not (id and Sim.ProcEstimate) then return nil, "none" end
    -- Only items the proc table holds (Sim.ProcItems: read once).
    local ids = Sim.ProcItems and Sim.ProcItems()
    if ids and not ids[id] then return nil, "none" end
    -- Once per item for these gains (the worn items' are asked for every candidate).
    local memo = st.procParts
    if not memo then memo = {} st.procParts = memo end
    local hit = memo[id]
    if hit == false then return nil, "none" end
    if hit then return hit[1], hit[2] end
    local v, kind = Sim.ProcEstimate(id, st.procCtx, st.wfull)
    if kind == "none" then
        memo[id] = false
        return nil, "none"
    end
    local a, b
    if kind ~= "counted" then a, b = nil, kind
    else a, b = v / st.dps * 100, abs(v) * (Sim.PROC_ESTIMATE_ERROR or 0) / st.dps * 100 end
    memo[id] = { a, b }
    return a, b
end

-- The weights' estimate for one slot: pct, nil, its error and what of the procs it could not
-- count ("new", "worn", "both"); or nil + why. Each stat on the side it moves, hit and crit as
-- the simulator applies them (Sim.EstimateDelta); a modelled proc of the new item is added and
-- the worn item's taken away (ProcPart).
local function Estimate(st, id, slot, new)
    if not st.weights or not st.dps then return nil, "run" end
    if HAND[slot] and (new.weapon or new.weaponUnknown or ns.Sim.WeaponKind(id) ~= nil) then return nil, "needsSim" end
    local old, why = Worn(st, slot)
    if not old then return nil, WornWhy(why) end
    if HAND[slot] and st.wornWeapon[slot] then return nil, "needsSim" end
    local pct, err = ns.Sim.EstimateDelta(new, old, st.wfull, st.dps)
    if not pct then return nil, "run" end
    local missed
    local procs = 0     -- the procs' share (the flips at a rule's ends keep it)
    local p, pe = ProcPart(st, id)
    -- A proc the simulator runs but the estimate cannot value (no PROC_ESTIMATE for its kind): the
    -- gain needs its own simulation, never a firm or marked "≈" (sim-items' rule).
    if p then pct, err, procs = pct + p, math.sqrt(err * err + pe * pe), procs + p elseif pe == "unknown" then return nil, "needsSim" end
    local wid = st.wornId and st.wornId[slot]
    if wid then
        p, pe = ProcPart(st, wid)
        if p then pct, err, procs = pct - p, math.sqrt(err * err + pe * pe), procs - p
        elseif pe == "unknown" then return nil, "needsSim" end
    end
    return pct, nil, err, missed, procs
end

-- The estimate's sign at the ends of the ranged rules its weights read (Sim.Rules.AtEnds; the
-- weights at each end were measured by the run: st.wRanges). The names whose ends flip it, or nil.
-- Opposite signs at a rule's ends, one beyond 2 errors (the procs' share added to both): `out`
-- (created on the first) gets the rule's name.
local function Flipped(out, name, lo, hi, procs, err)
    lo, hi = lo + procs, hi + procs
    if lo * hi < 0 and math.max(abs(lo), abs(hi)) > 2 * (err or 0) then
        out = out or {}
        out[#out + 1] = name
    end
    return out
end

local SPELL_CRIT_RATING = "stats.spellCritRatingPerPct"
local function EstimateFlips(st, new, old, err, procs)
    local R = ns.Sim and ns.Sim.Rules
    if not (R and R.AtEnds and old) then return nil end
    -- An item's spell crit rating at both ends of its conversion (no weights move: the item's stat does).
    local spellCrit = (new.scrit or old.scrit or new.spellCritRating or old.spellCritRating) and R.Ranged(SPELL_CRIT_RATING)
    if not (spellCrit or st.wRanges) then return nil end
    procs = procs or 0
    local out
    if spellCrit then
        local _, lo, hi = R.Range(SPELL_CRIT_RATING)
        out = Flipped(out, SPELL_CRIT_RATING, ns.Sim.EstimateDelta(new, old, st.wfull, st.dps, nil, lo),
            ns.Sim.EstimateDelta(new, old, st.wfull, st.dps, nil, hi), procs, err)
    end
    for name, ends in pairs(st.wRanges or {}) do
        local function At(side)
            local shift = {}
            for stat, r in pairs(ends) do
                local wt = st.wfull[stat]
                if wt and wt.w then shift[stat] = (side == "low" and r.low or r.high) - wt.w end
            end
            return (ns.Sim.EstimateDelta(new, old, st.wfull, st.dps, shift))
        end
        local e
        if name == ns.Sim.TARGET or name:sub(1, 7) == "talent." then
            -- The target level, a talent (its value lives in the setup, not a pin): the two ends directly.
            e = { low = At("low"), high = At("high") }
        else
            -- Pinned while each end is worked out (the estimate reads rules); AtEnds plays low, then high.
            local calls = 0
            e = R.AtEnds(name, function()
                calls = calls + 1
                return At(calls == 1 and "low" or "high")
            end)
        end
        -- Opposite signs, one end beyond 2 errors (the ends come from measured weights: no noise of their own here).
        out = Flipped(out, name, e.low, e.high, procs, err)
    end
    return out
end
Loot.EstimateFlips = EstimateFlips

-- The game's word on an item's effect (Sim.ItemEffect, guarded): "none", "counted",
-- "uncounted", "unknown", "pending"; second: true when the generated row answered (the
-- client lacks the item: the gain is worked out again once it has it).
local function ItemEffect(id, row)
    local Sim = ns.Sim
    if not (Sim and Sim.ItemEffect) then return "none" end
    local ok, e, _, fromRow, kind = pcall(Sim.ItemEffect, id, row)
    if not ok then return "unknown" end
    return e or "none", fromRow, kind
end

-- Is that effect left out of this gain? An uncounted or unreadable one always; one the
-- simulator counts when the figure is a stat-weights estimate (stats only).
-- An estimate counts a modelled proc's share where the simulator can say it (Sim.ProcEstimate:
-- ProcPart); one it could not say is marked by Compute (procMissed).
local function Uncounted(e, g)
    return e == "uncounted" or e == "unknown" or (e == "counted" and g.est == true and not (ns.Sim and ns.Sim.ProcEstimate))
end

-- Set by Compute: the gain it just worked out read an effect before the client had the item
-- (kept in the gain state's own set, so a gain table carries no extra field).
local recheck = false

-- The item id you wear in `slot` (false: none or unreadable), read once per gain state.
local function WornId(st, slot)
    local have = st.wornIds[slot]
    if have ~= nil then return have end
    local wl = GetInventoryItemLink and S.Call(GetInventoryItemLink, "player", slot)
    local id = type(wl) == "string" and tonumber(wl:match("item:(%d+)")) or false
    st.wornIds[slot] = id
    return id
end

-- Can only one of item `id` be worn? true / false from the game's tooltip data ("Unique",
-- "Unique-Equipped"), nil when it cannot say (no tooltip data, a secret line).
local function Unique(id)
    local TI = C_TooltipInfo
    if not (TI and TI.GetItemByID) then return nil end
    local data, hidden = S.Call(TI.GetItemByID, id)
    if hidden or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
    local U1, U2 = rawget(_G, "ITEM_UNIQUE") or "Unique", rawget(_G, "ITEM_UNIQUE_EQUIPPABLE") or "Unique-Equipped"
    for _, line in ipairs(data.lines) do
        local text = line.leftText
        if S.IsSecret(text) then return nil end
        if type(text) == "string" and (text == U1 or text == U2 or text:find("^" .. U1 .. "[%s%-%(]")
            or text:find("^" .. U2)) then
            return true
        end
    end
    return false
end
Loot.ItemUnique = Unique

-- Is what you hold in the main hand a two-hander?
local function HoldsTwoHand()
    local wl = GetInventoryItemLink and S.Call(GetInventoryItemLink, "player", 16)
    return type(wl) == "string" and ns.Sim.WeaponKind and ns.Sim.WeaponKind(wl) == "2h" or false
end

-- Guessed inputs on a gain (Sim.GUESS, Sim.ItemGuess): never a firm figure.
-- best: Compute's chosen gain; id / link: the new item; notes: its note list.
-- Sets best.guess (the setup's guessed words, "tal;skill") and best.guessR (GuessRead's
-- record: text, the first reason; lead / rest, the reasons ranked; said): the figure is partly unknown either
-- way ("±?"). An effect or a stat of the new item (or of your worn one) the gain does
-- not count: best.effect / best.wornEffect, as Sim.EffectNotCounted's are ("+?" / "−?").
-- The reasons are ranked (Sim.GUESS_BY_RANK) around the item's own (Loot.RollAdvice).
-- A word only said (Sim.GUESS[word] == false: the target) is guessR.said (Sim.SAID_TEXT):
-- the item detail and the hovers show it, never a list's note. best.wornKind: the worn
-- item's uncounted part ("stat", "use", else an effect), for the roll note's words.
-- The words of a pair of flag strings (the run's, the current setup's), worked out once:
-- { guess, text, notes = { the reasons the run's own flags do not already say } }.
local guessRead = {}
local function GuessRead(Sim, own, cur)
    local byOwn = guessRead[own]
    if not byOwn then byOwn = {} guessRead[own] = byOwn end
    local r = byOwn[cur]
    if r then return r end
    r = { notes = {}, lead = {}, rest = {} }
    local seen, mine, marked = {}, {}, {}
    for word in own:gmatch("[^;]+") do mine[word] = true end
    for pass = 1, 2 do
        for word in (pass == 1 and own or cur):gmatch("[^;]+") do
            local mark = Sim.GUESS[word]
            if mark ~= nil and not seen[word] then
                seen[word] = true
                if mark then
                    r.guess = r.guess and (r.guess .. ";" .. word) or word
                    marked[word] = true
                elseif Sim.SAID_TEXT and Sim.SAID_TEXT[word] then
                    r.said = r.said and (r.said .. "  \194\183  " .. Sim.SAID_TEXT[word]) or Sim.SAID_TEXT[word]
                end
                if not mine[word] and Sim.FLAG_TEXT[word] then r.notes[#r.notes + 1] = Sim.FLAG_TEXT[word] end
            end
        end
    end
    -- The reasons by how much each may move the gain (Sim.GUESS_BY_RANK): talents and spec lead
    -- (before an item's own effect, Loot.RollAdvice), the rest follow it.
    local order = Sim.GUESS_BY_RANK or {}
    for i = 1, #order do
        local word = order[i]
        local text = marked[word] and Sim.FLAG_TEXT[word]
        if text then
            local list = i <= 2 and r.lead or r.rest
            list[#list + 1] = text
            r.text = r.text or text
        end
    end
    byOwn[cur] = r
    return r
end

-- "hit rating counted at an assumed rate" (the worn item's: "worn hit rating ..."), built once.
local ratingText = { [true] = {}, [false] = {} }
local function RatingText(name, worn)
    local byName = ratingText[worn and true or false]
    local t = byName[name or 1]
    if not t then
        t = (worn and "worn " or "") .. (name and (name .. " rating") or (worn and "rating" or "its rating"))
            .. " counted at an assumed rate"
        byName[name or 1] = t
    end
    return t
end

local NO_STATE = { wFlags = "" }
-- The weapon skills read and assumed (Sim.SkillRecord), read once per gain state and kept
-- beside it (a field more on the state table would grow it on every rebuild).
local skillFor, skillRec = nil, nil
local function SkillRec(Sim, st)
    if skillFor ~= st then skillFor, skillRec = st, Sim.SkillRecord and Sim.SkillRecord(Loot.SimOpts()) or false end
    return skillRec or nil
end
local function MarkGuesses(best, id, link, st, notes)
    local Sim = ns.Sim
    if not (Sim and Sim.GUESS) then return end
    -- The run's words and the current setup's (one fingerprint: a result saved before
    -- the words existed gets them too, with their notes).
    local r = GuessRead(Sim, best.flags or "", st.wFlags or "")
    best.guess, best.guessR = r.guess, r
    -- A weapon of another type than the one you hold in that hand, with no skill on the sheet
    -- (Sim.SkillLean): its skill line read and yours assumed at its most, the true gain is at or
    -- above the figure ("+?"); its own assumed and yours read, at or below ("−?"); both
    -- assumed, either way ("±?"); both read, nothing assumed for it.
    local lean = Sim.SkillLean and (best.slot == 16 or best.slot == 17) and st ~= NO_STATE
        and Sim.SkillLean(SkillRec(Sim, st), id, best.slot) or nil
    local dropSkill = lean == "none" and r.guess == "skill"
    if lean and lean ~= "none" then
        best.skillLean = lean
        if not r.guess then
            best.guess = "skill"
            if Sim.FLAG_TEXT and Sim.FLAG_TEXT.skill then notes[#notes + 1] = Sim.FLAG_TEXT.skill end
        end
    elseif dropSkill then
        best.guess, best.guessR = nil, nil
    end
    if not dropSkill then
        for i = 1, #r.notes do notes[#notes + 1] = r.notes[i] end
    end
    if not Sim.ItemGuess then return end
    local kind, name = Sim.ItemGuess(id, link, best.est)
    if kind and not best.effect then
        local text = kind == "rating" and RatingText(name, false)
        notes[#notes + 1] = text or (kind == "stat" and "one of its stats is not counted" or "effect not counted")
        best.effect, best.effectKind, best.effectText = true, kind, text or nil
        -- A rating is counted at an assumed rate: it may move the gain either way ("±?").
        if text then best.guess = best.guess or "rating" end
    end
    if best.slot and GetInventoryItemLink then
        local wl = S.Call(GetInventoryItemLink, "player", best.slot)
        local wid = type(wl) == "string" and tonumber(wl:match("item:(%d+)")) or nil
        local wkind, wname
        if wid then wkind, wname = Sim.ItemGuess(wid, wl, best.est, true) end
        if wkind and not best.wornEffect then
            local text = wkind == "rating" and RatingText(wname, true)
            notes[#notes + 1] = text or (wkind == "stat" and "one of your worn item's stats is not counted"
                or "your worn item's effect not counted")
            best.wornEffect, best.wornKind, best.wornText = true, wkind, text or nil
            if text then best.guess = best.guess or "rating" end
        end
    end
end

local function Compute(st, id, slots, link)
    recheck = false
    local Sim = ns.Sim
    -- A pair (rings, trinkets, one-hand weapons) is rated against the weaker
    -- of what you wear: with one of them unknown (loading, secret) nobody
    -- knows which is weaker, so the gain is "?", never the gain against the
    -- known one alone.
    if #slots > 1 then
        -- A second copy of a ring or trinket you wear: rated against the other slot only (it
        -- cannot replace itself); one you can wear only once: no gain to have; not known which: "?".
        local wornIn
        for _, slot in ipairs(slots) do if WornId(st, slot) == id then wornIn = slot end end
        if wornIn then
            local u = Unique(id)
            if u == nil then return nil, "uniqueUnknown" end
            if u then return nil, "unique" end
            local others = {}
            for _, slot in ipairs(slots) do if slot ~= wornIn then others[#others + 1] = slot end end
            slots = others
        end
        for _, slot in ipairs(slots) do
            local old, why = Worn(st, slot)
            if not old then return nil, WornWhy(why) end
        end
    end
    local new, nwhy, nrow = Sim.ItemStats(id, link)
    local weightsMode = st.rate == "weights"
    local best, firstWhy, oldSeen
    -- The off-hand while you hold a two-hander: taking it means giving the two-hander up, a
    -- swap of both hands no single-slot figure rates ("?", Your call).
    local held = false
    for _, slot in ipairs(slots) do if slot == 17 then held = HoldsTwoHand() end end
    for _, slot in ipairs(slots) do
        local est, ewhy, eerr, emissed, eprocs
        local blocked = slot == 17 and held
        if blocked then ewhy = "twoHand"
        elseif new then est, ewhy, eerr, emissed, eprocs = Estimate(st, id, slot, new) else ewhy = nwhy or "loading" end
        -- A saved simulation is of the item by its id: never of one random bonus, never one
        -- an older model made (its numbers lack what the model now counts), and never when
        -- what you wear there cannot be read (the comparison is not known, whatever was saved).
        local sim = not blocked and not link and st.simmed[id .. ":" .. slot] and Sim.Gain(id, slot, st.fp, st.mv) or nil
        if sim and sim.old then sim, oldSeen = nil, true end
        -- Measured with a partial read that has since completed: not this item's figure (Run my gains again).
        if sim and tostring(sim.flags or ""):find("partial", 1, true) and not (type(new) == "table" and new.partial) then sim = nil end
        if sim then
            local old, why = Worn(st, slot)
            if not old and why ~= "loading" then sim, ewhy = nil, WornWhy(why) end
        end
        -- An estimate from an older model's weights is not used either.
        if est and st.wOld then est, ewhy, oldSeen = nil, "old", true end
        local cand
        if sim and Num(sim.pct) and (not weightsMode or not est) then
            cand = { pct = sim.pct, err = sim.err, dps = sim.dps, old = sim.old, same = sim.same, flags = sim.flags,
                preset = sim.preset, slot = slot, source = "simulator", rules = sim.rules, ruleFlips = sim.ruleFlips }
        elseif est then
            -- ≈ carries its error band (the weights' noise and step, a proc's share) like a simulation's ±.
            cand = { pct = est, est = true, err = eerr, same = eerr and abs(est) < 2 * eerr or nil, dps = est / 100 * st.dps,
                old = st.wOld, preset = st.wPreset, slot = slot, source = "weights", overridden = st.overridden, flags = st.wFlags,
                rules = st.wRules, procMissed = emissed }
            cand.ruleFlips = EstimateFlips(st, new, Worn(st, slot), eerr, eprocs)
        end
        if cand then
            if not best or cand.pct > best.pct then best = cand end
        elseif not firstWhy then
            firstWhy = ewhy
        end
    end
    if not best then
        -- An older model's result was there: that is why (unless the item or your gear is the reason).
        if oldSeen and (firstWhy == nil or firstWhy == "run" or firstWhy == "needsSim") then return nil, "old" end
        return nil, firstWhy or "run"
    end
    local notes = {}
    Loot.RuleMarks(best, notes)
    if best.old then notes[#notes + 1] = "old model: re-run your gains" end
    if best.flags and ns.SimSets and ns.SimSets.FlagNotes then
        local ok, text = pcall(ns.SimSets.FlagNotes, best.flags)
        if ok and type(text) == "string" and text ~= "" then notes[#notes + 1] = text end
    end
    if Loot.MarkEffects(best, id, best.slot, new, nrow, notes, st, link) then recheck = true end
    -- A modelled proc the estimate could not count (Sim.ProcEstimate "unknown"): not counted either.
    -- The proc leads the reason (it moves the figure most); an equip effect also left out stays in the notes.
    if best.procMissed == "new" or best.procMissed == "both" then
        if not best.effect then notes[#notes + 1] = "effect not counted" end
        if not best.effect or best.effectKind == "equip" then best.effectKind, best.effectText = "proc", nil end
        best.effect = true
    end
    if best.procMissed == "worn" or best.procMissed == "both" then
        if not best.wornEffect then notes[#notes + 1] = "your worn item's effect not counted" end
        if not best.wornEffect or best.wornKind == "equip" then best.wornKind, best.wornText = "proc", nil end
        best.wornEffect = true
    end
    if best.est and best.overridden then notes[#notes + 1] = "with your own stat weights" end
    if st.rough then notes[#notes + 1] = st.rough end
    if best.preset and best.preset ~= "none" and Sim.Buffs and Sim.Buffs.PRESET_LABELS then
        notes[#notes + 1] = tostring(Sim.Buffs.PRESET_LABELS[best.preset] or best.preset)
    end
    best.note = #notes > 0 and table.concat(notes, "  ·  ") or nil
    return best
end

-- The effects a gain leaves out, marked on gain table g (Loot.Gain's shape) of item id against
-- what you wear in slot (both hands for a two-hander):
--   effect / effectKind   the new item's effect the gain leaves out: one the simulator does not
--                         count, one only a simulation counts while this figure is an estimate,
--                         one the game could not say ("unread"), or an uncounted set bonus
--                         from g.flags ("set");
--   wornEffect / wornKind the worn item's ("proc" / "use"); wornUnread when it could not be read;
--   effectPending         "new" / "worn": the client has not loaded that item, so its effect is
--                         not known yet (worked out again when it has);
--   nothingCounted        the new item has no stat the gain counts (only with its stats `new`).
-- Adds its note parts to `notes` (when given; no table of its own: it runs for every gain).
-- Returns true when an effect was read from the generated row before the client had the item
-- (the gain is worked out again then). Every gain number goes through it: Loot.Gain, and Best
-- in Slot's saved simulations, estimates and search.
function Loot.MarkEffects(g, id, slot, new, nrow, notes, st, link)
    local rc = false
    if type(g) ~= "table" then return rc end
    local e, fromRow, rowKind = ItemEffect(id, nrow)
    if fromRow then rc = true end
    if e == "pending" then
        g.effectPending = "new"
    elseif Uncounted(e, g) then
        -- Why, where the item reader can say it (Sim.EffectWhy): Classic stats on Forever (either
        -- way, "±?"), stats not fully loaded or not known yet, a spell rating at an assumed rate.
        local Sim = ns.Sim
        local why = e ~= "unknown" and Sim and Sim.EffectWhy and Sim.EffectWhy(id, not link and new or nil) or nil
        if why == "classic" or why == "unreleased" or why == "partial" or why == "stats" or why == "rating" or why == "healing" then
            g.classic = (why == "classic" or why == "unreleased") or nil
            g.either = why == "rating" or nil
            if notes then
                notes[#notes + 1] = why == "unreleased" and "may not be in the game yet (Classic stats shown)"
                    or g.classic and "Classic stats used (Forever's may differ)"
                    or why == "partial" and "its stats are not fully loaded yet"
                    or why == "stats" and "its Forever stats are not known until it loads"
                    or why == "rating" and Loot.RATING_GUESS[type(new) == "table" and new.ratingGuess or "crit"]
                    or "effect not counted"
            end
            g.effect, g.effectKind = true, why
            -- Every uncertain part is said: an effect not counted besides the stats' reason (a proc,
            -- a Use effect) adds its words to the note and to line 2.
            local extra = Sim.EffectExtra and Sim.EffectExtra(id) or nil
            if extra then
                g.parts = { why, extra }
                if notes then notes[#notes + 1] = Loot.ROLL_TEXT[extra .. "NC"] end
            end
        else
            local gk = e ~= "unknown" and not rowKind and ns.Sim and ns.Sim.ItemGuess and ns.Sim.ItemGuess(id, link, g.est) or nil
            local tk = not rowKind and gk ~= "stat" and ns.Sim.TooltipEffectKind and ns.Sim.TooltipEffectKind(id) or nil
            g.effect, g.effectKind = true, e == "unknown" and "unread" or rowKind or (gk == "stat" and gk) or tk or Loot.EffectKind(id)
            if notes then
                notes[#notes + 1] = g.effectKind == "stat" and "one of its stats is not counted" or "effect not counted"
            end
        end
    end
    -- An uncounted set bonus is an uncounted effect too (flags "c4x": completes 4, not counted).
    -- ("enc", the old weapon's proc enchant staying with it, is counted: the figure drops it.)
    if not g.effect and g.flags and tostring(g.flags):find("%dx") then g.effect, g.effectKind = true, "set" end
    -- A proc whose rate is not the game's own (Forever): counted, and the gain partly unknown; a
    -- simulation with a partial read the same.
    if not g.effect and g.flags and tostring(g.flags):find("prate", 1, true) then g.effect, g.effectKind = true, "proc" end
    if not g.effect and g.flags and tostring(g.flags):find("partial", 1, true) then g.effect, g.effectKind = true, "partial" end
    -- A weapon of another type counted at its skill line's maximum while your skill is lower, not
    -- learned or not read (Sim.SkillMark): the gain as computed, marked. skillMark = "low",
    -- "unlearned" or "unknown"; skillLine, skillMax (counted at), skillReal (yours, "low" only).
    -- The words: Loot.SKILL_MARK (Loot.SkillMarkText).
    if g.flags and ns.Sim and ns.Sim.SkillMark then
        local state, line, cap, real = ns.Sim.SkillMark(g.flags)
        if state then g.skillMark, g.skillLine, g.skillMax, g.skillReal = state, line, cap, real end
    end
    -- What you wear there (a two-hander: both hands): its own effect the gain does not count
    -- is left out as well; one that cannot be read is not known.
    if slot and GetInventoryItemLink then
        local Sim = ns.Sim
        local two = slot == 16 and Sim and Sim.WeaponKind and Sim.WeaponKind(id) == "2h"
        for i = 1, two and 2 or 1 do
            local ok, wl = pcall(GetInventoryItemLink, "player", i == 1 and slot or 17)
            local we, wid, wKind
            if not ok or (type(wl) ~= "nil" and not S.IsReadable(wl)) then
                we = "unknown"
            elseif type(wl) == "string" then
                wid = tonumber(wl:match("item:(%d+)"))
                local wRow
                if wid then we, wRow, wKind = ItemEffect(wid) else we = "unknown" end
                if wRow then rc = true end
            end
            if we == "pending" then
                g.effectPending = g.effectPending and "both" or "worn"
            elseif we and Uncounted(we, g) then
                g.wornEffect = true
                if we == "unknown" then g.wornUnread = true
                elseif wid and g.wornKind ~= "use" then
                    -- A stat the item reader does not know is named as such; any other effect by its slot.
                    local gk = not wKind and ns.Sim and ns.Sim.ItemGuess and ns.Sim.ItemGuess(wid, wl, g.est, true) or nil
                    local tk = not wKind and gk ~= "stat" and ns.Sim.TooltipEffectKind and ns.Sim.TooltipEffectKind(wid) or nil
                    g.wornKind = wKind or (gk == "stat" and gk) or tk or Loot.EffectKind(wid)
                end
            end
        end
        if g.wornEffect and notes then notes[#notes + 1] = "your worn item's effect not counted" end
    end
    -- Guessed inputs (the setup's, an item's uncounted stat or equip effect): after the effects
    -- above, before "nothing counted" (an item whose stats are all guessed counts nothing either).
    MarkGuesses(g, id, link, st or NO_STATE, notes or {})
    -- Nothing of the new item counted (an on-use trinket with no stats): no figure to show.
    if g.effect and type(new) == "table" then
        local any = false
        for _, v in pairs(new) do if type(v) == "number" and v ~= 0 then any = true break end end
        g.nothingCounted = not any or nil
    end
    -- Healing alone, counted at 1/3 as spell damage (measured on a real item): a plain note, no mark.
    if notes and type(new) == "table" and new.healingThird then notes[#notes + 1] = Loot.ROLL_TEXT.healingNote end
    return rc
end

-- Can the game now say the effects of item `id` and of what you wear in `slot` (both
-- hands for a two-hander)? Asked only of a gain that was worked out before it could.
local function ClientLacks(id)
    local has = ns.Sim.ClientHas
    return has ~= nil and not has(id)
end
local function EffectsReadable(id, slot)
    if ClientLacks(id) then return false end
    for i = 1, (slot == 16 and ns.Sim.WeaponKind and ns.Sim.WeaponKind(id) == "2h") and 2 or 1 do
        local wl = slot and S.Call(GetInventoryItemLink, "player", i == 1 and slot or 17)
        local wid = type(wl) == "string" and tonumber(wl:match("item:(%d+)")) or nil
        if wid and ClientLacks(wid) then return false end
    end
    return true
end

-- Survival (tank), the formula (LootGoals): the gain in % of your swings to die, one item in one
-- slot; a pair against the weaker of what you wear (the slot it gains most in), a two-hander for
-- both hands (and the shield it gives up). { pct, same, slot, source = "formula", goal, swings }
-- or nil + why. Block value and a Use effect are not counted: the gain is marked (" +?").
local function SurvivalStats(st, slot)
    st.survWorn = st.survWorn or {}
    local have = st.survWorn[slot]
    if have ~= nil then return have or nil, st.survWhy and st.survWhy[slot] end
    local G = ns.LootGoals
    local ok, raw = false, nil
    if GetInventoryItemLink then ok, raw = pcall(GetInventoryItemLink, "player", slot) end
    local stats, why
    if not ok then why = "worn"
    elseif type(raw) ~= "nil" and not S.IsReadable(raw) then why = "worn"
    elseif type(raw) == "string" then
        local wid = tonumber(raw:match("item:(%d+)"))
        stats, why = G.ItemStats(wid, raw)
        if not stats then why = why == "loading" and "loading" or "worn" end
        st.survWornId = st.survWornId or {}
        st.survWornId[slot] = wid
    else stats = {} end
    if why ~= "loading" then
        st.survWorn[slot] = stats or false
        st.survWhy = st.survWhy or {}
        st.survWhy[slot] = why
    end
    return stats, why
end
-- A two-hander takes both hands: what you hold in the off hand goes too. (old, why, shield)
local function SurvivalBothHands(st, old)
    local oh, ohWhy = SurvivalStats(st, 17)
    if not oh then return nil, ohWhy, nil end
    local both = {}
    for k, v in pairs(old) do both[k] = v end
    for k, v in pairs(oh) do both[k] = (both[k] or 0) + v end
    return both, nil, false
end
local function SurvivalGain(st, id, slots, link)
    local G = ns.LootGoals
    if not G then return nil, "nosim" end
    local base = st.survBase
    if base == nil then
        local b, bwhy = G.Base()
        base = b or false
        st.survBase, st.survBaseWhy = base, bwhy
    end
    if not base then return nil, st.survBaseWhy or "survivalInput" end
    local new, nwhy = G.ItemStats(id, link)
    if not new then return nil, nwhy end
    local att = G.AttackerLevel(base)
    local newShield = G.IsShield(id, link)
    local Sim = ns.Sim
    local two = Sim and Sim.WeaponKind and Sim.WeaponKind(link or id) == "2h"
    local held = false
    for _, slot in ipairs(slots) do if slot == 17 then held = HoldsTwoHand() end end
    local best, firstWhy
    for _, slot in ipairs(slots) do
        local g, why
        if slot == 17 and held then why = "twoHand"
        else
            local old, owhy = SurvivalStats(st, slot)
            local shield
            if slot == 17 then shield = newShield end
            if old and two and slot == 16 then old, owhy, shield = SurvivalBothHands(st, old) end
            if not old then why = owhy or "worn"
            else
                local q = G.Apply(base, new, old, shield)
                local pct, a, b = G.SurvivalPct(base, q, att)
                if pct then
                    -- Its rules, still [VERIFY] on Forever, are said with it (Loot.AssumesNote).
                    g = { pct = pct, same = abs(pct) < G.SAME_PCT or nil, slot = slot, source = "formula",
                        goal = "survival", exact = true, swings = { a, b }, rules = G.RULES }
                else why = a or "survivalInput" end
            end
        end
        if g then
            if not best or g.pct > best.pct then best = g end
        elseif #slots > 1 and why ~= "twoHand" then
            -- A pair with one side unknown: nobody knows which is weaker ("?").
            return nil, why
        else firstWhy = firstWhy or why end
    end
    if not best then return nil, firstWhy end
    -- Lighter armor than the piece worn there (look §7): a fact beside the figure, which already
    -- counts the lower armor. Kinds by weight: cloth < leather < mail < plate.
    local nk = G.ArmorKind(id)
    local wk = nk and st.survWornId and G.ArmorKind(st.survWornId[best.slot])
    if wk and nk < wk then best.lighter, best.lighterThan = G.ARMOR_KIND[nk], G.ARMOR_KIND[wk] end
    -- Block value (needs the swing's size) and a Use effect are not counted: partly unknown.
    local useKind = Sim and Sim.TooltipEffectKind and Sim.TooltipEffectKind(id)
    if (new.bv and new.bv ~= 0) or useKind == "use" then
        best.effect, best.effectKind = true, useKind == "use" and "use" or "stat"
    end
    return best
end

-- Leveling (solo), LootGoals.MobsPerHour: the Damage goal's gain for the item (its kill time),
-- then what the mob deals you through your Survival table with the same swap in the same slot
-- (your rest). The Damage gain's marks and notes come along (what it does not count, Leveling
-- does not either); its ± becomes the band of mobs per hour. A mana user's swap that moves mana
-- (Intellect, Spirit's mana, mana per 5 sec) is partly unknown: mana is not counted yet.
local GainWith
local NO_RULES = {}
local function LevelingGain(st, itemId, id, slots, link)
    local G = ns.LootGoals
    if not G then return nil, "nosim" end
    local dg, dwhy = GainWith(itemId, "damage", true)
    if dg == ns.UNKNOWN or type(dg) ~= "table" or not Num(dg.pct) then return nil, dwhy end
    local dst = GainState("damage", true)
    local dps = dst and dst.dps
    if not dps then return nil, "run" end
    local base = st.lvlBase
    if base == nil then
        local b, bwhy = G.Base()
        if b then b, bwhy = G.LevelBase(b) end
        base = b or false
        st.lvlBase, st.lvlBaseWhy = base, b and nil or (bwhy == "survivalInput" and "levelingInput" or bwhy)
    end
    if not base then return nil, st.lvlBaseWhy or "levelingInput" end
    local new, nwhy = G.ItemStats(id, link)
    if not new then return nil, nwhy end
    local slot = dg.slot or slots[1]
    local old, owhy = SurvivalStats(st, slot)
    local shield
    if slot == 17 then shield = G.IsShield(id, link) end
    local Sim = ns.Sim
    if old and slot == 16 and Sim and Sim.WeaponKind and Sim.WeaponKind(link or id) == "2h" then
        old, owhy, shield = SurvivalBothHands(st, old)
    end
    if not old then return nil, owhy or "worn" end
    local q = G.ApplySpirit(G.Apply(base, new, old, shield), base, new, old)
    local a, ka, ra = G.MobsPerHour(base, dps)
    if not a then return nil, "levelingInput" end
    local function At(pct)
        local m = G.MobsPerHour(q, dps * (1 + pct / 100))
        return m and (m / a - 1) * 100 or nil, m
    end
    local pct, b = At(dg.pct)
    if not pct then return nil, "levelingInput" end
    local _, kb, rb = G.MobsPerHour(q, dps * (1 + dg.pct / 100))
    local g = {}
    for k, v in pairs(dg) do g[k] = v end
    g.pct, g.goal, g.slot, g.dps = pct, "leveling", slot, nil
    g.mph = { a, b, kb or ka, rb or ra }
    local err
    if Num(dg.err) and dg.err > 0 then
        local hi, lo = At(dg.pct + dg.err), At(dg.pct - dg.err)
        if hi and lo then err = abs(hi - lo) / 2 end
    end
    g.err = err
    if err then g.same = abs(pct) < 2 * err or nil
    else g.same = abs(pct) < G.SAME_PCT or nil end
    -- Leveling's own assumptions first: the tooltip names the first one only (Design LV-1).
    local rules = {}
    for _, r in ipairs(G.LEVEL_RULES) do rules[#rules + 1] = r end
    for _, r in ipairs(type(dg.rules) == "table" and dg.rules or NO_RULES) do rules[#rules + 1] = r end
    g.rules = rules
    if G.ManaUncounted(base, new, old) and not g.effect then
        g.effect, g.effectKind, g.effectText = true, "stat", G.MANA_NC
    end
    return g
end

-- The one function every gain number calls: { pct, err, est (≈), dps, note,
-- flags, preset, old, slot, same, source } or ns.UNKNOWN + why (Loot.GAIN_WHY).
-- itemId may be a link: one that carries a random bonus ("... of the Bear") is
-- rated by that bonus's stats (Sim.ItemStats), "?" when the game cannot say them.
function GainWith(itemId, goalFor, inner)
    local id = ItemId(itemId)
    local slots = id and Loot.GainSlots(id)
    if not slots then return ns.UNKNOWN, "slot" end
    local st, why = GainState(goalFor, inner)
    if not st then return ns.UNKNOWN, why end
    if st.why then return ns.UNKNOWN, st.why end
    local link = type(itemId) == "string" and ns.Sim.LinkSuffix and ns.Sim.LinkSuffix(itemId) and itemId or nil
    -- Keyed by the item string, not the whole link: the same item read without its name (a cold
    -- item cache hands out "|h[]|h") has the same gain.
    local key = link and ns.ItemKey(link) or id
    local hit = st.items[key]
    -- A gain worked out before the client had the item (or what you wear there) knows its
    -- stats but not its effect: kept until the client has them, then worked out again.
    local g0 = hit and hit.g
    if hit and not (g0 and (g0.effectPending or (st.recheck and st.recheck[key])) and EffectsReadable(id, g0.slot)) then
        return g0 or ns.UNKNOWN, hit.why
    end
    local g, gwhy
    if st.goal == "survival" then g, gwhy = SurvivalGain(st, id, slots, link)
    elseif st.goal == "leveling" then g, gwhy = LevelingGain(st, itemId, id, slots, link)
    else
        g, gwhy = Compute(st, id, slots, link)
        if type(g) == "table" and st.damageOnly then g.damageOnly = true end
    end
    -- An item still loading is asked again next time (its stats arrive later).
    if (g or gwhy ~= "loading") and not (type(g) == "table" and g.effectKind == "partial") then st.items[key] = { g = g, why = gwhy } end
    if recheck then
        st.recheck = st.recheck or {}
        st.recheck[key] = true
    elseif st.recheck then
        st.recheck[key] = nil
    end
    return g or ns.UNKNOWN, gwhy
end
function Loot.Gain(itemId) return GainWith(itemId, nil) end

-- The second goal's gain (LootGoals.Second, shown beside the main one): (gain or ns.UNKNOWN, why,
-- goal key), or nil when no second goal is shown. Its own state: the main goal's is untouched.
function Loot.Gain2(itemId)
    local G = ns.LootGoals
    local second = G and G.Second and G.Second()
    if not second then return nil end
    local g, why = GainWith(itemId, second)
    return g, why, second
end

-- What Loot.Fingerprint means for gain numbers: Sim's fingerprint of you now.
function Loot.Fingerprint()
    local Sim = ns.Sim
    if not Sim then return nil end
    return Sim.Fingerprint(Loot.SimOpts())
end

local APPROX = "\226\137\136"   -- ≈

---------------------------------------------------------------------------
-- Rule dependence (the simulator's unconfirmed rules, Sim.Rules) on a gain: the one place that
-- turns it into what the gain shows. A gain whose sign, or whose rank against another item,
-- flips between a disputed rule's two ends (ruleFlips) is partly unknown: ruleFlip, the " +?"
-- mark and a note. A gain that rests on such rules without flipping is shown as it is and keeps
-- their names (g.rules) for the details that list what is still to check. A hidden or unknown
-- input stays "?" (Loot.Gain's whys), never this.
---------------------------------------------------------------------------
Loot.RULE_FLIP_NOTE = "a game rule not yet confirmed can flip this gain"
Loot.RULE_FLIP_NOTE_FOREVER = "a game rule not yet confirmed on Forever can flip this gain"
-- Is every rule that flips this gain unconfirmed on Forever only (its Era side confirmed and
-- applied, or none)? Then the words name Forever; on Era, or with an Era doubt too, they do not.
local function ForeverOnly(names)
    local R = ns.Sim and ns.Sim.Rules
    if not (ns.IS_FOREVER and R and R.Unconfirmed) then return false end
    for _, name in ipairs(names) do
        if R.Unconfirmed({ name }, "era") then return false end
        if R.TalentEntry and R.TalentEntry(name) then return false end
    end
    return true
end
function Loot.RuleMarks(g, notes)
    if type(g) ~= "table" then return end
    if type(g.rules) == "table" and not g.rules[1] then g.rules = nil end
    if type(g.ruleFlips) == "table" and g.ruleFlips[1] then
        local target = ns.Sim and ns.Sim.TARGET
        local rules
        for _, name in ipairs(g.ruleFlips) do
            -- The target level the game did not tell: an unknown input ("±?", its note says why).
            if name == target then g.targetFlip = true
            else
                rules = rules or {}
                rules[#rules + 1] = name
            end
        end
        if rules then
            -- Either way the sign is not firm: "±?" (a loss is as possible as a gain).
            g.ruleFlip = true
            g.ruleForever = ForeverOnly(rules) or nil
            if notes then notes[#notes + 1] = g.ruleForever and Loot.RULE_FLIP_NOTE_FOREVER or Loot.RULE_FLIP_NOTE end
        end
    else
        g.ruleFlips = nil
    end
end

-- The target a gain is rated against, said as a note (item detail and hover, never a row's):
-- a stated assumption, not an unknown, unless the game did not tell the place (then the gains
-- that flip between your level and a boss are marked, Loot.RuleMarks).
Loot.TARGET_OWN_NOTE = "against a typical target of your level"
Loot.TARGET_BOSS_NOTE = "against a level-%d boss"
Loot.TARGET_UNKNOWN_NOTE = "target level unknown: rated against your own level"
-- offset (levels above yours), known, the target's level -> the note (bosses' notes kept per level).
local bossNotes = {}
-- The assumptions a gain rests on that the game has not confirmed (its rules' names, g.rules: the
-- rules' own [VERIFY] text, two at most and how many more), or nil: shown with a gain's details
-- (the long line, the tooltip, the roll note), never stored on each gain.
Loot.ASSUMES_NOTE = "assumes, not yet confirmed: %s"
Loot.ASSUMES_MORE = " (and %d more)"
-- A Leveling gain (g.mph) says one short assumption and points to the rest (Design LV-1): a
-- tooltip widens to its longest line. Second value of Loot.AssumesNote.
Loot.ASSUMES_SHORT = "assumes %s"
Loot.ASSUMES_SETTINGS = "(%d more in Loot settings)"
-- A gain counted at the maximum weapon skill (g.skillMark, Loot.Gain): the words, in one place.
-- short: the mark; low / unlearned / unknown: its tooltip line by state; total: the total's
-- tooltip, the affected skill lines joined by ", " (Loot.SkillMarkText, Loot.SkillMarkTotal).
Loot.SKILL_MARK = {
    short = "at max skill",
    low = "Counted as if your %s skill were %d. Yours is %d, so the real gain is a little lower.",
    unlearned = "Counted as if your %s skill were %d. You have not learned %s yet.",
    unknown = "Counted as if your %s skill were %d. Your skill could not be read.",
    total = "Includes gains counted at max weapon skill (%s).",
    sep = ", ",
}
-- A marked gain's tooltip line, or nil (no mark: at or above the maximum).
function Loot.SkillMarkText(g)
    local state = type(g) == "table" and g.skillMark
    local fmt = state and Loot.SKILL_MARK[state]
    if not fmt or state == "short" or state == "total" or state == "sep" then return nil end
    local line, cap = tostring(g.skillLine), g.skillMax or 0
    if state == "low" then return string.format(fmt, line, cap, g.skillReal or 0) end
    if state == "unlearned" then return string.format(fmt, line, cap, line) end
    return string.format(fmt, line, cap)
end
-- The total's tooltip line for a set of gains ({ g, ... }), or nil when none is marked: each
-- skill line once, in the order first met.
function Loot.SkillMarkTotal(gains)
    local lines, seen
    for _, g in ipairs(type(gains) == "table" and gains or {}) do
        if type(g) == "table" and g.skillMark and g.skillLine then
            seen, lines = seen or {}, lines or {}
            if not seen[g.skillLine] then seen[g.skillLine] = true lines[#lines + 1] = g.skillLine end
        end
    end
    if not lines then return nil end
    return string.format(Loot.SKILL_MARK.total, table.concat(lines, Loot.SKILL_MARK.sep))
end
-- lineStart: the note begins a line ("Assumes ...").
function Loot.AssumesNote(g, lineStart)
    if type(g) ~= "table" or type(g.rules) ~= "table" or not g.rules[1] then return nil end
    local R = ns.Sim and ns.Sim.Rules
    local parts, seen, more = {}, {}, 0
    for _, name in ipairs(g.rules) do
        local side
        if R and R.Get then side = select(3, R.Get(name)) end
        local text = type(side) == "table" and type(side.verify) == "string" and side.verify or name
        text = text:gsub("^%[VERIFY%]%s*", "")
        if not seen[text] then
            seen[text] = true
            if #parts < (g.mph and 1 or 2) then parts[#parts + 1] = text else more = more + 1 end
        end
    end
    if not parts[1] then return nil end
    if g.mph then
        local text = string.format(Loot.ASSUMES_SHORT, parts[1])
        if lineStart then text = text:gsub("^%l", string.upper) end
        return text, more > 0 and string.format(Loot.ASSUMES_SETTINGS, more) or nil
    end
    local text = string.format(Loot.ASSUMES_NOTE, table.concat(parts, "; ")) .. (more > 0 and string.format(Loot.ASSUMES_MORE, more) or "")
    if lineStart then text = text:gsub("^%l", string.upper) end
    return text
end

-- The note for the gains of what you wear now (Loot.TargetNote), or nil: shown with a gain's
-- details (the long line, the tooltip, the roll note), never stored on each gain.
function Loot.GainTargetNote()
    local st = GainState()
    if not st or not st.fp then return nil end
    if st.targetNote == nil then
        -- The target the gains are rated against (Sim.TargetOf: the one place that decides it).
        local Sim = ns.Sim
        local note = false
        if Sim and Sim.TargetOf then
            local off, known = Sim.TargetOf(Loot.SimOpts())
            local lvl = UnitLevel and S.Call(UnitLevel, "player")
            note = Loot.TargetNote(off, known, Num(lvl) and lvl + off or nil) or false
        end
        st.targetNote = note
    end
    return st.targetNote or nil
end

function Loot.TargetNote(offset, known, level)
    if offset == nil then return nil end
    if not known then return Loot.TARGET_UNKNOWN_NOTE end
    if offset == 0 then return Loot.TARGET_OWN_NOTE end
    if not level then return nil end
    local t = bossNotes[level]
    if not t then t = string.format(Loot.TARGET_BOSS_NOTE, level) bossNotes[level] = t end
    return t
end

local function Pct(p)
    if abs(p) < 0.05 then return "0.0%" end
    return string.format("%+.1f%%", p)
end

-- The short text every place shows: "+2.4%", "≈ +1.2%", "≈ same", "?".
-- "≈" is Style.Approx(): "~" in the classic look (its font has no readable "≈").
function Loot.GainShort(g)
    if type(g) ~= "table" or g == ns.UNKNOWN or not Num(g.pct) then return "?" end
    if g.same or abs(g.pct) < 0.05 then return Style.Approx() .. " same" end
    if g.est then return Style.Approx() .. " " .. Pct(g.pct) end
    return Pct(g.pct)
end

-- Tag tone: unknown, good (a gain), plain (none, inside the noise, or partly unknown: an
-- uncounted effect never reads as a firm gain).
function Loot.GainTone(g)
    local class = Loot.GainClass(g)
    if class == "unknown" then return "unknown" end
    return class == "up" and "good" or "plain"
end

-- After the figure when the new item or your worn item has an effect the simulator does not
-- count (the same test as the roll note): the figure is only the part it could
-- count, then " +?" (only the new item has one), " −?" (only your worn item: you would lose it)
-- or " ±?" (both); nil for a plain gain. spaced: the roll note's " + ?" form. The long line,
-- the tooltip and the roll note say why in full.
Loot.NOT_COUNTED_MARK = " +?"
local MARKS = { new = { " +?", " + ?" }, worn = { " \226\136\146?", " \226\136\146 ?" }, both = { " \194\177?", " \194\177 ?" } }
-- An effect not loaded yet (effectPending: the client has not got that item) is not known
-- either: the same mark on its side.
function Loot.GainMark(g, spaced)
    if type(g) ~= "table" or g == ns.UNKNOWN then return nil end
    local p = g.effectPending
    local new = g.effect or p == "new" or p == "both" or p == true
    local worn = g.wornEffect or p == "worn" or p == "both"
    local k = (new and worn) and "both" or new and "new" or worn and "worn" or nil
    -- A rule or the target level that can flip it, Classic stats on Forever or a rating at an
    -- assumed rate: either way ("±?").
    if g.ruleFlip or g.targetFlip or (g.effect and (g.classic or g.either)) then k = "both" end
    -- A guessed input may move the gain either way ("±?"); only the weapon skill guessed, on a
    -- weapon of another type than yours, leans as Sim.SkillLean says: "+?" up, "−?" down.
    if g.guess then
        local lean = not k and g.guess == "skill" and g.skillLean
        k = (lean == "up" and "new") or (lean == "down" and "worn") or "both"
    end
    return k and MARKS[k][spaced and 2 or 1] or nil
end

-- A gain's note split in two: why part of it is unknown, shown in the unknown tone, and the
-- rest. Each nil when empty. An uncounted effect of the new or the worn item reads as the roll
-- note's reason (Loot.EffectReason: "its proc is not counted", ...), so the tooltips, the item
-- pane and the roll note say it alike; other "not counted" parts are kept as they are.
function Loot.GainWhy(g)
    if type(g) ~= "table" or g == ns.UNKNOWN then return nil, nil end
    local reason = Loot.EffectReason(g)
    local note = g.note
    if type(note) ~= "string" or note == "" then return reason, nil end
    local nc, other = reason, nil
    for part in (note .. "  \194\183  "):gmatch("(.-)  \194\183  ") do
        if part ~= "" then
            if part:find("not counted", 1, true) then
                if not reason then nc = nc and (nc .. "  \194\183  " .. part) or part end
            elseif part ~= reason then other = other and (other .. "  \194\183  " .. part) or part end
        end
    end
    return nc, other
end

-- The kind of effect an item has that the simulator does not count (the roll note's reason):
-- "use" for a trinket (its spell is the one you use), "proc" for anything else.
function Loot.EffectKind(itemId)
    -- The generated row says which (an equip proc on a trinket, Hand of Justice, is a proc).
    local ok, it = pcall(Loot.Item, itemId)
    local first = ok and type(it) == "table" and type(it.effects) == "table" and it.effects[1] or nil
    if type(first) == "table" and first.kind then return first.kind == "use" and "use" or "proc" end
    local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local _, _, _, loc = S.CallMulti(4, instant, itemId)
    return loc == "INVTYPE_TRINKET" and "use" or "proc"
end

-- What a gain is, for every count, filter and sort (the one classification):
-- "up"      a firm upgrade: a counted gain above the noise, nothing left out;
-- "partly"  partly unknown: the new or the worn item has an effect the gain does not count,
--           whatever the counted part: it may be an upgrade;
-- "unknown" no figure: ns.UNKNOWN, nil, or nothing of the item counted (its value is all in
--           its effect; it shows the bare "?"): it may be an upgrade;
-- "none"    no gain: at or under zero, or inside the noise, with nothing left out.
function Loot.GainClass(g)
    if type(g) ~= "table" or g == ns.UNKNOWN or not Num(g.pct) or g.nothingCounted then return "unknown" end
    if Loot.GainMark(g) then return "partly" end
    if g.same or g.pct <= 0 or abs(g.pct) < 0.05 then return "none" end
    return "up"
end

-- The figure every place writes for a gain table: "+2.0%" / "≈ +1.2%" (firm), the counted part
-- in t1 and the mark in the unknown tone (partly unknown), "?" in the unknown tone (nothing
-- counted, or no figure). Coloured.
function Loot.GainFigure(g)
    if type(g) ~= "table" or g == ns.UNKNOWN or not Num(g.pct) or g.nothingCounted then
        return Style.ToneHex("unknown") .. "?|r"
    end
    local mark = Loot.GainMark(g)
    if mark then return Style.ToneHex("t1") .. Loot.GainShort(g) .. "|r" .. Style.ToneHex("unknown") .. mark .. "|r" end
    return Loot.GainShort(g)
end

-- A list cell (Style.List): ns.UNKNOWN or a tag sorted by the gain.
-- Partly unknown (Loot.GainMark): the figure in t1, the mark in the unknown tone, on the plain
-- tag; nothing counted at all: the unknown tag ("?"), never "≈ same +?".
function Loot.GainCell(itemId)
    local g = Loot.Gain(itemId)
    if g == ns.UNKNOWN then return ns.UNKNOWN end
    if g.nothingCounted then return { tag = "?", tone = "unknown", sort = g.pct } end
    if Loot.GainMark(g) then return { tag = Loot.GainFigure(g), tone = "plain", sort = g.pct } end
    return { tag = Loot.GainShort(g), tone = Loot.GainTone(g), sort = g.pct }
end

-- Tank and healer specs: their gains are the damage their talents deal, nothing more.
Loot.DAMAGE_ONLY = "damage only"

-- The long line: "+2.4%  ± 0.3 simulated", "≈ +1.2%  estimate from your
-- stat weights", "?  why". Coloured.
function Loot.GainLong(g, why)
    if g == ns.UNKNOWN or type(g) ~= "table" then
        return ns.UnknownText("?") .. HEX.muted .. "  " .. tostring(Loot.GAIN_WHY[why] or why or "unknown") .. "|r"
    end
    local mark = Loot.GainMark(g)
    if mark then
        -- Partly unknown: the counted part in t1, the mark, no error; why in the unknown tone.
        local text = g.nothingCounted and Style.TagText("?", "unknown")
            or (Style.ToneHex("t1") .. Loot.GainShort(g) .. "|r" .. Style.ToneHex("unknown") .. mark .. "|r")
        if g.est and not g.nothingCounted then text = text .. HEX.muted .. "  estimate from your stat weights|r" end
        if g.damageOnly then text = text .. HEX.muted .. "  ·  " .. Loot.DAMAGE_ONLY .. "|r" end
        local nc, other = Loot.GainWhy(g)
        if other then text = text .. "\n" .. HEX.gold .. other .. "|r" end
        if nc then text = text .. "\n" .. Style.ToneHex("unknown") .. nc .. "|r" end
        return text
    end
    local text = Style.TagText(Loot.GainShort(g), Loot.GainTone(g) == "good" and "good" or "muted")
    if g.est then
        -- "≈ +1.2% ± 0.3 estimate from your stat weights": the band in t4, as a simulated gain's ±.
        text = text .. (Num(g.err) and (" " .. Style.ToneHex("t4") .. string.format("\194\177 %.1f", g.err) .. "|r") or "")
            .. HEX.muted .. " estimate from your stat weights|r"
    else
        text = text .. (Num(g.err) and (HEX.muted .. string.format("  ± %.1f", g.err) .. "  simulated|r") or "")
    end
    if g.damageOnly then text = text .. HEX.muted .. "  ·  " .. Loot.DAMAGE_ONLY .. "|r" end
    if (g.swings or g.mph) and ns.LootGoals then text = text .. "\n" .. HEX.muted .. ns.LootGoals.MeasureLine(g) .. "|r" end
    if g.lighter and ns.LootGoals then text = text .. "\n" .. HEX.muted .. ns.LootGoals.LighterLine(g) .. "|r" end
    if g.note then text = text .. "\n" .. HEX.gold .. g.note .. "|r" end
    local tn = Loot.GainTargetNote()
    if tn then text = text .. "\n" .. HEX.muted .. tn .. "|r" end
    local an, an2 = Loot.AssumesNote(g, true)
    if an then text = text .. "\n" .. HEX.muted .. an .. "|r" end
    if an2 then text = text .. "\n" .. HEX.muted .. an2 .. "|r" end
    return text
end

---------------------------------------------------------------------------
-- Stat priority (drawn on Best in Slot): your sim-derived weights, the
-- player's own numbers over them (loot.opts.weights; marked as yours).
---------------------------------------------------------------------------
Loot.STAT_LABELS = { ap = "Attack power", rap = "Ranged attack power", str = "Strength", agi = "Agility",
    crit = "Crit (1%)", hit = "Hit (1%)", sp = "Spell power", scrit = "Spell crit (1%)", shit = "Spell hit (1%)",
    int = "Intellect", spi = "Spirit", mp5 = "Mana per 5 s", haste = "Haste (1%)", skill = "Weapon skill" }

-- { list = { { stat, label, w, sim, err, override, perPct } } (best first), dps, old, at, preset, overridden }
-- or ns.UNKNOWN + why (no simulator, no weights yet: "run").
function Loot.StatWeights()
    local Sim = ns.Sim
    if not Sim then return ns.UNKNOWN, "nosim" end
    local fp, mv = Sim.Fingerprint(Loot.SimOpts())
    if not fp then return ns.UNKNOWN, type(mv) == "string" and mv or "unreadable" end
    local w = Sim.Weights(fp, mv)
    local over = Overrides() or {}
    if not w and not next(over) then return ns.UNKNOWN, "run" end
    local run = Sim.LastRun(fp, mv)
    local dps = run and Num(run.dps) and run.dps > 0 and run.dps or nil
    local seen, list, n = {}, {}, 0
    local function add(stat)
        if seen[stat] then return end
        seen[stat] = true
        local sw = w and w.stats[stat]
        local mine = Num(over[stat]) and over[stat] or nil
        local value = mine or (sw and sw.w)
        if mine then n = n + 1 end
        list[#list + 1] = { stat = stat, label = Loot.STAT_LABELS[stat] or stat, w = value, sim = sw and sw.w, err = sw and sw.err,
            override = mine ~= nil, perPct = (value and dps) and value / dps * 100 or nil }
    end
    for stat in pairs(w and w.stats or {}) do add(stat) end
    for stat in pairs(over) do add(stat) end
    table.sort(list, function(a, b)
        if (a.w or -1e9) ~= (b.w or -1e9) then return (a.w or -1e9) > (b.w or -1e9) end
        return a.stat < b.stat
    end)
    return { list = list, dps = dps, old = w and w.old or false, at = w and w.at, preset = w and w.preset, overridden = n }
end

-- Your own weight for a stat (DPS per point); nil puts the simulator's back.
function Loot.SetWeight(stat, value)
    if type(stat) ~= "string" then return false end
    if value ~= nil and not Num(value) then return false end
    local copy = {}
    for k, v in pairs(Overrides() or {}) do copy[k] = v end
    copy[stat] = value
    Loot.PageOption("weights", copy)
    return true
end

function Loot.ClearWeights()
    if not Overrides() then return false end
    Loot.PageOption("weights", {})
    return true
end

---------------------------------------------------------------------------
-- Your measured DPS against the simulation (plan §6.5, layer 3): the game's
-- own damage meter when it gives a readable number out of combat, else a
-- DPS the player types from a dummy fight (never read from other addons).
-- Each comparison is kept in lootSim.checks ("at|sim|measured|source",
-- newest last, MAX_CHECKS at most); a model whose error stays above
-- ROUGH_PCT (the last two checks) is labelled "rough" on its results.
---------------------------------------------------------------------------
Loot.MAX_CHECKS = 20
Loot.ROUGH_PCT = 10

local function CheckNum(v) return string.format("%.6g", v) end

-- Saves one comparison: true, or false + why.
function Loot.AddCheck(sim, measured, source)
    local Sim = ns.Sim
    if not (Sim and Sim.CharStore) then return false, "nosim" end
    if not (Num(sim) and sim > 0) then return false, "run" end
    if not (Num(measured) and measured > 0) then return false, "measured" end
    source = (source == "meter") and "meter" or "typed"
    local c = Sim.CharStore(true)
    if not c then return false, "unreadable" end
    c.checks[#c.checks + 1] = table.concat({ time(), CheckNum(sim), CheckNum(measured), source }, "|")
    while #c.checks > Loot.MAX_CHECKS do table.remove(c.checks, 1) end
    Changed("lootSim")
    return true
end

-- { { at, sim, measured, source, off (% of the measured DPS) } }, oldest first.
function Loot.Checks()
    local Sim = ns.Sim
    local c = Sim and Sim.CharStore and Sim.CharStore(false)
    local out = {}
    for _, rec in ipairs(c and c.checks or {}) do
        if type(rec) == "string" then
            local at, sim, measured, source = strsplit("|", rec)
            sim, measured = tonumber(sim), tonumber(measured)
            if sim and measured and measured > 0 then
                out[#out + 1] = { at = tonumber(at), sim = sim, measured = measured, source = source,
                    off = abs(sim - measured) / measured * 100 }
            end
        end
    end
    return out
end

-- true + the mean error (%) when the last two checks both miss by more than
-- ROUGH_PCT; false (+ that error) otherwise, nil without two checks.
function Loot.ModelRough()
    local list = Loot.Checks()
    if #list < 2 then return false, nil end
    local a, b = list[#list - 1], list[#list]
    local mean = (a.off + b.off) / 2
    return a.off > Loot.ROUGH_PCT and b.off > Loot.ROUGH_PCT, mean
end

---------------------------------------------------------------------------
-- Predicted vs measured (Gear's ledger): the stat sheet change Sim predicts
-- for an item stat difference, in Gear's measured keys.
---------------------------------------------------------------------------
local SHEET = { str = "str", agi = "agi", sta = "sta", int = "int", spi = "spi", ap = "ap", rap = "rap", crit = "crit",
    hit = "hit", sp = "spell", scrit = "scrit", shit = "shit", mana = "mana" }
local RAW_RATING = { hitRating = 1, critRating = 1, spellHitRating = 1, spellCritRating = 1 }
local SHORT = { str = 1, agi = 1, sta = 1, int = 1, spi = 1, ap = 1, rap = 1, crit = 1, hit = 1, sp = 1, scrit = 1, shit = 1, mp5 = 1 }
Loot.SHEET_KEYS = SHEET

-- delta: item stats (new minus old; Sim's short keys or the game's ITEM_MOD_* keys);
-- setup: a Sim setup (default: you now). -> { [gear key] = change } or nil + why.
function Loot.PredictDelta(delta, setup)
    local Sim = ns.Sim
    if not Sim then return nil, "nosim" end
    if type(delta) ~= "table" then return nil, "unreadable" end
    if not setup then
        local why
        setup, why = Sim.CurrentSetup(Loot.SimOpts())
        if not setup then return nil, why end
    end
    local s = Sim.Copy(setup)
    s.model, s.classStats = setup.model, setup.classStats
    -- The game's keys (ITEM_MOD_*) as the simulator reads them (Sim.GameStatsOf: ratings converted
    -- where it converts them), Sim's short keys as they are; moved together below.
    local short, game = {}, nil
    for k, v in pairs(delta) do
        if SHORT[k] then
            if Num(v) then short[k] = (short[k] or 0) + v end
        elseif Sim.GameStatsOf and type(k) == "string" then
            game = game or {}
            game[k] = v
        else
            local key = Sim.ITEM_KEYS and Sim.ITEM_KEYS[k]
            if key and SHORT[key] and Num(v) then short[key] = (short[key] or 0) + v end
        end
    end
    if game then
        local read = Sim.GameStatsOf(game)
        for k, v in pairs(read or {}) do
            -- Forever's raw ratings pass on as they are: Sim.AddStats converts them (Rules.HitCrit).
            if (SHORT[k] or RAW_RATING[k]) and Num(v) then short[k] = (short[k] or 0) + v end
        end
    end
    -- As the simulator moves an item's stats (one hit / crit stat on Forever).
    if Sim.AddStats then Sim.AddStats(s, short, 1) else for k, v in pairs(short) do Sim.AddStat(s, k, v) end end
    local out = {}
    for simKey, gearKey in pairs(SHEET) do
        local a, b = s.stats[simKey], setup.stats[simKey]
        if Num(a) or Num(b) then
            local d = (Num(a) and a or 0) - (Num(b) and b or 0)
            if abs(d) > 1e-6 then out[gearKey] = d end
        end
    end
    return out
end

-- Rows { key, predicted, measured, ok } for every key either side moved;
-- ok within 1 point (0.05 for percents; Gear rounds to 2 places).
local PERCENT = { crit = true, hit = true, scrit = true, shit = true }
local GEAR_KEY = {}
for _, v in pairs(SHEET) do GEAR_KEY[v] = true end
function Loot.CompareSheet(predicted, measured)
    local rows, keys = {}, {}
    for k in pairs(predicted or {}) do keys[k] = true end
    for k in pairs(measured or {}) do if GEAR_KEY[k] then keys[k] = true end end
    for k in pairs(keys) do
        local p, m = (predicted or {})[k] or 0, (measured or {})[k] or 0
        local tol = PERCENT[k] and 0.05 or 1
        rows[#rows + 1] = { key = k, predicted = p, measured = m, ok = abs(p - m) <= tol }
    end
    table.sort(rows, function(a, b) return a.key < b.key end)
    return rows
end

-- The newest ledger entry of Gear that put this item on, and its change; or nil.
function Loot.LedgerEntry(itemId)
    local id = ItemId(itemId)
    local G = ns.Gear
    if not (id and G and G.Char) then return nil end
    local ok, c = pcall(G.Char)
    if not ok or type(c) ~= "table" or type(c.ledger) ~= "table" then return nil end
    for i = #c.ledger, 1, -1 do
        local e = c.ledger[i]
        if type(e) == "table" and e.kind == "gear" then
            for _, ch in ipairs(e.changes or {}) do
                if type(ch.new) == "string" and tonumber(ch.new:match("item:(%d+)")) == id then return e, ch end
            end
        end
    end
    return nil
end

-- What your weights make of a sheet change (Gear's keys), in % of your DPS.
-- The sheet's attack power already holds what Strength / Agility gave, so only
-- what the sheet shows as damage stats is weighed.
local SHEET_WEIGHED = { ap = "ap", rap = "rap", crit = "crit", hit = "hit", spell = "sp", scrit = "scrit", shit = "shit" }
local function SheetGain(st, sheet)
    if not (st and st.weights and st.dps) then return nil end
    local d = 0
    for gearKey, simKey in pairs(SHEET_WEIGHED) do d = d + (sheet[gearKey] or 0) * (st.weights[simKey] or 0) end
    return d / st.dps * 100
end

-- Predicted against measured for the ledger entry that put the item on:
-- { rows, predictedGain, measuredGain (≈, your weights), entry, change } or nil + why.
function Loot.LedgerCheck(itemId, setup)
    local e, ch = Loot.LedgerEntry(itemId)
    if not e then return nil, "not worn yet: Gear measures it once you put it on" end
    if not e.delta then return nil, e.hidden and "your stats were hidden (combat) when it went on" or "nothing measured" end
    if not e.itemDelta then return nil, "an item was not loaded when it went on" end
    local pred, why = Loot.PredictDelta(e.itemDelta, setup)
    if not pred then return nil, why end
    local st = GainState()
    return { rows = Loot.CompareSheet(pred, e.delta), entry = e, change = ch, predicted = pred,
        predictedGain = SheetGain(st, pred), measuredGain = SheetGain(st, e.delta) }
end

---------------------------------------------------------------------------
-- The gains runner: one Sim job at a time, ours only while nobody else's
-- runs (Best in Slot's runs come first), never in combat. With lootSimAuto
-- (on by default) the gains run by themselves LOGIN_QUIET after login and
-- after a gear or talent change, out of combat, as paced background steps;
-- cached results of the same gear show at once (no run).
---------------------------------------------------------------------------
Loot.ITEMS_PER_RUN = 8       -- item-slots per job
Loot.AUTO_ITEMS = 16         -- items simulated after a weights run (best estimates first)
Loot.AUTO_DELAY = 2          -- s after a gear change (a set swap is one change)
Loot.LOGIN_QUIET = 15        -- s after login or a loading screen: no automatic run

local queue = {}             -- { items = { { id, slot } }, weights, kind = "mine" | "auto" | "item", ids, after }
local mine                   -- the job Sim runs for us now
local last = {}              -- at, why (a refusal / "stopped"), kind
local quietUntil = 0
local autoPending = false
local waitCombat = false     -- Pump or the automatic re-run met combat: the first tick out of it goes on

local function Status(why) last.why = why Changed("lootRun") end

local function Pump()
    local Sim = ns.Sim
    if mine or not queue[1] or not Sim then return end
    if InCombat() then waitCombat = true return end
    if Sim.State().running then return end   -- someone else's run: ours waits (the watch below pumps)
    -- A Best in Slot search: between its steps the engine is idle for a
    -- moment; a run of ours started then would be stopped by its next step.
    -- Ours waits for the search to end (it tells lootSim).
    local B = ns.LootBis
    if B and B.Running and B.Running() then return end
    local job = table.remove(queue, 1)
    local setup, why = Sim.CurrentSetup(Loot.SimOpts())
    if not setup then
        -- Refused (secret, no model, form ...): nothing to compute until something changes.
        wipe(queue)
        Status(why or "unreadable")
        return
    end
    mine = job
    local ok, rwhy = Sim.Run(setup, { items = job.items, weights = job.weights or nil }, function(result)
        mine = nil
        if result then
            last.at, last.why, last.kind = time(), nil, job.kind
            if job.after then job.after(result) end
            Changed("lootRun")
            Pump()
        elseif C_Timer and C_Timer.After then
            -- Stopped: replaced by another run (ours comes back after it) or
            -- stopped by the player (the rest is dropped). Told apart a frame later.
            ns.After(0, function()
                if ns.Sim and ns.Sim.State().running then table.insert(queue, 1, job) else wipe(queue) last.why = "stopped" end
                Changed("lootRun")
            end)
        else
            wipe(queue)
            Status("stopped")
        end
    end)
    if not ok then
        mine = nil
        table.insert(queue, 1, job)
        Status(rwhy)
        return
    end
    Changed("lootRun")
end
Loot.PumpGains = Pump

local function Queued(id)
    if mine and mine.ids then for _, v in ipairs(mine.ids) do if v == id then return "running" end end end
    for _, job in ipairs(queue) do
        for _, v in ipairs(job.ids or {}) do if v == id then return "queued" end end
    end
    return false
end
-- "running" (being simulated now), "queued" or false.
Loot.GainQueued = function(itemId) return Queued(ItemId(itemId)) end

-- Queues item simulations (ids) in jobs of ITEMS_PER_RUN item-slots; front: before the rest.
local function QueueItems(ids, kind, front)
    local jobs, cur = {}, nil
    for _, id in ipairs(ids) do
        local slots = Loot.GainSlots(id)
        if slots and not Queued(id) then
            if not cur or #cur.items + #slots > Loot.ITEMS_PER_RUN then
                cur = { items = {}, ids = {}, kind = kind }
                jobs[#jobs + 1] = cur
            end
            for _, s in ipairs(slots) do cur.items[#cur.items + 1] = { id, s } end
            cur.ids[#cur.ids + 1] = id
        end
    end
    for i, job in ipairs(jobs) do
        if front then table.insert(queue, i, job) else queue[#queue + 1] = job end
    end
    return #jobs
end
Loot.QueueItems = QueueItems

-- "Simulate this item": one computation for this item (both slots of a
-- pair), first in line. Never in combat; nothing is equipped.
function Loot.SimulateItem(itemId)
    local id = ItemId(itemId)
    if not ns.Sim then ns.Print(Loot.GAIN_WHY.nosim .. ".") return false, "nosim" end
    if InCombat() then ns.Print("Simulate this item waits until combat ends.") return false, "combat" end
    if not (id and Loot.GainSlots(id)) then return false, "slot" end
    if Queued(id) then return true, "queued" end
    QueueItems({ id }, "item", true)
    last.why = nil
    Changed("lootRun")
    Pump()
    return true
end

-- After a weights run: the items worth a simulation (the Loot page's upgrade
-- list: best estimates and unrated weapons first), worked out in the
-- background (the list walks every place for your level).
local function QueueBest()
    local UI = ns.LootUI
    if not (UI and UI.TopItems) then return end
    local kind = last.kindNext or "auto"
    -- Telling the page and starting the next run wait for the job to have
    -- left the queue (`done`): from inside its thread a redraw could yield.
    Data.Background("lootGainsTop", function()
        local ids = UI.TopItems(Loot.AUTO_ITEMS)
        -- A pause between the pick's last item read and the queueing (each id's slots read).
        Data.Step()
        if type(ids) == "table" and #ids > 0 then QueueItems(ids, kind) end
    end, nil, { done = function()
        Changed("lootRun")
        Pump()
    end })
end

-- "Run my gains" (kind "mine") and the automatic re-run (kind "auto"):
-- your weights and DPS, then the best candidates' own simulations.
function Loot.RunGains(kind)
    kind = kind or "mine"
    if not ns.Sim then
        if kind == "mine" then ns.Print(Loot.GAIN_WHY.nosim .. ".") end
        return false, "nosim"
    end
    if InCombat() then
        if kind == "mine" then ns.Print("Run my gains waits until combat ends.") end
        return false, "combat"
    end
    for i = #queue, 1, -1 do if queue[i].kind == "auto" or queue[i].kind == "mine" then table.remove(queue, i) end end
    last.kindNext, last.why = kind, nil
    queue[#queue + 1] = { weights = true, kind = kind, ids = {}, after = QueueBest }
    Changed("lootRun")
    Pump()
    return true
end

-- Drops what is queued and stops our run (computation only).
function Loot.StopGains()
    wipe(queue)
    if mine and ns.Sim then ns.Sim.Stop() end
    mine = nil
    Status("stopped")
end

function Loot.GainQueue() return queue, mine end

local function Ago(at)
    local ago = at and time() - at
    if not ago then return nil end
    if ago < 90 then return "just now" end
    if ago < 5400 then return floor(ago / 60 + 0.5) .. " min ago" end
    if ago < 129600 then return floor(ago / 3600 + 0.5) .. " h ago" end
    return floor(ago / 86400 + 0.5) .. " days ago"
end

-- The run-status line: { kind, text, progress } (kinds: nosim, running,
-- paused, busy, queued, refused, stopped, old, done, none).
function Loot.SimStatus()
    local Sim = ns.Sim
    if not Sim then return { kind = "nosim", text = Loot.GAIN_WHY.nosim } end
    local st = Sim.State()
    local waiting = 0
    for _, job in ipairs(queue) do waiting = waiting + math.max(1, #(job.ids or {})) end
    if mine then
        local n = #(mine.ids or {})
        local what = mine.weights and "your stat weights and DPS" or ("the gains of " .. n .. (n == 1 and " item" or " items"))
        local pct = floor((st.progress or 0) * 100 + 0.5)
        if st.paused then
            return { kind = "paused", progress = st.progress, text = "Simulating " .. what .. ": paused (combat), " .. pct .. "%" }
        end
        return { kind = "running", progress = st.progress, text = "Simulating " .. what .. ": " .. pct .. "%"
            .. (waiting > 0 and ("  ·  " .. waiting .. " more queued") or "") }
    end
    if st.running then
        return { kind = "busy", progress = st.progress, text = "The simulator is busy with another run"
            .. (waiting > 0 and (": your gains wait (" .. waiting .. " queued)") or "") }
    end
    if waiting > 0 then
        return { kind = "queued", text = waiting .. " queued: " .. (InCombat() and "starts when combat ends" or "starting") }
    end
    if last.why == "stopped" then return { kind = "stopped", text = "Stopped. Run my gains to start again." } end
    if last.why then
        return { kind = "refused", text = "Cannot simulate: " .. tostring(Loot.GAIN_WHY[last.why] or last.why) }
    end
    local fp, mv = Sim.Fingerprint(Loot.SimOpts())
    if not fp then
        return { kind = "refused", text = "Cannot simulate: " .. tostring(Loot.GAIN_WHY[mv] or mv or "unknown") }
    end
    local w = Sim.Weights(fp, mv)
    if not w then return { kind = "none", text = "No gains for this gear yet: Run my gains (computation only, never in combat)." } end
    if w.old then return { kind = "old", text = "Old model: these gains come from an older simulator. Run my gains to update them." } end
    local when = Ago(w.at)
    return { kind = "done", text = "Gains for what you wear" .. (when and (", simulated " .. when) or "")
        .. (Loot.RateBy() == "weights" and "  ·  rated by stat weights" or "")
        .. ((Loot.ModelRough()) and "  ·  rough model (your measured DPS differs)" or "") }
end

-- lootSimAuto: a gear change (not login, not a loading screen), out of
-- combat, after AUTO_DELAY, and only when this gear has no current results.
local function AutoCheck()
    -- Still pending: PLAYER_REGEN_ENABLED comes back here, or the first tick
    -- out of combat (the flag may outlast that event: pet, group).
    if InCombat() then waitCombat = true return end
    autoPending = false
    if Opt("lootSimAuto") == false or not ns.Sim then return end
    -- A run of ours already queued or going (Run now, a gear change): it is not replaced.
    if mine or #queue > 0 then return end
    local fp, mv = ns.Sim.Fingerprint(Loot.SimOpts())
    if not fp then return end
    local w = ns.Sim.Weights(fp, mv)
    if w and not w.old then return end
    Loot.RunGains("auto")
end
Loot.AutoCheck = AutoCheck

-- The first tick out of combat after something waited for it.
local function Tick()
    if not waitCombat or InCombat() then return end
    waitCombat = false
    if autoPending then AutoCheck() end
    Pump()
end

-- After login or a loading screen: once the quiet stretch is over (a later
-- loading screen moves it), the automatic check.
function Loot.LoginCheck()
    local wait = quietUntil - GetTime()
    if wait > 0 then
        if C_Timer and C_Timer.After then ns.After(math.min(wait, 1), Loot.LoginCheck) end
        return
    end
    AutoCheck()
end

local function GearChanged()
    if Opt("lootSimAuto") == false or not ns.Sim then return end
    if GetTime() < quietUntil or autoPending then return end
    autoPending = true
    if C_Timer and C_Timer.After then ns.After(Loot.AUTO_DELAY, AutoCheck) else AutoCheck() end
end
function Loot.AutoPending() return autoPending end

---------------------------------------------------------------------------
-- Item tooltips: the gain line (loot-gain, first in TALOD's block)
---------------------------------------------------------------------------
-- Notes joined by "  ·  " (g.note, Loot.GainWhy's two parts) as one tooltip line each, added to
-- list (Design TN-1: no line relies on the tooltip widening). prefix/suffix wrap each (a tone).
function Loot.NoteLines(list, text, prefix, suffix)
    if type(text) ~= "string" or text == "" then return list end
    local from = 1
    while true do
        local a, b = text:find("  \194\183  ", from, true)
        local part = text:sub(from, (a or 0) - 1)
        if part ~= "" then list[#list + 1] = (prefix or "") .. part .. (suffix or "") end
        if not a then break end
        from = b + 1
    end
    return list
end

-- The gain line's label: "Gain for you", or the main goal's name when it is not Damage
-- ("Survival for you", LootGoals).
-- No gain state is built for it (a tooltip asks): the fingerprint and the goal, both kept.
local GAIN_LABEL = {}
function Loot.GainLabel()
    local G, Sim = ns.LootGoals, ns.Sim
    if not (G and Sim) then return "Gain for you" end
    local fp = Sim.Fingerprint(Loot.SimOpts())
    local goal = fp and G.Main(fp) or "damage"
    if goal == "damage" then return "Gain for you" end
    local label = GAIN_LABEL[goal]
    if not label then label = G.Short(goal) .. " for you" GAIN_LABEL[goal] = label end
    return label
end

local function GainSection(t, id)
    if Opt("lootTipGain") == false or not Loot.GainSlots(id) then return end
    t.gainId = id
    local g, why = Loot.Gain(id)
    local label = Loot.GainLabel()
    if g == ns.UNKNOWN then
        t:Pair(label, "?", "unknown")
        t:More(tostring(Loot.GAIN_WHY[why] or why or "unknown"))
        return
    end
    local mark = Loot.GainMark(g)
    if mark then
        -- Partly unknown: the counted part and its mark, no error; why in the unknown tone and
        -- what the gain was measured against.
        t:Pair(label, g.nothingCounted and Style.TagText("?", "unknown")
            or (Style.ToneHex("t1") .. Loot.GainShort(g) .. "|r" .. Style.ToneHex("unknown") .. mark .. "|r"), "value")
        local nc, other = Loot.GainWhy(g)
        if nc then for _, m in ipairs(Loot.NoteLines({}, nc, Style.ToneHex("unknown"), "|r")) do t:More(m) end end
        if (g.swings or g.mph) and ns.LootGoals then t:More(ns.LootGoals.MeasureLine(g)) end
        if g.lighter and ns.LootGoals then t:More(ns.LootGoals.LighterLine(g)) end
        local wl = g.slot and GetInventoryItemLink and S.Call(GetInventoryItemLink, "player", g.slot) or nil
        if type(wl) == "string" then t:More("against " .. wl .. " (worn)") end
        local more = {}
        if g.est and not g.nothingCounted then more[#more + 1] = "estimate from your stat weights" end
        if g.damageOnly then more[#more + 1] = Loot.DAMAGE_ONLY end
        Loot.NoteLines(more, other)
        -- One line each (LB2-3): joined, they made one line wider than the tooltip.
        for _, m in ipairs(more) do t:More(m) end
        return
    end
    t:Pair(label, Loot.GainShort(g) .. ((not g.est and Num(g.err)) and string.format("  ± %.1f", g.err) or ""),
        Loot.GainTone(g) == "good" and "good" or "muted")
    local more = {}
    if (g.swings or g.mph) and ns.LootGoals then more[#more + 1] = ns.LootGoals.MeasureLine(g) end
    if g.lighter and ns.LootGoals then more[#more + 1] = ns.LootGoals.LighterLine(g) end
    if g.est then more[#more + 1] = "estimate from your stat weights" end
    if g.damageOnly then more[#more + 1] = Loot.DAMAGE_ONLY end
    Loot.NoteLines(more, g.note)
    local tn = Loot.GainTargetNote()
    if tn then more[#more + 1] = tn end
    -- Each note has its own line now, so this one always starts a line.
    local an, an2 = Loot.AssumesNote(g, true)
    if an then more[#more + 1] = an end
    if an2 then more[#more + 1] = an2 end
    if g.guessR and g.guessR.said then more[#more + 1] = g.guessR.said end
    for _, m in ipairs(more) do t:More(m) end
end
Loot.GainSection = GainSection
ns.Tooltip.AddItemSection("loot-gain", 5, GainSection)

-- A row tooltip's gain, once: after the item's own lines (t:Item), the long line only when the
-- item tooltip's gain section did not write it (switched off, the item still loading, the game's
-- item post-call not run).
function Loot.TipGainLine(t, id)
    if t.gainId == id then return end
    t:Line(Loot.GainLabel() .. ": " .. Loot.GainLong(Loot.Gain(id)))
end

---------------------------------------------------------------------------
-- The roll note: advice beside each of the game's
-- group loot roll frames, three lines (what the item is for you; by how much,
-- or why not; what it would replace) and a one-word suggestion. Advice only:
-- it never rolls, never clicks, highlights, moves, hides or pre-selects a roll
-- button, adds no button that rolls, and is never parented into the game's
-- frame. Its one control is the x (lootRollAdvice off). Each roll frame is
-- looked up guarded (absent: no note, no error); the note follows its frame
-- through a hooked OnHide and CANCEL_LOOT_ROLL, with no OnUpdate. Filled at
-- START_LOOT_ROLL and again when the gain lands.
---------------------------------------------------------------------------
local notes = {}                                      -- every note made, in order (Loot.RollNotes)
local readingOver, readingTimer = {}, {}              -- [rollId]: reading timed out / its timer's number
local readingSeq = 0
Loot.READING_MAX = 3                                  -- seconds a note may read before "?" and Your call
local noteOf = setmetatable({}, { __mode = "k" })     -- [roll frame] = its note
local hooked = setmetatable({}, { __mode = "k" })     -- roll frames whose OnHide we hooked (nothing written on the game's frame)
local NOTE_W, NOTE_MIN_H = 300, 72
Loot.ROLL_NOTE_W, Loot.ROLL_NOTE_MIN_H = NOTE_W, NOTE_MIN_H
local DOT = " \194\183 "

-- The note's words: two sets (ROLL_TEXT_V26, the default, and ROLL_TEXT_V28), swapped by the
-- one assignment below (Loot.ROLL_TEXT), nothing else. %s / %d are filled in where noted.
Loot.ROLL_TEXT_V26 = {
    -- line 1: the verdict
    upgrade = "Upgrade", upgradeAt = "Upgrade at level %d", upgradeEst = "Upgrade \194\183 estimate",
    notUpgrade = "Not an upgrade", same = "About the same", notForYou = "Not for you", notForYouYet = "Not for you yet",
    unknown = "Gain unknown", notMeasured = "Gain not measured", reading = "Reading the item", wishlist = "Wishlist",
    -- line 2: the figure's label, or why there is none
    bySim = "by your stats", byEst = "by your stats", measuring = "measuring\226\128\166", noise = "inside the noise",
    byFormula = "formula", sameFormula = "formula \194\183 under 0.5%",
    later = "by your stats \194\183 you are %d", wishUnknown = "by your stats \194\183 on your wishlist",
    statsUnknown = "stats not loaded yet", noFigure = "this version has no gain figure",
    wornUnknown = "your worn item is not loaded yet", hidden = "the game hides this item",
    wornFailed = "your worn item could not be read",
    -- an effect the gain does not count (the list cell's "+?"): line 1, then line 2's reason
    partly = "Gain partly unknown", procNC = "its proc is not counted", useNC = "its use effect is not counted",
    setNC = "its set bonus is not counted", wornNC = "your worn item's proc is not counted",
    bothNC = "both items' effects are not counted", ruleNC = "an unconfirmed rule can flip it",
    targetNC = "the target's level can flip it", classicNC = "Classic stats used (Forever's may differ)",
    -- line 2 holds 35 characters: one short form for both
    partialNC = "its stats haven't loaded yet", statsNC = "its stats haven't loaded yet",
    healingNote = "its healing bonus counted as 1/3 spell damage",
    ratingNC = "spell rating at an assumed rate",
    -- line 2 is narrow: the short form (the hover and the gain's notes say the rest)
    unreleasedNC = "may not be in the game yet",
    wornUseNC = "your worn item's use effect is not counted",
    pendingNC = "its effect is not loaded yet", wornPendingNC = "your worn item's effect is not loaded yet",
    unreadNC = "its effect can't be read", wornUnreadNC = "your worn item's effect can't be read",
    twoHand = "you would give up your two-hander", oldModel = "measured by an older version",
    usableUnknown = "whether you can use it is not known",
    uniqueWorn = "%s \194\183 unique, you already wear one", uniqueMaybe = "may be unique: you already wear one",
    uniqueShort = "unique, you already wear one",
    wornStatNC = "one of your worn item's stats is not counted",
    wornEffectNC = "your worn item's effect is not counted",
    equipNC = "its equip effect is not counted", statNC = "one of its stats is not counted",
    -- line 2 when not for you: a sentence (%s the game's name of its kind, %d levels)
    cannotWear = "%s: you cannot wear it.", cannotUse = "%s: your class cannot use them.",
    levelTooHigh = "Requires level %d: you are %d.", cannotAny = "Your class cannot use it.",
    -- line 3
    instead = "instead of", empty = "an empty slot", bop = "binds when picked up", boe = "binds on equip",
    sells = "sells about %s", vendorOnBop = false,
    -- the suggestion; either = the two parts of "Greed or pass" (gold, then t3)
    need = "Need", greed = "Greed", either = { "Greed", " or pass" }, call = "Your call",
}
Loot.ROLL_TEXT_V28 = {
    upgrade = "Upgrade", upgradeAt = "Upgrade at level %d", upgradeEst = "Upgrade \194\183 estimate",
    notUpgrade = "Not an upgrade", same = "About the same", notForYou = "Not for you", notForYouYet = "Not for you yet",
    unknown = "Gain unknown", notMeasured = "Gain not measured", reading = "Reading the item", wishlist = "Wishlist",
    bySim = "simulated", byEst = "estimate", measuring = "estimate \194\183 measuring\226\128\166", noise = "inside the noise",
    byFormula = "formula", sameFormula = "formula \194\183 under 0.5%",
    later = "simulated \194\183 you are %d", wishUnknown = "not measured \194\183 on your wishlist",
    statsUnknown = "stats not loaded yet", noFigure = "this version has no gain figure",
    wornUnknown = "your worn item is not loaded yet", hidden = "the game hides this item",
    wornFailed = "your worn item could not be read",
    -- an effect the gain does not count (the list cell's "+?"): line 1, then line 2's reason
    partly = "Gain partly unknown", procNC = "its proc is not counted", useNC = "its use effect is not counted",
    setNC = "its set bonus is not counted", wornNC = "your worn item's proc is not counted",
    bothNC = "both items' effects are not counted", ruleNC = "an unconfirmed rule can flip it",
    targetNC = "the target's level can flip it", classicNC = "Classic stats used (Forever's may differ)",
    -- line 2 holds 35 characters: one short form for both
    partialNC = "its stats haven't loaded yet", statsNC = "its stats haven't loaded yet",
    healingNote = "its healing bonus counted as 1/3 spell damage",
    ratingNC = "spell rating at an assumed rate",
    -- the classic note's line 2 is narrow: the short form
    unreleasedNC = "may not be in the game yet",
    wornUseNC = "your worn item's use effect is not counted",
    pendingNC = "its effect is not loaded yet", wornPendingNC = "your worn item's effect is not loaded yet",
    unreadNC = "its effect can't be read", wornUnreadNC = "your worn item's effect can't be read",
    twoHand = "you would give up your two-hander", oldModel = "measured by an older version",
    usableUnknown = "whether you can use it is not known",
    uniqueWorn = "%s \194\183 unique, you already wear one", uniqueMaybe = "may be unique: you already wear one",
    uniqueShort = "unique, you already wear one",
    wornStatNC = "one of your worn item's stats is not counted",
    wornEffectNC = "your worn item's effect is not counted",
    equipNC = "its equip effect is not counted", statNC = "one of its stats is not counted",
    -- "<what it is> · <why not>" (%s the game's name of its kind, then the class in the plural)
    cannotWear = "%s \194\183 not for %s", cannotUse = "%s \194\183 not for %s",
    levelTooHigh = "Level %d \194\183 you are %d", cannotAny = "not for %s",
    instead = "instead of", empty = "an empty slot", bop = "binds when picked up", boe = "binds on equip",
    sells = "sells about %s", vendorOnBop = "vendor %s",
    need = "Need", greed = "Greed", either = { "Greed", " or pass" }, call = "Your call",
}
Loot.ROLL_TEXT = Loot.ROLL_TEXT_V26
-- Line 2 of a gain with uncertain parts: every part's words when they fit (Loot.LINE2_MAX), else the most
-- uncertain one and how many more ("+1").
Loot.LINE2_MAX = 35
function Loot.PartsLine(g)
    local W = function(k) return Loot.ROLL_TEXT[k] end
    local first = W((g.effectKind or "proc") .. "NC")
    if type(g.parts) ~= "table" or #g.parts < 2 then return first end
    local words = {}
    for _, p in ipairs(g.parts) do words[#words + 1] = W(p .. "NC") end
    local all = table.concat(words, ", ")
    if #all <= Loot.LINE2_MAX then return all end
    return first .. " +" .. (#g.parts - 1)
end
-- The gain's note and hover for a spell rating counted at an assumed rate, by the stat converted.
Loot.RATING_GUESS = { hit = "spell hit rating counted at an assumed rate", crit = "spell crit rating counted at an assumed rate" }
local function W(key) return Loot.ROLL_TEXT[key] end

-- Why a gain is partly unknown, in the roll note's words: the new item's effect by its
-- kind ("can't be read" when the game could not say it), the worn item's by its kind ("can't be
-- read" when it could not be read: never a proc it never read), both, or an effect not loaded
-- yet; nil when nothing is left out.
local WORN_KIND = { use = "wornUseNC", stat = "wornStatNC", equip = "wornEffectNC", proc = "wornNC" }
local function NewReason(g)
    -- Several uncertain parts (Sim.EffectExtra): every part's words that fit (Loot.PartsLine).
    if type(g.parts) == "table" and #g.parts >= 2 then return Loot.PartsLine(g) end
    return g.effectText or W((g.effectKind or "proc") .. "NC") or W("procNC")
end
local function WornReason(g)
    if g.wornUnread then return W("wornUnreadNC") end
    return g.wornText or W(WORN_KIND[g.wornKind or "proc"] or "wornEffectNC")
end
function Loot.EffectReason(g)
    if type(g) ~= "table" or g == ns.UNKNOWN then return nil end
    local gr = g.guessR
    if gr and gr.lead and gr.lead[1] then return gr.lead[1] end
    if g.effect and g.wornEffect then return W("bothNC") end
    if g.effect then return NewReason(g) end
    if g.wornEffect then return WornReason(g) end
    if gr and gr.rest and gr.rest[1] then return gr.rest[1] end
    if g.ruleFlip then return W("ruleNC") end
    if g.targetFlip then return W("targetNC") end
    if g.effectPending == "worn" then return W("wornPendingNC") end
    if g.effectPending then return W("pendingNC") end
    return nil
end

-- Every reason a gain is partly unknown, most first (line 2 of the roll note names the first,
-- its hover lists them all): unread talents and a guessed spec (they change the whole
-- rotation), the new item's effect or stat, your worn item's, the setup's other guesses
-- (Sim.GUESS_BY_RANK), an effect not loaded yet. A new list each call (hovers, the roll note).
function Loot.GainReasons(g)
    local out = {}
    if type(g) ~= "table" or g == ns.UNKNOWN then return out end
    local gr = g.guessR or {}
    for _, r in ipairs(gr.lead or {}) do out[#out + 1] = r end
    if g.effect then out[#out + 1] = NewReason(g) end
    if g.wornEffect then out[#out + 1] = WornReason(g) end
    for _, r in ipairs(gr.rest or {}) do out[#out + 1] = r end
    if g.ruleFlip then out[#out + 1] = W("ruleNC") end
    if g.targetFlip then out[#out + 1] = W("targetNC") end
    if g.effectPending == "worn" then out[#out + 1] = W("wornPendingNC")
    elseif g.effectPending then out[#out + 1] = W("pendingNC") end
    return out
end

-- The gain on a wishlist drop alert: "upgrade +2.0%" for a firm upgrade only; partly unknown
-- says so with its figure and mark (never "upgrade"); nil for no gain or an unknown one.
function Loot.AlertGain(g)
    if type(g) == "table" and g.nothingCounted then return W("partly"):lower() end
    local class = Loot.GainClass(g)
    if class == "up" then return "upgrade " .. Loot.GainFigure(g) end
    if class == "partly" then return W("partly"):lower() .. " " .. Loot.GainFigure(g) end
    return nil
end

-- The game's group loot roll frame showing rollId, or nil. Classic Era: GroupLootFrame1..4.
-- Forever / Mainline: the frames GroupLootContainer holds (its own list, else its children with
-- that rollID), else GroupLootFrame1..4 [VERIFY the container's field and names on Forever].
-- Every read guarded: a frame that is not one, a hidden or secret value, an error: not this one.
local function IsRollFrame(f, rollId)
    if type(f) ~= "table" or type(f.IsShown) ~= "function" then return false end
    local ok, shown = pcall(f.IsShown, f)
    if not (ok and shown) then return false end
    local okId, id = pcall(function() return f.rollID end)
    return okId and S.Value(id) == rollId
end
local function RollFrame(rollId)
    local c = rawget(_G, "GroupLootContainer")
    if type(c) == "table" then
        local okL, list = pcall(function() return c.rollFrames end)
        if okL and type(list) == "table" then
            for _, f in pairs(list) do if IsRollFrame(f, rollId) then return f end end
        end
        if type(c.GetChildren) == "function" then
            local kids = { pcall(c.GetChildren, c) }
            if kids[1] then
                for i = 2, #kids do if IsRollFrame(kids[i], rollId) then return kids[i] end end
            end
        end
    end
    for i = 1, (NUM_GROUP_LOOT_FRAMES or 4) do
        local f = rawget(_G, "GroupLootFrame" .. i)
        if IsRollFrame(f, rollId) then return f end
    end
    return nil
end
Loot.RollFrame = RollFrame

local function NoteOff()
    local d = ns.DB and ns.DB()
    if type(d) ~= "table" then return end
    d.lootRollAdvice = false
    for _, n in ipairs(notes) do n:Hide() end
    ns.Print("roll notes off. Settings › Loot turns them back on.")
end

-- The note's tooltip for results an older version measured: the control that measures again,
-- by its label on the Loot page's run strip (shown there while "Re-run my gains when my gear
-- changes" is off); with it on, the gains are measured again by themselves.
Loot.ROLL_REMEASURE = "To measure again: \"Run now\" on the Loot page."
Loot.ROLL_REMEASURE_AUTO = "Measured again by itself, out of combat."
-- Only this item's own simulation is older (your weights are current): the item pane's button.
Loot.ROLL_REMEASURE_ITEM = "To measure again: \"Simulate\" in the item's pane on the Loot page."

-- Which of those lines is true now. An older version's weights are measured again by the
-- automatic check after login (Loot.LoginCheck: no gear change needed) unless it is switched
-- off; an item's own older simulation is not part of that run.
function Loot.RemeasureLine()
    local Sm = ns.Sim
    local fp, mv
    if Sm and Sm.Fingerprint then fp, mv = Sm.Fingerprint(Loot.SimOpts()) end
    local w = fp and Sm.Weights and Sm.Weights(fp, mv) or nil
    if w and not w.old then return Loot.ROLL_REMEASURE_ITEM end
    if Opt("lootSimAuto") == false then return Loot.ROLL_REMEASURE end
    return Loot.ROLL_REMEASURE_AUTO
end

-- The old wording for an item whose gain is not known (other callers).
Loot.UNKNOWN_CALL = "stats not loaded: your call"
Loot.UNKNOWN_CALL_NOSIM = "gain not known: your call"

-- The game's name of the item's kind ("Two-Handed Maces", "Plate"), or nil.
local function KindName(it)
    if type(it) ~= "table" or not (it.class and it.subclass) then return nil end
    local fn = (C_Item and C_Item.GetItemSubClassInfo) or GetItemSubClassInfo
    local name = fn and S.Call(fn, it.class, it.subclass)
    return type(name) == "string" and name ~= "" and name or nil
end

-- Your class's name in the plural ("Rogues"), or nil.
local function ClassPlural()
    local name = S.Call(UnitClass, "player")
    if type(name) ~= "string" or name == "" then return nil end
    return name .. "s"
end

-- "1g 80s" (plain coins text), or nil.
local function Price(copper)
    if type(copper) ~= "number" or copper <= 0 then return nil end
    return ns.Money and ns.Money(copper) or tostring(copper)
end

-- The worn item the gain is measured against: { link } or { empty = true } or { unknown = true };
-- nil when there is no single slot to name (a pair with no gain worked out).
local function WornFor(id, g)
    local slots = Loot.GainSlots(id)
    local slot = type(g) == "table" and g.slot or nil
    if not slot and slots and #slots == 1 then slot = slots[1] end
    -- Two slots and no gain to say which: the worn item is not known (which = the slot is unknown,
    -- not unreadable); one of them whose read failed or came back secret: could not be read.
    if not slot then
        if not slots then return nil end
        for _, s2 in ipairs(slots) do
            local ok, raw = false, nil
            if GetInventoryItemLink then ok, raw = pcall(GetInventoryItemLink, "player", s2) end
            if not ok or (type(raw) ~= "nil" and not S.IsReadable(raw)) then return { unknown = true, failed = true } end
        end
        return { unknown = true, which = true }
    end
    if not GetInventoryItemLink then return { unknown = true, failed = true } end
    local ok, raw = pcall(GetInventoryItemLink, "player", slot)
    if not ok then return { unknown = true, failed = true } end
    if type(raw) ~= "nil" and not S.IsReadable(raw) then return { unknown = true, failed = true } end
    local link = raw
    -- The off-hand slot is empty because you hold a two-hander: that is what it would replace.
    if type(link) ~= "string" and slot == 17 and HoldsTwoHand() then link = S.Call(GetInventoryItemLink, "player", 16) end
    if type(link) ~= "string" then return { empty = true } end
    local wid = ItemId(link)
    local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local name = wid and info and S.Call(info, link)
    if wid and (type(name) ~= "string" or name == "") and not link:find("|h%[.+%]|h") then return { unknown = true } end
    return { link = link, id = wid }
end

-- The advice for a roll (its rules in order, first match wins), or nil when it is no gear:
-- { state = need | greed | either | call | reading,     the suggestion (the left edge's colour)
--   verdict = { key, text, tone }, wished,             line 1
--   figure = { text, tone } | tag = "?", label, err, measuring, reason,   line 2
--   instead = { link | empty | unknown }, bind,         line 3
--   id, link, bop, g }
function Loot.RollAdvice(rollId)
    local link, hidden = nil, false
    if GetLootRollItemLink then link, hidden = S.Call(GetLootRollItemLink, rollId) end
    if hidden then
        return { state = "call", verdict = { key = "unknown", text = W("unknown"), tone = "unknown" }, tag = "?",
            label = W("hidden"), instead = { unknown = true } }
    end
    local id = ItemId(link)
    if not id or not Loot.GainSlots(id) then return nil end
    local bop, canNeed, reasonNeed
    if GetLootRollItemInfo then
        local r = { S.CallMulti(9, GetLootRollItemInfo, rollId) }
        bop, canNeed, reasonNeed = r[5], r[6], r[9]
    end
    local a = { id = id, link = link, bop = bop == true, boe = bop == false }
    local wished = Loot.Wish and Loot.Wish(id) ~= nil or false
    a.wished = wished
    local usable = Loot.Usable and Loot.Usable(id)
    if canNeed == false and reasonNeed == 1 then usable = false end
    -- The game lets you Need it: it is one you can use (Need is greyed out otherwise).
    if usable == nil and canNeed == true then usable = true end
    local it = Loot.Item and Loot.Item(id)
    local lvl = S.Call(UnitLevel, "player")
    lvl = type(lvl) == "number" and lvl or nil
    local req = type(it) == "table" and it.reqLevel or nil
    local tooHigh = req and lvl and req > lvl + 2
    local later = req and lvl and req > lvl and not tooHigh
    -- By its link when it carries a random bonus: the roll is of one item, with the bonus it dropped with.
    local g, why = Loot.Gain(ns.Sim and ns.Sim.LinkSuffix and ns.Sim.LinkSuffix(link) and link or id)
    local known = g ~= ns.UNKNOWN and type(g) == "table" and Num(g.pct) and true or false
    -- Stats known, but the client cannot say the item's effect (or the worn one's) before it
    -- has loaded it: reading (asked for; GET_ITEM_INFO_RECEIVED fills the note in), and after
    -- Loot.READING_MAX the gain is unknown, never a figure that may leave a proc out.
    -- The same while the client has not loaded the rolled item at all (its generated row may
    -- miss what the game says of it): reading, never a firm answer from the row alone.
    local Sm = ns.Sim
    -- Whether you can use it is not known: no firm answer (the wishlist still says Need).
    if known and usable == nil then known, why = false, "usable" end
    if known and (g.effectPending or (Sm and Sm.ClientHas and not Sm.ClientHas(id))) then
        known, why = false, "loading"
        if Sm and Sm.RequestItem then Sm.RequestItem(id) end
    end
    a.g = known and g or nil
    -- A goal other than Damage is named on the verdict ("Upgrade for Survival", LootGoals).
    local goalWord = known and type(g) == "table" and g.goal and ns.LootGoals and (" for " .. ns.LootGoals.Short(g.goal)) or nil
    local function Verdict(key, text, tone)
        if goalWord and (key == "up" or key == "down" or key == "same") then text = text .. goalWord end
        a.verdict = { key = key, text = text, tone = tone }
    end

    -- 2. Not usable by you (class, armour, weapon skill) or over 2 levels above you: no gain needed.
    -- A unique one you already wear is the same: the game will not let you wear a second.
    local uniqueWorn = why == "unique"
    if usable == false or tooHigh or uniqueWorn then
        if uniqueWorn and usable ~= false and not tooHigh then
            Verdict("none", W("notForYou"), "t2")
            local loc = type(it) == "table" and it.slot or nil
            if not loc then
                local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
                loc = select(4, S.CallMulti(4, instant, id))
            end
            local kind = (loc == "INVTYPE_FINGER" and "Ring") or (loc == "INVTYPE_TRINKET" and "Trinket") or KindName(it) or "Item"
            a.reason = string.format(W("uniqueWorn"), kind)
            a.reasonShort = W("uniqueShort")
        elseif tooHigh and usable ~= false then
            Verdict("none", W("notForYouYet"), "t2")
            a.reason = string.format(W("levelTooHigh"), req, lvl)
        else
            Verdict("none", W("notForYou"), "t2")
            local kind, cls = KindName(it), ClassPlural()
            local armour = type(it) == "table" and it.class == 4
            if kind then
                a.reason = string.format(armour and W("cannotWear") or W("cannotUse"), kind, cls or "you")
            else
                a.reason = string.format(W("cannotAny"), cls or "you")
            end
        end
        -- Line 3: the bind and what it sells for.
        local vendor
        if ns.Market and ns.Market.ItemInfo then vendor = select(4, ns.Market.ItemInfo(id)) end
        -- The Auction House: the last price seen there (Prices), else the vendor's.
        local pe = ns.Prices and ns.Prices.Entry and ns.Prices.Entry(id)
        local ah = type(pe) == "table" and Num(pe.p) and pe.p or nil
        if a.bop then
            local vp = W("vendorOnBop") and Price(vendor)
            a.bind = W("bop") .. (vp and (DOT .. string.format(W("vendorOnBop"), vp)) or "")
            a.state = "either"
        else
            local p = Price(ah) or Price(vendor)
            a.bind = (bop == false and W("boe") or nil)
            if p then a.bind = (a.bind and (a.bind .. DOT) or "") .. string.format(W("sells"), p) end
            a.state = "greed"
        end
        return a
    end
    -- Line 3 for a usable item: what it would replace.
    a.instead = WornFor(id, a.g)
    -- The worn item not readable: a gain measured against it is not a known gain (no figure,
    -- no Upgrade): Gain unknown, whatever the gain says.
    local unreadable = a.instead and a.instead.unknown and not a.instead.which or false
    if unreadable and why ~= "loading" then known, a.g = false, nil end
    -- 1. Not readable yet: reading (then ? and Your call, when it never comes: Loot.READING_MAX).
    if why == "loading" and not readingOver[rollId] then
        Verdict("reading", W("reading"), "t3")
        a.state, a.instead = "reading", nil
        return a
    end
    -- 4. The new item or your worn item has an effect the gain does not count: never a firm
    -- answer (no threshold lifts it), the counted part with its mark, why, and Your call.
    if known and (Loot.GainClass(g) == "partly" or g.nothingCounted) then
        local p = g.pct
        local t = string.format("%+.1f%%", p):gsub("^%-", "\226\136\146")
        local APPROX_R = Style.Approx()
        if g.same or math.abs(p) < 0.05 then t = APPROX_R .. " same" elseif g.est then t = APPROX_R .. " " .. t end
        local mark = Loot.GainMark(g, true)
        if g.nothingCounted then a.tag = "?" else a.figure = { text = t, tone = "t1", mark = mark } end
        -- Every reason, most first (Loot.GainReasons): line 2 names the first, the hover lists them all.
        a.reasons = Loot.GainReasons(g)
        a.label = Loot.EffectReason(g)
        a.partial = true
        Verdict("partly", W("partly"), "unknown")
    -- The figure and its label (line 2), the verdict that goes with it (line 1).
    elseif known then
        local p = g.pct
        local t = string.format("%+.1f%%", p):gsub("^%-", "\226\136\146")
        local err = Num(g.err) and not g.est and string.format("\194\177 %.1f", g.err) or nil
        local APPROX_R = Style.Approx()
        if g.same or math.abs(p) < 0.05 then
            a.figure, a.label, a.err = { text = APPROX_R .. " same", tone = "t2" }, g.source == "formula" and W("sameFormula") or W("noise"), err
            if g.lighter then a.label = a.label .. " \194\183 lighter armor" end
            Verdict("same", W("same"), "t2")
        elseif g.est then
            a.figure = { text = APPROX_R .. " " .. t, tone = "t1" }
            local Sm = ns.Sim
            local st = Sm and Sm.State and Sm.State() or nil
            if st and st.running then a.label, a.measuring = W("measuring"), st.progress or 0 else a.label = W("byEst") end
            if p > 0 then Verdict("up", later and string.format(W("upgradeAt"), req) or W("upgradeEst"), "good")
            else Verdict("down", W("notUpgrade"), "bad") end
        else
            a.figure = { text = t, tone = later and "t1" or (p > 0 and "good" or "bad") }
            a.label = later and string.format(W("later"), lvl) or (g.source == "formula" and W("byFormula")) or W("bySim")
            if g.lighter then a.label = a.label .. " \194\183 lighter armor" end
            a.err = err
            if p > 0 then Verdict("up", later and string.format(W("upgradeAt"), req) or W("upgrade"), "good")
            else Verdict("down", W("notUpgrade"), "bad") end
        end
    else
        a.tag = "?"
        local noSim = not ns.Sim
        Verdict("unknown", noSim and W("notMeasured") or W("unknown"), "unknown")
        a.label = wished and W("wishUnknown") or (noSim and W("noFigure")) or (why == "twoHand" and W("twoHand"))
            or (why == "old" and W("oldModel")) or (why == "usable" and W("usableUnknown"))
            or (why == "uniqueUnknown" and W("uniqueMaybe"))
            or (why ~= "loading" and why ~= "worn" and Loot.GAIN_WHY[why]) or W("statsUnknown")
        a.old = why == "old" or nil
    end
    -- The worn item not readable: the gain cannot be told against it.
    local wornUnknown = unreadable
    if wornUnknown and ns.Sim then a.label = a.instead.failed and W("wornFailed") or W("wornUnknown") end
    -- 3. On the wishlist and usable now or within 2 levels: Need (worse than worn: Greed).
    if wished then
        -- Partly unknown: Need all the same (the counted part alone cannot say it is worse).
        a.state = (known and not a.partial and g.pct < 0 and not g.same) and "greed" or "need"
        return a
    end
    -- 4. An effect not counted: your call.
    if a.partial then a.state = "call" return a end
    -- 5. Gain unknown (or the worn item unreadable): your call.
    if not known or wornUnknown then a.state = "call" return a end
    -- 4. Above the noise or a positive estimate: Need. 6. Worse or the same: Greed.
    a.state = Loot.GainClass(g) == "up" and "need" or "greed"
    return a
end

-- The stat changes the roll note's hover lists: { { label, delta } } in label order, or {}.
local function StatChanges(a)
    local Sm = ns.Sim
    if not (Sm and Sm.ItemStats) then return {} end
    local new = Sm.ItemStats(a.id)
    local old = {}
    if a.instead and a.instead.link then
        old = Sm.ItemStats(a.instead.id, a.instead.link)
        if type(old) ~= "table" then return {} end
    elseif not (a.instead and a.instead.empty) then
        return {}
    end
    if type(new) ~= "table" then return {} end
    local out = {}
    for key, label in pairs(Loot.STAT_LABELS) do
        local d = (Num(new[key]) and new[key] or 0) - (Num(old[key]) and old[key] or 0)
        if math.abs(d) > 1e-9 then out[#out + 1] = { label = label, d = d } end
    end
    table.sort(out, function(x, y) return x.label < y.label end)
    return out
end

-- The roll note's hover: the item's name in its quality colour; what it is measured
-- against (muted); under the TALOD header one Gain pair and its reason, the stats that change,
-- where it drops and what it sells for, the bind line; the muted how-to for results an older
-- version measured; last, "Advice only". Built here, not from the game's item tooltip, so the
-- item tooltip's own TALOD lines (its gain, Sell junk) are not added a second time.
function Loot.RollHover(owner, a)
    if type(a) ~= "table" or not a.id then return end
    local t = ns.Tooltip.Open(owner, owner.flipped and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
    local colour = type(a.link) == "string" and a.link:match("^(|c%x%x%x%x%x%x%x%x)") or nil
    local name = Loot.ItemName(a.id) or (type(a.link) == "string" and a.link:match("%[(.-)%]")) or "?"
    t:Title(colour and (colour .. name .. "|r") or name)
    local w = a.instead
    if w and w.link then
        local wn = (w.id and Loot.ItemName(w.id)) or w.link:match("%[(.-)%]") or "?"
        t:Line("against " .. wn .. " (worn)", "muted")
    elseif w and w.empty then
        t:Line("against " .. W("empty"), "muted")
    end
    t:Line(ns.TITLE, "accent", false)
    local g = a.g
    -- Not for you: the verdict and why, where Gain sits in the other notes.
    if a.reason then
        t:Pair(a.verdict and a.verdict.text or W("notForYou"), a.reasonShort or a.reason, "muted", "label")
    end
    if a.figure then
        t:Pair("Gain", a.figure.text .. (a.figure.mark or "") .. (a.err and ("  " .. a.err) or ""),
            a.figure.tone == "good" and "good" or a.figure.tone == "bad" and "bad" or "value")
    elseif not a.reason then
        t:Pair("Gain", "?", "unknown")
    end
    if not a.reason and a.label then t:More(a.label, (a.tag or a.partial) and "unknown" or "muted") end
    -- The other reasons the gain is partly unknown (line 2 names the first), most first.
    if a.reasons then for i = 2, #a.reasons do t:More(a.reasons[i], "unknown") end end
    -- One line per note part: the joined note is one long line that would widen the whole tooltip.
    if g and g.note and not a.partial then
        for part in (g.note .. "  \194\183  "):gmatch("(.-)  \194\183  ") do
            if part ~= "" then t:More(part) end
        end
    end
    -- The condition every gain is rated under (the target): said here and in the item detail only.
    if g and g.guessR and g.guessR.said then t:More(g.guessR.said, "muted") end
    if g and Loot.GainTargetNote() then t:More(Loot.GainTargetNote(), "muted") end
    local an, an2
    if g then an, an2 = Loot.AssumesNote(g, true) end
    if an then t:More(an, "muted") end
    if an2 then t:More(an2, "muted") end
    local sk = g and Loot.SkillMarkText(g)
    if sk then t:More(sk, "muted") end
    for _, c in ipairs(StatChanges(a)) do
        local v = (c.d == math.floor(c.d)) and string.format("%+d", c.d) or string.format("%+.1f", c.d)
        t:Pair(c.label, (v:gsub("^%-", "\226\136\146")), c.d > 0 and "good" or "bad")
    end
    if Loot.SourceLines then pcall(Loot.SourceLines, t, a.id) end
    local vendor
    if ns.Market and ns.Market.ItemInfo then vendor = select(4, ns.Market.ItemInfo(a.id)) end
    local pe = ns.Prices and ns.Prices.Entry and ns.Prices.Entry(a.id)
    local ah = not a.bop and type(pe) == "table" and Num(pe.p) and pe.p or nil
    if ah then
        t:Pair("Sells", (Price(math.floor(ah * 0.95)) or "?") .. " on the Auction House", "value")
        if Price(vendor) then t:More("vendor " .. Price(vendor)) end
    elseif Price(vendor) then
        t:Pair("Sells", "vendor " .. Price(vendor), "muted")
    end
    if a.bop then t:Line("Binds when picked up", "text") elseif a.boe then t:Line("Binds when equipped", "text") end
    -- An older version's results: how they are measured again.
    if a.old then t:Line(Loot.RemeasureLine(), "muted") end
    t:Note("Advice only. You roll with the game's buttons.")
    t:Show()
    return t
end

-- The suggestion's words and colours: { text, tone } and, for "either", the second part.
local SUGGEST_TONE = { need = "good", greed = "brass", either = "brass", call = "unknown" }
local EDGE = { need = "good", greed = "brass", either = "brass" }
local function SuggestText(state)
    if state == "either" then
        local e = W("either")
        return Style.ToneHex("brass") .. tostring(e[1]):upper() .. "|r" .. Style.ToneHex("t3") .. tostring(e[2]):upper() .. "|r"
    end
    local key = state == "call" and "call" or state
    local w = W(key)
    if type(w) ~= "string" then return "" end
    return Style.ToneHex(SUGGEST_TONE[state] or "t2") .. w:upper() .. "|r"
end
Loot.RollSuggestText = SuggestText

-- The verdict's glyph: the ledger face's characters, the classic face's game textures.
-- Not for you: the game's fonts have no U+2298 (it drew as a box); U+00D8 is the nearest shape they carry.
local GLYPH = { up = "\226\150\178", down = "\226\150\188", same = "=", none = "\195\152", unknown = "?", partly = "?",
    reading = "\226\128\166" }
local GLYPH_TEX = { up = "Interface\\ChatFrame\\UI-ChatIcon-ScrollUp-Up", down = "Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up",
    none = "Interface\\Buttons\\UI-GroupLoot-Pass-Up" }
local function VerdictGlyph(key)
    if Style.Look and Style.Look() == "classic" and GLYPH_TEX[key] then return "|T" .. GLYPH_TEX[key] .. ":10:10|t" end
    return GLYPH[key] or ""
end

-- The note's lines as text (tests and the old callers): line 1, line 2, line 3.
function Loot.RollNoteText(rollId)
    local a = Loot.RollAdvice(rollId)
    if not a then return nil end
    local l1 = (a.verdict and (VerdictGlyph(a.verdict.key) .. " " .. a.verdict.text) or "") .. (a.wished and ("  \226\152\133 " .. W("wishlist")) or "")
    local l2 = a.reason or ((a.figure and a.figure.text or a.tag or "") .. (a.label and ("  " .. a.label) or "") .. (a.err and ("  " .. a.err) or ""))
    return l1, l2
end

local function Truncate(fs, width)
    if fs.SetWidth then fs:SetWidth(width) end
    if fs.SetWordWrap then fs:SetWordWrap(false) end
    if fs.SetMaxLines then fs:SetMaxLines(1) end
end

local function NoteFrame(f)
    local n = noteOf[f]
    if n then return n end
    local C = Style.COLORS
    n = CreateFrame("Frame", ns.FRAME .. "RollNote" .. (#notes + 1), UIParent)
    n:SetSize(NOTE_W, NOTE_MIN_H)
    Style.Surface(n, "hud")
    -- The left edge: 3 wide, the suggestion's colour; "Greed or pass" gold over t4 (two halves).
    n.edge = Style.Texture(n, "ARTWORK", C.good)
    n.edge:SetPoint("TOPLEFT", 1, -1)
    n.edge:SetPoint("BOTTOMLEFT", 1, 1)
    n.edge:SetWidth(3)
    n.edgeLow = Style.Texture(n, "ARTWORK", C.t4 or C.good)
    n.edgeLow:SetPoint("BOTTOMLEFT", 1, 1)
    n.edgeLow:SetWidth(3)
    n.edgeLow:Hide()
    -- Line 1 (14 high, 6 from the top): the glyph and the verdict, label caps; the wishlist badge.
    n.glyph = Style.Text(n, "label")
    n.glyph:SetPoint("TOPLEFT", 13, -6)
    n.glyph:SetWidth(10)
    n.glyph:SetHeight(14)
    n.verdict = Style.Text(n, "label")
    n.verdict:SetPoint("TOPLEFT", 13 + 10 + 4, -6)
    n.verdict:SetHeight(14)
    n.badge = CreateFrame("Frame", nil, n)
    n.badge:SetHeight(13)
    n.badge:SetPoint("LEFT", n.verdict, "RIGHT", 6, 0)
    n.badge.bg = Style.Texture(n.badge, "BACKGROUND", C.accent)
    n.badge.bg:SetAlpha(0.14)
    n.badge.bg:SetAllPoints()
    n.badge.edges = Style.Border(n.badge, C.accent)
    n.badge:SetBorderColor(C.accent[1], C.accent[2], C.accent[3], 0.6)
    n.badge.star = Style.Glyph(n.badge, "star", 9, "accentHi")
    n.badge.star:SetPoint("LEFT", 4, 0)
    n.badge.text = Style.TextAt(n.badge, "label", 10)
    n.badge.text:SetTextColor(C.accentHi[1], C.accentHi[2], C.accentHi[3])
    n.badge.text:SetPoint("LEFT", 15, 0)
    n.badge:Hide()
    -- Line 2: the figure (22, tabular) and its label and error, or the reason.
    n.figure = Style.TextAt(n, "figure", 22)
    n.figure:SetPoint("LEFT", n, "LEFT", 13, 1)
    n.tag = Style.Tag(n, { brightUnknown = true })
    n.tag:SetPoint("LEFT", n, "LEFT", 13, 1)
    n.label = Style.Text(n, "meta")
    n.meter = Style.Meter(n, 4)
    n.meter:SetWidth(46)
    n.meter:Hide()
    n.err = Style.Text(n, "meta")
    n.reason = Style.Text(n, "meta")
    n.reason:SetPoint("LEFT", n, "LEFT", 13, 1)
    Truncate(n.reason, NOTE_W - 13 - 8)
    -- Line 3 (16 high, 6 from the bottom): instead of + icon + the worn item; the suggestion right.
    n.instead = Style.Text(n, "meta")
    n.instead:SetPoint("BOTTOMLEFT", 13, 6)
    n.instead:SetHeight(16)
    n.icon = n:CreateTexture(nil, "ARTWORK")
    n.icon:SetSize(12, 12)
    n.icon:SetPoint("LEFT", n.instead, "RIGHT", 5, 0)
    n.item = Style.Text(n, "meta")
    n.item:SetPoint("LEFT", n.icon, "RIGHT", 4, 0)
    n.itemTag = Style.Tag(n, { brightUnknown = true })
    n.itemTag:SetPoint("LEFT", n.instead, "RIGHT", 5, 0)
    n.bind = Style.Text(n, "meta")
    n.bind:SetPoint("BOTTOMLEFT", 13, 6)
    n.bind:SetHeight(16)
    n.suggest = Style.Text(n, "label", "RIGHT")
    n.suggest:SetPoint("BOTTOMRIGHT", -8, 6)
    n.suggest:SetHeight(16)
    -- The one control: hide (lootRollAdvice off).
    n.off = Style.IconButton(n, "close", NoteOff, { "Hide roll notes", "Turns these notes off; Settings › Loot turns them back on." },
        { small = true })
    n.off:SetSize(16, 16)
    n.off:SetPoint("TOPRIGHT", -4, -4)
    n.off.opens = "sets lootRollAdvice off (every note hides)"
    if ns.Options and ns.Options.Bind then ns.Options.Bind("lootRollAdvice", "quick", "roll") end
    n:EnableMouse(true)
    n:SetScript("OnEnter", function(self) Loot.RollHover(self, self.advice) end)
    n:SetScript("OnLeave", function() ns.Tooltip.Hide() end)
    notes[#notes + 1] = n
    noteOf[f] = n
    return n
end

local function Paint(n, a)
    local C = Style.COLORS
    n.advice = a
    -- The left edge.
    local edge = EDGE[a.state]
    n.edgeLow:Hide()
    if edge then
        local c = Style.ToneColor(edge)
        n.edge:SetColorTexture(c[1], c[2], c[3], 1)
        n.edge:ClearAllPoints()
        n.edge:SetPoint("TOPLEFT", 1, -1)
        if a.state == "either" then
            -- Gold on the top half, t4 on the bottom half.
            local h = math.max(2, math.floor(((n:GetHeight() or NOTE_MIN_H) - 2) / 2))
            n.edge:SetHeight(h)
            local c2 = Style.ToneColor("t4")
            n.edgeLow:SetColorTexture(c2[1], c2[2], c2[3], 1)
            n.edgeLow:SetHeight(h)
            n.edgeLow:Show()
        else
            n.edge:SetPoint("BOTTOMLEFT", 1, 1)
        end
    else
        n.edge:ClearAllPoints()
        n.edge:SetPoint("TOPLEFT", 1, -1)
        n.edge:SetPoint("BOTTOMLEFT", 1, 1)
        Style.Hatch(n.edge, 0.6)
    end
    n.edgeTone = edge and (a.state == "either" and "brass/t4" or edge) or "unknown"
    -- Line 1.
    local v = a.verdict or { key = "unknown", text = "?", tone = "unknown" }
    n.glyph:SetText(Style.ToneHex(v.tone) .. VerdictGlyph(v.key) .. "|r")
    n.verdict:SetText(Style.ToneHex(v.tone) .. tostring(v.text):upper() .. "|r")
    n.badge.text:SetText(tostring(W("wishlist")):upper())
    n.badge:SetWidth(15 + math.ceil(n.badge.text:GetStringWidth() or 50) + 5)
    n.badge:SetShown(a.wished and true or false)
    -- Line 2.
    n.figure:Hide() n.tag:Hide() n.label:Hide() n.err:Hide() n.meter:Hide() n.reason:Hide()
    if a.reason then
        n.reason:SetText(Style.ToneHex("t2") .. a.reason .. "|r")
        n.reason:Show()
    elseif a.verdict and a.verdict.key == "reading" then
        n.figure:SetText(Style.ToneHex("t3") .. "\226\128\166|r")
        n.figure:Show()
    else
        local after
        if a.figure then
            n.figure:SetText(Style.ToneHex(a.figure.tone) .. a.figure.text .. "|r"
                .. (a.figure.mark and (Style.ToneHex("unknown") .. a.figure.mark .. "|r") or ""))
            n.figure:Show()
            after = n.figure
        else
            n.tag:Set(a.tag or "?", "unknown", false)
            n.tag:Show()
            after = n.tag
        end
        if a.label then
            n.label:ClearAllPoints()
            n.label:SetPoint("LEFT", after, "RIGHT", 6, 0)
            n.label:SetText(Style.ToneHex("t3") .. a.label .. "|r")
            n.label:Show()
            after = n.label
        end
        if a.measuring then
            n.meter:ClearAllPoints()
            n.meter:SetPoint("LEFT", after, "RIGHT", 6, 0)
            n.meter:SetValue(a.measuring, 1, "accent")
            n.meter:Show()
            after = n.meter
        end
        if a.err then
            n.err:ClearAllPoints()
            n.err:SetPoint("LEFT", after, "RIGHT", 6, 0)
            n.err:SetText(Style.ToneHex("t4") .. a.err .. "|r")
            n.err:Show()
        end
    end
    -- Line 3.
    n.instead:Hide() n.icon:Hide() n.item:Hide() n.itemTag:Hide() n.bind:Hide()
    local sugW = 0
    n.suggest:SetText(a.state ~= "reading" and SuggestText(a.state) or "")
    sugW = math.ceil(n.suggest:GetStringWidth() or 0)
    local room = NOTE_W - 13 - 8 - sugW - 8
    if a.bind then
        n.bind:SetText(Style.ToneHex("t3") .. a.bind .. "|r")
        Truncate(n.bind, room)
        n.bind:Show()
    elseif a.instead then
        n.instead:SetText(Style.ToneHex("t3") .. W("instead") .. "|r")
        n.instead:Show()
        local used = math.ceil(n.instead:GetStringWidth() or 50)
        if a.instead.link then
            local icon = GetItemIcon and S.Call(GetItemIcon, a.instead.id or 0)
            n.icon:SetTexture(icon or 134400)
            n.icon:Show()
            -- The name without brackets; a link read without its name is named by the game (ns.LinkItemName).
            local shown = (ns.LinkItemName(a.instead.link) or ns.UnknownText("?")):gsub("%%", "%%%%")
            n.item:SetText((a.instead.link:gsub("|h%[(.-)%]|h", "|h" .. shown .. "|h")))
            Truncate(n.item, math.max(20, room - used - 5 - 12 - 4))
            n.item:Show()
        elseif a.instead.empty then
            n.item:ClearAllPoints()
            n.item:SetPoint("LEFT", n.instead, "RIGHT", 3, 0)
            n.item:SetText(Style.ToneHex("t3") .. W("empty") .. "|r")
            Truncate(n.item, math.max(20, room - used - 5))
            n.item:Show()
        else
            n.itemTag:Set("?", "unknown", false)
            n.itemTag:Show()
        end
        if a.instead.link then
            n.item:ClearAllPoints()
            n.item:SetPoint("LEFT", n.icon, "RIGHT", 4, 0)
        end
    end
    n.state = a.state
end
Loot.PaintRollNote = Paint

-- Shows (or refreshes) the note beside the roll frame of rollId: true when shown.
function Loot.ShowRollNote(rollId)
    if Opt("lootRollAdvice") == false then return false end
    rollId = S.Value(rollId)
    if rollId == nil then return false end
    local f = RollFrame(rollId)
    if not f then return false end
    local a = Loot.RollAdvice(rollId)
    if not a then return false end
    local n = NoteFrame(f)
    n.anchor, n.rollId = f, rollId
    -- The game's roll frame hides: the note goes with it (a hook, never a change to the game's frame).
    if not hooked[f] and f.HookScript then
        pcall(f.HookScript, f, "OnHide", function() local x = noteOf[f] if x and x.anchor == f then x:Hide() end end)
        hooked[f] = true
    end
    -- Above the roll frame: its strata, its level + 2.
    local okS, strata = pcall(f.GetFrameStrata, f)
    if okS and type(strata) == "string" and n.SetFrameStrata then n:SetFrameStrata(strata) end
    local okL, level = pcall(f.GetFrameLevel, f)
    if okL and type(level) == "number" and n.SetFrameLevel then n:SetFrameLevel(level + 2) end
    -- Right of the frame, 4 apart; no room before the screen's right edge: left of it.
    local okR, right = pcall(f.GetRight, f)
    local screen = UIParent and UIParent.GetRight and UIParent:GetRight() or (GetScreenWidth and GetScreenWidth()) or nil
    n.flipped = okR and type(right) == "number" and type(screen) == "number" and right + 4 + NOTE_W > screen or false
    n:ClearAllPoints()
    if n.flipped then n:SetPoint("RIGHT", f, "LEFT", -4, 0) else n:SetPoint("LEFT", f, "RIGHT", 4, 0) end
    local ok, h = pcall(f.GetHeight, f)
    n:SetHeight(math.max(NOTE_MIN_H, ok and type(h) == "number" and h or 0))
    Paint(n, a)
    n:Show()
    -- Still reading after READING_MAX seconds: "?" and Your call (the item info never came).
    if a.state == "reading" and not readingTimer[rollId] and C_Timer and C_Timer.After then
        readingSeq = readingSeq + 1
        local seq = readingSeq
        readingTimer[rollId] = seq
        ns.After(Loot.READING_MAX, function()
            if readingTimer[rollId] ~= seq then return end   -- the roll ended meanwhile: nothing kept
            readingOver[rollId] = true
            for _, x in ipairs(notes) do if x:IsShown() and x.rollId == rollId then Loot.ShowRollNote(rollId) end end
        end)
    end
    return true
end

-- A gain that lands while a note shows: filled once more. readingOnly: only notes still reading,
-- or that stopped reading at Loot.READING_MAX (the item's info arrived: GET_ITEM_INFO_RECEIVED,
-- which fires for every item the game loads).
function Loot.RefreshRollNotes(readingOnly)
    for _, n in ipairs(notes) do
        if n:IsShown() and n.rollId and (not readingOnly or n.state == "reading" or readingOver[n.rollId]) then
            Loot.ShowRollNote(n.rollId)
        end
    end
end

function Loot.RollNotes() return notes end
-- The note beside one roll frame (tests, the trace), or nil.
function Loot.RollNoteFor(f) return noteOf[f] end

local function OnRollStart(rollId)
    if Opt("lootRollAdvice") == false then return end
    -- The game sets its roll frame up in its own handler of this event: look a frame later.
    if C_Timer and C_Timer.After then ns.After(0, function() Loot.ShowRollNote(rollId) end) else Loot.ShowRollNote(rollId) end
end

local function OnRollEnd(rollId)
    rollId = S.Value(rollId)
    if rollId ~= nil then readingOver[rollId], readingTimer[rollId] = nil, nil end
    for _, n in ipairs(notes) do if n.rollId == rollId then n:Hide() end end
end

---------------------------------------------------------------------------
-- /talod probe: what the roll note and the gains read [VERIFY on Forever]
---------------------------------------------------------------------------
local coreProbe = Loot.ProbeLines
function Loot.ProbeLines()
    local out = coreProbe and coreProbe() or {}
    local frames = {}
    for i = 1, (NUM_GROUP_LOOT_FRAMES or 4) do
        local f = _G["GroupLootFrame" .. i]
        frames[#frames + 1] = i .. "=" .. (type(f) == "table" and (type(f.IsShown) == "function" and "frame" or "table") or "none")
            .. (type(f) == "table" and type(f.rollID) ~= "nil" and ("(roll " .. tostring(S.Value(f.rollID) or "secret") .. ")") or "")
    end
    out[#out + 1] = "loot gains: roll frames " .. table.concat(frames, " ") .. ", GetLootRollItemInfo "
        .. (GetLootRollItemInfo and "yes" or "no") .. ", GetLootRollItemLink " .. (GetLootRollItemLink and "yes" or "no")
    local st = Loot.SimStatus()
    out[#out + 1] = "loot gains: " .. tostring(st.kind) .. " - " .. tostring(st.text) .. "; rate by " .. Loot.RateBy()
        .. "; auto " .. tostring(Opt("lootSimAuto") ~= false)
    -- Quest status and the boss model [VERIFY both clients].
    local CQ = C_QuestLog or {}
    local function has(fn) return type(fn) == "function" and "yes" or "no" end
    out[#out + 1] = "loot quests: IsQuestFlaggedCompleted " .. has(CQ.IsQuestFlaggedCompleted or IsQuestFlaggedCompleted)
        .. ", log index " .. has(CQ.GetLogIndexForQuestID or GetQuestLogIndexByID)
        .. ", complete " .. (type(CQ.IsComplete) == "function" and "C_QuestLog.IsComplete" or type(IsQuestComplete) == "function"
            and "IsQuestComplete" or type(GetQuestLogTitle) == "function" and "GetQuestLogTitle(6th)" or "no")
        .. ", status of 166 = " .. tostring(Loot.QuestStatus(166) or "?")
    local okM, m = pcall(CreateFrame, "PlayerModel")
    out[#out + 1] = "loot boss model: PlayerModel " .. (okM and m and "yes" or "no")
        .. ", SetDisplayInfo " .. ((okM and m and type(m.SetDisplayInfo) == "function") and "yes" or "no")
    if okM and m then m:Hide() end
    return out
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
ns.RegisterModule("LootGains", {
    tick = Tick,
    init = function()
        Data.Source("lootRun")
        quietUntil = GetTime() + Loot.LOGIN_QUIET
        -- A run that ends (ours or another's) may let ours start.
        Data.Watch("lootSim", function() Pump() Loot.RefreshRollNotes() end)
    end,
    events = { "PLAYER_ENTERING_WORLD", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_REGEN_ENABLED", "START_LOOT_ROLL",
        "CANCEL_LOOT_ROLL", "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE", "GET_ITEM_INFO_RECEIVED" },
    onEvent = function(event, ...)
        if event == "PLAYER_ENTERING_WORLD" then
            quietUntil = GetTime() + Loot.LOGIN_QUIET
            -- After the quiet stretch, out of combat: the gains of what you wear, unless this gear has them.
            if Opt("lootSimAuto") ~= false and ns.Sim and not autoPending then
                autoPending = true
                if C_Timer and C_Timer.After then ns.After(Loot.LOGIN_QUIET, Loot.LoginCheck) end
            end
        elseif event == "PLAYER_EQUIPMENT_CHANGED" or event == "CHARACTER_POINTS_CHANGED" or event == "PLAYER_TALENT_UPDATE" then
            GearChanged()
        elseif event == "PLAYER_REGEN_ENABLED" then
            if autoPending then AutoCheck() end
            Pump()
        elseif event == "START_LOOT_ROLL" then
            OnRollStart((...))
        elseif event == "CANCEL_LOOT_ROLL" then
            OnRollEnd((...))
        elseif event == "GET_ITEM_INFO_RECEIVED" then
            Loot.RefreshRollNotes(true)
        end
    end,
})
end
