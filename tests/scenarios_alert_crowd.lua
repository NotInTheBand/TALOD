-- Crowd summary (alertCrowd, SUG-005 build B): the first two plain alerts fire
-- as always; from the 3rd within 5 s one "N enemies nearby" line replaces a
-- line each. Loud and kill-on-sight players alert one by one with their sound
-- and are counted. Hidden players count as "+ N ?", never as enemies, never 0.
local scenarios, T = ...
local check, boot, slash = T.check, T.boot, T.slash
local plateAdd, plateRemove, alertText, resetOutput, printed = T.plateAdd, T.plateRemove, T.alertText, T.resetOutput, T.printed

local function enemy(i, fields)
    local u = { guid = "Player-1-C" .. i, name = "Crowd" .. string.char(96 + i), class = "WARRIOR", level = 20, distance = 30 }
    for k, v in pairs(fields or {}) do u[k] = v end
    return MOCK.Enemy(u)
end

local function chatLines(pattern)
    local n = 0
    for _, line in ipairs(MOCK.prints) do if line:find(pattern) then n = n + 1 end end
    return n
end

scenarios.crowd_first_two_individual_third_summarizes = function()
    local ns = boot(11509)
    check(TALODDB.alertCrowd == true, "on by default")
    resetOutput()
    plateAdd("nameplate1", enemy(1))
    check(alertText() and alertText():find("Crowda"), "1st: its own line: " .. tostring(alertText()))
    plateAdd("nameplate2", enemy(2))
    check(alertText() and alertText():find("Crowdb"), "2nd: its own line: " .. tostring(alertText()))
    check(chatLines("Crowd") == 2, "two chat lines")
    plateAdd("nameplate3", enemy(3, { level = 22, distance = 12 }))
    local t = alertText() or ""
    check(t:find("3 enemies nearby", 1, true), "3rd: the summary: " .. t)
    check(not t:find("Crowdc", 1, true), "no line of its own")
    check(t:find("1 higher level", 1, true) and t:find("nearest 10", 1, true), "higher level and nearest: " .. t)
    check(ns.Alerts.InCrowd(), "a burst is open")
    -- More within the window: the same line, updated at most once a second; one chat line in all.
    plateAdd("nameplate4", enemy(4))
    plateAdd("nameplate5", enemy(5))
    MOCK.Tick(1.1)
    t = alertText() or ""
    check(t:find("5 enemies nearby", 1, true), "updated in place: " .. t)
    check(chatLines("enemies: ") == 1, "one summary chat line per burst")
    check(#MOCK.sounds == 0, "no sound for plain alerts or the summary")
    -- The repeat timer is stamped for the summarized ones: after the burst they do not alert one by one.
    for _ = 1, 25 do MOCK.Tick(0.3) end
    check(not ns.Alerts.InCrowd(), "the burst closed after a quiet window")
    resetOutput()
    plateRemove("nameplate4")
    -- Gone longer than the panel keeps it (a new sighting), within the repeat time.
    for _ = 1, 13 do MOCK.Tick(5) end
    resetOutput()
    plateAdd("nameplate4", enemy(4))
    check(alertText() == nil, "no repeat alert for a summarized player: " .. tostring(alertText()))
end

scenarios.crowd_kos_and_loud_fire_individually_with_sound = function()
    local ns = boot(11509)
    ns.Journal.SetList("Crowdd", "kos")
    resetOutput()
    plateAdd("nameplate1", enemy(1))
    plateAdd("nameplate2", enemy(2))
    plateAdd("nameplate3", enemy(3))
    check((alertText() or ""):find("3 enemies nearby", 1, true), "summary up")
    plateAdd("nameplate4", enemy(4))
    local t = alertText() or ""
    check(t:find("Crowdd", 1, true) and t:find("KoS", 1, true), "KoS alerts by name: " .. t)
    check(#MOCK.sounds == 1, "with its sound")
    -- The loud line is not replaced by the summary's update.
    plateAdd("nameplate5", enemy(5))
    MOCK.Tick(1.1)
    check((alertText() or ""):find("Crowdd", 1, true), "the loud line stays: " .. tostring(alertText()))
    -- Counted in the summary once the loud line fades (still inside the burst's window).
    MOCK.Tick(2.5)
    plateAdd("nameplate6", enemy(6))
    MOCK.Tick(1.1)
    t = alertText() or ""
    check(t:find("6 enemies nearby", 1, true) and t:find("1 KoS", 1, true), "counted: " .. t)
    -- A loud level (3 above) too.
    resetOutput()
    plateAdd("nameplate7", enemy(7, { level = 24 }))
    check((alertText() or ""):find("!! ENEMY", 1, true) and #MOCK.sounds == 1, "loud one by one")
end

scenarios.crowd_hidden_counts_as_unknown = function()
    local ns = boot(16001, { secrets = true })
    MOCK.secretMode = true
    resetOutput()
    plateAdd("nameplate1", enemy(1, { secret = { enemy = true } }))
    plateAdd("nameplate2", enemy(2, { secret = { enemy = true } }))
    plateAdd("nameplate3", enemy(3, { secret = { enemy = true } }))
    check(alertText() == nil and not ns.Alerts.InCrowd(), "hidden ones alone start nothing")
    plateAdd("nameplate4", enemy(4))
    plateAdd("nameplate5", enemy(5))
    plateAdd("nameplate6", enemy(6))
    local t = alertText() or ""
    check(t:find("3 enemies nearby", 1, true) and t:find("+ 3 ?", 1, true), "+ 3 ? beside the count: " .. t)
    local c = ns.Alerts.CrowdCounts()
    check(c.enemies == 3 and c.hidden == 3, "never folded in")
    check(ns.Alerts.CrowdText({ enemies = 0, hidden = 2, kos = 0, higher = 0 }):find("0 enemies nearby", 1, true)
        and ns.Alerts.CrowdText({ enemies = 0, hidden = 2, kos = 0, higher = 0 }):find("+ 2 ?", 1, true), "never a bare 0 without the ?")
    check(ns.Alerts.CrowdText({ enemies = 4, hidden = 0, kos = 0, higher = 0 }):find("nearest ", 1, true)
        and ns.Alerts.CrowdText({ enemies = 4, hidden = 0, kos = 0, higher = 0 }):find("? yd", 1, true), "unknown range: ? yd")
end

scenarios.crowd_count_never_goes_down = function()
    local ns = boot(11509)
    resetOutput()
    for i = 1, 4 do plateAdd("nameplate" .. i, enemy(i)) end
    MOCK.Tick(1.1)
    check((alertText() or ""):find("4 enemies nearby", 1, true), "4: " .. tostring(alertText()))
    plateRemove("nameplate1")
    plateRemove("nameplate2")
    plateAdd("nameplate5", enemy(5))
    MOCK.Tick(1.1)
    check((alertText() or ""):find("4 enemies nearby", 1, true), "still 4 in the same burst: " .. tostring(alertText()))
end

scenarios.crowd_off_and_muted = function()
    local ns = boot(11509)
    TALODDB.alertCrowd = false
    resetOutput()
    for i = 1, 4 do plateAdd("nameplate" .. i, enemy(i)) end
    check((alertText() or ""):find("Crowdd", 1, true) and chatLines("Crowd") == 4, "off: a line each, as before")
    check(not ns.Alerts.InCrowd(), "no burst")
    for i = 1, 4 do plateRemove("nameplate" .. i) end
    MOCK.Tick(130)
    TALODDB.alertCrowd = true
    slash("alerts off")
    resetOutput()
    for i = 5, 9 do plateAdd("nameplate" .. i, enemy(i)) end
    check(alertText() == nil and #MOCK.prints == 0 and not ns.Alerts.InCrowd(), "muted: nothing fires")
end

scenarios.crowd_needs_them_still_in_view = function()
    local ns = boot(11509)
    -- Three quick sightings, but each left before the next came: one by one,
    -- never "1 enemy nearby".
    for i = 1, 3 do
        resetOutput()
        plateAdd("nameplate" .. i, enemy(i))
        check(alertText() and alertText():find("Crowd" .. string.char(96 + i)), i .. ": its own line: " .. tostring(alertText()))
        plateRemove("nameplate" .. i)
    end
    check(not ns.Alerts.InCrowd(), "no burst")
end
