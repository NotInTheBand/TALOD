-- Saved-data safety: settings reset, stores across versions, failed
-- migrations, seals at logout, the set-aside list, the archive and
-- character keys.
local scenarios, T = ...
local check, boot, slash = T.check, T.boot, T.slash

-- /talod reset keeps every saved store (logs, tracked craft, the swap
-- weapon, sharing consent) and the data keys that are not stores.
scenarios.saved_reset_keeps_every_store = function()
    local ns = boot(16001)
    local St = ns.Store
    local markers = {}
    for _, def in ipairs(St.DEFS) do
        local v = { kept = def.key }
        markers[def.key] = v
        TALODDB[def.key] = v
    end
    TALODDB.guildShare = { recruiting = true, prof = false }
    markers.guildShare = TALODDB.guildShare
    for _, key in ipairs(ns.Main.DATA_KEYS) do
        if markers[key] == nil then
            local v = { kept = key }
            markers[key] = v
            TALODDB[key] = v
        end
    end
    TALODDB.panelScale = 1.7
    slash("reset")
    MOCK.AcceptPopup()
    check(TALODDB.panelScale ~= 1.7, "settings reset")
    for key, v in pairs(markers) do
        check(TALODDB[key] == v, key .. " kept by the reset")
    end
    check(TALODDB.guildShare.recruiting == true and TALODDB.guildShare.prof == false, "sharing consent kept as answered")
end

