-- TALOD - Spotter: turns what the game shows (enemy nameplates, your
-- target, your mouseover) into a list of nearby enemy players.
--
-- There is no combat log on WoW Forever and enemy positions cannot be read, so
-- an enemy is "nearby" while its nameplate is up (nameplate distance, ~41 yd at
-- most) and is remembered for panelFadeSeconds after that. Each live entry
-- gets a distance bracket from the range checks every tick.

local ADDON_NAME, ns = ...
local S = ns.Secret
local C = ns.C

local Spotter = {}
ns.Spotter = Spotter

local nearby = {}        -- [key] = entry
local plateKeys = {}     -- [nameplate token] = key
local sorted = {}        -- reused by Spotter.Sorted
local listeners = { spotted = {}, vanished = {}, removed = {}, rekeyed = {} }

Spotter.nearby = nearby

-- fn(entry, source, isNew, revealed) / fn(entry) / fn(entry). revealed: an
-- entry listed while its hostility was hidden now reads as an enemy, the
-- first time this sighting (alerts and the journal act on it as on isNew).
function Spotter.On(kind, fn) listeners[kind][#listeners[kind] + 1] = fn end

local function Emit(kind, ...)
    for _, fn in ipairs(listeners[kind]) do ns.SafeCall(fn, ...) end
end

local STEALTH_CLASSES = { ROGUE = true, DRUID = true }

-- The nameplate token of a unit ("target", "mouseover"), when it has one.
local function PlateToken(unit)
    if unit:find("^nameplate") then return unit end
    if not C_NamePlate or not C_NamePlate.GetNamePlateForUnit then return nil end
    local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
    if not ok or type(plate) ~= "table" then return nil end
    local token = S.Value(rawget(plate, "namePlateUnitToken"))
    if type(token) == "string" then return token end
    return nil
end

local function CopyFacts(entry, f)
    entry.name, entry.realm = f.name or entry.name, f.realm or entry.realm
    entry.className, entry.classFile = f.className or entry.className, f.classFile or entry.classFile
    entry.race, entry.raceFile = f.race or entry.race, f.raceFile or entry.raceFile
    entry.guild = f.guild or entry.guild
    -- What ns.ReadPlayerFacts needs to skip the fixed facts next tick.
    entry.factKey, entry.fullAt = f.key, f.fullAt
    if f.skull then entry.skull, entry.level = true, nil
    elseif f.level then entry.skull, entry.level = nil, f.level end
    -- Read every time: a flag the game hides now is unknown ("PvP: ?"), never
    -- the last readable "not flagged".
    entry.flagged = f.flagged
    if f.rankName then entry.rankName, entry.rankNumber = f.rankName, f.rankNumber end
    entry.hostile = f.hostile
    entry.dead = f.dead
    entry.guid = f.guid or entry.guid
end

-- In a fight the item checks are refused: a bracket read before it is gone
-- (the vanish check reads hi, the panel and the readout lo / hi).
ns.OnRangeRefused(function()
    for _, entry in pairs(nearby) do entry.lo, entry.hi, entry.rangeOK, entry.rangeAt = nil, nil, nil, nil end
end)

local function Probe(entry, unit)
    local lo, hi, ok = ns.ProbeUnitRange(unit)
    entry.lo, entry.hi, entry.rangeOK = lo, hi, ok
    entry.probedAt = GetTime()
    if ok then entry.rangeAt = entry.probedAt end
end

-- A distance not probed for this long is unknown ("? yd"), never the old number.
local RANGE_STALE = 1
-- Plates waiting for a probe this tick (reused): the longest-waiting first, so
-- past C.MAX_RANGE_UNITS every plate still gets its turn.
local probeEntries, probeTokens, probeOrder = {}, {}, {}
local function Older(x, y) return (probeEntries[x].probedAt or 0) < (probeEntries[y].probedAt or 0) end

local function ProbeSome(now)
    local n = #probeEntries
    if n > C.MAX_RANGE_UNITS then
        local order = probeOrder
        for i = #order, n + 1, -1 do order[i] = nil end
        for i = 1, n do order[i] = i end
        table.sort(order, Older)
        for rank, i in ipairs(order) do
            local entry = probeEntries[i]
            if rank <= C.MAX_RANGE_UNITS then
                Probe(entry, probeTokens[i])
            elseif now - (entry.probedAt or 0) > RANGE_STALE then
                entry.lo, entry.hi, entry.rangeOK = nil, nil, nil
            end
        end
    else
        for i = 1, n do Probe(probeEntries[i], probeTokens[i]) end
    end
    for i = n, 1, -1 do probeEntries[i], probeTokens[i] = nil, nil end
end

-- Drops an entry that turned out to be an ally (listed earlier while its
-- hostility was hidden).
local function Forget(key)
    local entry = nearby[key]
    if not entry then return end
    nearby[key] = nil
    for token, k in pairs(plateKeys) do
        if k == key then plateKeys[token] = nil end
    end
    Emit("removed", entry)
end

-- A key made from the player's name (not the GUID, not "?<token>").
local function IsNameKey(key, guid)
    return type(key) == "string" and key ~= guid and key:sub(1, 1) ~= "?"
end

-- The game shows or hides a name while the plate stays up (names go hidden
-- in combat), so one player's key changes: move the entry to the new key
-- instead of listing the player twice. Returns the entry now under newKey.
local function Rekey(entry, newKey, f)
    local oldKey = entry.key
    local confirmed = entry.confirmed
    local held = nearby[newKey]
    nearby[oldKey] = nil
    if held and held ~= entry then
        -- Remembered under that name from earlier: keep one entry.
        held.firstSeen = math.min(held.firstSeen or entry.firstSeen, entry.firstSeen or held.firstSeen)
        held.unit, held.lastSeen = entry.unit, entry.lastSeen
        held.lo, held.hi, held.rangeOK, held.rangeAt = entry.lo, entry.hi, entry.rangeOK, entry.rangeAt
        Emit("removed", entry)
        entry = held
    else
        entry.key = newKey
        nearby[newKey] = entry
    end
    entry.keyed = true
    for token, k in pairs(plateKeys) do
        if k == oldKey then plateKeys[token] = newKey end
    end
    -- The same sighting under a new key: it stays announced (no second alert,
    -- journal row or player record; listeners move what they keep by key).
    -- Only a name on a list (KoS / avoid) changes the verdict: the alert and
    -- journal look at it again, by name.
    local listed = ns.ListOf and IsNameKey(newKey, entry.guid) and ns.ListOf(newKey) or nil
    if listed then entry.confirmed = nil else entry.confirmed = confirmed or entry.confirmed end
    Emit("rekeyed", entry, oldKey, newKey, listed, f)
    return entry
end

-- True when a read under key fkey (GUID fguid) is not the player listed as
-- entry: a readable GUID or a readable name that differs.
local function Someone(entry, fkey, fguid)
    if fguid and entry.guid and fguid ~= entry.guid then return true end
    return IsNameKey(fkey, fguid) and IsNameKey(entry.key, entry.guid) and fkey ~= entry.key
end

-- A listed entry for the player read as f under another key: same GUID, or
-- the plate a target / mouseover read belongs to (unless a readable GUID or
-- name says it is someone else).
local function SamePlayer(f, key, token, unit)
    if f.guid then
        for _, e in pairs(nearby) do
            if e.guid == f.guid and not Someone(e, key, f.guid) then return e end
        end
    end
    if token and token ~= unit then
        local e = plateKeys[token] and nearby[plateKeys[token]]
        if e and not Someone(e, key, f.guid) then return e end
    end
    return nil
end

-- Reads a unit; adds or refreshes its entry. Returns the entry.
function Spotter.Observe(unit, source)
    if not ns.DB().enabled then return nil end
    local f, reason, allyKey = ns.ReadPlayerUnit(unit)
    if reason == "friendly" then
        Forget(allyKey or ("?" .. (PlateToken(unit) or unit)))
        return nil
    end
    if not f then return nil end
    -- A player whose name and GUID are both hidden cannot be told apart from
    -- the next one; it is listed by its nameplate token while visible.
    local key = f.key or ("?" .. unit)
    local token = PlateToken(unit)
    local now = GetTime()
    local entry = nearby[key]
    if not entry then
        entry = SamePlayer(f, key, token, unit)
        if entry then
            if IsNameKey(key, f.guid) and not IsNameKey(entry.key, entry.guid) then entry = Rekey(entry, key, f) end
            key = entry.key
        end
    end
    local isNew = entry == nil or (entry.unit == nil and now - (entry.lastSeen or 0) > (ns.DB().panelFadeSeconds or 60))
    if not entry then
        entry = { key = key, firstSeen = now, keyed = f.key ~= nil }
        nearby[key] = entry
    end
    if isNew then entry.confirmed = nil end
    CopyFacts(entry, f)
    local revealed = not isNew and entry.hostile == true and not entry.confirmed
    if entry.hostile == true then entry.confirmed = true end
    entry.lastSeen = now
    entry.vanished = nil
    entry.source = entry.source or source
    if token then
        if entry.unit and entry.unit ~= token and plateKeys[entry.unit] == key then plateKeys[entry.unit] = nil end
        entry.unit = token
        plateKeys[token] = key
    end
    if token or unit == "target" then Probe(entry, token or unit) end
    entry.score = ns.ThreatScore(entry, entry.lo, entry.hi)
    if isNew then entry.firstSeen = now end
    Emit("spotted", entry, source, isNew, revealed)
    return entry
end

-- After a tick's CopyFacts: an entry whose hostility was hidden until now.
local function Revealed(list, entry)
    if entry.hostile ~= true or entry.confirmed then return list end
    entry.confirmed = true
    list = list or {}
    list[#list + 1] = entry
    return list
end

local function OnPlateRemoved(token, quiet)
    local key = plateKeys[token]
    plateKeys[token] = nil
    local entry = key and nearby[key]
    if not entry or entry.unit ~= token then return end
    entry.unit = nil
    -- A rogue or druid whose nameplate disappears close by, alive, most likely
    -- stealthed (or vanished). Heuristic: logging out or a loading screen look
    -- the same, so it is opt-in and worded as "probably".
    local db = ns.DB()
    if not quiet and db.vanishAlert and STEALTH_CLASSES[entry.classFile or ""] and not entry.dead and entry.hostile
        and entry.hi and entry.hi <= (db.vanishMaxRange or 30) and GetTime() - (entry.rangeAt or 0) < 1.5 then
        entry.vanished = GetTime()
        Emit("vanished", entry)
    end
end

-- Refreshes live entries: facts, distance, score. Drops faded entries.
function Spotter.Tick()
    local now = GetTime()
    local allies, revealed, others
    for token, key in pairs(plateKeys) do
        local entry = nearby[key]
        local f, reason, allyKey
        if entry then f, reason, allyKey = ns.ReadPlayerUnit(token, entry) end
        local same = f ~= nil
        if f and f.key and f.key ~= key then
            if Someone(entry, f.key, f.guid) then
                -- Someone else holds the token now: list them.
                same = false
                others = others or {}
                others[#others + 1] = token
            elseif IsNameKey(f.key, f.guid) and not IsNameKey(key, entry.guid) then
                -- Same player; the name is readable now.
                entry = Rekey(entry, f.key, f)
            end
            -- Same player whose name turned hidden: keep the name's entry.
        end
        if reason == "friendly" and (allyKey == key or (allyKey == nil and key == "?" .. token)) then
            allies = allies or {}
            allies[#allies + 1] = key
        elseif not f and reason == "restricted" and entry then
            -- The game hid this read (UnitExists / UnitIsPlayer secret): the
            -- plate is still up, so the player stays in view; the distance is
            -- unknown this tick. Only NAME_PLATE_UNIT_REMOVED or another
            -- player on the token drops the link.
            entry.lastSeen = now
            entry.lo, entry.hi, entry.rangeOK = nil, nil, nil
        elseif not same then
            -- The token now belongs to someone else (or no one).
            if plateKeys[token] == key then plateKeys[token] = nil end
            if entry and entry.unit == token then entry.unit = nil end
        else
            CopyFacts(entry, f)
            revealed = Revealed(revealed, entry)
            entry.lastSeen = now
            probeEntries[#probeEntries + 1], probeTokens[#probeTokens + 1] = entry, token
        end
    end
    ProbeSome(now)
    if allies then
        for _, key in ipairs(allies) do Forget(key) end
    end
    for _, token in ipairs(others or {}) do Spotter.Observe(token, "nameplate") end
    -- An enemy target without a nameplate (off screen, plates off) still has
    -- a distance.
    local tf = ns.ReadPlayerUnit("target")
    if tf and tf.key and nearby[tf.key] and not nearby[tf.key].unit then
        local entry = nearby[tf.key]
        CopyFacts(entry, tf)
        revealed = Revealed(revealed, entry)
        entry.lastSeen = now
        Probe(entry, "target")
    end
    local fade = ns.DB().panelFadeSeconds or 60
    for key, entry in pairs(nearby) do
        if not entry.unit and now - (entry.lastSeen or 0) > fade then
            nearby[key] = nil
            Emit("removed", entry)
        else
            entry.score = ns.ThreatScore(entry, entry.unit and entry.lo, entry.unit and entry.hi)
        end
    end
    -- Emitted after the loops: listeners may read the list.
    for _, entry in ipairs(revealed or {}) do
        if nearby[entry.key] == entry then Emit("spotted", entry, entry.unit and "nameplate" or "target", false, true) end
    end
end

local function ByThreat(a, b)
    local la, lb = a.unit ~= nil, b.unit ~= nil
    if la ~= lb then return la end
    if la then
        if (a.score or 0) ~= (b.score or 0) then return (a.score or 0) > (b.score or 0) end
        -- An unknown distance sorts as near, never after a known far one.
        return (a.lo or a.hi or C.UNKNOWN_RANGE) < (b.lo or b.hi or C.UNKNOWN_RANGE)
    end
    return (a.lastSeen or 0) > (b.lastSeen or 0)
end

-- Live entries by threat, then remembered ones by recency. Reused table.
function Spotter.Sorted()
    for i = #sorted, 1, -1 do sorted[i] = nil end
    for _, entry in pairs(nearby) do sorted[#sorted + 1] = entry end
    table.sort(sorted, ByThreat)
    return sorted
end

function Spotter.Count()
    local live, total = 0, 0
    for _, entry in pairs(nearby) do
        total = total + 1
        if entry.unit then live = live + 1 end
    end
    return live, total
end

function Spotter.Get(key) return key and nearby[key] end

function Spotter.Clear()
    for key in pairs(nearby) do nearby[key] = nil end
    for token in pairs(plateKeys) do plateKeys[token] = nil end
end

-- Picks up nameplates that were already visible at login or /reload.
function Spotter.ScanPlates()
    for i = 1, 40 do
        local token = "nameplate" .. i
        if S.Call(UnitExists, token) then Spotter.Observe(token, "nameplate") end
    end
end

function Spotter.OnEvent(event, unit)
    if event == "NAME_PLATE_UNIT_ADDED" then
        if unit then Spotter.Observe(unit, "nameplate") end
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        if unit then OnPlateRemoved(unit) end
    elseif event == "PLAYER_TARGET_CHANGED" then
        Spotter.Observe("target", "target")
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        Spotter.Observe("mouseover", "mouseover")
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Nameplate tokens do not survive a loading screen.
        for token in pairs(plateKeys) do OnPlateRemoved(token, true) end
        Spotter.ScanPlates()
    end
end

Spotter.EVENTS = { "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "PLAYER_TARGET_CHANGED",
    "UPDATE_MOUSEOVER_UNIT", "PLAYER_ENTERING_WORLD" }
