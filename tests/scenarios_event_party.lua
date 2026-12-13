-- Event parties (Groups.lua, GroupsUI.lua): a host flags a group as an event,
-- and one click copies every character name in it, one line, for the guild
-- guild's bot, for the event's PAP. Members who left before the flag are not named; the
-- host's own character is; names without realm, each once, sorted.
local scenarios, T = ...
local check, boot, slash = T.check, T.boot, T.slash

local function run(seconds)
    for _ = 1, seconds do
        MOCK.now = MOCK.now + 1
        MOCK.Tick(1)
    end
end

local function friend(name, guid, class)
    return MOCK.Friend({ name = name, guid = guid, class = class or "WARRIOR", level = 25 })
end

local HEAD = "TALOD-NAMES^1^"

scenarios.event_party_names = function()
    local ns = boot(11509)
    local G = ns.Groups
    local early = friend("Early", "Player-1-E")
    MOCK.SetGroup({ early, friend("Zed", "Player-1-Z"), friend("Bryn", "Player-1-B", "PRIEST") })
    run(3)
    local s = G.Current()
    check(s and not G.IsEvent(s), "a group, not an event yet")
    check(G.EventNames(s) == nil and G.EventNamesText(s) == nil, "nothing to copy before the flag")

    -- Early leaves, then the host flags the group.
    MOCK.SetGroup({ friend("Zed", "Player-1-Z"), friend("Bryn", "Player-1-B", "PRIEST") })
    MOCK.FireEvent("GROUP_ROSTER_UPDATE")
    run(3)
    check(s.m["Early-Mockrealm"].left ~= nil, "Early left")
    run(2)
    slash("groups event")
    check(G.IsEvent(s) and type(s.evt) == "number", "flagged by the command")

    -- Someone joins after the flag: named.
    MOCK.SetGroup({ friend("Zed", "Player-1-Z"), friend("Bryn", "Player-1-B", "PRIEST"), friend("Ann", "Player-1-A") })
    MOCK.FireEvent("GROUP_ROSTER_UPDATE")
    run(3)
    local names = G.EventNames(s)
    local me = G.Short(ns.Guild.Me())
    local want = { "Ann", "Bryn", me, "Zed" }
    table.sort(want, function(a, b) return a:lower() < b:lower() end)
    check(#names == 4, "four names: " .. table.concat(names, ","))
    for i = 1, 4 do check(names[i] == want[i], "sorted, without realm: " .. tostring(names[i])) end
    check(G.EventNamesText(s) == HEAD .. "4^" .. table.concat(want, ","), "the one-line text: " .. G.EventNamesText(s))
    for _, n in ipairs(names) do check(n ~= "Early", "left before the flag: not named") end

    -- The copy command shows the text in the copy box.
    MOCK.popup, MOCK.popupData = nil, nil
    slash("groups names")
    check(MOCK.popup == "TALOD_COPY" and MOCK.popupData == G.EventNamesText(s), "copy box with the names")

    -- Someone who joined after the flag and then left is still named (they were there).
    MOCK.SetGroup({ friend("Zed", "Player-1-Z"), friend("Bryn", "Player-1-B", "PRIEST") })
    MOCK.FireEvent("GROUP_ROSTER_UPDATE")
    run(3)
    check(#G.EventNames(s) == 4, "Ann stays named after leaving")

    -- Off: nothing to copy; the command says so and opens nothing.
    slash("groups event off")
    check(not G.IsEvent(s) and s.evt == nil, "unflagged")
    MOCK.popup = nil
    slash("groups names")
    check(MOCK.popup == nil, "no copy box while not an event")

    -- A group flagged after it ended counts everyone (its start).
    run(60)
    MOCK.SetGroup(nil)
    run(8)
    local closed = G.Sessions()[1]
    check(closed and closed.packed, "closed")
    check(G.SetEvent(closed, true) and closed.evt == closed.start, "flagged from History: from its start")
    local all = G.EventNames(closed)
    local hasEarly = false
    for _, n in ipairs(all) do if n == "Early" then hasEarly = true end end
    check(hasEarly and #all == 5, "everyone of the closed group: " .. table.concat(all, ","))
    -- Flagging again keeps the first time.
    local t = closed.evt
    G.SetEvent(closed, true)
    check(closed.evt == t, "a second flag keeps the time")
end

scenarios.event_party_window = function()
    local ns = boot(11509)
    local G, UI = ns.Groups, ns.GroupsUI
    slash("groups")
    UI.Refresh()
    local f = UI.Frame()
    check(f.event and not f.event.enabled, "solo: Event is off and disabled")
    check(not f.names.enabled, "solo: Copy names disabled")

    MOCK.SetGroup({ friend("Zed", "Player-1-Z") })
    run(3)
    UI.Refresh()
    check(f.event.enabled and f.event.label:GetText() == "Event: off", "in a group: Event can be pressed")
    check(not f.names.enabled, "not an event: Copy names disabled")
    f.event:Fire("OnClick", "LeftButton")
    check(G.IsEvent(G.Current()), "the button flags the group")
    check(f.event.label:GetText() == "Event: on" and f.event.on, "shows on")
    check(f.names.enabled, "Copy names enabled")
    check(UI.views.now.card.title:GetText():find("event"), "the card says event")
    MOCK.popup = nil
    f.names:Fire("OnClick", "LeftButton")
    check(MOCK.popup == "TALOD_COPY" and MOCK.popupData:find("^TALOD%-NAMES%^1%^2%^"), "copy box: " .. tostring(MOCK.popupData))

    -- History: the row is tagged; on the History list the buttons are off.
    slash("groups history")
    check(UI.views.history.list.items[1].text:find("event"), "History row tagged event")
    check(not f.event.enabled and not f.names.enabled, "History list: nothing to flag")
    UI.ShowPage("history", "group", G.Current().id)
    check(f.event.enabled and f.event.on and f.names.enabled, "one group open: its state")
    f.event:Fire("OnClick", "LeftButton")
    check(not G.IsEvent(G.Current()) and not f.names.enabled, "the button clears it")
end

scenarios.event_party_bad_saved = function()
    local now = os.time()
    MOCK.now = now
    local rec = { id = 1, c = 1, kind = "party", start = now - 7200, stop = now - 3600, packed = true, m = {}, names = "",
        evt = "yes" }
    local ns = boot(11509, { db = { store = { v = {} }, groups = { n = 1, list = { rec } } } })
    local s = ns.Groups.Sessions()[1]
    check(s and s.evt == nil, "a wrong evt is set aside, the group stays")
end

-- The guild's bot takes 40 names at a time: a longer list comes in parts of
-- 40, each a whole line with its own count, and the copy box says which part
-- and what comes next (Review EP1-3).
scenarios.event_party_over_forty = function()
    local ns = boot(11509)
    local G, UI = ns.Groups, ns.GroupsUI
    local function Name(i) return "Kx" .. string.char(97 + math.floor(i / 26)) .. string.char(97 + i % 26) end
    local function Some(from, to)
        local out = {}
        for i = from, to do out[#out + 1] = friend(Name(i), "Player-1-K" .. i) end
        return out
    end
    MOCK.SetGroup(Some(0, 38), true)
    run(3)
    local s = G.Current()
    G.SetEvent(s, true)
    run(2)
    -- 39 leave after the flag (still named), 6 others join: 39 + 6 + you = 46.
    MOCK.SetGroup(Some(39, 44), true)
    MOCK.FireEvent("GROUP_ROSTER_UPDATE")
    run(3)
    run(10)
    local all = G.EventNames(s)
    check(#all == 46, "46 names: " .. #all .. " " .. table.concat(all, ","))
    local t1, p1, n1 = G.EventNamesText(s)
    local t2, p2, n2 = G.EventNamesText(s, 2)
    check(p1 == 1 and n1 == 2 and p2 == 2 and n2 == 2, "two parts")
    check(t1:find("^TALOD%-NAMES%^1%^40%^"), "part 1: 40 names with its count")
    check(t2:find("^TALOD%-NAMES%^1%^6%^"), "part 2: the other 6")
    local _, c1 = t1:gsub(",", ",")
    local _, c2 = t2:gsub(",", ",")
    check(c1 == 39 and c2 == 5, "no name lost or doubled")
    check(G.EventNamesText(s, 3) == t1, "a part past the end is part 1")

    -- The window: the button says the part and moves on with each press.
    slash("groups")
    UI.Refresh()
    local f = UI.Frame()
    check(f.names.label:GetText() == "Copy part 1/2", "label: " .. tostring(f.names.label:GetText()))
    MOCK.popup = nil
    f.names:Fire("OnClick", "LeftButton")
    check(MOCK.popupData == t1, "first press: part 1")
    check(MOCK.popupText2 ~= nil and MOCK.popupText2 == "\n\nPart 1 of 2, 40 names at a time.",
        "says which part: " .. tostring(MOCK.popupText2))
    check(f.names.label:GetText() == "Copy part 2/2", "then part 2")
    f.names:Fire("OnClick", "LeftButton")
    check(MOCK.popupData == t2 and MOCK.popupText2 == "\n\nPart 2 of 2, 40 names at a time.", "second press: part 2")
    check(f.names.label:GetText() == "Copy part 1/2", "back to part 1")
    -- The command takes a part.
    slash("groups names 2")
    check(MOCK.popupData == t2, "/talod groups names 2")
end