-- A store parked by a newer version comes back after a trip to an older
-- version: what the older version gathered meanwhile is kept whole (not a
-- size note in the quarantine), and the older version's own load ignores it.
scenarios.saved_parked_return_keeps_older_data = function()
    local ns = boot(11509)
    local St = ns.Store
    local def = St.Def("journal")
    local real = def.version
    TALODDB.store.v.journal = real + 1
    TALODDB.journal = { { t = 1700000000, key = "FromTheFuture" } }
    St.Load(false)
    check(St.Parked().journal, "parked by the older version")
    -- The older version plays: 80 sightings.
    local meanwhile = {}
    for i = 1, 80 do meanwhile[i] = { t = 1700000000 + i, key = "Seen" .. i, zone = string.rep("z", 40) } end
    TALODDB.journal = meanwhile
    def.version = real + 1
    St.Load(false)
    def.version = real
    check(TALODDB.journal[1].key == "FromTheFuture", "the newer data restored")
    local kept
    for key, p in pairs(St.Parked()) do
        if type(key) == "string" and key:find("^journal#older") then kept = p end
    end
    check(kept and type(kept.data) == "table" and #kept.data == 80 and kept.data[80].key == "Seen80",
        "what the older version gathered is kept whole")
    check(kept.v == real, "with the version it was saved at")
    for _, q in ipairs(St.Quarantined()) do
        check(not tostring(q.value):find("too big to keep"), "no size note instead of the data")
    end
    check(St.ReportText():find("older version", 1, true), "/talod data lists it")
    -- The older version loads again: the newer data is parked again, the kept copy is left alone.
    St.Load(false)
    check(St.Parked().journal and St.Parked().journal.data[1].key == "FromTheFuture", "parked again")
    local still = 0
    for key, p in pairs(St.Parked()) do
        if type(key) == "string" and key:find("^journal#older") then still = still + 1 check(p == kept, "the same copy") end
    end
    check(still == 1 and #kept.data == 80, "the kept copy is left alone")
end

-- A migration meets one malformed entry: the entry alone is set aside (the
-- walker skips what is not a table), every recruit stays.
scenarios.saved_migration_skips_bad_entry = function()
    local recruits = {}
    for i = 1, 100 do
        recruits["Recruit" .. i .. "-Mockrealm"] = { status = "declined", t = 1700000000 + i, invited = 1700000000 + i, by = "Tester-Mockrealm" }
    end
    local ns = boot(16001, { db = {
        store = { v = { guild = 5 }, addon = "0.30.0" },
        guild = { guilds = { ["Brave Souls-Mockrealm"] = { recruits = recruits, members = {}, log = {}, events = {} }, [2] = 7 } },
    } })
    local g = TALODDB.guild.guilds["Brave Souls-Mockrealm"]
    local n = 0
    for _ in pairs(g and g.recruits or {}) do n = n + 1 end
    for _ in pairs(g and g.cold or {}) do n = n + 1 end
    check(n == 100, "every recruit kept: " .. n)
    check(TALODDB.guild.guilds[2] == nil, "the bad entry left the store")
    local found
    for _, q in ipairs(ns.Store.Quarantined()) do if q.path == "guild.guilds.2" and q.value == 7 then found = true end end
    check(found, "and was set aside on its own")
    TALODDB.errorLog = {}
end

-- A migration step that fails keeps the whole store (not a size note) in
-- store.parked, and the store starts fresh.
scenarios.saved_failed_migration_kept_whole = function()
    local ns = boot(11509)
    local St = ns.Store
    local def = St.Def("journal")
    local oldMigrate, oldVersion = def.migrate, def.version
    def.version = oldVersion + 1
    def.migrate = { [oldVersion + 1] = function() error("boom") end }
    local rows = {}
    for i = 1, 120 do rows[i] = { t = 1700000000 + i, key = "Row" .. i, zone = string.rep("z", 60) } end
    TALODDB.journal = rows
    St.Load(false)
    def.migrate, def.version = oldMigrate, oldVersion
    TALODDB.errorLog = {}                      -- the error was the test's own
    check(TALODDB.journal == nil or #TALODDB.journal == 0, "the store starts fresh")
    local kept
    for key, p in pairs(St.Parked()) do
        if type(key) == "string" and key:find("^journal#failed") then kept = p end
    end
    check(kept and kept.data == rows and #kept.data == 120, "kept whole")
    check(kept.v == oldVersion and kept.failed == oldVersion + 1, "with the step that failed")
    for _, q in ipairs(St.Quarantined()) do
        check(not tostring(q.value):find("too big to keep"), "no size note instead of the data")
    end
    check(St.ReportText():find("update failed", 1, true), "/talod data lists it")
end

-- An error while sealing at logout never leaves a seal of nothing: the next
-- login reads "not sealed yet", never "edited".
scenarios.saved_seal_error_not_edited = function()
    local ns = boot(11509, { db = { skills = { ["Tester-Mockrealm"] = { current = {
        Tailoring = { cat = "Professions", rank = 120, max = 150 } } } } } })
    local St = ns.Store
    BNGetInfo = function() return 1, "Tester#1234" end
    local function login()
        St.Load()
        MOCK.Tick(0.3)
        for _ = 1, 50 do MOCK.Tick(0.016) end
    end
    MOCK.FireEvent("PLAYER_LOGOUT")
    login()
    check(St.SealState("prof") == "ok", "an honest logout and login: " .. tostring(St.SealState("prof")))
    local seal
    for _, s in ipairs(St.SEALS) do if s.name == "prof" then seal = s end end
    local get = seal.get
    seal.get = function() error("transient") end
    MOCK.FireEvent("PLAYER_LOGOUT")
    seal.get = get
    TALODDB.errorLog = {}                      -- the error was the test's own
    login()
    check(St.SealState("prof") ~= "edited", "no edit mark from our own error: " .. tostring(St.SealState("prof")))
    check(TALODDB.store.edited.prof == nil, "nothing marked")
    -- The next good logout seals again.
    MOCK.FireEvent("PLAYER_LOGOUT")
    login()
    check(St.SealState("prof") == "ok", "sealed again: " .. tostring(St.SealState("prof")))
    -- An error reading the data at login: not checked, not marked.
    for _, which in ipairs({ "prof", "activity" }) do
        for _, s in ipairs(St.SEALS) do if s.name == which then seal = s end end
        get = seal.get
        MOCK.FireEvent("PLAYER_LOGOUT")
        seal.get = function() error("transient") end
        login()
        seal.get = get
        TALODDB.errorLog = {}
        check(St.SealState(which) == "unknown" and TALODDB.store.edited[which] == nil,
            which .. ": an error at login is unknown, never edited: " .. tostring(St.SealState(which)))
        MOCK.FireEvent("PLAYER_LOGOUT")
        login()
        check(St.SealState(which) == "ok", which .. ": checked again at the next login")
    end
end

-- Many unreadable entries at one login never push out the record of a
-- whole store or setting that was set aside: single entries go first.
scenarios.saved_quarantine_keeps_whole_asides = function()
    local journal = {}
    for i = 1, 250 do journal[i] = "garbage" .. i end
    local ns = boot(11509, { db = {
        store = { quarantine = {} },
        oldThingNobodyReads = { 1, 2, 3 },
        journal = journal,
    } })
    local q = ns.Store.Quarantined()
    check(#q == 200, "the list keeps its size: " .. #q)
    local whole
    for _, e in ipairs(q) do if e.key == "oldThingNobodyReads" then whole = e end end
    local seen = {} for _, e in ipairs(q) do seen[tostring(e.key)] = (seen[tostring(e.key)] or 0) + 1 end local ks = {} for k, n in pairs(seen) do ks[#ks + 1] = k .. "=" .. n end
    check(whole, "the set-aside store is still listed: " .. table.concat(ks, " ") .. " " .. tostring(TALODDB.oldThingNobodyReads))
    check(q[#q].path == "journal[250]", "the newest entries are kept")
    -- Older code trims the oldest whatever it is; this one trims single entries first.
    for i = 1, 300 do ns.Store.Quarantine("journal", "journal[x" .. i .. "]", "test", i) end
    whole = nil
    for _, e in ipairs(q) do if e.key == "oldThingNobodyReads" then whole = e end end
    check(whole and #q == 200, "still there after more single entries")
end

-- An entry the archive cannot pack is never dropped in silence: Put says
-- so and the entry is set aside whole (it is small), and nothing empty is
-- archived in its place.
scenarios.saved_archive_unpackable_kept = function()
    C_AddOns = C_AddOns or {}
    local loaded = false
    C_AddOns.GetAddOnInfo = function(name) return name, name, "", true, "DEMAND_LOADED" end
    C_AddOns.IsAddOnLoaded = function(name) return name == "TALOD_Archive" and loaded end
    C_AddOns.LoadAddOn = function() loaded = true TALODArchiveDB = nil return true end
    local ns = boot(11509)
    MOCK.SetGuild()
    local g = ns.Guild.Data()
    local now = MOCK.now
    g.events = { { t = now - 400 * 86400, k = "join", a = { "OddName" } },
        ns.Guild.PackEvent({ t = now - 86400, k = "join", a = "New-Mockrealm" }) }
    check(ns.Archive.Load(), "archive loaded")
    check(ns.Archive.Put("guildEvents", "k", "fine") == true, "a packable value is archived")
    check(ns.Archive.Put("guildEvents", "k", { 1 }) == false, "an unpackable one says so")
    local n = ns.Guild.DropOldEvents(now - 360 * 86400, true, function(k, v) ns.Archive.Put("guildEvents", k, v) end)
    check(n == 1, "the old event left the log")
    for _, e in ns.Archive.Entries("guildEvents") do
        check(e.value ~= nil and e.value ~= "", "nothing empty archived")
    end
    local found = 0
    for _, q in ipairs(ns.Store.Quarantined()) do
        if tostring(q.value):find("OddName", 1, true) then found = found + 1 end
    end
    check(found == 1, "the event that could not be archived is set aside whole: " .. found)
end

-- Forever character keys. A Forever player's UnitName is "First", "Surname".
-- Each character its own GUID (To Cloudy is the save's own character).
local function GuidOf(first, surname)
    if first == "To" and surname == "Cloudy" then return "Player-1-0001" end
    return "Player-1-" .. tostring(first) .. tostring(surname or "")
end

local function foreverLogin(first, surname, db)
    MOCK.iface = 16001
    if db then TALODDB = db end
    MOCK.units.player = { exists = true, guid = GuidOf(first, surname), name = first, realm = surname, level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.Tick(0.3)
    return ns
end

-- The next character logs in (same game session in the mock).
local function switchTo(ns, first, surname)
    MOCK.FireEvent("PLAYER_LOGOUT")
    MOCK.units.player.name, MOCK.units.player.realm, MOCK.units.player.guid = first, surname, GuidOf(first, surname)
    ns.Store.ForgetMe()
    ns.Store.Load(false)
    ns.Store.NoteMe()
end

local function oldSave(extra)
    local db = {
        chars = { ids = { ["To-Mockrealm"] = 1 }, names = { "To-Mockrealm" }, n = 1,
            info = { { first = 1700000000, full = "To Cloudy-Mockrealm", class = "MAGE", level = 20 } } },
        gear = { ["To-Mockrealm"] = { snapshots = { { t = 1700000000, items = {}, stats = {}, reason = "first" } }, ledger = {} } },
        economy = { ["To-Mockrealm"] = { log = { { t = 1700000000, amount = 500, kind = "loot", zone = "Elwynn" } }, days = {} } },
        skills = { ["To-Mockrealm"] = { current = { Tailoring = { cat = "Professions", rank = 50, max = 75 } }, log = {} } },
        craftTrack = { ["To-Mockrealm"] = { mail = { [2589] = { a = 2 } } } },
        fishSwap = { ["To-Mockrealm"] = { mh = 123, t = 1700000000 } },
        store = { v = {}, addon = "0.31.0" },
    }
    for k, v in pairs(extra or {}) do db[k] = v end
    return db
end

local function quarantined(ns)
    local n = 0
    for _, q in ipairs(ns.Store.Quarantined()) do n = n + 1 end
    return n
end

-- (a) One character with a first-name key: all its data is its own after the
-- update, nothing moved, nothing set aside.
scenarios.saved_forever_key_one_character = function()
    local db = oldSave()
    local gear, econ = db.gear["To-Mockrealm"], db.economy["To-Mockrealm"]
    local ns = foreverLogin("To", "Cloudy", db)
    local St = ns.Store
    check(St.CharKey() == "To-Mockrealm", "keeps its key: " .. tostring(St.CharKey()))
    check(St.Me() == 1, "and its number")
    check(TALODDB.gear["To-Mockrealm"] == gear and ns.Gear.Char() == gear, "gear found")
    check(TALODDB.economy["To-Mockrealm"] == econ and #econ.log == 1, "economy found")
    check(ns.CraftTrack.Current() ~= nil or TALODDB.craftTrack["To-Mockrealm"].mail[2589].a == 2, "tracked craft found")
    check(TALODDB.chars.own["To-Mockrealm"] == "To Cloudy-Mockrealm", "the old key's owner recorded")
    check(TALODDB.chars.shared == nil, "nothing flagged")
    check(quarantined(ns) == 0, "nothing set aside")
    check(TALODDB.gear["To Cloudy-Mockrealm"] == nil, "no second record")
    -- Logging in again: still the same.
    switchTo(ns, "To", "Cloudy")
    check(St.CharKey() == "To-Mockrealm" and St.Me() == 1, "the next login too")
    -- A new character with the same first name gets a key of its own and
    -- leaves the old one alone.
    switchTo(ns, "To", "Rainy")
    check(St.CharKey() == "To Rainy-Mockrealm" and St.Me() == 2, "a new character: its own key: " .. tostring(St.CharKey()))
    check(TALODDB.chars.shared == nil, "a new character is not a collision")
    -- What the new character gathers from now on (play time, own looks) is
    -- no sign it wrote under the old key.
    TALODDB.guildActivity = { ["To Rainy-Mockrealm"] = { ["2026-11-01"] = 600 } }
    TALODDB.audit = { chars = { ["To Rainy-Mockrealm"] = { own = true, snaps = {} } } }
    switchTo(ns, "To", "Cloudy")
    check(St.CharKey() == "To-Mockrealm" and ns.Gear.Char() == gear, "the first one still finds everything: " .. tostring(St.CharKey()))
    check(TALODDB.chars.shared == nil, "still not a collision")
    check(quarantined(ns) == 0, "nothing set aside")
end

-- No full name on record (an old registry): the character with that first
-- name logging in is taken as the owner; Era keys never change.
scenarios.saved_forever_key_no_evidence_and_era = function()
    local db = oldSave()
    db.chars.info[1].full = nil
    local ns = foreverLogin("To", "Cloudy", db)
    check(ns.Store.CharKey() == "To-Mockrealm" and ns.Gear.Char() == db.gear["To-Mockrealm"], "owner without a recorded name")
    local ns2 = boot(11509)
    check(ns2.Store.CharKey() == "Tester-Mockrealm", "Era: Name-Realm as before")
end

-- (b) Two characters wrote under one key before the update: flagged, the
-- shared record left as it was (not merged, not deleted), each character
-- now keeps its own key.
scenarios.saved_forever_key_two_characters = function()
    local db = oldSave({ guildActivity = {
        ["To Cloudy-Mockrealm"] = { ["2026-10-01"] = 3600 },
        ["To Rainy-Mockrealm"] = { ["2026-10-02"] = 1800 } } })
    local gear, econ = db.gear["To-Mockrealm"], db.economy["To-Mockrealm"]
    local gearText = nil
    local ns = foreverLogin("To", "Cloudy", db)
    local St = ns.Store
    gearText = St.Serialize(gear)
    check(St.CharKey() == "To Cloudy-Mockrealm", "the colliding character moves to its own key: " .. tostring(St.CharKey()))
    local shared = TALODDB.chars.shared and TALODDB.chars.shared["To-Mockrealm"]
    check(shared and #shared.names == 2, "flagged with both names")
    check(TALODDB.gear["To-Mockrealm"] == gear and St.Serialize(gear) == gearText and TALODDB.economy["To-Mockrealm"] == econ,
        "the shared record left as it was")
    check(St.Me() ~= 1, "a number of its own")
    check(St.ReportText():find("Records two characters shared", 1, true) and St.ReportText():find("To Rainy-Mockrealm", 1, true),
        "/talod data says so")
    check(T.printed("shared one saved record"), "said once in chat")
    switchTo(ns, "To", "Rainy")
    check(St.CharKey() == "To Rainy-Mockrealm", "the other one too")
    check(St.Me() ~= 1 and St.CharId("To Cloudy-Mockrealm") ~= St.Me(), "every character its own number")
    check(TALODDB.gear["To-Mockrealm"] == gear and St.Serialize(gear) == gearText, "still untouched, nothing merged")
    check(quarantined(ns) == 0, "nothing set aside")
    check(St.CharName(1) == "To-Mockrealm", "the shared record is still listed as its own entry")
end

-- An owner is recorded, then another character with that first name shows
-- it had written there too (its play time from before): flagged then.
scenarios.saved_forever_key_collision_found_later = function()
    local db = oldSave()
    local ns = foreverLogin("To", "Cloudy", db)
    local St = ns.Store
    check(St.CharKey() == "To-Mockrealm", "owner first")
    TALODDB.audit = { chars = { ["To Rainy-Mockrealm"] = { own = true, snaps = {} } } }
    switchTo(ns, "To", "Rainy")
    check(St.CharKey() == "To Rainy-Mockrealm", "the other gets its own key")
    check(TALODDB.chars.shared and TALODDB.chars.shared["To-Mockrealm"], "and the old key is flagged")
    switchTo(ns, "To", "Cloudy")
    check(St.CharKey() == "To Cloudy-Mockrealm", "the owner leaves the shared record too")
    check(TALODDB.gear["To-Mockrealm"] and #TALODDB.gear["To-Mockrealm"].snapshots >= 1, "kept")
end

-- The surname may not be readable yet when the saved data loads (Forever).
-- Until it is, nothing is tagged as this character and no full name is
-- written; once it is, the character is placed as usual.
local function lateLogin(ns, first, surname, db)
    if not ns then
        MOCK.iface = 16001
        if db then TALODDB = db end
        MOCK.units.player = { exists = true, guid = GuidOf(first, surname), name = first, realm = nil, level = 20, faction = "Alliance" }
        ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
        MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    else
        MOCK.FireEvent("PLAYER_LOGOUT")
        MOCK.units.player.name, MOCK.units.player.realm, MOCK.units.player.guid = first, nil, GuidOf(first, surname)
        ns.Store.ForgetMe()
        ns.Store.Load(false)
        ns.Store.NoteMe()
    end
    local before = ns.Store.Me()
    local tagged = ns.Store.Tag({})
    MOCK.units.player.realm = surname
    MOCK.Tick(0.3)
    return ns, before, tagged
end

-- Same first name, the newcomer's surname late: he never takes the owner's
-- number nor writes his name over the owner's, and the owner keeps his
-- record at his next login.
scenarios.saved_forever_late_surname_pair = function()
    local db = oldSave()
    local gear = db.gear["To-Mockrealm"]
    local ns = foreverLogin("To", "Cloudy", db)
    local St = ns.Store
    check(St.Me() == 1, "owner first")
    local before, tagged
    ns, before, tagged = lateLogin(ns, "To", "Rainy")
    check(before == nil, "no number while the surname is unreadable: " .. tostring(before))
    check(tagged.c == nil, "nothing tagged meanwhile")
    check(TALODDB.chars.info[1].full == "To Cloudy-Mockrealm", "the owner's name not overwritten early")
    check(St.Me() == 2 and St.CharKey() == "To Rainy-Mockrealm", "placed once readable: " .. tostring(St.Me()))
    MOCK.FireEvent("PLAYER_LOGOUT")
    check(TALODDB.chars.info[1].full == "To Cloudy-Mockrealm", "nor at logout")
    for _ = 1, 2 do
        switchTo(ns, "To", "Cloudy")
        check(St.CharKey() == "To-Mockrealm" and St.Me() == 1 and ns.Gear.Char() == gear, "the owner keeps his record")
        check(TALODDB.chars.shared == nil, "no false collision")
        ns = lateLogin(ns, "To", "Rainy")
        check(St.Me() == 2, "the newcomer keeps his own number")
    end
    check(quarantined(ns) == 0, "nothing set aside")
end

-- A lone character whose surname is late, over several sessions (old record
-- and a brand-new one): never detached from its data, never flagged.
scenarios.saved_forever_late_surname_lone = function()
    local db = oldSave()
    local gear = db.gear["To-Mockrealm"]
    local ns, before = lateLogin(nil, "To", "Cloudy", db)
    local St = ns.Store
    check(before == nil, "nothing guessed at load")
    for i = 1, 3 do
        check(St.CharKey() == "To-Mockrealm" and St.Me() == 1, "session " .. i .. ": its key and number: " .. tostring(St.CharKey()))
        check(ns.Gear.Char() == gear, "session " .. i .. ": its gear")
        check(TALODDB.chars.shared == nil and quarantined(ns) == 0, "session " .. i .. ": nothing flagged")
        check(TALODDB.chars.info[1].full == "To Cloudy-Mockrealm", "session " .. i .. ": its full name")
        ns = lateLogin(ns, "To", "Cloudy")
    end
    -- A brand-new character.
    local ns2 = lateLogin(nil, "Solo", "Sun", {})
    local St2 = ns2.Store
    local key, id = St2.CharKey(), St2.Me()
    check(id ~= nil, "placed once readable")
    ns2.Gear.TakeSnapshot("test")
    local mine = ns2.Gear.Char()
    for i = 1, 3 do
        ns2 = lateLogin(ns2, "Solo", "Sun")
        check(St2.CharKey() == key and St2.Me() == id, "session " .. i .. ": same key and number: " .. tostring(St2.CharKey()))
        check(ns2.Gear.Char() == mine, "session " .. i .. ": its gear")
        check(TALODDB.chars.shared == nil, "never flagged")
        for _, info in pairs(TALODDB.chars.info) do
            check(info.full == nil or info.full:find(" ", 1, true), "never a full name without a surname: " .. tostring(info.full))
        end
    end
end

-- The surname arrives only after PLAYER_ENTERING_WORLD (Forever). With
-- another character of that first name on record, the newcomer waits for
-- its surname instead of being placed on the short key.
local function worldLateLogin(ns, first, surname, db, wait)
    if not ns then
        MOCK.iface = 16001
        if db then TALODDB = db end
        MOCK.units.player = { exists = true, guid = GuidOf(first, surname), name = first, realm = nil, level = 20, faction = "Alliance" }
        ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
        MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    else
        MOCK.FireEvent("PLAYER_LOGOUT")
        MOCK.units.player.name, MOCK.units.player.realm, MOCK.units.player.guid = first, nil, GuidOf(first, surname)
        ns.Store.ForgetMe()
        ns.Store.Load(false)
        ns.Store.NoteMe()
    end
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, math.floor((wait or 5) / 0.5) do MOCK.Tick(0.5) end
    local before = ns.Store.Me()
    MOCK.units.player.realm = surname
    MOCK.Tick(0.3)
    return ns, before
end

local function fullOf(id) return TALODDB.chars.info[id] and TALODDB.chars.info[id].full end

-- An owner recorded, then the same-first-name newcomer's surname arrives
-- after PLAYER_ENTERING_WORLD, both played in turn over several sessions:
-- nothing detached, nothing merged, no false "shared record".
scenarios.saved_forever_surname_after_world_pair = function()
    local db = oldSave()
    local gear = db.gear["To-Mockrealm"]
    local ns = foreverLogin("To", "Cloudy", db)
    local St = ns.Store
    check(St.Me() == 1 and TALODDB.chars.own["To-Mockrealm"] == "To Cloudy-Mockrealm", "owner recorded")
    local rainy
    for i = 1, 3 do
        local before
        ns, before = worldLateLogin(ns, "To", "Rainy")
        -- Its first session: nothing until the surname; later ones: its own number by its GUID.
        check(before == nil or (rainy and before == rainy), "session " .. i .. ": the newcomer is not placed on the owner's key: " .. tostring(before))
        check(St.CharKey() == "To Rainy-Mockrealm" and St.Me() ~= 1, "session " .. i .. ": its own key once readable: "
            .. tostring(St.CharKey()) .. " " .. tostring(St.Me()))
        rainy = rainy or St.Me()
        check(St.Me() == rainy, "session " .. i .. ": the same number every session")
        MOCK.FireEvent("PLAYER_LOGOUT")
        check(fullOf(1) == "To Cloudy-Mockrealm", "session " .. i .. ": the owner's name never overwritten: " .. tostring(fullOf(1)))
        ns, before = worldLateLogin(ns, "To", "Cloudy")
        check(St.CharKey() == "To-Mockrealm" and St.Me() == 1 and ns.Gear.Char() == gear,
            "session " .. i .. ": the owner keeps his record: " .. tostring(St.CharKey()))
        check(TALODDB.chars.shared == nil, "session " .. i .. ": no false shared record")
    end
    check(fullOf(rainy) == "To Rainy-Mockrealm", "the newcomer's own name on its own number")
    check(quarantined(ns) == 0, "nothing set aside")
end

-- Both characters new in a fresh file, each surname after
-- PLAYER_ENTERING_WORLD, played in turn: never merged, never flagged.
scenarios.saved_forever_surname_after_world_fresh = function()
    local ns = worldLateLogin(nil, "To", "Cloudy", {})
    local St = ns.Store
    local cloudy, ckey = St.Me(), St.CharKey()
    check(cloudy ~= nil, "the first character placed")
    ns.Gear.TakeSnapshot("test")
    local cgear = ns.Gear.Char()
    local rainy
    for i = 1, 3 do
        ns = worldLateLogin(ns, "To", "Rainy")
        check(St.Me() ~= cloudy, "session " .. i .. ": the second character never gets the first one's number")
        rainy = rainy or St.Me()
        check(St.Me() == rainy and St.CharKey() == "To Rainy-Mockrealm", "session " .. i .. ": its own key: " .. tostring(St.CharKey()))
        MOCK.FireEvent("PLAYER_LOGOUT")
        check(fullOf(cloudy) == "To Cloudy-Mockrealm", "session " .. i .. ": the first one's name kept: " .. tostring(fullOf(cloudy)))
        ns = worldLateLogin(ns, "To", "Cloudy")
        check(St.Me() == cloudy and St.CharKey() == ckey and ns.Gear.Char() == cgear,
            "session " .. i .. ": the first one keeps its record: " .. tostring(St.CharKey()))
        check(TALODDB.chars.shared == nil, "session " .. i .. ": nothing flagged")
    end
    check(quarantined(ns) == 0, "nothing set aside")
end

-- The surname still unreadable after the long wait, with another character
-- of that first name on record: never placed on the short key (that put its
-- records on the owner's); once the surname shows, its own key and number
-- together, and the owner's name is never replaced. The owner himself,
-- waiting the same way, gets his key back.
scenarios.saved_forever_surname_fallback_session = function()
    local db = oldSave()
    local gear = db.gear["To-Mockrealm"]
    local ns = foreverLogin("To", "Cloudy", db)
    local St = ns.Store
    local before
    ns, before = worldLateLogin(ns, "To", "Rainy", nil, 70)
    check(before == nil, "not placed on the short key after the long wait: " .. tostring(before))
    MOCK.Tick(1)
    check(St.CharKey() == "To Rainy-Mockrealm" and St.Me() ~= 1, "reattached to its own key once the surname shows: "
        .. tostring(St.CharKey()) .. " " .. tostring(St.Me()))
    check(St.CharId(St.CharKey()) == St.Me(), "key and number together")
    MOCK.FireEvent("PLAYER_LOGOUT")
    check(fullOf(1) == "To Cloudy-Mockrealm", "the owner's name not overwritten: " .. tostring(fullOf(1)))
    check(TALODDB.chars.shared == nil, "no false shared record")
    ns, before = worldLateLogin(ns, "To", "Cloudy", nil, 70)
    MOCK.Tick(1)
    check(St.CharKey() == "To-Mockrealm" and St.Me() == 1 and ns.Gear.Char() == gear, "the owner placed the same way stays")
end

-- Same first name, the newcomer's surname unreadable for the whole wait and
-- longer: nothing it does lands on the owner's key (gear, economy and its
-- login balance, skills, the owner's class and level). Its records wait
-- until the surname shows, then go to its own key.
scenarios.saved_forever_same_first_name_never_on_owner = function()
    -- The owner played since 0.32.0: his old key is recorded as his, with
    -- his GUID (written once his surname was readable).
    local saved = oldSave()
    saved.chars.own = { ["To-Mockrealm"] = "To Cloudy-Mockrealm" }
    saved.chars.info[1].guid = "Player-1-0001"
    MOCK.iface = 16001
    TALODDB = saved
    -- The newcomer: another class and level, its own money, no surname yet.
    MOCK.class = "PRIEST"
    MOCK.money = 777
    MOCK.units.player = { exists = true, guid = "Player-1-0002", name = "To", realm = nil, level = 5, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    local St = ns.Store
    -- What the owner's records hold, read through the accessors (packing
    -- after login may change their form, never their content).
    local function owner()
        local g, e, info = saved.gear["To-Mockrealm"], saved.economy["To-Mockrealm"], saved.chars.info[1]
        return table.concat({ ns.Gear.Count(g, "snapshots"), ns.Gear.Count(g, "ledger"), ns.Gear.Count(g, "acquired"),
            tostring(g.class), tostring(g.level), ns.Economy.Count(e), St.Serialize(e.days or {}),
            St.Serialize(saved.skills["To-Mockrealm"]), tostring(info.class), tostring(info.level), tostring(info.full),
            St.Serialize(saved.craftTrack["To-Mockrealm"]), St.Serialize(saved.fishSwap["To-Mockrealm"]) }, " / ")
    end
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    local before = owner()
    check(St.CharKey() == nil, "no key at load while the surname is unreadable: " .. tostring(St.CharKey()))
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 150 do MOCK.Tick(0.5) end          -- past SURNAME_WAIT
    MOCK.money = 1777
    MOCK.FireEvent("PLAYER_MONEY")
    for _ = 1, 10 do MOCK.Tick(0.5) end
    check(St.CharKey() == nil and St.Me() == nil, "still no key or number after the wait: "
        .. tostring(St.CharKey()) .. " " .. tostring(St.Me()))
    check(St.Tag({}).c == nil, "nothing tagged")
    check(owner() == before, "the owner's records untouched: " .. before .. " -> " .. owner())
    check(T.printed("surname"), "said once in chat that it waits for the surname")

    -- The surname shows: its own key and number, the login balance there.
    MOCK.units.player.realm = "Rainy"
    for _ = 1, 10 do MOCK.Tick(0.5) end
    check(St.CharKey() == "To Rainy-Mockrealm" and St.Me() ~= nil and St.Me() ~= 1, "its own key once readable: "
        .. tostring(St.CharKey()) .. " " .. tostring(St.Me()))
    local mine = TALODDB.economy["To Rainy-Mockrealm"]
    local today = mine and mine.days and mine.days[date("%Y-%m-%d", time())]
    check(today ~= nil and today.money == 1777, "its login balance on its own record: " .. St.Serialize(mine and mine.days or {}))
    MOCK.FireEvent("PLAYER_LOGOUT")
    check(owner() == before, "the owner's records still untouched at logout")
    check(TALODDB.chars.shared == nil and quarantined(ns) == 0, "nothing flagged, nothing set aside")
    MOCK.class = "WARRIOR"
end

-- One login on Forever with the surname unreadable all session: the
-- character's GUID, the registry and the wait decide which key it may use.
local function surnamelessSession(db, guid, seconds)
    MOCK.iface = 16001
    TALODDB = db
    MOCK.money = 500
    MOCK.units.player = { exists = true, guid = guid, name = "To", realm = nil, level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, math.floor((seconds or 75) / 0.5) do MOCK.Tick(0.5) end
    MOCK.money = 900
    MOCK.FireEvent("PLAYER_MONEY")
    for _ = 1, 10 do MOCK.Tick(0.5) end
    return ns
end

local function todayMoney(key)
    local e = TALODDB.economy[key]
    local d = e and e.days and e.days[date("%Y-%m-%d", time())]
    return d and d.money
end

-- The only character, its records from before GUIDs were kept, its surname
-- never readable: after the wait it uses its own key (as 0.34.0 did), and
-- nothing says another character has records here.
scenarios.saved_forever_lone_old_data_surname_never = function()
    MOCK.class = "MAGE"                        -- the owner on record is a mage
    local ns = surnamelessSession(oldSave(), "Player-1-0001")
    local St = ns.Store
    check(St.CharKey() == "To-Mockrealm" and St.Me() == 1, "its own key and number after the wait: "
        .. tostring(St.CharKey()) .. " " .. tostring(St.Me()))
    check(todayMoney("To-Mockrealm") == 900, "its money recorded there: " .. tostring(todayMoney("To-Mockrealm")))
    check(not T.printed("another character named"), "no false chat line")
    check(TALODDB.chars.info[1].race == "Human", "its race recorded for the next check: " .. tostring(TALODDB.chars.info[1].race))
    MOCK.class = "WARRIOR"
end

-- The "single" path (old data, no GUID on record, surname unreadable): class
-- and race must match the owner's entry. A namesake of another class is held.
local function namesakeKept(db)
    MOCK.class = "WARRIOR"                     -- the owner on record is a mage
    local ns = surnamelessSession(db, "Player-1-0009", 150)
    local St = ns.Store
    check(St.CharKey() == nil and St.Me() == nil, "held: " .. tostring(St.CharKey()) .. " " .. tostring(St.Me()))
    check(todayMoney("To-Mockrealm") == nil, "nothing on the owner's day: " .. tostring(todayMoney("To-Mockrealm")))
    local info = TALODDB.chars.info[1]
    check(info.class == "MAGE" and info.level == 20, "the owner's class and level untouched: " .. tostring(info.class) .. " " .. tostring(info.level))
    check(T.printed("another character named"), "says why")
    return ns
end

scenarios.saved_forever_single_namesake_other_class_held = function()
    namesakeKept(oldSave())
end

-- The live save's shape: the owner recorded in chars.own, no GUID yet.
scenarios.saved_forever_single_namesake_other_class_held_own = function()
    local db = oldSave()
    db.chars.own = { ["To-Mockrealm"] = "To Cloudy-Mockrealm" }
    namesakeKept(db)
end

-- Same class, another race: held too.
scenarios.saved_forever_single_namesake_other_race_held = function()
    local db = oldSave()
    db.chars.info[1].race = "NightElf"
    MOCK.class, MOCK.race = "MAGE", "Human"
    local ns = surnamelessSession(db, "Player-1-0009", 150)
    check(ns.Store.CharKey() == nil and ns.Store.Me() == nil, "held: " .. tostring(ns.Store.CharKey()))
    check(todayMoney("To-Mockrealm") == nil, "nothing on the owner's day")
    MOCK.class, MOCK.race = "WARRIOR", nil
end

-- The owner himself (same class and race), surname never readable: placed.
scenarios.saved_forever_single_owner_placed = function()
    local db = oldSave()
    db.chars.info[1].race = "Human"
    MOCK.class = "MAGE"
    local ns = surnamelessSession(db, "Player-1-0001", 75)
    check(ns.Store.CharKey() == "To-Mockrealm" and ns.Store.Me() == 1, "placed on its key: " .. tostring(ns.Store.CharKey()))
    check(todayMoney("To-Mockrealm") == 900, "its money there")
    check(TALODDB.chars.own and TALODDB.chars.own["To-Mockrealm"] == "To Cloudy-Mockrealm", "the owner recorded")
    MOCK.class = "WARRIOR"
end

-- The known limit: a namesake of the same class and race, surname unreadable,
-- lands on the owner's key while no GUID is on record. A 0.32.0 save (no
-- chars.own): once its surname shows it moves to its own key, and its name
-- and GUID are never written onto the owner's entry.
scenarios.saved_forever_single_same_kind_namesake_limit = function()
    local db = oldSave()
    db.chars.info[1].race = "Human"
    MOCK.class = "MAGE"
    local ns = surnamelessSession(db, "Player-1-0009", 75)
    local St = ns.Store
    check(St.CharKey() == "To-Mockrealm" and St.Me() == 1, "documented limit: placed on the owner's key: " .. tostring(St.CharKey()))
    check(TALODDB.chars.own and TALODDB.chars.own["To-Mockrealm"] == "To Cloudy-Mockrealm", "the owner recorded at placement")
    -- Its surname shows: its own key and number, the owner's entry untouched.
    MOCK.units.player.realm = "Rainy"
    for _ = 1, 10 do MOCK.Tick(0.5) end
    check(St.CharKey() == "To Rainy-Mockrealm" and St.Me() ~= 1, "moved to its own key: " .. tostring(St.CharKey()) .. " " .. tostring(St.Me()))
    MOCK.FireEvent("PLAYER_LOGOUT")
    local info = TALODDB.chars.info[1]
    check(info.full == "To Cloudy-Mockrealm" and info.guid == nil, "the owner's name and GUID untouched: "
        .. tostring(info.full) .. " " .. tostring(info.guid))
    MOCK.class = "WARRIOR"
end

-- Its GUID is on record: known at once, surname or not.
scenarios.saved_forever_self_by_guid = function()
    local db = oldSave()
    db.chars.info[1].guid = "Player-1-0001"
    MOCK.iface = 16001
    TALODDB = db
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "To", realm = nil, level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    check(ns.Store.CharKey() == "To-Mockrealm", "its key at load by its GUID: " .. tostring(ns.Store.CharKey()))
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    MOCK.Tick(0.5)
    check(ns.Store.Me() == 1 and not T.printed("another character named"), "its number at world entry, no chat line")
end

-- The GUID is written with the registry entry once the full name is known.
scenarios.saved_forever_guid_recorded = function()
    local ns = foreverLogin("To", "Cloudy", oldSave())
    check(TALODDB.chars.info[1].guid == "Player-1-0001", "GUID kept: " .. tostring(TALODDB.chars.info[1].guid))
end

-- Old data (no GUID) where two different full names share the first name:
-- which one this is cannot be told, so nothing is recorded, however long.
scenarios.saved_forever_old_data_two_names_hold = function()
    local db = oldSave()
    db.chars.ids["To Rainy-Mockrealm"], db.chars.names[2], db.chars.n = 2, "To Rainy-Mockrealm", 2
    db.chars.info[2] = { first = 1700000000, full = "To Rainy-Mockrealm", class = "PRIEST", level = 5 }
    local ns = surnamelessSession(db, "Player-1-0009", 150)
    local St = ns.Store
    check(St.CharKey() == nil and St.Me() == nil, "held: " .. tostring(St.CharKey()) .. " " .. tostring(St.Me()))
    check(todayMoney("To-Mockrealm") == nil and todayMoney("To Rainy-Mockrealm") == nil, "nothing on either key")
    check(T.printed("another character named"), "says why")
end

-- No namesake at all: its key at world entry, as before.
scenarios.saved_forever_no_namesake_world_entry = function()
    local ns = surnamelessSession({}, "Player-1-0001", 1)
    check(ns.Store.CharKey() == "To-Mockrealm" and ns.Store.Me() ~= nil, "placed at world entry: " .. tostring(ns.Store.CharKey()))
    check(not T.printed("another character named"), "no chat line")
end

-- Past the kept-copy cap the oldest copy moves to the set-aside list whole
-- (big data too), instead of being deleted.
scenarios.saved_kept_copy_past_cap_set_aside = function()
    local ns = boot(11509)
    local St = ns.Store
    local def = St.Def("journal")
    local real = def.version
    local big = string.rep("x", 6000)
    for i = 1, St.MAX_KEPT + 2 do
        MOCK.now = MOCK.now + 10
        TALODDB.store.v.journal = real + 1
        TALODDB.journal = { { t = 1700000000, key = "Future" .. i } }
        St.Load(false)
        TALODDB.journal = { { t = 1700000000 + i, key = "Older" .. i, zone = big } }
        def.version = real + 1
        St.Load(false)
        def.version = real
    end
    local found = {}
    for _, e in ipairs(St.Quarantined()) do
        if e.key == "journal" and e.whole and type(e.value) == "string" then
            for n in e.value:gmatch("Older(%d)") do found[#found + 1] = n end
            check(e.value:find(big, 1, true) ~= nil, "kept whole, not described: " .. e.value:sub(1, 80))
            local ok, back = pcall(St.Deserialize or function() error("no Deserialize") end, e.value)
            if St.Deserialize then check(ok and type(back) == "table", "readable back") end
        end
    end
    table.sort(found)
    check(table.concat(found, ",") == "1,2", "the two oldest copies set aside: " .. table.concat(found, ","))
end

-- The set-aside cap looks at the whole list: a new single entry goes before
-- any whole store set aside earlier.
scenarios.saved_quarantine_cap_whole_list = function()
    local ns = boot(11509)
    local St = ns.Store
    local q = St.Quarantined()
    for i = #q, 1, -1 do q[i] = nil end
    for i = 1, 200 do St.Quarantine("store" .. i, "store" .. i, "test", "whole " .. i, true) end
    St.Quarantine("single", "single[1]", "test", "one entry")
    check(#q == 200, "capped: " .. #q)
    check(q[1].key == "store1" and q[200].key == "store200", "every whole store kept: " .. tostring(q[1].key) .. " " .. tostring(q[#q].key))
end

-- Auditor (kept-copies cap): "#failed" and "#older" copies have caps of
-- their own. One failed update, then more trips to an older version than
-- the cap: the failed update's copy stays parked; past the cap the oldest
-- "#older" copy moves to the set-aside entries.
scenarios.saved_kept_copy_failed_survives_trips = function()
    local ns = boot(11509)
    local St = ns.Store
    local m = TALODDB.store
    local def = St.Def("journal")
    local real = def.version
    m.parked["journal#failed"] = { v = real, failed = real + 1, data = { { t = 1, key = "FailedCopy" } }, t = MOCK.now - 1000, ver = "0.31.0" }
    for i = 1, St.MAX_KEPT + 1 do
        MOCK.now = MOCK.now + 10
        TALODDB.store.v.journal = real + 1
        TALODDB.journal = { { t = 1700000000, key = "Future" .. i } }
        St.Load(false)
        TALODDB.journal = { { t = 1700000000 + i, key = "Older" .. i } }
        def.version = real + 1
        St.Load(false)
        def.version = real
    end
    check(m.parked["journal#failed"] and m.parked["journal#failed"].data[1].key == "FailedCopy", "the failed update's copy is still parked")
    local older = 0
    for key in pairs(m.parked) do if type(key) == "string" and key:find("^journal#older") then older = older + 1 end end
    check(older == St.MAX_KEPT, "older copies capped on their own: " .. older)
    local aside = false
    for _, e in ipairs(St.Quarantined()) do
        if e.key == "journal" and type(e.value) == "string" and e.value:find("Older1", 1, true) then aside = true end
    end
    check(aside, "the oldest older copy set aside, not deleted")
end

-- Placed while the surname is unreadable (its GUID on record): no writer
-- stores a full name without the surname (the alts list, the Gold page's
-- name), and the probe's "surname at load" says the surname was unreadable.
scenarios.saved_forever_no_surnameless_full = function()
    local db = oldSave()
    db.chars.info[1].guid = "Player-1-0001"
    MOCK.iface = 16001
    TALODDB = db
    MOCK.units.player = { exists = true, guid = "Player-1-0001", name = "To", realm = nil, level = 20, faction = "Alliance" }
    local ns = MOCK.LoadAddon(ADDON_DIR, ADDON_FILES, ADDON_NAME)
    MOCK.FireEvent("ADDON_LOADED", ADDON_NAME)
    MOCK.FireEvent("PLAYER_ENTERING_WORLD")
    for _ = 1, 6 do MOCK.Tick(0.5) end
    MOCK.FireEvent("PLAYER_MONEY")
    MOCK.Tick(0.5)
    check(ns.Store.Me() == 1 and ns.Store.CharKey() == "To-Mockrealm", "placed by its GUID")
    check(ns.Store.surnameAtLoad == false, "surname at load: false, got " .. tostring(ns.Store.surnameAtLoad))
    for short, full in pairs(TALODDB.guildMyNames or {}) do
        check(full:find(" ", 1, true), "alts list: no name without its surname: " .. tostring(short) .. " = " .. tostring(full))
    end
    for key, c in pairs(TALODDB.economy or {}) do
        check(c.full == nil or c.full:find(" ", 1, true), "Gold: no name without its surname: " .. key .. " = " .. tostring(c.full))
    end
    check(TALODDB.chars.info[1].full == "To Cloudy-Mockrealm", "the registry keeps the full name")
    -- The surname shows: both writers take the full name, the probe says true.
    local ns2 = foreverLogin("To", "Cloudy", TALODDB)
    for _ = 1, 4 do MOCK.Tick(0.5) end
    MOCK.FireEvent("PLAYER_MONEY")
    MOCK.Tick(0.5)
    check(ns2.Store.surnameAtLoad == true, "readable surname at load: true")
    local mine = TALODDB.economy[ns2.Store.CharKey()]
    check(mine and mine.full == "To Cloudy-Mockrealm", "Gold: the full name once readable: " .. tostring(mine and mine.full))
    local named = false
    for _, full in pairs(TALODDB.guildMyNames or {}) do if full == "To Cloudy-Mockrealm" then named = true end end
    check(named, "alts list: the full name once readable")
end
