-- Hidden values and "unknown is never safe" (audit of 0.31.0, area
-- secrets-unknown): stale ranges past the probe limit, hostility that turns
-- readable after the first sighting, a name that turns hidden or readable on
-- a visible plate, one restricted read, a hidden PvP flag, the flag warning
-- with hidden hostility, group members read as hidden for one pass, the
-- target button's nameplate token, unknown range in the threat order, the zone
-- banner's latest name.
local scenarios, T = ...
local check, boot, plateAdd, setTarget, alertText, resetOutput, printed =
    T.check, T.boot, T.plateAdd, T.setTarget, T.alertText, T.resetOutput, T.printed

local function count(tbl)
    local n = 0
    for _ in pairs(tbl) do n = n + 1 end
    return n
end

-- secrets-unknown-2: more live plates than the range probes per tick; every
-- plate still gets a fresh distance, and one not probed for a while reads
-- "? yd", never its old number.
scenarios.su_stale_range = function()
    local ns = boot(11509)
    for i = 1, 25 do
        plateAdd("nameplate" .. i, MOCK.Enemy({ name = "E" .. i, guid = "Player-1-E" .. i, level = 20, distance = 38 }))
    end
    for i = 1, 25 do MOCK.units["nameplate" .. i].distance = 4 end
    for _ = 1, 4 do MOCK.Tick(0.3) end
    for i = 1, 25 do
        local e = ns.Spotter.Get("E" .. i)
        check(e and e.unit == "nameplate" .. i, "E" .. i .. " live")
        check(not (e.rangeOK and e.hi and e.hi > 10), "E" .. i .. " moved to 4 yd but reads "
            .. tostring(e.lo) .. "-" .. tostring(e.hi))
    end
    -- Fewer probes than plates: an entry whose last probe is over a second
    -- old reads unknown, never its old number.
    ns.C.MAX_RANGE_UNITS = 1
    for i = 1, 25 do MOCK.units["nameplate" .. i].distance = 38 end
    for _ = 1, 4 do MOCK.Tick(0.3) end
    for _ = 1, 8 do
        MOCK.Tick(0.3)
        for i = 1, 25 do
            local e = ns.Spotter.Get("E" .. i)
            check(not (e.rangeOK and e.hi and e.hi < 30), "E" .. i .. " keeps a stale near range as known")
        end
    end
end

