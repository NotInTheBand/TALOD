-- The game may give no realm for a while (nil, "" or hidden). No name is
-- then built with a bare "-" ("Shiney Zapdos-", which 0.35.1 whispered and
-- the game answered with "No player named ..."), nothing is sent to one,
-- recruiting waits with one message however often the recruit key is
-- pressed, and it goes on by itself once the realm is known. Saved names
-- ending in "-" are repaired once, nothing lost. The recruit key steps once
-- per press, a held key never again.
local scenarios, T = ...
local check, plateAdd = T.check, T.plateAdd

local KEY = "Brave Souls-Mockrealm"
local WAIT = "Recruiting is waiting for the game to give your realm"

local function wait(seconds)
    for _ = 1, math.ceil(seconds / 0.5) do MOCK.Tick(0.5) end
end

local function count(pattern)
    local n = 0
    for _, line in ipairs(MOCK.prints) do if line:find(pattern, 1, true) then n = n + 1 end end
    return n
end

local function endsDash(s) return type(s) == "string" and s:sub(-1) == "-" end

-- Forever: your name "Aalina Windsong" (the unit gives the surname where the
-- realm goes); realm() is what the game answers for the realm.
local function forever(realm, opts)
    opts = opts or {}
    MOCK.SetGuild({ roster = { { name = "Aalina Windsong", rank = 1, level = 30, online = true } } })
    if opts.secrets then MOCK.EnableSecrets() end
    if opts.db then TALODDB = opts.db end
    GetRealmName = realm
    MOCK.iface = 16001
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Aalina", realm = "Windsong", level = 30,
        faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.Tick(0.3)
    MOCK.cvars.nameplateShowFriends = "1"
    return ns
end

local function readable() return "Mockrealm" end

-- The recruit key, as the game runs Bindings.xml: its body with keystate.
local function bindingPress()
    local f = assert(io.open(ADDON_DIR .. "/Bindings.xml", "rb"))
    local xml = f:read("*a")
    f:close()
    local tag, body = xml:match('(<Binding name="TALOD_RECRUIT_STEP"[^>]*>)(.-)</Binding>')
    check(tag and body, "the recruit step binding")
    local fn = assert(loadstring("local keystate = ...\n" .. body))
    return fn, tag:find('runOnUp="true"', 1, true) ~= nil
end

-- With the realm unreadable (empty, nil, hidden): names, targets and the key.
local function unreadable(ns)
    local G, O = ns.Guild, ns.Outbox
    check(G.SplitNames(), "Forever names")
    check(G.FullName("Shiney", "Zapdos") == "Shiney Zapdos", "the unit's two values: " .. tostring(G.FullName("Shiney", "Zapdos")))
    check(G.FromFull("Shiney Zapdos") == "Shiney Zapdos", "a /who name: " .. tostring(G.FromFull("Shiney Zapdos")))
    check(G.FullName("Shiney Zapdos") == "Shiney Zapdos", "a typed name: " .. tostring(G.FullName("Shiney Zapdos")))
    check(G.Me() == "Aalina Windsong", "your own name: " .. tostring(G.Me()))
    check(G.Key() == nil and G.Data() == nil, "no guild record under \"Brave Souls-\"")
    check(G.Target("Shiney Zapdos-") == "Shiney Zapdos", "a saved \"-\" name targets First Surname: " .. tostring(G.Target("Shiney Zapdos-")))
    check(G.Canon("Shiney Zapdos-") == "Shiney Zapdos" and G.WithRealm("Mira Stone") == "Mira Stone",
        "a name kept without the realm stays without it: " .. tostring(G.Canon("Shiney Zapdos-")))
end

