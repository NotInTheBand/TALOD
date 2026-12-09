-- The Overview: the Enemies nearby panel's filter tabs. Each tab is a saved
-- filter (which kinds of unit, which columns, the sort) over the units around
-- you, found through nameplates, your target, your mouseover and your group.
-- The first tab, Enemies, is today's panel (Panel.lua draws it); the other
-- tabs are dense rows with columns, drawn here.
--
-- Display only. Nothing here targets, casts or presses anything: a row click
-- targets through Panel.lua's secure buttons, placed out of combat only.
-- Highlights state facts (most targeted by your group, losing health
-- fastest, the raid marker); one optional highlight, Suggested, marks at most
-- one row and is built only from your group's targets and raid markers,
-- never from a value the game hides.

local ADDON_NAME, ns = ...
local S = ns.Secret
local Style = ns.Style

local OV = {}
ns.Overview = OV

local function db() return ns.DB() end

local ROW_HEIGHT = 18
OV.ROW_HEIGHT = ROW_HEIGHT
OV.STRIP = 20        -- the tab strip under the title bar
OV.COLHEAD = 16      -- the column headers
OV.MAX_CUSTOM = 3    -- tabs of your own
local NAME_MIN = 120 -- the Name column never gets narrower than this
local PLATE_PROBES = 6 -- range checks on other units' nameplates per tick

---------------------------------------------------------------------------
-- Tabs
---------------------------------------------------------------------------
OV.KINDS = {
    { "enemyPlayers", "Enemy players" }, { "friendlyPlayers", "Friendly players" }, { "groupMembers", "Group members" },
    { "hostileNPCs", "Hostile NPCs", npc = true }, { "neutralNPCs", "Neutral NPCs", npc = true },
    { "friendlyNPCs", "Friendly NPCs", npc = true },
}
OV.ONLY = { { "combat", "Only in combat" }, { "targetingGroup", "Only targeting your group" }, { "noCritters", "Hide pets" } }

-- wide / narrow: the column's width on a wide and on a narrow piece; fold:
-- the order columns hide in when the piece is too narrow (lowest first).
OV.COLUMNS = {
    { id = "range", label = "Range", wide = 62, narrow = 62, always = true },
    { id = "name", label = "Name", always = true },
    { id = "health", label = "Health", wide = 84, narrow = 64, fold = 6 },
    { id = "power", label = "Power", wide = 46, narrow = 46, fold = 4 },
    { id = "casting", label = "Casting", wide = 112, narrow = 94, fold = 2 },
    { id = "target", label = "Target", wide = 96, narrow = 80, fold = 3 },
    { id = "by", label = "Targeted by", short = "By", wide = 64, narrow = 46, fold = 5 },
    { id = "tags", label = "Tags", wide = 244, narrow = 94, fold = 7 },
    { id = "auras", label = "Auras", wide = 112, narrow = 94, fold = 1 },
}
local COLUMN = {}
for _, c in ipairs(OV.COLUMNS) do COLUMN[c.id] = c end
OV.COLUMN = COLUMN

local ALL_KINDS = { enemyPlayers = true, friendlyPlayers = true, groupMembers = true, hostileNPCs = true, neutralNPCs = true, friendlyNPCs = true }
local FIGHT_COLS = { range = true, name = true, health = true, power = true, casting = true, target = true, by = true, tags = true }
local CALM_COLS = { range = true, name = true, health = true, power = true, target = true, tags = true }

OV.BUILTIN = {
    { id = "enemies", name = "Enemies", layout = "enemies", kinds = { enemyPlayers = true }, only = {},
        cols = { range = true, name = true, health = true, tags = true }, sort = "threat" },
    { id = "combat", name = "Combat", kinds = { enemyPlayers = true, hostileNPCs = true }, only = { combat = true, noCritters = true },
        cols = FIGHT_COLS, sort = "range" },
    { id = "group", name = "Group targets", words = { "group" }, kinds = ALL_KINDS, only = { noCritters = true }, groupTargets = true,
        cols = FIGHT_COLS, sort = "range" },
    { id = "friendly", name = "Friendly", kinds = { friendlyPlayers = true, groupMembers = true, friendlyNPCs = true }, only = {},
        cols = CALM_COLS, sort = "range" },
    { id = "all", name = "All", kinds = ALL_KINDS, only = {}, cols = CALM_COLS, sort = "range" },
}
local BUILTIN = {}
for _, t in ipairs(OV.BUILTIN) do BUILTIN[t.id] = t t.builtin = true end

-- The saved tabs (overviewTabs): edit[id] = the built-in tab's own kinds,
-- only, cols, sort, desc once you changed them; hidden[id] = true; custom =
-- your own tabs { id, name, kinds, only, cols, sort, desc }; order = ids.
local function Saved()
    local d = db()
    if type(d.overviewTabs) ~= "table" then d.overviewTabs = {} end
    return d.overviewTabs
end

local function Copy(t)
    local out = {}
    for k, v in pairs(t or {}) do out[k] = v end
    return out
end

local defs = {}   -- id -> the resolved tab (rebuilt when the saved tabs change)
local defsStamp

