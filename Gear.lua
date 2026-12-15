-- TALOD - Gear: a ledger of your gear and what it did to your character.
--
-- Snapshots hold every equipped item (full links, enchants included), your
-- measured character stats and the conditions behind them (level, talents,
-- passive spells, form, weapon enchants, buffs: see Conditions.lua), so two
-- snapshots taken under different conditions are flagged, not compared blindly.
-- Talent changes get their own ledger entries with the stat difference. They are taken when your gear changes (after it
-- settles, so a set swap is one change), on level-up, at login when the gear
-- differs from the last one, and on demand with a name.
--
-- The ledger says what changed and what it did: the measured stat difference
-- right before and right after the swap (what the character sheet really
-- gained, including effects tooltips do not list), and the item-stat
-- difference from the tooltips (unaffected by buffs). A buff that started or
-- ended during the swap is flagged, since it moves the measured numbers.
-- Level-ups get their own entries, so gear and leveling stay apart.
--
-- New equippable items in your bags are noted with where they came from: the
-- window you had open (loot, quest reward, vendor, mail, trade, crafting,
-- auction house). Chat messages are not parsed: they may be secret on Forever.
--
-- WoW Forever hides your own stats from addons in combat. Nothing is
-- measured then: changes made in combat (a level-up from a kill, a weapon
-- swap) are measured when combat ends, and "before" is only refreshed out of
-- combat. A snapshot saved with hidden stats anyway (older versions, or
-- stats still hidden two minutes after combat) is marked partial and filled
-- in at the next readable moment with the same level and gear.
--
-- Data is per character, account wide: TALODDB.gear["Name-Realm"].

local ADDON_NAME, ns = ...
local S = ns.Secret

local Gear = {}
ns.Gear = Gear

-- Paper-doll order.
local SLOTS = {
    { 1, "Head" }, { 2, "Neck" }, { 3, "Shoulder" }, { 15, "Back" }, { 5, "Chest" }, { 4, "Shirt" }, { 19, "Tabard" },
    { 9, "Wrist" }, { 10, "Hands" }, { 6, "Waist" }, { 7, "Legs" }, { 8, "Feet" }, { 11, "Finger 1" }, { 12, "Finger 2" },
    { 13, "Trinket 1" }, { 14, "Trinket 2" }, { 16, "Main hand" }, { 17, "Off hand" }, { 18, "Ranged" },
}
Gear.SLOTS = SLOTS
local SLOT_NAMES = {}
for _, s in ipairs(SLOTS) do SLOT_NAMES[s[1]] = s[2] end
Gear.SLOT_NAMES = SLOT_NAMES

-- Measured stats, in display order. fmt: "%d" whole numbers, "%.2f%%" percent, ...
local STATS = {
    { "str", "Strength" }, { "agi", "Agility" }, { "sta", "Stamina" }, { "int", "Intellect" }, { "spi", "Spirit" },
    { "hp", "Health" }, { "mana", "Mana" }, { "armor", "Armor" }, { "def", "Defense" },
    { "dodge", "Dodge", "pct" }, { "parry", "Parry", "pct" }, { "block", "Block", "pct" },
    { "ap", "Attack power" }, { "rap", "Ranged attack power" }, { "crit", "Melee crit", "pct" },
    { "rcrit", "Ranged crit", "pct" }, { "hit", "Hit (gear)", "pct" },
    { "dmgMin", "Main hand min" }, { "dmgMax", "Main hand max" }, { "speed", "Main hand speed", "dec" }, { "dps", "Main hand DPS", "dec" },
    { "spell", "Spell damage" }, { "heal", "Healing" }, { "scrit", "Spell crit", "pct" }, { "shit", "Spell hit (gear)", "pct" },
    { "regen", "Mana regen (per 5 s)", "dec" },
    { "resFire", "Fire resistance" }, { "resNature", "Nature resistance" }, { "resFrost", "Frost resistance" },
    { "resShadow", "Shadow resistance" }, { "resArcane", "Arcane resistance" },
}
Gear.STATS = STATS
local RESISTANCES = { [2] = "resFire", [3] = "resNature", [4] = "resFrost", [5] = "resShadow", [6] = "resArcane" }

-- Measured stat -> the tooltip stat it comes from, for "from gear" figures.
Gear.ITEM_STAT_FOR = {
    str = "ITEM_MOD_STRENGTH_SHORT", agi = "ITEM_MOD_AGILITY_SHORT", sta = "ITEM_MOD_STAMINA_SHORT",
    int = "ITEM_MOD_INTELLECT_SHORT", spi = "ITEM_MOD_SPIRIT_SHORT", armor = "RESISTANCE0_NAME",
}

local SETTLE = 2               -- seconds after the last equipment change before measuring
local REFRESH = 5              -- seconds between "before" refreshes while nothing changes
local MAX_SNAPSHOTS, MAX_LEDGER, MAX_ACQUIRED = 500, 1000, 1000
local SOURCE_GRACE = 4         -- an item arriving this soon after a window closed came from it
local GIVE_UP = 120            -- out of combat with stats still hidden this long: record what is readable
local since = {}               -- kind -> GetTime() of the first event of a pending change
local lastCombat = 0           -- GetTime() while last seen in combat

local current                  -- last stable capture: the "before" of the next change
local pendingEquip, pendingBefore, pendingLevel, pendingTalents
local Conditions = ns.Conditions
local lastRefresh = 0
local loginAt
local context = { open = {}, closed = {} }   -- window kind -> true / GetTime() of closing

local function db() return ns.DB() end

local function Round(v, places)
    local m = 10 ^ (places or 2)
    return math.floor(v * m + 0.5) / m
end

local function Num(v) return type(v) == "number" and v or nil end

---------------------------------------------------------------------------
-- Reading the character
---------------------------------------------------------------------------
function Gear.CharKey() return ns.Store.CharKey() end

-- The record for a character (default: you), created on demand.
function Gear.Char(key)
    key = key or Gear.CharKey()
    if not key then return nil end
    local all = db().gear
    local c = all[key]
    if not c then
        c = { snapshots = {}, ledger = {}, acquired = {}, seen = {} }
        all[key] = c
    end
    for _, list in ipairs({ "snapshots", "ledger", "acquired", "seen" }) do
        if type(c[list]) ~= "table" then c[list] = {} end
    end
    return c, key
end

---------------------------------------------------------------------------
-- Packed lists (store v3)
---------------------------------------------------------------------------
-- Snapshots, ledger entries and item sources: the settled ones are one
-- string each in snapPack / ledgerPack / acquiredPack (oldest first, before
-- the tables in snapshots / ledger / acquired), Store.PackRecord with the
-- item links in `links`. Only the accessors below read them; a packed record
-- is decoded on read (callers never change what they get). The newest stay
-- tables: Repair fills in the newest snapshot and its ledger entry. Packed
-- by a background job after login, once Store says the store is at v3.
Gear.READS = { gear = 3 }

local SLOT_IDS, STAT_KEYS = {}, {}
for i = 1, 19 do SLOT_IDS[i] = i end
for i, s in ipairs(STATS) do STAT_KEYS[i] = s[1] end

