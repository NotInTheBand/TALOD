-- Audit findings on guild rank changes and guild sharing (Guild.lua,
-- GuildSync.lua): one promotion per click, and the addon whisper addressed
-- the way each client finds the player.
local scenarios, T = ...
local check, boot, printed, resetOutput = T.check, T.boot, T.printed, T.resetOutput

local KEY = "Brave Souls-Mockrealm"

local function wait(seconds)
    for _ = 1, math.ceil(seconds / 0.5) do MOCK.Tick(0.5) end
end

local function readRoster()
    MOCK.FireEvent("GUILD_ROSTER_UPDATE")
    MOCK.Tick(2.1)
    MOCK.RosterSettle()
end

-- rules-automation-1: a second click before the roster shows the first
-- promotion must not promote again (nor be queued for later).
local function promoteOnce(iface)
    local ini = iface == 16001 and "Ini Dawn" or "Ini"
    local full = ini .. "-Mockrealm"
    MOCK.SetGuild({ roster = {
        { name = "Alpha", rank = 0, level = 60, online = true },
        { name = "Vet", rank = 2, level = 50, online = true },
        { name = ini, rank = 4, level = 20, online = true },
    } })
    local ns = boot(iface)
    local G = ns.Guild
    readRoster()
    local g = TALODDB.guild.guilds[KEY]
    local rule = G.Rule(3)
    rule.on, rule.level, rule.days, rule.active = true, 1, 0, 30
    check(#G.PromotionCandidates() == 1, "one candidate")

    check(G.Promote(full) == true and #MOCK.promoted == 1 and MOCK.promoted[1] == ini, "first click promotes one rank")
    resetOutput()
    check(G.Promote(full) == false and #MOCK.promoted == 1, "second click before the roster: nothing (" .. #MOCK.promoted .. " promotions)")
    check(printed("not in the guild roster yet"), "says why")
    -- The rank menu's one step from the stale rank is the same second promotion.
    check(G.SetRank(full, 3) == false and #MOCK.promoted == 1 and #MOCK.rankSets == 0, "rank menu one step: nothing")
    local menuOk = false
    for _, c in ipairs(G.RankChoices(full)) do if c.ok then menuOk = true end end
    check(not menuOk, "rank menu greyed while waiting")
    -- A roster read that still shows the old rank does not release it; nothing went from the tick.
    readRoster()
    wait(5)
    check(G.Promote(full) == false and #MOCK.promoted == 1, "stale roster read: still nothing")
    check(#MOCK.promoted == 1 and #MOCK.blocked == 0, "nothing queued or sent later")

    -- The roster shows the new rank: the next click is a new promotion.
    MOCK.guild.roster[3].rank = 3
    readRoster()
    check(g.members[full].rank == 3, "roster shows the promotion")
    check(G.Promote(full) == true and #MOCK.promoted == 2, "next click after the roster: one more rank")
    -- The game never did it: after the wait the member can be clicked again.
    wait(31)
    check(G.Promote(full) == true and #MOCK.promoted == 3, "released after the wait when the roster never changed")
end

scenarios.audit_guild_promote_once_forever = function() promoteOnce(16001) end
scenarios.audit_guild_promote_once_era = function() promoteOnce(11509) end

-- rules-automation-2: a member's answer goes by addon WHISPER to the officer
-- under the name the game routes: on Forever "First Surname" without the
-- realm (as chat whispers and invites, Guild.Target), on Classic Era unchanged.
local function whisperTarget(iface)
    local offi = iface == 16001 and "Offi Moon" or "Offi"
    MOCK.SetGuild({ rankIndex = 3, rankName = "Member", can = {}, roster = {
        { name = "Boss", rank = 0, level = 60, online = true, classFile = "WARRIOR" },
        { name = offi, rank = 1, level = 60, online = true, classFile = "MAGE" },
        { name = "Tester", rank = 3, level = 20, online = true, classFile = "WARRIOR" },
    } })
    local ns = boot(iface)
    readRoster()
    local Sync = ns.GuildSync
    for _, c in ipairs(Sync.CATEGORIES) do Sync.SetConsent(c.key, true) end
    for _ = 1, 2 do MOCK.Tick(61) end
    local mark = #MOCK.addonMessages
    MOCK.FireEvent("CHAT_MSG_ADDON", "TALODG", "Q1", "GUILD", offi .. "-Mockrealm")
    for _ = 1, 12 do MOCK.Tick(1.3) end
    local want = iface == 16001 and "Offi Moon" or "Offi-Mockrealm"
    local n = 0
    for i = mark + 1, #MOCK.addonMessages do
        local m = MOCK.addonMessages[i]
        if m[1] == "TALODG" then
            n = n + 1
            check(m[3] == "WHISPER" and m[4] == want, "answer to " .. want .. ": " .. tostring(m[3]) .. " " .. tostring(m[4]))
        end
    end
    check(n >= 2, "answers went: " .. n)
end

scenarios.audit_guild_sync_whisper_target_forever = function() whisperTarget(16001) end
scenarios.audit_guild_sync_whisper_target_era = function() whisperTarget(11509) end