local function Resolve(base, edit)
    local t = defs[base.id] or {}
    for k in pairs(t) do t[k] = nil end
    for k, v in pairs(base) do t[k] = v end
    if type(edit) == "table" then
        for _, k in ipairs({ "kinds", "only", "cols" }) do
            if type(edit[k]) == "table" then t[k] = edit[k] end
        end
        if type(edit.sort) == "string" then t.sort = edit.sort end
        t.desc = edit.desc and true or nil
    end
    t.kinds, t.only, t.cols = t.kinds or {}, t.only or {}, t.cols or {}
    t.layout = t.layout or "wide"
    defs[base.id] = t
    return t
end

local function Customs()
    local list = Saved().custom
    if type(list) ~= "table" then return {} end
    return list
end

-- Every tab, in strip order (hidden built-ins left out unless all is set).
local tabList, allList = {}, {}
function OV.Tabs(all)
    local saved = Saved()
    local stamp = tostring(saved.stamp or 0)
    if defsStamp ~= stamp or #tabList == 0 then
        defsStamp = stamp
        for i = #allList, 1, -1 do allList[i] = nil end
        local edits = type(saved.edit) == "table" and saved.edit or {}
        local byId = {}
        for _, b in ipairs(OV.BUILTIN) do byId[b.id] = Resolve(b, edits[b.id]) end
        for _, c in ipairs(Customs()) do
            if type(c) == "table" and type(c.id) == "string" and not BUILTIN[c.id] then
                byId[c.id] = Resolve({ id = c.id, name = tostring(c.name or "?"), custom = true }, c)
            end
        end
        local seen = {}
        for _, id in ipairs(type(saved.order) == "table" and saved.order or {}) do
            if byId[id] and not seen[id] then allList[#allList + 1], seen[id] = byId[id], true end
        end
        for _, b in ipairs(OV.BUILTIN) do
            if not seen[b.id] then allList[#allList + 1], seen[b.id] = byId[b.id], true end
        end
        for _, c in ipairs(Customs()) do
            if type(c) == "table" and byId[c.id] and not seen[c.id] then allList[#allList + 1], seen[c.id] = byId[c.id], true end
        end
        for i = #tabList, 1, -1 do tabList[i] = nil end
        local hidden = type(saved.hidden) == "table" and saved.hidden or {}
        for _, t in ipairs(allList) do
            if not hidden[t.id] then tabList[#tabList + 1] = t end
        end
    end
    return all and allList or tabList
end

local function Changed()
    local saved = Saved()
    saved.stamp = (tonumber(saved.stamp) or 0) + 1
    if ns.Refresh then ns.Refresh() end
end

function OV.Def(id)
    for _, t in ipairs(OV.Tabs(true)) do
        if t.id == id then return t end
    end
    return nil
end

local function CharKey() return ns.Store and ns.Store.CharKey and ns.Store.CharKey() or "?" end

function OV.Current()
    local d = db()
    local id = type(d.overviewTab) == "table" and d.overviewTab[CharKey()] or nil
    local hidden = type(Saved().hidden) == "table" and Saved().hidden or {}
    local t = id and not hidden[id] and OV.Def(id)
    return t or OV.Tabs()[1] or OV.Def("enemies")
end

function OV.Select(id)
    local d = db()
    if type(d.overviewTab) ~= "table" then d.overviewTab = {} end
    if not OV.Def(id) then return false end
    d.overviewTab[CharKey()] = id
    if ns.Refresh then ns.Refresh() end
    return true
end

-- A typed tab: its id, a short word of it ("group") or its name.
function OV.Find(word)
    word = tostring(word or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if word == "" then return nil end
    for _, t in ipairs(OV.Tabs(true)) do
        if t.id == word or tostring(t.name):lower() == word then return t end
        for _, w in ipairs(t.words or {}) do
            if w == word then return t end
        end
    end
    return nil
end

-- Writes one of a tab's fields: a built-in tab keeps its edits apart.
local function Edit(def, field, value)
    local saved = Saved()
    if def.custom then
        for _, c in ipairs(Customs()) do
            if c.id == def.id then c[field] = value end
        end
    else
        if type(saved.edit) ~= "table" then saved.edit = {} end
        local e = saved.edit[def.id]
        if type(e) ~= "table" then e = {} saved.edit[def.id] = e end
        e[field] = value
    end
    Changed()
end

function OV.Toggle(def, field, key)
    local t = Copy(def[field])
    t[key] = not t[key] or nil
    if field == "cols" then t.range, t.name = true, true end
    Edit(def, field, t)
end

-- A tab's columns with their widths: true = on at its default share, a
-- number = on at the share a dragged column line left (OverviewUI).
function OV.SetCols(def, cols)
    local t = Copy(cols)
    t.range, t.name = t.range or true, t.name or true
    Edit(def, "cols", t)
end

function OV.SetSort(def, key)
    if def.sort == key then
        Edit(def, "desc", not def.desc or nil)
    else
        local saved = Saved()
        Edit(def, "sort", key)
        if def.custom then Edit(def, "desc", nil)
        elseif type(saved.edit) == "table" and saved.edit[def.id] then saved.edit[def.id].desc = nil Changed() end
    end
end

function OV.Hide(def, hide)
    if def.custom then return end
    local saved = Saved()
    if type(saved.hidden) ~= "table" then saved.hidden = {} end
    saved.hidden[def.id] = hide and true or nil
    -- Never hide the last tab.
    if hide and #OV.Tabs() <= 1 then saved.hidden[def.id] = nil end
    Changed()
end

function OV.Add(from)
    local saved = Saved()
    if type(saved.custom) ~= "table" then saved.custom = {} end
    if #saved.custom >= OV.MAX_CUSTOM then return nil end
    local n = 1
    while OV.Def("u" .. n) do n = n + 1 end
    from = from or OV.Current()
    local t = { id = "u" .. n, name = "My tab " .. n, kinds = Copy(from.kinds), only = Copy(from.only),
        cols = Copy(from.cols), sort = from.sort ~= "threat" and from.sort or "range", desc = from.desc }
    saved.custom[#saved.custom + 1] = t
    Changed()
    OV.Select(t.id)
    return t
end

function OV.Rename(def, name)
    name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if not def.custom or name == "" then return false end
    Edit(def, "name", name:sub(1, 24))
    return true
end

function OV.Delete(def)
    if not def.custom then return end
    local list = Customs()
    for i = #list, 1, -1 do
        if list[i].id == def.id then table.remove(list, i) end
    end
    Changed()
end

-- One place to the left (the first goes to the end).
-- Where a tab sits in the strip: its place and how many there are.
function OV.Place(def)
    local tabs = OV.Tabs(true)
    for i, t in ipairs(tabs) do
        if t.id == def.id then return i, #tabs end
    end
    return nil, #tabs
end

-- Moves a tab one place left (step -1) or right (step 1); not past the ends.
function OV.Move(def, step)
    step = step == 1 and 1 or -1
    local ids = {}
    for _, t in ipairs(OV.Tabs(true)) do ids[#ids + 1] = t.id end
    for i, id in ipairs(ids) do
        if id == def.id then
            local to = i + step
            if to < 1 or to > #ids then return false end
            ids[i], ids[to] = ids[to], ids[i]
            break
        end
    end
    Saved().order = ids
    Changed()
    return true
end

StaticPopupDialogs[ns.POPUP .. "OVERVIEW_RENAME"] = {
    text = "Name this tab",
    button1 = OKAY or "OK",
    button2 = CANCEL or "Cancel",
    hasEditBox = true,
    maxLetters = 24,
    OnShow = function(self, data)
        local box = self and (self.editBox or (self.GetEditBox and self:GetEditBox()))
        if box and data then box:SetText(data.name or "") box:HighlightText() end
    end,
    OnAccept = function(self, data)
        local box = self and (self.editBox or (self.GetEditBox and self:GetEditBox()))
        if box and data then OV.Rename(data, box:GetText()) end
    end,
    EditBoxOnEnterPressed = function(self, data)
        if data then OV.Rename(data, self:GetText()) end
        self:GetParent():Hide()
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
}

---------------------------------------------------------------------------
-- Units: enemy players from the Spotter; everything else from nameplates
-- and your group's unit tokens.
---------------------------------------------------------------------------
local plateTokens, plateIndex = {}, {}   -- the nameplate tokens in view, in order
local plateEntries = {}                  -- token -> its entry (reused)
local groupEntries = {}                  -- group token -> its entry (reused)
local others = {}                        -- this tick's non-Spotter entries
local probeAt = 0

local function AddPlate(token)
    if type(token) ~= "string" or plateIndex[token] then return end
    plateTokens[#plateTokens + 1] = token
    plateIndex[token] = #plateTokens
end

local function RemovePlate(token)
    local i = plateIndex[token]
    if not i then return end
    table.remove(plateTokens, i)
    plateIndex[token] = nil
    for j = i, #plateTokens do plateIndex[plateTokens[j]] = j end
    local e = plateEntries[token]
    if e then e.unit, e.lo, e.hi, e.rangeOK = nil, nil, nil, nil end
end

-- In a fight the item checks are refused: a bracket read before it is gone.
local function DropRanges(t)
    for _, e in pairs(t) do e.lo, e.hi, e.rangeOK = nil, nil, nil end
end
ns.OnRangeRefused(function() DropRanges(plateEntries) DropRanges(groupEntries) end)

local function ScanPlates()
    for i = #plateTokens, 1, -1 do RemovePlate(plateTokens[i]) end
    for i = 1, 40 do
        local token = "nameplate" .. i
        local exists, secret = S.Call(UnitExists, token)
        if exists or secret then AddPlate(token) end
    end
end

local PARTY, RAID = {}, {}
local TARGET_OF = {}
for i = 1, 4 do PARTY[i] = "party" .. i end
for i = 1, 40 do RAID[i] = "raid" .. i end
for _, list in ipairs({ PARTY, RAID }) do
    for _, tok in ipairs(list) do TARGET_OF[tok] = tok .. "target" end
end
for i = 1, 40 do TARGET_OF["nameplate" .. i] = "nameplate" .. i .. "target" end
TARGET_OF.player = "playertarget"
OV.TARGET_OF = TARGET_OF

local function GroupList()
    local raid = type(IsInRaid) == "function" and IsInRaid()
    local n = type(GetNumGroupMembers) == "function" and (GetNumGroupMembers() or 0) or 0
    if raid then return RAID, math.min(n, 40) end
    return PARTY, math.min(math.max(n - 1, 0), 4)
end

-- Your group's targets this tick: GUID -> how many members (you not counted)
-- target it, and whether any member's target is hidden.
local group = { count = {}, members = {}, size = 1, hidden = false, you = nil, youHidden = false }
OV.group = group

local function ReadGroup()
    local count, members = group.count, group.members
    for k in pairs(count) do count[k] = nil end
    for k in pairs(members) do members[k] = nil end
    group.hidden, group.size = false, 1
    local you, youSecret = S.Call(UnitGUID, "target")
    group.you, group.youHidden = (not youSecret) and you or nil, youSecret and true or false
    local me = S.Call(UnitGUID, "player")
    local list, n = GroupList()
    for i = 1, n do
        local tok = list[i]
        local exists, eSecret = S.Call(UnitExists, tok)
        if eSecret then group.hidden = true end
        local guid, gSecret = S.Call(UnitGUID, tok)
        if exists and not (guid and me and guid == me) then
            group.size = group.size + 1
            if guid and not gSecret then members[guid] = tok end
            local tg, tSecret = S.Call(UnitGUID, TARGET_OF[tok])
            if tSecret then
                group.hidden = true
            elseif tg then
                count[tg] = (count[tg] or 0) + 1
            end
        end
    end
end

local function Kind(e)
    return e.ovKind or ((e.hostile == nil) and "hiddenPlayer" or "enemyPlayers")
end
OV.Kind = Kind

local function IsNPCKind(kind) return kind == "hostileNPCs" or kind == "neutralNPCs" or kind == "friendlyNPCs" end

-- A nameplate that is not an enemy player (the Spotter has those).
local function ReadPlate(token, now)
    -- Who it is first: enemy players (the Spotter's), your group and, with
    -- NPCs off, every NPC are left before anything else is read.
    local isPlayer, pSecret = S.Call(UnitIsPlayer, token)
    if pSecret then return nil end
    if isPlayer then
        local f, why = ns.ReadPlayerUnit(token)
        if f or why ~= "friendly" then return nil end   -- an enemy player (or hidden): the Spotter lists it
        local inParty = (type(UnitInParty) == "function" and S.Call(UnitInParty, token))
            or (type(UnitInRaid) == "function" and S.Call(UnitInRaid, token))
        if inParty then return nil end                   -- your group: listed from its group token
    elseif not db().overviewNPCs then
        return nil
    end
    local e = plateEntries[token]
    if not e then e = { ovPlate = true } plateEntries[token] = e end
    e.unit, e.lastSeen = token, now
    local guid, gSecret = S.Call(UnitGUID, token)
    e.guid, e.guidHidden = (not gSecret) and guid or nil, gSecret and true or false
    local id = e.guid or token
    if e.keyOf ~= id then
        e.keyOf, e.key = id, "plate:" .. id
        e.lo, e.hi, e.rangeOK = nil, nil, nil          -- another unit: its range is not read yet
    end
    -- Forever: the second value is the surname (a realm on other clients).
    e.name, e.realm = S.CallMulti(2, UnitName, token)
    if not isPlayer then e.realm = nil end
    local _, classFile = S.CallMulti(2, UnitClass, token)
    local level, lSecret = S.Call(UnitLevel, token)
    e.level, e.skull = nil, nil
    if not lSecret and type(level) == "number" then
        if level < 0 then e.skull = true elseif level > 0 then e.level = level end
    end
    e.pet, e.dead, e.deadHidden = nil, nil, nil
    if isPlayer then
        e.classFile, e.hostile, e.ovKind = classFile, false, "friendlyPlayers"
        return e
    end
    e.classFile = nil
    -- A dead NPC reads "dead" and is never suggested; a hidden death is a hidden input.
    local dead, dSecret = S.Call(UnitIsDeadOrGhost, token)
    e.dead, e.deadHidden = (not dSecret) and dead == true or nil, dSecret and true or nil
    local reaction, rSecret = S.Call(UnitReaction, token, "player")
    if rSecret or type(reaction) ~= "number" then
        e.hostile, e.ovKind = nil, "hostileNPCs"         -- hidden: under every NPC tab, marked "?"
    elseif reaction <= 3 then
        e.hostile, e.ovKind = true, "hostileNPCs"
    elseif reaction == 4 then
        e.hostile, e.ovKind = false, "neutralNPCs"
    else
        e.hostile, e.ovKind = false, "friendlyNPCs"
    end
    if type(UnitPlayerControlled) == "function" and S.Call(UnitPlayerControlled, token) then e.pet = true end
    return e
end

local function ReadMember(tok, now)
    local e = groupEntries[tok]
    if not e then e = { ovGroup = true } groupEntries[tok] = e end
    e.unit, e.lastSeen = tok, now
    local guid, gSecret = S.Call(UnitGUID, tok)
    local was, wasHidden = e.guid, e.guidHidden
    e.guid, e.guidHidden = (not gSecret) and guid or nil, gSecret and true or false
    -- Another member on this token (or one we cannot tell): its range is not read yet.
    if e.guidHidden or wasHidden or was ~= e.guid then e.lo, e.hi, e.rangeOK = nil, nil, nil end
    e.key = "group:" .. tok
    e.name, e.realm = S.CallMulti(2, UnitName, tok)
    local _, classFile = S.CallMulti(2, UnitClass, tok)
    e.classFile = classFile
    local level = S.Call(UnitLevel, tok)
    e.level = type(level) == "number" and level > 0 and level or nil
    e.hostile, e.ovKind = false, "groupMembers"
    return e
end

-- Refreshes the non-Spotter entries; range checks a few per tick. The
-- group is read in full when the tab shows it, else one tick in four (only
-- the other tabs' counts use it then; those lag a few ticks anyway).
local readsSince
local function ReadOthers(now, wantMembers)
    for i = #others, 1, -1 do others[i] = nil end
    for _, token in ipairs(plateTokens) do
        local exists, secret = S.Call(UnitExists, token)
        if exists or secret then
            local e = ReadPlate(token, now)
            if e then others[#others + 1] = e end
        end
    end
    local list, n = GroupList()
    readsSince = (readsSince or 3) + 1
    if wantMembers or readsSince >= 4 then
        readsSince = 0
        local me = S.Call(UnitGUID, "player")
        for i = 1, n do
            local tok = list[i]
            local e = groupEntries[tok]
            if e then e.ovListed = false end
            if S.Call(UnitExists, tok) then
                e = ReadMember(tok, now)
                e.ovListed = not (e.guid and me and e.guid == me)
                if e.ovListed then others[#others + 1] = e end
            end
        end
    else
        for i = 1, n do
            local e = groupEntries[list[i]]
            if e and e.ovListed then others[#others + 1] = e end
        end
    end
    -- Oldest checks first, at most PLATE_PROBES a tick.
    local probes = 0
    for _ = 1, #others do
        if probes >= PLATE_PROBES then break end
        probeAt = probeAt % #others + 1
        local e = others[probeAt]
        if e and e.unit then
            e.lo, e.hi, e.rangeOK = ns.ProbeUnitRange(e.unit)
            probes = probes + 1
        end
    end
end

---------------------------------------------------------------------------
-- Filters
---------------------------------------------------------------------------
local tickId = 0
local facts = setmetatable({}, { __mode = "k" })   -- entry -> this tick's facts
OV.facts = facts

local function Facts(e)
    local f = facts[e]
    if not f then f = {} facts[e] = f end
    if f.tick ~= tickId then
        f.tick = tickId
        f.combat, f.combatHidden, f.tgt, f.tgtHidden = nil, false, nil, false
        f.read = false
    end
    return f
end

-- Reads a live unit's combat state and target once per tick.
local function ReadUnitFacts(e, f)
    if f.read or not e.unit then return end
    f.read = true
    local c, cSecret = S.Call(UnitAffectingCombat, e.unit)
    f.combat, f.combatHidden = (not cSecret) and c == true, cSecret and true or false
    local tg, tSecret = S.Call(UnitGUID, TARGET_OF[e.unit] or (e.unit .. "target"))
    f.tgt, f.tgtHidden = (not tSecret) and tg or nil, tSecret and true or false
end

local function TargetedBy(e)
    local guid = e.guid
    if not guid then return 0, false end
    return group.count[guid] or 0, group.you ~= nil and group.you == guid
end

function OV.Passes(def, e)
    local kind = Kind(e)
    local kinds = def.kinds
    if kind == "hiddenPlayer" then
        -- Hidden hostility: under every tab that shows any player kind.
        if not (kinds.enemyPlayers or kinds.friendlyPlayers or kinds.groupMembers) then return false end
    elseif IsNPCKind(kind) and e.hostile == nil then
        if not (kinds.hostileNPCs or kinds.neutralNPCs or kinds.friendlyNPCs) then return false end
    elseif not kinds[kind] then
        return false
    end
    if IsNPCKind(kind) and not db().overviewNPCs then return false end
    local only = def.only
    if only.noCritters and e.pet then return false end
    if not e.unit then
        -- Out of view: nothing new to read; kept while the Spotter keeps it.
        return not def.groupTargets
    end
    local f = Facts(e)
    if only.combat or only.targetingGroup then ReadUnitFacts(e, f) end
    -- A hidden value never filters a unit out.
    if only.combat and not f.combatHidden and not f.combat then return false end
    if only.targetingGroup and not f.tgtHidden then
        local tg = f.tgt
        local me = S.Call(UnitGUID, "player")
        if not (tg and ((me and tg == me) or group.members[tg])) then return false end
    end
    if def.groupTargets then
        if e.guidHidden or group.hidden or group.youHidden then return true end
        local by, you = TargetedBy(e)
        if by == 0 and not you then return false end
    end
    return true
end

-- The tab's units: the Spotter's (in its threat order), then the others.
local lists = {}
function OV.Collect(def, out)
    out = out or lists[def.id]
    if not out then out = {} lists[def.id] = out end
    for i = #out, 1, -1 do out[i] = nil end
    if ns.Spotter then
        for _, e in ipairs(ns.Spotter.Sorted()) do
            if OV.Passes(def, e) then out[#out + 1] = e end
        end
    end
    for _, e in ipairs(others) do
        if OV.Passes(def, e) then out[#out + 1] = e end
    end
    return out
end

---------------------------------------------------------------------------
-- Facts and the suggestion
---------------------------------------------------------------------------
local hist = {}   -- key -> { at = {}, pct = {}, n, last } (health percent samples)
local HIST = 21   -- 5 s at 4 ticks a second

local function Sample(e, now)
    if not e.unit or e.dead then return nil end
    local hp, hpRaw = S.CallRaw(UnitHealth, e.unit)
    local max, maxRaw = S.CallRaw(UnitHealthMax, e.unit)
    -- Kept for the row's draw in the same frame (OV.KnownHealth): one read.
    local f = facts[e]
    if f then f.hpAt, f.hpUnit, f.hp, f.hpRaw, f.hpMax, f.hpMaxRaw = now, e.unit, hp, hpRaw, max, maxRaw end
    if type(hpRaw) ~= "nil" or type(maxRaw) ~= "nil" or type(hp) ~= "number" or type(max) ~= "number" or max <= 0 then return nil end
    local pct = hp / max * 100
    local key = e.guid or e.key
    local h = hist[key]
    if not h then h = { at = {}, pct = {}, n = 0 } hist[key] = h end
    h.n = h.n % HIST + 1
    h.at[h.n], h.pct[h.n], h.last = now, pct, now
    -- Newest to oldest round the ring; the first sample past the window ends it.
    local limit = (db().overviewDropWindow or 3) + 0.01
    local top, at, pcts, j = pct, h.at, h.pct, h.n
    for _ = 1, HIST do
        local t = at[j]
        if not t or now - t > limit then break end
        if pcts[j] > top then top = pcts[j] end
        j = j == 1 and HIST or j - 1
    end
    return top - pct, pct
end

local function SweepHist(now)
    for key, h in pairs(hist) do
        if now - (h.last or 0) > 10 then hist[key] = nil end
    end
end

local function Marker(e)
    if not e.unit or type(GetRaidTargetIndex) ~= "function" then return nil, false end
    local idx, secret = S.Call(GetRaidTargetIndex, e.unit)
    if secret then return nil, true end
    return type(idx) == "number" and idx or nil, false
end

-- The marker names in the game's own words (RAID_TARGET_1 .. 8), these where it has none.
OV.MARKER_NAMES = { "Star", "Circle", "Diamond", "Triangle", "Moon", "Square", "Cross", "Skull" }
function OV.MarkerName(i)
    local s = _G["RAID_TARGET_" .. tostring(i)]
    if type(s) == "string" and s ~= "" then return s end
    return OV.MARKER_NAMES[i] or "?"
end

-- What the suggestion's "left out" count counts: units it would rank (on
-- screen, alive, not friendly) whose hostility, target, raid marker or death
-- the game hides, or all of them while your group's targets are hidden. A
-- hidden health, power or cast is not an input, so it is not counted.
function OV.LeftOutLine(n)
    return (n == 1 and "1 unit" or (n .. " units")) .. " left out: the game hides a value the suggestion needs."
end
OV.LEFT_OUT_NOTE = "A unit is left out, never ranked low, when the game hides its hostility, target, raid marker"
    .. " or death, or your group's targets."
-- Forever: no plain health and no group counts on any unit, so the suggestion
-- reads raid markers and "Targeting you" (when plain) only.
OV.LEFT_OUT_NOTE_MARKERS = "A unit is left out, never ranked low, when the game hides its hostility, raid marker or death."
function OV.MarkersOnly() return ns.IS_FOREVER == true end
-- Read once per Compute so the per-row text needs no call.
local markersOnlyNow = ns.IS_FOREVER == true
function OV.LeftOutNote() return OV.MarkersOnly() and OV.LEFT_OUT_NOTE_MARKERS or OV.LEFT_OUT_NOTE end

local result = { suggested = nil, hidden = 0, candidates = 0, most = nil, losing = nil, marked = nil }
OV.result = result

-- Facts for the list on screen: at most one row per highlight kind, then
-- the suggestion (setting on), which reads only readable inputs.
function OV.Compute(def, list, now)
    now = now or GetTime()
    result.suggested, result.most, result.losing, result.marked = nil, nil, nil, nil
    result.hidden, result.candidates = 0, 0
    markersOnlyNow = OV.MarkersOnly()
    local mostN, mostTie, dropTop, dropTie, markTop, markTie = 0, false, 0, false, 0, false
    for _, e in ipairs(list) do
        local f = Facts(e)
        f.by, f.you = TargetedBy(e)
        f.marker, f.markerHidden = Marker(e)
        f.drop, f.pct = nil, nil
        if e.unit then
            f.drop, f.pct = Sample(e, now)
            local total = f.by + (f.you and 1 or 0)
            if total > mostN then mostN, mostTie, result.most = total, false, e
            elseif total == mostN and total > 0 then mostTie = true end
            if f.drop and f.drop > 0.5 then
                if f.drop > dropTop + 0.01 then dropTop, dropTie, result.losing = f.drop, false, e
                elseif math.abs(f.drop - dropTop) <= 0.01 then dropTie = true end
            end
            if f.marker then
                if f.marker > markTop then markTop, markTie, result.marked = f.marker, false, e
                elseif f.marker == markTop then markTie = true end
            end
        end
    end
    -- A tie, or a member's target the game hides: no "most targeted". On
    -- Forever the group's targets can't be counted, so never (tag and line).
    if markersOnlyNow or mostTie or mostN == 0 or group.hidden or group.youHidden then result.most = nil end
    if dropTie then result.losing = nil end
    if markTie then result.marked = nil end
    if db().overviewSuggest then OV.Suggest(list) end
    return result
end

-- Suggested: the hostile unit most of your group targets, then the highest
-- raid marker (skull first). Any hidden input leaves the unit out (it is
-- counted, never ranked low); a tie suggests nobody. Health is not an input.
-- Forever: the highest raid marker, then a unit plainly targeting you; only a
-- hidden hostility, marker or death leaves a unit out there.
-- True only when the game says plainly that the unit targets you.
local function TargetsYou(e)
    local tu = TARGET_OF[e.unit] or (e.unit .. "target")
    local has, hSecret = S.Call(UnitExists, tu)
    if hSecret or not has then return false end
    local isYou, ySecret = S.Call(UnitIsUnit, tu, "player")
    return not ySecret and isYou == true
end

function OV.Suggest(list)
    local best, bestScore, tie = nil, 0, false
    local markersOnly = markersOnlyNow
    for _, e in ipairs(list) do
        if e.unit and not e.dead and e.hostile ~= false then
            result.candidates = result.candidates + 1
            local f = Facts(e)
            ReadUnitFacts(e, f)
            local hidden, score
            if markersOnly then
                hidden = e.hostile == nil or f.markerHidden or e.deadHidden
                f.onYou = not hidden and TargetsYou(e)
                if not hidden then score = (f.marker or 0) * 2 + (f.onYou and 1 or 0) end
            else
                hidden = e.hostile == nil or e.guidHidden or not e.guid or group.hidden or group.youHidden
                    or f.markerHidden or f.tgtHidden or e.deadHidden
                if not hidden then score = (f.by + (f.you and 1 or 0)) * 16 + (f.marker or 0) end
            end
            if hidden then
                result.hidden = result.hidden + 1
            else
                if score > bestScore then best, bestScore, tie = e, score, false
                elseif score == bestScore and score > 0 then tie = true end
            end
        end
    end
    result.suggested = (not tie and bestScore > 0) and best or nil
end

function OV.IsSuggested(e) return e ~= nil and db().overviewSuggest and result.suggested == e end

-- The row's one edge, by priority: Suggested > kill on sight (or a
-- vanished stealther; avoid) > hidden hostility > a fact.
function OV.Edge(e, list)
    if OV.IsSuggested(e) then return "suggested" end
    if e.vanished or list == "kos" then return "danger" end
    if list == "avoid" then return "threshold" end
    if e.hostile == nil then return "unknown" end
    if result.most == e or result.losing == e or result.marked == e then return "fact" end
    return nil
end

---------------------------------------------------------------------------
-- The overview's tick: group targets, other units, health samples.
---------------------------------------------------------------------------
local sweepAt = 0
function OV.Tick()
    local d = db()
    if not (d.enabled and d.panelShown) then return end
    tickId = tickId + 1
    local now = GetTime()
    ReadGroup()
    local def = OV.Current()
    -- Only the Enemies tab with its own kinds needs no other units.
    local k = def.kinds
    if def.layout ~= "enemies" or k.friendlyPlayers or k.groupMembers or k.hostileNPCs or k.neutralNPCs or k.friendlyNPCs then
        ReadOthers(now, k.groupMembers or k.friendlyPlayers)
    elseif #others > 0 then
        for i = #others, 1, -1 do others[i] = nil end
    end
    if now - sweepAt > 5 then sweepAt = now SweepHist(now) end
end

function OV.TickId() return tickId end

-- How to target in combat: one wording everywhere, in the hint tone.
OV.COMBAT_HINT = "In combat: click the nameplate to target."

-- The unit's health as this frame's sample read it, or nil (read it again).
function OV.KnownHealth(e)
    local f = e.unit and facts[e]
    if f and f.tick == tickId and f.hpUnit == e.unit and f.hpAt == GetTime() then return f end
    return nil
end

ns.RegisterModule("Overview", {
    init = ScanPlates,
    tick = OV.Tick,
    events = { "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "PLAYER_ENTERING_WORLD" },
    onEvent = function(event, unit)
        if event == "NAME_PLATE_UNIT_ADDED" then AddPlate(unit)
        elseif event == "NAME_PLATE_UNIT_REMOVED" then RemovePlate(unit)
        else ScanPlates() end
    end,
})

---------------------------------------------------------------------------
-- Text for the cells and tooltips
---------------------------------------------------------------------------
local function Unknown(text) return ns.ColorCode("unknown") .. (text or "?") .. "|r" end
local function Dim(text) return Style.HEX.muted .. text .. "|r" end
local DASH = "–"

-- "you +3", "+1", "you", "–"; "?+" after it when a member's target is hidden.
-- Forever: "?" (who in your group targets a unit can't be counted there).
function OV.ByText(e)
    local f = Facts(e)
    if not e.unit then return Dim(DASH) end
    if markersOnlyNow then return Unknown("?") end
    local by, you = f.by or 0, f.you
    local hidden = group.hidden or group.youHidden
    local text
    if you and by > 0 then text = "you +" .. by
    elseif you then text = "you"
    elseif by > 0 then text = "+" .. by end
    if hidden then return (text and (Style.HEX.white .. text .. "|r ") or "") .. Unknown("?+") end
    return text and (Style.HEX.white .. text .. "|r") or Dim(DASH)
end

function OV.RangeText(e, narrow)
    if e.vanished then return ns.ColorCode("danger") .. "vanished|r" end
    if e.dead then return Dim("Dead") end
    if not e.unit then return Dim("out of view") end
    if not e.rangeOK then return ns.ColorCode("unknown") .. "? yd|r" end
    local text = ns.FormatRange(e.lo, e.hi)
    if narrow then text = text:gsub(" yd$", "") end
    local tone = (e.hi and e.hi <= 30) and "danger" or "threshold"
    return ns.ColorCode(tone) .. text .. "|r"
end

function OV.TargetText(e, v)
    if not e.unit then return Dim(DASH) end
    if v.hasTarget == nil or v.targetingYou == nil then return Unknown("?") end
    if v.hasTarget == false then return Dim(DASH) end
    if v.targetingYou then
        local me = S.CallMulti(1, UnitName, "player")
        local _, cf = S.CallMulti(2, UnitClass, "player")
        return ns.Hex(ns.ClassColor(cf)) .. tostring(me or "you") .. "|r" .. Style.HEX.muted .. " (you)|r"
    end
    if not v.targetName then return Unknown("?") end
    local _, cf = S.CallMulti(2, UnitClass, e.unit .. "target")
    return (cf and ns.Hex(ns.ClassColor(cf)) or Style.HEX.white) .. v.targetName .. "|r"
end

function OV.CastText(e, v)
    if not e.unit then return Dim(DASH) end
    -- A hidden name the widget could not draw: "Casting ?".
    if v.casting == "?" then return Style.HEX.white .. "Casting|r " .. Unknown("?") end
    if v.casting then return Style.HEX.white .. v.casting .. "|r" end
    return Dim(DASH)
end

function OV.MarkerIcon(idx, size)
    return "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_" .. idx .. ":" .. (size or 12) .. "|t"
end

-- The row's tags, strongest first, into out[1..out.n] = { text, tone,
-- glyph } (the tables are reused: no garbage per tick).
local function Put(out, text, tone, glyph)
    local n = (out.n or 0) + 1
    local t = out[n]
    if not t then t = {} out[n] = t end
    t.text, t.tone, t.glyph = text, tone, glyph
    out.n = n
end

function OV.TagList(e, out)
    out.n = 0
    if OV.IsSuggested(e) then Put(out, "Suggested", "accent", "circle") end
    local f = Facts(e)
    if result.most == e then Put(out, "Most targeted", "plain") end
    if result.losing == e then Put(out, "Losing HP fastest", "plain") end
    if f.marker then
        if result.marked == e then Put(out, OV.MarkerIcon(f.marker) .. "Marked", "plain")
        else Put(out, OV.MarkerIcon(f.marker), "plain") end
    elseif f.markerHidden then
        Put(out, "marker", "unknown")
    end
    local list = ns.ListOf(e.key)
    if list == "kos" then Put(out, "KoS", "danger") elseif list == "avoid" then Put(out, "avoid", "threshold") end
    if e.hostile == nil then Put(out, "enemy?", "unknownWord") end
    if IsNPCKind(Kind(e)) then Put(out, "NPC", "plain", false) end
    if not e.unit and e.lastSeen then
        local age = ns.FormatAge(GetTime() - e.lastSeen)
        Put(out, age == "now" and "just now" or (age .. " ago"), "faded")
    end
    return out
end

-- Tooltip lines for the facts and the suggestion (Panel.lua's tooltip).
function OV.AddTooltipLines(t, e)
    local f = Facts(e)
    local by, you = f.by or 0, f.you
    local total = by + (you and 1 or 0)
    if OV.IsSuggested(e) then
        t:Line("Suggested", "accent")
        if not OV.MarkersOnly() then
            t:Line("Most of your group targets it: " .. total .. " of " .. group.size .. ".")
        end
        if result.hidden > 0 then t:Line(OV.LeftOutLine(result.hidden), "unknown") end
        if f.marker and result.suggested == e then t:Line("Marked: " .. OV.MarkerName(f.marker)) end
        if OV.MarkersOnly() and f.onYou then t:Line("Targeting you") end
        t:Note("A suggestion only marks this row. Targeting stays yours.")
    else
        if result.most == e then
            t:Line("Most targeted by your group: " .. (you and ("you +" .. by) or ("+" .. by)) .. " of " .. group.size)
        end
        if f.marker then t:Line("Marked: " .. OV.MarkerName(f.marker)) end
    end
    if result.losing == e and f.drop then
        t:Line(string.format("Losing health fastest of these: −%d%% in %d s", math.floor(f.drop + 0.5), db().overviewDropWindow or 3))
    end
    if f.markerHidden then t:Line("Raid marker: ?", "unknown") end
    if e.unit and (group.hidden or group.youHidden) then
        t:Line("Targeted by your group: " .. (total > 0 and ("at least " .. total) or "?")
            .. " (some of your group's targets are hidden)", "unknown")
    end
end

-- "Suggested none · N units left out" (footer, setting on): the same count as the tooltips.
function OV.NoneText()
    if not db().overviewSuggest or result.suggested then return nil end
    local text = Style.HEX.muted .. "Suggested none|r"
    if result.hidden > 0 then
        text = text .. Unknown(" · " .. (result.hidden == 1 and "1 unit" or (result.hidden .. " units")) .. " left out")
    end
    return text
end

function OV.NoneTooltip(owner)
    local t = ns.Tooltip.Open(owner)
    t:Title("No suggestion")
    if result.hidden > 0 then
        t:Line(OV.LeftOutLine(result.hidden), "unknown")
        t:Note(OV.LeftOutNote())
    elseif OV.MarkersOnly() then
        t:Line("No hostile unit is marked or targeting you.")
    else
        t:Line("No hostile unit is targeted by your group or marked.")
    end
    t:Show()
end
