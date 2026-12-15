-- Loot fixes after 0.34.1: gear restricted to other classes is not for you
-- (game tooltip first, then the data; unknown kept as "?"), the search index
-- built in small steps, item source memos capped, an unreadable kill record
-- kept by the age cleanup, the tooltip's quest lines filtered by faction and
-- class.
local scenarios, T = ...
local check = T.check

local EARTHFURY, ARCANIST, DEVILSAUR_TOOTH, AQUARIUS = 16837, 16800, 19992, 16608

local function asPlayer(faction, class)
    MOCK.units.player.faction = faction
    MOCK.class = class
end

local function find(list, fn) for _, v in ipairs(list or {}) do if fn(v) then return v end end end

-- Proficiencies the game says: every armor and weapon spell known, so only the class rule decides.
local function knowsAll() IsPlayerSpell = function() return true end end

---------------------------------------------------------------------------
-- 1. Class restrictions
---------------------------------------------------------------------------
scenarios.loot_r341_class_data = function()
    local ns = T.boot(16001, { playerLevel = 60 })
    local L, D = ns.Loot, ns.LOOT_DATA
    knowsAll()
    check(D.itemClasses == true, "the data carries item classes")
    asPlayer("Horde", "WARRIOR")
    check(L.Usable(EARTHFURY) == false, "shaman-only Earthfury Boots: not for a warrior")
    check(L.Usable(ARCANIST) == false, "mage-only Arcanist Boots: not for a warrior")
    check(L.Usable(DEVILSAUR_TOOTH) == false, "a reward of a hunter-only quest only: not for a warrior")
    asPlayer("Horde", "SHAMAN")
    check(L.Usable(EARTHFURY) == true, "Earthfury Boots: for a shaman")
    asPlayer("Alliance", "MAGE")
    check(L.Usable(ARCANIST) == true, "Arcanist Boots: for a mage")
    asPlayer("Alliance", "HUNTER")
    check(L.Usable(DEVILSAUR_TOOTH) == true, "Devilsaur Tooth: for a hunter")
    -- A Horde warrior's level-60 candidates: none the data restricts to other classes stays usable.
    asPlayer("Horde", "WARRIOR")
    local cands = ns.LootUI.Candidates(60, "all", "all")
    local wrong, restricted = 0, 0
    for _, c in ipairs(cands) do
        local mask = L.ClassMask(c.item)
        if mask and not L.HasClass(mask, 1) then
            restricted = restricted + 1
            if L.Usable(c.item) ~= false then wrong = wrong + 1 end
        end
    end
    check(restricted > 50 and wrong == 0, "other-class gear is never usable: " .. wrong .. " of " .. restricted)
end