-- secrets-unknown-3: an enemy first seen while its hostility is hidden is
-- announced (and journaled) once the game shows it is an enemy.
scenarios.su_late_hostile = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    ns.Journal.SetList("Shadowfang", "kos")
    resetOutput()
    plateAdd("nameplate1", MOCK.Enemy({ secret = { enemy = true } }))
    local e = ns.Spotter.Get("Shadowfang")
    check(e and e.hostile == nil, "listed with hostility unknown")
    check(alertText() == nil, "no alert while hidden")
    local rows = #TALODDB.journal
    check(rows == 0, "not journaled while hidden")
    MOCK.units.nameplate1.secret = nil
    MOCK.Tick(0.3)
    check(e.hostile == true, "hostility readable")
    check(alertText() and alertText():find("Shadowfang"), "alert once readable: " .. tostring(alertText()))
    check(#MOCK.sounds > 0, "KoS sound")
    check(#TALODDB.journal == 1, "journaled once readable: " .. #TALODDB.journal)
    -- Only once for this sighting.
    resetOutput()
    for _ = 1, 4 do MOCK.Tick(0.3) end
    check(alertText() == nil and #TALODDB.journal == 1, "announced once")

    -- Through a later target read too.
    resetOutput()
    plateAdd("nameplate2", MOCK.Enemy({ guid = "Player-1-T", name = "Tarby", secret = { enemy = true } }))
    local t = ns.Spotter.Get("Tarby")
    check(t and t.hostile == nil and alertText() == nil, "second one hidden")
    MOCK.units.nameplate2.secret = nil
    setTarget(MOCK.units.nameplate2)
    check(alertText() and alertText():find("Tarby"), "alert once readable on target: " .. tostring(alertText()))
end

-- secrets-unknown-4: a name that turns readable (or hidden) while the plate
-- stays up keeps the plate linked and the player listed once.
scenarios.su_rekey = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    ns.Journal.SetList("Shadowfang", "kos")
    resetOutput()
    plateAdd("nameplate1", MOCK.Enemy({ secret = { name = true } }))
    local g = ns.Spotter.Get("Player-4372-0ABCDEF0")
    check(g and g.unit == "nameplate1", "listed by GUID")
    MOCK.units.nameplate1.secret = nil
    resetOutput()
    for _ = 1, 25 do MOCK.Tick(0.3) end
    local e = ns.Spotter.Get("Shadowfang")
    check(e and e.unit == "nameplate1", "re-keyed by name, plate linked: " .. tostring(e and e.unit))
    check(ns.Spotter.Get("Player-4372-0ABCDEF0") == nil, "GUID entry gone")
    check(count(ns.Spotter.nearby) == 1, "listed once")
    check(alertText() and alertText():find("Shadowfang"), "KoS alert by name: " .. tostring(alertText()))
end

scenarios.su_rekey_hidden_later = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    plateAdd("nameplate1", MOCK.Enemy())
    check(ns.Spotter.Get("Shadowfang"), "listed by name")
    MOCK.units.nameplate1.secret = { name = true }
    for _ = 1, 25 do MOCK.Tick(0.3) end
    local e = ns.Spotter.Get("Shadowfang")
    check(e and e.unit == "nameplate1", "still linked after the name turns hidden: " .. tostring(e and e.unit))
    setTarget(MOCK.units.nameplate1)
    check(count(ns.Spotter.nearby) == 1, "targeting it does not list it twice: " .. count(ns.Spotter.nearby))
    -- A different player on the same token (no removal seen) is listed.
    MOCK.units.nameplate1 = MOCK.Enemy({ guid = "Player-1-Z", name = "Zed" })
    MOCK.units.target = nil
    MOCK.Tick(0.3)
    MOCK.Tick(0.3)
    local z = ns.Spotter.Get("Zed")
    check(z and z.unit == "nameplate1", "new player on the token listed")
    check(ns.Spotter.Get("Shadowfang").unit == nil, "old one out of view")
end

-- secrets-unknown-1 (confirmed part): one restricted read keeps the plate linked.
scenarios.su_transient = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    plateAdd("nameplate1", MOCK.Enemy())
    MOCK.units.nameplate1.secret = { isPlayer = true }
    MOCK.Tick(0.3)
    MOCK.units.nameplate1.secret = nil
    MOCK.Tick(0.3)
    local e = ns.Spotter.Get("Shadowfang")
    check(e and e.unit == "nameplate1", "still linked after one restricted read: " .. tostring(e and e.unit))
    for _ = 1, 250 do MOCK.Tick(0.3) end
    check(ns.Spotter.Get("Shadowfang"), "not faded while the plate is up")
end

-- secrets-unknown-5: the flag warning is not skipped when hostility is hidden.
scenarios.su_flag_warn = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    MOCK.playerPvP = false
    MOCK.units.target = MOCK.Enemy({ secret = { enemy = true } })
    local text = ns.Safety.TargetFlagRisk()
    check(text and text:find("Shadowfang") and text:find("may flag"), "hidden hostility warns: " .. tostring(text))
    MOCK.units.target = MOCK.Enemy()
    text = ns.Safety.TargetFlagRisk()
    check(text and text:find("will flag"), "readable enemy: " .. tostring(text))
    -- A flagged player whose side is hidden: helping may flag you.
    MOCK.units.target = MOCK.Friend({ pvp = true, canAttack = false, secret = { friend = true, enemy = true } })
    text = ns.Safety.TargetFlagRisk()
    check(text and text:find("may flag"), "hidden side, flagged: " .. tostring(text))
    -- A readable friend who is not flagged: no warning.
    MOCK.units.target = MOCK.Friend({ pvp = false })
    check(ns.Safety.TargetFlagRisk() == nil, "unflagged friend: no warning")
    -- Shown when you target it.
    resetOutput()
    setTarget(MOCK.Enemy({ secret = { enemy = true } }))
    check(printed("may flag"), "warning printed")
end

-- secrets-unknown-6: a flag that turns hidden reads PvP: ?, not the old "off".
scenarios.su_stale_flag = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    plateAdd("nameplate1", MOCK.Enemy({ pvp = false }))
    local e = ns.Spotter.Get("Shadowfang")
    check(e and e.flagged == false, "seen unflagged")
    MOCK.units.nameplate1.pvp = true
    MOCK.units.nameplate1.secret = { pvp = true }
    MOCK.Tick(0.3)
    check(e.flagged == nil, "flag hidden now: unknown, was " .. tostring(e.flagged))
end

-- secrets-unknown-7 (confirmed part): a member read as hidden for one pass did not leave.
scenarios.su_group_hidden = function()
    local ns = boot(11509)
    local function run(seconds)
        for _ = 1, seconds do
            MOCK.now = MOCK.now + 1
            MOCK.Tick(1)
        end
    end
    MOCK.SetGroup({ MOCK.Friend({ name = "Buddy", guid = "Player-1-B" }), MOCK.Friend({ name = "Healy", guid = "Player-1-H" }) })
    run(4)
    local s = ns.Groups.Current()
    check(s and s.m["Buddy-Mockrealm"] and s.m["Buddy-Mockrealm"].here, "Buddy here")
    MOCK.units.party1.name = "Unknown"
    run(3)
    MOCK.units.party1.name = "Buddy"
    run(3)
    for _, ev in ipairs(ns.Groups.Events(s)) do
        check(ev[2] ~= "left" and ev[2] ~= "back", "no left/back for a hidden read: " .. tostring(ev[2]) .. " " .. tostring(ev[3]))
    end
    check(s.m["Buddy-Mockrealm"].here, "still here")
    -- A real departure is still logged.
    MOCK.SetGroup({ MOCK.Friend({ name = "Healy", guid = "Player-1-H" }) })
    run(4)
    local left = false
    for _, ev in ipairs(ns.Groups.Events(s)) do if ev[2] == "left" and ev[3] == "Buddy-Mockrealm" then left = true end end
    check(left, "a member who left is logged")
end

-- secrets-unknown-8 / rules-automation-4: the target button never keeps a
-- nameplate token that now belongs to someone else.
scenarios.su_panel_token = function()
    local ns = boot(11509)
    plateAdd("nameplate1", MOCK.Enemy({ name = "Alice", guid = "Player-1-A", level = 20 }))
    local b
    for _, f in ipairs(MOCK.frames) do
        if f._template == "SecureActionButtonTemplate" and f:IsShown() and f:GetAttribute("unit") == "nameplate1" then b = f end
    end
    check(b, "button on Alice's row")
    -- Plate removed, the token given to a mob, no tick in between.
    MOCK.units.nameplate1 = nil
    MOCK.FireEvent("NAME_PLATE_UNIT_REMOVED", "nameplate1")
    MOCK.units.nameplate1 = MOCK.Hostile()
    MOCK.FireEvent("NAME_PLATE_UNIT_ADDED", "nameplate1")
    check(not (b:IsShown() and b:GetAttribute("unit") == "nameplate1"), "button not left on a reused token")
    -- In combat the buttons are not touched (hidden already at combat start).
    MOCK.units.nameplate2 = MOCK.Enemy({ name = "Bob", guid = "Player-1-Bo", level = 20 })
    MOCK.FireEvent("NAME_PLATE_UNIT_ADDED", "nameplate2")
    MOCK.Tick(0.3)
    MOCK.FireEvent("PLAYER_REGEN_DISABLED")
    MOCK.lockdown = true
    MOCK.units.nameplate2 = nil
    MOCK.FireEvent("NAME_PLATE_UNIT_REMOVED", "nameplate2")
    MOCK.Tick(0.3)
    MOCK.lockdown = false
    MOCK.FireEvent("PLAYER_REGEN_ENABLED")
end

-- secrets-unknown-9: an unknown range sorts as near, never below a known far enemy.
scenarios.su_unknown_range_sort = function()
    local ns = boot(11509)
    plateAdd("nameplate1", MOCK.Enemy({ name = "Far", guid = "Player-1-F", level = 20, distance = 38 }))
    plateAdd("nameplate2", MOCK.Enemy({ name = "Hid", guid = "Player-1-H", level = 20, distance = 38 }))
    local far, hid = ns.Spotter.Get("Far"), ns.Spotter.Get("Hid")
    check(ns.ThreatScore(hid, nil, nil) > ns.ThreatScore(far, 35, 40), "unknown range scores above a known 35-40 yd")
    hid.lo, hid.hi, hid.rangeOK = nil, nil, nil
    hid.score = ns.ThreatScore(hid, nil, nil)
    far.score = ns.ThreatScore(far, far.lo, far.hi)
    check(ns.Spotter.Sorted()[1] == hid, "unknown range listed first")
    -- Same score: the tie-break also puts unknown before far.
    hid.score = far.score
    check(ns.Spotter.Sorted()[1] == hid, "unknown range first on a tie")
end

-- secrets-unknown-10: the zone banner never prints "latest nil".
scenarios.su_banner_name = function()
    local ns = boot(11509)
    MOCK.zone, MOCK.zonePvP = "Hillsbrad Foothills", "contested"
    ns.Journal.Record({ key = "Player-1-0DEAD", keyed = true, hostile = true, classFile = "ROGUE", level = 20 }, "nameplate")
    check(#TALODDB.journal == 1, "row by GUID")
    resetOutput()
    ns.Safety.CheckZone(true)
    check(printed("Hillsbrad"), "banner printed")
    check(not printed("latest nil"), "no 'latest nil'")
    check(printed("latest " .. ns.UnknownText("?"):gsub("%p", "%%%0")), "unknown name in the unknown tone")
end