local SPECS = {
    snapshots = { pack = "snapPack", keep = 10, spec = { fields = { "t", "level", "zone", "reason", "name", "items", "stats",
        "buffs", "buffList", "talents", "passives", "form", "weapon", "partial", "repaired" },
        maps = { items = SLOT_IDS, stats = STAT_KEYS } } },
    ledger = { pack = "ledgerPack", keep = 20, spec = { fields = { "t", "kind", "level", "zone", "snapTime", "changes", "delta",
        "itemDelta", "hidden", "repaired", "buffsChanged", "levelChanged", "talentsChanged", "formChanged", "weaponChanged",
        "offline", "talentsBefore", "talentsAfter", "talentsGained", "talentsLost", "passivesGained", "passivesLost" } } },
    acquired = { pack = "acquiredPack", keep = 20, spec = { fields = { "t", "link", "kind", "zone", "level", "detail", "cost" } } },
}
Gear.SPECS = SPECS
local PACK_AT = 100            -- tables in one list that start a packing job while you play
local LINKS_LOOK = 2000

local NONE = {}
local decoded = setmetatable({}, { __mode = "k" })   -- [character data] = { [packed text] = record }, weak

local function PackList(c, name) local p = type(c) == "table" and c[SPECS[name].pack] return type(p) == "table" and p or nil end
local function LiveList(c, name) local l = type(c) == "table" and c[name] return type(l) == "table" and l or NONE end