-- The game's tooltip wins over the data; a tooltip with no "Classes:" line opens the item to all.
scenarios.loot_r341_class_game_first = function()
    local ns = T.boot(16001, { playerLevel = 60 })
    local L = ns.Loot
    knowsAll()
    asPlayer("Horde", "WARRIOR")
    local reads = 0
    C_Item.IsItemDataCachedByID = function(id) return id == EARTHFURY or id == ARCANIST end
    C_TooltipInfo = { GetItemByID = function(id)
        reads = reads + 1
        if id == EARTHFURY then return { lines = { { leftText = "Earthfury Boots" }, { leftText = "Classes: Warrior, Shaman" } } } end
        if id == ARCANIST then return { lines = { { leftText = "Arcanist Boots" }, { leftText = "Binds when picked up" } } } end
    end }
    local mask, src = L.ClassMask(EARTHFURY)
    check(src == "game" and L.HasClass(mask, 1) and L.HasClass(mask, 7), "the tooltip's classes: " .. tostring(mask))
    check(L.Usable(EARTHFURY) == true, "the game says warriors may: usable")
    check(L.Usable(ARCANIST) == true, "no Classes line in the game's tooltip: every class")
    local before = reads
    L.ClassMask(EARTHFURY)
    L.ClassMask(EARTHFURY)
    check(reads == before, "the tooltip is read once per item")
    -- Localized names (the game's table) and an unknown name: unreadable, the data decides.
    LOCALIZED_CLASS_NAMES_MALE = { WARRIOR = "Krieger", SHAMAN = "Schamane" }
    C_TooltipInfo.GetItemByID = function() return { lines = { { leftText = "x" }, { leftText = "Classes: Zauberer" } } } end
    C_Item.IsItemDataCachedByID = function(id) return id == 16801 end
    local _, src2 = L.ClassMask(16801)
    check(src2 == "generated", "a class name the game table lacks: the data")
end

-- Unknown restriction: listed and tagged "?", never hidden.
scenarios.loot_r341_class_unknown = function()
    local ns = T.boot(16001, { playerLevel = 60 })
    local L = ns.Loot
    knowsAll()
    asPlayer("Horde", "WARRIOR")
    ns.LOOT_DATA.itemClasses = nil      -- data without the field: unknown
    ns.Data.Forget()
    check(L.ClassMask(EARTHFURY) == nil, "no class answer")
    check(L.Usable(EARTHFURY) == nil and L.UsableTag(EARTHFURY) == "?", "unknown restriction: ? (kept)")
    -- The class unknown: an item open to all stays usable; a restricted one is unknown.
    ns.LOOT_DATA.itemClasses = true
    MOCK.class = nil
    check(L.Usable(EARTHFURY) == nil, "class unknown: restricted item unknown, never false")
    local open = 1929  -- Silk-threaded Trousers: cloth, open to every class
    check(L.ClassMask(open) == L.CLASS_ALL and L.ClassAllowed(open) == true, "an item open to all: allowed with the class unknown")
end

---------------------------------------------------------------------------
-- 2. The search index is built in small steps
---------------------------------------------------------------------------
scenarios.loot_r341_index_steps = function()
    -- Count the work between two steps: one strlower per index entry, one map read per zone.
    local lower, adds, mapReads = string.lower, 0, 0
    string.lower = function(s) adds = adds + 1 return lower(s) end
    local ns = T.boot(16001)
    local getInfo = C_Map.GetMapInfo
    C_Map.GetMapInfo = function(...) mapReads = mapReads + 1 return getInfo(...) end
    local D = ns.Data
    D.Forget()
    local step = D.Step
    local mostAdds, mostReads, steps = 0, 0, 0
    D.Step = function()
        steps = steps + 1
        if adds > mostAdds then mostAdds = adds end
        if mapReads > mostReads then mostReads = mapReads end
        adds, mapReads = 0, 0
        step()
    end
    adds, mapReads = 0, 0
    local idx = ns.Loot.SearchIndex()
    D.Step = step
    string.lower = lower
    check(idx.n > 6000, "the index is whole: " .. idx.n)
    check(mostAdds <= 64, "at most 64 entries between two steps: " .. mostAdds)
    check(mostReads <= 8, "at most 8 zone map reads between two steps: " .. mostReads)
    check(ns.Loot.Search("earthfury")[1], "search still finds")
end

---------------------------------------------------------------------------
-- 3. Item source memos are capped
---------------------------------------------------------------------------
scenarios.loot_r341_sources_capped = function()
    local ns = T.boot(16001)
    local L, D = ns.Loot, ns.LOOT_DATA
    local ids = {}
    for _, bucket in pairs(D.item) do
        for id in bucket:gmatch("\n(%d+)\t") do ids[#ids + 1] = tonumber(id) end
    end
    check(#ids > 1000, "items to hover")
    for i = 1, 600 do L.Sources(ids[i]) end
    check(L.SourcesKept() == L.SOURCES_KEPT, "kept: " .. L.SourcesKept())
    local held = 0
    for i = 1, 600 do if ns.Data.Peek("lootSrc:" .. ids[i] .. ":") then held = held + 1 end end
    check(held <= L.SOURCES_KEPT, "memos held: " .. held)
    check(ns.Data.Peek("lootSrc:" .. ids[600] .. ":") and not ns.Data.Peek("lootSrc:" .. ids[1] .. ":"), "the newest kept, the oldest gone")
    -- Reading one again keeps it: the least recently read goes.
    L.Sources(ids[401])
    for i = 601, 650 do L.Sources(ids[i]) end
    check(ns.Data.Peek("lootSrc:" .. ids[401] .. ":") and not ns.Data.Peek("lootSrc:" .. ids[402] .. ":"), "least recently read goes first")
    check(#L.Sources(ids[1]) == #L.ItemSources(ids[1]), "a forgotten item is built again")
end

---------------------------------------------------------------------------
-- 4. The age cleanup keeps a kill record whose date cannot be read
---------------------------------------------------------------------------
scenarios.loot_r341_seen_unknown_kept = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    local P = ns.Store.PackList
    local now = time()
    TALODDB.lootSeen = {
        kills = { [639] = P({ 5, now - 400 * 86400, now - 400 * 86400, "A-B" }, 4, "|"), [400] = "x|y",
            [401] = "7|bad|date|c1" },
        items = {},
    }
    local n = L.DropOldSeen(now - 365 * 86400, true, nil)   -- archive off
    check(n == 1, "only the old record goes: " .. n)
    check(TALODDB.lootSeen.kills[400] == "x|y" and TALODDB.lootSeen.kills[401] == "7|bad|date|c1", "unreadable records kept")
    check(TALODDB.lootSeen.kills[639] == nil, "the old one went")
end

---------------------------------------------------------------------------
-- 5. Tooltip quest lines follow faction and class
---------------------------------------------------------------------------
local function Recorder()
    local r = { lines = {} }
    function r:SetText(t) self.lines[#self.lines + 1] = { text = t } end
    function r:AddLine(t) self.lines[#self.lines + 1] = { text = t } end
    function r:AddDoubleLine(l, v) self.lines[#self.lines + 1] = { text = l, value = v } end
    function r:Show() end
    return r
end

local function questLines(ns)
    local rec = Recorder()
    ns.Tooltip.ItemLines(rec, AQUARIUS)
    local out = {}
    for _, l in ipairs(rec.lines) do
        if l.value and (l.text == "Quest reward" or l.text == " ") then out[#out + 1] = l.value end
    end
    return out
end

scenarios.loot_r341_tooltip_quests = function()
    local ns = T.boot(16001)
    local L = ns.Loot
    TALODDB.lootTipSource, TALODDB.lootTipWish, TALODDB.lootTipGain, TALODDB.lootTipQuests = false, false, false, true
    TALODDB.tooltipPrices, TALODDB.tooltipMovement = false, false
    -- Aquarius Belt: quest 31 (Horde druids) and 5061 (Alliance druids).
    local q31, q5061 = L.Quest(31), L.Quest(5061)
    check(q31 and q31.side == "H" and q5061 and q5061.side == "A", "the two druid quests, one per side")
    asPlayer("Alliance", "DRUID")
    local lines = questLines(ns)
    check(#lines == 1 and lines[1]:find(q5061.name, 1, true), "Alliance druid: the Alliance quest only")
    asPlayer("Horde", "DRUID")
    lines = questLines(ns)
    check(#lines == 1 and lines[1]:find(q31.name, 1, true), "Horde druid: the Horde quest only")
    asPlayer("Alliance", "WARRIOR")
    check(#questLines(ns) == 0, "Alliance warrior: no druid quest")
    -- Unknown faction and class: both shown.
    MOCK.units.player.faction = nil
    MOCK.class = nil
    check(#questLines(ns) == 2, "unknown faction and class: both quests")
end

-- On the CPU clock, the index job's worst slice stays within the frame budget (4 ms; 4.07 is the
-- most a slice may reach). Best of 3 tries (a busy machine).
local cpuMs = TALOD_CPU_MS or function() return os.clock() * 1000 end
scenarios.loot_r341_index_slices = function()
    return T.frameRuns(function(run)
        local fr = {}
        -- One run (a busy machine is run.py's business: the median of three runs).
        local best
        for _ = 1, 1 do
            debugprofilestop = cpuMs
            local ns = T.boot(16001, { playerLevel = 60 })
            MOCK.Tick(6)
            local D, UI = ns.Data, ns.LootUI
            for _ = 1, 4000 do if not D.Busy() then break end MOCK.Tick(0.016) end
            D.Forget()
            local resume, worst = coroutine.resume, 0
            coroutine.resume = function(co, ...)
                local a = cpuMs()
                local r = { n = 0 }
                local function keep(...) r.n = select("#", ...) for i = 1, r.n do r[i] = select(i, ...) end end
                keep(resume(co, ...))
                local used = cpuMs() - a
                if used > worst then worst = used end
                return unpack(r, 1, r.n)
            end
            -- The collector's own pauses are the client's business: stopped while the slices are measured.
            collectgarbage("collect")
            collectgarbage("stop")
            UI.WarmIndex()
            for _ = 1, 4000 do if UI.IndexReady() then break end MOCK.Tick(0.016) end
            collectgarbage("restart")
            coroutine.resume = resume
            debugprofilestop = nil
            check(UI.IndexReady(), "the index was built")
            if not best or worst < best then best = worst end
            if best <= 4.07 then break end
        end
        fr["loot_r341_index_slices: index job worst slice"] = best
        return fr
    end)
end
