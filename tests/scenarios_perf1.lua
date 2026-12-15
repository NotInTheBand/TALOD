-- Loot page first open on a large save: a quest's giver and turn-in show a
-- creature's name, and a quest row's title falls back to the quest's name;
-- both read that one field, never the whole record (a creature's record makes
-- a table per camp, and the first open lists hundreds of quests).
local scenarios, T = ...
local check, boot = T.check, T.boot

local function settled(ns)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 4000 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
end

scenarios.perf1_loot_open_reads_names_only = function()
    local ns = boot(16001)
    settled(ns)
    local L = ns.Loot
    local quest, creature, info = L.Quest, L.Creature, L.QuestInfo
    local inQuest, decodedIn, inInfo, forTitle, quests = 0, 0, 0, 0, 0
    L.QuestInfo = function(...)
        inInfo = inInfo + 1
        local a, b = info(...)
        inInfo = inInfo - 1
        return a, b
    end
    L.Quest = function(id, ...)
        if inInfo > 0 then forTitle = forTitle + 1 end
        quests = quests + 1
        inQuest = inQuest + 1
        local q = quest(id, ...)
        inQuest = inQuest - 1
        return q
    end
    L.Creature = function(id, ...)
        if inQuest > 0 then decodedIn = decodedIn + 1 end
        return creature(id, ...)
    end
    ns.Nav.Go("loot")
    for _ = 1, 50 do MOCK.Tick(0.016) end
    -- The rebuilt page lists quests on the Journal's places (an instance's quests): every
    -- instance's page once.
    for _, inst in ipairs(L.Instances and L.Instances() or {}) do
        ns.LootUI.ShowInstance(inst.id)
        for _ = 1, 20 do MOCK.Tick(0.016) end
        for _ = 1, 400 do if not ns.Data.Busy() then break end MOCK.Tick(0.016) end
    end
    L.Quest, L.Creature, L.QuestInfo = quest, creature, info
    check(quests > 50, "the first open lists quests (the case this guards): " .. quests)
    check(forTitle == 0, "no quest decoded whole for a row's title (it reads only the name): " .. forTitle)
    check(decodedIn == 0, "no creature decoded whole for a quest's giver or turn-in name: " .. decodedIn)
    check(TALODDB.errorLog == nil or #TALODDB.errorLog == 0, "no error")
end

-- The names are the ones the whole records give, for every quest in the data.
scenarios.perf1_loot_quest_names_same = function()
    local ns = boot(16001)
    settled(ns)
    local L, d = ns.Loot, ns.LOOT_DATA
    check(d and d.quest, "the loot data has quests")
    local n, places, wrong = 0, 0, {}
    for _, bucket in pairs(d.quest) do
        for id, rest in bucket:gmatch("\n?(%d+)\t([^\n]*)") do
            id = tonumber(id)
            local q = L.Quest(id)
            n = n + 1
            for _, p in ipairs({ q.giver or false, q.turnin or false }) do
                if p and p.kind == "npc" then
                    places = places + 1
                    local c = L.Creature(p.id)
                    if p.name ~= (c and c.name) and #wrong < 5 then
                        wrong[#wrong + 1] = id .. ": " .. tostring(p.name) .. " vs " .. tostring(c and c.name)
                    end
                end
            end
            local title = L.QuestInfo(id)
            local first = rest:match("^([^\t]*)")
            if title ~= first and #wrong < 5 then wrong[#wrong + 1] = id .. " title " .. tostring(title) .. " vs " .. first end
        end
    end
    check(n > 500 and places > 500, "every quest read: " .. n .. " quests, " .. places .. " creature places")
    check(#wrong == 0, "names as the whole records give them: " .. table.concat(wrong, "; "))
end
