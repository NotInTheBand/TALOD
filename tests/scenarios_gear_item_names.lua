-- The gear ledger compares equipped items by their item string, not their
-- whole link: the game can hand back the same item with an empty name ("[]")
-- while its item cache is busy (seen during a full Auction House scan: an
-- "equip" snapshot every 5 s with the same items). A real swap still counts.
local scenarios, T = ...
local check, boot = T.check, T.boot

local function nameless(test)
    MOCK.items[1001] = { equipLoc = "INVTYPE_CHEST", stats = { ITEM_MOD_STAMINA_SHORT = 3, RESISTANCE0_NAME = 50 } }
    MOCK.items[1002] = { equipLoc = "INVTYPE_CHEST", stats = { ITEM_MOD_STAMINA_SHORT = 7, RESISTANCE0_NAME = 90 } }
    local vest, blank, plate = MOCK.ItemLink(1001, "Old Vest"), MOCK.ItemLink(1001, ""), MOCK.ItemLink(1002, "New Breastplate")
    MOCK.equipped[5] = vest
    local ns = boot(test)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local G = ns.Gear
    local c = G.Char()
    check(c and #c.snapshots == 1, "first snapshot at login")
    local key = function(l) return l:match("|H(item:[^|]*)|h") end
    check(key(vest) == key(blank) and vest ~= blank, "the same item string, another link")
    -- 40 s of reads that alternate between the named link and the nameless one.
    for i = 1, 40 do
        MOCK.equipped[5] = (i % 2 == 0) and blank or vest
        MOCK.Tick(1)
    end
    check(#c.snapshots == 1 and #c.ledger == 0, "no change recorded: " .. #c.snapshots .. " snapshots, " .. #c.ledger .. " ledger entries")
    -- A real swap is still recorded, with the named link kept.
    MOCK.equipped[5] = plate
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 5, false)
    MOCK.Tick(2.2)
    local e = c.ledger[1]
    check(#c.snapshots == 2 and e and e.changes[1].old == vest and e.changes[1].new == plate, "a real swap: recorded, named links: "
        .. tostring(e and e.changes[1].old))
end
scenarios.gear_item_names_era = function() nameless(11509) end
scenarios.gear_item_names_forever = function() nameless(16001) end

-- A capture that is nameless from the start (no named link of the item ever seen, the game does
-- not know the name yet): the records keep the item string, never "|h[]|h", and get the named
-- link in place once the game's item info for that id arrives. No change or ledger entry.
local function noBlank(v, where, seen)
    seen = seen or {}
    if type(v) == "string" then
        check(not v:find("|h[]|h", 1, true), "a nameless link kept in " .. where .. ": " .. v)
    elseif type(v) == "table" and not seen[v] then
        seen[v] = true
        for k, x in pairs(v) do noBlank(x, where .. "." .. tostring(k), seen) end
    end
end
local function namedLater(test)
    MOCK.items[1001] = { equipLoc = "INVTYPE_CHEST", stats = { ITEM_MOD_STAMINA_SHORT = 3, RESISTANCE0_NAME = 50 } }
    MOCK.items[1003] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STAMINA_SHORT = 5, RESISTANCE0_NAME = 40 } }
    MOCK.items[1004] = { equipLoc = "INVTYPE_HEAD", stats = { ITEM_MOD_STAMINA_SHORT = 9, RESISTANCE0_NAME = 60 } }
    local vest, blank = MOCK.ItemLink(1001, "Old Vest"), MOCK.ItemLink(1001, "")
    local cap, capBlank = MOCK.ItemLink(1003, "Leather Cap"), MOCK.ItemLink(1003, "")
    local helm, helmBlank = MOCK.ItemLink(1004, "Iron Helm"), MOCK.ItemLink(1004, "")
    local known = {}
    GetItemInfo = function(v)
        local id = type(v) == "number" and v or tonumber(tostring(v):match("item:(%d+)"))
        return id and known[id] or nil
    end
    MOCK.equipped[5], MOCK.equipped[1] = blank, capBlank
    local ns = boot(test)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local G = ns.Gear
    local c = G.Char()
    check(c and #c.snapshots == 1, "first snapshot at login")
    local key = function(l) return l:match("|H(item:[^|]*)|h") end
    check(c.snapshots[1].items[5] == key(vest) and c.snapshots[1].items[1] == key(cap),
        "nameless at first: the item string kept, not the nameless link: " .. tostring(c.snapshots[1].items[5]))
    noBlank(c, "gear")
    -- The game answers for the vest: filled in place; still no change.
    known[1001] = "Old Vest"
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 1001, true)
    check(c.snapshots[1].items[5] == vest, "the vest's named link after its item info: " .. tostring(c.snapshots[1].items[5]))
    check(c.snapshots[1].items[1] == key(cap), "the cap waits for its own answer")
    for _ = 1, 20 do MOCK.Tick(1) end
    check(#c.snapshots == 1 and #c.ledger == 0, "no change recorded: " .. #c.snapshots .. " snapshots, " .. #c.ledger .. " ledger entries")
    -- A real swap to a helm that is nameless too: recorded by item string, named once the game answers.
    MOCK.equipped[1] = helmBlank
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 1, false)
    MOCK.Tick(2.2)
    local e = c.ledger[1]
    check(#c.snapshots == 2 and e and #e.changes == 1 and e.changes[1].old == key(cap) and e.changes[1].new == key(helm),
        "the swap recorded by item strings: " .. tostring(e and e.changes[1].new))
    noBlank(c, "gear")
    known[1003], known[1004] = "Leather Cap", "Iron Helm"
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 1004, true)
    MOCK.FireEvent("GET_ITEM_INFO_RECEIVED", 1003, true)
    check(e.changes[1].old == cap and e.changes[1].new == helm and c.snapshots[2].items[1] == helm and c.snapshots[1].items[1] == cap,
        "the ledger entry and both snapshots named in place: " .. tostring(e.changes[1].old) .. " -> " .. tostring(e.changes[1].new))
    for _ = 1, 20 do MOCK.Tick(1) end
    check(#c.snapshots == 2 and #c.ledger == 1, "filling in names records nothing: " .. #c.snapshots .. " snapshots, " .. #c.ledger .. " entries")
    noBlank(c, "gear")
end
scenarios.gear_item_names_filled_later_era = function() namedLater(11509) end
scenarios.gear_item_names_filled_later_forever = function() namedLater(16001) end

-- Each guard on its own. The equip event goes straight to the change check:
-- the same item, first held by its item string (nameless at login), then
-- read with its name, is no change. A snapshot saved with hidden stats whose
-- items differ from the current read only by the name is still repaired.
local function eachGuard(test)
    MOCK.items[1001] = { equipLoc = "INVTYPE_CHEST", stats = { ITEM_MOD_STAMINA_SHORT = 3, RESISTANCE0_NAME = 50 } }
    local vest, blank = MOCK.ItemLink(1001, "Old Vest"), MOCK.ItemLink(1001, "")
    GetItemInfo = function() return nil end
    MOCK.equipped[5] = blank
    local ns = boot(test)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(3.2) MOCK.Tick(0.3)
    local G = ns.Gear
    local c = G.Char()
    local key = vest:match("|H(item:[^|]*)|h")
    check(c and #c.snapshots == 1 and c.snapshots[1].items[5] == key, "first snapshot holds the item string")
    MOCK.equipped[5] = vest
    MOCK.FireEvent("PLAYER_EQUIPMENT_CHANGED", 5, false)
    MOCK.Tick(2.2)
    check(#c.snapshots == 1 and #c.ledger == 0, "the same item named is no change: " .. #c.snapshots .. " snapshots, " .. #c.ledger .. " entries")
    -- A snapshot with hidden stats, holding the nameless form of the item.
    local s = c.snapshots[#c.snapshots]
    local items = {}
    for k, v in pairs(s.items) do items[k] = v end
    items[5] = key
    c.snapshots[#c.snapshots + 1] = { t = s.t + 10, level = s.level, items = items, stats = { hp = 100 }, reason = "level" }
    for _ = 1, 6 do MOCK.Tick(1) end
    local fixed = c.snapshots[#c.snapshots]
    check(not G.IsPartial(fixed) and fixed.repaired, "repaired across the name difference")
end
scenarios.gear_item_names_each_guard_era = function() eachGuard(11509) end
scenarios.gear_item_names_each_guard_forever = function() eachGuard(16001) end