local function presses(n, label)
    for _ = 1, n do
        _G.TALODRecruitStep:Click()
        wait(1)
    end
    check(#MOCK.whispers == 0, label .. ": no whisper while the realm is unknown: " .. #MOCK.whispers)
end

local function realmScenario(secrets)
    local mode = "empty"
    local realm = function()
        if mode == "empty" then return "" end
        if mode == "nil" then return nil end
        if mode == "hidden" then return MOCK.Secret("Mockrealm") end
        return "Mockrealm"
    end
    local ns = forever(realm, { secrets = secrets })
    local G = ns.Guild
    unreadable(ns)
    -- Players met meanwhile: on the list under their realm-less name.
    plateAdd("nameplate1", MOCK.Friend({ name = "Shiney", realm = "Zapdos", guid = "Player-1-S", level = 12 }))
    plateAdd("nameplate2", MOCK.Friend({ name = "Mira", realm = "Stone", guid = "Player-1-M", level = 14 }))
    wait(6)
    for _, c in ipairs(G.Candidates()) do check(not endsDash(c.full), "no \"-\" name on the list: " .. c.full) end
    MOCK.prints = {}
    -- The line each press shows on screen (the game's error frame).
    local shown = {}
    UIErrorsFrame = { AddMessage = function(_, text) shown[#shown + 1] = text end }
    presses(3, "empty")
    mode = "nil"
    unreadable(ns)
    presses(3, "nil")
    if secrets then
        mode = "hidden"
        unreadable(ns)
        presses(3, "hidden")
    end
    check(count(WAIT) == 1, "one message for the wait, not one per press: " .. count(WAIT))
    check(#shown == 0, "no on-screen line per press while waiting: " .. tostring(shown[1]))
    -- The Next whisper path waits too, quietly.
    check(G.Invite("Shiney Zapdos") == false and #MOCK.whispers == 0, "a row click waits as well")
    check(count(WAIT) == 1, "still one message")
    -- The realm comes: steps go on by themselves.
    mode = "readable"
    _G.TALODRecruitStep:Click()
    wait(2)
    check(#MOCK.whispers == 1, "the next press whispers: " .. #MOCK.whispers)
    check(#shown == 1, "and says so on screen again: " .. #shown)
    local target = MOCK.whispers[1].target
    check(not endsDash(target) and not target:find("-", 1, true), "First Surname, no realm, no \"-\": " .. tostring(target))
    check(target == "Shiney Zapdos" or target == "Mira Stone", "a player from the list: " .. tostring(target))
    local g = G.Data()
    check(g and g.recruits[target .. "-Mockrealm"] and g.recruits[target .. "-Mockrealm"].status == "asked",
        "kept under the full name with the realm")
    for full in pairs(g.recruits) do check(not endsDash(full), "no \"-\" key: " .. full) end
    check(count(WAIT) == 1, "no further wait message")
    -- Whatever reaches the Outbox: never a bare "-" (on Forever, no realm of yours either).
    ns.Outbox.Whisper("hello there", "Kade Moon-")
    ns.Outbox.Whisper("hello again", "Kade Moon-Mockrealm")
    local a, b = MOCK.whispers[#MOCK.whispers - 1], MOCK.whispers[#MOCK.whispers]
    check(a and a.target == "Kade Moon", "the Outbox drops a bare \"-\": " .. tostring(a and a.target))
    check(b and b.target == "Kade Moon", "and your realm on Forever: " .. tostring(b and b.target))
    -- A realm once read stays for the session if a later read comes back empty.
    mode = "empty"
    MOCK.Tick(5)
    check(G.MyRealm() == "Mockrealm", "the realm read earlier is kept: " .. tostring(G.MyRealm()))
end

scenarios.guild_realm_unread_forever = function() realmScenario(false) end
scenarios.guild_realm_unread_forever_hidden = function() realmScenario(true) end

-- Classic Era: "Name" (or "Name-Realm" for another realm) as before, never "Name-".
scenarios.guild_realm_unread_era = function()
    local known = false
    MOCK.SetGuild()
    GetRealmName = function() return known and "Mockrealm" or "" end
    local ns = T.boot(11509)
    local G = ns.Guild
    MOCK.cvars.nameplateShowFriends = "1"
    check(not G.SplitNames(), "Era names")
    check(G.FullName("Bob") == "Bob" and G.FromFull("Bob") == "Bob", "no \"-\" without the realm: " .. tostring(G.FullName("Bob")))
    check(G.FullName("Bob", "Otherrealm") == "Bob-Otherrealm", "another realm is kept")
    check(G.Target("Bob-") == "Bob" and G.Key() == nil, "a saved \"-\" name targets Name")
    plateAdd("nameplate1", MOCK.Friend({ name = "Bob", guid = "Player-1-B", level = 12 }))
    wait(6)
    MOCK.prints = {}
    for _ = 1, 3 do _G.TALODRecruitStep:Click() wait(1) end
    check(#MOCK.whispers == 0 and #MOCK.guildInvites == 0 and #MOCK.whoQueries == 0, "nothing sent while waiting")
    check(count(WAIT) == 1, "one message: " .. count(WAIT))
    known = true
    for _ = 1, 4 do
        if #MOCK.whispers > 0 then break end
        _G.TALODRecruitStep:Click()
        wait(2)
    end
    check(#MOCK.whispers == 1 and MOCK.whispers[1].target == "Bob", "whispered Bob on your realm: "
        .. tostring(MOCK.whispers[1] and MOCK.whispers[1].target))
    check(G.Data().recruits["Bob-Mockrealm"] ~= nil, "kept as Bob-Mockrealm")
    for _, inv in ipairs(MOCK.guildInvites) do
        local t = type(inv) == "table" and (inv.target or inv[1]) or inv
        check(not endsDash(t), "no invite to a \"-\" name: " .. tostring(t))
    end
    check(G.Target("Bob-Otherrealm") == "Bob-Otherrealm" and G.Target("Bob-Mockrealm") == "Bob", "Era targets as today")
    ns.Outbox.Whisper("hi", "Bob-")
    check(MOCK.whispers[#MOCK.whispers].target == "Bob", "the Outbox drops a bare \"-\": " .. tostring(MOCK.whispers[#MOCK.whispers].target))
end

-- A save from 0.35.1 with names ending in "-": the guild kept as "Brave
-- Souls-" and players under both forms. One record each after the load,
-- nothing lost; the pass run again changes nothing.
local function dump(v, seen)
    if type(v) ~= "table" then return type(v) .. ":" .. tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = tostring(k) .. "=" .. dump(v[k]) end
    return "{" .. table.concat(out, ",") .. "}"
end

scenarios.guild_realm_repair = function()
    local now = MOCK.now or os.time()
    local day = math.floor(now / 86400)
    local db = { guild = { guilds = {
        ["Brave Souls-"] = {
            members = { ["Aalina Windsong-"] = { rank = 1, lastOnline = now - 600, note = "old note" },
                ["Old Pal-"] = { rank = 3, lastOnline = now - 500 } },
            -- The promote is the same change the guild's own log holds.
            log = { { t = now - 400, k = "join", n = "Old Pal-" }, { t = now - 110, k = "promote", n = "Old Pal-" } },
            -- The game's event log read under this key: the invite again under the full key.
            events = { "n" .. (now - 3000) .. "|sinvite|sAalina Windsong-|sShiney Zapdos-|",
                "n" .. (now - 150) .. "|sjoin|sMira Stone-||" },
            recruits = {
                ["Shiney Zapdos-"] = { name = "Shiney Zapdos", status = "asked", invited = now - 200, t = now - 200,
                    invites = 0, by = "Aalina Windsong-", whisper = "Hi Shiney!", src = "who",
                    chat = { { t = now - 200, me = true, text = "Hi Shiney!" } } },
                ["Mira Stone-"] = { name = "Mira Stone", status = "notfound", invited = now - 150, t = now - 150,
                    invites = 0, by = "Aalina Windsong-", whisper = "Hi Mira!" },
            },
            cold = {}, dict = {}, rules = {}, ranks = {}, namesV = 2, chatV = 2,
            chat = { ["Old Pal-"] = { n = 3, first = now - 900, last = now - 400, d = { [day] = 3 } } },
        },
        [KEY] = {
            members = { ["Aalina Windsong-Mockrealm"] = { rank = 1, lastOnline = now },
                ["Old Pal-Mockrealm"] = { rank = 3, lastOnline = now - 100 } },
            log = { { t = now - 100, k = "promote", n = "Old Pal-Mockrealm" } },
            events = { "n" .. (now - 2400) .. "|sinvite|sAalina Windsong-Mockrealm|sShiney Zapdos-Mockrealm|" },
            recruits = {
                ["Shiney Zapdos-Mockrealm"] = { name = "Shiney Zapdos", status = "declined", invited = now - 100,
                    t = now - 90, invites = 1, by = "Aalina Windsong-Mockrealm", chat = { { t = now - 95, text = "no thanks" } } },
                ["Kade Moon-"] = { name = "Kade Moon-", status = "asked", invited = now - 50, t = now - 50, invites = 0,
                    by = "Aalina Windsong-", replied = now - 40, unread = 1, chat = { { t = now - 40, text = "sure!" } } },
            },
            -- Cold: one under a "-" name, one whose recruiter is a "-" name in the dictionary.
            cold = { ["Cold One-"] = "sinvited|n" .. (now - 300) .. "|n" .. (now - 300) .. "|sAalina Windsong-|n20|sMAGE|||sCold One",
                ["Dict User-Mockrealm"] = "sinvited|n" .. (now - 310) .. "|n" .. (now - 310) .. "|d1|n21|sPRIEST|||sDict User" },
            dict = { "Aalina Windsong-" },
            rules = {}, ranks = {}, namesV = 2, chatV = 2,
            chat = { ["Old Pal-Mockrealm"] = { n = 2, first = now - 300, last = now - 100, d = { [day] = 2 } } },
        },
    } } }
    local ns = forever(readable, { db = db })
    local G = ns.Guild
    local g = G.Data()
    -- The names are repaired in the background (guild_realm_repair_steps).
    for _ = 1, 200 do
        if not ns.Data.Queued("guild:realm:" .. KEY) then break end
        MOCK.Tick(0.05)
    end
    local root = TALODDB.guild
    check(root.guilds["Brave Souls-"] == nil and root.guilds[KEY] == g, "one guild, under its full key")
    local function rec(full) return G.Recruit(full) end
    -- Every name has its realm; nothing ends in "-".
    local n = 0
    for _, map in ipairs({ g.recruits, g.cold, g.members, g.chat }) do
        for k in pairs(map) do check(not endsDash(k), "no \"-\" key: " .. k) end
    end
    for _ in pairs(g.recruits) do n = n + 1 end
    for _ in pairs(g.cold) do n = n + 1 end
    check(n == 5, "five players, none lost: " .. n)
    local shiney = rec("Shiney Zapdos-Mockrealm")
    check(shiney.status == "declined" and shiney.invites == 1, "the further status kept: " .. tostring(shiney.status))
    check(shiney.whisper == "Hi Shiney!" and shiney.src == "who", "the other record's fields filled in")
    check(#shiney.chat == 2 and shiney.chat[1].me and shiney.chat[2].text == "no thanks", "both chats, in order")
    check(rec("Mira Stone-Mockrealm") and rec("Mira Stone-Mockrealm").status == "notfound", "moved: Mira")
    local kade = rec("Kade Moon-Mockrealm")
    check(kade and kade.unread == 1 and kade.name == "Kade Moon" and #kade.chat == 1, "moved with its reply: Kade")
    check(kade.by == "Aalina Windsong-Mockrealm", "the recruiter's name repaired: " .. tostring(kade.by))
    local cold = rec("Cold One-Mockrealm")
    check(cold and cold.status == "invited" and cold.level == 20 and cold.by == "Aalina Windsong-Mockrealm",
        "a cold record moved and repaired: " .. tostring(cold and cold.by))
    check(g.dict[1] == "Aalina Windsong-Mockrealm" and rec("Dict User-Mockrealm").by == "Aalina Windsong-Mockrealm",
        "the dictionary's recruiter name repaired")
    check(g.members["Old Pal-Mockrealm"].lastOnline == now - 100 and g.members["Aalina Windsong-Mockrealm"].lastOnline == now,
        "members: the newer record kept")
    check(g.members["Aalina Windsong-Mockrealm"].note == "old note", "and the older one's fields filled in")
    check(g.chat["Old Pal-Mockrealm"].n == 5 and g.chat["Old Pal-Mockrealm"].d[day] == 5
        and g.chat["Old Pal-Mockrealm"].first == now - 900, "guild chat counts added up")
    check(#g.log == 2 and g.log[1].n == "Old Pal-Mockrealm" and g.log[1].t < g.log[2].t, "both logs, in order")
    check(g.log[2].k == "promote" and g.log[2].t == now - 100, "the promote both logs hold kept once: " .. #g.log)
    -- The same event under the old and the full key: once, the guild's own.
    local invites, kinds = 0, {}
    for _, e in G.Events(g) do
        check(not endsDash(e.a) and not endsDash(e.b), "no \"-\" name in the event log: " .. tostring(e.a))
        if e.k == "invite" and e.b == "Shiney Zapdos-Mockrealm" then invites = invites + 1 end
        kinds[#kinds + 1] = e.k .. "@" .. tostring(now - e.t)
    end
    check(invites == 1, "the invite both keys hold, once: " .. invites)
    check(#g.events == 2 and table.concat(kinds, ",") == "invite@2400,join@150",
        "the other event kept, in time order: " .. table.concat(kinds, ","))
    check(g.realmV == 1, "done")
    -- Again: nothing changes.
    local before = dump(root)
    G.RepairGuild(root, KEY)
    G.RepairNames(g)
    check(dump(root) == before, "the pass run again changes nothing")
    -- No whisper or invite went out from the load.
    check(#MOCK.whispers == 0 and #MOCK.guildInvites == 0, "nothing sent")
end

-- A long recruiting run's save: the names are repaired in a background job,
-- in steps over several frames, never in one; the marker (realmV) is set
-- only once it is done, and nothing is lost.
scenarios.guild_realm_repair_steps = function()
    local now = MOCK.now or os.time()
    local N, cold = 3000, {}
    for i = 1, N do
        local by = i % 10 == 0 and "Aalina Windsong-" or "Aalina Windsong-Mockrealm"
        local full = i % 20 == 0 and ("P" .. i .. " Zed-") or ("P" .. i .. " Zed-Mockrealm")
        cold[full] = "sinvited|n" .. (now - 3000 - i) .. "|n" .. (now - 3000 - i) .. "|s" .. by .. "|n20|sMAGE|||sP" .. i .. " Zed"
    end
    local events = {}
    for i = 1, 500 do events[i] = "n" .. (now - 90000 + i) .. "|sinvite|sAalina Windsong-|sP" .. i .. " Zed-Mockrealm|" end
    local db = { guild = { guilds = { [KEY] = { members = {}, log = {}, events = events, recruits = {}, cold = cold,
        dict = {}, rules = {}, ranks = {}, namesV = 2, chatV = 2 } } } }
    -- A fake profiler clock, 1 ms per read: a job's slice ends after a few steps.
    local ms = 0
    debugprofilestop = function() ms = ms + 1 return ms end
    MOCK.SetGuild({ roster = { { name = "Aalina Windsong", rank = 1, level = 30, online = true } } })
    TALODDB = db
    GetRealmName = readable
    MOCK.iface = 16001
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Aalina", realm = "Windsong", level = 30,
        faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    local G, D = ns.Guild, ns.Data
    local calls, inJob, first = 0, true, nil
    local real = G.RepairNames
    G.RepairNames = function(g)
        calls = calls + 1
        inJob = inJob and D.InJob()
        return real(g)
    end
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    local g = G.Data()
    check(g and g.realmV ~= 1, "not repaired in the first Data(): " .. tostring(g and g.realmV))
    local job, frames, midway = "guild:realm:" .. KEY, 0, false
    check(D.Queued(job), "a background job")
    while D.Queued(job) and frames < 5000 do
        MOCK.Tick(0.02)
        frames = frames + 1
        if D.Queued(job) and calls == 1 and g.realmV ~= 1 then midway = true end
    end
    debugprofilestop = nil
    check(not D.Queued(job) and calls == 1 and inJob, "ran once, inside the job: " .. calls .. " " .. tostring(inJob))
    check(frames > 3 and midway, "over several frames, the marker unset midway: " .. frames)
    check(g.realmV == 1, "the marker once done")
    local n = 0
    for _, map in ipairs({ g.recruits, g.cold }) do
        for k in pairs(map) do
            n = n + 1
            check(not endsDash(k), "no \"-\" key: " .. k)
        end
    end
    check(n == N, "every player kept: " .. n)
    check(G.Recruit("P20 Zed-Mockrealm").by == "Aalina Windsong-Mockrealm", "a moved record repaired")
    for _, e in G.Events(g) do check(e.a == "Aalina Windsong-Mockrealm", "an event repaired: " .. tostring(e.a)) end
    check(#MOCK.whispers == 0 and #MOCK.guildInvites == 0, "nothing sent")
end

-- The guild 0.35.1 kept as "Brave Souls-" beside the one under its full key,
-- each with a long recruiting run: merged in a background job, in steps over
-- several frames, never in the first Data(); every player kept once, the
-- events both copies hold once, the pass run again changes nothing. A
-- session that ends midway (a /reload, the saved table as written) goes on
-- at the next login and ends with the same guild.
local OLD = "Brave Souls-"
local M_COLD, M_OWN, M_MEMBERS = 3000, 200, 200

local function mergeDb(now)
    local oldCold, ownCold = {}, {}
    for i = 1, M_COLD do
        local t = now - 5000 - i
        oldCold["P" .. i .. " Zed-"] = "sinvited|n" .. t .. "|n" .. t .. "|d1|n20|sMAGE|||sP" .. i .. " Zed"
        if i % 10 == 0 then
            ownCold["P" .. i .. " Zed-Mockrealm"] = "sdeclined|n" .. (t + 60) .. "|n" .. (t + 60) .. "|d1|n21|sMAGE|||sP" .. i .. " Zed"
        end
    end
    for i = 1, M_OWN do
        ownCold["T" .. i .. " Zed-Mockrealm"] = "sinvited|n" .. (now - 4000 - i) .. "|n" .. (now - 4000 - i) .. "|d1|n22|sPRIEST|||sT" .. i .. " Zed"
    end
    local oldMembers, ownMembers, oldChat, ownChat = {}, {}, {}, {}
    for i = 1, M_MEMBERS do
        oldMembers["M" .. i .. " Zed-"] = { rank = 3, lastOnline = now - 9000 - i, note = "n" .. i }
        oldChat["M" .. i .. " Zed-"] = { n = 2, first = now - 9000, last = now - 8000 }
        if i <= 100 then
            ownMembers["M" .. i .. " Zed-Mockrealm"] = { rank = 3, lastOnline = now - i }
            ownChat["M" .. i .. " Zed-Mockrealm"] = { n = 1, first = now - 7000, last = now - 6000 }
        end
    end
    -- 300 invites read under the old key; the first 100 read again under the
    -- full key (times within the log's precision), and 50 of its own.
    local oldEvents, ownEvents = {}, {}
    for i = 1, 300 do
        oldEvents[i] = "n" .. (now - 90000 + i * 60) .. "|sinvite|sAalina Windsong-|sQ" .. i .. " Zed-|"
    end
    for i = 1, 100 do
        ownEvents[#ownEvents + 1] = "n" .. (now - 90000 + i * 60 + 1200) .. "|sinvite|sAalina Windsong-Mockrealm|sQ" .. i .. " Zed-Mockrealm|"
    end
    for i = 1, 50 do
        ownEvents[#ownEvents + 1] = "n" .. (now - 50000 + i * 60) .. "|sinvite|sAalina Windsong-Mockrealm|sR" .. i .. " Zed-Mockrealm|"
    end
    return { guild = { guilds = {
        [OLD] = { members = oldMembers, log = { { t = now - 8500, k = "join", n = "M1 Zed-" } }, events = oldEvents,
            recruits = {}, cold = oldCold, dict = { "Aalina Windsong-" }, rules = {}, ranks = {}, namesV = 2, chatV = 2,
            chat = oldChat, eventsSince = now - 95000 },
        [KEY] = { members = ownMembers, log = { { t = now - 8000, k = "join", n = "M2 Zed-Mockrealm" } }, events = ownEvents,
            recruits = {}, cold = ownCold, dict = { "Aalina Windsong-Mockrealm" }, rules = {}, ranks = {}, namesV = 2,
            chatV = 2, chat = ownChat, realmV = 1, eventsSince = now - 60000 },
    } } }
end

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

-- A login on db with the fake profiler clock (1 ms per read: a slice ends
-- after a few steps). Returns ns and what RepairGuild saw.
local function mergeLogin(db, reloading)
    if reloading then
        MOCK.FireEvent("PLAYER_LOGOUT")
        for i = #MOCK.frames, 1, -1 do MOCK.frames[i] = nil end
        for k in pairs(MOCK.events) do MOCK.events[k] = nil end
        MOCK.timers = {}
    end
    local ms = 0
    debugprofilestop = function() ms = ms + 1 return ms end
    MOCK.SetGuild({ roster = { { name = "Aalina Windsong", rank = 1, level = 30, online = true } } })
    TALODDB = db
    GetRealmName = readable
    MOCK.iface = 16001
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "Aalina", realm = "Windsong", level = 30,
        faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    local seen = { calls = 0, inJob = true }
    local real = ns.Guild.RepairGuild
    ns.Guild.RepairGuild = function(...)
        seen.calls = seen.calls + 1
        seen.inJob = seen.inJob and ns.Data.InJob()
        return real(...)
    end
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    return ns, seen
end

local function oldLeft()
    local old = TALODDB.guild.guilds[OLD]
    if not old then return 0 end
    local n = 0
    for _ in pairs(old.cold or {}) do n = n + 1 end
    for _ in pairs(old.recruits or {}) do n = n + 1 end
    return n
end

-- Ticks until the repair job is done (or stop() says so); the frames it took.
local function mergeRun(ns, stop)
    local job, frames = "guild:realm:" .. KEY, 0
    while ns.Data.Queued(job) and frames < 20000 do
        MOCK.Tick(0.02)
        frames = frames + 1
        if stop and stop() then break end
    end
    return frames
end

-- The guild as the addon reads it: players with their status, recruiter and
-- level, members, chat counts, the event log.
local function summary(ns, g)
    local G, out, n = ns.Guild, {}, 0
    local names = {}
    for full in pairs(g.recruits) do names[#names + 1] = full end
    for full in pairs(g.cold) do if g.recruits[full] == nil then names[#names + 1] = full end end
    table.sort(names)
    for _, full in ipairs(names) do
        local r = G.Recruit(full)
        n = n + 1
        out[#out + 1] = full .. "=" .. tostring(r.status) .. "/" .. tostring(r.by) .. "/" .. tostring(r.level)
    end
    local members = {}
    for full, m in pairs(g.members) do if not full:find("^Aalina") then members[#members + 1] = full .. "@" .. tostring(m.lastOnline) .. tostring(m.note) end end
    table.sort(members)
    local chat = {}
    for full, c in pairs(g.chat or {}) do chat[#chat + 1] = full .. "#" .. tostring(c.n) end
    table.sort(chat)
    local events = {}
    for _, e in G.Events(g) do events[#events + 1] = e.k .. ":" .. tostring(e.a) .. ">" .. tostring(e.b) .. "@" .. tostring(e.t) end
    local logs = {}
    for _, e in ipairs(g.log) do if not tostring(e.n):find("^Aalina") then logs[#logs + 1] = e.k .. ":" .. tostring(e.n) .. "@" .. tostring(e.t) end end
    return { players = n, text = table.concat(out, ";") .. "|" .. table.concat(members, ";") .. "|" .. table.concat(chat, ";")
        .. "|" .. table.concat(events, ";") .. "|" .. table.concat(logs, ";") .. "|" .. tostring(g.eventsSince),
        members = #members, events = events }
end

-- The checks every finished merge must pass; returns its summary.
local function mergeDone(ns, label)
    local root, G = TALODDB.guild, ns.Guild
    local g = root.guilds[KEY]
    check(root.guilds[OLD] == nil and G.Data() == g, label .. ": one guild, under its full key")
    check(g.realmV == 1, label .. ": the marker once done")
    for _, map in ipairs({ g.recruits, g.cold, g.members, g.chat }) do
        for k in pairs(map) do check(not endsDash(k), label .. ": no \"-\" key: " .. k) end
    end
    local before = dump(root)
    G.RepairGuild(root, KEY)
    G.RepairNames(g)
    check(dump(root) == before, label .. ": the pass run again changes nothing")
    local s = summary(ns, g)
    check(s.players == M_COLD + M_OWN, label .. ": every player once: " .. s.players)
    check(s.members == M_MEMBERS, label .. ": every member once: " .. s.members)
    local q, seen = 0, {}
    for _, e in ipairs(s.events) do
        local who = e:match(">(.-)@")
        check(not seen[who], label .. ": an event once: " .. tostring(who))
        seen[who] = true
        if who:match("^Q") then q = q + 1 end
    end
    check(#s.events == 350 and q == 300, label .. ": the events both copies hold once: " .. #s.events .. " " .. q)
    check(G.Recruit("P10 Zed-Mockrealm").by == "Aalina Windsong-Mockrealm", label .. ": a merged record's recruiter repaired")
    check(#MOCK.whispers == 0 and #MOCK.guildInvites == 0, label .. ": nothing sent")
    return s
end

scenarios.guild_realm_merge_steps = function()
    local now = MOCK.now or os.time()
    local base = mergeDb(now)
    -- One session from start to end.
    local ns, seen = mergeLogin(copy(base))
    local g = ns.Guild.Data()
    check(TALODDB.guild.guilds[OLD] ~= nil and oldLeft() == M_COLD, "not merged in the first Data(): " .. oldLeft())
    check(ns.Data.Queued("guild:realm:" .. KEY), "a background job")
    local midway = false
    local frames = mergeRun(ns, function()
        if TALODDB.guild.guilds[OLD] and oldLeft() < M_COLD and g.realmV ~= 1 then midway = true end
    end)
    debugprofilestop = nil
    check(seen.calls == 1 and seen.inJob, "merged once, inside the job: " .. seen.calls .. " " .. tostring(seen.inJob))
    check(frames > 3 and midway, "over several frames, the old guild there midway: " .. frames)
    local whole = mergeDone(ns, "one session")

    -- A session that ends midway (while the players move, and while the
    -- guild chat counts do): the saved table as written, a new login.
    local function moved(map)
        local n = 0
        for k in pairs(map or {}) do if endsDash(k) then n = n + 1 end end
        return n
    end
    local stops = {
        players = function(g2) local n = moved(g2.recruits) return n > 0 and n < M_COLD / 2 end,
        chat = function(g2) local n = moved(g2.chat) return n > 0 and n < M_MEMBERS end,
    }
    for _, at in ipairs({ "players", "chat" }) do
        ns = mergeLogin(copy(base), true)
        local g2 = ns.Guild.Data()
        mergeRun(ns, function() return stops[at](g2) end)
        check(stops[at](g2) and TALODDB.guild.guilds[OLD] ~= nil and g2.realmV ~= 1, "stopped midway (" .. at .. ")")
        ns = mergeLogin(copy(TALODDB), true)
        ns.Guild.Data()
        mergeRun(ns)
        debugprofilestop = nil
        local resumed = mergeDone(ns, "resumed (" .. at .. ")")
        check(resumed.text == whole.text, "resumed (" .. at .. "): the same guild as in one session")
    end
end

-- The recruit key: one step per press, on the key's down; a held key (the
-- game repeating its down) never steps again; the click binding steps on the
-- up only.
scenarios.guild_realm_key_hold = function()
    local ns = forever(readable)
    local G = ns.Guild
    local steps = 0
    local real = G.RecruitStep
    G.RecruitStep = function(...) steps = steps + 1 return real(...) end
    local press, runOnUp = bindingPress()
    check(runOnUp, "the binding is told the key came up (runOnUp)")
    press("down")
    check(steps == 1, "a press: one step")
    for _ = 1, 20 do
        MOCK.time = MOCK.time + 0.03
        press("down")
    end
    check(steps == 1, "held (the down repeated): no further step: " .. steps)
    press("up")
    check(steps == 1, "the release does not step")
    MOCK.time = MOCK.time + 0.1
    press("down")
    press("up")
    check(steps == 2, "the next press: one step")
    -- An up the game lost: the next real press still steps.
    press("down")
    MOCK.time = MOCK.time + 1
    press("down")
    check(steps == 4, "a press after a lost up: " .. steps)
    press("up")
    -- The click binding (Set recruit key): the down of the click does nothing.
    local b = _G.TALODRecruitStep
    b:Fire("OnClick", "LeftButton", true)
    check(steps == 4, "a click's down: no step")
    b:Fire("OnClick", "LeftButton", false)
    check(steps == 5, "its up: one step")
end