-- Records in one list (snapshots / ledger / acquired), packed and not.
function Gear.Count(c, name)
    local p = PackList(c, name)
    return (p and #p or 0) + #LiveList(c, name)
end

local function Decode(c, name, s)
    local caches = decoded[c]
    if not caches then
        caches = {}
        decoded[c] = caches
    end
    local cache = caches[name]
    if not cache then
        cache = setmetatable({}, { __mode = "v" })
        caches[name] = cache
    end
    local r = cache[s]
    if r == nil then
        r = ns.Store.UnpackRecord(s, SPECS[name].spec, c.links)
        if r then cache[s] = r end
    end
    return r
end

-- The i-th record of a list, oldest first (nil when a packed one cannot be read: it stays saved).
function Gear.Item(c, name, i)
    local p = PackList(c, name)
    local np = p and #p or 0
    if i > np then return LiveList(c, name)[i - np] end
    local s = p[i]
    if type(s) ~= "string" then return s end
    return Decode(c, name, s)
end

function Gear.Last(c, name)
    local n = Gear.Count(c, name)
    return n > 0 and Gear.Item(c, name, n) or nil
end

-- A whole list as one array, oldest first, kept until the gear data changes
-- (records that cannot be read are left out). Callers never change it.
local function ListKey(c, name)
    local p, live = PackList(c, name), LiveList(c, name)
    return ns.Data.Key({ "gear" }) .. "|" .. (p and #p or 0) .. "|" .. #live .. "|" .. tostring(live[#live])
end
function Gear.List(c, name)
    if type(c) ~= "table" then return NONE end
    return ns.Data.Memo("gear:" .. name .. ":" .. ns.ObjectId(c), ListKey(c, name), function()
        local out = {}
        for i = 1, Gear.Count(c, name) do
            local r = Gear.Item(c, name, i)
            if type(r) == "table" then out[#out + 1] = r end
            -- Up to 1000 decoded: a step each in a background build.
            ns.Data.Step()
        end
        return out
    end)
end

-- The list when it is decoded for the current data, else nil: a background
-- job decodes it and `landed` runs once it is (a page's redraw). For pages
-- that would otherwise decode hundreds of packed records in one frame.
function Gear.ListKept(c, name, landed)
    if type(c) ~= "table" then return NONE end
    local D = ns.Data
    if not (D.Clock and D.Clock()) or D.InJob() or D.Has("gear:" .. name .. ":" .. ns.ObjectId(c), ListKey(c, name)) then
        return Gear.List(c, name)
    end
    local job = "job:gear:" .. name
    if not D.JobState(job) then
        -- The page redraws once it ended, also when a gear change dropped it
        -- (the redraw asks again): a dropped job left it on its loading line.
        D.Background(job, function() Gear.List(c, name) end, { "gear" }, { budget = D.UI_BUDGET,
            done = function() if landed and C_Timer and C_Timer.After then ns.After(0, landed) end end })
    end
    return nil
end
-- The snapshot list as the Gear tab shows it: per snapshot only its time,
-- level, zone, reason, name, buffs and whether its stats were hidden
-- (`head = true`, `partial`); a live or already decoded one is the record
-- itself. heads.at[k] = its place for Gear.Item. Decoding every packed
-- snapshot on the page's first open cost 3x the garbage of 0.32.0.
local HEAD_PLAN
local function StatsShown(text)
    -- sta is the 3rd and armor the 8th stat of the ordered row (STAT_KEYS).
    if text:byte(1) ~= 64 then return nil end   -- not "@": a tree, decode it
    local sta, armor = text:match("^@[^;]*;[^;]*;([^;]*);[^;]*;[^;]*;[^;]*;[^;]*;([^;]*)")
    return sta ~= nil and sta ~= "" and armor ~= "" or false
end
function Gear.SnapshotHeads(c)
    if type(c) ~= "table" then return NONE end
    local name = "snapshots"
    local p, live = PackList(c, name), LiveList(c, name)
    local key = ns.Data.Key({ "gear" }) .. "|" .. (p and #p or 0) .. "|" .. #live .. "|" .. tostring(live[#live])
    return ns.Data.Memo("gear:heads:" .. ns.ObjectId(c), key, function()
        HEAD_PLAN = HEAD_PLAN or ns.Store.FieldPlan(SPECS.snapshots.spec,
            { "t", "level", "zone", "reason", "name", "buffs", "partial" }, { "stats" })
        local out, at = {}, {}
        local cache = decoded[c] and decoded[c][name]
        for i = 1, Gear.Count(c, name) do
            local s = p and p[i]
            local r
            if type(s) == "string" then
                r = cache and cache[s]
                if not r then
                    r = ns.Store.UnpackFields(s, HEAD_PLAN, c.links)
                    if r then
                        local shown = r.stats ~= "" and StatsShown(r.stats)
                        if shown == nil then
                            local full = Decode(c, name, s)
                            shown = full and Gear.StatsReadable(full.stats)
                        end
                        r.stats, r.head = nil, true
                        r.partial = (r.partial or not shown) and true or false
                    end
                end
            else
                r = Gear.Item(c, name, i)
            end
            if type(r) == "table" then
                out[#out + 1] = r
                at[#out] = i
            end
            -- Up to 500 decoded: a step each when built ahead (the page's warm-up).
            ns.Data.Step()
        end
        out.at = at
        return out
    end)
end

-- The whole record of the k-th entry of SnapshotHeads.
function Gear.SnapshotAt(c, k)
    local heads = Gear.SnapshotHeads(c)
    local i = heads.at and heads.at[k]
    local r = i and Gear.Item(c, "snapshots", i)
    return type(r) == "table" and r or nil
end

function Gear.Snapshots(c) return Gear.List(c, "snapshots") end
function Gear.Ledger(c) return Gear.List(c, "ledger") end
function Gear.Acquired(c) return Gear.List(c, "acquired") end

-- Removes the i-th record of a list (packed or not).
local function RemoveAt(c, name, i)
    local p = PackList(c, name)
    local np = p and #p or 0
    if i <= np then table.remove(p, i) else table.remove(c[name], i - np) end
end

local function CanPack()
    local St = ns.Store
    return St and St.SavedVersion and St.PackRecord and (St.SavedVersion("gear") or 0) >= 3 or false
end

-- How many of a list's tables are settled: all but the newest `keep`, and
-- never a ledger entry of the newest snapshot (Repair may still fill it in).
local function Settled(c, name)
    local live = LiveList(c, name)
    local m = #live - SPECS[name].keep
    if name == "ledger" and m > 0 then
        local last = Gear.Last(c, "snapshots")
        local lastT = type(last) == "table" and last.t or nil
        if lastT then
            for i = 1, m do
                local e = live[i]
                if type(e) == "table" and (e.snapTime or e.t or 0) >= lastT then m = i - 1 break end
            end
        end
    end
    return m
end

-- Packs one list's settled tables, oldest first; the list is changed only at
-- the end, in one go, and only if the very records that were packed are still
-- in their places. A delete plus a new snapshot (or a trim at the cap) while
-- the job paused keeps the length and the first record but shifts the rest:
-- committing then would bring back the deleted one and lose another, so the
-- batch is packed again from the list as it is now (a few tries, then the
-- next run).
local TRIES = 3
local function PackOne(c, name, step)
    for _ = 1, TRIES do
        local live = c[name]
        if type(live) ~= "table" then return 0 end
        local m = Settled(c, name)
        if m <= 0 then return 0 end
        if type(c.links) ~= "table" then c.links = {} end
        local intern = ns.Store.Interner(c.links, step)
        local spec, refs, out = SPECS[name].spec, {}, {}
        for i = 1, m do refs[i] = live[i] end
        for i = 1, m do
            out[i] = ns.Store.PackRecord(refs[i], spec, intern) or refs[i]
            if step and i % 4 == 0 then step() end
        end
        local same = c[name] == live and Settled(c, name) >= m
        for i = 1, m do
            if not same then break end
            if live[i] ~= refs[i] then same = false end
        end
        if same then
            local key = SPECS[name].pack
            if type(c[key]) ~= "table" then c[key] = {} end
            local p, n = c[key], #live
            for i = 1, m do p[#p + 1] = out[i] end
            for i = m + 1, n do live[i - m] = live[i] end
            for i = n - m + 1, n do live[i] = nil end
            return m
        end
    end
    return 0
end

local function CompactLinks(c)
    local links = c.links
    if type(links) ~= "table" or #links < LINKS_LOOK then return end
    local lists = {}
    for name in pairs(SPECS) do lists[#lists + 1] = PackList(c, name) or {} end
    local new = ns.Store.CompactDict(lists, links, 0.5)
    if new then
        c.links = new
        decoded[c] = nil
    end
end

function Gear.PackChar(c, step)
    if type(c) ~= "table" then return 0 end
    local n = 0
    for _, name in ipairs({ "snapshots", "ledger", "acquired" }) do n = n + PackOne(c, name, step) end
    CompactLinks(c)
    return n
end

function Gear.PackSome()
    if not CanPack() then return end
    local keys = {}
    for key in pairs(db().gear or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local c = db().gear[key]
        if type(c) == "table" then Gear.PackChar(c, ns.Data.Step) end
        ns.Data.Step()
    end
end

function Gear.QueuePack()
    if CanPack() then ns.Data.Background("gear:pack", Gear.PackSome) end
end

local function MaybePack(c, name)
    if #LiveList(c, name) >= PACK_AT then Gear.QueuePack() end
end

-- What an older version gathered while the store was parked (Store's
-- merge-back; `older` is at this version): each character's snapshots,
-- ledger entries and sources go after the restored ones in time order, the
-- seen items and talent / passive sets are added, its character facts
-- (name, class, level...) are the newer ones.
function Gear.MergeOlder(d, older)
    for key, o in pairs(older) do
        local c = d[key]
        if type(o) ~= "table" then
            -- nothing to merge
        elseif type(c) ~= "table" then
            d[key] = o
        else
            for _, name in ipairs({ "snapshots", "ledger", "acquired" }) do
                if type(c[name]) ~= "table" then c[name] = {} end
                local added = {}
                for i = 1, Gear.Count(o, name) do
                    local r = Gear.Item(o, name, i)
                    if type(r) == "table" and type(r.t) == "number" then added[#added + 1] = r end
                end
                for i, r in ipairs(added) do r._i = i end
                table.sort(added, function(x, y)
                    if x.t ~= y.t then return x.t < y.t end
                    return x._i < y._i
                end)
                for _, r in ipairs(added) do
                    r._i = nil
                    c[name][#c[name] + 1] = r
                end
            end
            Gear.TrimAll(c)
            for _, map in ipairs({ "seen", "talentSets", "passiveSets" }) do
                if type(o[map]) == "table" then
                    if type(c[map]) ~= "table" then c[map] = {} end
                    for k, v in pairs(o[map]) do if c[map][k] == nil then c[map][k] = v end end
                end
            end
            for _, k in ipairs({ "name", "class", "race", "faction", "level" }) do
                if o[k] ~= nil then c[k] = o[k] end
            end
            for k, v in pairs(o) do
                if c[k] == nil and not SPECS[k] and k ~= "links" and k ~= "snapPack" and k ~= "ledgerPack" and k ~= "acquiredPack" then
                    c[k] = v
                end
            end
        end
    end
end

local function ReadStats()
    local s = {}
    for i, key in ipairs({ "str", "agi", "sta", "int", "spi" }) do
        s[key] = Num((select(2, S.CallMulti(2, UnitStat, "player", i))))
    end
    s.hp = Num(S.Call(UnitHealthMax, "player"))
    if S.Call(UnitPowerType, "player") == 0 then s.mana = Num(S.Call(UnitPowerMax, "player", 0)) end
    s.armor = Num((select(2, S.CallMulti(2, UnitArmor, "player"))))
    local base, mod = S.CallMulti(2, UnitDefense, "player")
    if Num(base) then s.def = base + (Num(mod) or 0) end
    s.dodge, s.parry, s.block = Num(S.Call(GetDodgeChance)), Num(S.Call(GetParryChance)), Num(S.Call(GetBlockChance))
    local ap, pos, neg = S.CallMulti(3, UnitAttackPower, "player")
    if Num(ap) then s.ap = ap + (Num(pos) or 0) + (Num(neg) or 0) end
    local rap, rpos, rneg = S.CallMulti(3, UnitRangedAttackPower, "player")
    if Num(rap) then s.rap = rap + (Num(rpos) or 0) + (Num(rneg) or 0) end
    s.crit, s.rcrit = Num(S.Call(GetCritChance)), Num(S.Call(GetRangedCritChance))
    s.hit, s.shit = Num(S.Call(GetHitModifier)), Num(S.Call(GetSpellHitModifier))
    local lo, hi = S.CallMulti(2, UnitDamage, "player")
    s.dmgMin, s.dmgMax = Num(lo), Num(hi)
    s.speed = Num(S.Call(UnitAttackSpeed, "player"))
    if s.dmgMin and s.dmgMax and s.speed and s.speed > 0 then s.dps = (s.dmgMin + s.dmgMax) / 2 / s.speed end
    -- Spell schools 2-7 (holy .. arcane): the best one is what a caster cares about.
    local spell, scrit
    for school = 2, 7 do
        local d, c = Num(S.Call(GetSpellBonusDamage, school)), Num(S.Call(GetSpellCritChance, school))
        if d and (not spell or d > spell) then spell = d end
        if c and (not scrit or c > scrit) then scrit = c end
    end
    s.spell, s.scrit = spell, scrit
    s.heal = Num(S.Call(GetSpellBonusHealing))
    local regen = Num(S.Call(GetManaRegen))
    if regen and s.mana then s.regen = regen * 5 end
    for index, key in pairs(RESISTANCES) do
        s[key] = Num((select(2, S.CallMulti(2, UnitResistance, "player", index))))
    end
    -- Stored compactly: zeros and float noise dropped.
    for key, v in pairs(s) do
        v = Round(v, 2)
        s[key] = v ~= 0 and v or nil
    end
    return s
end
Gear.ReadStats = ReadStats

local function ZoneName()
    local zone = S.Call(GetZoneText)
    return type(zone) == "string" and zone ~= "" and zone or nil
end

local function Capture()
    local items = {}
    for _, slot in ipairs(SLOTS) do
        local link = S.Call(GetInventoryItemLink, "player", slot[1])
        items[slot[1]] = type(link) == "string" and link or nil
    end
    -- Nameless links: named by id, or the item string until the game answers (Gear.Keepable).
    local later = false
    for id, link in pairs(items) do
        if not ns.LinkNamed(link) then
            local kept = Gear.Keepable(link)
            items[id] = kept
            later = later or (kept ~= link and kept == ns.ItemString(link))
        end
    end
    if later then Gear.NameLater(items) end
    local cond = Conditions.Capture()
    local stats = ReadStats()
    return { t = time(), level = Num(S.Call(UnitLevel, "player")), zone = ZoneName(), items = items,
        stats = stats, complete = Gear.StatsReadable(stats) and not ns.InCombat(),
        buffSig = cond.buffs, buffs = cond.buffCount,
        talents = cond.talents, passives = cond.passives, form = cond.form, weapon = cond.weapon }
end
Gear.Capture = Capture

-- Primary stats and armor present: the game let us read the sheet.
function Gear.StatsReadable(stats)
    return type(stats) == "table" and stats.sta ~= nil and stats.armor ~= nil
end

-- A stored snapshot whose stats were hidden when it was taken.
function Gear.IsPartial(snap)
    if snap and snap.head then return snap.partial == true end
    return snap and (snap.partial or not Gear.StatsReadable(snap.stats)) and true or false
end

-- Which item a link is: its item string (ns.ItemKey), not the name or colour
-- around it. The same equipped item can come back with an empty name ("[]")
-- while the game's item cache is cold: that is not a change of gear.
local ItemKey = ns.ItemKey
Gear.ItemKey = ItemKey

-- c.seen (saved) is keyed by whole links, as written so far; a link of the
-- same item with or without its name counts as seen. The item strings of a
-- character's seen links, built once a session and kept up to date here.
local seenKeys = setmetatable({}, { __mode = "k" })
local function SeenKeys(c)
    local seen = c.seen
    local idx = seenKeys[seen]
    if not idx then
        idx = {}
        for link in pairs(seen) do
            local k = ItemKey(link)
            if k then idx[k] = true end
        end
        seenKeys[seen] = idx
    end
    return idx
end
local function Seen(c, link)
    return c.seen[link] == true or (link ~= nil and SeenKeys(c)[ItemKey(link)] == true)
end
local function MarkSeen(c, link)
    c.seen[link] = true
    local k = ItemKey(link)
    if k then SeenKeys(c)[k] = true end
end
Gear.Seen = Seen

local function SameItems(a, b)
    for _, slot in ipairs(SLOTS) do
        if not ns.SameItem(a[slot[1]], b[slot[1]]) then return false end
    end
    return true
end

-- The same items as `old`: keep old's link where the new read lost the
-- item's name (an empty "[]" while the cache was busy).
local function KeepNames(cap, old)
    for _, slot in ipairs(SLOTS) do
        local id = slot[1]
        local a, b = cap.items[id], old and old.items[id]
        if a and b and a ~= b and ItemKey(a) == ItemKey(b) and not ns.LinkNamed(a) and ns.LinkNamed(b) then cap.items[id] = b end
    end
end

-- A gear record never keeps a link without the item's name ("|h[]|h": the game hands those out
-- while its item cache is cold). Such a link is named by ns.LinkItemName (by the link, or by its
-- item id when the item has no random suffix) when the game knows the name; otherwise its item
-- string stands in (the item's identity: ItemKey gives the same), and the record is filled in
-- with the named link, in place, when the game's item info for that id arrives
-- (GET_ITEM_INFO_RECEIVED). Filling in is not a change of gear: nothing is recorded. A name the
-- game gives by id only is never kept for an item with a random suffix: it is the base name.
-- unnamed[item string] = { link = the nameless link, id = item id, at = { [record table] = true } }
-- (weak: a capture dropped meanwhile is not kept alive); unnamedIds[id] = { [item string] = true }.
local unnamed, unnamedIds, unnamedN = {}, {}, 0
local function Named(link, name)
    return (link:gsub("|h%[%]|h", "|h[" .. name:gsub("%%", "%%%%") .. "]|h", 1))
end
local function Keepable(link)
    if type(link) ~= "string" or ns.LinkNamed(link) then return link end
    local key = ns.ItemString(link)
    if not key or key == link then return link end
    local name = ns.LinkItemName(link)
    if name then return Named(link, name) end
    local id = tonumber(key:match("^item:(%d+)"))
    if not id then return link end
    if not unnamed[key] then
        unnamed[key] = { link = link, id = id, at = setmetatable({}, { __mode = "k" }) }
        unnamedIds[id] = unnamedIds[id] or {}
        unnamedIds[id][key] = true
        unnamedN = unnamedN + 1
    end
    return key
end
Gear.Keepable = Keepable
-- The record table t holds an item string in place of a link: filled in later (see above).
local function NameLater(t)
    for _, v in pairs(t) do
        if type(v) == "string" and v:sub(1, 5) == "item:" then
            local u = unnamed[v]
            if u then u.at[t] = true end
        end
    end
end
-- The game answered for item id: every record still holding one of its item strings gets the
-- named link (each item string of the id on its own: another suffix or enchant is another name).
local function FillNames(id)
    local keys = id and unnamedIds[id]
    if not keys then return end
    local c = Gear.Char()
    local any = false
    for key in pairs(keys) do
        local u = unnamed[key]
        local name = u and ns.LinkItemName(u.link)
        if name then
            keys[key], unnamed[key], unnamedN = nil, nil, unnamedN - 1
            local named = Named(u.link, name)
            for t in pairs(u.at) do
                for k, v in pairs(t) do
                    if v == key then t[k], any = named, true end
                end
            end
            if c and c.seen[key] then MarkSeen(c, named) end
        end
    end
    if next(keys) == nil then unnamedIds[id] = nil end
    if any then ns.Data.Changed("gear") end
end
Gear.FillNames = FillNames
Gear.NameLater = NameLater

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------
-- Tooltip stats of an item link: { ITEM_MOD_STAMINA_SHORT = 5, ... }, or nil
-- while the item is not cached yet.
function Gear.ItemStats(link)
    if type(link) ~= "string" then return nil end
    local fn = (C_Item and C_Item.GetItemStats) or GetItemStats
    if type(fn) ~= "function" then return nil end
    local ok, t = pcall(fn, link)
    t = ok and S.Value(t) or nil
    if type(t) ~= "table" then return nil end
    local out = {}
    for k, v in pairs(t) do
        if type(k) == "string" and Num(S.Value(v)) then out[k] = S.Value(v) end
    end
    return out
end

-- Sum of tooltip stats over a set of items; complete is false when an item
-- was not cached.
function Gear.ItemTotals(items)
    local total, complete = {}, true
    for _, link in pairs(items or {}) do
        local st = Gear.ItemStats(link)
        if st then
            for k, v in pairs(st) do total[k] = (total[k] or 0) + v end
        else
            complete = false
        end
    end
    return total, complete
end

-- Icon and equip location without needing the item cache.
function Gear.ItemBasics(link)
    if type(link) ~= "string" then return nil end
    local fn = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if type(fn) ~= "function" then return nil end
    local ok, id, _, _, equipLoc, icon = pcall(fn, link)
    if not ok then return nil end
    return S.Value(id), S.Value(equipLoc), S.Value(icon)
end

-- "Item name" from a link, for chat and plain text (the unknown mark while the game has no name).
function Gear.ItemName(link)
    if type(link) ~= "string" then return link end
    if not link:find("|h[", 1, true) and link:sub(1, 5) ~= "item:" then return link end
    return ns.LinkItemName(link) or ns.UnknownText("?")
end
-- A recorded link as text: an item string kept until the game named the item shows as [name],
-- a link saved without its name (older versions) gets its name in place; the unknown mark
-- while the game has none.
function Gear.LinkText(link)
    if type(link) ~= "string" then return link end
    if link:sub(1, 5) == "item:" then
        local name = ns.LinkItemName(link)
        return name and ("[" .. name .. "]") or ns.UnknownText("[?]")
    end
    if link:find("|h[]|h", 1, true) then
        local name = ns.LinkItemName(link)
        if name then return (link:gsub("|h%[%]|h", "|h[" .. name:gsub("%%", "%%%%") .. "]|h", 1)) end
        return ns.UnknownText("[?]")
    end
    return link
end

-- Label for a tooltip stat key: the game's own string when it has one.
function Gear.ItemStatLabel(key)
    local text = _G[key]
    if type(text) == "string" and not text:find("%%") then return text end
    return (key:gsub("^ITEM_MOD_", ""):gsub("_SHORT$", ""):gsub("_", " "):lower():gsub("^%l", string.upper))
end

local function Diff(a, b)
    local out, any = {}, false
    for k, v in pairs(b or {}) do
        local d = Round(v - ((a or {})[k] or 0), 2)
        if d ~= 0 then out[k], any = d, true end
    end
    for k, v in pairs(a or {}) do
        if (b or {})[k] == nil and v ~= 0 then out[k], any = -v, true end
    end
    return any and out or nil
end
Gear.Diff = Diff

---------------------------------------------------------------------------
-- Snapshots and ledger
---------------------------------------------------------------------------
local TALENT_EVENT = {}
for _, event in ipairs(Conditions.TALENT_EVENTS) do TALENT_EVENT[event] = true end

-- The key of a talent / passive read (capture table) or stored key (string).
function Gear.Sig(v)
    if type(v) == "table" then return v.sig end
    return v
end

function Gear.TalentSet(c, key) return c and c.talentSets and c.talentSets[key] or nil end
function Gear.PassiveSet(c, key) return c and c.passiveSets and c.passiveSets[key] or nil end

-- Lines saying how the conditions of two snapshots differ (empty = same).
function Gear.ConditionDiff(c, a, b)
    return Conditions.Describe(a, b, function(k) return Gear.TalentSet(c, k) end, function(k) return Gear.PassiveSet(c, k) end)
end

-- At most `max` records in a list: the oldest go first (packed before tables).
local function Trim(c, name, max)
    while Gear.Count(c, name) > max do RemoveAt(c, name, 1) end
end

-- Manual snapshots are the player's: past the cap automatic ones go first.
local function TrimSnapshots(c)
    while Gear.Count(c, "snapshots") > MAX_SNAPSHOTS do
        local victim = 1
        for i = 1, Gear.Count(c, "snapshots") do
            local s = Gear.Item(c, "snapshots", i)
            if not (type(s) == "table" and s.reason == "manual") then victim = i break end
        end
        RemoveAt(c, "snapshots", victim)
    end
end

function Gear.TrimAll(c)
    TrimSnapshots(c)
    Trim(c, "ledger", MAX_LEDGER)
    Trim(c, "acquired", MAX_ACQUIRED)
end

local function SaveSnapshot(c, cap, reason, name)
    local snap = { t = cap.t, level = cap.level, zone = cap.zone, items = cap.items, stats = cap.stats,
        buffs = cap.buffs > 0 and cap.buffs or nil, buffList = (cap.buffSig or "") ~= "" and cap.buffSig or nil,
        form = cap.form, weapon = cap.weapon, reason = reason, name = name,
        partial = (not Gear.StatsReadable(cap.stats)) or nil }
    -- Talent and passive sets are stored once each; snapshots point at them.
    if cap.talents then
        c.talentSets = c.talentSets or {}
        local t = cap.talents
        c.talentSets[t.sig] = c.talentSets[t.sig] or { summary = t.summary, source = t.source, tabs = t.tabs, picks = t.picks }
        snap.talents = t.sig
    end
    if cap.passives then
        c.passiveSets = c.passiveSets or {}
        c.passiveSets[cap.passives.sig] = c.passiveSets[cap.passives.sig] or { ids = cap.passives.ids }
        snap.passives = cap.passives.sig
    end
    c.snapshots[#c.snapshots + 1] = snap
    TrimSnapshots(c)
    MaybePack(c, "snapshots")
    for _, link in pairs(cap.items) do if not Seen(c, link) then MarkSeen(c, link) end end
    return snap
end

-- The newest source of an item: packed records are matched on their link
-- field without a decode.
-- The same item with or without its name counts (ns.ItemKey).
local function SourceOf(c, link)
    local key = ItemKey(link)
    if not key then return nil end
    local live = LiveList(c, "acquired")
    for i = #live, 1, -1 do
        local a = live[i]
        if type(a) == "table" and ItemKey(a.link) == key then return a end
    end
    local p = PackList(c, "acquired")
    if not p or #p == 0 then return nil end
    -- Every dictionary text of this item (named or not) is one token.
    local toks = {}
    local dict = type(c.links) == "table" and c.links or nil
    for _, text in ipairs(dict or {}) do
        if type(text) == "string" and ItemKey(text) == key then
            local tok = ns.Store.FieldToken(text, dict)
            if tok then toks[tok] = true end
        end
    end
    local own = ns.Store.FieldToken(link, dict)
    if own then toks[own] = true end
    for i = #p, 1, -1 do
        local s = p[i]
        if type(s) == "string" then
            local t = s:match("^[^|]*|([^|]*)")
            if t and toks[t] then return Decode(c, "acquired", s) end
        elseif type(s) == "table" and ItemKey(s.link) == key then
            return s
        end
    end
    return nil
end

local function AddLedger(c, entry)
    c.ledger[#c.ledger + 1] = entry
    Trim(c, "ledger", MAX_LEDGER)
    MaybePack(c, "ledger")
    ns.Data.Changed("gear")
    return entry
end

-- Measured difference, only when both sheets were readable.
local function Measured(before, after)
    if not (before and Gear.StatsReadable(before.stats) and Gear.StatsReadable(after.stats)) then return nil end
    return Diff(before.stats, after.stats)
end

-- Fills in the newest snapshot when it was saved with hidden stats and the
-- character is still at that level in that gear, and recomputes the
-- measured change of its ledger entry from the snapshot before it.
local function Repair(c, cap)
    -- The newest snapshot and its ledger entry are always tables (never packed).
    local s = c and c.snapshots[#c.snapshots]
    if not s or not cap.complete or not Gear.IsPartial(s) then return end
    if s.level ~= cap.level or not SameItems(s.items, cap.items) then return end
    s.stats, s.partial, s.repaired = cap.stats, nil, true
    local n = Gear.Count(c, "snapshots")
    local prev = n > 1 and Gear.Item(c, "snapshots", n - 1) or nil
    for i = #c.ledger, 1, -1 do
        local e = c.ledger[i]
        if e.snapTime == s.t then
            if prev and Gear.StatsReadable(prev.stats) then e.delta = Diff(prev.stats, s.stats) end
            e.hidden, e.repaired = nil, true
            break
        end
        if (e.snapTime or e.t or 0) < s.t then break end
    end
    ns.Data.Changed("gear")
end
Gear.Repair = Repair

-- Still waiting for readable stats for this pending change? Counted from
-- the change or the end of combat, whichever is later: changes made in
-- combat stay queued until it ends, then get GIVE_UP seconds to be readable.
local function Waiting(kind, cap)
    if cap.complete then return false end
    return GetTime() - math.max(since[kind] or GetTime(), lastCombat) < GIVE_UP
end

-- Records a gear change from `before` to `after` (both captures).
local function RecordChange(c, before, after, offline)
    KeepNames(after, before)
    local changes = {}
    local oldItems, newItems = {}, {}
    for _, slot in ipairs(SLOTS) do
        local id = slot[1]
        local old, new = before.items[id], after.items[id]
        if not ns.SameItem(old, new) then
            local src = new and SourceOf(c, new)
            changes[#changes + 1] = { slot = id, old = old, new = new,
                src = src and { kind = src.kind, detail = src.detail, zone = src.zone, level = src.level, t = src.t, cost = src.cost } or nil }
            if unnamedN > 0 then NameLater(changes[#changes]) end
            oldItems[id], newItems[id] = old, new
        end
    end
    if #changes == 0 then return nil end
    local snap = SaveSnapshot(c, after, "equip")
    local oldTotals, oldComplete = Gear.ItemTotals(oldItems)
    local newTotals, newComplete = Gear.ItemTotals(newItems)
    return AddLedger(c, {
        kind = "gear", t = after.t, level = after.level, zone = after.zone, changes = changes,
        delta = Measured(before, after),
        hidden = Measured(before, after) == nil and not (Gear.StatsReadable(before.stats) and Gear.StatsReadable(after.stats)) or nil,
        itemDelta = (oldComplete and newComplete) and Diff(oldTotals, newTotals) or nil,
        buffsChanged = before.buffSig ~= after.buffSig or nil,
        levelChanged = before.level ~= after.level or nil,
        talentsChanged = Gear.Sig(before.talents) ~= Gear.Sig(after.talents) or nil,
        formChanged = (before.form ~= after.form and before.form and after.form) and true or nil,
        weaponChanged = (before.weapon ~= after.weapon and before.weapon and after.weapon) and true or nil,
        offline = offline or nil,
        snapTime = snap.t,
    })
end

local function CommitEquip()
    local after = Capture()
    if Waiting("equip", after) then return end
    local c = Gear.Char()
    local before = pendingBefore
    pendingEquip, pendingBefore, since.equip = nil, nil, nil
    if c and before then RecordChange(c, before, after) end
    if after.complete or not current then current = after end
end

-- Talents or passive spells changed (respec, a point spent, a new passive):
-- an entry with what changed and the measured stat difference.
local function CommitTalents()
    local after = Capture()
    if Waiting("talents", after) then return end
    pendingTalents, since.talents = nil, nil
    local c = Gear.Char()
    local before = current
    if after.complete then current = after end
    if not c or not before then return end
    local talentsChanged = Gear.Sig(before.talents) ~= Gear.Sig(after.talents)
    local passivesChanged = Gear.Sig(before.passives) ~= Gear.Sig(after.passives)
    if not talentsChanged and not passivesChanged then return end
    SaveSnapshot(c, after, "talents")
    local entry = { kind = "talents", t = after.t, level = after.level, zone = after.zone,
        delta = Measured(before, after), hidden = not after.complete or nil, buffsChanged = before.buffSig ~= after.buffSig or nil,
        levelChanged = before.level ~= after.level or nil, snapTime = after.t }
    if talentsChanged then
        entry.talentsBefore = before.talents and before.talents.summary
        entry.talentsAfter = after.talents and after.talents.summary
        entry.talentsGained, entry.talentsLost = Conditions.TalentDiff(before.talents, after.talents)
    end
    if passivesChanged then
        entry.passivesGained, entry.passivesLost = Conditions.PassiveDiff(before.passives, after.passives)
    end
    AddLedger(c, entry)
end

local function CommitLevel()
    local after = Capture()
    if Waiting("level", after) then return end
    pendingLevel, since.level = nil, nil
    local c = Gear.Char()
    if not c then return end
    local before = current
    SaveSnapshot(c, after, "level")
    AddLedger(c, { kind = "level", t = after.t, level = after.level, zone = after.zone,
        delta = Measured(before, after), hidden = not after.complete or nil,
        buffsChanged = before and before.buffSig ~= after.buffSig or nil, snapTime = after.t })
    if after.complete then current = after end
end

-- At login: a first snapshot, or a change made while the addon was off.
local function LoginCheck()
    local c = Gear.Char()
    if not c then return end
    local cap = Capture()
    local last = Gear.Last(c, "snapshots")
    if not last then
        SaveSnapshot(c, cap, "first")
    elseif not SameItems(last.items, cap.items) then
        RecordChange(c, { items = last.items, stats = last.stats, level = last.level, buffSig = last.buffList or "",
            talents = last.talents, passives = last.passives, form = last.form, weapon = last.weapon }, cap, true)
    end
    local name = S.Call(UnitName, "player")
    c.name = type(name) == "string" and name or c.name
    c.class = select(2, S.CallMulti(2, UnitClass, "player")) or c.class
    c.race = select(2, S.CallMulti(2, UnitRace, "player")) or c.race
    c.faction = S.CallMulti(1, UnitFactionGroup, "player") or c.faction
    c.level = cap.level or c.level
    current = cap
end

function Gear.TakeSnapshot(name)
    local c = Gear.Char()
    if not c then return nil end
    local cap = Capture()
    local snap = SaveSnapshot(c, cap, "manual", (name and name ~= "") and name or nil)
    current = current or cap
    ns.Data.Changed("gear")
    return snap
end

-- index: in Gear.Snapshots (oldest first; a packed record that cannot be
-- read is not there, so the record is found by identity).
function Gear.DeleteSnapshot(key, index)
    local c = db().gear[key]
    -- index: the place in the Gear tab's list (Gear.SnapshotHeads).
    local heads = type(c) == "table" and type(index) == "number" and Gear.SnapshotHeads(c)
    local i = heads and heads.at and heads.at[index]
    if not i then return end
    RemoveAt(c, "snapshots", i)
    ns.Data.Changed("gear")
end

function Gear.DeleteCharacter(key)
    db().gear[key] = nil
    if key == Gear.CharKey() then current = nil end
end

---------------------------------------------------------------------------
-- Where items came from
---------------------------------------------------------------------------
local WINDOW_EVENTS = {
    LOOT_OPENED = { "loot", true }, LOOT_CLOSED = { "loot", false },
    QUEST_COMPLETE = { "quest", true }, QUEST_FINISHED = { "quest", false },
    MERCHANT_SHOW = { "vendor", true }, MERCHANT_CLOSED = { "vendor", false },
    MAIL_SHOW = { "mail", true }, MAIL_CLOSED = { "mail", false },
    TRADE_SHOW = { "trade", true }, TRADE_CLOSED = { "trade", false },
    TRADE_SKILL_SHOW = { "craft", true }, TRADE_SKILL_CLOSE = { "craft", false },
    AUCTION_HOUSE_SHOW = { "auction", true }, AUCTION_HOUSE_CLOSED = { "auction", false },
}
local SOURCE_ORDER = { "loot", "quest", "vendor", "trade", "craft", "mail", "auction" }

local function CurrentSource()
    local now = GetTime()
    for _, kind in ipairs(SOURCE_ORDER) do
        if context.open[kind] then return kind end
    end
    local best, bestT
    for kind, t in pairs(context.closed) do
        if now - t <= SOURCE_GRACE and (not bestT or t > bestT) then best, bestT = kind, t end
    end
    return best or "other"
end

local function OnWindow(event)
    local w = WINDOW_EVENTS[event]
    local kind, open = w[1], w[2]
    context.open[kind] = open or nil
    if not open then context.closed[kind] = GetTime() end
    if kind == "vendor" and open then context.money = Num(S.Call(GetMoney)) end
    if kind == "quest" and open then
        local title = S.Call(GetTitleText)
        context.quest = type(title) == "string" and title ~= "" and title or nil
    end
    if kind == "loot" and open then
        local name = S.Call(UnitName, "target")
        context.lootFrom = (S.Call(UnitIsDead, "target") and type(name) == "string") and name or nil
    end
end

-- Gear never sits in the reagent bag.
local function EachBagLink(fn)
    ns.Utils.EachBagSlot(function(_, _, link) fn(link) end, "general")
end

local function IsGear(link)
    local _, equipLoc = Gear.ItemBasics(link)
    return type(equipLoc) == "string" and equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE"
        and equipLoc ~= "INVTYPE_BAG" and equipLoc ~= "INVTYPE_AMMO" and equipLoc ~= "INVTYPE_QUIVER"
end

function Gear.ScanBags()
    local c = Gear.Char()
    if not c then return end
    local baseline = not c.baseline
    local kind = CurrentSource()
    local added = false
    EachBagLink(function(link)
        if not IsGear(link) or Seen(c, link) then return end
        link = Keepable(link)
        MarkSeen(c, link)
        added = true
        if baseline or not db().gearSources then return end
        local a = { t = time(), link = link, kind = kind, zone = ZoneName(), level = Num(S.Call(UnitLevel, "player")) }
        if kind == "quest" then a.detail = context.quest
        elseif kind == "loot" then a.detail = context.lootFrom
        elseif kind == "vendor" and context.money then
            local now = Num(S.Call(GetMoney))
            if now and now < context.money then a.cost = context.money - now end
            context.money = now
        end
        c.acquired[#c.acquired + 1] = a
        if unnamedN > 0 then NameLater(a) end
        Trim(c, "acquired", MAX_ACQUIRED)
        MaybePack(c, "acquired")
    end)
    c.baseline = true
    -- Every loot lands here: windows redraw only when a new item came in.
    if added or baseline then ns.Data.Changed("gear") end
end

---------------------------------------------------------------------------
-- Events and tick
---------------------------------------------------------------------------
local function OnEvent(event, ...)
    if event == "GET_ITEM_INFO_RECEIVED" then
        if unnamedN > 0 then FillNames(tonumber((...))) end
        return
    end
    if not db().gearEnabled then return end
    if WINDOW_EVENTS[event] then
        OnWindow(event)
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        if not current then return end
        pendingBefore = pendingBefore or current
        pendingEquip = GetTime()
        since.equip = since.equip or pendingEquip
    elseif event == "PLAYER_LEVEL_UP" then
        pendingLevel = GetTime()
        since.level = since.level or pendingLevel
    elseif event == "BAG_UPDATE_DELAYED" then
        if current then Gear.ScanBags() end
    elseif event == "PLAYER_ENTERING_WORLD" then
        loginAt = loginAt or GetTime()
    elseif TALENT_EVENT[event] then
        Conditions.Invalidate((event == "SPELLS_CHANGED" or event == "LEARNED_SPELL_IN_TAB") and "passives" or nil)
        if current then
            pendingTalents = GetTime()
            since.talents = since.talents or pendingTalents
        end
    end
end

local function Tick()
    if not db().gearEnabled then return end
    local now = GetTime()
    -- Stats are not final for a moment after login.
    -- Your stats are hidden in combat: measure nothing until it ends.
    if ns.InCombat() then
        lastCombat = now
        return
    end
    if not current and loginAt and now - loginAt >= 3 then
        LoginCheck()
        Gear.ScanBags()
        return
    end
    if not current then return end
    if pendingEquip and now - pendingEquip >= SETTLE then CommitEquip() end
    if pendingLevel and now - pendingLevel >= SETTLE and not pendingEquip then CommitLevel() end
    if pendingTalents and now - pendingTalents >= SETTLE and not pendingEquip and not pendingLevel then CommitTalents() end
    -- Keep "before" fresh (buffs come and go) while nothing is pending.
    if not pendingEquip and not pendingLevel and not pendingTalents and now - lastRefresh >= REFRESH then
        lastRefresh = now
        local cap = Capture()
        if SameItems(cap.items, current.items) then
            KeepNames(cap, current)
            if cap.complete then
                current = cap
                Repair(Gear.Char(), cap)
            end
        else
            -- A change without an event (rare): measure it like one.
            pendingBefore, pendingEquip = current, now
            since.equip = since.equip or now
        end
    end
end

function Gear.Stats(key)
    local c = key and db().gear[key] or Gear.Char()
    if not c then return 0, 0, 0 end
    return Gear.Count(c, "snapshots"), Gear.Count(c, "ledger"), Gear.Count(c, "acquired")
end

function Gear.Characters()
    local out = {}
    for key in pairs(db().gear) do out[#out + 1] = key end
    table.sort(out)
    return out
end

-- Text for a stat value. kind: nil whole number, "pct", "dec".
function Gear.FormatStat(kind, v, signed)
    if v == nil then return "-" end
    local text
    if kind == "pct" then text = string.format("%.2f%%", v)
    elseif kind == "dec" then text = string.format("%.2f", v)
    else text = string.format("%d", math.floor(v + 0.5)) end
    if signed and v > 0 then text = "+" .. text end
    return text
end

function Gear.StatInfo(key)
    for _, s in ipairs(STATS) do
        if s[1] == key then return s[2], s[3] end
    end
    return key, nil
end

-- "Armor +62 · Stamina +4 · Agility -1", biggest first, at most `max`.
function Gear.DeltaText(delta, max, itemStats)
    if not delta then return nil end
    local parts = {}
    for k, v in pairs(delta) do
        local label, kind
        if itemStats then label = Gear.ItemStatLabel(k) else label, kind = Gear.StatInfo(k) end
        parts[#parts + 1] = { label = label, v = v, text = Gear.FormatStat(kind, v, true) }
    end
    table.sort(parts, function(a, b)
        if (a.v > 0) ~= (b.v > 0) then return a.v > 0 end
        return math.abs(a.v) > math.abs(b.v)
    end)
    local out = {}
    for i, p in ipairs(parts) do
        if max and i > max then out[#out + 1] = "..." break end
        out[#out + 1] = (p.v > 0 and "|cff40ff40" or "|cffff5050") .. p.label .. " " .. p.text .. "|r"
    end
    return table.concat(out, "  ")
end

local SOURCE_LABELS = { loot = "Loot", quest = "Quest", vendor = "Vendor", trade = "Trade", craft = "Crafted",
    mail = "Mail", auction = "Auction house", other = "Other" }
function Gear.SourceText(src)
    if not src then return nil end
    local text = SOURCE_LABELS[src.kind] or src.kind
    if src.detail then text = text .. ": " .. src.detail end
    if src.cost and GetCoinTextureString then
        local ok, coins = pcall(GetCoinTextureString, src.cost)
        if ok then text = text .. " (" .. coins .. ")" end
    elseif src.cost then
        text = text .. string.format(" (%dg %ds %dc)", math.floor(src.cost / 10000), math.floor(src.cost / 100) % 100, src.cost % 100)
    end
    if src.zone then text = text .. ", " .. src.zone end
    if src.level then text = text .. ", level " .. src.level end
    return text
end

local function Slash(command, rest)
    if command ~= "gear" and command ~= "character" then return false end
    if command ~= "gear" then
        if ns.GearUI then ns.GearUI.Toggle() end
        return true
    end
    local sub, arg = (rest or ""):match("^(%S*)%s*(.-)$")
    sub = sub:lower()
    if sub == "snap" or sub == "snapshot" then
        local snap = Gear.TakeSnapshot(arg)
        if snap then ns.Print("snapshot taken" .. (snap.name and (": " .. snap.name) or "") .. ".") end
    elseif sub == "status" then
        local snaps, ledger, acquired = Gear.Stats()
        ns.Print(string.format("gear ledger %s: %s, %s, %s with a source.",
            db().gearEnabled and "on" or "off", ns.Plural(snaps, "snapshot"), ns.Plural(ledger, "ledger entry", "ledger entries"),
            ns.Plural(acquired, "item")))
    elseif sub == "on" or sub == "off" then
        db().gearEnabled = sub == "on"
        ns.Print("gear ledger " .. sub .. ".")
    elseif ns.GearUI then
        ns.GearUI.Toggle("gear")
    end
    return true
end

---------------------------------------------------------------------------
-- Settings > Gear
---------------------------------------------------------------------------
local function StatusText()
    local snaps, ledger, acquired = Gear.Stats()
    return string.format("This character: %s, %s, %s with a source. Characters: %d.",
        ns.Plural(snaps, "snapshot"), ns.Plural(ledger, "ledger entry", "ledger entries"), ns.Plural(acquired, "item"), #Gear.Characters())
end

local function BuildSettings(parent, y)
    local W = ns.Options.Widgets
    y = W.Paragraph(parent, y, "A ledger of your gear: snapshots of everything you wear and your character stats, what each "
        .. "change did to your stats (measured before and after, and from the tooltips), level-ups, and where each item "
        .. "came from. Per character; your alts are kept too.", "GameFontHighlightSmall")
    y = W.Checkbox(parent, y, "gearEnabled", "Track my gear and stats",
        "Snapshots on gear changes, level-ups and login.")
    y = W.Checkbox(parent, y, "gearSources", "Note where new items came from",
        "Loot, quest reward, vendor (with the price), mail, trade, crafting or auction house: the window you had open.")
    return y
end

StaticPopupDialogs[ns.POPUP .. "GEAR_SNAPSHOT"] = {
    text = "Name this gear snapshot (optional):",
    button1 = OKAY or "OK",
    button2 = CANCEL or "Cancel",
    hasEditBox = true,
    maxLetters = 40,
    OnAccept = function(self)
        -- The edit box accessor differs between client generations.
        local box = self and ((self.GetEditBox and self:GetEditBox()) or self.editBox or self.EditBox)
        local name = box and box:GetText() or nil
        Gear.TakeSnapshot(name)
        ns.Print("snapshot taken" .. ((name and name ~= "") and (": " .. name) or "") .. ".")
    end,
    EditBoxOnEnterPressed = function(self)
        local parent = self:GetParent()
        StaticPopupDialogs[ns.POPUP .. "GEAR_SNAPSHOT"].OnAccept(parent)
        parent:Hide()
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

StaticPopupDialogs[ns.POPUP .. "GEAR_DELETE"] = {
    text = "Delete all " .. ns.NAME .. " gear data of %s?",
    button1 = YES or "Yes",
    button2 = NO or "No",
    OnAccept = function(self, key)
        if key then Gear.DeleteCharacter(key) end
        ns.Print("gear data deleted.")
        ns.Refresh()
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

ns.Options.AddSection("gear", { status = StatusText, groups = { { label = "Recording", build = BuildSettings } } })

local events = { "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "BAG_UPDATE_DELAYED", "PLAYER_ENTERING_WORLD",
    "GET_ITEM_INFO_RECEIVED" }
for event in pairs(WINDOW_EVENTS) do events[#events + 1] = event end
for _, event in ipairs(Conditions.TALENT_EVENTS) do events[#events + 1] = event end

ns.RegisterModule("Gear", {
    defaults = {
        gearEnabled = true,
        gearSources = true,
        gear = {},
    },
    -- After Store.Load: the settled records packed over the frames after login.
    init = function() Gear.QueuePack() end,
    events = events,
    onEvent = OnEvent,
    tick = Tick,
    slash = Slash,
})
